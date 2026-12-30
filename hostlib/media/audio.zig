//! The sound of packages/core/Audio.roc on native hosts, `libboink_audio`: the mixer behind a device. It behaves as
//! platforms/web/www/audio.js after the first press of the player.
//!
//! | Thread | Work |
//! | --- | --- |
//! | any | `post`, `free`, `state`, `hide`, `interrupt`. They do not wait for a device or a file |
//! | loader | `load` |
//! | keeper, one | fills the rings of the streams, frees clips, starts and stops the device |
//! | device | runs the mixer in `render`. It takes no lock, allocates nothing and frees nothing |
//!
//! Commands and clips reach the device thread through one queue, so their order stays. Clips that the
//! mixer has forgotten come back through a second one.

const std = @import("std");
const mixer_zig = @import("mixer");
const decode = @import("decode");
const device_zig = @import("device.zig");
const sys = @import("sys.zig");
const Allocator = std.mem.Allocator;
const Mixer = mixer_zig.Mixer;
const Device = device_zig.Device;
const ns_per_ms = std.time.ns_per_ms;
const ns_per_s = std.time.ns_per_s;

/// The rate of the mixer. The device converts to its own.
const rate = 48000;
/// The bytes of all clips, as on the web.
pub const max_clip_bytes = 240 << 20;
/// A longer post or layout is refused, as on the web.
pub const max_post = 256 << 10;
/// In the mode `Auto` a longer clip is a stream.
const long_seconds = 10;
/// The frames that are decoded at once.
const part = 4096;
/// The buses fade out in 100 ms before the device of a hidden app stops.
const fade_ms = 200;

pub const OpenError = error{ OutOfMemory, TooLong, BadLayout };

pub const Options = struct {
    /// Do not look for a device. For spec hosts.
    silent: bool = false,
    /// Gets what the player hears, on the thread of the device. For spec hosts.
    tap: ?*const fn (ctx: ?*anyopaque, frames: [*]const f32, count: u32) callconv(.c) void = null,
    tap_ctx: ?*anyopaque = null,
};

/// The words 192 to 196 of the fixed block (packages/core/Frame.roc).
pub const State = [5]u32;

pub const Audio = struct {
    gpa: Allocator,
    options: Options,
    /// The mixer, its rings and its reverbs.
    memory: std.heap.ArenaAllocator,
    mixer: *Mixer,
    plays_hidden: bool,

    // From the other threads to the device thread. `posting` is for the writers.
    posting: sys.Lock = .{},
    queue: Queue,
    /// Clips that had no place in the queue. Everything behind them waits too.
    late: std.ArrayList(Message) = .empty,
    /// A post had no place, so all posts are dropped until the mixer has made a reset.
    lost_posts: bool = false,
    resets_wanted: std.atomic.Value(u32) = .init(0),
    resets_done: std.atomic.Value(u32) = .init(0),
    epoch: u32 = 1,
    clock: Clock = .{},

    // Of the device thread, and what it tells.
    rest: [2 * mixer_zig.block]f32 = undefined,
    rest_len: u32 = 0,
    frames: std.atomic.Value(u64) = .init(0),
    gone: Gone = .{},

    clips_lock: sys.Lock = .{},
    clips: [mixer_zig.max_clips]?*Clip = @splat(null),
    clip_bytes: usize = 0,
    clip_count: u32 = 0,
    stream_count: u32 = 0,
    /// Counts the loads. The id of a clip is its slot and a part of this count.
    made: u64 = 0,

    // Of the keeper, under `keeping`.
    keeping: sys.Lock = .{},
    wake: sys.Cond = undefined,
    keeper: ?sys.Thread = null,
    ending: bool = false,
    hidden_at: ?u64 = null,
    interrupted: bool = false,
    reopen: bool = false,

    /// Of the keeper after `open`.
    device: Device = undefined,
    runs: std.atomic.Value(bool) = .init(false),
    latency: std.atomic.Value(u32) = .init(0),
    players: [mixer_zig.max_rings]Player = @splat(.{}),
    samples: [2 * part]i16 = undefined,

    /// Open the mixer with the buses of `layout` and start the device. It can wait for the system.
    pub fn open(gpa: Allocator, layout: []const u8, options: Options) OpenError!*Audio {
        if (layout.len > max_post) return error.TooLong;
        const a = try gpa.create(Audio);
        errdefer gpa.destroy(a);
        a.* = .{ .gpa = gpa, .options = options, .memory = .init(gpa), .mixer = undefined, .plays_hidden = undefined, .queue = undefined };
        errdefer a.memory.deinit();
        a.wake.init();
        const memory = a.memory.allocator();
        a.queue = .{ .bytes = try memory.alignedAlloc(u8, .of(u64), Queue.size) };
        a.mixer = try memory.create(Mixer);
        a.mixer.init(memory, .{ .rate = rate, .layout = layout }) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadLayout;
        a.plays_hidden = a.mixer.playsHidden();
        const d = try a.openDevice();
        a.keeper = sys.Thread.spawn(Audio, keep, a) catch {
            d.close();
            return error.OutOfMemory;
        };
        return a;
    }

    /// No other call may run or follow.
    pub fn close(a: *Audio) void {
        a.keeping.lock();
        a.ending = true;
        a.wake.broadcast();
        a.keeping.unlock();
        a.keeper.?.join();
        for (a.clips) |c| if (c) |clip| clip.destroy(a.gpa);
        a.late.deinit(a.gpa);
        a.memory.deinit();
        a.gpa.destroy(a);
    }

    // ------------------------------------------------------------ commands

    /// The commands of `send!` or of a frame loop.
    pub fn post(a: *Audio, bytes: []const u8) void {
        if (bytes.len > max_post) return;
        a.posting.lock();
        defer a.posting.unlock();
        a.settle();
        if (a.lost_posts) return;
        if (a.late.items.len == 0 and a.queue.push(.post, bytes)) return;
        a.lost_posts = true;
        _ = a.resets_wanted.fetchAdd(1, .release);
    }

    /// Clips and changes of the page are never lost.
    fn tell(a: *Audio, m: Message) void {
        a.posting.lock();
        defer a.posting.unlock();
        a.settle();
        if (a.late.items.len == 0 and a.queue.push(m.kind, std.mem.asBytes(&m.body))) return;
        // Without memory the clip stays silent, or its memory stays until the end.
        a.late.append(a.gpa, m) catch {};
    }

    /// Send what waited, and end a time of lost posts. With `posting` held.
    fn settle(a: *Audio) void {
        while (a.late.items.len > 0 and a.queue.push(a.late.items[0].kind, std.mem.asBytes(&a.late.items[0].body))) _ = a.late.orderedRemove(0);
        if (a.lost_posts and a.resets_done.load(.acquire) == a.resets_wanted.load(.monotonic)) {
            // The higher epoch tells the game to send its loops, its music and its buses again.
            a.lost_posts = false;
            a.epoch +%= 1;
        }
    }

    /// `now_ns`: the time of the frame, the words 4 and 5 of the block.
    pub fn state(a: *Audio, now_ns: u64) State {
        a.posting.lock();
        defer a.posting.unlock();
        a.settle();
        const mixed: ?u64 = if (a.runs.load(.acquire)) a.frames.load(.acquire) * ns_per_s / rate else null;
        const ns = a.clock.at(mixed, now_ns);
        return .{ 2, a.epoch, @truncate(ns), @intCast(ns >> 32), a.latency.load(.monotonic) };
    }

    // ------------------------------------------------------------ the device

    /// The app is hidden, or shown again.
    pub fn hide(a: *Audio, hidden: bool) void {
        a.tell(.{ .kind = .hide, .body = .{ .id = @intFromBool(hidden) } });
        a.keeping.lock();
        defer a.keeping.unlock();
        if (hidden == (a.hidden_at != null)) return;
        a.hidden_at = if (hidden) sys.nowNs() else null;
        a.wake.broadcast();
    }

    /// The system takes the sound away, as for a phone call, or gives it back.
    pub fn interrupt(a: *Audio, interrupted: bool) void {
        a.keeping.lock();
        defer a.keeping.unlock();
        a.interrupted = interrupted;
        a.wake.broadcast();
    }

    /// Open the default device again.
    pub fn openAgain(a: *Audio) void {
        a.keeping.lock();
        defer a.keeping.unlock();
        a.reopen = true;
        a.wake.broadcast();
    }

    /// The default device, or the silent one. It runs when it returns, or it is the silent one.
    fn openDevice(a: *Audio) error{OutOfMemory}!Device {
        if (!a.options.silent) if (Device.openReal(&render, a, rate)) |d| {
            if (d.start()) return a.started(d);
            d.close();
        };
        const d = try Device.openSilent(&render, a, rate);
        _ = d.start();
        return a.started(d);
    }

    fn started(a: *Audio, d: Device) Device {
        a.latency.store(@intCast(@min(d.latencyNs() + mixer_zig.block * ns_per_s / rate, std.math.maxInt(u32))), .monotonic);
        a.runs.store(true, .release);
        a.device = d;
        return d;
    }

    // ------------------------------------------------------------ the device thread

    fn render(ctx: *anyopaque, out: [*]f32, count: u32) callconv(.c) void {
        const a: *Audio = @ptrCast(@alignCast(ctx));
        var at: u32 = 0;
        while (at < count) {
            if (a.rest_len == 0) a.nextBlock();
            const n = @min(a.rest_len, count - at);
            const from = 2 * (mixer_zig.block - a.rest_len);
            @memcpy(out[2 * at ..][0 .. 2 * n], a.rest[from..][0 .. 2 * n]);
            a.rest_len -= n;
            at += n;
        }
        if (a.options.tap) |tap| tap(a.options.tap_ctx, out, count);
    }

    fn nextBlock(a: *Audio) void {
        const m = a.mixer;
        const wanted = a.resets_wanted.load(.acquire);
        while (a.queue.first()) |r| {
            switch (r.kind) {
                .post => m.post(r.bytes),
                .clip => {
                    const b = bodyOf(r);
                    m.setClip(b.id, .{ .frames = b.frames, .channels = b.channels, .rate = b.rate, .samples = b.samples, .loop = b.loop });
                    m.clipReady(b.id);
                },
                .free => m.freeClip(bodyOf(r).id),
                .hide => m.setHidden(bodyOf(r).id != 0),
                .skip => {},
            }
            a.queue.pop(r);
        }
        if (wanted != a.resets_done.raw) {
            m.reset();
            a.resets_done.store(wanted, .release);
        }
        var left: [mixer_zig.block]f32 = undefined;
        var right: [mixer_zig.block]f32 = undefined;
        m.render(&left, &right);
        for (left, right, 0..) |l, r, i| a.rest[2 * i ..][0..2].* = .{ l, r };
        a.rest_len = mixer_zig.block;
        a.frames.store(m.frames, .release);
        while (m.nextFreed()) |id| a.gone.push(id);
    }

    fn bodyOf(r: Queue.Record) Body {
        return std.mem.bytesToValue(Body, r.bytes[0..@sizeOf(Body)]);
    }

    // ------------------------------------------------------------ clips

    pub const Loaded = struct { id: u32, ns: u64, channels: u32 };
    pub const LoadError = decode.Error || error{ TooManyClips, Full, Stopped };
    pub const Mode = enum(u8) { auto = 0, decode = 1, stream = 2 };

    /// A clip from the bytes of a sound file, which it takes. After an error too.
    pub fn load(a: *Audio, file: []u8, mode: Mode, stop: *const std.atomic.Value(bool)) LoadError!Loaded {
        const c = a.gpa.create(Clip) catch |e| {
            a.gpa.free(file);
            return e;
        };
        c.* = .{ .file = file };
        errdefer c.destroy(a.gpa);
        const d = try decode.Decoder.open(file);
        c.decoder = d;
        c.frames = @intCast(d.frames);
        if (mode == .decode or (mode == .auto and d.frames <= @as(u64, long_seconds) * d.rate)) {
            try a.decodeAll(c, stop);
            d.close();
            c.decoder = null;
            a.gpa.free(c.file);
            c.file = &.{};
        }
        if (stop.load(.monotonic)) return error.Stopped;
        try a.add(c);
        a.tell(.{ .kind = .clip, .body = .{
            .id = c.id,
            .frames = c.frames,
            .channels = d.channels,
            .rate = d.rate,
            .samples = if (c.decoder == null) c.samples.items.ptr else null,
            .loop = .{ .start = d.loop_start, .end = d.loop_end },
        } });
        return .{ .id = c.id, .ns = (@as(u64, c.frames) * ns_per_s + d.rate / 2) / d.rate, .channels = d.channels };
    }

    fn decodeAll(a: *Audio, c: *Clip, stop: *const std.atomic.Value(bool)) LoadError!void {
        const d = c.decoder.?;
        a.clips_lock.lock();
        const room = (max_clip_bytes - a.clip_bytes) / 2;
        a.clips_lock.unlock();
        if (d.frames * d.channels > room) return error.Full;
        try c.samples.ensureTotalCapacityPrecise(a.gpa, @intCast((d.frames + part) * d.channels));
        while (true) {
            if (stop.load(.monotonic)) return error.Stopped;
            if (c.samples.items.len > room) return error.Full;
            const to = try c.samples.addManyAsSlice(a.gpa, part * d.channels);
            const n = try d.read(to);
            c.samples.items.len -= (part - n) * d.channels;
            if (n < part) break;
        }
        // The number of frames in the file was a claim.
        c.frames = @intCast(c.samples.items.len / d.channels);
        if (c.frames == 0) return error.NoSamples;
        // Without memory for a smaller copy, the larger one stays.
        c.samples.shrinkAndFree(a.gpa, c.samples.items.len);
    }

    /// Give the clip an id and count its memory.
    fn add(a: *Audio, c: *Clip) LoadError!void {
        a.clips_lock.lock();
        defer a.clips_lock.unlock();
        if (a.clip_count == mixer_zig.max_clips - 1) return error.TooManyClips;
        const size = c.size();
        if (a.clip_bytes + size > max_clip_bytes) return error.Full;
        while (true) {
            a.made += 1;
            const slot = a.made % mixer_zig.max_clips;
            if (slot != 0 and a.clips[slot] == null) break;
        }
        // Below 2^31. A slot comes back with another id.
        c.id = @intCast(a.made % (1 << 31));
        a.clips[c.id % mixer_zig.max_clips] = c;
        a.clip_count += 1;
        a.clip_bytes += size;
        if (c.decoder != null) {
            a.stream_count += 1;
            // The keeper looks at the rings more often.
            a.keeping.lock();
            a.wake.broadcast();
            a.keeping.unlock();
        }
    }

    pub fn free(a: *Audio, id: u32) void {
        a.clips_lock.lock();
        const known = if (a.clips[id % mixer_zig.max_clips]) |c| c.id == id else false;
        a.clips_lock.unlock();
        if (known) a.tell(.{ .kind = .free, .body = .{ .id = id } });
    }

    // ------------------------------------------------------------ the keeper

    fn keep(a: *Audio) void {
        // Set after a device was lost. A machine that never had one is not asked again and again.
        var retry_at: ?u64 = null;
        while (true) {
            a.keeping.lock();
            const now = sys.nowNs();
            const streams = a.stream_count > 0;
            const parked = if (a.hidden_at) |at| !a.plays_hidden and now -| at >= fade_ms * ns_per_ms else false;
            const wanted = !a.interrupted and !parked;
            const runs = a.runs.raw;
            const idle = wanted == runs and !a.reopen and !a.ending;
            if (idle and !runs) {
                // Nothing happens before a call of the host.
                a.wake.wait(&a.keeping);
                a.keeping.unlock();
                continue;
            }
            if (idle) a.wake.timedWait(&a.keeping, if (streams) 10 else 50);
            const ending = a.ending;
            const again = a.reopen;
            a.reopen = false;
            a.keeping.unlock();
            if (ending) break;

            if (wanted != runs) {
                if (!wanted) {
                    a.device.stop();
                    a.runs.store(false, .release);
                } else if (retry_at == null and a.device.start()) {
                    a.runs.store(true, .release);
                } else retry_at = a.replaceDevice();
            } else if (runs) {
                const due = if (retry_at) |at| now >= at else false;
                if (again or due or a.device.lost()) retry_at = a.replaceDevice();
            } else if (again) retry_at = now;
            a.bury();
            if (a.runs.raw) a.feed();
        }
        a.device.close();
        for (&a.players) |*p| p.end();
    }

    /// Open the default device in place of the one that is there. Returns when to try again.
    fn replaceDevice(a: *Audio) ?u64 {
        if (a.options.silent) {
            _ = a.device.start();
            a.runs.store(true, .release);
            return null;
        }
        // The old device runs until the new one is there, because the search can take long.
        if (Device.openReal(&render, a, rate)) |d| {
            a.device.stop();
            if (d.start()) {
                a.device.close();
                _ = a.started(d);
                return null;
            }
            d.close();
        }
        if (a.device != .silent) if (Device.openSilent(&render, a, rate)) |d| {
            a.device.close();
            a.device = d;
        } else |_| {};
        _ = a.device.start();
        _ = a.started(a.device);
        return sys.nowNs() + 2 * ns_per_s;
    }

    /// Free the clips that no voice plays any more.
    fn bury(a: *Audio) void {
        while (a.gone.pop()) |id| {
            a.clips_lock.lock();
            const slot = &a.clips[id % mixer_zig.max_clips];
            const c = slot.*.?;
            slot.* = null;
            a.clip_count -= 1;
            a.clip_bytes -= c.size();
            if (c.decoder != null) a.stream_count -= 1;
            a.clips_lock.unlock();
            for (&a.players) |*p| if (p.clip == c) p.end();
            c.destroy(a.gpa);
        }
    }

    /// Decode for the streams until each ring is full.
    fn feed(a: *Audio) void {
        var busy = true;
        while (busy) {
            busy = false;
            for (&a.players, &a.mixer.rings) |*p, *ring| {
                const wanted = ring.request() orelse {
                    p.end();
                    continue;
                };
                if (p.serial != wanted.serial) {
                    p.end();
                    a.clips_lock.lock();
                    const c = a.clips[wanted.clip % mixer_zig.max_clips];
                    a.clips_lock.unlock();
                    ring.begin(wanted.serial);
                    p.begin(wanted, if (c != null and c.?.id == wanted.clip) c else null);
                    if (p.done) ring.end();
                }
                if (p.done or ring.space() < part) continue;
                busy = true;
                const n = p.next(&a.samples);
                const channels = p.clip.?.decoder.?.channels;
                if (n > 0) ring.write(a.samples[0 .. n * channels], channels);
                if (p.done) ring.end();
            }
        }
    }
};

const Clip = struct {
    id: u32 = 0,
    /// The bytes of a stream.
    file: []u8,
    samples: std.ArrayList(i16) = .empty,
    frames: u32 = 0,
    /// Of a stream. The players open their own from it.
    decoder: ?decode.Decoder = null,

    fn size(c: *const Clip) usize {
        return c.file.len + 2 * c.samples.items.len;
    }

    fn destroy(c: *Clip, gpa: Allocator) void {
        if (c.decoder) |d| d.close();
        gpa.free(c.file);
        c.samples.deinit(gpa);
        gpa.destroy(c);
    }
};

/// What the keeper decodes for one ring.
const Player = struct {
    /// The request that it follows, 0 for none.
    serial: u32 = 0,
    clip: ?*Clip = null,
    decoder: ?decode.Decoder = null,
    /// The part that repeats. Null: play once.
    loop: ?mixer_zig.Loop = null,
    /// The next frame of `decoder`.
    at: u32 = 0,
    done: bool = true,

    fn begin(p: *Player, wanted: mixer_zig.Ring.Request, clip: ?*Clip) void {
        p.* = .{ .serial = wanted.serial, .clip = clip };
        const c = clip orelse return;
        const d = (c.decoder orelse return).again(c.file) catch return;
        p.decoder = d;
        if (wanted.looped) p.loop = (mixer_zig.Loop{ .start = d.loop_start, .end = d.loop_end }).of(c.frames);
        if (wanted.from > 0) d.seek(wanted.from) catch return;
        p.at = wanted.from;
        p.done = false;
    }

    fn end(p: *Player) void {
        if (p.decoder) |d| d.close();
        p.* = .{};
    }

    /// The next frames, at most `part`. Sets `done` at the end of the file or at an error.
    fn next(p: *Player, out: []i16) u32 {
        const d = p.decoder.?;
        var got: u32 = 0;
        // True after a jump in a loop that gave no frame yet.
        var jumped = false;
        while (got < part) {
            const left = if (p.loop) |l| l.end -| p.at else part;
            const n = if (left == 0) 0 else d.read(out[got * d.channels ..][0 .. @min(part - got, left) * d.channels]) catch 0;
            got += n;
            p.at +|= n;
            if (n > 0) jumped = false;
            if (got == part) break;
            const l = p.loop orelse {
                p.done = true;
                break;
            };
            // An Ogg file can have fewer frames than it says, so the end of the loop is also where no frame comes.
            if (n > 0 and p.at < l.end) continue;
            if (jumped or std.meta.isError(d.seek(l.start))) {
                p.done = true;
                break;
            }
            p.at = l.start;
            jumped = true;
        }
        return got;
    }
};

// ---------------------------------------------------------------- queues

const Kind = enum(u32) { skip, post, clip, free, hide };

const Body = extern struct { id: u32, frames: u32 = 0, channels: u32 = 0, rate: u32 = 0, samples: ?[*]const i16 = null, loop: mixer_zig.Loop = .{} };

const Message = struct { kind: Kind, body: Body };

/// Records of bytes from one writer to one reader. The bytes of a record are in one piece.
const Queue = struct {
    bytes: []align(8) u8,
    /// Counts of bytes since the start.
    written: std.atomic.Value(u64) = .init(0),
    read: std.atomic.Value(u64) = .init(0),

    /// Two times the longest record, so an empty queue takes every record.
    const size = 2 * (max_post + head_len);
    const head_len = 8;

    const Record = struct { kind: Kind, bytes: []const u8, total: u64 };

    /// False: there is no place.
    fn push(q: *Queue, kind: Kind, bytes: []const u8) bool {
        const total = head_len + std.mem.alignForward(usize, bytes.len, 8);
        var at = q.written.raw;
        const to_end = size - at % size;
        const skipped = if (total > to_end) to_end else 0;
        if (at + skipped + total - q.read.load(.acquire) > size) return false;
        if (skipped > 0) {
            q.head(at, .skip, skipped - head_len);
            at += skipped;
        }
        q.head(at, kind, bytes.len);
        @memcpy(q.bytes[at % size + head_len ..][0..bytes.len], bytes);
        q.written.store(at + total, .release);
        return true;
    }

    fn head(q: *Queue, at: u64, kind: Kind, len: usize) void {
        const words: *[2]u32 = @ptrCast(@alignCast(q.bytes[at % size ..][0..8]));
        words.* = .{ @backingInt(kind), @intCast(len) };
    }

    /// The oldest record. `pop` ends its use.
    fn first(q: *const Queue) ?Record {
        const at = q.read.raw;
        if (at == q.written.load(.acquire)) return null;
        const words: *const [2]u32 = @ptrCast(@alignCast(q.bytes[at % size ..][0..8]));
        const len = words[1];
        return .{ .kind = @fromBackingInt(@intCast(words[0])), .bytes = q.bytes[at % size + head_len ..][0..len], .total = head_len + std.mem.alignForward(u64, len, 8) };
    }

    fn pop(q: *Queue, r: Record) void {
        q.read.store(q.read.raw + r.total, .release);
    }
};

/// The ids of clips from the device thread to the keeper. There are fewer clips than places.
const Gone = struct {
    ids: [mixer_zig.max_clips]u32 = undefined,
    written: std.atomic.Value(u32) = .init(0),
    read: std.atomic.Value(u32) = .init(0),

    fn push(g: *Gone, id: u32) void {
        const at = g.written.raw;
        g.ids[at % g.ids.len] = id;
        g.written.store(at +% 1, .release);
    }

    fn pop(g: *Gone) ?u32 {
        const at = g.read.raw;
        if (at == g.written.load(.acquire)) return null;
        defer g.read.store(at +% 1, .release);
        return g.ids[at % g.ids.len];
    }
};

/// The time of the mixer at a time of the frame loop, as `clockOf` in audio.js. A device mixes several
/// ms at once and then waits, so the count of its frames moves in steps. The clock follows the top of
/// the steps: no sample after it is mixed yet, and it runs evenly.
const Clock = struct {
    distance: ?i64 = null,
    last: u64 = 0,
    // The highest steps of this second and of the one before, and the end of this second.
    top: i64 = 0,
    before: i64 = 0,
    end: u64 = 0,

    const jump_ns = 50 * ns_per_ms;

    /// `mixed`: the time that is mixed, null while the device stands.
    fn at(c: *Clock, mixed: ?u64, now: u64) u64 {
        const off = @as(i64, @intCast(mixed orelse {
            c.distance = null;
            return c.last;
        })) - @as(i64, @intCast(now));
        if (c.distance == null or @abs(off - c.distance.?) > jump_ns) {
            c.distance = off;
            c.top = off;
            c.before = off;
            c.end = now + ns_per_s;
        }
        c.top = @max(c.top, off);
        if (now >= c.end) {
            // Down only by 1 ms or more, when the highest step of one to two seconds is that much lower.
            const high = @max(c.top, c.before);
            if (high < c.distance.? - ns_per_ms) c.distance = high;
            c.before = c.top;
            c.top = off;
            c.end = now + ns_per_s;
        }
        c.distance = @max(c.distance.?, off);
        c.last = @max(c.last, @as(u64, @intCast(@max(0, @as(i64, @intCast(now)) + c.distance.?))));
        return c.last;
    }
};

test "a stream repeats the loop of its sound, and plays it once to the end without a loop" {
    // A decoder of a sound whose frames know their number.
    const Fake = struct {
        at: u32 = 0,
        const frames = 10_000;
        var last: @This() = .{};
        fn of(p: *anyopaque) *@This() {
            return @ptrCast(@alignCast(p));
        }
        fn open(_: [*]const u8, _: usize, info: *decode.opus_api.Info) callconv(.c) ?*anyopaque {
            info.* = .{ .channels = 1, .rate = 1000, .frames = frames, .loop_start = 2_000, .loop_end = 7_500 };
            return &last;
        }
        fn again(p: *anyopaque) callconv(.c) ?*anyopaque {
            of(p).at = 0;
            return p;
        }
        fn close(_: *anyopaque) callconv(.c) void {}
        fn read(p: *anyopaque, out: [*]i16, count: u32) callconv(.c) i32 {
            const n = @min(count, frames - of(p).at);
            for (out[0..n], of(p).at..) |*x, i| x.* = @intCast(i);
            of(p).at += n;
            return @intCast(n);
        }
        fn seek(p: *anyopaque, frame: u32) callconv(.c) u32 {
            of(p).at = frame;
            return 1;
        }
        const table: decode.opus_api.Api = .{ .open = open, .again = again, .close = close, .read = read, .seek = seek };
        fn find() ?*const decode.opus_api.Api {
            return &table;
        }
    };
    const before = decode.findOpus;
    defer decode.findOpus = before;
    decode.findOpus = Fake.find;
    var file = decode.opus_magic.*;
    const d = try decode.Decoder.open(&file);
    var c: Clip = .{ .file = &file, .frames = @intCast(d.frames), .decoder = d };
    for ([_]bool{ true, false }) |looped| for ([_]u32{ 0, 4_321 }) |from| {
        var p: Player = .{};
        p.begin(.{ .serial = 1, .clip = 1, .from = from, .looped = looped }, &c);
        var want = from;
        var out: [2 * part]i16 = undefined;
        for (0..12) |_| {
            const n = p.next(&out);
            for (out[0..n]) |x| {
                try std.testing.expectEqual(want, @as(u32, @intCast(x)));
                want += 1;
                if (looped and want == 7_500) want = 2_000;
            }
            if (!looped and p.done) break;
            try std.testing.expectEqual(part, n);
        }
        try std.testing.expect(looped or want == Fake.frames);
        p.end();
    };
}

test "the clock is even, never goes back, and follows a device that lost time" {
    const ms = ns_per_ms;
    var c: Clock = .{};
    // The device mixes 10 ms at once. A frame comes each 4 ms.
    var last: u64 = 0;
    for (0..1000) |i| {
        const now = 1000 * ms + i * 4 * ms;
        const got = c.at((i * 4 / 10 + 1) * 10 * ms, now);
        if (i > 3) try std.testing.expectEqual(4 * ms, got - last);
        last = got;
    }
    // It lost 200 ms. The clock waits until the mixer is there again.
    const lost = 200;
    for (1000..1100) |i| {
        const now = 1000 * ms + i * 4 * ms;
        const mixed = ((i * 4 - lost) / 10 + 1) * 10 * ms;
        const got = c.at(mixed, now);
        try std.testing.expect(got >= last);
        last = got;
        if (i == 1080) try std.testing.expect(got <= mixed + 10 * ms);
    }
    // It stands while the device does.
    try std.testing.expectEqual(last, c.at(null, 9000 * ms));
}

test "the queue gives what it took, up to its size" {
    var prng: std.Random.DefaultPrng = .init(5);
    const r = prng.random();
    const bytes = try std.testing.allocator.alignedAlloc(u8, .of(u64), Queue.size + 64);
    defer std.testing.allocator.free(bytes);
    @memset(bytes, 0xaa);
    var q: Queue = .{ .bytes = bytes[0..Queue.size] };
    const text = try std.testing.allocator.alloc(u8, max_post);
    defer std.testing.allocator.free(text);
    var sent: u32 = 0;
    var got: u32 = 0;
    for (0..20_000) |_| {
        const len = if (r.uintLessThan(u8, 8) == 0) r.uintAtMost(usize, max_post) else r.uintLessThan(usize, 200);
        @memset(text[0..len], @truncate(sent));
        if (q.push(.post, text[0..len])) sent += 1 else try std.testing.expect(sent > got);
        if (r.uintLessThan(u8, 3) == 0) while (q.first()) |x| {
            if (x.kind == .post) {
                for (x.bytes) |b| try std.testing.expectEqual(@as(u8, @truncate(got)), b);
                got += 1;
            }
            q.pop(x);
        };
        try std.testing.expect(q.written.raw - q.read.raw <= Queue.size);
    }
    while (q.first()) |x| q.pop(x);
    // From the start of the ring, two of the longest records fill it.
    q.written.raw = 0;
    q.read.raw = 0;
    try std.testing.expect(q.push(.post, text) and q.push(.post, text) and !q.push(.post, ""));
    try std.testing.expect(got > 1000 and std.mem.allEqual(u8, bytes[Queue.size..], 0xaa));
}

test {
    _ = @import("audio_test.zig");
}
