#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

mod assets;
mod audio;
mod hud;
mod local_llm;
mod logger;
mod platform;
mod sounds;
mod state;
mod theme;
mod ui;
mod whisper;

use crate::assets::SmoothSayAssets;
use crate::state::AppRuntime;
use crate::ui::SmoothSayView;
use gpui::{
    prelude::*, px, size, AnyWindowHandle, App, Bounds, QuitMode, TitlebarOptions, WindowBounds,
    WindowOptions,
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
                    // "ask": show in-app close confirmation modal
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
            let inter_bytes: &'static [u8] = include_bytes!("../assets/Inter-Regular.ttf");
            if let Err(err) = cx
                .text_system()
                .add_fonts(vec![Cow::Borrowed(inter_bytes)])
            {
                logger::error(&format!("Failed to load embedded Inter font: {err:#}"));
            } else {
                logger::info("Loaded embedded Inter font into GPUI DirectWrite text system");
            }

            let main_win_slot: Rc<RefCell<Option<AnyWindowHandle>>> = Rc::new(RefCell::new(None));
            spawn_main_window(Arc::clone(&rt_run), Rc::clone(&main_win_slot), cx);

            // Background tray-event poller inside GPUI App context:
            // brings the existing window to front OR reopens it if the user closed it to tray!
            let rt_poll = Arc::clone(&rt_run);
            let slot_poll = Rc::clone(&main_win_slot);
            cx.spawn(async move |cx| loop {
                cx.background_executor()
                    .timer(Duration::from_millis(120))
                    .await;

                if rt_poll.quit_requested_flag.swap(false, Ordering::SeqCst) {
                    rt_poll.shutdown();
                    let _ = cx.update(|cx| cx.quit());
                    break;
                }

                if rt_poll.show_main_window_flag.swap(false, Ordering::SeqCst) {
                    let _ = cx.update(|cx| {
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
                    });
                }
            })
            .detach();
        });

    rt_exit.shutdown();
}
