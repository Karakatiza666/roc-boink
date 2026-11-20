//! CSS values (docs/gpu/styling-css.md 4.4; CSS M1): component values over tokens,
//! `var()` substitution with fallbacks and cycle detection, `calc()`/`min()`/`max()`/
//! `clamp()`, lengths (px, rem, em, %, viewport units, absolute units), numbers, times,
//! angles, and colors (hex, named, `rgb[a]()`, `hsl[a]()`, `hwb()`, `oklab()`,
//! `oklch()`, `transparent`, `currentcolor`, and theme roles).
//!
//! A value is parsed from the token slice of one declaration after substitution.
//! Colors end as 8-bit sRGB (gamut clipped), or a theme role the host resolves at
//! draw time (`--shp-primary` on a window is a `theme_token`).
const std = @import("std");
const tok = @import("tokenizer.zig");
const Token = tok.Token;

/// What lengths resolve against.
pub const Ctx = struct {
    /// The element's font size (the parent's, for `font-size` itself), px.
    em: f64 = 16,
    /// The root font size, px (`rem`).
    rem: f64 = 16,
    /// The window's logical size, px.
    vw: f64 = 800,
    vh: f64 = 600,
    /// Set when a viewport unit was read (the value depends on the window size).
    used_viewport: ?*bool = null,
};

// ------------------------------------------------------------ token cursors

/// Tokens without leading and trailing whitespace.
pub fn trim(toks: []const Token) []const Token {
    var s: usize = 0;
    var e = toks.len;
    while (s < e and toks[s].kind == .whitespace) s += 1;
    while (e > s and toks[e - 1].kind == .whitespace) e -= 1;
    return toks[s..e];
}

/// The index after the `)` that closes the function or paren at `i` (or `toks.len`).
pub fn closeOf(toks: []const Token, i: usize) usize {
    var depth: usize = 0;
    var k = i;
    while (k < toks.len) : (k += 1) {
        switch (toks[k].kind) {
            .function, .lparen => depth += 1,
            .rparen => {
                depth -= 1;
                if (depth == 0) return k + 1;
            },
            else => {},
        }
    }
    return toks.len;
}

/// One component value: a token, or a function with its arguments, or a paren block.
pub const Comp = struct {
    head: Token,
    /// Function or paren block arguments (between the brackets).
    args: []const Token = &.{},
    is_fn: bool = false,
};

/// Component values split at top level, whitespace dropped.
pub const Iter = struct {
    toks: []const Token,
    i: usize = 0,

    pub fn next(it: *Iter) ?Comp {
        while (it.i < it.toks.len and it.toks[it.i].kind == .whitespace) it.i += 1;
        if (it.i >= it.toks.len) return null;
        const t = it.toks[it.i];
        if (t.kind == .function or t.kind == .lparen) {
            const end = closeOf(it.toks, it.i);
            const inner_end = if (end > it.i + 1 and it.toks[end - 1].kind == .rparen) end - 1 else end;
            const c = Comp{ .head = t, .args = it.toks[it.i + 1 .. inner_end], .is_fn = true };
            it.i = end;
            return c;
        }
        it.i += 1;
        return .{ .head = t };
    }

    pub fn peekKind(it: *Iter) ?tok.Kind {
        var k = it.i;
        while (k < it.toks.len and it.toks[k].kind == .whitespace) k += 1;
        return if (k < it.toks.len) it.toks[k].kind else null;
    }

    pub fn done(it: *Iter) bool {
        return it.peekKind() == null;
    }
};

/// Split at top-level commas.
pub fn splitCommas(a: std.mem.Allocator, toks: []const Token) ![]const []const Token {
    var out: std.ArrayList([]const Token) = .empty;
    var depth: usize = 0;
    var start: usize = 0;
    for (toks, 0..) |t, k| {
        switch (t.kind) {
            .function, .lparen => depth += 1,
            .rparen => depth -|= 1,
            .comma => if (depth == 0) {
                try out.append(a, trim(toks[start..k]));
                start = k + 1;
            },
            else => {},
        }
    }
    try out.append(a, trim(toks[start..]));
    return out.items;
}

// ------------------------------------------------------------ var()

pub const Lookup = struct {
    ctx: *const anyopaque,
    get: *const fn (*const anyopaque, []const u8) ?[]const Token,
};

pub const SubstError = error{ Invalid, OutOfMemory };

pub fn hasVar(toks: []const Token) bool {
    for (toks) |t| if (t.kind == .function and std.ascii.eqlIgnoreCase(t.text, "var")) return true;
    return false;
}

/// `toks` with every `var(--x[, fallback])` replaced by the value of `--x` (already
/// substituted: custom properties are stored computed), else the fallback, else the
/// declaration is invalid at computed-value time (`error.Invalid`).
pub fn substitute(a: std.mem.Allocator, toks: []const Token, vars: Lookup, depth: u8) SubstError![]const Token {
    if (!hasVar(toks)) return toks;
    if (depth > 16) return error.Invalid;
    var out: std.ArrayList(Token) = .empty;
    var i: usize = 0;
    while (i < toks.len) {
        const t = toks[i];
        if (t.kind == .function and std.ascii.eqlIgnoreCase(t.text, "var")) {
            const end = closeOf(toks, i);
            const inner = toks[i + 1 .. if (end > i + 1 and toks[end - 1].kind == .rparen) end - 1 else end];
            var k: usize = 0;
            while (k < inner.len and inner[k].kind == .whitespace) k += 1;
            if (k >= inner.len or inner[k].kind != .ident or !std.mem.startsWith(u8, inner[k].text, "--")) return error.Invalid;
            const name = inner[k].text;
            k += 1;
            while (k < inner.len and inner[k].kind == .whitespace) k += 1;
            var fallback: ?[]const Token = null;
            if (k < inner.len) {
                if (inner[k].kind != .comma) return error.Invalid;
                fallback = inner[k + 1 ..];
            }
            if (vars.get(vars.ctx, name)) |v| {
                try out.appendSlice(a, v);
            } else if (fallback) |fb| {
                try out.appendSlice(a, try substitute(a, fb, vars, depth + 1));
            } else return error.Invalid;
            i = end;
            continue;
        }
        try out.append(a, t);
        i += 1;
    }
    return out.items;
}

// ------------------------------------------------------------ numbers, lengths, calc

/// A length-percentage: `px + pct%` (a `calc` that mixes them keeps both).
pub const Lp = struct {
    px: f64 = 0,
    pct: f64 = 0,
    has_pct: bool = false,
    has_px: bool = true,

    pub fn isPct(l: Lp) bool {
        return l.has_pct and !l.has_px;
    }
};

/// The px of a length unit, or null (not a length unit).
fn unitPx(unit: []const u8, ctx: Ctx) ?f64 {
    const eq = std.ascii.eqlIgnoreCase;
    if (eq(unit, "px")) return 1;
    if (eq(unit, "rem")) return ctx.rem;
    if (eq(unit, "em")) return ctx.em;
    // `ch` and `ex` without font metrics: half an em (CSS's fallback ratio).
    if (eq(unit, "ch") or eq(unit, "ex") or eq(unit, "cap") or eq(unit, "ic")) return ctx.em * 0.5;
    if (eq(unit, "lh")) return ctx.em * 1.2;
    if (eq(unit, "rlh")) return ctx.rem * 1.2;
    if (eq(unit, "pt")) return 96.0 / 72.0;
    if (eq(unit, "pc")) return 16;
    if (eq(unit, "in")) return 96;
    if (eq(unit, "cm")) return 96.0 / 2.54;
    if (eq(unit, "mm")) return 96.0 / 25.4;
    if (eq(unit, "q")) return 96.0 / 101.6;
    const vp = [_]struct { []const u8, u8 }{
        .{ "vw", 'w' },   .{ "vh", 'h' },   .{ "vmin", 'm' }, .{ "vmax", 'M' },
        .{ "dvw", 'w' },  .{ "dvh", 'h' },  .{ "svw", 'w' },  .{ "svh", 'h' },
        .{ "lvw", 'w' },  .{ "lvh", 'h' },  .{ "vi", 'w' },   .{ "vb", 'h' },
        .{ "dvmin", 'm' }, .{ "dvmax", 'M' },
    };
    for (vp) |v| if (eq(unit, v[0])) {
        if (ctx.used_viewport) |u| u.* = true;
        return switch (v[1]) {
            'w' => ctx.vw / 100,
            'h' => ctx.vh / 100,
            'm' => @min(ctx.vw, ctx.vh) / 100,
            else => @max(ctx.vw, ctx.vh) / 100,
        };
    };
    return null;
}

/// A typed calc operand.
const Q = struct {
    kind: enum { num, len, time, angle },
    v: f64 = 0,
    /// len: percentage part.
    pct: f64 = 0,
    has_pct: bool = false,
};

fn timeMs(unit: []const u8) ?f64 {
    if (std.ascii.eqlIgnoreCase(unit, "ms")) return 1;
    if (std.ascii.eqlIgnoreCase(unit, "s")) return 1000;
    return null;
}

fn angleDeg(unit: []const u8) ?f64 {
    if (std.ascii.eqlIgnoreCase(unit, "deg")) return 1;
    if (std.ascii.eqlIgnoreCase(unit, "rad")) return 180.0 / std.math.pi;
    if (std.ascii.eqlIgnoreCase(unit, "grad")) return 0.9;
    if (std.ascii.eqlIgnoreCase(unit, "turn")) return 360;
    return null;
}

const CalcP = struct {
    toks: []const Token,
    i: usize = 0,
    ctx: Ctx,

    fn ws(p: *CalcP) void {
        while (p.i < p.toks.len and p.toks[p.i].kind == .whitespace) p.i += 1;
    }

    fn sum(p: *CalcP) ?Q {
        var x = p.product() orelse return null;
        while (true) {
            p.ws();
            if (p.i >= p.toks.len) return x;
            const t = p.toks[p.i];
            const plus = t.isDelim('+');
            const minus = t.isDelim('-');
            if (!plus and !minus) return x;
            p.i += 1;
            const y = p.product() orelse return null;
            if (x.kind != y.kind) {
                // 0 is a length in calc only when typed; allow num 0 with len.
                return null;
            }
            const s: f64 = if (plus) 1 else -1;
            x.v += s * y.v;
            x.pct += s * y.pct;
            x.has_pct = x.has_pct or y.has_pct;
        }
    }

    fn product(p: *CalcP) ?Q {
        var x = p.value() orelse return null;
        while (true) {
            p.ws();
            if (p.i >= p.toks.len) return x;
            const t = p.toks[p.i];
            const mul = t.isDelim('*');
            const div = t.isDelim('/');
            if (!mul and !div) return x;
            p.i += 1;
            const y = p.value() orelse return null;
            if (mul) {
                if (x.kind == .num) {
                    const k = x.v;
                    x = y;
                    x.v *= k;
                    x.pct *= k;
                } else if (y.kind == .num) {
                    x.v *= y.v;
                    x.pct *= y.v;
                } else return null;
            } else {
                if (y.kind != .num or y.v == 0) return null;
                x.v /= y.v;
                x.pct /= y.v;
            }
        }
    }

    fn value(p: *CalcP) ?Q {
        p.ws();
        if (p.i >= p.toks.len) return null;
        const t = p.toks[p.i];
        switch (t.kind) {
            .number => {
                p.i += 1;
                return .{ .kind = .num, .v = t.num };
            },
            .percentage => {
                p.i += 1;
                return .{ .kind = .len, .pct = t.num, .has_pct = true };
            },
            .dimension => {
                p.i += 1;
                if (unitPx(t.text, p.ctx)) |k| return .{ .kind = .len, .v = t.num * k };
                if (timeMs(t.text)) |k| return .{ .kind = .time, .v = t.num * k };
                if (angleDeg(t.text)) |k| return .{ .kind = .angle, .v = t.num * k };
                return null;
            },
            .lparen => {
                const end = closeOf(p.toks, p.i);
                var sub = CalcP{ .toks = p.toks[p.i + 1 .. end - 1], .ctx = p.ctx };
                p.i = end;
                const q = sub.sum() orelse return null;
                sub.ws();
                return if (sub.i == sub.toks.len) q else null;
            },
            .function => {
                const end = closeOf(p.toks, p.i);
                const args = p.toks[p.i + 1 .. if (end > p.i + 1 and p.toks[end - 1].kind == .rparen) end - 1 else end];
                p.i = end;
                return mathFn(t.text, args, p.ctx);
            },
            .ident => {
                p.i += 1;
                const eq = std.ascii.eqlIgnoreCase;
                if (eq(t.text, "pi")) return .{ .kind = .num, .v = std.math.pi };
                if (eq(t.text, "e")) return .{ .kind = .num, .v = std.math.e };
                return null;
            },
            else => return null,
        }
    }
};

fn mathFn(name: []const u8, args: []const Token, ctx: Ctx) ?Q {
    const eq = std.ascii.eqlIgnoreCase;
    if (eq(name, "calc")) {
        var p = CalcP{ .toks = args, .ctx = ctx };
        const q = p.sum() orelse return null;
        p.ws();
        return if (p.i == args.len) q else null;
    }
    const is_min = eq(name, "min");
    const is_max = eq(name, "max");
    const is_clamp = eq(name, "clamp");
    if (!is_min and !is_max and !is_clamp) return null;
    var buf: [16]Q = undefined;
    var n: usize = 0;
    var depth: usize = 0;
    var start: usize = 0;
    var k: usize = 0;
    while (k <= args.len) : (k += 1) {
        const at_end = k == args.len;
        if (!at_end) switch (args[k].kind) {
            .function, .lparen => depth += 1,
            .rparen => depth -|= 1,
            else => {},
        };
        if (at_end or (args[k].kind == .comma and depth == 0)) {
            if (n == buf.len) return null;
            var p = CalcP{ .toks = args[start..k], .ctx = ctx };
            buf[n] = p.sum() orelse return null;
            p.ws();
            if (p.i != p.toks.len) return null;
            n += 1;
            start = k + 1;
        }
    }
    if (n == 0) return null;
    for (buf[1..n]) |q| if (q.kind != buf[0].kind) return null;
    // A percentage cannot be compared before layout: keep the first's percent part.
    for (buf[0..n]) |q| if (q.has_pct and q.v != 0) return null;
    const val = struct {
        fn f(q: Q) f64 {
            return if (q.has_pct) q.pct else q.v;
        }
    }.f;
    var r = buf[0];
    if (is_clamp) {
        if (n != 3) return null;
        const v = @max(val(buf[0]), @min(val(buf[1]), val(buf[2])));
        r = buf[1];
        if (r.has_pct) r.pct = v else r.v = v;
        return r;
    }
    for (buf[1..n]) |q| {
        const better = if (is_min) val(q) < val(r) else val(q) > val(r);
        if (better) r = q;
    }
    return r;
}

/// A number (`1.5`, `calc(3 / 2)`).
pub fn number(c: Comp, ctx: Ctx) ?f64 {
    if (c.head.kind == .number) return c.head.num;
    if (c.is_fn and c.head.kind == .function) {
        const q = mathFn(c.head.text, c.args, ctx) orelse return null;
        return if (q.kind == .num) q.v else null;
    }
    return null;
}

/// A length or percentage. A unitless 0 is a length.
pub fn lengthPct(c: Comp, ctx: Ctx) ?Lp {
    switch (c.head.kind) {
        .number => return if (c.head.num == 0) Lp{} else null,
        .percentage => return .{ .pct = c.head.num, .has_pct = true, .has_px = false },
        .dimension => {
            const k = unitPx(c.head.text, ctx) orelse return null;
            return .{ .px = c.head.num * k };
        },
        .function => {
            if (!c.is_fn) return null;
            const q = mathFn(c.head.text, c.args, ctx) orelse return null;
            if (q.kind == .num and q.v == 0) return Lp{};
            if (q.kind != .len) return null;
            return .{ .px = q.v, .pct = q.pct, .has_pct = q.has_pct, .has_px = !q.has_pct or q.v != 0 };
        },
        else => return null,
    }
}

/// A time in ms.
pub fn timeOf(c: Comp, ctx: Ctx) ?f64 {
    switch (c.head.kind) {
        .dimension => return (timeMs(c.head.text) orelse return null) * c.head.num,
        .number => return if (c.head.num == 0) 0 else null,
        .function => {
            if (!c.is_fn) return null;
            const q = mathFn(c.head.text, c.args, ctx) orelse return null;
            return if (q.kind == .time) q.v else null;
        },
        else => return null,
    }
}

/// An angle in degrees (`0` too).
pub fn angleOf(c: Comp, ctx: Ctx) ?f64 {
    switch (c.head.kind) {
        .dimension => return (angleDeg(c.head.text) orelse return null) * c.head.num,
        .number => return if (c.head.num == 0) 0 else null,
        .function => {
            if (!c.is_fn) return null;
            const q = mathFn(c.head.text, c.args, ctx) orelse return null;
            return if (q.kind == .angle) q.v else null;
        },
        else => return null,
    }
}

// ------------------------------------------------------------ colors

pub const Color = union(enum) {
    rgba: [4]u8,
    /// A theme role (`primary_hover`), resolved by the host at draw time.
    token: []const u8,
    current,
};

fn clamp8(x: f64) u8 {
    if (!(x >= 0)) return 0;
    if (x >= 255) return 255;
    return @intFromFloat(@round(x));
}

fn rgbF(r: f64, g: f64, b: f64, a: f64) Color {
    return .{ .rgba = .{ clamp8(r * 255), clamp8(g * 255), clamp8(b * 255), clamp8(a * 255) } };
}

fn hexDigit(c: u8) ?u8 {
    return std.fmt.charToDigit(c, 16) catch null;
}

pub fn hex(s: []const u8) ?[4]u8 {
    var v: [8]u8 = undefined;
    for (s, 0..) |c, k| {
        if (k >= 8) return null;
        v[k] = hexDigit(c) orelse return null;
    }
    return switch (s.len) {
        3 => .{ v[0] * 17, v[1] * 17, v[2] * 17, 255 },
        4 => .{ v[0] * 17, v[1] * 17, v[2] * 17, v[3] * 17 },
        6 => .{ v[0] * 16 + v[1], v[2] * 16 + v[3], v[4] * 16 + v[5], 255 },
        8 => .{ v[0] * 16 + v[1], v[2] * 16 + v[3], v[4] * 16 + v[5], v[6] * 16 + v[7] },
        else => null,
    };
}

/// The arguments of a color function: up to 4 components (`none` is 0), modern
/// (space separated, `/ alpha`) or legacy (commas).
const Args = struct { c: [4]Comp = undefined, n: usize = 0, alpha: ?Comp = null };

fn colorArgs(args: []const Token) ?Args {
    var r = Args{};
    var it = Iter{ .toks = args };
    var slash = false;
    var commas = false;
    while (it.next()) |c| {
        if (c.head.kind == .comma) {
            commas = true;
            continue;
        }
        if (c.head.isDelim('/')) {
            slash = true;
            continue;
        }
        if (slash) {
            if (r.alpha != null) return null;
            r.alpha = c;
            continue;
        }
        if (r.n == 4) return null;
        r.c[r.n] = c;
        r.n += 1;
    }
    if (commas and r.n == 4) {
        r.alpha = r.c[3];
        r.n = 3;
    }
    return if (r.n == 3) r else null;
}

/// A component as a fraction: a number over `scale`, or a percentage of 1.
fn frac(c: Comp, scale: f64, ctx: Ctx) ?f64 {
    if (c.head.isIdent("none")) return 0;
    if (c.head.kind == .percentage) return c.head.num / 100;
    if (number(c, ctx)) |n| return n / scale;
    return null;
}

fn alphaOf(c: ?Comp, ctx: Ctx) ?f64 {
    const x = c orelse return 1;
    return std.math.clamp(frac(x, 1, ctx) orelse return null, 0, 1);
}

fn hue(c: Comp, ctx: Ctx) ?f64 {
    if (c.head.isIdent("none")) return 0;
    if (angleOf(c, ctx)) |d| return d;
    return number(c, ctx);
}

fn hslToRgb(h0: f64, s: f64, l: f64) [3]f64 {
    const h = @mod(h0, 360.0) / 360.0;
    const f = struct {
        fn f(n: f64, hh: f64, ss: f64, ll: f64) f64 {
            const k = @mod(n + hh * 12, 12.0);
            const a = ss * @min(ll, 1 - ll);
            return ll - a * @max(-1, @min(@min(k - 3, 9 - k), 1));
        }
    }.f;
    return .{ f(0, h, s, l), f(8, h, s, l), f(4, h, s, l) };
}

fn linToSrgb(x: f64) f64 {
    const s: f64 = if (x < 0) -1.0 else 1.0;
    const a = @abs(x);
    return if (a <= 0.0031308) 12.92 * x else s * (1.055 * std.math.pow(f64, a, 1.0 / 2.4) - 0.055);
}

/// OKLab to sRGB (Björn Ottosson's matrices, as CSS Color 4).
pub fn oklabToRgb(L: f64, a: f64, b: f64) [3]f64 {
    const l_ = L + 0.3963377774 * a + 0.2158037573 * b;
    const m_ = L - 0.1055613458 * a - 0.0638541728 * b;
    const s_ = L - 0.0894841775 * a - 1.2914855480 * b;
    const l = l_ * l_ * l_;
    const m = m_ * m_ * m_;
    const s = s_ * s_ * s_;
    return .{
        linToSrgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
        linToSrgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
        linToSrgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
    };
}

pub fn color(c: Comp, ctx: Ctx) ?Color {
    const eq = std.ascii.eqlIgnoreCase;
    switch (c.head.kind) {
        .theme_token => return .{ .token = c.head.text },
        .hash => return .{ .rgba = hex(c.head.text) orelse return null },
        .ident => {
            if (eq(c.head.text, "currentcolor")) return .current;
            if (eq(c.head.text, "transparent")) return .{ .rgba = .{ 0, 0, 0, 0 } };
            var buf: [32]u8 = undefined;
            if (c.head.text.len > buf.len) return null;
            const low = std.ascii.lowerString(&buf, c.head.text);
            const v = named.get(low) orelse return null;
            return .{ .rgba = .{ @intCast(v >> 16), @intCast((v >> 8) & 255), @intCast(v & 255), 255 } };
        },
        .function => {
            if (!c.is_fn) return null;
            const n = c.head.text;
            const args = colorArgs(c.args) orelse return null;
            const al = alphaOf(args.alpha, ctx) orelse return null;
            if (eq(n, "rgb") or eq(n, "rgba")) {
                var v: [3]f64 = undefined;
                for (0..3) |k| v[k] = frac(args.c[k], 255, ctx) orelse return null;
                return rgbF(v[0], v[1], v[2], al);
            }
            if (eq(n, "hsl") or eq(n, "hsla")) {
                const h = hue(args.c[0], ctx) orelse return null;
                const s = frac(args.c[1], 100, ctx) orelse return null;
                const l = frac(args.c[2], 100, ctx) orelse return null;
                const v = hslToRgb(h, std.math.clamp(s, 0, 1), std.math.clamp(l, 0, 1));
                return rgbF(v[0], v[1], v[2], al);
            }
            if (eq(n, "hwb")) {
                const h = hue(args.c[0], ctx) orelse return null;
                var w = frac(args.c[1], 100, ctx) orelse return null;
                var bl = frac(args.c[2], 100, ctx) orelse return null;
                if (w + bl >= 1) {
                    const g = w / (w + bl);
                    return rgbF(g, g, g, al);
                }
                w = std.math.clamp(w, 0, 1);
                bl = std.math.clamp(bl, 0, 1);
                var v = hslToRgb(h, 1, 0.5);
                for (&v) |*x| x.* = x.* * (1 - w - bl) + w;
                return rgbF(v[0], v[1], v[2], al);
            }
            if (eq(n, "oklab")) {
                const L = frac(args.c[0], 1, ctx) orelse return null;
                const a = (if (args.c[1].head.kind == .percentage) args.c[1].head.num / 100 * 0.4 else number(args.c[1], ctx)) orelse return null;
                const b = (if (args.c[2].head.kind == .percentage) args.c[2].head.num / 100 * 0.4 else number(args.c[2], ctx)) orelse return null;
                const v = oklabToRgb(L, a, b);
                return rgbF(v[0], v[1], v[2], al);
            }
            if (eq(n, "oklch")) {
                const L = frac(args.c[0], 1, ctx) orelse return null;
                const C = (if (args.c[1].head.kind == .percentage) args.c[1].head.num / 100 * 0.4 else number(args.c[1], ctx)) orelse return null;
                const h = (hue(args.c[2], ctx) orelse return null) * std.math.pi / 180;
                const v = oklabToRgb(L, C * @cos(h), C * @sin(h));
                return rgbF(v[0], v[1], v[2], al);
            }
            return null;
        },
        else => return null,
    }
}

/// Whether a color function is one the engine knows but evaluates later (M2/M4):
/// for "unsupported" rather than "bad value" diagnostics.
pub fn laterColorFn(name: []const u8) bool {
    inline for (.{ "color-mix", "lab", "lch", "color", "light-dark", "contrast-color", "device-cmyk" }) |n| {
        if (std.ascii.eqlIgnoreCase(name, n)) return true;
    }
    return false;
}

const named = std.StaticStringMap(u32).initComptime(.{
    .{ "aliceblue", 0xf0f8ff },      .{ "antiquewhite", 0xfaebd7 },    .{ "aqua", 0x00ffff },
    .{ "aquamarine", 0x7fffd4 },     .{ "azure", 0xf0ffff },           .{ "beige", 0xf5f5dc },
    .{ "bisque", 0xffe4c4 },         .{ "black", 0x000000 },           .{ "blanchedalmond", 0xffebcd },
    .{ "blue", 0x0000ff },           .{ "blueviolet", 0x8a2be2 },      .{ "brown", 0xa52a2a },
    .{ "burlywood", 0xdeb887 },      .{ "cadetblue", 0x5f9ea0 },       .{ "chartreuse", 0x7fff00 },
    .{ "chocolate", 0xd2691e },      .{ "coral", 0xff7f50 },           .{ "cornflowerblue", 0x6495ed },
    .{ "cornsilk", 0xfff8dc },       .{ "crimson", 0xdc143c },         .{ "cyan", 0x00ffff },
    .{ "darkblue", 0x00008b },       .{ "darkcyan", 0x008b8b },        .{ "darkgoldenrod", 0xb8860b },
    .{ "darkgray", 0xa9a9a9 },       .{ "darkgreen", 0x006400 },       .{ "darkgrey", 0xa9a9a9 },
    .{ "darkkhaki", 0xbdb76b },      .{ "darkmagenta", 0x8b008b },     .{ "darkolivegreen", 0x556b2f },
    .{ "darkorange", 0xff8c00 },     .{ "darkorchid", 0x9932cc },      .{ "darkred", 0x8b0000 },
    .{ "darksalmon", 0xe9967a },     .{ "darkseagreen", 0x8fbc8f },    .{ "darkslateblue", 0x483d8b },
    .{ "darkslategray", 0x2f4f4f },  .{ "darkslategrey", 0x2f4f4f },   .{ "darkturquoise", 0x00ced1 },
    .{ "darkviolet", 0x9400d3 },     .{ "deeppink", 0xff1493 },        .{ "deepskyblue", 0x00bfff },
    .{ "dimgray", 0x696969 },        .{ "dimgrey", 0x696969 },         .{ "dodgerblue", 0x1e90ff },
    .{ "firebrick", 0xb22222 },      .{ "floralwhite", 0xfffaf0 },     .{ "forestgreen", 0x228b22 },
    .{ "fuchsia", 0xff00ff },        .{ "gainsboro", 0xdcdcdc },       .{ "ghostwhite", 0xf8f8ff },
    .{ "gold", 0xffd700 },           .{ "goldenrod", 0xdaa520 },       .{ "gray", 0x808080 },
    .{ "green", 0x008000 },          .{ "greenyellow", 0xadff2f },     .{ "grey", 0x808080 },
    .{ "honeydew", 0xf0fff0 },       .{ "hotpink", 0xff69b4 },         .{ "indianred", 0xcd5c5c },
    .{ "indigo", 0x4b0082 },         .{ "ivory", 0xfffff0 },           .{ "khaki", 0xf0e68c },
    .{ "lavender", 0xe6e6fa },       .{ "lavenderblush", 0xfff0f5 },   .{ "lawngreen", 0x7cfc00 },
    .{ "lemonchiffon", 0xfffacd },   .{ "lightblue", 0xadd8e6 },       .{ "lightcoral", 0xf08080 },
    .{ "lightcyan", 0xe0ffff },      .{ "lightgoldenrodyellow", 0xfafad2 }, .{ "lightgray", 0xd3d3d3 },
    .{ "lightgreen", 0x90ee90 },     .{ "lightgrey", 0xd3d3d3 },       .{ "lightpink", 0xffb6c1 },
    .{ "lightsalmon", 0xffa07a },    .{ "lightseagreen", 0x20b2aa },   .{ "lightskyblue", 0x87cefa },
    .{ "lightslategray", 0x778899 }, .{ "lightslategrey", 0x778899 },  .{ "lightsteelblue", 0xb0c4de },
    .{ "lightyellow", 0xffffe0 },    .{ "lime", 0x00ff00 },            .{ "limegreen", 0x32cd32 },
    .{ "linen", 0xfaf0e6 },          .{ "magenta", 0xff00ff },         .{ "maroon", 0x800000 },
    .{ "mediumaquamarine", 0x66cdaa }, .{ "mediumblue", 0x0000cd },    .{ "mediumorchid", 0xba55d3 },
    .{ "mediumpurple", 0x9370db },   .{ "mediumseagreen", 0x3cb371 },  .{ "mediumslateblue", 0x7b68ee },
    .{ "mediumspringgreen", 0x00fa9a }, .{ "mediumturquoise", 0x48d1cc }, .{ "mediumvioletred", 0xc71585 },
    .{ "midnightblue", 0x191970 },   .{ "mintcream", 0xf5fffa },       .{ "mistyrose", 0xffe4e1 },
    .{ "moccasin", 0xffe4b5 },       .{ "navajowhite", 0xffdead },     .{ "navy", 0x000080 },
    .{ "oldlace", 0xfdf5e6 },        .{ "olive", 0x808000 },           .{ "olivedrab", 0x6b8e23 },
    .{ "orange", 0xffa500 },         .{ "orangered", 0xff4500 },       .{ "orchid", 0xda70d6 },
    .{ "palegoldenrod", 0xeee8aa },  .{ "palegreen", 0x98fb98 },       .{ "paleturquoise", 0xafeeee },
    .{ "palevioletred", 0xdb7093 },  .{ "papayawhip", 0xffefd5 },      .{ "peachpuff", 0xffdab9 },
    .{ "peru", 0xcd853f },           .{ "pink", 0xffc0cb },            .{ "plum", 0xdda0dd },
    .{ "powderblue", 0xb0e0e6 },     .{ "purple", 0x800080 },          .{ "rebeccapurple", 0x663399 },
    .{ "red", 0xff0000 },            .{ "rosybrown", 0xbc8f8f },       .{ "royalblue", 0x4169e1 },
    .{ "saddlebrown", 0x8b4513 },    .{ "salmon", 0xfa8072 },          .{ "sandybrown", 0xf4a460 },
    .{ "seagreen", 0x2e8b57 },       .{ "seashell", 0xfff5ee },        .{ "sienna", 0xa0522d },
    .{ "silver", 0xc0c0c0 },         .{ "skyblue", 0x87ceeb },         .{ "slateblue", 0x6a5acd },
    .{ "slategray", 0x708090 },      .{ "slategrey", 0x708090 },       .{ "snow", 0xfffafa },
    .{ "springgreen", 0x00ff7f },    .{ "steelblue", 0x4682b4 },       .{ "tan", 0xd2b48c },
    .{ "teal", 0x008080 },           .{ "thistle", 0xd8bfd8 },         .{ "tomato", 0xff6347 },
    .{ "turquoise", 0x40e0d0 },      .{ "violet", 0xee82ee },          .{ "wheat", 0xf5deb3 },
    .{ "white", 0xffffff },          .{ "whitesmoke", 0xf5f5f5 },      .{ "yellow", 0xffff00 },
    .{ "yellowgreen", 0x9acd32 },
});

// ------------------------------------------------------------ tests

const tt = std.testing;

fn one(a: std.mem.Allocator, s: []const u8) !Comp {
    var it = Iter{ .toks = try tok.tokenize(a, s) };
    return it.next().?;
}

test "lengths, calc, colors, var" {
    var arena = std.heap.ArenaAllocator.init(tt.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const ctx = Ctx{ .em = 10, .rem = 16, .vw = 1000, .vh = 500 };
    try tt.expectEqual(@as(f64, 24), lengthPct(try one(a, "1.5rem"), ctx).?.px);
    try tt.expectEqual(@as(f64, 20), lengthPct(try one(a, "2em"), ctx).?.px);
    try tt.expectEqual(@as(f64, 100), lengthPct(try one(a, "10vw"), ctx).?.px);
    try tt.expect(lengthPct(try one(a, "50%"), ctx).?.isPct());
    try tt.expectEqual(@as(f64, 8), lengthPct(try one(a, "calc(0.25rem * 2)"), ctx).?.px);
    try tt.expectEqual(@as(f64, 50), lengthPct(try one(a, "calc(1 / 2 * 100%)"), ctx).?.pct);
    try tt.expectEqual(@as(f64, 26), lengthPct(try one(a, "calc(calc(1rem + 2px) + (4px * 2))"), ctx).?.px);
    try tt.expectEqual(@as(f64, 4), lengthPct(try one(a, "min(4px, 1rem)"), ctx).?.px);
    try tt.expectEqual(@as(f64, 12), lengthPct(try one(a, "clamp(12px, 1px, 20px)"), ctx).?.px);
    try tt.expectEqual(@as(?Lp, null), lengthPct(try one(a, "calc(1px + 2s)"), ctx));
    try tt.expectEqual(@as(f64, 150), timeOf(try one(a, "150ms"), ctx).?);
    try tt.expectEqual(@as(f64, 200), timeOf(try one(a, ".2s"), ctx).?);
    const C = struct {
        fn rgba(c: ?Color) [4]u8 {
            return c.?.rgba;
        }
    };
    try tt.expectEqual([4]u8{ 255, 255, 255, 255 }, C.rgba(color(try one(a, "#fff"), ctx)));
    try tt.expectEqual([4]u8{ 0x12, 0x34, 0x56, 0x78 }, C.rgba(color(try one(a, "#12345678"), ctx)));
    try tt.expectEqual([4]u8{ 255, 0, 0, 255 }, C.rgba(color(try one(a, "red"), ctx)));
    try tt.expectEqual([4]u8{ 0, 0, 0, 26 }, C.rgba(color(try one(a, "rgb(0 0 0 / 0.1)"), ctx)));
    try tt.expectEqual([4]u8{ 10, 20, 30, 128 }, C.rgba(color(try one(a, "rgba(10, 20, 30, .5)"), ctx)));
    try tt.expectEqual([4]u8{ 0, 255, 0, 255 }, C.rgba(color(try one(a, "hsl(120deg 100% 50%)"), ctx)));
    try tt.expectEqual([4]u8{ 255, 0, 0, 255 }, C.rgba(color(try one(a, "hsl(0, 100%, 50%)"), ctx)));
    try tt.expectEqual([4]u8{ 0, 0, 0, 0 }, C.rgba(color(try one(a, "transparent"), ctx)));
    // oklch white and Tailwind v4's blue-500 (oklch(62.3% 0.214 259.815), #2b7fff).
    try tt.expectEqual([4]u8{ 255, 255, 255, 255 }, C.rgba(color(try one(a, "oklch(100% 0 0)"), ctx)));
    const blue = C.rgba(color(try one(a, "oklch(62.3% 0.214 259.815)"), ctx));
    try tt.expectEqual([4]u8{ 0x2b, 0x7f, 0xff, 0xff }, blue);
    try tt.expect(color(try one(a, "rgb(1 2)"), ctx) == null);
    try tt.expectEqual(Color.current, color(try one(a, "currentColor"), ctx).?);
    // var(): substitution, fallbacks, empty fallback, nested fallbacks, missing.
    const Vars = struct {
        fn get(_: *const anyopaque, n: []const u8) ?[]const Token {
            if (std.mem.eql(u8, n, "--gap")) return &.{.{ .kind = .dimension, .num = 4, .text = "px" }};
            return null;
        }
    };
    const lk = Lookup{ .ctx = undefined, .get = Vars.get };
    const s1 = try substitute(a, try tok.tokenize(a, "calc(var(--gap) * 2)"), lk, 0);
    var it = Iter{ .toks = s1 };
    try tt.expectEqual(@as(f64, 8), lengthPct(it.next().?, ctx).?.px);
    const s2 = try substitute(a, try tok.tokenize(a, "var(--nope, var(--gap))"), lk, 0);
    try tt.expectEqual(@as(f64, 4), trim(s2)[0].num);
    const s3 = try substitute(a, try tok.tokenize(a, "a var(--x,) b"), lk, 0);
    try tt.expectEqual(@as(usize, 4), s3.len);
    try tt.expectError(error.Invalid, substitute(a, try tok.tokenize(a, "var(--nope)"), lk, 0));
}
