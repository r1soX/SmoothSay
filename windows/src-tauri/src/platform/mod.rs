use smoothsay_core::domain::AppCategory;
use smoothsay_core::platform::PlatformAdapter;

#[cfg(target_os = "windows")]
mod win32 {
    use super::*;
    use std::path::Path;
    use windows::core::PWSTR;
    use windows::Win32::Foundation::CloseHandle;
    use windows::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
        PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};

    pub struct WindowsPlatformAdapter;

    impl PlatformAdapter for WindowsPlatformAdapter {
        fn platform_name(&self) -> &'static str {
            "windows-native"
        }

        fn active_app_category(&self) -> AppCategory {
            unsafe {
                let hwnd = GetForegroundWindow();
                if hwnd.0.is_null() {
                    return AppCategory::Other;
                }
                let mut pid: u32 = 0;
                GetWindowThreadProcessId(hwnd, Some(&mut pid));
                if pid == 0 {
                    return AppCategory::Other;
                }
                let Ok(handle) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else {
                    return AppCategory::Other;
                };
                let mut buf = [0u16; 260];
                let mut len = buf.len() as u32;
                let ok = QueryFullProcessImageNameW(
                    handle,
                    PROCESS_NAME_WIN32,
                    PWSTR(buf.as_mut_ptr()),
                    &mut len,
                )
                .is_ok();
                let _ = CloseHandle(handle);
                if !ok {
                    return AppCategory::Other;
                }
                let full_path = String::from_utf16_lossy(&buf[..len as usize]);
                let file_name = Path::new(&full_path)
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or("");
                AppCategory::from_process_name(file_name)
            }
        }

        fn read_selected_text(&self) -> Option<String> {
            // Milestone M2: Windows UI Automation (IUIAutomationTextPattern) + Ctrl+C fallback.
            None
        }

        fn inject_text(&self, _text: &str) -> Result<(), String> {
            // Milestone M1: Win32 Clipboard backup/restore + SendInput Ctrl+V.
            Ok(())
        }
    }
}

#[cfg(not(target_os = "windows"))]
struct StubPlatformAdapter;

#[cfg(not(target_os = "windows"))]
impl PlatformAdapter for StubPlatformAdapter {
    fn platform_name(&self) -> &'static str {
        "non-windows-stub"
    }

    fn active_app_category(&self) -> AppCategory {
        AppCategory::Other
    }

    fn read_selected_text(&self) -> Option<String> {
        None
    }

    fn inject_text(&self, _text: &str) -> Result<(), String> {
        Ok(())
    }
}

pub fn default_platform_adapter() -> Box<dyn PlatformAdapter> {
    #[cfg(target_os = "windows")]
    {
        Box::new(win32::WindowsPlatformAdapter)
    }
    #[cfg(not(target_os = "windows"))]
    {
        Box::new(StubPlatformAdapter)
    }
}
