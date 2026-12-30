import Foundation

/// Builds contextual system/user prompts and enforces output guardrails on LLM responses.
public enum PromptProfiles {
    private static let preambleRegex: NSRegularExpression? = {
        let phrases = [
            "конечно,\\s*вот\\s+исправленный\\s+текст",
            "конечно,\\s*вот\\s+текст",
            "вот\\s+исправленный\\s+текст",
            "исправленный\\s+текст",
            "вот\\s+очищенный\\s+текст",
            "очищенный\\s+текст",
            "вот\\s+отредактированный\\s+текст",
            "отредактированный\\s+текст",
            "вот\\s+улучшенный\\s+текст",
            "улучшенный\\s+текст",
            "вот\\s+результат",
            "результат",
            "sure,?\\s+here(?:'s|\\s+is)\\s+the\\s+cleaned\\s+text",
            "here(?:'s|\\s+is)\\s+the\\s+cleaned\\s+text",
            "sure,?\\s+here(?:'s|\\s+is)\\s+the\\s+corrected\\s+text",
            "here(?:'s|\\s+is)\\s+the\\s+corrected\\s+text",
            "here(?:'s|\\s+is)\\s+the\\s+edited\\s+text",
            "here(?:'s|\\s+is)\\s+the\\s+improved\\s+text",
            "cleaned\\s+text",
            "corrected\\s+text",
            "edited\\s+text",
            "output",
        ]
        let pattern = "^(?i)(?:" + phrases.joined(separator: "|") + ")(?::\\s*|\\s*\\n+)"
        return try? NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let quotePairs: [(open: String, close: String)] = [
        ("\"", "\""),
        ("'", "'"),
        ("«", "»"),
        ("“", "”"),
        ("‘", "’"),
    ]

    /// Generates the system prompt tailored to the active application category, writing tone, and dictionary.
    public static func systemPrompt(
        for category: AppCategory,
        dictionary: [DictionaryEntry] = [],
        tone: PostProcessingTone = .natural
    ) -> String {
        var sections = [
            """
            You are a dictation text editor. Clean up the user's dictated transcript by fixing \
            punctuation, capitalization, grammar, and speech disfluencies while preserving the \
            original language (Russian, English, or mixed RU+EN) and exact meaning. \
            Preserve any __SECRET_...__ placeholders verbatim. \
            Return ONLY the cleaned text with no preamble, explanation, or surrounding quotes.
            """,
            categoryGuidance(for: category),
        ]

        let effectiveTone = resolvedTone(for: category, configured: tone)
        if let toneInstruction = toneGuidance(for: effectiveTone) {
            sections.append(toneInstruction)
        }

        if !dictionary.isEmpty {
            let lines = dictionary.map { entry -> String in
                let term = sanitizeDictionaryToken(entry.term)
                if let replacement = entry.replacement {
                    return "- \(term) -> \(sanitizeDictionaryToken(replacement))"
                }
                return "- \(term)"
            }
            sections.append(
                "Preferred vocabulary and spellings (preserve or normalize as specified):\n"
                    + lines.joined(separator: "\n")
            )
        }

        return sections.joined(separator: "\n\n")
    }

    /// Generates the system prompt for translating dictated text into English or Russian
    /// while cleaning up disfluencies and honoring writing tone and dictionary terms.
    public static func translationSystemPrompt(
        target: TranslationMode,
        category: AppCategory,
        dictionary: [DictionaryEntry] = [],
        tone: PostProcessingTone = .natural
    ) -> String {
        let targetLanguage: String
        switch target {
        case .toEnglish:
            targetLanguage = "natural, idiomatic English"
        case .toRussian:
            targetLanguage = "natural, idiomatic Russian"
        case .off:
            return systemPrompt(for: category, dictionary: dictionary, tone: tone)
        }

        var sections = [
            """
            You are a dictation translator and editor. Translate the user's dictated transcript \
            into \(targetLanguage), fixing punctuation, grammar, and speech disfluencies while \
            preserving the exact meaning. Preserve any __SECRET_...__ placeholders verbatim. \
            Return ONLY the translated text with no preamble, explanation, or surrounding quotes.
            """,
            categoryGuidance(for: category),
        ]

        let effectiveTone = resolvedTone(for: category, configured: tone)
        if let toneInstruction = toneGuidance(for: effectiveTone) {
            sections.append(toneInstruction)
        }

        if !dictionary.isEmpty {
            let lines = dictionary.map { entry -> String in
                let term = sanitizeDictionaryToken(entry.term)
                if let replacement = entry.replacement {
                    return "- \(term) -> \(sanitizeDictionaryToken(replacement))"
                }
                return "- \(term)"
            }
            sections.append(
                "Preferred vocabulary and spellings (preserve product/technical terms where appropriate):\n"
                    + lines.joined(separator: "\n")
            )
        }

        return sections.joined(separator: "\n\n")
    }

    /// Wraps raw dictated text in explicit XML delimiters to isolate untrusted speech content.
    public static func userPrompt(for rawText: String) -> String {
        let escaped = rawText
            .replacingOccurrences(of: "</transcript>", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "<transcript>", with: "", options: .caseInsensitive)
        return "<transcript>\n\(escaped)\n</transcript>"
    }

    private static func sanitizeDictionaryToken(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strips chat preambles, echoed tags, and wrapping quotes, falling back to `rawFallback`
    /// when the output is empty or shows runaway length hallucination (>3x raw length).
    public static func sanitizeLLMOutput(_ output: String, rawFallback: String) -> String {
        var cleaned = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return rawFallback
        }

        cleaned = stripEchoedTranscriptTags(cleaned)
        cleaned = stripPreambles(cleaned)
        cleaned = stripEchoedTranscriptTags(cleaned)
        cleaned = stripWrappingCodeFenceIfNeeded(cleaned, rawFallback: rawFallback)
        cleaned = stripWrappingQuotesIfNeeded(cleaned, rawFallback: rawFallback)
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleaned.isEmpty else {
            return rawFallback
        }

        let rawTrimmed = rawFallback.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawTrimmed.isEmpty && cleaned.count > rawTrimmed.count * 3 {
            return rawFallback
        }

        return cleaned
    }

    private static func categoryGuidance(for category: AppCategory) -> String {
        switch category {
        case .messenger:
            return """
                Context: Chat / Messenger. Keep the tone natural and concise, use light everyday \
                punctuation, and do not add formal email greetings or sign-offs.
                """
        case .email:
            return """
                Context: Email client. Format into clear, polite paragraphs with standard business \
                punctuation and proper spacing for any spoken greetings or sign-offs.
                """
        case .codeAndTerminal:
            return """
                Context: Code editor / Terminal. Preserve all code identifiers, symbol names, \
                file paths, CLI commands, flags, and technical terms verbatim without translating them.
                """
        case .notes:
            return """
                Context: Notes / Writing app. Produce clean, well-structured prose and preserve \
                Markdown lists or headings when implied by enumerations.
                """
        case .general:
            return """
                Context: General text field. Produce clear, well-punctuated, natural prose \
                faithful to the speaker's intent.
                """
        }
    }

    private static func stripEchoedTranscriptTags(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.lowercased().hasPrefix("<transcript>") {
            result = String(result.dropFirst("<transcript>".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if result.lowercased().hasSuffix("</transcript>") {
            result = String(result.dropLast("</transcript>".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    private static func stripPreambles(_ text: String) -> String {
        guard let regex = preambleRegex else {
            return text
        }
        var current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while !current.isEmpty {
            let fullRange = NSRange(current.startIndex..<current.endIndex, in: current)
            guard let match = regex.firstMatch(in: current, options: [], range: fullRange),
                  let swiftRange = Range(match.range, in: current),
                  swiftRange.lowerBound == current.startIndex else {
                break
            }
            current = String(current[swiftRange.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return current
    }

    private static func stripWrappingCodeFenceIfNeeded(_ text: String, rawFallback: String) -> String {
        let rawTrimmed = rawFallback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTrimmed.hasPrefix("```"),
              text.hasPrefix("```"),
              text.hasSuffix("```"),
              text.count >= 6 else {
            return text
        }

        var inner = String(text.dropFirst(3).dropLast(3))
        if let firstNewline = inner.firstIndex(of: "\n") {
            let header = inner[..<firstNewline].trimmingCharacters(in: .whitespaces)
            if header.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) {
                inner = String(inner[inner.index(after: firstNewline)...])
            }
        }
        return inner.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripWrappingQuotesIfNeeded(_ text: String, rawFallback: String) -> String {
        let rawTrimmed = rawFallback.trimmingCharacters(in: .whitespacesAndNewlines)
        var current = text.trimmingCharacters(in: .whitespacesAndNewlines)

        for pair in quotePairs {
            let rawWasWrapped = rawTrimmed.hasPrefix(pair.open) && rawTrimmed.hasSuffix(pair.close)
            if !rawWasWrapped,
               current.count >= pair.open.count + pair.close.count,
               current.hasPrefix(pair.open),
               current.hasSuffix(pair.close) {
                current = String(
                    current.dropFirst(pair.open.count).dropLast(pair.close.count)
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        return current
    }
}

public extension PromptProfiles {
    /// Resolves `.auto` tone based on the active macOS application category.
    static func resolvedTone(
        for category: AppCategory,
        configured: PostProcessingTone
    ) -> PostProcessingTone {
        guard configured == .auto else { return configured }
        switch category {
        case .email:
            return .professional
        case .codeAndTerminal:
            return .concise
        case .messenger, .notes, .general:
            return .natural
        }
    }

    internal static func toneGuidance(for tone: PostProcessingTone) -> String? {
        switch tone {
        case .auto, .natural:
            return nil
        case .professional:
            return "Tone: Clear, polished, and professional business style while staying faithful to the meaning."
        case .concise:
            return "Tone: Concise and direct. Tighten wordiness and filler while keeping every key fact intact."
        }
    }
}
