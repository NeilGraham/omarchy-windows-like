//! Ports of tests/test_compat_unit.py's RunnerTest, and of the asserts of
//! PeTest, RegistryTest and GogTest that need runner.rs: what is planned for
//! each kind of file, Windows arguments, refusals, asking first, Steam's
//! games, the lock and the runs in progress, a game's own Windows, and run()
//! from start to end with a fake wine (a shell script, as the custom layer).
#![cfg(test)]

use std::fs;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use serde_json::json;

use crate::config::Config;
use crate::dxc::tests::tiny_exe;
use crate::layers::{self, Resolved};
use crate::pe::{self, Info};
use crate::registry::{self, Entry};
use crate::runner::{self, Launch, RunOptions};
use crate::testing::{FakeSystem, Sandbox};
use crate::util::{self, Env, Error, Json};
use crate::{anticheat, journal, prefix, shortcuts, steam};

const SYSTEM_REG: &str = r#"WINE REGISTRY Version 2
;; All keys relative to \\Machine

#arch=win64

[Software\\7-Zip] 1796382370
#time=1dc65c1b2a3c4d0
"Path"="C:\\Program Files\\7-Zip\\"

[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\7-Zip] 1796382370
#time=1dc65c1b2a3c4d0
"DisplayIcon"="C:\\Program Files\\7-Zip\\7zFM.exe"
"DisplayName"="7-Zip 23.01 (x64)"
"DisplayVersion"="23.01"
"InstallLocation"="C:\\Program Files\\7-Zip\\"
"NoModify"=dword:00000001
"Publisher"="Igor Pavlov"
"QuietUninstallString"="\"C:\\Program Files\\7-Zip\\Uninstall.exe\" /S"
"UninstallString"="\"C:\\Program Files\\7-Zip\\Uninstall.exe\""

[Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\7-Zip\\Sub] 1796382370
"x"="y"

[Software\\Wow6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{D535B019-7406-58F2-8408-EA9A188713EF}] 1796382370
"DisplayName"="Wine Mono Windows Support"
"Publisher"="The Wine Project"
"UninstallString"="MsiExec.exe /I{D535B019-7406-58F2-8408-EA9A188713EF}"
"WindowsInstaller"=dword:00000001

[Software\\Wow6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Caf\x00e9_is1] 1796382370
"DisplayName"="Caf\x00e9 \"Deluxe\""
"UninstallString"="C:\\Program Files (x86)\\Cafe\\unins000.exe"
"SystemComponent"=dword:00000000
"#;

const USER_REG: &str = r#"WINE REGISTRY Version 2
;; All keys relative to \\User\\S-1-5-21-0-0-0-1000

[Control Panel\\Desktop] 1796382370
"FontSmoothing"="2"
"LogPixels"=dword:00000060

[Software\\Wine\\Drivers] 1796382370
"Graphics"="x11"
"#;

/// The machine of the Python tests: umu-run and wine, and the packages that bring them.
fn fake() -> FakeSystem {
    FakeSystem::new(&[("umu-run", "/usr/bin/umu-run"), ("wine", "/usr/bin/wine")], &["umu-launcher", "wine", "wine-mono", "wine-gecko"])
}

fn strings(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| s.to_string()).collect()
}

fn s(path: impl AsRef<Path>) -> String {
    util::pstr(path.as_ref())
}

/// What the Sandbox's environment is, around a given home: as the Python
/// Sandbox has it (USER=ada, scale 2), but with the theme said, so the
/// desktop is never asked, and no display, so zenity never is.
fn env_for(base: &Env, home: &Path) -> Env {
    let mut env = base.clone();
    env.insert("HOME".into(), s(home));
    env.insert("OWL_SETTINGS".into(), s(home.join("settings.json")));
    env.insert("XDG_CONFIG_HOME".into(), s(home.join(".config")));
    env.insert("USER".into(), "ada".into());
    env.insert("OWL_COMPAT_SCALE".into(), "2".into());
    env.remove("DISPLAY");
    env.remove("WAYLAND_DISPLAY");
    env
}

/// A throwaway home with a fake prefix in it, linked out (RunnerTest.setUp).
struct Sb {
    _sandbox: Sandbox,
    home: PathBuf,
    cfg: Config,
}

impl Sb {
    fn bare() -> Sb {
        let sandbox = Sandbox::new();
        let home = util::realpath(&sandbox.home);
        let env = env_for(&sandbox.env, &home);
        let cfg = Config::with_env(env.clone(), "");
        Sb { _sandbox: sandbox, home, cfg }
    }

    fn new() -> Sb {
        let sb = Sb::bare();
        fake_prefix(&sb.cfg);
        prefix::ensure_links(&sb.cfg).unwrap();
        sb
    }

    fn settings(&mut self, compat: Json) {
        util::write_json(&self.cfg.settings_file, &json!({"compatibility": compat})).unwrap();
        self.cfg.reload();
    }

    fn programs(&self) -> PathBuf {
        self.cfg.folder("programs")
    }

    /// A shell script made executable.
    fn script(&self, path: &Path, body: &str) {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, format!("#!/bin/sh\n{body}\n")).unwrap();
        fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
    }
}

/// What a layer leaves behind: real folders where the links will be.
fn fake_prefix(cfg: &Config) {
    let c = cfg.drive_c();
    for folder in ["Program Files/Common Files", "Program Files (x86)", "ProgramData/Microsoft/Windows/Start Menu/Programs",
                   "windows/system32", "users/Public/Desktop"] {
        fs::create_dir_all(c.join(folder)).unwrap();
    }
    let user = c.join("users").join("ada");
    for folder in ["Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos", "Saved Games",
                   "AppData/Roaming/Microsoft", "AppData/Local/Temp", "AppData/LocalLow"] {
        fs::create_dir_all(user.join(folder)).unwrap();
    }
    fs::write(user.join("AppData/Local/Temp/junk.tmp"), "t").unwrap();
    fs::write(user.join("AppData/Roaming/Microsoft/keep.ini"), "k").unwrap();
    fs::write(user.join("Documents/letter.txt"), "from windows").unwrap();
    let p = &cfg.prefix;
    fs::write(p.join("system.reg"), SYSTEM_REG).unwrap();
    fs::write(p.join("user.reg"), USER_REG).unwrap();
    fs::create_dir(p.join("dosdevices")).unwrap();
    symlink("../drive_c", p.join("dosdevices/c:")).unwrap();
    symlink("/", p.join("dosdevices/z:")).unwrap();
}

fn append(path: &Path, text: &str) {
    let mut all = fs::read_to_string(path).unwrap_or_default();
    all.push_str(text);
    fs::write(path, all).unwrap();
}

/// Z: and the path, as Windows names a Linux file.
fn z(path: &Path) -> String {
    format!("Z:{}", util::real(path).replace('/', "\\"))
}

fn refusal<T: std::fmt::Debug>(result: Result<T, Error>) -> String {
    match result {
        Err(Error::Refused(m)) => m,
        other => panic!("not refused: {other:?}"),
    }
}

fn plan(cfg: &Config, path: &Path, args: &[&str]) -> Result<Launch, Error> {
    runner::plan(cfg, &s(path), &strings(args))
}

// ---------- .lnk files, as tests_core builds them ----------

const IS_UNICODE: u32 = 0x80;
const HAS_LINK_INFO: u32 = 0x2;
const HAS_WORKING_DIR: u32 = 0x10;
const HAS_ARGUMENTS: u32 = 0x20;
const CLSID: [u8; 16] = [0x01, 0x14, 0x02, 0, 0, 0, 0, 0, 0xc0, 0, 0, 0, 0, 0, 0, 0x46];

fn wide(text: &str) -> Vec<u8> {
    text.encode_utf16().flat_map(u16::to_le_bytes).collect()
}

/// A .lnk as Windows (or Wine) writes one: a link info with the target, and
/// the working folder and arguments.
fn shortcut(target: &str, arguments: &str, working_dir: &str) -> Vec<u8> {
    let mut flags = IS_UNICODE | HAS_LINK_INFO;
    let mut body = Vec::new();
    let mut base: Vec<u8> = target.chars().map(|c| u8::try_from(c as u32).expect("a Latin-1 character")).collect();
    base.push(0);
    let header = 0x1cu32;
    let mut info: Vec<u8> = Vec::new();
    for n in [0, header, 1, 0, header, 0, header + base.len() as u32] {
        info.extend(n.to_le_bytes());
    }
    info.extend(&base);
    info.push(0);
    body.extend((info.len() as u32).to_le_bytes());
    body.extend(&info[4..]);
    for (flag, text) in [(HAS_WORKING_DIR, working_dir), (HAS_ARGUMENTS, arguments)] {
        if !text.is_empty() {
            flags |= flag;
            body.extend((text.encode_utf16().count() as u16).to_le_bytes());
            body.extend(wide(text));
        }
    }
    let mut out = Vec::new();
    out.extend(0x4Cu32.to_le_bytes());
    out.extend(CLSID);
    out.extend(flags.to_le_bytes());
    out.extend(0x20u32.to_le_bytes());
    out.extend([0u8; 24]);
    out.extend(0u32.to_le_bytes());
    out.extend(2i32.to_le_bytes());
    out.extend(1u32.to_le_bytes());
    out.extend([0u8; 12]);
    out.extend(body);
    out.extend([0u8; 4]);
    out
}

// ---------- RunnerTest ----------

#[test]
fn plans_by_kind_of_file() {
    let sb = Sb::new();
    let cfg = &sb.cfg;
    let folder = sb.home.join("Stuff/A Game");
    fs::create_dir_all(&folder).unwrap();
    for name in ["game.exe", "setup.msi", "go.bat", "manual.pdf"] {
        fs::write(folder.join(name), "x").unwrap();
    }
    let zf = z(&folder);
    let exe = plan(cfg, &folder.join("game.exe"), &["-windowed"]).unwrap();
    assert_eq!((exe.args, exe.cwd, exe.target), (vec![format!("{zf}\\game.exe"), "-windowed".into()], s(&folder), Some(s(folder.join("game.exe")))));
    assert_eq!(plan(cfg, &folder.join("setup.msi"), &["/qn"]).unwrap().args, vec!["msiexec".into(), "/i".into(), format!("{zf}\\setup.msi"), "/qn".to_string()]);
    assert_eq!(plan(cfg, &folder.join("go.bat"), &[]).unwrap().args, vec!["cmd".into(), "/c".into(), "call".into(), format!("{zf}\\go.bat")]);
    // What Windows opens it with, when something does.
    let why = refusal(plan(cfg, &folder.join("manual.pdf"), &[]));
    assert!(why.contains("no Windows program here opens .pdf"), "{why}");
    append(&cfg.prefix.join("system.reg"),
           "\n[Software\\\\Classes\\\\.pdf] 1\n@=\"pdffile\"\n\n[Software\\\\Classes\\\\pdffile\\\\shell\\\\open\\\\command] 1\n@=\"C:\\\\r.exe \\\"%1\\\"\"\n");
    let other = plan(cfg, &folder.join("manual.pdf"), &[]).unwrap();
    assert_eq!((other.args[..3].to_vec(), other.tracked), (strings(&["start", "/wait", "/unix"]), false));
    for (name, start) in [("a.msp", vec!["msiexec", "/p"]), ("a.vbs", vec!["wscript"]), ("a.reg", vec!["regedit"]), ("a.cpl", vec!["control"])] {
        fs::write(folder.join(name), "x").unwrap();
        let mut want = strings(&start);
        want.push(format!("{zf}\\{name}"));
        if name == "a.vbs" && util::isatty(1) {
            // In a terminal it is cscript, whose output is seen there.
            want[0] = "cscript".into();
        }
        assert_eq!(plan(cfg, &folder.join(name), &[]).unwrap().args, want, "{name}");
    }
    for (name, why) in [("a.ps1", "PowerShell"), ("a.msix", "Store"), ("a.DLL", "part of a program"), ("a.jar", "Java")] {
        fs::write(folder.join(name), "x").unwrap();
        let said = refusal(plan(cfg, &folder.join(name), &[]));
        assert!(said.contains(why), "{name}: {said}");
    }
    // An installed program is run by its place under C:, in its own folder.
    let app = sb.programs().join("App");
    fs::create_dir(&app).unwrap();
    fs::write(app.join("app.exe"), "x").unwrap();
    let installed = plan(cfg, &app.join("app.exe"), &[]).unwrap();
    assert_eq!(installed.args, strings(&["C:\\Program Files\\App\\app.exe"]));
    assert_eq!(installed.cwd, s(cfg.drive_c().join("Program Files/App")));
    // A shortcut runs its target, with its arguments, in its folder.
    let link = sb.home.join("App.lnk");
    fs::write(&link, shortcut("C:\\Program Files\\App\\app.exe", "-a \"b c\"", "C:\\windows")).unwrap();
    let planned = plan(cfg, &link, &["extra"]).unwrap();
    assert_eq!(planned.args, strings(&["C:\\Program Files\\App\\app.exe", "-a", "b c", "extra"]));
    assert_eq!((planned.cwd, planned.target), (s(cfg.drive_c().join("windows")), Some(s(cfg.drive_c().join("Program Files/App/app.exe")))));
    fs::write(&link, shortcut("C:\\Program Files\\Gone\\gone.exe", "", "")).unwrap();
    refusal(plan(cfg, &link, &[]));
}

#[test]
fn shortcuts_to_links_folders_and_damage() {
    let sb = Sb::new();
    let cfg = &sb.cfg;
    let page = sb.home.join("page.url");
    fs::write(&page, "[InternetShortcut]\r\nURL=https://example.com/a?b=c\r\n").unwrap();
    assert_eq!(plan(cfg, &page, &[]).unwrap().opens, "https://example.com/a?b=c");
    fs::write(&page, "[InternetShortcut]\nURL=com.epic.launcher://apps/x\n").unwrap();
    let why = refusal(plan(cfg, &page, &[]));
    assert!(why.contains("no Windows program here opens such links"), "{why}");
    append(&cfg.prefix.join("user.reg"),
           "\n[Software\\\\Classes\\\\com.epic.launcher] 1\n\"URL Protocol\"=\"\"\n\n[Software\\\\Classes\\\\com.epic.launcher\\\\shell\\\\open\\\\command] 1\n@=\"C:\\\\e.exe %1\"\n");
    assert_eq!(plan(cfg, &page, &[]).unwrap().args, strings(&["start", "/wait", "com.epic.launcher://apps/x"]));
    // plan_link by itself, as plan hands it .url files.
    assert_eq!(runner::plan_link(cfg, &page, "/").unwrap().args, strings(&["start", "/wait", "com.epic.launcher://apps/x"]));
    fs::write(&page, "[InternetShortcut]\nURL=file:///etc/passwd\n").unwrap();
    refusal(plan(cfg, &page, &[]));
    fs::create_dir(sb.programs().join("App")).unwrap();
    fs::write(sb.programs().join("App/app.exe"), "x").unwrap();
    let link = sb.home.join("a.lnk");
    fs::write(&link, shortcut("%ProgramFiles%\\App\\app.exe", "", "")).unwrap();
    assert_eq!(plan(cfg, &link, &[]).unwrap().args, strings(&["C:\\Program Files\\App\\app.exe"]));
    fs::write(&link, shortcut("C:\\Program Files\\App", "", "")).unwrap();
    assert_eq!(plan(cfg, &link, &[]).unwrap().opens, s(sb.programs().join("App")));
    fs::write(&link, &shortcut("C:\\Program Files\\App", "", "")[..80]).unwrap();
    let why = refusal(plan(cfg, &link, &[]));
    assert!(why.contains("not a shortcut that can be read"), "{why}");
}

/// The part of arguments_that_are_linux_paths that hangs on the folder the
/// command was typed in: run by arguments_that_are_linux_paths, as a process
/// of its own in that folder (a test changing its own would change every
/// other test's).
#[test]
#[ignore]
fn arguments_named_from_where_typed() {
    let Ok(home) = std::env::var("OWL_TEST_RUNNER_HOME") else { return };
    let home = PathBuf::from(home);
    let cfg = Config::with_env(env_for(&Sandbox::new().env, &home), "");
    let rom = home.join("roms/base rom.z64");
    assert_eq!(util::cwd(), rom.parent().unwrap());
    assert_eq!(runner::windows_argument(&cfg, "base rom.z64", &s(&home)), z(&rom));
    assert_eq!(runner::windows_argument(&cfg, "base rom.z64", &s(rom.parent().unwrap())), "base rom.z64");
    assert_eq!(runner::windows_argument(&cfg, "base rom.z64", ""), "base rom.z64");
}

#[test]
fn arguments_that_are_linux_paths() {
    let mut sb = Sb::new();
    let rom = sb.home.join("roms/base rom.z64");
    fs::create_dir(rom.parent().unwrap()).unwrap();
    fs::write(&rom, "x").unwrap();
    let zr = z(&rom);
    let one = |cfg: &Config, text: &str| runner::windows_argument(cfg, text, "");
    assert_eq!(one(&sb.cfg, &s(&rom)), zr);
    let uri = format!("file://{}", s(&rom).replace(' ', "%20"));
    assert_eq!(one(&sb.cfg, &uri), zr);
    assert_eq!(one(&sb.cfg, &s(sb.programs())), "C:\\Program Files");
    // Switches, and what isn't there.
    let new = format!("{}.new", s(&rom));
    for text in ["/S", "/home", "/tmp/", "/D=C:\\x", "--out", "build", "C:\\x", &new] {
        assert_eq!(one(&sb.cfg, text), text);
    }
    let child = Command::new(std::env::current_exe().unwrap())
        .args(["--exact", "tests_runner::arguments_named_from_where_typed", "--ignored", "--quiet", "--test-threads=1"])
        .current_dir(rom.parent().unwrap())
        .env("OWL_TEST_RUNNER_HOME", &sb.home)
        .output()
        .unwrap();
    let said = String::from_utf8_lossy(&child.stdout);
    assert!(child.status.success() && said.contains("1 passed"), "{said}");
    sb.settings(json!({"pathArguments": false}));
    assert_eq!(one(&sb.cfg, &s(&rom)), s(&rom));
}

/// A program's first bytes: MZ, then a PE (or NE, or no) header with its
/// machine and subsystem.
fn program(home: &Path, name: &str, machine: u16, subsystem: u16, magic: &[u8; 4]) -> String {
    let mut head = b"MZ".to_vec();
    head.extend([0u8; 62]);
    head[0x3c..0x40].copy_from_slice(&64u32.to_le_bytes());
    let mut new = magic.to_vec();
    new.extend([0u8; 120]);
    new[4..6].copy_from_slice(&machine.to_le_bytes());
    new[24 + 68..24 + 70].copy_from_slice(&subsystem.to_le_bytes());
    head.extend(new);
    fs::write(home.join(name), head).unwrap();
    s(home.join(name))
}

#[test]
fn programs_no_layer_runs() {
    let sb = Sb::new();
    let h = &sb.home;
    let proton = Resolved { name: "x".into(), ..Resolved::new("proton", "proton") };
    assert!(runner::check_program(&proton, &program(h, "c.exe", 0x8664, 3, b"PE\0\0")).unwrap().console);
    assert!(!runner::check_program(&proton, &program(h, "g.exe", 0x8664, 2, b"PE\0\0")).unwrap().console);
    for (path, why) in [(program(h, "o.exe", 0x8664, 2, b"NE\0\0"), "16-bit"), (program(h, "d.exe", 0x8664, 2, b"\0\0\0\0"), "DOSBox")] {
        let said = refusal(runner::check_program(&proton, &path));
        assert!(said.contains(why), "{said}");
    }
    if !layers::for_this_machine("x", Some("aarch64")) {
        let said = refusal(runner::check_program(&proton, &program(h, "a.exe", 0xaa64, 2, b"PE\0\0")));
        assert!(said.contains("ARM"), "{said}");
    }
    // Not a program: nothing to look at.
    assert_eq!(runner::check_program(&proton, &s(h.join("notes.txt"))).unwrap(), pe::program_kind(Path::new("/dev/null")));
}

fn wait_for(seconds: f64, mut done: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + Duration::from_secs_f64(seconds);
    while Instant::now() < deadline {
        if done() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    done()
}

/// NewShortcuts looks every EVERY (3) seconds, and syncs once what it sees
/// has stopped changing: this takes two looks, some 6 seconds.
#[test]
fn entries_appear_while_the_installer_still_runs() {
    let sb = Sb::new();
    let cfg = &sb.cfg;
    let app = sb.programs().join("App");
    fs::create_dir(&app).unwrap();
    fs::write(app.join("app.exe"), b"MZ").unwrap();
    let menu = cfg.drive_c().join("ProgramData/Microsoft/Windows/Start Menu/Programs");
    let entry = cfg.applications.join("windows-like-app-my-app.desktop");
    let wine = Resolved { name: "x".into(), wine: Some("/usr/bin/wine".into()), ..Resolved::new("wine", "wine") };
    {
        let _watching = runner::NewShortcuts::start(cfg, &wine);
        std::thread::sleep(Duration::from_millis(300));
        fs::write(menu.join("My App.lnk"), shortcut("C:\\Program Files\\App\\app.exe", "", "")).unwrap();
        assert!(wait_for(runner::NewShortcuts::EVERY * 3.0, || entry.exists()), "no {}", entry.display());
    }
    // Over: nothing more is written.
    fs::remove_file(&entry).unwrap();
    fs::write(menu.join("Other.lnk"), shortcut("C:\\Program Files\\App\\app.exe", "", "")).unwrap();
    std::thread::sleep(Duration::from_millis(300));
    assert!(!entry.exists());
}

#[test]
fn a_console_of_its_own() {
    let sb = Sb::new();
    let mut launch = Launch::new(strings(&["cmd", "/c", "call", "Z:\\a b\\t.bat", "100%", "x&y"]), "/", None, true, "", "");
    let script = runner::in_console(&sb.cfg, &mut launch).unwrap();
    let text = String::from_utf8(fs::read(&script).unwrap()).unwrap();
    assert!(text.contains("call \"Z:\\a b\\t.bat\" 100%%%% \"x&y\"\r\n"), "{text}");
    assert_eq!(launch.args[..3].to_vec(), strings(&["wineconsole", "cmd", "/c"]));
    assert_eq!(launch.args[3], prefix::to_windows(&sb.cfg, &script));
}

#[test]
fn steams_games() {
    let mut sb = Sb::new();
    let game = sb.cfg.steam.join("steamapps/common/Dark Game");
    fs::create_dir_all(game.join("bin")).unwrap();
    let exe = game.join("bin/game.exe");
    fs::write(&exe, "x").unwrap();
    fs::write(sb.cfg.steam.join("steamapps/appmanifest_42.acf"),
              "\"AppState\"\n{\n\t\"appid\"\t\t\"42\"\n\t\"name\"\t\t\"Dark Game™\"\n\t\"installdir\"\t\t\"Dark Game\"\n}\n").unwrap();
    assert_eq!(steam::game_of(&sb.cfg, &exe), Some(steam::Game { id: "42".into(), name: "Dark Game™".into() }));
    assert_eq!(steam::game_of(&sb.cfg, &sb.home.join("x.exe")), None);
    let bin = sb.home.join("bin");
    let seen = sb.home.join("seen");
    let exe_s = s(&exe);
    // Only the fake steam and zenity are on PATH (the scripts need nothing else).
    fs::create_dir_all(&bin).unwrap();
    sb.cfg.env.insert("PATH".into(), s(&bin));
    // No Steam: nothing to hand it to.
    assert_eq!(runner::through_steam(&sb.cfg, &exe_s, false), Some(false));
    sb.script(&bin.join("steam"), &format!("echo \"$1\" > '{}'", s(&seen)));
    sb.script(&bin.join("zenity"), "exit 1");
    // From a terminal: said, and run here.
    assert_eq!(runner::through_steam(&sb.cfg, &exe_s, true), Some(false));
    // No display: nobody to ask, run here.
    assert_eq!(runner::through_steam(&sb.cfg, &exe_s, false), Some(false));
    sb.cfg.env.insert("DISPLAY".into(), ":none".into());
    assert!(runner::can_ask(&sb.cfg));
    assert_eq!(runner::through_steam(&sb.cfg, &exe_s, false), None);
    sb.script(&bin.join("zenity"), "echo \"Run it here\"; exit 1");
    assert_eq!(runner::through_steam(&sb.cfg, &exe_s, false), Some(false));
    sb.script(&bin.join("zenity"), "exit 0"); // remembered: not asked again
    assert_eq!(runner::through_steam(&sb.cfg, &exe_s, false), Some(false));
    assert_eq!(steam::chosen(&sb.cfg, &exe), "here");
    steam::remember(&sb.cfg, &exe, "steam").unwrap();
    assert_eq!(runner::through_steam(&sb.cfg, &exe_s, false), Some(true));
    assert!(wait_for(2.0, || fs::read_to_string(&seen).map(|t| !t.is_empty()).unwrap_or(false)));
    assert_eq!(fs::read_to_string(&seen).unwrap(), "steam://rungameid/42\n");
    // Steam's games left to Steam's own choosing: run here.
    let mut sb2 = sb;
    let env = sb2.cfg.env.clone();
    sb2.settings(json!({"steamGames": false}));
    sb2.cfg.env = env;
    assert_eq!(runner::through_steam(&sb2.cfg, &exe_s, false), Some(false));
}

#[test]
fn anti_cheat() {
    let sb = Sb::new();
    let cfg = &sb.cfg;
    let game = sb.programs().join("Game");
    fs::create_dir_all(game.join("EasyAntiCheat")).unwrap();
    fs::create_dir(game.join("bin")).unwrap();
    let exe = game.join("bin/game.exe");
    fs::write(&exe, "x").unwrap();
    let none = Info::default();
    assert!(anticheat::warning(cfg, &exe, &none).contains("Proton EasyAntiCheat Runtime"));
    // Told once, the first time it runs, and remembered by its real path.
    let told = cfg.shared_state.join("anticheat-told.json");
    runner::warn_once(cfg, &s(&exe));
    assert_eq!(util::read_json(&told), Some(json!([util::real(&exe)])));
    runner::warn_once(cfg, &s(&exe));
    assert_eq!(util::read_json(&told), Some(json!([util::real(&exe)])));
    // Nothing to say: nothing remembered.
    let other = sb.home.join("other.exe");
    fs::write(&other, "x").unwrap();
    runner::warn_once(cfg, &s(&other));
    assert_eq!(util::read_json(&told), Some(json!([util::real(&exe)])));
    let runtime = cfg.steam.join("steamapps/common/Proton EasyAntiCheat Runtime");
    fs::create_dir_all(&runtime).unwrap();
    assert_eq!(anticheat::warning(cfg, &exe, &none), "");
    let proton = Resolved { name: "x".into(), ..Resolved::new("proton", "proton") };
    let env = layers::build_env(cfg, &proton, Some(&Env::new()), layers::GAMEID_BASE, false, &[], &json!({}));
    assert_eq!(env["PROTON_EAC_RUNTIME"], s(&runtime));
    assert!(anticheat::warning(cfg, &sb.home.join("Battlefield_6_setup.exe"), &none).contains("real Windows"));
    let named = Info { name: "Battlefield 1942".into(), ..Info::default() };
    assert_eq!(anticheat::warning(cfg, &sb.home.join("other.exe"), &named), "");
}

#[test]
fn a_games_own_windows() {
    let mut sb = Sb::new();
    let app = sb.programs().join("7-Zip");
    fs::create_dir(&app).unwrap();
    let exe = app.join("7zFM.exe");
    fs::write(&exe, b"MZ").unwrap();
    let program = journal::program_for_file(&sb.cfg, &exe, None, None).0;
    let name = runner::own_on(&sb.cfg, &program).unwrap();
    // own_on writes the settings; Python's changes the cfg it is given too.
    sb.cfg.reload();
    let own = runner::own_windows(&sb.cfg, &s(&exe), None).expect("a Windows of its own");
    assert_eq!((own.environment.clone(), own.of.clone()), (name.clone(), program.clone()));
    // The same folders, a registry of its own, and the same window to the taskbar.
    assert_eq!(own.links()[0], (own.drive_c().join("Program Files"), sb.programs()));
    assert_eq!(prefix::ensure_links(&own).unwrap(), Vec::<String>::new());
    let reg = own.prefix.join("system.reg");
    assert!(reg.is_file() && !util::is_link(&reg));
    assert_eq!(shortcuts::program_number(&own, &exe, Some(&program)), shortcuts::program_number(&sb.cfg, &exe, Some(&program)));
    let proton = Resolved { name: "x".into(), ..Resolved::new("proton", "proton") };
    assert_eq!(shortcuts::sync(&own, &proton)["written"], json!([]));
    refusal(runner::own_on(&sb.cfg, &program));
    runner::own_off(&sb.cfg, &program).unwrap();
    sb.cfg.reload();
    assert!(runner::own_windows(&sb.cfg, &s(&exe), None).is_none());
    assert!(!own.prefix.exists());
    assert!(exe.exists());
    assert_eq!(sb.cfg.c.get("programs"), Some(&json!({})));
    // Back already: nothing to undo.
    refusal(runner::own_off(&sb.cfg, &program));
}

#[test]
fn tools() {
    let sb = Sb::new();
    assert_eq!(runner::plan_tool(&sb.cfg, "regedit", &strings(&["/S", "a.reg"])).unwrap().args, strings(&["regedit", "/S", "a.reg"]));
    assert!(!runner::plan_tool(&sb.cfg, "winecfg", &[]).unwrap().tracked);
    refusal(runner::plan_tool(&sb.cfg, "format", &[]));
}

#[test]
fn asking_first() {
    let mut sb = Sb::new();
    let download = sb.home.join("Downloads/setup.exe");
    fs::create_dir_all(download.parent().unwrap()).unwrap();
    fs::write(&download, "x").unwrap();
    let d = s(&download);
    let digest = pe::sha256(&download).unwrap();
    assert!(runner::needs_confirm(&sb.cfg, &d, &digest, false, false));
    assert!(!runner::needs_confirm(&sb.cfg, &d, &digest, true, false));
    assert!(!runner::needs_confirm(&sb.cfg, &d, &digest, false, true));
    let installed = sb.programs().join("app.exe");
    fs::write(&installed, "x").unwrap();
    assert!(!runner::needs_confirm(&sb.cfg, &s(&installed), &digest, false, false));
    assert!(!runner::needs_confirm(&sb.cfg, &s(sb.cfg.drive_c().join("windows/notepad.exe")), &digest, false, false));
    // Without a display there is nobody to ask, and it runs.
    assert_eq!(runner::ask(&sb.cfg, &d, &Info::default(), ""), "run");
    runner::remember(&sb.cfg, &d, &digest).unwrap();
    assert!(!runner::needs_confirm(&sb.cfg, &d, &digest, false, false));
    assert_eq!(util::s(&runner::trusted(&sb.cfg)[&digest], "path"), d);
    // Remembered by what the file is, not what it is called.
    fs::write(&download, "something else").unwrap();
    assert!(runner::needs_confirm(&sb.cfg, &d, &pe::sha256(&download).unwrap(), false, false));
    sb.settings(json!({"confirm": false}));
    assert!(!runner::needs_confirm(&sb.cfg, &d, "other", false, false));
    let info = Info { name: "A & B".into(), version: "1.0".into(), ..Info::default() };
    let text = runner::confirm_text(&d, &info, "");
    assert!(text.contains("A &amp; B 1.0"), "{text}");
    assert!(text.contains("Publisher: not stated"), "{text}");
    assert!(text.contains(&s(download.parent().unwrap())), "{text}");
    // A zenity that answers: its three answers.
    let bin = sb.home.join("bin");
    sb.cfg.env.insert("PATH".into(), s(&bin));
    sb.cfg.env.insert("DISPLAY".into(), ":none".into());
    for (body, answer) in [("exit 0", "run"), ("exit 1", "cancel"), (&format!("echo \"{}\"; exit 1", runner::ALWAYS) as &str, "always")] {
        sb.script(&bin.join("zenity"), body);
        assert_eq!(runner::ask(&sb.cfg, &d, &info, ""), answer, "{body}");
    }
}

#[test]
fn lock_and_runs_in_progress() {
    let sb = Sb::new();
    let cfg = &sb.cfg;
    let other;
    {
        let _lock = runner::locked(cfg).unwrap();
        // Someone else waits their turn.
        other = Command::new("flock")
            .arg(cfg.state.join("lock"))
            .args(["-c", "echo in"])
            .stdout(Stdio::piped())
            .spawn();
        let Ok(mut other) = other else { return };
        std::thread::sleep(Duration::from_millis(300));
        assert!(other.try_wait().unwrap().is_none());
        drop(_lock);
        let out = other.wait_with_output().unwrap();
        assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), "in");
    }
    let active = cfg.state.join("active");
    fs::create_dir_all(&active).unwrap();
    // SAFETY: getppid has no arguments and can't fail.
    let parent = unsafe { libc::getppid() };
    util::write_json(active.join("me.json"), &json!({"pid": util::getpid(), "name": "me"})).unwrap();
    util::write_json(active.join("parent.json"), &json!({"pid": parent, "name": "other"})).unwrap();
    util::write_json(active.join("dead.json"), &json!({"pid": (1 << 22) + 12345, "name": "gone"})).unwrap();
    let names: Vec<String> = runner::active_runs(cfg, Some(util::getpid())).iter().map(|r| util::s(r, "name")).collect();
    assert_eq!(names, strings(&["other"]));
    assert!(!active.join("dead.json").exists());
    assert!(runner::in_use(cfg));
    let mut all: Vec<String> = runner::active_runs(cfg, None).iter().map(|r| util::s(r, "name")).collect();
    all.sort();
    assert_eq!(all, strings(&["me", "other"]));
}

#[test]
fn refusals() {
    let mut sb = Sb::new();
    let at = |path: &str| RunOptions { path: Some(path.into()), ..RunOptions::default() };
    sb.settings(json!({"enabled": false}));
    refusal(runner::run(&sb.cfg, at("/x.exe"), &fake()));
    sb.settings(json!({"layer": "wine"}));
    let why = refusal(runner::run(&sb.cfg, at("/x.exe"), &FakeSystem::new(&[], &[])));
    assert!(why.contains("wine, wine-mono, wine-gecko"), "{why}");
    let why = refusal(runner::run(&sb.cfg, at(&s(sb.home.join("missing.exe"))), &fake()));
    assert!(why.contains("not a file"), "{why}");
    // What no layer runs is refused before anything is set up.
    let ps = sb.home.join("a.ps1");
    fs::write(&ps, "x").unwrap();
    assert!(refusal(runner::run(&sb.cfg, at(&s(&ps)), &fake())).contains("PowerShell"));
    let dos = program(&sb.home, "d.exe", 0x8664, 2, b"\0\0\0\0");
    assert!(refusal(runner::run(&sb.cfg, at(&dos), &fake())).contains("DOSBox"));
    assert!(!sb.cfg.shared_state.join("logs").exists());
}

// ---------- run(), with a fake wine ----------

/// A Wine that is a shell script: it notes where it ran, in which prefix and
/// with what, and plays an installer that adds a program, its shortcut and
/// its Uninstall entry, or a program that fails.
fn fake_wine(sb: &mut Sb) -> PathBuf {
    let wine = sb.home.join("w/bin/wine");
    sb.script(&wine, r#"printf '%s|%s|%s\n' "$PWD" "$WINEPREFIX" "$*" >> "$HOME/wine.log"
case "$1" in
  *setup.exe)
    mkdir -p "$WINEPREFIX/drive_c/Program Files/Tool"
    cp "$HOME/tool.bin" "$WINEPREFIX/drive_c/Program Files/Tool/tool.exe"
    cp "$HOME/tool.lnk" "$WINEPREFIX/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Tool.lnk"
    cat "$HOME/tool.reg" >> "$WINEPREFIX/system.reg"
    ;;
  *fail.exe) exit 3 ;;
esac
exit 0"#);
    sb.script(&sb.home.join("w/bin/wineserver"), "exit 0");
    fs::write(sb.home.join("tool.bin"), tiny_exe(&[("ProductName", "Tool")], 0x8664)).unwrap();
    fs::write(sb.home.join("tool.lnk"), shortcut("C:\\Program Files\\Tool\\tool.exe", "", "")).unwrap();
    fs::write(sb.home.join("tool.reg"),
              "\n[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Uninstall\\\\Tool] 1796382370\n\"DisplayName\"=\"Tool\"\n\"Publisher\"=\"Maker\"\n\"InstallLocation\"=\"C:\\\\Program Files\\\\Tool\"\n\"UninstallString\"=\"C:\\\\Program Files\\\\Tool\\\\uninst.exe\"\n").unwrap();
    sb.settings(json!({"layer": "custom", "customPath": s(sb.home.join("w")), "snapshots": 0,
                       "shaderCompiler": false, "directxVulkan": false}));
    wine
}

/// (cwd, WINEPREFIX, arguments) of each time the fake wine ran.
fn wine_runs(sb: &Sb) -> Vec<(String, String, String)> {
    fs::read_to_string(sb.home.join("wine.log"))
        .unwrap_or_default()
        .lines()
        .map(|l| {
            let mut p = l.splitn(3, '|');
            (p.next().unwrap().into(), p.next().unwrap_or("").into(), p.next().unwrap_or("").into())
        })
        .collect()
}

#[test]
fn a_run_with_a_custom_wine_records_the_install() {
    let mut sb = Sb::new();
    let wine = fake_wine(&mut sb);
    let resolved = layers::resolve(&sb.cfg, None, None, &fake());
    assert_eq!((resolved.kind.as_str(), resolved.wine.clone()), ("wine", Some(s(&wine))));
    // Last used by Proton: this layer updates it first.
    let proton = Resolved { name: "UMU-Proton-9.0".into(), ..Resolved::new("proton", "proton") };
    prefix::write_marker(&sb.cfg, &proton, &[]).unwrap();
    let setup = sb.home.join("Installers/setup.exe");
    fs::create_dir_all(setup.parent().unwrap()).unwrap();
    fs::write(&setup, tiny_exe(&[("FileDescription", "Tool Setup"), ("ProductName", "Tool")], 0x8664)).unwrap();
    let options = RunOptions { path: Some(s(&setup)), args: strings(&["/S"]), ..RunOptions::default() };
    assert_eq!(runner::run(&sb.cfg, options, &fake()).unwrap(), 0);

    let runs = wine_runs(&sb);
    // The new layer updates the prefix first, then the installer runs in its folder.
    assert_eq!(runs.len(), 2, "{runs:?}");
    assert_eq!((runs[0].1.as_str(), runs[0].2.as_str()), (s(&sb.cfg.prefix).as_str(), "wineboot -u"));
    assert_eq!(runs[1], (s(setup.parent().unwrap()), s(&sb.cfg.prefix), format!("{} /S", z(&setup))));
    assert_eq!(util::s(&prefix::marker(&sb.cfg), "layer"), "custom");
    // Its files, its entry and its shortcut are the program's.
    let tool = sb.programs().join("Tool/tool.exe");
    assert!(tool.is_file());
    let records = journal::records(&sb.cfg);
    let record = records.iter().find(|r| util::s(r, "name") == "Tool").unwrap_or_else(|| panic!("{records:?}"));
    assert_eq!(util::s(record, "installDir"), util::real(sb.programs().join("Tool")));
    assert_eq!(util::s(record, "publisher"), "Maker");
    assert_eq!(util::s(record, "uninstallKey"), "HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Tool");
    assert_eq!(util::s(&record["installer"], "path"), s(&setup));
    assert_eq!(util::s(&record["installer"], "sha256"), pe::sha256(&setup).unwrap());
    let added = serde_json::to_string(record).unwrap();
    assert!(added.contains("tool.exe"), "{added}");
    let entries: Vec<String> = util::list_dir(&sb.cfg.applications).unwrap_or_default();
    assert!(entries.iter().any(|e| e.starts_with("windows-like-") && e.ends_with(".desktop")), "{entries:?}");
    // The run is over: it is no longer among those in progress, and the log stays.
    assert!(runner::active_runs(&sb.cfg, None).is_empty());
    assert!(!util::glob_names(sb.cfg.shared_state.join("logs"), "*.log").is_empty());
    // Asked about by nobody (no display), so not remembered either.
    assert!(runner::trusted(&sb.cfg).as_object().unwrap().is_empty());

    // Again: the prefix is this layer's now, so it isn't updated.
    let tool_run = RunOptions { path: Some(s(&tool)), ..RunOptions::default() };
    assert_eq!(runner::run(&sb.cfg, tool_run, &fake()).unwrap(), 0);
    let runs = wine_runs(&sb);
    assert_eq!(runs.len(), 3, "{runs:?}");
    assert_eq!(runs[2], (s(sb.cfg.drive_c().join("Program Files/Tool")), s(&sb.cfg.prefix), "C:\\Program Files\\Tool\\tool.exe".to_string()));
}

#[test]
fn a_run_that_fails_says_its_exit_code() {
    let mut sb = Sb::new();
    fake_wine(&mut sb);
    let exe = sb.home.join("fail.exe");
    fs::write(&exe, tiny_exe(&[], 0x8664)).unwrap();
    let options = RunOptions { path: Some(s(&exe)), ..RunOptions::default() };
    assert_eq!(runner::run(&sb.cfg, options, &fake()).unwrap(), 3);
    let log = util::glob_names(sb.cfg.shared_state.join("logs"), "*fail*.log");
    assert_eq!(log.len(), 1, "{log:?}");
    let text = fs::read_to_string(&log[0]).unwrap();
    assert!(text.contains(&format!("$ {} {}", s(sb.home.join("w/bin/wine")), z(&exe))), "{text}");
    // A tool is a run too, untracked.
    let regedit = RunOptions { tool: Some("regedit".into()), ..RunOptions::default() };
    assert_eq!(runner::run(&sb.cfg, regedit, &fake()).unwrap(), 0);
    assert_eq!(wine_runs(&sb).last().unwrap().2, "regedit");
    // A web page a shortcut points at is the desktop's (no xdg-open here: not 0).
    let bin = sb.home.join("bin");
    let opened = sb.home.join("opened");
    sb.script(&bin.join("xdg-open"), &format!("echo \"$1\" > '{}'", s(&opened)));
    sb.cfg.env.insert("PATH".into(), format!("{}:/usr/bin:/bin", s(&bin)));
    let page = sb.home.join("page.url");
    fs::write(&page, "[InternetShortcut]\nURL=https://example.com/\n").unwrap();
    assert_eq!(runner::run(&sb.cfg, RunOptions { path: Some(s(&page)), ..RunOptions::default() }, &fake()).unwrap(), 0);
    assert_eq!(fs::read_to_string(&opened).unwrap(), "https://example.com/\n");
    assert_eq!(wine_runs(&sb).len(), 2);
}

#[test]
fn a_run_of_a_game_with_a_windows_of_its_own() {
    let mut sb = Sb::new();
    fake_wine(&mut sb);
    let app = sb.programs().join("7-Zip");
    fs::create_dir(&app).unwrap();
    let exe = app.join("7zFM.exe");
    fs::write(&exe, tiny_exe(&[], 0x8664)).unwrap();
    let program = journal::program_for_file(&sb.cfg, &exe, None, None).0;
    runner::own_on(&sb.cfg, &program).unwrap();
    sb.cfg.reload();
    let own = runner::own_windows(&sb.cfg, &s(&exe), None).unwrap();
    assert_eq!(runner::run(&sb.cfg, RunOptions { path: Some(s(&exe)), ..RunOptions::default() }, &fake()).unwrap(), 0);
    let runs = wine_runs(&sb);
    let last = runs.last().unwrap();
    assert_eq!((last.1.as_str(), last.2.as_str()), (s(&own.prefix).as_str(), "C:\\Program Files\\7-Zip\\7zFM.exe"));
    assert!(runs.iter().all(|r| r.1 == s(&own.prefix)), "{runs:?}");
    // The shared Windows wasn't touched: it was never run in.
    assert!(prefix::marker(&sb.cfg).as_object().map(|m| m.is_empty()).unwrap_or(true));
    runner::own_off(&sb.cfg, &program).unwrap();
}

// ---------- PeTest, RegistryTest, GogTest: their runner.rs asserts ----------

#[test]
fn installer_like() {
    let sb = Sb::bare();
    let exe = sb.home.join("setup.exe");
    fs::write(&exe, tiny_exe(&[("CompanyName", "Igor Pavlov"), ("FileDescription", "7-Zip Installer"),
                               ("ProductName", "7-Zip"), ("ProductVersion", "23.01")], 0x8664)).unwrap();
    let info = pe::info(&exe, true).unwrap();
    assert!(runner::installer_like(&s(&exe), Some(&info)));
    let other = sb.home.join("notes.msi");
    let mut data = vec![0xd0, 0xcf, 0x11, 0xe0];
    data.extend([0u8; 600]);
    fs::write(&other, data).unwrap();
    assert!(runner::installer_like(&s(&other), None));
    let putty = Info { description: "SSH client".into(), ..Info::default() };
    assert!(!runner::installer_like("/x/putty.exe", Some(&putty)));
    let named = Info { name: "Game Installer".into(), ..Info::default() };
    assert!(runner::installer_like("/x/g.exe", Some(&named)));
}

#[test]
fn uninstall_commands() {
    let sb = Sb::bare();
    fake_prefix(&sb.cfg);
    let entries: std::collections::HashMap<String, Entry> =
        registry::uninstall_entries(&sb.cfg.prefix).into_iter().map(|e| (e.key.clone(), e)).collect();
    let seven = &entries["7-Zip"];
    assert_eq!(runner::uninstall_command(seven, false), strings(&["C:\\Program Files\\7-Zip\\Uninstall.exe"]));
    assert_eq!(runner::uninstall_command(seven, true), strings(&["C:\\Program Files\\7-Zip\\Uninstall.exe", "/S"]));
    assert_eq!(runner::uninstall_command(&entries["{D535B019-7406-58F2-8408-EA9A188713EF}"], true),
               strings(&["msiexec", "/x{D535B019-7406-58F2-8408-EA9A188713EF}", "/qn"]));
    assert_eq!(runner::uninstall_command(&entries["Caf\u{e9}_is1"], true),
               strings(&["C:\\Program Files (x86)\\Cafe\\unins000.exe", "/VERYSILENT", "/NORESTART"]));
    let file = runner::registry_file(&strings(&["HKLM\\Software\\7-Zip", "HKCU\\Software\\X"]));
    assert!(file.contains("[-HKEY_LOCAL_MACHINE\\Software\\7-Zip]"), "{file}");
    assert!(file.contains("[-HKEY_CURRENT_USER\\Software\\X]"), "{file}");
}

fn entry(name: &str, location: &str, uninstall: &str) -> Entry {
    Entry {
        key: name.into(), path: String::new(), name: name.into(), publisher: String::new(), version: String::new(),
        location: location.into(), uninstall: uninstall.into(), quiet: String::new(), icon: String::new(), system: false, msi: false,
    }
}

const GOG_INFO: &str = r#"{"gameId": "1454315831", "rootGameId": "1454315831", "name": "Fallout 3", "playTasks": [
  {"category": "launcher", "isPrimary": true, "name": "Fallout 3", "path": "FalloutLauncher.exe", "type": "FileTask"},
  {"category": "game", "isHidden": true, "name": "Fallout 3", "path": "Fallout3.exe", "type": "FileTask"},
  {"category": "tool", "name": "G.E.C.K.", "path": "Geck.exe", "type": "FileTask"},
  {"category": "document", "link": "http://www.gog.com/support", "name": "Support", "type": "URLTask"}]}"#;

/// GogTest.setUp: Fallout 3 from GOG, in Program Files (x86).
fn fallout() -> (Sb, PathBuf) {
    let sb = Sb::new();
    let game = sb.cfg.programs_x86().join("Fallout 3");
    fs::create_dir_all(&game).unwrap();
    for exe in ["FalloutLauncher.exe", "Fallout3.exe", "Geck.exe"] {
        fs::write(game.join(exe), b"MZ").unwrap();
    }
    fs::write(game.join("goggame-1454315831.info"), GOG_INFO).unwrap();
    (sb, game)
}

#[test]
fn an_installers_own_entry_among_the_runtimes_it_brings() {
    let (sb, game) = fallout();
    let files: Vec<String> = ["Fallout3.exe", "FalloutLauncher.exe"].iter().map(|n| util::real(game.join(n))).collect();
    let entries = vec![
        entry("Microsoft Visual C++ 2005 Redistributable (x64)", "", "MsiExec.exe /X{AD8A2FA1}"),
        entry("Fallout 3", "C:\\Program Files (x86)\\Fallout 3", ""),
        entry("Microsoft Visual C++ 2005 Redistributable", "", "MsiExec.exe /X{7299052b}"),
    ];
    let info = Info { name: "Fallout 3".into(), ..Info::default() };
    assert_eq!(runner::main_entry(&sb.cfg, &entries, &files, Some(&info)).name, "Fallout 3");
    assert_eq!(runner::main_entry(&sb.cfg, &entries[..1], &files, None).name, entries[0].name);
    // With no files to go by, not a runtime is still the program's.
    assert_eq!(runner::main_entry(&sb.cfg, &entries, &[], None).name, "Fallout 3");
}

#[test]
fn a_shortcut_through_galaxy_is_the_games() {
    let (sb, game) = fallout();
    let shortcut_path = sb.cfg.drive_c().join("ProgramData/Microsoft/Windows/Start Menu/Programs/Fallout 3.lnk");
    fs::write(&shortcut_path, shortcut("C:\\Program Files\\GOG Galaxy\\GalaxyClient.exe",
                                       "/command=runGame /gameId=1454315831 /path=\"C:\\Program Files (x86)\\Fallout 3\"", "")).unwrap();
    let launch = plan(&sb.cfg, &shortcut_path, &[]).unwrap();
    assert_eq!(launch.args, strings(&["C:\\Program Files (x86)\\Fallout 3\\FalloutLauncher.exe"]));
    assert_eq!(util::real(&launch.cwd), util::real(&game));
    assert_eq!(launch.target.as_deref().map(util::real), Some(util::real(game.join("FalloutLauncher.exe"))));
    let found: std::collections::HashMap<String, String> =
        shortcuts::find_shortcuts(&sb.cfg).into_iter().map(|s| (s.name, s.target)).collect();
    assert_eq!(util::real(&found["Fallout 3"]), util::real(game.join("FalloutLauncher.exe")));
}
