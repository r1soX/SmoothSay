import Foundation

private struct ReleasesFeedEnvelope: Decodable {
    let releases: [ReleaseNote]
}

/// Pure parsers and version helpers for Keep a Changelog Markdown and `releases.json` feeds.
public enum ChangelogParser {
    private static let devPlaceholderVersion = "0.0.0-dev"

    /// Determines the ``UpdateChannel`` for a semantic version string.
    public static func channel(forVersion version: String) -> UpdateChannel {
        let trimmed = stripLeadingVersionPrefix(version.trimmingCharacters(in: .whitespacesAndNewlines))
        let coreAndPrerelease = trimmed.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first
        if let coreAndPrerelease, coreAndPrerelease.contains("-") {
            return .beta
        }
        return .stable
    }

    /// Returns `true` when `version` is a real prerelease/beta build (excluding local `0.0.0-dev` placeholders).
    public static func isBetaRelease(_ version: String) -> Bool {
        let normalized = normalizeComparableVersion(version)
        guard !normalized.isEmpty,
              normalized.caseInsensitiveCompare(devPlaceholderVersion) != .orderedSame else {
            return false
        }
        return channel(forVersion: normalized) == .beta
    }

    /// Returns `true` when both versions represent real releases and differ from each other.
    public static func didVersionChange(previous: String?, current: String) -> Bool {
        guard let previous else {
            return false
        }
        let normalizedPrevious = normalizeComparableVersion(previous)
        let normalizedCurrent = normalizeComparableVersion(current)

        guard !normalizedPrevious.isEmpty,
              !normalizedCurrent.isEmpty,
              normalizedPrevious.caseInsensitiveCompare(devPlaceholderVersion) != .orderedSame,
              normalizedCurrent.caseInsensitiveCompare(devPlaceholderVersion) != .orderedSame else {
            return false
        }

        return normalizedPrevious != normalizedCurrent
    }

    /// Decodes a `releases.json` payload (either `{"releases": [...]}` or a top-level array).
    public static func parseReleasesJSON(_ data: Data) throws -> [ReleaseNote] {
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(ReleasesFeedEnvelope.self, from: data) {
            return envelope.releases
        }
        return try decoder.decode([ReleaseNote].self, from: data)
    }

    /// Parses a Keep a Changelog Markdown document into structured ``ReleaseNote`` values.
    public static func parseMarkdown(_ markdown: String) -> [ReleaseNote] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var releases: [ReleaseNote] = []
        var activeRelease: ParsedReleaseBuilder?

        for rawLine in lines {
            if isLinkReferenceDefinition(rawLine) {
                continue
            }

            if rawLine.hasPrefix("## ") {
                if let completed = activeRelease?.build() {
                    releases.append(completed)
                }
                let headingBody = String(rawLine.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                activeRelease = ParsedReleaseBuilder(header: headingBody)
                continue
            }

            guard activeRelease != nil else {
                continue
            }

            if rawLine.hasPrefix("### ") {
                let sectionTitle = String(rawLine.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                activeRelease?.startSection(title: sectionTitle)
                continue
            }

            activeRelease?.consumeBodyLine(rawLine)
        }

        if let completed = activeRelease?.build() {
            releases.append(completed)
        }

        return releases
    }

    private static func normalizeComparableVersion(_ version: String) -> String {
        stripLeadingVersionPrefix(version.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    fileprivate static func stripLeadingVersionPrefix(_ version: String) -> String {
        guard version.count > 1, version.first == "v" || version.first == "V" else {
            return version
        }
        let nextIndex = version.index(after: version.startIndex)
        if version[nextIndex].isNumber {
            return String(version[nextIndex...])
        }
        return version
    }

    private static func isLinkReferenceDefinition(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.range(of: #"^\[[^\]]+\]:\s*\S+"#, options: .regularExpression) != nil
    }
}

private struct ParsedReleaseBuilder {
    let version: String
    let date: String?
    let isUnreleased: Bool

    private var sections: [ChangelogSection] = []
    private var currentSectionTitle: String?
    private var currentItems: [String] = []

    init?(header: String) {
        guard !header.isEmpty else {
            return nil
        }

        let (parsedVersion, parsedDate) = Self.parseReleaseHeader(header)
        guard !parsedVersion.isEmpty else {
            return nil
        }

        self.version = parsedVersion
        self.date = parsedDate
        self.isUnreleased = parsedVersion.caseInsensitiveCompare("Unreleased") == .orderedSame
    }

    mutating func startSection(title: String) {
        flushSection()
        currentSectionTitle = title.isEmpty ? nil : title
    }

    mutating func consumeBodyLine(_ rawLine: String) {
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else {
            return
        }

        if let bulletText = extractBulletItem(from: trimmed) {
            if currentSectionTitle == nil {
                currentSectionTitle = "Changes"
            }
            if !bulletText.isEmpty {
                currentItems.append(bulletText)
            }
            return
        }

        // Append wrapped continuation lines to the active bullet item.
        if !currentItems.isEmpty {
            let lastIndex = currentItems.index(before: currentItems.endIndex)
            currentItems[lastIndex] += " \(trimmed)"
        }
    }

    mutating func build() -> ReleaseNote? {
        flushSection()
        if isUnreleased && sections.isEmpty {
            return nil
        }
        return ReleaseNote(
            version: version,
            date: date,
            channel: ChangelogParser.channel(forVersion: version),
            sections: sections
        )
    }

    private mutating func flushSection() {
        if let title = currentSectionTitle, !currentItems.isEmpty {
            sections.append(ChangelogSection(title: title, items: currentItems))
        }
        currentSectionTitle = nil
        currentItems = []
    }

    private func extractBulletItem(from trimmedLine: String) -> String? {
        if trimmedLine.hasPrefix("- ") || trimmedLine.hasPrefix("* ") {
            return String(trimmedLine.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func parseReleaseHeader(_ header: String) -> (version: String, date: String?) {
        if let openBracket = header.firstIndex(of: "["),
           let closeBracket = header[openBracket...].firstIndex(of: "]"),
           openBracket < closeBracket {
            let rawVersion = String(header[header.index(after: openBracket)..<closeBracket])
                .trimmingCharacters(in: .whitespaces)
            let remainder = String(header[header.index(after: closeBracket)...])
            return (ChangelogParser.stripLeadingVersionPrefix(rawVersion), extractDate(from: remainder))
        }

        let parts = header.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parts.first else {
            return ("", nil)
        }
        let remainder = parts.count > 1 ? String(parts[1]) : ""
        return (ChangelogParser.stripLeadingVersionPrefix(String(first)), extractDate(from: remainder))
    }

    private static func extractDate(from remainder: String) -> String? {
        var cleaned = remainder.trimmingCharacters(in: .whitespaces)
        for separator in ["-", "–", "—"] where cleaned.hasPrefix(separator) {
            cleaned = String(cleaned.dropFirst(separator.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return cleaned.isEmpty ? nil : cleaned
    }
}
