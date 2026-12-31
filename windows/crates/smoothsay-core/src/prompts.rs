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

pub fn voice_command_user_prompt(selected_text: &str, spoken_instruction: &str) -> String {
    let clean_selection = selected_text
        .replace("</selected_text>", "")
        .replace("<selected_text>", "");
    let clean_instruction = spoken_instruction
        .replace("</instruction>", "")
        .replace("<instruction>", "");
    format!(
        "<selected_text>\n{clean_selection}\n</selected_text>\n<instruction>\n{clean_instruction}\n</instruction>\nReturn ONLY the transformed text without commentary."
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
