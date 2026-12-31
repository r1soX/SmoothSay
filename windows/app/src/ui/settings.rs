use crate::hud::draw_hud_capsule;
use crate::logger;
use crate::platform::open_file_in_default_app;
use crate::state::{AppRuntime, HudPhase, HudVisualState};
use crate::theme::{
    keycap, page_header, pill_toggle, primary_button, secondary_button, section_title,
    segmented_control, surface_card, EMERALD, TEXT_MUTED, TEXT_PRIMARY, TEXT_SECONDARY,
};
use crate::ui::UiLocalState;
use egui::{Color32, CornerRadius, Frame, Margin, RichText, Stroke, Ui};
use smoothsay_core::domain::{PostProcessingTone, TranslationMode};
use std::sync::Arc;

pub fn render(ui: &mut Ui, runtime: &Arc<AppRuntime>, local: &mut UiLocalState, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };

    page_header(
        ui,
        t("Настройки", "Settings"),
        t(
            "Горячие клавиши, локальный ИИ-редактор, внешний вид HUD и поведение системы",
            "Hotkeys, local AI editor, HUD appearance, and system behavior",
        ),
    );

    segmented_control(
        ui,
        &mut local.settings_subtab,
        &[
            (0, t("Диктовка", "Dictation")),
            (1, t("ИИ и перевод", "AI & Translation")),
            (2, t("Внешний вид HUD", "HUD Appearance")),
            (3, t("Основные", "General")),
        ],
    );
    ui.add_space(12.0);

    match local.settings_subtab {
        0 => render_dictation_tab(ui, runtime, local, is_ru),
        1 => render_ai_tab(ui, runtime, is_ru),
        2 => render_hud_tab(ui, runtime, is_ru),
        _ => render_general_tab(ui, runtime, is_ru),
    }
}

fn render_dictation_tab(ui: &mut Ui, runtime: &Arc<AppRuntime>, local: &mut UiLocalState, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let mut settings = runtime.settings_snapshot();
    let mut dirty = false;

    // Hotkey recorder card (keyboard + mouse!)
    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.vertical(|ui| {
                ui.label(
                    RichText::new(t("Горячая клавиша диктовки", "Dictation Hotkey"))
                        .size(14.5)
                        .strong()
                        .color(TEXT_PRIMARY),
                );
                ui.label(
                    RichText::new(t(
                        "Зажми клавишу или кнопку мыши для записи, отпусти — для вставки текста",
                        "Hold key or mouse button to record, release to transcribe and paste",
                    ))
                    .size(12.0)
                    .color(TEXT_SECONDARY),
                );
            });
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if local.capturing_hotkey {
                    if primary_button(ui, t("Нажми клавишу или кнопку мыши…", "Press key or mouse button…")).clicked() {
                        local.capturing_hotkey = false;
                    }
                } else if secondary_button(ui, t("Назначить клавишу", "Record Hotkey")).clicked() {
                    local.capturing_hotkey = true;
                }
                keycap(ui, &settings.hotkey_label);
            });
        });

        // Capture next key or mouse button inside egui
        if local.capturing_hotkey {
            let captured = capture_next_input(ui);
            if let Some((trigger, vk, label)) = captured {
                settings.hotkey_trigger = trigger;
                settings.hotkey_vk = vk;
                settings.hotkey_label = label;
                local.capturing_hotkey = false;
                dirty = true;
            }
        }

        ui.add_space(10.0);
        ui.horizontal_wrapped(|ui| {
            ui.label(RichText::new(t("Быстрый выбор:", "Presets:")).size(12.0).color(TEXT_MUTED));
            let presets = [
                ("rightAlt", 0xA5u32, "Right Alt"),
                ("leftAlt", 0xA4, "Left Alt"),
                ("f9", 0x78, "F9"),
                ("mouse4", 0x05, "Mouse 4"),
                ("mouse5", 0x06, "Mouse 5"),
                ("mouseMiddle", 0x04, "Middle Mouse"),
            ];
            for (trig, vk, lbl) in presets {
                let selected = settings.hotkey_trigger == trig;
                if ui.selectable_label(selected, lbl).clicked() {
                    settings.hotkey_trigger = trig.into();
                    settings.hotkey_vk = vk;
                    settings.hotkey_label = lbl.into();
                    local.capturing_hotkey = false;
                    dirty = true;
                }
            }
        });
    });

    ui.add_space(10.0);

    // Microphone & Speech Language
    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Микрофон:", "Microphone:")).size(13.0).color(TEXT_PRIMARY));
            let mics = runtime.microphones.lock().map(|g| g.clone()).unwrap_or_default();
            let current_mic = settings
                .selected_microphone
                .clone()
                .unwrap_or_else(|| t("Системный по умолчанию", "System Default").to_string());
            egui::ComboBox::from_id_salt("mic_select")
                .selected_text(&current_mic)
                .width(260.0)
                .show_ui(ui, |ui| {
                    if ui
                        .selectable_label(settings.selected_microphone.is_none(), t("Системный по умолчанию", "System Default"))
                        .clicked()
                    {
                        settings.selected_microphone = None;
                        dirty = true;
                    }
                    for mic in &mics {
                        if ui
                            .selectable_label(settings.selected_microphone.as_deref() == Some(mic.as_str()), mic)
                            .clicked()
                        {
                            settings.selected_microphone = Some(mic.clone());
                            dirty = true;
                        }
                    }
                });
            if secondary_button(ui, t("Обновить", "Refresh")).clicked() {
                runtime.refresh_microphones_async();
            }
        });

        ui.add_space(10.0);
        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Язык речи:", "Speech language:")).size(13.0).color(TEXT_PRIMARY));
            let langs = [
                ("auto", t("Авто (TinyLID / автоопределение)", "Auto (TinyLID / auto-detect)")),
                ("ru", "Русский (ru)"),
                ("en", "English (en)"),
            ];
            let current_lbl = langs
                .iter()
                .find(|(code, _)| *code == settings.speech_language)
                .map(|(_, l)| *l)
                .unwrap_or("Auto");
            egui::ComboBox::from_id_salt("speech_lang")
                .selected_text(current_lbl)
                .width(260.0)
                .show_ui(ui, |ui| {
                    for (code, lbl) in langs {
                        if ui.selectable_label(settings.speech_language == code, lbl).clicked() {
                            settings.speech_language = code.into();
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

fn render_ai_tab(ui: &mut Ui, runtime: &Arc<AppRuntime>, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let mut settings = runtime.settings_snapshot();
    let mut dirty = false;

    surface_card(ui, |ui| {
        section_title(ui, t("Локальный ИИ-редактор", "Local AI Editor"));
        ui.add_space(8.0);

        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Режим обработки:", "Processing mode:")).size(13.0).color(TEXT_PRIMARY));
            let modes = [
                ("rawOnly", t("Только текст (без ИИ)", "Raw text only")),
                ("askInHUD", t("Спрашивать в HUD (1/2/3)", "Ask in HUD (1/2/3)")),
                ("autoAI", t("Авто-улучшение ИИ", "Auto AI polish")),
            ];
            let cur = modes
                .iter()
                .find(|(id, _)| *id == settings.ai_mode)
                .map(|(_, l)| *l)
                .unwrap_or("Ask in HUD");
            egui::ComboBox::from_id_salt("ai_mode")
                .selected_text(cur)
                .width(240.0)
                .show_ui(ui, |ui| {
                    for (id, lbl) in modes {
                        if ui.selectable_label(settings.ai_mode == id, lbl).clicked() {
                            settings.ai_mode = id.into();
                            dirty = true;
                        }
                    }
                });
        });

        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Провайдер ИИ:", "AI Provider:")).size(13.0).color(TEXT_PRIMARY));
            let providers = [
                ("localLlama", t("Встроенный llama-server (Qwen2.5)", "Built-in llama-server (Qwen2.5)")),
                ("ollama", "Ollama (localhost:11434)"),
                ("openai", t("OpenAI-совместимый API", "OpenAI-compatible API")),
            ];
            let cur = providers
                .iter()
                .find(|(id, _)| *id == settings.ai_provider)
                .map(|(_, l)| *l)
                .unwrap_or("Built-in llama-server");
            egui::ComboBox::from_id_salt("ai_provider")
                .selected_text(cur)
                .width(260.0)
                .show_ui(ui, |ui| {
                    for (id, lbl) in providers {
                        if ui.selectable_label(settings.ai_provider == id, lbl).clicked() {
                            settings.ai_provider = id.into();
                            dirty = true;
                        }
                    }
                });
        });

        if settings.ai_provider == "ollama" {
            ui.add_space(8.0);
            ui.horizontal(|ui| {
                ui.label(RichText::new("Ollama URL:").size(12.5).color(TEXT_SECONDARY));
                if ui.text_edit_singleline(&mut settings.ollama_base_url).changed() {
                    dirty = true;
                }
            });
            ui.horizontal(|ui| {
                ui.label(RichText::new("Model:").size(12.5).color(TEXT_SECONDARY));
                if ui.text_edit_singleline(&mut settings.ollama_model).changed() {
                    dirty = true;
                }
            });
        } else if settings.ai_provider == "openai" {
            ui.add_space(8.0);
            ui.horizontal(|ui| {
                ui.label(RichText::new("Base URL:").size(12.5).color(TEXT_SECONDARY));
                if ui.text_edit_singleline(&mut settings.openai_base_url).changed() {
                    dirty = true;
                }
            });
            ui.horizontal(|ui| {
                ui.label(RichText::new("Model:").size(12.5).color(TEXT_SECONDARY));
                if ui.text_edit_singleline(&mut settings.openai_model).changed() {
                    dirty = true;
                }
            });
            ui.horizontal(|ui| {
                ui.label(RichText::new("API Key:").size(12.5).color(TEXT_SECONDARY));
                if ui
                    .add(egui::TextEdit::singleline(&mut settings.openai_api_key).password(true))
                    .changed()
                {
                    dirty = true;
                }
            });
        }

        ui.add_space(10.0);
        ui.separator();
        ui.add_space(10.0);

        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Стиль текста:", "Tone:")).size(13.0).color(TEXT_PRIMARY));
            let tones = [
                (PostProcessingTone::Auto, t("Авто (по приложению)", "Auto (per app)")),
                (PostProcessingTone::Natural, t("Естественный", "Natural")),
                (PostProcessingTone::Professional, t("Деловой", "Professional")),
                (PostProcessingTone::Concise, t("Краткий", "Concise")),
            ];
            let cur = tones
                .iter()
                .find(|(v, _)| *v == settings.ai_tone)
                .map(|(_, l)| *l)
                .unwrap_or("Auto");
            egui::ComboBox::from_id_salt("ai_tone")
                .selected_text(cur)
                .width(220.0)
                .show_ui(ui, |ui| {
                    for (v, lbl) in tones {
                        if ui.selectable_label(settings.ai_tone == v, lbl).clicked() {
                            settings.ai_tone = v;
                            dirty = true;
                        }
                    }
                });
        });

        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Автоперевод:", "Auto-translation:")).size(13.0).color(TEXT_PRIMARY));
            let modes = [
                (TranslationMode::Disabled, t("Отключён", "Disabled")),
                (TranslationMode::ToEnglish, t("На английский (→ EN)", "To English (→ EN)")),
                (TranslationMode::ToRussian, t("На русский (→ RU)", "To Russian (→ RU)")),
            ];
            let cur = modes
                .iter()
                .find(|(v, _)| *v == settings.translation_mode)
                .map(|(_, l)| *l)
                .unwrap_or("Disabled");
            egui::ComboBox::from_id_salt("trans_mode")
                .selected_text(cur)
                .width(220.0)
                .show_ui(ui, |ui| {
                    for (v, lbl) in modes {
                        if ui.selectable_label(settings.translation_mode == v, lbl).clicked() {
                            settings.translation_mode = v;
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

fn render_hud_tab(ui: &mut Ui, runtime: &Arc<AppRuntime>, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let mut settings = runtime.settings_snapshot();
    let mut dirty = false;

    // Live macOS-style HUD preview stage (animation-only pill, no "Listening" text!)
    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            section_title(ui, t("Предпросмотр HUD", "HUD Preview"));
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if primary_button(ui, t("Проверить на экране", "Test on Screen")).clicked() {
                    runtime.preview_hud_async();
                }
            });
        });
        ui.add_space(10.0);

        ui.ctx().request_repaint_after(std::time::Duration::from_millis(40));
        let secs = ui.input(|i| i.time) as f32;
        let sim_lv = if (secs * 2.4).sin() > -0.25 {
            0.3 + 0.6 * (secs * 6.5).sin().abs()
        } else {
            0.06
        };
        let demo_hud = HudVisualState {
            phase: HudPhase::Recording,
            voice_edit: false,
            started_at: Some(std::time::Instant::now()),
            ..Default::default()
        };

        Frame::NONE
            .fill(Color32::from_rgb(15, 15, 18))
            .stroke(Stroke::new(1.0, Color32::from_rgba_unmultiplied(255, 255, 255, 18)))
            .corner_radius(CornerRadius::same(12))
            .inner_margin(Margin::symmetric(16, 22))
            .show(ui, |ui| {
                ui.set_min_width(ui.available_width());
                ui.vertical_centered(|ui| {
                    draw_hud_capsule(
                        ui,
                        &demo_hud,
                        &settings.hud_animation,
                        settings.show_recording_timer,
                        is_ru,
                        sim_lv,
                        None,
                    );
                });
            });
    });

    ui.add_space(10.0);

    surface_card(ui, |ui| {
        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Анимация записи:", "Recording animation:")).size(13.0).color(TEXT_PRIMARY));
            let styles = [
                ("classicBars", t("Классические полосы", "Classic Bars")),
                ("voiceOrb", t("Сфера голоса", "Voice Orb")),
                ("pulseDots", t("Пульсирующие точки", "Pulse Dots")),
                ("fluidWave", t("Плавная волна", "Fluid Wave")),
                ("spectrum", t("Спектр", "Spectrum")),
            ];
            let cur = styles
                .iter()
                .find(|(id, _)| *id == settings.hud_animation)
                .map(|(_, l)| *l)
                .unwrap_or("Classic Bars");
            egui::ComboBox::from_id_salt("hud_anim")
                .selected_text(cur)
                .width(220.0)
                .show_ui(ui, |ui| {
                    for (id, lbl) in styles {
                        if ui.selectable_label(settings.hud_animation == id, lbl).clicked() {
                            settings.hud_animation = id.into();
                            dirty = true;
                        }
                    }
                });
        });

        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Позиция на экране:", "Screen position:")).size(13.0).color(TEXT_PRIMARY));
            if ui.selectable_label(settings.hud_position == "top", t("Сверху", "Top")).clicked() {
                settings.hud_position = "top".into();
                dirty = true;
            }
            if ui.selectable_label(settings.hud_position == "bottom", t("Снизу", "Bottom")).clicked() {
                settings.hud_position = "bottom".into();
                dirty = true;
            }
        });

        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.label(RichText::new(t("Показывать таймер записи", "Show recording timer")).size(13.0).color(TEXT_PRIMARY));
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if pill_toggle(ui, &mut settings.show_recording_timer).changed() {
                    dirty = true;
                }
            });
        });
    });

    if dirty {
        runtime.save_settings(settings);
    }
}

fn render_general_tab(ui: &mut Ui, runtime: &Arc<AppRuntime>, is_ru: bool) {
    let t = |ru: &'static str, en: &'static str| if is_ru { ru } else { en };
    let mut settings = runtime.settings_snapshot();
    let mut dirty = false;

    surface_card(ui, |ui| {
        section_title(ui, t("Язык интерфейса", "Interface Language"));
        ui.add_space(8.0);
        ui.horizontal(|ui| {
            if ui.selectable_label(settings.ui_language == "ru", "Русский").clicked() {
                settings.ui_language = "ru".into();
                dirty = true;
            }
            if ui.selectable_label(settings.ui_language == "en", "English").clicked() {
                settings.ui_language = "en".into();
                dirty = true;
            }
        });

        ui.add_space(12.0);
        ui.separator();
        ui.add_space(10.0);
        section_title(ui, t("Система и поведение", "System & Behavior"));
        ui.add_space(8.0);

        ui.horizontal(|ui| {
            ui.label(
                RichText::new(t("Запуск при входе в систему", "Launch at login"))
                    .size(13.0)
                    .color(TEXT_PRIMARY),
            );
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if pill_toggle(ui, &mut settings.launch_at_login).changed() {
                    dirty = true;
                }
            });
        });

        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.label(
                RichText::new(t("Звуки начала и конца записи", "Start & stop recording sounds"))
                    .size(13.0)
                    .color(TEXT_PRIMARY),
            );
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if pill_toggle(ui, &mut settings.recording_sounds).changed() {
                    dirty = true;
                }
            });
        });

        ui.add_space(12.0);
        ui.separator();
        ui.add_space(10.0);
        section_title(ui, t("Диагностика", "Diagnostics"));
        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.label(
                RichText::new(t(
                    "Лог-файл сохраняется в папке программы (Logs/smoothsay.log)",
                    "Log file is saved in the app folder (Logs/smoothsay.log)",
                ))
                .size(12.0)
                .color(TEXT_SECONDARY),
            );
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if secondary_button(ui, t("Открыть лог", "Open Log File")).clicked() {
                    if let Some(p) = logger::log_path() {
                        let _ = open_file_in_default_app(&p);
                    }
                }
            });
        });
    });

    if dirty {
        runtime.save_settings(settings);
    }
}

fn capture_next_input(ui: &Ui) -> Option<(String, u32, String)> {
    ui.input(|i| {
        if i.pointer.button_pressed(egui::PointerButton::Middle) {
            return Some(("mouseMiddle".into(), 0x04, "Middle Mouse".into()));
        }
        if i.pointer.button_pressed(egui::PointerButton::Extra1) {
            return Some(("mouse4".into(), 0x05, "Mouse 4".into()));
        }
        if i.pointer.button_pressed(egui::PointerButton::Extra2) {
            return Some(("mouse5".into(), 0x06, "Mouse 5".into()));
        }
        for ev in &i.events {
            if let egui::Event::Key { key, pressed: true, .. } = ev {
                if let Some((vk, label)) = egui_key_to_win_vk(*key) {
                    return Some(("custom".into(), vk, label.into()));
                }
            }
        }
        None
    })
}

fn egui_key_to_win_vk(key: egui::Key) -> Option<(u32, &'static str)> {
    use egui::Key;
    match key {
        Key::F1 => Some((0x70, "F1")),
        Key::F2 => Some((0x71, "F2")),
        Key::F3 => Some((0x72, "F3")),
        Key::F4 => Some((0x73, "F4")),
        Key::F5 => Some((0x74, "F5")),
        Key::F6 => Some((0x75, "F6")),
        Key::F7 => Some((0x76, "F7")),
        Key::F8 => Some((0x77, "F8")),
        Key::F9 => Some((0x78, "F9")),
        Key::F10 => Some((0x79, "F10")),
        Key::F11 => Some((0x7A, "F11")),
        Key::F12 => Some((0x7B, "F12")),
        Key::Space => Some((0x20, "Space")),
        Key::Tab => Some((0x09, "Tab")),
        Key::Insert => Some((0x2D, "Insert")),
        Key::Home => Some((0x24, "Home")),
        Key::End => Some((0x23, "End")),
        Key::PageUp => Some((0x21, "PageUp")),
        Key::PageDown => Some((0x22, "PageDown")),
        Key::Backtick => Some((0xC0, "`")),
        _ => None,
    }
}
