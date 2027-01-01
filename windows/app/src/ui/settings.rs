use crate::hud::render_hud_capsule;
use crate::logger;
use crate::platform::open_file_in_default_app;
use crate::state::{HudPhase, HudVisualState};
use crate::theme::{
    card, chip_btn, divider, keycap, page_header, pill_toggle, primary_btn, secondary_btn,
    section_title, setting_row, BG_INPUT, BORDER_SUBTLE, TEXT_MUTED,
};
use crate::ui::{ActiveField, SmoothSayView};
use gpui::{div, prelude::*, px, rgb, rgba, Context, Div, SharedString};
use smoothsay_core::domain::{PostProcessingTone, TranslationMode};
use std::sync::Arc;

pub fn render(view: &SmoothSayView, is_ru: bool, cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };

    let mut root = div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(14.0))
        .child(page_header(
            t("Настройки", "Settings"),
            t(
                "Горячие клавиши, локальный ИИ-редактор, внешний вид HUD и поведение системы",
                "Hotkeys, local AI editor, HUD appearance, and system behavior",
            ),
        ))
        .child(view.segmented_tabs(
            "set-tab",
            &[
                t("Диктовка", "Dictation"),
                t("ИИ и перевод", "AI & Translation"),
                t("Внешний вид HUD", "HUD Appearance"),
                t("Основные", "General"),
            ],
            view.settings_subtab,
            |this, idx| {
                this.settings_subtab = idx;
                this.capturing_hotkey = false;
                this.active_field = None;
            },
            cx,
        ));

    match view.settings_subtab {
        0 => root = root.child(render_dictation(view, is_ru, cx)),
        1 => root = root.child(render_ai(view, is_ru, cx)),
        2 => root = root.child(render_hud_settings(view, is_ru)),
        _ => root = root.child(render_general(view, is_ru)),
    }

    root
}

fn render_dictation(view: &SmoothSayView, is_ru: bool, cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let settings = view.runtime.settings_snapshot();

    let presets = [
        ("rightAlt", 0xA5u32, "Right Alt"),
        ("leftAlt", 0xA4, "Left Alt"),
        ("f9", 0x78, "F9"),
        ("mouse4", 0x05, "Mouse 4"),
        ("mouse5", 0x06, "Mouse 5"),
        ("mouseMiddle", 0x04, "Middle Mouse"),
    ];
    let mut preset_row = div().flex().flex_wrap().items_center().gap(px(6.0));
    for (trig, vk, lbl) in presets {
        let rt = Arc::clone(&view.runtime);
        let s = settings.clone();
        preset_row = preset_row.child(chip_btn(
            SharedString::from(format!("hk-{trig}")),
            lbl,
            settings.hotkey_trigger == trig,
            move |_, _, _| {
                let mut next = s.clone();
                next.hotkey_trigger = trig.into();
                next.hotkey_vk = vk;
                next.hotkey_label = lbl.into();
                rt.save_settings(next);
            },
        ));
    }

    let hotkey_card = card()
        .child(setting_row(
            t("Горячая клавиша диктовки", "Dictation Hotkey"),
            Some(SharedString::from(t(
                "Зажми клавишу или кнопку мыши для записи, отпусти — для вставки текста",
                "Hold key or mouse button to record, release to transcribe and paste",
            ))),
            div()
                .flex()
                .items_center()
                .gap(px(8.0))
                .child(keycap(settings.hotkey_label.clone()))
                .child(if view.capturing_hotkey {
                    primary_btn(
                        "hk-capture-stop",
                        None,
                        t("Нажми клавишу или кнопку мыши…", "Press key or mouse button…"),
                        cx.listener(|this, _, _, cx| {
                            this.capturing_hotkey = false;
                            cx.notify();
                        }),
                    )
                } else {
                    secondary_btn(
                        "hk-capture-start",
                        None,
                        t("Назначить клавишу", "Record Hotkey"),
                        cx.listener(|this, _, window, cx| {
                            this.capturing_hotkey = true;
                            this.active_field = None;
                            window.focus(&this.focus_handle, cx);
                            cx.notify();
                        }),
                    )
                }),
        ))
        .child(divider())
        .child(
            div()
                .flex()
                .items_center()
                .gap(px(8.0))
                .child(
                    div()
                        .text_size(px(12.0))
                        .text_color(rgb(TEXT_MUTED))
                        .child(t("Быстрый выбор:", "Presets:")),
                )
                .child(preset_row),
        );

    // Microphone chips + refresh
    let mics = view.runtime.microphones.lock().map(|g| g.clone()).unwrap_or_default();
    let rt_ref = Arc::clone(&view.runtime);
    let rt_def = Arc::clone(&view.runtime);
    let s_def = settings.clone();
    let mut mic_chips = div().flex().flex_wrap().items_center().gap(px(6.0)).child(chip_btn(
        "mic-default",
        t("Системный по умолчанию", "System Default"),
        settings.selected_microphone.is_none(),
        move |_, _, _| {
            let mut next = s_def.clone();
            next.selected_microphone = None;
            rt_def.save_settings(next);
        },
    ));
    for (idx, mic) in mics.iter().take(6).enumerate() {
        let rt_m = Arc::clone(&view.runtime);
        let s_m = settings.clone();
        let m_name = mic.clone();
        mic_chips = mic_chips.child(chip_btn(
            SharedString::from(format!("mic-{idx}")),
            mic.clone(),
            settings.selected_microphone.as_deref() == Some(mic.as_str()),
            move |_, _, _| {
                let mut next = s_m.clone();
                next.selected_microphone = Some(m_name.clone());
                rt_m.save_settings(next);
            },
        ));
    }

    let langs = [
        ("auto", t("Авто (TinyLID)", "Auto (TinyLID)")),
        ("ru", "Русский (ru)"),
        ("en", "English (en)"),
    ];
    let mut lang_chips = div().flex().items_center().gap(px(6.0));
    for (code, lbl) in langs {
        let rt_l = Arc::clone(&view.runtime);
        let s_l = settings.clone();
        lang_chips = lang_chips.child(chip_btn(
            SharedString::from(format!("slang-{code}")),
            lbl,
            settings.speech_language == code,
            move |_, _, _| {
                let mut next = s_l.clone();
                next.speech_language = code.into();
                rt_l.save_settings(next);
            },
        ));
    }

    let audio_card = card()
        .child(
            div()
                .w_full()
                .flex()
                .items_center()
                .justify_between()
                .child(section_title(t("Микрофон", "Microphone")))
                .child(secondary_btn(
                    "mic-refresh",
                    Some("icons/updates.svg"),
                    t("Обновить", "Refresh"),
                    move |_, _, _| rt_ref.refresh_microphones_async(),
                )),
        )
        .child(mic_chips)
        .child(divider())
        .child(setting_row(t("Язык речи", "Speech Language"), None, lang_chips));

    div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(12.0))
        .child(hotkey_card)
        .child(audio_card)
}

fn render_ai(view: &SmoothSayView, is_ru: bool, cx: &mut Context<SmoothSayView>) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let settings = view.runtime.settings_snapshot();

    let modes = [
        ("rawOnly", t("Только текст", "Raw only")),
        ("askInHUD", t("Спрашивать в HUD (1/2/3)", "Ask in HUD (1/2/3)")),
        ("autoAI", t("Авто-ИИ", "Auto AI")),
    ];
    let mut mode_row = div().flex().flex_wrap().items_center().gap(px(6.0));
    for (id, lbl) in modes {
        let rt = Arc::clone(&view.runtime);
        let s = settings.clone();
        mode_row = mode_row.child(chip_btn(
            SharedString::from(format!("aimode-{id}")),
            lbl,
            settings.ai_mode == id,
            move |_, _, _| {
                let mut next = s.clone();
                next.ai_mode = id.into();
                rt.save_settings(next);
            },
        ));
    }

    let providers = [
        ("localLlama", t("Встроенный llama-server", "Built-in llama-server")),
        ("ollama", "Ollama"),
        ("openai", "OpenAI API"),
    ];
    let mut prov_row = div().flex().flex_wrap().items_center().gap(px(6.0));
    for (id, lbl) in providers {
        let rt = Arc::clone(&view.runtime);
        let s = settings.clone();
        prov_row = prov_row.child(chip_btn(
            SharedString::from(format!("aiprov-{id}")),
            lbl,
            settings.ai_provider == id,
            move |_, _, _| {
                let mut next = s.clone();
                next.ai_provider = id.into();
                rt.save_settings(next);
            },
        ));
    }

    let tones = [
        (PostProcessingTone::Auto, t("Авто", "Auto")),
        (PostProcessingTone::Natural, t("Естественный", "Natural")),
        (PostProcessingTone::Professional, t("Деловой", "Professional")),
        (PostProcessingTone::Concise, t("Краткий", "Concise")),
    ];
    let mut tone_row = div().flex().flex_wrap().items_center().gap(px(6.0));
    for (i, (val, lbl)) in tones.into_iter().enumerate() {
        let rt = Arc::clone(&view.runtime);
        let s = settings.clone();
        tone_row = tone_row.child(chip_btn(
            SharedString::from(format!("tone-{i}")),
            lbl,
            settings.ai_tone == val,
            move |_, _, _| {
                let mut next = s.clone();
                next.ai_tone = val;
                rt.save_settings(next);
            },
        ));
    }

    let trans = [
        (TranslationMode::Disabled, t("Отключён", "Disabled")),
        (TranslationMode::ToEnglish, "→ EN"),
        (TranslationMode::ToRussian, "→ RU"),
    ];
    let mut trans_row = div().flex().flex_wrap().items_center().gap(px(6.0));
    for (i, (val, lbl)) in trans.into_iter().enumerate() {
        let rt = Arc::clone(&view.runtime);
        let s = settings.clone();
        trans_row = trans_row.child(chip_btn(
            SharedString::from(format!("tr-{i}")),
            lbl,
            settings.translation_mode == val,
            move |_, _, _| {
                let mut next = s.clone();
                next.translation_mode = val;
                rt.save_settings(next);
            },
        ));
    }

    let mut ai_card = card()
        .child(section_title(t("Локальный ИИ-редактор", "Local AI Editor")))
        .child(setting_row(t("Режим обработки", "Processing Mode"), None, mode_row))
        .child(divider())
        .child(setting_row(t("Провайдер ИИ", "AI Provider"), None, prov_row));

    if settings.ai_provider == "ollama" {
        ai_card = ai_card
            .child(setting_row(
                "Ollama URL",
                None,
                view.text_input_box(
                    "in-ollama-url",
                    ActiveField::OllamaUrl,
                    &settings.ollama_base_url,
                    "http://127.0.0.1:11434",
                    false,
                    260.0,
                    cx,
                ),
            ))
            .child(setting_row(
                "Ollama Model",
                None,
                view.text_input_box(
                    "in-ollama-model",
                    ActiveField::OllamaModel,
                    &settings.ollama_model,
                    "qwen2.5:3b",
                    false,
                    260.0,
                    cx,
                ),
            ));
    } else if settings.ai_provider == "openai" {
        ai_card = ai_card
            .child(setting_row(
                "Base URL",
                None,
                view.text_input_box(
                    "in-oai-url",
                    ActiveField::OpenAiUrl,
                    &settings.openai_base_url,
                    "https://api.openai.com",
                    false,
                    260.0,
                    cx,
                ),
            ))
            .child(setting_row(
                "Model",
                None,
                view.text_input_box(
                    "in-oai-model",
                    ActiveField::OpenAiModel,
                    &settings.openai_model,
                    "gpt-4o-mini",
                    false,
                    260.0,
                    cx,
                ),
            ))
            .child(setting_row(
                "API Key",
                None,
                view.text_input_box(
                    "in-oai-key",
                    ActiveField::OpenAiKey,
                    &settings.openai_api_key,
                    "sk-...",
                    true,
                    260.0,
                    cx,
                ),
            ));
    }

    ai_card
        .child(divider())
        .child(setting_row(t("Стиль текста", "Tone"), None, tone_row))
        .child(divider())
        .child(setting_row(t("Автоперевод", "Auto-translation"), None, trans_row))
}

fn render_hud_settings(view: &SmoothSayView, is_ru: bool) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let settings = view.runtime.settings_snapshot();
    let rt_prev = Arc::clone(&view.runtime);

    let elapsed = view.anim_start.elapsed().as_secs_f32();
    let sim_lv = if (elapsed * 2.4).sin() > -0.25 {
        0.3 + 0.6 * (elapsed * 6.2).sin().abs()
    } else {
        0.06
    };
    let demo_hud = HudVisualState {
        phase: HudPhase::Recording,
        voice_edit: false,
        started_at: Some(view.anim_start),
        ..Default::default()
    };

    let preview_card = card()
        .child(
            div()
                .w_full()
                .flex()
                .items_center()
                .justify_between()
                .child(section_title(t("Предпросмотр HUD", "HUD Preview")))
                .child(primary_btn(
                    "hud-test-screen",
                    Some("icons/sparkles.svg"),
                    t("Проверить на экране", "Test on Screen"),
                    move |_, _, _| rt_prev.preview_hud_async(),
                )),
        )
        .child(
            div()
                .w_full()
                .h(px(96.0))
                .rounded(px(12.0))
                .bg(rgb(BG_INPUT))
                .border_1()
                .border_color(rgba(BORDER_SUBTLE))
                .flex()
                .items_center()
                .justify_center()
                .child(render_hud_capsule(
                    &demo_hud,
                    &settings.hud_animation,
                    settings.show_recording_timer,
                    is_ru,
                    sim_lv,
                    elapsed,
                    None,
                    false,
                )),
        );

    let anims = [
        ("classicBars", t("Полосы", "Classic Bars")),
        ("voiceOrb", t("Сфера", "Voice Orb")),
        ("pulseDots", t("Точки", "Pulse Dots")),
        ("fluidWave", t("Волна", "Fluid Wave")),
        ("spectrum", t("Спектр", "Spectrum")),
    ];
    let mut anim_row = div().flex().flex_wrap().items_center().gap(px(6.0));
    for (id, lbl) in anims {
        let rt = Arc::clone(&view.runtime);
        let s = settings.clone();
        anim_row = anim_row.child(chip_btn(
            SharedString::from(format!("anim-{id}")),
            lbl,
            settings.hud_animation == id,
            move |_, _, _| {
                let mut next = s.clone();
                next.hud_animation = id.into();
                rt.save_settings(next);
            },
        ));
    }

    let rt_top = Arc::clone(&view.runtime);
    let s_top = settings.clone();
    let rt_bot = Arc::clone(&view.runtime);
    let s_bot = settings.clone();
    let rt_tmr = Arc::clone(&view.runtime);
    let s_tmr = settings.clone();

    let opts_card = card()
        .child(setting_row(t("Анимация записи", "Recording Animation"), None, anim_row))
        .child(divider())
        .child(setting_row(
            t("Позиция на экране", "Screen Position"),
            None,
            div()
                .flex()
                .items_center()
                .gap(px(6.0))
                .child(chip_btn(
                    "pos-top",
                    t("Сверху", "Top"),
                    settings.hud_position != "bottom",
                    move |_, _, _| {
                        let mut next = s_top.clone();
                        next.hud_position = "top".into();
                        rt_top.save_settings(next);
                    },
                ))
                .child(chip_btn(
                    "pos-bottom",
                    t("Снизу", "Bottom"),
                    settings.hud_position == "bottom",
                    move |_, _, _| {
                        let mut next = s_bot.clone();
                        next.hud_position = "bottom".into();
                        rt_bot.save_settings(next);
                    },
                )),
        ))
        .child(divider())
        .child(setting_row(
            t("Показывать таймер записи", "Show Recording Timer"),
            None,
            pill_toggle("hud-timer-toggle", settings.show_recording_timer, move |_, _, _| {
                let mut next = s_tmr.clone();
                next.show_recording_timer = !next.show_recording_timer;
                rt_tmr.save_settings(next);
            }),
        ));

    div()
        .w_full()
        .flex()
        .flex_col()
        .gap(px(12.0))
        .child(preview_card)
        .child(opts_card)
}

fn render_general(view: &SmoothSayView, is_ru: bool) -> Div {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let settings = view.runtime.settings_snapshot();
    let rt_ru = Arc::clone(&view.runtime);
    let s_ru = settings.clone();
    let rt_en = Arc::clone(&view.runtime);
    let s_en = settings.clone();
    let rt_login = Arc::clone(&view.runtime);
    let s_login = settings.clone();
    let rt_min_tray = Arc::clone(&view.runtime);
    let s_min_tray = settings.clone();
    let rt_min_win = Arc::clone(&view.runtime);
    let s_min_win = settings.clone();
    let rt_snd = Arc::clone(&view.runtime);
    let s_snd = settings.clone();

    let close_modes = [
        ("ask", t("Спрашивать", "Ask")),
        ("tray", t("В трей", "Minimize to tray")),
        ("quit", t("Закрывать", "Quit")),
    ];
    let mut close_row = div().flex().flex_wrap().items_center().gap(px(6.0));
    for (id, lbl) in close_modes {
        let rt = Arc::clone(&view.runtime);
        let s = settings.clone();
        close_row = close_row.child(chip_btn(
            SharedString::from(format!("close-beh-{id}")),
            lbl,
            settings.close_behavior == id,
            move |_, _, _| {
                let mut next = s.clone();
                next.close_behavior = id.into();
                rt.save_settings(next);
            },
        ));
    }

    card()
        .child(setting_row(
            t("Язык интерфейса", "Interface Language"),
            None,
            div()
                .flex()
                .items_center()
                .gap(px(6.0))
                .child(chip_btn("ui-ru", "Русский", settings.ui_language == "ru", move |_, _, _| {
                    let mut next = s_ru.clone();
                    next.ui_language = "ru".into();
                    rt_ru.save_settings(next);
                }))
                .child(chip_btn("ui-en", "English", settings.ui_language == "en", move |_, _, _| {
                    let mut next = s_en.clone();
                    next.ui_language = "en".into();
                    rt_en.save_settings(next);
                })),
        ))
        .child(divider())
        .child(setting_row(
            t("При закрытии окна", "When Closing Window"),
            Some(SharedString::from(t(
                "Выход через системный трей всегда закрывает программу полностью",
                "Quitting from the system tray always exits completely",
            ))),
            close_row,
        ))
        .child(divider())
        .child(setting_row(
            t("Запуск при входе в систему", "Launch at Login"),
            Some(SharedString::from(t(
                "Автоматически запускать SmoothSay при старте Windows",
                "Automatically start SmoothSay when signing in to Windows",
            ))),
            pill_toggle("gen-login", settings.launch_at_login, move |_, _, _| {
                let mut next = s_login.clone();
                next.launch_at_login = !next.launch_at_login;
                rt_login.save_settings(next);
            }),
        ))
        .when(settings.launch_at_login, |d| {
            d.child(
                div()
                    .w_full()
                    .pl(px(14.0))
                    .border_l_2()
                    .border_color(rgba(0x10B98144))
                    .child(setting_row(
                        t("Режим автозапуска", "Startup Mode"),
                        Some(SharedString::from(t(
                            "Запускать тихо в системном трее или сразу открывать окно",
                            "Start quietly in the system tray or open the main window",
                        ))),
                        div()
                            .flex()
                            .flex_wrap()
                            .items_center()
                            .gap(px(6.0))
                            .child(chip_btn(
                                "login-mode-tray",
                                t("Свёрнуто в трей", "Minimized to tray"),
                                settings.launch_minimized,
                                move |_, _, _| {
                                    let mut next = s_min_tray.clone();
                                    next.launch_minimized = true;
                                    rt_min_tray.save_settings(next);
                                },
                            ))
                            .child(chip_btn(
                                "login-mode-win",
                                t("Открывать окно", "Open window"),
                                !settings.launch_minimized,
                                move |_, _, _| {
                                    let mut next = s_min_win.clone();
                                    next.launch_minimized = false;
                                    rt_min_win.save_settings(next);
                                },
                            )),
                    )),
            )
        })
        .child(divider())
        .child(setting_row(
            t("Звуки начала и конца записи", "Recording Start & Stop Sounds"),
            None,
            pill_toggle("gen-sounds", settings.recording_sounds, move |_, _, _| {
                let mut next = s_snd.clone();
                next.recording_sounds = !next.recording_sounds;
                rt_snd.save_settings(next);
            }),
        ))
        .child(divider())
        .child(setting_row(
            t("Диагностика и лог-файл", "Diagnostics & Log File"),
            Some(SharedString::from(t(
                "Сохраняется рядом с программой (Logs/smoothsay.log)",
                "Saved alongside the app (Logs/smoothsay.log)",
            ))),
            secondary_btn("open-log", Some("icons/files.svg"), t("Открыть лог", "Open Log File"), |_, _, _| {
                if let Some(p) = logger::log_path() {
                    let _ = open_file_in_default_app(&p);
                }
            }),
        ))
}
