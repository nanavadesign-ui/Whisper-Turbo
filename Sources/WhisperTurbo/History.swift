import Foundation

/// Одна распознанная фраза в истории.
struct RecentTranscription: Equatable, Identifiable, Codable {
    var id: UUID
    let text: String
    let language: String
    /// Сколько секунд заняло распознавание.
    let duration: TimeInterval
    /// Сколько секунд речи было в записи (0 — неизвестно, у старых записей).
    let audioSeconds: TimeInterval
    let timestamp: Date

    init(
        id: UUID = UUID(),
        text: String,
        language: String,
        duration: TimeInterval,
        audioSeconds: TimeInterval = 0,
        timestamp: Date
    ) {
        self.id = id
        self.text = text
        self.language = language
        self.duration = duration
        self.audioSeconds = audioSeconds
        self.timestamp = timestamp
    }
}

/// Сколько хранить историю на диске. Максимум — двое суток: фразы бывают личными.
enum HistoryRetention: Int, CaseIterable {
    case off = 0
    case oneDay = 1
    case twoDays = 2

    /// Возраст, после которого фраза удаляется. `nil` — на диск не пишем.
    var maxAge: TimeInterval? {
        self == .off ? nil : TimeInterval(rawValue) * 24 * 3600
    }

    func title(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.off, .en): return "Off"
        case (.off, .ru): return "Нет"
        case (.oneDay, .en): return "1 day"
        case (.oneDay, .ru): return "1 день"
        case (.twoDays, .en): return "2 days"
        case (.twoDays, .ru): return "2 дня"
        }
    }
}

/// История диктовок: JSON в папке приложения, доступ только владельцу.
/// `url == nil` — хранилище в памяти (для предпросмотра интерфейса и тестов).
final class HistoryStore {
    /// В памяти и на диске держим не больше стольких фраз.
    static let maxItems = 50
    /// Сколько фраз держим в памяти, когда хранение на диске выключено.
    static let sessionOnlyItems = 3

    private let url: URL?
    private let ioQueue = DispatchQueue(label: "com.whisperturbo.history", qos: .utility)

    init(url: URL? = HistoryStore.defaultURL) {
        self.url = url
    }

    static var defaultURL: URL {
        Settings.supportDirectory.appendingPathComponent("history.json")
    }

    /// Фразы не старше срока хранения, новые первыми.
    static func pruned(
        _ items: [RecentTranscription],
        retention: HistoryRetention,
        now: Date = Date()
    ) -> [RecentTranscription] {
        let sorted = items.sorted { $0.timestamp > $1.timestamp }
        guard let maxAge = retention.maxAge else {
            return Array(sorted.prefix(sessionOnlyItems))
        }
        return Array(sorted.filter { now.timeIntervalSince($0.timestamp) <= maxAge }.prefix(maxItems))
    }

    func load(retention: HistoryRetention) -> [RecentTranscription] {
        guard let url else { return [] }
        guard retention != .off else {
            erase()
            return []
        }
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let items = try? decoder.decode([RecentTranscription].self, from: data) else {
            log("история повреждена — начинаю заново")
            erase()
            return []
        }
        let kept = Self.pruned(items, retention: retention)
        if kept.count != items.count { save(kept, retention: retention) }
        return kept
    }

    func save(_ items: [RecentTranscription], retention: HistoryRetention) {
        Self.writeSync(items, retention: retention, to: url)
    }

    func saveAsync(_ items: [RecentTranscription], retention: HistoryRetention) {
        guard let url else { return }
        ioQueue.async {
            Self.writeSync(items, retention: retention, to: url)
        }
    }

    func erase() {
        Self.eraseSync(at: url)
    }

    func eraseAsync() {
        guard let url else { return }
        ioQueue.async {
            Self.eraseSync(at: url)
        }
    }

    func flushForTests() {
        ioQueue.sync {}
    }

    private static func writeSync(_ items: [RecentTranscription], retention: HistoryRetention, to url: URL?) {
        guard let url else { return }
        guard retention != .off else {
            eraseSync(at: url)
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            log("не удалось сохранить историю: \(error.localizedDescription)")
        }
    }

    private static func eraseSync(at url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

private enum HistoryDateFormatters {
    private static let lock = NSLock()
    private static let enWeekday: DateFormatter = makeWeekdayFormatter(locale: "en_US")
    private static let ruWeekday: DateFormatter = makeWeekdayFormatter(locale: "ru_RU")

    private static func makeWeekdayFormatter(locale: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.dateFormat = "EEE"
        return formatter
    }

    static func weekday(for date: Date, lang: AppLanguage) -> String {
        lock.lock()
        defer { lock.unlock() }
        let formatter = lang == .en ? enWeekday : ruWeekday
        return formatter.string(from: date)
    }
}

/// Время фразы для списка: «14:32», «Вчера 14:32», «Пн 14:32».
func formatHistoryTime(_ date: Date, lang: AppLanguage, now: Date = Date()) -> String {
    let time = formatTimestamp(date)
    let calendar = Calendar.current
    if calendar.isDate(date, inSameDayAs: now) { return time }
    if calendar.isDate(date, inSameDayAs: calendar.date(byAdding: .day, value: -1, to: now) ?? now) {
        return (lang == .en ? "Yesterday" : "Вчера") + " " + time
    }
    return HistoryDateFormatters.weekday(for: date, lang: lang) + " " + time
}
