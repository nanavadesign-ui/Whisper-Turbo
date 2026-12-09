import Foundation

/// Журнал работы приложения: что и когда произошло. Того, что вы продиктовали, в нём быть не должно.
///
/// Тексты диктовок живут в истории и стираются по её сроку (1 или 2 дня). Журнал бессрочный и читается
/// любой программой, поэтому в него идёт только диагностика: длительности, языки, состояния, ошибки.
enum AppLog {
    /// Когда журнал вырастает больше этого размера, он переезжает в `log.old.txt`, а запись идёт заново.
    static let maxBytes = 512 * 1024
    static let redactedPlaceholder = "текст скрыт"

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

    /// При запуске: стирает тексты диктовок, оставшиеся от прежних версий, закрывает журнал для чужих
    /// глаз (права 0600) и при необходимости переносит его в архив.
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

    /// Прежние версии писали в журнал строку «распознано … (аудио …, язык ru): [текст]».
    /// Оставляем всё, кроме самого текста.
    static func redactingDictatedText(in contents: String) -> String {
        let marker = "): ["
        return contents
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard line.contains("распознано за "), let range = line.range(of: marker) else { return String(line) }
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
