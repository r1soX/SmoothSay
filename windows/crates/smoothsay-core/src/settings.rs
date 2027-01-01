use crate::domain::{PostProcessingTone, TranslationMode};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::Path;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct AppSettings {
    pub ui_language: String,
    pub is_enabled: bool,
    pub selected_model_id: String,
    pub selected_llm_model_id: String,
    pub speech_language: String,
    pub hotkey_trigger: String,
    pub hotkey_vk: u32,
    pub hotkey_label: String,
    pub selected_microphone: Option<String>,
    /// `"rawOnly"`, `"autoAI"`, or `"askInHUD"`.
    pub ai_mode: String,
    pub ai_provider: String,
    pub ai_tone: PostProcessingTone,
    pub translation_mode: TranslationMode,
    pub ollama_base_url: String,
    pub ollama_model: String,
    pub openai_base_url: String,
    pub openai_model: String,
    pub openai_api_key: String,
    pub hud_animation: String,
    pub hud_position: String,
    pub show_recording_timer: bool,
    pub recording_sounds: bool,
    pub launch_at_login: bool,
    /// When `launch_at_login` is enabled, start silently in the system tray (`--minimized`) instead of opening the window.
    #[serde(default = "default_true")]
    pub launch_minimized: bool,
    /// `"ask"`, `"tray"`, or `"quit"`.
    pub close_behavior: String,
    pub auto_check_updates: bool,
    /// `"stable"` or `"beta"`.
    pub update_channel: String,
    pub watch_folder_path: String,
    pub watch_folder_enabled: bool,
    pub watch_folder_format: String,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            ui_language: "ru".into(),
            is_enabled: true,
            selected_model_id: "tinyasr-en-ru-uk".into(),
            selected_llm_model_id: "qwen2.5-3b-instruct-q4_k_m".into(),
            speech_language: "auto".into(),
            hotkey_trigger: "rightAlt".into(),
            hotkey_vk: 0xA5,
            hotkey_label: "Right Alt".into(),
            selected_microphone: None,
            ai_mode: "askInHUD".into(),
            ai_provider: "localLlama".into(),
            ai_tone: PostProcessingTone::Auto,
            translation_mode: TranslationMode::Disabled,
            ollama_base_url: "http://127.0.0.1:11434".into(),
            ollama_model: "qwen2.5:3b".into(),
            openai_base_url: "https://api.openai.com".into(),
            openai_model: "gpt-4o-mini".into(),
            openai_api_key: String::new(),
            hud_animation: "classicBars".into(),
            hud_position: "top".into(),
            show_recording_timer: true,
            recording_sounds: true,
            launch_at_login: false,
            launch_minimized: true,
            close_behavior: "ask".into(),
            auto_check_updates: true,
            update_channel: "stable".into(),
            watch_folder_path: String::new(),
            watch_folder_enabled: false,
            watch_folder_format: "md".into(),
        }
    }
}

fn default_true() -> bool {
    true
}

impl AppSettings {
    pub fn load(path: &Path) -> Self {
        fs::read_to_string(path)
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default()
    }

    pub fn save(&self, path: &Path) -> Result<(), String> {
        if let Some(parent) = path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let json = serde_json::to_string_pretty(self).map_err(|e| e.to_string())?;
        fs::write(path, json).map_err(|e| e.to_string())
    }
}
