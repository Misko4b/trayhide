# TrayHide

Ultra-lightweight macOS menu bar icon hider written in **Rust** + native Cocoa. Works like the Windows system tray chevron (`‹` / `›`), requires **zero macOS permissions**, and has **zero telemetry**.

[English](#english) · [Русский](#русский)

---

## English

### What it does
- **Clean menu bar in 1 click:** puts a tiny `|  ›` divider in your macOS menu bar. Hold `⌘` and drag any icons you want hidden to the **left** of `|`.
- **Left-click `›` / `‹`** to instantly collapse or expand hidden icons.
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
- **Чистая строка меню в 1 клик:** добавляет в верхний бар компактный разделитель `|  ›`. Зажми `⌘` и перетащи любые лишние иконки **левее** палочки `|`.
- **Левый клик по `›` / `‹`** мгновенно прячет или раскрывает скрытые иконки (как системный трей в Windows).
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
