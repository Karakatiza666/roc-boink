//! The Rust side of the engine boundary (docs/gpu/blitz-design.md 2.3, 2.4): the C
//! surface of `libboink_engine.a` (`platforms/blitz/engine/engine.zig`), safe
//! wrappers, the op reader, and the host's exports `boink_host_on_free` and
//! `boink_host_log` (`boink_host_fatal` is in `roc`).
//!
//! Rules: mutating entries run on the main stack and never reentrantly (the Zig side
//! checks); the op buffer is read only between an engine call and `clear_ops`, and
//! everything kept is copied (`OwnedOp`).

use crate::roc;
use crate::roc_platform_abi::{
    KeepLoadForHostResultTag, KeepSaveForHostResultTag, RocBox, RocErasedCallable, RocHost, RocListWith, RocStr, Template, incref_box, roc_drop_model,
    roc_inspect, roc_keep_load, roc_keep_save,
};
use std::fmt;

#[allow(dead_code)]
unsafe extern "C" {
    fn boink_engine_init(roc_host: *mut RocHost, flags: u32);
    fn boink_engine_start(flags_ptr: *const u8, flags_len: usize);
    fn boink_engine_dispatch(block: u64, handler: u32, data_ptr: *const u8, data_len: usize) -> u32;
    fn boink_engine_fire(block: u64, sub: u32, data_ptr: *const u8, data_len: usize) -> u32;
    fn boink_engine_left(block: u64) -> u32;
    fn boink_engine_write_compute(block: u64, f: RocErasedCallable, out: *mut RocBox) -> bool;
    fn boink_engine_write_commit(block: u64, out: RocBox, writes: u64) -> bool;
    fn boink_engine_defer_apply(block: u64, f: RocErasedCallable, writes: u64) -> bool;
    fn boink_engine_act_writes() -> u64;
    fn boink_engine_writer_set(writes: u64, tag: u32) -> u64;
    fn boink_engine_model(block: u64) -> RocBox;
    fn boink_engine_frame_take() -> RocBox;
    fn boink_engine_frame_put(model: RocBox);
    fn boink_engine_frame_init(at: *const u8, len: usize);
    fn boink_engine_frame_label(label: *const u8, len: usize);
    fn boink_engine_frame_write(changed: u64, now_ns: u64, every_ns: u64, at_once: bool) -> bool;
    fn boink_engine_frame_pending() -> bool;
    fn boink_engine_env(block: u64) -> RocListWith<u64, false>;
    fn boink_engine_live(handle: u64) -> bool;
    fn boink_engine_epoch() -> u32;
    fn boink_engine_live_blocks() -> u32;
    fn boink_engine_stats(out: *mut [u64; 15]);
    fn boink_engine_act(block: *mut u64, sub: *mut u32, index: *mut u32, ev_len: *mut usize) -> *const u8;
    fn boink_engine_anchor(block: u64) -> u64;
    fn boink_engine_first_node(block: u64) -> u32;
    fn boink_engine_running() -> bool;
    fn boink_engine_add_edit(op_ptr: *const u8, op_len: usize, nums_ptr: *const u8, nums_len: usize);
    fn boink_engine_keep_before(on: bool);
    fn boink_engine_before_model() -> RocBox;
    fn boink_engine_ops(len: *mut usize) -> *const RawOp;
    fn boink_engine_arena(len: *mut usize) -> *const u8;
    fn boink_engine_ops_clear();
    fn boink_engine_render() -> RocStr;
    fn boink_engine_settle(block: u64, table: *mut Template, drop: bool) -> bool;
    fn boink_engine_delay_fire(block: u64) -> bool;
    fn boink_engine_check_report(len: *mut usize) -> *const u8;
    fn boink_engine_deinit();
    fn boink_engine_unmount();
    fn boink_engine_lazy_range(block: u64, slot: u32, start: u32, end: u32, view: u32);
    fn boink_engine_lazy_pin(block: u64, slot: u32, kid: u32) -> u32;
    fn boink_engine_lazy_find(block: u64, slot: u32, key_ptr: *const u8, key_len: usize) -> u32;
}

/// One op record, as `ops.zig` `Op` (48 bytes, align 8). A record that names a block (ON, SUB,
/// UNSUB, LEAVE, LAZY) has its 64-bit handle in `block`: the slot index in the low 32 bits, the
/// generation above. Keep it whole: the low word alone is a stale handle.
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct RawOp {
    pub code: u32,
    pub a: u32,
    pub b: u32,
    pub c: u32,
    pub d: u32,
    pub s1_off: u32,
    pub s1_len: u32,
    pub s2_off: u32,
    pub s2_len: u32,
    pub pad: u32,
    pub block: u64,
}
const _: () = assert!(std::mem::size_of::<RawOp>() == 48 && std::mem::align_of::<RawOp>() == 8 && std::mem::offset_of!(RawOp, block) == 40);

pub const TEMPLATE: u32 = 1;
pub const CLONE: u32 = 2;
pub const TEXT: u32 = 3;
pub const ATTR: u32 = 4;
pub const PROP: u32 = 5;
pub const BOOL: u32 = 6;
pub const ON: u32 = 7;
pub const MOVE: u32 = 8;
pub const REMOVE: u32 = 9;
pub const SUB: u32 = 10;
pub const UNSUB: u32 = 11;
pub const INTRO: u32 = 12;
pub const LEAVE: u32 = 13;
pub const REVIVE: u32 = 14;
pub const FLIP: u32 = 15;
pub const HOLE: u32 = 16;
pub const LAZY: u32 = 17;

/// `before` for "the end of the root".
pub const NONE: u32 = 0xFFFF_FFFF;
/// No block: index NONE, generation 0 (the engine's `NO_HANDLE`).
pub const NO_BLOCK: u64 = NONE as u64;

/// An op with its strings copied out of the engine's arena.
#[derive(Clone, Debug, PartialEq)]
pub enum Op {
    Template { id: u32, html: String, refs: Vec<Vec<u32>> },
    Clone { tmpl: u32, base: u32, before: u32 },
    Text { h: u32, value: String },
    Attr { h: u32, name: String, value: String },
    Prop { h: u32, name: String, value: String },
    Bool { h: u32, name: String, on: bool },
    /// `flags`: the handler modifiers (JF4), `router::PREVENT` and `router::STOP`: bits 30
    /// and 31 of the op's handler word (compile.zig `Handler.wire`).
    On { h: u32, event: String, block: u64, handler: u32, flags: u8 },
    Move { first: u32, last: u32, before: u32 },
    Remove { first: u32, last: u32 },
    Sub { block: u64, index: u32, kind: String, arg: String },
    Unsub { block: u64, index: u32 },
    /// A block a refresh mounted plays its intro (docs/ANIMATION_DESIGN.md 4.3, 8.3): its
    /// range, and the base handle of its clone (its own marked elements).
    Intro { first: u32, last: u32, base: u32 },
    /// A removed block with an outro (4.2): its nodes stay, frozen, until `left(block)`.
    Leave { block: u64, first: u32, last: u32, base: u32 },
    /// A leaving block came back (4.4): its leave ends without `left`, and its elements
    /// reverse to the enter phase. Its range after the refresh, and its clone's base handle.
    Revive { first: u32, last: u32, base: u32 },
    /// An each with `animate` is about to insert, remove or move items (4.5, 8.6): the host
    /// records the places of the marked elements before `anchor`, and plays their moves after
    /// the batch.
    Flip { anchor: u32 },
    /// A mount skipped the write of a false boolean hole: no DOM write; the element has the
    /// hole `name`, and the model's value is false (the field shows it after a refused edit).
    Hole { h: u32, name: String },
    /// A lazy each refreshed (WN4, `ops.zig` LAZY): the slot, its places and its options, and the
    /// first node of each kid. The host sizes its spacers from it (`lazy.rs`).
    Lazy(Box<LazyRec>),
}

/// The LAZY record: the block handle and slot name the lazy each for `lazy_range`, `lazy_pin`
/// and `lazy_find`; `anchor` is its anchor node; `start` and `end` its places (clamped to
/// `len`); `pin` the pinned place (NONE: none); `shift` how many places the first row in view
/// moved in this write; `range` the subscription of its range handler (NONE: none); `kids`
/// the first node of each kid.
#[derive(Clone, Debug, PartialEq)]
pub struct LazyRec {
    pub block: u64,
    pub slot: u32,
    pub anchor: u32,
    pub len: u32,
    pub start: u32,
    pub end: u32,
    pub pin: u32,
    pub shift: i32,
    pub range: u32,
    pub initial: u32,
    pub overscan: u32,
    pub stripe: u32,
    pub kids: Vec<u32>,
}

fn before_text(b: u32) -> String {
    if b == NONE { "end".into() } else { format!("#{b}") }
}

impl fmt::Display for Op {
    /// The text form of the op dumps (`--boink-ops`).
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Op::Template { id, html, refs } => {
                let refs: Vec<String> = refs.iter().map(|p| p.iter().map(|x| x.to_string()).collect::<Vec<_>>().join(".")).collect();
                write!(f, "TEMPLATE t{id} refs=[{}] html={html:?}", refs.join(" "))
            }
            Op::Clone { tmpl, base, before } => write!(f, "CLONE t{tmpl} base=#{base} before={}", before_text(*before)),
            Op::Text { h, value } => write!(f, "TEXT #{h} {value:?}"),
            Op::Attr { h, name, value } => write!(f, "ATTR #{h} {name}={value:?}"),
            Op::Prop { h, name, value } => write!(f, "PROP #{h} {name}={value:?}"),
            Op::Bool { h, name, on } => write!(f, "BOOL #{h} {name}={on}"),
            Op::On { h, event, block, handler, flags } => {
                write!(f, "ON #{h} {event} block={block} handler={handler}")?;
                if flags & crate::router::PREVENT != 0 {
                    write!(f, " prevent")?;
                }
                if flags & crate::router::STOP != 0 {
                    write!(f, " stop")?;
                }
                if flags & crate::router::CAPTURE != 0 {
                    write!(f, " capture")?;
                }
                if flags & crate::router::SAMPLES != 0 {
                    write!(f, " samples")?;
                }
                if flags & crate::router::OUTSIDE != 0 {
                    f.write_str(" |outside")?;
                }
                if flags & crate::router::LOCK != 0 {
                    write!(f, " lock")?;
                }
                Ok(())
            }
            Op::Move { first, last, before } => write!(f, "MOVE #{first}..#{last} before={}", before_text(*before)),
            Op::Remove { first, last } => write!(f, "REMOVE #{first}..#{last}"),
            Op::Sub { block, index, kind, arg } => write!(f, "SUB block={block} sub={index} {kind} {arg:?}"),
            Op::Unsub { block, index } => write!(f, "UNSUB block={block} sub={index}"),
            Op::Intro { first, last, base } => write!(f, "INTRO #{first}..#{last} base=#{base}"),
            Op::Leave { block, first, last, base } => write!(f, "LEAVE block={block} #{first}..#{last} base=#{base}"),
            Op::Revive { first, last, base } => write!(f, "REVIVE #{first}..#{last} base=#{base}"),
            Op::Flip { anchor } => write!(f, "FLIP #{anchor}"),
            Op::Hole { h, name } => write!(f, "HOLE #{h} {name}"),
            Op::Lazy(r) => write!(f, "LAZY block={} slot={} len={} places={}..{} pin={} kids={}", r.block, r.slot, r.len, r.start, r.end, before_text(r.pin), r.kids.len()),
        }
    }
}

/// The paths of a TEMPLATE's refs: per ref its length, then the steps (u32 words).
fn decode_refs(bytes: &[u8], n: u32) -> Vec<Vec<u32>> {
    let words: Vec<u32> = bytes.chunks_exact(4).map(|c| u32::from_le_bytes([c[0], c[1], c[2], c[3]])).collect();
    let mut refs = Vec::with_capacity(n as usize);
    let mut i = 0;
    while refs.len() < n as usize {
        let len = words[i] as usize;
        refs.push(words[i + 1..i + 1 + len].to_vec());
        i += 1 + len;
    }
    refs
}

fn decode(o: &RawOp, arena: &[u8]) -> Op {
    let s = |off: u32, len: u32| String::from_utf8_lossy(&arena[off as usize..(off + len) as usize]).into_owned();
    let s1 = || s(o.s1_off, o.s1_len);
    let s2 = || s(o.s2_off, o.s2_len);
    match o.code {
        TEMPLATE => Op::Template { id: o.a, html: s1(), refs: decode_refs(&arena[o.s2_off as usize..(o.s2_off + o.s2_len) as usize], o.b) },
        CLONE => Op::Clone { tmpl: o.a, base: o.b, before: o.c },
        TEXT => Op::Text { h: o.a, value: s2() },
        ATTR => Op::Attr { h: o.a, name: s1(), value: s2() },
        PROP => Op::Prop { h: o.a, name: s1(), value: s2() },
        BOOL => Op::Bool { h: o.a, name: s1(), on: o.b != 0 },
        ON => Op::On { h: o.a, event: s1(), block: o.block, handler: o.c & 0x03ff_ffff, flags: crate::router::listener_flags(o.c) },
        MOVE => Op::Move { first: o.a, last: o.b, before: o.c },
        REMOVE => Op::Remove { first: o.a, last: o.b },
        SUB => Op::Sub { block: o.block, index: o.b, kind: s1(), arg: s2() },
        UNSUB => Op::Unsub { block: o.block, index: o.b },
        INTRO => Op::Intro { first: o.a, last: o.b, base: o.c },
        LEAVE => Op::Leave { block: o.block, first: o.b, last: o.c, base: o.d },
        REVIVE => Op::Revive { first: o.a, last: o.b, base: o.c },
        FLIP => Op::Flip { anchor: o.a },
        HOLE => Op::Hole { h: o.a, name: s1() },
        LAZY => {
            let words = |off: u32, len: u32| -> Vec<u32> { arena[off as usize..(off + len) as usize].chunks_exact(4).map(|c| u32::from_le_bytes([c[0], c[1], c[2], c[3]])).collect() };
            let w = words(o.s1_off, o.s1_len);
            Op::Lazy(Box::new(LazyRec { block: o.block, slot: w[0], anchor: w[1], len: w[2], start: w[3], end: w[4], pin: w[5], shift: w[6] as i32, range: w[7], initial: w[8], overscan: w[9], stripe: w[10], kids: words(o.s2_off, o.s2_len) }))
        }
        c => roc::fatal(&format!("engine: unknown op code {c}")),
    }
}

// Dev mode level 2 (docs/gpu/blitz-design.md 12, D3): called only from level 2 (dev.rs `LEVEL2`).
unsafe extern "C" {
    fn boink_engine_dev_swap(ptr: *const u8, len: usize) -> u32;
}

/// New markup (the bytes of boink's `markup.encode`): the root mounts again with the
/// model, ops go to the buffer. False when the specs do not fit this build (no change).
pub fn dev_swap(specs: &[u8]) -> bool {
    unsafe { boink_engine_dev_swap(specs.as_ptr(), specs.len()) != 0 }
}

/// Flags of `boink_engine_init`.
pub const FLAG_CHECK: u32 = 1;

// The engine, once per process. Mutating entries are for the main stack, never
// reentrant (the Zig side checks): `start`, `dispatch`, `fire`, `left`, `write_commit`,
// `defer_apply`, `render`, `deinit`. The rest are read entries.

pub fn init(check: bool) {
    unsafe { boink_engine_init(roc::host_ptr(), if check { FLAG_CHECK } else { 0 }) };
}

/// `roc_init` with `flags`, the view, the root block. Ops go to the buffer.
pub fn start(flags: &str) {
    // A scheme URL in `--route=` is the route it maps to (RT13).
    let flags = &crate::deeplink::flags(flags);
    crate::nav::init(flags);
    unsafe { boink_engine_start(flags.as_ptr(), flags.len()) }
}

/// Run a handler; false when its block is gone.
pub fn dispatch(block: u64, handler: u32, data: &str) -> bool {
    unsafe { boink_engine_dispatch(block, handler, data.as_ptr(), data.len()) != 0 }
}

/// Fire a subscription (a task node's starter, a timer, a key); false when its block is gone.
pub fn fire(block: u64, sub: u32, data: &str) -> bool {
    unsafe { boink_engine_fire(block, sub, data.as_ptr(), data.len()) != 0 }
}

/// The places `[start, end)` of lazy slot `slot` of block `block` (a scroll, a resize, the first
/// measure, `scroll_to!`): the engine mounts them as a window move (ops to the buffer); `view` is
/// the place of the first row in view.
pub fn lazy_range(block: u64, slot: u32, start: u32, end: u32, view: u32) {
    unsafe { boink_engine_lazy_range(block, slot, start, end, view) }
}

/// Kid number `kid` of lazy slot `slot` of block `block` holds the focus (NONE: none): it stays
/// mounted out of the places. False when the block is gone.
pub fn lazy_pin(block: u64, slot: u32, kid: u32) -> bool {
    unsafe { boink_engine_lazy_pin(block, slot, kid) != 0 }
}

/// The place of the row with key `key` in the list of lazy slot `slot` of block `block`.
pub fn lazy_find(block: u64, slot: u32, key: &str) -> Option<u32> {
    let p = unsafe { boink_engine_lazy_find(block, slot, key.as_ptr(), key.len()) };
    if p == NONE { None } else { Some(p) }
}

/// The outro of leaving block `block` ended: the engine frees it and its REMOVE goes to the
/// buffer. False when the handle names no leaving block (it went with a block around it).
pub fn left(block: u64) -> bool {
    unsafe { boink_engine_left(block) != 0 }
}

/// On a task's fiber: run the task's write box (borrowed) on the model and the env of
/// `block`; the new model, or None when the block is gone (nothing called).
pub fn write_compute(block: u64, f: RocErasedCallable) -> Option<RocBox> {
    let mut out: RocBox = std::ptr::null_mut();
    if unsafe { boink_engine_write_compute(block, f, &mut out) } { Some(out) } else { None }
}

/// A write set that is "all": the refresh after the write calls every hole (always safe).
pub const ALL_WRITES: u64 = u64::MAX;

/// On the main stack, right after `write_compute`: install `out` (owned) and refresh.
/// `writes`: the write set the task keeps (`act_writes` when it started; `ALL_WRITES`
/// when unknown), so the refresh skips the holes whose labels it misses (WRITES W2).
pub fn write_commit(block: u64, out: RocBox, writes: u64) -> bool {
    unsafe { boink_engine_write_commit(block, out, writes) }
}

/// On the main stack, outside the engine: apply write box `f` (borrowed) through
/// `block` now (R8 defers, main-stack writes); false when the block is gone. `writes`
/// as for `write_commit`.
pub fn defer_apply(block: u64, f: RocErasedCallable, writes: u64) -> bool {
    unsafe { boink_engine_defer_apply(block, f, writes) }
}

/// The write set a reply or task started now keeps (WRITES W2, 3.5): while a handler's
/// acts run, the labels of the label scope around it; `ALL_WRITES` otherwise (a
/// subscription, no act, an engine without sets).
pub fn act_writes() -> u64 {
    unsafe { boink_engine_act_writes() }
}

/// The write set of one write through writer tag `tag` (`Host.write!`'s mode from bit 8;
/// 0: no writer) of a task that keeps `writes`: its writer's set when `writes` is a writer
/// list (docs/BOINK_TASK_WRITES.md 3.3, X2b), else `writes`.
pub fn writer_set(writes: u64, tag: u32) -> u64 {
    unsafe { boink_engine_writer_set(writes, tag) }
}

/// The handler or subscription whose acts run now.
pub struct Act {
    pub block: u64,
    pub sub: bool,
    pub index: u32,
    pub event: String,
}

pub fn act() -> Option<Act> {
    let (mut block, mut sub, mut index, mut len) = (0u64, 0u32, 0u32, 0usize);
    let p = unsafe { boink_engine_act(&mut block, &mut sub, &mut index, &mut len) };
    if p.is_null() {
        return None;
    }
    let event = if len == 0 { String::new() } else { String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(p, len) }).into_owned() };
    Some(Act { block, sub: sub != 0, index, event })
}

/// The anchor of a live block (its nearest `each` item block or the root), None when gone.
pub fn anchor(block: u64) -> Option<u64> {
    let a = unsafe { boink_engine_anchor(block) };
    if a == NO_BLOCK { None } else { Some(a) }
}

/// The first node handle of a live block.
pub fn first_node(block: u64) -> Option<u32> {
    let n = unsafe { boink_engine_first_node(block) };
    if n == NONE { None } else { Some(n) }
}

/// The engine runs now (a hosted function called from a hole, a handler or a commit).
pub fn running() -> bool {
    unsafe { boink_engine_running() }
}

/// An edit report of the running handler (`Host.edit!`, WRITES W5): the engine keeps it
/// for the refresh after the acts. Only while the engine runs a handler's acts (the
/// hosted function is called from one); elsewhere (a task on its fiber) it is dropped,
/// as the engine would ignore it.
pub fn add_edit(op: &[u8], nums: &[u8]) {
    if running() {
        unsafe { boink_engine_add_edit(op.as_ptr(), op.len(), nums.as_ptr(), nums.len()) }
    }
}

/// R9: keep the model before each write.
pub fn keep_before(on: bool) {
    unsafe { boink_engine_keep_before(on) }
}

/// The model before the running write (or now), one more reference.
pub fn before_model() -> RocBox {
    unsafe { boink_engine_before_model() }
}

/// The env of a block as a Vec (empty when the block is gone or has no items around it).
pub fn env_vec(block: u64) -> Vec<u64> {
    let l = unsafe { boink_engine_env(block) };
    let v = l.as_slice().to_vec();
    unsafe { l.decref(roc::host()) };
    v
}

/// The ops since the last `take_ops`, copied out; then the buffer is cleared.
pub fn take_ops() -> Vec<Op> {
    let mut n = 0usize;
    let mut alen = 0usize;
    let out = unsafe {
        let p = boink_engine_ops(&mut n);
        let a = boink_engine_arena(&mut alen);
        let ops: &[RawOp] = if n == 0 { &[] } else { std::slice::from_raw_parts(p, n) };
        let arena: &[u8] = if alen == 0 { &[] } else { std::slice::from_raw_parts(a, alen) };
        // The spec gate's host mutant: the engine sends no HOLE for a false boolean hole.
        let no_ref = crate::store::mutant("bool-hole-no-ref");
        ops.iter().filter(|o| !(no_ref && o.code == HOLE)).map(|o| decode(o, arena)).collect()
    };
    unsafe { boink_engine_ops_clear() };
    out
}

/// On the main stack: the table (owned, a box) of an await's settled part, for the await
/// whose pending part is `block` (docs/BOINK_TASK_WRITES.md 4.3): swapped in for the
/// pending part (ops to the buffer). False when `block` is not a live pending block (the
/// table is dropped; the check reports it), or with `drop` (a canceled task, R6).
pub fn settle(block: u64, table: *mut Template, drop: bool) -> bool {
    unsafe { boink_engine_settle(block, table, drop) }
}

/// The timer of the delayed await whose pending block is `block` is due (RT14): the
/// pending part shows, or its minimum ends (ops to the buffer). False when nothing changed.
pub fn delay_fire(block: u64) -> bool {
    unsafe { boink_engine_delay_fire(block) }
}

/// The static render of the model in law mode, each settled await part replaced by the
/// render of its table's op 0 (`View.render_in`), for the render law.
pub fn render() -> String {
    roc::take_str(unsafe { boink_engine_render() })
}

/// The model as text (`Str.inspect`, the provided `roc_inspect`).
pub fn inspect() -> String {
    let m = unsafe { boink_engine_model(0) };
    roc::take_str(unsafe { roc_inspect(m) })
}

/// Dev mode level 3 (docs/DEV-MODEL-KEEP.md 7.1): the model now through the app's
/// `keep.save` (`roc_keep_save`; `Err("no keep")` on a flavor without `keep`). Every
/// Roc value it makes is freed here. From the main stack, outside the engine; the call
/// itself runs on a fiber (`keep_call`), so a crash in it is `Err("crashed (...)")`.
pub fn keep_save() -> Result<String, String> {
    let m = unsafe { boink_engine_model(0) };
    let mut started = false;
    let mut out = None;
    if let Err(e) = keep_call(&mut || {
        started = true;
        out = Some(unsafe { roc_keep_save(m) });
    }) {
        if !started {
            // No stack: the call never took its reference.
            drop_model(m);
        }
        return Err(e);
    }
    let Some(mut r) = out else { unreachable!() };
    unsafe {
        match r.tag {
            KeepSaveForHostResultTag::Ok => Ok(roc::take_str(r.take_payload_ok_unchecked())),
            KeepSaveForHostResultTag::Err => Err(roc::take_str(r.take_payload_err_unchecked())),
        }
    }
}

/// `roc_keep_load(text, fresh)`: the app's `keep.load` on the saved text and the model
/// `init!` gave. `fresh` stays the caller's (borrowed): on `Ok` the loaded model (owned),
/// on `Err` the reason, and `fresh` is untouched either way (after a crash it may hold
/// the reference the dead call held: it leaks, `keep_abandoned`). On a fiber (`keep_call`).
pub fn keep_load(text: &str, fresh: RocBox) -> Result<RocBox, String> {
    // The callee consumes its arguments: one more reference keeps `fresh` for the caller.
    unsafe { incref_box(fresh, 1) };
    let mut arg = Some(roc::new_str(text));
    let mut out = None;
    if let Err(e) = keep_call(&mut || {
        if let Some(t) = arg.take() {
            out = Some(unsafe { roc_keep_load(t, fresh) });
        }
    }) {
        if let Some(t) = arg.take() {
            // No stack: the call never took its arguments.
            unsafe { t.decref(roc::host()) };
            drop_model(fresh);
        }
        return Err(e);
    }
    let Some(mut r) = out else { unreachable!() };
    unsafe {
        match r.tag {
            KeepLoadForHostResultTag::Ok => Ok(r.take_payload_ok_unchecked()),
            KeepLoadForHostResultTag::Err => Err(roc::take_str(r.take_payload_err_unchecked())),
        }
    }
}

/// Keep calls that crashed (a Roc crash, a stack overflow): what their frames held leaks.
static KEEP_ABANDONED: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

/// Keep calls abandoned so far (D4c-1): the exit checks allow the leak they leave, as they
/// do for abandoned tasks (R14).
pub fn keep_abandoned() -> usize {
    KEEP_ABANDONED.load(std::sync::atomic::Ordering::Relaxed)
}

/// D4c-1 (docs/DEV-MODEL-KEEP.md 8): one of the app's keep functions on a fiber of its
/// own (`boink_sched::sched::run_alone`, the task stack size), not on the main stack: a
/// Roc crash in it (an `F64` NaN in its JSON, a `crash`), the canary or a stack overflow
/// abandons the call and gives `Err("crashed (<message>)")`, so the app goes on (a fresh
/// start, or a state file without the model). Its frames never run again: the Roc values
/// they held leak (the arguments' references, what the call allocated), as with an
/// abandoned task.
fn keep_call(f: &mut dyn FnMut()) -> Result<(), String> {
    match boink_sched::sched::run_alone(crate::tasks::stack_config(), f) {
        Ok(()) => Ok(()),
        Err(why) => {
            KEEP_ABANDONED.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            let msg = match why {
                boink_sched::guard::Reason::Crash => roc::crash_msg(),
                boink_sched::guard::Reason::GuardHit | boink_sched::guard::Reason::Canary => "stack overflow".to_string(),
                boink_sched::guard::Reason::NoStack => "no stack could be mapped".to_string(),
                other => format!("{other:?}"),
            };
            eprintln!("[host] dev: a keep call crashed: {msg} (live allocations {})", roc::live());
            Err(format!("crashed ({msg})"))
        }
    }
}

/// Drop a model the host owns (`roc_drop_model`).
pub fn drop_model(m: RocBox) {
    unsafe { roc_drop_model(m) }
}

/// The engine's `boink_engine_start`, between `roc_init` and the mount: the model to
/// mount with (dev mode's kept model, `dev::kept_model`), `fresh` (owned) otherwise.
#[unsafe(no_mangle)]
pub extern "C" fn boink_host_kept_model(fresh: RocBox) -> RocBox {
    crate::dev::kept_model(fresh)
}

/// The convention check's report lines since the last call.
pub fn check_report() -> Vec<String> {
    let mut n = 0usize;
    let p = unsafe { boink_engine_check_report(&mut n) };
    if n == 0 {
        return Vec::new();
    }
    let s = String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(p, n) }).into_owned();
    s.lines().filter(|l| !l.is_empty()).map(String::from).collect()
}

pub fn live_blocks() -> u32 {
    unsafe { boink_engine_live_blocks() }
}

/// The engine's switch template cache, heap and hole calls (E8, the sets): what
/// `boink_engine_stats` reports.
#[derive(Clone, Copy, Debug, Default)]
pub struct Stats {
    /// Templates in use (the root's and the switch branches').
    pub tmpls: u64,
    /// Switch branches compiled.
    pub compiles: u64,
    /// Switch entries looked at by lookups.
    pub probes: u64,
    /// Switch entries no block uses (kept up to 16).
    pub unused: u64,
    /// Bytes the engine holds.
    pub heap: u64,
    /// Hole and keys calls since the start, the mount included (not the debug check's).
    pub calls: u64,
    /// The engine reads the read and write sets of a template (`BOINK_ENGINE_SETS`, build.rs).
    pub sets: bool,
    /// Roc's allocation calls of the last update, from the start of its handler or write
    /// to the end of its refresh, the debug check not included (the allocation gate,
    /// docs/TEMPLATES_DESIGN.md 12.3).
    pub allocs: u64,
    /// The bytes those calls asked for.
    pub alloc_bytes: u64,
    /// Updates measured since the start.
    pub updates: u64,
    /// The "all" report over the live templates (WRITES 3.2): holes, holes that read
    /// all, handlers and subscriptions, those that write all (without sets every one is all).
    pub holes: u64,
    pub holes_all: u64,
    pub handlers: u64,
    pub handlers_all: u64,
    /// Hole and keys calls of the last mount or refresh, not the debug check's (the DVUI
    /// driver's `expect calls`).
    pub last_calls: u64,
}

pub fn stats() -> Stats {
    let mut o = [0u64; 15];
    unsafe { boink_engine_stats(&mut o) };
    Stats {
        tmpls: o[0],
        compiles: o[1],
        probes: o[2],
        unused: o[3],
        heap: o[4],
        calls: o[5],
        sets: o[6] != 0,
        allocs: o[7],
        alloc_bytes: o[8],
        updates: o[9],
        holes: o[10],
        holes_all: o[11],
        handlers: o[12],
        handlers_all: o[13],
        last_calls: o[14],
    }
}

// The engine's reactivity counters (RT1a): the spec host only (cargo feature `spec`;
// build.rs builds the engine with `counters`).
#[cfg(feature = "spec")]
unsafe extern "C" {
    fn boink_engine_counts(out: *mut [u64; 7]);
    fn boink_engine_holes(len: *mut usize) -> *const u8;
}

/// The engine's reactivity counters (RT1a, `E.Counts`), each since the start: deltas, which
/// a reader takes the difference of over its window, except `blocks` (a gauge, the value now).
#[cfg(feature = "spec")]
#[allow(dead_code)]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Counts {
    /// Hole and keys calls (the debug check's not counted).
    pub calls: u64,
    /// Keys the keys holes gave.
    pub keys: u64,
    /// Index passes (IX1).
    pub ix: u64,
    /// Tasks started by awaits.
    pub awaits: u64,
    /// Await parts swapped in by a settle.
    pub settles: u64,
    /// Refreshes and settles.
    pub updates: u64,
    /// Live blocks now (a gauge).
    pub blocks: u64,
}

#[cfg(feature = "spec")]
#[allow(dead_code)]
pub fn counts() -> Counts {
    let mut o = [0u64; 7];
    unsafe { boink_engine_counts(&mut o) };
    Counts { calls: o[0], keys: o[1], ix: o[2], awaits: o[3], settles: o[4], updates: o[5], blocks: o[6] }
}

/// The hole calls per bucket since the start: (`KIND READS`, N), sorted by name (`text rows#`;
/// `all` when the engine has no read sets). A reader takes the difference by name.
#[cfg(feature = "spec")]
#[allow(dead_code)]
pub fn hole_counts() -> Vec<(String, u64)> {
    let mut len = 0usize;
    let p = unsafe { boink_engine_holes(&mut len) };
    let bytes = if len == 0 { &[][..] } else { unsafe { std::slice::from_raw_parts(p, len) } };
    String::from_utf8_lossy(bytes)
        .lines()
        .filter_map(|l| l.split_once('\t').map(|(k, n)| (k.to_string(), n.parse().unwrap_or(0))))
        .collect()
}

/// The engine's only reference to the model, for `roc_frame`.
pub fn frame_model_take() -> RocBox {
    unsafe { boink_engine_frame_take() }
}

/// The model after a frame (`frame_model_take`).
pub fn frame_model_put(model: RocBox) {
    unsafe { boink_engine_frame_put(model) }
}

/// The frame loop's part is at path `at` (`Frame.Spec`); then each of its labels.
pub fn frame_init(at: &str) {
    unsafe { boink_engine_frame_init(at.as_ptr(), at.len()) }
}

pub fn frame_label(label: &str) {
    unsafe { boink_engine_frame_label(label.as_ptr(), label.len()) }
}

/// The labeled refresh of a turn's `changed`; true when there are ops to apply or a report.
pub fn frame_write(changed: u64, now_ns: u64, every_ns: u64, at_once: bool) -> bool {
    unsafe { boink_engine_frame_write(changed, now_ns, every_ns, at_once) }
}

/// The view is behind the writes of the frames.
pub fn frame_pending() -> bool {
    unsafe { boink_engine_frame_pending() }
}

/// Bumped by every refresh (`when!` wakeups, R10).
pub fn epoch() -> u32 {
    unsafe { boink_engine_epoch() }
}

/// Unmount the root block: its ops go to the buffer (call before `deinit`).
pub fn unmount() {
    unsafe { boink_engine_unmount() }
}

/// Free everything the engine holds (afterwards no Roc allocation of it is live).
pub fn deinit() {
    unsafe { boink_engine_deinit() }
}

/// `Host.model!`: the model with one more reference.
pub fn model_ref(_block: u64) -> RocBox {
    unsafe { boink_engine_model(0) }
}

/// `Host.env!`: the env of a block, owned by the caller.
pub fn env_of(block: u64) -> RocListWith<u64, false> {
    unsafe { boink_engine_env(block) }
}

/// A block handle is still mounted.
pub fn live(handle: u64) -> bool {
    unsafe { boink_engine_live(handle) }
}

/// A block is about to be freed, or it freezes as it leaves (docs/ANIMATION_DESIGN.md
/// 4.2): cancel the tasks it owns (R7) and keep the R9 snapshot. May call only the
/// engine's read entries.
#[unsafe(no_mangle)]
pub extern "C" fn boink_host_on_free(block: u64) {
    crate::tasks::on_free(block);
}

/// The engine's timer of a delayed await (RT14): `delay_fire(block)` after `ms`.
#[unsafe(no_mangle)]
pub extern "C" fn boink_host_delay_timer(block: u64, ms: u32) {
    crate::tasks::delay_timer(block, ms);
}

/// A log line from the engine.
#[unsafe(no_mangle)]
pub extern "C" fn boink_host_log(ptr: *const u8, len: usize) {
    if ptr.is_null() || len == 0 {
        return;
    }
    eprintln!("[engine] {}", String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(ptr, len) }));
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn refs_decode() {
        let words: Vec<u8> = [1u32, 0, 2, 0, 1].iter().flat_map(|w| w.to_le_bytes()).collect();
        assert_eq!(decode_refs(&words, 2), vec![vec![0], vec![0, 1]]);
    }
}
