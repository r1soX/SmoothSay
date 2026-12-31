import Foundation

/// Supported user interface languages for the SmoothSay macOS application.
enum AppInterfaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case russian = "ru"
    case english = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .russian:
            return "Русский"
        case .english:
            return "English"
        }
    }

    static var systemDefault: AppInterfaceLanguage {
        if Locale.preferredLanguages.first?.hasPrefix("ru") == true {
            return .russian
        }
        return .english
    }

    func localized(_ ru: String, _ en: String) -> String {
        switch self {
        case .russian:
            return ru
        case .english:
            return en
        }
    }
}

/// Sidebar sections in the SmoothSay main configuration window.
enum MainWindowTab: String, CaseIterable, Identifiable, Hashable {
    case overview
    case filesAndVideo
    case dictionaryAndHistory
    case models
    case settings
    case updatesAndChangelog
    case about

    var id: String { rawValue }

    static let workspaceCases: [MainWindowTab] = [.overview, .filesAndVideo, .dictionaryAndHistory]
    static let systemCases: [MainWindowTab] = [.models, .settings, .updatesAndChangelog, .about]

    func title(in uiLanguage: AppInterfaceLanguage) -> String {
        switch self {
        case .overview:
            return uiLanguage.localized("Обзор", "Overview")
        case .filesAndVideo:
            return uiLanguage.localized("Файлы и встречи", "Files & Meetings")
        case .dictionaryAndHistory:
            return uiLanguage.localized("История и словарь", "History & Dictionary")
        case .models:
            return uiLanguage.localized("Модели и ИИ", "Models & AI")
        case .settings:
            return uiLanguage.localized("Настройки", "Settings")
        case .updatesAndChangelog:
            return uiLanguage.localized("Обновления", "Updates")
        case .about:
            return uiLanguage.localized("О программе", "About")
        }
    }

    var systemImage: String {
        switch self {
        case .overview:
            return "waveform.circle"
        case .filesAndVideo:
            return "waveform.and.mic"
        case .dictionaryAndHistory:
            return "text.book.closed"
        case .models:
            return "cpu"
        case .settings:
            return "gearshape"
        case .updatesAndChangelog:
            return "arrow.triangle.2.circlepath"
        case .about:
            return "info.circle"
        }
    }
}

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
