//! Where the samples of the mixer go: the default sound device, or a thread that takes them at the
//! speed of a device when the machine has none. One thread opens, starts, stops and closes it.

const std = @import("std");
const builtin = @import("builtin");
const sys = @import("sys.zig");

/// Fill `frames` frames of left and right. Called on the thread of the device.
pub const Render = *const fn (ctx: *anyopaque, out: [*]f32, frames: u32) callconv(.c) void;

const Real = if (builtin.os.tag.isDarwin()) @import("coreaudio.zig").Output else Miniaudio;

/// device.c.
const Miniaudio = opaque {
    extern fn boink_sound_open(render: Render, ctx: *anyopaque, rate: c_uint) ?*Miniaudio;
    extern fn boink_sound_start(s: *Miniaudio) c_int;
    extern fn boink_sound_stop(s: *Miniaudio) void;
    extern fn boink_sound_lost(s: *Miniaudio) c_int;
    extern fn boink_sound_latency_ns(s: *Miniaudio) c_ulonglong;
    extern fn boink_sound_close(s: *Miniaudio) void;
    extern fn boink_sound_name(s: *Miniaudio) [*:0]const u8;

    const open = boink_sound_open;
    const stop = boink_sound_stop;
    const close = boink_sound_close;
    const latencyNs = boink_sound_latency_ns;
    fn start(s: *Miniaudio) bool {
        return boink_sound_start(s) != 0;
    }
    fn lost(s: *Miniaudio) bool {
        return boink_sound_lost(s) != 0;
    }
};

pub const Device = union(enum) {
    real: *Real,
    silent: *Silent,

    /// The default device, stopped. Null: there is none.
    pub fn openReal(render: Render, ctx: *anyopaque, rate: u32) ?Device {
        return .{ .real = Real.open(render, ctx, rate) orelse return null };
    }

    pub fn openSilent(render: Render, ctx: *anyopaque, rate: u32) error{OutOfMemory}!Device {
        const s = try sys.heap.create(Silent);
        s.* = .{ .render = render, .ctx = ctx, .rate = rate };
        return .{ .silent = s };
    }

    pub fn start(d: Device) bool {
        return switch (d) {
            inline else => |x| x.start(),
        };
    }

    /// When it returns, `render` does not run.
    pub fn stop(d: Device) void {
        switch (d) {
            inline else => |x| x.stop(),
        }
    }

    pub fn close(d: Device) void {
        switch (d) {
            inline else => |x| x.close(),
        }
    }

    /// The device stopped by itself, for example because it was unplugged.
    pub fn lost(d: Device) bool {
        return switch (d) {
            .real => |x| x.lost(),
            .silent => false,
        };
    }

    pub fn latencyNs(d: Device) u64 {
        return switch (d) {
            .real => |x| x.latencyNs(),
            .silent => 0,
        };
    }

    /// The name for a log.
    pub fn name(d: Device) []const u8 {
        return switch (d) {
            .real => |x| if (Real == Miniaudio) std.mem.span(Miniaudio.boink_sound_name(x)) else "Core Audio",
            .silent => "none",
        };
    }
};

/// A device that nobody hears. The clock of the mixer runs as with a real one.
const Silent = struct {
    render: Render,
    ctx: *anyopaque,
    rate: u32,
    thread: ?sys.Thread = null,
    stopping: std.atomic.Value(bool) = .init(false),

    /// 10 ms at 48 kHz.
    const period = 480;
    /// After a longer sleep of the machine or a stop of the process, the time that was lost stays lost.
    const most_late_ns = 200 * std.time.ns_per_ms;

    fn run(s: *Silent) void {
        var out: [2 * period]f32 = undefined;
        const period_ns = period * std.time.ns_per_s / @as(u64, s.rate);
        var due = sys.nowNs();
        while (!s.stopping.load(.acquire)) {
            const now = sys.nowNs();
            if (now > due + most_late_ns) due = now;
            while (due <= now) : (due += period_ns) s.render(s.ctx, &out, period);
            sys.sleepMs(5);
        }
    }

    fn start(s: *Silent) bool {
        if (s.thread != null) return true;
        s.stopping.store(false, .release);
        s.thread = sys.Thread.spawn(Silent, run, s) catch return false;
        return true;
    }

    fn stop(s: *Silent) void {
        s.stopping.store(true, .release);
        if (s.thread) |t| t.join();
        s.thread = null;
    }

    fn close(s: *Silent) void {
        s.stop();
        sys.heap.destroy(s);
    }
};

const Counter = struct {
    frames: std.atomic.Value(u32) = .init(0),

    fn render(ctx: *anyopaque, out: [*]f32, n: u32) callconv(.c) void {
        const c: *Counter = @ptrCast(@alignCast(ctx));
        @memset(out[0 .. 2 * n], 0);
        _ = c.frames.fetchAdd(n, .monotonic);
    }
};

test "the silent device runs in real time, and stands while it is stopped" {
    var c: Counter = .{};
    const d = try Device.openSilent(&Counter.render, &c, 48000);
    defer d.close();
    try std.testing.expect(d.start());
    const from = sys.nowNs();
    sys.sleepMs(300);
    d.stop();
    const passed: f64 = @floatFromInt(sys.nowNs() - from);
    const frames = c.frames.load(.monotonic);
    // Late by at most the pause of the thread on a busy machine.
    const want = passed * 48000 / std.time.ns_per_s;
    try std.testing.expect(@abs(@as(f64, @floatFromInt(frames)) - want) < 0.25 * 48000);
    sys.sleepMs(40);
    try std.testing.expectEqual(frames, c.frames.load(.monotonic));
    try std.testing.expect(d.start());
    sys.sleepMs(60);
    try std.testing.expect(c.frames.load(.monotonic) > frames);
}

test "a real device opens or there is none" {
    var c: Counter = .{};
    const d = Device.openReal(&Counter.render, &c, 48000) orelse return;
    defer d.close();
    try std.testing.expect(d.start());
    sys.sleepMs(200);
    try std.testing.expect(c.frames.load(.monotonic) > 0);
    try std.testing.expect(!d.lost());
}

test {
    // Its functions are found at run time, so its tests run on each system.
    _ = @import("coreaudio.zig");
}
