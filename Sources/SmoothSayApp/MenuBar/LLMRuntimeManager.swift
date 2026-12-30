import Foundation
import SmoothSayCore

private struct GitHubReleaseAsset: Decodable {
    let name: String
    let browserDownloadURL: URL

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

private struct GitHubReleaseResponse: Decodable {
    let assets: [GitHubReleaseAsset]
}

/// Downloads and installs the official Apple Silicon `llama-server` runtime from `ggml-org/llama.cpp`
/// into `~/Library/Application Support/SmoothSay/Runtime` so local AI post-processing works in one click.
actor LLMRuntimeManager {

    private static let latestReleaseAPIURL = URL(
        string: "https://api.github.com/repos/ggml-org/llama.cpp/releases/latest"
    )!

    private let runtimeDirectory: URL
    private let transport: any ModelDownloadTransport

    init(
        runtimeDirectory: URL = LocalLlamaHelperAdapter.managedRuntimeDirectoryURL(),
        transport: any ModelDownloadTransport = URLSessionModelDownloadTransport()
    ) {
        self.runtimeDirectory = runtimeDirectory
        self.transport = transport
    }

    func isInstalled() -> Bool {
        LocalLlamaHelperAdapter.defaultHelperURL() != nil
    }

    func installIfNeeded(
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        if let existing = LocalLlamaHelperAdapter.defaultHelperURL() {
            onProgress(1.0)
            return existing
        }

        let asset = try await resolveLatestMacOSArm64Asset()
        try Task.checkCancellation()

        let downloadedArchive = try await transport.download(
            from: asset.browserDownloadURL,
            onProgress: { progress in
                onProgress(min(0.85, progress * 0.85))
            }
        )

        let fileManager = FileManager.default
        let extractRoot = fileManager.temporaryDirectory
            .appendingPathComponent("smoothsay-llama-runtime-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fileManager.removeItem(at: downloadedArchive)
            try? fileManager.removeItem(at: extractRoot)
        }

        try Task.checkCancellation()
        try fileManager.createDirectory(at: extractRoot, withIntermediateDirectories: true)
        try extractArchive(at: downloadedArchive, filename: asset.name, to: extractRoot)

        guard let serverBinary = findLlamaServerBinary(in: extractRoot) else {
            throw DictationError.postProcessingFailed(
                "Downloaded llama.cpp archive did not contain llama-server."
            )
        }

        let binaryParentDir = serverBinary.deletingLastPathComponent()
        try installFiles(from: binaryParentDir, to: runtimeDirectory)
        onProgress(1.0)

        let installedBinary = runtimeDirectory.appendingPathComponent("llama-server", isDirectory: false)
        guard fileManager.isExecutableFile(atPath: installedBinary.path) else {
            throw DictationError.postProcessingFailed(
                "Installed llama-server binary is not executable."
            )
        }
        return installedBinary
    }

    private func resolveLatestMacOSArm64Asset() async throws -> GitHubReleaseAsset {
        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SmoothSay", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw DictationError.postProcessingFailed(
                "Could not fetch llama.cpp release metadata from GitHub."
            )
        }

        let release = try JSONDecoder().decode(GitHubReleaseResponse.self, from: data)
        if let tarAsset = release.assets.first(where: {
            $0.name.lowercased().hasSuffix("bin-macos-arm64.tar.gz")
        }) {
            return tarAsset
        }
        if let zipAsset = release.assets.first(where: {
            $0.name.lowercased().hasSuffix("bin-macos-arm64.zip")
        }) {
            return zipAsset
        }

        throw DictationError.postProcessingFailed(
            "No macOS Apple Silicon runtime asset found in the latest llama.cpp release."
        )
    }

    private func extractArchive(at archiveURL: URL, filename: String, to destination: URL) throws {
        let process = Process()
        if filename.lowercased().hasSuffix(".zip") {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-xk", archiveURL.path, destination.path]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = ["-xzf", archiveURL.path, "-C", destination.path]
        }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw DictationError.postProcessingFailed(
                "Failed to extract llama.cpp runtime archive (exit \(process.terminationStatus))."
            )
        }
    }

    private func findLlamaServerBinary(in directory: URL) -> URL? {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for case let fileURL as URL in enumerator where fileURL.lastPathComponent == "llama-server" {
            let isFile = (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            if isFile {
                return fileURL
            }
        }
        return nil
    }

    private func installFiles(from sourceDirectory: URL, to destinationDirectory: URL) throws {
        let fileManager = FileManager.default
        let stagingDirectory = destinationDirectory
            .deletingLastPathComponent()
            .appendingPathComponent(".Runtime.\(UUID().uuidString).staging", isDirectory: true)
        defer {
            try? fileManager.removeItem(at: stagingDirectory)
        }

        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let contents = try fileManager.contentsOfDirectory(
            at: sourceDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )

        for item in contents {
            let name = item.lastPathComponent
            let shouldKeep = name == "llama-server"
                || name.hasSuffix(".dylib")
                || name.hasSuffix(".metal")
                || name.hasSuffix(".metallib")
            guard shouldKeep else { continue }
            let target = stagingDirectory.appendingPathComponent(name, isDirectory: false)
            try fileManager.copyItem(at: item, to: target)
        }

        let stagedServer = stagingDirectory.appendingPathComponent("llama-server", isDirectory: false)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagedServer.path)

        try fileManager.createDirectory(
            at: destinationDirectory.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: destinationDirectory.path) {
            _ = try fileManager.replaceItemAt(destinationDirectory, withItemAt: stagingDirectory)
        } else {
            try fileManager.moveItem(at: stagingDirectory, to: destinationDirectory)
        }

        var excludedURL = destinationDirectory
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? excludedURL.setResourceValues(resourceValues)
    }
}
