using System.Text.RegularExpressions;

namespace WhisperTurbo.Core;

/// <summary>
/// A punctuation safety net: Whisper large-v3-turbo often loses "?" and "!" on short phrases.
/// A port of <c>Punctuation.swift</c> from the Mac version.
/// </summary>
public static partial class Punctuation
{
    private static readonly HashSet<char> Terminal = ['.', '!', '?', '…'];
    private static readonly HashSet<char> Closing = ['"', '\'', '»', '”', '’', ')', ']', '}'];
    private static readonly HashSet<char> SentenceEnding = [',', ';', ':', '—', '-'];

    public static string Improve(string text, string? language)
    {
        var result = text.Trim();
        if (result.Length == 0) return result;

        if (char.IsLower(result[0]))
            result = char.ToUpperInvariant(result[0]) + result[1..];

        // Split off trailing quotes and brackets: the mark must go before them.
        var end = result.Length;
        while (end > 0 && Closing.Contains(result[end - 1])) end--;
        if (end == 0) return result;

        var closers = result[end..];
        var last = result[end - 1];
        var sentence = result[..end];

        if (Terminal.Contains(last))
        {
            // A full stop instead of a question is a common mistake of the turbo model.
            var tail = LastSentence(sentence);
            if (last == '.' && !tail.Contains(',') && IsQuestion(tail, language))
                return result[..(end - 1)] + "?" + closers;
            return result;
        }
        if (SentenceEnding.Contains(last)) return result;

        return sentence + closers + (IsQuestion(LastSentence(sentence), language) ? "?" : ".");
    }

    /// <summary>
    /// The last sentence of the text. A question word at the start of the first sentence ("Can we move it? I will send notes.")
    /// must not turn the end of the whole text into a question. A sentence boundary is a mark and a space after it,
    /// so "3.5" and abbreviations like "e.g." are not split.
    /// </summary>
    public static string LastSentence(string sentence)
    {
        var text = sentence.Length > 0 && Terminal.Contains(sentence[^1]) ? sentence[..^1] : sentence;
        var start = 0;
        for (var i = 0; i < text.Length - 1; i++)
            if (Terminal.Contains(text[i]) && char.IsWhiteSpace(text[i + 1])) start = i + 1;
        return text[start..].Trim();
    }

    [GeneratedRegex(@"[^\p{L}\-]+")]
    private static partial Regex NonLetters();

    private static bool IsQuestion(string sentence, string? language)
    {
        var lower = sentence.ToLowerInvariant();
        var words = NonLetters().Split(lower).Where(w => w.Length > 0).ToList();
        if (words.Count == 0) return false;

        // Russian "А ты придёшь?" / "Ну что, поехали?": look at the word after the introductory one.
        if (words.Count > 1 && LeadIns.Contains(words[0])) words.RemoveAt(0);
        var firstWord = words[0];

        var code = language ?? (lower.Any(c => c is >= 'Ѐ' and <= 'ӿ') ? "ru" : "en");

        return code switch
        {
            "ru" or "uk" => RussianQuestionWords.Contains(firstWord) || words.Contains("ли"),
            "en" => EnglishQuestionWords.Contains(firstWord),
            "de" => GermanQuestionWords.Contains(firstWord),
            "es" => SpanishQuestionWords.Contains(firstWord),
            "fr" => FrenchQuestionWords.Contains(firstWord),
            _ => false
        };
    }

    private static readonly HashSet<string> LeadIns = ["а", "и", "но", "ну", "так", "ой", "ох"];

    private static readonly HashSet<string> RussianQuestionWords =
    [
        "кто", "что", "где", "когда", "куда", "откуда", "почему", "зачем", "как",
        "какой", "какая", "какое", "какие", "какого", "какому", "каким", "каком",
        "какую", "каких", "сколько", "чей", "чья", "чьё", "чьи", "который",
        "которая", "которое", "которые", "разве", "неужели", "можно", "нельзя",
        "стоит", "правда"
    ];

    private static readonly HashSet<string> EnglishQuestionWords =
    [
        "what", "who", "whom", "whose", "where", "when", "why", "how", "which",
        "is", "are", "was", "were", "am", "do", "does", "did", "can", "could",
        "will", "would", "should", "shall", "may", "might", "have", "has", "had"
    ];

    private static readonly HashSet<string> GermanQuestionWords =
    [
        "wer", "was", "wo", "wann", "warum", "wieso", "weshalb", "wie", "welche",
        "welcher", "welches", "welchen", "welchem", "wohin", "woher", "ist", "sind",
        "war", "waren", "bin", "bist", "hast", "habt", "haben", "hatte", "kann",
        "kannst", "können", "könnte", "darf", "darfst", "soll", "sollst", "will",
        "willst", "muss", "musst", "möchtest", "möchten", "gibt"
    ];

    private static readonly HashSet<string> SpanishQuestionWords =
    [
        "quién", "quiénes", "dónde", "cuándo", "porqué", "cómo", "cuánto", "cuánta",
        "cuántos", "cuántas", "cuál", "cuáles", "hay", "está", "están", "eres", "es",
        "son", "tienes", "tiene", "puedes", "puede"
    ];

    private static readonly HashSet<string> FrenchQuestionWords =
    [
        "qui", "quoi", "où", "quand", "pourquoi", "comment", "combien", "quel",
        "quelle", "quels", "quelles", "est-ce", "est", "sont", "as", "avez", "ai",
        "peut", "peux", "pouvez", "veux", "voulez", "vas", "allez"
    ];
}
