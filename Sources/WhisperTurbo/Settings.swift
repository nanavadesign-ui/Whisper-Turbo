import Foundation

enum InsertMode: String {
    case paste
    case type

    var title: String { title(in: Settings.appLanguage) }

    func title(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.paste, .en): return "Paste via ⌘V"
        case (.paste, .ru): return "Вставка через ⌘V"
        case (.type, .en): return "Type characters"
        case (.type, .ru): return "Печать по символам"
        }
    }

    func shortTitle(in lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.paste, .en): return "⌘V Paste"
        case (.paste, .ru): return "⌘V Буфер"
        case (.type, .en): return "Type"
        case (.type, .ru): return "Печать"
        }
    }
}

enum Settings {
    private static let defaults = UserDefaults.standard

    static var appLanguage: AppLanguage {
        get { AppLanguage(rawValue: defaults.string(forKey: "appLanguage") ?? "") ?? .en }
        set { defaults.set(newValue.rawValue, forKey: "appLanguage") }
    }

    /// "auto" означает автоопределение языка.
    static var language: String {
        get { defaults.string(forKey: "language") ?? "en" }
        set { defaults.set(newValue, forKey: "language") }
    }

    /// Коды всех языков, которые умеет выбирать пользователь (без «авто»), в привычном порядке.
    static let allLanguageCodes: [String] = LanguageOption.allCases.filter { $0 != .auto }.map(\.rawValue)

    /// Языки, из которых выбирает автоопределение. Чем короче список, тем реже модель путает язык.
    static var autoLanguages: [String] {
        get { normalizedAutoLanguages(defaults.stringArray(forKey: "autoLanguages")) }
        set { defaults.set(normalizedAutoLanguages(newValue), forKey: "autoLanguages") }
    }

    /// Оставляет только известные коды в каноническом порядке; пустой или повреждённый список означает «все».
    static func normalizedAutoLanguages(_ raw: [String]?) -> [String] {
        let wanted = Set(raw ?? [])
        let filtered = allLanguageCodes.filter { wanted.contains($0) }
        return filtered.isEmpty ? allLanguageCodes : filtered
    }

    /// Язык, который надо передать распознаванию: выбранный вручную; при автоопределении с единственным
    /// допустимым языком — он же (определять тогда нечего, и это быстрее); иначе nil — модель решает сама.
    static var dictationLanguageCode: String? {
        if let fixed = LanguageOption(rawValue: language)?.whisperCode { return fixed }
        let allowed = autoLanguages
        return allowed.count == 1 ? allowed[0] : nil
    }

    static var insertMode: InsertMode {
        get { InsertMode(rawValue: defaults.string(forKey: "insertMode") ?? "") ?? .paste }
        set { defaults.set(newValue.rawValue, forKey: "insertMode") }
    }

    static var appendSpace: Bool {
        get { defaults.object(forKey: "appendSpace") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "appendSpace") }
    }

    static var playSounds: Bool {
        get { defaults.object(forKey: "playSounds") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "playSounds") }
    }

    /// Живой черновик текста во время записи (стриминг).
    static var livePreview: Bool {
        get { defaults.object(forKey: "livePreview") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "livePreview") }
    }

    /// Подсказка whisper о пунктуации и расстановка знаков в конце фразы.
    static var smartPunctuation: Bool {
        get { defaults.object(forKey: "smartPunctuation") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "smartPunctuation") }
    }

    /// Клавиша диктовки (по умолчанию правый ⌘).
    static var hotkey: HotkeyKey {
        get { HotkeyKey(rawValue: defaults.string(forKey: "hotkey") ?? "") ?? .rightCommand }
        set { defaults.set(newValue.rawValue, forKey: "hotkey") }
    }

    /// Сколько хранить историю диктовок на диске: сутки по умолчанию, максимум двое.
    static var historyRetention: HistoryRetention {
        get {
            guard let raw = defaults.object(forKey: "historyRetention") as? Int else { return .oneDay }
            return HistoryRetention(rawValue: raw) ?? .oneDay
        }
        set { defaults.set(newValue.rawValue, forKey: "historyRetention") }
    }

    static var modelName: String {
        get { defaults.string(forKey: "modelName") ?? "openai_whisper-large-v3-v20240930_turbo_632MB" }
        set { defaults.set(newValue, forKey: "modelName") }
    }

    /// Нажатие короче этого порога считается «тапом»: запись продолжается до следующего нажатия.
    static let tapThreshold: TimeInterval = 0.35

    /// Предел одной записи. Забытая запись не должна копить гигабайты и вставлять десять минут текста в случайное окно.
    static let maxRecordingSeconds: TimeInterval = 600

    static var supportDirectory: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WhisperTurbo", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var modelsDirectory: URL {
        let url = supportDirectory.appendingPathComponent("models", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var logFileURL: URL {
        supportDirectory.appendingPathComponent("log.txt")
    }

    static var displayModelName: String {
        if modelName.contains("large-v3") && modelName.contains("turbo") {
            return "Large v3 Turbo"
        }
        if modelName.contains("large-v3") {
            return "Large v3"
        }
        var cleaned = modelName
            .replacingOccurrences(of: "openai_whisper-", with: "")
            .replacingOccurrences(of: "_", with: " ")
        if let range = cleaned.range(of: #"\bv\d{8}\b"#, options: .regularExpression) {
            cleaned.removeSubrange(range)
        }
        if let range = cleaned.range(of: #"\b\d+\s*(MB|GB)\b"#, options: [.regularExpression, .caseInsensitive]) {
            cleaned.removeSubrange(range)
        }
        cleaned = cleaned
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return cleaned.isEmpty ? modelName : cleaned
    }
}

enum LanguageOption: String, CaseIterable {
    case auto, en, ru, de, es, fr, uk

    var title: String { title(in: Settings.appLanguage) }
    var shortLabel: String { shortLabel(in: Settings.appLanguage) }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .auto: return lang == .en ? "Auto-detect" : "Автоопределение"
        case .en: return "English"
        case .ru: return "Русский"
        case .de: return "Deutsch"
        case .es: return "Español"
        case .fr: return "Français"
        case .uk: return "Українська"
        }
    }

    func shortLabel(in lang: AppLanguage) -> String {
        switch self {
        case .auto: return lang == .en ? "Auto" : "Авто"
        case .en: return "EN"
        case .ru: return "RU"
        case .de: return "DE"
        case .es: return "ES"
        case .fr: return "FR"
        case .uk: return "UK"
        }
    }

    /// nil означает `detectLanguage` в WhisperKit.
    var whisperCode: String? { self == .auto ? nil : rawValue }
}
