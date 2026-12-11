//! DirectX through Vulkan under the Wine layers: DXVK (Direct3D 8 to 11) and
//! VKD3D-Proton (Direct3D 12), the two Proton itself is built with, downloaded
//! once from their GitHub releases and linked into each Windows system's
//! system32 and syswow64 in place of Wine's own, with the DLL overrides that
//! make Wine load them.
//!
//! Proton brings both and puts them in place itself, so under Proton nothing
//! here is done. Under plain Wine, Direct3D 8 to 11 would otherwise be drawn
//! through OpenGL (wined3d) and Direct3D 12 through Wine's vkd3d, which has
//! neither ray tracing nor most of shader model 6. compatibility.directxVulkan
//! turns it off; the links go at the next run, and Wine's own are used again.
use std::collections::{BTreeSet, HashMap};
use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};

use regex::Regex;

use crate::config::Config;
use crate::dxc;
use crate::layers::Resolved;
use crate::pe;
use crate::releases;
use crate::runner::Progress;
use crate::util::{self, json, Error, Fetcher, Json, Obj, Result};

/// One of the two: (key, GitHub repository, asset pattern, DLLs, label).
pub struct Component {
    pub key: &'static str,
    pub repository: &'static str,
    pub asset: &'static str,
    pub dlls: &'static [&'static str],
    pub label: &'static str,
}

pub const COMPONENTS: [Component; 2] = [
    Component { key: "dxvk", repository: "doitsujin/dxvk", asset: r"^dxvk-[\d.]+\.tar\.gz$",
                dlls: &["d3d8", "d3d9", "d3d10core", "d3d11", "dxgi"], label: "DXVK" },
    Component { key: "vkd3d-proton", repository: "HansKristian-Work/vkd3d-proton", asset: r"^vkd3d-proton-[\d.]+\.tar\.zst$",
                dlls: &["d3d12", "d3d12core"], label: "VKD3D-Proton" },
];
/// The folders in their archives, by the architecture pe names.
pub const ARCH_FOLDERS: [(&str, &[&str]); 2] = [("x64", &["x64"]), ("x86", &["x32", "x86"])];
pub const NAMES: [&str; 7] = ["d3d8.dll", "d3d9.dll", "d3d10core.dll", "d3d11.dll", "dxgi.dll", "d3d12.dll", "d3d12core.dll"];
pub const RELEASE: &str = "release.json";
pub const RETRY_AFTER: f64 = 3600.0;
pub const LARGEST: u64 = 256 << 20;

fn component(key: &str) -> Option<&'static Component> {
    COMPONENTS.iter().find(|c| c.key == key)
}

/// A component's label ("DXVK"), '' for none of them.
pub fn label(key: &str) -> &'static str {
    component(key).map(|c| c.label).unwrap_or("")
}

/// Where the downloads are kept: one copy for every Windows.
pub fn folder(cfg: &Config) -> PathBuf {
    match cfg.env.get("OWL_VULKAN_DIR").filter(|v| !v.is_empty()) {
        Some(dir) => util::norm(dir),
        None => cfg.data.join("vulkan"),
    }
}

pub fn enabled(cfg: &Config) -> bool {
    cfg.flag("directxVulkan", true)
}

/// What is downloaded of one component, {name, asset, sha256, date}, or
/// None when it isn't (all) here.
pub fn installed(cfg: &Config, name: &str) -> Option<Json> {
    let home = folder(cfg).join(name);
    let meta = util::read_json(home.join(RELEASE))?;
    let c = component(name)?;
    if !meta.is_object() {
        return None;
    }
    if !ARCH_FOLDERS.iter().all(|(arch, _)| c.dlls.iter().all(|dll| util::is_file(home.join(arch).join(format!("{dll}.dll"))))) {
        return None;
    }
    Some(meta)
}

pub fn complete(cfg: &Config) -> bool {
    COMPONENTS.iter().all(|c| installed(cfg, c.key).is_some())
}

// ---------- Downloading ----------

/// The DLLs of each architecture out of a release's tar (its bytes, any
/// compression), each checked to be a Windows DLL for that architecture.
pub fn unpack(archive: &[u8], work: &Path, dlls: &[&str]) -> Result<()> {
    let mut wanted: HashMap<String, (&str, &str)> = HashMap::new();
    for (arch, names) in ARCH_FOLDERS {
        for name in names {
            for dll in dlls {
                wanted.insert(format!("{name}/{dll}.dll"), (arch, dll));
            }
        }
    }
    let mut found: BTreeSet<(&str, &str)> = BTreeSet::new();
    let (_temp, files) = dxc::unpack_bytes(archive, false)?;
    for (member, source, size) in files {
        let parts: Vec<&str> = member.split(['/', '\\']).collect();
        let key = parts[parts.len().saturating_sub(2)..].join("/").to_lowercase();
        let Some(&(arch, dll)) = wanted.get(&key) else { continue };
        if size > LARGEST {
            continue;
        }
        let target = work.join(arch).join(format!("{dll}.dll"));
        fs::create_dir_all(work.join(arch))?;
        fs::copy(&source, &target)?;
        if pe::info(&target, false)?.arch != arch {
            return Err(Error::Os(format!("{member} is not a {arch} Windows DLL.")));
        }
        found.insert((arch, dll));
    }
    let mut missing = Vec::new();
    for (arch, _) in ARCH_FOLDERS {
        for dll in dlls {
            if !found.contains(&(arch, *dll)) {
                missing.push(format!("{arch}/{dll}.dll"));
            }
        }
    }
    if !missing.is_empty() {
        return Err(Error::Os(format!("The release lacks {}.", missing.join(", "))));
    }
    Ok(())
}

fn locked(cfg: &Config) -> Result<util::Lock> {
    fs::create_dir_all(&cfg.shared_state)?;
    Ok(util::Lock::exclusive(cfg.shared_state.join("vulkan.lock"))?)
}

/// Brings each component to its newest release, unless that is the one
/// here already. The links name the files by place, so they lead to the new
/// ones at once. Returns [(component key, release name)] in COMPONENTS' order.
pub fn download(cfg: &Config, fetcher: Fetcher, say: &dyn Fn(&str)) -> Result<Vec<(String, String)>> {
    let mut done = Vec::new();
    let _lock = locked(cfg)?;
    for component in &COMPONENTS {
        let name = component.key;
        let pattern = Regex::new(component.asset).expect("the asset patterns are sound");
        let found = releases::latest(component.repository, &pattern, fetcher)?
            .ok_or_else(|| Error::Lookup(format!("The latest {} release has no Windows build.", component.label)))?;
        if let Some(have) = installed(cfg, name) {
            if have.get("name").and_then(Json::as_str) == Some(found.name.as_str()) {
                done.push((name.to_string(), found.name.clone()));
                continue;
            }
        }
        let size = if found.size != 0 { format!(" ({} MB)", found.size >> 20) } else { String::new() };
        say(&format!("Downloading {} {}{size}...", component.label, found.name));
        let body = releases::download(&found, fetcher)?;
        let home = folder(cfg).join(name);
        let work = home.with_file_name(format!("{name}.new"));
        let old = home.with_file_name(format!("{name}.old"));
        util::rmtree(&work);
        let result = (|| -> Result<()> {
            fs::create_dir_all(&work)?;
            unpack(&body, &work, component.dlls)?;
            util::write_json(
                work.join(RELEASE),
                &json!({"name": found.name, "asset": found.asset, "sha256": found.sha256, "date": util::now_secs()}),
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
        done.push((name.to_string(), found.name.clone()));
    }
    let _ = fs::remove_file(failure_file(cfg));
    Ok(done)
}

fn failure_file(cfg: &Config) -> PathBuf {
    cfg.shared_state.join("vulkan-failed.json")
}

pub fn failure(cfg: &Config) -> String {
    dxc::failure_in(&failure_file(cfg), RETRY_AFTER)
}

// ---------- In each Windows ----------

pub fn source_for(cfg: &Config, dll: &str, arch: &str) -> Option<PathBuf> {
    COMPONENTS
        .iter()
        .find(|c| c.dlls.contains(&dll))
        .map(|c| folder(cfg).join(c.key).join(arch).join(format!("{dll}.dll")))
}

/// Whether a file in Windows' folders is one of these links: one into the
/// downloads, or one left pointing at nothing.
pub fn ours(cfg: &Config, path: &Path) -> bool {
    dxc::ours_in(&folder(cfg), &NAMES, path)
}

/// Where what a link took the place of is kept, to be put back.
fn kept(directory: &Path, name: &str) -> PathBuf {
    directory.join(format!(".{name}.windows-like-original"))
}

/// Links the DLLs into Windows' system folders in place of what is there:
/// Wine's placeholders for its own (kept aside: without them Wine finds its
/// own DLLs no more), or the copies a Proton left (Proton removes a link
/// before it copies its own back). Returns the links made.
pub fn link(cfg: &Config) -> Vec<String> {
    let mut made = Vec::new();
    for (directory, arch) in dxc::targets(cfg) {
        let Some(names) = dxc::names(&directory) else { continue };
        for name in NAMES {
            let dll = &name[..name.len() - 4];
            let Some(source) = source_for(cfg, dll, &arch) else { continue };
            if !util::is_file(&source) {
                continue;
            }
            let there = names.get(name).map(|n| directory.join(n));
            if let Some(there) = &there {
                if util::file_name(there) == name
                    && util::is_link(there)
                    && fs::read_link(there).map(|t| util::pstr(t) == util::pstr(&source)).unwrap_or(false)
                {
                    continue;
                }
            }
            let done = (|| -> std::io::Result<()> {
                if let Some(there) = &there {
                    if !ours(cfg, there) && !util::lexists(kept(&directory, name)) {
                        fs::rename(there, kept(&directory, name))?;
                    } else if util::file_name(there) != name {
                        fs::remove_file(there)?;
                    }
                }
                dxc::replace_with_link(&directory, name, &source)
            })();
            if done.is_ok() {
                made.push(util::pstr(directory.join(name)));
            }
        }
    }
    made
}

/// Removes the links and puts back what they took the place of.
pub fn withdraw(cfg: &Config) -> Vec<String> {
    let mut removed = Vec::new();
    for (directory, _) in dxc::targets(cfg) {
        for (lower, name) in dxc::names(&directory).unwrap_or_default() {
            let path = directory.join(&name);
            if !NAMES.contains(&lower.as_str()) || !ours(cfg, &path) {
                continue;
            }
            let done = (|| -> std::io::Result<()> {
                fs::remove_file(&path)?;
                let kept = kept(&directory, &lower);
                if util::lexists(&kept) {
                    fs::rename(&kept, directory.join(&lower))?;
                }
                Ok(())
            })();
            if done.is_ok() {
                removed.push(util::pstr(&path));
            }
        }
    }
    removed
}

pub fn linked(cfg: &Config) -> Vec<String> {
    let mut found = Vec::new();
    for (directory, _) in dxc::targets(cfg) {
        for (lower, name) in dxc::names(&directory).unwrap_or_default() {
            let path = directory.join(&name);
            if NAMES.contains(&lower.as_str()) && ours(cfg, &path) && util::exists(&path) {
                found.push(util::pstr(&path));
            }
        }
    }
    found.sort();
    found
}

/// The WINEDLLOVERRIDES entry that makes Wine load these (native first),
/// for a Wine layer when they are on and downloaded; '' otherwise.
pub fn overrides(cfg: &Config, resolved: &Resolved) -> String {
    if resolved.kind != "wine" || !enabled(cfg) || !complete(cfg) {
        return String::new();
    }
    let dlls: Vec<&str> = NAMES.iter().map(|n| &n[..n.len() - 4]).collect();
    format!("{}=n,b", dlls.join(","))
}

/// Before a launch under a Wine layer: the links in place when the setting
/// is on (downloading the first time), gone when it is off. Under Proton
/// nothing: it puts its own in place. A failed download is noted and the
/// program runs on Wine's own; the next try is RETRY_AFTER on.
pub fn provide(cfg: &Config, resolved: &Resolved, progress: Option<&mut Progress>, log: Option<&File>, say: &dyn Fn(&str), fetcher: Fetcher) -> bool {
    if resolved.kind != "wine" {
        return false;
    }
    if !enabled(cfg) {
        withdraw(cfg);
        return false;
    }
    if !complete(cfg) {
        if !failure(cfg).is_empty() {
            return false;
        }
        if let Some(progress) = progress {
            progress.begin("downloading", "Downloading DXVK and VKD3D-Proton…", "Once only: about 25 MB.", None);
        }
        if let Err(error) = download(cfg, fetcher, say) {
            dxc::note_failure(&failure_file(cfg), error.message());
            say(&format!("DXVK and VKD3D-Proton could not be downloaded ({error}); running on Wine's own Direct3D."));
            if let Some(mut log) = log {
                let _ = log.write_all(format!("DXVK and VKD3D-Proton: {error}\n").as_bytes());
            }
            return false;
        }
    }
    link(cfg);
    !linked(cfg).is_empty()
}

pub fn status(cfg: &Config) -> Json {
    let mut versions = Obj::new();
    for c in &COMPONENTS {
        let name = installed(cfg, c.key).and_then(|h| h.get("name").cloned()).unwrap_or(json!(""));
        versions.insert(c.key.to_string(), name);
    }
    json!({
        "enabled": enabled(cfg),
        "versions": versions,
        "folder": util::pstr(folder(cfg)),
        "linked": linked(cfg),
        "error": if complete(cfg) { String::new() } else { failure(cfg) },
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dxc::tests::{can_unpack, fake_prefix, settings, tiny_exe};
    use crate::layers;
    use crate::testing::Sandbox;
    use std::cell::RefCell;
    use std::process::{Command, Stdio};

    /// A ustar archive of regular files.
    fn tar_of(files: &[(String, Vec<u8>)]) -> Vec<u8> {
        let mut out = Vec::new();
        for (name, data) in files {
            let mut head = [0u8; 512];
            head[..name.len()].copy_from_slice(name.as_bytes());
            let field = |head: &mut [u8; 512], at: usize, text: String| head[at..at + text.len()].copy_from_slice(text.as_bytes());
            field(&mut head, 100, "0000644\0".into());
            field(&mut head, 108, "0000000\0".into());
            field(&mut head, 116, "0000000\0".into());
            field(&mut head, 124, format!("{:011o}\0", data.len()));
            field(&mut head, 136, format!("{:011o}\0", 0));
            head[148..156].copy_from_slice(b"        ");
            head[156] = b'0';
            field(&mut head, 257, "ustar\0".into());
            field(&mut head, 263, "00".into());
            let sum: u32 = head.iter().map(|&b| b as u32).sum();
            field(&mut head, 148, format!("{sum:06o}\0 "));
            out.extend(head);
            out.extend(data);
            out.resize(out.len().div_ceil(512) * 512, 0);
        }
        out.extend([0u8; 1024]);
        out
    }

    /// Compressed with the program, when it is here (the unpacking tells
    /// compressions apart by their contents either way).
    fn compressed(data: Vec<u8>, program: &str) -> Vec<u8> {
        if util::which(program, None).is_none() {
            return data;
        }
        let mut child = Command::new(program).args(["-c", "-q"]).stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
        let mut stdin = child.stdin.take().unwrap();
        let writer = std::thread::spawn(move || stdin.write_all(&data));
        let out = child.wait_with_output().unwrap();
        writer.join().unwrap().unwrap();
        out.stdout
    }

    fn translator_tar(top: &str, arch_folders: &[&str], dlls: &[&str], program: &str) -> Vec<u8> {
        let machine = |folder: &str| if folder == "x64" { 0x8664 } else { 0x14c };
        let mut files = Vec::new();
        for folder in arch_folders {
            for dll in dlls {
                files.push((format!("{top}/{folder}/{dll}.dll"), tiny_exe(&[("OriginalFilename", dll)], machine(folder))));
            }
        }
        compressed(tar_of(&files), program)
    }

    /// GitHub for DXVK and VKD3D-Proton: each one's latest release and archive.
    struct FakeTranslatorReleases {
        tag: String,
        archives: Vec<(String, Vec<u8>, String)>,
        calls: RefCell<Vec<String>>,
    }

    impl FakeTranslatorReleases {
        fn new(tag: &str) -> FakeTranslatorReleases {
            let v = &tag[1..];
            let dxvk = translator_tar(&format!("dxvk-{v}"), &["x64", "x32"], COMPONENTS[0].dlls, "gzip");
            let vkd3d = translator_tar(&format!("vkd3d-proton-{v}"), &["x64", "x86"], COMPONENTS[1].dlls, "zstd");
            let archives = vec![(format!("dxvk-{v}.tar.gz"), dxvk), (format!("vkd3d-proton-{v}.tar.zst"), vkd3d)]
                .into_iter()
                .map(|(name, body)| {
                    let sha = util::sha256_hex(&body);
                    (name, body, sha)
                })
                .collect();
            FakeTranslatorReleases { tag: tag.into(), archives, calls: RefCell::new(Vec::new()) }
        }

        fn fetch(&self, url: &str, _timeout: f64) -> Result<(String, Vec<u8>)> {
            self.calls.borrow_mut().push(url.to_string());
            for (component, (asset, body, sha)) in COMPONENTS.iter().zip(&self.archives) {
                if url == format!("https://api.github.com/repos/{}/releases/latest", component.repository) {
                    let release = json!({"tag_name": self.tag, "assets": [
                        {"name": asset, "browser_download_url": format!("https://x/{asset}"), "size": body.len(), "digest": format!("sha256:{sha}")}]});
                    return Ok((url.into(), release.to_string().into_bytes()));
                }
                if url == format!("https://x/{asset}") {
                    return Ok((url.into(), body.clone()));
                }
            }
            Err(Error::Os(format!("offline: {url}")))
        }
    }

    fn quiet(_: &str) {}

    fn wine() -> Resolved {
        Resolved { name: "wine-11.23".into(), wine: Some("/usr/bin/wine".into()), ..Resolved::new("wine", "wine") }
    }

    fn proton() -> Resolved {
        Resolved { name: "UMU-Proton".into(), ..Resolved::new("proton", "proton") }
    }

    /// A prefix with Wine's placeholders for its own Direct3D.
    fn setup() -> (Sandbox, Config, PathBuf, PathBuf) {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        fake_prefix(&cfg);
        let (system32, syswow64) = (cfg.drive_c().join("windows/system32"), cfg.drive_c().join("windows/syswow64"));
        fs::create_dir(&syswow64).unwrap();
        for folder in [&system32, &syswow64] {
            for name in NAMES {
                fs::write(folder.join(name), "wine placeholder").unwrap();
            }
        }
        (sb, cfg, system32, syswow64)
    }

    fn readlink(path: &Path) -> String {
        util::pstr(fs::read_link(path).unwrap())
    }

    fn overrides_in(cfg: &Config, resolved: &Resolved) -> String {
        layers::build_env(cfg, resolved, None, 0, false, &[], &json!({})).get("WINEDLLOVERRIDES").cloned().unwrap_or_default()
    }

    #[test]
    fn download_link_and_put_back() {
        if !can_unpack() {
            return;
        }
        let (_sb, cfg, system32, syswow64) = setup();
        let fake = FakeTranslatorReleases::new("v3.2");
        let fetcher = |u: &str, t: f64| fake.fetch(u, t);
        assert_eq!(download(&cfg, &fetcher, &quiet).unwrap(),
                   [("dxvk".to_string(), "v3.2".to_string()), ("vkd3d-proton".to_string(), "v3.2".to_string())]);
        assert!(complete(&cfg));
        assert_eq!(pe::info(&folder(&cfg).join("dxvk/x86/d3d9.dll"), false).unwrap().arch, "x86");
        let made = link(&cfg);
        assert_eq!(made.len(), 14);
        assert_eq!(readlink(&system32.join("d3d12.dll")), util::pstr(folder(&cfg).join("vkd3d-proton/x64/d3d12.dll")));
        assert_eq!(readlink(&syswow64.join("dxgi.dll")), util::pstr(folder(&cfg).join("dxvk/x86/dxgi.dll")));
        // Wine's own are kept aside, and come back when the links go.
        assert_eq!(fs::read_to_string(system32.join(".d3d11.dll.windows-like-original")).unwrap(), "wine placeholder");
        assert!(link(&cfg).is_empty());
        assert_eq!(withdraw(&cfg).len(), 14);
        assert_eq!(fs::read_to_string(system32.join("d3d11.dll")).unwrap(), "wine placeholder");
        assert!(!util::list_dir(&system32).unwrap().iter().any(|n| n.contains("windows-like")));
        // The same release again is not downloaded again.
        fake.calls.borrow_mut().clear();
        download(&cfg, &fetcher, &quiet).unwrap();
        assert!(!fake.calls.borrow().iter().any(|c| c.starts_with("https://x/")));
    }

    #[test]
    fn only_under_wine_and_only_when_on() {
        if !can_unpack() {
            return;
        }
        let (sb, cfg, _, syswow64) = setup();
        let fake = FakeTranslatorReleases::new("v3.2");
        let fetcher = |u: &str, t: f64| fake.fetch(u, t);
        assert!(!provide(&cfg, &proton(), None, None, &quiet, &fetcher));
        assert!(fake.calls.borrow().is_empty());
        assert_eq!(overrides(&cfg, &wine()), "");
        assert!(provide(&cfg, &wine(), None, None, &quiet, &fetcher));
        assert_eq!(overrides(&cfg, &proton()), "");
        assert_eq!(overrides(&cfg, &wine()), "d3d8,d3d9,d3d10core,d3d11,dxgi,d3d12,d3d12core=n,b");
        assert!(overrides_in(&cfg, &wine()).contains("d3d12core=n,b"));
        assert!(!overrides_in(&cfg, &proton()).contains("d3d12"));
        // The user's own word on those DLLs wins.
        let cfg = settings(&sb, json!({"env": {"WINEDLLOVERRIDES": "d3d11=b"}}));
        assert_eq!(overrides_in(&cfg, &wine()), "d3d11=b;winemenubuilder.exe=d");
        let cfg = settings(&sb, json!({"directxVulkan": false}));
        assert!(!provide(&cfg, &wine(), None, None, &quiet, &fetcher));
        assert!(linked(&cfg).is_empty());
        assert_eq!(fs::read_to_string(syswow64.join("d3d9.dll")).unwrap(), "wine placeholder");
    }

    #[test]
    fn a_failed_download_runs_on_wines_own() {
        let (_sb, cfg, system32, _) = setup();
        let offline = |_: &str, _: f64| -> Result<(String, Vec<u8>)> { Err(Error::Os("offline".into())) };
        assert!(!provide(&cfg, &wine(), None, None, &quiet, &offline));
        assert!(status(&cfg)["error"].as_str().unwrap().contains("offline"));
        assert_eq!(fs::read_to_string(system32.join("d3d11.dll")).unwrap(), "wine placeholder");
    }

    #[test]
    fn a_dll_of_the_wrong_kind_is_refused() {
        if !can_unpack() {
            return;
        }
        let work = util::TempDir::new("owl-test-").unwrap();
        // 64-bit DLLs in the 32-bit folder.
        let mut files = Vec::new();
        for folder in ["x64", "x32"] {
            files.push((format!("dxvk-1/{folder}/d3d9.dll"), tiny_exe(&[], 0x8664)));
        }
        let error = unpack(&tar_of(&files), work.path(), &["d3d9"]).unwrap_err();
        assert_eq!(error.message(), "dxvk-1/x32/d3d9.dll is not a x86 Windows DLL.");
        let error = unpack(&tar_of(&files[..1]), &work.path().join("again"), &["d3d9"]).unwrap_err();
        assert_eq!(error.message(), "The release lacks x86/d3d9.dll.");
    }
}
