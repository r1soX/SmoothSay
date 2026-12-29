import Foundation
import SmoothSayCore

/// Supported language hint options for local Whisper dictation.
enum DictationLanguage: String, CaseIterable, Identifiable, Sendable {
    case auto
    case russian = "ru"
    case english = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto:
            return "Auto (RU + EN)"
        case .russian:
            return "Russian"
        case .english:
            return "English"
        }
    }

    var sttLanguageHint: String {
        rawValue
    }
}

/// Sidebar sections in the SmoothSay main configuration window.
enum MainWindowTab: String, CaseIterable, Identifiable, Hashable {
    case overview
    case permissions
    case models
    case hotkeysAndLanguage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview:
            return "Overview"
        case .permissions:
            return "Permissions"
        case .models:
            return "Models"
        case .hotkeysAndLanguage:
            return "Hotkeys & Language"
        }
    }

    var systemImage: String {
        switch self {
        case .overview:
            return "waveform.badge.mic"
        case .permissions:
            return "checkmark.shield"
        case .models:
            return "arrow.down.circle"
        case .hotkeysAndLanguage:
            return "keyboard"
        }
    }
}

/// Persists and loads user settings for `AppViewModel` via `UserDefaults`.
enum AppSettingsStore {
    private enum Key {
        static let hotkeyConfig = "smoothsay.hotkeyConfig"
        static let selectedModelID = "smoothsay.selectedModelID"
        static let dictationLanguage = "smoothsay.dictationLanguage"
        static let isEnabled = "smoothsay.isEnabled"
    }

    static func loadHotkeyConfig(from defaults: UserDefaults) -> HotkeyConfig {
        guard let data = defaults.data(forKey: Key.hotkeyConfig),
              let decoded = try? JSONDecoder().decode(HotkeyConfig.self, from: data) else {
            return HotkeyConfig()
        }
        return decoded
    }

    static func saveHotkeyConfig(_ config: HotkeyConfig, to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: Key.hotkeyConfig)
        }
    }

    static func loadSelectedModelID(from defaults: UserDefaults) -> String {
        guard let stored = defaults.string(forKey: Key.selectedModelID),
              WhisperModelDescriptor.catalog.contains(where: { $0.id == stored }) else {
            return WhisperModelDescriptor.defaultModel.id
        }
        return stored
    }

    static func saveSelectedModelID(_ modelID: String, to defaults: UserDefaults) {
        defaults.set(modelID, forKey: Key.selectedModelID)
    }

    static func loadLanguage(from defaults: UserDefaults) -> DictationLanguage {
        guard let stored = defaults.string(forKey: Key.dictationLanguage),
              let language = DictationLanguage(rawValue: stored) else {
            return .auto
        }
        return language
    }

    static func saveLanguage(_ language: DictationLanguage, to defaults: UserDefaults) {
        defaults.set(language.rawValue, forKey: Key.dictationLanguage)
    }

    static func loadIsEnabled(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: Key.isEnabled) as? Bool ?? true
    }

    static func saveIsEnabled(_ enabled: Bool, to defaults: UserDefaults) {
        defaults.set(enabled, forKey: Key.isEnabled)
    }
}
