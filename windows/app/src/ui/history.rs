use crate::state::AppRuntime;
use crate::theme::{
    danger_button, page_header, pill_badge, primary_button, secondary_button, segmented_control,
    surface_card, EMERALD, EMERALD_SOFT, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::UiLocalState;
use egui::{RichText, Ui};
use std::sync::Arc;

pub fn render(ui: &mut Ui, runtime: &Arc<AppRuntime>, local: &mut UiLocalState, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };

    page_header(
        ui,
        t("История и словарь", "History & Dictionary"),
        t(
            "Все локальные диктовки и пользовательские автозамены / термины",
            "Local dictation history and personal terminology / snippet dictionary",
        ),
    );

    segmented_control(
        ui,
        &mut local.history_subtab,
        &[
            (0, t("История", "History")),
            (1, t("Словарь и сниппеты", "Dictionary & Snippets")),
        ],
    );
    ui.add_space(12.0);

    if local.history_subtab == 0 {
        render_history_tab(ui, runtime, local, is_ru);
    } else {
        render_dictionary_tab(ui, runtime, local, is_ru);
    }
}

fn render_history_tab(ui: &mut Ui, runtime: &Arc<AppRuntime>, local: &mut UiLocalState, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let history = runtime.history_cache.lock().map(|g| g.clone()).unwrap_or_default();

    ui.horizontal(|ui| {
        ui.add(
            egui::TextEdit::singleline(&mut local.history_search)
                .hint_text(t("Поиск по истории…", "Search history…"))
                .desired_width(260.0),
        );
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            if !history.is_empty() && danger_button(ui, t("Очистить всё", "Clear All")).clicked() {
                runtime.clear_history();
            }
        });
    });
    ui.add_space(10.0);

    let q = local.history_search.trim().to_lowercase();
    let filtered: Vec<_> = history
        .into_iter()
        .filter(|e| q.is_empty() || e.final_text.to_lowercase().contains(&q) || e.raw_text.to_lowercase().contains(&q))
        .collect();

    if filtered.is_empty() {
        surface_card(ui, |ui| {
            ui.label(RichText::new(t("История пуста.", "History is empty.")).size(12.5).color(TEXT_MUTED));
        });
        return;
    }

    for entry in filtered {
        surface_card(ui, |ui| {
            ui.label(RichText::new(&entry.final_text).size(13.0).color(TEXT_PRIMARY));
            ui.add_space(6.0);
            ui.horizontal(|ui| {
                ui.label(RichText::new(&entry.engine_name).size(11.0).color(TEXT_MUTED));
                if entry.used_ai {
                    pill_badge(ui, "AI", EMERALD_SOFT, EMERALD);
                }
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if danger_button(ui, t("Удалить", "Delete")).clicked() {
                        runtime.delete_history(&entry.id);
                    }
                    if secondary_button(ui, t("Копировать", "Copy")).clicked() {
                        runtime.copy_to_clipboard(&entry.final_text);
                    }
                });
            });
        });
        ui.add_space(6.0);
    }
}

fn render_dictionary_tab(ui: &mut Ui, runtime: &Arc<AppRuntime>, local: &mut UiLocalState, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };

    surface_card(ui, |ui| {
        ui.label(
            RichText::new(t("Добавить правило / термин", "Add Term or Snippet"))
                .size(13.5)
                .strong()
                .color(TEXT_PRIMARY),
        );
        ui.add_space(6.0);
        ui.horizontal(|ui| {
            ui.add(
                egui::TextEdit::singleline(&mut local.dict_spoken)
                    .hint_text(t("Произнесённая фраза", "Spoken phrase"))
                    .desired_width(180.0),
            );
            ui.label(RichText::new("→").color(TEXT_MUTED));
            ui.add(
                egui::TextEdit::singleline(&mut local.dict_replacement)
                    .hint_text(t("Замена / точное написание", "Replacement text"))
                    .desired_width(220.0),
            );
            if primary_button(ui, t("Добавить", "Add")).clicked() {
                let s = local.dict_spoken.trim().to_string();
                let r = local.dict_replacement.trim().to_string();
                if !s.is_empty() && !r.is_empty() {
                    runtime.upsert_dictionary(&s, &r);
                    local.dict_spoken.clear();
                    local.dict_replacement.clear();
                }
            }
        });
    });

    ui.add_space(10.0);
    let dict = runtime.dictionary_cache.lock().map(|g| g.clone()).unwrap_or_default();
    if dict.is_empty() {
        surface_card(ui, |ui| {
            ui.label(
                RichText::new(t(
                    "Словарь пуст. Добавь имена, термины или сниппеты.",
                    "Dictionary is empty. Add names, terms, or snippets.",
                ))
                .size(12.5)
                .color(TEXT_MUTED),
            );
        });
        return;
    }

    for item in dict {
        surface_card(ui, |ui| {
            ui.horizontal(|ui| {
                ui.label(RichText::new(&item.spoken).size(13.0).color(TEXT_SECONDARY));
                ui.label(RichText::new("→").color(TEXT_MUTED));
                ui.label(RichText::new(&item.replacement).size(13.0).strong().color(TEXT_PRIMARY));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if danger_button(ui, t("Удалить", "Delete")).clicked() {
                        runtime.delete_dictionary(&item.id);
                    }
                });
            });
        });
        ui.add_space(6.0);
    }
}
