//! String interning for names in a command protocol. Wire encoding (sref):
//!   [0, ptr, len] raw | [id<<2|1] known | [id<<2|3, ptr, len] new
//! Adapted from Joy's host (niclas-ahden/joy, Apache-2.0; licenses/joy/): ported to Zig, changed.

const mem = @import("mem.zig");
const alloc = @import("alloc.zig");
const WordBuf = @import("wordbuf.zig").WordBuf;
const rd32 = mem.rd32;
const wr32 = mem.wr32;

const INTERN_MAX: u32 = 4096;
const INTERN_MAX_LEN: u32 = 64;
var INTERN_ARENA_PTR: usize = 0;
var INTERN_ARENA_CAP: usize = 0;
var INTERN_ARENA_LEN: usize = 0;
// Slots of [arena_off + 1, len, id, hash]. First word 0 marks empty.
var INTERN_TAB_PTR: usize = 0;
var INTERN_TAB_CAP: usize = 0;
var INTERN_COUNT: u32 = 0;

inline fn internSlot(i: usize) usize {
    return INTERN_TAB_PTR + i * 16;
}

fn internArenaPush(ptr: usize, len: usize) usize {
    const need = INTERN_ARENA_LEN + len;
    if (need > INTERN_ARENA_CAP) {
        var cap: usize = if (INTERN_ARENA_CAP == 0) 4096 else INTERN_ARENA_CAP * 2;
        while (cap < need) cap *= 2;
        INTERN_ARENA_PTR = if (INTERN_ARENA_PTR == 0) alloc.allocOrTrap(cap, 1) else alloc.reallocOrTrap(INTERN_ARENA_PTR, cap, 1);
        INTERN_ARENA_CAP = cap;
    }
    const off = INTERN_ARENA_LEN;
    mem.copyBytes(INTERN_ARENA_PTR + off, ptr, len);
    INTERN_ARENA_LEN = need;
    return off;
}

fn internRebuild(cap: usize) void {
    const old_ptr = INTERN_TAB_PTR;
    const old_cap = INTERN_TAB_CAP;
    INTERN_TAB_PTR = alloc.allocOrTrap(cap * 16, 4);
    INTERN_TAB_CAP = cap;
    for (0..cap) |i| wr32(internSlot(i), 0);
    if (old_ptr != 0) {
        for (0..old_cap) |i| {
            const s = old_ptr + i * 16;
            if (rd32(s) != 0) {
                var at = @as(usize, rd32(s + 12)) & (cap - 1);
                while (rd32(internSlot(at)) != 0) at = (at + 1) & (cap - 1);
                mem.copyBytes(internSlot(at), s, 16);
            }
        }
        alloc.hostDealloc(old_ptr);
    }
}

pub fn pushRaw(buf: *WordBuf, initial: usize, p: usize, l: usize) void {
    buf.push(initial, 0);
    buf.push(initial, @intCast(p));
    buf.push(initial, @intCast(l));
}

/// Push the string at (p, l) as an sref, interning it when it qualifies.
pub fn pushSref(buf: *WordBuf, initial: usize, p: usize, l: usize) void {
    if (l == 0 or l > INTERN_MAX_LEN) return pushRaw(buf, initial, p, l);
    if (INTERN_TAB_CAP == 0) internRebuild(1024);
    const h = mem.fnv1a(p, l);
    var at = @as(usize, h) & (INTERN_TAB_CAP - 1);
    while (true) {
        const s = internSlot(at);
        if (rd32(s) == 0) {
            if (INTERN_COUNT >= INTERN_MAX) return pushRaw(buf, initial, p, l);
            const off = internArenaPush(p, l);
            const id = INTERN_COUNT;
            INTERN_COUNT += 1;
            wr32(s, @intCast(off + 1));
            wr32(s + 4, @intCast(l));
            wr32(s + 8, id);
            wr32(s + 12, h);
            buf.push(initial, id << 2 | 3);
            buf.push(initial, @intCast(p));
            buf.push(initial, @intCast(l));
            if ((@as(usize, INTERN_COUNT) + 1) * 4 >= INTERN_TAB_CAP * 3) internRebuild(INTERN_TAB_CAP * 2);
            return;
        }
        if (rd32(s + 4) == l and rd32(s + 12) == h and mem.bytesEqLen(p, INTERN_ARENA_PTR + rd32(s) - 1, l)) {
            buf.push(initial, rd32(s + 8) << 2 | 1);
            return;
        }
        at = (at + 1) & (INTERN_TAB_CAP - 1);
    }
}
