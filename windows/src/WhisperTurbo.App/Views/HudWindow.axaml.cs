using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Threading;
using WhisperTurbo.App.Platform.Windows;
using WhisperTurbo.Core;

namespace WhisperTurbo.App.Views;

public partial class HudWindow : Window
{
    private static readonly IBrush RedBrush = new SolidColorBrush(Color.Parse("#FF4F6D"));
    private static readonly IBrush GreenBrush = new SolidColorBrush(Color.Parse("#3DD68C"));
    private static readonly IBrush AmberBrush = new SolidColorBrush(Color.Parse("#FFC93C"));
    private static readonly IBrush VioletBrush = new SolidColorBrush(Color.Parse("#B7A0FF"));

    public HudWindow()
    {
        InitializeComponent();
        Opened += (_, _) => MakeNonInteractive();
    }

    /// <summary>Shows a state. The text is already localised by the caller.</summary>
    public void Present(HudState state, string text)
    {
        var recording = state.Kind == HudKind.Recording;
        var processing = state.Kind == HudKind.Processing;

        Meter.IsVisible = recording;
        Spinner.IsVisible = processing;
        Dot.IsVisible = !processing;
        Dot.Fill = state.Kind switch
        {
            HudKind.Recording => RedBrush,
            HudKind.Inserted => GreenBrush,
            HudKind.Warning => AmberBrush,
            _ => VioletBrush
        };
        Dot.IsVisible = !processing && state.Kind != HudKind.Message;
        Label.Text = text;
        if (recording) Meter.Level = 0;

        if (!IsVisible) Show();
        Reposition();
    }

    public void PushLevel(float level)
    {
        if (Meter.IsVisible) Meter.Level = level;
    }

    /// <summary>At the bottom centre of the screen the cursor is on: that is where a person who is dictating usually looks.</summary>
    private void Reposition()
    {
        Root.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var size = Root.DesiredSize;
        Width = size.Width;
        Height = size.Height;

        var screen = FindScreen();
        if (screen is null) return;

        var scale = screen.Scaling;
        var area = screen.WorkingArea;
        var x = area.X + (int)((area.Width - size.Width * scale) / 2);
        var y = area.Y + area.Height - (int)((size.Height + 40) * scale);
        Position = new PixelPoint(x, y);
    }

    private Avalonia.Platform.Screen? FindScreen()
    {
        if (OperatingSystem.IsWindows() && Native.GetCursorPos(out var point))
            return Screens.ScreenFromPoint(new PixelPoint(point.X, point.Y)) ?? Screens.Primary;
        return Screens.Primary;
    }

    /// <summary>The bar does not take focus and lets clicks pass through: you can dictate into any window.</summary>
    private void MakeNonInteractive()
    {
        if (!OperatingSystem.IsWindows()) return;
        var handle = TryGetPlatformHandle()?.Handle ?? 0;
        if (handle == 0) return;
        var style = Native.GetWindowLongPtr(handle, Native.GWL_EXSTYLE);
        Native.SetWindowLongPtr(handle, Native.GWL_EXSTYLE,
            style | Native.WS_EX_NOACTIVATE | Native.WS_EX_TOOLWINDOW | Native.WS_EX_TRANSPARENT);
    }
}

/// <summary>The bar as a dictation device: shows states and hides by itself.</summary>
public sealed class HudController(AppSettings settings) : IHud
{
    private HudWindow? _window;
    private DispatcherTimer? _hideTimer;

    public void Show(HudState state, TimeSpan? autoHide = null)
    {
        Dispatcher.UIThread.Post(() =>
        {
            var l = Strings.For(settings);
            _window ??= new HudWindow();
            var text = state.Kind switch
            {
                HudKind.Recording => state.IsToggle ? l.HudRecordingToggle : l.HudRecording,
                HudKind.Processing => l.HudProcessing,
                _ => state.Text ?? ""
            };
            _window.Present(state, text);

            _hideTimer?.Stop();
            _hideTimer = null;
            if (autoHide is { } delay)
            {
                _hideTimer = new DispatcherTimer { Interval = delay };
                _hideTimer.Tick += (_, _) =>
                {
                    _hideTimer?.Stop();
                    _window?.Hide();
                };
                _hideTimer.Start();
            }
        });
    }

    public void PushLevel(float level) => Dispatcher.UIThread.Post(() => _window?.PushLevel(level));

    public void HideNow()
    {
        _hideTimer?.Stop();
        _window?.Hide();
    }
}
