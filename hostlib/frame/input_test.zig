//! The rules of input.zig that input_block.txt does not reach.
const std = @import("std");
const input = @import("input.zig");
const fixed = @import("fixed.zig");
const Devices = input.Devices;
const PadState = input.PadState;
const testing = std.testing;
const expectEqual = testing.expectEqual;
const ms = std.time.ns_per_ms;

const window: input.View = .{ .width = 0, .height = 0, .scale = 1 };

// Words of the block.
const keys_down = 14;
const keys_pressed = 22;
const pointer = 30;
const motion = 32;
const buttons_down = 34;
const buttons_pressed = 35;
const flags = 36;
const keys_released = 37;
const buttons_released = 41;
const notches = 45;
const virtual_down = 49;
const pad0 = 54;
const touch0 = 86;
const changes = 166;

fn vsyncAt(d: *Devices, now_ns: u64) fixed.Block {
    var b: fixed.Block = @splat(0);
    d.fill(&b, true, now_ns, window);
    return b;
}

fn vsync(d: *Devices) fixed.Block {
    return vsyncAt(d, 1000 * ms);
}

fn arrival(d: *Devices) fixed.Block {
    var b: fixed.Block = @splat(0);
    d.fill(&b, false, 1000 * ms, window);
    return b;
}

fn float(b: *const fixed.Block, at: usize) f32 {
    return @bitCast(b[at]);
}

fn padWords(b: *const fixed.Block, slot: usize) *const [8]u32 {
    return b[pad0 + 8 * slot ..][0..8];
}

const key_a = 0;

test "the names of the keys have the bits of core Controls" {
    try expectEqual(0, input.keyBit("KeyA").?);
    try expectEqual(58, input.keyBit("Space").?);
    try expectEqual(98, input.keyBit("NumpadEnter").?);
    try expectEqual(99, input.keyBit("F13").?);
    try expectEqual(input.key_count - 1, input.keyBit("NumLock").?);
    try expectEqual(null, input.keyBit("Power"));
}

test "an arrival turn has the levels and leaves the edges and the motion to the vsync turn" {
    var d: Devices = .{};
    d.key(key_a, .down, false, 0);
    d.key(1, .down, false, 0);
    d.key(1, .up, false, 0);
    d.pointerMove(10, 10);
    d.pointerMove(12, 10);
    d.button(.primary, true, true, 0);
    d.wheel(0, 100, 0, 1);
    d.virtualDown(1, 2, 0);
    d.touchDown(5, 1, 1, 0);
    d.touchDown(6, 1, 1, 0);
    d.touchUp(6, 1, 1);
    const a = arrival(&d);
    try expectEqual(1, a[keys_down]);
    try expectEqual(12, float(&a, pointer));
    try expectEqual(1, a[buttons_down]);
    try expectEqual(1 << 2, a[virtual_down]);
    try expectEqual(1 | 5 << 8, a[touch0]);
    for ([_]usize{ keys_pressed, keys_released, motion, buttons_pressed, notches, virtual_down + 1, touch0 + 8, changes }) |i| try expectEqual(0, a[i]);

    const v = vsync(&d);
    try expectEqual(3, v[keys_pressed]);
    try expectEqual(2, v[keys_released]);
    try expectEqual(2, float(&v, motion));
    try expectEqual(1, v[buttons_pressed]);
    try expectEqual(1 << 16, v[notches]);
    try expectEqual(3 | 5 << 8, v[touch0]);
    try expectEqual(7 | 6 << 8, v[touch0 + 8]);
    try expectEqual(5, v[changes]);

    const next = vsync(&d);
    try expectEqual(1, next[keys_down]);
    try expectEqual(1 | 5 << 8, next[touch0]);
    for ([_]usize{ keys_pressed, keys_released, motion, buttons_pressed, notches, virtual_down + 1, touch0 + 8, changes }) |i| try expectEqual(0, next[i]);
}

test "a key of a text field is not the game's, but its release is" {
    var d: Devices = .{};
    d.key(key_a, .down, true, 0);
    var b = vsync(&d);
    try expectEqual(0, b[keys_down] | b[keys_pressed]);
    d.key(key_a, .down, false, 0);
    d.key(key_a, .up, true, 0);
    b = vsync(&d);
    try expectEqual(0, b[keys_down]);
    try expectEqual(1, b[keys_released]);
}

test "a repeat is no press, and a release of a key that is not down is no edge" {
    var d: Devices = .{};
    d.key(key_a, .down, false, 0);
    _ = vsync(&d);
    d.key(key_a, .repeat, false, 0);
    d.key(1, .up, false, 0);
    const b = vsync(&d);
    try expectEqual(1, b[keys_down]);
    try expectEqual(0, b[keys_pressed] | b[keys_released] | b[changes]);
}

test "the mouse: a press off the surface, the lock, and a pointer that left" {
    var d: Devices = .{};
    d.button(.primary, true, false, 0);
    d.rawMotion(5, 5);
    var b = vsync(&d);
    try expectEqual(0, b[buttons_down] | b[buttons_pressed] | b[motion]);

    d.pointerMove(10, 10);
    d.pointerLeave();
    d.pointerMove(50, 50);
    b = vsync(&d);
    try expectEqual(0, b[motion]);
    try expectEqual(50, float(&b, pointer));

    d.locked = true;
    d.button(.primary, true, false, 0);
    d.pointerMove(90, 90);
    d.rawMotion(7, -3);
    b = vsync(&d);
    try expectEqual(1, b[buttons_down]);
    try expectEqual(50, float(&b, pointer));
    try expectEqual(7, float(&b, motion));
    try expectEqual(-3, float(&b, motion + 1));
}

test "places and motion in a window with 2 units a CSS pixel" {
    var d: Devices = .{ .unit = 2 };
    d.pointerMove(100, 40);
    d.pointerMove(110, 60);
    var b: fixed.Block = @splat(0);
    d.fill(&b, true, 0, .{ .width = 600, .height = 300, .scale = 3, .rect = .{ .x = 100, .y = 40, .w = 400, .h = 200 } });
    try expectEqual(15, float(&b, pointer));
    try expectEqual(30, float(&b, pointer + 1));
    try expectEqual(5, float(&b, motion));
    try expectEqual(10, float(&b, motion + 1));
    // With no surface the place is in device pixels of the window.
    b = @splat(0);
    d.fill(&b, true, 0, .{ .width = 0, .height = 0, .scale = 3 });
    try expectEqual(165, float(&b, pointer));
}

test "parts of a notch add up, and a turn of the other way drops the part" {
    var d: Devices = .{};
    for (0..3) |_| d.wheel(0, 0, 0, 0.5);
    try expectEqual(1 << 16, vsync(&d)[notches]);
    d.wheel(0, 0, 0, 0.5);
    try expectEqual(1 << 16, vsync(&d)[notches]);
    d.wheel(0, 0, 0, 0.75);
    d.wheel(0, 0, 0, -0.5);
    d.wheel(0, 0, 0, -0.5);
    try expectEqual(0xFFFF0000, vsync(&d)[notches]);
    d.wheel(0, 0, 1e9, -1e9);
    try expectEqual(0x80007FFF, vsync(&d)[notches]);
}

test "a lost focus releases every source, and the next focus gives a held gamepad button with no press" {
    var d: Devices = .{};
    const pad = [_]PadState{.{ .device = 1, .model = 1, .buttons = 1, .left = .{ 1, 0 } }};
    d.readPads(&pad, 0);
    d.readPads(&pad, 0);
    d.key(key_a, .down, false, 0);
    d.key(99, .down, false, 0);
    d.button(.middle, true, true, 0);
    d.virtualDown(1, 31, 0);
    d.touchDown(5, 1, 1, 0);
    _ = vsync(&d);

    d.setFocus(false, 0);
    d.readPads(&pad, 0);
    var b = vsync(&d);
    try expectEqual(0, b[flags]);
    try expectEqual(0, b[keys_down] | b[keys_down + 3] | b[buttons_down] | b[virtual_down]);
    try expectEqual(1, b[keys_released]);
    try expectEqual(8, b[keys_released + 3]);
    try expectEqual(1 << 2, b[buttons_released]);
    try expectEqual(1 << 31, b[virtual_down + 2]);
    try expectEqual(9 | 5 << 8, b[touch0]);
    const right_of_left_stick = 1 << 25;
    try testing.expectEqualSlices(u32, &.{ 0, 0, 1 | right_of_left_stick, 0, 0, 0 }, padWords(&b, 0)[1..7]);

    d.readPads(&pad, 0);
    b = vsync(&d);
    try testing.expectEqualSlices(u32, &.{ 0, 0, 0, 0, 0, 0 }, padWords(&b, 0)[1..7]);
    try expectEqual(0, b[touch0]);

    d.setFocus(true, 0);
    d.readPads(&pad, 0);
    b = vsync(&d);
    try expectEqual(2, b[flags]);
    try testing.expectEqualSlices(u32, &.{ 1 | right_of_left_stick, 0, 0, 0x7FFF, 0, 0 }, padWords(&b, 0)[1..7]);
    try expectEqual(0, b[changes]);
}

test "a trigger goes down at 0.5 and up below 0.4" {
    var d: Devices = .{};
    const l2 = 1 << 6;
    for ([_]struct { f32, u32, u32, u32 }{
        .{ 0.49, 0, 0, 0 },
        .{ 0.5, l2, l2, 0 },
        .{ 0.4, l2, 0, 0 },
        .{ 0.39, 0, 0, l2 },
        .{ std.math.nan(f32), 0, 0, 0 },
    }) |step| {
        d.readPads(&.{.{ .device = 1, .model = 1, .l2 = step[0], .buttons = l2 }}, 0);
        const b = vsync(&d);
        try testing.expectEqualSlices(u32, &.{ step[1], step[2], step[3] }, padWords(&b, 0)[1..4]);
    }
}

test "the slots of gamepads" {
    var d: Devices = .{};
    const pads = [_]PadState{ .{ .device = 1, .model = 10, .buttons = 1 }, .{ .device = 2, .model = 20 }, .{ .device = 3, .model = 30 }, .{ .device = 4, .model = 40 }, .{ .device = 5, .model = 50 } };
    d.readPads(&pads, 0);
    var b = vsync(&d);
    // A button that is held when its gamepad comes is a press.
    try expectEqual(1, padWords(&b, 0)[2]);
    for (0..4) |i| try expectEqual(1 | 4 << 1 | 1 << 16, padWords(&b, i)[0]);

    // The first and the third one go. The third one comes back on another port, then a new one comes.
    d.readPads(&.{ pads[1], pads[3] }, 0);
    b = vsync(&d);
    try testing.expectEqualSlices(u32, &.{ 0, 0, 0, 1, 0, 0, 0 }, padWords(&b, 0)[0..7]);
    var back = pads[2];
    back.device = 9;
    d.readPads(&.{ back, pads[4], pads[1], pads[3] }, 0);
    b = vsync(&d);
    try expectEqual(2, padWords(&b, 0)[0] >> 16);
    try expectEqual(1, padWords(&b, 2)[0] >> 16);
}

test "two fingers on one virtual button: it is released with the last one" {
    var d: Devices = .{};
    d.virtualDown(1, 4, 0);
    d.virtualDown(2, 4, 0);
    d.virtualUp(1, 0);
    d.virtualUp(7, 0);
    var b = vsync(&d);
    try testing.expectEqualSlices(u32, &.{ 1 << 4, 1 << 4, 0 }, b[virtual_down..][0..3]);
    try expectEqual(1, b[changes]);
    d.virtualUp(2, 0);
    b = vsync(&d);
    try testing.expectEqualSlices(u32, &.{ 0, 0, 1 << 4 }, b[virtual_down..][0..3]);
}

test "touches: an eleventh finger is left out, and a freed slot is used again" {
    var d: Devices = .{};
    for (0..11) |i| d.touchDown(@intCast(i), 0, 0, 0);
    d.touchUp(3, 0, 0);
    // The finger comes back before the turn that shows its first touch.
    d.touchDown(3, 0, 0, 0);
    var b = vsync(&d);
    try expectEqual(9 << 8 | 3, b[touch0 + 8 * 9]);
    try expectEqual(3 << 8 | 7, b[touch0 + 8 * 3]);
    d.touchDown(77, 0, 0, 0);
    b = vsync(&d);
    try expectEqual(77 << 8 | 3, b[touch0 + 8 * 3]);
}

test "the latest 16 changes stay, oldest first, in any order of the events" {
    var random = std.Random.DefaultPrng.init(3);
    var times: [40]u64 = undefined;
    for (&times, 1..) |*t, i| t.* = i * ms;
    for (0..50) |_| {
        random.random().shuffle(u64, &times);
        const count = random.random().uintAtMost(usize, times.len);
        var d: Devices = .{};
        for (times[0..count], 0..) |t, i| d.virtualDown(1, @truncate(i), t);
        const b = vsyncAt(&d, 100 * ms);
        var sorted = times;
        std.mem.sort(u64, sorted[0..count], {}, std.sort.asc(u64));
        const kept = sorted[count - @min(count, 16) .. count];
        try expectEqual(kept.len, b[changes]);
        for (kept, b[changes + 1 ..][0..kept.len]) |t, c| try expectEqual((100 * ms - t) / (100 * std.time.ns_per_us), c >> 13);
    }
}

test "the age of an event with no time, of a future one and of a very old one" {
    var d: Devices = .{};
    const day = 24 * std.time.ns_per_hour;
    d.key(0, .down, false, 0);
    d.key(1, .down, false, day + ms);
    d.key(2, .down, false, input.unknown_time);
    d.touchDown(1, 0, 0, input.unknown_time);
    var b = vsyncAt(&d, day);
    try testing.expectEqualSlices(u32, &.{ 3, std.math.maxInt(u19) << 13 | 1 << 10, 1 << 10 | 1, 1 << 10 | 2 }, b[changes..][0..4]);
    try expectEqual(0, b[touch0 + 7]);
    b = vsyncAt(&d, day + 20 * ms);
    try expectEqual(20, b[touch0 + 7]);
}

const Motors = struct {
    text: [256]u8 = undefined,
    len: usize = 0,

    pub fn rumble(m: *Motors, pad: u32, low: f32, high: f32, duration_ms: u32) void {
        m.add("rumble {d} {d} {d} {d};", .{ pad, low, high, duration_ms });
    }

    pub fn focus(m: *Motors, action: input.FocusAction) void {
        m.add("{t};", .{action});
    }

    fn add(m: *Motors, comptime format: []const u8, args: anytype) void {
        m.len += (std.fmt.bufPrint(m.text[m.len..], format, args) catch unreachable).len;
    }
};

fn posted(words: []const u32) Motors {
    var m: Motors = .{};
    input.devicePost(std.mem.sliceAsBytes(words), &m);
    return m;
}

test "the records of the port of the devices" {
    const one: u32 = @bitCast(@as(f32, 1));
    const two: u32 = @bitCast(@as(f32, 2));
    const rumble = 1 | 5 << 16;
    const focus = 2 | 2 << 16;
    for ([_]struct { []const u32, []const u8 }{
        .{ &.{ 1, rumble, 0, one, two, 200, rumble, 4, 0, one, 90_000 }, "rumble 0 1 1 200;rumble 4 0 1 5000;" },
        .{ &.{ 1, rumble, 5, one, one, 200 }, "" },
        .{ &.{ 1, focus, 0, focus, 6, focus, 5, focus, 7 }, "press;next;right;" },
        .{ &.{ 1, 9 | 2 << 16, 0, focus, 1 }, "previous;" },
        .{ &.{ 1, focus, 1, 0, focus, 1 }, "previous;" },
        .{ &.{ 1, focus, 1, rumble, 0, one }, "previous;" },
        .{ &.{ 2, focus, 1 }, "" },
        .{ &.{1}, "" },
        .{ &.{}, "" },
    }) |case| {
        const m = posted(case[0]);
        try testing.expectEqualStrings(case[1], m.text[0..m.len]);
    }
}

test "a phone says in each block that it starts with touch, and other machines do not" {
    var d: Devices = .{};
    try expectEqual(comptime @import("builtin").abi.isAndroid() or @import("builtin").os.tag == .ios, d.touch_first);
    d.touch_first = true;
    var b = vsync(&d);
    try expectEqual(1 << 1 | 1 << 2, b[flags]);
    d.setFocus(false, 0);
    b = vsync(&d);
    try expectEqual(1 << 2, b[flags]);
}

test "flag bit 3: the pointer is over the window from a move until it leaves it" {
    var d: Devices = .{};
    try expectEqual(0, vsync(&d)[flags] & 8);
    d.pointerMove(10, 10);
    try expectEqual(8, vsync(&d)[flags] & 8);
    d.pointerLeave();
    try expectEqual(0, vsync(&d)[flags] & 8);
    d.pointerMove(10, 10);
    d.outside = true;
    try expectEqual(0, vsync(&d)[flags] & 8);
    d.outside = false;
    try expectEqual(8, vsync(&d)[flags] & 8);
}
