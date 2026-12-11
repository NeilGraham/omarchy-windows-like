//! The one Windows system: the prefix, whose own folders are links to real
//! folders in the home (Config::links), and its snapshots.
use std::fs;
use std::io::{self, Read};
use std::os::unix::fs::{symlink, MetadataExt};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

use regex::Regex;

use crate::config::{Config, PROFILE};
use crate::layers::{self, Resolved};
use crate::registry::{self, Write};
use crate::util::{self, json, read_obj, Json};

pub const MARKER: &str = "windows-like.json";
/// The folders the user's own files are in: nothing is ever replaced there.
pub const USERS_OWN: [&str; 7] = ["desktop", "documents", "downloads", "music", "pictures", "videos", "saves"];

pub fn exists(cfg: &Config) -> bool {
    cfg.prefix.join("system.reg").is_file()
}

// ---------- Linked folders ----------

/// A name beside path that is free: "notes (Windows).txt".
fn unique(path: &Path) -> PathBuf {
    let stem = util::stem(path);
    let name = util::file_name(path);
    let suffix = &name[stem.len()..];
    let mut n = 1;
    loop {
        let tag = if n == 1 { " (Windows)".to_string() } else { format!(" (Windows {n})") };
        let candidate = path.with_file_name(format!("{stem}{tag}{suffix}"));
        if !util::lexists(&candidate) {
            return candidate;
        }
        n += 1;
    }
}

fn same_contents(a: &Path, b: &Path) -> bool {
    let (Ok(ma), Ok(mb)) = (fs::metadata(a), fs::metadata(b)) else { return false };
    if ma.len() != mb.len() {
        return false;
    }
    let (Ok(mut fa), Ok(mut fb)) = (fs::File::open(a), fs::File::open(b)) else { return false };
    let mut ba = vec![0u8; 1 << 16];
    let mut bb = vec![0u8; 1 << 16];
    loop {
        let (Ok(na), Ok(nb)) = (fa.read(&mut ba), fb.read(&mut bb)) else { return false };
        if na != nb || ba[..na] != bb[..nb] {
            return false;
        }
        if na == 0 {
            return true;
        }
    }
}

fn remove_any(path: &Path, is_dir: bool) -> io::Result<()> {
    if is_dir { fs::remove_dir_all(path) } else { fs::remove_file(path) }
}

/// Moves what is in source into target, folder by folder. Where both have a
/// file of the same name: an identical one is dropped, and otherwise the
/// newer one stays under the name; the other is kept beside it when
/// keep_both (the user's own folders), and goes when not.
pub fn merge_into(source: &Path, target: &Path, keep_both: bool) -> io::Result<()> {
    fs::create_dir_all(target)?;
    let mut entries: Vec<fs::DirEntry> = fs::read_dir(source)?.filter_map(|e| e.ok()).collect();
    entries.sort_by_key(|e| e.file_name());
    for entry in entries {
        let src = entry.path();
        let dst = target.join(entry.file_name());
        let kind = entry.file_type()?;
        let (src_dir, src_link) = (kind.is_dir(), kind.is_symlink());
        if keep_both && hollow(&src) {
            // A layer fills a new profile with empty folders (Documents gets
            // Downloads, Music, Pictures…). Nothing of the user's: not
            // brought into their folders.
            remove_any(&src, src_dir)?;
        } else if !util::lexists(&dst) {
            util::move_path(&src, &dst)?;
        } else if src_dir && dst.is_dir() && !util::is_link(&dst) {
            merge_into(&src, &dst, keep_both)?;
        } else if src_dir && dst.is_dir() {
            // A link in the target stands for the folder (Temp inside Local).
            merge_into(&src, &util::realpath(&dst), keep_both)?;
        } else if src_link || src_dir {
            remove_any(&src, src_dir)?;
        } else {
            let same = dst.is_file() && same_contents(&src, &dst);
            if same {
                fs::remove_file(&src)?;
            } else if keep_both {
                util::move_path(&src, &unique(&dst))?;
            } else if fs::metadata(&src)?.mtime_nsec_total() >= fs::symlink_metadata(&dst)?.mtime_nsec_total() {
                fs::rename(&src, &dst)?;
            } else {
                fs::remove_file(&src)?;
            }
        }
    }
    fs::remove_dir(source)
}

trait MtimeTotal {
    fn mtime_nsec_total(&self) -> i128;
}

impl MtimeTotal for fs::Metadata {
    fn mtime_nsec_total(&self) -> i128 {
        self.mtime() as i128 * 1_000_000_000 + self.mtime_nsec() as i128
    }
}

/// A folder with no file anywhere in it, or a link (the profile's own
/// shortcuts to its folders, as My Documents is).
fn hollow(path: &Path) -> bool {
    if util::is_link(path) {
        return true;
    }
    if !path.is_dir() {
        return false;
    }
    let mut stack = vec![path.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        for e in rd.filter_map(|e| e.ok()) {
            match e.file_type() {
                Ok(t) if t.is_dir() => stack.push(e.path()),
                Ok(_) => return false,
                Err(_) => {}
            }
        }
    }
    true
}

fn same_place(link: &Path, target: &Path) -> bool {
    util::is_link(link) && util::realpath(link) == util::realpath(target)
}

/// Makes every one of Windows' folders the link it should be. A folder a
/// layer made (a new prefix) or put back (an update) is emptied into its
/// real home first. Does nothing where the link is already right; returns
/// the links it had to make.
pub fn ensure_links(cfg: &Config) -> io::Result<Vec<String>> {
    let mut made = Vec::new();
    let users = cfg.drive_c().join("users");
    if !cfg.drive_c().is_dir() {
        return Ok(made);
    }
    // One profile for every layer: Proton's is steamuser, Wine's the login name.
    let login = users.join(&cfg.login);
    if cfg.login != PROFILE {
        if login.is_dir() && !util::is_link(&login) {
            if cfg.profile().is_dir() {
                merge_into(&login, &cfg.profile(), false)?;
            } else {
                fs::rename(&login, cfg.profile())?;
            }
        }
        fs::create_dir_all(cfg.profile())?;
        if !util::is_link(&login) {
            symlink(PROFILE, &login)?;
            made.push(util::pstr(&login));
        }
    }

    let own: Vec<PathBuf> = USERS_OWN.iter().map(|k| cfg.folder(k)).collect();
    for (link, target) in cfg.links() {
        if same_place(&link, &target) {
            continue;
        }
        let mine = own.contains(&target);
        let games = util::file_name(&link) == "My Games";
        if games && link.is_dir() && !util::is_link(&link) && fs::read_dir(&link).map(|mut d| d.next().is_some()).unwrap_or(false) {
            // Already a folder of the user's in Documents: theirs, left as it is.
            continue;
        }
        fs::create_dir_all(&target)?;
        if util::is_link(&link) || link.is_file() {
            fs::remove_file(&link)?;
        } else if link.is_dir() {
            merge_into(&link, &target, mine)?;
        }
        if let Some(parent) = link.parent() {
            fs::create_dir_all(parent)?;
        }
        symlink(&target, &link)?;
        made.push(util::pstr(&link));
    }
    hide_windows_own(cfg);
    Ok(made)
}

/// What Windows itself keeps in Program Files. In the Programs folder they'd
/// sit among the programs you installed, so Files is told not to show them.
pub const WINDOWS_OWN: [&str; 6] = ["Common Files", "Internet Explorer", "Windows Media Player", "Windows NT", "Steam", "desktop.ini"];

/// A .hidden file (which Files reads) in each Programs folder that has none
/// yet; one that is there is the user's to keep.
pub fn hide_windows_own(cfg: &Config) {
    let programs = cfg.folder("programs");
    if programs.as_os_str().is_empty() || cfg.inside() {
        return;
    }
    for folder in [programs.clone(), programs.join("x86")] {
        let hidden = folder.join(".hidden");
        if folder.is_dir() && !hidden.exists() {
            let _ = fs::write(&hidden, WINDOWS_OWN.iter().map(|n| format!("{n}\n")).collect::<String>());
        }
    }
}

pub fn links_right(cfg: &Config) -> bool {
    cfg.links().iter().all(|(link, target)| same_place(link, target) || util::file_name(link) == "My Games")
}

// ---------- Paths, Windows' and ours ----------

/// The same file, reached through the prefix when it is in one of the
/// linked folders: handed that path, Wine shows the program its place under
/// C: rather than under Z:, the whole disk.
pub fn through_prefix(cfg: &Config, path: &Path) -> String {
    let real = util::real(path);
    let mut best: Option<(PathBuf, String)> = None;
    for (link, target) in cfg.links() {
        let t = util::real(&target);
        if (real == t || real.starts_with(&format!("{t}/"))) && best.as_ref().map(|b| t.len() > b.1.len()).unwrap_or(true) {
            best = Some((link, t));
        }
    }
    match best {
        Some((link, t)) => format!("{}{}", util::pstr(link), &real[t.len()..]),
        None => util::pstr(path),
    }
}

/// A path as Windows names it: under C: when it is in the prefix or a
/// linked folder, under Z: (the whole disk) otherwise.
pub fn to_windows(cfg: &Config, path: &Path) -> String {
    to_windows_as(cfg, path, PROFILE)
}

pub fn to_windows_as(cfg: &Config, path: &Path, user: &str) -> String {
    let p = through_prefix(cfg, path);
    let c = util::pstr(cfg.drive_c());
    if p == c || p.starts_with(&format!("{c}/")) {
        let mut rest = p[c.len()..].replace('/', "\\");
        let profile = format!("\\users\\{PROFILE}");
        if user != PROFILE && rest.to_lowercase().starts_with(&profile.to_lowercase()) {
            rest = format!("\\users\\{user}{}", &rest[profile.len()..]);
        }
        return format!("C:{}", if rest.is_empty() { "\\".into() } else { rest });
    }
    format!("Z:{}", util::pstr(util::abspath(&p)).replace('/', "\\"))
}

/// Follows path parts from base without minding case, as Windows doesn't.
pub fn descend(base: &Path, parts: &[&str]) -> PathBuf {
    let mut current = base.to_path_buf();
    for part in parts {
        if part.is_empty() || *part == "." {
            continue;
        }
        let exact = current.join(part);
        if util::lexists(&exact) {
            current = exact;
            continue;
        }
        let lowered = part.to_lowercase();
        let matched = fs::read_dir(&current)
            .ok()
            .and_then(|rd| {
                rd.filter_map(|e| e.ok())
                    .map(|e| e.file_name().to_string_lossy().into_owned())
                    .find(|n| n.to_lowercase() == lowered)
            });
        current = current.join(matched.unwrap_or_else(|| part.to_string()));
    }
    current
}

pub fn variable(name: &str) -> Option<String> {
    let p = PROFILE;
    Some(match name {
        "systemroot" | "windir" => "C:\\windows".into(),
        "systemdrive" | "homedrive" => "C:".into(),
        "programfiles" | "programw6432" => "C:\\Program Files".into(),
        "programfiles(x86)" => "C:\\Program Files (x86)".into(),
        "programdata" | "allusersprofile" => "C:\\ProgramData".into(),
        "public" => "C:\\users\\Public".into(),
        "commonprogramfiles" => "C:\\Program Files\\Common Files".into(),
        "userprofile" => format!("C:\\users\\{p}"),
        "homepath" => format!("\\users\\{p}"),
        "appdata" => format!("C:\\users\\{p}\\AppData\\Roaming"),
        "localappdata" => format!("C:\\users\\{p}\\AppData\\Local"),
        "temp" => format!("C:\\users\\{p}\\AppData\\Local\\Temp"),
        _ => return None,
    })
}

/// %ProgramFiles% and the like, as Windows has them; others stay.
pub fn expand(text: &str) -> String {
    let re = Regex::new(r"%([^%]+)%").unwrap();
    re.replace_all(text, |m: &regex::Captures| variable(&m[1].to_lowercase()).unwrap_or_else(|| m[0].to_string()))
        .into_owned()
}

/// Where a Windows path really is, through the prefix's drives.
pub fn to_unix(cfg: &Config, windows_path: &str) -> Option<PathBuf> {
    let text = expand(&util::strip_chars(windows_path.trim(), "\"").replace('/', "\\"));
    let chars: Vec<char> = text.chars().collect();
    if chars.get(1) != Some(&':') {
        return None;
    }
    let drive = chars[0].to_lowercase().to_string();
    let rest: String = chars[2..].iter().collect();
    let parts: Vec<&str> = rest.split('\\').collect();
    if drive == "c" {
        return Some(descend(&cfg.drive_c(), &parts));
    }
    let device = cfg.prefix.join("dosdevices").join(format!("{drive}:"));
    if util::is_link(&device) || device.exists() {
        return Some(descend(&util::realpath(&device), &parts));
    }
    if drive == "z" { Some(descend(Path::new("/"), &parts)) } else { None }
}

// ---------- Who is using it ----------

/// The socket of the wineserver that serves this prefix, if one runs: Wine
/// names it after the prefix folder's device and inode.
pub fn server_socket(cfg: &Config) -> Option<PathBuf> {
    let st = fs::metadata(&cfg.prefix).ok()?;
    Some(PathBuf::from(format!("/tmp/.wine-{}/server-{:x}-{:x}/socket", util::uid(), st.dev(), st.ino())))
}

pub fn server_alive(cfg: &Config) -> bool {
    let Some(path) = server_socket(cfg) else { return false };
    if !path.exists() {
        return false;
    }
    UnixStream::connect(&path).is_ok()
}

/// Waits for the prefix to fall quiet: the wineserver exits a few seconds
/// after the last Windows process, and writes the registry as it goes.
pub fn wait_for_server_exit(cfg: &Config, timeout: f64) -> bool {
    let deadline = Instant::now() + Duration::from_secs_f64(timeout);
    while server_alive(cfg) {
        if Instant::now() > deadline {
            return false;
        }
        util::sleep(0.2);
    }
    true
}

/// What Wine and Proton keep running beside programs. Anything else counts
/// as a program, Windows' own tools too: msiexec may be in the middle of an
/// install.
pub const BACKGROUND: [&str; 10] = [
    "services.exe", "winedevice.exe", "plugplay.exe", "svchost.exe", "lsass.exe", "rpcss.exe", "tabtip.exe", "conhost.exe",
    "winemenubuilder.exe", "steam.exe",
];

/// (pid, its command line) of every process that has this prefix.
pub fn in_prefix(cfg: &Config) -> Vec<(i64, Vec<String>)> {
    let want = util::realpath(&cfg.prefix);
    let mut found = Vec::new();
    for name in util::list_dir("/proc").unwrap_or_default() {
        let Ok(pid) = name.parse::<i64>() else { continue };
        let Ok(env) = fs::read(format!("/proc/{pid}/environ")) else { continue };
        let Ok(cmdline) = fs::read(format!("/proc/{pid}/cmdline")) else { continue };
        let argv = split_cmdline(&cmdline);
        let prefix = env.split(|b| *b == 0).find_map(|v| v.strip_prefix(b"WINEPREFIX=").map(util::lossy));
        if let Some(p) = prefix {
            if !p.is_empty() && util::realpath(&p) == want {
                found.push((pid, argv));
            }
        }
    }
    found.sort_by_key(|f| f.0);
    found
}

/// A /proc cmdline as its arguments.
pub fn split_cmdline(raw: &[u8]) -> Vec<String> {
    let trimmed = {
        let mut end = raw.len();
        while end > 0 && raw[end - 1] == 0 {
            end -= 1;
        }
        &raw[..end]
    };
    trimmed.split(|b| *b == 0).map(util::lossy).collect()
}

/// Whether a Windows process is one of the layer's own helpers.
pub fn is_background(argv: &[String]) -> bool {
    let exe = argv.first().map(|a| a.to_lowercase().replace('/', "\\")).unwrap_or_default();
    let (folder, name) = match exe.rfind('\\') {
        Some(i) => (&exe[..i], &exe[i + 1..]),
        None => ("", exe.as_str()),
    };
    if name == "start.exe" || name == "xalia.exe" {
        return true;
    }
    if !folder.is_empty() && !folder.starts_with("c:\\windows") {
        return false;
    }
    // The desktop every session has; without /desktop it is a window of files.
    BACKGROUND.contains(&name) || (name == "explorer.exe" && argv.len() == 2 && argv[1] == "/desktop")
}

/// A Windows program running in the prefix.
#[derive(Debug, Clone, PartialEq)]
pub struct Process {
    pub pid: i64,
    pub exe: String,
}

/// The Windows programs running in the prefix; every process that has the
/// prefix, the layer's own too, when everything.
pub fn processes(cfg: &Config, everything: bool) -> Vec<Process> {
    in_prefix(cfg)
        .into_iter()
        .filter(|(_, argv)| {
            let first = argv.first().cloned().unwrap_or_default();
            let windows = first.get(1..3) == Some(":\\") || first.to_lowercase().ends_with(".exe");
            everything || (windows && !is_background(argv))
        })
        .map(|(pid, argv)| Process { pid, exe: argv.first().cloned().unwrap_or_default() })
        .collect()
}

/// The names of what is open in the prefix, each once. Winetricks counts,
/// though between its steps no Windows program runs.
pub fn open_programs(cfg: &Config) -> Vec<String> {
    let mut names: Vec<String> =
        processes(cfg, false).iter().map(|p| p.exe.replace('/', "\\").rsplit('\\').next().unwrap_or("").to_string()).collect();
    if in_prefix(cfg).iter().any(|(_, argv)| argv.iter().take(3).any(|a| util::file_name(a) == "winetricks")) {
        names.push("winetricks".into());
    }
    let mut seen = Vec::new();
    for n in names {
        if !seen.contains(&n) {
            seen.push(n);
        }
    }
    seen
}

/// The build whose wineserver serves the prefix now. Only programs of that
/// build can join it.
#[derive(Debug, Clone, PartialEq)]
pub struct Live {
    pub server: String,
    pub root: String,
    pub name: String,
    /// Its files were removed, or others put in their place, since it started.
    pub replaced: bool,
    pub here: bool,
}

impl Live {
    pub fn new(server: &str, replaced: bool) -> Live {
        let server = util::real(server);
        let home = Path::new(&server).parent().and_then(Path::parent).unwrap_or(Path::new("/")).to_path_buf();
        // A Proton's is in files/bin (dist/bin in older ones); Wine's is in bin.
        let home_name = util::file_name(&home);
        let parent = home.parent().unwrap_or(Path::new("/")).to_path_buf();
        let proton = (home_name == "files" || home_name == "dist") && (layers::is_proton(&parent) || !Path::new(&server).is_file());
        let root = if proton { util::pstr(&parent) } else { String::new() };
        let name = if root.is_empty() { "Wine".to_string() } else { util::file_name(&root) };
        let here = !replaced && Path::new(&server).is_file() && (root.is_empty() || layers::is_proton(&root));
        Live { server, root, name, replaced, here }
    }

    /// The layer that runs programs with this very build.
    pub fn as_layer(&self, layer: &str) -> Resolved {
        if !self.root.is_empty() {
            return layers::proton_at(layer, &self.root, vec![]);
        }
        let wine = util::pstr(Path::new(&self.server).parent().unwrap_or(Path::new("/")).join("wine"));
        Resolved { name: self.name.clone(), path: wine.clone(), wine: Some(wine), ..Resolved::new(layer, "wine") }
    }
}

/// The build that serves the prefix, from the wineserver itself: what the
/// marker says can be wrong. None when there is none to be found.
pub fn live_build(cfg: &Config) -> Option<Live> {
    for (pid, argv) in in_prefix(cfg) {
        // With -w or -k it isn't serving but waiting for, or stopping, the one that is.
        let first = argv.first().cloned().unwrap_or_default();
        if util::file_name(&first) != "wineserver"
            || argv[1..].iter().any(|a| ["-w", "-k", "--wait", "--kill"].iter().any(|p| a.starts_with(p)))
        {
            continue;
        }
        let exe = fs::read_link(format!("/proc/{pid}/exe")).map(util::pstr).unwrap_or_default();
        let replaced = exe.ends_with(" (deleted)");
        let path = if first.starts_with('/') { first.clone() } else { exe.trim_end_matches(" (deleted)").to_string() };
        if !path.is_empty() {
            return Some(Live::new(&path, replaced));
        }
    }
    None
}

/// Whether programs of this layer can join the wineserver that runs.
pub fn serves(cfg: &Config, live: &Live, resolved: &Resolved) -> bool {
    let Some(server) = resolved.wineserver() else { return false };
    if util::real(&server) != live.server {
        return false;
    }
    let build = resolved.build();
    !live.replaced || (!build.is_empty() && util::s(&marker(cfg), "build") == build)
}

/// Stops every Windows program in the prefix.
pub fn kill(cfg: &Config, resolved: Option<&Resolved>) -> bool {
    let live = live_build(cfg);
    let server = match &live {
        Some(l) if l.here => Some(l.server.clone()),
        _ => resolved.and_then(|r| r.wineserver()),
    };
    if let Some(server) = server {
        if server_alive(cfg) {
            let mut env = cfg.env.clone();
            env.insert("WINEPREFIX".into(), util::pstr(&cfg.prefix));
            let mut cmd = util::command(&server, &["-k".into()], &env);
            cmd.stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
            let _ = util::run_capture(cmd, Some(30.0));
        }
    }
    if wait_for_server_exit(cfg, 5.0) {
        return true;
    }
    // A layer that is gone, or a wineserver that won't listen: by hand.
    for sig in [libc::SIGTERM, libc::SIGKILL] {
        for p in processes(cfg, true) {
            let _ = util::kill(p.pid, sig);
        }
        if wait_for_server_exit(cfg, 5.0) {
            return true;
        }
    }
    !server_alive(cfg)
}

// ---------- Which layer used it last ----------

pub fn marker(cfg: &Config) -> Json {
    read_obj(cfg.prefix.join(MARKER))
}

/// Whether the prefix was last used by another layer, version or build.
pub fn layer_changed(mark: &Json, resolved: &Resolved) -> bool {
    if !util::truthy(mark) {
        return false;
    }
    let differs = |key: &str, have: &str| match mark.get(key) {
        Some(Json::String(s)) => s != have,
        _ => true,
    };
    if differs("layer", &resolved.layer) || differs("name", &resolved.name) {
        return true;
    }
    let build = resolved.build();
    let had = util::s(mark, "build");
    !had.is_empty() && !build.is_empty() && had != build
}

/// Notes which layer used the prefix last; what else was noted in it (the
/// Windows version set) stays unless given anew.
pub fn write_marker(cfg: &Config, resolved: &Resolved, more: &[(&str, Json)]) -> io::Result<()> {
    let old = marker(cfg);
    let mut out = util::Obj::new();
    if let Some(v) = old.get("windowsVersion") {
        out.insert("windowsVersion".into(), v.clone());
    }
    out.insert("layer".into(), json!(resolved.layer));
    out.insert("kind".into(), json!(resolved.kind));
    out.insert("name".into(), json!(resolved.name));
    out.insert("build".into(), json!(resolved.build()));
    out.insert("version".into(), json!(util::py_str(&cfg.get("version", json!("latest")))));
    out.insert("used".into(), json!(util::now_secs()));
    for (k, v) in more {
        out.insert(k.to_string(), v.clone());
    }
    util::write_json(cfg.prefix.join(MARKER), &Json::Object(out))
}

// ---------- Scale ----------

fn hyprctl(cfg: &Config, args: &[&str]) -> Option<Json> {
    let mut a: Vec<String> = args.iter().map(|s| s.to_string()).collect();
    a.push("-j".into());
    let cmd = util::command("hyprctl", &a, &cfg.env);
    let (_, out, _) = util::run_capture(cmd, Some(3.0)).ok()?;
    serde_json::from_str(&out).ok()
}

/// How much larger Windows programs should draw. X11 programs get real
/// pixels when Hyprland runs XWayland unscaled, so they draw at the
/// monitor's scale themselves; when XWayland is scaled Hyprland enlarges
/// them and they stay at 1.
pub fn display_scale(cfg: &Config) -> f64 {
    let setting = cfg.env.get("OWL_COMPAT_SCALE").filter(|v| !v.is_empty()).map(|v| Json::String(v.clone()))
        .unwrap_or_else(|| cfg.get("scale", json!("auto")));
    let parsed = match &setting {
        Json::Number(n) => n.as_f64(),
        Json::String(s) => s.trim().parse::<f64>().ok().filter(|f| !f.is_nan()),
        Json::Bool(b) => Some(*b as i64 as f64),
        _ => None,
    };
    if let Some(f) = parsed {
        return f.clamp(0.5, 5.0);
    }
    let option = hyprctl(cfg, &["getoption", "xwayland:force_zero_scaling"]).unwrap_or(Json::Null);
    if !(option.get("bool").map(util::truthy).unwrap_or(false) || option.get("int").map(util::truthy).unwrap_or(false)) {
        return 1.0;
    }
    let monitors = match hyprctl(cfg, &["monitors"]) {
        Some(Json::Array(a)) => a,
        _ => vec![],
    };
    let focused = monitors.iter().find(|m| m.get("focused").map(util::truthy).unwrap_or(false)).or(monitors.first());
    focused.and_then(|m| m.get("scale")).and_then(Json::as_f64).unwrap_or(1.0)
}

/// Windows' DPI for a scale: 96 is 100%.
pub fn log_pixels(scale: f64) -> i64 {
    util::round_half_even(96.0 * scale)
}

pub fn current_log_pixels(cfg: &Config) -> Option<i64> {
    match registry::get_value(&cfg.prefix.join("user.reg"), r"Control Panel\Desktop", "LogPixels") {
        Some(registry::Value::Dword(n)) => Some(n),
        _ => None,
    }
}

/// Writes the DPI into the registry file; for when no wineserver runs.
pub fn set_log_pixels(cfg: &Config, dpi: i64) -> io::Result<()> {
    let user = cfg.prefix.join("user.reg");
    registry::set_values(&user, r"Control Panel\Desktop", &[("LogPixels", Write::Dword(dpi))])?;
    // Where Wine's own programs and older ones look.
    registry::set_values(&user, r"Software\Wine\Fonts", &[("LogPixels", Write::Dword(dpi))])
}

// ---------- Light or dark ----------

pub const PERSONALIZE: &str = r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";

/// "light" or "dark" for Windows programs: compatibility.theme when it says
/// which, otherwise the desktop's (Omarchy's theme sets GNOME's
/// color-scheme); None when nothing says.
pub fn theme_mode(cfg: &Config) -> Option<String> {
    let setting = cfg.env.get("OWL_COMPAT_THEME").filter(|v| !v.is_empty()).cloned().unwrap_or_else(|| cfg.text("theme", "auto"));
    if setting == "light" || setting == "dark" {
        return Some(setting);
    }
    let cmd = util::command(
        "gsettings",
        &["get".into(), "org.gnome.desktop.interface".into(), "color-scheme".into()],
        &cfg.env,
    );
    let (_, out, _) = util::run_capture(cmd, Some(3.0)).ok()?;
    match util::strip_chars(out.trim(), "'") {
        "prefer-dark" => Some("dark".into()),
        "prefer-light" => Some("light".into()),
        _ => None,
    }
}

/// What Windows programs read to choose their colors (WinSCP among them).
pub fn light_values(mode: &str) -> Vec<(&'static str, i64)> {
    let light = if mode == "light" { 1 } else { 0 };
    vec![("AppsUseLightTheme", light), ("SystemUsesLightTheme", light)]
}

pub fn current_theme(cfg: &Config) -> Option<String> {
    registry::get_value(&cfg.prefix.join("user.reg"), PERSONALIZE, "AppsUseLightTheme")
        .map(|v| if v.truthy() { "light".into() } else { "dark".into() })
}

/// Writes the mode into the registry file; for when no wineserver runs.
pub fn set_theme(cfg: &Config, mode: &str) -> io::Result<()> {
    let values: Vec<(&str, Write)> = light_values(mode).into_iter().map(|(n, v)| (n, Write::Dword(v))).collect();
    registry::set_values(&cfg.prefix.join("user.reg"), PERSONALIZE, &values)
}

// ---------- Sizes ----------

/// Bytes under a folder (or of a file), links not followed. The folders at
/// the top are walked side by side: the time goes to waiting on the disk.
pub fn size_of(path: &Path) -> u64 {
    let Ok(st) = fs::symlink_metadata(path) else { return 0 };
    if !st.is_dir() {
        return st.len();
    }
    let mut total = 0;
    let mut dirs = Vec::new();
    let Ok(rd) = fs::read_dir(path) else { return 0 };
    for e in rd.filter_map(|e| e.ok()) {
        let Ok(t) = e.file_type() else { continue };
        if t.is_dir() {
            dirs.push(e.path());
        } else if let Ok(m) = e.metadata() {
            total += m.len();
        }
    }
    let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1).min(8).min(dirs.len());
    if threads <= 1 {
        return total + dirs.iter().map(|d| walk_size(d)).sum::<u64>();
    }
    let dirs = &dirs;
    total
        + std::thread::scope(|s| {
            let workers: Vec<_> = (0..threads)
                .map(|t| s.spawn(move || dirs.iter().skip(t).step_by(threads).map(|d| walk_size(d)).sum::<u64>()))
                .collect();
            workers.into_iter().map(|w| w.join().unwrap_or(0)).sum::<u64>()
        })
}

/// Sizes of several folders at once.
pub fn sizes_of(paths: &[PathBuf]) -> Vec<u64> {
    std::thread::scope(|s| {
        let workers: Vec<_> = paths.iter().map(|p| s.spawn(move || size_of(p))).collect();
        workers.into_iter().map(|w| w.join().unwrap_or(0)).collect()
    })
}

fn walk_size(dir: &Path) -> u64 {
    let mut total = 0;
    let mut stack = vec![dir.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        for e in rd.filter_map(|e| e.ok()) {
            let Ok(t) = e.file_type() else { continue };
            if t.is_dir() {
                stack.push(e.path());
            } else if let Ok(m) = e.metadata() {
                total += m.len();
            }
        }
    }
    total
}

// ---------- Snapshots ----------

/// The snapshots there are, newest first.
pub fn snapshots(cfg: &Config) -> Vec<Json> {
    let mut found: Vec<Json> = Vec::new();
    for name in util::list_dir(&cfg.snapshots).unwrap_or_default() {
        let folder = cfg.snapshots.join(&name);
        if let Some(meta) = util::read_json(folder.join("snapshot.json")) {
            if util::truthy(&meta) && folder.join("windows").is_dir() {
                found.push(meta);
            }
        }
    }
    found.sort_by(|a, b| {
        let key = |m: &Json| (util::num(m, "made"), util::num(m, "date"), util::s(m, "id"));
        let (ka, kb) = (key(a), key(b));
        kb.0.partial_cmp(&ka.0)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then(kb.1.partial_cmp(&ka.1).unwrap_or(std::cmp::Ordering::Equal))
            .then(kb.2.cmp(&ka.2))
    });
    found
}

fn copy_tree(from: &Path, to: &Path) -> io::Result<()> {
    let mut cmd = Command::new("cp");
    cmd.args(["-a", "--reflink=auto"]).arg(from).arg(to);
    let (code, _, err) = util::run_capture(cmd, None)?;
    if code != 0 {
        let err = err.trim();
        return Err(io::Error::other(if err.is_empty() { "the copy failed".to_string() } else { err.to_string() }));
    }
    Ok(())
}

/// A copy of the prefix as it is now. On btrfs the copy shares its data
/// with the original, so it takes a moment and next to no room. Returns its
/// description, or None when there is no prefix to copy.
pub fn snapshot(cfg: &Config, label: &str, automatic: bool) -> io::Result<Option<Json>> {
    if !exists(cfg) {
        return Ok(None);
    }
    let stamp = util::strftime("%Y%m%d-%H%M%S", util::now_secs());
    let (mut identity, mut n) = (stamp.clone(), 1);
    while cfg.snapshots.join(&identity).exists() {
        n += 1;
        identity = format!("{stamp}-{n}");
    }
    let folder = cfg.snapshots.join(&identity);
    fs::create_dir_all(&folder)?;
    if let Err(e) = copy_tree(&cfg.prefix, &folder.join("windows")) {
        util::rmtree(&folder);
        return Err(e);
    }
    let mark = marker(cfg);
    let meta = json!({
        "id": identity, "label": label, "date": util::now_secs(), "made": util::now_ns() as i64,
        "automatic": automatic, "layer": util::s(&mark, "layer"), "version": util::s(&mark, "name"),
        "size": size_of(&folder.join("windows")),
    });
    util::write_json(folder.join("snapshot.json"), &meta)?;
    if automatic {
        prune(cfg);
    }
    Ok(Some(meta))
}

/// Keeps the newest compatibility.snapshots of the automatic ones; the ones
/// taken by hand stay until removed.
pub fn prune(cfg: &Config) {
    let keep = cfg.int("snapshots", 3).max(0) as usize;
    let automatic: Vec<Json> =
        snapshots(cfg).into_iter().filter(|m| m.get("automatic").map(util::truthy).unwrap_or(false)).collect();
    for meta in automatic.iter().skip(keep) {
        util::rmtree(cfg.snapshots.join(util::s(meta, "id")));
    }
}

/// Puts a snapshot back as the prefix. What programs wrote to the linked
/// folders since is not undone: those are outside the prefix.
pub fn restore(cfg: &Config, identity: &str) -> util::Result<()> {
    let folder = cfg.snapshots.join(identity).join("windows");
    if identity.is_empty() || identity.contains('/') || !folder.is_dir() {
        return Err(util::Error::Os(format!("There is no snapshot {identity}.")));
    }
    let aside = util::with_suffix_name(&cfg.prefix, ".replaced");
    util::rmtree(&aside);
    if util::lexists(&cfg.prefix) {
        fs::rename(&cfg.prefix, &aside)?;
    }
    if let Err(e) = copy_tree(&folder, &cfg.prefix) {
        util::rmtree(&cfg.prefix);
        if aside.exists() {
            let _ = fs::rename(&aside, &cfg.prefix);
        }
        return Err(e.into());
    }
    util::rmtree(&aside);
    ensure_links(cfg)?;
    Ok(())
}

pub fn remove(cfg: &Config) {
    util::rmtree(&cfg.prefix);
}
