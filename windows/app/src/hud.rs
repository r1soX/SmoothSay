use crate::state::{AppRuntime, HudPhase, HudVisualState};
use crate::theme::{
    icon, DANGER, EMERALD, EMERALD_DARK_TEXT, EMERALD_SOFT, TEAL, TEXT_PRIMARY, WARNING,
};
use gpui::{
    canvas, div, point, prelude::*, px, rgb, rgba, Context, Div, FontWeight, IntoElement,
    PathBuilder, Render, Window,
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
            false,
        );

        let is_bottom = settings.hud_position == "bottom";
        let mut stage = div()
            .size_full()
            .bg(rgba(0x00000000))
            .flex()
            .justify_center();
        stage = if is_bottom {
            stage.items_end()
        } else {
            stage.items_start()
        };
        stage.child(capsule)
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
    _fill_window: bool,
) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let is_review = hud.phase == HudPhase::Review;
    let pill_radius = if is_review {
        16.0
    } else if hud.voice_edit && hud.phase == HudPhase::Recording {
        22.0
    } else {
        23.0
    };

    let mut capsule = div()
        .bg(rgba(0x111116F2))
        .border_1()
        .border_color(rgba(0xFFFFFF2E))
        .rounded(px(pill_radius))
        .px(px(16.0))
        .py(px(if is_review { 12.0 } else { 9.0 }))
        .flex()
        .flex_col()
        .items_center()
        .justify_center()
        .gap(px(7.0));

    if is_review {
        capsule = capsule.w(px(456.0));
    }

    match hud.phase {
        HudPhase::Review => {
            capsule = capsule.w_full().items_stretch().child(render_review_body(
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
        .w_full()
        .flex()
        .flex_wrap()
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
    let container = div().h(px(24.0)).flex().items_center().justify_center();

    match style {
        "voiceOrb" => {
            // Exact macOS VoiceOrbAnimation: pulsing cyan/emerald outer ring + glowing white-emerald core
            let breathe = 0.5 + 0.5 * (phase * 3.4).sin();
            let energy = lv.powf(0.55).max(0.15);
            let outer = 16.0 + 6.0 * energy + 1.5 * breathe;
            let core = 9.0 + 6.5 * energy;
            container.w(px(60.0)).child(
                div()
                    .w(px(outer))
                    .h(px(outer))
                    .rounded(px(99.0))
                    .border_2()
                    .border_color(rgba(0x06B6D4CC))
                    .bg(rgba(0x10B98126))
                    .flex()
                    .items_center()
                    .justify_center()
                    .child(
                        div()
                            .w(px(core))
                            .h(px(core))
                            .rounded(px(99.0))
                            .bg(rgb(EMERALD))
                            .border_1()
                            .border_color(rgba(0xFFFFFFCC)),
                    ),
            )
        }
        "pulseDots" => {
            // Exact macOS PulseDotsAnimation: 7 white dots traveling vertically in a wave
            let p = phase * 5.2;
            let energy = lv.powf(0.6).max(0.18);
            let mut row = container.w(px(64.0)).gap(px(4.5));
            for i in 0..7usize {
                let wave = 0.5 + 0.5 * (p - i as f32 * 0.65).sin();
                let center_w = 1.0 - (i as f32 - 3.0).abs() * 0.16;
                let d = 3.8 + 2.8 * wave * energy * center_w;
                let top_pad = (6.0 - wave * 5.5 * energy * center_w).max(0.0);
                row = row.child(
                    div()
                        .h(px(22.0))
                        .flex()
                        .items_start()
                        .pt(px(top_pad + 4.0))
                        .child(
                            div()
                                .w(px(d))
                                .h(px(d))
                                .rounded(px(99.0))
                                .bg(rgba(0xFFFFFFE6)),
                        ),
                );
            }
            row
        }
        "fluidWave" => {
            // Exact macOS FluidWaveAnimation: 3 continuous flowing sine-wave strokes on GPUI canvas!
            let p = phase * 4.2;
            let energy = lv.powf(0.6);
            container.w(px(66.0)).child(
                canvas(
                    |_, _, _| (),
                    move |bounds, _, window, _| {
                        let w = f32::from(bounds.size.width);
                        let h = f32::from(bounds.size.height);
                        let ox = f32::from(bounds.origin.x);
                        let oy = f32::from(bounds.origin.y);
                        let mid_y = oy + h * 0.5;
                        let amp = (h * 0.42 * energy).max(2.4);

                        let waves: [(f32, f32, f32, u32, f32); 3] = [
                            (amp, 2.2, p, 0x10B981F2, 2.2),
                            (amp * 0.72, 3.1, p * 1.35 + 1.2, 0x06B6D4C0, 1.7),
                            (amp * 0.45, 1.7, p * 0.8 + 2.4, 0xFFFFFFA6, 1.3),
                        ];
                        let steps = 28usize;
                        for (a, freq, ph, col, stroke_w) in waves {
                            let mut pb = PathBuilder::stroke(px(stroke_w));
                            for s in 0..=steps {
                                let prog = s as f32 / steps as f32;
                                let x = ox + prog * w;
                                let env = (prog * std::f32::consts::PI).sin();
                                let angle = prog * freq * std::f32::consts::TAU + ph;
                                let y = mid_y + (angle.sin() * env) * a;
                                if s == 0 {
                                    pb.move_to(point(px(x), px(y)));
                                } else {
                                    pb.line_to(point(px(x), px(y)));
                                }
                            }
                            if let Ok(path) = pb.build() {
                                window.paint_path(path, rgba(col));
                            }
                        }
                    },
                )
                .w(px(66.0))
                .h(px(24.0)),
            )
        }
        "spectrum" => {
            // Exact macOS SpectrumAnimation: 15 narrow emerald->cyan->blue equalizer bars
            let weights = [
                0.26f32, 0.42, 0.58, 0.74, 0.88, 0.96, 1.0, 0.94, 1.0, 0.96, 0.88, 0.74, 0.58,
                0.42, 0.26,
            ];
            let palette = [
                0x10B981u32, 0x10B981, 0x14B8A6, 0x14B8A6, 0x06B6D4, 0x06B6D4, 0x0EA5E9, 0x3B82F6,
                0x0EA5E9, 0x06B6D4, 0x06B6D4, 0x14B8A6, 0x14B8A6, 0x10B981, 0x10B981,
            ];
            let shaped = lv.powf(0.58);
            let mut row = container.w(px(66.0)).gap(px(2.0));
            for (idx, &w) in weights.iter().enumerate() {
                let ripple = 0.72 + 0.28 * (phase * 6.5 + idx as f32 * 0.75).sin();
                let h = (3.5 + 18.5 * shaped * w * ripple).clamp(3.5, 22.0);
                row = row.child(
                    div()
                        .w(px(2.4))
                        .h(px(h))
                        .rounded(px(99.0))
                        .bg(rgb(palette[idx])),
                );
            }
            row
        }
        _ => {
            // Exact macOS ClassicBarsAnimation: 9 crisp white bars
            let weights = [0.40f32, 0.66, 0.90, 1.0, 0.80, 1.0, 0.86, 0.62, 0.42];
            let shaped = lv.powf(0.65);
            let mut row = container.w(px(62.0)).gap(px(3.5));
            for (idx, &w) in weights.iter().enumerate() {
                let ripple = 0.84 + 0.16 * (phase * 5.0 + idx as f32 * 0.7).sin();
                let h = (4.0 + 18.0 * shaped * w * ripple).clamp(4.0, 22.0);
                row = row.child(
                    div()
                        .w(px(3.0))
                        .h(px(h))
                        .rounded(px(99.0))
                        .bg(rgba(0xFFFFFFEB)),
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
