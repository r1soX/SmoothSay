import Foundation

/// One-click local AI templates for completed meeting and file transcripts.
public enum MeetingAITemplate: String, CaseIterable, Identifiable, Sendable {
    case summary
    case actionItems
    case followUpEmail

    public var id: String { rawValue }

    /// Builds the system prompt for transforming a transcript using this template.
    public func systemPrompt(isRussian: Bool) -> String {
        switch self {
        case .summary:
            if isRussian {
                return """
                Сделай чёткое и структурированное саммари расшифровки на русском языке:
                1) **Главное** (2–4 предложения)
                2) **Ключевые решения и выводы** (маркированный список)
                Отвечай кратко, по делу, без воды и выдумывания фактов.
                """
            }
            return """
            Create a crisp, structured summary of the transcript:
            1) **Overview** (2–4 sentences)
            2) **Key Decisions & Takeaways** (bullet list)
            Be concise, factual, and do not invent details.
            """
        case .actionItems:
            if isRussian {
                return """
                Выпиши из расшифровки только конкретные задачи и договорённости (Action Items) на русском языке:
                - Используй формат чек-листа `- [ ] Задача (ответственный / срок, если упомянуты)`.
                - Если явных задач нет, честно напиши «Конкретных задач в расшифровке не обнаружено».
                """
            }
            return """
            Extract concrete action items and commitments from the transcript:
            - Format as a checklist `- [ ] Task (owner / deadline if mentioned)`.
            - If no clear tasks were mentioned, state that briefly.
            """
        case .followUpEmail:
            if isRussian {
                return """
                Напиши готовое короткое письмо-итоги (Follow-up) по результатам созвона на русском языке:
                - Тема письма
                - Вежливое приветствие
                - Краткие итоги и следующие шаги списком
                - Лаконичная подпись
                Пиши естественно и профессионально, без лишнего канцелярита.
                """
            }
            return """
            Draft a concise, ready-to-send follow-up email based on the meeting transcript:
            - Subject line
            - Brief greeting
            - Key outcomes and next steps as bullet points
            - Concise sign-off
            Keep the tone natural, clear, and professional.
            """
        }
    }
}

public extension PromptProfiles {
    /// Generates the system prompt for Voice Command Mode (editing selected text via spoken instruction).
    static func voiceCommandSystemPrompt(
        for category: AppCategory,
        dictionary: [DictionaryEntry] = [],
        tone: PostProcessingTone = .natural
    ) -> String {
        var sections = [
            """
            You are an inline voice text editor. The user has highlighted existing text inside \
            <selected_text> and spoken an editing command inside <voice_command>. \
            Apply the user's instruction accurately to the selected text (e.g. rewrite, shorten, \
            translate, fix grammar, change tone, format as bullets, or draft a reply). \
            Preserve any __SECRET_...__ placeholders verbatim. \
            Return ONLY the final replacement text with no preamble, explanation, or surrounding quotes.
            """,
        ]

        let effectiveTone = resolvedTone(for: category, configured: tone)
        if effectiveTone != .natural {
            sections.append("Default tone preference unless overridden by the command: \(effectiveTone.rawValue).")
        }

        if !dictionary.isEmpty {
            let terms = dictionary.map { entry in
                let cleanTerm = entry.term.replacingOccurrences(of: "\n", with: " ")
                if let replacement = entry.replacement {
                    return "- \(cleanTerm) -> \(replacement.replacingOccurrences(of: "\n", with: " "))"
                }
                return "- \(cleanTerm)"
            }
            sections.append("Preferred terminology:\n" + terms.joined(separator: "\n"))
        }

        return sections.joined(separator: "\n\n")
    }

    /// Wraps selected text and spoken voice instruction in explicit XML delimiters.
    static func voiceCommandUserPrompt(selectedText: String, instruction: String) -> String {
        let safeSelected = selectedText
            .replacingOccurrences(of: "</selected_text>", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "<selected_text>", with: "", options: .caseInsensitive)
        let safeInstruction = instruction
            .replacingOccurrences(of: "</voice_command>", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "<voice_command>", with: "", options: .caseInsensitive)
        return """
        <selected_text>
        \(safeSelected)
        </selected_text>

        <voice_command>
        \(safeInstruction)
        </voice_command>
        """
    }
}
