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
    var ops = std.mem.splitScalar(u8, s0, '\n');
    while (ops.next()) |l| {
        const t = std.mem.trim(u8, l, " \t,");
        if (t.len == 0 or t[0] != '{') continue;
        const op = try parseOp(a, t, labels) orelse return null;
        nested = nested or op.c == 100 or op.c == 101;
        try spec0.append(a, op);
    }
    var out: Split = .{ .code = code.items, .arms = undefined, .lists = lists.items, .spec0 = spec0.items, .labels = labels, .component = std.mem.indexOf(u8, text, "\nboink_template = |scope, props") != null, .nested = nested };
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
