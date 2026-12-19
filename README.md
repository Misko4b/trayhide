# TrayHide

Ultra-lightweight macOS menu bar icon hider written in **Rust** + native Cocoa. Works like the Windows system tray chevron (`‹` / `›`) with **zero macOS permissions**, **zero telemetry**, and **< 1 ms** toggle speed.

![TrayHide preview](assets/preview.png)

[English](#english) · [Русский](#русский)

---

## English

### Features
- **One clean button (`›` / `‹`):** hold `⌘` and drag `›` to the right of the icons you want hidden — everything to its left hides, everything to its right stays always visible.
- **Instant toggle:** left-click `›` / `‹` responds on mouse-down (`< 1 ms` zero-lag overlay when Reduce Transparency is on; automatic native spacer fallback on translucent menu bars).
- **Multi-monitor & fullscreen aware:** syncs across all displays and automatically stays out of fullscreen apps.
- **Right-click menu:** auto-hide timer (`5s` / `10s` / `30s` / manual), start collapsed on login, Launch at Login.
- **Zero bloat & zero permissions:** no Accessibility, no Screen Recording, 0 third-party Rust crates, 0 network frameworks (`otool -L`), **396 KB** binary, **0% idle CPU**.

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
- **Одна кнопка (`›` / `‹`):** зажми `⌘` и перетащи `›` правее иконок, которые хочешь скрыть — всё левее прячется, всё правее остаётся видно всегда.
- **Мгновенный отклик:** левый клик по `›` / `‹` срабатывает сразу на нажатии мыши (`< 1 мс` при включённом `Reduce Transparency` и автоматический фоллбэк на классический разделитель для прозрачного бара).
- **Несколько мониторов и фуллскрин:** работает на всех экранах и не мешает полноэкранным играм и видео.
- **Правый клик:** автоскрытие через `5` / `10` / `30` секунд (или вручную), старт в свёрнутом виде и автозапуск с macOS.
- **Никаких разрешений и 0 нагрузки:** без Accessibility, без Записи экрана, 0 сторонних крейтов, 0 сетевых фреймворков (`otool -L`), бинарник **396 КБ**, **0% CPU** в простое.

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
