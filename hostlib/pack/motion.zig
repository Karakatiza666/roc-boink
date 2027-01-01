//! The keys of the clips of a pack, 16 bytes for each joint of each pose (the README of `anim`).
//!
//! A track (the turns or the places of one joint in one clip) is coded from coarse to fine: some
//! poses with a wide gap first, then the poses in the middle of the gaps, each predicted by the
//! cubic curve through its neighbours. What is left is rounded to steps, so a pose that lies close enough
//! to the curve costs almost nothing. A clip that loops is a closed curve, without a jump at its end.
//!
//! The encoder measures the error at the skin: the points of each joint in the space of the model, in
//! each pose. It takes the widest steps that keep all of them below the bound.
const std = @import("std");
const nib = @import("nibble.zig");
const Bit = nib.Bit;
const Sym = nib.Sym;
const Num = nib.Num;
const Allocator = std.mem.Allocator;

pub const version = 1;

/// Turns and places are in 1/2^20.
const one = 1 << 20;
/// The gap between the first poses.
const widest = 32;

const Tables = struct {
    /// Which of the three numbers have a rest, by the kind of the track, the gap and the neighbours.
    mask: [2][6][4]Sym,
    rest: [2][6]Num,
    first: [2][3]Num,
    moves: [2]Bit,
    same: [2]Bit,
    step: [2]Num,
    scale: Num,
    head: Num,
};

/// What the decoder knows of a joint from the clips before.
const Joint = struct {
    turn: [4]i32,
    place: [3]i32,
    scale: i32,
};

fn log2(n: u32) u5 {
    return @intCast(31 - @clz(n));
}

/// The rest of a pose after `guess`. `miss` gets its size, for the neighbours to come.
fn pose(c: anytype, t: *Tables, kind: usize, step: i32, level: usize, ctx: usize, real: ?*const [3][]const i32, got: *const [3][]i32, miss: []u8, i: usize, guess: [3]i32) void {
    var r: [3]i32 = @splat(0);
    if (real) |x| for (&r, x, guess) |*y, v, g| {
        y.* = rounded(v[i] - g, step);
    };
    var mask: u4 = 0;
    for (r, 0..) |x, k| mask |= @as(u4, @intFromBool(x != 0)) << @intCast(k);
    mask = c.sym(&t.mask[kind][level][@min(ctx, 3)], mask);
    var most: u32 = 0;
    for (0..3) |x| {
        if (mask >> @intCast(x) & 1 == 1) {
            // Not 0, so the sizes from 1 on go one lower.
            const v = nib.num(c, &t.rest[kind][level], @intCast(@max(ctx, most)), if (r[x] > 0) r[x] - 1 else r[x]);
            r[x] = if (v >= 0) v +| 1 else v;
            most = @max(most, nib.bitsOf(r[x]));
        } else r[x] = 0;
        got[x][i] = std.math.clamp(guess[x] +| (r[x] *| step), -4 * one, 4 * one);
    }
    miss[i] = @intCast(most);
}

/// Three curves over `n` poses. `real` has the values for a writer. The result goes to `got`.
fn track(c: anytype, t: *Tables, kind: usize, step: i32, loops: bool, real: ?*const [3][]const i32, got: *const [3][]i32, miss: []u8) void {
    const n = got[0].len;
    miss[0] = 1;
    // The first pose is known.
    var gap: usize = widest;
    while (gap > 1 and gap >= n) gap /= 2;
    if (gap == 0) return;
    var i = gap;
    while (i < n) : (i += gap) {
        pose(c, t, kind, step, 5, miss[i - gap], real, got, miss, i, .{ got[0][i - gap], got[1][i - gap], got[2][i - gap] });
    }
    // The last pose of a clip without a loop ends the last gap.
    if (!loops and (n - 1) % gap != 0) {
        const p = (n - 1) / gap * gap;
        pose(c, t, kind, step, 5, miss[p], real, got, miss, n - 1, .{ got[0][p], got[1][p], got[2][p] });
    }
    while (gap > 1) : (gap /= 2) {
        const half = gap / 2;
        i = half;
        while (i < n) : (i += gap) {
            if (!loops and i == n - 1) break;
            const a = i - half;
            // The right neighbour: a pose of this gap, or the end of the clip.
            const last = if (loops) n else n - 1;
            const b = @min(i + half, last);
            const bi = if (b == n) 0 else b;
            const regular = b == i + half;
            const before: ?usize = if (a >= gap) a - gap else if (loops and n % gap == 0) n - gap else null;
            const after: ?usize = if (b + gap <= last) (if (b + gap == n) 0 else b + gap) else if (loops and n % gap == 0) (b + gap) % n else null;
            var guess: [3]i32 = undefined;
            for (&guess, got) |*g, v| {
                const x: i64 = v[a];
                const y: i64 = v[bi];
                g.* = @intCast(if (!regular)
                    x + @divFloor((y - x) * @as(i64, @intCast(i - a)), @as(i64, @intCast(b - a)))
                else if (before != null and after != null)
                    (9 * (x + y) - v[before.?] - v[after.?] + 8) >> 4
                else if (before) |p|
                    (6 * x + 3 * y - v[p] + 4) >> 3
                else if (after) |p|
                    (3 * x + 6 * y - v[p] + 4) >> 3
                else
                    (x + y + 1) >> 1);
            }
            pose(c, t, kind, step, log2(@intCast(half)), (@as(u32, miss[a]) + miss[bi] + 1) / 2, real, got, miss, i, guess);
        }
    }
}

/// Up to this part of 16 of a step, a rest is 0.
const dead = 10;

/// `x / step` to the nearest whole number, or 0 for a small rest.
fn rounded(x: i32, step: i32) i32 {
    const size: i32 = @intCast(@abs(x));
    if (@as(i64, size) * 16 <= @as(i64, step) * dead) return 0;
    const n: i32 = @max(1, @divTrunc(size + @divTrunc(step, 2), step));
    return if (x < 0) -n else n;
}

fn turned(a: [4]i32, b: [4]i32) [4]i32 {
    // x, y, z, w
    const x = [4]i64{ a[0], a[1], a[2], a[3] };
    const y = [4]i64{ b[0], b[1], b[2], b[3] };
    const r = [4]i64{
        x[3] * y[0] + x[0] * y[3] + x[1] * y[2] - x[2] * y[1],
        x[3] * y[1] - x[0] * y[2] + x[1] * y[3] + x[2] * y[0],
        x[3] * y[2] + x[0] * y[1] - x[1] * y[0] + x[2] * y[3],
        x[3] * y[3] - x[0] * y[0] - x[1] * y[1] - x[2] * y[2],
    };
    var out: [4]i32 = undefined;
    for (&out, r) |*o, v| o.* = @intCast(std.math.clamp((v + one / 2) >> 20, -2 * one, 2 * one));
    return out;
}
fn opposite(a: [4]i32) [4]i32 {
    return .{ -a[0], -a[1], -a[2], a[3] };
}

/// The number that makes the length 1, for a turn whose three first numbers are known. It is not negative.
fn fourth(x: i64, y: i64, z: i64) i32 {
    const left = (1 << 40) - x * x - y * y - z * z;
    return if (left > 0) @intCast(nib.root(@intCast(left))) else 0;
}

fn unit(q: [4]i32) [4]i32 {
    var sum: u64 = 0;
    for (q) |x| sum += @intCast(@as(i64, x) * x);
    const size: i64 = @intCast(nib.root(sum));
    if (size == 0) return .{ 0, 0, 0, one };
    var out: [4]i32 = undefined;
    for (&out, q) |*o, x| o.* = @intCast(std.math.clamp(@divTrunc(@as(i64, x) * one, size), -one, one));
    return out;
}

/// A step from its number: four sizes for each power of two.
fn stepOf(e: i32) i32 {
    const k: u32 = @intCast(std.math.clamp(e, 0, 79));
    return @intCast((4 + (k & 3)) << @intCast(k >> 2));
}

/// The curves of a joint in one clip.
const Curves = struct {
    /// Turns x, y, z, w, places x, y, z and the scale, in 1/2^20.
    v: [8][]i32,
    fn part(c: *const Curves, at: usize) [3][]i32 {
        return c.v[at..][0..3].*;
    }
};

const Steps = struct { turn: i32, place: i32 };

/// Codes a joint of a clip. `s` is the joint in the clip before, and then in this one. `now` has the real
/// curves for a writer, and gets the ones of the decoder.
fn joint(c: anytype, t: *Tables, s: *Joint, steps: Steps, loops: bool, now: *Curves, room: *[4][]i32, miss: []u8) void {
    const reads = @TypeOf(c) == *nib.Reader;
    const n = now.v[0].len;
    // The turns relative to that of the first pose, which is relative to the one of the clip before.
    var start: [4]i32 = if (reads) .{ 0, 0, 0, one } else .{ now.v[0][0], now.v[1][0], now.v[2][0], now.v[3][0] };
    const size = stepOf(steps.turn);
    var d = turned(opposite(s.turn), start);
    if (d[3] < 0) for (&d) |*x| {
        x.* = -x.*;
    };
    if (c.bit(&t.same[0], @intFromBool(d[3] > one / 2)) == 1) {
        for (0..3) |x| {
            const k = nib.num(c, &t.first[0][x], 3, rounded(d[x], size));
            d[x] = std.math.clamp(k *| size, -one, one);
        }
        d[3] = fourth(d[0], d[1], d[2]);
        start = unit(turned(s.turn, d));
    } else {
        for (&start) |*x| x.* = @as(i32, @intCast(c.raw(15, @intCast((x.* >> 7) + (1 << 14))))) - (1 << 14) << 7;
        start = unit(start);
    }
    s.turn = start;
    // Not moving at all, close to the first pose, or once around.
    var mode: u32 = 0;
    if (!reads) {
        const back = opposite(start);
        const limit = @divTrunc(size, 2);
        for (0..n) |i| {
            var r = turned(back, .{ now.v[0][i], now.v[1][i], now.v[2][i], now.v[3][i] });
            if (r[3] < 0 and (i == 0 or room[3][i - 1] >= -one / 4)) for (&r) |*x| {
                x.* = -x.*;
            };
            if (@abs(r[0]) > limit or @abs(r[1]) > limit or @abs(r[2]) > limit) mode = @max(mode, 1);
            if (r[3] < one / 3) mode = 2;
            for (room, r) |list, x| list[i] = x;
        }
        if (mode == 2) {
            // Neighbours have the same sign.
            for (1..n) |i| {
                var dot: i64 = 0;
                for (room) |list| dot += @as(i64, list[i]) * list[i - 1];
                if (dot < 0) for (room) |list| {
                    list[i] = -list[i];
                };
            }
        }
    }
    mode = c.bit(&t.moves[0], @intFromBool(mode > 0));
    if (mode == 0) {
        for (0..4) |x| @memset(now.v[x], start[x]);
    } else {
        const wide = if (reads) false else blk: {
            for (room[3][0..n]) |w| if (w < one / 3) break :blk true;
            break :blk false;
        };
        const all = c.raw(1, @intFromBool(wide)) == 1;
        const from = [3][]const i32{ room[0][0..n], room[1][0..n], room[2][0..n] };
        const real: ?*const [3][]const i32 = if (reads) null else &from;
        const got = now.part(0);
        for (got) |list| list[0] = 0;
        // A full turn ends with the other sign, so that curve is not closed.
        track(c, t, 0, size, loops and !all, real, &got, miss);
        const fourths = now.v[3];
        if (all) {
            // The fourth number has a curve of its own.
            fourths[0] = one;
            for (1..n) |i| {
                const p = fourths[i - 1];
                const r = nib.num(c, &t.rest[0][5], 3, if (reads) 0 else rounded(room[3][i] - p, size));
                fourths[i] = std.math.clamp(p +| r *| size, -one, one);
            }
        } else for (fourths, got[0], got[1], got[2]) |*w, x, y, z| {
            w.* = fourth(x, y, z);
        }
        for (0..n) |i| {
            const q = turned(start, unit(.{ now.v[0][i], now.v[1][i], now.v[2][i], now.v[3][i] }));
            for (0..4) |x| now.v[x][i] = q[x];
        }
    }

    // The places relative to that of the first pose.
    const wide = stepOf(steps.place);
    const limit = @divTrunc(wide, 2);
    var first: [3]i32 = if (reads) @splat(0) else .{ now.v[4][0], now.v[5][0], now.v[6][0] };
    var near = true;
    var still = true;
    if (!reads) for (0..3) |x| {
        near = near and @abs(first[x] - s.place[x]) <= limit;
        for (now.v[4 + x]) |v| still = still and @abs(v - first[x]) <= limit;
    };
    if (c.bit(&t.same[1], @intFromBool(near)) == 1) first = s.place else for (&first, s.place, 0..) |*x, old, i| {
        x.* = std.math.clamp(old +| nib.num(c, &t.first[1][i], 5, rounded(x.* - old, wide)) *| wide, -2 * one, 2 * one);
    }
    s.place = first;
    if (c.bit(&t.moves[1], @intFromBool(!still)) == 0) {
        for (0..3) |x| @memset(now.v[4 + x], first[x]);
    } else {
        if (!reads) for (0..3) |x| for (room[x][0..n], now.v[4 + x]) |*r, v| {
            r.* = v - first[x];
        };
        const from = [3][]const i32{ room[0][0..n], room[1][0..n], room[2][0..n] };
        const got = now.part(4);
        for (got) |list| list[0] = 0;
        track(c, t, 1, wide, loops, if (reads) null else &from, &got, miss);
        for (0..3) |x| for (now.v[4 + x]) |*v| {
            v.* += first[x];
        };
    }

    // The scale is almost always the same, so it has no curve: each change is a number.
    for (now.v[7]) |*v| {
        s.scale = std.math.clamp(s.scale +| nib.num(c, &t.scale, 0, if (reads) 0 else (v.* >> 7) - s.scale), 0, 65535);
        v.* = s.scale << 7;
    }
}

// ---- the slice ----

pub const Clip = struct {
    samples: u32,
    joints: u32,
    /// The skeleton in the block of the joints.
    first_joint: u32,
    /// The last pose is the first one.
    loops: bool,
    /// What the places of the keys are a part of.
    extent: f32,
};

const most_joints = 256;

const Head = struct { samples: u32, joints: u32, loops: bool, ratio: u32 };

fn headOf(c: anytype, n: *Num, x: Head) error{Damaged}!Head {
    const samples = nib.num(c, n, 4, @intCast(x.samples));
    const joints = nib.num(c, n, 3, @intCast(x.joints));
    const loops = c.raw(1, @intFromBool(x.loops)) == 1;
    const ratio = nib.num(c, n, 5, @intCast(x.ratio));
    if (samples < 1 or joints < 1 or joints > most_joints or ratio < 1 << 12 or ratio > 1 << 28 or (loops and samples < 2)) return error.Damaged;
    return .{ .samples = @intCast(samples), .joints = @intCast(joints), .loops = loops, .ratio = @intCast(ratio) };
}

const Memory = struct {
    tables: *Tables,
    joints: *[most_joints]Joint,
    curves: [8][]i32,
    room: [4][]i32,
    miss: []u8,

    fn need(samples: usize) usize {
        return @sizeOf(Tables) + @sizeOf([most_joints]Joint) + samples * (12 * 4 + 1) + 16 * 16;
    }
    fn init(bytes: []align(16) u8, samples: usize) Memory {
        var room: nib.Room = .{ .bytes = bytes };
        var m: Memory = .{ .tables = &room.take(Tables, 1)[0], .joints = room.take(Joint, most_joints)[0..most_joints], .curves = undefined, .room = undefined, .miss = undefined };
        for (&m.curves) |*x| x.* = room.take(i32, samples);
        for (&m.room) |*x| x.* = room.take(i32, samples);
        m.miss = room.take(u8, samples);
        nib.reset(m.tables);
        for (m.joints) |*j| j.* = .{ .turn = .{ 0, 0, 0, one }, .place = @splat(0), .scale = 8192 };
        return m;
    }
    fn part(m: *const Memory, n: usize) struct { Curves, [4][]i32 } {
        var a: Curves = undefined;
        for (&a.v, m.curves) |*x, y| x.* = y[0..n];
        var b: [4][]i32 = undefined;
        for (&b, m.room) |*x, y| x.* = y[0..n];
        return .{ a, b };
    }
};

fn readHead(in: []const u8, size: usize) error{Damaged}!struct { clips: u32, samples: u32, at: usize } {
    var at: usize = 0;
    const clips = try nib.readVar(in, &at);
    const samples = try nib.readVar(in, &at);
    // Each pose has a key at least.
    if (samples > size / 16 or clips > size / 16) return error.Damaged;
    return .{ .clips = clips, .samples = samples, .at = at };
}

/// The scratch memory for a body.
pub fn scratch(in: []const u8, size: usize) error{Damaged}!usize {
    return Memory.need((try readHead(in, size)).samples);
}

/// The steps of a joint: a change to those of the clip before, and most joints change alike.
fn stepsOf(c: anytype, t: *Tables, old: *Steps, drift: *[2]i32, x: Steps) Steps {
    const a = nib.num(c, &t.step[0], 1, x.turn - old.turn - drift[0]);
    drift[0] = std.math.clamp(drift[0] +| a, -99, 99);
    const b = nib.num(c, &t.step[1], 1, x.place - old.place - drift[1]);
    drift[1] = std.math.clamp(drift[1] +| b, -99, 99);
    old.* = .{ .turn = std.math.clamp(old.turn + drift[0], 0, 79), .place = std.math.clamp(old.place + drift[1], 0, 79) };
    return old.*;
}
const first_steps: Steps = .{ .turn = 24, .place = 24 };

pub fn decode(memory: []align(16) u8, in: []const u8, out: []u8) error{Damaged}!void {
    const h = try readHead(in, out.len);
    if (memory.len < Memory.need(h.samples)) return error.Damaged;
    const m: Memory = .init(memory, h.samples);
    var c: nib.Reader = .init(in[h.at..]);
    var steps: [most_joints]Steps = undefined;
    for (&steps) |*s| s.* = first_steps;
    var at: usize = 0;
    for (0..h.clips) |_| {
        const clip = try headOf(&c, &m.tables.head, .{ .samples = 1, .joints = 1, .loops = false, .ratio = 1 << 12 });
        const stride = @as(usize, clip.joints) * 16;
        if (clip.samples > h.samples or (out.len - at) / stride < clip.samples) return error.Damaged;
        const n = clip.samples - @intFromBool(clip.loops);
        var drift: [2]i32 = .{ 0, 0 };
        for (0..clip.joints) |j| {
            const s = stepsOf(&c, m.tables, &steps[j], &drift, first_steps);
            var curves, var room = m.part(n);
            joint(&c, m.tables, &m.joints[j], s, clip.loops, &curves, &room, m.miss[0..n]);
            for (0..clip.samples) |i| keyOf(&curves, if (i == n) 0 else i, clip.ratio, out[at + i * stride + j * 16 ..][0..16]);
        }
        at += stride * clip.samples;
    }
    if (at != out.len or !c.atEnd()) return error.Damaged;
}

fn keyOf(c: *const Curves, i: usize, ratio: u32, out: *[16]u8) void {
    for (0..4) |x| std.mem.writeInt(i16, out[2 * x ..][0..2], short(c.v[x][i], 1 << 16), .little);
    for (0..3) |x| std.mem.writeInt(i16, out[8 + 2 * x ..][0..2], short(c.v[4 + x][i], ratio), .little);
    std.mem.writeInt(u16, out[14..16], @intCast(std.math.clamp(c.v[7][i] >> 7, 0, 65535)), .little);
}
/// `x` in 1/2^20, times `ratio` in 1/65536, as a snorm16.
fn short(x: i32, ratio: u32) i16 {
    return @intCast(std.math.clamp((@as(i64, x) * ratio >> 16) * 32767 + one / 2 >> 20, -32767, 32767));
}

// ---- the encoder ----

/// A model with a skin: its rows in the block of the skinned vertices.
pub const Model = struct { first_vertex: u32, vertices: u32, first_joint: u32, extent: f32 };

const V3 = @Vector(3, f64);
/// Floating point with +, -, *, / and the root only, which have the same result on each machine.
const Place = struct {
    q: [4]f64,
    at: V3,
    s: f64,

    fn turn(p: *const Place, v: V3) V3 {
        const u: V3 = .{ p.q[0], p.q[1], p.q[2] };
        const t = cross(u, v) * @as(V3, @splat(2));
        return v + t * @as(V3, @splat(p.q[3])) + cross(u, t);
    }
    fn apply(p: *const Place, v: V3) V3 {
        return p.turn(v) * @as(V3, @splat(p.s)) + p.at;
    }
    fn on(a: *const Place, b: *const Place) Place {
        const x = a.q;
        const y = b.q;
        return .{
            .q = .{
                x[3] * y[0] + x[0] * y[3] + x[1] * y[2] - x[2] * y[1],
                x[3] * y[1] - x[0] * y[2] + x[1] * y[3] + x[2] * y[0],
                x[3] * y[2] + x[0] * y[1] - x[1] * y[0] + x[2] * y[3],
                x[3] * y[3] - x[0] * y[0] - x[1] * y[1] - x[2] * y[2],
            },
            .at = a.apply(b.at),
            .s = a.s * b.s,
        };
    }
};
fn cross(a: V3, b: V3) V3 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
fn length(v: V3) f64 {
    return @sqrt(@reduce(.Add, v * v));
}

fn getInt(comptime T: type, b: []const u8, at: usize) T {
    return std.mem.readInt(T, b[at..][0..@sizeOf(T)], .little);
}

/// What the encoder knows of a joint of a skeleton.
const Bone = struct {
    parent: u32,
    /// From the model in its rest pose to the joint.
    undo: Place,
    /// The farthest vertex that the joint moves, also through its children.
    reach: f64 = 0,
    /// The vertices of the joint that lie farthest out in each direction, in the space of the joint.
    points: [ways.len]V3 = @splat(@splat(0)),
    far: [ways.len]f64 = @splat(-1),
};
const ways = [_]V3{ .{ 1, 0, 0 }, .{ -1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, -1, 0 }, .{ 0, 0, 1 }, .{ 0, 0, -1 }, .{ 1, 1, 1 }, .{ -1, -1, -1 }, .{ 1, -1, 1 }, .{ -1, 1, -1 }, .{ 1, 1, -1 }, .{ -1, -1, 1 }, .{ -1, 1, 1 }, .{ 1, -1, -1 } };

/// The error at the skin is at most the extent of the model divided by this: less than half a millimetre for a person.
const precision = 4096;

/// A thing that a game puts on a joint, such as a sword, has its error bound too: this far from the joint, as
/// a part of the extent, `loose` times the one of the skin.
const held = 0.25;
const loose = 4;

fn bonesOf(arena: Allocator, joints: []const u8, first: u32, count: u32, skinned: []const u8, models: []const Model, extent: f64) (Allocator.Error || error{Unfit})!struct { []Bone, f64 } {
    const bones = try arena.alloc(Bone, count);
    if (joints.len / 64 < @as(u64, first) + count) return error.Unfit;
    for (bones, 0..) |*b, j| {
        const row = joints[(first + j) * 64 ..][0..64];
        var f: [8]f64 = undefined;
        for (&f, 0..) |*x, i| x.* = @as(f32, @bitCast(getInt(u32, row, 8 + 4 * i)));
        for (f) |x| if (!(@abs(x) < 1e9)) return error.Unfit;
        b.* = .{ .parent = getInt(u32, row, 4), .undo = .{ .q = .{ f[1], f[2], f[3], f[0] }, .s = f[4], .at = .{ f[5], f[6], f[7] } } };
        if (b.parent >= j) b.parent = none;
    }
    var bound: f64 = 0;
    for (models) |m| {
        // Models of one file have the same skeleton, each with its own copy.
        const start = 64 * @as(usize, m.first_joint);
        const size = 64 * @as(usize, count);
        if (joints.len < start + size or !std.mem.eql(u8, joints[start..][0..size], joints[64 * @as(usize, first) ..][0..size])) continue;
        if (skinned.len / 28 < @as(u64, m.first_vertex) + m.vertices) return error.Unfit;
        bound = @max(bound, m.extent);
        for (0..m.vertices) |i| {
            const row = skinned[(m.first_vertex + i) * 28 ..][0..28];
            var v: V3 = undefined;
            inline for (0..3) |x| v[x] = @as(f64, getInt(i16, row, 2 * x)) / 32767 * m.extent;
            for (row[20..24], row[24..28]) |j, w| if (w > 0 and j < count) {
                const b = &bones[j];
                const p = b.undo.apply(v);
                for (ways, &b.far, &b.points) |way, *far, *point| {
                    const d = @reduce(.Add, way * p);
                    if (d > far.* or far.* < 0) {
                        far.* = d;
                        point.* = p;
                    }
                }
                var a: u32 = j;
                while (a != none) : (a = bones[a].parent) {
                    const at = bones[a].undo.apply(v);
                    bones[a].reach = @max(bones[a].reach, length(at));
                }
            };
        }
    }
    if (bound == 0) {
        // No mesh.
        bound = extent;
    }
    for (bones) |*b| b.reach = @max(b.reach, bound * held / loose);
    return .{ bones, bound };
}
const none: u32 = 0xffff_ffff;

/// The number of the widest step up to `x`.
fn stepFor(x: f64) i32 {
    var e: i32 = 0;
    while (e < 79 and @as(f64, @floatFromInt(stepOf(e + 1))) <= x) e += 1;
    return e;
}

/// `quick` leaves out the search for the best steps of single joints, for a build that somebody waits for.
/// The bound of the error is the same.
pub const Effort = enum { quick, full };

/// `Unfit`: the clips do not divide the block, or a key is not a turn. Pack the block as bytes then.
pub fn encode(gpa: Allocator, keys: []const u8, joints: []const u8, skinned: []const u8, models: []const Model, clips: []const Clip, effort: Effort) (Allocator.Error || error{Unfit})![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var samples: u32 = 1;
    var extent: f64 = 0;
    for (clips) |k| {
        samples = @max(samples, k.samples);
        if (!(k.extent >= 0 and k.extent < 1e9) or k.samples == 0 or k.joints == 0 or k.joints > most_joints or k.samples > 1 << 24) return error.Unfit;
        extent = @max(extent, k.extent);
    }
    if (extent == 0) extent = 1;
    const m: Memory = .init(try arena.alignedAlloc(u8, .@"16", Memory.need(samples)), samples);
    var w: nib.Writer = .{ .gpa = arena };
    var steps: [most_joints]Steps = @splat(first_steps);
    const copies = try arena.create([2]Copy);
    var at: usize = 0;
    for (clips) |clip| {
        const count: usize = clip.samples;
        const stride = @as(usize, clip.joints) * 16;
        if ((keys.len - at) / stride < count) return error.Unfit;
        const own = keys[at..][0 .. count * stride];
        at += own.len;
        const loops = clip.loops and count > 1 and std.mem.eql(u8, own[0..stride], own[(count - 1) * stride ..]);
        const n = count - @intFromBool(loops);
        const ratio: f64 = if (clip.extent > 0) extent / clip.extent else 1;
        if (ratio > 4000) return error.Unfit;
        const head: Head = .{ .samples = clip.samples, .joints = clip.joints, .loops = loops, .ratio = @intFromFloat(ratio * 65536 + 0.5) };
        _ = headOf(&w, &m.tables.head, head) catch return error.Unfit;
        const bones, const size = try bonesOf(arena, joints, clip.first_joint, clip.joints, skinned, models, extent);

        // The curves of all joints.
        const real = try arena.alloc([8][]i32, clip.joints);
        const got = try arena.alloc([8][]i32, clip.joints);
        for (real, got, 0..) |*r, *g, j| {
            for (r) |*x| x.* = try arena.alloc(i32, n);
            for (g) |*x| x.* = try arena.alloc(i32, n);
            for (0..n) |i| {
                const key = own[i * stride + j * 16 ..][0..16];
                var q: [4]i32 = undefined;
                for (&q, 0..) |*x, k| x.* = @as(i32, getInt(i16, key, 2 * k)) * 32;
                q = unit(q);
                for (0..4) |x| r[x][i] = q[x];
                for (0..3) |x| r[4 + x][i] = @intFromFloat(@as(f64, getInt(i16, key, 8 + 2 * x)) / 32767 / ratio * one);
                r[7][i] = @as(i32, getInt(u16, key, 14)) << 7;
            }
        }
        const wanted = try arena.alloc(Place, n * clip.joints);
        places(real, bones, extent, wanted);
        const tried = try arena.alloc(Place, n * clip.joints);

        const bound = size / precision;
        const trial: Trial = .{ .bones = bones, .extent = extent, .size = size, .loops = loops, .real = real, .got = got, .wanted = wanted, .tried = tried, .m = &m };
        var base: Run = .{ .tables = m.tables, .joints = m.joints, .steps = &steps };
        var own_steps: [most_joints]Steps = undefined;
        const chosen = own_steps[0..clip.joints];
        var level: i32 = 12;
        while (true) : (level -= 1) {
            const wide = bound * @as(f64, @floatFromInt(stepOf(level + 16))) / 64;
            for (bones, chosen) |*b, *s| s.* = .{
                .turn = stepFor(wide / b.reach / 2 * one),
                .place = stepFor(wide / extent * one),
            };
            // Finer than the keys themselves.
            if (level < -16) return error.Unfit;
            trial.start(&copies[0], &base);
            if (trial.rest(&copies[0], 0, chosen) != null) break;
        }
        if (effort == .full) trial.widen(&base, copies, chosen);
        for (chosen, 0..) |s, j| _ = trial.step(&w, &base, j, s);
    }
    if (at != keys.len) return error.Unfit;
    var out: std.ArrayList(u8) = .empty;
    try nib.putVar(arena, &out, clips.len);
    try nib.putVar(arena, &out, samples);
    try out.appendSlice(arena, try w.finish());
    return gpa.dupe(u8, out.items);
}

/// What the coder has learned up to a joint of a clip.
const Run = struct {
    tables: *Tables,
    joints: *[most_joints]Joint,
    steps: *[most_joints]Steps,
    drift: [2]i32 = .{ 0, 0 },
};

/// A run that a trial can change.
const Copy = struct {
    tables: Tables,
    joints: [most_joints]Joint,
    steps: [most_joints]Steps,
    drift: [2]i32,

    fn run(c: *Copy) Run {
        return .{ .tables = &c.tables, .joints = &c.joints, .steps = &c.steps, .drift = c.drift };
    }
};

/// A clip for the choice of its steps.
const Trial = struct {
    bones: []const Bone,
    extent: f64,
    /// The extent of the largest model of the skeleton.
    size: f64,
    loops: bool,
    real: []const [8][]i32,
    got: []const [8][]i32,
    /// The joints in the space of the model in each pose: as they are, and as the decoder has them.
    wanted: []const Place,
    tried: []Place,
    m: *const Memory,

    /// Codes joint `j`. False if it moves the skin too far.
    fn step(t: *const Trial, c: anytype, run: *Run, j: usize, steps: Steps) bool {
        const r = &t.real[j];
        const g = t.got[j];
        const b = &t.bones[j];
        const n = r[0].len;
        const count = t.bones.len;
        for (r, g) |x, y| @memcpy(y, x);
        if (b.parent != none) for (0..n) |i| {
            // The turn that puts the joint right on the decoded parent, so errors do not add up.
            const p = &t.tried[i * count + b.parent].q;
            const back: Place = .{ .q = .{ -p[0], -p[1], -p[2], p[3] }, .at = @splat(0), .s = 1 };
            const now = back.on(&t.wanted[i * count + j]);
            var u: [4]i32 = undefined;
            for (&u, now.q) |*x, y| x.* = @intFromFloat(@min(@max(y, -1), 1) * one);
            u = unit(u);
            for (0..4) |x| g[x][i] = u[x];
        };
        const own = stepsOf(c, run.tables, &run.steps[j], &run.drift, steps);
        _, var room = t.m.part(n);
        var curves: Curves = .{ .v = g };
        joint(c, run.tables, &run.joints[j], own, t.loops, &curves, &room, t.m.miss[0..n]);
        var good = true;
        for (0..n) |i| {
            const p = placeOf(&g, i, t.extent);
            const k = i * count + j;
            t.tried[k] = if (b.parent == none) p else t.tried[i * count + b.parent].on(&p);
            const bound = t.size / precision;
            for (b.points, b.far) |x, far| {
                if (far >= 0 and !(length(t.wanted[k].apply(x) - t.tried[k].apply(x)) <= bound)) good = false;
            }
            for (ways[0..6]) |x| {
                const tip = x * @as(V3, @splat(t.size * held));
                if (!(length(t.wanted[k].apply(tip) - t.tried[k].apply(tip)) <= bound * loose)) good = false;
            }
        }
        return good;
    }
    fn start(t: *const Trial, c: *Copy, run: *const Run) void {
        _ = t;
        c.* = .{ .tables = run.tables.*, .joints = run.joints.*, .steps = run.steps.*, .drift = run.drift };
    }
    /// The length of the joints from `from` on, or null if one of them moves the skin too far.
    fn rest(t: *const Trial, copy: *Copy, from: usize, steps: []const Steps) ?u64 {
        var p: nib.Price = .{};
        var run = copy.run();
        for (from..steps.len) |j| if (!t.step(&p, &run, j, steps[j])) return null;
        return p.sum;
    }
    /// Takes wider steps for single joints, as long as the clip gets shorter.
    fn widen(t: *const Trial, base: *const Run, copies: *[2]Copy, steps: []Steps) void {
        const so_far = &copies[0];
        const copy = &copies[1];
        for ([_]i32{ 4, 2, 1 }) |wider| {
            t.start(so_far, base);
            for (steps, 0..) |*s, j| {
                var now = so_far.run();
                t.start(copy, &now);
                var best = t.rest(copy, j, steps) orelse return;
                for ([2]*i32{ &s.turn, &s.place }) |x| while (x.* + wider < 79) {
                    x.* += wider;
                    t.start(copy, &now);
                    if (t.rest(copy, j, steps)) |p| if (p < best) {
                        best = p;
                        continue;
                    };
                    x.* -= wider;
                    break;
                };
                var p: nib.Price = .{};
                _ = t.step(&p, &now, j, s.*);
                so_far.drift = now.drift;
            }
        }
    }
};

fn placeOf(c: *const [8][]i32, i: usize, extent: f64) Place {
    return .{
        .q = .{ float(c[0][i]), float(c[1][i]), float(c[2][i]), float(c[3][i]) },
        .at = .{ float(c[4][i]) * extent, float(c[5][i]) * extent, float(c[6][i]) * extent },
        .s = float(c[7][i]),
    };
}

/// The joints in the space of the model, in each pose.
fn places(curves: []const [8][]i32, bones: []const Bone, extent: f64, out: []Place) void {
    for (0..curves[0][0].len) |i| for (curves, bones, 0..) |*c, *b, j| {
        const p = placeOf(c, i, extent);
        const row = out[i * curves.len ..][0..curves.len];
        row[j] = if (b.parent == none) p else row[b.parent].on(&p);
    };
}
fn float(x: i32) f64 {
    return @as(f64, @floatFromInt(x)) / one;
}
