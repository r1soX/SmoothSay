use smoothsay_core::domain::AppCategory;
use smoothsay_core::platform::PlatformAdapter;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HotkeyEvent {
    Pressed,
    Released,
}

#[cfg(target_os = "windows")]
mod win32 {
    use super::*;
    use std::path::Path;
    use std::sync::OnceLock;
    use std::time::Duration;
    use windows::core::PWSTR;
    use windows::Win32::Foundation::{CloseHandle, LPARAM, LRESULT, WPARAM};
    use windows::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
        PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYEVENTF_KEYUP, VIRTUAL_KEY,
        VK_CONTROL, VK_F9, VK_LMENU, VK_RMENU, VK_V,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        CallNextHookEx, DispatchMessageW, GetForegroundWindow, GetMessageW,
        GetWindowThreadProcessId, SetWindowsHookExW, TranslateMessage, KBDLLHOOKSTRUCT, MSG,
        WH_KEYBOARD_LL, WM_KEYDOWN, WM_KEYUP, WM_SYSKEYDOWN, WM_SYSKEYUP,
    };

    static TARGET_VK: AtomicU32 = AtomicU32::new(VK_RMENU.0 as u32);
    static KEY_IS_DOWN: AtomicBool = AtomicBool::new(false);
    static HOTKEY_CALLBACK: OnceLock<Arc<dyn Fn(HotkeyEvent) + Send + Sync>> = OnceLock::new();

    pub fn set_hotkey_trigger_vk(trigger: &str, custom_vk: u32) {
        let vk = match trigger {
            "leftAlt" => VK_LMENU.0 as u32,
            "f9" => VK_F9.0 as u32,
            "custom" if custom_vk > 0 => custom_vk,
            _ => VK_RMENU.0 as u32,
        };
        TARGET_VK.store(vk, Ordering::SeqCst);
    }

    pub fn start_global_hotkey_listener(on_event: Arc<dyn Fn(HotkeyEvent) + Send + Sync>) {
        let _ = HOTKEY_CALLBACK.set(on_event);
        std::thread::spawn(|| unsafe {
            let hook = SetWindowsHookExW(WH_KEYBOARD_LL, Some(low_level_keyboard_proc), None, 0);
            if hook.is_err() {
                return;
            }
            let mut msg = MSG::default();
            while GetMessageW(&mut msg, None, 0, 0).as_bool() {
                let _ = TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        });
    }

    unsafe extern "system" fn low_level_keyboard_proc(
        code: i32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        if code >= 0 {
            let kb = &*(lparam.0 as *const KBDLLHOOKSTRUCT);
            let target = TARGET_VK.load(Ordering::Relaxed);
            if kb.vkCode == target {
                let msg = wparam.0 as u32;
                if msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN {
                    if !KEY_IS_DOWN.swap(true, Ordering::SeqCst) {
                        if let Some(cb) = HOTKEY_CALLBACK.get() {
                            cb(HotkeyEvent::Pressed);
                        }
                    }
                } else if msg == WM_KEYUP || msg == WM_SYSKEYUP {
                    if KEY_IS_DOWN.swap(false, Ordering::SeqCst) {
                        if let Some(cb) = HOTKEY_CALLBACK.get() {
                            cb(HotkeyEvent::Released);
                        }
                    }
                }
            }
        }
        CallNextHookEx(None, code, wparam, lparam)
    }

    pub struct WindowsPlatformAdapter;

    impl PlatformAdapter for WindowsPlatformAdapter {
        fn platform_name(&self) -> &'static str {
            "windows-x64"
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
            None
        }

        fn inject_text(&self, text: &str) -> Result<(), String> {
            let mut clipboard = arboard::Clipboard::new().map_err(|e| format!("Clipboard error: {e}"))?;
            let previous = clipboard.get_text().ok();
            clipboard
                .set_text(text.to_string())
                .map_err(|e| format!("Clipboard set failed: {e}"))?;

            std::thread::sleep(Duration::from_millis(35));
            unsafe {
                let inputs = [
                    key_input(VK_CONTROL, false),
                    key_input(VK_V, false),
                    key_input(VK_V, true),
                    key_input(VK_CONTROL, true),
                ];
                SendInput(&inputs, std::mem::size_of::<INPUT>() as i32);
            }

            if let Some(prev) = previous {
                std::thread::spawn(move || {
                    std::thread::sleep(Duration::from_millis(220));
                    if let Ok(mut cb) = arboard::Clipboard::new() {
                        let _ = cb.set_text(prev);
                    }
                });
            }
            Ok(())
        }
    }

    fn key_input(vk: VIRTUAL_KEY, key_up: bool) -> INPUT {
        INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: vk,
                    wScan: 0,
                    dwFlags: if key_up {
                        KEYEVENTF_KEYUP
                    } else {
                        Default::default()
                    },
                    time: 0,
                    dwExtraInfo: 0,
                },
            },
        }
    }
}

#[cfg(not(target_os = "windows"))]
mod stub {
    use super::*;

    pub fn set_hotkey_trigger_vk(_trigger: &str, _custom_vk: u32) {}
    pub fn start_global_hotkey_listener(_on_event: Arc<dyn Fn(HotkeyEvent) + Send + Sync>) {}

    pub struct StubPlatformAdapter;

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

        fn inject_text(&self, text: &str) -> Result<(), String> {
            if let Ok(mut cb) = arboard::Clipboard::new() {
                let _ = cb.set_text(text.to_string());
            }
            Ok(())
        }
    }
}

pub fn set_hotkey_trigger(trigger: &str, custom_vk: u32) {
    #[cfg(target_os = "windows")]
    win32::set_hotkey_trigger_vk(trigger, custom_vk);
    #[cfg(not(target_os = "windows"))]
    stub::set_hotkey_trigger_vk(trigger, custom_vk);
}

pub fn start_hotkey_listener(on_event: Arc<dyn Fn(HotkeyEvent) + Send + Sync>) {
    #[cfg(target_os = "windows")]
    win32::start_global_hotkey_listener(on_event);
    #[cfg(not(target_os = "windows"))]
    stub::start_global_hotkey_listener(on_event);
}

pub fn default_platform_adapter() -> Box<dyn PlatformAdapter> {
    #[cfg(target_os = "windows")]
    {
        Box::new(win32::WindowsPlatformAdapter)
    }
    #[cfg(not(target_os = "windows"))]
    {
        Box::new(stub::StubPlatformAdapter)
    }
}

pub fn open_folder_in_explorer(path: &std::path::Path) -> Result<(), String> {
    let _ = std::fs::create_dir_all(path);
    #[cfg(target_os = "windows")]
    {
        std::process::Command::new("explorer")
            .arg(path)
            .spawn()
            .map_err(|e| format!("Failed to open Explorer: {e}"))?;
        Ok(())
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("open")
            .arg(path)
            .spawn()
            .map_err(|e| format!("Failed to open Finder: {e}"))?;
        Ok(())
    }
    #[cfg(all(not(target_os = "windows"), not(target_os = "macos")))]
    {
        let _ = path;
        Ok(())
    }
}
