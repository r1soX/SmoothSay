import SmoothSayCore

extension AppViewModel {
    var activeModelDescriptor: WhisperModelDescriptor? {
        if downloadedModelIDs.contains(selectedModelID),
           let selected = WhisperModelDescriptor.catalog.first(where: { $0.id == selectedModelID }) {
            return selected
        }
        return WhisperModelDescriptor.catalog.first(where: { downloadedModelIDs.contains($0.id) })
    }

    var activeModelSummary: String {
        if let active = activeModelDescriptor {
            return active.displayName
        }
        return "None downloaded"
    }

    var aiSummaryText: String {
        let modeName: String = switch aiSettings.mode {
        case .askInHUD: "Ask in HUD"
        case .autoAI: "Auto AI"
        case .autoRaw: "Auto Raw"
        }
        let providerName: String = switch aiSettings.provider {
        case .localLlama: "Local Qwen2.5"
        case .ollama: "Ollama"
        case .openAICompatible: "Cloud OpenAI"
        case .disabled: "Off"
        }
        return "\(modeName) · \(providerName)"
    }

    var isReadyForDictation: Bool {
        isEnabled && permissions.allRequiredGranted && !downloadedModelIDs.isEmpty
    }

    var hotkeyDisplayName: String {
        switch hotkeyConfig.trigger {
        case .rightOption:
            return "Right Option"
        case .leftOption:
            return "Left Option"
        case .fn:
            return "Fn (🌐)"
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
            if downloadedModelIDs.isEmpty { return "Status: Needs Whisper Model" }
            return "Status: Ready"
        case .recording: return "Status: Recording…"
        case .transcribing: return "Status: Transcribing…"
        case .polishing: return "Status: Polishing…"
        case .awaitingReview: return "Status: Review in HUD…"
        case .inserting: return "Status: Inserting…"
        case let .done(preview, _): return "Status: \(preview)"
        case let .error(error): return "Status: Error (\(error.localizedDescription))"
        }
    }

    var menuBarIconName: String {
        guard isEnabled else { return "waveform.slash" }
        switch state {
        case .recording: return "waveform.circle.fill"
        case .error: return "exclamationmark.triangle"
        case .idle, .transcribing, .polishing, .awaitingReview, .inserting, .done: return "waveform"
        }
    }
}
