using WhisperTurbo.Core;

namespace WhisperTurbo.App.Platform;

/// <summary>System-wide key press capture. Events arrive on the UI thread.</summary>
public interface IKeyboardHook : IDisposable
{
    event Action<int>? KeyDown;
    event Action<int>? KeyUp;

    /// <summary>Installs the hook. false means the system refused.</summary>
    bool Start();

    /// <summary>Reinstalls the hook (after sleep or a lock Windows may have removed it).</summary>
    void Restart();
}

public interface IAutostart
{
    bool IsEnabled { get; }
    void Set(bool enabled);
}

/// <summary>Everything that depends on the operating system. On Windows the real devices, elsewhere stubs for the preview.</summary>
public interface IPlatform
{
    bool IsWindows { get; }
    IAudioRecorder CreateRecorder();
    ITextInserter CreateInserter();
    ISoundPlayer CreateSounds(AppSettings settings);
    IKeyboardHook CreateKeyboardHook();
    IAutostart Autostart { get; }
}

public static class PlatformFactory
{
    public static IPlatform Create() => OperatingSystem.IsWindows() ? new Windows.WindowsPlatform() : new NullPlatform();
}

/// <summary>Stubs: the app starts and draws on any system, but records and inserts nothing.</summary>
public sealed class NullPlatform : IPlatform
{
    public bool IsWindows => false;
    public IAudioRecorder CreateRecorder() => new NullRecorder();
    public ITextInserter CreateInserter() => new NullInserter();
    public ISoundPlayer CreateSounds(AppSettings settings) => new NullSounds();
    public IKeyboardHook CreateKeyboardHook() => new NullHook();
    public IAutostart Autostart { get; } = new NullAutostart();

    private sealed class NullRecorder : IAudioRecorder
    {
        public bool IsRecording { get; private set; }
        public event Action<float>? Level { add { } remove { } }
        public event Action? Interrupted { add { } remove { } }
        public void Start() => IsRecording = true;
        public float[] Stop() { IsRecording = false; return []; }
    }

    private sealed class NullInserter : ITextInserter
    {
        public Task<bool> InsertAsync(string text, InsertMode mode) => Task.FromResult(false);
        public void CopyToClipboard(string text) { }
    }

    private sealed class NullSounds : ISoundPlayer
    {
        public void Play(SoundCue cue) { }
    }

    private sealed class NullHook : IKeyboardHook
    {
        public event Action<int>? KeyDown { add { } remove { } }
        public event Action<int>? KeyUp { add { } remove { } }
        public bool Start() => true;
        public void Restart() { }
        public void Dispose() { }
    }

    private sealed class NullAutostart : IAutostart
    {
        public bool IsEnabled { get; private set; }
        public void Set(bool enabled) => IsEnabled = enabled;
    }
}
