//! Runs a Windows file in place under the chosen layer, in the one prefix,
//! and keeps the record of what the run created.
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write as _};
use std::os::unix::fs::FileTypeExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};

use regex::Regex;

use crate::config::{self, Config};
use crate::layers::{self, Resolved, System};
use crate::pe::{self, Info};
use crate::registry::Entry;
use crate::util::{self, json, Error, Json, Lock, Obj, Result};
use crate::{anticheat, dxc, folders, gog, journal, lnk, prefix, refused, registry, shortcuts, steam, versions, vulkan};

/// compatibility.windowsVersion, as winecfg names them.
pub const WINDOWS_VERSIONS: [&str; 4] = ["win11", "win10", "win81", "win7"];
pub const TOOLS: [&str; 8] = ["winecfg", "regedit", "control", "uninstaller", "taskmgr", "explorer", "winetricks", "cmd"];
pub const LOGS_KEPT: usize = 60;
pub const QUIET_WAIT: f64 = 45.0;
/// A run this new may not have started its program yet.
pub const STARTING: f64 = 120.0;
/// A program that fails this soon didn't run; later, an exit code is its own
/// affair (many games leave one).
pub const FAILED_SOON: f64 = 20.0;

fn installer_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r"(?i)(setup|install|update|upgrade)").unwrap())
}

/// Uninstall entries an installer adds for what it brings along, not for
/// the program itself.
fn supporting_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| {
        Regex::new(r"(?i)(redistributable|runtime|directx|\.net framework|visual c\+\+|vcredist|physx|xna framework|openal)").unwrap()
    })
}

pub fn say(text: &str) {
    util::say(text)
}

/// A desktop notification, with Open log when there is one.
pub fn notify(cfg: &Config, title: &str, body: &str, log: Option<&Path>, urgent: bool) {
    if cfg.env.get("OWL_COMPAT_NOTIFY").map(String::as_str) == Some("0") || util::which("notify-send", None).is_none() {
        return;
    }
    let args: Vec<String> = match log {
        // notify-send waits for the click, so it is left behind to do so.
        Some(log) => vec![
            "sh".into(),
            "-c".into(),
            r#"a=$(notify-send -a "Windows programs" -u critical -A "open=Open log" -- "$1" "$2"); [ "$a" = open ] && xdg-open "$3""#
                .into(),
            "sh".into(),
            title.into(),
            body.into(),
            util::pstr(log),
        ],
        None => vec![
            "notify-send".into(),
            "-a".into(),
            "Windows programs".into(),
            "-u".into(),
            if urgent { "critical" } else { "normal" }.into(),
            "--".into(),
            title.into(),
            body.into(),
        ],
    };
    let cmd = util::command(&args[0], &args[1..], &cfg.env);
    let _ = util::detach(cmd);
}

/// One runner at a time through the steps that reshape the prefix.
pub fn locked(cfg: &Config) -> io::Result<Lock> {
    fs::create_dir_all(&cfg.state)?;
    Lock::exclusive(cfg.state.join("lock"))
}

// ---------- Runs in progress ----------

/// The runs under way, forgetting those whose runner is gone.
pub fn active_runs(cfg: &Config, but: Option<u32>) -> Vec<Json> {
    let folder = cfg.state.join("active");
    let mut found = Vec::new();
    for name in util::list_dir(&folder).unwrap_or_default() {
        let run = util::read_json(folder.join(&name)).unwrap_or(Json::Null);
        let pid = run.get("pid").and_then(Json::as_i64).unwrap_or(0);
        if pid == 0 || !util::pid_alive(pid) {
            let _ = fs::remove_file(folder.join(&name));
            continue;
        }
        if Some(pid as u32) != but {
            found.push(run);
        }
    }
    found
}

/// Other runs whose program may not be there to see yet. Older ones prove
/// nothing: a runner stays until the whole prefix is quiet, long after its
/// own program was closed.
pub fn starting_runs(cfg: &Config) -> Vec<Json> {
    active_runs(cfg, Some(util::getpid())).into_iter().filter(|r| util::now() - util::num(r, "started") < STARTING).collect()
}

pub fn in_use(cfg: &Config) -> bool {
    prefix::server_alive(cfg) || !active_runs(cfg, Some(util::getpid())).is_empty()
}

// ---------- What to run ----------

/// What to start. opens is something for the Linux desktop instead: a
/// folder or a web address a shortcut points at.
#[derive(Debug, Clone, PartialEq)]
pub struct Launch {
    pub args: Vec<String>,
    pub cwd: String,
    pub target: Option<String>,
    pub tracked: bool,
    pub title: String,
    pub opens: String,
}

impl Launch {
    pub fn new(args: Vec<String>, cwd: &str, target: Option<String>, tracked: bool, title: &str, opens: &str) -> Launch {
        let title = if !title.is_empty() {
            title.to_string()
        } else if let Some(t) = &target {
            util::file_name(t)
        } else {
            args.first().cloned().unwrap_or_default()
        };
        Launch { args, cwd: cwd.to_string(), target, tracked, title, opens: opens.to_string() }
    }
}

pub const SCRIPTS: [&str; 2] = [".vbs", ".js"];
const STORE_PACKAGE: &str =
    "is a Microsoft Store package, which only Windows can install. Look for an .exe or .msi of the same program.";
const PART: &str = "is a part of a program, not one to run. Open the .exe beside it.";

/// Files Windows runs and nothing here can, and what to do instead.
pub fn refused_kind(kind: &str) -> Option<&'static str> {
    Some(match kind {
        ".ps1" | ".psm1" | ".psd1" => "is a PowerShell script, and PowerShell doesn't work under Wine or Proton: it ends at once without running anything. Many scripts run under PowerShell for Linux (pwsh).",
        ".msix" | ".msixbundle" | ".appx" | ".appxbundle" | ".appinstaller" => STORE_PACKAGE,
        ".dll" | ".sys" | ".ocx" | ".drv" => PART,
        ".mst" => "changes how an .msi installs. Run the .msi with TRANSFORMS=<this file>.",
        ".inf" => "installs a driver or a part of Windows, which Wine and Proton have no use for.",
        ".msu" => "is an update for Windows itself; there is nothing here for it to update.",
        ".msc" => "is a page of Windows' management console, which Wine and Proton don't have.",
        ".hta" => "is a program made of a web page, which Wine and Proton can't run.",
        ".application" | ".appref-ms" => "installs from the web with ClickOnce, which Wine and Proton don't have. Look for an ordinary installer.",
        ".vbe" | ".jse" | ".wsf" | ".wsh" => "is a kind of script that Wine and Proton can't run.",
        ".jar" => "is a Java program. Run it with Java on Linux: java -jar <file>",
        _ => return None,
    })
}

/// An argument as a Windows program understands it. A file or folder named
/// as Linux names it becomes its Windows path: many programs take a leading
/// / for a switch. Anything else stays as typed, and so does a single word
/// after a slash (/S, /home), which is far more often a switch. A file named
/// from where the command was typed is found there, as the program starts
/// in a folder of its own.
pub fn windows_argument(cfg: &Config, text: &str, folder: &str) -> String {
    if !cfg.flag("pathArguments", true) {
        return text.to_string();
    }
    let mut text = text.to_string();
    if let Some(rest) = text.strip_prefix("file://") {
        // The path of the URL: what follows the host.
        let path = match rest.find('/') {
            Some(i) => &rest[i..],
            None => "",
        };
        let path = path.split(['?', '#']).next().unwrap_or("");
        text = util::unquote(path);
    }
    if text.starts_with('/') {
        return if text.trim_end_matches('/').matches('/').count() > 1 && util::exists(&text) {
            prefix::to_windows(cfg, Path::new(&text))
        } else {
            text
        };
    }
    if !folder.is_empty()
        && !text.starts_with('-')
        && text.contains(['.', '/'])
        && Path::new(&text).is_file()
        && util::real(&text) != util::real(Path::new(folder).join(&text))
    {
        return prefix::to_windows(cfg, &util::abspath(&text));
    }
    text
}

/// An internet shortcut: web pages and Steam's links are the desktop's, the
/// rest (a store's "start this game") the Windows program's that took them.
pub fn plan_link(cfg: &Config, path: &Path, cwd: &str) -> Result<Launch> {
    let text = fs::read(path).map(|b| util::lossy(&b)).map_err(|e| Error::Refused(util::os_message(&e)))?;
    let re = Regex::new(r"(?im)^\s*URL\s*=\s*(\S.*?)\s*$").unwrap();
    let address = re.captures(&text).map(|m| m[1].to_string()).unwrap_or_default();
    let scheme = if address.contains(':') { address.split(':').next().unwrap_or("").to_lowercase() } else { String::new() };
    let title = util::file_name(path);
    if ["http", "https", "steam"].contains(&scheme.as_str()) {
        return Ok(Launch::new(vec![], cwd, None, false, &title, &address));
    }
    if !scheme.is_empty() && scheme != "file" && registry::opens(&cfg.prefix, &format!("{scheme}:")) {
        return Ok(Launch::new(vec!["start".into(), "/wait".into(), address], cwd, None, false, &title, ""));
    }
    Err(refused!(
        "{title} points at {}, and no Windows program here opens such links.",
        if address.is_empty() { "nothing" } else { &address }
    ))
}

/// How a file is run, by its kind: the program itself for an .exe, the
/// installer service for an .msi, the command interpreter for a script, the
/// program a shortcut points at for a .lnk.
pub fn plan(cfg: &Config, path: &str, args: &[String]) -> Result<Launch> {
    let path_buf = util::abspath(path);
    let path = util::pstr(&path_buf);
    let kind = util::ext(&path).to_lowercase();
    let inside = prefix::through_prefix(cfg, &path_buf);
    let cwd = util::dirname(&inside);
    let name = util::file_name(&path);
    let win = || prefix::to_windows(cfg, &path_buf);
    let with = |mut head: Vec<String>| {
        head.extend(args.iter().cloned());
        head
    };
    match kind.as_str() {
        ".lnk" => {
            let link = lnk::read(&path_buf).map_err(|_| refused!("{name} is not a shortcut that can be read."))?;
            if let Some(game) = gog::through_galaxy(cfg, &link) {
                // Started by GOG Galaxy, the game would be Galaxy's: run it itself.
                let mut more = lnk::split_arguments(&game.arguments);
                more.extend(args.iter().cloned());
                let mut launch = plan(cfg, &game.target, &more)?;
                launch.cwd = game.working_dir;
                return Ok(launch);
            }
            let target = if link.target.is_empty() { None } else { prefix::to_unix(cfg, &link.target) };
            if let Some(t) = target.as_ref().filter(|t| t.is_dir()) {
                return Ok(Launch::new(vec![], &cwd, None, false, &name, &util::real(t)));
            }
            if let Some(t) = target.as_ref().filter(|t| t.is_file() && util::ext(t).to_lowercase() != ".lnk") {
                let mut more = lnk::split_arguments(&link.arguments);
                more.extend(args.iter().cloned());
                let mut launch = plan(cfg, &util::pstr(t), &more)?;
                if !link.working_dir.is_empty() {
                    if let Some(folder) = prefix::to_unix(cfg, &link.working_dir).filter(|f| f.is_dir()) {
                        launch.cwd = util::pstr(folder);
                    }
                }
                return Ok(launch);
            }
            let lowered = link.target.to_lowercase();
            if !link.target.is_empty() && !lowered.starts_with("http:") && !lowered.starts_with("https:") {
                return Err(refused!("{name} points at {}, which is not there.", link.target));
            }
            Ok(Launch::new(with(vec!["start".into(), "/wait".into(), "/unix".into(), path.clone()]), &cwd, None, false, &name, ""))
        }
        ".msi" => Ok(Launch::new(with(vec!["msiexec".into(), "/i".into(), win()]), &cwd, Some(path), true, "", "")),
        ".msp" => Ok(Launch::new(with(vec!["msiexec".into(), "/p".into(), win()]), &cwd, Some(path), true, "", "")),
        // call: without it cmd takes the quotes off a path and an argument
        // that both have them, and looks for the whole line as one file.
        ".bat" | ".cmd" => {
            Ok(Launch::new(with(vec!["cmd".into(), "/c".into(), "call".into(), win()]), &cwd, Some(path), true, "", ""))
        }
        // By its Windows name: handed a Unix path, Proton starts the program
        // detached, which loses a console program's output and, with another
        // program already running, never returns.
        ".exe" | ".com" | ".scr" | "" => Ok(Launch::new(with(vec![win()]), &cwd, Some(path), true, "", "")),
        ".vbs" | ".js" => {
            let host = if util::isatty(1) { "cscript" } else { "wscript" };
            Ok(Launch::new(with(vec![host.into(), win()]), &cwd, Some(path), true, "", ""))
        }
        ".reg" => Ok(Launch::new(vec!["regedit".into(), win()], &cwd, None, false, &name, "")),
        ".cpl" => Ok(Launch::new(vec!["control".into(), win()], &cwd, None, false, &name, "")),
        ".url" => plan_link(cfg, &path_buf, &cwd),
        _ => {
            if let Some(why) = refused_kind(&kind) {
                return Err(refused!("{name} {why}"));
            }
            // Anything else: whatever Windows program is registered for it.
            if prefix::exists(cfg) && !registry::opens(&cfg.prefix, &kind) {
                return Err(refused!("{name} can't be opened: no Windows program here opens {kind} files."));
            }
            Ok(Launch::new(with(vec!["start".into(), "/wait".into(), "/unix".into(), path.clone()]), &cwd, None, false, &name, ""))
        }
    }
}

/// Refuses a program no layer here can run, whatever is tried.
pub fn check_program(resolved: &Resolved, target: &str) -> Result<pe::Kind> {
    if ![".exe", ".com", ".scr", ""].contains(&util::ext(target).to_lowercase().as_str()) {
        return Ok(pe::program_kind(Path::new("/dev/null")));
    }
    let kind = pe::program_kind(Path::new(target));
    let name = util::file_name(target);
    if kind.format == "dos" {
        return Err(refused!("{name} is a DOS program. DOSBox runs those."));
    }
    if kind.format == "ne" {
        let wine = match (&resolved.kind[..], &resolved.wine) {
            ("wine", Some(w)) => util::realpath(w).parent().and_then(Path::parent).map(Path::to_path_buf),
            _ => None,
        };
        let has_vdm = wine.map(|w| !util::glob(w.join("lib").join("wine"), "*/winevdm.exe*").is_empty()).unwrap_or(false);
        if !has_vdm {
            return Err(refused!("{name} is a 16-bit program, for Windows 3.1 or 95. {} can't run those.", resolved.name));
        }
    }
    let machine = util::machine().to_lowercase();
    if kind.arch.starts_with("arm") && machine != "aarch64" && machine != "arm64" {
        return Err(refused!("{name} is for Windows on ARM, and this PC's processor isn't. Get the x64 version."));
    }
    Ok(kind)
}

/// subprocess.list2cmdline: arguments as a Windows command line.
pub fn list2cmdline(args: &[String]) -> String {
    let mut result = String::new();
    for arg in args {
        let mut backslashes = String::new();
        if !result.is_empty() {
            result.push(' ');
        }
        let needquote = arg.contains(' ') || arg.contains('\t') || arg.is_empty();
        if needquote {
            result.push('"');
        }
        for c in arg.chars() {
            if c == '\\' {
                backslashes.push(c);
            } else if c == '"' {
                result.push_str(&"\\".repeat(backslashes.len() * 2));
                backslashes.clear();
                result.push_str("\\\"");
            } else {
                result.push_str(&backslashes);
                backslashes.clear();
                result.push(c);
            }
        }
        result.push_str(&backslashes);
        if needquote {
            result.push_str(&backslashes);
            result.push('"');
        }
    }
    result
}

/// The launch in a console window of its own, as Windows opens one for a
/// console program started from its desktop, which stays until a key is
/// pressed. Returns the batch file that does it, to be removed afterwards.
pub fn in_console(cfg: &Config, launch: &mut Launch) -> Result<PathBuf> {
    let args: Vec<String> = if launch.args.len() >= 3 && launch.args[..3] == ["cmd", "/c", "call"] {
        launch.args[3..].to_vec()
    } else {
        launch.args.clone()
    };
    let special = Regex::new(r#"[&|<>^()]"#).unwrap();
    let spaced = Regex::new(r#"[\s"]"#).unwrap();
    // Twice over: a batch file's line is expanded once, and by call once more.
    let line = args
        .iter()
        .map(|a| if special.is_match(a) && !spaced.is_match(a) { format!("\"{a}\"") } else { list2cmdline(std::slice::from_ref(a)) })
        .collect::<Vec<_>>()
        .join(" ")
        .replace('%', "%%%%");
    let folder = cfg.folder("temp");
    fs::create_dir_all(&folder)?;
    let script = folder.join(format!("windows-like-console-{}.bat", util::getpid()));
    let lines = [
        "@echo off".to_string(),
        "chcp 65001 >nul".into(),
        format!("call {line}"),
        "set windowslikecode=%errorlevel%".into(),
        "echo.".into(),
        "pause".into(),
        "exit /b %windowslikecode%".into(),
        String::new(),
    ];
    fs::write(&script, lines.join("\r\n"))?;
    launch.args = vec!["wineconsole".into(), "cmd".into(), "/c".into(), prefix::to_windows(cfg, &script)];
    Ok(script)
}

pub fn plan_tool(cfg: &Config, tool: &str, args: &[String]) -> Result<Launch> {
    if !TOOLS.contains(&tool) {
        return Err(refused!("There is no tool called {tool}. The tools are: {}.", TOOLS.join(", ")));
    }
    let home = util::pstr(&cfg.home);
    if tool == "cmd" && args.is_empty() && !util::isatty(0) {
        // Without a terminal to talk in, a console window of its own.
        return Ok(Launch::new(vec!["wineconsole".into(), "cmd".into()], &home, None, false, "cmd", ""));
    }
    let mut all = vec![tool.to_string()];
    all.extend(args.iter().cloned());
    Ok(Launch::new(all, &home, None, false, tool, ""))
}

/// Whether running this file is likely to install something: worth a
/// snapshot of the prefix first.
pub fn installer_like(path: &str, info: Option<&Info>) -> bool {
    if path.to_lowercase().ends_with(".msi") {
        return true;
    }
    let re = installer_re();
    re.is_match(&util::file_name(path))
        || info.map(|i| re.is_match(&i.description) || re.is_match(&i.name)).unwrap_or(false)
}

// ---------- Asking first ----------

pub fn trusted(cfg: &Config) -> Json {
    util::read_obj(cfg.shared_state.join("trusted.json"))
}

/// Whether to ask before running: a file from outside the Programs folder
/// and the Windows system that hasn't been allowed for good. Typing the
/// command in a terminal is itself the asking.
pub fn needs_confirm(cfg: &Config, path: &str, digest: &str, no_confirm: bool, interactive: bool) -> bool {
    if no_confirm || interactive || !cfg.flag("confirm", true) {
        return false;
    }
    let real = util::real(path);
    for inside in [cfg.folder("programs"), cfg.prefix.clone()] {
        let root = util::real(inside);
        if real == root || real.starts_with(&format!("{root}/")) {
            return false;
        }
    }
    trusted(cfg).get(digest).is_none()
}

pub fn remember(cfg: &Config, path: &str, digest: &str) -> io::Result<()> {
    let mut known = trusted(cfg);
    known.as_object_mut().unwrap().insert(digest.into(), json!({"path": path, "date": util::now_secs()}));
    util::write_json(cfg.shared_state.join("trusted.json"), &known)
}

pub fn markup(text: &str) -> String {
    text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

pub fn confirm_text(path: &str, info: &Info, warning: &str) -> String {
    let mut lines = vec![format!("<b>{}</b>", markup(&util::file_name(path))), String::new()];
    if !info.name.is_empty() && info.name != util::stem(path) {
        lines.push(format!(
            "Program: {}{}",
            markup(&info.name),
            if info.version.is_empty() { String::new() } else { format!(" {}", markup(&info.version)) }
        ));
    }
    lines.push(format!("Publisher: {}", markup(if info.publisher.is_empty() { "not stated" } else { &info.publisher })));
    lines.push(format!("From: {}", markup(&util::dirname(&util::pstr(util::abspath(path))))));
    if !warning.is_empty() {
        lines.push(String::new());
        lines.push(format!("<b>{}</b>", markup(warning)));
    }
    if path.to_lowercase().ends_with(".reg") {
        lines.push(String::new());
        lines.push("It changes the settings of every Windows program here. Add it only if you trust where it came from.".into());
        return lines.join("\n");
    }
    lines.push(String::new());
    lines.push("Windows programs can read and change the files in your home folder. Run it only if you trust where it came from.".into());
    lines.join("\n")
}

pub const ALWAYS: &str = "Don't ask for this file again";

pub fn can_ask(cfg: &Config) -> bool {
    let display = cfg.env.get("WAYLAND_DISPLAY").or(cfg.env.get("DISPLAY")).map(|v| !v.is_empty()).unwrap_or(false)
        || cfg.env.get("DISPLAY").map(|v| !v.is_empty()).unwrap_or(false);
    display && util::which("zenity", cfg.env.get("PATH").map(String::as_str)).is_some()
}

fn zenity(cfg: &Config, args: &[String]) -> (i32, String) {
    let cmd = util::command("zenity", args, &cfg.env);
    util::run_capture(cmd, None).map(|(code, out, _)| (code, out)).unwrap_or((1, String::new()))
}

/// Whether a file in a Steam game's folder was handed to Steam: Some(true),
/// or Some(false) to run it here, or None when the question was cancelled.
pub fn through_steam(cfg: &Config, path: &str, interactive: bool) -> Option<bool> {
    if !cfg.flag("steamGames", true) || steam::installed(cfg).is_none() {
        return Some(false);
    }
    let Some(game) = steam::game_of(cfg, Path::new(path)) else { return Some(false) };
    let mut answer = steam::chosen(cfg, Path::new(path));
    if answer.is_empty() && interactive {
        say(&format!(
            "This is in the folder of {}, from Steam. Running it here; run --steam starts the game through Steam.",
            game.name
        ));
        return Some(false);
    }
    if answer.is_empty() {
        if !can_ask(cfg) {
            return Some(false);
        }
        let name = util::file_name(path);
        let text = format!(
            "<b>{}</b> is in the folder of {}, from Steam.\n\nIf it is the game, Steam starts it with its own fixes, controllers and saves. A mod tool, a decomp or a recomp runs here.\n\nThis is remembered for this file.",
            markup(&name),
            markup(&game.name)
        );
        let args: Vec<String> = [
            "--question", "--title", "Start through Steam?", "--width", "460", "--ok-label", "Start through Steam",
            "--cancel-label", "Cancel", "--extra-button", "Run it here", "--text",
        ]
        .iter()
        .map(|s| s.to_string())
        .chain([text])
        .collect();
        let (code, out) = zenity(cfg, &args);
        answer = if out.trim() == "Run it here" {
            "here".into()
        } else if code == 0 {
            "steam".into()
        } else {
            String::new()
        };
        if answer.is_empty() {
            return None;
        }
        let _ = steam::remember(cfg, Path::new(path), &answer);
    }
    if answer == "steam" {
        steam::start(cfg, &game);
    }
    Some(answer == "steam")
}

/// "run", "always" or "cancel". With no way to ask, it runs: nobody is
/// there to be protected.
pub fn ask(cfg: &Config, path: &str, info: &Info, warning: &str) -> &'static str {
    if !can_ask(cfg) {
        return "run";
    }
    let args: Vec<String> = [
        "--question", "--title", "Run this Windows program?", "--icon", "dialog-warning", "--width", "460", "--text",
    ]
    .iter()
    .map(|s| s.to_string())
    .chain([confirm_text(path, info, warning)])
    .chain(["--ok-label", "Run", "--cancel-label", "Cancel", "--extra-button", ALWAYS].iter().map(|s| s.to_string()))
    .collect();
    let (code, out) = zenity(cfg, &args);
    if out.trim() == ALWAYS {
        return "always";
    }
    if code == 0 { "run" } else { "cancel" }
}

// ---------- Getting the prefix ready ----------

pub fn open_log(cfg: &Config, title: &str) -> io::Result<(PathBuf, File)> {
    let logs = cfg.shared_state.join("logs");
    fs::create_dir_all(&logs)?;
    let old = util::glob_names(&logs, "*.log");
    if old.len() > LOGS_KEPT {
        for path in &old[..old.len() - LOGS_KEPT] {
            let _ = fs::remove_file(path);
        }
    }
    let slug: String = journal::slug(title).chars().take(40).collect();
    let path = logs.join(format!("{}-{}-{}.log", util::strftime("%Y%m%d-%H%M%S", util::now_secs()), util::getpid(), slug));
    let file = OpenOptions::new().append(true).create(true).open(&path)?;
    Ok((path, file))
}

/// Where a program's output goes: the log when it is started from Files or
/// Start, where nobody would read it; ours (None) in a terminal or when
/// something collects it.
pub fn output_to_log() -> bool {
    let Ok(meta) = fs::metadata("/proc/self/fd/1") else { return true };
    let t = meta.file_type();
    !(util::isatty(1) || t.is_fifo() || t.is_file())
}

/// Where a spawned command's output and input go.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Out {
    /// Ours (the terminal, or whatever collects it).
    Inherit,
    Null,
    /// The run's log.
    Log,
}

static INTERRUPTED: AtomicBool = AtomicBool::new(false);

extern "C" fn on_interrupt(_: libc::c_int) {
    INTERRUPTED.store(true, Ordering::SeqCst);
}

/// Ctrl+C in a terminal reaches the program too, which ends; the runner
/// waits for it and then leaves as Python's KeyboardInterrupt would, after
/// tidying up. A handler (unlike ignoring it) is not inherited by what is
/// started.
fn catch_interrupt() {
    static ONCE: OnceLock<()> = OnceLock::new();
    ONCE.get_or_init(|| {
        // SAFETY: the handler only stores to an atomic, which is async-signal-safe.
        unsafe {
            libc::signal(libc::SIGINT, on_interrupt as extern "C" fn(libc::c_int) as libc::sighandler_t);
        }
    });
}

pub fn interrupted() -> bool {
    INTERRUPTED.load(Ordering::SeqCst)
}

/// Runs Windows arguments under the layer and waits. Returns the exit code.
#[allow(clippy::too_many_arguments)]
pub fn spawn(
    cfg: &Config,
    resolved: &Resolved,
    args: &[String],
    cwd: &str,
    log: &File,
    number: u64,
    busy: Option<bool>,
    show: &[PathBuf],
    stdout: Out,
    stdin: Out,
    extras: &Json,
    mut progress: Option<&mut Progress>,
    unseen: bool,
) -> i32 {
    let busy = busy.unwrap_or_else(|| in_use(cfg));
    let mut shown: Vec<PathBuf> = show.to_vec();
    shown.push(PathBuf::from(cwd));
    shown.push(cfg.prefix.clone());
    shown.extend(cfg.folders.values().cloned());
    shown.push(dxc::folder(cfg));
    shown.push(vulkan::folder(cfg));
    let mut env = layers::build_env(cfg, resolved, None, number, busy, &shown, extras);
    umu_progress(&mut env, progress.as_ref().map(|p| p.shown).unwrap_or(false), util::isatty(1));
    if unseen && resolved.kind == "wine" {
        // Wine shows a dialog of its own while it makes or updates a prefix.
        // With no display to put it on it works the same, and ours is the
        // one window.
        env.remove("DISPLAY");
        env.remove("WAYLAND_DISPLAY");
    }
    env.insert("PWD".into(), cwd.to_string());
    let command = layers::command(resolved, args);
    let mut w = log;
    let _ = w.write_all(format!("\n$ {}\n", command.join(" ")).as_bytes());
    let mut cmd = Command::new(&command[0]);
    cmd.args(&command[1..]).current_dir(cwd).env_clear().envs(&env);
    let stdio = |out: Out| -> Stdio {
        match out {
            Out::Inherit => Stdio::inherit(),
            Out::Null => Stdio::null(),
            Out::Log => log.try_clone().map(Stdio::from).unwrap_or_else(|_| Stdio::null()),
        }
    };
    cmd.stdout(stdio(stdout)).stdin(stdio(stdin)).stderr(stdio(Out::Log));
    catch_interrupt();
    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(error) => {
            let _ = w.write_all(format!("{}\n", util::os_message(&error)).as_bytes());
            return 127;
        }
    };
    loop {
        match child.try_wait() {
            Ok(Some(status)) => return util::exit_code(status),
            Ok(None) => {}
            Err(_) => return child.wait().map(util::exit_code).unwrap_or(1),
        }
        match progress.as_deref_mut() {
            Some(p) => {
                p.follow();
                if let Ok(Some(code)) = util::wait_timeout(&mut child, 0.5) {
                    return code;
                }
            }
            None => return child.wait().map(util::exit_code).unwrap_or(1),
        }
    }
}

/// Whether this Settings app has the setup window. One installed before it
/// existed takes --setup-progress for nothing and opens Settings itself, so
/// the app is asked nothing: its own file says whether it knows the word.
pub fn knows_setup_window(app: &str) -> bool {
    let Ok(data) = fs::read(app) else { return false };
    let needle = b"--setup-progress";
    data.windows(needle.len()).any(|w| w == needle)
}

/// Whether umu shows its own (zenity) progress for a download: not beside
/// our window, and otherwise when there is no terminal to print it in. Off
/// is the variable unset: umu 1.4.4 downloads nothing at all when it is set
/// to anything but 1, and then fails on the file it didn't fetch.
pub fn umu_progress(env: &mut util::Env, own_window: bool, terminal: bool) {
    let set = env.get("UMU_ZENITY").cloned();
    if own_window || set.as_deref().map(|v| v != "1").unwrap_or(false) {
        env.remove("UMU_ZENITY");
    } else if !terminal {
        env.entry("UMU_ZENITY".into()).or_insert_with(|| "1".into());
    }
}

/// The window that says Windows is being set up, for a run that wasn't
/// started from a terminal: the Settings app shows it from a small file
/// this keeps current, {stage, text, detail, pid, log}. stage is
/// "downloading", "creating", "updating", then "done" (the window closes) or
/// "failed" (it stays, with Open log). Closing the window stops nothing.
pub struct Progress {
    env: util::Env,
    shared_state: PathBuf,
    pub log_path: String,
    pub file: PathBuf,
    pub shown: bool,
    pub stage: String,
    after_download: Option<(String, String, String)>,
    read_to: u64,
    pub app: Option<String>,
}

impl Progress {
    pub fn new(cfg: &Config, log_path: &Path, interactive: Option<bool>) -> Progress {
        let interactive = interactive.unwrap_or_else(|| util::isatty(0) || util::isatty(1));
        // OWL_SETTINGS_APP names the app; set to nothing, there is no window.
        let mut app = if interactive {
            None
        } else if let Some(a) = cfg.env.get("OWL_SETTINGS_APP") {
            Some(a.clone())
        } else {
            util::which("windows-like-settings", cfg.env.get("PATH").map(String::as_str)).map(util::pstr)
        };
        if app.as_ref().map(|a| a.is_empty() || !knows_setup_window(a)).unwrap_or(false) {
            app = None;
        }
        Progress {
            env: cfg.env.clone(),
            shared_state: cfg.shared_state.clone(),
            log_path: util::pstr(log_path),
            file: cfg.shared_state.join(format!("setup-{}.json", util::getpid())),
            shown: false,
            stage: String::new(),
            after_download: None,
            read_to: 0,
            app,
        }
    }

    pub fn write(&mut self, stage: &str, text: &str, detail: &str) {
        self.stage = stage.to_string();
        if self.app.is_some() {
            let _ = util::write_json(
                &self.file,
                &json!({"stage": stage, "text": text, "detail": detail, "pid": util::getpid(), "log": self.log_path}),
            );
        }
    }

    /// Shows the window (once). after_download is the (stage, text) that
    /// follows a download, which umu does inside the same command.
    pub fn begin(&mut self, stage: &str, text: &str, detail: &str, after_download: Option<(String, String)>) {
        self.begin_then(stage, text, detail, after_download.map(|(s, t)| (s, t, String::new())));
    }

    /// begin(), with the detail of what follows the download too.
    pub fn begin_then(&mut self, stage: &str, text: &str, detail: &str, after_download: Option<(String, String, String)>) {
        self.after_download = after_download;
        self.write(stage, text, detail);
        if let (Some(app), false) = (self.app.clone(), self.shown) {
            // Files of runners that are gone are nobody's any more.
            for old in util::glob_names(&self.shared_state, "setup-*.json") {
                let pid = util::read_json(&old).and_then(|v| v.get("pid").and_then(Json::as_i64)).unwrap_or(0);
                if old != self.file && !(pid > 0 && util::pid_alive(pid)) {
                    let _ = fs::remove_file(&old);
                }
            }
            let mut cmd = Command::new(&app);
            cmd.arg("--setup-progress").arg(&self.file).env_clear().envs(&self.env);
            match util::detach(cmd) {
                Ok(_) => self.shown = true,
                Err(_) => self.app = None,
            }
        }
    }

    /// Called while the layer works: once umu says it is running Proton,
    /// the download is over.
    pub fn follow(&mut self) {
        if self.stage != "downloading" || self.after_download.is_none() {
            return;
        }
        let Ok(mut f) = File::open(&self.log_path) else { return };
        if f.seek(SeekFrom::Start(self.read_to)).is_err() {
            return;
        }
        let mut new = Vec::new();
        if f.read_to_end(&mut new).is_err() {
            return;
        }
        self.read_to += new.len() as u64;
        let has = |needle: &[u8]| new.windows(needle.len()).any(|w| w == needle);
        if has(b"INFO: Running '") || has(b"Proton: ") {
            let (stage, text, detail) = self.after_download.clone().unwrap();
            self.write(&stage, &text, &detail);
        }
    }

    pub fn done(&mut self) {
        if !self.stage.is_empty() && self.stage != "done" && self.stage != "failed" {
            self.write("done", "Windows is ready.", "");
        }
    }

    pub fn failed(&mut self, text: &str, detail: &str) {
        self.write("failed", text, detail);
    }

    /// The runner is leaving: a file that says done has done its work, one
    /// that says failed is what the window still shows.
    pub fn close(&mut self) {
        if self.stage == "done" {
            let _ = fs::remove_file(&self.file);
        }
    }
}

/// Whether the layer's first run will fetch something first: umu's
/// runtime, or a Proton that isn't here yet.
pub fn needs_download(cfg: &Config, resolved: &Resolved) -> bool {
    if resolved.kind != "proton" {
        return false;
    }
    let runtime = !util::glob_names(cfg.home.join(".local").join("share").join("umu"), "steamrt*").is_empty();
    !runtime || resolved.path.is_empty() || !Path::new(&resolved.path).is_dir()
}

/// Waits for the prefix to fall quiet when this was the only run in it, so
/// the registry is on disk and helpers a program left behind are done.
pub fn settle(cfg: &Config, timeout: f64) -> bool {
    if !active_runs(cfg, Some(util::getpid())).is_empty() {
        return false;
    }
    prefix::wait_for_server_exit(cfg, timeout)
}

fn quiet_spawn(cfg: &Config, resolved: &Resolved, args: Vec<String>, log: &File, busy: Option<bool>) -> i32 {
    spawn(cfg, resolved, &args, &util::pstr(&cfg.home), log, layers::GAMEID_BASE, busy, &[], Out::Null, Out::Null, &json!({}), None, false)
}

/// Windows' DPI follows the display's scale, set before each launch.
pub fn set_scale(cfg: &Config, resolved: &Resolved, log: &File, live: bool) -> i64 {
    let dpi = prefix::log_pixels(prefix::display_scale(cfg));
    if prefix::current_log_pixels(cfg) == Some(dpi) {
        return dpi;
    }
    if !live {
        let _ = prefix::set_log_pixels(cfg, dpi);
        return dpi;
    }
    for key in [r"HKCU\Control Panel\Desktop", r"HKCU\Software\Wine\Fonts"] {
        let args = ["reg", "add", key, "/v", "LogPixels", "/t", "REG_DWORD", "/d", &dpi.to_string(), "/f"];
        quiet_spawn(cfg, resolved, args.iter().map(|s| s.to_string()).collect(), log, Some(true));
    }
    dpi
}

/// Windows programs light or dark as the desktop is, set before each launch
/// (a program that is open already sees it at its next start).
pub fn set_theme(cfg: &Config, resolved: &Resolved, log: &File, live: bool) -> Option<String> {
    let mode = prefix::theme_mode(cfg)?;
    if prefix::current_theme(cfg).as_deref() == Some(mode.as_str()) {
        return Some(mode);
    }
    if !live {
        let _ = prefix::set_theme(cfg, &mode);
        return Some(mode);
    }
    for (name, value) in prefix::light_values(&mode) {
        let key = format!("HKCU\\{}", prefix::PERSONALIZE);
        let args = ["reg", "add", &key, "/v", name, "/t", "REG_DWORD", "/d", &value.to_string(), "/f"];
        quiet_spawn(cfg, resolved, args.iter().map(|s| s.to_string()).collect(), log, Some(true));
    }
    Some(mode)
}

/// compatibility.windowsVersion: the Windows the programs are told they run
/// on, set through winecfg when it differs from what was set last (and
/// again after a layer updated the prefix, which can put its own back).
/// Empty leaves it as the layer sets it.
pub fn set_windows_version(cfg: &Config, resolved: &Resolved, log: &File, live: bool, again: bool) {
    let want = cfg.text("windowsVersion", "");
    if !WINDOWS_VERSIONS.contains(&want.as_str()) {
        return;
    }
    if util::s(&prefix::marker(cfg), "windowsVersion") == want && !again {
        return;
    }
    let code = quiet_spawn(cfg, resolved, vec!["winecfg".into(), "/v".into(), want.clone()], log, if live { Some(true) } else { None });
    if code == 0 {
        if !live {
            prefix::wait_for_server_exit(cfg, 30.0);
        }
        let _ = prefix::write_marker(cfg, resolved, &[("windowsVersion", json!(want))]);
    }
}

/// "a.exe", "a.exe and b.exe", "a.exe, b.exe and 3 more".
pub fn several(names: &[String]) -> String {
    if names.len() > 3 {
        return format!("{} and {} more", names[..2].join(", "), names.len() - 2);
    }
    if names.len() > 1 {
        return format!("{} and {}", names[..names.len() - 1].join(", "), names[names.len() - 1]);
    }
    names.join(" and ")
}

/// (the layer to run with, whether a wineserver runs). Programs can only
/// join the prefix with the build that is running it. Following the latest
/// version, that build goes on being used until everything is closed.
/// Otherwise a wineserver nobody uses is stopped, and one in use means no.
pub fn join_running(cfg: &Config, resolved: Resolved) -> Result<(Resolved, bool)> {
    if !prefix::server_alive(cfg) {
        return Ok((resolved, false));
    }
    let live = prefix::live_build(cfg);
    let mark = prefix::marker(cfg);
    if let Some(live) = &live {
        if prefix::serves(cfg, live, &resolved) {
            return Ok((resolved, true));
        }
        if let Some(family) = layers::family(&resolved.layer) {
            if live.here
                && layers::follows_latest(cfg, &resolved.layer)
                && layers::tools_named(cfg, family).iter().any(|p| util::real(p) == live.root)
            {
                return Ok((live.as_layer(&resolved.layer), true));
            }
        }
        if prefix::open_programs(cfg).is_empty() && starting_runs(cfg).is_empty() {
            // It may be about to leave by itself.
            if prefix::wait_for_server_exit(cfg, 5.0) {
                return Ok((resolved, false));
            }
            if prefix::open_programs(cfg).is_empty() && starting_runs(cfg).is_empty() && prefix::kill(cfg, Some(&resolved)) {
                return Ok((resolved, false));
            }
        }
    } else if !prefix::layer_changed(&mark, &resolved) {
        return Ok((resolved, true));
    }
    let names = prefix::open_programs(cfg);
    let under = match &live {
        Some(l) if !l.root.is_empty() => l.name.clone(),
        _ => {
            let n = util::s(&mark, "name");
            if n.is_empty() { "another version".into() } else { n }
        }
    };
    let who = if names.is_empty() {
        "Windows programs are".to_string()
    } else {
        format!("{} {}", several(&names), if names.len() == 1 { "is" } else { "are" })
    };
    Err(refused!(
        "{who} still running under {under}, which can't be mixed with {}. Close {} first, or close every Windows program with: omarchy-windows-like compat kill",
        resolved.name,
        if names.len() == 1 { "it" } else { "them" }
    ))
}

/// Following the latest version: brings a newer release, when there is one.
/// Only while the prefix is quiet. One that can't be had is noted, and the
/// program runs with what is here.
pub fn update_latest(cfg: &Config, resolved: Resolved, log: &File, progress: Option<&mut Progress>) -> Resolved {
    let Some(found) = versions::newer(cfg, &resolved.layer, None) else { return resolved };
    let name = util::s(&found, "name");
    if let Some(p) = progress {
        p.begin("downloading", &format!("Downloading {name}…"), "A new version of what runs Windows programs.", None);
    }
    match versions::download(cfg, &util::s(&found, "folder"), &versions::fetch, &say) {
        Ok(folder) => layers::proton_at(&resolved.layer, folder, vec![]),
        Err(error) => {
            versions::update_failed(cfg, error.message());
            say(&format!("{name} could not be downloaded ({error}); running with {}.", resolved.name));
            let mut w = log;
            let _ = w.write_all(format!("{name}: {error}\n").as_bytes());
            resolved
        }
    }
}

pub fn take_snapshot(cfg: &Config, label: &str) -> Result<()> {
    prefix::snapshot(cfg, label, true).map(|_| ()).map_err(|error| {
        refused!(
            "The copy of Windows that is kept before a change could not be made, so nothing was run: {}",
            util::os_message(&error)
        )
    })
}

/// The layer by its folder, once umu has fetched the first one.
pub fn fetched(cfg: &Config, resolved: Resolved) -> Resolved {
    let Some(family) = layers::family(&resolved.layer).filter(|_| resolved.path.is_empty()) else { return resolved };
    match layers::tools_named(cfg, family).first() {
        Some(first) => layers::proton_at(&resolved.layer, first, vec![]),
        None => resolved,
    }
}

/// Everything before a launch, one runner at a time: a snapshot when the
/// layer changed (or one was asked for), the prefix made on first use, the
/// linked folders checked, the scale and Windows version set, the shader
/// compiler in place. Returns the layer to run the program with: the one the
/// settings choose, or the build that is running the prefix already.
pub fn prepare(cfg: &mut Config, resolved: Resolved, log: &File, log_path: &Path, snapshot_label: Option<&str>, mut progress: Option<&mut Progress>) -> Result<Resolved> {
    match prepare_inner(cfg, resolved, log, log_path, snapshot_label, progress.as_deref_mut()) {
        Ok(r) => Ok(r),
        Err(error) => {
            if let Some(p) = progress {
                if !p.stage.is_empty() {
                    let tail = log_tail(Path::new(&p.log_path), 1);
                    p.failed(error.message(), &tail);
                }
            }
            Err(error)
        }
    }
}

fn prepare_inner(cfg: &mut Config, resolved: Resolved, log: &File, log_path: &Path, snapshot_label: Option<&str>, mut progress: Option<&mut Progress>) -> Result<Resolved> {
    let (mut resolved, mut live) = join_running(cfg, resolved)?;
    let starting = if live { vec![] } else { starting_runs(cfg) };
    if !live && layers::follows_latest(cfg, &resolved.layer) && !resolved.path.is_empty() {
        // One that is just starting has chosen its build already.
        let chosen = starting.iter().find_map(|r| {
            let path = util::s(r, "path");
            (util::s(r, "layer") == resolved.layer && layers::is_proton(if path.is_empty() { "/" } else { &path })).then_some(path)
        });
        if let Some(chosen) = chosen {
            resolved = layers::proton_at(&resolved.layer, chosen, vec![]);
        } else if starting.is_empty() {
            resolved = update_latest(cfg, resolved, log, progress.as_deref_mut());
        }
    }
    // While programs run, the build is the one they have.
    let changed = !live && prefix::exists(cfg) && prefix::layer_changed(&prefix::marker(cfg), &resolved);
    if changed && !starting.is_empty() {
        return Err(refused!(
            "Another Windows program is just starting or closing. Try again in a moment to run this one under {}.",
            resolved.name
        ));
    }
    let keep = cfg.int("snapshots", 3) > 0;
    if changed && keep {
        take_snapshot(cfg, &format!("Before switching to {}", resolved.name))?;
    } else if let Some(label) = snapshot_label.filter(|_| keep && !live && prefix::exists(cfg)) {
        take_snapshot(cfg, label)?;
    }
    let download = needs_download(cfg, &resolved);
    let fetching = ("downloading", "Downloading what Windows programs need…", "Once only: about 2 GB.");
    if !prefix::exists(cfg) {
        say("Setting up Windows (the first time takes a little while)...");
        let creating = ("creating", "Setting up Windows…", "This takes a moment the first time.");
        if let Some(p) = progress.as_deref_mut() {
            let (s, t, d) = if download { fetching } else { creating };
            p.begin_then(s, t, d, Some((creating.0.into(), creating.1.into(), creating.2.into())));
        }
        fs::create_dir_all(&cfg.prefix)?;
        let code = spawn(
            cfg, &resolved, &["wineboot".into(), "-u".into()], &util::pstr(&cfg.home), log, layers::GAMEID_BASE, Some(false), &[],
            Out::Null, Out::Null, &json!({}), progress.as_deref_mut(), true,
        );
        if !prefix::wait_for_server_exit(cfg, 120.0) {
            prefix::kill(cfg, Some(&resolved));
        }
        if !prefix::exists(cfg) {
            let why = explain(log_path);
            return Err(Error::Refused(if why.is_empty() { format!("Windows could not be set up (exit code {code}).") } else { why }));
        }
        live = false;
        resolved = fetched(cfg, resolved);
        if !cfg.environment.is_empty() && layers::follows_latest(cfg, &resolved.layer) && !resolved.path.is_empty() {
            // A separate Windows keeps the version it was made with.
            cfg.set_environment(&[("version", json!(resolved.name))])?;
        }
    } else if changed {
        // The new layer updates the prefix on its first run in it. That run
        // is given to nothing, so the program's own first run is an ordinary
        // one (during the update a console program's output goes missing).
        say(&format!("Updating Windows for {}...", resolved.name));
        let text = format!("Updating Windows for {}…", resolved.name);
        if let Some(p) = progress.as_deref_mut() {
            let after = Some(("updating".to_string(), text.clone(), String::new()));
            if download {
                p.begin_then(fetching.0, fetching.1, fetching.2, after);
            } else {
                p.begin_then("updating", &text, "", after);
            }
        }
        spawn(
            cfg, &resolved, &["wineboot".into(), "-u".into()], &util::pstr(&cfg.home), log, layers::GAMEID_BASE, Some(false), &[],
            Out::Null, Out::Null, &json!({}), progress.as_deref_mut(), true,
        );
        if !prefix::wait_for_server_exit(cfg, 120.0) {
            prefix::kill(cfg, Some(&resolved));
        }
        if mismatch_re().is_match(&log_end(log_path)) {
            // Not this build's prefix yet: the marker stays as it was.
            return Err(Error::Refused(explain(log_path)));
        }
        resolved = fetched(cfg, resolved);
    }
    if !live {
        prefix::ensure_links(cfg)?;
    }
    set_scale(cfg, &resolved, log, live);
    set_theme(cfg, &resolved, log, live);
    set_windows_version(cfg, &resolved, log, live, changed);
    // DirectX 12 programs that compile shaders as they run (dxc.rs), and
    // under Wine, Direct3D through Vulkan as Proton has it (vulkan.rs).
    dxc::provide(cfg, progress.as_deref_mut(), Some(log), &say, &util::fetch);
    vulkan::provide(cfg, &resolved, progress.as_deref_mut(), Some(log), &say, &util::fetch);
    gog::without_admin(cfg);
    prefix::write_marker(cfg, &resolved, &[])?;
    if let Some(p) = progress {
        p.done();
    }
    if changed {
        // Each layer names windows its own way, and the taskbar pairs a
        // window with its entry by that name: bring the entries in line
        // before the window opens.
        shortcuts::sync(cfg, &resolved);
    }
    Ok(resolved)
}

// ---------- The run ----------

/// What to know of a game's anti-cheat, the first time it runs.
pub fn warn_once(cfg: &Config, target: &str) {
    let told = cfg.shared_state.join("anticheat-told.json");
    let mut known: Vec<Json> = match util::read_json(&told) {
        Some(Json::Array(a)) => a,
        _ => vec![],
    };
    let real = util::real(target);
    if known.iter().any(|k| k.as_str() == Some(real.as_str())) {
        return;
    }
    let warning = anticheat::warning(cfg, Path::new(target), &pe::info_lenient(Path::new(target)));
    if !warning.is_empty() {
        notify(cfg, &util::file_name(target), &warning, None, false);
        known.push(Json::String(real));
        let _ = util::write_json(&told, &Json::Array(known));
    }
}

pub fn check_layer(resolved: &Resolved) -> Result<()> {
    if !resolved.missing.is_empty() {
        return Err(refused!(
            "Running Windows programs needs {}. Install from Settings > Compatibility, or run: omarchy-windows-like compat install",
            resolved.missing.join(", ")
        ));
    }
    if !resolved.reason.is_empty() {
        return Err(Error::Refused(resolved.reason.clone()));
    }
    Ok(())
}

/// What run is asked to do.
#[derive(Debug, Clone, Default)]
pub struct RunOptions {
    pub path: Option<String>,
    pub args: Vec<String>,
    pub tool: Option<String>,
    pub program: Option<String>,
    pub no_confirm: bool,
    /// In the folder the command was typed in, not the program's own.
    pub here: bool,
    /// Also when it is a Steam game's.
    pub in_place: bool,
    /// In a console window.
    pub console: bool,
}

/// Runs a file (or a tool) and returns its exit code.
pub fn run(cfg: &Config, options: RunOptions, system: &dyn System) -> Result<i32> {
    if !cfg.flag("enabled", true) {
        return Err(refused!("Running Windows programs is turned off in Settings > Compatibility."));
    }
    let mut cfg = cfg.clone();
    let mut resolved = layers::resolve(&cfg, None, None, system);
    check_layer(&resolved)?;
    let RunOptions { path, mut args, tool, program, no_confirm, here, in_place, mut console } = options;
    let mut info: Option<Info> = None;
    let mut digest = String::new();
    let mut launch;
    if let Some(tool) = &tool {
        if tool == "winetricks" && (resolved.kind == "wine" || args.is_empty()) {
            return winetricks(&mut cfg, resolved, &args);
        }
        launch = plan_tool(&cfg, tool, &args)?;
    } else {
        let path = path.clone().unwrap_or_default();
        if !Path::new(&path).is_file() {
            return Err(refused!("{path} is not a file."));
        }
        let interactive = util::isatty(0);
        let folder = if interactive && !here { util::dirname(&util::real(&path)) } else { String::new() };
        args = args.iter().map(|a| windows_argument(&cfg, a, &folder)).collect();
        launch = plan(&cfg, &path, &args)?;
        if !launch.opens.is_empty() {
            let mut cmd = util::command("xdg-open", &[launch.opens.clone()], &cfg.env);
            cmd.stdin(Stdio::null());
            return Ok(cmd.status().map(util::exit_code).unwrap_or(1));
        }
        if let Some(target) = launch.target.clone() {
            let kind = check_program(&resolved, &target)?;
            if let Some(own) = own_windows(&cfg, &target, program.as_deref()) {
                // This game has a Windows of its own (own_on).
                let of = own.of.clone();
                return run(
                    &own,
                    RunOptions { path: Some(path), args, tool: None, program: Some(of), no_confirm, here, in_place, console },
                    system,
                );
            }
            if !in_place {
                match through_steam(&cfg, &target, interactive) {
                    Some(false) => {}
                    Some(true) => return Ok(0),
                    None => return Ok(130),
                }
            }
            let display = ["DISPLAY", "WAYLAND_DISPLAY"].iter().any(|k| cfg.env.get(*k).map(|v| !v.is_empty()).unwrap_or(false));
            let from_desktop = !interactive && output_to_log() && display;
            console = console
                || (from_desktop
                    && cfg.flag("console", true)
                    && (kind.console || [".bat", ".cmd"].contains(&util::ext(&target).to_lowercase().as_str())));
        }
        if here {
            launch.cwd = util::pstr(util::cwd());
        }
        let mut warning = String::new();
        if util::ext(&path).to_lowercase() != ".lnk" || launch.target.is_none() {
            digest = pe::sha256(Path::new(&path))?;
            if needs_confirm(&cfg, &path, &digest, no_confirm, util::isatty(0)) {
                let i = pe::info_lenient(Path::new(&path));
                warning = anticheat::warning(&cfg, Path::new(&path), &i);
                let answer = ask(&cfg, &path, &i, &warning);
                info = Some(i);
                if answer == "cancel" {
                    return Ok(130);
                }
                if answer == "always" {
                    remember(&cfg, &path, &digest)?;
                }
            }
        }
        if let Some(target) = &launch.target {
            if warning.is_empty() && !interactive {
                warn_once(&cfg, target);
            }
        }
    }

    let target = launch.target.clone();
    // A game's own copy of Windows shares the programs' folders, whose
    // records are the shared Windows'.
    let tracked = launch.tracked && cfg.flag("track", true) && cfg.of.is_empty();
    let script = if console && target.is_some() { Some(in_console(&cfg, &mut launch)?) } else { None };
    let (log_path, log) = open_log(&cfg, &launch.title)?;
    let mut progress = Progress::new(&cfg, &log_path, None);
    let started = util::now();
    let me = cfg.state.join("active").join(format!("{}.json", util::getpid()));

    let outcome = (|| -> Result<(i32, f64)> {
        let lock = locked(&cfg)?;
        let mut label = None;
        if let (Some(t), true) = (&target, tracked) {
            let i = info.clone().unwrap_or_else(|| pe::info_lenient(Path::new(t)));
            if installer_like(t, Some(&i)) {
                label = Some(format!("Before {}", util::file_name(t)));
            }
            info = Some(i);
        }
        resolved = prepare(&mut cfg, resolved.clone(), &log, &log_path, label.as_deref(), Some(&mut progress))?;
        let before_ids = match &target {
            Some(t) => journal::program_for_file(&cfg, Path::new(t), None, None),
            None => (program.clone().unwrap_or_default(), String::new()),
        };
        let program_id = program.clone().filter(|p| !p.is_empty()).unwrap_or_else(|| before_ids.0.clone());
        // The program's own additions: variables, and an id of its choosing.
        let mut extras = cfg.program_extras(&program_id);
        if let (Some(t), "proton") = (&target, resolved.kind.as_str()) {
            // A GOG game's fixes, as Steam's copy of it would get them (gog.rs).
            extras = gog::extras(&cfg, &extras, Path::new(t), &util::fetch);
        }
        if tool.as_deref() == Some("explorer") {
            // Asked for by name, it is Wine's window that is wanted (folders.rs).
            let map = extras.as_object_mut().unwrap();
            let mut env = match map.get("env") {
                Some(Json::Object(o)) => o.clone(),
                _ => Obj::new(),
            };
            env.insert(folders::OWN.into(), json!("1"));
            map.insert("env".into(), Json::Object(env));
        }
        let number = match &target {
            Some(t) => shortcuts::program_number(&cfg, Path::new(t), Some(&program_id)),
            None => layers::GAMEID_BASE,
        };
        let path_folders: Vec<PathBuf> = if path.is_some() {
            args.iter()
                .filter_map(|a| prefix::to_unix(&cfg, a))
                .filter(|p| util::exists(p))
                .map(|p| PathBuf::from(util::dirname(&util::pstr(&p))))
                .collect()
        } else {
            vec![]
        };
        let watched = journal::roots(&cfg, target.as_ref().map(|t| PathBuf::from(util::dirname(&util::real(t)))).as_deref());
        let others_before = active_runs(&cfg, Some(util::getpid()));
        let own_folders: Vec<String> = watched.iter().filter(|r| r.group == "folder").map(|r| util::pstr(&r.path)).collect();
        util::write_json(
            &me,
            &json!({"pid": util::getpid(), "program": program_id, "name": before_ids.1, "folders": own_folders,
                    "started": util::now(), "layer": resolved.layer, "path": resolved.path}),
        )?;
        let busy = prefix::server_alive(&cfg) || !others_before.is_empty();
        let store = extras.get("env").map(|e| util::s(e, "STORE")).filter(|s| !s.is_empty()).unwrap_or_else(|| "gog".into());
        if busy && target.is_some() && resolved.kind == "proton" && gog::fixes_for(&resolved, &util::s(&extras, "gameId"), &store) {
            // Proton runs a game's fixes only when it may wait for the prefix.
            let note = format!(
                "{} has fixes from umu ({}), which run only when no other Windows program is open. Close them and start it again to have them, or give it a Windows of its own in Settings > Compatibility > Installed programs.",
                launch.title,
                util::s(&extras, "gameId")
            );
            say(&note);
            let mut w = &log;
            let _ = w.write_all(format!("{note}\n").as_bytes());
            notify(&cfg, &format!("{} runs without its fixes", launch.title), &note, None, false);
        }
        let tracking = if tracked {
            Some((journal::scan_all(&cfg, &watched), registry::all_keys(&cfg.prefix), util::now_ns() - 50_000_000))
        } else {
            None
        };
        drop(lock);
        if let Some(t) = &target {
            if !util::is_writable(util::dirname(&util::real(t))) {
                // A mounted disc image, a write-protected drive: said, not
                // left to fail in silence.
                notify(
                    &cfg,
                    &format!("{} is in a folder that can't be written to", launch.title),
                    "If it saves beside itself, that will fail. Copy its folder somewhere in your home first.",
                    None,
                    false,
                );
            }
        }
        util::release_memory();
        // Timed by itself: getting ready can take a download, and settling a while.
        let launched = Instant::now();
        let (code, lasted) = {
            let _watcher = folders::Watcher::start(&cfg);
            let _entries = NewShortcuts::start(&cfg, &resolved);
            let mut show: Vec<PathBuf> = target.iter().map(PathBuf::from).collect();
            show.extend(path_folders);
            let stdout = if output_to_log() { Out::Log } else { Out::Inherit };
            let code = spawn(
                &cfg, &resolved, &launch.args, &launch.cwd, &log, number, Some(busy), &show, stdout, Out::Inherit, &extras, None, false,
            );
            let lasted = launched.elapsed().as_secs_f64();
            if !interrupted() {
                settle(&cfg, QUIET_WAIT);
            }
            (code, lasted)
        };
        if interrupted() {
            return Ok((130, lasted));
        }
        let _lock = locked(&cfg)?;
        if let Some((before, keys_before, since)) = tracking {
            let mut others: Vec<Json> = Vec::new();
            for r in others_before.into_iter().chain(active_runs(&cfg, Some(util::getpid()))) {
                let pid = r.get("pid").cloned();
                if let Some(slot) = others.iter_mut().find(|o| o.get("pid").cloned() == pid) {
                    *slot = r;
                } else {
                    others.push(r);
                }
            }
            record_run(&cfg, &RunFacts {
                resolved: &resolved, launch: &launch, program: program.as_deref(), before_ids: &before_ids, watched: &watched,
                before: &before, keys_before: &keys_before, since, others: &others, own_folders: &own_folders,
                digest: &digest, info: info.as_ref(), started, code,
            });
        }
        // The marker was written before the run and isn't now: by the time a
        // long run ends, another may have moved the prefix on. The entries
        // follow what the settings say today.
        shortcuts::sync(&cfg, &layers::resolve(&cfg, None, None, system));
        Ok((code, lasted))
    })();

    let _ = fs::remove_file(&me);
    if let Some(s) = &script {
        let _ = fs::remove_file(s);
    }
    progress.close();
    drop(log);
    let (code, lasted) = outcome?;
    if interrupted() {
        return Ok(130);
    }
    if code != 0 && script.is_none() {
        say(&format!("{} ended with exit code {code}. Log: {}", launch.title, log_path.display()));
        let reason = failure(&resolved, &log_path, lasted);
        if let Some(reason) = reason {
            if !explain(&log_path).is_empty() {
                say(&reason);
            }
            if !util::isatty(1) {
                notify(&cfg, &format!("{} didn't run", launch.title), &reason, Some(&log_path), true);
            }
        }
    }
    Ok(code)
}

fn mismatch_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r"wine client error:\w+: version mismatch").unwrap())
}

fn no_handler_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r"no application associated with the specified file|no Windows program configured to open this type").unwrap())
}

pub fn log_end(path: &Path) -> String {
    util::read_tail(path, 1 << 16)
}

/// What went wrong, in words, when the log's end shows something known.
pub fn explain(path: &Path) -> String {
    let text = log_end(path);
    if mismatch_re().is_match(&text) {
        return "Windows is still running under another version of Proton or Wine. Close every Windows program and try again, or close them all with: omarchy-windows-like compat kill".into();
    }
    if no_handler_re().is_match(&text) {
        return "Windows has no program that opens this kind of file.".into();
    }
    String::new()
}

/// What to tell about a run that ended with an error, or None when there is
/// nothing to tell: the program ran, and later left with a code of its own.
pub fn failure(resolved: &Resolved, log_path: &Path, lasted: f64) -> Option<String> {
    let known = explain(log_path);
    if !known.is_empty() {
        return Some(known);
    }
    let mut never_began = false;
    if resolved.kind == "proton" && lasted >= FAILED_SOON {
        // umu can spend minutes on its runtime before it fails.
        if let Ok(data) = fs::read(log_path) {
            never_began = !data.split(|b| *b == b'\n').any(|line| {
                let has = |n: &[u8]| line.windows(n.len()).any(|w| w == n);
                has(b"INFO: Running '") || has(b"Proton: ")
            });
        }
    }
    if lasted >= FAILED_SOON && !never_began {
        return None;
    }
    let tail = log_tail(log_path, 8);
    let chars: Vec<char> = tail.chars().collect();
    Some(chars[chars.len().saturating_sub(400)..].iter().collect())
}

pub fn log_tail(path: &Path, lines: usize) -> String {
    let Some(text) = util::read_text(path) else { return String::new() };
    let all: Vec<&str> = text.trim().lines().collect();
    all[all.len().saturating_sub(lines)..].join("\n")
}

/// Start's entries while a program runs, not only after: an installer can
/// leave something open when it is done (a launcher, the game itself), and
/// the run lasts as long as that does.
pub struct NewShortcuts {
    over: Arc<AtomicBool>,
}

impl NewShortcuts {
    pub const EVERY: f64 = 3.0;

    pub fn start(cfg: &Config, resolved: &Resolved) -> NewShortcuts {
        let over = Arc::new(AtomicBool::new(false));
        if cfg.of.is_empty() {
            let (cfg, resolved, flag) = (cfg.clone(), resolved.clone(), over.clone());
            std::thread::spawn(move || {
                let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| watch_shortcuts(&cfg, &resolved, &flag)));
                if let Err(e) = outcome {
                    // The sync after the run makes up for it.
                    let what = e.downcast_ref::<String>().cloned().or_else(|| e.downcast_ref::<&str>().map(|s| s.to_string()));
                    say(&format!("Start's entries could not be updated yet ({}).", what.unwrap_or_default()));
                }
            });
        }
        NewShortcuts { over }
    }
}

impl Drop for NewShortcuts {
    fn drop(&mut self) {
        self.over.store(true, Ordering::SeqCst);
    }
}

fn wait_over(over: &AtomicBool, seconds: f64) -> bool {
    let deadline = Instant::now() + Duration::from_secs_f64(seconds);
    while Instant::now() < deadline {
        if over.load(Ordering::SeqCst) {
            return true;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    over.load(Ordering::SeqCst)
}

fn shortcuts_there(cfg: &Config) -> Vec<(String, String)> {
    let mut found: Vec<(String, String)> = shortcuts::find_shortcuts(cfg).into_iter().map(|s| (s.path, s.target)).collect();
    found.sort();
    found
}

fn watch_shortcuts(cfg: &Config, resolved: &Resolved, over: &AtomicBool) {
    let mut synced = shortcuts_there(cfg);
    let mut last = synced.clone();
    while !wait_over(over, NewShortcuts::EVERY) {
        // Before an installer's Launch button hands the game to Galaxy.
        gog::without_admin(cfg);
        if !cfg.flag("shortcuts", true) {
            continue;
        }
        let now = shortcuts_there(cfg);
        // Once they have stopped changing: an installer makes them one by one.
        if now != synced && now == last {
            let Ok(_lock) = locked(cfg) else { return };
            if over.load(Ordering::SeqCst) {
                return;
            }
            shortcuts::sync(cfg, resolved);
            synced = now.clone();
        }
        last = now;
    }
}

/// What a run leaves to be recorded.
pub struct RunFacts<'a> {
    pub resolved: &'a Resolved,
    pub launch: &'a Launch,
    pub program: Option<&'a str>,
    pub before_ids: &'a (String, String),
    pub watched: &'a [journal::Root],
    pub before: &'a journal::Before,
    pub keys_before: &'a std::collections::BTreeSet<String>,
    pub since: i128,
    pub others: &'a [Json],
    pub own_folders: &'a [String],
    pub digest: &'a str,
    pub info: Option<&'a Info>,
    pub started: f64,
    pub code: i32,
}

/// Works out what the run created and whose it is, writes the run's
/// journal, and merges it into the program's record.
pub fn record_run(cfg: &Config, f: &RunFacts) -> Json {
    let target = f.launch.target.clone();
    let info = f.info.cloned().unwrap_or_default();
    let (mut files, mut folders_, changed) = journal::run_difference(cfg, f.watched, f.before, f.since);
    let keys_after = registry::all_keys(&cfg.prefix);
    let lowered: std::collections::HashSet<String> = f.keys_before.iter().map(|k| k.to_lowercase()).collect();
    let new_keys = registry::topmost(keys_after.into_iter().filter(|k| !lowered.contains(&k.to_lowercase())));
    let known = journal::records(cfg);
    let entries = journal::shown_entries(cfg);
    let installed: Vec<Entry> = entries.iter().filter(|e| !lowered.contains(&e.path.to_lowercase())).cloned().collect();
    let entry_of = |program: &str| entries.iter().find(|e| journal::id_for_entry(cfg, e, &known) == program).cloned();
    let (program, name, entry): (String, String, Option<Entry>) = if let Some(p) = f.program.filter(|p| !p.is_empty()) {
        let name = known
            .iter()
            .find(|r| util::s(r, "id") == p)
            .map(|r| util::s(r, "name"))
            .unwrap_or_else(|| p.to_string());
        (p.to_string(), name, entry_of(p))
    } else if !installed.is_empty() {
        let entry = main_entry(cfg, &installed, &files, Some(&info));
        (journal::id_for_entry(cfg, &entry, &known), entry.name.clone(), Some(entry))
    } else {
        let (mut program, mut name) = f.before_ids.clone();
        // An installer run again over a program already there: its files
        // change in that program's folder.
        let touched: Vec<&String> = files.iter().chain(changed.iter()).collect();
        for record in &known {
            let home = util::s(record, "installDir");
            if !home.is_empty()
                && installer_like(target.as_deref().unwrap_or(""), Some(&info))
                && touched.iter().any(|p| util::within(p, &home))
            {
                program = util::s(record, "id");
                let n = util::s(record, "name");
                name = if n.is_empty() { program.clone() } else { n };
            }
        }
        let entry = entry_of(&program);
        (program, name, entry)
    };

    let record = journal::load(cfg, &program);
    let mut home = record.as_ref().map(|r| util::s(r, "installDir")).unwrap_or_default();
    if home.is_empty() {
        home = entry.as_ref().map(|e| journal::install_dir(cfg, e)).unwrap_or_default();
    }
    let mut mine: Vec<String> = f.own_folders.to_vec();
    mine.push(home.clone());
    mine.retain(|m| !m.is_empty());
    let mut all = files.clone();
    all.extend(folders_.iter().cloned());
    let claimed: std::collections::HashSet<String> = journal::claim(cfg, &program, &name, &all, &mine, f.others).into_iter().collect();
    files.retain(|p| claimed.contains(p));
    folders_.retain(|p| claimed.contains(p));
    let run = json!({
        "id": format!("{}-{}", util::strftime("%Y%m%d-%H%M%S", f.started as i64), util::getpid()),
        "program": program,
        "file": target.clone().unwrap_or_default(),
        "sha256": f.digest,
        "arguments": f.launch.args.iter().skip(1).cloned().collect::<Vec<_>>(),
        "layer": f.resolved.layer,
        "layerVersion": f.resolved.name,
        "started": f.started as i64,
        "ended": util::now_secs(),
        "exit": f.code,
        "added": files,
        "folders": folders_,
        "changed": changed,
        "registry": new_keys,
    });
    journal::write_run(cfg, &run);
    if record.is_none() && files.is_empty() && folders_.is_empty() && installed.is_empty() {
        return run;
    }
    let mut record = match record {
        Some(r) => r,
        None => {
            // A program run in place is known by what it calls itself, when it says.
            let shown = if entry.is_some() || info.name.is_empty() { name.clone() } else { info.name.clone() };
            let mut r = journal::new_record(&program, &shown);
            let m = r.as_object_mut().unwrap();
            m.insert("publisher".into(), json!(info.publisher));
            m.insert("version".into(), json!(info.version));
            r
        }
    };
    {
        let m = record.as_object_mut().unwrap();
        if let Some(e) = &entry {
            let install_dir = if home.is_empty() { util::s(&Json::Object(m.clone()), "installDir") } else { home.clone() };
            let publisher = if e.publisher.is_empty() { util::text_of(m.get("publisher")) } else { e.publisher.clone() };
            let version = if e.version.is_empty() { util::text_of(m.get("version")) } else { e.version.clone() };
            m.insert("name".into(), json!(e.name));
            m.insert("uninstallKey".into(), json!(e.path));
            m.insert("installDir".into(), json!(install_dir));
            m.insert("publisher".into(), json!(publisher));
            m.insert("version".into(), json!(version));
            if let (false, Some(t)) = (installed.is_empty(), &target) {
                let sum = if f.digest.is_empty() { pe::sha256(Path::new(t)).unwrap_or_default() } else { f.digest.to_string() };
                m.insert("installer".into(), json!({"path": t, "sha256": sum}));
            }
        } else if let Some(t) = &target {
            if !m.get("uninstallKey").map(util::truthy).unwrap_or(false) {
                m.insert("exe".into(), json!(util::real(t)));
            }
        }
        if !m.get("installDir").map(util::truthy).unwrap_or(false) {
            m.insert("installDir".into(), json!(guess_install_dir(cfg, &files)));
        }
        let mut in_place: Vec<Json> = m.get("inPlace").and_then(Json::as_array).cloned().unwrap_or_default();
        for folder in f.own_folders {
            if !in_place.iter().any(|p| p.as_str() == Some(folder.as_str())) {
                in_place.push(json!(folder));
            }
        }
        m.insert("inPlace".into(), Json::Array(in_place));
        m.insert("layer".into(), json!(f.resolved.layer));
        m.insert("layerVersion".into(), json!(f.resolved.name));
    }
    journal::merge_run(cfg, &mut record, &run);
    run
}

/// Of the Uninstall entries a run added, the program's own: not one of the
/// runtimes an installer brings along (Visual C++, DirectX, .NET), then the
/// one whose folder took most of the run's new files, then the one named
/// like the installer. A GOG installer adds the game and two Visual C++ 2005
/// entries, in no particular order.
pub fn main_entry(cfg: &Config, installed: &[Entry], files: &[String], info: Option<&Info>) -> Entry {
    let words: std::collections::HashSet<String> = journal::name_words(&info.map(|i| i.name.clone()).unwrap_or_default()).into_iter().collect();
    let score = |entry: &Entry| {
        let home = journal::install_dir(cfg, entry);
        let inside = files.iter().filter(|p| !home.is_empty() && util::within(p, &home)).count();
        let shared = journal::name_words(&entry.name).into_iter().collect::<std::collections::HashSet<_>>().intersection(&words).count();
        (!supporting_re().is_match(&entry.name), inside, shared)
    };
    let mut best = installed[0].clone();
    let mut best_score = score(&best);
    for e in &installed[1..] {
        let s = score(e);
        if s > best_score {
            best = e.clone();
            best_score = s;
        }
    }
    best
}

/// The folder under Programs most of a run's new files went into.
pub fn guess_install_dir(cfg: &Config, files: &[String]) -> String {
    let x86 = util::real(cfg.programs_x86());
    let mut counts: indexmap::IndexMap<String, usize> = indexmap::IndexMap::new();
    for root in [x86.clone(), util::real(cfg.folder("programs"))] {
        for path in files {
            if let Some(rest) = path.strip_prefix(&format!("{root}/")) {
                let top = rest.split('/').next().unwrap_or("");
                let folder = format!("{root}/{top}");
                if folder != x86 && Path::new(&folder).is_dir() {
                    *counts.entry(folder).or_insert(0) += 1;
                }
            }
        }
        if !counts.is_empty() {
            break;
        }
    }
    let mut best: Option<(&String, usize)> = None;
    for (k, v) in &counts {
        if best.map(|b| *v > b.1).unwrap_or(true) {
            best = Some((k, *v));
        }
    }
    best.map(|b| b.0.clone()).unwrap_or_default()
}

/// Winetricks: umu's own for Proton when given verbs, the system's
/// otherwise (pointed at the layer's Wine).
pub fn winetricks(cfg: &mut Config, resolved: Resolved, args: &[String]) -> Result<i32> {
    let (log_path, log) = open_log(cfg, "winetricks")?;
    let resolved = {
        let _lock = locked(cfg)?;
        prepare(cfg, resolved, &log, &log_path, None, None)?
    };
    let stdout = if output_to_log() { Out::Log } else { Out::Inherit };
    if resolved.kind == "proton" && !args.is_empty() {
        let mut all = vec!["winetricks".to_string()];
        all.extend(args.iter().cloned());
        let code = spawn(cfg, &resolved, &all, &util::pstr(&cfg.home), &log, layers::GAMEID_BASE, None, &[], stdout, Out::Inherit, &json!({}), None, false);
        return Ok(winetricks_ended(cfg, code, args, &log_path));
    }
    let Some(binary) = util::which("winetricks", None) else {
        return Err(refused!("winetricks is not installed. Run: omarchy-windows-like compat install"));
    };
    let mut env = layers::build_env(cfg, &resolved, None, layers::GAMEID_BASE, in_use(cfg), &[], &json!({}));
    let wine = resolved.wine.clone().or_else(|| {
        ["files", "dist"]
            .iter()
            .map(|sub| Path::new(&resolved.path).join(sub).join("bin").join("wine"))
            .find(|p| p.exists())
            .map(util::pstr)
    });
    if let Some(w) = wine {
        env.insert("WINE".into(), w);
    }
    if let Some(server) = resolved.wineserver() {
        env.insert("WINESERVER".into(), server);
    }
    let mut cmd = util::command(&binary, args, &env);
    cmd.stdout(match stdout {
        Out::Log => log.try_clone().map(Stdio::from).unwrap_or_else(|_| Stdio::null()),
        _ => Stdio::inherit(),
    });
    cmd.stderr(log.try_clone().map(Stdio::from).unwrap_or_else(|_| Stdio::null()));
    let code = cmd.status().map(util::exit_code).unwrap_or(127);
    Ok(winetricks_ended(cfg, code, args, &log_path))
}

pub fn winetricks_ended(cfg: &Config, code: i32, args: &[String], log_path: &Path) -> i32 {
    // Without verbs it is a window, which says what went wrong itself.
    if code != 0 && !args.is_empty() {
        say(&format!("winetricks ended with exit code {code}. Log: {}", log_path.display()));
        if !util::isatty(1) {
            let explained = explain(log_path);
            let body = if explained.is_empty() {
                let tail = log_tail(log_path, 8);
                let chars: Vec<char> = tail.chars().collect();
                chars[chars.len().saturating_sub(400)..].iter().collect()
            } else {
                explained
            };
            notify(cfg, &format!("winetricks {} failed", args.join(" ")), &body, Some(log_path), true);
        }
    }
    code
}

// ---------- Uninstalling ----------

/// An Uninstall entry's command as Windows arguments. Silent picks the quiet
/// form when the entry has one, and otherwise the switch its kind of
/// installer takes.
pub fn uninstall_command(entry: &Entry, silent: bool) -> Vec<String> {
    let line = if silent && !entry.quiet.is_empty() {
        entry.quiet.clone()
    } else if !entry.uninstall.is_empty() {
        entry.uninstall.clone()
    } else {
        entry.quiet.clone()
    };
    let line = line.trim().to_string();
    let mut args = if !line.starts_with('"') {
        // Unquoted, the program is everything up to .exe, spaces and all.
        let re = Regex::new(r"(?i)^(.*?\.exe)(\s+.*)?$").unwrap();
        match re.captures(&line) {
            Some(m) => {
                let mut a = vec![m[1].to_string()];
                a.extend(lnk::split_arguments(m.get(2).map(|g| g.as_str()).unwrap_or("")));
                a
            }
            None => lnk::split_arguments(&line),
        }
    } else {
        lnk::split_arguments(&line)
    };
    if args.is_empty() {
        return args;
    }
    let name = args[0].replace('/', "\\").rsplit('\\').next().unwrap_or("").to_lowercase();
    if name == "msiexec.exe" || name == "msiexec" {
        // Entries often say /I (change); removing is /X.
        let mut out = vec!["msiexec".to_string()];
        for a in &args[1..] {
            let swapped = if a.len() >= 3 && a[..2].eq_ignore_ascii_case("/i") && a[2..].starts_with('{') {
                format!("/x{}", &a[2..])
            } else {
                a.clone()
            };
            out.push(swapped);
        }
        args = out;
        if silent && !args.iter().any(|a| a.to_lowercase().starts_with("/q")) {
            args.push("/qn".into());
        }
    } else if silent && !(!entry.quiet.is_empty() && line == entry.quiet.trim()) {
        if Regex::new(r"^unins\d+\.exe$").unwrap().is_match(&name) {
            args.extend(["/VERYSILENT".to_string(), "/NORESTART".to_string()]);
        } else {
            args.push("/S".into());
        }
    }
    args
}

/// A .reg file that deletes keys, for regedit to apply.
pub fn registry_file(keys: &[String]) -> String {
    let mut lines = vec!["REGEDIT4".to_string(), String::new()];
    for key in keys {
        let (hive, rest) = key.split_once('\\').unwrap_or((key.as_str(), ""));
        let long = match hive.to_uppercase().as_str() {
            "HKLM" => "HKEY_LOCAL_MACHINE".to_string(),
            "HKCU" => "HKEY_CURRENT_USER".to_string(),
            _ => hive.to_string(),
        };
        lines.push(format!("[-{long}\\{rest}]"));
        lines.push(String::new());
    }
    lines.join("\r\n")
}

/// Deletes keys through the layer, for when a wineserver holds the files.
pub fn delete_registry(cfg: &Config, resolved: &Resolved, keys: &[String]) -> usize {
    let mut resolved = resolved.clone();
    if let Some(live) = prefix::live_build(cfg) {
        if live.here && !prefix::serves(cfg, &live, &resolved) {
            // Only the build that is running can talk to it.
            resolved = live.as_layer(&resolved.layer);
        }
    }
    let Ok((_, log)) = open_log(cfg, "registry") else { return 0 };
    let temp = cfg.folder("temp");
    if fs::create_dir_all(&temp).is_err() {
        return 0;
    }
    let file = temp.join(format!("tmp{}-{}.reg", util::getpid(), util::now_ns() % 1_000_000_000));
    if fs::write(&file, registry_file(keys)).is_err() {
        return 0;
    }
    let code = quiet_spawn(cfg, &resolved, vec!["regedit".into(), "/S".into(), prefix::to_windows(cfg, &file)], &log, None);
    let _ = fs::remove_file(&file);
    if code == 0 { keys.len() } else { 0 }
}

pub fn find_entry(cfg: &Config, program: &str) -> Option<Entry> {
    let known = journal::records(cfg);
    journal::shown_entries(cfg).into_iter().find(|e| journal::id_for_entry(cfg, e, &known) == program)
}

/// Runs the program's own uninstaller, then (asked for) removes what it
/// left of what was recorded. Returns {uninstalled, removed}.
pub fn uninstall(cfg: &Config, program: &str, leftovers: bool, silent: bool, system: &dyn System) -> Result<Json> {
    let mut cfg = cfg.clone();
    let mut resolved = layers::resolve(&cfg, None, None, system);
    let entry = find_entry(&cfg, program);
    let record = journal::load(&cfg, program);
    if entry.is_none() && record.is_none() {
        return Err(refused!("There is no program {program}."));
    }
    let mut uninstalled = entry.is_none();
    if let Some(entry) = &entry {
        check_layer(&resolved)?;
        let args = uninstall_command(entry, silent);
        if args.is_empty() {
            return Err(refused!("{} has no uninstaller.", entry.name));
        }
        let exe = if args[0].chars().nth(1) == Some(':') { prefix::to_unix(&cfg, &args[0]) } else { None };
        let (log_path, log) = open_log(&cfg, &format!("uninstall-{program}"))?;
        {
            let _lock = locked(&cfg)?;
            resolved = prepare(&mut cfg, resolved, &log, &log_path, Some(&format!("Before uninstalling {}", entry.name)), None)?;
        }
        let me = cfg.state.join("active").join(format!("{}.json", util::getpid()));
        util::write_json(
            &me,
            &json!({"pid": util::getpid(), "program": program, "name": entry.name, "folders": [], "started": util::now(),
                    "layer": resolved.layer, "path": resolved.path}),
        )?;
        let cwd = match &exe {
            Some(e) if e.is_file() => util::dirname(&util::pstr(e)),
            _ => util::pstr(&cfg.home),
        };
        let number = match &exe {
            Some(e) => shortcuts::program_number(&cfg, e, Some(program)),
            None => layers::GAMEID_BASE,
        };
        spawn(&cfg, &resolved, &args, &cwd, &log, number, None, &[], Out::Inherit, Out::Inherit, &json!({}), None, false);
        // Uninstallers hand over to a copy of themselves and return at once:
        // done is when the prefix is quiet, or the entry is gone.
        let deadline = Instant::now() + Duration::from_secs(120);
        while !settle(&cfg, 2.0) && Instant::now() < deadline && find_entry(&cfg, program).is_some() {}
        let _ = fs::remove_file(&me);
        {
            let _lock = locked(&cfg)?;
            shortcuts::sync(&cfg, &resolved);
        }
        uninstalled = find_entry(&cfg, program).is_none();
    }
    let record = journal::load(&cfg, program);
    if uninstalled && cfg.environment.is_empty() && util::truthy(cfg.program_extras(program).get("environment").unwrap_or(&Json::Null)) {
        if let Err(refusal) = own_off(&cfg, program) {
            say(refusal.message());
        }
    }
    let mut removed = Json::Null;
    if leftovers && record.is_some() && uninstalled {
        // Everything that may go: each removable group of what is left.
        let keys: Vec<String> = journal::REMOVABLE.iter().map(|k| k.to_string()).collect();
        removed = remove_leftovers(&cfg, program, &keys, system)?;
    }
    Ok(json!({"uninstalled": uninstalled, "removed": removed}))
}

/// Removes the named groups of what a program left behind.
pub fn remove_leftovers(cfg: &Config, program: &str, keys: &[String], system: &dyn System) -> Result<Json> {
    let Some(mut record) = journal::load(cfg, program) else {
        return Err(refused!("Nothing is recorded for {program}."));
    };
    let resolved = layers::resolve(cfg, None, None, system);
    let delete = |names: &[String]| delete_registry(cfg, &resolved, names);
    let removed = journal::remove_groups(cfg, &mut record, keys, Some(&delete));
    let _lock = locked(cfg)?;
    shortcuts::sync(cfg, &resolved);
    Ok(removed)
}

/// A name an environment can have, made from a program's.
pub fn environment_name(text: &str) -> String {
    let slug: String = journal::slug(text).chars().take(32).collect();
    let name = slug.trim_matches('-').to_string();
    if !name.is_empty() && name != "program" { name } else { "windows".into() }
}

/// A separate Windows of this name (or the one there already), starting
/// from the layer and version in use now. Returns its configuration.
pub fn create_environment(cfg: &Config, name: &str, of: &str) -> Result<Config> {
    if !config::valid_name(name) {
        return Err(refused!("\"{name}\" can't be an environment's name: small letters, digits and dashes only."));
    }
    let mut separate = cfg.for_environment(name);
    if !separate.environment_file().is_file() {
        let mut version = cfg.text("version", "latest");
        if version == "latest" {
            // The one that is the latest now, by name. Wine has only the one,
            // and with none downloaded yet the first run says which.
            let now = layers::resolve_cfg(cfg);
            if (layers::family(&now.layer).is_some() || now.layer == "proton-steam") && !now.path.is_empty() {
                version = now.name.clone();
            }
        }
        let mut values = vec![
            ("layer", json!(cfg.text("layer", "proton"))),
            ("version", json!(version)),
            ("customPath", cfg.get("customPath", json!(""))),
            ("created", json!(util::now_secs())),
        ];
        if !of.is_empty() {
            values.push(("of", json!(of)));
        }
        separate.set_environment(&values)?;
    }
    Ok(separate)
}

/// Removes a separate Windows: its prefix, its programs' records and their
/// entries. What its programs put in your own folders stays.
pub fn remove_environment(cfg: &Config, name: &str) -> Result<()> {
    let separate = cfg.for_environment(name);
    if name.is_empty() || !separate.environment_file().is_file() {
        return Err(refused!("There is no environment called {name}."));
    }
    if in_use(&separate) {
        return Err(refused!("Programs are running in {name}. Close them first."));
    }
    shortcuts::remove_entries(&separate);
    util::rmtree(&separate.state);
    util::rmtree(cfg.environments.join(name));
    let mut shared = cfg.for_environment("");
    if !separate.of.is_empty() && util::s(&shared.program_extras(&separate.of), "environment") == name {
        shared.set_program(&separate.of, &[("environment", Json::Null)])?;
    }
    Ok(())
}

// ---------- A game's own Windows ----------

/// The Windows of its own a program of the shared Windows was given.
pub fn own_windows(cfg: &Config, target: &str, program: Option<&str>) -> Option<Config> {
    let any = match cfg.c.get("programs") {
        Some(Json::Object(o)) => o.values().any(|p| p.get("environment").map(util::truthy).unwrap_or(false)),
        _ => false,
    };
    if !cfg.environment.is_empty() || !any {
        return None;
    }
    let program = match program.filter(|p| !p.is_empty()) {
        Some(p) => p.to_string(),
        None => journal::program_for_file(cfg, Path::new(target), None, None).0,
    };
    let name = util::s(&cfg.program_extras(&program), "environment");
    if name.is_empty() || !cfg.environment_names().contains(&name) {
        return None;
    }
    let own = cfg.for_environment(&name);
    (own.of == program).then_some(own)
}

/// Gives a program of the shared Windows a Windows of its own: a copy of the
/// shared one as it is now. The registry is copied; Program Files, AppData
/// and the rest stay the same folders, so it finds its files, its settings,
/// its saves and other games as before. It can then have its own Proton, and
/// Proton's fixes whatever else is open.
pub fn own_on(cfg: &Config, program: &str) -> Result<String> {
    let listed = if cfg.environment.is_empty() {
        journal::programs(cfg).into_iter().find(|p| util::s(p, "id") == program)
    } else {
        None
    };
    let Some(listed) = listed.filter(|_| prefix::exists(cfg)) else {
        return Err(refused!("There is no program {program} in the shared Windows."));
    };
    let shown = util::s(&listed, "name");
    let has = util::s(&cfg.program_extras(program), "environment");
    if !has.is_empty() && cfg.environment_names().contains(&has) {
        return Err(refused!("{shown} has a Windows of its own already."));
    }
    if in_use(cfg) {
        return Err(refused!("Windows programs are running. Close them first: what is copied has to be at rest."));
    }
    let base = environment_name(&shown);
    let (mut name, mut n) = (base.clone(), 1);
    while cfg.environment_names().contains(&name) || cfg.environments.join(&name).exists() {
        n += 1;
        name = format!("{base}-{n}");
    }
    let _lock = locked(cfg)?;
    let own = create_environment(cfg, &name, program)?;
    let mut cmd = Command::new("cp");
    cmd.args(["-a", "--reflink=auto"]).arg(&cfg.prefix).arg(&own.prefix);
    let (code, _, err) = util::run_capture(cmd, None)?;
    if code != 0 {
        util::rmtree(cfg.environments.join(&name));
        let last = err.trim().lines().last().unwrap_or("the copy failed").to_string();
        return Err(refused!("Windows could not be copied: {last}"));
    }
    // umu's way in from the prefix's own folder names the folder it was made in.
    let pfx = own.prefix.join("pfx");
    if util::is_link(&pfx) {
        let _ = fs::remove_file(&pfx);
    }
    let mut shared = cfg.clone();
    shared.set_program(program, &[("environment", json!(name))])?;
    Ok(name)
}

/// Back to the shared Windows. The copy goes; files and saves are shared.
pub fn own_off(cfg: &Config, program: &str) -> Result<()> {
    let name = util::s(&cfg.program_extras(program), "environment");
    if name.is_empty() {
        return Err(refused!("{program} is in the shared Windows already."));
    }
    if cfg.environment_names().contains(&name) {
        remove_environment(cfg, &name)?;
    }
    let mut shared = cfg.clone();
    shared.set_program(program, &[("environment", Json::Null)])?;
    Ok(())
}

/// Takes an install back from its record, without its uninstaller.
pub fn undo(cfg: &Config, program: &str, system: &dyn System) -> Result<Json> {
    let Some(record) = journal::load(cfg, program) else {
        return Err(refused!("Nothing is recorded for {program}."));
    };
    let resolved = layers::resolve(cfg, None, None, system);
    let delete = |keys: &[String]| delete_registry(cfg, &resolved, keys);
    let removed = journal::remove_recorded(cfg, &record, false, Some(&delete));
    let _lock = locked(cfg)?;
    shortcuts::sync(cfg, &resolved);
    Ok(removed)
}
