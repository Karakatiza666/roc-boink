//! Selectors: parsing (Selectors Level 4 subset, CSS Nesting's `&`), specificity and
//! right-to-left matching over any element tree (docs/gpu/styling-css.md 4.2; CSS M1).
//!
//! The tree is an adapter type `E` (`Matcher(E)`): element handles are `u32`, and `E`
//! answers parent, siblings, type (with aliases), id, classes, attributes and state.
//! Text and invisible nodes are not elements: `E` skips them. Matching records what
//! the outcome depended on (`Deps`): host states in the subject compound (the cascade
//! samples them, as `Dvui.styled` does), states elsewhere, position, `:has()`.
const std = @import("std");
const tok = @import("tokenizer.zig");
const Token = tok.Token;

pub const Combinator = enum(u8) { descendant, child, next, subsequent };

/// Pseudo-classes answered by element state.
pub const State = enum(u8) {
    hover,
    active,
    focus,
    focus_visible,
    focus_within,
    disabled,
    enabled,
    checked,
    placeholder_shown,

    /// The host states the cascade samples in the subject compound (hover, press,
    /// focus, disabled: `props.StateProps`).
    pub fn sampled(s: State) bool {
        return switch (s) {
            .hover, .active, .focus, .focus_visible, .focus_within, .disabled => true,
            else => false,
        };
    }
};

pub const AttrOp = enum(u8) { exists, eq, includes, dash, prefix, suffix, substring };

pub const Attr = struct { name: []const u8, op: AttrOp, value: []const u8 = "", ci: bool = false };

pub const Nth = struct { a: i32, b: i32, last: bool, of: ?*const List = null };

pub const Simple = union(enum) {
    universal,
    /// Lowercase.
    tag: []const u8,
    id: []const u8,
    class: []const u8,
    attr: Attr,
    state: State,
    first_child,
    last_child,
    only_child,
    empty,
    root,
    nth: Nth,
    is: *const List,
    where: *const List,
    not: *const List,
    /// Parsed; matches nothing before M4 (`Deps.has`).
    has: *const List,
    /// `:host`, `:visited`, `:link`, ...: valid, never matches.
    never,
    /// `::before`, `::placeholder`, ...: valid, matches no element.
    pseudo_element: []const u8,
};

pub const Compound = struct { simples: []const Simple };

/// `compounds[i]` and `compounds[i + 1]` are joined by `combs[i]`.
pub const Complex = struct {
    compounds: []const Compound,
    combs: []const Combinator,
    spec: u32,
};

pub const List = []const Complex;

pub fn spec(a: u32, b: u32, c: u32) u32 {
    return (@as(u32, @min(a, 1023)) << 20) | (@as(u32, @min(b, 1023)) << 10) | @as(u32, @min(c, 1023));
}

fn specAdd(x: u32, y: u32) u32 {
    return spec((x >> 20) + (y >> 20), ((x >> 10) & 1023) + ((y >> 10) & 1023), (x & 1023) + (y & 1023));
}

fn listSpec(l: List) u32 {
    var m: u32 = 0;
    for (l) |c| m = @max(m, c.spec);
    return m;
}

// ------------------------------------------------------------ parsing

pub const ParseError = error{ Invalid, Vendor, OutOfMemory };

pub const Parser = struct {
    a: std.mem.Allocator,
    toks: []const Token,
    i: usize = 0,
    /// The rule's parent selector (`&`), if nested.
    parent: ?*const List = null,
    saw_nest: bool = false,
    /// Why the selector is invalid (for the check line).
    why: []const u8 = "",

    fn peek(p: *Parser) ?Token {
        return if (p.i < p.toks.len) p.toks[p.i] else null;
    }

    fn skipWs(p: *Parser) void {
        while (p.i < p.toks.len and p.toks[p.i].kind == .whitespace) p.i += 1;
    }

    fn fail(p: *Parser, why: []const u8) ParseError {
        p.why = why;
        return error.Invalid;
    }

    /// A selector list up to the end of the tokens or a `)` at this level.
    pub fn list(p: *Parser, relative: bool) ParseError!*const List {
        var out: std.ArrayList(Complex) = .empty;
        while (true) {
            p.skipWs();
            const before = p.saw_nest;
            p.saw_nest = false;
            const leading = p.leadingComb();
            var cx = try p.complex(leading);
            // CSS Nesting: a nested selector without `&` is relative to the parent.
            if (relative and p.parent != null and !p.saw_nest) cx = try p.prependNest(cx, leading orelse .descendant);
            p.saw_nest = before or p.saw_nest;
            try out.append(p.a, cx);
            p.skipWs();
            const t = p.peek() orelse break;
            if (t.kind == .comma) {
                p.i += 1;
                continue;
            }
            if (t.kind == .rparen) break;
            return p.fail("unexpected token");
        }
        const l = try p.a.create(List);
        l.* = out.items;
        return l;
    }

    fn leadingComb(p: *Parser) ?Combinator {
        const t = p.peek() orelse return null;
        if (t.kind != .delim) return null;
        const c: ?Combinator = if (t.isDelim('>')) .child else if (t.isDelim('+')) .next else if (t.isDelim('~')) .subsequent else null;
        if (c != null) {
            p.i += 1;
            p.skipWs();
        }
        return c;
    }

    fn prependNest(p: *Parser, cx: Complex, comb: Combinator) ParseError!Complex {
        const par = p.parent.?;
        const simples = try p.a.alloc(Simple, 1);
        simples[0] = .{ .is = par };
        const comps = try p.a.alloc(Compound, cx.compounds.len + 1);
        comps[0] = .{ .simples = simples };
        @memcpy(comps[1..], cx.compounds);
        const combs = try p.a.alloc(Combinator, cx.combs.len + 1);
        combs[0] = comb;
        @memcpy(combs[1..], cx.combs);
        return .{ .compounds = comps, .combs = combs, .spec = specAdd(cx.spec, listSpec(par.*)) };
    }

    fn complex(p: *Parser, leading: ?Combinator) ParseError!Complex {
        var comps: std.ArrayList(Compound) = .empty;
        var combs: std.ArrayList(Combinator) = .empty;
        var sp: u32 = 0;
        if (leading != null and p.parent == null) return p.fail("a leading combinator outside a nested rule");
        while (true) {
            const c = try p.compound(&sp);
            try comps.append(p.a, c);
            // A combinator?
            var ws = false;
            while (p.peek()) |t| {
                if (t.kind != .whitespace) break;
                ws = true;
                p.i += 1;
            }
            const t = p.peek() orelse break;
            var comb: ?Combinator = null;
            if (t.isDelim('>')) comb = .child else if (t.isDelim('+')) comb = .next else if (t.isDelim('~')) comb = .subsequent;
            if (comb) |cb| {
                p.i += 1;
                p.skipWs();
                try combs.append(p.a, cb);
                continue;
            }
            if (t.kind == .comma or t.kind == .rparen) break;
            if (ws) {
                try combs.append(p.a, .descendant);
                continue;
            }
            return p.fail("unexpected token in a selector");
        }
        return .{ .compounds = comps.items, .combs = combs.items, .spec = sp };
    }

    fn compound(p: *Parser, sp: *u32) ParseError!Compound {
        var out: std.ArrayList(Simple) = .empty;
        // Type or universal.
        if (p.peek()) |t| {
            if (t.kind == .ident) {
                try out.append(p.a, .{ .tag = try std.ascii.allocLowerString(p.a, t.text) });
                sp.* = specAdd(sp.*, spec(0, 0, 1));
                p.i += 1;
            } else if (t.isDelim('*')) {
                try out.append(p.a, .universal);
                p.i += 1;
            }
        }
        while (p.peek()) |t| {
            switch (t.kind) {
                .hash => {
                    if (!t.flag) return p.fail("a bad id");
                    try out.append(p.a, .{ .id = t.text });
                    sp.* = specAdd(sp.*, spec(1, 0, 0));
                    p.i += 1;
                },
                .delim => {
                    if (t.isDelim('.')) {
                        p.i += 1;
                        const n = p.peek() orelse return p.fail("a class name is missing");
                        if (n.kind != .ident) return p.fail("a class name is missing");
                        try out.append(p.a, .{ .class = n.text });
                        sp.* = specAdd(sp.*, spec(0, 1, 0));
                        p.i += 1;
                    } else if (t.isDelim('&')) {
                        const par = p.parent orelse return p.fail("& outside a nested rule");
                        p.saw_nest = true;
                        try out.append(p.a, .{ .is = par });
                        sp.* = specAdd(sp.*, listSpec(par.*));
                        p.i += 1;
                    } else break;
                },
                .lbracket => {
                    p.i += 1;
                    try out.append(p.a, .{ .attr = try p.attr() });
                    sp.* = specAdd(sp.*, spec(0, 1, 0));
                },
                .colon => {
                    p.i += 1;
                    try out.append(p.a, try p.pseudo(sp));
                },
                else => break,
            }
        }
        if (out.items.len == 0) return p.fail("an empty compound selector");
        return .{ .simples = out.items };
    }

    fn attr(p: *Parser) ParseError!Attr {
        p.skipWs();
        const n = p.peek() orelse return p.fail("a bad attribute selector");
        if (n.kind != .ident) return p.fail("a bad attribute selector");
        p.i += 1;
        var at = Attr{ .name = try std.ascii.allocLowerString(p.a, n.text), .op = .exists };
        p.skipWs();
        var t = p.peek() orelse return p.fail("a bad attribute selector");
        if (t.kind == .rbracket) {
            p.i += 1;
            return at;
        }
        if (t.isDelim('=')) {
            at.op = .eq;
            p.i += 1;
        } else if (t.kind == .delim and t.text.len == 1 and p.i + 1 < p.toks.len and p.toks[p.i + 1].isDelim('=')) {
            at.op = switch (t.text[0]) {
                '~' => .includes,
                '|' => .dash,
                '^' => .prefix,
                '$' => .suffix,
                '*' => .substring,
                else => return p.fail("a bad attribute operator"),
            };
            p.i += 2;
        } else return p.fail("a bad attribute selector");
        p.skipWs();
        t = p.peek() orelse return p.fail("a bad attribute value");
        if (t.kind != .ident and t.kind != .string) return p.fail("a bad attribute value");
        at.value = t.text;
        p.i += 1;
        p.skipWs();
        t = p.peek() orelse return p.fail("a bad attribute selector");
        if (t.kind == .ident and (t.isIdent("i") or t.isIdent("s"))) {
            at.ci = t.isIdent("i");
            p.i += 1;
            p.skipWs();
            t = p.peek() orelse return p.fail("a bad attribute selector");
        }
        if (t.kind != .rbracket) return p.fail("a bad attribute selector");
        p.i += 1;
        return at;
    }

    /// The arguments of a functional pseudo-class up to its `)` (consumed).
    fn argList(p: *Parser, relative: bool) ParseError!*const List {
        const saved = p.parent;
        defer p.parent = saved;
        if (relative) {
            // `:has(> a)`: relative to the subject; `&` keeps meaning the rule's parent.
        }
        const l = try p.list(false);
        p.skipWs();
        const t = p.peek() orelse return p.fail("a missing )");
        if (t.kind != .rparen) return p.fail("a missing )");
        p.i += 1;
        return l;
    }

    /// `:is()`/`:where()` take a forgiving list: an invalid argument is dropped, not
    /// the whole selector (Selectors 4). Consumes the closing `)`.
    fn forgivingList(p: *Parser) ParseError!*const List {
        var out: std.ArrayList(Complex) = .empty;
        while (true) {
            p.skipWs();
            const start = p.i;
            const ok = blk: {
                const cx = p.complex(null) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => break :blk false,
                };
                p.skipWs();
                const t = p.peek() orelse break :blk false;
                if (t.kind != .comma and t.kind != .rparen) break :blk false;
                try out.append(p.a, cx);
                break :blk true;
            };
            if (!ok) {
                // Skip the bad argument: to the next comma or `)` at this level.
                p.i = start;
                var depth: usize = 0;
                while (p.peek()) |t| {
                    if (t.kind == .function or t.kind == .lparen) depth += 1;
                    if (t.kind == .rparen) {
                        if (depth == 0) break;
                        depth -= 1;
                    }
                    if (t.kind == .comma and depth == 0) break;
                    p.i += 1;
                }
            }
            const t = p.peek() orelse return p.fail("a missing )");
            p.i += 1;
            if (t.kind == .rparen) break;
        }
        p.why = "";
        const l = try p.a.create(List);
        l.* = out.items;
        return l;
    }

    fn pseudo(p: *Parser, sp: *u32) ParseError!Simple {
        const t0 = p.peek() orelse return p.fail("a bad pseudo-class");
        if (t0.kind == .colon) {
            // A pseudo-element.
            p.i += 1;
            const n = p.peek() orelse return p.fail("a bad pseudo-element");
            p.i += 1;
            if (n.kind == .function) {
                // `::part(x)`, `::slotted(x)`: skip the arguments.
                var depth: usize = 1;
                while (p.peek()) |x| : (p.i += 1) {
                    if (x.kind == .function or x.kind == .lparen) depth += 1;
                    if (x.kind == .rparen) {
                        depth -= 1;
                        if (depth == 0) {
                            p.i += 1;
                            break;
                        }
                    }
                }
            } else if (n.kind != .ident) return p.fail("a bad pseudo-element");
            if (std.mem.startsWith(u8, n.text, "-")) return error.Vendor;
            sp.* = specAdd(sp.*, spec(0, 0, 1));
            return .{ .pseudo_element = n.text };
        }
        p.i += 1;
        const eq = std.ascii.eqlIgnoreCase;
        if (t0.kind == .ident) {
            const n = t0.text;
            // Legacy single-colon pseudo-elements.
            inline for (.{ "before", "after", "first-line", "first-letter" }) |pe| {
                if (eq(n, pe)) {
                    sp.* = specAdd(sp.*, spec(0, 0, 1));
                    return .{ .pseudo_element = pe };
                }
            }
            if (std.mem.startsWith(u8, n, "-")) return error.Vendor;
            sp.* = specAdd(sp.*, spec(0, 1, 0));
            const states = .{
                .{ "hover", State.hover },                         .{ "active", State.active },
                .{ "focus", State.focus },                         .{ "focus-visible", State.focus_visible },
                .{ "focus-within", State.focus_within },           .{ "disabled", State.disabled },
                .{ "enabled", State.enabled },                     .{ "checked", State.checked },
                .{ "placeholder-shown", State.placeholder_shown },
            };
            inline for (states) |s| if (eq(n, s[0])) return .{ .state = s[1] };
            if (eq(n, "first-child")) return .first_child;
            if (eq(n, "last-child")) return .last_child;
            if (eq(n, "only-child")) return .only_child;
            if (eq(n, "empty")) return .empty;
            if (eq(n, "root")) return .root;
            inline for (.{ "host", "visited", "link", "any-link", "target", "indeterminate", "default", "invalid", "valid", "required", "optional", "read-only", "read-write", "autofill", "user-invalid", "user-valid", "popover-open", "modal", "open", "fullscreen", "defined", "scope" }) |nv| {
                if (eq(n, nv)) return .never;
            }
            return p.fail("an unknown pseudo-class");
        }
        if (t0.kind != .function) return p.fail("a bad pseudo-class");
        const n = t0.text;
        if (std.mem.startsWith(u8, n, "-")) return error.Vendor;
        if (eq(n, "is") or eq(n, "matches") or eq(n, "any") or eq(n, "where") or eq(n, "not") or eq(n, "has")) {
            const forgiving = eq(n, "is") or eq(n, "where");
            const l = if (forgiving) try p.forgivingList() else try p.argList(eq(n, "has"));
            if (eq(n, "where")) return .{ .where = l };
            sp.* = specAdd(sp.*, listSpec(l.*));
            if (eq(n, "not")) return .{ .not = l };
            if (eq(n, "has")) return .{ .has = l };
            return .{ .is = l };
        }
        if (eq(n, "nth-child") or eq(n, "nth-last-child") or eq(n, "nth-of-type") or eq(n, "nth-last-of-type")) {
            sp.* = specAdd(sp.*, spec(0, 1, 0));
            var nth = try p.anb();
            nth.last = eq(n, "nth-last-child") or eq(n, "nth-last-of-type");
            p.skipWs();
            const t = p.peek() orelse return p.fail("a missing )");
            if (t.isIdent("of")) {
                p.i += 1;
                const l = try p.argList(false);
                sp.* = specAdd(sp.*, listSpec(l.*));
                nth.of = l;
                return .{ .nth = nth };
            }
            if (t.kind != .rparen) return p.fail("a bad An+B");
            p.i += 1;
            return .{ .nth = nth };
        }
        inline for (.{ "lang", "dir", "state", "host", "host-context", "nth-col", "nth-last-col" }) |nv| {
            if (eq(n, nv)) {
                var depth: usize = 1;
                while (p.peek()) |x| : (p.i += 1) {
                    if (x.kind == .function or x.kind == .lparen) depth += 1;
                    if (x.kind == .rparen) {
                        depth -= 1;
                        if (depth == 0) {
                            p.i += 1;
                            break;
                        }
                    }
                }
                sp.* = specAdd(sp.*, spec(0, 1, 0));
                return .never;
            }
        }
        return p.fail("an unknown pseudo-class");
    }

    /// `An+B`, `odd`, `even`, as tokens (`2n+1` is a dimension `2` unit `n+1`... in
    /// practice: dimension `2n`, number `+1`; `-n+3`: ident `-n`, number `+3`).
    fn anb(p: *Parser) ParseError!Nth {
        p.skipWs();
        var text: std.ArrayList(u8) = .empty;
        while (p.peek()) |t| {
            if (t.kind == .rparen or t.isIdent("of")) break;
            switch (t.kind) {
                .whitespace => {},
                .ident => try text.appendSlice(p.a, t.text),
                .number => try text.print(p.a, "{s}{d}", .{ if (t.num >= 0 and text.items.len > 0) "+" else "", t.num }),
                .dimension => try text.print(p.a, "{d}{s}", .{ t.num, t.text }),
                .delim => try text.appendSlice(p.a, t.text),
                else => return p.fail("a bad An+B"),
            }
            p.i += 1;
        }
        const s = try std.ascii.allocLowerString(p.a, text.items);
        if (std.mem.eql(u8, s, "odd")) return .{ .a = 2, .b = 1, .last = false };
        if (std.mem.eql(u8, s, "even")) return .{ .a = 2, .b = 0, .last = false };
        const ni = std.mem.indexOfScalar(u8, s, 'n') orelse {
            const b = std.fmt.parseInt(i32, s, 10) catch return p.fail("a bad An+B");
            return .{ .a = 0, .b = b, .last = false };
        };
        const as = s[0..ni];
        const a: i32 = if (as.len == 0 or std.mem.eql(u8, as, "+")) 1 else if (std.mem.eql(u8, as, "-")) -1 else std.fmt.parseInt(i32, as, 10) catch return p.fail("a bad An+B");
        var rest = s[ni + 1 ..];
        if (rest.len == 0) return .{ .a = a, .b = 0, .last = false };
        if (rest[0] == '+') rest = rest[1..];
        const b = std.fmt.parseInt(i32, rest, 10) catch return p.fail("a bad An+B");
        return .{ .a = a, .b = b, .last = false };
    }
};

/// Parse a selector list from `toks` (a rule prelude). `parent`: the enclosing rule's
/// list for CSS Nesting.
pub fn parse(a: std.mem.Allocator, toks: []const Token, parent: ?*const List, why: *[]const u8) ParseError!*const List {
    var p = Parser{ .a = a, .toks = toks, .parent = parent };
    // Trim whitespace at both ends.
    var end = toks.len;
    while (end > 0 and toks[end - 1].kind == .whitespace) end -= 1;
    p.toks = toks[0..end];
    const l = p.list(true) catch |e| {
        why.* = p.why;
        return e;
    };
    if (p.i != p.toks.len) {
        why.* = "unexpected token";
        return error.Invalid;
    }
    return l;
}

// ------------------------------------------------------------ matching

/// What a match consulted (set while matching, whether it matched or not).
pub const Deps = struct {
    /// Host states read in the subject compound (bits of `State`).
    subject_states: u16 = 0,
    /// States read in another compound (an ancestor's `:hover`, a sibling's `:checked`).
    other_states: u16 = 0,
    /// Position among siblings (`:first-child`, `+`, `~`, `:nth-child`, `:empty`).
    position: bool = false,
    has: bool = false,

    pub fn merge(d: *Deps, o: Deps) void {
        d.subject_states |= o.subject_states;
        d.other_states |= o.other_states;
        d.position = d.position or o.position;
        d.has = d.has or o.has;
    }
};

pub fn Matcher(comptime E: type) type {
    return struct {
        const M = @This();
        e: *const E,
        deps: Deps = .{},

        pub fn matchesList(m: *M, l: List, h: u32) bool {
            var any = false;
            for (l) |c| {
                if (m.matchesComplex(c, h)) any = true;
            }
            return any;
        }

        pub fn matchesComplex(m: *M, c: Complex, h: u32) bool {
            return m.matchFrom(c, c.compounds.len - 1, h, true);
        }

        /// Compound `k` matches `h`, and the compounds before it match by the combinators.
        fn matchFrom(m: *M, c: Complex, k: usize, h: u32, subject: bool) bool {
            if (!m.compound(c.compounds[k], h, subject)) return false;
            if (k == 0) return true;
            const e = m.e;
            switch (c.combs[k - 1]) {
                .child => {
                    const p = e.parentOf(h) orelse return false;
                    return m.matchFrom(c, k - 1, p, false);
                },
                .descendant => {
                    var at = e.parentOf(h);
                    while (at) |p| : (at = e.parentOf(p)) {
                        if (m.matchFrom(c, k - 1, p, false)) return true;
                    }
                    return false;
                },
                .next => {
                    m.deps.position = true;
                    const p = e.prevOf(h) orelse return false;
                    return m.matchFrom(c, k - 1, p, false);
                },
                .subsequent => {
                    m.deps.position = true;
                    var at = e.prevOf(h);
                    while (at) |p| : (at = e.prevOf(p)) {
                        if (m.matchFrom(c, k - 1, p, false)) return true;
                    }
                    return false;
                },
            }
        }

        fn compound(m: *M, cp: Compound, h: u32, subject: bool) bool {
            // Every simple is checked (no early exit on state reads), so `deps` sees
            // every state a later sample could flip.
            var ok = true;
            for (cp.simples) |s| {
                if (!ok) {
                    // Record state reads after a failing simple only for the subject.
                    switch (s) {
                        .state => |st| if (subject) {
                            m.deps.subject_states |= @as(u16, 1) << @as(u4, @intCast(@backingInt(st)));
                        },
                        else => {},
                    }
                    continue;
                }
                if (!m.simple(s, h, subject)) ok = false;
            }
            return ok;
        }

        fn simple(m: *M, s: Simple, h: u32, subject: bool) bool {
            const e = m.e;
            return switch (s) {
                .universal => true,
                .tag => |t| e.hasType(h, t),
                .id => |id| if (e.idOf(h)) |x| std.mem.eql(u8, x, id) else false,
                .class => |cl| e.hasClass(h, cl),
                .attr => |at| attrMatch(e.attrOf(h, at.name), at),
                .state => |st| blk: {
                    const bit = @as(u16, 1) << @as(u4, @intCast(@backingInt(st)));
                    if (subject) m.deps.subject_states |= bit else m.deps.other_states |= bit;
                    break :blk e.state(h, st);
                },
                .first_child => blk: {
                    m.deps.position = true;
                    break :blk e.prevOf(h) == null;
                },
                .last_child => blk: {
                    m.deps.position = true;
                    break :blk e.nextOf(h) == null;
                },
                .only_child => blk: {
                    m.deps.position = true;
                    break :blk e.prevOf(h) == null and e.nextOf(h) == null;
                },
                .empty => blk: {
                    m.deps.position = true;
                    break :blk e.isEmpty(h);
                },
                .root => e.isRoot(h),
                .nth => |n| m.nth(n, h),
                .is => |l| m.inner(l.*, h, subject),
                .where => |l| m.inner(l.*, h, subject),
                .not => |l| !m.inner(l.*, h, subject),
                .has => blk: {
                    m.deps.has = true;
                    break :blk false;
                },
                .never, .pseudo_element => false,
            };
        }

        /// `:is()`/`:where()`/`:not()` arguments: their last compound is about `h`
        /// (still the subject when `h` is), the rest about its relatives.
        fn inner(m: *M, l: List, h: u32, subject: bool) bool {
            var any = false;
            for (l) |c| {
                if (m.matchFrom(c, c.compounds.len - 1, h, subject)) any = true;
            }
            return any;
        }

        fn nth(m: *M, n: Nth, h: u32) bool {
            m.deps.position = true;
            const e = m.e;
            if (n.of) |l| if (!m.inner(l.*, h, false)) return false;
            var pos: i32 = 1;
            var at = if (n.last) e.nextOf(h) else e.prevOf(h);
            while (at) |x| : (at = if (n.last) e.nextOf(x) else e.prevOf(x)) {
                if (n.of) |l| {
                    if (!m.inner(l.*, x, false)) continue;
                }
                pos += 1;
            }
            if (n.a == 0) return pos == n.b;
            const d = pos - n.b;
            return @rem(d, n.a) == 0 and @divTrunc(d, n.a) >= 0;
        }
    };
}

fn attrMatch(v: ?[]const u8, at: Attr) bool {
    const val = v orelse return false;
    const eq = if (at.ci) &std.ascii.eqlIgnoreCase else &struct {
        fn f(x: []const u8, y: []const u8) bool {
            return std.mem.eql(u8, x, y);
        }
    }.f;
    return switch (at.op) {
        .exists => true,
        .eq => eq(val, at.value),
        .includes => blk: {
            var it = std.mem.tokenizeAny(u8, val, " \t\n");
            while (it.next()) |w| if (eq(w, at.value)) break :blk true;
            break :blk false;
        },
        .dash => eq(val, at.value) or (val.len > at.value.len and val[at.value.len] == '-' and eq(val[0..at.value.len], at.value)),
        .prefix => at.value.len > 0 and val.len >= at.value.len and eq(val[0..at.value.len], at.value),
        .suffix => at.value.len > 0 and val.len >= at.value.len and eq(val[val.len - at.value.len ..], at.value),
        .substring => at.value.len > 0 and std.mem.indexOf(u8, val, at.value) != null,
    };
}

/// The bucket key of a complex selector: the subject compound's id, else a class, else
/// a type, else none (universal bucket).
pub const Key = union(enum) { id: []const u8, class: []const u8, tag: []const u8, any };

pub fn keyOf(c: Complex) Key {
    const last = c.compounds[c.compounds.len - 1];
    var cls: ?[]const u8 = null;
    var tag: ?[]const u8 = null;
    for (last.simples) |s| switch (s) {
        .id => |x| return .{ .id = x },
        .class => |x| cls = cls orelse x,
        .tag => |x| tag = x,
        else => {},
    };
    if (cls) |x| return .{ .class = x };
    if (tag) |x| return .{ .tag = x };
    return .any;
}

/// Every class name in a compound that is not the subject's (Blink's invalidation sets,
/// `styling-css.md` 4.8): a change of such a class restyles the subtree.
pub fn nonSubjectClasses(c: Complex, out: *std.ArrayList([]const u8), a: std.mem.Allocator) !void {
    try nonSubject(c, false, out, a);
}

fn nonSubject(c: Complex, outer: bool, out: *std.ArrayList([]const u8), a: std.mem.Allocator) !void {
    for (c.compounds, 0..) |cp, k| {
        const subject = k == c.compounds.len - 1 and !outer;
        for (cp.simples) |s| switch (s) {
            .class => |x| if (!subject) try out.append(a, x),
            // `:has()` arguments are about descendants: their classes invalidate ancestors.
            .is, .where, .not, .has => |l| for (l.*) |ic| try nonSubject(ic, !subject or s == .has, out, a),
            else => {},
        };
    }
}

// ------------------------------------------------------------ tests

const tt = std.testing;

/// A fixture tree: `tags[i]`, `classes[i]`, parent links, states.
pub const FixtureTree = struct {
    tags: []const []const u8,
    ids: []const []const u8,
    classes: []const []const u8,
    parents: []const i32,
    hovered: u64 = 0,
    checked: u64 = 0,

    pub fn parentOf(f: *const FixtureTree, h: u32) ?u32 {
        const p = f.parents[h];
        return if (p < 0) null else @intCast(p);
    }
    pub fn prevOf(f: *const FixtureTree, h: u32) ?u32 {
        var k: i64 = @as(i64, h) - 1;
        while (k >= 0) : (k -= 1) {
            if (f.parents[@intCast(k)] == f.parents[h]) return @intCast(k);
        }
        return null;
    }
    pub fn nextOf(f: *const FixtureTree, h: u32) ?u32 {
        var k: usize = h + 1;
        while (k < f.parents.len) : (k += 1) {
            if (f.parents[k] == f.parents[h]) return @intCast(k);
        }
        return null;
    }
    pub fn isEmpty(f: *const FixtureTree, h: u32) bool {
        for (f.parents) |p| if (p == @as(i32, @intCast(h))) return false;
        return true;
    }
    pub fn isRoot(f: *const FixtureTree, h: u32) bool {
        return f.parents[h] < 0;
    }
    pub fn hasType(f: *const FixtureTree, h: u32, t: []const u8) bool {
        return std.mem.eql(u8, f.tags[h], t);
    }
    pub fn idOf(f: *const FixtureTree, h: u32) ?[]const u8 {
        return if (f.ids[h].len > 0) f.ids[h] else null;
    }
    pub fn hasClass(f: *const FixtureTree, h: u32, c: []const u8) bool {
        var it = std.mem.tokenizeScalar(u8, f.classes[h], ' ');
        while (it.next()) |x| if (std.mem.eql(u8, x, c)) return true;
        return false;
    }
    pub fn attrOf(f: *const FixtureTree, h: u32, n: []const u8) ?[]const u8 {
        if (std.mem.eql(u8, n, "class")) return f.classes[h];
        if (std.mem.eql(u8, n, "id")) return f.idOf(h);
        return null;
    }
    pub fn state(f: *const FixtureTree, h: u32, s: State) bool {
        const bit = @as(u64, 1) << @intCast(h);
        return switch (s) {
            .hover => f.hovered & bit != 0,
            .checked => f.checked & bit != 0,
            .enabled => true,
            else => false,
        };
    }
};

fn sel(a: std.mem.Allocator, s: []const u8) !*const List {
    var why: []const u8 = "";
    return parse(a, try tok.tokenize(a, s), null, &why);
}

test "selectors: parse, specificity, match" {
    var arena = std.heap.ArenaAllocator.init(tt.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    //   0 window
    //   1   column.list
    //   2     row.todo.done   (hovered)
    //   3       checkbox       (checked)
    //   4       label#t1
    //   5     row.todo
    //   6       checkbox
    //   7       label
    const f = FixtureTree{
        .tags = &.{ "window", "column", "row", "checkbox", "label", "row", "checkbox", "label" },
        .ids = &.{ "", "", "", "", "t1", "", "", "" },
        .classes = &.{ "", "list", "todo done", "", "", "todo", "", "" },
        .parents = &.{ -1, 0, 1, 2, 2, 1, 5, 5 },
        .hovered = 1 << 2,
        .checked = 1 << 3,
    };
    const Mt = Matcher(FixtureTree);
    const Case = struct { s: []const u8, h: u32, want: bool };
    const cases = [_]Case{
        .{ .s = "row", .h = 2, .want = true },
        .{ .s = ".todo.done", .h = 2, .want = true },
        .{ .s = ".todo.done", .h = 5, .want = false },
        .{ .s = ".list > .todo label", .h = 7, .want = true },
        .{ .s = ".list > label", .h = 7, .want = false },
        .{ .s = "row:first-child", .h = 2, .want = true },
        .{ .s = "row:first-child", .h = 5, .want = false },
        .{ .s = ".todo:not(:last-child)", .h = 2, .want = true },
        .{ .s = ".todo:not(:last-child)", .h = 5, .want = false },
        .{ .s = ".todo + .todo", .h = 5, .want = true },
        .{ .s = ".done ~ row", .h = 5, .want = true },
        .{ .s = ":checked + label", .h = 4, .want = true },
        .{ .s = ":checked + label", .h = 7, .want = false },
        .{ .s = ".todo:hover label", .h = 4, .want = true },
        .{ .s = ":is(.x, .done) > #t1", .h = 4, .want = true },
        .{ .s = ":where(.list) row:nth-child(2)", .h = 5, .want = true },
        .{ .s = "row:nth-child(odd)", .h = 2, .want = true },
        .{ .s = "row:nth-last-child(1)", .h = 5, .want = true },
        .{ .s = ":root", .h = 0, .want = true },
        .{ .s = "label:empty", .h = 4, .want = true },
        .{ .s = "[class~=done]", .h = 2, .want = true },
        .{ .s = "[class^=to]", .h = 5, .want = true },
        .{ .s = "[class$=ne]", .h = 2, .want = true },
        .{ .s = "row::before", .h = 2, .want = false },
        .{ .s = ":has(:checked)", .h = 2, .want = false },
        .{ .s = "*", .h = 6, .want = true },
    };
    for (cases) |c| {
        var m = Mt{ .e = &f };
        const l = try sel(a, c.s);
        tt.expectEqual(c.want, m.matchesList(l.*, c.h)) catch |e| {
            std.debug.print("selector {s} on {d}\n", .{ c.s, c.h });
            return e;
        };
    }
    // Specificity.
    try tt.expectEqual(spec(0, 2, 1), (try sel(a, "row.a:hover")).*[0].spec);
    try tt.expectEqual(spec(1, 1, 0), (try sel(a, ":is(#x, .y).z")).*[0].spec);
    try tt.expectEqual(spec(0, 1, 0), (try sel(a, ":where(#x) .z")).*[0].spec);
    try tt.expectEqual(spec(0, 1, 2), (try sel(a, "row::before:hover")).*[0].spec);
    // Deps: the subject's :hover is sampled; an ancestor's is not.
    var m = Mt{ .e = &f };
    _ = m.matchesList((try sel(a, ".todo:hover")).*, 5);
    try tt.expect(m.deps.subject_states != 0 and m.deps.other_states == 0);
    m = Mt{ .e = &f };
    _ = m.matchesList((try sel(a, ".todo:hover label")).*, 7);
    try tt.expect(m.deps.other_states != 0);
    // Invalid selectors.
    var why: []const u8 = "";
    try tt.expectError(error.Invalid, parse(a, try tok.tokenize(a, "row:frobnicate"), null, &why));
    try tt.expectError(error.Invalid, parse(a, try tok.tokenize(a, "row >"), null, &why));
    try tt.expectError(error.Vendor, parse(a, try tok.tokenize(a, "::-webkit-scrollbar"), null, &why));
    // Nesting: `&:hover` and an implicit `& label`.
    const par = try sel(a, ".todo");
    const n1 = try parse(a, try tok.tokenize(a, "&:hover"), par, &why);
    try tt.expectEqual(spec(0, 2, 0), n1.*[0].spec);
    const n2 = try parse(a, try tok.tokenize(a, "label"), par, &why);
    m = Mt{ .e = &f };
    try tt.expect(m.matchesList(n2.*, 7));
    m = Mt{ .e = &f };
    try tt.expect(!m.matchesList(n2.*, 2));
    const n3 = try parse(a, try tok.tokenize(a, "> checkbox"), par, &why);
    m = Mt{ .e = &f };
    try tt.expect(m.matchesList(n3.*, 6));
    try tt.expectEqualStrings("done", keyOf((try sel(a, "row .done:hover")).*[0]).class);
}
