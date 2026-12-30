#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

//! The window: picks the two root folders, listens, and shows what arrived.
//! All the real work (routing, resume, verification) lives in the
//! `media-receiver` crate next door.

use std::fs;
use std::path::PathBuf;
use std::sync::mpsc::channel;
use std::sync::{Arc, Mutex};

use media_receiver::{server, Event, Store};
use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, Manager, State};

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
struct Settings {
    dhabaih_root: String,
    abaar_root: String,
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

struct AppState {
    store: Arc<Store>,
    settings: Mutex<Settings>,
    arrivals: Mutex<Vec<Arrival>>,
    connected: Mutex<bool>,
    port: Mutex<u16>,
    /// مشكلة لازم تظهر للمستخدم: المنفذ مشغول، أو البحث في الشبكة مش شغال.
    notice: Mutex<Option<String>>,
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
        let notice = self.notice.lock().ok().and_then(|n| n.clone());
        serde_json::json!({
            "connected": connected,
            "port": port,
            "notice": notice,
            "dhabaih_root": settings.dhabaih_root,
            "abaar_root": settings.abaar_root,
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
        let title = if kind == "abaar" {
            "مجلد الآبار"
        } else {
            "مجلد الذبائح"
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
        } else {
            settings.dhabaih_root = path;
        }
        save_settings(&settings).map_err(|e| e.to_string())?;
        state.store.set_roots(
            PathBuf::from(&settings.dhabaih_root),
            PathBuf::from(&settings.abaar_root),
        );
    }
    let snapshot = state.snapshot();
    let _ = app.emit("state", &snapshot);
    Ok(snapshot)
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
                *n = Some(format!("البحث في الشبكة مش شغال: {}", message));
            }
            let _ = app.emit("notice", serde_json::json!({ "kind": "discovery", "message": message }));
        }
        Event::PeerConnected { .. } => {
            if let Ok(mut c) = state.connected.lock() {
                *c = true;
            }
        }
        Event::PeerDisconnected { .. } => {
            if let Ok(mut c) = state.connected.lock() {
                *c = false;
            }
            // ملف كان بيتنقل والاتصال اتقطع: مش هيفضل «جارٍ النقل» للأبد.
            if let Ok(mut list) = state.arrivals.lock() {
                for a in list.iter_mut().filter(|a| a.state == "run") {
                    a.state = "fail".to_string();
                    a.message = Some("انقطع الاتصال".to_string());
                }
            }
        }
        Event::Started {
            name,
            size,
            destination,
        } => {
            if let Ok(mut list) = state.arrivals.lock() {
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
            if let Ok(mut list) = state.arrivals.lock() {
                if let Some(a) = list.iter_mut().find(|a| a.name == name && a.state == "run") {
                    a.state = "ok".to_string();
                    a.received = size;
                    a.size = size;
                    a.destination = path;
                }
            }
        }
        Event::Failed { name, message } => {
            if let Ok(mut list) = state.arrivals.lock() {
                if name.is_empty() {
                    for a in list.iter_mut().filter(|a| a.state == "run") {
                        a.state = "fail".to_string();
                        a.message = Some(message.clone());
                    }
                } else if let Some(a) = list.iter_mut().find(|a| a.name == name && a.state == "run") {
                    a.state = "fail".to_string();
                    a.message = Some(message);
                }
            }
        }
    }
    let _ = app.emit("state", state.snapshot());
}

fn main() {
    tauri::Builder::default()
        .setup(|app| {
            let settings = load_settings();
            let store = Arc::new(Store::new(
                PathBuf::from(&settings.dhabaih_root),
                PathBuf::from(&settings.abaar_root),
            ));
            let (tx, rx) = channel();
            let started = server::start(Arc::clone(&store), tx, media_receiver::proto::TCP_PORT);
            let (port, notice) = match started {
                Ok(handle) => (handle.port, None),
                Err(e) => (
                    0,
                    Some(format!(
                        "المنفذ {} مشغول: {}",
                        media_receiver::proto::TCP_PORT,
                        e
                    )),
                ),
            };

            app.manage(AppState {
                store,
                settings: Mutex::new(settings),
                arrivals: Mutex::new(Vec::new()),
                connected: Mutex::new(false),
                port: Mutex::new(port),
                notice: Mutex::new(notice),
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
            get_state, pick_root, set_root, reveal
        ])
        .run(tauri::generate_context!())
        .expect("failed to start the window");
}
