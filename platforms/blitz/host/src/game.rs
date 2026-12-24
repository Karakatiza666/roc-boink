//! The frame loop of `main.game` (core `Frame`) and the GPU command list of core `Encoder`
//! (contract 1) on Blitz (docs/design/gpu-game-design.md 4.4 and 5.4): the port of
//! platforms/web/www/game.js on the handle table of `gpu_compute.rs`.
//!
//! | Rule | How |
//! | --- | --- |
//! | Vsync turn | each redraw of the main window while the loop runs (`window.rs`); in the harness each frame of `advance` (`uiscript.rs`) |
//! | Arrival turn (GL1) | after a task turn (`tasks::real_turn`), when the last turn set `on_arrival`, answers are there and no redraw is queued (T4) |
//! | All or nothing (R12) | every record is checked before the first is encoded; one list is one submission, and render ops are refused, so R13 has nothing to split |
//! | Waits | a list is mapped into a slab of a ring of 8 (full: status 12); the poll thread fires the map, the UI thread never waits |
//! | Answers | in ask order |
//! | `Post` | its records go to the services (`jobs/services.rs`) at once, with no GPU; the list of an arrival turn with a render pass posts nothing |
//! | Mail | the answers of the services are `mail`, and run an arrival turn; `ServiceLost` and `ServiceBehind` are reports |

use crate::completion::{Completion, Queue, Waiter};
use crate::gpu_compute::{self as gpu, Job, Obj, Open, Reply};
use crate::roc_platform_abi::{AnonStruct7b4b272252381730 as Raw, ContinueOrIdle, RocListWith, roc_frame, roc_frame_spec};
use crate::store::mutant;
use std::cell::RefCell;
use std::collections::VecDeque;
use std::sync::Arc;
use std::sync::atomic::{AtomicU8, Ordering};

/// The completion of a mapped slab: it wakes the loop and waits in no task.
pub const TASK: u64 = u64::MAX - 4;

const RING: usize = 8;
const READ_BYTES: u64 = 4 << 20;
const READ_RECORDS: usize = 256;
/// The offset alignment of a binding window (the WebGPU default, on every host).
const WINDOW_ALIGN: u64 = 256;
/// The frame length in ns before two frames gave one.
const FRAME_NS: u64 = 16_666_667;
/// The record index of an error that only the GPU library found.
const NO_INDEX: u32 = u32::MAX;

// ---------------------------------------------------------------- the records

/// The words of a byte list from byte `at`.
#[derive(Clone, Copy)]
struct Words<'a>(&'a [u8]);

impl Words<'_> {
    fn at(&self, i: usize) -> u32 {
        self.0.get(i * 4..i * 4 + 4).map_or(0, |b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
    }

    fn wide(&self, i: usize) -> u64 {
        u64::from(self.at(i)) | u64::from(self.at(i + 1)) << 32
    }

    fn len(&self) -> usize {
        self.0.len() / 4
    }
}

/// One record: its op and the words after its header (and after the length of the long form).
#[derive(Debug)]
struct Record<'a> {
    op: u16,
    args: &'a [u8],
}

/// The records of a list, the contract word checked. A broken length ends them with why.
struct Records<'a> {
    list: &'a [u8],
    at: usize,
    broken: bool,
}

impl<'a> Records<'a> {
    fn new(list: &'a [u8]) -> Result<Self, String> {
        let w = Words(list);
        match (w.len(), w.at(0)) {
            (0, _) => Err("contract missing: this host knows contract 1".into()),
            (_, 1) => Ok(Records { list, at: 4, broken: false }),
            (_, v) => Err(format!("contract {v}: this host knows contract 1")),
        }
    }
}

impl<'a> Iterator for Records<'a> {
    type Item = Result<Record<'a>, String>;

    fn next(&mut self) -> Option<Self::Item> {
        let left = self.list.len() - self.at;
        if left == 0 || self.broken {
            return None;
        }
        self.broken = true;
        if left < 4 {
            return Some(Err("a record cut short".into()));
        }
        let w = Words(&self.list[self.at..]);
        let head = w.at(0);
        let (mut len, mut skip) = (u64::from(head >> 16), 1);
        if len == 0 {
            if left < 8 {
                return Some(Err("the long form has no length".into()));
            }
            (len, skip) = (u64::from(w.at(1)), 2);
            if len < skip {
                return Some(Err(format!("the long form length {len}")));
            }
        }
        if len * 4 > left as u64 {
            return Some(Err(format!("{len} words past the end of the list")));
        }
        let args = &self.list[self.at + skip as usize * 4..self.at + len as usize * 4];
        self.at += len as usize * 4;
        self.broken = false;
        Some(Ok(Record { op: head as u16, args }))
    }
}

/// The arguments of a record.
#[derive(Debug, PartialEq)]
enum Cmd<'a> {
    Write { buffer: u32, offset: u64, data: &'a [u8] },
    /// `invocations`: x, y and z count invocations, else x, y and z are workgroups and each
    /// entry is (handle, offset, size).
    Dispatch { pipeline: u32, x: u32, y: u32, z: u32, windows: bool, invocations: bool, entries: &'a [u8] },
    Copy { source: u32, source_offset: u64, target: u32, target_offset: u64, len: u64 },
    Clear { buffer: u32, offset: u64, len: u64 },
    Read { buffer: u32, offset: u64, len: u32, tag: u32, stamp: u64 },
    Mark(&'a [u8]),
    Post,
}

/// Why a list does not run: the record, the text and the status (9 `CommandInvalid`, 3
/// `Unsupported`).
#[derive(Debug, PartialEq)]
struct Bad {
    at: u32,
    why: String,
    status: u16,
}

fn words_of(count: u32) -> u64 {
    u64::from(count).div_ceil(4)
}

/// The arguments of record `r`, in an arrival turn or not; why not with its status.
fn decode<'a>(r: &Record<'a>, arrival: bool) -> Result<Cmd<'a>, (String, u16)> {
    let a = Words(r.args);
    let n = a.len() as u64;
    let want = |k: u64| if n == k { Ok(()) } else { Err((format!("{n} argument words for {k}"), 9)) };
    // The bytes of a payload of `count` bytes from word `at`, the record that long.
    let payload = |count_at: usize, at: usize| {
        let count = a.at(count_at);
        want(at as u64 + words_of(count))?;
        Ok::<_, (String, u16)>(&r.args[at * 4..at * 4 + count as usize])
    };
    if r.op >> 8 == 1 {
        if arrival && !mutant("game-arrival-render-unsupported") {
            return Err(("a render pass in the list of an arrival turn".into(), 9));
        }
        return Err(("render ops: not on this host yet".into(), 3));
    }
    Ok(match r.op {
        0x0201 => Cmd::Write { buffer: a.at(0), offset: a.wide(1), data: payload(3, 4)? },
        0x0203..=0x0205 => {
            let fixed = if r.op == 0x0203 { 3 } else { 5 };
            let ents = a.at(fixed - 1);
            let windows = r.op == 0x0205;
            want(fixed as u64 + u64::from(ents) * if windows { 5 } else { 1 })?;
            let (y, z) = if r.op == 0x0203 { (1, 1) } else { (a.at(2), a.at(3)) };
            Cmd::Dispatch { pipeline: a.at(0), x: a.at(1), y, z, windows, invocations: !windows, entries: &r.args[fixed * 4..] }
        }
        0x0206 => {
            want(8)?;
            Cmd::Copy { source: a.at(0), source_offset: a.wide(1), target: a.at(3), target_offset: a.wide(4), len: a.wide(6) }
        }
        0x0207 => {
            want(5)?;
            Cmd::Clear { buffer: a.at(0), offset: a.wide(1), len: a.wide(3) }
        }
        0x0208 => {
            want(7)?;
            Cmd::Read { buffer: a.at(0), offset: a.wide(1), len: a.at(3), tag: a.at(4), stamp: a.wide(5) }
        }
        0x0401 => Cmd::Mark(payload(0, 1)?),
        0x0601 => {
            payload(3, 4)?;
            Cmd::Post
        }
        0x0202 => return Err(("WriteTexture: not on this host yet".into(), 3)),
        0x0209 => return Err(("DispatchIndirect: not on this host yet".into(), 3)),
        op => return Err((format!("unknown op 0x{op:x}"), 9)),
    })
}

/// `off` + `len` is at most `size`.
fn within(off: u64, len: u64, size: u64) -> bool {
    off <= size && len <= size - off
}

/// R5: the size of the window `off`, `size` (0: to the end) of a buffer of `len` bytes.
fn window(len: u64, off: u64, size: u64, stride: u64, max: u64) -> Result<u64, String> {
    if off % WINDOW_ALIGN != 0 {
        return Err(format!("offset {off} is not a multiple of {WINDOW_ALIGN}"));
    }
    let s = if size == 0 && !mutant("game-window-size-0") { len.saturating_sub(off) } else { size };
    if s == 0 || s % 4 != 0 || !within(off, s, len) {
        return Err(format!("window {off}+{s} of {len} bytes"));
    }
    if s > max {
        return Err(format!("{s} bytes, over the binding limit {max}"));
    }
    if stride > 0 && s % stride != 0 && !mutant("game-no-stride-check") {
        return Err(format!("{s} bytes is not a multiple of the stride {stride}"));
    }
    Ok(s)
}

// ---------------------------------------------------------------- the check

enum Res {
    Buffer(wgpu::Buffer, Option<(u64, u64)>),
    View(wgpu::TextureView),
}

/// A checked record, holding its GPU objects.
enum Step<'a> {
    Write { to: wgpu::Buffer, offset: u64, data: &'a [u8], up: u64 },
    Dispatch { p: wgpu::ComputePipeline, entries: Vec<(u32, Res)>, groups: [u32; 3] },
    Copy { from: wgpu::Buffer, from_offset: u64, to: wgpu::Buffer, to_offset: u64, len: u64 },
    Clear { buffer: wgpu::Buffer, offset: u64, len: u64 },
    Read { from: wgpu::Buffer, offset: u64, len: u32, tag: u32, stamp: u64 },
    Mark(String),
}

#[derive(Default)]
struct Plan<'a> {
    steps: Vec<Step<'a>>,
    /// The bytes of the upload buffer.
    upload: u64,
    reads: usize,
    read_bytes: u64,
    /// The windows of the surfaces that a dispatch binds.
    surfaces: Vec<usize>,
}

fn buffer(g: &gpu::Gpu, id: u32) -> Option<(wgpu::Buffer, u64)> {
    match g.h.get(&u64::from(id)) {
        Some((Obj::Buffer { buf, len }, _)) => Some((buf.clone(), *len)),
        _ => None,
    }
}

/// Check every record of `list` on the handle table: the plan, or the first bad record.
fn check<'a>(g: &gpu::Gpu, limits: &wgpu::Limits, list: &'a [u8], arrival: bool) -> Result<Plan<'a>, Bad> {
    let mut plan = Plan::default();
    let records = Records::new(list).map_err(|why| Bad { at: 0, why, status: 9 })?;
    for (at, r) in records.enumerate() {
        let at = at as u32;
        let bad = |why: String| Bad { at, why, status: 9 };
        let r = r.map_err(bad)?;
        let cmd = decode(&r, arrival).map_err(|(why, status)| Bad { at, why, status })?;
        let stale = |id: u32| bad(format!("stale or wrong buffer {id}"));
        let step = match cmd {
            Cmd::Write { buffer: id, offset, data } => {
                let (to, len) = buffer(g, id).ok_or_else(|| stale(id))?;
                if offset % 4 != 0 || !within(offset, data.len() as u64, len) {
                    return Err(bad(format!("write {offset}+{} of {len} bytes (offset: a multiple of 4)", data.len())));
                }
                let up = plan.upload;
                plan.upload += gpu::pad4_all(data.len() as u64);
                Step::Write { to, offset, data, up }
            }
            Cmd::Dispatch { pipeline, x, y, z, windows, invocations, entries } => {
                let Some((Obj::Pipeline { p, wg, binds, .. }, _)) = g.h.get(&u64::from(pipeline)) else {
                    return Err(bad(format!("stale or wrong pipeline {pipeline}")));
                };
                let e = Words(entries);
                let each = if windows { 5 } else { 1 };
                let n = e.len() / each;
                if n != binds.len() {
                    return Err(bad(format!("{n} entries for {} bindings", binds.len())));
                }
                let round = |v: u32| if mutant("game-floor-groups") { v / wg } else { v.div_ceil(*wg) };
                let (y, z) = if mutant("game-grid-yz-swapped") { (z, y) } else { (y, z) };
                let groups = [if invocations { round(x) } else { x }, y, z];
                let max = limits.max_compute_workgroups_per_dimension;
                if groups.iter().any(|v| *v > max) {
                    return Err(bad(format!("{} by {} by {} workgroups, over {max} in one dimension", groups[0], groups[1], groups[2])));
                }
                let mut bound = Vec::new();
                let mut access: Vec<(u64, &str)> = Vec::new();
                for (j, (slot, how, stride)) in binds.iter().enumerate() {
                    let q = j * each;
                    let id = e.at(q);
                    let entry = |why: String| bad(format!("entry {j}: {why}"));
                    let (off, size) = if windows { (e.wide(q + 1), e.wide(q + 3)) } else { (0, 0) };
                    let res = match g.h.get(&u64::from(id)) {
                        Some((Obj::Buffer { buf, len }, _)) if how != "s" => {
                            let size = window(*len, off, size, *stride, limits.max_storage_buffer_binding_size).map_err(entry)?;
                            let was = access.iter().find(|a| a.0 == u64::from(id)).map(|a| a.1);
                            if was.is_some_and(|w| w != how) && !mutant("game-no-usage-rule") {
                                return Err(entry(format!("buffer {id} is bound r and rw in one dispatch")));
                            }
                            access.push((u64::from(id), how));
                            let part = (windows && !mutant("game-no-windows")).then_some((off, size));
                            Res::Buffer(buf.clone(), part)
                        }
                        Some((Obj::Texture { _tex: t }, _)) if how == "s" && off == 0 && size == 0 => Res::View(t.create_view(&Default::default())),
                        Some((Obj::Surface(s), _)) if how == "s" && off == 0 && size == 0 => {
                            plan.surfaces.push(s.win);
                            Res::View(s.tex.create_view(&Default::default()))
                        }
                        Some((Obj::Buffer { .. }, _)) => return Err(entry(format!("a buffer for access {how}"))),
                        Some((Obj::Texture { .. } | Obj::Surface(_), _)) => {
                            return Err(entry(format!("a texture for access {how}, or with an offset or a size")));
                        }
                        _ => return Err(entry(format!("stale or wrong handle {id}"))),
                    };
                    bound.push((*slot, res));
                }
                Step::Dispatch { p: p.clone(), entries: bound, groups }
            }
            Cmd::Copy { source, source_offset, target, target_offset, len } => {
                let (from, from_len) = buffer(g, source).ok_or_else(|| stale(source))?;
                let (to, to_len) = buffer(g, target).ok_or_else(|| stale(target))?;
                if source_offset % 4 != 0 || target_offset % 4 != 0 || len % 4 != 0 || !within(source_offset, len, from_len) || !within(target_offset, len, to_len) {
                    return Err(bad(format!("copy {source_offset}+{len} of {from_len} bytes to {target_offset} of {to_len} (multiples of 4)")));
                }
                if source == target {
                    return Err(bad("a copy from a buffer into itself (WebGPU and wgpu refuse it)".into()));
                }
                let (from_offset, to_offset) = if mutant("game-copy-swapped") { (target_offset, source_offset) } else { (source_offset, target_offset) };
                Step::Copy { from, from_offset, to, to_offset, len }
            }
            Cmd::Clear { buffer: id, offset, len } => {
                let (buf, _) = buffer(g, id).ok_or_else(|| stale(id))?;
                let size = buf.size();
                let n = if len == 0 { size.saturating_sub(offset) } else { len };
                if offset % 4 != 0 || n % 4 != 0 || !within(offset, n, size) {
                    return Err(bad(format!("clear {offset}+{n} of {size} bytes (multiples of 4)")));
                }
                let (offset, len) = if mutant("game-clear-all") { (0, size) } else { (offset, n) };
                Step::Clear { buffer: buf, offset, len }
            }
            Cmd::Read { buffer: id, offset, len, tag, stamp } => {
                let (from, blen) = buffer(g, id).ok_or_else(|| stale(id))?;
                if offset % 4 != 0 || !within(offset, u64::from(len), blen) {
                    return Err(bad(format!("read {offset}+{len} of {blen} bytes (offset: a multiple of 4)")));
                }
                plan.reads += 1;
                plan.read_bytes += u64::from(len);
                if plan.reads > READ_RECORDS || plan.read_bytes > READ_BYTES {
                    return Err(bad(format!("a list reads at most {READ_RECORDS} times and {READ_BYTES} bytes")));
                }
                let offset = if mutant("game-read-at-0") { 0 } else { offset };
                Step::Read { from, offset, len, tag, stamp }
            }
            Cmd::Mark(label) => Step::Mark(String::from_utf8_lossy(label).into_owned()),
            // Sent by `route`.
            Cmd::Post => continue,
        };
        plan.steps.push(step);
    }
    Ok(plan)
}

// ---------------------------------------------------------------- answers and reports

fn put(list: &mut Vec<u8>, words: &[u32]) {
    words.iter().for_each(|w| list.extend_from_slice(&w.to_le_bytes()));
}

fn put_padded(list: &mut Vec<u8>, bytes: &[u8]) {
    list.extend_from_slice(bytes);
    list.resize(list.len().next_multiple_of(4), 0);
}

/// One answer record (CMDS 4.3): length, tag, stamp, frame, status, byte count, the bytes.
fn answer(list: &mut Vec<u8>, tag: u32, stamp: u64, frame: u64, status: u32, bytes: &[u8]) {
    let (s, f) = if mutant("game-stamp-frame-swapped") { (frame, stamp) } else { (stamp, frame) };
    put(list, &[8 + bytes.len().div_ceil(4) as u32, tag, s as u32, (s >> 32) as u32, f as u32, (f >> 32) as u32, status, bytes.len() as u32]);
    put_padded(list, bytes);
}

/// A list of records with the contract word first.
fn list_of(records: &[u8]) -> Vec<u8> {
    let mut out = 1u32.to_le_bytes().to_vec();
    out.extend_from_slice(records);
    out
}

/// A report record of `Frame.Raw.events`: op and length, words, then a text with its byte count.
fn report(list: &mut Vec<u8>, op: u16, words: &[u32], text: &str) {
    let t = &text.as_bytes()[..text.len().min(1024)];
    let len = 2 + words.len() + t.len().div_ceil(4);
    put(list, &[u32::from(op) | (len as u32) << 16]);
    put(list, words);
    put(list, &[t.len() as u32]);
    put_padded(list, t);
}

// ---------------------------------------------------------------- encode

struct ReadAt {
    tag: u32,
    stamp: u64,
    at: u64,
    len: u32,
}

/// A submitted list: its reads in the slab, `end` bytes of it used.
struct Sent {
    index: wgpu::SubmissionIndex,
    reads: Vec<ReadAt>,
    end: u64,
}

fn pow2(n: u64) -> u64 {
    n.max(256).next_power_of_two()
}

/// Encode and submit a checked plan. `slab`: the buffer to read into (None: no read, or a full
/// ring). `Post` records were sent before (`route`). The error of the GPU library is the reply.
fn encode(
    d: &wgpu::Device,
    q: &wgpu::Queue,
    plan: &Plan,
    up: &mut Option<wgpu::Buffer>,
    slab: Option<&wgpu::Buffer>,
) -> Result<Sent, Reply> {
    let mut reads = Vec::new();
    let mut end = 0u64;
    let index = gpu::scoped(d, || {
        if plan.upload > 0 && up.as_ref().is_none_or(|b| b.size() < plan.upload) {
            *up = Some(d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink upload"), size: pow2(plan.upload), usage: wgpu::BufferUsages::COPY_SRC | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false }));
        }
        let mut e = d.create_command_encoder(&Default::default());
        let mut pass: Option<wgpu::ComputePass<'static>> = None;
        for s in &plan.steps {
            match s {
                Step::Dispatch { p, entries, groups } => {
                    let pass = pass.get_or_insert_with(|| e.begin_compute_pass(&Default::default()).forget_lifetime());
                    let entries: Vec<wgpu::BindGroupEntry> = entries
                        .iter()
                        .map(|(slot, r)| wgpu::BindGroupEntry {
                            binding: *slot,
                            resource: match r {
                                Res::View(v) => wgpu::BindingResource::TextureView(v),
                                Res::Buffer(b, None) => b.as_entire_binding(),
                                Res::Buffer(b, Some((offset, size))) => wgpu::BindingResource::Buffer(wgpu::BufferBinding { buffer: b, offset: *offset, size: std::num::NonZeroU64::new(*size) }),
                            },
                        })
                        .collect();
                    let group = d.create_bind_group(&wgpu::BindGroupDescriptor { label: None, layout: &p.get_bind_group_layout(0), entries: &entries });
                    pass.set_pipeline(p);
                    pass.set_bind_group(0, &group, &[]);
                    if groups.iter().all(|x| *x > 0) {
                        pass.dispatch_workgroups(groups[0], groups[1], groups[2]);
                    }
                }
                Step::Mark(label) => match pass.as_mut() {
                    Some(p) => p.insert_debug_marker(label),
                    None => e.insert_debug_marker(label),
                },
                Step::Write { to, offset, data, up: at } => {
                    pass = None;
                    if data.is_empty() {
                        continue;
                    }
                    let mut bytes = data.to_vec();
                    bytes.resize(gpu::pad4_all(data.len() as u64) as usize, 0);
                    match up {
                        Some(u) if !mutant("game-write-direct") => {
                            q.write_buffer(u, *at, &bytes);
                            e.copy_buffer_to_buffer(u, *at, to, *offset, bytes.len() as u64);
                        }
                        _ => q.write_buffer(to, *offset, &bytes),
                    }
                }
                Step::Copy { from, from_offset, to, to_offset, len } => {
                    pass = None;
                    if *len > 0 {
                        e.copy_buffer_to_buffer(from, *from_offset, to, *to_offset, *len);
                    }
                }
                Step::Clear { buffer, offset, len } => {
                    pass = None;
                    if *len > 0 {
                        e.clear_buffer(buffer, *offset, Some(*len));
                    }
                }
                Step::Read { from, offset, len, tag, stamp } => {
                    pass = None;
                    let size = gpu::pad4(u64::from(*len)).min(from.size() - offset);
                    reads.push(ReadAt { tag: *tag, stamp: *stamp, at: end, len: *len });
                    if let Some(slab) = slab {
                        if *len > 0 {
                            e.copy_buffer_to_buffer(from, *offset, slab, end, size);
                        }
                        end += size.next_multiple_of(8);
                    }
                }
            }
        }
        drop(pass);
        q.submit([e.finish()])
    })?;
    Ok(Sent { index, reads, end })
}

/// The answers of `reads`: the bytes of the mapped slab, or `status` each.
fn answers(out: &mut Vec<u8>, reads: &[ReadAt], frame: u64, status: u32, bytes: Option<&[u8]>) {
    for r in reads {
        let b = bytes.and_then(|b| b.get(r.at as usize..r.at as usize + r.len as usize));
        answer(out, r.tag, r.stamp, frame, status, b.unwrap_or(&[]));
    }
}

/// Map the first `end` bytes of `buf` and have the poll thread fire the callback after `index`;
/// `then` runs on that thread with whether the map worked.
fn map(buf: &wgpu::Buffer, end: u64, device: wgpu::Device, index: wgpu::SubmissionIndex, then: impl FnOnce(bool) + Send + 'static) {
    buf.map_async(wgpu::MapMode::Read, ..end, move |r| then(r.is_ok()));
    let tx = gpu::with(gpu::poller);
    let _ = tx.send(Job { device, index, then: None });
}

/// The bytes of a mapped buffer, which it unmaps; None when the map failed.
fn take_mapped(buf: &wgpu::Buffer, end: u64, ok: bool) -> Option<Vec<u8>> {
    if !ok {
        return None;
    }
    let bytes = buf.get_mapped_range(..end).ok().map(|v| v.to_vec());
    buf.unmap();
    bytes
}

// ---------------------------------------------------------------- the loop

/// A slab of the ring; `busy` until its answers are taken.
struct Slab {
    buf: Option<wgpu::Buffer>,
    busy: bool,
}

/// A list whose answers are not given yet. `state`: 0 the map is pending, 1 done, 2 failed.
struct Waiting {
    frame: u64,
    reads: Vec<ReadAt>,
    /// The slab and the bytes of it used; None: the answers are `status` with no bytes.
    slab: Option<(usize, u64)>,
    status: u32,
    state: Arc<AtomicU8>,
}

#[derive(Default)]
struct Loop {
    /// None before `roc_frame_spec`; false for an app with no `game`.
    present: Option<bool>,
    surface: String,
    frame: u64,
    arrivals: u32,
    last_ns: u64,
    gap_ns: u64,
    /// The last turn said `Idle`, at engine epoch `epoch`.
    idle: bool,
    epoch: u32,
    /// The last turn set `on_arrival`.
    want: bool,
    /// A redraw of the loop's window is queued (T4).
    queued: bool,
    reports: Vec<u8>,
    arrived: Vec<u8>,
    mail: Vec<u8>,
    jobs: VecDeque<Waiting>,
    slabs: Vec<Slab>,
    up: Option<wgpu::Buffer>,
    unsupported: bool,
    lost: bool,
}

thread_local! {
    static L: RefCell<Loop> = RefCell::new(Loop::default());
}

fn with<T>(f: impl FnOnce(&mut Loop) -> T) -> T {
    L.with(|l| f(&mut l.borrow_mut()))
}

/// Whether the app has a `game`; reads its spec once.
fn present() -> bool {
    if let Some(p) = with(|l| l.present) {
        return p;
    }
    let spec = unsafe { roc_frame_spec() };
    let name = String::from_utf8_lossy(spec.spec.surface.as_slice()).into_owned();
    let p = spec.present && !mutant("game-no-loop");
    unsafe { spec.decref(crate::roc::host()) };
    with(|l| (l.present, l.surface) = (Some(p), name));
    p
}

fn running() -> bool {
    crate::tasks::mode() == crate::tasks::Mode::Real && present()
}

/// The loop wants a next frame: it has a `game` and is not `Idle`, or an update ran since it went
/// idle.
pub fn wants_frame() -> bool {
    running() && with(|l| !l.idle || l.epoch != crate::engine::epoch())
}

/// A redraw of the loop's window is queued, so the next vsync turn takes the answers (T4).
pub fn set_queued(queued: bool) {
    with(|l| l.queued = queued);
}

/// One vsync turn, on the main stack.
pub fn vsync() {
    if !wants_frame() {
        return;
    }
    flush();
    with(|l| {
        l.frame += 1;
        l.arrivals = 0;
    });
    turn(0);
}

/// After a task turn, on the main stack: take the mapped answers, and run an arrival turn when the
/// last turn asked for one.
pub fn pump() {
    if with(|l| l.present != Some(true)) {
        return;
    }
    flush();
    let due = with(|l| {
        let mail_only = l.arrived.is_empty() && mutant("service-mail-no-arrival");
        let due = l.want && !l.queued && l.arrived.len() + l.mail.len() > 0 && !mail_only && !mutant("game-no-arrival");
        if due {
            l.arrivals += 1;
        }
        due
    });
    if due {
        let n = with(|l| l.arrivals);
        turn(n);
    }
}

/// The end of the run or a restart: forget the loop and its GPU objects.
pub fn shutdown() {
    drop(with(std::mem::take));
}

fn now_ns() -> u64 {
    ((crate::anim::now() * 1e9) as u64).max(1)
}

/// One turn, `n` 0 a vsync turn, else the n-th arrival turn: `roc_frame`, then its list.
fn turn(n: u32) {
    let ns = now_ns();
    let surface = with(|l| l.surface.clone());
    let (w, h) = if surface.is_empty() { (0, 0) } else { gpu::canvas_size(&surface).unwrap_or((0, 0)) };
    let scale = crate::ui::win(0).map_or(1.0, |v| v.doc.viewport().scale_f64()) as f32;
    let (fixed, events, readbacks, mail) = with(|l| {
        let gap = if l.last_ns == 0 { 0 } else { ns.saturating_sub(l.last_ns) };
        l.last_ns = ns;
        if n == 0 && gap > 0 {
            l.gap_ns = gap;
        }
        let present_ns = ns + if l.gap_ns == 0 { FRAME_NS } else { l.gap_ns };
        let wide = |v: u64| [v as u32, (v >> 32) as u32];
        let mut fixed = Vec::with_capacity(56);
        put(&mut fixed, &[1, 14]);
        for v in [l.frame, ns, present_ns, gap] {
            put(&mut fixed, &wide(v));
        }
        put(&mut fixed, &[w, h, scale.to_bits(), n]);
        let arrived = std::mem::take(&mut l.arrived);
        if mutant("game-answers-twice") {
            l.arrived = arrived.clone();
        }
        (fixed, list_of(&std::mem::take(&mut l.reports)), list_of(&arrived), list_of(&std::mem::take(&mut l.mail)))
    });
    let host = crate::roc::host();
    let list = |b: &[u8]| unsafe { RocListWith::<u8, false>::from_slice(b, host) };
    let raw = Raw { fixed: list(&fixed), events: list(&events), readbacks: list(&readbacks), mail: list(&mail) };
    // The step changes the model in place: the engine gives its only reference.
    let r = unsafe { roc_frame(crate::engine::frame_model_take(), raw) };
    crate::engine::frame_model_put(r.model);
    let out = r.out;
    let commands = out.commands.as_slice().to_vec();
    unsafe { out.commands.decref(host) };
    let arrival = n > 0;
    let frame = with(|l| {
        l.idle = out.run == ContinueOrIdle::Idle;
        l.want = out.on_arrival;
        l.epoch = crate::engine::epoch();
        l.frame
    });
    if commands.len() > 4 {
        replay(&commands, frame, arrival);
    }
}

/// The device of the app, or why there is none (status and text).
fn device() -> Result<(wgpu::Device, wgpu::Queue), Reply> {
    match gpu::with(gpu::open) {
        Open::Ready => Ok(gpu::with(|g| g.dev().map(|d| (d.device.clone(), d.queue.clone()))).expect("open")),
        Open::Answer(r) => Err(r),
        Open::Wait => Err(gpu::fail(6, "no GPU device yet")),
    }
}

/// The posts of a list (port, stamp, bytes) and whether it has a record for the GPU. A list
/// with a broken record posts nothing; the GPU path reports it.
fn route(list: &[u8], arrival: bool) -> (Vec<(u32, u64, &[u8])>, bool) {
    let mut posts = Vec::new();
    let mut gpu = false;
    let Ok(records) = Records::new(list) else { return (Vec::new(), true) };
    for r in records {
        let Ok(r) = r else { return (Vec::new(), true) };
        match r.op {
            0x0601 => {
                let a = Words(r.args);
                let n = a.at(3) as usize;
                if a.len() as u64 != 4 + words_of(a.at(3)) {
                    return (Vec::new(), true);
                }
                posts.push((a.at(0), a.wide(1), &r.args[16..16 + n]));
            }
            0x0401 => {}
            0x0101 if arrival && !mutant("service-pass-posts") => return (Vec::new(), true),
            0x0101..=0x01ff | 0x0201..=0x0209 => gpu = true,
            _ => return (Vec::new(), true),
        }
    }
    (posts, gpu)
}

/// What the services tell the frame loop (main thread): `mail` and reports for its next turn.
/// Dropped with no `game`: nothing reads them.
pub fn service_event(e: crate::jobs::Event) {
    use crate::jobs::Event;
    if !present() {
        return;
    }
    with(|l| match e {
        Event::Mail { port, stamp, frame, status, data } => {
            if !mutant("service-mail-dropped") && !mutant("game-post-silent") {
                answer(&mut l.mail, port, stamp, frame, status, data);
            }
        }
        Event::Lost { port, text } => {
            if !mutant("service-no-report") {
                report(&mut l.reports, 0x8006, &[port], text);
            }
        }
        Event::Behind { port, depth } => put(&mut l.reports, &[0x8007 | 3 << 16, port, depth]),
    });
}

/// Replay the list of a turn.
fn replay(list: &[u8], frame: u64, arrival: bool) {
    let (posts, gpu_work) = route(list, arrival);
    for (port, stamp, bytes) in posts {
        if !mutant("service-no-post") && !crate::jobs::post(port, stamp, frame, bytes) {
            service_event(crate::jobs::Event::Mail { port, stamp, frame, status: 12, data: &[] });
        }
    }
    if !gpu_work {
        return;
    }
    let (d, q) = match device() {
        Ok(x) => x,
        Err(r) => {
            let text = String::from_utf8_lossy(&r.text).into_owned();
            with(|l| {
                if r.status == 11 {
                    if !l.lost {
                        l.lost = true;
                        report(&mut l.reports, 0x8004, &[], &text);
                    }
                    queue_ready(l, list, frame, 11);
                } else {
                    if !l.unsupported {
                        l.unsupported = true;
                        report(&mut l.reports, 0x8005, &[], &text);
                    }
                    queue_ready(l, list, frame, 3);
                }
            });
            return;
        }
    };
    let limits = d.limits();
    let plan = match gpu::with(|g| check(g, &limits, list, arrival)) {
        Ok(p) => p,
        Err(b) => {
            with(|l| {
                if b.status == 3 {
                    report(&mut l.reports, 0x8005, &[], &format!("command {}: {}", b.at, b.why));
                } else {
                    report(&mut l.reports, 0x8001, &[b.at], &b.why);
                }
                queue_ready(l, list, frame, 9);
            });
            return;
        }
    };
    let surfaces = plan.surfaces.clone();
    let mapped = with(|l| {
        let slab = if plan.reads > 0 { slab_for(l, &d, plan.read_bytes + 8 * READ_RECORDS as u64) } else { None };
        let buf = slab.map(|i| l.slabs[i].buf.clone().expect("made"));
        let frame = if mutant("game-frame-after") { frame + 1 } else { frame };
        let sent = encode(&d, &q, &plan, &mut l.up, buf.as_ref());
        let state = Arc::new(AtomicU8::new(1));
        let mut job = Waiting { frame, reads: Vec::new(), slab: None, status: 200, state: state.clone() };
        let mut pending = None;
        match sent {
            Ok(s) => {
                job.reads = s.reads;
                match (slab, buf) {
                    (Some(i), Some(buf)) if s.end > 0 => {
                        state.store(0, Ordering::SeqCst);
                        job.slab = Some((i, s.end));
                        pending = Some((buf, s.end, s.index, state));
                    }
                    (Some(i), _) => l.slabs[i].busy = false,
                    (None, _) => job.status = if plan.reads > 0 { 12 } else { 200 },
                }
            }
            Err(r) => {
                if let Some(i) = slab {
                    l.slabs[i].busy = false;
                }
                report(&mut l.reports, 0x8001, &[NO_INDEX], &String::from_utf8_lossy(&r.text));
                queue_ready(l, list, frame, 9);
                return None;
            }
        }
        l.jobs.push_back(job);
        pending
    });
    if let Some((buf, end, index, state)) = mapped {
        let queue: Option<Queue> = crate::tasks::queue();
        map(&buf, end, d.clone(), index, move |ok| {
            state.store(if ok { 1 } else { 2 }, Ordering::SeqCst);
            if let Some(queue) = queue {
                queue.push(Completion::new(Waiter { task: TASK, seq: 0 }, 200, 0, Vec::new(), Vec::new()));
            }
        });
    }
    // A written surface of a window that this turn does not paint draws again.
    for k in surfaces {
        if arrival || k != 0 {
            if let Some(v) = crate::ui::win(k) {
                use blitz_traits::shell::ShellProvider;
                v.shell.request_redraw();
            }
        }
    }
    flush();
}

/// The reads of a list that does not run, in order.
fn unread(list: &[u8]) -> Vec<ReadAt> {
    let mut reads = Vec::new();
    for r in Records::new(list).into_iter().flatten() {
        let Ok(r) = r else { break };
        if r.op == 0x0208 && !mutant("game-unrun-dropped") {
            if let Ok(Cmd::Read { tag, stamp, .. }) = decode(&r, false) {
                reads.push(ReadAt { tag, stamp, at: 0, len: 0 });
            }
        }
    }
    reads
}

/// A list that does not run: its reads answer `status`, after the lists before it.
fn queue_ready(l: &mut Loop, list: &[u8], frame: u64, status: u32) {
    l.jobs.push_back(Waiting { frame, reads: unread(list), slab: None, status, state: Arc::new(AtomicU8::new(1)) });
}

/// A free slab of at least `need` bytes, or None when the ring is in use.
fn slab_for(l: &mut Loop, d: &wgpu::Device, need: u64) -> Option<usize> {
    let i = match l.slabs.iter().position(|s| !s.busy) {
        Some(i) => i,
        None if l.slabs.len() < RING => {
            l.slabs.push(Slab { buf: None, busy: false });
            l.slabs.len() - 1
        }
        None => return None,
    };
    let s = &mut l.slabs[i];
    if s.buf.as_ref().is_none_or(|b| b.size() < need) {
        s.buf = Some(d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink slab"), size: pow2(need), usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false }));
    }
    s.busy = true;
    Some(i)
}

/// Give the answers of the finished lists, in ask order.
fn flush() {
    with(|l| {
        while l.jobs.front().is_some_and(|j| j.state.load(Ordering::SeqCst) != 0) {
            let Some(j) = l.jobs.pop_front() else { break };
            let mut status = j.status;
            let mut bytes = None;
            if let Some((i, end)) = j.slab {
                let ok = j.state.load(Ordering::SeqCst) == 1;
                bytes = l.slabs[i].buf.as_ref().and_then(|b| take_mapped(b, end, ok));
                if bytes.is_none() {
                    status = 11;
                }
                l.slabs[i].busy = false;
            }
            answers(&mut l.arrived, &j.reads, j.frame, status, bytes.as_deref());
        }
    });
}

// ---------------------------------------------------------------- the task kinds

/// Kind 137: the limits of the device, one `NAME VALUE` a line.
fn limits_text(l: &wgpu::Limits) -> String {
    let align = if mutant("game-limits-align") { 128 } else { WINDOW_ALIGN };
    let lines: [(&str, u64); 11] = [
        ("storage_buffers", u64::from(l.max_storage_buffers_per_shader_stage)),
        ("storage_binding", l.max_storage_buffer_binding_size),
        ("buffer", l.max_buffer_size),
        ("storage_offset", align),
        ("workgroups", u64::from(l.max_compute_workgroups_per_dimension)),
        ("invocations", u64::from(l.max_compute_invocations_per_workgroup)),
        ("workgroup_bytes", u64::from(l.max_compute_workgroup_storage_size)),
        ("readback_bytes", READ_BYTES),
        ("readback_records", READ_RECORDS as u64),
        ("indirect", 0),
        ("timestamps", 0),
    ];
    lines.map(|(n, v)| format!("{n} {v}")).join("\n")
}

/// Kinds 136 and 137 from a task, the device open (`gpu_compute::call`).
pub fn task(kind: u32, body: &[u8], io: &mut dyn gpu::TaskIo) -> Reply {
    if kind == 137 {
        return gpu::on_main(|| match device() {
            Ok((d, _)) => gpu::done(0, limits_text(&d.limits())),
            Err(r) => r,
        });
    }
    let sent = gpu::on_main(|| {
        let (d, q) = device()?;
        let limits = d.limits();
        let plan = gpu::with(|g| check(g, &limits, body, false)).map_err(|b| gpu::fail(b.status, format!("command {}: {}", b.at, b.why)))?;
        // A task's own buffer, not one of the ring: the task waits for it.
        let slab = (plan.reads > 0).then(|| {
            d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink task read"), size: pow2(plan.read_bytes + 8 * READ_RECORDS as u64), usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false })
        });
        // A task's list sends no `Post`.
        let s = with(|l| encode(&d, &q, &plan, &mut l.up, slab.as_ref()))
            .map_err(|r| gpu::fail(9, format!("command {NO_INDEX}: {}", String::from_utf8_lossy(&r.text))))?;
        Ok::<_, Reply>((d, slab, s))
    });
    let (device, slab, s) = match sent {
        Ok(x) => x,
        Err(r) => return r,
    };
    let Sent { index, reads, end } = s;
    let mapped = slab.as_ref().filter(|_| end > 0).cloned();
    let ok = Arc::new(AtomicU8::new(1));
    let mut job = Some((device, index));
    let r = io.wait(&mut |w, q| {
        let Some((device, index)) = job.take() else { return };
        gpu::on_main(|| match &mapped {
            Some(buf) => {
                let (ok, q2) = (ok.clone(), q.clone());
                map(buf, end, device, index, move |good| {
                    ok.store(if good { 1 } else { 2 }, Ordering::SeqCst);
                    q2.push(Completion::new(w, 200, 0, Vec::new(), Vec::new()));
                });
            }
            None => {
                let tx = gpu::with(gpu::poller);
                let _ = tx.send(Job { device, index, then: Some((w, q.clone())) });
            }
        });
    });
    let out = gpu::on_main(|| {
        if r.is_none() {
            return gpu::canceled();
        }
        let good = ok.load(Ordering::SeqCst) == 1;
        let bytes = mapped.as_ref().and_then(|b| take_mapped(b, end, good));
        let status = if mapped.is_some() && bytes.is_none() { 11 } else { 200 };
        let mut records = Vec::new();
        answers(&mut records, &reads, 0, status, bytes.as_deref());
        Reply { status: 200, num: 0, text: Vec::new(), body: list_of(&records) }
    });
    gpu::on_main(|| drop((slab, mapped)));
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(words: &[u32]) -> Vec<u8> {
        let mut b = Vec::new();
        put(&mut b, words);
        b
    }

    fn all(list: &[u8]) -> Vec<Result<(u16, usize), String>> {
        Records::new(list).unwrap().map(|r| r.map(|r| (r.op, r.args.len() / 4))).collect()
    }

    #[test]
    fn framing_takes_the_short_and_the_long_form_and_refuses_bad_lengths() {
        assert!(Records::new(&[]).is_err());
        assert!(Records::new(&bytes(&[2])).is_err());
        assert_eq!(all(&bytes(&[1, 0x0002_0401, 0, 0x0401, 3, 0])), vec![Ok((0x0401, 1)), Ok((0x0401, 1))]);
        for bad in [&[1, 0x0003_0401, 0][..], &[1, 0x0401], &[1, 0x0401, 0], &[1, 0x0401, 1]] {
            let got = all(&bytes(bad));
            assert!(got.len() == 1 && got[0].is_err(), "{bad:?}");
        }
        let mut cut = bytes(&[1]);
        cut.push(0);
        assert!(all(&cut)[0].is_err());
    }

    #[test]
    fn each_op_takes_its_words_and_render_ops_depend_on_the_turn() {
        let d = |op: u16, args: &[u32], arrival: bool| {
            let a = bytes(args);
            decode(&Record { op, args: &a }, arrival).map(|c| format!("{c:?}"))
        };
        assert_eq!(d(0x0201, &[7, 2, 1, 5, 0x04030201, 5], false).unwrap(), "Write { buffer: 7, offset: 4294967298, data: [1, 2, 3, 4, 5] }");
        assert!(d(0x0201, &[7, 0, 0, 9, 1], false).is_err());
        assert!(d(0x0203, &[3, 100, 2, 7], false).is_err());
        assert!(d(0x0204, &[3, 4, 5, 6, 1, 7], false).unwrap().contains("y: 5, z: 6, windows: false, invocations: true"));
        assert!(d(0x0205, &[3, 4, 5, 6, 1, 7, 256, 0, 512, 0], false).unwrap().contains("windows: true, invocations: false"));
        assert!(d(0x0205, &[3, 1, 1, 1, 1, 7], false).is_err());
        assert_eq!(d(0x0206, &[7, 4, 0, 9, 8, 0, 32, 0], false).unwrap(), "Copy { source: 7, source_offset: 4, target: 9, target_offset: 8, len: 32 }");
        assert!(d(0x0207, &[7, 0, 0, 0], false).is_err());
        assert_eq!(d(0x0208, &[7, 4, 0, 12, 5, 2, 1], false).unwrap(), "Read { buffer: 7, offset: 4, len: 12, tag: 5, stamp: 4294967298 }");
        assert_eq!(d(0x0101, &[], false).unwrap_err().1, 3);
        assert_eq!(d(0x0101, &[], true).unwrap_err().1, 9);
        assert_eq!(d(0x0202, &[], false).unwrap_err().1, 3);
        assert_eq!(d(0x0777, &[], false).unwrap_err().1, 9);
    }

    #[test]
    fn windows_are_aligned_whole_and_a_multiple_of_the_stride() {
        assert_eq!(window(1024, 256, 0, 4, 4096), Ok(768));
        assert_eq!(window(1024, 256, 8, 4, 4096), Ok(8));
        for (len, off, size, stride, max) in [(1024, 128, 4, 0, 4096), (1024, 0, 6, 0, 4096), (1024, 0, 8, 12, 4096), (1024, 768, 512, 0, 4096), (1024, 1024, 0, 0, 4096), (1024, 0, 0, 0, 512), (1024, 1280, 0, 0, 4096)] {
            assert!(window(len, off, size, stride, max).is_err(), "{len} {off} {size} {stride} {max}");
        }
    }

    #[test]
    fn answers_and_reports_have_their_words() {
        let mut l = Vec::new();
        answer(&mut l, 5, 0x1_0000_0002, 3, 200, &[1, 2, 3, 4, 5]);
        answer(&mut l, 6, 8, 9, 12, &[]);
        assert_eq!(list_of(&l), bytes(&[1, 10, 5, 2, 1, 3, 0, 200, 5, 0x04030201, 5, 8, 6, 8, 0, 9, 0, 12, 0]));
        let mut r = Vec::new();
        report(&mut r, 0x8001, &[3], "read!");
        report(&mut r, 0x8004, &[], "a");
        assert_eq!(r, bytes(&[0x0005_8001, 3, 5, 0x64616572, 0x21, 0x0003_8004, 1, 0x61]));
    }

    #[test]
    fn a_list_that_did_not_run_answers_each_read() {
        let list = bytes(&[1, 0x0008_0208, 7, 0, 0, 4, 5, 9, 0, 0x0002_0401, 0]);
        let mut out = Vec::new();
        answers(&mut out, &unread(&list), 2, 11, None);
        assert_eq!(out, bytes(&[8, 5, 9, 0, 2, 0, 11, 0]));
    }
}
