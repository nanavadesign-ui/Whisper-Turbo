using Avalonia.Controls;
using WhisperTurbo.App.ViewModels;

namespace WhisperTurbo.App.Views;

public partial class MainWindow : Window
{
    private readonly AppHost? _host;

    public MainWindow()
    {
        InitializeComponent();
    }

    public MainWindow(AppHost host) : this()
    {
        _host = host;
        DataContext = new MainViewModel(host, () => Hide());
    }

    protected override void OnClosing(WindowClosingEventArgs e)
    {
        // The close button does not quit the app: it stays in the tray and waits for the dictation key. Quit is in the icon menu.
        // A Windows shutdown and quitting the app are not cancelled: otherwise the system would say the program is blocking shutdown.
        if (_host is { Quitting: false } && e.CloseReason == WindowCloseReason.WindowClosing && !e.IsProgrammatic)
        {
            e.Cancel = true;
            Hide();
            HiddenToTray?.Invoke();
        }
        base.OnClosing(e);
    }

    /// <summary>The window is hidden to the tray (a hint is shown once that the app keeps running).</summary>
    public event Action? HiddenToTray;
}
