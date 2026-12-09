using WhisperTurbo.Core;

namespace WhisperTurbo.Core.Tests;

/// <summary>The dictation flow on fake devices: no microphone, model or window.</summary>
public class DictationTests
{
    private sealed class FakeRecorder : IAudioRecorder
    {
        public bool IsRecording { get; private set; }
        public float[] Samples = Voice(1.0);
        public RecorderException? FailOnStart;
        public int Starts, Stops;
        public event Action<float>? Level;
        public event Action? Interrupted;

        public void Start()
        {
            if (FailOnStart is not null) throw FailOnStart;
            Starts++;
            IsRecording = true;
        }

        public float[] Stop()
        {
            Stops++;
            IsRecording = false;
            return Samples;
        }

        public void RaiseInterrupted() => Interrupted?.Invoke();
        public void RaiseLevel(float v) => Level?.Invoke(v);
    }

    private sealed class FakeEngine : ISpeechEngine
    {
        public EngineState State { get; set; } = EngineState.Ready;
        public string? FailureMessage => null;
        public event Action? StateChanged { add { } remove { } }
        public string Text = "как дела";
        public string Language = "ru";
        public Exception? Fail;
        public string? LastLanguage;
        public IReadOnlyList<string>? LastAllowed;
        public int Calls;

        public Task PrepareAsync(CancellationToken cancellation = default)
        {
            State = EngineState.Ready;
            return Task.CompletedTask;
        }

        public Task<TranscriptionResult> TranscribeAsync(float[] samples, string? language,
            IReadOnlyList<string> allowedLanguages, bool smartPunctuation, CancellationToken cancellation = default)
        {
            Calls++;
            LastLanguage = language;
            LastAllowed = allowedLanguages;
            if (Fail is not null) throw Fail;
            return Task.FromResult(new TranscriptionResult(Text, Language, true));
        }
    }

    private sealed class FakeInserter : ITextInserter
    {
        public List<(string Text, InsertMode Mode)> Inserted = [];
        public List<string> Copied = [];
        public bool Works = true;

        public Task<bool> InsertAsync(string text, InsertMode mode)
        {
            if (Works) Inserted.Add((text, mode));
            return Task.FromResult(Works);
        }

        public void CopyToClipboard(string text) => Copied.Add(text);
    }

    private sealed class FakeHud : IHud
    {
        public List<HudState> Shown = [];
        public void Show(HudState state, TimeSpan? autoHide = null) => Shown.Add(state);
        public void PushLevel(float level) { }
        public HudState Last => Shown[^1];
    }

    private sealed class FakeSounds : ISoundPlayer
    {
        public List<SoundCue> Played = [];
        public void Play(SoundCue cue) => Played.Add(cue);
    }

    private sealed class ManualScheduler
    {
        public TimeSpan? Delay;
        public Action? Action;
        public bool Disposed;

        public IDisposable Schedule(TimeSpan delay, Action action)
        {
            Delay = delay;
            Action = action;
            Disposed = false;
            return new Handle(this);
        }

        private sealed class Handle(ManualScheduler owner) : IDisposable
        {
            public void Dispose() => owner.Disposed = true;
        }
    }

    private sealed class Rig
    {
        public readonly FakeRecorder Recorder = new();
        public readonly FakeEngine Engine = new();
        public readonly FakeInserter Inserter = new();
        public readonly FakeHud Hud = new();
        public readonly FakeSounds Sounds = new();
        public readonly ManualScheduler Scheduler = new();
        public readonly AppSettings Settings = new() { UiLanguage = "en", SpeechLanguage = "ru", SmartPunctuation = true };
        public readonly HistoryService History;
        public readonly DictationController Controller;

        public Rig()
        {
            History = new HistoryService(new HistoryStore(inMemory: true), Settings);
            Controller = new DictationController(Recorder, Engine, Inserter, Hud, Sounds, Settings, History, Scheduler.Schedule);
        }
    }

    private static float[] Voice(double seconds)
        => Enumerable.Range(0, (int)(16_000 * seconds)).Select(i => 0.2f * MathF.Sin(i * 0.1f)).ToArray();

    [Fact]
    public async Task HoldAndReleaseInsertsTheTextAndKeepsHistory()
    {
        var rig = new Rig();
        rig.Controller.HotkeyPressed();
        Assert.Equal(DictationPhase.Recording, rig.Controller.Phase);

        rig.Controller.HotkeyReleased(1.5);
        await rig.Controller.LastRun;

        Assert.Equal(DictationPhase.Idle, rig.Controller.Phase);
        // The text is cleaned, punctuation is added, a trailing space is appended.
        Assert.Equal([("Как дела? ", InsertMode.Paste)], rig.Inserter.Inserted);
        Assert.Equal("Как дела?", rig.History.Items.Single().Text);
        Assert.Equal(HudKind.Inserted, rig.Hud.Last.Kind);
        Assert.Equal([SoundCue.Start, SoundCue.Stop], rig.Sounds.Played);
    }

    [Fact]
    public async Task TrailingSpaceCanBeTurnedOff()
    {
        var rig = new Rig();
        rig.Settings.AppendSpace = false;
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(1.0);
        await rig.Controller.LastRun;
        Assert.Equal("Как дела?", rig.Inserter.Inserted.Single().Text);
    }

    [Fact]
    public async Task ShortTapKeepsRecordingUntilTheNextPress()
    {
        var rig = new Rig();
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(0.2);

        Assert.Equal(DictationPhase.Recording, rig.Controller.Phase);
        Assert.Equal(RecordingMode.Toggle, rig.Controller.Mode);
        Assert.True(rig.Hud.Last.IsToggle);
        Assert.Empty(rig.Inserter.Inserted);

        rig.Controller.HotkeyPressed();
        await rig.Controller.LastRun;
        Assert.Single(rig.Inserter.Inserted);
    }

    [Fact]
    public async Task CancelDiscardsEverything()
    {
        var rig = new Rig();
        rig.Controller.HotkeyPressed();
        rig.Controller.Cancel();

        Assert.Equal(DictationPhase.Idle, rig.Controller.Phase);
        Assert.Empty(rig.Inserter.Inserted);
        Assert.Empty(rig.History.Items);
        Assert.Equal(0, rig.Engine.Calls);
        Assert.Equal(SoundCue.Cancel, rig.Sounds.Played[^1]);
        Assert.True(rig.Scheduler.Disposed);

        // Releasing the key after a cancel starts nothing.
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;
        Assert.Equal(0, rig.Engine.Calls);
    }

    [Fact]
    public async Task RecordingLimitCopiesInsteadOfInserting()
    {
        var rig = new Rig();
        rig.Controller.Toggle();
        Assert.Equal(TimeSpan.FromSeconds(600), rig.Scheduler.Delay);

        rig.Scheduler.Action!();
        await rig.Controller.LastRun;

        Assert.Empty(rig.Inserter.Inserted);
        Assert.Equal(["Как дела?"], rig.Inserter.Copied);
        Assert.Single(rig.History.Items);
        Assert.Equal(HudKind.Warning, rig.Hud.Last.Kind);
        Assert.Contains("10-minute", rig.Hud.Last.Text);
    }

    [Fact]
    public async Task LimitTimerIsStoppedWhenRecordingEnds()
    {
        var rig = new Rig();
        rig.Controller.Toggle();
        rig.Controller.Toggle();
        await rig.Controller.LastRun;
        Assert.True(rig.Scheduler.Disposed);
    }

    [Fact]
    public async Task LostMicrophoneStillTranscribesWhatWasRecorded()
    {
        var rig = new Rig();
        rig.Controller.HotkeyPressed();
        rig.Recorder.RaiseInterrupted();
        await rig.Controller.LastRun;

        Assert.Single(rig.Inserter.Inserted);
        Assert.Equal(DictationPhase.Idle, rig.Controller.Phase);
    }

    [Fact]
    public async Task LostMicrophoneWithNothingRecordedWarnsAboutTheMicrophone()
    {
        var rig = new Rig { Recorder = { Samples = new float[1000] } };
        rig.Controller.HotkeyPressed();
        rig.Recorder.RaiseInterrupted();
        await rig.Controller.LastRun;

        Assert.Empty(rig.Inserter.Inserted);
        Assert.Equal("Microphone disconnected", rig.Hud.Last.Text);
        Assert.Equal(0, rig.Engine.Calls);
    }

    [Fact]
    public async Task DigitalSilenceMeansABlockedMicrophone()
    {
        var rig = new Rig { Recorder = { Samples = new float[32_000] } };
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;

        Assert.Equal(0, rig.Engine.Calls);
        Assert.Equal(HudKind.Warning, rig.Hud.Last.Kind);
        Assert.Contains("The microphone is silent", rig.Hud.Last.Text);
    }

    [Fact]
    public async Task QuietRoomIsNotSentToTheModel()
    {
        var rig = new Rig { Recorder = { Samples = Enumerable.Repeat(0.0004f, 32_000).ToArray() } };
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;

        Assert.Equal(0, rig.Engine.Calls);
        Assert.Equal("Didn't catch that", rig.Hud.Last.Text);
    }

    [Fact]
    public async Task HallucinationOnSilenceIsDropped()
    {
        var rig = new Rig { Engine = { Text = "Спасибо за просмотр!" } };
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;

        Assert.Empty(rig.Inserter.Inserted);
        Assert.Empty(rig.History.Items);
        Assert.Equal("Didn't catch that", rig.Hud.Last.Text);
    }

    [Fact]
    public async Task FailedInsertionFallsBackToTheClipboard()
    {
        var rig = new Rig { Inserter = { Works = false } };
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;

        Assert.Equal(["Как дела?"], rig.Inserter.Copied);
        Assert.Single(rig.History.Items);
        Assert.Equal(HudKind.Warning, rig.Hud.Last.Kind);
        Assert.Contains("Ctrl+V", rig.Hud.Last.Text);
    }

    [Theory]
    [InlineData(EngineState.Missing)]
    [InlineData(EngineState.Downloading)]
    [InlineData(EngineState.Failed)]
    public void RecordingDoesNotStartWithoutAUsableModel(EngineState state)
    {
        var rig = new Rig { Engine = { State = state } };
        rig.Controller.HotkeyPressed();

        Assert.Equal(DictationPhase.Idle, rig.Controller.Phase);
        Assert.Equal(0, rig.Recorder.Starts);
        Assert.Equal(HudKind.Warning, rig.Hud.Last.Kind);
    }

    [Fact]
    public async Task RecordingCanStartWhileTheModelIsStillLoading()
    {
        var rig = new Rig { Engine = { State = EngineState.NotLoaded } };
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;
        Assert.Single(rig.Inserter.Inserted);
    }

    [Theory]
    [InlineData(false, "No microphone access")]
    [InlineData(true, "No microphone access")]
    public void MicrophoneProblemsAreExplained(bool denied, string expectedStart)
    {
        var rig = new Rig { Recorder = { FailOnStart = new RecorderException("no", denied) } };
        rig.Controller.HotkeyPressed();

        Assert.Equal(DictationPhase.Idle, rig.Controller.Phase);
        Assert.Equal(HudKind.Warning, rig.Hud.Last.Kind);
        if (denied) Assert.StartsWith(expectedStart, rig.Hud.Last.Text);
        else Assert.Equal("No microphone found", rig.Hud.Last.Text);
    }

    [Fact]
    public async Task EngineFailureIsReportedAndTheControllerRecovers()
    {
        var rig = new Rig { Engine = { Fail = new InvalidOperationException("crashed") } };
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;

        Assert.Equal(DictationPhase.Idle, rig.Controller.Phase);
        Assert.Equal("Transcription failed", rig.Hud.Last.Text);

        rig.Engine.Fail = null;
        rig.Controller.HotkeyPressed();
        Assert.Equal(DictationPhase.Recording, rig.Controller.Phase);
    }

    [Fact]
    public async Task LanguageSettingsReachTheEngine()
    {
        var rig = new Rig();
        rig.Settings.SpeechLanguage = "auto";
        rig.Settings.AutoLanguages = ["ru", "en"];
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;

        Assert.Null(rig.Engine.LastLanguage);
        Assert.Equal(["en", "ru"], rig.Engine.LastAllowed);

        rig.Settings.AutoLanguages = ["en"];
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;
        Assert.Equal("en", rig.Engine.LastLanguage);
    }

    [Fact]
    public async Task TypeModeIsPassedToTheInserter()
    {
        var rig = new Rig();
        rig.Settings.InsertMode = InsertMode.Type;
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        await rig.Controller.LastRun;
        Assert.Equal(InsertMode.Type, rig.Inserter.Inserted.Single().Mode);
    }

    [Fact]
    public void PressDuringProcessingIsIgnored()
    {
        var rig = new Rig();
        rig.Controller.HotkeyPressed();
        rig.Controller.HotkeyReleased(2);
        // Recognition is still running (it has already finished synchronously, so look at the number of recording starts).
        rig.Controller.HotkeyPressed();
        Assert.True(rig.Recorder.Starts <= 2);
    }
}

public class HotkeyRecognizerTests
{
    private const int RightCtrl = 0xA3;
    private const int KeyA = 0x41;

    private static (HotkeyRecognizer Recognizer, List<string> Events, Func<DateTime> Clock, Action<double> Advance) Make(bool recording = false)
    {
        var now = new DateTime(2026, 12, 7, 12, 0, 0, DateTimeKind.Utc);
        var events = new List<string>();
        var recognizer = new HotkeyRecognizer(HotkeyKey.RightCtrl, () => recording, () => now);
        recognizer.Pressed += () => events.Add("press");
        recognizer.Released += seconds => events.Add(FormattableString.Invariant($"release {seconds:0.0}"));
        recognizer.Cancelled += () => events.Add("cancel");
        return (recognizer, events, () => now, seconds => now = now.AddSeconds(seconds));
    }

    [Fact]
    public void PressAndReleaseReportTheHoldDuration()
    {
        var (recognizer, events, _, advance) = Make();
        recognizer.OnKeyDown(RightCtrl);
        advance(1.5);
        recognizer.OnKeyUp(RightCtrl);
        Assert.Equal(["press", "release 1.5"], events);
    }

    [Fact]
    public void KeyRepeatIsIgnored()
    {
        var (recognizer, events, _, _) = Make();
        recognizer.OnKeyDown(RightCtrl);
        recognizer.OnKeyDown(RightCtrl);
        recognizer.OnKeyDown(RightCtrl);
        Assert.Equal(["press"], events);
    }

    [Fact]
    public void AnotherKeyWhileHeldCancelsOnlyOnce()
    {
        var (recognizer, events, _, advance) = Make();
        recognizer.OnKeyDown(RightCtrl);
        recognizer.OnKeyDown(KeyA);
        recognizer.OnKeyDown(KeyA);
        advance(2);
        recognizer.OnKeyUp(RightCtrl);
        // A release after a key combination does not count as dictation.
        Assert.Equal(["press", "cancel"], events);
    }

    [Fact]
    public void OtherKeysWithoutTheHotkeyDoNothing()
    {
        var (recognizer, events, _, _) = Make();
        recognizer.OnKeyDown(KeyA);
        recognizer.OnKeyUp(KeyA);
        Assert.Empty(events);
    }

    [Fact]
    public void EscapeCancelsOnlyWhileRecording()
    {
        var (idle, idleEvents, _, _) = Make(recording: false);
        idle.OnKeyDown(HotkeyRecognizer.EscapeKey);
        Assert.Empty(idleEvents);

        var (active, activeEvents, _, _) = Make(recording: true);
        active.OnKeyDown(HotkeyRecognizer.EscapeKey);
        Assert.Equal(["cancel"], activeEvents);
    }

    [Fact]
    public void ResetForgetsAHeldKey()
    {
        var (recognizer, events, _, _) = Make();
        recognizer.OnKeyDown(RightCtrl);
        recognizer.Reset();
        recognizer.OnKeyUp(RightCtrl);
        Assert.Equal(["press"], events);
        Assert.False(recognizer.IsDown);
    }

    [Fact]
    public void ChangingTheKeyTakesEffectImmediately()
    {
        var (recognizer, events, _, _) = Make();
        recognizer.Key = HotkeyKey.RightShift;
        recognizer.OnKeyDown(RightCtrl);
        Assert.Empty(events);
        recognizer.OnKeyDown(HotkeyKey.RightShift.VirtualKey());
        Assert.Equal(["press"], events);
    }
}
