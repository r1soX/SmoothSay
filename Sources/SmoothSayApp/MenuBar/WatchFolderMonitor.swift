import Foundation
import SmoothSayCore

/// Monitors a user-selected macOS folder for new audio/video files and triggers automatic
/// background transcription once each file finishes writing to disk.
@MainActor
final class WatchFolderMonitor {
    static let supportedExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aac", "aiff", "caf", "flac", "ogg", "mp4", "mov", "m4v",
    ]

    private var watchTask: Task<Void, Never>?
    private var processedPaths: Set<String> = []
    private var pendingSizes: [String: Int64] = [:]

    func start(
        folderURL: URL,
        outputFormat: TranscriptExportFormat,
        onNewFile: @escaping @MainActor (URL) -> Void
    ) {
        stop()
        processedPaths.removeAll()
        pendingSizes.removeAll()

        watchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.scanFolder(folderURL, outputFormat: outputFormat, onNewFile: onNewFile)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func stop() {
        watchTask?.cancel()
        watchTask = nil
        pendingSizes.removeAll()
    }

    private func scanFolder(
        _ folderURL: URL,
        outputFormat: TranscriptExportFormat,
        onNewFile: @MainActor (URL) -> Void
    ) {
        let fileManager = FileManager.default
        guard let items = try? fileManager.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for url in items {
            let ext = url.pathExtension.lowercased()
            guard Self.supportedExtensions.contains(ext) else { continue }
            let path = url.path
            guard !processedPaths.contains(path) else { continue }

            let siblingOutput = url.deletingPathExtension().appendingPathExtension(outputFormat.fileExtension)
            if fileManager.fileExists(atPath: siblingOutput.path) {
                processedPaths.insert(path)
                continue
            }

            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true, let size = values?.fileSize, size > 0 else {
                continue
            }

            let currentSize = Int64(size)
            if pendingSizes[path] == currentSize {
                pendingSizes.removeValue(forKey: path)
                processedPaths.insert(path)
                onNewFile(url)
            } else {
                pendingSizes[path] = currentSize
            }
        }
    }
}
