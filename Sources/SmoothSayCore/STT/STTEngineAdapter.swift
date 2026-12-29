import Foundation

/// Seam for speech-to-text transcription engines (local `whisper.cpp`, cloud fallback, or test fakes).
public protocol STTEngineAdapter: Sendable {
    func transcribe(_ audio: AudioBuffer, context: STTContext) async throws -> TranscriptResult
}
