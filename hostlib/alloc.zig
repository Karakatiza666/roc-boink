//! Allocator. A port of the roc-cloudflare-workers allocator (v7 of its
//! research/alloc, with the short paths of v8), without the Workers parts: no
//! tasks, sums, stats, or asking JS before a grow. Heap up to 4 GiB.
//!
//! Units of 4 KB. Each unit has a 32-byte record in the table of its segment
//! (4 MiB of address space). The tables are made when memory grows into a
//! segment, so an app pays for the tables of the memory it uses (0.8 %). They
//! sit at the top of the pool and move up at each grow; `DIR` finds them.
//! Free units: a bitmap (to find the lowest free unit), and lists of free runs
//! by length. Runs join at each free.
//! Small blocks (up to 8 KB): one size class per page, at the lowest free unit,
//! with no block header: the unit table gives the class. A page is 1 unit
//! (classes up to 2048 B) or a span of 2 to 7 units (classes in 1 KB steps above
//! 2048 B, that fill the span). An empty 1-unit page goes to a reserve of at
//! most 256 pages that only small pages use. An empty span goes back to the free runs.
//! Other blocks: their own run of units, best fit, at the top end of the run (the
//! low end of the run at the top of the pool, whose rest joins the next grow).
//! A block that a realloc moves above 2048 B goes to the low end of a run of 2x
//! its size, so that the next realloc can grow it in place.
//! Live data never moves: Roc values hold raw addresses.
//!
//! `block_header` (build option): each block starts with a 16-byte header
//! [capacity @0][1 when Roc made it, else 0 @4][capacity ^ magic @8][requested end @12], for the hosts that
//! read it (the capture check of the Boink check host).
//! The release block host has no header.
//! Its exports and the header are adapted from Joy's host (niclas-ahden/joy, Apache-2.0; licenses/joy/), ported to Zig, changed.

const std = @import("std");
const mem = @import("mem.zig");
const canary = @import("canary.zig");
const framestats = @import("framestats.zig");
const rdUsize = mem.rdUsize;
const wrUsize = mem.wrUsize;
const alignUp = mem.alignUp;

const CH_SHIFT = 12;
const CH: usize = 1 << CH_SHIFT;
/// The units of a wasm page.
const PAGE_UNITS: usize = (64 * 1024) >> CH_SHIFT;
/// 4 GiB of wasm32 memory less one wasm page, so that the end of a block fits a usize.
pub const MAX_UNITS: usize = (1 << 20) - PAGE_UNITS;
const SEG_SHIFT = 10;
const SEG_UNITS: usize = 1 << SEG_SHIFT;
const NSEG: usize = (1 << 20) >> SEG_SHIFT;
const SMALL_MAX: usize = 8192;
/// A block that a realloc moves above this size is a large block (not a span class),
/// so the next realloc can grow it in place.
const GROW_LARGE: usize = 2048;

const HDR = @import("build_options").block_header;
pub const TRACK_LIVE = @import("build_options").track_live;

// ---------------------------------------------------------------- unit tables

const KIND_NONE: u8 = 0; // free, in the reserve, or below the pool
const KIND_SMALL: u8 = 1; // the first unit of a small page
const KIND_LARGE: u8 = 2; // the first unit of a large block
const KIND_BODY: u8 = 3; // the other units of a large block
const KIND_FOREIGN: u8 = 4; // grown by other code (Roc's boxy runtime), or a segment table
const KIND_SPAN: u8 = 5; // the other units of a span page

const Unit = extern struct {
    /// Free run (its first unit) and large block: the length in units.
    units: u32,
    /// Free run (its last unit) and span unit: the first unit.
    start: u32,
    /// Free run: its list by length. Small page: the list of pages of its class with room.
    next: u32,
    prev: u32,
    /// Large block: the requested end, from the block start.
    hw: u32,
    /// Small page: live blocks, the bump offset, the offset + 1 of the first free block.
    live: u16,
    bump: u16,
    free: u16,
    kind: u8,
    class: u8,
    /// Small page: 1 when it is in the list of pages with room.
    inav: u8,
    _pad: [3]u8,
};
comptime {
    std.debug.assert(@sizeOf(Unit) == 32);
}
const Seg = extern struct {
    unit: [SEG_UNITS]Unit,
    bits: [SEG_UNITS / 64]u64,
};
/// The units that the table of a segment takes.
const SEG_TABLE_UNITS: usize = (@sizeOf(Seg) + CH - 1) / CH;

/// DIR[s]: the address of the table of segment s, 0 when it has none.
var DIR: [NSEG]u32 = @splat(0);
/// The first segment with no table above the pool start.
var SEG_HI: usize = 0;

inline fn U(u: usize) *Unit {
    const seg: *Seg = @ptrFromInt(DIR[u >> SEG_SHIFT]);
    return &seg.unit[u & (SEG_UNITS - 1)];
}

/// Word `w` of the free bitmap (units 64w to 64w + 63).
inline fn bitsWord(w: usize) *u64 {
    const seg: *Seg = @ptrFromInt(DIR[w >> (SEG_SHIFT - 6)]);
    return &seg.bits[w & (SEG_UNITS / 64 - 1)];
}

inline fn isFree(i: usize) bool {
    return (bitsWord(i >> 6).* >> @intCast(i & 63)) & 1 == 1;
}

fn setKind(first: usize, n: usize, k: u8) void {
    for (first..first + n) |u| U(u).kind = k;
}

/// No free unit in the bitmap words below this one.
var LOW_HINT: usize = 0;
pub var POOL_LO: usize = 0;
pub var POOL_HI: usize = 0;
/// The memory end, in units, after our last grow: memory above it was grown by other code.
var GROWN_HI: usize = 0;
/// Units in use: small pages, the reserve, large blocks. Not free runs, not foreign units.
pub var UNITS_USED: usize = 0;

/// Set the bitmap bits of units [first, first + n) to free or used.
fn setRange(first: usize, n: usize, free: bool) void {
    var i = first;
    const end_ = first + n;
    while (i < end_) {
        const lo: u6 = @intCast(i & 63);
        const cnt = @min(64 - @as(usize, lo), end_ - i);
        const ones: u64 = if (cnt == 64) ~@as(u64, 0) else ((@as(u64, 1) << @intCast(cnt)) - 1);
        const w = bitsWord(i >> 6);
        if (free) w.* |= ones << lo else w.* &= ~(ones << lo);
        i += cnt;
    }
    if (free and (first >> 6) < LOW_HINT) LOW_HINT = first >> 6;
}

// ---------------------------------------------------------------- free runs

/// Lists by length: lengths below 8 exact, then 8 lists per power of 2.
const RL_FL = 19;
const RL_SL = 8;
var RL_HEAD: [RL_FL][RL_SL]u32 = std.mem.zeroes([RL_FL][RL_SL]u32);
var RL_FLBITS: u32 = 0;
var RL_SLBITS: [RL_FL]u8 = @splat(0);

inline fn rmap(len: usize) struct { fl: usize, sl: usize } {
    if (len < 8) return .{ .fl = 0, .sl = len };
    const l2: usize = std.math.log2_int(usize, len);
    return .{ .fl = l2 - 2, .sl = (len >> @intCast(l2 - 3)) & 7 };
}

fn runInsert(s: usize, len: usize) void {
    const r = U(s);
    r.units = @intCast(len);
    U(s + len - 1).start = @intCast(s);
    const m = rmap(len);
    const head = RL_HEAD[m.fl][m.sl];
    r.next = head;
    r.prev = 0;
    if (head != 0) U(head).prev = @intCast(s);
    RL_HEAD[m.fl][m.sl] = @intCast(s);
    RL_FLBITS |= @as(u32, 1) << @intCast(m.fl);
    RL_SLBITS[m.fl] |= @as(u8, 1) << @intCast(m.sl);
}

fn runRemove(s: usize) void {
    const r = U(s);
    const m = rmap(r.units);
    const n = r.next;
    const p = r.prev;
    if (p != 0) U(p).next = n else RL_HEAD[m.fl][m.sl] = n;
    if (n != 0) U(n).prev = p;
    if (RL_HEAD[m.fl][m.sl] == 0) {
        RL_SLBITS[m.fl] &= ~(@as(u8, 1) << @intCast(m.sl));
        if (RL_SLBITS[m.fl] == 0) RL_FLBITS &= ~(@as(u32, 1) << @intCast(m.fl));
    }
}

/// A free run of at least `n` units: the shortest of the first 8 in the list of
/// `n`, else the first run of the next list that is not empty. 0 when none.
fn runFind(n: usize) usize {
    if (n > MAX_UNITS) return 0;
    const m = rmap(n);
    var best: usize = 0;
    var best_len: usize = 0;
    var r: usize = RL_HEAD[m.fl][m.sl];
    var k: u32 = 0;
    while (r != 0 and k < 8) : (k += 1) {
        const len: usize = U(r).units;
        if (len >= n and (best == 0 or len < best_len)) {
            best = r;
            best_len = len;
        }
        r = U(r).next;
    }
    if (best != 0) return best;
    var fl = m.fl;
    var sl_map: u32 = if (m.sl + 1 >= RL_SL) 0 else RL_SLBITS[fl] & (~@as(u32, 0) << @intCast(m.sl + 1));
    if (sl_map == 0) {
        const fl_map: u32 = if (fl + 1 >= RL_FL) 0 else RL_FLBITS & (~@as(u32, 0) << @intCast(fl + 1));
        if (fl_map == 0) return 0;
        fl = @ctz(fl_map);
        sl_map = RL_SLBITS[fl];
    }
    return RL_HEAD[fl][@ctz(sl_map)];
}

/// Take `n` units of the free run at `s`: its low end (`low`) or its top end.
fn runTake(s: usize, n: usize, low: bool) usize {
    const len: usize = U(s).units;
    runRemove(s);
    const first = if (low) s else s + len - n;
    if (len > n) runInsert(if (low) s + n else s, len - n);
    setRange(first, n, false);
    UNITS_USED += n;
    return first;
}

/// Free units [s, s + n): join with the free runs on both sides.
fn runGive(s0: usize, n0: usize) void {
    var s = s0;
    var n = n0;
    UNITS_USED -= n;
    setKind(s, n, KIND_NONE);
    setRange(s, n, true);
    if (s > POOL_LO and isFree(s - 1)) {
        const ls: usize = U(s - 1).start;
        runRemove(ls);
        n += s - ls;
        s = ls;
    }
    if (s + n < POOL_HI and isFree(s + n)) {
        const rn: usize = U(s + n).units;
        runRemove(s + n);
        n += rn;
    }
    runInsert(s, n);
}

// ---------------------------------------------------------------- pool

inline fn memUnits() usize {
    return @wasmMemorySize(0) * PAGE_UNITS;
}

fn poolInit() void {
    if (POOL_HI != 0) return;
    GROWN_HI = memUnits();
    POOL_LO = GROWN_HI;
    POOL_HI = GROWN_HI;
    SEG_HI = POOL_LO >> SEG_SHIFT;
}

/// The segment tables at the top of the pool: units [POOL_HI - TOP_T * T, POOL_HI).
/// A grow moves them to the new top, so new units always join the top free run.
var TOP_T: usize = 0;
const T = SEG_TABLE_UNITS;

/// The end of memory, in units, for a grow that adds `want` free units at the top
/// with `t` new tables: the smallest `t` that covers it. 0 when it passes MAX_UNITS.
fn growEnd(base: usize, want: usize, t: *usize) usize {
    var k: usize = 0;
    while (true) {
        const end_ = alignUp(base + want + k * T, PAGE_UNITS);
        if (end_ > MAX_UNITS) return 0;
        const need = (((end_ - 1) >> SEG_SHIFT) + 1) -| SEG_HI;
        if (need <= k) {
            t.* = k;
            return end_;
        }
        k = need;
    }
}

/// Grow memory so that the free run at the top has `n` units. False on out-of-memory.
/// The only place that grows memory. It grows by at least 1/8 of the pool, so grows
/// are few. The segment tables stay at the top: the new tables go there, and the
/// tables at the top move up (a copy and a change of `DIR`).
fn poolGrow(n: usize) bool {
    poolInit();
    const base = memUnits();
    // Memory grown by other code (Roc's boxy runtime): foreign units above the pool, and
    // the tables below them stay where they are.
    if (base != POOL_HI) TOP_T = 0;
    const top0 = POOL_HI - TOP_T * T;
    const joins = base == POOL_HI and top0 > POOL_LO and isFree(top0 - 1);
    const have: usize = if (joins) top0 - U(top0 - 1).start else 0;
    const need = @max(n -| have, PAGE_UNITS);
    var t: usize = 0;
    var end_ = growEnd(base, @max(need, (POOL_HI - POOL_LO) / 8), &t);
    if (end_ == 0 or @wasmMemoryGrow(0, (end_ - base) / PAGE_UNITS) < 0) {
        // No room for the larger step: just what is needed.
        end_ = growEnd(base, need, &t);
        if (end_ == 0 or @wasmMemoryGrow(0, (end_ - base) / PAGE_UNITS) < 0) return false;
    }
    const tt = TOP_T + t;
    const lo_t = end_ - tt * T;
    if (TOP_T > 0) {
        // Up, maybe overlapping: copy backwards. Then the directory, before any table read.
        const src = top0 << CH_SHIFT;
        const dst = lo_t << CH_SHIFT;
        const len = (TOP_T * T) << CH_SHIFT;
        std.mem.copyBackwards(u8, @as([*]u8, @ptrFromInt(dst))[0..len], @as([*]const u8, @ptrFromInt(src))[0..len]);
        for (POOL_LO >> SEG_SHIFT..SEG_HI) |s| {
            if (DIR[s] >= src and DIR[s] < src + len) DIR[s] = @intCast(DIR[s] - src + dst);
        }
    }
    // The new tables after them, in new memory (zero: empty tables).
    for (0..t) |k| DIR[SEG_HI + k] = @intCast((lo_t + (TOP_T + k) * T) << CH_SHIFT);
    SEG_HI += t;
    if (base > POOL_HI) setKind(POOL_HI, base - POOL_HI, KIND_FOREIGN);
    setKind(lo_t, tt * T, KIND_FOREIGN);
    // Free: the old place of the tables at the top and the new memory below the tables.
    const first = if (base == POOL_HI) top0 else base;
    POOL_HI = end_;
    GROWN_HI = end_;
    TOP_T = tt;
    // As a give of the new units (it joins the top run), without the count.
    UNITS_USED += lo_t - first;
    runGive(first, lo_t - first);
    return true;
}

/// The lowest free unit, for a small page. 0 on out-of-memory.
fn takeLow() usize {
    poolInit();
    var tries: u32 = 0;
    while (tries < 2) : (tries += 1) {
        if (POOL_HI > POOL_LO) {
            var w = @max(POOL_LO >> 6, LOW_HINT);
            while ((w << 6) < POOL_HI) : (w += 1) {
                const bits = bitsWord(w).*;
                if (bits == 0) {
                    if (LOW_HINT == w) LOW_HINT = w + 1;
                    continue;
                }
                // The lowest free unit starts its run: runs are always joined.
                return runTake((w << 6) + @ctz(bits), 1, true);
            }
        }
        if (!poolGrow(1)) return 0;
    }
    return 0;
}

/// `n` units for a large block. `grow`: a realloc moves it, so it goes to the
/// low end of a run of 2n units if there is one. 0 on out-of-memory.
fn takeRun(n: usize, grow: bool) usize {
    poolInit();
    var tries: u32 = 0;
    while (tries < 3) : (tries += 1) {
        if (grow) {
            const r = runFind(n * 2);
            if (r != 0 and U(r).units >= n) return runTake(r, n, true);
        }
        const r = runFind(n);
        // The top run is taken from its low end, so its rest joins the next grow.
        if (r != 0) return runTake(r, n, grow or r + U(r).units == POOL_HI - TOP_T * T);
        // Out of memory: the pages of the reserve can join into a run of `n`.
        if (!poolGrow(n)) {
            if (cacheDrain()) continue;
            return 0;
        }
    }
    return 0;
}

/// Empty small pages go to a stack that only small pages use (no bitmap, no joins).
const CACHE_MAX: usize = 256;
var CACHE: [CACHE_MAX]u32 = @splat(0);
var CACHED: usize = 0;

/// Give all reserved pages back to the pool (they join their free neighbors).
/// Only when memory cannot grow. False when the reserve is empty.
fn cacheDrain() bool {
    if (CACHED == 0) return false;
    while (CACHED > 0) {
        CACHED -= 1;
        runGive(CACHE[CACHED], 1);
    }
    return true;
}

// ---------------------------------------------------------------- size classes

/// From 256 B: 4096 / k (k = 16 to 2) rounded down to 16 B, so a 4 KB page has little waste.
/// Above 2048 B: 1 KB steps in spans (SPAN_UNITS).
pub const CLASSES = [_]usize{
    16,  32,  48,  64,   96,   128,  192,  256,  288,  336,  400,  448,  512,
    576, 672, 816, 1024, 1360, 2048, 3072, 4096, 5120, 6144, 7168, 8192,
};
const NCLASS = CLASSES.len;
/// The units of a page of each class: the fewest whole units that whole blocks fill (lcm with 4 KB).
const SPAN_UNITS: [NCLASS]u8 = blk: {
    var t: [NCLASS]u8 = undefined;
    for (CLASSES, 0..) |c, i| t[i] = if (c <= CH / 2) 1 else @intCast(std.math.lcm(c, CH) / CH);
    break :blk t;
};
/// The bytes of a page of each class: the bump limit.
const PAGE_END: [NCLASS]u16 = blk: {
    var t: [NCLASS]u16 = undefined;
    for (SPAN_UNITS, 0..) |n, i| t[i] = @intCast(@as(usize, n) * CH);
    break :blk t;
};
comptime {
    std.debug.assert(CLASSES[NCLASS - 1] == SMALL_MAX);
    for (CLASSES) |c| std.debug.assert(c % 16 == 0);
}
const CLASS_UP: [SMALL_MAX / 16]u8 = blk: {
    @setEvalBranchQuota(100_000);
    var t: [SMALL_MAX / 16]u8 = undefined;
    for (0..SMALL_MAX / 16) |s| {
        var c = 0;
        while (CLASSES[c] < (s + 1) * 16) c += 1;
        t[s] = c;
    }
    break :blk t;
};
/// ceil(2^32 / size): the block index of an offset in the page is (off * RECIP) >> 32.
const RECIP: [NCLASS]u64 = blk: {
    var t: [NCLASS]u64 = undefined;
    for (CLASSES, 0..) |c, i| t[i] = ((1 << 32) + @as(u64, c) - 1) / c;
    break :blk t;
};

inline fn classOf(len: usize) usize {
    return CLASS_UP[(@max(len, 1) + 15) / 16 - 1];
}

// ---------------------------------------------------------------- small pages

/// Per class: the pages that can have room (`next`, `prev`). The head is the current page.
var AVAIL: [NCLASS]u32 = @splat(0);

fn availPush(h: usize) void {
    const r = U(h);
    const head = AVAIL[r.class];
    r.next = head;
    r.prev = 0;
    if (head != 0) U(head).prev = @intCast(h);
    AVAIL[r.class] = @intCast(h);
    r.inav = 1;
}

fn availRemove(h: usize) void {
    const r = U(h);
    const n = r.next;
    const p = r.prev;
    if (p != 0) U(p).next = n else AVAIL[r.class] = n;
    if (n != 0) U(n).prev = p;
    r.inav = 0;
}

/// The free list or the bump of page `h`, else 0.
inline fn pageTake(h: usize, class: usize) usize {
    const r = U(h);
    const f: usize = r.free;
    if (f != 0) {
        const p = (h << CH_SHIFT) + f - 1;
        r.free = @truncate(rdUsize(p + 4));
        wrUsize(p, 0);
        r.live += 1;
        return p;
    }
    const b: usize = r.bump;
    if (b + CLASSES[class] <= PAGE_END[class]) {
        r.bump = @intCast(b + CLASSES[class]);
        r.live += 1;
        // A page used before can hold an old FREE_MARK here.
        wrUsize((h << CH_SHIFT) + b, 0);
        return (h << CH_SHIFT) + b;
    }
    return 0;
}

/// The short path of a small alloc: the current page of the class.
inline fn smallTake(class: usize) usize {
    const h: usize = AVAIL[class];
    if (h != 0) {
        const p = pageTake(h, class);
        if (p != 0) return p;
    }
    return smallAlloc(class);
}

/// The slow path: the current page is full (or there is none), so the next page with room, else a new page.
noinline fn smallAlloc(class: usize) usize {
    while (true) {
        const h: usize = AVAIL[class];
        if (h == 0) break;
        const p = pageTake(h, class);
        if (p != 0) return p;
        // Full: it leaves the list until a block in it is freed.
        availRemove(h);
    }
    const n: usize = SPAN_UNITS[class];
    const h = if (n > 1) takeRun(n, false) else if (CACHED > 0) blk: {
        CACHED -= 1;
        break :blk CACHE[CACHED];
    } else takeLow();
    if (h == 0) return 0;
    if (n > 1) for (h + 1..h + n) |u| {
        const s = U(u);
        s.kind = KIND_SPAN;
        s.start = @intCast(h);
    };
    const r = U(h);
    r.kind = KIND_SMALL;
    r.class = @intCast(class);
    r.live = 1;
    r.bump = @intCast(CLASSES[class]);
    r.free = 0;
    availPush(h);
    wrUsize(h << CH_SHIFT, 0);
    return h << CH_SHIFT;
}

fn smallGive(h: usize) void {
    const n: usize = SPAN_UNITS[U(h).class];
    if (n > 1) return runGive(h, n);
    if (CACHED < CACHE_MAX) {
        U(h).kind = KIND_NONE;
        CACHE[CACHED] = @intCast(h);
        CACHED += 1;
    } else runGive(h, 1);
}

/// Word 0 of a free small block. Live data matches it only by chance, and a
/// match is then checked on the page's free list, so a live block is never kept.
const FREE_MARK: usize = 0xF4EE_B10C;
/// Second frees that were caught (they change nothing).
pub var DOUBLE_FREES: u32 = 0;

/// True when the block at `p` is on its page's free list. At most one step per slot.
fn onFreeList(h: usize, p: usize) bool {
    const r = U(h);
    const base = h << CH_SHIFT;
    var f: usize = r.free;
    var steps = PAGE_END[r.class] / CLASSES[r.class];
    while (f != 0 and steps > 0) : (steps -= 1) {
        if (base + f - 1 == p) return true;
        f = rdUsize(base + f - 1 + 4);
        // A link past the bump is not a free list: stop inside the page.
        if (f > r.bump) return false;
    }
    return false;
}

inline fn isLink(h: usize, link: usize) bool {
    if (link == 0) return true;
    const r = U(h);
    if (link > r.bump) return false;
    const off = link - 1;
    return ((off * RECIP[r.class]) >> 32) * CLASSES[r.class] == off;
}

/// The block at `p` holds the mark: true when it is a second free. Off the short path.
noinline fn isDoubleFree(h: usize, p: usize) bool {
    if (isLink(h, rdUsize(p + 4)) and onFreeList(h, p)) {
        DOUBLE_FREES += 1;
        return true;
    }
    return false;
}

/// Free the small block at `p` (its start) of class `class` in page `h`. The slow
/// path runs only when the page was full (not in its list) or is now empty (it goes back at once).
inline fn smallRelease(h: usize, p: usize, class: usize) void {
    if (rdUsize(p) == FREE_MARK and isDoubleFree(h, p)) return;
    const r = U(h);
    wrUsize(p, FREE_MARK);
    wrUsize(p + 4, r.free);
    // The header seal (`block_header`): a free block is not sealed.
    if (HDR) wrUsize(p + 8, 0);
    r.free = @intCast(p - (h << CH_SHIFT) + 1);
    const live = r.live - 1;
    r.live = live;
    if (TRACK_LIVE) LIVE_BYTES -%= CLASSES[class];
    if (live == 0 or r.inav == 0) smallFreeSlow(h);
}

noinline fn smallFreeSlow(h: usize) void {
    if (U(h).inav == 0) availPush(h);
    if (U(h).live == 0) {
        availRemove(h);
        smallGive(h);
    }
}

// ---------------------------------------------------------------- large blocks

fn largeAlloc(len: usize, grow: bool) usize {
    const n = (len + CH - 1) >> CH_SHIFT;
    const s = takeRun(n, grow);
    if (s == 0) return 0;
    if (n > 1) setKind(s + 1, n - 1, KIND_BODY);
    const r = U(s);
    r.kind = KIND_LARGE;
    r.units = @intCast(n);
    r.hw = @intCast(len);
    return s << CH_SHIFT;
}

fn largeRelease(s: usize) void {
    const r = U(s);
    if (TRACK_LIVE) LIVE_BYTES -%= @as(usize, r.units) << CH_SHIFT;
    if (HDR) wrUsize((s << CH_SHIFT) + 8, 0);
    r.hw = 0;
    runGive(s, r.units);
}

/// Grow the large block at unit `s` in place to `m` units: take the low end of the free run after it.
/// `hw`: its new requested end. The grow can move the unit tables (poolGrow), so the
/// caller must not keep a pointer to a unit record across this call.
fn largeGrowInPlace(s: usize, m: usize, hw: usize, at_top: bool) bool {
    const n: usize = U(s).units;
    const e = s + n;
    if (at_top) {
        // The block, or the free run after it, ends at the pool top: grow memory.
        const room: usize = if (e < POOL_HI and isFree(e)) U(e).units else 0;
        if (e + room != POOL_HI - TOP_T * T or memUnits() != POOL_HI) return false;
        if (room < m - n and !poolGrow(m - n)) return false;
    }
    if (e >= POOL_HI or !isFree(e) or U(e).units < m - n) return false;
    _ = runTake(e, m - n, true);
    setKind(e, s + m - e, KIND_BODY);
    const r = U(s);
    r.units = @intCast(m);
    r.hw = @intCast(hw);
    return true;
}

// ---------------------------------------------------------------- blocks

/// Bytes of the blocks in use. A leak check reads it before and after add and remove cycles.
/// Counted only when `track_live` is set (the Boink check host, build.zig). Else it stays 0.
pub var LIVE_BYTES: usize = 0;
/// Bytes Roc asked for since the start: the length of every allocation and the new
/// length of every reallocation, moved or grown in place (`rocRealloc`). A host reads
/// it around a call to see whether the call copied the model.
pub var ROC_BYTES: usize = 0;
/// Allocation calls of Roc since the start: every allocation and every reallocation
/// (the calls `ROC_BYTES` counts). Whether a reallocation moves depends on the heap's
/// layout, so it is not part of the count. The check host reads both around an update.
pub var ROC_ALLOCS: usize = 0;
pub var DEALLOC_MISS: u32 = 0;

/// The largest request: more is out of memory.
const MAX_LEN: usize = (MAX_UNITS << CH_SHIFT) - 64;

/// A block of `len` bytes (its start). `grow`: a realloc moves a block.
fn allocIn(len: usize, grow: bool) usize {
    if (len > MAX_LEN) return 0;
    const small = len <= SMALL_MAX and !(grow and len > GROW_LARGE);
    if (small) {
        const class = classOf(len);
        const p = smallTake(class);
        if (TRACK_LIVE and p != 0) LIVE_BYTES +%= CLASSES[class];
        return p;
    }
    const p = largeAlloc(len, grow);
    if (TRACK_LIVE and p != 0) LIVE_BYTES +%= alignUp(len, CH);
    return p;
}

/// The unit of `ptr` when it is in a block of ours (the first unit of a small page
/// or span, or of a large block), else 0.
inline fn blockUnit(ptr: usize) usize {
    const u = ptr >> CH_SHIFT;
    if (u -% POOL_LO >= POOL_HI -% POOL_LO) return 0;
    const r = U(u);
    if (r.kind == KIND_SMALL or r.kind == KIND_LARGE) return u;
    return if (r.kind == KIND_SPAN) r.start else 0;
}

/// The start of the block of class `class` in page `h` that holds `ptr`.
inline fn startIn(h: usize, ptr: usize, class: usize) usize {
    const base = h << CH_SHIFT;
    return base + @as(usize, @intCast(((ptr - base) * RECIP[class]) >> 32)) * CLASSES[class];
}

/// The start and the capacity of the block of unit `u` that holds `ptr`.
inline fn blockAt(u: usize, ptr: usize) struct { start: usize, cap: usize } {
    const r = U(u);
    if (r.kind == KIND_SMALL) return .{ .start = startIn(u, ptr, r.class), .cap = CLASSES[r.class] };
    return .{ .start = u << CH_SHIFT, .cap = @as(usize, r.units) << CH_SHIFT };
}

/// Write the header of block `p` (`block_header`): requested end `end_`.
inline fn seal(p: usize, cap: usize, end_: usize) void {
    wrUsize(p, cap);
    wrUsize(p + 4, 0);
    wrUsize(p + 8, cap ^ SPAN_MAGIC);
    wrUsize(p + 12, end_);
}

/// Free the block of unit `u` that holds `ptr`.
fn release(u: usize, ptr: usize) void {
    const r = U(u);
    if (r.kind == KIND_SMALL) {
        const class: usize = r.class;
        smallRelease(u, startIn(u, ptr, class), class);
    } else largeRelease(u);
}

pub fn hostAlloc(length: usize, alignment: usize) usize {
    _ = alignment;
    // Stack overflow check at allocation time (see canary.zig).
    canary.check();
    if (length > MAX_LEN) return 0;
    const p = allocIn(HEADER_SIZE + length, false);
    if (p == 0) return 0;
    if (HDR) seal(p, blockAt(blockUnit(p), p).cap, HEADER_SIZE + length);
    return p + HEADER_SIZE;
}

pub fn hostDealloc(ptr: usize) void {
    if (ptr == 0) return;
    const u = blockUnit(ptr);
    if (u == 0) {
        DEALLOC_MISS += 1;
        return;
    }
    release(u, ptr);
}

pub fn hostRealloc(ptr: usize, new_length: usize, alignment: usize) usize {
    if (ptr == 0) return hostAlloc(new_length, alignment);
    const u = blockUnit(ptr);
    // No block means the old size is unknown, so the contents cannot be copied. Trap.
    if (u == 0) mem.trap();
    if (new_length > MAX_LEN) return 0;
    const b = blockAt(u, ptr);
    // `off`: the data offset in the block (the header, if any), kept by a move.
    const off = ptr - b.start;
    const end_ = off + new_length;
    const r = U(u);
    if (end_ <= b.cap) {
        if (r.kind == KIND_LARGE) r.hw = @intCast(end_);
        if (HDR) wrUsize(b.start + 12, end_);
        return ptr;
    }
    // The bytes worth copying: up to the requested end of a large block, else the whole block.
    var used = b.cap - off;
    if (r.kind == KIND_LARGE) {
        used = @as(usize, r.hw) -| off;
        // A large block grows in place when the units after it are free.
        const m = (end_ + CH - 1) >> CH_SHIFT;
        // Not `r` after this: a growth at the top grows memory, and that moves the unit tables.
        if (largeGrowInPlace(u, m, end_, false) or (runFind(m) == 0 and largeGrowInPlace(u, m, end_, true))) {
            if (TRACK_LIVE) LIVE_BYTES +%= (m << CH_SHIFT) - b.cap;
            if (HDR) seal(b.start, m << CH_SHIFT, end_);
            return ptr;
        }
    }
    const np = allocIn(end_, true);
    if (np == 0) return 0;
    if (HDR) seal(np, blockAt(blockUnit(np), np).cap, end_);
    mem.copyBytes(np + off, ptr, @min(used, new_length));
    release(u, ptr);
    return np + off;
}

pub inline fn allocOrTrap(length: usize, alignment: usize) usize {
    const p = hostAlloc(length, alignment);
    if (p == 0) mem.trap();
    return p;
}
pub inline fn reallocOrTrap(ptr: usize, new_length: usize, alignment: usize) usize {
    const p = hostRealloc(ptr, new_length, alignment);
    if (p == 0) mem.trap();
    return p;
}

/// An allocation by Roc, counted. 0: out of memory.
pub inline fn rocAlloc(length: usize, alignment: usize) usize {
    ROC_BYTES += length;
    ROC_ALLOCS += 1;
    framestats.note(length);
    return ofRoc(hostAlloc(length, alignment), alignment);
}
export fn roc_alloc(length: usize, alignment: usize) callconv(.c) ?*anyopaque {
    return @ptrFromInt(rocAlloc(length, alignment));
}
export fn roc_dealloc(ptr: ?*anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    hostDealloc(@intFromPtr(ptr));
}
/// A reallocation by Roc, counted: one call and its new length (the requested bytes),
/// whether the block moves, grows in place or already fits.
pub inline fn rocRealloc(ptr: usize, new_length: usize, alignment: usize) usize {
    ROC_BYTES += new_length;
    ROC_ALLOCS += 1;
    framestats.note(new_length);
    return ofRoc(hostRealloc(ptr, new_length, alignment), alignment);
}
export fn roc_realloc(ptr: ?*anyopaque, new_length: usize, alignment: usize) callconv(.c) ?*anyopaque {
    return @ptrFromInt(rocRealloc(@intFromPtr(ptr), new_length, alignment));
}

export fn dealloc_miss() u32 {
    return DEALLOC_MISS;
}
/// The bytes of the units in use: small pages, the page reserve, large blocks.
export fn heap_used() usize {
    return UNITS_USED << CH_SHIFT;
}

/// Allocate `len` bytes for JS to write into, behind a refcount word of 1.
export fn js_alloc(len: usize) usize {
    const p = allocOrTrap(4 + len, 4);
    wrUsize(p, 1);
    return p + 4;
}

// ---------------------------------------------------------------- headers

/// The bytes before the data of each block (`block_header`).
pub const HEADER_SIZE: usize = if (HDR) 16 else 0;
const SPAN_MAGIC: usize = 0xC0DE_5AFE;

/// True when a live block with a header starts at `span` (`block_header` only).
pub inline fn spanIsSealed(span: usize) bool {
    if (!HDR) @compileError("spanIsSealed needs the build option block_header");
    const capacity = rdUsize(span);
    return capacity != 0 and capacity % 16 == 0 and rdUsize(span + 8) == capacity ^ SPAN_MAGIC;
}

/// Mark the block of data pointer `p` as Roc's, with the alignment that Roc asked for
/// (`block_header`; 0 stays 0).
inline fn ofRoc(p: usize, alignment: usize) usize {
    if (HDR and p != 0) wrUsize(p - HEADER_SIZE + 4, alignment);
    return p;
}

/// True when Roc made the live block at `span`, false for a block of the host.
pub inline fn spanIsRoc(span: usize) bool {
    return rdUsize(span + 4) != 0;
}

/// True when the data of the block of Roc at `span` can start at `p`: after the refcount word,
/// or after an element count too when the elements are refcounted, on the alignment of the data.
/// In an alignment of 4 both places are possible, and the block does not tell which one it is.
pub inline fn isDataStart(span: usize, p: usize) bool {
    const alignment = rdUsize(span + 4);
    const at = p -% span -% HEADER_SIZE;
    return at == @max(4, alignment) or at == @max(8, alignment);
}

/// The block for any pointer `roc_dealloc` receives, or 0 when none is sealed.
/// A known compiler bug passes a pointer up to 12 bytes too high; data is 16
/// bytes after the block start, so the block start is still found.
pub inline fn spanOf(ptr: usize) usize {
    if (ptr < 32) return 0;
    const candidate = (ptr - 16) & ~@as(usize, 15);
    return if (spanIsSealed(candidate)) candidate else 0;
}

// ---------------------------------------------------------------- std.mem.Allocator

/// A `std.mem.Allocator` over this heap, for host-internal arrays.
pub const allocator: std.mem.Allocator = .{ .ptr = undefined, .vtable = &vtable };
const vtable: std.mem.Allocator.VTable = .{ .alloc = vAlloc, .resize = vResize, .remap = vRemap, .free = vFree };
fn vAlloc(_: *anyopaque, len: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
    // Blocks are 16-aligned, and the header is 16 bytes.
    if (alignment.toByteUnits() > 16) return null;
    const p = hostAlloc(len, alignment.toByteUnits());
    return if (p == 0) null else @ptrFromInt(p);
}
fn vResize(_: *anyopaque, buf: []u8, _: std.mem.Alignment, new_len: usize, _: usize) bool {
    const p = @intFromPtr(buf.ptr);
    const u = blockUnit(p);
    if (u == 0) return false;
    const b = blockAt(u, p);
    return new_len <= b.start + b.cap - p;
}
fn vRemap(_: *anyopaque, buf: []u8, alignment: std.mem.Alignment, new_len: usize, _: usize) ?[*]u8 {
    if (alignment.toByteUnits() > 16) return null;
    const p = hostRealloc(@intFromPtr(buf.ptr), new_len, alignment.toByteUnits());
    return if (p == 0) null else @ptrFromInt(p);
}
fn vFree(_: *anyopaque, buf: []u8, _: std.mem.Alignment, _: usize) void {
    hostDealloc(@intFromPtr(buf.ptr));
}

// ---------------------------------------------------------------- check of the tables

pub const CHECK_POOL: u32 = 1;
pub const CHECK_RUN: u32 = 2;
pub const CHECK_BITMAP: u32 = 3;
pub const CHECK_UNIT: u32 = 4;
pub const CHECK_SMALL: u32 = 5;
pub const CHECK_FREELIST: u32 = 6;
pub const CHECK_AVAIL: u32 = 7;
pub const CHECK_LARGE: u32 = 8;
pub const CHECK_RESERVE: u32 = 9;
pub const CHECK_COUNT: u32 = 10;
pub const CHECK_DIR: u32 = 11;

/// For tests: each unit of the pool is in exactly one place (a free run, the
/// reserve, a small page, a large block, or foreign), and the lists, the bitmap
/// and the counters agree. It reads the tables and the free blocks of small pages.
/// 0: pass, else a `CHECK_*` code.
pub fn checkTables() u32 {
    if (POOL_HI == 0) return 0;
    const lo = POOL_LO;
    const hi = POOL_HI;
    if (lo > hi or hi > MAX_UNITS or GROWN_HI != hi or GROWN_HI > memUnits()) return CHECK_POOL;
    if (hi == lo) return 0;
    // Every segment of the pool has a table, in foreign units of the pool. Segments
    // above the pool can have one already (made before a grow); the others have none.
    if (SEG_HI < ((hi - 1) >> SEG_SHIFT) + 1 or SEG_HI > NSEG) return CHECK_DIR;
    for (SEG_HI..NSEG) |s| if (DIR[s] != 0) return CHECK_DIR;
    for (lo >> SEG_SHIFT..SEG_HI) |s| {
        const a: usize = DIR[s];
        if (a == 0 or a % CH != 0 or (a >> CH_SHIFT) < lo or (a >> CH_SHIFT) + SEG_TABLE_UNITS > hi) return CHECK_DIR;
        for (a >> CH_SHIFT..(a >> CH_SHIFT) + SEG_TABLE_UNITS) |t| if (U(t).kind != KIND_FOREIGN) return CHECK_DIR;
    }
    // Free bits only in free runs; none below the hint.
    for (lo >> 6..@max(lo >> 6, @min(LOW_HINT, (hi + 63) >> 6))) |w| if (bitsWord(w).* != 0) return CHECK_BITMAP;

    // A walk of the units.
    var free_units: usize = 0;
    var foreign: usize = 0;
    var reserved: usize = 0;
    var inav: usize = 0;
    var live: usize = 0;
    var u = lo;
    while (u < hi) {
        const r = U(u);
        if (isFree(u)) {
            // A free run: its length, its end tag, joined, all free.
            const len: usize = r.units;
            if (len == 0 or len > hi - u or U(u + len - 1).start != u) return CHECK_RUN;
            if (u > lo and isFree(u - 1)) return CHECK_RUN;
            if (u + len < hi and isFree(u + len)) return CHECK_RUN;
            for (u..u + len) |v| {
                if (!isFree(v)) return CHECK_BITMAP;
                if (U(v).kind != KIND_NONE) return CHECK_UNIT;
            }
            free_units += len;
            u += len;
            continue;
        }
        switch (r.kind) {
            KIND_NONE => {
                // In the reserve.
                var found = false;
                for (CACHE[0..CACHED]) |h| if (h == u) {
                    found = true;
                };
                if (!found) return CHECK_RESERVE;
                reserved += 1;
                u += 1;
            },
            KIND_FOREIGN => {
                foreign += 1;
                u += 1;
            },
            KIND_SMALL => {
                const class: usize = r.class;
                if (class >= NCLASS) return CHECK_SMALL;
                const size = CLASSES[class];
                const n: usize = SPAN_UNITS[class];
                if (u + n > hi) return CHECK_SMALL;
                for (u + 1..u + n) |v| {
                    if (U(v).kind != KIND_SPAN or U(v).start != u or isFree(v)) return CHECK_SMALL;
                }
                const bump: usize = r.bump;
                const end_: usize = PAGE_END[class];
                if (bump < size or bump > end_ or bump % size != 0) return CHECK_SMALL;
                const slots = bump / size;
                const nl: usize = r.live;
                if (nl == 0 or nl > slots) return CHECK_SMALL;
                if (freeListLen(u, size, bump, slots) != slots - nl) return CHECK_FREELIST;
                // A page leaves its list of pages with room only when it is full.
                if (r.inav > 1 or (r.inav == 0 and (r.free != 0 or bump + size <= end_))) return CHECK_AVAIL;
                inav += r.inav;
                live += nl * size;
                u += n;
            },
            KIND_LARGE => {
                const n: usize = r.units;
                if (n == 0 or n > hi - u or r.hw > n << CH_SHIFT) return CHECK_LARGE;
                for (u + 1..u + n) |v| if (U(v).kind != KIND_BODY or isFree(v)) return CHECK_LARGE;
                live += n << CH_SHIFT;
                u += n;
            },
            else => return CHECK_UNIT,
        }
    }
    if (reserved != CACHED) return CHECK_RESERVE;

    // The lists of free runs hold every run once, in the list of its length.
    var listed: usize = 0;
    for (0..RL_FL) |fl| {
        if ((RL_FLBITS >> @intCast(fl)) & 1 != @intFromBool(RL_SLBITS[fl] != 0)) return CHECK_RUN;
        for (0..RL_SL) |sl| {
            var s: usize = RL_HEAD[fl][sl];
            if ((RL_SLBITS[fl] >> @intCast(sl)) & 1 != @intFromBool(s != 0)) return CHECK_RUN;
            var prev: usize = 0;
            while (s != 0) {
                if (s < lo or s >= hi or !isFree(s) or (s > lo and isFree(s - 1))) return CHECK_RUN;
                const m = rmap(U(s).units);
                if (m.fl != fl or m.sl != sl or U(s).prev != prev) return CHECK_RUN;
                listed += U(s).units;
                if (listed > free_units) return CHECK_RUN;
                prev = s;
                s = U(s).next;
            }
        }
    }
    if (listed != free_units) return CHECK_RUN;
    var bits: usize = 0;
    for (lo >> 6..(hi + 63) >> 6) |w| bits += @popCount(bitsWord(w).*);
    if (bits != free_units) return CHECK_BITMAP;

    // The lists of pages with room.
    var count: usize = 0;
    for (0..NCLASS) |c| {
        var a: usize = AVAIL[c];
        var ap: usize = 0;
        while (a != 0) {
            if (a < lo or a >= hi or U(a).kind != KIND_SMALL or U(a).class != c or U(a).inav != 1 or U(a).prev != ap) return CHECK_AVAIL;
            count += 1;
            if (count > inav) return CHECK_AVAIL;
            ap = a;
            a = U(a).next;
        }
    }
    if (count != inav) return CHECK_AVAIL;
    if (UNITS_USED != (hi - lo) - free_units - foreign) return CHECK_COUNT;
    if (TRACK_LIVE and LIVE_BYTES != live) return CHECK_COUNT;
    return 0;
}

/// The entries of the free list of page `h`, or maxInt when an entry is not a
/// free block below the bump, or the list has more entries than slots.
fn freeListLen(h: usize, size: usize, bump: usize, slots: usize) usize {
    const base = h << CH_SHIFT;
    var f: usize = U(h).free;
    var n: usize = 0;
    while (f != 0) {
        const off = f - 1;
        n += 1;
        if (off >= bump or off % size != 0 or n > slots) return std.math.maxInt(usize);
        if (rdUsize(base + off) != FREE_MARK) return std.math.maxInt(usize);
        f = rdUsize(base + off + 4);
    }
    return n;
}
