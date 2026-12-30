//! Test driver of the allocator (tests/alloc/alloc_test.mjs): hostlib/alloc.zig
//! with no app, built to wasm32 twice (with and without `block_header`).
//! Each test is an export that returns 0 on pass, else a code (see the test file).
//! Every loop has a step limit.
const lib = @import("hostlib");
const alloc = lib.alloc;
const mem = lib.mem;

comptime {
    _ = lib.exports;
}

const HDR = alloc.HEADER_SIZE != 0;

var rng: u64 = 0x9E37_79B9_7F4A_7C15;
export fn seed(s: u32) void {
    rng = 0x9E37_79B9_7F4A_7C15 ^ (@as(u64, s) *% 0x2545_F491_4F6C_DD1D);
}
fn rnd() u32 {
    rng ^= rng << 13;
    rng ^= rng >> 7;
    rng ^= rng << 17;
    return @truncate(rng >> 16);
}

export fn check_tables() u32 {
    return alloc.checkTables();
}
export fn double_frees() u32 {
    return alloc.DOUBLE_FREES;
}
export fn dealloc_misses() u32 {
    return alloc.DEALLOC_MISS;
}
export fn live_bytes() usize {
    return alloc.LIVE_BYTES;
}
export fn units_used() usize {
    return alloc.UNITS_USED;
}
export fn has_header() u32 {
    return @intFromBool(HDR);
}

/// Fill [p, p + n) with a pattern of `tag`.
fn fill(p: usize, n: usize, tag: u32) void {
    const b: [*]u8 = @ptrFromInt(p);
    for (0..n) |i| b[i] = @truncate(tag +% @as(u32, @intCast(i)) *% 31);
}
fn same(p: usize, n: usize, tag: u32) bool {
    const b: [*]const u8 = @ptrFromInt(p);
    for (0..n) |i| if (b[i] != @as(u8, @truncate(tag +% @as(u32, @intCast(i)) *% 31))) return false;
    return true;
}
/// With `block_header`: the header of the block of `p` says `n` requested bytes.
fn headerOk(p: usize, n: usize) bool {
    if (!HDR) return true;
    const s = alloc.spanOf(p);
    return s == p - 16 and mem.rdUsize(s + 12) == 16 + n;
}

fn size() usize {
    const r = rnd() % 1000;
    if (r < 600) return 1 + rnd() % 32;
    if (r < 850) return 33 + rnd() % 96;
    if (r < 950) return 129 + rnd() % 2000;
    if (r < 990) return 2129 + rnd() % 8000;
    return 10_000 + rnd() % 200_000;
}

const SLOTS = 4096;
var P: [SLOTS]usize = @splat(0);
var N: [SLOTS]usize = @splat(0);
var T: [SLOTS]u32 = @splat(0);

/// Random allocs, frees and reallocs (grow and shrink), each block filled and checked,
/// the tables checked every `every` steps. Ends with all blocks freed.
/// 1: content, 2: header, 3: out of memory, 100 + c: table check c.
export fn churn(steps: u32, every: u32) u32 {
    var tag: u32 = 1;
    var s: u32 = 0;
    while (s < steps) : (s += 1) {
        const i = rnd() % SLOTS;
        if (P[i] == 0) {
            const n = size();
            const p = alloc.hostAlloc(n, 8);
            if (p == 0) return 3;
            if (p % 8 != 0) return 1;
            tag +%= 1;
            fill(p, n, tag);
            if (!headerOk(p, n)) return 2;
            P[i] = p;
            N[i] = n;
            T[i] = tag;
        } else {
            if (!same(P[i], N[i], T[i])) return 1;
            const r = rnd() % 10;
            if (r < 3) {
                // Realloc: mostly grow (lists, strings), sometimes shrink.
                const n = if (r < 2) N[i] + N[i] / 2 + 1 + rnd() % 64 else N[i] / 2 + 1;
                const q = alloc.hostRealloc(P[i], n, 8);
                if (q == 0) return 3;
                const keep = @min(n, N[i]);
                if (!same(q, keep, T[i])) return 1;
                tag +%= 1;
                fill(q, n, tag);
                if (!headerOk(q, n)) return 2;
                P[i] = q;
                N[i] = n;
                T[i] = tag;
            } else {
                alloc.hostDealloc(P[i]);
                P[i] = 0;
            }
        }
        if (every != 0 and s % every == 0) {
            const c = alloc.checkTables();
            if (c != 0) return 100 + c;
        }
    }
    for (0..SLOTS) |i| if (P[i] != 0) {
        if (!same(P[i], N[i], T[i])) return 1;
        alloc.hostDealloc(P[i]);
        P[i] = 0;
    };
    const c = alloc.checkTables();
    return if (c != 0) 100 + c else 0;
}

/// A block grown by realloc from 16 B to `max` bytes, with a small block kept
/// after each step (so most growth cannot be in place), content checked.
export fn grow_list(max: usize) u32 {
    var p: usize = 0;
    var n: usize = 0;
    var k: usize = 0;
    while (n < max and k < SLOTS) {
        const nn = if (n == 0) 16 else n + n / 2;
        const q = alloc.hostRealloc(p, nn, 8);
        if (q == 0) return 3;
        if (n != 0 and !same(q, n, 7)) return 1;
        fill(q, nn, 7);
        if (!headerOk(q, nn)) return 2;
        p = q;
        n = nn;
        P[k] = alloc.hostAlloc(24, 8);
        if (P[k] == 0) return 3;
        k += 1;
    }
    alloc.hostDealloc(p);
    for (0..k) |j| {
        alloc.hostDealloc(P[j]);
        P[j] = 0;
    }
    const c = alloc.checkTables();
    return if (c != 0) 100 + c else 0;
}

/// Blocks larger than a segment (4 MiB): allocate, fill, check, free; then grow one by realloc.
export fn big_blocks() u32 {
    const sizes = [_]usize{ 5 << 20, 9 << 20, 17 << 20, (4 << 20) + 1 };
    var ps: [sizes.len]usize = undefined;
    for (sizes, 0..) |n, i| {
        ps[i] = alloc.hostAlloc(n, 16);
        if (ps[i] == 0) return 3;
        fill(ps[i], n, @intCast(i + 50));
    }
    for (sizes, 0..) |n, i| if (!same(ps[i], n, @intCast(i + 50))) return 1;
    var c = alloc.checkTables();
    if (c != 0) return 100 + c;
    for (ps) |p| alloc.hostDealloc(p);
    // Growth by realloc among the freed runs: the content stays.
    var p = alloc.hostAlloc(1 << 20, 16);
    if (p == 0) return 3;
    fill(p, 1 << 20, 9);
    var n: usize = 1 << 20;
    while (n < 40 << 20) {
        const q = alloc.hostRealloc(p, n * 2, 16);
        if (q == 0) return 3;
        if (!same(q, n, 9)) return 1;
        fill(q, n * 2, 9);
        if (!headerOk(q, n * 2)) return 2;
        p = q;
        n *= 2;
    }
    alloc.hostDealloc(p);
    c = alloc.checkTables();
    return if (c != 0) 100 + c else 0;
}

/// On a fresh heap, a block at the top doubles from 1 MiB to 64 MiB by realloc and
/// never moves: memory grows after it, and the tables of the new segments go below it.
export fn top_growth() u32 {
    const p = alloc.hostAlloc(1 << 20, 16);
    if (p == 0) return 3;
    fill(p, 1 << 20, 11);
    var n: usize = 1 << 20;
    while (n < 64 << 20) {
        const q = alloc.hostRealloc(p, n * 2, 16);
        if (q == 0) return 3;
        if (q != p) return 4;
        if (!same(q, n, 11)) return 1;
        fill(q, n * 2, 11);
        if (!headerOk(q, n * 2)) return 2;
        n *= 2;
    }
    alloc.hostDealloc(p);
    const c = alloc.checkTables();
    return if (c != 0) 100 + c else 0;
}

/// H0a: a block at the top grows in place, so memory grows and the segment tables
/// move up. Then a block after it makes the next realloc move it. The move must copy
/// all the bytes of the grown block, not only the bytes before the in-place growth.
export fn top_growth_then_move() u32 {
    const p = alloc.hostAlloc(1 << 20, 16);
    if (p == 0) return 3;
    var n: usize = 1 << 20;
    fill(p, n, 13);
    for (0..3) |_| {
        const q = alloc.hostRealloc(p, n * 2, 16);
        if (q == 0) return 3;
        if (q != p) return 4;
        n *= 2;
        fill(q, n, 13);
        if (!headerOk(q, n)) return 2;
    }
    // A large block after it: the next growth cannot be in place.
    const after = alloc.hostAlloc(64 << 10, 16);
    if (after == 0) return 3;
    if (after < p + n) return 4;
    const q = alloc.hostRealloc(p, n * 2, 16);
    if (q == 0) return 3;
    if (q == p) return 4;
    if (!same(q, n, 13)) return 1;
    alloc.hostDealloc(q);
    alloc.hostDealloc(after);
    const c = alloc.checkTables();
    return if (c != 0) 100 + c else 0;
}

/// AR1: Roc's reallocation counters (`rocRealloc`) count every call and its new
/// length, whether the block grows in place, fits, or moves. A large block grows in
/// place into the freed block after it (a block after that keeps it off the top).
export fn realloc_counts() u32 {
    const k: usize = 64 << 10;
    const a = alloc.hostAlloc(k, 16);
    const b = alloc.hostAlloc(k, 16);
    const c = alloc.hostAlloc(k, 16);
    if (a == 0 or b == 0 or c == 0) return 3;
    if (!(a < b and b < c)) return 4;
    alloc.hostDealloc(b);
    var calls = alloc.ROC_ALLOCS;
    var bytes = alloc.ROC_BYTES;
    // In place, into the free units after it.
    const p = alloc.rocRealloc(a, 2 * k, 16);
    if (p != a) return 4;
    if (alloc.ROC_ALLOCS != calls + 1 or alloc.ROC_BYTES != bytes + 2 * k) return 9;
    calls = alloc.ROC_ALLOCS;
    bytes = alloc.ROC_BYTES;
    // A shrink: fits in the block.
    if (alloc.rocRealloc(p, k, 16) != p) return 4;
    if (alloc.ROC_ALLOCS != calls + 1 or alloc.ROC_BYTES != bytes + k) return 9;
    calls = alloc.ROC_ALLOCS;
    bytes = alloc.ROC_BYTES;
    // A move: `c` is in the way.
    const q = alloc.rocRealloc(p, 8 * k, 16);
    if (q == 0) return 3;
    if (q == p) return 4;
    if (alloc.ROC_ALLOCS != calls + 1 or alloc.ROC_BYTES != bytes + 8 * k) return 9;
    // The header tells a block of Roc from one of the host (the capture check of the web host).
    if (HDR and (!alloc.spanIsRoc(alloc.spanOf(q)) or alloc.spanIsRoc(alloc.spanOf(c)))) return 10;
    // Where the data of the block can start, for the alignments 16, 8 and 4.
    if (HDR) {
        for ([_]usize{ 16, 8, 4 }, [_]u32{ 1 << 4, 1 << 2, 1 << 1 | 1 << 2 }) |alignment, want| {
            const r = alloc.rocAlloc(64, alignment);
            if (r == 0) return 3;
            var got: u32 = 0;
            for (0..9) |word| if (alloc.isDataStart(alloc.spanOf(r), r + 4 * word)) {
                got |= @as(u32, 1) << @intCast(word);
            };
            alloc.hostDealloc(r);
            if (got != want) return 11;
        }
    }
    alloc.hostDealloc(q);
    alloc.hostDealloc(c);
    const t = alloc.checkTables();
    return if (t != 0) 100 + t else 0;
}

/// Memory grown by other code (as Roc's boxy runtime does) between allocations.
export fn foreign_growth() u32 {
    var k: usize = 0;
    for (0..20) |round| {
        if (@wasmMemoryGrow(0, 1 + round % 3) < 0) return 3;
        for (0..50) |_| {
            const n = size();
            const p = alloc.hostAlloc(n, 8);
            if (p == 0) return 3;
            fill(p, n, 3);
            P[k] = p;
            N[k] = n;
            k += 1;
        }
        const c = alloc.checkTables();
        if (c != 0) return 100 + c;
    }
    for (0..k) |i| {
        if (!same(P[i], N[i], 3)) return 1;
        alloc.hostDealloc(P[i]);
        P[i] = 0;
    }
    const c = alloc.checkTables();
    return if (c != 0) 100 + c else 0;
}

/// A second free is caught and changes nothing; a pointer up to 12 bytes past the
/// data start (a known Roc compiler bug) frees the right block.
export fn frees() u32 {
    const before = alloc.DOUBLE_FREES;
    const a = alloc.hostAlloc(40, 8);
    const b = alloc.hostAlloc(40, 8);
    if (a == 0 or b == 0) return 3;
    fill(b, 40, 5);
    alloc.hostDealloc(a);
    alloc.hostDealloc(a);
    if (alloc.DOUBLE_FREES != before + 1) return 5;
    var c = alloc.checkTables();
    if (c != 0) return 100 + c;
    // The freed block is used again once, not twice.
    const x = alloc.hostAlloc(40, 8);
    const y = alloc.hostAlloc(40, 8);
    if (x == y) return 6;
    if (!same(b, 40, 5)) return 1;
    for ([_]usize{ x + 12, y + 4, b + 8 }) |p| alloc.hostDealloc(p);
    c = alloc.checkTables();
    if (c != 0) return 100 + c;
    if (alloc.LIVE_BYTES != 0) return 7;
    // A pointer outside the heap is a miss.
    const miss = alloc.DEALLOC_MISS;
    alloc.hostDealloc(64);
    return if (alloc.DEALLOC_MISS == miss + 1) 0 else 8;
}

/// Large blocks of `chunk` bytes until out of memory: the heap reaches close to 4 GiB.
/// Then free them all, and the memory is used again. Returns the MiB reached.
export fn fill_memory(chunk: usize) u32 {
    var k: usize = 0;
    var total: usize = 0;
    while (k < SLOTS) {
        const p = alloc.hostAlloc(chunk, 16);
        if (p == 0) break;
        // One touch per block: the rest of its pages stay untouched.
        mem.wrUsize(p, 0x5A5A_5A5A);
        P[k] = p;
        k += 1;
        total += chunk;
    }
    if (alloc.checkTables() != 0) return 0;
    for (0..k) |i| {
        if (mem.rdUsize(P[i]) != 0x5A5A_5A5A) return 0;
        alloc.hostDealloc(P[i]);
        P[i] = 0;
    }
    if (alloc.checkTables() != 0) return 0;
    // Used again: the same total fits with no growth.
    const pages = @wasmMemorySize(0);
    for (0..k) |i| {
        P[i] = alloc.hostAlloc(chunk, 16);
        if (P[i] == 0) return 0;
    }
    if (@wasmMemorySize(0) != pages) return 0;
    for (0..k) |i| {
        alloc.hostDealloc(P[i]);
        P[i] = 0;
    }
    if (alloc.checkTables() != 0) return 0;
    return @intCast(total >> 20);
}
