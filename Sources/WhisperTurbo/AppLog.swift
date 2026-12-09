import Foundation

/// The app's activity log: what happened and when. What you dictated must never appear in it.
///
/// Dictated texts live in the history and are erased when its retention expires (1 or 2 days). The log is unbounded and readable
/// by any program, so only diagnostics go into it: durations, languages, states, errors.
enum AppLog {
    /// When the log grows beyond this size it moves to `log.old.txt` and a fresh file starts.
    static let maxBytes = 512 * 1024
    static let redactedPlaceholder = "text hidden"

    private static let lock = NSLock()
    private static let ioQueue = DispatchQueue(label: "com.whisperturbo.applog", qos: .utility)
    private static let timestampFormatter = ISO8601DateFormatter()

    static func write(_ message: String, to url: URL = Settings.logFileURL) {
        NSLog("Whisper Turbo: %@", message)
        writeSync(message, date: Date(), to: url)
    }

    static func writeAsync(_ message: String, to url: URL = Settings.logFileURL) {
        NSLog("Whisper Turbo: %@", message)
        let now = Date()
        ioQueue.async {
            writeSync(message, date: now, to: url)
        }
    }

    static func flushForTests() {
        ioQueue.sync {}
    }

    private static func writeSync(_ message: String, date: Date, to url: URL) {
        lock.lock()
        defer { lock.unlock() }
        let line = timestampFormatter.string(from: date) + " " + message + "\n"
        guard let data = line.data(using: .utf8) else { return }

        rotateIfNeeded(at: url)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
    }

    /// At launch: erases dictated texts left over from other versions, closes the log to prying
    /// eyes (permissions 0600) and moves it to the archive if needed.
    static func prepare(at url: URL = Settings.logFileURL) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? Data(contentsOf: url), let contents = String(data: data, encoding: .utf8) {
            let cleaned = redactingDictatedText(in: contents)
            if cleaned != contents {
                try? cleaned.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        rotateIfNeeded(at: url)
        let archive = archiveURL(for: url)
        if FileManager.default.fileExists(atPath: archive.path) {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.path)
        }
    }

    /// A transcription line looks like "transcribed in … (audio …, language ru): [text]".
    /// Everything except the text itself is kept.
    static func redactingDictatedText(in contents: String) -> String {
        let marker = "): ["
        return contents
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard line.contains("transcribed"), let range = line.range(of: marker) else { return String(line) }
                return String(line[..<range.lowerBound]) + "): [\(redactedPlaceholder)]"
            }
            .joined(separator: "\n")
    }

    static func archiveURL(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("log.old.txt")
    }

    private static func rotateIfNeeded(at url: URL) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size > maxBytes else { return }
        let archive = archiveURL(for: url)
        try? FileManager.default.removeItem(at: archive)
        try? FileManager.default.moveItem(at: url, to: archive)
    }
}
