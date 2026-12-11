//! The record of what Windows programs created: a scan of the folders before
//! and after each run, the difference kept as a journal of that run and merged
//! into one record per program, and a mark on each file itself.
use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};

use regex::Regex;
use serde_json::json;

use crate::config::{Config, USER_DIRS};
use crate::registry::{self, Entry};
use crate::util::{self, pstr, real, s, strings, truthy, within, Json, Obj};
use crate::{dxc, layers, prefix, vulkan};

pub const MARK: &str = "user.windows-like.program";
/// The user's own: listed, marked, and never removed by uninstall or undo.
pub const PROTECTED: [&str; 7] = ["saves", "desktop", "documents", "downloads", "music", "pictures", "videos"];
pub const LABELS: [(&str, &str); 12] = [
    ("programs", "Programs"), ("data", "Program data"), ("saves", "Saves"), ("desktop", "Desktop"),
    ("documents", "Documents"), ("downloads", "Downloads"), ("music", "Music"), ("pictures", "Pictures"),
    ("videos", "Videos"), ("folder", "Beside the program"), ("windows", "Windows system"), ("other", "Elsewhere"),
];
/// A deep look through a user folder for new files stops here; a run that
/// writes more than this into Documents is beyond a journal anyway.
pub const DEEP_LIMIT: usize = 50000;
/// Wine's own, of no interest to anyone.
pub const WINE_PUBLISHER: &str = "The Wine Project";
/// Every group that may be removed: programs, data, windows, other, registry.
pub const REMOVABLE: [&str; 5] = ["programs", "data", "windows", "other", "registry"];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum How { Full, Shallow }

/// A watched folder: (group, path, how).
#[derive(Debug, Clone, PartialEq)]
pub struct Root { pub group: String, pub path: PathBuf, pub how: How }

/// What a scan of the watched folders found before a run, kept small: it
/// is held for as long as the program runs.
///
/// Per watched root (by str(path), as Python's dict was keyed): every entry
/// as (64-bit hash of its path, size, mtime in ns), sorted by the hash, 24
/// bytes each (whether it was a folder or a link is never asked of what was
/// there before); and, for the shallow roots, the first-level folders
/// newer_in() looks below.
pub struct Before {
    roots: Vec<Scanned>,
}

struct Scanned {
    key: String,
    kept: Vec<Kept>,
    dirs: Vec<PathBuf>,
}

#[derive(Debug, Clone, Copy)]
struct Kept {
    hash: u64,
    size: u64,
    mtime_ns: i64,
}

impl Before {
    /// How many entries it holds, over every root.
    pub fn len(&self) -> usize {
        self.roots.iter().map(|r| r.kept.len()).sum()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    /// Whether a path (as the scan named it) was there before, under a root.
    pub fn contains(&self, root: &Path, path: &Path) -> bool {
        self.root(&pstr(root)).and_then(|r| r.find(path_hash(path))).is_some()
    }

    fn root(&self, key: &str) -> Option<&Scanned> {
        // The last of the same name wins, as it did in a dict.
        self.roots.iter().rev().find(|r| r.key == key)
    }
}

impl Scanned {
    fn find(&self, hash: u64) -> Option<&Kept> {
        self.kept.binary_search_by_key(&hash, |k| k.hash).ok().map(|i| &self.kept[i])
    }
}

/// FNV-1a, 64 bits, of a path's bytes: steady from run to run.
fn path_hash(path: &Path) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in path.as_os_str().as_bytes() {
        h ^= *b as u64;
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    h
}

pub fn slug(text: &str) -> String {
    let re = Regex::new(r"[^a-z0-9]+").unwrap();
    let s = re.replace_all(&text.to_lowercase(), "-").trim_matches('-').to_string();
    if s.is_empty() { "program".into() } else { s }
}

// ---------- Scanning ----------

/// What a run is watched in: (group, path, how). The linked folders in
/// full; the user's folders one level deep (plus what is newer than the run,
/// see newer_in); the prefix's own files; and the folder a program runs in
/// when that is none of these.
pub fn roots(cfg: &Config, folder: Option<&Path>) -> Vec<Root> {
    let root = |group: &str, path: PathBuf, how: How| Root { group: group.into(), path, how };
    let mut found = vec![
        root("programs", cfg.folder("programs"), How::Full),
        root("data", cfg.folder("data"), How::Full),
        root("saves", cfg.folder("saves"), How::Full),
    ];
    for key in USER_DIRS {
        found.push(root(key, cfg.folder(key), How::Shallow));
    }
    found.push(root("windows", cfg.drive_c(), How::Full));
    if let Some(folder) = folder.filter(|f| !f.as_os_str().is_empty()) {
        let here = real(folder);
        let home = real(&cfg.home);
        let inside_full = found.iter().filter(|r| r.how == How::Full).any(|r| within(&here, &real(&r.path)));
        let is_broad = here == "/" || here == home || found.iter().any(|r| here == real(&r.path));
        if !inside_full && !is_broad {
            found.push(root("folder", PathBuf::from(&here), How::Full));
        } else if here == home {
            found.push(root("folder", PathBuf::from(&here), How::Shallow));
        }
    }
    found
}

/// One entry a scan saw.
struct Seen {
    path: PathBuf,
    size: u64,
    mtime_ns: i64,
    is_dir: bool,
    is_link: bool,
}

fn ns(secs: i64, nsec: i64) -> i64 {
    secs.saturating_mul(1_000_000_000).saturating_add(nsec)
}

/// (path, size, mtime in ns, is a folder, is a link) for everything under a
/// folder, links not followed; only its direct children when shallow.
fn scan(path: &Path, how: How) -> Vec<Seen> {
    let mut seen = Vec::new();
    let mut stack = vec![util::realpath(path)];
    while let Some(dir) = stack.pop() {
        let Ok(it) = fs::read_dir(&dir) else { continue };
        for entry in it {
            let Ok(entry) = entry else { continue };
            let Ok(st) = entry.metadata() else { continue };
            let is_dir = st.is_dir();
            let path = entry.path();
            if is_dir && how == How::Full {
                stack.push(path.clone());
            }
            seen.push(Seen {
                path,
                size: if is_dir { 0 } else { st.size() },
                mtime_ns: ns(st.mtime(), st.mtime_nsec()),
                is_dir,
                is_link: st.file_type().is_symlink(),
            });
        }
    }
    seen
}

pub fn scan_all(cfg: &Config, watched: &[Root]) -> Before {
    let _ = cfg;
    let roots = watched
        .iter()
        .map(|root| {
            let seen = scan(&root.path, root.how);
            let dirs = if root.how == How::Shallow {
                seen.iter()
                    .filter(|e| e.is_dir && !e.path.file_name().map(|n| n.as_bytes().starts_with(b".")).unwrap_or(false))
                    .map(|e| e.path.clone())
                    .collect()
            } else {
                Vec::new()
            };
            let mut kept: Vec<Kept> = seen
                .iter()
                .map(|e| Kept {
                    hash: path_hash(&e.path),
                    size: e.size,
                    mtime_ns: e.mtime_ns,
                })
                .collect();
            kept.sort_unstable_by_key(|k| k.hash);
            kept.shrink_to_fit();
            Scanned { key: pstr(&root.path), kept, dirs }
        })
        .collect();
    Before { roots }
}

/// Below the first level of a user folder: files written since the run
/// began, as (added, changed). A file is taken as new when its folder changed
/// too (creating a file touches the folder), and as changed otherwise.
fn newer_in(since_ns: i128, known_dirs: &[PathBuf]) -> (Vec<(PathBuf, bool)>, Vec<PathBuf>) {
    let (mut added, mut changed, mut looked) = (Vec::new(), Vec::new(), 0usize);
    let mut stack: Vec<PathBuf> = known_dirs.to_vec();
    while looked < DEEP_LIMIT {
        let Some(folder) = stack.pop() else { break };
        let Ok(st) = fs::metadata(&folder) else { continue };
        let folder_changed = ns(st.mtime(), st.mtime_nsec()) as i128 >= since_ns;
        let Ok(it) = fs::read_dir(&folder) else { continue };
        for entry in it {
            let Ok(entry) = entry else { continue };
            looked += 1;
            let Ok(kind) = entry.file_type() else { continue };
            if kind.is_dir() {
                if !entry.file_name().as_bytes().starts_with(b".") {
                    stack.push(entry.path());
                    if folder_changed {
                        let Ok(st) = entry.metadata() else { continue };
                        if ns(st.ctime(), st.ctime_nsec()) as i128 >= since_ns {
                            added.push((entry.path(), true));
                        }
                    }
                }
                continue;
            }
            let Ok(st) = entry.metadata() else { continue };
            if ns(st.ctime(), st.ctime_nsec()) as i128 >= since_ns && ns(st.mtime(), st.mtime_nsec()) as i128 >= since_ns {
                if folder_changed {
                    added.push((entry.path(), false));
                } else {
                    changed.push(entry.path());
                }
            }
        }
    }
    (added, changed)
}

/// Everything a run added and changed across the watched folders.
/// (files added, folders added, files changed), each sorted.
pub fn run_difference(cfg: &Config, watched: &[Root], before: &Before, since_ns: i128) -> (Vec<String>, Vec<String>, Vec<String>) {
    let (mut files, mut folders, mut changed): (Vec<PathBuf>, Vec<PathBuf>, Vec<PathBuf>) = (vec![], vec![], vec![]);
    for root in watched {
        let after = scan(&root.path, root.how);
        let known = before.root(&pstr(&root.path));
        // What the run did to this folder: files added, folders added, files changed.
        let mut new_folders = Vec::new();
        for seen in after {
            match known.and_then(|k| k.find(path_hash(&seen.path))) {
                None if seen.is_dir => new_folders.push(seen.path),
                None => files.push(seen.path),
                // Not links: Proton lays its own files into the prefix as
                // links, afresh with every run.
                Some(was) => {
                    if !seen.is_dir && !seen.is_link && (was.size, was.mtime_ns) != (seen.size, seen.mtime_ns) {
                        changed.push(seen.path);
                    }
                }
            }
        }
        new_folders.sort();
        if root.how == How::Shallow {
            // New folders at the first level are new all the way down.
            for folder in &new_folders {
                for seen in scan(folder, How::Full) {
                    if seen.is_dir { folders.push(seen.path) } else { files.push(seen.path) }
                }
            }
            let (added, touched) = newer_in(since_ns, known.map(|k| k.dirs.as_slice()).unwrap_or(&[]));
            for (p, is_dir) in added {
                if is_dir { folders.push(p) } else { files.push(p) }
            }
            changed.extend(touched);
        }
        folders.extend(new_folders);
    }
    // Not the temporary folder, and not the cache Proton keeps per program in
    // its stand-in for Steam.
    // Nor the shader compiler's and DXVK's links, put in place beside a run.
    let ignored = [real(cfg.folder("temp")), pstr(Path::new(&real(cfg.programs_x86())).join("Steam").join("appcache"))];
    let keep = |paths: Vec<PathBuf>| -> Vec<String> {
        let set: BTreeSet<String> = paths
            .into_iter()
            .map(pstr)
            .filter(|p| !ignored.iter().any(|i| within(p, i)))
            .filter(|p| !dxc::ours(cfg, Path::new(p)) && !vulkan::ours(cfg, Path::new(p)))
            .collect();
        set.into_iter().collect()
    };
    (keep(files), keep(folders), keep(changed))
}

/// Which of the watched folders a path is in: (group, that folder).
pub fn group_of(cfg: &Config, path: &str, folders: &[String]) -> (String, String) {
    Groups::new(cfg).of(path, folders)
}

/// The watched folders, their links resolved once, for placing many paths.
pub struct Groups {
    roots: Vec<(String, String)>,
    folders: std::cell::RefCell<std::collections::HashMap<String, String>>,
}

impl Groups {
    pub fn new(cfg: &Config) -> Groups {
        let roots = roots(cfg, None).into_iter().map(|r| (r.group, real(&r.path))).collect();
        Groups { roots, folders: Default::default() }
    }

    /// Which of the watched folders, or of these, a path is in: (group, that folder).
    pub fn of(&self, path: &str, folders: &[String]) -> (String, String) {
        let mut best = ("other".to_string(), String::new());
        let mut known = self.folders.borrow_mut();
        let extra: Vec<(String, String)> = folders
            .iter()
            .map(|f| ("folder".to_string(), known.entry(f.clone()).or_insert_with(|| real(f)).clone()))
            .collect();
        for (key, root) in self.roots.iter().chain(extra.iter()) {
            if within(path, root) && root.len() > best.1.len() {
                best = (key.clone(), root.clone());
            }
        }
        best
    }
}

// ---------- Marks ----------

/// Writes the program's id on a file. Filesystems without extended
/// attributes (FAT, some network shares) just go without.
pub fn mark(path: &Path, program: &str) -> bool {
    util::setxattr(path, MARK, program.as_bytes()).is_ok()
}

pub fn read_mark(path: &Path) -> String {
    util::getxattr(path, MARK).map(|v| util::lossy(&v)).unwrap_or_default()
}

// ---------- Records ----------

pub fn record_path(cfg: &Config, program: &str) -> PathBuf {
    cfg.state.join("installs").join(format!("{program}.json"))
}

pub fn load(cfg: &Config, program: &str) -> Option<Json> {
    util::read_json(record_path(cfg, program))
}

pub fn save(cfg: &Config, record: &Json) {
    let _ = util::write_json(record_path(cfg, &s(record, "id")), record);
}

pub fn records(cfg: &Config) -> Vec<Json> {
    let folder = cfg.state.join("installs");
    let mut found = Vec::new();
    for name in util::list_dir(&folder).unwrap_or_default() {
        if name.ends_with(".json") {
            if let Some(record @ Json::Object(_)) = util::read_json(folder.join(&name)) {
                if truthy(&record) && record.get("id").map(truthy).unwrap_or(false) {
                    found.push(record);
                }
            }
        }
    }
    found
}

pub fn new_record(program: &str, name: &str) -> Json {
    json!({
        "id": program, "name": name, "publisher": "", "version": "", "installDir": "", "uninstallKey": "",
        "exe": "", "installer": null, "layer": "", "layerVersion": "", "date": util::now_secs(),
        "files": [], "folders": [], "changed": [], "registry": [], "entries": [], "icons": [], "inPlace": [],
        "runs": [],
    })
}

/// Where an Uninstall entry says the program is, as a real path.
pub fn install_dir(cfg: &Config, entry: &Entry) -> String {
    let trailing_index = Regex::new(r",-?\d+$").unwrap();
    let exe = Regex::new(r"(?i)^(.*?\.exe)\b").unwrap();
    for text in [&entry.location, &entry.icon, &entry.uninstall] {
        let mut text = text.trim().to_string();
        if text.is_empty() {
            continue;
        }
        if let Some(rest) = text.strip_prefix('"') {
            text = rest.split('"').next().unwrap_or("").to_string();
        } else {
            text = trailing_index.split(&text).next().unwrap_or("").to_string();
            if let Some(m) = exe.captures(&text) {
                text = m[1].to_string();
            }
        }
        let Some(unix) = prefix::to_unix(cfg, &text) else { continue };
        let unix = util::realpath(unix);
        let folder = if !entry.location.is_empty() && text == util::strip_chars(entry.location.trim(), "\"") {
            unix
        } else {
            unix.parent().map(Path::to_path_buf).unwrap_or(unix)
        };
        // Never a folder shared by everything (Program Files itself, system32).
        if folder.is_dir() && is_programs_own(cfg, &pstr(&folder)) {
            return pstr(&folder);
        }
    }
    String::new()
}

pub fn is_programs_own(cfg: &Config, folder: &str) -> bool {
    let folder = real(folder);
    let c = cfg.drive_c();
    let shared: Vec<String> = [cfg.folder("programs"), cfg.programs_x86(), c.clone(), c.join("windows"), cfg.home.clone(), PathBuf::from("/")]
        .iter()
        .map(real)
        .collect();
    !shared.contains(&folder) && !within(&folder, &real(c.join("windows")))
}

/// The Uninstall entries a person would call programs.
pub fn shown_entries(cfg: &Config) -> Vec<Entry> {
    registry::uninstall_entries(&cfg.prefix)
        .into_iter()
        .filter(|e| !e.name.is_empty() && !e.system && e.publisher != WINE_PUBLISHER)
        .collect()
}

/// An id with its environment's name on it: programs of a separate
/// environment are told from the shared Windows' (and each other's) by it,
/// in records, marks and commands alike.
pub fn tagged(cfg: &Config, program: &str) -> String {
    if cfg.environment.is_empty() { program.to_string() } else { format!("{program}@{}", cfg.environment) }
}

/// The environment an id names; empty for the shared Windows.
pub fn environment_of(program: &str) -> String {
    program.rsplit_once('@').map(|(_, e)| e.to_string()).unwrap_or_default()
}

/// The id of the program an Uninstall entry is: its record's when it has
/// one, a name of its own otherwise.
pub fn id_for_entry(cfg: &Config, entry: &Entry, known: &[Json]) -> String {
    for record in known {
        if s(record, "uninstallKey").to_lowercase() == entry.path.to_lowercase() {
            return s(record, "id");
        }
    }
    let base = slug(&entry.name);
    let taken: HashSet<String> = known.iter().map(|r| s(r, "id")).collect();
    if !taken.contains(&tagged(cfg, &base)) {
        tagged(cfg, &base)
    } else {
        let key: String = slug(&entry.key).chars().take(8).collect();
        tagged(cfg, &format!("{base}-{key}"))
    }
}

/// Which program a file being run belongs to: (id, name). An installed
/// one when the file is in its folder or among its files; otherwise one named
/// after the file and the folder it is in, so a portable program is itself
/// wherever it runs from.
pub fn program_for_file(cfg: &Config, path: &Path, known: Option<&[Json]>, entries: Option<&[Entry]>) -> (String, String) {
    let loaded;
    let known = match known {
        Some(k) => k,
        None => {
            loaded = records(cfg);
            &loaded
        }
    };
    let here = real(path);
    for record in known {
        let home = s(record, "installDir");
        if (!home.is_empty() && within(&here, &real(&home))) || strings(record, "files").contains(&here)
            || record.get("exe").and_then(|e| e.as_str()) == Some(here.as_str())
        {
            let name = s(record, "name");
            return (s(record, "id"), if name.is_empty() { s(record, "id") } else { name });
        }
    }
    let shown;
    let entries = match entries {
        Some(e) => e,
        None => {
            shown = shown_entries(cfg);
            &shown
        }
    };
    for entry in entries {
        let home = install_dir(cfg, entry);
        if !home.is_empty() && within(&here, &home) {
            return (id_for_entry(cfg, entry, known), entry.name.clone());
        }
    }
    let stem = util::stem(&here);
    let number = layers::game_number(&util::dirname(&here)) % 0xffff;
    (tagged(cfg, &format!("{}-{number:04x}", slug(&stem))), stem)
}

pub fn name_words(name: &str) -> Vec<String> {
    let re = Regex::new(r"[^a-z0-9+]+").unwrap();
    re.split(&name.to_lowercase())
        .filter(|w| w.chars().count() >= 3 && !w.chars().all(|c| c.is_ascii_digit()))
        .map(String::from)
        .collect()
}

/// Of the paths a run saw appear, the ones to put down to this program.
/// A path already marked as another program's is theirs. With other programs
/// running at the same time it is a best guess: what is in the others'
/// folders, or named after them, is left to them.
pub fn claim(cfg: &Config, program: &str, name: &str, paths: &[String], own_folders: &[String], others: &[Json]) -> Vec<String> {
    let _ = cfg;
    let mut mine = Vec::new();
    let own: Vec<String> = own_folders.iter().filter(|f| !f.is_empty()).map(real).collect();
    let my_words = name_words(name);
    for path in paths {
        let owner = read_mark(Path::new(path));
        if !owner.is_empty() && owner != program {
            continue;
        }
        if !others.is_empty() && !own.iter().any(|f| within(path, f)) {
            let mut theirs = false;
            let lowered = path.to_lowercase();
            for other in others {
                if strings(other, "folders").iter().filter(|f| !f.is_empty()).any(|f| within(path, &real(f)))
                    || (name_words(&s(other, "name")).iter().any(|w| lowered.contains(w.as_str()))
                        && !my_words.iter().any(|w| lowered.contains(w.as_str())))
                {
                    theirs = true;
                }
            }
            if theirs {
                continue;
            }
        }
        mine.push(path.clone());
    }
    mine
}

fn obj(record: &mut Json) -> &mut Obj {
    if !record.is_object() {
        *record = Json::Object(Obj::new());
    }
    record.as_object_mut().expect("an object")
}

/// Adds a run's journal to the program's record, and marks the files.
pub fn merge_run(cfg: &Config, record: &mut Json, run: &Json) {
    for (key, source) in [("files", "added"), ("folders", "folders"), ("changed", "changed"), ("registry", "registry")] {
        let mut list = match record.get(key) {
            Some(Json::Array(a)) => a.clone(),
            _ => Vec::new(),
        };
        // Told apart by their JSON: the lists are of text.
        let have: HashSet<String> = list.iter().map(|p| p.to_string()).collect();
        let more: Vec<Json> = match run.get(source) {
            Some(Json::Array(a)) => a.iter().filter(|p| !have.contains(&p.to_string())).cloned().collect(),
            _ => Vec::new(),
        };
        list.extend(more);
        obj(record).insert(key.into(), Json::Array(list));
    }
    // A file the program made is no longer just one it changed.
    let made: HashSet<String> = strings(record, "files").into_iter().collect();
    let changed: Vec<String> = strings(record, "changed").into_iter().filter(|p| !made.contains(p)).collect();
    obj(record).insert("changed".into(), util::to_json_strings(changed));
    let mut runs = match record.get("runs") {
        Some(Json::Array(a)) => a.clone(),
        _ => Vec::new(),
    };
    runs.push(run.get("id").cloned().unwrap_or(Json::Null));
    let skip = runs.len().saturating_sub(50);
    obj(record).insert("runs".into(), Json::Array(runs.split_off(skip)));
    let id = s(record, "id");
    for path in strings(run, "added").into_iter().chain(strings(run, "folders")) {
        mark(Path::new(&path), &id);
    }
    save(cfg, record);
}

pub fn write_run(cfg: &Config, run: &Json) {
    let _ = util::write_json(cfg.state.join("runs").join(format!("{}.json", s(run, "id"))), run);
}

// ---------- What Settings lists ----------

/// {program id: [desktop entry id]} from the entries shortcuts.rs wrote.
pub fn entries_of(cfg: &Config) -> BTreeMap<String, Vec<String>> {
    let re = Regex::new(r"(?m)^X-Windows-Like-Program=(.*)$").unwrap();
    let mut found: BTreeMap<String, Vec<String>> = BTreeMap::new();
    for name in util::list_dir(&cfg.applications).unwrap_or_default() {
        if !(name.starts_with("windows-like-app-") && name.ends_with(".desktop")) {
            continue;
        }
        let Some(text) = util::read_text(cfg.applications.join(&name)) else { continue };
        let program = re.captures(&text).map(|m| m[1].trim().to_string()).unwrap_or_default();
        found.entry(program).or_default().push(name);
    }
    found
}

pub fn existing_files(record: &Json) -> Vec<(String, u64)> {
    strings(record, "files")
        .into_iter()
        .filter_map(|p| fs::symlink_metadata(&p).ok().map(|m| (p, m.len())))
        .collect()
}

/// Installed programs: the registry's Uninstall entries joined with the
/// records, and the programs that only have a record (run in place).
pub fn programs(cfg: &Config) -> Vec<Json> {
    let known = records(cfg);
    let entries = shown_entries(cfg);
    let desktop = entries_of(cfg);
    let mut out: Vec<Json> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    let empty = json!({});

    let row = |program: &str, name: &str, record: Option<&Json>, entry: Option<&Entry>| -> Json {
        let r = record.unwrap_or(&empty);
        let mut home = s(r, "installDir");
        if home.is_empty() {
            home = entry.map(|e| install_dir(cfg, e)).unwrap_or_default();
        }
        let files = if record.is_some() { existing_files(r) } else { Vec::new() };
        let mut size: u64 = files.iter().filter(|(p, _)| !(!home.is_empty() && within(p, &home))).map(|(_, n)| n).sum();
        if !home.is_empty() && util::is_dir(&home) {
            size += prefix::size_of(Path::new(&home));
        }
        let exe = s(r, "exe");
        let pick = |from_entry: Option<&String>, key: &str| match from_entry {
            Some(v) if !v.is_empty() => v.clone(),
            _ => s(r, key),
        };
        json!({
            "id": program, "name": name,
            "publisher": pick(entry.map(|e| &e.publisher), "publisher"),
            "version": pick(entry.map(|e| &e.version), "version"),
            "installDir": home, "size": size,
            "installed": entry.is_some() || (!exe.is_empty() && s(r, "uninstallKey").is_empty() && util::exists(&exe)),
            "entries": desktop.get(program).cloned().unwrap_or_default(),
            "canUninstall": entry.map(|e| !e.uninstall.is_empty() || !e.quiet.is_empty()).unwrap_or(false),
            "files": files.len(),
            "environment": cfg.environment,
        })
    };

    // What each program's folder weighs is most of the work: the rows are
    // made side by side.
    let mut jobs: Vec<(String, String, Option<&Json>, Option<&Entry>)> = Vec::new();
    for entry in &entries {
        let program = id_for_entry(cfg, entry, &known);
        let record = known.iter().find(|r| s(r, "id") == program);
        seen.insert(program.clone());
        jobs.push((program, entry.name.clone(), record, Some(entry)));
    }
    for record in &known {
        let id = s(record, "id");
        if !seen.contains(&id) {
            let name = s(record, "name");
            let name = if name.is_empty() { id.clone() } else { name };
            jobs.push((id, name, Some(record), None));
        }
    }
    out.extend(util::parallel_map(&jobs, |(program, name, record, entry)| row(program, name, *record, *entry)));
    out.sort_by_key(|p| s(p, "name").to_lowercase());
    out
}

fn label(key: &str) -> &'static str {
    LABELS.iter().find(|(k, _)| *k == key).map(|(_, l)| *l).unwrap_or("")
}

/// What is recorded, by folder: {groups, registry}. One program's, or
/// everything's (each file then says whose it is).
pub fn files(cfg: &Config, program: Option<&str>) -> Json {
    let chosen: Vec<Json> = records(cfg).into_iter().filter(|r| program.is_none_or(|p| s(r, "id") == p)).collect();
    let mut groups: Vec<((String, String), Json)> = Vec::new();
    let mut keys: Vec<String> = Vec::new();
    let placing = Groups::new(cfg);
    for record in &chosen {
        let in_place = strings(record, "inPlace");
        for (path, size) in existing_files(record) {
            let (key, root) = placing.of(&path, &in_place);
            let at = match groups.iter().position(|(k, _)| k.0 == key && k.1 == root) {
                Some(i) => i,
                None => {
                    groups.push((
                        (key.clone(), root.clone()),
                        json!({"key": key, "label": label(&key), "path": root, "count": 0, "size": 0,
                               "removable": !PROTECTED.contains(&key.as_str()), "files": []}),
                    ));
                    groups.len() - 1
                }
            };
            let group = &mut groups[at].1;
            let mut item = json!({"path": path, "size": size});
            if program.is_none() {
                item["program"] = record["id"].clone();
            }
            group["files"].as_array_mut().expect("a list").push(item);
            group["count"] = json!(group["count"].as_u64().unwrap_or(0) + 1);
            group["size"] = json!(group["size"].as_u64().unwrap_or(0) + size);
        }
        let more: Vec<String> = strings(record, "registry").into_iter().filter(|k| !keys.contains(k)).collect();
        keys.extend(more);
    }
    let order = |key: &str| LABELS.iter().position(|(k, _)| *k == key).unwrap_or(usize::MAX);
    groups.sort_by(|a, b| (order(&a.0 .0), &a.0 .1).cmp(&(order(&b.0 .0), &b.0 .1)));
    json!({"groups": groups.into_iter().map(|(_, g)| g).collect::<Vec<_>>(), "registry": keys})
}

/// Whose a file is: from the mark on it (or on the folder it is in, for
/// files a program made later), else from the records.
pub fn origin(cfg: &Config, path: &Path) -> Option<Json> {
    let here = real(path);
    let mut program = read_mark(Path::new(&here));
    let mut folder = util::dirname(&here);
    for _ in 0..6 {
        if !program.is_empty() || folder == "/" || folder.is_empty() {
            break;
        }
        program = read_mark(Path::new(&folder));
        folder = util::dirname(&folder);
    }
    let known = records(cfg);
    if program.is_empty() {
        program = known
            .iter()
            .find(|r| strings(r, "files").contains(&here) || strings(r, "folders").contains(&here))
            .map(|r| s(r, "id"))
            .unwrap_or_default();
    }
    if program.is_empty() {
        return None;
    }
    if let Some(listed) = programs(cfg).into_iter().rev().find(|p| s(p, "id") == program) {
        return Some(json!({"program": program, "name": listed["name"], "installed": listed["installed"]}));
    }
    Some(json!({"program": program, "name": program, "installed": false}))
}

// ---------- Taking things back ----------

/// The recorded files and folders that may be removed: never the user's
/// own folders (saves, documents), and not what stands beside a program run
/// in place when keep_in_place.
pub fn removable(cfg: &Config, record: &Json, keep_in_place: bool) -> (Vec<String>, Vec<String>) {
    let in_place = strings(record, "inPlace");
    let id = s(record, "id");
    let placing = Groups::new(cfg);
    let ok = |path: &str| {
        let group = placing.of(path, &in_place).0;
        if PROTECTED.contains(&group.as_str()) || (keep_in_place && group == "folder") {
            return false;
        }
        let owner = read_mark(Path::new(path));
        owner.is_empty() || owner == id
    };
    let files = strings(record, "files").into_iter().filter(|p| util::lexists(p) && ok(p)).collect();
    let folders = strings(record, "folders").into_iter().filter(|p| util::is_dir(p) && !util::is_link(p) && ok(p)).collect();
    (files, folders)
}

/// Removes registry keys: through the layer (delete_registry) when a
/// wineserver holds the files, edited directly otherwise.
fn delete_keys_directly(cfg: &Config, keys: &[String]) -> usize {
    let mut removed = 0;
    for name in ["system.reg", "user.reg"] {
        let mine: Vec<String> = keys
            .iter()
            .map(|k| registry::split_hive(k))
            .filter(|(hive, _)| *hive == Some(name))
            .map(|(_, key)| key)
            .collect();
        removed += registry::delete_keys(&cfg.prefix.join(name), &mine);
    }
    removed
}

fn record_keys(record: &Json) -> Vec<String> {
    let mut keys = strings(record, "registry");
    let uninstall = s(record, "uninstallKey");
    if !uninstall.is_empty() && !keys.contains(&uninstall) {
        keys.push(uninstall);
    }
    keys
}

fn unlink_entries_and_icons(cfg: &Config, record: &Json) {
    for name in strings(record, "entries") {
        let _ = fs::remove_file(cfg.applications.join(name));
    }
    for path in strings(record, "icons") {
        let _ = fs::remove_file(path);
    }
}

/// Removes what a record lists and then the record. Folders go only when
/// empty. delete_registry(keys) removes registry keys through the layer when
/// a wineserver holds the files; without one they are edited directly.
/// Returns {files, folders, registry} counts.
#[allow(clippy::type_complexity)]
pub fn remove_recorded(cfg: &Config, record: &Json, keep_in_place: bool, delete_registry: Option<&dyn Fn(&[String]) -> usize>) -> Json {
    let (files, mut folders) = removable(cfg, record, keep_in_place);
    let (mut gone_files, mut gone_folders, mut gone_keys) = (0usize, 0usize, 0usize);
    for path in &files {
        if fs::remove_file(path).is_ok() {
            gone_files += 1;
        }
    }
    let home = s(record, "installDir");
    if !home.is_empty() && util::is_dir(&home) && is_programs_own(cfg, &home) && !folders.contains(&home) {
        folders.push(home);
    }
    folders.sort_by_key(|p| std::cmp::Reverse(p.len()));
    for path in &folders {
        if fs::remove_dir(path).is_ok() {
            gone_folders += 1;
        }
    }
    let keys = record_keys(record);
    if !keys.is_empty() {
        let alive = prefix::server_alive(cfg);
        match delete_registry {
            Some(delete) if alive => gone_keys = delete(&keys),
            _ if !alive => gone_keys += delete_keys_directly(cfg, &keys),
            _ => {}
        }
    }
    unlink_entries_and_icons(cfg, record);
    let _ = fs::remove_file(record_path(cfg, &s(record, "id")));
    json!({"files": gone_files, "folders": gone_folders, "registry": gone_keys})
}

/// What is still recorded for a program, as a list to tick from: the
/// groups files() gives, and the registry keys as a group of their own. The
/// user's folders, and what stands beside a program run in place (saves can
/// be there), are listed but not removable.
pub fn leftovers(cfg: &Config, record: &Json) -> Vec<Json> {
    let id = s(record, "id");
    let mut groups = match files(cfg, Some(&id)).get("groups") {
        Some(Json::Array(a)) => a.clone(),
        _ => Vec::new(),
    };
    for group in &mut groups {
        let key = s(group, "key");
        group["removable"] = json!(!PROTECTED.contains(&key.as_str()) && key != "folder");
    }
    let present: HashSet<String> = registry::all_keys(&cfg.prefix).iter().map(|k| k.to_lowercase()).collect();
    let keys: Vec<String> = record_keys(record).into_iter().filter(|k| present.contains(&k.to_lowercase())).collect();
    if !keys.is_empty() {
        groups.push(json!({
            "key": "registry", "label": "Registry", "path": "", "count": keys.len(), "size": 0, "removable": true,
            "files": keys.iter().map(|k| json!({"path": k, "size": 0})).collect::<Vec<_>>(),
        }));
    }
    groups
}

/// Drops a program's record, with the desktop entries and icons made for it.
pub fn forget(cfg: &Config, record: &Json) {
    unlink_entries_and_icons(cfg, record);
    let _ = fs::remove_file(record_path(cfg, &s(record, "id")));
}

/// Removes exactly the named groups of a program's leftovers (only ones
/// that are removable), and forgets the program once nothing removable is
/// left. Returns {files, folders, registry, forgotten}.
#[allow(clippy::type_complexity)]
pub fn remove_groups(cfg: &Config, record: &mut Json, keys: &[String], delete_registry: Option<&dyn Fn(&[String]) -> usize>) -> Json {
    let listed = leftovers(cfg, record);
    let chosen: Vec<&Json> =
        listed.iter().filter(|g| keys.contains(&s(g, "key")) && g.get("removable").map(truthy).unwrap_or(false)).collect();
    let (mut gone_files, mut gone_folders, mut gone_keys) = (0usize, 0usize, 0usize);
    let mut gone: HashSet<String> = HashSet::new();
    let in_place = strings(record, "inPlace");
    let id = s(record, "id");
    for group in chosen {
        let items: Vec<String> = match group.get("files") {
            Some(Json::Array(a)) => a.iter().map(|f| s(f, "path")).collect(),
            _ => Vec::new(),
        };
        if s(group, "key") == "registry" {
            if prefix::server_alive(cfg) {
                gone_keys += delete_registry.map(|d| d(&items)).unwrap_or(0);
            } else {
                gone_keys += delete_keys_directly(cfg, &items);
            }
            if gone_keys > 0 {
                obj(record).insert("registry".into(), json!([]));
                obj(record).insert("uninstallKey".into(), json!(""));
            }
            continue;
        }
        for path in items {
            let owner = read_mark(Path::new(&path));
            if !owner.is_empty() && owner != id {
                continue;
            }
            if fs::remove_file(&path).is_ok() {
                gone_files += 1;
                gone.insert(path);
            }
        }
    }
    // The folders the program made in the named groups, once they are empty:
    // also where no file is left to make a group of.
    let placing = Groups::new(cfg);
    let named = |path: &str| {
        let group = placing.of(path, &in_place).0;
        keys.contains(&group) && !PROTECTED.contains(&group.as_str()) && group != "folder"
    };
    let mut folders: Vec<String> = strings(record, "folders").into_iter().filter(|p| named(p)).collect();
    let home = s(record, "installDir");
    if !home.is_empty() && is_programs_own(cfg, &home) && keys.contains(&placing.of(&home, &in_place).0) && !folders.contains(&home) {
        folders.push(home);
    }
    folders.sort_by_key(|p| std::cmp::Reverse(p.len()));
    for path in folders {
        if fs::remove_dir(&path).is_ok() {
            gone_folders += 1;
            gone.insert(path);
        }
    }
    let files_left: Vec<String> = strings(record, "files").into_iter().filter(|p| !gone.contains(p)).collect();
    let folders_left: Vec<String> =
        strings(record, "folders").into_iter().filter(|p| !gone.contains(p) && util::is_dir(p)).collect();
    obj(record).insert("files".into(), util::to_json_strings(files_left));
    obj(record).insert("folders".into(), util::to_json_strings(folders_left));
    let forgotten = if leftovers(cfg, record).iter().any(|g| g.get("removable").map(truthy).unwrap_or(false)) {
        save(cfg, record);
        false
    } else {
        forget(cfg, record);
        true
    };
    json!({"files": gone_files, "folders": gone_folders, "registry": gone_keys, "forgotten": forgotten})
}


#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::testing::Sandbox;
    use serde_json::json;
    use std::os::unix::fs::symlink;

    pub(crate) const SYSTEM_REG: &str = r#"WINE REGISTRY Version 2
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

    pub(crate) const USER_REG: &str = r#"WINE REGISTRY Version 2
;; All keys relative to \\User\\S-1-5-21-0-0-0-1000

[Control Panel\\Desktop] 1796382370
"FontSmoothing"="2"
"LogPixels"=dword:00000060

[Software\\Wine\\Drivers] 1796382370
"Graphics"="x11"
"#;

    /// What a layer leaves behind: real folders where the links will be.
    pub(crate) fn fake_prefix(cfg: &Config) {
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
        fs::write(cfg.prefix.join("system.reg"), SYSTEM_REG).unwrap();
        fs::write(cfg.prefix.join("user.reg"), USER_REG).unwrap();
        fs::create_dir_all(cfg.prefix.join("dosdevices")).unwrap();
        symlink("../drive_c", cfg.prefix.join("dosdevices/c:")).unwrap();
        symlink("/", cfg.prefix.join("dosdevices/z:")).unwrap();
    }

    fn write(path: &Path, text: &str) {
        fs::write(path, text).unwrap();
    }

    struct Journal {
        sb: Sandbox,
        cfg: Config,
        programs: PathBuf,
        portable: PathBuf,
    }

    struct Run {
        watched: Vec<Root>,
        before: Before,
        keys_before: BTreeSet<String>,
        since: i128,
    }

    impl Journal {
        fn new() -> Journal {
            let sb = Sandbox::new();
            let cfg = sb.cfg();
            fake_prefix(&cfg);
            prefix::ensure_links(&cfg).unwrap();
            let programs = cfg.folder("programs");
            let portable = sb.home.join("Downloads").join("tool");
            fs::create_dir_all(&portable).unwrap();
            write(&portable.join("tool.exe"), "exe");
            fs::create_dir_all(cfg.folder("documents").join("deep/er")).unwrap();
            write(&cfg.folder("documents").join("deep/er/old.txt"), "old");
            Journal { sb, cfg, programs, portable }
        }

        /// What an installer does between the two scans.
        fn a_run(&self) -> Run {
            let cfg = &self.cfg;
            let watched = roots(cfg, Some(&self.portable));
            let before = scan_all(cfg, &watched);
            let keys_before = registry::all_keys(&cfg.prefix);
            let since = util::now_ns();
            std::thread::sleep(std::time::Duration::from_millis(20));
            let p = &self.programs;
            fs::create_dir_all(p.join("App/data")).unwrap();
            write(&p.join("App/app.exe"), "app");
            write(&p.join("App/data/big.bin"), &"x".repeat(1000));
            fs::create_dir(cfg.roaming().join("App")).unwrap();
            write(&cfg.roaming().join("App/settings.ini"), "s");
            write(&cfg.roaming().join("Microsoft/keep.ini"), "changed!");
            write(&cfg.folder("temp").join("setup.tmp"), "t");
            fs::create_dir_all(cfg.folder("saves").join("App")).unwrap();
            write(&cfg.folder("saves").join("App/slot1.sav"), "save");
            let d = cfg.folder("documents");
            write(&d.join("report.txt"), "r");
            write(&d.join("deep/er/new.txt"), "n");
            fs::create_dir_all(d.join("Fresh/sub")).unwrap();
            write(&d.join("Fresh/sub/f.txt"), "f");
            write(&self.portable.join("tool.ini"), "i");
            write(&cfg.drive_c().join("windows/system32/app.dll"), "dll");
            Run { watched, before, keys_before, since }
        }

        /// What runner.record_run does with a run that installed a program
        /// (an Uninstall entry of its own), done here with journal's parts
        /// alone: the runner is another module.
        fn record_it(&self) -> Json {
            let cfg = &self.cfg;
            let run = self.a_run();
            let mut reg = fs::OpenOptions::new().append(true).open(cfg.prefix.join("system.reg")).unwrap();
            std::io::Write::write_all(&mut reg, concat!(
                "\n[Software\\\\App] 1\n\"a\"=\"b\"\n\n[Software\\\\App\\\\Sub] 1\n\n",
                "[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Uninstall\\\\App_is1] 1\n\"DisplayName\"=\"App 2.0\"\n",
                "\"Publisher\"=\"Makers\"\n\"DisplayVersion\"=\"2.0\"\n\"InstallLocation\"=\"C:\\\\Program Files\\\\App\"\n",
                "\"UninstallString\"=\"\\\"C:\\\\Program Files\\\\App\\\\unins000.exe\\\"\"\n").as_bytes()).unwrap();
            drop(reg);
            let target = pstr(self.portable.join("tool.exe"));
            let own_folders = vec![pstr(&self.portable)];
            let (files, folders, changed) = run_difference(cfg, &run.watched, &run.before, run.since);
            let lowered: HashSet<String> = run.keys_before.iter().map(|k| k.to_lowercase()).collect();
            let new_keys = registry::topmost(registry::all_keys(&cfg.prefix).into_iter().filter(|k| !lowered.contains(&k.to_lowercase())));
            let known = records(cfg);
            let entries = shown_entries(cfg);
            let installed: Vec<&Entry> = entries.iter().filter(|e| !lowered.contains(&e.path.to_lowercase())).collect();
            assert_eq!(installed.len(), 1);
            let entry = installed[0];
            let (program, name) = (id_for_entry(cfg, entry, &known), entry.name.clone());
            let home = install_dir(cfg, entry);
            let mine: Vec<String> = own_folders.iter().cloned().chain([home.clone()]).filter(|f| !f.is_empty()).collect();
            let both: Vec<String> = files.iter().chain(folders.iter()).cloned().collect();
            let claimed: HashSet<String> = claim(cfg, &program, &name, &both, &mine, &[]).into_iter().collect();
            let files: Vec<String> = files.into_iter().filter(|p| claimed.contains(p)).collect();
            let folders: Vec<String> = folders.into_iter().filter(|p| claimed.contains(p)).collect();
            let started = util::now_secs();
            let run = json!({
                "id": format!("{}-{}", util::strftime("%Y%m%d-%H%M%S", started), util::getpid()), "program": program,
                "file": target, "sha256": "abc", "arguments": ["/S"], "layer": "proton",
                "layerVersion": "UMU-Proton-11", "started": started, "ended": util::now_secs(), "exit": 0,
                "added": files, "folders": folders, "changed": changed, "registry": new_keys,
            });
            write_run(cfg, &run);
            let mut record = new_record(&program, &name);
            record["publisher"] = json!("P");
            record["version"] = json!("");
            record["name"] = json!(entry.name);
            record["uninstallKey"] = json!(entry.path);
            record["installDir"] = json!(home);
            record["publisher"] = json!(entry.publisher);
            record["version"] = json!(entry.version);
            record["installer"] = json!({"path": target, "sha256": "abc"});
            for folder in &own_folders {
                record["inPlace"].as_array_mut().unwrap().push(json!(folder));
            }
            record["layer"] = json!("proton");
            record["layerVersion"] = json!("UMU-Proton-11");
            merge_run(cfg, &mut record, &run);
            run
        }

        fn rel(&self, paths: &[String]) -> Vec<String> {
            let home = format!("{}/", real(&self.sb.home));
            let mut out: Vec<String> = paths.iter().map(|p| p.strip_prefix(&home).unwrap_or(p).to_string()).collect();
            out.sort();
            out
        }
    }

    fn sorted(items: &[&str]) -> Vec<String> {
        let mut v: Vec<String> = items.iter().map(|s| s.to_string()).collect();
        v.sort();
        v
    }

    #[test]
    fn test_roots() {
        let t = Journal::new();
        let kinds: BTreeMap<String, How> = roots(&t.cfg, Some(&t.portable)).into_iter().map(|r| (r.group, r.how)).collect();
        assert_eq!(kinds["programs"], How::Full);
        assert_eq!(kinds["documents"], How::Shallow);
        assert_eq!(kinds["folder"], How::Full);
        // A program in Programs, or right in Downloads, adds no folder of its own.
        assert!(!roots(&t.cfg, Some(&t.programs.join("App"))).iter().any(|r| r.group == "folder"));
        assert!(!roots(&t.cfg, Some(&t.cfg.folder("downloads"))).iter().any(|r| r.group == "folder"));
    }

    #[test]
    fn test_difference_of_a_run() {
        let t = Journal::new();
        let run = t.a_run();
        let (files, folders, changed) = run_difference(&t.cfg, &run.watched, &run.before, run.since);
        assert_eq!(t.rel(&files), sorted(&[
            "Programs/App/app.exe", "Programs/App/data/big.bin", ".local/share/windows/roaming/App/settings.ini",
            "Games/Saves/App/slot1.sav", "Documents/report.txt", "Documents/deep/er/new.txt", "Documents/Fresh/sub/f.txt",
            "Downloads/tool/tool.ini", ".local/share/omarchy-windows-like/windows/drive_c/windows/system32/app.dll"]));
        assert_eq!(t.rel(&folders), sorted(&["Programs/App", "Programs/App/data", ".local/share/windows/roaming/App",
                                             "Games/Saves/App", "Documents/Fresh", "Documents/Fresh/sub"]));
        assert_eq!(t.rel(&changed), vec![".local/share/windows/roaming/Microsoft/keep.ini".to_string()]);
        // The temporary folder is nobody's record.
        assert!(!files.iter().any(|p| p.contains("setup.tmp")));
    }

    #[test]
    fn before_is_compact_and_finds_what_was_there() {
        assert_eq!(std::mem::size_of::<Kept>(), 24);
        let t = Journal::new();
        let watched = roots(&t.cfg, Some(&t.portable));
        let before = scan_all(&t.cfg, &watched);
        assert!(!before.is_empty());
        let docs = t.cfg.folder("documents");
        let real_docs = util::realpath(&docs);
        assert!(before.contains(&docs, &real_docs.join("deep")));
        // Shallow: the first level only.
        assert!(!before.contains(&docs, &real_docs.join("deep/er")));
        assert!(!before.contains(&docs, &real_docs.join("nothing.txt")));
        let programs = t.cfg.folder("programs");
        assert!(!before.contains(&programs, &util::realpath(&programs).join("App")));
    }

    #[test]
    fn test_record_marks_and_listing() {
        let t = Journal::new();
        let cfg = &t.cfg;
        let run = t.record_it();
        assert_eq!(run["program"], "app-2-0");
        assert_eq!(run["registry"], json!(["HKLM\\Software\\App", "HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\App_is1"]));
        assert!(cfg.state.join("runs").join(format!("{}.json", s(&run, "id"))).is_file());
        let record = load(cfg, "app-2-0").unwrap();
        assert_eq!((s(&record, "name"), s(&record, "publisher"), s(&record, "version")), ("App 2.0".into(), "Makers".into(), "2.0".into()));
        assert_eq!(s(&record, "installDir"), pstr(t.programs.join("App")));
        assert_eq!(record["installer"], json!({"path": pstr(t.portable.join("tool.exe")), "sha256": "abc"}));
        assert_eq!(record["layer"], "proton");
        // Marks, where the filesystem takes them.
        let app = t.programs.join("App/app.exe");
        if mark(&app, "app-2-0") {
            assert_eq!(read_mark(&app), "app-2-0");
            assert_eq!(read_mark(&t.programs.join("App")), "app-2-0");
            assert_eq!(read_mark(&cfg.folder("documents").join("report.txt")), "app-2-0");
        }
        assert_eq!(read_mark(&t.portable.join("tool.exe")), "");

        let listed = programs(cfg);
        let row = listed.iter().find(|p| p["id"] == "app-2-0").unwrap();
        let keys: Vec<&String> = row.as_object().unwrap().keys().collect();
        assert_eq!(keys, ["id", "name", "publisher", "version", "installDir", "size", "installed", "entries", "canUninstall", "files", "environment"]);
        assert_eq!((&row["installed"], &row["canUninstall"], &row["files"]), (&json!(true), &json!(true), &json!(9)));
        assert!(row["size"].as_u64().unwrap() >= 1000);
        // The registry's other programs are listed too, without a record.
        assert!(listed.iter().any(|p| p["id"] == "7-zip-23-01-x64"));

        let found = files(cfg, Some("app-2-0"));
        let groups: Vec<&Json> = found["groups"].as_array().unwrap().iter().collect();
        let keys: Vec<String> = groups.iter().map(|g| s(g, "key")).collect();
        assert_eq!(keys, ["programs", "data", "saves", "documents", "folder", "windows"]);
        let by = |k: &str| *groups.iter().find(|g| g["key"] == k).unwrap();
        assert_eq!((&by("programs")["count"], &by("programs")["size"], &by("programs")["label"]), (&json!(2), &json!(1003), &json!("Programs")));
        assert_eq!(by("folder")["path"], json!(pstr(&t.portable)));
        let removable: Vec<bool> = groups.iter().map(|g| g["removable"].as_bool().unwrap()).collect();
        assert_eq!(removable, [true, true, false, false, true, true]);
        let item_keys: Vec<&String> = by("data")["files"][0].as_object().unwrap().keys().collect();
        assert_eq!(item_keys, ["path", "size"]);
        assert_eq!(found["registry"], run["registry"]);
        let everything = files(cfg, None);
        assert_eq!(everything["groups"][0]["files"][0]["program"], "app-2-0");
        assert_eq!(files(cfg, Some("nothing")), json!({"groups": [], "registry": []}));

        assert_eq!(origin(cfg, &app), Some(json!({"program": "app-2-0", "name": "App 2.0", "installed": true})));
        assert_eq!(origin(cfg, &t.portable.join("tool.exe")), None);
        // A later run from the program's folder is the same program's.
        assert_eq!(program_for_file(cfg, &app, None, None), ("app-2-0".to_string(), "App 2.0".to_string()));
        assert!(program_for_file(cfg, &cfg.drive_c().join("Program Files/7-Zip/7zFM.exe"), None, None).0.starts_with("7zfm-"));
    }

    #[test]
    fn test_undo_leaves_folders_as_they_were_and_the_users_files_alone() {
        let t = Journal::new();
        let cfg = &t.cfg;
        t.record_it();
        let record = load(cfg, "app-2-0").unwrap();
        let removed = remove_recorded(cfg, &record, false, None);
        assert_eq!(removed, json!({"files": 5, "folders": 3, "registry": 3}));
        assert!(!t.programs.join("App").exists());
        assert!(!cfg.roaming().join("App").exists());
        assert!(!t.portable.join("tool.ini").exists());
        assert!(!cfg.drive_c().join("windows/system32/app.dll").exists());
        // Saves and documents are the user's: listed, never removed.
        assert!(cfg.folder("saves").join("App/slot1.sav").is_file());
        assert!(cfg.folder("documents").join("report.txt").is_file());
        assert!(cfg.folder("documents").join("Fresh/sub/f.txt").is_file());
        assert!(t.portable.join("tool.exe").is_file());
        let keys = registry::keys(&cfg.prefix.join("system.reg"));
        assert!(!keys.iter().any(|k| k.split('\\').any(|p| p == "App") || k.contains("App_is1")));
        assert!(keys.contains("Software\\7-Zip"));
        assert!(load(cfg, "app-2-0").is_none());
    }

    #[test]
    fn test_leftovers_keep_what_stands_beside_a_program_run_in_place() {
        let t = Journal::new();
        t.record_it();
        let record = load(&t.cfg, "app-2-0").unwrap();
        remove_recorded(&t.cfg, &record, true, None);
        assert!(t.portable.join("tool.ini").is_file());
        assert!(!t.programs.join("App").exists());
    }

    #[test]
    fn test_another_programs_files_are_not_claimed() {
        let t = Journal::new();
        let cfg = &t.cfg;
        let (mine, theirs, shared) = (t.programs.join("Mine/a.txt"), t.programs.join("Other Thing/b.txt"), cfg.roaming().join("c.txt"));
        for path in [&mine, &theirs, &shared] {
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            write(path, "x");
        }
        let others = [json!({"pid": 1, "name": "Other Thing", "folders": []})];
        let claimed = claim(cfg, "mine", "Mine", &[pstr(&mine), pstr(&theirs), pstr(&shared)], &[], &others);
        assert_eq!(claimed, [pstr(&mine), pstr(&shared)]);
        if mark(&shared, "somebody") {
            assert!(claim(cfg, "mine", "Mine", &[pstr(&shared)], &[], &[]).is_empty());
        }
    }

    // LeftoversTest
    #[test]
    fn test_groups_to_tick_and_removing_some() {
        let t = Journal::new();
        let cfg = &t.cfg;
        t.record_it();
        let mut record = load(cfg, "app-2-0").unwrap();
        let listed = leftovers(cfg, &record);
        let keys: Vec<String> = listed.iter().map(|g| s(g, "key")).collect();
        assert_eq!(keys, ["programs", "data", "saves", "documents", "folder", "windows", "registry"]);
        let removable: Vec<(String, bool)> = listed.iter().map(|g| (s(g, "key"), g["removable"].as_bool().unwrap())).collect();
        let want: Vec<(String, bool)> = [("programs", true), ("data", true), ("saves", false), ("documents", false), ("folder", false),
                                         ("windows", true), ("registry", true)].iter().map(|(k, r)| (k.to_string(), *r)).collect();
        assert_eq!(removable, want);
        let data = listed.iter().find(|g| g["key"] == "data").unwrap();
        let data_keys: Vec<&String> = data.as_object().unwrap().keys().collect();
        assert_eq!(data_keys, ["key", "label", "path", "count", "size", "removable", "files"]);
        assert_eq!(listed.iter().find(|g| g["key"] == "registry").unwrap()["count"], 2);
        // Only what is named goes, and never what isn't removable.
        let names = |k: &[&str]| k.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        let removed = remove_groups(cfg, &mut record, &names(&["data", "documents", "saves", "folder"]), None);
        assert_eq!((&removed["files"], &removed["forgotten"]), (&json!(1), &json!(false)));
        assert!(!cfg.roaming().join("App").exists());
        assert!(t.programs.join("App/app.exe").is_file());
        assert!(cfg.folder("documents").join("report.txt").is_file());
        assert!(t.portable.join("tool.ini").is_file());
        let mut record = load(cfg, "app-2-0").unwrap();
        assert!(!leftovers(cfg, &record).iter().any(|g| g["key"] == "data"));
        let removed = remove_groups(cfg, &mut record, &names(&["programs", "windows", "registry"]), None);
        assert_eq!((&removed["files"], &removed["registry"], &removed["forgotten"]), (&json!(3), &json!(3), &json!(true)));
        assert!(!t.programs.join("App").exists());
        assert!(load(cfg, "app-2-0").is_none());
        assert!(cfg.folder("saves").join("App/slot1.sav").is_file());
    }

    /// A separate environment as runner.create_environment makes one, with
    /// Notepad++ installed in it.
    pub(crate) fn make_environment(cfg: &Config, name: &str) -> Config {
        let mut separate = cfg.for_environment(name);
        separate.set_environment(&[("layer", json!("proton")), ("version", json!("latest")), ("customPath", json!("")),
                                   ("created", json!(util::now_secs()))]).unwrap();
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

    // EnvironmentTest
    #[test]
    fn test_its_programs_carry_its_name() {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        let separate = make_environment(&cfg, "npp");
        prefix::ensure_links(&separate).unwrap();
        let rows = programs(&separate);
        let mine: Vec<(String, String)> =
            rows.iter().filter(|p| s(p, "name").contains("Notepad")).map(|p| (s(p, "id"), s(p, "environment"))).collect();
        assert_eq!(mine, [("notepad-23-01-x64@npp".to_string(), "npp".to_string())]);
        let exe = separate.drive_c().join("Program Files/Notepad++/notepad++.exe");
        assert_eq!(program_for_file(&separate, &exe, None, None).0, "notepad-23-01-x64@npp");
        assert!(program_for_file(&separate, &sb.home.join("x/tool.exe"), None, None).0.ends_with("@npp"));
        assert_eq!(environment_of("notepad-23-01-x64@npp"), "npp");
        assert_eq!(environment_of("7-zip"), "");
        // The same program in the shared Windows is another window to Proton.
        fake_prefix(&cfg);
        prefix::ensure_links(&cfg).unwrap();
        let shared = cfg.folder("programs").join("Notepad++");
        fs::create_dir(&shared).unwrap();
        fs::write(shared.join("notepad++.exe"), b"MZ").unwrap();
        assert_ne!(crate::shortcuts::program_number(&separate, &exe, None),
                   crate::shortcuts::program_number(&cfg, &shared.join("notepad++.exe"), None));
    }
}
