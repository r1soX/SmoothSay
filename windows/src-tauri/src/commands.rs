use crate::audio::{list_input_devices, ActiveRecording};
use crate::logger;
use crate::platform::{open_file_in_default_app, open_folder_in_explorer, set_hotkey_trigger};
use crate::sounds::{play_start_sound, play_stop_sound};
use crate::AppState;
use serde::Serialize;
use smoothsay_core::ai::{polish_text, run_meeting_template, AIConfig};
use smoothsay_core::audio_decode::decode_to_16khz_mono;
use smoothsay_core::domain::{DictationHistoryEntry, DictionaryEntry, STTEngineKind, TranscriptSegment};
use smoothsay_core::downloader::{
    delete_model as core_delete_model, download_model as core_download_model, is_model_downloaded,
    model_local_path,
};
use smoothsay_core::exporter::{export_srt, export_vtt};
use smoothsay_core::models::{default_llm_catalog, default_stt_catalog, ModelDescriptor};
use smoothsay_core::prompts::MeetingAITemplate;
use smoothsay_core::settings::AppSettings;
use smoothsay_core::snippets::expand_snippets;
use smoothsay_core::stt::{TinyASREngine, TranscriptResult};
use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, State};

#[derive(Debug, Serialize)]
pub struct AppSnapshot {
    pub version: String,
    pub platform: String,
    pub settings: AppSettings,
    pub stt_models: Vec<ModelDescriptor>,
    pub llm_models: Vec<ModelDescriptor>,
    pub downloaded_model_ids: Vec<String>,
    pub total_storage_mb: u32,
    pub local_ai_runtime_installed: bool,
    pub whisper_runtime_installed: bool,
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

#[derive(Debug, Clone, Serialize)]
struct HudStatePayload {
    state: String,
    animation: String,
    show_timer: bool,
    engine: String,
}

#[tauri::command]
pub async fn get_app_snapshot(app: AppHandle) -> Result<AppSnapshot, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<AppState>();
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

        let local_ai_runtime_installed = state
            .local_llama
            .lock()
            .map(|g| g.is_installed())
            .unwrap_or(false);
        let whisper_runtime_installed = state.whisper.is_installed();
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
            local_ai_runtime_installed,
            whisper_runtime_installed,
            microphones: list_input_devices(),
            dictionary,
            history,
            is_recording,
        })
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub fn save_settings(state: State<'_, AppState>, settings: AppSettings) -> Result<(), String> {
    set_hotkey_trigger(&settings.hotkey_trigger, settings.hotkey_vk);
    settings.save(&state.settings_path)?;
    let mut guard = state.settings.lock().map_err(|e| e.to_string())?;
    let switched_stt = guard.selected_model_id != settings.selected_model_id;
    let switched_llm = guard.selected_llm_model_id != settings.selected_llm_model_id;
    *guard = settings;
    drop(guard);

    if switched_stt {
        if let Ok(mut tiny) = state.tinyasr.lock() {
            *tiny = None;
        }
    }
    if switched_llm {
        if let Ok(mut llama) = state.local_llama.lock() {
            llama.stop();
        }
    }
    Ok(())
}

#[tauri::command]
pub async fn list_microphones() -> Vec<String> {
    tauri::async_runtime::spawn_blocking(list_input_devices)
        .await
        .unwrap_or_default()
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

    if model.engine_kind == STTEngineKind::TinyASR {
        if let Ok(mut guard) = state.tinyasr.lock() {
            *guard = None;
        }
    } else if model.engine_kind == STTEngineKind::LocalLLM {
        if let Ok(mut guard) = state.local_llama.lock() {
            guard.stop();
        }
    }
    core_delete_model(&state.models_dir, &model)
}

#[tauri::command]
pub async fn install_local_ai_runtime(app: AppHandle) -> Result<(), String> {
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<AppState>();
        let guard = state.local_llama.lock().map_err(|e| e.to_string())?;
        guard.install_windows_runtime().map(|_| ())
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub fn reveal_models_folder(state: State<'_, AppState>) -> Result<(), String> {
    open_folder_in_explorer(&state.models_dir)
}

#[tauri::command]
pub fn open_log_file() -> Result<(), String> {
    let path = logger::log_path().ok_or_else(|| "Log file not initialized.".to_string())?;
    open_file_in_default_app(&path)
}

fn show_hud(app: &AppHandle, state_label: &str, settings: &AppSettings) {
    let _ = app.emit(
        "hud-state",
        HudStatePayload {
            state: state_label.to_string(),
            animation: settings.hud_animation.clone(),
            show_timer: settings.show_recording_timer,
            engine: settings.selected_model_id.clone(),
        },
    );
    if let Some(hud) = app.get_webview_window("hud") {
        // Ensure HUD is 100% click-through and never blocks mouse input on Windows!
        let _ = hud.set_ignore_cursor_events(true);
        if let Ok(Some(monitor)) = hud.primary_monitor() {
            let size = monitor.size();
            let hud_w = 320i32;
            let hud_h = 72i32;
            let x = (size.width as i32 - hud_w) / 2;
            let y = if settings.hud_position == "bottom" {
                size.height as i32 - hud_h - 68
            } else {
                36
            };
            let _ = hud.set_position(PhysicalPosition::new(x, y));
        }
        let _ = hud.show();
    }
}

fn hide_hud(app: &AppHandle) {
    if let Some(hud) = app.get_webview_window("hud") {
        let _ = hud.hide();
    }
}

#[tauri::command]
pub fn preview_hud(app: AppHandle) -> Result<(), String> {
    let state = app.state::<AppState>();
    let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
    show_hud(&app, "recording", &settings);
    let app_clone = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_secs(3));
        hide_hud(&app_clone);
    });
    Ok(())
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
    let level_app = app.clone();
    let rec = ActiveRecording::start(
        settings.selected_microphone.as_deref(),
        Arc::new(move |level| {
            let _ = level_app.emit("hud-level", level);
        }),
    )?;
    *rec_guard = Some(rec);
    drop(rec_guard);

    if settings.recording_sounds {
        play_start_sound();
    }
    show_hud(app, "recording", &settings);
    let _ = app.emit("dictation-state", "recording");
    Ok(())
}

pub fn finish_dictation_internal(
    app: &AppHandle,
    inject_to_active_app: bool,
) -> Result<DictationHistoryEntry, String> {
    let state = app.state::<AppState>();
    let recording = {
        let mut rec_guard = state.active_recording.lock().map_err(|e| e.to_string())?;
        rec_guard
            .take()
            .ok_or_else(|| "No active recording.".to_string())?
    };

    let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
    if settings.recording_sounds {
        play_stop_sound();
    }
    show_hud(app, "transcribing", &settings);
    let _ = app.emit("dictation-state", "transcribing");

    let samples = recording.stop();
    let dictionary = state
        .storage
        .lock()
        .map_err(|e| e.to_string())?
        .list_dictionary_entries()
        .unwrap_or_default();

    let result = match transcribe_with_active_engine(&state, &samples, &settings, &dictionary) {
        Ok(res) => {
            logger::info(&format!(
                "Transcribed {:.2}s via {} ({} chars)",
                res.duration_seconds,
                res.engine_name,
                res.text.len()
            ));
            res
        }
        Err(err) => {
            logger::error(&format!("STT error: {err}"));
            hide_hud(app);
            let _ = app.emit("dictation-state", "idle");
            return Err(err);
        }
    };

    let expanded = expand_snippets(&result.text, &dictionary);
    let mut final_text = expanded.clone();
    let mut used_ai = false;

    if let Ok(Some(ai_cfg)) = resolve_ai_config(&state, &settings) {
        let category = state.platform.active_app_category();
        if let Ok(polished) =
            polish_text(&ai_cfg, &expanded, settings.ai_tone, category, settings.translation_mode)
        {
            if !polished.trim().is_empty() {
                final_text = polished;
                used_ai = true;
            }
        }
    }

    hide_hud(app);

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

/// Routes transcription to whichever STT model (`TinyASR` or `Whisper`) the user selected!
fn transcribe_with_active_engine(
    state: &AppState,
    samples_16k: &[f32],
    settings: &AppSettings,
    dictionary: &[DictionaryEntry],
) -> Result<TranscriptResult, String> {
    let catalog = default_stt_catalog();
    let active = catalog
        .iter()
        .find(|m| m.id == settings.selected_model_id && is_model_downloaded(&state.models_dir, m))
        .or_else(|| catalog.iter().find(|m| is_model_downloaded(&state.models_dir, m)))
        .ok_or_else(|| "Download TinyASR or a Whisper model in Models & AI first.".to_string())?;

    let hint = if settings.speech_language.eq_ignore_ascii_case("auto") {
        None
    } else {
        Some(settings.speech_language.as_str())
    };

    match active.engine_kind {
        STTEngineKind::TinyASR => {
            let bundle_dir = model_local_path(&state.models_dir, active);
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
            engine.transcribe(samples_16k, hint, &phrases)
        }
        STTEngineKind::Whisper => {
            // Unload TinyASR from RAM when switching to Whisper
            if let Ok(mut guard) = state.tinyasr.lock() {
                *guard = None;
            }
            let model_path = model_local_path(&state.models_dir, active);
            let prompt = if dictionary.is_empty() {
                None
            } else {
                Some(
                    dictionary
                        .iter()
                        .map(|d| d.replacement.as_str())
                        .collect::<Vec<_>>()
                        .join(", "),
                )
            };
            state
                .whisper
                .transcribe(&model_path, samples_16k, hint, prompt.as_deref())
        }
        STTEngineKind::LocalLLM => Err("Selected model is not a speech recognition model.".into()),
    }
}

fn resolve_ai_config(state: &AppState, settings: &AppSettings) -> Result<Option<AIConfig>, String> {
    match settings.ai_provider.as_str() {
        "localLlama" => {
            let catalog = default_llm_catalog();
            let model = catalog
                .iter()
                .find(|m| m.id == settings.selected_llm_model_id && is_model_downloaded(&state.models_dir, m))
                .or_else(|| catalog.iter().find(|m| is_model_downloaded(&state.models_dir, m)));
            let Some(model) = model else {
                return Ok(None);
            };
            let path = model_local_path(&state.models_dir, model);
            let mut llama = state.local_llama.lock().map_err(|e| e.to_string())?;
            Ok(Some(llama.ensure_running(&path)?))
        }
        "ollama" => Ok(Some(AIConfig {
            base_url: settings.ollama_base_url.clone(),
            model: settings.ollama_model.clone(),
            api_key: None,
        })),
        "openai" => Ok(Some(AIConfig {
            base_url: settings.openai_base_url.clone(),
            model: settings.openai_model.clone(),
            api_key: Some(settings.openai_api_key.clone()),
        })),
        _ => Ok(None),
    }
}

#[tauri::command]
pub async fn start_recording(app: AppHandle) -> Result<(), String> {
    tauri::async_runtime::spawn_blocking(move || begin_dictation_internal(&app))
        .await
        .map_err(|e| e.to_string())?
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
        transcribe_with_active_engine(&state, &pcm, &settings, &dictionary)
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
        let cfg = resolve_ai_config(&state, &settings)?
            .ok_or_else(|| "Download a Qwen2.5 model in Models & AI (or configure AI in Settings) first.".to_string())?;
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
