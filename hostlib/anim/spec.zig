//! The spec text of an animation (docs/MOBILE_ANIMATION_DESIGN.md 6): the parser and the value of
//! a field at a position of the frames. Wire:
//!
//!   keyframes duration=D delay=D easing=E [stagger=MS] [repeat=N|forever] [alternate=1] frames=F [always] [global]
//!   pose duration=D delay=D easing=E frames=100%25{...} [always]
//!   os android=SPEC ios=SPEC [always] [global]
//!
//! A value is encoded as `AnimSpec.encode` does (`%XX`). `F` is `T%{DECLS}...`, `T` 0 to 100; a
//! declaration is `opacity:N` or `transform:FN FN...` with `translate(dx,dy)`, `shift(mx,my)`,
//! `scale(sx,sy)`, `rotate(deg)`. A frame names what differs from the own state; a missing `0%`
//! or `100%` frame is the own state. `E` is `linear`, `cubic-bezier(x1,y1,x2,y2)` or
//! `spring(mass,stiffness,damping)`; a spring has no duration and only the frames 0% and 100%.
//!
//! The text comes from the app: no text may stop the process. The macOS test host parses its
//! layer specs here too, with `Rules.macos`.
const std = @import("std");
const Allocator = std.mem.Allocator;
pub const curve = @import("curve.zig");

/// The fields of a frame, in `MobileAnim.Frame` order.
pub const Prop = enum(u3) { opacity, dx, dy, mx, my, sx, sy, rotate };
pub const N = 8;
pub const Values = [N]f64;
/// The own state of a node.
pub const OWN = Values{ 1, 0, 0, 0, 0, 1, 1, 0 };

pub const Frame = struct { t: f64, v: [N]?f64 = @splat(null) };

pub const Timing = union(enum) {
    linear,
    /// x1, y1, x2, y2.
    bezier: [4]f64,
    /// Mass, stiffness, damping.
    spring: [3]f64,
};

pub const Spec = struct {
    /// `pose`: a `pose` value, one frame at 100 %.
    kind: enum { keyframes, pose } = .keyframes,
    /// For a spring: its settling time.
    duration_ms: f64,
    delay_ms: f64 = 0,
    stagger_ms: f64 = 0,
    /// Plays of a `repeat=N`; 0 is `repeat=forever`.
    repeat: u32 = 1,
    alternate: bool = false,
    timing: Timing = .linear,
    frames: []Frame = &.{},
    always: bool = false,
    global: bool = false,
};

pub const Os = enum { android, ios };

/// What a host accepts.
pub const Rules = struct {
    os: Os = .android,
    /// The words `pose`, `os`, `stagger`, `repeat` and `alternate`.
    words: bool = true,
    /// A text must be UTF-8, and each `%` of a value needs two hex digits.
    strict: bool = true,
    /// Duration, delay and stagger in ms.
    max_ms: u32 = 600_000,
    /// `repeat=N`.
    max_repeat: u32 = 1_000_000,
    max_frames: usize = 64,
    /// Bytes of a text.
    max_len: usize = 64 * 1024,
    /// The largest size of a number; a spring's mass and stiffness are at least 1 / this.
    max_abs: f64 = 1e9,
    /// The x values of a Bezier are 0 to 1 (as in CSS); outside, time goes backwards.
    unit_x: bool = true,

    /// The macOS player: only `keyframes`, with no limits.
    pub const macos = Rules{ .words = false, .strict = false, .max_ms = std.math.maxInt(u32), .max_frames = std.math.maxInt(usize), .max_len = std.math.maxInt(usize), .max_abs = std.math.inf(f64), .unit_x = false };
};

/// Why a spec does not play.
pub const Reason = enum {
    empty,
    unknown_kind,
    bad_time,
    bad_stagger,
    bad_spring,
    spring_range,
    unknown_easing,
    no_frames,
    empty_frames,
    frame_percent,
    frame_time,
    frame_open,
    frame_close,
    no_colon,
    bad_number,
    bad_translate,
    bad_shift,
    bad_scale,
    bad_rotate,
    unknown_function,
    unknown_property,
    frame_order,
    too_many_frames,
    spring_frames,
    bad_pose,
    too_long,
    bad_repeat,
    bad_utf8,
    bad_escape,
    no_room,
    bad_os,
    no_memory,

    pub fn text(r: Reason) []const u8 {
        return switch (r) {
            .empty => "an empty spec",
            .unknown_kind => "an unknown kind (keyframes, pose, os)",
            .bad_time => "a bad duration or delay",
            .bad_stagger => "a bad stagger",
            .bad_spring => "a bad spring (spring(mass,stiffness,damping))",
            .spring_range => "a spring takes a positive mass and stiffness and a damping of 0 or more",
            .unknown_easing => "an unknown easing (linear or cubic-bezier(x1,y1,x2,y2))",
            .no_frames => "no frames=",
            .empty_frames => "no frames",
            .frame_percent => "a frame without %",
            .frame_time => "a bad frame time",
            .frame_open => "a frame without {",
            .frame_close => "a frame without }",
            .no_colon => "a declaration without :",
            .bad_number => "a bad number",
            .bad_translate => "a bad translate",
            .bad_shift => "a bad shift",
            .bad_scale => "a bad scale",
            .bad_rotate => "a bad rotate",
            .unknown_function => "an unknown transform function (translate, shift, scale, rotate)",
            .unknown_property => "an unknown property (opacity, transform)",
            .frame_order => "frames out of order",
            .too_many_frames => "more than 64 frames",
            .spring_frames => "a spring plays between two states: frames 0% and 100% only",
            .bad_pose => "a pose has one frame, 100%",
            .too_long => "longer than 64 KB",
            .bad_repeat => "a bad repeat (repeat=N or forever, alternate=1)",
            .bad_utf8 => "text that is not UTF-8",
            .bad_escape => "a % without two hex digits",
            .no_room => "the output list is too small",
            .bad_os => "an unknown OS",
            .no_memory => "no memory for the parse",
        };
    }
};

pub const Parsed = union(enum) {
    /// Owns its frames.
    ok: Spec,
    /// `os` with no spec for this OS: the author's choice, not an error.
    none,
    bad: Reason,
};

const Error = Allocator.Error || error{Bad};

/// Parse a spec text. `ok` owns its frames (gpa).
pub fn parse(text: []const u8, rules: Rules, gpa: Allocator) Allocator.Error!Parsed {
    if (text.len > rules.max_len) return .{ .bad = .too_long };
    if (rules.strict and !std.unicode.utf8ValidateSlice(text)) return .{ .bad = .bad_utf8 };
    var p = Parser{ .gpa = gpa, .rules = rules };
    const got = p.spec(text, true) catch |e| switch (e) {
        error.Bad => return .{ .bad = p.why },
        error.OutOfMemory => return error.OutOfMemory,
    };
    return if (got) |s| .{ .ok = s } else .none;
}

const Parser = struct {
    gpa: Allocator,
    rules: Rules,
    why: Reason = .empty,

    fn fail(p: *Parser, why: Reason) error{Bad} {
        p.why = why;
        return error.Bad;
    }

    fn spec(p: *Parser, text: []const u8, top: bool) Error!?Spec {
        var it = std.mem.tokenizeScalar(u8, text, ' ');
        const kind = it.next() orelse return p.fail(.empty);
        if (p.rules.words and top and std.mem.eql(u8, kind, "os")) return p.perOs(&it);
        var s = Spec{ .duration_ms = 400 };
        if (p.rules.words and std.mem.eql(u8, kind, "pose")) {
            s.kind = .pose;
            s.duration_ms = 300;
        } else if (!std.mem.eql(u8, kind, "keyframes")) return p.fail(.unknown_kind);
        var frames: ?[]Frame = null;
        errdefer if (frames) |f| p.gpa.free(f);
        while (it.next()) |tok| {
            if (flag(tok, &s)) continue;
            const eq = std.mem.indexOfScalar(u8, tok, '=') orelse continue;
            const name = tok[0..eq];
            const v = try p.decoded(tok[eq + 1 ..]);
            defer p.gpa.free(v);
            if (std.mem.eql(u8, name, "duration")) {
                s.duration_ms = try p.millis(v, .bad_time);
            } else if (std.mem.eql(u8, name, "delay")) {
                s.delay_ms = try p.millis(v, .bad_time);
            } else if (p.rules.words and std.mem.eql(u8, name, "stagger")) {
                s.stagger_ms = try p.millis(v, .bad_stagger);
            } else if (p.rules.words and std.mem.eql(u8, name, "repeat")) {
                s.repeat = try p.repeat(v);
            } else if (p.rules.words and std.mem.eql(u8, name, "alternate")) {
                s.alternate = try p.alternate(v);
            } else if (std.mem.eql(u8, name, "easing")) {
                s.timing = try p.easing(v);
            } else if (std.mem.eql(u8, name, "frames")) {
                if (frames) |f| p.gpa.free(f);
                frames = null;
                frames = try p.framesOf(v);
            }
        }
        s.frames = frames orelse return p.fail(.no_frames);
        if (s.kind == .pose and (s.frames.len != 1 or s.frames[0].t != 1)) return p.fail(.bad_pose);
        switch (s.timing) {
            .spring => |sp| {
                for (s.frames) |f| if (f.t != 0 and f.t != 1) return p.fail(.spring_frames);
                s.duration_ms = curve.settle(sp);
            },
            else => {},
        }
        return s;
    }

    /// `android=SPEC ios=SPEC [always] [global]`: the spec of this OS.
    fn perOs(p: *Parser, it: *std.mem.TokenIterator(u8, .scalar)) Error!?Spec {
        var outer = Spec{ .duration_ms = 0 };
        var mine: ?[]const u8 = null;
        while (it.next()) |tok| {
            if (flag(tok, &outer)) continue;
            const eq = std.mem.indexOfScalar(u8, tok, '=') orelse continue;
            if (std.mem.eql(u8, tok[0..eq], @tagName(p.rules.os))) mine = tok[eq + 1 ..];
        }
        const text = try p.decoded(mine orelse return null);
        defer p.gpa.free(text);
        var s = (try p.spec(text, false)) orelse return null;
        s.always = s.always or outer.always;
        s.global = s.global or outer.global;
        return s;
    }

    fn flag(tok: []const u8, s: *Spec) bool {
        if (std.mem.eql(u8, tok, "always")) s.always = true else if (std.mem.eql(u8, tok, "global")) s.global = true else return false;
        return true;
    }

    fn millis(p: *Parser, v: []const u8, why: Reason) error{Bad}!f64 {
        const ms = std.fmt.parseInt(u32, v, 10) catch return p.fail(why);
        if (ms > p.rules.max_ms) return p.fail(why);
        return @floatFromInt(ms);
    }

    /// `N` (1 or more) or `forever` (0).
    fn repeat(p: *Parser, v: []const u8) error{Bad}!u32 {
        if (std.mem.eql(u8, v, "forever")) return 0;
        const n = std.fmt.parseInt(u32, v, 10) catch return p.fail(.bad_repeat);
        if (n < 1 or n > p.rules.max_repeat) return p.fail(.bad_repeat);
        return n;
    }

    fn alternate(p: *Parser, v: []const u8) error{Bad}!bool {
        if (std.mem.eql(u8, v, "1")) return true;
        if (std.mem.eql(u8, v, "0")) return false;
        return p.fail(.bad_repeat);
    }

    /// The value of a field with its `%XX` undone. In a strict parse a `%` needs two hex digits.
    fn decoded(p: *Parser, s: []const u8) Error![]u8 {
        if (p.rules.strict) {
            var i: usize = 0;
            while (std.mem.indexOfScalarPos(u8, s, i, '%')) |at| {
                if (at + 3 > s.len or !std.ascii.isHex(s[at + 1]) or !std.ascii.isHex(s[at + 2])) return p.fail(.bad_escape);
                i = at + 3;
            }
        }
        const out = try decode(s, p.gpa);
        if (p.rules.strict and !std.unicode.utf8ValidateSlice(out)) {
            p.gpa.free(out);
            return p.fail(.bad_utf8);
        }
        return out;
    }

    fn easing(p: *Parser, v: []const u8) error{Bad}!Timing {
        var sp: [3]f64 = undefined;
        if (try p.args(v, "spring", &sp, .bad_spring)) {
            const least = 1 / p.rules.max_abs;
            if (!(sp[0] > 0 and sp[1] > 0 and sp[2] >= 0 and sp[0] >= least and sp[1] >= least)) return p.fail(.spring_range);
            return .{ .spring = sp };
        }
        if (std.mem.eql(u8, v, "linear")) return .linear;
        var b: [4]f64 = undefined;
        if (!try p.args(v, "cubic-bezier", &b, .unknown_easing)) return p.fail(.unknown_easing);
        if (p.rules.unit_x and !(b[0] >= 0 and b[0] <= 1 and b[2] >= 0 and b[2] <= 1)) return p.fail(.unknown_easing);
        return .{ .bezier = b };
    }

    /// A finite number within the limits (`nan` and `1e999` are not).
    fn num(p: *Parser, s: []const u8, why: Reason) error{Bad}!f64 {
        const x = std.fmt.parseFloat(f64, std.mem.trim(u8, s, " ")) catch return p.fail(why);
        if (!(@abs(x) <= p.rules.max_abs)) return p.fail(why);
        return x;
    }

    /// `NAME(a,b)` or `NAME(a)`: the arguments. False: another name.
    fn args(p: *Parser, f: []const u8, name: []const u8, out: []f64, why: Reason) error{Bad}!bool {
        if (!std.mem.startsWith(u8, f, name) or f.len < name.len + 2 or f[name.len] != '(' or f[f.len - 1] != ')') return false;
        var it = std.mem.splitScalar(u8, f[name.len + 1 .. f.len - 1], ',');
        var k: usize = 0;
        while (it.next()) |a| : (k += 1) {
            if (k >= out.len) return p.fail(why);
            out[k] = try p.num(a, why);
        }
        if (k != out.len) return p.fail(why);
        return true;
    }

    fn framesOf(p: *Parser, body: []const u8) Error![]Frame {
        var list: std.ArrayList(Frame) = .empty;
        errdefer list.deinit(p.gpa);
        var i: usize = 0;
        while (i < body.len) {
            const pct = std.mem.indexOfScalarPos(u8, body, i, '%') orelse return p.fail(.frame_percent);
            const t = try p.num(body[i..pct], .frame_time);
            if (pct + 1 >= body.len or body[pct + 1] != '{') return p.fail(.frame_open);
            const close = std.mem.indexOfScalarPos(u8, body, pct + 2, '}') orelse return p.fail(.frame_close);
            var f = Frame{ .t = std.math.clamp(t / 100, 0, 1) };
            var decls = std.mem.splitScalar(u8, body[pct + 2 .. close], ';');
            while (decls.next()) |d| {
                if (d.len == 0) continue;
                const colon = std.mem.indexOfScalar(u8, d, ':') orelse return p.fail(.no_colon);
                try p.declaration(d[0..colon], d[colon + 1 ..], &f);
            }
            if (list.items.len > 0 and f.t < list.items[list.items.len - 1].t) return p.fail(.frame_order);
            if (list.items.len >= p.rules.max_frames) return p.fail(.too_many_frames);
            try list.append(p.gpa, f);
            i = close + 1;
        }
        if (list.items.len == 0) return p.fail(.empty_frames);
        return list.toOwnedSlice(p.gpa);
    }

    fn declaration(p: *Parser, name: []const u8, value: []const u8, f: *Frame) error{Bad}!void {
        if (std.mem.eql(u8, name, "opacity")) {
            f.v[0] = try p.num(value, .bad_number);
            return;
        }
        if (!std.mem.eql(u8, name, "transform")) return p.fail(.unknown_property);
        var fns = std.mem.tokenizeScalar(u8, value, ' ');
        while (fns.next()) |fname| {
            var two: [2]f64 = undefined;
            var one: [1]f64 = undefined;
            if (try p.args(fname, "translate", &two, .bad_translate)) {
                f.v[1] = two[0];
                f.v[2] = two[1];
            } else if (try p.args(fname, "shift", &two, .bad_shift)) {
                f.v[3] = two[0];
                f.v[4] = two[1];
            } else if (try p.args(fname, "scale", &two, .bad_scale)) {
                f.v[5] = two[0];
                f.v[6] = two[1];
            } else if (try p.args(fname, "rotate", &one, .bad_rotate)) {
                f.v[7] = one[0];
            } else return p.fail(.unknown_function);
        }
    }
};

fn decode(s: []const u8, gpa: Allocator) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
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

/// The eased position at linear progress `p` (0 to 1) of a curve. A spring is not a curve: linear.
pub fn ease(timing: Timing, p: f64) f64 {
    return switch (timing) {
        .bezier => |b| curve.bezier(b, p),
        else => p,
    };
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

/// Every field at position `pos`.
pub fn sampleAll(frames: []const Frame, pos: f64) Values {
    var v: Values = undefined;
    for (&v, 0..) |*x, k| x.* = sample(frames, k, pos);
    return v;
}

/// The fields `ms` milliseconds after the begin (the delay counts from it): an enter (`out` false)
/// goes from frame 0% to 100%, an exit the other way. With `kind` `state`: from the own state to
/// the state. Past the end: the last frame. Not bounded: opacity can pass 1 with an overshoot.
pub fn valuesAt(s: *const Spec, out: bool, ms: f64) Values {
    const t = ms - s.delay_ms;
    const e = if (t >= s.duration_ms) 1 else if (!(t > 0)) 0 else switch (s.timing) {
        .spring => |q| curve.springAt(q, t / 1000),
        else => ease(s.timing, t / s.duration_ms),
    };
    return sampleAll(s.frames, if (out) 1 - e else e);
}

/// One play on a track (docs/MOBILE_ANIMATION_DESIGN.md 6.1): at `begin` the target becomes `to`,
/// and the drawn value follows with the timing after `delay`.
pub const TrackPlay = struct { begin_ms: f64, delay_ms: f64 = 0, to: f64, timing: Timing = .linear, duration_ms: f64 };

/// The drawn value of a track at `ms`: it starts at `base`, and from the oldest play that has begun to
/// the newest `v = v + (to - v) * progress` (0 to 1; a spring can pass 1). No play stops another one.
pub fn trackAt(base: f64, plays: []const TrackPlay, ms: f64) f64 {
    var v = base;
    for (plays) |q| {
        if (ms < q.begin_ms) continue;
        const t = ms - q.begin_ms - q.delay_ms;
        const e = if (t >= q.duration_ms) 1 else if (!(t > 0)) 0 else switch (q.timing) {
            .spring => |sp| curve.springAt(sp, t / 1000),
            else => ease(q.timing, t / q.duration_ms),
        };
        v += (q.to - v) * e;
    }
    return v;
}
