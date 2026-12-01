//! A stand-in for `boink dev`'s level-2 message on the Blitz host (docs/gpu/blitz-design.md 12, D3):
//! the `dev-specs` file for a markup edit, made with boink's own encoder (zig/boink/src/markup.zig).
//!
//!   specs OLD.roc NEW.roc BUILD SEQ OUT
//!
//! OLD.roc is the module boink generated for the running build, NEW.roc the one `boink emit`
//! gives for the edited template. OUT gets `specs BUILD SEQ`, a line end, then `encode`.
//! Exit 1 when the edit is not level 2 (the reason on stderr).

const std = @import("std");
const markup = @import("markup");

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 6) {
        std.debug.print("usage: specs OLD.roc NEW.roc BUILD SEQ OUT\n", .{});
        return 2;
    }
    const cwd = std.Io.Dir.cwd();
    const old_text = try cwd.readFileAlloc(io, args[1], a, .limited(16 << 20));
    const new_text = try cwd.readFileAlloc(io, args[2], a, .limited(16 << 20));
    const old = try markup.split(a, old_text) orelse return fail("OLD.roc has no root spec");
    const new = try markup.split(a, new_text) orelse return fail("NEW.roc has no root spec");
    const data = switch (try markup.compare(a, old, new)) {
        .build => |why| return fail(why),
        .markup => |ops| try markup.encode(a, old.spec0, ops),
    };
    const out = try std.fmt.allocPrint(a, "specs {s} {s}\n{s}", .{ args[3], args[4], data });
    // As boink: a temporary file renamed over OUT, so the host never reads half a file.
    const tmp = try std.fmt.allocPrint(a, "{s}.tmp", .{args[5]});
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = out });
    try cwd.rename(tmp, cwd, args[5], io);
    return 0;
}

fn fail(why: []const u8) u8 {
    std.debug.print("specs: not level 2: {s}\n", .{why});
    return 1;
}
