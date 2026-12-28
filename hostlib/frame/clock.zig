//! The time of the turns of a frame loop, by the rule of platforms/web/www/game.js (`turn`).
const std = @import("std");

/// `present_ns` of a frame before the loop knows how long a frame takes: 60 Hz.
const default_interval_ns = 16_666_667;

/// The time words of one turn. `gap_ns` is the time since the last turn of any kind, 0 at the
/// first one. It is not cut after a long pause: `Frame.Clock` limits the steps of the game.
pub const Time = struct { now_ns: u64, present_ns: u64, gap_ns: u64 };

pub const Clock = struct {
    /// The time of the last turn, 0 before the first one.
    last_ns: u64 = 0,
    /// The gap of the last vsync turn that had one.
    interval_ns: u64 = 0,

    /// The time of the turn at `source_ns` on the clock of the host. `present_ns`: when the display
    /// shows the frame, or null on a host that does not know it.
    ///
    /// The source can go back: the time of a vsync can be before the arrival turn that ran last. The
    /// time of the game stands still then, so that the gaps add up to the time that passed.
    pub fn turn(c: *Clock, source_ns: u64, vsync: bool, present_ns: ?u64) Time {
        // `Frame.Clock` reads a time of 0 as "no frame yet".
        const now = @max(source_ns, c.last_ns, 1);
        const gap = if (c.last_ns == 0) 0 else now - c.last_ns;
        c.last_ns = now;
        if (vsync and gap > 0) c.interval_ns = gap;
        const interval = if (c.interval_ns == 0) default_interval_ns else c.interval_ns;
        return .{ .now_ns = now, .present_ns = @max(present_ns orelse now +| interval, now), .gap_ns = gap };
    }
};

const expectEqual = std.testing.expectEqual;

test "the present time of the display is kept, but never before now" {
    var c: Clock = .{};
    try expectEqual(1016, c.turn(1000, true, 1016).present_ns);
    try expectEqual(1020, c.turn(1020, false, 1016).present_ns);
}

test "a source at the end of its range does not overflow" {
    var c: Clock = .{};
    const top = std.math.maxInt(u64);
    _ = c.turn(5, true, null);
    try expectEqual(Time{ .now_ns = top, .present_ns = top, .gap_ns = top - 5 }, c.turn(top, true, null));
}

test "any source: the time never goes back and the gaps add up to the time that passed" {
    var random = std.Random.DefaultPrng.init(7);
    const r = random.random();
    for (0..200) |_| {
        var c: Clock = .{};
        var source: u64 = 1_000_000_000;
        var latest: u64 = 0;
        var first: u64 = 0;
        var sum: u64 = 0;
        for (0..500) |i| {
            const step = r.uintLessThan(u64, 20_000_000);
            source = if (r.uintLessThan(u32, 4) == 0) source -| step else source + step;
            latest = @max(latest, source);
            const t = c.turn(source, r.boolean(), null);
            if (i == 0) first = t.now_ns;
            sum += t.gap_ns;
            try expectEqual(latest, t.now_ns);
            try expectEqual(t.now_ns - first, sum);
            try std.testing.expect(t.present_ns > t.now_ns);
        }
    }
}
