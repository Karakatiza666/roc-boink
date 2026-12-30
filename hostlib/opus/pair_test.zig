//! `pair_test MEDIA OPUS SOUND`: the shared libraries as an app has them. MEDIA and OPUS are `libboink_media` and
//! `libboink_opus`, and SOUND is an output of `boink-sound`. An app with both plays the sound. An app without
//! `libboink_opus` says what is missing, and its `libboink_media` has nothing of libopus.
const std = @import("std");
const api = @import("media_api");
const Io = std.Io;

extern "c" fn dlopen(path: [*:0]const u8, mode: c_int) ?*anyopaque;
extern "c" fn dlsym(library: *anyopaque, name: [*:0]const u8) ?*anyopaque;
extern "c" fn dlerror() ?[*:0]const u8;

/// The edges of the frequency bands (`eband5ms` of libopus). Each Opus decoder has this table, also a stripped one.
const bands = std.mem.sliceAsBytes(&[_]i16{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 34, 40, 48, 60, 78, 100 });

fn wake(_: ?*anyopaque, _: u64) callconv(.c) void {}

const App = struct {
    t: *const api.Api,
    s: *anyopaque,
    io: Io,

    fn call(a: App, kind: u32, num: u64, text: []const u8, body: []const u8) !api.Answer {
        const ticket = a.t.submit(a.s, kind, num, text.ptr, text.len, body.ptr, body.len, 1);
        for (0..5000) |_| {
            var out: api.Answer = .{};
            if (a.t.take(a.s, ticket, &out) == 1) return out;
            try a.io.sleep(.fromMilliseconds(2), .awake);
        }
        return error.NoAnswer;
    }
};

fn textOf(a: api.Answer) []const u8 {
    return if (a.text) |t| t[0..a.text_len] else "";
}

/// Load the sound in an app whose folder has `media`, once decoded and once as a stream.
fn load(io: Io, media: [:0]const u8, sound: []const u8) ![2]api.Answer {
    const library = dlopen(media.ptr, 2) orelse {
        std.debug.print("{s}\n", .{dlerror() orelse "?"});
        return error.NoLibrary;
    };
    const t: *const api.Api = @ptrCast(@alignCast(dlsym(library, "boink_media_api") orelse return error.NoTable));
    const app: App = .{ .t = t, .s = t.start(&.{ .wake = wake, .silent = 1 }) orelse return error.NoService, .io = io };
    const file = try app.call(143, 1, "\tmark", sound);
    if ((try app.call(153, 0, "mark", "")).status != 200) return error.NoAudio;
    var out: [2]api.Answer = undefined;
    for (&out, [_]u8{ 1, 2 }) |*o, mode| {
        var text: [64]u8 = undefined;
        o.* = try app.call(154, file.num, try std.mem.print(&text, "0 {d} {d} raw\t{d}", .{ sound.len, sound.len, mode }), "");
    }
    return out;
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    const cwd = Io.Dir.cwd();
    const answer = try cwd.readFileAlloc(io, args[3], a, .limited(1 << 20));
    if (std.mem.readInt(u32, answer[0..4], .little) != 2) return error.NoOpusSound;
    const ns = std.mem.readInt(u64, answer[4..12], .little);
    const sound = answer[16 + std.mem.readInt(u32, answer[12..16], .little) ..];

    // Each folder has its own copy, because the loader opens a file only once.
    const top = std.fs.path.dirname(args[1]).?;
    const media = try cwd.readFileAlloc(io, args[1], a, .limited(64 << 20));
    const opus = try cwd.readFileAlloc(io, args[2], a, .limited(64 << 20));
    if (std.mem.indexOf(u8, opus, bands) == null) return error.OpusHasNoBands;
    if (std.mem.indexOf(u8, media, bands) != null) return error.MediaHasOpus;
    const work = try std.mem.print(try a.alloc(u8, 4096), "{s}/pair", .{top});
    defer cwd.deleteTree(io, work) catch {};
    const names = [_][]const u8{ "without", "with" };
    for (names) |name| {
        try cwd.createDirPath(io, try std.fs.path.join(a, &.{ work, name }));
        try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ work, name, "libboink_media.so" }), .data = media });
    }
    try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ work, "with", "libboink_opus.so" }), .data = opus });

    for (names) |name| for (try load(io, try std.fs.path.joinZ(a, &.{ work, name, "libboink_media.so" }), sound)) |got| {
        errdefer std.debug.print("{s} libboink_opus: status {d}, {s}\n", .{ name, got.status, textOf(got) });
        if (std.mem.eql(u8, name, "with")) {
            if (got.status != 200) return error.NotLoaded;
            const said = try std.fmt.parseInt(u64, textOf(got)[0..std.mem.indexOfScalar(u8, textOf(got), '\t').?], 10);
            // A frame of 8 kHz.
            if (@abs(@as(i64, @intCast(said)) - @as(i64, @intCast(ns))) > 125_000) return error.WrongLength;
        } else if (got.status != 9 or std.mem.indexOf(u8, textOf(got), "libboink_opus") == null) return error.NoReason;
    };
}
