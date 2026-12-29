//! Vertices and indices of a pack, as `draw` lays them out: 20 bytes a vertex, 28 with a skin.
//!
//! The triangles come first. The coder walks over the surface: the next triangle shares an edge with
//! an earlier one, so most of them cost about a bit. Vertices at one place share their position and
//! differ in the normal, the texture coordinates or the colour. With the whole surface known, each value is
//! predicted from the triangles around it: a position by parallelograms, a normal by the faces, and
//! texture coordinates by the shape of the triangle.
//!
//! The order of triangles and vertices of a model is not kept, unless the model says so.
//!
//! A slice with vertices holds the slice with the indices, because both need the triangles.
const std = @import("std");
const nib = @import("nibble.zig");
const Bit = nib.Bit;
const Sym = nib.Sym;
const Num = nib.Num;
const Allocator = std.mem.Allocator;

pub const Model = struct {
    vertices: u32,
    indices: u32,
    skinned: bool = false,
    /// Keep the order of the triangles, for a model that blends.
    ordered: bool = false,
    /// Positions are multiples of `1 << grid`.
    grid: u4 = 0,
    /// Bits of a number of a normal, and of u and v.
    normal_bits: u5 = 10,
    u_bits: u5 = 12,
    v_bits: u5 = 12,
    /// How many times a step of v is as long as one of u on the picture, in 1/256.
    aspect: u32 = 256,
};

const none: u32 = 0xffff_ffff;
const Vec = @Vector(3, i32);

fn next(k: u32) u32 {
    return if (k % 3 == 2) k - 2 else k + 1;
}
fn prev(k: u32) u32 {
    return if (k % 3 == 0) k + 2 else k - 1;
}

// ---- the triangles ----

const Op = enum(u4) { new, right, left, end, far, open };

const Links = struct {
    /// By the last two steps and the number of triangles at the vertex ahead.
    op: [6 * 8]Sym,
    same: [48]Bit,
    chain: [9]Bit,
    fresh: [4]Bit,
    far: Num,
    start: Num,
};

/// The memory for the triangles of a model.
const Mesh = struct {
    /// The vertices of the triangles, by corner.
    tri: []u32,
    /// The corner on the other side of the edge that lies opposite to a corner.
    across: []u32,
    /// The open edges as rings. An edge has the number of its opposite corner.
    ring_next: []u32,
    ring_prev: []u32,
    stack: []u32,
    place: []u32,
    /// The vertices at one place, the newest first.
    twin: []u32,
    newest: []u32,
    edge_at: []u32,
    degree: []u8,
    places: u32 = 0,
    vertices: u32 = 0,
    corners: u32 = 0,

    fn from(m: *const Mesh, h: u32) u32 {
        return m.tri[next(h)];
    }
    fn to(m: *const Mesh, h: u32) u32 {
        return m.tri[prev(h)];
    }
    fn isOpen(m: *const Mesh, h: u32) bool {
        return h != none and m.ring_next[h] != none;
    }
    fn link(m: *Mesh, a: u32, b: u32) void {
        m.ring_next[a] = b;
        m.ring_prev[b] = a;
    }
    fn insert(m: *Mesh, h: u32, new: u32) void {
        m.link(new, m.ring_next[h]);
        m.link(h, new);
    }
    fn remove(m: *Mesh, h: u32) void {
        m.link(m.ring_prev[h], m.ring_next[h]);
        m.ring_next[h] = none;
    }
    fn glue(m: *Mesh, a: u32, b: u32) void {
        m.across[a] = b;
        m.across[b] = a;
    }
};

/// The source triangles for the encoder.
const Guide = struct {
    /// The vertices of the source by corner, and the place of each.
    tri: []const u32,
    spot: []const u32,
    /// Corners by the hash of the edge opposite to them, as lists.
    first: []u32,
    later: []u32,
    /// The number of the new vertex and of the new place, or `none`.
    vertex: []u32,
    place: []u32,
    /// The source of each new vertex.
    source: []u32,
    done: []bool,
    /// The next triangle to look at for a start.
    at: u32 = 0,

    fn bucket(g: *const Guide, a: u32, b: u32) usize {
        return (@as(u64, a) *% 0x9E3779B97F4A7C15 +% b) *% 0xD6E8FEB86659FD93 >> 32 & (g.first.len - 1);
    }
    /// An open triangle with the edge from place `a` to place `b`: its corner opposite to the edge.
    fn find(g: *const Guide, a: u32, b: u32, va: u32, vb: u32) u32 {
        var k = g.first[g.bucket(a, b)];
        var got = none;
        while (k != none) : (k = g.later[k]) {
            const x = g.tri[next(k)];
            const y = g.tri[prev(k)];
            if (g.done[k / 3] or g.spot[x] != a or g.spot[y] != b) continue;
            if (g.vertex[x] == va and g.vertex[y] == vb) return k;
            got = k;
        }
        return got;
    }
};

fn Walk(comptime C: type) type {
    const writes = C != nib.Reader;
    return struct {
        c: *C,
        l: *Links,
        m: *Mesh,
        g: if (writes) *Guide else void,
        max_vertices: u32,

        const W = @This();

        fn newVertex(w: *W, place: u32, source: u32) error{Damaged}!u32 {
            const m = w.m;
            const v = m.vertices;
            if (v == w.max_vertices) return error.Damaged;
            m.vertices += 1;
            m.place[v] = place;
            m.twin[v] = if (place < m.places) m.newest[place] else none;
            if (place == m.places) {
                m.places += 1;
                m.degree[place] = 0;
                m.edge_at[place] = none;
                if (writes) w.g.place[w.g.spot[source]] = place;
            }
            m.newest[place] = v;
            if (writes) {
                w.g.vertex[source] = v;
                w.g.source[v] = source;
            }
            return v;
        }
        /// The vertex of a corner at a known place. `a` and `b` are the vertices of the triangles beside it.
        fn vertexAt(w: *W, place: u32, a: u32, b: u32, ctx: u32, source: u32) error{Damaged}!u32 {
            const m = w.m;
            const want = if (writes) w.g.vertex[source] else 0;
            const many: u32 = @intFromBool(m.twin[m.newest[place]] != none);
            if (a != none and w.c.bit(&w.l.same[ctx * 2 + many], @intFromBool(want == a)) == 1) return a;
            if (b != none and b != a and w.c.bit(&w.l.same[24 + ctx * 2 + many], @intFromBool(want == b)) == 1) return b;
            var v = m.newest[place];
            var i: u32 = 0;
            while (v != none and i < 8) : (v = m.twin[v]) {
                if (v == a or v == b) continue;
                if (w.c.bit(&w.l.chain[i], @intFromBool(want == v)) == 1) return v;
                i += 1;
            }
            if (i == 8 and w.c.bit(&w.l.chain[8], @intFromBool(want != none)) == 1) {
                const back: u32 = @bitCast(nib.num(w.c, &w.l.start, 4, if (writes) @intCast(m.vertices - 1 - want) else 0));
                if (back >= m.vertices) return error.Damaged;
                return m.vertices - 1 - back;
            }
            return w.newVertex(place, source);
        }
        fn oldPlace(w: *W, n: *Num, source: u32) error{Damaged}!u32 {
            const m = w.m;
            const back: u32 = @bitCast(nib.num(w.c, n, 3, if (writes) @intCast(m.places - 1 - w.g.place[w.g.spot[source]]) else 0));
            if (back >= m.places) return error.Damaged;
            return m.places - 1 - back;
        }
        fn anyVertex(w: *W, ctx: u32, source: u32) error{Damaged}!u32 {
            const m = w.m;
            const known = writes and w.g.place[w.g.spot[source]] != none;
            if (m.places == 0 or w.c.bit(&w.l.fresh[ctx], @intFromBool(!known)) == 1) return w.newVertex(m.places, source);
            const place = try w.oldPlace(&w.l.start, source);
            return w.vertexAt(place, none, none, 0, source);
        }
        fn put(w: *W, a: u32, b: u32, d: u32) u32 {
            const m = w.m;
            const k = m.corners;
            m.corners += 3;
            for ([3]u32{ a, b, d }, 0..) |v, i| {
                m.tri[k + i] = v;
                m.across[k + i] = none;
                m.ring_next[k + i] = none;
                const n = &m.degree[m.place[v]];
                n.* +|= 1;
            }
            return k;
        }

        fn ordered(w: *W) error{Damaged}!void {
            while (w.m.corners < w.m.tri.len) {
                const k = w.m.corners;
                var v: [3]u32 = undefined;
                for (&v, 0..) |*x, i| {
                    const source = if (writes) w.g.tri[k + i] else 0;
                    const old = writes and w.g.vertex[source] != none;
                    if (w.m.vertices > 0 and w.c.bit(&w.l.same[i], @intFromBool(old)) == 1) {
                        const back: u32 = @bitCast(nib.num(w.c, &w.l.far, @intCast(i), if (writes) @intCast(w.m.vertices - 1 - w.g.vertex[source]) else 0));
                        if (back >= w.m.vertices) return error.Damaged;
                        x.* = w.m.vertices - 1 - back;
                    } else x.* = try w.anyVertex(3, source);
                }
                _ = w.put(v[0], v[1], v[2]);
            }
        }

        fn surface(w: *W) error{Damaged}!void {
            const m = w.m;
            const c = w.c;
            var depth: u32 = 0;
            var gate = none;
            var last: u32 = 5;
            var seam: u32 = 0;
            while (m.corners < m.tri.len) {
                if (gate == none or !m.isOpen(gate)) {
                    if (depth > 0) {
                        depth -= 1;
                        gate = m.stack[depth];
                        continue;
                    }
                    // A new piece of the surface.
                    var s: [3]u32 = @splat(0);
                    if (writes) {
                        while (w.g.done[w.g.at]) w.g.at += 1;
                        w.g.done[w.g.at] = true;
                        s = w.g.tri[3 * w.g.at ..][0..3].*;
                    }
                    const a = try w.anyVertex(0, s[0]);
                    const b = try w.anyVertex(1, s[1]);
                    const d = try w.anyVertex(2, s[2]);
                    const k = w.put(a, b, d);
                    for (0..3) |i| {
                        const h = k + @as(u32, @intCast(i));
                        m.link(h, next(h));
                        m.edge_at[m.place[m.from(h)]] = h;
                    }
                    m.stack[0] = k;
                    m.stack[1] = k + 1;
                    depth = 2;
                    gate = k + 2;
                    last = 5;
                    continue;
                }
                const h = gate;
                const f = m.from(h);
                const t = m.to(h);
                const hn = m.ring_next[h];
                const hp = m.ring_prev[h];
                // The corner of the source triangle, and its vertices.
                var sk: u32 = 0;
                var sf: u32 = 0;
                var st: u32 = 0;
                var sc: u32 = 0;
                var want: Op = .open;
                if (writes) {
                    sk = w.g.find(w.g.spot[w.g.source[t]], w.g.spot[w.g.source[f]], t, f);
                    if (sk != none) {
                        w.g.done[sk / 3] = true;
                        st = w.g.tri[next(sk)];
                        sf = w.g.tri[prev(sk)];
                        sc = w.g.tri[sk];
                        const p = w.g.place[w.g.spot[sc]];
                        const right = hn != h and m.place[m.to(hn)] == p and m.place[m.from(hn)] == m.place[t];
                        const left = hp != h and m.place[m.from(hp)] == p and m.place[m.to(hp)] == m.place[f];
                        want = if (p == none) .new else if (right and left and hn != hp) .end else if (right) .right else if (left) .left else .far;
                    }
                }
                const ahead = @min(m.degree[m.place[t]], 8) -| 1;
                const got = c.sym(&w.l.op[last * 8 + ahead], @backingInt(want));
                const op: Op = if (got < 6) @fromBackingInt(got) else return error.Damaged;
                last = got;
                if (op == .open) {
                    m.remove(h);
                    gate = none;
                    continue;
                }
                const right = op == .right or op == .end;
                const left = op == .left or op == .end;
                const nt = try w.vertexAt(m.place[t], t, if (right) m.from(hn) else none, seam, st);
                const nf = try w.vertexAt(m.place[f], f, if (left) m.to(hp) else none, 4 + @as(u32, @intFromBool(nt == t)) * 2 + (seam & 1), sf);
                seam = @as(u32, @intFromBool(nt == t)) * 2 + @intFromBool(nf == f);
                const nc = switch (op) {
                    .new => try w.newVertex(m.places, sc),
                    .far => try w.vertexAt(try w.oldPlace(&w.l.far, sc), none, none, 0, sc),
                    .right => try w.vertexAt(m.place[m.to(hn)], m.to(hn), none, 8 + seam, sc),
                    .left => try w.vertexAt(m.place[m.from(hp)], m.from(hp), none, 8 + seam, sc),
                    else => try w.vertexAt(m.place[m.to(hn)], m.to(hn), m.from(hp), 8 + seam, sc),
                };
                const k = w.put(nc, nt, nf);
                // The edge from `f` to the new corner lies opposite to the corner at `t`.
                const fc = k + 1;
                const ct = k + 2;
                m.insert(h, fc);
                m.insert(fc, ct);
                m.glue(h, k);
                m.remove(h);
                if (right and m.isOpen(hn)) {
                    m.glue(ct, hn);
                    m.remove(hn);
                    m.remove(ct);
                }
                if (left and m.isOpen(hp)) {
                    m.glue(fc, hp);
                    m.remove(hp);
                    m.remove(fc);
                }
                if (op == .far) {
                    // The new corner lies on a ring: the two rings join, or the ring splits.
                    const e = m.edge_at[m.place[nc]];
                    if (m.isOpen(e) and m.place[m.from(e)] == m.place[nc]) {
                        const x = m.ring_prev[e];
                        m.link(fc, e);
                        m.link(x, ct);
                    }
                }
                gate = none;
                if (m.isOpen(fc)) {
                    m.edge_at[m.place[nf]] = fc;
                    gate = fc;
                }
                if (m.isOpen(ct)) {
                    m.edge_at[m.place[nc]] = ct;
                    if (gate != none) {
                        m.stack[depth] = fc;
                        depth += 1;
                    }
                    gate = ct;
                }
            }
        }
    };
}

// ---- the values of the vertices ----

/// The numbers of a vertex apart from its position, as the stream has them.
const Point = struct {
    normal: [2]i16 = .{ 0, 0 },
    uv: [2]u16 = .{ 0, 0 },
    colour: u32 = 0,
    slot: u16 = 0,
    joints: [4]u8 = @splat(0),
    weights: [4]u8 = @splat(0),
};

const Tables = struct {
    /// By the kind of the prediction and the axis.
    position: [3][3]Num,
    twin: [3][8]Bit,
    normal: [2]Num,
    uv: [3][2]Num,
    side: [3]Bit,
    slot_same: Bit,
    slot: Num,
    colour_same: [2]Bit,
    colour: Num,
    skin_same: [2]Bit,
    joint_count: [5]Sym,
    joint: [4]Sym,
    joint_far: Num,
    weight: [2]Num,
};

const Values = struct {
    m: *const Mesh,
    /// The corners at each place.
    first: []u32,
    corners: []u32,
    at: []Vec,
    /// About how many bits the last prediction at a place was wrong.
    miss: []u8,
    faces: [][3]i64,
    lead: []u32,
    points: []Point,

    /// Lists the corners by place. `first` has one more item than there are places.
    fn sort(s: *Values) void {
        const m = s.m;
        @memset(s.first[0 .. m.places + 1], 0);
        for (m.tri) |v| s.first[m.place[v] + 1] += 1;
        for (0..m.places) |p| s.first[p + 1] += s.first[p];
        // Filling moves each start to the next one, so the starts are set back after it.
        for (m.tri, 0..) |v, k| {
            const p = m.place[v];
            s.corners[s.first[p]] = @intCast(k);
            s.first[p] += 1;
        }
        var p = m.places;
        while (p > 0) : (p -= 1) s.first[p] = s.first[p - 1];
        s.first[0] = 0;
    }
    fn around(s: *const Values, place: u32) []const u32 {
        return s.corners[s.first[place]..s.first[place + 1]];
    }
};

fn positions(c: anytype, t: *Tables, s: *Values) void {
    const m = s.m;
    for (0..m.places) |i| {
        const p: u32 = @intCast(i);
        var sum: Vec = @splat(0);
        var count: i32 = 0;
        var kind: usize = 2;
        var guess: Vec = if (p > 0) s.at[p - 1] else @splat(0);
        var miss: u32 = if (p > 0) s.miss[p - 1] else 10;
        for (s.around(p)) |k| {
            const a = m.place[m.tri[next(k)]];
            const b = m.place[m.tri[prev(k)]];
            if (a < p and b < p) {
                const o = m.across[k];
                if (o != none and m.place[m.tri[o]] < p) {
                    if (count == 4) break;
                    sum += s.at[a] + s.at[b] - s.at[m.place[m.tri[o]]];
                    miss = if (count == 0) (@as(u32, s.miss[a]) + s.miss[b] + 1) / 2 else @min(miss, (@as(u32, s.miss[a]) + s.miss[b] + 1) / 2);
                    count += 1;
                    kind = 0;
                } else if (count == 0) {
                    kind = 1;
                    guess = s.at[@max(a, b)];
                    miss = s.miss[@max(a, b)];
                }
            } else if (kind == 2 and (a < p or b < p)) {
                guess = s.at[if (a < p) a else b];
                miss = s.miss[if (a < p) a else b];
            }
        }
        if (count > 0) guess = switch (count) {
            1 => sum,
            2 => sum >> @splat(1),
            3 => @divFloor(sum, @as(Vec, @splat(3))),
            else => sum >> @splat(2),
        };
        const real = s.at[p];
        var got: Vec = undefined;
        var bits: u32 = 0;
        inline for (0..3) |x| {
            const e = nib.num(c, &t.position[kind][x], if (x == 0) miss / 2 else (miss + bits) / 4, real[x] -% guess[x]);
            got[x] = guess[x] +% e;
            bits = @max(bits, nib.bitsOf(e));
        }
        s.at[p] = got;
        s.miss[p] = @intCast(bits);
    }
}

/// Whether vertex `v` has the value of an earlier vertex at its place. Gives the first vertex with that value.
fn twinOf(c: anytype, t: *[8]Bit, s: *Values, v: u32, same: anytype) u32 {
    var w = s.m.twin[v];
    var i: usize = 0;
    while (w != none and i < 8) : (w = s.m.twin[w]) {
        if (s.lead[w] != w) continue;
        if (c.bit(&t[i], @intFromBool(same.of(s.points, v, w))) == 1) return w;
        i += 1;
    }
    return v;
}

const SameNormal = struct {
    fn of(_: @This(), p: []const Point, a: u32, b: u32) bool {
        return p[a].normal[0] == p[b].normal[0] and p[a].normal[1] == p[b].normal[1];
    }
};
const SameUv = struct {
    fn of(_: @This(), p: []const Point, a: u32, b: u32) bool {
        return p[a].uv[0] == p[b].uv[0] and p[a].uv[1] == p[b].uv[1];
    }
};

/// The corner of the square that a point of the lower half of the sphere is folded to, and back.
fn fold(x: i32, y: i32, one: i32) [2]i32 {
    const a: i32 = one - @as(i32, @intCast(@abs(y)));
    const b: i32 = one - @as(i32, @intCast(@abs(x)));
    return .{ if (x < 0) -a else a, if (y < 0) -b else b };
}
fn wrap(x: i32, one: i32) i32 {
    return if (x > one) x - 2 * one - 1 else if (x < -one) x + 2 * one + 1 else x;
}

fn normals(c: anytype, t: *Tables, s: *Values, bits: u5) void {
    const m = s.m;
    const one = (@as(i32, 1) << (bits - 1)) - 1;
    for (0..m.vertices) |i| s.lead[i] = twinOf(c, &t.twin[0], s, @intCast(i), SameNormal{});
    @memset(s.faces[0..m.vertices], .{ 0, 0, 0 });
    var k: usize = 0;
    while (k < m.tri.len) : (k += 3) {
        const v = m.tri[k..][0..3];
        const a = s.at[m.place[v[0]]];
        const u: @Vector(3, i64) = s.at[m.place[v[1]]] - a;
        const w: @Vector(3, i64) = s.at[m.place[v[2]]] - a;
        const n = [3]i64{ u[1] * w[2] - u[2] * w[1], u[2] * w[0] - u[0] * w[2], u[0] * w[1] - u[1] * w[0] };
        for (v) |x| for (&s.faces[s.lead[x]], n) |*f, y| {
            f.* +%= y;
        };
    }
    var miss: u32 = 2;
    for (0..m.vertices) |i| {
        const p = &s.points[i];
        if (s.lead[i] != i) {
            p.normal = s.points[s.lead[i]].normal;
            continue;
        }
        const f = s.faces[i];
        const size: i64 = @intCast(@abs(f[0]) +| @abs(f[1]) +| @abs(f[2]) & std.math.maxInt(i64));
        var g: [2]i32 = .{ 0, 0 };
        if (size > 0) for (0..2) |x| {
            g[x] = @intCast(std.math.clamp(@divFloor(f[x] *% one *% 2 +% size, size *% 2), -one, one));
        };
        var r: [2]i32 = .{ p.normal[0], p.normal[1] };
        // The coder sees the half of the sphere around the guess, where the numbers have no jump.
        const low = f[2] < 0;
        if (low) r = fold(r[0], r[1], one);
        var e: [2]i32 = undefined;
        for (0..2) |x| {
            e[x] = nib.num(c, &t.normal[x], if (x == 0) miss else (miss + nib.bitsOf(e[0]) + 1) / 2, wrap(r[x] -% g[x], one));
            r[x] = std.math.clamp(wrap(g[x] +% e[x] % (2 * one + 1), one), -one, one);
        }
        miss = (miss + nib.bitsOf(e[0]) + nib.bitsOf(e[1]) + 1) / 3;
        if (low) r = fold(r[0], r[1], one);
        p.normal = .{ @intCast(r[0]), @intCast(r[1]) };
    }
}

fn root(x: u64) u64 {
    if (x == 0) return 0;
    var r: u64 = @as(u64, 1) << @intCast((65 - @clz(x)) / 2);
    while (true) {
        const q = (r + x / r) >> 1;
        if (q >= r) return r;
        r = q;
    }
}

/// The texture coordinates of a corner of a triangle with the shape of the triangle on the surface: the point
/// along the edge from `a` to `b`, and the way from there to each side.
fn shape(a: Vec, b: Vec, p: Vec, ua: [2]u16, ub: [2]u16, aspect: u32) ?struct { mid: [2]i32, out: [2]i32 } {
    const d = b - a;
    const e = p - a;
    const big = @reduce(.Max, @max(@as(@Vector(3, u32), @abs(d)), @as(@Vector(3, u32), @abs(e))));
    const shift: u5 = @intCast((32 - @as(u32, @clz(big))) -| 13);
    const x: @Vector(3, i64) = d >> @splat(shift);
    const y: @Vector(3, i64) = e >> @splat(shift);
    const n = @reduce(.Add, x * x);
    if (n == 0) return null;
    const along = @reduce(.Add, x * y);
    const nx = x[1] * y[2] - x[2] * y[1];
    const ny = x[2] * y[0] - x[0] * y[2];
    const nz = x[0] * y[1] - x[1] * y[0];
    const h: i64 = @intCast(root(@intCast(nx * nx + ny * ny + nz * nz)));
    const du = @as(i64, ub[0]) - ua[0];
    const dv = @as(i64, ub[1]) - ua[1];
    const mid = [2]i64{ ua[0] + @divTrunc(du * along, n), ua[1] + @divTrunc(dv * along, n) };
    const out = [2]i64{ -@divTrunc(@divTrunc(dv * h, n) * aspect, 256), @divTrunc(@divTrunc(du * h, n) * 256, aspect) };
    const most = 1 << 20;
    return .{
        .mid = .{ @intCast(std.math.clamp(mid[0], -most, most)), @intCast(std.math.clamp(mid[1], -most, most)) },
        .out = .{ @intCast(std.math.clamp(out[0], -most, most)), @intCast(std.math.clamp(out[1], -most, most)) },
    };
}

fn textures(c: anytype, t: *Tables, s: *Values, model: *const Model, similar: bool) void {
    const m = s.m;
    const most = [2]i32{ (@as(i32, 1) << model.u_bits) - 1, (@as(i32, 1) << model.v_bits) - 1 };
    for (0..m.vertices) |i| s.lead[i] = none;
    var side: u32 = 0;
    var misses: [3]u32 = .{ 3, 3, 6 };
    for (0..m.vertices) |i| {
        const v: u32 = @intCast(i);
        const p = &s.points[v];
        s.lead[v] = twinOf(c, &t.twin[1], s, v, SameUv{});
        if (s.lead[v] != v) {
            p.uv = s.points[s.lead[v]].uv;
            continue;
        }
        var kind: usize = 2;
        var guess: [2]i32 = if (v > 0) .{ s.points[v - 1].uv[0], s.points[v - 1].uv[1] } else .{ 0, 0 };
        var best: [2]u32 = undefined;
        var opposite = none;
        for (s.around(m.place[v])) |k| {
            if (m.tri[k] != v) continue;
            const a = m.tri[next(k)];
            const b = m.tri[prev(k)];
            if (a < v and b < v) {
                if (kind == 0) continue;
                kind = 0;
                best = .{ a, b };
                const o = m.across[k];
                if (o != none and m.tri[o] < v and m.tri[next(o)] == b and m.tri[prev(o)] == a) {
                    opposite = m.tri[o];
                    break;
                }
            } else if (kind == 2 and (a < v or b < v)) {
                kind = 1;
                const w = &s.points[if (a < v) a else b];
                guess = .{ w.uv[0], w.uv[1] };
            }
        }
        if (kind == 0) {
            const ua = s.points[best[0]].uv;
            const ub = s.points[best[1]].uv;
            const sh = if (similar) shape(s.at[m.place[best[0]]], s.at[m.place[best[1]]], s.at[m.place[v]], ua, ub, model.aspect) else null;
            if (sh) |x| {
                const plus = [2]i32{ x.mid[0] + x.out[0], x.mid[1] + x.out[1] };
                const minus = [2]i32{ x.mid[0] - x.out[0], x.mid[1] - x.out[1] };
                const real = p.uv;
                const nearer = @abs(real[0] - plus[0]) + @abs(real[1] - plus[1]) <= @abs(real[0] - minus[0]) + @abs(real[1] - minus[1]);
                side = c.bit(&t.side[side], @intFromBool(nearer));
                guess = if (side == 1) plus else minus;
            } else if (opposite != none) {
                const uo = s.points[opposite].uv;
                guess = .{ @as(i32, ua[0]) + ub[0] - uo[0], @as(i32, ua[1]) + ub[1] - uo[1] };
            } else guess = .{ (@as(i32, ua[0]) + ub[0]) >> 1, (@as(i32, ua[1]) + ub[1]) >> 1 };
        }
        var bits: u32 = 0;
        for (0..2) |x| {
            const g = std.math.clamp(guess[x], 0, most[x]);
            const e = nib.num(c, &t.uv[kind][x], if (x == 0) misses[kind] / 2 else (misses[kind] + nib.bitsOf(@as(i32, @intCast(bits)))) / 3, @as(i32, p.uv[x]) - g);
            p.uv[x] = @intCast(std.math.clamp(g +% e, 0, most[x]));
            bits = @max(bits, nib.bitsOf(e));
        }
        misses[kind] = (misses[kind] + bits + 1) / 2;
    }
}

/// An earlier vertex near `v`: at its place, or else in one of its triangles, or else the last one.
fn neighbour(s: *const Values, v: u32) u32 {
    const m = s.m;
    if (m.twin[v] != none) return m.twin[v];
    for (s.around(m.place[v])) |k| {
        if (m.tri[next(k)] < v) return m.tri[next(k)];
        if (m.tri[prev(k)] < v) return m.tri[prev(k)];
    }
    return v - 1;
}

fn colours(c: anytype, t: *Tables, s: *Values) void {
    var same: u32 = 1;
    for (0..s.m.vertices) |i| {
        const p = &s.points[i];
        const q: Point = if (i > 0) s.points[neighbour(s, @intCast(i))] else .{ .colour = 0xffff_ffff };
        if (c.bit(&t.slot_same, @intFromBool(p.slot == q.slot)) == 1) p.slot = q.slot else {
            p.slot = @truncate(@as(u32, @bitCast(q.slot +% nib.num(c, &t.slot, 0, @as(i32, p.slot) - q.slot))));
        }
        same = c.bit(&t.colour_same[same], @intFromBool(p.colour == q.colour));
        if (same == 1) p.colour = q.colour else {
            var got: u32 = 0;
            for (0..4) |x| {
                const shift: u5 = @intCast(8 * x);
                const old: i32 = @intCast(q.colour >> shift & 255);
                const e = nib.num(c, &t.colour, @intCast(x), @as(i32, @intCast(p.colour >> shift & 255)) - old);
                got |= @as(u32, @bitCast(old +% e)) & 255 << shift;
            }
            p.colour = got;
        }
    }
}

fn skins(c: anytype, t: *Tables, s: *Values) void {
    const m = s.m;
    var same: u32 = 1;
    for (0..m.vertices) |i| {
        const v: u32 = @intCast(i);
        const p = &s.points[v];
        if (m.twin[v] != none) {
            const q = &s.points[m.twin[v]];
            if (c.bit(&t.twin[2][0], @intFromBool(std.meta.eql(p.joints, q.joints) and std.meta.eql(p.weights, q.weights))) == 1) {
                p.joints = q.joints;
                p.weights = q.weights;
                continue;
            }
        }
        // The two nearest vertices, and the joints of both.
        const a = if (v > 0) neighbour(s, v) else 0;
        var b = a;
        for (s.around(m.place[v])) |k| for ([2]u32{ m.tri[next(k)], m.tri[prev(k)] }) |x| {
            if (x < v and m.place[x] != m.place[a]) b = x;
        };
        const qa: Point = if (v > 0) s.points[a] else .{ .weights = .{ 255, 0, 0, 0 } };
        const qb: Point = if (v > 0) s.points[b] else qa;
        same = c.bit(&t.skin_same[same], @intFromBool(std.meta.eql(p.joints, qa.joints) and std.meta.eql(p.weights, qa.weights)));
        if (same == 1) {
            p.joints = qa.joints;
            p.weights = qa.weights;
            continue;
        }
        var list: [8]u8 = undefined;
        var sums: [8]u32 = undefined;
        var known: u32 = 0;
        for ([2]*const Point{ &qa, &qb }) |q| for (q.joints, q.weights) |j, w| {
            if (w == 0) continue;
            const at = std.mem.indexOfScalar(u8, list[0..known], j) orelse at: {
                list[known] = j;
                sums[known] = 0;
                known += 1;
                break :at known - 1;
            };
            sums[at] += w;
        };
        var count: u32 = 0;
        for (p.weights) |w| count += @intFromBool(w > 0);
        var near: u32 = 0;
        for (qa.weights) |w| near += @intFromBool(w > 0);
        count = @min(@max(c.sym(&t.joint_count[near], @intCast(count & 7)), 1), 4);
        const real = p.*;
        p.joints = @splat(0);
        p.weights = @splat(0);
        var left: i32 = 255;
        for (0..count) |x| {
            const found: u32 = @intCast(std.mem.indexOfScalar(u8, list[0..known], real.joints[x]) orelse 8);
            const n = c.sym(&t.joint[x], @intCast(found));
            var guess = @divTrunc(left, @as(i32, @intCast(count - x)));
            if (n < known) {
                p.joints[x] = list[n];
                guess = @intCast(sums[n] / 2);
            } else {
                const old: i32 = if (x > 0) p.joints[x - 1] else qa.joints[0];
                p.joints[x] = @truncate(@as(u32, @bitCast(old +% nib.num(c, &t.joint_far, 2, @as(i32, real.joints[x]) - old))));
            }
            if (x + 1 == count) p.weights[x] = @intCast(left) else {
                const g = @min(guess, left);
                const e = nib.num(c, &t.weight[@min(x, 1)], 3, @as(i32, real.weights[x]) - g);
                p.weights[x] = @intCast(std.math.clamp(g +% e, 0, left));
                left -= p.weights[x];
            }
        }
    }
}
