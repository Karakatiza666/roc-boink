//! Source maps, version 2 (docs/TEMPLATES_DESIGN.md 5.9).
//!
//! A map gives, for positions of an output text, the positions of its source file:
//!
//!   # source Foo.boink              the source file (a name in the directory of the output)
//!   # any other comment             ignored
//!   12 3 4 5 6                      a run: output line col, source line col, length
//!   a 12 20 4 9                     an anchor: output line col, source line col
//!   n 12 5 12 30 Title<TAB>Hint     a report note (docs/RENDER_VALUE_DESIGN.md D9): the range
//!                                   from output line col to line col (the end is not in it)
//!
//! A run is text copied from the source: each column inside it maps to the same offset in
//! the source. An anchor marks text that the writer made (a plugin's expansion): a position
//! that no run covers maps to the last anchor at or before it. Lines and columns are
//! 1-based; a column counts bytes (a tab is one column), as diag.zig `lineCol` does.
//! A map with no `# source` line (version 1, boink 0.x up to PL1) names no file: the
//! reader takes the module's `.boink` file.

const std = @import("std");

pub const source_prefix = "# source ";

pub const Run = struct { out_line: u32, out_col: u32, src_line: u32, src_col: u32, len: u32 };
pub const Anchor = struct { out_line: u32, out_col: u32, src_line: u32, src_col: u32 };

/// A source position: line, column, and the column after the run (`col + 1` for an anchor).
pub const Pos = struct { line: u32, col: u32, end: u32 };

/// A report note: a title and a hint for a range of the output, from `l1:c1` up to but not
/// including `l2:c2`. `boink check` puts them on a Roc report whose position is in the range.
pub const Note = struct {
    l1: u32,
    c1: u32,
    l2: u32,
    c2: u32,
    title: []const u8,
    hint: []const u8,

    pub fn contains(n: Note, line: u32, col: u32) bool {
        const after_start = line > n.l1 or (line == n.l1 and col >= n.c1);
        const before_end = line < n.l2 or (line == n.l2 and col < n.c2);
        return after_start and before_end;
    }
};

pub const Map = struct {
    /// The `# source` name; null in a version 1 map.
    source: ?[]const u8 = null,
    runs: []const Run = &.{},
    anchors: []const Anchor = &.{},
    notes: []const Note = &.{},

    /// The note whose range holds `line:col` of the output; of nested notes, the one that starts last.
    pub fn noteAt(m: Map, line: u32, col: u32) ?Note {
        var best: ?Note = null;
        for (m.notes) |n| if (n.contains(line, col)) {
            if (best) |b| if (b.l1 > n.l1 or (b.l1 == n.l1 and b.c1 > n.c1)) continue;
            best = n;
        };
        return best;
    }

    /// The run that covers `line:col` of the output, at the same offset in the source.
    pub fn run(m: Map, line: u32, col: u32) ?Pos {
        for (m.runs) |e| if (e.out_line == line and col >= e.out_col and col < e.out_col + @max(e.len, 1))
            return .{ .line = e.src_line, .col = e.src_col + (col - e.out_col), .end = e.src_col + e.len };
        return null;
    }

    /// The inverse of `run`: the position of the output that copies `line:col` of the source,
    /// through the first run that covers it (`end`: the column after the run in the output).
    /// Runs only: a position that no run covers, though an anchor may, gives null.
    pub fn inverse(m: Map, line: u32, col: u32) ?Pos {
        for (m.runs) |e| if (e.src_line == line and col >= e.src_col and col < e.src_col + @max(e.len, 1))
            return .{ .line = e.out_line, .col = e.out_col + (col - e.src_col), .end = e.out_col + e.len };
        return null;
    }

    /// The last anchor at or before `line:col` of the output: on the line, else before it.
    pub fn anchor(m: Map, line: u32, col: u32) ?Pos {
        var best: ?Anchor = null;
        for (m.anchors) |x| {
            if (x.out_line > line or (x.out_line == line and x.out_col > col)) continue;
            if (best) |b| if (b.out_line > x.out_line or (b.out_line == x.out_line and b.out_col > x.out_col)) continue;
            best = x;
        }
        const b = best orelse return null;
        return .{ .line = b.src_line, .col = b.src_col, .end = b.src_col + 1 };
    }

    /// The first place on `line` of the source that the map has. Null: the output has nothing of the line.
    pub fn sourceLine(m: Map, line: u32) ?Pos {
        var col: ?u32 = null;
        for (m.runs) |x| if (x.src_line == line) {
            col = @min(col orelse x.src_col, x.src_col);
        };
        for (m.anchors) |x| if (x.src_line == line) {
            col = @min(col orelse x.src_col, x.src_col);
        };
        const c = col orelse return null;
        return .{ .line = line, .col = c, .end = c + 1 };
    }

    /// A run, else an anchor.
    pub fn resolve(m: Map, line: u32, col: u32) ?Pos {
        return m.run(line, col) orelse m.anchor(line, col);
    }
};

/// Read a map of version 1 or 2; null when a line is not a run, an anchor or a comment.
pub fn parse(a: std.mem.Allocator, text: []const u8) !?Map {
    var m: Map = .{};
    var runs: std.ArrayList(Run) = .empty;
    var anchors: std.ArrayList(Anchor) = .empty;
    var notes: std.ArrayList(Note) = .empty;
    var it = std.mem.tokenizeScalar(u8, text, '\n');
    while (it.next()) |raw| {
        const l = std.mem.trimEnd(u8, raw, " \r");
        if (l.len == 0) continue;
        if (l[0] == '#') {
            if (std.mem.startsWith(u8, l, source_prefix) and m.source == null) {
                const name = std.mem.trim(u8, l[source_prefix.len..], " ");
                if (name.len > 0) m.source = try a.dupe(u8, name);
            }
            continue;
        }
        if (l.len > 1 and l[0] == 'n' and l[1] == ' ') {
            try notes.append(a, try parseNote(a, l) orelse return null);
            continue;
        }
        var f = std.mem.tokenizeScalar(u8, l, ' ');
        const is_anchor = l[0] == 'a';
        if (is_anchor) _ = f.next();
        var v: [5]u32 = undefined;
        const n: usize = if (is_anchor) 4 else 5;
        for (v[0..n]) |*x| x.* = std.fmt.parseInt(u32, f.next() orelse return null, 10) catch return null;
        if (f.next() != null) return null;
        if (is_anchor) {
            try anchors.append(a, .{ .out_line = v[0], .out_col = v[1], .src_line = v[2], .src_col = v[3] });
        } else {
            try runs.append(a, .{ .out_line = v[0], .out_col = v[1], .src_line = v[2], .src_col = v[3], .len = v[4] });
        }
    }
    m.runs = try runs.toOwnedSlice(a);
    m.anchors = try anchors.toOwnedSlice(a);
    m.notes = try notes.toOwnedSlice(a);
    return m;
}

fn parseNote(a: std.mem.Allocator, l: []const u8) !?Note {
    var v: [4]u32 = undefined;
    var p: usize = 2;
    for (&v) |*x| {
        const e = std.mem.indexOfScalarPos(u8, l, p, ' ') orelse return null;
        x.* = std.fmt.parseInt(u32, l[p..e], 10) catch return null;
        p = e + 1;
    }
    const tab = std.mem.indexOfScalarPos(u8, l, p, '\t') orelse return null;
    return .{ .l1 = v[0], .c1 = v[1], .l2 = v[2], .c2 = v[3], .title = try a.dupe(u8, l[p..tab]), .hint = try a.dupe(u8, l[tab + 1 ..]) };
}

/// The map line of a note; a tab or a line break in the title or the hint becomes a space.
pub fn noteLine(a: std.mem.Allocator, n: Note) ![]u8 {
    var o: std.ArrayList(u8) = .empty;
    try o.print(a, "n {d} {d} {d} {d} ", .{ n.l1, n.c1, n.l2, n.c2 });
    for ([_][]const u8{ n.title, "\t", n.hint, "\n" }, 0..) |part, k| for (part) |c|
        try o.append(a, if ((k == 0 or k == 2) and (c == '\t' or c == '\n' or c == '\r')) ' ' else c);
    return o.items;
}

/// How a generator marks a range of its output text for a report note. `wrap` puts two
/// control-byte marks around the text; the marks travel through the generator's buffers like
/// any text; `strip` takes them out of the final text and gives the notes, in output
/// line and column. `Stripped.shift` moves a column of the marked text to the stripped text.
pub const Marks = struct {
    items: std.ArrayList(struct { title: []const u8, hint: []const u8 }) = .empty,

    pub fn wrap(m: *Marks, a: std.mem.Allocator, title: []const u8, hint: []const u8, code: []const u8) ![]u8 {
        const id = m.items.items.len;
        try m.items.append(a, .{ .title = title, .hint = hint });
        return std.fmt.allocPrint(a, "\x01{d}\x02{s}\x03{d}\x02", .{ id, code, id });
    }

    pub const Cut = struct { line: u32, col: u32, len: u32 };
    pub const Stripped = struct {
        text: []const u8,
        notes: []const Note,
        cuts: []const Cut,

        /// A column of the marked text, on `line`, as a column of the stripped text.
        pub fn shift(s: Stripped, line: u32, col: u32) u32 {
            var d: u32 = 0;
            for (s.cuts) |c| if (c.line == line and c.col < col) {
                d += c.len;
            };
            return col - d;
        }
    };

    pub fn strip(m: *const Marks, a: std.mem.Allocator, text: []const u8) !Stripped {
        if (m.items.items.len == 0) return .{ .text = text, .notes = &.{}, .cuts = &.{} };
        const Pos2 = struct { line: u32, col: u32 };
        const open = try a.alloc(?Pos2, m.items.items.len);
        const close = try a.alloc(?Pos2, m.items.items.len);
        @memset(open, null);
        @memset(close, null);
        var out: std.ArrayList(u8) = .empty;
        var cuts: std.ArrayList(Cut) = .empty;
        var line: u32 = 1;
        var col: u32 = 1;
        var ocol: u32 = 1;
        var i: usize = 0;
        while (i < text.len) {
            const c = text[i];
            if (c == 1 or c == 3) mark: {
                // A byte that is not a whole mark of `wrap` stays as text.
                const e = std.mem.indexOfScalarPos(u8, text, i + 1, 2) orelse break :mark;
                const id = std.fmt.parseInt(usize, text[i + 1 .. e], 10) catch break :mark;
                if (id >= open.len) break :mark;
                (if (c == 1) open else close)[id] = .{ .line = line, .col = col };
                const len: u32 = @intCast(e + 1 - i);
                try cuts.append(a, .{ .line = line, .col = ocol, .len = len });
                ocol += len;
                i = e + 1;
                continue;
            }
            try out.append(a, c);
            i += 1;
            if (c == '\n') {
                line += 1;
                col = 1;
                ocol = 1;
            } else {
                col += 1;
                ocol += 1;
            }
        }
        var notes: std.ArrayList(Note) = .empty;
        for (m.items.items, 0..) |it, id| {
            const o = open[id] orelse continue;
            const e = close[id] orelse continue;
            try notes.append(a, .{ .l1 = o.line, .c1 = o.col, .l2 = e.line, .c2 = e.col, .title = it.title, .hint = it.hint });
        }
        return .{ .text = out.items, .notes = notes.items, .cuts = cuts.items };
    }
};

/// A run of a downstream map (boink's `Foo.roc.map`) whose source is the output of an
/// upstream map (a plugin's map of `Post.boink` from `Post.md`), told in the upstream
/// map's source: one run for each piece that the upstream map copies, in order. A piece
/// that no upstream run covers (text the plugin wrote) maps from the anchor before it,
/// with the length of the piece; a piece with no anchor either is dropped.
pub fn through(a: std.mem.Allocator, up: Map, r: Run) ![]Run {
    var out: std.ArrayList(Run) = .empty;
    var k: u32 = 0;
    while (k < r.len) {
        const col = r.src_col + k;
        if (up.run(r.src_line, col)) |p| {
            // As many columns as the upstream run still covers.
            var n: u32 = 1;
            while (k + n < r.len) : (n += 1) {
                const q = up.run(r.src_line, col + n) orelse break;
                if (q.line != p.line or q.col != p.col + n) break;
            }
            try out.append(a, .{ .out_line = r.out_line, .out_col = r.out_col + k, .src_line = p.line, .src_col = p.col, .len = n });
            k += n;
            continue;
        }
        var n: u32 = 1;
        while (k + n < r.len and up.run(r.src_line, col + n) == null) n += 1;
        if (up.anchor(r.src_line, col)) |p|
            try out.append(a, .{ .out_line = r.out_line, .out_col = r.out_col + k, .src_line = p.line, .src_col = p.col, .len = n });
        k += n;
    }
    return out.toOwnedSlice(a);
}

test "parse: a version 2 map with its source, runs and anchors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const m = (try parse(a, "# source Post.md\n# a comment\n1 8 1 1 5\na 2 1 3 4\n2 10 3 9 2\n")).?;
    try std.testing.expectEqualStrings("Post.md", m.source.?);
    try std.testing.expectEqual(@as(usize, 2), m.runs.len);
    try std.testing.expectEqual(@as(usize, 1), m.anchors.len);
    // A run: the same offset in the source.
    try std.testing.expectEqual(Pos{ .line = 1, .col = 3, .end = 6 }, m.resolve(1, 10).?);
    // No run on line 1 before column 8, and no anchor before it.
    try std.testing.expect(m.resolve(1, 2) == null);
    // Text the plugin wrote: the anchor before it, on the line.
    try std.testing.expectEqual(Pos{ .line = 3, .col = 4, .end = 5 }, m.resolve(2, 5).?);
    // A run wins over an anchor.
    try std.testing.expectEqual(@as(u32, 10), m.resolve(2, 11).?.col);
    // An anchor on an earlier line, when the line has none.
    try std.testing.expectEqual(@as(u32, 3), m.resolve(7, 1).?.line);
    try std.testing.expect(m.run(7, 1) == null);
}

test "inverse: a source position to the output position, through a run only" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const m = (try parse(a, "# source Post.md\n1 8 1 1 5\na 2 1 3 4\n2 10 3 9 2\n")).?;
    // The second column of the first run: output 1:9, the run ends before column 13.
    try std.testing.expectEqual(Pos{ .line = 1, .col = 9, .end = 13 }, m.inverse(1, 2).?);
    try std.testing.expectEqual(Pos{ .line = 2, .col = 11, .end = 12 }, m.inverse(3, 10).?);
    // Past the run, on another source line, and in text that only an anchor covers: nothing.
    try std.testing.expect(m.inverse(1, 6) == null);
    try std.testing.expect(m.inverse(2, 1) == null);
    try std.testing.expect(m.inverse(3, 4) == null);
    // It undoes `run`.
    const p = m.run(2, 11).?;
    try std.testing.expectEqual(@as(u32, 11), m.inverse(p.line, p.col).?.col);
}

test "parse: a version 1 map (no source line) still reads" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const m = (try parse(a, "# boink line map: Arms.boink -> Arms.roc (generated line col, source line col, length)\n10 1 2 1 61\n12 1 4 1 84\n")).?;
    try std.testing.expect(m.source == null);
    try std.testing.expectEqual(@as(usize, 2), m.runs.len);
    try std.testing.expectEqual(Pos{ .line = 4, .col = 11, .end = 85 }, m.resolve(12, 11).?);
    try std.testing.expect(m.anchors.len == 0);
}

test "parse: a bad line gives null" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expect(try parse(a, "1 2 3 4\n") == null);
    try std.testing.expect(try parse(a, "a 1 2 3 4 5\n") == null);
    try std.testing.expect(try parse(a, "1 2 x 4 5\n") == null);
}

test "through: a run of boink's map told in the plugin's source" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Post.boink line 1 is `<main>` (written, anchor at Post.md 1:1) then `Hello {x}`
    // copied from Post.md 1:1; line 2 has `&#123;` (written for `{` at Post.md 2:3) between
    // two copied runs.
    const up = (try parse(a, "# source Post.md\na 1 1 1 1\n1 7 1 1 9\n2 1 2 1 2\na 2 3 2 3\n2 9 2 4 3\n")).?;
    // `{x}` of Post.boink 1:13: one piece at Post.md 1:7.
    try std.testing.expectEqualSlices(Run, &.{.{ .out_line = 5, .out_col = 4, .src_line = 1, .src_col = 7, .len = 3 }}, try through(a, up, .{ .out_line = 5, .out_col = 4, .src_line = 1, .src_col = 13, .len = 3 }));
    // All of Post.boink line 2 (11 bytes): copied, written (from the anchor), copied.
    try std.testing.expectEqualSlices(Run, &.{
        .{ .out_line = 9, .out_col = 2, .src_line = 2, .src_col = 1, .len = 2 },
        .{ .out_line = 9, .out_col = 4, .src_line = 2, .src_col = 3, .len = 6 },
        .{ .out_line = 9, .out_col = 10, .src_line = 2, .src_col = 4, .len = 3 },
    }, try through(a, up, .{ .out_line = 9, .out_col = 2, .src_line = 2, .src_col = 1, .len = 11 }));
    // No run and no anchor: nothing.
    const bare = (try parse(a, "1 5 1 1 2\n")).?;
    try std.testing.expectEqual(@as(usize, 0), (try through(a, bare, .{ .out_line = 1, .out_col = 1, .src_line = 1, .src_col = 1, .len = 4 })).len);
}

test "notes: a note line is written, read, and found by position" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const line = try noteLine(a, .{ .l1 = 12, .c1 = 5, .l2 = 12, .c2 = 30, .title = "VIEW KEY", .hint = "give\ta `key=`" });
    try std.testing.expectEqualStrings("n 12 5 12 30 VIEW KEY\tgive a `key=`\n", line);
    const m = (try parse(a, try std.fmt.allocPrint(a, "# source A.boink\n1 1 1 1 3\n{s}n 20 1 22 4 Outer\tO\nn 21 2 21 9 Inner\tI\n", .{line}))).?;
    try std.testing.expectEqual(@as(usize, 3), m.notes.len);
    try std.testing.expectEqual(@as(usize, 1), m.runs.len);
    // The range holds its first byte, not its end.
    try std.testing.expectEqualStrings("VIEW KEY", m.noteAt(12, 5).?.title);
    try std.testing.expectEqualStrings("VIEW KEY", m.noteAt(12, 29).?.title);
    try std.testing.expect(m.noteAt(12, 30) == null);
    try std.testing.expect(m.noteAt(12, 4) == null);
    // A range over lines; the nested note that starts last wins.
    try std.testing.expectEqualStrings("Outer", m.noteAt(21, 1).?.title);
    try std.testing.expectEqualStrings("Inner", m.noteAt(21, 8).?.title);
    try std.testing.expectEqualStrings("Outer", m.noteAt(21, 9).?.title);
    try std.testing.expectEqualStrings("Outer", m.noteAt(22, 3).?.title);
    try std.testing.expect(m.noteAt(22, 4) == null);
    // A bad note line gives null.
    try std.testing.expect(try parse(a, "n 1 2 3 x T\tH\n") == null);
    try std.testing.expect(try parse(a, "n 1 2 3 4 no tab\n") == null);
}

test "marks: wrap, strip, and the shifted columns" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mk: Marks = .{};
    const w = try mk.wrap(a, "T", "H", "key");
    const text = try std.fmt.allocPrint(a, "a\n\tx = ({s}, 1)\n", .{w});
    const s = try mk.strip(a, text);
    try std.testing.expectEqualStrings("a\n\tx = (key, 1)\n", s.text);
    try std.testing.expectEqual(@as(usize, 1), s.notes.len);
    // `key` is at columns 7 to 9 of line 2: the range ends at column 10.
    try std.testing.expectEqual(Note{ .l1 = 2, .c1 = 7, .l2 = 2, .c2 = 10, .title = "T", .hint = "H" }, s.notes[0]);
    // A column after the marks moves back by their length.
    try std.testing.expectEqual(@as(u32, 10), s.shift(2, @intCast(7 + w.len)));
    try std.testing.expectEqual(@as(u32, 3), s.shift(2, 3));
    try std.testing.expectEqual(@as(u32, 5), s.shift(1, 5));
    // Text with no mark is not copied.
    var none: Marks = .{};
    try std.testing.expectEqualStrings("abc", (try none.strip(a, "abc")).text);
}
