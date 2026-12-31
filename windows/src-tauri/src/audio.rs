use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use smoothsay_core::audio_decode::resample_linear;
use std::sync::{Arc, Mutex};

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

// cpal::Stream is held on the managing mutex and dropped on stop.
unsafe impl Send for ActiveRecording {}

impl ActiveRecording {
    pub fn start(preferred_device: Option<&str>) -> Result<Self, String> {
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

        let err_fn = |err| eprintln!("SmoothSay audio input error: {err}");
        let stream = match config.sample_format() {
            cpal::SampleFormat::F32 => device.build_input_stream(
                &config.into(),
                move |data: &[f32], _| {
                    if let Ok(mut out) = buf.lock() {
                        for frame in data.chunks(channels.max(1)) {
                            let avg: f32 = frame.iter().copied().sum::<f32>() / frame.len() as f32;
                            out.push(avg);
                        }
                    }
                },
                err_fn,
                None,
            ),
            cpal::SampleFormat::I16 => device.build_input_stream(
                &config.into(),
                move |data: &[i16], _| {
                    if let Ok(mut out) = buf.lock() {
                        for frame in data.chunks(channels.max(1)) {
                            let avg: f32 = frame.iter().map(|&s| s as f32 / 32768.0).sum::<f32>() / frame.len() as f32;
                            out.push(avg);
                        }
                    }
                },
                err_fn,
                None,
            ),
            cpal::SampleFormat::U16 => device.build_input_stream(
                &config.into(),
                move |data: &[u16], _| {
                    if let Ok(mut out) = buf.lock() {
                        for frame in data.chunks(channels.max(1)) {
                            let avg: f32 = frame
                                .iter()
                                .map(|&s| (s as f32 / 32768.0) - 1.0)
                                .sum::<f32>()
                                / frame.len() as f32;
                            out.push(avg);
                        }
                    }
                },
                err_fn,
                None,
            ),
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
