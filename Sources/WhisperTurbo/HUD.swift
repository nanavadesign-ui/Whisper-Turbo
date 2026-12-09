import AppKit
import SwiftUI

/// The bar at the bottom of the screen: the live mark (voice → cursor), a status or a speech draft, and a timer.
///
/// The window is transparent and wider than the bar itself, so the pill grows smoothly with the text
/// and the shadow is drawn by SwiftUI, not by the system (a system shadow would "jump" as the window resized).
@MainActor
final class HUD {
    enum State: Equatable {
        case recording(isToggleMode: Bool)
        case processing
        case inserted(String)
        case message(String)
        case warning(String)
    }

    private let panel: NSPanel
    private let model = HUDModel()
    private var hideWorkItem: DispatchWorkItem?
    private var orderOutWorkItem: DispatchWorkItem?

    init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: HUDView.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: HUDView(model: model))
        hosting.frame = NSRect(origin: .zero, size: HUDView.panelSize)
        panel.contentView = hosting
    }

    func show(_ state: State, autoHideAfter delay: TimeInterval? = nil) {
        hideWorkItem?.cancel()
        orderOutWorkItem?.cancel()
        model.l10n = L10n(lang: Settings.appLanguage)

        switch state {
        case .recording:
            if model.startedAt == nil {
                model.startedAt = Date()
                model.liveText = ""
            }
        default:
            model.startedAt = nil
            model.liveText = ""
        }
        if case .processing = state {
            if model.processingStartedAt == nil { model.processingStartedAt = Date() }
        } else {
            model.processingStartedAt = nil
        }
        model.state = state

        positionPanel()
        if !panel.isVisible {
            model.isVisible = false
            panel.orderFrontRegardless()
        }
        DispatchQueue.main.async { [model] in
            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                model.isVisible = true
            }
        }

        if let delay {
            hide(after: delay)
        }
    }

    /// The live speech draft: replaces "Listening…" while recording.
    /// Show the tail of the phrase: what is being said right now matters.
    func updateLiveText(_ text: String) {
        guard model.startedAt != nil, model.liveText != text else { return }
        model.liveText = text
    }

    func pushLevel(_ level: Float) {
        model.pushLevel(CGFloat(min(1, max(0, level))))
    }

    func hide(after delay: TimeInterval = 0) {
        hideWorkItem?.cancel()
        model.startedAt = nil
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            withAnimation(.easeIn(duration: 0.16)) {
                self.model.isVisible = false
            }
            let orderOut = DispatchWorkItem { [weak self] in
                self?.panel.orderOut(nil)
            }
            self.orderOutWorkItem = orderOut
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: orderOut)
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func positionPanel() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = HUDView.panelSize
        let origin = NSPoint(
            x: (visible.midX - size.width / 2).rounded(),
            y: (visible.minY + 84 - HUDView.shadowInset).rounded()
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

// MARK: - Bar model

@MainActor
final class HUDModel: ObservableObject {
    @Published var state: HUD.State = .message("")
    @Published var liveText: String = ""
    @Published var startedAt: Date?
    /// When recognition started: the bar uses it to show how long it has been going.
    @Published var processingStartedAt: Date?
    @Published var isVisible: Bool = false
    var l10n = L10n(lang: Settings.appLanguage)

    /// The microphone level is read frame by frame from a `TimelineView`, so it is not published:
    /// otherwise every audio buffer would redraw the whole bar.
    private var targetLevel: CGFloat = 0
    private var displayLevel: CGFloat = 0

    func pushLevel(_ level: CGFloat) {
        targetLevel = level
    }

    /// Smoothed level: fast up, smooth down, so the bars do not twitch.
    func smoothedLevel() -> CGFloat {
        let rate: CGFloat = targetLevel > displayLevel ? 0.5 : 0.14
        displayLevel += (targetLevel - displayLevel) * rate
        targetLevel *= 0.9
        return displayLevel
    }

    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    var labelText: String {
        switch state {
        case .recording:
            return liveText.isEmpty ? l10n.hudListening : liveText
        case .processing:
            return l10n.hudTranscribing
        case .inserted(let text), .message(let text), .warning(let text):
            return text
        }
    }
}

// MARK: - Bar view

struct HUDView: View {
    static let panelSize = NSSize(width: 560, height: 96)
    static let shadowInset: CGFloat = 24
    private static let maxLabelWidth: CGFloat = 340

    @ObservedObject var model: HUDModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            pill
                .padding(.bottom, Self.shadowInset)
        }
        .frame(width: Self.panelSize.width, height: Self.panelSize.height)
        .environment(\.colorScheme, .dark)
    }

    private var pill: some View {
        HStack(spacing: BrandSpace.m) {
            leading
            label

            if case .recording(let isToggleMode) = model.state {
                if let startedAt = model.startedAt {
                    timer(since: startedAt)
                }
                if isToggleMode {
                    hint
                }
            } else if case .processing = model.state, let startedAt = model.processingStartedAt {
                processingTimer(since: startedAt)
            }
        }
        .padding(.horizontal, BrandSpace.l)
        .frame(height: 40)
        .background(pillBackground)
        .scaleEffect(model.isVisible ? 1 : 0.94, anchor: .bottom)
        .opacity(model.isVisible ? 1 : 0)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: model.state)
        .animation(.easeOut(duration: 0.16), value: model.liveText)
    }

    private var pillBackground: some View {
        // A solid dark fill instead of blur: the text is readable on any wallpaper.
        Capsule()
            .fill(Color(red: 0.07, green: 0.07, blue: 0.08).opacity(0.90))
            .shadow(color: Color.black.opacity(0.32), radius: 12, x: 0, y: 6)
            .overlay(CapsuleRing(width: 1).fill(Color.white.opacity(0.14), style: FillStyle(eoFill: true)))
    }

    // MARK: Parts

    @ViewBuilder
    private var leading: some View {
        switch model.state {
        case .recording:
            HUDMark(model: model, mode: .recording)
        case .processing:
            HUDMark(model: model, mode: .processing)
        case .message:
            HUDMark(model: model, mode: .idle)
        case .inserted:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color(hex: 0x32D74B))
                .frame(width: 24, height: 20)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(hex: 0xFFB340))
                .frame(width: 24, height: 20)
        }
    }

    private var label: some View {
        let text = model.isRecording && !model.liveText.isEmpty ? Self.fitTail(model.liveText) : model.labelText
        let isPlaceholder = model.isRecording && model.liveText.isEmpty
        return Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.white.opacity(isPlaceholder ? 0.66 : 0.96))
            .lineLimit(1)
            .truncationMode(model.isRecording && !model.liveText.isEmpty ? .head : .tail)
            .frame(width: Self.labelWidth(for: text), alignment: .leading)
    }

    private func timer(since startedAt: Date) -> some View {
        TimelineView(.periodic(from: startedAt, by: 1)) { context in
            Text(formatElapsedTime(context.date.timeIntervalSince(startedAt)))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.62))
        }
    }

    /// "1.4 s": how long recognition has been running; digits are monospaced so the bar does not twitch.
    private func processingTimer(since startedAt: Date) -> some View {
        TimelineView(.periodic(from: startedAt, by: 0.1)) { context in
            Text("\(String(format: "%.1f", max(0, context.date.timeIntervalSince(startedAt)))) \(model.l10n.secondsUnit)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.62))
                .frame(minWidth: 36, alignment: .trailing)
        }
    }

    private var hint: some View {
        Text(model.l10n.hudToggleHint)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.white.opacity(0.72))
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(
                RoundedRectangle(cornerRadius: BrandRadius.inner, style: .continuous)
                    .fill(Color.white.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrandRadius.inner, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
            )
    }

    private static func measuredWidth(_ text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2
    }

    private static func labelWidth(for text: String) -> CGFloat {
        min(maxLabelWidth, measuredWidth(text))
    }

    /// The tail of a phrase at a word boundary: "…then we can walk through", not "…re, and then".
    private static func fitTail(_ text: String) -> String {
        guard measuredWidth(text) > maxLabelWidth else { return text }
        var words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        while words.count > 1 {
            words.removeFirst()
            let candidate = "…" + words.joined(separator: " ")
            if measuredWidth(candidate) <= maxLabelWidth { return candidate }
        }
        return text
    }
}

/// The mark on the left: bars follow the voice while recording and "breathe" while recognising.
struct HUDMark: View {
    enum Mode { case idle, recording, processing }

    let model: HUDModel
    let mode: Mode

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: mode == .idle)) { timeline in
            let level: CGFloat? = mode == .recording ? model.smoothedLevel() : nil
            BrandMarkView(
                opticalSize: .small,
                barScales: BrandMotion.scales(level: level, isProcessing: mode == .processing, at: timeline.date),
                caretOpacity: mode == .processing ? BrandMotion.processingCaretOpacity(at: timeline.date) : 1,
                forceDark: true
            )
        }
        .frame(width: 24, height: 20)
        .accessibilityHidden(true)
    }
}

/// A hairline capsule border drawn as a fill (even-odd) rather than a stroke:
/// a capsule stroke leaves straight "whiskers" at the extreme points.
private struct CapsuleRing: Shape {
    var width: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addPath(Capsule().path(in: rect))
        path.addPath(Capsule().path(in: rect.insetBy(dx: width, dy: width)))
        return path
    }
}
