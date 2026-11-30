//! Longest increasing subsequence for keyed reconcile. Matched children on the
//! LIS stay in place; the others move. Used by the `each` reconcile (keyed.zig).
//! Adapted from Joy's host (niclas-ahden/joy, Apache-2.0; licenses/joy/): ported to Zig.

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
