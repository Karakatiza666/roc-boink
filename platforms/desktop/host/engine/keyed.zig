//! Forked from platforms/shpadoinkle/host/keyed.zig (desktop engine, phase 7; only the
//! `lis` import differs). Keyed reconcile plan for an `each`: which old item each new key keeps, and
//! which kept items stay in place (one LIS). The rest move.

const std = @import("std");
const lis = @import("lis.zig");

pub const NO_MATCH = lis.NO_MATCH;

fn hash(key: []const u8) usize {
    var h: u32 = 2166136261;
    for (key) |b| {
        h ^= b;
        h *%= 16777619;
    }
    return h;
}

pub const Plan = struct {
    /// Old index for each new key, or NO_MATCH for a new item.
    m4n: []u32,
    /// True for each new key whose old item stays in place.
    stay: []bool,
    /// True for each old item that is kept.
    used: []bool,

    pub fn deinit(p: Plan, gpa: std.mem.Allocator) void {
        gpa.free(p.m4n);
        gpa.free(p.stay);
        gpa.free(p.used);
    }

    /// Kept items that move.
    pub fn moves(p: Plan) usize {
        var n: usize = 0;
        for (p.m4n, p.stay) |m, s| {
            if (m != NO_MATCH and !s) n += 1;
        }
        return n;
    }
};

/// The first holder of a duplicate key wins. A later duplicate is a new item.
pub fn plan(gpa: std.mem.Allocator, old: []const []const u8, new: []const []const u8) !Plan {
    const m4n = try gpa.alloc(u32, new.len);
    errdefer gpa.free(m4n);
    const used = try gpa.alloc(bool, old.len);
    errdefer gpa.free(used);
    const stay = try gpa.alloc(bool, new.len);
    errdefer gpa.free(stay);
    @memset(m4n, NO_MATCH);
    @memset(used, false);
    @memset(stay, false);
    if (old.len <= 8) {
        for (new, 0..) |nk, k| {
            for (old, 0..) |ok, j| {
                if (std.mem.eql(u8, nk, ok)) {
                    if (!used[j]) {
                        m4n[k] = @intCast(j);
                        used[j] = true;
                    }
                    break;
                }
            }
        }
    } else {
        // Open addressing over FNV-1a. A slot holds old index + 1; 0 is empty.
        // (std.HashMap needs __multi3, which the wasm link does not have.)
        var cap: usize = 16;
        while (cap < old.len * 2) cap *= 2;
        const table = try gpa.alloc(u32, cap);
        defer gpa.free(table);
        @memset(table, 0);
        for (old, 0..) |ok, j| {
            var at = hash(ok) & (cap - 1);
            while (table[at] != 0) : (at = (at + 1) & (cap - 1)) {
                if (std.mem.eql(u8, old[table[at] - 1], ok)) break;
            } else table[at] = @intCast(j + 1);
        }
        for (new, 0..) |nk, k| {
            var at = hash(nk) & (cap - 1);
            while (table[at] != 0) : (at = (at + 1) & (cap - 1)) {
                const j = table[at] - 1;
                if (std.mem.eql(u8, old[j], nk)) {
                    if (!used[j]) {
                        m4n[k] = j;
                        used[j] = true;
                    }
                    break;
                }
            }
        }
    }
    const scratch = try gpa.alloc(u32, 3 * new.len);
    defer gpa.free(scratch);
    const s32 = scratch[0..new.len];
    @memset(s32, 0);
    _ = lis.markStay(m4n.ptr, 0, new.len, s32.ptr, scratch[new.len..].ptr, scratch[2 * new.len ..].ptr);
    for (s32, 0..) |s, k| stay[k] = s == 1;
    return .{ .m4n = m4n, .stay = stay, .used = used };
}

/// A key that is not unique: the indexes of its first two holders, or null.
/// For the debug check of the keys of an `each` (docs 6.7).
pub fn firstDuplicate(gpa: std.mem.Allocator, ks: []const []const u8) !?[2]usize {
    var cap: usize = 16;
    while (cap < ks.len * 2) cap *= 2;
    const table = try gpa.alloc(u32, cap);
    defer gpa.free(table);
    @memset(table, 0);
    for (ks, 0..) |k, n| {
        var at = hash(k) & (cap - 1);
        while (table[at] != 0) : (at = (at + 1) & (cap - 1)) {
            const j = table[at] - 1;
            if (std.mem.eql(u8, ks[j], k)) return .{ j, n };
        }
        table[at] = @intCast(n + 1);
    }
    return null;
}

const t = std.testing;

fn keys(comptime s: []const u8) [s.len][]const u8 {
    var out: [s.len][]const u8 = undefined;
    inline for (0..s.len) |i| out[i] = s[i .. i + 1];
    return out;
}

fn planOf(comptime old: []const u8, comptime new: []const u8) !Plan {
    const o = keys(old);
    const n = keys(new);
    return plan(t.allocator, &o, &n);
}

test "reverse of 4 keeps all and moves 3 (TestHost reverse expect)" {
    const p = try planOf("abcd", "dcba");
    defer p.deinit(t.allocator);
    try t.expectEqualSlices(u32, &.{ 3, 2, 1, 0 }, p.m4n);
    try t.expectEqual(@as(usize, 3), p.moves());
}

test "new key mounts, gone key is removed, the rest stay" {
    const p = try planOf("abcd", "axcd");
    defer p.deinit(t.allocator);
    try t.expectEqualSlices(u32, &.{ 0, NO_MATCH, 2, 3 }, p.m4n);
    try t.expectEqualSlices(bool, &.{ true, false, true, true }, p.used);
    try t.expectEqual(@as(usize, 0), p.moves());
}

test "swap rows 1 and 8 of 10 moves 2, with the hash map path" {
    const p = try planOf("abcdefghij", "aicdefghbj");
    defer p.deinit(t.allocator);
    try t.expectEqual(@as(usize, 2), p.moves());
    for (p.used) |u| try t.expect(u);
}

test "a duplicate new key is a new item" {
    const p = try planOf("ab", "aab");
    defer p.deinit(t.allocator);
    try t.expectEqualSlices(u32, &.{ 0, NO_MATCH, 1 }, p.m4n);
}

test "remove all and add all" {
    const p = try planOf("abc", "xyz");
    defer p.deinit(t.allocator);
    try t.expectEqualSlices(u32, &.{ NO_MATCH, NO_MATCH, NO_MATCH }, p.m4n);
    try t.expectEqualSlices(bool, &.{ false, false, false }, p.used);
}

test "first duplicate key" {
    const a = keys("abcb");
    try t.expectEqual(@as(?[2]usize, .{ 1, 3 }), try firstDuplicate(t.allocator, &a));
    const b = keys("abcd");
    try t.expectEqual(@as(?[2]usize, null), try firstDuplicate(t.allocator, &b));
}
