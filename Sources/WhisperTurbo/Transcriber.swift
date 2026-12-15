import Foundation
import Network
import WhisperKit

/// A recognition result together with the detected language.
struct Transcription {
    let text: String
    let usedLanguage: String
    /// 1 means the language was given or detected, 0 means a fallback was used (a short utterance or an odd detection).
    let confidence: Float
}

/// A wrapper around WhisperKit: the model is loaded once and stays in memory,
/// recognition runs on the Neural Engine through CoreML.
///
/// Loading happens off the main thread (CoreML compiles the model for about two minutes
/// on first launch), so the state is protected by a lock.
final class Transcriber {
    enum Status: Equatable {
        case unloaded
        case loading
        /// The one-time download of the model: bytes done and the total.
        case downloading(done: Int64, total: Int64)
        case ready
        /// The model is not on the disk yet and there is no network to fetch it; loading is retried by itself.
        case offline
        case failed(String)

        var title: String {
            switch self {
            case .unloaded: return "model not loaded"
            case .loading: return "loading the model…"
            case .downloading(let done, let total): return "downloading the model (\(done) of \(total) bytes)"
            case .ready: return "ready"
            case .offline: return "no network — the model has not been downloaded yet"
            case .failed(let message): return "error: \(message)"
            }
        }
    }

    enum TranscriberError: LocalizedError {
        case modelUnavailable

        var errorDescription: String? { "The recognition model is unavailable" }
    }

    /// Utterances shorter than this are considered too short to detect the language from sound.
    private static let shortUtteranceSeconds = 1.5

    /// Short punctuated samples: the model picks up the style of the prompt.
    /// Every prompt token costs about 8 ms per phrase, so the samples are short
    /// (measured: a long prompt added 0.2–0.3 s).
    private static let punctuationPrompts: [String: String] = [
        "ru": "Привет! Как дела? Хорошо, спасибо.",
        "uk": "Привіт! Як справи? Добре, дякую.",
        "en": "Hello! How are you? Fine, thanks.",
        "de": "Hallo! Wie geht's? Gut, danke.",
        "es": "¡Hola! ¿Cómo estás? Bien, gracias.",
        "fr": "Bonjour ! Comment ça va ? Bien, merci."
    ]

    let modelName: String
    /// Called on a background thread.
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

        /// A fast final pass is safe with a fixed language and a confirmed prefix ≥ 2 s:
        /// only the unconfirmed tail is decoded again instead of re-running the whole recording from scratch.
        var canFastPath: Bool {
            !confirmedText.isEmpty && confirmedEndSeconds >= 2.0 && fixedLanguage != nil
        }
    }

    init(modelName: String) {
        self.modelName = modelName
    }

    var status: Status { lock.withLock { currentStatus } }
    var isReady: Bool { lock.withLock { pipe != nil } }

    /// Loads the model (on first launch it downloads ~630 MB).
    /// Repeated calls wait for a load already in progress instead of returning at once.
    ///
    /// `announcing: false` is for retries in the background: while the model is missing for lack of a network,
    /// the window keeps saying so instead of flashing "loading" every few minutes.
    func prepare(announcing: Bool = true) async {
        if isReady { return }
        if let loadTask = lock.withLock({ loadTask }) {
            await loadTask.value
            return
        }
        let task = Task.detached(priority: .userInitiated) { await self.load(announcing: announcing) }
        lock.withLock { loadTask = task }
        await task.value
        lock.withLock { loadTask = nil }
    }

    /// The WhisperKit configuration: the model is always read from a folder on the disk, so loading never touches the network.
    /// (Left to itself WhisperKit asks the server even when the files are there, and that fails offline.)
    private func makeConfig(folder: URL) -> WhisperKitConfig {
        // Set computeOptions explicitly for the Neural Engine and turn prewarm off:
        // prewarm ran load -> unload -> load for nothing when the CoreML cache was warm.
        let computeOptions = ModelComputeOptions(
            melCompute: .cpuAndGPU,
            audioEncoderCompute: .cpuAndNeuralEngine,
            textDecoderCompute: .cpuAndNeuralEngine
        )
        return WhisperKitConfig(
            model: modelName,
            downloadBase: Settings.supportDirectory,
            modelFolder: folder.path,
            computeOptions: computeOptions,
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: false
        )
    }

    /// Downloads the model, reporting the progress (at most a few times a second).
    private func downloadModel() async throws -> URL {
        let reporter = DownloadReporter { [weak self] done, total in
            self?.setStatus(.downloading(done: done, total: total))
        }
        log("downloading the model")
        return try await WhisperKit.download(
            variant: modelName,
            downloadBase: Settings.supportDirectory,
            progressCallback: { progress in reporter.report(progress) }
        )
    }

    private func load(announcing: Bool) async {
        if announcing || status != .offline { setStatus(.loading) }
        let started = Date()
        let local = LocalModel.folder(modelName: modelName, supportDirectory: Settings.supportDirectory)

        do {
            let kit: WhisperKit
            if let local {
                do {
                    kit = try await WhisperKit(makeConfig(folder: local))
                } catch {
                    // Damaged files: fetch them again (this needs the network).
                    log("the model on disk failed to load (\(error)) — downloading it again")
                    let fresh = try await downloadModel()
                    setStatus(.loading)
                    kit = try await WhisperKit(makeConfig(folder: fresh))
                }
            } else {
                let folder = try await downloadModel()
                setStatus(.loading)
                kit = try await WhisperKit(makeConfig(folder: folder))
            }
            lock.withLock { pipe = kit }
            stopWatchingNetwork()
            setStatus(.ready)
            log("model ready in \(String(format: "%.1f", Date().timeIntervalSince(started))) s\(local == nil ? " (downloaded)" : "")")
        } catch {
            log("model failed to load: \(error)")
            if LocalModel.isNetworkFailure(error) {
                setStatus(.offline)
                watchNetworkForRetry()
            } else {
                setStatus(.failed(error.localizedDescription))
            }
        }
    }

    // MARK: - Recovery without the network

    private var pathMonitor: NWPathMonitor?
    private var retryTask: Task<Void, Never>?
    private var lastLoadAttempt = Date.distantPast

    /// While the model cannot be fetched: load again as soon as the network is back, and now and then anyway
    /// (a Wi-Fi that is up but not yet usable reports "connected" too early).
    private func watchNetworkForRetry() {
        let alreadyWatching = lock.withLock { () -> Bool in
            lastLoadAttempt = Date()
            return pathMonitor != nil
        }
        guard !alreadyWatching else { return }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied, let self else { return }
            self.retryIfOffline(minimumPause: 10)
        }
        monitor.start(queue: DispatchQueue(label: "com.whisperturbo.network", qos: .utility))

        let task = Task.detached(priority: .utility) { [weak self] in
            var pause: UInt64 = 30
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: pause * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.retryIfOffline(minimumPause: 0)
                pause = min(pause * 2, 600)
            }
        }
        lock.withLock {
            pathMonitor = monitor
            retryTask = task
        }
    }

    private func stopWatchingNetwork() {
        let (monitor, task) = lock.withLock { () -> (NWPathMonitor?, Task<Void, Never>?) in
            defer { pathMonitor = nil; retryTask = nil }
            return (pathMonitor, retryTask)
        }
        monitor?.cancel()
        task?.cancel()
    }

    private func retryIfOffline(minimumPause: TimeInterval) {
        let shouldRetry = lock.withLock { () -> Bool in
            guard currentStatus == .offline, Date().timeIntervalSince(lastLoadAttempt) >= minimumPause else { return false }
            lastLoadAttempt = Date()
            return true
        }
        guard shouldRetry else { return }
        log("retrying to load the model")
        Task.detached(priority: .utility) { [self] in await prepare(announcing: false) }
    }

    /// `language == nil` means the language is detected inside the same pass (one encoder, no separate
    /// detection: measured 0.4–0.5 s per phrase). For very short utterances detection by sound
    /// is unreliable, so the language of the previous dictation is used.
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

        // A single allowed language: there is nothing to detect.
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
            log("language detected as \(detected.language.isEmpty ? "—" : detected.language), which is outside the list — using \(fallback)")
            let result = try await decode(pipe: pipe, samples: samples, language: fallback)
            remember(language: fallback)
            return Transcription(text: result.text, usedLanguage: fallback, confidence: 0)
        }
    }

    // MARK: - Decoding

    /// `language == nil` means the model detects the language from the same audio.
    private func decode(pipe: WhisperKit, samples: [Float], language: String?) async throws -> (text: String, language: String) {
        // The punctuation prompt depends on the language, and with auto-detection the language is not known yet;
        // a foreign prompt would push the model towards the wrong language. "Smart punctuation" turns it off too.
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

    /// The punctuated prompt tokens: computed once per language.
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

    // MARK: - Live preview (streaming)

    var isStreaming: Bool { lock.withLock { streamer != nil } }

    /// Starts the live preview: the streamer records the microphone itself and transcribes
    /// the growing buffer while the dictation runs. The final text still comes from
    /// a single `transcribe` pass, which is more accurate on short phrases.
    ///
    /// `audioProcessor` is replaced only in tests (simulating a stream instead of the microphone).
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
        // Timestamps are on so the streamer confirms finished segments and does not decode the whole recording again.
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
        log("preview streaming started")
    }

    /// Stops the preview and returns the samples together with the prefix the stream has already confirmed.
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
        // The live pass does not finish by itself when recording stops and slows the final one down
        // (measured: +0.3 s on a short phrase and +0.8 s on a 26-second one), so cancel it.
        snapshot.task?.cancel()
        log("preview streaming stopped, audio \(String(format: "%.1f", Double(snapshot.samples.count) / 16_000)) s (confirmed \(String(format: "%.1f", snapshot.confirmedEnd)) s)")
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

    /// The draft text from the streamer state: confirmed + unconfirmed + the current hypothesis.
    private static func liveText(from state: AudioStreamTranscriber.State) -> String {
        // currentText is the hypothesis of the current pass and already includes the unconfirmed segment;
        // when the pass has finished, the draft is held by unconfirmedSegments.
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

/// Diagnostics: the message is written asynchronously on a background queue to `~/Library/Application Support/WhisperTurbo/log.txt`.
/// Dictated content is not written here (see `AppLog`).
func log(_ message: String) {
    AppLog.writeAsync(message)
}


/// Language choice after auto-detection when the user has narrowed the allowed list.
enum AutoLanguage {
    enum Decision: Equatable {
        /// The model guessed a language from the list: take it as is.
        case accept(String)
        /// A language outside the list: the text has to be recognised again with that language.
        case redo(String)
    }

    static func decide(detected: String, allowed: [String], remembered: String?) -> Decision {
        if allowed.contains(detected) { return .accept(detected) }
        if let remembered, allowed.contains(remembered) { return .redo(remembered) }
        return .redo(allowed.contains("ru") ? "ru" : (allowed.first ?? "ru"))
    }
}
