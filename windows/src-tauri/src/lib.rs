mod audio;
mod commands;
mod local_llm;
mod logger;
mod platform;
mod sounds;
mod whisper;

use crate::audio::ActiveRecording;
use crate::local_llm::LocalLlamaRuntime;
use crate::platform::HotkeyEvent;
use crate::whisper::WhisperRuntime;
use smoothsay_core::settings::AppSettings;
use smoothsay_core::storage::Storage;
use smoothsay_core::stt::TinyASREngine;
use std::fs::OpenOptions;
use std::path::PathBuf;
use std::sync::atomic::AtomicU64;
use std::sync::{Arc, Mutex};
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{Emitter, Manager, RunEvent, WindowEvent};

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

pub struct AppState {
    pub storage: Mutex<Storage>,
    pub settings: Mutex<AppSettings>,
    pub settings_path: PathBuf,
    pub data_dir: PathBuf,
    pub models_dir: PathBuf,
    pub tinyasr: Mutex<Option<TinyASREngine>>,
    pub whisper: WhisperRuntime,
    pub local_llama: Mutex<LocalLlamaRuntime>,
    pub active_recording: Mutex<Option<ActiveRecording>>,
    pub active_selected_text: Mutex<Option<String>>,
    pub pending_review: Mutex<Option<PendingReview>>,
    pub review_seq: AtomicU64,
    pub platform: Box<dyn smoothsay_core::platform::PlatformAdapter>,
}

/// Uses the app installation directory if writable (e.g. per-user install), otherwise `%LOCALAPPDATA%\SmoothSay`.
fn resolve_writable_data_dir(fallback: PathBuf) -> PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let probe = dir.join(".smoothsay-write-probe");
            if OpenOptions::new().create(true).write(true).open(&probe).is_ok() {
                let _ = std::fs::remove_file(&probe);
                return dir.to_path_buf();
            }
        }
    }
    fallback
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .on_window_event(|window, event| {
            if window.label() == "main" {
                if let WindowEvent::CloseRequested { api, .. } = event {
                    api.prevent_close();
                    let _ = window.hide();
                    logger::info("Main window hidden to system tray");
                }
            }
        })
        .setup(|app| {
            let fallback_dir = app
                .path()
                .app_local_data_dir()
                .unwrap_or_else(|_| std::env::temp_dir().join("SmoothSay"));
            let data_dir = resolve_writable_data_dir(fallback_dir);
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
            let is_ru = settings.ui_language == "ru";
            logger::info(&format!(
                "Config loaded: stt={}, llm={}, ai_mode={}, ai_provider={}, translation={:?}, lang={}",
                settings.selected_model_id,
                settings.selected_llm_model_id,
                settings.ai_mode,
                settings.ai_provider,
                settings.translation_mode,
                settings.ui_language
            ));

            let db_path = data_dir.join("smoothsay.sqlite3");
            let storage = Storage::open_file(&db_path)
                .unwrap_or_else(|_| Storage::open_in_memory().expect("in-memory SQLite"));

            // Register AppState IMMEDIATELY before any window IPC or background threads!
            app.manage(AppState {
                storage: Mutex::new(storage),
                settings: Mutex::new(settings),
                settings_path,
                data_dir,
                models_dir,
                tinyasr: Mutex::new(None),
                whisper: WhisperRuntime::new(runtime_dir.join("whisper")),
                local_llama: Mutex::new(LocalLlamaRuntime::new(runtime_dir.join("llama"))),
                active_recording: Mutex::new(None),
                active_selected_text: Mutex::new(None),
                pending_review: Mutex::new(None),
                review_seq: AtomicU64::new(1),
                platform: platform::default_platform_adapter(),
            });

            if let Some(hud) = app.get_webview_window("hud") {
                let _ = hud.set_ignore_cursor_events(true);
            }

            // System tray icon so SmoothSay stays accessible when the window is closed
            let show_label = if is_ru { "Открыть SmoothSay" } else { "Open SmoothSay" };
            let quit_label = if is_ru { "Выход" } else { "Quit SmoothSay" };
            if let (Ok(show_item), Ok(quit_item)) = (
                MenuItem::with_id(app, "show", show_label, true, None::<&str>),
                MenuItem::with_id(app, "quit", quit_label, true, None::<&str>),
            ) {
                if let Ok(tray_menu) = Menu::with_items(app, &[&show_item, &quit_item]) {
                    let mut tray_builder = TrayIconBuilder::with_id("main-tray")
                        .tooltip("SmoothSay")
                        .menu(&tray_menu)
                        .show_menu_on_left_click(false)
                        .on_menu_event(|app, event| match event.id.as_ref() {
                            "show" => {
                                if let Some(win) = app.get_webview_window("main") {
                                    let _ = win.unminimize();
                                    let _ = win.show();
                                    let _ = win.set_focus();
                                }
                            }
                            "quit" => {
                                logger::info("Quit requested from system tray");
                                if let Some(state) = app.try_state::<AppState>() {
                                    if let Ok(mut llama) = state.local_llama.lock() {
                                        llama.stop();
                                    }
                                }
                                app.exit(0);
                            }
                            _ => {}
                        })
                        .on_tray_icon_event(|tray, event| {
                            if let TrayIconEvent::Click {
                                button: MouseButton::Left,
                                button_state: MouseButtonState::Up,
                                ..
                            } = event
                            {
                                let app = tray.app_handle();
                                if let Some(win) = app.get_webview_window("main") {
                                    let _ = win.unminimize();
                                    let _ = win.show();
                                    let _ = win.set_focus();
                                }
                            }
                        });
                    if let Some(icon) = app.default_window_icon().cloned() {
                        tray_builder = tray_builder.icon(icon);
                    }
                    if let Err(err) = tray_builder.build(app) {
                        logger::error(&format!("Failed to create system tray icon: {err}"));
                    } else {
                        logger::info("System tray icon initialized");
                    }
                }
            }

            platform::set_hotkey_trigger(&trigger, vk);

            let handle = app.handle().clone();
            platform::start_hotkey_listener(Arc::new(move |ev| {
                let h = handle.clone();
                match ev {
                    HotkeyEvent::Pressed => {
                        logger::info("Global hotkey pressed");
                        if let Err(err) = commands::begin_dictation_internal(&h) {
                            logger::error(&format!("begin_dictation error: {err}"));
                            let _ = h.emit("dictation-error", err);
                        }
                    }
                    HotkeyEvent::Released => {
                        logger::info("Global hotkey released");
                        if let Err(err) = commands::finish_dictation_internal(&h, true) {
                            logger::error(&format!("finish_dictation error: {err}"));
                            let _ = h.emit("dictation-error", err);
                        }
                    }
                    HotkeyEvent::ReviewAction(action) => {
                        logger::info(&format!("Global HUD review shortcut pressed: {action}"));
                        if let Err(err) = commands::choose_hud_action_internal(&h, action) {
                            logger::error(&format!("choose_hud_action error: {err}"));
                            let _ = h.emit("dictation-error", err);
                        }
                    }
                }
            }));

            let _ = app.emit("dictation-state", "idle");
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            commands::get_app_snapshot,
            commands::save_settings,
            commands::list_microphones,
            commands::download_model,
            commands::delete_model,
            commands::install_local_ai_runtime,
            commands::reveal_models_folder,
            commands::open_log_file,
            commands::open_external_url,
            commands::check_for_updates,
            commands::preview_hud,
            commands::choose_hud_action,
            commands::start_recording,
            commands::stop_recording_and_transcribe,
            commands::transcribe_audio_file,
            commands::run_ai_template,
            commands::export_transcript_text,
            commands::list_dictionary,
            commands::upsert_dictionary_entry,
            commands::delete_dictionary_entry,
            commands::list_history,
            commands::delete_history_entry,
            commands::clear_history,
            commands::copy_to_clipboard,
        ])
        .build(tauri::generate_context!())
        .expect("error while building SmoothSay for Windows");

    app.run(|app_handle, event| {
        if let RunEvent::Exit = event {
            logger::info("Application exiting — cleaning up background runtimes");
            if let Some(state) = app_handle.try_state::<AppState>() {
                if let Ok(mut llama) = state.local_llama.lock() {
                    llama.stop();
                }
            }
        }
    });
}
