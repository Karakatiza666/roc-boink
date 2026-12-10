//! Source maps, version 2 (docs/TEMPLATES_DESIGN.md 5.9).
//!
//! A map gives, for positions of an output text, the positions of its source file:
//!
//!   # source Foo.boink              the source file (a name in the directory of the output)
//!   # any other comment             ignored
//!   12 3 4 5 6                      a run: output line col, source line col, length
//!   a 12 20 4 9                     an anchor: output line col, source line col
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

pub const Map = struct {
    /// The `# source` name; null in a version 1 map.
    source: ?[]const u8 = null,
    runs: []const Run = &.{},
    anchors: []const Anchor = &.{},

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
    return m;
}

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
