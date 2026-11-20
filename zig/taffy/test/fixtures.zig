//! Runs Taffy's XML conformance fixtures (generated into test/generated/ by gen_fixtures.py)
//! the way Taffy's tests/xml.rs does: an owned tree, the Ahem text measure function of
//! tests/common, `compute_layout_with_measure`, then location/size (and scroll size, when the
//! fixture records it) compared with a 0.1 tolerance.

const std = @import("std");
const taffy = @import("taffy");
const Fixture = @import("fixture.zig").Fixture;
const Size = taffy.Size;
const AvailableSpace = taffy.AvailableSpace;

/// Pass counts this port reaches; a suite fails when it passes fewer.
const expected = .{
    .block = 1124,
    .flex = 2760,
    .blockflex = 52,
    .leaf = 60,
    .contain = 32,
    .float = 192,
    .grid = 2368,
    .gridflex = 44,
    .blockgrid = 56,
};

const Text = struct {
    segments: []const u16,
    vertical: bool,

    fn measure(self: *const Text, known: Size(?f32), avail: Size(AvailableSpace)) Size(f32) {
        const h_width: f32 = 10;
        const h_height: f32 = 10;
        var min_line: usize = 0;
        var max_line: usize = 0;
        for (self.segments) |s| {
            min_line = @max(min_line, s);
            max_line += s;
        }
        const inline_known = if (self.vertical) known.height else known.width;
        const block_known = if (self.vertical) known.width else known.height;
        const inline_avail = if (self.vertical) avail.height else avail.width;
        const min_f: f32 = @floatFromInt(min_line);
        const max_f: f32 = @floatFromInt(max_line);
        const inline_size = @max(inline_known orelse switch (inline_avail) {
            .min_content => min_f * h_width,
            .max_content => max_f * h_width,
            .definite => |d| @min(d, max_f * h_width),
        }, min_f * h_width);
        const block_size = block_known orelse blk: {
            const inline_line_length: usize = @intFromFloat(@floor(inline_size / h_width));
            var line_count: usize = 1;
            var current: usize = 0;
            for (self.segments) |s| {
                if (current + s > inline_line_length) {
                    if (current > 0) line_count += 1;
                    current = s;
                } else current += s;
            }
            break :blk @as(f32, @floatFromInt(line_count)) * h_height;
        };
        return if (self.vertical) .{ .width = block_size, .height = inline_size } else .{ .width = inline_size, .height = block_size };
    }
};

const Inner = struct {
    ctx: ?*Text,
    pub fn measure(self: Inner, known: Size(?f32), avail: Size(AvailableSpace)) Size(f32) {
        if (known.width) |w| if (known.height) |h| return .{ .width = w, .height = h };
        const ctx = self.ctx orelse return .{ .width = known.width orelse 0, .height = known.height orelse 0 };
        const s = ctx.measure(known, avail);
        return .{ .width = known.width orelse s.width, .height = known.height orelse s.height };
    }
};

const Measure = struct {
    pub fn measure(_: Measure, inputs: taffy.LayoutInput, _: taffy.NodeId, ctx: ?*Text, st: *const taffy.Style) taffy.LayoutOutput {
        var out = taffy.computeLeafLayout(inputs, st, .none, Inner{ .ctx = ctx });
        if (ctx != null and !ctx.?.vertical) {
            const padding = taffy.style.resolveRectOrZero(st.padding, inputs.parent_size.width, .none);
            const border = taffy.style.resolveRectOrZero(st.border, inputs.parent_size.width, .none);
            const first = padding.top + border.top + 8;
            const last = out.size.height - padding.bottom - border.bottom - 2;
            out.baselines = .{ .first = first, .last = @max(last, first) };
        }
        return out;
    }
};

fn close(a: f32, b: f32) bool {
    return @abs(a - b) < 0.1;
}

/// Tokens of an expected track list; `tok*N` (run-length encoding by the generator) repeats.
const ExpectTokens = struct {
    it: std.mem.TokenIterator(u8, .scalar),
    tok: []const u8 = "",
    left: usize = 0,

    fn next(self: *ExpectTokens) ?[]const u8 {
        if (self.left == 0) {
            const t = self.it.next() orelse return null;
            self.tok = t;
            self.left = 1;
            if (std.mem.lastIndexOfScalar(u8, t, '*')) |star| {
                self.tok = t[0..star];
                self.left = std.fmt.parseInt(usize, t[star + 1 ..], 10) catch 1;
            }
        }
        self.left -= 1;
        return self.tok;
    }
};

/// Compares two track lists: `[names]` groups exactly, `Npx` sizes within the tolerance.
fn trackListsMatch(actual: []const u8, expect: []const u8) bool {
    var a = std.mem.tokenizeScalar(u8, actual, ' ');
    var e: ExpectTokens = .{ .it = std.mem.tokenizeScalar(u8, expect, ' ') };
    while (true) {
        const ta = a.next();
        const te = e.next();
        if (ta == null or te == null) return ta == null and te == null;
        if (std.mem.endsWith(u8, ta.?, "px") and std.mem.endsWith(u8, te.?, "px")) {
            const va = std.fmt.parseFloat(f32, ta.?[0 .. ta.?.len - 2]) catch return false;
            const ve = std.fmt.parseFloat(f32, te.?[0 .. te.?.len - 2]) catch return false;
            if (!close(va, ve)) return false;
        } else if (!std.mem.eql(u8, ta.?, te.?)) return false;
    }
}

fn checkTracks(gpa: std.mem.Allocator, info: *const taffy.grid.DetailedGridInfo, n: anytype) !bool {
    if (n.rows) |want| {
        const got = try info.gridTemplateRows(gpa, 1);
        defer gpa.free(got);
        if (!trackListsMatch(got, want)) {
            if (@import("options").verbose) std.debug.print("  rows: got '{s}' want '{s}'\n", .{ got, want });
            return false;
        }
    }
    if (n.columns) |want| {
        const got = try info.gridTemplateColumns(gpa, 1);
        defer gpa.free(got);
        if (!trackListsMatch(got, want)) {
            if (@import("options").verbose) std.debug.print("  columns: got '{s}' want '{s}'\n", .{ got, want });
            return false;
        }
    }
    return true;
}

/// Lays the fixture out; returns the index of the first mismatching node, or null.
fn runFixture(gpa: std.mem.Allocator, f: *const Fixture) !?usize {
    var tree = taffy.TaffyTree(Text).init(gpa);
    defer tree.deinit();
    if (!f.rounding) tree.disableRounding();
    const ids = try gpa.alloc(taffy.NodeId, f.nodes.len);
    defer gpa.free(ids);
    for (f.nodes, 0..) |n, i| {
        ids[i] = if (n.text) |segs|
            try tree.newLeafWithContext(n.style, .{ .segments = segs, .vertical = n.vertical })
        else
            try tree.newLeaf(n.style);
        if (n.parent) |p| try tree.addChild(ids[p], ids[i]);
    }
    try tree.computeLayoutWithMeasure(ids[0], f.viewport, Measure{});
    for (f.nodes, 0..) |n, i| {
        const l = tree.layout(ids[i]);
        const e = n.expect;
        if (!close(l.location.x, e[0]) or !close(l.location.y, e[1]) or !close(l.size.width, e[2]) or !close(l.size.height, e[3])) return i;
        if (n.scroll) |s| {
            if (!close(l.scrollWidth(), s[0]) or !close(l.scrollHeight(), s[1])) return i;
        }
        if (n.style.display == .grid) {
            if (tree.detailedGridInfo(ids[i])) |info| {
                if (!try checkTracks(gpa, info, n)) return i;
            }
        }
    }
    return null;
}

fn runSuite(comptime name: []const u8, suite: type) !void {
    const gpa = std.testing.allocator;
    var passed: usize = 0;
    var failed: usize = 0;
    const verbose = @import("options").verbose;
    for (suite.fixtures) |*f| {
        if (try runFixture(gpa, f)) |bad| {
            failed += 1;
            if (verbose) std.debug.print("FAIL {s}/{s} (node {d})\n", .{ name, f.name, bad });
        } else passed += 1;
    }
    std.debug.print("{s}: {d}/{d} passed, {d} failed, {d} skipped\n", .{ name, passed, suite.fixtures.len, failed, suite.skipped.len });
    const want: usize = @field(expected, name);
    if (passed < want) {
        std.debug.print("{s}: expected at least {d} passes\n", .{ name, want });
        return error.FixtureRegression;
    }
}

test "fixtures: block" {
    try runSuite("block", @import("generated/block.zig"));
}
test "fixtures: flex" {
    try runSuite("flex", @import("generated/flex.zig"));
}
test "fixtures: blockflex" {
    try runSuite("blockflex", @import("generated/blockflex.zig"));
}
test "fixtures: leaf" {
    try runSuite("leaf", @import("generated/leaf.zig"));
}
test "fixtures: contain" {
    try runSuite("contain", @import("generated/contain.zig"));
}
test "fixtures: float" {
    try runSuite("float", @import("generated/float.zig"));
}
test "fixtures: grid" {
    try runSuite("grid", @import("generated/grid.zig"));
}
test "fixtures: gridflex" {
    try runSuite("gridflex", @import("generated/gridflex.zig"));
}
test "fixtures: blockgrid" {
    try runSuite("blockgrid", @import("generated/blockgrid.zig"));
}
