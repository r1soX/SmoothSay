/// Seam for observing global keyboard events from either `CGEventTap` or synthetic test doubles.
public protocol KeyEventSourceAdapter: Sendable {
    func start(config: HotkeyConfig, onEvent: @escaping @Sendable (RawKeyEvent) -> Void) throws
    func stop()
    func updateConfig(_ config: HotkeyConfig)
}
