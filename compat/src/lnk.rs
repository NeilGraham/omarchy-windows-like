//! Windows shortcuts (.lnk, the Shell Link format): where one points, with
//! which arguments, in which folder, and where its icon is. Every read is
//! bounds-checked: a damaged shortcut is an error, never a crash.
use std::path::Path;

use crate::util::{self, Error, Result};

const HAS_ID_LIST: u32 = 0x1;
const HAS_LINK_INFO: u32 = 0x2;
const HAS_NAME: u32 = 0x4;
const HAS_RELATIVE_PATH: u32 = 0x8;
const HAS_WORKING_DIR: u32 = 0x10;
const HAS_ARGUMENTS: u32 = 0x20;
const HAS_ICON_LOCATION: u32 = 0x40;
const IS_UNICODE: u32 = 0x80;
const CLSID: [u8; 16] = [0x01, 0x14, 0x02, 0, 0, 0, 0, 0, 0xc0, 0, 0, 0, 0, 0, 0, 0x46];
const ENVIRONMENT_BLOCK: u32 = 0xA000_0001;
const ICON_ENVIRONMENT_BLOCK: u32 = 0xA000_0007;

/// A shortcut's fields.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Link {
    pub target: String,
    pub arguments: String,
    pub working_dir: String,
    pub icon: String,
    pub icon_index: i32,
    /// Its description.
    pub name: String,
    pub relative_path: String,
    /// The file it was read from.
    pub path: String,
}

fn not_a_shortcut(why: &str) -> Error {
    Error::Os(why.to_string())
}

fn damaged() -> Error {
    not_a_shortcut("a damaged Windows shortcut")
}

fn u16_at(d: &[u8], at: usize) -> Result<u16> {
    d.get(at..at + 2).map(|b| u16::from_le_bytes([b[0], b[1]])).ok_or_else(damaged)
}

fn u32_at(d: &[u8], at: usize) -> Result<u32> {
    d.get(at..at + 4).map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]])).ok_or_else(damaged)
}

/// Windows-1252, as Python decodes it with errors='replace'.
pub fn cp1252(bytes: &[u8]) -> String {
    const HIGH: [u32; 32] = [
        0x20AC, 0xFFFD, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0xFFFD,
        0x017D, 0xFFFD, 0xFFFD, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A,
        0x0153, 0xFFFD, 0x017E, 0x0178,
    ];
    bytes
        .iter()
        .map(|&b| match b {
            0x80..=0x9f => char::from_u32(HIGH[(b - 0x80) as usize]).unwrap_or('\u{fffd}'),
            _ => b as char,
        })
        .collect()
}

pub fn utf16le(bytes: &[u8]) -> String {
    let units: Vec<u16> = bytes.as_chunks::<2>().0.iter().map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
    let mut s = String::from_utf16_lossy(&units);
    if bytes.len() % 2 == 1 {
        s.push('\u{fffd}');
    }
    s
}

fn cstring(data: &[u8], at: usize, wide: bool) -> String {
    if at >= data.len() {
        return String::new();
    }
    if wide {
        let mut end = at;
        while end + 1 < data.len() && !(data[end] == 0 && data[end + 1] == 0) {
            end += 2;
        }
        return utf16le(&data[at..end.min(data.len())]);
    }
    let end = data[at..].iter().position(|&b| b == 0).map(|p| at + p).unwrap_or(data.len());
    cp1252(&data[at..end])
}

fn find(hay: &[u8], needle: &[u8]) -> Option<usize> {
    hay.windows(needle.len()).position(|w| w == needle)
}

/// The path an item ID list spells out: a drive, then a folder or file per
/// item. Used only when the shortcut carries its target no other way.
fn id_list_path(data: &[u8]) -> String {
    let mut parts: Vec<String> = Vec::new();
    let mut at = 0usize;
    while at + 2 <= data.len() {
        let size = u16::from_le_bytes([data[at], data[at + 1]]) as usize;
        if size < 3 {
            break;
        }
        let item = &data[at..(at + size).min(data.len())];
        let kind = item.get(2).copied().unwrap_or(0);
        if kind & 0x70 == 0x20 {
            parts = vec![cstring(item, 3, false).trim_end_matches('\\').to_string()];
        } else if kind & 0x70 == 0x30 && item.len() > 14 {
            let mut name = cstring(item, 14, kind & 0x04 != 0);
            // The long name, when the item has the extension that carries it.
            if let Some(ext) = find(item, &[0x04, 0x00, 0xef, 0xbe]) {
                if ext >= 4 {
                    let version = u16::from_le_bytes([item[ext - 2], item[ext - 1]]);
                    let offset = if version >= 8 {
                        ext - 4 + if version >= 9 { 46 } else { 42 }
                    } else {
                        ext - 4 + if version >= 7 { 38 } else { 20 }
                    };
                    let long_name = if offset < item.len() { cstring(item, offset, true) } else { String::new() };
                    if !long_name.is_empty() {
                        name = long_name;
                    }
                }
            }
            if !name.is_empty() {
                parts.push(name);
            }
        }
        at += size;
    }
    if !parts.is_empty() && parts[0].chars().nth(1) == Some(':') {
        parts.join("\\")
    } else {
        String::new()
    }
}

/// A shortcut's fields from its bytes.
pub fn parse(data: &[u8]) -> Result<Link> {
    if data.len() < 76 || u32_at(data, 0)? != 0x4C || data[4..20] != CLSID {
        return Err(not_a_shortcut("not a Windows shortcut"));
    }
    let flags = u32_at(data, 20)?;
    let mut out = Link { icon_index: u32_at(data, 56)? as i32, ..Link::default() };
    let mut at = 76usize;
    let mut from_ids = String::new();
    if flags & HAS_ID_LIST != 0 {
        let size = u16_at(data, at)? as usize;
        let end = (at + 2 + size).min(data.len());
        from_ids = id_list_path(data.get(at + 2..end).unwrap_or(&[]));
        at += 2 + size;
    }
    if flags & HAS_LINK_INFO != 0 {
        let size = u32_at(data, at)? as usize;
        let header = u32_at(data, at + 4)?;
        let info_flags = u32_at(data, at + 8)?;
        let base = u32_at(data, at + 16)? as usize;
        let suffix = u32_at(data, at + 24)? as usize;
        let info = data.get(at..(at + size).min(data.len())).ok_or_else(damaged)?;
        if info_flags & 0x1 != 0 {
            if header >= 0x24 {
                let base_w = u32_at(info, 28)? as usize;
                let suffix_w = u32_at(info, 32)? as usize;
                out.target = cstring(info, base_w, true) + &cstring(info, suffix_w, true);
            } else {
                out.target = cstring(info, base, false) + &if suffix != 0 { cstring(info, suffix, false) } else { String::new() };
            }
        }
        at += size;
    }
    for (flag, field) in [
        (HAS_NAME, 0usize), (HAS_RELATIVE_PATH, 1), (HAS_WORKING_DIR, 2), (HAS_ARGUMENTS, 3), (HAS_ICON_LOCATION, 4),
    ] {
        if flags & flag == 0 {
            continue;
        }
        let count = u16_at(data, at)? as usize;
        at += 2;
        let text = if flags & IS_UNICODE != 0 {
            let t = utf16le(data.get(at..(at + count * 2).min(data.len())).unwrap_or(&[]));
            at += count * 2;
            t
        } else {
            let t = cp1252(data.get(at..(at + count).min(data.len())).unwrap_or(&[]));
            at += count;
            t
        };
        // Some writers count a closing NUL in.
        let text = text.split('\0').next().unwrap_or("").to_string();
        match field {
            0 => out.name = text,
            1 => out.relative_path = text,
            2 => out.working_dir = text,
            3 => out.arguments = text,
            _ => out.icon = text,
        }
    }
    // Extra blocks: a target or icon written with %variables% in it.
    while at + 8 <= data.len() {
        let size = u32_at(data, at)? as usize;
        let signature = u32_at(data, at + 4)?;
        if size < 4 {
            break;
        }
        if (signature == ENVIRONMENT_BLOCK || signature == ICON_ENVIRONMENT_BLOCK) && size >= 0x314 {
            let wide = cstring(data, at + 8 + 260, true);
            let text = if wide.is_empty() { cstring(data, at + 8, false) } else { wide };
            let field = if signature == ENVIRONMENT_BLOCK { &mut out.target } else { &mut out.icon };
            if !text.is_empty() && field.is_empty() {
                *field = text;
            }
        }
        at += size;
    }
    if out.target.is_empty() {
        out.target = from_ids;
    }
    Ok(out)
}

pub fn read(path: &Path) -> Result<Link> {
    let data = std::fs::read(path)?;
    let mut link = parse(&data)?;
    link.path = util::pstr(path);
    Ok(link)
}

/// A Windows command line as its arguments: spaces separate, double quotes
/// group, and a backslash only escapes a quote.
pub fn split_arguments(text: &str) -> Vec<String> {
    let chars: Vec<char> = text.chars().collect();
    let mut args = Vec::new();
    let mut current = String::new();
    let (mut quoted, mut started) = (false, false);
    let mut i = 0;
    while i < chars.len() {
        let ch = chars[i];
        if ch == '\\' {
            let mut run = 0;
            while i < chars.len() && chars[i] == '\\' {
                run += 1;
                i += 1;
            }
            if i < chars.len() && chars[i] == '"' {
                current.push_str(&"\\".repeat(run / 2));
                if run % 2 == 1 {
                    current.push('"');
                    i += 1;
                }
            } else {
                current.push_str(&"\\".repeat(run));
            }
            started = true;
            continue;
        }
        if ch == '"' {
            quoted = !quoted;
            started = true;
        } else if (ch == ' ' || ch == '\t') && !quoted {
            if started {
                args.push(std::mem::take(&mut current));
            }
            current.clear();
            started = false;
        } else {
            current.push(ch);
            started = true;
        }
        i += 1;
    }
    if started {
        args.push(current);
    }
    args
}
