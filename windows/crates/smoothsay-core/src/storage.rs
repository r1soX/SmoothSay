use crate::domain::{DictationHistoryEntry, DictionaryEntry};
use rusqlite::{params, Connection, Result};
use std::path::Path;
use uuid::Uuid;

pub struct Storage {
    conn: Connection,
}

impl Storage {
    pub fn open_in_memory() -> Result<Self> {
        let conn = Connection::open_in_memory()?;
        Self::initialize(conn)
    }

    pub fn open_file(path: &Path) -> Result<Self> {
        if let Some(parent) = path.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        let conn = Connection::open(path)?;
        Self::initialize(conn)
    }

    fn initialize(conn: Connection) -> Result<Self> {
        conn.execute_batch(
            "PRAGMA journal_mode = WAL;
             CREATE TABLE IF NOT EXISTS dictionary_entries (
                 id TEXT PRIMARY KEY,
                 spoken TEXT NOT NULL UNIQUE COLLATE NOCASE,
                 replacement TEXT NOT NULL
             );
             CREATE TABLE IF NOT EXISTS dictation_history (
                 id TEXT PRIMARY KEY,
                 created_at_epoch INTEGER NOT NULL,
                 raw_text TEXT NOT NULL,
                 final_text TEXT NOT NULL,
                 used_ai INTEGER NOT NULL,
                 engine_name TEXT NOT NULL,
                 app_name TEXT
             );",
        )?;
        Ok(Self { conn })
    }

    pub fn upsert_dictionary_entry(&self, spoken: &str, replacement: &str) -> Result<DictionaryEntry> {
        let id = Uuid::new_v4().to_string();
        self.conn.execute(
            "INSERT INTO dictionary_entries (id, spoken, replacement)
             VALUES (?1, ?2, ?3)
             ON CONFLICT(spoken) DO UPDATE SET replacement = excluded.replacement",
            params![id, spoken.trim(), replacement.trim()],
        )?;
        let stored_id: String = self.conn.query_row(
            "SELECT id FROM dictionary_entries WHERE spoken = ?1 COLLATE NOCASE",
            params![spoken.trim()],
            |row| row.get(0),
        )?;
        Ok(DictionaryEntry {
            id: stored_id,
            spoken: spoken.trim().to_string(),
            replacement: replacement.trim().to_string(),
        })
    }

    pub fn list_dictionary_entries(&self) -> Result<Vec<DictionaryEntry>> {
        let mut stmt = self
            .conn
            .prepare("SELECT id, spoken, replacement FROM dictionary_entries ORDER BY spoken ASC")?;
        let rows = stmt.query_map([], |row| {
            Ok(DictionaryEntry {
                id: row.get(0)?,
                spoken: row.get(1)?,
                replacement: row.get(2)?,
            })
        })?;
        rows.collect()
    }

    pub fn append_history(&self, entry: &DictationHistoryEntry) -> Result<()> {
        self.conn.execute(
            "INSERT INTO dictation_history (id, created_at_epoch, raw_text, final_text, used_ai, engine_name, app_name)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![
                entry.id,
                entry.created_at_epoch,
                entry.raw_text,
                entry.final_text,
                if entry.used_ai { 1 } else { 0 },
                entry.engine_name,
                entry.app_name
            ],
        )?;
        Ok(())
    }

    pub fn list_history(&self, limit: usize) -> Result<Vec<DictationHistoryEntry>> {
        let mut stmt = self.conn.prepare(
            "SELECT id, created_at_epoch, raw_text, final_text, used_ai, engine_name, app_name
             FROM dictation_history ORDER BY created_at_epoch DESC LIMIT ?1",
        )?;
        let rows = stmt.query_map(params![limit as i64], |row| {
            Ok(DictationHistoryEntry {
                id: row.get(0)?,
                created_at_epoch: row.get(1)?,
                raw_text: row.get(2)?,
                final_text: row.get(3)?,
                used_ai: row.get::<_, i64>(4)? != 0,
                engine_name: row.get(5)?,
                app_name: row.get(6)?,
            })
        })?;
        rows.collect()
    }

    pub fn delete_dictionary_entry(&self, id: &str) -> Result<()> {
        self.conn.execute("DELETE FROM dictionary_entries WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn delete_history_entry(&self, id: &str) -> Result<()> {
        self.conn.execute("DELETE FROM dictation_history WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn clear_history(&self) -> Result<()> {
        self.conn.execute("DELETE FROM dictation_history", [])?;
        Ok(())
    }
}
