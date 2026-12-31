import { invoke } from "@tauri-apps/api/core";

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

export interface AppSnapshot {
  version: string;
  platform: string;
  selected_model_id: string;
  stt_models: ModelDescriptor[];
  llm_models: ModelDescriptor[];
  dictionary_count: number;
  history_count: number;
}

const isTauri = () => typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;

export async function fetchAppSnapshot(): Promise<AppSnapshot> {
  if (!isTauri()) {
    return {
      version: "0.0.0-dev",
      platform: "browser-preview",
      selected_model_id: "tinyasr-en-ru-uk",
      stt_models: [
        {
          id: "tinyasr-en-ru-uk",
          display_name: "TinyASR Ultra-Fast (EN / RU / UK)",
          engine_kind: "tinyASR",
          approximate_size_mb: 38,
          is_recommended: true,
          summary: "CPU 60x real-time · low RAM · Apache-2.0",
        },
        {
          id: "large-v3-turbo-q5_0",
          display_name: "Whisper Large v3 Turbo (Q5_0)",
          engine_kind: "whisper",
          approximate_size_mb: 574,
          is_recommended: false,
          summary: "Highest accuracy for noise & mixed RU/EN",
        },
      ],
      llm_models: [
        {
          id: "qwen2.5-3b-instruct-q4_k_m",
          display_name: "Qwen2.5 3B Instruct (Q4_K_M)",
          engine_kind: "localLLM",
          approximate_size_mb: 2000,
          is_recommended: true,
          summary: "Local AI editor, Voice Commands & RU/EN translation",
        },
      ],
      dictionary_count: 0,
      history_count: 0,
    };
  }
  return invoke<AppSnapshot>("get_app_snapshot");
}

export async function listDictionary(): Promise<DictionaryEntry[]> {
  if (!isTauri()) return [];
  return invoke<DictionaryEntry[]>("list_dictionary");
}

export async function upsertDictionaryEntry(spoken: string, replacement: string): Promise<DictionaryEntry> {
  if (!isTauri()) {
    return { id: crypto.randomUUID(), spoken, replacement };
  }
  return invoke<DictionaryEntry>("upsert_dictionary_entry", { spoken, replacement });
}
