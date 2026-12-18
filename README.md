# TrayHide

Ultra-lightweight macOS menu bar icon hider written in **Rust** + native Cocoa. Works like the Windows system tray chevron (`‹` / `›`), requires **zero macOS permissions**, and has **zero telemetry**.

[English](#english) · [Русский](#русский)

---

## English

### What it does
- **Clean menu bar with 1 button:** puts a single chevron (`›` / `‹`) in your macOS menu bar — no confusing second `|` bar. Hold `⌘` and drag `›` to the right of the icons you want hidden (anything to the right of `›` stays always visible).
- **Left-click `›` / `‹`** to instantly hide or reveal every icon to the left of the arrow (triggers on mouse-down; `< 1 ms` zero-lag overlay when Reduce Transparency is enabled, automatic native spacer fallback on translucent menu bars).
- **Right-click `‹` / `›`** for auto-hide timer (`5s` / `10s` / `30s` / manual), start collapsed on login, and Launch at Login.
- **Zero permissions & zero bloat:** requires **no Accessibility** and **no Screen Recording** permission. 0 third-party Rust crates, 0 network frameworks (`otool -L`), ~394 KB binary, 0% idle CPU.

### Install (macOS 14+, Apple Silicon & Intel)
Requires Xcode Command Line Tools (`xcode-select --install`) and [Rust 1.85+](https://rustup.rs/).

```bash
git clone https://github.com/Misko4b/trayhide.git
cd trayhide
./scripts/install.sh
```

**Uninstall:** `./scripts/uninstall.sh`

---

## Русский

### Что умеет
- **Одна кнопка без лишней путаницы:** добавляет в верхний бар одну компактную стрелку `›` / `‹` (без отдельной палочки `|`). Зажми `⌘` и перетащи `›` правее иконок, которые хочешь скрыть (всё правее `›` остаётся видно всегда).
- **Левый клик по `›` / `‹`** мгновенно прячет или раскрывает все иконки левее стрелки (срабатывает сразу на нажатии мыши; `< 1 мс` без задержек `ControlCentre` при включённом `Reduce Transparency` и автоматический фоллбэк на классический разделитель для прозрачного бара).
- **Правый клик по `‹` / `›`** открывает настройки: автоскрытие через `5` / `10` / `30` секунд (или вручную), старт в свёрнутом виде и автозапуск с macOS.
- **Никаких разрешений и 0 нагрузки:** не требует **ни Accessibility, ни Запись экрана**. 0 сторонних крейтов, 0 сетевых фреймворков (`otool -L`), бинарник ~394 КБ, 0% CPU в простое.

### Установка (macOS 14+, Apple Silicon и Intel)
Нужны Xcode Command Line Tools (`xcode-select --install`) и [Rust 1.85+](https://rustup.rs/).

```bash
git clone https://github.com/Misko4b/trayhide.git
cd trayhide
./scripts/install.sh
```

**Удаление:** `./scripts/uninstall.sh`

---

MIT License — see [LICENSE](LICENSE).
