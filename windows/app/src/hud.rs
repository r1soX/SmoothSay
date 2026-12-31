use crate::state::{AppRuntime, HudPhase, HudVisualState};
use crate::theme::{
    icon, DANGER, EMERALD, EMERALD_DARK_TEXT, EMERALD_SOFT, TEAL, TEXT_PRIMARY, WARNING,
};
use gpui::{
    div, prelude::*, px, rgb, rgba, Context, Div, FontWeight, IntoElement, Render, Window,
};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub struct HudWindowView {
    runtime: Arc<AppRuntime>,
    smoothed_level: f32,
    anim_start: Instant,
}

impl HudWindowView {
    pub fn new(runtime: Arc<AppRuntime>, cx: &mut Context<Self>) -> Self {
        cx.spawn(async move |this, cx| loop {
            cx.background_executor()
                .timer(Duration::from_millis(8))
                .await;
            let ok = this
                .update(cx, |view, cx| {
                    let target = view.runtime.audio_level();
                    view.smoothed_level += (target - view.smoothed_level) * 0.24;
                    cx.notify();
                })
                .is_ok();
            if !ok {
                break;
            }
        })
        .detach();
        Self {
            runtime,
            smoothed_level: 0.0,
            anim_start: Instant::now(),
        }
    }
}

impl Render for HudWindowView {
    fn render(&mut self, _window: &mut Window, _cx: &mut Context<Self>) -> impl IntoElement {
        let hud = self.runtime.hud.lock().map(|g| g.clone()).unwrap_or_default();
        let settings = self.runtime.settings_snapshot();
        let phase = self.anim_start.elapsed().as_secs_f32();

        let capsule = render_hud_capsule(
            &hud,
            &settings.hud_animation,
            settings.show_recording_timer,
            settings.ui_language == "ru",
            self.smoothed_level,
            phase,
            Some(Arc::clone(&self.runtime)),
            true,
        );

        div().size_full().bg(rgb(0x111116)).child(capsule)
    }
}

/// Renders the macOS oval/pill HUD capsule (used both in the real floating HUD and Settings live preview!).
#[allow(clippy::too_many_arguments)]
pub fn render_hud_capsule(
    hud: &HudVisualState,
    animation: &str,
    show_timer: bool,
    is_ru: bool,
    level: f32,
    phase: f32,
    runtime: Option<Arc<AppRuntime>>,
    fill_window: bool,
) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let is_review = hud.phase == HudPhase::Review;
    let pill_radius = if is_review {
        16.0
    } else if hud.voice_edit && hud.phase == HudPhase::Recording {
        20.0
    } else {
        22.0
    };

    let mut capsule = div()
        .bg(rgb(0x111116))
        .border_1()
        .border_color(rgba(0xFFFFFF2A))
        .rounded(px(pill_radius))
        .px(px(14.0))
        .py(px(if is_review { 11.0 } else { 8.0 }))
        .flex()
        .flex_col()
        .items_center()
        .justify_center()
        .gap(px(7.0));

    if fill_window {
        capsule = capsule.size_full();
    }

    match hud.phase {
        HudPhase::Review => {
            capsule = capsule.w(px(430.0)).items_stretch().child(render_review_body(
                hud,
                is_ru,
                runtime,
            ));
        }
        HudPhase::Transcribing | HudPhase::Polishing => {
            let lbl = if hud.phase == HudPhase::Polishing {
                t("Улучшение ИИ…", "Polishing…")
            } else {
                t("Распознавание…", "Transcribing…")
            };
            capsule = capsule.child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.0))
                    .child(icon("icons/sparkles.svg", 15.0, rgb(EMERALD)))
                    .child(
                        div()
                            .text_size(px(12.5))
                            .font_weight(FontWeight::SEMIBOLD)
                            .text_color(rgb(TEXT_PRIMARY))
                            .child(lbl),
                    ),
            );
        }
        _ => {
            if hud.voice_edit {
                capsule = capsule.child(
                    div()
                        .px(px(9.0))
                        .py(px(2.5))
                        .rounded(px(99.0))
                        .bg(rgba(EMERALD_SOFT))
                        .flex()
                        .items_center()
                        .gap(px(5.0))
                        .child(icon("icons/wand.svg", 11.5, rgb(EMERALD)))
                        .child(
                            div()
                                .text_size(px(11.0))
                                .font_weight(FontWeight::SEMIBOLD)
                                .text_color(rgb(EMERALD))
                                .child(t("Голосовое редактирование", "Voice Edit")),
                        ),
                );
            }

            let mut row = div()
                .flex()
                .items_center()
                .gap(px(10.0))
                .child(div().w(px(8.0)).h(px(8.0)).rounded(px(99.0)).bg(rgb(DANGER)))
                .child(render_voice_animation(animation, level, phase));

            if show_timer {
                let secs = hud.started_at.map(|s| s.elapsed().as_secs()).unwrap_or(0);
                row = row.child(
                    div()
                        .text_size(px(12.0))
                        .font_weight(FontWeight::MEDIUM)
                        .text_color(rgba(0xFFFFFFCC))
                        .child(format!("{:02}:{:02}", secs / 60, secs % 60)),
                );
            }

            capsule = capsule.child(row);
        }
    }

    capsule
}

fn render_review_body(
    hud: &HudVisualState,
    is_ru: bool,
    runtime: Option<Arc<AppRuntime>>,
) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let clean_raw = hud.raw_text.trim();
    let clean_ai = hud.ai_preview.as_deref().unwrap_or("").trim();
    let has_distinct_ai = !clean_ai.is_empty() && clean_ai != clean_raw;
    let has_cyrillic = clean_raw.chars().any(|c| ('\u{0400}'..='\u{04FF}').contains(&c));
    let translate_code = if has_cyrillic { "EN" } else { "RU" };

    let mut preview_col = div().flex().flex_col().gap(px(6.0));
    if has_distinct_ai {
        preview_col = preview_col
            .child(
                div()
                    .flex()
                    .items_start()
                    .gap(px(7.0))
                    .child(
                        div()
                            .px(px(6.5))
                            .py(px(1.5))
                            .rounded(px(99.0))
                            .bg(rgba(0x10B981C8))
                            .text_size(px(10.0))
                            .font_weight(FontWeight::BOLD)
                            .text_color(rgb(0xFFFFFF))
                            .flex_shrink_0()
                            .child(t("ИИ", "AI")),
                    )
                    .child(
                        div()
                            .text_size(px(12.5))
                            .font_weight(FontWeight::MEDIUM)
                            .text_color(rgb(0xFFFFFF))
                            .child(truncate_chars(clean_ai, 145)),
                    ),
            )
            .child(
                div()
                    .flex()
                    .items_start()
                    .gap(px(7.0))
                    .child(
                        div()
                            .px(px(6.5))
                            .py(px(1.5))
                            .rounded(px(99.0))
                            .bg(rgba(0xFFFFFF2A))
                            .text_size(px(10.0))
                            .font_weight(FontWeight::BOLD)
                            .text_color(rgba(0xFFFFFFD8))
                            .flex_shrink_0()
                            .child(t("Текст", "Raw")),
                    )
                    .child(
                        div()
                            .text_size(px(11.5))
                            .text_color(rgba(0xFFFFFFAA))
                            .child(truncate_chars(clean_raw, 125)),
                    ),
            );
    } else {
        let display_txt = if !clean_ai.is_empty() { clean_ai } else { clean_raw };
        preview_col = preview_col.child(
            div()
                .text_size(px(12.5))
                .font_weight(FontWeight::MEDIUM)
                .text_color(rgb(0xFFFFFF))
                .child(truncate_chars(display_txt, 160)),
        );
        if hud.is_ai_preparing {
            preview_col = preview_col.child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(5.0))
                    .child(icon("icons/sparkles.svg", 11.5, rgb(EMERALD)))
                    .child(
                        div()
                            .text_size(px(11.0))
                            .text_color(rgb(EMERALD))
                            .child(t("ИИ готовит вариант…", "Preparing AI rewrite…")),
                    ),
            );
        }
    }

    if let Some(ref err) = hud.ai_error {
        preview_col = preview_col.child(
            div()
                .flex()
                .items_center()
                .gap(px(5.0))
                .child(icon("icons/alert.svg", 11.5, rgb(WARNING)))
                .child(
                    div()
                        .text_size(px(11.0))
                        .text_color(rgb(WARNING))
                        .child(truncate_chars(err, 90)),
                ),
        );
    }

    let rt1 = runtime.clone();
    let rt2 = runtime.clone();
    let rt3 = runtime.clone();
    let rt4 = runtime;

    let actions = div()
        .flex()
        .items_center()
        .gap(px(6.0))
        .pt(px(2.0))
        .child(
            div()
                .id("hud-act-raw")
                .h(px(26.0))
                .px(px(9.0))
                .rounded(px(99.0))
                .bg(rgba(0xFFFFFF22))
                .hover(|s| s.bg(rgba(0xFFFFFF36)))
                .flex()
                .items_center()
                .gap(px(5.0))
                .cursor_pointer()
                .on_click(move |_, _, _| {
                    if let Some(rt) = rt1.clone() {
                        std::thread::spawn(move || { let _ = rt.choose_hud_action("raw"); });
                    }
                })
                .child(icon("icons/check.svg", 11.5, rgb(0xFFFFFF)))
                .child(
                    div()
                        .text_size(px(11.5))
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(rgb(0xFFFFFF))
                        .child(t("Как есть", "As is")),
                )
                .child(hud_keycap("1", false)),
        )
        .child(
            div()
                .id("hud-act-ai")
                .h(px(26.0))
                .px(px(9.0))
                .rounded(px(99.0))
                .bg(rgb(EMERALD))
                .hover(|s| s.bg(rgb(0x14C98D)))
                .flex()
                .items_center()
                .gap(px(5.0))
                .cursor_pointer()
                .on_click(move |_, _, _| {
                    if let Some(rt) = rt2.clone() {
                        std::thread::spawn(move || { let _ = rt.choose_hud_action("ai"); });
                    }
                })
                .child(icon("icons/sparkles.svg", 11.5, rgb(EMERALD_DARK_TEXT)))
                .child(
                    div()
                        .text_size(px(11.5))
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(rgb(EMERALD_DARK_TEXT))
                        .child(t("Улучшить", "Improve")),
                )
                .child(hud_keycap("2", true)),
        )
        .child(
            div()
                .id("hud-act-tr")
                .h(px(26.0))
                .px(px(9.0))
                .rounded(px(99.0))
                .bg(rgba(0x14B8A6C8))
                .hover(|s| s.bg(rgb(TEAL)))
                .flex()
                .items_center()
                .gap(px(5.0))
                .cursor_pointer()
                .on_click(move |_, _, _| {
                    if let Some(rt) = rt3.clone() {
                        std::thread::spawn(move || { let _ = rt.choose_hud_action("translate"); });
                    }
                })
                .child(icon("icons/globe.svg", 11.5, rgb(0xFFFFFF)))
                .child(
                    div()
                        .text_size(px(11.5))
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(rgb(0xFFFFFF))
                        .child(translate_code),
                )
                .child(hud_keycap("3", false)),
        )
        .child(div().flex_1())
        .child(
            div()
                .id("hud-act-cancel")
                .h(px(26.0))
                .px(px(8.0))
                .rounded(px(99.0))
                .bg(rgba(0xFFFFFF18))
                .hover(|s| s.bg(rgba(0xFFFFFF2E)))
                .flex()
                .items_center()
                .gap(px(4.0))
                .cursor_pointer()
                .on_click(move |_, _, _| {
                    if let Some(rt) = rt4.clone() {
                        std::thread::spawn(move || { let _ = rt.choose_hud_action("cancel"); });
                    }
                })
                .child(icon("icons/x.svg", 11.5, rgba(0xFFFFFFCC)))
                .child(hud_keycap("Esc", false)),
        );

    div()
        .flex()
        .flex_col()
        .gap(px(8.0))
        .child(preview_col)
        .child(actions)
}

fn hud_keycap(label: &'static str, on_light: bool) -> Div {
    div()
        .px(px(4.5))
        .py(px(0.5))
        .rounded(px(4.0))
        .bg(if on_light { rgba(0xFFFFFFD8) } else { rgba(0xFFFFFF22) })
        .text_size(px(9.5))
        .font_weight(FontWeight::BOLD)
        .text_color(if on_light { rgb(EMERALD_DARK_TEXT) } else { rgb(0xFFFFFF) })
        .child(label)
}

pub fn render_voice_animation(style: &str, level: f32, phase: f32) -> Div {
    let lv = level.clamp(0.0, 1.0);
    let container = div().h(px(22.0)).flex().items_center().justify_center();

    match style {
        "voiceOrb" => {
            let breathe = 0.5 * (phase * 5.0).sin();
            let core = 9.5 + lv * 8.0 + breathe * 0.8;
            let halo = core + 5.5 + lv * 2.5;
            container.w(px(32.0)).child(
                div()
                    .w(px(halo))
                    .h(px(halo))
                    .rounded(px(99.0))
                    .bg(rgba(0x10B98144))
                    .flex()
                    .items_center()
                    .justify_center()
                    .child(div().w(px(core)).h(px(core)).rounded(px(99.0)).bg(rgb(EMERALD))),
            )
        }
        "pulseDots" => {
            let weights = [0.65f32, 1.0, 0.88, 0.6];
            let mut row = container.gap(px(5.0));
            for (i, w) in weights.iter().enumerate() {
                let wave = ((phase * 7.0 - i as f32 * 0.7).sin() * 0.5 + 0.5) * (0.25 + lv * 0.75);
                let d = 4.8 + wave * *w * 5.2;
                row = row.child(
                    div()
                        .w(px(d))
                        .h(px(d))
                        .rounded(px(99.0))
                        .bg(rgb(EMERALD)),
                );
            }
            row
        }
        "fluidWave" => {
            let weights = [0.28f32, 0.58, 0.85, 1.0, 0.92, 1.0, 0.85, 0.58, 0.28];
            let mut row = container.gap(px(2.5));
            for (i, w) in weights.iter().enumerate() {
                let ripple = (phase * 9.0 + i as f32 * 0.65).sin() * 0.35 + 0.65;
                let h = 3.5 + lv * *w * ripple * 17.0;
                row = row.child(
                    div()
                        .w(px(2.5))
                        .h(px(h))
                        .rounded(px(99.0))
                        .bg(rgb(0x34D399)),
                );
            }
            row
        }
        "spectrum" => {
            let weights = [0.42f32, 0.68, 0.92, 1.0, 0.88, 0.64, 0.45];
            let mut row = container.gap(px(3.0));
            for (idx, w) in weights.iter().enumerate() {
                let ripple = (phase * 10.5 + idx as f32 * 0.9).sin() * 0.28 + 0.72;
                let h = 4.0 + lv * *w * ripple * 17.5;
                row = row.child(
                    div()
                        .w(px(3.0))
                        .h(px(h))
                        .rounded(px(99.0))
                        .bg(if idx % 2 == 0 { rgb(EMERALD) } else { rgb(0x34D399) }),
                );
            }
            row
        }
        _ => {
            let weights = [0.55f32, 0.85, 1.0, 0.82, 0.58];
            let mut row = container.gap(px(3.5));
            for (i, w) in weights.iter().enumerate() {
                let ripple = (phase * 9.5 + i as f32 * 0.85).sin() * 0.25 + 0.75;
                let h = 4.0 + lv * *w * ripple * 17.5;
                row = row.child(
                    div()
                        .w(px(3.5))
                        .h(px(h))
                        .rounded(px(99.0))
                        .bg(rgb(EMERALD)),
                );
            }
            row
        }
    }
}

fn truncate_chars(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        s.to_string()
    } else {
        let cut: String = s.chars().take(max.saturating_sub(1)).collect();
        format!("{cut}…")
    }
}
