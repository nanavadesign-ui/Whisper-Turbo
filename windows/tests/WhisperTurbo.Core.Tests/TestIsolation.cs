using System.Runtime.CompilerServices;

namespace WhisperTurbo.Core.Tests;

/// <summary>
/// Keeps the tests away from the real app data: the log, settings and history of an installed copy
/// (on a Mac the same folder is used by the macOS app) must never be touched by a test run.
/// </summary>
internal static class TestIsolation
{
    [ModuleInitializer]
    internal static void RedirectAppData()
    {
        var folder = Path.Combine(Path.GetTempPath(), "whisperturbo-tests-" + Environment.ProcessId);
        Directory.CreateDirectory(folder);
        Environment.SetEnvironmentVariable("WHISPERTURBO_HOME", folder);
        AppDomain.CurrentDomain.ProcessExit += (_, _) =>
        {
            try { Directory.Delete(folder, recursive: true); }
            catch (IOException) { /* not critical */ }
        };
    }
}
