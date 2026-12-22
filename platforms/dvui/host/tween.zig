//! The tween player of the DVUI host (docs/ANIMATION_ENGINES.md E8, `dvui.Tween`; step E8c).
//! Pure state, no DVUI import: the headless host and the DVUI walk use the same code and get
//! the same numbers. The tree (`tree.zig`) owns one `Player`; the engine's animation hooks
//! (`intro`, `leave`, `revive`, `flip`) reach it through the tree, and the caller gives the
//! clock.
//!
//! - **Spec** (`parse`): the wire of `packages/dvui/Tween.roc`,
//!   `tween duration=D delay=D easing=WORD [repeat=N|forever] [alternate=1] frames=F [always]
//!   [global]`, values encoded as
//!   `AnimSpec.encode` does (`%XX`). `F` is `T%{name:value;...}...`, `T` 0 to 100; a frame
//!   names only the properties that differ from the node's own state. Any other kind (`css`),
//!   no `frames=`, an unknown property or easing word: the spec does not play, and the tree
//!   reports the reason once per distinct text (a check line). Unknown `name=value` fields are
//!   skipped (a newer Roc side may add some).
//! - **Easing**: the 11 words of `Tween.Easing`, the formulas of DVUI's `src/easing.zig`
//!   copied (`easing` below), so the headless host needs no DVUI. The DVUI build checks at
//!   compile time that each word still names a `dvui.easing` function (`widgets3.zig`).
//! - **Play** (one per node): its spec, its side (`in` or `out`), the clock time of progress
//!   0 (`t0`, set at the first `tick` after the hook, so a play started between frames
//!   begins with the next frame) and the progress it starts from (`p0`: 0, or where the
//!   reversed play was).
//! - **Values** (`values`): `p = clamp((now - t0 - delay) / duration, 0, 1)`, `e = ease(p)`;
//!   an intro is at position `e` of the frames, an outro at `1 - e` (the frames mirrored);
//!   each property is interpolated linearly between the two frames around the position (a
//!   missing `0%` or `100%` frame is the own state; an easing past 0 or 1, as `outBack`,
//!   extrapolates the end segment). `dx += mx * fx`, `dy += my * fy` (the FLIP delta, E8e).
//! - **FLIP** (`flip`, E8e): an item moved from the place it was drawn at to a new one plays
//!   its `data-boink-animate` spec (`Tween.flip`: `0%{mx:1;my:1}`) as an intro with the delta
//!   `old - new`: drawn at its old place first, at its own place at the end. A move during
//!   the play starts a new play from where it is drawn (the old place includes the offset).
//!   One play per node: a node that plays an intro or an outro does not FLIP.
//! - **Ends** (`tick`): an intro play goes at `p == 1`; an outro play goes too, and when it
//!   was the last outro play of its leaving block, the block is given back (`left`), so the
//!   engine removes its nodes. A leaving block with no play (no spec, reduced motion) is
//!   given back at the next tick.
//! - **Loop** (`play:`, `loop`; docs/KEYFRAMES_DESIGN.md 2): a list of its own beside the plays,
//!   one per node, from the node's clone to its free. `delay` once, then `repeat` passes of the
//!   frames (`alternate`: each second one back), then it goes: the own state. No hook of `in:`,
//!   `out:` or FLIP touches it; the values multiply (alpha, height, width) and add (dx, dy) with
//!   the play's. Reduced motion without `always`: a finite loop ends, a forever one is parked and
//!   starts at pass 1 when the setting goes off.
//! - **Reversal**: an outro over a running intro, or a revival over a running outro, goes on
//!   from the drawn position (`turn`, D3): the progress `p0` where the new spec's easing gives
//!   `1 - e` of the old one's. It is `1 - p` for a symmetric easing only.
//! - **Reduced motion** (`reduced`): a spec without `always` does not play: an intro shows
//!   the own state at once, a leave gives its block back at the next tick, and a running
//!   play ends at the next tick.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const NONE: u32 = std.math.maxInt(u32);

/// The properties of a frame, in the wire's field order.
pub const Prop = enum(u3) { alpha, dx, dy, mx, my, height, width };
const N_PROPS = 7;
/// The own state of a node (the default of each `Tween.Frame` field).
const OWN = [N_PROPS]f32{ 1, 0, 0, 0, 0, 1, 1 };

pub const Frame = struct {
    /// 0 to 1.
    t: f32,
    /// Null: the own state.
    v: [N_PROPS]?f32 = @splat(null),
};

pub const Ease = *const fn (f32) f32;

/// The easing functions of `Tween.Easing`, by wire word: the formulas of DVUI's
/// `src/easing.zig`.
pub const easing = struct {
    pub fn linear(t: f32) f32 {
        return t;
    }
    pub fn inQuad(t: f32) f32 {
        return t * t;
    }
    pub fn outQuad(t: f32) f32 {
        return 1 - inQuad(1 - t);
    }
    pub fn inOutQuad(t: f32) f32 {
        if (t < 0.5) return inQuad(t * 2) / 2;
        return 1 - inQuad((1 - t) * 2) / 2;
    }
    pub fn inCubic(t: f32) f32 {
        return t * t * t;
    }
    pub fn outCubic(t: f32) f32 {
        return 1 - inCubic(1 - t);
    }
    pub fn inOutCubic(t: f32) f32 {
        if (t < 0.5) return inCubic(t * 2) / 2;
        return 1 - inCubic((1 - t) * 2) / 2;
    }
    pub fn inSine(t: f32) f32 {
        return 1 - std.math.cos(t * std.math.pi / 2);
    }
    pub fn outSine(t: f32) f32 {
        return std.math.sin(t * std.math.pi / 2);
    }
    pub fn inOutSine(t: f32) f32 {
        return (std.math.cos(t * std.math.pi) - 1) / -2;
    }
    fn inBack(t: f32) f32 {
        const s: f32 = 1.70158;
        return t * t * ((s + 1) * t - s);
    }
    pub fn outBack(t: f32) f32 {
        return 1 - inBack(1 - t);
    }
};

/// The wire words of `Tween.Easing` (each a function of `easing` and of `dvui.easing`).
pub const words = [_][]const u8{ "linear", "inQuad", "outQuad", "inOutQuad", "inCubic", "outCubic", "inOutCubic", "inSine", "outSine", "inOutSine", "outBack" };

fn easeOf(word: []const u8) ?Ease {
    inline for (words) |w| if (std.mem.eql(u8, w, word)) return &@field(easing, w);
    return null;
}

pub const Spec = struct {
    duration_ns: i64,
    delay_ns: i64,
    ease: Ease,
    /// In `t` order (gpa).
    frames: []Frame,
    /// Plays under reduced motion too.
    always: bool,
    /// Also plays when a block around the node mounts or leaves.
    global: bool,
    /// The passes of a `play:`; 0: forever.
    repeat: u32 = 1,
    /// Each second pass of a `play:` plays back.
    alternate: bool = false,
};

pub const Parsed = union(enum) { ok: Spec, bad: []const u8 };

/// `%XX` decoded into `out`.
fn decode(s: []const u8, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
    out.clearRetainingCapacity();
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
}

/// The frames body `T%{name:value;...}...` (decoded). `error.Bad`: a syntax error, an
/// unknown property or a bad number (`why` says which).
fn parseFrames(body: []const u8, gpa: Allocator, why: *[]const u8) (Allocator.Error || error{Bad})![]Frame {
    var list: std.ArrayList(Frame) = .empty;
    errdefer list.deinit(gpa);
    var i: usize = 0;
    while (i < body.len) {
        const pct = std.mem.indexOfScalarPos(u8, body, i, '%') orelse return failFrames(why, "a frame without %");
        const t = std.fmt.parseFloat(f32, body[i..pct]) catch return failFrames(why, "a bad frame time");
        if (pct + 1 >= body.len or body[pct + 1] != '{') return failFrames(why, "a frame without {");
        const close = std.mem.indexOfScalarPos(u8, body, pct + 2, '}') orelse return failFrames(why, "a frame without }");
        var f = Frame{ .t = std.math.clamp(t / 100, 0, 1) };
        var decls = std.mem.splitScalar(u8, body[pct + 2 .. close], ';');
        while (decls.next()) |d| {
            if (d.len == 0) continue;
            const colon = std.mem.indexOfScalar(u8, d, ':') orelse return failFrames(why, "a declaration without :");
            const p = std.meta.stringToEnum(Prop, d[0..colon]) orelse return failFrames(why, "an unknown property (alpha, dx, dy, mx, my, height, width play on DVUI)");
            f.v[@intFromEnum(p)] = std.fmt.parseFloat(f32, d[colon + 1 ..]) catch return failFrames(why, "a bad number");
        }
        if (list.items.len > 0 and f.t < list.items[list.items.len - 1].t) return failFrames(why, "frames out of order");
        try list.append(gpa, f);
        i = close + 1;
    }
    if (list.items.len == 0) return failFrames(why, "no frames");
    return try list.toOwnedSlice(gpa);
}

fn failFrames(why: *[]const u8, msg: []const u8) error{Bad} {
    why.* = msg;
    return error.Bad;
}

/// Parse a spec text. `ok` owns its frames (gpa).
pub fn parse(text: []const u8, gpa: Allocator) Allocator.Error!Parsed {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    const kind = it.next() orelse return .{ .bad = "an empty spec" };
    if (!std.mem.eql(u8, kind, "tween")) return .{ .bad = "only tween specs play on DVUI (dvui.Tween)" };
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(gpa);
    var spec = Spec{ .duration_ns = 400 * std.time.ns_per_ms, .delay_ns = 0, .ease = &easing.linear, .frames = &.{}, .always = false, .global = false };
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
        try decode(tok[eq + 1 ..], &buf, gpa);
        const v = buf.items;
        if (std.mem.eql(u8, name, "duration") or std.mem.eql(u8, name, "delay")) {
            const ms = std.fmt.parseInt(u32, v, 10) catch return .{ .bad = "a bad duration or delay" };
            const ns = @as(i64, ms) * std.time.ns_per_ms;
            if (name[1] == 'u') spec.duration_ns = ns else spec.delay_ns = ns;
        } else if (std.mem.eql(u8, name, "repeat")) {
            const n: u32 = if (std.mem.eql(u8, v, "forever")) 0 else std.fmt.parseInt(u32, v, 10) catch 0;
            if (n == 0 and !std.mem.eql(u8, v, "forever")) return .{ .bad = "a bad repeat (repeat=N or forever)" };
            spec.repeat = n;
        } else if (std.mem.eql(u8, name, "alternate")) {
            if (!std.mem.eql(u8, v, "1")) return .{ .bad = "a bad alternate (alternate=1)" };
            spec.alternate = true;
        } else if (std.mem.eql(u8, name, "easing")) {
            spec.ease = easeOf(v) orelse return .{ .bad = "an unknown easing word" };
        } else if (std.mem.eql(u8, name, "frames")) {
            if (frames) |f| gpa.free(f);
            var why: []const u8 = "";
            frames = parseFrames(v, gpa, &why) catch |e| switch (e) {
                error.Bad => return .{ .bad = why },
                error.OutOfMemory => return error.OutOfMemory,
            };
        }
    }
    spec.frames = frames orelse return .{ .bad = "no frames=" };
    frames = null;
    return .{ .ok = spec };
}

/// The value of property `p` at position `pos` of `frames` (0 to 1, or past an end): the
/// frames with the own state added at 0 and at 1 where they have none.
fn sample(frames: []const Frame, p: usize, pos: f32) f32 {
    const Pt = struct { t: f32, v: f32 };
    const lead: usize = @intFromBool(frames[0].t > 0);
    const n = frames.len + lead + @intFromBool(frames[frames.len - 1].t < 1);
    const at = struct {
        fn f(fr: []const Frame, ld: usize, k: usize, prop: usize) Pt {
            if (k < ld) return .{ .t = 0, .v = OWN[prop] };
            if (k - ld < fr.len) return .{ .t = fr[k - ld].t, .v = fr[k - ld].v[prop] orelse OWN[prop] };
            return .{ .t = 1, .v = OWN[prop] };
        }
    }.f;
    // The segment around `pos` (the first or the last one past an end); n >= 2.
    var k: usize = 0;
    while (k + 2 < n and at(frames, lead, k + 1, p).t <= pos) k += 1;
    const a = at(frames, lead, k, p);
    const b = at(frames, lead, k + 1, p);
    if (b.t <= a.t) return if (pos < a.t) a.v else b.v;
    return a.v + (b.v - a.v) * (pos - a.t) / (b.t - a.t);
}

pub const Side = enum { in, out };

/// The progress of `to` from which it goes on at the position that `from` draws at progress `p`
/// (D3). An intro is at position `e` of the frames and an outro at `1 - e`, so a turn keeps the
/// position when `to.ease(p0) = 1 - from.ease(p)`; for a symmetric easing this is `1 - p`. It is the
/// first progress that reaches the value (a scan, then a bisection); an easing that never reaches
/// it (`outBack` past its end) gives the nearest sample.
pub fn turn(from: *const Spec, p: f32, to: *const Spec) f32 {
    const want: f32 = 1 - from.ease(p);
    if (to.ease == &easing.linear) return std.math.clamp(want, 0, 1);
    const n = 128;
    var prev = to.ease(0);
    if (@abs(prev - want) < 1e-6) return 0;
    var best: f32 = 0;
    var best_err: f32 = std.math.inf(f32);
    for (1..n + 1) |i| {
        const q = @as(f32, @floatFromInt(i)) / n;
        const e = to.ease(q);
        if ((prev - want) * (e - want) <= 0) {
            var lo = q - 1.0 / @as(f32, n);
            var hi = q;
            for (0..24) |_| {
                const mid = (lo + hi) / 2;
                if ((to.ease(lo) - want) * (to.ease(mid) - want) <= 0) hi = mid else lo = mid;
            }
            const r = (lo + hi) / 2;
            return if (r > 1 - 1e-6) 1 else r;
        }
        if (@abs(e - want) < best_err) {
            best_err = @abs(e - want);
            best = q;
        }
        prev = e;
    }
    return best;
}

pub const Play = struct {
    node: u32,
    gen: u32,
    spec: u32,
    side: Side,
    /// The clock time of progress 0 (the delay comes after it); null until the first tick.
    t0: ?i64 = null,
    /// The progress at the first tick.
    p0: f32 = 0,
    /// The leaving block of an outro (given back when its last outro play ends); NONE for an intro.
    block: u64 = NONE,
    /// The FLIP delta (E8e), logical px: old place - new place.
    fx: f32 = 0,
    fy: f32 = 0,
    /// A FLIP play (`flip`).
    flip: bool = false,
};

/// The `play:` of a node.
pub const Loop = struct {
    node: u32,
    gen: u32,
    spec: u32,
    /// The clock time of its start (the delay comes after it); null until the first tick, and
    /// while reduced motion parks it.
    t0: ?i64 = null,
};

/// A node's state this frame: the factor of its alpha, its paint offset (logical px) and the
/// fractions of its min size.
pub const Values = struct { alpha: f32 = 1, dx: f32 = 0, dy: f32 = 0, height: f32 = 1, width: f32 = 1 };

const BAD: u32 = NONE;

pub const Player = struct {
    gpa: Allocator,
    specs: std.ArrayList(Spec) = .empty,
    /// Spec text (owned) to its index in `specs`, or BAD.
    texts: std.StringHashMapUnmanaged(u32) = .empty,
    plays: std.ArrayList(Play) = .empty,
    loops: std.ArrayList(Loop) = .empty,
    /// Leaving blocks with no play to wait for: given back at the next tick.
    due: std.ArrayList(u64) = .empty,
    /// The clock at the last tick (ns; the caller's clock).
    now: i64 = 0,
    /// Reduced motion (set by the host before each tick).
    reduced: bool = false,

    pub fn init(gpa: Allocator) Player {
        return .{ .gpa = gpa };
    }

    pub fn deinit(p: *Player) void {
        for (p.specs.items) |s| p.gpa.free(s.frames);
        p.specs.deinit(p.gpa);
        var it = p.texts.keyIterator();
        while (it.next()) |k| p.gpa.free(k.*);
        p.texts.deinit(p.gpa);
        p.plays.deinit(p.gpa);
        p.loops.deinit(p.gpa);
        p.due.deinit(p.gpa);
    }

    fn oom() noreturn {
        @panic("tween: out of memory");
    }

    /// The spec of `text`, parsed once per distinct text; null when it does not play. `bad`
    /// gets the reason the first time a text is seen (the caller's check line), else null.
    pub fn specOf(p: *Player, text: []const u8, bad: *?[]const u8) ?u32 {
        bad.* = null;
        if (p.texts.get(text)) |i| return if (i == BAD) null else i;
        const key = p.gpa.dupe(u8, text) catch oom();
        const parsed = parse(text, p.gpa) catch oom();
        const i: u32 = switch (parsed) {
            .ok => |s| blk: {
                p.specs.append(p.gpa, s) catch oom();
                break :blk @intCast(p.specs.items.len - 1);
            },
            .bad => |why| blk: {
                bad.* = why;
                break :blk BAD;
            },
        };
        p.texts.put(p.gpa, key, i) catch oom();
        return if (i == BAD) null else i;
    }

    pub fn spec(p: *const Player, i: u32) *const Spec {
        return &p.specs.items[i];
    }

    fn find(p: *const Player, node: u32) ?usize {
        for (p.plays.items, 0..) |pl, k| if (pl.node == node) return k;
        return null;
    }

    /// The play of `node` (generation `gen`), if any.
    pub fn playOf(p: *const Player, node: u32, gen: u32) ?*const Play {
        const k = p.find(node) orelse return null;
        const pl = &p.plays.items[k];
        return if (pl.gen == gen) pl else null;
    }

    /// The progress (0 to 1) of `pl` now.
    pub fn progress(p: *const Player, pl: *const Play) f32 {
        const s = p.spec(pl.spec);
        if (p.reduced and !s.always) return 1;
        const t0 = pl.t0 orelse return pl.p0;
        if (s.duration_ns <= 0) return 1;
        const el = p.now - t0 - s.delay_ns;
        const f = @as(f64, @floatFromInt(el)) / @as(f64, @floatFromInt(s.duration_ns));
        return @floatCast(std.math.clamp(f, 0, 1));
    }

    /// The values of `pl` now.
    pub fn valuesOf(p: *const Player, pl: *const Play) Values {
        const s = p.spec(pl.spec);
        const e = s.ease(p.progress(pl));
        return at(s, if (pl.side == .in) e else 1 - e, pl.fx, pl.fy);
    }

    /// The values of the frames of `s` at position `pos`, with the FLIP delta `fx`, `fy`.
    fn at(s: *const Spec, pos: f32, fx: f32, fy: f32) Values {
        var v: [N_PROPS]f32 = undefined;
        for (&v, 0..) |*x, k| x.* = sample(s.frames, k, pos);
        return .{
            .alpha = v[@intFromEnum(Prop.alpha)],
            .dx = v[@intFromEnum(Prop.dx)] + v[@intFromEnum(Prop.mx)] * fx,
            .dy = v[@intFromEnum(Prop.dy)] + v[@intFromEnum(Prop.my)] * fy,
            .height = v[@intFromEnum(Prop.height)],
            .width = v[@intFromEnum(Prop.width)],
        };
    }

    /// The values of `node` now: its play's and its loop's together, else null (the own state).
    pub fn values(p: *const Player, node: u32, gen: u32) ?Values {
        const own: ?Values = if (p.playOf(node, gen)) |pl| p.valuesOf(pl) else null;
        const l = p.loopValues(node, gen) orelse return own;
        var v = own orelse return l;
        v.alpha *= l.alpha;
        v.dx += l.dx;
        v.dy += l.dy;
        v.height *= l.height;
        v.width *= l.width;
        return v;
    }

    fn findLoop(p: *const Player, node: u32) ?usize {
        for (p.loops.items, 0..) |l, k| if (l.node == node) return k;
        return null;
    }

    /// Reduced motion stops a loop of this spec.
    fn parked(p: *const Player, s: *const Spec) bool {
        return p.reduced and !s.always;
    }

    /// Ns since the delay of `l` ended (below 0: in the delay).
    fn elapsed(p: *const Player, l: *const Loop, s: *const Spec) i64 {
        return (if (l.t0) |t0| p.now - t0 else 0) - s.delay_ns;
    }

    /// All passes of `l` are over.
    fn over(p: *const Player, l: *const Loop, s: *const Spec) bool {
        return s.repeat != 0 and p.elapsed(l, s) >= s.duration_ns *| s.repeat;
    }

    /// The values of the loop of `node` now; null: the own state (no loop, parked, in its delay, over).
    pub fn loopValues(p: *const Player, node: u32, gen: u32) ?Values {
        const l = &p.loops.items[p.findLoop(node) orelse return null];
        if (l.gen != gen) return null;
        const s = p.spec(l.spec);
        const t = p.elapsed(l, s);
        if (p.parked(s) or t < 0 or p.over(l, s)) return null;
        var x: f32 = @floatCast(@as(f64, @floatFromInt(@rem(t, s.duration_ns))) / @as(f64, @floatFromInt(s.duration_ns)));
        if (s.alternate and @rem(@divTrunc(t, s.duration_ns), 2) == 1) x = 1 - x;
        return at(s, s.ease(x), 0, 0);
    }

    /// The node `node` is made with the `play:` spec `si`. A spec of 0 ms does not play.
    pub fn loop(p: *Player, node: u32, gen: u32, si: u32) void {
        if (p.spec(si).duration_ns <= 0) return;
        p.loops.append(p.gpa, .{ .node = node, .gen = gen, .spec = si }) catch oom();
    }

    fn put(p: *Player, pl: Play) void {
        if (p.find(pl.node)) |k| p.plays.items[k] = pl else p.plays.append(p.gpa, pl) catch oom();
    }

    /// `node` comes in with spec `si`. A play under reduced motion only with `always`.
    pub fn intro(p: *Player, node: u32, gen: u32, si: u32) void {
        if (p.reduced and !p.spec(si).always) return p.drop(node);
        p.put(.{ .node = node, .gen = gen, .spec = si, .side = .in });
    }

    /// `node` of leaving block `block` goes with spec `si`; false when it does not play
    /// (reduced motion). A running intro goes on from where it is.
    pub fn outro(p: *Player, node: u32, gen: u32, si: u32, block: u64) bool {
        if (p.reduced and !p.spec(si).always) {
            p.drop(node);
            return false;
        }
        var p0: f32 = 0;
        if (p.playOf(node, gen)) |pl| if (pl.side == .in) {
            p0 = turn(p.spec(pl.spec), p.progress(pl), p.spec(si));
        };
        p.put(.{ .node = node, .gen = gen, .spec = si, .side = .out, .p0 = p0, .block = block });
        return true;
    }

    /// `node` of leaving block `block` comes back (revival): its outro becomes an intro with
    /// spec `si` from the drawn position (`turn`); with no intro spec (null) it ends now.
    pub fn revive(p: *Player, node: u32, gen: u32, si: ?u32, block: u64) void {
        const pl = p.playOf(node, gen) orelse return;
        if (pl.side != .out or pl.block != block) return;
        const s = si orelse return p.drop(node);
        if (p.reduced and !p.spec(s).always) return p.drop(node);
        const p0 = turn(p.spec(pl.spec), p.progress(pl), p.spec(s));
        p.put(.{ .node = node, .gen = gen, .spec = s, .side = .in, .p0 = p0 });
    }

    /// FLIP (E8e): `node` was drawn at `old` (logical px, with its play's offset) and is now
    /// placed at `new`: it plays spec `si` from `old` to `new`, from the clock of the last tick
    /// (the walk calls it after its tick, as it draws the first frame). False when it does not play:
    /// no move, reduced motion (unless `always`; a running FLIP then ends), or an intro or
    /// outro of the node runs.
    pub fn flip(p: *Player, node: u32, gen: u32, si: u32, old: [2]f32, new: [2]f32) bool {
        const fx = old[0] - new[0];
        const fy = old[1] - new[1];
        const cur = p.playOf(node, gen);
        if (cur) |pl| if (!pl.flip) return false;
        if ((@abs(fx) < 1e-3 and @abs(fy) < 1e-3) or (p.reduced and !p.spec(si).always)) {
            if (cur != null) p.drop(node);
            return false;
        }
        // It starts in the walk that draws its first frame (after this frame's tick): at now.
        p.put(.{ .node = node, .gen = gen, .spec = si, .side = .in, .t0 = p.now, .fx = fx, .fy = fy, .flip = true });
        return true;
    }

    /// Leaving block `block` has no play to wait for: given back at the next tick.
    pub fn leaveNow(p: *Player, block: u64) void {
        p.due.append(p.gpa, block) catch oom();
    }

    /// Revived block `block` is not given back.
    pub fn keep(p: *Player, block: u64) void {
        var k: usize = 0;
        while (k < p.due.items.len) {
            if (p.due.items[k] == block) _ = p.due.swapRemove(k) else k += 1;
        }
    }

    /// The play of `node` ends without an end. Its loop goes on.
    pub fn drop(p: *Player, node: u32) void {
        if (p.find(node)) |k| _ = p.plays.swapRemove(k);
    }

    /// The node `node` is freed: its play and its loop end.
    pub fn free(p: *Player, node: u32) void {
        p.drop(node);
        if (p.findLoop(node)) |k| _ = p.loops.swapRemove(k);
    }

    /// Plays now, and loops that are not parked: each needs the next frame.
    pub fn running(p: *const Player) usize {
        var n = p.plays.items.len;
        for (p.loops.items) |l| n += @intFromBool(!p.parked(p.spec(l.spec)));
        return n;
    }

    /// Nothing for `tick` to do.
    pub fn idle(p: *const Player) bool {
        return p.plays.items.len == 0 and p.loops.items.len == 0 and p.due.items.len == 0;
    }

    /// The clock is `now`: plays begin and end. The leaving blocks to give back go to `left`.
    pub fn tick(p: *Player, now: i64, left: *std.ArrayList(u64)) void {
        p.now = now;
        for (p.plays.items) |*pl| if (pl.t0 == null) {
            const s = p.spec(pl.spec);
            // Progress p0 now: a fresh play waits its delay; a reversed one goes on at once.
            const done: i64 = @intFromFloat(@as(f64, pl.p0) * @as(f64, @floatFromInt(s.duration_ns)));
            pl.t0 = if (pl.p0 > 0) now - s.delay_ns - done else now;
        };
        var ended: std.ArrayList(u64) = .empty;
        defer ended.deinit(p.gpa);
        var k: usize = 0;
        while (k < p.plays.items.len) {
            const pl = p.plays.items[k];
            if (p.progress(&pl) < 1) {
                k += 1;
                continue;
            }
            if (pl.side == .out) ended.append(p.gpa, pl.block) catch oom();
            _ = p.plays.swapRemove(k);
        }
        var j: usize = 0;
        while (j < p.loops.items.len) {
            const l = &p.loops.items[j];
            const s = p.spec(l.spec);
            if (p.parked(s)) {
                l.t0 = null;
                if (s.repeat != 0) {
                    _ = p.loops.swapRemove(j);
                    continue;
                }
            } else {
                if (l.t0 == null) l.t0 = now;
                if (p.over(l, s)) {
                    _ = p.loops.swapRemove(j);
                    continue;
                }
            }
            j += 1;
        }
        for (ended.items) |b| {
            const waits = for (p.plays.items) |pl| {
                if (pl.side == .out and pl.block == b) break true;
            } else false;
            const twice = std.mem.indexOfScalar(u64, left.items, b) != null;
            if (!waits and !twice) left.append(p.gpa, b) catch oom();
        }
        for (p.due.items) |b| if (std.mem.indexOfScalar(u64, left.items, b) == null) left.append(p.gpa, b) catch oom();
        p.due.clearRetainingCapacity();
    }
};

// ---------------------------------------------------------------- tests

const tt = std.testing;

fn near(want: f32, got: f32) !void {
    try tt.expectApproxEqAbs(want, got, 1e-4);
}

test "parse: the wire of Tween.roc, and what does not play" {
    const p = try parse("tween duration=200 delay=10 easing=outCubic frames=0%25{alpha:0;dy:20} always global", tt.allocator);
    const s = p.ok;
    defer tt.allocator.free(s.frames);
    try tt.expectEqual(@as(i64, 200 * std.time.ns_per_ms), s.duration_ns);
    try tt.expectEqual(@as(i64, 10 * std.time.ns_per_ms), s.delay_ns);
    try tt.expect(s.ease == &easing.outCubic and s.always and s.global);
    try tt.expectEqual(@as(usize, 1), s.frames.len);
    try near(20, s.frames[0].v[@intFromEnum(Prop.dy)].?);
    try tt.expect(s.frames[0].v[@intFromEnum(Prop.dx)] == null);
    try tt.expectEqualStrings("no frames=", (try parse("tween duration=200", tt.allocator)).bad);
    try tt.expectEqualStrings("only tween specs play on DVUI (dvui.Tween)", (try parse("css duration=200 frames=0%25{opacity:0}", tt.allocator)).bad);
    try tt.expect((try parse("tween easing=bounce frames=0%25{}", tt.allocator)) == .bad);
    try tt.expect((try parse("tween frames=0%25{scale:0}", tt.allocator)) == .bad);
}

test "values: intro, mirrored outro, easing, keyframes, extrapolation" {
    var pl = Player.init(tt.allocator);
    defer pl.deinit();
    var bad: ?[]const u8 = null;
    const fade = pl.specOf("tween duration=200 delay=0 easing=linear frames=0%25{alpha:0}", &bad).?;
    const fly = pl.specOf("tween duration=200 delay=0 easing=outCubic frames=0%25{alpha:0;dy:20}", &bad).?;
    const keys = pl.specOf("tween duration=100 delay=0 easing=linear frames=0%25{dx:10}50%25{dx:20}100%25{}", &bad).?;
    try tt.expectEqual(fade, pl.specOf("tween duration=200 delay=0 easing=linear frames=0%25{alpha:0}", &bad).?);
    var left: std.ArrayList(u64) = .empty;
    defer left.deinit(tt.allocator);
    pl.intro(1, 0, fade);
    pl.intro(2, 0, fly);
    pl.intro(3, 0, keys);
    try near(0, pl.values(1, 0).?.alpha);
    pl.tick(1000, &left);
    try near(0, pl.values(1, 0).?.alpha);
    pl.tick(1000 + 100 * std.time.ns_per_ms, &left);
    try near(0.5, pl.values(1, 0).?.alpha);
    try near(2.5, pl.values(2, 0).?.dy);
    try tt.expectEqual(@as(?Values, null), pl.values(3, 0));
    pl.tick(1000 + 200 * std.time.ns_per_ms, &left);
    try tt.expectEqual(@as(usize, 0), pl.running());
    // The outro: at the own state first, the closed state at the end, then the block goes.
    try tt.expect(pl.outro(1, 0, fade, 7));
    pl.tick(0, &left);
    try near(1, pl.values(1, 0).?.alpha);
    pl.tick(50 * std.time.ns_per_ms, &left);
    try near(0.75, pl.values(1, 0).?.alpha);
    try tt.expectEqual(@as(usize, 0), left.items.len);
    pl.tick(200 * std.time.ns_per_ms, &left);
    try tt.expectEqualSlices(u64, &.{7}, left.items);
    // Keyframes, and an easing past 1 extrapolates the last segment.
    const fr = [_]Frame{ .{ .t = 0, .v = .{ null, 10, null, null, null, null, null } }, .{ .t = 0.5, .v = .{ null, 20, null, null, null, null, null } } };
    try near(15, sample(&fr, 1, 0.25));
    try near(10, sample(&fr, 1, 0.75));
    try near(-2, sample(&fr, 1, 1.05));
    try near(1, sample(&fr, 0, 0.3));
}

test "flip: from the old place to the new one; a move in flight; one play per node" {
    var pl = Player.init(tt.allocator);
    defer pl.deinit();
    var bad: ?[]const u8 = null;
    const flip = pl.specOf("tween duration=200 delay=0 easing=linear frames=0%25{mx:1;my:1}", &bad).?;
    const fade = pl.specOf("tween duration=200 delay=0 easing=linear frames=0%25{alpha:0}", &bad).?;
    var left: std.ArrayList(u64) = .empty;
    defer left.deinit(tt.allocator);
    const ms = std.time.ns_per_ms;
    // Moved down by 20: drawn 20 above its new place first.
    try tt.expect(pl.flip(1, 0, flip, .{ 5, 0 }, .{ 5, 20 }));
    try near(-20, pl.values(1, 0).?.dy);
    try near(0, pl.values(1, 0).?.dx);
    pl.tick(0, &left);
    pl.tick(100 * ms, &left);
    try near(-10, pl.values(1, 0).?.dy);
    // Moved back from where it is drawn (10): the new delta is 10 - 0.
    try tt.expect(pl.flip(1, 0, flip, .{ 5, 10 }, .{ 5, 0 }));
    pl.tick(100 * ms, &left);
    try near(10, pl.values(1, 0).?.dy);
    pl.tick(200 * ms, &left);
    try near(5, pl.values(1, 0).?.dy);
    pl.tick(300 * ms, &left);
    try tt.expectEqual(@as(usize, 0), pl.running());
    // No move: no play; an intro of the node is not replaced.
    try tt.expect(!pl.flip(2, 0, flip, .{ 0, 20 }, .{ 0, 20 }));
    pl.intro(3, 0, fade);
    try tt.expect(!pl.flip(3, 0, flip, .{ 0, 0 }, .{ 0, 20 }));
    try tt.expect(!pl.playOf(3, 0).?.flip);
    // Reduced motion: no play.
    pl.reduced = true;
    try tt.expect(!pl.flip(4, 0, flip, .{ 0, 0 }, .{ 0, 20 }));
    try tt.expect(pl.values(4, 0) == null);
}

test "revival from the current progress; reduced motion; always; due blocks" {
    var pl = Player.init(tt.allocator);
    defer pl.deinit();
    var bad: ?[]const u8 = null;
    const fade = pl.specOf("tween duration=200 delay=0 easing=linear frames=0%25{alpha:0}", &bad).?;
    const always = pl.specOf("tween duration=200 delay=0 easing=linear frames=0%25{alpha:0} always", &bad).?;
    try tt.expect(pl.specOf("tween frames=0%25{blur:1}", &bad) == null and bad != null);
    try tt.expect(pl.specOf("tween frames=0%25{blur:1}", &bad) == null and bad == null);
    var left: std.ArrayList(u64) = .empty;
    defer left.deinit(tt.allocator);
    _ = pl.outro(4, 1, fade, 9);
    pl.tick(0, &left);
    pl.tick(150 * std.time.ns_per_ms, &left);
    try near(0.25, pl.values(4, 1).?.alpha);
    pl.revive(4, 1, fade, 8);
    try near(0.25, pl.values(4, 1).?.alpha);
    try tt.expectEqual(Side.out, pl.playOf(4, 1).?.side);
    pl.revive(4, 1, fade, 9);
    try near(0.25, pl.values(4, 1).?.alpha);
    pl.tick(200 * std.time.ns_per_ms, &left);
    try near(0.25, pl.values(4, 1).?.alpha);
    pl.tick(300 * std.time.ns_per_ms, &left);
    try near(0.75, pl.values(4, 1).?.alpha);
    pl.tick(400 * std.time.ns_per_ms, &left);
    try tt.expectEqual(@as(usize, 0), pl.running());
    try tt.expectEqual(@as(usize, 0), left.items.len);
    pl.reduced = true;
    pl.intro(5, 0, fade);
    pl.intro(6, 0, always);
    try tt.expect(pl.values(5, 0) == null and pl.values(6, 0) != null);
    try tt.expect(!pl.outro(5, 0, fade, 11));
    pl.leaveNow(11);
    pl.leaveNow(12);
    pl.keep(12);
    pl.tick(500 * std.time.ns_per_ms, &left);
    try tt.expectEqualSlices(u64, &.{11}, left.items);
}

test "turn: the drawn value goes on at an interrupt, for OutCubic and three frames" {
    var pl = Player.init(tt.allocator);
    defer pl.deinit();
    var bad: ?[]const u8 = null;
    const ms = std.time.ns_per_ms;
    const cubic = pl.specOf("tween duration=200 delay=0 easing=outCubic frames=0%25{alpha:0}", &bad).?;
    const keys = pl.specOf("tween duration=200 delay=0 easing=outCubic frames=0%25{alpha:0}50%25{alpha:0.8}100%25{}", &bad).?;
    const lin = pl.specOf("tween duration=200 delay=0 easing=linear frames=0%25{alpha:0}", &bad).?;
    var left: std.ArrayList(u64) = .empty;
    defer left.deinit(tt.allocator);
    for ([_]u32{ cubic, keys }) |sp| {
        // An intro turned into an outro at 25 %: 0.578 before, the same after, then it goes on.
        pl.intro(1, 0, sp);
        pl.tick(0, &left);
        pl.tick(50 * ms, &left);
        const before = pl.values(1, 0).?.alpha;
        _ = pl.outro(1, 0, sp, 7);
        try near(before, pl.values(1, 0).?.alpha);
        pl.tick(50 * ms, &left);
        try near(before, pl.values(1, 0).?.alpha);
        pl.tick(60 * ms, &left);
        try tt.expect(pl.values(1, 0).?.alpha < before);
        // A second turn (a revival), and a third (an outro again), each from the drawn value.
        const mid = pl.values(1, 0).?.alpha;
        pl.revive(1, 0, sp, 7);
        try near(mid, pl.values(1, 0).?.alpha);
        pl.tick(70 * ms, &left);
        try near(mid, pl.values(1, 0).?.alpha);
        pl.tick(80 * ms, &left);
        const mid2 = pl.values(1, 0).?.alpha;
        _ = pl.outro(1, 0, sp, 7);
        try near(mid2, pl.values(1, 0).?.alpha);
        pl.drop(1);
    }
    // The spec of the outro differs from the intro's: the new play takes its own easing.
    pl.intro(2, 0, cubic);
    pl.tick(0, &left);
    pl.tick(50 * ms, &left);
    const b2 = pl.values(2, 0).?.alpha;
    _ = pl.outro(2, 0, lin, 8);
    try near(b2, pl.values(2, 0).?.alpha);
    pl.tick(50 * ms, &left);
    try near(b2, pl.values(2, 0).?.alpha);
    // A symmetric (linear) turn keeps the old rule, 1 - p.
    try near(0.75, turn(pl.spec(lin), 0.25, pl.spec(lin)));
}

test "loop: passes, delay once, alternate, its own layer beside the plays, the end" {
    var pl = Player.init(tt.allocator);
    defer pl.deinit();
    var bad: ?[]const u8 = null;
    const ms = std.time.ns_per_ms;
    const thrice = pl.specOf("tween duration=100 delay=30 easing=linear repeat=3 alternate=1 frames=0%25{alpha:0;dx:10}", &bad).?;
    const fade = pl.specOf("tween duration=200 delay=0 easing=linear frames=0%25{alpha:0;dx:4}", &bad).?;
    try tt.expect(pl.specOf("tween repeat=0 frames=0%25{}", &bad) == null and bad != null);
    try tt.expect(pl.specOf("tween repeat=x frames=0%25{}", &bad) == null);
    try tt.expect(pl.specOf("tween alternate=0 frames=0%25{}", &bad) == null);
    var left: std.ArrayList(u64) = .empty;
    defer left.deinit(tt.allocator);
    pl.loop(1, 0, thrice);
    try tt.expectEqual(@as(?Values, null), pl.values(1, 0));
    pl.tick(0, &left);
    pl.tick(29 * ms, &left);
    try tt.expectEqual(@as(?Values, null), pl.values(1, 0));
    pl.tick(55 * ms, &left);
    try near(0.25, pl.values(1, 0).?.alpha);
    // The second pass goes back, with no delay of its own.
    pl.tick(155 * ms, &left);
    try near(0.75, pl.values(1, 0).?.alpha);
    pl.tick(255 * ms, &left);
    try near(0.25, pl.values(1, 0).?.alpha);
    // An intro and an outro of the node run beside it: alphas multiply, offsets add.
    pl.intro(1, 0, fade);
    pl.tick(255 * ms, &left);
    pl.tick(280 * ms, &left);
    try near(0.5 * 0.125, pl.values(1, 0).?.alpha);
    try near(5 + 3.5, pl.values(1, 0).?.dx);
    try tt.expectEqual(@as(usize, 2), pl.running());
    _ = pl.outro(1, 0, fade, 3);
    try tt.expectEqual(@as(usize, 2), pl.running());
    pl.drop(1);
    pl.tick(329 * ms, &left);
    try tt.expectEqual(@as(usize, 1), pl.running());
    // The end of the third pass: the own state, and nothing that asks for a frame.
    pl.tick(330 * ms, &left);
    try tt.expectEqual(@as(?Values, null), pl.values(1, 0));
    try tt.expectEqual(@as(usize, 0), pl.running());
    try tt.expect(pl.idle());
}

test "loop: reduced motion, always, 0 ms, free" {
    var pl = Player.init(tt.allocator);
    defer pl.deinit();
    var bad: ?[]const u8 = null;
    const ms = std.time.ns_per_ms;
    const ever = pl.specOf("tween duration=100 delay=0 easing=linear repeat=forever frames=0%25{alpha:0}", &bad).?;
    const keep = pl.specOf("tween duration=100 delay=0 easing=linear repeat=forever frames=0%25{alpha:0} always", &bad).?;
    const twice = pl.specOf("tween duration=100 delay=0 easing=linear repeat=2 frames=0%25{alpha:0}", &bad).?;
    const zero = pl.specOf("tween duration=0 delay=0 easing=linear repeat=forever frames=0%25{alpha:0}", &bad).?;
    var left: std.ArrayList(u64) = .empty;
    defer left.deinit(tt.allocator);
    pl.loop(4, 0, zero);
    try tt.expectEqual(@as(usize, 0), pl.running());
    pl.loop(1, 0, ever);
    pl.loop(2, 0, keep);
    pl.loop(3, 0, twice);
    pl.tick(0, &left);
    pl.tick(150 * ms, &left);
    pl.reduced = true;
    pl.tick(150 * ms, &left);
    try tt.expectEqual(@as(?Values, null), pl.values(1, 0));
    try near(0.5, pl.values(2, 0).?.alpha);
    try tt.expectEqual(@as(usize, 1), pl.running());
    pl.reduced = false;
    pl.tick(170 * ms, &left);
    // The forever one starts at pass 1; the finite one does not come back.
    try near(0, pl.values(1, 0).?.alpha);
    try tt.expectEqual(@as(?Values, null), pl.values(3, 0));
    try tt.expectEqual(@as(usize, 2), pl.running());
    try tt.expectEqual(@as(?Values, null), pl.values(1, 1));
    pl.free(1);
    pl.free(2);
    try tt.expect(pl.idle());
}
