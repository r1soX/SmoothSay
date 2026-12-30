import Foundation
import SmoothSayCore

/// Supported language hint options for local Whisper dictation.
enum DictationLanguage: String, CaseIterable, Identifiable, Sendable {
    case auto
    case russian = "ru"
    case english = "en"

    var id: String { rawValue }

    var displayName: String {
        displayName(in: .english)
    }

    func displayName(in uiLanguage: AppInterfaceLanguage) -> String {
        switch self {
        case .auto:
            return uiLanguage.localized("Авто (RU + EN)", "Auto (RU + EN)")
        case .russian:
            return uiLanguage.localized("Русский", "Russian")
        case .english:
            return uiLanguage.localized("Английский", "English")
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
    case settings
    case dictionaryAndHistory
    case updatesAndChangelog
    case about

    var id: String { rawValue }

    func title(in uiLanguage: AppInterfaceLanguage) -> String {
        switch self {
        case .overview:
            return uiLanguage.localized("Обзор", "Overview")
        case .permissions:
            return uiLanguage.localized("Разрешения", "Permissions")
        case .models:
            return uiLanguage.localized("Модели (Whisper)", "Models (Whisper)")
        case .settings:
            return uiLanguage.localized("Настройки", "Settings")
        case .dictionaryAndHistory:
            return uiLanguage.localized("Словарь и история", "Dictionary & History")
        case .updatesAndChangelog:
            return uiLanguage.localized("Обновления", "Updates & Changelog")
        case .about:
            return uiLanguage.localized("О программе", "About")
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
        case .settings:
            return "gearshape"
        case .dictionaryAndHistory:
            return "text.book.closed"
        case .updatesAndChangelog:
            return "arrow.triangle.2.circlepath"
        case .about:
            return "info.circle"
        }
    }
}

/// Value type grouping all non-secret AI post-processing configuration persisted in `UserDefaults`.
struct AISettingsConfig: Equatable, Sendable {
    var mode: PostProcessingMode
    var provider: LLMProviderKind
    var selectedLLMModelID: String
    var ollamaBaseURL: String
    var ollamaModelName: String
    var openAIBaseURL: String
    var openAIModelName: String
}

/// Snapshot of startup settings loaded from `UserDefaults` during `AppViewModel` initialization.
struct StartupAppSettings: Sendable {
    let uiLanguage: AppInterfaceLanguage
    let hotkey: HotkeyConfig
    let modelID: String
    let language: DictationLanguage
    let selectedMicrophoneUID: String?
    let recordingSoundsEnabled: Bool
    let hudAnimationStyle: HUDAnimationStyle
    let hudPosition: HUDPosition
    let showRecordingTimer: Bool
    let isEnabled: Bool
    let ai: AISettingsConfig
}

/// Persists and loads non-secret user settings for `AppViewModel` via `UserDefaults`.
/// Sensitive credentials (such as cloud LLM API keys) are stored strictly in macOS Keychain.
enum AppSettingsStore {
    enum Defaults {
        static let ollamaBaseURL = "http://127.0.0.1:11434/v1"
        static let ollamaModelName = "qwen2.5:3b"
        static let openAIBaseURL = "https://api.openai.com/v1"
        static let openAIModelName = "gpt-4o-mini"
    }

    enum KeychainKey {
        static let openAIAPIKey = "smoothsay.llm.openaiCompatible.apiKey"
    }

    private enum Key {
        static let uiLanguage = "smoothsay.uiLanguage"
        static let hotkeyConfig = "smoothsay.hotkeyConfig"
        static let selectedModelID = "smoothsay.selectedModelID"
        static let dictationLanguage = "smoothsay.dictationLanguage"
        static let selectedMicrophoneUID = "smoothsay.selectedMicrophoneUID"
        static let recordingSoundsEnabled = "smoothsay.recordingSoundsEnabled"
        static let hudAnimationStyle = "smoothsay.hudAnimationStyle"
        static let hudPosition = "smoothsay.hudPosition"
        static let showRecordingTimer = "smoothsay.showRecordingTimer"
        static let isEnabled = "smoothsay.isEnabled"
        static let postProcessingMode = "smoothsay.postProcessingMode"
        static let llmProviderKind = "smoothsay.llmProviderKind"
        static let selectedLLMModelID = "smoothsay.selectedLLMModelID"
        static let ollamaBaseURL = "smoothsay.ollamaBaseURL"
        static let ollamaModelName = "smoothsay.ollamaModelName"
        static let openAIBaseURL = "smoothsay.openAIBaseURL"
        static let openAIModelName = "smoothsay.openAIModelName"
        static let lastLaunchedShortVersion = "smoothsay.lastLaunchedShortVersion"
        static let updateChannel = "smoothsay.updateChannel"
        static let automaticallyChecksForUpdates = "smoothsay.automaticallyChecksForUpdates"
    }

    static func loadUILanguage(from defaults: UserDefaults) -> AppInterfaceLanguage {
        guard let stored = defaults.string(forKey: Key.uiLanguage),
              let language = AppInterfaceLanguage(rawValue: stored) else {
            return .systemDefault
        }
        return language
    }

    static func saveUILanguage(_ language: AppInterfaceLanguage, to defaults: UserDefaults) {
        defaults.set(language.rawValue, forKey: Key.uiLanguage)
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

    static func loadSelectedMicrophoneUID(from defaults: UserDefaults) -> String? {
        let stored = defaults.string(forKey: Key.selectedMicrophoneUID)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (stored?.isEmpty == false) ? stored : nil
    }

    static func saveSelectedMicrophoneUID(_ uid: String?, to defaults: UserDefaults) {
        if let uid, !uid.isEmpty {
            defaults.set(uid, forKey: Key.selectedMicrophoneUID)
        } else {
            defaults.removeObject(forKey: Key.selectedMicrophoneUID)
        }
    }

    static func loadRecordingSoundsEnabled(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: Key.recordingSoundsEnabled) as? Bool ?? true
    }

    static func saveRecordingSoundsEnabled(_ enabled: Bool, to defaults: UserDefaults) {
        defaults.set(enabled, forKey: Key.recordingSoundsEnabled)
    }

    static func loadHUDAnimationStyle(from defaults: UserDefaults) -> HUDAnimationStyle {
        guard let stored = defaults.string(forKey: Key.hudAnimationStyle),
              let style = HUDAnimationStyle(rawValue: stored) else {
            return .classicBars
        }
        return style
    }

    static func saveHUDAnimationStyle(_ style: HUDAnimationStyle, to defaults: UserDefaults) {
        defaults.set(style.rawValue, forKey: Key.hudAnimationStyle)
    }

    static func loadHUDPosition(from defaults: UserDefaults) -> HUDPosition {
        guard let stored = defaults.string(forKey: Key.hudPosition),
              let position = HUDPosition(rawValue: stored) else {
            return .bottomCenter
        }
        return position
    }

    static func saveHUDPosition(_ position: HUDPosition, to defaults: UserDefaults) {
        defaults.set(position.rawValue, forKey: Key.hudPosition)
    }

    static func loadShowRecordingTimer(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: Key.showRecordingTimer) as? Bool ?? true
    }

    static func saveShowRecordingTimer(_ show: Bool, to defaults: UserDefaults) {
        defaults.set(show, forKey: Key.showRecordingTimer)
    }

    static func loadIsEnabled(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: Key.isEnabled) as? Bool ?? true
    }

    static func saveIsEnabled(_ enabled: Bool, to defaults: UserDefaults) {
        defaults.set(enabled, forKey: Key.isEnabled)
    }

    static func loadPostProcessingMode(from defaults: UserDefaults) -> PostProcessingMode {
        guard let stored = defaults.string(forKey: Key.postProcessingMode),
              let mode = PostProcessingMode(rawValue: stored) else {
            return .autoRaw
        }
        return mode
    }

    static func savePostProcessingMode(_ mode: PostProcessingMode, to defaults: UserDefaults) {
        defaults.set(mode.rawValue, forKey: Key.postProcessingMode)
    }

    static func loadLLMProviderKind(from defaults: UserDefaults) -> LLMProviderKind {
        guard let stored = defaults.string(forKey: Key.llmProviderKind),
              let kind = LLMProviderKind(rawValue: stored) else {
            return .disabled
        }
        return kind
    }

    static func saveLLMProviderKind(_ kind: LLMProviderKind, to defaults: UserDefaults) {
        defaults.set(kind.rawValue, forKey: Key.llmProviderKind)
    }

    static func loadSelectedLLMModelID(from defaults: UserDefaults) -> String {
        guard let stored = defaults.string(forKey: Key.selectedLLMModelID),
              LLMModelDescriptor.catalog.contains(where: { $0.id == stored }) else {
            return LLMModelDescriptor.defaultModel.id
        }
        return stored
    }

    static func saveSelectedLLMModelID(_ modelID: String, to defaults: UserDefaults) {
        defaults.set(modelID, forKey: Key.selectedLLMModelID)
    }

    static func loadString(forKey key: String, defaultValue: String, from defaults: UserDefaults) -> String {
        let stored = defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stored, !stored.isEmpty else {
            return defaultValue
        }
        return stored
    }

    static func loadOllamaBaseURL(from defaults: UserDefaults) -> String {
        loadString(forKey: Key.ollamaBaseURL, defaultValue: Defaults.ollamaBaseURL, from: defaults)
    }

    static func saveOllamaBaseURL(_ value: String, to defaults: UserDefaults) {
        defaults.set(value, forKey: Key.ollamaBaseURL)
    }

    static func loadOllamaModelName(from defaults: UserDefaults) -> String {
        loadString(forKey: Key.ollamaModelName, defaultValue: Defaults.ollamaModelName, from: defaults)
    }

    static func saveOllamaModelName(_ value: String, to defaults: UserDefaults) {
        defaults.set(value, forKey: Key.ollamaModelName)
    }

    static func loadOpenAIBaseURL(from defaults: UserDefaults) -> String {
        loadString(forKey: Key.openAIBaseURL, defaultValue: Defaults.openAIBaseURL, from: defaults)
    }

    static func saveOpenAIBaseURL(_ value: String, to defaults: UserDefaults) {
        defaults.set(value, forKey: Key.openAIBaseURL)
    }

    static func loadOpenAIModelName(from defaults: UserDefaults) -> String {
        loadString(forKey: Key.openAIModelName, defaultValue: Defaults.openAIModelName, from: defaults)
    }

    static func saveOpenAIModelName(_ value: String, to defaults: UserDefaults) {
        defaults.set(value, forKey: Key.openAIModelName)
    }

    static func loadAISettings(from defaults: UserDefaults) -> AISettingsConfig {
        AISettingsConfig(
            mode: loadPostProcessingMode(from: defaults),
            provider: loadLLMProviderKind(from: defaults),
            selectedLLMModelID: loadSelectedLLMModelID(from: defaults),
            ollamaBaseURL: loadOllamaBaseURL(from: defaults),
            ollamaModelName: loadOllamaModelName(from: defaults),
            openAIBaseURL: loadOpenAIBaseURL(from: defaults),
            openAIModelName: loadOpenAIModelName(from: defaults)
        )
    }

    static func saveAISettings(_ config: AISettingsConfig, to defaults: UserDefaults) {
        savePostProcessingMode(config.mode, to: defaults)
        saveLLMProviderKind(config.provider, to: defaults)
        saveSelectedLLMModelID(config.selectedLLMModelID, to: defaults)
        saveOllamaBaseURL(config.ollamaBaseURL, to: defaults)
        saveOllamaModelName(config.ollamaModelName, to: defaults)
        saveOpenAIBaseURL(config.openAIBaseURL, to: defaults)
        saveOpenAIModelName(config.openAIModelName, to: defaults)
    }

    static func loadStartupSettings(from defaults: UserDefaults) -> StartupAppSettings {
        let uiLanguage = loadUILanguage(from: defaults)
        return StartupAppSettings(
            uiLanguage: uiLanguage,
            hotkey: loadHotkeyConfig(from: defaults),
            modelID: loadSelectedModelID(from: defaults),
            language: loadLanguage(from: defaults),
            selectedMicrophoneUID: loadSelectedMicrophoneUID(from: defaults),
            recordingSoundsEnabled: loadRecordingSoundsEnabled(from: defaults),
            hudAnimationStyle: loadHUDAnimationStyle(from: defaults),
            hudPosition: loadHUDPosition(from: defaults),
            showRecordingTimer: loadShowRecordingTimer(from: defaults),
            isEnabled: loadIsEnabled(from: defaults),
            ai: loadAISettings(from: defaults)
        )
    }

    static func loadLastLaunchedShortVersion(from defaults: UserDefaults) -> String? {
        let value = defaults.string(forKey: Key.lastLaunchedShortVersion)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }

    static func saveLastLaunchedShortVersion(_ version: String, to defaults: UserDefaults) {
        defaults.set(version, forKey: Key.lastLaunchedShortVersion)
    }

    static func loadUpdateChannel(from defaults: UserDefaults) -> UpdateChannel {
        defaults.string(forKey: Key.updateChannel).flatMap(UpdateChannel.init(rawValue:)) ?? .stable
    }

    static func saveUpdateChannel(_ channel: UpdateChannel, to defaults: UserDefaults) {
        defaults.set(channel.rawValue, forKey: Key.updateChannel)
    }

    static func loadAutomaticallyChecksForUpdates(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: Key.automaticallyChecksForUpdates) as? Bool ?? true
    }

    static func saveAutomaticallyChecksForUpdates(_ enabled: Bool, to defaults: UserDefaults) {
        defaults.set(enabled, forKey: Key.automaticallyChecksForUpdates)
    }
}
