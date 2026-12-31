use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum STTEngineKind {
    Whisper,
    TinyASR,
    Parakeet,
    LocalLLM,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AppCategory {
    Mail,
    Code,
    Chat,
    Document,
    Other,
}

impl AppCategory {
    /// Classifies a Windows executable name (e.g. `OUTLOOK.EXE`, `Code.exe`, `Telegram.exe`).
    pub fn from_process_name(name: &str) -> Self {
        let lower = name.trim().to_ascii_lowercase();
        let stem = lower.strip_suffix(".exe").unwrap_or(&lower);
        match stem {
            "outlook" | "olk" | "thunderbird" | "hxmail" => Self::Mail,
            "code" | "cursor" | "windsurf" | "devenv" | "idea64" | "rider64" | "pycharm64"
            | "windowsterminal" | "wt" | "powershell" | "pwsh" | "cmd" => Self::Code,
            "telegram" | "slack" | "discord" | "ms-teams" | "teams" | "whatsapp" => Self::Chat,
            "winword" | "notion" | "obsidian" | "notepad" | "notepad++" => Self::Document,
            _ => Self::Other,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PostProcessingTone {
    Auto,
    Natural,
    Professional,
    Concise,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum TranslationMode {
    Disabled,
    ToEnglish,
    ToRussian,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TranscriptSegment {
    pub start_seconds: f64,
    pub end_seconds: f64,
    pub text: String,
}

impl TranscriptSegment {
    pub fn new(start_seconds: f64, end_seconds: f64, text: impl Into<String>) -> Self {
        let start = start_seconds.max(0.0);
        let end = end_seconds.max(start);
        Self {
            start_seconds: start,
            end_seconds: end,
            text: text.into(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DictionaryEntry {
    pub id: String,
    pub spoken: String,
    pub replacement: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DictationHistoryEntry {
    pub id: String,
    pub created_at_epoch: i64,
    pub raw_text: String,
    pub final_text: String,
    pub used_ai: bool,
    pub engine_name: String,
    pub app_name: Option<String>,
}
