use crate::state::HudPhase;
use crate::theme::{
    card, divider, keycap, page_header, pill_badge, pill_toggle, primary_btn, secondary_btn,
    section_title, DANGER, EMERALD, EMERALD_SOFT, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
    WARNING, WARNING_SOFT,
};
use crate::ui::{MainTab, SmoothSayView};
use gpui::{div, prelude::*, px, rgb, rgba, Context, Div, FontWeight, SharedString};
use smoothsay_core::models::default_stt_catalog;
use std::sync::Arc;

pub fn render(view: &SmoothSayView, is_ru: bool, cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let settings = view.runtime.settings_snapshot();

    let has_stt = default_stt_catalog()
        .iter()
        .any(|m| view.runtime.is_model_installed(&m.id));
    let is_rec = view
        .runtime
        .hud
        .lock()
        .map(|h| h.phase == HudPhase::Recording)
        .unwrap_or(false);

    let active_engine_name = default_stt_catalog()
        .into_iter()
        .find(|m| m.id == settings.selected_model_id)
        .map(|m| m.display_name)
        .unwrap_or_else(|| settings.selected_model_id.clone());

    let rt_toggle = Arc::clone(&view.runtime);
    let settings_toggle = settings.clone();
    let rt_rec = Arc::clone(&view.runtime);

    let mut root = div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(14.0))
        .child(page_header(
            t("Обзор", "Overview"),
            t(
                "Быстрый статус диктовки, активная модель и последние записи",
                "Live dictation status, active speech engine, and recent entries",
            ),
        ));

    if !has_stt {
        root = root.child(
            card().child(
                div()
                    .w_full()
                    .flex()
                    .flex_wrap()
                    .items_center()
                    .justify_between()
                    .gap(px(12.0))
                    .child(
                        div()
                            .min_w(px(220.0))
                            .flex_1()
                            .flex()
                            .flex_wrap()
                            .items_center()
                            .gap(px(10.0))
                            .child(pill_badge(
                                t("Нужна модель", "Model needed"),
                                rgba(WARNING_SOFT),
                                rgb(WARNING),
                            ))
                            .child(
                                div()
                                    .min_w_0()
                                    .flex_1()
                                    .text_size(px(12.5))
                                    .text_color(rgb(TEXT_PRIMARY))
                                    .child(t(
                                        "Скачай TinyASR (38 МБ) или Whisper Large v3 Turbo в разделе «Модели и ИИ»",
                                        "Download TinyASR (38 MB) or Whisper Large v3 Turbo in Models & AI",
                                    )),
                            ),
                    )
                    .child(primary_btn(
                        "ov-open-models",
                        Some("icons/models.svg"),
                        t("Открыть модели", "Open Models"),
                        cx.listener(|this, _, _, cx| {
                            this.active_tab = MainTab::Models;
                            cx.notify();
                        }),
                    )),
            ),
        );
    }

    // Status & Test Dictation card
    let status_card = card()
        .child(
            div()
                .w_full()
                .flex()
                .items_center()
                .justify_between()
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(6.0))
                        .child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(8.0))
                                .child(
                                    div()
                                        .text_size(px(15.0))
                                        .font_weight(FontWeight::SEMIBOLD)
                                        .text_color(rgb(TEXT_PRIMARY))
                                        .child(t("Голосовой ввод", "Voice Dictation")),
                                )
                                .child(if settings.is_enabled {
                                    pill_badge(t("Активен", "Active"), rgba(EMERALD_SOFT), rgb(EMERALD))
                                } else {
                                    pill_badge(t("Пауза", "Paused"), rgba(0xFFFFFF18), rgb(TEXT_SECONDARY))
                                }),
                        )
                        .child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(7.0))
                                .child(
                                    div()
                                        .text_size(px(12.0))
                                        .text_color(rgb(TEXT_SECONDARY))
                                        .child(t("Зажми клавишу для диктовки:", "Hold key to dictate:")),
                                )
                                .child(keycap(settings.hotkey_label.clone())),
                        ),
                )
                .child(pill_toggle("ov-enable-toggle", settings.is_enabled, move |_, _, _| {
                    let mut next = settings_toggle.clone();
                    next.is_enabled = !next.is_enabled;
                    rt_toggle.save_settings(next);
                })),
        )
        .child(divider())
        .child(
            div()
                .w_full()
                .flex()
                .items_center()
                .justify_between()
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(8.0))
                        .child(
                            div()
                                .text_size(px(12.0))
                                .text_color(rgb(TEXT_MUTED))
                                .child(t("Движок:", "Engine:")),
                        )
                        .child(
                            div()
                                .text_size(px(13.0))
                                .font_weight(FontWeight::SEMIBOLD)
                                .text_color(rgb(TEXT_PRIMARY))
                                .child(active_engine_name),
                        ),
                )
                .child(if is_rec {
                    div()
                        .id("ov-stop-test")
                        .h(px(32.0))
                        .px(px(13.0))
                        .rounded(px(8.0))
                        .bg(rgb(DANGER))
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
                        .child(crate::theme::icon("icons/stop.svg", 13.5, rgb(0xFFFFFF)))
                        .child(
                            div()
                                .text_size(px(12.5))
                                .font_weight(FontWeight::SEMIBOLD)
                                .text_color(rgb(0xFFFFFF))
                                .child(t("Остановить тест", "Stop Test")),
                        )
                } else {
                    primary_btn(
                        "ov-start-test",
                        Some("icons/mic.svg"),
                        t("Тест диктовки", "Test Dictation"),
                        move |_, _, _| {
                            let rt = Arc::clone(&rt_rec);
                            std::thread::spawn(move || {
                                if let Err(e) = rt.begin_dictation() {
                                    rt.set_error(Some(e));
                                }
                            });
                        },
                    )
                }),
        );

    root = root.child(status_card);

    // Recent dictations header
    root = root.child(
        div()
            .w_full()
            .pt(px(4.0))
            .flex()
            .items_center()
            .justify_between()
            .child(section_title(t("Последние диктовки", "Recent Dictations")))
            .child(secondary_btn(
                "ov-all-history",
                Some("icons/history.svg"),
                t("Вся история", "Full History"),
                cx.listener(|this, _, _, cx| {
                    this.active_tab = MainTab::History;
                    cx.notify();
                }),
            )),
    );

    let history = view.runtime.history_cache.lock().map(|g| g.clone()).unwrap_or_default();
    if history.is_empty() {
        root = root.child(card().child(
            div()
                .text_size(px(12.5))
                .text_color(rgb(TEXT_MUTED))
                .child(t(
                    "Пока нет записей. Зажми горячую клавишу или нажми «Тест диктовки».",
                    "No dictations yet. Hold your hotkey or click Test Dictation.",
                )),
        ));
    } else {
        for (i, entry) in history.into_iter().take(5).enumerate() {
            let rt_copy = Arc::clone(&view.runtime);
            let txt = entry.final_text.clone();
            root = root.child(
                card()
                    .child(
                        div()
                            .w_full()
                            .flex()
                            .items_start()
                            .justify_between()
                            .gap(px(12.0))
                            .child(
                                div()
                                    .flex_1()
                                    .text_size(px(13.0))
                                    .text_color(rgb(TEXT_PRIMARY))
                                    .child(entry.final_text),
                            )
                            .child(secondary_btn(
                                SharedString::from(format!("ov-copy-{i}")),
                                Some("icons/copy.svg"),
                                t("Копировать", "Copy"),
                                move |_, _, _| rt_copy.copy_to_clipboard(&txt),
                            )),
                    )
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(8.0))
                            .child(
                                div()
                                    .text_size(px(11.0))
                                    .text_color(rgb(TEXT_MUTED))
                                    .child(entry.engine_name),
                            )
                            .when(entry.used_ai, |d| {
                                d.child(pill_badge("AI", rgba(EMERALD_SOFT), rgb(EMERALD)))
                            }),
                    ),
            );
        }
    }

    root
}
