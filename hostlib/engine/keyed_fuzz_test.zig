//! FZ1 (docs/BOINK_SPECS.md section 10): `keyed.plan` and `lis.markStay` against a
//! slow model, in seeded loops with a step limit. A failure prints its seed, its case
//! and the old and new keys, so it replays.
//!
//! Properties of `plan(old, new)`:
//! - `m4n` and `used` equal the model: each new key takes the first old holder of its
//!   key, once; a later duplicate is a new item.
//! - Applying the plan (remove the unused, then from the back: mount new items and
//!   move the kept items that do not stay, each before its right neighbour) turns the
//!   old nodes into the new keys, each kept node being its old one.
//! - The stay set is strictly increasing in old position and as long as the LIS
//!   (O(n^2) dynamic programming), so the moves are minimal; `moves()` counts them.
//! `markStay` is also driven directly, with NO_MATCH gaps and `lo > 0`.

const std = @import("std");
const keyed = @import("keyed.zig");
const lis = @import("lis.zig");
const NO = keyed.NO_MATCH;

/// Step limits: cases per seed for each loop.
const PLAN_CASES: usize = 2_000;
const LIS_CASES: usize = 1_000;
/// Fixed seeds; a failure names the one that failed.
const SEEDS = [_]u64{ 0x5eed, 1, 2, 3, 0xdead_beef, 0xb01_4c, 42, 7_777, 0x1234_5678, 99 };
/// Old lists of 0 to 48 keys: both the linear path (`<= 8`) and the hash path run.
const MAXN: usize = 48;
const MAXNEW: usize = MAXN * 2 + 4;

/// 64 key names of different lengths with shared prefixes ("6" and "63"), and one
/// empty key, so a compare of a prefix, a length or a first byte is wrong somewhere.
const NAMES = [64][]const u8{
    "", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15",
    "16", "17", "18", "19", "20", "21", "22", "23", "24", "25", "26", "27", "28", "29", "30", "31",
    "32", "33", "34", "35", "36", "37", "38", "39", "40", "41", "42", "43", "44", "45", "46", "47",
    "48", "49", "50", "51", "52", "53", "54", "55", "56", "57", "58", "59", "60", "61", "62", "63",
};

fn lisLen(xs: []const u32) usize {
    var best: [MAXNEW]usize = undefined;
    var out: usize = 0;
    for (xs, 0..) |x, i| {
        best[i] = 0;
        if (x == NO) continue;
        best[i] = 1;
        for (0..i) |j| {
            if (xs[j] != NO and xs[j] < x and best[j] + 1 > best[i]) best[i] = best[j] + 1;
        }
        out = @max(out, best[i]);
    }
    return out;
}

fn checkPlan(gpa: std.mem.Allocator, old: []const []const u8, new: []const []const u8) !void {
    const p = try keyed.plan(gpa, old, new);
    defer p.deinit(gpa);
    try std.testing.expectEqual(new.len, p.m4n.len);
    try std.testing.expectEqual(new.len, p.stay.len);
    try std.testing.expectEqual(old.len, p.used.len);

    // Model match: each new key takes the first old holder of its key, once.
    var taken: [MAXN]bool = @splat(false);
    var want: [MAXNEW]u32 = undefined;
    var matched: usize = 0;
    for (new, 0..) |nk, k| {
        want[k] = NO;
        for (old, 0..) |ok, j| {
            if (std.mem.eql(u8, nk, ok)) {
                if (!taken[j]) {
                    want[k] = @intCast(j);
                    taken[j] = true;
                    matched += 1;
                }
                break;
            }
        }
    }
    try std.testing.expectEqualSlices(u32, want[0..new.len], p.m4n);
    try std.testing.expectEqualSlices(bool, taken[0..old.len], p.used);

    // Stay: a strictly increasing run of kept old positions, as long as the LIS.
    var last: ?u32 = null;
    var stays: usize = 0;
    for (p.m4n, p.stay) |m, s| {
        if (!s) continue;
        try std.testing.expect(m != NO);
        if (last) |l| try std.testing.expect(m > l);
        last = m;
        stays += 1;
    }
    try std.testing.expectEqual(lisLen(p.m4n), stays);

    // Apply the plan to a node list. A node is its old index, or MAXN + k for the item
    // mounted at new position k.
    var dom: [MAXN + MAXNEW]u32 = undefined;
    var len: usize = 0;
    for (0..old.len) |j| {
        if (p.used[j]) {
            dom[len] = @intCast(j);
            len += 1;
        }
    }
    var moved: usize = 0;
    var k: usize = new.len;
    while (k > 0) {
        k -= 1;
        const node: u32 = if (p.m4n[k] == NO) @intCast(MAXN + k) else p.m4n[k];
        if (p.m4n[k] != NO and p.stay[k]) continue;
        if (p.m4n[k] != NO) {
            const at = std.mem.indexOfScalar(u32, dom[0..len], node) orelse return error.KeptNodeMissing;
            std.mem.copyForwards(u32, dom[at .. len - 1], dom[at + 1 .. len]);
            len -= 1;
            moved += 1;
        }
        // Before the node of new position k + 1, or at the end.
        const before: usize = if (k + 1 == new.len) len else blk: {
            const right: u32 = if (p.m4n[k + 1] == NO) @intCast(MAXN + k + 1) else p.m4n[k + 1];
            break :blk std.mem.indexOfScalar(u32, dom[0..len], right) orelse return error.AnchorMissing;
        };
        std.mem.copyBackwards(u32, dom[before + 1 .. len + 1], dom[before..len]);
        dom[before] = node;
        len += 1;
    }
    try std.testing.expectEqual(new.len, len);
    for (dom[0..len], new, 0..) |node, nk, i| {
        const got: []const u8 = if (node >= MAXN) new[node - MAXN] else old[node];
        try std.testing.expectEqualStrings(nk, got);
        try std.testing.expectEqual(p.m4n[i] == NO, node >= MAXN);
    }
    // Minimal moves: every kept node off the LIS, and `moves()` agrees.
    try std.testing.expectEqual(matched - stays, moved);
    try std.testing.expectEqual(moved, p.moves());
}

fn printKeys(label: []const u8, ks: []const []const u8) void {
    std.debug.print("  {s} ({d}):", .{ label, ks.len });
    for (ks) |s| std.debug.print(" \"{s}\"", .{s});
    std.debug.print("\n", .{});
}

/// Old keys from an alphabet of 1 to 64 names (duplicates likely); new keys are edits
/// of the old: keep, drop, insert, repeat, swaps, reverse.
fn genCase(r: std.Random, old: *[MAXN][]const u8, new: *[MAXNEW][]const u8) [2]usize {
    const alpha = 1 + r.uintLessThan(usize, NAMES.len);
    const on = r.uintLessThan(usize, MAXN + 1);
    for (0..on) |i| old[i] = NAMES[r.uintLessThan(usize, alpha)];
    var nn: usize = 0;
    for (0..on) |i| {
        switch (r.uintLessThan(u8, 6)) {
            0 => {},
            1 => {
                new[nn] = NAMES[r.uintLessThan(usize, alpha)];
                new[nn + 1] = old[i];
                nn += 2;
            },
            2 => {
                new[nn] = old[i];
                new[nn + 1] = old[i];
                nn += 2;
            },
            else => {
                new[nn] = old[i];
                nn += 1;
            },
        }
    }
    // Sometimes a fresh tail, so an empty old list still gets new items.
    for (0..r.uintLessThan(usize, 3)) |_| {
        new[nn] = NAMES[r.uintLessThan(usize, NAMES.len)];
        nn += 1;
    }
    const swaps = r.uintLessThan(usize, 4);
    var s: usize = 0;
    while (nn > 1 and s < swaps) : (s += 1) {
        std.mem.swap([]const u8, &new[r.uintLessThan(usize, nn)], &new[r.uintLessThan(usize, nn)]);
    }
    if (nn > 1 and r.boolean()) std.mem.reverse([]const u8, new[0..nn]);
    return .{ on, nn };
}

test "keyed plan against the model (FZ1)" {
    var old: [MAXN][]const u8 = undefined;
    var new: [MAXNEW][]const u8 = undefined;
    for (SEEDS) |seed| {
        var prng = std.Random.DefaultPrng.init(seed);
        const r = prng.random();
        for (0..PLAN_CASES) |case| {
            const n = genCase(r, &old, &new);
            checkPlan(std.testing.allocator, old[0..n[0]], new[0..n[1]]) catch |err| {
                std.debug.print("keyed_fuzz plan: seed 0x{x} case {d}: {s}\n", .{ seed, case, @errorName(err) });
                printKeys("old", old[0..n[0]]);
                printKeys("new", new[0..n[1]]);
                return err;
            };
        }
    }
}

fn checkMarkStay(m4n: []const u32, lo: usize) !void {
    const hi = m4n.len;
    var stay: [MAXNEW]u32 = @splat(0);
    var tails: [MAXNEW]u32 = undefined;
    var prevl: [MAXNEW]u32 = undefined;
    const got = lis.markStay(m4n.ptr, lo, hi, &stay, &tails, &prevl);
    const want = lisLen(m4n[lo..hi]);
    try std.testing.expectEqual(want, got);
    var last: ?u32 = null;
    var n: usize = 0;
    for (stay[0..hi], 0..) |s, k| {
        if (s == 0) continue;
        try std.testing.expectEqual(@as(u32, 1), s);
        try std.testing.expect(k >= lo);
        try std.testing.expect(m4n[k] != NO);
        if (last) |l| try std.testing.expect(m4n[k] > l);
        last = m4n[k];
        n += 1;
    }
    try std.testing.expectEqual(want, n);
}

test "lis.markStay against the model, with NO_MATCH gaps and lo > 0 (FZ1)" {
    var m4n: [MAXNEW]u32 = undefined;
    var perm: [MAXNEW]u32 = undefined;
    for (SEEDS) |seed| {
        var prng = std.Random.DefaultPrng.init(seed ^ 0x11_5);
        const r = prng.random();
        for (0..LIS_CASES) |case| {
            const hi = r.uintLessThan(usize, MAXNEW + 1);
            const lo = if (hi > 0 and r.boolean()) r.uintLessThan(usize, hi + 1) else 0;
            // Distinct old positions: a shuffled range, mostly sorted runs or random.
            for (0..hi) |i| perm[i] = @intCast(i * 2 + r.uintLessThan(u32, 2));
            if (r.boolean()) {
                r.shuffle(u32, perm[0..hi]);
            } else {
                for (0..r.uintLessThan(usize, 5)) |_| {
                    if (hi > 1) std.mem.swap(u32, &perm[r.uintLessThan(usize, hi)], &perm[r.uintLessThan(usize, hi)]);
                }
            }
            const gaps = r.uintLessThan(u32, 4);
            for (0..hi) |i| m4n[i] = if (r.uintLessThan(u32, 4) < gaps) NO else perm[i];
            checkMarkStay(m4n[0..hi], lo) catch |err| {
                std.debug.print("keyed_fuzz markStay: seed 0x{x} case {d} lo {d}: {s}\n  m4n:", .{ seed, case, lo, @errorName(err) });
                for (m4n[0..hi]) |v| {
                    if (v == NO) std.debug.print(" -", .{}) else std.debug.print(" {d}", .{v});
                }
                std.debug.print("\n", .{});
                return err;
            };
        }
    }
}
