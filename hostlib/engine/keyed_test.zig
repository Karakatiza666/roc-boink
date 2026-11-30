//! Black-box tests of the keyed reconcile (`keyed.zig`, `lis.zig`), through their public
//! names only: the cases by hand, long lists, duplicate keys, out of memory. A longest
//! increasing subsequence is tested by what it must satisfy (increasing, as long as any),
//! not by which one it is. The seeded loops over short lists are keyed_fuzz_test.zig.

const std = @import("std");
const keyed = @import("keyed.zig");
const lis = @import("lis.zig");
const t = std.testing;
const NO = keyed.NO_MATCH;

// ---- models ----

/// The length of a longest increasing subsequence of the values that are not NO, all below
/// `limit`: a Fenwick tree over the values holds the best length that ends at each one.
fn bestLength(xs: []const u32, limit: usize) !usize {
    const best = try t.allocator.alloc(usize, limit + 1);
    defer t.allocator.free(best);
    @memset(best, 0);
    var out: usize = 0;
    for (xs) |x| {
        if (x == NO) continue;
        var here: usize = 0;
        var i: usize = x;
        while (i > 0) : (i &= i - 1) here = @max(here, best[i]);
        here += 1;
        i = x + 1;
        while (i <= limit) : (i += i & (~i + 1)) best[i] = @max(best[i], here);
        out = @max(out, here);
    }
    return out;
}

const FILL: u32 = 7;

/// `markStay` on the window [lo, hi) of `xs` (values below `limit`): what it sets, what it
/// returns and what it leaves alone.
fn expectStay(xs: []const u32, lo: usize, hi: usize, limit: usize) !void {
    const gpa = t.allocator;
    const stay = try gpa.alloc(u32, xs.len + 1);
    defer gpa.free(stay);
    const work = try gpa.alloc(u32, 2 * hi + 2);
    defer gpa.free(work);
    @memset(stay, FILL);
    @memset(work, 0xA5A5_A5A5);
    const n = lis.markStay(xs.ptr, lo, hi, stay.ptr, work[0..].ptr, work[hi + 1 ..].ptr);
    try t.expectEqual(try bestLength(xs[lo..hi], limit), n);
    // The scratch is `hi` words each: nothing is written past it.
    try t.expectEqual(@as(u32, 0xA5A5_A5A5), work[hi]);
    try t.expectEqual(@as(u32, 0xA5A5_A5A5), work[2 * hi + 1]);
    var prev: ?u32 = null;
    var set: usize = 0;
    for (stay, 0..) |s, k| {
        if (s == FILL) continue;
        try t.expectEqual(@as(u32, 1), s);
        try t.expect(k >= lo and k < hi);
        try t.expect(xs[k] != NO);
        if (prev) |p| try t.expect(xs[k] > p);
        prev = xs[k];
        set += 1;
    }
    try t.expectEqual(n, set);
}

fn expectStayAll(xs: []const u32) !void {
    try expectStay(xs, 0, xs.len, xs.len);
}

/// The stay set of `xs`, for the cases with one answer only.
fn expectStaySet(xs: []const u32, want: []const u32) !void {
    try expectStayAll(xs);
    var stay: [16]u32 = @splat(0);
    var a: [16]u32 = undefined;
    var b: [16]u32 = undefined;
    _ = lis.markStay(xs.ptr, 0, xs.len, &stay, &a, &b);
    try t.expectEqualSlices(u32, want, stay[0..xs.len]);
}

/// The plan of `old` and `new` against a model with a std hash map: each key belongs to its
/// first old item, the first new key takes it, every other new key is a new item.
fn expectPlan(old: []const []const u8, new: []const []const u8) !void {
    const gpa = t.allocator;
    const p = try keyed.plan(gpa, old, new);
    defer p.deinit(gpa);
    try t.expectEqual(new.len, p.m4n.len);
    try t.expectEqual(new.len, p.stay.len);
    try t.expectEqual(old.len, p.used.len);
    var holders: std.StringHashMapUnmanaged(u32) = .empty;
    defer holders.deinit(gpa);
    for (old, 0..) |key, j| {
        const e = try holders.getOrPut(gpa, key);
        if (!e.found_existing) e.value_ptr.* = @intCast(j);
    }
    const taken = try gpa.alloc(bool, old.len);
    defer gpa.free(taken);
    @memset(taken, false);
    var kept: usize = 0;
    for (new, p.m4n) |key, got| {
        // A taken key has no holder any more.
        const want = if (holders.fetchRemove(key)) |e| e.value else NO;
        try t.expectEqual(want, got);
        if (want == NO) continue;
        taken[want] = true;
        kept += 1;
    }
    try t.expectEqualSlices(bool, taken, p.used);
    var prev: ?u32 = null;
    var stays: usize = 0;
    for (p.m4n, p.stay) |m, s| {
        if (!s) continue;
        try t.expect(m != NO);
        if (prev) |q| try t.expect(m > q);
        prev = m;
        stays += 1;
    }
    try t.expectEqual(try bestLength(p.m4n, old.len), stays);
    try t.expectEqual(kept - stays, p.moves());
}

/// One key for each letter.
fn letters(comptime s: []const u8) [s.len][]const u8 {
    var out: [s.len][]const u8 = undefined;
    for (&out, 0..) |*k, i| k.* = s[i..][0..1];
    return out;
}

/// The plan of two letter lists, checked against the model, for the exact asserts of a case.
fn planOf(comptime old: []const u8, comptime new: []const u8) !keyed.Plan {
    const o = letters(old);
    const n = letters(new);
    try expectPlan(&o, &n);
    return keyed.plan(t.allocator, &o, &n);
}

/// `n` keys "row number K", with a long shared prefix.
const Rows = struct {
    text: []u8,
    keys: [][]const u8,
    fn init(n: usize) !Rows {
        const width = 40;
        const text = try t.allocator.alloc(u8, n * width);
        errdefer t.allocator.free(text);
        const keys = try t.allocator.alloc([]const u8, n);
        for (keys, 0..) |*k, i| {
            const at = text[i * width ..][0..width];
            k.* = std.fmt.bufPrint(at, "a shared prefix of a row, number {d}", .{i}) catch unreachable;
        }
        return .{ .text = text, .keys = keys };
    }
    fn deinit(r: Rows) void {
        t.allocator.free(r.text);
        t.allocator.free(r.keys);
    }
};

// ---- markStay ----

test "reverse keeps one item in place" {
    try expectStayAll(&.{ 3, 2, 1, 0 });
    try t.expectEqual(@as(usize, 1), try bestLength(&.{ 3, 2, 1, 0 }, 4));
}

test "one item moved to the front: the rest stay" {
    try expectStaySet(&.{ 3, 0, 1, 2 }, &.{ 0, 1, 1, 1 });
}

test "new items are skipped" {
    try expectStaySet(&.{ 0, NO, 1, 2 }, &.{ 1, 0, 1, 1 });
}

test "swap of two rows in a long list moves two" {
    try expectStaySet(&.{ 0, 8, 2, 3, 4, 5, 6, 7, 1, 9 }, &.{ 1, 0, 1, 1, 1, 1, 1, 1, 0, 1 });
}

test "markStay: an empty window, and one with only new items" {
    const xs = [_]u32{ 2, NO, NO, 0, 1 };
    try expectStay(&xs, 0, 0, 5);
    try expectStay(&xs, 1, 1, 5);
    try expectStay(&xs, 5, 5, 5);
    try expectStay(&xs, 1, 3, 5);
    try expectStayAll(&.{ NO, NO, NO });
    try expectStayAll(&.{0});
}

test "markStay: every window of a list leaves the rest of the list alone" {
    const xs = [_]u32{ 9, 1, NO, 4, 2, 8, NO, 3, 5, 0, 7, 6 };
    for (0..xs.len + 1) |hi| for (0..hi + 1) |lo| try expectStay(&xs, lo, hi, 10);
}

test "markStay: equal positions end, and the stay set is strictly increasing" {
    try expectStay(&.{ 4, 4, 4, 4 }, 0, 4, 5);
    try expectStay(&.{ 1, 2, 2, 3, 1, 2, 3, 3 }, 0, 8, 4);
}

test "markStay: long lists" {
    const n = 6_000;
    const xs = try t.allocator.alloc(u32, n);
    defer t.allocator.free(xs);
    var prng = std.Random.DefaultPrng.init(0x11_57);
    const r = prng.random();
    for (xs, 0..) |*x, i| x.* = @intCast(i);
    try expectStayAll(xs); // sorted
    std.mem.reverse(u32, xs);
    try expectStayAll(xs);
    r.shuffle(u32, xs);
    try expectStayAll(xs);
    try expectStay(xs, n / 3, n - 5, n);
    for (xs) |*x| if (r.uintLessThan(u8, 4) == 0) {
        x.* = NO;
    };
    try expectStayAll(xs);
    // Runs: 100 ascending runs, each below the one before.
    for (xs, 0..) |*x, i| x.* = @intCast((99 - i / 60) * 60 + i % 60);
    try expectStayAll(xs);
    // The same runs, each above the one before but for its last.
    for (xs, 0..) |*x, i| x.* = @intCast(if (i % 60 == 59) i - 59 else i + 1);
    try expectStayAll(xs);
}

// ---- plan ----

test "reverse of 4 keeps all and moves 3 (TestHost reverse expect)" {
    const p = try planOf("abcd", "dcba");
    defer p.deinit(t.allocator);
    try t.expectEqualSlices(u32, &.{ 3, 2, 1, 0 }, p.m4n);
    try t.expectEqual(@as(usize, 3), p.moves());
}

test "new key mounts, gone key is removed, the rest stay" {
    const p = try planOf("abcd", "axcd");
    defer p.deinit(t.allocator);
    try t.expectEqualSlices(u32, &.{ 0, NO, 2, 3 }, p.m4n);
    try t.expectEqualSlices(bool, &.{ true, false, true, true }, p.used);
    try t.expectEqualSlices(bool, &.{ true, false, true, true }, p.stay);
    try t.expectEqual(@as(usize, 0), p.moves());
}

test "swap of rows 1 and 8 of 10 moves 2" {
    const p = try planOf("abcdefghij", "aicdefghbj");
    defer p.deinit(t.allocator);
    try t.expectEqual(@as(usize, 2), p.moves());
    for (p.used) |u| try t.expect(u);
}

test "a duplicate new key is a new item" {
    const p = try planOf("ab", "aab");
    defer p.deinit(t.allocator);
    try t.expectEqualSlices(u32, &.{ 0, NO, 1 }, p.m4n);
}

test "remove all and add all" {
    const p = try planOf("abc", "xyz");
    defer p.deinit(t.allocator);
    try t.expectEqualSlices(u32, &.{ NO, NO, NO }, p.m4n);
    try t.expectEqualSlices(bool, &.{ false, false, false }, p.used);
}

test "plan: empty lists" {
    try expectPlan(&.{}, &.{});
    const some = letters("abc");
    try expectPlan(&.{}, &some);
    try expectPlan(&some, &.{});
    const many = letters("abcdefghijklmnopqrstuvwxyz");
    try expectPlan(&many, &.{});
    try expectPlan(&.{}, &many);
}

test "plan: the first old holder of a duplicate key, once, in a short and a long list" {
    const p = try planOf("aba", "aa");
    defer p.deinit(t.allocator);
    try t.expectEqualSlices(u32, &.{ 0, NO }, p.m4n);
    try t.expectEqualSlices(bool, &.{ true, false, false }, p.used);
    const q = try planOf("abcdefghijabcdefghij", "jihgfedcbajihgfedcba");
    defer q.deinit(t.allocator);
    for (q.used, 0..) |u, j| try t.expectEqual(j < 10, u);
    // One key only, many times.
    const same: [500][]const u8 = @splat("k");
    try expectPlan(&same, &same);
    try expectPlan(&same, same[0..3]);
    try expectPlan(same[0..3], &same);
}

test "plan: every old length from 0 to 40, reversed and rotated" {
    const rows = try Rows.init(41);
    defer rows.deinit();
    var new: [41][]const u8 = undefined;
    for (0..41) |n| {
        @memcpy(new[0..n], rows.keys[0..n]);
        std.mem.reverse([]const u8, new[0..n]);
        try expectPlan(rows.keys[0..n], new[0..n]);
        @memcpy(new[0..n], rows.keys[0..n]);
        if (n > 0) std.mem.rotate([]const u8, new[0..n], 1);
        try expectPlan(rows.keys[0..n], new[0..n]);
    }
}

test "plan: keys that differ in one place only" {
    var text: [40][300]u8 = undefined;
    var old: [40][]const u8 = undefined;
    var new: [40][]const u8 = undefined;
    for (&text, 0..) |*s, i| {
        s.* = @splat('x');
        // The last byte, the first byte, or the length; NUL and 0xFF bytes too.
        if (i < 20) s[299] = @intCast(i) else s[0] = @intCast(256 - i + 19);
        old[i] = s;
    }
    for (0..40) |i| new[i] = old[(i * 7) % 40];
    try expectPlan(&old, &new);
    for (0..40) |i| old[i] = text[39][1..][0 .. 250 + i];
    for (0..40) |i| new[i] = old[39 - i];
    try expectPlan(&old, &new);
    const nul = [_][]const u8{ "", "\x00", "\x00\x00", "a", "a\x00", "\x00a", "\xff", "\xff\xff", "a\xff", "b" };
    for (0..10) |i| new[i] = nul[9 - i];
    try expectPlan(&nul, new[0..10]);
    try expectPlan(nul[0..5], new[0..10]);
}

test "plan: the keys are compared by their bytes, not by their address" {
    const rows = try Rows.init(30);
    defer rows.deinit();
    const again = try Rows.init(30);
    defer again.deinit();
    try expectPlan(rows.keys, again.keys);
    try expectPlan(rows.keys[0..6], again.keys[0..6]);
}

test "plan: 5,000 rows" {
    const n = 5_000;
    const rows = try Rows.init(n + 1_000);
    defer rows.deinit();
    const old = rows.keys[0..n];
    const new = try t.allocator.dupe([]const u8, old);
    defer t.allocator.free(new);
    try expectPlan(old, new); // unchanged
    std.mem.swap([]const u8, &new[1], &new[n - 2]);
    try expectPlan(old, new);
    @memcpy(new, old);
    std.mem.rotate([]const u8, new, 1);
    try expectPlan(old, new);
    @memcpy(new, old);
    std.mem.reverse([]const u8, new);
    try expectPlan(old, new);
    var prng = std.Random.DefaultPrng.init(0x5eed);
    const r = prng.random();
    r.shuffle([]const u8, new);
    try expectPlan(old, new);
    // A fifth of the rows replaced, some keys twice.
    for (0..1_000) |i| new[r.uintLessThan(usize, n)] = rows.keys[n + i];
    for (0..200) |_| new[r.uintLessThan(usize, n)] = new[r.uintLessThan(usize, n)];
    try expectPlan(old, new);
    try expectPlan(old, new[0..3]);
    try expectPlan(old[0..3], new);
    try expectPlan(old[0 .. n / 2], rows.keys[n / 2 .. n]); // nothing in common
}

test "plan and firstDuplicate: the same answer each time" {
    const rows = try Rows.init(300);
    defer rows.deinit();
    const new = try t.allocator.dupe([]const u8, rows.keys);
    defer t.allocator.free(new);
    var prng = std.Random.DefaultPrng.init(3);
    prng.random().shuffle([]const u8, new);
    const a = try keyed.plan(t.allocator, rows.keys, new);
    defer a.deinit(t.allocator);
    const b = try keyed.plan(t.allocator, rows.keys, new);
    defer b.deinit(t.allocator);
    try t.expectEqualSlices(u32, a.m4n, b.m4n);
    try t.expectEqualSlices(bool, a.stay, b.stay);
    try t.expectEqualSlices(bool, a.used, b.used);
}

test "plan: the result does not hold on to the keys" {
    var text: [12]u8 = "abcdefghijkl".*;
    var old: [12][]const u8 = undefined;
    for (&old, 0..) |*k, i| k.* = text[i..][0..1];
    const p = try keyed.plan(t.allocator, &old, &old);
    defer p.deinit(t.allocator);
    @memset(&text, 'z');
    @memset(&old, "");
    for (p.m4n, p.stay, 0..) |m, s, i| {
        try t.expectEqual(i, m);
        try t.expect(s);
    }
    try t.expectEqual(@as(usize, 0), p.moves());
}

// ---- firstDuplicate ----

fn expectDuplicate(ks: []const []const u8, want: ?[2]usize) !void {
    try t.expectEqual(want, try keyed.firstDuplicate(t.allocator, ks));
}

test "first duplicate key" {
    try expectDuplicate(&letters("abcb"), .{ 1, 3 });
    try expectDuplicate(&letters("abcd"), null);
}

test "first duplicate key: no keys, one key, the empty key" {
    try expectDuplicate(&.{}, null);
    try expectDuplicate(&.{""}, null);
    try expectDuplicate(&.{ "", "" }, .{ 0, 1 });
    try expectDuplicate(&.{ "", "a", "" }, .{ 0, 2 });
}

test "first duplicate key: the pair that closes first" {
    try expectDuplicate(&letters("abba"), .{ 1, 2 });
    try expectDuplicate(&letters("abab"), .{ 0, 2 });
    try expectDuplicate(&letters("aaa"), .{ 0, 1 });
    try expectDuplicate(&letters("bab"), .{ 0, 2 });
}

test "first duplicate key: short lists against a slow model" {
    var prng = std.Random.DefaultPrng.init(0xd0b1e);
    const r = prng.random();
    const names = try Rows.init(64);
    defer names.deinit();
    var ks: [48][]const u8 = undefined;
    for (0..3_000) |_| {
        const n = r.uintLessThan(usize, ks.len + 1);
        for (ks[0..n]) |*k| k.* = names.keys[r.uintLessThan(usize, 64)];
        var want: ?[2]usize = null;
        outer: for (0..n) |b| for (0..b) |a| {
            if (!std.mem.eql(u8, ks[a], ks[b])) continue;
            want = .{ a, b };
            break :outer;
        };
        try expectDuplicate(ks[0..n], want);
    }
}

test "first duplicate key: 3,000 keys" {
    const rows = try Rows.init(3_000);
    defer rows.deinit();
    try expectDuplicate(rows.keys, null);
    rows.keys[2_999] = rows.keys[0];
    try expectDuplicate(rows.keys, .{ 0, 2_999 });
    rows.keys[1_500] = rows.keys[1_499];
    try expectDuplicate(rows.keys, .{ 1_499, 1_500 });
}

// ---- memory ----

fn planOnce(gpa: std.mem.Allocator, old: []const []const u8, new: []const []const u8) !void {
    const p = try keyed.plan(gpa, old, new);
    p.deinit(gpa);
}

fn duplicateOnce(gpa: std.mem.Allocator, ks: []const []const u8) !void {
    _ = try keyed.firstDuplicate(gpa, ks);
}

test "out of memory: each allocation that fails gives the error and leaks nothing" {
    const rows = try Rows.init(60);
    defer rows.deinit();
    const back = try t.allocator.dupe([]const u8, rows.keys);
    defer t.allocator.free(back);
    std.mem.reverse([]const u8, back);
    for ([_]usize{ 0, 1, 2, 3, 5, 12, 17, 33, 60 }) |o| for ([_]usize{ 0, 1, 12, 60 }) |n| {
        // A plan of two empty lists may need no memory; checkAllAllocationFailures takes that.
        try t.checkAllAllocationFailures(t.allocator, planOnce, .{ rows.keys[0..o], back[0..n] });
    };
    for ([_]usize{ 0, 1, 2, 60 }) |n| try t.checkAllAllocationFailures(t.allocator, duplicateOnce, .{rows.keys[0..n]});
    back[40] = back[3];
    try t.checkAllAllocationFailures(t.allocator, duplicateOnce, .{back});
}

test "the number of allocations does not grow with the list" {
    const rows = try Rows.init(5_000);
    defer rows.deinit();
    var count = [2]usize{ 0, 0 };
    for ([_]usize{ 100, 5_000 }, &count) |n, *c| {
        var counting = t.FailingAllocator.init(t.allocator, .{});
        try planOnce(counting.allocator(), rows.keys[0..n], rows.keys[0..n]);
        try duplicateOnce(counting.allocator(), rows.keys[0..n]);
        c.* = counting.allocations;
        try t.expectEqual(counting.allocated_bytes, counting.freed_bytes);
    }
    try t.expectEqual(count[0], count[1]);
}
