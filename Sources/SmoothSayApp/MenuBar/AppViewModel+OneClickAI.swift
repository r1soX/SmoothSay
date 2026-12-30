import Foundation
import SmoothSayCore

extension AppViewModel {
    var isLocalAIReady: Bool {
        helperExecutablePath != nil && activeLLMModelDescriptor != nil
    }

    var isAIEditorEnabled: Bool {
        aiSettings.provider == .localLlama && aiSettings.mode != .autoRaw && isLocalAIReady
    }

    func setAIEditorEnabled(_ enabled: Bool) {
        if enabled {
            guard isLocalAIReady else { return }
            var updated = aiSettings
            updated.provider = .localLlama
            if updated.mode == .autoRaw {
                updated.mode = .askInHUD
            }
            aiSettings = updated
        } else {
            var updated = aiSettings
            updated.mode = .autoRaw
            updated.provider = .disabled
            aiSettings = updated
        }
    }

    func setAIEditorMode(_ mode: PostProcessingMode) {
        guard mode != .autoRaw, isLocalAIReady else { return }
        var updated = aiSettings
        updated.provider = .localLlama
        updated.mode = mode
        aiSettings = updated
    }

    /// Downloads the local `llama-server` runtime (if needed) and the selected GGUF model
    /// in a single step, then enables local AI post-processing automatically.
    func setupOneClickLocalAI(model: LLMModelDescriptor) {
        guard oneClickAISetupTask == nil else { return }
        llmActionError = nil
        oneClickAISetupProgress = 0.0

        let runtimeManager = llmRuntimeManager
        let modelStore = llmModelStore

        oneClickAISetupTask = Task { @MainActor [weak self] in
            defer {
                self?.oneClickAISetupTask = nil
                self?.oneClickAISetupProgress = nil
            }
            await self?.performOneClickAISetup(
                model: model,
                runtimeManager: runtimeManager,
                modelStore: modelStore
            )
        }
    }

    func cancelOneClickAISetup() {
        oneClickAISetupTask?.cancel()
        oneClickAISetupTask = nil
        oneClickAISetupProgress = nil
    }

    private func performOneClickAISetup(
        model: LLMModelDescriptor,
        runtimeManager: LLMRuntimeManager,
        modelStore: LLMModelStore
    ) async {
        do {
            let needsRuntime = !(await runtimeManager.isInstalled())
            let needsModel = !(await modelStore.isDownloaded(model))

            if needsRuntime {
                let runtimeWeight = needsModel ? 0.15 : 1.0
                let progressHandler = Self.makeThrottledProgressHandler { [weak self] progress in
                    self?.oneClickAISetupProgress = progress * runtimeWeight
                }
                _ = try await runtimeManager.installIfNeeded(onProgress: progressHandler)
                try Task.checkCancellation()
                refreshHelperStatus()
            }

            if needsModel {
                let baseOffset = needsRuntime ? 0.15 : 0.0
                let modelWeight = 1.0 - baseOffset
                let progressHandler = Self.makeThrottledProgressHandler { [weak self] progress in
                    self?.oneClickAISetupProgress = baseOffset + (progress * modelWeight)
                }
                _ = try await modelStore.download(model, onProgress: progressHandler)
                try Task.checkCancellation()
                await refreshDownloadedLLMModels()
            }

            var updated = aiSettings
            updated.selectedLLMModelID = model.id
            updated.provider = .localLlama
            if updated.mode == .autoRaw {
                updated.mode = .askInHUD
            }
            aiSettings = updated
        } catch is CancellationError {
            // Cancelled intentionally.
        } catch {
            llmActionError = error.localizedDescription
        }
    }
}
