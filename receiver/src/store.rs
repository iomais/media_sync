//! Folder routing, resume and the confirmation check.
//!
//! A transfer lives in `<root>/.partial/<transfer id>.part` until its last byte
//! arrives, then it is verified and moved into its destination folder. Both
//! paths sit under the same root, so the move is a rename on the same volume.

use std::fs::{self, File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::RwLock;

use chrono::Local;

use sha2::{Digest, Sha256};

use crate::proto::{Begin, BeginOk, EndOk, Target, MAX_CHUNK};

#[derive(Debug)]
pub enum StoreError {
    /// The request cannot be accepted (bad day, bad well, bad name, size mismatch...).
    Bad(String),
    Io(String),
}

impl std::fmt::Display for StoreError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            StoreError::Bad(m) => write!(f, "{}", m),
            StoreError::Io(m) => write!(f, "{}", m),
        }
    }
}

impl std::error::Error for StoreError {}

impl From<std::io::Error> for StoreError {
    fn from(e: std::io::Error) -> Self {
        StoreError::Io(e.to_string())
    }
}

pub struct Store {
    roots: RwLock<Roots>,
}

#[derive(Clone, Debug)]
struct Roots {
    dhabaih: PathBuf,
    abaar: PathBuf,
    adahi: PathBuf,
}

impl Store {
    pub fn new(dhabaih_root: PathBuf, abaar_root: PathBuf, adahi_root: PathBuf) -> Self {
        Self {
            roots: RwLock::new(Roots {
                dhabaih: dhabaih_root,
                abaar: abaar_root,
                adahi: adahi_root,
            }),
        }
    }


    /// The two roots can be changed while the receiver is running: a file that
    /// arrives afterwards goes to the new folder.
    pub fn set_roots(&self, dhabaih_root: PathBuf, abaar_root: PathBuf, adahi_root: PathBuf) {
        if let Ok(mut guard) = self.roots.write() {
            guard.dhabaih = dhabaih_root;
            guard.abaar = abaar_root;
            guard.adahi = adahi_root;
        }
    }

    pub fn roots(&self) -> (PathBuf, PathBuf, PathBuf) {
        let guard = self.roots.read().unwrap_or_else(|e| e.into_inner());
        (guard.dhabaih.clone(), guard.abaar.clone(), guard.adahi.clone())
    }

    fn root(&self, target: Target) -> PathBuf {
        let guard = self.roots.read().unwrap_or_else(|e| e.into_inner());
        match target {
            Target::Dhabaih => guard.dhabaih.clone(),
            Target::Abaar => guard.abaar.clone(),
            Target::Adahi => guard.adahi.clone(),
        }
    }

    /// Folder a file lands in, created if missing.
    pub fn destination_dir(&self, req: &Begin) -> Result<PathBuf, StoreError> {
        if self.root(req.target).as_os_str().is_empty() {
            return Err(StoreError::Bad("root folder not set".to_string()));
        }
        match req.target {
            Target::Dhabaih => {
                let day = req
                    .day
                    .as_deref()
                    .ok_or_else(|| StoreError::Bad("missing day".to_string()))?;
                if !valid_day(day) {
                    return Err(StoreError::Bad("invalid day".to_string()));
                }
                let root = self.root(Target::Dhabaih);
                // لو المستخدم ظبّط الوجهة على مجلد اليوم نفسه، ما نكرّرهوش.
                if last_component_is(&root, day) {
                    Ok(root)
                } else {
                    Ok(root.join(day))
                }
            }
            Target::Abaar => {
                let well = req
                    .well
                    .ok_or_else(|| StoreError::Bad("missing well".to_string()))?;
                if well == 0 || well > 999_999 {
                    return Err(StoreError::Bad("invalid well".to_string()));
                }
                let root = self.root(Target::Abaar);
                // لو المستخدم ظبّط الوجهة على …\Media، ما نزوّدش «Media» تانية.
                if last_component_is(&root, "Media") {
                    Ok(root.join(format!("Well No.{}", well)))
                } else {
                    Ok(root.join("Media").join(format!("Well No.{}", well)))
                }
            }
            Target::Adahi => {
                // اسم الدفعة بيتكتب على التليفون وبيجي مع كل ملف.
                let folder = req
                    .folder
                    .as_deref()
                    .map(str::trim)
                    .filter(|f| !f.is_empty())
                    .ok_or_else(|| StoreError::Bad("missing folder".to_string()))?;
                // يوم الدفعة بيحدده التليفون مرة واحدة، فدفعة واحدة ماينفعش
                // تتقسم على يومين لو النقل عدّى نص الليل.
                let day = match req.day.as_deref() {
                    Some(d) if valid_day(d) => d.to_string(),
                    _ => today_label(),
                };
                Ok(self.root(Target::Adahi).join(day).join(safe_name(folder)?))
            }
        }
    }

    /// المسار المتوقّع لملف قبل ما يبدأ نقله — للعرض في القائمة من الأول.
    pub fn preview_path(&self, req: &Begin) -> Option<PathBuf> {
        self.destination_dir(req).ok().map(|dir| dir.join(&req.name))
    }

    fn partial_dir(&self, target: Target) -> PathBuf {
        self.root(target).join(".partial")
    }

    fn partial_path(&self, req: &Begin) -> PathBuf {
        self.partial_dir(req.target)
            .join(format!("{}.part", part_key(&req.transfer_id)))
    }

    /// Accept a file, and say how many bytes the PC already has.
    pub fn begin(&self, req: &Begin) -> Result<BeginOk, StoreError> {
        if req.size == 0 {
            return Err(StoreError::Bad("empty file".to_string()));
        }
        let name = safe_name(&req.name)?;
        let dir = self.destination_dir(req)?;
        fs::create_dir_all(&dir)?;

        if let Some(existing) = existing_match(&dir, &name, req.size, req.sha256.as_deref())? {
            return Ok(BeginOk {
                offset: req.size,
                already_done: true,
                destination: existing.display().to_string(),
            });
        }

        let part = self.partial_path(req);
        if let Some(parent) = part.parent() {
            fs::create_dir_all(parent)?;
        }
        let mut offset = fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
        if offset > req.size {
            let _ = fs::remove_file(&part);
            offset = 0;
        }
        OpenOptions::new().create(true).append(true).open(&part)?;
        Ok(BeginOk {
            offset,
            already_done: false,
            destination: dir.join(&name).display().to_string(),
        })
    }

    /// Append one chunk. Returns the new total. A chunk may not leave a gap.
    pub fn write_chunk(&self, req: &Begin, offset: u64, data: &[u8]) -> Result<u64, StoreError> {
        if data.len() > MAX_CHUNK {
            return Err(StoreError::Bad("chunk too large".to_string()));
        }
        if offset + data.len() as u64 > req.size {
            return Err(StoreError::Bad("chunk past end of file".to_string()));
        }
        let part = self.partial_path(req);
        let mut f = OpenOptions::new().read(true).write(true).open(&part)?;
        let have = f.metadata()?.len();
        if offset > have {
            return Err(StoreError::Bad(format!("gap: pc has {}, asked {}", have, offset)));
        }
        f.seek(SeekFrom::Start(offset))?;
        f.write_all(data)?;
        f.flush()?;
        Ok(offset + data.len() as u64)
    }

    /// Verify the whole file and move it into place. This is the only place a
    /// file is reported as received, and the phone only marks a file «تم النقل»
    /// on the answer to this call.
    pub fn finish(&self, req: &Begin) -> Result<EndOk, StoreError> {
        let name = safe_name(&req.name)?;
        let dir = self.destination_dir(req)?;
        fs::create_dir_all(&dir)?;

        let part = self.partial_path(req);
        if !part.exists() {
            if let Some(existing) = existing_match(&dir, &name, req.size, req.sha256.as_deref())? {
                return Ok(EndOk {
                    path: existing.display().to_string(),
                    size: req.size,
                    already_done: true,
                });
            }
            return Err(StoreError::Bad("no partial file on pc".to_string()));
        }

        let got = fs::metadata(&part)?.len();
        if got != req.size {
            return Err(StoreError::Bad(format!("size {} of {}", got, req.size)));
        }
        if let Some(want) = req.sha256.as_deref() {
            let have = sha256_file(&part)?;
            if !have.eq_ignore_ascii_case(want) {
                let _ = fs::remove_file(&part);
                return Err(StoreError::Bad("sha256 mismatch".to_string()));
            }
        }

        if let Some(existing) = existing_match(&dir, &name, req.size, req.sha256.as_deref())? {
            let _ = fs::remove_file(&part);
            return Ok(EndOk {
                path: existing.display().to_string(),
                size: req.size,
                already_done: true,
            });
        }

        let final_path = unique_path(&dir, &name);
        fs::rename(&part, &final_path)?;
        let written = fs::metadata(&final_path)?.len();
        if written != req.size {
            return Err(StoreError::Bad("verify failed after move".to_string()));
        }
        Ok(EndOk {
            path: final_path.display().to_string(),
            size: written,
            already_done: false,
        })
    }
}

/// `DD-MM-YYYY`, exactly. The phone sends the day of the file, not of the send.
/// تاريخ النهاردة على الكمبيوتر بصيغة DD-MM-YYYY.
pub fn today_label() -> String {
    Local::now().format("%d-%m-%Y").to_string()
}

pub fn valid_day(day: &str) -> bool {
    let b = day.as_bytes();
    if b.len() != 10 {
        return false;
    }
    if b[2] != b'-' || b[5] != b'-' {
        return false;
    }
    b.iter()
        .enumerate()
        .all(|(i, c)| i == 2 || i == 5 || c.is_ascii_digit())
}

/// A file name that is safe on Windows: no separators, no reserved characters,
/// no trailing dots or spaces.
pub fn safe_name(raw: &str) -> Result<String, StoreError> {
    let last = raw.rsplit(['/', '\\']).next().unwrap_or(raw).trim();
    if last.is_empty() || last == "." || last == ".." {
        return Err(StoreError::Bad("bad name".to_string()));
    }
    let mut out = String::with_capacity(last.len());
    for ch in last.chars() {
        let bad = ch.is_control() || matches!(ch, '<' | '>' | ':' | '"' | '|' | '?' | '*');
        out.push(if bad { '_' } else { ch });
    }
    let trimmed = out.trim_end_matches([' ', '.']).to_string();
    if trimmed.is_empty() {
        return Err(StoreError::Bad("bad name".to_string()));
    }
    Ok(truncate_name(&trimmed, 120))
}

fn truncate_name(name: &str, max: usize) -> String {
    if name.chars().count() <= max {
        return name.to_string();
    }
    let path = Path::new(name);
    let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("");
    let stem = path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("file")
        .to_string();
    let keep = max.saturating_sub(ext.chars().count() + 1);
    let short: String = stem.chars().take(keep).collect();
    if ext.is_empty() {
        short
    } else {
        format!("{}.{}", short, ext)
    }
}

/// The partial file name. Anything that is not a plain token is hashed so the
/// phone cannot talk the PC into a path of its choosing.
fn part_key(transfer_id: &str) -> String {
    let plain = !transfer_id.is_empty()
        && transfer_id.len() <= 64
        && transfer_id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_');
    if plain {
        return transfer_id.to_string();
    }
    let mut h = Sha256::new();
    h.update(transfer_id.as_bytes());
    let full = hex(&h.finalize());
    full[..32].to_string()
}

fn hex(bytes: &[u8]) -> String {
    let mut s = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        s.push_str(&format!("{:02x}", b));
    }
    s
}

fn sha256_file(path: &Path) -> Result<String, StoreError> {
    let mut f = File::open(path)?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 256 * 1024];
    loop {
        let n = f.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(hex(&hasher.finalize()))
}

/// The same file means: same name (or one of its "name (n)" copies), same size,
/// and, when the phone sent a fingerprint, the same content. Name and size alone
/// are only trusted for a client that sends no sha256.
fn existing_match(
    dir: &Path,
    name: &str,
    size: u64,
    sha256: Option<&str>,
) -> Result<Option<PathBuf>, StoreError> {
    let path = Path::new(name);
    let stem = path.file_stem().and_then(|s| s.to_str()).unwrap_or("file");
    let ext = path.extension().and_then(|e| e.to_str());
    let prefix = format!("{} (", stem);
    let suffix = ext.map(|e| format!(").{}", e)).unwrap_or_else(|| ")".to_string());

    let mut candidates = vec![dir.join(name)];
    if let Ok(entries) = fs::read_dir(dir) {
        for entry in entries.flatten() {
            let file_name = entry.file_name();
            let number = file_name
                .to_str()
                .and_then(|n| n.strip_prefix(prefix.as_str()))
                .and_then(|n| n.strip_suffix(suffix.as_str()));
            if number.is_some_and(|n| !n.is_empty() && n.bytes().all(|c| c.is_ascii_digit())) {
                candidates.push(entry.path());
            }
        }
    }

    for p in candidates {
        match fs::metadata(&p) {
            Ok(m) if m.is_file() && m.len() == size => {}
            _ => continue,
        }
        match sha256 {
            Some(want) if !sha256_file(&p)?.eq_ignore_ascii_case(want) => continue,
            _ => return Ok(Some(p)),
        }
    }
    Ok(None)
}

/// Never overwrite: a different file with the same name becomes "name (1).jpg".
fn unique_path(dir: &Path, name: &str) -> PathBuf {
    let candidate = dir.join(name);
    if !candidate.exists() {
        return candidate;
    }
    let path = Path::new(name);
    let stem = path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("file")
        .to_string();
    let ext = path.extension().and_then(|e| e.to_str()).map(|e| e.to_string());
    for i in 1..10_000u32 {
        let fname = match &ext {
            Some(e) => format!("{} ({}).{}", stem, i, e),
            None => format!("{} ({})", stem, i),
        };
        let p = dir.join(&fname);
        if !p.exists() {
            return p;
        }
    }
    candidate
}

/// هل آخر جزء في المسار هو `name` (من غير حساسية لحالة الحروف)؟
///
/// بيحمي من تكرار جزء المجلد لما المستخدم يظبّط الوجهة على المجلد نفسه:
/// `…\آبار\Media` مكانش المفروض يبقى `…\آبار\Media\Media\Well No.1`.
fn last_component_is(path: &Path, name: &str) -> bool {
    path.components()
        .next_back()
        .and_then(|c| match c {
            std::path::Component::Normal(os) => os.to_str(),
            _ => None,
        })
        .map(|last| last.eq_ignore_ascii_case(name))
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn begin(target: Target, day: Option<&str>, well: Option<u32>) -> Begin {
        Begin {
            transfer_id: "t1".to_string(),
            target,
            day: day.map(|d| d.to_string()),
            well,
            name: "IMG_1.jpg".to_string(),
            size: 10,
            sha256: None,
            folder: None,
        }
    }

    #[test]
    fn abaar_appends_media_once() {
        let store = Store::new(PathBuf::from("/d"), PathBuf::from("/a/آبار"), PathBuf::from("/ad"));
        let dir = store
            .destination_dir(&begin(Target::Abaar, None, Some(7)))
            .unwrap();
        assert!(dir.ends_with(Path::new("Media").join("Well No.7")), "{dir:?}");
    }

    #[test]
    fn abaar_does_not_repeat_media() {
        let store = Store::new(PathBuf::from("/d"), PathBuf::from("/a/آبار/Media"), PathBuf::from("/ad"));
        let dir = store
            .destination_dir(&begin(Target::Abaar, None, Some(277)))
            .unwrap();
        assert_eq!(dir, Path::new("/a/آبار/Media").join("Well No.277"));
    }

    #[test]
    fn abaar_matches_media_ignoring_case() {
        let store = Store::new(PathBuf::from("/d"), PathBuf::from("/a/آبار/media"), PathBuf::from("/ad"));
        let dir = store
            .destination_dir(&begin(Target::Abaar, None, Some(3)))
            .unwrap();
        assert_eq!(dir, Path::new("/a/آبار/media").join("Well No.3"));
    }

    #[test]
    fn adahi_uses_the_day_the_phone_pinned() {
        let store = Store::new(PathBuf::from("/d"), PathBuf::from("/a"), PathBuf::from("/ad"));
        let mut req = begin(Target::Adahi, Some("31-12-2026"), None);
        req.folder = Some("عيادة".to_string());
        assert_eq!(
            store.destination_dir(&req).unwrap(),
            Path::new("/ad/31-12-2026/عيادة")
        );
        // من غير يوم من التليفون: يوم الكمبيوتر.
        req.day = None;
        assert_eq!(
            store.destination_dir(&req).unwrap(),
            Path::new("/ad").join(today_label()).join("عيادة")
        );
    }

    #[test]
    fn adahi_uses_today_then_the_folder_name() {
        let dir = std::env::temp_dir().join(format!("adahi-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let store = Store::new(PathBuf::from("/d"), PathBuf::from("/a"), dir.clone());
        let mut req = begin(Target::Adahi, None, None);
        req.folder = Some("عيد الأضحى".to_string());
        let day = dir.join(today_label());
        assert_eq!(store.destination_dir(&req).unwrap(), day.join("عيد الأضحى"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn adahi_uses_the_name_from_the_phone_and_refuses_an_empty_one() {
        let dir = std::env::temp_dir().join(format!("adahi-name-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let day = dir.join(today_label());
        fs::create_dir_all(&day).unwrap();

        let store = Store::new(PathBuf::from("/d"), PathBuf::from("/a"), dir.clone());
        let mut req = begin(Target::Adahi, None, None);
        req.folder = Some("  عيادة  ".to_string());
        assert_eq!(store.destination_dir(&req).unwrap(), day.join("عيادة"));
        // اسم فيه مسار: بيتشال منه المسار.
        req.folder = Some("..\\..\\خارج".to_string());
        assert_eq!(store.destination_dir(&req).unwrap(), day.join("خارج"));
        // من غير اسم: مرفوض، مفيش ترقيم تلقائي.
        req.folder = None;
        assert!(store.destination_dir(&req).is_err());
        req.folder = Some("   ".to_string());
        assert!(store.destination_dir(&req).is_err());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn preview_path_matches_where_the_file_lands() {
        let store = Store::new(PathBuf::from("/d/ذبائح"), PathBuf::from("/a/آبار/Media"), PathBuf::from("/ad"));
        let abaar = begin(Target::Abaar, None, Some(277));
        assert_eq!(
            store.preview_path(&abaar),
            Some(Path::new("/a/آبار/Media").join("Well No.277").join("IMG_1.jpg"))
        );
        let dhabaih = begin(Target::Dhabaih, Some("31-12-2026"), None);
        assert_eq!(
            store.preview_path(&dhabaih),
            Some(Path::new("/d/ذبائح/31-12-2026/IMG_1.jpg").to_path_buf())
        );
    }

    #[test]
    fn dhabaih_appends_day_once() {
        let store = Store::new(PathBuf::from("/d/ذبائح"), PathBuf::from("/a"), PathBuf::from("/ad"));
        let dir = store
            .destination_dir(&begin(Target::Dhabaih, Some("31-12-2026"), None))
            .unwrap();
        assert_eq!(dir, Path::new("/d/ذبائح/31-12-2026"));
    }

    #[test]
    fn dhabaih_does_not_repeat_day() {
        let store = Store::new(PathBuf::from("/d/ذبائح/31-12-2026"), PathBuf::from("/a"), PathBuf::from("/ad"));
        let dir = store
            .destination_dir(&begin(Target::Dhabaih, Some("31-12-2026"), None))
            .unwrap();
        assert_eq!(dir, Path::new("/d/ذبائح/31-12-2026"));
    }
}
