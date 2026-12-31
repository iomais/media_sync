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

    /// يوم الدفعة من التليفون لو سليم، وإلا النهاردة (تليفون قديم).
    fn adahi_day_dir(&self, day: Option<&str>) -> PathBuf {
        let day = day.filter(|d| valid_day(d)).map(str::to_string);
        self.root(Target::Adahi).join(day.unwrap_or_else(today_label))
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
                Ok(self.adahi_day_dir(req.day.as_deref()).join(safe_name(folder)?))
            }
        }
    }

    /// الجذر اللي بيتبني عليه كل حاجة للوجهة دي.
    pub fn root_of(&self, target: Target) -> PathBuf {
        self.root(target)
    }

    /// المجلد اللي زرار «فتح» بيفتحه: مجلد النهاردة لو موجود، وإلا الجذر.
    pub fn open_target(&self, target: Target) -> PathBuf {
        let root = self.root(target);
        match target {
            Target::Abaar => {
                let media = if last_component_is(&root, "Media") {
                    root.clone()
                } else {
                    root.join("Media")
                };
                if media.is_dir() {
                    media
                } else {
                    root
                }
            }
            _ => {
                let day = root.join(today_label());
                if day.is_dir() {
                    day
                } else {
                    root
                }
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
/// المساحة الفاضية على القرص اللي فيه المسار ده (ويندوز).
#[cfg(windows)]
pub fn free_space(path: &Path) -> Option<u64> {
    use std::os::windows::ffi::OsStrExt;

    #[link(name = "kernel32")]
    extern "system" {
        fn GetDiskFreeSpaceExW(
            directory: *const u16,
            free_for_caller: *mut u64,
            total: *mut u64,
            total_free: *mut u64,
        ) -> i32;
    }

    let mut wide: Vec<u16> = path.as_os_str().encode_wide().collect();
    wide.push(0);
    let mut free_for_caller = 0u64;
    let mut total = 0u64;
    let mut total_free = 0u64;
    let ok = unsafe {
        GetDiskFreeSpaceExW(
            wide.as_ptr(),
            &mut free_for_caller,
            &mut total,
            &mut total_free,
        )
    };
    if ok == 0 {
        None
    } else {
        Some(free_for_caller)
    }
}

#[cfg(not(windows))]
pub fn free_space(_path: &Path) -> Option<u64> {
    None
}

/// مساحة أمان بنسيبها فاضية على القرص.
const SPACE_MARGIN: u64 = 200 * 1024 * 1024;

/// تحذير المساحة: `None` يعني المساحة كفاية.
pub fn space_warning(needed: u64, free: u64) -> Option<String> {
    if free > needed + SPACE_MARGIN {
        return None;
    }
    Some(format!(
        "المساحة على الكمبيوتر قربت تخلص: الدفعة محتاجة {} والمساحة الفاضية {}. افرّغ مساحة قبل ما تنقل.",
        human_size(needed),
        human_size(free)
    ))
}

fn human_size(bytes: u64) -> String {
    const GB: f64 = 1024.0 * 1024.0 * 1024.0;
    const MB: f64 = 1024.0 * 1024.0;
    let value = bytes as f64;
    if value >= GB {
        format!("{:.1} GB", value / GB)
    } else if value >= MB {
        format!("{:.0} MB", value / MB)
    } else {
        format!("{} KB", bytes / 1024)
    }
}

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
    fn open_target_uses_today_then_the_root() {
        let dir = std::env::temp_dir().join(format!("open-target-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let dhab = dir.join("ذبائح");
        fs::create_dir_all(&dhab).unwrap();
        let store = Store::new(dhab.clone(), dir.join("آبار"), dir.join("أضاحي"));

        // مفيش مجلد النهاردة: بيفتح الجذر.
        assert_eq!(store.open_target(Target::Dhabaih), dhab);
        // أول ما مجلد النهاردة يتعمل، بيفتحه.
        let day = dhab.join(today_label());
        fs::create_dir_all(&day).unwrap();
        assert_eq!(store.open_target(Target::Dhabaih), day);

        // آبار: مجلد Media لو موجود، وإلا الجذر.
        let abaar = dir.join("آبار");
        fs::create_dir_all(&abaar).unwrap();
        assert_eq!(store.open_target(Target::Abaar), abaar);
        let media = abaar.join("Media");
        fs::create_dir_all(&media).unwrap();
        assert_eq!(store.open_target(Target::Abaar), media);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn space_warning_only_when_space_is_tight() {
        const GB: u64 = 1024 * 1024 * 1024;
        assert!(space_warning(GB, 10 * GB).is_none());
        let warning = space_warning(3 * GB, 1 * GB).expect("لازم يحذر");
        assert!(warning.contains("3.0 GB"), "{warning}");
        assert!(warning.contains("1.0 GB"), "{warning}");
        // المساحة مساوية للمطلوب بالظبط: تحذير (مفيش هامش).
        assert!(space_warning(GB, GB).is_some());
    }

    #[test]
    fn adahi_uses_the_day_the_phone_pinned() {
        let store = Store::new(PathBuf::from("/d"), PathBuf::from("/a"), PathBuf::from("/ad"));
        let mut req = begin(Target::Adahi, Some("31-12-2026"), None);
        req.folder = Some("عيادة".to_string());
        assert_eq!(store.destination_dir(&req).unwrap(), Path::new("/ad/31-12-2026/عيادة"));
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
