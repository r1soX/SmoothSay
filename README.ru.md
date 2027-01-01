<div align="center">

<img src="Sources/SmoothSayApp/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" alt="Иконка SmoothSay" width="120" height="120" />

# SmoothSay

[English](README.md) · **Русский**

### Диктуйте где угодно. Редактируйте выделенный текст голосом. Записывайте созвоны со спикерами.
**100% офлайн на macOS (Apple Silicon) и Windows (x64 Beta) — без облака, без подписок, открытый код (MIT).**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-111827?style=flat-square&logo=apple&logoColor=white)](https://github.com/r1soX/SmoothSay/releases)
[![Windows x64](https://img.shields.io/badge/Windows-10%2F11%20x64%20(Beta)-0078D4?style=flat-square&logo=windows&logoColor=white)](https://github.com/r1soX/SmoothSay/releases)
[![Swift 6](https://img.shields.io/badge/macOS-Swift%206-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Pure Rust + GPUI](https://img.shields.io/badge/Windows-Rust%20%2B%20GPUI-DEA584?style=flat-square&logo=rust&logoColor=white)](windows/Cargo.toml)
[![Последний релиз](https://img.shields.io/github/v/release/r1soX/SmoothSay?include_prereleases&style=flat-square&color=10B981)](https://github.com/r1soX/SmoothSay/releases)
[![Лицензия: MIT](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)
[![Boosty](https://img.shields.io/badge/Поддержать-Boosty-F15F2C?style=flat-square)](https://boosty.to/r1soX)

[![Скачать macOS (.dmg)](https://img.shields.io/badge/Скачать%20macOS%20(v1.5.1)-.dmg-10B981?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/r1soX/SmoothSay/releases/download/v1.5.1/SmoothSay-1.5.1-arm64.dmg)
[![Скачать Windows x64 (.exe)](https://img.shields.io/badge/Скачать%20Windows%20x64%20(v1.5.3)-.exe-0078D4?style=for-the-badge&logo=windows&logoColor=white)](https://github.com/r1soX/SmoothSay/releases/download/win-v1.5.3/SmoothSay-1.5.3-windows-x64-setup.exe)

[Сайт](https://r1sox.github.io/SmoothSay/) · [Все релизы](https://github.com/r1soX/SmoothSay/releases) · [Changelog macOS](CHANGELOG.md) · [Changelog Windows](windows/CHANGELOG.md) · [Сообщить об ошибке](https://github.com/r1soX/SmoothSay/issues) · [Поддержать проект](https://boosty.to/r1soX)

<br />

<img src="assets/screenshots/overview.png" alt="Обзор SmoothSay" width="820" />

</div>

---

## Чем SmoothSay отличается от аналогов?

Большинство диктовщиков для macOS либо требуют **подписку $15–30/мес**, либо отправляют ваш голос в облако, либо заставляют вручную настраивать локальные серверы. **SmoothSay** — это быстрое нативное SwiftUI-приложение, где всё работает **100% локально на вашем Mac**:

> **🚀 Три локальных STT-движка: `TinyASR` (38 МБ) + `NVIDIA Parakeet TDT 0.6B v3` + `whisper.cpp` Metal**  
> Выбирайте **`TinyASR Ultra-Fast`** (~38 МБ, ~0.12 с на CPU) ради мгновенного отклика, **`NVIDIA Parakeet TDT 0.6B v3`** (~640 МБ INT8, RU/EN + 23 языка с нативной пунктуацией на встроенном `sherpa-onnx`) или **`Whisper Large v3 Turbo`** для сложного шума и смешанной речи — при переключении в 1 клик неактивные модели автоматически выгружаются из RAM.

> **⚡ Голосовое редактирование выделенного текста (Voice Command Mode)**  
> Выделите любой текст в Почте, Telegram, Slack, Notion или Xcode → зажмите хоткей → скажите *«Сделай короче и вежливее»*, *«Переведи на английский»* или *«Оформи списком»*. Локальный ИИ перепишет и заменит выделенное прямо на месте — **без облака и копипасты**.

> **🎙️ Запись созвонов со спикерами (`[Вы]` / `[Собеседник]`) без ботов**  
> Пишет ваш микрофон и системный звук Mac (Zoom, Google Meet, Telegram, YouTube) на **раздельные синхронизированные дорожки** через встроенный `ScreenCaptureKit` — без BlackHole и без сторонних ботов на звонке. На выходе — хронологический диалог `[Вы]` / `[Собеседник]` и 1-клик **Саммари**, **Задачи** и **Письмо-итоги**.

---

## SmoothSay против платных аналогов

| Возможность | SmoothSay | Wispr Flow / Superwhisper / MacWhisper Pro |
| :--- | :---: | :---: |
| **Два офлайн STT-движка (`whisper.cpp` Metal + `TinyASR` 38 МБ CPU)** | Бесплатно и безлимитно | Платная Pro / Подписка |
| **⚡ Голосовое редактирование выделенного текста везде в macOS** | **100% офлайн и бесплатно** | Только облако / $15+/мес |
| **🎙️ Запись созвонов со спикерами (`[Вы]` / `[Собеседник]`)** | **Есть (без драйверов и ботов)** | $15–30/мес или Pro-версия |
| **Локальный ИИ-редактор в 1 клик (`Qwen2.5` на `llama.cpp`)** | **Есть (без настройки)** | Свой API / Платно |
| **Офлайн-перевод речи RU ↔ EN** | **Есть** | Облако / Платно |
| **Умный стиль ИИ по приложению (`Авто`: Почта / IDE / Чат)** | **Есть** | Подписка |
| **Очередь аудио/видео + Авто-папка (`.txt`, `.md`, `.srt`, `.vtt`, `.pdf`)** | **Есть** | Платная Pro-версия |
| **Стеклянный HUD (клавиши `1`/`2`/`3`/`Esc` + 5 анимаций)** | **Есть** | Ограничено |
| **Отправка голоса в облако / телеметрия** | **Нет (100% локально)** | Часто требуется облако |

---

## Скриншоты

<table>
  <tr>
    <td align="center" width="50%">
      <img src="assets/screenshots/models-and-ai.png" alt="Модели и ИИ (Whisper, TinyASR, NVIDIA Parakeet, Qwen)" />
      <br />
      <sub><b>Модели и ИИ: Whisper, TinyASR (38 МБ), NVIDIA Parakeet и Qwen2.5</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/screenshots/settings-hud.png" alt="Плавающий HUD и настройки" />
      <br />
      <sub><b>Плавающий HUD, 5 голосовых анимаций и предпросмотр</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="assets/screenshots/files-and-video.png" alt="Файлы, видео и запись созвонов" />
      <br />
      <sub><b>Файлы, созвоны (<code>[Вы]</code> / <code>[Собеседник]</code>) и авто-папка</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/screenshots/updates.png" alt="Обновления и сворачиваемая история версий" />
      <br />
      <sub><b>Каналы Стабильный / Бета и сворачиваемая история версий</b></sub>
    </td>
  </tr>
</table>

---

## Основные возможности

### 🎙️ Мгновенная диктовка и голосовые команды
- **Два локальных STT-движка (переключение в 1 клик):**
  - **`TinyASR Ultra-Fast` (EN / RU / UK, ~38 МБ):** INT4 Zipformer от Telegram (Apache-2.0) полностью на CPU Apple Silicon (~60× быстрее реального времени, ~0.12 с на фразу, в 3× меньше RAM) с автоопределением языка (`TinyLID`), подсказками словаря и таймкодами.
  - **`whisper.cpp` Metal (`Large v3 Turbo`, `Medium`, `Small`, `Base`):** GPU-ускорение с `flash_attn` и динамическим `audio_ctx` для максимальной точности в шуме и смешанной речи RU + EN.
  - При переключении неактивный движок автоматически выгружается из памяти.
- **Голосовое редактирование текста:** выделите текст в любом приложении, зажмите клавишу и дайте команду голосом — локальный ИИ перепишет текст на месте (а при ошибке никогда не затрёт оригинал).
- **Гибкие хоткеи:** удержание или двойной тап `Right Option`, `Left Option`, `Fn / 🌐`, одиночные `F1`–`F12` или любая своя комбинация (`⌥ Space`, `⌘ ⇧ D`).
- **Бережная работа с буфером и звуком:** сохраняет картинки и форматирование в буфере обмена, автоматически переключается на системный микрофон при отключении AirPods и приглушает музыку на время записи.

### 🪟 Плавающий стеклянный HUD
- **Управление с клавиатуры:** текст вставляется сразу, а в HUD можно нажать **`1`** (*Как есть*), **`2`** (*Улучшить ИИ*), **`3`** (*Перевести RU↔EN*) или **`Esc`** (*Отмена*) — клавиши перехватываются чисто и не печатаются в активный документ.
- **5 живых анимаций записи:** *Полоски*, *Живая волна*, *Сфера*, *Точки* и *Спектр* — с превью на фоне рабочего стола, кнопкой «Проверить на экране» и поддержкой Reduce Motion.
- **Живое переключение RU ↔ EN:** мгновенно меняет язык меню, окон, HUD и «Истории версий» без перезапуска.

### ✨ Локальный ИИ в 1 клик и офлайн-перевод
- **Единый центр «Модели и ИИ»:** скачивание и переключение Whisper, `TinyASR (38 МБ)` и `Qwen2.5` (`1.5B` Быстрая / `3B` Точная) в одном месте, подсчёт места на диске и «Показать в Finder».
- **Умный стиль по приложению (`Авто`):** сам выбирает *Деловой* стиль для Почты, *Краткий* — для IDE/Терминала и *Естественный* — для мессенджеров.
- **Офлайн-перевод RU ↔ EN:** говорите по-русски и получайте естественный английский (или наоборот) в 1 клик в HUD или автоматически.
- **Оптимизировано под 8 ГБ Mac:** настроенный `llama-server` (`--flash-attn`, `q8_0` KV-кэш) и быстрая автовыгрузка памяти при простое (90 с на 8 ГБ Mac).

### 🎬 Созвоны, файлы и авто-папка
- **Запись созвонов со спикерами:** раздельные дорожки микрофона и системного звука Mac автоматически склеиваются в диалог `[Вы]` / `[Собеседник]` с таймкодами.
- **1-клик ИИ-шаблоны:** кнопки **«Саммари»**, **«Задачи»** и **«Письмо-итоги»**, плюс чат **«Спросить ИИ по тексту»** полностью офлайн.
- **Очередь файлов и Авто-папка:** поддержка `.mp4`, `.mov`, `.m4a`, `.mp3`, `.wav`, `.ogg` и экспорт в `.txt`, `.md`, `.srt`, `.vtt` и многостраничный `.pdf`.

### 📖 История, словарь и голосовые сниппеты
- **Отдельные вкладки «История» и «Словарь» (`⌘F`):** быстрый поиск по диктовкам, приложениям и терминам, раскрытие «Было / Стало ИИ».
- **Голосовые сниппеты:** любые замены в словаре (например, `моя почта` → `name@domain.com`) подставляются автоматически сразу после диктовки.

---

## Установка

### macOS (Apple Silicon `M1`–`M4`, macOS 14.0+)

#### Вариант 1: Через Homebrew (рекомендуется)

```bash
brew tap r1sox/smoothsay https://github.com/r1soX/SmoothSay
brew install --cask smoothsay
```

#### Вариант 2: Скачать `.dmg` вручную

1. Скачайте [**SmoothSay-1.5.1-arm64.dmg**](https://github.com/r1soX/SmoothSay/releases/download/v1.5.1/SmoothSay-1.5.1-arm64.dmg) напрямую (или выберите нужную версию на [GitHub Releases](https://github.com/r1soX/SmoothSay/releases)).
2. Перетащите **SmoothSay.app** в `/Applications` и запустите.
3. Выдайте два разрешения (**Микрофон** и **Универсальный доступ**; **Запись экрана** — только по желанию для системного звука созвонов).
4. Скачайте **`TinyASR Ultra-Fast (38 МБ)`** или **`Large v3 Turbo (Q5_0)`** во вкладке **«Модели и ИИ»**.

<details>
<summary><b>Примечание по первому запуску на macOS (сборки без платного Developer ID)</b></summary>

Поскольку SmoothSay — бесплатный open-source проект без платного сертификата Apple Developer ID, при первом запуске macOS Gatekeeper может показать предупреждение. Чтобы открыть приложение:
- Перейдите в **Системные настройки → Конфиденциальность и безопасность** и нажмите **Открыть всё равно**, **или**
- Выполните в Терминале:
  ```bash
  xattr -cr /Applications/SmoothSay.app
  ```

</details>

### Windows (10 / 11 x64 — Pure Rust + GPUI)

1. Скачайте установщик [**SmoothSay-1.5.3-windows-x64-setup.exe**](https://github.com/r1soX/SmoothSay/releases/download/win-v1.5.3/SmoothSay-1.5.3-windows-x64-setup.exe) напрямую (или посмотрите все версии на [GitHub Releases](https://github.com/r1soX/SmoothSay/releases)).
2. Запустите установщик (по умолчанию устанавливается в `C:\SmoothSay` — все модели, настройки и локальный `llama-server` хранятся рядом с программой).
3. Скачайте **`TinyASR Ultra-Fast (38 МБ)`** или **`Whisper Large v3 Turbo`** во вкладке **«Модели и ИИ»**.
4. Встроенный апдейтер поддерживает каналы **Стабильный** и **Бета** с установкой обновлений в 1 клик.

> **Чистая нативная архитектура Windows:** без Electron, без WebView2 и без Node.js — написано на **Pure Rust + GPUI (Direct3D 11 + DirectWrite)** с WASAPI-аудио, плавным 120 FPS овальным HUD (`1`/`2`/`3`/`Esc`), глобальными клавишами клавиатуры и мыши, работой в системном трее и локальным `llama-server` + `Qwen2.5`.

---

## Приватность и безопасность

- **100% локально:** распознавание (`whisper.cpp` и `TinyASR`), локальный ИИ (`llama-server` на `127.0.0.1` со случайным `--api-key`), словарь и база SQLite не покидают ваш Mac.
- **Подписанные автообновления Sparkle 2:** каждый релиз проверяется по **EdDSA**-подписи; есть переключение на **Бета**-канал и откат на **Stable** в 1 клик.
- **Минимум прав:** только **Микрофон** и **Универсальный доступ** (и опционально **Запись экрана** для созвонов).

---

## Локальная разработка

```bash
# Установка инструментов
brew install xcodegen swiftlint

# Генерация Xcode-проекта
xcodegen generate && open SmoothSay.xcodeproj

# Линтинг, 123 модульных теста и тесты релизных скриптов
swiftlint lint --strict
swift test
python3 -m unittest discover -s scripts/release/tests -v
```

- `Sources/SmoothSayCore/` — чистое Swift 6 ядро (`Hotkeys`, `Audio`, `STT`, `PostProcessing`, `Redaction`, `Injection`, `Storage`, `Orchestrator`, `Updates`), **123 юнит-теста**.
- `Sources/SmoothSayApp/` — нативное macOS-приложение на SwiftUI + AppKit (`DesignSystem`, `MenuBar`, `HUD`, `Permissions`, `Window`, `Updates`).
- `windows/` — нативный Windows x64 проект на **Pure Rust + GPUI** (`crates/tinyasr`, `crates/smoothsay-core`, `app/`, NSIS-установщик в `packaging/installer.nsi`). Отдельное версионирование по тегам `win-v*`.

---

## Поддержать проект

Если SmoothSay экономит вам время каждый день — поставьте звёздочку ⭐ репозиторию или поддержите разработку на [Boosty](https://boosty.to/r1soX).

Лицензия [MIT](LICENSE). Автор: [r1soX](https://github.com/r1soX).
