//! Steam's games. One started by its .exe from here would be without
//! Steam's DRM, fixes, controllers and the Windows Steam keeps for it, so it
//! is handed to Steam. Not everything in a game's folder is the game: mod
//! tools, a decomp or a recomp unpacked there are to run where they are. So
//! the first time a file is opened it is asked, and the answer kept
//! (steam.json).
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::OnceLock;

use regex::Regex;

use crate::config::Config;
use crate::layers;
use crate::util::{self, Json};

#[derive(Debug, Clone, PartialEq)]
pub struct Game {
    pub id: String,
    pub name: String,
}

/// The Steam game whose folder a file is in, or None.
pub fn game_of(cfg: &Config, path: &Path) -> Option<Game> {
    static R: OnceLock<Regex> = OnceLock::new();
    let re = R.get_or_init(|| Regex::new(r#"(?m)^\t"(\w+)"\s+"([^"]*)""#).unwrap());
    let real = util::real(path);
    for library in layers::steam_libraries(cfg) {
        let common = format!("{}/", util::real(library.join("steamapps").join("common")));
        let Some(rest) = real.strip_prefix(&common) else { continue };
        let folder = rest.split('/').next().unwrap_or("").to_string();
        for manifest in util::glob_names(library.join("steamapps"), "appmanifest_*.acf") {
            let Some(text) = util::read_text(&manifest) else { continue };
            let mut values = std::collections::HashMap::new();
            for m in re.captures_iter(&text) {
                values.insert(m[1].to_string(), m[2].to_string());
            }
            let installdir = values.get("installdir").cloned().unwrap_or_default();
            let appid = values.get("appid").cloned().unwrap_or_default();
            if installdir.to_lowercase() == folder.to_lowercase() && !appid.is_empty() && appid.chars().all(|c| c.is_ascii_digit()) {
                let name = values.get("name").filter(|n| !n.is_empty()).cloned().unwrap_or(folder.clone());
                return Some(Game { id: appid, name });
            }
        }
    }
    None
}

fn file(cfg: &Config) -> PathBuf {
    cfg.shared_state.join("steam.json")
}

/// "steam" or "here", as answered before; "" when not.
pub fn chosen(cfg: &Config, path: &Path) -> String {
    let answer = util::s(&util::read_obj(file(cfg)), &util::real(path));
    if answer == "steam" || answer == "here" { answer } else { String::new() }
}

pub fn remember(cfg: &Config, path: &Path, answer: &str) -> std::io::Result<()> {
    let mut known = util::read_obj(file(cfg));
    known.as_object_mut().unwrap().insert(util::real(path), Json::String(answer.into()));
    util::write_json(file(cfg), &known)
}

pub fn installed(cfg: &Config) -> Option<PathBuf> {
    util::which("steam", cfg.env.get("PATH").map(String::as_str))
}

pub fn start(cfg: &Config, game: &Game) {
    let Some(steam) = installed(cfg) else { return };
    let mut cmd = Command::new(steam);
    cmd.arg(format!("steam://rungameid/{}", game.id)).env_clear().envs(&cfg.env);
    let _ = util::detach(cmd);
}
