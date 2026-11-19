//! Copied from hostlib/lis.zig for the desktop engine (phase 7).
//! Longest increasing subsequence for keyed reconcile. Matched children on the
//! LIS stay in place; the others move. Used by the Joy host's `diffChildren`
//! and the block host's `each` reconcile.

const std = @import("std");

pub const NO_MATCH: u32 = 0xFFFF_FFFF;

/// Set `stay[k] = 1` for each k in [lo, hi) on one LIS of the old positions
/// `m4n[k]`. Entries equal to NO_MATCH are skipped. `tails` and `prevl` are
/// scratch of at least `hi` words. Returns the LIS length.
pub fn markStay(m4n: [*]const u32, lo: usize, hi: usize, stay: [*]u32, tails: [*]u32, prevl: [*]u32) usize {
    var len: usize = 0;
    for (lo..hi) |k| {
        const v = m4n[k];
        if (v == NO_MATCH) continue;
        var a: usize = 0;
        var b = len;
        while (a < b) {
            const mid = (a + b) / 2;
            if (m4n[tails[mid]] < v) a = mid + 1 else b = mid;
        }
        prevl[k] = if (a > 0) tails[a - 1] else NO_MATCH;
        tails[a] = @intCast(k);
        if (a == len) len += 1;
    }
    if (len > 0) {
        var k = tails[len - 1];
        while (k != NO_MATCH) {
            stay[k] = 1;
            k = prevl[k];
        }
    }
    return len;
}

fn check(m4n: []const u32, want_stay: []const u32) !void {
    var stay: [16]u32 = @splat(0);
    var tails: [16]u32 = undefined;
    var prevl: [16]u32 = undefined;
    _ = markStay(m4n.ptr, 0, m4n.len, &stay, &tails, &prevl);
    try std.testing.expectEqualSlices(u32, want_stay, stay[0..m4n.len]);
}

test "reverse keeps one item in place" {
    try check(&.{ 3, 2, 1, 0 }, &.{ 0, 0, 0, 1 });
}

test "one item moved to the front: the rest stay" {
    try check(&.{ 3, 0, 1, 2 }, &.{ 0, 1, 1, 1 });
}

test "new items are skipped" {
    try check(&.{ 0, NO_MATCH, 1, 2 }, &.{ 1, 0, 1, 1 });
}

test "swap of two rows in a long list moves two" {
    try check(&.{ 0, 8, 2, 3, 4, 5, 6, 7, 1, 9 }, &.{ 1, 0, 1, 1, 1, 1, 1, 1, 0, 1 });
}
