use crate::logger;
use smoothsay_core::domain::AppCategory;
use smoothsay_core::platform::PlatformAdapter;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HotkeyEvent {
    Pressed,
    Released,
    ReviewAction(&'static str),
}

#[cfg(target_os = "windows")]
mod win32 {
    use super::*;
    use std::path::Path;
    use std::sync::mpsc::{self, Sender};
    use std::sync::OnceLock;
    use std::time::Duration;
    use windows::core::PWSTR;
    use windows::Win32::Foundation::{CloseHandle, LPARAM, LRESULT, WPARAM};
    use windows::Win32::System::DataExchange::GetClipboardSequenceNumber;
    use windows::Win32::System::Threading::{
        GetCurrentThreadId, OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
        PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYEVENTF_KEYUP, VIRTUAL_KEY,
        VK_C, VK_CONTROL, VK_F9, VK_LMENU, VK_MBUTTON, VK_MENU, VK_RMENU, VK_V, VK_XBUTTON1,
        VK_XBUTTON2,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        CallNextHookEx, DispatchMessageW, GetForegroundWindow, GetMessageW,
        GetWindowThreadProcessId, PostThreadMessageW, SetWindowsHookExW, TranslateMessage,
        UnhookWindowsHookEx, HHOOK, KBDLLHOOKSTRUCT, MSG, MSLLHOOKSTRUCT, WH_KEYBOARD_LL,
        WH_MOUSE_LL, WM_APP, WM_KEYDOWN, WM_KEYUP, WM_MBUTTONDOWN, WM_MBUTTONUP, WM_SYSKEYDOWN,
        WM_SYSKEYUP, WM_XBUTTONDOWN, WM_XBUTTONUP,
    };

    const WM_SYNC_MOUSE_HOOK: u32 = WM_APP + 1;

    static TARGET_VK: AtomicU32 = AtomicU32::new(VK_RMENU.0 as u32);
    static KEY_IS_DOWN: AtomicBool = AtomicBool::new(false);
    static REVIEW_MODE_ACTIVE: AtomicBool = AtomicBool::new(false);
    static HOOK_THREAD_ID: AtomicU32 = AtomicU32::new(0);
    static HOTKEY_TX: OnceLock<Sender<HotkeyEvent>> = OnceLock::new();

    fn is_mouse_vk(vk: u32) -> bool {
        vk == VK_MBUTTON.0 as u32 || vk == VK_XBUTTON1.0 as u32 || vk == VK_XBUTTON2.0 as u32
    }

    pub fn set_review_mode_active(active: bool) {
        REVIEW_MODE_ACTIVE.store(active, Ordering::SeqCst);
    }

    pub fn set_hotkey_trigger_vk(trigger: &str, custom_vk: u32) {
        let vk = match trigger {
            "leftAlt" => VK_LMENU.0 as u32,
            "f9" => VK_F9.0 as u32,
            "mouse4" => VK_XBUTTON1.0 as u32,
            "mouse5" => VK_XBUTTON2.0 as u32,
            "mouseMiddle" => VK_MBUTTON.0 as u32,
            "custom" if custom_vk > 0 => custom_vk,
            _ => VK_RMENU.0 as u32,
        };
        KEY_IS_DOWN.store(false, Ordering::SeqCst);
        TARGET_VK.store(vk, Ordering::SeqCst);
        logger::info(&format!(
            "Hotkey configured: trigger={trigger}, vk=0x{vk:02X}, mouse_hook_needed={}",
            is_mouse_vk(vk)
        ));

        let tid = HOOK_THREAD_ID.load(Ordering::SeqCst);
        if tid != 0 {
            unsafe {
                let _ = PostThreadMessageW(tid, WM_SYNC_MOUSE_HOOK, WPARAM(0), LPARAM(0));
            }
        }
    }

    pub fn start_global_hotkey_listener(on_event: Arc<dyn Fn(HotkeyEvent) + Send + Sync>) {
        let (tx, rx) = mpsc::channel::<HotkeyEvent>();
        let _ = HOTKEY_TX.set(tx);

        // Pre-spawn worker thread so low-level hooks NEVER spawn threads or block Windows input!
        std::thread::spawn(move || {
            while let Ok(ev) = rx.recv() {
                on_event(ev);
            }
        });

        std::thread::spawn(|| unsafe {
            let tid = GetCurrentThreadId();
            HOOK_THREAD_ID.store(tid, Ordering::SeqCst);

            let kb_hook = SetWindowsHookExW(WH_KEYBOARD_LL, Some(low_level_keyboard_proc), None, 0);
            if let Err(ref e) = kb_hook {
                logger::error(&format!("Failed to install WH_KEYBOARD_LL: {e}"));
            } else {
                logger::info("Installed WH_KEYBOARD_LL global keyboard hook");
            }

            // Only install WH_MOUSE_LL when a mouse button is actually assigned as hotkey!
            // Avoiding WH_MOUSE_LL for keyboard hotkeys completely eliminates mouse-move overhead on Windows.
            let mut mouse_hook: Option<HHOOK> = None;
            if is_mouse_vk(TARGET_VK.load(Ordering::Relaxed)) {
                match SetWindowsHookExW(WH_MOUSE_LL, Some(low_level_mouse_proc), None, 0) {
                    Ok(h) => {
                        mouse_hook = Some(h);
                        logger::info("Installed WH_MOUSE_LL hook for mouse hotkey");
                    }
                    Err(e) => logger::error(&format!("Failed to install WH_MOUSE_LL: {e}")),
                }
            }

            let mut msg = MSG::default();
            while GetMessageW(&mut msg, None, 0, 0).as_bool() {
                if msg.message == WM_SYNC_MOUSE_HOOK {
                    let need_mouse = is_mouse_vk(TARGET_VK.load(Ordering::Relaxed));
                    if need_mouse && mouse_hook.is_none() {
                        if let Ok(h) = SetWindowsHookExW(WH_MOUSE_LL, Some(low_level_mouse_proc), None, 0) {
                            mouse_hook = Some(h);
                            logger::info("Attached WH_MOUSE_LL hook");
                        }
                    } else if !need_mouse {
                        if let Some(h) = mouse_hook.take() {
                            let _ = UnhookWindowsHookEx(h);
                            logger::info("Detached WH_MOUSE_LL hook (keyboard hotkey active)");
                        }
                    }
                    continue;
                }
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
            let msg = wparam.0 as u32;

            // Global 1/2/3/Esc interception while HUD review card is visible (no window focus needed!)
            if REVIEW_MODE_ACTIVE.load(Ordering::Relaxed) && (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN) {
                let action = match kb.vkCode {
                    0x31 => Some("raw"),       // '1'
                    0x32 => Some("ai"),        // '2'
                    0x33 => Some("translate"), // '3'
                    0x1B => Some("cancel"),    // Esc
                    _ => None,
                };
                if let Some(act) = action {
                    REVIEW_MODE_ACTIVE.store(false, Ordering::SeqCst);
                    if let Some(tx) = HOTKEY_TX.get() {
                        let _ = tx.send(HotkeyEvent::ReviewAction(act));
                    }
                    return LRESULT(1);
                }
            }

            let target = TARGET_VK.load(Ordering::Relaxed);
            if kb.vkCode == target {
                if msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN {
                    if !KEY_IS_DOWN.swap(true, Ordering::SeqCst) {
                        if let Some(tx) = HOTKEY_TX.get() {
                            let _ = tx.send(HotkeyEvent::Pressed);
                        }
                    }
                } else if msg == WM_KEYUP || msg == WM_SYSKEYUP {
                    if KEY_IS_DOWN.swap(false, Ordering::SeqCst) {
                        if let Some(tx) = HOTKEY_TX.get() {
                            let _ = tx.send(HotkeyEvent::Released);
                        }
                    }
                }
            }
        }
        CallNextHookEx(None, code, wparam, lparam)
    }

    unsafe extern "system" fn low_level_mouse_proc(
        code: i32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        if code >= 0 {
            let msg = wparam.0 as u32;
            // Ultra-fast path: immediately ignore WM_MOUSEMOVE, left/right clicks, wheel scroll!
            if msg == WM_MBUTTONDOWN || msg == WM_MBUTTONUP || msg == WM_XBUTTONDOWN || msg == WM_XBUTTONUP {
                let target = TARGET_VK.load(Ordering::Relaxed);
                let ms = &*(lparam.0 as *const MSLLHOOKSTRUCT);
                let (matched_vk, is_down) = match msg {
                    WM_MBUTTONDOWN => (Some(VK_MBUTTON.0 as u32), true),
                    WM_MBUTTONUP => (Some(VK_MBUTTON.0 as u32), false),
                    WM_XBUTTONDOWN | WM_XBUTTONUP => {
                        let xbutton = (ms.mouseData >> 16) & 0xFFFF;
                        let vk = if xbutton == 1 {
                            Some(VK_XBUTTON1.0 as u32)
                        } else if xbutton == 2 {
                            Some(VK_XBUTTON2.0 as u32)
                        } else {
                            None
                        };
                        (vk, msg == WM_XBUTTONDOWN)
                    }
                    _ => (None, false),
                };

                if matched_vk == Some(target) {
                    if is_down {
                        if !KEY_IS_DOWN.swap(true, Ordering::SeqCst) {
                            if let Some(tx) = HOTKEY_TX.get() {
                                let _ = tx.send(HotkeyEvent::Pressed);
                            }
                        }
                    } else if KEY_IS_DOWN.swap(false, Ordering::SeqCst) {
                        if let Some(tx) = HOTKEY_TX.get() {
                            let _ = tx.send(HotkeyEvent::Released);
                        }
                    }
                    return LRESULT(1);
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

        /// Reads currently selected text in the active Windows app by cleanly releasing
        /// held hotkey modifiers, sending Ctrl+C, and checking `GetClipboardSequenceNumber()`
        /// so the user's previous clipboard contents are preserved.
        fn read_selected_text(&self) -> Option<String> {
            let mut clipboard = arboard::Clipboard::new().ok()?;
            let previous = clipboard.get_text().ok();
            let seq_before = unsafe { GetClipboardSequenceNumber() };

            // Step 1: release held hotkey modifiers (e.g. Right/Left Alt) first and wait 25ms
            // so the foreground app doesn't interpret Ctrl+C as Ctrl+Alt+C.
            unsafe {
                let release_mods = [
                    key_input(VK_RMENU, true),
                    key_input(VK_LMENU, true),
                    key_input(VK_MENU, true),
                ];
                SendInput(&release_mods, std::mem::size_of::<INPUT>() as i32);
            }
            std::thread::sleep(Duration::from_millis(25));

            // Step 2: send clean Ctrl+C
            unsafe {
                let copy_keys = [
                    key_input(VK_CONTROL, false),
                    key_input(VK_C, false),
                    key_input(VK_C, true),
                    key_input(VK_CONTROL, true),
                ];
                SendInput(&copy_keys, std::mem::size_of::<INPUT>() as i32);
            }

            // Step 3: poll up to 180ms for Chrome/VS Code/Telegram/Office to populate clipboard
            let mut changed = false;
            for _ in 0..18 {
                std::thread::sleep(Duration::from_millis(10));
                if unsafe { GetClipboardSequenceNumber() } != seq_before {
                    changed = true;
                    break;
                }
            }

            if !changed {
                logger::info("read_selected_text: no active text selection detected");
                return None;
            }

            let copied = clipboard.get_text().ok().map(|s| s.trim().to_string());
            if let Some(prev) = previous {
                let _ = clipboard.set_text(prev);
            }

            copied.filter(|s| !s.is_empty())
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

    pub fn set_review_mode_active(_active: bool) {}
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

pub fn set_review_mode(active: bool) {
    #[cfg(target_os = "windows")]
    win32::set_review_mode_active(active);
    #[cfg(not(target_os = "windows"))]
    stub::set_review_mode_active(active);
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

pub fn system_info_summary() -> String {
    let cores = std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(4);
    #[cfg(target_os = "windows")]
    {
        use windows::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
        let mut status = MEMORYSTATUSEX {
            dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32,
            ..Default::default()
        };
        let ram_gb = unsafe {
            if GlobalMemoryStatusEx(&mut status).is_ok() {
                (status.ullTotalPhys as f64 / (1024.0 * 1024.0 * 1024.0)).round() as u64
            } else {
                0
            }
        };
        if ram_gb > 0 {
            return format!("Windows x64 · {ram_gb} GB RAM · {cores} CPU threads");
        }
        format!("Windows x64 · {cores} CPU threads")
    }
    #[cfg(not(target_os = "windows"))]
    {
        format!("{} · {cores} CPU threads", std::env::consts::OS)
    }
}

/// Completely removes Windows 10/11 DWM non-client shadow, glass frame, and rectangular backdrop
/// on a DirectComposition transparent HUD popup — leaving ONLY our pure anti-aliased oval pill!
pub fn clear_hud_dwm_backdrop(hwnd_raw: isize) {
    #[cfg(target_os = "windows")]
    unsafe {
        use windows::core::PCSTR;
        use windows::Win32::Foundation::{BOOL, HWND};
        use windows::Win32::Graphics::Dwm::{
            DwmSetWindowAttribute, DWMNCRP_DISABLED, DWMSBT_NONE, DWMWA_BORDER_COLOR,
            DWMWA_COLOR_NONE, DWMWA_NCRENDERING_POLICY, DWMWA_SYSTEMBACKDROP_TYPE,
            DWMWA_WINDOW_CORNER_PREFERENCE, DWMWCP_DONOTROUND,
        };
        use windows::Win32::System::LibraryLoader::{GetModuleHandleA, GetProcAddress};
        use windows::Win32::UI::WindowsAndMessaging::{
            SetWindowLongPtrW, SetWindowPos, GWL_STYLE, SWP_FRAMECHANGED, SWP_NOACTIVATE,
            SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER, WS_POPUP, WS_VISIBLE,
        };

        let hwnd = HWND(hwnd_raw as *mut core::ffi::c_void);

        // 1) Switch from WS_OVERLAPPED (0x0, which gets a DWM glass frame/shadow) to pure WS_POPUP
        let popup_style = (WS_POPUP | WS_VISIBLE).0 as isize;
        let _ = SetWindowLongPtrW(hwnd, GWL_STYLE, popup_style);

        // 2) Disable DWM non-client rendering completely (kills the rectangular glass/shadow box!)
        let nc_disabled = DWMNCRP_DISABLED;
        let _ = DwmSetWindowAttribute(
            hwnd,
            DWMWA_NCRENDERING_POLICY,
            &nc_disabled as *const _ as *const core::ffi::c_void,
            std::mem::size_of_val(&nc_disabled) as u32,
        );

        // 3) Disable Windows 11 system backdrop, corner rounding & border color
        let backdrop_none = DWMSBT_NONE;
        let _ = DwmSetWindowAttribute(
            hwnd,
            DWMWA_SYSTEMBACKDROP_TYPE,
            &backdrop_none as *const _ as *const core::ffi::c_void,
            std::mem::size_of_val(&backdrop_none) as u32,
        );
        let pref = DWMWCP_DONOTROUND;
        let _ = DwmSetWindowAttribute(
            hwnd,
            DWMWA_WINDOW_CORNER_PREFERENCE,
            &pref as *const _ as *const core::ffi::c_void,
            std::mem::size_of_val(&pref) as u32,
        );
        let border_none = DWMWA_COLOR_NONE;
        let _ = DwmSetWindowAttribute(
            hwnd,
            DWMWA_BORDER_COLOR,
            &border_none as *const _ as *const core::ffi::c_void,
            std::mem::size_of_val(&border_none) as u32,
        );

        // 4) Turn off ACCENT_ENABLE_TRANSPARENTGRADIENT (state=2) that GPUI sets for Transparent windows
        #[repr(C)]
        struct AccentPolicy {
            accent_state: u32,
            accent_flags: u32,
            gradient_color: u32,
            animation_id: u32,
        }
        #[repr(C)]
        struct WindowCompositionAttribData {
            attrib: u32,
            pv_data: *mut core::ffi::c_void,
            cb_data: usize,
        }
        type SetWcaFn = unsafe extern "system" fn(HWND, *mut WindowCompositionAttribData) -> BOOL;

        if let Ok(user32) = GetModuleHandleA(PCSTR(c"user32.dll".as_ptr() as *const u8)) {
            if let Some(proc) = GetProcAddress(user32, PCSTR(c"SetWindowCompositionAttribute".as_ptr() as *const u8)) {
                let set_wca: SetWcaFn = std::mem::transmute(proc);
                let mut policy = AccentPolicy {
                    accent_state: 0, // ACCENT_DISABLED
                    accent_flags: 0,
                    gradient_color: 0,
                    animation_id: 0,
                };
                let mut data = WindowCompositionAttribData {
                    attrib: 19, // WCA_ACCENT_POLICY
                    pv_data: &mut policy as *mut _ as *mut core::ffi::c_void,
                    cb_data: std::mem::size_of::<AccentPolicy>(),
                };
                let _ = set_wca(hwnd, &mut data);
            }
        }

        // 5) Flush frame style change without moving/resizing/activating
        let _ = SetWindowPos(
            hwnd,
            None,
            0,
            0,
            0,
            0,
            SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE,
        );
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = hwnd_raw;
    }
}

pub fn open_folder_in_explorer(path: &std::path::Path) -> Result<(), String> {
    let p = path.to_path_buf();
    std::thread::spawn(move || {
        let _ = std::fs::create_dir_all(&p);
        #[cfg(target_os = "windows")]
        {
            let _ = std::process::Command::new("explorer").arg(&p).spawn();
        }
        #[cfg(target_os = "macos")]
        {
            let _ = std::process::Command::new("open").arg(&p).spawn();
        }
    });
    Ok(())
}

pub fn open_file_in_default_app(path: &std::path::Path) -> Result<(), String> {
    let p = path.to_path_buf();
    std::thread::spawn(move || {
        #[cfg(target_os = "windows")]
        {
            let _ = std::process::Command::new("notepad").arg(&p).spawn();
        }
        #[cfg(target_os = "macos")]
        {
            let _ = std::process::Command::new("open").arg(&p).spawn();
        }
    });
    Ok(())
}

pub fn set_launch_at_login(enabled: bool, minimized: bool) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let key = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
        if enabled {
            let val = if minimized {
                format!("\"{}\" --minimized", exe.to_string_lossy())
            } else {
                format!("\"{}\"", exe.to_string_lossy())
            };
            let _ = std::process::Command::new("reg")
                .args(["add", key, "/v", "SmoothSay", "/t", "REG_SZ", "/d", &val, "/f"])
                .creation_flags(CREATE_NO_WINDOW)
                .output();
        } else {
            let _ = std::process::Command::new("reg")
                .args(["delete", key, "/v", "SmoothSay", "/f"])
                .creation_flags(CREATE_NO_WINDOW)
                .output();
        }
        Ok(())
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = (enabled, minimized);
        Ok(())
    }
}

pub fn open_url_in_browser(url: &str) -> Result<(), String> {
    let u = url.to_string();
    std::thread::spawn(move || {
        #[cfg(target_os = "windows")]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000;
            let _ = std::process::Command::new("cmd")
                .args(["/C", "start", "", &u])
                .creation_flags(CREATE_NO_WINDOW)
                .spawn();
        }
        #[cfg(target_os = "macos")]
        {
            let _ = std::process::Command::new("open").arg(&u).spawn();
        }
    });
    Ok(())
}
