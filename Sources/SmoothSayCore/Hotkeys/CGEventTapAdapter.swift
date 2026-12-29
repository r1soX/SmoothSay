import CoreGraphics
import Foundation
import os

private enum KeyCode {
    static let escape: UInt16 = 53
    static let leftOption: UInt16 = 58
    static let rightOption: UInt16 = 61
    static let function: UInt16 = 63
}

private let relevantModifierMask: CGEventFlags = [
    .maskCommand,
    .maskAlternate,
    .maskControl,
    .maskShift,
    .maskSecondaryFn
]

private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

private struct RawCGEventData: Sendable {
    let type: CGEventType
    let keyCode: UInt16
    let flags: CGEventFlags
    let isAutoRepeat: Bool
}

private struct TapContextState: Sendable {
    var config: HotkeyConfig
    var onEvent: (@Sendable (RawKeyEvent) -> Void)?
    var tap: UncheckedSendableBox<CFMachPort>?
    var runLoopSource: UncheckedSendableBox<CFRunLoopSource>?
    var runLoop: UncheckedSendableBox<CFRunLoop>?
    var isStopped = false
    var isTriggerDown = false
    var previousFlags: CGEventFlags = []
}

private enum CGEventTranslator {
    private static let modifierMapping: [(HotkeyModifiers, CGEventFlags)] = [
        (.command, .maskCommand),
        (.option, .maskAlternate),
        (.control, .maskControl),
        (.shift, .maskShift),
        (.fn, .maskSecondaryFn)
    ]

    static func translate(_ data: RawCGEventData, state: inout TapContextState) -> RawKeyEventKind? {
        let modifierSpec: (UInt16, CGEventFlags)
        switch state.config.trigger {
        case .rightOption:
            modifierSpec = (KeyCode.rightOption, .maskAlternate)
        case .leftOption:
            modifierSpec = (KeyCode.leftOption, .maskAlternate)
        case .fn:
            modifierSpec = (KeyCode.function, .maskSecondaryFn)
        case let .custom(expectedKeyCode, expectedModifiers):
            return translateCustom(
                expectedKeyCode: expectedKeyCode,
                expectedFlags: cgEventFlags(from: expectedModifiers),
                data: data,
                state: &state
            )
        }
        return translateModifier(
            expectedKeyCode: modifierSpec.0,
            expectedFlag: modifierSpec.1,
            data: data,
            state: &state
        )
    }

    private static func translateModifier(
        expectedKeyCode: UInt16,
        expectedFlag: CGEventFlags,
        data: RawCGEventData,
        state: inout TapContextState
    ) -> RawKeyEventKind? {
        switch data.type {
        case .flagsChanged:
            let currentRelevant = data.flags.intersection(relevantModifierMask)
            let previousRelevant = state.previousFlags.intersection(relevantModifierMask)
            state.previousFlags = data.flags

            if data.keyCode == expectedKeyCode {
                let disallowed = relevantModifierMask.subtracting(expectedFlag)
                if currentRelevant.contains(expectedFlag) && !state.isTriggerDown {
                    if currentRelevant.isDisjoint(with: disallowed) {
                        state.isTriggerDown = true
                        return .triggerDown
                    }
                    return .otherKeyDown
                }
                if !currentRelevant.contains(expectedFlag) && state.isTriggerDown {
                    state.isTriggerDown = false
                    return .triggerUp
                }
                return nil
            }

            let addedModifiers = currentRelevant.subtracting(previousRelevant)
            return state.isTriggerDown && !addedModifiers.isEmpty ? .otherKeyDown : nil

        case .keyDown:
            guard !data.isAutoRepeat else { return nil }
            return data.keyCode == KeyCode.escape ? .escapeDown : .otherKeyDown

        default:
            return nil
        }
    }

    private static func translateCustom(
        expectedKeyCode: UInt16,
        expectedFlags: CGEventFlags,
        data: RawCGEventData,
        state: inout TapContextState
    ) -> RawKeyEventKind? {
        switch data.type {
        case .keyDown:
            guard !data.isAutoRepeat else { return nil }
            let currentRelevant = data.flags.intersection(relevantModifierMask)
            if data.keyCode == expectedKeyCode && currentRelevant == expectedFlags {
                if !state.isTriggerDown {
                    state.isTriggerDown = true
                    return .triggerDown
                }
                return nil
            }
            return data.keyCode == KeyCode.escape ? .escapeDown : .otherKeyDown

        case .keyUp:
            if data.keyCode == expectedKeyCode && state.isTriggerDown {
                state.isTriggerDown = false
                return .triggerUp
            }
            return nil

        case .flagsChanged:
            let currentRelevant = data.flags.intersection(relevantModifierMask)
            let previousRelevant = state.previousFlags.intersection(relevantModifierMask)
            state.previousFlags = data.flags

            if state.isTriggerDown && !currentRelevant.contains(expectedFlags) {
                state.isTriggerDown = false
                return .triggerUp
            }
            let addedModifiers = currentRelevant.subtracting(previousRelevant)
            return state.isTriggerDown && !addedModifiers.isEmpty ? .otherKeyDown : nil

        default:
            return nil
        }
    }

    private static func cgEventFlags(from modifiers: HotkeyModifiers) -> CGEventFlags {
        modifierMapping.reduce(into: CGEventFlags()) { flags, entry in
            if modifiers.contains(entry.0) { flags.insert(entry.1) }
        }
    }
}

private final class TapContext: @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<TapContextState>

    init(config: HotkeyConfig, onEvent: @escaping @Sendable (RawKeyEvent) -> Void) {
        self.lock = OSAllocatedUnfairLock(
            initialState: TapContextState(config: config, onEvent: onEvent)
        )
    }

    var machPort: UncheckedSendableBox<CFMachPort>? { lock.withLock { $0.tap } }
    var source: UncheckedSendableBox<CFRunLoopSource>? { lock.withLock { $0.runLoopSource } }
    var isStopped: Bool { lock.withLock { $0.isStopped } }

    func attach(tap: CFMachPort, runLoopSource: CFRunLoopSource) {
        let tapBox = UncheckedSendableBox(value: tap)
        let sourceBox = UncheckedSendableBox(value: runLoopSource)
        lock.withLock { state in
            state.tap = tapBox
            state.runLoopSource = sourceBox
        }
    }

    func attach(runLoop: CFRunLoop) -> Bool {
        let box = UncheckedSendableBox(value: runLoop)
        return lock.withLock { state in
            guard !state.isStopped else {
                return false
            }
            state.runLoop = box
            return true
        }
    }

    func enableTapIfActive() {
        let port = lock.withLock { state -> UncheckedSendableBox<CFMachPort>? in
            guard !state.isStopped else {
                return nil
            }
            return state.tap
        }
        if let port = port?.value {
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    func updateConfig(_ config: HotkeyConfig) {
        lock.withLock { state in
            let triggerChanged = state.config.trigger != config.trigger
            state.config = config
            if triggerChanged {
                state.isTriggerDown = false
                state.previousFlags = []
            }
        }
    }

    func invalidate() {
        let refs = lock.withLock { state -> (
            tap: UncheckedSendableBox<CFMachPort>?,
            runLoop: UncheckedSendableBox<CFRunLoop>?
        ) in
            state.isStopped = true
            state.onEvent = nil
            state.isTriggerDown = false
            return (state.tap, state.runLoop)
        }
        if let tap = refs.tap?.value {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoop = refs.runLoop?.value {
            CFRunLoopStop(runLoop)
        }
    }

    func handleEvent(type: CGEventType, event: CGEvent) {
        let timestamp = event.timestamp > 0
            ? TimeInterval(event.timestamp) / 1_000_000_000.0
            : ProcessInfo.processInfo.systemUptime

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let recovery = lock.withLock { state -> (
                tap: UncheckedSendableBox<CFMachPort>?,
                handler: (@Sendable (RawKeyEvent) -> Void)?
            ) in
                guard !state.isStopped else { return (nil, nil) }
                state.isTriggerDown = false
                state.previousFlags = []
                return (state.tap, state.onEvent)
            }
            if let tap = recovery.tap?.value {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            recovery.handler?(RawKeyEvent(kind: .tapReset, timestamp: timestamp))
            return
        }

        let data = RawCGEventData(
            type: type,
            keyCode: UInt16(event.getIntegerValueField(.keyboardEventKeycode)),
            flags: event.flags,
            isAutoRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        )

        let emission = lock.withLock { state -> (
            kind: RawKeyEventKind?,
            handler: (@Sendable (RawKeyEvent) -> Void)?
        ) in
            guard !state.isStopped, let handler = state.onEvent else { return (nil, nil) }
            return (CGEventTranslator.translate(data, state: &state), handler)
        }

        if let kind = emission.kind {
            emission.handler?(RawKeyEvent(kind: kind, timestamp: timestamp))
        }
    }
}

private let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let context = Unmanaged<TapContext>.fromOpaque(userInfo).takeUnretainedValue()
    context.handleEvent(type: type, event: event)
    return Unmanaged.passUnretained(event)
}

private struct UnmanagedTapContextBox: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer
}

/// macOS `CGEventTap` implementation of ``KeyEventSourceAdapter``.
///
/// Runs a dedicated `CFRunLoop` thread so global hotkeys work reliably regardless
/// of caller thread, and automatically re-enables the tap if macOS disables it
/// via `.tapDisabledByTimeout` or `.tapDisabledByUserInput`.
public final class CGEventTapAdapter: KeyEventSourceAdapter {
    private let activeContext = OSAllocatedUnfairLock<TapContext?>(initialState: nil)

    public init() {}
    deinit { stop() }

    public func start(config: HotkeyConfig, onEvent: @escaping @Sendable (RawKeyEvent) -> Void) throws {
        stop()
        let context = TapContext(config: config, onEvent: onEvent)
        let retainedPointer = Unmanaged.passRetained(context).toOpaque()
        let eventMask = CGEventMask(
            (1 << CGEventType.keyDown.rawValue)
                | (1 << CGEventType.keyUp.rawValue)
                | (1 << CGEventType.flagsChanged.rawValue)
        )

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: eventTapCallback,
            userInfo: retainedPointer
        ) else {
            Unmanaged<TapContext>.fromOpaque(retainedPointer).release()
            throw DictationError.accessibilityPermissionDenied
        }

        guard let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            Unmanaged<TapContext>.fromOpaque(retainedPointer).release()
            throw DictationError.accessibilityPermissionDenied
        }

        context.attach(tap: tap, runLoopSource: runLoopSource)
        activeContext.withLock { $0 = context }
        spawnRunLoopThread(context: context, retainedPointer: retainedPointer)
    }

    public func stop() {
        let context = activeContext.withLock { state -> TapContext? in
            let current = state
            state = nil
            return current
        }
        context?.invalidate()
    }

    public func updateConfig(_ config: HotkeyConfig) {
        activeContext.withLock { $0 }?.updateConfig(config)
    }

    private func spawnRunLoopThread(context: TapContext, retainedPointer: UnsafeMutableRawPointer) {
        let contextBox = UnmanagedTapContextBox(pointer: retainedPointer)
        let readySemaphore = DispatchSemaphore(value: 0)
        let thread = Thread {
            guard let runLoop = CFRunLoopGetCurrent(), context.attach(runLoop: runLoop) else {
                Self.cleanupResources(context: context, runLoop: nil, retainedPointer: contextBox.pointer)
                readySemaphore.signal()
                return
            }

            if let source = context.source?.value { CFRunLoopAddSource(runLoop, source, .commonModes) }
            context.enableTapIfActive()

            let runLoopBox = UncheckedSendableBox(value: runLoop)
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
                readySemaphore.signal()
                if context.isStopped { CFRunLoopStop(runLoopBox.value) }
            }

            CFRunLoopRun()
            Self.cleanupResources(context: context, runLoop: runLoop, retainedPointer: contextBox.pointer)
        }
        thread.name = "com.smoothsay.hotkey-event-tap"
        thread.qualityOfService = QualityOfService.userInteractive
        thread.start()
        readySemaphore.wait()
    }

    private static func cleanupResources(
        context: TapContext,
        runLoop: CFRunLoop?,
        retainedPointer: UnsafeMutableRawPointer
    ) {
        if let port = context.machPort?.value {
            CGEvent.tapEnable(tap: port, enable: false)
        }
        if let source = context.source?.value {
            if let runLoop {
                CFRunLoopRemoveSource(runLoop, source, .commonModes)
            }
            CFRunLoopSourceInvalidate(source)
        }
        if let port = context.machPort?.value {
            CFMachPortInvalidate(port)
        }
        Unmanaged<TapContext>.fromOpaque(retainedPointer).release()
    }
}
