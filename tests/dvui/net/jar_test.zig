//! The cookie jar of the native hosts (hostlib/jar.zig) on the case table of the Blitz host (test-native).
const std = @import("std");
const jar = @import("jar");

test "cookie jar: the case table shared with the Blitz host" {
    const checks = try jar.runTable(std.testing.allocator, @embedFile("cookie_cases.txt"));
    try std.testing.expect(checks >= 30);
}
