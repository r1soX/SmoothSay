import Foundation
import os
import SmoothSayCore

extension AppViewModel {
    /// Refreshes the cached set of locally downloaded Whisper models and prewarms the active model.
    func refreshDownloadedModels() async {
        let downloaded = await modelManager.downloadedModels()
        downloadedModelIDs = Set(downloaded.map(\.id))
        if activeModelDescriptor != nil {
            let adapter = localSTTAdapter
            Task.detached(priority: .utility) {
                await adapter.prewarm()
            }
        }
    }

    /// Returns `true` when `model` is currently downloaded on disk.
    func isModelDownloaded(_ model: WhisperModelDescriptor) -> Bool {
        downloadedModelIDs.contains(model.id)
    }

    /// Returns the active download fraction (`0.0...1.0`) when `model` is downloading.
    func downloadProgress(for model: WhisperModelDescriptor) -> Double? {
        downloadProgressByModelID[model.id]
    }

    /// Marks `model` as the active local model for transcription and prewarms it in background.
    func selectModel(_ model: WhisperModelDescriptor) {
        guard isModelDownloaded(model) else { return }
        modelActionError = nil
        selectedModelID = model.id
        let adapter = localSTTAdapter
        Task.detached(priority: .utility) {
            await adapter.prewarm()
        }
    }

    /// Starts downloading `model` with throttled progress updates.
    func downloadModel(_ model: WhisperModelDescriptor) {
        guard downloadTasks[model.id] == nil else { return }
        let token = UUID()
        downloadTaskTokens[model.id] = token
        modelActionError = nil
        downloadProgressByModelID[model.id] = 0

        let manager = modelManager
        let progressHandler = Self.makeThrottledProgressHandler { [weak self] progress in
            guard let self,
                  self.downloadTaskTokens[model.id] == token,
                  self.downloadTasks[model.id] != nil else { return }
            self.downloadProgressByModelID[model.id] = progress
        }

        downloadTasks[model.id] = Task { @MainActor [weak self] in
            defer {
                if self?.downloadTaskTokens[model.id] == token {
                    self?.downloadTaskTokens.removeValue(forKey: model.id)
                    self?.downloadTasks.removeValue(forKey: model.id)
                    self?.downloadProgressByModelID.removeValue(forKey: model.id)
                }
            }
            await self?.performWhisperDownload(model, token: token, manager: manager, onProgress: progressHandler)
        }
    }

    private func performWhisperDownload(
        _ model: WhisperModelDescriptor,
        token: UUID,
        manager: ModelManager,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async {
        do {
            _ = try await manager.download(model, onProgress: onProgress)
            guard !Task.isCancelled, downloadTaskTokens[model.id] == token else { return }
            let hadActiveDownloadedModel = downloadedModelIDs.contains(selectedModelID)
            await refreshDownloadedModels()
            if !hadActiveDownloadedModel {
                selectedModelID = model.id
            }
        } catch is CancellationError {
            // Download cancelled intentionally by user or shutdown.
        } catch {
            guard !Task.isCancelled, downloadTaskTokens[model.id] == token else { return }
            modelActionError = error.localizedDescription
        }
    }

    /// Cancels an in-progress download for `model`.
    func cancelDownload(for model: WhisperModelDescriptor) {
        downloadTaskTokens.removeValue(forKey: model.id)
        downloadTasks[model.id]?.cancel()
        downloadTasks.removeValue(forKey: model.id)
        downloadProgressByModelID.removeValue(forKey: model.id)
    }

    /// Cancels all active model downloads (used on shutdown).
    func cancelAllModelDownloads() {
        downloadTaskTokens.removeAll()
        for task in downloadTasks.values {
            task.cancel()
        }
        downloadTasks.removeAll()
        downloadProgressByModelID.removeAll()
    }

    /// Deletes the downloaded model file from disk and adjusts active selection if needed.
    func deleteModel(_ model: WhisperModelDescriptor) async {
        modelActionError = nil
        let wasActiveModel = activeModelDescriptor?.id == model.id
        if wasActiveModel {
            await localSTTAdapter.unload()
        }

        do {
            try await modelManager.delete(model)
            await refreshDownloadedModels()
            if selectedModelID == model.id {
                if let nextAvailable = WhisperModelDescriptor.catalog.first(where: {
                    downloadedModelIDs.contains($0.id)
                }) {
                    selectedModelID = nextAvailable.id
                } else {
                    selectedModelID = WhisperModelDescriptor.defaultModel.id
                }
            }
        } catch {
            modelActionError = error.localizedDescription
        }
    }

    static func makeThrottledProgressHandler(
        onMainUpdate: @escaping @MainActor @Sendable (Double) -> Void
    ) -> @Sendable (Double) -> Void {
        let lastReported = OSAllocatedUnfairLock(initialState: -1.0)
        return { progress in
            let shouldEmit = lastReported.withLock { previous -> Bool in
                if progress >= 1.0 || previous < 0 || abs(progress - previous) >= 0.005 {
                    previous = progress
                    return true
                }
                return false
            }
            guard shouldEmit else { return }
            Task { @MainActor in
                onMainUpdate(progress)
            }
        }
    }
}
