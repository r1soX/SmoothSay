use std::f32::consts::PI;

/// Plays a soft synthesized chime on recording start (ascending) or stop (descending).
pub fn play_start_sound() {
    let wav = build_two_tone_wav(587.33, 880.0, 0.075, 0.22);
    play_wav_bytes(wav);
}

pub fn play_stop_sound() {
    let wav = build_two_tone_wav(783.99, 523.25, 0.075, 0.22);
    play_wav_bytes(wav);
}

fn build_two_tone_wav(freq1: f32, freq2: f32, tone_sec: f32, gain: f32) -> Vec<u8> {
    let sample_rate = 22_050u32;
    let tone_samples = (sample_rate as f32 * tone_sec) as usize;
    let total_samples = tone_samples * 2;
    let mut pcm = Vec::<i16>::with_capacity(total_samples);

    for (idx, freq) in [freq1, freq2].iter().enumerate() {
        let _ = idx;
        for i in 0..tone_samples {
            let t = i as f32 / sample_rate as f32;
            let progress = i as f32 / tone_samples as f32;
            // Smooth Hann-like fade in/out envelope to prevent clicks
            let env = (PI * progress).sin().powf(0.8);
            let sample = (2.0 * PI * freq * t).sin() * env * gain;
            pcm.push((sample.clamp(-1.0, 1.0) * 32767.0) as i16);
        }
    }

    let data_bytes = (pcm.len() * 2) as u32;
    let mut wav = Vec::with_capacity(44 + data_bytes as usize);
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&(36 + data_bytes).to_le_bytes());
    wav.extend_from_slice(b"WAVE");
    wav.extend_from_slice(b"fmt ");
    wav.extend_from_slice(&16u32.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes()); // PCM
    wav.extend_from_slice(&1u16.to_le_bytes()); // mono
    wav.extend_from_slice(&sample_rate.to_le_bytes());
    wav.extend_from_slice(&(sample_rate * 2).to_le_bytes());
    wav.extend_from_slice(&2u16.to_le_bytes());
    wav.extend_from_slice(&16u16.to_le_bytes());
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data_bytes.to_le_bytes());
    for s in pcm {
        wav.extend_from_slice(&s.to_le_bytes());
    }
    wav
}

#[cfg(target_os = "windows")]
fn play_wav_bytes(wav: Vec<u8>) {
    use windows::core::PCWSTR;
    use windows::Win32::Media::Audio::{PlaySoundW, SND_MEMORY, SND_SYNC};

    std::thread::spawn(move || unsafe {
        let _ = PlaySoundW(PCWSTR(wav.as_ptr() as *const u16), None, SND_MEMORY | SND_SYNC);
    });
}

#[cfg(not(target_os = "windows"))]
fn play_wav_bytes(_wav: Vec<u8>) {}
