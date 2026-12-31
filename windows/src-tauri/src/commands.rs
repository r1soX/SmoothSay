use crate::audio::{list_input_devices, ActiveRecording};
use crate::logger;
use crate::platform::{
    open_file_in_default_app, open_folder_in_explorer, open_url_in_browser, set_hotkey_trigger,
    set_launch_at_login, set_review_mode,
};
use crate::sounds::{play_start_sound, play_stop_sound};
use crate::{AppState, PendingReview};
use serde::{Deserialize, Serialize};
use smoothsay_core::ai::{apply_voice_command, polish_text, run_meeting_template, AIConfig};
use smoothsay_core::audio_decode::decode_to_16khz_mono;
use smoothsay_core::domain::{
    DictationHistoryEntry, DictionaryEntry, STTEngineKind, TranscriptSegment, TranslationMode,
};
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
use std::sync::atomic::Ordering;
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Emitter, LogicalSize, Manager, PhysicalPosition, State};

#[derive(Debug, Serialize)]
pub struct AppSnapshot {
    pub version: String,
    pub platform: String,
    pub data_dir_path: String,
    pub models_dir_path: String,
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
    ui_language: String,
    ai_available: bool,
    voice_edit: bool,
    raw_text: Option<String>,
    ai_preview: Option<String>,
    is_ai_preparing: bool,
    ai_error: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RemoteReleaseItem {
    pub version: String,
    pub date: String,
    #[serde(default)]
    pub notes_markdown: String,
    #[serde(default)]
    pub notes: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct RemoteReleasesFeed {
    #[serde(default)]
    releases: Vec<RemoteReleaseItem>,
}

#[tauri::command]
pub async fn get_app_snapshot(app: AppHandle) -> Result<AppSnapshot, String> {
    tauri::async_runtime::spawn_blocking(move || {
        // Wait briefly if WebView2 invoked before setup() finished manage().
        for _ in 0..40 {
            if app.try_state::<AppState>().is_some() {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        let state = app
            .try_state::<AppState>()
            .ok_or_else(|| "AppState is still initializing. Click Retry.".to_string())?;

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
            data_dir_path: state.data_dir.to_string_lossy().to_string(),
            models_dir_path: state.models_dir.to_string_lossy().to_string(),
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
    let _ = set_launch_at_login(settings.launch_at_login);
    settings.save(&state.settings_path)?;
    logger::info(&format!(
        "Settings saved: stt={}, llm={}, ai_mode={}, ai_provider={}, translation={:?}",
        settings.selected_model_id,
        settings.selected_llm_model_id,
        settings.ai_mode,
        settings.ai_provider,
        settings.translation_mode
    ));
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
        logger::info(&format!("Downloading model {}", model.id));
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

#[tauri::command]
pub fn open_external_url(url: String) -> Result<(), String> {
    open_url_in_browser(&url)
}

#[tauri::command]
pub async fn check_for_updates(lang: String) -> Result<Vec<RemoteReleaseItem>, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let url = if lang == "en" {
            "https://r1sox.github.io/SmoothSay/releases.en.json"
        } else {
            "https://r1sox.github.io/SmoothSay/releases.json"
        };
        let client = reqwest::blocking::Client::builder()
            .user_agent("SmoothSay-Windows")
            .timeout(Duration::from_secs(12))
            .build()
            .map_err(|e| e.to_string())?;
        let feed: RemoteReleasesFeed = client
            .get(url)
            .send()
            .map_err(|e| format!("Failed to fetch changelog: {e}"))?
            .json()
            .map_err(|e| format!("Invalid changelog JSON: {e}"))?;
        Ok(feed.releases)
    })
    .await
    .map_err(|e| e.to_string())?
}

fn show_hud(app: &AppHandle, payload: HudStatePayload, settings: &AppSettings, interactive: bool) {
    let (logical_w, logical_h) = if payload.state == "review" {
        (450.0, 200.0)
    } else if payload.voice_edit && payload.state == "recording" {
        (340.0, 100.0)
    } else {
        (340.0, 72.0)
    };

    let _ = app.emit_to("hud", "hud-state", payload);
    if let Some(hud) = app.get_webview_window("hud") {
        let _ = hud.set_ignore_cursor_events(!interactive);
        let _ = hud.set_size(LogicalSize::new(logical_w, logical_h));
        if let Ok(Some(monitor)) = hud.primary_monitor() {
            let scale = monitor.scale_factor();
            let size = monitor.size();
            let hud_w = (logical_w * scale) as i32;
            let hud_h = (logical_h * scale) as i32;
            let x = (size.width as i32 - hud_w) / 2;
            let y = if settings.hud_position == "bottom" {
                size.height as i32 - hud_h - (68.0 * scale) as i32
            } else {
                (36.0 * scale) as i32
            };
            let _ = hud.set_position(PhysicalPosition::new(x, y));
        }
        let _ = hud.show();
    }
}

fn hide_hud(app: &AppHandle) {
    set_review_mode(false);
    if let Some(hud) = app.get_webview_window("hud") {
        let _ = hud.set_ignore_cursor_events(true);
        let _ = hud.hide();
    }
}

#[tauri::command]
pub fn preview_hud(app: AppHandle) -> Result<(), String> {
    let state = app.state::<AppState>();
    let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
    show_hud(
        &app,
        HudStatePayload {
            state: "recording".into(),
            animation: settings.hud_animation.clone(),
            show_timer: settings.show_recording_timer,
            ui_language: settings.ui_language.clone(),
            ai_available: true,
            voice_edit: false,
            raw_text: None,
            ai_preview: None,
            is_ai_preparing: false,
            ai_error: None,
        },
        &settings,
        false,
    );
    let app_clone = app.clone();
    std::thread::spawn(move || {
        for tick in 0..45 {
            let lv: f32 = if (tick as f32 * 0.35).sin() > -0.25 {
                0.35 + 0.55 * (tick as f32 * 0.9).sin().abs()
            } else {
                0.05
            };
            let _ = app_clone.emit_to("hud", "hud-level", lv);
            std::thread::sleep(Duration::from_millis(65));
        }
        hide_hud(&app_clone);
    });
    Ok(())
}

pub fn begin_dictation_internal(app: &AppHandle) -> Result<(), String> {
    let state = app.state::<AppState>();
    let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
    if !settings.is_enabled {
        logger::info("Dictation ignored: SmoothSay is paused.");
        return Ok(());
    }
    let mut rec_guard = state.active_recording.lock().map_err(|e| e.to_string())?;
    if rec_guard.is_some() {
        return Ok(());
    }

    // Cancel any previous pending review before starting a new recording
    set_review_mode(false);
    if let Ok(mut pending) = state.pending_review.lock() {
        *pending = None;
    }

    // Capture currently selected text for Voice Command Mode (inline voice editing) when AI is available
    let ai_ready = is_ai_configured(&state, &settings);
    let selected_text = if ai_ready {
        let sel = state.platform.read_selected_text();
        if let Some(ref text) = sel {
            logger::info(&format!(
                "Voice Edit mode active: captured {} chars of selected text",
                text.chars().count()
            ));
        }
        sel
    } else {
        None
    };
    let is_voice_edit = selected_text.is_some();
    if let Ok(mut sel_guard) = state.active_selected_text.lock() {
        *sel_guard = selected_text;
    }

    let level_app = app.clone();
    let rec = ActiveRecording::start(
        settings.selected_microphone.as_deref(),
        Arc::new(move |level| {
            let _ = level_app.emit_to("hud", "hud-level", level);
        }),
    )?;
    *rec_guard = Some(rec);
    drop(rec_guard);

    if settings.recording_sounds {
        play_start_sound();
    }
    show_hud(
        app,
        HudStatePayload {
            state: "recording".into(),
            animation: settings.hud_animation.clone(),
            show_timer: settings.show_recording_timer,
            ui_language: settings.ui_language.clone(),
            ai_available: ai_ready,
            voice_edit: is_voice_edit,
            raw_text: None,
            ai_preview: None,
            is_ai_preparing: false,
            ai_error: None,
        },
        &settings,
        false,
    );
    let _ = app.emit("dictation-state", "recording");
    Ok(())
}

pub fn finish_dictation_internal(
    app: &AppHandle,
    inject_to_active_app: bool,
) -> Result<Option<DictationHistoryEntry>, String> {
    let state = app.state::<AppState>();
    let recording = {
        let mut rec_guard = state.active_recording.lock().map_err(|e| e.to_string())?;
        rec_guard
            .take()
            .ok_or_else(|| "No active recording.".to_string())?
    };
    let selected_text = state
        .active_selected_text
        .lock()
        .ok()
        .and_then(|mut g| g.take());

    let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
    if settings.recording_sounds {
        play_stop_sound();
    }
    show_hud(
        app,
        HudStatePayload {
            state: "transcribing".into(),
            animation: settings.hud_animation.clone(),
            show_timer: settings.show_recording_timer,
            ui_language: settings.ui_language.clone(),
            ai_available: false,
            voice_edit: selected_text.is_some(),
            raw_text: None,
            ai_preview: None,
            is_ai_preparing: false,
            ai_error: None,
        },
        &settings,
        false,
    );
    let _ = app.emit("dictation-state", "transcribing");

    let samples = recording.stop();
    let dictionary = state
        .storage
        .lock()
        .map_err(|e| e.to_string())?
        .list_dictionary_entries()
        .unwrap_or_default();

    let stt_started = Instant::now();
    let result = match transcribe_with_active_engine(&state, &samples, &settings, &dictionary) {
        Ok(res) => {
            logger::info(&format!(
                "Transcribed {:.2}s audio via {} in {} ms ({} chars)",
                res.duration_seconds,
                res.engine_name,
                stt_started.elapsed().as_millis(),
                res.text.chars().count()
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

    // Guard against accidental tap / silence: NEVER send empty text to AI or save to history!
    if result.text.trim().is_empty() {
        logger::info("Empty transcript (silence or accidental tap) — ignored.");
        hide_hud(app);
        let _ = app.emit("dictation-state", "idle");
        return Ok(None);
    }

    let expanded = expand_snippets(&result.text, &dictionary);
    let ai_ready = is_ai_configured(&state, &settings);
    let category = state.platform.active_app_category();

    // Ask-in-HUD review mode: immediately show raw text AND pre-compute AI rewrite in background!
    if settings.ai_mode == "askInHUD" && ai_ready {
        let review_id = state.review_seq.fetch_add(1, Ordering::SeqCst);
        let is_voice_edit = selected_text.is_some();
        let display_raw = if let Some(ref sel) = selected_text {
            format!("⚡ {expanded}  ←  {sel}")
        } else {
            expanded.clone()
        };

        if let Ok(mut pending) = state.pending_review.lock() {
            *pending = Some(PendingReview {
                review_id,
                raw_text: result.text.clone(),
                expanded_text: expanded.clone(),
                selected_text: selected_text.clone(),
                ai_preview: None,
                engine_name: result.engine_name.clone(),
                inject_to_active_app,
            });
        }

        set_review_mode(true);
        show_hud(
            app,
            HudStatePayload {
                state: "review".into(),
                animation: settings.hud_animation.clone(),
                show_timer: settings.show_recording_timer,
                ui_language: settings.ui_language.clone(),
                ai_available: true,
                voice_edit: is_voice_edit,
                raw_text: Some(display_raw.clone()),
                ai_preview: None,
                is_ai_preparing: true,
                ai_error: None,
            },
            &settings,
            true,
        );
        let _ = app.emit("dictation-state", "review");

        // Pre-compute AI rewrite in background so the HUD shows BOTH AI and Raw previews!
        let bg_app = app.clone();
        let bg_settings = settings.clone();
        let bg_expanded = expanded.clone();
        let bg_selected = selected_text.clone();
        std::thread::spawn(move || {
            let ai_started = Instant::now();
            let bg_state = bg_app.state::<AppState>();
            let outcome: Result<String, String> = match resolve_ai_config(&bg_state, &bg_settings) {
                Ok(Some(ai_cfg)) => {
                    if let Some(ref sel) = bg_selected {
                        apply_voice_command(&ai_cfg, sel, &bg_expanded, bg_settings.ai_tone, category)
                    } else {
                        polish_text(
                            &ai_cfg,
                            &bg_expanded,
                            bg_settings.ai_tone,
                            category,
                            bg_settings.translation_mode,
                        )
                    }
                }
                Ok(None) => Err("AI model not downloaded.".into()),
                Err(e) => Err(e),
            };

            // Only update HUD if this exact review is still pending
            let mut still_active = false;
            if let Ok(mut guard) = bg_state.pending_review.lock() {
                if let Some(ref mut pending) = *guard {
                    if pending.review_id == review_id {
                        still_active = true;
                        if let Ok(ref polished) = outcome {
                            if !polished.trim().is_empty() {
                                pending.ai_preview = Some(polished.clone());
                            }
                        }
                    }
                }
            }
            if !still_active {
                return;
            }

            match outcome {
                Ok(polished) => {
                    logger::info(&format!(
                        "HUD AI preview ready in {} ms ({} chars)",
                        ai_started.elapsed().as_millis(),
                        polished.chars().count()
                    ));
                    show_hud(
                        &bg_app,
                        HudStatePayload {
                            state: "review".into(),
                            animation: bg_settings.hud_animation.clone(),
                            show_timer: bg_settings.show_recording_timer,
                            ui_language: bg_settings.ui_language.clone(),
                            ai_available: true,
                            voice_edit: is_voice_edit,
                            raw_text: Some(display_raw),
                            ai_preview: Some(polished),
                            is_ai_preparing: false,
                            ai_error: None,
                        },
                        &bg_settings,
                        true,
                    );
                }
                Err(err) => {
                    logger::error(&format!("HUD AI preview failed: {err}"));
                    show_hud(
                        &bg_app,
                        HudStatePayload {
                            state: "review".into(),
                            animation: bg_settings.hud_animation.clone(),
                            show_timer: bg_settings.show_recording_timer,
                            ui_language: bg_settings.ui_language.clone(),
                            ai_available: true,
                            voice_edit: is_voice_edit,
                            raw_text: Some(display_raw),
                            ai_preview: None,
                            is_ai_preparing: false,
                            ai_error: Some(err),
                        },
                        &bg_settings,
                        true,
                    );
                }
            }
        });

        return Ok(None);
    }

    let mut final_text = expanded.clone();
    let mut used_ai = false;

    // Voice Command Mode (selected text + spoken instruction) runs even in rawOnly/autoAI when AI is configured!
    if let Some(sel) = selected_text {
        if ai_ready {
            show_hud(
                app,
                HudStatePayload {
                    state: "polishing".into(),
                    animation: settings.hud_animation.clone(),
                    show_timer: settings.show_recording_timer,
                    ui_language: settings.ui_language.clone(),
                    ai_available: true,
                    voice_edit: true,
                    raw_text: None,
                    ai_preview: None,
                    is_ai_preparing: true,
                    ai_error: None,
                },
                &settings,
                false,
            );
            let ai_started = Instant::now();
            match resolve_ai_config(&state, &settings) {
                Ok(Some(ai_cfg)) => {
                    match apply_voice_command(&ai_cfg, &sel, &expanded, settings.ai_tone, category) {
                        Ok(rewritten) if !rewritten.trim().is_empty() => {
                            logger::info(&format!(
                                "Voice Edit completed in {} ms ({} chars)",
                                ai_started.elapsed().as_millis(),
                                rewritten.chars().count()
                            ));
                            final_text = rewritten;
                            used_ai = true;
                        }
                        Ok(_) => logger::warn("Voice Edit returned empty text; falling back to transcript"),
                        Err(err) => logger::error(&format!("Voice Edit AI failed: {err}")),
                    }
                }
                Ok(None) => logger::warn("Voice Edit skipped: AI config not resolved"),
                Err(err) => logger::error(&format!("Voice Edit AI setup error: {err}")),
            }
        }
    } else if settings.ai_mode == "autoAI" && ai_ready {
        show_hud(
            app,
            HudStatePayload {
                state: "polishing".into(),
                animation: settings.hud_animation.clone(),
                show_timer: settings.show_recording_timer,
                ui_language: settings.ui_language.clone(),
                ai_available: true,
                voice_edit: false,
                raw_text: None,
                ai_preview: None,
                is_ai_preparing: true,
                ai_error: None,
            },
            &settings,
            false,
        );
        let ai_started = Instant::now();
        match resolve_ai_config(&state, &settings) {
            Ok(Some(ai_cfg)) => {
                match polish_text(&ai_cfg, &expanded, settings.ai_tone, category, settings.translation_mode) {
                    Ok(polished) if !polished.trim().is_empty() => {
                        logger::info(&format!(
                            "Auto-AI polished in {} ms ({} chars)",
                            ai_started.elapsed().as_millis(),
                            polished.chars().count()
                        ));
                        final_text = polished;
                        used_ai = true;
                    }
                    Ok(_) => logger::warn("Auto-AI returned empty text; using raw"),
                    Err(err) => logger::error(&format!("Auto-AI failed: {err}")),
                }
            }
            Ok(None) => {}
            Err(err) => logger::error(&format!("Auto-AI setup error: {err}")),
        }
    }

    let entry = finalize_and_save(
        app,
        &state,
        result.text,
        final_text,
        used_ai,
        result.engine_name,
        inject_to_active_app,
    );
    Ok(Some(entry))
}

pub fn choose_hud_action_internal(
    app: &AppHandle,
    action: &str,
) -> Result<Option<DictationHistoryEntry>, String> {
    set_review_mode(false);
    let state = app.state::<AppState>();
    let pending = {
        let mut guard = state.pending_review.lock().map_err(|e| e.to_string())?;
        guard.take()
    };
    let Some(pending) = pending else {
        hide_hud(app);
        return Ok(None);
    };

    if action == "cancel" {
        logger::info("HUD review cancelled by user");
        hide_hud(app);
        let _ = app.emit("dictation-state", "idle");
        return Ok(None);
    }

    let settings = state.settings.lock().map_err(|e| e.to_string())?.clone();
    let mut final_text = pending.expanded_text.clone();
    let mut used_ai = false;

    if action == "ai" {
        if let Some(precomputed) = pending.ai_preview.filter(|s| !s.trim().is_empty()) {
            logger::info("HUD action 'ai': using instant precomputed AI preview");
            final_text = precomputed;
            used_ai = true;
        } else {
            show_hud(
                app,
                HudStatePayload {
                    state: "polishing".into(),
                    animation: settings.hud_animation.clone(),
                    show_timer: settings.show_recording_timer,
                    ui_language: settings.ui_language.clone(),
                    ai_available: true,
                    voice_edit: pending.selected_text.is_some(),
                    raw_text: None,
                    ai_preview: None,
                    is_ai_preparing: true,
                    ai_error: None,
                },
                &settings,
                false,
            );
            if let Ok(Some(ai_cfg)) = resolve_ai_config(&state, &settings) {
                let category = state.platform.active_app_category();
                let res = if let Some(ref sel) = pending.selected_text {
                    apply_voice_command(&ai_cfg, sel, &pending.expanded_text, settings.ai_tone, category)
                } else {
                    polish_text(
                        &ai_cfg,
                        &pending.expanded_text,
                        settings.ai_tone,
                        category,
                        settings.translation_mode,
                    )
                };
                match res {
                    Ok(polished) if !polished.trim().is_empty() => {
                        final_text = polished;
                        used_ai = true;
                    }
                    Err(err) => logger::error(&format!("HUD AI action failed: {err}")),
                    _ => {}
                }
            }
        }
    } else if action == "translate" {
        show_hud(
            app,
            HudStatePayload {
                state: "polishing".into(),
                animation: settings.hud_animation.clone(),
                show_timer: settings.show_recording_timer,
                ui_language: settings.ui_language.clone(),
                ai_available: true,
                voice_edit: false,
                raw_text: None,
                ai_preview: None,
                is_ai_preparing: true,
                ai_error: None,
            },
            &settings,
            false,
        );
        if let Ok(Some(ai_cfg)) = resolve_ai_config(&state, &settings) {
            let category = state.platform.active_app_category();
            let source_text = pending
                .selected_text
                .as_deref()
                .unwrap_or(&pending.expanded_text);
            let has_cyrillic = source_text
                .chars()
                .any(|c| ('\u{0400}'..='\u{04FF}').contains(&c));
            let trans_mode = if has_cyrillic {
                TranslationMode::ToEnglish
            } else {
                TranslationMode::ToRussian
            };
            match polish_text(&ai_cfg, source_text, settings.ai_tone, category, trans_mode) {
                Ok(polished) if !polished.trim().is_empty() => {
                    final_text = polished;
                    used_ai = true;
                }
                Err(err) => logger::error(&format!("HUD translate failed: {err}")),
                _ => {}
            }
        }
    }

    let entry = finalize_and_save(
        app,
        &state,
        pending.raw_text,
        final_text,
        used_ai,
        pending.engine_name,
        pending.inject_to_active_app,
    );
    Ok(Some(entry))
}

#[tauri::command]
pub async fn choose_hud_action(
    app: AppHandle,
    action: String,
) -> Result<Option<DictationHistoryEntry>, String> {
    tauri::async_runtime::spawn_blocking(move || choose_hud_action_internal(&app, &action))
        .await
        .map_err(|e| e.to_string())?
}

fn finalize_and_save(
    app: &AppHandle,
    state: &AppState,
    raw_text: String,
    final_text: String,
    used_ai: bool,
    engine_name: String,
    inject_to_active_app: bool,
) -> DictationHistoryEntry {
    hide_hud(app);
    if inject_to_active_app && !final_text.trim().is_empty() {
        match state.platform.inject_text(&final_text) {
            Ok(()) => logger::info(&format!(
                "Injected {} chars (used_ai={used_ai})",
                final_text.chars().count()
            )),
            Err(err) => logger::error(&format!("Text injection failed: {err}")),
        }
    }

    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    let entry = DictationHistoryEntry {
        id: uuid::Uuid::new_v4().to_string(),
        created_at_epoch: now,
        raw_text,
        final_text: final_text.clone(),
        used_ai,
        engine_name,
        app_name: Some(format!("{:?}", state.platform.active_app_category())),
    };

    if !final_text.trim().is_empty() {
        if let Ok(storage) = state.storage.lock() {
            let _ = storage.append_history(&entry);
        }
    }

    let _ = app.emit("dictation-completed", &entry);
    let _ = app.emit("dictation-state", "idle");
    entry
}

fn is_ai_configured(state: &AppState, settings: &AppSettings) -> bool {
    match settings.ai_provider.as_str() {
        "localLlama" => default_llm_catalog()
            .iter()
            .any(|m| is_model_downloaded(&state.models_dir, m)),
        "ollama" | "openai" => true,
        _ => false,
    }
}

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
                logger::info(&format!("Loading TinyASR bundle from {}", bundle_dir.display()));
                *engine_guard = Some(TinyASREngine::load_bundle(&bundle_dir)?);
            }
            let engine = engine_guard.as_ref().ok_or_else(|| "TinyASR not loaded.".to_string())?;
            let phrases: Vec<String> = dictionary.iter().map(|d| d.replacement.clone()).collect();
            engine.transcribe(samples_16k, hint, &phrases)
        }
        STTEngineKind::Whisper => {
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
) -> Result<Option<DictationHistoryEntry>, String> {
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
