//! The frame loop of `main.game` (core `Frame`) on DVUI: when a turn runs and what it is given.
//! No Roc, GPU or window call here; `tasks.zig` (`gameTurn`) does those. A turn is one call of
//! `roc_frame`: a vsync turn at each display frame, an arrival turn when reads arrive and the
//! last turn asked for one (`Frame.Out.on_arrival`). Nothing here waits.
const std = @import("std");
const host_frame = @import("host_frame");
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
    clock: host_frame.Clock = .{},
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
        const time = s.clock.turn(now, !arrival, null);
        return .{ .frame = s.frame, .turn = s.arrivals, .now_ns = time.now_ns, .present_ns = time.present_ns, .gap_ns = time.gap_ns };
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

/// The `Post` records of a list to `sink`; true when the list goes to the GPU thread
/// (hostlib/frame/route.zig). This host has no service of its own (core `Audio`, `Controls`), so a
/// post to one is dropped with no mail and no report.
pub const route = host_frame.route;

const host_port = host_frame.host_port;
const max_held = host_frame.max_held;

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

/// The header of `Frame.Raw.fixed` (hostlib/frame/fixed.zig); `controls.put` gives the rest.
pub fn fixed(t: Turn, size: Size, scale: f32) [4 * host_frame.fixed.header_words]u8 {
    var b: host_frame.Block = @splat(0);
    host_frame.header(&b, .{ .frame = t.frame, .turn = t.turn, .time = .{ .now_ns = t.now_ns, .present_ns = t.present_ns, .gap_ns = t.gap_ns }, .width = size.w, .height = size.h, .scale = scale });
    var out: [4 * host_frame.fixed.header_words]u8 = undefined;
    host_frame.putBytes(&out, b[0..host_frame.fixed.header_words]);
    return out;
}

// ------------------------------------------------------------------ tests

const TestSink = struct {
    ports: std.ArrayList(u32) = .empty,
    pub fn post(t: *TestSink, port: u32, _: u64, _: []const u8) void {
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

test "the shared lists (tests/unit/frame_route.txt)" {
    try host_frame.vectors.expectRoutes(route);
}

/// `fixed` of a turn, as words.
fn headerOf(t: Turn, size: Size, scale: f32) [14]u32 {
    const bytes = fixed(t, size, scale);
    var words: [14]u32 = undefined;
    for (&words, 0..) |*w, i| w.* = commands.word(bytes[4 * i ..], 0);
    return words;
}

test "the shared times (tests/unit/frame_time.txt)" {
    var host: struct {
        s: State = .{},

        pub fn start(h: *@This()) void {
            h.* = .{};
        }

        pub fn turn(h: *@This(), vsync: bool, source_ns: u64) [14]u32 {
            return headerOf(h.s.begin(source_ns, !vsync), .{ .w = 0, .h = 0 }, 1);
        }
    } = .{};
    try host_frame.vectors.expectTimes(&host, true);
}

test "the header of tests/unit/input_block.txt" {
    const want = try host_frame.vectors.block();
    const got = headerOf(.{ .frame = 42, .turn = 0, .now_ns = 1_000_000_000, .present_ns = 1_016_000_000, .gap_ns = 16_000_000 }, .{ .w = 1280, .h = 720 }, 2);
    try std.testing.expectEqualSlices(u32, want[0..14], &got);
}

/// The time that the turns of `s` count from 1 ms to `end`, with a wake at each refresh of a display
/// of `rate` Hz, and the number of turns.
fn play(s: *State, rate: u64, end: u64) struct { ns: u64, turns: u64 } {
    var ns: u64 = 0;
    var turns: u64 = 0;
    var i: u64 = 0;
    while (true) : (i += 1) {
        const now = std.time.ns_per_ms + i * std.time.ns_per_s / rate;
        if (now > end) return .{ .ns = ns, .turns = turns };
        if (!s.running(true, 0) or !s.vsync.due(now)) continue;
        ns += s.begin(now, false).gap_ns;
        turns += 1;
        s.vsync.pending = false;
    }
}

test "a display of 60, 120 or 144 Hz gives a turn a refresh, and the same time" {
    for ([_]u64{ 60, 120, 144 }) |rate| {
        var s: State = .{ .vsync = .{ .slot = true } };
        const got = play(&s, rate, 1001 * std.time.ns_per_ms);
        try std.testing.expectEqual(rate + 1, got.turns);
        try std.testing.expectEqual(std.time.ns_per_s, got.ns);
    }
}

test "a hidden window runs no turn, and the next one has the whole pause" {
    var s: State = .{};
    _ = s.begin(5, false);
    s.vsync.visible = false;
    s.on_arrival = true;
    try s.mail.appendSlice(std.testing.allocator, &.{ 1, 0, 0, 0, 0 });
    defer s.deinit(std.testing.allocator);
    try std.testing.expect(!s.running(true, 0));
    try std.testing.expect(!s.arrivalDue(true));
    s.vsync.visible = true;
    try std.testing.expect(s.running(true, 0));
    try std.testing.expect(s.arrivalDue(true));
    try std.testing.expectEqual(std.time.ns_per_hour - 5, s.begin(std.time.ns_per_hour, false).gap_ns);
}
