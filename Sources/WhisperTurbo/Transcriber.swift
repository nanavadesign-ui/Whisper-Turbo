import Foundation
import WhisperKit

/// Результат распознавания вместе с определённым языком.
struct Transcription {
    let text: String
    let usedLanguage: String
    /// 1 — язык задан или определён, 0 — взят запасной (короткая реплика или странное определение).
    let confidence: Float
}

/// Обёртка над WhisperKit: модель грузится один раз и живёт в памяти,
/// распознавание идёт на Neural Engine через CoreML.
///
/// Загрузка идёт вне главного потока (CoreML компилирует модель минуты две
/// при первом запуске), поэтому состояние защищено блокировкой.
final class Transcriber {
    enum Status: Equatable {
        case unloaded
        case loading
        case ready
        case failed(String)

        var title: String {
            switch self {
            case .unloaded: return "модель не загружена"
            case .loading: return "загрузка модели…"
            case .ready: return "готово"
            case .failed(let message): return "ошибка: \(message)"
            }
        }
    }

    enum TranscriberError: LocalizedError {
        case modelUnavailable

        var errorDescription: String? { "Модель распознавания недоступна" }
    }

    /// Реплики короче этого считаем слишком короткими для определения языка по звуку.
    private static let shortUtteranceSeconds = 1.5

    /// Короткие образцы с пунктуацией: модель подхватывает стиль подсказки.
    /// Каждый токен подсказки стоит около 8 мс на каждую фразу, поэтому образцы короткие
    /// (замер: длинная подсказка добавляла 0,2–0,3 с).
    private static let punctuationPrompts: [String: String] = [
        "ru": "Привет! Как дела? Хорошо, спасибо.",
        "uk": "Привіт! Як справи? Добре, дякую.",
        "en": "Hello! How are you? Fine, thanks.",
        "de": "Hallo! Wie geht's? Gut, danke.",
        "es": "¡Hola! ¿Cómo estás? Bien, gracias.",
        "fr": "Bonjour ! Comment ça va ? Bien, merci."
    ]

    let modelName: String
    /// Вызывается на фоновом потоке.
    var onStatusChange: ((Status) -> Void)?

    private let lock = NSLock()
    private var pipe: WhisperKit?
    private var loadTask: Task<Void, Never>?
    private var currentStatus: Status = .unloaded
    private var lastDetectedLanguage: String?
    private var promptTokenCache: [String: [Int]] = [:]
    private var streamer: AudioStreamTranscriber?
    private var streamProcessor: (any AudioProcessing)?
    private var streamTask: Task<Void, Never>?
    private var streamConfirmedText: String = ""
    private var streamConfirmedEndSeconds: Float = 0
    private var streamFixedLanguage: String?

    struct StreamCapture {
        let samples: [Float]
        let confirmedText: String
        let confirmedEndSeconds: Float
        let fixedLanguage: String?

        /// Быстрый финал безопасен при фиксированном языке и подтверждённом префиксе ≥ 2 с:
        /// додекодируем только неподтверждённый хвост, не перегоняя всю запись с нуля.
        var canFastPath: Bool {
            !confirmedText.isEmpty && confirmedEndSeconds >= 2.0 && fixedLanguage != nil
        }
    }

    init(modelName: String) {
        self.modelName = modelName
    }

    var status: Status { lock.withLock { currentStatus } }
    var isReady: Bool { lock.withLock { pipe != nil } }

    /// Загружает модель (при первом запуске — скачивает ~630 МБ).
    /// Повторные вызовы дожидаются уже начатой загрузки, а не выходят сразу.
    func prepare() async {
        if isReady { return }
        if let loadTask = lock.withLock({ loadTask }) {
            await loadTask.value
            return
        }
        let task = Task.detached(priority: .userInitiated) { await self.load() }
        lock.withLock { loadTask = task }
        await task.value
        lock.withLock { loadTask = nil }
    }

    private func load() async {
        setStatus(.loading)
        let started = Date()

        do {
            // Задаём computeOptions явно под Neural Engine и отключаем prewarm:
            // prewarm прогонял load -> unload -> load впустую при прогретом CoreML-кэше.
            let computeOptions = ModelComputeOptions(
                melCompute: .cpuAndGPU,
                audioEncoderCompute: .cpuAndNeuralEngine,
                textDecoderCompute: .cpuAndNeuralEngine
            )
            let config = WhisperKitConfig(
                model: modelName,
                downloadBase: Settings.supportDirectory,
                computeOptions: computeOptions,
                verbose: false,
                logLevel: .error,
                prewarm: false,
                load: true,
                download: true
            )
            let kit = try await WhisperKit(config)
            lock.withLock { pipe = kit }
            setStatus(.ready)
            log("модель готова за \(String(format: "%.1f", Date().timeIntervalSince(started))) с")
        } catch {
            setStatus(.failed(error.localizedDescription))
            log("модель не загрузилась: \(error)")
        }
    }

    /// `language == nil` — язык определяется внутри того же прохода (один энкодер, без отдельного
    /// определения: замер 0,4–0,5 с на фразу). Для совсем коротких реплик определение по звуку
    /// ненадёжно, поэтому берём язык прошлой диктовки.
    func transcribe(
        _ samples: [Float],
        language: String?,
        allowedLanguages: [String] = Settings.autoLanguages
    ) async throws -> Transcription {
        if !isReady {
            await prepare()
        }
        guard let pipe = lock.withLock({ pipe }) else {
            throw TranscriberError.modelUnavailable
        }

        let remembered = lock.withLock { lastDetectedLanguage }

        // Единственный допустимый язык — определять нечего.
        if let fixed = language ?? (allowedLanguages.count == 1 ? allowedLanguages.first : nil) {
            let result = try await decode(pipe: pipe, samples: samples, language: fixed)
            remember(language: fixed)
            return Transcription(text: result.text, usedLanguage: fixed, confidence: 1)
        }

        let seconds = Double(samples.count) / 16_000
        if seconds < Self.shortUtteranceSeconds, let remembered, allowedLanguages.contains(remembered) {
            let result = try await decode(pipe: pipe, samples: samples, language: remembered)
            return Transcription(text: result.text, usedLanguage: remembered, confidence: 0)
        }

        let detected = try await decode(pipe: pipe, samples: samples, language: nil)
        switch AutoLanguage.decide(detected: detected.language, allowed: allowedLanguages, remembered: remembered) {
        case .accept(let code):
            remember(language: code)
            return Transcription(text: detected.text, usedLanguage: code, confidence: 1)
        case .redo(let fallback):
            log("язык определён как \(detected.language.isEmpty ? "—" : detected.language), это вне списка — беру \(fallback)")
            let result = try await decode(pipe: pipe, samples: samples, language: fallback)
            remember(language: fallback)
            return Transcription(text: result.text, usedLanguage: fallback, confidence: 0)
        }
    }

    // MARK: - Декодирование

    /// `language == nil` — язык определяет сама модель по тому же звуку.
    private func decode(pipe: WhisperKit, samples: [Float], language: String?) async throws -> (text: String, language: String) {
        // Подсказка пунктуации зависит от языка, а при автоопределении язык ещё неизвестен;
        // чужая подсказка склоняла бы модель к чужому языку. Её же отключает «Умная пунктуация».
        let prompt = language.flatMap { Settings.smartPunctuation ? promptTokens(for: $0, pipe: pipe) : nil }
        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: language,
            temperature: 0,
            usePrefillPrompt: true,
            detectLanguage: language == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            wordTimestamps: false,
            promptTokens: prompt,
            chunkingStrategy: .vad
        )

        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        let text = results.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, language ?? results.first?.language ?? "")
    }

    /// Токены подсказки с пунктуацией — считаются один раз на язык.
    private func promptTokens(for language: String, pipe: WhisperKit) -> [Int]? {
        if let cached = lock.withLock({ promptTokenCache[language] }) { return cached }
        guard let prompt = Self.punctuationPrompts[language],
              let tokenizer = pipe.tokenizer else { return nil }
        let tokens = tokenizer.encode(text: prompt)
        guard !tokens.isEmpty else { return nil }
        lock.withLock { promptTokenCache[language] = tokens }
        return tokens
    }

    private func remember(language: String) {
        guard !language.isEmpty else { return }
        lock.withLock { lastDetectedLanguage = language }
    }

    // MARK: - Живой предпросмотр (стриминг)

    var isStreaming: Bool { lock.withLock { streamer != nil } }

    /// Запускает живой предпросмотр: стример сам пишет микрофон и транскрибирует
    /// растущий буфер, пока идёт диктовка. Итоговый текст по-прежнему даёт
    /// одиночный проход `transcribe` — у него лучше качество на коротких фразах.
    ///
    /// `audioProcessor` подменяется только в тестах (симуляция потока вместо микрофона).
    func startStreaming(
        language: String?,
        audioProcessor: (any AudioProcessing)? = nil,
        onPartial: @escaping @Sendable (String) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) {
        guard !isStreaming else { return }
        guard let pipe = lock.withLock({ pipe }), let tokenizer = pipe.tokenizer else { return }
        let processor = audioProcessor ?? pipe.audioProcessor

        let remembered = lock.withLock { lastDetectedLanguage }
        let fixedLanguage = language ?? (Settings.autoLanguages.count == 1 ? Settings.autoLanguages.first : nil)
        let chosen = fixedLanguage ?? remembered
        // Таймкоды включены, чтобы стример подтверждал завершённые сегменты и не передекодировал всю запись заново.
        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: chosen,
            temperature: 0,
            usePrefillPrompt: true,
            detectLanguage: chosen == nil,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            wordTimestamps: false,
            chunkingStrategy: ChunkingStrategy.none
        )

        lock.withLock {
            streamConfirmedText = ""
            streamConfirmedEndSeconds = 0
            streamFixedLanguage = fixedLanguage
        }

        let streamer = AudioStreamTranscriber(
            audioEncoder: pipe.audioEncoder,
            featureExtractor: pipe.featureExtractor,
            segmentSeeker: pipe.segmentSeeker,
            textDecoder: pipe.textDecoder,
            tokenizer: tokenizer,
            audioProcessor: processor,
            decodingOptions: options,
            requiredSegmentsForConfirmation: 2
        ) { [weak self] old, new in
            if let self,
               !new.confirmedSegments.isEmpty,
               new.lastConfirmedSegmentEndSeconds > 0 {
                let confirmed = Self.confirmedText(from: new.confirmedSegments)
                self.lock.withLock {
                    if new.lastConfirmedSegmentEndSeconds >= self.streamConfirmedEndSeconds, !confirmed.isEmpty {
                        self.streamConfirmedEndSeconds = new.lastConfirmedSegmentEndSeconds
                        self.streamConfirmedText = confirmed
                    }
                }
            }
            if new.currentText != old.currentText
                || new.unconfirmedSegments != old.unconfirmedSegments
                || new.confirmedSegments != old.confirmedSegments {
                let text = Self.liveText(from: new)
                if !text.isEmpty { onPartial(text) }
            }
            if let level = new.bufferEnergy.last, level > 0 {
                onLevel(level)
            }
        }

        let task = Task { [streamer] in _ = try? await streamer.startStreamTranscription() }
        lock.withLock {
            self.streamer = streamer
            self.streamProcessor = processor
            self.streamTask = task
        }
        log("стриминг предпросмотра запущен")
    }

    /// Останавливает предпросмотр и отдаёт сэмплы вместе с уже подтверждённым префиксом стрима.
    func stopStreaming() async -> StreamCapture {
        guard let streamer = lock.withLock({ streamer }) else {
            return StreamCapture(samples: [], confirmedText: "", confirmedEndSeconds: 0, fixedLanguage: nil)
        }
        await streamer.stopStreamTranscription()
        let snapshot = lock.withLock { () -> (
            samples: [Float],
            task: Task<Void, Never>?,
            confirmedText: String,
            confirmedEnd: Float,
            fixedLanguage: String?
        ) in
            let samples = Array(streamProcessor?.audioSamples ?? [])
            let task = streamTask
            let confirmedText = streamConfirmedText
            let confirmedEnd = streamConfirmedEndSeconds
            let fixedLanguage = streamFixedLanguage
            self.streamer = nil
            self.streamProcessor = nil
            self.streamTask = nil
            self.streamConfirmedText = ""
            self.streamConfirmedEndSeconds = 0
            self.streamFixedLanguage = nil
            return (samples, task, confirmedText, confirmedEnd, fixedLanguage)
        }
        // Живой проход не заканчивается сам при остановке записи и тормозит финальный
        // (замер: +0,3 с на короткой фразе и +0,8 с на 26-секундной) — отменяем его.
        snapshot.task?.cancel()
        log("стриминг предпросмотра остановлен, аудио \(String(format: "%.1f", Double(snapshot.samples.count) / 16_000)) с (подтверждено \(String(format: "%.1f", snapshot.confirmedEnd)) с)")
        return StreamCapture(
            samples: snapshot.samples,
            confirmedText: snapshot.confirmedText,
            confirmedEndSeconds: snapshot.confirmedEnd,
            fixedLanguage: snapshot.fixedLanguage
        )
    }

    static func splitStreamingTail(samples: [Float], confirmedEndSeconds: Float, sampleRate: Int = 16_000) -> [Float] {
        guard confirmedEndSeconds > 0, !samples.isEmpty else { return samples }
        let splitIndex = min(samples.count, max(0, Int(confirmedEndSeconds * Float(sampleRate))))
        return Array(samples[splitIndex...])
    }

    static func combineConfirmedAndTail(confirmed: String, tail: String) -> String {
        [
            confirmed.trimmingCharacters(in: .whitespacesAndNewlines),
            tail.trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    }

    private static func confirmedText(from segments: [TranscriptionSegment]) -> String {
        segments.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Черновой текст из состояния стримера: подтверждённое + неподтверждённое + текущий гипотез.
    private static func liveText(from state: AudioStreamTranscriber.State) -> String {
        // currentText — гипотеза текущего прохода, она уже включает неподтверждённый сегмент;
        // когда проход завершён, черновик держат unconfirmedSegments.
        let head = state.confirmedSegments.map(\.text).joined(separator: " ")
        let tail = state.currentText.isEmpty
            ? state.unconfirmedSegments.map(\.text).joined(separator: " ")
            : state.currentText
        return (head + " " + tail)
            .replacingOccurrences(of: "Waiting for speech...", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func setStatus(_ status: Status) {
        lock.withLock { currentStatus = status }
        onStatusChange?(status)
    }
}

/// Диагностика: сообщение пишется асинхронно на фоновой очереди в `~/Library/Application Support/WhisperTurbo/log.txt`.
/// Содержимое диктовок сюда не пишем (см. `AppLog`).
func log(_ message: String) {
    AppLog.writeAsync(message)
}


/// Выбор языка после автоопределения, когда пользователь сузил список допустимых.
enum AutoLanguage {
    enum Decision: Equatable {
        /// Модель угадала язык из списка — берём как есть.
        case accept(String)
        /// Язык вне списка — текст нужно распознать заново с этим языком.
        case redo(String)
    }

    static func decide(detected: String, allowed: [String], remembered: String?) -> Decision {
        if allowed.contains(detected) { return .accept(detected) }
        if let remembered, allowed.contains(remembered) { return .redo(remembered) }
        return .redo(allowed.contains("ru") ? "ru" : (allowed.first ?? "ru"))
    }
}
