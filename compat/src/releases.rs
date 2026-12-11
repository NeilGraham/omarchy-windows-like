//! The newest release of a project on GitHub, and the sha256 GitHub
//! publishes for one of its files: from the API, or from the release's own
//! pages when the API won't answer (it answers 60 questions an hour to
//! someone not signed in) or names no checksum. What is downloaded is
//! checked against it.
use regex::Regex;

use crate::util::{self, Error, Fetcher, Json, Result};

/// One file of a release.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Found {
    pub name: String,
    pub asset: String,
    pub url: String,
    pub sha256: String,
    pub size: u64,
}

fn from_api(repository: &str, asset: &Regex, fetcher: Fetcher) -> Result<Option<Found>> {
    let (_, body) = fetcher(&format!("https://api.github.com/repos/{repository}/releases/latest"), 15.0)?;
    let release: Json = serde_json::from_slice(&body).map_err(|e| Error::Lookup(e.to_string()))?;
    let tag = release.get("tag_name").and_then(Json::as_str).ok_or_else(|| Error::Lookup("tag_name".into()))?;
    for item in release.get("assets").and_then(Json::as_array).cloned().unwrap_or_default() {
        let name = util::s(&item, "name");
        if asset.is_match(&name) {
            let digest = util::s(&item, "digest");
            return Ok(Some(Found {
                name: tag.to_string(),
                asset: name,
                url: item.get("browser_download_url").and_then(Json::as_str).ok_or_else(|| Error::Lookup("url".into()))?.into(),
                sha256: digest.strip_prefix("sha256:").map(|d| d.to_lowercase()).unwrap_or_default(),
                size: item.get("size").and_then(Json::as_u64).unwrap_or(0),
            }));
        }
    }
    Ok(None)
}

/// /releases/latest leads to the release, and its list of files gives each
/// one's sha256.
fn from_web(repository: &str, asset: &Regex, fetcher: Fetcher) -> Result<Option<Found>> {
    let (where_, _) = fetcher(&format!("https://github.com/{repository}/releases/latest"), 15.0)?;
    let Some((_, after)) = where_.split_once("/releases/tag/") else {
        return Err(Error::Lookup(format!("GitHub didn't say which {repository} release is the latest.")));
    };
    let tag = util::unquote(after.trim_matches('/'));
    let (_, page) = fetcher(
        &format!("https://github.com/{repository}/releases/expanded_assets/{}", util::quote(&tag)),
        15.0,
    )?;
    let page = util::lossy(&page);
    let link = Regex::new(r#"href="(/[^"]+/releases/download/[^"]+)""#).unwrap();
    let digest = Regex::new(r"sha256:([0-9a-f]{64})").unwrap();
    let matches: Vec<_> = link.captures_iter(&page).collect();
    // Each file's link, then what is shown for it up to the next one.
    for (i, m) in matches.iter().enumerate() {
        let href = m.get(1).unwrap();
        let end = matches.get(i + 1).map(|n| n.get(0).unwrap().start()).unwrap_or(page.len());
        let after = &page[m.get(0).unwrap().end()..end];
        let name = util::unquote(href.as_str().rsplit('/').next().unwrap_or(""));
        if asset.is_match(&name) {
            return Ok(Some(Found {
                name: tag.clone(),
                asset: name,
                url: format!("https://github.com{}", href.as_str()),
                sha256: digest.captures(after).map(|d| d[1].to_string()).unwrap_or_default(),
                size: 0,
            }));
        }
    }
    Ok(None)
}

/// The newest release's file whose name matches asset, or None when it has
/// none.
pub fn latest(repository: &str, asset: &Regex, fetcher: Fetcher) -> Result<Option<Found>> {
    let found = from_api(repository, asset, fetcher).ok().flatten();
    if found.as_ref().map(|f| !f.sha256.is_empty()).unwrap_or(false) {
        return Ok(found);
    }
    match from_web(repository, asset, fetcher) {
        Ok(Some(web)) => Ok(Some(web)),
        Ok(None) => Ok(found),
        Err(Error::Os(e)) => {
            if found.is_some() {
                Ok(found)
            } else {
                Err(Error::Os(e))
            }
        }
        Err(e) => Err(e),
    }
}

/// The file's bytes, once they match the published sha256.
pub fn download(found: &Found, fetcher: Fetcher) -> Result<Vec<u8>> {
    if found.sha256.is_empty() {
        return Err(Error::Lookup(format!("{} was published without a checksum; not downloading it.", found.name)));
    }
    let (_, body) = fetcher(&found.url, 120.0)?;
    if util::sha256_hex(&body) != found.sha256 {
        return Err(Error::Os(format!("{} does not match its checksum; the download was thrown away.", found.asset)));
    }
    Ok(body)
}
