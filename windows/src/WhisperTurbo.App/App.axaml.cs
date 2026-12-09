using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Threading;
using WhisperTurbo.App.Platform;
using WhisperTurbo.App.Views;
using WhisperTurbo.Core;

namespace WhisperTurbo.App;

public partial class App : Application
{
    private AppHost? _host;
    private MainWindow? _window;
    private TrayController? _tray;
    private HudController? _hud;
    private bool _hintShown;
    private DispatcherTimer? _hookWatchdog;

    public static SingleInstance? Instance { get; set; }

    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            // Closing the window must not end the app: it lives in the tray.
            desktop.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            var background = desktop.Args?.Contains("--background") == true;

            var settings = AppSettings.Load();
            _hud = new HudController(settings);
            _host = new AppHost(PlatformFactory.Create(), _hud, settings);
            _window = new MainWindow(_host);
            _window.HiddenToTray += OnHiddenToTray;
            _host.ShowWindowRequested += ShowWindow;
            _tray = new TrayController(_host, Quit);

            Instance?.Listen(() => Dispatcher.UIThread.Post(ShowWindow));
            WatchHook();

            _host.Start(background);
            if (!background) ShowWindow();
        }

        base.OnFrameworkInitializationCompleted();
    }

    private void ShowWindow()
    {
        if (_window is null) return;
        if (!_window.IsVisible) _window.Show();
        if (_window.WindowState == WindowState.Minimized)
            _window.WindowState = WindowState.Normal;
        _window.Activate();
    }

    /// <summary>The first time the window goes to the tray, say that dictation keeps working.</summary>
    private void OnHiddenToTray()
    {
        if (_hintShown || _host is null || _hud is null) return;
        _hintShown = true;
        _hud.Show(new HudState(HudKind.Message, _host.L.HudRunsInBackground), TimeSpan.FromSeconds(3));
    }

    /// <summary>
    /// After sleep, a screen lock or a timeout Windows may have quietly removed the keyboard hook, and nobody would report it.
    /// So every half minute, while the app is idle, install it again: this is cheap and misses nothing.
    /// </summary>
    private void WatchHook()
    {
        if (!OperatingSystem.IsWindows()) return;
        _hookWatchdog = new DispatcherTimer { Interval = TimeSpan.FromSeconds(30) };
        _hookWatchdog.Tick += (_, _) =>
        {
            if (_host is { } host && host.Controller.Phase == DictationPhase.Idle && !host.Recognizer.IsDown)
                host.ReinstallHook();
        };
        _hookWatchdog.Start();
    }

    private void Quit()
    {
        if (_host is null) return;
        _host.Quitting = true;
        _hookWatchdog?.Stop();
        _hud?.HideNow();
        _tray?.Dispose();
        _host.Dispose();
        Instance?.Dispose();
        (ApplicationLifetime as IClassicDesktopStyleApplicationLifetime)?.Shutdown();
    }
}
