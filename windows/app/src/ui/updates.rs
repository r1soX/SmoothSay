use crate::platform::open_url_in_browser;
use crate::theme::{
    card, page_header, pill_badge, pill_toggle, primary_btn, secondary_btn, section_title,
    setting_row, EMERALD, EMERALD_SOFT, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::SmoothSayView;
use gpui::{div, prelude::*, px, rgb, rgba, Context, Div, FontWeight};
use std::sync::atomic::Ordering;
use std::sync::Arc;

pub fn render(view: &SmoothSayView, is_ru: bool, _cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let settings = view.runtime.settings_snapshot();
    let checking = view.runtime.checking_updates.load(Ordering::Relaxed);

    let rt_auto = Arc::clone(&view.runtime);
    let s_auto = settings.clone();
    let rt_chk = Arc::clone(&view.runtime);
    let chk_lang = settings.ui_language.clone();

    let mut root = div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(14.0))
        .child(page_header(
            t("Обновления и о программе", "Updates & About"),
            t(
                "Проверка новых версий, история изменений и информация о SmoothSay",
                "Check for updates, release notes, and information about SmoothSay",
            ),
        ))
        .child(card().child(
            div()
                .w_full()
                .flex()
                .items_start()
                .justify_between()
                .gap(px(16.0))
                .child(
                    div()
                        .flex_1()
                        .flex()
                        .flex_col()
                        .gap(px(5.0))
                        .child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(8.0))
                                .child(
                                    div()
                                        .text_size(px(16.0))
                                        .font_weight(FontWeight::BOLD)
                                        .text_color(rgb(TEXT_PRIMARY))
                                        .child("SmoothSay"),
                                )
                                .child(pill_badge(
                                    format!("v{}", env!("CARGO_PKG_VERSION")),
                                    rgba(EMERALD_SOFT),
                                    rgb(EMERALD),
                                )),
                        )
                        .child(
                            div()
                                .text_size(px(12.5))
                                .text_color(rgb(TEXT_SECONDARY))
                                .child(t(
                                    "100% локальная голосовая диктовка, голосовой ИИ-редактор и расшифровка встреч для Windows x64 и macOS.",
                                    "100% offline voice dictation, inline AI voice editor, and meeting transcription for Windows x64 & macOS.",
                                )),
                        )
                        .child(
                            div()
                                .text_size(px(11.5))
                                .text_color(rgb(TEXT_MUTED))
                                .child(format!(
                                    "{}: {}  ·  MIT License",
                                    t("Папка данных", "Data folder"),
                                    view.runtime.data_dir.display()
                                )),
                        ),
                )
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(6.0))
                        .child(secondary_btn("open-gh", Some("icons/globe.svg"), "GitHub", |_, _, _| {
                            let _ = open_url_in_browser("https://github.com/r1soX/SmoothSay");
                        }))
                        .child(secondary_btn(
                            "open-rel",
                            Some("icons/download.svg"),
                            t("Релизы", "Releases"),
                            |_, _, _| {
                                let _ = open_url_in_browser("https://github.com/r1soX/SmoothSay/releases");
                            },
                        )),
                ),
        ))
        .child(card().child(setting_row(
            t("Автоматически проверять обновления", "Automatically check for updates"),
            None,
            div()
                .flex()
                .items_center()
                .gap(px(12.0))
                .child(pill_toggle("upd-auto", settings.auto_check_updates, move |_, _, _| {
                    let mut next = s_auto.clone();
                    next.auto_check_updates = !next.auto_check_updates;
                    rt_auto.save_settings(next);
                }))
                .child(if checking {
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(EMERALD))
                        .child(t("Проверка…", "Checking…"))
                        .into_any_element()
                } else {
                    primary_btn(
                        "upd-now",
                        Some("icons/updates.svg"),
                        t("Проверить сейчас", "Check Now"),
                        move |_, _, _| rt_chk.check_for_updates_async(chk_lang.clone()),
                    )
                    .into_any_element()
                }),
        )))
        .child(section_title(t("История обновлений", "Release Notes")));

    let releases = view
        .runtime
        .releases_cache
        .lock()
        .map(|g| g.clone())
        .unwrap_or_default();

    if releases.is_empty() {
        root = root.child(card().child(
            div()
                .text_size(px(12.5))
                .text_color(rgb(TEXT_MUTED))
                .child(t(
                    "Нажми «Проверить сейчас», чтобы загрузить актуальную историю изменений.",
                    "Click Check Now to load the latest changelog.",
                )),
        ));
    } else {
        for rel in releases.into_iter().take(6) {
            let body = if !rel.notes_markdown.trim().is_empty() {
                rel.notes_markdown
            } else {
                rel.notes
            };
            root = root.child(
                card()
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(8.0))
                            .child(
                                div()
                                    .text_size(px(14.0))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .text_color(rgb(TEXT_PRIMARY))
                                    .child(format!("v{}", rel.version)),
                            )
                            .child(
                                div()
                                    .text_size(px(11.5))
                                    .text_color(rgb(TEXT_MUTED))
                                    .child(rel.date),
                            ),
                    )
                    .when(!body.trim().is_empty(), |d| {
                        d.child(
                            div()
                                .text_size(px(12.0))
                                .text_color(rgb(TEXT_SECONDARY))
                                .child(body),
                        )
                    }),
            );
        }
    }

    root
}
