//! Messages in the format of the Roc compiler (docs/TEMPLATES_DESIGN.md 7):
//! a title, `Foo.boink:line:col`, the line, a caret, a sentence.

const std = @import("std");

pub const LineCol = struct { line: u32, col: u32 };

/// 1-based line and column of byte `pos` (a tab is one column).
pub fn lineCol(src: []const u8, pos: usize) LineCol {
    var line: u32 = 1;
    var start: usize = 0;
    for (src[0..@min(pos, src.len)], 0..) |c, k| {
        if (c == '\n') {
            line += 1;
            start = k + 1;
        }
    }
    return .{ .line = line, .col = @intCast(pos - start + 1) };
}

pub const Loc = struct {
    file: []const u8,
    lc: LineCol,
    pub fn format(l: Loc, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.print("{s}:{d}:{d}", .{ l.file, l.lc.line, l.lc.col });
    }
};

/// One message as data (for the language server, `zig/boink/src/lsp.zig`): `out` is
/// the same messages in the printed format, made from these.
pub const Message = struct {
    kind: enum { err, warning },
    /// Byte offset in `src`, and its 1-based line and column.
    pos: u32,
    line: u32,
    col: u32,
    title: []const u8,
    /// The sentence, without the source line and the caret.
    body: []const u8,
};

pub const Diag = struct {
    gpa: std.mem.Allocator,
    file: []const u8, // display name, e.g. TodoMvc.boink
    src: []const u8,
    out: std.ArrayList(u8) = .empty,
    /// Every message reported, in order (`out` prints them).
    items: std.ArrayList(Message) = .empty,
    errors: u32 = 0,
    warnings: u32 = 0,
    open_hint: u32 = 0, // offset of the innermost open tag or block, for "unclosed" messages

    pub fn loc(d: *const Diag, pos: usize) Loc {
        return .{ .file = d.file, .lc = lineCol(d.src, pos) };
    }

    fn write(d: *Diag, kind: @FieldType(Message, "kind"), pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        const lc = lineCol(d.src, pos);
        const body = try std.fmt.allocPrint(d.gpa, fmt, args);
        try d.items.append(d.gpa, .{ .kind = kind, .pos = @intCast(@min(pos, d.src.len)), .line = lc.line, .col = lc.col, .title = title, .body = body });
        const mark = if (kind == .err) "●" else "○";
        try d.out.print(d.gpa, "── {s} {s} ── {s}:{d}:{d}\n\n", .{ mark, title, d.file, lc.line, lc.col });
        var ls = pos;
        while (ls > 0 and d.src[ls - 1] != '\n') ls -= 1;
        const le = std.mem.indexOfScalarPos(u8, d.src, ls, '\n') orelse d.src.len;
        try d.out.print(d.gpa, "{d} | {s}\n", .{ lc.line, d.src[ls..le] });
        var pad: usize = std.fmt.count("{d} | ", .{lc.line});
        try d.out.appendNTimes(d.gpa, ' ', pad);
        pad = 0;
        for (d.src[ls..pos]) |c| try d.out.append(d.gpa, if (c == '\t') '\t' else ' ');
        try d.out.appendSlice(d.gpa, "^\n\n");
        try d.out.appendSlice(d.gpa, body);
        try d.out.appendSlice(d.gpa, "\n\n");
    }

    pub fn report(d: *Diag, pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) error{ Reported, OutOfMemory } {
        d.errors += 1;
        try d.write(.err, pos, title, fmt, args);
        return error.Reported;
    }

    pub fn warn(d: *Diag, pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        d.warnings += 1;
        try d.write(.warning, pos, title, fmt, args);
    }
};

test "messages as data: kind, place, title and body, and the printed form from them" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var d: Diag = .{ .gpa = arena.allocator(), .file = "A.boink", .src = "<p>\n1 < 2</p>" };
    try d.warn(1, "HINT", "a {s}", .{"hint"});
    try std.testing.expectEqual(error.Reported, d.report(6, "BARE <", "write `&lt;`", .{}));
    try std.testing.expectEqual(@as(usize, 2), d.items.items.len);
    const m = d.items.items[1];
    try std.testing.expect(m.kind == .err);
    try std.testing.expectEqual(@as(u32, 2), m.line);
    try std.testing.expectEqual(@as(u32, 3), m.col);
    try std.testing.expectEqualStrings("BARE <", m.title);
    try std.testing.expectEqualStrings("write `&lt;`", m.body);
    try std.testing.expectEqualStrings("a hint", d.items.items[0].body);
    try std.testing.expect(std.mem.indexOf(u8, d.out.items, "── ● BARE < ── A.boink:2:3") != null);
}
