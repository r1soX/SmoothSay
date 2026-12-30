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
        case .filesAndVideo:
            return uiLanguage.localized("Файлы и видео", "Files & Video")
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
        case .filesAndVideo:
            return "doc.on.doc.fill"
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
