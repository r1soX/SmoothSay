import SmoothSayCore

extension AppViewModel {
    var hotkeyDisplayName: String {
        switch hotkeyConfig.trigger {
        case .rightOption:
            return "Right Option"
        case .leftOption:
            return "Left Option"
        case .fn:
            return "Fn"
        case let .custom(keyCode, modifiers):
            let modifierNames: [(HotkeyModifiers, String)] = [
                (.control, "Control"), (.option, "Option"),
                (.shift, "Shift"), (.command, "Command"), (.fn, "Fn")
            ]
            let parts = modifierNames.compactMap { modifiers.contains($0.0) ? $0.1 : nil }
            return (parts + ["Key \(keyCode)"]).joined(separator: " + ")
        }
    }

    var statusText: String {
        guard isEnabled else { return "Status: Disabled" }
        switch state {
        case .idle:
            if !permissions.accessibilityTrusted { return "Status: Needs Accessibility" }
            if !permissions.microphoneAuthorized { return "Status: Needs Microphone" }
            return "Status: Ready"
        case .recording: return "Status: Recording…"
        case .transcribing: return "Status: Transcribing…"
        case .polishing: return "Status: Polishing…"
        case .inserting: return "Status: Inserting…"
        case let .done(preview): return "Status: \(preview)"
        case let .error(error): return "Status: Error (\(error.localizedDescription))"
        }
    }

    var menuBarIconName: String {
        guard isEnabled else { return "waveform.slash" }
        switch state {
        case .recording: return "waveform.circle.fill"
        case .error: return "exclamationmark.triangle"
        case .idle, .transcribing, .polishing, .inserting, .done: return "waveform"
        }
    }
}
