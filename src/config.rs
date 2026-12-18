use std::env;
use std::fs;
use std::path::PathBuf;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Config {
    pub start_collapsed: bool,
    pub autohide_seconds: i32, // 0 = manual, 5, 10, 30
    pub launch_at_login: bool,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            start_collapsed: true,
            autohide_seconds: 10,
            launch_at_login: true,
        }
    }
}

impl Config {
    pub fn config_path() -> Option<PathBuf> {
        let home = env::var_os("HOME")?;
        Some(
            PathBuf::from(home)
                .join("Library")
                .join("Application Support")
                .join("TrayHide")
                .join("config.json"),
        )
    }

    /// Returns `(config, is_first_run)`.
    pub fn load() -> (Self, bool) {
        let Some(path) = Self::config_path() else {
            return (Self::default(), true);
        };
        match fs::read_to_string(&path) {
            Ok(text) => (Self::from_json(&text), false),
            Err(_) => {
                let cfg = Self::default();
                let _ = cfg.save();
                (cfg, true)
            }
        }
    }

    pub fn save(&self) -> Result<(), String> {
        let Some(path) = Self::config_path() else {
            return Err("HOME not set".to_string());
        };
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let tmp = path.with_extension("json.tmp");
        fs::write(&tmp, self.to_json()).map_err(|e| e.to_string())?;
        fs::rename(&tmp, &path).map_err(|e| e.to_string())?;
        Ok(())
    }

    pub fn to_json(&self) -> String {
        format!(
            "{{\n  \"start_collapsed\": {},\n  \"autohide_seconds\": {},\n  \"launch_at_login\": {}\n}}\n",
            self.start_collapsed, self.autohide_seconds, self.launch_at_login
        )
    }

    pub fn from_json(text: &str) -> Self {
        let mut cfg = Self::default();
        for raw_line in text.lines() {
            let line = raw_line.trim().trim_end_matches(',');
            let Some((k_raw, v_raw)) = line.split_once(':') else {
                continue;
            };
            let key = k_raw.trim().trim_matches('"');
            let val = v_raw.trim().trim_matches('"');
            match key {
                "start_collapsed" => cfg.start_collapsed = val == "true",
                "autohide_seconds" => {
                    if let Ok(sec) = val.parse::<i32>() {
                        cfg.autohide_seconds = match sec {
                            0 | 5 | 10 | 30 => sec,
                            _ => 10,
                        };
                    }
                }
                "launch_at_login" => cfg.launch_at_login = val == "true",
                _ => {}
            }
        }
        cfg
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn config_roundtrip() {
        let cfg = Config {
            start_collapsed: false,
            autohide_seconds: 30,
            launch_at_login: false,
        };
        assert_eq!(Config::from_json(&cfg.to_json()), cfg);
    }

    #[test]
    fn config_sanitizes_invalid_autohide() {
        let cfg = Config::from_json("{\n  \"autohide_seconds\": 999\n}");
        assert_eq!(cfg.autohide_seconds, 10);
        assert!(cfg.start_collapsed);
    }
}
