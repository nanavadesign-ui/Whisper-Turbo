import AppKit
import SwiftUI

/// The status item menu controller: left click opens an interactive popover, right click a quick context menu.
@MainActor
final class MenuPopoverController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let state: AppState
    private let popover = NSPopover()

    private weak var previousApp: NSRunningApplication?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var hostingController: NSHostingController<MenuPopoverView>?

    init(statusItem: NSStatusItem, state: AppState) {
        self.statusItem = statusItem
        self.state = state
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        statusItem.menu = nil
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    deinit {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(from: sender)
            return
        }
        let isRightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
        if isRightClick {
            closePopover()
            showContextMenu(from: sender)
        } else {
            togglePopover(from: sender)
        }
    }

    private func togglePopover(from button: NSStatusBarButton) {
        if popover.isShown {
            closePopover()
        } else {
            openPopover(from: button)
        }
    }

    private func openPopover(from button: NSStatusBarButton) {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        } else {
            previousApp = nil
        }

        state.refreshPermissions()
        state.pruneHistory()

        let hosting: NSHostingController<MenuPopoverView>
        if let existing = hostingController {
            hosting = existing
        } else {
            let rootView = MenuPopoverView(
                state: state,
                closePopover: { [weak self] in self?.closePopover() },
                startDictationFromMenu: { [weak self] in self?.triggerDictationAndRestoreFocus() },
                insertAgain: { [weak self] text in self?.insertAndRestoreFocus(text) }
            )
            let created = NSHostingController(rootView: rootView)
            created.sizingOptions = [.preferredContentSize]
            hostingController = created
            popover.contentViewController = created
            hosting = created
        }

        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        hosting.view.window?.makeKey()

        installMonitors()
    }

    func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
        removeMonitors()
    }

    func popoverDidClose(_ notification: Notification) {
        removeMonitors()
    }

    private func triggerDictationAndRestoreFocus() {
        let targetApp = previousApp
        closePopover()
        if let targetApp, !targetApp.isTerminated {
            targetApp.activate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.state.onToggleDictation()
        }
    }

    /// "Insert again": return focus to the previous app and insert the phrase into it.
    private func insertAndRestoreFocus(_ text: String) {
        let targetApp = previousApp
        closePopover()
        if let targetApp, !targetApp.isTerminated {
            targetApp.activate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.state.onInsertText(text)
        }
    }

    private func installMonitors() {
        removeMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                self?.closePopover()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, self?.popover.isShown == true {
                self?.closePopover()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    // MARK: - Right click (context menu)

    private func showContextMenu(from button: NSStatusBarButton) {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        let l10n = state.l10n
        let menu = NSMenu()

        let toggleTitle = state.isRecording ? l10n.menuStopDictation : l10n.startDictation
        let toggle = NSMenuItem(title: toggleTitle, action: #selector(contextToggleDictation), keyEquivalent: "")
        toggle.target = self
        toggle.isEnabled = !state.isProcessing
        menu.addItem(toggle)

        let openWindow = NSMenuItem(title: l10n.menuOpenWindow, action: #selector(contextOpenWindow), keyEquivalent: "")
        openWindow.target = self
        menu.addItem(openWindow)

        let settings = NSMenuItem(title: l10n.settingsEllipsis, action: #selector(contextOpenSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: l10n.menuQuitApp, action: #selector(contextQuit), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func contextToggleDictation() { triggerDictationAndRestoreFocus() }
    @objc private func contextOpenWindow() { state.onOpenMainWindow(.dictation) }
    @objc private func contextOpenSettings() { state.onOpenMainWindow(.settings) }
    @objc private func contextQuit() { state.onQuit() }
}

// MARK: - SwiftUI popover content

struct MenuPopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: AppState

    let closePopover: () -> Void
    let startDictationFromMenu: () -> Void
    var insertAgain: (String) -> Void = { _ in }

    @State private var copiedId: UUID?
    @State private var showAllRecent = false
    @State private var headerHovered = false

    private var l10n: L10n { state.l10n }

    var body: some View {
        VStack(spacing: 0) {
            headerBand

            VStack(spacing: BrandSpace.m) {
                dictationActionRow

                if !state.allPermissionsGranted || !state.hotkeyConnected {
                    setupBanner
                }

                recentCard

                settingsCard
            }
            .padding(BrandSpace.l)

            RowDivider(inset: 0)

            footerBar
        }
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Header: status and the way into the main window

    private var headerBand: some View {
        VStack(spacing: 0) {
            Button {
                closePopover()
                state.onOpenMainWindow(.dictation)
            } label: {
                // The app name and icon are not repeated: the popover is opened from the app's menu bar icon.
                // What remains is the state (and the model); the chevron says the row leads to the main window.
                HStack(spacing: BrandSpace.m) {
                    StatusLine(state: state)

                    Spacer(minLength: BrandSpace.s)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondary.opacity(headerHovered ? 1 : 0.6))
                }
                .padding(.horizontal, BrandSpace.l)
                .frame(minHeight: 44)
                .background(headerHovered ? BrandPalette.hoverFill(for: colorScheme) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { headerHovered = $0 }
            .help(l10n.menuOpenWindow)

            AudioLevelHairlineView(meter: state.audioMeter, isActive: state.isRecording)
        }
    }

    // MARK: - The main dictation button (the only solid button)

    @ViewBuilder
    private var dictationActionRow: some View {
        if state.isRecording {
            HStack(spacing: BrandSpace.s) {
                Button(action: startDictationFromMenu) {
                    HStack(spacing: BrandSpace.s) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(l10n.stopAndInsert)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(BrandPrimaryButtonStyle(isDestructive: true, height: 36))

                Button {
                    closePopover()
                    state.onCancelDictation()
                } label: {
                    Text(l10n.cancelButton)
                }
                .buttonStyle(BrandSecondaryButtonStyle(height: 36))
                .help(l10n.cancelRecordingTooltip)
            }
        } else if state.isProcessing {
            HStack(spacing: BrandSpace.s) {
                ProgressView()
                    .controlSize(.small)
                ElapsedLabel(
                    title: l10n.transcribingEllipsis,
                    unit: l10n.secondsUnit,
                    startedAt: state.processingStartedAt
                )
                .font(.brandBodyMedium)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, BrandSpace.m)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .brandCard(radius: BrandRadius.control)
        } else {
            Button(action: startDictationFromMenu) {
                HStack(spacing: BrandSpace.s) {
                    BrandMarkView(opticalSize: .small, monochromeColor: .white)
                        .frame(width: 18, height: 14)
                    Text(l10n.startDictation)
                    Spacer(minLength: BrandSpace.s)
                    KeyCap(l10n.hotkeyName, onAccent: true)
                }
            }
            .buttonStyle(BrandPrimaryButtonStyle(height: 36))
        }
    }

    // MARK: - What is left to set up

    private var setupBanner: some View {
        HStack(spacing: BrandSpace.m) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(BrandPalette.warning(for: colorScheme))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(l10n.setupTitle)
                    .font(.brandLabel)
                if !state.missingPermissionNames.isEmpty {
                    Text(state.missingPermissionNames.joined(separator: ", "))
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                } else {
                    Text(l10n.waitingForAccess)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: BrandSpace.xs)

            Button(l10n.openButton) {
                closePopover()
                state.onOpenMainWindow(.dictation)
            }
            .buttonStyle(BrandSecondaryButtonStyle(compact: true))
        }
        .padding(.horizontal, BrandSpace.m)
        .padding(.vertical, BrandSpace.m)
        .brandCard()
    }

    // MARK: - Recent dictations (the last one and up to 7 earlier ones; the rest are in the window)

    private var recentCard: some View {
        let items = state.recentTranscriptions
        let extraLimit = 7
        let extra = showAllRecent ? Array(items.dropFirst().prefix(extraLimit)) : []

        return VStack(spacing: 0) {
            if let latest = items.first {
                VStack(alignment: .leading, spacing: BrandSpace.xs) {
                    HStack(spacing: 6) {
                        Text(l10n.recentSection)
                            .font(.brandLabel)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text("\(latest.language.uppercased()) · \(String(format: "%.1f", latest.duration))\(l10n.secondsUnit)")
                            .font(.brandMono)
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .help(l10n.recentSpeedHelp(took: latest.duration, speech: latest.audioSeconds))
                        Spacer()
                        insertButton(for: latest)
                        copyButton(for: latest)
                    }
                    .padding(.trailing, -BrandSpace.xs)

                    Text(latest.text)
                        .font(.brandBody)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, BrandSpace.m)
                .padding(.top, BrandSpace.s)
                .padding(.bottom, BrandSpace.m)
            } else {
                Text(l10n.recentEmpty)
                    .font(.brandSecondary)
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, BrandSpace.m)
                    .padding(.vertical, BrandSpace.m)
            }

            ForEach(extra) { item in
                RowDivider()
                HStack(spacing: BrandSpace.s) {
                    Text(item.text)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: BrandSpace.xs)
                    Text(formatHistoryTime(item.timestamp, lang: state.appLanguage))
                        .font(.brandMono)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(l10n.recentSpeedHelp(took: item.duration, speech: item.audioSeconds))
                    insertButton(for: item)
                    copyButton(for: item)
                }
                .padding(.leading, BrandSpace.m)
                .padding(.trailing, BrandSpace.xs)
                .frame(minHeight: 36)
            }

            if showAllRecent && items.count > extraLimit + 1 {
                RowDivider()
                Button {
                    closePopover()
                    state.onOpenMainWindow(.dictation)
                } label: {
                    HStack {
                        Text(l10n.allHistory(items.count))
                            .font(.brandLabel)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, BrandSpace.m)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverRow()
            }

            if items.count > 1 {
                RowDivider()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showAllRecent.toggle()
                    }
                } label: {
                    HStack {
                        Text(showAllRecent ? l10n.lessLabel : "\(l10n.moreLabel) (\(min(items.count - 1, extraLimit)))")
                            .font(.brandLabel)
                        Spacer()
                        Image(systemName: showAllRecent ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, BrandSpace.m)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverRow()
            }
        }
        .brandCard()
    }

    private func insertButton(for item: RecentTranscription) -> some View {
        InsertIconButton(help: l10n.insertAgainHelp) {
            insertAgain(item.text)
        }
    }

    private func copyButton(for item: RecentTranscription) -> some View {
        CopyIconButton(isCopied: copiedId == item.id, help: l10n.copyHelp) {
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
    }

    // MARK: - Quick settings: language, insertion, three switches

    private var settingsCard: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: BrandSpace.s) {
                HStack {
                    Text(l10n.speechLanguage)
                        .font(.brandSecondary)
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
            }
            .padding(.horizontal, BrandSpace.m)
            .padding(.vertical, BrandSpace.m)

            RowDivider()

            SettingRow(icon: "arrow.down.doc", title: l10n.insertionLabel, compact: true) {
                BrandSegmented(
                    options: [InsertMode.paste, InsertMode.type],
                    selection: $state.insertMode,
                    title: { $0.shortTitle(in: state.appLanguage) },
                    help: { $0.title(in: state.appLanguage) },
                    height: 26
                )
                .frame(width: 152)
            }

            RowDivider()
            toggleRow(icon: "text.quote", title: l10n.smartPunctuation, isOn: $state.smartPunctuation)
            RowDivider()
            toggleRow(icon: "space", title: l10n.trailingSpace, isOn: $state.appendSpace)
            RowDivider()
            toggleRow(icon: "speaker.wave.2", title: l10n.soundEffects, isOn: $state.playSounds)
        }
        .brandCard()
    }

    private func toggleRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        SettingRow(icon: icon, title: title, compact: true) {
            BrandSwitch(isOn: isOn, label: title)
        }
    }

    // MARK: - Bottom bar

    private var footerBar: some View {
        HStack {
            Button {
                closePopover()
                state.onOpenMainWindow(.settings)
            } label: {
                Label(l10n.settingsEllipsis, systemImage: "gearshape")
                    .font(.brandLabel)
            }
            .buttonStyle(BrandGhostButtonStyle(tint: Color.primary))

            Spacer()

            Button {
                closePopover()
                state.onQuit()
            } label: {
                Label(l10n.quitButton, systemImage: "power")
                    .font(.brandLabel)
            }
            .buttonStyle(BrandGhostButtonStyle())
            .help(l10n.quitTooltip)
        }
        .padding(.horizontal, BrandSpace.s)
        .padding(.vertical, BrandSpace.xs)
    }
}
