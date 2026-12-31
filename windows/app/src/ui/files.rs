use crate::state::{AppRuntime, HudPhase};
use crate::theme::{
    page_header, pill_toggle, primary_button, secondary_button, section_title, segmented_control,
    surface_card, DANGER, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::UiLocalState;
use egui::{Color32, RichText, Ui};
use smoothsay_core::prompts::MeetingAITemplate;
use std::sync::atomic::Ordering;
use std::sync::Arc;

pub fn render(ui: &mut Ui, runtime: &Arc<AppRuntime>, local: &mut UiLocalState, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };

    page_header(
        ui,
        t("Файлы и встречи", "Files & Meetings"),
        t(
            "Расшифровка аудио/видео файлов, запись созвонов и авто-папка",
            "Transcribe audio/video files, record meetings, and configure Watch Folder",
        ),
    );

    segmented_control(
        ui,
        &mut local.files_subtab,
        &[
            (0, t("Очередь и текст", "Queue & Text")),
            (1, t("Запись созвона", "Meeting Recorder")),
            (2, t("Авто-папка", "Watch Folder")),
        ],
    );
    ui.add_space(12.0);

    match local.files_subtab {
        0 => render_queue_tab(ui, runtime, local, is_ru),
        1 => render_meeting_tab(ui, runtime, is_ru),
        _ => render_watch_folder_tab(ui, runtime, is_ru),
    }
}

fn render_queue_tab(ui: &mut Ui, runtime: &Arc<AppRuntime>, local: &mut UiLocalState, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let busy = runtime.file_busy.load(Ordering::Relaxed);

    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.vertical(|ui| {
                ui.label(
                    RichText::new(t("Расшифровка медиафайлов", "Media Transcription"))
                        .size(14.5)
                        .strong()
                        .color(TEXT_PRIMARY),
                );
                ui.label(
                    RichText::new(t(
                        "Поддерживаются WAV, MP3, M4A, MP4, OGG, FLAC — 100% локально",
                        "Supports WAV, MP3, M4A, MP4, OGG, FLAC — 100% offline",
                    ))
                    .size(12.0)
                    .color(TEXT_SECONDARY),
                );
            });
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if busy {
                    ui.spinner();
                    ui.label(RichText::new(t("Расшифровка…", "Transcribing…")).size(12.0).color(TEXT_SECONDARY));
                } else if primary_button(ui, t("Выбрать файл…", "Choose File…")).clicked() {
                    if let Some(path) = rfd::FileDialog::new()
                        .add_filter("Audio / Video", &["wav", "mp3", "m4a", "mp4", "ogg", "flac"])
                        .pick_file()
                    {
                        runtime.transcribe_file_async(path);
                    }
                }
            });
        });
    });

    if let Some(res) = runtime.file_result.lock().ok().and_then(|g| g.clone()) {
        ui.add_space(12.0);
        surface_card(ui, |ui| {
            ui.horizontal(|ui| {
                section_title(ui, &format!("{} ({:.1}s · {})", res.file_name, res.duration_seconds, res.engine_name));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let fmts = ["txt", "md", "srt", "vtt"];
                    let fmt = fmts[local.selected_export_fmt.min(3)];
                    if secondary_button(ui, t("Копировать", "Copy")).clicked() {
                        let out = AppRuntime::export_transcript(fmt, &res.text, &res.segments);
                        runtime.copy_to_clipboard(&out);
                    }
                    egui::ComboBox::from_id_salt("export_fmt")
                        .selected_text(fmt.to_uppercase())
                        .show_ui(ui, |ui| {
                            for (i, f) in fmts.iter().enumerate() {
                                ui.selectable_value(&mut local.selected_export_fmt, i, f.to_uppercase());
                            }
                        });
                });
            });
            ui.add_space(8.0);
            let mut txt = res.text.clone();
            ui.add(
                egui::TextEdit::multiline(&mut txt)
                    .desired_width(f32::INFINITY)
                    .desired_rows(6),
            );

            ui.add_space(10.0);
            ui.horizontal(|ui| {
                let ai_busy = runtime.file_ai_busy.load(Ordering::Relaxed);
                if ai_busy {
                    ui.spinner();
                    ui.label(RichText::new(t("ИИ анализирует…", "AI processing…")).size(12.0).color(TEXT_SECONDARY));
                } else {
                    if secondary_button(ui, t("✨ Саммари", "✨ Summary")).clicked() {
                        runtime.run_file_ai_template_async(res.text.clone(), MeetingAITemplate::Summary);
                    }
                    if secondary_button(ui, t("☑ Задачи", "☑ Action Items")).clicked() {
                        runtime.run_file_ai_template_async(res.text.clone(), MeetingAITemplate::ActionItems);
                    }
                    if secondary_button(ui, t("✉ Письмо-итоги", "✉ Follow-up Email")).clicked() {
                        runtime.run_file_ai_template_async(res.text.clone(), MeetingAITemplate::FollowUpEmail);
                    }
                }
            });

            if let Some(ai_out) = runtime.file_ai_output.lock().ok().and_then(|g| g.clone()) {
                ui.add_space(10.0);
                ui.separator();
                ui.add_space(8.0);
                ui.horizontal(|ui| {
                    section_title(ui, t("Результат ИИ", "AI Output"));
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if secondary_button(ui, t("Копировать ИИ", "Copy AI")).clicked() {
                            runtime.copy_to_clipboard(&ai_out);
                        }
                    });
                });
                let mut buf = ai_out;
                ui.add(
                    egui::TextEdit::multiline(&mut buf)
                        .desired_width(f32::INFINITY)
                        .desired_rows(5),
                );
            }
        });
    }
}

fn render_meeting_tab(ui: &mut Ui, runtime: &Arc<AppRuntime>, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let is_rec = runtime
        .hud
        .lock()
        .map(|h| h.phase == HudPhase::Recording)
        .unwrap_or(false);

    surface_card(ui, |ui| {
        ui.label(
            RichText::new(t("Запись созвона", "Meeting Recorder"))
                .size(15.0)
                .strong()
                .color(TEXT_PRIMARY),
        );
        ui.add_space(4.0);
        ui.label(
            RichText::new(t(
                "Записывает разговор с микрофона и сохраняет расшифровку в историю для саммари и задач.",
                "Records your meeting from microphone and saves transcript to history for summaries and action items.",
            ))
            .size(12.5)
            .color(TEXT_SECONDARY),
        );
        ui.add_space(12.0);

        let clicked = if is_rec {
            ui.add(
                egui::Button::new(
                    RichText::new(t("⏹ Остановить и расшифровать", "⏹ Stop & Transcribe"))
                        .size(12.5)
                        .strong()
                        .color(Color32::WHITE),
                )
                .fill(DANGER)
                .corner_radius(egui::CornerRadius::same(8))
                .min_size(egui::Vec2::new(0.0, 32.0)),
            )
            .clicked()
        } else {
            primary_button(ui, t("🎙 Начать запись созвона", "🎙 Start Meeting Recording")).clicked()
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
}

fn render_watch_folder_tab(ui: &mut Ui, runtime: &Arc<AppRuntime>, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let mut settings = runtime.settings_snapshot();
    let mut dirty = false;

    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.vertical(|ui| {
                ui.label(
                    RichText::new(t("Авто-папка (Watch Folder)", "Watch Folder"))
                        .size(15.0)
                        .strong()
                        .color(TEXT_PRIMARY),
                );
                ui.label(
                    RichText::new(t(
                        "Автоматически расшифровывать новые аудиофайлы в выбранной папке",
                        "Automatically transcribe new audio files dropped into a watched folder",
                    ))
                    .size(12.0)
                    .color(TEXT_SECONDARY),
                );
            });
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if pill_toggle(ui, &mut settings.watch_folder_enabled).changed() {
                    dirty = true;
                }
            });
        });

        ui.add_space(12.0);
        ui.horizontal(|ui| {
            let path_display = if settings.watch_folder_path.is_empty() {
                t("Папка не выбрана", "No folder selected").to_string()
            } else {
                settings.watch_folder_path.clone()
            };
            ui.label(RichText::new(path_display).size(12.0).color(TEXT_MUTED));
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if secondary_button(ui, t("Выбрать папку…", "Choose Folder…")).clicked() {
                    if let Some(dir) = rfd::FileDialog::new().pick_folder() {
                        settings.watch_folder_path = dir.to_string_lossy().to_string();
                        dirty = true;
                    }
                }
            });
        });

        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Формат экспорта:", "Export format:")).size(12.5).color(TEXT_SECONDARY));
            egui::ComboBox::from_id_salt("watch_fmt")
                .selected_text(settings.watch_folder_format.to_uppercase())
                .show_ui(ui, |ui| {
                    for fmt in ["txt", "md", "srt", "vtt"] {
                        if ui
                            .selectable_label(settings.watch_folder_format == fmt, fmt.to_uppercase())
                            .clicked()
                        {
                            settings.watch_folder_format = fmt.to_string();
                            dirty = true;
                        }
                    }
                });
        });
    });

    if dirty {
        runtime.save_settings(settings);
    }
}
