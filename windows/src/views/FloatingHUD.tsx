import { useEffect, useState } from "react";
import { listen } from "@tauri-apps/api/event";
import { HUDCapsule } from "../components/HUDCapsule";

interface HudStatePayload {
  state: string;
  animation: string;
  show_timer: boolean;
  engine: string;
}

export function FloatingHUD() {
  const [payload, setPayload] = useState<HudStatePayload>({
    state: "recording",
    animation: "classicBars",
    show_timer: true,
    engine: "tinyasr",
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

  return (
    <div className="hud-stage">
      <HUDCapsule
        state={payload.state}
        animation={payload.animation}
        showTimer={payload.show_timer}
        elapsedSeconds={elapsed}
        audioLevel={audioLevel}
      />
    </div>
  );
}
