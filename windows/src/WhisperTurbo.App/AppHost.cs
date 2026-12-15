using System.Net.NetworkInformation;
using Avalonia.Threading;
using WhisperTurbo.App.Platform;
using WhisperTurbo.Core;

namespace WhisperTurbo.App;

public enum DownloadPhase { None, Downloading, Failed }

/// <summary>
/// The assembled app: settings, history, recognition, key, recording and insertion.
/// The windows and the tray icon only show its state and call its methods.
/// </summary>
public sealed class AppHost : IDisposable
{
    private readonly IKeyboardHook _hook;
    private CancellationTokenSource? _downloadCancel;
    private readonly ModelDownloader _downloader = new();

    public AppHost(IPlatform platform, IHud hud, AppSettings? settings = null, HistoryStore? historyStore = null)
    {
        Platform = platform;
        Settings = settings ?? AppSettings.Load();
        History = new HistoryService(historyStore ?? new HistoryStore(), Settings);
        Engine = new WhisperEngine(Settings);
        Recorder = platform.CreateRecorder();
        Inserter = platform.CreateInserter();
        Sounds = platform.CreateSounds(Settings);

        DictationController? controller = null;
        Recognizer = new HotkeyRecognizer(Settings.Hotkey, () => controller?.Phase == DictationPhase.Recording);
        Controller = controller = new DictationController(
            Recorder, Engine, Inserter, hud, Sounds, Settings, History,
            Schedule, () => Recognizer.IsDown);

        Recognizer.Pressed += Controller.HotkeyPressed;
        Recognizer.Released += Controller.HotkeyReleased;
        Recognizer.Cancelled += Controller.Cancel;

        _hook = platform.CreateKeyboardHook();
        _hook.KeyDown += Recognizer.OnKeyDown;
        _hook.KeyUp += Recognizer.OnKeyUp;

        Recorder.Level += level => LevelChanged?.Invoke(level);
        Settings.Changed += OnSettingsChanged;
        Engine.StateChanged += () => Dispatcher.UIThread.Post(() => StateChanged?.Invoke());
        Controller.StateChanged += () => StateChanged?.Invoke();
    }

    public IPlatform Platform { get; }
    public AppSettings Settings { get; }
    public HistoryService History { get; }
    public WhisperEngine Engine { get; }
    public IAudioRecorder Recorder { get; }
    public ITextInserter Inserter { get; }
    public ISoundPlayer Sounds { get; }
    public HotkeyRecognizer Recognizer { get; }
    public DictationController Controller { get; }

    private Strings? _strings;
    private bool _stringsRussian;
    private HotkeyKey _stringsKey;

    /// <summary>The interface texts. While the language and key stay the same, the same object is returned: this tells the window the texts need no change.</summary>
    public Strings L
    {
        get
        {
            if (_strings is null || _stringsRussian != Settings.Russian || _stringsKey != Settings.Hotkey)
            {
                _stringsRussian = Settings.Russian;
                _stringsKey = Settings.Hotkey;
                _strings = Strings.For(Settings);
            }
            return _strings;
        }
    }

    /// <summary>The key hook is installed. false means Windows refused it (rare: another program or a policy block).</summary>
    public bool HotkeyAvailable { get; private set; } = true;

    // MARK: Model download

    public DownloadPhase DownloadPhase { get; internal set; }
    public DownloadProgress Progress { get; internal set; }
    public string? DownloadError { get; internal set; }

    /// <summary>The download stopped because there is no connection (it carries on by itself when the connection is back).</summary>
    public bool DownloadOffline { get; internal set; }

    /// <summary>Whether the window or the icon needs redrawing: the recording, model or settings state changed.</summary>
    public event Action? StateChanged;

    public event Action<float>? LevelChanged;

    /// <summary>A request to show the window (a second launch, the tray icon).</summary>
    public event Action? ShowWindowRequested;

    public bool Quitting { get; set; }

    public void RequestShowWindow() => ShowWindowRequested?.Invoke();

    /// <summary>For the preview tool: show an audio level without a microphone.</summary>
    internal void SimulateLevel(float level) => LevelChanged?.Invoke(level);

    /// <summary>For the preview tool: tell the window that the state changed.</summary>
    internal void NotifyStateChanged() => StateChanged?.Invoke();

    public void Start(bool backgroundLaunch)
    {
        HotkeyAvailable = _hook.Start();
        RememberSettingsBaseline();
        Engine.RefreshInstalledState();
        // Load the model into memory at once so the first dictation does not wait.
        if (Engine.IsModelInstalled) _ = LoadModelAsync();
        if (!backgroundLaunch) AppLog.Write("launch, window open");
        else AppLog.Write("launch in the background");
        StateChanged?.Invoke();
    }

    /// <summary>Windows may have removed the hook (sleep, screen lock): install it again.</summary>
    public void ReinstallHook()
    {
        _hook.Restart();
        Recognizer.Reset();
    }

    private async Task LoadModelAsync()
    {
        try { await Engine.PrepareAsync(); }
        catch (Exception) { /* the state and the cause are already in the engine and the log */ }
        StateChanged?.Invoke();
    }

    public async Task DownloadModelAsync(ModelInfo? model = null)
    {
        model ??= ModelCatalog.Find(Settings.ModelId) ?? ModelCatalog.All[0];
        if (DownloadPhase == DownloadPhase.Downloading) return;

        StopWaitingForNetwork();
        _lastDownloadAttempt = DateTime.UtcNow;
        _downloadCancel = new CancellationTokenSource();
        DownloadPhase = DownloadPhase.Downloading;
        DownloadError = null;
        DownloadOffline = false;
        Progress = new DownloadProgress(0, model.SizeBytes);
        Engine.MarkDownloading();
        StateChanged?.Invoke();

        var progress = new Progress<DownloadProgress>(p =>
        {
            Progress = p;
            StateChanged?.Invoke();
        });

        try
        {
            AppLog.Write($"downloading model {model.Id} ({model.SizeBytes / 1_000_000} MB)");
            await _downloader.DownloadAsync(model, progress, _downloadCancel.Token);
            AppLog.Write("model downloaded");
            DownloadPhase = DownloadPhase.None;
            Engine.RefreshInstalledState();
            StateChanged?.Invoke();
            await LoadModelAsync();
        }
        catch (OperationCanceledException)
        {
            DownloadPhase = DownloadPhase.None;
            Engine.RefreshInstalledState();
            AppLog.Write("download cancelled");
        }
        catch (Exception ex)
        {
            DownloadPhase = DownloadPhase.Failed;
            DownloadError = DownloadFailure.Describe(ex, L);
            DownloadOffline = DownloadFailure.IsNetwork(ex);
            Engine.RefreshInstalledState();
            AppLog.Write("download failed: " + ex.Message);
            // The part already received is kept: carry on by itself as soon as there is a connection again.
            if (DownloadFailure.IsNetwork(ex)) WaitForNetworkToResume(model);
        }
        finally
        {
            _downloadCancel?.Dispose();
            _downloadCancel = null;
            StateChanged?.Invoke();
        }
    }

    public void CancelDownload() => _downloadCancel?.Cancel();

    private ModelInfo? _resumeModel;
    private DateTime _lastDownloadAttempt = DateTime.MinValue;

    private void WaitForNetworkToResume(ModelInfo model)
    {
        if (_resumeModel is null) NetworkChange.NetworkAvailabilityChanged += OnNetworkAvailabilityChanged;
        _resumeModel = model;
    }

    private void StopWaitingForNetwork()
    {
        if (_resumeModel is null) return;
        NetworkChange.NetworkAvailabilityChanged -= OnNetworkAvailabilityChanged;
        _resumeModel = null;
    }

    private void OnNetworkAvailabilityChanged(object? sender, NetworkAvailabilityEventArgs e)
    {
        if (!e.IsAvailable) return;
        Dispatcher.UIThread.Post(() =>
        {
            // A network that has just come up is often not usable yet: do not retry more often than every few seconds.
            if (_resumeModel is { } model && DownloadPhase == DownloadPhase.Failed
                && (DateTime.UtcNow - _lastDownloadAttempt).TotalSeconds > 5)
            {
                AppLog.Write("the network is back — resuming the model download");
                _ = DownloadModelAsync(model);
            }
        });
    }

    // MARK: Settings

    private ModelInfo? _lastModel;
    private bool _lastGpu;

    private void OnSettingsChanged()
    {
        Recognizer.Key = Settings.Hotkey;

        // The model or the GPU changed: what was loaded must be reset and brought up again.
        var model = ModelCatalog.Find(Settings.ModelId);
        if (_lastModel is not null && (model != _lastModel || Settings.UseGpu != _lastGpu) && DownloadPhase != DownloadPhase.Downloading)
        {
            Engine.RefreshInstalledState();
            if (Engine.IsModelInstalled) _ = LoadModelAsync();
        }
        _lastModel = model;
        _lastGpu = Settings.UseGpu;
        StateChanged?.Invoke();
    }

    public void RememberSettingsBaseline()
    {
        _lastModel = ModelCatalog.Find(Settings.ModelId);
        _lastGpu = Settings.UseGpu;
    }

    // MARK: Actions from the window

    /// <summary>"Insert again" from the history: the window steps aside, focus returns to the previous program, then the insertion.</summary>
    public async Task InsertAgainAsync(string text, Action hideWindow)
    {
        hideWindow();
        await Task.Delay(450);
        await Controller.DeliverAsync(text);
    }

    private static IDisposable Schedule(TimeSpan delay, Action action)
    {
        var timer = new DispatcherTimer { Interval = delay };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            action();
        };
        timer.Start();
        return new TimerHandle(timer);
    }

    private sealed class TimerHandle(DispatcherTimer timer) : IDisposable
    {
        public void Dispose() => timer.Stop();
    }

    public void Dispose()
    {
        StopWaitingForNetwork();
        _downloadCancel?.Cancel();
        _hook.Dispose();
        Engine.Dispose();
    }
}
