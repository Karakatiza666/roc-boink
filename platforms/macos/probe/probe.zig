//! T4f probe (docs/TEMPLATE_TARGETS.md 3.5, plan M5): can fibers (platforms/dvui/host/
//! fiber.zig) run under a running NSApplication on aarch64 macOS? One task at a time is
//! started, resumed from timer callbacks (each on the main thread's run loop stack) and
//! finished; the task calls back into Swift (Foundation, an autorelease pool) on its own
//! stack and yields from Swift frames too. Single-threaded: every call is on the main thread.
const std = @import("std");
const fiber = @import("fiber");

const Cb = *const fn (i32) callconv(.c) void;

const stack_size = 512 * 1024;
const guard_size = 64 * 1024;

var pool: fiber.Pool = .init(std.heap.page_allocator, .{ .stack_size = stack_size, .guard_size = guard_size, .max_free = 2 });
var main_ctx: fiber.Context = undefined;
var task: fiber.Fiber = undefined;
var stack: fiber.Stack = undefined;
var cb: ?Cb = null;
var steps: i32 = 0;
var finished = false;
var checks_ok = false;
var min_sp: usize = std.math.maxInt(usize);
var resumes: u64 = 0;
var max_used: usize = 0;

fn yieldNow() void {
    fiber.switchTo(&task.ctx, &main_ctx);
}

fn note() void {
    const sp = fiber.stackPointer();
    if (sp < min_sp) min_sp = sp;
}

noinline fn deep(n: u32, acc: *f64) f64 {
    var pad: [32]u64 = undefined;
    pad[n % 32] = n;
    std.mem.doNotOptimizeAway(&pad);
    if (n == 0) {
        note();
        return acc.*;
    }
    acc.* += 0.25;
    return deep(n - 1, acc) + @as(f64, @floatFromInt(pad[n % 32] & 1));
}

fn body(f: *fiber.Fiber) noreturn {
    _ = f;
    var acc: f64 = 0;
    var expect: f64 = 0;
    var i: i32 = 0;
    while (i < steps) : (i += 1) {
        _ = deep(40, &acc); // 10.0 per step, in floating point registers across the yield
        expect += 10.0;
        if (cb) |c| c(i);
        yieldNow();
    }
    checks_ok = acc == expect;
    finished = true;
    while (true) yieldNow(); // never resumed
}

export fn probe_set_cb(c: ?Cb) void {
    cb = c;
}

export fn probe_start(n: i32) i32 {
    steps = n;
    finished = false;
    checks_ok = false;
    min_sp = std.math.maxInt(usize);
    stack = pool.acquire() catch return -1;
    task.prepare(stack, &body);
    return 0;
}

export fn probe_resume() i32 {
    resumes += 1;
    fiber.switchTo(&main_ctx, &task.ctx);
    return if (finished) 1 else 0;
}

export fn probe_yield() void {
    yieldNow();
}

export fn probe_note_sp() void {
    note();
}

export fn probe_finish() i32 {
    if (min_sp != std.math.maxInt(usize)) max_used = @max(max_used, stack.top() - min_sp);
    const ok = finished and checks_ok and min_sp > stack.limit();
    pool.release(stack);
    return @intFromBool(ok);
}

const Bench = struct {
    main: fiber.Context = undefined,
    f: fiber.Fiber = undefined,
    n: u64 = 0,
};
var bench: Bench = .{};

fn benchBody(f: *fiber.Fiber) noreturn {
    while (true) {
        bench.n += 1;
        fiber.switchTo(&f.ctx, &bench.main);
    }
}

fn nowNs() i64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, ts.sec) * 1_000_000_000 + ts.nsec;
}

export fn probe_bench(rounds: i64, ns_total: *i64) i32 {
    const s = pool.acquire() catch return -1;
    bench = .{};
    bench.f.prepare(s, &benchBody);
    const t0 = nowNs();
    var r: i64 = 0;
    while (r < rounds) : (r += 1) fiber.switchTo(&bench.main, &bench.f.ctx);
    ns_total.* = nowNs() - t0;
    pool.release(s);
    return if (bench.n == rounds) 0 else -2;
}

export fn probe_stats(out: *[4]u64) void {
    out.* = .{ max_used, stack_size, resumes, pool.mapped };
}

test "probe task: start, yield, resume, finish, 100 times" {
    steps = 0;
    for (0..100) |_| {
        try std.testing.expectEqual(@as(i32, 0), probe_start(7));
        var n: u32 = 0;
        while (probe_resume() == 0) : (n += 1) if (n > 20) return error.Hang;
        try std.testing.expectEqual(@as(u32, 7), n);
        try std.testing.expectEqual(@as(i32, 1), probe_finish());
    }
    try std.testing.expectEqual(@as(u64, 1), pool.mapped);
    var ns: i64 = 0;
    try std.testing.expectEqual(@as(i32, 0), probe_bench(1000, &ns));
}
