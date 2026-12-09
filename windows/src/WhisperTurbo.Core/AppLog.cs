namespace WhisperTurbo.Core;

/// <summary>
/// The app's activity log. What you dictated must never appear in it: only durations,
/// languages, states and errors. The text lives in the history and is erased when its retention expires.
/// </summary>
public static class AppLog
{
    /// <summary>When the log grows beyond this size it moves to <c>log.old.txt</c>.</summary>
    public const int MaxBytes = 512 * 1024;

    private static readonly object Gate = new();

    public static void Write(string message, string? path = null)
    {
        path ??= AppPaths.LogFile;
        var line = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ") + " " + message + "\n";
        System.Diagnostics.Debug.WriteLine("Whisper Turbo: " + message);

        lock (Gate)
        {
            try
            {
                RotateIfNeeded(path);
                var existed = File.Exists(path);
                File.AppendAllText(path, line);
                if (!existed) AppPaths.MakePrivate(path);
            }
            catch (Exception)
            {
                // The log must never crash the app.
            }
        }
    }

    public static string ArchivePath(string path)
        => Path.Combine(Path.GetDirectoryName(path)!, "log.old.txt");

    private static void RotateIfNeeded(string path)
    {
        if (!File.Exists(path) || new FileInfo(path).Length <= MaxBytes) return;
        var archive = ArchivePath(path);
        if (File.Exists(archive)) File.Delete(archive);
        File.Move(path, archive);
    }
}
