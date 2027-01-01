//! `boink-sound QUALITY [EFFORT] IN OUT`: a sound file for an asset pack (sound.zig). A program of its own, because
//! only a game with sounds needs the encoder. boink gets it when the first sound is there (docs/TOOLS.md).
const std = @import("std");
const sound = @import("sound.zig");
const encode = @import("encode.zig");
comptime {
    _ = @import("libm.zig");
}

const longest_file = 1 << 30;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 4 or args.len > 5) return usage();
    const quality = std.meta.stringToEnum(sound.Quality, args[1]) orelse return usage();
    const effort: encode.Effort = if (args.len == 5) std.meta.stringToEnum(encode.Effort, args[2]) orelse return usage() else .full;
    const cwd = std.Io.Dir.cwd();
    const input = try cwd.readFileAlloc(init.io, args[args.len - 2], arena, .limited(longest_file));
    try cwd.writeFile(init.io, .{ .sub_path = args[args.len - 1], .data = try sound.convert(arena, input, quality, effort) });
    return 0;
}

fn usage() u8 {
    std.debug.print("usage: boink-sound low|normal|high|exact [quick|full] IN OUT\n", .{});
    return 2;
}
