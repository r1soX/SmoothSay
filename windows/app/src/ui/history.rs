use crate::theme::{
    card, danger_btn, page_header, pill_badge, primary_btn, secondary_btn, EMERALD, EMERALD_SOFT,
    TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::{ActiveField, SmoothSayView};
use gpui::{div, prelude::*, px, rgb, rgba, Context, Div, FontWeight, SharedString};
use std::sync::Arc;

pub fn render(view: &SmoothSayView, is_ru: bool, cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };

    let mut root = div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(14.0))
        .child(page_header(
            t("История и словарь", "History & Dictionary"),
            t(
                "Все локальные диктовки и пользовательские автозамены / термины",
                "Local dictation history and personal terminology / snippet dictionary",
            ),
        ))
        .child(view.segmented_tabs(
            "hist-tab",
            &[
                t("История", "History"),
                t("Словарь и сниппеты", "Dictionary & Snippets"),
            ],
            view.history_subtab,
            |this, idx| this.history_subtab = idx,
            cx,
        ));

    if view.history_subtab == 0 {
        let history = view.runtime.history_cache.lock().map(|g| g.clone()).unwrap_or_default();
        let rt_clear = Arc::clone(&view.runtime);

        root = root.child(
            div()
                .w_full()
                .flex()
                .items_center()
                .justify_between()
                .child(view.text_input_box(
                    "hist-search",
                    ActiveField::HistorySearch,
                    &view.history_search,
                    t("Поиск по истории…", "Search history…"),
                    false,
                    280.0,
                    cx,
                ))
                .when(!history.is_empty(), |d| {
                    d.child(danger_btn(
                        "hist-clear",
                        Some("icons/trash.svg"),
                        t("Очистить всё", "Clear All"),
                        move |_, _, _| rt_clear.clear_history(),
                    ))
                }),
        );

        let q = view.history_search.trim().to_lowercase();
        let filtered: Vec<_> = history
            .into_iter()
            .filter(|e| {
                q.is_empty()
                    || e.final_text.to_lowercase().contains(&q)
                    || e.raw_text.to_lowercase().contains(&q)
            })
            .collect();

        if filtered.is_empty() {
            root = root.child(card().child(
                div()
                    .text_size(px(12.5))
                    .text_color(rgb(TEXT_MUTED))
                    .child(t("История пуста.", "History is empty.")),
            ));
        } else {
            for (i, entry) in filtered.into_iter().enumerate() {
                let rt_cp = Arc::clone(&view.runtime);
                let rt_del = Arc::clone(&view.runtime);
                let txt = entry.final_text.clone();
                let id = entry.id.clone();

                root = root.child(
                    card()
                        .child(
                            div()
                                .text_size(px(13.0))
                                .text_color(rgb(TEXT_PRIMARY))
                                .child(entry.final_text),
                        )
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
                                                .text_size(px(11.0))
                                                .text_color(rgb(TEXT_MUTED))
                                                .child(entry.engine_name),
                                        )
                                        .when(entry.used_ai, |d| {
                                            d.child(pill_badge("AI", rgba(EMERALD_SOFT), rgb(EMERALD)))
                                        }),
                                )
                                .child(
                                    div()
                                        .flex()
                                        .items_center()
                                        .gap(px(6.0))
                                        .child(secondary_btn(
                                            SharedString::from(format!("h-cp-{i}")),
                                            Some("icons/copy.svg"),
                                            t("Копировать", "Copy"),
                                            move |_, _, _| rt_cp.copy_to_clipboard(&txt),
                                        ))
                                        .child(danger_btn(
                                            SharedString::from(format!("h-del-{i}")),
                                            Some("icons/trash.svg"),
                                            t("Удалить", "Delete"),
                                            move |_, _, _| rt_del.delete_history(&id),
                                        )),
                                ),
                        ),
                );
            }
        }
    } else {
        root = root.child(
            card()
                .child(
                    div()
                        .text_size(px(13.5))
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(rgb(TEXT_PRIMARY))
                        .child(t("Добавить правило / термин", "Add Term or Snippet")),
                )
                .child(
                    div()
                        .flex()
                        .flex_wrap()
                        .items_center()
                        .gap(px(8.0))
                        .child(view.text_input_box(
                            "dict-spoken",
                            ActiveField::DictSpoken,
                            &view.dict_spoken,
                            t("Произнесённая фраза", "Spoken phrase"),
                            false,
                            200.0,
                            cx,
                        ))
                        .child(div().text_size(px(13.0)).text_color(rgb(TEXT_MUTED)).child("→"))
                        .child(view.text_input_box(
                            "dict-repl",
                            ActiveField::DictReplacement,
                            &view.dict_replacement,
                            t("Замена / точное написание", "Replacement text"),
                            false,
                            230.0,
                            cx,
                        ))
                        .child(primary_btn(
                            "dict-add",
                            Some("icons/check.svg"),
                            t("Добавить", "Add"),
                            cx.listener(|this, _, _, cx| {
                                let s = this.dict_spoken.trim().to_string();
                                let r = this.dict_replacement.trim().to_string();
                                if !s.is_empty() && !r.is_empty() {
                                    this.runtime.upsert_dictionary(&s, &r);
                                    this.dict_spoken.clear();
                                    this.dict_replacement.clear();
                                    cx.notify();
                                }
                            }),
                        )),
                ),
        );

        let dict = view
            .runtime
            .dictionary_cache
            .lock()
            .map(|g| g.clone())
            .unwrap_or_default();

        if dict.is_empty() {
            root = root.child(card().child(
                div()
                    .text_size(px(12.5))
                    .text_color(rgb(TEXT_MUTED))
                    .child(t(
                        "Словарь пуст. Добавь имена, термины или сниппеты.",
                        "Dictionary is empty. Add names, terms, or snippets.",
                    )),
            ));
        } else {
            for (i, item) in dict.into_iter().enumerate() {
                let rt_del = Arc::clone(&view.runtime);
                let id = item.id.clone();
                root = root.child(card().child(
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
                                        .text_size(px(13.0))
                                        .text_color(rgb(TEXT_SECONDARY))
                                        .child(item.spoken),
                                )
                                .child(div().text_size(px(12.0)).text_color(rgb(TEXT_MUTED)).child("→"))
                                .child(
                                    div()
                                        .text_size(px(13.0))
                                        .font_weight(FontWeight::SEMIBOLD)
                                        .text_color(rgb(TEXT_PRIMARY))
                                        .child(item.replacement),
                                ),
                        )
                        .child(danger_btn(
                            SharedString::from(format!("d-del-{i}")),
                            Some("icons/trash.svg"),
                            t("Удалить", "Delete"),
                            move |_, _, _| rt_del.delete_dictionary(&id),
                        )),
                ));
            }
        }
    }

    root
}
