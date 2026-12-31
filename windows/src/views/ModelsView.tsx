import { CheckCircle2, Cpu, Download, FolderOpen, Trash2 } from "lucide-react";
import { AppSnapshot, ModelDescriptor, revealModelsFolder } from "../lib/tauri";

interface Props {
  snapshot: AppSnapshot;
  progressByModel: Record<string, number>;
  installingRuntime: boolean;
  error: string | null;
  t: (ru: string, en: string) => string;
  onDownload: (modelId: string) => void;
  onSelectSTT: (modelId: string) => void;
  onSelectLLM: (modelId: string) => void;
  onDelete: (modelId: string) => void;
  onInstallRuntime: () => void;
}

export function ModelsView({
  snapshot,
  progressByModel,
  installingRuntime,
  error,
  t,
  onDownload,
  onSelectSTT,
  onSelectLLM,
  onDelete,
  onInstallRuntime,
}: Props) {
  const storageLabel =
    snapshot.total_storage_mb >= 1000
      ? `${(snapshot.total_storage_mb / 1000).toFixed(1)} ${t("ГБ", "GB")}`
      : `${snapshot.total_storage_mb} ${t("МБ", "MB")}`;

  function renderModelCard(model: ModelDescriptor) {
    const isDownloaded = snapshot.downloaded_model_ids.includes(model.id);
    const isLLM = model.engine_kind === "localLLM";
    const isActive =
      isDownloaded &&
      (isLLM
        ? snapshot.settings.selected_llm_model_id === model.id
        : snapshot.settings.selected_model_id === model.id);
    const progress = progressByModel[model.id];
    const isDownloading = progress !== undefined;

    return (
      <div
        key={model.id}
        className={`surface-card vstack ${isActive ? "emerald-border" : ""}`}
        style={{ gap: 10 }}
      >
        <div className="hstack">
          <div className="vstack" style={{ gap: 4 }}>
            <div className="hstack" style={{ gap: 6, flexWrap: "wrap" }}>
              <strong>{model.display_name}</strong>
              {model.engine_kind === "tinyASR" && <span className="pill purple">TinyASR · CPU</span>}
              {model.engine_kind === "whisper" && <span className="pill neutral">whisper.cpp</span>}
              {model.is_recommended && <span className="pill blue">{t("Рекомендуется", "Recommended")}</span>}
              {isActive ? (
                <span className="pill emerald">
                  <CheckCircle2 size={11} />
                  {t("Активна", "Active")}
                </span>
              ) : isDownloaded ? (
                <span className="pill neutral">{t("Скачана", "Downloaded")}</span>
              ) : null}
            </div>
            <span className="caption">
              {model.summary} · ~{model.approximate_size_mb} {t("МБ", "MB")}
            </span>
          </div>

          <div className="spacer" />

          {isDownloading ? (
            <span className="caption tabular">{Math.round(progress * 100)}%</span>
          ) : isDownloaded ? (
            <div className="hstack" style={{ gap: 8 }}>
              {!isActive && (
                <button
                  className="btn primary"
                  onClick={() => (isLLM ? onSelectLLM(model.id) : onSelectSTT(model.id))}
                >
                  {t("Выбрать", "Use Model")}
                </button>
              )}
              <button className="btn danger" onClick={() => onDelete(model.id)}>
                <Trash2 size={13} />
                {t("Удалить", "Delete")}
              </button>
            </div>
          ) : (
            <button className="btn primary" onClick={() => onDownload(model.id)}>
              <Download size={13} />
              {t("Скачать", "Download")}
            </button>
          )}
        </div>

        {isDownloading && (
          <div className="hstack">
            <div className="progress-track">
              <div className="progress-fill" style={{ width: `${Math.round(progress * 100)}%` }} />
            </div>
          </div>
        )}
      </div>
    );
  }

  return (
    <div className="detail-scroll">
      <div className="hstack">
        <div>
          <h1 className="page-title">{t("Модели и ИИ", "Models & AI")}</h1>
          <div className="muted">
            {t(
              `100% локально на Windows x64 · На диске: ${storageLabel}`,
              `100% local on Windows x64 · On disk: ${storageLabel}`
            )}
          </div>
        </div>
        <div className="spacer" />
        <button className="btn" onClick={() => revealModelsFolder()}>
          <FolderOpen size={14} />
          {t("Показать в Проводнике", "Reveal in Explorer")}
        </button>
      </div>

      {error && <div className="banner error">{error}</div>}

      <div>
        <div className="section-header">
          <div>
            <h3>{t("Распознавание речи (STT)", "Speech Recognition (STT)")}</h3>
            <div className="caption">
              {t(
                "TinyASR работает нативно на CPU (~38 МБ); модели Whisper используют встроенный whisper-cli.exe.",
                "TinyASR runs natively on CPU (~38 MB); Whisper models use the built-in whisper-cli.exe runtime."
              )}
            </div>
          </div>
        </div>
        <div className="vstack">{snapshot.stt_models.map(renderModelCard)}</div>
      </div>

      <div>
        <div className="section-header">
          <div>
            <h3>{t("Встроенный локальный ИИ-редактор и перевод (Qwen2.5)", "Built-in Local AI Editor & Translation (Qwen2.5)")}</h3>
            <div className="caption">
              {t(
                "Работает полностью внутри SmoothSay через llama-server.exe — устанавливать Ollama вручную не нужно.",
                "Runs fully inside SmoothSay via llama-server.exe — no manual Ollama installation required."
              )}
            </div>
          </div>
        </div>

        <div className="surface-card hstack" style={{ marginBottom: 10 }}>
          <Cpu size={18} color={snapshot.local_ai_runtime_installed ? "var(--brand-emerald)" : "var(--accent-orange)"} />
          <div className="vstack" style={{ gap: 2 }}>
            <strong>
              {snapshot.local_ai_runtime_installed
                ? t("Движок llama-server.exe готов", "llama-server.exe runtime ready")
                : t("Встроенный движок ИИ (llama-server.exe)", "Built-in AI Runtime (llama-server.exe)")}
            </strong>
            <span className="caption">
              {snapshot.local_ai_runtime_installed
                ? t("Запускается автоматически в фоне при правке или переводе текста.", "Starts automatically in the background when polishing or translating text.")
                : t("Скачается автоматически при первом запуске или по кнопке справа.", "Downloads automatically on first use or via the button on the right.")}
            </span>
          </div>
          <div className="spacer" />
          {snapshot.local_ai_runtime_installed ? (
            <span className="pill emerald">{t("Установлен", "Installed")}</span>
          ) : (
            <button className="btn primary" disabled={installingRuntime} onClick={onInstallRuntime}>
              <Download size={13} />
              {installingRuntime ? t("Установка…", "Installing…") : t("Установить движок", "Install Runtime")}
            </button>
          )}
        </div>

        <div className="vstack">{snapshot.llm_models.map(renderModelCard)}</div>
      </div>
    </div>
  );
}
