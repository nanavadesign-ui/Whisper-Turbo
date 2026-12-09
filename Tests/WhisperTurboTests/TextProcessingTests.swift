import XCTest
@testable import WhisperTurbo

/// Pure text and audio processing functions: fast tests without a microphone or a model.
final class TextProcessingTests: XCTestCase {

    // MARK: Punctuation.improve

    func testCapitalizesAndAddsPeriod() {
        XCTAssertEqual(Punctuation.improve("привет мир", language: "ru"), "Привет мир.")
    }

    func testQuestionWordGetsQuestionMark() {
        XCTAssertEqual(Punctuation.improve("где ты сейчас", language: "ru"), "Где ты сейчас?")
        XCTAssertEqual(Punctuation.improve("what time is it", language: "en"), "What time is it?")
    }

    func testLeadInWordIsSkippedWhenLookingForQuestion() {
        XCTAssertEqual(Punctuation.improve("а где ты", language: "ru"), "А где ты?")
    }

    func testPeriodAfterQuestionIsCorrectedToQuestionMark() {
        XCTAssertEqual(Punctuation.improve("Когда приедешь.", language: "ru"), "Когда приедешь?")
    }

    func testExistingTerminalMarkIsKept() {
        XCTAssertEqual(Punctuation.improve("Уже готово!", language: "ru"), "Уже готово!")
    }

    func testClosingQuoteStaysAfterTheMark() {
        XCTAssertEqual(Punctuation.improve("он сказал «привет»", language: "ru"), "Он сказал «привет».")
    }

    func testQuestionAtTheStartDoesNotTurnTheLastSentenceIntoAQuestion() {
        XCTAssertEqual(
            Punctuation.improve("Can we move the review to Thursday? I will send the notes before.", language: "en"),
            "Can we move the review to Thursday? I will send the notes before.")
        XCTAssertEqual(
            Punctuation.improve("Привет, как дела? Напиши мне, когда будешь свободен", language: "ru"),
            "Привет, как дела? Напиши мне, когда будешь свободен.")
        // The last phrase is itself a question: the mark is added.
        XCTAssertEqual(
            Punctuation.improve("Я пришёл. Где ты", language: "ru"),
            "Я пришёл. Где ты?")
    }

    func testDecimalPointDoesNotSplitTheSentence() {
        XCTAssertEqual(Punctuation.improve("сколько стоит 3.5 килограмма", language: "ru"), "Сколько стоит 3.5 килограмма?")
    }

    func testEmptyAndWhitespaceStayEmpty() {
        XCTAssertEqual(Punctuation.improve("", language: "ru"), "")
        XCTAssertEqual(Punctuation.improve("   \n", language: "ru"), "")
    }

    // MARK: Audio.clean

    func testBracketMarkersAreRemovedAnywhere() {
        XCTAssertEqual(Audio.clean("Привет [BLANK_AUDIO] мир"), "Привет мир")
        XCTAssertEqual(Audio.clean("[музыка]"), "")
    }

    func testNewlinesAndDoubleSpacesCollapse() {
        XCTAssertEqual(Audio.clean("первая\nвторая   третья"), "первая вторая третья")
    }

    func testWholeTextHallucinationIsDropped() {
        XCTAssertEqual(Audio.clean("Спасибо за просмотр!"), "")
        XCTAssertEqual(Audio.clean("Thanks for watching."), "")
        XCTAssertEqual(Audio.clean("Продолжение следует... Спасибо за просмотр"), "")
    }

    func testHallucinatedPhraseInsideRealTextIsKept() {
        let text = "В конце ролика я говорю спасибо за просмотр и прощаюсь"
        XCTAssertEqual(Audio.clean(text), text)
    }

    func testLongRunOfOneWordIsCollapsedToThree() {
        let looped = Array(repeating: "да", count: 20).joined(separator: " ")
        XCTAssertEqual(Audio.clean(looped), "да да да")
    }

    func testLongRunOfAPhraseIsCollapsedToTwo() {
        let looped = Array(repeating: "я не знаю", count: 9).joined(separator: " ")
        XCTAssertEqual(Audio.clean(looped), "я не знаю я не знаю")
    }

    func testOrdinaryRepeatsAreUntouched() {
        XCTAssertEqual(Audio.clean("нет нет нет"), "нет нет нет")
        XCTAssertEqual(Audio.clean("очень очень хорошо"), "очень очень хорошо")
    }

    func testRepetitionInsideASentenceIsCollapsedAndRestKept() {
        let text = "сначала " + Array(repeating: "ага", count: 12).joined(separator: " ") + " потом конец"
        XCTAssertEqual(Audio.clean(text), "сначала ага ага ага потом конец")
    }

    // MARK: Audio.trimSilence

    func testTrimSilenceOnEmptyAndSilentInput() {
        XCTAssertEqual(Audio.trimSilence([]), [])
        XCTAssertEqual(Audio.trimSilence([Float](repeating: 0, count: 16_000)), [])
    }

    func testTrimSilenceKeepsVoiceWithPaddingAndCutsTheRest() {
        // 1 s of silence, 0.5 s of voice, 1 s of silence.
        var samples = [Float](repeating: 0, count: 16_000)
        samples += (0..<8_000).map { 0.2 * sin(Float($0) * 0.1) }
        samples += [Float](repeating: 0, count: 16_000)

        let trimmed = Audio.trimSilence(samples)
        XCTAssertLessThan(trimmed.count, samples.count / 2)
        XCTAssertGreaterThanOrEqual(trimmed.count, 8_000)
        // Margin at the edges is at most 150 ms (2400) + one window (320) on each side.
        XCTAssertLessThanOrEqual(trimmed.count, 8_000 + 2 * (2_400 + 320))
    }

    // MARK: Auto language

    func testAutoLanguageAcceptsDetectedFromAllowed() {
        XCTAssertEqual(AutoLanguage.decide(detected: "en", allowed: ["ru", "en"], remembered: "ru"), .accept("en"))
    }

    func testAutoLanguageFallsBackToRememberedWhenOutsideList() {
        XCTAssertEqual(AutoLanguage.decide(detected: "pl", allowed: ["ru", "en"], remembered: "en"), .redo("en"))
    }

    func testAutoLanguageFallsBackToRussianThenFirstAllowed() {
        XCTAssertEqual(AutoLanguage.decide(detected: "pl", allowed: ["en", "ru"], remembered: nil), .redo("ru"))
        XCTAssertEqual(AutoLanguage.decide(detected: "pl", allowed: ["de", "fr"], remembered: "es"), .redo("de"))
    }

    func testAutoLanguageListIsNormalized() {
        XCTAssertEqual(Settings.normalizedAutoLanguages(nil), Settings.allLanguageCodes)
        XCTAssertEqual(Settings.normalizedAutoLanguages([]), Settings.allLanguageCodes)
        XCTAssertEqual(Settings.normalizedAutoLanguages(["zz"]), Settings.allLanguageCodes)
        // The order is canonical, unknown codes are dropped.
        XCTAssertEqual(Settings.normalizedAutoLanguages(["uk", "zz", "en"]), ["en", "uk"])
    }

    // MARK: Speed and smoothness (AudioMeter and the stream tail)

    @MainActor
    func testAudioMeterSmoothsAndHonorsStaticMode() {
        let meter = AudioMeter()
        XCTAssertEqual(meter.sample(), 0)

        meter.push(1.0)
        let first = meter.sample()
        XCTAssertGreaterThan(first, 0.4)
        XCTAssertLessThan(first, 0.6)

        meter.setStatic(0.55)
        XCTAssertEqual(meter.sample(), 0.55, accuracy: 0.0001)
        XCTAssertEqual(meter.sample(), 0.55, accuracy: 0.0001)

        meter.reset()
        XCTAssertEqual(meter.sample(), 0)
    }

    func testSplitStreamingTailAndCombineConfirmed() {
        let samples = (0..<48_000).map { Float($0) }
        XCTAssertEqual(Transcriber.splitStreamingTail(samples: samples, confirmedEndSeconds: 2.0).count, 16_000)
        XCTAssertEqual(Transcriber.splitStreamingTail(samples: samples, confirmedEndSeconds: 0).count, 48_000)
        XCTAssertEqual(Transcriber.splitStreamingTail(samples: samples, confirmedEndSeconds: 10.0), [])

        XCTAssertEqual(
            Transcriber.combineConfirmedAndTail(confirmed: " Hello world. ", tail: " How are you? "),
            "Hello world. How are you?"
        )

        let readyCapture = Transcriber.StreamCapture(
            samples: samples,
            confirmedText: "Hello",
            confirmedEndSeconds: 2.1,
            fixedLanguage: "en"
        )
        XCTAssertTrue(readyCapture.canFastPath)

        let shortCapture = Transcriber.StreamCapture(
            samples: samples,
            confirmedText: "Hi",
            confirmedEndSeconds: 1.2,
            fixedLanguage: "en"
        )
        XCTAssertFalse(shortCapture.canFastPath)

        let autoCapture = Transcriber.StreamCapture(
            samples: samples,
            confirmedText: "Hi",
            confirmedEndSeconds: 2.5,
            fixedLanguage: nil
        )
        XCTAssertFalse(autoCapture.canFastPath)
    }
}
