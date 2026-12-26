//! Frame counters of the check hosts (docs/design/gpu-game-design.md C11, 7.3): the web check
//! host and the DVUI spec hosts count each call of `roc_frame`. Specs read them (`(host frame-stats
//! reset)`, `(host expect frame-stats NAME [max] N)`), and the next turn gets the last one's counts as
//! a `FrameStats` report. No release host has any of this.
const std = @import("std");
const builtin = @import("builtin");

/// The counters, in the order of the web `stat_all(18 + k)`. Totals since the last reset:
/// `turns`, `vsync`, `arrival`, `lists` (command lists with more than the contract word),
/// `reads` (answers given), `dropped` (`CommandInvalid` and `Unsupported` reports given), `moved`
/// (turns whose list has another data pointer or capacity than the list before), `shared`
/// (turns whose list is not held twice at return: the model and `out`), `refreshes` (turns
/// followed by a labeled refresh or a stale-hole report of the loop). `allocs` and `bytes`:
/// the most Roc allocations and bytes of one `roc_frame` since the last reset. `largest`: the
/// largest single Roc request (`roc_alloc` or `roc_realloc`) in one `roc_frame` since the
/// last reset (a copy of a store is one large request; the allocator calls `note`).
pub const Name = enum(u32) { turns, vsync, arrival, lists, reads, dropped, allocs, bytes, moved, shared, refreshes, largest };
const N = 12;

/// The largest request since `given`, of this thread (the DVUI job threads run Roc too).
const Largest = if (builtin.cpu.arch.isWasm() or builtin.single_threaded) struct {
    var v: usize = 0;
} else struct {
    threadlocal var v: usize = 0;
};

/// A Roc request of `len` bytes (hostlib/alloc.zig on the web, roc.zig `count` on DVUI).
pub inline fn note(len: usize) void {
    if (len > Largest.v) Largest.v = len;
}

/// The report op of `FrameStats` (core `Frame.decode`): allocations, bytes, moved of the last turn.
pub const report_op: u32 = 0x8008;
pub const report_len = 16;

pub const Stats = struct {
    n: [N]u32 = @splat(0),
    last: [3]u32 = @splat(0),
    ran: bool = false,
    ptr: usize = 0,
    cap: usize = 0,

    pub fn get(s: *const Stats, k: u32) u32 {
        return if (k < N) s.n[k] else 0;
    }

    /// Zero the counts. The list of the last turn is kept, so a move after a warm-up counts.
    pub fn reset(s: *Stats) void {
        s.n = @splat(0);
    }

    /// The `FrameStats` record for the next turn, or null before the first.
    pub fn report(s: *const Stats) ?[report_len]u8 {
        if (!s.ran) return null;
        var out: [report_len]u8 = undefined;
        const words = [4]u32{ report_op | (report_len / 4) << 16, s.last[0], s.last[1], s.last[2] };
        for (words, 0..) |w, i| std.mem.writeInt(u32, out[i * 4 ..][0..4], w, .little);
        return out;
    }

    /// Before the call: what the turn is given.
    pub fn given(s: *Stats, arrival: bool, readbacks: []const u8, events: []const u8) void {
        Largest.v = 0;
        s.add(.turns, 1);
        s.add(if (arrival) .arrival else .vsync, 1);
        // An answer starts with its length in words, a report with its op and length.
        var at: usize = 4;
        while (at + 4 <= readbacks.len) {
            const len = 4 * @as(usize, word(readbacks, at));
            if (len == 0) break;
            s.add(.reads, 1);
            at += len;
        }
        at = 4;
        while (at + 4 <= events.len) {
            const head = word(events, at);
            const len = 4 * @as(usize, head >> 16);
            if (len == 0) break;
            // `CommandInvalid` (0x8001) and `Unsupported` (0x8005).
            if (head & 0xffff == 0x8001 or head & 0xffff == 0x8005) s.add(.dropped, 1);
            at += len;
        }
    }

    /// The turn was followed by a labeled refresh of the view.
    pub fn refreshed(s: *Stats) void {
        s.add(.refreshes, 1);
    }

    /// After the call: its allocations and the list it gave (`ptr`, `cap`: the list's words;
    /// `holders`: the reference count of its allocation; all 0 for an empty list).
    pub fn done(s: *Stats, allocs: usize, bytes: usize, len: usize, ptr: usize, cap: usize, holders: isize) void {
        const a: u32 = @truncate(allocs);
        const b: u32 = @truncate(bytes);
        var moved = false;
        if (len > 0) {
            moved = s.ptr != 0 and (s.ptr != ptr or s.cap != cap);
            s.ptr = ptr;
            s.cap = cap;
            if (len > 4) s.add(.lists, 1);
            if (holders != 2) s.add(.shared, 1);
        }
        if (moved) s.add(.moved, 1);
        s.n[@backingInt(Name.allocs)] = @max(s.get(@backingInt(Name.allocs)), a);
        s.n[@backingInt(Name.bytes)] = @max(s.get(@backingInt(Name.bytes)), b);
        // A turn with no allocation has no largest request; `Largest` may hold one from
        // before `given` only when no `given` ran (a test).
        const big: u32 = if (allocs == 0) 0 else @truncate(Largest.v);
        s.n[@backingInt(Name.largest)] = @max(s.get(@backingInt(Name.largest)), big);
        s.last = .{ a, b, @intFromBool(moved) };
        s.ran = true;
    }

    fn add(s: *Stats, k: Name, by: u32) void {
        s.n[@backingInt(k)] +%= by;
    }
};

/// The allocation of a Roc list: its data, or for a slice the data that `cap` names.
pub fn allocation(ptr: usize, cap: usize) usize {
    return if (cap & 1 != 0) cap - 1 else ptr;
}

fn word(b: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, b[at..][0..4], .little);
}

test "the counts of two turns, a report and a reset" {
    var s: Stats = .{};
    try std.testing.expectEqual(null, s.report());
    const reads = [_]u8{ 1, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0 };
    const events = [_]u8{ 1, 0, 0, 0, 0x01, 0x80, 1, 0, 0x02, 0x80, 1, 0, 0x05, 0x80, 1, 0 };
    s.given(false, &reads, &events);
    note(24);
    note(16);
    s.done(3, 40, 8, 100, 16, 2);
    s.given(true, "", "");
    note(90);
    s.done(2, 90, 8, 200, 16, 3);
    s.given(false, "", "");
    note(1);
    s.done(1, 1, 0, 0, 0, 0);
    s.refreshed();
    try std.testing.expectEqualSlices(u32, &.{ 3, 2, 1, 2, 2, 2, 3, 90, 1, 1, 1, 90 }, &s.n);
    try std.testing.expectEqualSlices(u8, &.{ 0x08, 0x80, 4, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0 }, &s.report().?);
    s.reset();
    s.given(false, "", "");
    note(1);
    s.done(1, 1, 8, 300, 16, 2);
    try std.testing.expectEqual(1, s.get(@backingInt(Name.moved)));
    try std.testing.expectEqual(1, s.get(@backingInt(Name.largest)));
    // `given` starts the largest request again: 1000 before it does not count.
    note(1000);
    s.given(false, "", "");
    s.done(0, 0, 8, 300, 16, 2);
    try std.testing.expectEqual(1, s.get(@backingInt(Name.largest)));
    try std.testing.expectEqual(0, s.get(99));
    try std.testing.expectEqual(64, allocation(64, 8));
    try std.testing.expectEqual(32, allocation(64, 33));
}
