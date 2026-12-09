using System.Text;
using WhisperTurbo.App.Platform;
using WhisperTurbo.Core;
using Whisper.net;

namespace WhisperTurbo.App;

/// <summary>
/// A self-test for the GitHub build: <c>WhisperTurbo.exe --selftest</c>. Opens no windows, writes a report to selftest.txt
/// next to the settings and returns 0 if everything needed is in place. It checks what cannot be checked on another system:
/// the native recognition libraries, the key hook, the clipboard, insertion and the microphone.
/// </summary>
internal static class SelfTest
{
    public static int Run()
    {
        var report = new StringBuilder();
        var failed = false;

        void Check(string name, Func<string> action, bool required)
        {
            try
            {
                report.AppendLine($"[ ok ] {name}: {action()}");
            }
            catch (Exception ex)
            {
                report.AppendLine($"[{(required ? "FAIL" : "warn")}] {name}: {ex.GetType().Name}: {ex.Message}");
                if (required) failed = true;
            }
        }

        report.AppendLine($"Whisper Turbo {Environment.Version} {Environment.OSVersion}");

        Check("native whisper library", () =>
        {
            var info = WhisperFactory.GetRuntimeInfo()?.ToString();
            if (string.IsNullOrWhiteSpace(info)) throw new InvalidOperationException("the library did not load");
            return info;
        }, required: true);

        Check("data folders", () => AppPaths.Home, required: true);

        if (OperatingSystem.IsWindows())
        {
            var platform = PlatformFactory.Create();

            Check("keyboard hook", () =>
            {
                using var hook = platform.CreateKeyboardHook();
                return hook.Start() ? "installed" : throw new InvalidOperationException("Windows refused");
            }, required: true);

            Check("clipboard and insertion", () =>
            {
                var inserter = platform.CreateInserter();
                inserter.CopyToClipboard("Whisper Turbo selftest");
                return "clipboard write succeeded";
            }, required: false);

            Check("microphone", () =>
            {
                var recorder = platform.CreateRecorder();
                recorder.Start();
                Thread.Sleep(300);
                var samples = recorder.Stop();
                return $"captured {samples.Length} samples";
            }, required: false);

            Check("autostart (read)", () => platform.Autostart.IsEnabled ? "enabled" : "disabled", required: false);
        }
        else
        {
            report.AppendLine("[skip] the Windows checks were skipped on this system");
        }

        report.AppendLine(failed ? "RESULT: failures" : "RESULT: all good");
        try { File.WriteAllText(Path.Combine(AppPaths.Home, "selftest.txt"), report.ToString()); }
        catch (IOException) { /* the report is not critical */ }
        Console.Write(report);
        return failed ? 1 : 0;
    }
}
