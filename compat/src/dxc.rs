//! Microsoft's DirectX Shader Compiler for Windows programs: dxcompiler.dll
//! and dxil.dll from microsoft/DirectXShaderCompiler's GitHub releases,
//! downloaded once and linked into each Windows system's own system32 (64-bit)
//! and syswow64 (32-bit).
//!
//! DirectX 12 programs that compile shaders as they run load these two by name,
//! and neither Wine nor Proton has them: without them such a program opens its
//! window and draws nothing in it. Windows looks beside a program before it
//! looks in system32, so one that brings its own copy keeps using it, and
//! nothing is put in any program's folder. compatibility.shaderCompiler turns
//! it off; the links go at the next run.
use std::collections::{BTreeMap, HashMap};
use std::fs::{self, File};
use std::io::{Read, Write};
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::OnceLock;

use regex::Regex;

use crate::config::Config;
use crate::releases::{self, Found};
use crate::runner::Progress;
use crate::util::{self, json, Error, Fetcher, Json, Result};
use crate::pe;

pub const REPOSITORY: &str = "microsoft/DirectXShaderCompiler";
pub const NAMES: [&str; 2] = ["dxcompiler.dll", "dxil.dll"];
/// The release's bin folders, named as pe names a DLL's architecture.
pub const ARCHES: [&str; 3] = ["x64", "x86", "arm64"];
pub const LICENSES: [&str; 3] = ["LICENSE-MS.txt", "LICENSE-LLVM.txt", "LICENCE-MIT.txt"];
pub const RELEASE: &str = "release.json";
/// A download that failed is tried again by the first run after this long;
/// the runs in between go ahead without it.
pub const RETRY_AFTER: f64 = 3600.0;
/// Far more than either DLL will ever be: a member larger is no DLL of theirs.
pub const LARGEST: u64 = 256 << 20;

/// The Windows build (dxc_2026_11_26.zip), not linux_dxc_... or pdb_...
fn asset() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r"(?i)^dxc_[\d_]+\.zip$").unwrap())
}

/// Where the download is kept: one copy for every Windows.
pub fn folder(cfg: &Config) -> PathBuf {
    match cfg.env.get("OWL_DXC_DIR").filter(|v| !v.is_empty()) {
        Some(dir) => util::norm(dir),
        None => cfg.data.join("dxc"),
    }
}

pub fn enabled(cfg: &Config) -> bool {
    cfg.flag("shaderCompiler", true)
}

/// What is downloaded, {name, asset, sha256, arches, date}, or None when it
/// isn't (all) here.
pub fn installed(cfg: &Config) -> Option<Json> {
    let home = folder(cfg);
    let meta = util::read_json(home.join(RELEASE))?;
    if !meta.is_object() || !meta.get("arches").map(util::truthy).unwrap_or(false) {
        return None;
    }
    let arches = util::strings(&meta, "arches");
    if !arches.iter().all(|arch| NAMES.iter().all(|name| util::is_file(home.join(arch).join(name)))) {
        return None;
    }
    Some(meta)
}

// ---------- Unpacking (shared with vulkan.rs and versions.rs) ----------

/// Unpacks an archive file into a folder with bsdtar (libarchive: zip, and
/// tar with any compression; it refuses absolute paths and ".."), or without
/// it GNU tar for tars and unzip for zips.
pub fn extract_file(archive: &Path, into: &Path, zip: bool) -> Result<()> {
    fs::create_dir_all(into)?;
    let bsdtar = util::which("bsdtar", None).is_some();
    let mut cmd = if bsdtar {
        let mut c = Command::new("bsdtar");
        c.arg("-x").arg("-f").arg(archive).arg("-C").arg(into);
        c
    } else if zip {
        let mut c = Command::new("unzip");
        c.arg("-qq").arg("-o").arg(archive).arg("-d").arg(into);
        c
    } else {
        let mut c = Command::new("tar");
        c.arg("-x").arg("--no-same-owner").arg("-f").arg(archive).arg("-C").arg(into);
        c
    };
    cmd.env("LC_ALL", "C");
    let (code, _, _) = util::run_capture(cmd, None)?;
    // unzip says 1 for warnings only, such as names made on Windows with
    // backslashes in them (which it takes as folders).
    if code != 0 && !(code == 1 && zip && !bsdtar) {
        // As Python's zipfile and tarfile say it.
        return Err(Error::Os(if zip { "File is not a zip file".into() } else { "file could not be opened successfully".into() }));
    }
    Ok(())
}

/// A file of an unpacked archive: (its path inside it as text, the path, its size).
pub type Member = (String, PathBuf, u64);

/// The regular files under a folder (links not followed), sorted.
pub fn walk_files(root: &Path) -> Vec<Member> {
    let mut found = Vec::new();
    let mut stack = vec![root.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let Ok(entries) = fs::read_dir(&dir) else { continue };
        for entry in entries.filter_map(|e| e.ok()) {
            let path = entry.path();
            let Ok(meta) = fs::symlink_metadata(&path) else { continue };
            if meta.is_dir() {
                stack.push(path);
            } else if meta.is_file() {
                let inside = path.strip_prefix(root).map(util::pstr).unwrap_or_default();
                found.push((inside, path, meta.len()));
            }
        }
    }
    found.sort();
    found
}

/// An archive's bytes unpacked into a temporary folder, with its regular
/// files (as walk_files() gives them).
pub fn unpack_bytes(archive: &[u8], zip: bool) -> Result<(util::TempDir, Vec<Member>)> {
    let temp = util::TempDir::new("owl-unpack-")?;
    let file = temp.path().join("archive");
    fs::write(&file, archive)?;
    let into = temp.path().join("unpacked");
    extract_file(&file, &into, zip)?;
    let files = walk_files(&into);
    Ok((temp, files))
}

// ---------- Downloading ----------

/// The newest release's Windows build: {name, asset, url, sha256, size}.
pub fn latest(fetcher: Fetcher) -> Result<Found> {
    releases::latest(REPOSITORY, asset(), fetcher)?
        .ok_or_else(|| Error::Lookup("The latest DirectX Shader Compiler release has no Windows build.".into()))
}

/// Takes the two DLLs of each architecture (and the licences) out of the
/// release's zip, each checked to be a Windows DLL for the architecture its
/// folder names. Returns the architectures.
pub fn unpack(archive: &[u8], work: &Path) -> Result<Vec<String>> {
    let mut arches = Vec::new();
    fs::create_dir_all(work)?;
    let (_temp, files) = unpack_bytes(archive, true)?;
    // Made on Windows: the names may say bin\x64\dxil.dll.
    let members: HashMap<String, Member> =
        files.into_iter().map(|m| (m.0.replace('\\', "/").to_lowercase(), m)).collect();
    for arch in ARCHES {
        let wanted: Vec<Option<&Member>> =
            NAMES.iter().map(|name| members.get(&format!("bin/{arch}/{name}"))).collect();
        if !wanted.iter().all(Option::is_some) {
            continue;
        }
        fs::create_dir(work.join(arch))?;
        for (name, member) in NAMES.iter().zip(wanted.into_iter().flatten()) {
            let (filename, source, size) = member;
            if *size > LARGEST {
                return Err(Error::Os(format!("{filename} is far larger than a DLL of the shader compiler.")));
            }
            let target = work.join(arch).join(name);
            fs::copy(source, &target)?;
            if pe::info(&target, false)?.arch != arch {
                return Err(Error::Os(format!("{filename} is not a {arch} Windows DLL.")));
            }
        }
        arches.push(arch.to_string());
    }
    for name in LICENSES {
        if let Some((_, source, size)) = members.get(&name.to_lowercase()) {
            if *size < LARGEST {
                fs::copy(source, work.join(name))?;
            }
        }
    }
    if !(arches.iter().any(|a| a == "x64") && arches.iter().any(|a| a == "x86")) {
        return Err(Error::Os("The release has no 64-bit and 32-bit dxcompiler.dll and dxil.dll.".into()));
    }
    Ok(arches)
}

/// One download at a time, whichever Windows asks for it.
fn locked(cfg: &Config) -> Result<util::Lock> {
    fs::create_dir_all(&cfg.shared_state)?;
    Ok(util::Lock::exclusive(cfg.shared_state.join("dxc.lock"))?)
}

/// Downloads the newest release, unless it is the one here already, checks
/// it against the sha256 GitHub published for it, and keeps its DLLs. The
/// links in each Windows name the files by place, so they lead to the new
/// ones at once. Returns what is here now (installed()).
pub fn download(cfg: &Config, fetcher: Fetcher, say: &dyn Fn(&str)) -> Result<Option<Json>> {
    let home = folder(cfg);
    {
        let _lock = locked(cfg)?;
        let found = latest(fetcher)?;
        if let Some(have) = installed(cfg) {
            if have.get("name").and_then(Json::as_str) == Some(found.name.as_str()) {
                return Ok(Some(have));
            }
        }
        let size = if found.size != 0 { format!(" ({} MB)", found.size >> 20) } else { String::new() };
        say(&format!("Downloading the DirectX shader compiler {}{size}...", found.name));
        let body = releases::download(&found, fetcher)?;
        let work = util::with_suffix_name(&home, ".new");
        let old = util::with_suffix_name(&home, ".old");
        util::rmtree(&work);
        let result = (|| -> Result<()> {
            let arches = unpack(&body, &work)?;
            util::write_json(
                work.join(RELEASE),
                &json!({"name": found.name, "asset": found.asset, "sha256": found.sha256,
                        "arches": arches, "date": util::now_secs()}),
            )?;
            util::rmtree(&old);
            if util::exists(&home) {
                fs::rename(&home, &old)?;
            }
            fs::rename(&work, &home)?;
            Ok(())
        })();
        util::rmtree(&work);
        util::rmtree(&old);
        result?;
        let _ = fs::remove_file(failure_file(cfg));
    }
    Ok(installed(cfg))
}

fn failure_file(cfg: &Config) -> PathBuf {
    cfg.shared_state.join("dxc-failed.json")
}

/// Why the last download failed, while it still keeps runs from trying.
pub fn failure(cfg: &Config) -> String {
    failure_in(&failure_file(cfg), RETRY_AFTER)
}

/// The error noted in a failure file, while it is younger than retry_after.
pub fn failure_in(file: &Path, retry_after: f64) -> String {
    let failed = util::read_obj(file);
    if util::now() - util::num(&failed, "time") < retry_after {
        failed.get("error").map(util::py_str).unwrap_or_default()
    } else {
        String::new()
    }
}

/// Notes a failed download: {time, error}.
pub fn note_failure(file: &Path, error: &str) {
    let _ = util::write_json(file, &json!({"time": util::now_secs(), "error": error}));
}

// ---------- In each Windows ----------

/// What Wine notes the prefix as at the top of system.reg: win64, win32 or
/// arm64, or '' before there is one.
pub fn prefix_arch(cfg: &Config) -> String {
    let Ok(f) = File::open(cfg.prefix.join("system.reg")) else { return String::new() };
    let mut bytes = Vec::new();
    if f.take(4096 * 4).read_to_end(&mut bytes).is_err() {
        return String::new();
    }
    let head: String = util::lossy(&bytes).chars().take(4096).collect();
    static R: OnceLock<Regex> = OnceLock::new();
    let re = R.get_or_init(|| Regex::new(r"(?m)^#arch=(\w+)").unwrap());
    re.captures(&head).map(|c| c[1].to_lowercase()).unwrap_or_default()
}

/// [(one of Windows' system folders, the architecture it holds)]: system32
/// is the system's own kind (64-bit, but 32-bit in a 32-bit Windows), and
/// syswow64 holds what 32-bit programs load.
pub fn targets(cfg: &Config) -> Vec<(PathBuf, String)> {
    let windows = cfg.drive_c().join("windows");
    let arch = prefix_arch(cfg);
    if arch == "win32" {
        return vec![(windows.join("system32"), "x86".into())];
    }
    vec![
        (windows.join("system32"), if arch == "arm64" { "arm64" } else { "x64" }.into()),
        (windows.join("syswow64"), "x86".into()),
    ]
}

/// {name in lower case: the name as it is}: Windows doesn't mind case, so a
/// program's DXCompiler.dll is the same file as dxcompiler.dll. None when the
/// folder can't be read.
pub fn names(directory: &Path) -> Option<BTreeMap<String, String>> {
    let entries = fs::read_dir(directory).ok()?;
    let mut found: Vec<String> = entries.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().into_owned()).collect();
    found.sort();
    Some(found.into_iter().map(|name| (name.to_lowercase(), name)).collect())
}

/// Whether a file is a link with one of these names that leads into home,
/// or one left pointing at nothing.
pub fn ours_in(home: &Path, known: &[&str], path: &Path) -> bool {
    let text = util::pstr(path);
    if !known.contains(&util::file_name(&text).to_lowercase().as_str()) || !util::is_link(path) {
        return false;
    }
    let Ok(read) = fs::read_link(path) else { return false };
    let target = Path::new(&util::dirname(&text)).join(read);
    let home = util::real(home);
    util::real(&target).starts_with(&format!("{home}/")) || !util::exists(path)
}

/// Whether a file in Windows' folders is one of these links: one into the
/// download, or one of theirs left pointing at nothing.
pub fn ours(cfg: &Config, path: &Path) -> bool {
    ours_in(&folder(cfg), &NAMES, path)
}

/// A new link takes the old one's place in one step.
pub fn replace_with_link(directory: &Path, name: &str, source: &Path) -> std::io::Result<()> {
    let fresh = directory.join(format!(".{name}.windows-like"));
    match fs::remove_file(&fresh) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(e),
        _ => {}
    }
    symlink(source, &fresh)?;
    fs::rename(&fresh, directory.join(name))
}

/// Links the downloaded DLLs into Windows' system folders where there is
/// no file of the name yet: one a program or the user put there stays. Returns
/// the links made or changed.
pub fn link(cfg: &Config) -> Vec<String> {
    let home = folder(cfg);
    let mut made = Vec::new();
    for (directory, arch) in targets(cfg) {
        let Some(names) = names(&directory) else { continue };
        for name in NAMES {
            let source = home.join(&arch).join(name);
            if !util::is_file(&source) {
                continue;
            }
            let there = names.get(name).map(|n| directory.join(n));
            if let Some(there) = &there {
                if !ours(cfg, there) {
                    continue;
                }
                if util::file_name(there) == name
                    && fs::read_link(there).map(|t| util::pstr(t) == util::pstr(&source)).unwrap_or(false)
                {
                    continue;
                }
            }
            let done = (|| -> std::io::Result<()> {
                if let Some(there) = &there {
                    if util::file_name(there) != name {
                        fs::remove_file(there)?;
                    }
                }
                replace_with_link(&directory, name, &source)
            })();
            if done.is_ok() {
                made.push(util::pstr(directory.join(name)));
            }
        }
    }
    made
}

/// Removes the links from this Windows. Returns the ones removed.
pub fn withdraw(cfg: &Config) -> Vec<String> {
    let mut removed = Vec::new();
    for (directory, _) in targets(cfg) {
        for (lower, name) in names(&directory).unwrap_or_default() {
            let path = directory.join(&name);
            if NAMES.contains(&lower.as_str()) && ours(cfg, &path) && fs::remove_file(&path).is_ok() {
                removed.push(util::pstr(&path));
            }
        }
    }
    removed
}

/// The links this Windows has that lead to the download.
pub fn linked(cfg: &Config) -> Vec<String> {
    let mut found = Vec::new();
    for (directory, _) in targets(cfg) {
        for (lower, name) in names(&directory).unwrap_or_default() {
            let path = directory.join(&name);
            if NAMES.contains(&lower.as_str()) && ours(cfg, &path) && util::exists(&path) {
                found.push(util::pstr(&path));
            }
        }
    }
    found.sort();
    found
}

/// Before a launch: the links in this Windows when the setting is on
/// (downloading the first time), and gone when it is off. A download that
/// fails is noted in the log and the program runs without; the next try is
/// RETRY_AFTER on. Returns whether the links are there.
pub fn provide(cfg: &Config, progress: Option<&mut Progress>, log: Option<&File>, say: &dyn Fn(&str), fetcher: Fetcher) -> bool {
    if !enabled(cfg) {
        withdraw(cfg);
        return false;
    }
    if installed(cfg).is_none() {
        if !failure(cfg).is_empty() {
            return false;
        }
        if let Some(progress) = progress {
            progress.begin("downloading", "Downloading the DirectX shader compiler…", "Once only: about 30 MB.", None);
        }
        if let Err(error) = download(cfg, fetcher, say) {
            note_failure(&failure_file(cfg), error.message());
            say(&format!("The DirectX shader compiler could not be downloaded ({error}); running without it."));
            if let Some(mut log) = log {
                let _ = log.write_all(format!("DirectX shader compiler: {error}\n").as_bytes());
            }
            return false;
        }
    }
    link(cfg);
    !linked(cfg).is_empty()
}

/// {enabled, version, folder, linked, error} for this Windows.
pub fn status(cfg: &Config) -> Json {
    let have = installed(cfg);
    json!({
        "enabled": enabled(cfg),
        "version": have.as_ref().map(|h| h.get("name").cloned().unwrap_or(json!(""))).unwrap_or(json!("")),
        "folder": util::pstr(folder(cfg)),
        "linked": linked(cfg),
        "error": if have.is_some() { String::new() } else { failure(cfg) },
    })
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::testing::Sandbox;
    use std::cell::RefCell;
    use std::os::unix::fs::symlink;

    pub(crate) const SYSTEM_REG: &str = "WINE REGISTRY Version 2\n;; All keys relative to \\\\Machine\n\n#arch=win64\n\n[Software\\\\7-Zip] 1796382370\n#time=1dc65c1b2a3c4d0\n\"Path\"=\"C:\\\\Program Files\\\\7-Zip\\\\\"\n";

    /// Whether archives can be unpacked here: bsdtar, or tar and unzip. A
    /// test that needs it says so and passes when they aren't there.
    pub(crate) fn can_unpack() -> bool {
        let ok = util::which("bsdtar", None).is_some()
            || (util::which("tar", None).is_some() && util::which("unzip", None).is_some());
        if !ok {
            eprintln!("note: neither bsdtar nor tar and unzip are here; skipping a test that unpacks archives");
        }
        ok
    }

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
        let tail = pad4(6 + body.len());
        out.extend(body);
        out.extend(vec![0; tail]);
        out
    }

    /// A PE file with nothing in it but a version resource.
    pub(crate) fn tiny_exe(strings: &[(&str, &str)], machine: u16) -> Vec<u8> {
        let mut pairs = Vec::new();
        for (k, v) in strings {
            let mut value = utf16(v);
            value.extend([0, 0]);
            pairs.extend(node(k, &value, &[], 1, None));
        }
        let table = node("040904B0", &[], &pairs, 1, None);
        let mut fixed = vec![0xbd, 0x04, 0xef, 0xfe];
        fixed.extend([0; 48]);
        let version = node("VS_VERSION_INFO", &fixed, &node("StringFileInfo", &[], &table, 1, None), 0, Some(52));
        let rva: u32 = 0x1000;
        let directory = |entry_id: u32, offset: u32, leaf: bool| {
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
        for v in [rva + 88, version.len() as u32, 0, 0] {
            resources.extend(v.to_le_bytes());
        }
        resources.extend(&version);
        let mut optional = 0x20bu16.to_le_bytes().to_vec();
        optional.extend([0; 110 + 16]);
        optional.extend(rva.to_le_bytes());
        optional.extend((resources.len() as u32).to_le_bytes());
        optional.extend([0; 13 * 8]);
        let mut coff = Vec::new();
        coff.extend(machine.to_le_bytes());
        coff.extend(1u16.to_le_bytes());
        coff.extend([0; 12]);
        coff.extend((optional.len() as u16).to_le_bytes());
        coff.extend(0x22u16.to_le_bytes());
        let mut section = b".rsrc\0\0\0".to_vec();
        for v in [resources.len() as u32, rva, resources.len() as u32, 0x400] {
            section.extend(v.to_le_bytes());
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
        for &b in data {
            crc ^= b as u32;
            for _ in 0..8 {
                crc = if crc & 1 != 0 { (crc >> 1) ^ 0xedb8_8320 } else { crc >> 1 };
            }
        }
        !crc
    }

    /// A zip of stored files, made on Unix, as Python's zipfile makes one.
    pub(crate) fn zip_of(files: &[(String, Vec<u8>)]) -> Vec<u8> {
        let (mut out, mut central) = (Vec::new(), Vec::new());
        for (name, data) in files {
            let offset = out.len() as u32;
            let (crc, size) = (crc32(data), data.len() as u32);
            let common = |v: &mut Vec<u8>| {
                v.extend(20u16.to_le_bytes());
                v.extend(0u16.to_le_bytes()); // flags
                v.extend(0u16.to_le_bytes()); // stored
                v.extend(0u16.to_le_bytes()); // time
                v.extend(0x21u16.to_le_bytes()); // 1980-01-01
                v.extend(crc.to_le_bytes());
                v.extend(size.to_le_bytes());
                v.extend(size.to_le_bytes());
                v.extend((name.len() as u16).to_le_bytes());
                v.extend(0u16.to_le_bytes()); // extra
            };
            out.extend(0x0403_4b50u32.to_le_bytes());
            common(&mut out);
            out.extend(name.as_bytes());
            out.extend(data);
            central.extend(0x0201_4b50u32.to_le_bytes());
            central.extend((3u16 << 8 | 20).to_le_bytes());
            common(&mut central);
            central.extend([0; 6]); // comment, disk, internal attributes
            central.extend((0o100644u32 << 16).to_le_bytes());
            central.extend(offset.to_le_bytes());
            central.extend(name.as_bytes());
        }
        let (at, size) = (out.len() as u32, central.len() as u32);
        out.extend(central);
        out.extend(0x0605_4b50u32.to_le_bytes());
        out.extend([0; 4]);
        out.extend((files.len() as u16).to_le_bytes());
        out.extend((files.len() as u16).to_le_bytes());
        out.extend(size.to_le_bytes());
        out.extend(at.to_le_bytes());
        out.extend([0; 2]);
        out
    }

    /// A release zip as Microsoft makes it: backslashes in the names, the two
    /// DLLs and dxc.exe per architecture, licences and headers.
    pub(crate) fn dxc_zip(machines: &[(&str, u16)]) -> Vec<u8> {
        let mut files = Vec::new();
        for (arch, machine) in machines {
            for name in ["dxc.exe", "dxcompiler.dll", "dxil.dll"] {
                files.push((format!("bin\\{arch}\\{name}"), tiny_exe(&[("OriginalFilename", name)], *machine)));
            }
        }
        files.push(("inc\\dxcapi.h".into(), b"// header".to_vec()));
        files.push(("LICENSE-MS.txt".into(), b"licence".to_vec()));
        zip_of(&files)
    }

    pub(crate) const MACHINES: [(&str, u16); 3] = [("x64", 0x8664), ("x86", 0x14c), ("arm64", 0xaa64)];

    /// Writes the settings file's compatibility settings; the Config that reads them.
    pub(crate) fn settings(sb: &Sandbox, compat: Json) -> Config {
        fs::write(sb.home.join("settings.json"), json!({"compatibility": compat}).to_string()).unwrap();
        sb.cfg()
    }

    /// What a layer leaves behind: real folders where the links will be.
    pub(crate) fn fake_prefix(cfg: &Config) {
        let c = cfg.drive_c();
        for folder in ["Program Files/Common Files", "Program Files (x86)", "ProgramData/Microsoft/Windows/Start Menu/Programs",
                       "windows/system32", "users/Public/Desktop"] {
            fs::create_dir_all(c.join(folder)).unwrap();
        }
        fs::write(cfg.prefix.join("system.reg"), SYSTEM_REG).unwrap();
        fs::create_dir_all(cfg.prefix.join("dosdevices")).unwrap();
        symlink("../drive_c", cfg.prefix.join("dosdevices/c:")).unwrap();
        symlink("/", cfg.prefix.join("dosdevices/z:")).unwrap();
    }

    /// GitHub, as far as the shader compiler's download asks it: the API's
    /// latest release, and the archive. published is the checksum it shows
    /// (None: the archive's own, '': none).
    pub(crate) struct FakeDxcRelease {
        pub archive: Vec<u8>,
        pub published: Option<String>,
        pub calls: RefCell<Vec<String>>,
    }

    pub(crate) const TAG: &str = "v1.10.2611";

    impl FakeDxcRelease {
        pub fn new(archive: Option<Vec<u8>>, published: Option<&str>) -> FakeDxcRelease {
            FakeDxcRelease {
                archive: archive.unwrap_or_else(|| dxc_zip(&MACHINES)),
                published: published.map(String::from),
                calls: RefCell::new(Vec::new()),
            }
        }

        pub fn release(&self) -> Vec<u8> {
            let digest = self.published.clone().unwrap_or_else(|| util::sha256_hex(&self.archive));
            json!({"tag_name": TAG, "assets": [
                {"name": "linux_dxc_2026_11_25.x86_x64.tar.gz", "browser_download_url": "https://x/linux.tar.gz", "size": 1},
                {"name": "dxc_2026_11_26.zip", "browser_download_url": "https://x/dxc.zip", "size": self.archive.len(),
                 "digest": if digest.is_empty() { Json::Null } else { json!(format!("sha256:{digest}")) }},
                {"name": "pdb_2026_11_26.zip", "browser_download_url": "https://x/pdb.zip", "size": 1}]})
            .to_string()
            .into_bytes()
        }

        pub fn fetch(&self, url: &str, _timeout: f64) -> Result<(String, Vec<u8>)> {
            self.calls.borrow_mut().push(url.to_string());
            if url.ends_with("/releases/latest") && url.contains("api.github.com") {
                return Ok((url.into(), self.release()));
            }
            if url == "https://x/dxc.zip" {
                return Ok((url.into(), self.archive.clone()));
            }
            Err(Error::Os(format!("offline: {url}")))
        }
    }

    fn quiet(_: &str) {}

    fn dlls(cfg: &Config, arch: &str) -> Vec<PathBuf> {
        NAMES.iter().map(|name| folder(cfg).join(arch).join(name)).collect()
    }

    fn listed(dir: &Path) -> Vec<String> {
        util::list_dir(dir).unwrap()
    }

    #[test]
    fn download_keeps_the_dlls_of_each_architecture() {
        if !can_unpack() {
            return;
        }
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        let fake = FakeDxcRelease::new(None, None);
        let fetcher = |u: &str, t: f64| fake.fetch(u, t);
        let have = download(&cfg, &fetcher, &quiet).unwrap().unwrap();
        assert_eq!((util::s(&have, "name"), util::s(&have, "asset"), util::strings(&have, "arches")),
                   (TAG.to_string(), "dxc_2026_11_26.zip".to_string(), vec!["x64".to_string(), "x86".into(), "arm64".into()]));
        assert_eq!(folder(&cfg), sb.home.join(".local/share/omarchy-windows-like/dxc"));
        for arch in ["x64", "x86", "arm64"] {
            for path in dlls(&cfg, arch) {
                assert_eq!(pe::info(&path, false).unwrap().arch, arch);
            }
        }
        assert!(folder(&cfg).join("LICENSE-MS.txt").is_file());
        // Only what Windows programs load: no compiler, headers or libraries.
        assert_eq!(listed(&folder(&cfg)), ["LICENSE-MS.txt", "arm64", "release.json", "x64", "x86"]);
        assert_eq!(listed(&folder(&cfg).join("x64")), ["dxcompiler.dll", "dxil.dll"]);
        // The same release again: asked about, not downloaded.
        fake.calls.borrow_mut().clear();
        assert_eq!(util::s(&download(&cfg, &fetcher, &quiet).unwrap().unwrap(), "name"), TAG);
        assert!(!fake.calls.borrow().contains(&"https://x/dxc.zip".to_string()));
    }

    #[test]
    fn a_download_that_doesnt_check_out_is_thrown_away() {
        if !can_unpack() {
            return;
        }
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        let fake = FakeDxcRelease::new(None, Some(&"0".repeat(64)));
        assert!(matches!(download(&cfg, &|u: &str, t: f64| fake.fetch(u, t), &quiet), Err(Error::Os(_))));
        assert!(installed(&cfg).is_none());
        assert!(!folder(&cfg).exists());
        // A 64-bit DLL where the 32-bit one should be.
        let fake = FakeDxcRelease::new(Some(dxc_zip(&[("x64", 0x8664), ("x86", 0x8664)])), None);
        assert!(matches!(download(&cfg, &|u: &str, t: f64| fake.fetch(u, t), &quiet), Err(Error::Os(_))));
        assert!(!folder(&cfg).exists());
    }

    #[test]
    fn the_release_page_when_the_api_wont_answer() {
        let page = format!(
            r#"<li><a href="/microsoft/DirectXShaderCompiler/releases/download/{TAG}/dxc_2026_11_26.zip" rel="nofollow">
      <span class="text-bold">dxc_2026_11_26.zip</span></a>
      <span class="Truncate-text">sha256:{a}</span></li>
      <li><a href="/microsoft/DirectXShaderCompiler/releases/download/{TAG}/pdb_2026_11_26.zip">pdb</a>
      <span class="Truncate-text">sha256:{b}</span></li>"#,
            a = "a".repeat(64),
            b = "b".repeat(64)
        );
        let web = |url: &str, _t: f64| -> Result<(String, Vec<u8>)> {
            if url.contains("api.github.com") {
                return Err(Error::Os("HTTP Error 403: rate limit exceeded".into()));
            }
            if url.ends_with("/releases/latest") {
                return Ok((format!("https://github.com/microsoft/DirectXShaderCompiler/releases/tag/{TAG}"), b"<html>".to_vec()));
            }
            if url.ends_with(&format!("/releases/expanded_assets/{TAG}")) {
                return Ok((url.into(), page.clone().into_bytes()));
            }
            Err(Error::Os("offline".into()))
        };
        let found = latest(&web).unwrap();
        assert_eq!(found, Found {
            name: TAG.into(), asset: "dxc_2026_11_26.zip".into(), sha256: "a".repeat(64), size: 0,
            url: format!("https://github.com/microsoft/DirectXShaderCompiler/releases/download/{TAG}/dxc_2026_11_26.zip"),
        });
        // The API answering without a checksum: the page supplies one.
        let without = FakeDxcRelease::new(None, Some(""));
        let mixed = |url: &str, t: f64| {
            if url.contains("api.github.com") { Ok((url.to_string(), without.release())) } else { web(url, t) }
        };
        assert_eq!(latest(&mixed).unwrap().sha256, "a".repeat(64));
        // Nobody answering at all.
        assert!(matches!(latest(&|_: &str, t: f64| web("https://offline", t)), Err(Error::Os(_))));
    }

    /// A prefix with syswow64, and the compiler downloaded.
    fn linked_prefix(cfg: &Config, fake: &FakeDxcRelease) -> (PathBuf, PathBuf) {
        fake_prefix(cfg);
        fs::create_dir(cfg.drive_c().join("windows/syswow64")).unwrap();
        download(cfg, &|u: &str, t: f64| fake.fetch(u, t), &quiet).unwrap();
        (cfg.drive_c().join("windows/system32"), cfg.drive_c().join("windows/syswow64"))
    }

    fn readlink(path: &Path) -> String {
        util::pstr(fs::read_link(path).unwrap())
    }

    #[test]
    fn linked_into_windows_own_system_folders() {
        if !can_unpack() {
            return;
        }
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        let (system32, syswow64) = linked_prefix(&cfg, &FakeDxcRelease::new(None, None));
        // A program put its own 32-bit dxil.dll in syswow64: it stays as it is.
        fs::write(syswow64.join("DXIL.dll"), "theirs").unwrap();
        let mut made = link(&cfg);
        made.sort();
        let mut wanted = vec![util::pstr(system32.join("dxcompiler.dll")), util::pstr(system32.join("dxil.dll")),
                              util::pstr(syswow64.join("dxcompiler.dll"))];
        wanted.sort();
        assert_eq!(made, wanted);
        assert_eq!(readlink(&system32.join("dxcompiler.dll")), util::pstr(&dlls(&cfg, "x64")[0]));
        assert_eq!(readlink(&syswow64.join("dxcompiler.dll")), util::pstr(&dlls(&cfg, "x86")[0]));
        assert_eq!(fs::read_to_string(syswow64.join("DXIL.dll")).unwrap(), "theirs");
        assert!(!util::lexists(syswow64.join("dxil.dll")));
        assert!(link(&cfg).is_empty());
        assert_eq!(linked(&cfg).len(), 3);
        assert_eq!(listed(&system32), ["dxcompiler.dll", "dxil.dll"]);
        // A link left leading nowhere is put right.
        fs::remove_file(system32.join("dxil.dll")).unwrap();
        symlink("/nowhere/dxil.dll", system32.join("dxil.dll")).unwrap();
        assert_eq!(link(&cfg), [util::pstr(system32.join("dxil.dll"))]);
        // Taken out again: only the links.
        assert_eq!(withdraw(&cfg).len(), 3);
        assert!(listed(&system32).is_empty());
        assert_eq!(listed(&syswow64), ["DXIL.dll"]);
    }

    #[test]
    fn a_32_bit_windows_gets_the_32_bit_ones() {
        if !can_unpack() {
            return;
        }
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        linked_prefix(&cfg, &FakeDxcRelease::new(None, None));
        fs::write(cfg.prefix.join("system.reg"), SYSTEM_REG.replace("#arch=win64", "#arch=win32")).unwrap();
        assert_eq!(targets(&cfg), [(cfg.drive_c().join("windows/system32"), "x86".to_string())]);
        link(&cfg);
        assert_eq!(readlink(&cfg.drive_c().join("windows/system32/dxil.dll")), util::pstr(&dlls(&cfg, "x86")[1]));
    }

    #[test]
    fn before_a_launch() {
        if !can_unpack() {
            return;
        }
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        let fake = FakeDxcRelease::new(None, None);
        let fetcher = |u: &str, t: f64| fake.fetch(u, t);
        let (system32, _) = linked_prefix(&cfg, &fake);
        fs::remove_dir_all(folder(&cfg)).unwrap();
        // Downloaded the first time (the setup window is runner's: not here).
        assert!(provide(&cfg, None, None, &quiet, &fetcher));
        assert!(system32.join("dxcompiler.dll").exists());
        // Turned off, the links go.
        let cfg = settings(&sb, json!({"shaderCompiler": false}));
        assert!(!provide(&cfg, None, None, &quiet, &fetcher));
        assert!(!util::lexists(system32.join("dxcompiler.dll")));
        assert_eq!(status(&cfg)["enabled"], json!(false));
    }

    #[test]
    fn a_failed_download_lets_runs_go_on_and_waits_to_try_again() {
        if !can_unpack() {
            return;
        }
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        fake_prefix(&cfg);
        let tried = RefCell::new(Vec::new());
        let offline = |url: &str, _t: f64| -> Result<(String, Vec<u8>)> {
            tried.borrow_mut().push(url.to_string());
            Err(Error::Os("offline".into()))
        };
        let notes = RefCell::new(Vec::<String>::new());
        assert!(!provide(&cfg, None, None, &|t: &str| notes.borrow_mut().push(t.into()), &offline));
        assert!(notes.borrow().first().map(|n| n.contains("offline")).unwrap_or(false));
        let asked = tried.borrow().len();
        assert!(!provide(&cfg, None, None, &quiet, &offline));
        assert_eq!(tried.borrow().len(), asked);
        assert!(status(&cfg)["error"].as_str().unwrap().contains("offline"));
        // An hour on, it is tried again; and a download that works clears the note.
        let failed = cfg.shared_state.join("dxc-failed.json");
        fs::write(&failed, json!({"time": util::now() - RETRY_AFTER - 1.0, "error": "offline"}).to_string()).unwrap();
        let fake = FakeDxcRelease::new(None, None);
        assert!(provide(&cfg, None, None, &quiet, &|u: &str, t: f64| fake.fetch(u, t)));
        assert!(!failed.exists());
        assert_eq!(status(&cfg)["error"], json!(""));
    }
}
