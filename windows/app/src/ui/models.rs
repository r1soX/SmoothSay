use crate::platform::open_folder_in_explorer;
use crate::state::AppRuntime;
use crate::theme::{
    danger_button, page_header, pill_badge, primary_button, secondary_button, section_title,
    surface_card, EMERALD, EMERALD_SOFT, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::UiLocalState;
use egui::{Color32, RichText, Ui};
use smoothsay_core::models::{default_llm_catalog, default_stt_catalog, ModelDescriptor};
use std::sync::atomic::Ordering;
use std::sync::Arc;

pub fn render(ui: &mut Ui, runtime: &Arc<AppRuntime>, local: &mut UiLocalState, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let settings = runtime.settings_snapshot();
    let total_mb = runtime.total_storage_mb.load(Ordering::Relaxed);

    page_header(
        ui,
        t("Модели и ИИ", "Models & AI"),
        t(
            "Локальные модели распознавания речи и встроенный ИИ-редактор",
            "Offline speech recognition models and built-in local AI editor",
        ),
    );

    // Storage folder card
    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.vertical(|ui| {
                ui.label(
                    RichText::new(t("Папка моделей и движков", "Models & Runtimes Folder"))
                        .size(13.5)
                        .strong()
                        .color(TEXT_PRIMARY),
                );
                ui.label(
                    RichText::new(format!(
                        "{}  ·  {} MB",
                        runtime.models_dir.display(),
                        total_mb
                    ))
                    .size(11.5)
                    .color(TEXT_MUTED),
                );
            });
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if secondary_button(ui, t("Открыть папку", "Reveal Folder")).clicked() {
                    let _ = open_folder_in_explorer(&runtime.models_dir);
                }
            });
        });
    });

    ui.add_space(14.0);
    section_title(ui, t("Распознавание речи (рекомендуемые)", "Speech Recognition (Recommended)"));
    ui.add_space(6.0);

    let stt_all = default_stt_catalog();
    let recommended: Vec<_> = stt_all
        .iter()
        .filter(|m| m.is_recommended || m.id == settings.selected_model_id || runtime.is_model_installed(&m.id))
        .cloned()
        .collect();
    let others: Vec<_> = stt_all
        .iter()
        .filter(|m| !recommended.iter().any(|r| r.id == m.id))
        .cloned()
        .collect();

    for model in &recommended {
        render_model_row(ui, runtime, model, &settings.selected_model_id, false, is_ru);
        ui.add_space(6.0);
    }

    if !others.is_empty() {
        let toggle_lbl = if local.show_other_whisper {
            t("▾ Скрыть остальные модели Whisper", "▾ Hide other Whisper models")
        } else {
            t("▸ Показать остальные модели Whisper", "▸ Show other Whisper models")
        };
        if secondary_button(ui, toggle_lbl).clicked() {
            local.show_other_whisper = !local.show_other_whisper;
        }
        if local.show_other_whisper {
            ui.add_space(6.0);
            for model in &others {
                render_model_row(ui, runtime, model, &settings.selected_model_id, false, is_ru);
                ui.add_space(6.0);
            }
        }
    }

    ui.add_space(16.0);
    section_title(ui, t("Встроенный локальный ИИ (llama-server + Qwen2.5)", "Built-in Local AI (llama-server + Qwen2.5)"));
    ui.add_space(6.0);

    // Built-in llama-server runtime card
    let rt_installed = runtime.is_local_ai_runtime_installed();
    let rt_installing = runtime.installing_runtime.load(Ordering::Relaxed);
    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.vertical(|ui| {
                ui.horizontal(|ui| {
                    ui.label(
                        RichText::new(t("Встроенный ИИ-сервер (llama.cpp)", "Built-in AI Server (llama.cpp)"))
                            .size(14.0)
                            .strong()
                            .color(TEXT_PRIMARY),
                    );
                    if rt_installed {
                        pill_badge(ui, t("Установлен", "Installed"), EMERALD_SOFT, EMERALD);
                    }
                });
                ui.label(
                    RichText::new(t(
                        "Запускается автоматически рядом с программой, Ollama не требуется",
                        "Runs silently alongside SmoothSay — no external Ollama needed",
                    ))
                    .size(12.0)
                    .color(TEXT_SECONDARY),
                );
            });
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if rt_installing {
                    ui.spinner();
                    ui.label(RichText::new(t("Установка…", "Installing…")).size(12.0).color(TEXT_SECONDARY));
                } else if !rt_installed && primary_button(ui, t("Установить сервер", "Install Server")).clicked() {
                    runtime.install_local_ai_runtime_async();
                }
            });
        });
    });

    ui.add_space(8.0);
    for model in default_llm_catalog() {
        render_model_row(ui, runtime, &model, &settings.selected_llm_model_id, true, is_ru);
        ui.add_space(6.0);
    }
}

fn render_model_row(
    ui: &mut Ui,
    runtime: &Arc<AppRuntime>,
    model: &ModelDescriptor,
    selected_id: &str,
    is_llm: bool,
    is_ru: bool,
) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let installed = runtime.is_model_installed(&model.id);
    let is_active = selected_id == model.id && installed;
    let progress = runtime
        .download_progress
        .lock()
        .ok()
        .and_then(|m| m.get(&model.id).copied());

    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.vertical(|ui| {
                ui.horizontal(|ui| {
                    ui.label(RichText::new(&model.display_name).size(14.0).strong().color(TEXT_PRIMARY));
                    ui.label(
                        RichText::new(format!("{} MB", model.approximate_size_mb))
                            .size(11.5)
                            .color(TEXT_MUTED),
                    );
                    if model.is_recommended {
                        pill_badge(ui, t("Рекомендуется", "Recommended"), EMERALD_SOFT, EMERALD);
                    }
                    if is_active {
                        pill_badge(
                            ui,
                            t("Активна", "Active"),
                            Color32::from_rgba_unmultiplied(16, 185, 129, 64),
                            EMERALD,
                        );
                    }
                });
                ui.label(RichText::new(&model.summary).size(12.0).color(TEXT_SECONDARY));
            });

            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if let Some(p) = progress {
                    ui.add(
                        egui::ProgressBar::new(p)
                            .desired_width(130.0)
                            .text(format!("{}%", (p * 100.0).round() as u32)),
                    );
                } else if installed {
                    if danger_button(ui, t("Удалить", "Delete")).clicked() {
                        runtime.delete_model(model);
                    }
                    if !is_active && secondary_button(ui, t("Выбрать", "Select")).clicked() {
                        let mut next = runtime.settings_snapshot();
                        if is_llm {
                            next.selected_llm_model_id = model.id.clone();
                            next.ai_provider = "localLlama".into();
                        } else {
                            next.selected_model_id = model.id.clone();
                        }
                        runtime.save_settings(next);
                    }
                } else if primary_button(ui, t("Скачать", "Download")).clicked() {
                    runtime.download_model_async(model.clone());
                }
            });
        });
    });
}
