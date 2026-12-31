import { useState } from "react";
import { Copy, FileAudio, Sparkles, Upload } from "lucide-react";
import {
  copyToClipboard,
  exportTranscriptText,
  pickAudioFile,
  runAITemplate,
  transcribeAudioFile,
  TranscriptResult,
} from "../lib/tauri";

interface Props {
  hasModel: boolean;
  t: (ru: string, en: string) => string;
}

function fmtTime(sec: number): string {
  const s = Math.max(0, Math.floor(sec));
  const m = Math.floor(s / 60);
  const rem = s % 60;
  return `${String(m).padStart(2, "0")}:${String(rem).padStart(2, "0")}`;
}

export function FilesView({ hasModel, t }: Props) {
  const [busy, setBusy] = useState(false);
  const [aiBusy, setAiBusy] = useState(false);
  const [fileName, setFileName] = useState<string | null>(null);
  const [result, setResult] = useState<TranscriptResult | null>(null);
  const [aiOutput, setAiOutput] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [copiedNotice, setCopiedNotice] = useState<string | null>(null);

  async function handlePickAndTranscribe() {
    setError(null);
    const path = await pickAudioFile();
    if (!path) return;
    setFileName(path.split(/[\\/]/).pop() ?? path);
    setBusy(true);
    setAiOutput(null);
    try {
      const res = await transcribeAudioFile(path);
      setResult(res);
    } catch (err) {
      setError(String(err));
    } finally {
      setBusy(false);
    }
  }

  async function handleExport(format: "txt" | "md" | "srt" | "vtt") {
    if (!result) return;
    const text = await exportTranscriptText(format, result.text, result.segments);
    await copyToClipboard(text);
    setCopiedNotice(t(`Скопировано в буфер (${format.toUpperCase()})`, `Copied to clipboard (${format.toUpperCase()})`));
    setTimeout(() => setCopiedNotice(null), 2500);
  }

  async function handleTemplate(template: "summary" | "actionItems" | "followUpEmail") {
    if (!result) return;
    setError(null);
    setAiBusy(true);
    try {
      const out = await runAITemplate(result.text, template);
      setAiOutput(out);
    } catch (err) {
      setError(String(err));
    } finally {
      setAiBusy(false);
    }
  }

  return (
    <div className="detail-scroll">
      <div className="hstack">
        <div>
          <h1 className="page-title">{t("Файлы и встречи", "Files & Meetings")}</h1>
          <div className="muted">
            {t(
              "Офлайн-расшифровка .wav, .mp3, .m4a, .mp4, .ogg, .flac через TinyASR с таймкодами.",
              "Offline transcription of .wav, .mp3, .m4a, .mp4, .ogg, .flac via TinyASR with timestamps."
            )}
          </div>
        </div>
        <div className="spacer" />
        <button className="btn primary" disabled={!hasModel || busy} onClick={handlePickAndTranscribe}>
          <Upload size={14} />
          {busy ? t("Расшифровка…", "Transcribing…") : t("Выбрать аудио/видео", "Pick Audio / Video")}
        </button>
      </div>

      {error && <div className="banner error">{error}</div>}
      {copiedNotice && <div className="banner ready">{copiedNotice}</div>}

      {!result ? (
        <div className="surface-card vstack" style={{ alignItems: "center", padding: "36px 20px", textAlign: "center" }}>
          <FileAudio size={34} color="var(--brand-emerald)" />
          <strong>{t("Выберите аудио или видео файл", "Select an audio or video file")}</strong>
          <span className="muted">
            {hasModel
              ? t("Поддерживаются WAV, MP3, M4A, MP4, OGG и FLAC.", "Supports WAV, MP3, M4A, MP4, OGG, and FLAC.")
              : t("Сначала скачайте TinyASR в разделе «Модели и ИИ».", "Download TinyASR in Models & AI first.")}
          </span>
        </div>
      ) : (
        <div className="surface-card vstack">
          <div className="hstack">
            <strong>{fileName}</strong>
            <span className="pill purple">{result.engine_name}</span>
            {result.language && <span className="pill neutral">{result.language.toUpperCase()}</span>}
            <div className="spacer" />
            <button className="btn" onClick={() => handleExport("txt")}>
              <Copy size={13} /> TXT
            </button>
            <button className="btn" onClick={() => handleExport("md")}>MD</button>
            <button className="btn" onClick={() => handleExport("srt")}>SRT</button>
            <button className="btn" onClick={() => handleExport("vtt")}>VTT</button>
          </div>

          <div className="divider" />

          <div className="vstack selectable" style={{ gap: 6, maxHeight: 260, overflowY: "auto" }}>
            {result.segments.length > 0 ? (
              result.segments.map((seg, i) => (
                <div key={i} className="inset-row" style={{ alignItems: "flex-start" }}>
                  <span className="caption tabular" style={{ minWidth: 88 }}>
                    {fmtTime(seg.start_seconds)} – {fmtTime(seg.end_seconds)}
                  </span>
                  <span style={{ flex: 1 }}>{seg.text}</span>
                </div>
              ))
            ) : (
              <div>{result.text}</div>
            )}
          </div>

          <div className="divider" />

          <div className="hstack">
            <Sparkles size={14} color="var(--brand-emerald)" />
            <span className="caption">{t("ИИ-шаблоны:", "AI Templates:")}</span>
            <button className="btn" disabled={aiBusy} onClick={() => handleTemplate("summary")}>
              {t("Саммари", "Summary")}
            </button>
            <button className="btn" disabled={aiBusy} onClick={() => handleTemplate("actionItems")}>
              {t("Задачи", "Action Items")}
            </button>
            <button className="btn" disabled={aiBusy} onClick={() => handleTemplate("followUpEmail")}>
              {t("Письмо-итоги", "Follow-up Email")}
            </button>
          </div>

          {aiOutput && (
            <div className="inset-row selectable" style={{ whiteSpace: "pre-wrap", alignItems: "flex-start" }}>
              {aiOutput}
            </div>
          )}
        </div>
      )}
    </div>
  );
}
