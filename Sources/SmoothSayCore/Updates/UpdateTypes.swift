import Foundation

/// Release feed channel supported by Sparkle 2 and the in-app changelog viewer.
public enum UpdateChannel: String, Sendable, Equatable, Codable, CaseIterable {
    case stable
    case beta
}

/// A categorized bullet list (for example `Added`, `Changed`, `Fixed`) within a release note.
public struct ChangelogSection: Sendable, Equatable, Codable {
    public let title: String
    public let items: [String]

    public init(title: String, items: [String]) {
        self.title = title
        self.items = items
    }
}

/// Structured release notes for a single application version.
public struct ReleaseNote: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let version: String
    public let date: String?
    public let channel: UpdateChannel
    public let sections: [ChangelogSection]
    public let downloadURL: URL?

    private enum CodingKeys: String, CodingKey {
        case id
        case version
        case date
        case channel
        case sections
        case downloadURL
        case downloadURLSnakeCase = "download_url"
    }

    public init(
        id: String? = nil,
        version: String,
        date: String? = nil,
        channel: UpdateChannel? = nil,
        sections: [ChangelogSection],
        downloadURL: URL? = nil
    ) {
        self.id = id ?? version
        self.version = version
        self.date = date
        self.channel = channel ?? ChangelogParser.channel(forVersion: version)
        self.sections = sections
        self.downloadURL = downloadURL
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decode(String.self, forKey: .version)
        let decodedID = try container.decodeIfPresent(String.self, forKey: .id)
        let decodedDate = try container.decodeIfPresent(String.self, forKey: .date)
        let decodedChannel = try container.decodeIfPresent(UpdateChannel.self, forKey: .channel)
        let decodedSections = try container.decodeIfPresent([ChangelogSection].self, forKey: .sections) ?? []
        let primaryURL = try container.decodeIfPresent(URL.self, forKey: .downloadURL)
        let fallbackURL = try container.decodeIfPresent(URL.self, forKey: .downloadURLSnakeCase)

        self.init(
            id: decodedID,
            version: decodedVersion,
            date: decodedDate,
            channel: decodedChannel,
            sections: decodedSections,
            downloadURL: primaryURL ?? fallbackURL
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(version, forKey: .version)
        try container.encodeIfPresent(date, forKey: .date)
        try container.encode(channel, forKey: .channel)
        try container.encode(sections, forKey: .sections)
        try container.encodeIfPresent(downloadURL, forKey: .downloadURL)
    }
}

/// Origin of the changelog data currently presented to the user.
public enum ChangelogSource: String, Sendable, Equatable {
    case remoteFresh
    case remoteNotModifiedCache
    case localCacheOffline
    case bundledFallback
}

/// Immutable snapshot returned by ``ChangelogStore``.
public struct ChangelogSnapshot: Sendable, Equatable {
    public let releases: [ReleaseNote]
    public let source: ChangelogSource
    public let lastUpdated: Date?

    public init(releases: [ReleaseNote], source: ChangelogSource, lastUpdated: Date? = nil) {
        self.releases = releases
        self.source = source
        self.lastUpdated = lastUpdated
    }
}

/// Installation state of the running `.app` bundle, used to gate Sparkle updates and show guidance.
public enum AppBundleInstallState: Sendable, Equatable {
    case installedInApplications
    case translocatedOrReadOnly(path: String)
    case developmentBuild(path: String)
}

/// Inspects the running application bundle path to detect App Translocation, DMG launches, or dev builds.
public enum AppBundleLocationInspector {
    /// Classifies `bundleURL` using an explicit writability flag (useful for deterministic unit tests).
    public static func inspect(bundleURL: URL, isWritable: Bool) -> AppBundleInstallState {
        let path = bundleURL.standardizedFileURL.path

        if path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") || !isWritable {
            return .translocatedOrReadOnly(path: path)
        }

        if isApplicationsPath(path) {
            return .installedInApplications
        }

        return .developmentBuild(path: path)
    }

    /// Classifies `bundleURL` using `FileManager.default.isWritableFile(atPath:)`.
    public static func inspect(bundleURL: URL = Bundle.main.bundleURL) -> AppBundleInstallState {
        let writable = FileManager.default.isWritableFile(atPath: bundleURL.standardizedFileURL.path)
        return inspect(bundleURL: bundleURL, isWritable: writable)
    }

    private static func isApplicationsPath(_ path: String) -> Bool {
        if path.hasPrefix("/Applications/") {
            return true
        }
        return path.range(of: "^/Users/[^/]+/Applications/", options: .regularExpression) != nil
    }
}
