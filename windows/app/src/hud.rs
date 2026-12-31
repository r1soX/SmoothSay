use crate::state::{AppRuntime, HudPhase, HudVisualState};
use crate::theme::{EMERALD, EMERALD_SOFT, TEAL, TEXT_PRIMARY, WARNING};
use egui::{
    Color32, CornerRadius, Frame, Margin, Pos2, Rect, RichText, Stroke, Ui, Vec2, ViewportBuilder,
    ViewportId,
};
use std::sync::Arc;

/// Renders the native transparent, always-on-top floating HUD window when active.
pub fn render_floating_hud_viewport(ctx: &egui::Context, runtime: &Arc<AppRuntime>) {
    let hud = runtime.hud.lock().map(|g| g.clone()).unwrap_or_default();
    if hud.phase == HudPhase::Hidden {
        return;
    }

    let settings = runtime.settings_snapshot();
    let is_review = hud.phase == HudPhase::Review;
    let (w, h) = if is_review {
        (444.0, 196.0)
    } else if hud.voice_edit && hud.phase == HudPhase::Recording {
        (240.0, 82.0)
    } else if hud.phase == HudPhase::Transcribing || hud.phase == HudPhase::Polishing {
        (196.0, 52.0)
    } else if settings.show_recording_timer {
        (158.0, 52.0)
    } else {
        (114.0, 52.0)
    };

    // Position centered horizontally at top or bottom of primary monitor
    let screen = ctx.input(|i| i.viewport().monitor_size).unwrap_or(Vec2::new(1920.0, 1080.0));
    let x = ((screen.x - w) * 0.5).max(16.0);
    let y = if settings.hud_position == "bottom" {
        (screen.y - h - 76.0).max(24.0)
    } else {
        36.0
    };

    let builder = ViewportBuilder::default()
        .with_title("SmoothSay HUD")
        .with_inner_size([w, h])
        .with_position([x, y])
        .with_decorations(false)
        .with_transparent(true)
        .with_always_on_top()
        .with_taskbar(false)
        .with_resizable(false)
        .with_active(false)
        .with_mouse_passthrough(!is_review);

    let rt = Arc::clone(runtime);
    ctx.show_viewport_immediate(ViewportId::from_hash_of("smoothsay_hud"), builder, |hud_ctx, _| {
        let level = rt.audio_level();
        if hud.phase == HudPhase::Recording || hud.phase == HudPhase::Transcribing || hud.phase == HudPhase::Polishing {
            hud_ctx.request_repaint_after(std::time::Duration::from_millis(33));
        }

        egui::CentralPanel::default()
            .frame(Frame::NONE.fill(Color32::TRANSPARENT))
            .show(hud_ctx, |ui| {
                ui.centered_and_justified(|ui| {
                    draw_hud_capsule(
                        ui,
                        &hud,
                        &settings.hud_animation,
                        settings.show_recording_timer,
                        settings.ui_language == "ru",
                        level,
                        Some(&rt),
                    );
                });
            });
    });
}

/// Draws the frosted-glass HUD capsule (used both in the real floating HUD and Settings live preview!).
pub fn draw_hud_capsule(
    ui: &mut Ui,
    hud: &HudVisualState,
    animation: &str,
    show_timer: bool,
    is_ru: bool,
    level: f32,
    runtime: Option<&Arc<AppRuntime>>,
) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let is_review = hud.phase == HudPhase::Review;
    let radius = if is_review { 16 } else { 24 };

    Frame::NONE
        .fill(Color32::from_rgba_unmultiplied(18, 18, 22, 238))
        .stroke(Stroke::new(1.0_f32, Color32::from_rgba_unmultiplied(255, 255, 255, 42)))
        .corner_radius(CornerRadius::same(radius))
        .inner_margin(Margin::symmetric(14, if is_review { 11 } else { 9 }))
        .show(ui, |ui| {
            match hud.phase {
                HudPhase::Review => {
                    draw_review_card(ui, hud, is_ru, runtime);
                }
                HudPhase::Transcribing | HudPhase::Polishing => {
                    ui.horizontal(|ui| {
                        ui.spinner();
                        let lbl = if hud.phase == HudPhase::Polishing {
                            t("Улучшение ИИ…", "Polishing…")
                        } else {
                            t("Распознавание…", "Transcribing…")
                        };
                        ui.label(RichText::new(lbl).size(12.5).strong().color(TEXT_PRIMARY));
                    });
                }
                _ => {
                    ui.vertical_centered(|ui| {
                        if hud.voice_edit {
                            Frame::NONE
                                .fill(EMERALD_SOFT)
                                .corner_radius(CornerRadius::same(99))
                                .inner_margin(Margin::symmetric(8, 2))
                                .show(ui, |ui| {
                                    ui.label(
                                        RichText::new(t("⚡ Голосовое редактирование", "⚡ Voice Edit"))
                                            .size(11.0)
                                            .strong()
                                            .color(EMERALD),
                                    );
                                });
                            ui.add_space(4.0);
                        }

                        ui.horizontal(|ui| {
                            // Red recording dot
                            let (dot_rect, _) = ui.allocate_exact_size(Vec2::splat(10.0), egui::Sense::hover());
                            ui.painter().circle_filled(
                                dot_rect.center(),
                                4.0,
                                Color32::from_rgb(239, 68, 68),
                            );

                            // Voice-reactive GPU animation
                            draw_voice_animation(ui, animation, level);

                            if show_timer {
                                let secs = hud
                                    .started_at
                                    .map(|s| s.elapsed().as_secs())
                                    .unwrap_or(0);
                                let timer_str = format!("{:02}:{:02}", secs / 60, secs % 60);
                                ui.label(
                                    RichText::new(timer_str)
                                        .size(12.0)
                                        .monospace()
                                        .color(Color32::from_rgba_unmultiplied(255, 255, 255, 200)),
                                );
                            }
                        });
                    });
                }
            }
        });
}

fn draw_review_card(
    ui: &mut Ui,
    hud: &HudVisualState,
    is_ru: bool,
    runtime: Option<&Arc<AppRuntime>>,
) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let clean_raw = hud.raw_text.trim();
    let clean_ai = hud.ai_preview.as_deref().unwrap_or("").trim();
    let has_distinct_ai = !clean_ai.is_empty() && clean_ai != clean_raw;
    let has_cyrillic = clean_raw.chars().any(|c| ('\u{0400}'..='\u{04FF}').contains(&c));
    let translate_code = if has_cyrillic { "EN" } else { "RU" };

    ui.set_min_width(406.0);
    ui.vertical(|ui| {
        if has_distinct_ai {
            ui.horizontal_wrapped(|ui| {
                Frame::NONE
                    .fill(Color32::from_rgba_unmultiplied(16, 185, 129, 190))
                    .corner_radius(CornerRadius::same(99))
                    .inner_margin(Margin::symmetric(6, 1))
                    .show(ui, |ui| {
                        ui.label(RichText::new(t("ИИ", "AI")).size(10.0).strong().color(Color32::WHITE));
                    });
                ui.label(
                    RichText::new(truncate_chars(clean_ai, 140))
                        .size(12.5)
                        .color(Color32::WHITE),
                );
            });
            ui.add_space(4.0);
            ui.horizontal_wrapped(|ui| {
                Frame::NONE
                    .fill(Color32::from_rgba_unmultiplied(255, 255, 255, 45))
                    .corner_radius(CornerRadius::same(99))
                    .inner_margin(Margin::symmetric(6, 1))
                    .show(ui, |ui| {
                        ui.label(RichText::new(t("Текст", "Raw")).size(10.0).strong().color(Color32::WHITE));
                    });
                ui.label(
                    RichText::new(truncate_chars(clean_raw, 120))
                        .size(11.5)
                        .color(Color32::from_rgba_unmultiplied(255, 255, 255, 175)),
                );
            });
        } else {
            ui.label(
                RichText::new(truncate_chars(if !clean_ai.is_empty() { clean_ai } else { clean_raw }, 160))
                    .size(12.5)
                    .color(Color32::WHITE),
            );
            if hud.is_ai_preparing {
                ui.add_space(3.0);
                ui.horizontal(|ui| {
                    ui.spinner();
                    ui.label(
                        RichText::new(t("ИИ готовит вариант…", "Preparing AI rewrite…"))
                            .size(11.0)
                            .color(EMERALD),
                    );
                });
            }
        }

        if let Some(ref err) = hud.ai_error {
            ui.add_space(3.0);
            ui.label(RichText::new(format!("⚠ {err}")).size(11.0).color(WARNING));
        }

        ui.add_space(8.0);
        ui.horizontal(|ui| {
            let b1 = egui::Button::new(
                RichText::new(format!("✓ {} [1]", t("Как есть", "As is")))
                    .size(11.5)
                    .color(Color32::WHITE),
            )
            .fill(Color32::from_rgba_unmultiplied(255, 255, 255, 36))
            .corner_radius(CornerRadius::same(99));
            if ui.add(b1).clicked() {
                if let Some(rt) = runtime {
                    let rt_c = Arc::clone(rt);
                    std::thread::spawn(move || { let _ = rt_c.choose_hud_action("raw"); });
                }
            }

            let b2 = egui::Button::new(
                RichText::new(format!("✨ {} [2]", t("Улучшить", "Improve")))
                    .size(11.5)
                    .strong()
                    .color(Color32::from_rgb(5, 32, 22)),
            )
            .fill(EMERALD)
            .corner_radius(CornerRadius::same(99));
            if ui.add(b2).clicked() {
                if let Some(rt) = runtime {
                    let rt_c = Arc::clone(rt);
                    std::thread::spawn(move || { let _ = rt_c.choose_hud_action("ai"); });
                }
            }

            let b3 = egui::Button::new(
                RichText::new(format!("🌐 {translate_code} [3]"))
                    .size(11.5)
                    .color(Color32::WHITE),
            )
            .fill(Color32::from_rgba_unmultiplied(TEAL.r(), TEAL.g(), TEAL.b(), 195))
            .corner_radius(CornerRadius::same(99));
            if ui.add(b3).clicked() {
                if let Some(rt) = runtime {
                    let rt_c = Arc::clone(rt);
                    std::thread::spawn(move || { let _ = rt_c.choose_hud_action("translate"); });
                }
            }

            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                let bx = egui::Button::new(
                    RichText::new("✕ Esc").size(11.0).color(Color32::from_rgba_unmultiplied(255, 255, 255, 190)),
                )
                .fill(Color32::from_rgba_unmultiplied(255, 255, 255, 26))
                .corner_radius(CornerRadius::same(99));
                if ui.add(bx).clicked() {
                    if let Some(rt) = runtime {
                        let rt_c = Arc::clone(rt);
                        std::thread::spawn(move || { let _ = rt_c.choose_hud_action("cancel"); });
                    }
                }
            });
        });
    });
}

/// GPU-painted voice-reactive HUD waveform animations (5 styles matching macOS).
pub fn draw_voice_animation(ui: &mut Ui, style: &str, level: f32) {
    let lv = level.clamp(0.0, 1.0);
    let size = Vec2::new(58.0, 24.0);
    let (rect, _) = ui.allocate_exact_size(size, egui::Sense::hover());
    let painter = ui.painter();
    let cy = rect.center().y;

    match style {
        "voiceOrb" => {
            let r = 6.0 + lv * 5.0;
            painter.circle_filled(
                rect.center(),
                r + 4.0,
                Color32::from_rgba_unmultiplied(16, 185, 129, (60.0 + lv * 100.0) as u8),
            );
            painter.circle_filled(rect.center(), r, EMERALD);
        }
        "pulseDots" => {
            let weights = [0.65f32, 1.0, 0.88, 0.6];
            let spacing = 12.0;
            let start_x = rect.center().x - spacing * 1.5;
            for (i, &w) in weights.iter().enumerate() {
                let x = start_x + i as f32 * spacing;
                let y = cy - lv * w * 6.0;
                let r = 2.8 + lv * w * 1.6;
                painter.circle_filled(
                    Pos2::new(x, y),
                    r,
                    Color32::from_rgba_unmultiplied(16, 185, 129, (120.0 + lv * 135.0) as u8),
                );
            }
        }
        "fluidWave" => {
            let amp = 1.5 + lv * 8.5;
            let steps = 20;
            let mut pts = Vec::with_capacity(steps + 1);
            for i in 0..=steps {
                let t = i as f32 / steps as f32;
                let x = rect.left() + 2.0 + t * (rect.width() - 4.0);
                let env = (t * std::f32::consts::PI).sin();
                let y = cy + (t * std::f32::consts::TAU * 2.0).sin() * amp * env;
                pts.push(Pos2::new(x, y));
            }
            painter.add(egui::Shape::line(pts, Stroke::new(2.2_f32, EMERALD)));
        }
        "spectrum" => {
            let weights = [0.42f32, 0.68, 0.92, 1.0, 0.88, 0.64, 0.45];
            let bar_w = 3.0;
            let gap = 4.5;
            let total_w = weights.len() as f32 * bar_w + (weights.len() - 1) as f32 * gap;
            let start_x = rect.center().x - total_w * 0.5;
            for (i, &w) in weights.iter().enumerate() {
                let h = 4.0 + lv * w * 17.0;
                let x = start_x + i as f32 * (bar_w + gap);
                let bar = Rect::from_min_size(Pos2::new(x, cy - h * 0.5), Vec2::new(bar_w, h));
                let col = if i % 2 == 0 { EMERALD } else { Color32::from_rgb(52, 211, 153) };
                painter.rect_filled(bar, 1.5, col);
            }
        }
        _ => {
            // classicBars
            let weights = [0.55f32, 0.85, 1.0, 0.82, 0.58];
            let bar_w = 3.5;
            let gap = 5.5;
            let total_w = weights.len() as f32 * bar_w + (weights.len() - 1) as f32 * gap;
            let start_x = rect.center().x - total_w * 0.5;
            for (i, &w) in weights.iter().enumerate() {
                let h = 4.0 + lv * w * 17.0;
                let x = start_x + i as f32 * (bar_w + gap);
                let bar = Rect::from_min_size(Pos2::new(x, cy - h * 0.5), Vec2::new(bar_w, h));
                painter.rect_filled(bar, 2.0, EMERALD);
            }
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
