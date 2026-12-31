import { CheckCircle2, Download, FolderOpen, Trash2 } from "lucide-react";
import { AppSnapshot, ModelDescriptor, revealModelsFolder } from "../lib/tauri";

interface Props {
  snapshot: AppSnapshot;
  progressByModel: Record<string, number>;
  error: string | null;
  t: (ru: string, en: string) => string;
  onDownload: (modelId: string) => void;
  onSelect: (modelId: string) => void;
  onDelete: (modelId: string) => void;
}

export function ModelsView({
  snapshot,
  progressByModel,
  error,
  t,
  onDownload,
  onSelect,
  onDelete,
}: Props) {
  const storageLabel =
    snapshot.total_storage_mb >= 1000
      ? `${(snapshot.total_storage_mb / 1000).toFixed(1)} ${t("ГБ", "GB")}`
      : `${snapshot.total_storage_mb} ${t("МБ", "MB")}`;

  function renderModelCard(model: ModelDescriptor) {
    const isDownloaded = snapshot.downloaded_model_ids.includes(model.id);
    const isActive = isDownloaded && snapshot.settings.selected_model_id === model.id;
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
              {!isActive && model.engine_kind !== "localLLM" && (
                <button className="btn primary" onClick={() => onSelect(model.id)}>
                  {t("Выбрать", "Use Model")}
                </button>
              )}
              <button className="btn danger" onClick={() => onDelete(model.id)}>
                <Trash2 size={13} />
                {t("Удалить", "Delete")}
              </button>
            </div>
          ) : (
            <button
              className="btn primary"
              disabled={model.engine_kind === "localLLM"}
              onClick={() => onDownload(model.id)}
            >
              <Download size={13} />
              {model.engine_kind === "localLLM" ? t("Через Ollama", "Via Ollama") : t("Скачать", "Download")}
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
                "Выберите баланс между скоростью на CPU и максимальной точностью.",
                "Choose your balance between CPU speed and maximum accuracy."
              )}
            </div>
          </div>
        </div>
        <div className="vstack">{snapshot.stt_models.map(renderModelCard)}</div>
      </div>

      <div>
        <div className="section-header">
          <div>
            <h3>{t("Локальный ИИ-редактор и перевод (Qwen / Ollama)", "Local AI Editor & Translation (Qwen / Ollama)")}</h3>
            <div className="caption">
              {t(
                "Подключите локальный Ollama (qwen2.5:3b) или OpenAI-совместимый API в Настройках → ИИ и перевод.",
                "Connect local Ollama (qwen2.5:3b) or any OpenAI-compatible API in Settings → AI & Translation."
              )}
            </div>
          </div>
        </div>
        <div className="vstack">{snapshot.llm_models.map(renderModelCard)}</div>
      </div>
    </div>
  );
}
