import { Loader2 } from "lucide-react";

interface Props {
  state: "recording" | "transcribing" | string;
  animation: string;
  showTimer: boolean;
  elapsedSeconds: number;
  audioLevel: number;
  label?: string;
}

function fmtTimer(sec: number): string {
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
}

export function HUDCapsule({ state, animation, showTimer, elapsedSeconds, audioLevel, label }: Props) {
  const isTranscribing = state === "transcribing";
  const lv = Math.max(0, Math.min(1, audioLevel));

  // Per-bar profile weights so center bars peak higher like macOS SmoothSay HUD
  const bar5 = [0.55, 0.85, 1.0, 0.82, 0.58];
  const bar7 = [0.42, 0.68, 0.92, 1.0, 0.88, 0.64, 0.45];

  const waveAmp = 1.5 + lv * 8.5;
  const wavePath = `M 2 11 Q 9 ${11 - waveAmp}, 16 11 T 30 11 T 44 11 T 52 11`;

  return (
    <div className="hud-capsule">
      {isTranscribing ? (
        <Loader2 size={18} color="var(--brand-emerald)" style={{ animation: "spin 1s linear infinite" }} />
      ) : animation === "voiceOrb" ? (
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
