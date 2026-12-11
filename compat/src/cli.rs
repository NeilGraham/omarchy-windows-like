//! omarchy-windows-like run ... and omarchy-windows-like compat ...: the
//! commands Settings, This PC and Files call. Every --json form prints one JSON
//! value on stdout and nothing else.
use std::backtrace::Backtrace;
use std::cell::RefCell;
use std::fs;
use std::io::Write;
use std::panic::{self, AssertUnwindSafe};
use std::path::{Path, PathBuf};

use crate::config::{Config, USER_DIRS};
use crate::layers::{self, System};
use crate::runner::{self, RunOptions};
use crate::util::{self, json, py_str, s, truthy, Error, Json, Obj, Result};
use crate::refused;
use crate::{associate, dxc, journal, pe, prefix, shortcuts, steam, versions, vulkan};

pub const USAGE: &str = "Usage: omarchy-windows-like run [--no-confirm] [--program <id>] <file> [arguments...]
       omarchy-windows-like run --tool <winecfg|regedit|control|uninstaller|taskmgr|explorer|winetricks|cmd> [arguments...]
       omarchy-windows-like run --separate[=<name>] <installer> [arguments...]   into a Windows of its own
       omarchy-windows-like run --environment <name> <file> | --tool <tool>      in that one
       omarchy-windows-like compat <command>

  run options: --here        in the folder you are in, not the program's own
               --console     in a console window (under Proton, the only way to type to a program)
               --steam       through Steam, for a file in a Steam game's folder
               --in-place    here, even when it is in a Steam game's folder

  status [--json]            Whether Windows programs can run, with what, and where things are
  layers [--json]            The compatibility layers and whether each is available
  versions [--json] [--refresh] [--installed]
                             Versions of the layers, here and downloadable
  versions download <name>   Download a Proton-GE or UMU-Proton release
  versions remove <name>     Remove a downloaded one
  install [--layer <id>] [--no-extras]
                             Install the packages a layer needs (omarchy pkg add)
  programs [--json]          Installed Windows programs
  files [<id>] [--json]      What a program created, by folder (all programs without an id)
  origin <path> [--json]     Which program created a file
  info <file> [--json]       What a Windows file says about itself
  uninstall <id> [--leftovers] [--silent]
                             Run a program's uninstaller, then remove what it left
  leftovers <id> [--json]    What is still recorded for a program, by group
  leftovers <id> remove --groups <key,key,...>
                             Remove exactly those groups of it
  undo <id>                  Take an install back from its record
  sync                       Bring Start's entries in line with the Start Menu shortcuts
  snapshots [--json]         Snapshots of the Windows system
  snapshot [label]           Take one
  restore <id>               Go back to one
  folders move <key> <path>  Move programs, data, saves or temp and relink it
  kill                       Close every Windows program
  reset --yes                A new Windows system (programs' folders and your files stay)
  associate on|off           Open .exe, .msi and .lnk files from Files
  associate clean            Remove entries Wine made that open files past the runner
  own <id> on|off            Give a program a Windows of its own (a copy of the shared one,
                             with the same files, settings and saves), or take it back
  open-with <id> [on|links|off]
                             Offer a program for the files it opens (links: and its links);
                             what opens them now stays the default
  shader-compiler [--json]   Whether DirectX 12 programs get Microsoft's dxcompiler.dll and dxil.dll
  shader-compiler on|off|update
                             Put them in every Windows (downloading them once) or take them out,
                             or get the latest release
  dxvk [--json]              Whether the Wine layers draw Direct3D through DXVK and VKD3D-Proton
  dxvk on|off|update         The same for them (Proton layers bring their own)
  environments [--json]      The separate Windows environments
  environment set <name> layer <id> | version <v>
  environment remove <name> --yes
                             Remove one: its Windows, its programs' records and entries

sync, snapshots, snapshot, restore, reset, kill and shader-compiler take
--environment <name> for a separate environment; kill, sync and
shader-compiler without it cover them all.
";

fn usage_to_stderr() {
    eprint!("{USAGE}");
}

/// Prints one JSON value on stdout.
pub fn out(value: &Json) {
    util::out(value)
}

/// Takes a flag out of the arguments: whether it was there.
pub fn flag(args: &mut Vec<String>, name: &str) -> bool {
    if let Some(i) = args.iter().position(|a| a == name) {
        args.remove(i);
        return true;
    }
    false
}

/// Takes an option and its value out of the arguments.
pub fn option(args: &mut Vec<String>, name: &str) -> Result<Option<String>> {
    if let Some(i) = args.iter().position(|a| a == name) {
        if i + 1 >= args.len() {
            return Err(refused!("{name} needs a value."));
        }
        let value = args[i + 1].clone();
        args.drain(i..i + 2);
        return Ok(Some(value));
    }
    Ok(None)
}

/// A size as people read it: 512 B, 3 KB, 1.5 MB, 2.0 GB.
pub fn human(size: f64) -> String {
    let mut size = size;
    for unit in ["B", "KB", "MB", "GB"] {
        if size < 1024.0 || unit == "GB" {
            return if unit == "B" || unit == "KB" { format!("{size:.0} {unit}") } else { format!("{size:.1} {unit}") };
        }
        size /= 1024.0;
    }
    unreachable!("GB ends the loop")
}

fn human_of(value: &Json, key: &str) -> String {
    human(util::num(value, key))
}

/// Text of a value as an f-string shows it.
fn text(value: &Json, key: &str) -> String {
    value.get(key).map(py_str).unwrap_or_else(|| "None".into())
}

fn pad(text: &str, width: usize) -> String {
    format!("{text:<width$}")
}

fn obj(value: &mut Json) -> &mut Obj {
    value.as_object_mut().expect("a JSON object")
}

/// A separate Windows named: only those that were.
fn named(where_: &Option<String>) -> bool {
    where_.as_deref().is_some_and(|w| !w.is_empty())
}

/// The Windows a command covers: the one named, or every one there is.
fn covered(cfg: &Config, where_: &Option<String>, existing: bool) -> Vec<Config> {
    if named(where_) {
        vec![cfg.clone()]
    } else {
        cfg.everywhere().into_iter().filter(|each| !existing || prefix::exists(each)).collect()
    }
}

pub fn status(cfg: &Config) -> Json {
    let system = layers::real_system();
    let resolved = layers::resolve(cfg, None, None, system);
    let mark = prefix::marker(cfg);
    // What the folders weigh is the slow part: measured beside the rest.
    let measured: Vec<PathBuf> = ["programs", "data", "saves", "temp"].iter().map(|k| cfg.folder(k)).chain([cfg.prefix.clone()]).collect();
    let sizing = std::thread::spawn(move || prefix::sizes_of(&measured));
    let optional: Vec<&str> = layers::EXTRAS.iter().copied().filter(|p| !system.has_package(p)).collect();
    let mut running = Vec::new();
    for each in cfg.everywhere() {
        if prefix::exists(&each) {
            for p in prefix::processes(&each, false) {
                running.push(json!({"pid": p.pid, "exe": p.exe, "environment": each.environment}));
            }
        }
    }
    let (supported, why) = layers::wayland_support(cfg, &resolved);
    let live = if prefix::server_alive(cfg) { prefix::live_build(cfg) } else { None };
    let scale = prefix::display_scale(cfg);
    let sizes = sizing.join().unwrap_or_default();
    let mut folders = Obj::new();
    for (i, key) in ["programs", "data", "saves", "temp"].iter().enumerate() {
        let path = cfg.folder(key);
        folders.insert(
            key.to_string(),
            json!({"path": util::pstr(&path), "size": sizes.get(i).copied().unwrap_or(0), "exists": path.is_dir()}),
        );
    }
    for key in USER_DIRS {
        // The user's own folders: where they are, not what they weigh.
        let path = cfg.folder(key);
        folders.insert(key.into(), json!({"path": util::pstr(&path), "size": 0, "exists": path.is_dir()}));
    }
    let exists = prefix::exists(cfg);
    let enabled = cfg.flag("enabled", true);
    // The build open programs have, which a newer one waits for.
    let running_under = match &live {
        Some(live) if !live.root.is_empty() => live.name.clone(),
        Some(live) => {
            let name = s(&mark, "name");
            if name.is_empty() { live.name.clone() } else { name }
        }
        None => String::new(),
    };
    json!({
        "ready": enabled && resolved.available(),
        "enabled": enabled,
        "layer": resolved.layer,
        "version": py_str(&cfg.get("version", json!("latest"))),
        "resolved": resolved.as_json(),
        "reason": resolved.reason,
        "missing": resolved.missing,
        "optional": optional,
        "prefix": {"path": util::pstr(&cfg.prefix), "exists": exists,
                   "size": if exists { sizes.get(4).copied().unwrap_or(0) } else { 0 },
                   "layer": mark.get("layer").cloned().unwrap_or(json!("")),
                   "version": mark.get("name").cloned().unwrap_or(json!(""))},
        "folders": folders,
        "running": running,
        "runningUnder": running_under,
        "handlesFiles": associate::handles_files(cfg),
        "strayEntries": associate::stray_entries(cfg),
        "scale": scale,
        "wayland": {"supported": supported, "reason": why},
        "shaderCompiler": dxc::status(cfg),
        "directxVulkan": vulkan::status(cfg),
    })
}

/// [{name, path, size, layer, version, programs, running}] for each
/// separate Windows.
pub fn environments(cfg: &Config) -> Vec<Json> {
    let mut listed = Vec::new();
    for each in cfg.everywhere().into_iter().skip(1) {
        let programs: Vec<Json> = if !each.of.is_empty() {
            vec![json!(each.of)]
        } else if prefix::exists(&each) {
            journal::programs(&each).iter().map(|p| p.get("id").cloned().unwrap_or(Json::Null)).collect()
        } else {
            Vec::new()
        };
        listed.push(json!({
            "name": each.environment, "of": each.of, "path": util::pstr(&each.prefix),
            "size": if each.prefix.is_dir() { prefix::size_of(&each.prefix) } else { 0 },
            "layer": each.get("layer", json!("proton")), "version": py_str(&each.get("version", json!("latest"))),
            "programs": programs,
            "running": runner::in_use(&each),
        }));
    }
    listed
}

/// The configuration of the Windows a program is in: its id says.
pub fn owner(cfg: &Config, program: &str) -> Result<Config> {
    let name = journal::environment_of(program);
    if !name.is_empty() && !cfg.environment_names().contains(&name) {
        return Err(refused!("There is no program {program}."));
    }
    Ok(if name.is_empty() { cfg.clone() } else { cfg.for_environment(&name) })
}

/// Whose a file is, in whichever Windows the program is.
pub fn origin(cfg: &Config, path: &str) -> Option<Json> {
    for each in cfg.everywhere() {
        if let Some(found) = journal::origin(&each, Path::new(path)) {
            if truthy(&found) && journal::environment_of(&s(&found, "program")) == each.environment {
                return Some(found);
            }
        }
    }
    None
}

/// (the packages a layer still needs, the command that brings them).
pub fn install_plan(cfg: &Config, layer: &str, system: &dyn System, extras: bool) -> (Vec<String>, Vec<String>) {
    let custom = if layer == "custom" { Some(layers::resolve(cfg, Some(layer), None, system).kind) } else { None };
    let mut wanted = layers::missing_packages(layer, system, custom.as_deref());
    if extras {
        wanted.extend(layers::EXTRAS.iter().filter(|p| !system.has_package(p)).map(|p| p.to_string()));
    }
    let mut command: Vec<String> = if system.which("omarchy").is_some() {
        ["omarchy", "pkg", "add"].iter().map(|s| s.to_string()).collect()
    } else {
        ["sudo", "pacman", "-S", "--needed"].iter().map(|s| s.to_string()).collect()
    };
    if !replaced_wine(layer, &wanted, system).is_empty() {
        // wine and wine-staging can't both be installed, and omarchy pkg add
        // (pacman --noconfirm) answers "Remove wine?" with no. Asking for the
        // layer is the yes: --ask 4 gives that one answer.
        command = ["sudo", "pacman", "-S", "--needed", "--noconfirm", "--ask", "4"].iter().map(|s| s.to_string()).collect();
    }
    command.extend(wanted.iter().cloned());
    if wanted.is_empty() {
        command.clear();
    }
    (wanted, command)
}

/// The Wine package that installing this layer's takes the place of.
pub fn replaced_wine(layer: &str, wanted: &[String], system: &dyn System) -> String {
    let other = match layer {
        "wine" => "wine-staging",
        "wine-staging" => "wine",
        _ => return String::new(),
    };
    if wanted.iter().any(|w| w == layer) && system.has_package(other) { other.to_string() } else { String::new() }
}

pub fn snapshot_json(meta: &Json) -> Json {
    let mut shown = meta.clone();
    let date = meta.get("date").cloned().unwrap_or(json!(0));
    let secs = date.as_f64().unwrap_or(0.0).floor() as i64;
    let map = obj(&mut shown);
    map.insert("time".into(), date);
    map.insert("date".into(), json!(util::strftime("%Y-%m-%dT%H:%M:%S", secs)));
    shown
}

fn need_quiet(cfg: &Config, doing: &str) -> Result<()> {
    if runner::in_use(cfg) {
        return Err(refused!(
            "Windows programs are running. Close them before {doing} (omarchy-windows-like compat kill closes them all)."
        ));
    }
    Ok(())
}

fn absolute(path: PathBuf) -> PathBuf {
    if path.is_absolute() { path } else { util::cwd().join(path) }
}

pub fn move_folder(cfg: &mut Config, key: &str, target: &str) -> Result<()> {
    if !["programs", "data", "saves", "temp"].contains(&key) {
        return Err(refused!("The folders that can be moved are: programs, data, saves, temp."));
    }
    need_quiet(cfg, "moving a folder")?;
    let new = absolute(cfg.path_str(target).unwrap_or_else(|| cfg.home.clone()));
    let old = cfg.folder(key);
    if util::real(&new) == util::real(&old) {
        return Ok(());
    }
    if util::real(&new).starts_with(&format!("{}/", util::real(&old))) {
        return Err(refused!("A folder cannot be moved into itself."));
    }
    if new.exists() && !new.is_dir() {
        return Err(refused!("{} is a file.", new.display()));
    }
    if old.is_dir() {
        if let Some(parent) = new.parent() {
            fs::create_dir_all(parent)?;
        }
        if new.is_dir() && fs::read_dir(&new)?.next().is_some() {
            prefix::merge_into(&old, &new, key == "saves")?;
        } else {
            if new.is_dir() {
                fs::remove_dir(&new)?;
            }
            util::move_path(&old, &new)?;
        }
    } else {
        fs::create_dir_all(&new)?;
    }
    let home = util::pstr(&cfg.home);
    let new_text = util::pstr(&new);
    let shown = match new_text.strip_prefix(&format!("{home}/")) {
        Some(rest) => format!("~/{rest}"),
        None => new_text.clone(),
    };
    cfg.set_setting(&format!("compatibility.folders.{key}"), json!(shown))?;
    // The records name files by where they are.
    let old_s = if old.exists() { util::real(&old) } else { util::pstr(&old) };
    let new_s = util::real(&new);
    let moved = |path: &str| -> String {
        if path == old_s || path.starts_with(&format!("{old_s}/")) {
            format!("{new_s}{}", &path[old_s.len()..])
        } else {
            path.to_string()
        }
    };
    for mut record in journal::records(cfg) {
        for field in ["files", "folders", "changed", "inPlace"] {
            let paths: Vec<Json> = util::strings(&record, field).iter().map(|p| json!(moved(p))).collect();
            obj(&mut record).insert(field.into(), Json::Array(paths));
        }
        for field in ["installDir", "exe"] {
            let path = record.get(field).map(py_str).unwrap_or_default();
            obj(&mut record).insert(field.into(), json!(moved(&path)));
        }
        journal::save(cfg, &record);
    }
    if prefix::exists(cfg) {
        prefix::ensure_links(cfg)?;
        shortcuts::sync(cfg, &layers::resolve(cfg, None, None, layers::real_system()));
    }
    Ok(())
}

fn install(cfg: &Config, args: &mut Vec<String>) -> Result<i32> {
    let layer = match option(args, "--layer")? {
        Some(layer) if !layer.is_empty() => layer,
        _ => py_str(&cfg.get("layer", json!("proton"))),
    };
    if !layers::layer_ids().contains(&layer.as_str()) {
        return Err(refused!("There is no compatibility layer called {layer}."));
    }
    let system = layers::real_system();
    let extras = !flag(args, "--no-extras");
    let (wanted, command) = install_plan(cfg, &layer, system, extras);
    if wanted.is_empty() {
        println!("Everything needed is installed.");
        return Ok(0);
    }
    println!("Installing: {}", wanted.join(" "));
    let replaced = replaced_wine(&layer, &wanted, system);
    if !replaced.is_empty() {
        println!("{layer} takes the place of {replaced}: the two can't be installed together.");
    }
    let _ = std::io::stdout().flush();
    let status = std::process::Command::new(&command[0]).args(&command[1..]).status()?;
    Ok(util::exit_code(status))
}

/// A download's failure, said as a refusal; the runner's own refusals and
/// what nobody foresaw pass as they are.
fn download_failed(error: Error, what: &str) -> Error {
    match error {
        Error::Os(m) | Error::Lookup(m) | Error::Permission(m) => refused!("{what} could not be downloaded: {m}"),
        other => other,
    }
}

/// compat shader-compiler: on downloads the release the first time, update
/// gets the latest; on, off and update bring every Windows (or the one named)
/// in line at once rather than at its next run.
fn shader_compiler(cfg: &mut Config, args: &[String], where_: &Option<String>, as_json: bool) -> Result<i32> {
    let choice = args.first().map(String::as_str).unwrap_or("");
    if !["", "on", "off", "update"].contains(&choice) || args.len() > 1 {
        return Err(refused!("Usage: compat shader-compiler [on|off|update]"));
    }
    if (choice == "on" || choice == "off") && dxc::enabled(cfg) != (choice == "on") {
        cfg.set_setting("compatibility.shaderCompiler", json!(choice == "on"))?;
    }
    if choice == "update" || (choice == "on" && dxc::installed(cfg).is_none()) {
        let have = dxc::download(cfg, &util::fetch, &runner::say)
            .map_err(|e| download_failed(e, "The DirectX shader compiler"))?;
        if choice == "update" {
            let name = have.as_ref().map(|h| text(h, "name")).unwrap_or_else(|| "None".into());
            runner::say(&format!("{name} is the latest."));
        }
    }
    let every = covered(cfg, where_, true);
    for each in &every {
        if (choice == "on" || choice == "update") && dxc::enabled(each) {
            dxc::link(each);
        } else if choice == "off" {
            dxc::withdraw(each);
        }
    }
    let mut status = dxc::status(cfg);
    let windows: Vec<Json> =
        every.iter().map(|each| json!({"environment": each.environment, "linked": dxc::linked(each)})).collect();
    obj(&mut status).insert("windows".into(), Json::Array(windows));
    if as_json {
        out(&status);
        return Ok(0);
    }
    let version = s(&status, "version");
    let enabled = status.get("enabled").map(truthy).unwrap_or(false);
    println!(
        "shader compiler: {}{}{}",
        if enabled { "on" } else { "off" },
        if version.is_empty() { ", not downloaded yet".to_string() } else { format!(", {version}") },
        if version.is_empty() { String::new() } else { format!(" ({})", text(&status, "folder")) }
    );
    if truthy(status.get("error").unwrap_or(&Json::Null)) {
        println!("last download:   {}", text(&status, "error"));
    }
    for each in status["windows"].as_array().cloned().unwrap_or_default() {
        let mut places: Vec<String> =
            util::strings(&each, "linked").iter().map(|p| util::file_name(util::dirname(p))).collect();
        places.sort();
        places.dedup();
        let label = format!("{}:", util::text_of(each.get("environment")).as_str().pipe_or("Windows"));
        println!("{}{}", pad(&label, 17), if places.is_empty() { "not in it".to_string() } else { places.join(", ") });
    }
    Ok(0)
}

/// "" or the text, as Python's "text or fallback".
trait OrElse {
    fn pipe_or(&self, fallback: &str) -> String;
}

impl OrElse for str {
    fn pipe_or(&self, fallback: &str) -> String {
        if self.is_empty() { fallback.to_string() } else { self.to_string() }
    }
}

/// compat open-with: which files a program could open, and offering it.
fn open_with(cfg: &Config, args: &[String], as_json: bool) -> Result<i32> {
    let rest: Vec<&str> = args.iter().skip(1).map(String::as_str).collect();
    if args.is_empty() || args.len() > 2 || !matches!(rest.as_slice(), [] | ["on"] | ["links"] | ["off"]) {
        return Err(refused!("Usage: compat open-with <program> [on|links|off]"));
    }
    let program = &args[0];
    let mut cfg = owner(cfg, program)?;
    let mine: Vec<shortcuts::Shortcut> = shortcuts::find_shortcuts(&cfg)
        .into_iter()
        .filter(|sc| journal::program_for_file(&cfg, Path::new(&sc.target), None, None).0 == *program)
        .collect();
    if mine.is_empty() {
        return Err(refused!("{program} has no entry in Start to open files with."));
    }
    let choice = args.get(1).map(String::as_str).unwrap_or("");
    let mut types: Vec<String> =
        mine.iter().flat_map(|sc| shortcuts::file_types(&cfg, Path::new(&sc.target), true)).collect();
    types.sort();
    types.dedup();
    if !choice.is_empty() {
        if choice != "off" {
            let kept: Vec<String> =
                types.iter().filter(|t| choice == "links" || !t.starts_with("x-scheme-handler/")).cloned().collect();
            associate::keep_defaults(&cfg, &kept);
        }
        let value = if choice == "off" { Json::Null } else { json!(choice) };
        cfg.for_environment("").set_program(program, &[("openFiles", value)])?;
        cfg.reload();
        shortcuts::sync(&cfg, &layers::resolve(&cfg, None, None, layers::real_system()));
    }
    let now = match cfg.program_extras(program).get("openFiles") {
        Some(v) if truthy(v) => v.clone(),
        _ => json!("off"),
    };
    if as_json {
        out(&json!({"program": program, "offered": now, "types": types}));
    } else {
        println!("offered: {}", py_str(&now));
        for kind in &types {
            println!("  {kind}");
        }
    }
    Ok(0)
}

/// compat dxvk: DXVK and VKD3D-Proton for the Wine layers (vulkan.rs); on,
/// off and update bring every Windows under a Wine layer in line at once.
fn dxvk(cfg: &mut Config, args: &[String], where_: &Option<String>, as_json: bool) -> Result<i32> {
    let choice = args.first().map(String::as_str).unwrap_or("");
    if !["", "on", "off", "update"].contains(&choice) || args.len() > 1 {
        return Err(refused!("Usage: compat dxvk [on|off|update]"));
    }
    if (choice == "on" || choice == "off") && vulkan::enabled(cfg) != (choice == "on") {
        cfg.set_setting("compatibility.directxVulkan", json!(choice == "on"))?;
    }
    if choice == "update" || (choice == "on" && !vulkan::complete(cfg)) {
        let done = vulkan::download(cfg, &util::fetch, &runner::say)
            .map_err(|e| download_failed(e, "DXVK and VKD3D-Proton"))?;
        if choice == "update" {
            let said: Vec<String> = done.iter().map(|(k, v)| format!("{} {v}", vulkan::label(k))).collect();
            runner::say(&format!("The latest: {}.", said.join(", ")));
        }
    }
    let system = layers::real_system();
    let every = covered(cfg, where_, true);
    for each in &every {
        let wine = layers::resolve(each, None, None, system).kind == "wine";
        if (choice == "on" || choice == "update") && vulkan::enabled(each) && wine {
            vulkan::link(each);
        } else if choice == "off" {
            vulkan::withdraw(each);
        }
    }
    let mut status = vulkan::status(cfg);
    let windows: Vec<Json> = every
        .iter()
        .map(|each| {
            json!({"environment": each.environment, "kind": layers::resolve(each, None, None, system).kind,
                   "linked": vulkan::linked(each)})
        })
        .collect();
    obj(&mut status).insert("windows".into(), Json::Array(windows));
    if as_json {
        out(&status);
        return Ok(0);
    }
    let versions: Vec<String> = match status.get("versions") {
        Some(Json::Object(map)) => {
            map.iter().filter(|(_, v)| truthy(v)).map(|(k, v)| format!("{} {}", vulkan::label(k), py_str(v))).collect()
        }
        _ => Vec::new(),
    };
    let enabled = status.get("enabled").map(truthy).unwrap_or(false);
    println!(
        "dxvk:            {}{}",
        if enabled { "on" } else { "off" },
        if versions.is_empty() { ", not downloaded yet".to_string() } else { format!(", {}", versions.join(", ")) }
    );
    if truthy(status.get("error").unwrap_or(&Json::Null)) {
        println!("last download:   {}", text(&status, "error"));
    }
    for each in status["windows"].as_array().cloned().unwrap_or_default() {
        let linked = util::strings(&each, "linked");
        let shown = if s(&each, "kind") == "proton" {
            "Proton brings its own".to_string()
        } else if !linked.is_empty() {
            format!("{} DLLs linked", linked.len())
        } else {
            "not in it".to_string()
        };
        let label = format!("{}:", util::text_of(each.get("environment")).as_str().pipe_or("Windows"));
        println!("{}{shown}", pad(&label, 17));
    }
    Ok(0)
}

/// e[:-8]: a desktop file's name without .desktop.
fn without_desktop(name: &str) -> String {
    let chars: Vec<char> = name.chars().collect();
    chars[..chars.len().saturating_sub(8)].iter().collect()
}

pub fn compat(cfg: &Config, args: &[String]) -> Result<i32> {
    if args.is_empty() || ["-h", "--help", "help"].contains(&args[0].as_str()) {
        print!("{USAGE}");
        return Ok(if args.is_empty() { 2 } else { 0 });
    }
    let system = layers::real_system();
    let command = args[0].as_str();
    let mut args: Vec<String> = args[1..].to_vec();
    let as_json = flag(&mut args, "--json");
    let where_ = option(&mut args, "--environment")?;
    let mut cfg = cfg.clone();
    if let Some(name) = &where_ {
        if !cfg.environment_names().contains(name) {
            return Err(refused!("There is no environment called {name}."));
        }
        cfg = cfg.for_environment(name);
    }
    if ["files", "uninstall", "undo", "leftovers"].contains(&command) && !args.is_empty() {
        cfg = owner(&cfg, &args[0])?;
    }

    match command {
        "status" => {
            let st = status(&cfg);
            if as_json {
                out(&st);
            } else {
                let resolved_name = s(&st["resolved"], "name");
                println!("layer:    {} ({})", text(&st, "layer"), resolved_name.as_str().pipe_or("not here yet"));
                let missing = util::strings(&st, "missing").join(", ");
                let reason = s(&st, "reason");
                println!(
                    "ready:    {}",
                    if truthy(&st["ready"]) {
                        "yes".to_string()
                    } else {
                        format!("no: {}", if reason.is_empty() { format!("needs {missing}") } else { reason })
                    }
                );
                let p = &st["prefix"];
                println!(
                    "windows:  {}{}",
                    text(p, "path"),
                    if truthy(&p["exists"]) { format!(" ({})", human_of(p, "size")) } else { " (made on first use)".into() }
                );
                for key in ["programs", "data", "saves", "temp"] {
                    println!("{}{}", pad(&format!("{key}:"), 10), text(&st["folders"][key], "path"));
                }
                println!(
                    "files:    {}",
                    if truthy(&st["handlesFiles"]) { "opened from Files" } else { "not opened from Files" }
                );
                let shaders = &st["shaderCompiler"];
                let version = s(shaders, "version");
                let said = if !truthy(&shaders["enabled"]) {
                    "no shader compiler".to_string()
                } else if version.is_empty() {
                    "shader compiler downloaded at the next run".to_string()
                } else {
                    format!(
                        "shader compiler {version}{}",
                        if truthy(&shaders["linked"]) { "" } else { ", put in at the next run" }
                    )
                };
                println!("dx12:     {said}");
                let names: Vec<String> = st["running"]
                    .as_array()
                    .map(|a| a.iter().map(|p| s(p, "exe").rsplit('\\').next().unwrap_or("").to_string()).collect())
                    .unwrap_or_default();
                let under = s(&st, "runningUnder");
                println!(
                    "running:  {}{}",
                    names.join(", ").as_str().pipe_or("nothing"),
                    if under.is_empty() { String::new() } else { format!(" (under {under})") }
                );
            }
        }
        "layers" => {
            let listed = layers::describe(&cfg, system);
            if as_json {
                out(&Json::Array(listed));
            } else {
                for l in &listed {
                    let state = if truthy(&l["available"]) { "available".to_string() } else { text(l, "reason") };
                    println!("{}{}{state}", pad(&text(l, "id"), 14), pad(&text(l, "label"), 26));
                }
            }
        }
        "versions" => {
            if args.first().map(String::as_str) == Some("download") {
                if args.len() != 2 {
                    return Err(refused!("Which version? For example: compat versions download GE-Proton"));
                }
                versions::download(&cfg, &args[1], &versions::fetch, &|said: &str| eprintln!("{said}"))?;
            } else if args.first().map(String::as_str) == Some("remove") {
                if args.len() != 2 {
                    return Err(refused!("Which version?"));
                }
                versions::remove(&cfg, &args[1], system)?;
            } else {
                let online = !flag(&mut args, "--installed");
                let refresh = flag(&mut args, "--refresh");
                let listed = versions::listing(&cfg, system, online, refresh, &versions::fetch);
                if as_json {
                    out(&Json::Array(listed));
                } else {
                    for v in &listed {
                        let state = if truthy(&v["current"]) {
                            "in use".to_string()
                        } else if truthy(&v["installed"]) {
                            human_of(v, "size")
                        } else {
                            "not downloaded".to_string()
                        };
                        println!("{}{}{state}", pad(&text(v, "layer"), 14), pad(&text(v, "name"), 34));
                    }
                }
            }
        }
        "install" => return install(&cfg, &mut args),
        "programs" => {
            let mut listed: Vec<Json> = Vec::new();
            for each in cfg.everywhere() {
                if (each.of.is_empty() && prefix::exists(&each)) || each.environment.is_empty() {
                    listed.extend(journal::programs(&each));
                }
            }
            listed.sort_by_key(|p| util::lower(&text(p, "name")));
            if as_json {
                // Desktop ids, as Start and the taskbar know entries: without .desktop.
                let shown: Vec<Json> = listed
                    .into_iter()
                    .map(|mut p| {
                        let entries: Vec<Json> =
                            util::strings(&p, "entries").iter().map(|e| json!(without_desktop(e))).collect();
                        obj(&mut p).insert("entries".into(), Json::Array(entries));
                        p
                    })
                    .collect();
                out(&Json::Array(shown));
            } else {
                for p in &listed {
                    println!(
                        "{}{}{:>10}{}",
                        pad(&text(p, "id"), 28),
                        pad(&text(p, "name"), 34),
                        human_of(p, "size"),
                        if truthy(&p["installed"]) { "" } else { "  (uninstalled)" }
                    );
                }
            }
        }
        "files" => {
            let listed = if let Some(id) = args.first() {
                journal::files(&cfg, Some(id))
            } else {
                let (mut groups, mut registry) = (Vec::new(), Vec::new());
                for each in cfg.everywhere() {
                    let mine = journal::files(&each, None);
                    groups.extend(mine["groups"].as_array().cloned().unwrap_or_default());
                    registry.extend(mine["registry"].as_array().cloned().unwrap_or_default());
                }
                json!({"groups": groups, "registry": registry})
            };
            if as_json {
                out(&listed);
            } else {
                for group in listed["groups"].as_array().cloned().unwrap_or_default() {
                    println!(
                        "{}: {} ({} files, {})",
                        text(&group, "label"),
                        text(&group, "path"),
                        text(&group, "count"),
                        human_of(&group, "size")
                    );
                    for item in group["files"].as_array().cloned().unwrap_or_default() {
                        println!("  {}", text(&item, "path"));
                    }
                }
                let registry = listed["registry"].as_array().cloned().unwrap_or_default();
                if !registry.is_empty() {
                    println!("Registry:");
                    for key in &registry {
                        println!("  {}", py_str(key));
                    }
                }
            }
        }
        "origin" => {
            let Some(path) = args.first() else { return Err(refused!("Which file?")) };
            let found = origin(&cfg, path);
            if as_json {
                out(found.as_ref().unwrap_or(&Json::Null));
            } else if let Some(found) = &found {
                println!("{} ({})", text(found, "name"), text(found, "program"));
            } else {
                println!("Not from a Windows program, as far as is recorded.");
            }
            return Ok(if found.is_some() || as_json { 0 } else { 1 });
        }
        "info" => {
            if args.is_empty() || !Path::new(&args[0]).is_file() {
                return Err(refused!("Which file?"));
            }
            let found = pe::info(Path::new(&args[0]), true)?.to_json();
            if as_json {
                out(&found);
            } else if let Json::Object(map) = &found {
                for (key, value) in map {
                    println!("{}{}", pad(&format!("{key}:"), 13), py_str(value));
                }
            }
        }
        "uninstall" => {
            let leftovers = flag(&mut args, "--leftovers");
            let silent = flag(&mut args, "--silent");
            if args.is_empty() {
                return Err(refused!("Which program? See: omarchy-windows-like compat programs"));
            }
            let result = runner::uninstall(&cfg, &args[0], leftovers, silent, system)?;
            let uninstalled = truthy(&result["uninstalled"]);
            if as_json {
                out(&result);
            } else if !uninstalled {
                eprintln!("It is still installed: its uninstaller did not finish the job.");
            } else if truthy(&result["removed"]) {
                println!("Uninstalled, and removed {} files it left behind.", text(&result["removed"], "files"));
            } else {
                println!("Uninstalled.");
            }
            return Ok(if uninstalled { 0 } else { 1 });
        }
        "leftovers" => {
            if args.is_empty() {
                return Err(refused!("Which program?"));
            }
            let record = journal::load(&cfg, &args[0]);
            if args.get(1).map(String::as_str) == Some("remove") {
                let keys: Vec<String> = option(&mut args, "--groups")?
                    .unwrap_or_default()
                    .split(',')
                    .filter(|k| !k.is_empty())
                    .map(String::from)
                    .collect();
                if keys.is_empty() {
                    return Err(refused!(
                        "Which groups? For example: compat leftovers <id> remove --groups data,registry"
                    ));
                }
                let removed = runner::remove_leftovers(&cfg, &args[0], &keys, system)?;
                if as_json {
                    out(&removed);
                } else {
                    println!(
                        "Removed {} files, {} folders and {} registry keys.{}",
                        text(&removed, "files"),
                        text(&removed, "folders"),
                        text(&removed, "registry"),
                        if truthy(&removed["forgotten"]) { " Nothing more is recorded for it." } else { "" }
                    );
                }
            } else {
                let groups = match &record {
                    Some(record) if truthy(record) => journal::leftovers(&cfg, record),
                    _ => Vec::new(),
                };
                if as_json {
                    out(&json!({"groups": groups}));
                } else {
                    for group in &groups {
                        println!(
                            "{}{}: {} ({}, {}){}",
                            pad(&text(group, "key"), 11),
                            text(group, "label"),
                            text(group, "path"),
                            text(group, "count"),
                            human_of(group, "size"),
                            if truthy(&group["removable"]) { "" } else { "  kept: yours" }
                        );
                    }
                }
            }
        }
        "environments" => {
            let listed = environments(&cfg);
            if as_json {
                out(&Json::Array(listed));
            } else {
                for e in &listed {
                    println!(
                        "{}{}{:>10}  {}",
                        pad(&text(e, "name"), 24),
                        pad(&text(e, "layer"), 14),
                        human_of(e, "size"),
                        util::strings(e, "programs").join(", ")
                    );
                }
            }
        }
        "environment" => {
            let first = args.first().map(String::as_str);
            if first == Some("set") && args.len() == 4 && (args[2] == "layer" || args[2] == "version") {
                if !cfg.environment_names().contains(&args[1]) {
                    return Err(refused!("There is no environment called {}.", args[1]));
                }
                if args[2] == "layer" && !layers::layer_ids().contains(&args[3].as_str()) {
                    return Err(refused!("There is no compatibility layer called {}.", args[3]));
                }
                let mut separate = cfg.for_environment(&args[1]);
                // A version belongs to its layer: a new layer starts at its latest.
                if args[2] == "layer" {
                    separate.set_environment(&[("layer", json!(args[3])), ("version", json!("latest"))])?;
                } else {
                    separate.set_environment(&[("version", json!(args[3]))])?;
                }
            } else if first == Some("remove") && args.len() >= 2 {
                if !flag(&mut args, "--yes") {
                    return Err(refused!("This removes {} and everything installed in it. Say so with: --yes", args[1]));
                }
                let Some(name) = args.get(1).cloned() else {
                    return Err(Error::Bug("IndexError: list index out of range".into()));
                };
                runner::remove_environment(&cfg, &name)?;
                println!("{name} is removed.");
            } else {
                return Err(refused!(
                    "Usage: compat environment set <name> layer <id> | version <v>; compat environment remove <name> --yes"
                ));
            }
        }
        "undo" => {
            let Some(program) = args.first() else { return Err(refused!("Which program?")) };
            let removed = runner::undo(&cfg, program, system)?;
            if as_json {
                out(&removed);
            } else {
                println!(
                    "Removed {} files, {} folders and {} registry keys.",
                    text(&removed, "files"),
                    text(&removed, "folders"),
                    text(&removed, "registry")
                );
            }
        }
        "sync" => {
            let (mut written, mut removed, mut entries) = (Vec::new(), Vec::new(), Obj::new());
            for each in covered(&cfg, &where_, false) {
                let mine = shortcuts::sync(&each, &layers::resolve(&each, None, None, system));
                written.extend(mine["written"].as_array().cloned().unwrap_or_default());
                removed.extend(mine["removed"].as_array().cloned().unwrap_or_default());
                if let Some(Json::Object(map)) = mine.get("entries") {
                    for (k, v) in map {
                        entries.insert(k.clone(), v.clone());
                    }
                }
            }
            if as_json {
                out(&json!({"written": written, "removed": removed, "entries": entries}));
            } else {
                println!("{} entries; {} written, {} removed.", entries.len(), written.len(), removed.len());
            }
        }
        "snapshots" => {
            let listed: Vec<Json> = prefix::snapshots(&cfg).iter().map(snapshot_json).collect();
            if as_json {
                out(&Json::Array(listed));
            } else {
                for m in &listed {
                    let get = |key: &str| m.get(key).map(py_str).unwrap_or_default();
                    println!("{}{}{}{}", pad(&get("id"), 20), pad(&get("date"), 21), pad(&get("layer"), 14), get("label"));
                }
            }
        }
        "snapshot" => {
            if !prefix::exists(&cfg) {
                return Err(refused!("There is no Windows system yet to take a snapshot of."));
            }
            need_quiet(&cfg, "taking a snapshot")?;
            let meta = prefix::snapshot(&cfg, &args.join(" "), false)?
                .ok_or_else(|| Error::Bug("TypeError: no snapshot was taken".into()))?;
            if as_json {
                out(&snapshot_json(&meta));
            } else {
                println!("Snapshot {} taken.", text(&meta, "id"));
            }
        }
        "restore" => {
            let Some(identity) = args.first() else {
                return Err(refused!("Which snapshot? See: omarchy-windows-like compat snapshots"));
            };
            need_quiet(&cfg, "going back to a snapshot")?;
            {
                let _lock = runner::locked(&cfg)?;
                prefix::restore(&cfg, identity)?;
                shortcuts::sync(&cfg, &layers::resolve(&cfg, None, None, system));
            }
            println!("Windows is as it was at {identity}.");
        }
        "folders" => {
            if args.first().map(String::as_str) != Some("move") || args.len() != 3 {
                return Err(refused!("Usage: compat folders move <programs|data|saves|temp> <path>"));
            }
            {
                let _lock = runner::locked(&cfg)?;
                move_folder(&mut cfg, &args[1], &args[2])?;
            }
            println!("{} is now {}.", args[1], cfg.folder(&args[1]).display());
        }
        "kill" => {
            let stubborn: Vec<String> = covered(&cfg, &where_, false)
                .iter()
                .filter(|each| {
                    prefix::exists(each) && !prefix::kill(each, Some(&layers::resolve(each, None, None, system)))
                })
                .map(|each| each.environment.as_str().pipe_or("Windows"))
                .collect();
            if !stubborn.is_empty() {
                return Err(refused!("Some Windows programs would not close."));
            }
        }
        "reset" => {
            if !flag(&mut args, "--yes") {
                return Err(refused!("This replaces the Windows system with a new one. Say so with: compat reset --yes"));
            }
            if prefix::exists(&cfg) {
                prefix::kill(&cfg, Some(&layers::resolve(&cfg, None, None, system)));
                let _lock = runner::locked(&cfg)?;
                if cfg.int("snapshots", 3) > 0 {
                    prefix::snapshot(&cfg, "Before resetting Windows", true)?;
                }
                prefix::remove(&cfg);
            }
            println!("Windows will be set up anew the next time a program runs.");
        }
        "dxvk" => return dxvk(&mut cfg, &args, &where_, as_json),
        "shader-compiler" => return shader_compiler(&mut cfg, &args, &where_, as_json),
        "associate" => {
            let choice = args.first().map(String::as_str).unwrap_or("");
            match choice {
                "on" | "off" => {
                    // The setting too, so the next apply doesn't put it back.
                    if cfg.flag("handleFiles", true) != (choice == "on") {
                        cfg.set_setting("compatibility.handleFiles", json!(choice == "on"))?;
                    }
                    associate::associate(&cfg, choice == "on")?;
                }
                // What apply calls: as the settings say.
                "auto" => associate::associate(&cfg, cfg.flag("enabled", true) && cfg.flag("handleFiles", true))?,
                "remove" => associate::associate(&cfg, false)?,
                "clean" => {
                    for path in associate::stray_entries(&cfg) {
                        fs::remove_file(&path)?;
                        println!("Removed {path}");
                    }
                }
                _ => return Err(refused!("Usage: compat associate on|off|clean")),
            }
        }
        "own" => {
            if args.len() != 2 || !(args[1] == "on" || args[1] == "off") || named(&where_) {
                return Err(refused!("Usage: compat own <program> on|off"));
            }
            if args[1] == "on" {
                println!("{} has a Windows of its own now: {}", args[0], runner::own_on(&cfg, &args[0])?);
            } else {
                runner::own_off(&cfg, &args[0])?;
                println!("{} is back in the shared Windows.", args[0]);
            }
        }
        "open-with" => return open_with(&cfg, &args, as_json),
        _ => {
            usage_to_stderr();
            return Ok(2);
        }
    }
    Ok(0)
}

pub fn run(cfg: &Config, args: &[String]) -> Result<i32> {
    let mut args: Vec<String> = args.to_vec();
    let (mut no_confirm, mut program, mut tool, mut where_, mut separate) = (false, None, None, None, None);
    let (mut here, mut console, mut in_place, mut through) = (false, false, false, false);
    // Options come first; everything from the file on is the program's own.
    while args.first().is_some_and(|a| a.starts_with("--")) {
        let first = args[0].clone();
        match first.as_str() {
            "--no-confirm" => {
                no_confirm = true;
                args.remove(0);
            }
            "--here" | "--console" | "--in-place" => {
                match first.as_str() {
                    "--here" => here = true,
                    "--console" => console = true,
                    _ => in_place = true,
                }
                args.remove(0);
            }
            "--steam" => {
                through = true;
                args.remove(0);
            }
            "--program" | "--tool" | "--environment" => {
                if args.len() < 2 {
                    return Err(refused!("{first} needs a value."));
                }
                let value = Some(args[1].clone());
                match first.as_str() {
                    "--program" => program = value,
                    "--tool" => tool = value,
                    _ => where_ = value,
                }
                args.drain(..2);
            }
            "--" => {
                args.remove(0);
                break;
            }
            _ if first == "--separate" || first.starts_with("--separate=") => {
                separate = Some(first.get(11..).unwrap_or("").to_string());
                args.remove(0);
            }
            _ => return Err(refused!("Unknown option {first}.")),
        }
    }
    let system = layers::real_system();
    let mut cfg = cfg.clone();
    if let Some(name) = &where_ {
        if !cfg.environment_names().contains(name) {
            return Err(refused!("There is no environment called {name}."));
        }
        cfg = cfg.for_environment(name);
    }
    if let Some(tool) = tool.filter(|t: &String| !t.is_empty()) {
        return runner::run(&cfg, RunOptions { tool: Some(tool), args, ..RunOptions::default() }, system);
    }
    if args.is_empty() {
        usage_to_stderr();
        return Ok(2);
    }
    if through {
        let game = steam::game_of(&cfg, Path::new(&args[0]));
        match game {
            Some(game) if steam::installed(&cfg).is_some() => {
                steam::start(&cfg, &game);
                return Ok(0);
            }
            _ => return Err(refused!("{} is not in the folder of a game Steam has installed.", args[0])),
        }
    }
    if let Some(separate) = separate {
        if !Path::new(&args[0]).is_file() {
            return Err(refused!("{} is not a file.", args[0]));
        }
        // A Windows of its own, named after what is being installed.
        let name = if separate.is_empty() {
            runner::environment_name(&pe::info(Path::new(&args[0]), false)?.name)
        } else {
            separate
        };
        cfg = runner::create_environment(&cfg, &name, "")?;
    }
    let options = RunOptions {
        path: Some(args[0].clone()),
        args: args[1..].to_vec(),
        tool: None,
        program,
        no_confirm,
        here,
        in_place,
        console,
    };
    runner::run(&cfg, options, system)
}

/// An error, said where it will be read: started from Files or Start there
/// is no terminal, so as a notification too.
pub fn failed(cfg: &Config, argv: &[String], text: &str, log: Option<&Path>) -> i32 {
    let said = match log {
        Some(log) => format!("{text} Log: {}", log.display()),
        None => text.to_string(),
    };
    runner::say(&said);
    if argv.first().map(String::as_str) == Some("run") && !util::isatty(1) {
        runner::notify(cfg, "Windows program not run", text, log, true);
    }
    1
}

/// The trace of an error nobody foresaw, kept with the runs' logs.
pub fn error_log(cfg: &Config, trace: &str) -> Option<PathBuf> {
    let (path, mut log) = runner::open_log(cfg, "error").ok()?;
    log.write_all(trace.as_bytes()).ok()?;
    Some(path)
}

thread_local! {
    /// Set while main runs the command: a panic then leaves its message and
    /// backtrace here instead of on stderr.
    static CATCHING: RefCell<bool> = const { RefCell::new(false) };
    static PANICKED: RefCell<Option<(String, String)>> = const { RefCell::new(None) };
}

fn panic_message(payload: &(dyn std::any::Any + Send)) -> String {
    if let Some(text) = payload.downcast_ref::<&str>() {
        text.to_string()
    } else if let Some(text) = payload.downcast_ref::<String>() {
        text.clone()
    } else {
        "a panic".to_string()
    }
}

/// Runs the work, a panic in it caught: Err((what, its trace)).
fn catching<T>(work: impl FnOnce() -> T) -> std::result::Result<T, (String, String)> {
    let previous = panic::take_hook();
    let previous: &'static (dyn Fn(&panic::PanicHookInfo<'_>) + Sync + Send + 'static) = Box::leak(previous);
    panic::set_hook(Box::new(move |info| {
        if CATCHING.with(|c| *c.borrow()) {
            let what = panic_message(info.payload());
            let place = info.location().map(|l| format!(" at {}:{}:{}", l.file(), l.line(), l.column())).unwrap_or_default();
            let trace = format!("panicked{place}: {what}\n\n{}\n", Backtrace::force_capture());
            PANICKED.with(|p| *p.borrow_mut() = Some((what, trace)));
        } else {
            previous(info);
        }
    }));
    CATCHING.with(|c| *c.borrow_mut() = true);
    let result = panic::catch_unwind(AssertUnwindSafe(work));
    CATCHING.with(|c| *c.borrow_mut() = false);
    result.map_err(|payload| {
        PANICKED
            .with(|p| p.borrow_mut().take())
            .unwrap_or_else(|| (panic_message(payload.as_ref()), String::new()))
    })
}

pub fn main(argv: Vec<String>) -> i32 {
    let cfg = Config::new();
    let debug = cfg.env.get("OWL_COMPAT_DEBUG").is_some_and(|v| !v.is_empty());
    let outcome = catching(|| match argv.first().map(String::as_str) {
        Some("run") => run(&cfg, &argv[1..]),
        Some("compat") => compat(&cfg, &argv[1..]),
        _ => {
            usage_to_stderr();
            Ok(2)
        }
    });
    let _ = std::io::stdout().flush();
    let unforeseen = |what: String, trace: String| -> i32 {
        if debug {
            eprintln!("{trace}");
            return 1;
        }
        let log = error_log(&cfg, &trace);
        failed(&cfg, &argv, &format!("Something went wrong in the runner ({what})."), log.as_deref())
    };
    match outcome {
        Ok(Ok(code)) => code,
        Ok(Err(Error::Refused(text))) => failed(&cfg, &argv, &text, None),
        Ok(Err(Error::Lookup(text) | Error::Os(text) | Error::Permission(text))) => {
            if debug {
                eprintln!("{text}");
                return 1;
            }
            failed(&cfg, &argv, &text, None)
        }
        Ok(Err(Error::Bug(what))) => {
            let trace = format!("{what}\n\n{}\n", Backtrace::force_capture());
            unforeseen(what, trace)
        }
        Err((what, trace)) => unforeseen(what, trace),
    }
}


#[cfg(test)]
mod tests {
    //! CommandLineTest and EnvironmentCommandsTest of tests/test_compat_unit.py:
    //! the real commands, as Settings calls them, against a fake prefix. Each
    //! runs this test binary again as the command line (cli_child), so what
    //! it prints and its exit code are the command's own.
    use super::*;
    use crate::testing::{FakeSystem, Sandbox};
    use crate::util::Env;
    use std::process::Command;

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

    const CHILD: &str = "OWL_CLI_CHILD";
    const MARK: &str = "\u{1}cli-child-output\u{1}";

    /// The command line itself, when a test runs this binary as it.
    #[test]
    fn cli_child() {
        let Ok(args) = std::env::var(CHILD) else { return };
        let argv: Vec<String> = serde_json::from_str(&args).expect("the arguments as JSON");
        print!("{MARK}");
        let _ = std::io::stdout().flush();
        let code = main(argv);
        let _ = std::io::stdout().flush();
        std::process::exit(code);
    }

    struct Owl {
        sb: Sandbox,
        env: Env,
        cfg: Config,
    }

    struct Ran {
        code: i32,
        stdout: String,
        stderr: String,
    }

    impl Owl {
        fn new() -> Owl {
            let sb = Sandbox::new();
            // The machine's environment, but nothing of the real home's.
            let mut env: Env = util::os_env()
                .into_iter()
                .filter(|(k, _)| !k.starts_with("OWL_") && !k.starts_with("XDG_") && k != "RUST_BACKTRACE")
                .collect();
            env.extend(sb.env.clone());
            env.insert("OWL_APPLICATIONS_DIR".into(), util::pstr(sb.home.join("apps")));
            // Without this the real ~/.config/mimeapps.list is the one written.
            env.insert("OWL_MIMEAPPS".into(), util::pstr(sb.home.join("mimeapps.list")));
            env.insert("OWL_SETTINGS_APP".into(), String::new());
            env.insert("OWL_REPO".into(), util::pstr(crate::config::repo()));
            let cfg = Config::with_env(env.clone(), "");
            Owl { sb, env, cfg }
        }

        fn owl(&self, args: &[&str]) -> Ran {
            let exe = std::env::current_exe().expect("the test binary");
            let output = Command::new(exe)
                .args(["--exact", "cli::tests::cli_child", "--nocapture", "--test-threads=1", "-q"])
                .env_clear()
                .envs(&self.env)
                .env(CHILD, serde_json::to_string(args).unwrap())
                .output()
                .expect("the test binary runs");
            let stdout = String::from_utf8_lossy(&output.stdout).into_owned();
            let stdout = stdout.split_once(MARK).map(|(_, rest)| rest.to_string()).unwrap_or(stdout);
            Ran {
                code: output.status.code().unwrap_or(-1),
                stdout,
                stderr: String::from_utf8_lossy(&output.stderr).into_owned(),
            }
        }

        fn json(&self, args: &[&str]) -> Json {
            let ran = self.owl(args);
            serde_json::from_str(&ran.stdout).unwrap_or_else(|e| panic!("{args:?}: {e}: {} {}", ran.stdout, ran.stderr))
        }

        fn home(&self) -> &Path {
            &self.sb.home
        }

        fn settings_file(&self) -> Json {
            util::read_json(&self.cfg.settings_file).expect("the settings file")
        }

        /// What a layer leaves behind: real folders where the links will be.
        fn fake_prefix(&self) {
            let c = self.cfg.drive_c();
            for folder in [
                "Program Files/Common Files",
                "Program Files (x86)",
                "ProgramData/Microsoft/Windows/Start Menu/Programs",
                "windows/system32",
                "users/Public/Desktop",
            ] {
                fs::create_dir_all(c.join(folder)).unwrap();
            }
            let user = c.join("users").join(&self.cfg.login);
            for folder in [
                "Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos", "Saved Games",
                "AppData/Roaming/Microsoft", "AppData/Local/Temp", "AppData/LocalLow",
            ] {
                fs::create_dir_all(user.join(folder)).unwrap();
            }
            fs::write(user.join("AppData/Local/Temp/junk.tmp"), "t").unwrap();
            fs::write(user.join("AppData/Roaming/Microsoft/keep.ini"), "k").unwrap();
            fs::write(user.join("Documents/letter.txt"), "from windows").unwrap();
            fs::write(self.cfg.prefix.join("system.reg"), SYSTEM_REG).unwrap();
            fs::write(self.cfg.prefix.join("user.reg"), USER_REG).unwrap();
            fs::create_dir(self.cfg.prefix.join("dosdevices")).unwrap();
            std::os::unix::fs::symlink("../drive_c", self.cfg.prefix.join("dosdevices/c:")).unwrap();
            std::os::unix::fs::symlink("/", self.cfg.prefix.join("dosdevices/z:")).unwrap();
        }

        /// EnvironmentTest.make: a separate Windows with Notepad++ in it.
        fn make(&self, name: &str) -> Config {
            let separate = runner::create_environment(&self.cfg, name, "").unwrap();
            let c = separate.drive_c();
            for folder in [
                "Program Files/Notepad++",
                "Program Files (x86)",
                "ProgramData/Microsoft/Windows/Start Menu/Programs",
                "windows",
                "users/steamuser/AppData/Roaming",
                "users/steamuser/Documents",
                "users/steamuser/Saved Games",
            ] {
                fs::create_dir_all(c.join(folder)).unwrap();
            }
            fs::write(c.join("Program Files/Notepad++/notepad++.exe"), b"MZ").unwrap();
            fs::write(
                separate.prefix.join("system.reg"),
                SYSTEM_REG.replace("7-Zip", "Notepad++").replace("7zFM", "notepad++"),
            )
            .unwrap();
            fs::write(separate.prefix.join("user.reg"), USER_REG).unwrap();
            separate
        }
    }

    fn keys(value: &Json) -> Vec<String> {
        let mut keys: Vec<String> = value.as_object().map(|o| o.keys().cloned().collect()).unwrap_or_default();
        keys.sort();
        keys
    }

    fn sorted(words: &[&str]) -> Vec<String> {
        let mut words: Vec<String> = words.iter().map(|w| w.to_string()).collect();
        words.sort();
        words
    }

    // ---------- Fixtures: a PE file and the shader compiler's release ----------

    fn pad4(n: usize) -> usize {
        (4 - n % 4) % 4
    }

    fn utf16(text: &str) -> Vec<u8> {
        text.encode_utf16().flat_map(|u| u.to_le_bytes()).collect()
    }

    fn node(key: &str, value: &[u8], children: &[u8], kind: u16, value_length: Option<u16>) -> Vec<u8> {
        let mut head = utf16(key);
        head.extend([0, 0]);
        let mut body = head.clone();
        body.extend(vec![0; pad4(6 + head.len())]);
        body.extend(value);
        body.extend(vec![0; pad4(6 + body.len())]);
        body.extend(children);
        let mut out = Vec::new();
        out.extend(((6 + body.len()) as u16).to_le_bytes());
        out.extend(value_length.unwrap_or((value.len() / 2) as u16).to_le_bytes());
        out.extend(kind.to_le_bytes());
        out.extend(&body);
        out.extend(vec![0; pad4(6 + body.len())]);
        out
    }

    /// A PE file with nothing in it but a version resource.
    fn tiny_exe(strings: &[(&str, &str)], machine: u16) -> Vec<u8> {
        let pairs: Vec<u8> = strings
            .iter()
            .flat_map(|(k, v)| {
                let mut value = utf16(v);
                value.extend([0, 0]);
                node(k, &value, b"", 1, None)
            })
            .collect();
        let table = node("040904B0", b"", &pairs, 1, None);
        let mut fixed = vec![0xbd, 0x04, 0xef, 0xfe];
        fixed.extend([0; 48]);
        let version = node("VS_VERSION_INFO", &fixed, &node("StringFileInfo", b"", &table, 1, None), 0, Some(52));
        let rva: u32 = 0x1000;
        let directory = |entry_id: u32, offset: u32, leaf: bool| -> Vec<u8> {
            let mut d = vec![0u8; 12];
            d.extend(0u16.to_le_bytes());
            d.extend(1u16.to_le_bytes());
            d.extend(entry_id.to_le_bytes());
            d.extend((if leaf { offset } else { offset | 0x8000_0000 }).to_le_bytes());
            d
        };
        let mut resources = directory(16, 24, false);
        resources.extend(directory(1, 48, false));
        resources.extend(directory(1033, 72, true));
        for n in [rva + 88, version.len() as u32, 0, 0] {
            resources.extend(n.to_le_bytes());
        }
        resources.extend(&version);
        let mut optional = 0x20bu16.to_le_bytes().to_vec();
        optional.extend([0; 110 + 16]);
        optional.extend(rva.to_le_bytes());
        optional.extend((resources.len() as u32).to_le_bytes());
        optional.extend([0; 13 * 8]);
        let mut coff = machine.to_le_bytes().to_vec();
        coff.extend(1u16.to_le_bytes());
        coff.extend([0; 12]);
        coff.extend((optional.len() as u16).to_le_bytes());
        coff.extend(0x22u16.to_le_bytes());
        let mut section = b".rsrc\0\0\0".to_vec();
        for n in [resources.len() as u32, rva, resources.len() as u32, 0x400] {
            section.extend(n.to_le_bytes());
        }
        section.extend([0; 16]);
        let mut image = b"MZ".to_vec();
        image.extend([0; 58]);
        image.extend(0x80u32.to_le_bytes());
        image.extend([0; 64]);
        image.extend(b"PE\0\0");
        image.extend(coff);
        image.extend(optional);
        image.extend(section);
        image.resize(0x400, 0);
        image.extend(resources);
        image
    }

    fn crc32(data: &[u8]) -> u32 {
        let mut crc = 0xffff_ffffu32;
        for &byte in data {
            crc ^= byte as u32;
            for _ in 0..8 {
                crc = if crc & 1 != 0 { (crc >> 1) ^ 0xedb8_8320 } else { crc >> 1 };
            }
        }
        !crc
    }

    /// A zip of these files, stored as they are.
    fn zip(files: &[(String, Vec<u8>)]) -> Vec<u8> {
        let (mut data, mut central) = (Vec::new(), Vec::new());
        for (name, bytes) in files {
            let offset = data.len() as u32;
            let (crc, size) = (crc32(bytes), bytes.len() as u32);
            let common = |out: &mut Vec<u8>| {
                for n in [20u16, 0, 0, 0, 0x21] {
                    out.extend(n.to_le_bytes());
                }
                for n in [crc, size, size] {
                    out.extend(n.to_le_bytes());
                }
                out.extend((name.len() as u16).to_le_bytes());
                out.extend(0u16.to_le_bytes());
            };
            data.extend(0x0403_4b50u32.to_le_bytes());
            common(&mut data);
            data.extend(name.as_bytes());
            data.extend(bytes);
            central.extend(0x0201_4b50u32.to_le_bytes());
            central.extend(20u16.to_le_bytes());
            common(&mut central);
            for n in [0u16, 0, 0] {
                central.extend(n.to_le_bytes());
            }
            central.extend(0u32.to_le_bytes());
            central.extend(offset.to_le_bytes());
            central.extend(name.as_bytes());
        }
        let (start, length) = (data.len() as u32, central.len() as u32);
        data.extend(central);
        data.extend(0x0605_4b50u32.to_le_bytes());
        for n in [0u16, 0, files.len() as u16, files.len() as u16] {
            data.extend(n.to_le_bytes());
        }
        data.extend(length.to_le_bytes());
        data.extend(start.to_le_bytes());
        data.extend(0u16.to_le_bytes());
        data
    }

    /// A release zip as Microsoft makes it: backslashes in the names, the two
    /// DLLs and dxc.exe per architecture, licences and headers.
    fn dxc_zip() -> Vec<u8> {
        let mut files = Vec::new();
        for (arch, machine) in [("x64", 0x8664u16), ("x86", 0x14c), ("arm64", 0xaa64)] {
            for name in ["dxc.exe", "dxcompiler.dll", "dxil.dll"] {
                files.push((format!("bin\\{arch}\\{name}"), tiny_exe(&[("OriginalFilename", name)], machine)));
            }
        }
        files.push(("inc\\dxcapi.h".to_string(), b"// header".to_vec()));
        files.push(("LICENSE-MS.txt".to_string(), b"licence".to_vec()));
        zip(&files)
    }

    const DXC_TAG: &str = "v1.10.2611";

    /// GitHub, as far as the shader compiler's download asks it: the API's
    /// latest release, and the archive.
    fn fake_dxc_release(archive: Vec<u8>) -> impl Fn(&str, f64) -> Result<(String, Vec<u8>)> {
        move |url: &str, _timeout: f64| {
            if url.ends_with("/releases/latest") && url.contains("api.github.com") {
                let release = json!({"tag_name": DXC_TAG, "assets": [
                    {"name": "linux_dxc_2026_11_25.x86_x64.tar.gz", "browser_download_url": "https://x/linux.tar.gz", "size": 1},
                    {"name": "dxc_2026_11_26.zip", "browser_download_url": "https://x/dxc.zip", "size": archive.len(),
                     "digest": format!("sha256:{}", util::sha256_hex(&archive))},
                    {"name": "pdb_2026_11_26.zip", "browser_download_url": "https://x/pdb.zip", "size": 1}]});
                return Ok((url.to_string(), release.to_string().into_bytes()));
            }
            if url == "https://x/dxc.zip" {
                return Ok((url.to_string(), archive.clone()));
            }
            Err(Error::Os(format!("offline: {url}")))
        }
    }

    // ---------- What needs no other module ----------

    #[test]
    fn human_sizes_as_python_says_them() {
        assert_eq!(human(0.0), "0 B");
        assert_eq!(human(1023.0), "1023 B");
        assert_eq!(human(1024.0), "1 KB");
        assert_eq!(human(2.5 * 1024.0), "2 KB");
        assert_eq!(human(1023.5 * 1024.0), "1024 KB");
        assert_eq!(human(1.05 * 1024.0 * 1024.0), "1.1 MB");
        assert_eq!(human(3.0 * 1024.0 * 1024.0 * 1024.0), "3.0 GB");
        assert_eq!(human(5000.0 * 1024.0 * 1024.0 * 1024.0), "5000.0 GB");
    }

    #[test]
    fn flags_and_options_come_out_of_the_arguments() {
        let mut args: Vec<String> = ["a", "--json", "--layer", "wine", "b"].iter().map(|s| s.to_string()).collect();
        assert!(flag(&mut args, "--json"));
        assert!(!flag(&mut args, "--json"));
        assert_eq!(option(&mut args, "--layer").unwrap(), Some("wine".to_string()));
        assert_eq!(args, ["a", "b"]);
        assert_eq!(option(&mut args, "--groups").unwrap(), None);
        let mut short = vec!["--groups".to_string()];
        match option(&mut short, "--groups") {
            Err(Error::Refused(m)) => assert_eq!(m, "--groups needs a value."),
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn a_snapshot_shows_its_date_and_keeps_the_time() {
        let shown = snapshot_json(&json!({"id": "x", "date": 1700000000, "label": "first"}));
        assert_eq!(keys(&shown), sorted(&["id", "date", "label", "time"]));
        let order: Vec<&String> = shown.as_object().unwrap().keys().collect();
        assert_eq!(order, ["id", "date", "label", "time"]);
        assert_eq!(shown["time"], json!(1700000000));
        let date = shown["date"].as_str().unwrap();
        assert_eq!((date.len(), &date[4..5], &date[10..11]), (19, "-", "T"));
    }

    #[test]
    fn install_plans_what_a_layer_needs() {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        let all = FakeSystem::new(&[("umu-run", "/usr/bin/umu-run"), ("omarchy", "/usr/bin/omarchy")],
                                  &["umu-launcher", "icoutils", "winetricks", "wine", "wine-mono", "wine-gecko"]);
        assert_eq!(install_plan(&cfg, "proton", &all, true), (vec![], vec![]));
        let bare = FakeSystem::new(&[("omarchy", "/usr/bin/omarchy")], &[]);
        let (wanted, command) = install_plan(&cfg, "proton", &bare, false);
        assert!(wanted.contains(&"umu-launcher".to_string()));
        assert_eq!(command[..3], ["omarchy", "pkg", "add"]);
        assert_eq!(command[3..], wanted[..]);
        let (with_extras, _) = install_plan(&cfg, "proton", &bare, true);
        assert!(with_extras.ends_with(&["icoutils".to_string(), "winetricks".to_string()]));
        // wine-staging in place of wine: pacman is asked to say yes to that.
        let wine = FakeSystem::new(&[("omarchy", "/usr/bin/omarchy")], &["wine"]);
        let (wanted, command) = install_plan(&cfg, "wine-staging", &wine, false);
        assert_eq!(replaced_wine("wine-staging", &wanted, &wine), "wine");
        assert_eq!(command[..7], ["sudo", "pacman", "-S", "--needed", "--noconfirm", "--ask", "4"]);
        assert_eq!(replaced_wine("proton", &wanted, &wine), "");
    }

    // ---------- CommandLineTest ----------

    #[test]
    
    fn json_shapes() {
        let t = Owl::new();
        t.fake_prefix();
        prefix::ensure_links(&t.cfg).unwrap();
        let status = t.json(&["compat", "status", "--json"]);
        for key in ["ready", "layer", "version", "resolved", "missing", "prefix", "folders", "running", "handlesFiles"] {
            assert!(status.get(key).is_some(), "{key}");
        }
        assert_eq!(keys(&status["resolved"]), sorted(&["kind", "name", "path"]));
        assert_eq!(status["prefix"]["path"], json!(util::pstr(&t.cfg.prefix)));
        assert_eq!(status["prefix"]["exists"], json!(true));
        assert_eq!(keys(&status["folders"]["programs"]), sorted(&["path", "size", "exists"]));
        assert_eq!(status["running"], json!([]));
        let ids: Vec<String> = t.json(&["compat", "layers", "--json"]).as_array().unwrap().iter().map(|l| s(l, "id")).collect();
        assert_eq!(ids, ["proton", "proton-ge", "proton-steam", "wine", "wine-staging", "custom"]);
        let programs = t.json(&["compat", "programs", "--json"]);
        let names: Vec<String> = programs.as_array().unwrap().iter().map(|p| s(p, "name")).collect();
        assert_eq!(names, ["7-Zip 23.01 (x64)", "Caf\u{e9} \"Deluxe\""]);
        assert_eq!(t.json(&["compat", "files", "--json"]), json!({"groups": [], "registry": []}));
        let home = util::pstr(t.home());
        assert_eq!(t.json(&["compat", "origin", &home, "--json"]), Json::Null);
        assert_eq!(t.json(&["compat", "snapshots", "--json"]), json!([]));
        assert_eq!(t.owl(&["compat", "snapshot", "first"]).code, 0);
        let snaps = t.json(&["compat", "snapshots", "--json"]);
        let snaps = snaps.as_array().unwrap();
        assert_eq!((snaps.len(), s(&snaps[0], "label").as_str()), (1, "first"));
        let date = s(&snaps[0], "date");
        let shape: String = date.chars().map(|c| if c.is_ascii_digit() { 'd' } else { c }).collect();
        assert_eq!(shape, "dddd-dd-ddTdd:dd:dd");
        assert_eq!(t.owl(&["compat", "restore", &s(&snaps[0], "id")]).code, 0);
        let listed = t.json(&["compat", "versions", "--json", "--installed"]);
        assert_eq!(listed.as_array().unwrap().last().unwrap()["installed"], json!(true));
    }

    #[test]
    
    fn shader_compiler_command() {
        let t = Owl::new();
        t.fake_prefix();
        fs::create_dir(t.cfg.drive_c().join("windows/syswow64")).unwrap();
        dxc::download(&t.cfg, &fake_dxc_release(dxc_zip()), &|_: &str| {}).unwrap();
        let status = t.json(&["compat", "status", "--json"])["shaderCompiler"].clone();
        assert_eq!(keys(&status), sorted(&["enabled", "version", "folder", "linked", "error"]));
        assert_eq!((&status["enabled"], &status["version"], &status["linked"]), (&json!(true), &json!(DXC_TAG), &json!([])));
        dxc::link(&t.cfg);
        let listed = t.json(&["compat", "shader-compiler", "--json"]);
        let windows: Vec<(String, usize)> = listed["windows"]
            .as_array()
            .unwrap()
            .iter()
            .map(|w| (s(w, "environment"), util::strings(w, "linked").len()))
            .collect();
        assert_eq!(windows, [(String::new(), 4)]);
        assert!(t.owl(&["compat", "shader-compiler"]).stdout.contains("system32, syswow64"));
        let off = t.json(&["compat", "shader-compiler", "off", "--json"]);
        assert_eq!((&off["enabled"], &off["windows"][0]["linked"]), (&json!(false), &json!([])));
        assert_eq!(t.settings_file()["compatibility"]["shaderCompiler"], json!(false));
        assert_eq!(t.owl(&["compat", "shader-compiler", "sideways"]).code, 1);
    }

    #[test]
    
    fn moving_a_folder() {
        let t = Owl::new();
        t.fake_prefix();
        prefix::ensure_links(&t.cfg).unwrap();
        let saves = t.cfg.folder("saves");
        fs::create_dir(saves.join("Game")).unwrap();
        fs::write(saves.join("Game/slot.sav"), "s").unwrap();
        let mut record = journal::new_record("game", "Game");
        record["files"] = json!([util::pstr(saves.join("Game/slot.sav"))]);
        journal::save(&t.cfg, &record);
        let target = util::pstr(t.home().join("My Saves"));
        let result = t.owl(&["compat", "folders", "move", "saves", &target]);
        assert_eq!(result.code, 0, "{}", result.stderr);
        assert_eq!(fs::read_to_string(t.home().join("My Saves/Game/slot.sav")).unwrap(), "s");
        assert!(!t.home().join("Games/Saves").exists());
        assert_eq!(util::real(t.cfg.profile().join("Saved Games")), target);
        assert_eq!(t.settings_file()["compatibility"]["folders"]["saves"], json!("~/My Saves"));
        assert_eq!(
            journal::load(&t.cfg, "game").unwrap()["files"],
            json!([util::pstr(t.home().join("My Saves/Game/slot.sav"))])
        );
        assert_ne!(t.owl(&["compat", "folders", "move", "windows", "/x"]).code, 0);
    }

    #[test]
    
    fn associate_and_errors() {
        let t = Owl::new();
        assert_eq!(t.owl(&["compat", "associate", "off"]).code, 0);
        assert_eq!(t.settings_file()["compatibility"]["handleFiles"], json!(false));
        assert_eq!(t.owl(&["compat", "associate", "auto"]).code, 0);
        assert!(!t.home().join("apps/windows-like-run.desktop").exists());
        assert_eq!(t.owl(&["compat", "associate", "on"]).code, 0);
        assert!(t.home().join("apps/windows-like-run.desktop").exists());
        assert_eq!(t.owl(&["compat", "nonsense"]).code, 2);
        assert_eq!(t.owl(&["compat", "reset"]).code, 1);
        assert_eq!(t.owl(&["compat", "undo", "nothing"]).code, 1);
        let missing = t.owl(&["run", &util::pstr(t.home().join("missing.exe"))]);
        assert_eq!(missing.code, 1);
        assert!(missing.stderr.contains("is not a file"), "{}", missing.stderr);
        assert_eq!(t.owl(&["run"]).code, 2);
        let readme = util::pstr(crate::config::repo().join("README.md"));
        assert_eq!(t.json(&["compat", "info", &readme, "--json"])["name"], json!("README"));
    }

    // ---------- EnvironmentCommandsTest ----------

    #[test]
    
    fn environment_commands() {
        let t = Owl::new();
        t.fake_prefix();
        prefix::ensure_links(&t.cfg).unwrap();
        assert_eq!(t.json(&["compat", "environments", "--json"]), json!([]));
        let separate = t.make("npp");
        let listed = t.json(&["compat", "environments", "--json"]);
        assert_eq!(listed.as_array().unwrap().len(), 1);
        let first = &listed[0];
        assert_eq!(keys(first), sorted(&["name", "of", "path", "size", "layer", "version", "programs", "running"]));
        assert_eq!(
            (&first["name"], &first["path"], &first["layer"], &first["running"]),
            (&json!("npp"), &json!(util::pstr(&separate.prefix)), &json!("proton"), &json!(false))
        );
        assert!(util::strings(first, "programs").contains(&"notepad-23-01-x64@npp".to_string()));
        let rows = t.json(&["compat", "programs", "--json"]);
        let mut environments: Vec<String> = rows.as_array().unwrap().iter().map(|p| s(p, "environment")).collect();
        environments.sort();
        environments.dedup();
        assert_eq!(environments, ["", "npp"]);
        let status = t.json(&["compat", "status", "--json"]);
        assert_eq!(keys(&status["wayland"]), sorted(&["supported", "reason"]));
        assert_eq!(t.owl(&["compat", "environment", "set", "npp", "layer", "wine"]).code, 0);
        assert_eq!(t.owl(&["compat", "environment", "set", "npp", "version", "x"]).code, 0);
        let listed = t.json(&["compat", "environments", "--json"]);
        assert_eq!((&listed[0]["layer"], &listed[0]["version"]), (&json!("wine"), &json!("x")));
        assert_eq!(t.json(&["compat", "status", "--json"])["layer"], json!("proton"));
        assert_eq!(t.owl(&["compat", "environment", "set", "npp", "layer", "dosbox"]).code, 1);
        assert_eq!(t.owl(&["compat", "environment", "set", "nope", "layer", "wine"]).code, 1);
        assert_eq!(t.json(&["compat", "leftovers", "notepad-23-01-x64@npp", "--json"]), json!({"groups": []}));
        assert_eq!(t.owl(&["compat", "files", "x@nope", "--json"]).code, 1);
        let readme = util::pstr(crate::config::repo().join("README.md"));
        assert_eq!(t.owl(&["run", "--environment", "nope", &readme]).code, 1);
        assert_eq!(t.owl(&["run", "--separate=Bad Name", &readme]).code, 1);
        assert_eq!(t.owl(&["compat", "environment", "remove", "npp"]).code, 1);
        assert!(separate.prefix.is_dir());
        assert_eq!(t.owl(&["compat", "environment", "remove", "npp", "--yes"]).code, 0);
        assert!(!separate.prefix.exists());
        assert_eq!(t.json(&["compat", "environments", "--json"]), json!([]));
    }

    // ---------- What only the command line says ----------

    #[test]
    fn usage_and_refusals_without_the_runner() {
        let t = Owl::new();
        let help = t.owl(&["compat", "--help"]);
        assert_eq!((help.code, help.stdout.as_str()), (0, USAGE));
        assert_eq!(t.owl(&["compat"]).code, 2);
        let none = t.owl(&[]);
        assert_eq!((none.code, none.stderr.as_str()), (2, USAGE));
        assert_eq!(t.owl(&["compat", "status", "--environment"]).code, 1);
        assert!(t.owl(&["compat", "status", "--environment", "nope"]).stderr.contains("There is no environment called nope."));
        assert_eq!(t.owl(&["compat", "folders", "move", "saves"]).code, 1);
        assert_eq!(t.owl(&["compat", "own", "x"]).code, 1);
        assert_eq!(t.owl(&["compat", "open-with"]).code, 1);
        assert_eq!(t.owl(&["compat", "info", "/nonexistent"]).code, 1);
    }

    #[test]
    
    fn run_refuses_what_it_does_not_know() {
        // A failed run says so in a notification too (runner::notify).
        let t = Owl::new();
        let unknown = t.owl(&["run", "--sideways", "x.exe"]);
        assert_eq!(unknown.code, 1);
        assert!(unknown.stderr.contains("omarchy-windows-like: Unknown option --sideways."), "{}", unknown.stderr);
        assert_eq!(t.owl(&["run", "--program"]).code, 1);
        assert_eq!(t.owl(&["run", "--steam", "/nowhere/game.exe"]).code, 1);
    }
}
