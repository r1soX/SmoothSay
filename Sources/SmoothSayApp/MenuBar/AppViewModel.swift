import AppKit
import Foundation
import Observation
import SmoothSayCore

/// Coordinates global hotkey events, audio capture, permission monitoring, and
/// the non-activating floating HUD for Phase 1 dictation capture.
@MainActor
@Observable
final class AppViewModel {
    private enum Timing {
        static let donePreviewDuration: Duration = .milliseconds(1_400)
        static let errorPreviewDuration: Duration = .milliseconds(2_400)
        static let permissionPollInterval: Duration = .milliseconds(1_500)
    }

    private(set) var state: DictationState = .idle
    let permissions: PermissionsMonitor
    var hotkeyConfig: HotkeyConfig {
        didSet { hotkeyMonitor.updateBinding(hotkeyConfig) }
    }
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            handleEnabledChange()
        }
    }

    private let hotkeyMonitor: HotkeyMonitor
    private let audioCapture: AudioCapture
    private let hudPanel: FloatingHUDPanel

    private var isStarted = false
    private var isMonitorRunning = false
    private var hasReportedMonitorStartFailure = false
    private var captureSessionID: UInt64 = 0
    private var pendingCancelTask: Task<Void, Never>?
    private var hotkeyEventsTask: Task<Void, Never>?
    private var rmsStreamTask: Task<Void, Never>?
    private var hudDismissTask: Task<Void, Never>?
    private var permissionWatchTask: Task<Void, Never>?
    private var appActivationObserver: NSObjectProtocol?
    private var appTerminationObserver: NSObjectProtocol?

    init(
        permissions: PermissionsMonitor = PermissionsMonitor(),
        hotkeyConfig: HotkeyConfig = HotkeyConfig(),
        isEnabled: Bool = true
    ) {
        self.permissions = permissions
        self.hotkeyConfig = hotkeyConfig
        self.isEnabled = isEnabled
        self.hotkeyMonitor = HotkeyMonitor(adapter: CGEventTapAdapter(), config: hotkeyConfig)
        self.audioCapture = AudioCapture(adapter: AVAudioEngineAdapter())
        self.hudPanel = FloatingHUDPanel()
        startIfNeeded()
    }

    /// Starts permission observation and global hotkey monitoring when enabled.
    func startIfNeeded() {
        guard !isStarted else { return }
        isStarted = true

        appActivationObserver = observeNotification(NSApplication.didBecomeActiveNotification) { viewModel in
            viewModel.refreshPermissionsAndSyncMonitor()
        }
        appTerminationObserver = observeNotification(NSApplication.willTerminateNotification) { viewModel in
            viewModel.shutdown()
        }
        refreshPermissionsAndSyncMonitor()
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

    /// Refreshes permissions and ensures hotkey monitoring reflects current trust state.
    func refreshPermissionsAndSyncMonitor() {
        permissions.refresh()
        syncMonitorState()
    }

    /// Cancels all active tasks, stops capture and hotkey monitoring, and hides the HUD.
    func shutdown() {
        if let observer = appActivationObserver {
            NotificationCenter.default.removeObserver(observer)
            appActivationObserver = nil
        }
        if let observer = appTerminationObserver {
            NotificationCenter.default.removeObserver(observer)
            appTerminationObserver = nil
        }
        stopActiveWork(hideHUD: true)
        permissionWatchTask?.cancel()
        permissionWatchTask = nil
    }
}

private extension AppViewModel {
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

    func clearTransientTasks() {
        rmsStreamTask?.cancel()
        rmsStreamTask = nil
        hudDismissTask?.cancel()
        hudDismissTask = nil
    }

    @discardableResult
    func enqueueCaptureCancel() -> (sessionID: UInt64, task: Task<Void, Never>) {
        captureSessionID &+= 1
        let sessionID = captureSessionID
        let previousCancel = pendingCancelTask
        let cancelTask = Task { [audioCapture] in
            await previousCancel?.value
            await audioCapture.cancelCapture()
        }
        pendingCancelTask = cancelTask
        return (sessionID, cancelTask)
    }

    func stopActiveWork(hideHUD: Bool) {
        stopHotkeyMonitor()
        clearTransientTasks()
        enqueueCaptureCancel()
        state = .idle
        if hideHUD { hudPanel.hide() }
    }

    func handleHotkeyAction(_ action: HotkeyAction) async {
        guard isEnabled else { return }
        switch action {
        case .holdStart:
            guard !state.isActive else { return }
            await beginRecording()
        case .holdEnd:
            guard case .recording = state else { return }
            await finishRecording()
        case .doubleTapToggle:
            if case .recording = state {
                await finishRecording()
            } else if !state.isActive {
                await beginRecording()
            }
        case .cancel:
            await cancelRecording()
        }
    }

    func beginRecording() async {
        hudDismissTask?.cancel()
        hudDismissTask = nil

        guard await ensureMicrophoneAuthorizedForRecording() else {
            return
        }

        await pendingCancelTask?.value
        guard !Task.isCancelled, isEnabled else { return }

        captureSessionID &+= 1
        let sessionID = captureSessionID

        do {
            let levelStream = try await audioCapture.startCapture()
            guard !Task.isCancelled, isEnabled, captureSessionID == sessionID else {
                if captureSessionID == sessionID {
                    await audioCapture.cancelCapture()
                }
                return
            }
            state = .recording(level: 0)
            hudPanel.show(with: state)
            startRMSStream(levelStream)
        } catch {
            guard !Task.isCancelled, isEnabled, captureSessionID == sessionID else { return }
            presentCaptureError(error)
        }
    }

    func ensureMicrophoneAuthorizedForRecording() async -> Bool {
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

    func startRMSStream(_ levelStream: AsyncStream<Float>) {
        rmsStreamTask?.cancel()
        rmsStreamTask = Task { @MainActor [weak self] in
            for await level in levelStream {
                guard !Task.isCancelled, let self else { break }
                if case .recording = self.state {
                    self.state = .recording(level: level)
                    self.hudPanel.show(with: self.state)
                }
            }
        }
    }

    func finishRecording() async {
        let sessionID = captureSessionID
        rmsStreamTask?.cancel()
        rmsStreamTask = nil
        do {
            let buffer = try await audioCapture.stopCapture()
            guard !Task.isCancelled, isEnabled, captureSessionID == sessionID else { return }
            state = .done(preview: String(format: "Recorded %.1fs", buffer.duration))
            hudPanel.show(with: state)
            scheduleHUDDismiss(after: Timing.donePreviewDuration)
        } catch {
            guard !Task.isCancelled, isEnabled, captureSessionID == sessionID else { return }
            presentCaptureError(error)
        }
    }

    func cancelRecording() async {
        clearTransientTasks()
        let (sessionID, cancelTask) = enqueueCaptureCancel()
        await cancelTask.value
        guard !Task.isCancelled, isEnabled, captureSessionID == sessionID else { return }
        state = .idle
        hudPanel.hide()
    }

    func presentCaptureError(_ error: Error) {
        let dictationError = (error as? DictationError)
            ?? .audioCaptureFailed(error.localizedDescription)
        presentTransientError(dictationError)
    }

    func presentTransientError(_ error: DictationError) {
        state = .error(error)
        hudPanel.show(with: state)
        scheduleHUDDismiss(after: Timing.errorPreviewDuration)
    }

    func scheduleHUDDismiss(after delay: Duration) {
        hudDismissTask?.cancel()
        hudDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.state = .idle
            self.hudPanel.hide()
            self.hudDismissTask = nil
        }
    }

    func observeNotification(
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
