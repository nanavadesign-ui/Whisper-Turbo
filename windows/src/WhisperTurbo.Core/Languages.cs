namespace WhisperTurbo.Core;

public sealed record LanguageInfo(string Code, string Short, string TitleRu, string TitleEn)
{
    public string Title(bool russian) => russian ? TitleRu : TitleEn;
}

/// <summary>Dictation languages. The same six as in the Mac version.</summary>
public static class LanguageCatalog
{
    /// <summary>The value of the "speech language" setting meaning the model detects the language.</summary>
    public const string Auto = "auto";

    public static readonly IReadOnlyList<LanguageInfo> All =
    [
        new("en", "EN", "English", "English"),
        new("ru", "RU", "Русский", "Russian"),
        new("de", "DE", "Deutsch", "German"),
        new("es", "ES", "Español", "Spanish"),
        new("fr", "FR", "Français", "French"),
        new("uk", "UK", "Українська", "Ukrainian")
    ];

    public static IReadOnlyList<string> Codes { get; } = All.Select(l => l.Code).ToArray();

    public static LanguageInfo? Find(string? code) => All.FirstOrDefault(l => l.Code == code);

    /// <summary>
    /// Keeps only known codes in canonical order; an empty or corrupted list means "all".
    /// </summary>
    public static string[] NormalizeAuto(IEnumerable<string>? raw)
    {
        var wanted = new HashSet<string>(raw ?? []);
        var filtered = Codes.Where(wanted.Contains).ToArray();
        return filtered.Length == 0 ? Codes.ToArray() : filtered;
    }

    /// <summary>The default speech language: the system language if supported, otherwise English.</summary>
    public static string DefaultSpeechLanguage(string? systemTwoLetterCode)
        => Codes.Contains(systemTwoLetterCode ?? "") ? systemTwoLetterCode! : "en";
}

/// <summary>Language choice after auto-detection when the user has narrowed the allowed list.</summary>
public static class AutoLanguage
{
    public abstract record Decision(string Language)
    {
        /// <summary>The model guessed a language from the list: take it as is.</summary>
        public sealed record Accept(string Language) : Decision(Language);

        /// <summary>A language outside the list: the text has to be recognised again with that language.</summary>
        public sealed record Redo(string Language) : Decision(Language);
    }

    public static Decision Decide(string detected, IReadOnlyList<string> allowed, string? remembered)
    {
        if (allowed.Contains(detected)) return new Decision.Accept(detected);
        if (remembered is not null && allowed.Contains(remembered)) return new Decision.Redo(remembered);
        return new Decision.Redo(allowed.Contains("ru") ? "ru" : allowed.FirstOrDefault() ?? "ru");
    }
}
