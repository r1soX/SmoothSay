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
    prelude::*, px, size, App, Bounds, TitlebarOptions, WindowBounds, WindowOptions,
};
use std::borrow::Cow;
use std::sync::Arc;

#[cfg(target_os = "windows")]
fn create_windows_tray(runtime: &Arc<AppRuntime>) -> Option<tray_icon::TrayIcon> {
    use std::sync::atomic::Ordering;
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
                    rt_menu.show_main_window_flag.store(true, Ordering::SeqCst);
                    rt_menu.request_repaint();
                } else if ev.id == quit_id {
                    logger::info("Quit requested from system tray");
                    rt_menu.shutdown();
                    rt_menu.quit_requested_flag.store(true, Ordering::SeqCst);
                    rt_menu.request_repaint();
                    std::thread::sleep(std::time::Duration::from_millis(120));
                    std::process::exit(0);
                }
            }
            if let Ok(TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            }) = tray_rx.try_recv()
            {
                rt_menu.show_main_window_flag.store(true, Ordering::SeqCst);
                rt_menu.request_repaint();
            }
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
    });

    logger::info("Windows system tray icon initialized");
    Some(tray)
}

fn main() {
    let runtime = AppRuntime::initialize();
    let rt_run = Arc::clone(&runtime);
    let rt_exit = Arc::clone(&runtime);

    #[cfg(target_os = "windows")]
    let _tray = create_windows_tray(&runtime);

    gpui_platform::application()
        .with_assets(SmoothSayAssets)
        .run(move |cx: &mut App| {
            let inter_bytes: &'static [u8] = include_bytes!("../assets/Inter-Regular.ttf");
            let _ = cx
                .text_system()
                .add_fonts(vec![Cow::Borrowed(inter_bytes)]);

            let bounds = Bounds::centered(None, size(px(1020.0), px(700.0)), cx);
            let opts = WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                titlebar: Some(TitlebarOptions {
                    title: Some("SmoothSay".into()),
                    appears_transparent: false,
                    ..Default::default()
                }),
                window_min_size: Some(size(px(840.0), px(580.0))),
                ..Default::default()
            };

            let rt_win = Arc::clone(&rt_run);
            let _ = cx.open_window(opts, |_, cx| cx.new(|cx| SmoothSayView::new(rt_win, cx)));
            cx.activate(true);
        });

    rt_exit.shutdown();
}
