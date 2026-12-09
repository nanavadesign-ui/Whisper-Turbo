using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Threading;
using WhisperTurbo.App;
using WhisperTurbo.App.Platform;
using WhisperTurbo.App.ViewModels;
using WhisperTurbo.App.Views;
using WhisperTurbo.Core;

// Usage: dotnet run --project windows/tools/UiPreview -- <folder for the PNGs>
// Every scene is rendered in English (<folder>/en) and Russian (<folder>/ru).
var output = args.Length > 0 ? args[0] : Path.Combine(Path.GetTempPath(), "whisperturbo-preview");
Directory.CreateDirectory(output);

// Everything lives in a temporary folder: the real settings and history are not touched.
var home = Path.Combine(Path.GetTempPath(), "whisperturbo-preview-home-" + Guid.NewGuid().ToString("N")[..8]);
Directory.CreateDirectory(home);
Environment.SetEnvironmentVariable("WHISPERTURBO_HOME", home);

AppBuilder.Configure<WhisperTurbo.App.App>()
    .UseSkia()
    .UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false })
    .SetupWithoutStarting();

Dispatcher.UIThread.Invoke(() =>
{
    foreach (var code in new[] { "en", "ru" })
    {
        var folder = Path.Combine(output, code);
        Directory.CreateDirectory(folder);
        Render(folder, home, code);
    }
});
Directory.Delete(home, recursive: true);
Console.WriteLine("done: " + output);
return 0;

static void Render(string output, string home, string lang)
{
    var ru = lang == "ru";

    // The states to look at by eye: (name, dark?, tab, height, preparation).
    var scenarios = new List<(string Name, bool Dark, int Tab, int Height, Action<AppHost> Setup)>
    {
        ("01-idle-ready-dark", true, 0, 760, h => { InstallModel(home, h); AddHistory(h, ru); }),
        ("02-idle-ready-light", false, 0, 760, h => { InstallModel(home, h); AddHistory(h, ru); }),
        ("03-model-missing", true, 0, 760, _ => { }),
        ("04-model-downloading", true, 0, 760, h =>
        {
            h.DownloadPhase = DownloadPhase.Downloading;
            h.Progress = new DownloadProgress(263_000_000, 574_041_195);
            h.Engine.MarkDownloading();
        }),
        ("05-model-failed", true, 0, 760, h =>
        {
            h.DownloadPhase = DownloadPhase.Failed;
            h.DownloadError = ru
                ? "Не удалось соединиться с сервером. Проверьте подключение к интернету."
                : "Could not reach the server. Check your internet connection.";
        }),
        ("06-recording-dark", true, 0, 760, h =>
        {
            InstallModel(home, h);
            h.Controller.Toggle();
        }),
        ("06-recording-light", false, 0, 760, h =>
        {
            InstallModel(home, h);
            h.Controller.Toggle();
        }),
        ("07-history-dark", true, 2, 760, h => { InstallModel(home, h); AddHistory(h, ru); }),
        ("07-history-light", false, 2, 760, h => { InstallModel(home, h); AddHistory(h, ru); }),
        ("08-history-empty", true, 2, 760, h => InstallModel(home, h)),
        ("09-settings-dark", true, 1, 2100, h => { InstallModel(home, h); AddHistory(h, ru); }),
        ("10-settings-light", false, 1, 2100, h => InstallModel(home, h)),
        ("12-auto-with-last-phrase", true, 0, 900, h =>
        {
            InstallModel(home, h);
            h.Settings.SpeechLanguage = "auto";
            h.Settings.AutoLanguages = ["ru", "en", "de"];
            AddHistory(h, ru);
        }),
    };

    foreach (var (name, dark, tab, height, setup) in scenarios)
    {
        Console.WriteLine($"scene {lang}/{name}");
        var settings = new AppSettings { UiLanguage = lang, SpeechLanguage = lang };
        File.Delete(Path.Combine(home, "history.json"));
        var host = new AppHost(new NullPlatform(), new SilentHud(), settings, new HistoryStore(inMemory: true));
        foreach (var file in Directory.GetFiles(Path.Combine(home, "models"))) File.Delete(file);
        host.Engine.RefreshInstalledState();
        setup(host);

        var window = new MainWindow(host) { Width = 560, Height = height };
        ((MainViewModel)window.DataContext!).TabIndex = tab;
        window.RequestedThemeVariant = dark ? ThemeVariant.Dark : ThemeVariant.Light;
        window.Show();
        Pump();
        if (name.Contains("recording"))
        {
            foreach (var level in new[] { 0.01f, 0.03f, 0.08f, 0.15f, 0.22f, 0.12f, 0.06f, 0.18f, 0.26f, 0.2f, 0.1f, 0.05f, 0.14f, 0.24f, 0.17f, 0.09f, 0.04f, 0.13f, 0.21f, 0.11f })
                host.SimulateLevel(level);
            Pump();
        }
        Save(window, Path.Combine(output, name + ".png"));
        window.Close();
        host.Dispose();
    }

    // The bar over the screen in every state.
    var hudSettings = new AppSettings { UiLanguage = lang, SpeechLanguage = lang };
    var l = Strings.For(hudSettings);
    var sentence = ru ? "Привет, как дела?" : "Can we move the review to Thursday?";
    var huds = new (string Name, HudState State, string Text)[]
    {
        ("hud-recording", new HudState(HudKind.Recording), l.HudRecording),
        ("hud-recording-toggle", new HudState(HudKind.Recording, IsToggle: true), l.HudRecordingToggle),
        ("hud-processing", new HudState(HudKind.Processing), l.HudProcessing),
        ("hud-inserted", new HudState(HudKind.Inserted, sentence), sentence),
        ("hud-warning", new HudState(HudKind.Warning, l.HudCopiedInstead), l.HudCopiedInstead),
        ("hud-message", new HudState(HudKind.Message, l.HudDidNotCatch), l.HudDidNotCatch),
    };
    foreach (var (name, state, text) in huds)
    {
        var hud = new HudWindow();
        hud.Present(state, text);
        if (state.Kind == HudKind.Recording)
            foreach (var level in new[] { 0.03f, 0.1f, 0.2f, 0.12f, 0.25f, 0.08f, 0.16f, 0.22f, 0.05f, 0.14f })
                hud.PushLevel(level);
        Pump();
        // Captured through the normal frame path at 2x (a scale transform on the capsule), so the text stays crisp.
        // The result sits on a black backdrop; the documentation script cuts the capsule out of it.
        var capsule = hud.FindControl<Border>("Root")!;
        var size = capsule.Bounds.Size;
        capsule.HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Left;
        capsule.VerticalAlignment = Avalonia.Layout.VerticalAlignment.Top;
        capsule.Width = size.Width;
        capsule.Height = size.Height;
        capsule.RenderTransformOrigin = RelativePoint.TopLeft;
        capsule.RenderTransform = new ScaleTransform(2, 2);
        hud.Width = size.Width * 2 + 48;
        hud.Height = size.Height * 2 + 48;
        Pump();
        Pump();
        hud.CaptureRenderedFrame()?.Save(Path.Combine(output, name + ".png"));
        hud.Close();
    }
}

static void InstallModel(string home, AppHost host)
{
    // An empty file of the right length: the app treats the model as downloaded, and it takes no disk space.
    var model = ModelCatalog.All[0];
    using (var file = File.Create(Path.Combine(home, "models", model.FileName))) file.SetLength(model.SizeBytes);
    host.Engine.RefreshInstalledState();
}

static void AddHistory(AppHost host, bool russian)
{
    var now = DateTimeOffset.Now;
    if (russian)
    {
        host.History.Add(RecentTranscription.Create("Давай перенесём созвон на четверг, в три часа дня. Я заранее отправлю заметки.", "ru", 1.2, 6.4, now.AddDays(-1).AddHours(-2)));
        host.History.Add(RecentTranscription.Create("Можешь прислать последние цифры до встречи?", "ru", 0.9, 3.8, now.AddMinutes(-42)));
        host.History.Add(RecentTranscription.Create("Привет, как дела?", "ru", 0.6, 1.9, now.AddMinutes(-3)));
    }
    else
    {
        host.History.Add(RecentTranscription.Create("Let's move the call to Thursday at three. I'll send the notes beforehand.", "en", 1.2, 6.4, now.AddDays(-1).AddHours(-2)));
        host.History.Add(RecentTranscription.Create("Can you send me the latest numbers before the meeting?", "en", 0.9, 3.8, now.AddMinutes(-42)));
        host.History.Add(RecentTranscription.Create("Thanks, that works for me.", "en", 0.6, 1.9, now.AddMinutes(-3)));
    }
}

static void Pump()
{
    // A couple of passes so layout, bindings and rendering run to the end.
    for (var i = 0; i < 4; i++)
    {
        Dispatcher.UIThread.RunJobs();
        AvaloniaHeadlessPlatform.ForceRenderTimerTick();
    }
}

static void Save(TopLevel window, string path) => SaveVisual(window, path);

static void SaveVisual(Visual visual, string path)
{
    // Rendered at 2x so the text stays crisp when the PNGs are used in documentation.
    const double scale = 2;
    var size = new PixelSize((int)Math.Ceiling(visual.Bounds.Width * scale), (int)Math.Ceiling(visual.Bounds.Height * scale));
    using var bitmap = new Avalonia.Media.Imaging.RenderTargetBitmap(size, new Vector(96 * scale, 96 * scale));
    bitmap.Render(visual);
    bitmap.Save(path);
}

internal sealed class SilentHud : IHud
{
    public void Show(HudState state, TimeSpan? autoHide = null) { }
    public void PushLevel(float level) { }
}
