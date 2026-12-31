use crate::local_llm::extract_zip_flat;
use serde::Deserialize;
use smoothsay_core::domain::TranscriptSegment;
use smoothsay_core::stt::TranscriptResult;
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

const PINNED_WHISPER_WIN_X64_URL: &str =
    "https://github.com/ggml-org/whisper.cpp/releases/download/v1.9.2/whisper-bin-x64.zip";

#[derive(Deserialize)]
struct GitHubRelease {
    assets: Vec<GitHubAsset>,
}

#[derive(Deserialize)]
struct GitHubAsset {
    name: String,
    browser_download_url: String,
}

#[derive(Deserialize)]
struct WhisperJson {
    #[serde(default)]
    transcription: Vec<WhisperJsonSegment>,
}

#[derive(Deserialize)]
struct WhisperJsonSegment {
    offsets: WhisperOffsets,
    text: String,
}

#[derive(Deserialize)]
struct WhisperOffsets {
    from: i64,
    to: i64,
}

/// Manages `whisper-cli.exe` inside `%LOCALAPPDATA%\SmoothSay\Runtime\whisper\` and runs GGML Whisper models.
pub struct WhisperRuntime {
    runtime_dir: PathBuf,
}

impl WhisperRuntime {
    pub fn new(runtime_dir: PathBuf) -> Self {
        Self { runtime_dir }
    }

    pub fn cli_binary_path(&self) -> PathBuf {
        #[cfg(target_os = "windows")]
        {
            self.runtime_dir.join("whisper-cli.exe")
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.runtime_dir.join("whisper-cli")
        }
    }

    pub fn is_installed(&self) -> bool {
        self.cli_binary_path().is_file()
    }

    pub fn ensure_installed(&self) -> Result<PathBuf, String> {
        if self.is_installed() {
            return Ok(self.cli_binary_path());
        }
        fs::create_dir_all(&self.runtime_dir).map_err(|e| e.to_string())?;

        let client = reqwest::blocking::Client::builder()
            .user_agent("SmoothSay-Windows")
            .timeout(Duration::from_secs(180))
            .build()
            .map_err(|e| e.to_string())?;

        let download_url = client
            .get("https://api.github.com/repos/ggml-org/whisper.cpp/releases?per_page=10")
            .send()
            .ok()
            .and_then(|r| r.json::<Vec<GitHubRelease>>().ok())
            .and_then(|releases| {
                releases.into_iter().find_map(|rel| {
                    rel.assets.into_iter().find_map(|a| {
                        let n = a.name.to_ascii_lowercase();
                        if n == "whisper-bin-x64.zip" {
                            Some(a.browser_download_url)
                        } else {
                            None
                        }
                    })
                })
            })
            .unwrap_or_else(|| PINNED_WHISPER_WIN_X64_URL.to_string());

        let zip_path = self.runtime_dir.join("whisper-bin-x64.zip");
        let mut resp = client
            .get(&download_url)
            .send()
            .map_err(|e| format!("Failed to download whisper.cpp runtime: {e}"))?;
        if !resp.status().is_success() {
            return Err(format!("HTTP {} downloading whisper.cpp", resp.status()));
        }
        let mut out = File::create(&zip_path).map_err(|e| e.to_string())?;
        io::copy(&mut resp, &mut out).map_err(|e| e.to_string())?;
        drop(out);

        extract_zip_flat(&zip_path, &self.runtime_dir)?;
        let _ = fs::remove_file(&zip_path);

        if !self.is_installed() {
            return Err("whisper-cli.exe was not found in downloaded archive.".into());
        }
        Ok(self.cli_binary_path())
    }

    pub fn transcribe(
        &self,
        model_path: &Path,
        samples_16k: &[f32],
        language_hint: Option<&str>,
        initial_prompt: Option<&str>,
    ) -> Result<TranscriptResult, String> {
        let duration_seconds = samples_16k.len() as f64 / 16_000.0;
        if samples_16k.is_empty() {
            return Ok(TranscriptResult {
                text: String::new(),
                language: language_hint.map(|s| s.to_string()),
                duration_seconds: 0.0,
                engine_name: "whisper.cpp".into(),
                segments: vec![],
            });
        }

        let cli = self.ensure_installed()?;
        let stem = std::env::temp_dir().join(format!("smoothsay-whisper-{}", uuid::Uuid::new_v4()));
        let wav_path = stem.with_extension("wav");
        let json_path = stem.with_extension("json");
        write_pcm16_wav(&wav_path, samples_16k, 16_000)?;

        let lang = language_hint
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("auto");

        let mut cmd = Command::new(cli);
        cmd.args([
            "-m",
            &model_path.to_string_lossy(),
            "-f",
            &wav_path.to_string_lossy(),
            "-l",
            lang,
            "--output-json",
            "-of",
            &stem.to_string_lossy(),
            "--no-prints",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped());

        if let Some(prompt) = initial_prompt.map(str::trim).filter(|s| !s.is_empty()) {
            cmd.args(["--prompt", prompt]);
        }

        #[cfg(target_os = "windows")]
        cmd.creation_flags(CREATE_NO_WINDOW);

        let output = cmd.output().map_err(|e| format!("Failed to run whisper-cli: {e}"))?;
        let _ = fs::remove_file(&wav_path);

        if !output.status.success() {
            let _ = fs::remove_file(&json_path);
            let stderr = String::from_utf8_lossy(&output.stderr);
            return Err(format!("whisper-cli failed: {}", stderr.trim()));
        }

        let json_str = fs::read_to_string(&json_path)
            .map_err(|e| format!("Failed to read whisper JSON output: {e}"))?;
        let _ = fs::remove_file(&json_path);

        let parsed: WhisperJson = serde_json::from_str(&json_str)
            .map_err(|e| format!("Invalid whisper JSON output: {e}"))?;

        let segments: Vec<TranscriptSegment> = parsed
            .transcription
            .into_iter()
            .filter_map(|seg| {
                let text = seg.text.trim();
                if text.is_empty() {
                    None
                } else {
                    Some(TranscriptSegment::new(
                        seg.offsets.from as f64 / 1000.0,
                        seg.offsets.to as f64 / 1000.0,
                        text,
                    ))
                }
            })
            .collect();

        let text = segments
            .iter()
            .map(|s| s.text.as_str())
            .collect::<Vec<_>>()
            .join(" ");

        Ok(TranscriptResult {
            text,
            language: if lang == "auto" { None } else { Some(lang.to_string()) },
            duration_seconds,
            engine_name: "whisper.cpp".into(),
            segments,
        })
    }
}

fn write_pcm16_wav(path: &Path, samples: &[f32], sample_rate: u32) -> Result<(), String> {
    let data_bytes = (samples.len() * 2) as u32;
    let mut f = File::create(path).map_err(|e| e.to_string())?;
    f.write_all(b"RIFF").map_err(|e| e.to_string())?;
    f.write_all(&(36 + data_bytes).to_le_bytes()).map_err(|e| e.to_string())?;
    f.write_all(b"WAVEfmt ").map_err(|e| e.to_string())?;
    f.write_all(&16u32.to_le_bytes()).map_err(|e| e.to_string())?;
    f.write_all(&1u16.to_le_bytes()).map_err(|e| e.to_string())?;
    f.write_all(&1u16.to_le_bytes()).map_err(|e| e.to_string())?;
    f.write_all(&sample_rate.to_le_bytes()).map_err(|e| e.to_string())?;
    f.write_all(&(sample_rate * 2).to_le_bytes()).map_err(|e| e.to_string())?;
    f.write_all(&2u16.to_le_bytes()).map_err(|e| e.to_string())?;
    f.write_all(&16u16.to_le_bytes()).map_err(|e| e.to_string())?;
    f.write_all(b"data").map_err(|e| e.to_string())?;
    f.write_all(&data_bytes.to_le_bytes()).map_err(|e| e.to_string())?;
    for &s in samples {
        let v = (s.clamp(-1.0, 1.0) * 32767.0) as i16;
        f.write_all(&v.to_le_bytes()).map_err(|e| e.to_string())?;
    }
    Ok(())
}
