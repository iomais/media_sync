//! The listener side: one TCP port for transfers, one UDP port so the phone can
//! find the PC by itself on the same network (no account, no internet).

use std::io;
use std::net::{TcpListener, TcpStream, UdpSocket};
use std::sync::mpsc::Sender;
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

use crate::proto::{self, kind, Begin, ChunkOk, Hello, HelloOk, Queue, QueueItem};
use crate::store::{Store, StoreError};

/// Everything the window needs to show.
#[derive(Debug, Clone)]
pub enum Event {
    Listening {
        port: u16,
    },
    DiscoveryFailed {
        message: String,
    },
    PeerConnected {
        peer: String,
    },
    PeerDisconnected {
        peer: String,
    },
    Started {
        name: String,
        size: u64,
        destination: String,
    },
    Progress {
        name: String,
        received: u64,
        size: u64,
    },
    Done {
        name: String,
        path: String,
        size: u64,
        already_done: bool,
    },
    Failed {
        name: String,
        message: String,
    },
    /// التليفون بلّغ بقائمة الدفعة قبل ما يبدأ النقل.
    Queued {
        items: Vec<QueueItem>,
    },
    /// الدفعة خلصت: وقت ما نعرض الملخّص.
    BatchEnd,
    /// اتصال سكت لحد المهلة وماكانش عليه ملف شغال: الملف اللي كان مستني
    /// يبدأ على الاتصال ده ماوصلش.
    TimedOut {
        peer: String,
    },
}

pub struct Handle {
    pub port: u16,
}

/// Start listening. `port` 0 picks a free one (used by the tests).
pub fn start(store: Arc<Store>, events: Sender<Event>, port: u16) -> io::Result<Handle> {
    let listener = TcpListener::bind(("0.0.0.0", port))?;
    let bound = listener.local_addr()?.port();
    let _ = events.send(Event::Listening { port: bound });

    let tcp_store = Arc::clone(&store);
    let tcp_events = events.clone();
    thread::Builder::new()
        .name("tcp-accept".to_string())
        .spawn(move || {
            for conn in listener.incoming() {
                let stream = match conn {
                    Ok(s) => s,
                    Err(_) => continue,
                };
                let store = Arc::clone(&tcp_store);
                let events = tcp_events.clone();
                let _ = thread::Builder::new()
                    .name("conn".to_string())
                    .spawn(move || {
                        let peer = stream
                            .peer_addr()
                            .map(|a| a.ip().to_string())
                            .unwrap_or_else(|_| "?".to_string());
                        // حالة الاتصال ده لوحده: الملف المفتوح عليه، وهل سلّم.
                        let mut current: Option<Begin> = None;
                        let mut greeted = false;
                        let mut complete = false;
                        let mut timed_out = false;
                        let mut pinged = false;
                        let _ = handle_conn(
                            stream,
                            store,
                            events.clone(),
                            peer.clone(),
                            &mut current,
                            &mut greeted,
                            &mut complete,
                            &mut timed_out,
                            &mut pinged,
                        );
                        // الاتصال قفل وملفه لسه ما خلصش: هو بس اللي يفشل.
                        if let Some(req) = current.filter(|_| !complete) {
                            let _ = events.send(Event::Failed {
                                name: req.name,
                                message: "انقطع الاتصال".to_string(),
                            });
                        }
                        if timed_out {
                            let _ = events.send(Event::TimedOut { peer: peer.clone() });
                        }
                        if greeted {
                            let _ = events.send(Event::PeerDisconnected { peer });
                        }
                    });
            }
        })?;

    let udp_events = events;
    thread::Builder::new()
        .name("discovery".to_string())
        .spawn(move || discovery(bound, udp_events))?;

    Ok(Handle { port: bound })
}

fn handle_conn(
    mut stream: TcpStream,
    store: Arc<Store>,
    events: Sender<Event>,
    peer: String,
    current: &mut Option<Begin>,
    greeted: &mut bool,
    complete: &mut bool,
    timed_out: &mut bool,
    pinged: &mut bool,
) -> io::Result<()> {
    stream.set_nodelay(true)?;
    // مهلة طويلة: التليفون ممكن يحسب بصمة فيديو كبير والاتصال مفتوح.
    stream.set_read_timeout(Some(Duration::from_secs(600)))?;

    let (k, body) = proto::read_frame(&mut stream)?;
    if k != kind::HELLO {
        proto::write_error(&mut stream, "hello", "expected hello")?;
        return Ok(());
    }
    let hello: Hello = match proto::from_json(&body) {
        Ok(h) => h,
        Err(e) => {
            proto::write_error(&mut stream, "hello", &e)?;
            return Ok(());
        }
    };
    if hello.version != proto::VERSION {
        proto::write_error(&mut stream, "version", "unsupported version")?;
        return Ok(());
    }
    proto::write_json(
        &mut stream,
        kind::HELLO_OK,
        &HelloOk {
            version: proto::VERSION,
            name: proto::hostname(),
            day: crate::store::today_label(),
        },
    )?;
    *greeted = true;
    let _ = events.send(Event::PeerConnected { peer });
    loop {
        let (k, body) = match proto::read_frame(&mut stream) {
            Ok(v) => v,
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(()),
            Err(e) if e.kind() == io::ErrorKind::ConnectionReset => return Ok(()),
            Err(e)
                if e.kind() == io::ErrorKind::WouldBlock
                    || e.kind() == io::ErrorKind::TimedOut =>
            {
                // الشبكة سكتت أكتر من المهلة: الملف اللي بيتنقل دلوقتي فشل
                // زي ما الاتصال قطع بالظبط، والاتصال ده بيتقفل على طول.
                // بناخد الملف من `current` عشان الخيط ما يبعتش فشل تاني بعده.
                // بنحترم `complete`: ملف كان موجود خلاص على الكمبيوتر مايتعلّمش فاشل.
                let req = current.take();
                if !*complete {
                    match req {
                        Some(req) => {
                            let _ = events.send(Event::Failed {
                                name: req.name,
                                message: "انقطع الاتصال".to_string(),
                            });
                        }
                        // مفيش ملف شغال على الاتصال ده، بس كان مخصّص له ملف لسه
                        // مابدأش (التليفون بيحسب البصمة والاتصال مفتوح): نقول
                        // للواجهة تفشّل اللي مستني بدل ما يفضل «ما اتبعتش».
                        // اتصال حضور (نبضة) مش ملف: سكوته مش معناه إن ملف ضاع.
                        None if !*pinged => *timed_out = true,
                        None => {}
                    }
                }
                return Ok(());
            }
            Err(e) => return Err(e),
        };

        match k {
            kind::BEGIN => {
                let req: Begin = match proto::from_json(&body) {
                    Ok(v) => v,
                    Err(e) => {
                        proto::write_error(&mut stream, "begin", &e)?;
                        continue;
                    }
                };
                match store.begin(&req) {
                    Ok(ok) => {
                        let _ = events.send(Event::Started {
                            name: req.name.clone(),
                            size: req.size,
                            destination: ok.destination.clone(),
                        });
                        // الملف موجود خلاص على الكمبيوتر: نقوله «تم النقل» على طول
                        // بدل ما يفضل متعلّق في القائمة.
                        if ok.already_done {
                            let _ = events.send(Event::Done {
                                name: req.name.clone(),
                                path: ok.destination.clone(),
                                size: req.size,
                                already_done: true,
                            });
                        }
                        proto::write_json(&mut stream, kind::BEGIN_OK, &ok)?;
                        *complete = ok.already_done;
                        *current = Some(req);
                    }
                    Err(e) => {
                        let _ = events.send(Event::Failed {
                            name: req.name.clone(),
                            message: e.to_string(),
                        });
                        store_error(&mut stream, "begin", &e)?;
                    }
                }
            }
            kind::CHUNK => {
                let req = match current.as_ref() {
                    Some(r) => r,
                    None => {
                        proto::write_error(&mut stream, "chunk", "no transfer open")?;
                        continue;
                    }
                };
                if body.len() < 8 {
                    proto::write_error(&mut stream, "chunk", "short chunk")?;
                    continue;
                }
                let offset = u64::from_be_bytes([
                    body[0], body[1], body[2], body[3], body[4], body[5], body[6], body[7],
                ]);
                let data = &body[8..];
                match store.write_chunk(req, offset, data) {
                    Ok(new_offset) => {
                        let _ = events.send(Event::Progress {
                            name: req.name.clone(),
                            received: new_offset,
                            size: req.size,
                        });
                        proto::write_json(&mut stream, kind::CHUNK_OK, &ChunkOk { offset: new_offset })?;
                    }
                    Err(e) => store_error(&mut stream, "chunk", &e)?,
                }
            }
            kind::END => {
                let req = match current.take() {
                    Some(r) => r,
                    None => {
                        proto::write_error(&mut stream, "end", "no transfer open")?;
                        continue;
                    }
                };
                match store.finish(&req) {
                    Ok(ok) => {
                        let _ = events.send(Event::Done {
                            name: req.name.clone(),
                            path: ok.path.clone(),
                            size: ok.size,
                            already_done: ok.already_done,
                        });
                        proto::write_json(&mut stream, kind::END_OK, &ok)?;
                    }
                    Err(e) => {
                        let _ = events.send(Event::Failed {
                            name: req.name.clone(),
                            message: e.to_string(),
                        });
                        store_error(&mut stream, "end", &e)?;
                    }
                }
            }
            kind::QUEUE => {
                if let Ok(queue) = proto::from_json::<Queue>(&body) {
                    let _ = events.send(Event::Queued { items: queue.items });
                }
            }
            kind::BATCH_END => {
                let _ = events.send(Event::BatchEnd);
            }
            kind::PING => {
                // نبضة الحضور: الاتصال ده مش بيحمل ملفات.
                *pinged = true;
                proto::write_frame(&mut stream, kind::PONG, &[])?
            }
            _ => {
                proto::write_error(&mut stream, "frame", "unknown frame")?;
            }
        }
    }
}

fn store_error(stream: &mut TcpStream, code: &str, e: &StoreError) -> io::Result<()> {
    proto::write_error(stream, code, &e.to_string())
}

/// Answer the phone's probe, and announce ourselves twice a second so the phone
/// can show «متصل بالكمبيوتر» without asking first.
fn discovery(port: u16, events: Sender<Event>) {
    let sock = match UdpSocket::bind(("0.0.0.0", proto::DISCOVERY_PORT)) {
        Ok(s) => s,
        Err(e) => {
            let _ = events.send(Event::DiscoveryFailed {
                message: e.to_string(),
            });
            return;
        }
    };
    let _ = sock.set_broadcast(true);
    let _ = sock.set_read_timeout(Some(Duration::from_millis(500)));

    let mut buf = [0u8; 128];
    let mut last = Instant::now();
    loop {
        if let Ok((n, peer)) = sock.recv_from(&mut buf) {
            let msg = String::from_utf8_lossy(&buf[..n]);
            if msg.trim() == proto::DISCOVERY_PROBE {
                let reply = format!("{} {} {}", proto::DISCOVERY_REPLY_PREFIX, port, proto::hostname());
                let _ = sock.send_to(reply.as_bytes(), peer);
            }
        }
        if last.elapsed() >= Duration::from_millis(500) {
            let announce = format!("{} {} {}", proto::DISCOVERY_REPLY_PREFIX, port, proto::hostname());
            let _ = sock.send_to(announce.as_bytes(), ("255.255.255.255", proto::DISCOVERY_PORT));
            last = Instant::now();
        }
    }
}
