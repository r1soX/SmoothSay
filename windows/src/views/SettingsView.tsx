import { useEffect, useState } from "react";
import { Eye, FileText, Keyboard, RefreshCw } from "lucide-react";
import { AppSettings, openLogFile, previewHud } from "../lib/tauri";
import { HUDCapsule } from "../components/HUDCapsule";

type SubTab = "dictation" | "ai" | "hud" | "general";

interface Props {
  settings: AppSettings;
  microphones: string[];
  localAIRuntimeInstalled: boolean;
  downloadedLLMCount: number;
  t: (ru: string, en: string) => string;
  onUpdate: (next: AppSettings) => void;
  onRefreshMics: () => void;
  onOpenModels: () => void;
}

function mapKeyboardEventToWinVK(e: KeyboardEvent): { vk: number; label: string } | null {
  const code = e.code;
  if (code === "AltRight") return { vk: 0xa5, label: "Right Alt" };
  if (code === "AltLeft") return { vk: 0xa4, label: "Left Alt" };
  if (code === "ControlRight") return { vk: 0xa3, label: "Right Ctrl" };
  if (code === "ControlLeft") return { vk: 0xa2, label: "Left Ctrl" };
  if (code === "ShiftRight") return { vk: 0xa1, label: "Right Shift" };
  if (code === "ShiftLeft") return { vk: 0xa0, label: "Left Shift" };
  if (code === "CapsLock") return { vk: 0x14, label: "Caps Lock" };
  if (code === "Insert") return { vk: 0x2d, label: "Insert" };
  if (code === "Pause") return { vk: 0x13, label: "Pause" };
  if (code === "ScrollLock") return { vk: 0x91, label: "Scroll Lock" };
  if (code === "Backquote") return { vk: 0xc0, label: "` / ~" };
  const fMatch = /^F([1-9]|1[0-2])$/.exec(code);
  if (fMatch) {
    const n = Number(fMatch[1]);
    return { vk: 0x6f + n, label: `F${n}` };
  }
  if (e.keyCode >= 0x20 && e.keyCode <= 0xde) {
    return { vk: e.keyCode, label: e.key.length === 1 ? e.key.toUpperCase() : code };
  }
  return null;
}

export function SettingsView({
  settings,
  microphones,
  localAIRuntimeInstalled,
  downloadedLLMCount,
  t,
  onUpdate,
  onRefreshMics,
  onOpenModels,
}: Props) {
  const [subTab, setSubTab] = useState<SubTab>("dictation");
  const [isRecordingKey, setIsRecordingKey] = useState(false);
  const [previewLevel, setPreviewLevel] = useState(0.15);

  const patch = (partial: Partial<AppSettings>) => onUpdate({ ...settings, ...partial });

  useEffect(() => {
    if (subTab !== "hud") return;
    let tick = 0;
    const id = window.setInterval(() => {
      tick += 1;
      const burst = Math.sin(tick * 0.35) > -0.25 ? 0.35 + 0.55 * Math.abs(Math.sin(tick * 0.9)) : 0.04;
      setPreviewLevel(burst);
    }, 65);
    return () => window.clearInterval(id);
  }, [subTab]);

  useEffect(() => {
    if (!isRecordingKey) return;
    const onKeyDown = (e: KeyboardEvent) => {
      e.preventDefault();
      e.stopPropagation();
      if (e.code === "Escape") {
        setIsRecordingKey(false);
        return;
      }
      const mapped = mapKeyboardEventToWinVK(e);
      if (mapped) {
        patch({ hotkey_trigger: "custom", hotkey_vk: mapped.vk, hotkey_label: mapped.label });
        setIsRecordingKey(false);
      }
    };
    const onMouseDown = (e: MouseEvent) => {
      if (e.button === 1 || e.button === 3 || e.button === 4) {
        e.preventDefault();
        e.stopPropagation();
        const vk = e.button === 1 ? 0x04 : e.button === 3 ? 0x05 : 0x06;
        const label = e.button === 1 ? "Middle Mouse" : e.button === 3 ? "Mouse 4" : "Mouse 5";
        patch({ hotkey_trigger: "custom", hotkey_vk: vk, hotkey_label: label });
        setIsRecordingKey(false);
      }
    };
    window.addEventListener("keydown", onKeyDown, true);
    window.addEventListener("mousedown", onMouseDown, true);
    return () => {
      window.removeEventListener("keydown", onKeyDown, true);
      window.removeEventListener("mousedown", onMouseDown, true);
    };
  });

  const displayHotkey =
    settings.hotkey_trigger === "custom" && settings.hotkey_label
      ? settings.hotkey_label
      : settings.hotkey_trigger === "leftAlt"
      ? "Left Alt"
      : settings.hotkey_trigger === "f9"
      ? "F9"
      : settings.hotkey_trigger === "mouse4"
      ? "Mouse 4"
      : settings.hotkey_trigger === "mouse5"
      ? "Mouse 5"
      : settings.hotkey_trigger === "mouseMiddle"
      ? "Middle Mouse"
      : "Right Alt";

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
              <span className="keycap">{displayHotkey}</span>
            </div>

            <div className="hstack">
              <span className="muted" style={{ minWidth: 140 }}>{t("Быстрый выбор", "Preset")}</span>
              <select
                className="select"
                style={{ flex: 1 }}
                value={settings.hotkey_trigger}
                onChange={(e) => {
                  const v = e.target.value;
                  if (v === "rightAlt") patch({ hotkey_trigger: v, hotkey_vk: 0xa5, hotkey_label: "Right Alt" });
                  else if (v === "leftAlt") patch({ hotkey_trigger: v, hotkey_vk: 0xa4, hotkey_label: "Left Alt" });
                  else if (v === "f9") patch({ hotkey_trigger: v, hotkey_vk: 0x78, hotkey_label: "F9" });
                  else if (v === "mouse4") patch({ hotkey_trigger: v, hotkey_vk: 0x05, hotkey_label: "Mouse 4" });
                  else if (v === "mouse5") patch({ hotkey_trigger: v, hotkey_vk: 0x06, hotkey_label: "Mouse 5" });
                  else if (v === "mouseMiddle") patch({ hotkey_trigger: v, hotkey_vk: 0x04, hotkey_label: "Middle Mouse" });
                  else setIsRecordingKey(true);
                }}
              >
                <option value="rightAlt">{t("Правый Alt — по умолчанию", "Right Alt — Default")}</option>
                <option value="leftAlt">{t("Левый Alt", "Left Alt")}</option>
                <option value="f9">F9</option>
                <option value="mouse4">{t("Боковая кнопка мыши (Mouse 4)", "Side Mouse Button (Mouse 4)")}</option>
                <option value="mouse5">{t("Боковая кнопка мыши (Mouse 5)", "Side Mouse Button (Mouse 5)")}</option>
                <option value="mouseMiddle">{t("Средняя кнопка мыши (Колесо)", "Middle Mouse Button")}</option>
                <option value="custom">
                  {t(`Своя клавиша (${displayHotkey})`, `Custom Key (${displayHotkey})`)}
                </option>
              </select>
            </div>

            <div className="inset-row">
              <div>
                <div style={{ fontWeight: 600 }}>{t("Назначить клавишу или кнопку мыши", "Record Custom Key or Mouse Button")}</div>
                <div className="caption">
                  {isRecordingKey
                    ? t("Нажмите клавишу или боковую/среднюю кнопку мыши (Esc — отмена)", "Press any key or side/middle mouse button (Esc to cancel)")
                    : t("Поддерживаются любые клавиши клавиатуры, Mouse 4, Mouse 5 и колесо мыши.", "Supports any keyboard key plus Mouse 4, Mouse 5, and Middle Mouse.")}
                </div>
              </div>
              <button
                className={`btn ${isRecordingKey ? "danger" : "primary"}`}
                onClick={() => setIsRecordingKey((v) => !v)}
              >
                <Keyboard size={14} />
                {isRecordingKey ? t("Нажмите клавишу…", "Press a key…") : t("Записать клавишу", "Record Key")}
              </button>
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
                <option value="auto">{t("Автоопределение (RU / EN / UK)", "Auto-detect (RU / EN / UK)")}</option>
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
        <div className="vstack" style={{ gap: 16 }}>
          <div className="surface-card vstack" style={{ gap: 12 }}>
            <h3 style={{ margin: 0, fontSize: 14.5 }}>{t("Локальный ИИ-редактор", "Local AI Editor")}</h3>

            <div className="hstack">
              <span className="muted" style={{ minWidth: 155 }}>{t("Режим после диктовки", "Post-Dictation Mode")}</span>
              <select
                className="select"
                style={{ flex: 1 }}
                value={settings.ai_mode}
                onChange={(e) => patch({ ai_mode: e.target.value as AppSettings["ai_mode"] })}
              >
                <option value="askInHUD">{t("Спрашивать в HUD (1 Как есть · 2 ИИ · 3 Перевод)", "Ask in HUD (1 As is · 2 AI · 3 Translate)")}</option>
                <option value="autoAI">{t("Автоматически улучшать ИИ", "Auto-Polish with AI")}</option>
                <option value="rawOnly">{t("Только распознавание (без ИИ)", "Raw Speech Only (No AI)")}</option>
              </select>
            </div>

            <div className="hstack">
              <span className="muted" style={{ minWidth: 155 }}>{t("Провайдер ИИ", "AI Provider")}</span>
              <select
                className="select"
                style={{ flex: 1 }}
                value={settings.ai_provider}
                onChange={(e) => patch({ ai_provider: e.target.value })}
              >
                <option value="localLlama">{t("Встроенный локальный ИИ (Qwen2.5)", "Built-in Local AI (Qwen2.5)")}</option>
                <option value="disabled">{t("Выключен", "Disabled")}</option>
                <option value="ollama">Ollama (127.0.0.1)</option>
                <option value="openai">OpenAI-Compatible API</option>
              </select>
            </div>

            {settings.ai_provider === "localLlama" && (
              <div className="inset-row">
                <div>
                  <div style={{ fontWeight: 600 }}>
                    {localAIRuntimeInstalled && downloadedLLMCount > 0
                      ? t("Локальный ИИ-редактор готов (llama-server + Qwen2.5)", "Local AI Editor Ready (llama-server + Qwen2.5)")
                      : t("Нужно скачать модель Qwen2.5 и движок llama-server", "Download Qwen2.5 model & llama-server runtime")}
                  </div>
                  <div className="caption">
                    {t(
                      "Работает 100% офлайн внутри SmoothSay — без установки сторонних программ.",
                      "Runs 100% offline inside SmoothSay — no external apps required."
                    )}
                  </div>
                </div>
                <button className="btn primary" onClick={onOpenModels}>
                  {t("Модели и ИИ →", "Models & AI →")}
                </button>
              </div>
            )}

            <div className="hstack">
              <span className="muted" style={{ minWidth: 155 }}>{t("Стиль текста", "Writing Style")}</span>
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
              <span className="muted" style={{ minWidth: 155 }}>{t("Автоперевод речи", "Auto Translation")}</span>
              <select
                className="select"
                style={{ flex: 1 }}
                value={settings.translation_mode}
                onChange={(e) => patch({ translation_mode: e.target.value as AppSettings["translation_mode"] })}
              >
                <option value="disabled">{t("Выключен (перевод по кнопке 3 в HUD)", "Disabled (on-demand via key 3 in HUD)")}</option>
                <option value="toEnglish">{t("Автоматически переводить в English", "Auto-translate to English")}</option>
                <option value="toRussian">{t("Автоматически переводить в Русский", "Auto-translate to Russian")}</option>
              </select>
            </div>

            {settings.ai_provider === "ollama" && (
              <>
                <div className="divider" />
                <div className="hstack">
                  <span className="muted" style={{ minWidth: 155 }}>Ollama URL</span>
                  <input className="input" style={{ flex: 1 }} value={settings.ollama_base_url} onChange={(e) => patch({ ollama_base_url: e.target.value })} />
                </div>
                <div className="hstack">
                  <span className="muted" style={{ minWidth: 155 }}>{t("Модель", "Model")}</span>
                  <input className="input" style={{ flex: 1 }} value={settings.ollama_model} onChange={(e) => patch({ ollama_model: e.target.value })} />
                </div>
              </>
            )}

            {settings.ai_provider === "openai" && (
              <>
                <div className="divider" />
                <div className="hstack">
                  <span className="muted" style={{ minWidth: 155 }}>Base URL</span>
                  <input className="input" style={{ flex: 1 }} value={settings.openai_base_url} onChange={(e) => patch({ openai_base_url: e.target.value })} />
                </div>
                <div className="hstack">
                  <span className="muted" style={{ minWidth: 155 }}>{t("Модель", "Model")}</span>
                  <input className="input" style={{ flex: 1 }} value={settings.openai_model} onChange={(e) => patch({ openai_model: e.target.value })} />
                </div>
                <div className="hstack">
                  <span className="muted" style={{ minWidth: 155 }}>API Key</span>
                  <input className="input" type="password" style={{ flex: 1 }} value={settings.openai_api_key} onChange={(e) => patch({ openai_api_key: e.target.value })} />
                </div>
              </>
            )}
          </div>
        </div>
      )}

      {subTab === "hud" && (
        <div className="surface-card vstack" style={{ gap: 14 }}>
          <div className="section-header" style={{ marginBottom: 0 }}>
            <div>
              <h3>{t("Внешний вид HUD", "HUD Appearance")}</h3>
              <div className="caption">
                {t("Компактная стеклянная капсула поверх окон во время записи.", "Compact frosted-glass capsule over your windows while recording.")}
              </div>
            </div>
            <button className="btn primary" onClick={() => previewHud()}>
              <Eye size={14} />
              {t("Проверить на экране", "Test on Screen")}
            </button>
          </div>

          <div className="hud-preview-backdrop">
            <HUDCapsule
              state="recording"
              animation={settings.hud_animation}
              showTimer={settings.show_recording_timer}
              elapsedSeconds={12}
              audioLevel={previewLevel}
              uiLanguage={settings.ui_language}
            />
          </div>

          <div className="hstack">
            <span className="muted" style={{ minWidth: 155 }}>{t("Анимация записи", "Animation Style")}</span>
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
            <span className="muted" style={{ minWidth: 155 }}>{t("Позиция на экране", "Screen Position")}</span>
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
        <div className="vstack" style={{ gap: 16 }}>
          <div className="surface-card vstack" style={{ gap: 12 }}>
            <h3 style={{ margin: 0, fontSize: 14.5 }}>{t("Язык интерфейса", "Interface Language")}</h3>
            <div className="hstack">
              <span className="muted" style={{ minWidth: 155 }}>{t("Язык меню и HUD", "App & HUD Language")}</span>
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
          </div>

          <div className="surface-card vstack" style={{ gap: 14 }}>
            <h3 style={{ margin: 0, fontSize: 14.5 }}>{t("Система и поведение", "System & Behavior")}</h3>

            <label className="switch">
              <input
                type="checkbox"
                checked={settings.launch_at_login}
                onChange={(e) => patch({ launch_at_login: e.target.checked })}
              />
              <span>{t("Запуск при входе в систему (Windows автозагрузка)", "Launch at Login (Windows Startup)")}</span>
            </label>

            <label className="switch">
              <input
                type="checkbox"
                checked={settings.recording_sounds}
                onChange={(e) => patch({ recording_sounds: e.target.checked })}
              />
              <span>{t("Включить звуки начала и конца записи", "Play Recording Start / Stop Sounds")}</span>
            </label>

            <div className="divider" />

            <div className="inset-row">
              <div>
                <div style={{ fontWeight: 600 }}>{t("Диагностический лог-файл", "Diagnostic Log File")}</div>
                <div className="caption">smoothsay.log</div>
              </div>
              <button className="btn" onClick={() => openLogFile()}>
                <FileText size={13} />
                {t("Открыть лог", "Open Log")}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
