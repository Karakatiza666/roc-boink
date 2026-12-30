//! Android: tells the system how long the threads of the frame loop work for a frame (`APerformanceHint`,
//! Android 13 and later), so the cores run as fast as the frames need. Without it the clock follows the
//! mean load. A loop with a step in every third turn then runs that turn at a low clock and misses the refresh.
const std = @import("std");
const builtin = @import("builtin");

pub const is_supported = builtin.abi.isAndroid();

/// The part of a refresh that the work may take. The rest is for work that varies.
const target_percent = 75;
/// Turns whose longest work is told: the turn with a step does not hide behind those without one.
const window = 8;
const longest_refresh_ns = std.time.ns_per_s / 30;

/// The longest work of the last turns, and the shortest time between two of them, which is that of a refresh.
pub const Window = struct {
    work_ns: [window]u64 = @splat(0),
    gap_ns: [window]u64 = @splat(longest_refresh_ns),
    at: usize = 0,
    last_ns: u64 = 0,

    pub fn add(w: *Window, now_ns: u64, work_ns: u64) void {
        w.work_ns[w.at] = work_ns;
        w.gap_ns[w.at] = std.math.clamp(now_ns -| w.last_ns, 1, longest_refresh_ns);
        w.last_ns = now_ns;
        w.at = (w.at + 1) % window;
    }

    pub fn work(w: *const Window) u64 {
        return std.mem.max(u64, &w.work_ns);
    }

    pub fn target(w: *const Window) u64 {
        return std.mem.min(u64, &w.gap_ns) * target_percent / 100;
    }
};

const Session = opaque {};
const Library = struct {
    create: *const fn (manager: *anyopaque, tids: [*]const i32, len: usize, target_ns: i64) callconv(.c) ?*Session,
    update: *const fn (s: *Session, target_ns: i64) callconv(.c) c_int,
    report: *const fn (s: *Session, work_ns: i64) callconv(.c) c_int,
    close: *const fn (s: *Session) callconv(.c) void,
};

extern fn dlopen(name: [*:0]const u8, flags: c_int) ?*anyopaque;
extern fn dlsym(library: *anyopaque, name: [*:0]const u8) ?*anyopaque;
extern fn gettid() i32;
const rtld_now = 2;

pub const Hint = struct {
    turns: Window = .{},
    library: ?Library = null,
    session: ?*Session = null,
    /// The session is for this thread of the GPU service; 0: none was asked for yet.
    gpu_thread: i32 = 0,
    target_ns: u64 = 0,

    /// A vsync turn at `now_ns` of the main thread, which calls this. `turn_ns`: its work, and `gpu` the thread of
    /// the GPU service with the work of its last list.
    pub fn turn(h: *Hint, now_ns: u64, turn_ns: u64, gpu: struct { thread: i32, work_ns: u64 }) void {
        h.turns.add(now_ns, @max(turn_ns, gpu.work_ns));
        if (gpu.thread == 0) return;
        if (gpu.thread != h.gpu_thread) h.open(gpu.thread);
        const session = h.session orelse return;
        const library = h.library.?;
        const target_ns = h.turns.target();
        // The gaps between turns vary by less than this.
        if (@max(target_ns, h.target_ns) - @min(target_ns, h.target_ns) > h.target_ns / 8) {
            h.target_ns = target_ns;
            _ = library.update(session, @intCast(target_ns));
        }
        _ = library.report(session, @intCast(@max(h.turns.work(), 1)));
    }

    /// Android before 13 has no such functions, and a device may have no sessions.
    fn open(h: *Hint, gpu_thread: i32) void {
        h.stop();
        h.gpu_thread = gpu_thread;
        const lib = dlopen("libandroid.so", rtld_now) orelse return;
        const manager_of: *const fn () callconv(.c) ?*anyopaque = @ptrCast(@alignCast(dlsym(lib, "APerformanceHint_getManager") orelse return));
        const library: Library = .{
            .create = @ptrCast(@alignCast(dlsym(lib, "APerformanceHint_createSession") orelse return)),
            .update = @ptrCast(@alignCast(dlsym(lib, "APerformanceHint_updateTargetWorkDuration") orelse return)),
            .report = @ptrCast(@alignCast(dlsym(lib, "APerformanceHint_reportActualWorkDuration") orelse return)),
            .close = @ptrCast(@alignCast(dlsym(lib, "APerformanceHint_closeSession") orelse return)),
        };
        h.library = library;
        h.target_ns = h.turns.target();
        h.session = library.create(manager_of() orelse return, &.{ gettid(), gpu_thread }, 2, @intCast(h.target_ns));
    }

    pub fn stop(h: *Hint) void {
        if (h.session) |s| h.library.?.close(s);
        h.session = null;
        h.gpu_thread = 0;
    }
};

test "the longest work and the shortest gap of the last turns" {
    var w: Window = .{};
    const ms = std.time.ns_per_ms;
    var now: u64 = 1000 * ms;
    for ([_]u64{ 5, 19, 5, 5 }) |work_ms| {
        now += if (work_ms == 5) 16 * ms else 32 * ms;
        w.add(now, work_ms * ms);
    }
    try std.testing.expectEqual(19 * ms, w.work());
    try std.testing.expectEqual(12 * ms, w.target());
    for (0..window) |_| {
        now += 100 * ms;
        w.add(now, ms);
    }
    try std.testing.expectEqual(ms, w.work());
    try std.testing.expectEqual(longest_refresh_ns * target_percent / 100, w.target());
}
