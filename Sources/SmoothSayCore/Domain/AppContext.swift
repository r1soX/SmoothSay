import Foundation

/// Broad category of the frontmost application used to tailor LLM post-processing tone and formatting.
public enum AppCategory: String, Sendable, Equatable, Codable, CaseIterable {
    case messenger
    case email
    case codeAndTerminal
    case notes
    case general
}

/// Snapshot of the active target application captured when dictation starts.
public struct AppContext: Sendable, Equatable, Codable {
    public let bundleIdentifier: String?
    public let appName: String
    public let category: AppCategory

    private static let exactBundleCategories: [String: AppCategory] = [
        // Code editors and terminals
        "com.apple.dt.xcode": .codeAndTerminal,
        "com.microsoft.vscode": .codeAndTerminal,
        "com.microsoft.vscodeinsiders": .codeAndTerminal,
        "com.vscodium": .codeAndTerminal,
        "com.todesktop.230313mzl4w4u92": .codeAndTerminal,
        "dev.zed.zed": .codeAndTerminal,
        "dev.zed.zed-preview": .codeAndTerminal,
        "com.apple.terminal": .codeAndTerminal,
        "com.googlecode.iterm2": .codeAndTerminal,
        "dev.warp.warp-stable": .codeAndTerminal,
        "com.mitchellh.ghostty": .codeAndTerminal,
        "net.kovidgoyal.kitty": .codeAndTerminal,
        "org.alacritty": .codeAndTerminal,
        "com.github.wez.wezterm": .codeAndTerminal,
        "com.sublimetext.4": .codeAndTerminal,
        "com.sublimetext.3": .codeAndTerminal,
        "com.panic.nova": .codeAndTerminal,
        "co.zeit.hyper": .codeAndTerminal,

        // Messengers and team chat
        "ru.keepcoder.telegram": .messenger,
        "org.telegram.desktop": .messenger,
        "com.tinyspeck.slackmacgap": .messenger,
        "com.hnc.discord": .messenger,
        "com.apple.mobilesms": .messenger,
        "net.whatsapp.whatsapp": .messenger,
        "org.whispersystems.signal-desktop": .messenger,
        "us.zoom.xos": .messenger,
        "com.microsoft.teams": .messenger,
        "com.microsoft.teams2": .messenger,

        // Email clients
        "com.apple.mail": .email,
        "com.microsoft.outlook": .email,
        "com.readdle.smartemail-macos": .email,
        "it.bloop.airmail2": .email,
        "com.mimestream.mimestream": .email,
        "org.mozilla.thunderbird": .email,
        "com.superhuman.electron": .email,

        // Notes and writing tools
        "com.apple.notes": .notes,
        "md.obsidian": .notes,
        "notion.id": .notes,
        "net.shinyfrog.bear": .notes,
        "com.ulyssesapp.mac": .notes,
        "com.apple.textedit": .notes,
        "com.lukilabs.lukiapp": .notes,
        "com.logseq.logseq": .notes
    ]

    /// Creates an application context, deriving `category` from `bundleIdentifier` when omitted.
    public init(
        bundleIdentifier: String?,
        appName: String,
        category: AppCategory? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.category = category ?? Self.categorize(bundleIdentifier: bundleIdentifier)
    }

    /// Classifies a macOS bundle identifier into an `AppCategory`.
    public static func categorize(bundleIdentifier: String?) -> AppCategory {
        guard let rawIdentifier = bundleIdentifier else {
            return .general
        }

        let normalized = rawIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !normalized.isEmpty else {
            return .general
        }

        if let exactMatch = exactBundleCategories[normalized] {
            return exactMatch
        }

        if normalized.hasPrefix("com.jetbrains.") {
            return .codeAndTerminal
        }

        return .general
    }

    /// Alias for `categorize(bundleIdentifier:)`.
    public static func category(forBundleIdentifier bundleIdentifier: String?) -> AppCategory {
        categorize(bundleIdentifier: bundleIdentifier)
    }
}
