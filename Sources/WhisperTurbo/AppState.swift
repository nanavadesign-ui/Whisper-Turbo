import Combine
import Foundation
import ServiceManagement

enum RecordingMode: Equatable {
    case hold
    case toggle
}

enum DictationPhase: Equatable {
    case idle
    case recording(RecordingMode)
    case processing
}

enum MainWindowTab: String, CaseIterable {
    case dictation
    case settings
}

@MainActor
final class AppState: ObservableObject {
    @Published var phase: DictationPhase = .idle {
        didSet {
            guard phase != oldValue else { return }
            processingStartedAt = phase == .processing ? Date() : nil
        }
    }
    @Published var modelStatus: Transcriber.Status = .unloaded {
        didSet {
            guard modelStatus != oldValue else { return }
            modelLoadStartedAt = modelStatus == .loading ? Date() : nil
        }
    }
    /// When the model started loading: used to show how long we have been waiting.
    @Published var modelLoadStartedAt: Date?
    /// When recognition started: used to show the time on the button and in the bar.
    @Published var processingStartedAt: Date?
    @Published var hotkeyConnected: Bool = false
    @Published var hasMicPermission: Bool = AudioRecorder.hasPermission
    @Published var hasAccessibilityPermission: Bool = HotkeyMonitor.hasAccessibility
    @Published var hasInputMonitoringPermission: Bool = HotkeyMonitor.hasPermission
    /// Smoothed microphone level outside `@Published`: audio buffers must not redraw whole windows.
    let audioMeter = AudioMeter()
    var audioLevel: CGFloat {
        get { audioMeter.currentLevel }
        set { newValue <= 0 ? audioMeter.reset() : audioMeter.setStatic(newValue) }
    }
    @Published var liveText: String = ""
    @Published var recordingStartedAt: Date?
    @Published var recentTranscriptions: [RecentTranscription] = []
    @Published var selectedTab: MainWindowTab = .dictation
    @Published var launchAtLogin: Bool

    @Published var hotkey: HotkeyKey {
        didSet {
            guard hotkey != oldValue else { return }
            Settings.hotkey = hotkey
            onHotkeyChanged()
        }
    }
    @Published var historyRetention: HistoryRetention {
        didSet {
            guard historyRetention != oldValue else { return }
            Settings.historyRetention = historyRetention
            pruneHistory(forceSave: true)
        }
    }

    @Published var appLanguage: AppLanguage {
        didSet {
            Settings.appLanguage = appLanguage
            if oldValue != appLanguage {
                onAppLanguageChanged()
            }
        }
    }
    @Published var language: LanguageOption {
        didSet { Settings.language = language.rawValue }
    }
    @Published var autoLanguages: Set<String> {
        didSet { Settings.autoLanguages = Array(autoLanguages) }
    }
    @Published var insertMode: InsertMode {
        didSet { Settings.insertMode = insertMode }
    }
    @Published var appendSpace: Bool {
        didSet { Settings.appendSpace = appendSpace }
    }
    @Published var playSounds: Bool {
        didSet { Settings.playSounds = playSounds }
    }
    @Published var smartPunctuation: Bool {
        didSet { Settings.smartPunctuation = smartPunctuation }
    }
    @Published var livePreview: Bool {
        didSet { Settings.livePreview = livePreview }
    }

    var onToggleDictation: () -> Void = {}
    var onCancelDictation: () -> Void = {}
    var onOpenMainWindow: (MainWindowTab) -> Void = { _ in }
    var onOpenAbout: () -> Void = {}
    var onOpenPrivacyPane: (String) -> Void = { _ in }
    var onOpenModelsFolder: () -> Void = {}
    var onOpenLogFile: () -> Void = {}
    var onReconnectHotkey: () -> Void = {}
    var onTestInsert: () -> Void = {}
    var onRestart: () -> Void = {}
    /// Load the model again (after a failure or without network).
    var onRetryModel: () -> Void = {}
    var onQuit: () -> Void = {}
    /// ⌘Q and Ctrl+Q: close the windows and remove the Dock icon while dictation keeps working.
    var onGoToBackground: () -> Void = {}
    var onCopyText: (String) -> Void = { _ in }
    var onInsertText: (String) -> Void = { _ in }
    var onHotkeyChanged: () -> Void = {}
    var onAppLanguageChanged: () -> Void = {}

    private let history: HistoryStore

    init(history: HistoryStore = HistoryStore()) {
        self.history = history
        self.hotkey = Settings.hotkey
        self.historyRetention = Settings.historyRetention
        self.recentTranscriptions = history.load(retention: Settings.historyRetention)
        self.appLanguage = Settings.appLanguage
        self.language = LanguageOption(rawValue: Settings.language) ?? .en
        self.autoLanguages = Set(Settings.autoLanguages)
        self.insertMode = Settings.insertMode
        self.appendSpace = Settings.appendSpace
        self.playSounds = Settings.playSounds
        self.smartPunctuation = Settings.smartPunctuation
        self.livePreview = Settings.livePreview
        self.launchAtLogin = Self.currentLaunchAtLogin()
    }

    var l10n: L10n {
        L10n(lang: appLanguage, hotkey: hotkey)
    }

    var lastTranscription: RecentTranscription? {
        recentTranscriptions.first
    }

    var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    var isProcessing: Bool {
        phase == .processing
    }

    var allPermissionsGranted: Bool {
        hasMicPermission && hasAccessibilityPermission && hasInputMonitoringPermission
    }

    var missingPermissionNames: [String] {
        var missing: [String] = []
        if !hasMicPermission { missing.append(l10n.micPermissionName) }
        if !hasAccessibilityPermission { missing.append(l10n.accessibilityPermissionName) }
        if !hasInputMonitoringPermission { missing.append(l10n.inputMonitoringPermissionName) }
        return missing
    }

    var modelDisplayName: String {
        Settings.displayModelName
    }

    /// Adds a phrase to the history and saves it to disk in the background: even if insertion fails,
    /// the text stays.
    func recordTranscription(_ item: RecentTranscription) {
        recentTranscriptions.insert(item, at: 0)
        pruneHistory(forceSave: true)
    }

    /// Removes expired phrases and saves the file only if the list changed (or on an explicit save).
    func pruneHistory(forceSave: Bool = false) {
        let kept = HistoryStore.pruned(recentTranscriptions, retention: historyRetention)
        let changed = kept != recentTranscriptions
        if changed { recentTranscriptions = kept }
        if changed || forceSave {
            history.saveAsync(kept, retention: historyRetention)
        }
    }

    func clearHistory() {
        recentTranscriptions = []
        history.eraseAsync()
    }

    func refreshPermissions() {
        let mic = AudioRecorder.hasPermission
        let accessibility = HotkeyMonitor.hasAccessibility
        let input = HotkeyMonitor.hasPermission

        if hasMicPermission != mic { hasMicPermission = mic }
        if hasAccessibilityPermission != accessibility { hasAccessibilityPermission = accessibility }
        if hasInputMonitoringPermission != input { hasInputMonitoringPermission = input }
    }

    func refreshLaunchAtLogin() {
        let current = Self.currentLaunchAtLogin()
        if launchAtLogin != current {
            launchAtLogin = current
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            launchAtLogin = false
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            log("autostart setup error: \(error.localizedDescription)")
        }
        launchAtLogin = Self.currentLaunchAtLogin()
    }

    private static func currentLaunchAtLogin() -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        return SMAppService.mainApp.status == .enabled
    }
}
