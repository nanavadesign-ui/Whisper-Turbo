import AppKit
import CoreGraphics

/// The dictation key: one of the right-hand modifier keys.
///
/// Right-hand modifiers are chosen because they are rarely used in shortcuts,
/// and `flagsChanged` tells the right key from the left one by keyCode.
enum HotkeyKey: String, CaseIterable {
    case rightCommand
    case rightOption
    case rightControl
    case rightShift

    /// Virtual key code (kVK_RightCommand etc.).
    var keyCode: Int64 {
        switch self {
        case .rightCommand: return 54
        case .rightOption: return 61
        case .rightControl: return 62
        case .rightShift: return 60
        }
    }

    /// The shared modifier flag in the event.
    var flag: CGEventFlags {
        switch self {
        case .rightCommand: return .maskCommand
        case .rightOption: return .maskAlternate
        case .rightControl: return .maskControl
        case .rightShift: return .maskShift
        }
    }

    /// The flag of the right key specifically (NX_DEVICER*KEYMASK): tells right from left when both are held.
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

    /// All bit flags of a particular side: if there are none, rely on the shared flag.
    static let allDeviceMasks: UInt64 = 0x01 | 0x02 | 0x04 | 0x08 | 0x10 | 0x20 | 0x40 | 0x2000
}

/// A global listener for the dictation key (the right ⌘ by default).
///
/// A CGEventTap with the `.listenOnly` option: the app takes nothing from the system,
/// but sees `flagsChanged` for the chosen key and ordinary key presses,
/// so it can cancel a recording (Esc or a "modifier + key" combination).
final class HotkeyMonitor {
    var onPress: (() -> Void)?
    /// Hold duration in seconds.
    var onRelease: ((TimeInterval) -> Void)?
    var onCancel: (() -> Void)?
    /// Lets Esc cancel a recording when the ⌘ key is already released ("tap-tap" mode).
    var isRecording: (() -> Bool)?

    private static let escapeKeyCode: Int64 = 53

    /// The dictation key. Changes on the fly: any press in progress is reset.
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
            // If the system reports the side of the key, trust it (so releasing the right key
            // is seen even while the same left key is still held); otherwise use the shared flag.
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
            // The modifier is already held and the user pressed something else: that is a keyboard shortcut, not dictation.
            if isDown, !cancelledForThisPress {
                cancelledForThisPress = true
                DispatchQueue.main.async { self.onCancel?() }
            }

        default:
            break
        }
    }
}
