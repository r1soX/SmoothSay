import { useEffect, useState } from "react";
import { AppSnapshot, fetchAppSnapshot } from "./lib/tauri";

type TabId = "overview" | "files" | "history" | "models" | "settings" | "updates";
type UILang = "ru" | "en";

export function App() {
  const [tab, setTab] = useState<TabId>("overview");
  const [lang, setLang] = useState<UILang>("ru");
  const [snapshot, setSnapshot] = useState<AppSnapshot | null>(null);

  useEffect(() => {
    fetchAppSnapshot().then(setSnapshot).catch(console.error);
  }, []);

  const t = (ru: string, en: string) => (lang === "ru" ? ru : en);

  const workspaceTabs: { id: TabId; label: string }[] = [
    { id: "overview", label: t("Обзор", "Overview") },
    { id: "files", label: t("Файлы и встречи", "Files & Meetings") },
    { id: "history", label: t("История и словарь", "History & Dictionary") },
  ];

  const systemTabs: { id: TabId; label: string }[] = [
    { id: "models", label: t("Модели и ИИ", "Models & AI") },
    { id: "settings", label: t("Настройки", "Settings") },
    { id: "updates", label: t("Обновления", "Updates & About") },
  ];

  return (
    <div className="layout">
      <aside className="sidebar">
        <div className="brand">
          <span className="brand-title">SmoothSay</span>
          <button className="btn" onClick={() => setLang(lang === "ru" ? "en" : "ru")}>
            {lang.toUpperCase()}
          </button>
        </div>

        <div>
          <div className="section-label">{t("Работа", "Workspace")}</div>
          {workspaceTabs.map((item) => (
            <button
              key={item.id}
              className={`nav-item ${tab === item.id ? "active" : ""}`}
              onClick={() => setTab(item.id)}
            >
              <span>{item.label}</span>
            </button>
          ))}
        </div>

        <div>
          <div className="section-label">{t("Система", "System")}</div>
          {systemTabs.map((item) => (
            <button
              key={item.id}
              className={`nav-item ${tab === item.id ? "active" : ""}`}
              onClick={() => setTab(item.id)}
            >
              <span>{item.label}</span>
            </button>
          ))}
        </div>

        <div style={{ marginTop: "auto", padding: "0 8px" }} className="muted">
          Windows · v{snapshot?.version ?? "0.0.0-dev"}
        </div>
      </aside>

      <main className="content">
        {tab === "overview" && (
          <>
            <div className="row">
              <div>
                <h2 style={{ margin: 0 }}>{t("SmoothSay для Windows", "SmoothSay for Windows")}</h2>
                <p className="muted" style={{ margin: "6px 0 0" }}>
                  {t(
                    "100% офлайн на Tauri v2 + Rust · TinyASR (38 МБ) + Whisper + локальный ИИ Qwen",
                    "100% offline on Tauri v2 + Rust · TinyASR (38 MB) + Whisper + local Qwen AI"
                  )}
                </p>
              </div>
              <span className="pill">{t("Ядро готово", "Core Ready")}</span>
            </div>

            <div className="card">
              <div className="row">
                <strong>{t("Статус подсистем Windows", "Windows Subsystem Status")}</strong>
                <span className="muted">{snapshot?.platform ?? "loading..."}</span>
              </div>
              <p className="muted" style={{ marginBottom: 0 }}>
                {t(
                  `Словарь: ${snapshot?.dictionary_count ?? 0} записей · История: ${snapshot?.history_count ?? 0} диктовок`,
                  `Dictionary: ${snapshot?.dictionary_count ?? 0} entries · History: ${snapshot?.history_count ?? 0} dictations`
                )}
              </p>
            </div>
          </>
        )}

        {tab === "models" && (
          <>
            <h2 style={{ margin: 0 }}>{t("Модели и ИИ", "Models & AI")}</h2>
            {(snapshot?.stt_models ?? []).map((model) => (
              <div className="card row" key={model.id}>
                <div>
                  <div className="row" style={{ justifyContent: "flex-start" }}>
                    <strong>{model.display_name}</strong>
                    {model.engine_kind === "tinyASR" && <span className="pill purple">TinyASR · CPU</span>}
                    {model.is_recommended && <span className="pill">{t("Рекомендуется", "Recommended")}</span>}
                  </div>
                  <div className="muted" style={{ marginTop: 4 }}>
                    {model.summary} · ~{model.approximate_size_mb} MB
                  </div>
                </div>
                <button className="btn primary">{t("Скачать", "Download")}</button>
              </div>
            ))}
          </>
        )}

        {tab !== "overview" && tab !== "models" && (
          <div className="card">
            <h3 style={{ marginTop: 0 }}>{tab.toUpperCase()}</h3>
            <p className="muted" style={{ marginBottom: 0 }}>
              {t(
                "Модуль подключён к Rust-ядру smoothsay-core (см. windows/ARCHITECTURE.md для дорожной карты M1–M3).",
                "Module wired to smoothsay-core Rust backend (see windows/ARCHITECTURE.md for milestones M1–M3)."
              )}
            </p>
          </div>
        )}
      </main>
    </div>
  );
}
