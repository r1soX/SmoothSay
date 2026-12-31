import { invoke } from "@tauri-apps/api/core";
import { listen, UnlistenFn } from "@tauri-apps/api/event";
import { open } from "@tauri-apps/plugin-dialog";

export interface ModelDescriptor {
  id: string;
  display_name: string;
  engine_kind: "whisper" | "tinyASR" | "localLLM";
  approximate_size_mb: number;
  is_recommended: boolean;
  summary: string;
}

export interface DictionaryEntry {
  id: string;
  spoken: string;
  replacement: string;
}

export interface DictationHistoryEntry {
  id: string;
  created_at_epoch: number;
  raw_text: string;
  final_text: string;
  used_ai: boolean;
  engine_name: string;
  app_name: string | null;
}

export interface TranscriptSegment {
  start_seconds: number;
  end_seconds: number;
  text: string;
}

export interface TranscriptResult {
  text: string;
  language: string | null;
  duration_seconds: number;
  engine_name: string;
  segments: TranscriptSegment[];
}

export interface AppSettings {
  ui_language: "ru" | "en";
  is_enabled: boolean;
  selected_model_id: string;
  selected_llm_model_id: string;
  speech_language: string;
  hotkey_trigger: string;
  hotkey_vk: number;
  hotkey_label: string;
  selected_microphone: string | null;
  ai_mode: "rawOnly" | "autoAI" | "askInHUD";
  ai_provider: string;
  ai_tone: "auto" | "natural" | "professional" | "concise";
  translation_mode: "disabled" | "toEnglish" | "toRussian";
  ollama_base_url: string;
  ollama_model: string;
  openai_base_url: string;
  openai_model: string;
  openai_api_key: string;
  hud_animation: string;
  hud_position: string;
  show_recording_timer: boolean;
  recording_sounds: boolean;
  launch_at_login: boolean;
  auto_check_updates: boolean;
  watch_folder_path: string;
  watch_folder_enabled: boolean;
  watch_folder_format: string;
}

export interface RemoteReleaseItem {
  version: string;
  date: string;
  notes_markdown: string;
  notes: string;
}

export interface AppSnapshot {
  version: string;
  platform: string;
  data_dir_path: string;
  models_dir_path: string;
  settings: AppSettings;
  stt_models: ModelDescriptor[];
  llm_models: ModelDescriptor[];
  downloaded_model_ids: string[];
  total_storage_mb: number;
  local_ai_runtime_installed: boolean;
  whisper_runtime_installed: boolean;
  microphones: string[];
  dictionary: DictionaryEntry[];
  history: DictationHistoryEntry[];
  is_recording: boolean;
}

export const fetchAppSnapshot = () => invoke<AppSnapshot>("get_app_snapshot");
export const saveSettings = (settings: AppSettings) => invoke<void>("save_settings", { settings });
export const listMicrophones = () => invoke<string[]>("list_microphones");
export const downloadModel = (modelId: string) => invoke<void>("download_model", { modelId });
export const deleteModel = (modelId: string) => invoke<void>("delete_model", { modelId });
export const installLocalAIRuntime = () => invoke<void>("install_local_ai_runtime");
export const previewHud = () => invoke<void>("preview_hud");
export const chooseHudAction = (action: "raw" | "ai" | "translate" | "cancel") =>
  invoke<DictationHistoryEntry | null>("choose_hud_action", { action });
export const openLogFile = () => invoke<void>("open_log_file");
export const openExternalUrl = (url: string) => invoke<void>("open_external_url", { url });
export const checkForUpdates = (lang: "ru" | "en") =>
  invoke<RemoteReleaseItem[]>("check_for_updates", { lang });
export const revealModelsFolder = () => invoke<void>("reveal_models_folder");
export const startRecording = () => invoke<void>("start_recording");
export const stopRecordingAndTranscribe = (inject: boolean) =>
  invoke<DictationHistoryEntry>("stop_recording_and_transcribe", { inject });
export const transcribeAudioFile = (filePath: string) =>
  invoke<TranscriptResult>("transcribe_audio_file", { filePath });
export const runAITemplate = (transcript: string, template: "summary" | "actionItems" | "followUpEmail") =>
  invoke<string>("run_ai_template", { transcript, template });
export const exportTranscriptText = (format: "txt" | "md" | "srt" | "vtt", text: string, segments: TranscriptSegment[]) =>
  invoke<string>("export_transcript_text", { format, text, segments });
export const upsertDictionaryEntry = (spoken: string, replacement: string) =>
  invoke<DictionaryEntry>("upsert_dictionary_entry", { spoken, replacement });
export const deleteDictionaryEntry = (id: string) => invoke<void>("delete_dictionary_entry", { id });
export const deleteHistoryEntry = (id: string) => invoke<void>("delete_history_entry", { id });
export const clearHistory = () => invoke<void>("clear_history");
export const copyToClipboard = (text: string) => invoke<void>("copy_to_clipboard", { text });

export async function pickDirectory(): Promise<string | null> {
  const selected = await open({ directory: true, multiple: false });
  return typeof selected === "string" ? selected : null;
}

export async function pickAudioFile(): Promise<string | null> {
  const selected = await open({
    multiple: false,
    filters: [{ name: "Audio / Video", extensions: ["wav", "mp3", "m4a", "mp4", "ogg", "flac"] }],
  });
  return typeof selected === "string" ? selected : null;
}

export function onDownloadProgress(
  handler: (payload: { model_id: string; progress: number }) => void
): Promise<UnlistenFn> {
  return listen<{ model_id: string; progress: number }>("model-download-progress", (e) => handler(e.payload));
}

export function onDictationState(handler: (state: string) => void): Promise<UnlistenFn> {
  return listen<string>("dictation-state", (e) => handler(e.payload));
}

export function onDictationCompleted(handler: (entry: DictationHistoryEntry) => void): Promise<UnlistenFn> {
  return listen<DictationHistoryEntry>("dictation-completed", (e) => handler(e.payload));
}
