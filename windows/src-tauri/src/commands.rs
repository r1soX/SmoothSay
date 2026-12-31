use crate::audio::{list_input_devices, ActiveRecording};
use crate::platform::{open_folder_in_explorer, set_hotkey_trigger};
use crate::AppState;
use serde::Serialize;
use smoothsay_core::ai::{polish_text, run_meeting_template, AIConfig};
use smoothsay_core::audio_decode::decode_to_16khz_mono;
use smoothsay_core::domain::{DictationHistoryEntry, DictionaryEntry, TranscriptSegment};
use smoothsay_core::downloader::{delete_model as core_delete_model, download_model as core_download_model, is_model_downloaded, model_local_path};
use smoothsay_core::exporter::{export_srt, export_vtt};
use smoothsay_core::models::{default_llm_catalog, default_stt_catalog, ModelDescriptor};
use smoothsay_core::prompts::MeetingAITemplate;
use smoothsay_core::settings::AppSettings;
use smoothsay_core::snippets::expand_snippets;
use smoothsay_core::stt::{TinyASREngine, TranscriptResult};
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Emitter, Manager, State};

#[derive(Debug, Serialize)]
pub struct AppSnapshot {
    pub version: String,
    pub platform: String,
    pub settings: AppSettings,
    pub stt_models: Vec<ModelDescriptor>,
    pub llm_models: Vec<ModelDescriptor>,
    pub downloaded_model_ids: Vec<String>,
    pub total_storage_mb: u32,
    pub microphones: Vec<String>,
    pub dictionary: Vec<DictionaryEntry>,
    pub history: Vec<DictationHistoryEntry>,
    pub is_recording: bool,
}

#[derive(Debug, Clone, Serialize)]
struct DownloadProgressPayload {
    model_id: String,
    progress: f64,
}

#[tauri::command]
pub fn get_app_snapshot(state: State<'_, AppState>) -> Result<AppSnapshot, String> {
    let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
    let stt_models = default_stt_catalog();
    let llm_models = default_llm_catalog();

    let mut downloaded_model_ids = Vec::new();
    let mut total_storage_mb = 0u32;
    for model in stt_models.iter().chain(llm_models.iter()) {
        if is_model_downloaded(&state.models_dir, model) {
            downloaded_model_ids.push(model.id.clone());
            total_storage_mb += model.approximate_size_mb;
        }
    }

    let storage = state.storage.lock().map_err(|e| e.to_string())?;
    let dictionary = storage.list_dictionary_entries().unwrap_or_default();
    let history = storage.list_history(200).unwrap_or_default();
    let is_recording = state.active_recording.lock().map(|g| g.is_some()).unwrap_or(false);

    Ok(AppSnapshot {
        version: env!("CARGO_PKG_VERSION").to_string(),
        platform: state.platform.platform_name().to_string(),
        settings,
        stt_models,
        llm_models,
        downloaded_model_ids,
        total_storage_mb,
        microphones: list_input_devices(),
        dictionary,
        history,
        is_recording,
    })
}

#[tauri::command]
pub fn save_settings(state: State<'_, AppState>, settings: AppSettings) -> Result<(), String> {
    set_hotkey_trigger(&settings.hotkey_trigger);
    settings.save(&state.settings_path)?;
    let mut guard = state.settings.lock().map_err(|e| e.to_string())?;
    *guard = settings;
    Ok(())
}

#[tauri::command]
pub fn list_microphones() -> Vec<String> {
    list_input_devices()
}

#[tauri::command]
pub async fn download_model(app: AppHandle, model_id: String) -> Result<(), String> {
    let state = app.state::<AppState>();
    let models_dir = state.models_dir.clone();
    let model = default_stt_catalog()
        .into_iter()
        .chain(default_llm_catalog())
        .find(|m| m.id == model_id)
        .ok_or_else(|| format!("Unknown model: {model_id}"))?;

    let app_clone = app.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let mut last_sent = -1.0f64;
        core_download_model(&models_dir, &model, |progress| {
            if progress >= 1.0 || last_sent < 0.0 || (progress - last_sent).abs() >= 0.01 {
                last_sent = progress;
                let _ = app_clone.emit(
                    "model-download-progress",
                    DownloadProgressPayload {
                        model_id: model.id.clone(),
                        progress,
                    },
                );
            }
        })
        .map(|_| ())
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub fn delete_model(state: State<'_, AppState>, model_id: String) -> Result<(), String> {
    let model = default_stt_catalog()
        .into_iter()
        .chain(default_llm_catalog())
        .find(|m| m.id == model_id)
        .ok_or_else(|| format!("Unknown model: {model_id}"))?;

    if model_id.starts_with("tinyasr") {
        if let Ok(mut guard) = state.tinyasr.lock() {
            *guard = None;
        }
    }
    core_delete_model(&state.models_dir, &model)
}

#[tauri::command]
pub fn reveal_models_folder(state: State<'_, AppState>) -> Result<(), String> {
    open_folder_in_explorer(&state.models_dir)
}

pub fn begin_dictation_internal(app: &AppHandle) -> Result<(), String> {
    let state = app.state::<AppState>();
    let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
    if !settings.is_enabled {
        return Ok(());
    }
    let mut rec_guard = state.active_recording.lock().map_err(|e| e.to_string())?;
    if rec_guard.is_some() {
        return Ok(());
    }
    let rec = ActiveRecording::start(settings.selected_microphone.as_deref())?;
    *rec_guard = Some(rec);
    let _ = app.emit("dictation-state", "recording");
    Ok(())
}

pub fn finish_dictation_internal(app: &AppHandle, inject_to_active_app: bool) -> Result<DictationHistoryEntry, String> {
    let state = app.state::<AppState>();
    let recording = {
        let mut rec_guard = state.active_recording.lock().map_err(|e| e.to_string())?;
        rec_guard
            .take()
            .ok_or_else(|| "No active recording.".to_string())?
    };

    let _ = app.emit("dictation-state", "transcribing");
    let samples = recording.stop();
    let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
    let dictionary = state
        .storage
        .lock()
        .map_err(|e| e.to_string())?
        .list_dictionary_entries()
        .unwrap_or_default();

    let result = transcribe_pcm_with_tinyasr(&state, &samples, &settings.speech_language, &dictionary)?;
    let expanded = expand_snippets(&result.text, &dictionary);
    let mut final_text = expanded.clone();
    let mut used_ai = false;

    if let Some(ai_cfg) = build_ai_config(&settings) {
        let category = state.platform.active_app_category();
        if let Ok(polished) = polish_text(&ai_cfg, &expanded, settings.ai_tone, category, settings.translation_mode) {
            if !polished.trim().is_empty() {
                final_text = polished;
                used_ai = true;
            }
        }
    }

    if inject_to_active_app && !final_text.trim().is_empty() {
        let _ = state.platform.inject_text(&final_text);
    }

    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    let entry = DictationHistoryEntry {
        id: uuid::Uuid::new_v4().to_string(),
        created_at_epoch: now,
        raw_text: result.text,
        final_text: final_text.clone(),
        used_ai,
        engine_name: result.engine_name,
        app_name: Some(format!("{:?}", state.platform.active_app_category())),
    };

    if !final_text.trim().is_empty() {
        if let Ok(storage) = state.storage.lock() {
            let _ = storage.append_history(&entry);
        }
    }

    let _ = app.emit("dictation-completed", &entry);
    let _ = app.emit("dictation-state", "idle");
    Ok(entry)
}

fn transcribe_pcm_with_tinyasr(
    state: &AppState,
    samples_16k: &[f32],
    speech_language: &str,
    dictionary: &[DictionaryEntry],
) -> Result<TranscriptResult, String> {
    let tiny = default_stt_catalog()
        .into_iter()
        .find(|m| m.id == "tinyasr-en-ru-uk")
        .ok_or_else(|| "TinyASR descriptor missing.".to_string())?;
    if !is_model_downloaded(&state.models_dir, &tiny) {
        return Err("Download TinyASR Ultra-Fast (38 MB) in Models & AI first.".into());
    }
    let bundle_dir = model_local_path(&state.models_dir, &tiny);

    let mut engine_guard = state.tinyasr.lock().map_err(|e| e.to_string())?;
    let needs_load = engine_guard
        .as_ref()
        .map(|e| e.bundle_dir() != bundle_dir.as_path())
        .unwrap_or(true);
    if needs_load {
        *engine_guard = Some(TinyASREngine::load_bundle(&bundle_dir)?);
    }
    let engine = engine_guard.as_ref().ok_or_else(|| "TinyASR not loaded.".to_string())?;
    let phrases: Vec<String> = dictionary.iter().map(|d| d.replacement.clone()).collect();
    let hint = if speech_language.eq_ignore_ascii_case("auto") {
        None
    } else {
        Some(speech_language)
    };
    engine.transcribe(samples_16k, hint, &phrases)
}

fn build_ai_config(settings: &AppSettings) -> Option<AIConfig> {
    match settings.ai_provider.as_str() {
        "ollama" => Some(AIConfig {
            base_url: settings.ollama_base_url.clone(),
            model: settings.ollama_model.clone(),
            api_key: None,
        }),
        "openai" => Some(AIConfig {
            base_url: settings.openai_base_url.clone(),
            model: settings.openai_model.clone(),
            api_key: Some(settings.openai_api_key.clone()),
        }),
        _ => None,
    }
}

#[tauri::command]
pub fn start_recording(app: AppHandle) -> Result<(), String> {
    begin_dictation_internal(&app)
}

#[tauri::command]
pub async fn stop_recording_and_transcribe(
    app: AppHandle,
    inject: bool,
) -> Result<DictationHistoryEntry, String> {
    tauri::async_runtime::spawn_blocking(move || finish_dictation_internal(&app, inject))
        .await
        .map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn transcribe_audio_file(app: AppHandle, file_path: String) -> Result<TranscriptResult, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<AppState>();
        let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
        let dictionary = state
            .storage
            .lock()
            .map_err(|e| e.to_string())?
            .list_dictionary_entries()
            .unwrap_or_default();
        let pcm = decode_to_16khz_mono(Path::new(&file_path))?;
        transcribe_pcm_with_tinyasr(&state, &pcm, &settings.speech_language, &dictionary)
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn run_ai_template(
    app: AppHandle,
    transcript: String,
    template: String,
) -> Result<String, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<AppState>();
        let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
        let cfg = build_ai_config(&settings)
            .ok_or_else(|| "Enable Ollama or OpenAI-compatible AI in Settings → AI & Translation first.".to_string())?;
        let tpl = match template.as_str() {
            "actionItems" => MeetingAITemplate::ActionItems,
            "followUpEmail" => MeetingAITemplate::FollowUpEmail,
            _ => MeetingAITemplate::Summary,
        };
        run_meeting_template(&cfg, &transcript, tpl)
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub fn export_transcript_text(
    format: String,
    text: String,
    segments: Vec<TranscriptSegment>,
) -> String {
    match format.as_str() {
        "srt" => export_srt(&segments),
        "vtt" => export_vtt(&segments),
        "md" => format!("# Transcript\n\n{text}\n"),
        _ => text,
    }
}

#[tauri::command]
pub fn list_dictionary(state: State<'_, AppState>) -> Result<Vec<DictionaryEntry>, String> {
    let storage = state.storage.lock().map_err(|e| e.to_string())?;
    storage.list_dictionary_entries().map_err(|e| e.to_string())
}

#[tauri::command]
pub fn upsert_dictionary_entry(
    state: State<'_, AppState>,
    spoken: String,
    replacement: String,
) -> Result<DictionaryEntry, String> {
    let storage = state.storage.lock().map_err(|e| e.to_string())?;
    storage
        .upsert_dictionary_entry(&spoken, &replacement)
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn delete_dictionary_entry(state: State<'_, AppState>, id: String) -> Result<(), String> {
    let storage = state.storage.lock().map_err(|e| e.to_string())?;
    storage.delete_dictionary_entry(&id).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn list_history(state: State<'_, AppState>) -> Result<Vec<DictationHistoryEntry>, String> {
    let storage = state.storage.lock().map_err(|e| e.to_string())?;
    storage.list_history(200).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn delete_history_entry(state: State<'_, AppState>, id: String) -> Result<(), String> {
    let storage = state.storage.lock().map_err(|e| e.to_string())?;
    storage.delete_history_entry(&id).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn clear_history(state: State<'_, AppState>) -> Result<(), String> {
    let storage = state.storage.lock().map_err(|e| e.to_string())?;
    storage.clear_history().map_err(|e| e.to_string())
}

#[tauri::command]
pub fn copy_to_clipboard(text: String) -> Result<(), String> {
    let mut cb = arboard::Clipboard::new().map_err(|e| format!("Clipboard error: {e}"))?;
    cb.set_text(text).map_err(|e| format!("Copy failed: {e}"))
}
