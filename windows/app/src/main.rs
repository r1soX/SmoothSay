#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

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

use crate::state::AppRuntime;
use crate::ui::UiLocalState;
use eframe::egui;
use std::sync::atomic::Ordering;
use std::sync::Arc;

struct SmoothSayApp {
    runtime: Arc<AppRuntime>,
    local: UiLocalState,
    #[cfg(target_os = "windows")]
    _tray: Option<tray_icon::TrayIcon>,
}

impl SmoothSayApp {
    fn new(cc: &eframe::CreationContext<'_>, runtime: Arc<AppRuntime>) -> Self {
        theme::install_fonts_and_theme(&cc.egui_ctx);
        runtime.set_egui_ctx(cc.egui_ctx.clone());

        #[cfg(target_os = "windows")]
        let tray = create_windows_tray(&runtime);

        Self {
            runtime,
            local: UiLocalState::default(),
            #[cfg(target_os = "windows")]
            _tray: tray,
        }
    }
}

impl eframe::App for SmoothSayApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        // Handle tray "Quit" request cleanly
        if self.runtime.quit_requested_flag.swap(false, Ordering::SeqCst) {
            self.runtime.shutdown();
            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
            return;
        }

        // Handle tray "Open SmoothSay" request
        if self.runtime.show_main_window_flag.swap(false, Ordering::SeqCst) {
            ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
            ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(false));
            ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
        }

        // Clicking X hides main window to system tray instead of killing global hotkeys
        if ctx.input(|i| i.viewport().close_requested()) {
            if !self.runtime.quit_requested_flag.load(Ordering::SeqCst) {
                ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
                ctx.send_viewport_cmd(egui::ViewportCommand::Visible(false));
                logger::info("Main window hidden to system tray");
            }
        }

        ui::render_main_ui(ctx, &self.runtime, &mut self.local);
        hud::render_floating_hud_viewport(ctx, &self.runtime);
    }

    fn on_exit(&mut self, _gl: Option<&eframe::glow::Context>) {
        self.runtime.shutdown();
    }
}

fn load_app_icon() -> Option<egui::IconData> {
    let bytes = include_bytes!("../assets/icon.png");
    let img = image::load_from_memory(bytes).ok()?.to_rgba8();
    let (width, height) = img.dimensions();
    Some(egui::IconData {
        rgba: img.into_raw(),
        width,
        height,
    })
}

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

fn main() -> eframe::Result<()> {
    let runtime = AppRuntime::initialize();
    let mut viewport = egui::ViewportBuilder::default()
        .with_title("SmoothSay")
        .with_inner_size([980.0, 680.0])
        .with_min_inner_size([820.0, 560.0]);
    if let Some(icon) = load_app_icon() {
        viewport = viewport.with_icon(Arc::new(icon));
    }

    let options = eframe::NativeOptions {
        viewport,
        ..Default::default()
    };

    let rt_exit = Arc::clone(&runtime);
    let res = eframe::run_native(
        "SmoothSay",
        options,
        Box::new(move |cc| Ok(Box::new(SmoothSayApp::new(cc, runtime)))),
    );
    rt_exit.shutdown();
    res
}
