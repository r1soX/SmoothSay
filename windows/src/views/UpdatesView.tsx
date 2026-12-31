import { useEffect, useState } from "react";
import { ExternalLink, FileText, Heart, RefreshCw, ShieldCheck, Sparkles } from "lucide-react";
import {
  AppSettings,
  checkForUpdates,
  openExternalUrl,
  openLogFile,
  RemoteReleaseItem,
} from "../lib/tauri";

interface Props {
  version: string;
  platform: string;
  dataDirPath: string;
  settings: AppSettings;
  t: (ru: string, en: string) => string;
  onUpdateSettings: (next: AppSettings) => void;
}

export function UpdatesView({ version, platform, dataDirPath, settings, t, onUpdateSettings }: Props) {
  const [releases, setReleases] = useState<RemoteReleaseItem[]>([]);
  const [checking, setChecking] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function runCheck() {
    setChecking(true);
    setError(null);
    try {
      const items = await checkForUpdates(settings.ui_language);
      setReleases(items.slice(0, 6));
    } catch (err) {
      setError(String(err));
    } finally {
      setChecking(false);
    }
  }

  useEffect(() => {
    if (settings.auto_check_updates) {
      runCheck();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [settings.ui_language]);

  const latestVersion = releases[0]?.version;
  const hasUpdate = latestVersion && version !== "0.0.0" && latestVersion !== version;

  return (
    <div className="detail-scroll">
      <div className="hstack">
        <h1 className="page-title">{t("Обновления и о программе", "Updates & About")}</h1>
        <div className="spacer" />
        <button className="btn primary" disabled={checking} onClick={runCheck}>
          <RefreshCw size={13} />
          {checking ? t("Проверка…", "Checking…") : t("Проверить обновления", "Check for Updates")}
        </button>
      </div>

      {error && <div className="banner error">{error}</div>}
      {hasUpdate && (
        <div className="banner ready">
          <span>
            {t(`Доступна новая версия SmoothSay v${latestVersion}!`, `New SmoothSay v${latestVersion} is available!`)}
          </span>
          <div className="spacer" />
          <button
            className="btn primary"
            onClick={() => openExternalUrl("https://github.com/r1soX/SmoothSay/releases/latest")}
          >
            <ExternalLink size={13} />
            {t("Скачать релиз", "Download Release")}
          </button>
        </div>
      )}

      {/* Auto-check updates card */}
      <div className="surface-card hstack">
        <div className="hero-emblem ready">
          <Sparkles size={22} />
        </div>
        <div className="vstack" style={{ gap: 2 }}>
          <strong>SmoothSay {version === "0.0.0" ? "dev" : `v${version}`}</strong>
          <span className="muted">
            {latestVersion
              ? t(`Последний релиз: v${latestVersion} · ${platform}`, `Latest release: v${latestVersion} · ${platform}`)
              : platform}
          </span>
        </div>
        <div className="spacer" />
        <label className="switch">
          <input
            type="checkbox"
            checked={settings.auto_check_updates}
            onChange={(e) => onUpdateSettings({ ...settings, auto_check_updates: e.target.checked })}
          />
          <span>{t("Проверять автоматически", "Auto-check updates")}</span>
        </label>
      </div>

      {/* Live Changelog from releases.json / releases.en.json */}
      <div className="surface-card vstack" style={{ gap: 10 }}>
        <h3 style={{ margin: 0, fontSize: 14.5 }}>{t("История версий (Changelog)", "Version History (Changelog)")}</h3>
        {releases.length === 0 ? (
          <div className="muted">
            {checking
              ? t("Загружаем историю изменений…", "Loading release notes…")
              : t("Нажмите «Проверить обновления», чтобы загрузить актуальный список изменений.", "Click Check for Updates to load the latest release notes.")}
          </div>
        ) : (
          releases.map((rel) => (
            <div key={rel.version} className="inset-row" style={{ flexDirection: "column", alignItems: "flex-start", gap: 6 }}>
              <div className="hstack" style={{ width: "100%" }}>
                <strong>v{rel.version}</strong>
                <span className="caption tabular">{rel.date}</span>
              </div>
              <div className="muted selectable" style={{ whiteSpace: "pre-wrap", fontSize: 12.5 }}>
                {rel.notes_markdown || rel.notes || t("Подробности на GitHub Releases.", "See GitHub Releases for details.")}
              </div>
            </div>
          ))
        )}
      </div>

      {/* About SmoothSay Card */}
      <div className="surface-card vstack" style={{ gap: 12 }}>
        <div className="hstack">
          <ShieldCheck size={18} color="var(--brand-emerald)" />
          <h3 style={{ margin: 0, fontSize: 14.5 }}>{t("О программе SmoothSay", "About SmoothSay")}</h3>
        </div>
        <p className="muted" style={{ margin: 0 }}>
          {t(
            "SmoothSay — открытое офлайн-приложение для диктовки, голосового редактирования и расшифровки созвонов на macOS и Windows x64. Ноль облака, ноль подписок, лицензия MIT.",
            "SmoothSay is an open-source 100% offline voice dictation, Voice Command Mode, and meeting transcription workspace for macOS and Windows x64. Zero cloud, zero subscriptions, MIT License."
          )}
        </p>
        <div className="caption selectable">
          {t("Автор:", "Author:")} r1soX · {t("Папка данных:", "Data folder:")} {dataDirPath}
        </div>
        <div className="hstack" style={{ flexWrap: "wrap" }}>
          <button className="btn" onClick={() => openExternalUrl("https://github.com/r1soX/SmoothSay")}>
            <ExternalLink size={13} /> GitHub
          </button>
          <button className="btn" onClick={() => openExternalUrl("https://r1sox.github.io/SmoothSay/")}>
            <ExternalLink size={13} /> {t("Сайт", "Website")}
          </button>
          <button className="btn" onClick={() => openExternalUrl("https://boosty.to/r1soX")}>
            <Heart size={13} color="#f97316" /> {t("Поддержать на Boosty", "Support on Boosty")}
          </button>
          <button className="btn" onClick={() => openLogFile()}>
            <FileText size={13} /> {t("Открыть лог-файл", "Open Log File")}
          </button>
        </div>
      </div>
    </div>
  );
}
