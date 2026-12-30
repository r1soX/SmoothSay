import Foundation
import zlib

/// Streaming gzip decompressor backed by system `zlib` (zero external dependencies).
public enum GzipDecompressor {
    private static let chunkSize = 65_536

    /// Decompresses a `.gz` file at `sourceURL` into `destinationURL` using bounded memory.
    public static func decompress(from sourceURL: URL, to destinationURL: URL) throws {
        let inputHandle = try FileHandle(forReadingFrom: sourceURL)
        defer { try? inputHandle.close() }

        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        guard fileManager.createFile(atPath: destinationURL.path, contents: nil) else {
            throw DictationError.transcriptionFailed(
                "Could not create decompressed model file at \(destinationURL.lastPathComponent)."
            )
        }

        let outputHandle = try FileHandle(forWritingTo: destinationURL)
        defer { try? outputHandle.close() }

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            MAX_WBITS + 32,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw DictationError.transcriptionFailed("zlib inflateInit2 failed with status \(initStatus).")
        }
        defer { inflateEnd(&stream) }

        var outBuffer = [UInt8](repeating: 0, count: chunkSize)
        var reachedStreamEnd = false

        while !reachedStreamEnd {
            let chunk = try inputHandle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty {
                break
            }
            reachedStreamEnd = try inflateChunk(
                chunk,
                stream: &stream,
                outBuffer: &outBuffer,
                outputHandle: outputHandle
            )
        }

        guard reachedStreamEnd else {
            throw DictationError.transcriptionFailed(
                "Unexpected end of gzip archive for \(sourceURL.lastPathComponent)."
            )
        }
    }

    private static func inflateChunk(
        _ chunk: Data,
        stream: inout z_stream,
        outBuffer: inout [UInt8],
        outputHandle: FileHandle
    ) throws -> Bool {
        var reachedEnd = false
        try chunk.withUnsafeBytes { rawIn in
            guard let inBase = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer(mutating: inBase)
            stream.avail_in = uInt(chunk.count)

            while stream.avail_in > 0 && !reachedEnd {
                let produced: Int32 = try outBuffer.withUnsafeMutableBufferPointer { rawOut in
                    stream.next_out = rawOut.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    let status = inflate(&stream, Z_NO_FLUSH)
                    if status == Z_STREAM_END {
                        reachedEnd = true
                    } else if status != Z_OK && status != Z_BUF_ERROR {
                        throw DictationError.transcriptionFailed(
                            "Gzip decompression failed with zlib status \(status)."
                        )
                    }
                    return Int32(chunkSize) - Int32(stream.avail_out)
                }
                if produced > 0 {
                    try outputHandle.write(contentsOf: outBuffer.prefix(Int(produced)))
                }
            }
        }
        return reachedEnd
    }
}
