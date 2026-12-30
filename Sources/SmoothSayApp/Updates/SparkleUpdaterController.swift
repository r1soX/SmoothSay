import AppKit
import Foundation
import Observation
import os
import SmoothSayCore
import Sparkle

/// Coordinates Sparkle 2 automatic updates, release channels (`stable` / `beta`),
/// safe local dev-build fallback when `SUPublicEDKey` is missing, and relaunch deferral
/// while dictation is active.
@MainActor
@Observable
final class SparkleUpdaterController {
    private(set) var isConfiguredForUpdates: Bool
    private(set) var bundleInstallState: AppBundleInstallState
    private(set) var hasDeferredRelaunch = false
    private(set) var statusMessage: String?

    var automaticallyChecksForUpdates: Bool {
        didSet {
            guard automaticallyChecksForUpdates != oldValue else { return }
            AppSettingsStore.saveAutomaticallyChecksForUpdates(automaticallyChecksForUpdates, to: userDefaults)
            updaterController?.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    var channel: UpdateChannel {
        didSet {
            guard channel != oldValue else { return }
            AppSettingsStore.saveUpdateChannel(channel, to: userDefaults)
            delegateBridge.setChannel(channel)
        }
    }

    var isTranslocatedOrReadOnly: Bool {
        if case .translocatedOrReadOnly = bundleInstallState {
            return true
        }
        return false
    }

    var isUpdateCheckAvailable: Bool {
        isConfiguredForUpdates && !isTranslocatedOrReadOnly && updaterController != nil
    }

    private let userDefaults: UserDefaults
    private let delegateBridge: UpdaterDelegateBridge
    private var updaterController: SPUStandardUpdaterController?
    private let isDictationActiveProvider: @MainActor () -> Bool
    private var pendingRelaunchHandler: (() -> Void)?

    init(
        userDefaults: UserDefaults = .standard,
        bundle: Bundle = .main,
        bundleInstallState: AppBundleInstallState = AppBundleLocationInspector.inspect(),
        isDictationActiveProvider: @escaping @MainActor () -> Bool
    ) {
        self.userDefaults = userDefaults
        self.bundleInstallState = bundleInstallState
        self.isDictationActiveProvider = isDictationActiveProvider

        let initialChannel = AppSettingsStore.loadUpdateChannel(from: userDefaults)
        let initialAutoCheck = AppSettingsStore.loadAutomaticallyChecksForUpdates(from: userDefaults)
        self.channel = initialChannel
        self.automaticallyChecksForUpdates = initialAutoCheck

        let bridge = UpdaterDelegateBridge(initialChannel: initialChannel)
        self.delegateBridge = bridge

        let rawPublicKey = bundle.infoDictionary?["SUPublicEDKey"] as? String
        let hasPublicKey = !(rawPublicKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        self.isConfiguredForUpdates = hasPublicKey

        bridge.onShouldPostponeRelaunch = { [weak self] installHandler in
            self?.handleShouldPostponeRelaunch(untilInvoking: installHandler) ?? false
        }

        if !hasPublicKey {
            self.updaterController = nil
            self.statusMessage =
                "Auto-updates are inactive in this local build (no Sparkle SUPublicEDKey configured)."
        } else if case .translocatedOrReadOnly = bundleInstallState {
            self.updaterController = nil
            self.statusMessage =
                "Auto-updates are disabled while running from a read-only or translocated location. " +
                "Move SmoothSay.app to /Applications first."
        } else {
            let controller = SPUStandardUpdaterController(
                startingUpdater: false,
                updaterDelegate: bridge,
                userDriverDelegate: nil
            )
            controller.updater.automaticallyChecksForUpdates = initialAutoCheck
            controller.startUpdater()
            self.updaterController = controller
        }
    }

    /// Triggers a user-initiated Sparkle update check when configured and writable.
    func checkForUpdates() {
        guard !isTranslocatedOrReadOnly else {
            statusMessage =
                "Move SmoothSay.app to /Applications before checking for updates."
            return
        }
        guard isConfiguredForUpdates, let updaterController else {
            statusMessage =
                "Auto-updates are inactive in this local build (no Sparkle SUPublicEDKey configured)."
            return
        }
        NSApp.activate()
        updaterController.checkForUpdates(nil)
    }

    private static let deferredRelaunchStatusMessage =
        "Update ready to install — relaunch will continue once dictation finishes."

    /// Cancels any deferred Sparkle relaunch without invoking `installHandler()`.
    func cancelDeferredRelaunch() {
        _ = takeDeferredRelaunchHandler()
    }

    /// Notifies the updater that dictation activity changed; flushes any postponed relaunch
    /// as soon as dictation is no longer active.
    func notifyDictationActivityChanged(isActive: Bool) {
        guard !isActive, let installHandler = takeDeferredRelaunchHandler() else {
            return
        }
        installHandler()
    }

    private func takeDeferredRelaunchHandler() -> (() -> Void)? {
        guard pendingRelaunchHandler != nil || hasDeferredRelaunch else {
            return nil
        }
        let installHandler = pendingRelaunchHandler
        pendingRelaunchHandler = nil
        hasDeferredRelaunch = false
        if statusMessage == Self.deferredRelaunchStatusMessage
            || (!isTranslocatedOrReadOnly && isConfiguredForUpdates) {
            statusMessage = nil
        }
        return installHandler
    }

    private func handleShouldPostponeRelaunch(untilInvoking installHandler: @escaping () -> Void) -> Bool {
        guard isDictationActiveProvider() else {
            return false
        }
        pendingRelaunchHandler = installHandler
        hasDeferredRelaunch = true
        statusMessage = Self.deferredRelaunchStatusMessage
        return true
    }
}

private final class UpdaterDelegateBridge: NSObject, SPUUpdaterDelegate, @unchecked Sendable {
    private let channelLock: OSAllocatedUnfairLock<UpdateChannel>
    var onShouldPostponeRelaunch: (@MainActor (@escaping () -> Void) -> Bool)?

    init(initialChannel: UpdateChannel) {
        self.channelLock = OSAllocatedUnfairLock(initialState: initialChannel)
        super.init()
    }

    func setChannel(_ channel: UpdateChannel) {
        channelLock.withLock { $0 = channel }
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        let activeChannel = channelLock.withLock { $0 }
        return activeChannel == .beta ? Set(["beta"]) : []
    }

    func updater(
        _ updater: SPUUpdater,
        shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                onShouldPostponeRelaunch?(installHandler) ?? false
            }
        }
        return false
    }
}
