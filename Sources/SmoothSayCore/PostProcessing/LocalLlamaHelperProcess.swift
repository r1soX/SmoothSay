import Darwin
import Foundation
import os
import Security

/// Sendable wrapper for a `Process` reference used solely for async SIGKILL escalation.
private struct SendableProcessBox: @unchecked Sendable {
    let process: Process
}

/// Owns the spawned `smoothsay-llm` / `llama-server` subprocess and guarantees termination on deinit.
final class HelperProcessBox: @unchecked Sendable {
    let process: Process
    let port: UInt16
    let apiKey: String
    let helperURL: URL
    let modelURL: URL
    private let stderrPipe: Pipe
    private let stderrBuffer = OSAllocatedUnfairLock(initialState: Data())
    private let terminationLock = OSAllocatedUnfairLock(initialState: false)

    init(process: Process, port: UInt16, apiKey: String, helperURL: URL, modelURL: URL, stderrPipe: Pipe) {
        self.process = process
        self.port = port
        self.apiKey = apiKey
        self.helperURL = helperURL
        self.modelURL = modelURL
        self.stderrPipe = stderrPipe

        let buffer = stderrBuffer
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            buffer.withLock { existing in
                existing.append(chunk)
                if existing.count > 2048 {
                    existing = Data(existing.suffix(2048))
                }
            }
        }
    }

    deinit {
        terminate()
    }

    func terminate() {
        let shouldTerminate = terminationLock.withLock { alreadyTerminated -> Bool in
            guard !alreadyTerminated else {
                return false
            }
            alreadyTerminated = true
            return true
        }
        guard shouldTerminate else {
            return
        }

        stderrPipe.fileHandleForReading.readabilityHandler = nil
        guard process.isRunning else {
            return
        }

        let pid = process.processIdentifier
        process.terminate()
        guard pid > 0 else {
            return
        }

        let box = SendableProcessBox(process: process)
        Task.detached(priority: .utility) {
            let deadline = ContinuousClock.now + .milliseconds(250)
            while box.process.isRunning && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(25))
            }
            if box.process.isRunning {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
    }

    func recentStderrSnippet() -> String? {
        let data = stderrBuffer.withLock { $0 }
        guard !data.isEmpty else {
            return nil
        }
        // Lossy UTF-8 decode avoids returning nil when the 2048-byte ring suffix splits a multi-byte character.
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

extension LocalLlamaHelperAdapter {
    /// Best-effort background warmup that spawns and health-checks the local LLM helper ahead of time
    /// so post-processing can respond immediately once dictation finishes.
    public func prewarm() async {
        guard let helperURL = try? resolveExecutableHelperURL(),
              let modelURL = try? await resolveExistingModelURL() else {
            return
        }

        cancelIdleUnload()
        _ = try? await ensureHelperRunning(helperURL: helperURL, modelURL: modelURL)
        if !hasActiveRequests() {
            scheduleIdleUnload()
        }
    }

    public func translate(
        _ rawText: String,
        target: TranslationMode,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        try await runWithHelper(rawText: rawText) { client in
            try await client.translate(rawText, target: target, context: context, dictionary: dictionary)
        }
    }

    func spawnHelperBox(helperURL: URL, modelURL: URL) throws -> HelperProcessBox {
        let port = try allocateEphemeralLoopbackPort()
        let apiKey = generateLoopbackAPIKey()
        let threads = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        let process = Process()
        let stderrPipe = Pipe()
        process.executableURL = helperURL
        process.arguments = [
            "--model", modelURL.path,
            "--host", "127.0.0.1",
            "--port", String(port),
            "--api-key", apiKey,
            "--ctx-size", "2048",
            "--n-gpu-layers", "99",
            "--parallel", "1",
            "--threads", String(threads),
            "--flash-attn", "auto",
            "--cache-type-k", "q8_0",
            "--cache-type-v", "q8_0",
            "--cache-ram", "0",
            "--log-disable",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe

        let box = HelperProcessBox(
            process: process,
            port: port,
            apiKey: apiKey,
            helperURL: helperURL,
            modelURL: modelURL,
            stderrPipe: stderrPipe
        )

        do {
            try process.run()
        } catch {
            box.terminate()
            throw DictationError.postProcessingFailed(
                "Failed to launch local LLM helper: \(error.localizedDescription)"
            )
        }
        return box
    }

    func waitUntilHealthy(
        box: HelperProcessBox,
        startupTimeout: TimeInterval,
        transport: any HTTPTransport
    ) async throws {
        let healthURL = URL(string: "http://127.0.0.1:\(box.port)/health")!
        let deadline = ContinuousClock.now + .seconds(startupTimeout)

        while ContinuousClock.now < deadline {
            try Task.checkCancellation()

            if !box.process.isRunning {
                let status = box.process.terminationStatus
                if let snippet = box.recentStderrSnippet() {
                    throw DictationError.postProcessingFailed(
                        "Local LLM helper exited during startup (exit \(status)): \(snippet)"
                    )
                }
                throw DictationError.postProcessingFailed(
                    "Local LLM helper exited during startup (exit \(status))."
                )
            }

            var request = URLRequest(url: healthURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 1.0
            request.setValue("Bearer \(box.apiKey)", forHTTPHeaderField: "Authorization")

            if let response = try? await transport.send(request),
               (200...299).contains(response.statusCode) {
                return
            }

            try await Task.sleep(for: .milliseconds(50))
        }

        throw DictationError.postProcessingFailed(
            "Local LLM helper timed out waiting to become ready on 127.0.0.1:\(box.port)."
        )
    }

    func generateLoopbackAPIKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    func allocateEphemeralLoopbackPort() throws -> UInt16 {
        let fileDescriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fileDescriptor >= 0 else {
            throw DictationError.postProcessingFailed("Unable to allocate local socket for LLM helper.")
        }
        defer { _ = Darwin.close(fileDescriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.bind(
                    fileDescriptor,
                    sockaddrPointer,
                    socklen_t(MemoryLayout<sockaddr_in>.size)
                )
            }
        }
        guard bindResult == 0 else {
            throw DictationError.postProcessingFailed("Unable to bind ephemeral port on 127.0.0.1.")
        }

        var boundAddress = sockaddr_in()
        var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.getsockname(fileDescriptor, sockaddrPointer, &addressLength)
            }
        }
        guard nameResult == 0 else {
            throw DictationError.postProcessingFailed("Unable to resolve ephemeral port on 127.0.0.1.")
        }

        return UInt16(bigEndian: boundAddress.sin_port)
    }
}
