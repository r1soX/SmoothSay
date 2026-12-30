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

/// Thread-safe contiguous track buffer for a single `16 kHz mono Float32` audio source.
/// Appends chunks contiguously to avoid wall-clock jitter clicks/stuttering, inserting silence
/// only when a real pause gap (> 150 ms) occurs on sparse streams like ScreenCaptureKit.
private final class MeetingAudioMixer: @unchecked Sendable {
    private let sampleRate: Double = 16_000
    private let maxContiguousDriftSamples = 2_400 // 150 ms
    private let lock = OSAllocatedUnfairLock(initialState: [Float]())
    private let startUptime: TimeInterval

    init(startUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.startUptime = startUptime
    }

    func append(_ samples: [Float], gain: Float = 1.0) {
        guard !samples.isEmpty else { return }
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - startUptime)
        let wallClockStart = max(0, Int(elapsed * sampleRate) - samples.count)

        lock.withLock { buffer in
            // Only pad silence if the stream genuinely paused (> 150 ms behind wall clock).
            // Never overwrite already-written samples due to callback jitter.
            if wallClockStart - buffer.count > maxContiguousDriftSamples {
                buffer.append(contentsOf: repeatElement(0, count: wallClockStart - buffer.count))
            }
            buffer.reserveCapacity(buffer.count + samples.count)
            for sample in samples {
                let scaled = sample.isFinite ? sample * gain : 0
                buffer.append(min(1.0, max(-1.0, scaled)))
            }
        }
    }

    func finalizeSamples() -> [Float] {
        lock.withLock { $0 }
    }
}

/// Receives `ScreenCaptureKit` system audio buffers (`48 kHz stereo Float32`) via `AudioBufferList`
/// and forwards clean `16 kHz mono Float32` PCM into ``MeetingAudioMixer``.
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
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        guard isFloat, asbd.mSampleRate > 0 else { return }

        let mono = Self.extractMonoFloat32(from: sampleBuffer, asbd: asbd)
        guard !mono.isEmpty else { return }

        let resampled: [Float] = abs(asbd.mSampleRate - 16_000) > 10
            ? AudioProcessor.resampleLinear(mono, from: asbd.mSampleRate, to: 16_000)
            : mono
        mixer.append(resampled, gain: 1.0)
    }

    private static func extractMonoFloat32(
        from sampleBuffer: CMSampleBuffer,
        asbd: AudioStreamBasicDescription
    ) -> [Float] {
        var blockBuffer: CMBlockBuffer?
        var listSizeNeeded = 0
        let sizeStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &listSizeNeeded,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard sizeStatus == noErr, listSizeNeeded > 0 else { return [] }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: listSizeNeeded,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }
        let listPtr = rawPtr.bindMemory(to: AudioBufferList.self, capacity: 1)

        let fetchStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: listPtr,
            bufferListSize: listSizeNeeded,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard fetchStatus == noErr else { return [] }

        let buffers = UnsafeMutableAudioBufferListPointer(listPtr)
        return downmixAudioBufferList(buffers)
    }

    private static func downmixAudioBufferList(_ buffers: UnsafeMutableAudioBufferListPointer) -> [Float] {
        guard !buffers.isEmpty else { return [] }
        if buffers.count > 1 {
            let firstCount = Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size
            guard firstCount > 0 else { return [] }
            var mono = [Float](repeating: 0, count: firstCount)
            let channelScale = 1.0 / Float(buffers.count)
            for audioBuf in buffers {
                guard let data = audioBuf.mData else { continue }
                let count = min(firstCount, Int(audioBuf.mDataByteSize) / MemoryLayout<Float>.size)
                let floats = data.assumingMemoryBound(to: Float.self)
                for idx in 0..<count { mono[idx] += floats[idx] * channelScale }
            }
            return mono
        }
        guard let data = buffers[0].mData else { return [] }
        let channels = max(1, Int(buffers[0].mNumberChannels))
        let frameCount = (Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size) / channels
        guard frameCount > 0 else { return [] }
        let floats = data.assumingMemoryBound(to: Float.self)
        var mono = [Float](repeating: 0, count: frameCount)
        let scale = 1.0 / Float(channels)
        for idx in 0..<frameCount {
            var sum: Float = 0
            for ch in 0..<channels { sum += floats[idx * channels + ch] }
            mono[idx] = sum * scale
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
        config.sampleRate = 48_000
        config.channelCount = 2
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
