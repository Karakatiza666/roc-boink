//! The frame loop of `main.game` (core `Frame`) and the GPU command list of core `Encoder`
//! (contract 1) on Blitz (docs/design/gpu-game-design.md 4.4 and 5.4): the port of
//! platforms/web/www/game.js on the handle table of `gpu_compute.rs`.
//!
//! | Rule | How |
//! | --- | --- |
//! | Vsync turn | each redraw of the main window while the loop runs (`window.rs`); in the harness each frame of `advance` (`uiscript.rs`) |
//! | Arrival turn (GL1) | after a task turn (`tasks::real_turn`), when the last turn set `on_arrival`, answers are there and no redraw is queued (T4) |
//! | All or nothing (R12) | every record is checked before the first is encoded; one list is one command encoder and one submission |
//! | Split (R13) | a list with a render pass after a `ReadBuffer` is two submissions, split after the last such read, so that read does not wait for the render work |
//! | Render records | 0x0101 to 0x010C; a depth or resolve texture of another size than the color target skips the pass and reports `PassInvalid` (a task's list fails) |
//! | Times (0x0402) | one u64 of ns for each section (a render pass, or a run of dispatches), after the reads of the list; no bytes with no timestamps |
//! | Indirect (0x010B, 0x010C, 0x0209) | the arguments are in a buffer of the `Indirect` usage, the offset is a multiple of 4 and they end inside it; a dispatch that writes its own arguments is refused |
//! | Cache | a dispatch's bind group and the texture views of a list are kept (`bindcache.rs`): a list like the one before makes none |
//! | Errors | a frame list: the uncaptured-error callback in release builds (`gpu_compute::captured`; an error before the submit: nothing is submitted), error scopes in debug builds; a task's list: error scopes. A list that fails drops the bind groups it made |
//! | Copies | a turn's command list is borrowed for its replay, and a write's bytes are copied once, into wgpu's staging memory |
//! | Waits | a list is mapped into a slab of a ring of 8 (full: status 12); the poll thread fires the map, the UI thread never waits |
//! | Sent lists (kinds 136 and 138) | a task's list is submitted at once; the poll thread or the map's callback notes its end; `ahead` and the 64 ended lists kept count per task, a ticket ends with its scope; with timestamps, the slab has them behind the reads and they give the time |
//! | Answers | in ask order |
//! | `Post` | its records go to the services (`jobs/services.rs`) at once, with no GPU; the list of an arrival turn with a render pass posts nothing. A port from 0x80000000 is a host service: 0x80000001 is the mixer (`media.rs`), 0x80000002 the devices (`controls.rs`), and a post to another one is dropped |
//! | Mail | the answers of the services are `mail`, and run an arrival turn; `ServiceLost` and `ServiceBehind` are reports |

use crate::completion::{Completion, Queue, Waiter};
use crate::gpu_compute::{self as gpu, Job, Obj, Open, Reply, bindcache};
use crate::roc_platform_abi::{AnonStruct7b4b272252381730 as Raw, ContinueOrIdleOrWake, RocListWith, roc_frame, roc_frame_spec};
use crate::store::mutant;
use std::cell::RefCell;
use std::collections::{HashSet, VecDeque};
use std::ops::Range;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Instant;

/// The completion of a mapped slab: it wakes the loop and waits in no task.
pub const TASK: u64 = u64::MAX - 4;

const RING: usize = 8;
const READ_BYTES: u64 = 4 << 20;
const READ_RECORDS: usize = 256;
/// The passes of a list that get times: half of the most queries that one query set holds.
const TIMED_PASSES: u32 = 2048;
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
    /// entry is (handle, offset, size). `indirect` (`DispatchIndirect`): the buffer and offset
    /// that hold the workgroups; x, y and z are then 0.
    Dispatch { pipeline: u32, x: u32, y: u32, z: u32, windows: bool, invocations: bool, indirect: Option<(u32, u64)>, entries: &'a [u8] },
    Copy { source: u32, source_offset: u64, target: u32, target_offset: u64, len: u64 },
    Clear { buffer: u32, offset: u64, len: u64 },
    Read { buffer: u32, offset: u64, len: u32, tag: u32, stamp: u64 },
    Mark(&'a [u8]),
    Post,
    BeginPass { color: u32, resolve: u32, flags: u32, clear: [f32; 4], depth: u32, depth_clear: f32 },
    EndPass,
    Times { tag: u32, stamp: u64 },
    Pipeline(u32),
    Group { index: u32, group: u32, offsets: &'a [u8] },
    Vertex { slot: u32, buffer: u32, offset: u64 },
    Index { buffer: u32, bits: u32, offset: u64 },
    /// vertices, instances, first vertex, first instance.
    Draw([u32; 4]),
    /// indices, instances, first index, base vertex, first instance.
    DrawIndexed { indices: u32, instances: u32, first: u32, base: i32, first_instance: u32 },
    Viewport([f32; 6]),
    Scissor([u32; 4]),
    /// `DrawIndirect` and, `indexed`, `DrawIndexedIndirect`: the buffer and offset of the
    /// arguments.
    DrawIndirect { args: u32, offset: u64, indexed: bool },
    WriteTexture { texture: u32, at: [u32; 4], bytes_per_row: u32, level: u32, layer: u32, data: &'a [u8] },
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
    if r.op == 0x0101 && arrival {
        let status = if mutant("game-arrival-render-unsupported") { 3 } else { 9 };
        return Err(("a render pass in the list of an arrival turn".into(), status));
    }
    let float = |i: usize| f32::from_bits(a.at(i));
    let four = || [a.at(0), a.at(1), a.at(2), a.at(3)];
    Ok(match r.op {
        0x0101 => {
            want(9)?;
            Cmd::BeginPass { color: a.at(0), resolve: a.at(1), flags: a.at(2), clear: [float(3), float(4), float(5), float(6)], depth: a.at(7), depth_clear: float(8) }
        }
        0x0102 => {
            want(0)?;
            Cmd::EndPass
        }
        0x0103 => {
            want(1)?;
            Cmd::Pipeline(a.at(0))
        }
        0x0104 => {
            want(3 + u64::from(a.at(2)))?;
            Cmd::Group { index: a.at(0), group: a.at(1), offsets: &r.args[12..] }
        }
        0x0105 | 0x0106 => {
            want(4)?;
            if r.op == 0x0105 { Cmd::Vertex { slot: a.at(0), buffer: a.at(1), offset: a.wide(2) } } else { Cmd::Index { buffer: a.at(0), bits: a.at(1), offset: a.wide(2) } }
        }
        0x0107 => {
            want(4)?;
            Cmd::Draw(four())
        }
        0x0108 => {
            want(5)?;
            Cmd::DrawIndexed { indices: a.at(0), instances: a.at(1), first: a.at(2), base: a.at(3) as i32, first_instance: a.at(4) }
        }
        0x0109 => {
            want(6)?;
            Cmd::Viewport([float(0), float(1), float(2), float(3), float(4), float(5)])
        }
        0x010a => {
            want(4)?;
            Cmd::Scissor(four())
        }
        0x010b | 0x010c => {
            want(3)?;
            Cmd::DrawIndirect { args: a.at(0), offset: a.wide(1), indexed: r.op == 0x010c }
        }
        0x0201 => Cmd::Write { buffer: a.at(0), offset: a.wide(1), data: payload(3, 4)? },
        0x0203..=0x0205 => {
            let fixed = if r.op == 0x0203 { 3 } else { 5 };
            let ents = a.at(fixed - 1);
            let windows = r.op == 0x0205;
            want(fixed as u64 + u64::from(ents) * if windows { 5 } else { 1 })?;
            let (y, z) = if r.op == 0x0203 { (1, 1) } else { (a.at(2), a.at(3)) };
            Cmd::Dispatch { pipeline: a.at(0), x: a.at(1), y, z, windows, invocations: !windows, indirect: None, entries: &r.args[fixed * 4..] }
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
        0x0202 => {
            let data = payload(6, 9)?;
            Cmd::WriteTexture { texture: a.at(0), at: [a.at(1), a.at(2), a.at(3), a.at(4)], bytes_per_row: a.at(5), level: a.at(7), layer: a.at(8), data }
        }
        0x0402 => {
            want(3)?;
            Cmd::Times { tag: a.at(0), stamp: a.wide(1) }
        }
        0x0209 => {
            let ents = a.at(4);
            want(5 + 5 * u64::from(ents))?;
            Cmd::Dispatch { pipeline: a.at(0), x: 0, y: 0, z: 0, windows: true, invocations: false, indirect: Some((a.at(1), a.wide(2))), entries: &r.args[20..] }
        }
        op if op >> 8 == 1 => return Err((format!("op 0x{op:x}: not on this host yet"), 3)),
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

/// The buffer of the `size` bytes of indirect arguments at `off` of buffer `id`, or why not.
fn indirect(g: &gpu::Gpu, id: u32, off: u64, size: u64) -> Result<wgpu::Buffer, String> {
    let Some((buf, len)) = buffer(g, id) else { return Err(format!("stale or wrong buffer {id}")) };
    if !buf.usage().contains(wgpu::BufferUsages::INDIRECT) && !mutant("game-indirect-usage") {
        return Err(format!("buffer {id} has no Indirect usage"));
    }
    if (off % 4 != 0 && !mutant("game-indirect-align")) || (!within(off, size, len) && !mutant("game-indirect-end")) {
        return Err(format!("indirect {off}+{size} of {len} bytes (offset: a multiple of 4)"));
    }
    Ok(buf)
}

enum Res {
    Buffer(wgpu::Buffer, Option<(u64, u64)>),
    View(wgpu::TextureView),
}

/// A checked record, holding its GPU objects.
enum Step<'a> {
    Write { to: wgpu::Buffer, offset: u64, data: &'a [u8], up: u64 },
    /// `key`: the bind group's key in `Plan::keys`.
    Dispatch { p: wgpu::ComputePipeline, key: Range<usize>, entries: Vec<(u32, Res)>, groups: [u32; 3], indirect: Option<(wgpu::Buffer, u64)>, section: u32 },
    DrawIndirect { args: wgpu::Buffer, offset: u64, indexed: bool },
    Copy { from: wgpu::Buffer, from_offset: u64, to: wgpu::Buffer, to_offset: u64, len: u64 },
    Clear { buffer: wgpu::Buffer, offset: u64, len: u64 },
    Read { from: wgpu::Buffer, offset: u64, len: u32, tag: u32, stamp: u64 },
    Mark(String),
    /// A render pass: the views of its targets and depth texture (`stencil`: it has one).
    BeginPass { color: Option<wgpu::TextureView>, resolve: Option<wgpu::TextureView>, flags: u32, clear: [f32; 4], depth: Option<(wgpu::TextureView, bool)>, depth_clear: f32, section: u32 },
    EndPass,
    Pipeline(wgpu::RenderPipeline),
    Group { index: u32, group: wgpu::BindGroup, offsets: Vec<u32> },
    Vertex { slot: u32, buffer: wgpu::Buffer, offset: u64 },
    Index { buffer: wgpu::Buffer, format: wgpu::IndexFormat, offset: u64 },
    Draw([u32; 4]),
    DrawIndexed { indices: u32, instances: u32, first: u32, base: i32, first_instance: u32 },
    Viewport([f32; 6]),
    Scissor([u32; 4]),
    /// The `rows` rows of `data` (of blocks in a compressed format), `pitch` bytes apart at `up`
    /// of the upload buffer (256 byte steps).
    WriteTexture { to: wgpu::Texture, at: [u32; 4], level: u32, layer: u32, rows: u32, bytes_per_row: u32, row: u32, pitch: u32, data: &'a [u8], up: u64 },
}

#[derive(Default)]
struct Plan<'a> {
    steps: Vec<Step<'a>>,
    /// The bind group keys of the dispatches, one after the other.
    keys: Vec<u8>,
    /// R13: the first submission ends after this step, the last read before the first pass.
    split: Option<usize>,
    /// `PassInvalid` texts: passes that were checked and are not run.
    reports: Vec<String>,
    /// The bytes of the upload buffer.
    upload: u64,
    reads: usize,
    read_bytes: u64,
    /// The `TimeSections` records (tag, stamp), the sections of the list, and the dispatches and
    /// passes in them.
    asked: Vec<(u32, u64)>,
    sections: u32,
    timed: u32,
    /// The windows of the surfaces that a dispatch binds.
    surfaces: Vec<usize>,
}

fn buffer(g: &gpu::Gpu, id: u32) -> Option<(wgpu::Buffer, u64)> {
    match g.h.get(&u64::from(id)) {
        Some((Obj::Buffer { buf, len }, _)) => Some((buf.clone(), *len)),
        _ => None,
    }
}

/// The bit of a view's generation that tells the view a pass draws into from the one a binding
/// takes.
const DRAWN: u32 = 1 << 31;

/// The view of handle `id` that a pass draws into: level 0 of layer 0.
fn target_view(g: &mut gpu::Gpu, id: u32, version: u32, tex: &wgpu::Texture) -> wgpu::TextureView {
    let one = wgpu::TextureViewDescriptor { dimension: Some(wgpu::TextureViewDimension::D2), mip_level_count: Some(1), array_layer_count: Some(1), ..Default::default() };
    g.binds.view(id, version | DRAWN, || tex.create_view(&one))
}

/// The view of the render target `id` and its texture, or None. The window of a surface goes to
/// `windows`.
fn attachment(g: &mut gpu::Gpu, windows: &mut Vec<usize>, id: u32) -> Option<(wgpu::TextureView, wgpu::Texture)> {
    let (tex, version) = match g.h.get(&u64::from(id)) {
        Some((Obj::Surface(s), _)) if s.target => {
            windows.push(s.win);
            (s.tex.clone(), s.version as u32)
        }
        Some((Obj::Texture { tex, version, .. }, _)) if tex.usage().contains(wgpu::TextureUsages::RENDER_ATTACHMENT) || mutant("render-sampled-target") => (tex.clone(), *version),
        _ => return None,
    };
    if tex.format().is_depth_stencil_format() {
        return None;
    }
    Some((target_view(g, id, version, &tex), tex))
}

/// Check every record of `list` on the handle table: the plan, or the first bad record.
fn check<'a>(g: &mut gpu::Gpu, limits: &wgpu::Limits, list: &'a [u8], arrival: bool) -> Result<Plan<'a>, Bad> {
    let mut plan = Plan::default();
    let records = Records::new(list).map_err(|why| Bad { at: 0, why, status: 9 })?;
    // The open render pass: whether it is skipped.
    let mut pass: Option<bool> = None;
    let (mut count, mut last_read, mut passes) = (0, None, 0);
    // Whether the last section is an open run of dispatches.
    let mut running = false;
    for (at, r) in records.enumerate() {
        let at = at as u32;
        let bad = |why: String| Bad { at, why, status: 9 };
        let r = r.map_err(bad)?;
        count = at + 1;
        if pass.is_some() && r.op >> 8 == 2 && !mutant("render-compute-in-pass") {
            return Err(bad("a compute, write or copy record inside a render pass".into()));
        }
        let cmd = decode(&r, arrival).map_err(|(why, status)| Bad { at, why, status })?;
        if (0x0101..=0x010c).contains(&r.op) {
            if r.op == 0x0101 && pass.is_some() && !mutant("render-pass-in-pass") {
                return Err(bad("BeginPass inside a pass".into()));
            }
            if r.op != 0x0101 && pass.is_none() && !mutant("render-outside-pass") {
                return Err(bad("a render record outside a pass".into()));
            }
        }
        let skip = pass == Some(true);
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
            Cmd::Dispatch { pipeline, x, y, z, windows, invocations, indirect: args, entries } => {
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
                let start = plan.keys.len();
                bindcache::key_start(&mut plan.keys, pipeline);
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
                            let (off, size) = part.unwrap_or((0, buf.size()));
                            bindcache::key_binding(&mut plan.keys, id, 0, off, size);
                            Res::Buffer(buf.clone(), part)
                        }
                        Some((Obj::Texture { tex: t, dim, version, .. }, _)) if how == "s" && off == 0 && size == 0 => {
                            bindcache::key_binding(&mut plan.keys, id, *version, 0, 0);
                            Res::View(g.binds.view(id, *version, || gpu::kernel_view(t, *dim)))
                        }
                        Some((Obj::Surface(s), _)) if s.target => return Err(entry("a Target surface is not a kernel resource".into())),
                        Some((Obj::Surface(s), _)) if how == "s" && off == 0 && size == 0 => {
                            plan.surfaces.push(s.win);
                            // A new texture of the surface has a new number, so its keys are new.
                            let generation = s.version as u32;
                            bindcache::key_binding(&mut plan.keys, id, generation, 0, 0);
                            Res::View(g.binds.view(id, generation, || s.tex.create_view(&Default::default())))
                        }
                        Some((Obj::Buffer { .. }, _)) => return Err(entry(format!("a buffer for access {how}"))),
                        Some((Obj::Texture { .. } | Obj::Surface(_), _)) => {
                            return Err(entry(format!("a texture for access {how}, or with an offset or a size")));
                        }
                        _ => return Err(entry(format!("stale or wrong handle {id}"))),
                    };
                    bound.push((*slot, res));
                }
                let args = match args {
                    None => None,
                    Some((id, off)) => {
                        let buf = indirect(g, id, off, 12).map_err(bad)?;
                        if access.iter().any(|a| a.0 == u64::from(id) && a.1 == "rw") && !mutant("game-indirect-own") {
                            return Err(bad(format!("the indirect buffer {id} is bound rw in this dispatch")));
                        }
                        Some((buf, if mutant("game-indirect-dispatch-offset") { 0 } else { off }))
                    }
                };
                if !running {
                    plan.sections += 1;
                    running = true;
                }
                plan.timed += 1;
                Step::Dispatch { p: p.clone(), key: start..plan.keys.len(), entries: bound, groups, indirect: args, section: plan.sections - 1 }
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
                if plan.reads + plan.asked.len() > READ_RECORDS || plan.read_bytes > READ_BYTES {
                    return Err(bad(format!("a list reads at most {READ_RECORDS} times and {READ_BYTES} bytes")));
                }
                let offset = if mutant("game-read-at-0") { 0 } else { offset };
                Step::Read { from, offset, len, tag, stamp }
            }
            Cmd::Mark(label) => {
                running = false;
                Step::Mark(String::from_utf8_lossy(label).into_owned())
            }
            Cmd::Times { tag, stamp } => {
                plan.asked.push((tag, stamp));
                if plan.reads + plan.asked.len() > READ_RECORDS {
                    return Err(bad(format!("a list reads at most {READ_RECORDS} times")));
                }
                continue;
            }
            // Sent by `route`.
            Cmd::Post => continue,
            Cmd::BeginPass { color, resolve, flags, clear, depth, depth_clear } => {
                if flags > 15 {
                    return Err(bad("unknown flags of a pass".into()));
                }
                if color == 0 && depth == 0 {
                    return Err(bad("a pass with no color and no depth".into()));
                }
                if color == 0 && resolve != 0 {
                    return Err(bad("a resolve target with no color".into()));
                }
                let color = match color {
                    0 => None,
                    id => Some(attachment(g, &mut plan.surfaces, id).ok_or_else(|| bad(format!("target {id}: not a Target surface or texture")))?),
                };
                let mut skipped = false;
                let resolve = match resolve {
                    0 => None,
                    id => {
                        let (view, to) = attachment(g, &mut plan.surfaces, id).ok_or_else(|| bad(format!("resolve target {id}: not a Target surface or texture")))?;
                        let Some((_, from)) = &color else { unreachable!("a resolve with no color is refused above") };
                        if from.sample_count() == 1 || to.sample_count() != 1 || from.format() != to.format() {
                            return Err(bad(format!("resolve target {id}: it needs 1 sample and the {:?} of a color target with 4 samples", from.format())));
                        }
                        if from.size() != to.size() && !mutant("game-resolve-unchecked") {
                            skipped = true;
                            plan.reports.push(format!("command {at}: a {}x{} resolve texture for a {}x{} target", to.width(), to.height(), from.width(), from.height()));
                        }
                        Some(view)
                    }
                };
                let depth = match depth {
                    0 => None,
                    id => {
                        let (tex, version) = match g.h.get(&u64::from(id)) {
                            Some((Obj::Texture { tex, version, .. }, _)) if tex.format().is_depth_stencil_format() && tex.usage().contains(wgpu::TextureUsages::RENDER_ATTACHMENT) => (tex, *version),
                            _ => return Err(bad(format!("depth texture {id}: not a live depth texture with the Target usage"))),
                        };
                        if let Some((_, c)) = &color {
                            if tex.sample_count() != c.sample_count() {
                                return Err(bad(format!("depth texture {id}: {} samples for a target with {}", tex.sample_count(), c.sample_count())));
                            }
                            let (w, h) = (c.width(), c.height());
                            if (tex.width(), tex.height()) != (w, h) && !mutant("render-depth-size") {
                                skipped = true;
                                plan.reports.push(format!("command {at}: a {}x{} depth texture for a {w}x{h} target", tex.width(), tex.height()));
                            }
                        }
                        let stencil = tex.format() == wgpu::TextureFormat::Depth24PlusStencil8;
                        let tex = tex.clone();
                        Some((target_view(g, id, version, &tex), stencil)).filter(|_| !mutant("render-no-depth"))
                    }
                };
                pass = Some(skipped);
                // A skipped pass is a section too, of 0 ns.
                plan.sections += 1;
                running = false;
                if skipped {
                    continue;
                }
                if passes == 0 {
                    plan.split = last_read;
                }
                passes += 1;
                plan.timed += 1;
                let flags = if mutant("render-keep-clears") { flags & !3 } else { flags };
                Step::BeginPass { color: color.map(|c| c.0), resolve, flags, clear, depth, depth_clear, section: plan.sections - 1 }
            }
            Cmd::EndPass => {
                pass = None;
                if skip {
                    continue;
                }
                Step::EndPass
            }
            Cmd::Pipeline(id) => match g.h.get(&u64::from(id)) {
                Some((Obj::Render { p, .. }, _)) => Step::Pipeline(p.clone()),
                _ => return Err(bad(format!("stale or wrong pipeline {id}"))),
            },
            Cmd::Group { index, group: id, offsets } => {
                let Some((Obj::Group { group, dynamic, .. }, _)) = g.h.get(&u64::from(id)) else {
                    return Err(bad(format!("stale or wrong bind group {id}")));
                };
                let o = Words(offsets);
                if o.len() != *dynamic {
                    return Err(bad(format!("{} dynamic offsets for {dynamic}", o.len())));
                }
                let offsets = (0..o.len()).map(|j| if mutant("render-offsets-zero") { 0 } else { o.at(j) }).collect();
                Step::Group { index, group: group.clone(), offsets }
            }
            Cmd::Vertex { slot: _, buffer: id, offset } | Cmd::Index { buffer: id, bits: _, offset } => {
                let (to, len) = buffer(g, id).ok_or_else(|| stale(id))?;
                // wgpu takes no empty slice.
                if offset % 4 != 0 || offset > len || offset >= to.size() {
                    return Err(bad(format!("offset {offset} of {len} bytes (a multiple of 4)")));
                }
                match cmd {
                    Cmd::Vertex { slot, .. } => Step::Vertex { slot, buffer: to, offset },
                    Cmd::Index { bits: 16, .. } => Step::Index { buffer: to, format: wgpu::IndexFormat::Uint16, offset },
                    Cmd::Index { bits: 32, .. } => Step::Index { buffer: to, format: wgpu::IndexFormat::Uint32, offset },
                    Cmd::Index { bits, .. } => return Err(bad(format!("an index of {bits} bits"))),
                    _ => unreachable!("a vertex or an index record"),
                }
            }
            Cmd::Draw(n) => Step::Draw(n),
            Cmd::DrawIndexed { indices, instances, first, base, first_instance } => {
                let instances = if mutant("render-one-instance") { 1 } else { instances };
                Step::DrawIndexed { indices, instances, first, base, first_instance }
            }
            Cmd::DrawIndirect { args: id, offset, indexed } => {
                let size = match indexed {
                    false if mutant("game-indirect-draw-words") => 12,
                    false => 16,
                    true if mutant("game-indirect-indexed-words") => 16,
                    true => 20,
                };
                let args = indirect(g, id, offset, size).map_err(bad)?;
                let dropped = if indexed { "game-indirect-indexed-offset" } else { "game-indirect-draw-offset" };
                Step::DrawIndirect { args, offset: if mutant(dropped) { 0 } else { offset }, indexed }
            }
            Cmd::Viewport(v) => {
                if mutant("render-no-viewport") {
                    continue;
                }
                Step::Viewport(v)
            }
            Cmd::Scissor(r) => {
                if mutant("render-no-scissor") {
                    continue;
                }
                Step::Scissor(r)
            }
            Cmd::WriteTexture { texture, at: [x, y, w, h], bytes_per_row, level, layer, data } => {
                let Some((Obj::Texture { tex, .. }, _)) = g.h.get(&u64::from(texture)) else {
                    return Err(bad(format!("stale or wrong texture {texture}")));
                };
                let px = if tex.format().is_depth_stencil_format() { 0 } else { tex.format().block_copy_size(None).unwrap_or(0) };
                let side = tex.format().block_dimensions().0;
                // The bytes of a row of texels, or of a row of blocks, and the rows.
                let row = u64::from(w.div_ceil(side)) * u64::from(px);
                let rows = h.div_ceil(side);
                let plain = tex.usage().contains(wgpu::TextureUsages::COPY_DST) && tex.dimension() == wgpu::TextureDimension::D2 && tex.sample_count() == 1;
                if row == 0 || !plain {
                    return Err(bad(format!("texture {texture}: a 2D color texture with CopyDst and one sample")));
                }
                if level >= tex.mip_level_count() || layer >= tex.depth_or_array_layers() {
                    return Err(bad(format!("level {level} and layer {layer} of a texture with {} levels and {} layers", tex.mip_level_count(), tex.depth_or_array_layers())));
                }
                if [x, y, w, h].iter().any(|v| v % side != 0) {
                    return Err(bad(format!("write {x},{y} {w}x{h}: not in blocks of {side}x{side} texels")));
                }
                // The last block of a level can go past its edge.
                let size = |n: u32| (n >> level).max(1).next_multiple_of(side);
                let (tw, th) = (size(tex.width()), size(tex.height()));
                let past = u64::from(x) + u64::from(w) > u64::from(tw) || u64::from(y) + u64::from(h) > u64::from(th);
                if h == 0 || (past && !mutant("render-write-bounds")) {
                    return Err(bad(format!("write {x},{y} {w}x{h} of a {tw}x{th} texture")));
                }
                if u64::from(bytes_per_row) < row || (data.len() as u64) < u64::from(bytes_per_row) * u64::from(rows - 1) + row {
                    return Err(bad(format!("{} bytes with {bytes_per_row} bytes a row for {w}x{h} texels", data.len())));
                }
                // `row` is at most a row of a texture here, so it fits.
                let row = row as u32;
                let pitch = row.next_multiple_of(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT);
                let up = plan.upload.next_multiple_of(u64::from(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT));
                plan.upload = up + u64::from(pitch) * u64::from(rows);
                let bytes_per_row = if mutant("render-write-rows") { row } else { bytes_per_row };
                let (x, y) = if mutant("render-write-origin") { (0, 0) } else { (x, y) };
                Step::WriteTexture { to: tex.clone(), at: [x, y, w, h], level: if mutant("game-write-level-ignored") { 0 } else { level }, layer, rows, bytes_per_row, row, pitch, data, up }
            }
        };
        if skip {
            continue;
        }
        if matches!(step, Step::Read { .. }) && passes == 0 {
            last_read = Some(plan.steps.len());
        }
        plan.steps.push(step);
    }
    if pass.is_some() && !mutant("render-open-pass") {
        return Err(Bad { at: count, why: "the list ends inside a render pass".into(), status: 9 });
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

/// The contract word of a list of records, before its first record. An empty list stays empty.
fn contract(list: &mut Vec<u8>) {
    if list.is_empty() {
        put(list, &[1]);
    }
}

/// One answer record (CMDS 4.3): length, tag, stamp, frame, status, byte count, the bytes.
fn answer(list: &mut Vec<u8>, tag: u32, stamp: u64, frame: u64, status: u32, bytes: &[u8]) {
    // The bytes of an answer (from its mapped slab, or a service's mail) are copied in.
    #[cfg(feature = "spec")]
    crate::framestats::copied(3, bytes.len());
    contract(list);
    let (s, f) = if mutant("game-stamp-frame-swapped") { (frame, stamp) } else { (stamp, frame) };
    put(list, &[8 + bytes.len().div_ceil(4) as u32, tag, s as u32, (s >> 32) as u32, f as u32, (f >> 32) as u32, status, bytes.len() as u32]);
    put_padded(list, bytes);
}

/// A report record of `Frame.Raw.events`: op and length, words, then a text with its byte count.
fn report(list: &mut Vec<u8>, op: u16, words: &[u32], text: &str) {
    let t = &text.as_bytes()[..text.len().min(1024)];
    let len = 2 + words.len() + t.len().div_ceil(4);
    contract(list);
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
    /// `TimeSections`: the bytes are pairs of timestamps, and the answer is their sums.
    times: Option<Rc<Times>>,
}

/// The passes of a timed list: the section of each, of `sections`, at `period` ns a tick.
struct Times {
    passes: Vec<u32>,
    sections: u32,
    period: f32,
}

impl Times {
    /// The ns of each section (u64), from the two timestamps of each pass.
    fn sum(&self, pairs: &[u8]) -> Vec<u8> {
        let mut ns = vec![0u64; self.sections as usize];
        for (section, pair) in self.passes.iter().zip(pairs.chunks_exact(16)) {
            let at = |i: usize| u64::from_le_bytes(pair[8 * i..8 * i + 8].try_into().expect("8 bytes"));
            if let Some(ticks) = at(1).checked_sub(at(0)) {
                ns[*section as usize] += (ticks as f64 * f64::from(self.period)) as u64;
            }
        }
        ns.iter().flat_map(|n| n.to_le_bytes()).collect()
    }
}

/// The query set of the passes' timestamps and the buffer it is resolved into, for `passes`
/// passes. Kept for the next list.
struct Queries {
    passes: u32,
    set: wgpu::QuerySet,
    resolved: wgpu::Buffer,
}

/// The queries for a list of `timed` records at most. None on a device with no timestamps.
fn queries(kept: &mut Option<Rc<Queries>>, d: &wgpu::Device, timed: u32) -> Option<Rc<Queries>> {
    let most = timed.min(TIMED_PASSES);
    if most == 0 || !d.features().contains(wgpu::Features::TIMESTAMP_QUERY) {
        return None;
    }
    if kept.as_ref().is_none_or(|q| q.passes < most) {
        let passes = most.next_power_of_two();
        *kept = Some(Rc::new(Queries {
            passes,
            set: d.create_query_set(&wgpu::QuerySetDescriptor { label: Some("boink pass times"), ty: wgpu::QueryType::Timestamp, count: 2 * passes }),
            resolved: d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink pass times"), size: 16 * u64::from(passes), usage: wgpu::BufferUsages::QUERY_RESOLVE | wgpu::BufferUsages::COPY_SRC, mapped_at_creation: false }),
        }));
    }
    kept.clone()
}

/// The `TimeSections` of one list, which can be in two submissions.
struct Timing {
    queries: Option<Rc<Queries>>,
    /// The section of each pass so far.
    passes: Vec<u32>,
    sections: u32,
    period: f32,
    asked: Vec<(u32, u64)>,
}

impl Timing {
    /// The two queries of the next pass, of `section`.
    fn next(&mut self, section: u32) -> Option<(wgpu::QuerySet, u32)> {
        let q = self.queries.as_ref().filter(|q| (self.passes.len() as u32) < q.passes)?;
        self.passes.push(section);
        Some((q.set.clone(), 2 * (self.passes.len() as u32 - 1)))
    }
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

/// The queries of the GPU time of a sent list: a timestamp at its start and one at its end,
/// resolved and copied into the slab behind its reads (`TIMES` bytes).
struct Timer {
    set: wgpu::QuerySet,
    resolved: wgpu::Buffer,
}

/// The bytes of the two timestamps in a slab.
const TIMES: u64 = 16;

impl Timer {
    /// None on a device with no timestamps.
    fn new(d: &wgpu::Device) -> Option<Timer> {
        d.features().contains(wgpu::Features::TIMESTAMP_QUERY).then(|| Timer {
            set: d.create_query_set(&wgpu::QuerySetDescriptor { label: Some("boink list time"), ty: wgpu::QueryType::Timestamp, count: 2 }),
            resolved: d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink list time"), size: TIMES, usage: wgpu::BufferUsages::QUERY_RESOLVE | wgpu::BufferUsages::COPY_SRC, mapped_at_creation: false }),
        })
    }

    /// An empty compute pass that writes timestamp `end` (0 the start, 1 the end).
    fn mark(&self, e: &mut wgpu::CommandEncoder, end: u32) {
        e.begin_compute_pass(&wgpu::ComputePassDescriptor {
            label: None,
            timestamp_writes: Some(wgpu::ComputePassTimestampWrites {
                query_set: &self.set,
                beginning_of_pass_write_index: (end == 0).then_some(0),
                end_of_pass_write_index: (end == 1).then_some(1),
            }),
        });
    }
}

/// The GPU time in ns between the two timestamps of `bytes`, `period` ns a tick; None when the
/// device wrote none.
fn gpu_ns(bytes: &[u8], period: f32) -> Option<u64> {
    let at = |i: usize| bytes.get(8 * i..8 * i + 8).and_then(|b| b.try_into().ok()).map(u64::from_le_bytes);
    let ticks = at(1)?.checked_sub(at(0)?)?;
    Some((ticks as f64 * f64::from(period)) as u64).filter(|ns| *ns > 0)
}

/// Put `data` at `at` of `buf`, padded with zeros to 4 bytes, with one copy: into wgpu's
/// staging memory.
fn write_padded(q: &wgpu::Queue, buf: &wgpu::Buffer, at: u64, data: &[u8]) {
    let len = gpu::pad4_all(data.len() as u64);
    if len == data.len() as u64 {
        q.write_buffer(buf, at, data);
    } else if let Some(mut to) = std::num::NonZeroU64::new(len).and_then(|len| q.write_buffer_with(buf, at, len)) {
        to.slice(..data.len()).copy_from_slice(data);
        to.slice(data.len()..).fill(0);
    }
}

/// Encode and submit a checked plan. `slab`: the buffer to read into (None: no read, or a full
/// ring). `Post` records were sent before (`route`). `scopes`: catch the errors of the GPU
/// library in error scopes, else with the uncaptured-error callback; the error is the reply,
/// and the bind groups that the list made go.
fn encode(
    d: &wgpu::Device,
    q: &wgpu::Queue,
    steps: &[Step],
    keys: &[u8],
    upload: u64,
    up: &mut Option<wgpu::Buffer>,
    slab: Option<&wgpu::Buffer>,
    timer: Option<&Timer>,
    // With `true`, the submission is the list's last and answers its `TimeSections`.
    mut timing: Option<(&mut Timing, bool)>,
    scopes: bool,
) -> Result<Sent, Reply> {
    let mut reads = Vec::new();
    let mut end = 0u64;
    let record = || {
        if upload > 0 && up.as_ref().is_none_or(|b| b.size() < upload) {
            *up = Some(d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink upload"), size: pow2(upload), usage: wgpu::BufferUsages::COPY_SRC | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false }));
        }
        let mut e = d.create_command_encoder(&Default::default());
        timer.iter().for_each(|t| t.mark(&mut e, 0));
        let mut pass: Option<wgpu::ComputePass<'static>> = None;
        let mut draw: Option<wgpu::RenderPass<'static>> = None;
        // The section of the open compute pass.
        let mut open = 0;
        for s in steps {
            match s {
                Step::Dispatch { p, key, entries, groups, indirect, section } => {
                    // A timed list has a compute pass for each section.
                    if timing.is_some() && *section != open {
                        pass = None;
                    }
                    let pass = pass.get_or_insert_with(|| {
                        open = *section;
                        let times = timing.as_mut().and_then(|t| t.0.next(*section));
                        let timestamp_writes = times.as_ref().map(|(set, i)| wgpu::ComputePassTimestampWrites { query_set: set, beginning_of_pass_write_index: Some(*i), end_of_pass_write_index: Some(i + 1) });
                        e.begin_compute_pass(&wgpu::ComputePassDescriptor { label: None, timestamp_writes }).forget_lifetime()
                    });
                    let make = || {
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
                        d.create_bind_group(&wgpu::BindGroupDescriptor { label: None, layout: &p.get_bind_group_layout(0), entries: &entries })
                    };
                    let group = gpu::with(|g| g.binds.group(&keys[key.clone()], make));
                    pass.set_pipeline(p);
                    pass.set_bind_group(0, &group, &[]);
                    match indirect {
                        Some((args, offset)) => pass.dispatch_workgroups_indirect(args, *offset),
                        None if groups.iter().all(|x| *x > 0) => pass.dispatch_workgroups(groups[0], groups[1], groups[2]),
                        None => {}
                    }
                }
                Step::Mark(label) => match (draw.as_mut(), pass.as_mut()) {
                    (Some(p), _) => p.insert_debug_marker(label),
                    (None, Some(p)) => p.insert_debug_marker(label),
                    (None, None) => e.insert_debug_marker(label),
                },
                Step::BeginPass { color, resolve, flags, clear, depth, depth_clear, section } => {
                    pass = None;
                    let load = |keep: u32, clear| if flags & keep != 0 { wgpu::LoadOp::Load } else { wgpu::LoadOp::Clear(clear) };
                    let store = |drop: u32| if flags & drop != 0 { wgpu::StoreOp::Discard } else { wgpu::StoreOp::Store };
                    let [r, g, b, a] = clear.map(f64::from);
                    let color = color.as_ref().map(|view| Some(wgpu::RenderPassColorAttachment { view, depth_slice: None, resolve_target: resolve.as_ref(), ops: wgpu::Operations { load: load(1, wgpu::Color { r, g, b, a }), store: store(4) } }));
                    let depth = depth.as_ref().map(|(view, stencil)| wgpu::RenderPassDepthStencilAttachment {
                        view,
                        depth_ops: Some(wgpu::Operations { load: if flags & 2 != 0 { wgpu::LoadOp::Load } else { wgpu::LoadOp::Clear(*depth_clear) }, store: store(8) }),
                        stencil_ops: stencil.then_some(wgpu::Operations { load: wgpu::LoadOp::Clear(0), store: wgpu::StoreOp::Discard }),
                    });
                    let times = timing.as_mut().and_then(|t| t.0.next(*section));
                    let timestamp_writes = times.as_ref().map(|(set, i)| wgpu::RenderPassTimestampWrites { query_set: set, beginning_of_pass_write_index: Some(*i), end_of_pass_write_index: Some(i + 1) });
                    let desc = wgpu::RenderPassDescriptor { color_attachments: color.as_slice(), depth_stencil_attachment: depth, timestamp_writes, ..Default::default() };
                    draw = Some(e.begin_render_pass(&desc).forget_lifetime());
                }
                Step::EndPass => draw = None,
                Step::Pipeline(p) => draw.iter_mut().for_each(|r| r.set_pipeline(p)),
                Step::Group { index, group, offsets } => draw.iter_mut().for_each(|r| r.set_bind_group(*index, group, offsets)),
                Step::Vertex { slot, buffer, offset } => draw.iter_mut().for_each(|r| r.set_vertex_buffer(*slot, buffer.slice(*offset..))),
                Step::Index { buffer, format, offset } => draw.iter_mut().for_each(|r| r.set_index_buffer(buffer.slice(*offset..), *format)),
                Step::Draw([vertices, instances, first, first_instance]) => {
                    draw.iter_mut().for_each(|r| r.draw(*first..first.saturating_add(*vertices), *first_instance..first_instance.saturating_add(*instances)))
                }
                Step::DrawIndexed { indices, instances, first, base, first_instance } => {
                    draw.iter_mut().for_each(|r| r.draw_indexed(*first..first.saturating_add(*indices), *base, *first_instance..first_instance.saturating_add(*instances)))
                }
                Step::DrawIndirect { args, offset, indexed: false } => draw.iter_mut().for_each(|r| r.draw_indirect(args, *offset)),
                Step::DrawIndirect { args, offset, indexed: true } => draw.iter_mut().for_each(|r| r.draw_indexed_indirect(args, *offset)),
                Step::Viewport([x, y, w, h, near, far]) => draw.iter_mut().for_each(|r| r.set_viewport(*x, *y, *w, *h, *near, *far)),
                Step::Scissor([x, y, w, h]) => draw.iter_mut().for_each(|r| r.set_scissor_rect(*x, *y, *w, *h)),
                Step::WriteTexture { to, at: [x, y, w, h], level, layer, rows: count, bytes_per_row, row, pitch, data, up: at } => {
                    pass = None;
                    let Some(u) = up.as_ref() else { continue };
                    // Straight into wgpu's staging memory: the rows at their pitch.
                    let size = std::num::NonZeroU64::new(u64::from(*pitch) * u64::from(*count));
                    let Some(mut rows) = size.and_then(|size| q.write_buffer_with(u, *at, size)) else { continue };
                    for j in 0..*count as usize {
                        let (from, to) = (j * *bytes_per_row as usize, j * *pitch as usize);
                        rows.slice(to..to + *row as usize).copy_from_slice(&data[from..from + *row as usize]);
                    }
                    drop(rows);
                    let from = wgpu::TexelCopyBufferInfo { buffer: u, layout: wgpu::TexelCopyBufferLayout { offset: *at, bytes_per_row: Some(*pitch), rows_per_image: None } };
                    let mut to = to.as_image_copy();
                    to.mip_level = *level;
                    to.origin = wgpu::Origin3d { x: *x, y: *y, z: *layer };
                    e.copy_buffer_to_texture(from, to, wgpu::Extent3d { width: *w, height: *h, depth_or_array_layers: 1 });
                }
                Step::Write { to, offset, data, up: at } => {
                    pass = None;
                    if data.is_empty() {
                        continue;
                    }
                    match up {
                        Some(u) if !mutant("game-write-direct") => {
                            write_padded(q, u, *at, data);
                            e.copy_buffer_to_buffer(u, *at, to, *offset, gpu::pad4_all(data.len() as u64));
                        }
                        _ => write_padded(q, to, *offset, data),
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
                    reads.push(ReadAt { tag: *tag, stamp: *stamp, at: end, len: *len, times: None });
                    if let Some(slab) = slab {
                        if *len > 0 {
                            e.copy_buffer_to_buffer(from, *offset, slab, end, size);
                        }
                        end += size.next_multiple_of(8);
                    }
                }
            }
        }
        drop((pass, draw));
        if let Some((t, true)) = timing.as_mut() {
            let n = t.passes.len() as u32;
            let mut len = 0;
            if let (Some(q), Some(slab)) = (&t.queries, slab) {
                if n > 0 {
                    len = 16 * n;
                    e.resolve_query_set(&q.set, 0..2 * n, &q.resolved, 0);
                    e.copy_buffer_to_buffer(&q.resolved, 0, slab, end, u64::from(len));
                }
            }
            let times = t.queries.as_ref().map(|_| Rc::new(Times { passes: std::mem::take(&mut t.passes), sections: t.sections, period: t.period }));
            reads.extend(t.asked.iter().map(|&(tag, stamp)| ReadAt { tag, stamp, at: end, len, times: times.clone() }));
            end += u64::from(len);
        }
        if let (Some(t), Some(slab)) = (timer, slab) {
            t.mark(&mut e, 1);
            e.resolve_query_set(&t.set, 0..2, &t.resolved, 0);
            e.copy_buffer_to_buffer(&t.resolved, 0, slab, end, TIMES);
        }
        let buffer = e.finish();
        // With no scope, a list that failed while it was encoded is not submitted.
        (!gpu::capture_hit()).then(|| q.submit([buffer]))
    };
    let index = if scopes { gpu::scoped(d, record) } else { gpu::captured(record) };
    // None only with a captured error, which `captured` gives as the error.
    let index = index.and_then(|i| i.ok_or_else(|| gpu::fail(9, "the list was not submitted")));
    let index = index.inspect_err(|_| gpu::with(|g| g.binds.drop_made()))?;
    Ok(Sent { index, reads, end })
}

/// The reads of steps that did not run, in order.
fn reads_of(steps: &[Step]) -> Vec<ReadAt> {
    steps
        .iter()
        .filter_map(|s| match s {
            Step::Read { tag, stamp, .. } => Some(ReadAt { tag: *tag, stamp: *stamp, at: 0, len: 0, times: None }),
            _ => None,
        })
        .collect()
}

/// The answers of `reads`: the bytes of the mapped slab, or `status` each.
fn answers(out: &mut Vec<u8>, reads: &[ReadAt], frame: u64, status: u32, bytes: Option<&[u8]>) {
    for r in reads {
        let b = bytes.and_then(|b| b.get(r.at as usize..r.at as usize + r.len as usize));
        let sums = r.times.as_ref().filter(|_| status == 200).map(|t| t.sum(b.unwrap_or(&[])));
        answer(out, r.tag, r.stamp, frame, status, sums.as_deref().or(b).unwrap_or(&[]));
    }
}

/// Map the first `end` bytes of `buf` and have the poll thread fire the callback after `index`;
/// `then` runs on that thread with whether the map worked.
fn map(buf: &wgpu::Buffer, end: u64, device: wgpu::Device, index: wgpu::SubmissionIndex, then: impl FnOnce(bool) + Send + 'static) {
    buf.map_async(wgpu::MapMode::Read, ..end, move |r| then(r.is_ok()));
    let tx = gpu::with(gpu::poller);
    let _ = tx.send(Job { device, index, then: None });
}

/// `f` on the bytes of a mapped buffer, which it then unmaps; None when the map failed.
fn with_mapped<T>(buf: &wgpu::Buffer, end: u64, ok: bool, f: impl FnOnce(Option<&[u8]>) -> T) -> T {
    let range = if ok { buf.get_mapped_range(..end).ok() } else { None };
    let out = f(range.as_deref());
    drop(range);
    if ok {
        buf.unmap();
    }
    out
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
    /// `ui_every_ns` of the spec.
    every_ns: u64,
    frame: u64,
    arrivals: u32,
    last_ns: u64,
    gap_ns: u64,
    /// The last turn said `Idle`, at engine epoch `epoch`.
    idle: bool,
    epoch: u32,
    /// The size of the surface that the last turn got.
    size: (u32, u32),
    /// The last turn set `on_arrival`.
    want: bool,
    /// A redraw of the loop's window is queued (T4).
    queued: bool,
    /// The lists of the next turn's `Frame.Raw`: empty, or the contract word and records
    /// (`raw_lists`).
    reports: Vec<u8>,
    arrived: Vec<u8>,
    mail: Vec<u8>,
    /// The `fixed` words of the last turn: kept for their capacity.
    fixed: Vec<u8>,
    jobs: VecDeque<Waiting>,
    slabs: Vec<Slab>,
    up: Option<wgpu::Buffer>,
    queries: Option<Rc<Queries>>,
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
    let every = spec.spec.ui_every_ns;
    crate::engine::frame_init(&String::from_utf8_lossy(spec.spec.at.as_slice()));
    for label in spec.spec.labels.as_slice() {
        crate::engine::frame_label(&String::from_utf8_lossy(label.as_slice()));
    }
    unsafe { spec.decref(crate::roc::host()) };
    with(|l| (l.present, l.surface, l.every_ns) = (Some(p), name, every));
    p
}

fn running() -> bool {
    crate::tasks::mode() == crate::tasks::Mode::Real && present()
}

/// The surface name of the running loop; None with no `game`.
pub(crate) fn surface() -> Option<String> {
    running().then(|| with(|l| l.surface.clone()))
}

/// The loop wants a next frame: it has a `game` and is not `Idle`, or an update ran or its surface
/// got a new size since it went idle.
pub fn wants_frame() -> bool {
    if HELD.load(Ordering::Relaxed) && STEPS.load(Ordering::Relaxed) == 0 {
        return false;
    }
    running() && (with(|l| !l.idle || l.epoch != crate::engine::epoch()) || has_new_size())
}

/// The surface is laid out in another size than the last turn got.
fn has_new_size() -> bool {
    let (surface, drawn) = with(|l| (l.surface.clone(), l.size));
    !surface.is_empty() && !mutant("game-size-ignored") && gpu::canvas_size(&surface).is_some_and(|size| size != drawn)
}

/// A redraw of the loop's window is queued, so the next vsync turn takes the answers (T4).
pub fn set_queued(queued: bool) {
    with(|l| l.queued = queued);
}

/// `boink ask` (devimpl.rs): the loop stands still, but for `STEPS` turns of 1/60 s. `RAN`: how many of them ran.
pub static HELD: AtomicBool = AtomicBool::new(false);
pub static STEPS: AtomicU32 = AtomicU32::new(0);
pub static RAN: AtomicU32 = AtomicU32::new(0);

/// The loop has run a turn.
pub fn has_run() -> bool {
    with(|l| l.frame > 0)
}

/// One vsync turn, on the main stack.
pub fn vsync() {
    if !wants_frame() {
        return;
    }
    if HELD.load(Ordering::Relaxed) {
        STEPS.fetch_sub(1, Ordering::Relaxed);
        RAN.fetch_add(1, Ordering::Relaxed);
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
    if with(|l| l.present != Some(true)) || HELD.load(Ordering::Relaxed) {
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
    crate::controls::reset();
    drop(SENDS.take());
    drop(with(std::mem::take));
}

fn now_ns() -> u64 {
    ((crate::anim::now() * 1e9) as u64).max(1)
}

/// The time words of a turn at `source` ns, by the rule of platforms/web/www/game.js: the time
/// of the turn, when it is shown, and the time since the last turn. `last` is the time of the last
/// turn and `interval` the gap of the last vsync turn that had one. The time never goes back, or
/// the next gap would count that time twice.
fn tick(last: &mut u64, interval: &mut u64, source: u64, vsync: bool) -> [u64; 3] {
    let now = source.max(*last).max(1);
    let gap = if *last == 0 { 0 } else { now - *last };
    *last = now;
    if vsync && gap > 0 {
        *interval = gap;
    }
    [now, now + if *interval == 0 { FRAME_NS } else { *interval }, gap]
}

/// One turn, `n` 0 a vsync turn, else the n-th arrival turn: `roc_frame`, then its list.
fn turn(n: u32) {
    // The spec host with a tape: no turn while the tape has another record next, or is at its end.
    #[cfg(feature = "spec")]
    let taped = match crate::tape::with(|p| p.turn()) {
        None => None,
        Some(None) => return,
        Some(turn) => turn,
    };
    let source = if HELD.load(Ordering::Relaxed) { with(|l| l.last_ns) + FRAME_NS } else { now_ns() };
    let surface = with(|l| l.surface.clone());
    let (w, h) = if surface.is_empty() { (0, 0) } else { gpu::canvas_size(&surface).unwrap_or((0, 0)) };
    let scale = crate::ui::win(0).map_or(1.0, |v| v.doc.viewport().scale_f64()) as f32;
    let host = crate::roc::host();
    let list = |b: &[u8]| unsafe { RocListWith::<u8, false>::from_slice(b, host) };
    let (ns, raw) = with(|l| {
        l.size = (w, h);
        let [ns, present_ns, gap] = tick(&mut l.last_ns, &mut l.gap_ns, source, n == 0);
        let wide = |v: u64| [v as u32, (v >> 32) as u32];
        let mut words = [0u32; crate::controls::FIXED_WORDS];
        words[..2].copy_from_slice(&[1, crate::controls::FIXED_WORDS as u32]);
        for (k, v) in [l.frame, ns, present_ns, gap].into_iter().enumerate() {
            words[2 + 2 * k..4 + 2 * k].copy_from_slice(&wide(v));
        }
        words[10..14].copy_from_slice(&[w, h, scale.to_bits(), n]);
        crate::controls::put(&mut words, n == 0, &surface, w, h, scale, ns);
        if let Some(m) = crate::media::loaded() {
            words[192..197].copy_from_slice(&m.audio_state(ns));
        }
        #[cfg(feature = "spec")]
        if let Some(t) = &taped {
            words = t.fixed;
            for (list, given) in [&mut l.reports, &mut l.arrived, &mut l.mail].into_iter().zip(&t.lists) {
                list.clone_from(given);
            }
        }
        let mut fixed = std::mem::take(&mut l.fixed);
        fixed.clear();
        put(&mut fixed, &words);
        #[cfg(feature = "spec")]
        if let Some(t) = &taped {
            fixed.truncate(4 * t.words);
        }
        // The spec host's counters: what the turn is given, then the last turn's report.
        // The lists are counted before the report, which only the spec host adds.
        #[cfg(feature = "spec")]
        {
            let given = l.reports.len() + l.arrived.len() + l.mail.len();
            crate::framestats::copied(2, given);
            crate::framestats::copied(3, given);
            // A turn of a tape has only the reports of the tape: one more changes what the game shows.
            let mut unread = l.reports.clone();
            let events = if taped.is_some() { &mut unread } else { &mut l.reports };
            crate::framestats::given(n > 0, &l.arrived, events);
        }
        // Each list is copied once, into its Roc block. The buffers keep their capacity.
        #[cfg_attr(not(feature = "spec"), allow(unused_mut))]
        let mut lists = raw_lists(l);
        #[cfg(feature = "spec")]
        if taped.is_some() {
            lists = [&l.reports, &l.arrived, &l.mail].map(|b| &b[..]);
        }
        let [events, readbacks, mail] = lists;
        let raw = Raw { fixed: list(&fixed), events: list(events), readbacks: list(readbacks), mail: list(mail) };
        l.fixed = fixed;
        l.reports.clear();
        if !mutant("game-answers-twice") {
            l.arrived.clear();
        }
        l.mail.clear();
        (ns, raw)
    });
    #[cfg(feature = "spec")]
    crate::framestats::starts();
    #[cfg(feature = "spec")]
    let counts = [crate::roc::ALLOC_CALLS.load(Ordering::Relaxed), crate::roc::ALLOC_BYTES.load(Ordering::Relaxed)];
    // The step changes the model in place: the engine gives its only reference.
    let model = crate::engine::frame_model_take();
    #[cfg(feature = "spec")]
    let called = Instant::now();
    let r = unsafe { roc_frame(model, raw) };
    #[cfg(feature = "spec")]
    crate::framestats::timed(called.elapsed().as_nanos() as u64);
    crate::engine::frame_model_put(r.model);
    let out = r.out;
    #[cfg(feature = "spec")]
    {
        let c = &out.commands;
        // The reference count of an allocation is in the word before its data.
        let holders = if c.length == 0 || c.is_seamless_slice() { 0 } else { unsafe { *(c.elements as *const isize).sub(1) } };
        let calls = crate::roc::ALLOC_CALLS.load(Ordering::Relaxed) - counts[0];
        let bytes = crate::roc::ALLOC_BYTES.load(Ordering::Relaxed) - counts[1];
        crate::framestats::done(calls, bytes, c.length, c.elements as usize, c.capacity_or_alloc_ptr, holders);
    }
    let arrival = n > 0;
    let idle = out.run == ContinueOrIdleOrWake::Idle;
    // A tape says which kind each turn was, and holds no update that would wake an idle loop.
    #[cfg(feature = "spec")]
    let arrival = taped.as_ref().map_or(arrival, |t| t.arrival);
    // A replay takes the time of the tape, so a refresh wakes the tasks after the same turn.
    #[cfg(feature = "spec")]
    let ns = taped.as_ref().map_or(ns, |t| u64::from(t.fixed[4]) | u64::from(t.fixed[5]) << 32);
    #[cfg(feature = "spec")]
    let sleeps = idle && taped.is_none();
    #[cfg(not(feature = "spec"))]
    let sleeps = idle;
    let frame = with(|l| {
        l.idle = sleeps;
        l.want = out.on_arrival;
        l.frame
    });
    // The list is borrowed for the replay (nothing there calls Roc), then released.
    let commands = out.commands.as_slice();
    #[cfg(feature = "spec")]
    if let Some(t) = &taped {
        crate::tape::check(commands, t.hash);
    }
    if commands.len() > 4 {
        #[cfg(feature = "spec")]
        crate::framestats::copied(0, commands.len());
        // The spec host's mutant `game-list-copied` replays a copy, as a host that kept one would.
        let kept: Vec<u8>;
        let commands = if mutant("game-list-copied") {
            kept = commands.to_vec();
            #[cfg(feature = "spec")]
            crate::framestats::copied(1, kept.len());
            &kept[..]
        } else {
            commands
        };
        replay(commands, frame, arrival);
    }
    let listed = commands.len() as u64;
    unsafe { out.commands.decref(host) };
    // Uploads share their budget with the command list of the frame.
    if let Some(m) = crate::media::loaded().filter(|_| n == 0) {
        m.frame(listed);
    }
    refresh(out.changed, ns, idle || (out.run == ContinueOrIdleOrWake::Wake && !mutant("game-wake-late")));
    crate::controls::run_moves();
    // After the refresh: its epoch is not a write that wakes an idle loop.
    with(|l| l.epoch = crate::engine::epoch());
}

/// The `events`, `readbacks` and `mail` of `Frame.Raw`, each with the contract word, also
/// with no record, as on the other hosts: core's `Arrivals.answer` appends to it.
fn raw_lists(l: &Loop) -> [&[u8]; 3] {
    const NO_RECORDS: [u8; 4] = 1u32.to_le_bytes();
    [&l.reports, &l.arrived, &l.mail].map(|b| if b.is_empty() { &NO_RECORDS[..] } else { &b[..] })
}

/// Show what the turn wrote (design 4.5): the engine calls the holes of the labels that are set.
fn refresh(changed: u64, ns: u64, at_once: bool) {
    let every = with(|l| l.every_ns);
    if mutant("game-no-refresh") || !crate::engine::frame_write(changed, ns, every, at_once) {
        return;
    }
    #[cfg(feature = "spec")]
    crate::framestats::refreshed();
    crate::view::flush();
    crate::tasks::after_dispatch();
    crate::view::flush();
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
            0x0101..=0x010c | 0x0201..=0x0209 | 0x0402 => gpu = true,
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
        Event::Behind { port, depth } => {
            contract(&mut l.reports);
            put(&mut l.reports, &[0x8007 | 3 << 16, port, depth]);
        }
    });
}

/// `Frame.tell!` of core: a text of the page is mail of the next turn, and wakes an idle loop.
pub fn tell_game(text: &[u8]) {
    const PAGE_PORT: u32 = 0x8000_0003;
    if !present() || mutant("tell-dropped") {
        return;
    }
    with(|l| {
        answer(&mut l.mail, PAGE_PORT, 0, l.frame, 200, text);
        l.idle = false;
    });
}

/// Replay the list of a turn.
fn replay(list: &[u8], frame: u64, arrival: bool) {
    let (posts, gpu_work) = route(list, arrival);
    for (port, stamp, bytes) in posts {
        // A host service: the mixer and the devices. Others give no mail.
        if port >= 0x8000_0000 && !mutant("game-host-post-mail") {
            match (port, crate::media::loaded()) {
                (0x8000_0001, Some(m)) => m.tell(156, u64::from(port), bytes),
                (0x8000_0002, _) => crate::controls::post(bytes),
                _ => {}
            }
            continue;
        }
        // The bytes of a post are copied for its service.
        #[cfg(feature = "spec")]
        crate::framestats::copied(1, bytes.len());
        if !mutant("service-no-post") && !crate::jobs::post(port, stamp, frame, bytes) {
            service_event(crate::jobs::Event::Mail { port, stamp, frame, status: 12, data: &[] });
        }
    }
    if gpu_work {
        run(list, frame, arrival);
    }
}

/// What the `TimeSections` of `plan` need. None for a list with none.
fn timing(kept: &mut Option<Rc<Queries>>, d: &wgpu::Device, q: &wgpu::Queue, plan: &Plan) -> Option<Timing> {
    (!plan.asked.is_empty()).then(|| Timing {
        queries: queries(kept, d, plan.timed),
        passes: Vec::new(),
        sections: plan.sections,
        period: q.get_timestamp_period(),
        asked: plan.asked.clone(),
    })
}

/// The GPU records of the list of a turn.
fn run(list: &[u8], frame: u64, arrival: bool) {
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
    gpu::sync_targets();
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
    // R13: two submissions when a read comes before the first render pass.
    let split = plan.split;
    let parts = match split {
        Some(at) => vec![&plan.steps[..=at], &plan.steps[at + 1..]],
        None => vec![&plan.steps[..]],
    };
    let mapped = with(|l| {
        for t in &plan.reports {
            report(&mut l.reports, 0x8002, &[], t);
        }
        let frame = if mutant("game-frame-after") { frame + 1 } else { frame };
        let mut pending = Vec::new();
        gpu::with(|g| g.binds.next_list());
        let mut timing = timing(&mut l.queries, &d, &q, &plan);
        let last = parts.len() - 1;
        for (k, steps) in parts.into_iter().enumerate() {
            let asked: &[(u32, u64)] = if k == last { &plan.asked } else { &[] };
            let reads = steps.iter().filter(|s| matches!(s, Step::Read { .. })).count() + asked.len();
            let slab = if reads > 0 { slab_for(l, &d, plan.read_bytes + 8 * READ_RECORDS as u64 + 16 * u64::from(plan.timed)) } else { None };
            let buf = slab.map(|i| l.slabs[i].buf.clone().expect("made"));
            let times = timing.as_mut().map(|t| (t, k == last));
            let sent = encode(&d, &q, steps, &plan.keys, plan.upload, &mut l.up, buf.as_ref(), None, times, gpu::FRAME_SCOPES);
            let state = Arc::new(AtomicU8::new(1));
            let mut job = Waiting { frame, reads: Vec::new(), slab: None, status: 200, state: state.clone() };
            match sent {
                Ok(s) => {
                    job.reads = s.reads;
                    match (slab, buf) {
                        (Some(i), Some(buf)) if s.end > 0 => {
                            state.store(0, Ordering::SeqCst);
                            job.slab = Some((i, s.end));
                            pending.push((buf, s.end, s.index, state));
                        }
                        (Some(i), _) => l.slabs[i].busy = false,
                        (None, _) => job.status = if reads > 0 { 12 } else { 200 },
                    }
                }
                Err(r) => {
                    if let Some(i) = slab {
                        l.slabs[i].busy = false;
                    }
                    report(&mut l.reports, 0x8001, &[NO_INDEX], &String::from_utf8_lossy(&r.text));
                    let asked = asked.iter().map(|&(tag, stamp)| ReadAt { tag, stamp, at: 0, len: 0, times: None });
                    (job.reads, job.status) = (reads_of(steps).into_iter().chain(asked).collect(), 9);
                }
            }
            l.jobs.push_back(job);
        }
        pending
    });
    for (buf, end, index, state) in mapped {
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
            redraw(k);
        }
    }
    flush();
}

fn redraw(k: usize) {
    if let Some(v) = crate::ui::win(k) {
        use blitz_traits::shell::ShellProvider;
        v.shell.request_redraw();
    }
}

/// The reads of a list that does not run, in order.
fn unread(list: &[u8]) -> Vec<ReadAt> {
    let (mut reads, mut times) = (Vec::new(), Vec::new());
    for r in Records::new(list).into_iter().flatten() {
        let Ok(r) = r else { break };
        if (r.op == 0x0208 || r.op == 0x0402) && !mutant("game-unrun-dropped") {
            match decode(&r, false) {
                Ok(Cmd::Read { tag, stamp, .. }) => reads.push(ReadAt { tag, stamp, at: 0, len: 0, times: None }),
                Ok(Cmd::Times { tag, stamp }) => times.push(ReadAt { tag, stamp, at: 0, len: 0, times: None }),
                _ => {}
            }
        }
    }
    // The times are after the reads, as in a list that ran.
    reads.append(&mut times);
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
            match j.slab {
                Some((i, end)) => {
                    let ok = j.state.load(Ordering::SeqCst) == 1;
                    let arrived = &mut l.arrived;
                    if let Some(buf) = &l.slabs[i].buf {
                        with_mapped(buf, end, ok, |bytes| answers(arrived, &j.reads, j.frame, if bytes.is_none() { 11 } else { j.status }, bytes));
                    }
                    l.slabs[i].busy = false;
                }
                None => answers(&mut l.arrived, &j.reads, j.frame, j.status, None),
            }
        }
    });
}

// ---------------------------------------------------------------- the task kinds

/// Kind 137: the limits of the device, one `NAME VALUE` a line.
fn limits_text(l: &wgpu::Limits, features: wgpu::Features) -> String {
    use wgpu::Features as F;
    let has = |f| u64::from(features.contains(f));
    let align = if mutant("game-limits-align") { 128 } else { WINDOW_ALIGN };
    let lines: [(&str, u64); 16] = [
        ("storage_buffers", u64::from(l.max_storage_buffers_per_shader_stage)),
        ("storage_binding", l.max_storage_buffer_binding_size),
        ("buffer", l.max_buffer_size),
        ("storage_offset", align),
        ("workgroups", u64::from(l.max_compute_workgroups_per_dimension)),
        ("invocations", u64::from(l.max_compute_invocations_per_workgroup)),
        ("workgroup_bytes", u64::from(l.max_compute_workgroup_storage_size)),
        ("readback_bytes", READ_BYTES),
        ("readback_records", READ_RECORDS as u64),
        ("indirect", u64::from(!mutant("game-limits-no-indirect"))),
        ("timestamps", has(F::TIMESTAMP_QUERY)),
        ("bc", has(F::TEXTURE_COMPRESSION_BC)),
        ("astc", has(F::TEXTURE_COMPRESSION_ASTC)),
        ("rg11b10", has(F::RG11B10UFLOAT_RENDERABLE)),
        ("texture_2d", u64::from(l.max_texture_dimension_2d)),
        ("layers", u64::from(l.max_texture_array_layers)),
    ];
    lines.map(|(n, v)| format!("{n} {v}")).join("\n")
}

// ---------------------------------------------------------------- the task's lists

/// How a task's list ended: `ns` from the later of its submit and the end of the list before
/// it (the clock's time), `ok` false when the wait or the mapping failed. Filled by the map's
/// callback or by the poll thread.
#[derive(Default)]
struct End {
    done: Option<(u64, bool)>,
    waker: Option<(Waiter, Queue)>,
}

type EndCell = Arc<Mutex<End>>;

/// A task's list: submitted, or failed in the GPU library (`error`).
struct List {
    reads: Vec<ReadAt>,
    /// The mapping buffer of the reads and the bytes of it used.
    slab: Option<wgpu::Buffer>,
    end: u64,
    /// The last `TIMES` bytes are the list's timestamps, of this many ns a tick.
    period: Option<f32>,
    error: Option<(u16, String)>,
    cell: EndCell,
}

/// A list of `send!` that nobody has waited for.
struct Ticket {
    n: u64,
    task: u64,
    scope: u64,
    list: List,
}

#[derive(Default)]
struct Sends {
    /// The last ticket.
    n: u64,
    /// In the order of their sends.
    tickets: Vec<Ticket>,
    /// The scopes that drop their tickets at their end.
    scopes: HashSet<u64>,
}

thread_local! {
    static SENDS: RefCell<Sends> = RefCell::new(Sends::default());
}

/// The most ended lists a task keeps.
const ENDED_LISTS: usize = 64;

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

impl List {
    fn ended(&self) -> bool {
        lock(&self.cell).done.is_some()
    }
}

/// Spec host only (`host gpu-hold`): while held, the lists that ended are not told to their
/// tasks, as on a GPU that has not finished them.
#[cfg(feature = "spec")]
static ENDS_HELD: Mutex<Option<Vec<(EndCell, Instant, bool)>>> = Mutex::new(None);

/// `host gpu-hold` (true) and `host gpu-release`: the release tells the held lists, in order.
#[cfg(feature = "spec")]
pub(crate) fn hold(on: bool) {
    let mut held = lock(&ENDS_HELD);
    if on {
        held.get_or_insert_with(Vec::new);
    } else {
        held.take().into_iter().flatten().for_each(|(cell, sent, ok)| tell(&cell, sent, ok));
    }
}

/// The list of `cell`, submitted at `sent`, has ended.
fn finish(cell: &EndCell, sent: Instant, ok: bool) {
    #[cfg(feature = "spec")]
    if let Some(held) = lock(&ENDS_HELD).as_mut() {
        held.push((cell.clone(), sent, ok));
        return;
    }
    tell(cell, sent, ok);
}

/// Note the time of the list of `cell` and wake its waiter.
fn tell(cell: &Mutex<End>, sent: Instant, ok: bool) {
    static LAST: Mutex<Option<Instant>> = Mutex::new(None);
    let now = Instant::now();
    let from = lock(&LAST).replace(now).map_or(sent, |last| last.max(sent));
    let ns = now.saturating_duration_since(from).as_nanos() as u64;
    let waker = {
        let mut end = lock(cell);
        end.done = Some((ns, ok));
        end.waker.take()
    };
    if let Some((w, q)) = waker {
        q.push(Completion::new(w, 200, 0, Vec::new(), Vec::new()));
    }
}

/// Wait until the list of `cell` has ended; None when canceled.
fn ended(cell: &EndCell, io: &mut dyn gpu::TaskIo) -> Option<(u64, bool)> {
    let done = lock(cell).done;
    if done.is_some() {
        return done;
    }
    io.wait(&mut |w, q| {
        let mut end = lock(cell);
        match end.done {
            Some(_) => q.push(Completion::new(w, 200, 0, Vec::new(), Vec::new())),
            None => end.waker = Some((w, q)),
        }
    })?;
    lock(cell).done
}

/// Check, encode and submit a task's list, on the main stack. An error of the check is the
/// reply; an error of the GPU library is the list's. `timed`: a sent list, whose GPU time the
/// wait gives where the device has timestamps.
fn submit(body: &[u8], timed: bool) -> Result<List, Reply> {
    let (d, q) = device()?;
    let limits = d.limits();
    gpu::sync_targets();
    let plan = gpu::with(|g| check(g, &limits, body, false)).map_err(|b| gpu::fail(b.status, format!("command {}: {}", b.at, b.why)))?;
    if let Some(why) = plan.reports.first() {
        return Err(gpu::fail(9, why.clone()));
    }
    // A task's own buffer, not one of the ring: the task waits for it.
    let timer = if timed { Timer::new(&d) } else { None };
    let slab = (plan.reads > 0 || !plan.asked.is_empty() || timer.is_some()).then(|| {
        let size = pow2(plan.read_bytes + 8 * READ_RECORDS as u64 + 16 * u64::from(plan.timed) + TIMES);
        d.create_buffer(&wgpu::BufferDescriptor { label: Some("boink task read"), size, usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false })
    });
    let cell = EndCell::default();
    let sent = Instant::now();
    // A task's list sends no `Post`.
    gpu::with(|g| g.binds.next_list());
    let submitted = with(|l| {
        let mut timing = timing(&mut l.queries, &d, &q, &plan);
        encode(&d, &q, &plan.steps, &plan.keys, plan.upload, &mut l.up, slab.as_ref(), timer.as_ref(), timing.as_mut().map(|t| (t, true)), true)
    });
    match submitted {
        Ok(Sent { index, reads, mut end }) => {
            let period = timer.map(|_| q.get_timestamp_period());
            end += period.map_or(0, |_| TIMES);
            plan.surfaces.iter().for_each(|k| redraw(*k));
            let done = cell.clone();
            match &slab {
                Some(buf) if end > 0 => map(buf, end, d, index, move |ok| finish(&done, sent, ok)),
                _ => {
                    let tx = gpu::with(gpu::poller);
                    let _ = tx.send(Job { device: d, index, then: Some(Box::new(move |ok| finish(&done, sent, ok))) });
                }
            }
            Ok(List { reads, slab, end, period, error: None, cell })
        }
        Err(r) => {
            lock(&cell).done = Some((0, true));
            let why = format!("command {NO_INDEX}: {}", String::from_utf8_lossy(&r.text));
            let error = (!mutant("game-send-error-dropped")).then_some((r.status, why));
            Ok(List { reads: Vec::new(), slab, end: 0, period: None, error, cell })
        }
    }
}

/// The answer of an ended list, on the main stack.
fn answer_of(list: List, ok: bool, text: String) -> Reply {
    let List { reads, slab, end, period, error, .. } = list;
    // The reads' records and the list's GPU time, taken from the mapped bytes.
    let mut records = Vec::new();
    contract(&mut records);
    let stamped = match slab.as_ref().filter(|_| end > 0) {
        Some(buf) => with_mapped(buf, end, ok, |bytes| {
            answers(&mut records, &reads, 0, if ok && bytes.is_some() { 200 } else { 11 }, bytes);
            period.and_then(|p| gpu_ns(bytes?.get((end - TIMES) as usize..)?, p))
        }),
        None => {
            answers(&mut records, &reads, 0, if ok { 200 } else { 11 }, None);
            None
        }
    };
    drop(slab);
    // A lost device first: no error of the list says more.
    if let Err(r) = device() {
        return r;
    }
    if let Some((status, why)) = error {
        return gpu::fail(status, why);
    }
    // The GPU's own time, where the list was timed; else `text`, the clock's.
    let text = match stamped {
        Some(ns) if !text.is_empty() => format!("{ns}\t1"),
        _ => text,
    };
    Reply { status: 200, num: 0, text: text.into_bytes(), body: records }
}

/// Forget a list that nobody will wait for: its error is still told. From any stack.
fn discard(list: List) {
    if let Some((_, why)) = list.error {
        if !mutant("game-send-silent") {
            eprintln!("boink: Gpu list not waited for: {}", why.replace('\n', " "));
            // The spec's `host expect log`: the text is the GPU library's, so not in it.
            #[cfg(feature = "spec")]
            crate::links::testing::REPORTS.with_borrow_mut(|r| r.push("boink: Gpu list not waited for".into()));
        }
    }
    if let Some(buf) = list.slab {
        gpu::bury(buf);
    }
}

/// Past `ENDED_LISTS` ended lists of `task`, the oldest one with no read goes.
fn prune(task: u64) {
    while !mutant("game-sent-all-kept") {
        let gone = SENDS.with_borrow_mut(|s| {
            let ended = |t: &Ticket| t.task == task && t.list.ended();
            if s.tickets.iter().filter(|t| ended(t)).count() <= ENDED_LISTS {
                return None;
            }
            let k = s.tickets.iter().position(|t| ended(t) && (t.list.reads.is_empty() || mutant("game-sent-drops-read")))?;
            Some(s.tickets.remove(k).list)
        });
        let Some(list) = gone else { return };
        discard(list);
    }
}

/// A scope ended: its tickets go.
pub(crate) fn end_scope(scope: u64) {
    if mutant("game-ticket-kept") {
        return;
    }
    let gone: Vec<Ticket> = SENDS.with_borrow_mut(|s| {
        s.scopes.remove(&scope);
        let (gone, kept) = std::mem::take(&mut s.tickets).into_iter().partition(|t| t.scope == scope);
        s.tickets = kept;
        gone
    });
    gone.into_iter().for_each(|t| discard(t.list));
}

/// Kinds 136 to 138 from a task, the device open (`gpu_compute::call`). 136 with `num` 0 is
/// `submit!`, with `num` 1 to 4 (`ahead`) `send!`; 138 waits for the ticket `num`.
pub fn task(kind: u32, num: u64, body: &[u8], io: &mut dyn gpu::TaskIo) -> Reply {
    if kind == 137 {
        return gpu::on_main(|| match device() {
            Ok((d, _)) => gpu::done(0, limits_text(&d.limits(), d.features())),
            Err(r) => r,
        });
    }
    // A canceled task sends nothing.
    if io.canceled() {
        return gpu::canceled();
    }
    let (task, scope) = io.scope();
    if kind == 138 {
        prune(task);
        let found = SENDS.with_borrow_mut(|s| {
            let k = s.tickets.iter().position(|t| t.task == task && (t.n == num || mutant("game-wait-oldest")))?;
            Some(s.tickets.remove(k).list)
        });
        let Some(list) = found else { return gpu::fail(9, format!("stale or wrong ticket {num}")) };
        let end = ended(&list.cell, io);
        return gpu::on_main(|| match end {
            Some((ns, ok)) => answer_of(list, ok, format!("{ns}\t0")),
            None => {
                list.slab.into_iter().for_each(gpu::bury);
                gpu::canceled()
            }
        });
    }
    // `send!` waits for its place before the check: for the oldest of `num` unfinished lists.
    let early = mutant("game-send-before-place").then(|| gpu::on_main(|| submit(body, true)));
    while num > 0 && !mutant("game-ahead-ignored") {
        let oldest = SENDS.with_borrow(|s| {
            let mut open = s.tickets.iter().filter(|t| (t.task == task || mutant("game-ahead-per-app")) && !t.list.ended());
            let first = open.next()?;
            (1 + open.count() as u64 >= num).then(|| first.list.cell.clone())
        });
        let Some(cell) = oldest else { break };
        if ended(&cell, io).is_none() {
            if mutant("game-cancel-sends") {
                break;
            }
            return gpu::canceled();
        }
    }
    let list = match early.unwrap_or_else(|| gpu::on_main(|| submit(body, num > 0))) {
        Ok(list) => list,
        Err(r) => return r,
    };
    if num == 0 {
        let end = if mutant("game-submit-no-wait") { Some((0, true)) } else { ended(&list.cell, io) };
        return gpu::on_main(|| match end {
            Some((_, ok)) => answer_of(list, ok, String::new()),
            None => {
                list.slab.into_iter().for_each(gpu::bury);
                gpu::canceled()
            }
        });
    }
    let (n, first) = SENDS.with_borrow_mut(|s| {
        s.n += 1;
        s.tickets.push(Ticket { n: s.n, task, scope, list });
        (s.n, s.scopes.insert(scope))
    });
    if first {
        io.own(gpu::SENT | scope);
    }
    prune(task);
    gpu::done(n, "")
}

#[cfg(test)]
mod tests {
    /// The data lines of a shared vector of tests/unit, as fields.
    fn vector(text: &'static str) -> impl Iterator<Item = Vec<&'static str>> {
        text.lines().filter(|l| !l.is_empty() && !l.starts_with('#')).map(|l| l.split('\t').collect())
    }

    #[test]
    fn the_times_of_turns_are_those_of_the_shared_vector() {
        let (mut last, mut interval, mut turns) = (0, 0, 0);
        for f in vector(include_str!("../../../../tests/unit/frame_time.txt")) {
            if f[0] == "start" {
                (last, interval) = (0, 0);
                continue;
            }
            let n = |i: usize| f[i].parse::<u64>().unwrap();
            assert_eq!(super::tick(&mut last, &mut interval, n(1), f[0] == "vsync"), [n(4), n(5), n(6)], "{f:?}");
            turns += 1;
        }
        assert!(turns > 40);
    }

    #[test]
    fn the_routes_of_lists_are_those_of_the_shared_vector() {
        let mut cases = 0;
        for f in vector(include_str!("../../../../tests/unit/frame_route.txt")) {
            let list: Vec<u8> = f[4].split(' ').flat_map(|w| u32::from_str_radix(w, 16).unwrap().to_le_bytes()).collect();
            let (posts, gpu) = super::route(&list, f[1] == "arrival");
            let posts: Vec<String> = posts
                .iter()
                .map(|&(port, stamp, bytes)| {
                    let stamp = if port >= 0x8000_0000 { "-".into() } else { stamp.to_string() };
                    format!("{port:x}:{stamp}:{}", bytes.iter().map(|b| format!("{b:02x}")).collect::<String>())
                })
                .collect();
            assert_eq!((if posts.is_empty() { "-".into() } else { posts.join(" ") }, gpu), (f[3].to_string(), f[2] == "gpu"), "{f:?}");
            cases += 1;
        }
        assert!(cases > 20);
    }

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
    fn each_op_takes_its_words_and_a_begin_pass_depends_on_the_turn() {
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
        assert_eq!(d(0x0101, &[7, 8, 3, 0, 0, 0, 0x3f80_0000, 9, 0x3f80_0000], false).unwrap(), "BeginPass { color: 7, resolve: 8, flags: 3, clear: [0.0, 0.0, 0.0, 1.0], depth: 9, depth_clear: 1.0 }");
        assert_eq!(d(0x0101, &[7, 0, 0, 0, 0, 0, 0, 0], false).unwrap_err().1, 9);
        assert_eq!(d(0x0402, &[5, 2, 1], false).unwrap(), "Times { tag: 5, stamp: 4294967298 }");
        assert!(d(0x0402, &[5, 2], false).is_err());
        assert_eq!(d(0x0101, &[], false).unwrap_err().1, 9);
        assert_eq!(d(0x0101, &[], true).unwrap_err().1, 9);
        assert!(d(0x0102, &[], true).is_ok());
        assert_eq!(d(0x0104, &[1, 8, 2, 256, 512], false).unwrap(), "Group { index: 1, group: 8, offsets: [0, 1, 0, 0, 0, 2, 0, 0] }");
        assert!(d(0x0104, &[1, 8, 2, 256], false).is_err());
        assert_eq!(d(0x0108, &[6, 2, 1, u32::MAX, 3], false).unwrap(), "DrawIndexed { indices: 6, instances: 2, first: 1, base: -1, first_instance: 3 }");
        assert_eq!(d(0x0202, &[4, 1, 1, 1, 1, 4, 5, 2, 3, 0x04030201, 5], false).unwrap(), "WriteTexture { texture: 4, at: [1, 1, 1, 1], bytes_per_row: 4, level: 2, layer: 3, data: [1, 2, 3, 4, 5] }");
        assert_eq!(d(0x010b, &[7, 4, 1], false).unwrap(), "DrawIndirect { args: 7, offset: 4294967300, indexed: false }");
        assert_eq!(d(0x010c, &[7, 20, 0], false).unwrap(), "DrawIndirect { args: 7, offset: 20, indexed: true }");
        assert!(d(0x010b, &[7, 4], false).is_err());
        assert!(d(0x0209, &[3, 7, 16, 0, 1, 9, 256, 0, 4, 0], false).unwrap().contains("indirect: Some((7, 16))"));
        assert!(d(0x0209, &[3, 7, 16, 0, 1], false).is_err());
        assert_eq!(d(0x010d, &[], false).unwrap_err().1, 3);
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
        assert_eq!(l, bytes(&[1, 10, 5, 2, 1, 3, 0, 200, 5, 0x04030201, 5, 8, 6, 8, 0, 9, 0, 12, 0]));
        let mut r = Vec::new();
        report(&mut r, 0x8001, &[3], "read!");
        report(&mut r, 0x8004, &[], "a");
        assert_eq!(r, bytes(&[1, 0x0005_8001, 3, 5, 0x64616572, 0x21, 0x0003_8004, 1, 0x61]));
    }

    #[test]
    fn empty_raw_lists_keep_the_contract_word() {
        let mut l = Loop::default();
        assert_eq!(raw_lists(&l), [&bytes(&[1])[..]; 3]);
        answer(&mut l.mail, 5, 9, 0, 200, &[]);
        let [events, readbacks, mail] = raw_lists(&l);
        assert_eq!((events, readbacks), (&bytes(&[1])[..], &bytes(&[1])[..]));
        assert_eq!(mail, bytes(&[1, 8, 5, 9, 0, 0, 0, 200, 0]));
    }

    #[test]
    fn times_are_the_sums_of_the_passes_of_each_section() {
        let t = Times { passes: vec![0, 2, 0], sections: 3, period: 2.0 };
        let pairs: Vec<u8> = [10u64, 15, 20, 21, 30, 40].iter().flat_map(|n| n.to_le_bytes()).collect();
        let sums: Vec<u8> = [30u64, 0, 2].iter().flat_map(|n| n.to_le_bytes()).collect();
        assert_eq!(t.sum(&pairs), sums);
        assert_eq!(t.sum(&[]), vec![0; 24]);
    }

    #[test]
    fn a_list_that_did_not_run_answers_each_read() {
        let list = bytes(&[1, 0x0008_0208, 7, 0, 0, 4, 5, 9, 0, 0x0002_0401, 0]);
        let mut out = Vec::new();
        answers(&mut out, &unread(&list), 2, 11, None);
        assert_eq!(out, bytes(&[1, 8, 5, 9, 0, 2, 0, 11, 0]));
    }

    // ------------------------------------------------------------ on a GPU device

    /// A kind of a task with no scheduler (`gpu_compute::test_kind`).
    fn kind(kind: u32, num: u64, text: &str, body: &[u8]) -> Reply {
        gpu::test_kind(kind, num, text, body)
    }

    fn made(k: u32, num: u64, text: &str, body: &[u8]) -> u32 {
        let r = kind(k, num, text, body);
        assert_eq!(r.status, 200, "kind {k}: {}", String::from_utf8_lossy(&r.text));
        r.num as u32
    }

    fn record(op: u16, args: &[u32]) -> Vec<u32> {
        let mut r = vec![u32::from(op) | (args.len() as u32 + 1) << 16];
        r.extend_from_slice(args);
        r
    }

    fn list(records: &[Vec<u32>]) -> Vec<u8> {
        let mut words = vec![1];
        records.iter().for_each(|r| words.extend_from_slice(r));
        bytes(&words)
    }

    fn counts() -> (u64, u64) {
        let c = gpu::with(|g| g.binds.last_list());
        (c.bind_groups_made, c.dispatches)
    }

    /// Replay `list` as a vsync turn does; the reports it made.
    fn frame(list: &[u8]) -> Vec<u8> {
        run(list, 1, false);
        with(|l| std::mem::take(&mut l.reports))
    }

    /// The answers of the lists so far, waiting for their maps.
    fn arrived() -> Vec<u8> {
        for _ in 0..2000 {
            flush();
            if with(|l| l.jobs.is_empty()) {
                return with(|l| std::mem::take(&mut l.arrived));
            }
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
        panic!("the reads did not arrive");
    }

    const KERNEL: &str = "@group(0) @binding(0) var<storage, read_write> a: array<u32>;\n\
        @group(0) @binding(1) var t: texture_storage_2d<rgba8unorm, write>;\n\
        @compute @workgroup_size(1) fn main(@builtin(global_invocation_id) i: vec3u) {\n\
        a[i.x] = a[i.x] + 1u; textureStore(t, vec2u(0u), vec4f(1.0));\n}\n";

    /// Needs a GPU adapter (a software one does); with none the test says so and passes.
    #[test]
    fn an_identical_second_frame_makes_no_bind_group_and_no_view() {
        let ready = gpu::with(|g| matches!(gpu::open(g), Open::Ready));
        if !ready {
            eprintln!("skipped: no GPU adapter");
            return;
        }
        let pipeline = made(121, 1, KERNEL, b"main\n1\n0 rw 4\n1 s 0");
        let buffer = made(123, 16, "1\tapp", &[]);
        let texture = made(131, (4 << 32) | 4, "Rgba8\t2\t1\tapp\tD2\t1\t1\t1\t0", &[]);
        let target = made(131, (4 << 32) | 4, "Rgba8\t4\t1\tapp\tD2\t1\t1\t1\t0", &[]);
        let dispatch = record(0x0203, &[pipeline, 4, 2, buffer, texture]);
        let pass = [record(0x0101, &[target, 0, 0, 0, 0, 0, 0, 0, 0]), record(0x0102, &[])];
        let two = list(&[dispatch.clone(), dispatch.clone(), pass[0].clone(), pass[1].clone()]);

        assert_eq!(frame(&two), Vec::<u8>::new());
        assert_eq!(counts(), (1, 2));
        let held = gpu::with(|g| g.binds.len());
        assert_eq!(held, (1, 2), "one bind group; the views of the texture and the target");
        assert_eq!(gpu::with(|g| g.binds.cached_groups()), 1);
        assert_eq!(frame(&two), Vec::<u8>::new());
        assert_eq!(counts(), (0, 2));
        assert_eq!(gpu::with(|g| g.binds.len()), held);

        // A write of 5 bytes (padded), then the words are read back: the kernel ran 4 times
        // before, and runs once more over the written words.
        let write = record(0x0201, &[buffer, 0, 0, 5, 0x0403_0201, 9]);
        let read = record(0x0208, &[buffer, 0, 0, 16, 7, 0, 0]);
        assert_eq!(frame(&list(&[write, dispatch.clone(), read])), Vec::<u8>::new());
        assert_eq!(counts(), (0, 1));
        let got = arrived();
        assert_eq!(got[got.len() - 16..], bytes(&[0x0403_0202, 10, 5, 5])[..]);

        // A list that the GPU library refuses (the scissor is past the target) reports it,
        // and the bind group it made goes.
        let small = made(123, 16, "1\tapp", &[]);
        let bad = [pass[0].clone(), record(0x010a, &[0, 0, 64, 64]), pass[1].clone()];
        let failing = list(&[record(0x0203, &[pipeline, 4, 2, small, texture]), bad[0].clone(), bad[1].clone(), bad[2].clone()]);
        let reports = frame(&failing);
        assert_eq!(Words(&reports).at(1) & 0xffff, 0x8001);
        assert_eq!(Words(&reports).at(2), NO_INDEX);
        assert_eq!(counts(), (1, 1));
        assert_eq!(gpu::with(|g| g.binds.len().0), 1, "only the first bind group stays");

        // A freed buffer takes its bind group: the next list on a new one makes one.
        assert_eq!(kind(127, u64::from(buffer), "", &[]).status, 200);
        assert_eq!(gpu::with(|g| g.binds.len().0), 0);
        assert_eq!(frame(&list(&[record(0x0203, &[pipeline, 4, 2, small, texture])])), Vec::<u8>::new());
        assert_eq!(counts(), (1, 1));
        assert_eq!(gpu::with(|g| g.binds.total().bind_groups_made), 3);

        drop(with(std::mem::take));
        gpu::shutdown();
    }
}
