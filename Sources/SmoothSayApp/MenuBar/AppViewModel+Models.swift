import Foundation
import os
import SmoothSayCore

extension AppViewModel {
    /// Refreshes the cached set of locally downloaded Whisper models and prewarms the active model.
    func refreshDownloadedModels() async {
        let downloaded = await modelManager.downloadedModels()
        downloadedModelIDs = Set(downloaded.map(\.id))
        if activeModelDescriptor != nil {
            let adapter = whisperAdapter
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
        let adapter = whisperAdapter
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
        let progressHandler = makeProgressHandler(for: model.id, token: token)

        let task = Task { @MainActor [weak self] in
            defer {
                if self?.downloadTaskTokens[model.id] == token {
                    self?.downloadTaskTokens.removeValue(forKey: model.id)
                    self?.downloadTasks.removeValue(forKey: model.id)
                    self?.downloadProgressByModelID.removeValue(forKey: model.id)
                }
            }

            do {
                _ = try await manager.download(model, onProgress: progressHandler)

                guard !Task.isCancelled, let self, self.downloadTaskTokens[model.id] == token else { return }
                let hadActiveDownloadedModel = self.downloadedModelIDs.contains(self.selectedModelID)
                await self.refreshDownloadedModels()
                if !hadActiveDownloadedModel {
                    self.selectedModelID = model.id
                }
            } catch is CancellationError {
                // Download cancelled intentionally by user or shutdown.
            } catch {
                guard !Task.isCancelled, let self, self.downloadTaskTokens[model.id] == token else { return }
                self.modelActionError = error.localizedDescription
            }
        }

        downloadTasks[model.id] = task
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
            await whisperAdapter.unload()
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

    private func makeProgressHandler(for modelID: String, token: UUID) -> @Sendable (Double) -> Void {
        let lastReported = OSAllocatedUnfairLock(initialState: -1.0)
        return { [weak self] progress in
            let shouldEmit = lastReported.withLock { previous -> Bool in
                if progress >= 1.0 || previous < 0 || abs(progress - previous) >= 0.005 {
                    previous = progress
                    return true
                }
                return false
            }
            guard shouldEmit else { return }
            let target = self
            Task { @MainActor in
                guard let target,
                      target.downloadTaskTokens[modelID] == token,
                      target.downloadTasks[modelID] != nil else { return }
                target.downloadProgressByModelID[modelID] = progress
            }
        }
    }
}
