import { useState } from "react";
import { RefreshCw } from "lucide-react";
import { AppSettings } from "../lib/tauri";

type SubTab = "dictation" | "ai" | "hud" | "general";

interface Props {
  settings: AppSettings;
  microphones: string[];
  t: (ru: string, en: string) => string;
  onUpdate: (next: AppSettings) => void;
  onRefreshMics: () => void;
}

export function SettingsView({ settings, microphones, t, onUpdate, onRefreshMics }: Props) {
  const [subTab, setSubTab] = useState<SubTab>("dictation");

  const patch = (partial: Partial<AppSettings>) => onUpdate({ ...settings, ...partial });

  return (
    <div className="detail-scroll">
      <div className="vstack" style={{ gap: 12 }}>
        <h1 className="page-title">{t("Настройки", "Settings")}</h1>
        <div className="segmented" style={{ alignSelf: "flex-start" }}>
          <button className={subTab === "dictation" ? "active" : ""} onClick={() => setSubTab("dictation")}>
            {t("Диктовка", "Dictation")}
          </button>
          <button className={subTab === "ai" ? "active" : ""} onClick={() => setSubTab("ai")}>
            {t("ИИ и перевод", "AI & Translation")}
          </button>
          <button className={subTab === "hud" ? "active" : ""} onClick={() => setSubTab("hud")}>
            HUD
          </button>
          <button className={subTab === "general" ? "active" : ""} onClick={() => setSubTab("general")}>
            {t("Основные", "General")}
          </button>
        </div>
      </div>

      {subTab === "dictation" && (
        <div className="vstack" style={{ gap: 16 }}>
          <div className="surface-card vstack">
            <div className="section-header" style={{ marginBottom: 0 }}>
              <h3>{t("Клавиша диктовки", "Dictation Hotkey")}</h3>
              <span className="keycap">
                {settings.hotkey_trigger === "leftAlt"
                  ? "Left Alt"
                  : settings.hotkey_trigger === "f9"
                  ? "F9"
                  : "Right Alt"}
              </span>
            </div>
            <div className="hstack">
              <span className="muted" style={{ minWidth: 140 }}>{t("Клавиша (удержание)", "Hold Trigger")}</span>
              <select
                className="select"
                style={{ flex: 1 }}
                value={settings.hotkey_trigger}
                onChange={(e) => patch({ hotkey_trigger: e.target.value })}
              >
                <option value="rightAlt">{t("Правый Alt — по умолчанию", "Right Alt — Default")}</option>
                <option value="leftAlt">{t("Левый Alt", "Left Alt")}</option>
                <option value="f9">F9</option>
              </select>
            </div>
          </div>

          <div className="surface-card vstack">
            <h3 style={{ margin: 0, fontSize: 14.5 }}>{t("Язык речи", "Speech Language")}</h3>
            <div className="hstack">
              <span className="muted" style={{ minWidth: 140 }}>{t("Распознавание", "Recognition")}</span>
              <select
                className="select"
                style={{ flex: 1 }}
                value={settings.speech_language}
                onChange={(e) => patch({ speech_language: e.target.value })}
              >
                <option value="auto">{t("Авто (TinyLID EN / RU / UK)", "Auto (TinyLID EN / RU / UK)")}</option>
                <option value="ru">{t("Русский", "Russian")}</option>
                <option value="en">English</option>
                <option value="uk">Українська</option>
              </select>
            </div>
          </div>

          <div className="surface-card vstack">
            <div className="section-header" style={{ marginBottom: 0 }}>
              <h3>{t("Микрофон (WASAPI)", "Microphone (WASAPI)")}</h3>
              <button className="btn" onClick={onRefreshMics}>
                <RefreshCw size={13} />
                {t("Обновить", "Refresh")}
              </button>
            </div>
            <select
              className="select"
              value={settings.selected_microphone ?? ""}
              onChange={(e) => patch({ selected_microphone: e.target.value || null })}
            >
              <option value="">{t("Системный по умолчанию", "System Default")}</option>
              {microphones.map((mic) => (
                <option key={mic} value={mic}>{mic}</option>
              ))}
            </select>
          </div>
        </div>
      )}

      {subTab === "ai" && (
        <div className="surface-card vstack" style={{ gap: 12 }}>
          <div className="hstack">
            <span className="muted" style={{ minWidth: 150 }}>{t("Провайдер ИИ", "AI Provider")}</span>
            <select
              className="select"
              style={{ flex: 1 }}
              value={settings.ai_provider}
              onChange={(e) => patch({ ai_provider: e.target.value })}
            >
              <option value="disabled">{t("Выключен (чистый текст STT)", "Disabled (Raw STT)")}</option>
              <option value="ollama">Ollama (Local 127.0.0.1)</option>
              <option value="openai">OpenAI-Compatible API</option>
            </select>
          </div>

          <div className="hstack">
            <span className="muted" style={{ minWidth: 150 }}>{t("Стиль текста", "Writing Tone")}</span>
            <select
              className="select"
              style={{ flex: 1 }}
              value={settings.ai_tone}
              onChange={(e) => patch({ ai_tone: e.target.value as AppSettings["ai_tone"] })}
            >
              <option value="auto">{t("Авто по приложению (Почта / IDE / Чат)", "Auto per App (Mail / IDE / Chat)")}</option>
              <option value="natural">{t("Естественный", "Natural")}</option>
              <option value="professional">{t("Деловой", "Professional")}</option>
              <option value="concise">{t("Краткий", "Concise")}</option>
            </select>
          </div>

          <div className="hstack">
            <span className="muted" style={{ minWidth: 150 }}>{t("Перевод речи", "Translation")}</span>
            <select
              className="select"
              style={{ flex: 1 }}
              value={settings.translation_mode}
              onChange={(e) => patch({ translation_mode: e.target.value as AppSettings["translation_mode"] })}
            >
              <option value="disabled">{t("Выключен", "Disabled")}</option>
              <option value="toEnglish">{t("Переводить в English", "Translate to English")}</option>
              <option value="toRussian">{t("Переводить в Русский", "Translate to Russian")}</option>
            </select>
          </div>

          {settings.ai_provider === "ollama" && (
            <>
              <div className="divider" />
              <div className="hstack">
                <span className="muted" style={{ minWidth: 150 }}>Ollama URL</span>
                <input
                  className="input"
                  style={{ flex: 1 }}
                  value={settings.ollama_base_url}
                  onChange={(e) => patch({ ollama_base_url: e.target.value })}
                />
              </div>
              <div className="hstack">
                <span className="muted" style={{ minWidth: 150 }}>{t("Модель", "Model")}</span>
                <input
                  className="input"
                  style={{ flex: 1 }}
                  value={settings.ollama_model}
                  onChange={(e) => patch({ ollama_model: e.target.value })}
                />
              </div>
            </>
          )}

          {settings.ai_provider === "openai" && (
            <>
              <div className="divider" />
              <div className="hstack">
                <span className="muted" style={{ minWidth: 150 }}>Base URL</span>
                <input
                  className="input"
                  style={{ flex: 1 }}
                  value={settings.openai_base_url}
                  onChange={(e) => patch({ openai_base_url: e.target.value })}
                />
              </div>
              <div className="hstack">
                <span className="muted" style={{ minWidth: 150 }}>{t("Модель", "Model")}</span>
                <input
                  className="input"
                  style={{ flex: 1 }}
                  value={settings.openai_model}
                  onChange={(e) => patch({ openai_model: e.target.value })}
                />
              </div>
              <div className="hstack">
                <span className="muted" style={{ minWidth: 150 }}>API Key</span>
                <input
                  className="input"
                  type="password"
                  style={{ flex: 1 }}
                  value={settings.openai_api_key}
                  onChange={(e) => patch({ openai_api_key: e.target.value })}
                />
              </div>
            </>
          )}
        </div>
      )}

      {subTab === "hud" && (
        <div className="surface-card vstack" style={{ gap: 12 }}>
          <div className="hstack">
            <span className="muted" style={{ minWidth: 150 }}>{t("Анимация записи", "Animation Style")}</span>
            <select
              className="select"
              style={{ flex: 1 }}
              value={settings.hud_animation}
              onChange={(e) => patch({ hud_animation: e.target.value })}
            >
              <option value="classicBars">{t("Классические полоски", "Classic Bars")}</option>
              <option value="fluidWave">{t("Живая волна", "Fluid Wave")}</option>
              <option value="voiceOrb">{t("Сфера", "Voice Orb")}</option>
              <option value="pulseDots">{t("Пульсирующие точки", "Pulse Dots")}</option>
              <option value="spectrum">{t("Спектр", "Spectrum")}</option>
            </select>
          </div>
          <div className="hstack">
            <span className="muted" style={{ minWidth: 150 }}>{t("Позиция", "Position")}</span>
            <div className="segmented">
              <button
                className={settings.hud_position === "top" ? "active" : ""}
                onClick={() => patch({ hud_position: "top" })}
              >
                {t("Сверху", "Top")}
              </button>
              <button
                className={settings.hud_position === "bottom" ? "active" : ""}
                onClick={() => patch({ hud_position: "bottom" })}
              >
                {t("Снизу", "Bottom")}
              </button>
            </div>
          </div>
          <label className="switch">
            <input
              type="checkbox"
              checked={settings.show_recording_timer}
              onChange={(e) => patch({ show_recording_timer: e.target.checked })}
            />
            <span>{t("Показывать таймер записи", "Show Recording Timer")}</span>
          </label>
        </div>
      )}

      {subTab === "general" && (
        <div className="surface-card vstack" style={{ gap: 14 }}>
          <div className="hstack">
            <span className="muted" style={{ minWidth: 150 }}>{t("Язык интерфейса", "Interface Language")}</span>
            <div className="segmented">
              <button
                className={settings.ui_language === "ru" ? "active" : ""}
                onClick={() => patch({ ui_language: "ru" })}
              >
                Русский
              </button>
              <button
                className={settings.ui_language === "en" ? "active" : ""}
                onClick={() => patch({ ui_language: "en" })}
              >
                English
              </button>
            </div>
          </div>
          <label className="switch">
            <input
              type="checkbox"
              checked={settings.recording_sounds}
              onChange={(e) => patch({ recording_sounds: e.target.checked })}
            />
            <span>{t("Звуки начала и конца записи", "Recording Start / Stop Sounds")}</span>
          </label>
        </div>
      )}
    </div>
  );
}
