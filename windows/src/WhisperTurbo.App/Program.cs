using Avalonia;
using WhisperTurbo.Core;

namespace WhisperTurbo.App;

public static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        AppDomain.CurrentDomain.UnhandledException += (_, e) => AppLog.Write("unhandled error: " + e.ExceptionObject);
        TaskScheduler.UnobservedTaskException += (_, e) =>
        {
            AppLog.Write("error in a background task: " + e.Exception.GetBaseException().Message);
            e.SetObserved();
        };

        if (args.Contains("--selftest")) return SelfTest.Run();

        using var instance = SingleInstance.Acquire();
        if (!instance.IsFirst)
        {
            instance.SignalFirst();
            return 0;
        }
        App.Instance = instance;

        return BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
    }

    public static AppBuilder BuildAvaloniaApp()
        => AppBuilder.Configure<App>()
            .UsePlatformDetect()
            .LogToTrace();
}
