//! What a Windows program says about itself: the version resource of a PE
//! file (name, publisher, version), its architecture, and its hash. Every
//! read is bounds-checked: a file that lies about its sizes is read as
//! saying nothing.
use std::collections::HashMap;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

use crate::lnk::utf16le;
use crate::util::{self, Json};

const RT_VERSION: u32 = 16;
/// Enough for any resource directory and version block; icons can be far
/// larger but are never read here.
const MOST: usize = 32 * 1024 * 1024;

pub fn machine(code: u16) -> &'static str {
    match code {
        0x14c => "x86",
        0x8664 => "x64",
        0xaa64 => "arm64",
        0x1c0 | 0x1c4 => "arm",
        _ => "",
    }
}

pub fn sha256(path: &Path) -> std::io::Result<String> {
    util::sha256_file(path)
}

fn u16_at(d: &[u8], at: usize) -> Option<u16> {
    d.get(at..at + 2).map(|b| u16::from_le_bytes([b[0], b[1]]))
}

fn u32_at(d: &[u8], at: usize) -> Option<u32> {
    d.get(at..at + 4).map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
}

fn read_at(f: &mut File, at: u64, most: usize) -> Option<Vec<u8>> {
    f.seek(SeekFrom::Start(at)).ok()?;
    let mut buf = Vec::new();
    f.take(most as u64).read_to_end(&mut buf).ok()?;
    Some(buf)
}

/// A section: (virtual address, virtual size, file offset, file size).
type Section = (u32, u32, u32, u32);

/// (machine, sections, resource rva) of a PE file, or None when it isn't one.
fn headers(f: &mut File) -> Option<(u16, Vec<Section>, u32)> {
    let head = read_at(f, 0, 4096)?;
    if head.len() < 64 || &head[..2] != b"MZ" {
        return None;
    }
    let pe = u32_at(&head, 0x3c)? as u64;
    let mut head = read_at(f, pe, 4096)?;
    if head.len() < 24 || &head[..4] != b"PE\0\0" {
        return None;
    }
    let machine = u16_at(&head, 4)?;
    let count = u16_at(&head, 6)? as usize;
    let optional_size = u16_at(&head, 20)? as usize;
    let optional = 24usize;
    let magic = if optional_size >= 2 { u16_at(&head, optional).unwrap_or(0) } else { 0 };
    let directories = optional + if magic == 0x20b { 112 } else { 96 };
    let mut resource = 0;
    if optional_size >= directories - optional + 24 {
        resource = u32_at(&head, directories + 16)?;
    }
    let table = optional + optional_size;
    let need = table + count * 40;
    if need > head.len() {
        head = read_at(f, pe, need)?;
    }
    let mut sections = Vec::new();
    for i in 0..count {
        let at = table + i * 40;
        if at + 40 > head.len() {
            break;
        }
        let vsize = u32_at(&head, at + 8)?;
        let vaddr = u32_at(&head, at + 12)?;
        let rsize = u32_at(&head, at + 16)?;
        let raw = u32_at(&head, at + 20)?;
        sections.push((vaddr, vsize.max(rsize), raw, rsize));
    }
    Some((machine, sections, resource))
}

/// What kind of program a file is: format is "pe", or "ne" (16-bit
/// Windows) or "dos" for programs from before it, or "" for a file that
/// is no program.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Kind {
    pub format: String,
    pub arch: String,
    pub console: bool,
}

pub fn program_kind(path: &Path) -> Kind {
    let mut out = Kind::default();
    let Ok(mut f) = File::open(path) else { return out };
    let Some(head) = read_at(&mut f, 0, 64) else { return out };
    if head.len() < 2 || &head[..2] != b"MZ" {
        return out;
    }
    out.format = "dos".into();
    if head.len() < 64 {
        return out;
    }
    let Some(at) = u32_at(&head, 0x3c) else { return out };
    let Some(new) = read_at(&mut f, at as u64, 96) else { return out };
    if new.len() >= 2 && &new[..2] == b"NE" {
        out.format = "ne".into();
    } else if new.len() >= 96 && &new[..4] == b"PE\0\0" {
        out.format = "pe".into();
        out.arch = machine(u16_at(&new, 4).unwrap_or(0)).into();
        out.console = u16_at(&new, 24 + 68) == Some(3);
    }
    out
}

/// The bytes of the first version resource.
fn version_block(f: &mut File, sections: &[Section], resource: u32) -> Vec<u8> {
    let Some(home) = sections.iter().find(|s| s.0 <= resource && (resource as u64) < s.0 as u64 + s.1 as u64) else {
        return Vec::new();
    };
    let Some(data) = read_at(f, home.2 as u64, (home.3 as usize).min(MOST)) else { return Vec::new() };
    let base = (resource - home.0) as usize;
    let entries = |at: usize| -> Vec<(u32, u32)> {
        if at + 16 > data.len() {
            return Vec::new();
        }
        let named = u16_at(&data, at + 12).unwrap_or(0) as usize;
        let by_id = u16_at(&data, at + 14).unwrap_or(0) as usize;
        (0..named + by_id)
            .filter(|i| at + 24 + i * 8 <= data.len())
            .filter_map(|i| Some((u32_at(&data, at + 16 + i * 8)?, u32_at(&data, at + 20 + i * 8)?)))
            .collect()
    };
    for (kind, offset) in entries(base) {
        if kind != RT_VERSION || offset & 0x8000_0000 == 0 {
            continue;
        }
        let mut offset = offset;
        // Type, then name, then language; the first of each will do.
        for _ in 0..2 {
            let below = entries(base + (offset & 0x7fff_ffff) as usize);
            let Some(first) = below.first() else { return Vec::new() };
            offset = first.1;
            if offset & 0x8000_0000 == 0 {
                break;
            }
        }
        if offset & 0x8000_0000 != 0 || base + offset as usize + 8 > data.len() {
            return Vec::new();
        }
        let at = base + offset as usize;
        let (Some(rva), Some(size)) = (u32_at(&data, at), u32_at(&data, at + 4)) else { return Vec::new() };
        let start = rva as i64 - home.0 as i64;
        if start < 0 || start as usize >= data.len() {
            return Vec::new();
        }
        let start = start as usize;
        return data[start..(start + size as usize).min(data.len())].to_vec();
    }
    Vec::new()
}

/// Every name and value in a version block's string tables.
fn strings(block: &[u8]) -> HashMap<String, String> {
    let mut found = HashMap::new();
    walk(block, 0, block.len(), 0, &mut found);
    found
}

fn walk(block: &[u8], mut at: usize, end: usize, depth: u32, found: &mut HashMap<String, String>) {
    while at + 6 <= end {
        let (Some(length), Some(value_length), Some(kind)) = (u16_at(block, at), u16_at(block, at + 2), u16_at(block, at + 4))
        else {
            return;
        };
        let (length, value_length) = (length as usize, value_length as usize);
        if length < 6 || at + length > end {
            return;
        }
        let mut key_end = at + 6;
        while key_end + 1 < at + length && !(block[key_end] == 0 && block[key_end + 1] == 0) {
            key_end += 2;
        }
        let key = utf16le(&block[at + 6..key_end.min(block.len())]);
        let value = (key_end + 2 + 3) & !3;
        if depth >= 2 && kind == 1 && value_length > 0 {
            let text = if value < at + length { utf16le(&block[value..at + length]) } else { String::new() };
            found.entry(key).or_insert_with(|| text.split('\0').next().unwrap_or("").trim().to_string());
        } else if depth == 0 {
            // The root holds a fixed-size binary value before its children.
            walk(block, (value + value_length + 3) & !3, at + length, 1, found);
        } else if key == "StringFileInfo" || (depth >= 1 && key != "VarFileInfo") {
            walk(block, value, at + length, depth + 1, found);
        }
        at = (at + length + 3) & !3;
    }
}

/// What a file says about itself; what it doesn't say stays empty, and the
/// name falls back to the file's.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Info {
    pub name: String,
    pub publisher: String,
    pub version: String,
    pub description: String,
    pub arch: String,
    pub sha256: String,
}

impl Info {
    pub fn to_json(&self) -> Json {
        serde_json::json!({
            "name": self.name, "publisher": self.publisher, "version": self.version,
            "description": self.description, "arch": self.arch, "sha256": self.sha256,
        })
    }
}

pub fn info(path: &Path, with_hash: bool) -> std::io::Result<Info> {
    let mut out = Info { name: util::stem(path), ..Info::default() };
    if with_hash {
        out.sha256 = sha256(path)?;
    }
    let Ok(mut f) = File::open(path) else { return Ok(out) };
    let Some((machine_code, sections, resource)) = headers(&mut f) else { return Ok(out) };
    out.arch = machine(machine_code).into();
    let strings = if resource != 0 { strings(&version_block(&mut f, &sections, resource)) } else { HashMap::new() };
    let get = |k: &str| strings.get(k).filter(|v| !v.is_empty()).cloned();
    out.name = get("ProductName").or_else(|| get("FileDescription")).unwrap_or_else(|| util::stem(path));
    out.publisher = get("CompanyName").unwrap_or_default();
    out.version = get("ProductVersion").or_else(|| get("FileVersion")).unwrap_or_default();
    out.description = get("FileDescription").unwrap_or_default();
    Ok(out)
}

/// info() for a file that may not be readable: what can be said.
pub fn info_lenient(path: &Path) -> Info {
    info(path, false).unwrap_or_else(|_| Info { name: util::stem(path), ..Info::default() })
}
