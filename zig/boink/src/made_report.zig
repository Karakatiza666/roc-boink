//! Reports of roc on a module that a plugin made from a file, such as `Yard.rocl`: what the place in
//! the module does not say. main.zig `translate` writes the result.
//!
//! | Report | At the file |
//! | --- | --- |
//! | a constant crashed, and the message has `line N` | the report is at line N |
//! | the same, and several files have an item at line N | a second check with `mark` in the modules tells the file |
//! | other constants crashed with the same message | those reports go (`sameCrash`) |
//! | `to_thing_part` is missing at a call that the plugin wrote | HINT: the item cannot be owned by a `Thing` |
//! | `named` or `own` is missing at such a call | HINT: the item cannot have a name, or own items |
//! | the type of such a call never resolved | the report goes when there is another error (main.zig `unresolvedToo`) |
const std = @import("std");
const textm = @import("text.zig");

const told = "The crash happened ";
/// The end of the last line before the message of a crash. A blank line follows. roc writes `with
/// this message:`, and breaks the line anywhere when it is longer than 80 columns.
const told_end = "message:";

/// The sentence of a crash that is told at the line that its message names.
pub const item_crashed = "This item crashed when the build ran this definition:";
/// The same for a definition in a Roc file of the app.
pub const item_crashed_app = "This item crashed when the build ran this definition of the app:";

/// Each constant that uses a value crashes with it, and roc reports all of them with one message.
/// The first report at the item stays, and the others are `gone`. A definition in the module of a plugin
/// comes before one of the app, which only uses it.
pub fn sameCrash(blocks: []const []const u8, gone: []bool) void {
    for ([_][]const u8{ item_crashed, item_crashed_app }) |sentence| keepFirst(blocks, gone, sentence);
}

fn keepFirst(blocks: []const []const u8, gone: []bool, sentence: []const u8) void {
    for (blocks, 0..) |b, i| {
        if (gone[i] or std.mem.indexOf(u8, b, sentence) == null) continue;
        const message = crashMessage(b) orelse continue;
        for (blocks, gone, 0..) |other, *o, n| {
            if (n != i and std.mem.eql(u8, message, crashMessage(other) orelse continue)) o.* = true;
        }
    }
}

/// The message of a crash and the module, such as `Yard.roc`, whose line it names.
pub const Told = struct { message: []const u8, module: []const u8 };

/// A line number of module `n` (from 1) in the second check: `n` times this, and the line.
const mark_unit = 1_000_000;

/// The start of the call for an item of line `line`.
pub fn itemCall(a: std.mem.Allocator, line: u32) ![]u8 {
    return textm.print(a, ".own({d}, ", .{line});
}

/// `text`, a module of a plugin, with the calls for the items of `line` marked as those of module `n`.
pub fn mark(a: std.mem.Allocator, text: []const u8, line: u32, n: u32) ![]u8 {
    return std.mem.replaceOwned(u8, a, text, try itemCall(a, line), try itemCall(a, n * mark_unit + line));
}

/// Reads a crash of the second check: the number of its module, and the message as it is with no mark.
/// Null: the message names no marked line.
pub fn unmark(a: std.mem.Allocator, body: []const []const u8) !?struct { n: u32, message: []const u8 } {
    const marked = crashLine(body) orelse return null;
    if (marked < mark_unit) return null;
    const message = crashMessage(try std.mem.join(a, "\n", body)) orelse return null;
    const line = try textm.print(a, "line {d}", .{marked % mark_unit});
    return .{ .n = marked / mark_unit, .message = try std.mem.replaceOwned(u8, a, message, try textm.print(a, "line {d}", .{marked}), line) };
}

pub fn crashMessage(block: []const u8) ?[]const u8 {
    const at = std.mem.indexOf(u8, block, told) orelse return null;
    const end = std.mem.indexOfPos(u8, block, at, told_end ++ "\n\n") orelse return null;
    return std.mem.trim(u8, block[end + told_end.len ..], " \r\n");
}

/// The line `line N` or `(line N)` that the message of a crash names. `body`: the report with no header.
/// The place in the module of the crash, which roc writes before the message, does not count.
pub fn crashLine(body: []const []const u8) ?u32 {
    const start = crashText(body) orelse return null;
    const message = for (body[start..], start..) |l, i| {
        if (std.mem.endsWith(u8, std.mem.trimEnd(u8, l, " \r"), told_end)) break i + 1;
    } else return null;
    for (body[message..]) |l| {
        const word = "line ";
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, l, at, word)) |p| {
            at = p + word.len;
            if (p > 0 and std.ascii.isAlphanumeric(l[p - 1])) continue;
            var end = at;
            while (end < l.len and std.ascii.isDigit(l[end])) end += 1;
            return std.fmt.parseInt(u32, l[at..end], 10) catch continue;
        }
    }
    return null;
}

/// The index of the line of `body` from which the crash is told: `The crash happened in ..`.
pub fn crashText(body: []const []const u8) ?usize {
    return for (body, 0..) |l, i| {
        if (std.mem.startsWith(u8, l, told)) break i;
    } else null;
}

/// Roc could not find the type of the value, because of an error elsewhere.
pub fn neverResolved(a: std.mem.Allocator, body: []const []const u8) !bool {
    const flat = try std.mem.join(a, " ", body);
    return std.mem.indexOf(u8, flat, " never resolved to a concrete type,") != null;
}

const owns = " The indentation says which item owns which.";

/// What a missing method of the format means for the author. Null: another method, or no type.
pub fn itemHint(a: std.mem.Allocator, body: []const []const u8) !?[]const u8 {
    const head = "which does not have a method named ";
    const flat = try std.mem.join(a, "\n", body);
    const at = (std.mem.indexOf(u8, flat, head) orelse return null) + head.len;
    const comma = std.mem.indexOfScalarPos(u8, flat, at, ',') orelse return null;
    const method = flat[at..comma];
    const types = std.mem.trimStart(u8, flat[std.mem.indexOfScalarPos(u8, flat, comma, ':') orelse return null ..], ": \r\n");
    var end: usize = 0;
    while (end < types.len and (std.ascii.isAlphanumeric(types[end]) or types[end] == '.' or types[end] == '_')) end += 1;
    if (end == 0 or !std.ascii.isUpper(types[0])) return null;
    const name = types[0..end];
    if (std.mem.eql(u8, method, "named")) return try std.mem.concat(a, u8, &.{ "a `", name, "` cannot have a name." });
    if (std.mem.eql(u8, method, "own")) return try std.mem.concat(a, u8, &.{ "a `", name, "` cannot own items." ++ owns });
    const before = "to_";
    const after = "_part";
    if (method.len <= before.len + after.len or !std.mem.startsWith(u8, method, before) or !std.mem.endsWith(u8, method, after)) return null;
    const owner = try a.dupe(u8, method[before.len .. method.len - after.len]);
    owner[0] = std.ascii.toUpper(owner[0]);
    return try std.mem.concat(a, u8, &.{ "a `", name, "` cannot be owned by a `", owner, "`." ++ owns });
}

test "crashLine: the line in the message, not the place in the module" {
    const place = "The crash happened in the module Thing (line 215, column 60), with this message:";
    const Row = struct { message: []const u8, line: ?u32 };
    for ([_]Row{
        .{ .message = "    the thing at (8, 0.55, 8) (line 20): the sizes of a body are above 0", .line = 20 },
        .{ .message = "    line 13: the item above is a wait", .line = 13 },
        .{ .message = "    the thing at (0, 1, 3), line 34, points to lamp", .line = 34 },
        .{ .message = "    the outline 7 of line x is at line 5", .line = 5 },
        .{ .message = "    the spline 7 is not known", .line = null },
        .{ .message = "    line 99999999999", .line = null },
    }) |r| {
        try std.testing.expectEqual(r.line, crashLine(&.{ "This definition crashed.", "", place, "", r.message }));
        try std.testing.expectEqual(@as(?u32, null), crashLine(&.{ "This definition crashed.", "", r.message }));
    }
    try std.testing.expectEqual(@as(?u32, 20), crashLine(&.{ "The crash happened here:", "", "view = el(\"line 3\")", "       ^^", "", "with this message:", "", "    (line 20): no" }));
    // roc breaks a line that is longer than 80 columns.
    for ([_][2][]const u8{ .{ "The crash happened in the module Bindings (line 60, column 5), with this", "message:" }, .{ "The crash happened in the module BindingsOf (line 60, column 15), with", "this message:" } }) |broken| {
        try std.testing.expectEqual(@as(?u32, 26), crashLine(&.{ "This definition crashed.", "", broken[0], broken[1], "", "    input: line 26: no" }));
    }
    try std.testing.expectEqual(@as(?usize, 1), crashText(&.{ "a", place }));
}

test "mark and unmark: the file of a crash" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = "$p1 = $p1.own(18, x(18, 2))\n$p1 = $p1.own(180, y)\n";
    try std.testing.expectEqualStrings("$p1 = $p1.own(2000018, x(18, 2))\n$p1 = $p1.own(180, y)\n", try mark(a, text, 18, 2));
    const place = "The crash happened in the module Thing (line 215, column 60), with this message:";
    const got = (try unmark(a, &.{ "", place, "", "    `b` (line 2000018): no, 18", "" })).?;
    try std.testing.expectEqual(@as(u32, 2), got.n);
    try std.testing.expectEqualStrings("`b` (line 18): no, 18", got.message);
    try std.testing.expect(try unmark(a, &.{ place, "    `b` (line 18): no" }) == null);
    try std.testing.expect(try unmark(a, &.{"line 2000018"}) == null);
}

test "sameCrash: only the reports with the message of an item" {
    const item = "── ✗ compile time crash ── Y.rocl:20:2\n\n" ++ item_crashed ++ "\n\nThe crash happened here, with this message:\n\n    line 20: no\n\n";
    const use = "── ✗ compile time crash ── app.roc:3:1\n\nThe crash happened with this message:\n\n    line 20: no\n";
    const other = "── ✗ compile time crash ── app.roc:4:1\n\nThe crash happened with this message:\n\n    line 21: no\n";
    const plain = "── ✗ type mismatch ── app.roc:5:1\n\nNo.\n";
    var gone: [4]bool = @splat(false);
    sameCrash(&.{ use, item, other, plain }, &gone);
    try std.testing.expectEqualSlices(bool, &.{ true, false, false, false }, &gone);
    const here = "── ✗ compile time crash ── app.roc:7:1\n\nThe crash happened here:\n\na = b\n    ^\n\nwith this message:\n\n    line 20: no\n";
    gone = @splat(false);
    sameCrash(&.{ here, item, other, plain }, &gone);
    try std.testing.expectEqualSlices(bool, &.{ true, false, false, false }, &gone);
    const broken = "── ✗ compile time crash ── app.roc:6:1\n\nThe crash happened in the module Bindings (line 60, column 5), with this\nmessage:\n\n    line 20: no\n";
    gone = @splat(false);
    sameCrash(&.{ broken, item, other, plain }, &gone);
    try std.testing.expectEqualSlices(bool, &.{ true, false, false, false }, &gone);
    gone = @splat(false);
    sameCrash(&.{ item, use, item, other }, &gone);
    try std.testing.expectEqualSlices(bool, &.{ false, true, true, false }, &gone);
    gone = @splat(false);
    // The definition in the module of the plugin is the one that stays, in any order.
    const of_app = "── ✗ compile time crash ── Y.rocl:20:2\n\n" ++ item_crashed_app ++ "\n\nThe crash happened with this message:\n\n    line 20: no\n";
    sameCrash(&.{ of_app, item, of_app, other }, &gone);
    try std.testing.expectEqualSlices(bool, &.{ true, false, true, false }, &gone);
    gone = @splat(false);
    sameCrash(&.{ use, use, other, plain }, &gone);
    try std.testing.expectEqualSlices(bool, &.{ false, false, false, false }, &gone);
}

test "itemHint: the methods of the format, and no other" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Row = struct { method: []const u8, type: []const u8, hint: ?[]const u8 };
    for ([_]Row{
        .{ .method = "to_thing_part", .type = "Level(_k)", .hint = "a `Level` cannot be owned by a `Thing`. The indentation says which item owns which." },
        .{ .method = "named", .type = "Do(_a)", .hint = "a `Do` cannot have a name." },
        .{ .method = "own", .type = "Look", .hint = "a `Look` cannot own items. The indentation says which item owns which." },
        .{ .method = "to_level_part", .type = "{ x : F32 }", .hint = null },
        .{ .method = "to_part", .type = "Look", .hint = null },
        .{ .method = "paint", .type = "Look", .hint = null },
    }) |r| {
        const got = try itemHint(a, &.{ "x", "", try std.fmt.allocPrint(a, "The value's type, which does not have a method named {s}, is:", .{r.method}), "", try std.fmt.allocPrint(a, "    {s}", .{r.type}) });
        if (r.hint) |h| try std.testing.expectEqualStrings(h, got.?) else try std.testing.expect(got == null);
    }
    try std.testing.expect(try itemHint(a, &.{"This call is wrong."}) == null);
}
