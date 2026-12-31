pub mod files;
pub mod history;
pub mod models;
pub mod overview;
pub mod settings;
pub mod updates;

use crate::hud::HudWindowView;
use crate::state::{AppRuntime, HudPhase};
use crate::theme::{
    danger_btn, icon, primary_btn, secondary_btn, BG_CANVAS, BG_CARD, BG_INPUT, BG_SIDEBAR,
    BORDER_STRONG, BORDER_SUBTLE, DANGER, DANGER_SOFT, EMERALD, EMERALD_DARK_TEXT, TEXT_MUTED,
    TEXT_PRIMARY, TEXT_SECONDARY, WARNING,
};
use gpui::{
    div, prelude::*, px, rgb, rgba, size, AnyWindowHandle, Bounds, Context, Div, ElementId,
    FocusHandle, FontWeight, IntoElement, KeyDownEvent, MouseButton, MouseDownEvent, Point,
    Render, SharedString, Stateful, Window, WindowBackgroundAppearance, WindowBounds, WindowKind,
    WindowOptions,
};
use std::sync::atomic::Ordering;
use std::sync::Arc;
use std::time::{Duration, Instant};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MainTab {
    Overview,
    Files,
    History,
    Models,
    Settings,
    Updates,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ActiveField {
    HistorySearch,
    DictSpoken,
    DictReplacement,
    OllamaUrl,
    OllamaModel,
    OpenAiUrl,
    OpenAiModel,
    OpenAiKey,
}

pub struct SmoothSayView {
    pub runtime: Arc<AppRuntime>,
    pub focus_handle: FocusHandle,
    pub active_tab: MainTab,
    pub files_subtab: usize,
    pub history_subtab: usize,
    pub history_search: String,
    pub dict_spoken: String,
    pub dict_replacement: String,
    pub show_other_whisper: bool,
    pub settings_subtab: usize,
    pub capturing_hotkey: bool,
    pub selected_export_fmt: usize,
    pub active_field: Option<ActiveField>,
    pub remember_close_choice: bool,
    pub hud_window: Option<AnyWindowHandle>,
    pub last_hud_phase: HudPhase,
    pub last_rev: u64,
    pub anim_start: Instant,
}

impl SmoothSayView {
    pub fn new(runtime: Arc<AppRuntime>, cx: &mut Context<Self>) -> Self {
        let focus_handle = cx.focus_handle();

        // Smooth background refresh ticker: 12ms (~83 FPS) when HUD live preview is visible, 60ms otherwise.
        cx.spawn(async move |this, cx| loop {
            let fast = this
                .read_with(cx, |v, _| v.active_tab == MainTab::Settings && v.settings_subtab == 2)
                .unwrap_or(false);
            cx.background_executor()
                .timer(Duration::from_millis(if fast { 12 } else { 60 }))
                .await;
            let ok = this
                .update(cx, |view, cx| {
                    let rev = view.runtime.ui_revision();
                    let phase = view
                        .runtime
                        .hud
                        .lock()
                        .map(|h| h.phase.clone())
                        .unwrap_or(HudPhase::Hidden);
                    let need_hud_preview =
                        view.active_tab == MainTab::Settings && view.settings_subtab == 2;
                    let quit = view.runtime.quit_requested_flag.swap(false, Ordering::SeqCst);
                    if quit {
                        view.runtime.shutdown();
                        cx.quit();
                        return;
                    }
                    if view.runtime.show_main_window_flag.swap(false, Ordering::SeqCst) {
                        cx.activate(true);
                    }
                    if rev != view.last_rev || phase != view.last_hud_phase || need_hud_preview {
                        view.last_rev = rev;
                        cx.notify();
                    }
                })
                .is_ok();
            if !ok {
                break;
            }
        })
        .detach();

        Self {
            runtime,
            focus_handle,
            active_tab: MainTab::Overview,
            files_subtab: 0,
            history_subtab: 0,
            history_search: String::new(),
            dict_spoken: String::new(),
            dict_replacement: String::new(),
            show_other_whisper: false,
            settings_subtab: 0,
            capturing_hotkey: false,
            selected_export_fmt: 0,
            active_field: None,
            remember_close_choice: false,
            hud_window: None,
            last_hud_phase: HudPhase::Hidden,
            last_rev: 0,
            anim_start: Instant::now(),
        }
    }

    fn sync_hud_window(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let hud = self.runtime.hud.lock().map(|h| h.clone()).unwrap_or_default();
        let phase = hud.phase.clone();
        if phase == self.last_hud_phase {
            return;
        }
        self.last_hud_phase = phase.clone();

        // Close old HUD window if phase changed (so size/bounds update cleanly)
        if let Some(handle) = self.hud_window.take() {
            let _ = handle.update(cx, |_, win, _| {
                win.remove_window();
            });
        }

        if phase == HudPhase::Hidden {
            return;
        }

        let settings = self.runtime.settings_snapshot();
        let is_review = phase == HudPhase::Review;
        let (w, h) = if is_review {
            (440.0f32, 184.0f32)
        } else if hud.voice_edit && phase == HudPhase::Recording {
            (236.0, 74.0)
        } else if phase == HudPhase::Transcribing || phase == HudPhase::Polishing {
            (188.0, 44.0)
        } else if settings.show_recording_timer {
            (152.0, 44.0)
        } else {
            (108.0, 44.0)
        };

        let display_bounds = window
            .display(cx)
            .map(|d| d.bounds())
            .unwrap_or_else(|| Bounds::new(Point::default(), size(px(1920.0), px(1080.0))));

        let x = display_bounds.origin.x + (display_bounds.size.width - px(w)) * 0.5;
        let y = if settings.hud_position == "bottom" {
            display_bounds.origin.y + display_bounds.size.height - px(h) - px(72.0)
        } else {
            display_bounds.origin.y + px(36.0)
        };

        let rt = Arc::clone(&self.runtime);
        let radius_logical = if is_review {
            16.0f32
        } else if hud.voice_edit && phase == HudPhase::Recording {
            20.0
        } else {
            h * 0.5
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
            window_background: WindowBackgroundAppearance::Opaque,
            ..Default::default()
        };

        let open_task = cx.open_window(opts, move |win, cx| {
            // Cut a true macOS oval/pill Win32 window region (zero ghost rectangle!)
            use raw_window_handle::{HasWindowHandle, RawWindowHandle};
            if let Ok(wh) = HasWindowHandle::window_handle(win) {
                if let RawWindowHandle::Win32(win32_h) = wh.as_raw() {
                    let scale = win.scale_factor();
                    crate::platform::apply_pill_window_region(
                        win32_h.hwnd.get(),
                        (w * scale).round() as i32,
                        (h * scale).round() as i32,
                        (radius_logical * scale).round() as i32,
                    );
                }
            }
            cx.new(|cx| HudWindowView::new(rt, cx))
        });
        cx.spawn(async move |this, cx| {
            if let Ok(handle) = open_task.await {
                let _ = this.update(cx, |view, _| {
                    view.hud_window = Some(handle.into());
                });
            }
        })
        .detach();
    }

    fn handle_key_down(&mut self, event: &KeyDownEvent, _window: &mut Window, cx: &mut Context<Self>) {
        // 1) Hotkey capture mode
        if self.capturing_hotkey {
            let key = event.keystroke.key.as_str();
            if key == "escape" {
                self.capturing_hotkey = false;
                cx.notify();
                return;
            }
            if let Some((vk, label)) = keystroke_to_win_vk(key) {
                let mut next = self.runtime.settings_snapshot();
                next.hotkey_trigger = "custom".into();
                next.hotkey_vk = vk;
                next.hotkey_label = label.into();
                self.runtime.save_settings(next);
                self.capturing_hotkey = false;
                cx.notify();
            }
            return;
        }

        // 2) Active text input editing
        let Some(field) = self.active_field else {
            return;
        };

        let key = event.keystroke.key.as_str();
        if key == "escape" || key == "enter" {
            self.active_field = None;
            cx.notify();
            return;
        }

        let is_paste = (event.keystroke.modifiers.control || event.keystroke.modifiers.platform)
            && key.eq_ignore_ascii_case("v");
        let is_backspace = key == "backspace";

        let pasted = if is_paste {
            arboard::Clipboard::new().ok().and_then(|mut cb| cb.get_text().ok())
        } else {
            None
        };

        let apply_edit = |target: &mut String| {
            if is_backspace {
                target.pop();
            } else if let Some(ref txt) = pasted {
                target.push_str(txt.trim());
            } else if let Some(ref ch) = event.keystroke.key_char {
                if !ch.chars().any(|c| c.is_control()) {
                    target.push_str(ch);
                }
            }
        };

        match field {
            ActiveField::HistorySearch => apply_edit(&mut self.history_search),
            ActiveField::DictSpoken => apply_edit(&mut self.dict_spoken),
            ActiveField::DictReplacement => apply_edit(&mut self.dict_replacement),
            ActiveField::OllamaUrl => {
                let mut s = self.runtime.settings_snapshot();
                apply_edit(&mut s.ollama_base_url);
                self.runtime.save_settings(s);
            }
            ActiveField::OllamaModel => {
                let mut s = self.runtime.settings_snapshot();
                apply_edit(&mut s.ollama_model);
                self.runtime.save_settings(s);
            }
            ActiveField::OpenAiUrl => {
                let mut s = self.runtime.settings_snapshot();
                apply_edit(&mut s.openai_base_url);
                self.runtime.save_settings(s);
            }
            ActiveField::OpenAiModel => {
                let mut s = self.runtime.settings_snapshot();
                apply_edit(&mut s.openai_model);
                self.runtime.save_settings(s);
            }
            ActiveField::OpenAiKey => {
                let mut s = self.runtime.settings_snapshot();
                apply_edit(&mut s.openai_api_key);
                self.runtime.save_settings(s);
            }
        }
        cx.notify();
    }

    fn handle_mouse_down(&mut self, event: &MouseDownEvent, _window: &mut Window, cx: &mut Context<Self>) {
        if !self.capturing_hotkey {
            return;
        }
        let mapped = match event.button {
            MouseButton::Middle => Some(("mouseMiddle", 0x04u32, "Middle Mouse")),
            MouseButton::Navigate(gpui::NavigationDirection::Back) => Some(("mouse4", 0x05, "Mouse 4")),
            MouseButton::Navigate(gpui::NavigationDirection::Forward) => Some(("mouse5", 0x06, "Mouse 5")),
            _ => None,
        };
        if let Some((trig, vk, lbl)) = mapped {
            let mut next = self.runtime.settings_snapshot();
            next.hotkey_trigger = trig.into();
            next.hotkey_vk = vk;
            next.hotkey_label = lbl.into();
            self.runtime.save_settings(next);
            self.capturing_hotkey = false;
            cx.notify();
        }
    }

    pub fn text_input_box(
        &self,
        id: impl Into<ElementId>,
        field: ActiveField,
        value: &str,
        placeholder: &str,
        masked: bool,
        width_px: f32,
        cx: &mut Context<Self>,
    ) -> Stateful<Div> {
        let focused = self.active_field == Some(field);
        let display = if value.is_empty() {
            placeholder.to_string()
        } else if masked {
            "•".repeat(value.chars().count().min(28))
        } else {
            value.to_string()
        };
        let is_placeholder = value.is_empty();

        div()
            .id(id)
            .w(px(width_px))
            .h(px(32.0))
            .px(px(10.0))
            .rounded(px(8.0))
            .bg(rgb(BG_INPUT))
            .border_1()
            .border_color(if focused { rgb(EMERALD) } else { rgba(BORDER_STRONG) })
            .flex()
            .items_center()
            .overflow_hidden()
            .cursor_text()
            .on_click(cx.listener(move |this, _, window, cx| {
                this.active_field = Some(field);
                window.focus(&this.focus_handle, cx);
                cx.notify();
            }))
            .child(
                div()
                    .text_size(px(12.5))
                    .text_color(if is_placeholder { rgb(TEXT_MUTED) } else { rgb(TEXT_PRIMARY) })
                    .child(if focused && !is_placeholder {
                        format!("{display}|")
                    } else if focused {
                        "|".to_string()
                    } else {
                        display
                    }),
            )
    }

    pub fn segmented_tabs(
        &self,
        id_prefix: &'static str,
        items: &[&'static str],
        active: usize,
        on_pick: impl Fn(&mut Self, usize) + 'static + Copy,
        cx: &mut Context<Self>,
    ) -> Div {
        let mut bar = div()
            .p(px(3.0))
            .rounded(px(10.0))
            .bg(rgb(BG_INPUT))
            .border_1()
            .border_color(rgba(BORDER_SUBTLE))
            .flex()
            .flex_wrap()
            .items_center()
            .gap(px(4.0))
            .self_start();

        for (idx, label) in items.iter().enumerate() {
            let is_act = idx == active;
            bar = bar.child(
                div()
                    .id(SharedString::from(format!("{id_prefix}-{idx}")))
                    .h(px(28.0))
                    .px(px(13.0))
                    .rounded(px(7.5))
                    .bg(if is_act { rgb(0x282832) } else { rgba(0x00000000) })
                    .hover(|s| {
                        if !is_act {
                            s.bg(rgba(0xFFFFFF0A))
                        } else {
                            s
                        }
                    })
                    .flex()
                    .items_center()
                    .cursor_pointer()
                    .on_click(cx.listener(move |this, _, _, cx| {
                        on_pick(this, idx);
                        cx.notify();
                    }))
                    .child(
                        div()
                            .text_size(px(12.5))
                            .font_weight(if is_act { FontWeight::SEMIBOLD } else { FontWeight::MEDIUM })
                            .text_color(if is_act { rgb(TEXT_PRIMARY) } else { rgb(TEXT_SECONDARY) })
                            .child(*label),
                    ),
            );
        }
        bar
    }
}

impl Render for SmoothSayView {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        self.sync_hud_window(window, cx);

        let settings = self.runtime.settings_snapshot();
        let is_ru = settings.ui_language == "ru";
        let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };

        let is_recording = self
            .runtime
            .hud
            .lock()
            .map(|h| h.phase == HudPhase::Recording)
            .unwrap_or(false);
        let has_stt = self
            .runtime
            .downloaded_ids_cache
            .lock()
            .map(|ids| {
                smoothsay_core::models::default_stt_catalog()
                    .iter()
                    .any(|m| ids.contains(&m.id))
            })
            .unwrap_or(false);

        let sidebar = div()
            .w(px(222.0))
            .h_full()
            .flex_shrink_0()
            .bg(rgb(BG_SIDEBAR))
            .border_r_1()
            .border_color(rgba(BORDER_SUBTLE))
            .px(px(12.0))
            .py(px(18.0))
            .flex()
            .flex_col()
            .gap(px(18.0))
            .child(
                div()
                    .px(px(8.0))
                    .flex()
                    .items_center()
                    .gap(px(10.0))
                    .child(
                        div()
                            .w(px(28.0))
                            .h(px(28.0))
                            .rounded(px(8.0))
                            .bg(rgb(EMERALD))
                            .flex()
                            .items_center()
                            .justify_center()
                            .child(icon("icons/mic.svg", 15.0, rgb(EMERALD_DARK_TEXT))),
                    )
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .child(
                                div()
                                    .text_size(px(14.5))
                                    .font_weight(FontWeight::BOLD)
                                    .text_color(rgb(TEXT_PRIMARY))
                                    .child("SmoothSay"),
                            )
                            .child(
                                div()
                                    .text_size(px(10.5))
                                    .text_color(rgb(TEXT_MUTED))
                                    .child(format!("v{}", env!("CARGO_PKG_VERSION"))),
                            ),
                    ),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(3.0))
                    .child(sidebar_group(t("РАБОТА", "WORKSPACE")))
                    .child(self.sidebar_nav_item(
                        MainTab::Overview,
                        "icons/overview.svg",
                        t("Обзор", "Overview"),
                        if is_recording { Some(DANGER) } else { None },
                        cx,
                    ))
                    .child(self.sidebar_nav_item(
                        MainTab::Files,
                        "icons/files.svg",
                        t("Файлы и встречи", "Files & Meetings"),
                        None,
                        cx,
                    ))
                    .child(self.sidebar_nav_item(
                        MainTab::History,
                        "icons/history.svg",
                        t("История и словарь", "History & Dictionary"),
                        None,
                        cx,
                    )),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(3.0))
                    .child(sidebar_group(t("СИСТЕМА", "SYSTEM")))
                    .child(self.sidebar_nav_item(
                        MainTab::Models,
                        "icons/models.svg",
                        t("Модели и ИИ", "Models & AI"),
                        if !has_stt { Some(WARNING) } else { None },
                        cx,
                    ))
                    .child(self.sidebar_nav_item(
                        MainTab::Settings,
                        "icons/settings.svg",
                        t("Настройки", "Settings"),
                        None,
                        cx,
                    ))
                    .child(self.sidebar_nav_item(
                        MainTab::Updates,
                        "icons/updates.svg",
                        t("Обновления", "Updates & About"),
                        None,
                        cx,
                    )),
            );

        let error_banner = self.runtime.last_error.lock().ok().and_then(|g| g.clone());
        let rt_err = Arc::clone(&self.runtime);

        let content_body = match self.active_tab {
            MainTab::Overview => overview::render(self, is_ru, cx),
            MainTab::Files => files::render(self, is_ru, cx),
            MainTab::History => history::render(self, is_ru, cx),
            MainTab::Models => models::render(self, is_ru, cx),
            MainTab::Settings => settings::render(self, is_ru, cx),
            MainTab::Updates => updates::render(self, is_ru, cx),
        };

        let main_pane = div()
            .id("main-scroll-pane")
            .flex_1()
            .min_w_0()
            .h_full()
            .bg(rgb(BG_CANVAS))
            .overflow_y_scroll()
            .px(px(24.0))
            .py(px(20.0))
            .flex()
            .flex_col()
            .items_center()
            .child(
                div()
                    .w_full()
                    .max_w(px(940.0))
                    .flex()
                    .flex_col()
                    .gap(px(14.0))
                    .when_some(error_banner, |d, err| {
                        d.child(
                            div()
                                .w_full()
                                .px(px(14.0))
                                .py(px(10.0))
                                .rounded(px(10.0))
                                .bg(rgba(DANGER_SOFT))
                                .border_1()
                                .border_color(rgba(0xEF444455))
                                .flex()
                                .items_center()
                                .justify_between()
                                .gap(px(10.0))
                                .child(
                                    div()
                                        .flex()
                                        .items_center()
                                        .gap(px(8.0))
                                        .child(icon("icons/alert.svg", 15.0, rgb(DANGER)))
                                        .child(
                                            div()
                                                .text_size(px(12.0))
                                                .text_color(rgb(0xFCA5A5))
                                                .child(err),
                                        ),
                                )
                                .child(
                                    div()
                                        .id("dismiss-err")
                                        .p(px(4.0))
                                        .cursor_pointer()
                                        .on_click(move |_, _, _| rt_err.set_error(None))
                                        .child(icon("icons/x.svg", 14.0, rgb(0xFCA5A5))),
                                ),
                        )
                    })
                    .child(content_body),
            );

        let show_close_modal = self.runtime.close_prompt_open.load(Ordering::Relaxed);

        div()
            .relative()
            .size_full()
            .font_family("Inter")
            .track_focus(&self.focus_handle)
            .on_key_down(cx.listener(Self::handle_key_down))
            .on_mouse_down(MouseButton::Middle, cx.listener(Self::handle_mouse_down))
            .on_mouse_down(
                MouseButton::Navigate(gpui::NavigationDirection::Back),
                cx.listener(Self::handle_mouse_down),
            )
            .on_mouse_down(
                MouseButton::Navigate(gpui::NavigationDirection::Forward),
                cx.listener(Self::handle_mouse_down),
            )
            .flex()
            .bg(rgb(BG_CANVAS))
            .child(sidebar)
            .child(main_pane)
            .when(show_close_modal, |d| d.child(self.render_close_modal(is_ru, cx)))
    }
}

impl SmoothSayView {
    fn render_close_modal(&self, is_ru: bool, cx: &mut Context<Self>) -> Stateful<Div> {
        let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
        let remember = self.remember_close_choice;

        div()
            .id("close-modal-backdrop")
            .absolute()
            .inset_0()
            .bg(rgba(0x000000A8))
            .flex()
            .items_center()
            .justify_center()
            .child(
                div()
                    .w(px(420.0))
                    .bg(rgb(BG_CARD))
                    .border_1()
                    .border_color(rgba(BORDER_STRONG))
                    .rounded(px(14.0))
                    .p(px(20.0))
                    .flex()
                    .flex_col()
                    .gap(px(14.0))
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .gap(px(5.0))
                            .child(
                                div()
                                    .text_size(px(16.0))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .text_color(rgb(TEXT_PRIMARY))
                                    .child(t("Закрыть SmoothSay?", "Close SmoothSay?")),
                            )
                            .child(
                                div()
                                    .text_size(px(12.5))
                                    .text_color(rgb(TEXT_SECONDARY))
                                    .child(t(
                                        "Свернуть в системный трей (диктовка по горячей клавише продолжит работать) или закрыть программу полностью?",
                                        "Minimize to the system tray (global dictation hotkey keeps working) or quit completely?",
                                    )),
                            ),
                    )
                    .child(
                        div()
                            .id("close-remember-chk")
                            .flex()
                            .items_center()
                            .gap(px(8.0))
                            .cursor_pointer()
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.remember_close_choice = !this.remember_close_choice;
                                cx.notify();
                            }))
                            .child(
                                div()
                                    .w(px(16.0))
                                    .h(px(16.0))
                                    .rounded(px(4.0))
                                    .bg(if remember { rgb(EMERALD) } else { rgb(BG_INPUT) })
                                    .border_1()
                                    .border_color(if remember {
                                        rgb(EMERALD)
                                    } else {
                                        rgba(BORDER_STRONG)
                                    })
                                    .flex()
                                    .items_center()
                                    .justify_center()
                                    .when(remember, |d| {
                                        d.child(icon("icons/check.svg", 11.0, rgb(EMERALD_DARK_TEXT)))
                                    }),
                            )
                            .child(
                                div()
                                    .text_size(px(12.0))
                                    .text_color(rgb(TEXT_SECONDARY))
                                    .child(t(
                                        "Запомнить выбор (можно изменить в Настройках)",
                                        "Remember my choice (can be changed in Settings)",
                                    )),
                            ),
                    )
                    .child(
                        div()
                            .w_full()
                            .pt(px(4.0))
                            .flex()
                            .flex_wrap()
                            .items_center()
                            .justify_end()
                            .gap(px(8.0))
                            .child(secondary_btn(
                                "close-act-cancel",
                                None,
                                t("Отмена", "Cancel"),
                                cx.listener(|this, _, _, cx| {
                                    this.runtime.close_prompt_open.store(false, Ordering::SeqCst);
                                    this.remember_close_choice = false;
                                    cx.notify();
                                }),
                            ))
                            .child(danger_btn(
                                "close-act-quit",
                                None,
                                t("Выйти полностью", "Quit Completely"),
                                cx.listener(|this, _, _, cx| {
                                    if this.remember_close_choice {
                                        let mut s = this.runtime.settings_snapshot();
                                        s.close_behavior = "quit".into();
                                        this.runtime.save_settings(s);
                                    }
                                    this.runtime.close_prompt_open.store(false, Ordering::SeqCst);
                                    this.runtime.quit_requested_flag.store(true, Ordering::SeqCst);
                                    this.runtime.shutdown();
                                    cx.quit();
                                }),
                            ))
                            .child(primary_btn(
                                "close-act-tray",
                                None,
                                t("Свернуть в трей", "Minimize to Tray"),
                                cx.listener(|this, _, window, _cx| {
                                    if this.remember_close_choice {
                                        let mut s = this.runtime.settings_snapshot();
                                        s.close_behavior = "tray".into();
                                        this.runtime.save_settings(s);
                                    }
                                    this.runtime.close_prompt_open.store(false, Ordering::SeqCst);
                                    this.remember_close_choice = false;
                                    window.remove_window();
                                }),
                            )),
                    ),
            )
    }

    fn sidebar_nav_item(
        &self,
        tab: MainTab,
        icon_path: &'static str,
        label: &'static str,
        dot_color: Option<u32>,
        cx: &mut Context<Self>,
    ) -> Stateful<Div> {
        let active = self.active_tab == tab;
        div()
            .id(SharedString::from(format!("nav-{tab:?}")))
            .w_full()
            .h(px(34.0))
            .px(px(10.0))
            .rounded(px(8.0))
            .bg(if active { rgb(0x252530) } else { rgba(0x00000000) })
            .hover(|s| {
                if !active {
                    s.bg(rgba(0xFFFFFF0A))
                } else {
                    s
                }
            })
            .flex()
            .items_center()
            .gap(px(9.0))
            .cursor_pointer()
            .on_click(cx.listener(move |this, _, _, cx| {
                this.active_tab = tab;
                this.active_field = None;
                this.capturing_hotkey = false;
                cx.notify();
            }))
            .child(icon(
                icon_path,
                15.0,
                if active { rgb(EMERALD) } else { rgb(TEXT_SECONDARY) },
            ))
            .child(
                div()
                    .flex_1()
                    .text_size(px(13.0))
                    .font_weight(if active { FontWeight::SEMIBOLD } else { FontWeight::MEDIUM })
                    .text_color(if active { rgb(TEXT_PRIMARY) } else { rgb(TEXT_SECONDARY) })
                    .child(label),
            )
            .when_some(dot_color, |d, col| {
                d.child(div().w(px(7.0)).h(px(7.0)).rounded(px(99.0)).bg(rgb(col)))
            })
    }
}

fn sidebar_group(label: &'static str) -> Div {
    div()
        .px(px(10.0))
        .pb(px(4.0))
        .text_size(px(10.0))
        .font_weight(FontWeight::BOLD)
        .text_color(rgb(TEXT_MUTED))
        .child(label)
}

fn keystroke_to_win_vk(key: &str) -> Option<(u32, &'static str)> {
    match key {
        "f1" => Some((0x70, "F1")),
        "f2" => Some((0x71, "F2")),
        "f3" => Some((0x72, "F3")),
        "f4" => Some((0x73, "F4")),
        "f5" => Some((0x74, "F5")),
        "f6" => Some((0x75, "F6")),
        "f7" => Some((0x76, "F7")),
        "f8" => Some((0x77, "F8")),
        "f9" => Some((0x78, "F9")),
        "f10" => Some((0x79, "F10")),
        "f11" => Some((0x7A, "F11")),
        "f12" => Some((0x7B, "F12")),
        "space" => Some((0x20, "Space")),
        "tab" => Some((0x09, "Tab")),
        "insert" => Some((0x2D, "Insert")),
        "home" => Some((0x24, "Home")),
        "end" => Some((0x23, "End")),
        "pageup" => Some((0x21, "PageUp")),
        "pagedown" => Some((0x22, "PageDown")),
        "`" => Some((0xC0, "`")),
        _ => None,
    }
}
