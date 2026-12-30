import Foundation
import Testing
import SmoothSayCore

@Suite("Core Domain Types")
struct DomainTests {
    @Test("DictationState.isActive distinguishes active pipeline states from terminal/idle states")
    func testDictationStateIsActive() {
        #expect(DictationState.recording(level: 0.5).isActive == true)
        #expect(DictationState.transcribing.isActive == true)
        #expect(DictationState.polishing.isActive == true)
        #expect(DictationState.inserting.isActive == true)

        #expect(DictationState.idle.isActive == false)
        #expect(DictationState.done(preview: "ok").isActive == false)
        #expect(DictationState.error(.cancelled).isActive == false)
    }

    @Test("AppContext categorizes macOS bundle identifiers accurately and case-insensitively")
    func testAppContextCategorization() {
        #expect(AppContext.categorize(bundleIdentifier: "com.apple.dt.Xcode") == .codeAndTerminal)
        #expect(AppContext.categorize(bundleIdentifier: "com.microsoft.VSCode") == .codeAndTerminal)
        #expect(AppContext.categorize(bundleIdentifier: "com.apple.Terminal") == .codeAndTerminal)

        #expect(AppContext.categorize(bundleIdentifier: "ru.keepcoder.Telegram") == .messenger)
        #expect(AppContext.categorize(bundleIdentifier: "com.tinyspeck.slackmacgap") == .messenger)

        #expect(AppContext.categorize(bundleIdentifier: "com.apple.mail") == .email)

        #expect(AppContext.categorize(bundleIdentifier: "com.apple.Notes") == .notes)
        #expect(AppContext.categorize(bundleIdentifier: "md.obsidian") == .notes)

        #expect(AppContext.categorize(bundleIdentifier: nil) == .general)
        #expect(AppContext.categorize(bundleIdentifier: "") == .general)
        #expect(AppContext.categorize(bundleIdentifier: "   ") == .general)
        #expect(AppContext.categorize(bundleIdentifier: "com.unknown.app") == .general)

        #expect(AppContext.categorize(bundleIdentifier: "COM.APPLE.DT.XCODE") == .codeAndTerminal)
        #expect(AppContext.categorize(bundleIdentifier: "com.jetbrains.intellij") == .codeAndTerminal)
        #expect(AppContext.category(forBundleIdentifier: "  com.apple.Notes  ") == .notes)

        let context = AppContext(bundleIdentifier: "com.apple.dt.Xcode", appName: "Xcode")
        #expect(context.category == .codeAndTerminal)

        let explicit = AppContext(bundleIdentifier: "com.unknown.app", appName: "Custom", category: .email)
        #expect(explicit.category == .email)
    }

    @Test("DictionaryEntry trims whitespace and rejects empty terms")
    func testDictionaryEntryValidation() {
        let valid = DictionaryEntry(term: "  whisper.cpp  ", replacement: "  WhisperCpp  ")
        #expect(valid != nil)
        #expect(valid?.term == "whisper.cpp")
        #expect(valid?.replacement == "WhisperCpp")

        let blankReplacement = DictionaryEntry(term: "SmoothSay", replacement: "   \n\t ")
        #expect(blankReplacement != nil)
        #expect(blankReplacement?.term == "SmoothSay")
        #expect(blankReplacement?.replacement == nil)

        #expect(DictionaryEntry(term: "") == nil)
        #expect(DictionaryEntry(term: "   \t\n  ") == nil)
    }

    @Test("DictionaryEntry Codable round-trip normalizes fields and rejects empty terms")
    func testDictionaryEntryCodable() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let originalID = UUID()
        let entry = try #require(DictionaryEntry(id: originalID, term: "  SmoothSay  ", replacement: "  smooth say  "))
        let encoded = try encoder.encode(entry)
        let decoded = try decoder.decode(DictionaryEntry.self, from: encoded)
        #expect(decoded == entry)
        #expect(decoded.id == originalID)
        #expect(decoded.term == "SmoothSay")
        #expect(decoded.replacement == "smooth say")

        let untrimmedJSON = Data(
            """
            {"id":"\(originalID.uuidString)","term":"  whisper.cpp  ","replacement":"  WhisperCpp  "}
            """.utf8
        )
        let normalizedDecoded = try decoder.decode(DictionaryEntry.self, from: untrimmedJSON)
        #expect(normalizedDecoded.term == "whisper.cpp")
        #expect(normalizedDecoded.replacement == "WhisperCpp")

        let blankReplacementJSON = Data(
            """
            {"id":"\(originalID.uuidString)","term":"SmoothSay","replacement":"   \\n\\t "}
            """.utf8
        )
        let decodedBlankReplacement = try decoder.decode(DictionaryEntry.self, from: blankReplacementJSON)
        #expect(decodedBlankReplacement.term == "SmoothSay")
        #expect(decodedBlankReplacement.replacement == nil)

        for invalidTerm in ["", "   \t\n  "] {
            let encodedTermData = try encoder.encode(invalidTerm)
            let escapedTerm = try #require(String(bytes: encodedTermData, encoding: .utf8))
            let invalidJSON = Data(
                """
                {"id":"\(originalID.uuidString)","term":\(escapedTerm),"replacement":null}
                """.utf8
            )
            #expect(throws: DecodingError.self) {
                try decoder.decode(DictionaryEntry.self, from: invalidJSON)
            }
        }
    }

    @Test("AppContext and AppCategory support Codable round-trip")
    func testAppContextCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for category in AppCategory.allCases {
            let categoryData = try encoder.encode(category)
            let decodedCategory = try decoder.decode(AppCategory.self, from: categoryData)
            #expect(decodedCategory == category)
        }

        let context = AppContext(bundleIdentifier: "com.apple.dt.Xcode", appName: "Xcode")
        let contextData = try encoder.encode(context)
        let decodedContext = try decoder.decode(AppContext.self, from: contextData)
        #expect(decodedContext == context)

        let nilBundleContext = AppContext(bundleIdentifier: nil, appName: "Unknown", category: .general)
        let nilBundleData = try encoder.encode(nilBundleContext)
        let decodedNilBundle = try decoder.decode(AppContext.self, from: nilBundleData)
        #expect(decodedNilBundle == nilBundleContext)
    }

    @Test("DictationError provides non-empty localized descriptions for every case")
    func testDictationErrorDescriptions() {
        #expect(
            DictationError.audioCaptureFailed("  device disconnected  ").errorDescription
                == "Audio capture failed: device disconnected"
        )
        #expect(DictationError.audioCaptureFailed("").errorDescription == "Audio capture failed.")
        #expect(DictationError.audioCaptureFailed("   \n\t ").errorDescription == "Audio capture failed.")

        let allCases: [DictationError] = [
            .microphonePermissionDenied,
            .accessibilityPermissionDenied,
            .audioCaptureFailed("device disconnected"),
            .audioCaptureFailed(""),
            .recordingTooShort,
            .transcriptionFailed("timeout"),
            .transcriptionFailed(""),
            .postProcessingFailed("model crashed"),
            .postProcessingFailed(""),
            .insertionFailed("pasteboard busy"),
            .insertionFailed(""),
            .cancelled
        ]

        for error in allCases {
            let description = error.errorDescription
            #expect(description != nil)
            #expect(description?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        }
    }

    @Test("SnippetReplacer expands multi-word Russian and English snippets with word boundaries")
    func testSnippetReplacerExpandsSafely() throws {
        let entries = try [
            #require(DictionaryEntry(term: "моя почта", replacement: "vlad@smoothsay.app")),
            #require(DictionaryEntry(term: "моя рабочая почта", replacement: "work@smoothsay.app")),
            #require(DictionaryEntry(term: "кот", replacement: "собака")),
            #require(DictionaryEntry(term: "price tag", replacement: "$100\\USD")),
            #require(DictionaryEntry(term: "SmoothSay", replacement: nil)),
        ]

        let input = "Напиши на Моя рабочая почта или на моя почта. Который кот? Price tag!"
        let output = SnippetReplacer.apply(to: input, entries: entries)
        #expect(output == "Напиши на work@smoothsay.app или на vlad@smoothsay.app. Который собака? $100\\USD!")
    }

    @Test("TranscriptExporter formats SRT, VTT, Markdown, plain text, and valid PDF bytes")
    func testTranscriptExporterFormats() {
        let segments = [
            TranscriptSegment(startSeconds: 0.5, endSeconds: 3.25, text: "Привет, команда."),
            TranscriptSegment(startSeconds: 65.0, endSeconds: 70.125, text: "Обсудим релиз."),
        ]

        let srt = TranscriptExporter.formatSRT(segments: segments, fallbackText: "")
        #expect(srt.contains("1\n00:00:00,500 --> 00:00:03,250\nПривет, команда."))
        #expect(srt.contains("2\n00:01:05,000 --> 00:01:10,125\nОбсудим релиз."))

        let vtt = TranscriptExporter.formatVTT(segments: segments, fallbackText: "")
        #expect(vtt.hasPrefix("WEBVTT\n\n"))
        #expect(vtt.contains("00:00:00.500 --> 00:00:03.250\nПривет, команда."))

        let markdown = TranscriptExporter.formatMarkdown(
            title: "Meeting",
            text: "Full text",
            segments: segments,
            summary: "- Release ready"
        )
        #expect(markdown.contains("# Meeting"))
        #expect(markdown.contains("## Summary"))
        #expect(markdown.contains("- **01:05** Обсудим релиз."))

        let pdfData = TranscriptExporter.renderPDFData(
            title: "Meeting",
            text: "Full text",
            segments: segments,
            summary: "- Release ready"
        )
        #expect(pdfData.starts(with: Data("%PDF-".utf8)))
    }
}
