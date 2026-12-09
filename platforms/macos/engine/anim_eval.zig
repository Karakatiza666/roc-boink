//! The keyframe evaluator of the macOS animation wire (`packages/macos/MacAnim.roc`) for the
//! Linux test host (step M16): the values Core Animation gives a layer at a time, computed
//! from the spec text, so a spec's `expect-anim` lines pass on Linux and on the Mac runner
//! alike. Test-only: `linux_host.zig` imports it, the Swift library (`root.zig`) does not.
//!
//! - **Wire**: `keyframes duration=D delay=D easing=E frames=F [always] [global]`, values
//!   encoded as `AnimSpec.encode` does (`%XX`). `F` is `T%{DECLS}...`, `T` 0 to 100; a
//!   declaration is `opacity:N` or `transform:FN FN...` with `translate(dx,dy)`,
//!   `shift(mx,my)`, `scale(sx,sy)`, `rotate(deg)`. A frame names what differs from the
//!   layer's own state; a missing `0%` or `100%` frame is the own state.
//! - **Easing**: `linear` or `cubic-bezier(x1,y1,x2,y2)`, the curve of a
//!   `CAMediaTimingFunction` (`y` of the `s` where `x(s)` is the time), applied to the whole
//!   play as the player's `CAKeyframeAnimation.timingFunction` is. Or
//!   `spring(mass,stiffness,damping)` (MAA4b): a `CASpringAnimation` from rest between the
//!   frames `0%` and `100%` (the only times a spring takes); the wire has no duration, the play
//!   lasts the spring's settling time (`settle`), and the eased position is the spring's
//!   displacement at the time since the begin (`springAt`), past 1 when it overshoots.
//! - **Values**: at eased time `e` an intro is at position `e` of the frames, an outro at
//!   `1 - e` (the frames mirrored: the player's outro is the reversed keyframes); each field
//!   is linear between the two frames around the position (`calculationMode` linear).
//!   The same rule as the DVUI player (`platforms/dvui/host/tween.zig`), whose `sample` this
//!   copies with the macOS fields.
const std = @import("std");
const Allocator = std.mem.Allocator;

/// The fields of a frame, in `MacAnim.Frame` order.
pub const Prop = enum(u3) { opacity, dx, dy, mx, my, sx, sy, rotate };
pub const N = 8;
/// The own state of a layer.
pub const OWN = [N]f64{ 1, 0, 0, 0, 0, 1, 1, 0 };

pub const Frame = struct { t: f64, v: [N]?f64 = @splat(null) };

pub const Spec = struct {
    duration_ms: f64,
    delay_ms: f64,
    /// null: linear.
    bezier: ?[4]f64,
    frames: []Frame,
    always: bool,
    global: bool,
    /// A table row kind (`row effect=fade|slide|gap [dir=...]`, MAA2): no frames, the table
    /// animates the row. null: a layer play.
    row: ?Row = null,
    /// A swap (`swap kind=... [edge=...] duration=D`, MAA3): no frames, the container's layer
    /// plays a `CATransition` when a batch swaps its children. null: not a swap.
    swap: ?Swap = null,
    /// A disclosure (`disclose duration=D`, MAA4a): no frames, the stack animates the child's
    /// `isHidden` and its layout. The play lasts `duration_ms`; an outro keeps the node till then.
    disclose: bool = false,
    /// A spring timing (`easing=spring(m,k,c)`, MAA4b): mass, stiffness, damping. null: the
    /// `bezier` curve over `duration_ms`.
    spring: ?[3]f64 = null,
};

/// The displacement (0 at rest at the start, 1 at the target) of a spring from rest at time
/// `t` seconds: `CASpringAnimation`'s damped harmonic oscillator with `initialVelocity` 0,
/// under-, critically or overdamped.
pub fn springAt(sp: [3]f64, t: f64) f64 {
    if (t <= 0) return 0;
    const m = sp[0];
    const k = sp[1];
    const c = sp[2];
    const w0 = @sqrt(k / m);
    const zeta = c / (2 * @sqrt(k * m));
    if (zeta < 1 - 1e-9) {
        const wd = w0 * @sqrt(1 - zeta * zeta);
        return 1 - @exp(-zeta * w0 * t) * (@cos(wd * t) + zeta * w0 / wd * @sin(wd * t));
    }
    if (zeta <= 1 + 1e-9) return 1 - @exp(-w0 * t) * (1 + w0 * t);
    const r = w0 * @sqrt(zeta * zeta - 1);
    const r1 = -zeta * w0 + r;
    const r2 = -zeta * w0 - r;
    // x(t) = 1 + A e^{r1 t} + B e^{r2 t}, x(0) = 0, x'(0) = 0.
    const a = r2 / (r1 - r2);
    const b = -r1 / (r1 - r2);
    return 1 + a * @exp(r1 * t) + b * @exp(r2 * t);
}

/// The settling time of a spring in milliseconds: the last millisecond (up to 10 s) at which
/// the displacement is 0.001 or more from the target, plus one.
pub fn settle(sp: [3]f64) f64 {
    var last: u32 = 0;
    var ms: u32 = 1;
    while (ms <= 10_000) : (ms += 1) {
        if (@abs(1 - springAt(sp, @as(f64, @floatFromInt(ms)) / 1000)) >= 0.001) last = ms;
    }
    return @floatFromInt(last + 1);
}

/// `disclose duration=D [always] [global]`.
fn parseDisclose(text: []const u8) Parsed {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    _ = it.next();
    var spec = Spec{ .duration_ms = 250, .delay_ms = 0, .bezier = null, .frames = &.{}, .always = false, .global = false, .disclose = true };
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, "always")) {
            spec.always = true;
        } else if (std.mem.eql(u8, tok, "global")) {
            spec.global = true;
        } else if (std.mem.startsWith(u8, tok, "duration=")) {
            const ms = std.fmt.parseInt(u32, tok[9..], 10) catch return .{ .bad = "a bad duration" };
            spec.duration_ms = @floatFromInt(ms);
        }
    }
    return .{ .ok = spec };
}

/// The `CATransition` types (Anim.swift `SwapKind`), in the order of the counters
/// `transitionFade` .. `transitionReveal`.
pub const SwapKind = enum { fade, push, move_in, reveal };

/// The edge the new content comes in from (`CATransition.subtype`).
pub const Edge = enum { left, right, top, bottom };

pub const Swap = struct { kind: SwapKind, edge: Edge = .left };

/// `swap kind=K [edge=E] duration=D [always] [global]`.
fn parseSwap(text: []const u8) Parsed {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    _ = it.next();
    var spec = Spec{ .duration_ms = 250, .delay_ms = 0, .bezier = null, .frames = &.{}, .always = false, .global = false };
    var kind: ?SwapKind = null;
    var edge: Edge = .left;
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, "always")) {
            spec.always = true;
        } else if (std.mem.eql(u8, tok, "global")) {
            spec.global = true;
        } else if (std.mem.startsWith(u8, tok, "kind=")) {
            kind = std.meta.stringToEnum(SwapKind, if (std.mem.eql(u8, tok[5..], "movein")) "move_in" else tok[5..]) orelse return .{ .bad = "an unknown swap kind (fade, push, movein, reveal)" };
        } else if (std.mem.startsWith(u8, tok, "edge=")) {
            edge = std.meta.stringToEnum(Edge, tok[5..]) orelse return .{ .bad = "an unknown swap edge (left, right, top, bottom)" };
        } else if (std.mem.startsWith(u8, tok, "duration=")) {
            const ms = std.fmt.parseInt(u32, tok[9..], 10) catch return .{ .bad = "a bad duration" };
            spec.duration_ms = @floatFromInt(ms);
        }
    }
    spec.swap = .{ .kind = kind orelse return .{ .bad = "a swap spec without kind=" }, .edge = edge };
    return .{ .ok = spec };
}

/// A table row kind: the effect and the direction of a slide (`null`: Down for an insert, Up
/// for a removal).
pub const Row = struct { effect: RowEffect, dir: ?RowEffect = null };

/// The NSTableView row animations (Lists.swift `RowEffect`).
pub const RowEffect = enum { fade, slide_up, slide_down, slide_left, slide_right, gap };

/// `row effect=E [dir=D] [always] [global]`.
fn parseRow(text: []const u8) Parsed {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    _ = it.next();
    var spec = Spec{ .duration_ms = 0, .delay_ms = 0, .bezier = null, .frames = &.{}, .always = false, .global = false };
    var row: ?Row = null;
    var dir: ?RowEffect = null;
    var slide = false;
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, "always")) {
            spec.always = true;
        } else if (std.mem.eql(u8, tok, "global")) {
            spec.global = true;
        } else if (std.mem.startsWith(u8, tok, "effect=")) {
            const v = tok["effect=".len..];
            if (std.mem.eql(u8, v, "fade")) row = .{ .effect = .fade } else if (std.mem.eql(u8, v, "gap")) row = .{ .effect = .gap } else if (std.mem.eql(u8, v, "slide")) {
                row = .{ .effect = .slide_down };
                slide = true;
            } else return .{ .bad = "an unknown row effect (fade, slide, gap)" };
        } else if (std.mem.startsWith(u8, tok, "dir=")) {
            const v = tok["dir=".len..];
            dir = if (std.mem.eql(u8, v, "up")) .slide_up else if (std.mem.eql(u8, v, "down")) .slide_down else if (std.mem.eql(u8, v, "left")) .slide_left else if (std.mem.eql(u8, v, "right")) .slide_right else return .{ .bad = "an unknown row direction (up, down, left, right)" };
        }
    }
    var r = row orelse return .{ .bad = "a row spec without effect=" };
    if (slide) r.dir = dir;
    spec.row = r;
    return .{ .ok = spec };
}

/// The effect a row kind gives a row that comes (`insert`) or goes.
pub fn rowEffect(r: Row, insert: bool) RowEffect {
    if (r.effect != .slide_down) return r.effect;
    return r.dir orelse (if (insert) .slide_down else .slide_up);
}

pub const Parsed = union(enum) { ok: Spec, bad: []const u8 };

fn decode(s: []const u8, gpa: Allocator) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '%' and i + 2 < s.len) {
            if (std.fmt.parseInt(u8, s[i + 1 .. i + 3], 16)) |b| {
                try out.append(gpa, b);
                i += 3;
                continue;
            } else |_| {}
        }
        try out.append(gpa, s[i]);
        i += 1;
    }
    return out.toOwnedSlice(gpa);
}

fn num(s: []const u8) error{Bad}!f64 {
    return std.fmt.parseFloat(f64, std.mem.trim(u8, s, " ")) catch error.Bad;
}

/// `NAME(a,b)` or `NAME(a)`: the arguments.
fn args2(f: []const u8, name: []const u8, out: []f64) error{Bad}!bool {
    if (!std.mem.startsWith(u8, f, name) or f.len < name.len + 2 or f[name.len] != '(' or f[f.len - 1] != ')') return false;
    var it = std.mem.splitScalar(u8, f[name.len + 1 .. f.len - 1], ',');
    var k: usize = 0;
    while (it.next()) |a| : (k += 1) {
        if (k >= out.len) return error.Bad;
        out[k] = try num(a);
    }
    if (k != out.len) return error.Bad;
    return true;
}

fn parseFrames(body: []const u8, gpa: Allocator, why: *[]const u8) (Allocator.Error || error{Bad})![]Frame {
    var list: std.ArrayList(Frame) = .empty;
    errdefer list.deinit(gpa);
    var i: usize = 0;
    while (i < body.len) {
        const pct = std.mem.indexOfScalarPos(u8, body, i, '%') orelse return fail(why, "a frame without %");
        const t = num(body[i..pct]) catch return fail(why, "a bad frame time");
        if (pct + 1 >= body.len or body[pct + 1] != '{') return fail(why, "a frame without {");
        const close = std.mem.indexOfScalarPos(u8, body, pct + 2, '}') orelse return fail(why, "a frame without }");
        var f = Frame{ .t = std.math.clamp(t / 100, 0, 1) };
        var decls = std.mem.splitScalar(u8, body[pct + 2 .. close], ';');
        while (decls.next()) |d| {
            if (d.len == 0) continue;
            const colon = std.mem.indexOfScalar(u8, d, ':') orelse return fail(why, "a declaration without :");
            const name = d[0..colon];
            const value = d[colon + 1 ..];
            if (std.mem.eql(u8, name, "opacity")) {
                f.v[@intFromEnum(Prop.opacity)] = num(value) catch return fail(why, "a bad number");
            } else if (std.mem.eql(u8, name, "transform")) {
                var fns = std.mem.tokenizeScalar(u8, value, ' ');
                while (fns.next()) |fname| {
                    var two: [2]f64 = undefined;
                    var one: [1]f64 = undefined;
                    if (args2(fname, "translate", &two) catch return fail(why, "a bad translate")) {
                        f.v[@intFromEnum(Prop.dx)] = two[0];
                        f.v[@intFromEnum(Prop.dy)] = two[1];
                    } else if (args2(fname, "shift", &two) catch return fail(why, "a bad shift")) {
                        f.v[@intFromEnum(Prop.mx)] = two[0];
                        f.v[@intFromEnum(Prop.my)] = two[1];
                    } else if (args2(fname, "scale", &two) catch return fail(why, "a bad scale")) {
                        f.v[@intFromEnum(Prop.sx)] = two[0];
                        f.v[@intFromEnum(Prop.sy)] = two[1];
                    } else if (args2(fname, "rotate", &one) catch return fail(why, "a bad rotate")) {
                        f.v[@intFromEnum(Prop.rotate)] = one[0];
                    } else return fail(why, "an unknown transform function (translate, shift, scale, rotate play on macOS)");
                }
            } else return fail(why, "an unknown property (opacity and transform play on macOS)");
        }
        if (list.items.len > 0 and f.t < list.items[list.items.len - 1].t) return fail(why, "frames out of order");
        try list.append(gpa, f);
        i = close + 1;
    }
    if (list.items.len == 0) return fail(why, "no frames");
    return try list.toOwnedSlice(gpa);
}

fn fail(why: *[]const u8, msg: []const u8) error{Bad} {
    why.* = msg;
    return error.Bad;
}

/// Parse a spec text. `ok` owns its frames (gpa).
pub fn parse(text: []const u8, gpa: Allocator) Allocator.Error!Parsed {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    const kind = it.next() orelse return .{ .bad = "an empty spec" };
    if (std.mem.eql(u8, kind, "row")) return parseRow(text);
    if (std.mem.eql(u8, kind, "swap")) return parseSwap(text);
    if (std.mem.eql(u8, kind, "disclose")) return parseDisclose(text);
    if (!std.mem.eql(u8, kind, "keyframes")) return .{ .bad = "only keyframes specs play on macOS (macos.MacAnim)" };
    var spec = Spec{ .duration_ms = 400, .delay_ms = 0, .bezier = null, .frames = &.{}, .always = false, .global = false };
    var frames: ?[]Frame = null;
    errdefer if (frames) |f| gpa.free(f);
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, "always")) {
            spec.always = true;
            continue;
        }
        if (std.mem.eql(u8, tok, "global")) {
            spec.global = true;
            continue;
        }
        const eq = std.mem.indexOfScalar(u8, tok, '=') orelse continue;
        const name = tok[0..eq];
        const v = try decode(tok[eq + 1 ..], gpa);
        defer gpa.free(v);
        if (std.mem.eql(u8, name, "duration") or std.mem.eql(u8, name, "delay")) {
            const ms = std.fmt.parseInt(u32, v, 10) catch return .{ .bad = "a bad duration or delay" };
            if (name[1] == 'u') spec.duration_ms = @floatFromInt(ms) else spec.delay_ms = @floatFromInt(ms);
        } else if (std.mem.eql(u8, name, "easing")) {
            var sp: [3]f64 = undefined;
            if (args2(v, "spring", &sp) catch return .{ .bad = "a bad spring (spring(mass,stiffness,damping))" }) {
                if (!(sp[0] > 0 and sp[1] > 0 and sp[2] >= 0)) return .{ .bad = "a spring takes a positive mass and stiffness and a damping of 0 or more" };
                spec.spring = sp;
            } else if (std.mem.eql(u8, v, "linear")) {
                spec.bezier = null;
            } else {
                var b: [4]f64 = undefined;
                const ok = args2(v, "cubic-bezier", &b) catch false;
                if (!ok) return .{ .bad = "an unknown easing (linear or cubic-bezier(x1,y1,x2,y2))" };
                spec.bezier = b;
            }
        } else if (std.mem.eql(u8, name, "frames")) {
            if (frames) |f| gpa.free(f);
            frames = null;
            var why: []const u8 = "";
            frames = parseFrames(v, gpa, &why) catch |e| switch (e) {
                error.Bad => return .{ .bad = why },
                error.OutOfMemory => return error.OutOfMemory,
            };
        }
    }
    spec.frames = frames orelse return .{ .bad = "no frames=" };
    if (spec.spring) |sp| {
        for (spec.frames) |f| if (f.t != 0 and f.t != 1) {
            gpa.free(spec.frames);
            return .{ .bad = "a spring plays between two states: frames 0% and 100% only" };
        };
        spec.duration_ms = settle(sp);
    }
    frames = null;
    return .{ .ok = spec };
}

/// The cubic Bézier timing curve through (0,0), (x1,y1), (x2,y2), (1,1) at time `x` (0 to
/// 1): `y(s)` where `x(s) = x`, Newton's method then bisection (as WebKit's UnitBezier).
pub fn bezier(b: [4]f64, x: f64) f64 {
    if (x <= 0) return 0;
    if (x >= 1) return 1;
    const cx = 3 * b[0];
    const bx = 3 * (b[2] - b[0]) - cx;
    const ax = 1 - cx - bx;
    const cy = 3 * b[1];
    const by = 3 * (b[3] - b[1]) - cy;
    const ay = 1 - cy - by;
    const X = struct {
        fn at(a: f64, bb: f64, c: f64, s: f64) f64 {
            return ((a * s + bb) * s + c) * s;
        }
    };
    var s = x;
    var k: usize = 0;
    while (k < 8) : (k += 1) {
        const err = X.at(ax, bx, cx, s) - x;
        if (@abs(err) < 1e-9) return X.at(ay, by, cy, s);
        const d = (3 * ax * s + 2 * bx) * s + cx;
        if (@abs(d) < 1e-9) break;
        s -= err / d;
    }
    var lo: f64 = 0;
    var hi: f64 = 1;
    s = x;
    k = 0;
    while (k < 60) : (k += 1) {
        const v = X.at(ax, bx, cx, s);
        if (@abs(v - x) < 1e-9) break;
        if (v < x) lo = s else hi = s;
        s = (lo + hi) / 2;
    }
    return X.at(ay, by, cy, s);
}

pub fn ease(spec: *const Spec, p: f64) f64 {
    return if (spec.bezier) |b| bezier(b, p) else p;
}

/// The value of field `prop` at position `pos` of `frames` (the own state added at 0 and
/// 1 where they have none; past an end, the end segment extrapolated).
pub fn sample(frames: []const Frame, prop: usize, pos: f64) f64 {
    const Pt = struct { t: f64, v: f64 };
    const lead: usize = @intFromBool(frames[0].t > 0);
    const n = frames.len + lead + @intFromBool(frames[frames.len - 1].t < 1);
    const at = struct {
        fn f(fr: []const Frame, ld: usize, k: usize, p: usize) Pt {
            if (k < ld) return .{ .t = 0, .v = OWN[p] };
            if (k - ld < fr.len) return .{ .t = fr[k - ld].t, .v = fr[k - ld].v[p] orelse OWN[p] };
            return .{ .t = 1, .v = OWN[p] };
        }
    }.f;
    var k: usize = 0;
    while (k + 2 < n and at(frames, lead, k + 1, prop).t <= pos) k += 1;
    const a = at(frames, lead, k, prop);
    const b = at(frames, lead, k + 1, prop);
    if (b.t <= a.t) return if (pos < a.t) a.v else b.v;
    return a.v + (b.v - a.v) * (pos - a.t) / (b.t - a.t);
}

pub const Side = enum { in, out };

/// The fields at linear progress `p` (0 to 1) of a play on side `side`.
pub fn values(spec: *const Spec, side: Side, p: f64) [N]f64 {
    // A play with no frames (a disclosure) leaves the layer in its own state.
    if (spec.frames.len == 0) return OWN;
    const e = if (spec.spring) |sp| springAt(sp, p * spec.duration_ms / 1000) else ease(spec, p);
    const pos = if (side == .in) e else 1 - e;
    var v: [N]f64 = undefined;
    for (&v, 0..) |*x, k| x.* = sample(spec.frames, k, pos);
    return v;
}

/// The field named `name` (`expect-anim`), or null.
pub fn propOf(name: []const u8) ?Prop {
    return std.meta.stringToEnum(Prop, name);
}

/// A value as `expect-anim` prints it: 2 decimals, no trailing zeros (`0.5`, `1`, `-12.25`).
pub fn fmt2(x: f64, buf: []u8) []const u8 {
    var r = @round(x * 100) / 100;
    if (r == 0) r = 0;
    const s = std.fmt.bufPrint(buf, "{d:.2}", .{r}) catch return "?";
    var end = s.len;
    while (end > 0 and s[end - 1] == '0') end -= 1;
    if (end > 0 and s[end - 1] == '.') end -= 1;
    return s[0..end];
}

// ---------------------------------------------------------------- tests

const tt = std.testing;

test "parse: the MacAnim wire, the transform functions, what does not play" {
    const p = try parse("keyframes duration=200 delay=50 easing=cubic-bezier(0.65,0,0.35,1) frames=0%25{opacity:0.25;transform:translate(4,3)%20shift(-1,2)%20scale(0.5,2)%20rotate(90)}60%25{} always global", tt.allocator);
    const s = p.ok;
    defer tt.allocator.free(s.frames);
    try tt.expectEqual(@as(f64, 200), s.duration_ms);
    try tt.expectEqual(@as(f64, 50), s.delay_ms);
    try tt.expect(s.always and s.global and s.bezier != null);
    try tt.expectEqual(@as(usize, 2), s.frames.len);
    const f = s.frames[0].v;
    try tt.expectEqual(@as(?f64, 0.25), f[0]);
    try tt.expectEqual(@as(?f64, 4), f[1]);
    try tt.expectEqual(@as(?f64, 2), f[4]);
    try tt.expectEqual(@as(?f64, 2), f[6]);
    try tt.expectEqual(@as(?f64, 90), f[7]);
    try tt.expectEqual(@as(f64, 0.6), s.frames[1].t);
    try tt.expect((try parse("tween duration=200 frames=0%25{alpha:0}", tt.allocator)) == .bad);
    try tt.expect((try parse("keyframes easing=bounce frames=0%25{}", tt.allocator)) == .bad);
    try tt.expect((try parse("keyframes frames=0%25{blur:1}", tt.allocator)) == .bad);
    try tt.expect((try parse("keyframes duration=200", tt.allocator)) == .bad);
    // The table row kinds (MAA2): the slide's direction by side when not given.
    const slide = (try parse("row effect=slide always global", tt.allocator)).ok;
    try tt.expect(slide.always and slide.global and rowEffect(slide.row.?, true) == .slide_down and rowEffect(slide.row.?, false) == .slide_up);
    try tt.expect(rowEffect((try parse("row effect=slide dir=left", tt.allocator)).ok.row.?, false) == .slide_left);
    try tt.expect(rowEffect((try parse("row effect=gap", tt.allocator)).ok.row.?, true) == .gap);
    try tt.expect((try parse("row effect=wobble", tt.allocator)) == .bad);
    // The swap kinds (MAA3).
    const push = (try parse("swap kind=push edge=top duration=300 always", tt.allocator)).ok;
    try tt.expect(push.swap.?.kind == .push and push.swap.?.edge == .top and push.duration_ms == 300 and push.always);
    try tt.expect((try parse("swap kind=movein edge=right duration=250", tt.allocator)).ok.swap.?.kind == .move_in);
    try tt.expect((try parse("swap kind=fade duration=250", tt.allocator)).ok.swap.?.kind == .fade);
    try tt.expect((try parse("swap kind=spin duration=250", tt.allocator)) == .bad);
    try tt.expect((try parse("swap duration=250", tt.allocator)) == .bad);
    // The disclosure (MAA4a): a duration, no frames, the layer in its own state.
    const d = (try parse("disclose duration=300 always", tt.allocator)).ok;
    try tt.expect(d.disclose and d.duration_ms == 300 and d.always and d.frames.len == 0);
    try tt.expect((try parse("disclose", tt.allocator)).ok.duration_ms == 250);
    try tt.expect((try parse("disclose duration=x", tt.allocator)) == .bad);
    try tt.expectEqual(OWN, values(&d, .out, 0.5));
}

test "values: a linear fade in and out, a FLIP shift, a Bezier" {
    const fade = (try parse("keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0}", tt.allocator)).ok;
    defer tt.allocator.free(fade.frames);
    try tt.expectApproxEqAbs(@as(f64, 0), values(&fade, .in, 0)[0], 1e-9);
    try tt.expectApproxEqAbs(@as(f64, 0.5), values(&fade, .in, 0.5)[0], 1e-9);
    try tt.expectApproxEqAbs(@as(f64, 0.75), values(&fade, .out, 0.25)[0], 1e-9);
    const flip = (try parse("keyframes duration=200 delay=0 easing=linear frames=0%25{transform:shift(1,1)}", tt.allocator)).ok;
    defer tt.allocator.free(flip.frames);
    try tt.expectApproxEqAbs(@as(f64, 0.25), values(&flip, .in, 0.75)[4], 1e-9);
    // The standard ease-in-out: symmetric, 0.5 at 0.5; ease-in is below the line.
    try tt.expectApproxEqAbs(@as(f64, 0.5), bezier(.{ 0.42, 0, 0.58, 1 }, 0.5), 1e-6);
    try tt.expect(bezier(.{ 0.42, 0, 1, 1 }, 0.5) < 0.35);
    try tt.expectApproxEqAbs(@as(f64, 0.3153), bezier(.{ 0.42, 0, 1, 1 }, 0.5), 1e-3);
    var buf: [32]u8 = undefined;
    try tt.expectEqualStrings("0.5", fmt2(0.5000001, &buf));
    try tt.expectEqualStrings("1", fmt2(0.999999, &buf));
    try tt.expectEqualStrings("0", fmt2(-0.0001, &buf));
    try tt.expectEqualStrings("-12.25", fmt2(-12.25, &buf));
}

test "spring: the displacement, the settling time, the wire" {
    // Core Animation's defaults (1, 100, 10): underdamped, ζ 0.5, ω0 10.
    const d = [3]f64{ 1, 100, 10 };
    try tt.expectApproxEqAbs(@as(f64, 0.34), springAt(d, 0.1), 0.005);
    try tt.expect(springAt(d, 0.3) > 1.1); // the overshoot
    try tt.expectApproxEqAbs(@as(f64, 1), springAt(d, 3), 1e-6);
    // Critically damped and overdamped: no overshoot, 0 at the start.
    try tt.expect(springAt(.{ 1, 100, 20 }, 0.3) < 1 and springAt(.{ 1, 100, 20 }, 0.3) > 0.75);
    try tt.expect(springAt(.{ 1, 100, 40 }, 0.3) < springAt(.{ 1, 100, 20 }, 0.3));
    try tt.expectApproxEqAbs(@as(f64, 0), springAt(.{ 1, 100, 40 }, 1e-6), 1e-6);
    const st = settle(d);
    try tt.expect(st > 1200 and st < 1600);
    try tt.expect(@abs(1 - springAt(d, st / 1000)) < 0.001);
    const p = (try parse("keyframes delay=0 easing=spring(1,100,10) frames=0%25{transform:translate(0,20)}", tt.allocator)).ok;
    defer tt.allocator.free(p.frames);
    try tt.expectEqual(st, p.duration_ms);
    try tt.expectApproxEqAbs(20 * (1 - springAt(d, 0.1)), values(&p, .in, 100 / st)[2], 1e-9);
    try tt.expectApproxEqAbs(20 * springAt(d, 0.1), values(&p, .out, 100 / st)[2], 1e-9);
    try tt.expect((try parse("keyframes easing=spring(1,100) frames=0%25{}", tt.allocator)) == .bad);
    try tt.expect((try parse("keyframes easing=spring(0,100,10) frames=0%25{}", tt.allocator)) == .bad);
    try tt.expect((try parse("keyframes easing=spring(1,100,10) frames=0%25{opacity:0}50%25{}", tt.allocator)) == .bad);
}
