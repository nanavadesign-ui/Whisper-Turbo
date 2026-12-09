import AVFoundation
import Foundation

/// Microphone capture straight to 16 kHz mono Float32, the format Whisper expects.
final class AudioRecorder {
    enum RecorderError: LocalizedError {
        case noInputDevice
        case engineFailed(String)

        var errorDescription: String? {
            switch self {
            case .noInputDevice: return "No microphone found"
            case .engineFailed(let message): return message
            }
        }
    }

    /// A new engine for every recording: it always sees the current microphone (headphones, Bluetooth, device switch).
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
    /// Signal level 0...1, delivered on the main thread.
    var onLevel: ((Float) -> Void)?
    /// The microphone vanished mid-recording and could not be recovered. What was captured stays and is returned by `stop()`.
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

        // A change of input device or format stops the engine: pick it up and keep recording.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: fresh,
            queue: .main
        ) { [weak self] _ in
            self?.recoverFromConfigurationChange()
        }
    }

    /// Stops recording and returns the accumulated 16 kHz samples.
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

    /// Installs the tap on the input and reuses the converter if the hardware format did not change.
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
                    throw RecorderError.engineFailed("Could not create the format converter")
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
            log("microphone changed during recording — recording continued")
        } catch {
            log("microphone lost during recording: \(error.localizedDescription)")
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
    /// Trims silence at both ends: removes phantom hallucinations on quiet tails and speeds up recognition.
    static func trimSilence(_ samples: [Float], threshold: Float = 0.004) -> [Float] {
        guard !samples.isEmpty else { return [] }
        let window = 320 // 20 ms at 16 kHz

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

        let padding = 2_400 // 150 ms of margin at the edges
        let start = max(0, first - padding)
        let end = min(samples.count, last + padding)
        return Array(samples[start..<end])
    }

    /// Service marks in brackets: they are not words, so they are removed from anywhere in the text.
    private static let bracketMarkers = [
        "[blank_audio]", "[silence]", "[music]", "[noise]", "[laughter]", "[applause]",
        "(music)", "(silence)", "(blank_audio)", "[музыка]", "(музыка)", "[аплодисменты]", "[смех]"
    ]

    /// Phrases Whisper "finishes" on silence and noise (traces of subtitles in the training data).
    /// They are removed only if the whole result consists of them. In the middle of your text such words are real
    /// (for example in a video script) and must not be cut out silently.
    private static let hallucinatedPhrases = [
        "спасибо за просмотр", "продолжение следует",
        "субтитры сделал dimatorzok", "субтитры создавал dimatorzok", "субтитры делал dimatorzok",
        "редактор субтитров а семкин корректор а егорова",
        "thanks for watching", "thank you for watching"
    ]

    /// Removes whisper's service marks, phantom phrases on silence and loops, and tidies up whitespace.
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

    /// `true` if the text consists entirely of known phantom phrases (punctuation and case do not matter).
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

    /// Lower case, only letters and digits, single spaces.
    private static func normalizedForMatching(_ text: String) -> String {
        let letters = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(letters).split(separator: " ").joined(separator: " ")
    }

    /// Whisper sometimes loops: "yes yes yes yes yes …" or "I don't know I don't know …" dozens of times.
    /// A word repeated 8 or more times in a row stays 3 times; a 2–4 word phrase repeated 5 or more times stays 2 times.
    /// Ordinary repeats ("very very", "no no no") do not reach the thresholds.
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
