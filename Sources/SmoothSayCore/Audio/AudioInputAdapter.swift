/// Seam for capturing 16 kHz mono Float32 PCM audio chunks from a hardware or fixture input source.
public protocol AudioInputAdapter: Sendable {
    func start(onSamples: @escaping @Sendable ([Float]) -> Void) throws
    func stop()
}
