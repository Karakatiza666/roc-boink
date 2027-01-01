//! Kind `bytes`: LZ77 with the adaptive coder. Literals have the context of their neighbours, and
//! a match can repeat one of the last four distances.
const std = @import("std");
const coder = @import("coder.zig");
const Bit = coder.Bit;

const pos_mask = 3;
const Len = struct {
    short: Bit,
    mid: Bit,
    low: [4][8]Bit,
    middle: [4][8]Bit,
    high: [256]Bit,
};
pub const Model = struct {
    lit: [4][16][3][256]Bit,
    match: [12][4]Bit,
    rep: [12]Bit,
    rep0: [12]Bit,
    rep0_long: [12][4]Bit,
    rep1: [12]Bit,
    rep2: [12]Bit,
    slot: [4][64]Bit,
    low: [64][16]Bit,
    alig: [16]Bit,
    len: Len,
    rep_len: Len,

    /// Sets all chances to even. A default value would put 300 KB of data into the binary.
    fn reset(m: *Model) void {
        @memset(std.mem.bytesAsSlice(Bit, std.mem.asBytes(m)), .{});
    }
};
const min_match = 2;
const max_match = min_match + 16 + 255;

fn treeDec(d: *coder.Decoder, t: []Bit, comptime n: u5) u32 {
    var m: u32 = 1;
    for (0..n) |_| m = m << 1 | d.bit(&t[m]);
    return m - (1 << n);
}
fn lenDec(d: *coder.Decoder, l: *Len, p: usize) u32 {
    if (d.bit(&l.short) == 0) return treeDec(d, &l.low[p], 3);
    if (d.bit(&l.mid) == 0) return 8 + treeDec(d, &l.middle[p], 3);
    return 16 + treeDec(d, &l.high, 8);
}

pub const Error = error{Damaged};

/// Fills `out` from the stream `in`. For any `in`, it reads and writes only inside of the two slices.
pub fn decode(m: *Model, in: []const u8, out: []u8) Error!void {
    m.reset();
    var d: coder.Decoder = .init(in);
    var at: usize = 0;
    var state: usize = 0;
    var rep: [4]usize = .{ 1, 1, 1, 1 };
    while (at < out.len) {
        const p = at & pos_mask;
        if (d.bit(&m.match[state][p]) == 0) {
            const prev: usize = if (at > 0) out[at - 1] else 0;
            const lit = &m.lit[p][prev >> 4];
            var s: u32 = 1;
            if (state >= 7 and rep[0] <= at) {
                var mb: u32 = out[at - rep[0]];
                while (s < 0x100) {
                    const b: u1 = @truncate(mb >> 7);
                    mb = mb << 1 & 0xff;
                    const x = d.bit(&lit[@as(usize, 1) + b][s]);
                    s = s << 1 | x;
                    if (x != b) break;
                }
            }
            while (s < 0x100) s = s << 1 | d.bit(&lit[0][s]);
            out[at] = @truncate(s);
            at += 1;
            state = if (state < 4) 0 else if (state < 10) state - 3 else state - 6;
            continue;
        }
        var len: usize = undefined;
        if (d.bit(&m.rep[state]) == 0) {
            rep[3] = rep[2];
            rep[2] = rep[1];
            rep[1] = rep[0];
            len = min_match + lenDec(&d, &m.len, p);
            const slot = treeDec(&d, &m.slot[@min(len - min_match, 3)], 6);
            var dist: u32 = slot;
            if (slot >= 4) {
                const n: u5 = @intCast((slot >> 1) - 1);
                dist = (2 | (slot & 1)) << n;
                if (slot < 14) {
                    var k: u32 = 1;
                    for (0..n) |i| {
                        const x = d.bit(&m.low[slot][@min(k, 15)]);
                        k = k << 1 | x;
                        dist += @as(u32, x) << @intCast(n - 1 - i);
                    }
                } else {
                    dist +%= d.raw(n - 4) << 4;
                    dist +%= treeDec(&d, &m.alig, 4);
                }
            }
            if (dist >= at) return error.Damaged;
            rep[0] = @as(usize, dist) + 1;
            state = if (state < 7) 7 else 10;
        } else {
            if (d.bit(&m.rep0[state]) == 0) {
                if (d.bit(&m.rep0_long[state][p]) == 0) {
                    if (rep[0] > at) return error.Damaged;
                    out[at] = out[at - rep[0]];
                    at += 1;
                    state = if (state < 7) 9 else 11;
                    continue;
                }
            } else {
                var x: usize = undefined;
                if (d.bit(&m.rep1[state]) == 0) x = rep[1] else {
                    if (d.bit(&m.rep2[state]) == 0) x = rep[2] else {
                        x = rep[3];
                        rep[3] = rep[2];
                    }
                    rep[2] = rep[1];
                }
                rep[1] = rep[0];
                rep[0] = x;
            }
            len = min_match + lenDec(&d, &m.rep_len, p);
            state = if (state < 7) 8 else 11;
        }
        if (rep[0] > at or len > out.len - at) return error.Damaged;
        const from = out[at - rep[0] ..];
        const to = out[at..][0..len];
        if (rep[0] >= len) @memcpy(to, from[0..len]) else for (to, from[0..len]) |*b, a| b.* = a;
        at += len;
    }
}

// ---------------------------------------------------------------- writer

const inf: u32 = 1 << 30;
const Node = struct { price: u32 = inf, prev: u32 = 0, len: u32 = 0, dist: u32 = 0, kind: u8 = 0, state: u8 = 0, rep: [4]u32 = .{ 1, 1, 1, 1 } };
// `kind`: 0 a literal, 1 one byte at the last distance, 2 a match at the last distance number `dist`,
// 3 a match at the distance `dist`.

fn cst(b: *const Bit, x: u1) u32 {
    return b.cost(x);
}
fn treeCost(t: []const Bit, v: u32, n: u5) u32 {
    var m: u32 = 1;
    var c: u32 = 0;
    var i = n;
    while (i > 0) {
        i -= 1;
        const x: u1 = @truncate(v >> i);
        c += t[m].cost(x);
        m = m << 1 | x;
    }
    return c;
}
fn lenCost(l: *const Len, p: usize, v: u32) u32 {
    if (v < 8) return cst(&l.short, 0) + treeCost(&l.low[p], v, 3);
    if (v < 16) return cst(&l.short, 1) + cst(&l.mid, 0) + treeCost(&l.middle[p], v - 8, 3);
    return cst(&l.short, 1) + cst(&l.mid, 1) + treeCost(&l.high, v - 16, 8);
}
fn slotOf(d: u32) u32 {
    if (d < 4) return d;
    const n: u5 = @intCast(31 - @clz(d));
    return @as(u32, n) * 2 + (d >> (n - 1) & 1);
}
fn distCost(m: *const Model, len: usize, dist: u32) u32 {
    const d = dist - 1;
    const s = slotOf(d);
    var c = treeCost(&m.slot[@min(len - min_match, 3)], s, 6);
    if (s >= 4) {
        const n: u5 = @intCast((s >> 1) - 1);
        c += if (s < 14) @as(u32, n) * 230 else (@as(u32, n) - 4) * 256 + treeCost(&m.alig, d & 15, 4);
    }
    return c;
}
fn litCost(m: *const Model, in: []const u8, at: usize, state: usize, rep0: usize) u32 {
    const prev: usize = if (at > 0) in[at - 1] else 0;
    const lit = &m.lit[at & pos_mask][prev >> 4];
    const v: u32 = in[at];
    var c: u32 = 0;
    var s: u32 = 1;
    var i: u5 = 8;
    if (state >= 7 and rep0 <= at) {
        const mb: u32 = in[at - rep0];
        while (i > 0) {
            i -= 1;
            const b: u1 = @truncate(mb >> i);
            const x: u1 = @truncate(v >> i);
            c += lit[@as(usize, 1) + b][s].cost(x);
            s = s << 1 | x;
            if (x != b) break;
        }
    }
    while (i > 0) {
        i -= 1;
        const x: u1 = @truncate(v >> i);
        c += lit[0][s].cost(x);
        s = s << 1 | x;
    }
    return c;
}
fn afterLit(s: usize) u8 {
    return @intCast(if (s < 4) 0 else if (s < 10) s - 3 else s - 6);
}

/// The caller frees the result. `in` is below 4 GiB.
pub fn encode(gpa: std.mem.Allocator, in: []const u8) std.mem.Allocator.Error![]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const work = arena.allocator();
    var e: coder.Encoder = .{ .gpa = gpa };
    errdefer e.out.deinit(gpa);
    const m = try work.create(Model);
    m.reset();
    // `head` and `chain` link the places with the same hash of 3 bytes. `head2` has the last place of
    // each pair of bytes. A place is stored plus 1, because 0 means none.
    const head = try work.alloc(u32, 1 << 16);
    @memset(head, 0);
    const head2 = try work.alloc(u32, 1 << 16);
    @memset(head2, 0);
    const chain = try work.alloc(u32, in.len + 1);
    const block = 4096;
    const nodes = try work.alloc(Node, block + max_match + 1);
    var path: std.ArrayList(u32) = .empty;
    var state: usize = 0;
    var rep: [4]u32 = .{ 1, 1, 1, 1 };
    var at: usize = 0;
    while (at < in.len) {
        const n: usize = @min(block, in.len - at);
        for (nodes) |*x| x.price = inf;
        nodes[0] = .{ .price = 0, .state = @intCast(state), .rep = rep };
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const pos = at + i;
            const nd = nodes[i];
            const left = in.len - pos;
            const p = pos & pos_mask;
            const st: usize = nd.state;
            // Pairs of length and distance. Both rise.
            var found: [48][2]u32 = undefined;
            var fc: usize = 0;
            if (left >= 3) {
                const h2 = @as(usize, in[pos]) | @as(usize, in[pos + 1]) << 8;
                const h = (h2 | @as(usize, in[pos + 2]) << 16) *% 0x9E3779B1 >> 8 & 0xffff;
                var best: usize = 1;
                if (head2[h2] > 0 and pos + 1 - head2[h2] <= 256) {
                    found[0] = .{ 2, @intCast(pos + 1 - head2[h2]) };
                    fc = 1;
                    best = 2;
                }
                var c = head[h];
                var tries: usize = 256;
                const most = @min(left, max_match);
                while (c > 0 and tries > 0) : (tries -= 1) {
                    const q = c - 1;
                    if (best >= most) break;
                    if (in[q + best] == in[pos + best] and in[q] == in[pos]) {
                        var l: usize = 0;
                        while (l < most and in[q + l] == in[pos + l]) l += 1;
                        if (l > best) {
                            best = l;
                            if (fc == found.len) {
                                fc -= 1;
                            }
                            found[fc] = .{ @intCast(l), @intCast(pos - q) };
                            fc += 1;
                        }
                    }
                    c = chain[q];
                }
                chain[pos] = head[h];
                head[h] = @intCast(pos + 1);
                head2[h2] = @intCast(pos + 1);
            }
            if (nd.price == inf) continue;
            const c0 = cst(&m.match[st][p], 0);
            const c1 = cst(&m.match[st][p], 1);
            relax(nodes, i, 1, nd.price + c0 + litCost(m, in, pos, st, nd.rep[0]), .{ .kind = 0, .state = afterLit(st), .rep = nd.rep });
            const cr = nd.price + c1 + cst(&m.rep[st], 1);
            if (nd.rep[0] <= pos and in[pos - nd.rep[0]] == in[pos])
                relax(nodes, i, 1, cr + cst(&m.rep0[st], 0) + cst(&m.rep0_long[st][p], 0), .{ .kind = 1, .state = if (st < 7) 9 else 11, .rep = nd.rep });
            for (0..4) |k| {
                const r = nd.rep[k];
                if (r > pos) continue;
                var l: usize = 0;
                const most = @min(left, max_match);
                while (l < most and in[pos - r + l] == in[pos + l]) l += 1;
                if (l < 2) continue;
                const base = cr + switch (k) {
                    0 => cst(&m.rep0[st], 0) + cst(&m.rep0_long[st][p], 1),
                    1 => cst(&m.rep0[st], 1) + cst(&m.rep1[st], 0),
                    2 => cst(&m.rep0[st], 1) + cst(&m.rep1[st], 1) + cst(&m.rep2[st], 0),
                    else => cst(&m.rep0[st], 1) + cst(&m.rep1[st], 1) + cst(&m.rep2[st], 1),
                };
                var nr: [4]u32 = nd.rep;
                if (k > 0) {
                    var j = k;
                    while (j > 0) : (j -= 1) nr[j] = nr[j - 1];
                    nr[0] = r;
                }
                var ll: usize = if (l > 64) l else 2;
                while (ll <= l) : (ll += 1) relax(nodes, i, ll, base + lenCost(&m.rep_len, p, @intCast(ll - 2)), .{ .kind = 2, .dist = @intCast(k), .state = if (st < 7) 8 else 11, .rep = nr });
            }
            const cm = nd.price + c1 + cst(&m.rep[st], 0);
            var from: usize = 2;
            for (found[0..fc]) |f| {
                var ll: usize = if (f[0] > 64) @max(from, f[0] - 1) else from;
                while (ll <= f[0]) : (ll += 1) relax(nodes, i, ll, cm + lenCost(&m.len, p, @intCast(ll - 2)) + distCost(m, ll, f[1]), .{ .kind = 3, .dist = f[1], .state = if (st < 7) 7 else 10, .rep = .{ f[1], nd.rep[0], nd.rep[1], nd.rep[2] } });
                from = f[0] + 1;
            }
        }
        // The parse can end after `n`, inside of a long match.
        var stop = n;
        var k = n;
        while (k < nodes.len) : (k += 1) if (nodes[k].price < inf and at + k <= in.len) {
            // Counts each further byte as 500/256 bits, about its cost in the next block.
            if (nodes[k].price -| @as(u32, @intCast((k - n) * 500)) < nodes[stop].price -| @as(u32, @intCast((stop - n) * 500)) or nodes[stop].price == inf) stop = k;
        };
        path.clearRetainingCapacity();
        var x: usize = stop;
        while (x > 0) {
            try path.append(work, @intCast(x));
            x = nodes[x].prev;
        }
        var y: usize = 0;
        var pi = path.items.len;
        while (pi > 0) {
            pi -= 1;
            const nx = nodes[path.items[pi]];
            write(&e, m, in, at + y, nodes[y].state, nodes[y].rep[0], nx);
            y = path.items[pi];
        }
        // The places after `n` that the parse covered are not in the chains yet.
        for (n..stop) |j| {
            const pos = at + j;
            if (in.len - pos >= 3) {
                const h2 = @as(usize, in[pos]) | @as(usize, in[pos + 1]) << 8;
                const h = (h2 | @as(usize, in[pos + 2]) << 16) *% 0x9E3779B1 >> 8 & 0xffff;
                chain[pos] = head[h];
                head[h] = @intCast(pos + 1);
                head2[h2] = @intCast(pos + 1);
            }
        }
        state = nodes[stop].state;
        rep = nodes[stop].rep;
        at += stop;
    }
    return e.finish();
}
fn relax(nodes: []Node, i: usize, len: usize, price: u32, to: Node) void {
    if (i + len >= nodes.len or price >= nodes[i + len].price) return;
    nodes[i + len] = to;
    nodes[i + len].price = price;
    nodes[i + len].prev = @intCast(i);
    nodes[i + len].len = @intCast(len);
}
fn treeEnc(e: *coder.Encoder, t: []Bit, v: u32, n: u5) void {
    var m: u32 = 1;
    var i = n;
    while (i > 0) {
        i -= 1;
        const x: u1 = @truncate(v >> i);
        e.bit(&t[m], x);
        m = m << 1 | x;
    }
}
fn lenEnc(e: *coder.Encoder, l: *Len, p: usize, v: u32) void {
    if (v < 8) {
        e.bit(&l.short, 0);
        return treeEnc(e, &l.low[p], v, 3);
    }
    e.bit(&l.short, 1);
    if (v < 16) {
        e.bit(&l.mid, 0);
        return treeEnc(e, &l.middle[p], v - 8, 3);
    }
    e.bit(&l.mid, 1);
    treeEnc(e, &l.high, v - 16, 8);
}
fn write(e: *coder.Encoder, m: *Model, in: []const u8, at: usize, state: usize, rep0: usize, n: Node) void {
    const p = at & pos_mask;
    if (n.kind == 0) {
        e.bit(&m.match[state][p], 0);
        const prev: usize = if (at > 0) in[at - 1] else 0;
        const lit = &m.lit[p][prev >> 4];
        const v: u32 = in[at];
        var s: u32 = 1;
        var i: u5 = 8;
        if (state >= 7 and rep0 <= at) {
            const mb: u32 = in[at - rep0];
            while (i > 0) {
                i -= 1;
                const b: u1 = @truncate(mb >> i);
                const x: u1 = @truncate(v >> i);
                e.bit(&lit[@as(usize, 1) + b][s], x);
                s = s << 1 | x;
                if (x != b) break;
            }
        }
        while (i > 0) {
            i -= 1;
            const x: u1 = @truncate(v >> i);
            e.bit(&lit[0][s], x);
            s = s << 1 | x;
        }
        return;
    }
    e.bit(&m.match[state][p], 1);
    if (n.kind == 3) {
        e.bit(&m.rep[state], 0);
        lenEnc(e, &m.len, p, n.len - 2);
        const d = n.dist - 1;
        const s = slotOf(d);
        treeEnc(e, &m.slot[@min(n.len - 2, 3)], s, 6);
        if (s >= 4) {
            const b: u5 = @intCast((s >> 1) - 1);
            if (s < 14) {
                var k: u32 = 1;
                for (0..b) |i| {
                    const x: u1 = @truncate(d >> @intCast(b - 1 - i));
                    e.bit(&m.low[s][@min(k, 15)], x);
                    k = k << 1 | x;
                }
            } else {
                e.raw(d >> 4 & ((@as(u32, 1) << (b - 4)) - 1), b - 4);
                treeEnc(e, &m.alig, d & 15, 4);
            }
        }
        return;
    }
    e.bit(&m.rep[state], 1);
    if (n.kind == 1) {
        e.bit(&m.rep0[state], 0);
        return e.bit(&m.rep0_long[state][p], 0);
    }
    if (n.dist == 0) {
        e.bit(&m.rep0[state], 0);
        e.bit(&m.rep0_long[state][p], 1);
    } else {
        e.bit(&m.rep0[state], 1);
        e.bit(&m.rep1[state], @intFromBool(n.dist > 1));
        if (n.dist > 1) e.bit(&m.rep2[state], @intFromBool(n.dist > 2));
    }
    lenEnc(e, &m.rep_len, p, n.len - 2);
}
