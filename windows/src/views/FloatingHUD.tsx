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

  useEffect(() => {
    const unlisten = listen<HudStatePayload>("hud-state", (e) => {
      setPayload(e.payload);
      if (e.payload.state === "recording") {
        setElapsed(0);
      }
    });
    return () => {
      unlisten.then((fn) => fn()).catch(() => {});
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
      />
    </div>
  );
}
