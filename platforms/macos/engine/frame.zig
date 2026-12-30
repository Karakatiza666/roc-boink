//! The state of the frame loop (core `Frame`; docs/design/gpu-game-design.md 4.8) with no I/O:
//! when a vsync turn and an arrival turn run, when the host's display link runs, and the time and
//! the block of a turn (hostlib/frame). `frame_loop.zig` does the calls; this file is tested on
//! Linux (mutants: tests/macos/loop_mutants.py).
const std = @import("std");
const host_frame = @import("host_frame");
const tt = std.testing;

/// Arrival turns between two vsync turns at most: a list that fails answers at once, so a
/// step that sends one again each turn would spin on the main thread.
pub const max_arrivals = 32;

/// The lists that may wait for the GPU thread: one for the next refresh, and one more for a thread that is late once.
pub const max_lists = 2;

/// A refresh with this many lists `waiting` runs no turn. Else each picture of a GPU that is slower than the
/// display comes later than the one before.
pub fn late(waiting: u32) bool {
    return waiting >= max_lists;
}

pub const Size = struct { width: u32, height: u32 };

/// What one turn is given.
pub const Turn = struct {
    frame: u64,
    /// 0: a vsync turn; n: the n-th arrival turn since that vsync.
    turn: u32,
    now_ns: u64,
    /// When the display shows the frame.
    present_ns: u64,
    /// The time since the last turn of any kind, 0 at the first one.
    gap_ns: u64,
    width: u32,
    height: u32,
    scale: f32,

    /// The words of `Frame.Raw.fixed` but for the audio. `devices.readPads` comes first on a vsync
    /// turn. `rect`: the place of the surface in the window, in the units of the events.
    pub fn block(t: Turn, devices: *host_frame.Devices, rect: ?host_frame.input.Rect) host_frame.Block {
        var b: host_frame.Block = @splat(0);
        host_frame.header(&b, .{ .frame = t.frame, .turn = t.turn, .time = .{ .now_ns = t.now_ns, .present_ns = t.present_ns, .gap_ns = t.gap_ns }, .width = t.width, .height = t.height, .scale = t.scale });
        devices.fill(&b, t.turn == 0, t.now_ns, .{ .width = t.width, .height = t.height, .scale = t.scale, .rect = rect });
        return b;
    }
};

pub const Machine = struct {
    /// `main.game` is there.
    present: bool = false,
    /// `Frame.Spec.surface` is not "": the loop runs only while that element is laid out.
    needs_surface: bool = false,
    surface: ?Size = null,
    /// The window is on screen (not occluded, not minimized).
    visible: bool = true,
    /// The last turn gave `Idle`.
    idle: bool = false,
    /// The last turn gave `on_arrival`.
    on_arrival: bool = false,
    frame: u64 = 0,
    arrivals: u32 = 0,
    clock: host_frame.Clock = .{},
    /// When the display shows the frame of the last vsync turn.
    present_ns: ?u64 = null,
    scale: f32 = 1,

    /// The loop may run a turn at all.
    fn shown(m: *const Machine) bool {
        return m.present and m.visible and (!m.needs_surface or m.surface != null);
    }

    /// The host's display link runs.
    pub fn running(m: *const Machine) bool {
        return m.shown() and !m.idle;
    }

    /// A display refresh: the turn to run, else null. `present_ns` is null when the system does not
    /// tell when the display shows the frame.
    pub fn vsync(m: *Machine, now_ns: u64, present_ns: ?u64, scale: f32) ?Turn {
        if (!m.running()) return null;
        m.frame += 1;
        m.arrivals = 0;
        m.present_ns = present_ns;
        m.scale = scale;
        return m.next(now_ns, 0);
    }

    /// An arrival may start a turn now (also when the last turn gave `Idle`).
    pub fn wantsArrival(m: *const Machine) bool {
        return m.shown() and m.on_arrival and m.frame > 0 and m.arrivals < max_arrivals;
    }

    /// Something arrived for the loop: the arrival turn to run, else null (the next vsync
    /// turn takes what arrived).
    pub fn arrival(m: *Machine, now_ns: u64) ?Turn {
        if (!m.wantsArrival()) return null;
        m.arrivals += 1;
        return m.next(now_ns, m.arrivals);
    }

    fn next(m: *Machine, now_ns: u64, turn: u32) Turn {
        const time = m.clock.turn(now_ns, turn == 0, m.present_ns);
        const size: Size = m.surface orelse .{ .width = 0, .height = 0 };
        return .{ .frame = m.frame, .turn = turn, .now_ns = time.now_ns, .present_ns = time.present_ns, .gap_ns = time.gap_ns, .width = size.width, .height = size.height, .scale = m.scale };
    }

    /// What the turn gave.
    pub fn done(m: *Machine, idle: bool, on_arrival: bool) void {
        m.idle = idle;
        m.on_arrival = on_arrival;
    }

    /// The surface is laid out with this size, or it has no window (null). A loop that gave `Idle`
    /// drew its last frame in the old size, so it runs again.
    pub fn sized(m: *Machine, size: ?Size) void {
        const is_new = !std.meta.eql(m.surface, size);
        if (is_new) m.idle = false;
        m.surface = size;
    }

    /// A handler or a task wrote the model: a loop that gave `Idle` runs again.
    pub fn wrote(m: *Machine) void {
        m.idle = false;
    }
};

// ---------------------------------------------------------------- tests

fn started() Machine {
    return .{ .present = true };
}

test "no game: nothing runs" {
    var m: Machine = .{};
    try tt.expect(!m.running());
    try tt.expectEqual(null, m.vsync(10, 20, 1));
    m.done(false, true);
    try tt.expect(!m.wantsArrival());
}

test "a surface loop runs only while the surface is laid out" {
    var m: Machine = .{ .present = true, .needs_surface = true };
    try tt.expect(!m.running());
    try tt.expectEqual(null, m.vsync(10, 20, 1));
    m.surface = .{ .width = 64, .height = 32 };
    try tt.expect(m.running());
    const t = m.vsync(10, 20, 2).?;
    try tt.expectEqual(64, t.width);
    try tt.expectEqual(32, t.height);
    try tt.expectEqual(2, t.scale);
    m.surface = null;
    try tt.expect(!m.running());
}

test "a hidden window stops vsync and arrival turns" {
    var m = started();
    _ = m.vsync(10, 20, 1).?;
    m.done(false, true);
    m.visible = false;
    try tt.expect(!m.running());
    try tt.expectEqual(null, m.vsync(30, 40, 1));
    try tt.expectEqual(null, m.arrival(31));
    m.visible = true;
    try tt.expect(m.arrival(32) != null);
}

test "a slow GPU: the lists that wait stay few, and a skipped refresh is in the gap of the next turn" {
    var m = started();
    var waiting: u32 = 0;
    var turns: u64 = 0;
    var gaps: u64 = 0;
    // The GPU takes a list at each fifth refresh.
    for (1..101) |i| {
        if (i % 5 == 0) waiting -|= 1;
        if (late(waiting)) continue;
        const t = m.vsync(i * 10, null, 1).?;
        turns += 1;
        gaps += t.gap_ns;
        waiting += 1;
        try tt.expectEqual(turns, t.frame);
        try tt.expect(waiting <= 2);
    }
    try tt.expectEqual(2 + 20, turns);
    try tt.expectEqual((100 - 1) * 10, gaps);
}

test "vsync numbers, gaps and the present time of the display" {
    var m = started();
    const a = m.vsync(1000, 1016, 1).?;
    try tt.expectEqual(1, a.frame);
    try tt.expectEqual(0, a.turn);
    try tt.expectEqual(0, a.gap_ns);
    try tt.expectEqual(1016, a.present_ns);
    const b = m.vsync(1500, 1516, 1).?;
    try tt.expectEqual(2, b.frame);
    try tt.expectEqual(500, b.gap_ns);
    try tt.expectEqual(1516, b.present_ns);
}

test "the shared times (tests/unit/frame_time.txt)" {
    var host: struct {
        m: Machine = started(),

        pub fn start(h: *@This()) void {
            h.* = .{};
        }

        pub fn turn(h: *@This(), vsync: bool, source_ns: u64) [14]u32 {
            const t = (if (vsync) h.m.vsync(source_ns, null, 1) else h.m.arrival(source_ns)).?;
            h.m.done(false, true);
            var devices: host_frame.Devices = .{};
            return t.block(&devices, null)[0..14].*;
        }
    } = .{};
    try host_frame.vectors.expectTimes(&host, true);
}

/// The steps of 1/60 s that `Frame.Clock` runs in the turns of `m` at `sources`, at most 8 in one.
fn steps(m: *Machine, sources: []const u64) u64 {
    const step_ns = std.time.ns_per_s / 60;
    var last: u64 = 0;
    var rest: u64 = 0;
    var count: u64 = 0;
    for (sources) |source| {
        const t = m.vsync(source, null, 1) orelse continue;
        if (last != 0) rest += t.now_ns - last;
        last = t.now_ns;
        count += @min(rest / step_ns, 8);
        rest %= step_ns;
    }
    return count;
}

test "2 s have the same steps at 60, 120 and 144 Hz" {
    var sources: [289]u64 = undefined;
    for ([_]u64{ 60, 120, 144 }) |rate| {
        // A half step more than 2 s, so that no step is at the edge.
        for (sources[0 .. 2 * rate + 1], 0..) |*s, i| s.* = 1_000_000 + (i * (2 * std.time.ns_per_s + 8_000_000)) / (2 * rate);
        var m = started();
        try tt.expectEqual(120, steps(&m, sources[0 .. 2 * rate + 1]));
    }
}

test "a window that is hidden for an hour: one long gap, then the steps of one turn at most" {
    var m = started();
    _ = m.vsync(1000, null, 1).?;
    m.visible = false;
    try tt.expectEqual(null, m.vsync(2000, null, 1));
    m.visible = true;
    const t = m.vsync(std.time.ns_per_hour, null, 1).?;
    try tt.expectEqual(2, t.frame);
    try tt.expectEqual(std.time.ns_per_hour - 1000, t.gap_ns);
    try tt.expectEqual(5_000_000, m.vsync(std.time.ns_per_hour + 5_000_000, null, 1).?.gap_ns);

    var n = started();
    try tt.expectEqual(8, steps(&n, &.{ 1000, std.time.ns_per_hour, std.time.ns_per_hour + 5000 }));
}

test "arrival turns only after on_arrival, counted from each vsync" {
    var m = started();
    try tt.expectEqual(null, m.arrival(5));
    m.done(false, true);
    // No vsync turn yet: an arrival turn has no frame.
    try tt.expectEqual(null, m.arrival(6));
    _ = m.vsync(10, 26, 1).?;
    m.done(false, false);
    try tt.expectEqual(null, m.arrival(11));
    m.done(false, true);
    const a = m.arrival(12).?;
    try tt.expectEqual(1, a.turn);
    try tt.expectEqual(1, a.frame);
    try tt.expectEqual(26, a.present_ns);
    try tt.expectEqual(2, a.gap_ns);
    try tt.expectEqual(2, m.arrival(13).?.turn);
    _ = m.vsync(20, 36, 1).?;
    try tt.expectEqual(1, m.arrival(21).?.turn);
}

test "Idle stops the display link, a write starts it, an arrival turn still runs" {
    var m = started();
    _ = m.vsync(10, 20, 1).?;
    m.done(true, true);
    try tt.expect(!m.running());
    try tt.expectEqual(null, m.vsync(30, 40, 1));
    try tt.expect(m.arrival(31) != null);
    m.wrote();
    try tt.expect(m.running());
}

test "Idle: a new size of the surface gives one turn more, the same size gives none" {
    var m: Machine = .{ .present = true, .needs_surface = true };
    m.sized(.{ .width = 64, .height = 32 });
    _ = m.vsync(10, 20, 1).?;
    m.done(true, false);
    m.sized(.{ .width = 64, .height = 32 });
    try tt.expect(!m.running());
    m.sized(.{ .width = 80, .height = 32 });
    try tt.expectEqual(80, m.vsync(30, 40, 1).?.width);
    m.done(true, false);
    try tt.expect(!m.running());
}

test "arrival turns are bounded until the next vsync" {
    var m = started();
    _ = m.vsync(10, 20, 1).?;
    m.done(false, true);
    for (0..max_arrivals) |i| try tt.expect(m.arrival(11 + i) != null);
    try tt.expectEqual(null, m.arrival(100));
    _ = m.vsync(200, 216, 1).?;
    try tt.expect(m.arrival(201) != null);
}

test "the block of a turn (tests/unit/input_block.txt)" {
    const vectors = host_frame.vectors;
    var devices: host_frame.Devices = .{};
    vectors.playInput(&devices, 1);
    const t: Turn = .{ .frame = 42, .turn = 0, .now_ns = vectors.now_ns, .present_ns = 1_016_000_000, .gap_ns = 16_000_000, .width = 1280, .height = 720, .scale = 2 };
    const got = t.block(&devices, vectors.view.rect);
    const want = try vectors.block();
    try tt.expectEqualSlices(u32, want[0..14], got[0..14]);
    try vectors.expectInput(&got);
}

test "an arrival turn takes no edge" {
    var devices: host_frame.Devices = .{};
    devices.key(0, .down, false, 0);
    var t: Turn = .{ .frame = 1, .turn = 1, .now_ns = 1, .present_ns = 1, .gap_ns = 0, .width = 0, .height = 0, .scale = 1 };
    const pressed = 22;
    try tt.expectEqual(0, t.block(&devices, null)[pressed]);
    t.turn = 0;
    try tt.expectEqual(1, t.block(&devices, null)[pressed]);
}
