namespace WhisperTurbo.Core;

/// <summary>Where the app keeps its files. Everything lives in the user's folder, nothing is written elsewhere.</summary>
public static class AppPaths
{
    /// <summary>For tests and a portable install the folder can be overridden with the WHISPERTURBO_HOME variable.</summary>
    public static string Home
    {
        get
        {
            var overridden = Environment.GetEnvironmentVariable("WHISPERTURBO_HOME");
            var path = !string.IsNullOrWhiteSpace(overridden)
                ? overridden
                : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "WhisperTurbo");
            Directory.CreateDirectory(path);
            return path;
        }
    }

    public static string ModelsDirectory
    {
        get
        {
            var path = Path.Combine(Home, "models");
            Directory.CreateDirectory(path);
            return path;
        }
    }

    public static string SettingsFile => Path.Combine(Home, "settings.json");
    public static string HistoryFile => Path.Combine(Home, "history.json");
    public static string LogFile => Path.Combine(Home, "log.txt");

    /// <summary>A marker file "the model is loading now": if the app crashed while loading, next time it runs without the GPU.</summary>
    public static string LoadingMarker => Path.Combine(Home, "loading.marker");

    /// <summary>Closes the file to other users on Mac and Linux (on Windows the profile folder's rights suffice).</summary>
    public static void MakePrivate(string path)
    {
        if (OperatingSystem.IsWindows()) return;
        try { File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite); }
        catch (IOException) { /* not critical */ }
    }
}
