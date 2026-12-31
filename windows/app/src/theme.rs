use gpui::{
    div, prelude::*, px, rgb, rgba, svg, ClickEvent, Div, ElementId, FontWeight, Hsla,
    IntoElement, Rgba, SharedString, Stateful, Window,
};

pub const BG_CANVAS: u32 = 0x111115;
pub const BG_SIDEBAR: u32 = 0x16161B;
pub const BG_CARD: u32 = 0x1D1D24;
pub const BG_INPUT: u32 = 0x141419;

pub const BORDER_SUBTLE: u32 = 0xFFFFFF14;
pub const BORDER_STRONG: u32 = 0xFFFFFF26;

pub const TEXT_PRIMARY: u32 = 0xF5F5F7;
pub const TEXT_SECONDARY: u32 = 0xA1A1AA;
pub const TEXT_MUTED: u32 = 0x71717A;

pub const EMERALD: u32 = 0x10B981;
pub const EMERALD_HOVER: u32 = 0x14C98D;
pub const EMERALD_SOFT: u32 = 0x10B98128;
pub const EMERALD_DARK_TEXT: u32 = 0x052418;

pub const DANGER: u32 = 0xEF4444;
pub const DANGER_SOFT: u32 = 0xEF444424;
pub const WARNING: u32 = 0xF59E0B;
pub const WARNING_SOFT: u32 = 0xF59E0B26;
pub const TEAL: u32 = 0x14B8A6;

pub fn icon(path: &'static str, size_px: f32, color: impl Into<Hsla>) -> impl IntoElement {
    svg()
        .path(path)
        .size(px(size_px))
        .text_color(color.into())
        .flex_shrink_0()
}

pub fn card() -> Div {
    div()
        .w_full()
        .bg(rgb(BG_CARD))
        .border_1()
        .border_color(rgba(BORDER_SUBTLE))
        .rounded(px(12.0))
        .px(px(16.0))
        .py(px(14.0))
        .flex()
        .flex_col()
        .gap(px(10.0))
}

pub fn page_header(title: impl Into<SharedString>, subtitle: impl Into<SharedString>) -> Div {
    div()
        .flex()
        .flex_col()
        .gap(px(3.0))
        .pb(px(6.0))
        .child(
            div()
                .text_size(px(22.0))
                .font_weight(FontWeight::SEMIBOLD)
                .text_color(rgb(TEXT_PRIMARY))
                .child(title.into()),
        )
        .child(
            div()
                .text_size(px(12.5))
                .text_color(rgb(TEXT_SECONDARY))
                .child(subtitle.into()),
        )
}

pub fn section_title(label: impl Into<SharedString>) -> Div {
    div()
        .text_size(px(12.5))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(rgb(TEXT_SECONDARY))
        .child(label.into())
}

pub fn pill_badge(label: impl Into<SharedString>, bg: Rgba, fg: Rgba) -> Div {
    div()
        .px(px(8.0))
        .py(px(2.5))
        .rounded(px(99.0))
        .bg(bg)
        .text_size(px(11.0))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(fg)
        .flex_shrink_0()
        .child(label.into())
}

pub fn keycap(label: impl Into<SharedString>) -> Div {
    div()
        .px(px(8.0))
        .py(px(2.5))
        .rounded(px(6.0))
        .bg(rgb(0x2B2B35))
        .border_1()
        .border_color(rgba(BORDER_STRONG))
        .text_size(px(11.5))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(rgb(TEXT_PRIMARY))
        .flex_shrink_0()
        .child(label.into())
}

pub fn pill_toggle(
    id: impl Into<ElementId>,
    is_on: bool,
    on_click: impl Fn(&ClickEvent, &mut Window, &mut gpui::App) + 'static,
) -> Stateful<Div> {
    div()
        .id(id)
        .w(px(40.0))
        .h(px(22.0))
        .rounded(px(99.0))
        .bg(if is_on { rgb(EMERALD) } else { rgb(0x3B3B47) })
        .p(px(2.0))
        .flex()
        .items_center()
        .when(is_on, |d| d.justify_end())
        .when(!is_on, |d| d.justify_start())
        .cursor_pointer()
        .on_click(on_click)
        .child(
            div()
                .w(px(18.0))
                .h(px(18.0))
                .rounded(px(99.0))
                .bg(rgb(0xFFFFFF)),
        )
}

pub fn primary_btn(
    id: impl Into<ElementId>,
    icon_path: Option<&'static str>,
    label: impl Into<SharedString>,
    on_click: impl Fn(&ClickEvent, &mut Window, &mut gpui::App) + 'static,
) -> Stateful<Div> {
    div()
        .id(id)
        .h(px(32.0))
        .px(px(13.0))
        .rounded(px(8.0))
        .bg(rgb(EMERALD))
        .hover(|s| s.bg(rgb(EMERALD_HOVER)))
        .flex()
        .items_center()
        .gap(px(6.0))
        .cursor_pointer()
        .flex_shrink_0()
        .on_click(on_click)
        .when_some(icon_path, |d, p| d.child(icon(p, 14.0, rgb(EMERALD_DARK_TEXT))))
        .child(
            div()
                .text_size(px(12.5))
                .font_weight(FontWeight::SEMIBOLD)
                .text_color(rgb(EMERALD_DARK_TEXT))
                .child(label.into()),
        )
}

pub fn secondary_btn(
    id: impl Into<ElementId>,
    icon_path: Option<&'static str>,
    label: impl Into<SharedString>,
    on_click: impl Fn(&ClickEvent, &mut Window, &mut gpui::App) + 'static,
) -> Stateful<Div> {
    div()
        .id(id)
        .h(px(31.0))
        .px(px(12.0))
        .rounded(px(8.0))
        .bg(rgb(0x262630))
        .hover(|s| s.bg(rgb(0x31313D)))
        .border_1()
        .border_color(rgba(BORDER_SUBTLE))
        .flex()
        .items_center()
        .gap(px(6.0))
        .cursor_pointer()
        .flex_shrink_0()
        .on_click(on_click)
        .when_some(icon_path, |d, p| d.child(icon(p, 13.5, rgb(TEXT_SECONDARY))))
        .child(
            div()
                .text_size(px(12.5))
                .font_weight(FontWeight::MEDIUM)
                .text_color(rgb(TEXT_PRIMARY))
                .child(label.into()),
        )
}

pub fn danger_btn(
    id: impl Into<ElementId>,
    icon_path: Option<&'static str>,
    label: impl Into<SharedString>,
    on_click: impl Fn(&ClickEvent, &mut Window, &mut gpui::App) + 'static,
) -> Stateful<Div> {
    div()
        .id(id)
        .h(px(30.0))
        .px(px(11.0))
        .rounded(px(8.0))
        .bg(rgba(DANGER_SOFT))
        .hover(|s| s.bg(rgba(0xEF444438)))
        .border_1()
        .border_color(rgba(0xEF444444))
        .flex()
        .items_center()
        .gap(px(5.0))
        .cursor_pointer()
        .flex_shrink_0()
        .on_click(on_click)
        .when_some(icon_path, |d, p| d.child(icon(p, 13.0, rgb(DANGER))))
        .child(
            div()
                .text_size(px(12.0))
                .font_weight(FontWeight::MEDIUM)
                .text_color(rgb(DANGER))
                .child(label.into()),
        )
}

pub fn chip_btn(
    id: impl Into<ElementId>,
    label: impl Into<SharedString>,
    selected: bool,
    on_click: impl Fn(&ClickEvent, &mut Window, &mut gpui::App) + 'static,
) -> Stateful<Div> {
    div()
        .id(id)
        .h(px(28.0))
        .px(px(11.0))
        .rounded(px(7.0))
        .bg(if selected { rgba(EMERALD_SOFT) } else { rgb(0x23232C) })
        .hover(|s| s.bg(if selected { rgba(0x10B98136) } else { rgb(0x2E2E3A) }))
        .border_1()
        .border_color(if selected { rgba(0x10B98177) } else { rgba(BORDER_SUBTLE) })
        .flex()
        .items_center()
        .cursor_pointer()
        .flex_shrink_0()
        .on_click(on_click)
        .child(
            div()
                .text_size(px(12.0))
                .font_weight(if selected { FontWeight::SEMIBOLD } else { FontWeight::MEDIUM })
                .text_color(if selected { rgb(EMERALD) } else { rgb(TEXT_SECONDARY) })
                .child(label.into()),
        )
}

pub fn divider() -> Div {
    div().w_full().h(px(1.0)).bg(rgba(BORDER_SUBTLE))
}

pub fn setting_row(
    title: impl Into<SharedString>,
    subtitle: Option<SharedString>,
    right: impl IntoElement,
) -> Div {
    div()
        .w_full()
        .flex()
        .flex_wrap()
        .items_center()
        .justify_between()
        .gap(px(12.0))
        .child(
            div()
                .min_w(px(170.0))
                .flex_1()
                .flex()
                .flex_col()
                .gap(px(2.0))
                .child(
                    div()
                        .text_size(px(13.0))
                        .font_weight(FontWeight::MEDIUM)
                        .text_color(rgb(TEXT_PRIMARY))
                        .child(title.into()),
                )
                .when_some(subtitle, |d, sub| {
                    d.child(
                        div()
                            .text_size(px(11.5))
                            .text_color(rgb(TEXT_SECONDARY))
                            .child(sub),
                    )
                }),
        )
        .child(right)
}

/// Renders Markdown (headings, bullet lists, inline **bold**, and `code`) natively in GPUI.
pub fn render_markdown(markdown: &str) -> Div {
    let mut col = div().w_full().flex().flex_col().gap(px(5.0));

    for raw_line in markdown.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(h) = line
            .strip_prefix("### ")
            .or_else(|| line.strip_prefix("## "))
            .or_else(|| line.strip_prefix("# "))
        {
            col = col.child(
                div()
                    .pt(px(4.0))
                    .text_size(px(12.0))
                    .font_weight(FontWeight::SEMIBOLD)
                    .text_color(rgb(TEXT_PRIMARY))
                    .child(h.trim().to_string()),
            );
        } else if let Some(item) = line
            .strip_prefix("- ")
            .or_else(|| line.strip_prefix("* "))
            .or_else(|| line.strip_prefix("• "))
        {
            col = col.child(
                div()
                    .w_full()
                    .flex()
                    .items_start()
                    .gap(px(7.0))
                    .child(
                        div()
                            .text_size(px(12.0))
                            .text_color(rgb(EMERALD))
                            .flex_shrink_0()
                            .child("•"),
                    )
                    .child(render_inline_markdown(item)),
            );
        } else {
            col = col.child(render_inline_markdown(line));
        }
    }

    col
}

fn render_inline_markdown(text: &str) -> Div {
    let mut row = div().flex_1().min_w_0().flex().flex_wrap().items_center().gap_x(px(0.0));
    let mut rest = text;

    while !rest.is_empty() {
        let next_bold = rest.find("**");
        let next_code = rest.find('`');
        let next_pos = match (next_bold, next_code) {
            (Some(b), Some(c)) => Some((b.min(c), b <= c)),
            (Some(b), None) => Some((b, true)),
            (None, Some(c)) => Some((c, false)),
            (None, None) => None,
        };

        let Some((pos, is_bold)) = next_pos else {
            row = row.child(
                div()
                    .text_size(px(12.0))
                    .text_color(rgb(TEXT_SECONDARY))
                    .child(rest.to_string()),
            );
            break;
        };

        if pos > 0 {
            row = row.child(
                div()
                    .text_size(px(12.0))
                    .text_color(rgb(TEXT_SECONDARY))
                    .child(rest[..pos].to_string()),
            );
        }

        if is_bold {
            let after_open = &rest[pos + 2..];
            if let Some(end) = after_open.find("**") {
                row = row.child(
                    div()
                        .text_size(px(12.0))
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(rgb(TEXT_PRIMARY))
                        .child(after_open[..end].to_string()),
                );
                rest = &after_open[end + 2..];
            } else {
                row = row.child(
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(TEXT_SECONDARY))
                        .child(rest[pos..].to_string()),
                );
                break;
            }
        } else {
            let after_open = &rest[pos + 1..];
            if let Some(end) = after_open.find('`') {
                row = row.child(
                    div()
                        .px(px(5.0))
                        .py(px(1.0))
                        .mx(px(2.0))
                        .rounded(px(4.0))
                        .bg(rgb(BG_INPUT))
                        .border_1()
                        .border_color(rgba(BORDER_SUBTLE))
                        .text_size(px(11.0))
                        .text_color(rgb(TEXT_PRIMARY))
                        .child(after_open[..end].to_string()),
                );
                rest = &after_open[end + 1..];
            } else {
                row = row.child(
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(TEXT_SECONDARY))
                        .child(rest[pos..].to_string()),
                );
                break;
            }
        }
    }

    row
}
