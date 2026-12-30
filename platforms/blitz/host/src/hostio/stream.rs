//! HTTP transfers (core `Http.open!`, F10; kinds 105 to 109 of docs/gpu/DESIGN.md 5.3): one
//! thread per transfer runs the request with ureq (the redirects and directives of kind 1,
//! `http::follow`) and queues its events, which the task reads one at a time (kind 106).
//!
//! - The request body: a body or nothing as kind 1, read through a counting reader that queues
//!   `Sent` events (with `content-length`); with `boink-stream` (`Http.body_stream`) the chunks
//!   the task writes (kind 107, queued without bound) until it ends the body (kind 108), sent
//!   chunked. A redirect that keeps the body (307, 308) cannot send a stream again: a network
//!   error.
//! - The response: the head, then a chunk per read of the body reader (at most 64 KiB), then
//!   the end; `boink-max-bytes` (default 256 MiB) counted while reading (`BodyTooLarge`). The
//!   thread reads on only while fewer than 16 events wait.
//! - The timeout bounds the steps up to the response head (`http::agent`, `head_only`).
//! - Cancel (kind 109, the end of the scope that opened it, the exit): the request's socket is
//!   shut down (`Agent::shutdown`) and later reads give the end.
//!
//! An event is (status, num, text, body): 200 with `num` 1 sent (`text` "SENT\tTOTAL", an empty
//! total unknown), 2 the head (`text` the status, then `name\tvalue` lines and `boink-url`), 3 a
//! chunk, 4 the end; or 0 a network error (`text`), 1 a timeout.

use super::{Cancel, http, kind_name, post, status};
use crate::completion::Waiter;
use std::collections::{HashMap, VecDeque};
use std::io::Read;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex};

pub type Event = (u16, u64, Vec<u8>, Vec<u8>);

pub const SENT: u64 = 1;
pub const HEAD: u64 = 2;
pub const CHUNK: u64 = 3;
pub const END: u64 = 4;

/// Events that may wait before the thread stops reading the response.
const QUEUED: usize = 16;
const READ: usize = 64 << 10;

struct Transfer {
    events: VecDeque<Event>,
    /// The last event (the end or a failure) is queued, or the transfer was canceled.
    over: bool,
    waiter: Option<Waiter>,
    /// The chunks of a `body_stream` (None: no stream, or its end was written).
    body: Option<Sender<Vec<u8>>>,
    streamed: bool,
    cancel: Arc<Cancel>,
}

static ALL: Mutex<Option<HashMap<u64, Transfer>>> = Mutex::new(None);
static NEXT: AtomicU64 = AtomicU64::new(1);

fn with<R>(f: impl FnOnce(&mut HashMap<u64, Transfer>) -> R) -> R {
    let mut g = ALL.lock().unwrap_or_else(|e| e.into_inner());
    f(g.get_or_insert_with(HashMap::new))
}

/// Kind 105: start the transfer; its id, or the failure (status, text).
pub fn open(text: &str, body: Vec<u8>, timeout_ms: u64) -> Result<u64, (u16, Vec<u8>)> {
    let req = http::parse(text, body, timeout_ms).map_err(|why| (status::NETWORK, why.as_bytes().to_vec()))?;
    let streamed = text.split('\n').any(|l| l.starts_with("boink-stream\t"));
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let cancel = Cancel::new();
    let (tx, rx) = if streamed {
        let (tx, rx) = channel();
        (Some(tx), Some(rx))
    } else {
        (None, None)
    };
    with(|all| all.insert(id, Transfer { events: VecDeque::new(), over: false, waiter: None, body: tx, streamed, cancel: cancel.clone() }));
    super::spawn_thread("boink-transfer", move || run(id, req, rx, &cancel));
    Ok(id)
}

/// Kind 106's check: the next event, the end once it is over, None while it waits (or no such
/// transfer: `Err`).
pub fn next(id: u64) -> Result<Option<Event>, ()> {
    with(|all| {
        let t = all.get_mut(&id).ok_or(())?;
        Ok(match t.events.pop_front() {
            Some(e) => Some(e),
            None if t.over => Some((status::OK, END, Vec::new(), Vec::new())),
            None => None,
        })
    })
}

pub fn arm(id: u64, w: Waiter) -> bool {
    with(|all| match all.get_mut(&id) {
        Some(t) if t.events.is_empty() && !t.over => {
            t.waiter = Some(w);
            true
        }
        _ => false,
    })
}

pub fn disarm(id: u64, w: Waiter) {
    with(|all| {
        if let Some(t) = all.get_mut(&id) {
            if t.waiter == Some(w) {
                t.waiter = None;
            }
        }
    });
}

/// Kinds 107 (a chunk) and 108 (`None`: the end) of a `body_stream`.
pub fn write(id: u64, chunk: Option<Vec<u8>>) -> Result<(), &'static str> {
    with(|all| {
        let t = all.get_mut(&id).ok_or("no such transfer")?;
        if !t.streamed {
            return Err("not a body_stream transfer");
        }
        let tx = t.body.as_ref().ok_or("the body has ended")?;
        match chunk {
            Some(c) => tx.send(c).map_err(|_| "the request is over"),
            None => {
                t.body = None;
                Ok(())
            }
        }
    })
}

/// Kind 109: abort; the reads after it give the end.
pub fn cancel(id: u64) {
    let c = with(|all| {
        all.get_mut(&id).map(|t| {
            t.over = true;
            t.events.clear();
            t.body = None;
            if let Some(w) = t.waiter.take() {
                post(&super::queue(), w, status::OK, 0, Vec::new(), Vec::new());
            }
            t.cancel.clone()
        })
    });
    if let Some(c) = c {
        c.cancel();
    }
}

/// The scope that opened the transfer ended.
pub fn remove(id: u64) {
    cancel(id);
    with(|all| all.remove(&id));
}

/// R17: abort every transfer (their threads end, joined by `hostio::stop`).
pub fn stop_all() {
    let ids: Vec<u64> = with(|all| all.keys().copied().collect());
    for id in ids {
        remove(id);
    }
}

/// Queue an event and wake the reader. False when the transfer is over or gone (the thread stops).
fn push(id: u64, e: Event) -> bool {
    with(|all| {
        let Some(t) = all.get_mut(&id) else { return false };
        if t.over {
            return false;
        }
        t.over = e.0 != status::OK || e.1 == END;
        t.events.push_back(e);
        if let Some(w) = t.waiter.take() {
            post(&super::queue(), w, status::OK, 0, Vec::new(), Vec::new());
        }
        true
    })
}

fn queued(id: u64) -> Option<usize> {
    with(|all| all.get(&id).filter(|t| !t.over).map(|t| t.events.len()))
}

fn sent(id: u64, n: u64, total: Option<u64>) -> bool {
    let total = total.map_or(String::new(), |t| t.to_string());
    push(id, (status::OK, SENT, format!("{n}\t{total}").into_bytes(), Vec::new()))
}

/// The request body as kind 1 has it, read by ureq: each read is a `Sent` event.
struct Counting<'a> {
    id: u64,
    data: &'a [u8],
    at: usize,
}

impl Read for Counting<'_> {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        let n = buf.len().min(self.data.len() - self.at).min(READ);
        buf[..n].copy_from_slice(&self.data[self.at..self.at + n]);
        self.at += n;
        if n > 0 {
            sent(self.id, self.at as u64, Some(self.data.len() as u64));
        }
        Ok(n)
    }
}

/// The chunks of a `body_stream`, until the task ends the body (the sender goes).
struct Chunks {
    id: u64,
    rx: Receiver<Vec<u8>>,
    left: Vec<u8>,
    at: usize,
    total: u64,
}

impl Read for Chunks {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        while self.at == self.left.len() {
            match self.rx.recv() {
                Ok(c) => (self.left, self.at) = (c, 0),
                Err(_) => return Ok(0),
            }
        }
        let n = buf.len().min(self.left.len() - self.at);
        buf[..n].copy_from_slice(&self.left[self.at..self.at + n]);
        self.at += n;
        self.total += n as u64;
        sent(self.id, self.total, None);
        Ok(n)
    }
}

fn run(id: u64, mut req: http::Request, rx: Option<Receiver<Vec<u8>>>, c: &Cancel) {
    if let Err(e) = http::load_file(&mut req) {
        push(id, (e.0, 0, e.1, Vec::new()));
        return;
    }
    let a = http::agent(req.timeout_ms, true);
    let a2 = a.clone();
    c.on_cancel(move || a2.shutdown());
    let mut rx = rx;
    let streamed = rx.is_some();
    let total = req.body.len();
    let mut hop = |b: ureq::http::request::Builder, dropped: bool| {
        if dropped || (!streamed && total == 0) {
            a.run(b.body(())?)
        } else if streamed {
            let Some(rx) = rx.take() else { return Err(ureq::Error::Io(std::io::Error::other("a request stream cannot follow a redirect that keeps its body"))) };
            a.run(b.body(ureq::SendBody::from_owned_reader(Chunks { id, rx, left: Vec::new(), at: 0, total: 0 }))?)
        } else {
            let mut r = Counting { id, data: &req.body, at: 0 };
            a.run(b.header("content-length", total.to_string()).body(ureq::SendBody::from_reader(&mut r))?)
        }
    };
    let got = http::follow(&req, &mut hop);
    let fail = |e: http::Answer| push(id, (e.0, 0, e.1, Vec::new()));
    let (st, text, resp) = match got {
        Ok(Ok(x)) => x,
        Ok(Err(e)) => {
            fail(e);
            return;
        }
        Err(e) => {
            if !c.is_canceled() {
                fail(http::error_answer(&e));
            }
            return;
        }
    };
    let mut head = format!("{st}\n").into_bytes();
    head.extend_from_slice(&text);
    if !push(id, (status::OK, HEAD, head, Vec::new())) {
        return;
    }
    let mut r = resp.into_body().into_with_config().limit(u64::MAX).reader();
    let mut n: u64 = 0;
    let mut buf = vec![0u8; READ];
    loop {
        while queued(id).is_some_and(|k| k >= QUEUED) {
            std::thread::sleep(std::time::Duration::from_millis(2));
        }
        match r.read(&mut buf) {
            Ok(0) => {
                push(id, (status::OK, END, Vec::new(), Vec::new()));
                return;
            }
            Ok(k) => {
                n += k as u64;
                if n > req.max_body {
                    fail(http::network("BodyTooLarge"));
                    c.cancel();
                    return;
                }
                if !push(id, (status::OK, CHUNK, Vec::new(), buf[..k].to_vec())) {
                    return;
                }
            }
            Err(e) => {
                if !c.is_canceled() {
                    fail((status::NETWORK, kind_name(&e).into_bytes(), Vec::new()));
                }
                return;
            }
        }
    }
}
