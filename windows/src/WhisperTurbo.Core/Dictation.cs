namespace WhisperTurbo.Core;

public enum DictationPhase { Idle, Recording, Processing }

public enum RecordingMode { Hold, Toggle }

public enum HudKind { Recording, Processing, Message, Warning, Inserted }

public sealed record HudState(HudKind Kind, string? Text = null, bool IsToggle = false);

public enum SoundCue { Start, Stop, Cancel }

/// <summary>The bar over the screen. Implemented by the app's UI.</summary>
public interface IHud
{
    void Show(HudState state, TimeSpan? autoHide = null);
    void PushLevel(float level);
}

public sealed class RecorderException(string message, bool permissionDenied = false) : Exception(message)
{
    public bool PermissionDenied { get; } = permissionDenied;
}

/// <summary>Microphone capture straight to 16 kHz mono. All events arrive on the UI thread.</summary>
public interface IAudioRecorder
{
    bool IsRecording { get; }
    event Action<float>? Level;

    /// <summary>The microphone vanished mid-recording. What was captured stays: <see cref="Stop"/> returns it.</summary>
    event Action? Interrupted;

    void Start();
    float[] Stop();
}

public interface ITextInserter
{
    /// <summary>Inserts text into the active field. false means insertion is impossible.</summary>
    Task<bool> InsertAsync(string text, InsertMode mode);

    void CopyToClipboard(string text);
}

public interface ISoundPlayer
{
    void Play(SoundCue cue);
}

/// <summary>Defers an action by the given time; it must run it on the UI thread.</summary>
public delegate IDisposable Scheduler(TimeSpan delay, Action action);

/// <summary>
/// The dictation flow: pressed, recorded, recognised, inserted. Independent of Windows and of the model itself,
/// so it is tested on any computer. All calls come from the UI thread.
/// </summary>
public sealed class DictationController
{
    private readonly IAudioRecorder _recorder;
    private readonly ISpeechEngine _engine;
    private readonly ITextInserter _inserter;
    private readonly IHud _hud;
    private readonly ISoundPlayer _sounds;
    private readonly AppSettings _settings;
    private readonly HistoryService _history;
    private readonly Scheduler _schedule;
    private readonly Func<bool> _isHotkeyDown;

    private RecordingMode _mode = RecordingMode.Hold;
    private IDisposable? _limitTimer;
    private bool _clipboardOnly;
    private bool _microphoneLost;
    private DateTimeOffset? _startedAt;

    public DictationController(
        IAudioRecorder recorder,
        ISpeechEngine engine,
        ITextInserter inserter,
        IHud hud,
        ISoundPlayer sounds,
        AppSettings settings,
        HistoryService history,
        Scheduler schedule,
        Func<bool>? isHotkeyDown = null)
    {
        _recorder = recorder;
        _engine = engine;
        _inserter = inserter;
        _hud = hud;
        _sounds = sounds;
        _settings = settings;
        _history = history;
        _schedule = schedule;
        _isHotkeyDown = isHotkeyDown ?? (() => false);

        _recorder.Level += level =>
        {
            AudioLevel = level;
            _hud.PushLevel(level);
        };
        // The microphone vanished (headphones unplugged): keep what was recorded and recognise it right away.
        _recorder.Interrupted += () =>
        {
            if (Phase != DictationPhase.Recording) return;
            _microphoneLost = true;
            _ = FinishRecordingAsync();
        };
    }

    public DictationPhase Phase { get; private set; }
    public RecordingMode Mode => _mode;
    public float AudioLevel { get; private set; }
    public DateTimeOffset? RecordingStartedAt => _startedAt;

    /// <summary>The latest recognition: tests and the window use it to wait for the end.</summary>
    public Task LastRun { get; private set; } = Task.CompletedTask;

    /// <summary>A phrase was recognised and saved to the history.</summary>
    public event Action<RecentTranscription>? Transcribed;

    public event Action? StateChanged;

    private Strings L => Strings.For(_settings);

    // MARK: Input events

    public void HotkeyPressed()
    {
        switch (Phase)
        {
            case DictationPhase.Idle:
                BeginRecording(RecordingMode.Hold);
                break;
            case DictationPhase.Recording when _mode == RecordingMode.Toggle:
                _ = FinishRecordingAsync();
                break;
        }
    }

    public void HotkeyReleased(double heldSeconds)
    {
        if (Phase != DictationPhase.Recording || _mode != RecordingMode.Hold) return;
        if (heldSeconds < AppSettings.TapThresholdSeconds)
        {
            // A short tap: recording continues until the next press.
            _mode = RecordingMode.Toggle;
            _hud.Show(new HudState(HudKind.Recording, IsToggle: true));
            StateChanged?.Invoke();
        }
        else
        {
            _ = FinishRecordingAsync();
        }
    }

    /// <summary>The window button and the tray item: start recording without holding, or finish it.</summary>
    public void Toggle()
    {
        switch (Phase)
        {
            case DictationPhase.Idle:
                BeginRecording(RecordingMode.Toggle);
                break;
            case DictationPhase.Recording:
                _ = FinishRecordingAsync();
                break;
        }
    }

    // MARK: Recording

    private void BeginRecording(RecordingMode mode)
    {
        if (Phase != DictationPhase.Idle) return;

        switch (_engine.State)
        {
            case EngineState.Missing:
                _hud.Show(new HudState(HudKind.Warning, L.HudModelMissing), TimeSpan.FromSeconds(3));
                return;
            case EngineState.Downloading:
                _hud.Show(new HudState(HudKind.Warning, L.HudModelDownloading), TimeSpan.FromSeconds(2.5));
                return;
            case EngineState.Failed:
                _hud.Show(new HudState(HudKind.Warning, L.HudModelFailed), TimeSpan.FromSeconds(3));
                return;
        }

        try
        {
            _recorder.Start();
        }
        catch (RecorderException ex)
        {
            AppLog.Write("recording did not start: " + ex.Message);
            _hud.Show(new HudState(HudKind.Warning, ex.PermissionDenied ? L.HudNeedMicrophone : L.HudNoMicrophone), TimeSpan.FromSeconds(3));
            return;
        }

        _microphoneLost = false;
        _clipboardOnly = false;
        _mode = mode;
        _startedAt = DateTimeOffset.Now;
        Phase = DictationPhase.Recording;
        AppLog.Write($"recording {(mode == RecordingMode.Hold ? "hold" : "until next press")}");
        _hud.Show(new HudState(HudKind.Recording, IsToggle: mode == RecordingMode.Toggle));
        _sounds.Play(SoundCue.Start);
        StartLimitTimer();
        StateChanged?.Invoke();
    }

    private void StartLimitTimer()
    {
        _limitTimer?.Dispose();
        _limitTimer = _schedule(TimeSpan.FromSeconds(AppSettings.MaxRecordingSeconds), () =>
        {
            if (Phase != DictationPhase.Recording) return;
            AppLog.Write(FormattableString.Invariant($"recording limit reached ({AppSettings.MaxRecordingSeconds:0} s) — stopping"));
            _clipboardOnly = true;
            _ = FinishRecordingAsync();
        });
    }

    /// <summary>Esc or a key combination: the recording is discarded and nothing is inserted.</summary>
    public void Cancel()
    {
        if (Phase != DictationPhase.Recording) return;
        _limitTimer?.Dispose();
        _limitTimer = null;
        _recorder.Stop();
        Phase = DictationPhase.Idle;
        _startedAt = null;
        AudioLevel = 0;
        _hud.Show(new HudState(HudKind.Message, L.HudCancelled), TimeSpan.FromSeconds(0.7));
        _sounds.Play(SoundCue.Cancel);
        StateChanged?.Invoke();
    }

    public Task FinishRecordingAsync()
    {
        if (Phase != DictationPhase.Recording) return Task.CompletedTask;
        _limitTimer?.Dispose();
        _limitTimer = null;

        var clipboardOnly = _clipboardOnly;
        var lostMicrophone = _microphoneLost;
        _clipboardOnly = false;
        _microphoneLost = false;

        Phase = DictationPhase.Processing;
        _startedAt = null;
        AudioLevel = 0;
        _hud.Show(new HudState(HudKind.Processing));
        _sounds.Play(SoundCue.Stop);
        StateChanged?.Invoke();

        var releasedAt = DateTimeOffset.Now;
        LastRun = ProcessAsync(clipboardOnly, lostMicrophone, releasedAt);
        return LastRun;
    }

    private async Task ProcessAsync(bool clipboardOnly, bool lostMicrophone, DateTimeOffset releasedAt)
    {
        try
        {
            var samples = _recorder.Stop();

            // In tap-tap mode the dictation key is still down: wait for release, otherwise the insertion goes out with an extra key.
            await WaitForModifierReleaseAsync();

            // Absolute zero for a second or longer is not room silence but a closed microphone:
            // Windows answers like that when it denies apps access to the microphone, or it is switched off.
            if (!lostMicrophone && IsDigitalSilence(samples))
            {
                AppLog.Write("the microphone returned only zeros — access is probably denied in Windows settings");
                _hud.Show(new HudState(HudKind.Warning, L.HudMicSilent), TimeSpan.FromSeconds(4));
                return;
            }

            var voice = AudioMath.TrimSilence(samples);
            if (voice.Length <= 6_000)
            {
                _hud.Show(lostMicrophone
                        ? new HudState(HudKind.Warning, L.HudMicLost)
                        : new HudState(HudKind.Message, L.HudDidNotCatch),
                    TimeSpan.FromSeconds(lostMicrophone ? 2.5 : 1.2));
                return;
            }

            if (_engine.State != EngineState.Ready)
            {
                _hud.Show(new HudState(HudKind.Message, L.HudLoadingModel));
                await _engine.PrepareAsync();
            }

            var started = DateTimeOffset.Now;
            var result = await _engine.TranscribeAsync(
                voice, _settings.DictationLanguageCode, _settings.EffectiveAutoLanguages, _settings.SmartPunctuation);
            var elapsed = (DateTimeOffset.Now - started).TotalSeconds;
            // How long the user actually waited: from key release to finished text.
            var waited = (DateTimeOffset.Now - releasedAt).TotalSeconds;

            var text = TextCleaner.Clean(result.Text);
            if (_settings.SmartPunctuation) text = Punctuation.Improve(text, result.UsedLanguage);
            AppLog.Write(FormattableString.Invariant($"transcribed in {elapsed:0.00} s, waited {waited:0.00} s (audio {voice.Length / 16000.0:0.0} s, language {result.UsedLanguage}{(result.Confident ? "" : ", fallback")}), {text.Length} chars"));

            if (text.Length == 0)
            {
                _hud.Show(new HudState(HudKind.Message, L.HudDidNotCatch), TimeSpan.FromSeconds(1.2));
                return;
            }

            // History first (to disk), then the field: if insertion fails, the text is not lost.
            var item = RecentTranscription.Create(text, result.UsedLanguage, waited, voice.Length / 16000.0);
            _history.Add(item);
            Transcribed?.Invoke(item);

            if (clipboardOnly)
            {
                _inserter.CopyToClipboard(text);
                _hud.Show(new HudState(HudKind.Warning, L.HudRecordingLimit), TimeSpan.FromSeconds(4));
                AppLog.Write($"recording stopped at the limit — {text.Length} characters on the clipboard");
            }
            else if (await DeliverAsync(text))
            {
                AppLog.Write($"inserted {text.Length} characters");
                _hud.Show(new HudState(HudKind.Inserted, text.Length > 80 ? text[..80] : text), TimeSpan.FromSeconds(1.2));
            }
        }
        catch (ModelMissingException)
        {
            _hud.Show(new HudState(HudKind.Warning, L.HudModelMissing), TimeSpan.FromSeconds(3));
        }
        catch (Exception ex)
        {
            _hud.Show(new HudState(HudKind.Warning, L.HudTranscriptionFailed), TimeSpan.FromSeconds(2.5));
            AppLog.Write("recognition error: " + ex.GetType().Name + ": " + ex.Message);
        }
        finally
        {
            Phase = DictationPhase.Idle;
            StateChanged?.Invoke();
        }
    }

    /// <summary>Inserts text into the active field; if that fails, puts it on the clipboard and says so.</summary>
    public async Task<bool> DeliverAsync(string text)
    {
        var payload = _settings.AppendSpace ? text + " " : text;
        if (await _inserter.InsertAsync(payload, _settings.InsertMode)) return true;
        _inserter.CopyToClipboard(text);
        _hud.Show(new HudState(HudKind.Warning, L.HudCopiedInstead), TimeSpan.FromSeconds(2.8));
        AppLog.Write("insertion impossible — text copied to the clipboard");
        return false;
    }

    private static bool IsDigitalSilence(float[] samples)
    {
        if (samples.Length < AudioMath.TargetSampleRate) return false;
        foreach (var sample in samples)
            if (sample != 0f) return false;
        return true;
    }

    private async Task WaitForModifierReleaseAsync()
    {
        var deadline = DateTime.UtcNow.AddSeconds(1.2);
        while (_isHotkeyDown() && DateTime.UtcNow < deadline)
            await Task.Delay(15);
    }
}
