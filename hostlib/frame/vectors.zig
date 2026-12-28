//! The shared vectors of tests/unit, for the tests of hostlib/frame and of the hosts that use it.
//! build.zig gives the files to the module as imports. Only a test may refer to this file.
const std = @import("std");
const fixed = @import("fixed.zig");
const input = @import("input.zig");
const Devices = input.Devices;
const testing = std.testing;
const ms = std.time.ns_per_ms;

/// The 200 words of input_block.txt.
pub fn block() !fixed.Block {
    var b: fixed.Block = @splat(0);
    var lines = std.mem.tokenizeScalar(u8, @embedFile("input_block"), '\n');
    while (lines.next()) |line| {
        var fields = std.mem.splitScalar(u8, line, '\t');
        if (!std.mem.eql(u8, fields.first(), "word")) continue;
        const index = try std.fmt.parseInt(usize, fields.next().?, 10);
        b[index] = try std.fmt.parseInt(u32, fields.next().?, 0);
    }
    return b;
}

/// The time words of input_block.txt.
pub const now_ns = 1_000_000_000;
/// The surface of input_block.txt, in a window with CSS pixels.
pub const view: input.View = .{ .width = 1280, .height = 720, .scale = 2, .rect = .{ .x = 100, .y = 100, .w = 640, .h = 360 } };

/// Give `d`, which is new, the events behind input_block.txt. The next vsync turn at `now_ns` with
/// `view` has its words. `unit`: the units of the window of one CSS pixel, for a host whose places
/// are not in CSS pixels.
pub fn playInput(d: *Devices, unit: f32) void {
    d.unit = unit;
    // The gamepads that had slot 0 before.
    d.pads[0].generation = 6;
    var pads = [_]input.PadState{
        .{ .device = 1, .model = 0x054c, .family = .playstation, .rumble = true, .buttons = 1 << 1, .r2 = 1 },
        .{ .device = 2, .model = 0x0001 },
        .{ .device = 3, .model = 0x057e, .family = .nintendo, .buttons = 1 << 3 },
    };
    const last_ns = now_ns - 100 * ms;
    d.readPads(&pads, last_ns);

    // What is held when the frame starts.
    d.key(input.keyBit("KeyW").?, .down, false, last_ns);
    d.pointerMove(257.25 * unit, 222.125 * unit);
    d.button(.primary, true, true, last_ns);
    d.button(.secondary, true, true, last_ns);
    d.virtualDown(21, 5, last_ns);
    d.touchDown(7, 600 * unit, 120 * unit, now_ns - 250 * ms);
    d.touchMove(7, 554 * unit, 123 * unit);
    var before: fixed.Block = @splat(0);
    d.fill(&before, true, last_ns, view);

    pads[0].buttons = 1;
    pads[0].left = .{ 1, -1 };
    pads[0].right = .{ 0, 0.25 };
    pads[0].time_ns = now_ns - 5 * ms;
    pads[2].buttons = 0;
    pads[2].time_ns = now_ns - 6 * ms;
    // The second gamepad is gone: slot 1 is empty.
    d.readPads(&.{ pads[0], pads[2] }, now_ns);
    d.pads[1] = .{};

    d.key(input.keyBit("F13").?, .down, false, now_ns - 10 * ms);
    d.key(input.keyBit("KeyE").?, .down, false, now_ns - 8 * ms);
    d.key(input.keyBit("KeyE").?, .up, false, now_ns - 3 * ms);
    d.pointerMove(260.25 * unit, 220.125 * unit);
    d.button(.secondary, false, true, now_ns - 2 * ms);
    d.button(.forward, true, true, now_ns - 1 * ms);
    d.wheel(1.5, -100, 1, -2);
    d.zoom(0.5);
    d.virtualUp(21, now_ns - 9 * ms);
    d.virtualDown(22, 3, now_ns - 7 * ms);
    d.touchMove(7, 550 * unit, 125 * unit);
    d.touchCancel(7);
    d.touchDown(0, 150 * unit, 200 * unit, now_ns - 4 * ms);
    d.touchDown(300, 131.75 * unit, 116.5 * unit, now_ns - 9 * ms);
    d.touchUp(300, 132.25 * unit, 116 * unit);
    d.locked = true;
    d.labels = 5;
    d.rotation = .{ 0.25, -0.5 };
}

const touches_at = 86;
const changes_at = 166;

/// The input words of `got` are those of input_block.txt after `playInput`. A touch can have another
/// slot than in the file. The file lists five of the ten changes.
pub fn expectInput(got: *const fixed.Block) !void {
    const want = try block();
    try testing.expectEqualSlices(u32, want[fixed.input_at..touches_at], got[fixed.input_at..touches_at]);

    var fingers: usize = 0;
    for (0..10) |i| {
        const touch = got[touches_at + 8 * i ..][0..8];
        if (touch[0] == 0) continue;
        fingers += 1;
        const id = touch[0] >> 8;
        try testing.expectEqualSlices(u32, want[touches_at + 8 * @as(usize, switch (id) {
            0 => 0,
            300 => 4,
            7 => 9,
            else => return error.UnknownTouch,
        }) ..][0..8], touch);
    }
    try testing.expectEqual(3, fingers);

    try testing.expectEqual(10, got[changes_at]);
    const changes = got[changes_at + 1 ..][0..16];
    for (want[changes_at + 1 ..][0..want[changes_at]]) |change| {
        if (std.mem.indexOfScalar(u32, changes, change) == null) {
            std.debug.print("no change 0x{x:0>8}\n", .{change});
            return error.MissingChange;
        }
    }
    for (changes[1..10], changes[0..9]) |later, earlier| try testing.expect(later >> 13 <= earlier >> 13);
    try testing.expectEqualSlices(u32, want[183..192], got[183..192]);
}

/// Run frame_time.txt on `host`. `host.start()` begins a new loop.
/// `host.turn(vsync: bool, source_ns: u64)` runs a turn and gives words 0 to 13.
/// `present`: the host has the present time of the file.
pub fn expectTimes(host: anytype, present: bool) !void {
    var lines = std.mem.tokenizeScalar(u8, @embedFile("frame_time"), '\n');
    var case: []const u8 = "";
    var turns: usize = 0;
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        const kind = fields.first();
        if (std.mem.eql(u8, kind, "start")) {
            case = fields.next().?;
            host.start();
            continue;
        }
        var numbers: [6]u64 = undefined;
        for (&numbers) |*n| n.* = try std.fmt.parseInt(u64, fields.next().?, 10);
        const source, const frame, const turn, const now, const present_ns, const gap = numbers;
        const got: [fixed.header_words]u32 = host.turn(std.mem.eql(u8, kind, "vsync"), source);
        errdefer std.debug.print("frame_time.txt, {s}: {s}\n", .{ case, line });
        try testing.expectEqual(frame, wide(&got, 2));
        try testing.expectEqual(turn, got[13]);
        try testing.expectEqual(now, wide(&got, 4));
        if (present) try testing.expectEqual(present_ns, wide(&got, 6));
        try testing.expectEqual(gap, wide(&got, 8));
        turns += 1;
    }
    try testing.expect(turns > 40);
}

fn wide(words: []const u32, at: usize) u64 {
    return words[at] | @as(u64, words[at + 1]) << 32;
}

/// Run frame_route.txt on `route(list, arrival, sink)`, which has the contract of `route` in
/// route.zig.
pub fn expectRoutes(comptime route: anytype) !void {
    const gpa = testing.allocator;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("frame_route"), '\n');
    var cases: usize = 0;
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        errdefer std.debug.print("frame_route.txt: {s}\n", .{line});
        var fields = std.mem.splitScalar(u8, line, '\t');
        _ = fields.first();
        const arrival = std.mem.eql(u8, fields.next().?, "arrival");
        const gpu = std.mem.eql(u8, fields.next().?, "gpu");
        const posts = fields.next().?;
        var list: std.ArrayList(u8) = .empty;
        defer list.deinit(gpa);
        var words = std.mem.splitScalar(u8, fields.next().?, ' ');
        while (words.next()) |text| {
            var bytes: [4]u8 = undefined;
            std.mem.writeInt(u32, &bytes, try std.fmt.parseInt(u32, text, 16), .little);
            try list.appendSlice(gpa, &bytes);
        }
        var sink: PostText = .{};
        defer sink.text.deinit(gpa);
        try testing.expectEqual(gpu, route(list.items, arrival, &sink));
        try testing.expectEqualStrings(posts, if (sink.text.items.len == 0) "-" else sink.text.items);
        cases += 1;
    }
    try testing.expect(cases > 20);
}

/// The posts as frame_route.txt writes them.
const PostText = struct {
    text: std.ArrayList(u8) = .empty,

    pub fn post(t: *PostText, port: u32, stamp: u64, bytes: []const u8) void {
        t.add("{x}:{d}:{x}", .{ port, stamp, bytes });
    }

    pub fn hostPost(t: *PostText, port: u32, bytes: []const u8) void {
        t.add("{x}:-:{x}", .{ port, bytes });
    }

    fn add(t: *PostText, comptime format: []const u8, args: anytype) void {
        if (t.text.items.len > 0) t.text.append(testing.allocator, ' ') catch unreachable;
        t.text.print(testing.allocator, format, args) catch unreachable;
    }
};
