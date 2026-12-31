import { FileText, Sparkles } from "lucide-react";
import { openLogFile } from "../lib/tauri";

interface Props {
  version: string;
  platform: string;
  t: (ru: string, en: string) => string;
}

export function UpdatesView({ version, platform, t }: Props) {
  return (
    <div className="detail-scroll">
      <div className="hstack">
        <h1 className="page-title">{t("Обновления и о программе", "Updates & About")}</h1>
        <div className="spacer" />
        <button className="btn" onClick={() => openLogFile()}>
          <FileText size={13} />
          {t("Открыть лог-файл", "Open Log File")}
        </button>
      </div>

      <div className="surface-card hstack">
        <div className="hero-emblem ready">
          <Sparkles size={22} />
        </div>
        <div className="vstack" style={{ gap: 2 }}>
          <strong>SmoothSay {version === "0.0.0" ? "dev" : `v${version}`}</strong>
          <span className="muted">
            {platform} · MIT License · {t("100% офлайн-диктовка на Rust + TinyASR", "100% offline dictation on Rust + TinyASR")}
          </span>
        </div>
        <div className="spacer" />
        <span className="pill emerald">Windows x64</span>
      </div>

      <div className="surface-card vstack" style={{ gap: 12 }}>
        <h3 style={{ margin: 0, fontSize: 14.5 }}>{t("История версий", "Changelog")}</h3>
        <div className="inset-row" style={{ flexDirection: "column", alignItems: "flex-start", gap: 4 }}>
          <strong>v1.4.0 — TinyASR Ultra-Fast & Windows x64</strong>
          <span className="muted">
            {t(
              "Сверхбыстрый локальный движок TinyASR (38 МБ, EN/RU/UK, CPU ~60× RT), автоопределение языка TinyLID, словарь, расшифровка аудиофайлов с таймкодами и Windows x64 (.msi / .exe).",
              "Ultra-fast local TinyASR engine (38 MB, EN/RU/UK, ~60x real-time CPU), TinyLID auto-language detection, dictionary snippets, timestamped file transcription, and Windows x64 (.msi / .exe)."
            )}
          </span>
        </div>
      </div>
    </div>
  );
}
