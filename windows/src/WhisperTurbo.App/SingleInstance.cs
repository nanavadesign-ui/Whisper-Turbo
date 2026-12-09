namespace WhisperTurbo.App;

/// <summary>
/// One copy of the app per user. A second copy does not open itself but asks the first to show its window:
/// so the Start menu shortcut always leads to the dictation that is already running.
/// </summary>
public sealed class SingleInstance : IDisposable
{
    private const string MutexName = @"Local\WhisperTurbo.SingleInstance";
    private const string ShowEventName = @"Local\WhisperTurbo.ShowWindow";

    private Mutex? _mutex;
    private EventWaitHandle? _showEvent;
    private Thread? _listener;
    private volatile bool _disposed;

    public bool IsFirst { get; private set; } = true;

    public static SingleInstance Acquire()
    {
        var instance = new SingleInstance();
        // Named objects exist only on Windows; on other systems (the preview) any number of copies may run.
        if (!OperatingSystem.IsWindows()) return instance;

        instance._mutex = new Mutex(true, MutexName, out var created);
        instance.IsFirst = created;
        instance._showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEventName);
        return instance;
    }

    /// <summary>The second copy: ask the first to show its window.</summary>
    public void SignalFirst() => _showEvent?.Set();

    /// <summary>The first copy: call the action every time a second one is launched.</summary>
    public void Listen(Action onShowRequested)
    {
        if (_showEvent is null) return;
        _listener = new Thread(() =>
        {
            while (!_disposed)
            {
                if (!_showEvent.WaitOne(500)) continue;
                if (!_disposed) onShowRequested();
            }
        })
        { IsBackground = true, Name = "single-instance" };
        _listener.Start();
    }

    public void Dispose()
    {
        _disposed = true;
        try { if (IsFirst) _mutex?.ReleaseMutex(); } catch (ApplicationException) { }
        _mutex?.Dispose();
        _showEvent?.Dispose();
    }
}
