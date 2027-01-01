#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

mod assets;
mod audio;
mod hud;
mod local_llm;
mod logger;
mod parakeet;
mod platform;
mod sounds;
mod state;
mod theme;
mod ui;
mod whisper;

use crate::assets::SmoothSayAssets;
use crate::hud::HudWindowView;
use crate::state::{AppRuntime, HudPhase};
use crate::ui::SmoothSayView;
use gpui::{
    prelude::*, px, size, AnyWindowHandle, App, Bounds, Point, QuitMode, TitlebarOptions,
    WindowBackgroundAppearance, WindowBounds, WindowKind, WindowOptions,
};
use std::borrow::Cow;
use std::cell::RefCell;
use std::rc::Rc;
use std::sync::atomic::Ordering;
use std::sync::Arc;
use std::time::Duration;

#[cfg(target_os = "windows")]
fn create_windows_tray(runtime: &Arc<AppRuntime>) -> Option<tray_icon::TrayIcon> {
    use tray_icon::menu::{Menu, MenuEvent, MenuItem};
    use tray_icon::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};

    let is_ru = runtime.settings_snapshot().ui_language == "ru";
    let show_item = MenuItem::new(
        if is_ru { "Открыть SmoothSay" } else { "Open SmoothSay" },
        true,
        None,
    );
    let quit_item = MenuItem::new(if is_ru { "Выход" } else { "Quit SmoothSay" }, true, None);
    let show_id = show_item.id().clone();
    let quit_id = quit_item.id().clone();

    let menu = Menu::new();
    let _ = menu.append(&show_item);
    let _ = menu.append(&quit_item);

    let icon_bytes = include_bytes!("../assets/icon.png");
    let rgba = image::load_from_memory(icon_bytes).ok()?.to_rgba8();
    let (w, h) = rgba.dimensions();
    let tray_icon_img = tray_icon::Icon::from_rgba(rgba.into_raw(), w, h).ok()?;

    let tray = TrayIconBuilder::new()
        .with_tooltip("SmoothSay")
        .with_menu(Box::new(menu))
        .with_icon(tray_icon_img)
        .build()
        .ok()?;

    let rt_menu = Arc::clone(runtime);
    std::thread::spawn(move || {
        let menu_rx = MenuEvent::receiver();
        let tray_rx = TrayIconEvent::receiver();
        loop {
            if let Ok(ev) = menu_rx.try_recv() {
                if ev.id == show_id {
                    logger::info("Tray menu: Open SmoothSay");
                    rt_menu.show_main_window_flag.store(true, Ordering::SeqCst);
                    rt_menu.request_repaint();
                } else if ev.id == quit_id {
                    logger::info("Tray menu: Quit SmoothSay (immediate full exit)");
                    rt_menu.shutdown();
                    rt_menu.quit_requested_flag.store(true, Ordering::SeqCst);
                    rt_menu.request_repaint();
                    std::thread::sleep(Duration::from_millis(120));
                    std::process::exit(0);
                }
            }
            if let Ok(TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            }) = tray_rx.try_recv()
            {
                logger::info("Tray icon left-clicked");
                rt_menu.show_main_window_flag.store(true, Ordering::SeqCst);
                rt_menu.request_repaint();
            }
            std::thread::sleep(Duration::from_millis(50));
        }
    });

    logger::info("Windows system tray icon initialized");
    Some(tray)
}

fn spawn_main_window(
    runtime: Arc<AppRuntime>,
    main_win_slot: Rc<RefCell<Option<AnyWindowHandle>>>,
    cx: &mut App,
) {
    let bounds = Bounds::centered(None, size(px(1180.0), px(720.0)), cx);
    let opts = WindowOptions {
        window_bounds: Some(WindowBounds::Windowed(bounds)),
        titlebar: Some(TitlebarOptions {
            title: Some("SmoothSay".into()),
            appears_transparent: false,
            ..Default::default()
        }),
        window_min_size: Some(size(px(960.0), px(600.0))),
        focus: true,
        show: true,
        ..Default::default()
    };

    logger::info("Opening GPUI main window...");
    let rt_close = Arc::clone(&runtime);
    let slot_close = Rc::clone(&main_win_slot);
    let opening = cx.open_window(opts, move |window, cx| {
        window.on_window_should_close(cx, move |_win, cx| {
            if rt_close.quit_requested_flag.load(Ordering::SeqCst) {
                return true;
            }
            let behavior = rt_close.settings_snapshot().close_behavior;
            match behavior.as_str() {
                "quit" => {
                    logger::info("Window close -> quit completely");
                    rt_close.shutdown();
                    cx.quit();
                    true
                }
                "tray" => {
                    logger::info("Window close -> minimize to system tray");
                    *slot_close.borrow_mut() = None;
                    true
                }
                _ => {
                    rt_close.close_prompt_open.store(true, Ordering::SeqCst);
                    rt_close.request_repaint();
                    false
                }
            }
        });
        cx.new(|cx| SmoothSayView::new(runtime, cx))
    });

    cx.spawn(async move |cx| match opening.await {
        Ok(handle) => {
            logger::info("GPUI main window opened successfully");
            *main_win_slot.borrow_mut() = Some(handle.into());
            let _ = cx.update(|cx| cx.activate(true));
        }
        Err(err) => {
            logger::error(&format!("Failed to open GPUI main window: {err:#}"));
        }
    })
    .detach();
}

/// Manages the floating HUD window at App level so it works even when the main window is in the tray!
fn sync_hud_window_app(
    runtime: &Arc<AppRuntime>,
    hud_slot: &Rc<RefCell<Option<AnyWindowHandle>>>,
    last_phase: &Rc<RefCell<HudPhase>>,
    cx: &mut App,
) {
    let hud = runtime.hud.lock().map(|h| h.clone()).unwrap_or_default();
    let phase = hud.phase.clone();
    if *last_phase.borrow() == phase {
        return;
    }
    *last_phase.borrow_mut() = phase.clone();

    if let Some(handle) = hud_slot.borrow_mut().take() {
        let _ = handle.update(cx, |_, win, _| {
            win.remove_window();
        });
    }

    if phase == HudPhase::Hidden {
        return;
    }

    let settings = runtime.settings_snapshot();
    let is_review = phase == HudPhase::Review;
    let (w, h) = if is_review {
        (476.0f32, 188.0f32)
    } else if hud.voice_edit && phase == HudPhase::Recording {
        (268.0, 78.0)
    } else if phase == HudPhase::Transcribing || phase == HudPhase::Polishing {
        (220.0, 46.0)
    } else if settings.show_recording_timer {
        (198.0, 46.0)
    } else {
        (136.0, 46.0)
    };

    let display_bounds = cx
        .primary_display()
        .map(|d| d.bounds())
        .unwrap_or_else(|| Bounds::new(Point::default(), size(px(1920.0), px(1080.0))));

    let x = display_bounds.origin.x + (display_bounds.size.width - px(w)) * 0.5;
    let y = if settings.hud_position == "bottom" {
        display_bounds.origin.y + display_bounds.size.height - px(h) - px(72.0)
    } else {
        display_bounds.origin.y + px(36.0)
    };

    let opts = WindowOptions {
        window_bounds: Some(WindowBounds::Windowed(Bounds::new(
            Point { x, y },
            size(px(w), px(h)),
        ))),
        titlebar: None,
        focus: false,
        show: true,
        kind: WindowKind::PopUp,
        is_movable: false,
        window_background: WindowBackgroundAppearance::Transparent,
        ..Default::default()
    };

    let rt = Arc::clone(runtime);
    let slot_ref = Rc::clone(hud_slot);
    let open_task = cx.open_window(opts, move |win, cx| {
        // Schedule backdrop cleanup on the very first frame AFTER GPUI finishes set_background_appearance
        win.on_next_frame(|win, _| {
            use raw_window_handle::{HasWindowHandle, RawWindowHandle};
            if let Ok(wh) = HasWindowHandle::window_handle(win) {
                if let RawWindowHandle::Win32(win32_h) = wh.as_raw() {
                    crate::platform::clear_hud_dwm_backdrop(win32_h.hwnd.get());
                }
            }
        });
        cx.new(|cx| HudWindowView::new(rt, cx))
    });

    cx.spawn(async move |cx| {
        if let Ok(handle) = open_task.await {
            let _ = handle.update(cx, |_, win, _| {
                use raw_window_handle::{HasWindowHandle, RawWindowHandle};
                if let Ok(wh) = HasWindowHandle::window_handle(win) {
                    if let RawWindowHandle::Win32(win32_h) = wh.as_raw() {
                        crate::platform::clear_hud_dwm_backdrop(win32_h.hwnd.get());
                    }
                }
            });
            *slot_ref.borrow_mut() = Some(handle.into());
        }
    })
    .detach();
}

fn main() {
    let runtime = AppRuntime::initialize();
    let rt_run = Arc::clone(&runtime);
    let rt_exit = Arc::clone(&runtime);

    #[cfg(target_os = "windows")]
    let _tray = create_windows_tray(&runtime);

    gpui_platform::application()
        .with_quit_mode(QuitMode::Explicit)
        .with_assets(SmoothSayAssets)
        .run(move |cx: &mut App| {
            let sf_regular: &'static [u8] = include_bytes!("../assets/SF-Pro-Text-Regular.otf");
            let sf_semibold: &'static [u8] = include_bytes!("../assets/SF-Pro-Text-Semibold.otf");
            if let Err(err) = cx
                .text_system()
                .add_fonts(vec![Cow::Borrowed(sf_regular), Cow::Borrowed(sf_semibold)])
            {
                logger::error(&format!("Failed to load embedded SF Pro Text fonts: {err:#}"));
            } else {
                logger::info("Loaded embedded SF Pro Text fonts into GPUI DirectWrite text system");
            }

            let main_win_slot: Rc<RefCell<Option<AnyWindowHandle>>> = Rc::new(RefCell::new(None));
            let hud_win_slot: Rc<RefCell<Option<AnyWindowHandle>>> = Rc::new(RefCell::new(None));
            let last_hud_phase: Rc<RefCell<HudPhase>> = Rc::new(RefCell::new(HudPhase::Hidden));

            let start_minimized = std::env::args().any(|a| a == "--minimized");
            if start_minimized {
                logger::info("Started with --minimized flag: staying quietly in Windows system tray");
            } else {
                spawn_main_window(Arc::clone(&rt_run), Rc::clone(&main_win_slot), cx);
            }

            // App-level event loop (40ms): drives HUD lifecycle even when main window is closed to tray,
            // plus handles tray icon reopen & immediate quit!
            let rt_poll = Arc::clone(&rt_run);
            let slot_poll = Rc::clone(&main_win_slot);
            let hud_poll = Rc::clone(&hud_win_slot);
            let phase_poll = Rc::clone(&last_hud_phase);
            cx.spawn(async move |cx| loop {
                cx.background_executor()
                    .timer(Duration::from_millis(40))
                    .await;

                if rt_poll.quit_requested_flag.swap(false, Ordering::SeqCst) {
                    rt_poll.shutdown();
                    let _ = cx.update(|cx| cx.quit());
                    break;
                }

                let _ = cx.update(|cx| {
                    sync_hud_window_app(&rt_poll, &hud_poll, &phase_poll, cx);

                    if rt_poll.show_main_window_flag.swap(false, Ordering::SeqCst) {
                        let existing = *slot_poll.borrow();
                        let still_alive = existing
                            .map(|h| {
                                h.update(cx, |_, win, _| {
                                    win.activate_window();
                                })
                                .is_ok()
                            })
                            .unwrap_or(false);

                        if still_alive {
                            cx.activate(true);
                        } else {
                            *slot_poll.borrow_mut() = None;
                            spawn_main_window(Arc::clone(&rt_poll), Rc::clone(&slot_poll), cx);
                        }
                    }
                });
            })
            .detach();
        });

    rt_exit.shutdown();
}
