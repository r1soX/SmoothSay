import Foundation
import os
import SmoothSayCore
import Testing
import zlib

private struct FakeBundleTransport: ModelDownloadTransport {
    let payloadsByURL: [URL: Data]

    func download(
        from url: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        guard let payload = payloadsByURL[url] else {
            throw DictationError.transcriptionFailed("Unexpected URL: \(url)")
        }
        onProgress(0.5)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoothsay-test-\(UUID().uuidString).tmp")
        try payload.write(to: tempURL)
        onProgress(1.0)
        return tempURL
    }
}

private func gzipCompress(_ input: Data) -> Data {
    var stream = z_stream()
    let initStatus = deflateInit2_(
        &stream,
        Z_DEFAULT_COMPRESSION,
        Z_DEFLATED,
        MAX_WBITS + 16,
        8,
        Z_DEFAULT_STRATEGY,
        ZLIB_VERSION,
        Int32(MemoryLayout<z_stream>.size)
    )
    precondition(initStatus == Z_OK)
    defer { deflateEnd(&stream) }

    var output = Data(count: max(64, input.count + 64))
    let produced: Int = input.withUnsafeBytes { srcRaw in
        output.withUnsafeMutableBytes { dstRaw in
            stream.next_in = UnsafeMutablePointer(mutating: srcRaw.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            stream.next_out = dstRaw.bindMemory(to: Bytef.self).baseAddress
            stream.avail_out = uInt(dstRaw.count)
            let status = deflate(&stream, Z_FINISH)
            precondition(status == Z_STREAM_END)
            return Int(stream.total_out)
        }
    }
    output.count = produced
    return output
}

@Suite("ModelManager Multi-File Bundle & TinyASR Catalog")
struct ModelManagerBundleTests {
    @Test("Backwards-compatible Codable decoding defaults to whisper engine and empty bundleAssets")
    func testBackwardsCompatibleDecodingDefaultsToWhisper() throws {
        let legacyJSON = """
        {
          "id": "small-q5_1",
          "displayName": "Small",
          "filename": "ggml-small-q5_1.bin",
          "downloadURL": "https://example.com/ggml-small-q5_1.bin",
          "approximateSizeMB": 190,
          "isRecommended": false
        }
        """
        let decoded = try JSONDecoder().decode(WhisperModelDescriptor.self, from: Data(legacyJSON.utf8))
        #expect(decoded.engineKind == .whisper)
        #expect(decoded.bundleAssets.isEmpty)
        #expect(decoded.isBundle == false)
    }

    @Test("Catalog includes TinyASR EN/RU/UK bundle with three gzipped assets")
    func testCatalogIncludesTinyASREnRuUk() {
        let tiny = WhisperModelDescriptor.catalog.first { $0.id == "tinyasr-en-ru-uk" }
        #expect(tiny != nil)
        #expect(tiny?.engineKind == .tinyASR)
        #expect(tiny?.isBundle == true)
        #expect(tiny?.bundleAssets.count == 3)
        #expect(tiny?.bundleAssets.map(\.filename) == ["en-ru-uk.tzf", "silero_vad.onnx", "tinylid.bin"])
        #expect(tiny?.bundleAssets.allSatisfy(\.isGzipped) == true)
    }

    @Test("Bundle download decompresses gzipped assets, excludes from backup, and reports progress")
    func testBundleDownloadDecompressesGzipAndExcludesFromBackup() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoothsay-bundle-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let urlA = URL(string: "https://example.com/a.tzf.gz")!
        let urlB = URL(string: "https://example.com/b.onnx.gz")!
        let urlC = URL(string: "https://example.com/c.bin.gz")!
        let rawA = Data("tinyasr-model-bytes".utf8)
        let rawB = Data("silero-vad-bytes".utf8)
        let rawC = Data("tinylid-bytes".utf8)

        let descriptor = WhisperModelDescriptor(
            id: "tinyasr-test",
            displayName: "TinyASR Test",
            filename: "tinyasr-test",
            downloadURL: urlA,
            approximateSizeMB: 38,
            engineKind: .tinyASR,
            bundleAssets: [
                ModelBundleAsset(filename: "a.tzf", downloadURL: urlA, isGzipped: true, approximateSizeMB: 32),
                ModelBundleAsset(filename: "b.onnx", downloadURL: urlB, isGzipped: true, approximateSizeMB: 2),
                ModelBundleAsset(filename: "c.bin", downloadURL: urlC, isGzipped: true, approximateSizeMB: 4),
            ]
        )

        let transport = FakeBundleTransport(payloadsByURL: [
            urlA: gzipCompress(rawA),
            urlB: gzipCompress(rawB),
            urlC: gzipCompress(rawC),
        ])
        let manager = ModelManager(modelsDirectory: rootDir, transport: transport)

        let progressSamples = OSAllocatedUnfairLock(initialState: [Double]())
        let bundleDir = try await manager.download(descriptor) { value in
            progressSamples.withLock { $0.append(value) }
        }

        #expect(await manager.isDownloaded(descriptor) == true)
        #expect(try Data(contentsOf: bundleDir.appendingPathComponent("a.tzf")) == rawA)
        #expect(try Data(contentsOf: bundleDir.appendingPathComponent("b.onnx")) == rawB)
        #expect(try Data(contentsOf: bundleDir.appendingPathComponent("c.bin")) == rawC)

        let excluded = try bundleDir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        let xattrSize = getxattr(
            bundleDir.path,
            "com.apple.metadata:com_apple_backup_excludeItem",
            nil,
            0,
            0,
            0
        )
        #expect(excluded == true || xattrSize > 0)

        let samples = progressSamples.withLock { $0 }
        #expect(samples.last == 1.0)
        #expect(samples.count >= 3)
    }

    @Test("Partial bundle is not considered downloaded and re-download recovers cleanly")
    func testPartialBundleIsNotConsideredDownloadedAndRedownloadRecovers() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoothsay-partial-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let urlA = URL(string: "https://example.com/a.tzf.gz")!
        let urlB = URL(string: "https://example.com/b.onnx.gz")!
        let rawA = Data("alpha".utf8)
        let rawB = Data("beta".utf8)

        let descriptor = WhisperModelDescriptor(
            id: "tinyasr-partial",
            displayName: "TinyASR Partial",
            filename: "tinyasr-partial",
            downloadURL: urlA,
            approximateSizeMB: 10,
            engineKind: .tinyASR,
            bundleAssets: [
                ModelBundleAsset(filename: "a.tzf", downloadURL: urlA, isGzipped: true, approximateSizeMB: 8),
                ModelBundleAsset(filename: "b.onnx", downloadURL: urlB, isGzipped: true, approximateSizeMB: 2),
            ]
        )

        let transport = FakeBundleTransport(payloadsByURL: [
            urlA: gzipCompress(rawA),
            urlB: gzipCompress(rawB),
        ])
        let manager = ModelManager(modelsDirectory: rootDir, transport: transport)

        let bundleDir = try await manager.download(descriptor)
        #expect(await manager.isDownloaded(descriptor) == true)

        try FileManager.default.removeItem(at: bundleDir.appendingPathComponent("b.onnx"))
        #expect(await manager.isDownloaded(descriptor) == false)

        _ = try await manager.download(descriptor)
        #expect(await manager.isDownloaded(descriptor) == true)
        #expect(try Data(contentsOf: bundleDir.appendingPathComponent("b.onnx")) == rawB)
    }

    @Test("Delete removes entire bundle directory")
    func testDeleteRemovesEntireBundleDirectory() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoothsay-delete-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let urlA = URL(string: "https://example.com/a.tzf.gz")!
        let descriptor = WhisperModelDescriptor(
            id: "tinyasr-del",
            displayName: "TinyASR Delete",
            filename: "tinyasr-del",
            downloadURL: urlA,
            approximateSizeMB: 5,
            engineKind: .tinyASR,
            bundleAssets: [
                ModelBundleAsset(filename: "a.tzf", downloadURL: urlA, isGzipped: true, approximateSizeMB: 5),
            ]
        )
        let manager = ModelManager(
            modelsDirectory: rootDir,
            transport: FakeBundleTransport(payloadsByURL: [urlA: gzipCompress(Data("ok".utf8))])
        )

        let bundleDir = try await manager.download(descriptor)
        #expect(FileManager.default.fileExists(atPath: bundleDir.path))
        try await manager.delete(descriptor)
        #expect(!FileManager.default.fileExists(atPath: bundleDir.path))
        #expect(await manager.isDownloaded(descriptor) == false)
    }
}
