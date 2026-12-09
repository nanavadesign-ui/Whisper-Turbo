namespace WhisperTurbo.Core;

/// <summary>
/// Turns a stream of key presses into dictation events: "held", "released", "cancel".
/// Independent of Windows: the platform layer passes key codes in here.
/// A port of the <c>HotkeyMonitor</c> logic from the Mac version.
/// </summary>
public sealed class HotkeyRecognizer
{
    public const int EscapeKey = 0x1B;

    private readonly Func<DateTime> _now;
    private DateTime _pressedAt;
    private bool _cancelledForThisPress;

    public HotkeyRecognizer(HotkeyKey key, Func<bool> isRecording, Func<DateTime>? now = null)
    {
        Key = key;
        IsRecording = isRecording;
        _now = now ?? (() => DateTime.UtcNow);
    }

    public HotkeyKey Key { get; set; }
    public Func<bool> IsRecording { get; }

    /// <summary>The dictation key is currently held.</summary>
    public bool IsDown { get; private set; }

    public event Action? Pressed;

    /// <summary>The argument is how many seconds the key was held.</summary>
    public event Action<double>? Released;

    public event Action? Cancelled;

    public void OnKeyDown(int virtualKey)
    {
        if (virtualKey == Key.VirtualKey())
        {
            // Auto-repeat while held sends the same press again: ignore it.
            if (IsDown) return;
            IsDown = true;
            _pressedAt = _now();
            _cancelledForThisPress = false;
            Pressed?.Invoke();
            return;
        }

        if (virtualKey == EscapeKey && IsRecording())
        {
            Cancelled?.Invoke();
            return;
        }

        // The dictation key is already held and the user pressed something else: that is a keyboard shortcut, not dictation.
        if (IsDown && !_cancelledForThisPress)
        {
            _cancelledForThisPress = true;
            Cancelled?.Invoke();
        }
    }

    public void OnKeyUp(int virtualKey)
    {
        if (virtualKey != Key.VirtualKey() || !IsDown) return;
        IsDown = false;
        var seconds = (_now() - _pressedAt).TotalSeconds;
        if (_cancelledForThisPress) return;
        Released?.Invoke(seconds);
    }

    /// <summary>Resets the state (after sleep, a layout change, a lost hook).</summary>
    public void Reset()
    {
        IsDown = false;
        _cancelledForThisPress = false;
    }
}
