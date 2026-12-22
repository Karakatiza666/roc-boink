//! The keyframe evaluator of the macOS animation wire (`packages/macos/MacAnim.roc`) for the
//! Linux test host (step M16): the values Core Animation gives a layer at a time, computed
//! from the spec text, so a spec's `expect-anim` lines pass on Linux and on the Mac runner
//! alike. Test-only: `linux_host.zig` imports it, the Swift library (`root.zig`) does not.
//!
//! - **Wire**: `keyframes duration=D delay=D easing=E [repeat=N|forever] [alternate=1] frames=F [always] [global]`, values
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
//!   The same rule as the DVUI player (`platforms/dvui/host/tween.zig`).
//! - **Passes** (K5, `play:`): `passAt` and `repeatCount`, the rule of `repeatCount` and
//!   `autoreverses` of Core Animation.
//!
//! The parser of `keyframes`, the Bezier, the spring and the sampling are shared with the
//! mobile hosts (`hostlib/anim/spec.zig`, module `anim_spec`). This file keeps the macOS kinds `row`,
//! `swap` and `disclose`.
const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("anim_spec");

/// The fields of a frame, in `MacAnim.Frame` order.
pub const Prop = core.Prop;
pub const N = core.N;
/// The own state of a layer.
pub const OWN = core.OWN;
pub const Frame = core.Frame;
pub const springAt = core.curve.springAt;
pub const settle = core.curve.settle;
pub const bezier = core.curve.bezier;
pub const sample = core.sample;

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
    /// The passes of a `play:` (`repeat=N`, K5); 0 is `repeat=forever`. Only `play:` reads them.
    repeat: u32 = 1,
    alternate: bool = false,
};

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

/// Parse a spec text. `ok` owns its frames (gpa).
pub fn parse(text: []const u8, gpa: Allocator) Allocator.Error!Parsed {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    const kind = it.next() orelse return .{ .bad = "an empty spec" };
    if (std.mem.eql(u8, kind, "row")) return parseRow(text);
    if (std.mem.eql(u8, kind, "swap")) return parseSwap(text);
    if (std.mem.eql(u8, kind, "disclose")) return parseDisclose(text);
    const s = switch (try core.parse(text, .macos, gpa)) {
        .ok => |s| s,
        .none => unreachable, // only `os` gives it, and `.macos` has no `os`
        .bad => |why| return .{ .bad = switch (why) {
            .unknown_kind => "only keyframes specs play on macOS (macos.MacAnim)",
            .unknown_function => "an unknown transform function (translate, shift, scale, rotate play on macOS)",
            .unknown_property => "an unknown property (opacity and transform play on macOS)",
            else => why.text(),
        } },
    };
    // `repeat=N|forever` and `alternate=1` (K5): the shared parser reads them only with the
    // mobile words, so they are read here.
    var repeat: u32 = 1;
    var alternate = false;
    var words = std.mem.tokenizeScalar(u8, text, ' ');
    while (words.next()) |tok| {
        if (std.mem.startsWith(u8, tok, "repeat=")) {
            const v = tok["repeat=".len..];
            repeat = if (std.mem.eql(u8, v, "forever")) 0 else std.fmt.parseInt(u32, v, 10) catch 0;
            if (repeat == 0 and !std.mem.eql(u8, v, "forever")) {
                gpa.free(s.frames);
                return .{ .bad = "a bad repeat (repeat=N or forever, alternate=1)" };
            }
        } else if (std.mem.eql(u8, tok, "alternate=1")) {
            alternate = true;
        } else if (std.mem.startsWith(u8, tok, "alternate=") and !std.mem.eql(u8, tok, "alternate=0")) {
            gpa.free(s.frames);
            return .{ .bad = "a bad repeat (repeat=N or forever, alternate=1)" };
        }
    }
    return .{ .ok = .{
        .repeat = repeat,
        .alternate = alternate,
        .duration_ms = s.duration_ms,
        .delay_ms = s.delay_ms,
        .bezier = if (s.timing == .bezier) s.timing.bezier else null,
        .spring = if (s.timing == .spring) s.timing.spring else null,
        .frames = s.frames,
        .always = s.always,
        .global = s.global,
    } };
}

pub fn ease(spec: *const Spec, p: f64) f64 {
    return if (spec.bezier) |b| bezier(b, p) else p;
}

pub const Side = enum { in, out };

/// The eased progress of `spec` at linear progress `p`: the Bezier, or the spring's displacement.
pub fn easeAt(spec: *const Spec, p: f64) f64 {
    return if (spec.spring) |sp| springAt(sp, p * spec.duration_ms / 1000) else ease(spec, p);
}

/// The linear progress of the play `to` from which it goes on at the value that the play `from`
/// (at its linear progress `p`) draws now. An intro is at position `e` of the frames and an
/// outro at `1 - e`, so a turn from one side to the other keeps the position when
/// `easeAt(to, p0) = 1 - easeAt(from, p)`. For a symmetric easing this is `p0 = 1 - p`.
pub fn turn(from: *const Spec, p: f64, to: *const Spec) f64 {
    const want = 1 - easeAt(from, p);
    if (to.spring == null and to.bezier == null) return std.math.clamp(want, 0, 1);
    // The first progress where the curve of `to` reaches `want`: a scan, then a bisection. A
    // curve that never reaches it (a spring that has not settled) gives its nearest sample.
    const n: f64 = 128;
    var best: f64 = 0;
    var best_err: f64 = std.math.inf(f64);
    var prev_e = easeAt(to, 0);
    if (@abs(prev_e - want) < 1e-9) return 0;
    for (1..129) |i| {
        const q = @as(f64, @floatFromInt(i)) / n;
        const e = easeAt(to, q);
        if ((prev_e - want) * (e - want) <= 0) {
            var lo = q - 1.0 / n;
            var hi = q;
            for (0..50) |_| {
                const mid = (lo + hi) / 2;
                if ((easeAt(to, lo) - want) * (easeAt(to, mid) - want) <= 0) hi = mid else lo = mid;
            }
            const r = (lo + hi) / 2;
            return if (r > 1 - 1e-7) 1 else r;
        }
        if (@abs(e - want) < best_err) {
            best_err = @abs(e - want);
            best = q;
        }
        prev_e = e;
    }
    return best;
}

/// The fields at linear progress `p` (0 to 1) of a play on side `side`.
pub fn values(spec: *const Spec, side: Side, p: f64) [N]f64 {
    // A play with no frames (a disclosure) leaves the layer in its own state.
    if (spec.frames.len == 0) return OWN;
    const e = easeAt(spec, p);
    const pos = if (side == .in) e else 1 - e;
    var v: [N]f64 = undefined;
    for (&v, 0..) |*x, k| x.* = sample(spec.frames, k, pos);
    return v;
}

/// Why a `play:` of `spec` does not play (K5), or null: a duration of 0 has no pass, and a
/// spring plays one pass only.
pub fn playRefusal(spec: *const Spec) ?[]const u8 {
    if (spec.row != null or spec.swap != null or spec.disclose) return "only keyframes play in play:";
    if (spec.spring != null and (spec.repeat != 1 or spec.alternate)) return "a spring with repeat or alternate is not played";
    if (spec.duration_ms <= 0) return "a play of 0 ms is not played";
    return null;
}

/// The linear progress in its pass of a `play:` at `ms` after its start (K5), as Core Animation
/// plays one animation with `repeatCount` and `autoreverses`: the delay once (no fill: the own
/// state), then cycles of one pass, or of a pass and its pass back with `alternate`, for
/// `repeatCount` cycles. null: in the delay or after the end, the own state.
pub fn passAt(spec: *const Spec, ms: f64) ?f64 {
    const e = ms - spec.delay_ms;
    const d = spec.duration_ms;
    if (e < 0 or d <= 0) return null;
    const cycle = if (spec.alternate) 2 * d else d;
    if (e >= repeatCount(spec) * cycle) return null;
    const c = @mod(e, cycle);
    return if (c < d) c / d else 1 - (c - d) / d;
}

/// The `repeatCount` of Core Animation for a `play:`: passes, or forever (`inf`). With
/// `autoreverses` a count is a pass and its pass back, so it is half the passes.
pub fn repeatCount(spec: *const Spec) f64 {
    if (spec.repeat == 0) return std.math.inf(f64);
    const n: f64 = @floatFromInt(spec.repeat);
    return if (spec.alternate) n / 2 else n; // (repeat-count-mutant)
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

/// The drawn position of a play: its first field's value, as `expect-anim` reads it.
fn drawn(spec: *const Spec, side: Side, p: f64) f64 {
    return values(spec, side, p)[0];
}

test "turn: the drawn value goes on at the turn, for OutCubic, a spring and three frames" {
    const cubic = (try parse("keyframes duration=200 easing=cubic-bezier(0.215,0.61,0.355,1) frames=0%25{opacity:0}", tt.allocator)).ok;
    defer tt.allocator.free(cubic.frames);
    const keys = (try parse("keyframes duration=200 easing=cubic-bezier(0.215,0.61,0.355,1) frames=0%25{opacity:0}50%25{opacity:0.8}100%25{}", tt.allocator)).ok;
    defer tt.allocator.free(keys.frames);
    const spring = (try parse("keyframes easing=spring(1,100,15) frames=0%25{opacity:0}", tt.allocator)).ok;
    defer tt.allocator.free(spring.frames);
    const lin = (try parse("keyframes duration=200 easing=linear frames=0%25{opacity:0}", tt.allocator)).ok;
    defer tt.allocator.free(lin.frames);
    // OutCubic: the old rule `1 - p` jumped at 25 % (the bezier is not symmetric).
    try tt.expect(@abs(drawn(&cubic, .in, 0.25) - drawn(&cubic, .out, 0.75)) > 0.3);
    for ([_]*const Spec{ &cubic, &keys, &spring }) |sp| {
        for ([_]f64{ 0.05, 0.25, 0.5, 0.8 }) |p| {
            // An intro turned into an outro, and an outro into an intro.
            // A spring past its target (an overshoot) has no match on the way back: the nearest.
            const tol: f64 = if (easeAt(sp, p) > 1) 0.05 else 1e-6;
            try tt.expectApproxEqAbs(drawn(sp, .in, p), drawn(sp, .out, turn(sp, p, sp)), tol);
            try tt.expectApproxEqAbs(drawn(sp, .out, p), drawn(sp, .in, turn(sp, p, sp)), tol);
        }
    }
    // Different specs for in: and out: the new play takes its own easing.
    try tt.expectApproxEqAbs(drawn(&cubic, .in, 0.25), drawn(&lin, .out, turn(&cubic, 0.25, &lin)), 1e-6);
    try tt.expectApproxEqAbs(drawn(&lin, .out, 0.25), drawn(&spring, .in, turn(&lin, 0.25, &spring)), 1e-3);
    // A second and a third turn in a row never jump.
    var p: f64 = 0.25;
    var side: Side = .in;
    for (0..3) |_| {
        const q = turn(&cubic, p, &cubic);
        const now: Side = if (side == .in) .out else .in;
        try tt.expectApproxEqAbs(drawn(&cubic, side, p), drawn(&cubic, now, q), 1e-6);
        p = @min(q + 0.1, 1);
        side = now;
    }
    // A symmetric easing keeps the old rule; the ends stay the ends (no delay skipped at 0).
    try tt.expectApproxEqAbs(@as(f64, 0.75), turn(&lin, 0.25, &lin), 1e-12);
    try tt.expectEqual(@as(f64, 0), turn(&cubic, 1, &cubic));
    try tt.expectEqual(@as(f64, 1), turn(&cubic, 0, &cubic));
}

test "play: the passes, the repeat count of Core Animation, what does not play" {
    const pulse = (try parse("keyframes duration=100 delay=20 easing=linear repeat=3 alternate=1 frames=0%25{opacity:0.4}", tt.allocator)).ok;
    defer tt.allocator.free(pulse.frames);
    try tt.expect(pulse.repeat == 3 and pulse.alternate);
    // A count is a pass and its pass back: 3 passes are 1.5 counts.
    try tt.expectEqual(@as(f64, 1.5), repeatCount(&pulse));
    try tt.expectEqual(@as(?f64, null), passAt(&pulse, 10)); // the delay
    try tt.expectApproxEqAbs(@as(f64, 0.25), passAt(&pulse, 45).?, 1e-9);
    try tt.expectApproxEqAbs(@as(f64, 0.75), passAt(&pulse, 145).?, 1e-9); // the pass back
    try tt.expectApproxEqAbs(@as(f64, 0.25), passAt(&pulse, 245).?, 1e-9);
    try tt.expectEqual(@as(?f64, null), passAt(&pulse, 320)); // after the third pass
    const ever = (try parse("keyframes duration=100 delay=0 easing=linear repeat=forever frames=0%25{opacity:0}", tt.allocator)).ok;
    defer tt.allocator.free(ever.frames);
    try tt.expect(ever.repeat == 0 and !ever.alternate and std.math.isInf(repeatCount(&ever)));
    try tt.expectApproxEqAbs(@as(f64, 0.5), passAt(&ever, 100050).?, 1e-9);
    try tt.expect(playRefusal(&ever) == null);
    try tt.expect((try parse("keyframes duration=100 repeat=0 frames=0%25{}", tt.allocator)) == .bad);
    try tt.expect((try parse("keyframes duration=100 alternate=2 frames=0%25{}", tt.allocator)) == .bad);
    const zero = (try parse("keyframes duration=0 repeat=forever frames=0%25{opacity:0}", tt.allocator)).ok;
    defer tt.allocator.free(zero.frames);
    try tt.expect(playRefusal(&zero) != null);
    const spring = (try parse("keyframes easing=spring(1,100,10) repeat=2 frames=0%25{opacity:0}", tt.allocator)).ok;
    defer tt.allocator.free(spring.frames);
    try tt.expect(playRefusal(&spring) != null);
    const row = (try parse("row effect=fade", tt.allocator)).ok;
    try tt.expect(playRefusal(&row) != null);
}
