import { useState } from "react";
import { Copy, FileAudio, Folder, Mic, Sparkles, Square, Upload } from "lucide-react";
import {
  AppSettings,
  copyToClipboard,
  exportTranscriptText,
  pickAudioFile,
  pickDirectory,
  runAITemplate,
  startRecording,
  stopRecordingAndTranscribe,
  transcribeAudioFile,
  TranscriptResult,
} from "../lib/tauri";

type FilesSubTab = "queue" | "meeting" | "watch";

interface Props {
  hasModel: boolean;
  settings: AppSettings;
  t: (ru: string, en: string) => string;
  onUpdateSettings: (next: AppSettings) => void;
  onRefresh: () => void;
}

function fmtTime(sec: number): string {
  const s = Math.max(0, Math.floor(sec));
  const m = Math.floor(s / 60);
  const rem = s % 60;
  return `${String(m).padStart(2, "0")}:${String(rem).padStart(2, "0")}`;
}

export function FilesView({ hasModel, settings, t, onUpdateSettings, onRefresh }: Props) {
  const [subTab, setSubTab] = useState<FilesSubTab>("queue");
  const [busy, setBusy] = useState(false);
  const [aiBusy, setAiBusy] = useState(false);
  const [isRecordingMeeting, setIsRecordingMeeting] = useState(false);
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

  async function handleToggleMeetingRecording() {
    setError(null);
    try {
      if (isRecordingMeeting) {
        setBusy(true);
        const entry = await stopRecordingAndTranscribe(false);
        setIsRecordingMeeting(false);
        if (entry) {
          setFileName(t("Запись созвона", "Meeting Recording"));
          setResult({
            text: entry.final_text,
            language: null,
            duration_seconds: 0,
            engine_name: entry.engine_name,
            segments: [{ start_seconds: 0, end_seconds: 0, text: `[${t("Вы", "You")}] ${entry.final_text}` }],
          });
          setSubTab("queue");
          onRefresh();
        }
      } else {
        await startRecording();
        setIsRecordingMeeting(true);
      }
    } catch (err) {
      setError(String(err));
      setIsRecordingMeeting(false);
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
        <h1 className="page-title">{t("Файлы и встречи", "Files & Meetings")}</h1>
        <div className="spacer" />
        <div className="segmented">
          <button className={subTab === "queue" ? "active" : ""} onClick={() => setSubTab("queue")}>
            {t("Очередь и текст", "Queue & Text")}
          </button>
          <button className={subTab === "meeting" ? "active" : ""} onClick={() => setSubTab("meeting")}>
            {t("Запись созвона", "Meeting Recorder")}
          </button>
          <button className={subTab === "watch" ? "active" : ""} onClick={() => setSubTab("watch")}>
            {t("Авто-папка", "Watch Folder")}
          </button>
        </div>
      </div>

      {error && <div className="banner error">{error}</div>}
      {copiedNotice && <div className="banner ready">{copiedNotice}</div>}

      {subTab === "queue" && (
        <div className="vstack" style={{ gap: 14 }}>
          <div className="surface-card hstack">
            <FileAudio size={18} color="var(--brand-emerald)" />
            <div>
              <strong>{t("Расшифровка аудио и видео", "Audio & Video Transcription")}</strong>
              <div className="caption">WAV, MP3, M4A, MP4, OGG, FLAC · TinyASR / Whisper</div>
            </div>
            <div className="spacer" />
            <button className="btn primary" disabled={!hasModel || busy} onClick={handlePickAndTranscribe}>
              <Upload size={14} />
              {busy ? t("Расшифровка…", "Transcribing…") : t("Выбрать файл", "Pick File")}
            </button>
          </div>

          {!result ? (
            <div className="surface-card muted" style={{ textAlign: "center", padding: 36 }}>
              {hasModel
                ? t("Выберите аудио или видео файл, чтобы получить расшифровку с таймкодами и ИИ-саммари.", "Pick an audio or video file to get a timestamped transcript and AI summary.")
                : t("Сначала скачайте модель TinyASR или Whisper в разделе «Модели и ИИ».", "Download TinyASR or Whisper in Models & AI first.")}
            </div>
          ) : (
            <div className="surface-card vstack">
              <div className="hstack">
                <strong>{fileName}</strong>
                <span className="pill purple">{result.engine_name}</span>
                {result.language && <span className="pill neutral">{result.language.toUpperCase()}</span>}
                <div className="spacer" />
                <button className="btn" onClick={() => handleExport("txt")}><Copy size={13} /> TXT</button>
                <button className="btn" onClick={() => handleExport("md")}>MD</button>
                <button className="btn" onClick={() => handleExport("srt")}>SRT</button>
                <button className="btn" onClick={() => handleExport("vtt")}>VTT</button>
              </div>

              <div className="divider" />

              <div className="vstack selectable" style={{ gap: 6, maxHeight: 240, overflowY: "auto" }}>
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
      )}

      {subTab === "meeting" && (
        <div className="surface-card vstack" style={{ gap: 14 }}>
          <div className="hstack">
            <div className={`hero-emblem ${isRecordingMeeting ? "warn" : "ready"}`}>
              <Mic size={22} />
            </div>
            <div className="vstack" style={{ gap: 2 }}>
              <strong>{t("Запись созвона", "Meeting Recorder")}</strong>
              <span className="muted">
                {isRecordingMeeting
                  ? t("Идёт запись созвона… Нажмите «Остановить» для расшифровки.", "Recording meeting… Click Stop to transcribe.")
                  : t("Записывает ваш голос и после остановки сразу создаёт расшифровку для ИИ-саммари и задач.", "Records your meeting and generates a transcript ready for AI Summary & Action Items.")}
              </span>
            </div>
            <div className="spacer" />
            <button
              className={`btn ${isRecordingMeeting ? "danger" : "primary"}`}
              disabled={!hasModel || busy}
              onClick={handleToggleMeetingRecording}
            >
              {isRecordingMeeting ? <Square size={14} /> : <Mic size={14} />}
              {isRecordingMeeting ? t("Остановить", "Stop") : t("Начать запись", "Start Recording")}
            </button>
          </div>
        </div>
      )}

      {subTab === "watch" && (
        <div className="surface-card vstack" style={{ gap: 14 }}>
          <div className="section-header" style={{ marginBottom: 0 }}>
            <div>
              <h3>{t("Авто-папка (Watch Folder)", "Watch Folder")}</h3>
              <div className="caption">
                {t(
                  "Укажите папку для автоматической расшифровки новых аудио/видео файлов.",
                  "Choose a folder for automatic transcription of incoming audio/video files."
                )}
              </div>
            </div>
            <label className="switch">
              <input
                type="checkbox"
                checked={settings.watch_folder_enabled}
                onChange={(e) => onUpdateSettings({ ...settings, watch_folder_enabled: e.target.checked })}
              />
              <span>{t("Включена", "Enabled")}</span>
            </label>
          </div>

          <div className="hstack">
            <input
              className="input"
              style={{ flex: 1 }}
              readOnly
              value={settings.watch_folder_path || t("Папка не выбрана", "No folder selected")}
            />
            <button
              className="btn"
              onClick={async () => {
                const dir = await pickDirectory();
                if (dir) onUpdateSettings({ ...settings, watch_folder_path: dir });
              }}
            >
              <Folder size={14} />
              {t("Выбрать папку", "Choose Folder")}
            </button>
          </div>

          <div className="hstack">
            <span className="muted" style={{ minWidth: 155 }}>{t("Формат экспорта", "Export Format")}</span>
            <select
              className="select"
              value={settings.watch_folder_format}
              onChange={(e) => onUpdateSettings({ ...settings, watch_folder_format: e.target.value })}
            >
              <option value="md">Markdown (.md)</option>
              <option value="txt">Plain Text (.txt)</option>
              <option value="srt">Subtitles (.srt)</option>
              <option value="vtt">WebVTT (.vtt)</option>
            </select>
          </div>
        </div>
      )}
    </div>
  );
}
