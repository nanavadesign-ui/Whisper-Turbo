import AppKit
import SwiftUI

/// Offline rendering of screens to PNG: `WhisperTurbo --render-ui <folder>`.
///
/// Lets you look at the interface in real pixels (with real AppKit controls)
/// without starting the microphone, hotkey and model. It does not touch the user's settings:
/// the interface language is supplied through `register(defaults:)`, which lives only in the process's memory.
@MainActor
enum UIPreview {
    static func outputDirectory(from arguments: [String] = CommandLine.arguments) -> URL? {
        guard let flag = arguments.firstIndex(of: "--render-ui"), flag + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
    }

    static func run(outputDirectory: URL) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        for scenario in scenarios() {
            for dark in [true, false] {
                let suffix = dark ? "dark" : "light"
                let url = outputDirectory.appendingPathComponent("\(scenario.name)-\(suffix).png")
                guard let png = render(scenario, dark: dark) else {
                    FileHandle.standardError.write(Data("could not render \(scenario.name)-\(suffix)\n".utf8))
                    continue
                }
                try? png.write(to: url)
            }
        }
    }

    // MARK: - Scenarios

    private struct Scenario {
        let name: String
        let size: CGSize
        let backdrop: Backdrop
        let view: AnyView
        /// Draw with the real app window (with a title strip and traffic lights). Suits calm
        /// states: in a window that is not on screen, scenes with endless animation (recording) lay out in jerks.
        var realWindow = false
        /// The main window as a borderless imitation: the title strip sizes and the traffic lights come from a real window.
        var drawsWindowChrome = false
    }

    private enum Backdrop {
        case window
        case popover
        case desktop
    }

    private static let mainSize = CGSize(width: 480, height: 820)
    /// Title strip sizes captured from a real window (once per launch).
    private static let measuredChrome = MainWindowController.makeWindow().chrome
    private static let popoverWidth: CGFloat = 320

    private static func state(
        _ language: AppLanguage = .en,
        hotkey: HotkeyKey = .rightCommand,
        retention: HistoryRetention = .oneDay,
        autoLanguages: [String]? = nil,
        _ configure: (AppState) -> Void = { _ in }
    ) -> AppState {
        // Settings are only registered as defaults: the real ones are not touched.
        UserDefaults.standard.register(defaults: [
            "appLanguage": language.rawValue,
            "language": autoLanguages == nil ? "en" : "auto",
            "autoLanguages": autoLanguages ?? Settings.allLanguageCodes,
            "insertMode": "paste",
            "hotkey": hotkey.rawValue,
            "historyRetention": retention.rawValue
        ])
        // The history is in memory: the preview neither reads nor writes the real history file.
        let state = AppState(history: HistoryStore(url: nil))
        state.modelStatus = .ready
        state.hotkeyConnected = true
        state.hasMicPermission = true
        state.hasAccessibilityPermission = true
        state.hasInputMonitoringPermission = true
        configure(state)
        return state
    }

    private static func recents(_ lang: AppLanguage, many: Bool = false) -> [RecentTranscription] {
        let now = Date()
        var items: [RecentTranscription]
        if lang == .ru {
            items = [
                RecentTranscription(text: "Привет, как дела? Напиши мне, когда будешь свободен.", language: "ru", duration: 1.2, audioSeconds: 4.8, timestamp: now.addingTimeInterval(-40)),
                RecentTranscription(text: "Перенеси встречу на четверг, на три часа дня.", language: "ru", duration: 0.9, audioSeconds: 3.1, timestamp: now.addingTimeInterval(-600)),
                RecentTranscription(text: "Спасибо!", language: "ru", duration: 0.6, audioSeconds: 0.9, timestamp: now.addingTimeInterval(-2400))
            ]
        } else {
            items = [
                RecentTranscription(text: "Can we move the review to Thursday at three? I'll send the notes before.", language: "en", duration: 1.2, audioSeconds: 5.4, timestamp: now.addingTimeInterval(-40)),
                RecentTranscription(text: "Thanks, that works for me.", language: "en", duration: 0.8, audioSeconds: 2.0, timestamp: now.addingTimeInterval(-600)),
                RecentTranscription(text: "Remind me to call the dentist tomorrow morning.", language: "en", duration: 0.9, audioSeconds: 3.2, timestamp: now.addingTimeInterval(-2400))
            ]
        }
        guard many else { return items }
        let extra: [(String, String, Double)] = lang == .ru
            ? [("Не забудь отправить счёт до пятницы.", "ru", -9000), ("Давай созвонимся завтра утром.", "ru", -16000),
               ("Отличная идея, поехали!", "ru", -30000), ("Я буду на месте через десять минут.", "ru", -90000),
               ("Сохрани это в заметках.", "ru", -120000), ("Что у нас по бюджету?", "ru", -150000)]
            : [("Don't forget to send the invoice before Friday.", "en", -9000), ("Let's catch up tomorrow morning.", "en", -16000),
               ("Great idea, let's go!", "en", -30000), ("I'll be there in ten minutes.", "en", -90000),
               ("Save this to my notes.", "en", -120000), ("What's the status on the budget?", "en", -150000)]
        for (text, code, offset) in extra {
            items.append(RecentTranscription(text: text, language: code, duration: 1.0, audioSeconds: 3.5, timestamp: now.addingTimeInterval(offset)))
        }
        return items
    }

    private static func withRecents(_ lang: AppLanguage, many: Bool = false) -> (AppState) -> Void {
        { state in
            for item in recents(lang, many: many).reversed() { state.recordTranscription(item) }
        }
    }

    private static func scenarios() -> [Scenario] {
        var list: [Scenario] = []

        func main(
            _ name: String,
            lang: AppLanguage = .en,
            tab: MainWindowTab = .dictation,
            hotkey: HotkeyKey = .rightCommand,
            retention: HistoryRetention = .oneDay,
            height: CGFloat = 820,
            real: Bool = false,
            autoLanguages: [String]? = nil,
            _ configure: @escaping (AppState) -> Void = { _ in }
        ) {
            let s = state(lang, hotkey: hotkey, retention: retention, autoLanguages: autoLanguages) { st in
                st.selectedTab = tab
                configure(st)
            }
            list.append(Scenario(name: name, size: CGSize(width: mainSize.width, height: height), backdrop: .window, view: AnyView(MainWindowView(state: s)), realWindow: real, drawsWindowChrome: !real))
        }

        func popover(
            _ name: String,
            lang: AppLanguage = .en,
            hotkey: HotkeyKey = .rightCommand,
            _ configure: @escaping (AppState) -> Void = { _ in }
        ) {
            let s = state(lang, hotkey: hotkey, configure)
            let view = MenuPopoverView(state: s, closePopover: {}, startDictationFromMenu: {})
            list.append(Scenario(name: name, size: CGSize(width: popoverWidth, height: 560), backdrop: .popover, view: AnyView(view)))
        }

        main("main-idle", withRecents(.en))
        // The whole real window: checking the header against the real title strip and traffic lights.
        main("main-real-idle", real: true, withRecents(.en))
        main("main-real-settings-ru", lang: .ru, tab: .settings, real: true)
        main("main-idle-empty", height: 855)
        main("main-idle-ru", lang: .ru, withRecents(.ru))
        main("main-recording") { s in
            s.phase = .recording(.hold)
            s.recordingStartedAt = Date().addingTimeInterval(-7)
            s.audioLevel = 0.55
            s.liveText = "Can we move the review to Thursday at"
        }
        main("main-recording-silent") { s in
            s.phase = .recording(.toggle)
            s.recordingStartedAt = Date().addingTimeInterval(-2)
            s.audioLevel = 0.05
        }
        main("main-processing") { s in
            withRecents(.en)(s)
            s.phase = .processing
            s.processingStartedAt = Date().addingTimeInterval(-1.4)
        }
        main("main-history-many", retention: .twoDays, height: 1240, withRecents(.en, many: true))
        main("main-idle-option", hotkey: .rightOption, withRecents(.en))
        main("main-setup") { s in
            s.hasAccessibilityPermission = false
            s.hasInputMonitoringPermission = false
            s.hotkeyConnected = false
        }
        main("main-loading") { s in
            s.modelStatus = .loading
            s.modelLoadStartedAt = Date().addingTimeInterval(-8)
        }
        main("main-loading-slow") { s in
            s.modelStatus = .loading
            s.modelLoadStartedAt = Date().addingTimeInterval(-95)
        }
        main("main-loading-slow-ru", lang: .ru) { s in
            s.modelStatus = .loading
            s.modelLoadStartedAt = Date().addingTimeInterval(-95)
        }
        main("main-downloading") { s in s.modelStatus = .downloading(done: 241_000_000, total: 632_000_000) }
        main("main-downloading-ru", lang: .ru) { s in s.modelStatus = .downloading(done: 241_000_000, total: 632_000_000) }
        main("main-offline") { s in s.modelStatus = .offline }
        main("main-offline-ru", lang: .ru) { s in s.modelStatus = .offline }
        main("main-failed") { s in s.modelStatus = .failed("Model files are damaged. Delete the models folder and restart.") }
        main("main-settings", tab: .settings, retention: .twoDays, height: 1100, withRecents(.en, many: true))
        main("main-settings-empty", tab: .settings)
        main("main-settings-setup", tab: .settings) { s in
            s.hasInputMonitoringPermission = false
            s.hotkeyConnected = false
        }
        main("main-settings-ru", lang: .ru, tab: .settings, retention: .twoDays, height: 1100, withRecents(.ru, many: true))
        main("main-auto-ru", lang: .ru, autoLanguages: ["ru", "en"], withRecents(.ru))
        main("main-auto-en", autoLanguages: ["en", "de", "fr"], withRecents(.en))

        popover("popover-idle", withRecents(.en))
        popover("popover-empty")
        popover("popover-ru", lang: .ru, withRecents(.ru))
        popover("popover-processing") { s in
            withRecents(.en)(s)
            s.phase = .processing
            s.processingStartedAt = Date().addingTimeInterval(-1.2)
        }
        popover("popover-recording") { s in
            s.phase = .recording(.hold)
            s.recordingStartedAt = Date().addingTimeInterval(-4)
            s.audioLevel = 0.5
        }
        popover("popover-setup") { s in
            s.hasInputMonitoringPermission = false
            s.hotkeyConnected = false
        }

        func hud(_ name: String, _ configure: @escaping (HUDModel) -> Void) {
            let model = HUDModel()
            configure(model)
            model.isVisible = true
            list.append(Scenario(name: name, size: HUDView.panelSize, backdrop: .desktop, view: AnyView(HUDView(model: model))))
        }

        hud("hud-listening") { m in
            m.state = .recording(isToggleMode: false)
            m.startedAt = Date().addingTimeInterval(-3)
            m.pushLevel(0.5)
        }
        hud("hud-live") { m in
            m.state = .recording(isToggleMode: false)
            m.startedAt = Date().addingTimeInterval(-9)
            m.liveText = "Can we move the review to Thursday at three"
            m.pushLevel(0.7)
        }
        hud("hud-live-long") { m in
            m.state = .recording(isToggleMode: true)
            m.startedAt = Date().addingTimeInterval(-34)
            m.liveText = "Can we move the review to Thursday at three? I'll send the notes before, and then we can walk through the open questions"
            m.pushLevel(0.4)
        }
        hud("hud-processing") { m in
            m.state = .processing
            m.processingStartedAt = Date().addingTimeInterval(-1.4)
        }
        hud("hud-copied") { m in m.state = .warning("Can't type here — copied. Press ⌘V") }
        hud("hud-inserted") { m in m.state = .inserted("Can we move the review to Thursday at three?") }
        hud("hud-warning") { m in m.state = .warning("Microphone permission required") }
        hud("hud-message") { m in m.state = .message("Ready — hold Right ⌘") }

        let about = state()
        list.append(Scenario(name: "about", size: CGSize(width: 320, height: 332), backdrop: .window, view: AnyView(AboutWindowView(state: about))))

        return list
    }

    // MARK: - Rendering

    /// The main window: the same `NSWindow` as in the app, captured together with the title strip.
    /// The window is not shown on screen, so the traffic lights in the shot are grey (the window is inactive): their position is what matters.
    private static func renderRealWindow(_ scenario: Scenario, dark: Bool) -> Data? {
        let scheme: ColorScheme = dark ? .dark : .light
        let made = MainWindowController.makeWindow()
        let window = made.window
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentViewController = NSHostingController(
            rootView: scenario.view
                .environment(\.windowChrome, made.chrome)
                .environment(\.colorScheme, scheme)
        )
        window.setContentSize(scenario.size)
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))

        guard let frame = window.contentView?.superview else { return nil }
        // The window is not on screen, so AppKit does not redraw it by itself: let SwiftUI finish the layout,
        // then force the view to redraw. Scenes with endless animation (recording) are captured unreliably this way,
        // so only calm states are drawn with the real window.
        let expectedScrollHeight = window.contentLayoutRect.height - 4
        for _ in 0..<12 {
            window.contentViewController?.view.needsLayout = true
            frame.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            // Wait until the scrollable area fills the whole window under the bar.
            if let scroll = scrollViews(in: frame).first, scroll.frame.height >= expectedScrollHeight { break }
        }
        frame.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        frame.display()

        guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return nil }
        frame.cacheDisplay(in: frame.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        var found: [NSScrollView] = []
        if let scroll = view as? NSScrollView { found.append(scroll) }
        for sub in view.subviews { found += scrollViews(in: sub) }
        return found
    }

    private static func render(_ scenario: Scenario, dark: Bool) -> Data? {
        if scenario.realWindow { return renderRealWindow(scenario, dark: dark) }
        let scheme: ColorScheme = dark ? .dark : .light
        let backdropColor: Color = {
            switch scenario.backdrop {
            case .window: return Color(nsColor: .windowBackgroundColor)
            case .popover: return dark ? Color(hex: 0x2A2A2C) : Color(hex: 0xF2F2F4)
            case .desktop:
                return dark ? Color(hex: 0x1B2236) : Color(hex: 0xC9D3EA)
            }
        }()

        let chrome = measuredChrome
        let root = ZStack(alignment: .topLeading) {
            backdropColor
            if scenario.drawsWindowChrome {
                scenario.view.environment(\.windowChrome, chrome)
                TrafficLightsMock(chrome: chrome)
            } else {
                scenario.view
            }
        }
        .frame(width: scenario.size.width, height: scenario.size.height, alignment: .topLeading)
        .environment(\.colorScheme, scheme)

        let hosting = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: scenario.size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: scenario.size)
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}

/// Traffic lights for the borderless imitation of the main window: the same coordinates as the real buttons (12, 32, 52 pt;
/// diameter 14 pt), at the vertical centre of the measured title strip.
private struct TrafficLightsMock: View {
    let chrome: WindowChrome

    var body: some View {
        HStack(spacing: 6) {
            ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { hex in
                Circle().fill(Color(hex: UInt32(hex))).frame(width: 14, height: 14)
            }
        }
        .padding(.leading, 12)
        .frame(height: chrome.titlebarHeight, alignment: .center)
        .allowsHitTesting(false)
    }
}
