use crate::domain::AppCategory;

/// Abstraction over Windows-specific APIs (`WH_KEYBOARD_LL`, `WASAPI`, `UI Automation`, `SendInput`)
/// so the core pipeline can be unit-tested on any OS.
pub trait PlatformAdapter: Send + Sync {
    fn platform_name(&self) -> &'static str;
    fn active_app_category(&self) -> AppCategory;
    fn read_selected_text(&self) -> Option<String>;
    fn inject_text(&self, text: &str) -> Result<(), String>;
}
