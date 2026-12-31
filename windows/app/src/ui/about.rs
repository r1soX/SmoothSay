use crate::platform::{open_url_in_browser, system_info_summary};
use crate::theme::{
    card, divider, page_header, secondary_btn, EMERALD, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::SmoothSayView;
use gpui::{div, img, prelude::*, px, rgb, Context, Div, FontWeight, SharedString};

pub fn render(view: &SmoothSayView, is_ru: bool, cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let app_version = env!("CARGO_PKG_VERSION");
    let build_number = option_env!("SMOOTHSAY_BUILD_NUMBER").unwrap_or("dev");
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
                                .size(px(48.0))
                                .rounded(px(11.0))
                                .flex_shrink_0(),
                        )
                        .child(
                            div()
                                .flex()
                                .flex_col()
                                .gap(px(2.0))
                                .child(
                                    div()
                                        .text_size(px(16.0))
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
                .gap(px(8.0))
                .child(about_grid_row(
                    "GitHub",
                    div()
                        .id("about-gh-link")
                        .text_size(px(12.5))
                        .text_color(rgb(EMERALD))
                        .cursor_pointer()
                        .on_click(|_, _, _| {
                            let _ = open_url_in_browser("https://github.com/r1soX/SmoothSay");
                        })
                        .child("https://github.com/r1soX/SmoothSay"),
                ))
                .child(about_grid_row(
                    t("Сайт", "Website"),
                    div()
                        .id("about-site-link")
                        .text_size(px(12.5))
                        .text_color(rgb(EMERALD))
                        .cursor_pointer()
                        .on_click(|_, _, _| {
                            let _ = open_url_in_browser("https://r1sox.github.io/SmoothSay/");
                        })
                        .child("https://r1sox.github.io/SmoothSay/"),
                ))
                .child(about_grid_row(
                    t("Система", "System"),
                    div()
                        .text_size(px(12.5))
                        .text_color(rgb(TEXT_PRIMARY))
                        .child(sys_info),
                ))
                .child(about_grid_row(
                    t("Движок", "Engine"),
                    div()
                        .text_size(px(12.5))
                        .text_color(rgb(TEXT_PRIMARY))
                        .child(t(
                            "TinyASR + NVIDIA Parakeet + whisper.cpp + Qwen (100% офлайн)",
                            "TinyASR + NVIDIA Parakeet + whisper.cpp + Qwen (100% offline)",
                        )),
                ))
                .child(about_grid_row(
                    t("Папка данных", "Data folder"),
                    div()
                        .text_size(px(12.5))
                        .text_color(rgb(TEXT_SECONDARY))
                        .child(view.runtime.data_dir.display().to_string()),
                )),
        );

    div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(14.0))
        .child(page_header(
            t("О программе", "About"),
            t(
                "Информация о версии, системе и исходном коде SmoothSay.",
                "Version, system info, and open-source details for SmoothSay.",
            ),
        ))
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
                .w(px(115.0))
                .text_size(px(12.5))
                .text_color(rgb(TEXT_MUTED))
                .child(label.into()),
        )
        .child(value)
}
