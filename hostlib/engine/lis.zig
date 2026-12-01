//! Longest strictly increasing subsequence by patience sorting: Schensted 1961; Fredman,
//! "On computing the length of longest increasing subsequences", 1975.

const std = @import("std");

/// The entry of a new item, which has no old index.
pub const NO_MATCH: u32 = std.math.maxInt(u32);

/// Sets `stay[k] = 1` at the positions k of one longest strictly increasing subsequence of
/// `m4n[lo..hi)` without its `NO_MATCH` entries, and returns the length. Other entries of
/// `stay` are left alone. The scratch arrays have at least `hi` items, with any contents.
pub fn markStay(m4n: [*]const u32, lo: usize, hi: usize, stay: [*]u32, scratch_a: [*]u32, scratch_b: [*]u32) usize {
    // The top card of each pile; they increase strictly from left to right.
    const tops = scratch_a + lo;
    // The pile that the card of each position went to.
    const pile_of = scratch_b;
    var piles: usize = 0;
    for (lo..hi) |k| {
        const card = m4n[k];
        pile_of[k] = NO_MATCH;
        if (card == NO_MATCH) continue;
        // Deal the card on the leftmost pile whose top is not below it, or on a new pile.
        var pile: usize = 0;
        var len = piles;
        while (len > 0) {
            const half = len / 2;
            if (tops[pile + half] < card) {
                pile += half + 1;
                len -= half + 1;
            } else len = half;
        }
        tops[pile] = card;
        pile_of[k] = @intCast(pile);
        if (pile == piles) piles += 1;
    }
    // The last card dealt on the pile to the left before a card was its top then: it is lower.
    var left = piles;
    var k = hi;
    while (left > 0) {
        k -= 1;
        if (pile_of[k] != left - 1) continue;
        stay[k] = 1;
        left -= 1;
    }
    return piles;
}
