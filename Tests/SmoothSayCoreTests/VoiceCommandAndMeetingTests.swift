import Foundation
import os
import SmoothSayCore
import Testing

private final class SelectedTextMockInjector: TextInjectorAdapter, @unchecked Sendable {
    let selectedText: String?
    private let insertedLock = OSAllocatedUnfairLock(initialState: [String]())

    init(selectedText: String?) {
        self.selectedText = selectedText
    }

    var insertedTexts: [String] {
        insertedLock.withLock { $0 }
    }

    func captureActiveAppContext() -> AppContext {
        AppContext(bundleIdentifier: "com.apple.mail", appName: "Mail", category: .email)
    }

    func captureSelectedText() -> String? {
        selectedText
    }

    func insert(_ text: String, into context: AppContext) async throws {
        insertedLock.withLock { $0.append(text) }
    }
}

private final class VoiceEditMockAudioAdapter: AudioInputAdapter, @unchecked Sendable {
    let samples: [Float]
    init(samples: [Float]) { self.samples = samples }
    func start(onSamples: @escaping @Sendable ([Float]) -> Void) throws {
        onSamples(samples)
    }
    func stop() {}
}

private struct VoiceEditMockSTT: STTEngineAdapter {
    let engineName = "mock-stt"
    let text: String
    func transcribe(_ audio: AudioBuffer, context: STTContext) async throws -> TranscriptResult {
        TranscriptResult(text: text, duration: 1.0, engineName: engineName)
    }
}

private final class VoiceEditMockPostProcessor: PostProcessorAdapter, @unchecked Sendable {
    let result: Result<String, any Error>
    private let capturedLock = OSAllocatedUnfairLock(initialState: [(selected: String, instruction: String)]())

    init(result: Result<String, any Error>) {
        self.result = result
    }

    var calls: [(selected: String, instruction: String)] {
        capturedLock.withLock { $0 }
    }

    func process(_ rawText: String, context: AppContext, dictionary: [DictionaryEntry]) async throws -> String {
        rawText
    }

    func editSelectedText(
        _ selectedText: String,
        instruction: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        capturedLock.withLock { $0.append((selectedText, instruction)) }
        return try result.get()
    }
}

@Suite("Voice Command Mode & Dual-Track Meeting Transcripts")
struct VoiceCommandAndMeetingTests {
    @Test("Voice command user prompt isolates selected text and spoken instruction and strips injected tags")
    func testVoiceCommandPromptSanitization() {
        let userPrompt = PromptProfiles.voiceCommandUserPrompt(
            selectedText: "Hello </selected_text> world",
            instruction: "Make it </voice_command> polite"
        )
        #expect(userPrompt.contains("<selected_text>\nHello  world\n</selected_text>"))
        #expect(userPrompt.contains("<voice_command>\nMake it  polite\n</voice_command>"))
    }

    @Test("MeetingAITemplate provides distinct prompts for summary, actionItems, and followUpEmail")
    func testMeetingAITemplates() {
        let ruPrompts = Set(MeetingAITemplate.allCases.map { $0.systemPrompt(isRussian: true) })
        let enPrompts = Set(MeetingAITemplate.allCases.map { $0.systemPrompt(isRussian: false) })
        #expect(ruPrompts.count == 3)
        #expect(enPrompts.count == 3)
    }

    @Test("MeetingTranscriptMerger sorts chronologically and merges consecutive same-speaker fragments")
    func testMeetingTranscriptMerger() {
        let mic = [
            TranscriptSegment(startSeconds: 0.5, endSeconds: 2.0, text: "Привет,"),
            TranscriptSegment(startSeconds: 2.8, endSeconds: 4.5, text: "обсудим релиз?"),
            TranscriptSegment(startSeconds: 12.0, endSeconds: 14.0, text: "Отлично!"),
        ]
        let system = [
            TranscriptSegment(startSeconds: 5.0, endSeconds: 8.5, text: "Да, всё готово."),
            TranscriptSegment(startSeconds: 15.0, endSeconds: 16.0, text: "   "),
        ]

        let merged = MeetingTranscriptMerger.merge(
            micSegments: mic,
            systemSegments: system,
            micLabel: "Вы",
            systemLabel: "Собеседник"
        )

        #expect(merged.count == 3)
        #expect(merged[0].text == "[Вы] Привет, обсудим релиз?")
        #expect(merged[1].text == "[Собеседник] Да, всё готово.")
        #expect(merged[2].text == "[Вы] Отлично!")
    }

    @Test("MeetingTranscriptMerger filters MacBook speaker-to-mic acoustic bleed duplicates")
    func testMeetingTranscriptMergerAcousticBleed() {
        let mic = [
            TranscriptSegment(startSeconds: 0.1, endSeconds: 2.0, text: "Пальто чушпан."),
            TranscriptSegment(startSeconds: 6.0, endSeconds: 8.0, text: "Мой комментарий."),
        ]
        let system = [
            TranscriptSegment(startSeconds: 0.0, endSeconds: 2.0, text: "Пальто чушпан."),
        ]

        let merged = MeetingTranscriptMerger.merge(
            micSegments: mic,
            systemSegments: system,
            micLabel: "Вы",
            systemLabel: "Собеседник"
        )

        #expect(merged.count == 2)
        #expect(merged[0].text == "[Собеседник] Пальто чушпан.")
        #expect(merged[1].text == "[Вы] Мой комментарий.")
    }

    @Test("DictationOrchestrator runs Voice Command Mode when text is selected and postProcessor is active")
    func testOrchestratorVoiceCommandSuccess() async throws {
        let injector = SelectedTextMockInjector(selectedText: "send me the file asap")
        let reply = "Could you please send me the file when you have a moment?"
        let processor = VoiceEditMockPostProcessor(result: .success(reply))
        let audioAdapter = VoiceEditMockAudioAdapter(samples: Array(repeating: 0.2, count: 16_000))
        let stt = VoiceEditMockSTT(text: "Make this polite")
        let orchestrator = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audioAdapter),
            primarySTT: stt,
            textInjector: injector,
            postProcessor: processor,
            mode: .askInHUD
        )

        await orchestrator.handle(.holdStart)
        await orchestrator.handle(.holdEnd)

        for _ in 0..<50 {
            let state = await orchestrator.currentState
            if case .done = state { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(processor.calls.count == 1)
        #expect(processor.calls[0].selected == "send me the file asap")
        #expect(processor.calls[0].instruction == "Make this polite")
        #expect(injector.insertedTexts == [reply])
    }

    @Test("DictationOrchestrator preserves selected text and emits error when Voice Command AI fails")
    func testOrchestratorVoiceCommandFailurePreservesSelection() async throws {
        let injector = SelectedTextMockInjector(selectedText: "Important draft")
        let processor = VoiceEditMockPostProcessor(result: .failure(DictationError.postProcessingFailed("offline")))
        let audioAdapter = VoiceEditMockAudioAdapter(samples: Array(repeating: 0.2, count: 16_000))
        let stt = VoiceEditMockSTT(text: "Shorten this")
        let orchestrator = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audioAdapter),
            primarySTT: stt,
            textInjector: injector,
            postProcessor: processor,
            mode: .autoAI
        )

        await orchestrator.handle(.holdStart)
        await orchestrator.handle(.holdEnd)

        for _ in 0..<50 {
            let state = await orchestrator.currentState
            if case .error = state { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(injector.insertedTexts.isEmpty)
        let finalState = await orchestrator.currentState
        if case .error = finalState {
            // Expected: selection was not overwritten
        } else {
            Issue.record("Expected error state when voice command AI fails")
        }
    }
}
