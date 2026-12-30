import AppKit
import SmoothSayCore
import SwiftUI

private let hudReviewKeyCodes: Set<UInt16> = [18, 19, 20, 53]

/// Non-activating floating HUD panel that displays live dictation state without
/// ever becoming key or stealing window focus from the active target application.
@MainActor
final class FloatingHUDPanel: NSPanel {
    private enum StateKind: Equatable {
        case idle, recording, transcribing, polishing, awaitingReview, inserting, done, error

        init(_ state: DictationState) {
            switch state {
            case .idle: self = .idle
            case .recording: self = .recording
            case .transcribing: self = .transcribing
            case .polishing: self = .polishing
            case .awaitingReview: self = .awaitingReview
            case .inserting: self = .inserting
            case .done: self = .done
            case .error: self = .error
            }
        }
    }

    var uiLanguage: AppInterfaceLanguage = .systemDefault {
        didSet {
            guard uiLanguage != oldValue, currentState != .idle else { return }
            hostingController.rootView = makeHUDView(for: currentState)
        }
    }

    var animationStyle: HUDAnimationStyle = .classicBars {
        didSet {
            guard animationStyle != oldValue, currentState != .idle else { return }
            hostingController.rootView = makeHUDView(for: currentState)
        }
    }

    var hudPosition: HUDPosition = .bottomCenter {
        didSet {
            guard isVisible else { return }
            if let origin = targetOrigin(for: frame.size) {
                setFrameOrigin(origin)
            }
        }
    }

    var showRecordingTimer: Bool = true {
        didSet {
            if isVisible {
                hostingController.rootView = makeHUDView(for: currentState)
            }
        }
    }
    var recordingStartedAt: Date?

    var onChooseRaw: (@MainActor () -> Void)?
    var onChooseAI: (@MainActor () -> Void)?
    var onChooseTranslate: (@MainActor () -> Void)?
    var onCancel: (@MainActor () -> Void)?

    private var currentState: DictationState = .idle
    private var lastLevelRenderUptime: TimeInterval = 0
    private let reviewTapBox = ReviewTapBox()
    private var localReviewKeyMonitor: Any?
    private var previewDismissTask: Task<Void, Never>?
    private let hostingController: NSHostingController<FloatingHUDView>

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        let hostingController = NSHostingController(rootView: FloatingHUDView(state: .idle))
        hostingController.sizingOptions = []
        hostingController.view.autoresizingMask = [.width, .height]
        self.hostingController = hostingController

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 180, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = hostingController.view
    }

    /// Updates the HUD state and displays the panel on the cursor's screen without stealing focus.
    func show(with state: DictationState) {
        previewDismissTask?.cancel()
        previewDismissTask = nil

        if case .idle = state {
            hide()
            return
        }

        let previousKind = StateKind(currentState)
        let newKind = StateKind(state)
        let textChanged = Self.displayKey(for: currentState) != Self.displayKey(for: state)
        let needsLayout = !isVisible || previousKind != newKind || textChanged

        if !needsLayout, newKind == .recording {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastLevelRenderUptime < 0.05 {
                currentState = state
                return
            }
            lastLevelRenderUptime = now
        }

        currentState = state
        ignoresMouseEvents = newKind != .awaitingReview
        if newKind == .awaitingReview {
            installReviewKeyInterceptorsIfNeeded()
        } else {
            removeReviewKeyInterceptors()
        }
        hostingController.rootView = makeHUDView(for: state)

        if needsLayout {
            applyLayout(animated: isVisible)
        }

        if !isVisible || needsLayout {
            orderFrontRegardless()
        }
    }

    /// Shows a temporary live preview on screen so users can test HUD placement and animation style.
    func showPreviewOnScreen(duration: TimeInterval = 2.6) {
        guard currentState == .idle else { return }
        previewDismissTask?.cancel()
        recordingStartedAt = Date()
        hostingController.rootView = makeHUDView(for: .recording(level: 0.62, livePreview: ""))
        ignoresMouseEvents = true
        applyLayout(animated: isVisible)
        orderFrontRegardless()

        previewDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self, self.currentState == .idle else { return }
            self.orderOut(nil)
        }
    }

    /// Hides the floating HUD panel without affecting application focus.
    func hide() {
        previewDismissTask?.cancel()
        previewDismissTask = nil
        removeReviewKeyInterceptors()
        ignoresMouseEvents = true
        currentState = .idle
        hostingController.rootView = makeHUDView(for: .idle)
        orderOut(nil)
    }

    private func applyLayout(animated: Bool) {
        let measured = hostingController.sizeThatFits(in: CGSize(width: 440, height: 240))
        let size = NSSize(
            width: min(440, max(124, ceil(measured.width))),
            height: max(40, ceil(measured.height))
        )
        guard let origin = targetOrigin(for: size) else {
            setContentSize(size)
            invalidateShadow()
            return
        }
        let targetRect = NSRect(origin: origin, size: size)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().setFrame(targetRect, display: true)
            } completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.invalidateShadow()
                }
            }
        } else {
            setFrame(targetRect, display: true)
            invalidateShadow()
        }
    }

    private func installReviewKeyInterceptorsIfNeeded() {
        installReviewEventTapIfNeeded()
        installLocalReviewMonitorIfNeeded()
    }

    private func installReviewEventTapIfNeeded() {
        guard reviewTapBox.tap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let panel = Unmanaged<FloatingHUDPanel>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = panel.reviewTapBox.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            guard type == .keyDown,
                  event.flags.isDisjoint(with: [.maskCommand, .maskAlternate, .maskControl, .maskShift]) else {
                return Unmanaged.passUnretained(event)
            }
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            guard hudReviewKeyCodes.contains(keyCode) else { return Unmanaged.passUnretained(event) }
            Task { @MainActor in panel.handleReviewKeyCode(keyCode) }
            return nil
        }

        if let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: userInfo
        ) {
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            reviewTapBox.install(tap: tap, source: source)
        }
    }

    private func installLocalReviewMonitorIfNeeded() {
        guard localReviewKeyMonitor == nil else { return }
        localReviewKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty, hudReviewKeyCodes.contains(event.keyCode) else { return event }
            guard let self, case .awaitingReview = self.currentState else { return event }
            self.handleReviewKeyCode(event.keyCode)
            return nil
        }
    }

    private func handleReviewKeyCode(_ keyCode: UInt16) {
        guard case let .awaitingReview(_, _, _, aiUnavailableReason) = currentState else { return }
        let aiEnabled = aiUnavailableReason == nil
        switch keyCode {
        case 18: onChooseRaw?()                              // 1
        case 19: if aiEnabled { onChooseAI?() }              // 2
        case 20: if aiEnabled { onChooseTranslate?() }       // 3
        case 53: onCancel?()                                 // Esc
        default: break
        }
    }
}

private final class ReviewTapBox: @unchecked Sendable {
    var tap: CFMachPort?
    var source: CFRunLoopSource?

    func install(tap: CFMachPort, source: CFRunLoopSource?) {
        teardown()
        self.tap = tap
        self.source = source
    }

    func teardown() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            self.source = nil
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
    }

    deinit {
        teardown()
    }
}

private extension FloatingHUDPanel {
    func removeReviewKeyInterceptors() {
        reviewTapBox.teardown()
        if let monitor = localReviewKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localReviewKeyMonitor = nil
        }
    }

    func makeHUDView(for state: DictationState) -> FloatingHUDView {
        FloatingHUDView(
            state: state,
            uiLanguage: uiLanguage,
            animationStyle: animationStyle,
            showRecordingTimer: showRecordingTimer,
            recordingStartedAt: recordingStartedAt,
            onChooseRaw: { [weak self] in self?.onChooseRaw?() },
            onChooseAI: { [weak self] in self?.onChooseAI?() },
            onChooseTranslate: { [weak self] in self?.onChooseTranslate?() },
            onCancel: { [weak self] in self?.onCancel?() }
        )
    }

    func targetOrigin(for size: NSSize) -> NSPoint? {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return nil }
        let visible = screen.visibleFrame
        let posX = visible.midX - (size.width / 2)
        let posY: CGFloat = switch hudPosition {
        case .bottomCenter:
            visible.minY + 18
        case .topCenter:
            visible.maxY - size.height - 14
        }
        return NSPoint(x: posX.rounded(), y: posY.rounded())
    }

    static func displayKey(for state: DictationState) -> String? {
        switch state {
        case .idle, .transcribing, .polishing, .inserting:
            return nil
        case let .recording(_, livePreview):
            let trimmed = livePreview.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let .awaitingReview(rawText, aiPreview, isAIPreparing, aiUnavailableReason):
            return "\(rawText)|\(aiPreview ?? "")|\(isAIPreparing)|\(aiUnavailableReason ?? "")"
        case let .done(preview, aiFallbackUsed):
            return "\(preview)|\(aiFallbackUsed)"
        case let .error(error):
            return error.localizedDescription
        }
    }
}
