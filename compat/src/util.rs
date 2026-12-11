//! What every module leans on: JSON as Python's json module writes it, paths
//! as os.path and pathlib see them, hashes, times, locks, child processes,
//! and fetching from the web (through curl).
use std::collections::BTreeMap;
use std::ffi::{CString, OsStr};
use std::fmt;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::MetadataExt;
use std::os::unix::io::AsRawFd;
use std::os::unix::process::CommandExt;
use std::path::{Component, Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub use serde_json::{json, Map, Value as Json};
pub type Obj = Map<String, Json>;
pub type Env = BTreeMap<String, String>;

// ---------- Errors ----------

/// Refused: something the user has to know about (runner.Refused).
/// Lookup and Os: what Python raised as LookupError and OSError, said as they
/// are. Permission: PermissionError. Bug: anything nobody foresaw.
#[derive(Debug, Clone)]
pub enum Error {
    Refused(String),
    Lookup(String),
    Os(String),
    Permission(String),
    Bug(String),
}

impl Error {
    pub fn message(&self) -> &str {
        match self {
            Error::Refused(m) | Error::Lookup(m) | Error::Os(m) | Error::Permission(m) | Error::Bug(m) => m,
        }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.message())
    }
}

impl std::error::Error for Error {}

impl From<io::Error> for Error {
    fn from(e: io::Error) -> Self {
        Error::Os(os_message(&e))
    }
}

/// An io::Error as Python says an OSError: "[Errno 2] No such file or directory".
pub fn os_message(e: &io::Error) -> String {
    match e.raw_os_error() {
        Some(code) => {
            let text = e.to_string();
            let text = text.split(" (os error").next().unwrap_or(&text).to_string();
            format!("[Errno {code}] {text}")
        }
        None => e.to_string(),
    }
}

pub type Result<T> = std::result::Result<T, Error>;

#[macro_export]
macro_rules! refused {
    ($($arg:tt)*) => { $crate::util::Error::Refused(format!($($arg)*)) };
}

// ---------- JSON, as Python's json writes it ----------

/// Python's truthiness of a JSON value.
pub fn truthy(v: &Json) -> bool {
    match v {
        Json::Null => false,
        Json::Bool(b) => *b,
        Json::Number(n) => n.as_f64().map(|f| f != 0.0).unwrap_or(true),
        Json::String(s) => !s.is_empty(),
        Json::Array(a) => !a.is_empty(),
        Json::Object(o) => !o.is_empty(),
    }
}

/// Python's str() of a JSON value.
pub fn py_str(v: &Json) -> String {
    match v {
        Json::Null => "None".into(),
        Json::Bool(true) => "True".into(),
        Json::Bool(false) => "False".into(),
        Json::String(s) => s.clone(),
        Json::Number(n) => n.to_string(),
        other => other.to_string(),
    }
}

/// The text of a value that may be missing: str(value or '').
pub fn text_of(v: Option<&Json>) -> String {
    match v {
        Some(v) if truthy(v) => py_str(v),
        _ => String::new(),
    }
}

/// obj.get(key) as text, '' when it is missing or empty.
pub fn s(o: &Json, key: &str) -> String {
    text_of(o.get(key))
}

/// obj.get(key) as a number (0 when missing or not one).
pub fn num(o: &Json, key: &str) -> f64 {
    o.get(key).and_then(|v| v.as_f64()).unwrap_or(0.0)
}

/// obj.get(key) as a list of strings.
pub fn strings(o: &Json, key: &str) -> Vec<String> {
    match o.get(key) {
        Some(Json::Array(a)) => a.iter().map(py_str).collect(),
        _ => Vec::new(),
    }
}

pub fn to_json_strings<I: IntoIterator<Item = S>, S: Into<String>>(items: I) -> Json {
    Json::Array(items.into_iter().map(|s| Json::String(s.into())).collect())
}

fn dumps_indent(value: &Json, indent: &[u8]) -> String {
    let mut buf = Vec::new();
    let formatter = serde_json::ser::PrettyFormatter::with_indent(indent);
    let mut ser = serde_json::Serializer::with_formatter(&mut buf, formatter);
    serde::Serialize::serialize(value, &mut ser).expect("JSON values always serialize");
    String::from_utf8(buf).expect("JSON is UTF-8")
}

/// json.dumps(value, indent=1, ensure_ascii=False): what --json prints.
pub fn dumps(value: &Json) -> String {
    dumps_indent(value, b" ")
}

/// Prints one JSON value on stdout.
pub fn out(value: &Json) {
    let mut text = dumps(value);
    text.push('\n');
    let _ = io::stdout().write_all(text.as_bytes());
    let _ = io::stdout().flush();
}

pub fn read_json(path: impl AsRef<Path>) -> Option<Json> {
    let text = fs::read(path.as_ref()).ok()?;
    serde_json::from_slice(&text).ok()
}

/// read_json(path, {}) or {}: an object, empty when the file is missing,
/// unreadable or not an object.
pub fn read_obj(path: impl AsRef<Path>) -> Json {
    match read_json(path) {
        Some(v @ Json::Object(_)) => v,
        _ => Json::Object(Obj::new()),
    }
}

/// Replaces the file in one step, so a reader never sees half of it.
pub fn write_json(path: impl AsRef<Path>, value: &Json) -> io::Result<()> {
    let path = path.as_ref();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let tmp = with_suffix_name(path, ".new");
    let mut text = dumps_indent(value, b"  ");
    text.push('\n');
    fs::write(&tmp, text)?;
    fs::rename(&tmp, path)
}

// ---------- Paths ----------

/// path.with_name(path.name + suffix).
pub fn with_suffix_name(path: &Path, suffix: &str) -> PathBuf {
    let mut name = path.file_name().map(|n| n.to_os_string()).unwrap_or_default();
    name.push(suffix);
    path.with_file_name(name)
}

/// What pathlib makes of a path: no doubled or trailing slashes, no "."
/// parts ("..", unlike os.path.normpath, stays).
pub fn norm(path: impl AsRef<Path>) -> PathBuf {
    let mut out = PathBuf::new();
    for c in path.as_ref().components() {
        match c {
            Component::CurDir => {}
            other => out.push(other.as_os_str()),
        }
    }
    if out.as_os_str().is_empty() {
        PathBuf::from(".")
    } else {
        out
    }
}

/// base / part, where an empty part is base itself (as pathlib has it).
pub fn join(base: impl AsRef<Path>, part: impl AsRef<Path>) -> PathBuf {
    let part = part.as_ref();
    if part.as_os_str().is_empty() {
        base.as_ref().to_path_buf()
    } else {
        norm(base.as_ref().join(part))
    }
}

pub fn cwd() -> PathBuf {
    std::env::current_dir().unwrap_or_else(|_| PathBuf::from("/"))
}

/// os.path.normpath: also takes ".." back lexically.
pub fn normpath(path: impl AsRef<Path>) -> PathBuf {
    let path = path.as_ref();
    let mut parts: Vec<&OsStr> = Vec::new();
    let absolute = path.is_absolute();
    for c in path.components() {
        match c {
            Component::RootDir | Component::Prefix(_) | Component::CurDir => {}
            Component::ParentDir => {
                if parts.last().map(|p| *p != OsStr::new("..")).unwrap_or(false) {
                    parts.pop();
                } else if !absolute {
                    parts.push(OsStr::new(".."));
                }
            }
            Component::Normal(p) => parts.push(p),
        }
    }
    let mut out = PathBuf::from(if absolute { "/" } else { "" });
    for p in parts {
        out.push(p);
    }
    if out.as_os_str().is_empty() {
        PathBuf::from(".")
    } else {
        out
    }
}

/// os.path.abspath.
pub fn abspath(path: impl AsRef<Path>) -> PathBuf {
    let path = path.as_ref();
    if path.is_absolute() {
        normpath(path)
    } else {
        normpath(cwd().join(path))
    }
}

/// os.path.realpath: links resolved as far as the path exists, the rest
/// kept as it is.
pub fn realpath(path: impl AsRef<Path>) -> PathBuf {
    let path = abspath(path);
    if let Ok(real) = fs::canonicalize(&path) {
        return real;
    }
    let mut missing: Vec<std::ffi::OsString> = Vec::new();
    let mut here = path.clone();
    loop {
        // A link that leads nowhere still names where it leads.
        if let Ok(target) = fs::read_link(&here) {
            let parent = here.parent().map(Path::to_path_buf).unwrap_or_else(|| PathBuf::from("/"));
            let next = if target.is_absolute() { target } else { parent.join(target) };
            let mut out = if next == here { next } else { realpath(next) };
            for part in missing.iter().rev() {
                out.push(part);
            }
            return normpath(out);
        }
        match (here.parent(), here.file_name()) {
            (Some(parent), Some(name)) => {
                missing.push(name.to_os_string());
                let parent = parent.to_path_buf();
                if let Ok(real) = fs::canonicalize(&parent) {
                    let mut out = real;
                    for part in missing.iter().rev() {
                        out.push(part);
                    }
                    return out;
                }
                here = parent;
            }
            _ => return path,
        }
    }
}

pub fn real(path: impl AsRef<Path>) -> String {
    pstr(realpath(path))
}

/// A path as text (Python's str(path)); names that aren't UTF-8 are kept
/// as well as they can be.
pub fn pstr(path: impl AsRef<Path>) -> String {
    path.as_ref().to_string_lossy().into_owned()
}

/// Whether path is root or below it, both as text.
pub fn within(path: &str, root: &str) -> bool {
    path == root || path.starts_with(&format!("{}/", root.trim_end_matches('/')))
}

pub fn lexists(path: impl AsRef<Path>) -> bool {
    fs::symlink_metadata(path).is_ok()
}

pub fn exists(path: impl AsRef<Path>) -> bool {
    fs::metadata(path).is_ok()
}

pub fn is_link(path: impl AsRef<Path>) -> bool {
    fs::symlink_metadata(path).map(|m| m.file_type().is_symlink()).unwrap_or(false)
}

pub fn is_dir(path: impl AsRef<Path>) -> bool {
    fs::metadata(path).map(|m| m.is_dir()).unwrap_or(false)
}

pub fn is_file(path: impl AsRef<Path>) -> bool {
    fs::metadata(path).map(|m| m.is_file()).unwrap_or(false)
}

/// os.path.ismount.
pub fn is_mount(path: impl AsRef<Path>) -> bool {
    let path = path.as_ref();
    let Ok(me) = fs::symlink_metadata(path) else { return false };
    if me.file_type().is_symlink() {
        return false;
    }
    let parent = path.join("..");
    let Ok(up) = fs::symlink_metadata(&parent) else { return false };
    me.dev() != up.dev() || me.ino() == up.ino()
}

pub fn is_executable(path: impl AsRef<Path>) -> bool {
    let Ok(c) = CString::new(path.as_ref().as_os_str().as_bytes()) else { return false };
    // SAFETY: access() reads a valid NUL-terminated string.
    unsafe { libc::access(c.as_ptr(), libc::X_OK) == 0 }
}

pub fn is_writable(path: impl AsRef<Path>) -> bool {
    let Ok(c) = CString::new(path.as_ref().as_os_str().as_bytes()) else { return false };
    // SAFETY: access() reads a valid NUL-terminated string.
    unsafe { libc::access(c.as_ptr(), libc::W_OK) == 0 }
}

/// shutil.which(name, path=...): the PATH given, or the process's.
pub fn which(name: &str, path: Option<&str>) -> Option<PathBuf> {
    if name.contains('/') {
        let p = PathBuf::from(name);
        return (is_file(&p) && is_executable(&p)).then_some(p);
    }
    let from_env;
    let search = match path {
        Some(p) => p,
        None => {
            from_env = std::env::var("PATH").unwrap_or_default();
            &from_env
        }
    };
    for dir in search.split(':').filter(|d| !d.is_empty()) {
        let candidate = Path::new(dir).join(name);
        if is_file(&candidate) && is_executable(&candidate) {
            return Some(candidate);
        }
    }
    None
}

/// The entries of a folder by name, sorted; None when it can't be read.
pub fn list_dir(path: impl AsRef<Path>) -> Option<Vec<String>> {
    let mut names: Vec<String> = fs::read_dir(path)
        .ok()?
        .filter_map(|e| e.ok())
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    Some(names)
}

/// shutil.rmtree(path, ignore_errors=True).
pub fn rmtree(path: impl AsRef<Path>) {
    let path = path.as_ref();
    match fs::symlink_metadata(path) {
        Ok(m) if m.is_dir() => {
            let _ = fs::remove_dir_all(path);
        }
        _ => {}
    }
}

/// shutil.move: a rename, or a copy and a removal across filesystems.
pub fn move_path(src: &Path, dst: &Path) -> io::Result<()> {
    match fs::rename(src, dst) {
        Ok(()) => Ok(()),
        Err(e) if e.raw_os_error() == Some(libc::EXDEV) => {
            let status = Command::new("cp")
                .arg("-a")
                .arg("--")
                .arg(src)
                .arg(dst)
                .stdin(Stdio::null())
                .status()?;
            if !status.success() {
                return Err(io::Error::other(format!("could not copy {} to {}", src.display(), dst.display())));
            }
            if fs::symlink_metadata(src)?.is_dir() {
                fs::remove_dir_all(src)
            } else {
                fs::remove_file(src)
            }
        }
        Err(e) => Err(e),
    }
}

/// The paths in one folder whose names match a pattern of * and ? (and
/// nothing more), sorted. As pathlib's glob, * matches hidden names too.
pub fn glob_names(dir: impl AsRef<Path>, pattern: &str) -> Vec<PathBuf> {
    let dir = dir.as_ref();
    let mut found: Vec<PathBuf> = list_dir(dir)
        .unwrap_or_default()
        .into_iter()
        .filter(|n| wildcard(pattern, n))
        .map(|n| dir.join(n))
        .collect();
    found.sort();
    found
}

/// Path.glob with a pattern of folders, each part * and ? only.
pub fn glob(dir: impl AsRef<Path>, pattern: &str) -> Vec<PathBuf> {
    let mut current = vec![dir.as_ref().to_path_buf()];
    let parts: Vec<&str> = pattern.split('/').filter(|p| !p.is_empty()).collect();
    for (i, part) in parts.iter().enumerate() {
        let last = i == parts.len() - 1;
        let mut next = Vec::new();
        for d in &current {
            if !part.contains(['*', '?']) {
                let p = d.join(part);
                if lexists(&p) && (last || is_dir(&p)) {
                    next.push(p);
                }
                continue;
            }
            for p in glob_names(d, part) {
                if last || is_dir(&p) {
                    next.push(p);
                }
            }
        }
        current = next;
    }
    current.sort();
    current
}

/// fnmatch with * and ? only.
pub fn wildcard(pattern: &str, name: &str) -> bool {
    let p: Vec<char> = pattern.chars().collect();
    let n: Vec<char> = name.chars().collect();
    let (mut pi, mut ni, mut star, mut mark) = (0usize, 0usize, None, 0usize);
    while ni < n.len() {
        if pi < p.len() && (p[pi] == '?' || p[pi] == n[ni]) {
            pi += 1;
            ni += 1;
        } else if pi < p.len() && p[pi] == '*' {
            star = Some(pi);
            mark = ni;
            pi += 1;
        } else if let Some(s) = star {
            pi = s + 1;
            mark += 1;
            ni = mark;
        } else {
            return false;
        }
    }
    while pi < p.len() && p[pi] == '*' {
        pi += 1;
    }
    pi == p.len()
}

/// The stem of a file's name: "setup" of "setup.exe" (pathlib's stem).
pub fn stem(path: impl AsRef<Path>) -> String {
    let name = file_name(path);
    match name.rfind('.') {
        Some(i) if i > 0 => name[..i].to_string(),
        _ => name,
    }
}

/// The extension with its dot, as os.path.splitext gives it.
pub fn ext(path: impl AsRef<Path>) -> String {
    let name = file_name(path);
    let trimmed = name.trim_start_matches('.');
    match trimmed.rfind('.') {
        Some(i) => trimmed[i..].to_string(),
        None => String::new(),
    }
}

pub fn file_name(path: impl AsRef<Path>) -> String {
    let text = pstr(path.as_ref());
    // os.path.basename: what follows the last slash, even when it is empty.
    text.rsplit('/').next().unwrap_or("").to_string()
}

/// os.path.dirname.
pub fn dirname(path: &str) -> String {
    match path.rfind('/') {
        Some(0) => "/".into(),
        Some(i) => {
            let head = &path[..i];
            let trimmed = head.trim_end_matches('/');
            if trimmed.is_empty() { "/".into() } else { trimmed.to_string() }
        }
        None => String::new(),
    }
}

// ---------- Text ----------

/// Sorts GE-Proton11-16 after GE-Proton11-9.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub enum NatPart {
    Num(usize, String),
    Text(String),
}

pub fn natural(name: &str) -> Vec<NatPart> {
    let mut parts = Vec::new();
    let mut text = String::new();
    let mut digits = String::new();
    for ch in name.chars() {
        if ch.is_ascii_digit() {
            if digits.is_empty() {
                parts.push(NatPart::Text(std::mem::take(&mut text).to_lowercase()));
            }
            digits.push(ch);
        } else {
            if !digits.is_empty() {
                let d = std::mem::take(&mut digits);
                let t = d.trim_start_matches('0').to_string();
                parts.push(NatPart::Num(t.len(), t));
            }
            text.push(ch);
        }
    }
    if !digits.is_empty() {
        let t = digits.trim_start_matches('0').to_string();
        parts.push(NatPart::Num(t.len(), t));
    }
    parts.push(NatPart::Text(text.to_lowercase()));
    parts
}

/// Python's str.strip() of these characters.
pub fn strip_chars<'a>(text: &'a str, chars: &str) -> &'a str {
    text.trim_matches(|c| chars.contains(c))
}

/// Python's str.lower() for matching: Unicode lower case.
pub fn lower(text: &str) -> String {
    text.to_lowercase()
}

/// urllib.parse.quote(text) (safe '/').
pub fn quote(text: &str) -> String {
    let mut out = String::new();
    for b in text.bytes() {
        if b.is_ascii_alphanumeric() || b"_.-~/".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// urllib.parse.unquote.
pub fn unquote(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 3 <= bytes.len() && text.is_char_boundary(i + 1) && text.is_char_boundary(i + 3) {
            if let Ok(v) = u8::from_str_radix(&text[i + 1..i + 3], 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Bytes as UTF-8, damage replaced.
pub fn lossy(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).into_owned()
}

/// Python's int(round(x)): halves to even.
pub fn round_half_even(x: f64) -> i64 {
    let r = x.round();
    if (x - x.trunc()).abs() == 0.5 && (r as i64) % 2 != 0 {
        (r - x.signum()) as i64
    } else {
        r as i64
    }
}

// ---------- Hashes ----------

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn sha1_hex(data: &[u8]) -> String {
    use sha1::Digest;
    hex(&sha1::Sha1::digest(data))
}

pub fn sha256_hex(data: &[u8]) -> String {
    use sha2::Digest;
    hex(&sha2::Sha256::digest(data))
}

fn file_digest<D: sha2::Digest>(path: &Path) -> io::Result<String> {
    let mut f = File::open(path)?;
    let mut d = D::new();
    let mut buf = vec![0u8; 1 << 20];
    loop {
        let n = f.read(&mut buf)?;
        if n == 0 {
            break;
        }
        d.update(&buf[..n]);
    }
    Ok(hex(&d.finalize()))
}

pub fn sha256_file(path: impl AsRef<Path>) -> io::Result<String> {
    file_digest::<sha2::Sha256>(path.as_ref())
}

pub fn sha512_file(path: impl AsRef<Path>) -> io::Result<String> {
    file_digest::<sha2::Sha512>(path.as_ref())
}

// ---------- Time ----------

pub fn now() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs_f64()).unwrap_or(0.0)
}

pub fn now_secs() -> i64 {
    now() as i64
}

pub fn now_ns() -> i128 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos() as i128).unwrap_or(0)
}

/// time.strftime(format, time.localtime(secs)).
pub fn strftime(format: &str, secs: i64) -> String {
    let Ok(fmt) = CString::new(format) else { return String::new() };
    let t: libc::time_t = secs as libc::time_t;
    // SAFETY: tm is plain data filled by localtime_r; strftime writes at
    // most buf.len() bytes and returns how many.
    unsafe {
        extern "C" {
            fn tzset();
        }
        tzset();
        let mut tm: libc::tm = std::mem::zeroed();
        if libc::localtime_r(&t, &mut tm).is_null() {
            return String::new();
        }
        let mut buf = [0u8; 256];
        let n = libc::strftime(buf.as_mut_ptr() as *mut libc::c_char, buf.len(), fmt.as_ptr(), &tm);
        String::from_utf8_lossy(&buf[..n]).into_owned()
    }
}

pub fn sleep(seconds: f64) {
    std::thread::sleep(Duration::from_secs_f64(seconds.max(0.0)));
}

/// f over every item, on a few threads at once, in the items' order: for
/// work that waits on the disk (what a folder weighs).
pub fn parallel_map<T: Sync, R: Send>(items: &[T], f: impl Fn(&T) -> R + Sync) -> Vec<R> {
    let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1).min(8).min(items.len());
    if threads <= 1 {
        return items.iter().map(&f).collect();
    }
    let f = &f;
    let mut out: Vec<Option<R>> = (0..items.len()).map(|_| None).collect();
    std::thread::scope(|s| {
        let workers: Vec<_> = (0..threads)
            .map(|t| {
                s.spawn(move || {
                    items.iter().enumerate().skip(t).step_by(threads).map(|(i, item)| (i, f(item))).collect::<Vec<_>>()
                })
            })
            .collect();
        for w in workers {
            for (i, r) in w.join().expect("a worker of parallel_map panicked") {
                out[i] = Some(r);
            }
        }
    });
    out.into_iter().map(|r| r.expect("every item was mapped")).collect()
}

/// Gives the heap the runner no longer uses back to the system. Getting
/// ready (the scan of every watched folder above all) passes through far
/// more memory than the long wait beside a program needs, and the allocator
/// would otherwise keep it all for as long as the program runs.
pub fn release_memory() {
    #[cfg(target_env = "gnu")]
    // SAFETY: malloc_trim only returns free heap pages; it touches nothing in use.
    unsafe {
        libc::malloc_trim(0);
    }
}

// ---------- Locks ----------

/// An flock held for as long as the value lives.
pub struct Lock {
    file: File,
}

impl Lock {
    /// Waits for the lock on the file (made when it isn't there).
    pub fn exclusive(path: impl AsRef<Path>) -> io::Result<Lock> {
        let file = Self::open(path.as_ref())?;
        loop {
            // SAFETY: flock on a file descriptor this File owns.
            if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX) } == 0 {
                return Ok(Lock { file });
            }
            let e = io::Error::last_os_error();
            if e.kind() != io::ErrorKind::Interrupted {
                return Err(e);
            }
        }
    }

    /// The lock if nobody holds it now.
    pub fn try_exclusive(path: impl AsRef<Path>) -> io::Result<Option<Lock>> {
        let file = Self::open(path.as_ref())?;
        // SAFETY: flock on a file descriptor this File owns.
        if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0 {
            Ok(Some(Lock { file }))
        } else {
            Ok(None)
        }
    }

    fn open(path: &Path) -> io::Result<File> {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)?;
        }
        OpenOptions::new().write(true).create(true).truncate(true).open(path)
    }
}

impl Drop for Lock {
    fn drop(&mut self) {
        // SAFETY: as above; closing the file would let go too.
        unsafe { libc::flock(self.file.as_raw_fd(), libc::LOCK_UN) };
    }
}

// ---------- Processes ----------

pub fn getpid() -> u32 {
    std::process::id()
}

pub fn pid_alive(pid: i64) -> bool {
    pid > 0 && Path::new(&format!("/proc/{pid}")).exists()
}

pub fn isatty(fd: i32) -> bool {
    // SAFETY: isatty only looks at the descriptor.
    unsafe { libc::isatty(fd) == 1 }
}

pub fn kill(pid: i64, signal: i32) -> io::Result<()> {
    // SAFETY: kill() takes plain integers.
    if unsafe { libc::kill(pid as libc::pid_t, signal) } == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

/// A command whose environment is exactly env.
pub fn command(program: impl AsRef<OsStr>, args: &[String], env: &Env) -> Command {
    let mut c = Command::new(program);
    c.args(args).env_clear().envs(env);
    c
}

/// Started in a session of its own, with nothing to read or write: left to
/// itself (start_new_session=True with DEVNULL everywhere).
pub fn detach(mut cmd: Command) -> io::Result<std::process::Child> {
    cmd.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    // SAFETY: setsid() is async-signal-safe and touches only the child.
    unsafe {
        cmd.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    let child = cmd.spawn()?;
    Ok(child)
}

/// Runs a command and returns (exit code, stdout, stderr); a command that
/// can't be started is an error, one killed by a signal has code -signal.
pub fn run_capture(mut cmd: Command, timeout: Option<f64>) -> io::Result<(i32, String, String)> {
    cmd.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped());
    let mut child = cmd.spawn()?;
    let mut stdout = child.stdout.take();
    let mut stderr = child.stderr.take();
    let out_thread = std::thread::spawn(move || {
        let mut s = Vec::new();
        if let Some(o) = stdout.as_mut() {
            let _ = o.read_to_end(&mut s);
        }
        s
    });
    let err_thread = std::thread::spawn(move || {
        let mut s = Vec::new();
        if let Some(o) = stderr.as_mut() {
            let _ = o.read_to_end(&mut s);
        }
        s
    });
    let code = match timeout {
        None => exit_code(child.wait()?),
        Some(t) => match wait_timeout(&mut child, t)? {
            Some(code) => code,
            None => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(io::Error::new(io::ErrorKind::TimedOut, "timed out"));
            }
        },
    };
    let out = out_thread.join().unwrap_or_default();
    let err = err_thread.join().unwrap_or_default();
    Ok((code, lossy(&out), lossy(&err)))
}

pub fn exit_code(status: std::process::ExitStatus) -> i32 {
    use std::os::unix::process::ExitStatusExt;
    status.code().unwrap_or_else(|| -status.signal().unwrap_or(1))
}

/// Waits up to seconds for a child; None when it is still running.
pub fn wait_timeout(child: &mut std::process::Child, seconds: f64) -> io::Result<Option<i32>> {
    let deadline = std::time::Instant::now() + Duration::from_secs_f64(seconds.max(0.0));
    loop {
        if let Some(status) = child.try_wait()? {
            return Ok(Some(exit_code(status)));
        }
        if std::time::Instant::now() >= deadline {
            return Ok(None);
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

/// The process's own environment.
pub fn os_env() -> Env {
    std::env::vars_os()
        .map(|(k, v)| (k.to_string_lossy().into_owned(), v.to_string_lossy().into_owned()))
        .collect()
}

/// Says something on stderr, as the runner does.
pub fn say(text: &str) {
    let _ = writeln!(io::stderr(), "omarchy-windows-like: {text}");
}

// ---------- The web ----------

/// Fetches a URL: (the address it ended at, after redirects, and what it
/// said). Through curl, which every Omarchy has.
pub type Fetcher<'a> = &'a dyn Fn(&str, f64) -> Result<(String, Vec<u8>)>;

pub const AGENT: &str = "omarchy-windows-like";

pub fn fetch(url: &str, timeout: f64) -> Result<(String, Vec<u8>)> {
    fetch_with(url, timeout, &[])
}

/// The same, with headers of its own ("Accept: ...").
pub fn fetch_with(url: &str, timeout: f64, headers: &[&str]) -> Result<(String, Vec<u8>)> {
    let dir = TempDir::new("owl-fetch-")?;
    let body = dir.path().join("body");
    let mut args: Vec<String> = vec![
        "-sS".into(), "-L".into(), "--fail".into(), "--max-time".into(), format!("{}", timeout.ceil() as i64),
        "-A".into(), AGENT.into(), "-o".into(), pstr(&body), "-w".into(), "%{url_effective}".into(),
    ];
    for h in headers {
        args.push("-H".into());
        args.push((*h).into());
    }
    args.push("--".into());
    args.push(url.into());
    let mut cmd = Command::new("curl");
    cmd.args(&args);
    let (code, stdout, stderr) = run_capture(cmd, Some(timeout + 15.0)).map_err(|e| Error::Os(os_message(&e)))?;
    if code != 0 {
        let why = stderr.trim().trim_start_matches("curl: ").to_string();
        return Err(Error::Os(if why.is_empty() { format!("{url} could not be fetched") } else { why }));
    }
    let data = fs::read(&body).unwrap_or_default();
    Ok((stdout.trim().to_string(), data))
}

/// Downloads a URL into a file, saying how far it got every tenth.
pub fn download_to(url: &str, target: &Path, timeout: f64, say: &dyn Fn(&str)) -> Result<()> {
    // The size first, for saying how much there is: the last answer's, after redirects.
    let total = {
        let mut cmd = Command::new("curl");
        cmd.args(["-sSIL", "--max-time", "30", "-A", AGENT, "--", url]);
        run_capture(cmd, Some(45.0))
            .ok()
            .map(|(_, out, _)| {
                out.lines()
                    .filter_map(|l| {
                        let (k, v) = l.split_once(':')?;
                        k.trim().eq_ignore_ascii_case("content-length").then(|| v.trim().parse::<u64>().ok()).flatten()
                    })
                    .next_back()
                    .unwrap_or(0)
            })
            .unwrap_or(0)
    };
    let mut cmd = Command::new("curl");
    cmd.args(["-sS", "-L", "--fail", "--connect-timeout", &format!("{}", timeout as i64), "--speed-time"])
        .arg(format!("{}", timeout as i64))
        .args(["--speed-limit", "1", "-A", AGENT, "-o"])
        .arg(target)
        .arg("--")
        .arg(url)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped());
    let mut child = cmd.spawn().map_err(|e| Error::Os(os_message(&e)))?;
    let mut told: i64 = -1;
    let status = loop {
        if let Some(status) = child.try_wait().map_err(|e| Error::Os(os_message(&e)))? {
            break status;
        }
        let done = fs::metadata(target).map(|m| m.len()).unwrap_or(0);
        let tenth = (done * 10).checked_div(total).map(|t| t as i64).unwrap_or(-1);
        if done > 0 && tenth != told {
            told = tenth;
            say(&format!("  {} MB{}", done >> 20, if total > 0 { format!(" of {} MB", total >> 20) } else { String::new() }));
        }
        std::thread::sleep(Duration::from_millis(250));
    };
    if !status.success() {
        let mut why = String::new();
        if let Some(mut e) = child.stderr.take() {
            let _ = e.read_to_string(&mut why);
        }
        let why = why.trim().trim_start_matches("curl: ").to_string();
        return Err(Error::Os(if why.is_empty() { format!("{url} could not be downloaded") } else { why }));
    }
    let done = fs::metadata(target).map(|m| m.len()).unwrap_or(0);
    if told != 10 {
        say(&format!("  {} MB{}", done >> 20, if total > 0 { format!(" of {} MB", total >> 20) } else { String::new() }));
    }
    Ok(())
}

/// A folder removed with everything in it when dropped.
pub struct TempDir(PathBuf);

impl TempDir {
    pub fn new(prefix: &str) -> io::Result<TempDir> {
        let base = std::env::var("TMPDIR").ok().filter(|t| !t.is_empty()).unwrap_or_else(|| "/tmp".into());
        Self::new_in(Path::new(&base), prefix)
    }

    pub fn new_in(base: &Path, prefix: &str) -> io::Result<TempDir> {
        fs::create_dir_all(base)?;
        for n in 0..1000u32 {
            let path = base.join(format!("{prefix}{}-{}-{n}", getpid(), now_ns() % 1_000_000_000));
            match fs::create_dir(&path) {
                Ok(()) => return Ok(TempDir(path)),
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e),
            }
        }
        Err(io::Error::other("no temporary folder could be made"))
    }

    pub fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

/// The last bytes of a file, as text.
pub fn read_tail(path: impl AsRef<Path>, most: u64) -> String {
    let Ok(mut f) = File::open(path) else { return String::new() };
    let size = f.metadata().map(|m| m.len()).unwrap_or(0);
    let _ = f.seek(SeekFrom::Start(size.saturating_sub(most)));
    let mut buf = Vec::new();
    let _ = f.read_to_end(&mut buf);
    lossy(&buf)
}

/// A file's text, damage replaced; '' when it can't be read.
pub fn read_text(path: impl AsRef<Path>) -> Option<String> {
    fs::read(path).ok().map(|b| lossy(&b))
}

/// An extended attribute's value.
pub fn getxattr(path: &Path, name: &str) -> Option<Vec<u8>> {
    let p = CString::new(path.as_os_str().as_bytes()).ok()?;
    let n = CString::new(name).ok()?;
    let mut buf = vec![0u8; 1024];
    // SAFETY: lgetxattr writes at most buf.len() bytes into buf.
    let len = unsafe { libc::lgetxattr(p.as_ptr(), n.as_ptr(), buf.as_mut_ptr() as *mut libc::c_void, buf.len()) };
    if len < 0 {
        return None;
    }
    buf.truncate(len as usize);
    Some(buf)
}

pub fn setxattr(path: &Path, name: &str, value: &[u8]) -> io::Result<()> {
    let p = CString::new(path.as_os_str().as_bytes()).map_err(io::Error::other)?;
    let n = CString::new(name).map_err(io::Error::other)?;
    // SAFETY: lsetxattr reads value.len() bytes from value.
    let r = unsafe { libc::lsetxattr(p.as_ptr(), n.as_ptr(), value.as_ptr() as *const libc::c_void, value.len(), 0) };
    if r == 0 { Ok(()) } else { Err(io::Error::last_os_error()) }
}

pub fn uid() -> u32 {
    // SAFETY: getuid cannot fail.
    unsafe { libc::getuid() }
}

pub fn machine() -> String {
    // SAFETY: uname fills a plain struct.
    unsafe {
        let mut u: libc::utsname = std::mem::zeroed();
        if libc::uname(&mut u) != 0 {
            return String::new();
        }
        std::ffi::CStr::from_ptr(u.machine.as_ptr()).to_string_lossy().into_owned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn natural_order() {
        let mut names = vec!["GE-Proton11-9", "GE-Proton11-16", "GE-Proton10-3"];
        names.sort_by_key(|n| natural(n));
        assert_eq!(names, ["GE-Proton10-3", "GE-Proton11-9", "GE-Proton11-16"]);
    }

    #[test]
    fn paths_as_python_sees_them() {
        assert_eq!(dirname("/a/b"), "/a");
        assert_eq!(dirname("/a"), "/");
        assert_eq!(dirname("a"), "");
        assert_eq!(ext("x.tar.gz"), ".gz");
        assert_eq!(ext(".hidden"), "");
        assert_eq!(stem("setup.exe"), "setup");
        assert_eq!(join("/h", ""), PathBuf::from("/h"));
        assert_eq!(norm("/a//b/"), PathBuf::from("/a/b"));
        assert!(within("/a/b", "/a"));
        assert!(!within("/ab", "/a"));
        assert_eq!(unquote("a%20b"), "a b");
        assert_eq!(quote("a b/c"), "a%20b/c");
        assert!(wildcard("*.lnk", "a.lnk"));
        assert!(!wildcard("*.lnk", "a.exe"));
    }

    #[test]
    fn json_as_python_writes_it() {
        assert_eq!(dumps(&json!({"a": [1, 2], "b": {}})), "{\n \"a\": [\n  1,\n  2\n ],\n \"b\": {}\n}");
    }
}
