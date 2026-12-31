use crate::domain::STTEngineKind;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ModelBundleAsset {
    pub filename: String,
    pub download_url: String,
    pub is_gzipped: bool,
    pub approximate_size_mb: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ModelDescriptor {
    pub id: String,
    pub display_name: String,
    pub engine_kind: STTEngineKind,
    pub approximate_size_mb: u32,
    pub is_recommended: bool,
    pub summary: String,
    pub bundle_assets: Vec<ModelBundleAsset>,
}

pub fn default_stt_catalog() -> Vec<ModelDescriptor> {
    vec![
        ModelDescriptor {
            id: "tinyasr-en-ru-uk".into(),
            display_name: "TinyASR Ultra-Fast (EN / RU / UK)".into(),
            engine_kind: STTEngineKind::TinyASR,
            approximate_size_mb: 38,
            is_recommended: true,
            summary: "Blazing fast on CPU (60x RT) · low RAM · Apache-2.0".into(),
            bundle_assets: vec![
                ModelBundleAsset {
                    filename: "en-ru-uk.tzf".into(),
                    download_url: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/en-ru-uk.tzf.gz".into(),
                    is_gzipped: true,
                    approximate_size_mb: 32,
                },
                ModelBundleAsset {
                    filename: "silero_vad.onnx".into(),
                    download_url: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/silero_vad.onnx.gz".into(),
                    is_gzipped: true,
                    approximate_size_mb: 2,
                },
                ModelBundleAsset {
                    filename: "tinylid.bin".into(),
                    download_url: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/tinylid.bin.gz".into(),
                    is_gzipped: true,
                    approximate_size_mb: 4,
                },
            ],
        },
        ModelDescriptor {
            id: "parakeet-tdt-0.6b-v3-int8".into(),
            display_name: "NVIDIA Parakeet TDT 0.6B v3 (RU / EN + 23)".into(),
            engine_kind: STTEngineKind::Parakeet,
            approximate_size_mb: 640,
            is_recommended: true,
            summary: "NVIDIA top accuracy · native punctuation · RU/EN + 23 languages".into(),
            bundle_assets: vec![
                ModelBundleAsset {
                    filename: "encoder.int8.onnx".into(),
                    download_url: "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/main/encoder.int8.onnx".into(),
                    is_gzipped: false,
                    approximate_size_mb: 623,
                },
                ModelBundleAsset {
                    filename: "decoder.int8.onnx".into(),
                    download_url: "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/main/decoder.int8.onnx".into(),
                    is_gzipped: false,
                    approximate_size_mb: 11,
                },
                ModelBundleAsset {
                    filename: "joiner.int8.onnx".into(),
                    download_url: "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/main/joiner.int8.onnx".into(),
                    is_gzipped: false,
                    approximate_size_mb: 6,
                },
                ModelBundleAsset {
                    filename: "tokens.txt".into(),
                    download_url: "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/main/tokens.txt".into(),
                    is_gzipped: false,
                    approximate_size_mb: 1,
                },
            ],
        },
        ModelDescriptor {
            id: "large-v3-turbo-q5_0".into(),
            display_name: "Whisper Large v3 Turbo (Q5_0)".into(),
            engine_kind: STTEngineKind::Whisper,
            approximate_size_mb: 574,
            is_recommended: false,
            summary: "Best accuracy for heavy noise & RU/EN code-switching".into(),
            bundle_assets: vec![ModelBundleAsset {
                filename: "ggml-large-v3-turbo-q5_0.bin".into(),
                download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin".into(),
                is_gzipped: false,
                approximate_size_mb: 574,
            }],
        },
        ModelDescriptor {
            id: "medium-q5_0".into(),
            display_name: "Whisper Medium (Q5_0)".into(),
            engine_kind: STTEngineKind::Whisper,
            approximate_size_mb: 539,
            is_recommended: false,
            summary: "Balanced multilingual accuracy".into(),
            bundle_assets: vec![ModelBundleAsset {
                filename: "ggml-medium-q5_0.bin".into(),
                download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium-q5_0.bin".into(),
                is_gzipped: false,
                approximate_size_mb: 539,
            }],
        },
        ModelDescriptor {
            id: "small-q5_1".into(),
            display_name: "Whisper Small (Q5_1, Fast)".into(),
            engine_kind: STTEngineKind::Whisper,
            approximate_size_mb: 190,
            is_recommended: false,
            summary: "Fast Whisper model for everyday notes".into(),
            bundle_assets: vec![ModelBundleAsset {
                filename: "ggml-small-q5_1.bin".into(),
                download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin".into(),
                is_gzipped: false,
                approximate_size_mb: 190,
            }],
        },
        ModelDescriptor {
            id: "base".into(),
            display_name: "Whisper Base (Lightweight)".into(),
            engine_kind: STTEngineKind::Whisper,
            approximate_size_mb: 142,
            is_recommended: false,
            summary: "Lightweight Whisper fallback".into(),
            bundle_assets: vec![ModelBundleAsset {
                filename: "ggml-base.bin".into(),
                download_url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin".into(),
                is_gzipped: false,
                approximate_size_mb: 142,
            }],
        },
    ]
}

pub fn default_llm_catalog() -> Vec<ModelDescriptor> {
    vec![
        ModelDescriptor {
            id: "qwen2.5-3b-instruct-q4_k_m".into(),
            display_name: "Qwen2.5 3B Instruct (Q4_K_M, Recommended)".into(),
            engine_kind: STTEngineKind::LocalLLM,
            approximate_size_mb: 2000,
            is_recommended: true,
            summary: "Built-in Local AI editor, Voice Commands & offline RU/EN translation".into(),
            bundle_assets: vec![ModelBundleAsset {
                filename: "qwen2.5-3b-instruct-q4_k_m.gguf".into(),
                download_url: "https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf".into(),
                is_gzipped: false,
                approximate_size_mb: 2000,
            }],
        },
        ModelDescriptor {
            id: "qwen2.5-1.5b-instruct-q4_k_m".into(),
            display_name: "Qwen2.5 1.5B Instruct (Q4_K_M, Fast)".into(),
            engine_kind: STTEngineKind::LocalLLM,
            approximate_size_mb: 1120,
            is_recommended: false,
            summary: "Fast built-in Local AI for 8 GB laptops".into(),
            bundle_assets: vec![ModelBundleAsset {
                filename: "qwen2.5-1.5b-instruct-q4_k_m.gguf".into(),
                download_url: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf".into(),
                is_gzipped: false,
                approximate_size_mb: 1120,
            }],
        },
    ]
}
