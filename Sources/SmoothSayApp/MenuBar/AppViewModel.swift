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

    var state: DictationState = .idle {
        didSet {
            let isActive = state.isActive
            dictationActiveLock.withLock { $0 = isActive }
            sparkleUpdater.notifyDictationActivityChanged(isActive: isActive)
        }
    }
    let permissions: PermissionsMonitor

    var selectedTab: MainWindowTab = .overview
    private(set) var shouldAutoOpenMainWindow = false

    let launchContext: VersionLaunchContext
    var didUpdateVersion: Bool { launchContext.didUpdateVersion }
    var previousShortVersion: String? { launchContext.previousShortVersion }
    var currentShortVersion: String { launchContext.currentShortVersion }
    var bundleInstallState: AppBundleInstallState { launchContext.bundleInstallState }

    var isDatabaseReadOnlyDowngrade: Bool {
        historyStore?.isReadOnlyDowngrade ?? false
    }

    var changelogSnapshot: ChangelogSnapshot
    var isRefreshingChangelog = false
    var hasRefreshedChangelogOnce = false

    var uiLanguage: AppInterfaceLanguage {
        didSet {
            guard uiLanguage != oldValue else { return }
            AppSettingsStore.saveUILanguage(uiLanguage, to: userDefaults)
            hudPanel.uiLanguage = uiLanguage
        }
    }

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

    var selectedMicrophoneUID: String? {
        didSet {
            guard selectedMicrophoneUID != oldValue else { return }
            let updatedUID = selectedMicrophoneUID
            AppSettingsStore.saveSelectedMicrophoneUID(updatedUID, to: userDefaults)
            microphoneUIDLock.withLock { $0 = updatedUID }
        }
    }

    var availableMicrophones: [AudioInputDevice] = []

    var recordingSoundsEnabled: Bool {
        didSet {
            guard recordingSoundsEnabled != oldValue else { return }
            AppSettingsStore.saveRecordingSoundsEnabled(recordingSoundsEnabled, to: userDefaults)
        }
    }

    var hudAnimationStyle: HUDAnimationStyle {
        didSet {
            guard hudAnimationStyle != oldValue else { return }
            AppSettingsStore.saveHUDAnimationStyle(hudAnimationStyle, to: userDefaults)
            hudPanel.animationStyle = hudAnimationStyle
        }
    }

    var hudPosition: HUDPosition {
        didSet {
            guard hudPosition != oldValue else { return }
            AppSettingsStore.saveHUDPosition(hudPosition, to: userDefaults)
            hudPanel.hudPosition = hudPosition
        }
    }

    var showRecordingTimer: Bool {
        didSet {
            guard showRecordingTimer != oldValue else { return }
            AppSettingsStore.saveShowRecordingTimer(showRecordingTimer, to: userDefaults)
            hudPanel.showRecordingTimer = showRecordingTimer
        }
    }

    var duckAudioWhileDictating: Bool {
        didSet {
            guard duckAudioWhileDictating != oldValue else { return }
            AppSettingsStore.saveDuckAudioWhileDictating(duckAudioWhileDictating, to: userDefaults)
        }
    }

    var aiTone: PostProcessingTone {
        didSet {
            guard aiTone != oldValue else { return }
            let updatedTone = aiTone
            AppSettingsStore.saveAITone(updatedTone, to: userDefaults)
            aiToneLock.withLock { $0 = updatedTone }
        }
    }

    var launchAtLoginEnabled = false
    var launchAtLoginError: String?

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
    var oneClickAISetupProgress: Double?
    var oneClickAISetupTask: Task<Void, Never>?
    var isTranscribingFile = false
    var transcribingFileName: String?
    var fileTranscriptionResult: String?
    var fileTranscriptionError: String?
    var fileTranscriptionTask: Task<Void, Never>?
    var fileQueue: [FileTranscriptionItem] = []
    var selectedFileItemID: UUID?
    var translateFilesToEnglish = false
    var fileQueueTask: Task<Void, Never>?
    var fileAITask: Task<Void, Never>?

    var dictionaryEntries: [DictionaryEntry] = []
    var historyEntries: [DictationHistoryEntry] = []
    var lastDictatedText: String?
    var storageError: String?

    let modelManager: ModelManager
    let llmModelStore: LLMModelStore
    let llmRuntimeManager: LLMRuntimeManager
    let secretStore: any SecretStoreAdapter
    let historyStore: DictionaryAndHistoryStore?
    let whisperAdapter: WhisperCppAdapter
    let localLlamaAdapter: LocalLlamaHelperAdapter
    let hotkeyMonitor: HotkeyMonitor
    let orchestrator: DictationOrchestrator
    let hudPanel: FloatingHUDPanel
    let audioDucker = AudioOutputDucker()
    let changelogStore: ChangelogStore
    let sparkleUpdater: SparkleUpdaterController

    let userDefaults: UserDefaults
    private let selectedModelLock: OSAllocatedUnfairLock<String>
    private let languageLock: OSAllocatedUnfairLock<DictationLanguage>
    private let microphoneUIDLock: OSAllocatedUnfairLock<String?>
    let selectedLLMModelLock: OSAllocatedUnfairLock<String>
    let aiToneLock: OSAllocatedUnfairLock<PostProcessingTone>
    let openAIAPIKeyLock: OSAllocatedUnfairLock<String?>
    private let dictationActiveLock: OSAllocatedUnfairLock<Bool>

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
        llmRuntimeManager: LLMRuntimeManager = LLMRuntimeManager(),
        secretStore: any SecretStoreAdapter = KeychainSecretStore()
    ) {
        self.permissions = permissions; self.userDefaults = userDefaults
        self.modelManager = modelManager; self.llmModelStore = llmModelStore
        self.llmRuntimeManager = llmRuntimeManager; self.secretStore = secretStore

        let startup = AppSettingsStore.loadStartupSettings(from: userDefaults)
        let normalizedKey = Self.loadNormalizedAPIKey(from: secretStore)
        self.launchContext = Self.resolveVersionLaunchContext(userDefaults: userDefaults)
        self.uiLanguage = startup.uiLanguage; self.hotkeyConfig = startup.hotkey
        self.selectedModelID = startup.modelID; self.selectedLanguage = startup.language
        self.selectedMicrophoneUID = startup.selectedMicrophoneUID
        self.recordingSoundsEnabled = startup.recordingSoundsEnabled
        self.hudAnimationStyle = startup.hudAnimationStyle; self.hudPosition = startup.hudPosition
        self.showRecordingTimer = startup.showRecordingTimer
        self.duckAudioWhileDictating = startup.duckAudioWhileDictating
        self.aiTone = startup.aiTone; self.launchAtLoginEnabled = LaunchAtLoginController.isEnabled
        self.availableMicrophones = AudioInputDeviceDiscovery.availableInputDevices()
        self.isEnabled = startup.isEnabled; self.aiSettings = startup.ai
        self.hasStoredOpenAIAPIKey = normalizedKey != nil
        self.helperExecutablePath = LocalLlamaHelperAdapter.defaultHelperURL()?.path

        let modelLock = OSAllocatedUnfairLock(initialState: startup.modelID)
        let langLock = OSAllocatedUnfairLock(initialState: startup.language)
        let micLock = OSAllocatedUnfairLock(initialState: startup.selectedMicrophoneUID)
        let llmLock = OSAllocatedUnfairLock(initialState: startup.ai.selectedLLMModelID)
        let toneLock = OSAllocatedUnfairLock(initialState: startup.aiTone)
        let apiKeyLock = OSAllocatedUnfairLock(initialState: normalizedKey)
        let activeDictationLock = OSAllocatedUnfairLock(initialState: false)
        self.selectedModelLock = modelLock; self.languageLock = langLock
        self.microphoneUIDLock = micLock; self.selectedLLMModelLock = llmLock
        self.aiToneLock = toneLock; self.openAIAPIKeyLock = apiKeyLock
        self.dictationActiveLock = activeDictationLock

        let storeResult = Self.openHistoryStore()
        self.historyStore = storeResult.store; self.storageError = storeResult.error
        self.changelogStore = ChangelogStore()
        self.changelogSnapshot = Self.makeInitialChangelogSnapshot()
        self.sparkleUpdater = SparkleUpdaterController(
            userDefaults: userDefaults, bundleInstallState: launchContext.bundleInstallState,
            isDictationActiveProvider: { activeDictationLock.withLock { $0 } }
        )
        let whisper = Self.makeWhisperAdapter(modelLock: modelLock, modelManager: modelManager)
        let localLlama = Self.makeLocalLlamaAdapter(llmLock: llmLock, toneLock: toneLock, llmModelStore: llmModelStore)
        self.whisperAdapter = whisper; self.localLlamaAdapter = localLlama
        self.hotkeyMonitor = HotkeyMonitor(adapter: CGEventTapAdapter(), config: startup.hotkey)
        let processor = Self.buildPostProcessor(
            settings: startup.ai, localLlamaAdapter: localLlama, apiKeyLock: apiKeyLock
        )
        self.orchestrator = Self.makeOrchestrator(config: OrchestratorWiringConfig(
            whisper: whisper, languageLock: langLock, microphoneUIDLock: micLock,
            postProcessor: processor, mode: startup.ai.mode, historyStore: storeResult.store
        ))
        self.hudPanel = FloatingHUDPanel(); applyInitialHUDPreferences(startup)
        configureHUDCallbacks(); startIfNeeded()
    }
}

extension AppViewModel {
    func applyInitialHUDPreferences(_ startup: StartupAppSettings) {
        hudPanel.uiLanguage = startup.uiLanguage
        hudPanel.animationStyle = startup.hudAnimationStyle
        hudPanel.hudPosition = startup.hudPosition
        hudPanel.showRecordingTimer = startup.showRecordingTimer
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
            viewModel.refreshAvailableMicrophones()
            viewModel.launchAtLoginEnabled = LaunchAtLoginController.isEnabled
            Task { @MainActor [weak viewModel] in
                await viewModel?.refreshDownloadedModels()
                await viewModel?.refreshDownloadedLLMModels()
            }
        }
        appTerminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.shutdown()
            }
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
        cancelOneClickAISetup()
        fileTranscriptionTask?.cancel()
        fileTranscriptionTask = nil
        fileQueueTask?.cancel()
        fileQueueTask = nil
        fileAITask?.cancel()
        fileAITask = nil
        audioDucker.restore()
        aiSyncTask?.cancel()
        aiSyncTask = nil
        orchestratorStateTask?.cancel()
        orchestratorStateTask = nil
        sparkleUpdater.cancelDeferredRelaunch()
        stopActiveWork(hideHUD: true)
        permissionWatchTask?.cancel()
        permissionWatchTask = nil

        whisperAdapter.unloadImmediately()
        Task { [localLlamaAdapter] in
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
}
