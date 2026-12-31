import { useCallback, useEffect, useState } from "react";
import {
  BookOpen,
  Cpu,
  FileAudio,
  LayoutDashboard,
  RefreshCw,
  Settings,
} from "lucide-react";
import { listen } from "@tauri-apps/api/event";
import {
  AppSettings,
  AppSnapshot,
  deleteModel,
  downloadModel,
  fetchAppSnapshot,
  installLocalAIRuntime,
  listMicrophones,
  onDictationCompleted,
  onDictationState,
  onDownloadProgress,
  saveSettings,
  startRecording,
  stopRecordingAndTranscribe,
} from "./lib/tauri";
import { OverviewView } from "./views/OverviewView";
import { FilesView } from "./views/FilesView";
import { HistoryDictionaryView } from "./views/HistoryDictionaryView";
import { ModelsView } from "./views/ModelsView";
import { SettingsView } from "./views/SettingsView";
import { UpdatesView } from "./views/UpdatesView";

type TabId = "overview" | "files" | "history" | "models" | "settings" | "updates";

export function App() {
  const [tab, setTab] = useState<TabId>("overview");
  const [snapshot, setSnapshot] = useState<AppSnapshot | null>(null);
  const [dictationState, setDictationState] = useState("idle");
  const [progressByModel, setProgressByModel] = useState<Record<string, number>>({});
  const [installingRuntime, setInstallingRuntime] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    try {
      const data = await fetchAppSnapshot();
      setSnapshot(data);
    } catch (err) {
      setError(String(err));
    }
  }, []);

  useEffect(() => {
    refresh();
    const unlisteners: Array<Promise<() => void>> = [
      onDownloadProgress(({ model_id, progress }) => {
        setProgressByModel((prev) => {
          if (progress >= 1) {
            const next = { ...prev };
            delete next[model_id];
            return next;
          }
          return { ...prev, [model_id]: progress };
        });
      }),
      onDictationState((state) => setDictationState(state)),
      onDictationCompleted(() => {
        setError(null);
        refresh();
      }),
      listen<string>("dictation-error", (e) => {
        setError(e.payload);
        setDictationState("idle");
      }),
    ];
    return () => {
      unlisteners.forEach((p) => p.then((fn) => fn()).catch(() => {}));
    };
  }, [refresh]);

  if (!snapshot) {
    return (
      <div className="detail-scroll" style={{ alignItems: "center", justifyContent: "center", height: "100%" }}>
        {error ? (
          <div className="surface-card vstack" style={{ maxWidth: 480, alignItems: "center", textAlign: "center" }}>
            <strong>Failed to initialize SmoothSay</strong>
            <span className="banner error selectable">{error}</span>
            <button
              className="btn primary"
              onClick={() => {
                setError(null);
                refresh();
              }}
            >
              Retry
            </button>
          </div>
        ) : (
          <span className="muted">Loading SmoothSay…</span>
        )}
      </div>
    );
  }

  const lang = snapshot.settings.ui_language;
  const t = (ru: string, en: string) => (lang === "ru" ? ru : en);
  const hasModel = snapshot.downloaded_model_ids.length > 0;

  async function handleUpdateSettings(next: AppSettings) {
    setSnapshot((prev) => (prev ? { ...prev, settings: next } : prev));
    try {
      await saveSettings(next);
    } catch (err) {
      setError(String(err));
    }
  }

  async function handleDownload(modelId: string) {
    setError(null);
    setProgressByModel((prev) => ({ ...prev, [modelId]: 0.01 }));
    try {
      await downloadModel(modelId);
      await refresh();
    } catch (err) {
      setError(String(err));
    } finally {
      setProgressByModel((prev) => {
        const next = { ...prev };
        delete next[modelId];
        return next;
      });
    }
  }

  async function handleInstallRuntime() {
    setError(null);
    setInstallingRuntime(true);
    try {
      await installLocalAIRuntime();
      await refresh();
    } catch (err) {
      setError(String(err));
    } finally {
      setInstallingRuntime(false);
    }
  }

  async function handleDeleteModel(modelId: string) {
    setError(null);
    try {
      await deleteModel(modelId);
      await refresh();
    } catch (err) {
      setError(String(err));
    }
  }

  async function handleToggleTestRecording() {
    setError(null);
    try {
      if (dictationState === "recording" || snapshot?.is_recording) {
        await stopRecordingAndTranscribe(false);
        await refresh();
      } else {
        await startRecording();
      }
    } catch (err) {
      setError(String(err));
      setDictationState("idle");
    }
  }

  const workspaceItems: { id: TabId; label: string; icon: React.ReactNode; dot?: string }[] = [
    {
      id: "overview",
      label: t("Обзор", "Overview"),
      icon: <LayoutDashboard size={15} />,
      dot: dictationState === "recording" ? "red" : undefined,
    },
    { id: "files", label: t("Файлы и встречи", "Files & Meetings"), icon: <FileAudio size={15} /> },
    { id: "history", label: t("История и словарь", "History & Dictionary"), icon: <BookOpen size={15} /> },
  ];

  const systemItems: { id: TabId; label: string; icon: React.ReactNode; dot?: string }[] = [
    {
      id: "models",
      label: t("Модели и ИИ", "Models & AI"),
      icon: <Cpu size={15} />,
      dot: !hasModel ? "orange" : undefined,
    },
    { id: "settings", label: t("Настройки", "Settings"), icon: <Settings size={15} /> },
    { id: "updates", label: t("Обновления", "Updates & About"), icon: <RefreshCw size={15} /> },
  ];

  return (
    <div className="app-shell">
      <aside className="sidebar">
        <div>
          <div className="sidebar-section-title">{t("Работа", "Workspace")}</div>
          <div className="sidebar-list">
            {workspaceItems.map((item) => (
              <button
                key={item.id}
                className={`sidebar-item ${tab === item.id ? "active" : ""}`}
                onClick={() => setTab(item.id)}
              >
                {item.icon}
                <span>{item.label}</span>
                <span className="spacer" />
                {item.dot && <span className={`status-dot ${item.dot}`} />}
              </button>
            ))}
          </div>
        </div>

        <div>
          <div className="sidebar-section-title">{t("Система", "System")}</div>
          <div className="sidebar-list">
            {systemItems.map((item) => (
              <button
                key={item.id}
                className={`sidebar-item ${tab === item.id ? "active" : ""}`}
                onClick={() => setTab(item.id)}
              >
                {item.icon}
                <span>{item.label}</span>
                <span className="spacer" />
                {item.dot && <span className={`status-dot ${item.dot}`} />}
              </button>
            ))}
          </div>
        </div>
      </aside>

      {tab === "overview" && (
        <OverviewView
          snapshot={snapshot}
          dictationState={dictationState}
          lastError={error}
          t={t}
          onToggleEnabled={(is_enabled) => handleUpdateSettings({ ...snapshot.settings, is_enabled })}
          onToggleTestRecording={handleToggleTestRecording}
          onOpenModels={() => setTab("models")}
          onOpenHistory={() => setTab("history")}
          onOpenFiles={() => setTab("files")}
        />
      )}

      {tab === "files" && (
        <FilesView
          hasModel={hasModel}
          settings={snapshot.settings}
          t={t}
          onUpdateSettings={handleUpdateSettings}
          onRefresh={refresh}
        />
      )}

      {tab === "history" && (
        <HistoryDictionaryView
          history={snapshot.history}
          dictionary={snapshot.dictionary}
          t={t}
          onRefresh={refresh}
        />
      )}

      {tab === "models" && (
        <ModelsView
          snapshot={snapshot}
          progressByModel={progressByModel}
          installingRuntime={installingRuntime}
          error={error}
          t={t}
          onDownload={handleDownload}
          onSelectSTT={(selected_model_id) => handleUpdateSettings({ ...snapshot.settings, selected_model_id })}
          onSelectLLM={(selected_llm_model_id) =>
            handleUpdateSettings({ ...snapshot.settings, selected_llm_model_id, ai_provider: "localLlama" })
          }
          onDelete={handleDeleteModel}
          onInstallRuntime={handleInstallRuntime}
        />
      )}

      {tab === "settings" && (
        <SettingsView
          settings={snapshot.settings}
          microphones={snapshot.microphones}
          localAIRuntimeInstalled={snapshot.local_ai_runtime_installed}
          downloadedLLMCount={snapshot.llm_models.filter((m) => snapshot.downloaded_model_ids.includes(m.id)).length}
          t={t}
          onUpdate={handleUpdateSettings}
          onRefreshMics={async () => {
            const mics = await listMicrophones();
            setSnapshot((prev) => (prev ? { ...prev, microphones: mics } : prev));
          }}
          onOpenModels={() => setTab("models")}
        />
      )}

      {tab === "updates" && (
        <UpdatesView
          version={snapshot.version}
          platform={snapshot.platform}
          dataDirPath={snapshot.data_dir_path}
          settings={snapshot.settings}
          t={t}
          onUpdateSettings={handleUpdateSettings}
        />
      )}
    </div>
  );
}
