//! The kinds 143 to 147, 153 to 156 and 159 of packages/core (Asset.roc, Audio.roc, Saves.roc) for
//! native hosts: files, pictures, uploads, sounds and saves. The answers are those of assets.js,
//! audio.js and saves.js in platforms/web/www/. api.zig has the rules for a host.
//!
//! No call of a host waits for a disk or a device, except `stop` and `flush`.
//!
//! | Thread | Work |
//! | --- | --- |
//! | loader, two | opens files, inflates, decodes pictures and packed slices, opens the mixer and loads clips |
//! | uploader | kind 145 in parts, within the budget of the frame |
//! | saver | kind 159, one call after the other |
//!
//! The mixer and the decoders of sounds are in `libboink_audio` (audio.zig), which has threads of its own. The decoders of
//! packed slices and pictures are in `libboink_packs` (packs_export.zig).
//!
//! A thread starts with the first job for it.

const std = @import("std");
const api = @import("api.zig");
const files = @import("files.zig");
const image = @import("image.zig");
const pack = @import("pack");
const saves_zig = @import("saves.zig");
const audio_api = @import("audio_api.zig");
const packs_api = @import("packs_api.zig");
const find = @import("find.zig");
const sys = @import("sys.zig");
const gpa = sys.heap;

const no_packs = "this app has no libboink_packs. `boink build` puts it beside the program of an app that calls Asset.open!";

/// The port of `Audio.send!`.
pub const audio_port = 0x8000_0001;

const frame_bytes = 4 << 20;
const least_bytes = 1 << 18;
/// The most bytes of one write to the GPU.
const part_bytes = 1 << 20;
/// The writes that the GPU thread can have at once.
const window = 4;
/// The decoded pictures and packed slices that can wait for their upload. One larger picture can still pass.
const max_waiting_pictures = 256 << 20;
/// A host that called `frame` in this time draws, so an upload waits for its next frame.
const drawing_ms = 100;
/// The length of a frame of a host that does not draw.
const idle_frame_ms = 17;

pub const Answer = struct {
    status: u16,
    num: u64 = 0,
    text: []u8 = &.{},
    body: []u8 = &.{},

    /// Without memory for the text there is none.
    fn say(status: u16, comptime fmt: []const u8, args: anytype) Answer {
        return .{ .status = status, .text = std.fmt.allocPrint(gpa, fmt, args) catch &.{} };
    }

    pub fn deinit(a: Answer) void {
        gpa.free(a.text);
        gpa.free(a.body);
    }
};

pub const Options = struct {
    wake: *const fn (ctx: ?*anyopaque, ticket: u64) callconv(.c) void,
    ctx: ?*anyopaque = null,
    assets: union(enum) { none, folder: []const u8, opener: files.Opener } = .none,
    /// The folder of the saves. Null: 159 answers 3.
    saves: ?[]const u8 = null,
    audio: audio_api.Options = .{},
    /// `libboink_audio`, or null. A test gives the table of audio_export.zig.
    find_audio: *const fn () ?*const audio_api.Api = find.Library(audio_api, "boink_audio").table,
    /// False: an upload does not wait for frames. For spec hosts.
    paced: bool = true,
};

const Queue = std.ArrayList(*Job);

/// The bytes of a slice, or the blocks of its picture.
const Unpack = union(enum) { bytes, blocks: struct { shape: packs_api.Shape, format: packs_api.Format } };

/// 4 bytes for each pixel, the top row first.
const Picture = struct { width: u32, height: u32, rgba: []u8 };

const Job = struct {
    ticket: u64,
    kind: u32,
    num: u64,
    text: []u8,
    body: []u8,
    scope: u64,
    /// The file that `num` named when the call came. A `close!` after it does no harm.
    source: ?*files.Source = null,
    /// Of an upload: the picture, after a loader has decoded it.
    picture: ?Picture = null,
    /// Of the upload of a packed slice, after the uploader has asked for the texture: what a loader makes.
    unpack: ?Unpack = null,
    /// And then what it made. `source` has these bytes.
    unpacked: ?files.Slice = null,
    /// Its task was canceled.
    stop: std.atomic.Value(bool) = .init(false),

    // Under the lock of the service.
    /// The table of the service, and the thread or queue that has it.
    users: u32 = 2,
    answer: ?Answer = null,
};

const older_host = "this host is older than the pack";

/// The files that `open!` gave for one path. They share its bytes.
const Shared = struct {
    path: []u8,
    source: *files.Source,
    users: u32,
    /// The next `open!` takes it. False after the file changed.
    listed: bool,
};

const File = struct { source: *files.Source, shared: ?*Shared };

pub const Service = struct {
    options: Options,
    told_older: bool = false,
    lock: sys.Lock = .{},
    /// For every change of the fields under `lock` that a thread waits for.
    turn: sys.Cond = undefined,
    ending: bool = false,
    held: bool = false,
    threads: [4]?sys.Thread = @splat(null),
    jobs: std.AutoHashMapUnmanaged(u64, *Job) = .empty,
    last_ticket: u64 = 0,
    loads: Queue = .empty,
    uploads: Queue = .empty,
    /// The jobs of the saver. `saves_left` counts the one that runs too.
    writes: Queue = .empty,
    saves_left: u32 = 0,

    files: std.AutoHashMapUnmanaged(u64, File) = .empty,
    last_file: u64 = 0,
    paths: std.StringHashMapUnmanaged(*Shared) = .empty,

    /// Kind 146: the scopes that read changed paths, each with those that it has not read, one on each line,
    /// and the calls that wait.
    watchers: std.AutoHashMapUnmanaged(u64, std.ArrayList(u8)) = .empty,
    waiting: Queue = .empty,

    budget: Budget = .{},
    picture_bytes: u64 = 0,
    gpu: Door = .{},

    saves: saves_zig.Saves,
    opening: sys.Lock = .{},
    layout: []u8 = &.{},
    /// The table of `audio`, from before `audio` has its value.
    sound: *const audio_api.Api = undefined,
    audio: std.atomic.Value(?*anyopaque) = .init(null),
    hidden: std.atomic.Value(bool) = .init(false),

    /// The strings of `options` stay with the caller until `stop` returns.
    pub fn start(options: Options) error{OutOfMemory}!*Service {
        const s = try gpa.create(Service);
        s.* = .{ .options = options, .saves = .{ .gpa = gpa, .folder = options.saves } };
        s.turn.init();
        s.gpu.turn.init();
        return s;
    }

    /// Finishes the saves that were asked for, and drops all other jobs. No other call may run or
    /// follow. The host must not take `gpuAnswer` for its GPU any more.
    pub fn stop(s: *Service) void {
        s.setGpu(null);
        s.lock.lock();
        s.ending = true;
        var it = s.jobs.valueIterator();
        while (it.next()) |j| j.*.stop.store(true, .monotonic);
        s.turn.broadcast();
        s.lock.unlock();
        for (s.threads) |t| if (t) |thread| thread.join();
        if (s.audio.raw) |a| s.sound.close(a);

        for ([_]*Queue{ &s.loads, &s.uploads, &s.waiting }) |q| {
            for (q.items) |j| s.unuse(j);
            q.deinit(gpa);
        }
        s.writes.deinit(gpa);
        it = s.jobs.valueIterator();
        while (it.next()) |j| s.unuse(j.*);
        s.jobs.deinit(gpa);
        var open_files = s.files.valueIterator();
        while (open_files.next()) |f| s.leave(f.*);
        s.files.deinit(gpa);
        s.paths.deinit(gpa);
        var news = s.watchers.valueIterator();
        while (news.next()) |x| x.deinit(gpa);
        s.watchers.deinit(gpa);
        gpa.free(s.layout);
        gpa.destroy(s);
    }

    // ------------------------------------------------------------ jobs

    /// The ticket of a call that waits. The bytes are copied.
    pub fn submit(s: *Service, kind: u32, num: u64, text: []const u8, body: []const u8, scope: u64) error{OutOfMemory}!u64 {
        const j = try gpa.create(Job);
        j.* = .{ .ticket = 0, .kind = kind, .num = num, .text = &.{}, .body = &.{}, .scope = scope };
        errdefer free(j);
        j.text = try gpa.dupe(u8, text);
        j.body = try gpa.dupe(u8, body);

        s.lock.lock();
        defer s.lock.unlock();
        const queue = if (kind == 159) &s.writes else if (kind == 145 and !isPicture(text)) &s.uploads else &s.loads;
        if (!s.startThreads(queue)) return error.OutOfMemory;
        try queue.ensureUnusedCapacity(gpa, 1);
        try s.jobs.ensureUnusedCapacity(gpa, 1);
        if (kind == 144 or kind == 145 or kind == 154) if (s.files.get(num)) |f| {
            j.source = f.source.hold();
        };
        if (kind == 159) s.saves_left += 1;
        s.last_ticket += 1;
        j.ticket = s.last_ticket;
        s.jobs.putAssumeCapacity(j.ticket, j);
        queue.appendAssumeCapacity(j);
        s.turn.broadcast();
        return j.ticket;
    }

    /// Start the threads of a queue at its first job. False: it has none. With `lock` held.
    fn startThreads(s: *Service, queue: *Queue) bool {
        const threads = if (queue == &s.loads) s.threads[0..2] else if (queue == &s.uploads) s.threads[2..3] else s.threads[3..4];
        for (threads) |*t| if (t.* == null) {
            t.* = (if (queue == &s.loads)
                sys.Thread.spawn(Service, loadJobs, s)
            else if (queue == &s.uploads)
                sys.Thread.spawn(Service, uploadJobs, s)
            else
                sys.Thread.spawn(Service, saveJobs, s)) catch null;
        };
        return threads[0] != null;
    }

    /// The answer of a ticket when it is ready. The caller owns it.
    pub fn take(s: *Service, ticket: u64) ?Answer {
        s.lock.lock();
        const j = s.jobs.get(ticket);
        const ready = if (j) |x| x.answer != null else false;
        if (!ready) {
            s.lock.unlock();
            return null;
        }
        const a = j.?.answer.?;
        j.?.answer = .{ .status = 2 };
        _ = s.jobs.remove(ticket);
        s.lock.unlock();
        s.unuse(j.?);
        return a;
    }

    /// The task has ended. The ticket gets the answer 2, and what the call made is closed. A write of
    /// a save still happens.
    pub fn cancel(s: *Service, ticket: u64) void {
        s.lock.lock();
        const j = s.jobs.get(ticket) orelse return s.lock.unlock();
        const old = j.answer;
        j.answer = .{ .status = 2 };
        j.stop.store(true, .monotonic);
        for (s.waiting.items, 0..) |w, i| if (w == j) {
            _ = s.waiting.orderedRemove(i);
            j.users -= 1;
            break;
        };
        s.turn.broadcast();
        s.lock.unlock();
        if (old) |a| s.discard(j, a) else s.options.wake(s.options.ctx, ticket);
    }

    /// Give a job its answer, and leave it.
    fn finish(s: *Service, j: *Job, a: Answer) void {
        s.lock.lock();
        const canceled = j.answer != null;
        if (!canceled) j.answer = a;
        if (!canceled and std.mem.endsWith(u8, a.text, older_host)) s.tellOlder(j.num);
        const ticket = j.ticket;
        s.lock.unlock();
        if (canceled) s.discard(j, a) else s.options.wake(s.options.ctx, ticket);
        s.unuse(j);
    }

    /// One line for the first pack that this host is too old for. With `lock` held.
    fn tellOlder(s: *Service, num: u64) void {
        if (s.told_older) return;
        s.told_older = true;
        const path = if (s.files.get(num)) |f| if (f.shared) |x| x.path else "a pack" else "a pack";
        var buf: [512]u8 = undefined;
        sys.warn(std.fmt.bufPrint(&buf, "boink: cannot load {s}: {s}. The media libraries are of an older build than the pack: build them again (`zig build media-libs`) and then the app.\n", .{ path, older_host }) catch return);
    }

    /// Nobody gets this answer.
    fn discard(s: *Service, j: *Job, a: Answer) void {
        if (a.status == 200 and j.kind == 143) s.close(a.num);
        // The next call of the task gets the paths.
        if (a.status == 200 and j.kind == 146) {
            s.lock.lock();
            defer s.lock.unlock();
            if (s.watchers.getPtr(j.scope)) |news| addNews(news, a.text) catch {};
        }
        if (a.status == 200 and j.kind == 154) if (s.audio.load(.acquire)) |x| s.sound.free(x, @intCast(a.num));
        a.deinit();
    }

    fn unuse(s: *Service, j: *Job) void {
        s.lock.lock();
        j.users -= 1;
        const last = j.users == 0;
        if (last) {
            if (j.picture) |p| s.picture_bytes -= p.rgba.len;
            if (j.unpacked) |x| s.picture_bytes -= x.size;
            s.turn.broadcast();
        }
        s.lock.unlock();
        if (last) free(j);
    }

    fn free(j: *Job) void {
        if (j.answer) |a| a.deinit();
        if (j.source) |x| x.drop();
        if (j.picture) |p| gpa.free(p.rgba);
        gpa.free(j.text);
        gpa.free(j.body);
        gpa.destroy(j);
    }

    /// The next job of a queue. Null: the thread must end.
    fn next(s: *Service, queue: *Queue) ?*Job {
        s.lock.lock();
        defer s.lock.unlock();
        while (true) {
            if (s.ending and (queue != &s.writes or queue.items.len == 0)) return null;
            if (queue.items.len > 0 and (!s.held or s.ending)) return queue.orderedRemove(0);
            s.turn.wait(&s.lock);
        }
    }

    /// While it is held, no job starts. For spec hosts.
    pub fn hold(s: *Service, held: bool) void {
        s.lock.lock();
        defer s.lock.unlock();
        s.held = held;
        s.turn.broadcast();
    }

    /// The kinds that nobody waits for: 147, 155 and 156, and the posts of a frame loop to `audio_port`
    /// as kind 156.
    pub fn tell(s: *Service, kind: u32, num: u64, body: []const u8) void {
        if (kind == 147) return s.close(num);
        const a = s.audio.load(.acquire) orelse return;
        if (kind == 155) s.sound.free(a, std.math.cast(u32, num) orelse return);
        if (kind == 156 and num == audio_port) s.sound.post(a, body.ptr, body.len);
    }

    pub fn endScope(s: *Service, scope: u64) void {
        s.lock.lock();
        defer s.lock.unlock();
        if (s.watchers.fetchRemove(scope)) |x| {
            var news = x.value;
            news.deinit(gpa);
        }
    }

    // ------------------------------------------------------------ the loaders

    fn loadJobs(s: *Service) void {
        while (s.next(&s.loads)) |j| {
            if (j.stop.load(.monotonic)) s.finish(j, .{ .status = 2 }) else switch (j.kind) {
                143 => s.finish(j, s.openFile(j)),
                144 => s.finish(j, bytesOf(j)),
                145 => if (j.unpack) |to| s.unpackForUpload(j, to) else s.decodeForUpload(j),
                146 => s.awaitChanges(j),
                147, 155, 156 => {
                    s.tell(j.kind, j.num, j.body);
                    s.finish(j, .{ .status = 200 });
                },
                153 => s.finish(j, s.openAudio(j)),
                154 => s.finish(j, s.loadClip(j)),
                else => s.finish(j, .say(3, "hostlib/media: no kind {d}", .{j.kind})),
            }
        }
    }

    fn openFile(s: *Service, j: *Job) Answer {
        return s.openSource(j) catch |e| {
            const path = pathOf(j);
            return switch (e) {
                error.OutOfMemory => .{ .status = 8 },
                error.NotFound => .say(7, "{s}", .{path}),
                error.Outside => .say(9, "\"{s}\" is not a path in assets/", .{path}),
                else => .say(0, "{s}: the file cannot be opened", .{path}),
            };
        };
    }

    /// The mark follows the last tab. An earlier tab belongs to the path.
    fn pathOf(j: *const Job) []const u8 {
        return j.text[0 .. std.mem.lastIndexOfScalar(u8, j.text, '\t') orelse j.text.len];
    }

    fn openSource(s: *Service, j: *Job) (sys.FileError || error{Outside})!Answer {
        if (j.num != 0) {
            const source = try files.Source.ofBytes(gpa, j.body);
            j.body = &.{};
            return s.addFile(.{ .source = source, .shared = null });
        }
        const path = pathOf(j);
        if (!files.isInside(path)) return error.Outside;
        if (s.share(path, null)) |f| return s.addFile(f);
        const source = switch (s.options.assets) {
            .none => return error.NotFound,
            .opener => |o| try files.Source.fromOpener(gpa, o, path),
            .folder => |folder| blk: {
                const full = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ folder, path });
                defer gpa.free(full);
                break :blk try files.Source.onDisk(gpa, full);
            },
        };
        // Another task can have opened the same path in the meantime. Then its source serves both.
        return s.addFile(s.share(path, source) orelse .{ .source = source, .shared = null });
    }

    /// The open source of a path, with one user more. `new`: becomes that source when there is none.
    /// Null: there is none, or no memory to share `new`.
    fn share(s: *Service, path: []const u8, new: ?*files.Source) ?File {
        s.lock.lock();
        defer s.lock.unlock();
        if (s.paths.get(path)) |x| {
            if (new) |n| n.drop();
            x.users += 1;
            return .{ .source = x.source, .shared = x };
        }
        const source = new orelse return null;
        const x = gpa.create(Shared) catch return null;
        x.* = .{ .path = gpa.dupe(u8, path) catch {
            gpa.destroy(x);
            return null;
        }, .source = source, .users = 1, .listed = true };
        s.paths.put(gpa, x.path, x) catch {
            gpa.free(x.path);
            gpa.destroy(x);
            return null;
        };
        return .{ .source = source, .shared = x };
    }

    fn addFile(s: *Service, f: File) error{OutOfMemory}!Answer {
        s.lock.lock();
        defer s.lock.unlock();
        s.files.put(gpa, s.last_file + 1, f) catch |e| {
            s.leave(f);
            return e;
        };
        s.last_file += 1;
        var a: Answer = .say(200, "{d}", .{f.source.len});
        a.num = s.last_file;
        return a;
    }

    fn close(s: *Service, id: u64) void {
        s.lock.lock();
        defer s.lock.unlock();
        if (s.files.fetchRemove(id)) |f| s.leave(f.value);
    }

    /// With `lock` held.
    fn leave(s: *Service, f: File) void {
        const x = f.shared orelse return f.source.drop();
        x.users -= 1;
        if (x.users > 0) return;
        if (x.listed) _ = s.paths.remove(x.path);
        x.source.drop();
        gpa.free(x.path);
        gpa.destroy(x);
    }

    fn isPicture(text: []const u8) bool {
        return std.mem.endsWith(u8, text[0 .. std.mem.indexOfScalar(u8, text, '\t') orelse text.len], " picture");
    }

    /// The slice of a job and its source, or why there is none.
    fn sliceOf(j: *const Job) union(enum) { ok: files.Slice, no: Answer } {
        if (j.unpacked) |x| return .{ .ok = x };
        const source = j.source orelse return .{ .no = .say(9, "stale or wrong file {d}", .{j.num}) };
        const text = j.text[0 .. std.mem.indexOfScalar(u8, j.text, '\t') orelse j.text.len];
        return .{ .ok = files.Slice.parse(text, source.len) catch |e| return .{ .no = .say(9, "slice \"{s}\" of a file of {d} bytes: {s}", .{ text, source.len, files.Slice.why(e) }) } };
    }

    /// Why the bytes of a slice did not come.
    fn noBytes(e: (files.Error || error{Stopped})) Answer {
        return switch (e) {
            error.Stopped => .{ .status = 2 },
            error.OutOfMemory => .{ .status = 8 },
            error.BadDeflate => .say(9, "deflate: the bytes are damaged", .{}),
            error.BadPack => .say(9, "packed: the bytes are damaged, or the slice has another size", .{}),
            error.NewerPack => .say(3, "packed: {s}", .{older_host}),
            error.NoPacks => .say(3, no_packs, .{}),
            error.WrongSize => .say(9, "deflate: the slice has another size", .{}),
            error.Changed => .say(0, "the file on the disk has changed", .{}),
            error.ReadFailed => .say(0, "the file cannot be read", .{}),
        };
    }

    fn bytesOf(j: *Job) Answer {
        const slice = switch (sliceOf(j)) {
            .ok => |x| x,
            .no => |a| return a,
        };
        if (slice.codec == .picture) {
            const p = switch (pictureOf(j, slice)) {
                .ok => |p| p,
                .no => |a| return a,
            };
            return .{ .status = 200, .num = @as(u64, p.width) << 32 | p.height, .body = p.rgba };
        }
        return .{ .status = 200, .body = slice.bytes(gpa, j.source.?, &j.stop) catch |e| return noBytes(e) };
    }

    fn pictureOf(j: *Job, slice: files.Slice) union(enum) { ok: Picture, no: Answer } {
        const packs = files.findPacks() orelse return .{ .no = noBytes(error.NoPacks) };
        const bytes = slice.bytes(gpa, j.source.?, &j.stop) catch |e| return .{ .no = noBytes(e) };
        defer gpa.free(bytes);
        var p: packs_api.Picture = .{};
        packs.picture(bytes.ptr, bytes.len, &p);
        const rgba = p.rgba orelse return .{ .no = if (p.status == 8) .{ .status = 8 } else .say(@intCast(p.status), "picture: {s}", .{p.why}) };
        return .{ .ok = .{ .width = p.width, .height = p.height, .rgba = rgba[0 .. @as(usize, p.width) * p.height * 4] } };
    }

    /// The decoder is the slow part of the upload of a picture, so both loaders do it.
    fn decodeForUpload(s: *Service, j: *Job) void {
        if (!s.hasGpu()) return s.finish(j, .{ .status = 6 });
        const slice = switch (sliceOf(j)) {
            .ok => |x| x,
            .no => |a| return s.finish(j, a),
        };
        s.waitForRoom(j);
        const p = switch (pictureOf(j, slice)) {
            .ok => |p| p,
            .no => |a| return s.finish(j, a),
        };
        s.lock.lock();
        j.picture = p;
        s.picture_bytes += p.rgba.len;
        s.lock.unlock();
        s.pass(j, &s.uploads);
    }

    fn waitForRoom(s: *Service, j: *Job) void {
        s.lock.lock();
        defer s.lock.unlock();
        while (s.picture_bytes >= max_waiting_pictures and !s.ending and !j.stop.raw) s.turn.wait(&s.lock);
    }

    /// Gives a job to the threads of another queue.
    fn pass(s: *Service, j: *Job, queue: *Queue) void {
        s.lock.lock();
        const queued = s.startThreads(queue) and !std.meta.isError(queue.append(gpa, j));
        s.turn.broadcast();
        s.lock.unlock();
        if (!queued) s.finish(j, .{ .status = 8 });
    }

    fn unpackForUpload(s: *Service, j: *Job, to: Unpack) void {
        const slice = switch (sliceOf(j)) {
            .ok => |x| x,
            .no => |a| return s.finish(j, a),
        };
        s.waitForRoom(j);
        const bytes = unpackedBytes(j, slice, to) catch |e| return s.finish(j, switch (e) {
            error.WrongPicture => .say(9, "packed: a picture of another size or with other levels", .{}),
            else => |x| noBytes(x),
        });
        const len = bytes.len;
        const source = files.Source.ofBytes(gpa, bytes) catch {
            gpa.free(bytes);
            return s.finish(j, .{ .status = 8 });
        };
        s.lock.lock();
        j.source.?.drop();
        j.source = source;
        j.unpacked = .{ .at = 0, .len = len, .size = len, .codec = .raw };
        s.picture_bytes += len;
        s.lock.unlock();
        s.pass(j, &s.uploads);
    }

    fn unpackedBytes(j: *Job, slice: files.Slice, to: Unpack) (files.Error || error{ Stopped, WrongPicture })![]u8 {
        const texture = switch (to) {
            .bytes => return slice.bytes(gpa, j.source.?, &j.stop),
            .blocks => |x| x,
        };
        const packs = files.findPacks() orelse return error.NoPacks;
        const in = try slice.stored(gpa, j.source.?);
        defer gpa.free(in);
        var out: ?[*]u8 = null;
        var len: usize = 0;
        switch (packs.texture(in.ptr, in.len, &texture.shape, texture.format, @ptrCast(&j.stop.raw), &out, &len)) {
            .wrong_size => return error.WrongPicture,
            .stopped => return error.Stopped,
            else => |p| try files.Slice.packError(p),
        }
        return out.?[0..len];
    }

    // ------------------------------------------------------------ changed files

    fn awaitChanges(s: *Service, j: *Job) void {
        s.lock.lock();
        if (j.answer == null) s.askChanges(j) catch {
            j.answer = .{ .status = 8 };
        };
        const answered = j.answer != null;
        s.lock.unlock();
        if (answered) s.told(j);
    }

    /// The paths that the task has not read, or the call waits. With `lock` held.
    fn askChanges(s: *Service, j: *Job) !void {
        if (j.scope != 0) {
            const news = (try s.watchers.getOrPutValue(gpa, j.scope, .empty)).value_ptr;
            if (news.items.len > 0) {
                j.answer = .{ .status = 200, .text = try news.toOwnedSlice(gpa) };
                return;
            }
        }
        try s.waiting.append(gpa, j);
    }

    /// A call has its answer. It gets it with `lock` held, so a call that ends at that moment cannot lose
    /// the paths (`discard`).
    fn told(s: *Service, j: *Job) void {
        s.options.wake(s.options.ctx, j.ticket);
        s.unuse(j);
    }

    /// `boink dev` has new files. `paths`: a path in assets/ on each line. True when a task of the app
    /// takes them. Each task gets each path once: a call that waits gets them here, and a task that is busy
    /// at its next call. A file that is open keeps its old bytes.
    pub fn changed(s: *Service, paths: []const u8) bool {
        s.lock.lock();
        var it = std.mem.splitScalar(u8, paths, '\n');
        while (it.next()) |path| if (s.paths.fetchRemove(path)) |x| {
            x.value.listed = false;
        };
        if (s.watchers.count() == 0 and s.waiting.items.len == 0) {
            s.lock.unlock();
            return false;
        }
        var waiting = s.waiting;
        s.waiting = .empty;
        var readers = s.watchers.iterator();
        next: while (readers.next()) |x| {
            for (waiting.items) |j| if (j.scope == x.key_ptr.*) continue :next;
            addNews(x.value_ptr, paths) catch {};
        }
        for (waiting.items) |j| j.answer = .{ .status = 200, .text = gpa.dupe(u8, paths) catch &.{} };
        s.lock.unlock();
        defer waiting.deinit(gpa);
        for (waiting.items) |j| s.told(j);
        return true;
    }

    /// Each path is there once. With `lock` held.
    fn addNews(news: *std.ArrayList(u8), paths: []const u8) !void {
        var it = std.mem.splitScalar(u8, paths, '\n');
        next: while (it.next()) |path| {
            var old = std.mem.splitScalar(u8, news.items, '\n');
            while (old.next()) |x| if (std.mem.eql(u8, x, path)) continue :next;
            if (news.items.len > 0) try news.append(gpa, '\n');
            try news.appendSlice(gpa, path);
        }
    }

    // ------------------------------------------------------------ uploads

    fn uploadJobs(s: *Service) void {
        while (s.next(&s.uploads)) |j| {
            var u: Upload = .{ .s = s, .j = j };
            const to: ?Unpack = u.run() catch |e| blk: {
                if (e == error.OutOfMemory) u.fail(.{ .status = 8 });
                break :blk null;
            };
            u.settle();
            if (to != null and u.answer.status == 200) {
                j.unpack = to;
                s.pass(j, &s.loads);
            } else s.finish(j, u.answer);
        }
    }

    /// The GPU service of the host, null before it stops. After the call, the old one is not used.
    pub fn setGpu(s: *Service, gpu: ?api.Gpu) void {
        const d = &s.gpu;
        d.lock.lock();
        defer d.lock.unlock();
        d.gpu = gpu;
        d.parts = @splat(null);
        d.number +%= 1;
        d.turn.broadcast();
    }

    fn hasGpu(s: *Service) bool {
        s.gpu.lock.lock();
        defer s.gpu.lock.unlock();
        return s.gpu.gpu != null;
    }

    /// For the wake of the GPU service: true when the ticket is one of an upload.
    pub fn gpuAnswer(s: *Service, ticket: u64) bool {
        const d = &s.gpu;
        d.lock.lock();
        defer d.lock.unlock();
        for (&d.parts) |*p| if (p.*) |*x| if (x.ticket == ticket) {
            x.ready = true;
            d.turn.broadcast();
            return true;
        };
        return false;
    }

    /// A frame of the display began. `list_bytes`: the bytes of its command list.
    pub fn frame(s: *Service, list_bytes: u64) void {
        s.lock.lock();
        defer s.lock.unlock();
        s.budget.listed +|= list_bytes;
        s.budget.open = false;
        s.budget.frame_at = sys.nowNs();
        s.turn.broadcast();
    }

    /// Wait until this frame has room, then take `n` bytes. False: the job must stop.
    fn takeBudget(s: *Service, j: *Job, n: u64) bool {
        s.lock.lock();
        defer s.lock.unlock();
        while (true) {
            if (s.ending or j.stop.raw) return false;
            if (!s.options.paced) return true;
            const wait_ms = s.budget.take(n, sys.nowNs()) orelse return true;
            s.turn.timedWait(&s.lock, wait_ms);
        }
    }

    // ------------------------------------------------------------ audio

    fn openAudio(s: *Service, j: *Job) Answer {
        s.opening.lock();
        defer s.opening.unlock();
        if (s.audio.raw != null) return if (std.mem.eql(u8, s.layout, j.body)) .{ .status = 200, .num = audio_port } else .say(9, "the mixer is open with other buses", .{});
        s.sound = s.options.find_audio() orelse return .say(3, "this app has no libboink_audio. `boink build` puts it beside the program of an app that calls Audio.open!", .{});
        var got: audio_api.Opened = .{};
        s.sound.open(j.body.ptr, j.body.len, &s.options.audio, &got);
        const a = got.audio orelse return .say(@intCast(got.status), "{s}", .{got.why});
        s.layout = j.body;
        j.body = &.{};
        s.audio.store(a, .seq_cst);
        // `hide` can come at any time.
        var hidden = false;
        while (s.hidden.load(.seq_cst) != hidden) {
            hidden = !hidden;
            s.sound.hide(a, @intFromBool(hidden));
        }
        return .{ .status = 200, .num = audio_port };
    }

    fn loadClip(s: *Service, j: *Job) Answer {
        const a = s.audio.load(.acquire) orelse return .say(3, "no Audio.open! before", .{});
        if (isPicture(j.text)) return .say(9, "a picture is no sound", .{});
        const slice = switch (sliceOf(j)) {
            .ok => |x| x,
            .no => |no| return no,
        };
        const tab = std.mem.indexOfScalar(u8, j.text, '\t') orelse j.text.len;
        const mode: audio_api.Mode = if (std.mem.eql(u8, j.text[tab..], "\t1")) .decode else if (std.mem.eql(u8, j.text[tab..], "\t2")) .stream else .auto;
        const bytes = slice.bytes(gpa, j.source.?, &j.stop) catch |e| return noBytes(e);
        var clip: audio_api.Clip = .{};
        s.sound.load(a, bytes.ptr, bytes.len, mode, @ptrCast(&j.stop.raw), &clip);
        if (clip.status != 200) return .say(@intCast(clip.status), "{s}", .{clip.why});
        var answer: Answer = .say(200, "{d}\t{d}", .{ clip.ns, clip.channels });
        answer.num = clip.id;
        return answer;
    }

    /// The words 192 to 196 of the fixed block of a frame (packages/core/Frame.roc).
    pub fn audioState(s: *Service, now_ns: u64) [5]u32 {
        var out: [5]u32 = @splat(0);
        if (s.audio.load(.acquire)) |a| s.sound.state(a, now_ns, &out);
        return out;
    }

    pub fn hide(s: *Service, hidden: bool) void {
        s.hidden.store(hidden, .seq_cst);
        if (s.audio.load(.seq_cst)) |a| s.sound.hide(a, @intFromBool(hidden));
    }

    /// What the system does with the sound: 0 takes it away, 1 gives it back, 2 has another device.
    pub fn systemAudio(s: *Service, what: u32) void {
        const a = s.audio.load(.acquire) orelse return;
        if (what == 2) s.sound.open_again(a) else s.sound.interrupt(a, @intFromBool(what == 0));
    }

    // ------------------------------------------------------------ saves

    fn saveJobs(s: *Service) void {
        while (s.next(&s.writes)) |j| {
            const a = s.save(j);
            s.lock.lock();
            s.saves_left -= 1;
            s.turn.broadcast();
            s.lock.unlock();
            s.finish(j, a);
        }
    }

    fn save(s: *Service, j: *Job) Answer {
        // The text is the name and a mark.
        const name = pathOf(j);
        if (j.num > 3) return .say(3, "core.Saves: no call {d}", .{j.num});
        if (j.num != 3 and !saves_zig.isName(name)) return .say(6, "{s}", .{saves_zig.bad_name});
        const only_reads = j.num == 0 or j.num == 3;
        if (only_reads and j.stop.load(.monotonic)) return .{ .status = 2 };
        return s.saved(j.num, name, j.body) catch |e| .say(switch (e) {
            error.NoFolder => 3,
            error.NotFound => 7,
            error.NoSpace, error.OutOfMemory => 8,
            else => 6,
        }, "{s}", .{saves_zig.message(e)});
    }

    fn saved(s: *Service, call: u64, name: []const u8, value: []const u8) saves_zig.Error!Answer {
        switch (call) {
            0 => return .{ .status = 200, .body = try s.saves.read(name) },
            1 => try s.saves.write(name, value),
            2 => try s.saves.remove(name),
            else => return .{ .status = 200, .text = try s.saves.list() },
        }
        return .{ .status = 200 };
    }

    /// Wait until the saves that were asked for are on the disk, at most `ms`. True when they are.
    pub fn flush(s: *Service, ms: u32) bool {
        const end = sys.nowNs() + @as(u64, ms) * std.time.ns_per_ms;
        s.lock.lock();
        defer s.lock.unlock();
        while (s.saves_left > 0) {
            const now = sys.nowNs();
            if (now >= end) return false;
            s.turn.timedWait(&s.lock, @intCast((end - now) / std.time.ns_per_ms + 1));
        }
        return true;
    }
};

/// The bytes that uploads may write in this frame. The last write of a frame can take more than the
/// room, and the next frames give it back.
const Budget = struct {
    room: i64 = 0,
    /// An upload has started the budget of this frame.
    open: bool = false,
    opened_at: u64 = 0,
    /// The bytes of the command lists since the last start.
    listed: u64 = 0,
    /// The last call of `frame`.
    frame_at: ?u64 = null,

    /// Null: taken. Else the time in ms after which to ask again, if no frame comes.
    fn take(b: *Budget, n: u64, now: u64) ?u32 {
        const draws = if (b.frame_at) |at| now -| at < drawing_ms * std.time.ns_per_ms else false;
        if (b.open and !draws and now -| b.opened_at >= idle_frame_ms * std.time.ns_per_ms) b.open = false;
        if (!b.open) {
            const most: i64 = @intCast(@max(least_bytes, frame_bytes -| b.listed));
            b.listed = 0;
            b.room = @min(b.room + most, most);
            b.open = true;
            b.opened_at = now;
        }
        if (b.room <= 0) return if (draws) drawing_ms else idle_frame_ms;
        b.room -= @intCast(n);
        return null;
    }
};

test "a frame gives back what the last write of the frame before took too much" {
    const ms = std.time.ns_per_ms;
    var b: Budget = .{ .frame_at = 0 };
    try std.testing.expectEqual(null, b.take(frame_bytes + 1000, 1 * ms));
    // The host draws, so only its next frame has room.
    try std.testing.expectEqual(drawing_ms, b.take(1, 50 * ms));
    b.open = false;
    b.frame_at = 50 * ms;
    try std.testing.expectEqual(null, b.take(frame_bytes - 1001, 51 * ms));
    try std.testing.expectEqual(null, b.take(1, 51 * ms));
    try std.testing.expectEqual(drawing_ms, b.take(1, 51 * ms));
    // A long list leaves the least, and room that was not used does not add up.
    b.open = false;
    b.listed = 1 << 40;
    try std.testing.expectEqual(null, b.take(1, 60 * ms));
    try std.testing.expectEqual(least_bytes - 1, b.room);
    // The host has stopped to draw.
    b.room = 0;
    try std.testing.expectEqual(null, b.take(frame_bytes, 151 * ms));
    try std.testing.expectEqual(idle_frame_ms, b.take(1, 152 * ms));
    try std.testing.expectEqual(null, b.take(1, 151 * ms + idle_frame_ms * ms));
}

/// The way to the GPU service of the host.
const Door = struct {
    /// Not held while the GPU service calls `wake`, but held in each call to it.
    lock: sys.Lock = .{},
    turn: sys.Cond = undefined,
    gpu: ?api.Gpu = null,
    /// Counts the changes of `gpu`.
    number: u32 = 0,
    parts: [window]?struct { ticket: u64, ready: bool = false } = @splat(null),
};

/// Bytes that the GPU service reads until it calls `release`.
const Bytes = struct {
    data: []u8,
    users: std.atomic.Value(u32) = .init(1),

    /// Takes `data`, also when it fails.
    fn of(data: []u8) error{OutOfMemory}!*Bytes {
        const b = gpa.create(Bytes) catch |e| {
            gpa.free(data);
            return e;
        };
        b.* = .{ .data = data };
        return b;
    }

    fn drop(b: *Bytes) void {
        if (b.users.fetchSub(1, .acq_rel) != 1) return;
        gpa.free(b.data);
        gpa.destroy(b);
    }

    fn release(_: ?*anyopaque, token: u64) callconv(.c) void {
        if (token != 0) @as(*Bytes, @ptrFromInt(token)).drop();
    }
};

/// One kind 145 on the uploader.
const Upload = struct {
    s: *Service,
    j: *Job,
    answer: Answer = .{ .status = 200 },
    /// The text of the last answer of the GPU service with 200.
    told: []u8 = &.{},
    number: ?u32 = null,

    const Error = error{ OutOfMemory, Failed };

    /// Only the first failure counts.
    fn fail(u: *Upload, a: Answer) void {
        if (u.answer.status == 200) u.answer = a else a.deinit();
    }

    fn no(u: *Upload, status: u16, comptime fmt: []const u8, args: anytype) error{Failed} {
        u.fail(.say(status, fmt, args));
        return error.Failed;
    }

    fn bad(u: *Upload, a: Answer) error{Failed} {
        u.fail(a);
        return error.Failed;
    }

    /// Take the answers that are there. True when `parts` has a place. With the lock of the door.
    fn collect(u: *Upload) bool {
        const d = &u.s.gpu;
        var place = false;
        for (&d.parts) |*p| {
            const x = p.* orelse {
                place = true;
                continue;
            };
            if (!x.ready) continue;
            const gpu = d.gpu.?;
            var a: api.Answer = .{};
            if (gpu.take(gpu.ctx, x.ticket, &a) == 0) continue;
            const text = if (a.text) |t| t[0..a.text_len] else "";
            if (a.status != 200) {
                u.fail(.say(a.status, "{s}", .{text}));
            } else if (text.len > 0) {
                gpa.free(u.told);
                u.told = gpa.dupe(u8, text) catch &.{};
            }
            gpu.drop(gpu.ctx, &a);
            p.* = null;
            place = true;
        }
        return place;
    }

    /// Send `data`, a part of `bytes`, to where `text` says.
    fn send(u: *Upload, bytes: ?*Bytes, data: []const u8, comptime fmt: []const u8, args: anytype) Error!void {
        var buf: [160]u8 = undefined;
        const text = std.fmt.bufPrint(&buf, fmt, args) catch unreachable;
        const d = &u.s.gpu;
        d.lock.lock();
        defer d.lock.unlock();
        while (!u.collect()) d.turn.wait(&d.lock);
        if (u.answer.status != 200) return error.Failed;
        const gpu = d.gpu orelse return u.no(6, "the GPU has stopped", .{});
        if (u.number == null) u.number = d.number;
        if (u.number != d.number) return u.no(6, "the GPU has started again", .{});
        if (bytes) |b| _ = b.users.fetchAdd(1, .monotonic);
        const ticket = gpu.submit_owned(gpu.ctx, 145, 0, text.ptr, text.len, data.ptr, data.len, 0, &Bytes.release, null, if (bytes) |b| @intFromPtr(b) else 0);
        if (ticket == 0) {
            if (bytes) |b| b.drop();
            return error.OutOfMemory;
        }
        for (&d.parts) |*p| if (p.* == null) {
            p.* = .{ .ticket = ticket };
            break;
        };
    }

    /// Wait for all answers.
    fn wait(u: *Upload) void {
        const d = &u.s.gpu;
        d.lock.lock();
        defer d.lock.unlock();
        while (true) {
            _ = u.collect();
            for (d.parts) |p| if (p != null) break else continue else break;
            d.turn.wait(&d.lock);
        }
        if (u.number) |n| if (n != d.number) u.fail(.say(6, "the GPU has stopped", .{}));
    }

    fn settle(u: *Upload) void {
        u.wait();
        gpa.free(u.told);
        u.told = &.{};
    }

    fn pay(u: *Upload, n: u64) error{Failed}!void {
        if (!u.s.takeBudget(u.j, n)) return u.bad(.{ .status = 2 });
    }

    const Texture = struct {
        id: u64,
        w: u32,
        h: u32,
        levels: u32,
        layers: u32,
        px: u32,
        block: u32,
        /// The bits of `Gpu.Usage` in kind 131.
        usage: u32,
        format: []const u8,

        const sampled = 1;

        fn level(n: u32, i: u32) u32 {
            return @max(1, n >> @intCast(i));
        }
        /// The last block of a level can go past its edge.
        fn whole(t: Texture, n: u32) u64 {
            return std.mem.alignForward(u64, n, t.block);
        }
        fn is(t: Texture, comptime prefixes: []const []const u8) bool {
            inline for (prefixes) |p| if (std.mem.startsWith(u8, t.format, p)) return true;
            return false;
        }
    };

    /// Not null: the upload runs again after a loader made this from the packed slice.
    fn run(u: *Upload) Error!?Unpack {
        const j = u.j;
        const slice = switch (Service.sliceOf(j)) {
            .ok => |x| x,
            .no => |a| return u.bad(a),
        };
        if (!u.s.hasGpu()) return u.bad(.{ .status = 6 });
        const into = j.text[(std.mem.indexOfScalar(u8, j.text, '\t') orelse j.text.len - 1) + 1 ..];
        var words = std.mem.splitScalar(u8, into, ' ');
        const kind = std.meta.stringToEnum(enum { range, levels, rect }, words.first()) orelse return u.no(9, "upload into \"{s}\"", .{into});
        var n: [7]u64 = undefined;
        var count: usize = 0;
        while (words.next()) |w| : (count += 1) {
            if (count == n.len) return u.no(9, "upload into \"{s}\"", .{into});
            n[count] = std.fmt.parseInt(u64, w, 10) catch return u.no(9, "upload into \"{s}\"", .{into});
        }
        const want: usize = switch (kind) {
            .range => 2,
            .levels => 4,
            .rect => 7,
        };
        const small = for (n[0..count], 0..) |x, i| {
            if (x > std.math.maxInt(u32) and !(kind == .range and i == 1)) break false;
        } else true;
        if (count != want or !small) return u.no(9, "upload into \"{s}\"", .{into});

        try u.send(null, "", "about {d}", .{n[0]});
        u.wait();
        if (u.answer.status != 200) return error.Failed;
        var about = std.mem.splitScalar(u8, u.told, ' ');
        const is_buffer = std.mem.eql(u8, about.first(), "buffer");
        if (is_buffer != (kind == .range)) return u.no(9, "stale or wrong handle {d}", .{n[0]});
        if (is_buffer) {
            if (slice.codec == .@"packed") return .bytes;
            try u.range(slice, n[0], n[1], std.fmt.parseInt(u64, about.rest(), 10) catch 0);
            return null;
        }
        var v: [7]u32 = undefined;
        for (&v) |*x| x.* = std.fmt.parseInt(u32, about.next() orelse "", 10) catch return u.no(6, "the GPU service has another version", .{});
        // `told` changes with later answers, and no later one has a text.
        const t: Texture = .{ .id = n[0], .w = v[0], .h = v[1], .levels = v[2], .layers = v[3], .px = v[4], .block = v[5], .usage = v[6], .format = about.rest() };
        const layer: u32 = @intCast(n[1]);
        if (layer >= t.layers) return u.no(9, "layer {d} of {d}", .{ layer, t.layers });
        if (slice.codec == .@"packed") return if (kind == .levels) try u.unpackTexture(slice, t, n[2], n[3]) else .bytes;
        if (kind == .levels) {
            try u.levels(slice, t, layer, n[2], n[3]);
            return null;
        }
        try u.rect(slice, t, layer, .{ .x = @intCast(n[2]), .y = @intCast(n[3]), .w = @intCast(n[4]), .h = @intCast(n[5]) }, n[6] != 0);
        return null;
    }

    /// The size of a picture counts its texels as RGBA8, and the size of other slices the bytes of the levels.
    fn unpackTexture(u: *Upload, slice: files.Slice, t: Texture, first: u64, count: u64) Error!Unpack {
        if (count == 0 or first + count > t.levels) return u.no(9, "levels {d}+{d} of {d}", .{ first, count, t.levels });
        const format: packs_api.Format = if (t.is(&.{"Bc7"})) .bc7 else if (t.is(&.{"Bc5"})) .bc5 else if (t.is(&.{"Astc4x4"})) .astc else if (t.is(&.{"EacRg11"})) .eac_rg11 else return .bytes;
        const in = slice.kindOf(u.j.source.?) catch |e| return u.bad(Service.noBytes(e));
        if (in != @backingInt(pack.Kind.picture) and in != @backingInt(pack.Kind.pixels)) return .bytes;
        const shape: pack.texture.Shape = .{ .width = Texture.level(t.w, @intCast(first)), .height = Texture.level(t.h, @intCast(first)), .levels = @intCast(count) };
        if (shape.texels() * 4 != slice.size) return u.no(9, "{d} bytes for {d} bytes of a picture", .{ slice.size, shape.texels() * 4 });
        return .{ .blocks = .{ .shape = .{ .width = shape.width, .height = shape.height, .levels = shape.levels }, .format = format } };
    }

    fn range(u: *Upload, slice: files.Slice, id: u64, from: u64, len: u64) Error!void {
        if (slice.codec == .picture) return u.no(9, "a picture goes into a Rect", .{});
        if (from % 4 != 0 or from > len) return u.no(9, "upload at {d} of {d} bytes (offset: a multiple of 4)", .{ from, len });
        if (len - from < slice.size) return u.no(9, "{d} bytes at {d} of {d}", .{ slice.size, from, len });
        // The GPU writes 4 bytes at a time, so another end would change the bytes after it.
        if (len - from > slice.size and slice.size % 4 != 0) return u.no(9, "{d} bytes: a multiple of 4, or up to the end of the buffer", .{slice.size});
        var r = try u.reader(slice);
        defer r.deinit();
        var at: u64 = 0;
        while (at < slice.size) {
            const b = try u.read(&r, @min(part_bytes, slice.size - at));
            defer b.drop();
            try u.send(b, b.data, "range {d} {d}", .{ id, from + at });
            at += b.data.len;
        }
        r.end() catch |e| return u.bad(Service.noBytes(e));
    }

    /// In place: the inflater points into the reader.
    const Held = struct {
        r: *files.Reader,
        fn deinit(h: Held) void {
            h.r.deinit();
            gpa.destroy(h.r);
        }
        fn end(h: Held) files.Error!void {
            return h.r.end();
        }
    };

    fn reader(u: *Upload, slice: files.Slice) Error!Held {
        const r = try gpa.create(files.Reader);
        errdefer gpa.destroy(r);
        try r.init(gpa, slice, u.j.source.?);
        return .{ .r = r };
    }

    /// The next `n` bytes, when this frame has room for them.
    fn read(u: *Upload, h: *const Held, n: u64) Error!*Bytes {
        const b: *Bytes = try .of(try gpa.alloc(u8, @intCast(n)));
        errdefer b.drop();
        h.r.read(b.data) catch |e| return u.bad(Service.noBytes(e));
        try u.pay(n);
        return b;
    }

    fn levels(u: *Upload, slice: files.Slice, t: Texture, layer: u32, first: u64, count: u64) Error!void {
        if (count == 0 or first + count > t.levels) return u.no(9, "levels {d}+{d} of {d}", .{ first, count, t.levels });
        if (slice.codec == .picture) return u.no(9, "a picture goes into a Rect", .{});
        var size: u64 = 0;
        for (first..first + count) |i| size += t.whole(Texture.level(t.w, @intCast(i))) / t.block * t.px * (t.whole(Texture.level(t.h, @intCast(i))) / t.block);
        if (size != slice.size) return u.no(9, "{d} bytes for {d} bytes of a {s} texture", .{ slice.size, size, t.format });
        var r = try u.reader(slice);
        defer r.deinit();
        for (first..first + count) |i| {
            const l: u32 = @intCast(i);
            try u.rows(&r, t, layer, .{ .x = 0, .y = 0, .w = @intCast(t.whole(Texture.level(t.w, l))), .h = @intCast(t.whole(Texture.level(t.h, l))) }, l);
        }
        r.end() catch |e| return u.bad(Service.noBytes(e));
    }

    const Rect = struct { x: u32, y: u32, w: u32, h: u32 };

    /// Send the next bytes of `h` as the rows of blocks of `r`.
    fn rows(u: *Upload, h: *const Held, t: Texture, layer: u32, r: Rect, level: u32) Error!void {
        const row: u64 = @as(u64, r.w / t.block) * t.px;
        const step: u32 = @intCast(@max(1, part_bytes / row) * t.block);
        var y: u32 = 0;
        while (y < r.h) {
            const n = @min(step, r.h - y);
            const b = try u.read(h, row * (n / t.block));
            defer b.drop();
            try u.send(b, b.data, "rect {d} {d} {d} {d} {d} {d} 0 {d}", .{ t.id, layer, r.x, r.y + y, r.w, n, level });
            y += n;
        }
    }

    fn rect(u: *Upload, slice: files.Slice, t: Texture, layer: u32, r: Rect, mips: bool) Error!void {
        const k = t.block;
        if (r.x % k != 0 or r.y % k != 0 or r.w % k != 0 or r.h % k != 0) return u.no(9, "rect {d},{d} {d}x{d}: not in blocks of {d}x{d} texels", .{ r.x, r.y, r.w, r.h, k, k });
        if (r.w == 0 or r.h == 0 or @as(u64, r.x) + r.w > t.whole(t.w) or @as(u64, r.y) + r.h > t.whole(t.h)) return u.no(9, "rect {d},{d} {d}x{d} of a {d}x{d} texture", .{ r.x, r.y, r.w, r.h, t.w, t.h });
        const four = t.is(&.{ "Rgba8", "Bgra8" });
        const smaller = mips and t.levels > 1;
        if (mips) {
            if (t.usage & Texture.sampled == 0) return u.no(9, "texture {d}: mips need the usage Sampled", .{t.id});
            if (!four and !(t.is(&.{ "R8", "Rg8" }))) return u.no(3, "mips of a {s} texture: not on this host", .{t.format});
            if (smaller and (r.w != t.w or r.h != t.h)) return u.no(3, "mips of a part of a texture: not on this host", .{});
        }
        if (slice.codec == .picture) {
            if (!four) return u.no(9, "a picture into a {s} texture", .{t.format});
            const p = u.j.picture.?;
            if (p.width != r.w or p.height != r.h) return u.no(9, "a picture of {d}x{d} pixels into {d}x{d}", .{ p.width, p.height, r.w, r.h });
            // The bytes go from the job to the GPU.
            u.s.lock.lock();
            u.j.picture = null;
            u.s.lock.unlock();
            defer {
                u.s.lock.lock();
                u.s.picture_bytes -= p.rgba.len;
                u.s.turn.broadcast();
                u.s.lock.unlock();
            }
            if (t.is(&.{"Bgra8"})) swapRedBlue(p.rgba);
            return u.chain(try .of(p.rgba), t, layer, r, smaller);
        }
        const size = @as(u64, r.w / k) * t.px * (r.h / k);
        if (size != slice.size) return u.no(9, "{d} bytes for {d} bytes of a {s} texture", .{ slice.size, size, t.format });
        if (smaller) {
            const b: *Bytes = try .of(slice.bytes(gpa, u.j.source.?, &u.j.stop) catch |e| return u.bad(Service.noBytes(e)));
            if (four) return u.chain(b, t, layer, r, true);
            defer b.drop();
            // The GPU service makes the levels of the formats with one or two channels.
            try u.pay(size);
            return u.send(b, b.data, "rect {d} {d} 0 0 {d} {d} 1", .{ t.id, layer, r.w, r.h });
        }
        var h = try u.reader(slice);
        defer h.deinit();
        try u.rows(&h, t, layer, r, 0);
        h.end() catch |e| return u.bad(Service.noBytes(e));
    }

    /// Send texels of 4 bytes, and with `smaller` the levels under them. Takes `top`.
    fn chain(u: *Upload, top: *Bytes, t: Texture, layer: u32, r: Rect, smaller: bool) Error!void {
        var b = top;
        defer b.drop();
        var at = r;
        const srgb = std.mem.endsWith(u8, t.format, "Srgb");
        for (0..if (smaller) t.levels else 1) |i| {
            if (i > 0) {
                const next: *Bytes = try .of(try image.halve(gpa, b.data, at.w, at.h, srgb));
                b.drop();
                b = next;
                at.w = @max(1, at.w / 2);
                at.h = @max(1, at.h / 2);
            }
            const row = 4 * @as(usize, at.w);
            const step: u32 = @intCast(@max(1, part_bytes / row));
            var y: u32 = 0;
            while (y < at.h) {
                const n = @min(step, at.h - y);
                try u.pay(row * n);
                try u.send(b, b.data[row * y ..][0 .. row * n], "rect {d} {d} {d} {d} {d} {d} 0 {d}", .{ t.id, layer, at.x, at.y + y, at.w, n, i });
                y += n;
            }
        }
    }

    fn swapRedBlue(texels: []u8) void {
        for (std.mem.bytesAsSlice([4]u8, texels)) |*x| std.mem.swap(u8, &x[0], &x[2]);
    }
};

test {
    _ = @import("media_test.zig");
}
