import AppKit
import CoreGraphics

/// Клавиша диктовки: одна из правых клавиш-модификаторов.
///
/// Правые модификаторы выбраны потому, что их почти не используют в сочетаниях,
/// а `flagsChanged` различает правую и левую клавишу по keyCode.
enum HotkeyKey: String, CaseIterable {
    case rightCommand
    case rightOption
    case rightControl
    case rightShift

    /// Виртуальный код клавиши (kVK_RightCommand и т. д.).
    var keyCode: Int64 {
        switch self {
        case .rightCommand: return 54
        case .rightOption: return 61
        case .rightControl: return 62
        case .rightShift: return 60
        }
    }

    /// Общий флаг модификатора в событии.
    var flag: CGEventFlags {
        switch self {
        case .rightCommand: return .maskCommand
        case .rightOption: return .maskAlternate
        case .rightControl: return .maskControl
        case .rightShift: return .maskShift
        }
    }

    /// Флаг именно правой клавиши (NX_DEVICER*KEYMASK): отличает правую от левой, когда зажаты обе.
    var deviceMask: UInt64 {
        switch self {
        case .rightCommand: return 0x10
        case .rightOption: return 0x40
        case .rightControl: return 0x2000
        case .rightShift: return 0x04
        }
    }

    var symbol: String {
        switch self {
        case .rightCommand: return "⌘"
        case .rightOption: return "⌥"
        case .rightControl: return "⌃"
        case .rightShift: return "⇧"
        }
    }

    func title(in lang: AppLanguage) -> String {
        lang == .en ? "Right \(symbol)" : "Правый \(symbol)"
    }

    /// Все побитовые признаки конкретной стороны: если их нет вовсе, полагаемся на общий флаг.
    static let allDeviceMasks: UInt64 = 0x01 | 0x02 | 0x04 | 0x08 | 0x10 | 0x20 | 0x40 | 0x2000
}

/// Глобальный слушатель клавиши диктовки (по умолчанию правый ⌘).
///
/// CGEventTap с опцией `.listenOnly`: приложение ничего не перехватывает у системы,
/// но видит `flagsChanged` для выбранной клавиши и обычные нажатия клавиш,
/// чтобы уметь отменять запись (Esc или сочетание «модификатор + клавиша»).
final class HotkeyMonitor {
    var onPress: (() -> Void)?
    /// Длительность удержания в секундах.
    var onRelease: ((TimeInterval) -> Void)?
    var onCancel: (() -> Void)?
    /// Позволяет отменить запись по Esc, когда клавиша ⌘ уже отпущена (режим «тап-тап»).
    var isRecording: (() -> Bool)?

    private static let escapeKeyCode: Int64 = 53

    /// Клавиша диктовки. Меняется на лету: текущее нажатие при этом сбрасывается.
    var key: HotkeyKey = .rightCommand {
        didSet {
            guard key != oldValue else { return }
            isDown = false
            pressedAt = nil
        }
    }

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isDown = false
    private var pressedAt: Date?
    private var cancelledForThisPress = false

    var isKeyDown: Bool { isDown }

    static var hasPermission: Bool { CGPreflightListenEventAccess() }

    static func requestPermission() {
        CGRequestListenEventAccess()
    }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    func start() -> Bool {
        stop()
        guard Self.hasPermission else { return false }

        let mask = (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.keyDown.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                monitor.handle(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.runLoopSource = source
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        isDown = false
    }

    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }

        case .flagsChanged:
            guard event.getIntegerValueField(.keyboardEventKeycode) == key.keyCode else { return }
            let raw = event.flags.rawValue
            // Если система сообщает сторону клавиши — доверяем ей (так отпускание правой клавиши
            // видно, даже когда левая такая же ещё зажата); иначе берём общий флаг.
            let pressed = raw & HotkeyKey.allDeviceMasks != 0
                ? raw & key.deviceMask != 0
                : event.flags.contains(key.flag)
            if pressed, !isDown {
                isDown = true
                pressedAt = Date()
                cancelledForThisPress = false
                DispatchQueue.main.async { self.onPress?() }
            } else if !pressed, isDown {
                isDown = false
                let duration = pressedAt.map { Date().timeIntervalSince($0) } ?? 0
                DispatchQueue.main.async {
                    guard !self.cancelledForThisPress else { return }
                    self.onRelease?(duration)
                }
            }

        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if code == Self.escapeKeyCode, isRecording?() == true {
                DispatchQueue.main.async { self.onCancel?() }
                return
            }
            // Модификатор уже зажат, а пользователь нажал что-то ещё — это сочетание клавиш, а не диктовка.
            if isDown, !cancelledForThisPress {
                cancelledForThisPress = true
                DispatchQueue.main.async { self.onCancel?() }
            }

        default:
            break
        }
    }
}
