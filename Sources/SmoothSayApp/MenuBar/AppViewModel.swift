import AppKit
import Foundation
import Observation
import os
import SmoothSayCore
import SwiftUI

/// Coordinates global hotkeys, `DictationOrchestrator`, `ModelManager`, AI post-processing,
/// dictionary/history persistence, permissions, settings, and the non-activating floating HUD.
@MainActor
@Observable
final class AppViewModel {
    static let mainWindowID = "main"

    enum Timing {
        static let donePreviewDuration: Duration = .milliseconds(1_400)
        static let errorPreviewDuration: Duration = .milliseconds(2_800)
        static let permissionPollInterval: Duration = .milliseconds(1_500)
    }

    var state: DictationState = .idle
    let permissions: PermissionsMonitor

    var selectedTab: MainWindowTab = .overview
    private(set) var shouldAutoOpenMainWindow = false

    var hotkeyConfig: HotkeyConfig {
        didSet {
            guard hotkeyConfig != oldValue else { return }
            AppSettingsStore.saveHotkeyConfig(hotkeyConfig, to: userDefaults)
            hotkeyMonitor.updateBinding(hotkeyConfig)
        }
    }

    var selectedModelID: String {
        didSet {
            guard selectedModelID != oldValue else { return }
            let updatedModelID = selectedModelID
            AppSettingsStore.saveSelectedModelID(updatedModelID, to: userDefaults)
            selectedModelLock.withLock { $0 = updatedModelID }
            Task { [whisperAdapter] in await whisperAdapter.unload() }
        }
    }

    var selectedLanguage: DictationLanguage {
        didSet {
            guard selectedLanguage != oldValue else { return }
            let updatedLanguage = selectedLanguage
            AppSettingsStore.saveLanguage(updatedLanguage, to: userDefaults)
            languageLock.withLock { $0 = updatedLanguage }
        }
    }

    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            AppSettingsStore.saveIsEnabled(isEnabled, to: userDefaults)
            handleEnabledChange()
        }
    }

    var aiSettings: AISettingsConfig {
        didSet {
            guard aiSettings != oldValue else { return }
            handleAISettingsChange(from: oldValue)
        }
    }

    var hasStoredOpenAIAPIKey = false
    var helperExecutablePath: String?

    var downloadedModelIDs: Set<String> = []
    var downloadProgressByModelID: [String: Double] = [:]
    var downloadTasks: [String: Task<Void, Never>] = [:]
    var downloadTaskTokens: [String: UUID] = [:]
    var modelActionError: String?

    var downloadedLLMModelIDs: Set<String> = []
    var llmDownloadProgressByID: [String: Double] = [:]
    var llmDownloadTasks: [String: Task<Void, Never>] = [:]
    var llmDownloadTaskTokens: [String: UUID] = [:]
    var llmActionError: String?

    var dictionaryEntries: [DictionaryEntry] = []
    var historyEntries: [DictationHistoryEntry] = []
    var storageError: String?

    let modelManager: ModelManager
    let llmModelStore: LLMModelStore
    let secretStore: any SecretStoreAdapter
    let historyStore: DictionaryAndHistoryStore?
    let whisperAdapter: WhisperCppAdapter
    let localLlamaAdapter: LocalLlamaHelperAdapter
    let hotkeyMonitor: HotkeyMonitor
    let orchestrator: DictationOrchestrator
    let hudPanel: FloatingHUDPanel

    let userDefaults: UserDefaults
    private let selectedModelLock: OSAllocatedUnfairLock<String>
    private let languageLock: OSAllocatedUnfairLock<DictationLanguage>
    let selectedLLMModelLock: OSAllocatedUnfairLock<String>
    let openAIAPIKeyLock: OSAllocatedUnfairLock<String?>

    private var isStarted = false
    private var hasCheckedInitialSetup = false
    var isMonitorRunning = false
    var hasReportedMonitorStartFailure = false
    var hotkeyEventsTask: Task<Void, Never>?
    var orchestratorStateTask: Task<Void, Never>?
    var hudDismissTask: Task<Void, Never>?
    var permissionWatchTask: Task<Void, Never>?
    var aiSyncTask: Task<Void, Never>?
    private var appActivationObserver: NSObjectProtocol?
    private var appTerminationObserver: NSObjectProtocol?

    init(
        permissions: PermissionsMonitor = PermissionsMonitor(),
        userDefaults: UserDefaults = .standard,
        modelManager: ModelManager = ModelManager(),
        llmModelStore: LLMModelStore = LLMModelStore(),
        secretStore: any SecretStoreAdapter = KeychainSecretStore()
    ) {
        self.permissions = permissions
        self.userDefaults = userDefaults
        self.modelManager = modelManager
        self.llmModelStore = llmModelStore
        self.secretStore = secretStore

        let initialHotkey = AppSettingsStore.loadHotkeyConfig(from: userDefaults)
        let initialModelID = AppSettingsStore.loadSelectedModelID(from: userDefaults)
        let initialLanguage = AppSettingsStore.loadLanguage(from: userDefaults)
        let initialAI = AppSettingsStore.loadAISettings(from: userDefaults)
        let normalizedKey = Self.loadNormalizedAPIKey(from: secretStore)

        self.hotkeyConfig = initialHotkey
        self.selectedModelID = initialModelID
        self.selectedLanguage = initialLanguage
        self.isEnabled = AppSettingsStore.loadIsEnabled(from: userDefaults)
        self.aiSettings = initialAI
        self.hasStoredOpenAIAPIKey = normalizedKey != nil
        self.helperExecutablePath = LocalLlamaHelperAdapter.defaultHelperURL()?.path

        let modelLock = OSAllocatedUnfairLock(initialState: initialModelID)
        let langLock = OSAllocatedUnfairLock(initialState: initialLanguage)
        let llmLock = OSAllocatedUnfairLock(initialState: initialAI.selectedLLMModelID)
        let apiKeyLock = OSAllocatedUnfairLock(initialState: normalizedKey)
        self.selectedModelLock = modelLock
        self.languageLock = langLock
        self.selectedLLMModelLock = llmLock
        self.openAIAPIKeyLock = apiKeyLock

        let storeResult = Self.openHistoryStore()
        self.historyStore = storeResult.store
        self.storageError = storeResult.error

        let whisper = Self.makeWhisperAdapter(modelLock: modelLock, modelManager: modelManager)
        let localLlama = Self.makeLocalLlamaAdapter(llmLock: llmLock, llmModelStore: llmModelStore)
        self.whisperAdapter = whisper
        self.localLlamaAdapter = localLlama
        self.hotkeyMonitor = HotkeyMonitor(adapter: CGEventTapAdapter(), config: initialHotkey)
        self.orchestrator = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: AVAudioEngineAdapter()),
            primarySTT: whisper,
            textInjector: SystemTextInjector(),
            contextProvider: { STTContext(languageHint: langLock.withLock { $0.sttLanguageHint }) },
            postProcessor: Self.buildPostProcessor(
                settings: initialAI,
                localLlamaAdapter: localLlama,
                apiKeyLock: apiKeyLock
            ),
            mode: initialAI.mode,
            historyStore: storeResult.store,
            livePreviewInterval: 1.0
        )
        self.hudPanel = FloatingHUDPanel()
        configureHUDCallbacks()
        startIfNeeded()
    }

    func startIfNeeded() {
        guard !isStarted else { return }
        isStarted = true

        orchestratorStateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for await newState in self.orchestrator.stateStream {
                guard !Task.isCancelled else { break }
                self.handleOrchestratorState(newState)
            }
        }

        appActivationObserver = observeNotification(NSApplication.didBecomeActiveNotification) { viewModel in
            viewModel.refreshPermissionsAndSyncMonitor()
            viewModel.refreshHelperStatus()
            Task { @MainActor [weak viewModel] in
                await viewModel?.refreshDownloadedModels()
                await viewModel?.refreshDownloadedLLMModels()
            }
        }
        appTerminationObserver = observeNotification(NSApplication.willTerminateNotification) { viewModel in
            viewModel.shutdown()
        }

        refreshPermissionsAndSyncMonitor()
        Task { @MainActor [weak self] in
            await self?.performInitialSetupCheck()
        }
    }

    func openMainWindow(tab: MainWindowTab? = nil, using openWindow: OpenWindowAction) {
        if let tab {
            selectedTab = tab
        }
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: Self.mainWindowID)
    }

    func consumeAutoOpenRequest() {
        shouldAutoOpenMainWindow = false
    }

    func shutdown() {
        if let observer = appActivationObserver {
            NotificationCenter.default.removeObserver(observer)
            appActivationObserver = nil
        }
        if let observer = appTerminationObserver {
            NotificationCenter.default.removeObserver(observer)
            appTerminationObserver = nil
        }

        cancelAllModelDownloads()
        cancelAllLLMModelDownloads()
        aiSyncTask?.cancel()
        aiSyncTask = nil
        orchestratorStateTask?.cancel()
        orchestratorStateTask = nil
        stopActiveWork(hideHUD: true)
        permissionWatchTask?.cancel()
        permissionWatchTask = nil

        Task { [whisperAdapter, localLlamaAdapter] in
            await whisperAdapter.unload()
            await localLlamaAdapter.unload()
        }
    }

    func markInitialSetupCompleted() -> Bool {
        guard !hasCheckedInitialSetup else { return false }
        hasCheckedInitialSetup = true
        return true
    }

    func requestAutoOpenMainWindow(on tab: MainWindowTab) {
        selectedTab = tab
        shouldAutoOpenMainWindow = true
    }

    private func configureHUDCallbacks() {
        hudPanel.onChooseRaw = { [weak self] in
            Task { @MainActor [weak self] in await self?.chooseRawFromHUD() }
        }
        hudPanel.onChooseAI = { [weak self] in
            Task { @MainActor [weak self] in await self?.chooseAIFromHUD() }
        }
        hudPanel.onCancel = { [weak self] in
            Task { @MainActor [weak self] in await self?.cancelFromHUD() }
        }
    }

    private func observeNotification(
        _ name: Notification.Name,
        handler: @escaping @MainActor (AppViewModel) -> Void
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                handler(self)
            }
        }
    }
}
