namespace WhisperTurbo.Core;

/// <summary>
/// Cleans the recognition result: service marks, phantom phrases on silence, loops.
/// A port of <c>Audio.clean</c> from the Mac version; the behaviour matches one to one.
/// </summary>
public static class TextCleaner
{
    /// <summary>Service marks in brackets: they are not words, so they are removed from anywhere in the text.</summary>
    private static readonly string[] BracketMarkers =
    [
        "[blank_audio]", "[silence]", "[music]", "[noise]", "[laughter]", "[applause]",
        "(music)", "(silence)", "(blank_audio)", "[музыка]", "(музыка)", "[аплодисменты]", "[смех]"
    ];

    /// <summary>
    /// Phrases Whisper "finishes" on silence and noise (traces of subtitles in the training data).
    /// They are removed only if the whole result consists of them: in the middle of your text such words are real.
    /// </summary>
    private static readonly string[] HallucinatedPhrases =
    [
        "спасибо за просмотр", "продолжение следует",
        "субтитры сделал dimatorzok", "субтитры создавал dimatorzok", "субтитры делал dimatorzok",
        "редактор субтитров а семкин корректор а егорова",
        "thanks for watching", "thank you for watching"
    ];

    public static string Clean(string text)
    {
        var result = text;
        foreach (var marker in BracketMarkers)
            result = result.Replace(marker, "", StringComparison.OrdinalIgnoreCase);

        result = result.Replace("\r", " ").Replace("\n", " ");
        while (result.Contains("  ", StringComparison.Ordinal))
            result = result.Replace("  ", " ", StringComparison.Ordinal);
        result = result.Trim();

        if (IsOnlyHallucination(result)) return "";
        return CollapsingRepetition(result);
    }

    /// <summary>True if the text consists entirely of known phantom phrases (punctuation and case do not matter).</summary>
    public static bool IsOnlyHallucination(string text)
    {
        var rest = NormalizedForMatching(text);
        if (rest.Length == 0) return false;

        var removedAny = false;
        foreach (var phrase in HallucinatedPhrases)
        {
            if (!rest.Contains(phrase, StringComparison.Ordinal)) continue;
            rest = rest.Replace(phrase, " ", StringComparison.Ordinal);
            removedAny = true;
        }
        return removedAny && string.IsNullOrWhiteSpace(rest);
    }

    /// <summary>Lower case, only letters and digits, single spaces.</summary>
    private static string NormalizedForMatching(string text)
    {
        var chars = text.ToLowerInvariant().Select(c => char.IsLetterOrDigit(c) ? c : ' ').ToArray();
        return string.Join(' ', new string(chars).Split(' ', StringSplitOptions.RemoveEmptyEntries));
    }

    /// <summary>
    /// Whisper sometimes loops: "yes yes yes yes yes …" dozens of times. A word repeated 8 or more times in a row
    /// stays 3 times; a 2–4 word phrase repeated 5 or more times stays 2 times.
    /// Ordinary repeats ("very very", "no no no") do not reach the thresholds.
    /// </summary>
    public static string CollapsingRepetition(string text)
    {
        var words = text.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var keys = words.Select(NormalizedForMatching).ToArray();
        var output = new List<string>();
        var index = 0;

        while (index < words.Length)
        {
            var collapsed = false;
            for (var length = 1; length <= 4 && !collapsed; length++)
            {
                var minimumRuns = length == 1 ? 8 : 5;
                if (index + length * minimumRuns > words.Length) continue;

                var runs = 1;
                while (index + (runs + 1) * length <= words.Length &&
                       SameRun(keys, index, index + runs * length, length))
                    runs++;

                if (runs < minimumRuns) continue;

                var kept = length == 1 ? 3 : 2;
                output.AddRange(words.Skip(index).Take(length * kept));
                index += length * runs;
                collapsed = true;
            }
            if (collapsed) continue;

            output.Add(words[index]);
            index++;
        }
        return string.Join(' ', output);
    }

    private static bool SameRun(string[] keys, int a, int b, int length)
    {
        for (var i = 0; i < length; i++)
            if (keys[a + i] != keys[b + i]) return false;
        return true;
    }
}
