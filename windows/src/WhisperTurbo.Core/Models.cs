using System.Net.Http.Headers;

namespace WhisperTurbo.Core;

public sealed record ModelInfo(
    string Id,
    string FileName,
    long SizeBytes,
    string TitleRu,
    string TitleEn,
    string NoteRu,
    string NoteEn)
{
    public string Url => $"https://huggingface.co/ggerganov/whisper.cpp/resolve/main/{FileName}";
    public string Title(bool russian) => russian ? TitleRu : TitleEn;
    public string Note(bool russian) => russian ? NoteRu : NoteEn;
    // Numbers follow the interface language, not the regional settings of the system: "0,6 ГБ" but "0.6 GB".
    public string SizeText => SizeBytes >= 1_000_000_000
        ? $"{(SizeBytes / 1_000_000_000.0).ToString("0.0", System.Globalization.CultureInfo.GetCultureInfo("ru-RU"))} ГБ"
        : $"{SizeBytes / 1_000_000} МБ";
    public string SizeTextEn => SizeBytes >= 1_000_000_000
        ? $"{(SizeBytes / 1_000_000_000.0).ToString("0.0", System.Globalization.CultureInfo.InvariantCulture)} GB"
        : $"{SizeBytes / 1_000_000} MB";
}

/// <summary>Whisper models in ggml format (whisper.cpp), quantised: quality close to the full ones, 2–3 times smaller.</summary>
public static class ModelCatalog
{
    public const string DefaultId = "turbo";

    public static readonly IReadOnlyList<ModelInfo> All =
    [
        new("turbo", "ggml-large-v3-turbo-q5_0.bin", 574_041_195,
            "Точная", "Accurate",
            "Лучшее качество. Работает быстрее всего с видеокартой или мощным процессором.",
            "Best quality. Fastest with a graphics card or a strong CPU."),
        new("small", "ggml-small-q5_1.bin", 190_085_487,
            "Сбалансированная", "Balanced",
            "Заметно быстрее на обычном процессоре, чуть чаще ошибается.",
            "Much faster on a regular CPU, makes a few more mistakes."),
        new("base", "ggml-base-q5_1.bin", 59_707_625,
            "Быстрая", "Fast",
            "Для слабых компьютеров. Русский и редкие слова даются хуже.",
            "For older computers. Weaker on Russian and rare words.")
    ];

    public static ModelInfo? Find(string? id) => All.FirstOrDefault(m => m.Id == id);

    public static string PathFor(ModelInfo model) => Path.Combine(AppPaths.ModelsDirectory, model.FileName);

    /// <summary>The model is fully downloaded (size matches within 1 %; an incomplete download sits in .part).</summary>
    public static bool IsInstalled(ModelInfo model)
    {
        var path = PathFor(model);
        return File.Exists(path) && new FileInfo(path).Length >= model.SizeBytes * 0.99;
    }
}

public readonly record struct DownloadProgress(long Done, long Total)
{
    public double Fraction => Total <= 0 ? 0 : Math.Clamp((double)Done / Total, 0, 1);
}

/// <summary>Downloads a model from Hugging Face: resumable after a drop, into a temporary file, renamed at the end.</summary>
public sealed class ModelDownloader
{
    private readonly HttpClient _http;

    public ModelDownloader(HttpClient? http = null)
    {
        _http = http ?? new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
        if (_http.DefaultRequestHeaders.UserAgent.Count == 0)
            _http.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("WhisperTurbo", "1.0"));
    }

    public async Task<string> DownloadAsync(
        ModelInfo model,
        IProgress<DownloadProgress>? progress,
        CancellationToken cancellation,
        string? url = null,
        string? directory = null)
    {
        directory ??= AppPaths.ModelsDirectory;
        var target = Path.Combine(directory, model.FileName);
        var part = target + ".part";
        if (File.Exists(target) && new FileInfo(target).Length >= model.SizeBytes * 0.99) return target;

        var resumeFrom = File.Exists(part) ? new FileInfo(part).Length : 0;
        using var request = new HttpRequestMessage(HttpMethod.Get, url ?? model.Url);
        if (resumeFrom > 0) request.Headers.Range = new RangeHeaderValue(resumeFrom, null);

        using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellation);
        if (response.StatusCode == System.Net.HttpStatusCode.RequestedRangeNotSatisfiable)
        {
            // The file is already complete or corrupt: start over.
            File.Delete(part);
            return await DownloadAsync(model, progress, cancellation, url, directory);
        }
        response.EnsureSuccessStatusCode();

        // The server ignored Range and returned the whole file: write from the beginning.
        var resumed = response.StatusCode == System.Net.HttpStatusCode.PartialContent;
        if (!resumed) resumeFrom = 0;
        var total = (response.Content.Headers.ContentLength ?? model.SizeBytes - resumeFrom) + resumeFrom;

        await using (var source = await response.Content.ReadAsStreamAsync(cancellation))
        await using (var file = new FileStream(part, resumed ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.None, 1 << 20, useAsync: true))
        {
            var buffer = new byte[1 << 20];
            var done = resumeFrom;
            int read;
            while ((read = await source.ReadAsync(buffer, cancellation)) > 0)
            {
                await file.WriteAsync(buffer.AsMemory(0, read), cancellation);
                done += read;
                progress?.Report(new DownloadProgress(done, total));
            }
        }

        if (new FileInfo(part).Length < model.SizeBytes * 0.99)
            throw new IOException("The model file was not downloaded completely. Please try again.");

        File.Move(part, target, overwrite: true);
        return target;
    }
}
