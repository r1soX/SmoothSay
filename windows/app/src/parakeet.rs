use smoothsay_core::domain::TranscriptSegment;
use smoothsay_core::stt::TranscriptResult;
use std::path::{Path, PathBuf};

#[cfg(target_os = "windows")]
use sherpa_onnx::{OfflineRecognizer, OfflineRecognizerConfig, OfflineTransducerModelConfig};

pub struct ParakeetEngine {
    bundle_dir: PathBuf,
    #[cfg(target_os = "windows")]
    recognizer: OfflineRecognizer,
}

impl ParakeetEngine {
    pub fn bundle_dir(&self) -> &Path {
        &self.bundle_dir
    }

    #[cfg(target_os = "windows")]
    pub fn load(bundle_dir: &Path) -> Result<Self, String> {
        let encoder = bundle_dir.join("encoder.int8.onnx");
        let decoder = bundle_dir.join("decoder.int8.onnx");
        let joiner = bundle_dir.join("joiner.int8.onnx");
        let tokens = bundle_dir.join("tokens.txt");

        for p in [&encoder, &decoder, &joiner, &tokens] {
            if !p.exists() {
                return Err(format!("Missing NVIDIA Parakeet file: {}", p.display()));
            }
        }

        let threads = (std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(4)
            / 2)
            .clamp(2, 4) as i32;

        let mut config = OfflineRecognizerConfig::default();
        config.feat_config.sample_rate = 16_000;
        config.feat_config.feature_dim = 128;
        config.model_config.transducer = OfflineTransducerModelConfig {
            encoder: Some(encoder.to_string_lossy().into_owned()),
            decoder: Some(decoder.to_string_lossy().into_owned()),
            joiner: Some(joiner.to_string_lossy().into_owned()),
        };
        config.model_config.tokens = Some(tokens.to_string_lossy().into_owned());
        config.model_config.model_type = Some("nemo_transducer".into());
        config.model_config.provider = Some("cpu".into());
        config.model_config.num_threads = threads;
        config.model_config.debug = false;
        config.decoding_method = Some("greedy_search".into());

        let recognizer = OfflineRecognizer::create(&config).ok_or_else(|| {
            "Failed to initialize NVIDIA Parakeet TDT v3 ONNX recognizer.".to_string()
        })?;

        Ok(Self {
            bundle_dir: bundle_dir.to_path_buf(),
            recognizer,
        })
    }

    #[cfg(not(target_os = "windows"))]
    pub fn load(bundle_dir: &Path) -> Result<Self, String> {
        Ok(Self {
            bundle_dir: bundle_dir.to_path_buf(),
        })
    }

    #[cfg(target_os = "windows")]
    pub fn transcribe(&self, samples_16k: &[f32]) -> Result<TranscriptResult, String> {
        let duration = samples_16k.len() as f64 / 16_000.0;
        if samples_16k.is_empty() {
            return Ok(TranscriptResult {
                text: String::new(),
                language: None,
                duration_seconds: 0.0,
                engine_name: "parakeet-tdt-v3".into(),
                segments: Vec::new(),
            });
        }

        let stream = self.recognizer.create_stream();
        stream.accept_waveform(16_000, samples_16k);
        self.recognizer.decode(&stream);

        let Some(res) = stream.get_result() else {
            return Ok(TranscriptResult {
                text: String::new(),
                language: None,
                duration_seconds: duration,
                engine_name: "parakeet-tdt-v3".into(),
                segments: Vec::new(),
            });
        };

        let text = res.text.trim().to_string();
        let segments = build_segments(
            &res.tokens,
            res.timestamps.as_deref(),
            res.durations.as_deref(),
            &text,
            duration,
        );
        let lang = if res.lang.trim().is_empty() {
            None
        } else {
            Some(res.lang.trim().to_string())
        };

        Ok(TranscriptResult {
            text,
            language: lang,
            duration_seconds: duration,
            engine_name: "parakeet-tdt-v3".into(),
            segments,
        })
    }

    #[cfg(not(target_os = "windows"))]
    pub fn transcribe(&self, _samples_16k: &[f32]) -> Result<TranscriptResult, String> {
        Err("ParakeetEngine is only built on Windows.".into())
    }
}

#[cfg(target_os = "windows")]
fn build_segments(
    tokens: &[String],
    timestamps: Option<&[f32]>,
    durations: Option<&[f32]>,
    fallback_text: &str,
    audio_duration: f64,
) -> Vec<TranscriptSegment> {
    if fallback_text.is_empty() {
        return Vec::new();
    }
    let Some(ts) = timestamps else {
        return vec![TranscriptSegment {
            start_seconds: 0.0,
            end_seconds: audio_duration.max(0.01),
            text: fallback_text.to_string(),
        }];
    };
    if tokens.is_empty() || ts.len() != tokens.len() {
        return vec![TranscriptSegment {
            start_seconds: 0.0,
            end_seconds: audio_duration.max(0.01),
            text: fallback_text.to_string(),
        }];
    }

    let mut segments = Vec::new();
    let mut cur_text = String::new();
    let mut cur_start = ts[0] as f64;
    let mut last_end = cur_start;

    for (idx, tok) in tokens.iter().enumerate() {
        let t = ts[idx] as f64;
        let dur = durations
            .and_then(|d| d.get(idx).copied())
            .unwrap_or(0.08) as f64;
        let tok_end = (t + dur.max(0.02)).max(t);

        if cur_text.is_empty() {
            cur_start = t;
        }
        cur_text.push_str(tok);
        last_end = tok_end;

        let trimmed = cur_text.trim();
        let ends_sentence =
            trimmed.ends_with('.') || trimmed.ends_with('!') || trimmed.ends_with('?');
        if (ends_sentence && trimmed.len() >= 16)
            || (last_end - cur_start >= 8.0 && tok.starts_with(' '))
        {
            if !trimmed.is_empty() {
                segments.push(TranscriptSegment {
                    start_seconds: cur_start,
                    end_seconds: last_end.max(cur_start + 0.05),
                    text: trimmed.to_string(),
                });
            }
            cur_text.clear();
        }
    }

    let rem = cur_text.trim();
    if !rem.is_empty() {
        segments.push(TranscriptSegment {
            start_seconds: cur_start,
            end_seconds: last_end.max(cur_start + 0.05),
            text: rem.to_string(),
        });
    }

    if segments.is_empty() {
        vec![TranscriptSegment {
            start_seconds: 0.0,
            end_seconds: audio_duration.max(0.01),
            text: fallback_text.to_string(),
        }]
    } else {
        segments
    }
}
