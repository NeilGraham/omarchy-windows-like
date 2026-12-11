//! Where everything is: the settings laid over the defaults, and every path
//! the runner uses, each one overridable (see the crate's documentation).
use std::path::{Path, PathBuf};

use indexmap::IndexMap;
use regex::Regex;

use crate::util::{self, join, norm, read_obj, truthy, Env, Json, Obj};

pub const USER_DIRS: [&str; 6] = ["desktop", "documents", "downloads", "music", "pictures", "videos"];

/// What xdg-user-dirs calls them, and the folder used when it names none.
pub fn xdg_names(key: &str) -> (&'static str, &'static str) {
    match key {
        "desktop" => ("DESKTOP", "Desktop"),
        "documents" => ("DOCUMENTS", "Documents"),
        "downloads" => ("DOWNLOAD", "Downloads"),
        "music" => ("MUSIC", "Music"),
        "pictures" => ("PICTURES", "Pictures"),
        _ => ("VIDEOS", "Videos"),
    }
}

/// Proton's Windows user. Wine's is the login name, linked to the same folder.
pub const PROFILE: &str = "steamuser";

/// The checkout this runner belongs to: the folder above the one with
/// bin/omarchy-windows-like and config/defaults.json in it, found from the
/// program's own place (OWL_REPO wins).
pub fn repo() -> PathBuf {
    if let Ok(r) = std::env::var("OWL_REPO") {
        if !r.is_empty() {
            return PathBuf::from(r);
        }
    }
    if let Ok(exe) = std::env::current_exe() {
        let exe = util::realpath(exe);
        for dir in exe.ancestors().skip(1) {
            if dir.join("bin/omarchy-windows-like").is_file() && dir.join("config/defaults.json").is_file() {
                return dir.to_path_buf();
            }
        }
    }
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).parent().map(Path::to_path_buf).unwrap_or_default()
}

/// omarchy-windows-like, spelled out: desktop entries name it so.
pub fn cli() -> PathBuf {
    repo().join("bin").join("omarchy-windows-like")
}

/// Lays one settings object over another, as jq's * does.
pub fn merge(base: &Json, over: &Json) -> Json {
    match (base, over) {
        (Json::Object(b), Json::Object(o)) => {
            let mut out = b.clone();
            for (k, v) in o {
                let merged = match out.get(k) {
                    Some(existing) => merge(existing, v),
                    None => v.clone(),
                };
                out.insert(k.clone(), merged);
            }
            Json::Object(out)
        }
        _ => over.clone(),
    }
}

/// The folders ~/.config/user-dirs.dirs names, by our keys.
pub fn xdg_user_dirs(home: &Path, env: &Env) -> IndexMap<String, PathBuf> {
    let mut found = IndexMap::new();
    let config = env
        .get("XDG_CONFIG_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".config"))
        .join("user-dirs.dirs");
    let text = util::read_text(&config).unwrap_or_default();
    for line in text.lines() {
        let line = line.trim();
        if !line.starts_with("XDG_") || !line.contains('=') {
            continue;
        }
        let (name, value) = line.split_once('=').unwrap();
        let value = util::strip_chars(value.trim(), "\"").replace("$HOME", &util::pstr(home));
        for key in USER_DIRS {
            let (xdg, _) = xdg_names(key);
            // A folder set to the home itself means "none"; not one to link.
            if name == format!("XDG_{xdg}_DIR") && value.starts_with('/') && norm(&value) != norm(home) {
                found.insert(key.to_string(), norm(&value));
            }
        }
    }
    found
}

/// Whether a separate environment may be called this: a folder's name,
/// and part of desktop entries' and programs' ids.
pub fn valid_name(name: &str) -> bool {
    Regex::new(r"^[a-z0-9][a-z0-9-]{0,40}$").unwrap().is_match(name)
}

/// environment names a separate Windows (a prefix of its own, with its own
/// Program Files and AppData inside it); empty is the shared one.
#[derive(Debug, Clone)]
pub struct Config {
    pub env: Env,
    pub environment: String,
    /// One game's own copy of the shared Windows: the program it is for.
    pub of: String,
    pub home: PathBuf,
    pub settings_file: PathBuf,
    pub defaults_file: PathBuf,
    pub settings: Json,
    /// The compatibility settings (with a separate environment's own laid over).
    pub c: Obj,
    pub shared_state: PathBuf,
    pub state: PathBuf,
    pub data: PathBuf,
    pub environments: PathBuf,
    pub prefix: PathBuf,
    pub snapshots: PathBuf,
    pub applications: PathBuf,
    pub icons: PathBuf,
    pub mimeapps: PathBuf,
    pub steam: PathBuf,
    pub tools: PathBuf,
    pub login: String,
    /// programs, data, saves, temp, then the user's folders, in that order.
    pub folders: IndexMap<String, PathBuf>,
}

fn env_path(env: &Env, key: &str) -> Option<PathBuf> {
    env.get(key).filter(|v| !v.is_empty()).map(norm)
}

impl Config {
    /// The process's own environment, and the shared Windows.
    pub fn new() -> Config {
        Config::with_env(util::os_env(), "")
    }

    pub fn with_env(env: Env, environment: &str) -> Config {
        let home = env_path(&env, "HOME").unwrap_or_else(|| PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/".into())));
        let settings_file =
            env_path(&env, "OWL_SETTINGS").unwrap_or_else(|| home.join(".config/omarchy-windows-like/settings.json"));
        let defaults_file = env_path(&env, "OWL_DEFAULTS").unwrap_or_else(|| repo().join("config/defaults.json"));
        let mut cfg = Config {
            env,
            environment: environment.to_string(),
            of: String::new(),
            home,
            settings_file,
            defaults_file,
            settings: Json::Null,
            c: Obj::new(),
            shared_state: PathBuf::new(),
            state: PathBuf::new(),
            data: PathBuf::new(),
            environments: PathBuf::new(),
            prefix: PathBuf::new(),
            snapshots: PathBuf::new(),
            applications: PathBuf::new(),
            icons: PathBuf::new(),
            mimeapps: PathBuf::new(),
            steam: PathBuf::new(),
            tools: PathBuf::new(),
            login: String::new(),
            folders: IndexMap::new(),
        };
        cfg.reload();
        cfg
    }

    pub fn reload(&mut self) {
        let e = &self.env;
        let defaults = read_obj(&self.defaults_file);
        self.settings = merge(&defaults, &read_obj(&self.settings_file));
        self.c = match self.settings.get("compatibility") {
            Some(Json::Object(o)) => o.clone(),
            _ => Obj::new(),
        };
        let share = env_path(e, "XDG_DATA_HOME").unwrap_or_else(|| self.home.join(".local/share"));
        // What every environment shares (logs, trusted files, the versions
        // list), and this one's own (records, journals, runs under way, lock).
        self.shared_state = env_path(e, "OWL_STATE_DIR")
            .unwrap_or_else(|| {
                env_path(e, "XDG_STATE_HOME").unwrap_or_else(|| self.home.join(".local/state")).join("omarchy-windows-like")
            })
            .join("compat");
        self.state = if self.environment.is_empty() {
            self.shared_state.clone()
        } else {
            self.shared_state.join("environments").join(&self.environment)
        };
        self.data = env_path(e, "OWL_DATA_DIR").unwrap_or_else(|| share.join("omarchy-windows-like"));
        self.environments = self.data.join("environments");
        self.prefix = self.path_setting("prefix").unwrap_or_else(|| self.data.join("windows"));
        self.snapshots = self.data.join("snapshots");
        self.applications = env_path(e, "OWL_APPLICATIONS_DIR").unwrap_or_else(|| share.join("applications"));
        self.icons = env_path(e, "OWL_ICONS_DIR").unwrap_or_else(|| share.join("icons"));
        self.mimeapps = env_path(e, "OWL_MIMEAPPS").unwrap_or_else(|| {
            env_path(e, "XDG_CONFIG_HOME").unwrap_or_else(|| self.home.join(".config")).join("mimeapps.list")
        });
        self.steam = env_path(e, "OWL_STEAM_DIR").unwrap_or_else(|| self.home.join(".local/share/Steam"));
        self.tools = env_path(e, "OWL_TOOLS_DIR").unwrap_or_else(|| self.steam.join("compatibilitytools.d"));
        self.login = e
            .get("OWL_COMPAT_LOGIN")
            .or_else(|| e.get("USER"))
            .filter(|v| !v.is_empty())
            .cloned()
            .unwrap_or_else(login_name);

        let f = self.c.get("folders").cloned().unwrap_or(Json::Null);
        let from = |key: &str| self.path(f.get(key));
        let mut folders = IndexMap::new();
        folders.insert("programs".to_string(), from("programs").unwrap_or_else(|| self.home.join("Programs")));
        folders.insert("data".to_string(), from("data").unwrap_or_else(|| self.home.join(".local/share/windows")));
        folders.insert("saves".to_string(), from("saves").unwrap_or_else(|| self.home.join("Games/Saves")));
        folders.insert("temp".to_string(), from("temp").unwrap_or_else(|| self.home.join(".cache/windows/temp")));
        let named = xdg_user_dirs(&self.home, &self.env);
        for key in USER_DIRS {
            let chosen = self
                .path(self.env.get(&format!("OWL_XDG_{}", key.to_uppercase())).map(|v| Json::String(v.clone())).as_ref())
                .or_else(|| from(key))
                .or_else(|| named.get(key).cloned())
                .unwrap_or_else(|| self.home.join(xdg_names(key).1));
            folders.insert(key.to_string(), chosen);
        }
        self.folders = folders;
        self.of = String::new();
        if !self.environment.is_empty() {
            self.separate();
        }
    }

    /// A separate environment keeps Windows' own folders inside its prefix;
    /// only the user's folders and the saves are the shared, linked ones. Its
    /// layer, version and variables are its own.
    fn separate(&mut self) {
        let home = self.environments.join(&self.environment);
        self.prefix = home.join("windows");
        self.snapshots = home.join("snapshots");
        let own = read_obj(home.join("environment.json"));
        self.of = util::s(&own, "of");
        if self.inside() {
            let appdata = self.profile().join("AppData");
            self.folders.insert("programs".into(), self.drive_c().join("Program Files"));
            self.folders.insert("data".into(), appdata.clone());
            self.folders.insert("temp".into(), appdata.join("Local").join("Temp"));
        }
        for key in ["layer", "version", "customPath"] {
            if let Some(v) = own.get(key).filter(|v| truthy(v)) {
                self.c.insert(key.into(), v.clone());
            }
        }
        let mut env = match self.c.get("env") {
            Some(Json::Object(o)) => o.clone(),
            _ => Obj::new(),
        };
        if let Some(Json::Object(o)) = own.get("env") {
            for (k, v) in o {
                env.insert(k.clone(), v.clone());
            }
        }
        self.c.insert("env".into(), Json::Object(env));
    }

    pub fn for_environment(&self, name: &str) -> Config {
        Config::with_env(self.env.clone(), name)
    }

    pub fn environment_names(&self) -> Vec<String> {
        let mut names: Vec<String> = util::list_dir(&self.environments)
            .unwrap_or_default()
            .into_iter()
            .filter(|n| self.environments.join(n).join("environment.json").is_file())
            .collect();
        names.sort();
        names
    }

    /// The shared Windows and every separate one.
    pub fn everywhere(&self) -> Vec<Config> {
        let mut all = vec![self.for_environment("")];
        all.extend(self.environment_names().iter().map(|n| self.for_environment(n)));
        all
    }

    /// A path from the settings: ~ is the home; empty is none.
    pub fn path(&self, value: Option<&Json>) -> Option<PathBuf> {
        let text = util::text_of(value);
        let text = text.trim();
        if text.is_empty() {
            return None;
        }
        if text == "~" || text.starts_with("~/") {
            return Some(join(&self.home, text.get(2..).unwrap_or("")));
        }
        Some(norm(text))
    }

    pub fn path_str(&self, text: &str) -> Option<PathBuf> {
        self.path(Some(&Json::String(text.to_string())))
    }

    fn path_setting(&self, key: &str) -> Option<PathBuf> {
        self.path(self.c.get(key))
    }

    /// cfg.get(key, fallback): the setting, or the fallback when it is
    /// missing or null.
    pub fn get(&self, key: &str, fallback: Json) -> Json {
        match self.c.get(key) {
            None | Some(Json::Null) => fallback,
            Some(v) => v.clone(),
        }
    }

    /// bool(cfg.get(key, fallback)).
    pub fn flag(&self, key: &str, fallback: bool) -> bool {
        truthy(&self.get(key, Json::Bool(fallback)))
    }

    /// str(cfg.get(key, fallback) or fallback).
    pub fn text(&self, key: &str, fallback: &str) -> String {
        let v = self.get(key, Json::String(fallback.into()));
        if truthy(&v) { util::py_str(&v) } else { fallback.to_string() }
    }

    /// int(cfg.get(key, fallback) or 0).
    pub fn int(&self, key: &str, fallback: i64) -> i64 {
        let v = self.get(key, Json::from(fallback));
        match v {
            Json::Number(n) => n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)).unwrap_or(0),
            Json::String(s) => s.trim().parse().unwrap_or(0),
            Json::Bool(b) => b as i64,
            _ => 0,
        }
    }

    pub fn folder(&self, key: &str) -> PathBuf {
        self.folders.get(key).cloned().unwrap_or_default()
    }

    /// Whether Program Files, AppData and ProgramData are inside the prefix.
    pub fn inside(&self) -> bool {
        !self.environment.is_empty() && self.of.is_empty()
    }

    /// compatibility.showFolders: folders Proton's container is shown besides
    /// the ones it has anyway.
    pub fn shown_folders(&self) -> Vec<PathBuf> {
        let chosen = self.c.get("showFolders").cloned().unwrap_or(Json::Null);
        let list: Vec<Json> = match chosen {
            Json::Array(a) => a,
            v if truthy(&v) => vec![v],
            _ => vec![],
        };
        list.iter().filter_map(|p| self.path(Some(p))).filter(|p| p.is_absolute() && p.is_dir()).collect()
    }

    // The parts of the data folder Windows' own folders link to.
    pub fn roaming(&self) -> PathBuf {
        self.folder("data").join(if self.inside() { "Roaming" } else { "roaming" })
    }

    pub fn local(&self) -> PathBuf {
        self.folder("data").join(if self.inside() { "Local" } else { "local" })
    }

    pub fn locallow(&self) -> PathBuf {
        self.folder("data").join(if self.inside() { "LocalLow" } else { "locallow" })
    }

    pub fn programdata(&self) -> PathBuf {
        if self.inside() { self.drive_c().join("ProgramData") } else { self.folder("data").join("programdata") }
    }

    pub fn programs_x86(&self) -> PathBuf {
        if self.inside() { self.drive_c().join("Program Files (x86)") } else { self.folder("programs").join("x86") }
    }

    pub fn drive_c(&self) -> PathBuf {
        self.prefix.join("drive_c")
    }

    pub fn profile(&self) -> PathBuf {
        self.drive_c().join("users").join(PROFILE)
    }

    /// Each of Windows' folders and the real folder it is a link to, in the
    /// order they have to be made (Temp is inside Local, My Games inside
    /// Documents).
    pub fn links(&self) -> Vec<(PathBuf, PathBuf)> {
        let c = self.drive_c();
        let u = self.profile();
        let f = |k: &str| self.folder(k);
        if self.inside() {
            let mut out: Vec<(PathBuf, PathBuf)> = [
                ("Desktop", "desktop"), ("Documents", "documents"), ("Downloads", "downloads"), ("Music", "music"),
                ("Pictures", "pictures"), ("Videos", "videos"), ("Saved Games", "saves"),
            ]
            .iter()
            .map(|(name, key)| (u.join(name), f(key)))
            .collect();
            out.push((u.join("Documents").join("My Games"), f("saves")));
            return out;
        }
        vec![
            (c.join("Program Files"), f("programs")),
            (c.join("Program Files (x86)"), self.programs_x86()),
            (c.join("ProgramData"), self.programdata()),
            (u.join("Desktop"), f("desktop")),
            (u.join("Documents"), f("documents")),
            (u.join("Downloads"), f("downloads")),
            (u.join("Music"), f("music")),
            (u.join("Pictures"), f("pictures")),
            (u.join("Videos"), f("videos")),
            (u.join("Saved Games"), f("saves")),
            (u.join("AppData").join("Roaming"), self.roaming()),
            (u.join("AppData").join("Local"), self.local()),
            (u.join("AppData").join("LocalLow"), self.locallow()),
            (u.join("AppData").join("Local").join("Temp"), f("temp")),
            (u.join("Documents").join("My Games"), f("saves")),
        ]
    }

    /// Writes one setting to the user's settings file and rereads.
    pub fn set_setting(&mut self, dotted: &str, value: Json) -> std::io::Result<()> {
        let mut settings = read_obj(&self.settings_file);
        let keys: Vec<&str> = dotted.split('.').collect();
        {
            let mut node = &mut settings;
            for key in &keys[..keys.len() - 1] {
                let map = node.as_object_mut().expect("an object");
                if !matches!(map.get(*key), Some(Json::Object(_))) {
                    map.insert(key.to_string(), Json::Object(Obj::new()));
                }
                node = map.get_mut(*key).unwrap();
            }
            node.as_object_mut().expect("an object").insert(keys[keys.len() - 1].to_string(), value);
        }
        util::write_json(&self.settings_file, &settings)?;
        self.reload();
        Ok(())
    }

    /// compatibility.programs.<id>: {env: {...}, gameId: "umu-..."}, a
    /// program's own additions on the shared Windows.
    pub fn program_extras(&self, program: &str) -> Json {
        match self.c.get("programs").and_then(|p| p.get(program)) {
            Some(v @ Json::Object(_)) => v.clone(),
            _ => Json::Object(Obj::new()),
        }
    }

    /// Changes a program's own settings; Null takes one out.
    pub fn set_program(&mut self, program: &str, values: &[(&str, Json)]) -> std::io::Result<()> {
        let mut programs = match self.c.get("programs") {
            Some(Json::Object(o)) => o.clone(),
            _ => Obj::new(),
        };
        let mut mine = match programs.get(program) {
            Some(Json::Object(o)) => o.clone(),
            _ => Obj::new(),
        };
        for (k, v) in values {
            mine.insert(k.to_string(), v.clone());
        }
        mine.retain(|_, v| !v.is_null());
        programs.shift_remove(program);
        if !mine.is_empty() {
            programs.insert(program.to_string(), Json::Object(mine));
        }
        self.set_setting("compatibility.programs", Json::Object(programs))
    }

    // ---------- A separate environment's own settings ----------

    pub fn environment_file(&self) -> PathBuf {
        self.environments.join(&self.environment).join("environment.json")
    }

    pub fn environment_settings(&self) -> Json {
        read_obj(self.environment_file())
    }

    pub fn set_environment(&mut self, values: &[(&str, Json)]) -> std::io::Result<()> {
        let mut own = self.environment_settings();
        let map = own.as_object_mut().expect("an object");
        for (k, v) in values {
            map.insert(k.to_string(), v.clone());
        }
        util::write_json(self.environment_file(), &own)?;
        self.reload();
        Ok(())
    }
}

impl Default for Config {
    fn default() -> Self {
        Config::new()
    }
}

/// getpass.getuser() past the environment: the name of this uid.
fn login_name() -> String {
    // SAFETY: getpwuid returns a pointer into static storage or null.
    unsafe {
        let pw = libc::getpwuid(libc::getuid());
        if pw.is_null() {
            return "user".into();
        }
        std::ffi::CStr::from_ptr((*pw).pw_name).to_string_lossy().into_owned()
    }
}
