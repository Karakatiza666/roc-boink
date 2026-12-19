//! The tests of the animation specs (`zig build anim-test`): the vectors of
//! `tests/mobile/anim/vectors.json`, the limits, random texts, no memory.
const std = @import("std");
const tt = std.testing;
const spec = @import("spec.zig");

fn number(v: std.json.Value) f64 {
    return switch (v) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        else => unreachable,
    };
}

fn flag(o: std.json.ObjectMap, name: []const u8) bool {
    return if (o.get(name)) |v| v.bool else false;
}

/// Why `vector` is wrong, or null.
fn check(gpa: std.mem.Allocator, o: std.json.ObjectMap) !?[]const u8 {
    const ios = if (o.get("os")) |os| std.mem.eql(u8, os.string, "ios") else false;
    const s = switch (try spec.parse(o.get("spec").?.string, .{ .os = if (ios) .ios else .android }, gpa)) {
        .ok => |s| s,
        .none => return if (o.get("none") == null) "it has no part for this OS" else null,
        .bad => |why| return if (o.get("bad") == null or !std.mem.eql(u8, o.get("bad").?.string, why.text())) why.text() else null,
    };
    defer gpa.free(s.frames);
    const rows = o.get("at") orelse return "it plays";
    if (s.always != flag(o, "always") or s.global != flag(o, "global") or (s.kind == .state) != flag(o, "state")) return "the flags";
    if (s.stagger_ms != if (o.get("stagger")) |x| number(x) else 0) return "the stagger";
    const out = std.mem.eql(u8, o.get("side").?.string, "out");
    for (rows.array.items) |row| {
        const ms = number(row.array.items[0]);
        for (spec.valuesAt(&s, out, ms), row.array.items[1].array.items, 0..) |got, w, k| {
            const want = number(w);
            if (@abs(got - want) <= 2e-5 * @max(1, @abs(want))) continue;
            std.debug.print("at {d} ms field {d} is {d}, not {d}: ", .{ ms, k, got, want });
            return "a value";
        }
    }
    return null;
}

test "vectors: each spec, time and side gives its 8 values, or its reason" {
    const parsed = try std.json.parseFromSlice([]const std.json.Value, tt.allocator, @embedFile("vectors"), .{});
    defer parsed.deinit();
    var wrong: usize = 0;
    for (parsed.value) |v| if (try check(tt.allocator, v.object)) |why| {
        std.debug.print("vector \"{s}\": {s}\n", .{ v.object.get("name").?.string, why });
        wrong += 1;
    };
    try tt.expectEqual(@as(usize, 0), wrong);
    try tt.expect(parsed.value.len > 70);
}

test "limits: 64 frames, 64 KB, the largest numbers; the macOS rules have none of them" {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(tt.allocator);
    try text.appendSlice(tt.allocator, "keyframes frames=");
    for (0..64) |_| try text.appendSlice(tt.allocator, "0%25{}");
    const s = (try spec.parse(text.items, .{}, tt.allocator)).ok;
    try tt.expectEqual(@as(usize, 64), s.frames.len);
    tt.allocator.free(s.frames);
    try text.appendSlice(tt.allocator, "0%25{}");
    try tt.expectEqual(spec.Reason.too_many_frames, (try spec.parse(text.items, .{}, tt.allocator)).bad);
    tt.allocator.free((try spec.parse(text.items, .macos, tt.allocator)).ok.frames);

    text.clearRetainingCapacity();
    try text.appendSlice(tt.allocator, "keyframes frames=0%25{opacity:0}");
    try text.appendNTimes(tt.allocator, ' ', 64 * 1024 - text.items.len);
    tt.allocator.free((try spec.parse(text.items, .{}, tt.allocator)).ok.frames);
    try text.append(tt.allocator, ' ');
    try tt.expectEqual(spec.Reason.too_long, (try spec.parse(text.items, .{}, tt.allocator)).bad);

    // A mac spec with the mobile words: `stagger` is a field it does not know, the kinds are wrong.
    tt.allocator.free((try spec.parse("keyframes stagger=x frames=0%25{}", .macos, tt.allocator)).ok.frames);
    try tt.expectEqual(spec.Reason.unknown_kind, (try spec.parse("state frames=100%25{}", .macos, tt.allocator)).bad);
}

const TEXTS = [_][]const u8{
    "keyframes duration=400 delay=0 easing=linear stagger=40 frames=0%25{opacity:0} always global",
    "keyframes delay=50 easing=spring(1,100,10) frames=0%25{transform:translate(0,100)}",
    "keyframes easing=spring(1000000000,0.000000001,1000000000) frames=0%25{opacity:1000000000;transform:scale(1000000000,-1000000000)%20translate(1000000000,0)}100%25{opacity:-5}",
    "keyframes easing=cubic-bezier(1,-1000000000,0,1000000000) duration=1 frames=0%25{transform:rotate(7)}",
    "keyframes easing=cubic-bezier(0.33,1,0.68,1) frames=20%25{transform:shift(1,1)}20%25{}80%25{opacity:0.5}",
    "state duration=300 delay=5 easing=linear frames=100%25{transform:translate(3,4)}",
    "os android=keyframes%20frames=0%2525{opacity:0}%20global ios=x",
};

fn finite(text: []const u8) !void {
    const s = switch (try spec.parse(text, .{}, tt.allocator)) {
        .ok => |s| s,
        else => return,
    };
    defer tt.allocator.free(s.frames);
    for ([_]f64{ -1e300, 0, 0.5, 51, 399, 1e300, std.math.nan(f64) }) |ms| for ([_]bool{ false, true }) |out| {
        for (spec.valuesAt(&s, out, ms)) |x| try tt.expect(std.math.isFinite(x));
    };
}

test "random texts: no stop, finite values, no leak" {
    var prng = std.Random.DefaultPrng.init(1);
    const r = prng.random();
    const glue = [_][]const u8{ "%25", "{", "}", "(", ")", ",", " ", "=", "%", "0", "-", "1e9", "nan", "inf", ":", ";", "spring(1,1,1)", "frames=", "os ", "state ", "android=", "\x00", "\xff", "%20", "cubic-bezier(" };
    for (TEXTS) |t| try finite(t);
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(tt.allocator);
    for (0..20_000) |_| {
        text.clearRetainingCapacity();
        try text.appendSlice(tt.allocator, TEXTS[r.uintLessThan(usize, TEXTS.len)]);
        for (0..1 + r.uintLessThan(usize, 4)) |_| {
            const p = r.uintAtMost(usize, text.items.len);
            try text.replaceRange(tt.allocator, p, r.uintAtMost(usize, @min(4, text.items.len - p)), glue[r.uintLessThan(usize, glue.len)]);
        }
        try finite(text.items);
        switch (try spec.parse(text.items, .macos, tt.allocator)) {
            .ok => |s| tt.allocator.free(s.frames),
            else => {},
        }
    }
}

fn parseOnce(gpa: std.mem.Allocator, text: []const u8) !void {
    switch (try spec.parse(text, .{}, gpa)) {
        .ok => |s| gpa.free(s.frames),
        else => {},
    }
}

test "no memory at any allocation: an error, no leak" {
    for (TEXTS) |t| try tt.checkAllAllocationFailures(tt.allocator, parseOnce, .{t});
}

test {
    _ = spec.curve;
}
