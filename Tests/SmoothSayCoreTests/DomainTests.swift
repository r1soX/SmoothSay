import Foundation
import Testing
@testable import SmoothSayCore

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

    @Test("DictationError provides non-empty localized descriptions for every case")
    func testDictationErrorDescriptions() {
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
}
