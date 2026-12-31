#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

//! The window: picks the three root folders, listens, and shows what arrived.
//! All the real work (routing, resume, verification) lives in the
//! `media-receiver` crate next door.

use std::fs;
use std::path::PathBuf;
use std::sync::mpsc::channel;
use std::sync::{Arc, Mutex};

use media_receiver::proto::{Begin, QueueItem};
use media_receiver::{server, Event, Store};
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, Manager, State};

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
struct Settings {
    dhabaih_root: String,
    abaar_root: String,
    /// مجلد الأضاحي: كل دفعة بتاخد فولدر جوه فولدر تاريخ اليوم.
    #[serde(default)]
    adahi_root: String,
}

#[derive(Debug, Clone, Serialize)]
struct Arrival {
    name: String,
    size: u64,
    destination: String,
    received: u64,
    state: String,
    message: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
struct Summary {
    count: usize,
    label: String,
    folder: String,
}

struct AppState {
    store: Arc<Store>,
    settings: Mutex<Settings>,
    arrivals: Mutex<Vec<Arrival>>,
    /// مؤشر «متصل»: بيطفي بعد مهلة، عشان ما يرمشش بين الملفات.
    connected: Mutex<bool>,
    /// عدد الاتصالات المفتوحة دلوقتي.
    connections: Mutex<usize>,
    /// بيزيد مع كل اتصال جديد، عشان نعرف إن التليفون لسه موجود.
    conn_gen: Mutex<u64>,
    port: Mutex<u16>,
    notice: Mutex<Option<String>>,
    /// وجهات الملفات اللي وصلت في الدفعة الحالية، عشان نلخّصها في الآخر.
    batch: Mutex<Vec<String>>,
    batch_gen: Mutex<u64>,
    /// الدفعة الحالية وصلت بقائمة من التليفون، فآخرها بيتعرف من رسالة
    /// «خلصت» مش من السكات.
    queued: Mutex<bool>,
    summary: Mutex<Option<Summary>>,
}

impl AppState {
    fn snapshot(&self) -> serde_json::Value {
        let settings = self
            .settings
            .lock()
            .map(|s| s.clone())
            .unwrap_or_default();
        let arrivals = self.arrivals.lock().map(|a| a.clone()).unwrap_or_default();
        let connected = self.connected.lock().map(|c| *c).unwrap_or(false);
        let port = self.port.lock().map(|p| *p).unwrap_or(0);
        let notice = self.notice.lock().map(|n| n.clone()).unwrap_or_default();
        serde_json::json!({
            "notice": notice,
            "connected": connected,
            "port": port,
            "dhabaih_root": settings.dhabaih_root,
            "abaar_root": settings.abaar_root,
            "adahi_root": settings.adahi_root,
            "arrivals": arrivals,
        })
    }
}

fn settings_path() -> PathBuf {
    let base = std::env::var("APPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(|_| std::env::temp_dir());
    base.join("MediaReceiver").join("settings.json")
}

fn load_settings() -> Settings {
    fs::read_to_string(settings_path())
        .ok()
        .and_then(|raw| serde_json::from_str(&raw).ok())
        .unwrap_or_default()
}

fn save_settings(settings: &Settings) -> std::io::Result<()> {
    let path = settings_path();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let body = serde_json::to_string_pretty(settings).unwrap_or_else(|_| "{}".to_string());
    fs::write(path, body)
}

#[tauri::command]
fn get_state(state: State<AppState>) -> serde_json::Value {
    state.snapshot()
}

#[tauri::command]
async fn pick_root(kind: String) -> Result<Option<String>, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let title = match kind.as_str() {
            "abaar" => "مجلد الآبار",
            "adahi" => "مجلد الأضاحي",
            _ => "مجلد الذبائح",
        };
        rfd::FileDialog::new()
            .set_title(title)
            .pick_folder()
            .map(|p| p.to_string_lossy().to_string())
    })
    .await
    .map_err(|e| e.to_string())
}

#[tauri::command]
fn set_root(
    app: AppHandle,
    state: State<AppState>,
    kind: String,
    path: String,
) -> Result<serde_json::Value, String> {
    {
        let mut settings = state.settings.lock().map_err(|e| e.to_string())?;
        if kind == "abaar" {
            settings.abaar_root = path;
        } else if kind == "adahi" {
            settings.adahi_root = path;
        } else {
            settings.dhabaih_root = path;
        }
        save_settings(&settings).map_err(|e| e.to_string())?;
        state.store.set_roots(
            PathBuf::from(&settings.dhabaih_root),
            PathBuf::from(&settings.abaar_root),
            PathBuf::from(&settings.adahi_root),
        );
    }
    let snapshot = state.snapshot();
    let _ = app.emit("state", &snapshot);
    Ok(snapshot)
}

/// زرار «فتح» في كارت المجلد: بيفتح مجلد النهاردة، ولو مش موجود بيفتح الجذر.
#[tauri::command]
fn open_folder(state: State<AppState>, kind: String) {
    let target = match kind.as_str() {
        "abaar" => media_receiver::proto::Target::Abaar,
        "adahi" => media_receiver::proto::Target::Adahi,
        _ => media_receiver::proto::Target::Dhabaih,
    };
    let path = state.store.open_target(target);
    reveal(path.display().to_string());
}

#[tauri::command]
fn reveal(path: String) {
    #[cfg(windows)]
    {
        let _ = std::process::Command::new("explorer").arg(path).spawn();
    }
    #[cfg(not(windows))]
    {
        let _ = path;
    }
}

fn forward(app: &AppHandle, event: Event) {
    let state = app.state::<AppState>();
    match event {
        Event::Listening { port } => {
            if let Ok(mut p) = state.port.lock() {
                *p = port;
            }
        }
        Event::DiscoveryFailed { message } => {
            if let Ok(mut n) = state.notice.lock() {
                *n = Some(format!("التليفون مش هيلاقي الكمبيوتر: {}", message));
            }
        }
        Event::PeerConnected { .. } => {
            if let Ok(mut c) = state.connections.lock() {
                *c += 1;
            }
            if let Ok(mut g) = state.conn_gen.lock() {
                *g += 1;
            }
            if let Ok(mut c) = state.connected.lock() {
                *c = true;
            }
        }
        Event::PeerDisconnected { .. } => {
            let open = match state.connections.lock() {
                Ok(mut c) => {
                    *c = c.saturating_sub(1);
                    *c
                }
                Err(_) => 0,
            };
            // التليفون اختفى (اتقفل أو الشبكة فصلت): بعد دقيقة من غير أي
            // اتصال جديد، اللي لسه منتظر يتقفل.
            if open == 0 {
                let indicator = app.clone();
                std::thread::spawn(move || {
                    std::thread::sleep(std::time::Duration::from_secs(3));
                    let st = indicator.state::<AppState>();
                    if st.connections.lock().map(|c| *c).unwrap_or(0) == 0 {
                        if let Ok(mut c) = st.connected.lock() {
                            *c = false;
                        }
                        let _ = indicator.emit("state", st.snapshot());
                    }
                });
                let generation = state.conn_gen.lock().map(|g| *g).unwrap_or(0);
                let handle = app.clone();
                std::thread::spawn(move || {
                    std::thread::sleep(std::time::Duration::from_secs(60));
                    let st = handle.state::<AppState>();
                    if st.conn_gen.lock().map(|g| *g).unwrap_or(0) != generation {
                        return;
                    }
                    fail_waiting(&st);
                    if let Ok(mut q) = st.queued.lock() {
                        *q = false;
                    }
                    let _ = handle.emit("state", st.snapshot());
                    show_summary(&handle, &st);
                });
            }
            let drained = open == 0
                && state
                    .arrivals
                    .lock()
                    .map(|l| !l.iter().any(|a| a.state == "run" || a.state == "wait"))
                    .unwrap_or(false);
            let queued = state.queued.lock().map(|q| *q).unwrap_or(false);
            if queued && drained {
                if let Ok(mut q) = state.queued.lock() {
                    *q = false;
                }
                let handle = app.clone();
                std::thread::spawn(move || {
                    std::thread::sleep(std::time::Duration::from_millis(1200));
                    let st = handle.state::<AppState>();
                    show_summary(&handle, &st);
                });
            }
        }
        Event::Started {
            name,
            size,
            destination,
        } => {
            if let Ok(mut list) = state.arrivals.lock() {
                // الملف اللي كان «في الانتظار» بيبقى هو نفسه «جارٍ النقل».
                // المنتظر أولاً، وبعده صف نفس الملف اللي فشل، أو لسه «جارٍ النقل» على
                // اتصال قديم مقطوع: من غير تكرار.
                let found = list
                    .iter()
                    .position(|a| a.name == name && a.state == "wait")
                    .or_else(|| {
                        list.iter().position(|a| {
                            a.name == name && a.state != "ok" && a.destination == destination
                        })
                    });
                if let Some(a) = found.map(|i| &mut list[i]) {
                    a.state = "run".to_string();
                    a.received = 0;
                    a.message = None;
                    a.size = size;
                    a.destination = destination;
                } else {
                    list.insert(
                        0,
                        Arrival {
                            name,
                            size,
                            destination,
                            received: 0,
                            state: "run".to_string(),
                            message: None,
                        },
                    );
                    if list.len() > 300 {
                        list.truncate(300);
                    }
                }
            }
        }
        Event::Progress {
            name,
            received,
            size,
        } => {
            if let Ok(mut list) = state.arrivals.lock() {
                if let Some(a) = list.iter_mut().find(|a| a.name == name && a.state == "run") {
                    a.received = received;
                    a.size = size;
                }
            }
        }
        Event::Done {
            name, path, size, ..
        } => {
            {
                let mut batch = state.batch.lock().map(|b| b.clone()).unwrap_or_default();
                batch.push(path.clone());
                if let Ok(mut b) = state.batch.lock() {
                    *b = batch.clone();
                }
                if let Ok(mut g) = state.batch_gen.lock() {
                    *g += 1;
                }
                // التليفون الجديد بيقول بنفسه لما الدفعة تخلص، فبنستنى رسالته.
                // التليفون القديم مايقولهاش، فبنسيب مهلة سكات زي الأول.
                let queued = state.queued.lock().map(|q| *q).unwrap_or(false);
                if !queued {
                    let generation = state.batch_gen.lock().map(|g| *g).unwrap_or(0);
                    let handle = app.clone();
                    std::thread::spawn(move || {
                        std::thread::sleep(std::time::Duration::from_secs(4));
                        let st = handle.state::<AppState>();
                        let current = st.batch_gen.lock().map(|g| *g).unwrap_or(0);
                        if current != generation {
                            return;
                        }
                        show_summary(&handle, &st);
                    });
                }
            }
            if let Ok(mut list) = state.arrivals.lock() {
                if let Some(a) = list.iter_mut().find(|a| a.name == name && a.state == "run") {
                    a.state = "ok".to_string();
                    a.received = size;
                    a.size = size;
                    a.destination = path;
                }
            }
        }
        Event::Queued { items } => {
            if let Ok(mut q) = state.queued.lock() {
                *q = true;
            }
            // المساحة: الدفعة كلها معروفة دلوقتي، فبنحذر قبل ما النقل يموت في النص.
            if let Some(first) = items.first() {
                let needed: u64 = items.iter().map(|i| i.size).sum();
                let root = state.store.root_of(first.target);
                if let Some(free) = media_receiver::store::free_space(&root) {
                    if let Some(warning) = media_receiver::store::space_warning(needed, free) {
                        if let Ok(mut notice) = state.notice.lock() {
                            *notice = Some(warning);
                        }
                    }
                }
            }
            if let Ok(mut list) = state.arrivals.lock() {
                // أي ملفات مستنية من دفعة قديمة تتشال، والقائمة الجديدة تتحط
                // فوق بترتيب الإرسال: اللي بيتنقل دلوقتي فوق، واللي مستني تحته.
                list.retain(|a| {
                    a.state != "wait"
                        && !(a.state == "fail"
                            && items.iter().any(|it| {
                                it.name == a.name
                                    && preview_destination(&state.store, it) == a.destination
                            }))
                });
                let mut fresh: Vec<Arrival> = items
                    .iter()
                    .map(|it| Arrival {
                        name: it.name.clone(),
                        size: it.size,
                        destination: preview_destination(&state.store, it),
                        received: 0,
                        state: "wait".to_string(),
                        message: None,
                    })
                    .collect();
                fresh.append(&mut list);
                if fresh.len() > 300 {
                    fresh.truncate(300);
                }
                *list = fresh;
            }
        }
        Event::TimedOut { .. } => {
            // اتصال سكت لحد المهلة وماكانش عليه ملف شغال: الملف اللي كان
            // دوره في الدفعة ماوصلش، وبنقول السبب بصراحة بدل «ما اتبعتش».
            if let Ok(mut list) = state.arrivals.lock() {
                let running = list.iter().any(|a| a.state == "run");
                if !running {
                    if let Some(a) = list.iter_mut().find(|a| a.state == "wait") {
                        a.state = "fail".to_string();
                        a.message = Some("انقطع الاتصال".to_string());
                    }
                }
            }
        }
        Event::BatchEnd => {
            if let Ok(mut q) = state.queued.lock() {
                *q = false;
            }
            // تحذير المساحة بيخص الدفعة اللي خلصت.
            if let Ok(mut notice) = state.notice.lock() {
                if notice
                    .as_deref()
                    .map(|n| n.starts_with("المساحة على الكمبيوتر"))
                    .unwrap_or(false)
                {
                    *notice = None;
                }
            }
            // الدفعة خلصت (أو اتلغت): مفيش حاجة تفضل «في الانتظار».
            fail_waiting(&state);
            // مهلة صغيرة عشان آخر ملف يظهر «تم النقل» قبل النافذة.
            let handle = app.clone();
            std::thread::spawn(move || {
                std::thread::sleep(std::time::Duration::from_millis(800));
                let st = handle.state::<AppState>();
                show_summary(&handle, &st);
            });
        }
        Event::Failed { name, message } => {
            if let Ok(mut list) = state.arrivals.lock() {
                // الصف اللي بيتنقل، ولو الرفض حصل في البداية يبقى لسه منتظر.
                let found = list
                    .iter()
                    .position(|a| a.name == name && a.state == "run")
                    .or_else(|| list.iter().position(|a| a.name == name && a.state == "wait"));
                if let Some(a) = found.map(|i| &mut list[i]) {
                    a.state = "fail".to_string();
                    a.message = Some(message);
                }
            }
        }
    }
    let _ = app.emit("state", state.snapshot());
}

fn fail_waiting(st: &State<AppState>) {
    if let Ok(mut list) = st.arrivals.lock() {
        for a in list.iter_mut().filter(|a| a.state == "wait") {
            a.state = "fail".to_string();
            a.message = Some("ما اتبعتش".to_string());
        }
    }
}

/// بيعرض ملخّص الدفعة مرة واحدة: اللي بياخد المسارات بيفضّيها، فأي نداء
/// تاني مالوش حاجة يعرضها.
fn show_summary(handle: &AppHandle, st: &State<AppState>) {
    let paths = {
        let mut b = match st.batch.lock() {
            Ok(b) => b,
            Err(_) => return,
        };
        std::mem::take(&mut *b)
    };
    if paths.is_empty() {
        return;
    }
    let summary = build_summary(&paths);
    if let Ok(mut slot) = st.summary.lock() {
        *slot = Some(summary);
    }
    show_summary_window(handle);
}

/// مسار الملف المتوقّع قبل ما يبدأ نقله، عشان يظهر في القائمة من الأول.
fn preview_destination(store: &Store, item: &QueueItem) -> String {
    let req = Begin {
        transfer_id: item.transfer_id.clone(),
        target: item.target,
        day: item.day.clone(),
        well: item.well,
        folder: item.folder.clone(),
        name: item.name.clone(),
        size: item.size,
        sha256: None,
    };
    store
        .preview_path(&req)
        .map(|p| p.display().to_string())
        .unwrap_or_default()
}

/// ملخّص الدفعة: العدد، واسم المجلد، والمجلد اللي يفتح.
fn build_summary(paths: &[String]) -> Summary {
    let mut folders: Vec<PathBuf> = Vec::new();
    for p in paths {
        if let Some(parent) = PathBuf::from(p).parent() {
            let parent = parent.to_path_buf();
            if !folders.iter().any(|f| f == &parent) {
                folders.push(parent);
            }
        }
    }
    let folder = if folders.len() == 1 {
        folders[0].clone()
    } else {
        common_parent(&folders).unwrap_or_else(|| folders.first().cloned().unwrap_or_default())
    };
    let label = folder
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_default();
    Summary {
        count: paths.len(),
        label,
        folder: folder.display().to_string(),
    }
}

fn common_parent(folders: &[PathBuf]) -> Option<PathBuf> {
    let first = folders.first()?.clone();
    let mut common = first;
    for f in folders.iter().skip(1) {
        while !f.starts_with(&common) {
            if !common.pop() {
                return None;
            }
        }
    }
    Some(common)
}

fn show_summary_window(app: &AppHandle) {
    if let Some(existing) = app.get_webview_window("summary") {
        let _ = existing.close();
    }
    let _ = tauri::WebviewWindowBuilder::new(app, "summary", tauri::WebviewUrl::App("summary.html".into()))
        .title("تم الاستلام")
        .inner_size(420.0, 240.0)
        .decorations(false)
        .always_on_top(true)
        .resizable(false)
        .center()
        .build();
}

#[tauri::command]
fn get_summary(state: State<AppState>) -> Option<Summary> {
    state.summary.lock().ok().and_then(|s| s.clone())
}

#[tauri::command]
fn open_summary_folder(state: State<AppState>) {
    if let Some(summary) = state.summary.lock().ok().and_then(|s| s.clone()) {
        #[cfg(windows)]
        {
            let _ = std::process::Command::new("explorer").arg(summary.folder).spawn();
        }
        #[cfg(not(windows))]
        {
            let _ = summary;
        }
    }
}

#[tauri::command]
fn close_summary(app: AppHandle) {
    if let Some(window) = app.get_webview_window("summary") {
        let _ = window.close();
    }
}

fn main() {
    tauri::Builder::default()
        .setup(|app| {
            let settings = load_settings();
            let store = Arc::new(Store::new(
                PathBuf::from(&settings.dhabaih_root),
                PathBuf::from(&settings.abaar_root),
                PathBuf::from(&settings.adahi_root),
            ));
            let (tx, rx) = channel();
            let (port, notice) =
                match server::start(Arc::clone(&store), tx, media_receiver::proto::TCP_PORT) {
                    Ok(h) => (h.port, None),
                    Err(e) => (
                        0,
                        Some(format!("الاستقبال مش شغال، ممكن البرنامج مفتوح مرتين: {}", e)),
                    ),
                };

            app.manage(AppState {
                store,
                settings: Mutex::new(settings),
                arrivals: Mutex::new(Vec::new()),
                connected: Mutex::new(false),
                connections: Mutex::new(0),
                conn_gen: Mutex::new(0),
                port: Mutex::new(port),
                notice: Mutex::new(notice),
                batch: Mutex::new(Vec::new()),
                batch_gen: Mutex::new(0),
                queued: Mutex::new(false),
                summary: Mutex::new(None),
            });

            let handle = app.handle().clone();
            std::thread::spawn(move || {
                for event in rx {
                    forward(&handle, event);
                }
            });
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            get_state,
            pick_root,
            set_root,
            reveal,
            get_summary,
            open_folder,
            open_summary_folder,
            close_summary,
        ])
        .run(tauri::generate_context!())
        .expect("failed to start the window");
}
