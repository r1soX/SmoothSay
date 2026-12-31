import { Loader2 } from "lucide-react";

interface Props {
  state: "recording" | "transcribing" | string;
  animation: string;
  showTimer: boolean;
  elapsedSeconds: number;
  label?: string;
}

function fmtTimer(sec: number): string {
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
}

export function HUDCapsule({ state, animation, showTimer, elapsedSeconds, label }: Props) {
  const isTranscribing = state === "transcribing";

  return (
    <div className="hud-capsule">
      {isTranscribing ? (
        <Loader2 size={18} color="var(--brand-emerald)" style={{ animation: "spin 1s linear infinite" }} />
      ) : animation === "voiceOrb" ? (
        <div className="hud-orb" />
      ) : animation === "pulseDots" ? (
        <div className="hud-dots">
          <span className="hud-dot" />
          <span className="hud-dot" />
          <span className="hud-dot" />
          <span className="hud-dot" />
        </div>
      ) : animation === "fluidWave" ? (
        <svg className="hud-wave-svg" width="54" height="22" viewBox="0 0 54 22">
          <path d="M2 11 Q 9 2, 16 11 T 30 11 T 44 11 T 52 11" />
        </svg>
      ) : animation === "spectrum" ? (
        <div className="hud-bars">
          {Array.from({ length: 7 }).map((_, idx) => (
            <span
              key={idx}
              className="hud-bar"
              style={{ width: 2.5, background: idx % 2 === 0 ? "#10b981" : "#34d399" }}
            />
          ))}
        </div>
      ) : (
        <div className="hud-bars">
          {Array.from({ length: 5 }).map((_, idx) => (
            <span key={idx} className="hud-bar" />
          ))}
        </div>
      )}

      <span style={{ fontSize: 13, fontWeight: 600 }}>
        {label ?? (isTranscribing ? "Transcribing…" : "Listening…")}
      </span>

      <div className="spacer" />

      {showTimer && !isTranscribing && (
        <span className="caption tabular" style={{ color: "rgba(255,255,255,0.75)" }}>
          {fmtTimer(elapsedSeconds)}
        </span>
      )}
    </div>
  );
}
