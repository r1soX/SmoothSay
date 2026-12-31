use crate::domain::TranscriptSegment;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

pub const LEADING_SILENCE_SECONDS: f64 = 0.15;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TranscriptResult {
    pub text: String,
    pub language: Option<String>,
    pub duration_seconds: f64,
    pub engine_name: String,
    pub segments: Vec<TranscriptSegment>,
}

pub struct TinyASREngine {
    models: tinyasr::Models,
    lid: Option<tinyasr::lid::Model>,
    bundle_dir: PathBuf,
}

impl TinyASREngine {
    pub fn load_bundle(bundle_dir: &Path) -> Result<Self, String> {
        let asr_path = bundle_dir.join("en-ru-uk.tzf");
        let vad_path = bundle_dir.join("silero_vad.onnx");
        let lid_path = bundle_dir.join("tinylid.bin");

        let mut models = tinyasr::Models::load_file(&asr_path, &vad_path)
            .map_err(|e| format!("Failed to load TinyASR model: {e}"))?;

        let threads = std::thread::available_parallelism()
            .map(|n| n.get().clamp(1, 8))
            .unwrap_or(4);
        models.set_threads(threads);

        let lid = std::fs::read(&lid_path)
            .ok()
            .and_then(|lid_bytes| {
                let mut m = tinyasr::lid::Model::from_bytes(&lid_bytes).ok()?;
                if let Ok(vad_bytes) = std::fs::read(&vad_path) {
                    let _ = m.set_vad(&vad_bytes);
                }
                m.set_threads(threads);
                Some(m)
            });

        Ok(Self {
            models,
            lid,
            bundle_dir: bundle_dir.to_path_buf(),
        })
    }

    pub fn bundle_dir(&self) -> &Path {
        &self.bundle_dir
    }

    pub fn transcribe(
        &self,
        samples_16k: &[f32],
        language_hint: Option<&str>,
        context_phrases: &[String],
    ) -> Result<TranscriptResult, String> {
        let duration_seconds = samples_16k.len() as f64 / 16_000.0;
        if samples_16k.is_empty() {
            return Ok(TranscriptResult {
                text: String::new(),
                language: language_hint.map(|s| s.to_string()),
                duration_seconds: 0.0,
                engine_name: "tinyasr".into(),
                segments: vec![],
            });
        }

        let pad_len = (16_000.0 * LEADING_SILENCE_SECONDS).round() as usize;
        let mut padded = vec![0.0f32; pad_len + samples_16k.len()];
        padded[pad_len..].copy_from_slice(samples_16k);

        let supported = self.models.langs();
        let lang = resolve_language(language_hint, &supported, self.lid.as_ref(), &padded);

        let mut tx = tinyasr::Transcription::new(&self.models, &lang, tinyasr::DEFAULT_BEAM)
            .map_err(|e| format!("TinyASR transcription init failed: {e}"))?;

        if !context_phrases.is_empty() {
            let refs: Vec<&str> = context_phrases.iter().map(|s| s.as_str()).collect();
            tx.set_context_phrases(&refs, tinyasr::DEFAULT_CONTEXT_SCORE);
        }

        tx.push(&padded);
        tx.finish();

        let mut all_words: Vec<(String, f64, f64)> = Vec::new();
        for piece in tx {
            for w in piece {
                let text = w.text.trim();
                if text.is_empty() {
                    continue;
                }
                let start = (w.start as f64 - LEADING_SILENCE_SECONDS).max(0.0);
                let end = (w.end as f64 - LEADING_SILENCE_SECONDS).max(start);
                all_words.push((text.to_string(), start, end));
            }
        }

        let text = all_words
            .iter()
            .map(|(w, _, _)| w.as_str())
            .collect::<Vec<_>>()
            .join(" ");
        let segments = build_segments(&all_words, 0.8);

        Ok(TranscriptResult {
            text,
            language: Some(lang),
            duration_seconds,
            engine_name: "tinyasr".into(),
            segments,
        })
    }
}

fn resolve_language(
    hint: Option<&str>,
    supported: &[&str],
    lid: Option<&tinyasr::lid::Model>,
    pcm: &[f32],
) -> String {
    if let Some(raw) = hint.map(str::trim).filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("auto")) {
        let lower = raw.to_ascii_lowercase();
        let base = lower.split('-').next().unwrap_or(&lower);
        if let Some(found) = supported.iter().find(|c| c.eq_ignore_ascii_case(&lower) || c.eq_ignore_ascii_case(base)) {
            return (*found).to_string();
        }
    }
    if let Some(lid_model) = lid {
        if let Some((detected, _prob)) = lid_model.detect(pcm, supported) {
            if !detected.is_empty() {
                return detected;
            }
        }
    }
    supported.first().copied().unwrap_or("en").to_string()
}

fn build_segments(words: &[(String, f64, f64)], max_pause_gap: f64) -> Vec<TranscriptSegment> {
    if words.is_empty() {
        return vec![];
    }
    let mut segments = Vec::new();
    let mut bucket: Vec<&(String, f64, f64)> = Vec::new();

    let flush = |bucket: &mut Vec<&(String, f64, f64)>, segments: &mut Vec<TranscriptSegment>| {
        if let (Some(first), Some(last)) = (bucket.first(), bucket.last()) {
            let text = bucket.iter().map(|w| w.0.as_str()).collect::<Vec<_>>().join(" ");
            segments.push(TranscriptSegment::new(first.1, last.2, text));
        }
        bucket.clear();
    };

    for word in words {
        if let Some(prev) = bucket.last() {
            if word.1 - prev.2 > max_pause_gap {
                flush(&mut bucket, &mut segments);
            }
        }
        bucket.push(word);
        if word.0.ends_with(['.', '!', '?', '…']) {
            flush(&mut bucket, &mut segments);
        }
    }
    flush(&mut bucket, &mut segments);
    segments
}
