use crate::AppState;
use serde::Serialize;
use smoothsay_core::domain::DictionaryEntry;
use smoothsay_core::models::{default_llm_catalog, default_stt_catalog, ModelDescriptor};
use tauri::State;

#[derive(Debug, Serialize)]
pub struct AppSnapshot {
    pub version: String,
    pub platform: String,
    pub selected_model_id: String,
    pub stt_models: Vec<ModelDescriptor>,
    pub llm_models: Vec<ModelDescriptor>,
    pub dictionary_count: usize,
    pub history_count: usize,
}

#[tauri::command]
pub fn get_app_snapshot(state: State<'_, AppState>) -> Result<AppSnapshot, String> {
    let storage = state.storage.lock().map_err(|e| e.to_string())?;
    let selected_model_id = state
        .selected_model_id
        .lock()
        .map_err(|e| e.to_string())?
        .clone();
    let dict_count = storage.list_dictionary_entries().map(|v| v.len()).unwrap_or(0);
    let hist_count = storage.list_history(500).map(|v| v.len()).unwrap_or(0);

    Ok(AppSnapshot {
        version: env!("CARGO_PKG_VERSION").to_string(),
        platform: state.platform.platform_name().to_string(),
        selected_model_id,
        stt_models: default_stt_catalog(),
        llm_models: default_llm_catalog(),
        dictionary_count: dict_count,
        history_count: hist_count,
    })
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
