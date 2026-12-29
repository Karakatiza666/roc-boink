//! Runs the tests of a Zig module in the iOS simulator (`xcrun simctl spawn`), because the test runner of
//! Zig 0.17 does not compile for iOS:
//!   zig test -target aarch64-ios.17.0-simulator --test-runner tests/ios/test_runner.zig ...
//! Exit 1: a test failed or lost memory.
const std = @import("std");
const builtin = @import("builtin");

/// `std.Io.Threaded` does not compile for iOS either.
pub const std_options_debug_io: std.Io = .failing;

fn print(comptime fmt: []const u8, args: anytype) void {
    var buf: [512]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, fmt, args) catch "a name is too long\n";
    _ = std.c.write(2, line.ptr, line.len);
}

pub fn main() u8 {
    var failed: usize = 0;
    for (builtin.test_functions) |t| {
        std.testing.allocator_instance = .init(std.heap.page_allocator, .{});
        const ran = t.func();
        const leaked = std.testing.allocator_instance.deinit() != 0;
        if (ran) |_| {
            if (!leaked) {
                print("ok   {s}\n", .{t.name});
                continue;
            }
            print("FAIL {s}: memory is not freed\n", .{t.name});
        } else |e| print("FAIL {s}: {s}\n", .{ t.name, @errorName(e) });
        failed += 1;
    }
    print("{d} tests, {d} failures\n", .{ builtin.test_functions.len, failed });
    return if (failed == 0) 0 else 1;
}
