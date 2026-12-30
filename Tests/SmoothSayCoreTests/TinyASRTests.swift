import Foundation
import SmoothSayCore
import Testing

@Suite("TinyASR Transcript Parser & Adapter")
struct TinyASRTests {
    @Test("Parser subtracts padding offset and clamps timestamps to zero")
    func testParseWordsSubtractsPaddingOffsetAndClampsToZero() {
        let json = """
        [
          {"text":"Привет,","start":0.10,"end":0.42},
          {"text":"мир!","start":0.50,"end":0.95}
        ]
        """
        let words = TinyASRTranscriptParser.parseWords(from: json, timestampOffset: 0.15)
        #expect(words.count == 2)
        #expect(words[0].text == "Привет,")
        #expect(words[0].start == 0.0)
        #expect(abs(words[0].end - 0.27) < 0.001)
        #expect(abs(words[1].start - 0.35) < 0.001)
        #expect(abs(words[1].end - 0.80) < 0.001)
        #expect(TinyASRTranscriptParser.joinText(from: words) == "Привет, мир!")
    }

    @Test("Segment builder splits on sentence punctuation and pauses longer than 0.8s")
    func testBuildSegmentsSplitsOnSentencePunctuationAndLongPauses() {
        let words = [
            TinyASRWord(text: "Hello", start: 0.0, end: 0.4),
            TinyASRWord(text: "world.", start: 0.45, end: 0.9),
            TinyASRWord(text: "Next", start: 1.0, end: 1.3),
            TinyASRWord(text: "part", start: 1.35, end: 1.6),
            TinyASRWord(text: "after", start: 2.7, end: 3.0),
            TinyASRWord(text: "pause", start: 3.05, end: 3.5),
        ]
        let segments = TinyASRTranscriptParser.buildSegments(from: words, maxPauseGap: 0.8)
        #expect(segments.count == 3)
        #expect(segments[0].text == "Hello world.")
        #expect(segments[0].startSeconds == 0.0)
        #expect(segments[0].endSeconds == 0.9)
        #expect(segments[1].text == "Next part")
        #expect(segments[1].startSeconds == 1.0)
        #expect(segments[1].endSeconds == 1.6)
        #expect(segments[2].text == "after pause")
        #expect(segments[2].startSeconds == 2.7)
        #expect(segments[2].endSeconds == 3.5)
    }

    @Test("Parser handles empty or malformed JSON gracefully")
    func testEmptyOrMalformedJSONReturnsEmpty() {
        #expect(TinyASRTranscriptParser.parseWords(from: "", timestampOffset: 0.15).isEmpty)
        #expect(TinyASRTranscriptParser.parseWords(from: "not-json", timestampOffset: 0.15).isEmpty)
        #expect(TinyASRTranscriptParser.buildSegments(from: []).isEmpty)
    }

    @Test("TinyASRAdapter returns empty transcript for empty audio without requiring model files")
    func testTranscribeEmptyAudioReturnsEmptyTranscript() async throws {
        let adapter = TinyASRAdapter(bundlePathsProvider: { nil })
        let empty = AudioBuffer(samples: [], sampleRate: 16_000)
        let result = try await adapter.transcribe(empty, context: STTContext())
        #expect(result.text.isEmpty)
        #expect(result.engineName == "tinyasr")
        #expect(result.segments.isEmpty)
    }

    @Test("TinyASRAdapter throws transcriptionFailed when model bundle is missing")
    func testTranscribeThrowsWhenBundleMissing() async {
        let adapter = TinyASRAdapter(bundlePathsProvider: { nil })
        let audio = AudioBuffer(samples: [Float](repeating: 0.01, count: 1600), sampleRate: 16_000)
        await #expect(throws: DictationError.self) {
            _ = try await adapter.transcribe(audio, context: STTContext())
        }
    }

    @Test("Language resolution matches supported codes case-insensitively and falls back for unsupported hints")
    func testLanguageResolutionFallsBackForUnsupportedHints() {
        let supported = ["en", "ru", "uk"]
        #expect(TinyASRAdapter.resolveExplicitLanguage(hint: "ru", supported: supported) == "ru")
        #expect(TinyASRAdapter.resolveExplicitLanguage(hint: "EN", supported: supported) == "en")
        #expect(TinyASRAdapter.resolveExplicitLanguage(hint: "ru-RU", supported: supported) == "ru")
        #expect(TinyASRAdapter.resolveExplicitLanguage(hint: "de", supported: supported) == nil)
        #expect(TinyASRAdapter.resolveExplicitLanguage(hint: nil, supported: supported) == nil)
        #expect(TinyASRAdapter.resolveExplicitLanguage(hint: "  ", supported: supported) == nil)
    }

    @Test("Leading silence padding prepends 150ms of zeros at 16kHz and preserves samples")
    func testPrependSilencePaddingAdds150msAndPreservesSamples() {
        let input: [Float] = [0.25, -0.5, 0.75]
        let padded = TinyASRAdapter.prependLeadingSilence(to: input, sampleRate: 16_000)
        #expect(padded.count == 2400 + 3)
        #expect(padded.prefix(2400).allSatisfy { $0 == 0 })
        #expect(Array(padded.suffix(3)) == input)
    }

    @Test("End-to-end TinyASRAdapter smoke test when local model env vars are provided")
    func testEndToEndTinyASRSmokeWhenConfigured() async throws {
        guard let modelsPath = ProcessInfo.processInfo.environment["SMOOTHSAY_TINYASR_TEST_MODELS"],
              let audioPath = ProcessInfo.processInfo.environment["SMOOTHSAY_TINYASR_TEST_AUDIO"] else {
            return
        }
        let paths = TinyASRBundlePaths.enRuUk(in: URL(fileURLWithPath: modelsPath, isDirectory: true))
        let adapter = TinyASRAdapter(bundlePathsProvider: { paths })
        defer { adapter.unloadImmediately() }

        let ruURL = URL(fileURLWithPath: audioPath, isDirectory: true).appendingPathComponent("01_ru_clean.wav")
        let ruBuffer = try await AudioFileDecoder.decodeTo16kHzMono(url: ruURL)
        let ruResult = try await adapter.transcribe(ruBuffer, context: STTContext(includeTimestamps: true))
        #expect(ruResult.language == "ru")
        #expect(ruResult.text.lowercased().contains("привет"))
        #expect(!ruResult.segments.isEmpty)
        #expect(ruResult.segments.allSatisfy { $0.startSeconds >= 0 && $0.endSeconds >= $0.startSeconds })

        let enURL = URL(fileURLWithPath: audioPath, isDirectory: true).appendingPathComponent("03_en_clean.wav")
        let enBuffer = try await AudioFileDecoder.decodeTo16kHzMono(url: enURL)
        let enResult = try await adapter.transcribe(enBuffer, context: STTContext(includeTimestamps: true))
        #expect(enResult.language == "en")
        #expect(enResult.text.lowercased().contains("good morning"))
        #expect(!enResult.segments.isEmpty)
    }
}
