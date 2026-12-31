import { useEffect, useState } from "react";
import { listen } from "@tauri-apps/api/event";
import { HUDCapsule } from "../components/HUDCapsule";
import { chooseHudAction } from "../lib/tauri";

interface HudStatePayload {
  state: string;
  animation: string;
  show_timer: boolean;
  ui_language: "ru" | "en";
  ai_available: boolean;
  voice_edit?: boolean;
  raw_text?: string | null;
  ai_preview?: string | null;
  is_ai_preparing?: boolean;
  ai_error?: string | null;
}

export function FloatingHUD() {
  const [payload, setPayload] = useState<HudStatePayload>({
    state: "recording",
    animation: "classicBars",
    show_timer: true,
    ui_language: "ru",
    ai_available: false,
    voice_edit: false,
    raw_text: null,
    ai_preview: null,
    is_ai_preparing: false,
    ai_error: null,
  });
  const [elapsed, setElapsed] = useState(0);
  const [audioLevel, setAudioLevel] = useState(0);

  useEffect(() => {
    const u1 = listen<HudStatePayload>("hud-state", (e) => {
      setPayload(e.payload);
      if (e.payload.state === "recording") {
        setElapsed(0);
        setAudioLevel(0);
      }
    });
    const u2 = listen<number>("hud-level", (e) => {
      const next = typeof e.payload === "number" ? e.payload : 0;
      setAudioLevel((prev) => prev * 0.35 + next * 0.65);
    });
    return () => {
      u1.then((fn) => fn()).catch(() => {});
      u2.then((fn) => fn()).catch(() => {});
    };
  }, []);

  useEffect(() => {
    if (payload.state !== "recording") return;
    const id = window.setInterval(() => setElapsed((s) => s + 1), 1000);
    return () => window.clearInterval(id);
  }, [payload.state]);

  useEffect(() => {
    if (payload.state !== "review") return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "1") chooseHudAction("raw");
      else if (e.key === "2") chooseHudAction("ai");
      else if (e.key === "3") chooseHudAction("translate");
      else if (e.key === "Escape") chooseHudAction("cancel");
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [payload.state]);

  return (
    <div className="hud-stage">
      <HUDCapsule
        state={payload.state}
        animation={payload.animation}
        showTimer={payload.show_timer}
        elapsedSeconds={elapsed}
        audioLevel={audioLevel}
        uiLanguage={payload.ui_language}
        voiceEdit={Boolean(payload.voice_edit)}
        rawText={payload.raw_text ?? undefined}
        aiPreview={payload.ai_preview ?? undefined}
        isAiPreparing={Boolean(payload.is_ai_preparing)}
        aiError={payload.ai_error ?? undefined}
        onReviewAction={(action) => {
          chooseHudAction(action).catch(() => {});
        }}
      />
    </div>
  );
}
