//! A heap for each byte job and each service of `core.Worker` (design 0010 mac-services 3.11,
//! row SV28): the Roc allocations of the job go here, so the job's memory has a limit, and all
//! of it goes back to the system when the job ends, also when it is stopped or crashes.
//!
//! | Part | Rule |
//! | --- | --- |
//! | Arena | one address range for all heaps, reserved at the first `create` (16 GiB, 8 GiB on Android, 1 GiB on iOS). When the system refuses, each try asks for half, down to 128 MiB. No page is committed until a heap takes it. `owns` is one range check, so a free of any other pointer costs nothing more |
//! | Slabs | the arena is cut in slabs of 64 KiB. A heap takes slabs from the arena (a bitmap under a spin lock), commits them, and gives them back decommitted |
//! | Small blocks | up to 32 KiB, in 40 size classes (16 to 128 in steps of 16, then 4 classes for each doubling). A slab holds blocks of one class: a free list in the blocks and a bump offset. Each class keeps a list of its slabs with free blocks. A heap keeps at most 4 empty slabs and gives back the next empty slab |
//! | Large blocks | over 32 KiB: a run of whole slabs, given back at its free |
//! | Limit | `limit` bytes of slabs (0: none). A request past it fails with `error.Limit` |
//! | Threads | a heap is for one thread (its owner), with no lock. A block of a heap can go to another thread only after `retire` |
//! | Retire | the job ended, and its answer is a block of the heap: the empty slabs go at once, and the first free of a block from another thread (`freeOutside`) gives back the rest |
//! | Release | every slab of the heap goes back, and the next `create` uses the `Heap` again |
//!
//! Every block has 16-byte alignment: the slabs are 64 KiB aligned and each class size is a
//! multiple of 16.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const win = std.os.windows;
const is_linux = builtin.os.tag == .linux;
const is_windows = builtin.os.tag == .windows;

pub const SLAB_SHIFT = 16;
pub const SLAB: usize = 1 << SLAB_SHIFT;
/// The largest small block. A larger block is a run of slabs.
pub const SMALL_MAX: usize = 32 * 1024;
pub const ALIGN: usize = 16;
const CLASSES = 40;
/// Empty slabs a heap keeps for its next blocks.
const EMPTY_KEEP = 4;

const ARENA_BYTES: usize = if (@sizeOf(usize) < 8) 256 << 20 else if (builtin.os.tag == .ios) 1 << 30 else if (builtin.abi.isAndroid()) 8 << 30 else 16 << 30;
const ARENA_MIN: usize = 128 << 20;

pub const Error = error{ Limit, OutOfMemory };

/// The size of the blocks of class `c`.
fn classSize(c: usize) usize {
    if (c < 8) return (c + 1) * 16;
    const base = @as(usize, 128) << @intCast((c - 8) / 4);
    return base + base / 4 * ((c - 8) % 4 + 1);
}

/// The smallest class whose blocks hold `n` bytes (`n` at most `SMALL_MAX`).
fn classOf(n: usize) usize {
    if (n <= 128) return (@max(n, 1) + 15) / 16 - 1;
    const log = std.math.log2_int(usize, n - 1);
    const base = @as(usize, 1) << log;
    return 8 + (log - 7) * 4 + (n - 1 - base) / (base / 4);
}

/// The table entry of one slab. Links are slab indexes plus 1 (0: none). Zero bytes are a free
/// slab (the table is fresh zero pages).
const Slab = extern struct {
    heap: ?*Heap,
    kind: Kind,
    /// A small slab is in its class list (it has a free block).
    listed: bool,
    class: u8,
    /// A large block: the slabs of its run.
    run: u32,
    /// A small slab: blocks in use, the first block never used, the first free block plus 1.
    used: u32,
    bump: u32,
    free_at: u32,
    // The class list, and the list of all runs of the heap.
    next: u32,
    prev: u32,
    all_next: u32,
    all_prev: u32,

    const Kind = enum(u8) { free = 0, small, large, tail };
};

const State = enum(u8) { live, retired, released };

pub const Heap = struct {
    /// Bytes of slabs this heap may hold (0: no limit).
    limit: usize,
    /// Bytes of slabs held now.
    held: usize = 0,
    heads: [CLASSES]u32 = @splat(0),
    all: u32 = 0,
    empty: u32 = 0,
    state: std.atomic.Value(State) = .init(.live),
    next_spare: ?*Heap = null,
};

// ---------------------------------------------------------------- the arena

var arena_base: usize = 0;
var arena_len: usize = 0;
var table: [*]Slab = undefined;
/// A bit for each slab: taken by a heap.
var bits: []u64 = &.{};
/// No free slab below `hint * 64`.
var hint: usize = 0;
var tried = false;
var spare: ?*Heap = null;
var busy: std.atomic.Value(bool) = .init(false);

/// Heaps that live (also retired ones), and the bytes of slabs they hold: the counts of the
/// spec line `host expect job-heaps` and `job-heap-bytes`.
pub var heaps = std.atomic.Value(u32).init(0);
pub var held_bytes = std.atomic.Value(usize).init(0);
/// Frees of a block of a live heap from another thread: the block stays (a bug in the caller).
pub var strays = std.atomic.Value(u32).init(0);

fn lock() void {
    while (busy.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
}

fn unlock() void {
    busy.store(false, .release);
}

/// The arena is there: heaps can be made.
pub fn on() bool {
    return @atomicLoad(usize, &arena_base, .acquire) != 0;
}

/// `p` is in the arena: a block of some heap.
pub inline fn owns(p: usize) bool {
    // The base first: `reserveArena` sets the length before it publishes the base, so without
    // the check every low address would be in the arena for that moment, and the free of a
    // block of the shared heap on another thread would be lost.
    const base = @atomicLoad(usize, &arena_base, .acquire);
    return base != 0 and p -% base < arena_len;
}

fn slabAt(p: usize) *Slab {
    return &table[(p - arena_base) >> SLAB_SHIFT];
}

fn slabStart(i: usize) usize {
    return arena_base + (i << SLAB_SHIFT);
}

/// The heap of the block at `p` (in the arena), or null (a slab no heap holds).
pub fn ownerOf(p: usize) ?*Heap {
    return slabAt(p).heap;
}

/// Under the lock, once: the arena, its table and its bitmap.
fn reserveArena() void {
    tried = true;
    var len = ARENA_BYTES;
    while (len >= ARENA_MIN) : (len /= 2) {
        const at = reserve(len + SLAB) orelse continue;
        const n = len >> SLAB_SHIFT;
        const tab = reserveRw(n * @sizeOf(Slab)) orelse return;
        const bm = reserveRw(n / 64 * 8) orelse return;
        table = @ptrFromInt(tab);
        bits = @as([*]u64, @ptrFromInt(bm))[0 .. n / 64];
        arena_len = len;
        @atomicStore(usize, &arena_base, std.mem.alignForward(usize, at, SLAB), .release);
        return;
    }
}

/// Under the lock: the first run of `n` free slabs, marked taken.
fn findRun(n: usize) ?usize {
    const total = bits.len * 64;
    var i = hint * 64;
    var start: usize = i;
    var got: usize = 0;
    while (i < total) {
        const w = bits[i / 64];
        if (got == 0 and w == std.math.maxInt(u64) and i % 64 == 0) {
            i += 64;
            start = i;
            continue;
        }
        if (w & (@as(u64, 1) << @intCast(i % 64)) != 0) {
            got = 0;
            i += 1;
            start = i;
            continue;
        }
        got += 1;
        i += 1;
        if (got == n) {
            for (start..start + n) |k| bits[k / 64] |= @as(u64, 1) << @intCast(k % 64);
            if (n == 1 and start / 64 == hint) {
                while (hint < bits.len and bits[hint] == std.math.maxInt(u64)) hint += 1;
            }
            return start;
        }
    }
    return null;
}

/// Under the lock.
fn clearRun(i: usize, n: usize) void {
    for (i..i + n) |k| bits[k / 64] &= ~(@as(u64, 1) << @intCast(k % 64));
    hint = @min(hint, i / 64);
}

// ---------------------------------------------------------------- the system

fn reserve(len: usize) ?usize {
    if (is_windows) {
        var addr: ?*anyopaque = null;
        var n = len;
        if (win.ntdll.NtAllocateVirtualMemory(win.current_process, @ptrCast(&addr), 0, &n, .{ .RESERVE = true }, .{ .NOACCESS = true }) != .SUCCESS) return null;
        return @intFromPtr(addr.?);
    }
    const m = std.posix.mmap(null, len, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .NORESERVE = true }, -1, 0) catch return null;
    return @intFromPtr(m.ptr);
}

/// Zero pages, read-write, committed as they are touched.
fn reserveRw(len: usize) ?usize {
    const n = std.mem.alignForward(usize, @max(len, 1), std.heap.page_size_min);
    if (is_windows) {
        var addr: ?*anyopaque = null;
        var l = n;
        if (win.ntdll.NtAllocateVirtualMemory(win.current_process, @ptrCast(&addr), 0, &l, .{ .RESERVE = true, .COMMIT = true }, .{ .READWRITE = true }) != .SUCCESS) return null;
        return @intFromPtr(addr.?);
    }
    const m = std.posix.mmap(null, n, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .NORESERVE = true }, -1, 0) catch return null;
    return @intFromPtr(m.ptr);
}

fn commit(at: usize, len: usize) bool {
    if (is_windows) {
        var addr: ?*anyopaque = @ptrFromInt(at);
        var n = len;
        return win.ntdll.NtAllocateVirtualMemory(win.current_process, @ptrCast(&addr), 0, &n, .{ .COMMIT = true }, .{ .READWRITE = true }) == .SUCCESS;
    }
    if (is_linux) return linux.errno(linux.mprotect(@ptrFromInt(at), len, .{ .READ = true, .WRITE = true })) == .SUCCESS;
    return std.c.mprotect(@ptrFromInt(at), len, .{ .READ = true, .WRITE = true }) == 0;
}

/// The pages go back to the system now (on Darwin `MADV_FREE` would keep them in the footprint
/// until the system needs them): a fresh mapping with no access takes their place.
fn decommit(at: usize, len: usize) void {
    if (is_windows) {
        var addr: ?*anyopaque = @ptrFromInt(at);
        var n = len;
        _ = win.ntdll.NtFreeVirtualMemory(win.current_process, @ptrCast(&addr), &n, .{ .DECOMMIT = true });
        return;
    }
    _ = std.posix.mmap(@ptrFromInt(at), len, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .NORESERVE = true, .FIXED = true }, -1, 0) catch {};
}

// ---------------------------------------------------------------- heaps

/// A new heap of at most `limit` bytes (0: no limit), or null when there is no arena. Any thread.
pub fn create(limit: usize) ?*Heap {
    lock();
    if (!tried) reserveArena();
    if (arena_base == 0) {
        unlock();
        return null;
    }
    const h = spare orelse blk: {
        unlock();
        const fresh = std.heap.page_allocator.create(Heap) catch return null;
        lock();
        break :blk fresh;
    };
    if (h == spare) spare = h.next_spare;
    unlock();
    h.* = .{ .limit = limit };
    _ = heaps.fetchAdd(1, .monotonic);
    return h;
}

/// `n` slabs for `h`, committed, as a run in the list of all runs (its kind is set by the caller).
fn takeSlabs(h: *Heap, n: usize) Error!usize {
    const bytes = n * SLAB;
    if (h.limit != 0 and h.held + bytes > h.limit) return error.Limit;
    lock();
    const i = findRun(n) orelse {
        unlock();
        return error.OutOfMemory;
    };
    unlock();
    if (!commit(slabStart(i), bytes)) {
        lock();
        clearRun(i, n);
        unlock();
        return error.OutOfMemory;
    }
    for (table[i + 1 .. i + n]) |*s| s.* = .{ .heap = h, .kind = .tail, .listed = false, .class = 0, .run = 0, .used = 0, .bump = 0, .free_at = 0, .next = 0, .prev = 0, .all_next = 0, .all_prev = 0 };
    table[i] = .{ .heap = h, .kind = .tail, .listed = false, .class = 0, .run = @intCast(n), .used = 0, .bump = 0, .free_at = 0, .next = 0, .prev = 0, .all_next = h.all, .all_prev = 0 };
    if (h.all != 0) table[h.all - 1].all_prev = @intCast(i + 1);
    h.all = @intCast(i + 1);
    h.held += bytes;
    _ = held_bytes.fetchAdd(bytes, .monotonic);
    return i;
}

/// The run at slab `i` leaves the list of all runs and is decommitted. The caller frees its bits.
fn dropRun(h: *Heap, i: usize) usize {
    const s = &table[i];
    const n: usize = if (s.kind == .small) 1 else s.run;
    if (s.all_prev != 0) table[s.all_prev - 1].all_next = s.all_next else h.all = s.all_next;
    if (s.all_next != 0) table[s.all_next - 1].all_prev = s.all_prev;
    decommit(slabStart(i), n * SLAB);
    @memset(table[i .. i + n], std.mem.zeroes(Slab));
    h.held -= n * SLAB;
    _ = held_bytes.fetchSub(n * SLAB, .monotonic);
    return n;
}

fn giveRun(h: *Heap, i: usize) void {
    const n = dropRun(h, i);
    lock();
    clearRun(i, n);
    unlock();
}

fn link(h: *Heap, i: usize) void {
    const s = &table[i];
    s.listed = true;
    s.prev = 0;
    s.next = h.heads[s.class];
    if (s.next != 0) table[s.next - 1].prev = @intCast(i + 1);
    h.heads[s.class] = @intCast(i + 1);
}

fn unlink(h: *Heap, i: usize) void {
    const s = &table[i];
    s.listed = false;
    if (s.prev != 0) table[s.prev - 1].next = s.next else h.heads[s.class] = s.next;
    if (s.next != 0) table[s.next - 1].prev = s.prev;
}

/// A block of `n` bytes of `h` (its owner thread).
pub fn alloc(h: *Heap, n: usize) Error![*]u8 {
    if (n > SMALL_MAX) {
        const runs = std.math.divCeil(usize, n, SLAB) catch unreachable;
        const i = try takeSlabs(h, runs);
        table[i].kind = .large;
        return @ptrFromInt(slabStart(i));
    }
    const c = classOf(n);
    const size = classSize(c);
    var i: usize = undefined;
    if (h.heads[c] != 0) {
        i = h.heads[c] - 1;
    } else {
        i = try takeSlabs(h, 1);
        table[i].kind = .small;
        table[i].class = @intCast(c);
        table[i].run = 1;
        link(h, i);
    }
    const s = &table[i];
    if (s.used == 0 and (s.bump != 0 or s.free_at != 0)) h.empty -= 1;
    var off: usize = undefined;
    if (s.free_at != 0) {
        off = s.free_at - 1;
        s.free_at = @as(*const u32, @ptrFromInt(slabStart(i) + off)).*;
    } else {
        off = s.bump;
        s.bump += @intCast(size);
    }
    s.used += 1;
    if (s.free_at == 0 and s.bump + size > SLAB) unlink(h, i);
    return @ptrFromInt(slabStart(i) + off);
}

/// The bytes the block at `p` can hold.
pub fn sizeOf(p: usize) usize {
    const s = slabAt(p);
    return if (s.kind == .large) @as(usize, s.run) * SLAB else classSize(s.class);
}

/// Free the block at `p` of `h` (its owner thread).
pub fn free(h: *Heap, p: usize) void {
    const i = (p - arena_base) >> SLAB_SHIFT;
    const s = &table[i];
    std.debug.assert(s.heap == h);
    if (s.kind == .large) return giveRun(h, i);
    const off = p - slabStart(i);
    @as(*u32, @ptrFromInt(p)).* = s.free_at;
    s.free_at = @intCast(off + 1);
    s.used -= 1;
    if (!s.listed) link(h, i);
    if (s.used > 0) return;
    if (h.empty < EMPTY_KEEP) {
        h.empty += 1;
        return;
    }
    unlink(h, i);
    giveRun(h, i);
}

/// The block at `p` of `h` with room for `n` bytes (its owner thread): the same block when it is
/// large enough, else a new one with the bytes.
pub fn realloc(h: *Heap, p: usize, n: usize) Error![*]u8 {
    const old = sizeOf(p);
    if (n <= old) return @ptrFromInt(p);
    const q = try alloc(h, n);
    @memcpy(q[0..old], @as([*]const u8, @ptrFromInt(p))[0..old]);
    free(h, p);
    return q;
}

/// The owner is done with `h`, but a block of it lives on (a job's answer). The empty slabs go
/// now, the rest at the first `freeOutside`.
pub fn retire(h: *Heap) void {
    var at = h.all;
    while (at != 0) {
        const i = at - 1;
        at = table[i].all_next;
        if (table[i].kind == .small and table[i].used == 0) giveRun(h, i);
    }
    if (h.all == 0) return release(h);
    h.state.store(.retired, .release);
}

/// Every slab of `h` goes back. The owner, or the thread that freed a block of a retired heap.
pub fn release(h: *Heap) void {
    var runs: [64][2]usize = undefined;
    var k: usize = 0;
    while (h.all != 0) {
        const i = h.all - 1;
        runs[k] = .{ i, dropRun(h, i) };
        k += 1;
        if (k == runs.len or h.all == 0) {
            lock();
            for (runs[0..k]) |r| clearRun(r[0], r[1]);
            unlock();
            k = 0;
        }
    }
    h.state.store(.released, .release);
    _ = heaps.fetchSub(1, .monotonic);
    lock();
    h.next_spare = spare;
    spare = h;
    unlock();
}

/// A free of the block at `p` (in the arena) by a thread that does not own its heap: a retired
/// heap goes back whole. Any other free is a stray: it is counted, and the block stays.
pub fn freeOutside(p: usize) void {
    const h = ownerOf(p) orelse {
        _ = strays.fetchAdd(1, .monotonic);
        return;
    };
    if (h.state.cmpxchgStrong(.retired, .released, .acq_rel, .acquire) == null) return release(h);
    _ = strays.fetchAdd(1, .monotonic);
}

// ---------------------------------------------------------------- tests

const testing = std.testing;

test "heap: the classes cover every small size with at most a quarter of waste" {
    try testing.expectEqual(@as(usize, 32768), classSize(CLASSES - 1));
    var n: usize = 1;
    while (n <= SMALL_MAX) : (n += 1) {
        const c = classOf(n);
        try testing.expect(classSize(c) >= n);
        try testing.expect(classSize(c) % ALIGN == 0);
        if (c > 0) try testing.expect(classSize(c - 1) < n);
    }
}

test "heap: no pointer is owned until the arena's base is published" {
    const base = arena_base;
    const len = arena_len;
    defer {
        arena_len = len;
        @atomicStore(usize, &arena_base, base, .release);
    }
    // The state inside `reserveArena`: the length is set, the base is not yet.
    @atomicStore(usize, &arena_base, 0, .release);
    arena_len = 1 << 30;
    // A block of the shared heap, at a low address: its free must not come to the arena.
    try testing.expect(!owns(0x1000));
}

test "heap: small blocks of each class, reuse after free, 16-byte alignment" {
    const h = create(0) orelse return error.SkipZigTest;
    defer release(h);
    var ps: [CLASSES][3][*]u8 = undefined;
    for (0..CLASSES) |c| {
        for (&ps[c], 0..) |*p, k| {
            p.* = try alloc(h, classSize(c));
            try testing.expect(owns(@intFromPtr(p.*)));
            try testing.expect(@intFromPtr(p.*) % ALIGN == 0);
            @memset(p.*[0..classSize(c)], @intCast(c + k));
        }
    }
    for (0..CLASSES) |c| for (ps[c], 0..) |p, k| {
        try testing.expect(std.mem.allEqual(u8, p[0..classSize(c)], @intCast(c + k)));
    };
    const again = ps[5][1];
    free(h, @intFromPtr(again));
    try testing.expectEqual(again, try alloc(h, classSize(5)));
}

test "heap: a large block is a run of slabs, given back at its free" {
    const h = create(0) orelse return error.SkipZigTest;
    defer release(h);
    const before = h.held;
    const p = try alloc(h, 3 * SLAB + 1);
    try testing.expectEqual(@as(usize, 4) * SLAB, sizeOf(@intFromPtr(p)));
    try testing.expectEqual(before + 4 * SLAB, h.held);
    p[4 * SLAB - 1] = 7;
    free(h, @intFromPtr(p));
    try testing.expectEqual(before, h.held);
}

test "heap: realloc keeps the bytes, in place while the block is large enough" {
    const h = create(0) orelse return error.SkipZigTest;
    defer release(h);
    var p = try alloc(h, 20);
    @memcpy(p[0..5], "hello");
    try testing.expectEqual(p, try realloc(h, @intFromPtr(p), 32));
    p = try realloc(h, @intFromPtr(p), 1000);
    try testing.expectEqualStrings("hello", p[0..5]);
    p = try realloc(h, @intFromPtr(p), 200_000);
    try testing.expectEqualStrings("hello", p[0..5]);
    try testing.expectEqual(p, try realloc(h, @intFromPtr(p), 250_000));
    free(h, @intFromPtr(p));
}

test "heap: the limit refuses a block past it, and a free makes room again" {
    const h = create(4 * SLAB) orelse return error.SkipZigTest;
    defer release(h);
    const big = try alloc(h, 3 * SLAB);
    try testing.expectError(error.Limit, alloc(h, 2 * SLAB));
    _ = try alloc(h, 100);
    free(h, @intFromPtr(big));
    _ = try alloc(h, 2 * SLAB);
}

test "heap: a release gives back every slab; a retired heap goes at the free of its answer" {
    const bytes0 = held_bytes.load(.monotonic);
    const heaps0 = heaps.load(.monotonic);
    const h = create(0) orelse return error.SkipZigTest;
    for (0..2000) |k| _ = try alloc(h, 16 + k % 3000);
    _ = try alloc(h, 5 * SLAB);
    try testing.expect(held_bytes.load(.monotonic) > bytes0 + 5 * SLAB);
    release(h);
    try testing.expectEqual(bytes0, held_bytes.load(.monotonic));
    try testing.expectEqual(heaps0, heaps.load(.monotonic));

    // A job frees its scratch blocks and keeps an answer. The retire gives back the empty slabs.
    const j = create(0).?;
    var scratch: [50][*]u8 = undefined;
    for (&scratch) |*s| s.* = try alloc(j, 3000);
    const answer = try alloc(j, 40);
    for (scratch) |s| free(j, @intFromPtr(s));
    retire(j);
    try testing.expectEqual(bytes0 + SLAB, held_bytes.load(.monotonic));
    // The main thread drops the answer.
    const t = try std.Thread.spawn(.{}, freeOutside, .{@intFromPtr(answer)});
    t.join();
    try testing.expectEqual(bytes0, held_bytes.load(.monotonic));
    try testing.expectEqual(heaps0, heaps.load(.monotonic));
    // The `Heap` is used again.
    const k = create(0).?;
    try testing.expectEqual(j, k);
    release(k);
}

test "heap: 100 heaps that end leave no slab, and the arena takes them again" {
    const bytes0 = held_bytes.load(.monotonic);
    for (0..100) |n| {
        const h = create(0) orelse return error.SkipZigTest;
        for (0..200) |k| _ = try alloc(h, 8 + (k * 37 + n) % 40_000);
        if (n % 2 == 0) {
            release(h);
            continue;
        }
        retire(h);
        try testing.expect(h.state.load(.monotonic) == .retired);
        freeOutside(slabStart(h.all - 1));
    }
    try testing.expectEqual(bytes0, held_bytes.load(.monotonic));
}
