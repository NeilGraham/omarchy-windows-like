//! Folders opened by Windows programs, in Files. "Open folder" and "Show in
//! folder" start Wine's explorer.exe, whose window shows Windows' view of the
//! disk. While a program runs, the runner watches that file: when it is opened a
//! new explorer.exe is starting, and one that was asked for a folder is stopped
//! and the real folder is shown in the desktop's file manager instead (the
//! file itself, for "Show in folder").
//!
//! Nothing in the Windows system is replaced: the same explorer.exe also holds
//! every session's desktop, and that one, like any other use of it, is left
//! alone. So is run --tool explorer. compatibility.openFolders turns it off.
//!
use std::collections::{HashMap, HashSet};
use std::ffi::CString;
use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};

use regex::Regex;

use crate::config::Config;
use crate::prefix;
use crate::util::{self, truthy, Json, Lock};

/// In the environment of an explorer.exe that is wanted for itself.
pub const OWN: &str = "OWL_EXPLORER";
pub const IN_OPEN: u32 = 0x20;
/// How long after the file is opened its process is looked for.
pub const LOOK_FOR: f64 = 3.0;
/// What opens a folder may stay for as long as its window does. One that hasn't
/// given up after this long has it.
pub const GIVES_UP_IN: f64 = 2.0;

pub fn enabled(cfg: &Config) -> bool {
    let shown = |k: &str| cfg.env.get(k).is_some_and(|v| !v.is_empty());
    truthy(&cfg.get("openFolders", Json::Bool(true))) && (shown("WAYLAND_DISPLAY") || shown("DISPLAY"))
}

fn regex(cell: &'static OnceLock<Regex>, pattern: &str) -> &'static Regex {
    cell.get_or_init(|| Regex::new(pattern).unwrap())
}

/// What an explorer.exe's command line asks for: ("item", path) to show a
/// file in its folder, ("folder", path), ("link", address), or None when it
/// is something for Wine's own.
pub fn wanted(cfg: &Config, argv: &[String]) -> Option<(String, String)> {
    static LINK: OnceLock<Regex> = OnceLock::new();
    static SELECT: OnceLock<Regex> = OnceLock::new();
    static SWITCHES: OnceLock<Regex> = OnceLock::new();
    static FILE: OnceLock<Regex> = OnceLock::new();
    let mut text = argv.get(1..).unwrap_or(&[]).join(" ").trim().to_string();
    if regex(&LINK, r#"(?i)^"?https?://"#).is_match(&text) {
        return Some(("link".into(), text.trim_matches('"').to_string()));
    }
    let chosen = regex(&SELECT, r"(?i)^(?:/[en],\s*)*/select,?\s*(.+)$").captures(&text).map(|m| m[1].to_string());
    if chosen.is_none() {
        // /e, /n, /root, and the like come before the folder.
        text = regex(&SWITCHES, r"(?i)^(?:/(?:e|n|root|separate)\b,?\s*)+").replace(&text, "").into_owned();
    }
    let mut path = chosen.as_deref().unwrap_or(&text).trim().trim_matches('"').trim().to_string();
    if path.to_lowercase().starts_with("file:") {
        path = util::unquote(&regex(&FILE, r"(?i)^file:/*").replace(&path, ""));
        if path.chars().nth(1) != Some(':') {
            path = format!("Z:/{path}");
        }
    }
    if path.is_empty() {
        return None;
    }
    let unix = prefix::to_unix(cfg, &path)?;
    let mut real = util::real(&unix);
    if chosen.is_some() {
        if util::exists(&real) {
            return Some(("item".into(), real));
        }
        real = util::dirname(&real);
    }
    util::is_dir(&real).then(|| ("folder".into(), real))
}

/// Shows it on the desktop. Returns whether something took it. What is
/// started is left to itself: it can be the file manager's own window.
pub fn show(cfg: &Config, kind: &str, what: &str) -> bool {
    show_within(cfg, kind, what, GIVES_UP_IN)
}

/// show, with what opens it given this long to give up.
pub fn show_within(cfg: &Config, kind: &str, what: &str, gives_up_in: f64) -> bool {
    let run = |command: &[&str]| -> bool {
        let args: Vec<String> = command[1..].iter().map(|a| a.to_string()).collect();
        let Ok(mut child) = util::detach(util::command(command[0], &args, &cfg.env)) else { return false };
        match util::wait_timeout(&mut child, gives_up_in) {
            Ok(Some(code)) => code == 0,
            Ok(None) => true,
            Err(_) => false,
        }
    };
    let mut what = what.to_string();
    if kind == "item" {
        let name = "org.freedesktop.FileManager1";
        let uri = format!("file://{}", util::quote(&what));
        if run(&["busctl", "--user", "call", name, "/org/freedesktop/FileManager1", name, "ShowItems", "ass", "1", &uri, ""]) {
            return true;
        }
        what = util::dirname(&what);
    }
    run(&["xdg-open", &what])
}

/// Watches one prefix from a thread, for as long as a run lasts. Of several
/// runs in a prefix one watches; another takes over when it ends.
pub struct Watcher {
    over: Arc<AtomicBool>,
}

impl Watcher {
    pub fn start(cfg: &Config) -> Watcher {
        let over = Arc::new(AtomicBool::new(false));
        if enabled(cfg) && util::which("xdg-open", cfg.env.get("PATH").map(String::as_str)).is_some() {
            let watching = Watching { cfg: cfg.clone(), over: over.clone() };
            // Left to itself, as a daemon thread is: it sees over and ends.
            let _ = std::thread::Builder::new().name("folders".into()).spawn(move || watching.watch());
        }
        Watcher { over }
    }
}

impl Drop for Watcher {
    fn drop(&mut self) {
        self.over.store(true, Ordering::SeqCst);
    }
}

/// An inotify descriptor, closed when dropped.
struct Inotify(i32);

impl Drop for Inotify {
    fn drop(&mut self) {
        // SAFETY: the descriptor is ours (from inotify_init1) and closed once.
        unsafe { libc::close(self.0) };
    }
}

/// Whether the descriptor has something to read within ms.
fn readable(fd: i32, ms: i32) -> bool {
    let mut poll = libc::pollfd { fd, events: libc::POLLIN, revents: 0 };
    // SAFETY: poll reads and writes the one pollfd given.
    let n = unsafe { libc::poll(&mut poll, 1, ms) };
    n > 0 && poll.revents & libc::POLLIN != 0
}

/// What the watching thread holds.
struct Watching {
    cfg: Config,
    over: Arc<AtomicBool>,
}

impl Watching {
    fn is_over(&self) -> bool {
        self.over.load(Ordering::SeqCst)
    }

    /// over.wait(seconds): back as soon as it is over.
    fn wait(&self, seconds: f64) {
        let until = Instant::now() + Duration::from_secs_f64(seconds);
        while !self.is_over() && Instant::now() < until {
            std::thread::sleep(Duration::from_millis(50));
        }
    }

    fn watch(&self) {
        // Without it, folders open in Wine's window.
        if fs::create_dir_all(&self.cfg.state).is_err() {
            return;
        }
        let lock_file = self.cfg.state.join("folders.lock");
        let mut _lock: Option<Lock> = None;
        while !self.is_over() {
            match Lock::try_exclusive(&lock_file) {
                Ok(Some(held)) => {
                    _lock = Some(held);
                    break;
                }
                Ok(None) => self.wait(2.0),
                Err(_) => return,
            }
        }
        if !self.is_over() {
            self.listen();
        }
    }

    fn files(&self) -> Vec<PathBuf> {
        let windows = self.cfg.drive_c().join("windows");
        [windows.join("system32/explorer.exe"), windows.join("syswow64/explorer.exe"), windows.join("explorer.exe")]
            .into_iter()
            .filter(|p| p.exists())
            .collect()
    }

    fn listen(&self) {
        // SAFETY: inotify_init1 takes flags and returns a new descriptor or -1.
        let fd = unsafe { libc::inotify_init1(libc::IN_NONBLOCK | libc::IN_CLOEXEC) };
        if fd < 0 {
            return;
        }
        let fd = Inotify(fd);
        // Windows of files that are open already stay.
        let mut seen: HashSet<i64> = self.explorers(&HashSet::new()).into_iter().map(|(pid, _)| pid).collect();
        while !self.is_over() {
            // Again each time round: a layer's update puts new files in place.
            for path in self.files() {
                let Ok(name) = CString::new(path.as_os_str().as_bytes()) else { continue };
                // SAFETY: a valid descriptor and a NUL-terminated path.
                unsafe { libc::inotify_add_watch(fd.0, name.as_ptr(), IN_OPEN) };
            }
            if readable(fd.0, 2000) {
                drain(fd.0);
                let mut until = Instant::now() + Duration::from_secs_f64(LOOK_FOR);
                while Instant::now() < until && !self.is_over() {
                    self.look(&mut seen);
                    std::thread::sleep(Duration::from_millis(50));
                    if readable(fd.0, 0) {
                        drain(fd.0);
                        until = Instant::now() + Duration::from_secs_f64(LOOK_FOR);
                    }
                }
            }
        }
    }

    /// (pid, command line) of each explorer.exe of this prefix not seen yet.
    fn explorers(&self, seen: &HashSet<i64>) -> Vec<(i64, Vec<String>)> {
        let home = util::realpath(&self.cfg.prefix);
        let mut found = Vec::new();
        for entry in util::list_dir("/proc").unwrap_or_default() {
            if entry.is_empty() || !entry.bytes().all(|b| b.is_ascii_digit()) {
                continue;
            }
            let Ok(pid) = entry.parse::<i64>() else { continue };
            if seen.contains(&pid) {
                continue;
            }
            let Ok(raw) = fs::read(format!("/proc/{entry}/cmdline")) else { continue };
            let first: Vec<u8> = raw.split(|b| *b == 0).next().unwrap_or(&[]).to_ascii_lowercase();
            let windows: Vec<u8> = first.iter().map(|b| if *b == b'/' { b'\\' } else { *b }).collect();
            if !windows.ends_with(b"explorer.exe") || first.first() == Some(&b'/') {
                continue;
            }
            let Ok(environ) = fs::read(format!("/proc/{entry}/environ")) else { continue };
            let env: HashMap<&[u8], &[u8]> = environ
                .split(|b| *b == 0)
                .filter_map(|v| v.iter().position(|b| *b == b'=').map(|i| (&v[..i], &v[i + 1..])))
                .collect();
            let place = util::lossy(env.get(&b"WINEPREFIX"[..]).copied().unwrap_or(b""));
            if !place.is_empty() && util::realpath(&place) == home && !env.contains_key(OWN.as_bytes()) {
                found.push((pid, prefix::split_cmdline(&raw)));
            }
        }
        found
    }

    fn look(&self, seen: &mut HashSet<i64>) {
        for (pid, argv) in self.explorers(seen) {
            seen.insert(pid);
            let found = if prefix::is_background(&argv) { None } else { wanted(&self.cfg, &argv) };
            let Some((kind, what)) = found else { continue };
            // Held still until Files has it; let go again if it can't be had.
            if util::kill(pid, libc::SIGSTOP).is_ok() {
                let shown = show(&self.cfg, &kind, &what);
                let _ = util::kill(pid, if shown { libc::SIGKILL } else { libc::SIGCONT });
            }
        }
    }
}

/// Reads all there is, so the next poll waits for more.
fn drain(fd: i32) {
    let mut buf = [0u8; 4096];
    loop {
        // SAFETY: read writes at most buf.len() bytes into buf.
        let n = unsafe { libc::read(fd, buf.as_mut_ptr() as *mut libc::c_void, buf.len()) };
        if n <= 0 {
            break;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Sandbox;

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

    #[test]
    fn folders_windows_programs_open() {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        fake_prefix(&cfg);
        prefix::ensure_links(&cfg).unwrap();
        let place = cfg.folder("programs").join("My App");
        fs::create_dir_all(&place).unwrap();
        fs::write(place.join("a b.txt"), "x").unwrap();
        let ask = |args: &[&str]| {
            let mut argv = vec!["C:\\windows\\explorer.exe".to_string()];
            argv.extend(args.iter().map(|a| a.to_string()));
            wanted(&cfg, &argv)
        };
        let item = Some(("item".to_string(), util::real(place.join("a b.txt"))));
        let folder = Some(("folder".to_string(), util::real(&place)));
        let inside = "C:\\Program Files\\My App";
        assert_eq!(ask(&[&format!("/select,{inside}\\a b.txt")]), item);
        assert_eq!(ask(&["/select,", &format!("{inside}\\a b.txt")]), item);
        assert_eq!(ask(&["/select,C:\\Program", "Files\\My", "App\\a", "b.txt"]), item);
        assert_eq!(ask(&[&format!("/e,/select,\"{inside}\\a b.txt\"")]), item);
        assert_eq!(ask(&[&format!("/select,{inside}\\gone.txt")]), folder);
        assert_eq!(ask(&[inside]), folder);
        assert_eq!(ask(&[&format!("/e,{inside}\\")]), folder);
        assert_eq!(ask(&[&format!("file:///{inside}").replace('\\', "/").replace(' ', "%20")]), folder);
        assert_eq!(ask(&["https://example.com/"]), Some(("link".to_string(), "https://example.com/".to_string())));
        let a_file = format!("{inside}\\a b.txt");
        let others: [&[&str]; 6] = [&[], &["/desktop"], &["/desktop=shell,800x600", "x.exe"], &["shell:downloads"], &[&a_file], &["C:\\nowhere"]];
        for other in others {
            assert_eq!(ask(other), None, "{other:?}");
        }
    }

    #[test]
    fn a_file_manager_that_stays_has_the_folder() {
        let sb = Sandbox::new();
        let mut cfg = sb.cfg();
        let bin = sb.home.join("bin");
        fs::create_dir_all(&bin).unwrap();
        let opener = |body: &str| {
            use std::os::unix::fs::PermissionsExt;
            fs::write(bin.join("xdg-open"), format!("#!/bin/sh\n{body}\n")).unwrap();
            fs::set_permissions(bin.join("xdg-open"), fs::Permissions::from_mode(0o755)).unwrap();
        };
        cfg.env.insert("PATH".into(), format!("{}:/usr/bin", util::pstr(&bin)));
        let home = util::pstr(&sb.home);
        let alive = sb.home.join("alive");
        opener(&format!("sleep 0.8; touch \"{}\"", util::pstr(&alive)));
        assert!(show_within(&cfg, "folder", &home, 0.3));
        std::thread::sleep(Duration::from_secs(1));
        assert!(alive.exists()); // and its window isn't closed
        opener("exit 3");
        assert!(!show_within(&cfg, "folder", &home, 5.0));
    }
}
