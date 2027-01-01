//! The frame counters of the Blitz spec host (perf-010 T6, T7; BOINK_SPECS 6.25): the port of
//! hostlib/framestats.zig `Stats` and `Copies`. The spec host counts each turn of the frame loop
//! (game.rs `turn`); specs read them (`(host frame-stats reset)`, `(host expect frame-stats NAME
//! [max] N)`, `(host expect copies NAME [max] N)`), and the next turn gets the last one's counts
//! as a `FrameStats` report. A release host has none of this (cargo feature `spec`).
use std::sync::Mutex;

/// The counters, in the order of `framestats.Name` (hostlib/framestats.zig).
pub const NAMES: [&str; 12] = ["turns", "vsync", "arrival", "lists", "reads", "dropped", "allocs", "bytes", "moved", "shared", "refreshes", "largest"];
/// The bytes at the frame boundary, in the order of `framestats.CopyName`.
pub const COPY_NAMES: [&str; 4] = ["list_bytes", "list_copied", "raw_bytes", "raw_copied"];

/// The report op of `FrameStats` (core `Frame.decode`).
const REPORT_OP: u32 = 0x8008;
const REPORT_LEN: u32 = 28;

pub struct Stats {
    n: [u32; 12],
    /// The allocations, the bytes, whether the list moved and the largest request of the last
    /// turn.
    last: [u32; 4],
    /// The time of the last `roc_frame`, ns.
    cpu_ns: u64,
    ran: bool,
    ptr: usize,
    cap: usize,
    copies: [u64; 4],
}

impl Stats {
    const fn new() -> Self {
        Stats { n: [0; 12], last: [0; 4], cpu_ns: 0, ran: false, ptr: 0, cap: 0, copies: [0; 4] }
    }

    fn add(&mut self, k: usize, by: u32) {
        self.n[k] = self.n[k].wrapping_add(by);
    }

    /// Zero the counts. The list of the last turn is kept, so a move after a warm-up counts.
    fn reset(&mut self) {
        self.n = [0; 12];
        self.copies = [0; 4];
    }

    /// Before the call: what the turn is given; then the `FrameStats` record of the last turn
    /// goes onto `events` (with the contract word when it had none).
    fn given(&mut self, arrival: bool, readbacks: &[u8], events: &mut Vec<u8>) {
        self.add(0, 1);
        self.add(if arrival { 2 } else { 1 }, 1);
        // An answer starts with its length in words, a report with its op and length.
        let mut at = 4;
        while at + 4 <= readbacks.len() {
            let len = 4 * word(readbacks, at) as usize;
            if len == 0 {
                break;
            }
            self.add(4, 1);
            at += len;
        }
        at = 4;
        while at + 4 <= events.len() {
            let head = word(events, at);
            let len = 4 * (head >> 16) as usize;
            if len == 0 {
                break;
            }
            // `CommandInvalid` (0x8001) and `Unsupported` (0x8005).
            if head & 0xffff == 0x8001 || head & 0xffff == 0x8005 {
                self.add(5, 1);
            }
            at += len;
        }
        if self.ran && !crate::store::mutant("game-no-stats") {
            if events.is_empty() {
                events.extend_from_slice(&1u32.to_le_bytes());
            }
            let [allocs, bytes, moved, largest] = self.last;
            for w in [REPORT_OP | (REPORT_LEN / 4) << 16, allocs, bytes, moved, largest, self.cpu_ns as u32, (self.cpu_ns >> 32) as u32] {
                events.extend_from_slice(&w.to_le_bytes());
            }
        }
    }

    /// After the call: its allocations, its largest request and the list it gave (`ptr`,
    /// `cap`: the list's words; `holders`: the reference count of its allocation).
    fn done(&mut self, allocs: u64, bytes: u64, largest: u64, len: usize, ptr: usize, cap: usize, holders: isize) {
        let (a, b) = (allocs as u32, bytes as u32);
        let mut moved = false;
        if len > 0 {
            moved = self.ptr != 0 && (self.ptr != ptr || self.cap != cap);
            self.ptr = ptr;
            self.cap = cap;
            if len > 4 {
                self.add(3, 1);
            }
            if holders != 2 {
                self.add(9, 1);
            }
        }
        if moved {
            self.add(8, 1);
        }
        self.n[6] = self.n[6].max(a);
        self.n[7] = self.n[7].max(b);
        let big = if allocs == 0 { 0 } else { largest as u32 };
        self.n[11] = self.n[11].max(big);
        self.last = [a, b, u32::from(moved), big];
        self.ran = true;
    }
}

fn word(b: &[u8], at: usize) -> u32 {
    u32::from_le_bytes(b[at..at + 4].try_into().expect("4 bytes"))
}

static STATS: Mutex<Stats> = Mutex::new(Stats::new());

fn with<R>(f: impl FnOnce(&mut Stats) -> R) -> R {
    f(&mut STATS.lock().unwrap_or_else(|e| e.into_inner()))
}

/// game.rs, before `roc_frame`: the turn's `readbacks` and `events` (the report goes onto it).
pub fn given(arrival: bool, readbacks: &[u8], events: &mut Vec<u8>) {
    with(|s| s.given(arrival, readbacks, events));
}

/// game.rs, right before `roc_frame`: the largest request counts from here, as the allocations
/// and bytes do. The host's copies of the turn's lists into Roc blocks come before it.
pub fn starts() {
    crate::roc::LARGEST.store(0, std::sync::atomic::Ordering::Relaxed);
}

/// game.rs, after `roc_frame`.
pub fn done(allocs: u64, bytes: u64, len: usize, ptr: usize, cap: usize, holders: isize) {
    let largest = crate::roc::LARGEST.load(std::sync::atomic::Ordering::Relaxed);
    with(|s| s.done(allocs, bytes, largest, len, ptr, cap, holders));
}

/// game.rs: the time of the last `roc_frame`.
pub fn timed(ns: u64) {
    with(|s| s.cpu_ns = ns);
}

/// The turn was followed by a labeled refresh of the view.
pub fn refreshed() {
    with(|s| s.add(10, 1));
}

/// Bytes at the frame boundary: `k` in the order of `COPY_NAMES`.
pub fn copied(k: usize, by: usize) {
    with(|s| s.copies[k] = s.copies[k].wrapping_add(by as u64));
}

pub fn reset() {
    if !crate::store::mutant("game-stats-kept") {
        with(Stats::reset);
    }
}

/// Counter NAME of `frame-stats` (`copies`: of `copies`); None for another name.
pub fn get(copies: bool, name: &str) -> Option<u64> {
    with(|s| {
        if copies {
            COPY_NAMES.iter().position(|n| *n == name).map(|k| s.copies[k])
        } else {
            NAMES.iter().position(|n| *n == name).map(|k| u64::from(s.n[k]))
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn two_turns_a_report_and_a_reset() {
        let mut s = Stats::new();
        let reads = [1u8, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0];
        let mut events = vec![1u8, 0, 0, 0, 0x01, 0x80, 1, 0, 0x02, 0x80, 1, 0, 0x05, 0x80, 1, 0];
        s.given(false, &reads, &mut events);
        // No report before the first turn.
        assert_eq!(events.len(), 16);
        s.done(3, 40, 24, 8, 100, 16, 2);
        s.cpu_ns = 5 << 32 | 6;
        let mut none = Vec::new();
        s.given(true, &[], &mut none);
        assert_eq!(none, [1, 0, 0, 0, 0x08, 0x80, 7, 0, 3, 0, 0, 0, 40, 0, 0, 0, 0, 0, 0, 0, 24, 0, 0, 0, 6, 0, 0, 0, 5, 0, 0, 0]);
        s.done(2, 90, 90, 8, 200, 16, 3);
        s.given(false, &[], &mut Vec::new());
        s.done(1, 1, 1, 0, 0, 0, 0);
        s.add(10, 1);
        assert_eq!(s.n, [3, 2, 1, 2, 2, 2, 3, 90, 1, 1, 1, 90]);
        s.reset();
        s.given(false, &[], &mut Vec::new());
        s.done(1, 1, 1, 8, 300, 16, 2);
        assert_eq!(s.n[8], 1);
        s.given(false, &[], &mut Vec::new());
        s.done(0, 0, 1000, 8, 300, 16, 2);
        assert_eq!(s.n[11], 1);
    }
}
