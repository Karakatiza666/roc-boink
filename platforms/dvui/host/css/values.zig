//! CSS values (docs/gpu/styling-css.md 4.4; CSS M1): component values over tokens,
//! `var()` substitution with fallbacks and cycle detection, `calc()`/`min()`/`max()`/
//! `clamp()`, lengths (px, rem, em, %, viewport units, absolute units), numbers, times,
//! angles, and colors (hex, named, `rgb[a]()`, `hsl[a]()`, `hwb()`, `oklab()`,
//! `oklch()`, `transparent`, `currentcolor`, and theme roles; CSS M2: `lab()`, `lch()`,
//! `color()`, `color-mix()` in every space, a role or `currentcolor` with an alpha).
//!
//! A value is parsed from the token slice of one declaration after substitution.
//! Colors end as 8-bit sRGB (gamut clipped), or a theme role the host resolves at
//! draw time (`--boink-primary` on a window is a `theme_token`).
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
        .{ "vw", 'w' },    .{ "vh", 'h' },    .{ "vmin", 'm' }, .{ "vmax", 'M' },
        .{ "dvw", 'w' },   .{ "dvh", 'h' },   .{ "svw", 'w' },  .{ "svh", 'h' },
        .{ "lvw", 'w' },   .{ "lvh", 'h' },   .{ "vi", 'w' },   .{ "vb", 'h' },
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

/// What `infinity` in `calc()` becomes.
pub const huge: f64 = 1e7;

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
                // `calc(infinity * 1px)` (Tailwind's `rounded-full`): a huge finite
                // value, so later arithmetic stays finite (CSS clamps it the same way).
                if (eq(t.text, "infinity")) return .{ .kind = .num, .v = huge };
                if (eq(t.text, "-infinity")) return .{ .kind = .num, .v = -huge };
                if (eq(t.text, "nan")) return .{ .kind = .num, .v = 0 };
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
            const px = std.math.clamp(q.v, -huge, huge);
            return .{ .px = px, .pct = q.pct, .has_pct = q.has_pct, .has_px = !q.has_pct or px != 0 };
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
    /// `currentcolor` with an alpha factor (`color-mix(in oklab, currentcolor 50%,
    /// transparent)`), resolved with the element's `color`.
    current_a: f64,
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

/// A color as floats: gamma-encoded sRGB, extended (not clipped, so a mix of
/// out-of-gamut colors stays exact until the end), and alpha.
const F4 = [4]f64;

fn hexF(v: [4]u8) F4 {
    return .{ @as(f64, @floatFromInt(v[0])) / 255, @as(f64, @floatFromInt(v[1])) / 255, @as(f64, @floatFromInt(v[2])) / 255, @as(f64, @floatFromInt(v[3])) / 255 };
}

/// The color of `c` as floats; null for a role, `currentcolor`, or not a color.
fn colorF(c: Comp, ctx: Ctx) ?F4 {
    const eq = std.ascii.eqlIgnoreCase;
    switch (c.head.kind) {
        .hash => return hexF(hex(c.head.text) orelse return null),
        .ident => {
            if (eq(c.head.text, "transparent")) return .{ 0, 0, 0, 0 };
            var buf: [32]u8 = undefined;
            if (c.head.text.len > buf.len) return null;
            const low = std.ascii.lowerString(&buf, c.head.text);
            const v = named.get(low) orelse return null;
            return hexF(.{ @intCast(v >> 16), @intCast((v >> 8) & 255), @intCast(v & 255), 255 });
        },
        .function => {
            if (!c.is_fn) return null;
            const n = c.head.text;
            if (eq(n, "color-mix")) return switch (mix(null, c.args, ctx) orelse return null) {
                .f => |f| f,
                else => null,
            };
            if (eq(n, "color")) return colorFn(c.args, ctx);
            const args = colorArgs(c.args) orelse return null;
            const al = alphaOf(args.alpha, ctx) orelse return null;
            if (eq(n, "rgb") or eq(n, "rgba")) {
                var v: [3]f64 = undefined;
                for (0..3) |k| v[k] = std.math.clamp(frac(args.c[k], 255, ctx) orelse return null, 0, 1);
                return .{ v[0], v[1], v[2], al };
            }
            if (eq(n, "hsl") or eq(n, "hsla")) {
                const h = hue(args.c[0], ctx) orelse return null;
                const s = frac(args.c[1], 100, ctx) orelse return null;
                const l = frac(args.c[2], 100, ctx) orelse return null;
                const v = hslToRgb(h, std.math.clamp(s, 0, 1), std.math.clamp(l, 0, 1));
                return .{ v[0], v[1], v[2], al };
            }
            if (eq(n, "hwb")) {
                const h = hue(args.c[0], ctx) orelse return null;
                const w = std.math.clamp(frac(args.c[1], 100, ctx) orelse return null, 0, 1);
                const bl = std.math.clamp(frac(args.c[2], 100, ctx) orelse return null, 0, 1);
                const v = fromSpace(.hwb, .{ h, w * 100, bl * 100 });
                return .{ v[0], v[1], v[2], al };
            }
            if (eq(n, "oklab") or eq(n, "oklch") or eq(n, "lab") or eq(n, "lch")) {
                const ok = n.len == 5;
                const polar = eq(n, "oklch") or eq(n, "lch");
                // L: 0..1 (oklab) or 0..100 (lab); a/b or C: percentages of 0.4/125 (C: 0.4/150).
                const l_scale: f64 = if (ok) 1 else 100;
                const ab_pct: f64 = if (ok) 0.4 else if (polar) 150 else 125;
                const L = (if (args.c[0].head.kind == .percentage) args.c[0].head.num / 100 * l_scale else if (args.c[0].head.isIdent("none")) 0 else number(args.c[0], ctx)) orelse return null;
                const x = (if (args.c[1].head.kind == .percentage) args.c[1].head.num / 100 * ab_pct else if (args.c[1].head.isIdent("none")) 0 else number(args.c[1], ctx)) orelse return null;
                var y: f64 = undefined;
                if (polar) {
                    y = hue(args.c[2], ctx) orelse return null;
                } else {
                    y = (if (args.c[2].head.kind == .percentage) args.c[2].head.num / 100 * ab_pct else if (args.c[2].head.isIdent("none")) 0 else number(args.c[2], ctx)) orelse return null;
                }
                const space: Space = if (ok) (if (polar) .oklch else .oklab) else (if (polar) .lch else .lab);
                const v = fromSpace(space, .{ L, x, y });
                return .{ v[0], v[1], v[2], al };
            }
            return null;
        },
        else => return null,
    }
}

/// `color(<space> c1 c2 c3 [/ a])` for the rectangular spaces.
fn colorFn(args: []const Token, ctx: Ctx) ?F4 {
    var it = Iter{ .toks = args };
    const sp = it.next() orelse return null;
    if (sp.head.kind != .ident) return null;
    const space = spaceOf(sp.head.text) orelse return null;
    switch (space) {
        .srgb, .srgb_linear, .xyz_d65, .xyz_d50 => {},
        else => return null,
    }
    const rest = colorArgs(args[it.i..]) orelse return null;
    const al = alphaOf(rest.alpha, ctx) orelse return null;
    var v: [3]f64 = undefined;
    for (0..3) |k| v[k] = frac(rest.c[k], 1, ctx) orelse return null;
    const s = fromSpace(space, v);
    return .{ s[0], s[1], s[2], al };
}

/// The interpolation spaces of `color-mix()` (CSS Color 5).
pub const Space = enum { srgb, srgb_linear, xyz_d65, xyz_d50, lab, lch, oklab, oklch, hsl, hwb };

fn spaceOf(s: []const u8) ?Space {
    const eq = std.ascii.eqlIgnoreCase;
    if (eq(s, "srgb")) return .srgb;
    if (eq(s, "srgb-linear")) return .srgb_linear;
    if (eq(s, "xyz") or eq(s, "xyz-d65")) return .xyz_d65;
    if (eq(s, "xyz-d50")) return .xyz_d50;
    if (eq(s, "lab")) return .lab;
    if (eq(s, "lch")) return .lch;
    if (eq(s, "oklab")) return .oklab;
    if (eq(s, "oklch")) return .oklch;
    if (eq(s, "hsl")) return .hsl;
    if (eq(s, "hwb")) return .hwb;
    return null;
}

fn polarSpace(s: Space) bool {
    return s == .lch or s == .oklch or s == .hsl or s == .hwb;
}

/// The hue's index in a polar space's coordinates.
fn hueIndex(s: Space) usize {
    return if (s == .hsl or s == .hwb) 0 else 2;
}

fn srgbToLin(x: f64) f64 {
    const s: f64 = if (x < 0) -1.0 else 1.0;
    const a = @abs(x);
    return if (a <= 0.04045) x / 12.92 else s * std.math.pow(f64, (a + 0.055) / 1.055, 2.4);
}

fn mul3(m: [9]f64, v: [3]f64) [3]f64 {
    return .{ m[0] * v[0] + m[1] * v[1] + m[2] * v[2], m[3] * v[0] + m[4] * v[1] + m[5] * v[2], m[6] * v[0] + m[7] * v[1] + m[8] * v[2] };
}

// CSS Color 4 sample code matrices.
const lin_to_xyz65 = [9]f64{ 0.41239079926595934, 0.357584339383878, 0.1804807884018343, 0.21263900587151027, 0.715168678767756, 0.07219231536073371, 0.01933081871559182, 0.11919477979462598, 0.9505321522496607 };
const xyz65_to_lin = [9]f64{ 3.2409699419045226, -1.537383177570094, -0.4986107602930034, -0.9692436362808796, 1.8759675015077202, 0.04155505740717559, 0.05563007969699366, -0.20397695888897652, 1.0569715142428786 };
const d65_to_d50 = [9]f64{ 1.0479298208405488, 0.022946793341019088, -0.05019222954313557, 0.029627815688159344, 0.990434484573249, -0.01707382502938514, -0.009243058152591178, 0.015055144896577895, 0.7518742899580008 };
const d50_to_d65 = [9]f64{ 0.9554734527042182, -0.023098536874261423, 0.0632593086610217, -0.028369706963208136, 1.0099954580058226, 0.021041398966943008, 0.012314001688319899, -0.020507696433477912, 1.3303659366080753 };
const d50_white = [3]f64{ 0.3457 / 0.3585, 1.0, (1.0 - 0.3457 - 0.3585) / 0.3585 };
const lab_k: f64 = 24389.0 / 27.0;
const lab_e: f64 = 216.0 / 24389.0;

fn linToOklab(v: [3]f64) [3]f64 {
    const l = std.math.cbrt(0.4122214708 * v[0] + 0.5363325363 * v[1] + 0.0514459929 * v[2]);
    const m = std.math.cbrt(0.2119034982 * v[0] + 0.6806995451 * v[1] + 0.1073969566 * v[2]);
    const s = std.math.cbrt(0.0883024619 * v[0] + 0.2817188376 * v[1] + 0.6299787005 * v[2]);
    return .{
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    };
}

fn oklabToLin(L: f64, a: f64, b: f64) [3]f64 {
    const l_ = L + 0.3963377774 * a + 0.2158037573 * b;
    const m_ = L - 0.1055613458 * a - 0.0638541728 * b;
    const s_ = L - 0.0894841775 * a - 1.2914855480 * b;
    const l = l_ * l_ * l_;
    const m = m_ * m_ * m_;
    const s = s_ * s_ * s_;
    return .{
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    };
}

fn xyz50ToLab(v: [3]f64) [3]f64 {
    var f: [3]f64 = undefined;
    for (0..3) |k| {
        const x = v[k] / d50_white[k];
        f[k] = if (x > lab_e) std.math.cbrt(x) else (lab_k * x + 16) / 116;
    }
    return .{ 116 * f[1] - 16, 500 * (f[0] - f[1]), 200 * (f[1] - f[2]) };
}

fn labToXyz50(v: [3]f64) [3]f64 {
    const f1 = (v[0] + 16) / 116;
    const f0 = v[1] / 500 + f1;
    const f2 = f1 - v[2] / 200;
    const x = if (f0 * f0 * f0 > lab_e) f0 * f0 * f0 else (116 * f0 - 16) / lab_k;
    const y = if (v[0] > lab_k * lab_e) f1 * f1 * f1 else v[0] / lab_k;
    const z = if (f2 * f2 * f2 > lab_e) f2 * f2 * f2 else (116 * f2 - 16) / lab_k;
    return .{ x * d50_white[0], y * d50_white[1], z * d50_white[2] };
}

fn toPolar(v: [3]f64) [3]f64 {
    const c = @sqrt(v[1] * v[1] + v[2] * v[2]);
    var h = std.math.atan2(v[2], v[1]) * 180 / std.math.pi;
    if (h < 0) h += 360;
    return .{ v[0], c, h };
}

fn fromPolar(v: [3]f64) [3]f64 {
    const h = v[2] * std.math.pi / 180;
    return .{ v[0], v[1] * @cos(h), v[1] * @sin(h) };
}

fn rgbToHsl(v: [3]f64) [3]f64 {
    const mx = @max(v[0], @max(v[1], v[2]));
    const mn = @min(v[0], @min(v[1], v[2]));
    const l = (mx + mn) / 2;
    const d = mx - mn;
    var h: f64 = 0;
    var s: f64 = 0;
    if (d != 0) {
        s = if (l == 0 or l == 1) 0 else (mx - l) / @min(l, 1 - l);
        if (mx == v[0]) h = (v[1] - v[2]) / d + @as(f64, if (v[1] < v[2]) 6 else 0) else if (mx == v[1]) h = (v[2] - v[0]) / d + 2 else h = (v[0] - v[1]) / d + 4;
        h *= 60;
    }
    return .{ h, s * 100, l * 100 };
}

/// Extended sRGB to `space`'s coordinates.
pub fn toSpace(space: Space, rgb: [3]f64) [3]f64 {
    const lin = [3]f64{ srgbToLin(rgb[0]), srgbToLin(rgb[1]), srgbToLin(rgb[2]) };
    return switch (space) {
        .srgb => rgb,
        .srgb_linear => lin,
        .xyz_d65 => mul3(lin_to_xyz65, lin),
        .xyz_d50 => mul3(d65_to_d50, mul3(lin_to_xyz65, lin)),
        .lab => xyz50ToLab(mul3(d65_to_d50, mul3(lin_to_xyz65, lin))),
        .lch => toPolar(xyz50ToLab(mul3(d65_to_d50, mul3(lin_to_xyz65, lin)))),
        .oklab => linToOklab(lin),
        .oklch => toPolar(linToOklab(lin)),
        .hsl => rgbToHsl(rgb),
        .hwb => blk: {
            const h = rgbToHsl(rgb)[0];
            break :blk .{ h, @min(rgb[0], @min(rgb[1], rgb[2])) * 100, (1 - @max(rgb[0], @max(rgb[1], rgb[2]))) * 100 };
        },
    };
}

/// `space`'s coordinates to extended sRGB.
pub fn fromSpace(space: Space, v: [3]f64) [3]f64 {
    const lin: [3]f64 = switch (space) {
        .srgb => return v,
        .hsl => return hslToRgb(v[0], std.math.clamp(v[1] / 100, 0, 1), std.math.clamp(v[2] / 100, 0, 1)),
        .hwb => {
            var w = std.math.clamp(v[1] / 100, 0, 1);
            var bl = std.math.clamp(v[2] / 100, 0, 1);
            if (w + bl >= 1) {
                const g = w / (w + bl);
                return .{ g, g, g };
            }
            w = std.math.clamp(w, 0, 1);
            bl = std.math.clamp(bl, 0, 1);
            var c = hslToRgb(v[0], 1, 0.5);
            for (&c) |*x| x.* = x.* * (1 - w - bl) + w;
            return c;
        },
        .srgb_linear => v,
        .xyz_d65 => mul3(xyz65_to_lin, v),
        .xyz_d50 => mul3(xyz65_to_lin, mul3(d50_to_d65, v)),
        .lab => mul3(xyz65_to_lin, mul3(d50_to_d65, labToXyz50(v))),
        .lch => mul3(xyz65_to_lin, mul3(d50_to_d65, labToXyz50(fromPolar(v)))),
        .oklab => oklabToLin(v[0], v[1], v[2]),
        .oklch => blk: {
            const r = fromPolar(v);
            break :blk oklabToLin(r[0], r[1], r[2]);
        },
    };
    return .{ linToSrgb(lin[0]), linToSrgb(lin[1]), linToSrgb(lin[2]) };
}

const HueMethod = enum { shorter, longer, increasing, decreasing };

/// One side of a `color-mix()`: a color, or a theme role with an alpha (`currentcolor`
/// cannot be mixed before draw time).
const Side = union(enum) { f: F4, token: struct { name: []const u8, alpha: f64 }, current: f64 };

/// A role with an alpha factor is written `name*alpha` (`primary*0.1`): the host
/// multiplies the role's alpha by it at draw time.
pub fn tokenAlpha(t: []const u8) struct { name: []const u8, alpha: f64 } {
    if (std.mem.indexOfScalar(u8, t, '*')) |star| {
        const al = std.fmt.parseFloat(f64, t[star + 1 ..]) catch 1;
        return .{ .name = t[0..star], .alpha = al };
    }
    return .{ .name = t, .alpha = 1 };
}

fn sideOf(c: Comp, a: ?std.mem.Allocator, ctx: Ctx) ?Side {
    if (c.head.kind == .theme_token) return .{ .token = .{ .name = c.head.text, .alpha = 1 } };
    if (c.is_fn and std.ascii.eqlIgnoreCase(c.head.text, "color-mix")) return mix(a, c.args, ctx);
    if (c.head.kind == .ident and std.ascii.eqlIgnoreCase(c.head.text, "currentcolor")) return .{ .current = 1 };
    return .{ .f = colorF(c, ctx) orelse return null };
}

/// `color-mix(in <space> [<hue> hue], <color> [<p>], <color> [<p>])` (CSS Color 5).
/// Two colors mix in `space` with premultiplied alpha. A theme role mixes only with
/// `transparent` or with itself (the result is the role with an alpha factor), which is
/// what Tailwind's opacity modifiers emit (`bg-primary/10`).
fn mix(a: ?std.mem.Allocator, args: []const Token, ctx: Ctx) ?Side {
    const parts = blk: {
        var out: [3][]const Token = undefined;
        var n: usize = 0;
        var depth: usize = 0;
        var start: usize = 0;
        for (args, 0..) |t, k| {
            switch (t.kind) {
                .function, .lparen => depth += 1,
                .rparen => depth -|= 1,
                .comma => if (depth == 0) {
                    if (n == 3) return null;
                    out[n] = args[start..k];
                    n += 1;
                    start = k + 1;
                },
                else => {},
            }
        }
        if (n != 2) return null;
        out[2] = args[start..];
        break :blk out;
    };
    // The interpolation method.
    var it = Iter{ .toks = parts[0] };
    const in_kw = it.next() orelse return null;
    if (!in_kw.head.isIdent("in")) return null;
    const sp = it.next() orelse return null;
    if (sp.head.kind != .ident) return null;
    const space = spaceOf(sp.head.text) orelse return null;
    var method: HueMethod = .shorter;
    if (it.next()) |m| {
        if (!polarSpace(space)) return null;
        method = std.meta.stringToEnum(HueMethod, m.head.text) orelse return null;
        const h = it.next() orelse return null;
        if (!h.head.isIdent("hue") or !it.done()) return null;
    }
    // The two colors and their percentages.
    var sides: [2]Side = undefined;
    var pcts: [2]?f64 = .{ null, null };
    for (0..2) |k| {
        var ci = Iter{ .toks = parts[k + 1] };
        var col: ?Side = null;
        while (ci.next()) |c| {
            if (c.head.kind == .percentage and pcts[k] == null) {
                pcts[k] = c.head.num;
                continue;
            }
            if (c.is_fn and pcts[k] == null and col != null and isMathFn(c.head.text)) {
                const q = mathFn(c.head.text, c.args, ctx) orelse return null;
                if (q.kind != .len or !q.has_pct or q.v != 0) return null;
                pcts[k] = q.pct;
                continue;
            }
            if (col != null) return null;
            col = sideOf(c, a, ctx) orelse return null;
        }
        sides[k] = col orelse return null;
        if (pcts[k]) |p| if (p < 0 or p > 100) return null;
    }
    var p1 = pcts[0] orelse if (pcts[1]) |p| 100 - p else 50;
    var p2 = pcts[1] orelse 100 - p1;
    const sum = p1 + p2;
    if (sum <= 0) return null;
    const mult = @min(sum, 100) / 100;
    p1 /= sum;
    p2 /= sum;
    // Roles and `currentcolor`: only with transparent or with themselves.
    if (sides[0] != .f or sides[1] != .f) {
        const al = struct {
            fn f(s: Side) ?f64 {
                return switch (s) {
                    .f => |x| if (x[3] == 0) 0 else null,
                    .token => |t| t.alpha,
                    .current => |c| c,
                };
            }
        }.f;
        const a0 = al(sides[0]) orelse return null;
        const a1 = al(sides[1]) orelse return null;
        const alpha = (a0 * p1 + a1 * p2) * mult;
        const k: usize = if (sides[0] != .f) 0 else 1;
        const o = sides[1 - k];
        switch (sides[k]) {
            .token => |tk| {
                if (o == .current or (o == .token and !std.mem.eql(u8, o.token.name, tk.name))) return null;
                return .{ .token = .{ .name = tk.name, .alpha = alpha } };
            },
            .current => {
                if (o == .token) return null;
                return .{ .current = alpha };
            },
            .f => unreachable,
        }
    }
    const c1 = sides[0].f;
    const c2 = sides[1].f;
    var x = toSpace(space, .{ c1[0], c1[1], c1[2] });
    var y = toSpace(space, .{ c2[0], c2[1], c2[2] });
    const polar = polarSpace(space);
    const hi = hueIndex(space);
    // A powerless hue (an achromatic color) takes the other color's hue; a fully
    // transparent color's components are missing and take the other's.
    if (polar) {
        const chroma = struct {
            fn f(s: Space, v: [3]f64) f64 {
                return switch (s) {
                    .hsl => v[1] / 100,
                    .hwb => 1 - (v[1] + v[2]) / 100,
                    .lch => v[1] / 150,
                    else => v[1] / 0.4,
                };
            }
        }.f;
        const xg = chroma(space, x) < 1e-4;
        const yg = chroma(space, y) < 1e-4;
        if (xg and !yg) x[hi] = y[hi];
        if (yg and !xg) y[hi] = x[hi];
    }
    if (c1[3] == 0) x = y;
    if (c2[3] == 0) y = x;
    if (polar) {
        var d = y[hi] - x[hi];
        switch (method) {
            .shorter => {
                if (d > 180) x[hi] += 360 else if (d < -180) y[hi] += 360;
            },
            .longer => {
                if (d > 0 and d < 180) x[hi] += 360 else if (d > -180 and d <= 0) y[hi] += 360;
            },
            .increasing => if (d < 0) {
                y[hi] += 360;
            },
            .decreasing => if (d > 0) {
                x[hi] += 360;
            },
        }
        d = 0;
    }
    const alpha = c1[3] * p1 + c2[3] * p2;
    var r: [3]f64 = undefined;
    for (0..3) |k| {
        if (polar and k == hi) {
            r[k] = x[k] * p1 + y[k] * p2;
            continue;
        }
        const pm = x[k] * c1[3] * p1 + y[k] * c2[3] * p2;
        r[k] = if (alpha == 0) x[k] * p1 + y[k] * p2 else pm / alpha;
    }
    if (polar) r[hi] = @mod(r[hi], 360.0);
    const s = fromSpace(space, r);
    return .{ .f = .{ s[0], s[1], s[2], alpha * mult } };
}

fn isMathFn(n: []const u8) bool {
    const eq = std.ascii.eqlIgnoreCase;
    return eq(n, "calc") or eq(n, "min") or eq(n, "max") or eq(n, "clamp");
}

fn finish(f: F4) Color {
    return rgbF(f[0], f[1], f[2], f[3]);
}

/// A color value. A theme role mixed by `color-mix()` needs `a` (its name gets an
/// alpha factor); without an allocator such a mix is invalid.
pub fn colorA(a: ?std.mem.Allocator, c: Comp, ctx: Ctx) ?Color {
    switch (c.head.kind) {
        .theme_token => return .{ .token = c.head.text },
        .ident => if (std.ascii.eqlIgnoreCase(c.head.text, "currentcolor")) return .current,
        .function => if (c.is_fn and std.ascii.eqlIgnoreCase(c.head.text, "color-mix")) {
            switch (mix(a, c.args, ctx) orelse return null) {
                .f => |f| return finish(f),
                .current => |al| return if (al >= 0.9995) .current else .{ .current_a = al },
                .token => |t| {
                    if (t.alpha >= 0.9995) return .{ .token = t.name };
                    const al = a orelse return null;
                    return .{ .token = std.fmt.allocPrint(al, "{s}*{d:.3}", .{ t.name, t.alpha }) catch return null };
                },
            }
        },
        else => {},
    }
    return finish(colorF(c, ctx) orelse return null);
}

pub fn color(c: Comp, ctx: Ctx) ?Color {
    return colorA(null, c, ctx);
}

/// Whether a color function is one the engine knows but does not evaluate (M4):
/// for "unsupported" rather than "bad value" diagnostics.
pub fn laterColorFn(name: []const u8) bool {
    inline for (.{ "light-dark", "contrast-color", "device-cmyk" }) |n| {
        if (std.ascii.eqlIgnoreCase(name, n)) return true;
    }
    return false;
}

const named = std.StaticStringMap(u32).initComptime(.{
    .{ "aliceblue", 0xf0f8ff },         .{ "antiquewhite", 0xfaebd7 },         .{ "aqua", 0x00ffff },
    .{ "aquamarine", 0x7fffd4 },        .{ "azure", 0xf0ffff },                .{ "beige", 0xf5f5dc },
    .{ "bisque", 0xffe4c4 },            .{ "black", 0x000000 },                .{ "blanchedalmond", 0xffebcd },
    .{ "blue", 0x0000ff },              .{ "blueviolet", 0x8a2be2 },           .{ "brown", 0xa52a2a },
    .{ "burlywood", 0xdeb887 },         .{ "cadetblue", 0x5f9ea0 },            .{ "chartreuse", 0x7fff00 },
    .{ "chocolate", 0xd2691e },         .{ "coral", 0xff7f50 },                .{ "cornflowerblue", 0x6495ed },
    .{ "cornsilk", 0xfff8dc },          .{ "crimson", 0xdc143c },              .{ "cyan", 0x00ffff },
    .{ "darkblue", 0x00008b },          .{ "darkcyan", 0x008b8b },             .{ "darkgoldenrod", 0xb8860b },
    .{ "darkgray", 0xa9a9a9 },          .{ "darkgreen", 0x006400 },            .{ "darkgrey", 0xa9a9a9 },
    .{ "darkkhaki", 0xbdb76b },         .{ "darkmagenta", 0x8b008b },          .{ "darkolivegreen", 0x556b2f },
    .{ "darkorange", 0xff8c00 },        .{ "darkorchid", 0x9932cc },           .{ "darkred", 0x8b0000 },
    .{ "darksalmon", 0xe9967a },        .{ "darkseagreen", 0x8fbc8f },         .{ "darkslateblue", 0x483d8b },
    .{ "darkslategray", 0x2f4f4f },     .{ "darkslategrey", 0x2f4f4f },        .{ "darkturquoise", 0x00ced1 },
    .{ "darkviolet", 0x9400d3 },        .{ "deeppink", 0xff1493 },             .{ "deepskyblue", 0x00bfff },
    .{ "dimgray", 0x696969 },           .{ "dimgrey", 0x696969 },              .{ "dodgerblue", 0x1e90ff },
    .{ "firebrick", 0xb22222 },         .{ "floralwhite", 0xfffaf0 },          .{ "forestgreen", 0x228b22 },
    .{ "fuchsia", 0xff00ff },           .{ "gainsboro", 0xdcdcdc },            .{ "ghostwhite", 0xf8f8ff },
    .{ "gold", 0xffd700 },              .{ "goldenrod", 0xdaa520 },            .{ "gray", 0x808080 },
    .{ "green", 0x008000 },             .{ "greenyellow", 0xadff2f },          .{ "grey", 0x808080 },
    .{ "honeydew", 0xf0fff0 },          .{ "hotpink", 0xff69b4 },              .{ "indianred", 0xcd5c5c },
    .{ "indigo", 0x4b0082 },            .{ "ivory", 0xfffff0 },                .{ "khaki", 0xf0e68c },
    .{ "lavender", 0xe6e6fa },          .{ "lavenderblush", 0xfff0f5 },        .{ "lawngreen", 0x7cfc00 },
    .{ "lemonchiffon", 0xfffacd },      .{ "lightblue", 0xadd8e6 },            .{ "lightcoral", 0xf08080 },
    .{ "lightcyan", 0xe0ffff },         .{ "lightgoldenrodyellow", 0xfafad2 }, .{ "lightgray", 0xd3d3d3 },
    .{ "lightgreen", 0x90ee90 },        .{ "lightgrey", 0xd3d3d3 },            .{ "lightpink", 0xffb6c1 },
    .{ "lightsalmon", 0xffa07a },       .{ "lightseagreen", 0x20b2aa },        .{ "lightskyblue", 0x87cefa },
    .{ "lightslategray", 0x778899 },    .{ "lightslategrey", 0x778899 },       .{ "lightsteelblue", 0xb0c4de },
    .{ "lightyellow", 0xffffe0 },       .{ "lime", 0x00ff00 },                 .{ "limegreen", 0x32cd32 },
    .{ "linen", 0xfaf0e6 },             .{ "magenta", 0xff00ff },              .{ "maroon", 0x800000 },
    .{ "mediumaquamarine", 0x66cdaa },  .{ "mediumblue", 0x0000cd },           .{ "mediumorchid", 0xba55d3 },
    .{ "mediumpurple", 0x9370db },      .{ "mediumseagreen", 0x3cb371 },       .{ "mediumslateblue", 0x7b68ee },
    .{ "mediumspringgreen", 0x00fa9a }, .{ "mediumturquoise", 0x48d1cc },      .{ "mediumvioletred", 0xc71585 },
    .{ "midnightblue", 0x191970 },      .{ "mintcream", 0xf5fffa },            .{ "mistyrose", 0xffe4e1 },
    .{ "moccasin", 0xffe4b5 },          .{ "navajowhite", 0xffdead },          .{ "navy", 0x000080 },
    .{ "oldlace", 0xfdf5e6 },           .{ "olive", 0x808000 },                .{ "olivedrab", 0x6b8e23 },
    .{ "orange", 0xffa500 },            .{ "orangered", 0xff4500 },            .{ "orchid", 0xda70d6 },
    .{ "palegoldenrod", 0xeee8aa },     .{ "palegreen", 0x98fb98 },            .{ "paleturquoise", 0xafeeee },
    .{ "palevioletred", 0xdb7093 },     .{ "papayawhip", 0xffefd5 },           .{ "peachpuff", 0xffdab9 },
    .{ "peru", 0xcd853f },              .{ "pink", 0xffc0cb },                 .{ "plum", 0xdda0dd },
    .{ "powderblue", 0xb0e0e6 },        .{ "purple", 0x800080 },               .{ "rebeccapurple", 0x663399 },
    .{ "red", 0xff0000 },               .{ "rosybrown", 0xbc8f8f },            .{ "royalblue", 0x4169e1 },
    .{ "saddlebrown", 0x8b4513 },       .{ "salmon", 0xfa8072 },               .{ "sandybrown", 0xf4a460 },
    .{ "seagreen", 0x2e8b57 },          .{ "seashell", 0xfff5ee },             .{ "sienna", 0xa0522d },
    .{ "silver", 0xc0c0c0 },            .{ "skyblue", 0x87ceeb },              .{ "slateblue", 0x6a5acd },
    .{ "slategray", 0x708090 },         .{ "slategrey", 0x708090 },            .{ "snow", 0xfffafa },
    .{ "springgreen", 0x00ff7f },       .{ "steelblue", 0x4682b4 },            .{ "tan", 0xd2b48c },
    .{ "teal", 0x008080 },              .{ "thistle", 0xd8bfd8 },              .{ "tomato", 0xff6347 },
    .{ "turquoise", 0x40e0d0 },         .{ "violet", 0xee82ee },               .{ "wheat", 0xf5deb3 },
    .{ "white", 0xffffff },             .{ "whitesmoke", 0xf5f5f5 },           .{ "yellow", 0xffff00 },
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
    // CSS M2: a theme role in color-mix() (Tailwind's `bg-primary/10`): the role with an
    // alpha factor, resolved at draw time; mixed with another color it is invalid.
    {
        const mk = struct {
            fn f(al: std.mem.Allocator, src: []const u8) !Comp {
                const ts = try tok.tokenize(al, src);
                for (ts) |*x| if (x.kind == .ident and std.mem.eql(u8, x.text, "ROLE")) {
                    x.* = .{ .kind = .theme_token, .text = "primary" };
                };
                var it2 = Iter{ .toks = ts };
                return it2.next().?;
            }
        }.f;
        try tt.expectEqualStrings("primary*0.100", colorA(a, try mk(a, "color-mix(in oklab, ROLE 10%, transparent)"), ctx).?.token);
        try tt.expectEqualStrings("primary", colorA(a, try mk(a, "color-mix(in srgb, ROLE, ROLE)"), ctx).?.token);
        try tt.expect(colorA(a, try mk(a, "color-mix(in srgb, ROLE, red)"), ctx) == null);
        try tt.expect(color(try mk(a, "color-mix(in srgb, ROLE 50%, transparent)"), ctx) == null);
        try tt.expectEqual(@as(f64, 0.5), tokenAlpha("primary*0.5").alpha);
    }
    // calc(infinity * 1px): a huge finite length.
    try tt.expectEqual(huge, lengthPct(try one(a, "calc(infinity * 1px)"), ctx).?.px);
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
