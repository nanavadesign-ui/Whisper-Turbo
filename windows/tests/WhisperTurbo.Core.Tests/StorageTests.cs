using System.Text.Json;
using WhisperTurbo.Core;

namespace WhisperTurbo.Core.Tests;

/// <summary>The history, log, settings and model: everything that writes to disk.</summary>
public sealed class StorageTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "WhisperTurboTests-" + Guid.NewGuid());

    public StorageTests() => Directory.CreateDirectory(_dir);

    public void Dispose()
    {
        try { Directory.Delete(_dir, true); } catch (IOException) { }
    }

    private static RecentTranscription Item(string text, double agoSeconds, DateTimeOffset now)
        => RecentTranscription.Create(text, "ru", 1, 2, now.AddSeconds(-agoSeconds));

    // MARK: History

    [Fact]
    public void RetentionDropsOldPhrasesAndSortsNewestFirst()
    {
        var now = DateTimeOffset.Now;
        var items = new[]
        {
            Item("old", 3 * 24 * 3600, now),
            Item("yesterday", 20 * 3600, now),
            Item("now", 60, now)
        };
        Assert.Equal(new[] { "now", "yesterday" },
            HistoryStore.Pruned(items, HistoryRetention.OneDay, now).Select(i => i.Text));
    }

    [Fact]
    public void RetentionTwoDaysKeepsOneAndAHalfDayOldPhrase()
    {
        var now = DateTimeOffset.Now;
        var items = new[] { Item("a day and a half", 36 * 3600, now) };
        Assert.Empty(HistoryStore.Pruned(items, HistoryRetention.OneDay, now));
        Assert.Single(HistoryStore.Pruned(items, HistoryRetention.TwoDays, now));
    }

    [Fact]
    public void RetentionOffKeepsOnlyAFewInMemory()
    {
        var now = DateTimeOffset.Now;
        var items = Enumerable.Range(0, 10).Select(i => Item("phrase " + i, i, now));
        Assert.Equal(HistoryStore.SessionOnlyItems, HistoryStore.Pruned(items, HistoryRetention.Off, now).Count);
    }

    [Fact]
    public void HistoryIsCappedAtMaxItems()
    {
        var now = DateTimeOffset.Now;
        var items = Enumerable.Range(0, HistoryStore.MaxItems + 20).Select(i => Item("phrase " + i, i, now));
        Assert.Equal(HistoryStore.MaxItems, HistoryStore.Pruned(items, HistoryRetention.TwoDays, now).Count);
    }

    [Fact]
    public void HistoryRoundTripOnDisk()
    {
        var path = Path.Combine(_dir, "history.json");
        var store = new HistoryStore(path);
        store.Save([Item("hello", 10, DateTimeOffset.Now)], HistoryRetention.OneDay);

        Assert.Equal(new[] { "hello" }, store.Load(HistoryRetention.OneDay).Select(i => i.Text));
    }

    [Fact]
    public void TurningHistoryOffErasesTheFile()
    {
        var path = Path.Combine(_dir, "history.json");
        var store = new HistoryStore(path);
        store.Save([Item("secret", 1, DateTimeOffset.Now)], HistoryRetention.OneDay);
        Assert.True(File.Exists(path));

        Assert.Empty(store.Load(HistoryRetention.Off));
        Assert.False(File.Exists(path));
    }

    [Fact]
    public void CorruptHistoryStartsOverInsteadOfCrashing()
    {
        var path = Path.Combine(_dir, "history.json");
        File.WriteAllText(path, "not json");
        Assert.Empty(new HistoryStore(path).Load(HistoryRetention.TwoDays));
    }

    [Fact]
    public void HistoryServiceAddsAndClears()
    {
        var settings = new AppSettings { HistoryRetention = HistoryRetention.OneDay };
        var path = Path.Combine(_dir, "history.json");
        var history = new HistoryService(new HistoryStore(path), settings);
        var changes = 0;
        history.Changed += () => changes++;

        history.Add(RecentTranscription.Create("one", "en", 1, 1));
        history.Add(RecentTranscription.Create("two", "en", 1, 1));
        Assert.Equal(new[] { "two", "one" }, history.Items.Select(i => i.Text));

        history.Clear();
        Assert.Empty(history.Items);
        Assert.False(File.Exists(path));
        Assert.Equal(3, changes);
    }

    [Fact]
    public void HistoryTimeLabels()
    {
        var now = new DateTimeOffset(2026, 12, 7, 15, 0, 0, DateTimeOffset.Now.Offset);
        var today = new DateTimeOffset(2026, 12, 7, 9, 5, 0, now.Offset);
        var yesterday = new DateTimeOffset(2026, 12, 6, 22, 30, 0, now.Offset);

        Assert.Equal("09:05", HistoryTime.Format(today, true, now));
        Assert.Equal("Вчера 22:30", HistoryTime.Format(yesterday, true, now));
        Assert.Equal("Yesterday 22:30", HistoryTime.Format(yesterday, false, now));
    }

    [Fact]
    public void NumbersFollowTheInterfaceLanguageNotTheSystemCulture()
    {
        var saved = System.Globalization.CultureInfo.CurrentCulture;
        try
        {
            System.Globalization.CultureInfo.CurrentCulture = System.Globalization.CultureInfo.GetCultureInfo("de-DE");
            Assert.Equal("0.6 s", HistoryTime.Duration(0.64, russian: false));
            Assert.Equal("0,6 с", HistoryTime.Duration(0.64, russian: true));
            var big = new ModelInfo("m", "m.bin", 1_500_000_000, "Р", "E", "", "");
            Assert.Equal("1.5 GB", big.SizeTextEn);
            Assert.Equal("1,5 ГБ", big.SizeText);
        }
        finally
        {
            System.Globalization.CultureInfo.CurrentCulture = saved;
        }
    }

    // MARK: Log

    [Fact]
    public void LogIsAppendedAndRotatesWhenTooBig()
    {
        var path = Path.Combine(_dir, "log.txt");
        AppLog.Write("first", path);
        AppLog.Write("second", path);
        var text = File.ReadAllText(path);
        Assert.Contains("first", text);
        Assert.Contains("second", text);

        File.WriteAllBytes(path, new byte[AppLog.MaxBytes + 10]);
        AppLog.Write("after rotation", path);

        Assert.True(File.Exists(AppLog.ArchivePath(path)));
        var fresh = File.ReadAllText(path);
        Assert.Contains("after rotation", fresh);
        Assert.True(fresh.Length < 1_000);
    }

    // MARK: Settings

    [Fact]
    public void SettingsRoundTripAndNormalize()
    {
        var path = Path.Combine(_dir, "settings.json");
        var settings = AppSettings.Load(path);
        settings.Hotkey = HotkeyKey.RightShift;
        settings.SpeechLanguage = "auto";
        settings.AutoLanguages = ["uk", "zz", "ru"];
        settings.HistoryRetention = HistoryRetention.TwoDays;
        settings.Save();

        var again = AppSettings.Load(path);
        Assert.Equal(HotkeyKey.RightShift, again.Hotkey);
        Assert.Equal("auto", again.SpeechLanguage);
        Assert.Equal(new[] { "ru", "uk" }, again.AutoLanguages);
        Assert.Equal(HistoryRetention.TwoDays, again.HistoryRetention);
    }

    [Fact]
    public void BrokenSettingsFallBackToDefaults()
    {
        var path = Path.Combine(_dir, "settings.json");
        File.WriteAllText(path, "{ oops");
        var settings = AppSettings.Load(path);
        Assert.Equal(HotkeyKey.RightCtrl, settings.Hotkey);
        Assert.Equal(HistoryRetention.OneDay, settings.HistoryRetention);
    }

    [Fact]
    public void UnknownEnumValuesAreRepaired()
    {
        var path = Path.Combine(_dir, "settings.json");
        File.WriteAllText(path, JsonSerializer.Serialize(new { hotkey = 99, historyRetention = 7, modelId = "nope", speechLanguage = "zz" }));
        var settings = AppSettings.Load(path);
        Assert.Equal(HotkeyKey.RightCtrl, settings.Hotkey);
        Assert.Equal(HistoryRetention.OneDay, settings.HistoryRetention);
        Assert.Equal(ModelCatalog.DefaultId, settings.ModelId);
        Assert.NotNull(LanguageCatalog.Find(settings.SpeechLanguage));
    }

    [Fact]
    public void DictationLanguageCodeFollowsSettings()
    {
        var settings = new AppSettings { SpeechLanguage = "de" };
        Assert.Equal("de", settings.DictationLanguageCode);

        settings.SpeechLanguage = "auto";
        settings.AutoLanguages = ["ru", "en"];
        Assert.Null(settings.DictationLanguageCode);

        settings.AutoLanguages = ["ru"];
        Assert.Equal("ru", settings.DictationLanguageCode);
    }

    [Fact]
    public void HotkeysHaveDistinctVirtualKeys()
    {
        var keys = Enum.GetValues<HotkeyKey>().Select(k => k.VirtualKey()).ToArray();
        Assert.Equal(keys.Length, keys.Distinct().Count());
        Assert.Equal(0xA3, HotkeyKey.RightCtrl.VirtualKey());
        Assert.Equal(0xA5, HotkeyKey.RightAlt.VirtualKey());
        Assert.Equal(0xA1, HotkeyKey.RightShift.VirtualKey());
    }

    // MARK: Models

    [Fact]
    public void ModelCatalogIsConsistent()
    {
        Assert.NotNull(ModelCatalog.Find(ModelCatalog.DefaultId));
        Assert.Equal(ModelCatalog.All.Count, ModelCatalog.All.Select(m => m.Id).Distinct().Count());
        foreach (var model in ModelCatalog.All)
        {
            Assert.StartsWith("https://huggingface.co/", model.Url);
            Assert.EndsWith(".bin", model.FileName);
            Assert.True(model.SizeBytes > 10_000_000);
        }
    }

    [Fact]
    public async Task DownloaderResumesAndFinishesTheFile()
    {
        var model = new ModelInfo("t", "t.bin", 200, "t", "t", "", "");
        var payload = Enumerable.Range(0, 200).Select(i => (byte)i).ToArray();
        File.WriteAllBytes(Path.Combine(_dir, "t.bin.part"), payload[..80]);

        var handler = new FakeHandler(request =>
        {
            Assert.Equal(80, request.Headers.Range?.Ranges.First().From);
            var response = new HttpResponseMessage(System.Net.HttpStatusCode.PartialContent)
            {
                Content = new ByteArrayContent(payload[80..])
            };
            return response;
        });
        var downloader = new ModelDownloader(new HttpClient(handler));

        var reported = new List<DownloadProgress>();
        var path = await downloader.DownloadAsync(model, new Progress<DownloadProgress>(reported.Add), default, "https://example.test/t.bin", _dir);

        Assert.Equal(payload, File.ReadAllBytes(path));
        Assert.False(File.Exists(path + ".part"));
    }

    [Fact]
    public async Task DownloaderRejectsATruncatedFile()
    {
        var model = new ModelInfo("t", "t.bin", 1000, "t", "t", "", "");
        var handler = new FakeHandler(_ => new HttpResponseMessage(System.Net.HttpStatusCode.OK)
        {
            Content = new ByteArrayContent(new byte[100])
        });
        var downloader = new ModelDownloader(new HttpClient(handler));

        await Assert.ThrowsAsync<IncompleteDownloadException>(() =>
            downloader.DownloadAsync(model, null, default, "https://example.test/t.bin", _dir));
        Assert.False(File.Exists(Path.Combine(_dir, "t.bin")));
    }

    [Fact]
    public void ALostConnectionIsToldApartFromOtherFailures()
    {
        var socket = new System.Net.Sockets.SocketException(11001);
        Assert.True(DownloadFailure.IsNetwork(new HttpRequestException("No such host is known", socket)));
        Assert.True(DownloadFailure.IsNetwork(new HttpRequestException("An error occurred while sending the request")));
        Assert.True(DownloadFailure.IsNetwork(new IncompleteDownloadException()));

        Assert.False(DownloadFailure.IsNetwork(new HttpRequestException("Response status code does not indicate success: 503", null, System.Net.HttpStatusCode.ServiceUnavailable)));
        Assert.False(DownloadFailure.IsNetwork(new IOException("There is not enough space on the disk.")));
        Assert.False(DownloadFailure.IsNetwork(new UnauthorizedAccessException("Access to the path is denied.")));
    }

    [Fact]
    public void TheDownloadMessageIsPlainInBothLanguages()
    {
        var offline = new IncompleteDownloadException();
        foreach (var russian in new[] { false, true })
        {
            var texts = Strings.For(new AppSettings { UiLanguage = russian ? "ru" : "en" });
            Assert.Equal(texts.DownloadOffline, DownloadFailure.Describe(offline, texts));
            Assert.Equal("disk is full", DownloadFailure.Describe(new IOException("disk is full"), texts));
        }
    }

    private sealed class FakeHandler(Func<HttpRequestMessage, HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
            => Task.FromResult(respond(request));
    }
}
