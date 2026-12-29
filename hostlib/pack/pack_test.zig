//! `zig build pack-test`: each decoder of the table with good and damaged slices.
const std = @import("std");
const pack = @import("pack.zig");
const samples = @import("samples.zig");
const testing = std.testing;
const fuzz_rounds = @import("options").fuzz_rounds;

test "bytes come back" {
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    const scratch = try gpa.alignedAlloc(u8, pack.scratch_align, pack.max_scratch_bytes);
    defer gpa.free(scratch);
    for (0..60) |round| {
        const in = try gpa.alloc(u8, random.uintAtMost(usize, 9000));
        defer gpa.free(in);
        // From noise to long repeats.
        const values = random.intRangeAtMost(u8, 1, 255);
        for (in, 0..) |*b, i| {
            const repeats = round % 3 > 0 and i > 300 and random.uintLessThan(u8, 9) > 0;
            b.* = if (repeats) in[i - 1 - i % (round * 5 + 1)] else random.uintAtMost(u8, values);
        }
        const slice = try pack.packBytes(gpa, in);
        defer gpa.free(slice);
        const out = try gpa.alloc(u8, in.len);
        defer gpa.free(out);
        try pack.decode(scratch, slice, out);
        try testing.expectEqualSlices(u8, in, out);
    }
}

test "each decoder has a sample, and each kind and version one row" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const all = try samples.make(arena.allocator());
    for (&pack.decoders, 0..) |*d, i| {
        for (pack.decoders[0..i]) |e| try testing.expect(e.kind != d.kind or e.version != d.version);
        for (all) |s| {
            if ((try pack.open(s.slice)).decoder == d) break;
        } else return error.DecoderWithoutSample;
    }
}

test "a slice of an unknown kind or version, or without a head" {
    try testing.expectError(error.Damaged, pack.open(""));
    try testing.expectError(error.Damaged, pack.open("\x01"));
    try testing.expectError(error.Unknown, pack.open("\x00\x01"));
    try testing.expectError(error.Unknown, pack.open("\x01\x00"));
    try testing.expectError(error.Unknown, pack.open("\xff\x01abc"));
}

test "damaged slices end inside of their memory" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const scratch = try arena.allocator().alignedAlloc(u8, pack.scratch_align, pack.max_scratch_bytes);
    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    for (try samples.make(arena.allocator())) |s| for (0..fuzz_rounds) |_| {
        const len = if (random.boolean()) s.slice.len else random.intRangeAtMost(usize, pack.head_bytes, s.slice.len);
        const in = try testing.allocator.dupe(u8, s.slice[0..len]);
        defer testing.allocator.free(in);
        for (0..random.uintAtMost(usize, 5)) |_| if (len > pack.head_bytes) {
            in[random.intRangeLessThan(usize, pack.head_bytes, len)] = random.int(u8);
        };
        const size = if (random.boolean()) s.size else random.uintAtMost(usize, s.size * 2);
        // Room on both sides that the decoder must not touch.
        const margin = 64;
        const room = try testing.allocator.alloc(u8, size + 2 * margin);
        defer testing.allocator.free(room);
        @memset(room, 0xa5);
        // The scratch memory still has the content of the last slice.
        pack.decode(scratch, in, room[margin..][0..size]) catch |e| try testing.expectEqual(error.Damaged, e);
        try testing.expect(std.mem.allEqual(u8, room[0..margin], 0xa5) and std.mem.allEqual(u8, room[margin + size ..], 0xa5));
    };
}
