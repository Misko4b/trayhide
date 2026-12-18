mod config;

use std::env;
use std::sync::{Mutex, OnceLock};

use config::Config;

const VERSION: &str = env!("CARGO_PKG_VERSION");

unsafe extern "C" {
    fn trayhide_macos_init_and_run(
        initial_collapsed: i32,
        start_collapsed: i32,
        autohide_seconds: i32,
        launch_at_login: i32,
    );
    fn trayhide_macos_apply_state(
        is_collapsed: i32,
        autohide_seconds: i32,
        start_collapsed: i32,
        launch_at_login: i32,
    );
    fn trayhide_macos_set_launch_at_login(enabled: i32) -> i32;
    fn trayhide_macos_is_launch_at_login_enabled() -> i32;
}

struct AppState {
    config: Config,
    is_collapsed: bool,
}

static STATE: OnceLock<Mutex<AppState>> = OnceLock::new();

fn state() -> &'static Mutex<AppState> {
    STATE.get_or_init(|| {
        let (mut cfg, is_first_run) = Config::load();
        if unsafe { trayhide_macos_is_launch_at_login_enabled() != 0 } {
            cfg.launch_at_login = true;
        }
        // On first-ever launch, start expanded so user immediately sees `›` and can Cmd+drag it into place.
        let initial_collapsed = !is_first_run && cfg.start_collapsed;
        Mutex::new(AppState {
            config: cfg,
            is_collapsed: initial_collapsed,
        })
    })
}

fn push_state(st: &AppState) {
    unsafe {
        trayhide_macos_apply_state(
            if st.is_collapsed { 1 } else { 0 },
            st.config.autohide_seconds,
            if st.config.start_collapsed { 1 } else { 0 },
            if st.config.launch_at_login { 1 } else { 0 },
        );
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn trayhide_rust_on_action(action: i32, value: i32) {
    let mut toggle_login: Option<bool> = None;

    {
        let mut guard = state().lock().unwrap();
        match action {
            1 => {
                // Toggle collapsed / expanded (or explicit value 0/1 if passed >= 0)
                if value == 0 {
                    guard.is_collapsed = false;
                } else if value == 1 {
                    guard.is_collapsed = true;
                } else {
                    guard.is_collapsed = !guard.is_collapsed;
                }
            }
            2 => {
                guard.config.autohide_seconds = match value {
                    0 | 5 | 10 | 30 => value,
                    _ => 10,
                };
                let _ = guard.config.save();
            }
            3 => {
                guard.config.start_collapsed = !guard.config.start_collapsed;
                let _ = guard.config.save();
            }
            4 => {
                toggle_login = Some(!guard.config.launch_at_login);
            }
            _ => {}
        }
        if toggle_login.is_none() {
            push_state(&guard);
        }
    }

    if let Some(next_login) = toggle_login {
        let ok = unsafe { trayhide_macos_set_launch_at_login(if next_login { 1 } else { 0 }) };
        let mut guard = state().lock().unwrap();
        if ok != 0 {
            guard.config.launch_at_login = next_login;
            let _ = guard.config.save();
        }
        push_state(&guard);
    }
}

fn main() {
    for arg in env::args().skip(1) {
        match arg.as_str() {
            "--version" | "-v" => {
                println!(
                    "TrayHide {VERSION} ({}-apple-darwin, Rust + native Cocoa)",
                    std::env::consts::ARCH
                );
                return;
            }
            "--help" | "-h" => {
                println!(
                    "TrayHide v{VERSION} — ultra-lightweight macOS menu bar icon hider

HOW TO USE:
  1. Hold Cmd (⌘) and drag `›` to the right of all icons you want to hide
     (or drag individual icons left/right of `›`).
  2. Left-click `›` to hide everything to its left (click `‹` to reveal).
  3. Right-click `‹` / `›` for auto-hide timer, autostart, and quit.

PERMISSIONS & PRIVACY:
  - 0 permissions required (NO Accessibility, NO Screen Recording)
  - 0 network frameworks, 0 telemetry, 0 third-party crates"
                );
                return;
            }
            _ => {}
        }
    }

    let (initial_collapsed, start_collapsed, autohide, login) = {
        let guard = state().lock().unwrap();
        (
            guard.is_collapsed,
            guard.config.start_collapsed,
            guard.config.autohide_seconds,
            guard.config.launch_at_login,
        )
    };

    unsafe {
        trayhide_macos_init_and_run(
            if initial_collapsed { 1 } else { 0 },
            if start_collapsed { 1 } else { 0 },
            autohide,
            if login { 1 } else { 0 },
        );
    }
}
