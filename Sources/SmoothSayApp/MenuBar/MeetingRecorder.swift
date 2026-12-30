@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import os
@preconcurrency import ScreenCaptureKit
import SmoothSayCore

/// Output of a completed meeting recording, including optional separate mic and system tracks
/// for speaker-labeled (`[You]` / `[Other]`) transcription.
struct MeetingRecordingResult: Sendable {
    let mixedURL: URL
    let micTrackURL: URL?
    let systemTrackURL: URL?
}

/// Thread-safe timeline mixer that aligns microphone and system-audio `16 kHz mono Float32`
/// chunks by elapsed wall-clock time so silence gaps never drift out of sync.
private final class MeetingAudioMixer: @unchecked Sendable {
    private let sampleRate: Double = 16_000
    private let lock = OSAllocatedUnfairLock(initialState: [Float]())
    private let startUptime: TimeInterval

    init(startUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.startUptime = startUptime
    }

    func append(_ samples: [Float], gain: Float = 1.0) {
        guard !samples.isEmpty else { return }
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - startUptime)
        let startIndex = max(0, Int(elapsed * sampleRate) - samples.count)

        lock.withLock { buffer in
            let requiredCount = startIndex + samples.count
            if buffer.count < requiredCount {
                buffer.append(contentsOf: repeatElement(0, count: requiredCount - buffer.count))
            }
            for offset in 0..<samples.count {
                let sample = samples[offset].isFinite ? samples[offset] * gain : 0
                let mixed = buffer[startIndex + offset] + sample
                buffer[startIndex + offset] = min(1.0, max(-1.0, mixed))
            }
        }
    }

    func finalizeSamples() -> [Float] {
        lock.withLock { $0 }
    }
}

/// Receives `ScreenCaptureKit` system audio buffers and forwards `16 kHz mono Float32` PCM
/// into ``MeetingAudioMixer``.
private final class SystemAudioStreamOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    private let mixer: MeetingAudioMixer

    init(mixer: MeetingAudioMixer) {
        self.mixer = mixer
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .audio,
              CMSampleBufferDataIsReady(sampleBuffer),
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return
        }

        let asbd = asbdPtr.pointee
        let channels = max(1, Int(asbd.mChannelsPerFrame))
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        guard isFloat, let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            return
        }

        let totalLength = CMBlockBufferGetDataLength(blockBuffer)
        let totalFloats = totalLength / MemoryLayout<Float>.size
        let frameCount = totalFloats / channels
        guard frameCount > 0 else { return }

        var floatSamples = [Float](repeating: 0, count: totalFloats)
        let status = floatSamples.withUnsafeMutableBytes { destination in
            guard let baseAddress = destination.baseAddress else {
                return kCMBlockBufferBadLengthParameterErr
            }
            return CMBlockBufferCopyDataBytes(
                blockBuffer,
                atOffset: 0,
                dataLength: totalFloats * MemoryLayout<Float>.size,
                destination: baseAddress
            )
        }
        guard status == kCMBlockBufferNoErr else { return }

        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let mono = floatSamples.withUnsafeBufferPointer { buffer -> [Float] in
            guard let baseAddress = buffer.baseAddress else { return [] }
            return Self.downmixToMono(
                floatPtr: baseAddress,
                frameCount: frameCount,
                channels: channels,
                isNonInterleaved: isNonInterleaved
            )
        }
        let resampled: [Float] = abs(asbd.mSampleRate - 16_000) > 10
            ? AudioProcessor.resampleLinear(mono, from: asbd.mSampleRate, to: 16_000)
            : mono
        mixer.append(resampled, gain: 0.9)
    }

    private static func downmixToMono(
        floatPtr: UnsafePointer<Float>,
        frameCount: Int,
        channels: Int,
        isNonInterleaved: Bool
    ) -> [Float] {
        var mono = [Float](repeating: 0, count: frameCount)
        if channels == 1 {
            for index in 0..<frameCount { mono[index] = floatPtr[index] }
        } else if isNonInterleaved {
            for index in 0..<frameCount { mono[index] = (floatPtr[index] + floatPtr[frameCount + index]) * 0.5 }
        } else {
            for index in 0..<frameCount {
                var sum: Float = 0
                for channel in 0..<channels { sum += floatPtr[index * channels + channel] }
                mono[index] = sum / Float(channels)
            }
        }
        return mono
    }
}

/// Records meetings by capturing both microphone audio and macOS system audio (`ScreenCaptureKit`),
/// saving the mixed recording as a 16 kHz mono WAV file ready for Whisper transcription.
@MainActor
final class MeetingRecorder {
    private let inputDeviceUIDProvider: @Sendable () -> String?
    private let audioQueue = DispatchQueue(label: "com.smoothsay.meeting-system-audio")

    private var micAdapter: AVAudioEngineAdapter?
    private var scStream: SCStream?
    private var scOutput: SystemAudioStreamOutput?
    private var micMixer: MeetingAudioMixer?
    private var systemMixer: MeetingAudioMixer?

    private(set) var isRecording = false
    private(set) var startedAt: Date?
    private(set) var capturedSystemAudio = false

    init(inputDeviceUIDProvider: @escaping @Sendable () -> String? = { nil }) {
        self.inputDeviceUIDProvider = inputDeviceUIDProvider
    }

    func start(includeSystemAudio: Bool) async throws {
        guard !isRecording else { return }
        let startUptime = ProcessInfo.processInfo.systemUptime
        let newMicMixer = MeetingAudioMixer(startUptime: startUptime)
        let newSystemMixer = MeetingAudioMixer(startUptime: startUptime)
        let mic = AVAudioEngineAdapter(inputDeviceUIDProvider: inputDeviceUIDProvider)

        try mic.start { samples in
            newMicMixer.append(samples, gain: 1.0)
        }

        self.micMixer = newMicMixer
        self.systemMixer = newSystemMixer
        self.micAdapter = mic
        self.capturedSystemAudio = false

        if includeSystemAudio {
            do {
                try await startSystemAudioStream(mixer: newSystemMixer)
                self.capturedSystemAudio = true
            } catch {
                self.capturedSystemAudio = false
            }
        }

        self.startedAt = Date()
        self.isRecording = true
    }

    func stopAndSaveMeeting() async throws -> MeetingRecordingResult {
        guard isRecording else {
            throw DictationError.audioCaptureFailed("No active meeting recording.")
        }

        let hadSystemAudio = capturedSystemAudio
        isRecording = false
        startedAt = nil

        micAdapter?.stop()
        micAdapter = nil

        if let stream = scStream {
            try? await stream.stopCapture()
            scStream = nil
            scOutput = nil
        }

        let micSamples = micMixer?.finalizeSamples() ?? []
        let systemSamples = systemMixer?.finalizeSamples() ?? []
        micMixer = nil
        systemMixer = nil

        let totalCount = max(micSamples.count, systemSamples.count)
        guard totalCount >= 8_000 else {
            throw DictationError.recordingTooShort
        }

        let directory = Self.recordingsDirectoryURL()
        return try await Task.detached(priority: .userInitiated) {
            try Self.writeMeetingWAVs(
                micSamples: micSamples,
                systemSamples: systemSamples,
                hadSystemAudio: hadSystemAudio,
                directory: directory
            )
        }.value
    }

    private nonisolated static func writeMeetingWAVs(
        micSamples: [Float],
        systemSamples: [Float],
        hadSystemAudio: Bool,
        directory: URL
    ) throws -> MeetingRecordingResult {
        let totalCount = max(micSamples.count, systemSamples.count)
        var mixed = [Float](repeating: 0, count: totalCount)
        for idx in 0..<micSamples.count { mixed[idx] += micSamples[idx] }
        for idx in 0..<systemSamples.count {
            mixed[idx] = min(1.0, max(-1.0, mixed[idx] + systemSamples[idx]))
        }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var dirURL = directory
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? dirURL.setResourceValues(resourceValues)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        let stem = "Meeting-\(formatter.string(from: Date()))-\(suffix)"
        let mixedURL = directory.appendingPathComponent("\(stem).wav", isDirectory: false)
        try WAVEncoder.encode16BitMonoPCM(samples: mixed, sampleRate: 16_000)
            .write(to: mixedURL, options: .atomic)

        var micTrackURL: URL?
        var systemTrackURL: URL?
        if hadSystemAudio && micSamples.count >= 4_000 && systemSamples.count >= 4_000 {
            let tmp = FileManager.default.temporaryDirectory
            let micFile = tmp.appendingPathComponent("\(stem)-mic.wav", isDirectory: false)
            let sysFile = tmp.appendingPathComponent("\(stem)-sys.wav", isDirectory: false)
            try WAVEncoder.encode16BitMonoPCM(samples: micSamples, sampleRate: 16_000)
                .write(to: micFile, options: .atomic)
            try WAVEncoder.encode16BitMonoPCM(samples: systemSamples, sampleRate: 16_000)
                .write(to: sysFile, options: .atomic)
            micTrackURL = micFile
            systemTrackURL = sysFile
        }
        return MeetingRecordingResult(mixedURL: mixedURL, micTrackURL: micTrackURL, systemTrackURL: systemTrackURL)
    }

    func cancel() {
        isRecording = false
        startedAt = nil
        micAdapter?.stop()
        micAdapter = nil
        let stream = scStream
        scStream = nil
        scOutput = nil
        micMixer = nil
        systemMixer = nil
        if let stream {
            Task { try? await stream.stopCapture() }
        }
    }

    private func startSystemAudioStream(mixer: MeetingAudioMixer) async throws {
        let shareable = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: false
        )
        guard let display = shareable.displays.first else {
            throw DictationError.audioCaptureFailed("No display available for system audio capture.")
        }

        let selfBundleID = Bundle.main.bundleIdentifier
        let excludedApps = shareable.applications.filter { $0.bundleIdentifier == selfBundleID }
        let filter = SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 16_000
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        let output = SystemAudioStreamOutput(mixer: mixer)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: audioQueue)
        try await stream.startCapture()

        self.scStream = stream
        self.scOutput = output
    }

    private static func recordingsDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("SmoothSay", isDirectory: true)
            .appendingPathComponent("Recordings", isDirectory: true)
    }
}
