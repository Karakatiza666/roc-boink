//! Vertices and indices of a pack, as `draw` lays them out: 20 bytes a vertex, 28 with a skin. row.zig reads and
//! writes the packed parts.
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
const row_parts = @import("row.zig");
const Bit = nib.Bit;
const Sym = nib.Sym;
const Num = nib.Num;
const Allocator = std.mem.Allocator;

pub const Model = struct {
    vertices: u32,
    indices: u32,
    skinned: bool = false,
    /// Keep the place of each triangle, for a model that blends or has several levels of detail.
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
    /// The colour, and the two bytes behind the material.
    tints: [2]u32 = .{ 0x00ff_ffff, 0xffff },
    slot: u16 = 0,
    joints: [4]u8 = @splat(0),
    weights: [4]u8 = @splat(0),

    /// The largest weight first, of equal ones the smallest joint, and no joint without a weight.
    fn sortSkin(p: *Point) void {
        for (1..4) |i| {
            var k = i;
            while (k > 0 and (p.weights[k] > p.weights[k - 1] or (p.weights[k] == p.weights[k - 1] and p.joints[k] < p.joints[k - 1]))) : (k -= 1) {
                std.mem.swap(u8, &p.weights[k], &p.weights[k - 1]);
                std.mem.swap(u8, &p.joints[k], &p.joints[k - 1]);
            }
        }
        for (&p.joints, p.weights) |*j, w| {
            if (w == 0) j.* = 0;
        }
    }
    fn sameSkin(p: *const Point, q: *const Point) bool {
        return @as(u32, @bitCast(p.joints)) == @as(u32, @bitCast(q.joints)) and @as(u32, @bitCast(p.weights)) == @as(u32, @bitCast(q.weights));
    }
};

const Tables = struct {
    /// By the kind of the prediction and the axis.
    position: [4][3]Num,
    /// Whether a place is the mirror image of an earlier one, by the answer before and the kind of the candidate.
    image: [3][2]Bit,
    exact: Bit,
    planes: Num,
    /// Whether a normal, texture coordinates or a skin come from the image.
    taken: [3][2]Bit,
    twin: [3][8]Bit,
    normal: [2]Num,
    uv: [3][2]Num,
    side: [3]Bit,
    slot_same: Bit,
    slot: Num,
    tint_same: [2][2]Bit,
    tint: [2]Num,
    skin_same: [2]Bit,
    joint_count: [5]Sym,
    joint: [4]Sym,
    joint_far: Num,
    weight: [2]Num,
};

/// How far a search goes before the coder does without its result, so that the time of a decoder follows
/// from the number of triangles also for damaged input.
const probes = 64;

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
    /// The mirror image of each place, for each axis.
    image: [3][]u32,
    /// For how each corner counts in the normal of its vertex.
    by_angle: bool,
    /// The places by a hash of their position.
    found: []u32,
    /// For each axis, the sum of a coordinate and that of its image. Null: the surface has no such symmetry.
    planes: [3]?i32,

    fn slot(s: *const Values, p: Vec) usize {
        const h = (@as(u32, @bitCast(p[0])) *% 0x9E3779B1 ^ @as(u32, @bitCast(p[1])) *% 0x85EBCA77 ^ @as(u32, @bitCast(p[2])) *% 0xC2B2AE3D);
        return (h ^ h >> 15) & @as(u32, @intCast(s.found.len - 1));
    }
    fn placeAt(s: *const Values, p: Vec) u32 {
        var i = s.slot(p);
        for (0..probes) |_| {
            if (s.found[i] == none) break;
            if (@reduce(.And, s.at[s.found[i]] == p)) return s.found[i];
            i = (i + 1) & (s.found.len - 1);
        }
        return none;
    }
    fn mirrored(s: *const Values, axis: usize, p: Vec) Vec {
        var q: [3]i32 = p;
        q[axis] = s.planes[axis].? - q[axis];
        return q;
    }
    /// Enter a place whose position is known, and find its images.
    fn enter(s: *Values, p: u32) void {
        for (0..3) |axis| if (s.planes[axis] != null and s.image[axis][p] == none) {
            const q = s.mirrored(axis, s.at[p]);
            const other = if (@reduce(.And, q == s.at[p])) p else s.placeAt(q);
            if (other != none and s.image[axis][other] == none) {
                s.image[axis][p] = other;
                s.image[axis][other] = p;
            }
        };
        var i = s.slot(s.at[p]);
        for (0..probes) |_| {
            if (s.found[i] == none) {
                s.found[i] = p;
                break;
            }
            i = (i + 1) & (s.found.len - 1);
        }
    }
    /// The place whose mirror image is likely to be the new place `p`: a neighbour of the images of
    /// its neighbours, and of several the one whose image is the nearest to `guess`.
    fn likeness(s: *const Values, p: u32, guess: Vec) ?struct { place: u32, axis: u2, at: Vec, sure: bool } {
        const m = s.m;
        var best: i32 = std.math.maxInt(i32);
        var got: @typeInfo(@typeInfo(@TypeOf(likeness)).@"fn".return_type.?).optional.child = undefined;
        var sure = false;
        for (0..3) |axis| if (s.planes[axis] != null) {
            const image = s.image[axis];
            for (s.around(p), 0..) |k, i| {
                if (i == 8) break;
                const a = m.place[m.tri[next(k)]];
                const b = m.place[m.tri[prev(k)]];
                for ([2]u32{ a, b }, [2]u32{ b, a }) |x, y| {
                    if (x >= p or image[x] == none) continue;
                    const both = y < p and image[y] != none;
                    if (sure and !both) continue;
                    for (s.around(image[x]), 0..) |c, n| {
                        if (n == 12) break;
                        for ([2]u32{ next(c), prev(c) }, [2]u32{ prev(c), next(c) }) |one, two| {
                            const q = m.place[m.tri[one]];
                            if (q >= p or image[q] != none) continue;
                            const edge = both and m.place[m.tri[two]] == image[y];
                            if (sure and !edge) continue;
                            const at = s.mirrored(axis, s.at[q]);
                            const far: i32 = @reduce(.Add, @as(Vec, @intCast(@abs(at - guess))));
                            if (far < best or (edge and !sure)) {
                                best = far;
                                sure = edge;
                                got = .{ .place = q, .axis = @intCast(axis), .at = at, .sure = edge };
                            }
                        }
                    }
                }
            }
        };
        return if (best < std.math.maxInt(i32)) got else null;
    }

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
    /// Some of the corners at the place of vertex `v`.
    fn near(s: *const Values, v: u32) []const u32 {
        const all = s.around(s.m.place[v]);
        return all[0..@min(all.len, probes)];
    }
};

fn positions(c: anytype, t: *Tables, s: *Values) void {
    const m = s.m;
    @memset(s.found, none);
    var any = false;
    for (&s.planes, s.image) |*x, image| {
        @memset(image[0..m.places], none);
        const has = c.raw(1, @intFromBool(x.* != null)) == 1;
        x.* = if (has) std.math.clamp(nib.num(c, &t.planes, 0, x.* orelse 0), -65536, 65536) else null;
        any = any or has;
    }
    var hit: u1 = 0;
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
        if (any) if (s.likeness(p, guess)) |x| {
            hit = c.bit(&t.image[if (x.sure) hit else 2][@intFromBool(x.sure)], @intFromBool(@reduce(.Max, @abs(real -% x.at)) <= 2));
            if (hit == 1) {
                kind = 3;
                guess = x.at;
                miss = 0;
                if (s.image[x.axis][x.place] == none) {
                    s.image[x.axis][p] = x.place;
                    s.image[x.axis][x.place] = p;
                }
                if (c.bit(&t.exact, @intFromBool(@reduce(.And, real == x.at))) == 1) {
                    s.at[p] = std.math.clamp(x.at, @as(Vec, @splat(-32768)), @as(Vec, @splat(32767)));
                    s.miss[p] = s.miss[x.place];
                    s.enter(p);
                    continue;
                }
            }
        };
        var got: Vec = undefined;
        var bits: u32 = 0;
        inline for (0..3) |x| {
            const e = nib.num(c, &t.position[kind][x], if (x == 0) miss / 2 else (miss + bits) / 4, real[x] -% guess[x]);
            got[x] = std.math.clamp(guess[x] +% e, -32768, 32767);
            bits = @max(bits, nib.bitsOf(e));
        }
        s.at[p] = got;
        s.miss[p] = @intCast(bits);
        if (any) s.enter(p);
    }
}

/// Whether vertex `v` has the value of an earlier vertex at its place. Gives the first vertex with that value.
fn twinOf(c: anytype, t: *[8]Bit, s: *Values, v: u32, same: anytype) u32 {
    var w = s.m.twin[v];
    var i: usize = 0;
    for (0..probes) |_| {
        if (w == none or i == 8) break;
        defer w = s.m.twin[w];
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

const Wide = @Vector(3, i64);

fn add(sum: *[3]i64, n: Wide) void {
    for (sum, @as([3]i64, n)) |*f, y| f.* +%= y;
}

/// The angle with this cosine. Both in 1/16384.
fn angle(cos: i64) i64 {
    const x: i64 = @intCast(@min(@abs(cos), 1 << 14));
    // Hastings' polynomial for the arc cosine, with an error below 0.0001.
    const poly = 25735 + ((-3475 + ((1217 - (307 * x >> 14)) * x >> 14)) * x >> 14);
    const a = @as(i64, @intCast(nib.root(@intCast(((1 << 14) - x) << 14)))) * poly >> 14;
    return if (cos < 0) 51472 - a else a;
}

fn normals(c: anytype, t: *Tables, s: *Values, bits: u5) void {
    const m = s.m;
    const one = (@as(i32, 1) << (bits - 1)) - 1;
    for (0..m.vertices) |i| s.lead[i] = twinOf(c, &t.twin[0], s, @intCast(i), SameNormal{});
    @memset(s.faces[0..m.vertices], .{ 0, 0, 0 });
    s.by_angle = c.raw(1, @intFromBool(s.by_angle)) == 1;
    var k: usize = 0;
    while (k < m.tri.len) : (k += 3) {
        const v = m.tri[k..][0..3];
        const at = [3]Vec{ s.at[m.place[v[0]]], s.at[m.place[v[1]]], s.at[m.place[v[2]]] };
        const u: Wide = at[1] - at[0];
        const w: Wide = at[2] - at[0];
        var n: Wide = .{ u[1] * w[2] - u[2] * w[1], u[2] * w[0] - u[0] * w[2], u[0] * w[1] - u[1] * w[0] };
        if (!s.by_angle) {
            for (v) |x| add(&s.faces[s.lead[x]], n);
            continue;
        }
        // The normal with the length 1 in 1/16384, times the angle of the corner.
        const big: u64 = @reduce(.Max, @abs(n));
        if (big == 0) continue;
        n = n >> @splat(@intCast((64 - @as(u32, @clz(big))) -| 30));
        const size: i64 = @intCast(nib.root(@intCast(@reduce(.Add, n * n))));
        n = @divTrunc(n * @as(Wide, @splat(1 << 14)), @as(Wide, @splat(size)));
        const edges = [3]Wide{ u, at[2] - at[1], -w };
        var sizes: [3]i64 = undefined;
        for (&sizes, edges) |*l, e| l.* = @intCast(nib.root(@as(u64, @intCast(@reduce(.Add, e * e))) << 12));
        for (0..3) |i| {
            const j = (i + 2) % 3;
            const cos = @divTrunc(-@reduce(.Add, edges[i] * edges[j]) << 26, sizes[i] * sizes[j] + 1);
            add(&s.faces[s.lead[v[i]]], n * @as(Wide, @splat(angle(cos))));
        }
    }
    var miss: u32 = 2;
    var took: u1 = 0;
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
        if (imageOf(s, @intCast(i), 0, g, one)) |x| {
            took = c.bit(&t.taken[0][took], @intFromBool(p.normal[0] == x[0] and p.normal[1] == x[1]));
            if (took == 1) {
                p.normal = .{ @intCast(x[0]), @intCast(x[1]) };
                continue;
            }
        }
        var r: [2]i32 = .{ p.normal[0], p.normal[1] };
        // The coder sees the half of the sphere around the guess, where the numbers have no jump.
        const low = f[2] < 0;
        if (low) r = fold(r[0], r[1], one);
        var e: [2]i32 = .{ wrap(r[0] -% g[0], one), wrap(r[1] -% g[1], one) };
        // One step of one number off the guess: the difference is below 0.4 degrees with 10 bits, and nobody sees it.
        if (@abs(e[0]) +| @abs(e[1]) <= 1) e = .{ 0, 0 };
        for (0..2) |x| {
            e[x] = nib.num(c, &t.normal[x], if (x == 0) miss else (miss + nib.bitsOf(e[0]) + 1) / 2, e[x]);
            r[x] = std.math.clamp(wrap(g[x] +% @rem(e[x], 2 * one + 1), one), -one, one);
        }
        miss = (miss + nib.bitsOf(e[0]) + nib.bitsOf(e[1]) + 1) / 3;
        if (low) r = fold(r[0], r[1], one);
        p.normal = .{ @intCast(r[0]), @intCast(r[1]) };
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
    const h: i64 = @intCast(nib.root(@intCast(nx * nx + ny * ny + nz * nz)));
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

/// The normal (`what` 0) or the texture coordinates (1) of an earlier vertex at the mirror image of
/// the place of `v`: of several the one nearest to `guess`.
fn imageOf(s: *const Values, v: u32, what: u1, guess: [2]i32, one: i32) ?[2]i32 {
    const m = s.m;
    var best: u32 = std.math.maxInt(u32);
    var got: ?[2]i32 = null;
    for (0..3) |axis| {
        if (s.planes[axis] == null) continue;
        const p = s.image[axis][m.place[v]];
        if (p == none) continue;
        var w = m.newest[p];
        var i: usize = 0;
        while (w != none and i < 16) : (w = m.twin[w]) {
            i += 1;
            if (w >= v or s.lead[w] != w) continue;
            var x: [2]i32 = undefined;
            if (what == 0) {
                x = .{ s.points[w].normal[0], s.points[w].normal[1] };
                if (axis < 2) x[axis] = -x[axis] else x = fold(x[0], x[1], one);
            } else x = .{ s.points[w].uv[0], s.points[w].uv[1] };
            const far = @abs(x[0] -% guess[0]) +| @abs(x[1] -% guess[1]);
            if (far < best) {
                best = far;
                got = x;
            }
        }
    }
    return got;
}

fn textures(c: anytype, t: *Tables, s: *Values, model: *const Model, similar: bool) void {
    const m = s.m;
    const most = [2]i32{ (@as(i32, 1) << model.u_bits) - 1, (@as(i32, 1) << model.v_bits) - 1 };
    for (0..m.vertices) |i| s.lead[i] = none;
    var side: u32 = 0;
    var misses: [3]u32 = .{ 3, 3, 6 };
    var took: u1 = 0;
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
        for (s.near(v)) |k| {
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
        if (imageOf(s, v, 1, guess, 0)) |x| {
            took = c.bit(&t.taken[1][took], @intFromBool(p.uv[0] == x[0] and p.uv[1] == x[1]));
            if (took == 1) {
                p.uv = .{ @intCast(x[0]), @intCast(x[1]) };
                continue;
            }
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
    for (s.near(v)) |k| {
        if (m.tri[next(k)] < v) return m.tri[next(k)];
        if (m.tri[prev(k)] < v) return m.tri[prev(k)];
    }
    return v - 1;
}

fn colours(c: anytype, t: *Tables, s: *Values) void {
    var same: [2]u32 = .{ 1, 1 };
    for (0..s.m.vertices) |i| {
        const p = &s.points[i];
        const q: Point = if (i > 0) s.points[neighbour(s, @intCast(i))] else .{};
        if (c.bit(&t.slot_same, @intFromBool(p.slot == q.slot)) == 1) p.slot = q.slot else {
            p.slot = @truncate(@as(u32, @bitCast(q.slot +% nib.num(c, &t.slot, 0, @as(i32, p.slot) - q.slot))));
        }
        for (&p.tints, q.tints, &same, &t.tint_same, &t.tint) |*new, old, *was, *bits, *n| {
            was.* = c.bit(&bits[was.*], @intFromBool(new.* == old));
            var got = old;
            if (was.* == 0) for (0..4) |x| {
                const shift: u5 = @intCast(8 * x);
                const e = nib.num(c, n, @intCast(x), @as(i32, @intCast(new.* >> shift & 255)) - @as(i32, @intCast(old >> shift & 255)));
                got = got & ~(@as(u32, 255) << shift) | ((old >> shift) +% @as(u32, @bitCast(e)) & 255) << shift;
            };
            new.* = got;
        }
    }
}

fn skins(c: anytype, t: *Tables, s: *Values) void {
    const m = s.m;
    var same: u32 = 1;
    // The joint on the other side for each joint, as far as the vertices have shown it.
    var other: [3][256]u8 = undefined;
    for (&other) |*list| for (list, 0..) |*x, j| {
        x.* = @intCast(j);
    };
    var took: u1 = 0;
    for (0..m.vertices) |i| {
        const v: u32 = @intCast(i);
        const p = &s.points[v];
        if (m.twin[v] != none) {
            const q = &s.points[m.twin[v]];
            if (c.bit(&t.twin[2][0], @intFromBool(p.sameSkin(q))) == 1) {
                p.joints = q.joints;
                p.weights = q.weights;
                continue;
            }
        }
        const image: ?struct { usize, u32 } = for (0..3) |axis| {
            if (s.planes[axis] == null) continue;
            const q = s.image[axis][m.place[v]];
            if (q == none) continue;
            var w = m.newest[q];
            for (0..16) |_| {
                if (w == none or w < v) break;
                w = m.twin[w];
            }
            if (w != none and w < v) break .{ axis, w };
        } else null;
        if (image) |x| {
            var q = s.points[x[1]];
            for (&q.joints, q.weights) |*j, w| {
                if (w > 0) j.* = other[x[0]][j.*];
            }
            q.sortSkin();
            took = c.bit(&t.taken[2][took], @intFromBool(p.sameSkin(&q)));
            if (took == 1) {
                p.joints = q.joints;
                p.weights = q.weights;
                continue;
            }
        }
        defer if (image) |x| {
            const q = &s.points[x[1]];
            if (@as(u32, @bitCast(q.weights)) == @as(u32, @bitCast(p.weights))) for (q.joints, p.joints, p.weights) |j, k, w| {
                if (w > 0) other[x[0]][j] = k;
            };
        };
        // The two nearest vertices, and the joints of both.
        const a = if (v > 0) neighbour(s, v) else 0;
        var b = a;
        for (s.near(v)) |k| for ([2]u32{ m.tri[next(k)], m.tri[prev(k)] }) |x| {
            if (x < v and m.place[x] != m.place[a]) b = x;
        };
        const qa: Point = if (v > 0) s.points[a] else .{ .weights = .{ 255, 0, 0, 0 } };
        const qb: Point = if (v > 0) s.points[b] else qa;
        same = c.bit(&t.skin_same[same], @intFromBool(p.sameSkin(&qa)));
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

// ---- the slices ----
//
// The slice with the vertices has the slice with the skinned vertices inside, and that one the slice with
// the indices. Each goes to the end of the bytes:
//
//     head, 0, length of the values, length of the next head and values, values
//     head, 1, length of the values, 0, values
//     head, 2, models, the pool of each model, then for both pools: counts, length of the links, links
//
// So the triangles, which all three need, are there once.

pub const version = 2;
const kind_mesh = 4;
/// What a slice gives: the first byte of its body.
const Part = enum(u8) { vertices, skinned, indices };

const most_models = 1 << 16;
/// Triangles for each vertex of a model, at most, so that the memory follows from the size of the vertices.
const most_triangles = 16;

/// The counts of a model in the stream of the triangles.
const Counts = struct { vertices: u32, indices: u32, triangles: u32, ordered: bool };

fn countsOf(c: anytype, n: *Num, x: Counts) error{Damaged}!Counts {
    const v = nib.num(c, n, 5, @intCast(x.vertices));
    const spare = nib.num(c, n, 0, @intCast(x.indices - 3 * x.triangles));
    const t = nib.num(c, n, 5, @intCast(x.triangles));
    const ordered = c.raw(1, @intFromBool(x.ordered)) == 1;
    if (v < 0 or t < 0 or spare < 0 or v > 1 << 26 or t > 1 << 26) return error.Damaged;
    if (t > @as(i64, v) * most_triangles) return error.Damaged;
    const all = 3 * @as(i64, t) + spare;
    if (all > 1 << 28) return error.Damaged;
    return .{ .vertices = @intCast(v), .indices = @intCast(all), .triangles = @intCast(t), .ordered = ordered };
}

fn looksOf(c: anytype, n: *Num, x: Model) Model {
    var m = x;
    m.grid = @intCast(c.raw(4, x.grid));
    m.normal_bits = @intCast(std.math.clamp(c.raw(5, x.normal_bits), 2, 15));
    m.u_bits = @intCast(std.math.clamp(c.raw(5, x.u_bits), 1, 16));
    m.v_bits = @intCast(std.math.clamp(c.raw(5, x.v_bits), 1, 16));
    m.aspect = @intCast(std.math.clamp(nib.num(c, n, 5, @intCast(x.aspect)), 1, 65535));
    return m;
}

fn foundLen(vertices: usize) usize {
    return std.math.ceilPowerOfTwoAssert(usize, vertices + vertices / 4 + 16);
}

const Work = struct {
    mesh: Mesh,
    values: Values,

    /// The bytes for `Work` of a model.
    fn need(triangles: usize, vertices: usize) usize {
        const corner = 3 * triangles * 4;
        return 2 * @sizeOf(Links) + @sizeOf(Tables) + 5 * corner + 4 * (triangles + 2) + 5 * 4 * (vertices + 1) + vertices * (1 + @sizeOf(Vec) + 1 + 24 + 4 + @sizeOf(Point)) + 3 * 4 * vertices + 4 * foundLen(vertices) + 32 * 16;
    }
    fn init(w: *Work, room: *nib.Room, triangles: usize, vertices: usize) void {
        const k = 3 * triangles;
        w.mesh = .{
            .tri = room.take(u32, k),
            .across = room.take(u32, k),
            .ring_next = room.take(u32, k),
            .ring_prev = room.take(u32, k),
            .stack = room.take(u32, triangles + 2),
            .place = room.take(u32, vertices),
            .twin = room.take(u32, vertices),
            .newest = room.take(u32, vertices),
            .edge_at = room.take(u32, vertices),
            .degree = room.take(u8, vertices),
        };
        w.values = .{
            .m = &w.mesh,
            .first = room.take(u32, vertices + 1),
            .corners = room.take(u32, k),
            .at = room.take(Vec, vertices),
            .miss = room.take(u8, vertices),
            .faces = room.take([3]i64, vertices),
            .lead = room.take(u32, vertices),
            .points = room.take(Point, vertices),
            .image = .{ room.take(u32, vertices), room.take(u32, vertices), room.take(u32, vertices) },
            .found = room.take(u32, foundLen(vertices)),
            .planes = @splat(null),
            .by_angle = false,
        };
    }
};

/// The models with a skin, or those without one.
const Pool = struct {
    /// Of the largest model.
    triangles: u32 = 0,
    vertices: u32 = 0,
    links: []const u8 = &.{},
};

const Body = struct {
    part: Part,
    /// The values of the vertices, empty for the indices.
    values: []const u8,
    models: u32,
    /// A bit for each model: whether it has a skin.
    skins: []const u8,
    pools: [2]Pool,

    fn read(in: []const u8) error{Damaged}!Body {
        if (in.len == 0 or in[0] > 2) return error.Damaged;
        var b: Body = .{ .part = @fromBackingInt(in[0]), .values = &.{}, .models = 0, .skins = &.{}, .pools = .{ .{}, .{} } };
        var at: usize = 1;
        if (b.part != .indices) {
            const len = try nib.readVar(in, &at);
            const skip = try nib.readVar(in, &at);
            // The head of the slice with the indices.
            const head = 3;
            if (@as(u64, len) + skip + head > in.len - at) return error.Damaged;
            b.values = in[at..][0..len];
            at += @as(usize, len) + skip + head;
        }
        b.models = try nib.readVar(in, &at);
        if (b.models > most_models or (b.models + 7) / 8 > in.len - at) return error.Damaged;
        b.skins = in[at..][0 .. (b.models + 7) / 8];
        at += b.skins.len;
        for (&b.pools) |*p| {
            p.triangles = try nib.readVar(in, &at);
            p.vertices = try nib.readVar(in, &at);
            const len = try nib.readVar(in, &at);
            if (p.vertices > 1 << 26 or p.triangles > p.vertices * @as(u64, most_triangles) or len > in.len - at) return error.Damaged;
            p.links = in[at..][0..len];
            at += len;
        }
        if (at != in.len) return error.Damaged;
        return b;
    }
    fn has(b: *const Body, pool: usize) bool {
        return b.part == .indices or pool == @backingInt(b.part);
    }
    fn stride(b: *const Body) usize {
        return if (b.part == .skinned) 28 else 20;
    }
    /// The vertices of a model that need room.
    fn room(b: *const Body, triangles: u32, vertices: u32) u32 {
        return if (b.part == .indices) @min(vertices, 3 * triangles) else vertices;
    }
    fn need(b: *const Body) usize {
        var most: usize = 0;
        for (b.pools, 0..) |p, i| if (b.has(i)) {
            most = @max(most, Work.need(p.triangles, b.room(p.triangles, p.vertices)));
        };
        return most;
    }
};

/// The scratch memory for a body.
pub fn scratch(in: []const u8, size: usize) error{Damaged}!usize {
    const b = try Body.read(in);
    for (b.pools, 0..) |p, i| if (b.has(i)) {
        if (if (b.part == .indices) p.triangles > size / 12 else p.vertices > size / b.stride()) return error.Damaged;
    };
    return b.need();
}

pub fn decode(memory: []align(16) u8, in: []const u8, out: []u8) error{Damaged}!void {
    const b = try Body.read(in);
    if (memory.len < b.need()) return error.Damaged;
    var room: nib.Room = .{ .bytes = memory };
    const links = room.take(Links, 2);
    const tables = &room.take(Tables, 1)[0];
    for (links) |*l| nib.reset(l);
    nib.reset(tables);
    const start = room.at;
    var lr: [2]nib.Reader = .{ .init(b.pools[0].links), .init(b.pools[1].links) };
    var vr: nib.Reader = .init(b.values);
    var at: usize = 0;
    for (0..b.models) |i| {
        const pool: usize = b.skins[i / 8] >> @intCast(i % 8) & 1;
        if (!b.has(pool)) continue;
        const n = try countsOf(&lr[pool], &links[pool].start, .{ .vertices = 0, .indices = 0, .triangles = 0, .ordered = false });
        if (n.vertices > b.pools[pool].vertices or n.triangles > b.pools[pool].triangles) return error.Damaged;
        const used = b.room(n.triangles, n.vertices);
        room.at = start;
        var work: Work = undefined;
        work.init(&room, n.triangles, used);
        const m = &work.mesh;
        var walk: Walk(nib.Reader) = .{ .c = &lr[pool], .l = &links[pool], .m = m, .g = {}, .max_vertices = used };
        if (n.ordered) try walk.ordered() else try walk.surface();
        if (b.part == .indices) {
            if ((out.len - at) / 4 < n.indices) return error.Damaged;
            for (m.tri, 0..) |v, k| std.mem.writeInt(u32, out[at + 4 * k ..][0..4], v, .little);
            @memset(out[at + 4 * m.tri.len .. at + 4 * @as(usize, n.indices)], 0);
            at += 4 * @as(usize, n.indices);
        } else {
            if ((out.len - at) / b.stride() < n.vertices) return error.Damaged;
            const rows = out[at..][0 .. n.vertices * b.stride()];
            for (work.values.points[0..m.vertices]) |*p| p.* = .{};
            _ = code(&vr, tables, &work.values, .{ .vertices = 0, .indices = 0, .skinned = b.part == .skinned }, false, rows);
            at += rows.len;
        }
    }
    if (at != out.len or (b.part != .indices and !vr.atEnd())) return error.Damaged;
    for (&lr, 0..) |*r, i| if (b.has(i) and b.pools[i].links.len > 0 and !r.atEnd()) return error.Damaged;
}

/// The values of a model. With `out`, they also go into the rows of the pack.
fn code(c: anytype, t: *Tables, s: *Values, model_in: Model, similar_in: bool, out: ?[]u8) Model {
    const model = looksOf(c, &t.slot, model_in);
    const similar = c.raw(1, @intFromBool(similar_in)) == 1;
    s.sort();
    positions(c, t, s);
    colours(c, t, s);
    textures(c, t, s, &model, similar);
    normals(c, t, s, model.normal_bits);
    if (model.skinned) skins(c, t, s);
    if (out) |bytes| write(s, &model, bytes);
    return model;
}

fn write(s: *const Values, model: *const Model, out: []u8) void {
    const stride: usize = if (model.skinned) 28 else 20;
    const one = (@as(i32, 1) << (model.normal_bits - 1)) - 1;
    const wide = [2]u32{ (@as(u32, 1) << model.u_bits) - 1, (@as(u32, 1) << model.v_bits) - 1 };
    const used = s.m.vertices * stride;
    for (s.points[0..s.m.vertices], s.m.place[0..s.m.vertices], 0..) |*p, place, i| {
        const row = out[i * stride ..][0..stride];
        inline for (0..3) |x| std.mem.writeInt(i16, row[2 * x ..][0..2], wide16(s.at[place][x], model.grid), .little);
        var normal: [2]i32 = undefined;
        for (0..2) |x| {
            normal[x] = @divFloor(p.normal[x] * @as(i32, 2 * row_parts.one) + one, 2 * one);
            std.mem.writeInt(u16, row[8 + 2 * x ..][0..2], @intCast((p.uv[x] * @as(u32, 65535) + wide[x] / 2) / wide[x]), .little);
        }
        std.mem.writeInt(u32, row[12..16], p.tints[0], .little);
        row_parts.put(row, .{ .normal = normal, .slot = p.slot, .more = @truncate(p.tints[1]) });
        if (model.skinned) {
            row[20..24].* = p.joints;
            row[24..28].* = p.weights;
        }
    }
    @memset(out[used..], 0);
}
fn wide16(x: i32, grid: u4) i16 {
    return @intCast(std.math.clamp(@as(i64, x) << grid, -32767, 32767));
}

// ---- the encoder ----

pub const Range = struct { at: usize = 0, len: usize = 0 };
/// The bytes of all three slices, which overlap. A part without content has the length 0.
pub const Slices = struct { bytes: []u8, vertices: Range, skinned: Range, indices: Range };

fn get(comptime T: type, b: []const u8, at: usize) T {
    return std.mem.readInt(T, b[at..][0..@sizeOf(T)], .little);
}

/// A row of the pack in the steps of the model.
fn pointOf(row: []const u8, model: *const Model) struct { [3]i16, Point } {
    const one = (@as(i32, 1) << (model.normal_bits - 1)) - 1;
    var at: [3]i16 = undefined;
    const most = @as(i32, 32767) >> model.grid;
    // The same rounding on both sides of 0, so that both halves of a figure stay equal.
    for (&at, 0..) |*x, i| {
        const v: i32 = get(i16, row, 2 * i);
        const size: i32 = @intCast(@min((@abs(v) + (@as(u32, 1) << model.grid >> 1)) >> model.grid, @as(u32, @intCast(most))));
        x.* = @intCast(if (v < 0) -size else size);
    }
    const own = row_parts.get(row);
    var p: Point = .{ .slot = own.slot, .tints = .{ get(u32, row, 12), own.more } };
    for (0..2) |x| {
        const v = own.normal[x] * one * 2;
        p.normal[x] = @intCast(@divTrunc(if (v < 0) v - row_parts.one else v + row_parts.one, 2 * row_parts.one));
        const wide = (@as(u32, 1) << (if (x == 0) model.u_bits else model.v_bits)) - 1;
        p.uv[x] = @intCast((get(u16, row, 8 + 2 * x) * @as(u64, wide) * 2 + 65535) / 131070);
    }
    if (model.skinned) {
        p.joints = row[20..24].*;
        p.weights = row[24..28].*;
        p.sortSkin();
    }
    return .{ at, p };
}

/// The planes that mirror at least a quarter of the places onto others.
fn symmetry(at: []const Vec, places: *const std.AutoHashMap([3]i16, u32)) [3]?i32 {
    var got: [3]?i32 = @splat(null);
    if (at.len < 8) return got;
    var low = at[0];
    var high = at[0];
    for (at) |p| {
        low = @min(low, p);
        high = @max(high, p);
    }
    inline for (0..3) |axis| {
        var most: usize = at.len / 4;
        for ([_]i32{ 0, low[axis] + high[axis], low[axis] + high[axis] - 1, low[axis] + high[axis] + 1 }) |sum| {
            var n: usize = 0;
            for (at) |p| {
                var q = p;
                q[axis] = sum - p[axis];
                if (q[axis] == p[axis] or @abs(q[axis]) > 32767) continue;
                n += @intFromBool(places.contains(.{ @intCast(q[0]), @intCast(q[1]), @intCast(q[2]) }));
            }
            if (n > most) {
                most = n;
                got[axis] = sum;
            }
        }
    }
    return got;
}

/// `Unfit`: the models do not divide the blocks, or have indices or weights that this coder does not
/// take. Pack the blocks as bytes then.
pub fn encode(gpa: Allocator, vertices: []const u8, skinned: []const u8, indices: []const u8, models: []const Model) (Allocator.Error || error{Unfit})!Slices {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const links = try arena.create([2]Links);
    for (links) |*l| nib.reset(l);
    const tables: [2]*Tables = .{ try arena.create(Tables), try arena.create(Tables) };
    for (tables) |t| nib.reset(t);
    var lw: [2]nib.Writer = .{ .{ .gpa = arena }, .{ .gpa = arena } };
    var vw: [2]nib.Writer = .{ .{ .gpa = arena }, .{ .gpa = arena } };
    var index_at: usize = 0;
    var vertex_at: [2]usize = .{ 0, 0 };
    var most: [2]Pool = .{ .{}, .{} };
    if (models.len > most_models) return error.Unfit;
    const skinned_bits = try arena.alloc(u8, (models.len + 7) / 8);
    @memset(skinned_bits, 0);
    for (models, 0..) |*model, number| {
        const pool: usize = @intFromBool(model.skinned);
        skinned_bits[number / 8] |= @as(u8, @intFromBool(model.skinned)) << @intCast(number % 8);
        const stride: usize = if (model.skinned) 28 else 20;
        const rows = if (model.skinned) skinned else vertices;
        if (indices.len - index_at < 4 * @as(usize, model.indices) or model.indices % 3 != 0) return error.Unfit;
        if (rows.len - vertex_at[pool] < stride * @as(usize, model.vertices)) return error.Unfit;
        const own = rows[vertex_at[pool]..][0 .. stride * @as(usize, model.vertices)];
        const list = indices[index_at..][0 .. 4 * @as(usize, model.indices)];
        index_at += list.len;
        vertex_at[pool] += own.len;

        // Equal vertices become one, and vertices at one place get the number of that place.
        const n = model.vertices;
        const same = try arena.alloc(u32, n);
        const spot = try arena.alloc(u32, n);
        const points = try arena.alloc(Point, n);
        const ats = try arena.alloc([3]i16, n);
        var places: std.AutoHashMap([3]i16, u32) = .init(arena);
        var wholes: std.AutoHashMap(struct { [3]i16, Point }, u32) = .init(arena);
        for (0..n) |i| {
            const at, const p = pointOf(own[i * stride ..][0..stride], model);
            if (model.skinned and @as(u32, p.weights[0]) + p.weights[1] + p.weights[2] + p.weights[3] != 255) return error.Unfit;
            points[i] = p;
            ats[i] = at;
            spot[i] = (try places.getOrPutValue(at, @intCast(i))).value_ptr.*;
            same[i] = (try wholes.getOrPutValue(.{ at, p }, @intCast(i))).value_ptr.*;
        }
        var tri: std.ArrayList(u32) = try .initCapacity(arena, model.indices);
        for (0..model.indices / 3) |k| {
            var t: [3]u32 = undefined;
            for (&t, 0..) |*x, i| {
                const v = get(u32, list, 12 * k + 4 * i);
                if (v >= n) return error.Unfit;
                x.* = same[v];
            }
            // A triangle without an area draws nothing. With an order, others count on its place.
            if (!model.ordered and (spot[t[0]] == spot[t[1]] or spot[t[1]] == spot[t[2]] or spot[t[2]] == spot[t[0]])) continue;
            tri.appendSliceAssumeCapacity(&t);
        }
        const count: u32 = @intCast(tri.items.len / 3);
        if (count > @as(u64, n) * most_triangles) return error.Unfit;
        most[pool].triangles = @max(most[pool].triangles, count);
        most[pool].vertices = @max(most[pool].vertices, n);
        _ = countsOf(&lw[pool], &links[pool].start, .{ .vertices = n, .indices = model.indices, .triangles = count, .ordered = model.ordered }) catch return error.Unfit;

        var room: nib.Room = .{ .bytes = try arena.alignedAlloc(u8, .@"16", Work.need(count, n)) };
        var work: Work = undefined;
        work.init(&room, count, n);
        var guide: Guide = .{
            .tri = tri.items,
            .spot = spot,
            .first = try arena.alloc(u32, std.math.ceilPowerOfTwoAssert(usize, @max(16, 3 * count))),
            .later = try arena.alloc(u32, 3 * count),
            .vertex = try arena.alloc(u32, n),
            .place = try arena.alloc(u32, n),
            .source = try arena.alloc(u32, n),
            .done = try arena.alloc(bool, count),
        };
        @memset(guide.first, none);
        @memset(guide.vertex, none);
        @memset(guide.place, none);
        @memset(guide.done, false);
        var k = 3 * count;
        while (k > 0) {
            k -= 1;
            const h = &guide.first[guide.bucket(spot[tri.items[next(k)]], spot[tri.items[prev(k)]])];
            guide.later[k] = h.*;
            h.* = k;
        }
        var walk: Walk(nib.Writer) = .{ .c = &lw[pool], .l = &links[pool], .m = &work.mesh, .g = &guide, .max_vertices = n };
        (if (model.ordered) walk.ordered() else walk.surface()) catch unreachable;

        const s = &work.values;
        for (0..work.mesh.vertices) |i| {
            const at = ats[guide.source[i]];
            s.at[work.mesh.place[i]] = .{ at[0], at[1], at[2] };
        }
        s.planes = symmetry(s.at[0..work.mesh.places], &places);
        var least: u64 = std.math.maxInt(u64);
        var best: usize = 0;
        for (0..4) |i| {
            const trial = try arena.create(Tables);
            defer arena.destroy(trial);
            trial.* = tables[pool].*;
            var p: nib.Price = .{};
            s.by_angle = i & 2 != 0;
            for (s.points[0..work.mesh.vertices], guide.source[0..work.mesh.vertices]) |*x, from| x.* = points[from];
            _ = code(&p, trial, s, model.*, i & 1 != 0, null);
            if (p.sum < least) {
                least = p.sum;
                best = i;
            }
        }
        s.by_angle = best & 2 != 0;
        // A run changes the normals that lie close to their guess.
        for (s.points[0..work.mesh.vertices], guide.source[0..work.mesh.vertices]) |*x, from| x.* = points[from];
        _ = code(&vw[pool], tables[pool], s, model.*, best & 1 != 0, null);
    }
    if (index_at != indices.len or vertex_at[0] != vertices.len or vertex_at[1] != skinned.len) return error.Unfit;

    var tail: std.ArrayList(u8) = .empty;
    try tail.appendSlice(arena, &.{ kind_mesh, version, @backingInt(Part.indices) });
    try nib.putVar(arena, &tail, models.len);
    try tail.appendSlice(arena, skinned_bits);
    for (&lw, most) |*w, p| {
        const stream = if (w.parts.items.len > 0) try w.finish() else "";
        try nib.putVar(arena, &tail, p.triangles);
        try nib.putVar(arena, &tail, p.vertices);
        try nib.putVar(arena, &tail, stream.len);
        try tail.appendSlice(arena, stream);
    }
    var heads: [2][]const u8 = .{ "", "" };
    var skip: usize = 0;
    for ([2]usize{ 1, 0 }) |pool| {
        if (vertex_at[pool] == 0) continue;
        const stream = try vw[pool].finish();
        var head: std.ArrayList(u8) = .empty;
        try head.appendSlice(arena, &.{ kind_mesh, version, @intCast(pool) });
        try nib.putVar(arena, &head, stream.len);
        try nib.putVar(arena, &head, skip);
        try head.appendSlice(arena, stream);
        heads[pool] = head.items;
        skip = head.items.len;
    }
    const bytes = try std.mem.concat(gpa, u8, &.{ heads[0], heads[1], tail.items });
    const at1 = heads[0].len;
    const at2 = at1 + heads[1].len;
    return .{
        .bytes = bytes,
        .vertices = if (at1 > 0) .{ .at = 0, .len = bytes.len } else .{},
        .skinned = if (at2 > at1) .{ .at = at1, .len = bytes.len - at1 } else .{},
        .indices = .{ .at = at2, .len = bytes.len - at2 },
    };
}
