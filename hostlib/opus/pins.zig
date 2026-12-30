//! `pins write|check PINS NAME FILE..`: the `sha256` of each `boink-sound`, NAME and FILE for each machine. `write`
//! prints the text of PINS (pins.zon), and `check` fails when PINS has another one.
const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const cwd = std.Io.Dir.cwd();
    const old = try cwd.readFileAlloc(init.io, args[2], a, .limited(1 << 16));
    var out: std.ArrayList(u8) = .empty;
    // The comment at the top stays.
    try out.appendSlice(a, old[0 .. std.mem.indexOf(u8, old, ".{") orelse return error.NoPins]);
    try out.appendSlice(a, ".{\n");
    var i: usize = 3;
    while (i < args.len) : (i += 2) {
        var sum: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(try cwd.readFileAlloc(init.io, args[i + 1], a, .limited(1 << 26)), &sum, .{});
        try out.print(a, "    .@\"{s}\" = \"{x}\",\n", .{ args[i], &sum });
    }
    try out.appendSlice(a, "}\n");
    if (std.mem.eql(u8, args[1], "write")) return std.Io.File.stdout().writeStreamingAll(init.io, out.items);
    if (std.mem.eql(u8, old, out.items)) return;
    std.debug.print("{s} is not of this source. `zig build sound-pins` writes it anew. The programs are:\n{s}", .{ args[2], out.items });
    std.process.exit(1);
}
