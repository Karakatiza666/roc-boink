//! `libboink_times`: a line in the log of Android every 2 seconds with the times of the parts of a frame
//! (times_api.zig), in ms: the median, the 90th percentile and the longest since the last line.
const std = @import("std");
const builtin = @import("builtin");
const table = @import("times_api.zig");
const Part = table.Part;

const report_every_ns = 2 * std.time.ns_per_s;
/// Two seconds at 120 Hz, with room for lists of arrival turns.
const max_samples = 512;
const max_passes = 16;
const pass_row = @backingInt(Part.pass);

/// The samples of one part since the last line, in us.
const Samples = struct {
    us: [max_samples]u32 = undefined,
    len: usize = 0,

    fn add(s: *Samples, ns: u64) void {
        if (s.len == max_samples) return;
        s.us[s.len] = std.math.lossyCast(u32, ns / std.time.ns_per_us);
        s.len += 1;
    }

    /// " NAME P50/P90/MAX", and no samples after it.
    fn write(s: *Samples, w: *std.Io.Writer, name: []const u8) !void {
        if (s.len == 0) return;
        const us = s.us[0..s.len];
        std.mem.sortUnstable(u32, us, {}, std.sort.asc(u32));
        try w.print(" | {s} {d:.1} {d:.1} {d:.1}", .{ name, ms(us[us.len / 2]), ms(us[us.len * 9 / 10]), ms(us[us.len - 1]) });
        s.len = 0;
    }

    fn ms(us: u32) f64 {
        return @as(f64, @floatFromInt(us)) / 1000;
    }
};

pub const Report = struct {
    rows: [pass_row + max_passes]Samples = @splat(.{}),
    passes: [max_passes]table.Pass = @splat(.{}),
    skipped: u32 = 0,
    last_ns: u64 = 0,
    /// Of the list that is encoded.
    write_ns: u64 = 0,
    submit_ns: u64 = 0,

    pub fn add(r: *Report, part: Part, index: u32, ns: u64) void {
        if (index < max_passes) r.rows[@backingInt(part) + index].add(ns);
    }

    pub fn end(r: *Report, part: Part, ns: u64) void {
        switch (part) {
            .write => r.write_ns += ns,
            .submit => r.submit_ns += ns,
            .encode => {
                r.add(.encode, 0, ns -| (r.write_ns + r.submit_ns));
                r.add(.write, 0, r.write_ns);
                r.add(.submit, 0, r.submit_ns);
                r.write_ns = 0;
                r.submit_ns = 0;
            },
            else => r.add(part, 0, ns),
        }
    }

    /// The line when it is time for one, in `buf`.
    pub fn line(r: *Report, now_ns: u64, buf: []u8) ?[]const u8 {
        if (r.last_ns == 0) r.last_ns = now_ns;
        const span_ns = now_ns -| r.last_ns;
        if (span_ns < report_every_ns) return null;
        r.last_ns = now_ns;
        var w: std.Io.Writer = .fixed(buf);
        // A line that is too long for the log ends early.
        r.write(&w, span_ns) catch {};
        for (&r.rows) |*s| s.len = 0;
        r.skipped = 0;
        return w.buffered();
    }

    fn write(r: *Report, w: *std.Io.Writer, span_ns: u64) !void {
        const turns: f64 = @floatFromInt(r.rows[@backingInt(Part.turn)].len);
        try w.print("{d:.1} turns/s, skipped {d}", .{ turns * std.time.ns_per_s / @as(f64, @floatFromInt(span_ns)), r.skipped });
        for (r.rows[0..pass_row], 0..) |*s, i| try s.write(w, @tagName(@as(Part, @fromBackingInt(@intCast(i)))));
        for (r.rows[pass_row..], r.passes, 0..) |*s, p, i| {
            var name: [64]u8 = undefined;
            const text = if (p.width == 0)
                std.fmt.bufPrint(&name, "{d}: compute", .{i})
            else
                std.fmt.bufPrint(&name, "{d}: {d}x{d}{s}{s}", .{ i, p.width, p.height, if (p.has_color) " colour" else "", if (p.has_depth) " depth" else "" });
            try s.write(w, text catch unreachable);
        }
    }
};

extern fn __android_log_write(prio: c_int, tag: [*:0]const u8, text: [*:0]const u8) c_int;
extern fn clock_gettime(clock: c_int, ts: *std.os.linux.timespec) c_int;
const log_info = 4;
const monotonic = 1;

pub const std_options: std.Options = .{ .signal_stack_size = null, .allow_stack_tracing = false, .networking = false };
pub const panic = std.debug.no_panic;

var report: Report = .{};
/// The main thread and the GPU thread both add. Each holds it for less than a microsecond, but for the line.
var busy: std.atomic.Value(bool) = .init(false);

fn lock() void {
    while (busy.swap(true, .acquire)) std.atomic.spinLoopHint();
}

fn now() callconv(.c) u64 {
    var ts: std.os.linux.timespec = undefined;
    _ = clock_gettime(monotonic, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

fn add(part: Part, index: u32, ns: u64) callconv(.c) void {
    lock();
    defer busy.store(false, .release);
    report.add(part, index, ns);
}

fn end(part: Part, start_ns: u64) callconv(.c) void {
    const end_ns = now();
    // The log cuts a longer text.
    var buf: [1000:0]u8 = undefined;
    const text = text: {
        lock();
        defer busy.store(false, .release);
        report.end(part, end_ns -| start_ns);
        if (part != .turn) return;
        break :text report.line(end_ns, &buf) orelse return;
    };
    buf[text.len] = 0;
    _ = __android_log_write(log_info, "BoinkTimes", &buf);
}

fn setPass(index: u32, pass: table.Pass) callconv(.c) void {
    lock();
    defer busy.store(false, .release);
    if (index < max_passes) report.passes[index] = pass;
}

fn skip() callconv(.c) void {
    lock();
    defer busy.store(false, .release);
    report.skipped += 1;
}

pub const boink_times_api: table.Api = .{ .now = &now, .end = &end, .add = &add, .pass = &setPass, .skipped = &skip };
comptime {
    if (builtin.abi.isAndroid()) @export(&boink_times_api, .{ .name = "boink_times_api" });
}

test "a line has each part with its median, its 90th percentile and its longest time" {
    var r: Report = .{};
    var buf: [1000]u8 = undefined;
    try std.testing.expectEqual(null, r.line(5, &buf));
    for (1..11) |i| r.add(.turn, 0, i * std.time.ns_per_ms);
    r.add(.pass, 1, 2_500_000);
    r.passes[1] = .{ .width = 64, .height = 32, .has_depth = true };
    r.skipped = 3;
    try std.testing.expectEqual(null, r.line(5 + report_every_ns - 1, &buf));
    try std.testing.expectEqualStrings("5.0 turns/s, skipped 3 | turn 6.0 10.0 10.0 | 1: 64x32 depth 2.5 2.5 2.5", r.line(5 + report_every_ns, &buf).?);
    try std.testing.expectEqualStrings("0.0 turns/s, skipped 0", r.line(5 + 2 * report_every_ns, &buf).?);
}
test "the writes and submissions of a list are not in the time of its encoding" {
    var r: Report = .{};
    var buf: [1000]u8 = undefined;
    _ = r.line(1, &buf);
    for ([_]u64{ 1, 2 }) |ms| r.end(.write, ms * std.time.ns_per_ms);
    r.end(.submit, 4 * std.time.ns_per_ms);
    r.end(.encode, 9 * std.time.ns_per_ms);
    r.end(.encode, std.time.ns_per_ms);
    try std.testing.expectEqualStrings("0.0 turns/s, skipped 0 | encode 2.0 2.0 2.0 | write 3.0 3.0 3.0 | submit 4.0 4.0 4.0", r.line(1 + report_every_ns, &buf).?);
}
test "more samples or passes than there is room for are left out" {
    var r: Report = .{};
    for (0..max_samples + 9) |_| r.add(.gpu, 0, std.math.maxInt(u64));
    r.add(.pass, max_passes, 1);
    try std.testing.expectEqual(max_samples, r.rows[@backingInt(Part.gpu)].len);
}
