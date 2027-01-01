//! The text of a Roc value (`Str.inspect`), cut for `boink ask APP state [PATH]`: a part of it by its path, and a
//! shorter form when the part is larger than the limit.
//!
//! A path has names of fields and numbers: `kit.game.user.squads[3].men` or `kit.game.user.squads.3.men`. A tag
//! with one value is looked through, such as `Ok({ hp: 3 })`.
//!
//! A type with a `to_inspect` of its own can give any text. The reader takes what it does not know as one word.

const std = @import("std");
const Writer = std.Io.Writer;

pub const Found = union(enum) { part: []const u8, no: []const u8 };

/// The part of `text` at `path`, or why there is none.
pub fn find(a: std.mem.Allocator, text: []const u8, path: []const u8) !Found {
    var at = trim(text);
    var it = std.mem.tokenizeAny(u8, path, ".[]");
    while (it.next()) |name| {
        const here = std.mem.trimEnd(u8, path[0 .. it.index - name.len], ".[");
        while (true) {
            const v = read(at);
            if (try child(v, name)) |next| {
                at = next;
                break;
            }
            // Through a tag with one value.
            if (v.kind == .tag) if (v.only()) |inner| {
                at = inner;
                continue;
            };
            var out: Writer.Allocating = .init(a);
            try out.writer.print("no `{s}` in {s}", .{ name, if (here.len == 0) "the model" else here });
            switch (v.kind) {
                .record => {
                    var kids = v.children();
                    var sep: []const u8 = ", which has ";
                    while (kids.next()) |k| {
                        try out.writer.print("{s}{s}", .{ sep, k.name });
                        sep = ", ";
                    }
                },
                .list, .tuple, .tag => try out.writer.print(", which has {d} items", .{v.count()}),
                .word => try out.writer.print(", which is {s}", .{cut(at, 80)}),
            }
            return .{ .no = out.written() };
        }
    }
    return .{ .part = at };
}

/// `text` when it has at most `limit` bytes, else its outline: the deepest one that fits.
pub fn fit(a: std.mem.Allocator, text: []const u8, limit: usize) ![]const u8 {
    if (text.len <= limit) return text;
    const buf = try a.alloc(u8, limit);
    for ([_]u32{ 8, 6, 5, 4, 3, 2, 1 }) |depth| for ([_]u32{ 8, 2 }) |items| {
        var w: Writer = .fixed(buf);
        outline(&w, text, depth, items) catch continue;
        return w.buffered();
    };
    return cut(text, limit);
}

/// At most `n` bytes, not cut inside a UTF-8 sequence.
fn cut(text: []const u8, n: usize) []const u8 {
    if (text.len <= n) return text;
    var end = n;
    while (end > 0 and text[end] & 0xc0 == 0x80) end -= 1;
    return text[0..end];
}

fn outline(w: *Writer, text: []const u8, depth: u32, items: u32) Writer.Error!void {
    const v = read(text);
    if (v.kind == .word) {
        try w.writeAll(cut(text, 120));
        if (text.len > 120) try w.print("... ({d} bytes)", .{text.len});
        return;
    }
    const marks: [2][]const u8 = switch (v.kind) {
        .record => .{ "{ ", " }" },
        .list => .{ "[", "]" },
        else => .{ "(", ")" },
    };
    if (v.kind == .tag) try w.writeAll(v.name);
    try w.writeAll(marks[0]);
    if (depth == 0 and trim(v.body).len > 0) {
        try w.print("... {d} {s}", .{ v.count(), if (v.kind == .record) "fields" else "items" });
    } else {
        var kids = v.children();
        var n: u32 = 0;
        while (kids.next()) |k| : (n += 1) {
            if (v.kind == .list and n == items) {
                try w.print(", ... {d} more", .{v.count() - n});
                break;
            }
            if (n > 0) try w.writeAll(", ");
            if (k.name.len > 0) try w.print("{s}: ", .{k.name});
            try outline(w, k.text, depth - 1, items);
        }
    }
    try w.writeAll(marks[1]);
}

const Kind = enum { record, list, tuple, tag, word };

const Value = struct {
    kind: Kind,
    /// Of a tag.
    name: []const u8 = "",
    /// Between the outer brackets.
    body: []const u8 = "",

    fn children(v: Value) Children {
        return .{ .rest = v.body, .named = v.kind == .record };
    }

    fn count(v: Value) usize {
        var n: usize = 0;
        var kids = v.children();
        while (kids.next()) |_| n += 1;
        return n;
    }

    /// The value of a tag that has one.
    fn only(v: Value) ?[]const u8 {
        var kids = v.children();
        const first = kids.next() orelse return null;
        return if (kids.next() == null) first.text else null;
    }
};

const Children = struct {
    rest: []const u8,
    named: bool,

    const Child = struct { name: []const u8 = "", text: []const u8 };

    fn next(c: *Children) ?Child {
        const left = trim(c.rest);
        if (left.len == 0) return null;
        const end = endOf(left);
        c.rest = if (end < left.len) left[end + 1 ..] else "";
        const one = trim(left[0..end]);
        if (c.named) if (std.mem.indexOfScalar(u8, one, ':')) |colon| return .{ .name = trim(one[0..colon]), .text = trim(one[colon + 1 ..]) };
        return .{ .text = one };
    }
};

fn child(v: Value, name: []const u8) !?[]const u8 {
    const number = std.fmt.parseInt(usize, name, 10) catch null;
    var kids = v.children();
    var n: usize = 0;
    while (kids.next()) |k| : (n += 1) {
        if (if (v.kind == .record) std.mem.eql(u8, k.name, name) else number == n) {
            // The number of `Store([..])` is that of the list in it.
            if (v.kind == .tag and v.only() != null and read(k.text).kind == .list) return null;
            return k.text;
        }
    }
    return null;
}

fn read(text: []const u8) Value {
    if (text.len < 2) return .{ .kind = .word };
    const end = text.len - 1;
    switch (text[0]) {
        '{' => if (text[end] == '}') return .{ .kind = .record, .body = text[1..end] },
        '[' => if (text[end] == ']') return .{ .kind = .list, .body = text[1..end] },
        '(' => if (text[end] == ')') return .{ .kind = .tuple, .body = text[1..end] },
        'A'...'Z' => if (text[end] == ')') {
            const open = for (text, 0..) |c, i| (if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '.')) break i) else end;
            if (text[open] == '(') return .{ .kind = .tag, .name = text[0..open], .body = text[open + 1 .. end] };
        },
        else => {},
    }
    return .{ .kind = .word };
}

/// Where the first value of `text` ends: at the comma after it, or at the end.
fn endOf(text: []const u8) usize {
    var depth: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (i += 1) switch (text[i]) {
        '{', '[', '(' => depth += 1,
        '}', ']', ')' => depth -|= 1,
        ',' => if (depth == 0) return i,
        '"' => {
            i += 1;
            while (i < text.len and text[i] != '"') i += if (text[i] == '\\') 2 else 1;
        },
        else => {},
    };
    return text.len;
}

fn trim(text: []const u8) []const u8 {
    return std.mem.trim(u8, text, " \n");
}

const testing = std.testing;

const sample = "{ kit: { fault: \"a, \\\"b\\\" }\", men: Store([(1, { hp: 3 }), (2, { hp: 40 })]), at: Ok({ x: 1.5, y: -2 }) }, n: 7, empty: [] }";

fn expectFound(want: []const u8, path: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    switch (try find(arena.allocator(), sample, path)) {
        .part => |p| try testing.expectEqualStrings(want, p),
        .no => |why| try testing.expectEqualStrings(want, why),
    }
}

test "a part by its path" {
    try expectFound(sample, "");
    try expectFound("7", "n");
    try expectFound("\"a, \\\"b\\\" }\"", "kit.fault");
    try expectFound("(2, { hp: 40 })", "kit.men[1]");
    try expectFound("40", "kit.men.1.1.hp");
    try expectFound("-2", "kit.at.y");
    try expectFound("no `mn` in kit, which has fault, men, at", "kit.mn");
    try expectFound("no `2` in kit.men, which has 2 items", "kit.men[2]");
    try expectFound("no `x` in n, which is 7", "n.x");
}

test "a large value is an outline that fits" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings(sample, try fit(a, sample, sample.len));
    try testing.expectEqualStrings("{ kit: { ... 3 fields }, n: 7, empty: [] }", try fit(a, sample, 60));
    var many: std.ArrayList(u8) = .empty;
    try many.appendSlice(a, "[0");
    for (1..5000) |i| try many.print(a, ", {d}", .{i});
    try many.append(a, ']');
    try testing.expectEqualStrings("[0, 1, 2, 3, 4, 5, 6, 7, ... 4992 more]", try fit(a, many.items, 50));
}

test "a text of `to_inspect` that is no Roc value" {
    for ([_][]const u8{ "", "(", "session 4", "<opaque>", "Broken([1, 2", "\"open", "{ a }", "{ : }", "\"x\\" }) |text| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        _ = try find(arena.allocator(), text, "a.0");
        _ = try fit(arena.allocator(), text, 3);
    }
}
