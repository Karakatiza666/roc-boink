//! The rules of the engine that `packages/core` has too, against the tables that hold both. In
//! hostlib/, as the engine is a module of its own in the native hosts and embeds no file above it.

const std = @import("std");
const tt = std.testing;

/// The rows of a table: its lines, with the fields percent-decoded into `buf`.
const Rows = struct {
    lines: std.mem.TokenIterator(u8, .scalar),
    buf: [3][512]u8 = undefined,
    line: []const u8 = "",

    fn of(table: []const u8) Rows {
        return .{ .lines = std.mem.tokenizeScalar(u8, table, '\n') };
    }

    fn next(r: *Rows) ?[3][]const u8 {
        while (r.lines.next()) |line| {
            if (line[0] == '#') continue;
            r.line = line;
            var out: [3][]const u8 = undefined;
            var f = std.mem.splitScalar(u8, line, ' ');
            for (&out, &r.buf) |*o, *b| o.* = std.Uri.percentDecodeBackwards(b, f.next() orelse "");
            return out;
        }
        return null;
    }
};

test "style.keeps: the table" {
    const style = @import("engine/style.zig");
    var rows = Rows.of(@embedFile("test/styles.txt"));
    var n: usize = 0;
    while (rows.next()) |r| {
        const want = std.mem.eql(u8, r[0], "keep");
        tt.expectEqual(want, style.keeps(r[1], r[2])) catch |e| {
            std.debug.print("line: {s}\n", .{rows.line});
            return e;
        };
        n += 1;
    }
    try tt.expect(n > 300);
}

test "style.keeps: what a kept value opens it closes, and nothing follows it in its declaration" {
    const style = @import("engine/style.zig");
    var rows = Rows.of(@embedFile("test/styles.txt"));
    var buf: [1200]u8 = undefined;
    while (rows.next()) |r| {
        // The deepest rows (32 brackets) have no room for one more.
        if (!std.mem.eql(u8, r[0], "keep") or r[2].len == 64) continue;
        try tt.expect(!style.keeps(r[1], try std.fmt.bufPrint(&buf, "{s}; x: y", .{r[2]})));
        tt.expect(style.keeps(r[1], try std.fmt.bufPrint(&buf, "{s} ({s})", .{ r[2], r[2] }))) catch |e| {
            std.debug.print("line: {s}\n", .{rows.line});
            return e;
        };
    }
}

test "names: the table" {
    const names = @import("engine/names.zig");
    var rows = Rows.of(@embedFile("test/names.txt"));
    var n: usize = 0;
    while (rows.next()) |r| {
        const want = std.mem.eql(u8, r[0], "keep");
        const got = if (std.mem.eql(u8, r[1], "tag")) names.isTag(r[2]) else names.isName(r[2]);
        tt.expectEqual(want, got) catch |e| {
            std.debug.print("line: {s}\n", .{rows.line});
            return e;
        };
        n += 1;
    }
    try tt.expect(n > 190);
}
