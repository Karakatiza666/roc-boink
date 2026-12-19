//! The freeze check of `packages/mobile/boink_mobile.h` (experiments/skip-cross-compile PLAN.md
//! P1): the header as translate-c reads it (module `c`, with `boink_engine.h` beside it) against
//! `tests/mobile/wire-v1.json` (`wire`). Each `BOINK_MOBILE_<GROUP>_<NAME>` string is a word of
//! the JSON group GROUP, and each word of a group has its constant. The hashes are in
//! `tests/mobile/parity.py freeze`.
const std = @import("std");
const tt = std.testing;
const c = @import("c");
const WIRE = @embedFile("wire");

const prefix = "BOINK_MOBILE_";

fn isStr(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => |p| switch (@typeInfo(p.child)) {
            .array => |a| a.child == u8,
            else => false,
        },
        else => false,
    };
}

/// `BOINK_MOBILE_TAG_TEXT_FIELD`: its name is its value in capitals with `_` for `-` and no `:`.
fn nameOf(buf: []u8, value: []const u8) []const u8 {
    var n: usize = 0;
    for (value) |ch| {
        if (ch == ':') continue;
        buf[n] = if (ch == '-') '_' else std.ascii.toUpper(ch);
        n += 1;
    }
    return buf[0..n];
}

test "boink_mobile.h: each string constant is a word of its group in wire-v1.json, and each word has its constant" {
    @setEvalBranchQuota(100_000);
    const a = tt.allocator;
    const parsed = try std.json.parseFromSlice(std.json.Value, a, WIRE, .{});
    defer parsed.deinit();
    const groups = parsed.value.object.get("groups").?.object;
    var seen: std.StringHashMapUnmanaged(std.ArrayList([]const u8)) = .empty;
    defer {
        var it = seen.valueIterator();
        while (it.next()) |l| l.deinit(a);
        seen.deinit(a);
    }
    inline for (@typeInfo(c).@"struct".decl_names) |name| {
        if (comptime std.mem.startsWith(u8, name, prefix) and !std.mem.eql(u8, name, "BOINK_MOBILE_H") and isStr(@TypeOf(@field(c, name)))) {
            const rest = name[prefix.len..];
            const cut = comptime std.mem.indexOfScalar(u8, rest, '_') orelse @compileError(name ++ ": not BOINK_MOBILE_<GROUP>_<NAME>");
            const group = rest[0..cut];
            const value: []const u8 = @field(c, name);
            const words = (groups.get(group) orelse {
                std.debug.print("{s}: no group {s} in wire-v1.json\n", .{ name, group });
                return error.NoGroup;
            }).array.items;
            var found = false;
            for (words) |w| found = found or std.mem.eql(u8, w.string, value);
            if (!found) {
                std.debug.print("{s} = \"{s}\" is not a word of group {s}\n", .{ name, value, group });
                return error.NotInGroup;
            }
            // Names follow the value where the value is a word (not SEP, CORPUS, LENGTH prefixes).
            if (comptime !std.mem.eql(u8, group, "SEP") and !std.mem.eql(u8, group, "CORPUS")) {
                var buf: [64]u8 = undefined;
                try tt.expectEqualStrings(rest[cut + 1 ..], nameOf(&buf, value));
            }
            const gop = try seen.getOrPut(a, group);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            try gop.value_ptr.append(a, value);
        }
    }
    var it = groups.iterator();
    while (it.next()) |g| {
        const have = if (seen.get(g.key_ptr.*)) |l| l.items else &.{};
        try tt.expectEqual(g.value_ptr.array.items.len, have.len);
        for (g.value_ptr.array.items, have) |w, h| try tt.expectEqualStrings(w.string, h);
    }
}

test "boink_mobile.h: version, record size, palette and motion defaults are wire-v1.json's" {
    const a = tt.allocator;
    const parsed = try std.json.parseFromSlice(std.json.Value, a, WIRE, .{});
    defer parsed.deinit();
    const v = parsed.value.object;
    try tt.expectEqual(v.get("version").?.integer, c.BOINK_MOBILE_WIRE_VERSION);
    try tt.expectEqual(@as(usize, c.BOINK_MOBILE_RECORD_SIZE), @sizeOf(c.boink_op));
    try tt.expectEqual(@as(usize, c.BOINK_MOBILE_RECORD_ALIGN), @alignOf(c.boink_op));
    const anim = v.get("anim").?.object;
    try tt.expectEqual(anim.get("duration_ms").?.integer, c.BOINK_MOBILE_ANIM_DURATION_MS);
    try tt.expectEqual(anim.get("delay_ms").?.integer, c.BOINK_MOBILE_ANIM_DELAY_MS);
    try tt.expectEqual(anim.get("pose_duration_ms").?.integer, c.BOINK_MOBILE_ANIM_POSE_DURATION_MS);
    try tt.expectEqual(anim.get("max_text").?.integer, c.BOINK_MOBILE_ANIM_MAX_TEXT);
    try tt.expectEqual(anim.get("max_frames").?.integer, c.BOINK_MOBILE_ANIM_MAX_FRAMES);
    try tt.expectEqual(anim.get("max_ms").?.integer, c.BOINK_MOBILE_ANIM_MAX_MS);
    try tt.expectEqual(anim.get("max_plays").?.integer, c.BOINK_MOBILE_ANIM_MAX_PLAYS);
    try tt.expectEqual(anim.get("max_stagger").?.integer, c.BOINK_MOBILE_ANIM_MAX_STAGGER);
    const pal = [_]struct { []const u8, u32, u32 }{
        .{ "primary", c.BOINK_MOBILE_PALETTE_PRIMARY_LIGHT, c.BOINK_MOBILE_PALETTE_PRIMARY_DARK },
        .{ "on-primary", c.BOINK_MOBILE_PALETTE_ON_PRIMARY_LIGHT, c.BOINK_MOBILE_PALETTE_ON_PRIMARY_DARK },
        .{ "surface", c.BOINK_MOBILE_PALETTE_SURFACE_LIGHT, c.BOINK_MOBILE_PALETTE_SURFACE_DARK },
        .{ "on-surface", c.BOINK_MOBILE_PALETTE_ON_SURFACE_LIGHT, c.BOINK_MOBILE_PALETTE_ON_SURFACE_DARK },
        .{ "secondary", c.BOINK_MOBILE_PALETTE_SECONDARY_LIGHT, c.BOINK_MOBILE_PALETTE_SECONDARY_DARK },
        .{ "error", c.BOINK_MOBILE_PALETTE_ERROR_LIGHT, c.BOINK_MOBILE_PALETTE_ERROR_DARK },
        .{ "outline", c.BOINK_MOBILE_PALETTE_OUTLINE_LIGHT, c.BOINK_MOBILE_PALETTE_OUTLINE_DARK },
    };
    const rows = v.get("palette").?.array.items;
    try tt.expectEqual(pal.len, rows.len);
    for (pal, rows) |p, r| {
        try tt.expectEqualStrings(p[0], r.object.get("token").?.string);
        var buf: [7]u8 = undefined;
        try tt.expectEqualStrings(try std.fmt.bufPrint(&buf, "#{x:0>6}", .{p[1]}), r.object.get("light").?.string);
        try tt.expectEqualStrings(try std.fmt.bufPrint(&buf, "#{x:0>6}", .{p[2]}), r.object.get("dark").?.string);
    }
}
