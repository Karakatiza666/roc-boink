//! Keyed list reconcile: which old item each new key keeps, with the fewest moves.

const std = @import("std");
const lis = @import("lis.zig");
const Allocator = std.mem.Allocator;

/// The `m4n` entry of a new item.
pub const NO_MATCH = lis.NO_MATCH;

/// What `plan` returns. The caller owns it.
pub const Plan = struct {
    /// For each new key: the old index of the item it keeps, or `NO_MATCH`.
    m4n: []u32,
    /// For each new key: its item is kept and does not move.
    stay: []bool,
    /// For each old key: a new key keeps its item.
    used: []bool,

    /// Frees the plan; `gpa` is the allocator given to `plan`.
    pub fn deinit(p: Plan, gpa: Allocator) void {
        gpa.free(p.m4n);
        gpa.free(p.stay);
        gpa.free(p.used);
    }

    /// The number of kept items that move.
    pub fn moves(p: Plan) usize {
        var n: usize = 0;
        for (p.m4n, p.stay) |m, s| n += @intFromBool(m != NO_MATCH and !s);
        return n;
    }
};

/// A hash table of key indexes: open addressing with double hashing (Knuth vol. 3, 6.4,
/// algorithm D).
const Table = struct {
    /// A power of two of them; an index into the key list, or `NO_MATCH` if empty.
    slots: []u32,
    /// For each index in the table: the second hash of its key.
    tags: []u32,

    fn slotCount(n: usize) usize {
        // More than n + n / 2, so a probe always ends at an empty slot.
        return @as(usize, 2) << std.math.log2_int(usize, (n + n / 2) | 1);
    }

    /// The length of the memory of a table for `n` keys.
    fn words(n: usize) usize {
        return n + slotCount(n);
    }

    fn init(memory: []u32, n: usize) Table {
        const t: Table = .{ .tags = memory[0..n], .slots = memory[n..][0..slotCount(n)] };
        @memset(t.slots, NO_MATCH);
        return t;
    }

    /// The index in the table whose key is `key`, or `NO_MATCH`. An absent key is entered
    /// as `add`, if that is not null.
    fn find(t: Table, keys: []const []const u8, key: []const u8, add: ?u32) u32 {
        const h = hash(key);
        var at: usize = h[0];
        // An odd step visits every slot.
        while (true) : (at +%= h[1] | 1) {
            const slot = &t.slots[at & (t.slots.len - 1)];
            const j = slot.*;
            if (j == NO_MATCH) {
                if (add) |new| {
                    slot.* = new;
                    t.tags[new] = h[1];
                }
                return NO_MATCH;
            }
            if (t.tags[j] == h[1] and equal(keys[j], key)) return j;
        }
    }
};

/// MurmurHash64A (Austin Appleby, 2008, public domain) with seed 0, as its low and its high
/// half.
fn hash(key: []const u8) [2]u32 {
    const m = 0xc6a4a7935bd1e995;
    var h: u64 = key.len *% @as(u64, m);
    var rest = key;
    while (rest.len >= 8) : (rest = rest[8..]) {
        var k = std.mem.readInt(u64, rest[0..8], .little) *% m;
        k = (k ^ (k >> 47)) *% m;
        h = (h ^ k) *% m;
    }
    if (rest.len > 0) {
        for (rest, 0..) |c, i| h ^= @as(u64, c) << @intCast(8 * i);
        h *%= m;
    }
    h = (h ^ (h >> 47)) *% m;
    h ^= h >> 47;
    return .{ @truncate(h), @truncate(h >> 32) };
}

// A byte loop: std.mem.eql is larger in wasm.
fn equal(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (x != y) return false;
    return true;
}

/// Matches each key of `new` with the first old item of that key, for the first new use of
/// it, and marks a largest set of kept items that stay in place.
pub fn plan(gpa: Allocator, old: []const []const u8, new: []const []const u8) !Plan {
    var p: Plan = .{ .m4n = &.{}, .stay = &.{}, .used = &.{} };
    errdefer p.deinit(gpa);
    p.m4n = try gpa.alloc(u32, new.len);
    p.stay = try gpa.alloc(bool, new.len);
    p.used = try gpa.alloc(bool, old.len);
    @memset(p.m4n, NO_MATCH);
    @memset(p.stay, false);
    @memset(p.used, false);
    if (old.len == 0 or new.len == 0) return p;

    // The table first, then, when the matching is done, the three arrays of markStay.
    const n = new.len;
    const work = try gpa.alloc(u32, @max(Table.words(old.len), 3 * n));
    defer gpa.free(work);

    const table: Table = .init(work, old.len);
    for (old, 0..) |key, j| _ = table.find(old, key, @intCast(j));
    for (new, p.m4n) |key, *m| {
        const j = table.find(old, key, null);
        if (j == NO_MATCH or p.used[j]) continue;
        p.used[j] = true;
        m.* = j;
    }

    const marks = work[0..n];
    @memset(marks, 0);
    _ = lis.markStay(p.m4n.ptr, 0, n, marks.ptr, work[n..].ptr, work[2 * n ..].ptr);
    for (p.stay, marks) |*s, mark| s.* = mark != 0;
    return p;
}

/// The lowest index whose key occurs before it, as `.{ first index of that key, it }`.
pub fn firstDuplicate(gpa: Allocator, ks: []const []const u8) !?[2]usize {
    const memory = try gpa.alloc(u32, Table.words(ks.len));
    defer gpa.free(memory);
    const table: Table = .init(memory, ks.len);
    for (ks, 0..) |key, b| {
        const a = table.find(ks, key, @intCast(b));
        if (a != NO_MATCH) return .{ a, b };
    }
    return null;
}
