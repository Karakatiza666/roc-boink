//! The threads that compile pipelines, so that the GPU thread G goes on with frames and uploads.
//! A driver takes 5 to 70 ms for one pipeline on a phone, and the first scene of a game has about 20.
//!
//! | Thread | Does |
//! | --- | --- |
//! | G | parses a request (kinds 121 and 134), queues what is not in the cache, puts the results into the handle table in the order of the request, answers |
//! | A helper | makes one pipeline at a time, and ends when the queue is empty |
//!
//! A helper touches only its item, the device and the allocator. Its errors come through the sink of
//! its own thread (`gpu.Sink`), so they never mix with those of G.
const std = @import("std");
const builtin = @import("builtin");
const gpu = @import("gpu.zig");

/// The most helpers. A phone has 4 or 5 fast cores.
pub const max_helpers = 4;

pub fn Pool(comptime Item: type, comptime work: fn (*Item) void) type {
    return struct {
        const P = @This();

        gpa: std.mem.Allocator,
        /// Called on a helper after each item.
        woken: *const fn (ctx: *anyopaque) void,
        ctx: *anyopaque,
        /// 0: G makes the items itself, one in each round (`step`).
        helpers: u32 = 0,
        m: gpu.Lock = .{},
        queue: std.ArrayList(*Item) = .empty,
        stopping: bool = false,
        slots: [max_helpers]Slot = @splat(.{}),

        /// `ended`: the thread takes no item any more. Under the lock.
        const Slot = struct { thread: ?gpu.Thread = null, ended: bool = false, pool: *P = undefined };

        /// G: queue an item. A helper that cannot start is no error: `step` makes the items then.
        pub fn add(p: *P, item: *Item) error{OutOfMemory}!void {
            p.m.lock();
            defer p.m.unlock();
            try p.queue.append(p.gpa, item);
            for (p.slots[0..p.helpers]) |*s| {
                if (s.thread) |t| {
                    if (!s.ended) continue;
                    t.join();
                }
                s.* = .{ .pool = p };
                s.thread = gpu.Thread.spawn(run, s) catch null;
                break;
            }
        }

        fn run(ctx: *anyopaque) void {
            const s: *Slot = @ptrCast(@alignCast(ctx));
            if (comptime builtin.abi.isAndroid()) stayOnFastCores();
            while (s.pool.take(s)) |item| {
                work(item);
                s.pool.woken(s.pool.ctx);
            }
        }

        fn take(p: *P, s: ?*Slot) ?*Item {
            p.m.lock();
            defer p.m.unlock();
            if (!p.stopping and p.queue.items.len > 0) return p.queue.orderedRemove(0);
            if (s) |x| x.ended = true;
            return null;
        }

        /// G: whether `step` has an item to make.
        pub fn idle(p: *P) bool {
            p.m.lock();
            defer p.m.unlock();
            return p.queue.items.len == 0 or p.helping();
        }

        fn helping(p: *const P) bool {
            for (&p.slots) |*s| if (s.thread != null and !s.ended) return true;
            return false;
        }

        /// G: with no helper, make one item.
        pub fn step(p: *P) void {
            if (p.idle()) return;
            work(p.take(null) orelse return);
        }

        /// G: wait for the helpers. An item that no helper took is never made.
        pub fn stop(p: *P) void {
            p.m.lock();
            p.stopping = true;
            p.m.unlock();
            for (&p.slots) |*s| if (s.thread) |t| t.join();
            p.queue.deinit(p.gpa);
        }
    };
}

/// A request waits for its last pipeline, which takes three times as long on a slow core of a phone. The fast
/// cores have half of the capacity of the fastest or more. Without the numbers of the system: every core.
fn stayOnFastCores() void {
    const linux = std.os.linux;
    var capacity: [32]u32 = @splat(0);
    var most: u32 = 0;
    for (&capacity, 0..) |*x, i| {
        var name: [64]u8 = undefined;
        const path = std.fmt.bufPrintSentinel(&name, "/sys/devices/system/cpu/cpu{d}/cpu_capacity", .{i}, 0) catch return;
        const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
        if (fd < 0) break;
        defer _ = std.c.close(fd);
        var text: [16]u8 = undefined;
        const n = std.c.read(fd, &text, text.len);
        if (n <= 0) return;
        x.* = std.fmt.parseInt(u32, std.mem.trim(u8, text[0..@intCast(n)], " \n"), 10) catch return;
        most = @max(most, x.*);
    }
    var set: linux.cpu_set_t = @splat(0);
    for (capacity, 0..) |x, i| if (x > 0 and x * 2 >= most) {
        set[0] |= @as(usize, 1) << @intCast(i);
    };
    if (most > 0) linux.sched_setaffinity(0, &set) catch {};
}
