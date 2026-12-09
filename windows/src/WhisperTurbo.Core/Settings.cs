using System.Text.Json;
using System.Text.Json.Serialization;

namespace WhisperTurbo.Core;

public enum HotkeyKey
{
    RightCtrl,
    RightAlt,
    RightShift
}

public static class HotkeyKeyInfo
{
    /// <summary>The Windows virtual key code (VK_RCONTROL, VK_RMENU, VK_RSHIFT).</summary>
    public static int VirtualKey(this HotkeyKey key) => key switch
    {
        HotkeyKey.RightCtrl => 0xA3,
        HotkeyKey.RightAlt => 0xA5,
        HotkeyKey.RightShift => 0xA1,
        _ => 0xA3
    };

    public static string Title(this HotkeyKey key, bool russian) => key switch
    {
        HotkeyKey.RightCtrl => russian ? "Правый Ctrl" : "Right Ctrl",
        HotkeyKey.RightAlt => russian ? "Правый Alt" : "Right Alt",
        HotkeyKey.RightShift => russian ? "Правый Shift" : "Right Shift",
        _ => key.ToString()
    };
}

public enum InsertMode
{
    /// <summary>Through the clipboard and Ctrl+V; the previous clipboard contents are restored.</summary>
    Paste,
    /// <summary>Typing character by character: the clipboard is not touched.</summary>
    Type
}

/// <summary>How long to keep the history on disk: none, 1 day (default) or 2 days. Longer is deliberately not offered.</summary>
public enum HistoryRetention
{
    Off = 0,
    OneDay = 1,
    TwoDays = 2
}

public static class HistoryRetentionInfo
{
    public static TimeSpan? MaxAge(this HistoryRetention retention)
        => retention == HistoryRetention.Off ? null : TimeSpan.FromDays((int)retention);
}

/// <summary>The user's settings. Stored in settings.json next to the app's other files.</summary>
public sealed class AppSettings
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        Converters = { new JsonStringEnumConverter() }
    };

    private string? _path;

    /// <summary>"ru" or "en". Empty means the system language.</summary>
    public string? UiLanguage { get; set; }

    /// <summary>The speech language code or "auto".</summary>
    public string SpeechLanguage { get; set; } = "";

    /// <summary>The languages auto-detection chooses from.</summary>
    public string[] AutoLanguages { get; set; } = [];

    public HotkeyKey Hotkey { get; set; } = HotkeyKey.RightCtrl;
    public InsertMode InsertMode { get; set; } = InsertMode.Paste;
    public bool AppendSpace { get; set; } = true;
    public bool PlaySounds { get; set; } = true;
    public bool SmartPunctuation { get; set; } = true;
    public bool UseGpu { get; set; } = true;
    public HistoryRetention HistoryRetention { get; set; } = HistoryRetention.OneDay;
    public string ModelId { get; set; } = "turbo";

    /// <summary>A press shorter than this threshold counts as a "tap": recording continues until the next press.</summary>
    public const double TapThresholdSeconds = 0.35;

    /// <summary>The limit of one recording. A forgotten recording must not pile up memory and insert ten minutes of text into a random window.</summary>
    public const double MaxRecordingSeconds = 600;

    public event Action? Changed;

    [JsonIgnore]
    public bool Russian => string.Equals(EffectiveUiLanguage, "ru", StringComparison.OrdinalIgnoreCase);

    [JsonIgnore]
    public string EffectiveUiLanguage
        => UiLanguage is "ru" or "en"
            ? UiLanguage
            : System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ru" ? "ru" : "en";

    /// <summary>The allowed auto-detection languages (always a non-empty list of known codes).</summary>
    [JsonIgnore]
    public string[] EffectiveAutoLanguages => LanguageCatalog.NormalizeAuto(AutoLanguages);

    /// <summary>
    /// The language to pass to recognition: the one chosen by hand; with auto-detection and a single
    /// allowed language that one (there is nothing to detect, and it is faster); otherwise null and the model decides.
    /// </summary>
    [JsonIgnore]
    public string? DictationLanguageCode
    {
        get
        {
            if (SpeechLanguage != LanguageCatalog.Auto && LanguageCatalog.Find(SpeechLanguage) is { } fixedLanguage)
                return fixedLanguage.Code;
            var allowed = EffectiveAutoLanguages;
            return allowed.Length == 1 ? allowed[0] : null;
        }
    }

    public void NotifyChanged() => Changed?.Invoke();

    public static AppSettings Load(string? path = null)
    {
        path ??= AppPaths.SettingsFile;
        AppSettings settings;
        try
        {
            settings = File.Exists(path)
                ? JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(path), JsonOptions) ?? new AppSettings()
                : new AppSettings();
        }
        catch (Exception ex) when (ex is JsonException or IOException)
        {
            AppLog.Write("settings are corrupted — using defaults");
            settings = new AppSettings();
        }

        settings._path = path;
        settings.Normalize();
        return settings;
    }

    private void Normalize()
    {
        AutoLanguages = LanguageCatalog.NormalizeAuto(AutoLanguages);
        if (SpeechLanguage != LanguageCatalog.Auto && LanguageCatalog.Find(SpeechLanguage) is null)
            SpeechLanguage = LanguageCatalog.DefaultSpeechLanguage(
                System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName);
        if (!Enum.IsDefined(Hotkey)) Hotkey = HotkeyKey.RightCtrl;
        if (!Enum.IsDefined(HistoryRetention)) HistoryRetention = HistoryRetention.OneDay;
        if (ModelCatalog.Find(ModelId) is null) ModelId = ModelCatalog.DefaultId;
    }

    /// <summary>Writes the settings to disk (atomically) and notifies subscribers.</summary>
    public void Save()
    {
        Normalize();
        if (_path is not null)
        {
            try
            {
                var temp = _path + ".tmp";
                File.WriteAllText(temp, JsonSerializer.Serialize(this, JsonOptions));
                File.Move(temp, _path, overwrite: true);
            }
            catch (IOException ex)
            {
                AppLog.Write("could not save the settings: " + ex.Message);
            }
        }
        Changed?.Invoke();
    }
}
