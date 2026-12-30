import AppKit
import Foundation
import SmoothSayCore
import SwiftUI

extension AppViewModel {
    enum Timing {
        static let donePreviewDuration: Duration = .milliseconds(1_400)
        static let errorPreviewDuration: Duration = .milliseconds(2_800)
        static let permissionPollInterval: Duration = .milliseconds(1_500)
    }

    var didUpdateVersion: Bool { launchContext.didUpdateVersion }
    var previousShortVersion: String? { launchContext.previousShortVersion }
    var currentShortVersion: String { launchContext.currentShortVersion }
    var bundleInstallState: AppBundleInstallState { launchContext.bundleInstallState }

    var isDatabaseReadOnlyDowngrade: Bool {
        historyStore?.isReadOnlyDowngrade ?? false
    }

    func applyInitialHUDPreferences(_ startup: StartupAppSettings) {
        hudPanel.uiLanguage = startup.uiLanguage
        hudPanel.animationStyle = startup.hudAnimationStyle
        hudPanel.hudPosition = startup.hudPosition
        hudPanel.showRecordingTimer = startup.showRecordingTimer
    }

    func persistHUDAndAudioSettings() {
        AppSettingsStore.saveRecordingSoundsEnabled(recordingSoundsEnabled, to: userDefaults)
        AppSettingsStore.saveHUDAnimationStyle(hudAnimationStyle, to: userDefaults)
        AppSettingsStore.saveHUDPosition(hudPosition, to: userDefaults)
        AppSettingsStore.saveShowRecordingTimer(showRecordingTimer, to: userDefaults)
        AppSettingsStore.saveDuckAudioWhileDictating(duckAudioWhileDictating, to: userDefaults)
        hudPanel.animationStyle = hudAnimationStyle
        hudPanel.hudPosition = hudPosition
        hudPanel.showRecordingTimer = showRecordingTimer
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
        fileTranscriptionTask?.cancel(); fileTranscriptionTask = nil
        fileQueueTask?.cancel(); fileQueueTask = nil
        fileAITask?.cancel(); fileAITask = nil
        meetingRecorder.cancel()
        isRecordingMeeting = false
        watchFolderMonitor.stop()
        audioDucker.restore()
        aiSyncTask?.cancel(); aiSyncTask = nil
        orchestratorStateTask?.cancel(); orchestratorStateTask = nil
        sparkleUpdater.cancelDeferredRelaunch()
        stopActiveWork(hideHUD: true)
        permissionWatchTask?.cancel(); permissionWatchTask = nil

        localSTTAdapter.unloadImmediately()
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
