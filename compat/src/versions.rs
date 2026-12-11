//! The versions of each layer: what is on the machine, what could be
//! downloaded (Proton-GE and UMU-Proton from their GitHub releases), and
//! downloading and removing them.
use std::fs;
use std::path::{Path, PathBuf};

use indexmap::IndexMap;

use crate::config::Config;
use crate::layers::{self, System};
use crate::prefix;
use crate::util::{self, json, Error, Json, Obj, Result};
use crate::dxc;

/// GitHub's answer for a URL (its body).
pub type BytesFetcher<'a> = &'a dyn Fn(&str) -> Result<Vec<u8>>;

pub const REPOSITORIES: [(&str, &str); 2] = [("proton-ge", "GloriousEggroll/proton-ge-custom"), ("proton", "Open-Wine-Components/umu-proton")];
/// GitHub allows 60 questions an hour to someone who isn't signed in.
pub const CACHE_FOR: f64 = 6.0 * 3600.0;
pub const LISTED: usize = 12;
/// A release that couldn't be asked for or downloaded keeps runs from trying
/// again for this long.
pub const RETRY_AFTER: f64 = 3600.0;

/// With the User-Agent and Accept: application/vnd.github+json, 15 s.
pub fn fetch(url: &str) -> Result<Vec<u8>> {
    fetch_timeout(url, 15.0)
}

pub fn fetch_timeout(url: &str, timeout: f64) -> Result<Vec<u8>> {
    util::fetch_with(url, timeout, &["Accept: application/vnd.github+json"]).map(|(_, body)| body)
}

fn cache_file(cfg: &Config) -> PathBuf {
    cfg.shared_state.join("versions.json")
}

fn key_error(key: &str) -> Error {
    Error::Lookup(format!("'{key}'"))
}

/// One repository's releases, as remote() lists them.
fn releases_of(layer: &str, body: &[u8]) -> Result<Vec<Json>> {
    let listed: Json = serde_json::from_slice(body).map_err(|e| Error::Lookup(e.to_string()))?;
    let Json::Array(listed) = listed else { return Err(Error::Lookup("not a list of releases".into())) };
    let family = layers::family(layer).unwrap_or_default();
    let mut found = Vec::new();
    for release in &listed {
        let Json::Object(release) = release else { return Err(Error::Lookup("not a release".into())) };
        let mut assets: IndexMap<String, &Json> = IndexMap::new();
        if let Some(list) = release.get("assets") {
            let Json::Array(list) = list else { return Err(Error::Lookup("assets".into())) };
            for a in list {
                let name = a.get("name").ok_or_else(|| key_error("name"))?;
                let Json::String(name) = name else { return Err(Error::Lookup("name".into())) };
                assets.insert(name.clone(), a);
            }
        }
        // A release can carry a build per kind of machine; the plainest
        // name that suits this one.
        let candidates: Vec<&String> =
            assets.keys().filter(|n| [".tar.gz", ".tar.xz", ".tar.zst"].iter().any(|s| n.ends_with(s))).collect();
        let mut tarballs: Vec<&String> = Vec::new();
        if !candidates.is_empty() {
            let tag = release.get("tag_name").ok_or_else(|| key_error("tag_name"))?;
            let Json::String(tag) = tag else { return Err(Error::Lookup("tag_name".into())) };
            tarballs = candidates.into_iter().filter(|n| n.starts_with(tag.as_str()) && layers::for_this_machine(n, None)).collect();
            tarballs.sort_by_key(|n| n.chars().count());
        }
        let Some(tarball_name) = tarballs.first() else { continue };
        let tag = release.get("tag_name").and_then(Json::as_str).unwrap_or_default();
        if release.get("prerelease").map(util::truthy).unwrap_or(false) || !tag.starts_with(family) {
            continue;
        }
        let tarball = assets[*tarball_name];
        let stem = tarball_name.split(".tar.").next().unwrap_or_default().to_string();
        let sum = match assets.get(&format!("{stem}.sha512sum")) {
            Some(checksum) => checksum.get("browser_download_url").cloned().ok_or_else(|| key_error("browser_download_url"))?,
            None => json!(""),
        };
        found.push(json!({
            "name": tag, "folder": stem,
            "url": tarball.get("browser_download_url").cloned().ok_or_else(|| key_error("browser_download_url"))?,
            "sum": sum, "size": tarball.get("size").cloned().unwrap_or(json!(0)),
        }));
    }
    Ok(found)
}

/// Releases that could be downloaded: {layer: [{name, folder, url, sum, size}]}.
/// Kept for a few hours; what was last known is used when GitHub can't be
/// reached.
pub fn remote(cfg: &Config, refresh: bool, fetcher: BytesFetcher) -> Json {
    let cache_file = cache_file(cfg);
    let cache = util::read_obj(&cache_file);
    let cached = || cache.get("releases").cloned().unwrap_or_else(|| Json::Object(Obj::new()));
    if !refresh && util::now() - util::num(&cache, "fetched") < CACHE_FOR {
        return cached();
    }
    let mut releases = Obj::new();
    for (layer, repository) in REPOSITORIES {
        let found = fetcher(&format!("https://api.github.com/repos/{repository}/releases?per_page={LISTED}"))
            .and_then(|body| releases_of(layer, &body));
        match found {
            Ok(found) => {
                releases.insert(layer.to_string(), Json::Array(found));
            }
            Err(_) => return cached(),
        }
    }
    let releases = Json::Object(releases);
    let _ = util::write_json(&cache_file, &json!({"fetched": util::now_secs(), "releases": releases}));
    releases
}

/// Every version of every layer: [{name, layer, kind, path, size, source,
/// installed, removable, current}], installed ones first within a layer,
/// newest first.
pub fn listing(cfg: &Config, system: &dyn System, online: bool, refresh: bool, fetcher: BytesFetcher) -> Vec<Json> {
    let current = layers::resolve(cfg, None, None, system);
    let mut out = Vec::new();
    let current_real = if current.path.is_empty() { None } else { Some(util::real(&current.path)) };
    // The folders to weigh, by row: weighed side by side at the end.
    let mut weigh: Vec<(usize, PathBuf)> = Vec::new();
    let mut add = |name: &str, layer: &str, kind: &str, path: &str, source: &str, installed: bool, size: Option<Json>, removable: bool| {
        let size = match size {
            None if installed => {
                weigh.push((out.len(), PathBuf::from(path)));
                json!(0)
            }
            Some(v) if util::truthy(&v) => v,
            _ => json!(0),
        };
        let is_current = installed && !path.is_empty() && current_real.as_deref() == Some(util::real(path).as_str());
        out.push(json!({
            "name": name, "layer": layer, "kind": kind, "path": path, "size": size, "source": source,
            "installed": installed, "removable": removable, "current": is_current,
        }));
    };

    let available = if online { remote(cfg, refresh, fetcher) } else { Json::Object(Obj::new()) };
    let kept = in_use(cfg, system);
    for (layer, family) in layers::FAMILIES {
        let have = layers::tools_named(cfg, family);
        for path in &have {
            add(&util::file_name(path), layer, "proton", &util::pstr(path), if layer == "proton" { "umu" } else { "github" },
                true, None, !kept.contains_key(&util::real(path)));
        }
        let listed = available.get(layer).and_then(Json::as_array).cloned().unwrap_or_default();
        for release in &listed {
            let name = util::s(release, "name");
            if !have.iter().any(|p| layers::same_version(&util::file_name(p), &name)) {
                add(&name, layer, "proton", "", "github", false, Some(release.get("size").cloned().unwrap_or(json!(0))), false);
            }
        }
    }
    for path in layers::steam_protons(cfg) {
        add(&util::file_name(&path), "proton-steam", "proton", &util::pstr(&path), "steam", true, None, false);
    }
    if let Some(wine) = system.which("wine") {
        let layer = if system.has_package("wine-staging") { "wine-staging" } else { "wine" };
        let version = system.wine_version(&wine);
        add(if version.is_empty() { "wine" } else { &version }, layer, "wine", &wine, "pacman", true, Some(json!(0)), false);
    }
    if current.layer == "custom" && !current.path.is_empty() && current.reason.is_empty() {
        add(&current.name, "custom", &current.kind, &current.path, "custom", true, None, false);
    }
    let sizes = util::parallel_map(&weigh, |(_, path)| prefix::size_of(path));
    for ((row, _), size) in weigh.iter().zip(sizes) {
        out[*row]["size"] = json!(size);
    }
    out
}

/// A release of the layer newer than any here ({name, folder, url, sum,
/// size}), or None. GitHub is asked every few hours; when it can't be, not
/// again for RETRY_AFTER.
pub fn newer(cfg: &Config, layer: &str, fetcher: Option<BytesFetcher>) -> Option<Json> {
    let have = layers::tools_named(cfg, layers::family(layer)?);
    let failed = util::read_obj(failure_file(cfg));
    if have.is_empty() || util::now() - util::num(&failed, "time") < RETRY_AFTER {
        return None;
    }
    let quick = |url: &str| fetch_timeout(url, 5.0);
    let releases = remote(cfg, false, fetcher.unwrap_or(&quick));
    if util::now() - util::num(&util::read_obj(cache_file(cfg)), "fetched") >= CACHE_FOR {
        update_failed(cfg, "GitHub couldn't be asked for new releases.");
        return None;
    }
    let listed: Vec<Json> = releases
        .get(layer)
        .and_then(Json::as_array)
        .map(|l| l.iter().filter(|r| r.get("sum").map(util::truthy).unwrap_or(false)).cloned().collect())
        .unwrap_or_default();
    // The first of the newest, as max() gives it.
    let mut best: Option<Json> = None;
    for r in listed {
        if best.as_ref().map(|b| util::natural(&util::s(&r, "folder")) > util::natural(&util::s(b, "folder"))).unwrap_or(true) {
            best = Some(r);
        }
    }
    let best = best?;
    let folder = util::s(&best, "folder");
    if have.iter().any(|p| layers::same_version(&util::file_name(p), &folder)) {
        return None;
    }
    (util::natural(&folder) > util::natural(&util::file_name(&have[0]))).then_some(best)
}

fn failure_file(cfg: &Config) -> PathBuf {
    cfg.shared_state.join("update-failed.json")
}

pub fn update_failed(cfg: &Config, why: &str) {
    dxc::note_failure(&failure_file(cfg), why);
}

/// Whether a file's sha512 is the one its .sha512sum names.
pub fn checksum_ok(path: &Path, sums_text: &str) -> bool {
    let wanted = sums_text.split_whitespace().next().unwrap_or("").to_lowercase();
    !wanted.is_empty() && util::sha512_file(path).map(|d| d == wanted).unwrap_or(false)
}

/// Downloads a release into the folder umu and Steam look in, checks it
/// against its published sha512, and unpacks it. Returns the folder the
/// release is in once downloaded (or was already). One at a time, whichever
/// Windows asks.
pub fn download(cfg: &Config, name: &str, fetcher: BytesFetcher, say: &dyn Fn(&str)) -> Result<PathBuf> {
    fs::create_dir_all(&cfg.shared_state)?;
    let _lock = util::Lock::exclusive(cfg.shared_state.join("versions.lock"))?;
    download_locked(cfg, name, fetcher, say)
}

fn release_list(releases: &Json, layer: &str) -> Vec<Json> {
    releases.get(layer).and_then(Json::as_array).cloned().unwrap_or_default()
}

fn download_locked(cfg: &Config, name: &str, fetcher: BytesFetcher, say: &dyn Fn(&str)) -> Result<PathBuf> {
    let mut releases = remote(cfg, false, fetcher);
    let mut found: Option<Json> = None;
    for attempt in [false, true] {
        for (layer, family) in layers::FAMILIES {
            let listed = release_list(&releases, layer);
            if (name == family || name == format!("latest-{layer}")) && !listed.is_empty() {
                found = Some(listed[0].clone());
            }
            if found.as_ref().map(util::truthy) != Some(true) {
                found = listed.into_iter().find(|r| name == util::s(r, "name") || name == util::s(r, "folder"));
            }
        }
        if found.is_some() || attempt {
            break;
        }
        releases = remote(cfg, true, fetcher);
    }
    let Some(found) = found else {
        // GitHub answers only so many questions an hour. Asked for "the latest" of
        // a family with no list to look in, the newest one already here will do.
        for (layer, family) in layers::FAMILIES {
            if (name == family || name == format!("latest-{layer}")) && release_list(&releases, layer).is_empty() {
                let have = layers::tools_named(cfg, family);
                if let Some(first) = have.first() {
                    say(&format!("GitHub couldn't be asked for the latest {family}; {} is here already.", util::file_name(first)));
                    return Ok(first.clone());
                }
                return Err(Error::Lookup(format!("GitHub couldn't be asked which {family} is the latest. Try again in a while.")));
            }
        }
        return Err(Error::Lookup(format!("There is no version called {name} to download.")));
    };
    let folder = util::s(&found, "folder");
    let target = util::join(&cfg.tools, &folder);
    if layers::is_proton(&target) {
        say(&format!("{folder} is already here."));
        return Ok(target);
    }
    let sum = util::s(&found, "sum");
    if sum.is_empty() {
        return Err(Error::Lookup(format!("{name} was published without a checksum; not downloading it.")));
    }
    let work = cfg.tools.join(".windows-like-download");
    util::rmtree(&work);
    fs::create_dir_all(&work)?;
    let result = (|| -> Result<PathBuf> {
        let url = util::s(&found, "url");
        let archive = util::join(&work, url.rsplit('/').next().unwrap_or(""));
        let archive_name = util::file_name(&archive);
        say(&format!("Downloading {}...", util::s(&found, "name")));
        util::download_to(&url, &archive, 60.0, say)?;
        say("Checking it...");
        if !checksum_ok(&archive, &util::lossy(&fetcher(&sum)?)) {
            return Err(Error::Os(format!("{archive_name} does not match its checksum; the download was thrown away.")));
        }
        say("Unpacking...");
        let unpacked = work.join("unpacked");
        dxc::extract_file(&archive, &unpacked, false)?;
        let tops: Vec<PathBuf> = util::list_dir(&unpacked).unwrap_or_default().into_iter().map(|n| unpacked.join(n)).collect();
        let top = if tops.len() == 1 && util::is_dir(&tops[0]) { tops[0].clone() } else { unpacked.clone() };
        if !layers::is_proton(&top) {
            return Err(Error::Os(format!("{archive_name} is not a Proton build.")));
        }
        let target = cfg.tools.join(if top != unpacked { util::file_name(&top) } else { folder.clone() });
        util::rmtree(&target);
        fs::rename(&top, &target)?;
        Ok(target)
    })();
    util::rmtree(&work);
    let target = result?;
    say(&format!("{} is ready.", util::file_name(&target)));
    Ok(target)
}

/// {folder: why it has to stay} for each Proton that programs run on now, in
/// any Windows, or that the settings of one name.
pub fn in_use(cfg: &Config, system: &dyn System) -> IndexMap<String, String> {
    let mut kept = IndexMap::new();
    for each in cfg.everywhere() {
        let resolved = layers::resolve(&each, None, None, system);
        let path = if resolved.kind == "proton" && !resolved.path.is_empty() { util::real(&resolved.path) } else { String::new() };
        if !path.is_empty() && !layers::follows_latest(&each, &resolved.layer) {
            kept.entry(path.clone()).or_insert_with(|| {
                if each.environment.is_empty() {
                    "is the version in use; choose another first.".to_string()
                } else {
                    format!("is the version {} uses; choose another for it first.", each.environment)
                }
            });
        }
        if prefix::server_alive(&each) {
            let running = prefix::live_build(&each).map(|live| live.root).unwrap_or(path);
            if !running.is_empty() {
                kept.insert(running, "is running Windows programs now; close them first.".to_string());
            }
        }
    }
    kept
}

/// Removes a downloaded version. Only ones in the downloads folder: Steam's
/// and the system's Wine are theirs to remove.
pub fn remove(cfg: &Config, name: &str, system: &dyn System) -> Result<()> {
    let target = util::join(&cfg.tools, name);
    if name.contains('/') || ["", ".", ".."].contains(&name) || !layers::is_proton(&target) {
        return Err(Error::Lookup(format!("{name} is not a downloaded version.")));
    }
    if let Some(why) = in_use(cfg, system).get(&util::real(&target)) {
        return Err(Error::Permission(format!("{name} {why}")));
    }
    if util::is_link(&target) {
        return Err(Error::Os("Cannot call rmtree on a symbolic link".into()));
    }
    fs::remove_dir_all(&target)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dxc::tests::settings;
    use crate::testing::{FakeSystem, Sandbox};
    use std::cell::RefCell;

    fn system() -> FakeSystem {
        FakeSystem::new(&[("umu-run", "/usr/bin/umu-run"), ("wine", "/usr/bin/wine")], &["umu-launcher", "wine", "wine-mono", "wine-gecko"])
    }

    fn releases_json() -> Vec<u8> {
        json!([
            {"tag_name": "GE-Proton11-16", "assets": [
                {"name": "GE-Proton11-16-aarch64.tar.gz", "browser_download_url": "https://x/arm.tar.gz", "size": 9},
                {"name": "GE-Proton11-16.tar.gz", "browser_download_url": "https://x/GE-Proton11-16.tar.gz", "size": 10},
                {"name": "GE-Proton11-16.sha512sum", "browser_download_url": "https://x/GE-Proton11-16.sha512sum"}]},
            {"tag_name": "GE-Proton11-15", "assets": [
                {"name": "GE-Proton11-15.tar.gz", "browser_download_url": "https://x/GE-Proton11-15.tar.gz", "size": 10},
                {"name": "GE-Proton11-15.sha512sum", "browser_download_url": "https://x/GE-Proton11-15.sha512sum"}]},
        ])
        .to_string()
        .into_bytes()
    }

    fn fetcher(url: &str) -> Result<Vec<u8>> {
        if url.contains("proton-ge-custom") {
            return Ok(releases_json());
        }
        if url.contains("api.github.com") {
            return Ok(b"[]".to_vec());
        }
        Err(Error::Os("offline".into()))
    }

    fn offline(_: &str) -> Result<Vec<u8>> {
        Err(Error::Os("offline".into()))
    }

    fn have(cfg: &Config, name: &str, text: &str) {
        fs::create_dir_all(cfg.tools.join(name)).unwrap();
        fs::write(cfg.tools.join(name).join("proton"), text).unwrap();
    }

    fn for_arm() -> bool {
        let arm = layers::for_this_machine("x", Some("aarch64"));
        if arm {
            eprintln!("note: the sample releases are for x86; skipping");
        }
        arm
    }

    #[test]
    fn listing_rows() {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        for name in ["UMU-Proton-11.0-2e-x86_64", "GE-Proton11-15"] {
            have(&cfg, name, &"x".repeat(100));
        }
        if for_arm() {
            return;
        }
        let listed = listing(&cfg, &system(), true, false, &fetcher);
        let rows: IndexMap<String, Json> = listed.iter().map(|v| (util::s(v, "name"), v.clone())).collect();
        assert_eq!(rows.keys().collect::<Vec<_>>(), ["UMU-Proton-11.0-2e-x86_64", "GE-Proton11-15", "GE-Proton11-16", "wine-9.0"]);
        let keys: Vec<&String> = rows["GE-Proton11-16"].as_object().unwrap().keys().collect();
        assert_eq!(keys, ["name", "layer", "kind", "path", "size", "source", "installed", "removable", "current"]);
        let umu = &rows["UMU-Proton-11.0-2e-x86_64"];
        assert_eq!((&umu["current"], &umu["size"]), (&json!(true), &json!(100)));
        let ge16 = &rows["GE-Proton11-16"];
        assert_eq!((&ge16["installed"], &ge16["layer"], &ge16["size"]), (&json!(false), &json!("proton-ge"), &json!(10)));
        let ge15 = &rows["GE-Proton11-15"];
        assert_eq!((&ge15["installed"], &ge15["current"]), (&json!(true), &json!(false)));
        let wine = &rows["wine-9.0"];
        assert_eq!((&wine["layer"], &wine["source"]), (&json!("wine"), &json!("pacman")));
        // Kept: the next listing asks nobody.
        assert_eq!(listing(&cfg, &system(), true, false, &offline).len(), 4);
        assert_eq!(listing(&cfg, &system(), false, false, &offline).len(), 3);
    }

    #[test]
    fn newer_releases() {
        if for_arm() {
            return;
        }
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        assert!(newer(&cfg, "proton-ge", Some(&fetcher)).is_none()); // the first is umu's to fetch
        have(&cfg, "GE-Proton11-15", "x");
        let asked = RefCell::new(Vec::<String>::new());
        let counted = |url: &str| -> Result<Vec<u8>> {
            asked.borrow_mut().push(url.into());
            Err(Error::Os("offline".into()))
        };
        assert!(newer(&cfg, "proton-ge", Some(&counted)).is_none());
        assert!(newer(&cfg, "proton-ge", Some(&counted)).is_none());
        assert_eq!(asked.borrow().len(), 1); // not again for a while
        fs::remove_file(failure_file(&cfg)).unwrap();
        assert_eq!(util::s(&newer(&cfg, "proton-ge", Some(&fetcher)).unwrap(), "name"), "GE-Proton11-16");
        have(&cfg, "GE-Proton11-16-x86_64", "x");
        assert!(newer(&cfg, "proton-ge", Some(&fetcher)).is_none());
    }

    #[test]
    fn checksum() {
        let sb = Sandbox::new();
        let blob = sb.home.join("a.tar.gz");
        fs::write(&blob, b"proton").unwrap();
        let good = {
            use sha2::Digest;
            util::hex(&sha2::Sha512::digest(b"proton"))
        };
        assert!(checksum_ok(&blob, &format!("{good}  a.tar.gz\n")));
        assert!(!checksum_ok(&blob, &format!("{}  a.tar.gz\n", "0".repeat(128))));
        assert!(!checksum_ok(&blob, ""));
    }

    #[test]
    fn remove_only_what_was_downloaded() {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        have(&cfg, "GE-Proton11-15", "x");
        for name in ["../etc", "nope", ""] {
            assert!(matches!(remove(&cfg, name, &system()), Err(Error::Lookup(_))), "{name}");
        }
        let cfg = settings(&sb, json!({"layer": "proton-ge", "version": "GE-Proton11-15"}));
        assert!(matches!(remove(&cfg, "GE-Proton11-15", &system()), Err(Error::Permission(_))));
        let cfg = settings(&sb, json!({"layer": "proton"}));
        remove(&cfg, "GE-Proton11-15", &system()).unwrap();
        assert!(!cfg.tools.join("GE-Proton11-15").exists());
    }

    /// From RunningBuildTest.test_a_build_in_use_is_not_removed: the version a
    /// separate environment chose stays (its environment.json written here, as
    /// runner.create_environment would).
    #[test]
    fn a_build_another_environment_uses_is_not_removed() {
        let sb = Sandbox::new();
        let cfg = settings(&sb, json!({"layer": "proton-ge"}));
        have(&cfg, "GE-Proton11-16-x86_64", "x");
        have(&cfg, "GE-Proton11-17-x86_64", "x");
        util::write_json(cfg.environments.join("game/environment.json"), &json!({"version": "GE-Proton11-17-x86_64"})).unwrap();
        match remove(&cfg, "GE-Proton11-17-x86_64", &system()) {
            Err(Error::Permission(m)) => assert!(m.contains("the version game uses"), "{m}"),
            other => panic!("{other:?}"),
        }
        if !for_arm() {
            let rows: IndexMap<String, bool> = listing(&cfg, &system(), false, false, &offline)
                .iter()
                .map(|v| (util::s(v, "name"), v["removable"].as_bool().unwrap()))
                .collect();
            assert_eq!((rows["GE-Proton11-16-x86_64"], rows["GE-Proton11-17-x86_64"]), (true, false));
        }
        remove(&cfg, "GE-Proton11-16-x86_64", &system()).unwrap();
        assert!(!cfg.tools.join("GE-Proton11-16-x86_64").exists());
    }

    /// download() without the network: one that is here already, and the
    /// answers when GitHub can't be asked.
    #[test]
    fn download_without_the_network() {
        if for_arm() {
            return;
        }
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        let said = RefCell::new(Vec::<String>::new());
        let say = |t: &str| said.borrow_mut().push(t.into());
        // Nothing listed and nothing here.
        match download(&cfg, "GE-Proton", &offline, &say) {
            Err(Error::Lookup(m)) => assert_eq!(m, "GitHub couldn't be asked which GE-Proton is the latest. Try again in a while."),
            other => panic!("{other:?}"),
        }
        have(&cfg, "GE-Proton11-15", "x");
        assert_eq!(download(&cfg, "latest-proton-ge", &offline, &say).unwrap(), cfg.tools.join("GE-Proton11-15"));
        assert_eq!(said.borrow().last().unwrap(), "GitHub couldn't be asked for the latest GE-Proton; GE-Proton11-15 is here already.");
        // Listed and here already.
        assert_eq!(download(&cfg, "GE-Proton11-15", &fetcher, &say).unwrap(), cfg.tools.join("GE-Proton11-15"));
        assert_eq!(said.borrow().last().unwrap(), "GE-Proton11-15 is already here.");
        match download(&cfg, "GE-Proton9-1", &fetcher, &say) {
            Err(Error::Lookup(m)) => assert_eq!(m, "There is no version called GE-Proton9-1 to download."),
            other => panic!("{other:?}"),
        }
    }

    /// A release downloaded (from a file: curl reads those too), checked and
    /// unpacked into the downloads folder; one that doesn't match its
    /// checksum is thrown away.
    #[test]
    fn download_checks_and_unpacks() {
        if for_arm() || util::which("curl", None).is_none() || !crate::dxc::tests::can_unpack() {
            return;
        }
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        let source = sb.home.join("source");
        fs::create_dir_all(source.join("GE-Proton11-16")).unwrap();
        fs::write(source.join("GE-Proton11-16/proton"), "#!/bin/sh").unwrap();
        let archive = sb.home.join("GE-Proton11-16.tar.gz");
        let made = std::process::Command::new("tar").arg("-czf").arg(&archive).arg("-C").arg(&source).arg("GE-Proton11-16").status().unwrap();
        assert!(made.success());
        let url = format!("file://{}", archive.display());
        let sum = format!("{}  GE-Proton11-16.tar.gz\n", util::sha512_file(&archive).unwrap());
        let listed = json!([{"tag_name": "GE-Proton11-16", "assets": [
            {"name": "GE-Proton11-16.tar.gz", "browser_download_url": url, "size": 10},
            {"name": "GE-Proton11-16.sha512sum", "browser_download_url": "https://x/sum"}]}]).to_string();
        let wrong = RefCell::new(false);
        let github = |u: &str| -> Result<Vec<u8>> {
            if u.contains("proton-ge-custom") {
                Ok(listed.clone().into_bytes())
            } else if u == "https://x/sum" {
                Ok(if *wrong.borrow() { format!("{}  x\n", "0".repeat(128)).into_bytes() } else { sum.clone().into_bytes() })
            } else if u.contains("api.github.com") {
                Ok(b"[]".to_vec())
            } else {
                Err(Error::Os("offline".into()))
            }
        };
        *wrong.borrow_mut() = true;
        match download(&cfg, "GE-Proton11-16", &github, &quiet) {
            Err(Error::Os(m)) => assert_eq!(m, "GE-Proton11-16.tar.gz does not match its checksum; the download was thrown away."),
            other => panic!("{other:?}"),
        }
        assert!(!cfg.tools.join(".windows-like-download").exists());
        *wrong.borrow_mut() = false;
        let said = RefCell::new(Vec::<String>::new());
        let target = download(&cfg, "latest-proton-ge", &github, &|t: &str| said.borrow_mut().push(t.into())).unwrap();
        assert_eq!(target, cfg.tools.join("GE-Proton11-16"));
        assert!(layers::is_proton(&target));
        assert_eq!(util::list_dir(&cfg.tools).unwrap(), ["GE-Proton11-16"]);
        assert_eq!(said.borrow().first().unwrap(), "Downloading GE-Proton11-16...");
        assert_eq!(said.borrow().last().unwrap(), "GE-Proton11-16 is ready.");
    }

    fn quiet(_: &str) {}
}
