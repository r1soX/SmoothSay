use crate::domain::{AppCategory, PostProcessingTone, TranslationMode};
use crate::prompts::{
    meeting_template_prompt, resolve_effective_tone, voice_command_system_prompt,
    voice_command_user_prompt, MeetingAITemplate,
};
use crate::redactor::{redact_secrets, restore_secrets};
use serde::{Deserialize, Serialize};
use std::time::Duration;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AIConfig {
    pub base_url: String,
    pub model: String,
    pub api_key: Option<String>,
}

#[derive(Serialize)]
struct ChatRequest<'a> {
    model: &'a str,
    temperature: f32,
    messages: Vec<ChatMessage<'a>>,
}

#[derive(Serialize)]
struct ChatMessage<'a> {
    role: &'a str,
    content: &'a str,
}

#[derive(Deserialize)]
struct ChatResponse {
    choices: Vec<ChatChoice>,
}

#[derive(Deserialize)]
struct ChatChoice {
    message: ChatMessageContent,
}

#[derive(Deserialize)]
struct ChatMessageContent {
    content: String,
}

pub fn polish_text(
    config: &AIConfig,
    text: &str,
    tone: PostProcessingTone,
    category: AppCategory,
    translation: TranslationMode,
) -> Result<String, String> {
    let effective = resolve_effective_tone(tone, category);
    let tone_instruction = match effective {
        PostProcessingTone::Professional => "Use a clear, polite, professional tone.",
        PostProcessingTone::Concise => "Be concise, technical, and direct. Remove filler words.",
        _ => "Keep a natural, clean conversational tone with proper punctuation and capitalization.",
    };
    let trans_instruction = match translation {
        TranslationMode::ToEnglish => " Translate the result into idiomatic English.",
        TranslationMode::ToRussian => " Translate the result into natural Russian.",
        TranslationMode::Disabled => " Preserve the original language.",
    };
    let system = format!(
        "You are SmoothSay, a dictation editor. Fix punctuation, grammar, and filler words without changing meaning. {tone_instruction}{trans_instruction} NEVER output Chinese characters unless the input is in Chinese. Return ONLY the final edited text."
    );
    run_chat_completion_guarded(config, &system, text, text)
}

pub fn run_meeting_template(
    config: &AIConfig,
    transcript: &str,
    template: MeetingAITemplate,
) -> Result<String, String> {
    run_chat_completion_guarded(config, meeting_template_prompt(template), transcript, transcript)
}

pub fn apply_voice_command(
    config: &AIConfig,
    selected_text: &str,
    spoken_instruction: &str,
    tone: PostProcessingTone,
    category: AppCategory,
) -> Result<String, String> {
    let system = voice_command_system_prompt(tone, category);
    let user = voice_command_user_prompt(selected_text, spoken_instruction);
    let combined_input = format!("{selected_text} {spoken_instruction}");
    run_chat_completion_guarded(config, &system, &user, &combined_input)
}

fn contains_cjk(s: &str) -> bool {
    s.chars().any(|c| {
        ('\u{4E00}'..='\u{9FFF}').contains(&c)
            || ('\u{3400}'..='\u{4DBF}').contains(&c)
            || ('\u{3000}'..='\u{303F}').contains(&c)
    })
}

fn input_requests_chinese(input: &str) -> bool {
    let low = input.to_lowercase();
    contains_cjk(input) || low.contains("китайск") || low.contains("chinese")
}

/// Guards against Qwen2.5-3B accidentally code-switching into Chinese characters on Russian/English input.
fn run_chat_completion_guarded(
    config: &AIConfig,
    system_prompt: &str,
    user_text: &str,
    source_context: &str,
) -> Result<String, String> {
    let first = run_chat_completion(config, system_prompt, user_text)?;
    if !contains_cjk(&first) || input_requests_chinese(source_context) {
        return Ok(first);
    }
    // Retry once with an explicit strict-Russian/English anti-CJK reminder
    let has_cyrillic = source_context
        .chars()
        .any(|c| ('\u{0400}'..='\u{04FF}').contains(&c));
    let strict_hint = if has_cyrillic {
        "ОТВЕЧАЙ СТРОГО НА РУССКОМ ЯЗЫКЕ! КАТЕГОРИЧЕСКИ ЗАПРЕЩЕНО использовать китайские иероглифы."
    } else {
        "RESPOND STRICTLY IN ENGLISH! NEVER use Chinese characters."
    };
    let retry_sys = format!("{system_prompt}\n\n{strict_hint}");
    let second = run_chat_completion(config, &retry_sys, user_text)?;
    if !contains_cjk(&second) {
        return Ok(second);
    }
    // Last-resort safety: strip stray CJK characters if the small local model still leaked any
    let cleaned: String = second
        .chars()
        .filter(|&c| {
            !(('\u{4E00}'..='\u{9FFF}').contains(&c)
                || ('\u{3400}'..='\u{4DBF}').contains(&c)
                || ('\u{3000}'..='\u{303F}').contains(&c))
        })
        .collect();
    Ok(cleaned.trim().to_string())
}

pub fn run_chat_completion(config: &AIConfig, system_prompt: &str, user_text: &str) -> Result<String, String> {
    let redacted = redact_secrets(user_text);
    let endpoint = format!("{}/v1/chat/completions", config.base_url.trim_end_matches('/'));
    let client = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(60))
        .build()
        .map_err(|e| format!("AI HTTP client error: {e}"))?;

    let mut req = client.post(&endpoint).json(&ChatRequest {
        model: &config.model,
        temperature: 0.2,
        messages: vec![
            ChatMessage { role: "system", content: system_prompt },
            ChatMessage { role: "user", content: &redacted.redacted },
        ],
    });
    if let Some(key) = config.api_key.as_deref().map(str::trim).filter(|k| !k.is_empty()) {
        req = req.bearer_auth(key);
    }

    let resp = req.send().map_err(|e| format!("AI request failed: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("AI server returned HTTP {}", resp.status()));
    }
    let body: ChatResponse = resp.json().map_err(|e| format!("Invalid AI JSON response: {e}"))?;
    let raw = body
        .choices
        .into_iter()
        .next()
        .map(|c| c.message.content.trim().to_string())
        .unwrap_or_default();
    Ok(restore_secrets(&raw, &redacted.mapping))
}
