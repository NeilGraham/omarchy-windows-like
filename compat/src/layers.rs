//! The compatibility layers: which one the settings choose, what it needs,
//! and the environment and command that run a program under it.
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::OnceLock;

use regex::Regex;

use crate::config::Config;
use crate::util::{self, truthy, Env, Json};
use crate::{anticheat, vulkan};

/// (id, label, kind).
pub const LAYERS: [(&str, &str, &str); 6] = [
    ("proton", "Proton (latest stable)", "proton"),
    ("proton-ge", "Proton-GE", "proton"),
    ("proton-steam", "Proton from Steam", "proton"),
    ("wine", "Wine", "wine"),
    ("wine-staging", "Wine Staging", "wine"),
    ("custom", "Custom", "custom"),
];

pub fn layer_ids() -> Vec<&'static str> {
    LAYERS.iter().map(|l| l.0).collect()
}

/// The names downloaded Protons go by, per layer.
pub const FAMILIES: [(&str, &str); 2] = [("proton", "UMU-Proton"), ("proton-ge", "GE-Proton")];

pub fn family(layer: &str) -> Option<&'static str> {
    FAMILIES.iter().find(|(l, _)| *l == layer).map(|(_, f)| *f)
}

fn arch_suffix() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r"-(x86_64|amd64|aarch64|arm64)$").unwrap())
}

/// Wine's menu builder writes entries that point at one layer, and under
/// Proton only empty folders; shortcuts are ours to write (shortcuts.rs).
pub const NO_MENU_BUILDER: &str = "winemenubuilder.exe=d";
/// Chromium's renderer sandbox needs Windows' restricted tokens and job
/// objects, which Wine doesn't give it: a Qt WebEngine program's renderer
/// exits with code 43 at once, and GOG Galaxy closes after three tries.
/// Under Wine the sandbox would isolate nothing anyway: every Windows
/// program runs as you, with your files. Set for every program; a value of
/// the user's wins.
pub const NO_WEBENGINE_SANDBOX: [(&str, &str); 1] = [("QTWEBENGINE_DISABLE_SANDBOX", "1")];
/// What Proton's container shows of the disk by itself.
pub const CONTAINER_SEES: [&str; 5] = ["/mnt", "/run/media", "/opt", "/tmp", "/media"];
pub const GAMEID_BASE: u64 = 3_900_000_000;
pub const GAMEID_SPAN: u64 = (1u64 << 32) - GAMEID_BASE;
/// Nice to have under any layer: icons out of .exe files, and winetricks.
pub const EXTRAS: [&str; 2] = ["icoutils", "winetricks"];

/// A number of a program's own, steady from run to run: Proton names its
/// windows steam_app_<number>, which is what keeps Windows programs apart
/// on the taskbar.
pub fn game_number(key: &str) -> u64 {
    let digest = util::sha1_hex(key.to_lowercase().as_bytes());
    GAMEID_BASE + u64::from_str_radix(&digest[..12], 16).unwrap_or(0) % GAMEID_SPAN
}

/// Every package pacman has, asked once per run (one pacman -Qq is as quick
/// as asking for one, and a listing asks about many); None when there is no
/// pacman.
fn all_packages() -> Option<&'static HashSet<String>> {
    static ALL: OnceLock<Option<HashSet<String>>> = OnceLock::new();
    ALL.get_or_init(|| {
        util::which("pacman", None)?;
        let mut cmd = Command::new("pacman");
        cmd.arg("-Qq");
        let (code, out, _) = util::run_capture(cmd, None).ok()?;
        (code == 0).then(|| out.split_whitespace().map(String::from).collect())
    })
    .as_ref()
}

/// Which of these packages pacman has; None when there is no pacman.
pub fn installed_packages(names: &[&str]) -> Option<Vec<String>> {
    let all = all_packages()?;
    Some(names.iter().filter(|n| all.contains(**n)).map(|n| n.to_string()).collect())
}

/// What is on the machine. Tests hand in their own.
pub trait System {
    fn which(&self, name: &str) -> Option<String>;
    fn has_package(&self, name: &str) -> bool;
    fn wine_version(&self, binary: &str) -> String;
}

pub struct RealSystem;

impl System for RealSystem {
    fn which(&self, name: &str) -> Option<String> {
        util::which(name, None).map(util::pstr)
    }

    fn has_package(&self, name: &str) -> bool {
        if let Some(have) = installed_packages(&[name]) {
            return have.iter().any(|h| h == name);
        }
        let probe = match name {
            "umu-launcher" => Some("umu-run"),
            "wine" | "wine-staging" => Some("wine"),
            "icoutils" => Some("wrestool"),
            "winetricks" => Some("winetricks"),
            _ => None,
        };
        if let Some(p) = probe {
            return util::which(p, None).is_some();
        }
        Path::new("/usr/share/wine").join(name.replace("wine-", "")).is_dir()
    }

    fn wine_version(&self, binary: &str) -> String {
        let mut cmd = Command::new(binary);
        cmd.arg("--version");
        util::run_capture(cmd, Some(10.0)).map(|(_, out, _)| out.trim().to_string()).unwrap_or_default()
    }
}

pub fn real_system() -> &'static RealSystem {
    &RealSystem
}

pub fn is_proton(path: impl AsRef<Path>) -> bool {
    path.as_ref().join("proton").is_file()
}

/// Whether a build's name suits this machine: ARM builds say so in their
/// names, and the rest are for x86.
pub fn for_this_machine(name: &str, machine: Option<&str>) -> bool {
    let lowered = name.to_lowercase();
    let arm = lowered.contains("aarch64") || lowered.contains("arm64");
    let m = machine.map(String::from).unwrap_or_else(util::machine).to_lowercase();
    arm == (m == "aarch64" || m == "arm64")
}

/// Whether two names are one release: GE-Proton11-1 is
/// GE-Proton11-1-x86_64, and not GE-Proton11-17.
pub fn same_version(name: &str, wanted: &str) -> bool {
    arch_suffix().replace(name, "") == arch_suffix().replace(wanted, "")
}

/// Whether the settings leave the version of this layer to the runner.
pub fn follows_latest(cfg: &Config, layer: &str) -> bool {
    family(layer).is_some() && cfg.text("version", "latest") == "latest"
}

fn sorted_newest_first(mut found: Vec<PathBuf>) -> Vec<PathBuf> {
    found.sort_by_key(|p| std::cmp::Reverse(util::natural(&util::file_name(p))));
    found
}

/// Downloaded Protons of one family, newest first.
pub fn tools_named(cfg: &Config, family: &str) -> Vec<PathBuf> {
    let found: Vec<PathBuf> = util::list_dir(&cfg.tools)
        .unwrap_or_default()
        .into_iter()
        .filter(|n| n.starts_with(family) && for_this_machine(n, None))
        .map(|n| cfg.tools.join(n))
        .filter(|p| is_proton(p))
        .collect();
    sorted_newest_first(found)
}

/// Steam's library folders: its own, and the ones libraryfolders.vdf lists.
pub fn steam_libraries(cfg: &Config) -> Vec<PathBuf> {
    static R: OnceLock<Regex> = OnceLock::new();
    let re = R.get_or_init(|| Regex::new(r#""path"\s+"([^"]+)""#).unwrap());
    let mut folders = vec![cfg.steam.clone()];
    let text = util::read_text(cfg.steam.join("steamapps").join("libraryfolders.vdf")).unwrap_or_default();
    for m in re.captures_iter(&text) {
        let p = util::norm(m[1].replace("\\\\", "\\"));
        if !folders.contains(&p) {
            folders.push(p);
        }
    }
    folders
}

/// The Protons Steam has installed, numbered ones first (newest first),
/// then Experimental and the like.
pub fn steam_protons(cfg: &Config) -> Vec<PathBuf> {
    let mut found = Vec::new();
    for library in steam_libraries(cfg) {
        let common = library.join("steamapps").join("common");
        for name in util::list_dir(&common).unwrap_or_default() {
            let p = common.join(&name);
            if name.starts_with("Proton") && is_proton(&p) {
                found.push(p);
            }
        }
    }
    let has_digit = |p: &PathBuf| util::file_name(p).chars().any(|c| c.is_ascii_digit());
    let numbered = sorted_newest_first(found.iter().filter(|p| has_digit(p)).cloned().collect());
    let mut rest: Vec<PathBuf> = found.into_iter().filter(|p| !has_digit(p)).collect();
    rest.sort();
    numbered.into_iter().chain(rest).collect()
}

/// A layer worked out: what would run, or why it can't.
#[derive(Debug, Clone, PartialEq)]
pub struct Resolved {
    pub layer: String,
    pub kind: String,
    pub name: String,
    pub path: String,
    pub protonpath: Option<String>,
    pub wine: Option<String>,
    pub reason: String,
    pub missing: Vec<String>,
}

impl Resolved {
    pub fn new(layer: &str, kind: &str) -> Resolved {
        Resolved {
            layer: layer.into(),
            kind: kind.into(),
            name: String::new(),
            path: String::new(),
            protonpath: None,
            wine: None,
            reason: String::new(),
            missing: Vec::new(),
        }
    }

    /// What tells one build from another under the same name: Steam updates
    /// "Proton 11.0" in place, and its version file says so.
    pub fn build(&self) -> String {
        if self.kind != "proton" {
            return self.name.clone();
        }
        if self.path.is_empty() {
            return String::new();
        }
        util::read_text(Path::new(&self.path).join("version")).map(|t| t.trim().to_string()).unwrap_or_default()
    }

    pub fn available(&self) -> bool {
        self.reason.is_empty() && self.missing.is_empty()
    }

    /// The layer's own wineserver, for stopping the prefix from outside.
    pub fn wineserver(&self) -> Option<String> {
        if self.kind == "wine" {
            if let Some(wine) = &self.wine {
                let beside = util::realpath(wine).parent().map(|p| p.join("wineserver")).unwrap_or_default();
                return if beside.exists() {
                    Some(util::pstr(beside))
                } else {
                    util::which("wineserver", None).map(util::pstr)
                };
            }
        }
        if self.path.is_empty() {
            return None;
        }
        for sub in ["files", "dist"] {
            let binary = Path::new(&self.path).join(sub).join("bin").join("wineserver");
            if binary.exists() {
                return Some(util::pstr(binary));
            }
        }
        None
    }

    pub fn as_json(&self) -> Json {
        serde_json::json!({"kind": self.kind, "name": self.name, "path": self.path})
    }
}

/// A layer running the Proton in this folder, and no other: umu picks and
/// downloads one itself only when it isn't given a folder.
pub fn proton_at(layer: &str, folder: impl AsRef<Path>, missing: Vec<String>) -> Resolved {
    let folder = util::pstr(folder.as_ref());
    Resolved {
        name: util::file_name(&folder),
        path: folder.clone(),
        protonpath: Some(folder),
        missing,
        ..Resolved::new(layer, "proton")
    }
}

/// The packages a layer can't run without, missing or not.
pub fn packages_for(layer: &str) -> Vec<String> {
    match layer {
        "wine" | "wine-staging" => vec![layer.into(), "wine-mono".into(), "wine-gecko".into()],
        "custom" => vec![],
        _ => vec!["umu-launcher".into()],
    }
}

pub fn missing_packages(layer: &str, system: &dyn System, custom_kind: Option<&str>) -> Vec<String> {
    if layer == "custom" {
        return if custom_kind != Some("proton") || system.which("umu-run").is_some() {
            vec![]
        } else {
            vec!["umu-launcher".into()]
        };
    }
    packages_for(layer)
        .into_iter()
        .filter(|name| {
            let ok = match name.as_str() {
                "umu-launcher" => system.which("umu-run").is_some(),
                "wine" | "wine-staging" => system.which("wine").is_some() && system.has_package(name),
                other => system.has_package(other),
            };
            !ok
        })
        .collect()
}

/// The layer the settings (or the arguments) choose, worked out.
pub fn resolve(cfg: &Config, layer: Option<&str>, version: Option<&str>, system: &dyn System) -> Resolved {
    let layer = layer.map(String::from).filter(|l| !l.is_empty()).unwrap_or_else(|| cfg.text("layer", "proton"));
    let version = version.map(String::from).filter(|v| !v.is_empty()).unwrap_or_else(|| cfg.text("version", "latest"));
    let latest = version == "latest";
    if !layer_ids().contains(&layer.as_str()) {
        return Resolved { reason: format!("There is no compatibility layer called {layer}."), ..Resolved::new(&layer, "proton") };
    }

    if let Some(fam) = family(&layer) {
        let missing = missing_packages(&layer, system, None);
        let have = tools_named(cfg, fam);
        if latest {
            // The newest one here, by its folder. Given only the family's
            // name, umu would fetch and run a newer one under programs that
            // are still open; that is for the very first run, when there is
            // none. The runner brings new releases itself, while the prefix
            // is quiet.
            if let Some(first) = have.first() {
                return proton_at(&layer, first, missing);
            }
            return Resolved { name: fam.into(), protonpath: Some(fam.into()), missing, ..Resolved::new(&layer, "proton") };
        }
        let exact = cfg.tools.join(&version);
        let found = if is_proton(&exact) {
            Some(exact)
        } else {
            have.into_iter().find(|p| same_version(&util::file_name(p), &version))
        };
        return match found {
            Some(m) => proton_at(&layer, m, missing),
            None => Resolved {
                name: version.clone(),
                missing,
                reason: format!("{version} is not downloaded."),
                ..Resolved::new(&layer, "proton")
            },
        };
    }

    if layer == "proton-steam" {
        let missing = missing_packages(&layer, system, None);
        let have = steam_protons(cfg);
        let found = if latest { have.first().cloned() } else { have.iter().find(|p| util::file_name(p) == version).cloned() };
        return match found {
            None => {
                let why = if latest || have.is_empty() { "Steam has no Proton installed.".to_string() } else { format!("Steam has no {version}.") };
                Resolved {
                    name: if latest { String::new() } else { version.clone() },
                    missing,
                    reason: why,
                    ..Resolved::new(&layer, "proton")
                }
            }
            Some(m) => Resolved {
                name: util::file_name(&m),
                path: util::pstr(&m),
                protonpath: Some(util::pstr(&m)),
                missing,
                ..Resolved::new(&layer, "proton")
            },
        };
    }

    if layer == "wine" || layer == "wine-staging" {
        let binary = system.which("wine");
        let missing = missing_packages(&layer, system, None);
        let name = match &binary {
            Some(b) if !missing.contains(&layer) => system.wine_version(b),
            _ => String::new(),
        };
        return Resolved {
            name: if name.is_empty() { layer.clone() } else { name },
            path: binary.clone().unwrap_or_default(),
            wine: binary,
            missing,
            ..Resolved::new(&layer, "wine")
        };
    }

    // Custom: a Proton folder (run through umu) or a wine binary.
    let Some(custom) = cfg.path(Some(&cfg.get("customPath", Json::String(String::new())))) else {
        return Resolved { reason: "No folder or wine binary is chosen.".into(), ..Resolved::new(&layer, "custom") };
    };
    if is_proton(&custom) {
        return Resolved {
            name: util::file_name(&custom),
            path: util::pstr(&custom),
            protonpath: Some(util::pstr(&custom)),
            missing: missing_packages(&layer, system, Some("proton")),
            ..Resolved::new(&layer, "proton")
        };
    }
    let binary = if custom.is_file() {
        Some(custom.clone())
    } else {
        [custom.join("bin").join("wine"), custom.join("wine")].into_iter().find(|b| b.is_file())
    };
    if let Some(b) = binary.filter(|b| util::is_executable(b)) {
        let version = system.wine_version(&util::pstr(&b));
        return Resolved {
            name: if version.is_empty() { util::file_name(&custom) } else { version },
            path: util::pstr(&b),
            wine: Some(util::pstr(&b)),
            ..Resolved::new(&layer, "wine")
        };
    }
    Resolved {
        name: util::file_name(&custom),
        path: util::pstr(&custom),
        reason: format!("{} is neither a Proton folder nor a wine binary.", custom.display()),
        ..Resolved::new(&layer, "custom")
    }
}

/// resolve() as the settings have it, on this machine.
pub fn resolve_cfg(cfg: &Config) -> Resolved {
    resolve(cfg, None, None, &RealSystem)
}

/// Every layer, and whether it could run now: for the list in Settings.
pub fn describe(cfg: &Config, system: &dyn System) -> Vec<Json> {
    let chosen = cfg.text("layer", "");
    LAYERS
        .iter()
        .map(|(layer, label, kind)| {
            let r = resolve(cfg, Some(layer), if *layer != chosen { Some("latest") } else { None }, system);
            let mut reason = r.reason.clone();
            if reason.is_empty() && !r.missing.is_empty() {
                reason = format!("{}{} not installed.", r.missing.join(", "), if r.missing.len() == 1 { " is" } else { " are" });
            }
            serde_json::json!({"id": layer, "label": label, "kind": kind, "available": r.available(), "reason": reason})
        })
        .collect()
}

pub fn mount_point(path: &Path) -> PathBuf {
    let mut path = util::realpath(path);
    while !util::is_mount(&path) {
        match path.parent() {
            Some(p) => path = p.to_path_buf(),
            None => break,
        }
    }
    path
}

fn relative_to(path: &Path, root: &Path) -> bool {
    path.starts_with(root)
}

/// Folders Proton's container has to be shown: it sees the home and a few
/// system folders by itself, and nothing else of the disk.
pub fn container_paths(cfg: &Config, paths: &[PathBuf]) -> Vec<String> {
    let home = util::realpath(&cfg.home);
    let mut shown: Vec<String> = Vec::new();
    for path in paths {
        let real = util::realpath(path);
        if relative_to(&real, &home) || CONTAINER_SEES.iter().any(|s| relative_to(&real, Path::new(s))) {
            continue;
        }
        // The whole drive when the file is on one of its own; never all of /.
        let mount = mount_point(&real);
        let show = if mount != Path::new("/") {
            util::pstr(&mount)
        } else if real.is_dir() {
            util::pstr(&real)
        } else {
            util::pstr(real.parent().unwrap_or(Path::new("/")))
        };
        if !shown.contains(&show) {
            shown.push(show);
        }
    }
    shown
}

/// The user's overrides, with the menu builder turned off unless they
/// already say what it should do.
pub fn dll_overrides(existing: Option<&str>) -> String {
    let existing = util::strip_chars(existing.unwrap_or("").trim(), ";");
    if existing.to_lowercase().contains("winemenubuilder") {
        return existing.to_string();
    }
    if existing.is_empty() { NO_MENU_BUILDER.to_string() } else { format!("{existing};{NO_MENU_BUILDER}") }
}

/// (whether the layer can draw through Wayland itself, and why not). It
/// takes Wine's Wayland driver, which the system's Wine and Proton-GE are
/// built with and Valve's Proton (UMU-Proton and Steam's) is not.
pub fn wayland_support(cfg: &Config, resolved: &Resolved) -> (bool, String) {
    if cfg.env.get("WAYLAND_DISPLAY").map(|v| v.is_empty()).unwrap_or(true) {
        return (false, "This is not a Wayland session.".into());
    }
    let libraries: Vec<PathBuf> = if let (true, Some(wine)) = (resolved.kind == "wine", &resolved.wine) {
        let wine = util::realpath(wine);
        vec![wine.parent().and_then(Path::parent).unwrap_or(Path::new("/")).join("lib").join("wine")]
    } else if resolved.kind == "proton" && !resolved.path.is_empty() {
        ["files", "dist"].iter().map(|sub| Path::new(&resolved.path).join(sub).join("lib").join("wine")).collect()
    } else {
        let who = if resolved.name.is_empty() { &resolved.layer } else { &resolved.name };
        return (false, format!("{who} is not here yet."));
    };
    if libraries.iter().any(|folder| !util::glob(folder, "*-unix/winewayland.so").is_empty()) {
        return (true, String::new());
    }
    (false, format!("{} is built without Wine's Wayland driver; its windows go through XWayland.", resolved.name))
}

fn obj_env(value: Option<&Json>) -> Vec<(String, String)> {
    match value {
        Some(Json::Object(o)) => o.iter().map(|(k, v)| (k.clone(), util::py_str(v))).collect(),
        _ => Vec::new(),
    }
}

/// The environment a program runs in under this layer. extras is the
/// program's own compatibility.programs.<id>: {env, gameId, ...}.
pub fn build_env(
    cfg: &Config,
    resolved: &Resolved,
    base: Option<&Env>,
    number: u64,
    in_use: bool,
    show: &[PathBuf],
    extras: &Json,
) -> Env {
    let mut env = base.cloned().unwrap_or_else(|| cfg.env.clone());
    let mut settings_env: Vec<(String, String)> = obj_env(cfg.c.get("env"));
    for (k, v) in obj_env(extras.get("env")) {
        if let Some(slot) = settings_env.iter_mut().find(|(n, _)| *n == k) {
            slot.1 = v;
        } else {
            settings_env.push((k, v));
        }
    }
    let hdr = extras.get("hdr").map(truthy).unwrap_or(false);
    // A program's own choice wins; HDR needs the Wayland driver.
    let chosen = match extras.get("wayland") {
        Some(Json::Bool(b)) => *b,
        _ => cfg.flag("wayland", false),
    };
    let wayland = (hdr || chosen) && wayland_support(cfg, resolved).0;
    env.insert("WINEPREFIX".into(), util::pstr(&cfg.prefix));
    let user_overrides = settings_env
        .iter()
        .position(|(k, _)| k == "WINEDLLOVERRIDES")
        .map(|i| settings_env.remove(i).1)
        .filter(|v| !v.is_empty())
        .or_else(|| env.get("WINEDLLOVERRIDES").cloned());
    let mut overrides = dll_overrides(user_overrides.as_deref());
    // Under Wine, DXVK and VKD3D-Proton in place of Wine's Direct3D
    // (vulkan.rs), unless the user's overrides already say what those DLLs
    // should be.
    let vk = vulkan::overrides(cfg, resolved);
    if !vk.is_empty()
        && !vulkan::NAMES.iter().any(|name| {
            Regex::new(&format!(r"(?i)\b{}\b", regex::escape(&name[..name.len() - 4]))).unwrap().is_match(&overrides)
        })
    {
        overrides = format!("{overrides};{vk}");
    }
    env.insert("WINEDLLOVERRIDES".into(), overrides);
    if !cfg.flag("log", false) {
        // Wine's "fixme" chatter buries what went wrong; errors stay.
        env.entry("WINEDEBUG".into()).or_insert_with(|| "fixme-all".into());
    }
    for (name, value) in NO_WEBENGINE_SANDBOX {
        env.entry(name.into()).or_insert_with(|| value.into());
    }
    if resolved.kind == "proton" {
        // A program's own id (which brings umu's fixes for that game) when
        // its settings name one.
        let id = util::s(extras, "gameId");
        env.insert("GAMEID".into(), if id.is_empty() { format!("umu-{number}") } else { id });
        match resolved.protonpath.as_ref().filter(|p| !p.is_empty()) {
            Some(p) => {
                env.insert("PROTONPATH".into(), p.clone());
            }
            None => {
                env.remove("PROTONPATH");
            }
        }
        if in_use {
            // Proton otherwise waits for the prefix's wineserver to exit, and
            // with one shared prefix that is the program already running.
            env.insert("PROTON_VERB".into(), "run".into());
        } else {
            env.remove("PROTON_VERB");
        }
        if wayland {
            env.insert("PROTON_ENABLE_WAYLAND".into(), "1".into());
            if hdr {
                env.insert("PROTON_ENABLE_HDR".into(), "1".into());
            }
        }
        if extras.get("dlss").map(truthy).unwrap_or(false) {
            env.insert("PROTON_DLSS_UPGRADE".into(), "1".into());
        }
        for (name, value) in anticheat::environment(cfg) {
            env.entry(name).or_insert(value);
        }
        if cfg.flag("log", false) {
            env.entry("PROTON_LOG".into()).or_insert_with(|| "1".into());
            env.entry("PROTON_LOG_DIR".into()).or_insert_with(|| util::pstr(cfg.shared_state.join("logs")));
        }
        let mut wanted: Vec<PathBuf> = show.to_vec();
        wanted.extend(cfg.shown_folders());
        let shown = container_paths(cfg, &wanted);
        if !shown.is_empty() {
            let mut already: Vec<String> = env
                .get("PRESSURE_VESSEL_FILESYSTEMS_RW")
                .map(|v| v.split(':').filter(|p| !p.is_empty()).map(String::from).collect())
                .unwrap_or_default();
            for p in shown {
                if !already.contains(&p) {
                    already.push(p);
                }
            }
            env.insert("PRESSURE_VESSEL_FILESYSTEMS_RW".into(), already.join(":"));
        }
    } else {
        for name in ["GAMEID", "PROTONPATH", "PROTON_VERB"] {
            env.remove(name);
        }
        if wayland {
            // Wine picks its X11 driver whenever there is an X display to pick.
            env.remove("DISPLAY");
        }
        if resolved.wine.is_some() && resolved.layer == "custom" {
            if let Some(server) = resolved.wineserver() {
                env.insert("WINESERVER".into(), server);
            }
        }
    }
    if extras.get("overlay").map(truthy).unwrap_or(false) {
        // MangoHud where it is installed, else DXVK's own (not for Direct3D 12).
        if util::which("mangohud", None).is_some() {
            env.insert("MANGOHUD".into(), "1".into());
        } else {
            env.insert("DXVK_HUD".into(), "fps,frametimes,gpuload".into());
        }
    }
    for (k, v) in settings_env {
        env.insert(k, v);
    }
    env
}

/// The command that runs these Windows arguments under the layer.
pub fn command(resolved: &Resolved, args: &[String]) -> Vec<String> {
    let mut out = vec![if resolved.kind == "proton" { "umu-run".to_string() } else { resolved.wine.clone().unwrap_or_default() }];
    out.extend(args.iter().cloned());
    out
}
