//! Windows programs as apps: each shortcut an installer left in the Start
//! Menu or on the Desktop becomes a desktop entry at the top level of the
//! applications folder (where Start's Recently installed looks), with the
//! program's own icon.
use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use indexmap::IndexMap;
use regex::Regex;
use serde_json::json;

use crate::config::{self, Config};
use crate::layers::{self, Resolved};
use crate::lnk::{self, Link};
use crate::util::{self, pstr, real, truthy, Json, Obj};
use crate::{gog, journal, prefix, registry};

pub const PREFIX: &str = "windows-like-app-";
pub const GENERIC_ICON: &str = "application-x-ms-dos-executable";
pub const SIZES: [u32; 6] = [256, 128, 64, 48, 32, 16];
pub const NOT_FILES: [&str; 14] = [".exe", ".msi", ".msp", ".bat", ".cmd", ".com", ".scr", ".lnk", ".url", ".reg", ".vbs", ".js", ".dll", ".desktop"];
pub const NOT_LINKS: [&str; 6] = ["http", "https", "file", "ftp", "mailto", "steam"];

/// Shortcuts nobody wants in Start: uninstallers, manuals, links to websites.
const SKIP_NAME: &str = r"(?i)\b(uninstall|remove|read ?me|help|manual|documentation|license|licence|changelog|release notes|website|web site|home ?page|on the web|what.?s new|faq)\b";
const SKIP_TARGET: &str = r"(?i)^(unins.*|uninst.*|uninstall.*)\.exe$";

/// A shortcut worth an entry.
#[derive(Debug, Clone, PartialEq)]
pub struct Shortcut {
    pub path: String,
    pub name: String,
    pub link: Link,
    pub target: String,
}

/// Where installers put shortcuts, reached through the prefix so the
/// entries survive the real folders being moved.
pub fn shortcut_folders(cfg: &Config) -> Vec<PathBuf> {
    let start = Path::new("Microsoft").join("Windows").join("Start Menu");
    vec![
        cfg.drive_c().join("ProgramData").join(&start),
        cfg.profile().join("AppData").join("Roaming").join(&start),
        cfg.profile().join("Desktop"),
        cfg.drive_c().join("users").join("Public").join("Desktop"),
    ]
}

/// os.walk(top, followlinks=True), top-down, each folder's names sorted:
/// calls found(folder, file names) for each folder; below only when deeper.
fn walk(top: &Path, deeper: bool, found: &mut dyn FnMut(&Path, Vec<String>)) {
    let Ok(it) = fs::read_dir(top) else { return };
    let (mut dirs, mut names) = (Vec::new(), Vec::new());
    for entry in it.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        // A link to a folder is a folder, as os.walk sees it.
        let is_dir = fs::metadata(entry.path()).map(|m| m.is_dir()).unwrap_or(false);
        if is_dir { dirs.push(name) } else { names.push(name) }
    }
    dirs.sort();
    names.sort();
    found(top, names);
    if deeper {
        for d in dirs {
            walk(&top.join(d), deeper, found);
        }
    }
}

/// Every shortcut worth an entry: [{path, name, link, target}], one per
/// program and arguments (the Start Menu's wins over the Desktop's copy).
pub fn find_shortcuts(cfg: &Config) -> Vec<Shortcut> {
    let skip_name = Regex::new(SKIP_NAME).unwrap();
    let skip_target = Regex::new(SKIP_TARGET).unwrap();
    let mut found = Vec::new();
    let mut seen: HashSet<(String, String)> = HashSet::new();
    for folder in shortcut_folders(cfg) {
        // The Desktop is the user's real one: shortcuts on it, not below it.
        let deeper = util::file_name(&folder) != "Desktop";
        walk(&folder, deeper, &mut |base, names| {
            for name in names {
                if !name.to_lowercase().ends_with(".lnk") {
                    continue;
                }
                let path = base.join(&name);
                // A damaged shortcut is not worth stopping for.
                let Ok(link) = lnk::read(&path) else { continue };
                let target = link.target.clone();
                let chars: Vec<char> = name.chars().collect();
                let title: String = chars[..chars.len() - 4].iter().collect();
                let lowered = target.to_lowercase();
                if ![".exe", ".bat", ".cmd"].iter().any(|e| lowered.ends_with(e)) || skip_name.is_match(&title) {
                    continue;
                }
                let windows = target.replace('/', "\\");
                if skip_target.is_match(windows.rsplit('\\').next().unwrap_or("")) {
                    continue;
                }
                // A GOG game's shortcut through Galaxy is the game's (gog.rs); the
                // runner follows it there too.
                let game = gog::through_galaxy(cfg, &link);
                let unix = match &game {
                    Some(g) => Some(PathBuf::from(&g.target)),
                    None => prefix::to_unix(cfg, &target),
                };
                let Some(unix) = unix.filter(|u| !u.as_os_str().is_empty() && u.is_file()) else { continue };
                let arguments = game.as_ref().map(|g| g.arguments.clone()).unwrap_or_else(|| link.arguments.clone());
                let key = (real(&unix).to_lowercase(), arguments);
                if !seen.insert(key) {
                    continue;
                }
                found.push(Shortcut { path: pstr(&path), name: title, link, target: pstr(&unix) });
            }
        });
    }
    found
}

/// The class Hyprland reports for the program's windows, which is how
/// the taskbar pairs them with the entry: Proton names them after the number
/// the runner gives each program, Wine after the exe.
pub fn window_class(cfg: &Config, resolved: &Resolved, target: &Path) -> String {
    if resolved.kind == "proton" {
        return format!("steam_app_{}", program_number(cfg, target, None));
    }
    util::file_name(target).to_lowercase()
}

/// The number Proton names the program's windows by: of its own for each
/// program (and each environment it is in), or the one its settings give it
/// (compatibility.programs.<id>.gameId, when that is umu-<number>).
pub fn program_number(cfg: &Config, target: &Path, program: Option<&str>) -> u64 {
    let program = match program {
        Some(p) => p.to_string(),
        None => journal::program_for_file(cfg, target, None, None).0,
    };
    let given = cfg.program_extras(&program).get("gameId").cloned().unwrap_or(Json::Null);
    let chosen = if truthy(&given) {
        util::py_str(&given)
    } else {
        gog::umu_id(cfg, target, &util::fetch, true).unwrap_or_default()
    };
    if let Some(m) = Regex::new(r"^umu-(\d+)$").unwrap().captures(&chosen) {
        if let Ok(n) = m[1].parse::<u64>() {
            return n;
        }
    }
    let place = prefix::to_windows(cfg, &util::realpath(target));
    layers::game_number(&if cfg.inside() { format!("{}|{place}", cfg.environment) } else { place })
}

/// One argument of an Exec line, as the desktop entry specification asks.
pub fn quote_exec(arg: &str) -> String {
    let mut arg = arg.replace('%', "%%");
    if Regex::new(r"^[A-Za-z0-9_./:@+=-]+$").unwrap().is_match(&arg) {
        return arg;
    }
    for ch in ['\\', '"', '\u{60}', '$'] {
        arg = arg.replace(ch, &format!("\\{ch}"));
    }
    format!("\"{arg}\"")
}

/// For a program that was offered for its files (compat open-with): the
/// types, and link schemes, it is listed for.
pub fn opens_lines(cfg: &Config, program: &str, target: &Path) -> Vec<String> {
    let extras = cfg.program_extras(program);
    match extras.get("openFiles") {
        Some(v) if truthy(v) => file_types(cfg, target, v.as_str() == Some("links")),
        _ => Vec::new(),
    }
}

/// The MIME types of what a program registered with Windows.
pub fn file_types(cfg: &Config, target: &Path, links: bool) -> Vec<String> {
    let (extensions, schemes) = registry::opened_by(&cfg.prefix, &util::file_name(target));
    let mut known: BTreeMap<String, String> = BTreeMap::new();
    let share = match cfg.env.get("XDG_DATA_HOME").filter(|v| !v.is_empty()) {
        Some(v) => PathBuf::from(v),
        None => cfg.home.join(".local/share"),
    };
    for folder in [PathBuf::from("/usr/share/mime"), share.join("mime")] {
        let Ok(bytes) = fs::read(folder.join("globs2")) else { continue };
        for line in util::lossy(&bytes).lines() {
            let (weight, rest) = line.split_once(':').unwrap_or((line, ""));
            let (kind, pattern) = rest.split_once(':').unwrap_or((rest, ""));
            if pattern.starts_with("*.") && !weight.starts_with('#') {
                let extension = pattern[1..].split(':').next().unwrap_or("").to_lowercase();
                known.entry(extension).or_insert_with(|| kind.to_string());
            }
        }
    }
    // Never programs themselves, nor the web's links.
    let mut types: BTreeSet<String> = extensions
        .iter()
        .filter(|e| !NOT_FILES.contains(&e.as_str()))
        .filter_map(|e| known.get(e).cloned())
        .collect();
    if links {
        let scheme = Regex::new(r"^[a-z][a-z0-9+.-]*$").unwrap();
        types.extend(
            schemes
                .iter()
                .filter(|s| scheme.is_match(s) && !NOT_LINKS.contains(&s.as_str()))
                .map(|s| format!("x-scheme-handler/{s}")),
        );
    }
    types.into_iter().collect()
}

#[allow(clippy::too_many_arguments)]
pub fn entry_text(name: &str, shortcut: &str, icon: &str, wm_class: &str, program: &str, comment: &str, environment: &str, types: &[String]) -> String {
    let mut lines = vec!["[Desktop Entry]".to_string(), "Type=Application".into(), format!("Name={name}")];
    if !comment.is_empty() {
        lines.push(format!("Comment={comment}"));
    }
    let mut args = vec![pstr(config::cli()), "run".into(), "--no-confirm".into()];
    if !environment.is_empty() {
        args.push("--environment".into());
        args.push(environment.into());
    }
    args.push(shortcut.into());
    let exec: Vec<String> = args.iter().map(|a| quote_exec(a)).collect();
    lines.push(format!("Exec={}{}", exec.join(" "), if types.is_empty() { "" } else { " %u" }));
    lines.push(format!("Icon={icon}"));
    lines.push(format!("StartupWMClass={wm_class}"));
    lines.push("Terminal=false".into());
    lines.push(format!("X-Windows-Like-Shortcut={shortcut}"));
    lines.push(format!("X-Windows-Like-Program={program}"));
    lines.push(format!("X-Windows-Like-Environment={environment}"));
    if !types.is_empty() {
        lines.push(format!("MimeType={};", types.join(";")));
    }
    lines.join("\n") + "\n"
}

fn quietly(program: &Path, args: &[&std::ffi::OsStr]) {
    let _ = Command::new(program).args(args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).status();
}

/// Pulls a program's icon out of its .exe (or an .ico) into the icon theme
/// folders, one PNG per size it has. Returns the largest one's path, or None
/// when icoutils isn't installed or the file has no icon.
pub fn extract_icon(cfg: &Config, source: &Path, index: i32, name: &str) -> Option<String> {
    let wrestool = util::which("wrestool", None);
    let icotool = util::which("icotool", None)?;
    if !source.is_file() {
        return None;
    }
    let temp = util::TempDir::new("owl-icon-").ok()?;
    let work = temp.path().to_path_buf();
    let icos: Vec<PathBuf> = if pstr(source).to_lowercase().ends_with(".ico") {
        vec![source.to_path_buf()]
    } else {
        let wrestool = wrestool?;
        quietly(&wrestool, &["-x".as_ref(), "-t".as_ref(), "14".as_ref(), "-o".as_ref(), work.as_os_str(), source.as_os_str()]);
        let mut icos = util::glob_names(&work, "*.ico");
        icos.sort_by_key(|p| util::natural(&util::file_name(p)));
        icos
    };
    if icos.is_empty() {
        return None;
    }
    // A positive index counts icons; a negative one names a resource.
    let ico = if index >= 0 && (index as usize) < icos.len() {
        &icos[index as usize]
    } else {
        let resource = format!("_14_{}", -(index as i64));
        icos.iter().find(|i| index < 0 && util::file_name(i).contains(&resource)).unwrap_or(&icos[0])
    };
    let out = work.join("png");
    fs::create_dir(&out).ok()?;
    quietly(&icotool, &["-x".as_ref(), "-o".as_ref(), out.as_os_str(), ico.as_os_str()]);
    let size_re = Regex::new(r"_(\d+)x(\d+)x(\d+)\.png$").unwrap();
    let mut best: BTreeMap<u32, (u32, PathBuf)> = BTreeMap::new();
    for png in util::glob_names(&out, "*.png") {
        let file = util::file_name(&png);
        let Some(m) = size_re.captures(&file) else { continue };
        if m[1] != m[2] {
            continue;
        }
        let (Ok(size), Ok(depth)) = (m[1].parse::<u32>(), m[3].parse::<u32>()) else { continue };
        if best.get(&size).is_none_or(|(d, _)| depth > *d) {
            best.insert(size, (depth, png));
        }
    }
    let mut largest = None;
    for (size, (_, png)) in best.iter().rev() {
        if !SIZES.contains(size) {
            continue;
        }
        let target = cfg.icons.join("hicolor").join(format!("{size}x{size}")).join("apps").join(format!("{name}.png"));
        if let Some(parent) = target.parent() {
            let _ = fs::create_dir_all(parent);
        }
        if fs::copy(png, &target).is_err() {
            continue;
        }
        if largest.is_none() {
            largest = Some(pstr(&target));
        }
    }
    largest
}

/// The environment a desktop entry of ours belongs to; empty is the
/// shared Windows (and entries written before there were environments).
pub fn environment_of_entry(path: &Path) -> String {
    let Some(text) = util::read_text(path) else { return String::new() };
    Regex::new(r"(?m)^X-Windows-Like-Environment=(.*)$")
        .unwrap()
        .captures(&text)
        .map(|m| m[1].trim().to_string())
        .unwrap_or_default()
}

/// Removes every desktop entry and icon of this environment.
pub fn remove_entries(cfg: &Config) {
    for path in util::glob_names(&cfg.applications, &format!("{PREFIX}*.desktop")) {
        if environment_of_entry(&path) == cfg.environment {
            let _ = fs::remove_file(&path);
            for icon in icons_of(cfg, &util::stem(&path)) {
                let _ = fs::remove_file(icon);
            }
        }
    }
}

pub fn icons_of(cfg: &Config, name: &str) -> Vec<String> {
    util::glob(cfg.icons.join("hicolor"), &format!("*/apps/{name}.png")).into_iter().map(pstr).collect()
}

/// Brings the desktop entries in line with the shortcuts: writes the new
/// and changed ones, removes those whose shortcut is gone. Returns
/// {written, removed, entries: {entry name: program id}}.
pub fn sync(cfg: &Config, resolved: &Resolved) -> Json {
    let mut written: Vec<String> = Vec::new();
    let mut removed: Vec<String> = Vec::new();
    let mut entries = Obj::new();
    // A game's own copy of Windows has the shared one's shortcuts.
    if !cfg.flag("shortcuts", true) || !prefix::exists(cfg) || !cfg.of.is_empty() {
        return json!({"written": written, "removed": removed, "entries": entries});
    }
    let _ = fs::create_dir_all(&cfg.applications);
    let known = journal::records(cfg);
    let uninstall = journal::shown_entries(cfg);
    let mut wanted: IndexMap<String, Shortcut> = IndexMap::new();
    for shortcut in find_shortcuts(cfg) {
        let tag = if cfg.environment.is_empty() { String::new() } else { format!("--{}", cfg.environment) };
        let base = format!("{PREFIX}{}{tag}", journal::slug(&shortcut.name));
        let mut name = base.clone();
        if wanted.contains_key(&name) {
            name = format!("{base}-{:04x}", layers::game_number(&shortcut.target) % 0xffff);
        }
        wanted.insert(name, shortcut);
    }

    let size_re = Regex::new(r"/(\d+)x").unwrap();
    for (name, shortcut) in &wanted {
        let (link, target) = (&shortcut.link, Path::new(&shortcut.target));
        let program = journal::program_for_file(cfg, target, Some(&known), Some(&uninstall)).0;
        let have = icons_of(cfg, name);
        let icon = if !have.is_empty() {
            // The largest; the first of those as big.
            let size = |p: &String| size_re.captures(p).and_then(|m| m[1].parse::<u64>().ok()).unwrap_or(0);
            let mut chosen = &have[0];
            for p in &have[1..] {
                if size(p) > size(chosen) {
                    chosen = p;
                }
            }
            Some(chosen.clone())
        } else {
            let source = if link.icon.is_empty() { None } else { prefix::to_unix(cfg, &link.icon) };
            let from = match source {
                Some(s) if s.is_file() => s,
                _ => target.to_path_buf(),
            };
            extract_icon(cfg, &from, link.icon_index, name)
        };
        let wm_class = if resolved.kind == "proton" {
            format!("steam_app_{}", program_number(cfg, target, Some(&program)))
        } else {
            util::file_name(target).to_lowercase()
        };
        let text = entry_text(
            &shortcut.name, &shortcut.path, icon.as_deref().unwrap_or(GENERIC_ICON), &wm_class, &program, &link.name,
            &cfg.environment, &opens_lines(cfg, &program, target),
        );
        let path = cfg.applications.join(format!("{name}.desktop"));
        let same = fs::read_to_string(&path).map(|t| t == text).unwrap_or(false);
        let file = util::file_name(&path);
        if !same {
            let _ = fs::write(&path, &text);
            written.push(file.clone());
        }
        entries.insert(file, Json::String(program));
    }

    for path in util::glob_names(&cfg.applications, &format!("{PREFIX}*.desktop")) {
        let stem = util::stem(&path);
        if wanted.contains_key(&stem) || environment_of_entry(&path) != cfg.environment {
            continue;
        }
        let _ = fs::remove_file(&path);
        for icon in icons_of(cfg, &stem) {
            let _ = fs::remove_file(icon);
        }
        removed.push(util::file_name(&path));
    }

    // Each record knows its entries and icons, so undo can take them along.
    for mut record in known {
        let id = util::s(&record, "id");
        let mut mine: Vec<String> =
            entries.iter().filter(|(_, p)| p.as_str() == Some(id.as_str())).map(|(n, _)| n.clone()).collect();
        mine.sort();
        let mut icons: Vec<String> = mine.iter().flat_map(|n| icons_of(cfg, &n[..n.len() - ".desktop".len()])).collect();
        icons.sort();
        let (mine, icons) = (util::to_json_strings(mine), util::to_json_strings(icons));
        if record.get("entries") != Some(&mine) || record.get("icons") != Some(&icons) {
            if let Some(o) = record.as_object_mut() {
                o.insert("entries".into(), mine);
                o.insert("icons".into(), icons);
            }
            journal::save(cfg, &record);
        }
    }
    json!({"written": written, "removed": removed, "entries": entries})
}


#[cfg(test)]
mod tests {
    use super::*;
    use crate::journal::tests::{fake_prefix, make_environment};
    use crate::testing::Sandbox;

    /// A .lnk as Windows (or Wine) writes one.
    fn shortcut(target: &str, description: &str) -> Vec<u8> {
        const HAS_LINK_INFO: u32 = 0x2;
        const HAS_NAME: u32 = 0x4;
        const IS_UNICODE: u32 = 0x80;
        const CLSID: [u8; 16] = [0x01, 0x14, 0x02, 0, 0, 0, 0, 0, 0xc0, 0, 0, 0, 0, 0, 0, 0x46];
        let mut flags = IS_UNICODE | HAS_LINK_INFO;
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
        if !description.is_empty() {
            flags |= HAS_NAME;
            let wide: Vec<u16> = description.encode_utf16().collect();
            body.extend((wide.len() as u16).to_le_bytes());
            for w in wide {
                body.extend(w.to_le_bytes());
            }
        }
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

    fn wine() -> Resolved {
        let mut r = Resolved::new("wine", "wine");
        r.name = "wine-11.23".into();
        r.wine = Some("/usr/bin/wine".into());
        r
    }

    fn proton() -> Resolved {
        let mut r = Resolved::new("proton", "proton");
        r.name = "UMU-Proton-11".into();
        r
    }

    struct Shortcuts {
        _sb: Sandbox,
        cfg: Config,
        menu: PathBuf,
    }

    impl Shortcuts {
        fn new() -> Shortcuts {
            let sb = Sandbox::new();
            let cfg = sb.cfg();
            fake_prefix(&cfg);
            prefix::ensure_links(&cfg).unwrap();
            let app = cfg.folder("programs").join("7-Zip");
            fs::create_dir(&app).unwrap();
            for name in ["7zFM.exe", "Uninstall.exe", "7-zip.chm"] {
                fs::write(app.join(name), b"MZ").unwrap();
            }
            let menu = cfg.drive_c().join("ProgramData/Microsoft/Windows/Start Menu/Programs/7-Zip");
            fs::create_dir_all(&menu).unwrap();
            fs::write(menu.join("7-Zip File Manager.lnk"), shortcut("C:\\Program Files\\7-Zip\\7zFM.exe", "Archives")).unwrap();
            fs::write(menu.join("7-Zip Help.lnk"), shortcut("C:\\Program Files\\7-Zip\\7-zip.chm", "")).unwrap();
            fs::write(menu.join("Uninstall 7-Zip.lnk"), shortcut("C:\\Program Files\\7-Zip\\Uninstall.exe", "")).unwrap();
            fs::write(menu.join("Gone.lnk"), shortcut("C:\\Program Files\\Gone\\gone.exe", "")).unwrap();
            fs::write(menu.join("broken.lnk"), b"not a shortcut").unwrap();
            fs::write(cfg.folder("desktop").join("7-Zip.lnk"), shortcut("C:\\Program Files\\7-Zip\\7zFM.exe", "")).unwrap();
            Shortcuts { _sb: sb, cfg, menu }
        }
    }

    fn names_in(folder: &Path) -> Vec<String> {
        util::list_dir(folder).unwrap_or_default()
    }

    #[test]
    fn test_sync_writes_follows_the_layer_and_removes() {
        let t = Shortcuts::new();
        let cfg = &t.cfg;
        let result = sync(cfg, &proton());
        let name = "windows-like-app-7-zip-file-manager.desktop";
        assert_eq!(result["written"], json!([name]));
        assert_eq!(result["entries"], json!({name: "7-zip-23-01-x64"}));
        let text = fs::read_to_string(cfg.applications.join(name)).unwrap();
        let number = layers::game_number("C:\\Program Files\\7-Zip\\7zFM.exe");
        assert!(text.contains("Name=7-Zip File Manager\n"));
        assert!(text.contains("Comment=Archives\n"));
        assert!(text.contains(&format!("StartupWMClass=steam_app_{number}\n")));
        assert!(text.contains("X-Windows-Like-Program=7-zip-23-01-x64\n"));
        let exec_line = text.lines().find(|l| l.starts_with("Exec=")).unwrap();
        assert!(exec_line.starts_with(&format!("Exec={} run --no-confirm \"", pstr(config::cli()))));
        assert!(exec_line.ends_with("Start Menu/Programs/7-Zip/7-Zip File Manager.lnk\""));
        // Reached through the prefix, so moving the data folder doesn't orphan it.
        assert!(exec_line.contains(&pstr(cfg.drive_c().join("ProgramData"))));
        // Top level only: that is where Start's Recently installed looks.
        assert_eq!(names_in(&cfg.applications), [name]);
        // Nothing to do the second time.
        assert_eq!(sync(cfg, &proton())["written"], json!([]));
        // Under Wine the window is named after the exe.
        assert_eq!(sync(cfg, &wine())["written"], json!([name]));
        assert!(fs::read_to_string(cfg.applications.join(name)).unwrap().contains("StartupWMClass=7zfm.exe\n"));
        // The shortcut goes; so does the entry.
        fs::remove_file(t.menu.join("7-Zip File Manager.lnk")).unwrap();
        fs::remove_file(cfg.folder("desktop").join("7-Zip.lnk")).unwrap();
        assert_eq!(sync(cfg, &wine())["removed"], json!([name]));
        assert!(names_in(&cfg.applications).is_empty());
    }

    #[test]
    fn test_shortcuts_off() {
        let mut t = Shortcuts::new();
        t.cfg.set_setting("compatibility", json!({"shortcuts": false})).unwrap();
        assert_eq!(sync(&t.cfg, &proton())["entries"], json!({}));
    }

    #[test]
    fn test_exec_quoting() {
        assert_eq!(quote_exec("/plain/path-1.lnk"), "/plain/path-1.lnk");
        assert_eq!(quote_exec("/a b/100% \"x\" $y.lnk"), "\"/a b/100%% \\\"x\\\" \\$y.lnk\"");
    }

    #[test]
    fn test_generic_icon_without_icoutils() {
        // The Python test also empties PATH; changing the process's
        // environment races the other tests here, and a 2-byte "exe" has no
        // icon for icoutils to find either way.
        let t = Shortcuts::new();
        sync(&t.cfg, &proton());
        let text = fs::read_to_string(t.cfg.applications.join("windows-like-app-7-zip-file-manager.desktop")).unwrap();
        assert!(text.contains("Icon=application-x-ms-dos-executable\n"));
    }

    // EnvironmentTest
    #[test]
    fn test_its_entries_run_in_it_and_stay_out_of_the_shared_sync() {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        fake_prefix(&cfg);
        prefix::ensure_links(&cfg).unwrap();
        let app = cfg.folder("programs").join("7-Zip");
        fs::create_dir(&app).unwrap();
        fs::write(app.join("7zFM.exe"), b"MZ").unwrap();
        let menu = cfg.drive_c().join("ProgramData/Microsoft/Windows/Start Menu/Programs");
        fs::write(menu.join("7-Zip File Manager.lnk"), shortcut("C:\\Program Files\\7-Zip\\7zFM.exe", "")).unwrap();
        let separate = make_environment(&cfg, "npp");
        prefix::ensure_links(&separate).unwrap();
        fs::write(separate.drive_c().join("ProgramData/Microsoft/Windows/Start Menu/Programs/Notepad++.lnk"),
                  shortcut("C:\\Program Files\\Notepad++\\notepad++.exe", "")).unwrap();
        assert_eq!(sync(&separate, &wine())["written"], json!(["windows-like-app-notepad--npp.desktop"]));
        assert_eq!(sync(&cfg, &wine())["written"], json!(["windows-like-app-7-zip-file-manager.desktop"]));
        let text = fs::read_to_string(cfg.applications.join("windows-like-app-notepad--npp.desktop")).unwrap();
        assert!(text.contains(" run --no-confirm --environment npp \""));
        assert!(text.contains("X-Windows-Like-Environment=npp\n"));
        assert!(text.contains("X-Windows-Like-Program=notepad-23-01-x64@npp\n"));
        // Each sync removes only its own environment's stale entries.
        assert_eq!(sync(&cfg, &wine())["removed"], json!([]));
        assert_eq!(sync(&separate, &wine())["removed"], json!([]));
        assert_eq!(names_in(&cfg.applications).len(), 2);
        // What runner.remove_environment does to the entries (the rest of it,
        // and its refusal of an environment that is gone, are the runner's).
        remove_entries(&separate);
        assert_eq!(names_in(&cfg.applications), ["windows-like-app-7-zip-file-manager.desktop"]);
    }

    #[test]
    fn find_shortcuts_skips_what_nobody_wants() {
        let t = Shortcuts::new();
        let found = find_shortcuts(&t.cfg);
        let names: Vec<&str> = found.iter().map(|s| s.name.as_str()).collect();
        // The Desktop's copy is the Start Menu's; help, uninstallers, the gone and the broken are left out.
        assert_eq!(names, ["7-Zip File Manager"]);
        assert_eq!(found[0].link.name, "Archives");
    }
}
