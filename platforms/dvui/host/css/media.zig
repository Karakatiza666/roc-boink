//! `@media` and `@supports` (docs/gpu/styling-css.md 4.5; CSS M1).
//!
//! A media query list is kept as its tokens and evaluated per OS window whenever the
//! window's media change (`Env`): `width`/`height` with `min-`/`max-` and the range
//! syntax (`(width >= 48rem)`, `(40rem <= width < 64rem)`), `orientation`,
//! `aspect-ratio`, `resolution`, `prefers-color-scheme`, `prefers-reduced-motion`,
//! `prefers-contrast`, `hover`/`any-hover`, `pointer`/`any-pointer`; media types
//! `all`/`screen` match, `print` does not; `and`, `or`, `not`, `only`, commas.
//! `@supports` is answered once, at parse, from what the engine really parses.
const std = @import("std");
const tok = @import("tokenizer.zig");
const values = @import("values.zig");
const Token = tok.Token;

pub const Env = struct {
    width: f64 = 800,
    height: f64 = 600,
    dark: bool = false,
    reduced_motion: bool = false,
    scale: f64 = 1,
    rem: f64 = 16,
};

/// Which inputs a query read (for invalidation: a resize only matters to `size`).
pub const Uses = packed struct(u8) {
    size: bool = false,
    scheme: bool = false,
    motion: bool = false,
    _: u5 = 0,
};

const P = struct {
    toks: []const Token,
    i: usize = 0,
    env: Env,
    uses: *Uses,

    fn ws(p: *P) void {
        while (p.i < p.toks.len and p.toks[p.i].kind == .whitespace) p.i += 1;
    }

    fn peek(p: *P) ?Token {
        p.ws();
        return if (p.i < p.toks.len) p.toks[p.i] else null;
    }

    /// One query (up to a comma or the end).
    fn query(p: *P) bool {
        var neg = false;
        var t = p.peek() orelse return true;
        if (t.isIdent("not")) {
            neg = true;
            p.i += 1;
            t = p.peek() orelse return false;
        } else if (t.isIdent("only")) {
            p.i += 1;
            t = p.peek() orelse return false;
        }
        var ok = true;
        if (t.kind == .ident and !t.isIdent("not")) {
            const ty = t.text;
            p.i += 1;
            ok = std.ascii.eqlIgnoreCase(ty, "all") or std.ascii.eqlIgnoreCase(ty, "screen");
            const n = p.peek() orelse return ok != neg;
            if (n.isIdent("and")) {
                p.i += 1;
                ok = p.condition() and ok;
            }
        } else {
            ok = p.condition();
        }
        return ok != neg;
    }

    fn condition(p: *P) bool {
        var t = p.peek() orelse return false;
        if (t.isIdent("not")) {
            p.i += 1;
            return !p.inParens();
        }
        var r = p.inParens();
        while (true) {
            t = p.peek() orelse return r;
            if (t.isIdent("and")) {
                p.i += 1;
                r = p.inParens() and r;
            } else if (t.isIdent("or")) {
                p.i += 1;
                r = p.inParens() or r;
            } else return r;
        }
    }

    fn inParens(p: *P) bool {
        const t = p.peek() orelse return false;
        if (t.kind == .function) {
            // A general enclosed: false.
            p.i = values.closeOf(p.toks, p.i);
            return false;
        }
        if (t.kind != .lparen) return false;
        const end = values.closeOf(p.toks, p.i);
        const inner = p.toks[p.i + 1 .. end - 1];
        p.i = end;
        var sub = P{ .toks = inner, .env = p.env, .uses = p.uses };
        const f = sub.peek() orelse return false;
        if (f.kind == .lparen or f.isIdent("not")) return sub.condition();
        return sub.feature();
    }

    fn feature(p: *P) bool {
        // Collect the parts: a name, operators, values.
        var parts: [5]Token = undefined;
        var n: usize = 0;
        while (p.peek()) |t| {
            if (n == parts.len) return false;
            // `<=`, `>=`: two delim tokens.
            if (t.kind == .delim and (t.isDelim('<') or t.isDelim('>')) and p.i + 1 < p.toks.len and p.toks[p.i + 1].isDelim('=')) {
                parts[n] = .{ .kind = .delim, .text = if (t.isDelim('<')) "<=" else ">=" };
                p.i += 2;
            } else {
                parts[n] = t;
                p.i += 1;
            }
            n += 1;
        }
        if (n == 0) return false;
        if (n == 1) return p.boolean(parts[0]);
        if (n == 3 and parts[1].kind == .colon) return p.plain(parts[0], parts[2]);
        // `/` ratios: `aspect-ratio: 16/9` arrives as 5 parts.
        if (n == 5 and parts[1].kind == .colon and parts[3].isDelim('/')) {
            const r = parts[2].num / @max(parts[4].num, 1e-9);
            return p.plainNum(parts[0], r);
        }
        if (n == 3) return p.range(parts[0], parts[1], parts[2]);
        if (n == 5) {
            // `a <= width < b`: two ranges.
            return p.range(parts[0], parts[1], parts[2]) and p.range(parts[2], parts[3], parts[4]);
        }
        return false;
    }

    fn sizeOf(p: *P, name: []const u8) ?f64 {
        const eq = std.ascii.eqlIgnoreCase;
        if (eq(name, "width") or eq(name, "inline-size")) {
            p.uses.size = true;
            return p.env.width;
        }
        if (eq(name, "height") or eq(name, "block-size")) {
            p.uses.size = true;
            return p.env.height;
        }
        if (eq(name, "aspect-ratio")) {
            p.uses.size = true;
            return p.env.width / @max(p.env.height, 1);
        }
        if (eq(name, "resolution")) return p.env.scale;
        return null;
    }

    fn len(p: *P, t: Token) ?f64 {
        if (t.kind == .number) return t.num;
        if (t.kind == .dimension) {
            if (std.ascii.eqlIgnoreCase(t.text, "dppx") or std.ascii.eqlIgnoreCase(t.text, "x")) return t.num;
            if (std.ascii.eqlIgnoreCase(t.text, "dpi")) return t.num / 96;
            const c = values.Comp{ .head = t };
            const l = values.lengthPct(c, .{ .em = p.env.rem, .rem = p.env.rem, .vw = p.env.width, .vh = p.env.height }) orelse return null;
            return l.px;
        }
        return null;
    }

    fn range(p: *P, a: Token, op: Token, b: Token) bool {
        if (op.kind != .delim) return false;
        // `name op value` or `value op name`.
        var name_left = true;
        var v: f64 = undefined;
        var feat: f64 = undefined;
        if (a.kind == .ident) {
            feat = p.sizeOf(a.text) orelse return false;
            v = p.len(b) orelse return false;
        } else {
            name_left = false;
            feat = p.sizeOf(b.text) orelse return false;
            v = p.len(a) orelse return false;
        }
        const o = op.text;
        const lhs = if (name_left) feat else v;
        const rhs = if (name_left) v else feat;
        if (std.mem.eql(u8, o, "<")) return lhs < rhs;
        if (std.mem.eql(u8, o, ">")) return lhs > rhs;
        if (std.mem.eql(u8, o, "<=")) return lhs <= rhs;
        if (std.mem.eql(u8, o, ">=")) return lhs >= rhs;
        if (std.mem.eql(u8, o, "=")) return lhs == rhs;
        return false;
    }

    fn plainNum(p: *P, nt: Token, v: f64) bool {
        if (nt.kind != .ident) return false;
        const nm = nt.text;
        const eq = std.ascii.eqlIgnoreCase;
        if (std.mem.startsWith(u8, nm, "min-")) return (p.sizeOf(nm[4..]) orelse return false) >= v;
        if (std.mem.startsWith(u8, nm, "max-")) return (p.sizeOf(nm[4..]) orelse return false) <= v;
        if (eq(nm, "aspect-ratio") or eq(nm, "resolution") or eq(nm, "width") or eq(nm, "height")) return (p.sizeOf(nm) orelse return false) == v;
        return false;
    }

    fn plain(p: *P, nt: Token, vt: Token) bool {
        if (nt.kind != .ident) return false;
        const nm = nt.text;
        const eq = std.ascii.eqlIgnoreCase;
        if (vt.kind == .ident) {
            const v = vt.text;
            if (eq(nm, "prefers-color-scheme")) {
                p.uses.scheme = true;
                return eq(v, if (p.env.dark) "dark" else "light");
            }
            if (eq(nm, "prefers-reduced-motion")) {
                p.uses.motion = true;
                return eq(v, if (p.env.reduced_motion) "reduce" else "no-preference");
            }
            if (eq(nm, "prefers-contrast")) return eq(v, "no-preference");
            if (eq(nm, "hover") or eq(nm, "any-hover")) return eq(v, "hover");
            if (eq(nm, "pointer") or eq(nm, "any-pointer")) return eq(v, "fine");
            if (eq(nm, "orientation")) {
                p.uses.size = true;
                return eq(v, if (p.env.width >= p.env.height) "landscape" else "portrait");
            }
            if (eq(nm, "scripting")) return eq(v, "enabled");
            if (eq(nm, "update")) return eq(v, "fast");
            if (eq(nm, "forced-colors")) return eq(v, "none");
            if (eq(nm, "display-mode")) return eq(v, "standalone");
            return false;
        }
        return p.plainNum(nt, p.len(vt) orelse return false);
    }

    fn boolean(p: *P, t: Token) bool {
        if (t.kind != .ident) return false;
        const eq = std.ascii.eqlIgnoreCase;
        inline for (.{ "hover", "any-hover", "pointer", "any-pointer", "color", "width", "height" }) |n| if (eq(t.text, n)) return true;
        if (eq(t.text, "prefers-reduced-motion")) {
            p.uses.motion = true;
            return p.env.reduced_motion;
        }
        return false;
    }
};

/// Evaluate a media query list. An empty list matches.
pub fn eval(toks: []const Token, env: Env, uses: *Uses) bool {
    const t = values.trim(toks);
    if (t.len == 0) return true;
    var start: usize = 0;
    var depth: usize = 0;
    var k: usize = 0;
    var any = false;
    while (k <= t.len) : (k += 1) {
        const end = k == t.len;
        if (!end) switch (t[k].kind) {
            .function, .lparen => depth += 1,
            .rparen => depth -|= 1,
            else => {},
        };
        if (end or (t[k].kind == .comma and depth == 0)) {
            var p = P{ .toks = t[start..k], .env = env, .uses = uses };
            if (p.query()) any = true;
            start = k + 1;
        }
    }
    return any;
}

// ------------------------------------------------------------ @supports

/// Answers `(prop: value)`: `known` parses a declaration the way the engine would.
pub const Known = *const fn (name: []const u8, value: []const Token) bool;
pub const KnownSel = *const fn (toks: []const Token) bool;

const S = struct {
    toks: []const Token,
    i: usize = 0,
    known: Known,
    sel: KnownSel,

    fn peek(s: *S) ?Token {
        while (s.i < s.toks.len and s.toks[s.i].kind == .whitespace) s.i += 1;
        return if (s.i < s.toks.len) s.toks[s.i] else null;
    }

    fn cond(s: *S) bool {
        var t = s.peek() orelse return false;
        if (t.isIdent("not")) {
            s.i += 1;
            return !s.inParens();
        }
        var r = s.inParens();
        while (true) {
            t = s.peek() orelse return r;
            if (t.isIdent("and")) {
                s.i += 1;
                r = s.inParens() and r;
            } else if (t.isIdent("or")) {
                s.i += 1;
                r = s.inParens() or r;
            } else return r;
        }
    }

    fn inParens(s: *S) bool {
        const t = s.peek() orelse return false;
        const end = values.closeOf(s.toks, s.i);
        const inner = s.toks[s.i + 1 .. if (end > s.i + 1 and s.toks[end - 1].kind == .rparen) end - 1 else end];
        s.i = end;
        if (t.kind == .function) {
            if (std.ascii.eqlIgnoreCase(t.text, "selector")) return s.sel(inner);
            return false;
        }
        if (t.kind != .lparen) return false;
        var sub = S{ .toks = inner, .known = s.known, .sel = s.sel };
        const f = sub.peek() orelse return false;
        if (f.kind == .lparen or f.isIdent("not") or f.kind == .function) return sub.cond();
        // A declaration.
        if (f.kind != .ident) return false;
        sub.i += 1;
        const c = sub.peek() orelse return false;
        if (c.kind != .colon) return false;
        sub.i += 1;
        return s.known(f.text, values.trim(inner[sub.i..]));
    }
};

pub fn supports(toks: []const Token, known: Known, sel: KnownSel) bool {
    var s = S{ .toks = values.trim(toks), .known = known, .sel = sel };
    const r = s.cond();
    return r and s.peek() == null;
}

const tt = std.testing;

test "media queries" {
    var arena = std.heap.ArenaAllocator.init(tt.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const env = Env{ .width = 800, .height = 600, .dark = true };
    const Case = struct { q: []const u8, want: bool };
    const cases = [_]Case{
        .{ .q = "", .want = true },
        .{ .q = "(prefers-color-scheme: dark)", .want = true },
        .{ .q = "(prefers-color-scheme: light)", .want = false },
        .{ .q = "(width >= 48rem)", .want = true },
        .{ .q = "(width >= 64rem)", .want = false },
        .{ .q = "(min-width: 640px)", .want = true },
        .{ .q = "(max-width: 640px)", .want = false },
        .{ .q = "screen and (min-width: 600px) and (max-width: 900px)", .want = true },
        .{ .q = "print", .want = false },
        .{ .q = "print, (hover: hover)", .want = true },
        .{ .q = "not all and (min-width: 2000px)", .want = true },
        .{ .q = "(40rem <= width < 64rem)", .want = true },
        .{ .q = "(orientation: landscape)", .want = true },
        .{ .q = "(prefers-reduced-motion: no-preference)", .want = true },
        .{ .q = "not (hover: hover)", .want = false },
    };
    for (cases) |c| {
        var u = Uses{};
        tt.expectEqual(c.want, eval(try tok.tokenize(a, c.q), env, &u)) catch |e| {
            std.debug.print("media {s}\n", .{c.q});
            return e;
        };
    }
    var u = Uses{};
    _ = eval(try tok.tokenize(a, "(width >= 48rem)"), env, &u);
    try tt.expect(u.size and !u.scheme);
}
