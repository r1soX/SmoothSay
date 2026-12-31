use crate::models::ModelDescriptor;
use flate2::read::GzDecoder;
use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};

pub fn model_local_path(models_dir: &Path, model: &ModelDescriptor) -> PathBuf {
    if model.bundle_assets.len() > 1 {
        models_dir.join(&model.id)
    } else if let Some(asset) = model.bundle_assets.first() {
        models_dir.join(&asset.filename)
    } else {
        models_dir.join(&model.id)
    }
}

pub fn is_model_downloaded(models_dir: &Path, model: &ModelDescriptor) -> bool {
    if model.bundle_assets.is_empty() {
        return false;
    }
    if model.bundle_assets.len() > 1 {
        let dir = models_dir.join(&model.id);
        if !dir.is_dir() {
            return false;
        }
        return model.bundle_assets.iter().all(|asset| {
            let p = dir.join(&asset.filename);
            p.is_file() && fs::metadata(&p).map(|m| m.len() > 0).unwrap_or(false)
        });
    }
    let file = models_dir.join(&model.bundle_assets[0].filename);
    file.is_file() && fs::metadata(&file).map(|m| m.len() > 0).unwrap_or(false)
}

pub fn delete_model(models_dir: &Path, model: &ModelDescriptor) -> Result<(), String> {
    let target = model_local_path(models_dir, model);
    if !target.exists() {
        return Ok(());
    }
    if target.is_dir() {
        fs::remove_dir_all(&target).map_err(|e| format!("Failed to delete model folder: {e}"))
    } else {
        fs::remove_file(&target).map_err(|e| format!("Failed to delete model file: {e}"))
    }
}

pub fn download_model<F>(
    models_dir: &Path,
    model: &ModelDescriptor,
    mut on_progress: F,
) -> Result<PathBuf, String>
where
    F: FnMut(f64),
{
    if model.bundle_assets.is_empty() {
        return Err("Model has no downloadable assets configured.".into());
    }
    fs::create_dir_all(models_dir).map_err(|e| format!("Could not create models dir: {e}"))?;

    let client = reqwest::blocking::Client::builder()
        .user_agent("SmoothSay-Windows")
        .build()
        .map_err(|e| format!("HTTP client error: {e}"))?;

    let is_multi = model.bundle_assets.len() > 1;
    let staging_dir = models_dir.join(format!(".{}.partial-{}", model.id, uuid::Uuid::new_v4()));
    fs::create_dir_all(&staging_dir).map_err(|e| format!("Could not create staging dir: {e}"))?;

    let total_weight: f64 = model
        .bundle_assets
        .iter()
        .map(|a| a.approximate_size_mb.max(1) as f64)
        .sum();
    let mut completed_weight = 0.0;

    let result: Result<PathBuf, String> = (|| {
        for asset in &model.bundle_assets {
            let weight = asset.approximate_size_mb.max(1) as f64;
            let base = completed_weight / total_weight;
            let span = weight / total_weight;

            let mut resp = client
                .get(&asset.download_url)
                .send()
                .map_err(|e| format!("Download failed for {}: {e}", asset.filename))?;
            if !resp.status().is_success() {
                return Err(format!("HTTP {} downloading {}", resp.status(), asset.filename));
            }
            let content_len = resp.content_length().unwrap_or(0);
            let raw_tmp = staging_dir.join(format!("{}.download", asset.filename));
            let mut raw_file = File::create(&raw_tmp).map_err(|e| e.to_string())?;

            let mut downloaded: u64 = 0;
            let mut buf = [0u8; 65_536];
            loop {
                let n = resp.read(&mut buf).map_err(|e| format!("Read error: {e}"))?;
                if n == 0 {
                    break;
                }
                raw_file.write_all(&buf[..n]).map_err(|e| e.to_string())?;
                downloaded += n as u64;
                if content_len > 0 {
                    let frac = (downloaded as f64 / content_len as f64).clamp(0.0, 1.0);
                    on_progress((base + frac * span).min(0.99));
                }
            }
            drop(raw_file);

            let final_asset = staging_dir.join(&asset.filename);
            if asset.is_gzipped {
                let src = File::open(&raw_tmp).map_err(|e| e.to_string())?;
                let mut decoder = GzDecoder::new(src);
                let mut dst = File::create(&final_asset).map_err(|e| e.to_string())?;
                io::copy(&mut decoder, &mut dst).map_err(|e| format!("Gzip error: {e}"))?;
                let _ = fs::remove_file(&raw_tmp);
            } else {
                fs::rename(&raw_tmp, &final_asset).map_err(|e| e.to_string())?;
            }
            completed_weight += weight;
            on_progress((completed_weight / total_weight).min(0.99));
        }

        let dest = model_local_path(models_dir, model);
        if dest.exists() {
            if dest.is_dir() {
                let _ = fs::remove_dir_all(&dest);
            } else {
                let _ = fs::remove_file(&dest);
            }
        }
        if is_multi {
            fs::rename(&staging_dir, &dest).map_err(|e| format!("Install bundle failed: {e}"))?;
        } else {
            let staged_file = staging_dir.join(&model.bundle_assets[0].filename);
            fs::rename(&staged_file, &dest).map_err(|e| format!("Install file failed: {e}"))?;
        }
        on_progress(1.0);
        Ok(dest)
    })();

    if staging_dir.exists() {
        let _ = fs::remove_dir_all(&staging_dir);
    }
    result
}
