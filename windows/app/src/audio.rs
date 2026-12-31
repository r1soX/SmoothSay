use crate::logger;
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use smoothsay_core::audio_decode::resample_linear;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

pub fn list_input_devices() -> Vec<String> {
    // Run WASAPI enumeration on a clean worker thread so COM MTA never collides with WebView2's STA main thread.
    std::thread::spawn(|| {
        std::panic::catch_unwind(|| {
            let host = cpal::default_host();
            let Ok(devices) = host.input_devices() else {
                return vec![];
            };
            devices.filter_map(|d| d.name().ok()).collect()
        })
        .unwrap_or_default()
    })
    .join()
    .unwrap_or_default()
}

pub struct ActiveRecording {
    _stream: cpal::Stream,
    samples: Arc<Mutex<Vec<f32>>>,
    sample_rate: u32,
    stop_flag: Arc<AtomicBool>,
}

unsafe impl Send for ActiveRecording {}

fn update_rms_atomic(mono_chunk: &[f32], latest_level: &AtomicU32) {
    if mono_chunk.is_empty() {
        return;
    }
    let sum_sq: f32 = mono_chunk.iter().map(|&s| s * s).sum();
    let rms = (sum_sq / mono_chunk.len() as f32).sqrt();
    // Normalize typical speech RMS (0.005 .. 0.12) into 0.0 .. 1.0 with smooth curve
    let normalized = ((rms - 0.004).max(0.0) / 0.11).clamp(0.0, 1.0).powf(0.65);
    latest_level.store(normalized.to_bits(), Ordering::Relaxed);
}

impl ActiveRecording {
    pub fn start(
        preferred_device: Option<&str>,
        on_level: Arc<dyn Fn(f32) + Send + Sync>,
    ) -> Result<Self, String> {
        let host = cpal::default_host();
        let device = preferred_device
            .and_then(|name| {
                host.input_devices()
                    .ok()?
                    .find(|d| d.name().ok().as_deref() == Some(name))
            })
            .or_else(|| host.default_input_device())
            .ok_or_else(|| "No microphone device found.".to_string())?;

        let device_name = device.name().unwrap_or_else(|_| "Default".into());
        let config = device
            .default_input_config()
            .map_err(|e| format!("Could not read microphone config: {e}"))?;
        let sample_rate = config.sample_rate().0;
        let channels = config.channels() as usize;
        logger::info(&format!(
            "Opening microphone '{device_name}' ({sample_rate} Hz, {channels} ch, {:?})",
            config.sample_format()
        ));

        let samples = Arc::new(Mutex::new(Vec::<f32>::with_capacity(sample_rate as usize * 15)));
        let buf = Arc::clone(&samples);
        let latest_level = Arc::new(AtomicU32::new(0.0f32.to_bits()));
        let stop_flag = Arc::new(AtomicBool::new(false));

        // Dedicated 18 FPS HUD level emitter thread so the real-time WASAPI audio callback NEVER does IPC!
        {
            let level_reader = Arc::clone(&latest_level);
            let stop_reader = Arc::clone(&stop_flag);
            let cb = Arc::clone(&on_level);
            std::thread::spawn(move || {
                while !stop_reader.load(Ordering::Relaxed) {
                    let lv = f32::from_bits(level_reader.load(Ordering::Relaxed));
                    cb(lv);
                    std::thread::sleep(Duration::from_millis(55));
                }
            });
        }

        let err_fn = |err| logger::error(&format!("Audio input stream error: {err}"));
        let stream = match config.sample_format() {
            cpal::SampleFormat::F32 => {
                let lv = Arc::clone(&latest_level);
                device.build_input_stream(
                    &config.into(),
                    move |data: &[f32], _| {
                        let mut chunk = Vec::with_capacity(data.len() / channels.max(1));
                        for frame in data.chunks(channels.max(1)) {
                            let avg: f32 = frame.iter().copied().sum::<f32>() / frame.len() as f32;
                            chunk.push(avg);
                        }
                        update_rms_atomic(&chunk, &lv);
                        if let Ok(mut out) = buf.lock() {
                            out.extend_from_slice(&chunk);
                        }
                    },
                    err_fn,
                    None,
                )
            }
            cpal::SampleFormat::I16 => {
                let lv = Arc::clone(&latest_level);
                device.build_input_stream(
                    &config.into(),
                    move |data: &[i16], _| {
                        let mut chunk = Vec::with_capacity(data.len() / channels.max(1));
                        for frame in data.chunks(channels.max(1)) {
                            let avg: f32 =
                                frame.iter().map(|&s| s as f32 / 32768.0).sum::<f32>() / frame.len() as f32;
                            chunk.push(avg);
                        }
                        update_rms_atomic(&chunk, &lv);
                        if let Ok(mut out) = buf.lock() {
                            out.extend_from_slice(&chunk);
                        }
                    },
                    err_fn,
                    None,
                )
            }
            cpal::SampleFormat::U16 => {
                let lv = Arc::clone(&latest_level);
                device.build_input_stream(
                    &config.into(),
                    move |data: &[u16], _| {
                        let mut chunk = Vec::with_capacity(data.len() / channels.max(1));
                        for frame in data.chunks(channels.max(1)) {
                            let avg: f32 = frame
                                .iter()
                                .map(|&s| (s as f32 / 32768.0) - 1.0)
                                .sum::<f32>()
                                / frame.len() as f32;
                            chunk.push(avg);
                        }
                        update_rms_atomic(&chunk, &lv);
                        if let Ok(mut out) = buf.lock() {
                            out.extend_from_slice(&chunk);
                        }
                    },
                    err_fn,
                    None,
                )
            }
            other => return Err(format!("Unsupported microphone sample format: {other:?}")),
        }
        .map_err(|e| format!("Failed to open microphone stream: {e}"))?;

        stream
            .play()
            .map_err(|e| format!("Failed to start microphone capture: {e}"))?;

        Ok(Self {
            _stream: stream,
            samples,
            sample_rate,
            stop_flag,
        })
    }

    pub fn stop(self) -> Vec<f32> {
        self.stop_flag.store(true, Ordering::Relaxed);
        let rate = self.sample_rate;
        let raw = self.samples.lock().map(|g| g.clone()).unwrap_or_default();
        drop(self._stream);
        let resampled = resample_linear(&raw, rate, 16_000);
        logger::info(&format!(
            "Stopped recording: {} raw samples @ {} Hz -> {} samples @ 16 kHz ({:.2}s)",
            raw.len(),
            rate,
            resampled.len(),
            resampled.len() as f32 / 16_000.0
        ));
        resampled
    }
}
