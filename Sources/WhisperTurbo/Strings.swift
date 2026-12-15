import Foundation

enum AppLanguage: String, CaseIterable {
    case en
    case ru

    var title: String {
        switch self {
        case .en: return "English"
        case .ru: return "Русский"
        }
    }
}

struct L10n {
    let lang: AppLanguage
    /// The dictation key: substituted into the hints in place of "Right ⌘".
    var hotkey: HotkeyKey = Settings.hotkey

    private func t(_ en: String, _ ru: String) -> String {
        lang == .en ? en : ru
    }

    // MARK: - Common and header

    var windowTitle: String { "Whisper Turbo" }
    var localLabel: String { t("local", "локально") }
    var localOnAppleSilicon: String { t("Local on Apple Silicon", "Локально на Apple Silicon") }
    var aboutVoiceToCursor: String { t("Voice to cursor", "Голос → курсор") }
    var aboutLocalSpeech: String { t("Local speech recognition on Apple Silicon", "Локальное распознавание на Apple Silicon") }
    var aboutWindowTitle: String { t("About Whisper Turbo", "О Whisper Turbo") }
    var aboutEllipsis: String { t("About…", "О программе…") }

    func versionString(_ short: String, build: String) -> String {
        t("Version \(short) (\(build))", "Версия \(short) (\(build))")
    }

    // MARK: - Tabs

    var tabDictation: String { t("Dictation", "Диктовка") }
    var tabSettings: String { t("Settings", "Настройки") }

    // MARK: - Statuses

    var statusReady: String { t("Ready", "Готово") }
    var statusRecording: String { t("Recording", "Запись") }
    var statusTranscribing: String { t("Transcribing", "Распознаю") }
    var statusLoading: String { t("Loading…", "Загрузка…") }
    var statusPermissions: String { t("Permissions required", "Требуются доступы") }
    var statusError: String { t("Error", "Ошибка") }
    var statusOffline: String { t("No internet", "Нет интернета") }
    var statusNotLoaded: String { t("Not loaded", "Не загружена") }
    var statusTooltipPermissions: String { t("Whisper Turbo — Permissions required", "Whisper Turbo — нужны доступы") }

    func modelStatusTitle(_ status: Transcriber.Status) -> String {
        switch status {
        case .unloaded: return statusNotLoaded
        case .loading: return t("Loading model…", "Загрузка модели…")
        case .ready: return statusReady
        case .downloading(let done, let total):
            return t("Downloading the model… \(Self.percent(done, total))%", "Скачиваю модель… \(Self.percent(done, total))%")
        case .offline: return t("No internet — the model is not downloaded yet", "Нет интернета — модель ещё не скачана")
        case .failed(let message): return t("Error: \(message)", "Ошибка: \(message)")
        }
    }

    // MARK: - Hotkeys

    var hotkeyName: String { hotkey.title(in: lang) }
    var shortcutHoldAction: String { t("Hold", "Удерживать") }
    var shortcutTapAction: String { t("Tap to toggle", "Тап") }
    var shortcutCancelAction: String { t("Cancel", "Отмена") }

    // MARK: - Popover

    var startDictation: String { t("Start dictation", "Начать диктовку") }
    var stageHoldHint: String { t("Hold \(hotkeyName) and speak — Esc cancels", "Зажмите \(hotkeyName.lowercased()) и говорите — Esc отменяет") }
    var stopAndInsert: String { t("Stop and insert", "Остановить и вставить") }
    var cancelRecordingTooltip: String { t("Cancel recording", "Отменить запись") }
    var transcribingEllipsis: String { t("Transcribing…", "Распознаю речь…") }
    var permissionsRequired: String { t("Permissions required", "Требуются доступы") }
    var openButton: String { t("Open", "Открыть") }
    var recentSection: String { t("Recent", "Недавние") }
    var copyButton: String { t("Copy", "Копировать") }
    var copiedButton: String { t("Copied", "Скопировано") }
    var moreLabel: String { t("More", "Ещё") }
    var lessLabel: String { t("Hide", "Скрыть") }
    var speechLanguage: String { t("Language", "Язык") }
    var autoLanguagesTitle: String { t("Detect only these", "Искать только среди") }
    var autoLanguagesHint: String { t("Fewer languages, fewer mix-ups", "Чем меньше языков, тем реже путаница") }
    var insertionLabel: String { t("Insertion", "Вставка") }
    var smartPunctuation: String { t("Smart punctuation", "Умная пунктуация") }
    var trailingSpace: String { t("Trailing space", "Пробел в конце") }
    var soundEffects: String { t("Sound effects", "Звуковые сигналы") }
    var settingsEllipsis: String { t("Settings…", "Настройки…") }
    var quitButton: String { t("Quit", "Выйти") }
    var quitTooltip: String { t("Quit completely", "Выйти полностью") }
    var secondsUnit: String { t("s", "с") }

    // MARK: - Main window: Dictation

    var sectionActionRequired: String { t("Action required", "Требуются доступы") }
    var sectionShortcuts: String { t("Shortcuts", "Клавиши") }
    var sectionDictation: String { t("Dictation", "Диктовка") }
    var sectionPermissions: String { t("Permissions", "Разрешения") }
    var sectionDiagnostics: String { t("Diagnostics", "Диагностика") }
    var sectionGeneral: String { t("General", "Основные") }

    var modelLabel: String { t("Model", "Модель") }
    var connected: String { t("Connected", "Подключён") }
    var waitingForAccess: String { t("Waiting for access", "Ожидает доступ") }
    var reconnectButton: String { t("Reconnect", "Повторить") }

    var micPermissionName: String { t("Microphone", "Микрофон") }
    var accessibilityPermissionName: String { t("Accessibility", "Универсальный доступ") }
    var inputMonitoringPermissionName: String { t("Input Monitoring", "Мониторинг ввода") }

    var micPermissionRow: String { t("Microphone", "Микрофон") }
    var accessibilityPermissionRow: String { t("Accessibility", "Универсальный доступ") }
    var inputMonitoringPermissionRow: String { t("Input Monitoring", "Мониторинг ввода") }

    var permissionGranted: String { t("Granted", "Разрешено") }
    var permissionRequired: String { t("Required", "Требуется") }

    var smartPunctuationSubtitle: String { t("Capitalize and finish sentences", "Заглавная буква и знак в конце фразы") }
    var livePreviewTitle: String { t("Live text while speaking", "Живой текст во время записи") }
    var livePreviewSubtitle: String { t("See your words appear as you speak", "Слова появляются по мере речи") }
    var trailingSpaceSubtitle: String { t("Add a space after the inserted text", "Пробел после вставленного текста") }
    var soundEffectsSubtitle: String { t("Audio cues on start, stop, and cancel", "Короткие звуки начала, окончания и отмены") }

    // MARK: - Main window: Settings

    var appLanguageTitle: String { t("App language", "Язык приложения") }
    var appLanguageSubtitle: String { t("Menus, windows, and HUD", "Меню, окна и уведомления") }
    var launchAtLoginTitle: String { t("Launch at login", "Запуск при входе") }
    var launchAtLoginSubtitle: String { t("Keeps dictation ready after a restart", "Диктовка готова после перезагрузки") }

    var toolTestTitle: String { t("Test insertion", "Проверить вставку") }
    var toolTestSubtitle: String { t("Paste sample text into active field", "Вставить тестовую фразу в активное поле") }
    var toolTestButton: String { t("Test", "Проверить") }

    var toolReloadTitle: String { t("Reload hotkey", "Перезагрузить хоткей") }
    var toolReloadSubtitle: String { t("Re-register the \(hotkeyName) monitor", "Переподключить слушатель: \(hotkeyName.lowercased())") }
    var toolReloadButton: String { t("Reload", "Обновить") }

    var toolModelsTitle: String { t("Models folder", "Папка моделей") }
    var toolModelsSubtitle: String { t("Reveal local Whisper files in Finder", "Открыть локальные файлы модели в Finder") }
    var toolModelsButton: String { t("Reveal", "Открыть") }

    var toolLogTitle: String { t("Diagnostic log", "Лог диагностики") }
    var toolLogSubtitle: String { t("Open local log file", "Открыть локальный журнал работы") }
    var toolLogButton: String { t("Open", "Открыть") }

    var toolRestartTitle: String { t("Restart app", "Перезапустить") }
    var toolRestartSubtitle: String { t("Relaunch after permission changes", "Перезапустить после смены доступов") }
    var toolRestartButton: String { t("Restart", "Перезапустить") }

    // MARK: - HUD and notifications

    var hudListening: String { t("Listening…", "Слушаю…") }
    var hudToggleHint: String { t("\(hotkey.symbol) stop · Esc", "\(hotkey.symbol) стоп · Esc") }
    var hudTranscribing: String { t("Transcribing…", "Распознаю…") }
    var hudReady: String { t("Ready — hold \(hotkeyName)", "Готово — зажмите \(hotkeyName.lowercased())") }
    var hudHotkeyConnected: String { t("\(hotkeyName) connected", "\(hotkeyName) подключён") }
    var hudHotkeyChanged: String { t("Dictation key: \(hotkeyName)", "Клавиша диктовки: \(hotkeyName.lowercased())") }
    var hudNeedInputMonitoring: String { t("Input Monitoring permission required", "Нужен доступ: Мониторинг ввода") }
    var hudNeedMicrophone: String { t("Microphone permission required", "Нет доступа к микрофону") }
    var hudAllPermissionsGranted: String { t("All permissions granted — hold \(hotkeyName)", "Все доступы выданы — зажмите \(hotkeyName.lowercased())") }
    var hudRunsInBackground: String { t("In the background — hold \(hotkeyName)", "Работаю в фоне — зажмите \(hotkeyName.lowercased())") }
    var hudBackgroundNoKey: String { t("In the background, but the key isn't connected", "В фоне, но клавиша не подключена") }
    var hudAlreadyRunning: String { t("Whisper Turbo is running — press \(hotkeyName)", "Whisper Turbo уже запущен — \(hotkeyName.lowercased())") }
    var hudCopiedInstead: String { t("Can't type here — copied. Press ⌘V", "Сюда не вставить — скопировано, нажмите ⌘V") }
    var hudRecordingLimit: String { t("10-minute limit — text copied. Press ⌘V", "Лимит 10 минут — текст скопирован, нажмите ⌘V") }
    var hudMicLost: String { t("Microphone disconnected", "Микрофон отключился") }
    var hudInsertedAgain: String { t("Inserted again", "Вставлено ещё раз") }
    var hudCancelled: String { t("Cancelled", "Отменено") }
    var hudLoadingModel: String { t("Loading model…", "Загружаю модель…") }
    var hudDidNotCatch: String { t("Didn't catch that", "Не расслышал") }
    var hudTranscriptionFailed: String { t("Transcription failed", "Ошибка распознавания") }
    var testInsertSample: String { t("Whisper Turbo is connected — text insertion works.", "Whisper Turbo на связи — вставка работает.") }

    // MARK: - Menu bar and context menu

    var menuHideApp: String { t("Hide Whisper Turbo", "Скрыть Whisper Turbo") }
    var menuHideOthers: String { t("Hide Others", "Скрыть остальные") }
    var menuShowAll: String { t("Show All", "Показать все") }
    var menuRestartApp: String { t("Restart Whisper Turbo", "Перезапустить Whisper Turbo") }
    var menuQuitApp: String { t("Quit Whisper Turbo Completely", "Выйти из Whisper Turbo полностью") }
    var menuRunInBackground: String { t("Keep Running in Background", "Оставить работать в фоне") }

    var menuFile: String { t("File", "Файл") }
    var menuOpenMainWindow: String { t("Open Main Window", "Открыть главное окно") }
    var menuOpenWindow: String { t("Open Window", "Открыть окно") }
    var menuCloseWindow: String { t("Close Window", "Закрыть окно") }

    var menuDictation: String { t("Dictation", "Диктовка") }
    var menuStopDictation: String { t("Stop Dictation", "Остановить диктовку") }
    var menuLanguage: String { t("Language", "Язык") }
    var menuOpenModelsFolder: String { t("Open Models Folder", "Открыть папку моделей") }
    var menuOpenDiagnosticLog: String { t("Open Diagnostic Log", "Открыть лог диагностики") }

    var menuEdit: String { t("Edit", "Правка") }
    var menuUndo: String { t("Undo", "Отменить") }
    var menuRedo: String { t("Redo", "Повторить") }
    var menuCut: String { t("Cut", "Вырезать") }
    var menuCopy: String { t("Copy", "Копировать") }
    var menuPaste: String { t("Paste", "Вставить") }
    var menuDelete: String { t("Delete", "Удалить") }
    var menuSelectAll: String { t("Select All", "Выбрать всё") }

    var menuWindow: String { t("Window", "Окно") }
    var menuMinimize: String { t("Minimize", "Свернуть") }
    var menuZoom: String { t("Zoom", "Изменить размер") }
    var menuArrangeInFront: String { t("Bring All to Front", "Расположить по порядку") }

    // MARK: - Dictation scene, setup, sections

    var stageHoldPrefix: String { t("Hold", "Зажмите") }
    var stageHoldSuffix: String { t("and speak", "и говорите") }
    var stageTapHint: String { t("Tap once to keep recording · Esc cancels", "Короткое нажатие — запись без удержания · Esc отменяет") }
    var stageLoadingTitle: String { t("Preparing the model…", "Готовлю модель…") }
    var stageLoadingHint: String {
        t("Usually about 6 seconds. You can already speak — the text appears when it's ready.",
          "Обычно около 6 секунд. Говорить уже можно — текст появится, когда модель будет готова.")
    }
    var stageLoadingSlowHint: String {
        t("The first start after an update is slower, up to a few minutes. It happens once. You can already speak.",
          "Первый запуск после обновления дольше, до нескольких минут. Это один раз. Говорить уже можно.")
    }
    var stageFailedTitle: String { t("Couldn't load the model", "Не удалось загрузить модель") }
    var stageDownloadingTitle: String { t("Downloading the model", "Скачиваю модель") }
    var stageDownloadingHint: String {
        t("One time only. Afterwards Whisper Turbo works fully offline. Then it prepares the model for your Mac, which takes a few minutes once.",
          "Только один раз. Дальше Whisper Turbo работает без интернета. После загрузки модель настраивается под ваш Mac, это несколько минут один раз.")
    }
    func downloadAmount(_ done: Int64, _ total: Int64) -> String {
        let mb = { (bytes: Int64) in Int((Double(bytes) / 1_000_000).rounded()) }
        return t("\(mb(done)) of \(mb(total)) MB", "\(mb(done)) из \(mb(total)) МБ")
    }
    func statusDownloading(_ percent: Int) -> String { t("Downloading \(percent)%", "Скачиваю \(percent)%") }
    static func percent(_ done: Int64, _ total: Int64) -> Int {
        total > 0 ? min(100, max(0, Int((Double(done) / Double(total) * 100).rounded(.down)))) : 0
    }
    var stageOfflineTitle: String { t("No internet connection", "Нет подключения к интернету") }
    var stageOfflineHint: String {
        t("The model (about 630 MB) is downloaded once, then Whisper Turbo works fully offline. It continues by itself when you are back online.",
          "Модель (около 630 МБ) скачивается один раз, потом Whisper Turbo работает без интернета. Загрузка продолжится сама, когда сеть появится.")
    }
    var retryButton: String { t("Try again", "Повторить") }
    var hudModelOffline: String { t("No internet — the model isn't downloaded yet", "Нет интернета — модель ещё не скачана") }
    var cancelButton: String { t("Cancel", "Отмена") }
    var copyHelp: String { t("Copy to clipboard", "Скопировать в буфер обмена") }

    var sectionRecognition: String { t("Recognition", "Распознавание") }
    var sectionBehavior: String { t("Behavior", "Поведение") }

    var setupTitle: String { t("Finish setup", "Завершите настройку") }
    func setupProgress(_ done: Int, of total: Int) -> String { t("\(done) of \(total)", "\(done) из \(total)") }
    var openSettingsButton: String { t("Open Settings", "Открыть настройки") }
    var recentEmpty: String { t("Dictated phrases will appear here.", "Здесь появятся ваши диктовки.") }

    var insertionSubtitlePaste: String { t("Uses the clipboard, then restores it", "Через буфер, затем вернёт его") }
    var insertionSubtitleType: String { t("Types characters, no clipboard", "Печатает символы, без буфера") }

    // MARK: - History and the dictation key

    var sectionHistory: String { t("History", "История") }
    var historyKeepTitle: String { t("Keep history", "Хранить историю") }
    var historyKeepSubtitle: String { t("Stored only on this Mac", "Хранится только на этом Mac") }
    var historyClearTitle: String { t("Clear history", "Очистить историю") }
    var historyClearButton: String { t("Clear", "Очистить") }
    func historyCount(_ count: Int) -> String {
        switch lang {
        case .en: return count == 1 ? "1 phrase" : "\(count) phrases"
        case .ru:
            let last = count % 10, lastTwo = count % 100
            if (11...14).contains(lastTwo) { return "\(count) фраз" }
            if last == 1 { return "\(count) фраза" }
            if (2...4).contains(last) { return "\(count) фразы" }
            return "\(count) фраз"
        }
    }
    func historyKeptNote(_ retention: HistoryRetention) -> String {
        switch (retention, lang) {
        case (.off, .en): return "This session only"
        case (.off, .ru): return "Только в этом сеансе"
        case (.oneDay, .en): return "Kept for 1 day"
        case (.oneDay, .ru): return "Хранится 1 день"
        case (.twoDays, .en): return "Kept for 2 days"
        case (.twoDays, .ru): return "Хранится 2 дня"
        }
    }
    var historyEmptySubtitle: String { t("Nothing saved yet", "Пока ничего нет") }
    func showAll(_ count: Int) -> String { t("Show all (\(count))", "Показать все (\(count))") }
    func allHistory(_ count: Int) -> String { t("All history (\(count))", "Вся история (\(count))") }
    var showLess: String { t("Show less", "Свернуть") }
    var insertAgainHelp: String { t("Insert again into the previous app", "Вставить ещё раз в прошлое приложение") }

    var dictationKeyTitle: String { t("Dictation key", "Клавиша диктовки") }
    var dictationKeySubtitle: String { t("\(hotkeyName) · hold to speak", "\(hotkeyName) · зажать и говорить") }

    func recentSpeedHelp(took: TimeInterval, speech: TimeInterval) -> String {
        let took1 = String(format: "%.1f", took)
        if speech > 0.5 {
            let speech1 = String(format: "%.1f", speech)
            return t("Transcribed in \(took1) s from \(speech1) s of speech", "Распознано за \(took1) с из \(speech1) с речи")
        }
        return t("Transcribed in \(took1) s", "Распознано за \(took1) с")
    }
}
