use crate::platform::open_url_in_browser;
use crate::state::AppRuntime;
use crate::theme::{
    page_header, pill_badge, pill_toggle, primary_button, secondary_button, section_title,
    surface_card, EMERALD, EMERALD_SOFT, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use egui::{RichText, Ui};
use std::sync::atomic::Ordering;
use std::sync::Arc;

pub fn render(ui: &mut Ui, runtime: &Arc<AppRuntime>, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let mut settings = runtime.settings_snapshot();
    let checking = runtime.checking_updates.load(Ordering::Relaxed);

    page_header(
        ui,
        t("Обновления и о программе", "Updates & About"),
        t(
            "Проверка новых версий, история изменений и информация о SmoothSay",
            "Check for updates, release notes, and information about SmoothSay",
        ),
    );

    // About card
    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.vertical(|ui| {
                ui.horizontal(|ui| {
                    ui.label(RichText::new("SmoothSay").size(16.0).strong().color(TEXT_PRIMARY));
                    pill_badge(
                        ui,
                        &format!("v{}", env!("CARGO_PKG_VERSION")),
                        EMERALD_SOFT,
                        EMERALD,
                    );
                });
                ui.add_space(4.0);
                ui.label(
                    RichText::new(t(
                        "100% локальная голосовая диктовка, голосовой ИИ-редактор и расшифровка встреч для Windows x64 и macOS.",
                        "100% offline voice dictation, inline AI voice editor, and meeting transcription for Windows x64 & macOS.",
                    ))
                    .size(12.5)
                    .color(TEXT_SECONDARY),
                );
                ui.add_space(4.0);
                ui.label(
                    RichText::new(format!(
                        "{}: {}  ·  MIT License",
                        t("Папка данных", "Data folder"),
                        runtime.data_dir.display()
                    ))
                    .size(11.5)
                    .color(TEXT_MUTED),
                );
            });
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if secondary_button(ui, "GitHub").clicked() {
                    let _ = open_url_in_browser("https://github.com/r1soX/SmoothSay");
                }
                if secondary_button(ui, t("Релизы", "Releases")).clicked() {
                    let _ = open_url_in_browser("https://github.com/r1soX/SmoothSay/releases");
                }
            });
        });
    });

    ui.add_space(12.0);

    // Auto-check & manual check card
    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.label(
                RichText::new(t("Автоматически проверять обновления", "Automatically check for updates"))
                    .size(13.0)
                    .color(TEXT_PRIMARY),
            );
            if pill_toggle(ui, &mut settings.auto_check_updates).changed() {
                runtime.save_settings(settings.clone());
            }
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if checking {
                    ui.spinner();
                } else if primary_button(ui, t("Проверить сейчас", "Check Now")).clicked() {
                    runtime.check_for_updates_async(settings.ui_language.clone());
                }
            });
        });
    });

    ui.add_space(12.0);
    section_title(ui, t("История обновлений", "Release Notes"));
    ui.add_space(6.0);

    let releases = runtime.releases_cache.lock().map(|g| g.clone()).unwrap_or_default();
    if releases.is_empty() {
        surface_card(ui, |ui| {
            ui.label(
                RichText::new(t(
                    "Нажми «Проверить сейчас», чтобы загрузить актуальную историю изменений.",
                    "Click Check Now to load the latest changelog.",
                ))
                .size(12.5)
                .color(TEXT_MUTED),
            );
        });
    } else {
        for rel in releases.iter().take(6) {
            surface_card(ui, |ui| {
                ui.horizontal(|ui| {
                    ui.label(RichText::new(format!("v{}", rel.version)).size(14.0).strong().color(TEXT_PRIMARY));
                    ui.label(RichText::new(&rel.date).size(11.5).color(TEXT_MUTED));
                });
                let body = if !rel.notes_markdown.trim().is_empty() {
                    &rel.notes_markdown
                } else {
                    &rel.notes
                };
                if !body.trim().is_empty() {
                    ui.add_space(4.0);
                    ui.label(RichText::new(body).size(12.0).color(TEXT_SECONDARY));
                }
            });
            ui.add_space(6.0);
        }
    }
}
