use crate::domain::TranscriptSegment;
use std::collections::HashSet;

#[derive(Debug, Clone, PartialEq)]
pub struct MergedMeetingTranscript {
    pub text: String,
    pub segments: Vec<TranscriptSegment>,
}

/// Chronologically merges mic (`[You]`) and WASAPI loopback (`[Other]`) segments,
/// filtering acoustic speaker-to-mic bleed duplicates (parity with `MeetingTranscriptMerger.swift`).
pub fn merge_dual_track(
    mic_segments: &[TranscriptSegment],
    system_segments: &[TranscriptSegment],
    mic_label: &str,
    system_label: &str,
) -> MergedMeetingTranscript {
    let filtered_mic: Vec<&TranscriptSegment> = mic_segments
        .iter()
        .filter(|mic| !is_acoustic_bleed(mic, system_segments))
        .collect();

    let mut tagged: Vec<(f64, f64, &str, &str)> = Vec::new();
    for seg in filtered_mic {
        let trimmed = seg.text.trim();
        if !trimmed.is_empty() {
            tagged.push((seg.start_seconds, seg.end_seconds, mic_label, trimmed));
        }
    }
    for seg in system_segments {
        let trimmed = seg.text.trim();
        if !trimmed.is_empty() {
            tagged.push((seg.start_seconds, seg.end_seconds, system_label, trimmed));
        }
    }

    tagged.sort_by(|a, b| a.0.total_cmp(&b.0));

    let mut merged: Vec<TranscriptSegment> = Vec::new();
    let mut last_speaker: Option<&str> = None;

    for (start, end, speaker, text) in tagged {
        if last_speaker == Some(speaker) {
            if let Some(prev) = merged.last_mut() {
                if start - prev.end_seconds <= 1.5 {
                    prev.end_seconds = prev.end_seconds.max(end);
                    prev.text.push(' ');
                    prev.text.push_str(text);
                    continue;
                }
            }
        }
        merged.push(TranscriptSegment::new(start, end, format!("[{speaker}] {text}")));
        last_speaker = Some(speaker);
    }

    let full_text = merged
        .iter()
        .map(|s| s.text.as_str())
        .collect::<Vec<_>>()
        .join("\n");

    MergedMeetingTranscript {
        text: full_text,
        segments: merged,
    }
}

fn normalized_words(text: &str) -> HashSet<String> {
    text.split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(|w| w.to_lowercase())
        .collect()
}

fn is_acoustic_bleed(mic: &TranscriptSegment, system_segments: &[TranscriptSegment]) -> bool {
    let mic_words = normalized_words(&mic.text);
    if mic_words.len() < 2 {
        return false;
    }
    for sys in system_segments {
        if (mic.start_seconds - sys.start_seconds).abs() > 2.5 {
            continue;
        }
        let sys_words = normalized_words(&sys.text);
        if sys_words.is_empty() {
            continue;
        }
        let overlap = mic_words.intersection(&sys_words).count();
        if (overlap as f64 / mic_words.len() as f64) >= 0.65 {
            return true;
        }
    }
    false
}
