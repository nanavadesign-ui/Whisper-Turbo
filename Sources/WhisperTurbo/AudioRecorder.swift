import AVFoundation
import Foundation

/// Запись с микрофона сразу в 16 кГц моно Float32 — формат, который ждёт Whisper.
final class AudioRecorder {
    enum RecorderError: LocalizedError {
        case noInputDevice
        case engineFailed(String)

        var errorDescription: String? {
            switch self {
            case .noInputDevice: return "Микрофон не найден"
            case .engineFailed(let message): return message
            }
        }
    }

    /// Новый движок на каждую запись: так он всегда видит текущий микрофон (наушники, Bluetooth, смена устройства).
    private var engine = AVAudioEngine()
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!
    private let bufferLock = NSLock()
    private let converterLock = NSLock()
    private var buffer: [Float] = []
    private var converter: AVAudioConverter?
    private var cachedConverterFormat: AVAudioFormat?
    private var cachedOutputBuffer: AVAudioPCMBuffer?
    private var configurationObserver: NSObjectProtocol?

    private(set) var isRecording = false
    /// Уровень сигнала 0...1, приходит на главный поток.
    var onLevel: ((Float) -> Void)?
    /// Микрофон пропал посреди записи и вернуть его не вышло. Накопленное остаётся — его отдаст `stop()`.
    var onInterrupted: (() -> Void)?

    static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    static var hasPermission: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    func start() throws {
        guard !isRecording else { return }
        bufferLock.lock()
        buffer.removeAll(keepingCapacity: true)
        if buffer.capacity < 16_000 * 10 {
            buffer.reserveCapacity(16_000 * 10)
        }
        bufferLock.unlock()

        let fresh = AVAudioEngine()
        try attachTap(to: fresh)
        engine = fresh
        do {
            try fresh.start()
        } catch {
            fresh.inputNode.removeTap(onBus: 0)
            resetConverterState()
            throw RecorderError.engineFailed(error.localizedDescription)
        }
        isRecording = true

        // Смена устройства ввода или формата останавливает движок — подхватываем и продолжаем запись.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: fresh,
            queue: .main
        ) { [weak self] _ in
            self?.recoverFromConfigurationChange()
        }
    }

    /// Останавливает запись и отдаёт накопленные сэмплы 16 кГц.
    @discardableResult
    func stop() -> [Float] {
        guard isRecording else { return [] }
        isRecording = false
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
            self.configurationObserver = nil
        }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converterLock.withLock { converter?.reset() }

        bufferLock.lock()
        let samples = buffer
        buffer.removeAll(keepingCapacity: buffer.capacity <= 16_000 * 30)
        bufferLock.unlock()
        return samples
    }

    /// Ставит тап на вход и переиспользует конвертер, если формат железа не изменился.
    private func attachTap(to engine: AVAudioEngine) throws {
        let input = engine.inputNode
        let hardwareFormat = input.inputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }

        try converterLock.withLock {
            if let existing = converter, cachedConverterFormat == hardwareFormat {
                existing.reset()
            } else {
                guard let created = AVAudioConverter(from: hardwareFormat, to: targetFormat) else {
                    throw RecorderError.engineFailed("Не удалось создать конвертер формата")
                }
                converter = created
                cachedConverterFormat = hardwareFormat
                cachedOutputBuffer = nil
            }
        }

        input.installTap(onBus: 0, bufferSize: 1024, format: hardwareFormat) { [weak self] pcm, _ in
            self?.consume(pcm)
        }
        engine.prepare()
    }

    private func recoverFromConfigurationChange() {
        guard isRecording else { return }
        let current = engine
        current.inputNode.removeTap(onBus: 0)
        current.stop()
        do {
            try attachTap(to: current)
            try current.start()
            log("микрофон сменился во время записи — запись продолжена")
        } catch {
            log("микрофон пропал во время записи: \(error.localizedDescription)")
            current.inputNode.removeTap(onBus: 0)
            resetConverterState()
            onInterrupted?()
        }
    }

    private func resetConverterState() {
        converterLock.lock()
        converter = nil
        cachedConverterFormat = nil
        cachedOutputBuffer = nil
        converterLock.unlock()
    }

    private func consume(_ pcm: AVAudioPCMBuffer) {
        let level = Self.level(of: pcm)
        DispatchQueue.main.async { self.onLevel?(level) }

        var localConverter: AVAudioConverter?
        var reusableOutput: AVAudioPCMBuffer?
        converterLock.lock()
        localConverter = converter
        reusableOutput = cachedOutputBuffer
        cachedOutputBuffer = nil
        converterLock.unlock()

        guard let localConverter else { return }

        let ratio = targetFormat.sampleRate / localConverter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(pcm.frameLength) * ratio) + 64
        let output: AVAudioPCMBuffer
        if let reusableOutput, reusableOutput.frameCapacity >= capacity {
            reusableOutput.frameLength = 0
            output = reusableOutput
        } else if let allocated = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) {
            output = allocated
        } else {
            return
        }

        defer {
            converterLock.lock()
            if cachedOutputBuffer == nil || (cachedOutputBuffer?.frameCapacity ?? 0) < output.frameCapacity {
                cachedOutputBuffer = output
            }
            converterLock.unlock()
        }

        var consumed = false
        var conversionError: NSError?
        localConverter.convert(to: output, error: &conversionError) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return pcm
        }

        guard conversionError == nil,
              let channel = output.floatChannelData?[0],
              output.frameLength > 0 else { return }

        let frames = UnsafeBufferPointer(start: channel, count: Int(output.frameLength))
        bufferLock.lock()
        buffer.append(contentsOf: frames)
        bufferLock.unlock()
    }

    private static func level(of pcm: AVAudioPCMBuffer) -> Float {
        guard let channel = pcm.floatChannelData?[0], pcm.frameLength > 0 else { return 0 }
        let count = Int(pcm.frameLength)
        var sum: Float = 0
        for index in 0..<count {
            let value = channel[index]
            sum += value * value
        }
        let rms = (sum / Float(count)).squareRoot()
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(1, max(0, (decibels + 55) / 55))
    }
}

enum Audio {
    /// Срезает тишину по краям: убирает ложные галлюцинации на тихих хвостах и ускоряет распознавание.
    static func trimSilence(_ samples: [Float], threshold: Float = 0.004) -> [Float] {
        guard !samples.isEmpty else { return [] }
        let window = 320 // 20 мс при 16 кГц

        func isVoiced(_ start: Int) -> Bool {
            let end = min(start + window, samples.count)
            guard end > start else { return false }
            var sum: Float = 0
            for index in start..<end { sum += samples[index] * samples[index] }
            return (sum / Float(end - start)).squareRoot() > threshold
        }

        var first = 0
        while first < samples.count, !isVoiced(first) { first += window }
        guard first < samples.count else { return [] }

        var last = samples.count
        while last > first, !isVoiced(max(first, last - window)) { last -= window }

        let padding = 2_400 // 150 мс запаса по краям
        let start = max(0, first - padding)
        let end = min(samples.count, last + padding)
        return Array(samples[start..<end])
    }

    /// Служебные пометки в скобках: это не слова, их убираем из любого места текста.
    private static let bracketMarkers = [
        "[blank_audio]", "[silence]", "[music]", "[noise]", "[laughter]", "[applause]",
        "(music)", "(silence)", "(blank_audio)", "[музыка]", "(музыка)", "[аплодисменты]", "[смех]"
    ]

    /// Фразы, которые Whisper «досказывает» на тишине и шуме (следы субтитров из обучающих данных).
    /// Убираем их, только если весь результат состоит из них. В середине вашего текста такие слова настоящие
    /// (например, в сценарии ролика), и вырезать их молча нельзя.
    private static let hallucinatedPhrases = [
        "спасибо за просмотр", "продолжение следует",
        "субтитры сделал dimatorzok", "субтитры создавал dimatorzok", "субтитры делал dimatorzok",
        "редактор субтитров а семкин корректор а егорова",
        "thanks for watching", "thank you for watching"
    ]

    /// Убирает служебные пометки whisper, ложные фразы на тишине и зацикливания, приводит пробелы в порядок.
    static func clean(_ text: String) -> String {
        var result = text
        for marker in bracketMarkers {
            result = result.replacingOccurrences(of: marker, with: "", options: [.caseInsensitive])
        }
        result = result.replacingOccurrences(of: "\n", with: " ")
        while result.contains("  ") {
            result = result.replacingOccurrences(of: "  ", with: " ")
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        if isOnlyHallucination(result) { return "" }
        return collapsingRepetition(result)
    }

    /// `true`, если текст целиком состоит из известных ложных фраз (знаки и регистр не важны).
    static func isOnlyHallucination(_ text: String) -> Bool {
        var rest = normalizedForMatching(text)
        guard !rest.isEmpty else { return false }
        var removedAny = false
        for phrase in hallucinatedPhrases where rest.contains(phrase) {
            rest = rest.replacingOccurrences(of: phrase, with: " ")
            removedAny = true
        }
        return removedAny && rest.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Нижний регистр, только буквы и цифры, одиночные пробелы.
    private static func normalizedForMatching(_ text: String) -> String {
        let letters = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(letters).split(separator: " ").joined(separator: " ")
    }

    /// Whisper иногда зацикливается: «да да да да да …» или «я не знаю я не знаю …» десятки раз.
    /// Слово, повторённое 8 раз подряд и больше, остаётся 3 раза; фраза из 2–4 слов, повторённая 5 раз и больше, остаётся 2 раза.
    /// Обычные повторы («очень-очень», «нет-нет-нет») порогов не достигают.
    static func collapsingRepetition(_ text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let keys = words.map { normalizedForMatching($0) }
        var output: [String] = []
        var index = 0

        outer: while index < words.count {
            for length in 1...4 {
                let minimumRuns = length == 1 ? 8 : 5
                guard index + length * minimumRuns <= words.count else { continue }
                let pattern = keys[index..<index + length]
                var runs = 1
                while index + (runs + 1) * length <= words.count,
                      keys[index + runs * length..<index + (runs + 1) * length] == pattern {
                    runs += 1
                }
                if runs >= minimumRuns {
                    let kept = length == 1 ? 3 : 2
                    output += words[index..<index + length * kept]
                    index += length * runs
                    continue outer
                }
            }
            output.append(words[index])
            index += 1
        }
        return output.joined(separator: " ")
    }
}
