//! Opening Windows files from Files: a hidden desktop entry that hands them
//! to the runner, made the default for their types.
use std::fs;
use std::io;
use std::path::Path;

use crate::config::{self, Config};
use crate::shortcuts::quote_exec;
use crate::util;

pub const ENTRY: &str = "windows-like-run.desktop";
/// Batch files too: left alone, Wine's own entry opens them in a Windows of its
/// own (~/.wine), past the runner and its question.
pub const TYPES: [&str; 13] = [
    "application/vnd.microsoft.portable-executable", "application/x-ms-dos-executable",
    "application/x-msdownload", "application/x-msi", "application/x-ms-shortcut",
    "application/x-bat", "text/x-msdos-batch",
    // And what Wine's entries would otherwise take the same way: internet
    // shortcuts, registry files, scripts, patches and help files.
    "application/x-mswinurl", "text/x-ms-regedit", "text/vbscript", "application/microsoftpatch",
    "application/vnd.ms-htmlhelp", "application/winhlp",
];
pub const SECTION: &str = "[Default Applications]";

pub fn entry_text() -> String {
    // The path is spelled out: the runner lives in the plugin, which a
    // launcher's PATH doesn't include.
    [
        "[Desktop Entry]".to_string(), "Type=Application".into(), "Name=Windows program".into(),
        "Comment=Run a Windows program".into(),
        format!("Exec={} run %f", quote_exec(&util::pstr(config::cli()))),
        "Icon=application-x-ms-dos-executable".into(), "Terminal=false".into(), "NoDisplay=true".into(),
        format!("MimeType={};", TYPES.join(";")), String::new(),
    ]
    .join("\n")
}

/// Python's str.splitlines(): every line boundary it knows, ends dropped.
fn splitlines(text: &str) -> Vec<String> {
    let mut lines = Vec::new();
    let mut line = String::new();
    let mut chars = text.chars().peekable();
    while let Some(ch) = chars.next() {
        match ch {
            '\n' | '\x0b' | '\x0c' | '\x1c' | '\x1d' | '\x1e' | '\u{85}' | '\u{2028}' | '\u{2029}' => {
                lines.push(std::mem::take(&mut line));
            }
            '\r' => {
                if chars.peek() == Some(&'\n') {
                    chars.next();
                }
                lines.push(std::mem::take(&mut line));
            }
            _ => line.push(ch),
        }
    }
    if !line.is_empty() {
        lines.push(line);
    }
    lines
}

/// A text file as Python's read_text() has it: line ends made "\n". Missing
/// or unreadable is empty; what isn't UTF-8 is an error, as it is there.
fn read_text(path: &Path) -> io::Result<String> {
    match fs::read_to_string(path) {
        Ok(text) => Ok(text.replace("\r\n", "\n").replace('\r', "\n")),
        Err(e) if e.kind() == io::ErrorKind::InvalidData => Err(e),
        Err(_) => Ok(String::new()),
    }
}

/// mimeapps.list with our types pointed at the entry, or no longer.
pub fn defaults(text: &str, on: bool) -> String {
    let ours = || TYPES.iter().map(|t| format!("{t}={ENTRY}")).collect::<Vec<_>>();
    let mut out: Vec<String> = Vec::new();
    let mut section: Option<String> = None;
    let mut placed = false;
    for line in splitlines(text) {
        let stripped = line.trim();
        if stripped.starts_with('[') {
            if section.as_deref() == Some(SECTION) && on && !placed {
                out.extend(ours());
                placed = true;
            }
            section = Some(stripped.to_string());
            out.push(line);
            continue;
        }
        if section.as_deref() == Some(SECTION) && stripped.contains('=') {
            let (kind, value) = stripped.split_once('=').unwrap();
            // Ours go (and come back below when on); another app's choice for
            // one of these types gives way only while this is on.
            if TYPES.contains(&kind.trim()) && (on || value.trim().trim_end_matches(';') == ENTRY) {
                continue;
            }
        }
        out.push(line);
    }
    if on && !placed {
        if section.as_deref() != Some(SECTION) {
            if out.last().is_some_and(|l| !l.trim().is_empty()) {
                out.push(String::new());
            }
            out.push(SECTION.into());
        }
        out.extend(ours());
    }
    if out.is_empty() {
        String::new()
    } else {
        format!("{}\n", out.join("\n").trim_end_matches('\n'))
    }
}

pub fn handles_files(cfg: &Config) -> bool {
    let Ok(text) = fs::read_to_string(&cfg.mimeapps) else { return false };
    util::is_file(cfg.applications.join(ENTRY)) && text.replace(' ', "").contains(&format!("{}={ENTRY}", TYPES[0]))
}

/// Entries Wine's menu builder made in a Wine run directly, not from here:
/// they open files in a Windows of their own, past the runner.
pub fn stray_entries(cfg: &Config) -> Vec<String> {
    let mut found: Vec<String> = util::glob_names(&cfg.applications, "wine-extension-*.desktop").iter().map(util::pstr).collect();
    found.sort();
    found
}

/// Before a Windows program is offered for types: what opens them now, set
/// down as the default, so that being offered isn't taking over.
pub fn keep_defaults(cfg: &Config, types: &[String]) {
    let Ok(text) = read_text(&cfg.mimeapps) else { return };
    let mut section: Option<String> = None;
    let mut named = std::collections::HashSet::new();
    for line in splitlines(&text) {
        if line.trim().starts_with('[') {
            section = Some(line.trim().to_string());
        } else if section.as_deref() == Some(SECTION) && line.contains('=') {
            named.insert(line.split('=').next().unwrap_or("").trim().to_string());
        }
    }
    let mut added = Vec::new();
    for kind in types {
        if named.contains(kind) {
            continue;
        }
        let args = ["query".to_string(), "default".into(), kind.clone()];
        let now = util::run_capture(util::command("xdg-mime", &args, &cfg.env), Some(10.0))
            .map(|(_, out, _)| out.trim().to_string())
            .unwrap_or_default();
        if !now.is_empty() {
            added.push(format!("{kind}={now}"));
        }
    }
    if added.is_empty() {
        return;
    }
    let mut lines = splitlines(&text);
    if !lines.iter().any(|l| l.trim() == SECTION) {
        if !lines.is_empty() {
            lines.push(String::new());
        }
        lines.push(SECTION.into());
    }
    let at = lines.iter().position(|l| l.trim() == SECTION).unwrap() + 1;
    lines.splice(at..at, added);
    if let Some(parent) = cfg.mimeapps.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let _ = fs::write(&cfg.mimeapps, format!("{}\n", lines.join("\n")));
}

pub fn associate(cfg: &Config, on: bool) -> io::Result<()> {
    let entry = cfg.applications.join(ENTRY);
    let text = read_text(&cfg.mimeapps)?;
    let new = defaults(&text, on);
    if on {
        fs::create_dir_all(&cfg.applications)?;
        if !util::is_file(&entry) || fs::read_to_string(&entry)? != entry_text() {
            fs::write(&entry, entry_text())?;
        }
    } else {
        match fs::remove_file(&entry) {
            Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
            _ => {}
        }
    }
    if new != text {
        if let Some(parent) = cfg.mimeapps.parent() {
            fs::create_dir_all(parent)?;
        }
        fs::write(&cfg.mimeapps, new)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Sandbox;

    #[test]
    fn on_and_off() {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        fs::create_dir_all(cfg.mimeapps.parent().unwrap()).unwrap();
        fs::write(&cfg.mimeapps, "[Default Applications]\ntext/plain=nvim.desktop\napplication/x-msi=other.desktop\n\n[Added Associations]\nx/y=z.desktop;\n").unwrap();
        associate(&cfg, true).unwrap();
        let text = fs::read_to_string(&cfg.mimeapps).unwrap();
        for kind in TYPES {
            assert!(text.contains(&format!("{kind}=windows-like-run.desktop\n")));
        }
        assert!(!text.contains("other.desktop"));
        assert!(text.contains("text/plain=nvim.desktop"));
        assert!(text.find("x-ms-shortcut=windows-like-run").unwrap() < text.find("[Added Associations]").unwrap());
        let entry = fs::read_to_string(cfg.applications.join("windows-like-run.desktop")).unwrap();
        assert!(entry.contains(&format!("Exec={}/bin/omarchy-windows-like run %f\n", util::pstr(config::repo()))));
        assert!(entry.contains("NoDisplay=true\n"));
        assert!(entry.contains("application/x-msi;"));
        assert!(handles_files(&cfg));
        associate(&cfg, true).unwrap();
        assert_eq!(fs::read_to_string(&cfg.mimeapps).unwrap(), text);
        associate(&cfg, false).unwrap();
        assert!(!cfg.applications.join("windows-like-run.desktop").exists());
        assert_eq!(
            fs::read_to_string(&cfg.mimeapps).unwrap(),
            "[Default Applications]\ntext/plain=nvim.desktop\n\n[Added Associations]\nx/y=z.desktop;\n"
        );
        assert!(!handles_files(&cfg));
    }

    #[test]
    fn from_nothing() {
        let sb = Sandbox::new();
        let cfg = sb.cfg();
        associate(&cfg, true).unwrap();
        assert!(fs::read_to_string(&cfg.mimeapps)
            .unwrap()
            .starts_with("[Default Applications]\napplication/vnd.microsoft.portable-executable=windows-like-run.desktop\n"));
        associate(&cfg, false).unwrap();
        assert_eq!(fs::read_to_string(&cfg.mimeapps).unwrap().trim(), "[Default Applications]");
    }
}
