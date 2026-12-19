//! The tests of the animation specs (`zig build anim-test`): the vectors of
//! `tests/mobile/anim/vectors.json`, the limits, random texts, no memory.
const std = @import("std");
const tt = std.testing;
const spec = @import("spec.zig");
const c = @import("c.zig");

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

fn easing(a: []const std.json.Value) spec.Timing {
    const kind = a[0].string;
    if (std.mem.eql(u8, kind, "linear")) return .linear;
    if (std.mem.eql(u8, kind, "bezier")) return .{ .bezier = .{ number(a[1]), number(a[2]), number(a[3]), number(a[4]) } };
    return .{ .spring = .{ number(a[1]), number(a[2]), number(a[3]) } };
}

/// Why a track vector is wrong, or null.
fn checkTrack(gpa: std.mem.Allocator, o: std.json.ObjectMap, t: std.json.ObjectMap) !?[]const u8 {
    var plays: std.ArrayList(spec.TrackPlay) = .empty;
    defer plays.deinit(gpa);
    for (t.get("plays").?.array.items) |p| {
        const q = p.object;
        try plays.append(gpa, .{ .begin_ms = number(q.get("begin").?), .delay_ms = number(q.get("delay").?), .delta = number(q.get("delta").?), .timing = easing(q.get("easing").?.array.items), .duration_ms = number(q.get("duration").?) });
    }
    for (o.get("at").?.array.items) |row| {
        const ms = number(row.array.items[0]);
        const want = number(row.array.items[1]);
        const got = spec.trackAt(number(t.get("base").?), plays.items, ms);
        if (@abs(got - want) <= 2e-5 * @max(1, @abs(want))) continue;
        std.debug.print("at {d} ms the track is {d}, not {d}: ", .{ ms, got, want });
        return "a track value";
    }
    return null;
}

/// Why the float list of the C entry is not the one of the vector, or null.
fn checkFloats(o: std.json.ObjectMap, os: u32) ?[]const u8 {
    var out: [c.MAX_FLOATS]f32 = undefined;
    const want = o.get("floats").?.array.items;
    const n = c.parse(o.get("spec").?.string, os, &out);
    if (n != @as(i32, @intCast(want.len))) return "the count of floats";
    for (want, out[0..want.len]) |w, got| {
        if (@abs(got - number(w)) > 1e-6 * @max(1, @abs(number(w)))) return "a float";
    }
    // The same list when the buffer is as long as the list, and nothing past it.
    var tight: [c.MAX_FLOATS + 1]f32 = @splat(-7);
    if (c.parse(o.get("spec").?.string, os, tight[0..want.len]) != n or tight[want.len] != -7) return "the exact buffer";
    if (want.len > 1 and c.parse(o.get("spec").?.string, os, tight[0 .. want.len - 1]) != -(@as(i32, @backingInt(spec.Reason.no_room)) + 1)) return "a short buffer";
    return null;
}

/// Why `vector` is wrong, or null.
fn check(gpa: std.mem.Allocator, o: std.json.ObjectMap) !?[]const u8 {
    if (o.get("track")) |t| return checkTrack(gpa, o, t.object);
    const ios = if (o.get("os")) |os| std.mem.eql(u8, os.string, "ios") else false;
    const s = switch (try spec.parse(o.get("spec").?.string, .{ .os = if (ios) .ios else .android }, gpa)) {
        .ok => |s| s,
        .none => return if (o.get("none") == null or c.parse(o.get("spec").?.string, @intFromBool(ios), &.{}) != 0) "it has no part for this OS" else null,
        .bad => |why| {
            if (o.get("bad") == null or !std.mem.eql(u8, o.get("bad").?.string, why.text())) return why.text();
            // The C entry gives the same reason, and the same text.
            var out: [1]f32 = undefined;
            const code = c.parse(o.get("spec").?.string, @intFromBool(ios), &out);
            if (code != -(@as(i32, @backingInt(why)) + 1) or !std.mem.eql(u8, std.mem.span(c.boink_anim_reason(code)), why.text())) return "the code of the C entry";
            return null;
        },
    };
    defer gpa.free(s.frames);
    const rows = o.get("at") orelse return "it plays";
    if (s.always != flag(o, "always") or s.global != flag(o, "global") or (s.kind == .pose) != flag(o, "pose")) return "the flags";
    if (s.stagger_ms != if (o.get("stagger")) |x| number(x) else 0) return "the stagger";
    if (checkFloats(o, @intFromBool(ios))) |why| return why;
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
    try tt.expectEqual(spec.Reason.unknown_kind, (try spec.parse("pose frames=100%25{}", .macos, tt.allocator)).bad);
}

const TEXTS = [_][]const u8{
    "keyframes duration=400 delay=0 easing=linear stagger=40 frames=0%25{opacity:0} always global",
    "keyframes delay=50 easing=spring(1,100,10) frames=0%25{transform:translate(0,100)}",
    "keyframes easing=spring(1000000000,0.000000001,1000000000) frames=0%25{opacity:1000000000;transform:scale(1000000000,-1000000000)%20translate(1000000000,0)}100%25{opacity:-5}",
    "keyframes easing=cubic-bezier(1,-1000000000,0,1000000000) duration=1 frames=0%25{transform:rotate(7)}",
    "keyframes easing=cubic-bezier(0.33,1,0.68,1) frames=20%25{transform:shift(1,1)}20%25{}80%25{opacity:0.5}",
    "pose duration=300 delay=5 easing=linear frames=100%25{transform:translate(3,4)}",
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
    const glue = [_][]const u8{ "%25", "{", "}", "(", ")", ",", " ", "=", "%", "0", "-", "1e9", "nan", "inf", ":", ";", "spring(1,1,1)", "frames=", "os ", "pose ", "repeat=", "alternate=1", "forever", "android=", "\x00", "\xff", "%20", "cubic-bezier(" };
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

/// The result of the C entry for `text`, with 8 guard floats after `cap` that must not change.
fn guarded(text: []const u8, os: u32, cap: u32) !i32 {
    var mem: [c.MAX_FLOATS + 8]f32 = @splat(-3);
    const n = c.boink_anim_parse(text.ptr, text.len, os, &mem, cap);
    for (mem[cap..][0..8]) |g| try tt.expectEqual(@as(f32, -3), g);
    if (n <= 0) for (mem[0..cap]) |g| try tt.expectEqual(@as(f32, -3), g);
    if (n > 0) {
        try tt.expect(@as(u32, @intCast(n)) <= cap);
        try tt.expectEqual(@as(usize, c.HEAD) + c.FRAME * @as(usize, @intFromFloat(mem[9])), @as(usize, @intCast(n)));
        for (mem[0..@intCast(n)]) |x| try tt.expect(std.math.isFinite(x));
    }
    return n;
}

/// A 64 KiB text of a shape that needs the most scratch memory: 64 frames, the last one long.
fn largest(gpa: std.mem.Allocator, nested: bool) ![]u8 {
    var text: std.ArrayList(u8) = .empty;
    errdefer text.deinit(gpa);
    try text.appendSlice(gpa, if (nested) "os android=keyframes%20frames=" else "keyframes frames=");
    for (0..63) |_| try text.appendSlice(gpa, if (nested) "0%2525{}" else "0%25{}");
    try text.appendSlice(gpa, if (nested) "0%2525{" else "0%25{");
    try text.appendNTimes(gpa, ';', 64 * 1024 - text.items.len - 1);
    try text.append(gpa, '}');
    return text.toOwnedSlice(gpa);
}

test "the C entry: the layout, a 64 KiB text in the scratch memory, the reasons" {
    for ([_]bool{ false, true }) |nested| {
        const text = try largest(tt.allocator, nested);
        defer tt.allocator.free(text);
        try tt.expectEqual(@as(usize, 64 * 1024), text.len);
        try tt.expectEqual(@as(i32, c.HEAD + c.FRAME * 65), try guarded(text, 0, c.MAX_FLOATS));
    }
    try tt.expectEqual(@as(i32, 0), try guarded("os ios=keyframes%20frames=0%2525{}", 0, 0));
    try tt.expectEqual(@as(i32, -(@as(i32, @backingInt(spec.Reason.bad_os)) + 1)), try guarded("keyframes frames=0%25{}", 2, c.MAX_FLOATS));
    try tt.expectEqual(@as(i32, -(@as(i32, @backingInt(spec.Reason.empty)) + 1)), try guarded("", 0, 0));
    try tt.expectEqual(@as(i32, -(@as(i32, @backingInt(spec.Reason.no_room)) + 1)), try guarded("keyframes frames=0%25{}", 0, 0));
    try tt.expectEqual(@as(i32, -(@as(i32, @backingInt(spec.Reason.bad_utf8)) + 1)), try guarded("keyframes \xff frames=0%25{}", 0, c.MAX_FLOATS));
    // A null text and a null list.
    try tt.expectEqual(@as(i32, -(@as(i32, @backingInt(spec.Reason.empty)) + 1)), c.boink_anim_parse(null, 0, 0, null, 0));
    try tt.expectEqualStrings("", std.mem.span(c.boink_anim_reason(0)));
    try tt.expectEqualStrings("an unknown reason", std.mem.span(c.boink_anim_reason(-1000)));
    try tt.expectEqualStrings("an unknown reason", std.mem.span(c.boink_anim_reason(std.math.minInt(i32))));
    try tt.expectEqualStrings("", std.mem.span(c.boink_anim_reason(5)));
}

test "the header lists every reason code with its text" {
    const header = @embedFile("header");
    for (0..std.meta.tags(spec.Reason).len) |k| {
        const why: spec.Reason = @fromBackingInt(@intCast(k));
        var line: [160]u8 = undefined;
        const want = try std.fmt.bufPrint(&line, " * {d: >4}  {s}\n", .{ -@as(i32, @intCast(k)) - 1, why.text() });
        try tt.expect(std.mem.indexOf(u8, header, want) != null);
        try tt.expectEqualStrings(why.text(), std.mem.span(c.boink_anim_reason(-@as(i32, @intCast(k)) - 1)));
    }
    try tt.expect(std.mem.indexOf(u8, header, "604 holds every spec") != null and c.MAX_FLOATS == 604);
}

test "hostile texts: a reason or a list, never a stop, never past the list" {
    const hostile = [_][]const u8{
        "",                                                     " ",                                                     "\x00",                                                      "\xff\xfe",
        "keyframes",                                            "keyframes frames",                                      "keyframes frames=%",                                        "keyframes frames=%%%%%%%%",
        "keyframes frames=%25%25%25%25",                        "keyframes frames=0%25{{{{{{{{",                         "keyframes frames=0%25}}}}",                                 "keyframes frames=0%25{opacity:}",
        "keyframes frames=0%25{:}",                             "keyframes frames=0%25{;;;;;;;;;;}",                     "keyframes frames=0%25{opacity:1;;transform:}",              "keyframes frames=0%25{transform:translate(}",
        "keyframes frames=0%25{transform:translate()}",         "keyframes frames=0%25{transform:translate(,)}",         "keyframes frames=0%25{transform:translate(1,2,3)}",         "keyframes frames=0%25{transform:scale(0x10,1)}",
        "keyframes frames=0%25{opacity:1_0}",                   "keyframes frames=0%25{opacity:-0}",                     "keyframes frames=0%25{opacity:1e308}",                      "keyframes frames=0%25{opacity:1e-400}",
        "keyframes frames=-5%25{}",                             "keyframes frames=1e999%25{}",                           "keyframes frames=100000%25{}",                              "keyframes frames=nan%25{}",
        "keyframes frames=0%25{}0%25{}0%25{}",                  "keyframes duration=99999999999999999999 frames=0%25{}", "keyframes delay=- frames=0%25{}",                           "keyframes repeat=99999999999 frames=0%25{}",
        "keyframes easing=spring(,,) frames=0%25{}",            "keyframes easing=spring(1,1,1,1) frames=0%25{}",        "keyframes easing=spring(1e-9,1e-9,0) frames=0%25{}",        "keyframes easing=spring(1e9,1e9,1e9) frames=0%25{}",
        "keyframes easing=spring(1e9,1e-9,0) frames=0%25{}",    "keyframes easing=spring(1e-9,1e9,0) frames=0%25{}",     "keyframes easing=cubic-bezier(0,1e9,1,-1e9) frames=0%25{}", "keyframes easing=cubic-bezier(0,0,0,0) frames=0%25{}",
        "keyframes easing=cubic-bezier(1,1,0,0) frames=0%25{}", "keyframes easing=cubic-bezier( ) frames=0%25{}",        "keyframes easing=cubic-bezier(((((((( frames=0%25{}",       "os",
        "os android",                                           "os android=",                                           "os android=os",                                             "os ios=ios=ios=",
        "os android=%",                                         "os android=%2",                                         "os android=%FF",                                            "os android=keyframes%20frames=0%2525{} ios=pose%20frames=100%2525{}",
        "os android=os%20android=os",                           "pose",                                                  "pose frames=100%25{}100%25{}",                              "pose frames=100%25{} repeat=0",
        "=",                                                    "==",                                                    "= = =",                                                     "a=b=c",
        "keyframes =",                                          "keyframes ==frames=0%25{}",                             "keyframes frames==0%25{}",
    };
    for (hostile) |t| for ([_]u32{ 0, 1 }) |os| for ([_]u32{ 0, 1, 9, 10, 19, 604 }) |cap| {
        _ = try guarded(t, os, cap);
    };
    // Every prefix of a long valid text.
    const valid = "keyframes duration=400 easing=cubic-bezier(0.33,1,0.68,1) repeat=2 alternate=1 frames=0%25{opacity:0;transform:translate(1,2)%20scale(2,2)}50%25{rotate:1}100%25{} always";
    for (0..valid.len + 1) |k| _ = try guarded(valid[0..k], 0, c.MAX_FLOATS);
    // Every one-byte change of it, to each byte value that matters.
    var copy: [valid.len]u8 = undefined;
    for (0..valid.len) |k| for ([_]u8{ 0, '%', ' ', '=', '{', '}', '(', ')', ',', ';', ':', 0xff, 0x80, '9', '-' }) |b| {
        @memcpy(&copy, valid);
        copy[k] = b;
        _ = try guarded(&copy, 0, c.MAX_FLOATS);
    };
}

test "random texts and random lists: the C entry, with a seed" {
    var prng = std.Random.DefaultPrng.init(20261219);
    const r = prng.random();
    const glue = [_][]const u8{ "%25", "{", "}", "(", ")", ",", " ", "=", "%", "0", "-", "1e9", "nan", "inf", ":", ";", "spring(1,1,1)", "frames=", "os ", "pose ", "repeat=", "forever", "alternate=1", "android=", "\x00", "\xff", "%20", "cubic-bezier(", "600001", "%C3" };
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(tt.allocator);
    for (0..3000) |_| {
        text.clearRetainingCapacity();
        if (r.boolean()) {
            try text.appendSlice(tt.allocator, TEXTS[r.uintLessThan(usize, TEXTS.len)]);
            for (0..1 + r.uintLessThan(usize, 4)) |_| {
                const p = r.uintAtMost(usize, text.items.len);
                try text.replaceRange(tt.allocator, p, r.uintAtMost(usize, @min(4, text.items.len - p)), glue[r.uintLessThan(usize, glue.len)]);
            }
        } else for (0..r.uintLessThan(usize, 60)) |_| try text.appendSlice(tt.allocator, glue[r.uintLessThan(usize, glue.len)]);
        const full = try guarded(text.items, r.uintAtMost(u32, 2), c.MAX_FLOATS);
        // A shorter list: the same result, or "no room"; never past the list.
        const cap = r.uintAtMost(u32, c.MAX_FLOATS);
        const part = try guarded(text.items, 0, cap);
        const whole = try guarded(text.items, 0, c.MAX_FLOATS);
        if (whole > 0 and cap < whole) try tt.expectEqual(-(@as(i32, @backingInt(spec.Reason.no_room)) + 1), part) else try tt.expectEqual(whole, part);
        _ = full;
    }
}

test {
    _ = spec.curve;
}
