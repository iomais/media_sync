//! End to end checks: a client speaks the real protocol to the real server.

use std::fs;
use std::net::TcpStream;
use std::path::PathBuf;
use std::sync::mpsc::channel;
use std::sync::Arc;

use media_receiver::proto::{self, kind, Begin, BeginOk, ChunkOk, EndOk, Hello, Queue, QueueItem, Target};
use media_receiver::{server, Event, Store};

fn temp_root(tag: &str) -> PathBuf {
    let mut p = std::env::temp_dir();
    p.push(format!("media-receiver-test-{}-{}", tag, std::process::id()));
    let _ = fs::remove_dir_all(&p);
    fs::create_dir_all(&p).unwrap();
    p
}

fn connect(port: u16) -> TcpStream {
    let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
    proto::write_json(
        &mut s,
        kind::HELLO,
        &Hello {
            version: proto::VERSION,
            device: "test".to_string(),
        },
    )
    .unwrap();
    let (k, body) = proto::read_frame(&mut s).unwrap();
    assert_eq!(k, kind::HELLO_OK, "hello failed: {:?}", String::from_utf8_lossy(&body));
    s
}

fn send_begin(s: &mut TcpStream, req: &Begin) -> BeginOk {
    proto::write_json(s, kind::BEGIN, req).unwrap();
    let (k, body) = proto::read_frame(s).unwrap();
    assert_eq!(
        k,
        kind::BEGIN_OK,
        "begin failed: {:?}",
        String::from_utf8_lossy(&body)
    );
    proto::from_json(&body).unwrap()
}

fn send_chunk(s: &mut TcpStream, offset: u64, data: &[u8]) -> ChunkOk {
    let mut payload = Vec::with_capacity(8 + data.len());
    payload.extend_from_slice(&offset.to_be_bytes());
    payload.extend_from_slice(data);
    proto::write_frame(s, kind::CHUNK, &payload).unwrap();
    let (k, body) = proto::read_frame(s).unwrap();
    assert_eq!(
        k,
        kind::CHUNK_OK,
        "chunk failed: {:?}",
        String::from_utf8_lossy(&body)
    );
    proto::from_json(&body).unwrap()
}

fn send_end(s: &mut TcpStream) -> EndOk {
    proto::write_frame(s, kind::END, &[]).unwrap();
    let (k, body) = proto::read_frame(s).unwrap();
    assert_eq!(
        k,
        kind::END_OK,
        "end failed: {:?}",
        String::from_utf8_lossy(&body)
    );
    proto::from_json(&body).unwrap()
}

fn dhabaih_req(name: &str, size: u64) -> Begin {
    Begin {
        transfer_id: "tid-1".to_string(),
        target: Target::Dhabaih,
        day: Some("30-12-2026".to_string()),
        well: None,
        folder: None,
        name: name.to_string(),
        size,
        sha256: None,
    }
}

#[test]
fn dhabaih_lands_in_day_folder() {
    let root = temp_root("dhab");
    let store = Arc::new(Store::new(root.join("ذبائح"), root.join("آبار"), root.join("أضاحي")));
    let (tx, _rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    let data = b"first photo bytes".to_vec();
    let mut s = connect(h.port);
    let req = dhabaih_req("IMG_20261230_101500.jpg", data.len() as u64);
    let ok = send_begin(&mut s, &req);
    assert_eq!(ok.offset, 0);
    assert!(!ok.already_done);

    send_chunk(&mut s, 0, &data[..5]);
    let after = send_chunk(&mut s, 5, &data[5..]);
    assert_eq!(after.offset, data.len() as u64);

    let end = send_end(&mut s);
    assert!(!end.already_done);
    assert_eq!(end.size, data.len() as u64);
    assert_eq!(fs::read(&end.path).unwrap(), data);
    assert!(end.path.contains("30-12-2026"), "path was {}", end.path);
}

#[test]
fn abaar_lands_under_media_well_folder() {
    let root = temp_root("abaar");
    let store = Arc::new(Store::new(root.join("ذبائح"), root.join("آبار"), root.join("أضاحي")));
    let (tx, _rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    let data = b"video bytes".to_vec();
    let mut s = connect(h.port);
    let req = Begin {
        transfer_id: "tid-2".to_string(),
        target: Target::Abaar,
        day: None,
        well: Some(251),
        folder: None,
        name: "VID_20261230_121040.mp4".to_string(),
        size: data.len() as u64,
        sha256: None,
    };
    let ok = send_begin(&mut s, &req);
    assert_eq!(ok.offset, 0);
    send_chunk(&mut s, 0, &data);
    let end = send_end(&mut s);
    assert_eq!(fs::read(&end.path).unwrap(), data);
    assert!(end.path.contains("Media"), "path was {}", end.path);
    assert!(end.path.contains("Well No.251"), "path was {}", end.path);
}

#[test]
fn interrupted_transfer_resumes_where_it_stopped() {
    let root = temp_root("resume");
    let store = Arc::new(Store::new(root.join("ذبائح"), root.join("آبار"), root.join("أضاحي")));
    let (tx, _rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    let data: Vec<u8> = (0..40_000u32).map(|i| (i % 251) as u8).collect();
    let req = dhabaih_req("VID_big.mp4", data.len() as u64);

    {
        let mut s = connect(h.port);
        let ok = send_begin(&mut s, &req);
        assert_eq!(ok.offset, 0);
        send_chunk(&mut s, 0, &data[..12_345]);
        // the phone drops here: no END, connection just closes
    }

    let mut s = connect(h.port);
    let ok = send_begin(&mut s, &req);
    assert_eq!(ok.offset, 12_345, "should resume at the byte we stopped at");
    assert!(!ok.already_done);
    let next = send_chunk(&mut s, ok.offset, &data[12_345..]);
    assert_eq!(next.offset, data.len() as u64);
    let end = send_end(&mut s);
    assert_eq!(fs::read(&end.path).unwrap(), data);
}

#[test]
fn same_file_twice_is_not_duplicated() {
    let root = temp_root("dupe");
    let store = Arc::new(Store::new(root.join("ذبائح"), root.join("آبار"), root.join("أضاحي")));
    let (tx, _rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    let data = b"same bytes".to_vec();
    let req = dhabaih_req("IMG_same.jpg", data.len() as u64);

    {
        let mut s = connect(h.port);
        send_begin(&mut s, &req);
        send_chunk(&mut s, 0, &data);
        let end = send_end(&mut s);
        assert!(!end.already_done);
    }

    let mut s = connect(h.port);
    let ok = send_begin(&mut s, &req);
    assert!(ok.already_done, "second send must not copy again");
    assert_eq!(ok.offset, data.len() as u64);
    let end = send_end(&mut s);
    assert!(end.already_done);

    let dir = root.join("ذبائح").join("30-12-2026");
    let count = fs::read_dir(&dir).unwrap().count();
    assert_eq!(count, 1, "one file only in {}", dir.display());
}

#[test]
fn sha256_is_checked_before_the_file_is_accepted() {
    let root = temp_root("sha");
    let store = Arc::new(Store::new(root.join("ذبائح"), root.join("آبار"), root.join("أضاحي")));
    let (tx, _rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    let data = b"bytes that do not match the hash".to_vec();
    let mut s = connect(h.port);
    let req = Begin {
        transfer_id: "tid-sha".to_string(),
        target: Target::Dhabaih,
        day: Some("30-12-2026".to_string()),
        well: None,
        folder: None,
        name: "IMG_sha.jpg".to_string(),
        size: data.len() as u64,
        sha256: Some("0000000000000000000000000000000000000000000000000000000000000000".to_string()),
    };
    send_begin(&mut s, &req);
    send_chunk(&mut s, 0, &data);
    proto::write_frame(&mut s, kind::END, &[]).unwrap();
    let (k, body) = proto::read_frame(&mut s).unwrap();
    assert_eq!(k, kind::ERROR, "bad hash must be refused");
    let err: proto::ErrorMsg = proto::from_json(&body).unwrap();
    assert_eq!(err.code, "end");

    let dir = root.join("ذبائح").join("30-12-2026");
    assert_eq!(fs::read_dir(&dir).unwrap().count(), 0, "nothing lands unverified");
}

#[test]
fn bad_day_and_bad_well_are_refused() {
    let root = temp_root("bad");
    let store = Arc::new(Store::new(root.join("ذبائح"), root.join("آبار"), root.join("أضاحي")));
    let (tx, _rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    let mut s = connect(h.port);
    let mut req = dhabaih_req("x.jpg", 3);
    req.day = Some("30/12/2026".to_string());
    proto::write_json(&mut s, kind::BEGIN, &req).unwrap();
    let (k, _b) = proto::read_frame(&mut s).unwrap();
    assert_eq!(k, kind::ERROR);

    let mut req2 = req.clone();
    req2.day = None;
    req2.target = Target::Abaar;
    req2.well = Some(0);
    proto::write_json(&mut s, kind::BEGIN, &req2).unwrap();
    let (k2, _b2) = proto::read_frame(&mut s).unwrap();
    assert_eq!(k2, kind::ERROR);
}

#[test]
fn a_name_with_a_path_cannot_escape_the_root() {
    let root = temp_root("escape");
    let store = Arc::new(Store::new(root.join("ذبائح"), root.join("آبار"), root.join("أضاحي")));
    let (tx, _rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    let data = b"payload".to_vec();
    let mut s = connect(h.port);
    let mut req = dhabaih_req("../../evil.jpg", data.len() as u64);
    req.name = "../../evil.jpg".to_string();
    let ok = send_begin(&mut s, &req);
    send_chunk(&mut s, 0, &data);
    let end = send_end(&mut s);
    let path = PathBuf::from(&end.path);
    assert!(path.starts_with(root.join("ذبائح")), "escaped to {}", end.path);
    assert_eq!(path.file_name().unwrap().to_str().unwrap(), "evil.jpg");
}

/// Same name and size but different content must be copied, not skipped, and
/// sending either one again must not create a third copy.
#[test]
fn same_name_and_size_with_different_content_is_kept() {
    use sha2::{Digest, Sha256};
    let root = temp_root("collide");
    let store = Arc::new(Store::new(root.join("ذبائح"), root.join("آبار"), root.join("أضاحي")));
    let (tx, _rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    for (round, data) in [b"AAAA", b"BBBB", b"AAAA", b"BBBB"].iter().enumerate() {
        let mut s = connect(h.port);
        let mut req = dhabaih_req("IMG.jpg", 4);
        req.transfer_id = format!("tid-{}", round);
        req.sha256 = Some(Sha256::digest(&data[..]).iter().map(|b| format!("{:02x}", b)).collect());
        let ok = send_begin(&mut s, &req);
        assert_eq!(ok.already_done, round >= 2, "round {}", round);
        if !ok.already_done {
            send_chunk(&mut s, 0, &data[..]);
        }
        let end = send_end(&mut s);
        assert_eq!(fs::read(&end.path).unwrap(), data.to_vec());
    }

    let dir = root.join("ذبائح").join("30-12-2026");
    assert_eq!(fs::read_dir(&dir).unwrap().count(), 2);
}

#[test]
fn queue_and_batch_end_are_reported() {
    let root = temp_root("queue");
    let store = Arc::new(Store::new(root.join("ذبائح"), root.join("آبار"), root.join("أضاحي")));
    let (tx, rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    let mut s = connect(h.port);
    let queue = Queue {
        items: vec![
            QueueItem {
                transfer_id: "tid-a".to_string(),
                name: "IMG_1.jpg".to_string(),
                size: 5,
                target: Target::Dhabaih,
                day: Some("30-12-2026".to_string()),
                well: None,
                folder: None,
            },
            QueueItem {
                transfer_id: "tid-b".to_string(),
                name: "VID_2.mp4".to_string(),
                size: 9,
                target: Target::Abaar,
                day: None,
                well: Some(277),
                folder: None,
            },
        ],
    };
    // الرسالتين من غير أي رد: القائمة والدفعة خلصت.
    proto::write_json(&mut s, kind::QUEUE, &queue).unwrap();
    proto::write_frame(&mut s, kind::BATCH_END, &[]).unwrap();
    drop(s);

    let mut queued = None;
    let mut ended = false;
    while let Ok(ev) = rx.recv_timeout(std::time::Duration::from_secs(3)) {
        match ev {
            Event::Queued { items } => queued = Some(items.len()),
            Event::BatchEnd => {
                ended = true;
                break;
            }
            _ => {}
        }
    }
    assert_eq!(queued, Some(2), "queue was not announced");
    assert!(ended, "batch end was not reported");
}

#[test]
fn adahi_batch_lands_in_today_then_its_folder() {
    let root = temp_root("adahi");
    let store = Arc::new(Store::new(
        root.join("ذبائح"),
        root.join("آبار"),
        root.join("أضاحي"),
    ));
    let (tx, _rx) = channel();
    let h = server::start(store, tx, 0).unwrap();

    // الاسم جاي من التليفون مع الإرسال نفسه.
    let data = b"adahi bytes".to_vec();
    let mut s = connect(h.port);
    let req = Begin {
        transfer_id: "tid-adahi".to_string(),
        target: Target::Adahi,
        day: None,
        well: None,
        folder: Some("دفعة 1".to_string()),
        name: "IMG_20261231_120000.jpg".to_string(),
        size: data.len() as u64,
        sha256: None,
    };
    send_begin(&mut s, &req);
    send_chunk(&mut s, 0, &data);
    let end = send_end(&mut s);
    assert_eq!(fs::read(&end.path).unwrap(), data);
    let expected = root.join("أضاحي").join(media_receiver::store::today_label()).join("دفعة 1");
    assert_eq!(PathBuf::from(&end.path), expected.join("IMG_20261231_120000.jpg"));
}
