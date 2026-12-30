import AppKit
import Foundation
import SmoothSayCore

extension AppViewModel {
    func configureHUDCallbacks() {
        hudPanel.onChooseRaw = { [weak self] in
            Task { @MainActor [weak self] in await self?.chooseRawFromHUD() }
        }
        hudPanel.onChooseAI = { [weak self] in
            Task { @MainActor [weak self] in await self?.chooseAIFromHUD() }
        }
        hudPanel.onChooseTranslate = { [weak self] in
            Task { @MainActor [weak self] in await self?.chooseTranslateFromHUD() }
        }
        hudPanel.onCancel = { [weak self] in
            Task { @MainActor [weak self] in await self?.cancelFromHUD() }
        }
    }

    func observeNotification(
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

    func requestAccessibilityAccess() {
        permissions.requestAccessibilityPrompt()
        syncMonitorState()
    }

    func refreshPermissionsAndSyncMonitor() {
        permissions.refresh()
        syncMonitorState()
    }

    func performInitialSetupCheck() async {
        permissions.refresh()
        await refreshDownloadedModels()
        await refreshDownloadedLLMModels()
        await refreshDictionaryAndHistory()
        await loadCachedChangelog()
        refreshHelperStatus()
        guard markInitialSetupCompleted() else { return }

        if didUpdateVersion {
            if !permissions.allRequiredGranted {
                isShowingPermissionsSheet = true
                requestAutoOpenMainWindow(on: .overview)
            } else {
                requestAutoOpenMainWindow(on: .updatesAndChangelog)
            }
            await refreshChangelog()
            return
        }

        if !permissions.allRequiredGranted {
            isShowingPermissionsSheet = true
            requestAutoOpenMainWindow(on: .overview)
        } else if downloadedModelIDs.isEmpty {
            requestAutoOpenMainWindow(on: .models)
        } else if case .translocatedOrReadOnly = bundleInstallState {
            requestAutoOpenMainWindow(on: .overview)
        }
    }

    func handleEnabledChange() {
        hasReportedMonitorStartFailure = false
        if isEnabled {
            refreshPermissionsAndSyncMonitor()
        } else {
            stopActiveWork(hideHUD: true)
            permissionWatchTask?.cancel()
            permissionWatchTask = nil
            state = .idle
        }
    }

    private var shouldWatchPermissions: Bool {
        !permissions.allRequiredGranted || (permissions.accessibilityTrusted && !isMonitorRunning)
    }

    func syncMonitorState() {
        guard isEnabled else { return }
        if permissions.accessibilityTrusted {
            startHotkeyMonitorIfNeeded()
        } else {
            hasReportedMonitorStartFailure = false
            stopHotkeyMonitor()
        }

        if shouldWatchPermissions {
            startPermissionWatchIfNeeded()
        } else {
            permissionWatchTask?.cancel()
            permissionWatchTask = nil
        }
    }

    func startPermissionWatchIfNeeded() {
        guard permissionWatchTask == nil else { return }
        permissionWatchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Timing.permissionPollInterval)
                guard !Task.isCancelled, let self else { break }
                self.permissions.refresh()
                self.syncMonitorState()
                if !self.shouldWatchPermissions {
                    break
                }
            }
            if let self {
                self.permissionWatchTask = nil
            }
        }
    }

    func startHotkeyMonitorIfNeeded() {
        guard isEnabled, !isMonitorRunning else { return }
        do {
            try hotkeyMonitor.start()
            isMonitorRunning = true
            hasReportedMonitorStartFailure = false
            let stream = hotkeyMonitor.events
            hotkeyEventsTask?.cancel()
            hotkeyEventsTask = Task { @MainActor [weak self] in
                for await action in stream {
                    guard !Task.isCancelled, let self else { break }
                    await self.handleHotkeyAction(action)
                }
            }
        } catch {
            isMonitorRunning = false
            if !hasReportedMonitorStartFailure {
                hasReportedMonitorStartFailure = true
                presentTransientError(.accessibilityPermissionDenied)
            }
        }
    }

    func stopHotkeyMonitor() {
        hotkeyEventsTask?.cancel()
        hotkeyEventsTask = nil
        if isMonitorRunning {
            hotkeyMonitor.stop()
            isMonitorRunning = false
        }
    }

    func stopActiveWork(hideHUD: Bool) {
        stopHotkeyMonitor()
        audioDucker.restore()
        hudDismissTask?.cancel()
        hudDismissTask = nil
        Task { [orchestrator] in
            await orchestrator.cancel()
        }
        state = .idle
        if hideHUD {
            hudPanel.hide()
        }
    }

    func handleHotkeyAction(_ action: HotkeyAction) async {
        guard isEnabled else { return }

        switch action {
        case .holdStart:
            guard !state.isActive else { return }
            await preflightAndDispatch(.holdStart)
        case .doubleTapToggle:
            if state.isActive {
                await orchestrator.handle(.doubleTapToggle)
            } else {
                await preflightAndDispatch(.doubleTapToggle)
            }
        case .holdEnd:
            await orchestrator.handle(.holdEnd)
        case .cancel:
            if !state.isActive, state != .idle {
                hudDismissTask?.cancel()
                hudDismissTask = nil
                state = .idle
                hudPanel.hide()
            }
            await orchestrator.handle(.cancel)
        }
    }

    func chooseRawFromHUD() async {
        await orchestrator.chooseRaw()
    }

    func chooseAIFromHUD() async {
        await orchestrator.chooseAI()
    }

    func chooseTranslateFromHUD() async {
        await orchestrator.chooseTranslate()
    }

    func cancelFromHUD() async {
        await orchestrator.cancel()
    }

    private func preflightAndDispatch(_ action: HotkeyAction) async {
        guard await preflightDictationStart() else { return }
        guard !Task.isCancelled, isEnabled else { return }
        await orchestrator.handle(action)
    }

    func refreshAvailableMicrophones() {
        availableMicrophones = AudioInputDeviceDiscovery.availableInputDevices()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            try LaunchAtLoginController.setEnabled(enabled)
            launchAtLoginEnabled = LaunchAtLoginController.isEnabled || enabled
        } catch {
            launchAtLoginEnabled = LaunchAtLoginController.isEnabled
            launchAtLoginError = error.localizedDescription
        }
    }

    func copyLastDictationToClipboard() {
        guard let text = lastDictatedText, !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Re-polishes or translates the last dictated text offline and places the result on the clipboard.
    func transformLastDictation(translate: Bool) async {
        guard let text = lastDictatedText, !text.isEmpty, isLocalAIReady else { return }
        hudPanel.show(with: .polishing)
        let context = AppContext(bundleIdentifier: nil, appName: "SmoothSay", category: .general)
        let entries = dictionaryEntries
        do {
            let result: String
            if translate {
                let target = TranslationMode.suggestedTarget(for: text)
                result = try await localLlamaAdapter.translate(
                    text, target: target, context: context, dictionary: entries
                )
            } else {
                result = try await localLlamaAdapter.process(
                    text, context: context, dictionary: entries
                )
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(result, forType: .string)
            lastDictatedText = result
            hudPanel.show(with: .done(preview: String(result.prefix(70)), aiFallbackUsed: false))
            scheduleHUDDismiss(after: .seconds(2.2))
        } catch {
            hudPanel.show(with: .error(.postProcessingFailed(error.localizedDescription)))
            scheduleHUDDismiss(after: .seconds(2.8))
        }
    }

    private func handleRecordingTransition(from oldState: DictationState, to newState: DictationState) {
        let wasRecording: Bool = if case .recording = oldState { true } else { false }
        let isRecording: Bool = if case .recording = newState { true } else { false }
        if !wasRecording && isRecording {
            hudPanel.recordingStartedAt = Date()
            if duckAudioWhileDictating {
                audioDucker.duck()
            }
            if recordingSoundsEnabled {
                RecordingSoundPlayer.playStart()
            }
        } else if wasRecording && !isRecording {
            hudPanel.recordingStartedAt = nil
            audioDucker.restore()
            if recordingSoundsEnabled {
                RecordingSoundPlayer.playStop()
            }
        }
    }

    func handleOrchestratorState(_ newState: DictationState) {
        hudDismissTask?.cancel()
        hudDismissTask = nil

        handleRecordingTransition(from: state, to: newState)

        state = newState
        switch newState {
        case .idle:
            hudPanel.hide()
        case .recording, .transcribing, .polishing, .awaitingReview, .inserting:
            hudPanel.show(with: newState)
        case let .done(preview, _):
            if !preview.isEmpty {
                lastDictatedText = preview
            }
            hudPanel.show(with: newState)
            scheduleHUDDismiss(after: Timing.donePreviewDuration)
            Task { @MainActor [weak self] in
                await self?.refreshHistoryEntries()
                if let latest = self?.historyEntries.first?.finalText, !latest.isEmpty {
                    self?.lastDictatedText = latest
                }
            }
        case .error:
            hudPanel.show(with: newState)
            scheduleHUDDismiss(after: Timing.errorPreviewDuration)
        }
    }

    private func preflightDictationStart() async -> Bool {
        hudDismissTask?.cancel()
        hudDismissTask = nil

        guard await ensureMicrophoneAuthorizedForRecording() else {
            return false
        }
        guard await ensureModelAvailableForDictation() else {
            return false
        }
        return true
    }

    private func ensureMicrophoneAuthorizedForRecording() async -> Bool {
        permissions.refresh()
        syncMonitorState()
        if permissions.microphoneAuthorized {
            return true
        }
        if permissions.canPromptMicrophoneDirectly {
            let granted = await permissions.requestMicrophoneAccess()
            guard !Task.isCancelled, isEnabled else { return false }
            syncMonitorState()
            if granted {
                if !state.isActive {
                    state = .idle
                    hudPanel.hide()
                }
            } else {
                presentTransientError(.microphonePermissionDenied)
            }
            return false
        }
        presentTransientError(.microphonePermissionDenied)
        return false
    }

    private func ensureModelAvailableForDictation() async -> Bool {
        await refreshDownloadedModels()
        guard !downloadedModelIDs.isEmpty else {
            presentTransientError(.transcriptionFailed(
                "No Whisper model downloaded. Open SmoothSay → Models to download one."
            ))
            return false
        }
        return true
    }

    func presentTransientError(_ error: DictationError) {
        state = .error(error)
        hudPanel.show(with: state)
        scheduleHUDDismiss(after: Timing.errorPreviewDuration)
    }

    private func scheduleHUDDismiss(after delay: Duration) {
        hudDismissTask?.cancel()
        hudDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.state = .idle
            self.hudPanel.hide()
            self.hudDismissTask = nil
        }
    }
}
