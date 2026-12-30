//! Core of the receiving side of the phone -> PC media sync.
//!
//! Three pieces, no UI in here:
//!   * `proto`  - the wire format (length prefixed frames over TCP) and discovery
//!   * `store`  - where a file goes (ذبائح day folder / آبار well folder) and how
//!                an interrupted transfer is resumed and confirmed
//!   * `server` - the TCP listener and the UDP discovery responder

pub mod proto;
pub mod server;
pub mod store;

pub use proto::*;
pub use server::{start, Event, Handle};
pub use store::{Store, StoreError};
