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

    func syncMonitorState() {
        guard isEnabled else { return }
        if permissions.accessibilityTrusted {
            startHotkeyMonitorIfNeeded()
        } else {
            hasReportedMonitorStartFailure = false
            stopHotkeyMonitor()
        }

        if permissions.allRequiredGranted {
            permissionWatchTask?.cancel()
            permissionWatchTask = nil
        } else {
            startPermissionWatchIfNeeded()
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
                if self.permissions.allRequiredGranted {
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

    func stopActiveWork(hideHUD: Bool) {
        stopHotkeyMonitor()
        rmsStreamTask?.cancel()
        rmsStreamTask = nil
        hudDismissTask?.cancel()
        hudDismissTask = nil
        Task { [audioCapture] in
            await audioCapture.cancelCapture()
        }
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

        do {
            let levelStream = try await audioCapture.startCapture()
            guard !Task.isCancelled, isEnabled else {
                await audioCapture.cancelCapture()
                return
            }
            state = .recording(level: 0)
            hudPanel.show(with: state)
            startRMSStream(levelStream)
        } catch {
            guard !Task.isCancelled, isEnabled else { return }
            let dictationError = (error as? DictationError)
                ?? .audioCaptureFailed(error.localizedDescription)
            presentTransientError(dictationError)
        }
    }

    func ensureMicrophoneAuthorizedForRecording() async -> Bool {
        permissions.refresh()
        if permissions.microphoneAuthorized {
            return true
        }
        if permissions.canPromptMicrophoneDirectly {
            let granted = await permissions.requestMicrophoneAccess()
            guard !Task.isCancelled, isEnabled else { return false }
            if !granted { presentTransientError(.microphonePermissionDenied) }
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
        rmsStreamTask?.cancel()
        rmsStreamTask = nil
        do {
            let buffer = try await audioCapture.stopCapture()
            guard !Task.isCancelled, isEnabled else { return }
            state = .done(preview: String(format: "Recorded %.1fs", buffer.duration))
            hudPanel.show(with: state)
            scheduleHUDDismiss(after: Timing.donePreviewDuration)
        } catch {
            guard !Task.isCancelled, isEnabled else { return }
            let dictationError = (error as? DictationError)
                ?? .audioCaptureFailed(error.localizedDescription)
            presentTransientError(dictationError)
        }
    }

    func cancelRecording() async {
        rmsStreamTask?.cancel()
        rmsStreamTask = nil
        hudDismissTask?.cancel()
        hudDismissTask = nil
        await audioCapture.cancelCapture()
        state = .idle
        hudPanel.hide()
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

extension AppViewModel {
    var hotkeyDisplayName: String {
        switch hotkeyConfig.trigger {
        case .rightOption:
            return "Right Option"
        case .leftOption:
            return "Left Option"
        case .fn:
            return "Fn"
        case let .custom(keyCode, modifiers):
            let modifierNames: [(HotkeyModifiers, String)] = [
                (.control, "Control"), (.option, "Option"),
                (.shift, "Shift"), (.command, "Command"), (.fn, "Fn")
            ]
            let parts = modifierNames.compactMap { modifiers.contains($0.0) ? $0.1 : nil }
            return (parts + ["Key \(keyCode)"]).joined(separator: " + ")
        }
    }

    var statusText: String {
        guard isEnabled else { return "Status: Disabled" }
        switch state {
        case .idle:
            if !permissions.accessibilityTrusted { return "Status: Needs Accessibility" }
            if !permissions.microphoneAuthorized { return "Status: Needs Microphone" }
            return "Status: Ready"
        case .recording: return "Status: Recording…"
        case .transcribing: return "Status: Transcribing…"
        case .polishing: return "Status: Polishing…"
        case .inserting: return "Status: Inserting…"
        case let .done(preview): return "Status: \(preview)"
        case let .error(error): return "Status: Error (\(error.localizedDescription))"
        }
    }

    var menuBarIconName: String {
        guard isEnabled else { return "waveform.slash" }
        switch state {
        case .recording: return "waveform.circle.fill"
        case .error: return "exclamationmark.triangle"
        case .idle, .transcribing, .polishing, .inserting, .done: return "waveform"
        }
    }
}
