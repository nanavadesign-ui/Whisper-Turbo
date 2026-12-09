import AppKit
import SwiftUI

// MARK: - Whisper Turbo brand colours

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

/// Brand palette: one solid accent for UI controls + the signature colours of the "voice → cursor" mark.
enum BrandPalette {
    // Colours of the signature icon and the live waveform (used only inside the mark and the HUD wave)
    static let darkBgTop = Color(hex: 0x2A1A5C)
    static let darkBgBottom = Color(hex: 0x0B0620)
    static let darkWaveStart = Color(hex: 0x8F6BFF)
    static let darkWaveEnd = Color(hex: 0xFF4F96)
    static let darkCaret = Color(hex: 0xFFC93C)

    static let lightWaveStart = Color(hex: 0x6C3BFF)
    static let lightWaveEnd = Color(hex: 0xFF3D8B)
    static let lightCaret = Color(hex: 0xFFB800)
    static let lightCaretText = Color(hex: 0xB87D00)

    static let nsDarkBgTop = NSColor(hex: 0x2A1A5C)
    static let nsDarkBgBottom = NSColor(hex: 0x0B0620)
    static let nsDarkWaveStart = NSColor(hex: 0x8F6BFF)
    static let nsDarkWaveEnd = NSColor(hex: 0xFF4F96)
    static let nsDarkCaret = NSColor(hex: 0xFFC93C)

    static let nsLightWaveStart = NSColor(hex: 0x6C3BFF)
    static let nsLightWaveEnd = NSColor(hex: 0xFF3D8B)
    static let nsLightCaret = NSColor(hex: 0xFFB800)

    static var nightGradient: LinearGradient {
        LinearGradient(colors: [darkBgTop, darkBgBottom], startPoint: .top, endPoint: .bottom)
    }

    // MARK: UI tokens
    // One accent, neutral surfaces, thin lines. Contrast checked against WCAG:
    // white on `fill` ≥ 4.5:1 in both themes, `accent` as text ≥ 4.5:1 on window surfaces.

    /// Accent for text, underlines and highlights.
    static func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xA48BFF) : Color(hex: 0x5B2BE8)
    }

    /// Fill of the primary button and of an enabled switch (white text on top).
    static func fill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x7650F5) : Color(hex: 0x6C3BFF)
    }

    static func destructive(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xFF453A) : Color(hex: 0xE5484D)
    }

    /// Fill of the red "Stop" button (white text on top ≥ 4.5:1).
    static func destructiveFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xD2352C) : Color(hex: 0xD13438)
    }

    static func success(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x32D74B) : Color(hex: 0x1E9E3B)
    }

    static func warning(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xFFB340) : Color(hex: 0xB85500)
    }

    static func caretTextColor(for scheme: ColorScheme) -> Color {
        scheme == .dark ? darkCaret : lightCaretText
    }

    /// Card: in the dark theme a lightened surface, in the light theme a white panel on a grey background.
    static func cardFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.72)
    }

    static func surface(for scheme: ColorScheme) -> Color { cardFill(for: scheme) }

    static func hairline(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.09)
    }

    static func hairlineStrong(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.18)
    }

    /// Recessed track: segments, the live text field, empty steps.
    static func trackFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06)
    }

    /// Raised surface: the selected segment (`subtle: false`) and secondary buttons (`subtle: true`).
    static func raisedFill(for scheme: ColorScheme, subtle: Bool = false) -> Color {
        switch (scheme == .dark, subtle) {
        case (true, false): return Color.white.opacity(0.16)
        case (true, true): return Color.white.opacity(0.05)
        case (false, false): return Color.white
        case (false, true): return Color.white.opacity(0.6)
        }
    }

    static func raisedBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }

    static func hoverFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)
    }

    static func keyFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.92)
    }

    static func keyEdge(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.40) : Color.black.opacity(0.16)
    }

    static func switchOff(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.20)
    }
}

// MARK: - Vector geometry of the mark (10.2° turbo slant)

enum BrandGeometry {
    enum OpticalSize {
        case regular
        case small

        fileprivate var spec: (barW: CGFloat, gap: CGFloat, heights: (CGFloat, CGFloat, CGFloat), caretH: CGFloat, caretW: CGFloat, serif: CGFloat, caretGap: CGFloat) {
            switch self {
            case .regular:
                return (94, 46, (262, 530, 356), 604, 48, 54, 64)
            case .small:
                return (132, 60, (330, 620, 430), 660, 84, 60, 70)
            }
        }
    }

    static let leanK: CGFloat = 0.18
    private static let centerY: CGFloat = 512
    private static let deviceRGB = CGColorSpaceCreateDeviceRGB()

    struct MarkPaths {
        let bars: [CGPath]
        let caret: CGPath
        let contentBounds: CGRect
    }

    private struct BaseGeometry {
        let barW: CGFloat
        let barXs: [CGFloat]
        let baseHeights: [CGFloat]
        let finalTransform: CGAffineTransform
        let caret: CGPath
        let contentBounds: CGRect
        let defaultPaths: MarkPaths

        static func build(for opticalSize: OpticalSize) -> BaseGeometry {
            let spec = opticalSize.spec
            let x0: CGFloat = 0
            let x1 = spec.barW + spec.gap
            let x2 = 2 * (spec.barW + spec.gap)
            let barXs = [x0, x1, x2]
            let caretCenterX = x2 + spec.barW / 2 + spec.caretGap + spec.serif

            let shear = CGAffineTransform(a: 1, b: 0, c: -leanK, d: 1, tx: leanK * centerY, ty: 0)
            let baseHeights = [spec.heights.0, spec.heights.1, spec.heights.2]
            let baseBars = zip(barXs, baseHeights).map { BrandGeometry.makeBarPath(cx: $0, height: $1, width: spec.barW) }
            let caretParts = BrandGeometry.makeCaretParts(cx: caretCenterX, spec: spec)

            var shearedBaseBounds = CGRect.null
            for path in baseBars + caretParts {
                if let transformed = path.copy(using: [shear]) {
                    shearedBaseBounds = shearedBaseBounds.union(transformed.boundingBoxOfPath)
                }
            }
            let dx = centerY - shearedBaseBounds.midX
            var finalTransform = shear.translatedBy(x: dx, y: 0)

            let defaultBars: [CGPath] = baseBars.compactMap { $0.copy(using: &finalTransform) }
            let caretMutable = CGMutablePath()
            for part in caretParts {
                if let transformed = part.copy(using: &finalTransform) {
                    caretMutable.addPath(transformed)
                }
            }
            let contentBounds = shearedBaseBounds.offsetBy(dx: dx, dy: 0)
            let defaultPaths = MarkPaths(bars: defaultBars, caret: caretMutable, contentBounds: contentBounds)

            return BaseGeometry(
                barW: spec.barW,
                barXs: barXs,
                baseHeights: baseHeights,
                finalTransform: finalTransform,
                caret: caretMutable,
                contentBounds: contentBounds,
                defaultPaths: defaultPaths
            )
        }
    }

    private static let regularBase = BaseGeometry.build(for: .regular)
    private static let smallBase = BaseGeometry.build(for: .small)

    private static func makeBarPath(cx: CGFloat, height: CGFloat, width: CGFloat) -> CGPath {
        let clampedH = max(width, height)
        let rect = CGRect(x: cx - width / 2, y: centerY - clampedH / 2, width: width, height: clampedH)
        return CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil)
    }

    private static func makeCaretParts(
        cx: CGFloat,
        spec: (barW: CGFloat, gap: CGFloat, heights: (CGFloat, CGFloat, CGFloat), caretH: CGFloat, caretW: CGFloat, serif: CGFloat, caretGap: CGFloat)
    ) -> [CGPath] {
        let stem = makeBarPath(cx: cx, height: spec.caretH, width: spec.caretW)
        let serifW = spec.serif * 2 + spec.caretW
        let topSerifRect = CGRect(
            x: cx - serifW / 2,
            y: centerY - spec.caretH / 2,
            width: serifW,
            height: spec.caretW
        )
        let bottomSerifRect = CGRect(
            x: cx - serifW / 2,
            y: centerY + spec.caretH / 2 - spec.caretW,
            width: serifW,
            height: spec.caretW
        )
        let radius = spec.caretW / 2
        let topSerif = CGPath(roundedRect: topSerifRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let bottomSerif = CGPath(roundedRect: bottomSerifRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        return [stem, topSerif, bottomSerif]
    }

    /// Builds vector paths in 1024×1024 top-down coordinates.
    /// The base geometry, centring and caret are cached once per optical size; at scale (1, 1, 1)
    /// ready-made paths are returned without allocations.
    static func markPaths(
        opticalSize: OpticalSize,
        barScales: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
    ) -> MarkPaths {
        let base = opticalSize == .regular ? regularBase : smallBase
        if barScales == (1, 1, 1) {
            return base.defaultPaths
        }
        var transform = base.finalTransform
        let scales = [barScales.0, barScales.1, barScales.2]
        let bars: [CGPath] = zip(zip(base.barXs, base.baseHeights), scales).compactMap { pair, scale in
            let path = makeBarPath(cx: pair.0, height: pair.1 * scale, width: base.barW)
            return path.copy(using: &transform)
        }
        return MarkPaths(bars: bars, caret: base.caret, contentBounds: base.contentBounds)
    }

    static func drawMark(
        in ctx: CGContext,
        rect: CGRect,
        opticalSize: OpticalSize,
        barScales: (CGFloat, CGFloat, CGFloat) = (1, 1, 1),
        caretOpacity: CGFloat = 1,
        waveColors: (NSColor, NSColor),
        caretColor: NSColor,
        monochromeColor: NSColor? = nil
    ) {
        let paths = markPaths(opticalSize: opticalSize, barScales: barScales)
        let bounds = paths.contentBounds
        guard bounds.width > 0, bounds.height > 0, rect.width > 0, rect.height > 0 else { return }

        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        let offsetX = rect.midX - bounds.midX * scale
        let offsetY = rect.midY - bounds.midY * scale

        ctx.saveGState()
        ctx.translateBy(x: offsetX, y: offsetY)
        ctx.scaleBy(x: scale, y: scale)

        if let mono = monochromeColor {
            ctx.setFillColor(mono.cgColor)
            for bar in paths.bars {
                ctx.addPath(bar)
                ctx.fillPath()
            }
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setAlpha(caretOpacity)
            ctx.setFillColor(mono.cgColor)
            ctx.addPath(paths.caret)
            ctx.fillPath()
            ctx.endTransparencyLayer()
        } else {
            var barsRect = CGRect.null
            for bar in paths.bars {
                barsRect = barsRect.union(bar.boundingBoxOfPath)
            }
            ctx.saveGState()
            for bar in paths.bars {
                ctx.addPath(bar)
            }
            ctx.clip()

            let cgColors = [waveColors.0.cgColor, waveColors.1.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: deviceRGB, colors: cgColors, locations: [0, 1]) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: barsRect.minX, y: centerY),
                    end: CGPoint(x: barsRect.maxX, y: centerY),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
            ctx.restoreGState()

            if caretOpacity > 0.001 {
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                ctx.setAlpha(caretOpacity)
                ctx.setFillColor(caretColor.cgColor)
                ctx.addPath(paths.caret)
                ctx.fillPath()
                ctx.endTransparencyLayer()
            }
        }

        ctx.restoreGState()
    }
}

/// Microphone level meter outside `@Published`: read frame by frame from a `TimelineView`,
/// so 40–50 Hz audio buffers do not rebuild the whole window and popover tree.
@MainActor
final class AudioMeter {
    private var targetLevel: CGFloat = 0
    private var displayLevel: CGFloat = 0
    private var staticLevel: CGFloat?

    var currentLevel: CGFloat { staticLevel ?? displayLevel }

    func push(_ level: CGFloat) {
        staticLevel = nil
        targetLevel = min(1, max(0, level))
    }

    func setStatic(_ level: CGFloat) {
        let clamped = min(1, max(0, level))
        staticLevel = clamped
        targetLevel = clamped
        displayLevel = clamped
    }

    func reset() {
        staticLevel = nil
        targetLevel = 0
        displayLevel = 0
    }

    /// Fast rise, smooth decay, as in HUDModel.
    func sample() -> CGFloat {
        if let staticLevel { return staticLevel }
        let rate: CGFloat = targetLevel > displayLevel ? 0.5 : 0.14
        displayLevel += (targetLevel - displayLevel) * rate
        targetLevel *= 0.9
        if displayLevel < 0.001, targetLevel < 0.001 {
            displayLevel = 0
            targetLevel = 0
        }
        return displayLevel
    }
}

/// Loader of the signature artwork from `Resources/Art/` with caching and a fallback for `swift run` / `--render-ui`.
@MainActor
enum BrandAssets {
    private static var cache: [String: NSImage] = [:]
    private static var missing: Set<String> = []

    static func image(named name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        if missing.contains(name) { return nil }

        if let url = locatePNG(named: name), let image = NSImage(contentsOf: url) {
            cache[name] = image
            return image
        }
        missing.insert(name)
        return nil
    }

    private static func locatePNG(named name: String) -> URL? {
        if let bundled = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Art") {
            return bundled
        }
        if let bundledRoot = Bundle.main.url(forResource: name, withExtension: "png") {
            return bundledRoot
        }
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = packageRoot.appendingPathComponent("Resources/Art/\(name).png")
        if FileManager.default.fileExists(atPath: sourceURL.path) {
            return sourceURL
        }
        let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Art/\(name).png")
        if FileManager.default.fileExists(atPath: cwdURL.path) {
            return cwdURL
        }
        return nil
    }
}

// MARK: - AppKit rendering for the menu bar and the app icon

enum BrandRenderer {
    enum StatusVisual {
        case idle
        case recording(level: CGFloat, tick: CGFloat)
        case processing(tick: CGFloat)
    }

    private static let cachedIdleMenuBarImage: NSImage = renderMenuBarImage(visual: .idle)

    static func menuBarImage(visual: StatusVisual) -> NSImage {
        if case .idle = visual {
            return cachedIdleMenuBarImage
        }
        return renderMenuBarImage(visual: visual)
    }

    private static func renderMenuBarImage(visual: StatusVisual) -> NSImage {
        let size = NSSize(width: 22, height: 18)
        let image = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let insetRect = rect.insetBy(dx: 2, dy: 2)

            switch visual {
            case .idle:
                BrandGeometry.drawMark(
                    in: ctx,
                    rect: insetRect,
                    opticalSize: .small,
                    barScales: (1, 1, 1),
                    caretOpacity: 1,
                    waveColors: (.black, .black),
                    caretColor: .black,
                    monochromeColor: .black
                )
            case .recording(let level, let tick):
                let energy = min(1, max(0, level))
                let s0 = 0.72 + energy * 0.40 + 0.14 * sin(tick * 2.2)
                let s1 = 0.68 + energy * 0.44 + 0.14 * sin(tick * 2.2 + 1.4)
                let s2 = 0.72 + energy * 0.40 + 0.14 * sin(tick * 2.2 + 2.8)
                BrandGeometry.drawMark(
                    in: ctx,
                    rect: insetRect,
                    opticalSize: .small,
                    barScales: (
                        min(1.18, max(0.62, s0)),
                        min(1.18, max(0.62, s1)),
                        min(1.18, max(0.62, s2))
                    ),
                    caretOpacity: 1,
                    waveColors: (BrandPalette.nsDarkWaveStart, BrandPalette.nsDarkWaveEnd),
                    caretColor: BrandPalette.nsDarkCaret
                )
            case .processing(let tick):
                let pulse = 0.88 + 0.10 * sin(tick * 2.4)
                let caretAlpha = 0.45 + 0.55 * (0.5 + 0.5 * sin(tick * 3.2))
                BrandGeometry.drawMark(
                    in: ctx,
                    rect: insetRect,
                    opticalSize: .small,
                    barScales: (pulse, 1.0, pulse),
                    caretOpacity: caretAlpha,
                    waveColors: (BrandPalette.nsDarkWaveStart, BrandPalette.nsDarkWaveEnd),
                    caretColor: BrandPalette.nsDarkCaret
                )
            }
            return true
        }
        if case .idle = visual {
            image.isTemplate = true
        } else {
            image.isTemplate = false
        }
        image.accessibilityDescription = "Whisper Turbo"
        return image
    }

    @MainActor
    static func appIconImage(size: CGFloat = 512) -> NSImage {
        if let shaped = BrandAssets.image(named: "app-icon-shaped") {
            return shaped
        }
        return NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let box = rect.insetBy(dx: size * 0.097, dy: size * 0.097)
            let radius = box.width * 0.225
            let squircle = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)

            ctx.saveGState()
            ctx.addPath(squircle)
            ctx.clip()

            let space = CGColorSpaceCreateDeviceRGB()
            if let bgGrad = CGGradient(
                colorsSpace: space,
                colors: [BrandPalette.nsDarkBgTop.cgColor, BrandPalette.nsDarkBgBottom.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawLinearGradient(
                    bgGrad,
                    start: CGPoint(x: box.midX, y: box.minY),
                    end: CGPoint(x: box.midX, y: box.maxY),
                    options: []
                )
            }
            if let sheen = CGGradient(
                colorsSpace: space,
                colors: [NSColor.white.withAlphaComponent(0.10).cgColor, NSColor.clear.cgColor] as CFArray,
                locations: [0, 0.5]
            ) {
                ctx.drawLinearGradient(
                    sheen,
                    start: CGPoint(x: box.midX, y: box.minY),
                    end: CGPoint(x: box.midX, y: box.maxY),
                    options: []
                )
            }

            let markRect = box.insetBy(dx: box.width * 0.165, dy: box.height * 0.195)
            BrandGeometry.drawMark(
                in: ctx,
                rect: markRect,
                opticalSize: .regular,
                barScales: (1, 1, 1),
                caretOpacity: 1,
                waveColors: (BrandPalette.nsDarkWaveStart, BrandPalette.nsDarkWaveEnd),
                caretColor: BrandPalette.nsDarkCaret
            )
            ctx.restoreGState()

            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
            ctx.setLineWidth(max(1, size * 0.002))
            ctx.addPath(squircle)
            ctx.strokePath()
            return true
        }
    }
}

// MARK: - SwiftUI brand components

struct BrandMarkView: View {
    @Environment(\.colorScheme) private var colorScheme

    var opticalSize: BrandGeometry.OpticalSize = .regular
    var barScales: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
    var caretOpacity: CGFloat = 1
    var forceDark: Bool = false
    var monochromeColor: NSColor? = nil

    var body: some View {
        let useDark = forceDark || colorScheme == .dark
        let waveColors = useDark
            ? (BrandPalette.nsDarkWaveStart, BrandPalette.nsDarkWaveEnd)
            : (BrandPalette.nsLightWaveStart, BrandPalette.nsLightWaveEnd)
        let caret = useDark ? BrandPalette.nsDarkCaret : BrandPalette.nsLightCaret

        Canvas { context, size in
            context.withCGContext { ctx in
                BrandGeometry.drawMark(
                    in: ctx,
                    rect: CGRect(origin: .zero, size: size),
                    opticalSize: opticalSize,
                    barScales: barScales,
                    caretOpacity: caretOpacity,
                    waveColors: waveColors,
                    caretColor: caret,
                    monochromeColor: monochromeColor
                )
            }
        }
    }
}

/// Shared "physics" of the live mark: the bars breathe with the microphone level, the caret blinks while processing.
enum BrandMotion {
    static func scales(level: CGFloat?, isProcessing: Bool, at date: Date) -> (CGFloat, CGFloat, CGFloat) {
        let t = date.timeIntervalSinceReferenceDate
        if let level {
            let energy = min(1, max(0, level))
            return (
                min(1.16, max(0.68, 0.78 + energy * 0.32 + 0.10 * sin(t * 7.5))),
                min(1.16, max(0.68, 0.74 + energy * 0.36 + 0.10 * sin(t * 7.5 + 1.5))),
                min(1.16, max(0.68, 0.78 + energy * 0.32 + 0.10 * sin(t * 7.5 + 3.0)))
            )
        }
        if isProcessing {
            let breath = 0.90 + 0.08 * sin(t * 4.2)
            return (breath, 1.0, breath)
        }
        return (1, 1, 1)
    }

    static func processingCaretOpacity(at date: Date) -> CGFloat {
        0.45 + 0.55 * (0.5 + 0.5 * sin(date.timeIntervalSinceReferenceDate * 5.2))
    }

    /// An idle caret blinks like a real text caret: 0.55 s light, 0.55 s half-shade.
    static func idleCaretOpacity(at date: Date) -> CGFloat {
        Int(date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0 ? 1 : 0.2
    }
}

/// App icon (a glass render at rest or the live vector mark while active).
struct BrandAppIconView: View {
    var size: CGFloat = 36
    var audioLevel: CGFloat? = nil
    var isProcessing: Bool = false

    private var isAnimating: Bool { audioLevel != nil || isProcessing }

    var body: some View {
        let radius = size * 0.225

        Group {
            if !isAnimating, let glass = BrandAssets.image(named: "app-icon-glass") {
                Image(nsImage: glass)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    )
                    .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isAnimating)) { timeline in
                    let scales = BrandMotion.scales(level: audioLevel, isProcessing: isProcessing, at: timeline.date)
                    let caretAlpha = isProcessing ? BrandMotion.processingCaretOpacity(at: timeline.date) : 1

                    ZStack {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(BrandPalette.nightGradient)

                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.10), Color.clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )

                        BrandMarkView(
                            opticalSize: size <= 28 ? .small : .regular,
                            barScales: scales,
                            caretOpacity: caretAlpha,
                            forceDark: true
                        )
                        .padding(EdgeInsets(
                            top: size * 0.20,
                            leading: size * 0.16,
                            bottom: size * 0.20,
                            trailing: size * 0.16
                        ))

                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    }
                    .frame(width: size, height: size)
                    .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The mark without a "square": on the window scene it is the indicator itself: bars follow the voice,
/// the caret blinks at rest, and the mark "breathes" while recognising.
struct BrandLiveMarkView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var meter: AudioMeter? = nil
    var isRecording: Bool = false
    var audioLevel: CGFloat? = nil
    var isProcessing: Bool = false

    private var isAnimating: Bool { isRecording || audioLevel != nil || isProcessing }

    var body: some View {
        TimelineView(.animation(minimumInterval: isAnimating ? 1.0 / 30.0 : 0.55, paused: reduceMotion && !isAnimating)) { timeline in
            let liveLevel: CGFloat? = isRecording ? (meter?.sample() ?? audioLevel ?? 0) : audioLevel
            let scales = BrandMotion.scales(level: liveLevel, isProcessing: isProcessing, at: timeline.date)
            let caret: CGFloat = {
                if isProcessing { return BrandMotion.processingCaretOpacity(at: timeline.date) }
                if liveLevel != nil || reduceMotion { return 1 }
                return BrandMotion.idleCaretOpacity(at: timeline.date)
            }()
            BrandMarkView(opticalSize: .regular, barScales: scales, caretOpacity: caret)
        }
        .accessibilityHidden(true)
    }
}

/// A plain app title without decorative gradients.
struct BrandWordmarkView: View {
    var size: CGFloat = 15
    var forceDark: Bool = false

    var body: some View {
        Text("Whisper Turbo")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(forceDark ? Color.white : Color.primary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Helper depth components (timer and recent line)

func formatElapsedTime(_ interval: TimeInterval) -> String {
    let totalSeconds = max(0, Int(interval))
    let minutes = totalSeconds / 60
    let seconds = totalSeconds % 60
    return String(format: "%d:%02d", minutes, seconds)
}

private enum TimestampFormatters {
    static let lock = NSLock()
    static let hm: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

func formatTimestamp(_ date: Date) -> String {
    TimestampFormatters.lock.lock()
    defer { TimestampFormatters.lock.unlock() }
    return TimestampFormatters.hm.string(from: date)
}
