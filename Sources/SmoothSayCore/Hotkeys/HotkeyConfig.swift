import Foundation

/// Modifier keys that can participate in a custom hotkey binding.
public struct HotkeyModifiers: OptionSet, Sendable, Equatable, Hashable, Codable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let command = HotkeyModifiers(rawValue: 1 << 0)
    public static let option = HotkeyModifiers(rawValue: 1 << 1)
    public static let control = HotkeyModifiers(rawValue: 1 << 2)
    public static let shift = HotkeyModifiers(rawValue: 1 << 3)
    public static let fn = HotkeyModifiers(rawValue: 1 << 4)
}

/// Supported global hotkey triggers for activating voice dictation.
public enum HotkeyTrigger: Sendable, Equatable, Hashable, Codable {
    case rightOption
    case leftOption
    case fn
    case custom(keyCode: UInt16, modifiers: HotkeyModifiers)
}

/// Configuration for global hotkey recognition and gesture timing thresholds.
public struct HotkeyConfig: Sendable, Equatable, Hashable, Codable {
    public var trigger: HotkeyTrigger
    public var holdThreshold: TimeInterval
    public var doubleTapWindow: TimeInterval

    public init(
        trigger: HotkeyTrigger = .rightOption,
        holdThreshold: TimeInterval = 0.25,
        doubleTapWindow: TimeInterval = 0.30
    ) {
        self.trigger = trigger
        self.holdThreshold = holdThreshold.isFinite ? max(0, holdThreshold) : 0.25
        self.doubleTapWindow = doubleTapWindow.isFinite ? max(0, doubleTapWindow) : 0.30
    }
}
