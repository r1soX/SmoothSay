import Foundation
import os
import Testing
import SmoothSayCore

private final class ConcurrentMockHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (healthCount: 0, completionCount: 0))
    private let checkWhileActive: @Sendable () async -> Bool

    init(checkWhileActive: @escaping @Sendable () async -> Bool) {
        self.checkWhileActive = checkWhileActive
    }

    var healthCount: Int { lock.withLock { $0.healthCount } }
    var completionCount: Int { lock.withLock { $0.completionCount } }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        if request.url?.path == "/health" {
            lock.withLock { $0.healthCount += 1 }
            try await Task.sleep(for: .milliseconds(80))
            return HTTPResponse(statusCode: 200, data: Data("{\"status\":\"ok\"}".utf8))
        }

        let index = lock.withLock { state -> Int in
            state.completionCount += 1
            return state.completionCount
        }

        if index == 1 {
            // Stay active well past idleUnloadInterval while the second request completes early.
            try await Task.sleep(for: .milliseconds(200))
            let stillRunning = await checkWhileActive()
            #expect(stillRunning)
            return HTTPResponse(
                statusCode: 200,
                data: try makeChatCompletionJSON(content: "First cleaned")
            )
        }

        try await Task.sleep(for: .milliseconds(10))
        return HTTPResponse(
            statusCode: 200,
            data: try makeChatCompletionJSON(content: "Second cleaned")
        )
    }
}

private final class AdapterRefBox: @unchecked Sendable {
    var adapter: LocalLlamaHelperAdapter?
}

extension PostProcessingTests {
    @Test("LocalLlamaHelperAdapter throws postProcessingFailed when helper or model is missing or crashes")
    func localLlamaFailureModes() async throws {
        let tempDir = try makePostProcessingTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let existingModel = tempDir.appendingPathComponent("model.gguf")
        try Data("fake-gguf".utf8).write(to: existingModel)

        let existingHelper = tempDir.appendingPathComponent("smoothsay-llm-crash")
        try Data("#!/bin/sh\nexit 42\n".utf8).write(to: existingHelper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: existingHelper.path)

        let context = AppContext(bundleIdentifier: "com.apple.notes", appName: "Notes")

        let missingHelperAdapter = LocalLlamaHelperAdapter(
            modelURLProvider: { existingModel },
            helperURLProvider: { tempDir.appendingPathComponent("nonexistent-helper") }
        )
        await #expect(throws: DictationError.self) {
            try await missingHelperAdapter.process("привет", context: context, dictionary: [])
        }

        let missingModelAdapter = LocalLlamaHelperAdapter(
            modelURLProvider: { tempDir.appendingPathComponent("missing.gguf") },
            helperURLProvider: { existingHelper }
        )
        await #expect(throws: DictationError.self) {
            try await missingModelAdapter.process("привет", context: context, dictionary: [])
        }

        let crashingAdapter = LocalLlamaHelperAdapter(
            modelURLProvider: { existingModel },
            helperURLProvider: { existingHelper },
            startupTimeout: 2
        )
        await #expect(throws: DictationError.self) {
            try await crashingAdapter.process("привет", context: context, dictionary: [])
        }
        await crashingAdapter.unload()
    }

    @Test("LocalLlamaHelperAdapter spawns helper on ephemeral loopback port, processes text, and unloads on idle")
    func localLlamaProcessLifecycleAndIdleUnload() async throws {
        let tempDir = try makePostProcessingTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let modelFile = tempDir.appendingPathComponent("qwen2.5-3b-instruct-q4_k_m.gguf")
        try Data("fake-gguf".utf8).write(to: modelFile)

        let helperScript = tempDir.appendingPathComponent("smoothsay-llm-mock")
        try Data("#!/bin/sh\ntrap 'exit 0' TERM\nsleep 10\n".utf8).write(to: helperScript)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperScript.path)

        let transport = MockLLMHTTPTransport()
        transport.enqueue(.success(HTTPResponse(statusCode: 200, data: Data("{\"status\":\"ok\"}".utf8))))
        try transport.enqueue(
            .success(
                HTTPResponse(
                    statusCode: 200,
                    data: makeChatCompletionJSON(content: "Вот исправленный текст: Привет, SmoothSay!")
                )
            )
        )

        let adapter = LocalLlamaHelperAdapter(
            modelURLProvider: { modelFile },
            helperURLProvider: { helperScript },
            idleUnloadInterval: 0.15,
            startupTimeout: 2,
            transport: transport
        )

        let context = AppContext(bundleIdentifier: "com.apple.notes", appName: "Notes")
        let result = try await adapter.process("привет smoothsay", context: context, dictionary: [])
        #expect(result == "Привет, SmoothSay!")
        #expect(await adapter.isHelperRunning)

        let requests = transport.requests
        #expect(requests.count == 2)
        #expect(requests[0].url?.host == "127.0.0.1")
        #expect(requests[0].url?.path == "/health")
        #expect(requests[1].url?.host == "127.0.0.1")
        #expect(requests[1].url?.path == "/v1/chat/completions")

        try await Task.sleep(for: .milliseconds(400))
        #expect(await adapter.isHelperRunning == false)
    }

    @Test("LocalLlamaHelperAdapter coalesces concurrent startup and tracks active requests before idle unload")
    func localLlamaConcurrentStartupAndActiveRequestTracking() async throws {
        let tempDir = try makePostProcessingTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let modelFile = tempDir.appendingPathComponent("qwen2.5-3b-instruct-q4_k_m.gguf")
        try Data("fake-gguf".utf8).write(to: modelFile)

        let launchLog = tempDir.appendingPathComponent("launches.log")
        let helperScript = tempDir.appendingPathComponent("smoothsay-llm-coalesce")
        let scriptBody = "#!/bin/sh\necho \"$$\" >> \"\(launchLog.path)\"\ntrap 'exit 0' TERM\nsleep 10\n"
        try Data(scriptBody.utf8).write(to: helperScript)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperScript.path)

        let adapterBox = AdapterRefBox()
        let transport = ConcurrentMockHTTPTransport {
            guard let adapter = adapterBox.adapter else { return false }
            return await adapter.isHelperRunning
        }

        let adapter = LocalLlamaHelperAdapter(
            modelURLProvider: { modelFile },
            helperURLProvider: { helperScript },
            idleUnloadInterval: 0.08,
            startupTimeout: 2,
            transport: transport
        )
        adapterBox.adapter = adapter

        let context = AppContext(bundleIdentifier: "com.apple.notes", appName: "Notes")
        async let firstResult = adapter.process("first raw", context: context, dictionary: [])
        try await Task.sleep(for: .milliseconds(20))
        async let secondResult = adapter.process("second raw", context: context, dictionary: [])

        let (first, second) = try await (firstResult, secondResult)
        #expect(Set([first, second]) == Set(["First cleaned", "Second cleaned"]))
        #expect(transport.healthCount == 1)
        #expect(transport.completionCount == 2)

        var launchContents = ""
        for _ in 0..<25 {
            if let text = try? String(contentsOf: launchLog, encoding: .utf8), !text.isEmpty {
                launchContents = text
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(launchContents.split(separator: "\n").count == 1)

        try await Task.sleep(for: .milliseconds(250))
        #expect(await adapter.isHelperRunning == false)
    }

    @Test("LocalLlamaHelperAdapter escalates to SIGKILL when helper ignores SIGTERM")
    func localLlamaSigkillEscalation() async throws {
        let tempDir = try makePostProcessingTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let modelFile = tempDir.appendingPathComponent("qwen2.5-3b-instruct-q4_k_m.gguf")
        try Data("fake-gguf".utf8).write(to: modelFile)

        let pidFile = tempDir.appendingPathComponent("stubborn.pid")
        let helperScript = tempDir.appendingPathComponent("smoothsay-llm-stubborn")
        let scriptBody = """
            #!/bin/sh
            trap '' TERM
            echo "$$" > "\(pidFile.path)"
            while true; do /bin/sleep 0.1; done
            """
        try Data(scriptBody.utf8).write(to: helperScript)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperScript.path)

        let transport = MockLLMHTTPTransport()
        transport.enqueue(.success(HTTPResponse(statusCode: 200, data: Data("{\"status\":\"ok\"}".utf8))))
        try transport.enqueue(
            .success(HTTPResponse(statusCode: 200, data: makeChatCompletionJSON(content: "Готово.")))
        )

        let adapter = LocalLlamaHelperAdapter(
            modelURLProvider: { modelFile },
            helperURLProvider: { helperScript },
            idleUnloadInterval: 30,
            startupTimeout: 2,
            transport: transport
        )

        let context = AppContext(bundleIdentifier: "com.apple.notes", appName: "Notes")
        let result = try await adapter.process("готово", context: context, dictionary: [])
        #expect(result == "Готово.")

        let pid = try await waitForPIDFile(at: pidFile)
        await adapter.unload()
        #expect(await adapter.isHelperRunning == false)

        // Allow >250ms for SIGKILL escalation to terminate the stubborn helper.
        try await Task.sleep(for: .milliseconds(450))
        #expect(Darwin.kill(pid, 0) != 0)
    }

    @Test("LocalLlamaHelperAdapter prewarm starts helper once, serves subsequent process, and unloads on idle")
    func localLlamaPrewarmReusesHelper() async throws {
        let tempDir = try makePostProcessingTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let modelFile = tempDir.appendingPathComponent("qwen2.5-3b-instruct-q4_k_m.gguf")
        try Data("fake-gguf".utf8).write(to: modelFile)

        let helperScript = tempDir.appendingPathComponent("smoothsay-llm-prewarm")
        let scriptBody = "#!/bin/sh\ntrap 'exit 0' TERM\nsleep 10\n"
        try Data(scriptBody.utf8).write(to: helperScript)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperScript.path)

        let transport = MockLLMHTTPTransport()
        transport.enqueue(.success(HTTPResponse(statusCode: 200, data: Data("{\"status\":\"ok\"}".utf8))))
        try transport.enqueue(
            .success(HTTPResponse(statusCode: 200, data: makeChatCompletionJSON(content: "Prewarmed result.")))
        )

        let adapter = LocalLlamaHelperAdapter(
            modelURLProvider: { modelFile },
            helperURLProvider: { helperScript },
            idleUnloadInterval: 0.15,
            startupTimeout: 2,
            transport: transport
        )

        await adapter.prewarm()
        #expect(await adapter.isHelperRunning == true)
        #expect(transport.requests.count == 1)
        #expect(transport.requests[0].url?.path == "/health")

        let context = AppContext(bundleIdentifier: "com.apple.notes", appName: "Notes")
        let result = try await adapter.process("raw text", context: context, dictionary: [])
        #expect(result == "Prewarmed result.")
        #expect(transport.requests.count == 2)
        #expect(transport.requests[1].url?.path == "/v1/chat/completions")

        try await Task.sleep(for: .milliseconds(350))
        #expect(await adapter.isHelperRunning == false)
    }
}

private func waitForPIDFile(at url: URL) async throws -> Int32 {
    for _ in 0..<50 {
        if let raw = try? String(contentsOf: url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let pid = Int32(raw) {
            return pid
        }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Timed out waiting for helper PID file at \(url.path)")
    return -1
}
