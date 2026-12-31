mod commands;
mod platform;

use smoothsay_core::storage::Storage;
use std::sync::Mutex;
use tauri::Manager;

pub struct AppState {
    pub storage: Mutex<Storage>,
    pub selected_model_id: Mutex<String>,
    pub platform: Box<dyn smoothsay_core::platform::PlatformAdapter>,
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .setup(|app| {
            let db_path = app
                .path()
                .app_local_data_dir()
                .map(|dir| dir.join("smoothsay.sqlite3"))
                .ok();
            let storage = db_path
                .as_deref()
                .and_then(|p| Storage::open_file(p).ok())
                .unwrap_or_else(|| Storage::open_in_memory().expect("in-memory SQLite"));

            app.manage(AppState {
                storage: Mutex::new(storage),
                selected_model_id: Mutex::new("tinyasr-en-ru-uk".to_string()),
                platform: platform::default_platform_adapter(),
            });
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            commands::get_app_snapshot,
            commands::list_dictionary,
            commands::upsert_dictionary_entry,
        ])
        .run(tauri::generate_context!())
        .expect("error while running SmoothSay for Windows");
}
