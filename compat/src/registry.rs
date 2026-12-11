//! Wine's registry files (system.reg, user.reg), read and edited as text.
//!
//! The wineserver owns them while it runs and writes them when it exits, so
//! reading is always safe but may be a little behind, and editing is only for
//! when no wineserver is running on the prefix.
use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::fs;
use std::path::Path;
use std::sync::OnceLock;

use regex::Regex;

use crate::util::{self, Json};

pub const HIVES: [(&str, &str); 2] = [("HKLM", "system.reg"), ("HKCU", "user.reg")];
pub const UNINSTALL: [&str; 2] = [
    r"Software\Microsoft\Windows\CurrentVersion\Uninstall",
    r"Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall",
];
pub const CLASSES: &str = r"Software\Classes";

fn header_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r"^\[(.*)\](?: \d+)?\s*$").unwrap())
}

fn value_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r#"^(@|"((?:[^"\\]|\\.)*)")=(.*)$"#).unwrap())
}

pub fn unescape(text: &str) -> String {
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());
    let mut i = 0;
    while i < chars.len() {
        if chars[i] == '\\' && i + 1 < chars.len() {
            let c = chars[i + 1];
            if c == 'x' {
                let mut j = i + 2;
                while j < chars.len() && j < i + 6 && chars[j].is_ascii_hexdigit() {
                    j += 1;
                }
                if j > i + 2 {
                    let hex: String = chars[i + 2..j].iter().collect();
                    let code = u32::from_str_radix(&hex, 16).unwrap_or(0xfffd);
                    out.push(char::from_u32(code).unwrap_or('\u{fffd}'));
                    i = j;
                    continue;
                }
            }
            out.push(match c {
                'n' => '\n',
                'r' => '\r',
                't' => '\t',
                '0' => '\0',
                other => other,
            });
            i += 2;
            continue;
        }
        out.push(chars[i]);
        i += 1;
    }
    out
}

pub fn escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        match ch {
            '\\' | '"' => {
                out.push('\\');
                out.push(ch);
            }
            '\n' => out.push_str("\\n"),
            c if (c as u32) > 126 || (c as u32) < 32 => out.push_str(&format!("\\x{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out
}

pub fn read(path: &Path) -> String {
    fs::read(path).map(|b| util::lossy(&b)).unwrap_or_default()
}

/// The key a line opens, or None when it isn't a [key] line.
pub fn header_key(line: &str) -> Option<String> {
    if !line.starts_with('[') {
        return None;
    }
    header_re().captures(line).map(|m| unescape(&m[1]))
}

/// Every key in a registry file.
pub fn keys(path: &Path) -> BTreeSet<String> {
    read(path).lines().filter_map(header_key).collect()
}

/// Every key of the prefix, each under its hive's name (HKLM, HKCU).
pub fn all_keys(prefix: &Path) -> BTreeSet<String> {
    let mut found = BTreeSet::new();
    for (hive, name) in HIVES {
        for key in keys(&prefix.join(name)) {
            found.insert(format!("{hive}\\{key}"));
        }
    }
    found
}

/// A value as Python's parse_value gives it: strings unescaped, dwords as
/// numbers, the rest as they are written.
#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Str(String),
    Dword(i64),
    Raw(String),
}

impl Value {
    /// str(value).
    pub fn text(&self) -> String {
        match self {
            Value::Str(s) | Value::Raw(s) => s.clone(),
            Value::Dword(n) => n.to_string(),
        }
    }

    pub fn truthy(&self) -> bool {
        match self {
            Value::Str(s) | Value::Raw(s) => !s.is_empty(),
            Value::Dword(n) => *n != 0,
        }
    }

    pub fn to_json(&self) -> Json {
        match self {
            Value::Str(s) | Value::Raw(s) => Json::String(s.clone()),
            Value::Dword(n) => Json::from(*n),
        }
    }
}

pub fn parse_value(raw: &str) -> Value {
    let raw = raw.trim();
    if let Some(rest) = raw.strip_prefix('"') {
        let inner = if raw.ends_with('"') && raw.len() > 1 { &rest[..rest.len() - 1] } else { rest };
        return Value::Str(unescape(inner));
    }
    if let Some(hex) = raw.strip_prefix("dword:") {
        return Value::Dword(i64::from_str_radix(hex.trim(), 16).unwrap_or(0));
    }
    if let Some(rest) = raw.strip_prefix("str(2):\"") {
        return Value::Str(unescape(rest.trim_end_matches('"')));
    }
    Value::Raw(raw.to_string())
}

/// The values of one key, in the order they are written.
pub type Values = Vec<(String, Value)>;

pub fn value<'a>(values: &'a Values, name: &str) -> Option<&'a Value> {
    values.iter().find(|(n, _)| n == name).map(|(_, v)| v)
}

/// (key, {value name: value}) for each key, or only for the keys below the
/// ones in under (compared without case, as Windows does).
pub fn sections(path: &Path, under: Option<&[&str]>) -> Vec<(String, Values)> {
    let wanted: Option<Vec<String>> = under.map(|u| u.iter().map(|w| format!("{}\\", w.to_lowercase())).collect());
    let mut out = Vec::new();
    let mut current: Option<(String, Values)> = None;
    for line in read(path).lines() {
        if let Some(k) = header_key(line) {
            if let Some(done) = current.take() {
                out.push(done);
            }
            let lowered = format!("{}\\", k.to_lowercase());
            if wanted.as_ref().map(|w| w.iter().any(|w| lowered.starts_with(w.as_str()))).unwrap_or(true) {
                current = Some((k, Vec::new()));
            }
            continue;
        }
        let Some((_, values)) = current.as_mut() else { continue };
        if let Some(m) = value_re().captures(line) {
            let name = if &m[1] == "@" { String::new() } else { unescape(m.get(2).map(|g| g.as_str()).unwrap_or("")) };
            let v = parse_value(&m[3]);
            if let Some(slot) = values.iter_mut().find(|(n, _)| *n == name) {
                slot.1 = v;
            } else {
                values.push((name, v));
            }
        }
    }
    if let Some(done) = current {
        out.push(done);
    }
    out
}

/// One Uninstall entry: what Windows' Add or remove programs would list.
#[derive(Debug, Clone, PartialEq)]
pub struct Entry {
    pub key: String,
    pub path: String,
    pub name: String,
    pub publisher: String,
    pub version: String,
    pub location: String,
    pub uninstall: String,
    pub quiet: String,
    pub icon: String,
    pub system: bool,
    pub msi: bool,
}

impl Entry {
    pub fn to_json(&self) -> Json {
        serde_json::json!({
            "key": self.key, "path": self.path, "name": self.name, "publisher": self.publisher,
            "version": self.version, "location": self.location, "uninstall": self.uninstall,
            "quiet": self.quiet, "icon": self.icon, "system": self.system, "msi": self.msi,
        })
    }
}

/// One dict per key under Uninstall, in either hive and either bitness.
pub fn uninstall_entries(prefix: &Path) -> Vec<Entry> {
    let mut entries = Vec::new();
    for (hive, name) in HIVES {
        for (key, values) in sections(&prefix.join(name), Some(&UNINSTALL)) {
            for base in UNINSTALL {
                let head = format!("{}\\", base.to_lowercase());
                if key.to_lowercase().starts_with(&head) && !key[base.len() + 1..].contains('\\') {
                    let get = |n: &str| value(&values, n).filter(|v| v.truthy()).map(|v| v.text()).unwrap_or_default();
                    entries.push(Entry {
                        key: key[base.len() + 1..].to_string(),
                        path: format!("{hive}\\{key}"),
                        name: get("DisplayName"),
                        publisher: get("Publisher"),
                        version: get("DisplayVersion"),
                        location: get("InstallLocation"),
                        uninstall: get("UninstallString"),
                        quiet: get("QuietUninstallString"),
                        icon: get("DisplayIcon"),
                        system: value(&values, "SystemComponent") == Some(&Value::Dword(1)),
                        msi: value(&values, "WindowsInstaller") == Some(&Value::Dword(1)),
                    });
                }
            }
        }
    }
    entries
}

/// A class or extension, as Software\Classes has it.
#[derive(Debug, Clone, Default)]
pub struct Class {
    pub default: String,
    pub protocol: bool,
    pub commands: Vec<String>,
    pub types: Vec<String>,
}

/// {class or .ext in lower case: Class}, both hives; the user's win.
pub fn classes(prefix: &Path) -> BTreeMap<String, Class> {
    let mut found: BTreeMap<String, Class> = BTreeMap::new();
    for (_, name) in HIVES {
        for (key, values) in sections(&prefix.join(name), Some(&[CLASSES])) {
            let rest_of_key = key.get(CLASSES.len() + 1..).unwrap_or("");
            let parts: Vec<&str> = rest_of_key.split('\\').collect();
            if parts[0].is_empty() {
                continue;
            }
            // Applications\app.exe is a class by the name of its program.
            let size = if parts[0].eq_ignore_ascii_case("applications") && parts.len() > 1 { 2 } else { 1 };
            let entry = found.entry(parts[..size].join("\\").to_lowercase()).or_default();
            let rest: Vec<String> = parts[size..].iter().map(|p| p.to_lowercase()).collect();
            if rest.is_empty() {
                if let Some(v) = value(&values, "").filter(|v| v.truthy()) {
                    entry.default = v.text();
                }
                entry.protocol = entry.protocol || values.iter().any(|(n, _)| n.to_lowercase() == "url protocol");
            } else if rest[0] == "shell" && rest.last().map(|s| s == "command").unwrap_or(false) {
                if let Some(v) = value(&values, "").filter(|v| v.truthy()) {
                    entry.commands.push(v.text());
                }
            } else if rest == ["supportedtypes"] {
                entry.types.extend(values.iter().filter(|(n, _)| n.starts_with('.')).map(|(n, _)| n.to_lowercase()));
            }
        }
    }
    found
}

/// Whether a program in this Windows opens files of an extension (.txt), or
/// links of a scheme (with the colon: nxm:).
pub fn opens(prefix: &Path, kind: &str) -> bool {
    let known = classes(prefix);
    if let Some(scheme) = kind.strip_suffix(':') {
        return known.get(&scheme.to_lowercase()).map(|e| e.protocol && !e.commands.is_empty()).unwrap_or(false);
    }
    match known.get(&kind.to_lowercase()) {
        Some(e) => {
            !e.commands.is_empty()
                || known.get(&e.default.to_lowercase()).map(|d| !d.commands.is_empty()).unwrap_or(false)
        }
        None => false,
    }
}

/// (extensions, link schemes) a program, by its file's name, registered.
pub fn opened_by(prefix: &Path, exe: &str) -> (Vec<String>, Vec<String>) {
    let known = classes(prefix);
    let name = Regex::new(&format!(r#"(?i)(?:^|[\\/"]){}(?:["\s]|$)"#, regex::escape(exe))).unwrap();
    let mine: HashSet<&String> =
        known.iter().filter(|(_, e)| e.commands.iter().any(|l| name.is_match(l))).map(|(c, _)| c).collect();
    let mut extensions: BTreeSet<String> = known
        .iter()
        .filter(|(c, e)| c.starts_with('.') && (mine.contains(c) || mine.contains(&e.default.to_lowercase())))
        .map(|(c, _)| c.clone())
        .collect();
    if let Some(app) = known.get(&format!("applications\\{}", exe.to_lowercase())) {
        extensions.extend(app.types.iter().cloned());
    }
    let mut schemes: Vec<String> = mine.iter().filter(|c| known[c.as_str()].protocol).map(|c| (*c).clone()).collect();
    schemes.sort();
    (extensions.into_iter().collect(), schemes)
}

pub fn get_value(path: &Path, key: &str, name: &str) -> Option<Value> {
    for (k, values) in sections(path, Some(&[key])) {
        if k.to_lowercase() == key.to_lowercase() {
            return value(&values, name).cloned();
        }
    }
    None
}

/// A value to write: a number is a dword, anything else a string.
#[derive(Debug, Clone)]
pub enum Write {
    Dword(i64),
    Str(String),
}

fn format(value: &Write) -> String {
    match value {
        Write::Dword(n) => format!("dword:{:08x}", *n as u32),
        Write::Str(s) => format!("\"{}\"", escape(s)),
    }
}

/// Sets values under a key of a registry file, adding the key when it
/// isn't there. Only for when no wineserver runs on the prefix.
pub fn set_values(path: &Path, key: &str, values: &[(&str, Write)]) -> std::io::Result<()> {
    let text = read(path);
    let mut lines: Vec<String> = text.lines().map(String::from).collect();
    let start = lines.iter().position(|l| header_key(l).map(|k| k.to_lowercase() == key.to_lowercase()).unwrap_or(false));
    match start {
        None => {
            if lines.last().map(|l| !l.is_empty()).unwrap_or(false) {
                lines.push(String::new());
            }
            lines.push(format!("[{}] {}", escape(key), util::now_secs()));
            for (n, v) in values {
                lines.push(format!("\"{}\"={}", escape(n), format(v)));
            }
            lines.push(String::new());
        }
        Some(start) => {
            let mut end = start + 1;
            while end < lines.len() && !lines[end].trim().is_empty() && !lines[end].starts_with('[') {
                end += 1;
            }
            let mut left: Vec<(&str, Write)> = values.to_vec();
            for line in lines.iter_mut().take(end).skip(start + 1) {
                let Some(m) = value_re().captures(line) else { continue };
                if &m[1] == "@" {
                    continue;
                }
                let have = unescape(m.get(2).map(|g| g.as_str()).unwrap_or("")).to_lowercase();
                if let Some(i) = left.iter().position(|(n, _)| n.to_lowercase() == have) {
                    let (n, v) = left.remove(i);
                    *line = format!("\"{}\"={}", escape(n), format(&v));
                }
            }
            let added: Vec<String> = left.iter().map(|(n, v)| format!("\"{}\"={}", escape(n), format(v))).collect();
            lines.splice(end..end, added);
        }
    }
    write_lines(path, &lines)
}

/// Removes keys, and every key below them, from a registry file. Returns
/// how many went. Only for when no wineserver runs on the prefix.
pub fn delete_keys(path: &Path, doomed: &[String]) -> usize {
    let gone: Vec<String> = doomed.iter().map(|d| format!("{}\\", d.to_lowercase())).collect();
    if gone.is_empty() {
        return 0;
    }
    let mut out = Vec::new();
    let (mut skipping, mut removed) = (false, 0);
    for line in read(path).lines() {
        if let Some(k) = header_key(line) {
            let lowered = format!("{}\\", k.to_lowercase());
            skipping = gone.iter().any(|g| lowered.starts_with(g.as_str()));
            removed += skipping as usize;
        }
        if !skipping {
            out.push(line.to_string());
        }
    }
    if removed > 0 {
        let _ = write_lines(path, &out);
    }
    removed
}

fn write_lines(path: &Path, lines: &[String]) -> std::io::Result<()> {
    let tmp = util::with_suffix_name(path, ".new");
    fs::write(&tmp, lines.join("\n") + "\n")?;
    fs::rename(&tmp, path)
}

/// A key under HKLM or HKCU as (the file that holds it, the key in it).
pub fn split_hive(full: &str) -> (Option<&'static str>, String) {
    let (hive, key) = full.split_once('\\').unwrap_or((full, ""));
    for (h, name) in HIVES {
        if h == hive.to_uppercase() {
            return (Some(name), key.to_string());
        }
    }
    (None, key.to_string())
}

/// Of a set of keys, the ones none of the others contain: a new key's
/// subkeys go with it and need no listing of their own.
pub fn topmost<I: IntoIterator<Item = String>>(added: I) -> Vec<String> {
    let mut keys: Vec<String> = added.into_iter().collect();
    keys.sort_by_key(|k| k.to_lowercase());
    let mut out: Vec<String> = Vec::new();
    let mut last: Option<String> = None;
    for key in keys {
        if let Some(l) = &last {
            if key.to_lowercase().starts_with(l.as_str()) {
                continue;
            }
        }
        last = Some(format!("{}\\", key.to_lowercase()));
        out.push(key);
    }
    out
}
