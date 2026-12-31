import { useState } from "react";
import { BookOpen, Copy, Plus, Search, Trash2 } from "lucide-react";
import {
  clearHistory,
  copyToClipboard,
  deleteDictionaryEntry,
  deleteHistoryEntry,
  DictationHistoryEntry,
  DictionaryEntry,
  upsertDictionaryEntry,
} from "../lib/tauri";

interface Props {
  history: DictationHistoryEntry[];
  dictionary: DictionaryEntry[];
  t: (ru: string, en: string) => string;
  onRefresh: () => void;
}

export function HistoryDictionaryView({ history, dictionary, t, onRefresh }: Props) {
  const [subTab, setSubTab] = useState<"history" | "dictionary">("history");
  const [query, setQuery] = useState("");
  const [spoken, setSpoken] = useState("");
  const [replacement, setReplacement] = useState("");

  const q = query.trim().toLowerCase();
  const filteredHistory = q
    ? history.filter(
        (h) => h.final_text.toLowerCase().includes(q) || h.raw_text.toLowerCase().includes(q)
      )
    : history;
  const filteredDict = q
    ? dictionary.filter(
        (d) => d.spoken.toLowerCase().includes(q) || d.replacement.toLowerCase().includes(q)
      )
    : dictionary;

  async function handleAddEntry(e: React.FormEvent) {
    e.preventDefault();
    if (!spoken.trim() || !replacement.trim()) return;
    await upsertDictionaryEntry(spoken.trim(), replacement.trim());
    setSpoken("");
    setReplacement("");
    onRefresh();
  }

  return (
    <div className="detail-scroll">
      <div className="hstack">
        <h1 className="page-title">{t("История и словарь", "History & Dictionary")}</h1>
        <div className="spacer" />
        <div className="segmented">
          <button className={subTab === "history" ? "active" : ""} onClick={() => setSubTab("history")}>
            {t("История", "History")} ({history.length})
          </button>
          <button className={subTab === "dictionary" ? "active" : ""} onClick={() => setSubTab("dictionary")}>
            {t("Словарь", "Dictionary")} ({dictionary.length})
          </button>
        </div>
      </div>

      <div className="hstack">
        <div className="hstack" style={{ flex: 1, position: "relative" }}>
          <Search size={14} color="var(--text-secondary)" />
          <input
            className="input"
            style={{ flex: 1 }}
            placeholder={t("Поиск по истории и словарю…", "Search history and dictionary…")}
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        </div>
        {subTab === "history" && history.length > 0 && (
          <button
            className="btn danger"
            onClick={async () => {
              await clearHistory();
              onRefresh();
            }}
          >
            <Trash2 size={13} />
            {t("Очистить", "Clear All")}
          </button>
        )}
      </div>

      {subTab === "history" ? (
        filteredHistory.length === 0 ? (
          <div className="surface-card muted" style={{ textAlign: "center", padding: 32 }}>
            {t("История диктовок пока пуста.", "No dictations recorded yet.")}
          </div>
        ) : (
          <div className="vstack">
            {filteredHistory.map((item) => (
              <div key={item.id} className="surface-card vstack" style={{ gap: 8 }}>
                <div className="hstack">
                  <span className="pill purple">{item.engine_name}</span>
                  {item.used_ai && <span className="pill emerald">AI</span>}
                  <span className="caption tabular">
                    {new Date(item.created_at_epoch * 1000).toLocaleString()}
                  </span>
                  <div className="spacer" />
                  <button className="btn" onClick={() => copyToClipboard(item.final_text)}>
                    <Copy size={13} />
                  </button>
                  <button
                    className="btn danger"
                    onClick={async () => {
                      await deleteHistoryEntry(item.id);
                      onRefresh();
                    }}
                  >
                    <Trash2 size={13} />
                  </button>
                </div>
                <div className="selectable">{item.final_text}</div>
              </div>
            ))}
          </div>
        )
      ) : (
        <div className="vstack">
          <form className="surface-card hstack" onSubmit={handleAddEntry}>
            <BookOpen size={15} color="var(--brand-emerald)" />
            <input
              className="input"
              style={{ flex: 1 }}
              placeholder={t("Как звучит (напр. моя почта)", "Spoken phrase (e.g. my email)")}
              value={spoken}
              onChange={(e) => setSpoken(e.target.value)}
            />
            <span className="muted">→</span>
            <input
              className="input"
              style={{ flex: 1 }}
              placeholder={t("Замена (напр. name@domain.com)", "Replacement (e.g. name@domain.com)")}
              value={replacement}
              onChange={(e) => setReplacement(e.target.value)}
            />
            <button className="btn primary" type="submit">
              <Plus size={14} />
              {t("Добавить", "Add")}
            </button>
          </form>

          {filteredDict.length === 0 ? (
            <div className="surface-card muted" style={{ textAlign: "center", padding: 28 }}>
              {t("Словарь пуст. Добавьте термины или голосовые сниппеты выше.", "Dictionary is empty. Add terms or voice snippets above.")}
            </div>
          ) : (
            <div className="surface-card vstack">
              {filteredDict.map((entry) => (
                <div key={entry.id} className="inset-row">
                  <div className="hstack">
                    <strong>{entry.spoken}</strong>
                    <span className="muted">→</span>
                    <span className="selectable">{entry.replacement}</span>
                  </div>
                  <button
                    className="btn danger"
                    onClick={async () => {
                      await deleteDictionaryEntry(entry.id);
                      onRefresh();
                    }}
                  >
                    <Trash2 size={13} />
                  </button>
                </div>
              ))}
            </div>
          )}
        </div>
      )}
    </div>
  );
}
