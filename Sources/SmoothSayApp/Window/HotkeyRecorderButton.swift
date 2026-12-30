import AppKit
import SmoothSayCore
import SwiftUI

/// Formats a ``HotkeyTrigger`` (including custom key combinations) into a human-readable badge string.
enum HotkeyDisplayFormatter {
    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
        29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L",
        38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M",
        47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
        109: "F10", 111: "F12", 118: "F4", 120: "F2", 122: "F1",
    ]

    static func describe(_ trigger: HotkeyTrigger, in uiLanguage: AppInterfaceLanguage) -> String {
        switch trigger {
        case .rightOption:
            return uiLanguage.localized("Правый Option (⌥)", "Right Option (⌥)")
        case .leftOption:
            return uiLanguage.localized("Левый Option (⌥)", "Left Option (⌥)")
        case .fn:
            return "Fn / 🌐"
        case let .custom(keyCode, modifiers):
            return describeCustom(keyCode: keyCode, modifiers: modifiers)
        }
    }

    static func describeCustom(keyCode: UInt16, modifiers: HotkeyModifiers) -> String {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.option) { parts.append("⌥") }
        if modifiers.contains(.shift) { parts.append("⇧") }
        if modifiers.contains(.command) { parts.append("⌘") }
        if modifiers.contains(.fn) { parts.append("🌐") }
        let keyLabel = keyNames[keyCode] ?? "Key \(keyCode)"
        parts.append(keyLabel)
        return parts.joined(separator: " ")
    }
}

/// Interactive shortcut recorder capturing any key + modifier or F1–F12 key via `NSEvent`,
/// automatically cancelling on focus loss / outside clicks and surfacing inline validation hints.
struct HotkeyRecorderButton: View {
    let uiLanguage: AppInterfaceLanguage
    let currentTrigger: HotkeyTrigger
    let onCapture: (HotkeyTrigger) -> Void

    @State private var isRecording = false
    @State private var validationHint: String?
    @State private var keyMonitor: Any?
    @State private var clickMonitor: Any?
    @State private var stoppedByMouseUptime: TimeInterval = 0

    private func localized(_ ru: String, _ en: String) -> String {
        uiLanguage.localized(ru, en)
    }

    private var customLabel: String? {
        if case let .custom(keyCode, modifiers) = currentTrigger {
            return HotkeyDisplayFormatter.describeCustom(keyCode: keyCode, modifiers: modifiers)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    if isRecording {
                        stopRecording()
                    } else if ProcessInfo.processInfo.systemUptime - stoppedByMouseUptime > 0.25 {
                        startRecording()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isRecording ? "record.circle.fill" : "keyboard")
                            .foregroundStyle(isRecording ? .red : .secondary)

                        if isRecording {
                            Text(localized("Нажмите комбинацию… (Esc — отмена)", "Press shortcut… (Esc to cancel)"))
                        } else if let customLabel {
                            Text(localized("Своя комбинация:", "Custom shortcut:"))
                            KeycapBadge(customLabel)
                        } else {
                            Text(localized("Задать свою комбинацию…", "Record Custom Shortcut…"))
                        }
                    }
                }
                .buttonStyle(.bordered)
                .tint(isRecording ? .red : .accentColor)
                .accessibilityLabel(
                    isRecording
                        ? localized("Идёт запись клавиши диктовки", "Recording dictation shortcut")
                        : localized("Задать свою комбинацию диктовки", "Record custom dictation shortcut")
                )

                if customLabel != nil && !isRecording {
                    Button(localized("Сбросить", "Reset")) {
                        onCapture(.rightOption)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }

            if let validationHint {
                Text(validationHint)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            stopRecording()
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        validationHint = nil
        isRecording = true

        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            stoppedByMouseUptime = ProcessInfo.processInfo.systemUptime
            stopRecording()
            return event
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            let modifiers = extractModifiers(from: event.modifierFlags)
            let functionKeyCodes: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
            let isStandaloneFunctionKey = functionKeyCodes.contains(event.keyCode)
            let standardModifiers = modifiers.subtracting(.fn)
            guard !standardModifiers.isEmpty || isStandaloneFunctionKey else {
                NSSound.beep()
                validationHint = localized(
                    "Используйте модификатор (⌘, ⌥, ⌃, ⇧) + клавишу или отдельную клавишу F1–F12.",
                    "Use a modifier (⌘, ⌥, ⌃, ⇧) + key, or a standalone F1–F12 key."
                )
                return nil
            }
            let finalModifiers = isStandaloneFunctionKey ? standardModifiers : modifiers
            let trigger = HotkeyTrigger.custom(keyCode: event.keyCode, modifiers: finalModifiers)
            stopRecording()
            onCapture(trigger)
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
        }
    }

    private func extractModifiers(from flags: NSEvent.ModifierFlags) -> HotkeyModifiers {
        var result: HotkeyModifiers = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.function) { result.insert(.fn) }
        return result
    }
}
