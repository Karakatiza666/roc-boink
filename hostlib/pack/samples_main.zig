//! samples FILE: writes the samples and damaged forms of them with the result of the native
//! decoder, for `tests/pack/wasm.mjs`. A case is the length of the slice, the size, the result of
//! the export `decode` of `wasm.zig` (three u32), the slice, and the bytes when the result is 0.
const std = @import("std");
const pack = @import("pack.zig");
const samples = @import("samples.zig");

const damaged_forms = 200;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const scratch = try arena.alignedAlloc(u8, pack.scratch_align, pack.max_scratch_bytes);
    var prng: std.Random.DefaultPrng = .init(5);
    const random = prng.random();
    var file: std.ArrayList(u8) = .empty;
    for (try samples.make(arena)) |s| for (0..damaged_forms + 1) |i| {
        const slice = try arena.dupe(u8, s.slice);
        if (i > 0) for (0..random.uintAtMost(usize, 4)) |_| {
            slice[random.uintLessThan(usize, slice.len)] = random.int(u8);
        };
        const out = try arena.alloc(u8, if (i % 4 == 3) random.uintAtMost(usize, s.size * 2) else s.size);
        const result: u32 = if (pack.decode(scratch, slice, out)) 0 else |e| switch (e) {
            error.Damaged => 1,
            error.Unknown => 2,
        };
        if (i == 0 and result != 0) return error.SampleNotDecoded;
        for ([_]u32{ @intCast(slice.len), @intCast(out.len), result }) |n| try file.appendSlice(arena, std.mem.asBytes(&std.mem.nativeToLittle(u32, n)));
        try file.appendSlice(arena, slice);
        if (result == 0) try file.appendSlice(arena, out);
    };
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = file.items });
}
