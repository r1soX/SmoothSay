use crate::domain::{AppCategory, PostProcessingTone};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MeetingAITemplate {
    Summary,
    ActionItems,
    FollowUpEmail,
}

pub fn resolve_effective_tone(tone: PostProcessingTone, category: AppCategory) -> PostProcessingTone {
    match tone {
        PostProcessingTone::Auto => match category {
            AppCategory::Mail => PostProcessingTone::Professional,
            AppCategory::Code => PostProcessingTone::Concise,
            AppCategory::Chat | AppCategory::Document | AppCategory::Other => PostProcessingTone::Natural,
        },
        other => other,
    }
}

pub fn voice_command_system_prompt(tone: PostProcessingTone, category: AppCategory) -> String {
    let effective = resolve_effective_tone(tone, category);
    let tone_hint = match effective {
        PostProcessingTone::Professional => " Default tone preference unless overridden by the command: professional.",
        PostProcessingTone::Concise => " Default tone preference unless overridden by the command: concise.",
        _ => "",
    };
    format!(
        "You are an inline voice text editor. The user has highlighted existing text inside <selected_text> and spoken an editing command inside <voice_command>. Apply the user's instruction accurately to the selected text (e.g. rewrite, expand, shorten, translate, fix grammar, change tone, format as bullets, or draft a reply). CRITICAL LANGUAGE RULE: Keep the exact same language as <selected_text> (Russian -> Russian, English -> English) unless <voice_command> explicitly asks to translate to another language. NEVER output Chinese characters or switch to Chinese. Preserve any __SECRET_...__ placeholders verbatim.{tone_hint} Return ONLY the final replacement text with no preamble, explanation, or surrounding quotes."
    )
}

pub fn voice_command_user_prompt(selected_text: &str, spoken_instruction: &str) -> String {
    let clean_selection = selected_text
        .replace("</selected_text>", "")
        .replace("<selected_text>", "");
    let clean_instruction = spoken_instruction
        .replace("</voice_command>", "")
        .replace("<voice_command>", "");
    format!(
        "<selected_text>\n{clean_selection}\n</selected_text>\n\n<voice_command>\n{clean_instruction}\n</voice_command>"
    )
}

pub fn meeting_template_prompt(template: MeetingAITemplate) -> &'static str {
    match template {
        MeetingAITemplate::Summary => {
            "Summarize this meeting transcript into concise key points and decisions. Preserve the original language."
        }
        MeetingAITemplate::ActionItems => {
            "Extract concrete action items with owners (e.g. [You], [Other]) and deadlines if mentioned. Preserve the original language."
        }
        MeetingAITemplate::FollowUpEmail => {
            "Draft a concise, ready-to-send follow-up email summarizing agreements and next steps. Preserve the original language."
        }
    }
}
