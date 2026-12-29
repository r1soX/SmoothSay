import AppKit
import Foundation
import Observation
import os
import SmoothSayCore
import SwiftUI

/// Coordinates global hotkeys, `DictationOrchestrator`, `ModelManager`, permissions,
/// settings persistence, and the non-activating floating HUD.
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
            Task { [whisperAdapter] in
                await whisperAdapter.unload()
            }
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

    var downloadedModelIDs: Set<String> = []
    var downloadProgressByModelID: [String: Double] = [:]
    var downloadTasks: [String: Task<Void, Never>] = [:]
    var downloadTaskTokens: [String: UUID] = [:]
    var modelActionError: String?

    let modelManager: ModelManager
    let whisperAdapter: WhisperCppAdapter
    let hotkeyMonitor: HotkeyMonitor
    let orchestrator: DictationOrchestrator
    let hudPanel: FloatingHUDPanel

    private let userDefaults: UserDefaults
    private let selectedModelLock: OSAllocatedUnfairLock<String>
    private let languageLock: OSAllocatedUnfairLock<DictationLanguage>

    private var isStarted = false
    private var hasCheckedInitialSetup = false
    var isMonitorRunning = false
    var hasReportedMonitorStartFailure = false
    var hotkeyEventsTask: Task<Void, Never>?
    var orchestratorStateTask: Task<Void, Never>?
    var hudDismissTask: Task<Void, Never>?
    var permissionWatchTask: Task<Void, Never>?
    private var appActivationObserver: NSObjectProtocol?
    private var appTerminationObserver: NSObjectProtocol?

    init(
        permissions: PermissionsMonitor = PermissionsMonitor(),
        userDefaults: UserDefaults = .standard,
        modelManager: ModelManager = ModelManager()
    ) {
        self.permissions = permissions
        self.userDefaults = userDefaults
        self.modelManager = modelManager

        let initialHotkey = AppSettingsStore.loadHotkeyConfig(from: userDefaults)
        let initialModelID = AppSettingsStore.loadSelectedModelID(from: userDefaults)
        let initialLanguage = AppSettingsStore.loadLanguage(from: userDefaults)
        let initialEnabled = AppSettingsStore.loadIsEnabled(from: userDefaults)

        self.hotkeyConfig = initialHotkey
        self.selectedModelID = initialModelID
        self.selectedLanguage = initialLanguage
        self.isEnabled = initialEnabled

        let modelLock = OSAllocatedUnfairLock(initialState: initialModelID)
        let langLock = OSAllocatedUnfairLock(initialState: initialLanguage)
        self.selectedModelLock = modelLock
        self.languageLock = langLock

        let audioCapture = AudioCapture(adapter: AVAudioEngineAdapter())
        let whisperAdapter = WhisperCppAdapter(modelURLProvider: {
            let preferredID = modelLock.withLock { $0 }
            if let preferred = WhisperModelDescriptor.catalog.first(where: { $0.id == preferredID }),
               await modelManager.isDownloaded(preferred) {
                return await modelManager.localURL(for: preferred)
            }
            if let fallback = await modelManager.downloadedModels().first {
                return await modelManager.localURL(for: fallback)
            }
            return nil
        })

        self.whisperAdapter = whisperAdapter
        self.hotkeyMonitor = HotkeyMonitor(adapter: CGEventTapAdapter(), config: initialHotkey)
        self.orchestrator = DictationOrchestrator(
            audioCapture: audioCapture,
            primarySTT: whisperAdapter,
            textInjector: SystemTextInjector(),
            contextProvider: {
                STTContext(languageHint: langLock.withLock { $0.sttLanguageHint })
            }
        )
        self.hudPanel = FloatingHUDPanel()
        startIfNeeded()
    }

    /// Starts permission observation, orchestrator state forwarding, and global hotkey monitoring.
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
            Task { @MainActor [weak viewModel] in
                await viewModel?.refreshDownloadedModels()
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

    /// Activates the app and opens the main SmoothSay window, optionally focusing a specific tab.
    func openMainWindow(tab: MainWindowTab? = nil, using openWindow: OpenWindowAction) {
        if let tab {
            selectedTab = tab
        }
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: Self.mainWindowID)
    }

    /// Marks a pending automatic window-open trigger as handled.
    func consumeAutoOpenRequest() {
        shouldAutoOpenMainWindow = false
    }

    /// Refreshes permissions and triggers microphone access request or opens Settings.
    func resolveMicrophonePermission() async {
        permissions.refresh()
        if permissions.canPromptMicrophoneDirectly {
            let granted = await permissions.requestMicrophoneAccess()
            if !granted { permissions.openMicrophoneSettings() }
        } else if !permissions.microphoneAuthorized {
            permissions.openMicrophoneSettings()
        }
        syncMonitorState()
    }

    /// Triggers the native macOS Accessibility prompt and refreshes monitor state.
    func requestAccessibilityAccess() {
        permissions.requestAccessibilityPrompt()
        syncMonitorState()
    }

    /// Refreshes permissions and ensures hotkey monitoring reflects current trust state.
    func refreshPermissionsAndSyncMonitor() {
        permissions.refresh()
        syncMonitorState()
    }

    /// Cancels all active tasks, stops capture/orchestrator/hotkey monitoring, and hides the HUD.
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
        orchestratorStateTask?.cancel()
        orchestratorStateTask = nil
        stopActiveWork(hideHUD: true)
        permissionWatchTask?.cancel()
        permissionWatchTask = nil

        Task { [whisperAdapter] in
            await whisperAdapter.unload()
        }
    }

    private func performInitialSetupCheck() async {
        await refreshDownloadedModels()
        guard !hasCheckedInitialSetup else { return }
        hasCheckedInitialSetup = true

        if !permissions.allRequiredGranted {
            selectedTab = .permissions
            shouldAutoOpenMainWindow = true
        } else if downloadedModelIDs.isEmpty {
            selectedTab = .models
            shouldAutoOpenMainWindow = true
        }
    }

    private func observeNotification(
        _ name: Notification.Name,
        handler: @escaping @MainActor (AppViewModel) -> Void
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: name,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                handler(self)
            }
        }
    }
}
