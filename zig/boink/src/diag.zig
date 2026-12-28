//! Messages in the format of the Roc compiler (docs/TEMPLATES_DESIGN.md 7):
//! a title, `Foo.boink:line:col`, the line, a caret, a sentence.

const std = @import("std");
const srcmap = @import("srcmap.zig");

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

/// The byte offset of 1-based `line` and `col` in `src` (the end of the line or of `src`
/// when they are past it): the inverse of `lineCol`.
pub fn posOf(src: []const u8, line: u32, col: u32) usize {
    var ls: usize = 0;
    var k: u32 = 1;
    while (k < line) : (k += 1) ls = (std.mem.indexOfScalarPos(u8, src, ls, '\n') orelse return src.len) + 1;
    const le = std.mem.indexOfScalarPos(u8, src, ls, '\n') orelse src.len;
    return @min(ls + (col -| 1), le);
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
    /// PL1: `src` is a plugin's output (`.boink/app/Post.boink`, the `file`); each message is
    /// told at the plugin's source through the plugin's map, with one line that names the
    /// plugin. Null: `src` is the template the user wrote.
    up: ?Upstream = null,
    /// LD5: the runs of the text that the load pass writes after the source (`loads.zig`), in
    /// order, and where that text starts. A place in it is told at the user's text of its run.
    tail: std.ArrayList(Run) = .empty,
    tail_at: u32 = std.math.maxInt(u32),

    pub const Run = struct { at: u32, src: u32, len: u32 };

    /// The user's place of `pos`: in its run, else at the end of the run before it.
    pub fn origin(d: *const Diag, pos: usize) u32 {
        if (pos < d.tail_at or d.tail.items.len == 0) return @intCast(pos);
        var best: Run = d.tail.items[0];
        for (d.tail.items) |r| {
            if (r.at > pos) break;
            best = r;
        }
        return best.src + @min(@as(u32, @intCast(pos -| best.at)), best.len);
    }

    pub const Upstream = struct {
        map: *const srcmap.Map,
        /// The plugin's source as the user names it (`app/Post.md`) and its bytes.
        file: []const u8,
        src: []const u8,
        plugin: []const u8,
    };

    pub fn loc(d: *const Diag, pos: usize) Loc {
        return .{ .file = d.file, .lc = lineCol(d.src, d.origin(pos)) };
    }

    fn write(d: *Diag, kind: @FieldType(Message, "kind"), pos_: usize, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        const pos: usize = d.origin(pos_);
        const here = lineCol(d.src, pos);
        const body = try std.fmt.allocPrint(d.gpa, fmt, args);
        // The place told: in the plugin's source when its map has one, else in `src`.
        var file = d.file;
        var src = d.src;
        var lc = here;
        var at = @min(pos, d.src.len);
        if (d.up) |up| if (up.map.resolve(here.line, here.col)) |p| {
            file = up.file;
            src = up.src;
            lc = .{ .line = p.line, .col = p.col };
            at = posOf(up.src, p.line, p.col);
        };
        try d.items.append(d.gpa, .{ .kind = kind, .pos = @intCast(@min(pos, d.src.len)), .line = lc.line, .col = lc.col, .title = title, .body = body });
        const mark = if (kind == .err) "●" else "○";
        try d.out.print(d.gpa, "── {s} {s} ── {s}:{d}:{d}\n\n", .{ mark, title, file, lc.line, lc.col });
        var ls = at;
        while (ls > 0 and src[ls - 1] != '\n') ls -= 1;
        const le = std.mem.indexOfScalarPos(u8, src, ls, '\n') orelse src.len;
        try d.out.print(d.gpa, "{d} | {s}\n", .{ lc.line, src[ls..le] });
        const pad: usize = std.fmt.count("{d} | ", .{lc.line});
        try d.out.appendNTimes(d.gpa, ' ', pad);
        for (src[ls..at]) |c| try d.out.append(d.gpa, if (c == '\t') '\t' else ' ');
        try d.out.appendSlice(d.gpa, "^\n\n");
        try d.out.appendSlice(d.gpa, body);
        if (d.up) |up| {
            if (src.ptr == up.src.ptr) {
                try d.out.print(d.gpa, "\n\nThe plugin `{s}` made this text: it is at {s}:{d}:{d} of its output.", .{ up.plugin, d.file, here.line, here.col });
            } else {
                try d.out.print(d.gpa, "\n\nThe plugin `{s}` wrote this text of its output for {s}; it has no place in that file.", .{ up.plugin, up.file });
            }
        }
        try d.out.appendSlice(d.gpa, "\n\n");
    }

    /// Add `text` at the end of `out`, the source with its tail. A message about it points at `src`.
    pub fn addTail(d: *Diag, out: *std.ArrayList(u8), src: u32, text: []const u8) !void {
        try d.tail.append(d.gpa, .{ .at = @intCast(out.items.len), .src = d.origin(src), .len = 1 });
        try out.appendSlice(d.gpa, text);
    }

    /// Add the bytes `start..end` of `out` at its end.
    pub fn copyTail(d: *Diag, out: *std.ArrayList(u8), start: u32, end: u32) !void {
        try d.tail.append(d.gpa, .{ .at = @intCast(out.items.len), .src = d.origin(start), .len = end - start });
        try out.ensureUnusedCapacity(d.gpa, end - start);
        out.appendSliceAssumeCapacity(out.items[start..end]);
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

test "upstream (PL1): a message at the plugin's source, with the plugin named" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Post.boink line 2 is Post.md line 5 from column 3 (a `> ` prefix dropped); line 1 is
    // text the plugin wrote, with no anchor.
    const map = (try srcmap.parse(a, "# source Post.md\n2 1 5 3 9\n")).?;
    const md = "a\nb\nc\nd\n> <p>1 < 2</p>\n";
    var d: Diag = .{ .gpa = a, .file = ".boink/app/Post.boink", .src = "<main>\n<p>1 < 2</p>\n", .up = .{ .map = &map, .file = "app/Post.md", .src = md, .plugin = "quote" } };
    try std.testing.expectEqual(error.Reported, d.report(12, "BARE <", "write `&lt;`", .{}));
    try std.testing.expectEqualStrings(
        "── ● BARE < ── app/Post.md:5:8\n\n5 | > <p>1 < 2</p>\n           ^\n\nwrite `&lt;`\n\nThe plugin `quote` made this text: it is at .boink/app/Post.boink:2:6 of its output.\n\n",
        d.out.items,
    );
    try std.testing.expectEqual(@as(u32, 5), d.items.items[0].line);
    try std.testing.expectEqual(@as(u32, 8), d.items.items[0].col);
    // No place in the source: the plugin's output.
    d.out.clearRetainingCapacity();
    try d.warn(1, "HINT", "a hint", .{});
    try std.testing.expect(std.mem.startsWith(u8, d.out.items, "── ○ HINT ── .boink/app/Post.boink:1:2\n\n1 | <main>\n"));
    try std.testing.expect(std.mem.indexOf(u8, d.out.items, "The plugin `quote` wrote this text of its output for app/Post.md; it has no place in that file.") != null);
}

test "posOf is the inverse of lineCol" {
    const src = "ab\n\tcd\nef";
    for (0..src.len) |p| {
        const lc = lineCol(src, p);
        try std.testing.expectEqual(p, posOf(src, lc.line, lc.col));
    }
    try std.testing.expectEqual(@as(usize, 2), posOf(src, 1, 9));
    try std.testing.expectEqual(src.len, posOf(src, 9, 1));
}
