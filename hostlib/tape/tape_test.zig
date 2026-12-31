//! The reader on the shared tapes of tests/unit/tapes (its make.py says what a listing holds), and the
//! order that the replay keeps. A native engine runs these tests on its own target:
//!   zig test --dep tapes -Mroot=hostlib/tape/tape.zig -Mtapes=tests/unit/tapes/tapes.zig
const std = @import("std");
const tape = @import("tape.zig");
const tapes = @import("tapes");

const testing = std.testing;

fn hex(out: *std.ArrayList(u8), a: std.mem.Allocator, bytes: []const u8) !void {
    if (bytes.len == 0) return out.append(a, '-');
    for (bytes) |b| try out.print(a, "{x:0>2}", .{b});
}

fn listing(a: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var contract: u32 = 0;
    const t = tape.parse(a, bytes, &contract) catch |e| switch (e) {
        error.NotATape => return "not a tape\n",
        error.OtherContract => return std.fmt.allocPrint(a, "contract {d}\n", .{contract}),
        else => return e,
    };
    try out.appendSlice(a, "head ");
    try hex(&out, a, t.host);
    try out.append(a, ' ');
    try hex(&out, a, t.code);
    try out.print(a, " {d} ", .{t.holds});
    try hex(&out, a, t.flags);
    var turns: usize = 0;
    var asks: usize = 0;
    for (t.records.items) |r| {
        try out.append(a, '\n');
        switch (r) {
            .turn => |x| {
                try out.print(a, "turn {d} {s} {d} {x:0>8}", .{ turns, if (x.arrival) "arrival" else "vsync", x.words, x.hash });
                for (x.fixed, 0..) |w, i| if (w != 0) try out.print(a, " {d}={x}", .{ i, w });
                try out.appendSlice(a, " |");
                for (x.lists) |l| {
                    try out.append(a, ' ');
                    try hex(&out, a, l);
                }
                turns += 1;
            },
            .ask => |kind| {
                try out.print(a, "ask {d} {d}", .{ asks, kind });
                asks += 1;
            },
            .answer => |x| {
                try out.print(a, "answer {d} {d} {s} ", .{ x.number, x.status, @tagName(x.form) });
                if (x.form == .own) try out.print(a, "{x:0>8}", .{x.hash}) else {
                    try out.print(a, "{d} ", .{x.num});
                    try hex(&out, a, x.text);
                    try out.append(a, ' ');
                    try hex(&out, a, x.body);
                }
            },
            .page => try out.appendSlice(a, "page"),
        }
    }
    try out.print(a, "\n{s}\n", .{@tagName(t.end)});
    return out.items;
}

test "each shared tape has its listing" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for (tapes.all) |t| {
        testing.expectEqualStrings(t.txt, try listing(arena.allocator(), t.tape)) catch |e| {
            std.debug.print("{s}.tape\n", .{t.name});
            return e;
        };
    }
}

test "a replay gives each answer and each turn in its order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var contract: u32 = 0;
    const load = for (tapes.all) |t| {
        if (std.mem.eql(u8, t.name, "load")) break t.tape;
    } else unreachable;
    var p: tape.Player(u8) = try .init(arena.allocator(), try tape.parse(arena.allocator(), load, &contract));
    try testing.expectEqual(null, p.turn());
    const gpu = p.ask(120);
    p.wait(gpu, 'g');
    // The clock comes before the answer of the GPU, although that one is there.
    try testing.expectEqual(null, p.wake());
    try testing.expectEqual(1798500000123, p.now(p.ask(5)).?.num);
    try testing.expectEqual(null, p.turn());
    // `until` holds the first turn back, but not the answer before it.
    p.until = 0;
    try testing.expect(!p.stands());
    try testing.expectEqual('g', p.wake().?);
    try testing.expect(p.stands());
    try testing.expectEqual(null, p.turn());
    p.until = 1;
    try testing.expect(!p.stands());
    try testing.expectEqual(1280, p.turn().?.fixed[10]);
    p.until = null;
    p.done("", 0x811c9dc5);
    // The next turn waits for two calls.
    try testing.expect(p.looks());
    try testing.expect(!p.looks());
    const file = p.ask(143);
    try testing.expectEqual(null, p.turn());
    try testing.expect(p.looks());
    const text = p.ask(149);
    try testing.expectEqual(tape.Form.both, p.form(text));
    try testing.expect(p.turn() != null);
    p.wait(text, 't');
    p.wait(file, 'f');
    try testing.expect(!p.looks());
    try testing.expectEqual('t', p.wake().?);
    try testing.expectEqual('f', p.wake().?);
    p.own(file, 143, 0, "a/hero.pack\tmark", 200, 3, "", "");
    p.done("", 7);
    try testing.expectEqual(null, p.turn());
    const why = p.why(4).?;
    try testing.expect(std.mem.find(u8, why, "turn 1: the command list differs") != null);
    try testing.expect(std.mem.find(u8, why, "the asset a/hero.pack is not that of the recording") != null);
    try testing.expect(std.mem.find(u8, why, "before turn 2") != null);
}

test "the limits of the tape fit a device that has them all" {
    try testing.expect(tape.within("bc 1\nlayers 256", "layers 2048\nbc 1\nastc 1"));
    try testing.expect(!tape.within("bc 1\nlayers 256", "layers 2048\nbc 0"));
    try testing.expect(!tape.within("bc 1", "layers 2048"));
}

test "pixels move into the boxes of the tape" {
    const Glyph = struct { x: u32, y: u32, w: u32, h: u32, left: f32, top: f32 };
    const sheet = struct {
        fn of(width: u32, height: u32, g: Glyph) [48]u8 {
            const words = [12]u32{ width, height, 0, 0, 1, g.x, g.y, g.w, g.h, @bitCast(g.left), @bitCast(g.top), 0 };
            return @bitCast(words);
        }
    }.of;
    // The box of the tape begins 1 pixel to the left and above, and is 1 pixel lower at its end.
    const own = sheet(2, 2, .{ .x = 0, .y = 0, .w = 2, .h = 2, .left = 0, .top = 2 });
    const taped = sheet(4, 5, .{ .x = 1, .y = 1, .w = 3, .h = 4, .left = -1, .top = 3 });
    const out = (try tape.fit(testing.allocator, &own, &.{ 1, 2, 3, 4 }, &taped, 1)).?;
    defer testing.allocator.free(out);
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 0, 0, 3, 4, 0, 0, 0, 0 }, out);
    try testing.expectEqual(null, try tape.fit(testing.allocator, own[0..19], &.{}, &taped, 1));
}
