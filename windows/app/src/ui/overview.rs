use crate::state::{AppRuntime, HudPhase};
use crate::theme::{
    keycap, page_header, pill_badge, pill_toggle, primary_button, secondary_button, section_title,
    surface_card, DANGER, EMERALD, EMERALD_SOFT, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY, WARNING,
};
use crate::ui::{MainTab, UiLocalState};
use egui::{Color32, RichText, Ui};
use smoothsay_core::models::default_stt_catalog;
use std::sync::Arc;

pub fn render(ui: &mut Ui, runtime: &Arc<AppRuntime>, local: &mut UiLocalState, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let mut settings = runtime.settings_snapshot();

    page_header(
        ui,
        t("Обзор", "Overview"),
        t(
            "Быстрый статус диктовки, активная модель и последние записи",
            "Live dictation status, active speech engine, and recent entries",
        ),
    );

    let has_stt = default_stt_catalog()
        .iter()
        .any(|m| runtime.is_model_installed(&m.id));
    if !has_stt {
        surface_card(ui, |ui| {
            ui.horizontal(|ui| {
                pill_badge(
                    ui,
                    t("Нужна модель", "Model needed"),
                    Color32::from_rgba_unmultiplied(245, 158, 11, 36),
                    WARNING,
                );
                ui.label(
                    RichText::new(t(
                        "Скачай TinyASR (38 МБ) или Whisper Large v3 Turbo в разделе «Модели и ИИ»",
                        "Download TinyASR (38 MB) or Whisper Large v3 Turbo in Models & AI",
                    ))
                    .size(12.5)
                    .color(TEXT_PRIMARY),
                );
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if primary_button(ui, t("Открыть модели", "Open Models")).clicked() {
                        local.set_tab(MainTab::Models);
                    }
                });
            });
        });
        ui.add_space(10.0);
    }

    // Status & Controls card
    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.vertical(|ui| {
                ui.horizontal(|ui| {
                    ui.label(
                        RichText::new(t("Голосовой ввод", "Voice Dictation"))
                            .size(15.0)
                            .strong()
                            .color(TEXT_PRIMARY),
                    );
                    if settings.is_enabled {
                        pill_badge(ui, t("Активен", "Active"), EMERALD_SOFT, EMERALD);
                    } else {
                        pill_badge(
                            ui,
                            t("Пауза", "Paused"),
                            Color32::from_rgba_unmultiplied(255, 255, 255, 18),
                            TEXT_SECONDARY,
                        );
                    }
                });
                ui.add_space(4.0);
                ui.horizontal(|ui| {
                    ui.label(
                        RichText::new(t("Зажми клавишу для диктовки:", "Hold key to dictate:"))
                            .size(12.0)
                            .color(TEXT_SECONDARY),
                    );
                    keycap(ui, &settings.hotkey_label);
                });
            });

            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if pill_toggle(ui, &mut settings.is_enabled).changed() {
                    runtime.save_settings(settings.clone());
                }
            });
        });

        ui.add_space(12.0);
        ui.separator();
        ui.add_space(10.0);

        let is_rec = runtime
            .hud
            .lock()
            .map(|h| h.phase == HudPhase::Recording)
            .unwrap_or(false);

        ui.horizontal(|ui| {
            let active_name = default_stt_catalog()
                .into_iter()
                .find(|m| m.id == settings.selected_model_id)
                .map(|m| m.display_name)
                .unwrap_or_else(|| settings.selected_model_id.clone());

            ui.label(RichText::new(t("Движок:", "Engine:")).size(12.0).color(TEXT_MUTED));
            ui.label(RichText::new(active_name).size(12.5).strong().color(TEXT_PRIMARY));

            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                let btn_label = if is_rec {
                    t("⏹ Остановить тест", "⏹ Stop Test")
                } else {
                    t("🎙 Тест диктовки", "🎙 Test Dictation")
                };
                let clicked = if is_rec {
                    ui.add(
                        egui::Button::new(RichText::new(btn_label).size(12.5).strong().color(Color32::WHITE))
                            .fill(DANGER)
                            .corner_radius(egui::CornerRadius::same(8))
                            .min_size(egui::Vec2::new(0.0, 30.0)),
                    )
                    .clicked()
                } else {
                    primary_button(ui, btn_label).clicked()
                };
                if clicked {
                    let rt = Arc::clone(runtime);
                    std::thread::spawn(move || {
                        let res = if is_rec {
                            rt.finish_dictation(false)
                        } else {
                            rt.begin_dictation()
                        };
                        if let Err(e) = res {
                            rt.set_error(Some(e));
                        }
                    });
                }
            });
        });
    });

    ui.add_space(14.0);

    // Recent dictations
    ui.horizontal(|ui| {
        section_title(ui, t("Последние диктовки", "Recent Dictations"));
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            if secondary_button(ui, t("Вся история", "Full History")).clicked() {
                local.set_tab(MainTab::History);
            }
        });
    });
    ui.add_space(6.0);

    let history = runtime.history_cache.lock().map(|g| g.clone()).unwrap_or_default();
    if history.is_empty() {
        surface_card(ui, |ui| {
            ui.label(
                RichText::new(t(
                    "Пока нет записей. Зажми горячую клавишу или нажми «Тест диктовки».",
                    "No dictations yet. Hold your hotkey or click Test Dictation.",
                ))
                .size(12.5)
                .color(TEXT_MUTED),
            );
        });
    } else {
        for item in history.iter().take(5) {
            surface_card(ui, |ui| {
                ui.horizontal(|ui| {
                    ui.label(RichText::new(&item.final_text).size(13.0).color(TEXT_PRIMARY));
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if secondary_button(ui, t("Копировать", "Copy")).clicked() {
                            runtime.copy_to_clipboard(&item.final_text);
                        }
                    });
                });
                ui.add_space(4.0);
                ui.horizontal(|ui| {
                    ui.label(RichText::new(&item.engine_name).size(11.0).color(TEXT_MUTED));
                    if item.used_ai {
                        pill_badge(ui, "AI", EMERALD_SOFT, EMERALD);
                    }
                });
            });
            ui.add_space(6.0);
        }
    }
}
