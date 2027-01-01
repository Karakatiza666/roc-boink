//! Tests of media.zig: each kind as a host calls it, with a GPU service that stores what it gets.

const std = @import("std");
const media = @import("media.zig");
const api = @import("api.zig");
const image = @import("image.zig");
const files = @import("files.zig");
const pack = @import("pack");
const sys = @import("sys.zig");
const audio_api = @import("audio_api.zig");
const packs_api = @import("packs_api.zig");
const Audio = @import("audio.zig").Audio;
const Service = media.Service;
const Answer = media.Answer;
const testing = std.testing;
const gpa = testing.allocator;

const ramp = @embedFile("testdata/ramp.png");
const ramp_rgba = @embedFile("testdata/ramp.png.rgba");
const digits = @embedFile("testdata/digits.deflate");
const tone = @embedFile("testdata/tone.ogg");
const quiet_bus = "";

fn theAudio() ?*const audio_api.Api {
    return &@import("audio_export.zig").table;
}

fn noAudio() ?*const audio_api.Api {
    return null;
}

fn noPacks() ?*const packs_api.Api {
    return null;
}

/// A host with a folder of files and a folder for saves.
const Host = struct {
    tmp: testing.TmpDir,
    assets: []u8,
    saves: []u8,
    s: *Service,
    wakes: std.atomic.Value(u32) = .init(0),

    const Setup = struct { paced: bool = false, saves: bool = true, assets: bool = true, audio: bool = true, packs: bool = true };

    fn init(setup: Setup) !*Host {
        files.findPacks = if (setup.packs) &files.packsOfTest else &noPacks;
        const h = try gpa.create(Host);
        h.* = .{ .tmp = testing.tmpDir(.{}), .assets = undefined, .saves = undefined, .s = undefined };
        const io = testing.io;
        try h.tmp.dir.createDirPath(io, "assets/art");
        try h.tmp.dir.writeFile(io, .{ .sub_path = "assets/art/ramp.png", .data = ramp });
        try h.tmp.dir.writeFile(io, .{ .sub_path = "assets/tone.ogg", .data = tone });
        try h.tmp.dir.writeFile(io, .{ .sub_path = "assets/empty", .data = "" });
        try h.tmp.dir.writeFile(io, .{ .sub_path = "secret", .data = "secret" });
        h.assets = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}/assets", .{h.tmp.sub_path});
        h.saves = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}/saves", .{h.tmp.sub_path});
        h.s = try .start(.{
            .wake = &wake,
            .ctx = h,
            .assets = if (setup.assets) .{ .folder = h.assets } else .none,
            .saves = if (setup.saves) h.saves else null,
            .audio = .{ .silent = 1 },
            .find_audio = if (setup.audio) &theAudio else &noAudio,
            .paced = setup.paced,
        });
        return h;
    }

    fn deinit(h: *Host) void {
        h.s.stop();
        h.tmp.cleanup();
        gpa.free(h.assets);
        gpa.free(h.saves);
        gpa.destroy(h);
    }

    fn wake(ctx: ?*anyopaque, _: u64) callconv(.c) void {
        const h: *Host = @ptrCast(@alignCast(ctx.?));
        _ = h.wakes.fetchAdd(1, .monotonic);
    }

    fn wait(h: *Host, ticket: u64) !Answer {
        for (0..5000) |_| {
            if (h.s.take(ticket)) |a| return a;
            sys.sleepMs(2);
        }
        return error.TestNoAnswer;
    }

    fn statusOf(h: *Host, ticket: u64) !u16 {
        const a = try h.wait(ticket);
        defer a.deinit();
        return a.status;
    }

    fn call(h: *Host, kind: u32, num: u64, text: []const u8, body: []const u8) !Answer {
        return h.wait(try h.s.submit(kind, num, text, body, 7));
    }

    fn expect(h: *Host, status: u16, part: []const u8, kind: u32, num: u64, text: []const u8, body: []const u8) !void {
        const a = try h.call(kind, num, text, body);
        defer a.deinit();
        errdefer std.debug.print("kind {d} {s}: {d} {s}\n", .{ kind, text, a.status, a.text });
        try testing.expectEqual(status, a.status);
        try testing.expect(std.mem.indexOf(u8, a.text, part) != null);
    }

    fn open(h: *Host, path: []const u8) !u64 {
        var buf: [200]u8 = undefined;
        const a = try h.call(143, 0, try std.fmt.bufPrint(&buf, "{s}\tmark", .{path}), "");
        defer a.deinit();
        try testing.expectEqual(200, a.status);
        return a.num;
    }

    fn give(h: *Host, bytes: []const u8) !u64 {
        const a = try h.call(143, 1, "\tmark", bytes);
        defer a.deinit();
        try testing.expectEqual(200, a.status);
        return a.num;
    }

    fn openFiles(h: *Host) usize {
        h.s.lock.lock();
        defer h.s.lock.unlock();
        return h.s.files.count();
    }
};

test "open files, slices, pictures and close" {
    const h = try Host.init(.{});
    defer h.deinit();
    const a = try h.call(143, 0, "art/ramp.png\tmark", "");
    try testing.expectEqualStrings(std.fmt.comptimePrint("{d}", .{ramp.len}), a.text);
    a.deinit();
    const f = a.num;
    const again = try h.open("art/ramp.png");
    try testing.expect(f != again);
    try testing.expectEqual(1, h.s.paths.count());
    h.s.tell(147, f, "");
    h.s.tell(147, f, "");
    try h.expect(9, "stale or wrong file", 144, f, "0 1 1 raw", "");

    const head = try h.call(144, again, "1 3 3 raw", "");
    defer head.deinit();
    try testing.expectEqualStrings("PNG", head.body);
    const picture = try h.call(144, again, std.fmt.comptimePrint("0 {d} 0 picture", .{ramp.len}), "");
    defer picture.deinit();
    try testing.expectEqual(8 << 32 | 8, picture.num);
    try testing.expectEqualSlices(u8, ramp_rgba, picture.body);
    h.s.tell(147, again, "");
    try testing.expectEqual(0, h.s.paths.count());

    const packed_ = try h.give(digits);
    const text = try h.call(144, packed_, std.fmt.comptimePrint("0 {d} 48 deflate", .{digits.len}), "");
    defer text.deinit();
    try testing.expectEqual(200, text.status);
    try testing.expectEqualStrings("0123456789ABCDEF" ++ "0123456789ABCDEF" ++ "0123456789ABCDEF", text.body);
    const none = try h.call(144, try h.open("empty"), "0 0 0 raw", "");
    defer none.deinit();
    try testing.expect(none.status == 200 and none.body.len == 0);
}

test "files and slices that are not there" {
    const h = try Host.init(.{});
    defer h.deinit();
    try h.expect(7, "art/none.png", 143, 0, "art/none.png\tmark", "");
    try h.expect(7, "art", 143, 0, "art\tmark", "");
    for ([_][]const u8{ "../secret", "art/../../secret", "/etc/passwd", "", "art//ramp.png", "C:/x", "a\\b", "a\tb" }) |path| {
        var buf: [60]u8 = undefined;
        try h.expect(9, "is not a path in assets/", 143, 0, try std.fmt.bufPrint(&buf, "{s}\tmark", .{path}), "");
    }
    const f = try h.give("0123456789");
    for ([_][]const u8{ "", "0 1 1", "0 11 11 raw", "11 0 0 raw", "0 2 1 raw", "0 1 9999 deflate", "0 1 1 zip", "18446744073709551615 2 2 raw" }) |slice| {
        try h.expect(9, "slice", 144, f, slice, "");
    }
    try h.expect(9, "deflate", 144, f, "0 10 20 deflate", "");
    try h.expect(9, "picture: ", 144, f, "0 10 0 picture", "");
    const webp = try h.give("RIFF\x10\x00\x00\x00WEBPVP8 0000000000000000");
    try h.expect(3, "picture: ", 144, webp, "0 32 0 picture", "");
    try h.expect(3, "no kind", 148, f, "", "");
    const no_assets = try Host.init(.{ .assets = false });
    defer no_assets.deinit();
    try no_assets.expect(7, "tone.ogg", 143, 0, "tone.ogg\tmark", "");
}

const FakeApk = struct {
    opened: std.atomic.Value(i32) = .init(0),

    fn open(ctx: ?*anyopaque, path: [*]const u8, len: usize, size: *u64) callconv(.c) ?*anyopaque {
        const self: *FakeApk = @ptrCast(@alignCast(ctx.?));
        if (!std.mem.eql(u8, path[0..len], "in.apk")) return null;
        _ = self.opened.fetchAdd(1, .monotonic);
        size.* = 100;
        return ctx;
    }
    fn read(_: ?*anyopaque, _: *anyopaque, at: u64, out: [*]u8, n: usize) callconv(.c) u32 {
        if (at >= 50) return 0;
        @memset(out[0..n], 'a');
        return 1;
    }
    fn close(ctx: ?*anyopaque, _: *anyopaque) callconv(.c) void {
        const self: *FakeApk = @ptrCast(@alignCast(ctx.?));
        _ = self.opened.fetchSub(1, .monotonic);
    }
};

test "files that the host opens" {
    const h = try Host.init(.{});
    defer h.deinit();
    var apk: FakeApk = .{};
    h.s.options.assets = .{ .opener = .{ .ctx = &apk, .open = &FakeApk.open, .read = &FakeApk.read, .close = &FakeApk.close } };
    const f = try h.open("in.apk");
    const a = try h.call(144, f, "10 3 3 raw", "");
    defer a.deinit();
    try testing.expectEqualStrings("aaa", a.body);
    try h.expect(0, "cannot be read", 144, f, "60 3 3 raw", "");
    try h.expect(7, "other", 143, 0, "other\tmark", "");
    try testing.expectEqual(1, apk.opened.raw);
    h.s.tell(147, f, "");
    try testing.expectEqual(0, apk.opened.raw);
}

test "a canceled call gets the answer 2, and what it made is closed" {
    const h = try Host.init(.{});
    defer h.deinit();
    h.s.hold(true);
    const waits = try h.s.submit(143, 0, "tone.ogg\tmark", "", 7);
    h.s.cancel(waits);
    h.s.cancel(waits);
    try testing.expectEqual(1, h.wakes.raw);
    const a = h.s.take(waits).?;
    try testing.expectEqual(2, a.status);
    try testing.expect(h.s.take(waits) == null);
    h.s.cancel(waits);
    h.s.hold(false);

    // It has its answer, but the host has not taken it.
    const ready = try h.s.submit(143, 0, "tone.ogg\tmark", "", 7);
    while (h.wakes.load(.monotonic) < 2) sys.sleepMs(1);
    try testing.expectEqual(1, h.openFiles());
    h.s.cancel(ready);
    try testing.expectEqual(0, h.openFiles());
    try testing.expectEqual(2, h.s.take(ready).?.status);
    try testing.expectEqual(2, h.wakes.raw);
    try testing.expectEqual(0, h.s.jobs.count());
}

test "changed files" {
    const h = try Host.init(.{});
    defer h.deinit();
    const old = try h.open("tone.ogg");
    try testing.expect(!h.s.changed("tone.ogg"));
    try h.tmp.dir.deleteFile(testing.io, "assets/tone.ogg");
    try h.tmp.dir.writeFile(testing.io, .{ .sub_path = "assets/tone.ogg", .data = "new" });
    const new = try h.open("tone.ogg");
    try h.expect(200, "", 144, old, "0 100 100 raw", "");
    try h.expect(200, "", 144, new, "0 3 3 raw", "");
    try h.expect(9, "past the end", 144, new, "0 100 100 raw", "");
    h.s.tell(147, old, "");
    try testing.expectEqual(1, h.s.paths.count());

    const first = try h.s.submit(146, 0, "", "", 7);
    while (!h.s.changed("a.png\nb.png")) sys.sleepMs(1);
    const a = try h.wait(first);
    defer a.deinit();
    try testing.expectEqualStrings("a.png\nb.png", a.text);
    // Between two calls of the task.
    try testing.expect(h.s.changed("c"));
    try testing.expect(h.s.changed("d\nc"));
    const both = try h.call(146, 0, "", "");
    defer both.deinit();
    try testing.expectEqualStrings("c\nd", both.text);
    const canceled = try h.s.submit(146, 0, "", "", 7);
    h.s.cancel(canceled);
    try testing.expectEqual(2, (try h.wait(canceled)).status);
    h.s.endScope(7);
    try testing.expect(!h.s.changed("e"));
}

test "two tasks get each changed file once, also when one of them is busy" {
    const h = try Host.init(.{});
    defer h.deinit();
    const Task = struct {
        h: *Host,
        scope: u64,

        fn ask(t: @This()) !u64 {
            return t.h.s.submit(146, 0, "", "", t.scope);
        }

        fn expect(t: @This(), ticket: u64, paths: []const u8) !void {
            const a = try t.h.wait(ticket);
            defer a.deinit();
            try testing.expectEqual(200, a.status);
            try testing.expectEqualStrings(paths, a.text);
        }

        fn waiting(t: @This(), count: usize) !void {
            for (0..5000) |_| {
                t.h.s.lock.lock();
                const there = t.h.s.waiting.items.len;
                t.h.s.lock.unlock();
                if (there == count) return;
                sys.sleepMs(1);
            }
            return error.TestUnexpectedResult;
        }
    };
    const packs: Task = .{ .h = h, .scope = 7 };
    const levels: Task = .{ .h = h, .scope = 8 };

    // Both wait.
    const both = [2]u64{ try packs.ask(), try levels.ask() };
    try packs.waiting(2);
    try testing.expect(h.s.changed("a\nb"));
    try packs.expect(both[0], "a\nb");
    try levels.expect(both[1], "a\nb");

    // One is busy with its last change. The other reads two changes in that time.
    for ([_][]const u8{ "c", "d" }) |path| {
        const ticket = try packs.ask();
        try packs.waiting(1);
        try testing.expect(h.s.changed(path));
        try packs.expect(ticket, path);
    }
    try levels.expect(try levels.ask(), "c\nd");

    // Neither has a path twice.
    const again = [2]u64{ try packs.ask(), try levels.ask() };
    try packs.waiting(2);
    try testing.expect(h.s.changed("e"));
    try packs.expect(again[0], "e");
    try levels.expect(again[1], "e");

    // A call that ends before the host takes its answer gives the paths to the next one.
    const ended = try packs.ask();
    try packs.waiting(1);
    try testing.expect(h.s.changed("f"));
    h.s.cancel(ended);
    try testing.expectEqual(2, (try h.wait(ended)).status);
    try packs.expect(try packs.ask(), "f");
    try levels.expect(try levels.ask(), "f");

    // A task that ends takes only its own paths with it.
    try testing.expect(h.s.changed("g"));
    h.s.endScope(7);
    try levels.expect(try levels.ask(), "g");
    h.s.endScope(8);
    try testing.expect(!h.s.changed("h"));
}

test "sounds" {
    const h = try Host.init(.{});
    defer h.deinit();
    const f = try h.open("tone.ogg");
    const all = std.fmt.comptimePrint("0 {d} {d} raw\t0", .{ tone.len, tone.len });
    try h.expect(3, "no Audio.open! before", 154, f, all, "");
    try testing.expectEqual([5]u32{ 0, 0, 0, 0, 0 }, h.s.audioState(1));
    h.s.tell(156, media.audio_port, "early");
    try h.expect(9, "the buses of the mix are not right", 153, 0, "mark", "abcd");
    const port = try h.call(153, 0, "mark", quiet_bus);
    try testing.expect(port.status == 200 and port.num == 0x80000001);
    try h.expect(200, "", 153, 0, "mark", quiet_bus);
    try h.expect(9, "other buses", 153, 0, "mark", "abcd");
    try testing.expectEqual(2, h.s.audioState(sys.nowNs())[0]);

    const mixer: *Audio = @ptrCast(@alignCast(h.s.audio.raw.?));
    const posted = mixer.queue.written.raw;
    h.s.tell(156, 5, "none");
    try testing.expectEqual(posted, mixer.queue.written.raw);
    h.s.tell(156, media.audio_port, "\x01\x00\x00\x00");
    try testing.expect(posted < mixer.queue.written.raw);

    const clip = try h.call(154, f, all, "");
    defer clip.deinit();
    try testing.expectEqual(200, clip.status);
    try testing.expect(clip.num != 0 and std.mem.endsWith(u8, clip.text, "\t2"));
    try h.expect(9, "a picture is no sound", 154, f, "0 9 0 picture\t0", "");
    try h.expect(9, "stale or wrong file", 154, 99, all, "");
    try h.expect(9, "", 154, f, "0 9 9 raw\t0", "");
    h.s.tell(155, clip.num, "");
    h.s.tell(155, clip.num, "");
    h.s.tell(155, 1 << 40, "");
    h.s.hide(true);
    h.s.hide(false);
    // A load that is canceled after its answer frees the clip.
    const before = h.wakes.raw;
    const loaded = try h.s.submit(154, f, all, "", 7);
    while (h.wakes.load(.monotonic) == before) sys.sleepMs(1);
    h.s.cancel(loaded);
    for (0..500) |_| {
        mixer.clips_lock.lock();
        const left = mixer.clip_count;
        mixer.clips_lock.unlock();
        if (left == 0) break;
        sys.sleepMs(5);
    } else return error.TestClipStays;
}

test "an app without libboink_audio has files, pictures and saves, and says what a sound needs" {
    const h = try Host.init(.{ .audio = false });
    defer h.deinit();
    const f = try h.open("tone.ogg");
    try h.expect(3, "no libboink_audio", 153, 0, "mark", quiet_bus);
    try h.expect(3, "no Audio.open! before", 154, f, std.fmt.comptimePrint("0 {d} {d} raw\t0", .{ tone.len, tone.len }), "");
    h.s.tell(156, media.audio_port, "early");
    h.s.tell(155, 1, "");
    h.s.hide(true);
    h.s.systemAudio(0);
    try testing.expectEqual([5]u32{ 0, 0, 0, 0, 0 }, h.s.audioState(1));
    try h.expect(200, "", 159, 1, "a\tmark", "one");
}

test "an app without libboink_packs has files, sounds and saves, and says what a picture needs" {
    const h = try Host.init(.{ .packs = false });
    defer h.deinit();
    const f = try h.open("art/ramp.png");
    const slice = std.fmt.comptimePrint("0 {d} {d} ", .{ ramp.len, ramp.len });
    try h.expect(3, "no libboink_packs", 144, f, slice ++ "picture", "");
    try h.expect(3, "no libboink_packs", 144, f, slice ++ "packed", "");
    const a = try h.call(144, f, slice ++ "raw", "");
    defer a.deinit();
    try testing.expectEqualStrings(ramp, a.body);
    try h.expect(200, "", 153, 0, "mark", quiet_bus);
    try h.expect(200, "", 159, 1, "a\tmark", "one");
}

test "saves" {
    const h = try Host.init(.{});
    defer h.deinit();
    try h.expect(7, "", 159, 0, "a\tmark", "");
    try h.expect(200, "", 159, 1, "a\tmark", "one");
    const a = try h.call(159, 0, "a\tmark", "");
    defer a.deinit();
    try testing.expectEqualStrings("one", a.body);
    try h.expect(200, "a\t3\t", 159, 3, "\tmark", "");
    try h.expect(6, "core.Saves: a name is 1 to 100 characters", 159, 1, "a/b\tmark", "");
    try h.expect(6, "core.Saves: a name is 1 to 100 characters", 159, 0, "a\tb\tmark", "");
    try h.expect(3, "core.Saves: no call 4", 159, 4, "a\tmark", "");
    try h.expect(200, "", 159, 2, "a\tmark", "");
    try h.expect(7, "", 159, 2, "a\tmark", "");
    const none = try Host.init(.{ .saves = false });
    defer none.deinit();
    try none.expect(3, "core.Saves", 159, 1, "a\tmark", "one");
}

test "a save is written also when its task or the app ends" {
    const h = try Host.init(.{});
    defer h.deinit();
    h.s.hold(true);
    for (0..20) |i| {
        var buf: [8]u8 = undefined;
        h.s.cancel(try h.s.submit(159, 1, "slot\tmark", try std.fmt.bufPrint(&buf, "{d}", .{i}), 7));
    }
    try testing.expect(!h.s.flush(20));
    // `stop` does not wait for `hold`.
    h.s.stop();
    h.s = try .start(.{ .wake = &Host.wake, .ctx = h, .saves = h.saves });
    const a = try h.call(159, 0, "slot\tmark", "");
    defer a.deinit();
    try testing.expectEqualStrings("19", a.body);
    _ = try h.s.submit(159, 1, "slot\tmark", "20", 7);
    try testing.expect(h.s.flush(10_000));
    try testing.expect(h.s.flush(0));
}

/// A GPU service with one texture (7), one buffer (8) and a thread that answers.
const Gpu = struct {
    host: *Host,
    lock: sys.Lock = .{},
    turn: sys.Cond = undefined,
    queue: std.ArrayList(Write) = .empty,
    answers: std.AutoHashMapUnmanaged(u64, struct { status: u16, text: []const u8 }) = .empty,
    /// What the texture and the buffer are.
    texture: []const u8 = "texture 8 8 4 2 4 1 17 Rgba8",
    /// The writes in their order: "TEXT LEN;".
    log: std.ArrayList(u8) = .empty,
    bytes: std.ArrayList(u8) = .empty,
    last: u64 = 0,
    largest: usize = 0,
    /// The writes that were not released.
    open: std.atomic.Value(i32) = .init(0),
    fail_at: u64 = 0,
    stands: bool = false,
    /// The last write that gets an answer.
    stand_after: u64 = std.math.maxInt(u64),
    /// `submit` gives no ticket.
    full: bool = false,
    ending: bool = false,
    strangers: u32 = 0,
    thread: sys.Thread = undefined,

    const Write = struct { ticket: u64, text: [80]u8, text_len: usize, body: []const u8, release: *const fn (?*anyopaque, u64) callconv(.c) void, ctx: ?*anyopaque, token: u64 };

    fn start(g: *Gpu, h: *Host) !void {
        g.* = .{ .host = h };
        g.turn.init();
        g.thread = try .spawn(Gpu, run, g);
        h.s.setGpu(g.door());
    }

    fn door(g: *Gpu) api.Gpu {
        return .{ .ctx = g, .submit_owned = &submit, .take = &take, .drop = &drop };
    }

    fn stop(g: *Gpu) void {
        g.host.s.setGpu(null);
        g.lock.lock();
        g.ending = true;
        g.turn.broadcast();
        g.lock.unlock();
        g.thread.join();
        for (g.queue.items) |w| w.release(w.ctx, w.token);
        g.queue.deinit(gpa);
        g.answers.deinit(gpa);
        g.log.deinit(gpa);
        g.bytes.deinit(gpa);
    }

    fn of(s: *anyopaque) *Gpu {
        return @ptrCast(@alignCast(s));
    }

    fn submit(s: *anyopaque, kind: u32, _: u64, text: [*]const u8, text_len: usize, body: [*]const u8, body_len: usize, _: u64, release: *const fn (?*anyopaque, u64) callconv(.c) void, ctx: ?*anyopaque, token: u64) callconv(.c) u64 {
        const g = of(s);
        std.debug.assert(kind == 145);
        g.lock.lock();
        defer g.lock.unlock();
        if (g.full) return 0;
        g.last += 1;
        var w: Write = .{ .ticket = g.last, .text = undefined, .text_len = text_len, .body = body[0..body_len], .release = release, .ctx = ctx, .token = token };
        @memcpy(w.text[0..text_len], text[0..text_len]);
        g.queue.append(gpa, w) catch unreachable;
        g.largest = @max(g.largest, g.queue.items.len);
        g.turn.broadcast();
        return g.last;
    }

    fn take(s: *anyopaque, ticket: u64, out: *api.Answer) callconv(.c) u32 {
        const g = of(s);
        g.lock.lock();
        defer g.lock.unlock();
        const a = g.answers.fetchRemove(ticket) orelse return 0;
        out.* = .{ .status = a.value.status, .text = @constCast(a.value.text.ptr), .text_len = a.value.text.len };
        return 1;
    }

    fn drop(_: *anyopaque, a: *api.Answer) callconv(.c) void {
        a.* = .{};
    }

    fn run(g: *Gpu) void {
        while (true) {
            g.lock.lock();
            while (!g.ending and (g.stands or g.queue.items.len == 0 or g.queue.items[0].ticket > g.stand_after)) g.turn.wait(&g.lock);
            if (g.ending) return g.lock.unlock();
            const w = g.queue.orderedRemove(0);
            const text = w.text[0..w.text_len];
            const about = std.mem.startsWith(u8, text, "about ");
            const status: u16 = if (w.ticket == g.fail_at) 11 else 200;
            const answer: []const u8 = if (status != 200) "lost" else if (!about) "" else if (std.mem.eql(u8, text, "about 7")) g.texture else if (std.mem.eql(u8, text, "about 8")) "buffer 3000003" else "none";
            if (!about) {
                g.log.print(gpa, "{s} {d};", .{ text, w.body.len }) catch unreachable;
                g.bytes.appendSlice(gpa, w.body) catch unreachable;
            }
            g.answers.put(gpa, w.ticket, .{ .status = if (std.mem.eql(u8, answer, "none")) 9 else status, .text = answer }) catch unreachable;
            g.lock.unlock();
            w.release(w.ctx, w.token);
            if (!g.host.s.gpuAnswer(w.ticket)) g.strangers += 1;
        }
    }

    /// Check the writes since the last call, and forget them.
    fn expect(g: *Gpu, log: []const u8, bytes: ?[]const u8) !void {
        g.lock.lock();
        defer g.lock.unlock();
        try testing.expectEqualStrings(log, g.log.items);
        if (bytes) |b| try testing.expectEqualSlices(u8, b, g.bytes.items);
        g.log.clearRetainingCapacity();
        g.bytes.clearRetainingCapacity();
    }
};

const whole_ramp = std.fmt.comptimePrint("0 {d} 0 picture\t", .{ramp.len});

test "upload a picture and its smaller levels" {
    const h = try Host.init(.{});
    defer h.deinit();
    const f = try h.open("art/ramp.png");
    try h.expect(6, "", 145, f, whole_ramp ++ "rect 7 1 0 0 8 8 1", "");
    var g: Gpu = undefined;
    try g.start(h);
    defer g.stop();
    try h.expect(200, "", 145, f, whole_ramp ++ "rect 7 1 0 0 8 8 1", "");
    const two = try image.halve(gpa, ramp_rgba, 8, 8, false);
    defer gpa.free(two);
    const four = try image.halve(gpa, two, 4, 4, false);
    defer gpa.free(four);
    const eight = try image.halve(gpa, four, 2, 2, false);
    defer gpa.free(eight);
    const all = try std.mem.concat(gpa, u8, &.{ ramp_rgba, two, four, eight });
    defer gpa.free(all);
    try g.expect("rect 7 1 0 0 8 8 0 0 256;rect 7 1 0 0 4 4 0 1 64;rect 7 1 0 0 2 2 0 2 16;rect 7 1 0 0 1 1 0 3 4;", all);

    g.texture = "texture 16 16 1 1 4 1 16 Bgra8Srgb";
    try h.expect(200, "", 145, f, whole_ramp ++ "rect 7 0 8 0 8 8 0", "");
    const bgra = try gpa.dupe(u8, ramp_rgba);
    defer gpa.free(bgra);
    for (std.mem.bytesAsSlice([4]u8, bgra)) |*x| std.mem.swap(u8, &x[0], &x[2]);
    try g.expect("rect 7 0 8 0 8 8 0 0 256;", bgra);
    try testing.expectEqual(0, h.s.picture_bytes);
    try testing.expectEqual(0, g.strangers);
}

test "upload bytes in parts" {
    const h = try Host.init(.{});
    defer h.deinit();
    var g: Gpu = undefined;
    try g.start(h);
    defer g.stop();
    const large = try gpa.alloc(u8, 2_500_000);
    defer gpa.free(large);
    for (large, 0..) |*x, i| x.* = @truncate(i *% 31 >> 3);
    const f = try h.give(large);
    try h.expect(200, "", 145, f, "0 2500000 2500000 raw\trange 8 500000", "");
    try g.expect("range 8 500000 1048576;range 8 1548576 1048576;range 8 2597152 402848;", large);
    // Up to the end of the buffer, the length can be odd.
    try h.expect(200, "", 145, f, "1 3 3 raw\trange 8 3000000", "");
    // It ends one byte before the end of the buffer.
    try h.expect(9, "a multiple of 4", 145, f, "1 3 3 raw\trange 8 0", "");
    try g.expect("range 8 3000000 3;", large[1..4]);

    const levels = try h.give(&@as([84]u8, @splat(1)));
    try h.expect(200, "", 145, levels, "0 84 84 raw\tlevels 7 0 1 3", "");
    try g.expect("rect 7 0 0 0 4 4 0 1 64;rect 7 0 0 0 2 2 0 2 16;rect 7 0 0 0 1 1 0 3 4;", &@as([84]u8, @splat(1)));
    // Blocks of 4x4 texels go past the edge of the small levels.
    g.texture = "texture 8 8 4 2 16 4 17 Bc7";
    try h.expect(200, "", 145, levels, "0 48 48 raw\tlevels 7 0 1 3", "");
    try g.expect("rect 7 0 0 0 4 4 0 1 16;rect 7 0 0 0 4 4 0 2 16;rect 7 0 0 0 4 4 0 3 16;", null);
    // Rows of 1 MiB and more.
    g.texture = "texture 512 512 1 1 4 1 17 Rgba8";
    try h.expect(200, "", 145, f, "0 1048576 1048576 raw\trect 7 0 0 0 512 512 0", "");
    g.texture = "texture 512 1000 1 1 4 1 17 Rgba8";
    try h.expect(200, "", 145, f, "0 2048000 2048000 raw\trect 7 0 0 0 512 1000 0", "");
    try g.expect("rect 7 0 0 0 512 512 0 0 1048576;rect 7 0 0 0 512 512 0 0 1048576;rect 7 0 0 512 512 488 0 0 999424;", null);
    // Smaller levels of raw texels: four channels here, others in the GPU service.
    g.texture = "texture 2 1 2 1 4 1 17 Rgba8";
    const texels = try h.give(&.{ 0, 0, 0, 0, 2, 4, 6, 8 });
    try h.expect(200, "", 145, texels, "0 8 8 raw\trect 7 0 0 0 2 1 1", "");
    try g.expect("rect 7 0 0 0 2 1 0 0 8;rect 7 0 0 0 1 1 0 1 4;", &.{ 0, 0, 0, 0, 2, 4, 6, 8, 1, 2, 3, 4 });
    g.texture = "texture 2 2 2 1 2 1 17 Rg8";
    try h.expect(200, "", 145, texels, "0 8 8 raw\trect 7 0 0 0 2 2 1", "");
    try g.expect("rect 7 0 0 0 2 2 1 8;", null);
    g.texture = "texture 8 3 1 1 2 1 17 Rg8";
    const packed_ = try h.give(digits);
    try h.expect(200, "", 145, packed_, std.fmt.comptimePrint("0 {d} 48 deflate\trect 7 0 0 0 8 3 0", .{digits.len}), "");
    try g.expect("rect 7 0 0 0 8 3 0 0 48;", "0123456789ABCDEF" ++ "0123456789ABCDEF" ++ "0123456789ABCDEF");
}

test "upload packed slices" {
    const h = try Host.init(.{});
    defer h.deinit();
    var g: Gpu = undefined;
    try g.start(h);
    defer g.stop();
    var buf: [80]u8 = undefined;
    const text = "sixteen bytes of a buffer, twice; sixteen bytes of a buffer, twice; ";
    const words = try pack.packBytes(gpa, text);
    defer gpa.free(words);
    const f = try h.give(words);
    try h.expect(200, "", 145, f, try std.fmt.bufPrint(&buf, "0 {d} {d} packed\trange 8 4", .{ words.len, text.len }), "");
    try g.expect("range 8 4 68;", text);
    try h.expect(9, "damaged", 145, f, try std.fmt.bufPrint(&buf, "0 {d} {d} packed\trange 8 4", .{ words.len, text.len - 4 }), "");
    try testing.expect(!h.s.told_older);
    try h.expect(3, "older than the pack", 145, f, "1 9 68 packed\trange 8 4", "");
    // The log has had its line about the old library.
    try testing.expect(h.s.told_older);
    try h.expect(9, "68 bytes at 2999996", 145, f, try std.fmt.bufPrint(&buf, "0 {d} {d} packed\trange 8 2999996", .{ words.len, text.len }), "");

    // A picture becomes the blocks of the texture, or its texels.
    const rgba: [8 * 8 * 4]u8 = @splat(255);
    const white = try pack.packPicture(gpa, &rgba, 8, 8, 4, .colour, .quick);
    defer gpa.free(white);
    const p = try h.give(white);
    const slice = try std.fmt.bufPrint(&buf, "0 {d} 340 packed", .{white.len});
    var into: [120]u8 = undefined;
    for ([_][]const u8{ "Bc7Srgb", "Astc4x4", "Bc5", "EacRg11" }) |format| {
        var about: [60]u8 = undefined;
        g.texture = try std.fmt.bufPrint(&about, "texture 8 8 4 2 16 4 17 {s}", .{format});
        const running: std.atomic.Value(bool) = .init(false);
        const kind: pack.blocks.Format = switch (format[0]) {
            'A' => .astc,
            'E' => .eac_rg11,
            else => if (format[2] == '7') .bc7 else .bc5,
        };
        const blocks = try pack.texture.decode(pack.texture.NoThread, gpa, white, .{ .width = 8, .height = 8, .levels = 4 }, kind, &running);
        defer gpa.free(blocks);
        try h.expect(200, "", 145, p, try std.fmt.bufPrint(&into, "{s}\tlevels 7 1 0 4", .{slice}), "");
        try g.expect("rect 7 1 0 0 8 8 0 0 64;rect 7 1 0 0 4 4 0 1 16;rect 7 1 0 0 4 4 0 2 16;rect 7 1 0 0 4 4 0 3 16;", blocks);
    }
    // The size of the texture is that of the picture. The one of the slice is what an app says.
    try h.expect(9, "340 bytes for 84 bytes", 145, p, try std.fmt.bufPrint(&into, "{s}\tlevels 7 0 1 3", .{slice}), "");
    try h.expect(9, "levels 0+5 of 4", 145, p, try std.fmt.bufPrint(&into, "{s}\tlevels 7 0 0 5", .{slice}), "");
    g.texture = "texture 16 4 4 1 16 4 17 Bc7";
    try h.expect(9, "a picture of another size", 145, p, try std.fmt.bufPrint(&into, "0 {d} 344 packed\tlevels 7 0 0 4", .{white.len}), "");
    g.texture = "texture 8 8 4 1 4 1 17 Rgba8";
    try h.expect(200, "", 145, p, try std.fmt.bufPrint(&into, "{s}\tlevels 7 0 0 4", .{slice}), "");
    try g.expect("rect 7 0 0 0 8 8 0 0 256;rect 7 0 0 0 4 4 0 1 64;rect 7 0 0 0 2 2 0 2 16;rect 7 0 0 0 1 1 0 3 4;", &@as([340]u8, @splat(255)));
    try testing.expectEqual(0, h.s.picture_bytes);
}

test "uploads that do not fit" {
    const h = try Host.init(.{});
    defer h.deinit();
    var g: Gpu = undefined;
    try g.start(h);
    defer g.stop();
    const f = try h.give(&@as([400]u8, @splat(1)));
    for ([_]struct { []const u8, u16, []const u8 }{
        .{ "range 8 2", 9, "offset: a multiple of 4" },
        .{ "range 8 3000004", 9, "upload at 3000004" },
        .{ "range 8 2999996", 9, "256 bytes at 2999996 of 3000003" },
        .{ "range 8", 9, "upload into" },
        .{ "range 8 0 0", 9, "upload into" },
        .{ "range 4294967304 0", 9, "upload into" },
        .{ "about 7", 9, "upload into" },
        .{ "", 9, "upload into" },
        .{ "range 9 0", 9, "none" },
        .{ "range 7 0", 9, "stale or wrong handle" },
        .{ "rect 8 0 0 0 1 1 0", 9, "stale or wrong handle" },
        .{ "levels 7 2 0 1", 9, "layer 2 of 2" },
        .{ "levels 7 0 2 3", 9, "levels 2+3 of 4" },
        .{ "levels 7 0 0 0", 9, "levels 0+0 of 4" },
        .{ "levels 7 0 1 1", 9, "256 bytes for 64 bytes" },
        .{ "rect 7 0 0 0 9 8 0", 9, "of a 8x8 texture" },
        .{ "rect 7 0 4294967295 0 8 8 0", 9, "of a 8x8 texture" },
        .{ "rect 7 0 0 0 0 8 0", 9, "of a 8x8 texture" },
        .{ "rect 7 0 0 0 4 4 0", 9, "256 bytes for 64 bytes" },
        .{ "rect 7 0 0 0 4 4 1", 3, "mips of a part" },
    }) |case| {
        var buf: [80]u8 = undefined;
        try h.expect(case[1], case[2], 145, f, try std.fmt.bufPrint(&buf, "0 256 256 raw\t{s}", .{case[0]}), "");
    }
    g.texture = "texture 8 8 4 2 4 1 16 Rgba8";
    try h.expect(9, "usage Sampled", 145, f, "0 256 256 raw\trect 7 0 0 0 8 8 1", "");
    g.texture = "texture 8 8 4 2 16 4 17 Bc7";
    try h.expect(9, "not in blocks", 145, f, "0 256 256 raw\trect 7 0 0 0 6 8 0", "");
    try h.expect(3, "mips of a Bc7", 145, f, "0 64 64 raw\trect 7 0 0 0 8 8 1", "");
    const ramp_file = try h.open("art/ramp.png");
    try h.expect(9, "a picture into a Bc7", 145, ramp_file, whole_ramp ++ "rect 7 0 0 0 8 8 0", "");
    try h.expect(9, "a picture goes into a Rect", 145, ramp_file, whole_ramp ++ "levels 7 0 0 1", "");
    try h.expect(9, "a picture goes into a Rect", 145, ramp_file, whole_ramp ++ "range 8 0", "");
    g.texture = "texture 8 8 4 2 4 1 17 Rgba8";
    try h.expect(9, "a picture of 8x8 pixels into 4x4", 145, ramp_file, whole_ramp ++ "rect 7 0 0 0 4 4 0", "");
    try h.expect(9, "stale or wrong file", 145, 999, whole_ramp ++ "rect 7 0 0 0 8 8 0", "");
    try g.expect("", null);
    // The deflate stream of 48 bytes is damaged only after the first write could go out.
    const packed_ = try h.give(digits);
    try h.expect(9, "deflate", 145, packed_, std.fmt.comptimePrint("0 {d} 44 deflate\trange 8 0", .{digits.len}), "");
    // The answer of the GPU service comes through.
    g.fail_at = g.last + 3;
    const large = try h.give(try zeros(&g, 2_000_000));
    try h.expect(11, "lost", 145, large, "0 2000000 2000000 raw\trange 8 0", "");
    g.full = true;
    try h.expect(8, "", 145, large, "0 4 4 raw\trange 8 0", "");
    try testing.expectEqual(0, h.s.picture_bytes);
}

fn zeros(_: *Gpu, comptime n: usize) ![]const u8 {
    const S = struct {
        const bytes: [n]u8 = @splat(0);
    };
    return &S.bytes;
}

test "the budget of a frame" {
    const h = try Host.init(.{ .paced = true });
    defer h.deinit();
    var g: Gpu = undefined;
    try g.start(h);
    defer g.stop();
    const f = try h.give(&struct {
        const bytes: [3_000_000]u8 = @splat(0);
    }.bytes);
    // Four uploads of 3 MB: about 12 MB take three frames.
    const Sent = struct {
        fn count(x: *Gpu) u64 {
            sys.sleepMs(40);
            x.lock.lock();
            defer x.lock.unlock();
            return x.bytes.items.len;
        }
    };
    h.s.frame(0);
    var tickets: [4]u64 = undefined;
    for (&tickets) |*t| t.* = try h.s.submit(145, f, "0 3000000 3000000 raw\trange 8 0", "", 7);
    const mib = 1 << 20;
    const first = Sent.count(&g);
    try testing.expect(first >= 4 * mib and first < 5 * mib + mib / 8);
    // A list of 3 MB leaves 1 MB, less what the first frame took too much.
    h.s.frame(3 * mib);
    const second = Sent.count(&g);
    try testing.expect(second > first and second - first <= 2 * mib);
    // A canceled upload does not wait for a frame.
    h.s.cancel(tickets[3]);
    try testing.expectEqual(2, (try h.wait(tickets[3])).status);
    // A host that stops drawing does not stop the uploads.
    for (tickets[0..3]) |t| try testing.expectEqual(200, (try h.wait(t)).status);
    sys.sleepMs(100);
    try testing.expectEqual(9_000_000, Sent.count(&g));
}

test "a GPU service that stops, or stands, does not hold the host" {
    const h = try Host.init(.{});
    defer h.deinit();
    var g: Gpu = undefined;
    try g.start(h);
    const f = try h.open("art/ramp.png");
    g.lock.lock();
    g.stands = true;
    g.lock.unlock();
    const text = whole_ramp ++ "rect 7 1 0 0 8 8 1";
    const canceled = try h.s.submit(145, f, text, "", 7);
    const waits = try h.s.submit(145, f, text, "", 7);
    sys.sleepMs(30);
    h.s.cancel(canceled);
    try testing.expectEqual(2, (try h.wait(canceled)).status);
    try testing.expect(h.s.take(waits) == null);
    try testing.expect(!h.s.gpuAnswer(12345));
    h.s.setGpu(g.door());
    const large = try h.give(try zeros(&g, 8_000_000));
    g.texture = "texture 1000 2000 1 1 4 1 17 Rgba8";
    g.lock.lock();
    g.stands = false;
    g.turn.broadcast();
    g.lock.unlock();
    // 6 when it had begun with the old service. Else the new one has another texture for it.
    const second = try h.statusOf(waits);
    try testing.expect(second == 6 or second == 9);
    try h.expect(200, "", 145, large, "0 8000000 8000000 raw\trect 7 0 0 0 1000 2000 0", "");
    g.lock.lock();
    g.stand_after = g.last + 2;
    g.lock.unlock();
    const parts = try h.s.submit(145, large, "0 8000000 8000000 raw\trect 7 0 0 0 1000 2000 0", "", 7);
    sys.sleepMs(50);
    g.lock.lock();
    const sent = g.last;
    g.lock.unlock();
    // Another GPU service does not know the handles of the old one, so it gets no more parts.
    h.s.setGpu(g.door());
    try testing.expectEqual(6, try h.statusOf(parts));
    try testing.expectEqual(sent, g.last);
    const refused = try h.s.submit(145, f, text, "", 7);
    sys.sleepMs(20);
    g.stop();
    try testing.expectEqual(6, try h.statusOf(refused));
    try h.expect(6, "", 145, f, text, "");
}

test "many calls from four threads, canceled at any time" {
    const h = try Host.init(.{});
    defer h.deinit();
    var g: Gpu = undefined;
    try g.start(h);
    defer g.stop();
    const open = try h.call(153, 0, "mark", quiet_bus);
    try testing.expectEqual(200, open.status);
    const Caller = struct {
        h: *Host,
        seed: u64,
        failed: bool = false,

        fn run(c: *@This()) void {
            c.calls() catch {
                c.failed = true;
            };
        }

        fn calls(c: *@This()) !void {
            var prng: std.Random.DefaultPrng = .init(c.seed);
            const r = prng.random();
            for (0..80) |_| {
                const f = try c.h.open(if (r.boolean()) "art/ramp.png" else "tone.ogg");
                const all = std.fmt.comptimePrint("0 {d} {d} raw\t0", .{ tone.len, tone.len });
                const picture = whole_ramp ++ "rect 7 1 0 0 8 8 1";
                const t = switch (r.uintLessThan(u32, 6)) {
                    0 => try c.h.s.submit(144, f, "0 50 50 raw", "", c.seed),
                    1 => try c.h.s.submit(145, f, picture, "", c.seed),
                    2 => try c.h.s.submit(154, f, all, "", c.seed),
                    3 => try c.h.s.submit(159, 1, "x\tm", "value", c.seed),
                    4 => try c.h.s.submit(143, 0, "tone.ogg\tm", "", c.seed),
                    else => try c.h.s.submit(146, 0, "", "", c.seed),
                };
                c.h.s.tell(147, f, "");
                if (r.boolean()) sys.sleepMs(r.uintLessThan(u32, 3));
                _ = c.h.s.changed("tone.ogg");
                if (r.boolean()) c.h.s.cancel(t);
                const a = try c.h.wait(t);
                if (a.status == 200 and a.num != 0) c.h.s.tell(if (std.mem.indexOfScalar(u8, a.text, '\t') != null) 155 else 147, a.num, "");
                a.deinit();
            }
            c.h.s.endScope(c.seed);
        }
    };
    var callers: [4]Caller = undefined;
    var threads: [4]sys.Thread = undefined;
    for (&callers, &threads, 1..) |*c, *t, seed| {
        c.* = .{ .h = h, .seed = seed };
        t.* = try .spawn(Caller, Caller.run, c);
    }
    for (threads) |t| t.join();
    for (callers) |c| try testing.expect(!c.failed);
    // The threads can still finish canceled calls.
    for (0..500) |_| {
        h.s.lock.lock();
        const left = h.s.jobs.count() + h.s.loads.items.len + h.s.uploads.items.len + h.s.writes.items.len + h.s.waiting.items.len;
        const files_left = h.s.files.count();
        h.s.lock.unlock();
        if (left == 0 and files_left == 0) break;
        sys.sleepMs(4);
    } else return error.TestLeftOver;
    try testing.expectEqual(0, h.s.paths.count());
    try testing.expectEqual(0, h.s.watchers.count());
    try testing.expectEqual(0, g.strangers);
}

test {
    _ = files;
}
