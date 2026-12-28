//! hostlib/frame against the shared vectors of tests/unit.
const std = @import("std");
const vectors = @import("vectors.zig");
const fixed = @import("fixed.zig");
const Clock = @import("clock.zig").Clock;
const Devices = @import("input.zig").Devices;

test "input_block.txt: the header, the input and the audio" {
    const want = try vectors.block();
    var d: Devices = .{};
    vectors.playInput(&d, 1);
    var b: fixed.Block = @splat(0);
    fixed.header(&b, .{ .frame = 42, .turn = 0, .time = .{ .now_ns = vectors.now_ns, .present_ns = 1_016_000_000, .gap_ns = 16_000_000 }, .width = 1280, .height = 720, .scale = 2 });
    d.fill(&b, true, vectors.now_ns, vectors.view);
    fixed.audioWords(&b).* = .{ 2, 3, 5000, 1, 20_000_000 };
    try std.testing.expectEqualSlices(u32, want[0..14], b[0..14]);
    try vectors.expectInput(&b);
    try std.testing.expectEqualSlices(u32, want[192..], b[192..]);
}

test "frame_time.txt" {
    var host: struct {
        clock: Clock = .{},
        frame: u64 = 0,
        arrivals: u32 = 0,

        pub fn start(h: *@This()) void {
            h.* = .{};
        }

        pub fn turn(h: *@This(), vsync: bool, source_ns: u64) [14]u32 {
            h.arrivals = if (vsync) 0 else h.arrivals + 1;
            h.frame += @intFromBool(vsync);
            var b: fixed.Block = @splat(0);
            fixed.header(&b, .{ .frame = h.frame, .turn = h.arrivals, .time = h.clock.turn(source_ns, vsync, null), .width = 0, .height = 0, .scale = 1 });
            return b[0..14].*;
        }
    } = .{};
    try vectors.expectTimes(&host, true);
}

test "frame_route.txt" {
    try vectors.expectRoutes(@import("route.zig").route);
}
