//! Messages in the format of the Roc compiler (docs/SHPC_DESIGN.md 7):
//! a title, `Foo.shp:line:col`, the line, a caret, a sentence.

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

pub const Diag = struct {
    gpa: std.mem.Allocator,
    file: []const u8, // display name, e.g. TodoMvc.shp
    src: []const u8,
    out: std.ArrayList(u8) = .empty,
    errors: u32 = 0,
    warnings: u32 = 0,
    open_hint: u32 = 0, // offset of the innermost open tag or block, for "unclosed" messages

    pub fn loc(d: *const Diag, pos: usize) Loc {
        return .{ .file = d.file, .lc = lineCol(d.src, pos) };
    }

    fn write(d: *Diag, kind: []const u8, pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        const lc = lineCol(d.src, pos);
        try d.out.print(d.gpa, "── {s} {s} ── {s}:{d}:{d}\n\n", .{ kind, title, d.file, lc.line, lc.col });
        var ls = pos;
        while (ls > 0 and d.src[ls - 1] != '\n') ls -= 1;
        const le = std.mem.indexOfScalarPos(u8, d.src, ls, '\n') orelse d.src.len;
        try d.out.print(d.gpa, "{d} | {s}\n", .{ lc.line, d.src[ls..le] });
        var pad: usize = std.fmt.count("{d} | ", .{lc.line});
        try d.out.appendNTimes(d.gpa, ' ', pad);
        pad = 0;
        for (d.src[ls..pos]) |c| try d.out.append(d.gpa, if (c == '\t') '\t' else ' ');
        try d.out.appendSlice(d.gpa, "^\n\n");
        try d.out.print(d.gpa, fmt, args);
        try d.out.appendSlice(d.gpa, "\n\n");
    }

    pub fn report(d: *Diag, pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) error{ Reported, OutOfMemory } {
        d.errors += 1;
        try d.write("●", pos, title, fmt, args);
        return error.Reported;
    }

    pub fn warn(d: *Diag, pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        d.warnings += 1;
        try d.write("○", pos, title, fmt, args);
    }
};
