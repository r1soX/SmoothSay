import { AlertTriangle, Check, Globe, Loader2, Sparkles, Wand2, X } from "lucide-react";

interface Props {
  state: "recording" | "transcribing" | "polishing" | "review" | string;
  animation: string;
  showTimer: boolean;
  elapsedSeconds: number;
  audioLevel: number;
  uiLanguage: "ru" | "en";
  voiceEdit?: boolean;
  rawText?: string;
  aiPreview?: string;
  isAiPreparing?: boolean;
  aiError?: string;
  onReviewAction?: (action: "raw" | "ai" | "translate" | "cancel") => void;
}

function fmtTimer(sec: number): string {
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
}

export function HUDCapsule({
  state,
  animation,
  showTimer,
  elapsedSeconds,
  audioLevel,
  uiLanguage,
  voiceEdit = false,
  rawText,
  aiPreview,
  isAiPreparing = false,
  aiError,
  onReviewAction,
}: Props) {
  const t = (ru: string, en: string) => (uiLanguage === "ru" ? ru : en);
  const lv = Math.max(0, Math.min(1, audioLevel));

  if (state === "review") {
    const cleanRaw = (rawText ?? "").trim();
    const cleanAI = (aiPreview ?? "").trim();
    const hasDistinctAI = cleanAI.length > 0 && cleanAI !== cleanRaw;
    const hasCyrillic = /[\u0400-\u04FF]/.test(cleanRaw);
    const translateCode = hasCyrillic ? "EN" : "RU";

    return (
      <div
        className="hud-capsule"
        style={{
          flexDirection: "column",
          alignItems: "stretch",
          borderRadius: 16,
          width: 424,
          padding: "11px 14px",
          gap: 9,
        }}
      >
        {/* Preview section — exact macOS AwaitingReviewContent layout */}
        <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
          {hasDistinctAI ? (
            <>
              <div style={{ display: "flex", alignItems: "flex-start", gap: 7 }}>
                <span
                  style={{
                    fontSize: 10,
                    fontWeight: 700,
                    color: "#fff",
                    background: "rgba(16, 185, 129, 0.75)",
                    padding: "2px 6px",
                    borderRadius: 999,
                    flexShrink: 0,
                    marginTop: 1,
                  }}
                >
                  {t("ИИ", "AI")}
                </span>
                <span
                  style={{
                    fontSize: 12.5,
                    fontWeight: 500,
                    color: "#fff",
                    lineHeight: 1.35,
                    display: "-webkit-box",
                    WebkitLineClamp: 2,
                    WebkitBoxOrient: "vertical",
                    overflow: "hidden",
                  }}
                >
                  {cleanAI}
                </span>
              </div>
              <div style={{ display: "flex", alignItems: "flex-start", gap: 7 }}>
                <span
                  style={{
                    fontSize: 10,
                    fontWeight: 700,
                    color: "rgba(255,255,255,0.85)",
                    background: "rgba(255,255,255,0.18)",
                    padding: "2px 6px",
                    borderRadius: 999,
                    flexShrink: 0,
                    marginTop: 1,
                  }}
                >
                  {t("Текст", "Raw")}
                </span>
                <span
                  style={{
                    fontSize: 12,
                    fontWeight: 400,
                    color: "rgba(255,255,255,0.68)",
                    lineHeight: 1.35,
                    display: "-webkit-box",
                    WebkitLineClamp: 2,
                    WebkitBoxOrient: "vertical",
                    overflow: "hidden",
                  }}
                >
                  {cleanRaw}
                </span>
              </div>
            </>
          ) : (
            <>
              <div
                style={{
                  fontSize: 12.5,
                  fontWeight: 500,
                  color: "#fff",
                  lineHeight: 1.35,
                  display: "-webkit-box",
                  WebkitLineClamp: 2,
                  WebkitBoxOrient: "vertical",
                  overflow: "hidden",
                }}
              >
                {cleanAI || cleanRaw}
              </div>
              {isAiPreparing && (
                <div style={{ display: "flex", alignItems: "center", gap: 5, fontSize: 11, color: "#34d399" }}>
                  <Loader2 size={11} style={{ animation: "spin 1s linear infinite" }} />
                  <span>{t("ИИ готовит вариант…", "Preparing AI rewrite…")}</span>
                </div>
              )}
            </>
          )}

          {aiError && (
            <div style={{ display: "flex", alignItems: "center", gap: 5, fontSize: 11, color: "#fb923c" }}>
              <AlertTriangle size={11} />
              <span style={{ overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>{aiError}</span>
            </div>
          )}
        </div>

        {/* Action pill bar: 1 As is | 2 Improve | 3 EN/RU | Esc */}
        <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
          <button
            className="btn"
            style={{
              height: 26,
              fontSize: 11.5,
              padding: "0 9px",
              borderRadius: 999,
              background: "rgba(255,255,255,0.14)",
              color: "#fff",
              border: "1px solid rgba(255,255,255,0.14)",
            }}
            onClick={() => onReviewAction?.("raw")}
          >
            <Check size={11} />
            {t("Как есть", "As is")}
            <span className="keycap" style={{ fontSize: 10, padding: "0 4px", marginLeft: 2 }}>1</span>
          </button>

          <button
            className="btn primary"
            style={{
              height: 26,
              fontSize: 11.5,
              padding: "0 9px",
              borderRadius: 999,
            }}
            onClick={() => onReviewAction?.("ai")}
          >
            {isAiPreparing ? (
              <Loader2 size={11} style={{ animation: "spin 1s linear infinite" }} />
            ) : (
              <Sparkles size={11} />
            )}
            {t("Улучшить", "Improve")}
            <span
              className="keycap"
              style={{ fontSize: 10, padding: "0 4px", marginLeft: 2, color: "#06281c", background: "rgba(255,255,255,0.85)" }}
            >
              2
            </span>
          </button>

          <button
            className="btn"
            style={{
              height: 26,
              fontSize: 11.5,
              padding: "0 9px",
              borderRadius: 999,
              background: "rgba(20, 184, 166, 0.72)",
              color: "#fff",
              border: "1px solid rgba(255,255,255,0.14)",
            }}
            onClick={() => onReviewAction?.("translate")}
          >
            <Globe size={11} />
            {translateCode}
            <span className="keycap" style={{ fontSize: 10, padding: "0 4px", marginLeft: 2 }}>3</span>
          </button>

          <span style={{ flex: 1 }} />

          <button
            className="btn"
            style={{
              height: 26,
              fontSize: 11,
              padding: "0 7px",
              borderRadius: 999,
              background: "rgba(255,255,255,0.10)",
              color: "rgba(255,255,255,0.8)",
              border: "1px solid rgba(255,255,255,0.12)",
            }}
            title="Esc"
            onClick={() => onReviewAction?.("cancel")}
          >
            <X size={11} />
            <span className="keycap" style={{ fontSize: 9.5, padding: "0 3px", marginLeft: 2 }}>Esc</span>
          </button>
        </div>
      </div>
    );
  }

  const isBusy = state === "transcribing" || state === "polishing";
  const bar5 = [0.55, 0.85, 1.0, 0.82, 0.58];
  const bar7 = [0.42, 0.68, 0.92, 1.0, 0.88, 0.64, 0.45];
  const waveAmp = 1.5 + lv * 8.5;
  const wavePath = `M 2 11 Q 9 ${11 - waveAmp}, 16 11 T 30 11 T 44 11 T 52 11`;

  return (
    <div
      className="hud-capsule"
      style={{
        flexDirection: "column",
        minWidth: isBusy ? 176 : voiceEdit ? 210 : showTimer ? 132 : 96,
        justifyContent: "center",
        padding: voiceEdit && !isBusy ? "8px 14px" : "10px 16px",
        gap: 6,
      }}
    >
      {voiceEdit && !isBusy && (
        <div
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 5,
            fontSize: 11,
            fontWeight: 600,
            color: "#10b981",
            background: "rgba(16, 185, 129, 0.16)",
            padding: "2px 8px",
            borderRadius: 999,
          }}
        >
          <Wand2 size={11} />
          <span>{t("Голосовое редактирование", "Voice Edit")}</span>
        </div>
      )}

      <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
        {isBusy ? (
          <>
            <Loader2 size={16} color="var(--brand-emerald)" style={{ animation: "spin 1s linear infinite" }} />
            <span style={{ fontSize: 12.5, fontWeight: 600 }}>
              {state === "polishing" ? t("Улучшение ИИ…", "Polishing…") : t("Распознавание…", "Transcribing…")}
            </span>
          </>
        ) : (
          <>
            {animation === "voiceOrb" ? (
              <div
                className="hud-orb"
                style={{
                  animation: "none",
                  transform: `scale(${(0.76 + lv * 0.54).toFixed(3)})`,
                  boxShadow: `0 0 ${Math.round(6 + lv * 18)}px rgba(16, 185, 129, ${(0.35 + lv * 0.6).toFixed(2)})`,
                  transition: "transform 55ms ease-out, box-shadow 55ms ease-out",
                }}
              />
            ) : animation === "pulseDots" ? (
              <div className="hud-dots">
                {[0.65, 1.0, 0.88, 0.6].map((w, idx) => (
                  <span
                    key={idx}
                    className="hud-dot"
                    style={{
                      animation: "none",
                      transform: `translateY(${(-lv * w * 7).toFixed(1)}px) scale(${(0.85 + lv * w * 0.45).toFixed(2)})`,
                      opacity: 0.45 + lv * 0.55,
                      transition: "transform 55ms ease-out, opacity 55ms ease-out",
                    }}
                  />
                ))}
              </div>
            ) : animation === "fluidWave" ? (
              <svg className="hud-wave-svg" width="54" height="22" viewBox="0 0 54 22">
                <path d={wavePath} style={{ animation: "none" }} />
              </svg>
            ) : animation === "spectrum" ? (
              <div className="hud-bars">
                {bar7.map((w, idx) => (
                  <span
                    key={idx}
                    className="hud-bar"
                    style={{
                      animation: "none",
                      width: 2.5,
                      height: `${Math.round(4 + lv * w * 17)}px`,
                      opacity: 0.45 + lv * 0.55,
                      background: idx % 2 === 0 ? "#10b981" : "#34d399",
                      transition: "height 55ms ease-out",
                    }}
                  />
                ))}
              </div>
            ) : (
              <div className="hud-bars">
                {bar5.map((w, idx) => (
                  <span
                    key={idx}
                    className="hud-bar"
                    style={{
                      animation: "none",
                      height: `${Math.round(4 + lv * w * 17)}px`,
                      opacity: 0.45 + lv * 0.55,
                      transition: "height 55ms ease-out",
                    }}
                  />
                ))}
              </div>
            )}

            {showTimer && (
              <span className="caption tabular" style={{ color: "rgba(255,255,255,0.8)", marginLeft: 4 }}>
                {fmtTimer(elapsedSeconds)}
              </span>
            )}
          </>
        )}
      </div>
    </div>
  );
}
