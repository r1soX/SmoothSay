@preconcurrency import AVFoundation
import Foundation

/// Decodes audio and video files (`.m4a`, `.mp3`, `.wav`, `.aac`, `.aiff`, `.caf`, `.flac`,
/// `.ogg`, `.mp4`, `.mov`, `.m4v`) into a `16 kHz mono Float32` ``AudioBuffer`` for Whisper.
public enum AudioFileDecoder {
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm"]

    public static func decodeTo16kHzMono(url: URL) async throws -> AudioBuffer {
        let ext = url.pathExtension.lowercased()
        if videoExtensions.contains(ext) {
            return try await decodeViaAVAssetReader(url: url)
        }
        do {
            return try decodeViaAVAudioFile(url: url)
        } catch {
            return try await decodeViaAVAssetReader(url: url)
        }
    }

    private static func decodeViaAVAudioFile(url: URL) throws -> AudioBuffer {
        let audioFile = try AVAudioFile(forReading: url)
        let inputFormat = audioFile.processingFormat
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            throw DictationError.audioCaptureFailed("Failed to construct target 16 kHz format.")
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw DictationError.audioCaptureFailed("Unsupported audio format in \(url.lastPathComponent).")
        }

        var outputSamples: [Float] = []
        let chunkFrames: AVAudioFrameCount = 8_192
        let ratio = targetFormat.sampleRate / max(1, inputFormat.sampleRate)

        while let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: chunkFrames) {
            try audioFile.read(into: inputBuffer, frameCount: chunkFrames)
            if inputBuffer.frameLength == 0 {
                break
            }
            let chunk = try convertChunk(
                inputBuffer,
                ratio: ratio,
                converter: converter,
                targetFormat: targetFormat
            )
            outputSamples.append(contentsOf: chunk)
        }

        guard !outputSamples.isEmpty else {
            throw DictationError.audioCaptureFailed("Audio file contained no decodable audio frames.")
        }
        return AudioBuffer(samples: outputSamples, sampleRate: 16_000)
    }

    private static func decodeViaAVAssetReader(url: URL) async throws -> AudioBuffer {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audioTrack = tracks.first else {
            throw DictationError.audioCaptureFailed("No audio track found in \(url.lastPathComponent).")
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else {
            throw DictationError.audioCaptureFailed("Cannot read audio track from \(url.lastPathComponent).")
        }
        reader.add(trackOutput)
        guard reader.startReading() else {
            throw DictationError.audioCaptureFailed(
                reader.error?.localizedDescription ?? "Failed to start reading \(url.lastPathComponent)."
            )
        }

        var samples: [Float] = []
        while reader.status == .reading, let sampleBuffer = trackOutput.copyNextSampleBuffer() {
            appendFloatSamples(from: sampleBuffer, into: &samples)
        }

        if reader.status == .failed {
            throw DictationError.audioCaptureFailed(
                reader.error?.localizedDescription ?? "Failed while decoding \(url.lastPathComponent)."
            )
        }
        guard !samples.isEmpty else {
            throw DictationError.audioCaptureFailed("No decodable audio samples in \(url.lastPathComponent).")
        }
        return AudioBuffer(samples: samples, sampleRate: 16_000)
    }

    private static func appendFloatSamples(from sampleBuffer: CMSampleBuffer, into samples: inout [Float]) {
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        let totalLength = CMBlockBufferGetDataLength(blockBuffer)
        let floatCount = totalLength / MemoryLayout<Float>.size
        guard floatCount > 0 else { return }

        var chunk = [Float](repeating: 0, count: floatCount)
        let status = chunk.withUnsafeMutableBytes { destination in
            guard let baseAddress = destination.baseAddress else {
                return kCMBlockBufferBadLengthParameterErr
            }
            return CMBlockBufferCopyDataBytes(
                blockBuffer,
                atOffset: 0,
                dataLength: floatCount * MemoryLayout<Float>.size,
                destination: baseAddress
            )
        }
        guard status == kCMBlockBufferNoErr else { return }
        samples.append(contentsOf: chunk)
    }

    private static func convertChunk(
        _ inputBuffer: AVAudioPCMBuffer,
        ratio: Double,
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) throws -> [Float] {
        let estimated = Double(inputBuffer.frameLength) * ratio
        let outCapacity = max(1, AVAudioFrameCount(estimated.rounded(.up)) + 32)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            return []
        }

        var provided = false
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        if status == .error, let conversionError {
            throw DictationError.audioCaptureFailed(conversionError.localizedDescription)
        }

        guard outputBuffer.frameLength > 0,
              let channelData = outputBuffer.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channelData, count: Int(outputBuffer.frameLength)))
    }
}
