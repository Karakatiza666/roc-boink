//! `pair_test MEDIA PACKS AUDIO OPUS SOUND PICTURE`: the shared libraries as an app has them. MEDIA, PACKS, AUDIO and OPUS
//! are `libboink_media`, `libboink_packs`, `libboink_audio` and `libboink_opus`, SOUND is an output of `boink-sound`, and
//! PICTURE is a PNG file. An app with all plays the sound and reads the picture. An app without one of the libraries says
//! what is missing, and the libraries that it has hold nothing of the missing ones.
const std = @import("std");
const api = @import("media_api");
const Io = std.Io;

extern "c" fn dlopen(path: [*:0]const u8, mode: c_int) ?*anyopaque;
extern "c" fn dlsym(library: *anyopaque, name: [*:0]const u8) ?*anyopaque;
extern "c" fn dlerror() ?[*:0]const u8;

/// The edges of the frequency bands (`eband5ms` of libopus). Each Opus decoder has this table, also a stripped one.
const bands = std.mem.sliceAsBytes(&[_]i16{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 34, 40, 48, 60, 78, 100 });

/// Texts of the parts of `libboink_audio`: two sound systems of Linux and an error of the mixer.
const mixer_texts = [_][]const u8{ "snd_pcm_open", "PulseAudio", "the buses of the mix are not right" };

/// Texts of the parts of `libboink_packs`.
const packs_texts = [_][]const u8{ "the picture is cut off", "not a PNG or a JPEG" };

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

/// In an app whose folder has `media`: the sound, once decoded and once as a stream, then the picture.
fn load(io: Io, media: [:0]const u8, sound: []const u8, picture: []const u8) ![3]api.Answer {
    const library = dlopen(media.ptr, 2) orelse {
        std.debug.print("{s}\n", .{dlerror() orelse "?"});
        return error.NoLibrary;
    };
    const t: *const api.Api = @ptrCast(@alignCast(dlsym(library, "boink_media_api") orelse return error.NoTable));
    const app: App = .{ .t = t, .s = t.start(&.{ .wake = wake, .silent = 1 }) orelse return error.NoService, .io = io };
    const file = try app.call(143, 1, "\tmark", sound);
    const mixer = try app.call(153, 0, "mark", "");
    var text: [64]u8 = undefined;
    const image = try app.call(143, 1, "\tmark", picture);
    const pixels = try app.call(144, image.num, try std.mem.print(&text, "0 {d} {d} picture", .{ picture.len, picture.len }), "");
    if (mixer.status != 200) return .{ mixer, mixer, pixels };
    var out: [3]api.Answer = .{ .{}, .{}, pixels };
    for (out[0..2], [_]u8{ 1, 2 }) |*o, mode| {
        o.* = try app.call(154, file.num, try std.mem.print(&text, "0 {d} {d} raw\t{d}", .{ sound.len, sound.len, mode }), "");
    }
    return out;
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    const cwd = Io.Dir.cwd();
    const answer = try cwd.readFileAlloc(io, args[5], a, .limited(1 << 20));
    if (std.mem.readInt(u32, answer[0..4], .little) != 2) return error.NoOpusSound;
    const ns = std.mem.readInt(u64, answer[4..12], .little);
    const sound = answer[16 + std.mem.readInt(u32, answer[12..16], .little) ..];

    // Each folder has its own copy, because the loader opens a file only once.
    const top = std.fs.path.dirname(args[1]).?;
    const media = try cwd.readFileAlloc(io, args[1], a, .limited(64 << 20));
    const packs = try cwd.readFileAlloc(io, args[2], a, .limited(64 << 20));
    const picture = try cwd.readFileAlloc(io, args[6], a, .limited(1 << 20));
    const audio = try cwd.readFileAlloc(io, args[3], a, .limited(64 << 20));
    const opus = try cwd.readFileAlloc(io, args[4], a, .limited(64 << 20));
    if (std.mem.indexOf(u8, opus, bands) == null) return error.OpusHasNoBands;
    for ([_][]const u8{ media, packs, audio }) |x| if (std.mem.indexOf(u8, x, bands) != null) return error.OpusIsElsewhere;
    for (mixer_texts) |text| {
        if (std.mem.indexOf(u8, audio, text) == null) return error.AudioHasNoMixer;
        for ([_][]const u8{ media, packs }) |x| if (std.mem.indexOf(u8, x, text) != null) return error.MixerIsElsewhere;
    }
    for (packs_texts) |text| {
        if (std.mem.indexOf(u8, packs, text) == null) return error.PacksHasNoPictures;
        for ([_][]const u8{ media, audio }) |x| if (std.mem.indexOf(u8, x, text) != null) return error.PacksIsElsewhere;
    }
    const work = try std.mem.print(try a.alloc(u8, 4096), "{s}/pair", .{top});
    defer cwd.deleteTree(io, work) catch {};
    const Case = struct { name: []const u8, packs: bool = true, audio: bool = true, opus: bool = false, want: u16, text: []const u8 = "" };
    for ([_]Case{
        .{ .name = "saves", .packs = false, .audio = false, .want = 3, .text = "libboink_audio" },
        // The decoder alone is of no use.
        .{ .name = "no-mixer", .audio = false, .opus = true, .want = 3, .text = "libboink_audio" },
        .{ .name = "no-packs", .packs = false, .opus = true, .want = 200 },
        .{ .name = "no-opus", .want = 9, .text = "libboink_opus" },
        .{ .name = "all", .opus = true, .want = 200 },
    }) |case| {
        const dir = try std.fs.path.join(a, &.{ work, case.name });
        try cwd.createDirPath(io, dir);
        for ([_]struct { bool, []const u8, []const u8 }{
            .{ true, "libboink_media.so", media },
            .{ case.packs, "libboink_packs.so", packs },
            .{ case.audio, "libboink_audio.so", audio },
            .{ case.opus, "libboink_opus.so", opus },
        }) |f| if (f[0]) try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ dir, f[1] }), .data = f[2] });
        for (try load(io, try std.fs.path.joinZ(a, &.{ dir, "libboink_media.so" }), sound, picture), 0..) |got, i| {
            errdefer std.debug.print("{s}: status {d}, {s}\n", .{ case.name, got.status, textOf(got) });
            if (i == 2) {
                const want: u16 = if (case.packs) 200 else 3;
                if (got.status != want or !case.packs and std.mem.indexOf(u8, textOf(got), "libboink_packs") == null) return error.OtherPicture;
                if (case.packs and got.body_len != 256) return error.OtherPicture;
                continue;
            }
            if (got.status != case.want or std.mem.indexOf(u8, textOf(got), case.text) == null) return error.OtherAnswer;
            if (got.status != 200) continue;
            const said = try std.fmt.parseInt(u64, textOf(got)[0..std.mem.indexOfScalar(u8, textOf(got), '\t').?], 10);
            // A frame of 8 kHz.
            if (@abs(@as(i64, @intCast(said)) - @as(i64, @intCast(ns))) > 125_000) return error.WrongLength;
        }
    }
}
