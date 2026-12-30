import CryptoKit
import Foundation
import SmoothSayCore

/// Manages local GGUF LLM weights for ``LocalLlamaHelperAdapter``,
/// reusing ``URLSessionModelDownloadTransport`` and excluding weights from Time Machine backups.
actor LLMModelStore {
    private let modelsDirectory: URL
    private let transport: any ModelDownloadTransport

    init(
        modelsDirectory: URL? = nil,
        transport: any ModelDownloadTransport = URLSessionModelDownloadTransport()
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

    func localURL(for descriptor: LLMModelDescriptor) -> URL {
        modelsDirectory.appendingPathComponent(descriptor.filename, isDirectory: false)
    }

    func isDownloaded(_ descriptor: LLMModelDescriptor) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(
            atPath: localURL(for: descriptor).path,
            isDirectory: &isDirectory
        )
        return exists && !isDirectory.boolValue
    }

    func downloadedModels() -> [LLMModelDescriptor] {
        LLMModelDescriptor.catalog.filter { isDownloaded($0) }
    }

    func download(
        _ descriptor: LLMModelDescriptor,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)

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

        if let expectedSHA256 = descriptor.expectedSHA256?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !expectedSHA256.isEmpty {
            let actualSHA256 = try Self.computeSHA256Hex(of: tempFileURL)
            guard actualSHA256.caseInsensitiveCompare(expectedSHA256) == .orderedSame else {
                throw DictationError.postProcessingFailed(
                    "SHA-256 verification failed for \(descriptor.filename)."
                )
            }
        }

        var destinationURL = localURL(for: descriptor)
        try Self.moveToPartial(from: tempFileURL, to: partialURL, fileManager: fileManager)

        if fileManager.fileExists(atPath: destinationURL.path) {
            _ = try fileManager.replaceItemAt(destinationURL, withItemAt: partialURL)
        } else {
            try fileManager.moveItem(at: partialURL, to: destinationURL)
        }

        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try destinationURL.setResourceValues(resourceValues)

        return destinationURL
    }

    func delete(_ descriptor: LLMModelDescriptor) throws {
        let url = localURL(for: descriptor)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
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
