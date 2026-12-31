use crate::state::{AppRuntime, HudPhase};
use crate::theme::{
    card, chip_btn, divider, page_header, pill_toggle, primary_btn, secondary_btn, section_title,
    setting_row, BG_INPUT, BORDER_SUBTLE, DANGER, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::SmoothSayView;
use gpui::{div, prelude::*, px, rgb, rgba, Context, Div, FontWeight, SharedString};
use smoothsay_core::prompts::MeetingAITemplate;
use std::sync::atomic::Ordering;
use std::sync::Arc;

pub fn render(view: &SmoothSayView, is_ru: bool, cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };

    let mut root = div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(14.0))
        .child(page_header(
            t("Файлы и встречи", "Files & Meetings"),
            t(
                "Расшифровка аудио/видео файлов, запись созвонов и авто-папка",
                "Transcribe audio/video files, record meetings, and configure Watch Folder",
            ),
        ))
        .child(view.segmented_tabs(
            "files-tab",
            &[
                t("Очередь и текст", "Queue & Text"),
                t("Запись созвона", "Meeting Recorder"),
                t("Авто-папка", "Watch Folder"),
            ],
            view.files_subtab,
            |this, idx| this.files_subtab = idx,
            cx,
        ));

    match view.files_subtab {
        0 => {
            let busy = view.runtime.file_busy.load(Ordering::Relaxed);
            let rt_pick = Arc::clone(&view.runtime);
            root = root.child(card().child(
                div()
                    .w_full()
                    .flex()
                    .items_center()
                    .justify_between()
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .gap(px(3.0))
                            .child(
                                div()
                                    .text_size(px(14.5))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .text_color(rgb(TEXT_PRIMARY))
                                    .child(t("Расшифровка медиафайлов", "Media Transcription")),
                            )
                            .child(
                                div()
                                    .text_size(px(12.0))
                                    .text_color(rgb(TEXT_SECONDARY))
                                    .child(t(
                                        "WAV, MP3, M4A, MP4, OGG, FLAC — 100% локально",
                                        "WAV, MP3, M4A, MP4, OGG, FLAC — 100% offline",
                                    )),
                            ),
                    )
                    .child(if busy {
                        div()
                            .text_size(px(12.5))
                            .text_color(rgb(TEXT_SECONDARY))
                            .child(t("Расшифровка…", "Transcribing…"))
                            .into_any_element()
                    } else {
                        primary_btn(
                            "files-pick",
                            Some("icons/folder.svg"),
                            t("Выбрать файл…", "Choose File…"),
                            move |_, _, _| {
                                let rt = Arc::clone(&rt_pick);
                                std::thread::spawn(move || {
                                    if let Some(path) = rfd::FileDialog::new()
                                        .add_filter("Audio / Video", &["wav", "mp3", "m4a", "mp4", "ogg", "flac"])
                                        .pick_file()
                                    {
                                        rt.transcribe_file_async(path);
                                    }
                                });
                            },
                        )
                        .into_any_element()
                    }),
            ));

            if let Some(res) = view.runtime.file_result.lock().ok().and_then(|g| g.clone()) {
                let fmts = ["txt", "md", "srt", "vtt"];
                let active_fmt = fmts[view.selected_export_fmt.min(3)];
                let rt_copy = Arc::clone(&view.runtime);
                let text_copy = res.text.clone();
                let segs_copy = res.segments.clone();

                let rt_sum = Arc::clone(&view.runtime);
                let rt_act = Arc::clone(&view.runtime);
                let rt_eml = Arc::clone(&view.runtime);
                let t1 = res.text.clone();
                let t2 = res.text.clone();
                let t3 = res.text.clone();

                let mut fmt_row = div().flex().items_center().gap(px(5.0));
                for (i, f) in fmts.iter().enumerate() {
                    fmt_row = fmt_row.child(chip_btn(
                        SharedString::from(format!("fmt-{i}")),
                        f.to_uppercase(),
                        view.selected_export_fmt == i,
                        cx.listener(move |this, _, _, cx| {
                            this.selected_export_fmt = i;
                            cx.notify();
                        }),
                    ));
                }

                let ai_busy = view.runtime.file_ai_busy.load(Ordering::Relaxed);
                let ai_out = view.runtime.file_ai_output.lock().ok().and_then(|g| g.clone());

                let mut res_card = card()
                    .child(
                        div()
                            .w_full()
                            .flex()
                            .items_center()
                            .justify_between()
                            .child(section_title(format!(
                                "{}  ·  {:.1}s  ·  {}",
                                res.file_name, res.duration_seconds, res.engine_name
                            )))
                            .child(
                                div()
                                    .flex()
                                    .items_center()
                                    .gap(px(8.0))
                                    .child(fmt_row)
                                    .child(secondary_btn(
                                        "files-copy-out",
                                        Some("icons/copy.svg"),
                                        t("Копировать", "Copy"),
                                        move |_, _, _| {
                                            let out = AppRuntime::export_transcript(active_fmt, &text_copy, &segs_copy);
                                            rt_copy.copy_to_clipboard(&out);
                                        },
                                    )),
                            ),
                    )
                    .child(
                        div()
                            .w_full()
                            .p(px(12.0))
                            .rounded(px(8.0))
                            .bg(rgb(BG_INPUT))
                            .border_1()
                            .border_color(rgba(BORDER_SUBTLE))
                            .text_size(px(12.5))
                            .text_color(rgb(TEXT_PRIMARY))
                            .child(res.text),
                    )
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(8.0))
                            .when(ai_busy, |d| {
                                d.child(
                                    div()
                                        .text_size(px(12.0))
                                        .text_color(rgb(TEXT_SECONDARY))
                                        .child(t("ИИ анализирует…", "AI processing…")),
                                )
                            })
                            .when(!ai_busy, |d| {
                                d.child(secondary_btn(
                                    "tpl-sum",
                                    Some("icons/sparkles.svg"),
                                    t("Саммари", "Summary"),
                                    move |_, _, _| {
                                        rt_sum.run_file_ai_template_async(t1.clone(), MeetingAITemplate::Summary);
                                    },
                                ))
                                .child(secondary_btn(
                                    "tpl-act",
                                    Some("icons/check.svg"),
                                    t("Задачи", "Action Items"),
                                    move |_, _, _| {
                                        rt_act.run_file_ai_template_async(t2.clone(), MeetingAITemplate::ActionItems);
                                    },
                                ))
                                .child(secondary_btn(
                                    "tpl-eml",
                                    Some("icons/files.svg"),
                                    t("Письмо-итоги", "Follow-up Email"),
                                    move |_, _, _| {
                                        rt_eml.run_file_ai_template_async(t3.clone(), MeetingAITemplate::FollowUpEmail);
                                    },
                                ))
                            }),
                    );

                if let Some(ai_text) = ai_out {
                    let rt_ai_cp = Arc::clone(&view.runtime);
                    let cp = ai_text.clone();
                    res_card = res_card
                        .child(divider())
                        .child(
                            div()
                                .w_full()
                                .flex()
                                .items_center()
                                .justify_between()
                                .child(section_title(t("Результат ИИ", "AI Output")))
                                .child(secondary_btn(
                                    "files-copy-ai",
                                    Some("icons/copy.svg"),
                                    t("Копировать ИИ", "Copy AI"),
                                    move |_, _, _| rt_ai_cp.copy_to_clipboard(&cp),
                                )),
                        )
                        .child(
                            div()
                                .w_full()
                                .p(px(12.0))
                                .rounded(px(8.0))
                                .bg(rgb(BG_INPUT))
                                .border_1()
                                .border_color(rgba(BORDER_SUBTLE))
                                .text_size(px(12.5))
                                .text_color(rgb(TEXT_PRIMARY))
                                .child(ai_text),
                        );
                }

                root = root.child(res_card);
            }
        }
        1 => {
            let is_rec = view
                .runtime
                .hud
                .lock()
                .map(|h| h.phase == HudPhase::Recording)
                .unwrap_or(false);
            let rt_rec = Arc::clone(&view.runtime);
            root = root.child(
                card()
                    .child(
                        div()
                            .text_size(px(15.0))
                            .font_weight(FontWeight::SEMIBOLD)
                            .text_color(rgb(TEXT_PRIMARY))
                            .child(t("Запись созвона", "Meeting Recorder")),
                    )
                    .child(
                        div()
                            .text_size(px(12.5))
                            .text_color(rgb(TEXT_SECONDARY))
                            .child(t(
                                "Записывает разговор с микрофона и сохраняет расшифровку в историю для саммари и задач.",
                                "Records your meeting from microphone and saves transcript to history for summaries and action items.",
                            )),
                    )
                    .child(div().pt(px(4.0)).child(if is_rec {
                        div()
                            .id("meet-stop")
                            .h(px(34.0))
                            .px(px(14.0))
                            .rounded(px(8.0))
                            .bg(rgb(DANGER))
                            .self_start()
                            .flex()
                            .items_center()
                            .gap(px(6.0))
                            .cursor_pointer()
                            .on_click(move |_, _, _| {
                                let rt = Arc::clone(&rt_rec);
                                std::thread::spawn(move || {
                                    if let Err(e) = rt.finish_dictation(false) {
                                        rt.set_error(Some(e));
                                    }
                                });
                            })
                            .child(crate::theme::icon("icons/stop.svg", 14.0, rgb(0xFFFFFF)))
                            .child(
                                div()
                                    .text_size(px(12.5))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .text_color(rgb(0xFFFFFF))
                                    .child(t("Остановить и расшифровать", "Stop & Transcribe")),
                            )
                    } else {
                        primary_btn(
                            "meet-start",
                            Some("icons/mic.svg"),
                            t("Начать запись созвона", "Start Meeting Recording"),
                            move |_, _, _| {
                                let rt = Arc::clone(&rt_rec);
                                std::thread::spawn(move || {
                                    if let Err(e) = rt.begin_dictation() {
                                        rt.set_error(Some(e));
                                    }
                                });
                            },
                        )
                    })),
            );
        }
        _ => {
            let settings = view.runtime.settings_snapshot();
            let rt_t = Arc::clone(&view.runtime);
            let s_t = settings.clone();
            let rt_p = Arc::clone(&view.runtime);
            let s_p = settings.clone();

            let mut fmt_chips = div().flex().items_center().gap(px(6.0));
            for fmt in ["txt", "md", "srt", "vtt"] {
                let rt_f = Arc::clone(&view.runtime);
                let s_f = settings.clone();
                fmt_chips = fmt_chips.child(chip_btn(
                    SharedString::from(format!("wf-{fmt}")),
                    fmt.to_uppercase(),
                    settings.watch_folder_format == fmt,
                    move |_, _, _| {
                        let mut next = s_f.clone();
                        next.watch_folder_format = fmt.into();
                        rt_f.save_settings(next);
                    },
                ));
            }

            let folder_lbl = if settings.watch_folder_path.is_empty() {
                t("Папка не выбрана", "No folder selected").to_string()
            } else {
                settings.watch_folder_path.clone()
            };

            root = root.child(
                card()
                    .child(setting_row(
                        t("Авто-папка (Watch Folder)", "Watch Folder"),
                        Some(SharedString::from(t(
                            "Автоматически расшифровывать новые аудиофайлы в выбранной папке",
                            "Automatically transcribe new audio files dropped into a watched folder",
                        ))),
                        pill_toggle("wf-toggle", settings.watch_folder_enabled, move |_, _, _| {
                            let mut next = s_t.clone();
                            next.watch_folder_enabled = !next.watch_folder_enabled;
                            rt_t.save_settings(next);
                        }),
                    ))
                    .child(divider())
                    .child(setting_row(
                        t("Папка наблюдения", "Watched folder"),
                        Some(SharedString::from(folder_lbl)),
                        secondary_btn(
                            "wf-pick",
                            Some("icons/folder.svg"),
                            t("Выбрать папку…", "Choose Folder…"),
                            move |_, _, _| {
                                let rt = Arc::clone(&rt_p);
                                let s = s_p.clone();
                                std::thread::spawn(move || {
                                    if let Some(dir) = rfd::FileDialog::new().pick_folder() {
                                        let mut next = s;
                                        next.watch_folder_path = dir.to_string_lossy().to_string();
                                        rt.save_settings(next);
                                    }
                                });
                            },
                        ),
                    ))
                    .child(divider())
                    .child(setting_row(
                        t("Формат экспорта", "Export format"),
                        None,
                        fmt_chips,
                    )),
            );
        }
    }

    root
}
