import CryptoKit
import Foundation
import os
import Testing
import SmoothSayCore

private final class MockModelDownloadTransport: ModelDownloadTransport, @unchecked Sendable {
    struct RequestRecord: Sendable {
        let url: URL
    }

    private struct State {
        var handler: (@Sendable (URL, @Sendable (Double) -> Void) async throws -> URL)?
        var requests: [RequestRecord] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var requests: [RequestRecord] {
        state.withLock { $0.requests }
    }

    func setHandler(
        _ handler: @escaping @Sendable (URL, @Sendable (Double) -> Void) async throws -> URL
    ) {
        state.withLock { $0.handler = handler }
    }

    func download(
        from url: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let handler = state.withLock { state -> (@Sendable (URL, @Sendable (Double) -> Void) async throws -> URL)? in
            state.requests.append(RequestRecord(url: url))
            return state.handler
        }
        guard let handler else {
            throw URLError(.unknown)
        }
        return try await handler(url, onProgress)
    }
}

private final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    private struct State {
        var requests: [URLRequest] = []
        var responses: [Result<HTTPResponse, any Error>] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var requests: [URLRequest] {
        state.withLock { $0.requests }
    }

    func enqueue(_ result: Result<HTTPResponse, any Error>) {
        state.withLock { $0.responses.append(result) }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let next = state.withLock { state -> Result<HTTPResponse, any Error>? in
            state.requests.append(request)
            guard !state.responses.isEmpty else {
                return nil
            }
            return state.responses.removeFirst()
        }
        guard let next else {
            throw URLError(.badServerResponse)
        }
        return try next.get()
    }
}

private func makeTempDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("SmoothSaySTTTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func sha256Hex(of data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func readUInt16LE(_ data: Data, offset: Int) -> UInt16 {
    UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
}

private func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
    UInt32(data[offset])
        | (UInt32(data[offset + 1]) << 8)
        | (UInt32(data[offset + 2]) << 16)
        | (UInt32(data[offset + 3]) << 24)
}

private func readInt16LE(_ data: Data, offset: Int) -> Int16 {
    Int16(bitPattern: readUInt16LE(data, offset: offset))
}

private func expectTranscriptionFailed(
    _ operation: () async throws -> TranscriptResult
) async {
    do {
        _ = try await operation()
        Issue.record("Expected DictationError.transcriptionFailed to be thrown")
    } catch let error as DictationError {
        guard case .transcriptionFailed = error else {
            Issue.record("Expected transcriptionFailed, got \(error)")
            return
        }
    } catch {
        Issue.record("Unexpected error type: \(error)")
    }
}

@Suite("ModelManager & Catalog")
struct ModelManagerTests {
    @Test("WhisperModelDescriptor catalog includes large-v3-turbo-q5_0 as recommended default")
    func testCatalogDefaultModel() {
        let defaultModel = WhisperModelDescriptor.defaultModel
        #expect(defaultModel.filename == "ggml-large-v3-turbo-q5_0.bin")
        #expect(defaultModel.isRecommended)
        #expect(WhisperModelDescriptor.catalog.contains(defaultModel))
    }

    @Test("ModelManager downloads model, verifies SHA-256, sets isExcludedFromBackup, and deletes cleanly")
    func testModelManagerDownloadVerifyAndDelete() async throws {
        let rootDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let modelsDir = rootDir.appendingPathComponent("Models", isDirectory: true)
        let stagingDir = rootDir.appendingPathComponent("Staging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let payload = Data("fake-ggml-weights-payload".utf8)
        let expectedHash = sha256Hex(of: payload)
        let model = WhisperModelDescriptor(
            id: "test-model",
            displayName: "Test Model",
            filename: "ggml-test.bin",
            downloadURL: URL(string: "https://example.com/ggml-test.bin")!,
            approximateSizeMB: 1,
            expectedSHA256: expectedHash.uppercased(),
            isRecommended: false
        )

        let transport = MockModelDownloadTransport()
        transport.setHandler { _, onProgress in
            onProgress(0.25)
            onProgress(1.0)
            let tempFile = stagingDir.appendingPathComponent("download-\(UUID().uuidString).tmp")
            try payload.write(to: tempFile)
            return tempFile
        }

        let manager = ModelManager(modelsDirectory: modelsDir, transport: transport)
        #expect(await manager.isDownloaded(model) == false)

        let progressRecorder = OSAllocatedUnfairLock(initialState: [Double]())
        let destination = try await manager.download(model) { value in
            progressRecorder.withLock { $0.append(value) }
        }

        #expect(destination == (await manager.localURL(for: model)))
        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(try Data(contentsOf: destination) == payload)
        #expect(await manager.isDownloaded(model))
        #expect(!progressRecorder.withLock { $0 }.isEmpty)

        let resourceValues = try destination.resourceValues(forKeys: [.isExcludedFromBackupKey])
        let backupExcludeXattrSize = getxattr(
            destination.path,
            "com.apple.metadata:com_apple_backup_excludeItem",
            nil,
            0,
            0,
            0
        )
        #expect(resourceValues.isExcludedFromBackup == true || backupExcludeXattrSize > 0)

        try await manager.delete(model)
        #expect(await manager.isDownloaded(model) == false)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("ModelManager rejects mismatched SHA-256 and leaves no partial file behind")
    func testModelManagerRejectsSHA256Mismatch() async throws {
        let rootDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let modelsDir = rootDir.appendingPathComponent("Models", isDirectory: true)
        let stagingDir = rootDir.appendingPathComponent("Staging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let model = WhisperModelDescriptor(
            id: "corrupt-model",
            displayName: "Corrupt Model",
            filename: "ggml-corrupt.bin",
            downloadURL: URL(string: "https://example.com/ggml-corrupt.bin")!,
            approximateSizeMB: 1,
            expectedSHA256: String(repeating: "0", count: 64),
            isRecommended: false
        )

        let tempFile = stagingDir.appendingPathComponent("corrupt.tmp")
        let transport = MockModelDownloadTransport()
        transport.setHandler { _, _ in
            try Data("corrupted-bytes".utf8).write(to: tempFile)
            return tempFile
        }

        let manager = ModelManager(modelsDirectory: modelsDir, transport: transport)

        await #expect(throws: (any Error).self) {
            _ = try await manager.download(model) { _ in }
        }

        let destination = await manager.localURL(for: model)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(!FileManager.default.fileExists(atPath: tempFile.path))
        #expect(await manager.isDownloaded(model) == false)

        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: modelsDir.path)) ?? []
        #expect(leftovers.isEmpty)
    }

    @Test("ModelManager supports catalog downloadedModels and optional nil SHA-256")
    func testModelManagerDownloadedModelsAndNilChecksum() async throws {
        let rootDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let modelsDir = rootDir.appendingPathComponent("Models", isDirectory: true)
        let stagingDir = rootDir.appendingPathComponent("Staging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let baseModel = try #require(WhisperModelDescriptor.catalog.first { $0.id == "base" })
        let transport = MockModelDownloadTransport()
        transport.setHandler { _, onProgress in
            onProgress(1.0)
            let tempFile = stagingDir.appendingPathComponent("base-\(UUID().uuidString).tmp")
            try Data("weights".utf8).write(to: tempFile)
            return tempFile
        }

        let manager = ModelManager(modelsDirectory: modelsDir, transport: transport)
        #expect(await manager.downloadedModels().isEmpty)

        _ = try await manager.download(baseModel)
        let downloaded = await manager.downloadedModels()
        #expect(downloaded == [baseModel])
    }
}

@Suite("WAVEncoder & STT Engines")
struct STTEngineTests {

    @Test("WAVEncoder produces valid RIFF/WAVE header, exact byte count, and clamps out-of-range/NaN samples")
    func testWAVEncoderHeaderSizeAndClamping() {
        let samples: [Float] = [0.0, 1.0, -1.0, 2.5, -3.0, .nan, .infinity, -.infinity]
        let sampleRate = 16_000
        let wavData = WAVEncoder.encode16BitMonoPCM(samples: samples, sampleRate: sampleRate)

        #expect(wavData.count == 44 + samples.count * 2)
        #expect(String(data: wavData.subdata(in: 0..<4), encoding: .ascii) == "RIFF")
        #expect(readUInt32LE(wavData, offset: 4) == UInt32(36 + samples.count * 2))
        #expect(String(data: wavData.subdata(in: 8..<12), encoding: .ascii) == "WAVE")
        #expect(String(data: wavData.subdata(in: 12..<16), encoding: .ascii) == "fmt ")
        #expect(readUInt32LE(wavData, offset: 16) == 16)
        #expect(readUInt16LE(wavData, offset: 20) == 1)
        #expect(readUInt16LE(wavData, offset: 22) == 1)
        #expect(readUInt32LE(wavData, offset: 24) == UInt32(sampleRate))
        #expect(readUInt32LE(wavData, offset: 28) == UInt32(sampleRate * 2))
        #expect(readUInt16LE(wavData, offset: 32) == 2)
        #expect(readUInt16LE(wavData, offset: 34) == 16)
        #expect(String(data: wavData.subdata(in: 36..<40), encoding: .ascii) == "data")
        #expect(readUInt32LE(wavData, offset: 40) == UInt32(samples.count * 2))

        #expect(readInt16LE(wavData, offset: 44) == 0)
        #expect(readInt16LE(wavData, offset: 46) == Int16.max)
        #expect(readInt16LE(wavData, offset: 48) == Int16.min)
        #expect(readInt16LE(wavData, offset: 50) == Int16.max)
        #expect(readInt16LE(wavData, offset: 52) == Int16.min)
        #expect(readInt16LE(wavData, offset: 54) == 0)
        #expect(readInt16LE(wavData, offset: 56) == 0)
        #expect(readInt16LE(wavData, offset: 58) == 0)

        let emptyWAV = WAVEncoder.encode16BitMonoPCM(samples: [], sampleRate: sampleRate)
        #expect(emptyWAV.count == 44)
    }

    @Test("GroqWhisperAdapter sends multipart POST and parses transcript")
    func testGroqWhisperAdapterSuccess() async throws {
        let transport = MockHTTPTransport()
        transport.enqueue(.success(HTTPResponse(
            statusCode: 200,
            data: Data(#"{"text":"Привет, SmoothSay!"}"#.utf8)
        )))

        let adapter = GroqWhisperAdapter(
            apiKeyProvider: { "gsk_test_123" },
            model: "whisper-large-v3-turbo",
            timeout: 15,
            transport: transport
        )

        let audio = AudioBuffer(samples: [Float](repeating: 0.1, count: 16_000), sampleRate: 16_000)
        let context = STTContext(languageHint: "ru", initialPrompt: "SmoothSay")
        let result = try await adapter.transcribe(audio, context: context)

        #expect(result.text == "Привет, SmoothSay!")
        #expect(result.duration == audio.duration)
        #expect(!result.engineName.isEmpty)

        let requests = transport.requests
        #expect(requests.count == 1)
        let request = requests[0]
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer gsk_test_123")
        let contentType = request.value(forHTTPHeaderField: "Content-Type") ?? ""
        #expect(contentType.hasPrefix("multipart/form-data; boundary="))

        let body = request.httpBody ?? Data()
        #expect(body.range(of: Data("name=\"file\"; filename=\"audio.wav\"".utf8)) != nil)
        #expect(body.range(of: Data("name=\"model\"".utf8)) != nil)
        #expect(body.range(of: Data("whisper-large-v3-turbo".utf8)) != nil)
        #expect(body.range(of: Data("name=\"language\"".utf8)) != nil)
        #expect(body.range(of: Data("name=\"prompt\"".utf8)) != nil)
        #expect(body.range(of: Data("SmoothSay".utf8)) != nil)
        #expect(body.range(of: Data("RIFF".utf8)) != nil)
    }

    @Test("GroqWhisperAdapter maps missing API key, 429, and 500 to DictationError.transcriptionFailed")
    func testGroqWhisperAdapterErrors() async {
        let audio = AudioBuffer(samples: [Float](repeating: 0.1, count: 8_000), sampleRate: 16_000)
        let context = STTContext(languageHint: "auto", initialPrompt: nil)

        let missingKeyTransport = MockHTTPTransport()
        let noKeyAdapter = GroqWhisperAdapter(
            apiKeyProvider: { nil },
            transport: missingKeyTransport
        )
        await expectTranscriptionFailed {
            try await noKeyAdapter.transcribe(audio, context: context)
        }
        #expect(missingKeyTransport.requests.isEmpty)

        for statusCode in [429, 500] {
            let transport = MockHTTPTransport()
            transport.enqueue(.success(HTTPResponse(
                statusCode: statusCode,
                data: Data(#"{"error":{"message":"rate limited or server error"}}"#.utf8)
            )))
            let adapter = GroqWhisperAdapter(
                apiKeyProvider: { "gsk_test" },
                transport: transport
            )
            await expectTranscriptionFailed {
                try await adapter.transcribe(audio, context: context)
            }
        }
    }

    @Test("WhisperCppAdapter throws DictationError.transcriptionFailed when no model file is available")
    func testWhisperCppAdapterMissingModel() async {
        let adapter = WhisperCppAdapter(modelURLProvider: { nil }, idleUnloadInterval: 60)
        let audio = AudioBuffer(samples: [Float](repeating: 0.1, count: 16_000), sampleRate: 16_000)

        await expectTranscriptionFailed {
            try await adapter.transcribe(audio, context: STTContext(languageHint: "en", initialPrompt: nil))
        }

        let missingPathAdapter = WhisperCppAdapter(
            modelURLProvider: {
                FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).bin")
            }
        )
        await expectTranscriptionFailed {
            try await missingPathAdapter.transcribe(
                audio,
                context: STTContext(languageHint: nil, initialPrompt: nil)
            )
        }

        await adapter.unload()
    }
}
