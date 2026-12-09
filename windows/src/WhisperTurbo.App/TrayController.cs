using Avalonia;
using Avalonia.Controls;
using Avalonia.Platform;
using WhisperTurbo.Core;

namespace WhisperTurbo.App;

/// <summary>The notification area icon: recording state, quick actions and quit.</summary>
public sealed class TrayController : IDisposable
{
    private readonly AppHost _host;
    private readonly Action _quit;
    private readonly TrayIcon _tray;
    private readonly NativeMenuItem _open = new();
    private readonly NativeMenuItem _toggle = new();
    private readonly NativeMenuItem _quitItem = new();
    private readonly Dictionary<string, WindowIcon> _icons = [];
    private string _currentIcon = "";

    public TrayController(AppHost host, Action quit)
    {
        _host = host;
        _quit = quit;

        _open.Click += (_, _) => host.RequestShowWindow();
        _toggle.Click += (_, _) => host.Controller.Toggle();
        _quitItem.Click += (_, _) => _quit();

        _tray = new TrayIcon
        {
            Menu = new NativeMenu { _open, _toggle, new NativeMenuItemSeparator(), _quitItem }
        };
        _tray.Clicked += (_, _) => host.RequestShowWindow();

        host.StateChanged += Refresh;
        Refresh();
        TrayIcon.SetIcons(Application.Current!, new TrayIcons { _tray });
    }

    private WindowIcon Icon(string name)
    {
        if (_icons.TryGetValue(name, out var cached)) return cached;
        using var stream = AssetLoader.Open(new Uri($"avares://WhisperTurbo/Assets/{name}.png"));
        return _icons[name] = new WindowIcon(stream);
    }

    public void Refresh()
    {
        var l = _host.L;
        _open.Header = l.TrayOpen;
        _quitItem.Header = l.TrayQuit;

        var phase = _host.Controller.Phase;
        _toggle.Header = phase == DictationPhase.Recording ? l.TrayStop : l.TrayStart;
        _toggle.IsEnabled = phase != DictationPhase.Processing
                            && _host.Engine.State is not (EngineState.Missing or EngineState.Downloading or EngineState.Failed);

        var icon = phase switch
        {
            DictationPhase.Recording => "tray-recording",
            DictationPhase.Processing => "tray-processing",
            _ => "tray-idle"
        };
        if (icon != _currentIcon)
        {
            _currentIcon = icon;
            _tray.Icon = Icon(icon);
        }
        _tray.ToolTipText = phase switch
        {
            DictationPhase.Recording => l.HudRecording,
            DictationPhase.Processing => l.HudProcessing,
            _ => l.TrayTooltipReady
        };
    }

    public void Dispose()
    {
        _tray.IsVisible = false;
        _tray.Dispose();
    }
}
