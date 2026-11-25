//! Level 2 of `boink dev` (docs/TEMPLATES_DESIGN.md 12.1, D2): is an edit of a `.boink` file markup
//! only, and if so, what are the new specs of the root op list.
//!
//! A generated module has two parts. The specs: `boink_spec_K` (plain data), `boink_labels` and
//! `boink_view` (the markup as a View, for the render law). The code: the rest. An edit is
//! level 2 when the code of the new module is the same as the code of the running build, with
//! three things not counted:
//!
//! | Not counted | Why |
//! |---|---|
//! | Comment lines and source places (`Foo.boink:12:5`) | An edit above a hole moves its place, not its code |
//! | The numbers of the arms of `boink_texts`, `boink_keys`, `boink_acts`, `boink_acts_with!` | boink numbers the holes and handlers by place, so a moved hole gets a new number. Its arm body is the same, so the new number maps to the old one |
//! | The order of those arms | The same reason |
//!
//! and each number the new root spec uses (after the map) has its function in the root spec
//! of the running build, as the engine finds it there (hostlib/engine/engine.zig, `devSwap`).

const std = @import("std");

/// One op of a spec, as a `boink_spec_K` record; `a` of the label op is the label table.
pub const Op = struct { c: u8, n: u32, i: u64, j: u64, a: []const u8, b: []const u8 };

const Arm = struct { num: u64, body: []const u8 };

/// The tables whose arms have numbers: holes, keys holes, handlers, handlers with a Ctx.
const tables = [_][]const u8{ "boink_texts = ", "boink_keys = ", "boink_acts = ", "boink_acts_with! = " };

pub const Split = struct {
    /// The code part: no comments, no source places, no specs, no numbered arms.
    code: []const u8,
    arms: [tables.len][]Arm,
    /// Each `boink_spec_K` list as its text, and the root list (`boink_spec_0`) as ops.
    lists: []const []const u8,
    spec0: []Op,
    labels: []const u8,
    /// A component module (`boink_template = |scope, props, ...|`): its ops are part of another list.
    component: bool,
    /// A component or a plain view in the root list (codes 100 and 101).
    nested: bool,
    /// A static directive in the root list whose op boink cannot compute (`foldStatic`).
    unread: bool = false,
};

/// Split a generated module. Null when it is not one boink made (no `boink_spec_0`).
pub fn split(a: std.mem.Allocator, text: []const u8) !?Split {
    var code: std.ArrayList(u8) = .empty;
    var arms: [tables.len]std.ArrayList(Arm) = @splat(.empty);
    var lists: std.ArrayList([]const u8) = .empty;
    var labels: []const u8 = "";
    var spec0_text: ?[]const u8 = null;
    var table: ?usize = null;
    var arm: ?struct { num: u64, body: std.ArrayList(u8) } = null;
    var region: enum { none, view, list, labels } = .none;
    var list_text: std.ArrayList(u8) = .empty;
    var list_no: ?u64 = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        // The specs, the labels and the view: until the next empty line.
        if (region == .none) {
            if (std.mem.startsWith(u8, line, "boink_view")) region = .view;
            if (std.mem.startsWith(u8, line, "boink_labels")) region = .labels;
            if (std.mem.startsWith(u8, line, "boink_spec_")) {
                region = .list;
                list_text = .empty;
                list_no = std.fmt.parseInt(u64, line["boink_spec_".len .. std.mem.indexOfAny(u8, line, " :=") orelse line.len], 10) catch null;
            }
        }
        if (region != .none) {
            if (line.len == 0) {
                if (region == .list) {
                    try lists.append(a, list_text.items);
                    if (list_no == 0) spec0_text = list_text.items;
                }
                region = .none;
                continue;
            }
            if (region == .list) {
                try list_text.appendSlice(a, line);
                try list_text.append(a, '\n');
            }
            if (region == .labels and std.mem.startsWith(u8, line, "boink_labels = ")) labels = try unquote(a, line["boink_labels = ".len..]) orelse return null;
            continue;
        }
        if (isComment(line)) continue;
        if (line.len > 0 and line[0] != '\t') {
            table = null;
            for (tables, 0..) |t, k| if (std.mem.startsWith(u8, line, t)) {
                table = k;
            };
        }
        if (table) |t| {
            const ends_arm = !std.mem.startsWith(u8, line, "\t\t") or (line.len > 2 and (std.ascii.isDigit(line[2]) or line[2] == '_'));
            if (ends_arm) if (arm) |*m| {
                try arms[t].append(a, .{ .num = m.num, .body = m.body.items });
                arm = null;
            };
            if (std.mem.startsWith(u8, line, "\t\t") and line.len > 2 and std.ascii.isDigit(line[2])) {
                const at = std.mem.indexOf(u8, line, " => ") orelse return null;
                var body: std.ArrayList(u8) = .empty;
                try normalized(a, &body, line[at + 4 ..]);
                arm = .{ .num = std.fmt.parseInt(u64, line[2..at], 10) catch return null, .body = body };
                continue;
            }
            if (arm) |*m| {
                try normalized(a, &m.body, line);
                continue;
            }
        }
        try normalized(a, &code, line);
    }
    const s0 = spec0_text orelse return null;
    var spec0: std.ArrayList(Op) = .empty;
    var nested = false;
    var unread = false;
    var ops = std.mem.splitScalar(u8, s0, '\n');
    while (ops.next()) |l| {
        var t = std.mem.trim(u8, l, " \t,");
        // A static directive (gen.zig `staticSpec`): `boink_static_spec(call)`, maybe on more lines.
        if (std.mem.startsWith(u8, t, "boink_static_spec(")) {
            var call: std.ArrayList(u8) = .empty;
            try call.appendSlice(a, t);
            while (!balanced(call.items)) {
                try call.append(a, '\n');
                try call.appendSlice(a, ops.next() orelse return null);
            }
            t = std.mem.trim(u8, call.items, " \t\n,");
            if (try foldStatic(a, t["boink_static_spec(".len .. t.len - 1])) |op| try spec0.append(a, op) else unread = true;
            continue;
        }
        if (t.len == 0 or t[0] != '{') continue;
        const op = try parseOp(a, t, labels) orelse return null;
        nested = nested or op.c == 100 or op.c == 101;
        try spec0.append(a, op);
    }
    var out: Split = .{ .code = code.items, .arms = undefined, .lists = lists.items, .spec0 = spec0.items, .labels = labels, .component = std.mem.indexOf(u8, text, "\nboink_template = |scope, props") != null, .nested = nested, .unread = unread };
    for (&out.arms, &arms) |*x, *y| x.* = y.items;
    return out;
}

fn isComment(line: []const u8) bool {
    const t = std.mem.trimStart(u8, line, " \t");
    return t.len > 0 and t[0] == '#';
}

/// The line with each source place (`Foo.boink:12:5`) as `@`, and a newline.
fn normalized(a: std.mem.Allocator, out: *std.ArrayList(u8), line: []const u8) !void {
    var p: usize = 0;
    while (std.mem.indexOfPos(u8, line, p, ".boink:")) |at| {
        var q = at + ".boink:".len;
        while (q < line.len and (std.ascii.isDigit(line[q]) or (line[q] == ':' and q + 1 < line.len and std.ascii.isDigit(line[q + 1])))) q += 1;
        try out.appendSlice(a, line[p .. at + ".boink:".len]);
        try out.append(a, '@');
        p = q;
    }
    try out.appendSlice(a, line[p..]);
    try out.append(a, '\n');
}

/// `{ c: 1, n: 3, a: "section", b: "", i: 0, j: 0 }`; `a: boink_labels` is the label table.
fn parseOp(a: std.mem.Allocator, t: []const u8, labels: []const u8) !?Op {
    var p: usize = 0;
    const c = num(t, &p, "c: ") orelse return null;
    const n = num(t, &p, "n: ") orelse return null;
    const sa = try str(a, t, &p, "a: ", labels) orelse return null;
    const sb = try str(a, t, &p, "b: ", labels) orelse return null;
    const i = num(t, &p, "i: ") orelse return null;
    const j = num(t, &p, "j: ") orelse return null;
    if (c > 255 or n > std.math.maxInt(u32)) return null;
    return .{ .c = @intCast(c), .n = @intCast(n), .i = i, .j = j, .a = sa, .b = sb };
}

fn num(t: []const u8, p: *usize, key: []const u8) ?u64 {
    const at = std.mem.indexOfPos(u8, t, p.*, key) orelse return null;
    var q = at + key.len;
    const start = q;
    while (q < t.len and std.ascii.isDigit(t[q])) q += 1;
    p.* = q;
    return std.fmt.parseInt(u64, t[start..q], 10) catch null;
}

fn str(a: std.mem.Allocator, t: []const u8, p: *usize, key: []const u8, labels: []const u8) !?[]const u8 {
    const at = std.mem.indexOfPos(u8, t, p.*, key) orelse return null;
    const q = at + key.len;
    if (std.mem.startsWith(u8, t[q..], "boink_labels")) {
        p.* = q + "boink_labels".len;
        return labels;
    }
    var end = q + 1;
    while (end < t.len and t[end] != '"') : (end += 1) {
        if (t[end] == '\\') end += 1;
    }
    if (end >= t.len) return null;
    p.* = end + 1;
    return unquote(a, t[q .. end + 1]);
}

/// A Roc string literal as boink writes it (gen.zig `strLit`, and `\u(HEX)`).
fn unquote(a: std.mem.Allocator, lit: []const u8) !?[]const u8 {
    if (lit.len < 2 or lit[0] != '"' or lit[lit.len - 1] != '"') return null;
    const s = lit[1 .. lit.len - 1];
    var out: std.ArrayList(u8) = .empty;
    var k: usize = 0;
    while (k < s.len) : (k += 1) {
        if (s[k] != '\\') {
            try out.append(a, s[k]);
            continue;
        }
        k += 1;
        if (k >= s.len) return null;
        switch (s[k]) {
            'n' => try out.append(a, '\n'),
            't' => try out.append(a, '\t'),
            'r' => try out.append(a, '\r'),
            '\\', '"', '$' => try out.append(a, s[k]),
            'u' => {
                const close = std.mem.indexOfScalarPos(u8, s, k, ')') orelse return null;
                if (k + 1 >= s.len or s[k + 1] != '(') return null;
                const cp = std.fmt.parseInt(u21, s[k + 2 .. close], 16) catch return null;
                var buf: [4]u8 = undefined;
                const len = std.unicode.utf8Encode(cp, &buf) catch return null;
                try out.appendSlice(a, buf[0..len]);
                k = close;
            },
            else => return null,
        }
    }
    return out.items;
}

/// Whether the parentheses and braces of `t` (outside strings) close, after one opened.
fn balanced(t: []const u8) bool {
    var depth: usize = 0;
    var opened = false;
    var k: usize = 0;
    while (k < t.len) : (k += 1) switch (t[k]) {
        '"' => {
            k += 1;
            while (k < t.len and t[k] != '"') : (k += 1) {
                if (t[k] == '\\') k += 1;
            }
        },
        '(', '{', '[' => {
            depth += 1;
            opened = true;
        },
        ')', '}', ']' => depth -|= 1,
        else => {},
    };
    return opened and depth == 0;
}

// ---------------------------------------------------------------------------
// Static directives (docs/BOINK_SCHEMA.md 12 and 14). The op list has `boink_static_spec(call)`,
// which Roc computes when the view is built: `Static(name, value)` from packages/core/Anim.roc.
// Level 2 needs the op as the running build has it (the engine checks the base spec), so boink
// computes it here, as Anim.roc does, for the calls gen.zig writes with literal options. Any
// other value (a `<script>` name, `Anim.custom`, a call boink does not know) gives null: level 1.
// The test "foldStatic: Anim.roc's own expects" keeps this code and Anim.roc the same.
// ---------------------------------------------------------------------------

/// The calls of Anim.roc that give a `Static`, and its attribute name.
const anim_attrs = [_][2][]const u8{
    .{ "transition", "data-boink-t" },
    .{ "intro", "data-boink-in" },
    .{ "outro", "data-boink-out" },
    .{ "animate", "data-boink-animate" },
};

const FieldType = enum { int, dec, str, axis };
const Field = struct { name: []const u8, ty: FieldType, def: []const u8 };
/// A built-in kind of Anim.roc: its spec is `<name> duration=.. delay=.. easing=..` and then
/// `<field>=<value>` for each extra field, in this order.
const AnimKind = struct { name: []const u8, easing: []const u8, extra: []const Field = &.{} };

const cubic_out = "cubic-bezier(0.33, 1, 0.68, 1)";
const anim_kinds = [_]AnimKind{
    .{ .name = "fade", .easing = "linear" },
    .{ .name = "fly", .easing = cubic_out, .extra = &.{ .{ .name = "x", .ty = .dec, .def = "0" }, .{ .name = "y", .ty = .dec, .def = "0" }, .{ .name = "opacity", .ty = .dec, .def = "0" } } },
    .{ .name = "slide", .easing = cubic_out, .extra = &.{.{ .name = "axis", .ty = .axis, .def = "y" }} },
    .{ .name = "scale", .easing = cubic_out, .extra = &.{ .{ .name = "start", .ty = .dec, .def = "0" }, .{ .name = "opacity", .ty = .dec, .def = "0" } } },
    .{ .name = "blur", .easing = "cubic-bezier(0.65, 0, 0.35, 1)", .extra = &.{ .{ .name = "amount", .ty = .dec, .def = "5" }, .{ .name = "opacity", .ty = .dec, .def = "0" } } },
    .{ .name = "flip", .easing = cubic_out },
};

const Cur = struct {
    t: []const u8,
    p: usize = 0,

    fn ws(c: *Cur) void {
        while (c.p < c.t.len and std.ascii.isWhitespace(c.t[c.p])) c.p += 1;
    }
    fn eat(c: *Cur, lit: []const u8) bool {
        c.ws();
        if (!std.mem.startsWith(u8, c.t[c.p..], lit)) return false;
        c.p += lit.len;
        return true;
    }
    fn ident(c: *Cur) []const u8 {
        c.ws();
        const start = c.p;
        while (c.p < c.t.len and (std.ascii.isAlphanumeric(c.t[c.p]) or c.t[c.p] == '_')) c.p += 1;
        return c.t[start..c.p];
    }
};

/// The op of a static directive's call (`Anim.animate(Anim.flip({ duration: 200 }).always())`):
/// `{ c: 10, a: name, b: value }`, as `boink_static_spec` makes it. Null: not a call boink can compute.
fn foldStatic(a: std.mem.Allocator, call: []const u8) !?Op {
    var c: Cur = .{ .t = call };
    if (!c.eat("Anim.")) return null;
    const wrap = c.ident();
    const name = for (anim_attrs) |w| {
        if (std.mem.eql(u8, w[0], wrap)) break w[1];
    } else return null;
    if (!c.eat("(") or !c.eat("Anim.")) return null;
    var spec = try foldKind(a, &c) orelse return null;
    // The modifiers: `.always()` and `.global()`, in source order.
    while (c.eat(".")) {
        const m = c.ident();
        if (!c.eat("(") or !c.eat(")")) return null;
        if (std.mem.eql(u8, m, "always")) {
            if (std.mem.startsWith(u8, spec, "css") or std.mem.indexOf(u8, spec, " always") != null) {} else if (std.mem.endsWith(u8, spec, " global")) {
                spec = try std.mem.concat(a, u8, &.{ spec[0 .. spec.len - " global".len], " always global" });
            } else spec = try std.mem.concat(a, u8, &.{ spec, " always" });
        } else if (std.mem.eql(u8, m, "global")) {
            if (!std.mem.endsWith(u8, spec, " global")) spec = try std.mem.concat(a, u8, &.{ spec, " global" });
        } else return null;
    }
    if (!c.eat(")")) return null;
    c.ws();
    if (c.p != call.len) return null;
    return .{ .c = 10, .n = 0, .i = 0, .j = 0, .a = name, .b = spec };
}

/// `kind({ field: literal, ... })` after `Anim.`: the spec text of Anim.roc's `kind`.
fn foldKind(a: std.mem.Allocator, c: *Cur) !?[]const u8 {
    const kind = c.ident();
    if (!c.eat("(") or !c.eat("{")) return null;
    if (std.mem.eql(u8, kind, "css")) return if (c.eat("}") and c.eat(")")) "css" else null;
    const k = for (anim_kinds) |x| {
        if (std.mem.eql(u8, x.name, kind)) break x;
    } else return null;
    const timing = [_]Field{ .{ .name = "duration", .ty = .int, .def = "400" }, .{ .name = "delay", .ty = .int, .def = "0" }, .{ .name = "easing", .ty = .str, .def = k.easing } };
    var fields: [6]Field = undefined;
    const all = fields[0 .. timing.len + k.extra.len];
    @memcpy(all[0..timing.len], &timing);
    @memcpy(all[timing.len..], k.extra);
    var given: [6]?[]const u8 = @splat(null);
    while (!c.eat("}")) {
        const f = c.ident();
        if (!c.eat(":")) return null;
        const at = for (all, 0..) |x, n| {
            if (std.mem.eql(u8, x.name, f)) break n;
        } else return null;
        if (given[at] != null) return null;
        given[at] = try literal(a, c, all[at].ty) orelse return null;
        if (!c.eat(",")) {
            if (!c.eat("}")) return null;
            break;
        }
    }
    if (!c.eat(")")) return null;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, kind);
    for (all, given[0..all.len]) |x, g| {
        try out.print(a, " {s}=", .{x.name});
        const v = g orelse x.def;
        if (x.ty == .str) try encodeTight(a, &out, v) else try out.appendSlice(a, v);
    }
    return out.items;
}

/// One literal option, as Anim.roc shows it: a U64 or a Dec (`num`: no `.0` after a whole
/// number), a string (the easing, its text), `X` or `Y` (`x`, `y`). Null: not a literal of the type.
fn literal(a: std.mem.Allocator, c: *Cur, ty: FieldType) !?[]const u8 {
    c.ws();
    const t = c.t;
    switch (ty) {
        .axis => {
            const tag = c.ident();
            return if (std.mem.eql(u8, tag, "X")) "x" else if (std.mem.eql(u8, tag, "Y")) "y" else null;
        },
        .str => {
            if (c.p >= t.len or t[c.p] != '"' or std.mem.startsWith(u8, t[c.p..], "\"\"\"")) return null;
            var end = c.p + 1;
            while (end < t.len and t[end] != '"') : (end += 1) {
                if (t[end] == '\\') end += 1 else if (t[end] == '$' and end + 1 < t.len and t[end + 1] == '{') return null;
            }
            if (end >= t.len) return null;
            const lit = t[c.p .. end + 1];
            c.p = end + 1;
            return unquote(a, lit);
        },
        .int, .dec => {
            const neg = c.p < t.len and t[c.p] == '-';
            if (neg) c.p += 1;
            var whole: std.ArrayList(u8) = .empty;
            var frac: std.ArrayList(u8) = .empty;
            var in_frac = false;
            while (c.p < t.len) : (c.p += 1) {
                const d = t[c.p];
                if (std.ascii.isDigit(d)) {
                    try (if (in_frac) &frac else &whole).append(a, d);
                } else if (d == '_' and c.p > 0 and std.ascii.isDigit(t[c.p - 1])) {} else if (d == '.' and !in_frac and whole.items.len > 0 and c.p + 1 < t.len and std.ascii.isDigit(t[c.p + 1])) {
                    in_frac = true;
                } else break;
            }
            // A suffix, an exponent or a name after the digits: not a plain literal.
            if (whole.items.len == 0 or (c.p < t.len and (std.ascii.isAlphanumeric(t[c.p]) or t[c.p] == '_' or t[c.p] == '.'))) return null;
            if (ty == .int and (neg or in_frac)) return null;
            if (frac.items.len > 18) return null;
            // Roc's `to_str`: no leading zeros, no trailing zeros after the point.
            var w = std.mem.trimStart(u8, whole.items, "0");
            if (w.len == 0) w = "0";
            const f = std.mem.trimEnd(u8, frac.items, "0");
            const zero = std.mem.eql(u8, w, "0") and f.len == 0;
            return try std.mem.concat(a, u8, &.{ if (neg and !zero) "-" else "", w, if (f.len > 0) "." else "", f });
        },
    }
}

/// Anim.roc `encode(tight(s))`: the CSS value without the spaces next to `,`, `(` and `)`, then
/// each ASCII byte other than a letter, a digit and `-_.,()#/:;!{}*+` as `%XX`.
fn encodeTight(a: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    var acc: std.ArrayList(u8) = .empty;
    var words = std.mem.splitScalar(u8, s, ' ');
    while (words.next()) |w| {
        if (w.len == 0) continue;
        const x = acc.items;
        const glue = x.len == 0 or std.mem.endsWith(u8, x, ",") or std.mem.endsWith(u8, x, "(") or w[0] == ',' or w[0] == ')';
        if (!glue) try acc.append(a, ' ');
        try acc.appendSlice(a, w);
    }
    for (acc.items) |b| {
        const keep = b >= 128 or std.ascii.isAlphanumeric(b) or std.mem.indexOfScalar(u8, "-_.,()#/:;!{}*+", b) != null;
        if (keep) try out.append(a, b) else try out.print(a, "%{X:0>2}", .{b});
    }
}

pub const Verdict = union(enum) {
    /// A build is needed; the reason, for the terminal.
    build: []const u8,
    /// Level 2: the new root spec, with the numbers of the running build.
    markup: []Op,
};

/// Compare the module of the running build (`old`) with the new one (`new`).
pub fn compare(a: std.mem.Allocator, old: Split, new: Split) !Verdict {
    if (old.component or new.component) return .{ .build = "a component module" };
    if (old.nested or new.nested) return .{ .build = "a component or a plain view in the root" };
    if (old.unread or new.unread) return .{ .build = "a static directive whose value boink cannot compute (a <script> name, Anim.custom)" };
    if (!std.mem.eql(u8, old.code, new.code)) return .{ .build = "the code changed" };
    // New number -> old number, by the body of the arm.
    var maps: [tables.len]std.AutoHashMapUnmanaged(u64, u64) = @splat(.empty);
    var identity = true;
    for (new.arms, old.arms, &maps) |na, oa, *m| {
        for (na) |x| {
            const hit = for (oa) |y| {
                if (std.mem.eql(u8, x.body, y.body)) break y.num;
            } else return .{ .build = "a new hole or handler" };
            try m.put(a, x.num, hit);
            identity = identity and hit == x.num;
        }
    }
    // The other lists (switch branches) are built by the code from their own numbers.
    if (old.lists.len != new.lists.len) return .{ .build = "the switch branches changed" };
    if (old.lists.len > 1) {
        if (!identity) return .{ .build = "a moved hole in a template with switch branches" };
        // spec_0 is the first list in the file; the others must not change.
        for (old.lists[1..], new.lists[1..]) |x, y| {
            if (!std.mem.eql(u8, x, y)) return .{ .build = "a switch branch changed" };
        }
    }
    const out = try a.alloc(Op, new.spec0.len);
    for (new.spec0, out) |o, *r| {
        r.* = o;
        const k = kindOf(o.c);
        if (k.text_i) r.i = maps[0].get(o.i) orelse return .{ .build = "a hole number with no hole" };
        if (k.keys_i) r.i = maps[1].get(o.i) orelse return .{ .build = "a keys number with no keys hole" };
        if (k.text_j) r.j = maps[0].get(o.j) orelse return .{ .build = "a hole number with no hole" };
        if (k.act) r.i = maps[if (o.j == 1) 3 else 2].get(o.i) orelse return .{ .build = "a handler number with no handler" };
        // Each function must be in the root list of the running build, where the engine takes it.
        if (!has(old.spec0, r.*)) return .{ .build = "a hole or handler that the running build has only outside its root list" };
    }
    return .{ .markup = out };
}

/// Whether two modules are the same but for comments and source places.
pub fn same(old: Split, new: Split) bool {
    if (!std.mem.eql(u8, old.code, new.code) or !std.mem.eql(u8, old.labels, new.labels) or old.lists.len != new.lists.len) return false;
    for (old.lists, new.lists) |x, y| if (!std.mem.eql(u8, x, y)) return false;
    for (old.arms, new.arms) |x, y| {
        if (x.len != y.len) return false;
        for (x, y) |p, q| if (p.num != q.num or !std.mem.eql(u8, p.body, q.body)) return false;
    }
    return true;
}

const Kind = struct { text_i: bool = false, text_j: bool = false, keys_i: bool = false, act: bool = false, branch: bool = false };

fn kindOf(c: u8) Kind {
    return switch (c) {
        3, 5, 11, 12, 13, 14 => .{ .text_i = true },
        6 => .{ .text_i = true, .branch = true },
        4 => .{ .keys_i = true },
        9 => .{ .keys_i = true, .text_j = true },
        8, 20...27 => .{ .act = true },
        else => .{},
    };
}

/// Whether `old` has each function that `o` names, as the engine looks for it.
fn has(old: []const Op, o: Op) bool {
    const k = kindOf(o.c);
    if (k.text_i and !hasText(old, o.i)) return false;
    if (k.text_j and !hasText(old, o.j)) return false;
    if (k.keys_i) {
        for (old) |x| {
            if ((x.c == 4 or x.c == 9) and x.i == o.i) break;
        } else return false;
    }
    if (k.act) {
        for (old) |x| {
            if (kindOf(x.c).act and x.i == o.i and x.j == o.j) break;
        } else return false;
    }
    if (k.branch) {
        for (old) |x| {
            if (x.c == 6 and x.j == o.j) break;
        } else return false;
    }
    return true;
}

fn hasText(old: []const Op, n: u64) bool {
    for (old) |x| {
        const k = kindOf(x.c);
        if ((k.text_i and x.i == n) or (k.text_j and x.j == n)) return true;
    }
    return false;
}

/// The message for the dev host: "B<count>;" and the base ops, "N<count>;" and the new
/// ops; one op is "c,n,i,j,alen,blen;" and the bytes of `a` and `b` (engine.zig `devRead`).
pub fn encode(a: std.mem.Allocator, base: []const Op, new: []const Op) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for ([_][]const Op{ base, new }, "BN") |list, tag| {
        try out.print(a, "{c}{d};", .{ tag, list.len });
        for (list) |o| try out.print(a, "{d},{d},{d},{d},{d},{d};{s}{s}", .{ o.c, o.n, o.i, o.j, o.a.len, o.b.len, o.a, o.b });
    }
    return out.toOwnedSlice(a);
}

const sample =
    "## boink 0.14.0, source hash 1\n" ++
    "boink_item_0 = |m| m.todos.get(0) ?? crash \"boink: stale each index (T.boink:60:5)\"\n" ++
    "\n" ++
    "boink_texts = |boink_i, m, env, d|\n" ++
    "\tmatch boink_i {\n" ++
    "\t\t# T.boink:3:4 text\n" ++
    "\t\t0 => {\n" ++
    "\t\t\tboink_str(m.a)\n" ++
    "\t\t}\n" ++
    "\t\t# T.boink:4:4 text\n" ++
    "\t\t1 => boink_str(m.b)\n" ++
    "\t\t_ => crash \"no hole\"\n" ++
    "\t}\n" ++
    "\n" ++
    "boink_labels : Str\n" ++
    "boink_labels = \"a b\"\n" ++
    "\n" ++
    "boink_spec_0 : List({ c : U8, n : U32, a : Str, b : Str, i : U64, j : U64 })\n" ++
    "boink_spec_0 = [\n" ++
    "\t{ c: 7, n: 2, a: boink_labels, b: \"\", i: 0, j: 0 },\n" ++
    "\t{ c: 1, n: 2, a: \"p\", b: \"\", i: 0, j: 0 },\n" ++
    "\t{ c: 2, n: 0, a: \"x, \\\"y\\\"\\n\", b: \"\", i: 0, j: 0 },\n" ++
    "\t{ c: 3, n: 0, a: \"\", b: \"1\", i: 0, j: 0 },\n" ++
    "\t{ c: 3, n: 0, a: \"\", b: \"2\", i: 1, j: 0 },\n" ++
    "]\n" ++
    "\n" ++
    "boink_template = |boink_cx| 1\n" ++
    "\n" ++
    "";

test "split: code, arms, the root spec with its labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const s = (try split(a, sample)).?;
    try std.testing.expectEqual(@as(usize, 2), s.arms[0].len);
    try std.testing.expectEqualStrings("{\n\t\t\tboink_str(m.a)\n\t\t}\n", s.arms[0][0].body);
    try std.testing.expectEqualStrings("boink_str(m.b)\n", s.arms[0][1].body);
    try std.testing.expect(std.mem.indexOf(u8, s.code, "(T.boink:@)") != null);
    try std.testing.expect(std.mem.indexOf(u8, s.code, "boink_spec") == null);
    try std.testing.expectEqual(@as(usize, 5), s.spec0.len);
    try std.testing.expectEqualStrings("a b", s.spec0[0].a);
    try std.testing.expectEqualStrings("x, \"y\"\n", s.spec0[2].a);
    try std.testing.expectEqual(@as(u64, 1), s.spec0[4].i);
}

test "compare: a static edit is markup, a moved hole maps to its old number, a new hole builds" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const old = (try split(a, sample)).?;
    // A text edit, and a line more above the holes (their places move).
    const edited = try std.mem.replaceOwned(u8, a, sample, "a: \"p\"", "a: \"div\"");
    const moved_places = try std.mem.replaceOwned(u8, a, edited, "T.boink:60:5", "T.boink:61:5");
    const v1 = try compare(a, old, (try split(a, moved_places)).?);
    try std.testing.expectEqualStrings("div", v1.markup[1].a);
    // The two holes swap places: boink numbers them by place, so the arms swap.
    const swapped = try std.mem.replaceOwned(u8, a, sample, "\t\t0 => {\n\t\t\tboink_str(m.a)\n\t\t}\n\t\t# T.boink:4:4 text\n\t\t1 => boink_str(m.b)", "\t\t0 => boink_str(m.b)\n\t\t# T.boink:4:4 text\n\t\t1 => {\n\t\t\tboink_str(m.a)\n\t\t}");
    // The specs keep their numbers by place: op 3 is hole 0 (now m.b), op 4 is hole 1 (now m.a).
    const v2 = try compare(a, old, (try split(a, swapped)).?);
    // The new hole 0 (m.b) is the old hole 1, and the other way round.
    try std.testing.expectEqual(@as(u64, 1), v2.markup[3].i);
    try std.testing.expectEqual(@as(u64, 0), v2.markup[4].i);
    // A changed hole expression is code.
    const v3 = try compare(a, old, (try split(a, try std.mem.replaceOwned(u8, a, sample, "boink_str(m.b)", "boink_str(m.c)"))).?);
    try std.testing.expect(v3 == .build);
    const v4 = try compare(a, old, (try split(a, try std.mem.replaceOwned(u8, a, sample, "?? crash", "?? 0 ?? crash"))).?);
    try std.testing.expect(v4 == .build);
}

test "encode: the format of the engine's devRead" {
    const ops = [_]Op{.{ .c = 2, .n = 0, .i = 0, .j = 0, .a = "hé", .b = "" }};
    const s = try encode(std.testing.allocator, &ops, &ops);
    defer std.testing.allocator.free(s);
    try std.testing.expectEqualStrings("B1;2,0,0,0,3,0;hé" ++ "N1;2,0,0,0,3,0;hé", s);
}

test "split, compare: a static directive is an op of the base and of the new spec (level 2)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const flip = try std.mem.replaceOwned(u8, a, sample, "\t{ c: 3, n: 0, a: \"\", b: \"2\", i: 1, j: 0 },\n", "\t{ c: 3, n: 0, a: \"\", b: \"2\", i: 1, j: 0 },\n\tboink_static_spec(Anim.animate(Anim.flip({ duration: 200, easing: \"linear\" }))),\n\tboink_static_spec(Anim.outro(\n\t\tAnim.fade({}).always().global()\n\t)),\n");
    const old = (try split(a, flip)).?;
    // The ops as `Template.lower` makes them of the `Static` of each call.
    try std.testing.expectEqual(@as(usize, 7), old.spec0.len);
    try std.testing.expect(!old.unread);
    try std.testing.expectEqual(@as(u8, 10), old.spec0[5].c);
    try std.testing.expectEqualStrings("data-boink-animate", old.spec0[5].a);
    try std.testing.expectEqualStrings("flip duration=200 delay=0 easing=linear", old.spec0[5].b);
    try std.testing.expectEqualStrings("data-boink-out", old.spec0[6].a);
    try std.testing.expectEqualStrings("fade duration=400 delay=0 easing=linear always global", old.spec0[6].b);
    // A markup edit and an edit of the directive's value: level 2, with the new value.
    const edited = try std.mem.replaceOwned(u8, a, try std.mem.replaceOwned(u8, a, flip, "a: \"p\"", "a: \"div\""), "duration: 200", "duration: 90");
    const v = try compare(a, old, (try split(a, edited)).?);
    try std.testing.expectEqualStrings("div", v.markup[1].a);
    try std.testing.expectEqualStrings("flip duration=90 delay=0 easing=linear", v.markup[5].b);
    // A value boink cannot compute (a `<script>` name): level 1.
    const named = try std.mem.replaceOwned(u8, a, flip, "Anim.fade({})", "Anim.fade(slow)");
    const s = (try split(a, named)).?;
    try std.testing.expect(s.unread);
    try std.testing.expect((try compare(a, old, s)) == .build);
    try std.testing.expect((try compare(a, s, old)) == .build);
}

test "foldStatic: Anim.roc's own expects" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    // `zig build test` runs in the repo root, `cd zig/boink && zig build test` two levels down.
    const src = for ([_][]const u8{ "packages/core/Anim.roc", "../../packages/core/Anim.roc" }) |p| {
        if (std.Io.Dir.cwd().readFileAlloc(io, p, a, .limited(1 << 20))) |t| break t else |_| {}
    } else return error.NoAnimRoc;
    var folded: usize = 0;
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |line| {
        // `expect Anim.<anim>.text() == "<spec>"`
        if (!std.mem.startsWith(u8, line, "expect Anim.")) continue;
        const at = std.mem.indexOf(u8, line, ".text() == \"") orelse continue;
        const want = (try unquote(a, line[at + ".text() == ".len ..])) orelse return error.BadExpect;
        const anim = line["expect ".len..at];
        const got = try foldStatic(a, try std.mem.concat(a, u8, &.{ "Anim.transition(", anim, ")" }));
        if (std.mem.indexOf(u8, anim, "custom(") != null) {
            try std.testing.expect(got == null);
            continue;
        }
        const op = got orelse {
            std.debug.print("not folded: {s}\n", .{anim});
            return error.TestUnexpectedResult;
        };
        try std.testing.expectEqualStrings("data-boink-t", op.a);
        try std.testing.expectEqualStrings(want, op.b);
        folded += 1;
    }
    try std.testing.expect(folded >= 20);
    // The last expect of Anim.roc: the FLIP mark.
    const flip = (try foldStatic(a, "Anim.animate(Anim.flip({ duration: 300 }))")).?;
    try std.testing.expectEqualStrings("data-boink-animate", flip.a);
    try std.testing.expectEqualStrings("flip duration=300 delay=0 easing=cubic-bezier(0.33,1,0.68,1)", flip.b);
    // Literals: Dec as `num`, digit groups, the axis tag; not computed: names, suffixes, interpolation.
    try std.testing.expectEqualStrings("fly duration=2000 delay=0 easing=cubic-bezier(0.33,1,0.68,1) x=-1.5 y=20 opacity=0", (try foldStatic(a, "Anim.intro(Anim.fly({ duration: 2_000, x: -1.50, y: 20.0, opacity: -0 }))")).?.b);
    try std.testing.expectEqualStrings("slide duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) axis=x", (try foldStatic(a, "Anim.outro(Anim.slide({ axis: X, }))")).?.b);
    for ([_][]const u8{ "Anim.intro(Anim.fade(slow))", "Anim.intro(Anim.fade({ duration: d }))", "Anim.intro(Anim.fade({ duration: 2u64 }))", "Anim.intro(Anim.fade({ duration: -2 }))", "Anim.intro(Anim.fade({ easing: \"${e}\" }))", "Anim.intro(Anim.fade({ size: 2 }))", "Anim.intro(Anim.fade({ delay: 1, delay: 2 }))", "Anim.intro(Anim.css(x))", "Anim.intro(Anim.fade({}).twice())", "Html.intro(Anim.fade({}))", "Anim.intro(Anim.fade({})) + 1" }) |x| {
        if (try foldStatic(a, x)) |op| {
            std.debug.print("folded: {s} -> {s}\n", .{ x, op.b });
            return error.TestUnexpectedResult;
        }
    }
}
