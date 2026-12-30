import Foundation
import os
import SmoothSayCore

struct VersionLaunchContext {
    let currentShortVersion: String
    let previousShortVersion: String?
    let didUpdateVersion: Bool
    let bundleInstallState: AppBundleInstallState
}

extension AppViewModel {
    static func resolveVersionLaunchContext(
        userDefaults: UserDefaults,
        bundle: Bundle = .main
    ) -> VersionLaunchContext {
        let resolvedShortVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0-dev"
        let previousVersion = AppSettingsStore.loadLastLaunchedShortVersion(from: userDefaults)
        let versionChanged = ChangelogParser.didVersionChange(
            previous: previousVersion,
            current: resolvedShortVersion
        )
        if resolvedShortVersion.caseInsensitiveCompare("0.0.0-dev") != .orderedSame {
            AppSettingsStore.saveLastLaunchedShortVersion(resolvedShortVersion, to: userDefaults)
        }
        return VersionLaunchContext(
            currentShortVersion: resolvedShortVersion,
            previousShortVersion: previousVersion,
            didUpdateVersion: versionChanged,
            bundleInstallState: AppBundleLocationInspector.inspect(bundleURL: bundle.bundleURL)
        )
    }

    static func makeInitialChangelogSnapshot() -> ChangelogSnapshot {
        ChangelogSnapshot(
            releases: ChangelogParser.parseMarkdown(ChangelogStore.defaultBundledChangelog() ?? ""),
            source: .bundledFallback,
            lastUpdated: nil
        )
    }

    /// Returns release notes localized to the currently selected `uiLanguage` (`Russian` or `English`),
    /// merging any newer remote versions if they are not yet present in the bundled English file.
    var localizedChangelogReleases: [ReleaseNote] {
        guard uiLanguage == .english else {
            return changelogSnapshot.releases
        }
        guard let url = Bundle.main.url(forResource: "CHANGELOG.en", withExtension: "md"),
              let markdown = try? String(contentsOf: url, encoding: .utf8) else {
            return changelogSnapshot.releases
        }
        let englishReleases = ChangelogParser.parseMarkdown(markdown)
        guard !englishReleases.isEmpty else {
            return changelogSnapshot.releases
        }

        let englishByVersion = Dictionary(
            englishReleases.map { ($0.version.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let remoteReleases = changelogSnapshot.releases
        guard !remoteReleases.isEmpty else {
            return englishReleases
        }
        return remoteReleases.map { release in
            englishByVersion[release.version.lowercased()] ?? release
        }
    }

    /// Loads cached `releases.json` or falls back to the bundled `CHANGELOG.md`.
    func loadCachedChangelog() async {
        changelogSnapshot = await changelogStore.loadCachedOrBundled()
    }

    /// Refreshes release notes from the remote `releases.json` feed using `ETag` caching.
    func refreshChangelog() async {
        guard !isRefreshingChangelog else { return }
        isRefreshingChangelog = true
        defer { isRefreshingChangelog = false }
        changelogSnapshot = await changelogStore.refresh()
        hasRefreshedChangelogOnce = true
    }

    /// Fetches remote release notes once per app session when the user opens Updates & Changelog.
    func refreshChangelogIfNeeded() async {
        guard !hasRefreshedChangelogOnce else { return }
        await refreshChangelog()
    }
}
