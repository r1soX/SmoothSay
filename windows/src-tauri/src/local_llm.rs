use serde::Deserialize;
use smoothsay_core::ai::AIConfig;
use std::fs::{self, File};
use std::io;
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

#[derive(Deserialize)]
struct GitHubRelease {
    assets: Vec<GitHubAsset>,
}

#[derive(Deserialize)]
struct GitHubAsset {
    name: String,
    browser_download_url: String,
}

/// Manages the built-in `llama-server.exe` runtime inside `%LOCALAPPDATA%\SmoothSay\Runtime\llama\`.
pub struct LocalLlamaRuntime {
    runtime_dir: PathBuf,
    child: Option<Child>,
    active_model: Option<PathBuf>,
    port: u16,
    api_key: String,
}

impl LocalLlamaRuntime {
    pub fn new(runtime_dir: PathBuf) -> Self {
        Self {
            runtime_dir,
            child: None,
            active_model: None,
            port: 0,
            api_key: uuid::Uuid::new_v4().to_string(),
        }
    }

    pub fn server_binary_path(&self) -> PathBuf {
        #[cfg(target_os = "windows")]
        {
            self.runtime_dir.join("llama-server.exe")
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.runtime_dir.join("llama-server")
        }
    }

    pub fn is_installed(&self) -> bool {
        self.server_binary_path().is_file()
    }

    pub fn stop(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
        self.active_model = None;
        self.port = 0;
    }

    pub fn install_windows_runtime(&self) -> Result<PathBuf, String> {
        if self.is_installed() {
            return Ok(self.server_binary_path());
        }
        fs::create_dir_all(&self.runtime_dir).map_err(|e| e.to_string())?;

        let client = reqwest::blocking::Client::builder()
            .user_agent("SmoothSay-Windows")
            .timeout(Duration::from_secs(180))
            .build()
            .map_err(|e| e.to_string())?;

        let release: GitHubRelease = client
            .get("https://api.github.com/repos/ggml-org/llama.cpp/releases/latest")
            .send()
            .map_err(|e| format!("Failed to query llama.cpp release: {e}"))?
            .json()
            .map_err(|e| format!("Invalid llama.cpp release JSON: {e}"))?;

        let asset = release
            .assets
            .iter()
            .find(|a| {
                let n = a.name.to_ascii_lowercase();
                n.contains("win") && n.contains("cpu") && n.contains("x64") && n.ends_with(".zip")
            })
            .or_else(|| {
                release.assets.iter().find(|a| {
                    let n = a.name.to_ascii_lowercase();
                    n.contains("win") && n.contains("vulkan") && n.contains("x64") && n.ends_with(".zip")
                })
            })
            .ok_or_else(|| "Could not find Windows x64 llama.cpp release zip.".to_string())?;

        let zip_path = self.runtime_dir.join("llama-win-x64.zip");
        let mut resp = client
            .get(&asset.browser_download_url)
            .send()
            .map_err(|e| format!("Failed to download llama.cpp: {e}"))?;
        if !resp.status().is_success() {
            return Err(format!("HTTP {} downloading llama.cpp", resp.status()));
        }
        let mut out = File::create(&zip_path).map_err(|e| e.to_string())?;
        io::copy(&mut resp, &mut out).map_err(|e| e.to_string())?;
        drop(out);

        extract_zip_flat(&zip_path, &self.runtime_dir)?;
        let _ = fs::remove_file(&zip_path);

        if !self.is_installed() {
            return Err("llama-server.exe was not found in downloaded archive.".into());
        }
        Ok(self.server_binary_path())
    }

    pub fn ensure_running(&mut self, model_path: &Path) -> Result<AIConfig, String> {
        if !model_path.is_file() {
            return Err("Download Qwen2.5 model in Models & AI first.".into());
        }
        if !self.is_installed() {
            self.install_windows_runtime()?;
        }

        if let Some(child) = self.child.as_mut() {
            if child.try_wait().ok().flatten().is_none()
                && self.active_model.as_deref() == Some(model_path)
            {
                return Ok(AIConfig {
                    base_url: format!("http://127.0.0.1:{}", self.port),
                    model: "local-qwen".into(),
                    api_key: Some(self.api_key.clone()),
                });
            }
        }

        self.stop();
        let listener = TcpListener::bind("127.0.0.1:0").map_err(|e| e.to_string())?;
        let port = listener.local_addr().map_err(|e| e.to_string())?.port();
        drop(listener);

        let mut cmd = Command::new(self.server_binary_path());
        cmd.args([
            "--model",
            &model_path.to_string_lossy(),
            "--host",
            "127.0.0.1",
            "--port",
            &port.to_string(),
            "--api-key",
            &self.api_key,
            "--ctx-size",
            "4096",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());

        #[cfg(target_os = "windows")]
        cmd.creation_flags(CREATE_NO_WINDOW);

        let child = cmd
            .spawn()
            .map_err(|e| format!("Failed to start llama-server: {e}"))?;
        self.child = Some(child);
        self.active_model = Some(model_path.to_path_buf());
        self.port = port;

        // Wait up to 25s for /health to report ready
        let health_url = format!("http://127.0.0.1:{port}/health");
        let client = reqwest::blocking::Client::builder()
            .timeout(Duration::from_secs(2))
            .build()
            .map_err(|e| e.to_string())?;
        let deadline = Instant::now() + Duration::from_secs(25);
        while Instant::now() < deadline {
            if let Ok(r) = client.get(&health_url).send() {
                if r.status().is_success() {
                    return Ok(AIConfig {
                        base_url: format!("http://127.0.0.1:{port}"),
                        model: "local-qwen".into(),
                        api_key: Some(self.api_key.clone()),
                    });
                }
            }
            std::thread::sleep(Duration::from_millis(250));
        }

        self.stop();
        Err("Local llama-server timed out while loading Qwen2.5 model.".into())
    }
}

impl Drop for LocalLlamaRuntime {
    fn drop(&mut self) {
        self.stop();
    }
}

pub fn extract_zip_flat(zip_path: &Path, dest_dir: &Path) -> Result<(), String> {
    let file = File::open(zip_path).map_err(|e| e.to_string())?;
    let mut archive = zip::ZipArchive::new(file).map_err(|e| format!("Invalid zip: {e}"))?;
    for i in 0..archive.len() {
        let mut entry = archive.by_index(i).map_err(|e| e.to_string())?;
        if entry.is_dir() {
            continue;
        }
        let Some(name) = Path::new(entry.name()).file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        if name.ends_with(".exe") || name.ends_with(".dll") {
            let out_path = dest_dir.join(name);
            let mut out = File::create(&out_path).map_err(|e| e.to_string())?;
            io::copy(&mut entry, &mut out).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}
