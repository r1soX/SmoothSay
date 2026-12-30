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
        return uiLanguage.localized("Не скачана", "None downloaded")
    }

    var isReadyForDictation: Bool {
        isEnabled && permissions.allRequiredGranted && !downloadedModelIDs.isEmpty
    }

    var hotkeyDisplayName: String {
        switch hotkeyConfig.trigger {
        case .rightOption:
            return uiLanguage.localized("Правый Option (⌥)", "Right Option")
        case .leftOption:
            return uiLanguage.localized("Левый Option (⌥)", "Left Option")
        case .fn:
            return "Fn (🌐)"
        case let .custom(keyCode, modifiers):
            let modifierNames: [(HotkeyModifiers, String)] = [
                (.control, "Control"), (.option, "Option"),
                (.shift, "Shift"), (.command, "Command"), (.fn, "Fn")
            ]
            let parts = modifierNames.compactMap { modifiers.contains($0.0) ? $0.1 : nil }
            let keyLabel = uiLanguage.localized("Клавиша \(keyCode)", "Key \(keyCode)")
            return (parts + [keyLabel]).joined(separator: " + ")
        }
    }

    var statusText: String {
        guard isEnabled else {
            return uiLanguage.localized("Статус: Выключено", "Status: Disabled")
        }
        switch state {
        case .idle:
            if !permissions.accessibilityTrusted {
                return uiLanguage.localized("Статус: Нужен Универсальный доступ", "Status: Needs Accessibility")
            }
            if !permissions.microphoneAuthorized {
                return uiLanguage.localized("Статус: Нужен доступ к микрофону", "Status: Needs Microphone")
            }
            if downloadedModelIDs.isEmpty {
                return uiLanguage.localized("Статус: Нужна модель Whisper", "Status: Needs Whisper Model")
            }
            return uiLanguage.localized("Статус: Готово к работе", "Status: Ready")
        case .recording:
            return uiLanguage.localized("Статус: Запись…", "Status: Recording…")
        case .transcribing:
            return uiLanguage.localized("Статус: Распознавание…", "Status: Transcribing…")
        case .polishing:
            return uiLanguage.localized("Статус: Обработка…", "Status: Polishing…")
        case .awaitingReview:
            return uiLanguage.localized("Статус: Проверка…", "Status: Review in HUD…")
        case .inserting:
            return uiLanguage.localized("Статус: Вставка текста…", "Status: Inserting…")
        case let .done(preview, _):
            return uiLanguage.localized("Статус: \(preview)", "Status: \(preview)")
        case let .error(error):
            return uiLanguage.localized(
                "Статус: Ошибка (\(error.localizedDescription))",
                "Status: Error (\(error.localizedDescription))"
            )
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
