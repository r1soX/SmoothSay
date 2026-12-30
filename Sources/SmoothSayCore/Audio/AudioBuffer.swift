import Foundation

/// Immutable container for mono Float32 PCM audio samples at a known sample rate.
public struct AudioBuffer: Sendable, Equatable {
    public let samples: [Float]
    public let sampleRate: Int

    public var duration: TimeInterval {
        guard sampleRate > 0, !samples.isEmpty else {
            return 0
        }
        return TimeInterval(samples.count) / TimeInterval(sampleRate)
    }

    public var isEmpty: Bool {
        samples.isEmpty
    }

    public init(samples: [Float], sampleRate: Int = 16_000) {
        self.samples = samples
        self.sampleRate = sampleRate
    }
}
