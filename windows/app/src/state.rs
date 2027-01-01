use crate::audio::{list_input_devices, ActiveRecording};
use crate::local_llm::LocalLlamaRuntime;
use crate::logger;
use crate::parakeet::ParakeetEngine;
use crate::platform::{
    default_platform_adapter, set_hotkey_trigger, set_launch_at_login, set_review_mode,
    start_hotkey_listener, HotkeyEvent,
};
use crate::sounds::{play_start_sound, play_stop_sound};
use crate::whisper::WhisperRuntime;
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
use smoothsay_core::platform::PlatformAdapter;
use smoothsay_core::prompts::MeetingAITemplate;
use smoothsay_core::settings::AppSettings;
use smoothsay_core::snippets::expand_snippets;
use smoothsay_core::storage::Storage;
use smoothsay_core::stt::{TinyASREngine, TranscriptResult};
use std::collections::HashMap;
use std::fs::OpenOptions;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HudPhase {
    Hidden,
    Recording,
    Transcribing,
    Polishing,
    Review,
}

#[derive(Debug, Clone)]
pub struct HudVisualState {
    pub phase: HudPhase,
    pub voice_edit: bool,
    pub started_at: Option<Instant>,
    pub raw_text: String,
    pub ai_preview: Option<String>,
    pub is_ai_preparing: bool,
    pub ai_error: Option<String>,
}

impl Default for HudVisualState {
    fn default() -> Self {
        Self {
            phase: HudPhase::Hidden,
            voice_edit: false,
            started_at: None,
            raw_text: String::new(),
            ai_preview: None,
            is_ai_preparing: false,
            ai_error: None,
        }
    }
}

#[derive(Debug, Clone)]
pub struct PendingReview {
    pub review_id: u64,
    pub raw_text: String,
    pub expanded_text: String,
    pub selected_text: Option<String>,
    pub ai_preview: Option<String>,
    pub engine_name: String,
    pub inject_to_active_app: bool,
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

#[derive(Debug, Clone)]
pub enum UpdateCheckState {
    Idle,
    Checking,
    UpToDate,
    Available {
        version: String,
        download_url: String,
        is_prerelease: bool,
    },
    Downloading {
        version: String,
        progress: f32,
    },
    Error(String),
}

#[derive(Debug, Clone, Deserialize)]
struct GitHubReleaseDto {
    tag_name: String,
    #[serde(default)]
    prerelease: bool,
    #[serde(default)]
    draft: bool,
    #[serde(default)]
    assets: Vec<GitHubAssetDto>,
}

#[derive(Debug, Clone, Deserialize)]
struct GitHubAssetDto {
    name: String,
    browser_download_url: String,
}

#[derive(Debug, Clone, Deserialize)]
struct PagesReleasesFeed {
    #[serde(default)]
    releases: Vec<PagesReleaseEntry>,
}

#[derive(Debug, Clone, Deserialize)]
struct PagesReleaseEntry {
    version: String,
    #[serde(default)]
    date: String,
    #[serde(default)]
    sections: Vec<PagesReleaseSection>,
}

#[derive(Debug, Clone, Deserialize)]
struct PagesReleaseSection {
    title: String,
    #[serde(default)]
    items: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct FileJobResult {
    pub file_name: String,
    pub text: String,
    pub engine_name: String,
    pub duration_seconds: f64,
    pub segments: Vec<TranscriptSegment>,
}

pub struct AppRuntime {
    pub data_dir: PathBuf,
    pub models_dir: PathBuf,
    pub settings_path: PathBuf,
    pub settings: Mutex<AppSettings>,
    pub storage: Mutex<Storage>,
    pub tinyasr: Mutex<Option<TinyASREngine>>,
    pub parakeet: Mutex<Option<ParakeetEngine>>,
    pub whisper: WhisperRuntime,
    pub local_llama: Mutex<LocalLlamaRuntime>,
    pub active_recording: Mutex<Option<ActiveRecording>>,
    pub active_selected_text: Mutex<Option<String>>,
    pub pending_review: Mutex<Option<PendingReview>>,
    pub review_seq: AtomicU64,
    pub platform: Box<dyn PlatformAdapter>,

    // Live UI & HUD reactive state (zero-IPC, shared directly in memory!)
    pub hud: Mutex<HudVisualState>,
    pub audio_level_bits: AtomicU32,
    pub last_error: Mutex<Option<String>>,
    pub download_progress: Mutex<HashMap<String, f32>>,
    pub installing_runtime: AtomicBool,
    pub local_ai_runtime_installed: AtomicBool,
    pub microphones: Mutex<Vec<String>>,
    pub history_cache: Mutex<Vec<DictationHistoryEntry>>,
    pub dictionary_cache: Mutex<Vec<DictionaryEntry>>,
    pub downloaded_ids_cache: Mutex<Vec<String>>,
    pub total_storage_mb: AtomicU32,
    pub releases_cache: Mutex<Vec<RemoteReleaseItem>>,
    pub checking_updates: AtomicBool,
    pub update_state: Mutex<UpdateCheckState>,
    pub file_busy: AtomicBool,
    pub file_result: Mutex<Option<FileJobResult>>,
    pub file_ai_output: Mutex<Option<String>>,
    pub file_ai_busy: AtomicBool,
    pub show_main_window_flag: AtomicBool,
    pub quit_requested_flag: AtomicBool,
    pub close_prompt_open: AtomicBool,
    pub ui_revision: AtomicU64,
}

/// Uses the app installation directory if writable (per-user install), otherwise `%LOCALAPPDATA%\SmoothSay`.
fn resolve_writable_data_dir() -> PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let probe = dir.join(".smoothsay-write-probe");
            if OpenOptions::new().create(true).write(true).open(&probe).is_ok() {
                let _ = std::fs::remove_file(&probe);
                return dir.to_path_buf();
            }
        }
    }
    std::env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir)
        .join("SmoothSay")
}

impl AppRuntime {
    pub fn initialize() -> Arc<Self> {
        let data_dir = resolve_writable_data_dir();
        let _ = std::fs::create_dir_all(&data_dir);
        let _ = logger::init(&data_dir);

        let models_dir = data_dir.join("Models");
        let runtime_dir = data_dir.join("Runtime");
        let _ = std::fs::create_dir_all(&models_dir);
        let _ = std::fs::create_dir_all(&runtime_dir);

        let settings_path = data_dir.join("settings.json");
        let settings = AppSettings::load(&settings_path);
        let trigger = settings.hotkey_trigger.clone();
        let vk = settings.hotkey_vk;
        logger::info(&format!(
            "SmoothSay Pure-Rust started (v{}, data={}, stt={}, llm={}, ai_mode={})",
            env!("CARGO_PKG_VERSION"),
            data_dir.display(),
            settings.selected_model_id,
            settings.selected_llm_model_id,
            settings.ai_mode
        ));

        let db_path = data_dir.join("smoothsay.sqlite3");
        let storage = Storage::open_file(&db_path)
            .unwrap_or_else(|_| Storage::open_in_memory().expect("in-memory SQLite"));

        let history = storage.list_history(200).unwrap_or_default();
        let dictionary = storage.list_dictionary_entries().unwrap_or_default();

        let local_llama = LocalLlamaRuntime::new(runtime_dir.join("llama"));
        let llama_installed_now = local_llama.is_installed();

        let initial_releases = parse_bundled_windows_changelog(&settings.ui_language);

        let runtime = Arc::new(Self {
            data_dir,
            models_dir,
            settings_path,
            settings: Mutex::new(settings),
            storage: Mutex::new(storage),
            tinyasr: Mutex::new(None),
            parakeet: Mutex::new(None),
            whisper: WhisperRuntime::new(runtime_dir.join("whisper")),
            local_llama: Mutex::new(local_llama),
            active_recording: Mutex::new(None),
            active_selected_text: Mutex::new(None),
            pending_review: Mutex::new(None),
            review_seq: AtomicU64::new(1),
            platform: default_platform_adapter(),
            hud: Mutex::new(HudVisualState::default()),
            audio_level_bits: AtomicU32::new(0.0f32.to_bits()),
            last_error: Mutex::new(None),
            download_progress: Mutex::new(HashMap::new()),
            installing_runtime: AtomicBool::new(false),
            local_ai_runtime_installed: AtomicBool::new(llama_installed_now),
            microphones: Mutex::new(Vec::new()),
            history_cache: Mutex::new(history),
            dictionary_cache: Mutex::new(dictionary),
            downloaded_ids_cache: Mutex::new(Vec::new()),
            total_storage_mb: AtomicU32::new(0),
            releases_cache: Mutex::new(initial_releases),
            checking_updates: AtomicBool::new(false),
            update_state: Mutex::new(UpdateCheckState::Idle),
            file_busy: AtomicBool::new(false),
            file_result: Mutex::new(None),
            file_ai_output: Mutex::new(None),
            file_ai_busy: AtomicBool::new(false),
            show_main_window_flag: AtomicBool::new(false),
            quit_requested_flag: AtomicBool::new(false),
            close_prompt_open: AtomicBool::new(false),
            ui_revision: AtomicU64::new(1),
        });

        runtime.refresh_downloaded_models_cache();
        runtime.refresh_microphones_async();

        set_hotkey_trigger(&trigger, vk);
        let rt_hook = Arc::clone(&runtime);
        start_hotkey_listener(Arc::new(move |ev| {
            let rt = Arc::clone(&rt_hook);
            match ev {
                HotkeyEvent::Pressed => {
                    logger::info("Global hotkey pressed");
                    if let Err(err) = rt.begin_dictation() {
                        logger::error(&format!("begin_dictation error: {err}"));
                        rt.set_error(Some(err));
                    }
                }
                HotkeyEvent::Released => {
                    logger::info("Global hotkey released");
                    if let Err(err) = rt.finish_dictation(true) {
                        logger::error(&format!("finish_dictation error: {err}"));
                        rt.set_error(Some(err));
                    }
                }
                HotkeyEvent::ReviewAction(action) => {
                    logger::info(&format!("Global HUD review shortcut pressed: {action}"));
                    if let Err(err) = rt.choose_hud_action(action) {
                        logger::error(&format!("choose_hud_action error: {err}"));
                        rt.set_error(Some(err));
                    }
                }
            }
        }));

        // Auto-check updates in background if enabled
        let auto_check = runtime.settings_snapshot().auto_check_updates;
        if auto_check {
            let lang = runtime.settings_snapshot().ui_language;
            runtime.check_for_updates_async(lang);
        }

        runtime
    }

    pub fn ui_revision(&self) -> u64 {
        self.ui_revision.load(Ordering::Relaxed)
    }

    pub fn request_repaint(&self) {
        self.ui_revision.fetch_add(1, Ordering::Relaxed);
    }

    pub fn settings_snapshot(&self) -> AppSettings {
        self.settings.lock().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn set_error(&self, err: Option<String>) {
        if let Ok(mut g) = self.last_error.lock() {
            *g = err;
        }
        self.request_repaint();
    }

    /// Non-blocking settings update: updates in-memory state immediately (0ms UI latency)
    /// and performs disk write / registry / runtime cleanup on a background thread.
    pub fn save_settings(self: &Arc<Self>, next: AppSettings) {
        let (changed_hotkey, changed_login, switched_stt, switched_llm, changed_lang) = {
            if let Ok(mut guard) = self.settings.lock() {
                let hk = guard.hotkey_trigger != next.hotkey_trigger || guard.hotkey_vk != next.hotkey_vk;
                let login = guard.launch_at_login != next.launch_at_login
                    || guard.launch_minimized != next.launch_minimized;
                let stt = guard.selected_model_id != next.selected_model_id;
                let llm = guard.selected_llm_model_id != next.selected_llm_model_id;
                let lang = guard.ui_language != next.ui_language;
                *guard = next.clone();
                (hk, login, stt, llm, lang)
            } else {
                (false, false, false, false, false)
            }
        };

        if changed_lang {
            let items = parse_bundled_windows_changelog(&next.ui_language);
            if let Ok(mut g) = self.releases_cache.lock() {
                *g = items;
            }
        }

        // Wake UI immediately without waiting for disk/registry/process I/O!
        self.request_repaint();

        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            if changed_hotkey {
                set_hotkey_trigger(&next.hotkey_trigger, next.hotkey_vk);
            }
            if changed_login {
                let _ = set_launch_at_login(next.launch_at_login, next.launch_minimized);
            }
            if let Err(err) = next.save(&rt.settings_path) {
                logger::error(&format!("Failed to save settings: {err}"));
                rt.set_error(Some(err));
            }
            if switched_stt {
                if let Ok(mut tiny) = rt.tinyasr.lock() {
                    *tiny = None;
                }
            }
            if switched_llm {
                if let Ok(mut llama) = rt.local_llama.lock() {
                    llama.stop();
                }
            }
        });
    }

    pub fn refresh_downloaded_models_cache(&self) {
        let mut ids = Vec::new();
        let mut total_mb = 0u32;
        for m in default_stt_catalog().into_iter().chain(default_llm_catalog()) {
            if is_model_downloaded(&self.models_dir, &m) {
                ids.push(m.id);
                total_mb += m.approximate_size_mb;
            }
        }
        if let Ok(mut g) = self.downloaded_ids_cache.lock() {
            *g = ids;
        }
        self.total_storage_mb.store(total_mb, Ordering::Relaxed);
        self.request_repaint();
    }

    pub fn refresh_storage_caches(&self) {
        if let Ok(storage) = self.storage.lock() {
            let hist = storage.list_history(200).unwrap_or_default();
            let dict = storage.list_dictionary_entries().unwrap_or_default();
            if let Ok(mut h) = self.history_cache.lock() {
                *h = hist;
            }
            if let Ok(mut d) = self.dictionary_cache.lock() {
                *d = dict;
            }
        }
        self.request_repaint();
    }

    pub fn refresh_microphones_async(self: &Arc<Self>) {
        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            let mics = list_input_devices();
            if let Ok(mut g) = rt.microphones.lock() {
                *g = mics;
            }
            rt.request_repaint();
        });
    }

    pub fn is_model_installed(&self, model_id: &str) -> bool {
        self.downloaded_ids_cache
            .lock()
            .map(|g| g.iter().any(|id| id == model_id))
            .unwrap_or(false)
    }

    pub fn is_local_ai_runtime_installed(&self) -> bool {
        self.local_ai_runtime_installed.load(Ordering::Relaxed)
    }

    pub fn is_ai_configured(&self, settings: &AppSettings) -> bool {
        match settings.ai_provider.as_str() {
            "localLlama" => default_llm_catalog()
                .iter()
                .any(|m| is_model_downloaded(&self.models_dir, m)),
            "ollama" | "openai" => true,
            _ => false,
        }
    }

    pub fn audio_level(&self) -> f32 {
        f32::from_bits(self.audio_level_bits.load(Ordering::Relaxed))
    }

    pub fn set_hud(&self, state: HudVisualState) {
        if let Ok(mut g) = self.hud.lock() {
            *g = state;
        }
        self.request_repaint();
    }

    pub fn hide_hud(&self) {
        set_review_mode(false);
        self.audio_level_bits.store(0.0f32.to_bits(), Ordering::Relaxed);
        self.set_hud(HudVisualState::default());
    }

    pub fn preview_hud_async(self: &Arc<Self>) {
        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            rt.set_hud(HudVisualState {
                phase: HudPhase::Recording,
                voice_edit: false,
                started_at: Some(Instant::now()),
                ..Default::default()
            });
            for tick in 0..48 {
                let lv: f32 = if (tick as f32 * 0.35).sin() > -0.25 {
                    0.32 + 0.58 * (tick as f32 * 0.85).sin().abs()
                } else {
                    0.06
                };
                rt.audio_level_bits.store(lv.to_bits(), Ordering::Relaxed);
                rt.request_repaint();
                std::thread::sleep(Duration::from_millis(60));
            }
            rt.hide_hud();
        });
    }

    pub fn begin_dictation(self: &Arc<Self>) -> Result<(), String> {
        let settings = self.settings_snapshot();
        if !settings.is_enabled {
            logger::info("Dictation ignored: SmoothSay is paused.");
            return Ok(());
        }
        let mut rec_guard = self.active_recording.lock().map_err(|e| e.to_string())?;
        if rec_guard.is_some() {
            return Ok(());
        }

        set_review_mode(false);
        if let Ok(mut pending) = self.pending_review.lock() {
            *pending = None;
        }

        let ai_ready = self.is_ai_configured(&settings);
        let selected_text = if ai_ready {
            let sel = self.platform.read_selected_text();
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
        if let Ok(mut sel_guard) = self.active_selected_text.lock() {
            *sel_guard = selected_text;
        }

        let rt_lvl = Arc::clone(self);
        let rec = ActiveRecording::start(
            settings.selected_microphone.as_deref(),
            Arc::new(move |level| {
                rt_lvl.audio_level_bits.store(level.to_bits(), Ordering::Relaxed);
                rt_lvl.request_repaint();
            }),
        )?;
        *rec_guard = Some(rec);
        drop(rec_guard);

        if settings.recording_sounds {
            play_start_sound();
        }
        self.set_hud(HudVisualState {
            phase: HudPhase::Recording,
            voice_edit: is_voice_edit,
            started_at: Some(Instant::now()),
            ..Default::default()
        });
        Ok(())
    }

    pub fn finish_dictation(self: &Arc<Self>, inject_to_active_app: bool) -> Result<(), String> {
        let recording = {
            let mut rec_guard = self.active_recording.lock().map_err(|e| e.to_string())?;
            rec_guard
                .take()
                .ok_or_else(|| "No active recording.".to_string())?
        };
        let selected_text = self
            .active_selected_text
            .lock()
            .ok()
            .and_then(|mut g| g.take());
        let settings = self.settings_snapshot();

        if settings.recording_sounds {
            play_stop_sound();
        }
        self.set_hud(HudVisualState {
            phase: HudPhase::Transcribing,
            voice_edit: selected_text.is_some(),
            ..Default::default()
        });

        let samples = recording.stop();
        let dictionary = self
            .dictionary_cache
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default();

        let stt_started = Instant::now();
        let result = match self.transcribe_with_active_engine(&samples, &settings, &dictionary) {
            Ok(res) => {
                logger::info(&format!(
                    "Transcribed {:.2}s via {} in {} ms ({} chars)",
                    res.duration_seconds,
                    res.engine_name,
                    stt_started.elapsed().as_millis(),
                    res.text.chars().count()
                ));
                res
            }
            Err(err) => {
                logger::error(&format!("STT error: {err}"));
                self.hide_hud();
                return Err(err);
            }
        };

        if result.text.trim().is_empty() {
            logger::info("Empty transcript (silence or accidental tap) — ignored.");
            self.hide_hud();
            return Ok(());
        }

        let expanded = expand_snippets(&result.text, &dictionary);
        let ai_ready = self.is_ai_configured(&settings);
        let category = self.platform.active_app_category();

        // 1) Voice Command Mode (exact macOS behavior!):
        // When text was highlighted before dictating, treat the spoken text as an editing
        // instruction (e.g. "translate to English", "make more formal") and replace the selection directly!
        if let Some(sel) = selected_text {
            if ai_ready {
                self.set_hud(HudVisualState {
                    phase: HudPhase::Polishing,
                    voice_edit: true,
                    ..Default::default()
                });
                let ai_started = Instant::now();
                let mut final_text = sel.clone();
                let mut used_ai = false;
                match self.resolve_ai_config(&settings) {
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
                            Ok(_) => logger::warn("Voice Edit returned empty text; preserving selection"),
                            Err(err) => {
                                logger::error(&format!("Voice Edit AI failed: {err}"));
                                self.set_error(Some(err));
                            }
                        }
                    }
                    Ok(None) => logger::warn("Voice Edit skipped: AI config not resolved"),
                    Err(err) => {
                        logger::error(&format!("Voice Edit AI setup error: {err}"));
                        self.set_error(Some(err));
                    }
                }
                if used_ai {
                    self.finalize_and_save(result.text, final_text, true, result.engine_name, inject_to_active_app);
                } else {
                    self.hide_hud();
                }
                return Ok(());
            } else {
                logger::warn("Voice Edit detected selection, but no AI model is configured");
            }
        }

        // 2) Ask-in-HUD review mode (exact macOS AwaitingReviewContent):
        // ALWAYS show 1 (As is) / 2 (Improve) / 3 (EN/RU) / Esc when ai_mode == "askInHUD"!
        if settings.ai_mode == "askInHUD" {
            let review_id = self.review_seq.fetch_add(1, Ordering::SeqCst);

            if let Ok(mut pending) = self.pending_review.lock() {
                *pending = Some(PendingReview {
                    review_id,
                    raw_text: result.text.clone(),
                    expanded_text: expanded.clone(),
                    selected_text: None,
                    ai_preview: None,
                    engine_name: result.engine_name.clone(),
                    inject_to_active_app,
                });
            }

            let ai_missing_msg = if !ai_ready {
                Some(if settings.ui_language == "ru" {
                    "Скачай Qwen2.5 в «Модели и ИИ» для улучшений ИИ".to_string()
                } else {
                    "Download Qwen2.5 in Models & AI for AI improvements".to_string()
                })
            } else {
                None
            };

            set_review_mode(true);
            self.set_hud(HudVisualState {
                phase: HudPhase::Review,
                voice_edit: false,
                started_at: None,
                raw_text: expanded.clone(),
                ai_preview: None,
                is_ai_preparing: ai_ready,
                ai_error: ai_missing_msg,
            });

            if ai_ready {
                // Background AI pre-generation so the user sees BOTH AI & Raw texts in HUD!
                let rt_bg = Arc::clone(self);
                let bg_settings = settings.clone();
                let bg_expanded = expanded.clone();
                std::thread::spawn(move || {
                    let ai_started = Instant::now();
                    let outcome: Result<String, String> = match rt_bg.resolve_ai_config(&bg_settings) {
                        Ok(Some(ai_cfg)) => polish_text(
                            &ai_cfg,
                            &bg_expanded,
                            bg_settings.ai_tone,
                            category,
                            bg_settings.translation_mode,
                        ),
                        Ok(None) => Err("AI model not downloaded.".into()),
                        Err(e) => Err(e),
                    };

                    let mut still_active = false;
                    if let Ok(mut guard) = rt_bg.pending_review.lock() {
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
                            rt_bg.set_hud(HudVisualState {
                                phase: HudPhase::Review,
                                voice_edit: false,
                                started_at: None,
                                raw_text: bg_expanded,
                                ai_preview: Some(polished),
                                is_ai_preparing: false,
                                ai_error: None,
                            });
                        }
                        Err(err) => {
                            logger::error(&format!("HUD AI preview failed: {err}"));
                            rt_bg.set_hud(HudVisualState {
                                phase: HudPhase::Review,
                                voice_edit: false,
                                started_at: None,
                                raw_text: bg_expanded,
                                ai_preview: None,
                                is_ai_preparing: false,
                                ai_error: Some(err),
                            });
                        }
                    }
                });
            }

            return Ok(());
        }

        let mut final_text = expanded.clone();
        let mut used_ai = false;

        if settings.ai_mode == "autoAI" && ai_ready {
            self.set_hud(HudVisualState {
                phase: HudPhase::Polishing,
                ..Default::default()
            });
            let ai_started = Instant::now();
            match self.resolve_ai_config(&settings) {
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
                        Ok(_) => {}
                        Err(err) => logger::error(&format!("Auto-AI failed: {err}")),
                    }
                }
                Ok(None) => {}
                Err(err) => logger::error(&format!("Auto-AI setup error: {err}")),
            }
        }

        self.finalize_and_save(result.text, final_text, used_ai, result.engine_name, inject_to_active_app);
        Ok(())
    }

    pub fn choose_hud_action(&self, action: &str) -> Result<(), String> {
        set_review_mode(false);
        let pending = {
            let mut guard = self.pending_review.lock().map_err(|e| e.to_string())?;
            guard.take()
        };
        let Some(pending) = pending else {
            self.hide_hud();
            return Ok(());
        };

        if action == "cancel" {
            logger::info("HUD review cancelled");
            self.hide_hud();
            return Ok(());
        }

        let settings = self.settings_snapshot();
        let mut final_text = pending.expanded_text.clone();
        let mut used_ai = false;

        if action == "ai" {
            if let Some(precomputed) = pending.ai_preview.filter(|s| !s.trim().is_empty()) {
                logger::info("HUD action 'ai': using instant precomputed AI preview");
                final_text = precomputed;
                used_ai = true;
            } else {
                self.set_hud(HudVisualState {
                    phase: HudPhase::Polishing,
                    voice_edit: pending.selected_text.is_some(),
                    ..Default::default()
                });
                if let Ok(Some(ai_cfg)) = self.resolve_ai_config(&settings) {
                    let category = self.platform.active_app_category();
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
                    if let Ok(polished) = res {
                        if !polished.trim().is_empty() {
                            final_text = polished;
                            used_ai = true;
                        }
                    }
                }
            }
        } else if action == "translate" {
            self.set_hud(HudVisualState {
                phase: HudPhase::Polishing,
                ..Default::default()
            });
            if let Ok(Some(ai_cfg)) = self.resolve_ai_config(&settings) {
                let category = self.platform.active_app_category();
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
                if let Ok(polished) = polish_text(&ai_cfg, source_text, settings.ai_tone, category, trans_mode) {
                    if !polished.trim().is_empty() {
                        final_text = polished;
                        used_ai = true;
                    }
                }
            }
        }

        self.finalize_and_save(
            pending.raw_text,
            final_text,
            used_ai,
            pending.engine_name,
            pending.inject_to_active_app,
        );
        Ok(())
    }

    fn finalize_and_save(
        &self,
        raw_text: String,
        final_text: String,
        used_ai: bool,
        engine_name: String,
        inject_to_active_app: bool,
    ) {
        self.hide_hud();
        if inject_to_active_app && !final_text.trim().is_empty() {
            match self.platform.inject_text(&final_text) {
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
            app_name: Some(format!("{:?}", self.platform.active_app_category())),
        };

        if !final_text.trim().is_empty() {
            if let Ok(storage) = self.storage.lock() {
                let _ = storage.append_history(&entry);
            }
            self.refresh_storage_caches();
        }
        self.set_error(None);
    }

    fn transcribe_with_active_engine(
        &self,
        samples_16k: &[f32],
        settings: &AppSettings,
        dictionary: &[DictionaryEntry],
    ) -> Result<TranscriptResult, String> {
        let catalog = default_stt_catalog();
        let active = catalog
            .iter()
            .find(|m| m.id == settings.selected_model_id && is_model_downloaded(&self.models_dir, m))
            .or_else(|| catalog.iter().find(|m| is_model_downloaded(&self.models_dir, m)))
            .ok_or_else(|| "Download TinyASR or a Whisper model in Models & AI first.".to_string())?;

        let hint = if settings.speech_language.eq_ignore_ascii_case("auto") {
            None
        } else {
            Some(settings.speech_language.as_str())
        };

        match active.engine_kind {
            STTEngineKind::TinyASR => {
                if let Ok(mut guard) = self.parakeet.lock() {
                    *guard = None;
                }
                let bundle_dir = model_local_path(&self.models_dir, active);
                let mut engine_guard = self.tinyasr.lock().map_err(|e| e.to_string())?;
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
            STTEngineKind::Parakeet => {
                if let Ok(mut guard) = self.tinyasr.lock() {
                    *guard = None;
                }
                let bundle_dir = model_local_path(&self.models_dir, active);
                let mut engine_guard = self.parakeet.lock().map_err(|e| e.to_string())?;
                let needs_load = engine_guard
                    .as_ref()
                    .map(|e| e.bundle_dir() != bundle_dir.as_path())
                    .unwrap_or(true);
                if needs_load {
                    logger::info(&format!(
                        "Loading NVIDIA Parakeet TDT v3 bundle from {}",
                        bundle_dir.display()
                    ));
                    *engine_guard = Some(ParakeetEngine::load(&bundle_dir)?);
                }
                let engine = engine_guard
                    .as_ref()
                    .ok_or_else(|| "NVIDIA Parakeet not loaded.".to_string())?;
                engine.transcribe(samples_16k)
            }
            STTEngineKind::Whisper => {
                if let Ok(mut guard) = self.tinyasr.lock() {
                    *guard = None;
                }
                if let Ok(mut guard) = self.parakeet.lock() {
                    *guard = None;
                }
                let model_path = model_local_path(&self.models_dir, active);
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
                self.whisper
                    .transcribe(&model_path, samples_16k, hint, prompt.as_deref())
            }
            STTEngineKind::LocalLLM => Err("Selected model is not a speech recognition model.".into()),
        }
    }

    fn resolve_ai_config(&self, settings: &AppSettings) -> Result<Option<AIConfig>, String> {
        match settings.ai_provider.as_str() {
            "localLlama" => {
                let catalog = default_llm_catalog();
                let model = catalog
                    .iter()
                    .find(|m| m.id == settings.selected_llm_model_id && is_model_downloaded(&self.models_dir, m))
                    .or_else(|| catalog.iter().find(|m| is_model_downloaded(&self.models_dir, m)));
                let Some(model) = model else {
                    return Ok(None);
                };
                let path = model_local_path(&self.models_dir, model);
                let mut llama = self.local_llama.lock().map_err(|e| e.to_string())?;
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

    pub fn download_model_async(self: &Arc<Self>, model: ModelDescriptor) {
        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            rt.set_error(None);
            if let Ok(mut map) = rt.download_progress.lock() {
                map.insert(model.id.clone(), 0.01);
            }
            rt.request_repaint();
            logger::info(&format!("Downloading model {}", model.id));

            let rt_prog = Arc::clone(&rt);
            let mid = model.id.clone();
            let res = core_download_model(&rt.models_dir, &model, move |p| {
                if let Ok(mut map) = rt_prog.download_progress.lock() {
                    map.insert(mid.clone(), p as f32);
                }
                rt_prog.request_repaint();
            });

            if let Ok(mut map) = rt.download_progress.lock() {
                map.remove(&model.id);
            }
            if let Err(err) = res {
                logger::error(&format!("Model download failed ({}): {err}", model.id));
                rt.set_error(Some(err));
            } else {
                logger::info(&format!("Model {} downloaded successfully", model.id));
                rt.refresh_downloaded_models_cache();
            }
            rt.request_repaint();
        });
    }

    pub fn delete_model_async(self: &Arc<Self>, model: ModelDescriptor) {
        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            if model.engine_kind == STTEngineKind::TinyASR {
                if let Ok(mut guard) = rt.tinyasr.lock() {
                    *guard = None;
                }
            } else if model.engine_kind == STTEngineKind::Parakeet {
                if let Ok(mut guard) = rt.parakeet.lock() {
                    *guard = None;
                }
            } else if model.engine_kind == STTEngineKind::LocalLLM {
                if let Ok(mut guard) = rt.local_llama.lock() {
                    guard.stop();
                }
            }
            if let Err(err) = core_delete_model(&rt.models_dir, &model) {
                rt.set_error(Some(err));
            } else {
                rt.refresh_downloaded_models_cache();
            }
        });
    }

    pub fn install_local_ai_runtime_async(self: &Arc<Self>) {
        if self.installing_runtime.swap(true, Ordering::SeqCst) {
            return;
        }
        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            rt.set_error(None);
            let res = rt
                .local_llama
                .lock()
                .map_err(|e| e.to_string())
                .and_then(|g| g.install_windows_runtime().map(|_| ()));
            rt.installing_runtime.store(false, Ordering::SeqCst);
            if let Err(err) = res {
                logger::error(&format!("llama-server install failed: {err}"));
                rt.set_error(Some(err));
            } else {
                rt.local_ai_runtime_installed.store(true, Ordering::Relaxed);
                logger::info("Local llama-server runtime installed");
            }
            rt.request_repaint();
        });
    }

    pub fn transcribe_file_async(self: &Arc<Self>, file_path: PathBuf) {
        if self.file_busy.swap(true, Ordering::SeqCst) {
            return;
        }
        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            rt.set_error(None);
            let settings = rt.settings_snapshot();
            let dictionary = rt.dictionary_cache.lock().map(|g| g.clone()).unwrap_or_default();
            let res = decode_to_16khz_mono(&file_path)
                .and_then(|pcm| rt.transcribe_with_active_engine(&pcm, &settings, &dictionary));
            rt.file_busy.store(false, Ordering::SeqCst);
            match res {
                Ok(tr) => {
                    let name = file_path
                        .file_name()
                        .and_then(|s| s.to_str())
                        .unwrap_or("audio")
                        .to_string();
                    if let Ok(mut g) = rt.file_result.lock() {
                        *g = Some(FileJobResult {
                            file_name: name,
                            text: tr.text,
                            engine_name: tr.engine_name,
                            duration_seconds: tr.duration_seconds,
                            segments: tr.segments,
                        });
                    }
                    if let Ok(mut ai) = rt.file_ai_output.lock() {
                        *ai = None;
                    }
                }
                Err(err) => rt.set_error(Some(err)),
            }
            rt.request_repaint();
        });
    }

    pub fn run_file_ai_template_async(self: &Arc<Self>, transcript: String, tpl: MeetingAITemplate) {
        if self.file_ai_busy.swap(true, Ordering::SeqCst) {
            return;
        }
        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            let settings = rt.settings_snapshot();
            let res = rt
                .resolve_ai_config(&settings)
                .and_then(|opt| opt.ok_or_else(|| "Download a Qwen2.5 model in Models & AI first.".to_string()))
                .and_then(|cfg| run_meeting_template(&cfg, &transcript, tpl));
            rt.file_ai_busy.store(false, Ordering::SeqCst);
            match res {
                Ok(out) => {
                    if let Ok(mut g) = rt.file_ai_output.lock() {
                        *g = Some(out);
                    }
                }
                Err(err) => rt.set_error(Some(err)),
            }
            rt.request_repaint();
        });
    }

    pub fn check_for_updates_async(self: &Arc<Self>, lang: String) {
        if self.checking_updates.swap(true, Ordering::SeqCst) {
            return;
        }
        let channel = self.settings_snapshot().update_channel;
        if let Ok(mut st) = self.update_state.lock() {
            *st = UpdateCheckState::Checking;
        }
        self.request_repaint();

        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            logger::info(&format!(
                "Checking Windows updates (channel={channel}, current={})",
                env!("CARGO_PKG_VERSION")
            ));
            let client = match reqwest::blocking::Client::builder()
                .user_agent("SmoothSay-Windows")
                .timeout(Duration::from_secs(15))
                .build()
            {
                Ok(c) => c,
                Err(e) => {
                    rt.checking_updates.store(false, Ordering::SeqCst);
                    if let Ok(mut st) = rt.update_state.lock() {
                        *st = UpdateCheckState::Error(e.to_string());
                    }
                    rt.request_repaint();
                    return;
                }
            };

            // 1) Fetch Windows-only Version History from GitHub Pages (falls back to bundled changelog)
            let feed_url = if lang == "en" {
                "https://r1sox.github.io/SmoothSay/releases-windows.en.json"
            } else {
                "https://r1sox.github.io/SmoothSay/releases-windows.json"
            };
            let remote_history: Option<Vec<RemoteReleaseItem>> = client
                .get(feed_url)
                .send()
                .ok()
                .filter(|r| r.status().is_success())
                .and_then(|r| r.json::<PagesReleasesFeed>().ok())
                .map(|feed| {
                    feed.releases
                        .into_iter()
                        .map(|entry| {
                            let mut md = String::new();
                            for sec in entry.sections {
                                if !md.is_empty() {
                                    md.push('\n');
                                }
                                md.push_str("### ");
                                md.push_str(&sec.title);
                                md.push('\n');
                                for item in sec.items {
                                    md.push_str("- ");
                                    md.push_str(&item);
                                    md.push('\n');
                                }
                            }
                            RemoteReleaseItem {
                                version: entry.version,
                                date: entry.date,
                                notes_markdown: md,
                                notes: String::new(),
                            }
                        })
                        .collect()
                })
                .filter(|v: &Vec<RemoteReleaseItem>| !v.is_empty());

            let history_items = remote_history.unwrap_or_else(|| parse_bundled_windows_changelog(&lang));
            if let Ok(mut g) = rt.releases_cache.lock() {
                *g = history_items;
            }

            // 2) Check GitHub Releases for any unified (`v*`) or Windows (`win-v*`) release with a `.exe` asset
            let res = client
                .get("https://api.github.com/repos/r1soX/SmoothSay/releases?per_page=25")
                .send()
                .map_err(|e| format!("Network error: {e}"))
                .and_then(|r| {
                    if !r.status().is_success() {
                        Err(format!("GitHub API HTTP {}", r.status()))
                    } else {
                        r.json::<Vec<GitHubReleaseDto>>().map_err(|e| e.to_string())
                    }
                });

            rt.checking_updates.store(false, Ordering::SeqCst);
            match res {
                Ok(all_releases) => {
                    let win_releases: Vec<GitHubReleaseDto> = all_releases
                        .into_iter()
                        .filter(|r| {
                            !r.draft
                                && (r.tag_name.starts_with("win-v") || r.tag_name.starts_with('v'))
                                && r.assets
                                    .iter()
                                    .any(|a| a.name.to_ascii_lowercase().ends_with(".exe"))
                        })
                        .collect();

                    // Filter by selected channel ("stable" vs "beta")
                    let allow_beta = channel == "beta";
                    let best = win_releases
                        .into_iter()
                        .filter(|r| {
                            let ver = strip_win_tag_prefix(&r.tag_name);
                            let is_pre = r.prerelease || is_prerelease_ver(ver);
                            allow_beta || !is_pre
                        })
                        .max_by(|a, b| {
                            compare_semver(
                                strip_win_tag_prefix(&a.tag_name),
                                strip_win_tag_prefix(&b.tag_name),
                            )
                        });

                    let current = env!("CARGO_PKG_VERSION");
                    let next_state = match best {
                        Some(rel) => {
                            let latest_ver = strip_win_tag_prefix(&rel.tag_name).to_string();
                            let exe_url = rel
                                .assets
                                .into_iter()
                                .find(|a| a.name.to_ascii_lowercase().ends_with(".exe"))
                                .map(|a| a.browser_download_url);
                            if compare_semver(&latest_ver, current) == std::cmp::Ordering::Greater {
                                if let Some(url) = exe_url {
                                    logger::info(&format!(
                                        "Update available: v{latest_ver} (current v{current})"
                                    ));
                                    UpdateCheckState::Available {
                                        is_prerelease: rel.prerelease || is_prerelease_ver(&latest_ver),
                                        version: latest_ver,
                                        download_url: url,
                                    }
                                } else {
                                    UpdateCheckState::UpToDate
                                }
                            } else {
                                logger::info(&format!(
                                    "Up to date (current v{current}, latest on {channel} is v{latest_ver})"
                                ));
                                UpdateCheckState::UpToDate
                            }
                        }
                        None => {
                            logger::info(&format!(
                                "No published Windows releases on {channel} channel yet"
                            ));
                            UpdateCheckState::UpToDate
                        }
                    };
                    if let Ok(mut st) = rt.update_state.lock() {
                        *st = next_state;
                    }
                }
                Err(err) => {
                    logger::error(&format!("Update check failed: {err}"));
                    if let Ok(mut st) = rt.update_state.lock() {
                        *st = UpdateCheckState::Error(err);
                    }
                }
            }
            rt.request_repaint();
        });
    }

    /// Downloads the Windows NSIS `.exe` update with live progress, stops local runtimes,
    /// launches the installer, and exits so the upgrade completes cleanly.
    pub fn download_and_install_update_async(self: &Arc<Self>, version: String, url: String) {
        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            use std::io::{Read, Write};

            logger::info(&format!("Downloading SmoothSay update v{version} from {url}"));
            if let Ok(mut st) = rt.update_state.lock() {
                *st = UpdateCheckState::Downloading {
                    version: version.clone(),
                    progress: 0.01,
                };
            }
            rt.request_repaint();

            let dest = std::env::temp_dir().join(format!("SmoothSay-{version}-windows-x64-setup.exe"));
            let dl_res: Result<(), String> = (|| {
                let client = reqwest::blocking::Client::builder()
                    .user_agent("SmoothSay-Windows")
                    .timeout(Duration::from_secs(300))
                    .build()
                    .map_err(|e| e.to_string())?;
                let mut resp = client
                    .get(&url)
                    .send()
                    .map_err(|e| format!("Download failed: {e}"))?;
                if !resp.status().is_success() {
                    return Err(format!("HTTP {} downloading update", resp.status()));
                }
                let total = resp.content_length().unwrap_or(0);
                let mut out = std::fs::File::create(&dest).map_err(|e| e.to_string())?;
                let mut buf = [0u8; 64 * 1024];
                let mut done: u64 = 0;
                loop {
                    let n = resp.read(&mut buf).map_err(|e| e.to_string())?;
                    if n == 0 {
                        break;
                    }
                    out.write_all(&buf[..n]).map_err(|e| e.to_string())?;
                    done += n as u64;
                    let prog = if total > 0 {
                        (done as f32 / total as f32).clamp(0.01, 0.99)
                    } else {
                        0.5
                    };
                    if let Ok(mut st) = rt.update_state.lock() {
                        *st = UpdateCheckState::Downloading {
                            version: version.clone(),
                            progress: prog,
                        };
                    }
                    rt.request_repaint();
                }
                Ok(())
            })();

            match dl_res {
                Ok(()) => {
                    logger::info(&format!(
                        "Update downloaded to {}; shutting down and launching installer",
                        dest.display()
                    ));
                    rt.shutdown();
                    if let Err(err) = std::process::Command::new(&dest).spawn() {
                        logger::error(&format!("Failed to launch update installer: {err}"));
                        if let Ok(mut st) = rt.update_state.lock() {
                            *st = UpdateCheckState::Error(format!("Failed to launch installer: {err}"));
                        }
                        rt.request_repaint();
                        return;
                    }
                    std::thread::sleep(Duration::from_millis(250));
                    std::process::exit(0);
                }
                Err(err) => {
                    logger::error(&format!("Update download error: {err}"));
                    if let Ok(mut st) = rt.update_state.lock() {
                        *st = UpdateCheckState::Error(err);
                    }
                    rt.request_repaint();
                }
            }
        });
    }

    pub fn export_transcript(format: &str, text: &str, segments: &[TranscriptSegment]) -> String {
        match format {
            "srt" => export_srt(segments),
            "vtt" => export_vtt(segments),
            "md" => format!("# Transcript\n\n{text}\n"),
            _ => text.to_string(),
        }
    }

    pub fn copy_to_clipboard(&self, text: &str) {
        let owned = text.to_string();
        std::thread::spawn(move || {
            if let Ok(mut cb) = arboard::Clipboard::new() {
                let _ = cb.set_text(owned);
            }
        });
    }

    pub fn upsert_dictionary(self: &Arc<Self>, spoken: &str, replacement: &str) {
        let rt = Arc::clone(self);
        let s = spoken.to_string();
        let r = replacement.to_string();
        std::thread::spawn(move || {
            if let Ok(storage) = rt.storage.lock() {
                let _ = storage.upsert_dictionary_entry(&s, &r);
            }
            rt.refresh_storage_caches();
        });
    }

    pub fn delete_dictionary(self: &Arc<Self>, id: &str) {
        let rt = Arc::clone(self);
        let id = id.to_string();
        std::thread::spawn(move || {
            if let Ok(storage) = rt.storage.lock() {
                let _ = storage.delete_dictionary_entry(&id);
            }
            rt.refresh_storage_caches();
        });
    }

    pub fn delete_history(self: &Arc<Self>, id: &str) {
        let rt = Arc::clone(self);
        let id = id.to_string();
        std::thread::spawn(move || {
            if let Ok(storage) = rt.storage.lock() {
                let _ = storage.delete_history_entry(&id);
            }
            rt.refresh_storage_caches();
        });
    }

    pub fn clear_history(self: &Arc<Self>) {
        let rt = Arc::clone(self);
        std::thread::spawn(move || {
            if let Ok(storage) = rt.storage.lock() {
                let _ = storage.clear_history();
            }
            rt.refresh_storage_caches();
        });
    }

    pub fn shutdown(&self) {
        logger::info("SmoothSay shutting down — stopping background runtimes");
        set_review_mode(false);
        if let Ok(mut guard) = self.parakeet.lock() {
            *guard = None;
        }
        if let Ok(mut llama) = self.local_llama.lock() {
            llama.stop();
        }
    }
}

fn is_prerelease_ver(ver: &str) -> bool {
    let low = ver.to_lowercase();
    low.contains("beta") || low.contains("alpha") || low.contains("rc")
}

/// Compares SemVer strings including prerelease (`1.0.0 > 1.0.0-beta.2 > 1.0.0-beta.1`).
fn compare_semver(a: &str, b: &str) -> std::cmp::Ordering {
    fn parse(v: &str) -> ((u64, u64, u64), Option<u64>) {
        let clean = v.trim().trim_start_matches('v');
        let (core, pre) = clean.split_once('-').map_or((clean, None), |(c, p)| (c, Some(p)));
        let mut nums = core.split('.').map(|s| s.parse::<u64>().unwrap_or(0));
        let triple = (
            nums.next().unwrap_or(0),
            nums.next().unwrap_or(0),
            nums.next().unwrap_or(0),
        );
        let pre_num = pre.map(|p| {
            p.split('.')
                .last()
                .and_then(|n| n.parse::<u64>().ok())
                .unwrap_or(0)
        });
        (triple, pre_num)
    }

    let (ac, ap) = parse(a);
    let (bc, bp) = parse(b);
    match ac.cmp(&bc) {
        std::cmp::Ordering::Equal => match (ap, bp) {
            (None, None) => std::cmp::Ordering::Equal,
            (None, Some(_)) => std::cmp::Ordering::Greater, // stable > prerelease
            (Some(_), None) => std::cmp::Ordering::Less,
            (Some(x), Some(y)) => x.cmp(&y),
        },
        other => other,
    }
}

fn strip_win_tag_prefix(tag: &str) -> &str {
    tag.strip_prefix("win-v")
        .or_else(|| tag.strip_prefix('v'))
        .unwrap_or(tag)
}

fn parse_bundled_windows_changelog(lang: &str) -> Vec<RemoteReleaseItem> {
    let md = if lang == "en" {
        include_str!("../../CHANGELOG.en.md")
    } else {
        include_str!("../../CHANGELOG.md")
    };
    let mut items = Vec::new();
    let mut cur_ver: Option<String> = None;
    let mut cur_date = String::new();
    let mut cur_lines: Vec<String> = Vec::new();

    for line in md.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("## [") {
            if let Some(ver) = cur_ver.take() {
                if !ver.eq_ignore_ascii_case("unreleased") {
                    items.push(RemoteReleaseItem {
                        version: ver,
                        date: cur_date.clone(),
                        notes_markdown: cur_lines.join("\n").trim().to_string(),
                        notes: String::new(),
                    });
                }
                cur_lines.clear();
            }
            if let Some((v, after)) = rest.split_once(']') {
                let v_trim = v.trim();
                if v_trim.eq_ignore_ascii_case("unreleased") {
                    cur_ver = None;
                    cur_date.clear();
                } else {
                    cur_ver = Some(v_trim.to_string());
                    cur_date = after.trim().trim_start_matches('-').trim().to_string();
                }
            }
        } else if cur_ver.is_some() && !trimmed.is_empty() {
            cur_lines.push(trimmed.to_string());
        }
    }
    if let Some(ver) = cur_ver {
        if !ver.eq_ignore_ascii_case("unreleased") {
            items.push(RemoteReleaseItem {
                version: ver,
                date: cur_date,
                notes_markdown: cur_lines.join("\n").trim().to_string(),
                notes: String::new(),
            });
        }
    }
    items
}
