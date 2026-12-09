using System.Diagnostics;
using System.Text;
using Whisper.net;

namespace WhisperTurbo.Core;

public enum EngineState
{
    /// <summary>There is no model file: it has to be downloaded.</summary>
    Missing,
    Downloading,
    /// <summary>The file exists but is not yet loaded into memory (loading starts on the first dictation or right at launch).</summary>
    NotLoaded,
    Loading,
    Ready,
    Failed
}

/// <param name="Confident">false if a fallback language was used (a short utterance or detection gave a language outside the list).</param>
public sealed record TranscriptionResult(string Text, string UsedLanguage, bool Confident);

public sealed class ModelMissingException : Exception
{
    public ModelMissingException() : base("The model has not been downloaded") { }
}

/// <summary>The recognition engine. Behind an interface so the dictation logic can be tested without a model.</summary>
public interface ISpeechEngine
{
    EngineState State { get; }
    string? FailureMessage { get; }
    event Action? StateChanged;

    Task PrepareAsync(CancellationToken cancellation = default);

    Task<TranscriptionResult> TranscribeAsync(
        float[] samples,
        string? language,
        IReadOnlyList<string> allowedLanguages,
        bool smartPunctuation,
        CancellationToken cancellation = default);
}

/// <summary>whisper.cpp through Whisper.net. The model is kept in memory, so recognition starts at once.</summary>
public sealed class WhisperEngine : ISpeechEngine, IDisposable
{
    /// <summary>Utterances shorter than this are too short to detect the language from sound.</summary>
    private const double ShortUtteranceSeconds = 1.5;

    /// <summary>
    /// Short punctuated samples: the model picks up the style of the prompt.
    /// Every prompt token costs time, so the samples are short.
    /// </summary>
    private static readonly Dictionary<string, string> PunctuationPrompts = new()
    {
        ["ru"] = "Привет! Как дела? Хорошо, спасибо.",
        ["uk"] = "Привіт! Як справи? Добре, дякую.",
        ["en"] = "Hello! How are you? Fine, thanks.",
        ["de"] = "Hallo! Wie geht's? Gut, danke.",
        ["es"] = "¡Hola! ¿Cómo estás? Bien, gracias.",
        ["fr"] = "Bonjour ! Comment ça va ? Bien, merci."
    };

    private readonly AppSettings _settings;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly Dictionary<string, WhisperProcessor> _processors = [];
    private readonly object _stateLock = new();
    private WhisperFactory? _factory;
    private Task? _loadTask;
    private string? _remembered;
    private EngineState _state = EngineState.Missing;

    public WhisperEngine(AppSettings settings)
    {
        _settings = settings;
        RefreshInstalledState();
    }

    public EngineState State => _state;
    public string? FailureMessage { get; private set; }
    public event Action? StateChanged;

    /// <summary>A description of the loaded library (CPU, GPU): for the log and the diagnostics window.</summary>
    public string RuntimeDescription { get; private set; } = "";

    private void SetState(EngineState state, string? failure = null)
    {
        _state = state;
        FailureMessage = failure;
        StateChanged?.Invoke();
    }

    /// <summary>After a download or a model change: checks the file and resets what was loaded.</summary>
    public void RefreshInstalledState()
    {
        lock (_stateLock)
        {
            DisposeLoaded();
            _loadTask = null;
            SetState(IsModelInstalled ? EngineState.NotLoaded : EngineState.Missing);
        }
    }

    public void MarkDownloading() => SetState(EngineState.Downloading);

    public bool IsModelInstalled
        => ModelCatalog.Find(_settings.ModelId) is { } model && ModelCatalog.IsInstalled(model);

    public Task PrepareAsync(CancellationToken cancellation = default)
    {
        lock (_stateLock)
        {
            if (_state == EngineState.Ready) return Task.CompletedTask;
            if (!IsModelInstalled) throw new ModelMissingException();
            return _loadTask ??= LoadAsync();
        }
    }

    private async Task LoadAsync()
    {
        SetState(EngineState.Loading);
        var model = ModelCatalog.Find(_settings.ModelId) ?? ModelCatalog.All[0];
        var path = ModelCatalog.PathFor(model);
        var started = Stopwatch.StartNew();

        // If the previous load did not finish (a GPU driver crashed the app), go without the GPU this time.
        var marker = AppPaths.LoadingMarker;
        if (File.Exists(marker) && _settings.UseGpu)
        {
            AppLog.Write("the previous model load did not finish — turning the GPU off");
            _settings.UseGpu = false;
            _settings.Save();
        }

        try
        {
            File.WriteAllText(marker, "");
            _factory = await Task.Run(() => WhisperFactory.FromPath(path, new WhisperFactoryOptions { UseGpu = _settings.UseGpu }));
            File.Delete(marker);
            RuntimeDescription = WhisperFactory.GetRuntimeInfo()?.ToString() ?? "";
            AppLog.Write(FormattableString.Invariant($"model {model.Id} loaded in {started.Elapsed.TotalSeconds:0.0} s; {RuntimeDescription}"));
            SetState(EngineState.Ready);
        }
        catch (Exception ex)
        {
            try { File.Delete(marker); } catch (IOException) { }
            lock (_stateLock) _loadTask = null;
            AppLog.Write("model failed to load: " + ex.Message);
            SetState(EngineState.Failed, ex.Message);
            throw;
        }
    }

    public async Task<TranscriptionResult> TranscribeAsync(
        float[] samples,
        string? language,
        IReadOnlyList<string> allowedLanguages,
        bool smartPunctuation,
        CancellationToken cancellation = default)
    {
        await PrepareAsync(cancellation);
        await _gate.WaitAsync(cancellation);
        try
        {
            // A single allowed language: there is nothing to detect.
            var fixedLanguage = language ?? (allowedLanguages.Count == 1 ? allowedLanguages[0] : null);
            if (fixedLanguage is not null)
            {
                var text = await RunAsync(samples, fixedLanguage, smartPunctuation, cancellation);
                _remembered = fixedLanguage;
                return new TranscriptionResult(text.Text, fixedLanguage, true);
            }

            // For very short utterances detection by sound is unreliable: use the language of the previous dictation.
            var seconds = samples.Length / (double)AudioMath.TargetSampleRate;
            if (seconds < ShortUtteranceSeconds && _remembered is not null && allowedLanguages.Contains(_remembered))
            {
                var text = await RunAsync(samples, _remembered, smartPunctuation, cancellation);
                return new TranscriptionResult(text.Text, _remembered, false);
            }

            var detected = await RunAsync(samples, null, smartPunctuation, cancellation);
            switch (AutoLanguage.Decide(detected.Language, allowedLanguages, _remembered))
            {
                case AutoLanguage.Decision.Accept accept:
                    _remembered = accept.Language;
                    return new TranscriptionResult(detected.Text, accept.Language, true);

                case AutoLanguage.Decision.Redo redo:
                    AppLog.Write($"language detected as {(detected.Language.Length == 0 ? "—" : detected.Language)}, which is outside the list — using {redo.Language}");
                    var again = await RunAsync(samples, redo.Language, smartPunctuation, cancellation);
                    _remembered = redo.Language;
                    return new TranscriptionResult(again.Text, redo.Language, false);
            }
            throw new InvalidOperationException();
        }
        finally
        {
            _gate.Release();
        }
    }

    private async Task<(string Text, string Language)> RunAsync(
        float[] samples, string? language, bool smartPunctuation, CancellationToken cancellation)
    {
        var processor = GetProcessor(language, smartPunctuation);
        // The heavy work runs on a background thread: the window and the bar do not freeze during recognition.
        return await Task.Run(async () =>
        {
            var text = new StringBuilder();
            var detected = language ?? "";
            await foreach (var segment in processor.ProcessAsync(samples, cancellation))
            {
                text.Append(segment.Text);
                if (language is null && detected.Length == 0 && !string.IsNullOrEmpty(segment.Language))
                    detected = segment.Language;
            }
            return (text.ToString().Trim(), detected);
        }, cancellation);
    }

    private WhisperProcessor GetProcessor(string? language, bool smartPunctuation)
    {
        // The punctuation prompt depends on the language, and with auto-detection the language is not known yet;
        // a foreign prompt would push the model towards the wrong language.
        var prompt = language is not null && smartPunctuation && PunctuationPrompts.TryGetValue(language, out var p) ? p : null;
        var key = $"{language ?? "auto"}|{prompt is not null}";
        if (_processors.TryGetValue(key, out var cached)) return cached;

        var builder = _factory!.CreateBuilder()
            .WithThreads(Math.Clamp(Environment.ProcessorCount / 2, 2, 8))
            // No context from the previous phrase: otherwise the last dictation leaks into the next.
            .WithNoContext()
            .WithTemperature(0f);

        builder = language is null ? builder.WithLanguageDetection() : builder.WithLanguage(language);
        if (prompt is not null) builder = builder.WithPrompt(prompt);

        var processor = builder.Build();
        _processors[key] = processor;
        return processor;
    }

    private void DisposeLoaded()
    {
        foreach (var processor in _processors.Values) processor.Dispose();
        _processors.Clear();
        _factory?.Dispose();
        _factory = null;
    }

    public void Dispose()
    {
        lock (_stateLock) DisposeLoaded();
        _gate.Dispose();
    }
}
