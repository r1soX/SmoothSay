import CryptoKit
import Foundation
import os

/// Seam for downloading model weight files to a temporary local URL with progress updates.
public protocol ModelDownloadTransport: Sendable {
    func download(
        from url: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL
}

/// Production ``ModelDownloadTransport`` backed by `URLSession` download tasks.
public struct URLSessionModelDownloadTransport: ModelDownloadTransport {
    private let configuration: URLSessionConfiguration

    public init(configuration: URLSessionConfiguration = .default) {
        self.configuration = configuration
    }

    public func download(
        from url: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let coordinator = DownloadCoordinator(
            configuration: configuration,
            onProgress: onProgress
        )
        return try await withTaskCancellationHandler {
            try await coordinator.start(url: url)
        } onCancel: {
            coordinator.cancel()
        }
    }
}

private final class DownloadCoordinator: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct State {
        var continuation: CheckedContinuation<URL, any Error>?
        var session: URLSession?
        var task: URLSessionDownloadTask?
        var isCancelled = false
    }

    private let configuration: URLSessionConfiguration
    private let onProgress: @Sendable (Double) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(
        configuration: URLSessionConfiguration,
        onProgress: @escaping @Sendable (Double) -> Void
    ) {
        self.configuration = configuration
        self.onProgress = onProgress
    }

    func start(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let shouldCancelImmediately = state.withLock { state -> Bool in
                if state.isCancelled {
                    return true
                }
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                let task = session.downloadTask(with: url)
                state.continuation = continuation
                state.session = session
                state.task = task
                task.resume()
                return false
            }
            if shouldCancelImmediately {
                continuation.resume(throwing: CancellationError())
            }
        }
    }

    private struct CancellationSnapshot {
        let task: URLSessionDownloadTask?
        let session: URLSession?
        let continuation: CheckedContinuation<URL, any Error>?
    }

    func cancel() {
        let snapshot = state.withLock { state -> CancellationSnapshot in
            state.isCancelled = true
            let snapshot = CancellationSnapshot(
                task: state.task,
                session: state.session,
                continuation: state.continuation
            )
            state.task = nil
            state.session = nil
            state.continuation = nil
            return snapshot
        }
        snapshot.task?.cancel()
        snapshot.session?.invalidateAndCancel()
        snapshot.continuation?.resume(throwing: CancellationError())
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else {
            return
        }
        let progress = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        onProgress(progress)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let httpResponse = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            finish(with: .failure(DictationError.transcriptionFailed(
                "Model download failed with HTTP \(httpResponse.statusCode)."
            )))
            return
        }

        let stagedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoothsay-model-\(UUID().uuidString).tmp")
        do {
            try FileManager.default.moveItem(at: location, to: stagedURL)
            if finish(with: .success(stagedURL)) {
                onProgress(1.0)
            } else {
                try? FileManager.default.removeItem(at: stagedURL)
            }
        } catch {
            finish(with: .failure(error))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        if let error {
            let mappedError: any Error = (error as? URLError)?.code == .cancelled ? CancellationError() : error
            finish(with: .failure(mappedError))
        }
    }

    @discardableResult
    private func finish(with result: Result<URL, any Error>) -> Bool {
        let (continuation, session) = state.withLock { state -> (
            CheckedContinuation<URL, any Error>?,
            URLSession?
        ) in
            let continuation = state.continuation
            let session = state.session
            state.continuation = nil
            state.task = nil
            state.session = nil
            return (continuation, session)
        }
        session?.finishTasksAndInvalidate()
        guard let continuation else {
            return false
        }
        continuation.resume(with: result)
        return true
    }
}

/// Manages local GGML Whisper model files, SHA-256 verification, and Time Machine backup exclusion.
public actor ModelManager {
    private let modelsDirectory: URL
    private let transport: any ModelDownloadTransport

    public init(
        modelsDirectory: URL? = nil,
        transport: ModelDownloadTransport = URLSessionModelDownloadTransport()
    ) {
        if let modelsDirectory {
            self.modelsDirectory = modelsDirectory
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
            self.modelsDirectory = appSupport
                .appendingPathComponent("SmoothSay", isDirectory: true)
                .appendingPathComponent("Models", isDirectory: true)
        }
        self.transport = transport
    }

    /// Returns the expected on-disk URL for `descriptor` (file for single-file models, directory for bundles).
    public func localURL(for descriptor: WhisperModelDescriptor) -> URL {
        modelsDirectory.appendingPathComponent(descriptor.filename, isDirectory: descriptor.isBundle)
    }

    /// Returns `true` when the model file (or all files in a multi-file bundle) exist on disk.
    public func isDownloaded(_ descriptor: WhisperModelDescriptor) -> Bool {
        let fileManager = FileManager.default
        let baseURL = localURL(for: descriptor)
        if descriptor.isBundle {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: baseURL.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                return false
            }
            return descriptor.bundleAssets.allSatisfy { asset in
                let assetURL = baseURL.appendingPathComponent(asset.filename, isDirectory: false)
                var assetIsDir: ObjCBool = false
                guard fileManager.fileExists(atPath: assetURL.path, isDirectory: &assetIsDir),
                      !assetIsDir.boolValue else {
                    return false
                }
                let attrs = try? fileManager.attributesOfItem(atPath: assetURL.path)
                return ((attrs?[.size] as? NSNumber)?.int64Value ?? 0) > 0
            }
        }

        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(
            atPath: baseURL.path,
            isDirectory: &isDirectory
        )
        return exists && !isDirectory.boolValue
    }

    /// Returns all catalog models currently present on disk.
    public func downloadedModels() -> [WhisperModelDescriptor] {
        WhisperModelDescriptor.catalog.filter { isDownloaded($0) }
    }

    /// Downloads `descriptor` (single file or multi-file bundle), verifies `SHA-256` if provided,
    /// moves atomically, and excludes the stored weights from Time Machine backups.
    public func download(
        _ descriptor: WhisperModelDescriptor,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

        if descriptor.isBundle {
            return try await downloadBundle(descriptor, fileManager: fileManager, onProgress: onProgress)
        }
        return try await downloadSingleFile(descriptor, fileManager: fileManager, onProgress: onProgress)
    }

    private func downloadSingleFile(
        _ descriptor: WhisperModelDescriptor,
        fileManager: FileManager,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let tempFileURL = try await transport.download(from: descriptor.downloadURL, onProgress: onProgress)
        let partialURL = modelsDirectory.appendingPathComponent(
            ".\(descriptor.filename).\(UUID().uuidString).partial",
            isDirectory: false
        )

        defer {
            try? fileManager.removeItem(at: tempFileURL)
            try? fileManager.removeItem(at: partialURL)
        }

        try Task.checkCancellation()
        try Self.verifySHA256IfPresent(descriptor.expectedSHA256, fileURL: tempFileURL, label: descriptor.filename)

        var destinationURL = localURL(for: descriptor)
        try Self.moveToPartial(from: tempFileURL, to: partialURL, fileManager: fileManager)

        if fileManager.fileExists(atPath: destinationURL.path) {
            _ = try fileManager.replaceItemAt(destinationURL, withItemAt: partialURL)
        } else {
            try fileManager.moveItem(at: partialURL, to: destinationURL)
        }

        try Self.excludeFromBackup(&destinationURL)
        return destinationURL
    }

    private func downloadBundle(
        _ descriptor: WhisperModelDescriptor,
        fileManager: FileManager,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let stagingDir = modelsDirectory.appendingPathComponent(
            ".\(descriptor.filename).\(UUID().uuidString).partial",
            isDirectory: true
        )
        try fileManager.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stagingDir) }

        let totalWeight = Double(max(1, descriptor.bundleAssets.reduce(0) { $0 + max(1, $1.approximateSizeMB) }))
        var completedWeight = 0.0

        for asset in descriptor.bundleAssets {
            try Task.checkCancellation()
            let assetWeight = Double(max(1, asset.approximateSizeMB))
            let baseFraction = completedWeight / totalWeight
            let weightFraction = assetWeight / totalWeight

            let tempFileURL = try await transport.download(from: asset.downloadURL) { fraction in
                let combined = min(0.99, baseFraction + min(max(fraction, 0), 1) * weightFraction)
                onProgress(combined)
            }
            defer { try? fileManager.removeItem(at: tempFileURL) }

            try Task.checkCancellation()
            try Self.verifySHA256IfPresent(asset.expectedSHA256, fileURL: tempFileURL, label: asset.filename)

            var assetDest = stagingDir.appendingPathComponent(asset.filename, isDirectory: false)
            if asset.isGzipped {
                try GzipDecompressor.decompress(from: tempFileURL, to: assetDest)
            } else {
                try Self.moveToPartial(from: tempFileURL, to: assetDest, fileManager: fileManager)
            }
            try Self.excludeFromBackup(&assetDest)
            completedWeight += assetWeight
        }

        var destinationURL = localURL(for: descriptor)
        if fileManager.fileExists(atPath: destinationURL.path) {
            _ = try fileManager.replaceItemAt(destinationURL, withItemAt: stagingDir)
        } else {
            try fileManager.moveItem(at: stagingDir, to: destinationURL)
        }
        try Self.excludeFromBackup(&destinationURL)
        onProgress(1.0)
        return destinationURL
    }

    /// Deletes the locally stored file or bundle directory for `descriptor` if present.
    public func delete(_ descriptor: WhisperModelDescriptor) throws {
        let url = localURL(for: descriptor)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private static func verifySHA256IfPresent(
        _ expectedSHA256: String?,
        fileURL: URL,
        label: String
    ) throws {
        guard let expected = expectedSHA256?.trimmingCharacters(in: .whitespacesAndNewlines),
              !expected.isEmpty else {
            return
        }
        let actual = try computeSHA256Hex(of: fileURL)
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
            throw DictationError.transcriptionFailed("SHA-256 verification failed for \(label).")
        }
    }

    private static func excludeFromBackup(_ url: inout URL) throws {
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try url.setResourceValues(resourceValues)
    }

    private static func moveToPartial(
        from sourceURL: URL,
        to partialURL: URL,
        fileManager: FileManager
    ) throws {
        do {
            try fileManager.moveItem(at: sourceURL, to: partialURL)
        } catch {
            try fileManager.copyItem(at: sourceURL, to: partialURL)
        }
    }

    private static func computeSHA256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
