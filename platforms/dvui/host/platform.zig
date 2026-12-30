//! What differs between the systems and needs no DVUI, for the host and its tests: the
//! random source of kind 4 and the key that `mod` of a shortcut names.

const std = @import("std");
const builtin = @import("builtin");

/// The most bytes that one kind-4 call gives (`Io.random_bytes!`).
pub const MAX_RANDOM = 65536;

/// `n` bytes of the system's secure random source; the caller frees them.
pub fn randomBytes(gpa: std.mem.Allocator, n: u64) error{ TooMany, NoSource, OutOfMemory }![]u8 {
    if (n > MAX_RANDOM) return error.TooMany;
    const out = try gpa.alloc(u8, @intCast(n));
    errdefer gpa.free(out);
    const io = std.Io.Threaded.global_single_threaded.io();
    io.randomSecure(out) catch return error.NoSource;
    return out;
}

/// `mod` of a shortcut is the Command key on macOS and the Control key elsewhere.
pub fn modIsCommand(os_tag: std.Target.Os.Tag) bool {
    return os_tag == .macos;
}

pub const mod_is_command = modIsCommand(builtin.os.tag);

test "random bytes: the length asked for, and at most 65536" {
    const a = try randomBytes(std.testing.allocator, 32);
    defer std.testing.allocator.free(a);
    const b = try randomBytes(std.testing.allocator, 32);
    defer std.testing.allocator.free(b);
    try std.testing.expectEqual(32, a.len);
    try std.testing.expect(!std.mem.eql(u8, a, b));
    const most = try randomBytes(std.testing.allocator, MAX_RANDOM);
    defer std.testing.allocator.free(most);
    try std.testing.expectEqual(MAX_RANDOM, most.len);
    try std.testing.expectError(error.TooMany, randomBytes(std.testing.allocator, MAX_RANDOM + 1));
}

test "mod mapping: Command on macOS, Control on Linux and Windows" {
    try std.testing.expect(modIsCommand(.macos));
    try std.testing.expect(!modIsCommand(.linux));
    try std.testing.expect(!modIsCommand(.windows));
}
