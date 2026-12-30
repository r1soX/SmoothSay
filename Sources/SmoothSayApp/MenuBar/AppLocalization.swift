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
