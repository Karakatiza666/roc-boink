//! A stand-in for `boink build --dev-keep` on the desktop (docs/DEV-MODEL-KEEP.md, D4e): the
//! app source of boink's staged copy, made with boink's own code (zig/boink/src/keep.zig).
//! boink chooses only web keep flavors today; the desktop build then chooses `ops_keep`
//! from the header (scripts/desktop.sh flavor_of).
//!
//!   keep_stage APP.roc OUT.roc
//!
//! As keep.zig's table: an app that exposes `keep`, defines it without exposing it, or
//! has no `Model` is copied as it is; else `keep.add` exposes `keep` and adds the lines.
//! stdout: `own`, `none` or `added` (what was done).

const std = @import("std");
const keep = @import("keep");

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 3) {
        std.debug.print("usage: keep_stage APP.roc OUT.roc\n", .{});
        return 2;
    }
    const cwd = std.Io.Dir.cwd();
    const src = try cwd.readFileAlloc(io, args[1], a, .limited(64 << 20));
    var what: []const u8 = "added";
    var out: []const u8 = src;
    if (keep.exposes(src)) {
        what = "own";
    } else if (keep.defines(src, "keep") or !keep.defines(src, "Model")) {
        what = "none";
    } else {
        var first: u32 = 0;
        out = try keep.add(a, src, &first);
    }
    // As boink: a temporary file renamed over OUT, so a build never reads half a file.
    const tmp = try std.fmt.allocPrint(a, "{s}.tmp", .{args[2]});
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = out });
    try cwd.rename(tmp, cwd, args[2], io);
    try std.Io.File.stdout().writeStreamingAll(io, what);
    try std.Io.File.stdout().writeStreamingAll(io, "\n");
    return 0;
}
