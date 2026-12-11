//! GOG games (and Epic's, for their fixes): what their installers leave beside
//! them (goggame-<id>.info: the game's id and how GOG Galaxy starts it), used
//! for two things.
//!
//! Per-game fixes, as Steam gets them. umu-launcher applies the fixes known for
//! a game (protonfixes) when it is told the game's umu id, which Steam games
//! have by their app id. A GOG game's id is looked up in umu's database, as
//! Heroic and Lutris do: the copy a Proton here carries, else
//! umu.openwinecomponents.org by the game's GOG id (the answers are kept). The
//! program is run with GAMEID=<umu id> and STORE=gog, which brings umu's fixes
//! for the GOG release (protonfixes/gamefixes-gog). Proton runs them only when
//! it is started to wait for the prefix (waitforexitandrun), which the shared
//! Windows can't do while another program is open: the runner says so.
//! compatibility.gameFixes turns it off; a program's own gameId in
//! compatibility.programs.<id> wins.
//!
//! Shortcuts through Galaxy. With GOG Galaxy installed, GOG's installers make
//! the game's Start Menu shortcut start GalaxyClient.exe /command=runGame, so
//! the game would run inside Galaxy's process: with Galaxy's settings, under
//! Galaxy's taskbar button, and without its own fixes. Such a shortcut is
//! followed to the game's primary play task instead.
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use regex::Regex;

use crate::config::Config;
use crate::layers::Resolved;
use crate::lnk::{self, Link};
use crate::prefix;
use crate::util::{self, py_str, truthy, Error, Fetcher, Json, Obj, Result};

pub const API: &str = "https://umu.openwinecomponents.org/umu_api.php?codename={id}&store={store}";
/// How far up from a program its game's folder may be (bin\x64\game.exe).
pub const LEVELS: usize = 4;
/// A game umu doesn't know is asked about again after this long; a failed
/// question after an hour.
pub const UNKNOWN_FOR: f64 = 7.0 * 86400.0;
pub const FAILED_FOR: f64 = 3600.0;

/// The game a shortcut through GOG Galaxy starts (Unix paths; arguments as Windows writes them).
#[derive(Debug, Clone, PartialEq)]
pub struct Galaxy {
    pub target: String,
    pub arguments: String,
    pub working_dir: String,
}

fn info_name() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r"(?i)^goggame-(\d+)\.info$").unwrap())
}

pub fn enabled(cfg: &Config) -> bool {
    cfg.flag("gameFixes", true)
}

/// pathlib's parent: "." above a bare name, "/" above itself.
fn parent_of(path: &Path) -> PathBuf {
    match path.parent() {
        Some(p) if !p.as_os_str().is_empty() => p.to_path_buf(),
        Some(_) => PathBuf::from("."),
        None => path.to_path_buf(),
    }
}

/// The goggame-<id>.info nearest above a program (or in a folder), with
/// "root" (its folder) added; None when there is none.
pub fn game_info(path: &Path, game_id: Option<&str>) -> Option<Json> {
    let path = util::norm(path);
    let mut here = if path.is_dir() { path } else { parent_of(&path) };
    for _ in 0..LEVELS {
        for name in util::list_dir(&here).unwrap_or_default() {
            let Some(m) = info_name().captures(&name) else { continue };
            if game_id.is_some_and(|id| &m[1] != id) {
                continue;
            }
            if let Some(Json::Object(mut info)) = util::read_json(here.join(&name)) {
                if info.get("gameId").is_some_and(truthy) {
                    info.insert("root".into(), Json::String(util::pstr(&here)));
                    return Some(Json::Object(info));
                }
            }
        }
        let up = parent_of(&here);
        if up == here {
            break;
        }
        here = up;
    }
    None
}

// ---------- Shortcuts through Galaxy ----------

/// The play tasks of a game's info, as a list of objects.
fn play_tasks(info: &Json) -> Vec<&Json> {
    match info.get("playTasks") {
        Some(Json::Array(tasks)) => tasks.iter().filter(|t| t.is_object()).collect(),
        _ => Vec::new(),
    }
}

/// For a shortcut that starts a game through GOG Galaxy: {target, arguments,
/// working_dir} of the game's primary play task (Unix paths; arguments as
/// Windows writes them); None for any other shortcut.
pub fn through_galaxy(cfg: &Config, link: &Link) -> Option<Galaxy> {
    static OPTION: OnceLock<Regex> = OnceLock::new();
    let option = OPTION.get_or_init(|| Regex::new(r"(?i)^/(\w+)=(.*)$").unwrap());
    let target = link.target.replace('/', "\\");
    if target.rsplit('\\').next().unwrap_or("").to_lowercase() != "galaxyclient.exe" {
        return None;
    }
    let mut options: HashMap<String, String> = HashMap::new();
    for arg in lnk::split_arguments(&link.arguments) {
        if let Some(m) = option.captures(&arg) {
            options.insert(m[1].to_lowercase(), m[2].trim_matches('"').to_string());
        }
    }
    let command = options.get("command").map(|c| c.to_lowercase()).unwrap_or_default();
    let path = options.get("path").filter(|p| !p.is_empty())?;
    if command != "rungame" {
        return None;
    }
    let folder = prefix::to_unix(cfg, path)?;
    let info = game_info(&folder, options.get("gameid").map(String::as_str))?;
    let tasks: Vec<&Json> = play_tasks(&info)
        .into_iter()
        .filter(|t| t.get("type") == Some(&Json::String("FileTask".into())) && t.get("path").is_some_and(truthy))
        .collect();
    let task = tasks.iter().find(|t| t.get("isPrimary").is_some_and(truthy)).or(tasks.first())?;
    let root = PathBuf::from(util::s(&info, "root"));
    let task_path = py_str(&task["path"]).replace('/', "\\");
    let exe = prefix::descend(&root, &task_path.split('\\').collect::<Vec<_>>());
    if !util::is_file(&exe) {
        return None;
    }
    let workdir = util::s(task, "workingDir");
    let workdir = if workdir.is_empty() {
        parent_of(&exe)
    } else {
        prefix::descend(&root, &workdir.replace('/', "\\").split('\\').collect::<Vec<_>>())
    };
    Some(Galaxy { target: util::pstr(&exe), arguments: util::s(task, "arguments"), working_dir: util::pstr(&workdir) })
}

// ---------- "Run as administrator" ----------

fn as_admin() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r#"("runAsAdmin"\s*:\s*)true\b"#).unwrap())
}

/// Turns runAsAdmin off in what GOG leaves beside its games. Galaxy starts
/// such a game through its Windows service, and under Wine and Proton a game
/// started there was seen to find no display and leave at once. There is no
/// administrator to become here, so nothing is lost. Galaxy reads the file
/// anew when it starts; a repair can put the flag back, and the next run takes
/// it off again. Returns the files changed.
pub fn without_admin(cfg: &Config) -> Vec<String> {
    let mut changed = Vec::new();
    if !enabled(cfg) {
        return changed;
    }
    let mut roots: Vec<PathBuf> = Vec::new();
    for p in [cfg.folder("programs"), cfg.programs_x86(), cfg.drive_c().join("GOG Games")] {
        let real = util::realpath(p);
        if !roots.contains(&real) {
            roots.push(real);
        }
    }
    for root in &roots {
        for pattern in ["*/goggame-*.info", "GOG Galaxy/Games/*/goggame-*.info"] {
            for path in util::glob(root, pattern) {
                if let Ok(true) = turn_off_admin(&path) {
                    changed.push(util::pstr(&path));
                }
            }
        }
    }
    changed
}

/// One file's runAsAdmin turned off: whether it changed.
fn turn_off_admin(path: &Path) -> std::io::Result<bool> {
    let bytes = fs::read(path)?;
    let Ok(text) = String::from_utf8(bytes) else { return Ok(false) };
    let new = as_admin().replace_all(&text, "${1}false").into_owned();
    if new == text {
        return Ok(false);
    }
    // Not while it is being written.
    if serde_json::from_str::<Json>(new.trim_start_matches('\u{feff}')).is_err() {
        return Ok(false);
    }
    let fresh = util::with_suffix_name(path, ".windows-like");
    fs::write(&fresh, new.as_bytes())?;
    fs::set_permissions(&fresh, fs::metadata(path)?.permissions())?;
    fs::rename(&fresh, path)?;
    Ok(true)
}

// ---------- Per-game fixes ----------

/// Whether GOG lists the program as one of the game's tools (an editor, a
/// configurator), which is no game and gets no game's fixes.
pub fn is_tool(info: &Json, exe: &Path) -> bool {
    let name = util::file_name(exe).to_lowercase();
    for task in play_tasks(info) {
        let path = task.get("path").map(py_str).unwrap_or_default().replace('\\', "/");
        if path.rsplit('/').next().unwrap_or("").to_lowercase() == name {
            return task.get("category") == Some(&Json::String("tool".into()));
        }
    }
    false
}

fn cache_file(cfg: &Config) -> PathBuf {
    cfg.shared_state.join("umu-ids.json")
}

/// The umu-database.csv files the Protons here carry (protonfixes ships one):
/// umu's ids for every store's games, without asking anyone.
pub fn databases(cfg: &Config) -> Vec<PathBuf> {
    let mut found = Vec::new();
    for folder in [cfg.tools.clone(), cfg.steam.join("steamapps").join("common")] {
        let mut these = util::glob(&folder, "*/protonfixes/umu-database.csv");
        these.reverse();
        found.extend(these);
    }
    found
}

/// The Epic game a program belongs to, from what the Epic Games Launcher
/// notes of each one it installed: (code, title), or None.
pub fn epic_game(cfg: &Config, exe: &Path) -> Option<(String, String)> {
    let real = util::real(exe);
    let notes = util::glob_names(cfg.programdata().join("Epic/EpicGamesLauncher/Data/Manifests"), "*.item");
    for note in notes {
        let Some(item @ Json::Object(_)) = util::read_json(&note) else { continue };
        let (Some(location), Some(app)) = (item.get("InstallLocation"), item.get("AppName")) else { continue };
        if !truthy(location) || !truthy(app) {
            continue;
        }
        let Some(home) = prefix::to_unix(cfg, &py_str(location)) else { continue };
        if real.starts_with(&format!("{}/", util::real(&home))) {
            return Some((py_str(app), util::s(&item, "DisplayName")));
        }
    }
    None
}

/// (store, the store's id, title) of the game a program is, or None.
pub fn store_game(cfg: &Config, exe: &Path) -> Option<(String, String, String)> {
    if let Some(info) = game_info(exe, None) {
        if is_tool(&info, exe) {
            return None;
        }
        let code = match info.get("rootGameId") {
            Some(v) if truthy(v) => py_str(v),
            _ => py_str(&info["gameId"]),
        };
        let title = info.get("name").map(py_str).unwrap_or_default();
        return Some(("gog".into(), code, title));
    }
    epic_game(cfg, exe).map(|(code, title)| ("egs".into(), code, title))
}

/// CSV rows as Python's csv.reader reads them (the excel dialect): commas
/// part fields, double quotes group them (with "" for a quote inside), and a
/// quoted field can hold commas and line breaks.
pub fn csv_rows(text: &str) -> Vec<Vec<String>> {
    #[derive(PartialEq)]
    enum State {
        StartRecord,
        StartField,
        InField,
        InQuoted,
        QuoteInQuoted,
    }
    let mut rows = Vec::new();
    let mut row: Vec<String> = Vec::new();
    let mut field = String::new();
    let mut state = State::StartRecord;
    let mut chars = text.chars().peekable();
    while let Some(ch) = chars.next() {
        let newline = ch == '\n' || ch == '\r';
        if newline && ch == '\r' && chars.peek() == Some(&'\n') && state != State::InQuoted {
            chars.next();
        }
        match state {
            State::StartRecord | State::StartField if newline => {
                if state == State::StartField {
                    row.push(std::mem::take(&mut field));
                }
                rows.push(std::mem::take(&mut row));
                state = State::StartRecord;
            }
            State::StartRecord | State::StartField => match ch {
                '"' => state = State::InQuoted,
                ',' => {
                    row.push(std::mem::take(&mut field));
                    state = State::StartField;
                }
                _ => {
                    field.push(ch);
                    state = State::InField;
                }
            },
            State::InField => {
                if newline {
                    row.push(std::mem::take(&mut field));
                    rows.push(std::mem::take(&mut row));
                    state = State::StartRecord;
                } else if ch == ',' {
                    row.push(std::mem::take(&mut field));
                    state = State::StartField;
                } else {
                    field.push(ch);
                }
            }
            State::InQuoted => {
                if ch == '"' {
                    state = State::QuoteInQuoted;
                } else {
                    field.push(ch);
                }
            }
            State::QuoteInQuoted => {
                if ch == '"' {
                    field.push('"');
                    state = State::InQuoted;
                } else if ch == ',' {
                    row.push(std::mem::take(&mut field));
                    state = State::StartField;
                } else if newline {
                    row.push(std::mem::take(&mut field));
                    rows.push(std::mem::take(&mut row));
                    state = State::StartRecord;
                } else {
                    field.push(ch);
                    state = State::InField;
                }
            }
        }
    }
    if state != State::StartRecord {
        row.push(field);
        rows.push(row);
    }
    rows
}

/// umu's id for a store's game from the database a Proton here carries.
pub fn local_umu(cfg: &Config, code: &str, store: &str) -> Option<String> {
    for path in databases(cfg) {
        let Ok(bytes) = fs::read(&path) else { continue };
        for row in csv_rows(&util::lossy(&bytes)) {
            if row.len() > 3 && row[1] == store && row[2] == code && row[3].starts_with("umu-") {
                return Some(row[3].clone());
            }
        }
    }
    None
}

/// Whether the layer's Proton has a fix of its own for this store's game
/// (protonfixes/gamefixes-gog/<umu id>.py).
pub fn fixes_for(resolved: &Resolved, umu: &str, store: &str) -> bool {
    !resolved.path.is_empty()
        && !umu.is_empty()
        && util::is_file(Path::new(&resolved.path).join("protonfixes").join(format!("gamefixes-{store}")).join(format!("{umu}.py")))
}

/// umu's id for a store's game: "umu-<n>", or "" when umu doesn't know it.
/// An error when it can't be asked.
pub fn ask_umu(code: &str, fetcher: Fetcher, store: &str) -> Result<String> {
    static UMU: OnceLock<Regex> = OnceLock::new();
    let umu_re = UMU.get_or_init(|| Regex::new(r"^umu-[\w.-]+$").unwrap());
    let url = API.replace("{id}", &util::quote(code)).replace("{store}", store);
    let (_, body) = fetcher(&url, 5.0)?;
    let body: &[u8] = if body.is_empty() { b"[]" } else { &body };
    let answer: Json = serde_json::from_slice(body).map_err(|e| Error::Os(e.to_string()))?;
    if let Json::Array(items) = answer {
        for item in items.iter().filter(|i| i.is_object()) {
            let umu = util::s(item, "umu_id");
            if umu_re.is_match(&umu) {
                return Ok(umu);
            }
        }
    }
    Ok(String::new())
}

/// The umu id of the GOG or Epic game a program belongs to, from the answers
/// kept or (ask) from umu's database; None when it has none or is neither.
pub fn umu_id(cfg: &Config, exe: &Path, fetcher: Fetcher, ask: bool) -> Option<String> {
    if !enabled(cfg) || exe.as_os_str().is_empty() {
        return None;
    }
    let (store, code, title) = store_game(cfg, exe)?;
    let key = format!("{store}:{code}");
    if let Some(local) = local_umu(cfg, &code, &store) {
        return Some(local);
    }
    let mut cache = util::read_obj(cache_file(cfg));
    let now = util::now();
    if let Some(known @ Json::Object(_)) = cache.get(&key) {
        if !known.as_object().unwrap().is_empty() {
            if let Some(id) = known.get("id").filter(|v| truthy(v)) {
                return Some(py_str(id));
            }
            let wait = if known.get("error").is_some_and(truthy) { FAILED_FOR } else { UNKNOWN_FOR };
            if now - util::num(known, "time") < wait {
                return None;
            }
        }
    }
    if !ask {
        return None;
    }
    let (found, entry) = match ask_umu(&code, fetcher, &store) {
        Ok(found) => {
            let entry = serde_json::json!({"id": found, "title": title, "time": now as i64});
            (found, entry)
        }
        Err(error) => {
            let why: String = error.to_string().chars().take(200).collect();
            (String::new(), serde_json::json!({"id": "", "error": why, "time": now as i64}))
        }
    };
    cache.as_object_mut().unwrap().insert(key, entry);
    let _ = util::write_json(cache_file(cfg), &cache);
    (!found.is_empty()).then_some(found)
}

/// A program's extras with its game's umu id (and STORE=gog or egs) added, when
/// its own settings name none.
pub fn extras(cfg: &Config, extras: &Json, exe: &Path, fetcher: Fetcher) -> Json {
    let mut extras = match extras {
        Json::Object(o) => o.clone(),
        _ => Obj::new(),
    };
    if extras.get("gameId").is_some_and(truthy) {
        return Json::Object(extras);
    }
    let Some(found) = umu_id(cfg, exe, fetcher, true) else { return Json::Object(extras) };
    let store = store_game(cfg, exe).map(|g| g.0).unwrap_or_default();
    extras.insert("gameId".into(), Json::String(found));
    let mut env = Obj::new();
    env.insert("STORE".into(), Json::String(store));
    if let Some(Json::Object(own)) = extras.get("env") {
        for (k, v) in own {
            env.insert(k.clone(), v.clone());
        }
    }
    extras.insert("env".into(), Json::Object(env));
    Json::Object(extras)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Sandbox;
    use serde_json::json;
    use std::cell::RefCell;

    /// What a layer leaves behind: real folders where the links will be.
    fn fake_prefix(cfg: &Config) {
        let c = cfg.drive_c();
        for folder in ["Program Files/Common Files", "Program Files (x86)", "ProgramData/Microsoft/Windows/Start Menu/Programs",
                       "windows/system32", "users/Public/Desktop"] {
            fs::create_dir_all(c.join(folder)).unwrap();
        }
        let user = c.join("users").join(&cfg.login);
        for folder in ["Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos", "Saved Games",
                       "AppData/Roaming/Microsoft", "AppData/Local/Temp", "AppData/LocalLow"] {
            fs::create_dir_all(user.join(folder)).unwrap();
        }
        fs::write(user.join("AppData/Local/Temp/junk.tmp"), "t").unwrap();
        fs::write(user.join("AppData/Roaming/Microsoft/keep.ini"), "k").unwrap();
        fs::write(user.join("Documents/letter.txt"), "from windows").unwrap();
        fs::write(cfg.prefix.join("system.reg"), "WINE REGISTRY Version 2\n").unwrap();
        fs::write(cfg.prefix.join("user.reg"), "WINE REGISTRY Version 2\n").unwrap();
        fs::create_dir_all(cfg.prefix.join("dosdevices")).unwrap();
        std::os::unix::fs::symlink("../drive_c", cfg.prefix.join("dosdevices/c:")).unwrap();
        std::os::unix::fs::symlink("/", cfg.prefix.join("dosdevices/z:")).unwrap();
    }

    fn settings(cfg: &mut Config, compat: Json) {
        fs::write(&cfg.settings_file, json!({"compatibility": compat}).to_string()).unwrap();
        cfg.reload();
    }

    fn gog_info() -> Json {
        json!({"gameId": "1454315831", "rootGameId": "1454315831", "name": "Fallout 3", "playTasks": [
            {"category": "launcher", "isPrimary": true, "name": "Fallout 3", "path": "FalloutLauncher.exe", "type": "FileTask"},
            {"category": "game", "isHidden": true, "name": "Fallout 3", "path": "Fallout3.exe", "type": "FileTask"},
            {"category": "tool", "name": "G.E.C.K.", "path": "Geck.exe", "type": "FileTask"},
            {"category": "document", "link": "http://www.gog.com/support", "name": "Support", "type": "URLTask"}]})
    }

    struct Gog {
        sb: Sandbox,
        cfg: Config,
        game: PathBuf,
    }

    fn set_up() -> Gog {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        fake_prefix(&cfg);
        prefix::ensure_links(&cfg).unwrap();
        let game = cfg.programs_x86().join("Fallout 3");
        fs::create_dir_all(&game).unwrap();
        for exe in ["FalloutLauncher.exe", "Fallout3.exe", "Geck.exe"] {
            fs::write(game.join(exe), b"MZ").unwrap();
        }
        fs::write(game.join("goggame-1454315831.info"), gog_info().to_string()).unwrap();
        Gog { sb, cfg, game }
    }

    fn galaxy_link(path: &str) -> Link {
        Link {
            target: "C:\\Program Files\\GOG Galaxy\\GalaxyClient.exe".into(),
            arguments: format!("/command=runGame /gameId=1454315831 /path=\"{path}\""),
            ..Default::default()
        }
    }

    const FALLOUT: &str = "C:\\Program Files (x86)\\Fallout 3";

    fn offline(_url: &str, _timeout: f64) -> Result<(String, Vec<u8>)> {
        Err(Error::Os("offline".into()))
    }

    #[test]
    fn a_shortcut_through_galaxy_is_the_games() {
        let t = set_up();
        let game = through_galaxy(&t.cfg, &galaxy_link(FALLOUT)).unwrap();
        assert_eq!(util::realpath(&game.target), util::realpath(t.game.join("FalloutLauncher.exe")));
        assert_eq!(util::realpath(&game.working_dir), util::realpath(&t.game));
        let other = Link { target: "C:\\x\\Game.exe".into(), ..Default::default() };
        assert_eq!(through_galaxy(&t.cfg, &other), None);
        assert_eq!(through_galaxy(&t.cfg, &galaxy_link("C:\\Nowhere")), None);
        // runner.plan and shortcuts.find_shortcuts of such a shortcut: in their own modules' tests.
    }

    #[test]
    fn games_galaxy_would_start_as_administrator() {
        let mut t = set_up();
        let game = t.cfg.programs_x86().join("Game");
        fs::create_dir_all(&game).unwrap();
        let info = game.join("goggame-1.info");
        let text = "{\n \"gameId\": \"1\",\n \"playTasks\": [{\"path\": \"a.exe\", \"runAsAdmin\": true}, {\"path\": \"b.exe\"}]\n}\n";
        fs::write(&info, &text[..40]).unwrap();
        assert!(without_admin(&t.cfg).is_empty()); // still being written
        fs::write(&info, text).unwrap();
        settings(&mut t.cfg, json!({"gameFixes": false}));
        assert!(without_admin(&t.cfg).is_empty());
        settings(&mut t.cfg, json!({}));
        assert_eq!(without_admin(&t.cfg), vec![util::pstr(&info)]);
        assert_eq!(fs::read_to_string(&info).unwrap(), text.replace("true", "false"));
        assert!(without_admin(&t.cfg).is_empty());
        assert_eq!(util::list_dir(&game).unwrap(), vec!["goggame-1.info"]);
    }

    #[test]
    fn epics_games() {
        let t = set_up();
        let notes = t.cfg.programdata().join("Epic/EpicGamesLauncher/Data/Manifests");
        fs::create_dir_all(&notes).unwrap();
        let b3 = t.sb.home.join("B3");
        let location = format!("Z:{}", util::pstr(&b3).replace('/', "\\"));
        fs::write(notes.join("a.item"), json!({"AppName": "Catnip", "DisplayName": "B3", "InstallLocation": location}).to_string()).unwrap();
        fs::create_dir_all(&b3).unwrap();
        let tools = t.cfg.tools.join("GE/protonfixes");
        fs::create_dir_all(&tools).unwrap();
        fs::write(tools.join("umu-database.csv"), "T,STORE,CODENAME,UMU_ID\nB3,egs,Catnip,umu-397540,,\n").unwrap();
        let found = extras(&t.cfg, &json!({}), &b3.join("b3.exe"), &util::fetch);
        assert_eq!((found["gameId"].as_str().unwrap(), found["env"]["STORE"].as_str().unwrap()), ("umu-397540", "egs"));
        assert_eq!(umu_id(&t.cfg, &t.sb.home.join("other.exe"), &util::fetch, true), None);
    }

    #[test]
    fn umu_id_from_protons_database_then_umus_server() {
        let mut t = set_up();
        let database = t.cfg.tools.join("GE-Proton11-16").join("protonfixes").join("umu-database.csv");
        fs::create_dir_all(database.parent().unwrap()).unwrap();
        fs::write(&database, "TITLE,STORE,CODENAME,UMU_ID\nFallout 3: Game of the Year Edition,gog,1454315831,umu-22370,,,\n").unwrap();
        assert_eq!(umu_id(&t.cfg, &t.game.join("Fallout3.exe"), &offline, true).as_deref(), Some("umu-22370"));
        // A tool of the game's is no game.
        assert_eq!(umu_id(&t.cfg, &t.game.join("Geck.exe"), &offline, true), None);
        let found = extras(&t.cfg, &json!({}), &t.game.join("FalloutLauncher.exe"), &offline);
        assert_eq!(found, json!({"gameId": "umu-22370", "env": {"STORE": "gog"}}));
        assert_eq!(extras(&t.cfg, &json!({"gameId": "umu-1"}), &t.game.join("Fallout3.exe"), &offline), json!({"gameId": "umu-1"}));
        // shortcuts.program_number of it: in shortcuts' own tests.
        // Not in the database: umu's server is asked, and the answer kept.
        fs::remove_file(&database).unwrap();
        let asked = RefCell::new(Vec::<String>::new());
        let umu = |url: &str, _timeout: f64| -> Result<(String, Vec<u8>)> {
            asked.borrow_mut().push(url.to_string());
            Ok((url.to_string(), br#"[{"title":"Fallout 3","umu_id":"umu-22370"}]"#.to_vec()))
        };
        assert_eq!(umu_id(&t.cfg, &t.game.join("Fallout3.exe"), &umu, true).as_deref(), Some("umu-22370"));
        assert_eq!(umu_id(&t.cfg, &t.game.join("Fallout3.exe"), &umu, true).as_deref(), Some("umu-22370"));
        assert_eq!(asked.borrow().len(), 1);
        assert!(asked.borrow()[0].contains("codename=1454315831&store=gog"));
        settings(&mut t.cfg, json!({"gameFixes": false}));
        assert_eq!(umu_id(&t.cfg, &t.game.join("Fallout3.exe"), &umu, true), None);
    }

    #[test]
    fn csv_as_python_reads_it() {
        assert_eq!(csv_rows("a,\"b,c\",\"d\"\"e\"\r\n\nf,,\n\"g\nh\",i"), vec![
            vec!["a", "b,c", "d\"e"], vec![], vec!["f", "", ""], vec!["g\nh", "i"],
        ]);
    }
}
