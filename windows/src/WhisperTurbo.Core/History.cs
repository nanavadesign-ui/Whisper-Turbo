using System.Text.Json;

namespace WhisperTurbo.Core;

/// <summary>One recognised phrase in the history.</summary>
public sealed record RecentTranscription(
    Guid Id,
    string Text,
    string Language,
    double Duration,
    double AudioSeconds,
    DateTimeOffset Timestamp)
{
    public static RecentTranscription Create(string text, string language, double duration, double audioSeconds, DateTimeOffset? at = null)
        => new(Guid.NewGuid(), text, language, duration, audioSeconds, at ?? DateTimeOffset.Now);
}

/// <summary>The history on disk: only on this computer, no longer than the retention period.</summary>
public sealed class HistoryStore
{
    /// <summary>No more than this many phrases are kept in memory and on disk.</summary>
    public const int MaxItems = 50;

    /// <summary>How many phrases are kept in memory when on-disk storage is off.</summary>
    public const int SessionOnlyItems = 3;

    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = false };
    private readonly string? _path;

    public HistoryStore(string? path = null, bool inMemory = false)
        => _path = inMemory ? null : path ?? AppPaths.HistoryFile;

    /// <summary>Phrases not older than the retention, newest first.</summary>
    public static List<RecentTranscription> Pruned(
        IEnumerable<RecentTranscription> items, HistoryRetention retention, DateTimeOffset? now = null)
    {
        var sorted = items.OrderByDescending(i => i.Timestamp).ToList();
        if (retention.MaxAge() is not { } maxAge) return sorted.Take(SessionOnlyItems).ToList();

        var reference = now ?? DateTimeOffset.Now;
        return sorted.Where(i => reference - i.Timestamp <= maxAge).Take(MaxItems).ToList();
    }

    public List<RecentTranscription> Load(HistoryRetention retention)
    {
        if (_path is null) return [];
        if (retention == HistoryRetention.Off)
        {
            Erase();
            return [];
        }
        if (!File.Exists(_path)) return [];

        List<RecentTranscription>? items;
        try
        {
            items = JsonSerializer.Deserialize<List<RecentTranscription>>(File.ReadAllText(_path), JsonOptions);
        }
        catch (Exception ex) when (ex is JsonException or IOException)
        {
            items = null;
        }
        if (items is null)
        {
            AppLog.Write("history is corrupted — starting over");
            Erase();
            return [];
        }

        var kept = Pruned(items, retention);
        if (kept.Count != items.Count) Save(kept, retention);
        return kept;
    }

    public void Save(IEnumerable<RecentTranscription> items, HistoryRetention retention)
    {
        if (_path is null) return;
        if (retention == HistoryRetention.Off)
        {
            Erase();
            return;
        }
        try
        {
            var temp = _path + ".tmp";
            File.WriteAllText(temp, JsonSerializer.Serialize(items.ToList(), JsonOptions));
            File.Move(temp, _path, overwrite: true);
            AppPaths.MakePrivate(_path);
        }
        catch (IOException ex)
        {
            AppLog.Write("could not save the history: " + ex.Message);
        }
    }

    public void Erase()
    {
        if (_path is null) return;
        try { File.Delete(_path); }
        catch (IOException) { /* the file is missing or busy: not critical */ }
    }
}

/// <summary>The in-memory history over the file: adds phrases, drops expired ones, notifies the window of changes.</summary>
public sealed class HistoryService
{
    private readonly HistoryStore _store;
    private readonly AppSettings _settings;
    private List<RecentTranscription> _items;

    public HistoryService(HistoryStore store, AppSettings settings)
    {
        _store = store;
        _settings = settings;
        _items = store.Load(settings.HistoryRetention);
    }

    public IReadOnlyList<RecentTranscription> Items => _items;
    public event Action? Changed;

    public void Add(RecentTranscription item)
    {
        _items = HistoryStore.Pruned(_items.Prepend(item), _settings.HistoryRetention);
        _store.Save(_items, _settings.HistoryRetention);
        Changed?.Invoke();
    }

    /// <summary>Called when the retention changes and when the window opens: removes what has expired.</summary>
    public void Refresh()
    {
        var before = _items.Count;
        _items = HistoryStore.Pruned(_items, _settings.HistoryRetention);
        if (_settings.HistoryRetention == HistoryRetention.Off) _store.Erase();
        else _store.Save(_items, _settings.HistoryRetention);
        if (_items.Count != before) Changed?.Invoke();
    }

    public void Clear()
    {
        _items = [];
        _store.Erase();
        Changed?.Invoke();
    }
}

public static class HistoryTime
{
    /// <summary>Seconds with one decimal in the interface language's own style: "0,6 с" or "0.6 s", whatever the system's regional settings are.</summary>
    public static string Duration(double seconds, bool russian) =>
        russian
            ? seconds.ToString("0.0", System.Globalization.CultureInfo.GetCultureInfo("ru-RU")) + " с"
            : seconds.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture) + " s";

    /// <summary>A phrase's time for the list: "14:32", "Yesterday 14:32", "Mon 14:32".</summary>
    public static string Format(DateTimeOffset date, bool russian, DateTimeOffset? now = null)
    {
        var reference = now ?? DateTimeOffset.Now;
        var time = date.ToLocalTime().ToString("HH:mm");
        var day = date.ToLocalTime().Date;
        var today = reference.ToLocalTime().Date;
        if (day == today) return time;
        if (day == today.AddDays(-1)) return (russian ? "Вчера" : "Yesterday") + " " + time;

        var culture = new System.Globalization.CultureInfo(russian ? "ru-RU" : "en-US");
        var weekday = date.ToLocalTime().ToString("ddd", culture).TrimEnd('.');
        return weekday + " " + time;
    }
}
