import Foundation

private struct ChangelogCacheMetadata: Codable {
    let etag: String?
    let lastUpdated: Date
}

/// Fetches, caches with HTTP `ETag`, and serves release notes with offline bundled fallback.
public actor ChangelogStore {
    public static let defaultFeedURL = URL(string: "https://r1sox.github.io/SmoothSay/releases.json")!
    public static let defaultEnglishFeedURL = URL(string: "https://r1sox.github.io/SmoothSay/releases.en.json")!

    private let feedURL: URL
    private let cacheDirectory: URL
    private let bundledChangelogProvider: @Sendable () -> String?
    private let transport: any HTTPTransport

    private var releasesCacheFileURL: URL {
        cacheDirectory.appendingPathComponent("releases.json", isDirectory: false)
    }

    private var metadataCacheFileURL: URL {
        cacheDirectory.appendingPathComponent("changelog-meta.json", isDirectory: false)
    }

    public init(
        feedURL: URL = ChangelogStore.defaultFeedURL,
        cacheDirectory: URL? = nil,
        bundledChangelogProvider: @escaping @Sendable () -> String? = ChangelogStore.defaultBundledChangelog,
        transport: HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.feedURL = feedURL
        self.cacheDirectory = cacheDirectory ?? Self.defaultCacheDirectory()
        self.bundledChangelogProvider = bundledChangelogProvider
        self.transport = transport
    }

    /// Loads cached release notes if available, otherwise falls back to the bundled `CHANGELOG.md`.
    public func loadCachedOrBundled() -> ChangelogSnapshot {
        if let cached = readCache() {
            return ChangelogSnapshot(
                releases: cached.releases,
                source: .localCacheOffline,
                lastUpdated: cached.metadata?.lastUpdated
            )
        }
        return loadBundledFallback()
    }

    /// Refreshes release notes from the remote `releases.json` feed using `If-None-Match` ETag caching.
    public func refresh() async -> ChangelogSnapshot {
        let cached = readCache()
        let request = makeRequest(etag: cached?.metadata?.etag, hasCachedReleases: cached != nil)

        do {
            let response = try await transport.send(request)
            return handleResponse(response, cached: cached)
        } catch {
            return fallbackSnapshot(using: cached)
        }
    }

    /// Default provider reading `CHANGELOG.md` from `Bundle.main`.
    public static func defaultBundledChangelog() -> String? {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Default provider reading `CHANGELOG.en.md` from `Bundle.main`.
    public static func defaultEnglishBundledChangelog() -> String? {
        guard let url = Bundle.main.url(forResource: "CHANGELOG.en", withExtension: "md") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Separate cache directory for the English release feed so ETag/cache never collides with Russian.
    public static func defaultEnglishCacheDirectory() -> URL {
        defaultCacheDirectory().appendingPathComponent("en", isDirectory: true)
    }

    private func handleResponse(
        _ response: HTTPResponse,
        cached: (releases: [ReleaseNote], metadata: ChangelogCacheMetadata?)?
    ) -> ChangelogSnapshot {
        if response.statusCode == 304, let cached {
            let updatedETag = normalizedETag(response.headerValue(for: "ETag")) ?? cached.metadata?.etag
            let now = Date()
            persistMetadata(ChangelogCacheMetadata(etag: updatedETag, lastUpdated: now))
            return ChangelogSnapshot(
                releases: cached.releases,
                source: .remoteNotModifiedCache,
                lastUpdated: now
            )
        }

        if (200...299).contains(response.statusCode),
           response.statusCode != 204,
           let parsedReleases = try? ChangelogParser.parseReleasesJSON(response.data) {
            let etag = normalizedETag(response.headerValue(for: "ETag"))
            let now = Date()
            persistCache(releasesData: response.data, metadata: ChangelogCacheMetadata(etag: etag, lastUpdated: now))
            return ChangelogSnapshot(
                releases: parsedReleases,
                source: .remoteFresh,
                lastUpdated: now
            )
        }

        return fallbackSnapshot(using: cached)
    }

    private func makeRequest(etag: String?, hasCachedReleases: Bool) -> URLRequest {
        var request = URLRequest(url: feedURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        if hasCachedReleases, let etag = normalizedETag(etag) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        return request
    }

    private func fallbackSnapshot(
        using cached: (releases: [ReleaseNote], metadata: ChangelogCacheMetadata?)?
    ) -> ChangelogSnapshot {
        if let cached {
            return ChangelogSnapshot(
                releases: cached.releases,
                source: .localCacheOffline,
                lastUpdated: cached.metadata?.lastUpdated
            )
        }
        return loadBundledFallback()
    }

    private func loadBundledFallback() -> ChangelogSnapshot {
        guard let markdown = bundledChangelogProvider() else {
            return ChangelogSnapshot(releases: [], source: .bundledFallback, lastUpdated: nil)
        }
        let parsed = ChangelogParser.parseMarkdown(markdown)
        return ChangelogSnapshot(releases: parsed, source: .bundledFallback, lastUpdated: nil)
    }

    private func readCache() -> (releases: [ReleaseNote], metadata: ChangelogCacheMetadata?)? {
        guard let data = try? Data(contentsOf: releasesCacheFileURL),
              let releases = try? ChangelogParser.parseReleasesJSON(data) else {
            return nil
        }
        let metadata: ChangelogCacheMetadata?
        if let metaData = try? Data(contentsOf: metadataCacheFileURL) {
            metadata = try? JSONDecoder().decode(ChangelogCacheMetadata.self, from: metaData)
        } else {
            metadata = nil
        }
        return (releases, metadata)
    }

    private func persistCache(releasesData: Data, metadata: ChangelogCacheMetadata) {
        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try releasesData.write(to: releasesCacheFileURL, options: .atomic)
            persistMetadata(metadata)
        } catch {
            // Cache persistence failure should not discard a freshly fetched snapshot.
        }
    }

    private func persistMetadata(_ metadata: ChangelogCacheMetadata) {
        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            let encoded = try JSONEncoder().encode(metadata)
            try encoded.write(to: metadataCacheFileURL, options: .atomic)
        } catch {
            // Non-fatal; next refresh simply omits ETag if metadata could not be saved.
        }
    }

    private func normalizedETag(_ rawValue: String?) -> String? {
        guard let trimmed = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func defaultCacheDirectory() -> URL {
        let baseDirectory = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return baseDirectory
            .appendingPathComponent("SmoothSay", isDirectory: true)
            .appendingPathComponent("ChangelogCache", isDirectory: true)
    }
}
