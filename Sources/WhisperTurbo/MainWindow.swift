import AppKit
import SwiftUI

/// Sizes of the main window's title strip. The window content extends under the title (`fullSizeContentView`),
/// and the tabs with the status live in the same strip as the traffic-light buttons, on the same line.
/// The values are taken from a real window (`MainWindowController.makeWindow`), not invented.
struct WindowChrome: Equatable {
    /// Height of the title strip: the traffic lights, the tabs and the status sit centred in it.
    /// A fallback for an app built for macOS 14; the real value is measured on the window.
    var titlebarHeight: CGFloat = 38
    /// Left inset to the first element: the traffic lights plus a gap.
    var leadingInset: CGFloat = 78

    static let standard = WindowChrome()
}

private struct WindowChromeKey: EnvironmentKey {
    static let defaultValue = WindowChrome.standard
}

extension EnvironmentValues {
    var windowChrome: WindowChrome {
        get { self[WindowChromeKey.self] }
        set { self[WindowChromeKey.self] = newValue }
    }
}

/// The app's presence in the system: with a window it is an ordinary app (Dock icon, menu), in the background only the menu bar icon.
@MainActor
enum AppPresence {
    /// Needed while a window is open: without it the app has neither a Dock icon nor a menu bar.
    static func showInDock() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    /// Background: the Dock icon goes away, dictation and the menu bar icon stay.
    /// First hand focus back to the previous app: text insertion goes to the active app,
    /// and if this one stayed active, the text would go nowhere.
    static func hideFromDock() {
        NSApp.deactivate()
        NSApp.setActivationPolicy(.accessory)
    }
}

/// The app's main window: a title strip with tabs and status, a live scene and dense settings sections.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let state: AppState
    private var timer: Timer?

    /// The window exactly as the user sees it. The UI preview uses it too,
    /// to check the title strip on a real `NSWindow` rather than on a borderless imitation.
    static func makeWindow() -> (window: NSWindow, chrome: WindowChrome) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Whisper Turbo"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false

        // An empty compact toolbar makes the title strip taller (40 pt instead of 32) and puts the traffic lights
        // at its vertical centre: the tabs line up with them. There are no buttons in the toolbar.
        let toolbar = NSToolbar(identifier: "main-window-chrome")
        toolbar.allowsUserCustomization = false
        if #available(macOS 15.0, *) { toolbar.allowsDisplayModeCustomization = false }
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact

        var chrome = WindowChrome.standard
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        let titlebar = window.frame.height - window.contentLayoutRect.height
        if (28...72).contains(titlebar) { chrome.titlebarHeight = titlebar.rounded() }
        if let zoom = window.standardWindowButton(.zoomButton), let host = zoom.superview {
            let right = host.convert(zoom.frame, to: nil).maxX
            if (60...100).contains(right) { chrome.leadingInset = right.rounded() + 12 }
        }
        return (window, chrome)
    }

    init(state: AppState) {
        self.state = state
        let made = Self.makeWindow()
        window = made.window
        super.init()

        window.minSize = NSSize(width: 480, height: 480)
        window.maxSize = NSSize(width: 480, height: 880)
        window.delegate = self

        let hosting = NSHostingController(rootView: MainWindowView(state: state).environment(\.windowChrome, made.chrome))
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 480, height: 640))
        window.center()
    }

    deinit {
        timer?.invalidate()
    }

    func show(tab: MainWindowTab? = nil) {
        if let tab {
            state.selectedTab = tab
        }
        state.refreshPermissions()
        state.refreshLaunchAtLogin()
        state.pruneHistory()
        AppPresence.showInDock()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        startTimer()
        log("window shown: visible=\(window.isVisible), size=\(Int(window.frame.width))x\(Int(window.frame.height))")
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }

    /// Closes the window (for going to the background); `show` opens it again.
    func close() {
        window.close()
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.state.refreshPermissions()
            }
        }
    }
}

/// The compact "About Whisper Turbo" window.
@MainActor
final class AboutWindowController: NSObject {
    private let window: NSWindow
    private let state: AppState

    init(state: AppState) {
        self.state = state
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 350),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = state.l10n.aboutWindowTitle
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false

        let hosting = NSHostingController(rootView: AboutWindowView(state: state))
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
        window.center()
    }

    func close() {
        window.close()
    }

    func show() {
        window.title = state.l10n.aboutWindowTitle
        AppPresence.showInDock()
        NSApp.activate()
        window.center()
        window.makeKeyAndOrderFront(nil)
    }
}


// MARK: - SwiftUI main window

struct MainWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.windowChrome) private var chrome
    @ObservedObject var state: AppState

    @Namespace private var tabNamespace
    @State private var hoveredTab: MainWindowTab?
    @State private var copiedId: UUID?
    @State private var showAllHistory = false

    /// How many phrases are visible in the card while the list is collapsed.
    private let collapsedHistoryCount = 5

    private var l10n: L10n { state.l10n }

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    // MARK: Setup steps: three permissions and the hotkey

    private struct SetupStep: Identifiable {
        let id: String
        let title: String
        var detail: String? = nil
        let done: Bool
        var grantedDetail: String? = nil
        let actionTitle: String
        let action: () -> Void
    }

    private var setupSteps: [SetupStep] {
        [
            SetupStep(
                id: "microphone",
                title: l10n.micPermissionRow,
                done: state.hasMicPermission,
                actionTitle: l10n.openSettingsButton,
                action: { state.onOpenPrivacyPane("Microphone") }
            ),
            SetupStep(
                id: "accessibility",
                title: l10n.accessibilityPermissionRow,
                done: state.hasAccessibilityPermission,
                actionTitle: l10n.openSettingsButton,
                action: { state.onOpenPrivacyPane("Accessibility") }
            ),
            SetupStep(
                id: "input-monitoring",
                title: l10n.inputMonitoringPermissionRow,
                done: state.hasInputMonitoringPermission,
                actionTitle: l10n.openSettingsButton,
                action: { state.onOpenPrivacyPane("ListenEvent") }
            ),
            SetupStep(
                id: "hotkey",
                title: l10n.hotkeyName,
                detail: l10n.waitingForAccess,
                done: state.hotkeyConnected,
                grantedDetail: l10n.connected,
                actionTitle: l10n.reconnectButton,
                action: { state.onReconnectHotkey() }
            )
        ]
    }

    private var needsSetup: Bool {
        setupSteps.contains { !$0.done }
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar

            ZStack {
                ScrollView(.vertical) {
                    dictationTab
                        .padding(.horizontal, BrandSpace.xl)
                        .padding(.top, BrandSpace.xl)
                        .padding(.bottom, BrandSpace.xxl)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .opacity(state.selectedTab == .dictation ? 1 : 0)
                .allowsHitTesting(state.selectedTab == .dictation)
                .accessibilityHidden(state.selectedTab != .dictation)

                ScrollView(.vertical) {
                    settingsTab
                        .padding(.horizontal, BrandSpace.xl)
                        .padding(.top, BrandSpace.xl)
                        .padding(.bottom, BrandSpace.xxl)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .opacity(state.selectedTab == .settings ? 1 : 0)
                .allowsHitTesting(state.selectedTab == .settings)
                .accessibilityHidden(state.selectedTab != .settings)
            }
            .animation(.easeOut(duration: 0.12), value: state.selectedTab)
        }
        .frame(minWidth: 480, maxWidth: 480, minHeight: 480, maxHeight: .infinity, alignment: .top)
        // The content starts at the very top of the window: the title strip is the tab bar.
        .ignoresSafeArea(.container, edges: .top)
    }

    // MARK: - Top bar: tabs and status in the title strip

    /// The app name and icon are not repeated here: they are already in the Dock, the menu bar and the big mark
    /// on the "Dictation" tab. What remains is what is needed every second: where to go and what state the app is in.
    private var tabBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: BrandSpace.s) {
                tabButton(.dictation, title: l10n.tabDictation, showsBadge: false)
                tabButton(.settings, title: l10n.tabSettings, showsBadge: needsSetup)
                Spacer(minLength: BrandSpace.m)
                StatusLine(state: state, showsModel: false)
            }
            .padding(.leading, chrome.leadingInset - BrandSpace.s)
            .padding(.trailing, BrandSpace.xl)
            .frame(height: chrome.titlebarHeight)

            AudioLevelHairlineView(meter: state.audioMeter, isActive: state.isRecording)
        }
    }

    private func tabButton(_ tab: MainWindowTab, title: String, showsBadge: Bool) -> some View {
        let isSelected = state.selectedTab == tab
        let isHovered = hoveredTab == tab

        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                state.selectedTab = tab
            }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected || isHovered ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if showsBadge {
                    TabBadge()
                }
            }
            // The text sits at the centre of the strip (on the traffic-light line), the underline at its lower edge.
            .frame(height: chrome.titlebarHeight)
            .overlay(alignment: .bottom) {
                if isSelected {
                    TabUnderline()
                        .frame(height: 2)
                        .matchedGeometryEffect(id: "tab-underline", in: tabNamespace)
                }
            }
            // The hit area is wider than the text and spans the strip's full height; the underline stays under the text itself.
            .padding(.horizontal, BrandSpace.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .onHover { inside in
            hoveredTab = inside ? tab : (hoveredTab == tab ? nil : hoveredTab)
        }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private struct TabUnderline: View {
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            Rectangle().fill(BrandPalette.accent(for: scheme))
        }
    }

    private struct TabBadge: View {
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            Circle()
                .fill(BrandPalette.warning(for: scheme))
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
        }
    }

    // MARK: - The "Dictation" tab

    var dictationTab: some View {
        VStack(spacing: BrandSpace.xl) {
            if needsSetup {
                setupCard
            }

            stage

            recognitionSection
            behaviorSection
            recentSection
        }
    }

    // MARK: Scene: the mark is the indicator, one solid button

    private var stage: some View {
        VStack(spacing: BrandSpace.l) {
            BrandLiveMarkView(
                meter: state.audioMeter,
                isRecording: state.isRecording,
                isProcessing: state.isProcessing
            )
            .frame(width: 128, height: 88)

            stageCaption
                .frame(maxWidth: .infinity, minHeight: 56)

            stageButtons
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.18), value: state.phase)
    }

    @ViewBuilder
    private var stageCaption: some View {
        if state.isRecording {
            LiveCaption(text: state.liveText, placeholder: l10n.hudListening)
        } else if state.isProcessing {
            Color.clear
        } else if case .failed(let message) = state.modelStatus {
            VStack(spacing: BrandSpace.s) {
                VStack(spacing: 2) {
                    Text(l10n.stageFailedTitle)
                        .font(.brandBodyMedium)
                    Text(message)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                Button(l10n.retryButton) { state.onRetryModel() }
                    .buttonStyle(BrandSecondaryButtonStyle(compact: true))
            }
        } else if state.modelStatus == .offline {
            VStack(spacing: BrandSpace.s) {
                VStack(spacing: 2) {
                    Text(l10n.stageOfflineTitle)
                        .font(.brandBodyMedium)
                    Text(l10n.stageOfflineHint)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(l10n.retryButton) { state.onRetryModel() }
                    .buttonStyle(BrandSecondaryButtonStyle(compact: true))
            }
        } else if case .downloading(let done, let total) = state.modelStatus {
            ModelDownloadCaption(done: done, total: total, l10n: l10n)
        } else if state.modelStatus != .ready {
            ModelLoadingCaption(startedAt: state.modelLoadStartedAt, l10n: l10n)
        } else {
            VStack(spacing: BrandSpace.s) {
                HStack(spacing: 6) {
                    Text(l10n.stageHoldPrefix)
                    KeyCap(l10n.hotkeyName)
                    Text(l10n.stageHoldSuffix)
                }
                .font(.brandBody)

                Text(l10n.stageTapHint)
                    .font(.brandSecondary)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    @ViewBuilder
    private var stageButtons: some View {
        if state.isRecording {
            HStack(spacing: BrandSpace.s) {
                Button {
                    state.onToggleDictation()
                } label: {
                    HStack(spacing: BrandSpace.s) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(l10n.stopAndInsert)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(BrandPrimaryButtonStyle(isDestructive: true, height: 40, cornerRadius: BrandRadius.card))

                Button {
                    state.onCancelDictation()
                } label: {
                    HStack(spacing: 6) {
                        Text(l10n.cancelButton)
                        KeyCap("Esc")
                    }
                }
                .buttonStyle(BrandSecondaryButtonStyle(height: 40))
            }
        } else if state.isProcessing {
            Button {} label: {
                HStack(spacing: BrandSpace.s) {
                    ProgressView()
                        .controlSize(.small)
                        .colorScheme(.dark)
                    ElapsedLabel(
                        title: l10n.transcribingEllipsis,
                        unit: l10n.secondsUnit,
                        startedAt: state.processingStartedAt
                    )
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(BrandPrimaryButtonStyle(height: 40, cornerRadius: BrandRadius.card))
            .disabled(true)
        } else {
            Button {
                state.onToggleDictation()
            } label: {
                HStack(spacing: BrandSpace.s) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text(l10n.startDictation)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(BrandPrimaryButtonStyle(height: 40, cornerRadius: BrandRadius.card))
        }
    }

    // MARK: Setup: what is left to do

    private var setupCard: some View {
        let steps = setupSteps
        let done = steps.filter(\.done).count

        return VStack(alignment: .leading, spacing: BrandSpace.s) {
            SectionHeader(
                title: l10n.setupTitle,
                trailing: AnyView(
                    StepProgress(
                        done: done,
                        total: steps.count,
                        caption: l10n.setupProgress(done, of: steps.count)
                    )
                )
            )

            VStack(spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    if index > 0 { RowDivider() }
                    PermissionRow(
                        title: step.title,
                        detail: step.detail,
                        granted: step.done,
                        grantedDetail: step.grantedDetail,
                        actionTitle: step.actionTitle,
                        action: step.action
                    )
                    .hoverRow()
                }
            }
            .brandCard()
        }
    }

    // MARK: Recognition

    private var recognitionSection: some View {
        VStack(alignment: .leading, spacing: BrandSpace.s) {
            SectionHeader(
                title: l10n.sectionRecognition,
                trailing: AnyView(
                    Text(state.modelDisplayName)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                )
            )

            VStack(spacing: 0) {
                languageRow
                RowDivider()
                SettingRow(title: l10n.smartPunctuation, subtitle: l10n.smartPunctuationSubtitle) {
                    BrandSwitch(isOn: $state.smartPunctuation, label: l10n.smartPunctuation)
                }
                RowDivider()
                SettingRow(title: l10n.livePreviewTitle, subtitle: l10n.livePreviewSubtitle) {
                    BrandSwitch(isOn: $state.livePreview, label: l10n.livePreviewTitle)
                }
            }
            .brandCard()
        }
    }

    private var languageRow: some View {
        VStack(alignment: .leading, spacing: BrandSpace.m) {
            HStack {
                Text(l10n.speechLanguage)
                    .font(.brandBody)
                Spacer()
                Text(state.language.title(in: state.appLanguage))
                    .font(.brandSecondary)
                    .foregroundStyle(Color.secondary)
            }

            BrandSegmented(
                options: LanguageOption.allCases,
                selection: $state.language,
                title: { $0.shortLabel(in: state.appLanguage) },
                help: { $0.title(in: state.appLanguage) }
            )

            if state.language == .auto {
                VStack(alignment: .leading, spacing: BrandSpace.xs) {
                    Text(l10n.autoLanguagesTitle)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                    BrandMultiSegmented(
                        options: LanguageOption.allCases.filter { $0 != .auto },
                        selection: autoLanguageSelection,
                        title: { $0.shortLabel(in: state.appLanguage) },
                        help: { $0.title(in: state.appLanguage) }
                    )
                    Text(l10n.autoLanguagesHint)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, BrandSpace.m)
        .padding(.vertical, BrandSpace.m)
        .animation(.easeOut(duration: 0.18), value: state.language)
    }

    /// The set of languages is stored as codes, while the switch works with the list's options.
    private var autoLanguageSelection: Binding<Set<LanguageOption>> {
        Binding(
            get: { Set(state.autoLanguages.compactMap(LanguageOption.init(rawValue:))) },
            set: { state.autoLanguages = Set($0.map(\.rawValue)) }
        )
    }

    // MARK: Behaviour

    private var behaviorSection: some View {
        VStack(alignment: .leading, spacing: BrandSpace.s) {
            SectionHeader(title: l10n.sectionBehavior)

            VStack(spacing: 0) {
                SettingRow(
                    title: l10n.insertionLabel,
                    subtitle: state.insertMode == .paste ? l10n.insertionSubtitlePaste : l10n.insertionSubtitleType
                ) {
                    BrandSegmented(
                        options: [InsertMode.paste, InsertMode.type],
                        selection: $state.insertMode,
                        title: { $0.shortTitle(in: state.appLanguage) },
                        help: { $0.title(in: state.appLanguage) }
                    )
                    .frame(width: 168)
                }
                RowDivider()
                SettingRow(title: l10n.trailingSpace, subtitle: l10n.trailingSpaceSubtitle) {
                    BrandSwitch(isOn: $state.appendSpace, label: l10n.trailingSpace)
                }
                RowDivider()
                SettingRow(title: l10n.soundEffects, subtitle: l10n.soundEffectsSubtitle) {
                    BrandSwitch(isOn: $state.playSounds, label: l10n.soundEffects)
                }
            }
            .brandCard()
        }
    }

    // MARK: Recent

    private var recentSection: some View {
        let items = state.recentTranscriptions
        let visible = showAllHistory ? items : Array(items.prefix(collapsedHistoryCount))

        return VStack(alignment: .leading, spacing: BrandSpace.s) {
            SectionHeader(
                title: l10n.recentSection,
                trailing: AnyView(
                    Text(l10n.historyKeptNote(state.historyRetention))
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                )
            )

            VStack(spacing: 0) {
                if items.isEmpty {
                    if let spot = BrandAssets.image(named: colorScheme == .dark ? "empty-history-dark" : "empty-history-light") {
                        HStack(spacing: BrandSpace.m) {
                            Image(nsImage: spot)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 92, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: BrandRadius.control, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: BrandRadius.control, style: .continuous)
                                        .strokeBorder(BrandPalette.hairline(for: colorScheme), lineWidth: 1)
                                )
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: BrandSpace.xs) {
                                Text(l10n.recentEmpty)
                                    .font(.brandSecondary)
                                    .foregroundStyle(Color.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                KeyCap(l10n.hotkeyName)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, BrandSpace.m)
                        .padding(.vertical, BrandSpace.s)
                    } else {
                        Text(l10n.recentEmpty)
                            .font(.brandSecondary)
                            .foregroundStyle(Color.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, BrandSpace.m)
                            .padding(.vertical, BrandSpace.l)
                    }
                } else {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { RowDivider() }
                        recentRow(item)
                    }

                    if items.count > collapsedHistoryCount {
                        RowDivider()
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showAllHistory.toggle()
                            }
                        } label: {
                            HStack {
                                Text(showAllHistory ? l10n.showLess : l10n.showAll(items.count))
                                    .font(.brandLabel)
                                Spacer()
                                Image(systemName: showAllHistory ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, BrandSpace.m)
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .hoverRow()
                    }
                }
            }
            .brandCard()
        }
    }

    private func recentRow(_ item: RecentTranscription) -> some View {
        HStack(spacing: BrandSpace.m) {
            Text(item.text)
                .font(.brandBody)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: BrandSpace.s)

            Text("\(item.language.uppercased()) · \(String(format: "%.1f", item.duration))\(l10n.secondsUnit) · \(formatHistoryTime(item.timestamp, lang: state.appLanguage))")
                .font(.brandMono)
                .monospacedDigit()
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .help(l10n.recentSpeedHelp(took: item.duration, speech: item.audioSeconds))

            CopyIconButton(isCopied: copiedId == item.id, help: l10n.copyHelp) {
                copyItem(item)
            }
        }
        .padding(.leading, BrandSpace.m)
        .padding(.trailing, BrandSpace.xs)
        .padding(.vertical, BrandSpace.xs)
        .frame(minHeight: 40)
        .contentShape(Rectangle())
        .onTapGesture { copyItem(item) }
        .hoverRow()
    }

    private func copyItem(_ item: RecentTranscription) {
        state.onCopyText(item.text)
        withAnimation(.easeInOut(duration: 0.14)) {
            copiedId = item.id
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if copiedId == item.id {
                withAnimation(.easeInOut(duration: 0.14)) {
                    copiedId = nil
                }
            }
        }
    }

    // MARK: - The "Settings" tab

    var settingsTab: some View {
        VStack(spacing: BrandSpace.xl) {
            generalSection
            historySection
            permissionsSection
            diagnosticsSection
            settingsFooter
        }
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: BrandSpace.s) {
            SectionHeader(title: l10n.sectionGeneral)

            VStack(spacing: 0) {
                SettingRow(title: l10n.appLanguageTitle, subtitle: l10n.appLanguageSubtitle) {
                    BrandSegmented(
                        options: AppLanguage.allCases,
                        selection: $state.appLanguage,
                        title: { $0.title }
                    )
                    .frame(width: 168)
                }
                RowDivider()
                SettingRow(title: l10n.dictationKeyTitle, subtitle: l10n.dictationKeySubtitle) {
                    BrandSegmented(
                        options: HotkeyKey.allCases,
                        selection: $state.hotkey,
                        title: { $0.symbol },
                        help: { $0.title(in: state.appLanguage) }
                    )
                    .frame(width: 176)
                }
                RowDivider()
                SettingRow(title: l10n.launchAtLoginTitle, subtitle: l10n.launchAtLoginSubtitle) {
                    BrandSwitch(
                        isOn: Binding(
                            get: { state.launchAtLogin },
                            set: { state.setLaunchAtLogin($0) }
                        ),
                        label: l10n.launchAtLoginTitle
                    )
                }
            }
            .brandCard()
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: BrandSpace.s) {
            SectionHeader(title: l10n.sectionHistory)

            VStack(spacing: 0) {
                SettingRow(title: l10n.historyKeepTitle, subtitle: l10n.historyKeepSubtitle) {
                    BrandSegmented(
                        options: HistoryRetention.allCases,
                        selection: $state.historyRetention,
                        title: { $0.title(in: state.appLanguage) }
                    )
                    .frame(width: 204)
                }
                RowDivider()
                SettingRow(
                    title: l10n.historyClearTitle,
                    subtitle: state.recentTranscriptions.isEmpty
                        ? l10n.historyEmptySubtitle
                        : l10n.historyCount(state.recentTranscriptions.count)
                ) {
                    Button(l10n.historyClearButton) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            state.clearHistory()
                        }
                    }
                    .buttonStyle(BrandGhostButtonStyle(tint: BrandPalette.destructive(for: colorScheme)))
                    .font(.brandLabel)
                    .disabled(state.recentTranscriptions.isEmpty)
                }
            }
            .brandCard()
        }
    }

    private var permissionsSection: some View {
        let steps = setupSteps

        return VStack(alignment: .leading, spacing: BrandSpace.s) {
            SectionHeader(title: l10n.sectionPermissions)

            VStack(spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    if index > 0 { RowDivider() }
                    PermissionRow(
                        title: step.title,
                        detail: step.detail,
                        granted: step.done,
                        grantedDetail: step.grantedDetail,
                        actionTitle: step.actionTitle,
                        action: step.action
                    )
                    .hoverRow()
                }
            }
            .brandCard()
        }
    }

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: BrandSpace.s) {
            SectionHeader(title: l10n.sectionDiagnostics)

            VStack(spacing: 0) {
                toolRow(
                    icon: "text.badge.checkmark",
                    title: l10n.toolTestTitle,
                    subtitle: l10n.toolTestSubtitle,
                    buttonTitle: l10n.toolTestButton,
                    action: { state.onTestInsert() }
                )
                RowDivider()
                toolRow(
                    icon: "folder",
                    title: l10n.toolModelsTitle,
                    subtitle: l10n.toolModelsSubtitle,
                    buttonTitle: l10n.toolModelsButton,
                    action: { state.onOpenModelsFolder() }
                )
                RowDivider()
                toolRow(
                    icon: "doc.text",
                    title: l10n.toolLogTitle,
                    subtitle: l10n.toolLogSubtitle,
                    buttonTitle: l10n.toolLogButton,
                    action: { state.onOpenLogFile() }
                )
                RowDivider()
                toolRow(
                    icon: "arrow.clockwise",
                    title: l10n.toolRestartTitle,
                    subtitle: l10n.toolRestartSubtitle,
                    buttonTitle: l10n.toolRestartButton,
                    action: { state.onRestart() }
                )
            }
            .brandCard()
        }
    }

    private func toolRow(icon: String, title: String, subtitle: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        SettingRow(icon: icon, title: title, subtitle: subtitle) {
            Button(buttonTitle, action: action)
                .buttonStyle(BrandGhostButtonStyle())
                .font(.brandLabel)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .hoverRow()
    }

    private var settingsFooter: some View {
        HStack {
            Text("v\(shortVersion) · \(l10n.localOnAppleSilicon)")
                .font(.brandMono)
                .foregroundStyle(Color.secondary)
            Spacer()
            Button(l10n.aboutEllipsis) {
                state.onOpenAbout()
            }
            .buttonStyle(BrandGhostButtonStyle())
            .font(.brandLabel)
        }
        .padding(.horizontal, BrandSpace.xs)
    }
}

// MARK: - The "About Whisper Turbo" window

struct AboutWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: AppState

    private var l10n: L10n { state.l10n }

    private var versionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return l10n.versionString(short, build: build)
    }

    var body: some View {
        VStack(spacing: BrandSpace.l) {
            if let art = BrandAssets.image(named: "about-artwork") {
                ZStack(alignment: .bottom) {
                    Image(nsImage: art)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(height: 112)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: BrandRadius.card, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: BrandRadius.card, style: .continuous)
                                .strokeBorder(BrandPalette.hairline(for: colorScheme), lineWidth: 1)
                        )
                        .accessibilityHidden(true)

                    BrandAppIconView(size: 64)
                        .offset(y: 28)
                }
                .padding(.bottom, 28)
            } else {
                BrandAppIconView(size: 72)
            }

            VStack(spacing: BrandSpace.xs) {
                BrandWordmarkView(size: 15)
                Text(versionText)
                    .font(.brandMono)
                    .foregroundStyle(Color.secondary)
            }

            VStack(spacing: BrandSpace.xs) {
                Text(l10n.aboutVoiceToCursor)
                    .font(.brandBodyMedium)
                Text(l10n.aboutLocalSpeech)
                    .font(.brandSecondary)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                Text(state.modelDisplayName)
                    .font(.brandMono)
                    .foregroundStyle(Color.secondary)
            }
        }
        .padding(.top, 32)
        .padding(.horizontal, BrandSpace.l)
        .padding(.bottom, BrandSpace.xxl)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
    }
}
