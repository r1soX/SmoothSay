use crate::platform::open_folder_in_explorer;
use crate::theme::{
    card, danger_btn, page_header, pill_badge, primary_btn, secondary_btn, section_title,
    BG_INPUT, EMERALD, EMERALD_SOFT, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::SmoothSayView;
use gpui::{div, prelude::*, px, rgb, rgba, Context, Div, FontWeight, SharedString};
use smoothsay_core::domain::STTEngineKind;
use smoothsay_core::models::{default_llm_catalog, default_stt_catalog, ModelDescriptor};
use std::sync::atomic::Ordering;
use std::sync::Arc;

pub fn render(view: &SmoothSayView, is_ru: bool, cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let settings = view.runtime.settings_snapshot();
    let total_mb = view.runtime.total_storage_mb.load(Ordering::Relaxed);
    let models_dir = view.runtime.models_dir.clone();

    let mut root = div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(14.0))
        .child(page_header(
            t("Модели и ИИ", "Models & AI"),
            t(
                "Локальные модели распознавания речи и встроенный ИИ-редактор",
                "Offline speech recognition models and built-in local AI editor",
            ),
        ))
        .child(card().child(
            div()
                .w_full()
                .flex()
                .items_center()
                .justify_between()
                .gap(px(12.0))
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(3.0))
                        .child(
                            div()
                                .text_size(px(13.5))
                                .font_weight(FontWeight::SEMIBOLD)
                                .text_color(rgb(TEXT_PRIMARY))
                                .child(t("Папка моделей и движков", "Models & Runtimes Folder")),
                        )
                        .child(
                            div()
                                .text_size(px(11.5))
                                .text_color(rgb(TEXT_MUTED))
                                .child(format!("{}  ·  {} MB", models_dir.display(), total_mb)),
                        ),
                )
                .child(secondary_btn(
                    "reveal-models",
                    Some("icons/folder.svg"),
                    t("Открыть папку", "Reveal Folder"),
                    move |_, _, _| {
                        let _ = open_folder_in_explorer(&models_dir);
                    },
                )),
        ))
        .child(section_title(t(
            "Распознавание речи (рекомендуемые)",
            "Speech Recognition (Recommended)",
        )));

    let stt_all = default_stt_catalog();
    let recommended: Vec<_> = stt_all
        .iter()
        .filter(|m| {
            m.is_recommended
                || m.id == settings.selected_model_id
                || view.runtime.is_model_installed(&m.id)
        })
        .cloned()
        .collect();
    let others: Vec<_> = stt_all
        .iter()
        .filter(|m| !recommended.iter().any(|r| r.id == m.id))
        .cloned()
        .collect();

    for m in &recommended {
        root = root.child(render_model_card(view, m, &settings.selected_model_id, false, is_ru));
    }

    if !others.is_empty() {
        let icon_p = if view.show_other_whisper {
            "icons/chevron-down.svg"
        } else {
            "icons/chevron-right.svg"
        };
        let lbl = if view.show_other_whisper {
            t("Скрыть остальные модели Whisper", "Hide other Whisper models")
        } else {
            t("Показать остальные модели Whisper", "Show other Whisper models")
        };
        root = root.child(secondary_btn(
            "toggle-other-whisper",
            Some(icon_p),
            lbl,
            cx.listener(|this, _, _, cx| {
                this.show_other_whisper = !this.show_other_whisper;
                cx.notify();
            }),
        ));

        if view.show_other_whisper {
            for m in &others {
                root = root.child(render_model_card(view, m, &settings.selected_model_id, false, is_ru));
            }
        }
    }

    root = root.child(
        div()
            .pt(px(6.0))
            .child(section_title(t(
                "Встроенный локальный ИИ (llama-server + Qwen2.5)",
                "Built-in Local AI (llama-server + Qwen2.5)",
            ))),
    );

    let rt_installed = view.runtime.is_local_ai_runtime_installed();
    let rt_installing = view.runtime.installing_runtime.load(Ordering::Relaxed);
    let rt_inst = Arc::clone(&view.runtime);

    root = root.child(card().child(
        div()
            .w_full()
            .flex()
            .items_center()
            .justify_between()
            .gap(px(12.0))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(3.0))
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
                                    .child(t("Встроенный ИИ-сервер (llama.cpp)", "Built-in AI Server (llama.cpp)")),
                            )
                            .when(rt_installed, |d| {
                                d.child(pill_badge(t("Установлен", "Installed"), rgba(EMERALD_SOFT), rgb(EMERALD)))
                            }),
                    )
                    .child(
                        div()
                            .text_size(px(12.0))
                            .text_color(rgb(TEXT_SECONDARY))
                            .child(t(
                                "Запускается автоматически рядом с программой, Ollama не требуется",
                                "Runs silently alongside SmoothSay — no external Ollama needed",
                            )),
                    ),
            )
            .child(if rt_installing {
                div()
                    .text_size(px(12.0))
                    .text_color(rgb(EMERALD))
                    .child(t("Установка…", "Installing…"))
                    .into_any_element()
            } else if !rt_installed {
                primary_btn(
                    "install-llama",
                    Some("icons/download.svg"),
                    t("Установить сервер", "Install Server"),
                    move |_, _, _| rt_inst.install_local_ai_runtime_async(),
                )
                .into_any_element()
            } else {
                div().into_any_element()
            }),
    ));

    for m in default_llm_catalog() {
        root = root.child(render_model_card(view, &m, &settings.selected_llm_model_id, true, is_ru));
    }

    root
}

fn render_model_card(
    view: &SmoothSayView,
    model: &ModelDescriptor,
    selected_id: &str,
    is_llm: bool,
    is_ru: bool,
) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let installed = view.runtime.is_model_installed(&model.id);
    let is_active = installed && selected_id == model.id;
    let progress = view
        .runtime
        .download_progress
        .lock()
        .ok()
        .and_then(|m| m.get(&model.id).copied());

    let rt_dl = Arc::clone(&view.runtime);
    let rt_sel = Arc::clone(&view.runtime);
    let rt_del = Arc::clone(&view.runtime);
    let m_dl = model.clone();
    let m_del = model.clone();
    let m_id = model.id.clone();

    let right_ctrl = if let Some(p) = progress {
        let pct = (p.clamp(0.0, 1.0) * 100.0).round() as u32;
        div()
            .flex()
            .items_center()
            .gap(px(8.0))
            .child(
                div()
                    .w(px(120.0))
                    .h(px(7.0))
                    .rounded(px(99.0))
                    .bg(rgb(BG_INPUT))
                    .overflow_hidden()
                    .child(
                        div()
                            .w(px(120.0 * p.clamp(0.02, 1.0)))
                            .h_full()
                            .bg(rgb(EMERALD)),
                    ),
            )
            .child(
                div()
                    .text_size(px(11.5))
                    .font_weight(FontWeight::SEMIBOLD)
                    .text_color(rgb(EMERALD))
                    .child(format!("{pct}%")),
            )
            .into_any_element()
    } else if installed {
        div()
            .flex()
            .items_center()
            .gap(px(6.0))
            .when(!is_active, |d| {
                d.child(secondary_btn(
                    SharedString::from(format!("sel-{}", model.id)),
                    Some("icons/check.svg"),
                    t("Выбрать", "Select"),
                    move |_, _, _| {
                        let mut next = rt_sel.settings_snapshot();
                        if is_llm {
                            next.selected_llm_model_id = m_id.clone();
                            next.ai_provider = "localLlama".into();
                        } else {
                            next.selected_model_id = m_id.clone();
                        }
                        rt_sel.save_settings(next);
                    },
                ))
            })
            .child(danger_btn(
                SharedString::from(format!("del-{}", model.id)),
                Some("icons/trash.svg"),
                t("Удалить", "Delete"),
                move |_, _, _| rt_del.delete_model_async(m_del.clone()),
            ))
            .into_any_element()
    } else {
        primary_btn(
            SharedString::from(format!("dl-{}", model.id)),
            Some("icons/download.svg"),
            t("Скачать", "Download"),
            move |_, _, _| rt_dl.download_model_async(m_dl.clone()),
        )
        .into_any_element()
    };

    card().child(
        div()
            .w_full()
            .flex()
            .items_center()
            .justify_between()
            .gap(px(12.0))
            .child(
                div()
                    .flex_1()
                    .flex()
                    .flex_col()
                    .gap(px(4.0))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(7.0))
                            .child(
                                div()
                                    .text_size(px(14.0))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .text_color(rgb(TEXT_PRIMARY))
                                    .child(model.display_name.clone()),
                            )
                            .child(
                                div()
                                    .text_size(px(11.5))
                                    .text_color(rgb(TEXT_MUTED))
                                    .child(format!("{} MB", model.approximate_size_mb)),
                            )
                            .when(model.engine_kind == STTEngineKind::Parakeet, |d| {
                                d.child(pill_badge(
                                    "NVIDIA · ONNX",
                                    rgba(0x22C55E28),
                                    rgb(0x4ADE80),
                                ))
                            })
                            .when(model.is_recommended, |d| {
                                d.child(pill_badge(
                                    t("Рекомендуется", "Recommended"),
                                    rgba(EMERALD_SOFT),
                                    rgb(EMERALD),
                                ))
                            })
                            .when(is_active, |d| {
                                d.child(pill_badge(
                                    t("Активна", "Active"),
                                    rgba(0x10B98144),
                                    rgb(EMERALD),
                                ))
                            }),
                    )
                    .child(
                        div()
                            .text_size(px(12.0))
                            .text_color(rgb(TEXT_SECONDARY))
                            .child(model.summary.clone()),
                    ),
            )
            .child(right_ctrl),
    )
}
