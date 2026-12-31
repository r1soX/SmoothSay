pub mod files;
pub mod history;
pub mod models;
pub mod overview;
pub mod settings;
pub mod updates;

use crate::state::{AppRuntime, HudPhase};
use crate::theme::{
    BG_CANVAS, BG_CARD_ALT, BG_SIDEBAR, BORDER_SUBTLE, DANGER, EMERALD, TEXT_MUTED, TEXT_PRIMARY,
    TEXT_SECONDARY, WARNING,
};
use egui::{Color32, CornerRadius, Frame, Margin, RichText, Stroke, Ui, Vec2};
use std::sync::Arc;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MainTab {
    Overview,
    Files,
    History,
    Models,
    Settings,
    Updates,
}

#[derive(Default)]
pub struct UiLocalState {
    pub active_tab: Option<MainTab>,
    pub files_subtab: usize,
    pub history_subtab: usize,
    pub history_search: String,
    pub dict_spoken: String,
    pub dict_replacement: String,
    pub show_other_whisper: bool,
    pub settings_subtab: usize,
    pub capturing_hotkey: bool,
    pub selected_export_fmt: usize,
}

impl UiLocalState {
    pub fn tab(&self) -> MainTab {
        self.active_tab.unwrap_or(MainTab::Overview)
    }
    pub fn set_tab(&mut self, t: MainTab) {
        self.active_tab = Some(t);
    }
}

pub fn render_main_ui(ctx: &egui::Context, runtime: &Arc<AppRuntime>, local: &mut UiLocalState) {
    let settings = runtime.settings_snapshot();
    let is_ru = settings.ui_language == "ru";
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };

    let is_recording = runtime
        .hud
        .lock()
        .map(|h| h.phase == HudPhase::Recording)
        .unwrap_or(false);
    let has_stt_model = runtime
        .downloaded_ids_cache
        .lock()
        .map(|ids| {
            smoothsay_core::models::default_stt_catalog()
                .iter()
                .any(|m| ids.contains(&m.id))
        })
        .unwrap_or(false);

    egui::SidePanel::left("smoothsay_sidebar")
        .resizable(false)
        .exact_width(214.0)
        .frame(
            Frame::NONE
                .fill(BG_SIDEBAR)
                .stroke(Stroke::new(1.0_f32, BORDER_SUBTLE))
                .inner_margin(Margin::symmetric(12, 16)),
        )
        .show(ctx, |ui| {
            ui.horizontal(|ui| {
                Frame::NONE
                    .fill(EMERALD)
                    .corner_radius(CornerRadius::same(7))
                    .inner_margin(Margin::symmetric(7, 3))
                    .show(ui, |ui| {
                        ui.label(
                            RichText::new("S")
                                .size(13.0)
                                .strong()
                                .color(Color32::from_rgb(5, 32, 22)),
                        );
                    });
                ui.label(RichText::new("SmoothSay").size(15.0).strong().color(TEXT_PRIMARY));
            });

            ui.add_space(18.0);
            sidebar_group_label(ui, t("РАБОТА", "WORKSPACE"));
            ui.add_space(4.0);
            sidebar_item(
                ui,
                local,
                MainTab::Overview,
                t("Обзор", "Overview"),
                if is_recording { Some(DANGER) } else { None },
            );
            sidebar_item(ui, local, MainTab::Files, t("Файлы и встречи", "Files & Meetings"), None);
            sidebar_item(
                ui,
                local,
                MainTab::History,
                t("История и словарь", "History & Dictionary"),
                None,
            );

            ui.add_space(16.0);
            sidebar_group_label(ui, t("СИСТЕМА", "SYSTEM"));
            ui.add_space(4.0);
            sidebar_item(
                ui,
                local,
                MainTab::Models,
                t("Модели и ИИ", "Models & AI"),
                if !has_stt_model { Some(WARNING) } else { None },
            );
            sidebar_item(ui, local, MainTab::Settings, t("Настройки", "Settings"), None);
            sidebar_item(ui, local, MainTab::Updates, t("Обновления", "Updates & About"), None);
        });

    egui::CentralPanel::default()
        .frame(
            Frame::NONE
                .fill(BG_CANVAS)
                .inner_margin(Margin::symmetric(24, 20)),
        )
        .show(ctx, |ui| {
            // Show top error banner if present
            if let Some(err) = runtime.last_error.lock().ok().and_then(|g| g.clone()) {
                Frame::NONE
                    .fill(Color32::from_rgba_unmultiplied(239, 68, 68, 28))
                    .stroke(Stroke::new(1.0_f32, Color32::from_rgba_unmultiplied(239, 68, 68, 80)))
                    .corner_radius(CornerRadius::same(10))
                    .inner_margin(Margin::symmetric(12, 8))
                    .show(ui, |ui| {
                        ui.horizontal(|ui| {
                            ui.label(RichText::new(format!("⚠ {err}")).size(12.0).color(Color32::from_rgb(252, 165, 165)));
                            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                if ui.small_button("✕").clicked() {
                                    runtime.set_error(None);
                                }
                            });
                        });
                    });
                ui.add_space(10.0);
            }

            egui::ScrollArea::vertical()
                .auto_shrink([false, false])
                .show(ui, |ui| match local.tab() {
                    MainTab::Overview => overview::render(ui, runtime, local, is_ru),
                    MainTab::Files => files::render(ui, runtime, local, is_ru),
                    MainTab::History => history::render(ui, runtime, local, is_ru),
                    MainTab::Models => models::render(ui, runtime, local, is_ru),
                    MainTab::Settings => settings::render(ui, runtime, local, is_ru),
                    MainTab::Updates => updates::render(ui, runtime, is_ru),
                });
        });
}

fn sidebar_group_label(ui: &mut Ui, label: &str) {
    ui.label(RichText::new(label).size(10.5).strong().color(TEXT_MUTED));
}

fn sidebar_item(
    ui: &mut Ui,
    local: &mut UiLocalState,
    tab: MainTab,
    label: &str,
    dot: Option<Color32>,
) {
    let active = local.tab() == tab;
    let desired = Vec2::new(ui.available_width(), 32.0);
    let (rect, resp) = ui.allocate_exact_size(desired, egui::Sense::click());
    if resp.clicked() {
        local.set_tab(tab);
    }

    let bg = if active {
        BG_CARD_ALT
    } else if resp.hovered() {
        Color32::from_rgba_unmultiplied(255, 255, 255, 10)
    } else {
        Color32::TRANSPARENT
    };
    ui.painter().rect_filled(rect, CornerRadius::same(8), bg);

    let text_color = if active { TEXT_PRIMARY } else { TEXT_SECONDARY };
    ui.painter().text(
        egui::pos2(rect.left() + 12.0, rect.center().y),
        egui::Align2::LEFT_CENTER,
        label,
        egui::FontId::proportional(13.0),
        text_color,
    );

    if let Some(dot_col) = dot {
        ui.painter()
            .circle_filled(egui::pos2(rect.right() - 12.0, rect.center().y), 4.0, dot_col);
    }
}
