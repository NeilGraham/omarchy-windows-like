#![cfg(test)]
//! RunningBuildTest, FailureTest, ExtrasTest, ProgressTest, EnvironmentTest
//! (and RunnerTest.test_a_games_own_windows) and
//! ShaderCompilerTest.test_the_links_are_no_programs_own of
//! tests/test_compat_unit.py.
//!
//! The Python tests put fakes in place of the module's functions. Here the
//! real code runs against fakes on disk instead: an umu-run and a wine that
//! write down what they were asked, a wineserver whose -k takes the server's
//! socket away, a listening socket where the prefix's wineserver would have
//! it, and processes whose environment and command line are those of a
//! running prefix (a tiny C program with argv[0] of our choosing).
use std::fs::{self, File, OpenOptions};
use std::io::Write as _;
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::os::unix::net::UnixListener;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread::JoinHandle;
use std::time::Duration;

use serde_json::json;

use crate::config::Config;
use crate::journal::tests::{fake_prefix, SYSTEM_REG, USER_REG};
use crate::layers::{self, Resolved};
use crate::runner::{self, Progress};
use crate::testing::{FakeSystem, Sandbox};
use crate::util::{self, Env, Error, Json, Result};
use crate::{cli, dxc, journal, prefix, shortcuts, versions};

// ---------- Shared helpers ----------

fn script(path: &Path, body: &str) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, body).unwrap();
    fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
}

/// Writes the settings file's compatibility settings and reads them again.
fn set(cfg: &mut Config, compat: Json) {
    fs::write(&cfg.settings_file, json!({"compatibility": compat}).to_string()).unwrap();
    cfg.reload();
}

/// The Python FakeSystem: umu-run and wine, and their packages. The
/// commands are the given ones (fakes on disk, or names nothing runs).
fn system_with(umu: &str, wine: &str) -> FakeSystem {
    FakeSystem::new(&[("umu-run", umu), ("wine", wine)], &["umu-launcher", "wine", "wine-mono", "wine-gecko"])
}

fn python_system() -> FakeSystem {
    system_with("/usr/bin/umu-run", "/usr/bin/wine")
}

fn refused<T: std::fmt::Debug>(outcome: Result<T>) -> String {
    match outcome {
        Err(Error::Refused(m)) => m,
        other => panic!("not refused: {other:?}"),
    }
}

fn named(path: &Path) -> String {
    util::file_name(path)
}

fn wait_for(what: impl Fn() -> bool) -> bool {
    for _ in 0..100 {
        if what() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    what()
}

/// A Windows process as /proc shows it: a program that only waits, started
/// with the command line (argv[0] too) and WINEPREFIX of our choosing. It
/// goes with the test's thread, and in five minutes whatever happens.
const SLEEPER: &str = "#include <signal.h>\n#include <unistd.h>\n#include <sys/prctl.h>\nint main(void) { prctl(PR_SET_PDEATHSIG, SIGKILL); alarm(300); for (;;) pause(); }\n";

fn sleeper(dir: &Path) -> Option<PathBuf> {
    let source = dir.join("sleeper.c");
    let binary = dir.join("sleeper");
    fs::write(&source, SLEEPER).ok()?;
    let built = Command::new("cc").arg("-o").arg(&binary).arg(&source).stdout(Stdio::null()).stderr(Stdio::null()).status();
    if built.map(|s| s.success()).unwrap_or(false) {
        Some(binary)
    } else {
        eprintln!("note: no C compiler here; skipping a test that needs processes in a prefix");
        None
    }
}

/// The prefix's wineserver, as far as server_alive() can tell: something
/// listening on its socket.
struct Server {
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
    socket: PathBuf,
}

impl Server {
    fn start(cfg: &Config) -> Server {
        let socket = prefix::server_socket(cfg).expect("the prefix is there");
        let top = socket.parent().unwrap().parent().unwrap();
        if !top.exists() {
            fs::DirBuilder::new().mode(0o700).recursive(true).create(top).unwrap();
        }
        fs::create_dir_all(socket.parent().unwrap()).unwrap();
        let _ = fs::remove_file(&socket);
        let listener = UnixListener::bind(&socket).unwrap();
        listener.set_nonblocking(true).unwrap();
        let stop = Arc::new(AtomicBool::new(false));
        let flag = stop.clone();
        let thread = std::thread::spawn(move || {
            while !flag.load(Ordering::SeqCst) {
                if listener.accept().is_err() {
                    std::thread::sleep(Duration::from_millis(10));
                }
            }
        });
        Server { stop, thread: Some(thread), socket }
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
        let _ = fs::remove_file(&self.socket);
        let _ = fs::remove_dir(self.socket.parent().unwrap());
    }
}

// ---------- RunningBuildTest ----------

/// Which build runs a program while another has the prefix. The processes
/// are made up; the folders are real.
struct Running {
    sb: Sandbox,
    cfg: Config,
    old: PathBuf,
    new: PathBuf,
    log_path: PathBuf,
    log: File,
    sleeper: PathBuf,
    procs: Vec<Child>,
    server: Option<Server>,
}

impl Running {
    fn new() -> Option<Running> {
        let mut sb = Sandbox::new();
        let sleeper = sleeper(&sb.home)?;
        let bin = sb.home.join("bin");
        let path = format!("{}:{}", bin.display(), sb.env.get("PATH").cloned().unwrap_or_default());
        sb.env.insert("PATH".into(), path);
        // umu-run and wine, writing down what they were asked to run.
        let spawned = sb.home.join("spawned");
        script(&bin.join("umu-run"), &format!("#!/bin/sh\nprintf '%s|%s\\n' \"${{PROTONPATH##*/}}\" \"$*\" >> '{}'\n", spawned.display()));
        script(&bin.join("wine"), &format!("#!/bin/sh\nprintf 'wine|%s\\n' \"$*\" >> '{}'\n", spawned.display()));
        let mut cfg = sb.cfg();
        fake_prefix(&cfg);
        set(&mut cfg, json!({"layer": "proton-ge", "shaderCompiler": false, "directxVulkan": false}));
        // No new releases, and nobody asked about them.
        util::write_json(cfg.shared_state.join("versions.json"), &json!({"fetched": util::now(), "releases": {}})).unwrap();
        let log_path = sb.home.join("run.log");
        let log = OpenOptions::new().append(true).create(true).open(&log_path).unwrap();
        let mut t = Running { sb, cfg, old: PathBuf::new(), new: PathBuf::new(), log_path, log, sleeper, procs: vec![], server: None };
        t.old = t.tool("GE-Proton11-16-x86_64");
        t.new = t.tool("GE-Proton11-17-x86_64");
        Some(t)
    }

    fn settings(&mut self, compat: Json) {
        let mut all = json!({"shaderCompiler": false, "directxVulkan": false});
        all.as_object_mut().unwrap().extend(compat.as_object().unwrap().clone());
        set(&mut self.cfg, all);
    }

    /// A Proton build: its wineserver's -k stops the prefix's server.
    fn tool(&self, name: &str) -> PathBuf {
        let folder = self.cfg.tools.join(name);
        fs::create_dir_all(folder.join("files/bin")).unwrap();
        for file in ["proton", "version"] {
            fs::write(folder.join(file), name).unwrap();
        }
        let socket = prefix::server_socket(&self.cfg).unwrap();
        script(
            &folder.join("files/bin/wineserver"),
            &format!(
                "#!/bin/sh\n# {name}\nif [ \"$1\" = -k ]; then echo k >> '{}'; rm -f '{}'; fi\n",
                self.sb.home.join("killed").display(),
                socket.display()
            ),
        );
        folder
    }

    fn system(&self) -> FakeSystem {
        let bin = self.sb.home.join("bin");
        system_with(&util::pstr(bin.join("umu-run")), &util::pstr(bin.join("wine")))
    }

    fn start(&mut self, argv: &[&str]) {
        let child = Command::new(&self.sleeper)
            .arg0(argv[0])
            .args(&argv[1..])
            .env_clear()
            .env("WINEPREFIX", &self.cfg.prefix)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        self.procs.push(child);
    }

    fn stop_programs(&mut self) {
        for mut p in self.procs.drain(..) {
            let _ = p.kill();
            let _ = p.wait();
        }
    }

    /// A wineserver of this build, the helpers every session has, and
    /// programs; before: processes with smaller pids than the wineserver's.
    fn serve_after(&mut self, build: &Path, before: &[&[&str]], programs: &[&[&str]]) {
        self.stop_programs();
        self.server = None;
        self.server = Some(Server::start(&self.cfg));
        fs::create_dir_all(build.join("files/lib/wine")).unwrap();
        for p in before {
            self.start(p);
        }
        let server = format!("{}/files/lib/wine/../../bin/wineserver", build.display());
        for p in [
            &[server.as_str()][..],
            &["C:\\windows\\system32\\services.exe"],
            &["C:\\windows\\system32\\explorer.exe", "/desktop"],
            &["start.exe", "/exec"],
            &["\\\\?\\X:\\GE\\share\\wine/../xalia/xalia.exe"],
        ] {
            self.start(p);
        }
        for p in programs {
            self.start(p);
        }
    }

    fn serve(&mut self, build: &Path, programs: &[&[&str]]) {
        self.serve_after(build, &[], programs);
    }

    /// Everything closed: alive = False, running = [].
    fn quiet(&mut self) {
        self.stop_programs();
        self.server = None;
    }

    fn prepare(&mut self) -> Result<Resolved> {
        let resolved = layers::resolve(&self.cfg, None, None, &self.system());
        let mut cfg = self.cfg.clone();
        runner::prepare(&mut cfg, resolved, &self.log, &self.log_path, None, None)
    }

    fn marked(&self, build: &Path) {
        prefix::write_marker(&self.cfg, &layers::proton_at("proton-ge", build, vec![]), &[]).unwrap();
    }

    fn marker_name(&self) -> String {
        util::s(&prefix::marker(&self.cfg), "name")
    }

    fn killed(&self) -> usize {
        util::read_text(self.sb.home.join("killed")).map(|t| t.lines().count()).unwrap_or(0)
    }

    fn spawned(&self) -> Vec<(String, String)> {
        util::read_text(self.sb.home.join("spawned"))
            .unwrap_or_default()
            .lines()
            .map(|l| {
                let (a, b) = l.split_once('|').unwrap();
                (a.to_string(), b.to_string())
            })
            .collect()
    }

    fn snapshot_labels(&self) -> Vec<String> {
        prefix::snapshots(&self.cfg).iter().map(|s| util::s(s, "label")).collect()
    }

    fn active(&self, record: Json) {
        let active = self.cfg.state.join("active");
        fs::create_dir_all(&active).unwrap();
        util::write_json(active.join("x.json"), &record).unwrap();
    }
}

impl Drop for Running {
    fn drop(&mut self) {
        self.stop_programs();
        self.server = None;
    }
}

/// A process that is there for as long as the test (os.getppid()).
fn parent_pid() -> i64 {
    // SAFETY: getppid cannot fail.
    unsafe { libc::getppid() as i64 }
}

#[test]
fn the_latest_joins_the_build_that_is_running() {
    let Some(mut t) = Running::new() else { return };
    // What the marker said when this went wrong: the new one, which never ran.
    t.marked(&t.new.clone());
    // A newer build's wineserver waiting for this one is not the one that serves.
    let waiting = format!("{}/files/bin/wineserver", t.new.display());
    let old = t.old.clone();
    t.serve_after(&old, &[&[waiting.as_str(), "-w"]], &[&["C:\\App\\app.exe"]]);
    assert_eq!(t.prepare().unwrap().protonpath, Some(util::pstr(&t.old)));
    assert_eq!((t.marker_name(), t.killed(), t.snapshot_labels()), (named(&t.old), 0, vec![]));
    // Once everything is closed, the new one, as any change of layer.
    t.quiet();
    assert_eq!(t.prepare().unwrap().protonpath, Some(util::pstr(&t.new)));
    assert!(t.spawned().contains(&(named(&t.new), "wineboot -u".to_string())), "{:?}", t.spawned());
    assert_eq!(t.snapshot_labels(), [format!("Before switching to {}", named(&t.new))]);
    assert_eq!(t.marker_name(), named(&t.new));
}

#[test]
fn a_chosen_version_is_refused_while_programs_are_open() {
    let Some(mut t) = Running::new() else { return };
    let new_name = named(&t.new);
    t.settings(json!({"layer": "proton-ge", "version": new_name}));
    t.marked(&t.old.clone());
    let old = t.old.clone();
    for (program, name) in [
        (&["C:\\App\\app.exe"][..], "app.exe"),
        (&["C:\\windows\\system32\\msiexec.exe", "/i", "x"][..], "msiexec.exe"),
        (&["C:\\windows\\explorer.exe"][..], "explorer.exe"),
        (&["/bin/sh", "/usr/bin/winetricks", "x"][..], "winetricks"),
    ] {
        t.serve(&old, &[program]);
        let why = refused(t.prepare());
        assert!(why.starts_with(&format!("{name} is still running under {}", named(&old))), "{why}");
    }
    assert_eq!((t.killed(), t.marker_name()), (0, named(&old)));
}

#[test]
fn a_wineserver_nobody_uses_is_stopped() {
    let Some(mut t) = Running::new() else { return };
    let new_name = named(&t.new);
    t.settings(json!({"layer": "proton-ge", "version": new_name}));
    t.marked(&t.old.clone());
    let old = t.old.clone();
    t.serve(&old, &[]);
    // A run that has only just begun may not have its program yet.
    t.active(json!({"pid": parent_pid(), "name": "x", "started": util::now()}));
    refused(t.prepare());
    assert_eq!(t.killed(), 0);
    // An old one only waits for the prefix to fall quiet.
    t.active(json!({"pid": parent_pid(), "name": "x", "started": util::now() - 3600.0}));
    let resolved = t.prepare().unwrap();
    assert_eq!((resolved.name, t.killed()), (new_name, 1));
}

#[test]
fn a_running_build_that_is_gone_cant_be_joined() {
    let Some(mut t) = Running::new() else { return };
    let old = t.old.clone();
    t.serve(&old, &[&["C:\\App\\app.exe"]]);
    fs::remove_dir_all(&old).unwrap();
    let why = refused(t.prepare());
    assert!(why.contains("GE-Proton11-16"), "{why}");
    // Nor is one that can't be found out stopped.
    t.marked(&t.new.clone());
    t.stop_programs(); // the server stays
    t.settings(json!({"layer": "wine"}));
    refused(t.prepare());
    assert_eq!(t.killed(), 0);
}

#[test]
fn a_run_just_starting_has_chosen_the_build() {
    let Some(mut t) = Running::new() else { return };
    t.marked(&t.old.clone());
    t.active(json!({"pid": parent_pid(), "started": util::now(), "layer": "proton-ge", "path": util::pstr(&t.old)}));
    assert_eq!(t.prepare().unwrap().name, named(&t.old));
}

#[test]
fn an_update_in_place_is_a_change() {
    let Some(mut t) = Running::new() else { return };
    t.marked(&t.new.clone());
    fs::write(t.new.join("version"), "later").unwrap();
    t.prepare().unwrap();
    assert_eq!(prefix::snapshots(&t.cfg).len(), 1);
}

#[test]
fn a_failed_update_leaves_the_marker() {
    let Some(mut t) = Running::new() else { return };
    t.marked(&t.old.clone());
    t.log.write_all(b"wine client error:0: version mismatch 975/938.\n").unwrap();
    let why = refused(t.prepare());
    assert!(why.contains("another version of Proton or Wine"), "{why}");
    assert_eq!(t.marker_name(), named(&t.old));
}

#[test]
fn a_new_release_is_brought_or_done_without() {
    if util::which("curl", None).is_none() || util::which("tar", None).is_none() || !dxc::tests::can_unpack() {
        return;
    }
    let Some(mut t) = Running::new() else { return };
    t.marked(&t.new.clone());
    // GitHub lists GE-Proton11-18 (as versions.newer would find it); the
    // archive is a file, which curl reads as it would a download.
    let archive = t.sb.home.join("GE-Proton11-18.tar.gz");
    let sums = t.sb.home.join("GE-Proton11-18.sha512sum");
    let release = json!({"name": "GE-Proton11-18", "folder": "GE-Proton11-18", "url": format!("file://{}", archive.display()),
                         "sum": format!("file://{}", sums.display()), "size": 10});
    util::write_json(t.cfg.shared_state.join("versions.json"),
                     &json!({"fetched": util::now(), "releases": {"proton-ge": [release], "proton": []}})).unwrap();
    // Offline (nothing at the address yet): run with what is here.
    assert_eq!(t.prepare().unwrap().name, named(&t.new));
    let failed = t.cfg.shared_state.join("update-failed.json");
    assert!(failed.is_file());
    // versions.newer was a fake there; here the failure keeps it from asking
    // again for an hour.
    fs::remove_file(&failed).unwrap();
    let source = t.sb.home.join("source");
    fs::create_dir_all(source.join("GE-Proton11-18/files/bin")).unwrap();
    for file in ["proton", "version", "files/bin/wineserver"] {
        fs::write(source.join("GE-Proton11-18").join(file), "GE-Proton11-18").unwrap();
    }
    let made = Command::new("tar").arg("-czf").arg(&archive).arg("-C").arg(&source).arg("GE-Proton11-18").status().unwrap();
    assert!(made.success());
    fs::write(&sums, format!("{}  GE-Proton11-18.tar.gz\n", util::sha512_file(&archive).unwrap())).unwrap();
    // Not while programs are open.
    let new = t.new.clone();
    t.serve(&new, &[&["C:\\App\\app.exe"]]);
    assert_eq!(t.prepare().unwrap().name, named(&t.new));
    assert!(!t.cfg.tools.join("GE-Proton11-18").exists());
    t.quiet();
    assert_eq!(t.prepare().unwrap().name, "GE-Proton11-18");
    assert!(layers::is_proton(t.cfg.tools.join("GE-Proton11-18")));
}

#[test]
fn a_build_in_use_is_not_removed() {
    let Some(mut t) = Running::new() else { return };
    let old = t.old.clone();
    t.serve(&old, &[&["C:\\App\\app.exe"]]);
    match versions::remove(&t.cfg, &named(&t.old), &t.system()) {
        Err(Error::Permission(m)) => assert!(m.contains("running Windows programs"), "{m}"),
        other => panic!("{other:?}"),
    }
    t.quiet();
    let separate = runner::create_environment(&t.cfg, "game", "").unwrap();
    assert_eq!(separate.text("version", ""), named(&t.new));
    t.tool("GE-Proton11-18");
    match versions::remove(&t.cfg, &named(&t.new), &t.system()) {
        Err(Error::Permission(m)) => assert!(m.contains("the version game uses"), "{m}"),
        other => panic!("{other:?}"),
    }
    let offline = |_: &str| -> Result<Vec<u8>> { Err(Error::Os("offline".into())) };
    let rows: std::collections::BTreeMap<String, bool> = versions::listing(&t.cfg, &t.system(), false, false, &offline)
        .iter()
        .map(|v| (util::s(v, "name"), v["removable"].as_bool().unwrap()))
        .collect();
    assert_eq!((rows[&named(&t.old)], rows[&named(&t.new)]), (true, false));
    versions::remove(&t.cfg, &named(&t.old), &t.system()).unwrap();
    assert!(!t.old.exists());
}

// ---------- FailureTest ----------

#[test]
fn what_is_told_about_a_failed_run() {
    let sb = Sandbox::new();
    let log = sb.home.join("x.log");
    let proton = Resolved { name: "x".into(), ..Resolved::new("proton", "proton") };
    fs::write(&log, "INFO: Running 'x'\nerr: no such thing\n").unwrap();
    assert!(runner::failure(&proton, &log, 3.0).unwrap().contains("no such thing"));
    // A game that ran and left with a code of its own.
    assert_eq!(runner::failure(&proton, &log, 300.0), None);
    fs::write(&log, "INFO: Downloading the runtime\nERROR: no space left\n").unwrap();
    assert!(runner::failure(&proton, &log, 300.0).unwrap().contains("no space left"));
    fs::write(&log, "wine client error:0: version mismatch 975/938.\n").unwrap();
    assert!(runner::failure(&proton, &log, 300.0).unwrap().contains("another version of Proton"));
    fs::write(&log, "Application could not be started, or no application associated with the specified file.\n").unwrap();
    assert!(runner::failure(&proton, &log, 1.0).unwrap().contains("no program that opens"));
    assert_eq!(runner::log_tail(&log, 1), "Application could not be started, or no application associated with the specified file.");
}

const CHILD: &str = "OWL_RUNNER2_CHILD";

/// The command line, when the test below runs this binary as it.
#[test]
fn cli_child_for_failures() {
    let Ok(args) = std::env::var(CHILD) else { return };
    let argv: Vec<String> = serde_json::from_str(&args).expect("the arguments as JSON");
    std::process::exit(cli::main(argv));
}

#[test]
fn every_error_is_shown_when_there_is_no_terminal() {
    let sb = Sandbox::new();
    let seen = sb.home.join("seen");
    let bin = sb.home.join("bin");
    script(&bin.join("notify-send"), &format!("#!/bin/sh\nprintf \"%s\\n\" \"$@\" >> \"{}\"\n", seen.display()));
    script(&bin.join("wine"), "#!/bin/sh\nexit 0\n");
    // The machine's environment, but nothing of the real home's or desktop's.
    let mut env: Env = util::os_env()
        .into_iter()
        .filter(|(k, _)| {
            !k.starts_with("OWL_")
                && !k.starts_with("XDG_")
                && !["DISPLAY", "WAYLAND_DISPLAY", "DBUS_SESSION_BUS_ADDRESS", "RUST_BACKTRACE"].contains(&k.as_str())
        })
        .collect();
    env.extend(sb.env.clone());
    env.insert("PATH".into(), format!("{}:/usr/bin", bin.display()));
    env.insert("OWL_SETTINGS_APP".into(), String::new());
    env.insert("OWL_REPO".into(), util::pstr(crate::config::repo()));
    env.remove("OWL_COMPAT_NOTIFY");
    let settings = json!({"compatibility": {"layer": "custom", "customPath": util::pstr(bin.join("wine"))}});
    fs::write(sb.home.join("settings.json"), settings.to_string()).unwrap();
    let exe = sb.home.join("x.exe");
    fs::write(&exe, dxc::tests::tiny_exe(&[], 0x8664)).unwrap();
    let owl = |args: &[&str], more: &[(&str, String)]| {
        let mut command = Command::new(std::env::current_exe().unwrap());
        command
            .args(["--exact", "tests_runner2::cli_child_for_failures", "--nocapture", "--test-threads=1", "-q"])
            .env_clear()
            .envs(&env)
            .env(CHILD, serde_json::to_string(args).unwrap())
            .stdin(Stdio::null());
        for (k, v) in more {
            command.env(k, v);
        }
        command.output().unwrap()
    };
    // Refused, and an OSError (the runner's state can't be written).
    let state_file = sb.home.join("not-a-folder");
    fs::write(&state_file, "").unwrap();
    let missing = util::pstr(sb.home.join("nothing.exe"));
    let exe_text = util::pstr(&exe);
    for (args, more, text) in [
        (vec!["run", missing.as_str()], vec![], "is not a file."),
        (vec!["run", "--no-confirm", exe_text.as_str()], vec![("OWL_STATE_DIR", util::pstr(&state_file))], "Not a directory"),
    ] {
        let _ = fs::remove_file(&seen);
        let done = owl(&args, &more);
        let stderr = String::from_utf8_lossy(&done.stderr);
        assert_eq!(done.status.code(), Some(1), "{stderr}");
        wait_for(|| util::read_text(&seen).unwrap_or_default().contains(text));
        assert!(util::read_text(&seen).unwrap_or_default().contains(text), "{text}: {stderr}");
    }
    // An error nobody foresaw: its trace is kept with the logs. (Not told on
    // the desktop: only a run's errors are.)
    let done = owl(&["compat", "environment", "remove", "--yes"], &[]);
    assert_eq!(done.status.code(), Some(1));
    let logs = util::glob_names(sb.home.join(".local/state/omarchy-windows-like/compat/logs"), "*error.log");
    assert!(util::read_text(&logs[0]).unwrap().contains("IndexError"));
}

// ---------- ExtrasTest ----------

#[test]
fn a_programs_own_variables_and_id() {
    let sb = Sandbox::new();
    let mut cfg = sb.cfg();
    set(&mut cfg, json!({"env": {"A": "all", "B": "all"},
                         "programs": {"game-1234": {"env": {"B": "mine", "C": 3}, "gameId": "umu-271590"}}}));
    let r = layers::resolve(&cfg, None, None, &python_system());
    let plain = layers::build_env(&cfg, &r, Some(&Env::new()), 3900000001, false, &[], &cfg.program_extras("other"));
    assert_eq!((plain["A"].as_str(), plain["B"].as_str(), plain["GAMEID"].as_str()), ("all", "all", "umu-3900000001"));
    let mine = layers::build_env(&cfg, &r, Some(&Env::new()), 3900000001, false, &[], &cfg.program_extras("game-1234"));
    assert_eq!((mine["A"].as_str(), mine["B"].as_str(), mine["C"].as_str(), mine["GAMEID"].as_str()), ("all", "mine", "3", "umu-271590"));
    // Its windows are then named after that id, and its entry says so.
    fake_prefix(&cfg);
    prefix::ensure_links(&cfg).unwrap();
    assert_eq!(shortcuts::program_number(&cfg, &sb.home.join("game.exe"), Some("game-1234")), 271590);
    assert!(shortcuts::program_number(&cfg, &sb.home.join("game.exe"), Some("other")) >= 3900000000);
}

#[test]
fn wayland() {
    let sb = Sandbox::new();
    let mut cfg = sb.cfg();
    let wine_root = sb.home.join("w");
    script(&wine_root.join("bin/wine"), "#!/bin/sh\n");
    let wine_bin = util::pstr(wine_root.join("bin/wine"));
    let wine = Resolved { name: "wine-11".into(), path: wine_bin.clone(), wine: Some(wine_bin), ..Resolved::new("custom", "wine") };
    let proton_root = cfg.tools.join("GE-Proton11-16");
    fs::create_dir_all(proton_root.join("files/lib/wine/x86_64-unix")).unwrap();
    let proton = Resolved {
        name: "GE-Proton11-16".into(),
        path: util::pstr(&proton_root),
        protonpath: Some("GE-Proton".into()),
        ..Resolved::new("proton-ge", "proton")
    };
    cfg.env.insert("WAYLAND_DISPLAY".into(), "wayland-1".into());
    set(&mut cfg, json!({"wayland": true}));
    let base: Env = [("DISPLAY", ":1"), ("WAYLAND_DISPLAY", "wayland-1")].iter().map(|(k, v)| (k.to_string(), v.to_string())).collect();
    let env_of = |cfg: &Config, r: &Resolved| layers::build_env(cfg, r, Some(&base), layers::GAMEID_BASE, false, &[], &json!({}));
    // Built without the driver: said so, and left on XWayland.
    for resolved in [&wine, &proton] {
        let (supported, why) = layers::wayland_support(&cfg, resolved);
        assert!(!supported);
        assert!(why.contains("Wayland driver"), "{why}");
        let env = env_of(&cfg, resolved);
        assert_eq!(env["DISPLAY"], ":1");
        assert!(!env.contains_key("PROTON_ENABLE_WAYLAND"));
    }
    fs::create_dir_all(wine_root.join("lib/wine/x86_64-unix")).unwrap();
    fs::write(wine_root.join("lib/wine/x86_64-unix/winewayland.so"), "").unwrap();
    fs::write(proton_root.join("files/lib/wine/x86_64-unix/winewayland.so"), "").unwrap();
    assert_eq!(layers::wayland_support(&cfg, &wine), (true, String::new()));
    // Wine takes Wayland when there is no X display; Proton when told.
    assert!(!env_of(&cfg, &wine).contains_key("DISPLAY"));
    assert_eq!(env_of(&cfg, &proton)["PROTON_ENABLE_WAYLAND"], "1");
    set(&mut cfg, json!({"wayland": false}));
    assert_eq!(env_of(&cfg, &wine)["DISPLAY"], ":1");
    assert!(!env_of(&cfg, &proton).contains_key("PROTON_ENABLE_WAYLAND"));
    cfg.env.remove("WAYLAND_DISPLAY");
    assert_eq!(layers::wayland_support(&cfg, &wine), (false, "This is not a Wayland session.".to_string()));
    let nowhere = Resolved { name: "GE-Proton".into(), ..Resolved::new("proton-ge", "proton") };
    assert!(!layers::wayland_support(&cfg, &nowhere).0);
}

#[test]
fn windows_version_is_set_when_it_differs() {
    let sb = Sandbox::new();
    let mut cfg = sb.cfg();
    fake_prefix(&cfg);
    let calls_file = sb.home.join("calls");
    let wine_bin = sb.home.join("bin/wine");
    script(&wine_bin, &format!("#!/bin/sh\necho \"$*\" >> '{}'\n", calls_file.display()));
    let resolved = Resolved { name: "wine-11.23".into(), wine: Some(util::pstr(&wine_bin)), ..Resolved::new("wine", "wine") };
    let log = OpenOptions::new().append(true).create(true).open(sb.home.join("run.log")).unwrap();
    let calls = || -> Vec<String> { util::read_text(&calls_file).unwrap_or_default().lines().map(String::from).collect() };
    runner::set_windows_version(&cfg, &resolved, &log, false, false);
    assert_eq!(calls(), Vec::<String>::new()); // "" leaves it as the layer sets it
    set(&mut cfg, json!({"windowsVersion": "win7"}));
    runner::set_windows_version(&cfg, &resolved, &log, false, false);
    runner::set_windows_version(&cfg, &resolved, &log, false, false);
    assert_eq!(calls(), ["winecfg /v win7"]);
    assert_eq!(util::s(&prefix::marker(&cfg), "windowsVersion"), "win7");
    // The note survives the marker being rewritten after a run.
    prefix::write_marker(&cfg, &resolved, &[]).unwrap();
    assert_eq!(util::s(&prefix::marker(&cfg), "windowsVersion"), "win7");
    // A layer change can put the layer's own back: set again.
    runner::set_windows_version(&cfg, &resolved, &log, false, true);
    set(&mut cfg, json!({"windowsVersion": "win11"}));
    runner::set_windows_version(&cfg, &resolved, &log, false, false);
    set(&mut cfg, json!({"windowsVersion": "winxp; rm -rf"}));
    runner::set_windows_version(&cfg, &resolved, &log, false, false);
    assert_eq!(calls()[1..], ["winecfg /v win7", "winecfg /v win11"]);
}

#[test]
fn what_install_would_run() {
    let sb = Sandbox::new();
    let cfg = sb.cfg();
    let strings = |items: &[&str]| items.iter().map(|s| s.to_string()).collect::<Vec<_>>();
    let nothing = FakeSystem::new(&[("omarchy", "/usr/bin/omarchy")], &[]);
    assert_eq!(cli::install_plan(&cfg, "proton", &nothing, true),
               (strings(&["umu-launcher", "icoutils", "winetricks"]), strings(&["omarchy", "pkg", "add", "umu-launcher", "icoutils", "winetricks"])));
    assert_eq!(cli::install_plan(&cfg, "wine-staging", &nothing, false).1,
               strings(&["omarchy", "pkg", "add", "wine-staging", "wine-mono", "wine-gecko"]));
    let no_omarchy = FakeSystem::new(&[], &["wine-mono", "wine-gecko", "icoutils", "winetricks"]);
    assert_eq!(cli::install_plan(&cfg, "wine", &no_omarchy, true).1, strings(&["sudo", "pacman", "-S", "--needed", "wine"]));
    let everything = FakeSystem::new(&[("umu-run", "/usr/bin/umu-run"), ("wine", "/usr/bin/wine"), ("omarchy", "/usr/bin/omarchy")],
                                     &["umu-launcher", "wine", "wine-mono", "wine-gecko", "icoutils", "winetricks"]);
    for layer in ["proton", "proton-ge", "proton-steam", "wine", "custom"] {
        assert_eq!(cli::install_plan(&cfg, layer, &everything, true), (vec![], vec![]), "{layer}");
    }
    // wine and wine-staging conflict: one replaces the other, which
    // omarchy pkg add (pacman --noconfirm) refuses to do.
    assert_eq!(cli::install_plan(&cfg, "wine-staging", &everything, true),
               (strings(&["wine-staging"]), strings(&["sudo", "pacman", "-S", "--needed", "--noconfirm", "--ask", "4", "wine-staging"])));
    let staging = FakeSystem::new(&[("wine", "/usr/bin/wine"), ("omarchy", "/usr/bin/omarchy")],
                                  &["wine-staging", "wine-mono", "wine-gecko", "icoutils", "winetricks"]);
    assert_eq!(cli::install_plan(&cfg, "wine", &staging, true).1[..7], strings(&["sudo", "pacman", "-S", "--needed", "--noconfirm", "--ask", "4"]));
}

// ---------- ProgressTest ----------

fn fake_app(sb: &Sandbox) -> (PathBuf, PathBuf) {
    let seen = sb.home.join("seen.txt");
    let app = sb.home.join("app");
    // The runner looks for the word --setup-progress in the app itself.
    script(&app, &format!("#!/bin/sh\n# --setup-progress <file>\necho \"$1\" > \"{0}\"\ncat \"$2\" >> \"{0}\"\n", seen.display()));
    (app, seen)
}

#[test]
fn an_app_from_before_the_window_is_left_alone() {
    let sb = Sandbox::new();
    let mut cfg = sb.cfg();
    let old = sb.home.join("old-app");
    script(&old, "#!/bin/sh\nexit 0\n");
    cfg.env.insert("OWL_SETTINGS_APP".into(), util::pstr(&old));
    let mut progress = Progress::new(&cfg, &sb.home.join("x.log"), Some(false));
    progress.begin("creating", "Setting up Windows…", "", None);
    assert!(!(progress.shown || progress.file.exists()));
}

#[test]
fn the_file_the_window_is_drawn_from() {
    let sb = Sandbox::new();
    let mut cfg = sb.cfg();
    let (app, seen) = fake_app(&sb);
    cfg.env.insert("OWL_SETTINGS_APP".into(), util::pstr(&app));
    let log = sb.home.join("run.log");
    fs::write(&log, "INFO: Downloading\n").unwrap();
    let stale = cfg.shared_state.join("setup-99999999.json");
    fs::create_dir_all(stale.parent().unwrap()).unwrap();
    fs::write(&stale, json!({"pid": 99999999, "stage": "failed"}).to_string()).unwrap();
    let mut progress = Progress::new(&cfg, &log, Some(false));
    progress.begin_then("downloading", "Downloading…", "Once only.",
                        Some(("creating".into(), "Setting up Windows…".into(), String::new())));
    assert!(progress.shown);
    let state = util::read_json(&progress.file).unwrap();
    assert_eq!(state, json!({"stage": "downloading", "text": "Downloading…", "detail": "Once only.", "pid": util::getpid(),
                             "log": util::pstr(&log)}));
    assert!(!stale.exists());
    wait_for(|| util::read_text(&seen).map(|t| t.contains("stage")).unwrap_or(false));
    assert!(util::read_text(&seen).unwrap().starts_with("--setup-progress\n"));
    progress.follow();
    assert_eq!(progress.stage, "downloading");
    let mut f = OpenOptions::new().append(true).open(&log).unwrap();
    f.write_all(b"INFO: Running 'UMU-Proton' using runtime 'steamrt4'\n").unwrap();
    progress.follow();
    assert_eq!(util::s(&util::read_json(&progress.file).unwrap(), "stage"), "creating");
    progress.done();
    assert_eq!(util::s(&util::read_json(&progress.file).unwrap(), "stage"), "done");
    progress.close();
    assert!(!progress.file.exists());
    // A failure stays for the window to show.
    progress.failed("Windows could not be set up.", "last line");
    progress.close();
    assert_eq!(util::s(&util::read_json(&progress.file).unwrap(), "stage"), "failed");
}

#[test]
fn no_window_from_a_terminal_or_without_the_app() {
    let sb = Sandbox::new();
    let mut cfg = sb.cfg();
    let (app, seen) = fake_app(&sb);
    cfg.env.insert("OWL_SETTINGS_APP".into(), util::pstr(&app));
    let mut typed = Progress::new(&cfg, &sb.home.join("x.log"), Some(true));
    typed.begin("creating", "Setting up Windows…", "", None);
    assert!(!(typed.shown || typed.file.exists() || seen.exists()));
    cfg.env.insert("OWL_SETTINGS_APP".into(), String::new());
    let mut none = Progress::new(&cfg, &sb.home.join("x.log"), Some(false));
    none.begin("creating", "Setting up Windows…", "", None);
    assert!(!(none.shown || none.file.exists()));
    cfg.env.insert("OWL_SETTINGS_APP".into(), util::pstr(sb.home.join("missing")));
    let mut gone = Progress::new(&cfg, &sb.home.join("x.log"), Some(false));
    gone.begin("creating", "Setting up Windows…", "", None);
    assert!(!gone.shown);
}

#[test]
fn umus_own_progress() {
    let after = |env: &[(&str, &str)], own_window: bool, terminal: bool| {
        let mut env: Env = env.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect();
        runner::umu_progress(&mut env, own_window, terminal);
        env.get("UMU_ZENITY").cloned()
    };
    assert_eq!(after(&[], false, false).as_deref(), Some("1"));
    assert_eq!(after(&[], false, true), None);
    assert_eq!(after(&[("UMU_ZENITY", "1")], true, false), None);
    // Never "0": umu then downloads nothing and fails.
    assert_eq!(after(&[("UMU_ZENITY", "0")], false, false), None);
    assert_eq!(after(&[("UMU_ZENITY", "1")], false, true).as_deref(), Some("1"));
}

#[test]
fn when_there_is_something_to_download() {
    let sb = Sandbox::new();
    let cfg = sb.cfg();
    let proton = Resolved { name: "UMU-Proton".into(), ..Resolved::new("proton", "proton") };
    assert!(runner::needs_download(&cfg, &proton));
    fs::create_dir_all(sb.home.join(".local/share/umu/steamrt4")).unwrap();
    assert!(runner::needs_download(&cfg, &proton));
    let here = cfg.tools.join("UMU-Proton-11");
    fs::create_dir_all(&here).unwrap();
    let there = Resolved { name: "UMU-Proton-11".into(), path: util::pstr(&here), ..Resolved::new("proton", "proton") };
    assert!(!runner::needs_download(&cfg, &there));
    let wine = Resolved { name: "wine".into(), path: "/usr/bin/wine".into(), wine: Some("/usr/bin/wine".into()), ..Resolved::new("wine", "wine") };
    assert!(!runner::needs_download(&cfg, &wine));
}

// ---------- EnvironmentTest ----------

/// A separate environment made by create_environment, with Notepad++ in it.
fn make(cfg: &Config, name: &str) -> Config {
    let separate = runner::create_environment(cfg, name, "").unwrap();
    let c = separate.drive_c();
    for folder in ["Program Files/Notepad++", "Program Files (x86)", "ProgramData/Microsoft/Windows/Start Menu/Programs",
                   "windows", "users/steamuser/AppData/Roaming", "users/steamuser/Documents", "users/steamuser/Saved Games"] {
        fs::create_dir_all(c.join(folder)).unwrap();
    }
    fs::write(c.join("Program Files/Notepad++/notepad++.exe"), b"MZ").unwrap();
    fs::write(separate.prefix.join("system.reg"), SYSTEM_REG.replace("7-Zip", "Notepad++").replace("7zFM", "notepad++")).unwrap();
    fs::write(separate.prefix.join("user.reg"), USER_REG).unwrap();
    separate
}

/// A .lnk as Windows (or Wine) writes one (as shortcuts.rs's tests make it).
fn shortcut(target: &str) -> Vec<u8> {
    const HAS_LINK_INFO: u32 = 0x2;
    const IS_UNICODE: u32 = 0x80;
    const CLSID: [u8; 16] = [0x01, 0x14, 0x02, 0, 0, 0, 0, 0, 0xc0, 0, 0, 0, 0, 0, 0, 0x46];
    let flags = IS_UNICODE | HAS_LINK_INFO;
    let mut body = Vec::new();
    let mut base = target.as_bytes().to_vec();
    base.push(0);
    let header = 0x1cu32;
    let mut info = Vec::new();
    for v in [0, header, 1, 0, header, 0, header + base.len() as u32] {
        info.extend(v.to_le_bytes());
    }
    info.extend(&base);
    info.push(0);
    body.extend((info.len() as u32).to_le_bytes());
    body.extend(&info[4..]);
    let mut head = Vec::new();
    head.extend(0x4Cu32.to_le_bytes());
    head.extend(CLSID);
    head.extend(flags.to_le_bytes());
    head.extend(0x20u32.to_le_bytes());
    head.extend([0u8; 24]);
    head.extend(0u32.to_le_bytes());
    head.extend(2i32.to_le_bytes());
    head.extend(1u32.to_le_bytes());
    head.extend([0u8; 12]);
    head.extend(body);
    head.extend([0u8; 4]);
    head
}

#[test]
fn its_folders_are_inside_it_and_the_users_are_shared() {
    let sb = Sandbox::new();
    let mut cfg = sb.cfg();
    set(&mut cfg, json!({"layer": "wine", "version": "latest"}));
    let separate = make(&cfg, "npp");
    assert_eq!(separate.prefix, cfg.data.join("environments/npp/windows"));
    assert_eq!(separate.state, cfg.state.join("environments/npp"));
    assert_eq!(separate.shared_state, cfg.state);
    assert_eq!(separate.folders["programs"], separate.drive_c().join("Program Files"));
    assert_eq!(separate.programs_x86(), separate.drive_c().join("Program Files (x86)"));
    assert_eq!(separate.roaming(), separate.profile().join("AppData/Roaming"));
    assert_eq!(separate.folders["documents"], cfg.folders["documents"]);
    let mut names: Vec<String> = separate.links().iter().map(|(l, _)| named(l)).collect();
    names.sort();
    assert_eq!(names, ["Desktop", "Documents", "Downloads", "Music", "My Games", "Pictures", "Saved Games", "Videos"]);
    prefix::ensure_links(&separate).unwrap();
    assert!(!util::is_link(separate.drive_c().join("Program Files")));
    assert!(!util::is_link(separate.profile().join("AppData/Roaming")));
    assert_eq!(util::real(separate.profile().join("Documents")), util::pstr(&cfg.folders["documents"]));
    assert_eq!(util::real(separate.profile().join("Saved Games")), util::pstr(&cfg.folders["saves"]));
    assert!(!separate.drive_c().join("Program Files/.hidden").exists());
    // The shared Windows is untouched by it.
    assert!(!prefix::exists(&cfg));
    assert_eq!(cfg.environment_names(), ["npp"]);
    assert_eq!(cfg.everywhere().iter().map(|c| c.environment.clone()).collect::<Vec<_>>(), ["", "npp"]);
}

#[test]
fn its_layer_is_its_own() {
    let sb = Sandbox::new();
    let mut cfg = sb.cfg();
    set(&mut cfg, json!({"layer": "wine", "version": "latest", "env": {"A": "1", "B": "1"}}));
    let separate = make(&cfg, "npp");
    assert_eq!(separate.text("layer", ""), "wine");
    // The global choice moves on; the environment keeps the one it was made with.
    set(&mut cfg, json!({"layer": "proton", "env": {"A": "1", "B": "1"}}));
    let mut separate = cfg.for_environment("npp");
    assert_eq!((cfg.text("layer", ""), separate.text("layer", "")), ("proton".to_string(), "wine".to_string()));
    assert_eq!(layers::resolve(&separate, None, None, &python_system()).kind, "wine");
    separate.set_environment(&[("env", json!({"B": "2"}))]).unwrap();
    assert_eq!(separate.c["env"], json!({"A": "1", "B": "2"}));
    let resolved = layers::resolve(&separate, None, None, &python_system());
    let env = layers::build_env(&separate, &resolved, Some(&Env::new()), layers::GAMEID_BASE, false, &[], &json!({}));
    assert_eq!(env["WINEPREFIX"], util::pstr(&separate.prefix));
}

#[test]
fn environment_names() {
    let sb = Sandbox::new();
    let cfg = sb.cfg();
    let long = "a".repeat(60);
    for bad in ["", "Has Space", "../up", "UPPER", "-lead", long.as_str()] {
        refused(runner::create_environment(&cfg, bad, ""));
    }
    assert_eq!(runner::environment_name("Notepad++ (64-bit x64)"), "notepad-64-bit-x64");
    assert_eq!(runner::environment_name("***"), "windows");
}

#[test]
fn its_programs_carry_its_name() {
    let sb = Sandbox::new();
    let cfg = sb.cfg();
    let separate = make(&cfg, "npp");
    prefix::ensure_links(&separate).unwrap();
    let rows = journal::programs(&separate);
    let mine: Vec<(String, String)> = rows
        .iter()
        .filter(|p| util::s(p, "name").contains("Notepad"))
        .map(|p| (util::s(p, "id"), util::s(p, "environment")))
        .collect();
    assert_eq!(mine, [("notepad-23-01-x64@npp".to_string(), "npp".to_string())]);
    let exe = separate.drive_c().join("Program Files/Notepad++/notepad++.exe");
    assert_eq!(journal::program_for_file(&separate, &exe, None, None).0, "notepad-23-01-x64@npp");
    assert!(journal::program_for_file(&separate, &sb.home.join("x/tool.exe"), None, None).0.ends_with("@npp"));
    assert_eq!(journal::environment_of("notepad-23-01-x64@npp"), "npp");
    assert_eq!(journal::environment_of("7-zip"), "");
    // The same program in the shared Windows is another window to Proton.
    fake_prefix(&cfg);
    prefix::ensure_links(&cfg).unwrap();
    let shared = cfg.folders["programs"].join("Notepad++");
    fs::create_dir(&shared).unwrap();
    fs::write(shared.join("notepad++.exe"), b"MZ").unwrap();
    assert_ne!(shortcuts::program_number(&separate, &exe, None), shortcuts::program_number(&cfg, &shared.join("notepad++.exe"), None));
}

#[test]
fn its_entries_run_in_it_and_stay_out_of_the_shared_sync() {
    let sb = Sandbox::new();
    let cfg = sb.cfg();
    fake_prefix(&cfg);
    prefix::ensure_links(&cfg).unwrap();
    let app = cfg.folders["programs"].join("7-Zip");
    fs::create_dir(&app).unwrap();
    fs::write(app.join("7zFM.exe"), b"MZ").unwrap();
    let menu = cfg.drive_c().join("ProgramData/Microsoft/Windows/Start Menu/Programs");
    fs::write(menu.join("7-Zip File Manager.lnk"), shortcut("C:\\Program Files\\7-Zip\\7zFM.exe")).unwrap();
    let separate = make(&cfg, "npp");
    prefix::ensure_links(&separate).unwrap();
    fs::write(separate.drive_c().join("ProgramData/Microsoft/Windows/Start Menu/Programs/Notepad++.lnk"),
              shortcut("C:\\Program Files\\Notepad++\\notepad++.exe")).unwrap();
    let wine = Resolved { name: "wine-11.23".into(), wine: Some("/usr/bin/wine".into()), ..Resolved::new("wine", "wine") };
    assert_eq!(shortcuts::sync(&separate, &wine)["written"], json!(["windows-like-app-notepad--npp.desktop"]));
    assert_eq!(shortcuts::sync(&cfg, &wine)["written"], json!(["windows-like-app-7-zip-file-manager.desktop"]));
    let text = util::read_text(cfg.applications.join("windows-like-app-notepad--npp.desktop")).unwrap();
    assert!(text.contains(" run --no-confirm --environment npp \""), "{text}");
    assert!(text.contains("X-Windows-Like-Environment=npp\n"));
    assert!(text.contains("X-Windows-Like-Program=notepad-23-01-x64@npp\n"));
    // Each sync removes only its own environment's stale entries.
    assert_eq!(shortcuts::sync(&cfg, &wine)["removed"], json!([]));
    assert_eq!(shortcuts::sync(&separate, &wine)["removed"], json!([]));
    assert_eq!(util::list_dir(&cfg.applications).unwrap().len(), 2);
    runner::remove_environment(&cfg, "npp").unwrap();
    assert_eq!(util::list_dir(&cfg.applications).unwrap(), ["windows-like-app-7-zip-file-manager.desktop"]);
    assert!(!cfg.environments.join("npp").exists());
    assert!(!separate.state.exists());
    refused(runner::remove_environment(&cfg, "npp"));
}

/// RunnerTest.test_a_games_own_windows.
#[test]
fn a_games_own_windows() {
    let sb = Sandbox::new();
    let mut cfg = sb.cfg();
    fake_prefix(&cfg);
    prefix::ensure_links(&cfg).unwrap();
    let app = cfg.folders["programs"].join("7-Zip");
    fs::create_dir(&app).unwrap();
    let exe = app.join("7zFM.exe");
    fs::write(&exe, b"MZ").unwrap();
    let program = journal::program_for_file(&cfg, &exe, None, None).0;
    let name = runner::own_on(&cfg, &program).unwrap();
    // (Python's own_on changes the Config it is given; here it is read again.)
    cfg.reload();
    let own = runner::own_windows(&cfg, &util::pstr(&exe), None).expect("its own Windows");
    assert_eq!((own.environment.clone(), own.of.clone()), (name, program.clone()));
    // The same folders, a registry of its own, and the same window to the taskbar.
    assert_eq!(own.links()[0], (own.drive_c().join("Program Files"), cfg.folders["programs"].clone()));
    assert_eq!(prefix::ensure_links(&own).unwrap(), Vec::<String>::new());
    assert!(own.prefix.join("system.reg").is_file() && !util::is_link(own.prefix.join("system.reg")));
    assert_eq!(shortcuts::program_number(&own, &exe, Some(&program)), shortcuts::program_number(&cfg, &exe, Some(&program)));
    let proton = Resolved { name: "x".into(), ..Resolved::new("proton", "proton") };
    assert_eq!(shortcuts::sync(&own, &proton)["written"], json!([]));
    refused(runner::own_on(&cfg, &program));
    runner::own_off(&cfg, &program).unwrap();
    cfg.reload();
    assert!(runner::own_windows(&cfg, &util::pstr(&exe), None).is_none());
    assert!(!own.prefix.exists());
    assert!(exe.exists());
    assert_eq!(cfg.c.get("programs"), Some(&json!({})));
}

// ---------- ShaderCompilerTest ----------

#[test]
fn the_links_are_no_programs_own() {
    if !dxc::tests::can_unpack() {
        return;
    }
    let sb = Sandbox::new();
    let cfg = sb.cfg();
    // linked_prefix()
    fake_prefix(&cfg);
    fs::create_dir(cfg.drive_c().join("windows/syswow64")).unwrap();
    let fake = dxc::tests::FakeDxcRelease::new(None, None);
    let fetcher = |u: &str, t: f64| fake.fetch(u, t);
    dxc::download(&cfg, &fetcher, &|_: &str| {}).unwrap();
    let system32 = cfg.drive_c().join("windows/system32");
    prefix::ensure_links(&cfg).unwrap();
    let watched = journal::roots(&cfg, None);
    let before = journal::scan_all(&cfg, &watched);
    let since = util::now_ns();
    dxc::link(&cfg);
    fs::write(system32.join("app.dll"), "dll").unwrap();
    let (files, _, _) = journal::run_difference(&cfg, &watched, &before, since);
    assert_eq!(files.iter().map(util::file_name).collect::<Vec<_>>(), ["app.dll"]);
}
