import { CheckCircle2, FileAudio, Mic, Square, Sparkles, AlertTriangle } from "lucide-react";
import { AppSnapshot } from "../lib/tauri";

interface Props {
  snapshot: AppSnapshot;
  dictationState: string;
  lastError: string | null;
  t: (ru: string, en: string) => string;
  onToggleEnabled: (enabled: boolean) => void;
  onToggleTestRecording: () => void;
  onOpenModels: () => void;
  onOpenHistory: () => void;
  onOpenFiles: () => void;
}

function hotkeyLabel(settings: AppSnapshot["settings"], t: (ru: string, en: string) => string): string {
  if (settings.hotkey_trigger === "custom" && settings.hotkey_label) {
    return settings.hotkey_label;
  }
  switch (settings.hotkey_trigger) {
    case "leftAlt":
      return t("Левый Alt", "Left Alt");
    case "f9":
      return "F9";
    case "mouse4":
      return "Mouse 4";
    case "mouse5":
      return "Mouse 5";
    case "mouseMiddle":
      return "Middle Mouse";
    default:
      return t("Правый Alt", "Right Alt");
  }
}

export function OverviewView({
  snapshot,
  dictationState,
  lastError,
  t,
  onToggleEnabled,
  onToggleTestRecording,
  onOpenModels,
  onOpenHistory,
  onOpenFiles,
}: Props) {
  const hasModel = snapshot.downloaded_model_ids.length > 0;
  const isRecording = dictationState === "recording" || snapshot.is_recording;
  const isTranscribing = dictationState === "transcribing";
  const keycap = hotkeyLabel(snapshot.settings, t);

  const totalDictations = snapshot.history.length;
  const totalWords = snapshot.history.reduce(
    (sum, item) => sum + item.final_text.trim().split(/\s+/).filter(Boolean).length,
    0
  );
  const minutesSaved = Math.max(0, Math.round((totalWords / 40) * 10) / 10);

  const activeModel =
    snapshot.stt_models.find(
      (m) => m.id === snapshot.settings.selected_model_id && snapshot.downloaded_model_ids.includes(m.id)
    ) ?? snapshot.stt_models.find((m) => snapshot.downloaded_model_ids.includes(m.id));

  return (
    <div className="detail-scroll">
      {/* Hero Header matching macOS OverviewView */}
      <div className="hstack" style={{ gap: 14 }}>
        <div className={`hero-emblem ${hasModel ? "ready" : "warn"}`}>
          <Mic size={24} />
        </div>
        <div className="vstack" style={{ gap: 3 }}>
          <div className="hstack" style={{ gap: 8 }}>
            <h1 className="page-title">SmoothSay</h1>
            <span className="keycap">{keycap}</span>
          </div>
          <span className="muted">
            {isRecording
              ? t("Идёт запись с микрофона…", "Recording from microphone…")
              : isTranscribing
              ? t("Распознаём речь локально…", "Transcribing locally…")
              : hasModel
              ? t("Готово к диктовке · 100% офлайн на Windows x64", "Ready to dictate · 100% offline on Windows x64")
              : t("Скачайте модель TinyASR (38 МБ) для старта", "Download TinyASR (38 MB) to get started")}
          </span>
        </div>
        <div className="spacer" />
        <label className="switch">
          <span>{t("Диктовка", "Dictation")}</span>
          <input
            type="checkbox"
            checked={snapshot.settings.is_enabled}
            onChange={(e) => onToggleEnabled(e.target.checked)}
          />
        </label>
      </div>

      {lastError && <div className="banner error">{lastError}</div>}

      {/* Auto-collapsing readiness strip */}
      {hasModel ? (
        <div className="banner ready">
          <CheckCircle2 size={17} color="var(--brand-emerald)" />
          <span>
            {t("Всё готово к работе", "All systems ready")} · {activeModel?.display_name}
          </span>
          <div className="spacer" />
          <button className="btn borderless" onClick={onOpenModels}>
            {t("Модели →", "Models →")}
          </button>
        </div>
      ) : (
        <div className="surface-card orange-border vstack">
          <div className="section-header" style={{ marginBottom: 0 }}>
            <div>
              <h3>{t("Завершите настройку", "Finish Setup")}</h3>
              <div className="muted">
                {t(
                  "Скачайте лёгкую модель TinyASR (~38 МБ) для мгновенной офлайн-диктовки.",
                  "Download lightweight TinyASR (~38 MB) for instant offline dictation."
                )}
              </div>
            </div>
            <AlertTriangle size={18} color="var(--accent-orange)" />
          </div>
          <div className="inset-row">
            <div>
              <div style={{ fontWeight: 600 }}>{t("Локальная речевая модель", "Local Speech Model")}</div>
              <div className="caption">TinyASR Ultra-Fast (EN / RU / UK) · ~38 MB</div>
            </div>
            <button className="btn primary" onClick={onOpenModels}>
              {t("Скачать", "Download")}
            </button>
          </div>
        </div>
      )}

      {/* OverviewStatsCard */}
      <div className="surface-card vstack">
        <div className="section-header" style={{ marginBottom: 0 }}>
          <h3>{t("Статистика диктовки", "Dictation Stats")}</h3>
          <button className="btn borderless" onClick={onOpenHistory}>
            {t("История →", "History →")}
          </button>
        </div>
        <div className="stats-grid">
          <div className="stat-tile">
            <div className="caption">{t("Диктовок", "Dictations")}</div>
            <div className="stat-value tabular">{totalDictations}</div>
          </div>
          <div className="stat-tile">
            <div className="caption">{t("Слов продиктовано", "Words Dictated")}</div>
            <div className="stat-value tabular">{totalWords}</div>
          </div>
          <div className="stat-tile">
            <div className="caption">{t("Сэкономлено", "Time Saved")}</div>
            <div className="stat-value tabular">
              {minutesSaved} {t("мин", "min")}
            </div>
          </div>
        </div>
      </div>

      {/* Live Test Dictation + Quick File Bar */}
      <div className="surface-card hstack">
        <div className="vstack" style={{ gap: 2 }}>
          <div className="hstack" style={{ gap: 6 }}>
            <Sparkles size={15} color="var(--brand-emerald)" />
            <strong>{t("Проверить микрофон и диктовку", "Test Microphone & Dictation")}</strong>
          </div>
          <span className="muted">
            {t(
              `Зажмите ${keycap} в любом приложении Windows — или нажмите кнопку справа для теста.`,
              `Hold ${keycap} in any Windows app — or click the button on the right to test.`
            )}
          </span>
        </div>
        <div className="spacer" />
        <button
          className={`btn ${isRecording ? "danger" : "primary"}`}
          disabled={!hasModel || isTranscribing}
          onClick={onToggleTestRecording}
        >
          {isRecording ? <Square size={14} /> : <Mic size={14} />}
          {isRecording
            ? t("Стоп и распознать", "Stop & Transcribe")
            : isTranscribing
            ? t("Распознавание…", "Transcribing…")
            : t("Начать тест", "Start Test")}
        </button>
        <button className="btn" onClick={onOpenFiles}>
          <FileAudio size={14} />
          {t("Файлы", "Files")}
        </button>
      </div>

      {/* Last dictation preview */}
      {snapshot.history[0] && (
        <div className="surface-card vstack" style={{ gap: 6 }}>
          <div className="hstack">
            <span className="caption">{t("Последняя диктовка", "Last Dictation")}</span>
            <span className="pill purple">{snapshot.history[0].engine_name}</span>
          </div>
          <div className="selectable" style={{ fontSize: 13.5 }}>
            {snapshot.history[0].final_text}
          </div>
        </div>
      )}
    </div>
  );
}
