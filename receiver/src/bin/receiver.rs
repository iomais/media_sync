//! Headless runner, used to try the receiver on a machine without the window.
//!
//! media-receiver <ذبائح root> <آبار root> [أضاحي root] [port]

use std::path::PathBuf;
use std::sync::mpsc::channel;
use std::sync::Arc;

use media_receiver::{server, Event, Store};

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let dhabaih = PathBuf::from(args.get(1).cloned().unwrap_or_else(|| "dhabaih".to_string()));
    let abaar = PathBuf::from(args.get(2).cloned().unwrap_or_else(|| "abaar".to_string()));
    let adahi = PathBuf::from(args.get(3).cloned().unwrap_or_else(|| "adahi".to_string()));
    let port: u16 = args
        .get(4)
        .and_then(|p| p.parse().ok())
        .unwrap_or(media_receiver::proto::TCP_PORT);

    let store = Arc::new(Store::new(dhabaih, abaar, adahi));
    let (tx, rx) = channel();
    let handle = match server::start(store, tx, port) {
        Ok(h) => h,
        Err(e) => {
            eprintln!("cannot listen: {}", e);
            std::process::exit(1);
        }
    };
    println!("listening on {}", handle.port);
    for ev in rx {
        match ev {
            Event::Listening { port } => println!("listening {}", port),
            Event::DiscoveryFailed { message } => eprintln!("discovery: {}", message),
            Event::PeerConnected { peer } => println!("connected {}", peer),
            Event::PeerDisconnected { peer } => println!("closed {}", peer),
            Event::Started { name, size, destination } => {
                println!("start {} ({} bytes) -> {}", name, size, destination)
            }
            Event::Progress { name, received, size } => {
                println!("progress {} {}/{}", name, received, size)
            }
            Event::Done { name, path, size, already_done } => {
                println!("done {} {} bytes {} already={}", name, size, path, already_done)
            }
            Event::Failed { name, message } => eprintln!("failed {} {}", name, message),
            Event::Queued { items } => println!("queue {}", items.len()),
            Event::BatchEnd => println!("batch end"),
            Event::TimedOut { peer } => eprintln!("timeout {}", peer),
        }
    }
}
