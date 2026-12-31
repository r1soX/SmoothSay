import Foundation
import os
import SmoothSayCore

struct OrchestratorWiringConfig {
    let localSTT: LocalSTTRouter
    let languageLock: OSAllocatedUnfairLock<DictationLanguage>
    let microphoneUIDLock: OSAllocatedUnfairLock<String?>
    let postProcessor: (any PostProcessorAdapter)?
    let mode: PostProcessingMode
    let translationMode: TranslationMode
    let historyStore: DictionaryAndHistoryStore?
}

extension AppViewModel {
    func persistTranslationMode() {
        let updatedMode = translationMode
        AppSettingsStore.saveTranslationMode(updatedMode, to: userDefaults)
        Task { [orchestrator] in
            await orchestrator.updateTranslationMode(updatedMode)
        }
    }

    static func makeOrchestrator(config: OrchestratorWiringConfig) -> DictationOrchestrator {
        let languageLock = config.languageLock
        let microphoneUIDLock = config.microphoneUIDLock
        return DictationOrchestrator(
            audioCapture: AudioCapture(
                adapter: AVAudioEngineAdapter(
                    inputDeviceUIDProvider: { microphoneUIDLock.withLock { $0 } }
                )
            ),
            primarySTT: config.localSTT,
            textInjector: SystemTextInjector(),
            contextProvider: { STTContext(languageHint: languageLock.withLock { $0.sttLanguageHint }) },
            postProcessor: config.postProcessor,
            mode: config.mode,
            translationMode: config.translationMode,
            historyStore: config.historyStore,
            livePreviewInterval: nil,
            liveCaptionAdapter: nil
        )
    }

    static func loadNormalizedAPIKey(from secretStore: any SecretStoreAdapter) -> String? {
        let loaded = (try? secretStore.load(key: AppSettingsStore.KeychainKey.openAIAPIKey))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (loaded?.isEmpty == false) ? loaded : nil
    }

    static func openHistoryStore() -> (store: DictionaryAndHistoryStore?, error: String?) {
        do {
            return (try DictionaryAndHistoryStore(), nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    private static var adaptiveIdleUnloadInterval: TimeInterval {
        // Reclaim unified RAM faster on 8 GB Apple Silicon Macs.
        ProcessInfo.processInfo.physicalMemory <= 9_000_000_000 ? 90 : 300
    }

    static func makeLocalSTTRouter(
        modelLock: OSAllocatedUnfairLock<String>,
        modelManager: ModelManager
    ) -> LocalSTTRouter {
        let whisper = makeWhisperAdapter(modelLock: modelLock, modelManager: modelManager)
        let tinyASR = makeTinyASRAdapter(modelLock: modelLock, modelManager: modelManager)
        let parakeet = makeParakeetAdapter(modelLock: modelLock, modelManager: modelManager)
        return LocalSTTRouter(
            whisper: whisper,
            tinyASR: tinyASR,
            parakeet: parakeet,
            activeEngineProvider: {
                let preferredID = modelLock.withLock { $0 }
                if let preferred = WhisperModelDescriptor.catalog.first(where: { $0.id == preferredID }),
                   await modelManager.isDownloaded(preferred) {
                    return preferred.engineKind
                }
                if let fallback = await modelManager.downloadedModels().first {
                    return fallback.engineKind
                }
                return WhisperModelDescriptor.catalog
                    .first(where: { $0.id == preferredID })?.engineKind ?? .whisper
            }
        )
    }

    static func makeWhisperAdapter(
        modelLock: OSAllocatedUnfairLock<String>,
        modelManager: ModelManager
    ) -> WhisperCppAdapter {
        WhisperCppAdapter(
            modelURLProvider: {
                await resolveModelURL(kind: .whisper, modelLock: modelLock, modelManager: modelManager)
            },
            idleUnloadInterval: adaptiveIdleUnloadInterval
        )
    }

    static func makeTinyASRAdapter(
        modelLock: OSAllocatedUnfairLock<String>,
        modelManager: ModelManager
    ) -> TinyASRAdapter {
        TinyASRAdapter(
            bundlePathsProvider: {
                guard let dir = await resolveModelURL(kind: .tinyASR, modelLock: modelLock, modelManager: modelManager)
                else { return nil }
                return TinyASRBundlePaths.enRuUk(in: dir)
            },
            idleUnloadInterval: adaptiveIdleUnloadInterval
        )
    }

    static func makeParakeetAdapter(
        modelLock: OSAllocatedUnfairLock<String>,
        modelManager: ModelManager
    ) -> ParakeetAdapter {
        ParakeetAdapter(
            bundlePathsProvider: {
                guard let dir = await resolveModelURL(kind: .parakeet, modelLock: modelLock, modelManager: modelManager)
                else { return nil }
                return ParakeetBundlePaths.tdtV3Int8(in: dir)
            },
            idleUnloadInterval: adaptiveIdleUnloadInterval
        )
    }

    private static func resolveModelURL(
        kind: STTEngineKind,
        modelLock: OSAllocatedUnfairLock<String>,
        modelManager: ModelManager
    ) async -> URL? {
        let preferredID = modelLock.withLock { $0 }
        let match = WhisperModelDescriptor.catalog.first { $0.id == preferredID && $0.engineKind == kind }
        if let preferred = match, await modelManager.isDownloaded(preferred) {
            return await modelManager.localURL(for: preferred)
        }
        if let fallback = await modelManager.downloadedModels().first(where: { $0.engineKind == kind }) {
            return await modelManager.localURL(for: fallback)
        }
        return nil
    }

    static func makeLocalLlamaAdapter(
        llmLock: OSAllocatedUnfairLock<String>,
        toneLock: OSAllocatedUnfairLock<PostProcessingTone>,
        llmModelStore: LLMModelStore
    ) -> LocalLlamaHelperAdapter {
        LocalLlamaHelperAdapter(
            modelURLProvider: {
                let preferredID = llmLock.withLock { $0 }
                if let preferred = LLMModelDescriptor.catalog.first(where: { $0.id == preferredID }),
                   await llmModelStore.isDownloaded(preferred) {
                    return await llmModelStore.localURL(for: preferred)
                }
                if let fallback = await llmModelStore.downloadedModels().first {
                    return await llmModelStore.localURL(for: fallback)
                }
                return nil
            },
            toneProvider: { toneLock.withLock { $0 } },
            idleUnloadInterval: adaptiveIdleUnloadInterval
        )
    }

    static func buildPostProcessor(
        settings: AISettingsConfig,
        localLlamaAdapter: LocalLlamaHelperAdapter,
        apiKeyLock: OSAllocatedUnfairLock<String?>
    ) -> (any PostProcessorAdapter)? {
        switch settings.provider {
        case .disabled:
            return nil
        case .localLlama:
            return localLlamaAdapter
        case .ollama:
            let baseURL = resolvedURL(
                settings.ollamaBaseURL,
                fallback: AppSettingsStore.Defaults.ollamaBaseURL
            )
            let model = resolvedNonEmpty(
                settings.ollamaModelName,
                fallback: AppSettingsStore.Defaults.ollamaModelName
            )
            return OpenAICompatibleLLMAdapter(baseURL: baseURL, model: model)
        case .openAICompatible:
            let baseURL = resolvedURL(
                settings.openAIBaseURL,
                fallback: AppSettingsStore.Defaults.openAIBaseURL
            )
            let model = resolvedNonEmpty(
                settings.openAIModelName,
                fallback: AppSettingsStore.Defaults.openAIModelName
            )
            return OpenAICompatibleLLMAdapter(
                baseURL: baseURL,
                model: model,
                apiKeyProvider: { apiKeyLock.withLock { $0 } }
            )
        }
    }

    private static func resolvedURL(_ raw: String, fallback: String) -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           url.host != nil {
            return url
        }
        return URL(string: fallback)!
    }

    private static func resolvedNonEmpty(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    func handleAISettingsChange(from oldSettings: AISettingsConfig) {
        AppSettingsStore.saveAISettings(aiSettings, to: userDefaults)

        if oldSettings.selectedLLMModelID != aiSettings.selectedLLMModelID {
            let updatedID = aiSettings.selectedLLMModelID
            selectedLLMModelLock.withLock { $0 = updatedID }
            Task { [localLlamaAdapter] in await localLlamaAdapter.unload() }
        } else if oldSettings.provider == .localLlama && aiSettings.provider != .localLlama {
            Task { [localLlamaAdapter] in await localLlamaAdapter.unload() }
        }

        syncAIConfiguration()
    }

    func syncAIConfiguration() {
        let currentSettings = aiSettings
        let processor = Self.buildPostProcessor(
            settings: currentSettings,
            localLlamaAdapter: localLlamaAdapter,
            apiKeyLock: openAIAPIKeyLock
        )
        let previous = aiSyncTask
        aiSyncTask = Task { [orchestrator] in
            _ = await previous?.value
            guard !Task.isCancelled else { return }
            await orchestrator.updateMode(currentSettings.mode)
            await orchestrator.updatePostProcessor(processor)
        }
    }

    func saveOpenAIAPIKey(_ rawKey: String) {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearOpenAIAPIKey()
            return
        }
        do {
            try secretStore.save(key: AppSettingsStore.KeychainKey.openAIAPIKey, value: trimmed)
            openAIAPIKeyLock.withLock { $0 = trimmed }
            hasStoredOpenAIAPIKey = true
            llmActionError = nil
            syncAIConfiguration()
        } catch {
            llmActionError = error.localizedDescription
        }
    }

    func clearOpenAIAPIKey() {
        do {
            try secretStore.delete(key: AppSettingsStore.KeychainKey.openAIAPIKey)
            openAIAPIKeyLock.withLock { $0 = nil }
            hasStoredOpenAIAPIKey = false
            llmActionError = nil
            syncAIConfiguration()
        } catch {
            llmActionError = error.localizedDescription
        }
    }

    func refreshHelperStatus() {
        helperExecutablePath = LocalLlamaHelperAdapter.defaultHelperURL()?.path
    }

    var activeLLMModelDescriptor: LLMModelDescriptor? {
        if downloadedLLMModelIDs.contains(aiSettings.selectedLLMModelID),
           let selected = LLMModelDescriptor.catalog.first(where: { $0.id == aiSettings.selectedLLMModelID }) {
            return selected
        }
        return LLMModelDescriptor.catalog.first(where: { downloadedLLMModelIDs.contains($0.id) })
    }

    func refreshDownloadedLLMModels() async {
        let downloaded = await llmModelStore.downloadedModels()
        downloadedLLMModelIDs = Set(downloaded.map(\.id))
    }

    func isLLMModelDownloaded(_ model: LLMModelDescriptor) -> Bool {
        downloadedLLMModelIDs.contains(model.id)
    }

    func llmDownloadProgress(for model: LLMModelDescriptor) -> Double? {
        llmDownloadProgressByID[model.id]
    }

    func selectLLMModel(_ model: LLMModelDescriptor) {
        guard isLLMModelDownloaded(model) else { return }
        llmActionError = nil
        aiSettings.selectedLLMModelID = model.id
    }

    func downloadLLMModel(_ model: LLMModelDescriptor) {
        guard llmDownloadTasks[model.id] == nil else { return }
        let token = UUID()
        llmDownloadTaskTokens[model.id] = token
        llmActionError = nil
        llmDownloadProgressByID[model.id] = 0

        let store = llmModelStore
        let progressHandler = Self.makeThrottledProgressHandler { [weak self] progress in
            guard let self,
                  self.llmDownloadTaskTokens[model.id] == token,
                  self.llmDownloadTasks[model.id] != nil else { return }
            self.llmDownloadProgressByID[model.id] = progress
        }

        llmDownloadTasks[model.id] = Task { @MainActor [weak self] in
            defer {
                if self?.llmDownloadTaskTokens[model.id] == token {
                    self?.llmDownloadTaskTokens.removeValue(forKey: model.id)
                    self?.llmDownloadTasks.removeValue(forKey: model.id)
                    self?.llmDownloadProgressByID.removeValue(forKey: model.id)
                }
            }
            await self?.performLLMDownload(model, token: token, store: store, onProgress: progressHandler)
        }
    }

    private func performLLMDownload(
        _ model: LLMModelDescriptor,
        token: UUID,
        store: LLMModelStore,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async {
        do {
            _ = try await store.download(model, onProgress: onProgress)
            guard !Task.isCancelled, llmDownloadTaskTokens[model.id] == token else { return }
            let hadActive = downloadedLLMModelIDs.contains(aiSettings.selectedLLMModelID)
            await refreshDownloadedLLMModels()
            if !hadActive {
                aiSettings.selectedLLMModelID = model.id
            }
        } catch is CancellationError {
            // Cancelled intentionally.
        } catch {
            guard !Task.isCancelled, llmDownloadTaskTokens[model.id] == token else { return }
            llmActionError = error.localizedDescription
        }
    }

    func cancelLLMDownload(for model: LLMModelDescriptor) {
        llmDownloadTaskTokens.removeValue(forKey: model.id)
        llmDownloadTasks[model.id]?.cancel()
        llmDownloadTasks.removeValue(forKey: model.id)
        llmDownloadProgressByID.removeValue(forKey: model.id)
    }

    func cancelAllLLMModelDownloads() {
        llmDownloadTaskTokens.removeAll()
        for task in llmDownloadTasks.values {
            task.cancel()
        }
        llmDownloadTasks.removeAll()
        llmDownloadProgressByID.removeAll()
    }

    func deleteLLMModel(_ model: LLMModelDescriptor) async {
        llmActionError = nil
        if activeLLMModelDescriptor?.id == model.id {
            await localLlamaAdapter.unload()
        }
        do {
            try await llmModelStore.delete(model)
            await refreshDownloadedLLMModels()
            if aiSettings.selectedLLMModelID == model.id {
                if let next = LLMModelDescriptor.catalog.first(where: { downloadedLLMModelIDs.contains($0.id) }) {
                    aiSettings.selectedLLMModelID = next.id
                } else {
                    aiSettings.selectedLLMModelID = LLMModelDescriptor.defaultModel.id
                }
            }
        } catch {
            llmActionError = error.localizedDescription
        }
    }
}
