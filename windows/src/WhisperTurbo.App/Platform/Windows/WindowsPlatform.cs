using WhisperTurbo.Core;

namespace WhisperTurbo.App.Platform.Windows;

internal sealed class WindowsPlatform : IPlatform
{
    public bool IsWindows => true;
    public IAudioRecorder CreateRecorder() => new WasapiRecorder();
    public ITextInserter CreateInserter() => new WindowsTextInserter();
    public ISoundPlayer CreateSounds(AppSettings settings) => new WindowsSounds(settings);
    public IKeyboardHook CreateKeyboardHook() => new WindowsKeyboardHook();
    public IAutostart Autostart { get; } = new WindowsAutostart();
}
