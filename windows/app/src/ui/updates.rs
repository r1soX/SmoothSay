use crate::platform::{open_url_in_browser, system_info_summary};
use crate::state::UpdateCheckState;
use crate::theme::{
    card, chip_btn, divider, icon, page_header, pill_badge, pill_toggle, primary_btn,
    render_markdown, secondary_btn, section_title, setting_row, BG_INPUT, DANGER, EMERALD,
    EMERALD_SOFT, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::SmoothSayView;
use gpui::{div, img, prelude::*, px, rgb, rgba, Context, Div, FontWeight, SharedString};
use std::sync::atomic::Ordering;
use std::sync::Arc;

pub fn render(view: &SmoothSayView, is_ru: bool, cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let settings = view.runtime.settings_snapshot();
    let checking = view.runtime.checking_updates.load(Ordering::Relaxed);
    let update_state = view
        .runtime
        .update_state
        .lock()
        .map(|g| g.clone())
        .unwrap_or(UpdateCheckState::Idle);
    let app_version = env!("CARGO_PKG_VERSION");
    let build_number = option_env!("SMOOTHSAY_BUILD_NUMBER").unwrap_or("dev");

    let rt_auto = Arc::clone(&view.runtime);
    let s_auto = settings.clone();
    let rt_chk = Arc::clone(&view.runtime);
    let chk_lang = settings.ui_language.clone();

    let rt_ch_stable = Arc::clone(&view.runtime);
    let s_ch_stable = settings.clone();
    let rt_ch_beta = Arc::clone(&view.runtime);
    let s_ch_beta = settings.clone();

    let channel_row = div()
        .flex()
        .items_center()
        .gap(px(6.0))
        .child(chip_btn(
            "ch-stable",
            t("Стабильный", "Stable"),
            settings.update_channel != "beta",
            move |_, _, _| {
                let mut next = s_ch_stable.clone();
                next.update_channel = "stable".into();
                let lang = next.ui_language.clone();
                rt_ch_stable.save_settings(next);
                rt_ch_stable.check_for_updates_async(lang);
            },
        ))
        .child(chip_btn(
            "ch-beta",
            t("Бета", "Beta"),
            settings.update_channel == "beta",
            move |_, _, _| {
                let mut next = s_ch_beta.clone();
                next.update_channel = "beta".into();
                let lang = next.ui_language.clone();
                rt_ch_beta.save_settings(next);
                rt_ch_beta.check_for_updates_async(lang);
            },
        ));

    // Update status banner (Up to date / Available + Download & Install / Downloading / Error)
    let status_banner: Option<Div> = match update_state {
        UpdateCheckState::Idle => None,
        UpdateCheckState::Checking => Some(
            div()
                .flex()
                .items_center()
                .gap(px(7.0))
                .child(icon("icons/updates.svg", 13.5, rgb(EMERALD)))
                .child(
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(TEXT_SECONDARY))
                        .child(t("Проверка обновлений на GitHub…", "Checking GitHub Releases…")),
                ),
        ),
        UpdateCheckState::UpToDate => Some(
            div()
                .flex()
                .items_center()
                .gap(px(7.0))
                .child(icon("icons/check.svg", 14.0, rgb(EMERALD)))
                .child(
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(EMERALD))
                        .child(format!(
                            "{} (v{app_version})",
                            t("Установлена актуальная версия", "You're up to date")
                        )),
                ),
        ),
        UpdateCheckState::Available {
            version,
            download_url,
            is_prerelease,
        } => {
            let rt_inst = Arc::clone(&view.runtime);
            let ver_c = version.clone();
            let url_c = download_url.clone();
            Some(
                div()
                    .w_full()
                    .p(px(12.0))
                    .rounded(px(10.0))
                    .bg(rgba(EMERALD_SOFT))
                    .border_1()
                    .border_color(rgba(0x10B98166))
                    .flex()
                    .flex_wrap()
                    .items_center()
                    .justify_between()
                    .gap(px(10.0))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(8.0))
                            .child(icon("icons/download.svg", 15.0, rgb(EMERALD)))
                            .child(
                                div()
                                    .text_size(px(13.0))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .text_color(rgb(TEXT_PRIMARY))
                                    .child(format!(
                                        "{} v{version}",
                                        t("Доступно обновление", "Update available")
                                    )),
                            )
                            .when(is_prerelease, |d| {
                                d.child(pill_badge(
                                    t("Бета", "Beta"),
                                    rgba(0xA855F728),
                                    rgb(0xC084FC),
                                ))
                            }),
                    )
                    .child(primary_btn(
                        "upd-install-now",
                        Some("icons/download.svg"),
                        t("Скачать и установить", "Download & Install"),
                        move |_, _, _| {
                            rt_inst.download_and_install_update_async(ver_c.clone(), url_c.clone());
                        },
                    )),
            )
        }
        UpdateCheckState::Downloading { version, progress } => {
            let pct = (progress.clamp(0.0, 1.0) * 100.0).round() as u32;
            Some(
                div()
                    .w_full()
                    .flex()
                    .flex_col()
                    .gap(px(6.0))
                    .child(
                        div()
                            .w_full()
                            .flex()
                            .items_center()
                            .justify_between()
                            .child(
                                div()
                                    .text_size(px(12.0))
                                    .text_color(rgb(TEXT_PRIMARY))
                                    .child(format!(
                                        "{} v{version}…",
                                        t("Загрузка обновления", "Downloading update")
                                    )),
                            )
                            .child(
                                div()
                                    .text_size(px(12.0))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .text_color(rgb(EMERALD))
                                    .child(format!("{pct}%")),
                            ),
                    )
                    .child(
                        div()
                            .w_full()
                            .h(px(7.0))
                            .rounded(px(99.0))
                            .bg(rgb(BG_INPUT))
                            .overflow_hidden()
                            .child(
                                div()
                                    .w(px(320.0 * progress.clamp(0.02, 1.0)))
                                    .h_full()
                                    .bg(rgb(EMERALD)),
                            ),
                    ),
            )
        }
        UpdateCheckState::Error(msg) => Some(
            div()
                .flex()
                .items_center()
                .gap(px(7.0))
                .child(icon("icons/alert.svg", 14.0, rgb(DANGER)))
                .child(
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(0xFCA5A5))
                        .child(msg),
                ),
        ),
    };

    let mut updates_card = card()
        .child(setting_row(
            t("Автоматически проверять обновления", "Automatically check for updates"),
            None,
            div()
                .flex()
                .flex_wrap()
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
                        t("Проверить обновления…", "Check for Updates…"),
                        move |_, _, _| rt_chk.check_for_updates_async(chk_lang.clone()),
                    )
                    .into_any_element()
                }),
        ))
        .child(divider())
        .child(setting_row(
            t("Канал обновлений", "Release Channel"),
            Some(SharedString::from(t(
                "Бета-канал получает новые функции раньше релиза (-beta)",
                "Beta channel receives new features early (-beta)",
            ))),
            channel_row,
        ));

    if let Some(banner) = status_banner {
        updates_card = updates_card.child(divider()).child(banner);
    }

    let mut root = div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(14.0))
        .child(page_header(
            t("Обновления", "Updates"),
            format!(
                "{} {} ({} {})",
                t("Установлена версия", "Installed version"),
                app_version,
                t("сборка", "Build"),
                build_number
            ),
        ))
        .child(updates_card)
        .child(section_title(t("История версий", "Version History")));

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
                    "Нажми «Проверить обновления…», чтобы загрузить актуальную историю изменений.",
                    "Click Check for Updates… to load the latest version history.",
                )),
        ));
    } else {
        for (idx, rel) in releases.into_iter().take(6).enumerate() {
            let body = if !rel.notes_markdown.trim().is_empty() {
                rel.notes_markdown
            } else {
                rel.notes
            };
            let ver_key = rel.version.clone();
            let is_collapsed = view.collapsed_releases.contains(&ver_key);
            let is_current = rel.version.trim_start_matches('v') == app_version;
            let low_ver = rel.version.to_lowercase();
            let is_beta = low_ver.contains("beta") || low_ver.contains("alpha") || low_ver.contains("rc");
            let ver_toggle = ver_key.clone();

            root = root.child(
                card()
                    .child(
                        div()
                            .id(SharedString::from(format!("rel-hdr-{idx}")))
                            .w_full()
                            .flex()
                            .flex_wrap()
                            .items_center()
                            .justify_between()
                            .gap(px(8.0))
                            .cursor_pointer()
                            .on_click(cx.listener(move |this, _, _, cx| {
                                if !this.collapsed_releases.remove(&ver_toggle) {
                                    this.collapsed_releases.insert(ver_toggle.clone());
                                }
                                cx.notify();
                            }))
                            .child(
                                div()
                                    .flex()
                                    .flex_wrap()
                                    .items_center()
                                    .gap(px(8.0))
                                    .child(icon(
                                        if is_collapsed {
                                            "icons/chevron-right.svg"
                                        } else {
                                            "icons/chevron-down.svg"
                                        },
                                        14.0,
                                        rgb(TEXT_MUTED),
                                    ))
                                    .child(
                                        div()
                                            .text_size(px(14.0))
                                            .font_weight(FontWeight::SEMIBOLD)
                                            .text_color(rgb(TEXT_PRIMARY))
                                            .child(format!("v{}", rel.version.trim_start_matches('v'))),
                                    )
                                    .when(is_current, |d| {
                                        d.child(pill_badge(
                                            t("Текущая", "Current"),
                                            rgba(EMERALD_SOFT),
                                            rgb(EMERALD),
                                        ))
                                    })
                                    .child(if is_beta {
                                        pill_badge(
                                            t("Бета", "Beta"),
                                            rgba(0xA855F728),
                                            rgb(0xC084FC),
                                        )
                                    } else {
                                        pill_badge(
                                            t("Стабильная", "Stable"),
                                            rgba(0x3B82F628),
                                            rgb(0x60A5FA),
                                        )
                                    }),
                            )
                            .child(
                                div()
                                    .text_size(px(11.5))
                                    .text_color(rgb(TEXT_MUTED))
                                    .child(rel.date),
                            ),
                    )
                    .when(!is_collapsed && !body.trim().is_empty(), |d| {
                        d.child(divider()).child(render_markdown(&body))
                    }),
            );
        }
    }

    // Exact macOS AboutSectionCard
    let sys_info = system_info_summary();
    let copy_payload = format!(
        "SmoothSay {app_version} (Build {build_number})\nSystem: {sys_info}\nEngine: TinyASR + whisper.cpp + Qwen (100% offline)\nData: {}\nRepo: https://github.com/r1soX/SmoothSay",
        view.runtime.data_dir.display()
    );
    let copied = view.copied_sys_info;

    let about_card = card()
        .child(
            div()
                .w_full()
                .flex()
                .flex_wrap()
                .items_center()
                .justify_between()
                .gap(px(12.0))
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(12.0))
                        .child(
                            img("images/app-icon.png")
                                .size(px(44.0))
                                .rounded(px(10.0))
                                .flex_shrink_0(),
                        )
                        .child(
                            div()
                                .flex()
                                .flex_col()
                                .gap(px(2.0))
                                .child(
                                    div()
                                        .text_size(px(15.5))
                                        .font_weight(FontWeight::BOLD)
                                        .text_color(rgb(TEXT_PRIMARY))
                                        .child(format!("SmoothSay {app_version}")),
                                )
                                .child(
                                    div()
                                        .text_size(px(12.0))
                                        .text_color(rgb(TEXT_SECONDARY))
                                        .child(format!(
                                            "{} {} · {}: r1soX · MIT License",
                                            t("Сборка", "Build"),
                                            build_number,
                                            t("Автор", "Created by")
                                        )),
                                ),
                        ),
                )
                .child(secondary_btn(
                    "about-copy-sysinfo",
                    Some(if copied { "icons/check.svg" } else { "icons/copy.svg" }),
                    if copied {
                        t("Скопировано", "Copied")
                    } else {
                        t("Копировать системную инфу", "Copy System Info")
                    },
                    cx.listener(move |this, _, _, cx| {
                        this.runtime.copy_to_clipboard(&copy_payload);
                        this.copied_sys_info = true;
                        cx.notify();
                    }),
                )),
        )
        .child(divider())
        .child(
            div()
                .w_full()
                .flex()
                .flex_col()
                .gap(px(7.0))
                .child(about_grid_row(
                    "GitHub",
                    div()
                        .id("about-gh-link")
                        .text_size(px(12.0))
                        .text_color(rgb(EMERALD))
                        .cursor_pointer()
                        .on_click(|_, _, _| {
                            let _ = open_url_in_browser("https://github.com/r1soX/SmoothSay");
                        })
                        .child("https://github.com/r1soX/SmoothSay"),
                ))
                .child(about_grid_row(
                    t("Система", "System"),
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(TEXT_PRIMARY))
                        .child(sys_info),
                ))
                .child(about_grid_row(
                    t("Движок", "Engine"),
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(TEXT_PRIMARY))
                        .child(t(
                            "TinyASR + whisper.cpp + Qwen (100% офлайн)",
                            "TinyASR + whisper.cpp + Qwen (100% offline)",
                        )),
                ))
                .child(about_grid_row(
                    t("Папка данных", "Data folder"),
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(TEXT_SECONDARY))
                        .child(view.runtime.data_dir.display().to_string()),
                )),
        );

    root.child(
        div()
            .pt(px(4.0))
            .child(section_title(t("О программе", "About"))),
    )
    .child(about_card)
}

fn about_grid_row(label: impl Into<SharedString>, value: impl IntoElement) -> Div {
    div()
        .w_full()
        .flex()
        .flex_wrap()
        .items_center()
        .gap(px(12.0))
        .child(
            div()
                .w(px(110.0))
                .text_size(px(12.0))
                .text_color(rgb(TEXT_MUTED))
                .child(label.into()),
        )
        .child(value)
}
