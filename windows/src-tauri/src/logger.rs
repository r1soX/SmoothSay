use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::{SystemTime, UNIX_EPOCH};

struct LoggerState {
    primary_path: PathBuf,
    secondary_path: Option<PathBuf>,
}

static LOGGER: OnceLock<Mutex<LoggerState>> = OnceLock::new();

pub fn init(data_dir: &Path) -> PathBuf {
    let logs_dir = data_dir.join("Logs");
    let _ = fs::create_dir_all(&logs_dir);
    let primary_path = logs_dir.join("smoothsay.log");

    // Also try writing alongside the executable (install dir) if writable (e.g. per-user install).
    let secondary_path = std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(|dir| dir.join("smoothsay.log")))
        .filter(|p| {
            OpenOptions::new()
                .create(true)
                .append(true)
                .open(p)
                .is_ok()
        });

    rotate_if_large(&primary_path);
    if let Some(ref sec) = secondary_path {
        rotate_if_large(sec);
    }

    let _ = LOGGER.set(Mutex::new(LoggerState {
        primary_path: primary_path.clone(),
        secondary_path,
    }));

    info(&format!("=== SmoothSay started (log: {}) ===", primary_path.display()));
    primary_path
}

pub fn log_path() -> Option<PathBuf> {
    LOGGER
        .get()
        .and_then(|m| m.lock().ok().map(|s| s.primary_path.clone()))
}

pub fn info(msg: &str) {
    write_line("INFO", msg);
}

pub fn error(msg: &str) {
    write_line("ERROR", msg);
}

fn write_line(level: &str, msg: &str) {
    let ts = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let line = format!("[{ts}] [{level}] {msg}\n");

    let Some(lock) = LOGGER.get() else {
        return;
    };
    if let Ok(state) = lock.lock() {
        append_to(&state.primary_path, &line);
        if let Some(ref sec) = state.secondary_path {
            append_to(sec, &line);
        }
    }
}

fn append_to(path: &Path, line: &str) {
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(path) {
        let _ = f.write_all(line.as_bytes());
    }
}

fn rotate_if_large(path: &Path) {
    if let Ok(meta) = fs::metadata(path) {
        if meta.len() > 2 * 1024 * 1024 {
            let backup = path.with_extension("log.old");
            let _ = fs::rename(path, backup);
        }
    }
}
