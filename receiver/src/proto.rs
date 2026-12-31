use std::io::{self, Read, Write};

use serde::{Deserialize, Serialize};

pub const VERSION: u32 = 1;

/// TCP port the PC listens on for transfers.
pub const TCP_PORT: u16 = 47821;
/// UDP port used by the phone to find the PC.
pub const DISCOVERY_PORT: u16 = 47820;
/// Probe the phone broadcasts: "MSYN?"
pub const DISCOVERY_PROBE: &str = "MSYN?";
/// Answer the PC sends back: "MSYN! <tcp port> <pc name>"
pub const DISCOVERY_REPLY_PREFIX: &str = "MSYN!";

/// Largest frame we accept. A chunk frame is 8 bytes of offset + up to
/// `MAX_CHUNK` of payload.
pub const MAX_FRAME: usize = 8 * 1024 * 1024;
pub const MAX_CHUNK: usize = 4 * 1024 * 1024;

pub mod kind {
    pub const HELLO: u8 = 0x01;
    pub const HELLO_OK: u8 = 0x81;
    pub const BEGIN: u8 = 0x02;
    pub const BEGIN_OK: u8 = 0x82;
    pub const CHUNK: u8 = 0x03;
    pub const CHUNK_OK: u8 = 0x83;
    pub const END: u8 = 0x04;
    pub const END_OK: u8 = 0x84;
    pub const ERROR: u8 = 0x85;
    pub const PING: u8 = 0x05;
    pub const PONG: u8 = 0x86;
    /// قائمة الدفعة: الملفات اللي التليفون هيرسلها، بترتيبها.
    pub const QUEUE: u8 = 0x06;
    /// الدفعة خلصت (نجحت أو فشلت) — من غير أي رد.
    pub const BATCH_END: u8 = 0x07;
}

/// Which of the two modes a file belongs to.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Target {
    /// ذبائح: `<root>/DD-MM-YYYY/`
    Dhabaih,
    /// آبار: `<root>/Media/Well No.<n>/` — ولو الجذر نفسه منتهي بـ Media،
    /// المجلد بيبقى `<root>/Well No.<n>/` من غير تكرار.
    Abaar,
    /// أضاحي: `<root>/DD-MM-YYYY/<اسم الفولدر>/` — فولدر لكل دفعة، والتاريخ
    /// يوم الاستلام على الكمبيوتر.
    Adahi,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Hello {
    pub version: u32,
    pub device: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HelloOk {
    pub version: u32,
    pub name: String,
    /// تاريخ الكمبيوتر النهاردة (DD-MM-YYYY): التليفون بيعرضه في شاشة الأضاحي
    /// عشان اليوم اللي بيتكتب هو نفسه اللي الملفات بتنزل جواه.
    #[serde(default)]
    pub day: String,
}

/// One file the phone wants to send.
///
/// `transfer_id` must stay the same across retries for the same file (the phone
/// derives it from the file name, size and modification time), because it names
/// the partial file kept on the PC between attempts.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Begin {
    pub transfer_id: String,
    pub target: Target,
    #[serde(default)]
    pub day: Option<String>,
    #[serde(default)]
    pub well: Option<u32>,
    /// اسم فولدر دفعة الأضاحي زي ما الكمبيوتر حدده. فاضي = الكمبيوتر يرقّم.
    #[serde(default)]
    pub folder: Option<String>,
    pub name: String,
    pub size: u64,
    #[serde(default)]
    pub sha256: Option<String>,
}

/// الملفات اللي جاية في الدفعة، بترتيب الإرسال.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Queue {
    pub items: Vec<QueueItem>,
}

/// ملف واحد في الدفعة، قبل ما يبدأ نقله.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct QueueItem {
    pub transfer_id: String,
    pub name: String,
    pub size: u64,
    pub target: Target,
    #[serde(default)]
    pub day: Option<String>,
    #[serde(default)]
    pub well: Option<u32>,
    #[serde(default)]
    pub folder: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BeginOk {
    /// Bytes already on disk for this transfer. 0 means start from the top.
    pub offset: u64,
    /// The file was already there complete: nothing left to send.
    pub already_done: bool,
    /// Where the file is (or will be) on the PC, for display.
    pub destination: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChunkOk {
    pub offset: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EndOk {
    pub path: String,
    pub size: u64,
    pub already_done: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ErrorMsg {
    pub code: String,
    pub message: String,
}

pub fn write_frame<W: Write>(w: &mut W, k: u8, payload: &[u8]) -> io::Result<()> {
    let len = payload.len() as u32;
    let mut head = [0u8; 5];
    head[0] = k;
    head[1..].copy_from_slice(&len.to_be_bytes());
    w.write_all(&head)?;
    w.write_all(payload)?;
    w.flush()
}

pub fn read_frame<R: Read>(r: &mut R) -> io::Result<(u8, Vec<u8>)> {
    let mut head = [0u8; 5];
    r.read_exact(&mut head)?;
    let k = head[0];
    let len = u32::from_be_bytes([head[1], head[2], head[3], head[4]]) as usize;
    if len > MAX_FRAME {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "frame too large"));
    }
    let mut buf = vec![0u8; len];
    r.read_exact(&mut buf)?;
    Ok((k, buf))
}

pub fn write_json<W: Write, T: Serialize>(w: &mut W, k: u8, value: &T) -> io::Result<()> {
    let body = serde_json::to_vec(value).map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))?;
    write_frame(w, k, &body)
}

pub fn from_json<T: for<'de> Deserialize<'de>>(buf: &[u8]) -> Result<T, String> {
    serde_json::from_slice(buf).map_err(|e| e.to_string())
}

pub fn write_error<W: Write>(w: &mut W, code: &str, message: &str) -> io::Result<()> {
    write_json(
        w,
        kind::ERROR,
        &ErrorMsg {
            code: code.to_string(),
            message: message.to_string(),
        },
    )
}

/// Name the PC shows the phone on the network.
pub fn hostname() -> String {
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_else(|_| "PC".to_string())
}
