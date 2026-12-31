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
//!
//! A module that a plugin made with no value of its own may also name `Rules.built`: it checks its
//! rows against it, and keeps nothing of it (packages/live). It does not count.
const std = @import("std");
const textm = @import("text.zig");

/// What the modules of the app outside of the plugin's say about one module with a value.
pub const Uses = struct {
    module: []const u8,
    name: []const u8,
    file: []const u8,
    /// `plugin.Value`: its key has all other names of the module, so a use of them is no problem.
    others_in_key: bool = false,
    value: usize = 0,
    other: ?[]const u8 = null,
    takes: bool = false,

    pub fn read(u: *Uses, a: std.mem.Allocator, src: []const u8) !void {
        if (std.mem.indexOf(u8, src, try textm.print(a, "\"{s}\"", .{u.file})) != null) u.takes = true;
        var lines = std.mem.splitScalar(u8, src, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t\r");
            if (line.len == 0 or line[0] == '#') continue;
            if (importOf(line)) |i| {
                if (std.mem.eql(u8, i.module, u.module) and i.rest.len > 0) u.other = line;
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
                    u.value += 1;
                } else if (!u.others_in_key and word.len > 0 and !std.ascii.isUpper(word[0])) u.other = try textm.print(a, "{s}.{s}", .{ u.module, word });
            }
        }
    }

    /// Why the value is not enough. Null: it is.
    pub fn problem(u: Uses, a: std.mem.Allocator) !?[]const u8 {
        if (!u.takes) return try textm.print(a, "no code of the app takes \"{s}\"", .{u.file});
        if (u.other) |x| return try textm.print(a, "the app uses `{s}`", .{x});
        if (u.value != 1) return try textm.print(a, "the app has `{s}.{s}` at {d} places", .{ u.module, u.name, u.value });
        return null;
    }
};

/// The folder beside the copy `dir` with what a running app can take in place of a build: `assets/`
/// with the values, the key of each module (`NAME.key`), and the modules and the program of `emitLive`,
/// which are as deep as the copy for the paths in them.
pub fn liveDir(a: std.mem.Allocator, dir: []const u8) ![]const u8 {
    return textm.print(a, "{s}.live", .{dir});
}

/// Whether `text` is one of `list`, the same slice.
pub fn has(list: []const []const u8, text: []const u8) bool {
    for (list) |x| if (x.ptr == text.ptr) return true;
    return false;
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
        .{ .src = good ++ "l = Yard.built\n", .problem = "the app has `Yard.built` at 2 places" },
        .{ .src = good ++ "l = (Yard.hut)(2)\n", .problem = "the app uses `Yard.hut`" },
        .{ .src = "import Yard as Y # why\n" ++ good, .problem = "the app uses `import Yard as Y # why`" },
        .{ .src = "import Yard exposing [Kind]\n" ++ good, .problem = "the app uses `import Yard exposing [Kind]`" },
        .{ .src = "import Yard\nx = Yard.built\n", .problem = "no code of the app takes \"Yard.rows\"" },
        .{ .src = "x = \"Yard.rows\"\n", .problem = "the app has `Yard.built` at 0 places" },
    }) |row| {
        var u: Uses = .{ .module = "Yard", .name = "built", .file = "Yard.rows" };
        try u.read(a, row.src);
        const got = try u.problem(a);
        if (row.problem) |want| try std.testing.expectEqualStrings(want, got orelse "none") else try std.testing.expect(got == null);
    }
}

test "Uses: the key of a `plugin.Value` has the other names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var u: Uses = .{ .module = "Sky", .name = "rows", .file = "Sky.rows", .others_in_key = true };
    try u.read(a, "import Sky\nx = f(Sky.rows, \"Sky.rows\", Sky.day)\n");
    try std.testing.expectEqual(null, try u.problem(a));
    try u.read(a, "y = Sky.rows\n");
    try std.testing.expectEqualStrings("the app has `Sky.rows` at 2 places", (try u.problem(a)).?);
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
