import Foundation
import os
import Testing
import SmoothSayCore

private final class SyntheticKeyEventAdapter: KeyEventSourceAdapter, @unchecked Sendable {
    private struct State {
        var config: HotkeyConfig?
        var onEvent: (@Sendable (RawKeyEvent) -> Void)?
        var startCount = 0
        var stopCount = 0
        var updatedConfigs: [HotkeyConfig] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var startCount: Int {
        state.withLock { $0.startCount }
    }

    var stopCount: Int {
        state.withLock { $0.stopCount }
    }

    var updatedConfigs: [HotkeyConfig] {
        state.withLock { $0.updatedConfigs }
    }

    func start(config: HotkeyConfig, onEvent: @escaping @Sendable (RawKeyEvent) -> Void) throws {
        state.withLock {
            $0.config = config
            $0.onEvent = onEvent
            $0.startCount += 1
        }
    }

    func stop() {
        state.withLock {
            $0.onEvent = nil
            $0.stopCount += 1
        }
    }

    func updateConfig(_ config: HotkeyConfig) {
        state.withLock {
            $0.config = config
            $0.updatedConfigs.append(config)
        }
    }

    func emit(_ event: RawKeyEvent) {
        let handler = state.withLock { $0.onEvent }
        handler?(event)
    }
}

@Suite("Hotkey State Machine & Monitor")
struct HotkeyTests {
    @Test("Hold start and hold end emit balanced actions around holdThreshold")
    func testHoldStartAndEnd() {
        var machine = HotkeyStateMachine(config: HotkeyConfig())

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 0.0)) == nil)
        #expect(machine.tick(at: 0.24) == nil)
        #expect(machine.tick(at: 0.25) == .holdStart)
        #expect(machine.tick(at: 0.50) == nil)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 1.0)) == .holdEnd)
    }

    @Test("Double tap toggles hands-free recording on and a subsequent tap toggles it off")
    func testDoubleTapToggleOnAndOff() {
        var machine = HotkeyStateMachine(config: HotkeyConfig())

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 0.0)) == nil)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 0.08)) == nil)

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 0.20)) == nil)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 0.26)) == .doubleTapToggle)

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 1.50)) == nil)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 1.58)) == .doubleTapToggle)
    }

    @Test("Chord cancellation emits zero actions when another key is pressed during hold")
    func testChordCancellationEmitsNothing() {
        var machine = HotkeyStateMachine(config: HotkeyConfig())
        var actions: [HotkeyAction] = []

        if let action = machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 0.0)) {
            actions.append(action)
        }
        if let action = machine.process(RawKeyEvent(kind: .otherKeyDown, timestamp: 0.05)) {
            actions.append(action)
        }
        if let action = machine.tick(at: 0.30) {
            actions.append(action)
        }
        if let action = machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 0.35)) {
            actions.append(action)
        }

        #expect(actions.isEmpty)
    }

    @Test("Escape cancels both hold and double-tap toggled sessions cleanly")
    func testEscapeCancelsHoldAndToggle() {
        var machine = HotkeyStateMachine(config: HotkeyConfig())

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 0.0)) == nil)
        #expect(machine.tick(at: 0.25) == .holdStart)
        #expect(machine.process(RawKeyEvent(kind: .escapeDown, timestamp: 0.40)) == .cancel)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 0.60)) == nil)
        #expect(machine.process(RawKeyEvent(kind: .escapeDown, timestamp: 0.70)) == nil)

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 1.0)) == nil)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 1.08)) == nil)
        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 1.20)) == nil)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 1.26)) == .doubleTapToggle)
        #expect(machine.process(RawKeyEvent(kind: .escapeDown, timestamp: 2.0)) == .cancel)
        #expect(machine.process(RawKeyEvent(kind: .escapeDown, timestamp: 2.1)) == nil)
    }

    @Test("Stale first tap expires beyond doubleTapWindow and does not toggle")
    func testStaleFirstTapExpires() {
        var machine = HotkeyStateMachine(config: HotkeyConfig())

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 0.0)) == nil)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 0.08)) == nil)

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 0.50)) == nil)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 0.58)) == nil)
    }

    @Test("Tap reset cancels an active holding session and resets state to idle")
    func testTapResetCancelsActiveSession() {
        var machine = HotkeyStateMachine(config: HotkeyConfig())

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 0.0)) == nil)
        #expect(machine.tick(at: 0.25) == .holdStart)
        #expect(machine.process(RawKeyEvent(kind: .tapReset, timestamp: 0.40)) == .cancel)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 0.60)) == nil)

        #expect(machine.process(RawKeyEvent(kind: .triggerDown, timestamp: 1.0)) == nil)
        #expect(machine.tick(at: 1.25) == .holdStart)
        #expect(machine.process(RawKeyEvent(kind: .triggerUp, timestamp: 1.50)) == .holdEnd)
    }

    @Test("HotkeyConfig Codable round-trip preserves trigger and timing thresholds")
    func testHotkeyConfigCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let defaultConfig = HotkeyConfig()
        #expect(defaultConfig.trigger == .rightOption)
        #expect(defaultConfig.holdThreshold == 0.25)
        #expect(defaultConfig.doubleTapWindow == 0.30)

        let customConfig = HotkeyConfig(
            trigger: .custom(keyCode: 49, modifiers: [.command, .shift]),
            holdThreshold: 0.35,
            doubleTapWindow: 0.40
        )

        let data = try encoder.encode(customConfig)
        let decoded = try decoder.decode(HotkeyConfig.self, from: data)
        #expect(decoded == customConfig)
    }

    @Test("HotkeyMonitor drives hold timer and streams holdStart and holdEnd actions")
    func testHotkeyMonitorStreamsActions() async throws {
        let adapter = SyntheticKeyEventAdapter()
        let config = HotkeyConfig(trigger: .rightOption, holdThreshold: 0.04, doubleTapWindow: 0.15)
        let monitor = HotkeyMonitor(adapter: adapter, config: config)

        let collector = Task<[HotkeyAction], Never> {
            var collected: [HotkeyAction] = []
            for await action in monitor.events {
                collected.append(action)
                if collected.count == 2 {
                    break
                }
            }
            return collected
        }

        try monitor.start()
        #expect(adapter.startCount == 1)

        adapter.emit(RawKeyEvent(kind: .triggerDown, timestamp: 10.0))
        try await Task.sleep(nanoseconds: 120_000_000)
        adapter.emit(RawKeyEvent(kind: .triggerUp, timestamp: 10.12))

        let updated = HotkeyConfig(trigger: .fn, holdThreshold: 0.20, doubleTapWindow: 0.25)
        monitor.updateBinding(updated)
        #expect(adapter.updatedConfigs == [updated])

        monitor.stop()
        #expect(adapter.stopCount == 1)

        let actions = await collector.value
        #expect(actions == [.holdStart, .holdEnd])
    }

    @Test("HotkeyMonitor suppresses actions when a chord key cancels hold before holdThreshold")
    func testHotkeyMonitorChordCancellationStreamsNothing() async throws {
        let adapter = SyntheticKeyEventAdapter()
        let config = HotkeyConfig(trigger: .rightOption, holdThreshold: 0.05, doubleTapWindow: 0.15)
        let monitor = HotkeyMonitor(adapter: adapter, config: config)

        let collector = Task<[HotkeyAction], Never> {
            var collected: [HotkeyAction] = []
            for await action in monitor.events {
                collected.append(action)
            }
            return collected
        }

        try monitor.start()
        adapter.emit(RawKeyEvent(kind: .triggerDown, timestamp: 0.0))
        adapter.emit(RawKeyEvent(kind: .otherKeyDown, timestamp: 0.01))
        try await Task.sleep(nanoseconds: 100_000_000)
        adapter.emit(RawKeyEvent(kind: .triggerUp, timestamp: 0.10))
        monitor.stop()

        let actions = await collector.value
        #expect(actions.isEmpty)
    }

    @Test("HotkeyMonitor preserves FIFO holdStart then holdEnd order near holdThreshold")
    func testHotkeyMonitorPreservesOrderNearHoldThreshold() async throws {
        let adapter = SyntheticKeyEventAdapter()
        let config = HotkeyConfig(trigger: .rightOption, holdThreshold: 0.015, doubleTapWindow: 0.05)
        let monitor = HotkeyMonitor(adapter: adapter, config: config)

        let collector = Task<[HotkeyAction], Never> {
            var collected: [HotkeyAction] = []
            for await action in monitor.events {
                collected.append(action)
            }
            return collected
        }

        try monitor.start()
        for index in 0..<10 {
            let base = TimeInterval(index)
            adapter.emit(RawKeyEvent(kind: .triggerDown, timestamp: base))
            try await Task.sleep(nanoseconds: 15_000_000)
            adapter.emit(RawKeyEvent(kind: .triggerUp, timestamp: base + 0.02))
            try await Task.sleep(nanoseconds: 60_000_000)
        }
        monitor.stop()

        let actions = await collector.value
        var expectHoldStartNext = true
        for action in actions {
            if expectHoldStartNext {
                #expect(action == .holdStart)
            } else {
                #expect(action == .holdEnd)
            }
            expectHoldStartNext.toggle()
        }
        #expect(expectHoldStartNext)
    }
}
