//! `boink emit --live`: gives a running app of `boink dev` the values of modules (`plugin.Data`,
//! such as the rows of a level) with no build. main.zig `emitLive` reads and writes the files.
//!
//! A build is needed when the app can see more of the change than the value, so `Uses` reads the
//! modules of the app, each of them once.
//!
//! | In a module of the app | Then |
//! | --- | --- |
//! | `Yard.built` once, and types such as `Yard.Kind` | the value is enough |
//! | `Yard.built` twice, `Yard.hut`, `import Yard as Y` or `exposing` | a build: this part has the old value |
//! | no text `"Yard.rows"` | a build: the app does not take the file |
//! | all of them in an `expect` at the start of a line | no use: the program has no code of it |
//!
//! A module that a plugin made with no value of its own may also name `Rules.built`: it checks its
//! rows against it, and keeps nothing of it (the package that watches the value). It does not count.
const std = @import("std");
const textm = @import("text.zig");
const srcmap = @import("srcmap.zig");

/// A module of the app: its code, and how to name a line of it for the author.
pub const Text = struct {
    code: []const u8,
    file: []const u8,
    /// Of a module that boink or a plugin made.
    map: ?srcmap.Map = null,

    /// `src` with no text of its `expect`s at the start of a line, which only a test runs.
    pub fn of(a: std.mem.Allocator, file: []const u8, src: []const u8, map: ?srcmap.Map) !Text {
        var out: std.ArrayList(u8) = .empty;
        var lines = std.mem.splitScalar(u8, src, '\n');
        var in_expect = false;
        while (lines.next()) |l| {
            if (l.len > 0) switch (l[0]) {
                ' ', '\t', '\r', '}', ')', ']' => {},
                else => in_expect = std.mem.eql(u8, nameAt(l, 0), "expect"),
            };
            if (!in_expect) try out.appendSlice(a, l);
            if (lines.peek() != null) try out.append(a, '\n');
        }
        return .{ .code = out.items, .file = if (map) |m| m.source orelse file else file, .map = map };
    }

    /// `Land.roc:12` for the byte `at` of the code. The file alone when the author did not write this line.
    fn place(t: Text, a: std.mem.Allocator, at: usize) ![]const u8 {
        const n: u32 = @intCast(std.mem.countScalar(u8, t.code[0..at], '\n') + 1);
        const col: u32 = @intCast(if (std.mem.lastIndexOfScalar(u8, t.code[0..at], '\n')) |e| at - e else at + 1);
        const line = if (t.map) |m| (m.run(n, col) orelse return t.file).line else n;
        return textm.print(a, "{s}:{d}", .{ t.file, line });
    }

    /// The place of the first line with `word`. Null: no line has it.
    pub fn find(t: Text, a: std.mem.Allocator, word: []const u8) !?[]const u8 {
        return try t.place(a, std.mem.indexOf(u8, t.code, word) orelse return null);
    }
};

/// What the modules of the app outside of the plugin's say about one module with a value.
pub const Uses = struct {
    module: []const u8,
    name: []const u8,
    file: []const u8,
    /// `plugin.Value`: another text that says the same as the name of the file.
    taken: []const u8 = "",
    /// `plugin.Value`: its key has all other names of the module, so a use of them is no problem.
    others_in_key: bool = false,
    /// The places of the value.
    value: std.ArrayList([]const u8) = .empty,
    /// Another use, and its place.
    other: ?struct { []const u8, []const u8 } = null,
    takes: bool = false,

    pub fn read(u: *Uses, a: std.mem.Allocator, text: Text) !void {
        if (std.mem.indexOf(u8, text.code, try textm.print(a, "\"{s}\"", .{u.file})) != null) u.takes = true;
        if (u.taken.len > 0 and std.mem.indexOf(u8, text.code, u.taken) != null) u.takes = true;
        var lines = std.mem.splitScalar(u8, text.code, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t\r");
            if (line.len == 0 or line[0] == '#') continue;
            if (importOf(line)) |i| {
                if (std.mem.eql(u8, i.module, u.module) and i.rest.len > 0) u.other = .{ line, try text.place(a, inText(text, line, 0)) };
                continue;
            }
            var at: usize = 0;
            while (std.mem.indexOfPos(u8, line, at, u.module)) |p| {
                at = p + u.module.len;
                // The name of the file is a text.
                if (p > 0 and (isName(line[p - 1]) or line[p - 1] == '.' or line[p - 1] == '"')) continue;
                if (at >= line.len or line[at] != '.') continue;
                at += 1;
                const word = nameAt(line, at);
                if (std.mem.eql(u8, word, u.name)) {
                    try u.value.append(a, try text.place(a, inText(text, line, p)));
                } else if (!u.others_in_key and word.len > 0 and !std.ascii.isUpper(word[0])) u.other = .{ try textm.print(a, "{s}.{s}", .{ u.module, word }), try text.place(a, inText(text, line, p)) };
            }
        }
    }

    /// The place in the code of byte `at` of its part `line`.
    fn inText(text: Text, line: []const u8, at: usize) usize {
        return @intFromPtr(line.ptr) - @intFromPtr(text.code.ptr) + at;
    }

    /// Why the value is not enough. Null: it is.
    pub fn problem(u: Uses, a: std.mem.Allocator) !?[]const u8 {
        if (!u.takes) return try textm.print(a, "no code of the app takes \"{s}\"", .{u.file});
        if (u.other) |x| return try textm.print(a, "the app uses `{s}` at {s}", .{ x[0], x[1] });
        const n = u.value.items.len;
        if (n != 1) return try textm.print(a, "the app has `{s}.{s}` at {d} places{s}{s}", .{ u.module, u.name, n, if (n == 0) "" else ": ", try std.mem.join(a, ", ", u.value.items) });
        return null;
    }
};

/// The folder beside the copy `dir` with what a running app can take in place of a build: `assets/`
/// with the values, the key of each module (`NAME.key`), and the modules and the program of `emitLive`,
/// which are as deep as the copy for the paths in them.
pub fn liveDir(a: std.mem.Allocator, dir: []const u8) ![]const u8 {
    return textm.print(a, "{s}.live", .{dir});
}

const Import = struct { module: []const u8, rest: []const u8 };

/// `import Yard`: a module of the app. A module of a package has a dot, and is none.
fn importOf(line: []const u8) ?Import {
    const word = "import ";
    if (!std.mem.startsWith(u8, line, word)) return null;
    const text = std.mem.trimStart(u8, line[word.len..], " \t");
    const name = nameAt(text, 0);
    if (name.len == 0 or !std.ascii.isUpper(name[0]) or (name.len < text.len and text[name.len] == '.')) return null;
    const rest = std.mem.trim(u8, text[name.len..], " \t\r");
    return .{ .module = name, .rest = if (rest.len > 0 and rest[0] == '#') "" else rest };
}

/// The modules of the app that a module imports.
pub fn imports(a: std.mem.Allocator, src: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| if (importOf(std.mem.trimEnd(u8, l, " \t\r"))) |i| try out.append(a, i.module);
    return out.items;
}

/// `program` (`plugin.Data`) with the packages of the app `app`, which has each one on a line.
/// Null: one of the two has no such header.
pub fn withPackages(a: std.mem.Allocator, program: []const u8, app: []const u8) !?[]const u8 {
    const open = "app [main!] {\n";
    if (!std.mem.startsWith(u8, program, open)) return null;
    const from = (std.mem.indexOf(u8, app, "{\n") orelse return null) + 2;
    const to = std.mem.indexOfPos(u8, app, from, "\n}") orelse return null;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, open);
    var lines = std.mem.splitScalar(u8, app[from..to], '\n');
    while (lines.next()) |l| if (std.mem.indexOf(u8, l, ": platform \"") == null) {
        try out.appendSlice(a, l);
        try out.append(a, '\n');
    };
    try out.appendSlice(a, program[open.len..]);
    return out.items;
}

/// The bytes that the program printed, with `.` after the last one. Null: it printed none, or something else, or it
/// stopped before the `.`.
pub fn bytesOf(a: std.mem.Allocator, printed: []const u8) !?[]const u8 {
    const text = std.mem.trim(u8, printed, " \r\n");
    if (text.len < 2 or text[text.len - 1] != '.') return null;
    const digits = text[0 .. text.len - 1];
    const out = try a.alloc(u8, digits.len / 2);
    return std.fmt.hexToBytes(out, digits) catch null;
}

/// The message of the value itself, such as that of a thing with a wrong size, from the output `said` of the
/// program: `Yard.rocl:13: the thing ..`. Null: it is another error.
pub fn faultOf(a: std.mem.Allocator, file: []const u8, said: []const u8) !?[]const u8 {
    const head = "with this message:\n\n";
    const from = (std.mem.indexOf(u8, said, head) orelse return null) + head.len;
    const text = std.mem.trim(u8, said[from .. std.mem.indexOfPos(u8, said, from, "\n\n") orelse said.len], " \n");
    const word = "line ";
    const at = (std.mem.indexOf(u8, text, word) orelse return null) + word.len;
    var end = at;
    while (end < text.len and std.ascii.isDigit(text[end])) end += 1;
    if (end == at) return null;
    return try textm.print(a, "{s}:{s}: {s}\n", .{ file, text[at..end], text });
}

fn isName(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

fn nameAt(text: []const u8, at: usize) []const u8 {
    var end = at;
    while (end < text.len and isName(text[end])) end += 1;
    return text[at..end];
}

test "faultOf: the message of a value, with the line of its source" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const crash = "This item crashed\n\nin the module Thing, with this message:\n\n    the thing at (1, 2) (line 13): the sizes are above 0\n\n-- more\nline 9\n";
    try std.testing.expectEqualStrings("Yard.rocl:13: the thing at (1, 2) (line 13): the sizes are above 0\n", (try faultOf(a, "Yard.rocl", crash)).?);
    for ([_][]const u8{ "", "-- type mismatch\nline 13\n", "with this message:\n\n    no place\n\nline 4\n", "with this message:\n\n    a line of it\n" }) |other| {
        try std.testing.expectEqual(null, try faultOf(a, "Yard.rocl", other));
    }
}

test "Uses: when the value alone is enough" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const good = "import Yard\nx = f(Yard.built, \"Yard.rows\")\nk : Yard.Kind\n# Yard.hut\ny = MyYard.hut\nz = a.Yard.hut\n";
    const Row = struct { src: []const u8, problem: ?[]const u8 };
    for ([_]Row{
        .{ .src = good, .problem = null },
        .{ .src = good ++ "l = Yard.built\n", .problem = "the app has `Yard.built` at 2 places: Land.roc:2, Land.roc:7" },
        .{ .src = good ++ "l = (Yard.hut)(2)\n", .problem = "the app uses `Yard.hut` at Land.roc:7" },
        .{ .src = good ++ "expect Yard.built == 1\nexpect {\n\ty = Yard.hut\n\n\ty == Yard.built\n}\n# Yard.hut\n", .problem = null },
        .{ .src = good ++ "expect {\n\tYard.hut == 1\n}\n\nl = |_| {\n\texpect Yard.hut == 1\n}\n", .problem = "the app uses `Yard.hut` at Land.roc:12" },
        .{ .src = good ++ "expected = Yard.built\n", .problem = "the app has `Yard.built` at 2 places: Land.roc:2, Land.roc:7" },
        .{ .src = "import Yard as Y # why\n" ++ good, .problem = "the app uses `import Yard as Y # why` at Land.roc:1" },
        .{ .src = "import Yard exposing [Kind]\n" ++ good, .problem = "the app uses `import Yard exposing [Kind]` at Land.roc:1" },
        .{ .src = "import Yard\nx = Yard.built\n", .problem = "no code of the app takes \"Yard.rows\"" },
        .{ .src = "x = \"Yard.rows\"\n", .problem = "the app has `Yard.built` at 0 places" },
    }) |row| {
        var u: Uses = .{ .module = "Yard", .name = "built", .file = "Yard.rows" };
        try u.read(a, try .of(a, "Land.roc", row.src, null));
        const got = try u.problem(a);
        if (row.problem) |want| try std.testing.expectEqualStrings(want, got orelse "none") else try std.testing.expect(got == null);
    }
}

test "Uses: the key of a `plugin.Value` has the other names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var u: Uses = .{ .module = "Sky", .name = "rows", .file = "Sky.rows", .others_in_key = true };
    try u.read(a, try .of(a, "app.roc", "import Sky\nx = f(Sky.rows, \"Sky.rows\", Sky.day)\n", null));
    try std.testing.expectEqual(null, try u.problem(a));
    try u.read(a, try .of(a, "Page.roc", "\n\ny = Sky.rows\n", try srcmap.parse(a, "# source Page.boink\n3 1 12 5 12\n")));
    try std.testing.expectEqualStrings("the app has `Sky.rows` at 2 places: app.roc:2, Page.boink:12", (try u.problem(a)).?);
    for ([_][]const u8{ "spec = { sky: Sky.game }\n", "x = f(Sky.game)\n" }, [_]bool{ true, false }) |src, takes| {
        var other: Uses = .{ .module = "Sky", .name = "game", .file = "Sky.rows", .taken = "sky: Sky.game", .others_in_key = true };
        try other.read(a, try .of(a, "app.roc", src, null));
        try std.testing.expectEqual(takes, try other.problem(a) == null);
    }
}

test "imports, withPackages and bytesOf" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const found = try imports(a, "import a.B\nimport Props\nimport Rules as R\n\timport No\nimportant = 1\nimport Keys # x\r\n");
    try std.testing.expectEqual(@as(usize, 3), found.len);
    for (found, [_][]const u8{ "Props", "Rules", "Keys" }) |got, want| try std.testing.expectEqualStrings(want, got);
    const app = "app [Model, main] {\n\tcore: \"/a/main.roc\",\n\tpf: platform \"../web/main.roc\",\n\tsave: \"/s/main.roc\",\n}\n\nx = {\n}\n";
    try std.testing.expectEqualStrings("app [main!] {\n\tcore: \"/a/main.roc\",\n\tsave: \"/s/main.roc\",\n}\n\nimport Yard\n", (try withPackages(a, "app [main!] {\n}\n\nimport Yard\n", app)).?);
    try std.testing.expect(try withPackages(a, "app [main!] { }\n", app) == null);
    try std.testing.expect(try withPackages(a, "app [main!] {\n}\n", "app [main] { a: \"b\" }\n") == null);
    try std.testing.expectEqualSlices(u8, &.{ 0, 255, 26 }, (try bytesOf(a, "00ff1a.\n")).?);
    for ([_][]const u8{ "", "\n", ".", "0.", "0g.", "error", "00ff1a\n" }) |bad| try std.testing.expect(try bytesOf(a, bad) == null);
}
