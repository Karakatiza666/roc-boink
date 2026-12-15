//! ABI harness of the Android task runtime (A5): malloc alignment and page geometry. It runs natively
//! in `zig build android-runtime-test` and on bionic through scripts/android-runtime.sh (device or
//! emulator); `zig build android-runtime` only cross-builds it.
//! The module `sched` is platforms/dvui/host/sched.zig (the same scheduler as DVUI and macOS).
const std = @import("std");
const testing = std.testing;
const sched = @import("sched");
const fiber = sched.fiber;

test "malloc and realloc give 16-byte aligned blocks (Roc needs it)" {
    const sizes = [_]usize{ 1, 7, 16, 17, 100, 4096, 100_000 };
    for (sizes) |n| {
        const p: [*]u8 = @ptrCast(std.c.malloc(n) orelse return error.OutOfMemory);
        try testing.expectEqual(@as(usize, 0), @intFromPtr(p) % 16);
        const q: [*]u8 = @ptrCast(std.c.realloc(p, n * 2 + 1) orelse return error.OutOfMemory);
        try testing.expectEqual(@as(usize, 0), @intFromPtr(q) % 16);
        std.c.free(q);
    }
}

test "the page size is a power of two and the stack geometry fits 4 KiB and 16 KiB pages" {
    const ps = std.heap.pageSize();
    try testing.expect(std.math.isPowerOfTwo(ps));
    try testing.expect(ps == 4096 or ps == 16384 or ps == 65536);
    const cfg: fiber.Config = .{};
    try testing.expectEqual(@as(usize, 0), cfg.stack_size % 16384);
    try testing.expectEqual(@as(usize, 0), cfg.guard_size % 16384);
    try testing.expectEqual(@as(usize, 0), cfg.keep % 16384);
    const s = try fiber.Stack.map(cfg.stack_size, cfg.guard_size);
    defer s.unmap();
    try testing.expectEqual(@as(usize, 0), @intFromPtr(s.base) % ps);
    try testing.expectEqual(@as(usize, 0), s.guard % ps);
    try testing.expectEqual(@as(usize, 0), s.top() % 16);
}
