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

    var state: DictationState = .idle {
        didSet {
            let isActive = state.isActive
            dictationActiveLock.withLock { $0 = isActive }
            sparkleUpdater.notifyDictationActivityChanged(isActive: isActive)
        }
    }
    let permissions: PermissionsMonitor

    var selectedTab: MainWindowTab = .overview
    var shouldAutoOpenMainWindow = false
    var isShowingPermissionsSheet = false

    let launchContext: VersionLaunchContext

    var changelogSnapshot: ChangelogSnapshot
    var englishChangelogSnapshot: ChangelogSnapshot = AppViewModel.makeInitialEnglishChangelogSnapshot()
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
            Task { [localSTTAdapter] in await localSTTAdapter.unload() }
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
        didSet { if recordingSoundsEnabled != oldValue { persistHUDAndAudioSettings() } }
    }

    var hudAnimationStyle: HUDAnimationStyle {
        didSet { if hudAnimationStyle != oldValue { persistHUDAndAudioSettings() } }
    }

    var hudPosition: HUDPosition {
        didSet { if hudPosition != oldValue { persistHUDAndAudioSettings() } }
    }

    var showRecordingTimer: Bool {
        didSet { if showRecordingTimer != oldValue { persistHUDAndAudioSettings() } }
    }

    var duckAudioWhileDictating: Bool {
        didSet { if duckAudioWhileDictating != oldValue { persistHUDAndAudioSettings() } }
    }

    var aiTone: PostProcessingTone {
        didSet {
            guard aiTone != oldValue else { return }
            let updatedTone = aiTone
            AppSettingsStore.saveAITone(updatedTone, to: userDefaults)
            aiToneLock.withLock { $0 = updatedTone }
        }
    }

    var translationMode: TranslationMode {
        didSet { if translationMode != oldValue { persistTranslationMode() } }
    }

    var launchAtLoginEnabled = LaunchAtLoginController.isEnabled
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

    var isRecordingMeeting = false
    var meetingStartedAt: Date?
    var meetingIncludeSystemAudio = true
    var meetingCapturedSystemAudio = false
    var meetingError: String?

    var watchFolderPath: String? {
        didSet {
            guard watchFolderPath != oldValue else { return }
            AppSettingsStore.saveWatchFolderPath(watchFolderPath, to: userDefaults)
            syncWatchFolderMonitor()
        }
    }

    var watchFolderEnabled: Bool {
        didSet {
            guard watchFolderEnabled != oldValue else { return }
            AppSettingsStore.saveWatchFolderEnabled(watchFolderEnabled, to: userDefaults)
            syncWatchFolderMonitor()
        }
    }

    var watchFolderExportFormat: TranscriptExportFormat {
        didSet {
            guard watchFolderExportFormat != oldValue else { return }
            AppSettingsStore.saveWatchFolderExportFormat(watchFolderExportFormat, to: userDefaults)
            syncWatchFolderMonitor()
        }
    }

    var dictionaryEntries: [DictionaryEntry] = []
    var historyEntries: [DictationHistoryEntry] = []
    var lastDictatedText: String?
    var storageError: String?

    let modelManager: ModelManager
    let llmModelStore: LLMModelStore
    let llmRuntimeManager: LLMRuntimeManager
    let secretStore: any SecretStoreAdapter
    let historyStore: DictionaryAndHistoryStore?
    let localSTTAdapter: LocalSTTRouter
    let localLlamaAdapter: LocalLlamaHelperAdapter
    let hotkeyMonitor: HotkeyMonitor
    let orchestrator: DictationOrchestrator
    let hudPanel: FloatingHUDPanel
    let audioDucker = AudioOutputDucker()
    let meetingRecorder: MeetingRecorder
    let watchFolderMonitor = WatchFolderMonitor()
    let changelogStore: ChangelogStore
    let englishChangelogStore: ChangelogStore = AppViewModel.makeEnglishChangelogStore()
    let sparkleUpdater: SparkleUpdaterController

    let userDefaults: UserDefaults
    private let selectedModelLock: OSAllocatedUnfairLock<String>
    private let languageLock: OSAllocatedUnfairLock<DictationLanguage>
    private let microphoneUIDLock: OSAllocatedUnfairLock<String?>
    let selectedLLMModelLock: OSAllocatedUnfairLock<String>
    let aiToneLock: OSAllocatedUnfairLock<PostProcessingTone>
    let openAIAPIKeyLock: OSAllocatedUnfairLock<String?>
    private let dictationActiveLock: OSAllocatedUnfairLock<Bool>

    var isStarted = false
    var hasCheckedInitialSetup = false
    var isMonitorRunning = false
    var hasReportedMonitorStartFailure = false
    var hotkeyEventsTask: Task<Void, Never>?
    var orchestratorStateTask: Task<Void, Never>?
    var hudDismissTask: Task<Void, Never>?
    var permissionWatchTask: Task<Void, Never>?
    var aiSyncTask: Task<Void, Never>?
    var appActivationObserver: NSObjectProtocol?
    var appTerminationObserver: NSObjectProtocol?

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
        self.aiTone = startup.aiTone; self.translationMode = startup.translationMode
        self.watchFolderPath = startup.watchFolderPath; self.watchFolderEnabled = startup.watchFolderEnabled
        self.watchFolderExportFormat = startup.watchFolderExportFormat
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
        self.selectedModelLock = modelLock; self.languageLock = langLock; self.microphoneUIDLock = micLock
        self.selectedLLMModelLock = llmLock; self.aiToneLock = toneLock; self.openAIAPIKeyLock = apiKeyLock
        self.dictationActiveLock = activeDictationLock
        let storeResult = Self.openHistoryStore()
        self.historyStore = storeResult.store; self.storageError = storeResult.error
        self.changelogStore = ChangelogStore(); self.changelogSnapshot = Self.makeInitialChangelogSnapshot()
        self.sparkleUpdater = SparkleUpdaterController(
            userDefaults: userDefaults, bundleInstallState: launchContext.bundleInstallState,
            isDictationActiveProvider: { activeDictationLock.withLock { $0 } }
        )
        let localSTT = Self.makeLocalSTTRouter(modelLock: modelLock, modelManager: modelManager)
        let localLlama = Self.makeLocalLlamaAdapter(llmLock: llmLock, toneLock: toneLock, llmModelStore: llmModelStore)
        self.localSTTAdapter = localSTT; self.localLlamaAdapter = localLlama
        self.hotkeyMonitor = HotkeyMonitor(adapter: CGEventTapAdapter(), config: startup.hotkey)
        let proc = Self.buildPostProcessor(settings: startup.ai, localLlamaAdapter: localLlama, apiKeyLock: apiKeyLock)
        self.orchestrator = Self.makeOrchestrator(config: OrchestratorWiringConfig(
            localSTT: localSTT, languageLock: langLock, microphoneUIDLock: micLock,
            postProcessor: proc, mode: startup.ai.mode,
            translationMode: startup.translationMode, historyStore: storeResult.store
        ))
        self.hudPanel = FloatingHUDPanel()
        self.meetingRecorder = MeetingRecorder(inputDeviceUIDProvider: { micLock.withLock { $0 } })
        applyInitialHUDPreferences(startup); configureHUDCallbacks(); startIfNeeded(); syncWatchFolderMonitor()
    }
}
