//! The frame loop of `main.game` (core `Frame`) on DVUI: when a turn runs and what it is given.
//! No Roc, GPU or window call here; `tasks.zig` (`gameTurn`) does those. A turn is one call of
//! `roc_frame`: a vsync turn at each display frame, an arrival turn when reads arrive and the
//! last turn asked for one (`Frame.Out.on_arrival`). Nothing here waits.
const std = @import("std");
// The GPU host has commands.zig inside gpu.zig (one file, one module).
const commands = blk: {
    const m = @import("gpu_commands");
    break :blk if (@hasDecl(m, "commands")) m.commands else m;
};

/// The one source of vsync turns. Two sources: a timer (60 Hz in the plain window loop, every
/// 16 ms of the test clock), and the record slots of the present thread (`window-gpu`, `slot`
/// not null): a free slot is the next vsync, so the display paces the loop.
pub const VsyncSource = struct {
    period_ns: u64 = 16 * std.time.ns_per_ms,
    /// The grid point of the next turn that is not yet taken (timer source).
    next_ns: u64 = 0,
    /// Not occluded, minimized or hidden.
    visible: bool = true,
    /// The source cannot deliver frames (a compositor that holds them back); it stops the loop as
    /// an occluded window does.
    throttled: bool = false,
    /// When a throttled slot source tries again; null: only when the window shows again.
    retry_ns: ?u64 = null,
    /// The slot source: the window has a free record slot. Null: the timer source.
    slot: ?bool = null,
    /// Slot source: a vsync turn was taken and the window has not drawn its frame yet.
    pending: bool = false,

    /// How long a throttled slot source waits before it tries again.
    pub const retry_after_ns = 250 * std.time.ns_per_ms;

    pub fn stopped(v: VsyncSource) bool {
        return !v.visible or v.throttled;
    }

    pub fn due(v: VsyncSource, now: u64) bool {
        if (v.slot) |free| return free and !v.pending;
        return now >= v.next_ns;
    }

    /// The time until the next turn is due; null when a wake of the present thread tells.
    pub fn wait(v: VsyncSource, now: u64) ?u64 {
        if (v.slot != null) return if (v.due(now)) 0 else null;
        return v.next_ns -| now;
    }

    pub fn taken(v: *VsyncSource, now: u64) void {
        v.next_ns = v.following(now);
        v.pending = v.slot != null;
    }

    /// The present thread held a frame back: stop until `retry` or until the window shows again.
    pub fn throttle(v: *VsyncSource, now: u64) void {
        v.throttled = true;
        v.retry_ns = now +| retry_after_ns;
    }

    /// The window shows again, or the retry time came.
    pub fn resumed(v: *VsyncSource) void {
        v.throttled = false;
        v.retry_ns = null;
    }

    pub fn retry(v: *VsyncSource, now: u64) bool {
        const at = v.retry_ns orelse return false;
        if (now < at) return false;
        v.resumed();
        return true;
    }

    /// The first grid point after `after`.
    pub fn following(v: VsyncSource, after: u64) u64 {
        return (after / v.period_ns +| 1) *| v.period_ns;
    }
};

pub const Turn = struct { frame: u64, turn: u32, now_ns: u64, present_ns: u64, gap_ns: u64 };

pub const Size = struct { w: u32, h: u32 };

pub const State = struct {
    vsync: VsyncSource = .{},
    /// Device pixels of one CSS pixel.
    scale: f32 = 1,
    /// The write epoch at the last turn that answered `Idle`; null while the loop runs.
    idle_epoch: ?u64 = null,
    frame: u64 = 0,
    /// Arrival turns since the last vsync turn.
    arrivals: u32 = 0,
    /// Arrival turns of the run.
    arrival_turns: u64 = 0,
    /// The last turn set `on_arrival`.
    on_arrival: bool = false,
    last_ns: u64 = 0,
    /// Reads of the frame lists with no answer yet.
    reads_out: u32 = 0,
    /// `Frame.Raw.readbacks` and `Frame.Raw.events` for the next turn. With `mail`, their
    /// allocator in `tasks.zig` (`roc_block`) gives blocks that are Roc lists: a turn lends them
    /// to Roc with no copy (perf-010 P12). Give every call here the same allocator.
    readbacks: std.ArrayList(u8) = .empty,
    events: std.ArrayList(u8) = .empty,
    /// `Frame.Raw.mail`: the answers of the services, the contract word first, or empty.
    mail: std.ArrayList(u8) = .empty,

    pub fn deinit(s: *State, gpa: std.mem.Allocator) void {
        s.readbacks.deinit(gpa);
        s.events.deinit(gpa);
        s.mail.deinit(gpa);
        s.* = .{};
    }

    /// Vsync turns run: the surface is there, the source delivers, and the loop is not idle or a
    /// write came since it went idle.
    pub fn running(s: *const State, surface: bool, epoch: u64) bool {
        if (!surface or s.vsync.stopped()) return false;
        return s.idle_epoch == null or s.idle_epoch.? != epoch;
    }

    /// An arrival turn is due: asked for, the loop is not stopped, and reads arrived.
    pub fn arrivalDue(s: *const State, surface: bool) bool {
        return s.on_arrival and surface and !s.vsync.stopped() and s.readbacks.items.len + s.mail.items.len > 0;
    }

    /// The input of the turn at `now` (the scheduler's clock). `arrival`: between two vsyncs.
    pub fn begin(s: *State, now: u64, arrival: bool) Turn {
        if (arrival) {
            s.arrivals += 1;
            s.arrival_turns += 1;
        } else {
            s.arrivals = 0;
            s.frame += 1;
            s.vsync.taken(now);
        }
        // `Frame.Clock` reads a time of 0 as "no frame yet".
        const t = now + 1;
        const gap = if (s.last_ns == 0) 0 else t -| s.last_ns;
        s.last_ns = t;
        return .{ .frame = s.frame, .turn = s.arrivals, .now_ns = t, .present_ns = s.vsync.following(now) + 1, .gap_ns = gap };
    }

    /// The end of a turn: `idle` is `Out.run`.
    pub fn end(s: *State, on_arrival: bool, idle: bool, epoch: u64) void {
        s.on_arrival = on_arrival;
        s.idle_epoch = if (idle) epoch else null;
        s.readbacks.clearRetainingCapacity();
        s.events.clearRetainingCapacity();
        s.mail.clearRetainingCapacity();
    }

    /// What the GPU thread gave: the readback records and the report records, each with the
    /// contract word first, or empty.
    pub fn take(s: *State, gpa: std.mem.Allocator, readbacks: []const u8, events: []const u8) !void {
        s.reads_out -|= countRecords(readbacks);
        try append(&s.readbacks, gpa, readbacks);
        try append(&s.events, gpa, events);
    }

    /// Count the reads of a list that goes to the GPU thread (each gets one answer record).
    pub fn sent(s: *State, list: []const u8) void {
        var it = commands.Iterator.init(list) catch return;
        while (it.next() catch return) |r| {
            const cmd = commands.decode(r) catch continue;
            if (cmd == .read or cmd == .time_sections) s.reads_out += 1;
        }
    }

    /// A list that no GPU thread takes: an `Unsupported` report for the next turn.
    pub fn refused(s: *State, gpa: std.mem.Allocator, why: []const u8) !void {
        try commands.putReport(&s.events, gpa, commands.unsupported, 0, why);
    }
};

/// The `Post` records of a list to `sink`, in order; true when the list goes to the GPU thread
/// (it has a record for the GPU, or it is broken and the thread reports it). Posts go only from
/// a list that the replay can run: none from a broken one or from a render pass in an arrival
/// list (R12, T5).
///
/// A port from `host_port` up is a service of the host (core `Audio`, `Controls`). This host has
/// none, so its posts are dropped with no mail and no report.
///
/// One walk of the list (perf-010 P11): the first `max_held` posts are held and given after it;
/// only a list with more posts is walked a second time.
pub fn route(list: []const u8, arrival: bool, sink: anytype) bool {
    var it = commands.Iterator.init(list) catch return true;
    var gpu = false;
    var held: [max_held]Post = undefined;
    var n: usize = 0;
    var more = false;
    while (it.next() catch return true) |r| {
        // A render record is the GPU thread's to check, as on web and Blitz: by its op here.
        if (commands.isRender(r.op)) {
            if (arrival and r.op == 0x0101) return true;
            gpu = true;
            continue;
        }
        switch (commands.decode(r) catch return true) {
            .post => |p| if (p.port < host_port) {
                if (n < max_held) {
                    held[n] = p;
                    n += 1;
                } else more = true;
            },
            .nothing => {},
            else => gpu = true,
        }
    }
    if (!more) {
        for (held[0..n]) |p| sink.post(p.port, p.stamp, p.data);
        return gpu;
    }
    it = commands.Iterator.init(list) catch return true;
    while (it.next() catch return true) |r| {
        switch (commands.decode(r) catch return true) {
            .post => |p| if (p.port < host_port) sink.post(p.port, p.stamp, p.data),
            else => {},
        }
    }
    return gpu;
}

const host_port: u32 = 0x80000000;

const Post = @FieldType(commands.Cmd, "post");
/// The posts that `route` holds in its one walk.
const max_held = 32;

/// Records onto records: the contract word once.
fn append(to: *std.ArrayList(u8), gpa: std.mem.Allocator, from: []const u8) !void {
    if (from.len <= 4) return;
    try to.appendSlice(gpa, if (to.items.len == 0) from else from[4..]);
}

/// The answers in a readback list: each starts with its length in words.
fn countRecords(b: []const u8) u32 {
    var at: usize = 4;
    var n: u32 = 0;
    while (at + 4 <= b.len) : (n += 1) {
        const len = 4 * @as(usize, commands.word(b[at..], 0));
        if (len < 32) break;
        at += len;
    }
    return n;
}

/// `Frame.Raw.fixed` (core `Frame.decode`): contract 1, 14 words.
pub fn fixed(t: Turn, size: Size, scale: f32) [56]u8 {
    const words = [14]u32{
        1,                       14,
        @truncate(t.frame),      @truncate(t.frame >> 32),
        @truncate(t.now_ns),     @truncate(t.now_ns >> 32),
        @truncate(t.present_ns), @truncate(t.present_ns >> 32),
        @truncate(t.gap_ns),     @truncate(t.gap_ns >> 32),
        size.w,                  size.h,
        @bitCast(scale),         t.turn,
    };
    var out: [56]u8 = undefined;
    for (words, 0..) |w, i| std.mem.writeInt(u32, out[i * 4 ..][0..4], w, .little);
    return out;
}

// ------------------------------------------------------------------ tests

const TestSink = struct {
    ports: std.ArrayList(u32) = .empty,
    fn post(t: *TestSink, port: u32, _: u64, _: []const u8) void {
        t.ports.append(std.testing.allocator, port) catch unreachable;
    }
};

fn putWord(l: *std.ArrayList(u8), w: u32) !void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, w, .little);
    try l.appendSlice(std.testing.allocator, &b);
}

/// A list with `n` posts (port i, no data), then `tail` (a raw record) if any.
fn postList(n: u32, tail: []const u32) !std.ArrayList(u8) {
    var l: std.ArrayList(u8) = .empty;
    try putWord(&l, 1);
    for (0..n) |i| {
        try putWord(&l, 0x0601 | 5 << 16);
        for ([_]u32{ @intCast(i), 0, 0, 0 }) |w| try putWord(&l, w);
    }
    for (tail) |w| try putWord(&l, w);
    return l;
}

test "route: a post to a host service goes nowhere, in one walk or two" {
    for ([_]u32{ 1, max_held + 1 }) |n| {
        var l = try postList(n, &.{ 0x0601 | 5 << 16, host_port, 0, 0, 0, 0x0601 | 5 << 16, 0xFFFFFFFF, 0, 0, 0, 0x0601 | 5 << 16, host_port - 1, 0, 0, 0 });
        defer l.deinit(std.testing.allocator);
        var sink: TestSink = .{};
        defer sink.ports.deinit(std.testing.allocator);
        try std.testing.expect(!route(l.items, false, &sink));
        try std.testing.expectEqual(@as(usize, n + 1), sink.ports.items.len);
        try std.testing.expectEqual(host_port - 1, sink.ports.items[n]);
    }
}

test "sent: a `ReadBuffer` and a `TimeSections` each have one answer" {
    var l: std.ArrayList(u8) = .empty;
    defer l.deinit(std.testing.allocator);
    for ([_]u32{ 1, 0x0402 | 4 << 16, 9, 0, 0, 0x0208 | 8 << 16, 1, 0, 0, 4, 1, 0, 0, 0x0401 | 2 << 16, 0 }) |w| try putWord(&l, w);
    var s: State = .{};
    s.sent(l.items);
    try std.testing.expectEqual(@as(u32, 2), s.reads_out);
}

test "route: the posts in order, in one walk or two; none from a broken list" {
    for ([_]u32{ 0, 2, max_held, max_held + 9 }) |n| {
        var l = try postList(n, &.{});
        defer l.deinit(std.testing.allocator);
        var sink: TestSink = .{};
        defer sink.ports.deinit(std.testing.allocator);
        try std.testing.expect(!route(l.items, false, &sink));
        try std.testing.expectEqual(@as(usize, n), sink.ports.items.len);
        for (sink.ports.items, 0..) |p, i| try std.testing.expectEqual(@as(u32, @intCast(i)), p);
    }
    for ([_]u32{ 3, max_held + 2 }) |n| {
        // A record of an unknown op after the posts: the GPU thread reports it, no post goes.
        var l = try postList(n, &.{0x0777 | 1 << 16});
        defer l.deinit(std.testing.allocator);
        var sink: TestSink = .{};
        defer sink.ports.deinit(std.testing.allocator);
        try std.testing.expect(route(l.items, false, &sink));
        try std.testing.expectEqual(@as(usize, 0), sink.ports.items.len);
    }
}
