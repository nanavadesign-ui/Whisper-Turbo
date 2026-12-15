import AppKit
import SwiftUI

// MARK: - Scales: spacing and radii are multiples of 4/8 px

enum BrandSpace {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
}

/// Nested radius = outer − padding: a segment (8) with a 2 inset gives a "pill" of 6.
enum BrandRadius {
    static let card: CGFloat = 10
    static let control: CGFloat = 8
    static let inner: CGFloat = 6
    static let key: CGFloat = 5
}

// MARK: - Typography: one typeface (SF), four sizes

extension Font {
    static let brandTitle = Font.system(size: 15, weight: .semibold)
    static let brandBody = Font.system(size: 13)
    static let brandBodyMedium = Font.system(size: 13, weight: .medium)
    static let brandSecondary = Font.system(size: 12)
    static let brandLabel = Font.system(size: 12, weight: .medium)
    static let brandMono = Font.system(size: 11, weight: .medium, design: .monospaced)
}

// MARK: - App status (one logic for the header, the popover and the scene)

enum StatusTone {
    case ready, loading, working, warning, error, recording, offline
}

extension AppState {
    var statusTone: StatusTone {
        if isRecording { return .recording }
        if isProcessing { return .working }
        if case .failed = modelStatus { return .error }
        if modelStatus == .offline { return .offline }
        if !allPermissionsGranted || !hotkeyConnected { return .warning }
        return modelStatus == .ready ? .ready : .loading
    }

    var statusText: String {
        if case .downloading(let done, let total) = modelStatus, statusTone == .loading {
            return l10n.statusDownloading(L10n.percent(done, total))
        }
        switch statusTone {
        case .recording: return l10n.statusRecording
        case .working: return l10n.statusTranscribing
        case .error: return l10n.statusError
        case .offline: return l10n.statusOffline
        case .warning: return l10n.statusPermissions
        case .loading: return l10n.statusLoading
        case .ready: return l10n.statusReady
        }
    }
}

struct StatusDot: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tone: StatusTone
    var size: CGFloat = 8

    @State private var pulsing = false

    private var color: Color {
        switch tone {
        case .ready: return BrandPalette.success(for: scheme)
        case .loading, .working: return BrandPalette.accent(for: scheme)
        case .warning, .offline: return BrandPalette.warning(for: scheme)
        case .error, .recording: return BrandPalette.destructive(for: scheme)
        }
    }

    private var pulses: Bool {
        tone == .recording || tone == .loading || tone == .working
    }

    var body: some View {
        ZStack {
            if pulses && !reduceMotion {
                Circle()
                    .fill(color.opacity(0.4))
                    .frame(width: size, height: size)
                    .scaleEffect(pulsing ? 2.4 : 1)
                    .opacity(pulsing ? 0 : 1)
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .onAppear(perform: restartPulse)
        .onChange(of: tone) { _, _ in restartPulse() }
        .accessibilityHidden(true)
    }

    private func restartPulse() {
        pulsing = false
        guard pulses, !reduceMotion else { return }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                pulsing = true
            }
        }
    }
}

/// "● Ready · Large v3 Turbo": while recording, a timer replaces the model.
struct StatusLine: View {
    @ObservedObject var state: AppState
    var showsModel: Bool = true

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(tone: state.statusTone)

            if state.isRecording, let startedAt = state.recordingStartedAt {
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    HStack(spacing: 6) {
                        Text(state.statusText)
                            .font(.brandSecondary)
                            .foregroundStyle(Color.secondary)
                        Text(formatElapsedTime(context.date.timeIntervalSince(startedAt)))
                            .font(.brandMono)
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                    }
                }
            } else {
                Text(state.statusText)
                    .font(.brandSecondary)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                if state.statusTone == .loading, let startedAt = state.modelLoadStartedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text(formatElapsedTime(context.date.timeIntervalSince(startedAt)))
                            .font(.brandMono)
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                    }
                }
                if showsModel && state.statusTone != .warning && state.statusTone != .error && state.statusTone != .offline {
                    Text("·")
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    Text(state.modelDisplayName)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A caption with a time counter: "Transcribing… 1.4 s". Shows that work is going on and for how long.
struct ElapsedLabel: View {
    let title: String
    let unit: String
    let startedAt: Date?

    var body: some View {
        TimelineView(.periodic(from: startedAt ?? .now, by: 0.1)) { context in
            HStack(spacing: 6) {
                Text(title)
                if let startedAt {
                    Text("\(String(format: "%.1f", max(0, context.date.timeIntervalSince(startedAt)))) \(unit)")
                        .monospacedDigit()
                        .opacity(0.72)
                }
            }
        }
    }
}

/// Model loading: how long it has taken and what to expect. You can speak right away, the text appears later.
struct ModelLoadingCaption: View {
    let startedAt: Date?
    let l10n: L10n

    var body: some View {
        TimelineView(.periodic(from: startedAt ?? .now, by: 1)) { context in
            let elapsed = startedAt.map { context.date.timeIntervalSince($0) } ?? 0
            VStack(spacing: 4) {
                HStack(spacing: BrandSpace.s) {
                    Text(l10n.stageLoadingTitle)
                        .font(.brandBodyMedium)
                    if startedAt != nil {
                        Text(formatElapsedTime(elapsed))
                            .font(.brandMono)
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                    }
                }
                Text(elapsed > 20 ? l10n.stageLoadingSlowHint : l10n.stageLoadingHint)
                    .font(.brandSecondary)
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A thin rounded progress bar in the brand colours.
struct BrandProgressBar: View {
    @Environment(\.colorScheme) private var scheme
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.14 : 0.10))
                Capsule()
                    .fill(BrandPalette.fill(for: scheme))
                    .frame(width: max(6, proxy.size.width * fraction))
            }
        }
        .accessibilityElement()
        .accessibilityValue("\(Int(fraction * 100))%")
    }
}

/// The one-time download of the model: a real progress bar instead of a stopwatch.
struct ModelDownloadCaption: View {
    let done: Int64
    let total: Int64
    let l10n: L10n

    private var fraction: Double { total > 0 ? min(1, max(0, Double(done) / Double(total))) : 0 }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: BrandSpace.s) {
                Text(l10n.stageDownloadingTitle)
                    .font(.brandBodyMedium)
                Text("\(L10n.percent(done, total))%")
                    .font(.brandMono)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondary)
            }
            BrandProgressBar(fraction: fraction)
                .frame(width: 220, height: 6)
            if total > 0 {
                Text(l10n.downloadAmount(done, total))
                    .font(.brandSecondary)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondary)
            }
            Text(l10n.stageDownloadingHint)
                .font(.brandSecondary)
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Card, dividers, rows

struct BrandCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat = BrandRadius.card

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(BrandPalette.cardFill(for: scheme)))
            .overlay(shape.strokeBorder(BrandPalette.hairline(for: scheme), lineWidth: 1))
            .clipShape(shape)
    }
}

extension View {
    /// A flat card: a neutral surface and a thin line, no shadows.
    func brandCard(radius: CGFloat = BrandRadius.card) -> some View {
        modifier(BrandCardModifier(radius: radius))
    }
}

/// A thin row divider with a left inset, like native settings groups.
struct RowDivider: View {
    @Environment(\.colorScheme) private var scheme
    var inset: CGFloat = BrandSpace.m

    var body: some View {
        Rectangle()
            .fill(BrandPalette.hairline(for: scheme))
            .frame(height: 1)
            .padding(.leading, inset)
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack(spacing: BrandSpace.s) {
            Text(title)
                .font(.brandLabel)
                .foregroundStyle(Color.secondary)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, BrandSpace.m)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Row highlight on hover: a card row is clickable across its full width.
struct HoverRow: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .background(hovered ? BrandPalette.hoverFill(for: scheme) : Color.clear)
            .onHover { hovered = $0 }
    }
}

extension View {
    func hoverRow() -> some View { modifier(HoverRow()) }
}

/// Settings row: [icon] title + caption · control on the right.
struct SettingRow<Trailing: View>: View {
    var icon: String? = nil
    let title: String
    var subtitle: String? = nil
    var compact: Bool = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 0) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 16, alignment: .center)
                    .padding(.trailing, BrandSpace.m)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(compact ? .brandSecondary : .brandBody)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: BrandSpace.m)

            trailing()
        }
        .padding(.horizontal, BrandSpace.m)
        .padding(.vertical, compact ? BrandSpace.s : BrandSpace.m)
        .frame(minHeight: compact ? 36 : 40)
    }
}

// MARK: - Key

/// A key cap with a bottom edge: "Right ⌘", "Esc".
struct KeyCap: View {
    @Environment(\.colorScheme) private var scheme

    let text: String
    var onAccent: Bool = false

    init(_ text: String, onAccent: Bool = false) {
        self.text = text
        self.onAccent = onAccent
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BrandRadius.key, style: .continuous)
        Text(text)
            .font(.brandMono)
            .foregroundStyle(onAccent ? Color.white.opacity(0.92) : Color.primary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(
                ZStack {
                    shape
                        .fill(onAccent ? Color.black.opacity(0.18) : BrandPalette.keyEdge(for: scheme))
                        .offset(y: 1)
                    shape
                        .fill(onAccent ? Color.white.opacity(0.18) : BrandPalette.keyFill(for: scheme))
                }
            )
            .overlay(
                shape.strokeBorder(
                    onAccent ? Color.white.opacity(0.12) : BrandPalette.hairline(for: scheme),
                    lineWidth: 0.5
                )
            )
            .padding(.bottom, 1)
    }
}

// MARK: - Segmented choice: a "pill" slides between options

struct BrandSegmented<Value: Hashable>: View {
    @Environment(\.colorScheme) private var scheme
    @Namespace private var namespace
    @State private var hovered: Value?

    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var help: ((Value) -> String)? = nil
    var height: CGFloat = 28

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        selection = option
                    }
                } label: {
                    Text(title(option))
                        .font(.brandLabel)
                        .foregroundStyle(selected || hovered == option ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: height - 4)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: BrandRadius.inner, style: .continuous)
                                    .fill(BrandPalette.raisedFill(for: scheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: BrandRadius.inner, style: .continuous)
                                            .strokeBorder(BrandPalette.raisedBorder(for: scheme), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.25 : 0.10), radius: 1.5, y: 0.5)
                                    .matchedGeometryEffect(id: "pill", in: namespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    hovered = inside ? option : (hovered == option ? nil : hovered)
                }
                .help(help?(option) ?? "")
                .accessibilityLabel(help?(option) ?? title(option))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: BrandRadius.control, style: .continuous)
                .fill(BrandPalette.trackFill(for: scheme))
        )
    }
}

/// The same "track" as the segmented switch, but several options can be chosen.
/// The last selected one cannot be cleared: an empty set means nothing.
struct BrandMultiSegmented<Value: Hashable>: View {
    @Environment(\.colorScheme) private var scheme
    @State private var hovered: Value?

    let options: [Value]
    @Binding var selection: Set<Value>
    let title: (Value) -> String
    var help: ((Value) -> String)? = nil
    var height: CGFloat = 28

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = selection.contains(option)
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        if selected {
                            if selection.count > 1 { selection.remove(option) }
                        } else {
                            selection.insert(option)
                        }
                    }
                } label: {
                    Text(title(option))
                        .font(.brandLabel)
                        .foregroundStyle(selected || hovered == option ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: height - 4)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: BrandRadius.inner, style: .continuous)
                                    .fill(BrandPalette.raisedFill(for: scheme))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: BrandRadius.inner, style: .continuous)
                                            .strokeBorder(BrandPalette.raisedBorder(for: scheme), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.25 : 0.10), radius: 1.5, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    hovered = inside ? option : (hovered == option ? nil : hovered)
                }
                .help(help?(option) ?? "")
                .accessibilityLabel(help?(option) ?? title(option))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: BrandRadius.control, style: .continuous)
                .fill(BrandPalette.trackFill(for: scheme))
        )
    }
}

// MARK: - Switch

struct BrandSwitch: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    @Binding var isOn: Bool
    let label: String

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? BrandPalette.fill(for: scheme) : BrandPalette.switchOff(for: scheme))
                Circle()
                    .fill(Color.white)
                    .frame(width: 20, height: 20)
                    .shadow(color: Color.black.opacity(0.28), radius: 1.5, y: 0.5)
                    .padding(2)
            }
            .frame(width: 40, height: 24)
            .frame(width: 44, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation {
            Toggle(label, isOn: $isOn)
        }
    }
}

// MARK: - Buttons

struct BrandPrimaryButtonStyle: ButtonStyle {
    var isDestructive: Bool = false
    var height: CGFloat = 36
    var cornerRadius: CGFloat = BrandRadius.control

    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(
            configuration: configuration,
            isDestructive: isDestructive,
            height: height,
            cornerRadius: cornerRadius
        )
    }

    private struct PrimaryButtonBody: View {
        @Environment(\.colorScheme) private var scheme
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        let configuration: Configuration
        let isDestructive: Bool
        let height: CGFloat
        let cornerRadius: CGFloat

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let base = isDestructive ? BrandPalette.destructiveFill(for: scheme) : BrandPalette.fill(for: scheme)

            configuration.label
                .font(.brandBodyMedium)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .padding(.horizontal, BrandSpace.m)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(
                    shape
                        .fill(base)
                        .overlay(shape.fill(Color.white.opacity(isHovered && !configuration.isPressed ? 0.10 : 0)))
                        .overlay(shape.fill(Color.black.opacity(configuration.isPressed ? 0.16 : 0)))
                )
                .contentShape(shape)
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
                .opacity(isEnabled ? 1 : 0.55)
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

struct BrandSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    var height: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        SecondaryButtonBody(configuration: configuration, compact: compact, customHeight: height)
    }

    private struct SecondaryButtonBody: View {
        @Environment(\.colorScheme) private var scheme
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        let configuration: Configuration
        let compact: Bool
        let customHeight: CGFloat?

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: BrandRadius.control, style: .continuous)
            let resolvedHeight = customHeight ?? (compact ? 28 : 32)

            configuration.label
                .font(.brandLabel)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, compact ? BrandSpace.m : BrandSpace.l)
                .frame(height: resolvedHeight)
                .background(shape.fill(isHovered ? BrandPalette.hoverFill(for: scheme) : BrandPalette.raisedFill(for: scheme, subtle: true)))
                .overlay(shape.strokeBorder(isHovered ? BrandPalette.hairlineStrong(for: scheme) : BrandPalette.hairline(for: scheme), lineWidth: 1))
                .contentShape(shape)
                .opacity(configuration.isPressed ? 0.72 : (isEnabled ? 1 : 0.5))
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .onHover { isHovered = $0 }
        }
    }
}

struct BrandGhostButtonStyle: ButtonStyle {
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        GhostButtonBody(configuration: configuration, tint: tint)
    }

    private struct GhostButtonBody: View {
        @Environment(\.colorScheme) private var scheme
        @State private var isHovered = false

        let configuration: Configuration
        let tint: Color?

        var body: some View {
            configuration.label
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(isHovered ? (tint ?? Color.primary) : (tint ?? Color.secondary))
                .padding(.horizontal, BrandSpace.s)
                .frame(minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: BrandRadius.inner, style: .continuous)
                        .fill(isHovered ? BrandPalette.hoverFill(for: scheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: BrandRadius.inner, style: .continuous))
                .opacity(configuration.isPressed ? 0.65 : 1)
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .onHover { isHovered = $0 }
        }
    }
}

/// A "copy" icon → checkmark. Hit area 28×28.
struct CopyIconButton: View {
    let isCopied: Bool
    let help: String
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(BrandGhostButtonStyle(tint: isCopied ? BrandPalette.success(for: scheme) : nil))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// An "insert again" icon next to "copy". Hit area 28 pt tall.
struct InsertIconButton: View {
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "text.insert")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(BrandGhostButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Step scale and permission rows

/// "● ● ○ ○  2 of 4": setup steps without percentages: progress does not visually start from zero.
struct StepProgress: View {
    @Environment(\.colorScheme) private var scheme
    let done: Int
    let total: Int
    let caption: String

    var body: some View {
        HStack(spacing: BrandSpace.s) {
            HStack(spacing: 3) {
                ForEach(0..<total, id: \.self) { index in
                    Capsule()
                        .fill(index < done ? BrandPalette.fill(for: scheme) : BrandPalette.trackFill(for: scheme))
                        .frame(width: 16, height: 4)
                }
            }
            Text(caption)
                .font(.brandMono)
                .monospacedDigit()
                .foregroundStyle(Color.secondary)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
    }
}

struct PermissionRow: View {
    @Environment(\.colorScheme) private var scheme

    let title: String
    var detail: String? = nil
    let granted: Bool
    var grantedDetail: String? = nil
    var actionTitle: String? = nil
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: BrandSpace.m) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(granted ? BrandPalette.success(for: scheme) : BrandPalette.warning(for: scheme))
                .frame(width: 16, alignment: .center)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.brandBody)
                    .lineLimit(1)
                if !granted, let detail {
                    Text(detail)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: BrandSpace.s)

            if granted {
                if let grantedDetail {
                    Text(grantedDetail)
                        .font(.brandSecondary)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            } else if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(BrandSecondaryButtonStyle(compact: true))
            }
        }
        .padding(.horizontal, BrandSpace.m)
        .padding(.vertical, BrandSpace.s)
        .frame(minHeight: 40)
        .contentShape(Rectangle())
        .onTapGesture {
            if !granted { action() }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Live caption and audio line

/// A blinking text caret: the signature "voice → cursor" metaphor.
struct BlinkingCaret: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = true

    var body: some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(BrandPalette.caretTextColor(for: scheme))
            .frame(width: 2, height: 18)
            .opacity(visible ? 1 : 0.15)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    visible = false
                }
            }
            .accessibilityHidden(true)
    }
}

/// The live draft field: words appear as you speak, a caret blinks at the end.
struct LiveCaption: View {
    @Environment(\.colorScheme) private var scheme

    let text: String
    let placeholder: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BrandRadius.card, style: .continuous)
        HStack(alignment: .center, spacing: 4) {
            Text(text.isEmpty ? placeholder : text)
                .font(.system(size: 15))
                .foregroundStyle(text.isEmpty ? Color.secondary : Color.primary)
                .lineLimit(3)
                .multilineTextAlignment(.center)
            BlinkingCaret()
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .padding(.horizontal, BrandSpace.l)
        .padding(.vertical, BrandSpace.m)
        .background(shape.fill(BrandPalette.trackFill(for: scheme)))
        .overlay(shape.strokeBorder(BrandPalette.hairline(for: scheme), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.isEmpty ? placeholder : text)
    }
}

/// A thin line under the tabs: a divider at rest, the microphone level while recording.
struct AudioLevelHairlineView: View {
    @Environment(\.colorScheme) private var scheme
    let meter: AudioMeter
    let isActive: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(BrandPalette.hairline(for: scheme))
                .frame(height: 1)
                .frame(maxHeight: .infinity, alignment: .bottom)

            if isActive {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { _ in
                    let fraction = min(1, max(0.04, meter.sample()))
                    GeometryReader { geo in
                        Rectangle()
                            .fill(BrandPalette.fill(for: scheme))
                            .frame(width: geo.size.width * fraction, height: 2)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
        }
        .frame(height: 2)
    }
}
