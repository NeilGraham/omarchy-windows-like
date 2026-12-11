//! Ports of tests/test_compat_unit.py's ConfigTest, LayersTest, PrefixTest,
//! RegistryTest, LnkTest and PeTest: the core modules against a throwaway
//! home with a fake prefix in it, and .lnk and PE files built byte by byte.
#![cfg(test)]

use std::fs;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::{Path, PathBuf};
use std::time::{Duration, UNIX_EPOCH};

use serde_json::json;

use crate::config::{self, Config};
use crate::layers::{self, Resolved};
use crate::registry::{self, Value};
use crate::testing::{FakeSystem, Sandbox};
use crate::util::{self, Env, Json};
use crate::{lnk, pe, prefix};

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

/// The machine of the Python tests: umu-run and wine, and the packages that
/// bring them. (testing::FakeSystem says every wine is "wine-9.0".)
fn fake() -> FakeSystem {
    FakeSystem::new(
        &[("umu-run", "/usr/bin/umu-run"), ("wine", "/usr/bin/wine")],
        &["umu-launcher", "wine", "wine-mono", "wine-gecko"],
    )
}

fn nothing() -> FakeSystem {
    FakeSystem::new(&[], &[])
}

/// A throwaway home with a fake prefix in it, as the Python Sandbox makes it.
struct Sb {
    /// Holds the temporary folder for as long as the test runs.
    _sandbox: Sandbox,
    home: PathBuf,
    env: Env,
    cfg: Config,
}

impl Sb {
    fn new() -> Sb {
        let sandbox = Sandbox::new();
        let home = sandbox.home.clone();
        let mut env = sandbox.env.clone();
        env.insert("USER".into(), "ada".into());
        env.insert("OWL_COMPAT_SCALE".into(), "2".into());
        env.remove("OWL_COMPAT_THEME");
        let cfg = Config::with_env(env.clone(), "");
        Sb { _sandbox: sandbox, home, env, cfg }
    }

    fn config(&self) -> Config {
        Config::with_env(self.env.clone(), "")
    }

    fn settings(&mut self, compat: Json) {
        util::write_json(&self.cfg.settings_file, &json!({"compatibility": compat})).unwrap();
        self.cfg.reload();
    }

    /// What a layer leaves behind: real folders where the links will be.
    fn fake_prefix(&self, login_folder: bool) {
        let c = self.cfg.drive_c();
        for folder in ["Program Files/Common Files", "Program Files (x86)", "ProgramData/Microsoft/Windows/Start Menu/Programs",
                       "windows/system32", "users/Public/Desktop"] {
            fs::create_dir_all(c.join(folder)).unwrap();
        }
        let user = c.join("users").join(if login_folder { "ada" } else { "steamuser" });
        for folder in ["Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos", "Saved Games",
                       "AppData/Roaming/Microsoft", "AppData/Local/Temp", "AppData/LocalLow"] {
            fs::create_dir_all(user.join(folder)).unwrap();
        }
        fs::write(user.join("AppData/Local/Temp/junk.tmp"), "t").unwrap();
        fs::write(user.join("AppData/Roaming/Microsoft/keep.ini"), "k").unwrap();
        fs::write(user.join("Documents/letter.txt"), "from windows").unwrap();
        let p = &self.cfg.prefix;
        fs::write(p.join("system.reg"), SYSTEM_REG).unwrap();
        fs::write(p.join("user.reg"), USER_REG).unwrap();
        fs::create_dir(p.join("dosdevices")).unwrap();
        symlink("../drive_c", p.join("dosdevices/c:")).unwrap();
        symlink("/", p.join("dosdevices/z:")).unwrap();
    }

    fn folder(&self, key: &str) -> PathBuf {
        self.cfg.folder(key)
    }
}

fn read(path: impl AsRef<Path>) -> String {
    fs::read_to_string(path).unwrap()
}

fn strings(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| s.to_string()).collect()
}

fn no_extras() -> Json {
    json!({})
}

// ---------- ConfigTest ----------

#[test]
fn config_defaults_put_everything_in_the_home() {
    let sb = Sb::new();
    let (c, h) = (&sb.cfg, &sb.home);
    assert_eq!(c.prefix, h.join(".local/share/omarchy-windows-like/windows"));
    assert_eq!(sb.folder("programs"), h.join("Programs"));
    assert_eq!(c.programs_x86(), h.join("Programs/x86"));
    assert_eq!(c.roaming(), h.join(".local/share/windows/roaming"));
    assert_eq!(sb.folder("saves"), h.join("Games/Saves"));
    assert_eq!(sb.folder("temp"), h.join(".cache/windows/temp"));
    assert_eq!(sb.folder("documents"), h.join("Documents"));
    assert_eq!(c.state, h.join(".local/state/omarchy-windows-like/compat"));
    assert_eq!(c.get("layer", Json::Null), json!("proton"));
}

#[test]
fn config_settings_and_environment_move_things() {
    let mut sb = Sb::new();
    for (k, v) in [("OWL_STATE_DIR", "/s"), ("OWL_DATA_DIR", "/d"), ("OWL_APPLICATIONS_DIR", "/a"), ("OWL_XDG_MUSIC", "/m")] {
        sb.env.insert(k.into(), v.into());
    }
    sb.cfg = sb.config();
    sb.settings(json!({"prefix": "~/win", "folders": {"programs": "/big/Programs", "documents": "~/Docs", "music": "/ignored"}}));
    let c = &sb.cfg;
    assert_eq!((c.state.clone(), c.snapshots.clone(), c.applications.clone()),
               (PathBuf::from("/s/compat"), PathBuf::from("/d/snapshots"), PathBuf::from("/a")));
    assert_eq!(c.prefix, sb.home.join("win"));
    assert_eq!(sb.folder("programs"), PathBuf::from("/big/Programs"));
    assert_eq!(sb.folder("documents"), sb.home.join("Docs"));
    assert_eq!(sb.folder("music"), PathBuf::from("/m"));
    // What the settings don't mention keeps its default.
    assert_eq!(sb.folder("saves"), sb.home.join("Games/Saves"));
}

#[test]
fn config_user_dirs_file_is_read() {
    let sb = Sb::new();
    fs::create_dir_all(sb.home.join(".config")).unwrap();
    fs::write(sb.home.join(".config/user-dirs.dirs"), "XDG_DOCUMENTS_DIR=\"$HOME/Papers\"\nXDG_DESKTOP_DIR=\"$HOME\"\n").unwrap();
    let c = sb.config();
    assert_eq!(c.folder("documents"), sb.home.join("Papers"));
    assert_eq!(c.folder("desktop"), sb.home.join("Desktop"));
}

#[test]
fn config_merge_lays_settings_over_defaults() {
    let merged = config::merge(&json!({"a": {"b": 1, "c": 2}, "d": 3}), &json!({"a": {"b": 5}}));
    assert_eq!(merged, json!({"a": {"b": 5, "c": 2}, "d": 3}));
    assert_eq!(util::dumps(&merged), util::dumps(&json!({"a": {"b": 5, "c": 2}, "d": 3})));
}

#[test]
fn config_set_setting_keeps_the_rest() {
    let mut sb = Sb::new();
    fs::write(&sb.cfg.settings_file, json!({"taskbar": {"height": 50}}).to_string()).unwrap();
    sb.cfg.set_setting("compatibility.folders.saves", json!("~/S")).unwrap();
    let saved: Json = serde_json::from_str(&read(&sb.cfg.settings_file)).unwrap();
    assert_eq!(saved, json!({"taskbar": {"height": 50}, "compatibility": {"folders": {"saves": "~/S"}}}));
    assert_eq!(sb.folder("saves"), sb.home.join("S"));
}

// ---------- LayersTest ----------

fn tool(sb: &Sb, name: &str, root: Option<&Path>) -> PathBuf {
    let folder = root.map(Path::to_path_buf).unwrap_or_else(|| sb.cfg.tools.clone()).join(name);
    fs::create_dir_all(&folder).unwrap();
    fs::write(folder.join("proton"), "#!/usr/bin/python3\n").unwrap();
    folder
}

fn resolve(sb: &Sb, system: &FakeSystem) -> Resolved {
    layers::resolve(&sb.cfg, None, None, system)
}

fn env_of(cfg: &Config, resolved: &Resolved, base: &[(&str, &str)], in_use: bool) -> Env {
    let base: Env = base.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect();
    layers::build_env(cfg, resolved, Some(&base), layers::GAMEID_BASE, in_use, &[], &no_extras())
}

fn s(path: &Path) -> String {
    util::pstr(path)
}

#[test]
fn layers_proton_latest_is_the_newest_here_by_its_folder() {
    let sb = Sb::new();
    // None yet: umu is asked for one of the family.
    let none = resolve(&sb, &fake());
    assert_eq!((none.name.as_str(), none.path.as_str(), none.protonpath.as_deref()), ("UMU-Proton", "", Some("UMU-Proton")));
    tool(&sb, "UMU-Proton-9.0-3", None);
    let newest = tool(&sb, "UMU-Proton-11.0-2e-x86_64", None);
    let r = resolve(&sb, &fake());
    assert_eq!((r.kind.as_str(), r.name.clone(), r.path.clone(), r.protonpath.clone(), r.available()),
               ("proton", util::file_name(&newest), s(&newest), Some(s(&newest)), true));
    let base: Env = [("PROTONPATH", "/stale"), ("PATH", "/usr/bin")].iter().map(|(k, v)| (k.to_string(), v.to_string())).collect();
    let env = layers::build_env(&sb.cfg, &r, Some(&base), 3900000123, false, &[], &no_extras());
    assert_eq!(env["PROTONPATH"], s(&newest));
    assert_eq!(env["WINEPREFIX"], s(&sb.cfg.prefix));
    assert_eq!(env["GAMEID"], "umu-3900000123");
    assert_eq!(env["WINEDLLOVERRIDES"], "winemenubuilder.exe=d");
    assert!(!env.contains_key("PROTON_VERB"));
    assert_eq!(layers::command(&r, &strings(&["C:\\x.exe", "/S"])), strings(&["umu-run", "C:\\x.exe", "/S"]));
}

#[test]
fn layers_second_launch_does_not_wait_for_the_first() {
    let sb = Sb::new();
    let r = resolve(&sb, &fake());
    assert_eq!(env_of(&sb.cfg, &r, &[], true)["PROTON_VERB"], "run");
}

#[test]
fn layers_pinned_version() {
    let mut sb = Sb::new();
    let pinned = tool(&sb, "UMU-Proton-9.0-3", None);
    tool(&sb, "UMU-Proton-11.0-2e", None);
    sb.settings(json!({"version": "UMU-Proton-9.0-3"}));
    let r = resolve(&sb, &fake());
    assert_eq!((r.name.as_str(), r.protonpath), ("UMU-Proton-9.0-3", Some(s(&pinned))));
    sb.settings(json!({"version": "UMU-Proton-8.0"}));
    let r = resolve(&sb, &fake());
    assert!(!r.available());
    assert!(r.reason.contains("not downloaded"), "{}", r.reason);
}

#[test]
fn layers_ge_latest_and_pinned() {
    let mut sb = Sb::new();
    sb.settings(json!({"layer": "proton-ge"}));
    let r = resolve(&sb, &fake());
    assert_eq!((r.protonpath.as_deref(), r.name.as_str(), r.available()), (Some("GE-Proton"), "GE-Proton", true));
    tool(&sb, "GE-Proton11-9", None);
    let newest = tool(&sb, "GE-Proton11-16", None);
    tool(&sb, "GE-Proton11-17-aarch64", None);
    let r = resolve(&sb, &fake());
    assert_eq!((r.protonpath, r.name), (Some(s(&newest)), util::file_name(&newest)));
    sb.settings(json!({"layer": "proton-ge", "version": "GE-Proton11-9"}));
    let r = resolve(&sb, &fake());
    assert_eq!(env_of(&sb.cfg, &r, &[], false)["PROTONPATH"], s(&sb.cfg.tools.join("GE-Proton11-9")));
}

#[test]
fn layers_a_version_is_not_another_that_starts_like_it() {
    let mut sb = Sb::new();
    tool(&sb, "GE-Proton11-17-x86_64", None);
    sb.settings(json!({"layer": "proton-ge", "version": "GE-Proton11-1"}));
    assert!(resolve(&sb, &fake()).reason.contains("not downloaded"));
    let one = tool(&sb, "GE-Proton11-1-x86_64", None);
    assert_eq!(resolve(&sb, &fake()).path, s(&one));
}

#[test]
fn layers_steam_protons() {
    let mut sb = Sb::new();
    sb.settings(json!({"layer": "proton-steam"}));
    let r = resolve(&sb, &fake());
    assert!(r.reason.contains("Steam has no Proton"), "{}", r.reason);
    let common = sb.cfg.steam.join("steamapps/common");
    tool(&sb, "Proton - Experimental", Some(&common));
    tool(&sb, "Proton 9.0", Some(&common));
    let eleven = tool(&sb, "Proton 11.0", Some(&common));
    let r = resolve(&sb, &fake());
    assert_eq!((r.name.as_str(), r.protonpath), ("Proton 11.0", Some(s(&eleven))));
    sb.settings(json!({"layer": "proton-steam", "version": "Proton - Experimental"}));
    assert_eq!(resolve(&sb, &fake()).name, "Proton - Experimental");
}

#[test]
fn layers_wine() {
    let mut sb = Sb::new();
    sb.settings(json!({"layer": "wine", "env": {"DXVK_HUD": "fps", "WINEDLLOVERRIDES": "mscoree=d"}}));
    let r = resolve(&sb, &fake());
    // The Python FakeSystem says wine-11.23; testing::FakeSystem says wine-9.0.
    assert_eq!((r.kind.as_str(), r.name.as_str(), r.wine.as_deref(), r.available()), ("wine", "wine-9.0", Some("/usr/bin/wine"), true));
    let env = env_of(&sb.cfg, &r, &[("GAMEID", "x"), ("PROTONPATH", "y")], true);
    assert_eq!(env["WINEDLLOVERRIDES"], "mscoree=d;winemenubuilder.exe=d");
    assert_eq!(env["DXVK_HUD"], "fps");
    for name in ["GAMEID", "PROTONPATH", "PROTON_VERB"] {
        assert!(!env.contains_key(name), "{name}");
    }
    assert_eq!(layers::command(&r, &strings(&["msiexec", "/i", "Z:\\a.msi"])), strings(&["/usr/bin/wine", "msiexec", "/i", "Z:\\a.msi"]));
}

#[test]
fn layers_what_is_missing() {
    let mut sb = Sb::new();
    assert_eq!(resolve(&sb, &nothing()).missing, strings(&["umu-launcher"]));
    sb.settings(json!({"layer": "wine"}));
    assert_eq!(resolve(&sb, &nothing()).missing, strings(&["wine", "wine-mono", "wine-gecko"]));
    sb.settings(json!({"layer": "wine-staging"}));
    assert_eq!(resolve(&sb, &fake()).missing, strings(&["wine-staging"]));
    let rows = layers::describe(&sb.cfg, &fake());
    let ids: Vec<String> = rows.iter().map(|l| util::s(l, "id")).collect();
    assert_eq!(ids, strings(&["proton", "proton-ge", "proton-steam", "wine", "wine-staging", "custom"]));
    let row = |id: &str| rows.iter().find(|l| util::s(l, "id") == id).unwrap().clone();
    assert_eq!(row("proton")["available"], json!(true));
    assert_eq!(row("wine-staging")["reason"], json!("wine-staging is not installed."));
    let mut keys: Vec<String> = row("custom").as_object().unwrap().keys().cloned().collect();
    keys.sort();
    assert_eq!(keys, strings(&["available", "id", "kind", "label", "reason"]));
}

#[test]
fn layers_custom() {
    let mut sb = Sb::new();
    sb.settings(json!({"layer": "custom", "customPath": ""}));
    assert!(!resolve(&sb, &fake()).available());
    let proton = tool(&sb, "MyProton", Some(&sb.home.clone()));
    sb.settings(json!({"layer": "custom", "customPath": s(&proton)}));
    let r = resolve(&sb, &fake());
    assert_eq!((r.kind.as_str(), r.protonpath), ("proton", Some(s(&proton))));
    fs::create_dir_all(sb.home.join("w/bin")).unwrap();
    for name in ["wine", "wineserver"] {
        let p = sb.home.join("w/bin").join(name);
        fs::write(&p, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&p, fs::Permissions::from_mode(0o755)).unwrap();
    }
    sb.settings(json!({"layer": "custom", "customPath": s(&sb.home.join("w"))}));
    let r = resolve(&sb, &fake());
    assert_eq!((r.kind.as_str(), r.wine.clone()), ("wine", Some(s(&sb.home.join("w/bin/wine")))));
    assert_eq!(env_of(&sb.cfg, &r, &[], false)["WINESERVER"], s(&sb.home.join("w/bin/wineserver")));
}

#[test]
fn layers_menu_builder_override_respects_the_users() {
    assert_eq!(layers::dll_overrides(Some("")), "winemenubuilder.exe=d");
    assert_eq!(layers::dll_overrides(None), "winemenubuilder.exe=d");
    assert_eq!(layers::dll_overrides(Some("d3d11=n;")), "d3d11=n;winemenubuilder.exe=d");
    assert_eq!(layers::dll_overrides(Some("winemenubuilder.exe=n")), "winemenubuilder.exe=n");
}

#[test]
fn layers_a_programs_own_choices() {
    // Python swaps layers.wayland_support for a stub; here the session is a
    // Wayland one and the Proton has Wine's Wayland driver.
    let mut sb = Sb::new();
    let built = sb.home.join("proton-x");
    crate::testing::touch(&built.join("files/lib/wine/x86_64-unix/winewayland.so"));
    sb.env.insert("WAYLAND_DISPLAY".into(), "wayland-1".into());
    sb.cfg = sb.config();
    let proton = Resolved { name: "x".into(), path: s(&built), ..Resolved::new("proton", "proton") };
    let env = |cfg: &Config, resolved: &Resolved, extras: Json| {
        layers::build_env(cfg, resolved, Some(&Env::new()), layers::GAMEID_BASE, false, &[], &extras)
    };
    let hdr = env(&sb.cfg, &proton, json!({"hdr": true}));
    assert_eq!((hdr["PROTON_ENABLE_HDR"].as_str(), hdr["PROTON_ENABLE_WAYLAND"].as_str()), ("1", "1"));
    assert!(!env(&sb.cfg, &proton, json!({"wayland": true})).contains_key("PROTON_ENABLE_HDR"));
    sb.settings(json!({"wayland": true}));
    assert!(!env(&sb.cfg, &proton, json!({"wayland": false})).contains_key("PROTON_ENABLE_WAYLAND"));
    assert_eq!(env(&sb.cfg, &proton, json!({"dlss": true}))["PROTON_DLSS_UPGRADE"], "1");
    let overlay = env(&sb.cfg, &proton, json!({"overlay": true}));
    assert!(overlay.contains_key("MANGOHUD") || overlay.contains_key("DXVK_HUD"));
    // A layer without the driver: no HDR.
    let plain = Resolved { name: "x".into(), path: s(&sb.home.join("elsewhere")), ..Resolved::new("proton", "proton") };
    assert!(!layers::wayland_support(&sb.cfg, &plain).0);
    assert!(!env(&sb.cfg, &plain, json!({"hdr": true})).contains_key("PROTON_ENABLE_HDR"));
}

#[test]
fn layers_folders_the_user_shows() {
    let mut sb = Sb::new();
    sb.settings(json!({"showFolders": ["/usr/share", "/nowhere", "relative", ""]}));
    let x = Resolved { name: "x".into(), ..Resolved::new("proton", "proton") };
    let env = env_of(&sb.cfg, &x, &[], false);
    assert_eq!(env["PRESSURE_VESSEL_FILESYSTEMS_RW"], "/usr/share");
}

#[test]
fn layers_web_pages_in_programs_render_without_chromiums_sandbox() {
    let mut sb = Sb::new();
    let umu = Resolved { name: "UMU-Proton".into(), ..Resolved::new("proton", "proton") };
    let wine = Resolved { name: "wine".into(), wine: Some("/usr/bin/wine".into()), ..Resolved::new("wine", "wine") };
    let build = |cfg: &Config, r: &Resolved, base: Option<&Env>| layers::build_env(cfg, r, base, layers::GAMEID_BASE, false, &[], &no_extras());
    for resolved in [&umu, &wine] {
        assert_eq!(build(&sb.cfg, resolved, None)["QTWEBENGINE_DISABLE_SANDBOX"], "1");
    }
    // The user's own value, from where they run it or from the settings, wins.
    let base: Env = [("QTWEBENGINE_DISABLE_SANDBOX".to_string(), "0".to_string())].into_iter().collect();
    assert_eq!(build(&sb.cfg, &umu, Some(&base))["QTWEBENGINE_DISABLE_SANDBOX"], "0");
    sb.settings(json!({"env": {"QTWEBENGINE_DISABLE_SANDBOX": "0"}}));
    assert_eq!(build(&sb.cfg, &umu, None)["QTWEBENGINE_DISABLE_SANDBOX"], "0");
}

#[test]
fn layers_game_numbers_are_steady_and_in_range() {
    let a = layers::game_number("C:\\Program Files\\7-Zip\\7zFM.exe");
    assert_eq!(a, layers::game_number("c:\\program files\\7-zip\\7zfm.exe"));
    assert_ne!(a, layers::game_number("C:\\Program Files\\7-Zip\\7z.exe"));
    for key in ["a".to_string(), "b".to_string(), "c".repeat(50)] {
        let n = layers::game_number(&key);
        assert!((3900000000..1u64 << 32).contains(&n), "{n}");
    }
}

#[test]
fn layers_container_is_shown_what_it_cannot_see() {
    let sb = Sb::new();
    let outside = PathBuf::from("/srv/owl-compat-test/game");
    let shown = layers::container_paths(&sb.cfg, &[sb.home.join("Downloads"), PathBuf::from("/mnt/usb/x.exe"), outside.join("game.exe")]);
    // The file's folder (or its drive, when it is on one of its own); never all of /.
    assert_eq!(shown, vec![s(&outside)]);
    let r = resolve(&sb, &fake());
    let base: Env = [("PRESSURE_VESSEL_FILESYSTEMS_RW".to_string(), "/already".to_string())].into_iter().collect();
    let env = layers::build_env(&sb.cfg, &r, Some(&base), layers::GAMEID_BASE, false, &[outside.join("game.exe")], &no_extras());
    assert_eq!(env["PRESSURE_VESSEL_FILESYSTEMS_RW"], format!("/already:{}", shown[0]));
}

#[test]
fn layers_builds_for_other_machines() {
    assert!(layers::for_this_machine("GE-Proton11-16.tar.gz", Some("x86_64")));
    assert!(!layers::for_this_machine("GE-Proton11-16-aarch64.tar.gz", Some("x86_64")));
    assert!(layers::for_this_machine("GE-Proton11-16-aarch64.tar.gz", Some("aarch64")));
}

// ---------- PrefixTest ----------

#[test]
fn prefix_new_prefix_is_linked_out() {
    let sb = Sb::new();
    sb.fake_prefix(true);
    let made = prefix::ensure_links(&sb.cfg).unwrap();
    let (c, f) = (&sb.cfg, |k: &str| sb.folder(k));
    let drive = c.drive_c();
    let user = drive.join("users/steamuser");
    assert_eq!(fs::read_link(drive.join("users/ada")).unwrap(), PathBuf::from("steamuser"));
    let expect: Vec<(PathBuf, PathBuf)> = vec![
        (drive.join("Program Files"), f("programs")), (drive.join("Program Files (x86)"), f("programs").join("x86")),
        (drive.join("ProgramData"), f("data").join("programdata")), (user.join("Desktop"), f("desktop")),
        (user.join("Documents"), f("documents")), (user.join("Downloads"), f("downloads")), (user.join("Music"), f("music")),
        (user.join("Pictures"), f("pictures")), (user.join("Videos"), f("videos")), (user.join("Saved Games"), f("saves")),
        (user.join("Documents/My Games"), f("saves")), (user.join("AppData/Roaming"), f("data").join("roaming")),
        (user.join("AppData/Local"), f("data").join("local")), (user.join("AppData/LocalLow"), f("data").join("locallow")),
        (user.join("AppData/Local/Temp"), f("temp")),
    ];
    for (link, target) in &expect {
        assert!(util::is_link(link), "{}", link.display());
        assert_eq!(util::realpath(link), *target, "{}", link.display());
    }
    assert_eq!(made.len(), expect.len() + 1);
    // What the layer had put there moved to its real home.
    assert!(f("programs").join("Common Files").is_dir());
    assert_eq!(read(f("data").join("roaming/Microsoft/keep.ini")), "k");
    assert_eq!(read(f("temp").join("junk.tmp")), "t");
    assert_eq!(read(f("documents").join("letter.txt")), "from windows");
    assert!(f("data").join("programdata/Microsoft/Windows/Start Menu/Programs").is_dir());
    // The machinery stays inside.
    assert!(drive.join("windows/system32").is_dir() && !util::is_link(drive.join("windows")));
    // And a second look changes nothing.
    assert_eq!(prefix::ensure_links(&sb.cfg).unwrap(), Vec::<String>::new());
    assert!(prefix::links_right(&sb.cfg));
}

#[test]
fn prefix_a_layers_empty_folders_stay_out_of_the_users_own() {
    let sb = Sb::new();
    sb.fake_prefix(true);
    let documents = sb.cfg.profile().join("Documents");
    if util::is_link(&documents) {
        fs::remove_file(&documents).unwrap();
    }
    for name in ["Downloads", "Music", "Templates/Deep"] {
        fs::create_dir_all(documents.join(name)).unwrap();
    }
    fs::create_dir(documents.join("Notes")).unwrap();
    fs::write(documents.join("Notes/a.txt"), "mine").unwrap();
    prefix::ensure_links(&sb.cfg).unwrap();
    let real = sb.folder("documents");
    assert!(util::is_link(&documents));
    assert_eq!(read(real.join("Notes/a.txt")), "mine");
    for name in ["Downloads", "Music", "Templates"] {
        assert!(!real.join(name).exists(), "{name}");
    }
}

#[test]
fn prefix_a_folder_put_back_is_merged_and_relinked() {
    let sb = Sb::new();
    sb.fake_prefix(true);
    prefix::ensure_links(&sb.cfg).unwrap();
    let programs = sb.folder("programs");
    fs::create_dir(programs.join("App")).unwrap();
    fs::write(programs.join("App/old.dll"), "old").unwrap();
    fs::write(programs.join("App/same.dll"), "same").unwrap();
    let link = sb.cfg.drive_c().join("Program Files");
    fs::remove_file(&link).unwrap();
    fs::create_dir_all(link.join("App")).unwrap();
    fs::write(link.join("App/new.dll"), "new").unwrap();
    fs::write(link.join("App/same.dll"), "same").unwrap();
    fs::write(link.join("App/old.dll"), "newer").unwrap();
    let old = fs::File::options().write(true).open(programs.join("App/old.dll")).unwrap();
    old.set_times(fs::FileTimes::new().set_accessed(UNIX_EPOCH + Duration::from_secs(1)).set_modified(UNIX_EPOCH + Duration::from_secs(1))).unwrap();
    drop(old);
    assert_eq!(prefix::ensure_links(&sb.cfg).unwrap(), vec![s(&link)]);
    assert!(util::is_link(&link));
    let mut names = util::list_dir(programs.join("App")).unwrap();
    names.sort();
    assert_eq!(names, strings(&["new.dll", "old.dll", "same.dll"]));
    assert_eq!(read(programs.join("App/old.dll")), "newer");
}

#[test]
fn prefix_the_users_own_files_are_never_replaced() {
    let sb = Sb::new();
    let documents = sb.folder("documents");
    fs::create_dir_all(&documents).unwrap();
    fs::write(documents.join("letter.txt"), "mine").unwrap();
    fs::create_dir(documents.join("My Games")).unwrap();
    fs::write(documents.join("My Games/save.dat"), "native").unwrap();
    sb.fake_prefix(false);
    prefix::ensure_links(&sb.cfg).unwrap();
    assert_eq!(read(documents.join("letter.txt")), "mine");
    assert_eq!(read(documents.join("letter (Windows).txt")), "from windows");
    // A My Games folder that was already theirs stays a folder.
    assert!(!util::is_link(documents.join("My Games")));
    assert_eq!(read(documents.join("My Games/save.dat")), "native");
}

#[test]
fn prefix_a_link_to_somewhere_else_is_repointed() {
    let sb = Sb::new();
    sb.fake_prefix(true);
    let desktop = sb.cfg.profile().parent().unwrap().join("ada").join("Desktop");
    fs::remove_dir(&desktop).unwrap();
    symlink(&sb.home, &desktop).unwrap(); // as Wine links it to the real home
    prefix::ensure_links(&sb.cfg).unwrap();
    assert_eq!(util::realpath(sb.cfg.profile().join("Desktop")), sb.folder("desktop"));
}

#[test]
fn prefix_windows_paths() {
    let sb = Sb::new();
    sb.fake_prefix(true);
    prefix::ensure_links(&sb.cfg).unwrap();
    let c = &sb.cfg;
    let app = sb.folder("programs").join("7-Zip");
    fs::create_dir(&app).unwrap();
    fs::write(app.join("7zFM.exe"), "x").unwrap();
    assert_eq!(prefix::to_windows(c, &app.join("7zFM.exe")), "C:\\Program Files\\7-Zip\\7zFM.exe");
    assert_eq!(prefix::to_windows(c, &c.programs_x86().join("a.exe")), "C:\\Program Files (x86)\\a.exe");
    assert_eq!(prefix::to_windows(c, &sb.folder("documents").join("a.txt")), "C:\\users\\steamuser\\Documents\\a.txt");
    assert_eq!(prefix::to_windows(c, &c.drive_c().join("windows/notepad.exe")), "C:\\windows\\notepad.exe");
    assert_eq!(prefix::to_windows(c, Path::new("/mnt/usb/Game Folder/game.exe")), "Z:\\mnt\\usb\\Game Folder\\game.exe");
    assert_eq!(prefix::through_prefix(c, &app.join("7zFM.exe")), s(&c.drive_c().join("Program Files/7-Zip/7zFM.exe")));
    // Back again, without minding case.
    assert_eq!(util::realpath(prefix::to_unix(c, "c:\\PROGRAM FILES\\7-zip\\7zfm.EXE").unwrap()), app.join("7zFM.exe"));
    assert_eq!(prefix::to_unix(c, "Z:\\mnt\\usb"), Some(PathBuf::from("/mnt/usb")));
    assert_eq!(prefix::to_unix(c, "Q:\\nowhere"), None);
    assert_eq!(prefix::to_unix(c, "relative\\path"), None);
}

#[test]
fn prefix_scale() {
    let mut sb = Sb::new();
    assert_eq!(prefix::display_scale(&sb.cfg), 2.0);
    assert_eq!(prefix::log_pixels(2.0), 192);
    assert_eq!(prefix::log_pixels(1.25), 120);
    sb.env.insert("OWL_COMPAT_SCALE".into(), String::new());
    let mut cfg = sb.config();
    cfg.c.insert("scale".into(), json!(1.5));
    assert_eq!(prefix::display_scale(&cfg), 1.5);
    sb.fake_prefix(true);
    assert_eq!(prefix::current_log_pixels(&sb.cfg), Some(96));
    prefix::set_log_pixels(&sb.cfg, 192).unwrap();
    assert_eq!(prefix::current_log_pixels(&sb.cfg), Some(192));
    let text = read(sb.cfg.prefix.join("user.reg"));
    assert!(text.contains("\"LogPixels\"=dword:000000c0"), "{text}");
    assert!(text.contains("\"FontSmoothing\"=\"2\""), "{text}");
    assert_eq!(registry::get_value(&sb.cfg.prefix.join("user.reg"), "Software\\Wine\\Fonts", "LogPixels"), Some(Value::Dword(192)));
}

#[test]
fn prefix_light_or_dark() {
    let mut sb = Sb::new();
    sb.fake_prefix(true);
    for (mode, value) in [("dark", 0), ("light", 1)] {
        sb.env.insert("OWL_COMPAT_THEME".into(), mode.into());
        let cfg = sb.config();
        assert_eq!(prefix::theme_mode(&cfg).as_deref(), Some(mode));
        // Python goes through runner.set_theme(cfg, None, None, live=False),
        // which writes prefix.set_theme's values when nothing runs.
        prefix::set_theme(&cfg, mode).unwrap();
        let user = cfg.prefix.join("user.reg");
        assert_eq!(registry::get_value(&user, prefix::PERSONALIZE, "AppsUseLightTheme"), Some(Value::Dword(value)));
        assert_eq!(registry::get_value(&user, prefix::PERSONALIZE, "SystemUsesLightTheme"), Some(Value::Dword(value)));
        assert_eq!(prefix::current_theme(&cfg).as_deref(), Some(mode));
    }
    // The setting wins over the desktop.
    sb.env.remove("OWL_COMPAT_THEME");
    sb.settings(json!({"theme": "dark"}));
    assert_eq!(prefix::theme_mode(&sb.config()).as_deref(), Some("dark"));
}

#[test]
fn prefix_snapshots() {
    let sb = Sb::new();
    sb.fake_prefix(true);
    prefix::write_marker(&sb.cfg, &Resolved { name: "UMU-Proton-11".into(), ..Resolved::new("proton", "proton") }, &[]).unwrap();
    assert_eq!(prefix::marker(&sb.cfg)["layer"], json!("proton"));
    let first = prefix::snapshot(&sb.cfg, "by hand", false).unwrap().unwrap();
    for n in 0..5 {
        prefix::snapshot(&sb.cfg, &format!("Before {n}"), true).unwrap();
    }
    let listed = prefix::snapshots(&sb.cfg);
    // Three automatic ones kept (compatibility.snapshots), and the one by hand.
    let mut labels: Vec<String> = listed.iter().map(|m| util::s(m, "label")).collect();
    labels.sort();
    assert_eq!(labels, strings(&["Before 2", "Before 3", "Before 4", "by hand"]));
    assert_eq!((first["layer"].clone(), first["version"].clone(), first["automatic"].clone()), (json!("proton"), json!("UMU-Proton-11"), json!(false)));
    assert!(first["size"].as_u64().unwrap() > 0);
    fs::write(sb.cfg.prefix.join("system.reg"), "changed").unwrap();
    fs::write(sb.cfg.prefix.join("later.txt"), "x").unwrap();
    prefix::restore(&sb.cfg, &util::s(&first, "id")).unwrap();
    assert_eq!(read(sb.cfg.prefix.join("system.reg")), SYSTEM_REG);
    assert!(!sb.cfg.prefix.join("later.txt").exists());
    assert!(util::is_link(sb.cfg.drive_c().join("Program Files")));
    assert!(matches!(prefix::restore(&sb.cfg, "nope"), Err(util::Error::Os(_))));
}

#[test]
fn prefix_no_wineserver_no_processes() {
    let sb = Sb::new();
    sb.fake_prefix(true);
    assert!(!prefix::server_alive(&sb.cfg));
    assert!(prefix::wait_for_server_exit(&sb.cfg, 1.0));
    assert!(prefix::processes(&sb.cfg, false).is_empty());
}

// ---------- RegistryTest ----------

fn registry_sandbox() -> (Sb, PathBuf) {
    let sb = Sb::new();
    sb.fake_prefix(true);
    let system = sb.cfg.prefix.join("system.reg");
    (sb, system)
}

#[test]
fn registry_keys() {
    let (sb, system) = registry_sandbox();
    let keys = registry::keys(&system);
    assert!(keys.contains("Software\\7-Zip"));
    assert!(keys.contains("Software\\Wow6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Caf\u{e9}_is1"), "{keys:?}");
    let every = registry::all_keys(&sb.cfg.prefix);
    assert!(every.contains("HKLM\\Software\\7-Zip"));
    assert!(every.contains("HKCU\\Control Panel\\Desktop"));
}

#[test]
fn registry_uninstall_entries() {
    let (sb, _) = registry_sandbox();
    let entries = registry::uninstall_entries(&sb.cfg.prefix);
    let mut keys: Vec<String> = entries.iter().map(|e| e.key.clone()).collect();
    keys.sort();
    assert_eq!(keys, strings(&["7-Zip", "Caf\u{e9}_is1", "{D535B019-7406-58F2-8408-EA9A188713EF}"]));
    let entry = |key: &str| entries.iter().find(|e| e.key == key).unwrap().clone();
    let seven = entry("7-Zip");
    assert_eq!(seven.name, "7-Zip 23.01 (x64)");
    assert_eq!(seven.publisher, "Igor Pavlov");
    assert_eq!(seven.version, "23.01");
    assert_eq!(seven.location, "C:\\Program Files\\7-Zip\\");
    assert_eq!(seven.uninstall, "\"C:\\Program Files\\7-Zip\\Uninstall.exe\"");
    assert_eq!(seven.quiet, "\"C:\\Program Files\\7-Zip\\Uninstall.exe\" /S");
    assert_eq!(seven.path, "HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\7-Zip");
    assert_eq!(entry("Caf\u{e9}_is1").name, "Caf\u{e9} \"Deluxe\"");
    assert!(entry("{D535B019-7406-58F2-8408-EA9A188713EF}").msi);
    // (Python also checks journal.shown_entries, which journal.rs holds.)
}

#[test]
fn registry_delete_keys_takes_subkeys_along() {
    let (sb, system) = registry_sandbox();
    let gone = registry::delete_keys(&system, &strings(&["software\\microsoft\\windows\\currentversion\\uninstall\\7-zip"]));
    assert_eq!(gone, 2);
    let keys = registry::keys(&system);
    assert!(!keys.contains("Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\7-Zip"));
    assert!(keys.contains("Software\\7-Zip"));
    assert_eq!(registry::uninstall_entries(&sb.cfg.prefix).len(), 2);
    assert_eq!(registry::delete_keys(&system, &strings(&["Nope"])), 0);
}

#[test]
fn registry_topmost() {
    let keys = strings(&["A\\B", "A\\B\\C", "A\\Bee", "a\\b\\D", "Z"]);
    assert_eq!(registry::topmost(keys), strings(&["A\\B", "A\\Bee", "Z"]));
}

// ---------- LnkTest ----------

const HAS_ID_LIST: u32 = 0x1;
const HAS_LINK_INFO: u32 = 0x2;
const HAS_NAME: u32 = 0x4;
const HAS_RELATIVE_PATH: u32 = 0x8;
const HAS_WORKING_DIR: u32 = 0x10;
const HAS_ARGUMENTS: u32 = 0x20;
const HAS_ICON_LOCATION: u32 = 0x40;
const IS_UNICODE: u32 = 0x80;
const CLSID: [u8; 16] = [0x01, 0x14, 0x02, 0, 0, 0, 0, 0, 0xc0, 0, 0, 0, 0, 0, 0, 0x46];

fn u16le(n: usize) -> [u8; 2] {
    (n as u16).to_le_bytes()
}

fn u32le(n: u32) -> [u8; 4] {
    n.to_le_bytes()
}

fn wide(text: &str) -> Vec<u8> {
    text.encode_utf16().flat_map(u16::to_le_bytes).collect()
}

/// Windows-1252 for the characters these tests use (Latin-1's are the same).
fn narrow(text: &str) -> Vec<u8> {
    text.chars().map(|c| u8::try_from(c as u32).expect("a Latin-1 character")).collect()
}

/// The 0x4C bytes every shortcut starts with.
fn link_head(flags: u32, icon_index: i32) -> Vec<u8> {
    let mut head = Vec::new();
    head.extend(u32le(0x4C));
    head.extend(CLSID);
    head.extend(u32le(flags));
    head.extend(u32le(0x20));
    head.extend([0u8; 24]);
    head.extend(u32le(0));
    head.extend(icon_index.to_le_bytes());
    head.extend(u32le(1));
    head.extend([0u8; 12]);
    head
}

/// A .lnk as Windows (or Wine) writes one.
#[allow(clippy::too_many_arguments)]
fn shortcut(target: &str, arguments: &str, working_dir: &str, icon: &str, description: &str, link_info: bool, unicode_info: bool) -> Vec<u8> {
    let mut flags = IS_UNICODE;
    let mut body = Vec::new();
    if link_info {
        flags |= HAS_LINK_INFO;
        let mut base = narrow(target);
        base.push(0);
        let len = base.len() as u32;
        let mut info: Vec<u8> = Vec::new();
        if unicode_info {
            let mut w = wide(target);
            w.extend([0, 0]);
            let header = 0x24;
            for n in [0, header, 1, 0, header, 0, header + len, header + len + 1, header + len + 1 + w.len() as u32] {
                info.extend(u32le(n));
            }
            info.extend(&base);
            info.push(0);
            info.extend(&w);
            info.extend([0, 0]);
        } else {
            let header = 0x1c;
            for n in [0, header, 1, 0, header, 0, header + len] {
                info.extend(u32le(n));
            }
            info.extend(&base);
            info.push(0);
        }
        body.extend(u32le(info.len() as u32));
        body.extend(&info[4..]);
    }
    let relative = if link_info { "" } else { target };
    for (flag, text) in [(HAS_NAME, description), (HAS_RELATIVE_PATH, relative), (HAS_WORKING_DIR, working_dir),
                         (HAS_ARGUMENTS, arguments), (HAS_ICON_LOCATION, icon)] {
        if !text.is_empty() {
            flags |= flag;
            body.extend(u16le(text.encode_utf16().count()));
            body.extend(wide(text));
        }
    }
    let mut out = link_head(flags, 2);
    out.extend(body);
    out.extend([0u8; 4]);
    out
}

#[test]
fn lnk_link_info_and_strings() {
    let data = shortcut("C:\\Program Files\\7-Zip\\7zFM.exe", "\"C:\\My Files\" -x", "C:\\Program Files\\7-Zip",
                        "C:\\Program Files\\7-Zip\\7z.ico", "7-Zip File Manager", true, false);
    let link = lnk::parse(&data).unwrap();
    assert_eq!(link.target, "C:\\Program Files\\7-Zip\\7zFM.exe");
    assert_eq!(link.arguments, "\"C:\\My Files\" -x");
    assert_eq!(link.working_dir, "C:\\Program Files\\7-Zip");
    assert_eq!(link.icon, "C:\\Program Files\\7-Zip\\7z.ico");
    assert_eq!(link.name, "7-Zip File Manager");
    assert_eq!(link.icon_index, 2);
}

#[test]
fn lnk_unicode_base_path() {
    let link = lnk::parse(&shortcut("C:\\Jeux\\Caf\u{e9}\\caf\u{e9}.exe", "", "", "", "", true, true)).unwrap();
    assert_eq!(link.target, "C:\\Jeux\\Caf\u{e9}\\caf\u{e9}.exe");
}

#[test]
fn lnk_relative_path_only() {
    // Not in the Python tests: shortcut()'s link_info=False, where the target
    // is only the relative path.
    let link = lnk::parse(&shortcut("..\\app.exe", "", "", "", "", false, false)).unwrap();
    assert_eq!(link.relative_path, "..\\app.exe");
}

#[test]
fn lnk_id_list_only() {
    fn item(kind: u8, payload: &[u8]) -> Vec<u8> {
        let mut body = vec![kind];
        body.extend(payload);
        let mut out = u16le(body.len() + 2).to_vec();
        out.extend(body);
        out
    }
    let pad = |n: usize| vec![0u8; n];
    let mut ids = Vec::new();
    ids.extend(item(0x1f, &[&[0x50u8][..], &pad(16)].concat()));
    ids.extend(item(0x2f, &[&b"C:\\\0"[..], &pad(19)].concat()));
    ids.extend(item(0x31, &[&pad(11)[..], b"PROGRA~1\0"].concat()));
    ids.extend(item(0x32, &[&pad(11)[..], b"app.exe\0"].concat()));
    ids.extend([0, 0]);
    let mut data = link_head(HAS_ID_LIST, 0);
    data.extend(u16le(ids.len()));
    data.extend(ids);
    data.extend([0u8; 4]);
    let link = lnk::parse(&data).unwrap();
    assert_eq!(link.target, "C:\\PROGRA~1\\app.exe");
}

#[test]
fn lnk_not_a_shortcut() {
    let mut data = b"MZ".to_vec();
    data.extend([0u8; 100]);
    assert!(lnk::parse(&data).is_err());
}

#[test]
fn lnk_arguments_split_as_windows_does() {
    assert_eq!(lnk::split_arguments("a \"b c\" d"), strings(&["a", "b c", "d"]));
    assert_eq!(lnk::split_arguments("\"C:\\Program Files\\x.exe\" /S"), strings(&["C:\\Program Files\\x.exe", "/S"]));
    assert_eq!(lnk::split_arguments("say \\\"hi\\\" \"\" end\\"), strings(&["say", "\"hi\"", "", "end\\"]));
    assert_eq!(lnk::split_arguments("  "), Vec::<String>::new());
}

// ---------- PeTest ----------

/// Zeros enough to bring n up to a multiple of 4.
fn pad4(n: usize) -> Vec<u8> {
    vec![0u8; (4 - n % 4) % 4]
}

/// One block of a version resource: its length, its value's, its kind, its key, value and children.
fn node(key: &str, value: &[u8], children: &[u8], kind: u16, value_length: Option<usize>) -> Vec<u8> {
    let mut head = wide(key);
    head.extend([0, 0]);
    let mut body = head.clone();
    body.extend(pad4(6 + head.len()));
    body.extend(value);
    body.extend(pad4(6 + body.len()));
    body.extend(children);
    let mut out = Vec::new();
    out.extend(u16le(6 + body.len()));
    out.extend(u16le(value_length.unwrap_or(value.len() / 2)));
    out.extend(kind.to_le_bytes());
    let tail = pad4(6 + body.len());
    out.extend(body);
    out.extend(tail);
    out
}

/// A PE file with nothing in it but a version resource.
fn tiny_exe(strings: &[(&str, &str)], machine: u16) -> Vec<u8> {
    let pairs: Vec<u8> = strings
        .iter()
        .flat_map(|(k, v)| {
            let mut value = wide(v);
            value.extend([0, 0]);
            node(k, &value, &[], 1, None)
        })
        .collect();
    let table = node("040904B0", &[], &pairs, 1, None);
    let mut fixed = vec![0xbd, 0x04, 0xef, 0xfe];
    fixed.extend([0u8; 48]);
    let version = node("VS_VERSION_INFO", &fixed, &node("StringFileInfo", &[], &table, 1, None), 0, Some(52));
    let rva: u32 = 0x1000;

    let directory = |entry_id: u32, offset: u32, leaf: bool| -> Vec<u8> {
        let mut out = vec![0u8; 12];
        out.extend(0u16.to_le_bytes());
        out.extend(1u16.to_le_bytes());
        out.extend(u32le(entry_id));
        out.extend(u32le(if leaf { offset } else { offset | 0x8000_0000 }));
        out
    };
    let mut resources = Vec::new();
    resources.extend(directory(16, 24, false));
    resources.extend(directory(1, 48, false));
    resources.extend(directory(1033, 72, true));
    for n in [rva + 88, version.len() as u32, 0, 0] {
        resources.extend(u32le(n));
    }
    resources.extend(&version);
    let mut optional = 0x20bu16.to_le_bytes().to_vec();
    optional.extend([0u8; 110]);
    optional.extend([0u8; 16]);
    optional.extend(u32le(rva));
    optional.extend(u32le(resources.len() as u32));
    optional.extend(vec![0u8; 13 * 8]);
    let mut coff = Vec::new();
    coff.extend(machine.to_le_bytes());
    coff.extend(1u16.to_le_bytes());
    coff.extend(u32le(0));
    coff.extend(u32le(0));
    coff.extend(u32le(0));
    coff.extend(u16le(optional.len()));
    coff.extend(0x22u16.to_le_bytes());
    let mut section = b".rsrc\0\0\0".to_vec();
    for n in [resources.len() as u32, rva, resources.len() as u32, 0x400] {
        section.extend(u32le(n));
    }
    section.extend([0u8; 16]);
    let mut image = b"MZ".to_vec();
    image.extend([0u8; 58]);
    image.extend(u32le(0x80));
    image.extend([0u8; 64]);
    image.extend(b"PE\0\0");
    image.extend(coff);
    image.extend(optional);
    image.extend(section);
    let fill = 0x400 - image.len();
    image.extend(vec![0u8; fill]);
    image.extend(resources);
    image
}

#[test]
fn pe_version_strings() {
    let sb = Sb::new();
    let exe = sb.home.join("setup.exe");
    fs::write(&exe, tiny_exe(&[("CompanyName", "Igor Pavlov"), ("FileDescription", "7-Zip Installer"),
                               ("ProductName", "7-Zip"), ("ProductVersion", "23.01")], 0x8664)).unwrap();
    let info = pe::info(&exe, true).unwrap();
    assert_eq!(info.name, "7-Zip");
    assert_eq!(info.publisher, "Igor Pavlov");
    assert_eq!(info.version, "23.01");
    assert_eq!(info.description, "7-Zip Installer");
    assert_eq!(info.arch, "x64");
    assert_eq!(info.sha256.len(), 64);
    let keys: Vec<String> = info.to_json().as_object().unwrap().keys().cloned().collect();
    assert_eq!(keys, strings(&["name", "publisher", "version", "description", "arch", "sha256"]));
    // (Python also checks runner.installer_like, which runner.rs holds.)
    let kind = pe::program_kind(&exe);
    assert_eq!(kind.arch, "x64");
}

#[test]
fn pe_a_file_that_says_nothing() {
    let sb = Sb::new();
    let other = sb.home.join("notes.msi");
    let mut data = vec![0xd0, 0xcf, 0x11, 0xe0];
    data.extend([0u8; 600]);
    fs::write(&other, data).unwrap();
    let info = pe::info(&other, true).unwrap();
    assert_eq!((info.name.as_str(), info.publisher.as_str(), info.arch.as_str()), ("notes", "", ""));
    // (Python also checks runner.installer_like, which runner.rs holds.)
}
