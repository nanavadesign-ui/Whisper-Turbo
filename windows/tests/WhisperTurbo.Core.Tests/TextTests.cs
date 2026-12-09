using WhisperTurbo.Core;

namespace WhisperTurbo.Core.Tests;

/// <summary>Pure text-processing functions: the same cases as in the Mac version's tests.</summary>
public class TextTests
{
    [Fact]
    public void CapitalizesAndAddsPeriod()
        => Assert.Equal("Привет мир.", Punctuation.Improve("привет мир", "ru"));

    [Theory]
    [InlineData("где ты сейчас", "ru", "Где ты сейчас?")]
    [InlineData("what time is it", "en", "What time is it?")]
    [InlineData("wie geht es dir", "de", "Wie geht es dir?")]
    [InlineData("а где ты", "ru", "А где ты?")]
    [InlineData("Когда приедешь.", "ru", "Когда приедешь?")]
    [InlineData("Уже готово!", "ru", "Уже готово!")]
    [InlineData("он сказал «привет»", "ru", "Он сказал «привет».")]
    public void PunctuationCases(string input, string language, string expected)
        => Assert.Equal(expected, Punctuation.Improve(input, language));

    [Fact]
    public void QuestionAtTheStartDoesNotTurnTheLastSentenceIntoAQuestion()
    {
        Assert.Equal("Can we move the review to Thursday? I will send the notes before.",
            Punctuation.Improve("Can we move the review to Thursday? I will send the notes before.", "en"));
        Assert.Equal("Привет, как дела? Напиши мне, когда будешь свободен.",
            Punctuation.Improve("Привет, как дела? Напиши мне, когда будешь свободен", "ru"));
        // The last phrase is itself a question: the mark is added.
        Assert.Equal("Я пришёл. Где ты?", Punctuation.Improve("Я пришёл. Где ты", "ru"));
    }

    [Fact]
    public void DecimalPointDoesNotSplitTheSentence()
        => Assert.Equal("Сколько стоит 3.5 килограмма?", Punctuation.Improve("сколько стоит 3.5 килограмма", "ru"));

    [Fact]
    public void PunctuationKeepsCommaEndings()
        => Assert.Equal("Сначала это,", Punctuation.Improve("сначала это,", "ru"));

    [Fact]
    public void EmptyAndWhitespaceStayEmpty()
    {
        Assert.Equal("", Punctuation.Improve("", "ru"));
        Assert.Equal("", Punctuation.Improve("   \n", "ru"));
    }

    [Fact]
    public void LanguageIsGuessedFromScriptWhenUnknown()
    {
        Assert.Equal("Где ты?", Punctuation.Improve("где ты", null));
        Assert.Equal("Where are you?", Punctuation.Improve("where are you", null));
    }

    [Fact]
    public void BracketMarkersAreRemovedAnywhere()
    {
        Assert.Equal("Привет мир", TextCleaner.Clean("Привет [BLANK_AUDIO] мир"));
        Assert.Equal("", TextCleaner.Clean("[музыка]"));
    }

    [Fact]
    public void NewlinesAndDoubleSpacesCollapse()
        => Assert.Equal("первая вторая третья", TextCleaner.Clean("первая\nвторая   третья"));

    [Theory]
    [InlineData("Спасибо за просмотр!")]
    [InlineData("Thanks for watching.")]
    [InlineData("Продолжение следует... Спасибо за просмотр")]
    public void WholeTextHallucinationIsDropped(string text)
        => Assert.Equal("", TextCleaner.Clean(text));

    [Fact]
    public void HallucinatedPhraseInsideRealTextIsKept()
    {
        const string text = "В конце ролика я говорю спасибо за просмотр и прощаюсь";
        Assert.Equal(text, TextCleaner.Clean(text));
    }

    [Fact]
    public void LongRunOfOneWordIsCollapsedToThree()
        => Assert.Equal("да да да", TextCleaner.Clean(string.Join(' ', Enumerable.Repeat("да", 20))));

    [Fact]
    public void LongRunOfAPhraseIsCollapsedToTwo()
        => Assert.Equal("я не знаю я не знаю", TextCleaner.Clean(string.Join(' ', Enumerable.Repeat("я не знаю", 9))));

    [Theory]
    [InlineData("нет нет нет")]
    [InlineData("очень очень хорошо")]
    public void OrdinaryRepeatsAreUntouched(string text)
        => Assert.Equal(text, TextCleaner.Clean(text));

    [Fact]
    public void RepetitionInsideASentenceIsCollapsedAndRestKept()
    {
        var text = "сначала " + string.Join(' ', Enumerable.Repeat("ага", 12)) + " потом конец";
        Assert.Equal("сначала ага ага ага потом конец", TextCleaner.Clean(text));
    }
}

public class LanguageTests
{
    [Fact]
    public void AutoLanguageAcceptsDetectedFromAllowed()
        => Assert.Equal(new AutoLanguage.Decision.Accept("en"),
            AutoLanguage.Decide("en", ["ru", "en"], "ru"));

    [Fact]
    public void FallsBackToRememberedWhenOutsideList()
        => Assert.Equal(new AutoLanguage.Decision.Redo("en"),
            AutoLanguage.Decide("pl", ["ru", "en"], "en"));

    [Fact]
    public void FallsBackToRussianThenFirstAllowed()
    {
        Assert.Equal(new AutoLanguage.Decision.Redo("ru"), AutoLanguage.Decide("pl", ["en", "ru"], null));
        Assert.Equal(new AutoLanguage.Decision.Redo("de"), AutoLanguage.Decide("pl", ["de", "fr"], "es"));
    }

    [Fact]
    public void AutoLanguageListIsNormalized()
    {
        Assert.Equal(LanguageCatalog.Codes, LanguageCatalog.NormalizeAuto(null));
        Assert.Equal(LanguageCatalog.Codes, LanguageCatalog.NormalizeAuto([]));
        Assert.Equal(LanguageCatalog.Codes, LanguageCatalog.NormalizeAuto(["zz"]));
        Assert.Equal(new[] { "en", "uk" }, LanguageCatalog.NormalizeAuto(["uk", "zz", "en"]));
    }

    [Fact]
    public void DefaultSpeechLanguageFollowsTheSystem()
    {
        Assert.Equal("ru", LanguageCatalog.DefaultSpeechLanguage("ru"));
        Assert.Equal("en", LanguageCatalog.DefaultSpeechLanguage("ja"));
        Assert.Equal("en", LanguageCatalog.DefaultSpeechLanguage(null));
    }
}

public class AudioTests
{
    [Fact]
    public void TrimSilenceOnEmptyAndSilentInput()
    {
        Assert.Empty(AudioMath.TrimSilence([]));
        Assert.Empty(AudioMath.TrimSilence(new float[16_000]));
    }

    [Fact]
    public void TrimSilenceKeepsVoiceWithPaddingAndCutsTheRest()
    {
        // 1 s of silence, 0.5 s of voice, 1 s of silence.
        var samples = new List<float>(new float[16_000]);
        samples.AddRange(Enumerable.Range(0, 8_000).Select(i => 0.2f * MathF.Sin(i * 0.1f)));
        samples.AddRange(new float[16_000]);

        var trimmed = AudioMath.TrimSilence(samples.ToArray());
        Assert.True(trimmed.Length < samples.Count / 2);
        Assert.True(trimmed.Length >= 8_000);
        Assert.True(trimmed.Length <= 8_000 + 2 * (2_400 + 320));
    }

    [Fact]
    public void StereoFloatIsAveragedToMono()
    {
        var bytes = new byte[16];
        BitConverter.GetBytes(1.0f).CopyTo(bytes, 0);
        BitConverter.GetBytes(0.0f).CopyTo(bytes, 4);
        BitConverter.GetBytes(0.5f).CopyTo(bytes, 8);
        BitConverter.GetBytes(0.5f).CopyTo(bytes, 12);

        var mono = AudioMath.ToMonoFloat(bytes, 32, true, 2);
        Assert.Equal(new[] { 0.5f, 0.5f }, mono);
    }

    [Fact]
    public void Pcm16IsScaledToUnitRange()
    {
        var bytes = new byte[4];
        BitConverter.GetBytes((short)16384).CopyTo(bytes, 0);
        BitConverter.GetBytes((short)-32768).CopyTo(bytes, 2);

        var mono = AudioMath.ToMonoFloat(bytes, 16, false, 1);
        Assert.Equal(0.5f, mono[0], 3);
        Assert.Equal(-1f, mono[1], 3);
    }

    [Fact]
    public void Pcm24HandlesNegativeValues()
    {
        // −1 in 24 bits: FF FF FF.
        var mono = AudioMath.ToMonoFloat(new byte[] { 0xFF, 0xFF, 0xFF }, 24, false, 1);
        Assert.Equal(-1f / 8388608f, mono[0], 9);
    }

    [Theory]
    [InlineData(48_000)]
    [InlineData(44_100)]
    [InlineData(16_000)]
    public void ResamplerKeepsDurationAndLevel(int inputRate)
    {
        // A second of a constant 0.5 signal must stay a second of a 0.5 signal.
        var input = Enumerable.Repeat(0.5f, inputRate).ToArray();
        var output = new List<float>();
        new StreamingResampler(inputRate).Process(input, output);

        Assert.InRange(output.Count, 15_990, 16_001);
        Assert.All(output, v => Assert.Equal(0.5f, v, 3));
    }

    [Fact]
    public void ResamplerGivesTheSameResultInChunks()
    {
        var input = Enumerable.Range(0, 48_000).Select(i => MathF.Sin(i * 0.05f)).ToArray();

        var whole = new List<float>();
        new StreamingResampler(48_000).Process(input, whole);

        var chunked = new List<float>();
        var resampler = new StreamingResampler(48_000);
        for (var i = 0; i < input.Length; i += 333)
            resampler.Process(input.AsSpan(i, Math.Min(333, input.Length - i)), chunked);

        Assert.Equal(whole.Count, chunked.Count);
        for (var i = 0; i < whole.Count; i++) Assert.Equal(whole[i], chunked[i], 4);
    }

    [Fact]
    public void LevelIsZeroForSilenceAndGrowsWithVolume()
    {
        Assert.Equal(0f, AudioMath.Level(new float[100]));
        var quiet = AudioMath.Level(Enumerable.Repeat(0.01f, 100).ToArray());
        var loud = AudioMath.Level(Enumerable.Repeat(0.5f, 100).ToArray());
        Assert.InRange(quiet, 0.01f, 0.99f);
        Assert.True(loud > quiet);
        Assert.InRange(loud, 0f, 1f);
    }
}
