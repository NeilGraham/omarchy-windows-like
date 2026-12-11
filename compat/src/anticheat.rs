//! Anti-cheat. Easy Anti-Cheat and BattlEye have parts for Linux that a
//! game's maker can allow; Steam gives them out as two tools, which Proton is
//! pointed at when they are installed. Nothing here gets around an
//! anti-cheat: a game whose maker doesn't allow Linux needs real Windows, and
//! that is said.
use std::collections::BTreeMap;
use std::path::Path;
use std::sync::OnceLock;

use regex::Regex;

use crate::config::Config;
use crate::layers;
use crate::pe::Info;
use crate::util;

/// (what, Steam's folder for it, Proton's variable, Steam's app id).
pub const RUNTIMES: [(&str, &str, &str, &str); 2] = [
    ("Easy Anti-Cheat", "Proton EasyAntiCheat Runtime", "PROTON_EAC_RUNTIME", "1826330"),
    ("BattlEye", "Proton BattlEye Runtime", "PROTON_BATTLEYE_RUNTIME", "1161040"),
];
const SIGNS: [(&str, &str); 4] = [
    ("easyanticheat", "Easy Anti-Cheat"),
    ("easyanticheat_eos", "Easy Anti-Cheat"),
    ("start_protected_game.exe", "Easy Anti-Cheat"),
    ("battleye", "BattlEye"),
];
const LEVELS: usize = 4;

/// Known to refuse Linux, whole or online. Such things change, so it is said
/// and nothing is stopped.
fn refuses() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| {
        Regex::new(
            r"(?i)\b(battlefield ?(6|2042)|call of duty.*(black ops (6|7)|warzone|modern warfare ii)|valorant|riot (client|vanguard)|league of legends|fortnite|destiny 2|rainbow ?six siege|apex legends|ea sports fc|faceit)\b",
        )
        .unwrap()
    })
}

fn runtime(what: &str) -> (&'static str, &'static str, &'static str, &'static str) {
    *RUNTIMES.iter().find(|r| r.0 == what).unwrap_or(&RUNTIMES[0])
}

/// {what: folder} for the parts Steam has installed.
pub fn runtimes(cfg: &Config) -> BTreeMap<String, String> {
    let mut found = BTreeMap::new();
    for library in layers::steam_libraries(cfg) {
        for (what, folder, _, _) in RUNTIMES {
            let path = library.join("steamapps").join("common").join(folder);
            if path.is_dir() {
                found.entry(what.to_string()).or_insert_with(|| util::pstr(&path));
            }
        }
    }
    found
}

pub fn environment(cfg: &Config) -> Vec<(String, String)> {
    let found = runtimes(cfg);
    RUNTIMES
        .iter()
        .filter_map(|(what, _, var, _)| found.get(*what).map(|p| (var.to_string(), p.clone())))
        .collect()
}

/// Which of them a game brings, from what is in its folder and those above
/// it (never as far up as a folder every program is in).
pub fn beside(cfg: &Config, exe: &Path) -> String {
    let shared: Vec<String> = [cfg.folder("programs"), cfg.programs_x86(), cfg.folder("downloads"), cfg.home.clone(), "/".into()]
        .iter()
        .map(util::real)
        .collect();
    let mut here = util::realpath(exe).parent().map(Path::to_path_buf).unwrap_or_else(|| "/".into());
    for _ in 0..LEVELS {
        if shared.contains(&util::pstr(&here)) || here.parent().is_none() {
            break;
        }
        let names: Vec<String> = util::list_dir(&here).unwrap_or_default().iter().map(|n| n.to_lowercase()).collect();
        for (sign, what) in SIGNS {
            if names.iter().any(|n| n == sign) {
                return what.to_string();
            }
        }
        here = here.parent().map(Path::to_path_buf).unwrap_or_else(|| "/".into());
    }
    String::new()
}

/// What to know before running a file, or "".
pub fn warning(cfg: &Config, path: &Path, info: &Info) -> String {
    let named = [util::stem(path).replace('_', " "), info.name.clone(), info.description.clone()].join(" ");
    if refuses().is_match(&named) {
        return "Its anti-cheat is known not to allow Linux, for online play at least. It may install and then refuse to start: that needs real Windows.".into();
    }
    let what = beside(cfg, path);
    if !what.is_empty() && !runtimes(cfg).contains_key(&what) {
        let (_, folder, _, id) = runtime(&what);
        return format!("It uses {what}. If its maker allows Linux, Steam's \"{folder}\" is needed: install it with steam://install/{id}");
    }
    String::new()
}
