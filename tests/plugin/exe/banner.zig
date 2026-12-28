//! The Exe test plugin of scripts/plugin-smoke.sh: `tests/plugin/exe/banner` (a shell script)
//! as a program, so that it also runs on Windows. It puts `<!-- BANNER -->` above a `.ex`
//! file (BANNER: the option `banner`). `configure` fails when boink did not give it the
//! environment and the working directory of an Exe plugin.

const std = @import("std");

const Request = struct {
    op: []const u8,
    options: []const u8 = "",
    file: []const u8 = "",
    text: []const u8 = "",
};

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const io = init.io;
    const buf = try a.alloc(u8, 1 << 20);
    var in = std.Io.File.stdin().readerStreaming(io, buf);
    var banner: []const u8 = "";
    while (try in.interface.takeDelimiter('\n')) |line| {
        const req = try std.json.parseFromSliceLeaky(Request, a, line, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
        var reply: []const u8 = "{\"ok\":true}";
        if (std.mem.eql(u8, req.op, "configure")) {
            const Options = struct { banner: []const u8 = "" };
            banner = (try std.json.parseFromSliceLeaky(Options, a, req.options, .{ .allocate = .alloc_always })).banner;
            const cwd = try std.process.currentPathAlloc(io, a);
            reply = if (init.environ_map.get("HOME") != null or init.environ_map.get("USERPROFILE") != null)
                try failed(a, "HOME is set: the environment is not empty")
            else if (init.environ_map.get("PATH") == null)
                try failed(a, "PATH is not set")
            else if (std.mem.indexOf(u8, cwd, ".boink") == null)
                try failed(a, "the working directory is not the staged directory")
            else if (banner.len == 0)
                try failed(a, "`banner` is empty")
            else
                "{\"ok\":true,\"plugins\":[{\"name\":\"banner\",\"version\":\"0.1.0\",\"claims\":[\".ex\"],\"virtual\":[]}]}";
        } else if (std.mem.eql(u8, req.op, "transform")) {
            reply = try std.json.Stringify.valueAlloc(a, .{
                .ok = true,
                .kind = "boink",
                .text = try std.fmt.allocPrint(a, "<!-- {s} -->\n{s}", .{ banner, req.text }),
                .runs = try runs(a, req.file, req.text),
                .deps = [_][]const u8{},
            }, .{});
        } else if (std.mem.eql(u8, req.op, "update")) {
            reply = "{\"ok\":true,\"modules\":[]}";
        }
        try std.Io.File.stdout().writeStreamingAll(io, try std.mem.concat(a, u8, &.{ reply, "\n" }));
        if (std.mem.eql(u8, req.op, "finish")) return;
    }
}

fn failed(a: std.mem.Allocator, text: []const u8) ![]const u8 {
    return std.json.Stringify.valueAlloc(a, .{ .ok = false, .plugin = "banner", .@"error" = text }, .{});
}

/// The map: each line of the file is one line lower in the output.
fn runs(a: std.mem.Allocator, file: []const u8, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.print(a, "# source {s}\n", .{file});
    var lines = std.mem.splitScalar(u8, text, '\n');
    var n: usize = 1;
    while (lines.next()) |l| : (n += 1) if (l.len > 0) try out.print(a, "{d} 1 {d} 1 {d}\n", .{ n + 1, n, l.len });
    return out.items;
}
