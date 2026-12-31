use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use smoothsay_core::audio_decode::resample_linear;
use std::sync::{Arc, Mutex};
use std::time::Instant;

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
}

unsafe impl Send for ActiveRecording {}

fn emit_rms_if_due(
    mono_chunk: &[f32],
    last_emit: &Mutex<Instant>,
    on_level: &Arc<dyn Fn(f32) + Send + Sync>,
) {
    if mono_chunk.is_empty() {
        return;
    }
    let should_emit = last_emit
        .lock()
        .map(|mut ts| {
            if ts.elapsed().as_millis() >= 38 {
                *ts = Instant::now();
                true
            } else {
                false
            }
        })
        .unwrap_or(false);
    if !should_emit {
        return;
    }
    let sum_sq: f32 = mono_chunk.iter().map(|&s| s * s).sum();
    let rms = (sum_sq / mono_chunk.len() as f32).sqrt();
    // Normalize typical speech RMS (0.006 .. 0.14) into 0.0 .. 1.0 with smooth curve
    let normalized = ((rms - 0.004).max(0.0) / 0.11).clamp(0.0, 1.0).powf(0.65);
    on_level(normalized);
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

        let config = device
            .default_input_config()
            .map_err(|e| format!("Could not read microphone config: {e}"))?;
        let sample_rate = config.sample_rate().0;
        let channels = config.channels() as usize;
        let samples = Arc::new(Mutex::new(Vec::<f32>::with_capacity(sample_rate as usize * 15)));
        let buf = Arc::clone(&samples);
        let last_emit = Arc::new(Mutex::new(Instant::now()));

        let err_fn = |err| eprintln!("SmoothSay audio input error: {err}");
        let stream = match config.sample_format() {
            cpal::SampleFormat::F32 => {
                let le = Arc::clone(&last_emit);
                let cb = Arc::clone(&on_level);
                device.build_input_stream(
                    &config.into(),
                    move |data: &[f32], _| {
                        let mut chunk = Vec::with_capacity(data.len() / channels.max(1));
                        for frame in data.chunks(channels.max(1)) {
                            let avg: f32 = frame.iter().copied().sum::<f32>() / frame.len() as f32;
                            chunk.push(avg);
                        }
                        emit_rms_if_due(&chunk, &le, &cb);
                        if let Ok(mut out) = buf.lock() {
                            out.extend_from_slice(&chunk);
                        }
                    },
                    err_fn,
                    None,
                )
            }
            cpal::SampleFormat::I16 => {
                let le = Arc::clone(&last_emit);
                let cb = Arc::clone(&on_level);
                device.build_input_stream(
                    &config.into(),
                    move |data: &[i16], _| {
                        let mut chunk = Vec::with_capacity(data.len() / channels.max(1));
                        for frame in data.chunks(channels.max(1)) {
                            let avg: f32 =
                                frame.iter().map(|&s| s as f32 / 32768.0).sum::<f32>() / frame.len() as f32;
                            chunk.push(avg);
                        }
                        emit_rms_if_due(&chunk, &le, &cb);
                        if let Ok(mut out) = buf.lock() {
                            out.extend_from_slice(&chunk);
                        }
                    },
                    err_fn,
                    None,
                )
            }
            cpal::SampleFormat::U16 => {
                let le = Arc::clone(&last_emit);
                let cb = Arc::clone(&on_level);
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
                        emit_rms_if_due(&chunk, &le, &cb);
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
        })
    }

    pub fn stop(self) -> Vec<f32> {
        let rate = self.sample_rate;
        let raw = self.samples.lock().map(|g| g.clone()).unwrap_or_default();
        drop(self._stream);
        resample_linear(&raw, rate, 16_000)
    }
}
