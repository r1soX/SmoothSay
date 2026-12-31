pub mod ai;
pub mod audio_decode;
pub mod domain;
pub mod downloader;
pub mod exporter;
pub mod meeting;
pub mod models;
pub mod platform;
pub mod prompts;
pub mod redactor;
pub mod settings;
pub mod snippets;
pub mod storage;
pub mod stt;

#[cfg(test)]
mod tests {
    use super::*;
    use domain::{AppCategory, DictationHistoryEntry, DictionaryEntry, PostProcessingTone, STTEngineKind, TranscriptSegment};

    #[test]
    fn classifies_windows_processes() {
        assert_eq!(AppCategory::from_process_name("OUTLOOK.EXE"), AppCategory::Mail);
        assert_eq!(AppCategory::from_process_name("Code.exe"), AppCategory::Code);
        assert_eq!(AppCategory::from_process_name("Telegram.exe"), AppCategory::Chat);
        assert_eq!(AppCategory::from_process_name("WINWORD.EXE"), AppCategory::Document);
        assert_eq!(AppCategory::from_process_name("explorer.exe"), AppCategory::Other);
    }

    #[test]
    fn resolves_auto_tone_by_app_category() {
        assert_eq!(
            prompts::resolve_effective_tone(PostProcessingTone::Auto, AppCategory::Mail),
            PostProcessingTone::Professional
        );
        assert_eq!(
            prompts::resolve_effective_tone(PostProcessingTone::Auto, AppCategory::Code),
            PostProcessingTone::Concise
        );
        assert_eq!(
            prompts::resolve_effective_tone(PostProcessingTone::Auto, AppCategory::Chat),
            PostProcessingTone::Natural
        );
    }

    #[test]
    fn expands_russian_and_english_snippets_on_word_boundaries() {
        let entries = vec![
            DictionaryEntry {
                id: "1".into(),
                spoken: "моя почта".into(),
                replacement: "vlad@example.com".into(),
            },
            DictionaryEntry {
                id: "2".into(),
                spoken: "pr".into(),
                replacement: "pull request".into(),
            },
        ];
        let out = snippets::expand_snippets("Отправь на Моя Почта этот PR для preview.", &entries);
        assert_eq!(out, "Отправь на vlad@example.com этот pull request для preview.");
    }

    #[test]
    fn redacts_and_restores_api_keys() {
        let input = "Use key sk-1234567890abcdef and ghp_abcdefghijkl1234.";
        let res = redactor::redact_secrets(input);
        assert!(!res.redacted.contains("sk-1234567890abcdef"));
        assert!(!res.redacted.contains("ghp_abcdefghijkl1234"));
        assert_eq!(redactor::restore_secrets(&res.redacted, &res.mapping), input);
    }

    #[test]
    fn merges_dual_track_meetings_and_filters_bleed() {
        let mic = vec![
            TranscriptSegment::new(0.0, 2.0, "Hello team let's start"),
            TranscriptSegment::new(3.1, 5.0, "Sounds good I will handle release"),
        ];
        let sys = vec![TranscriptSegment::new(3.0, 5.2, "Sounds good I will handle release")];
        let merged = meeting::merge_dual_track(&mic, &sys, "You", "Other");
        assert_eq!(merged.segments.len(), 2);
        assert!(merged.segments[0].text.starts_with("[You]"));
        assert!(merged.segments[1].text.starts_with("[Other]"));
    }

    #[test]
    fn exports_valid_srt_and_vtt() {
        let segs = vec![TranscriptSegment::new(1.5, 4.25, "Hello Windows")];
        let srt = exporter::export_srt(&segs);
        let vtt = exporter::export_vtt(&segs);
        assert!(srt.contains("00:00:01,500 --> 00:00:04,250"));
        assert!(vtt.starts_with("WEBVTT\n\n"));
        assert!(vtt.contains("00:00:01.500 --> 00:00:04.250"));
    }

    #[test]
    fn sqlite_storage_round_trips_dictionary_and_history() {
        let store = storage::Storage::open_in_memory().unwrap();
        let entry = store.upsert_dictionary_entry("smooth say", "SmoothSay").unwrap();
        assert_eq!(entry.replacement, "SmoothSay");
        let list = store.list_dictionary_entries().unwrap();
        assert_eq!(list.len(), 1);

        let hist = DictationHistoryEntry {
            id: "h1".into(),
            created_at_epoch: 1_767_139_200,
            raw_text: "hello".into(),
            final_text: "Hello!".into(),
            used_ai: true,
            engine_name: "tinyasr".into(),
            app_name: Some("Code.exe".into()),
        };
        store.append_history(&hist).unwrap();
        let history = store.list_history(10).unwrap();
        assert_eq!(history.len(), 1);
        assert_eq!(history[0].engine_name, "tinyasr");
    }

    #[test]
    fn stt_catalog_defaults_to_tinyasr_ultra_fast() {
        let catalog = models::default_stt_catalog();
        assert_eq!(catalog[0].id, "tinyasr-en-ru-uk");
        assert_eq!(catalog[0].engine_kind, STTEngineKind::TinyASR);
        assert_eq!(catalog[0].bundle_assets.len(), 3);
    }
}
