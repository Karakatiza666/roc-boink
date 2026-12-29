//! The heap of stb_image in the plugin runner, which has no C library. See `libc/stdlib.h`.
const std = @import("std");

/// Where the memory comes from. It goes back with the arena.
pub var arena: ?std.mem.Allocator = null;

/// Each block has its length in front.
const head = 16;

export fn boink_pack_malloc(n: usize) callconv(.c) ?[*]u8 {
    const whole = arena.?.alignedAlloc(u8, .@"16", n + head) catch return null;
    std.mem.writeInt(usize, whole[0..@sizeOf(usize)], n, .native);
    return whole.ptr + head;
}

export fn boink_pack_realloc(old: ?[*]u8, n: usize) callconv(.c) ?[*]u8 {
    const new = boink_pack_malloc(n) orelse return null;
    if (old) |p| {
        const len = std.mem.readInt(usize, (p - head)[0..@sizeOf(usize)], .native);
        @memcpy(new[0..@min(n, len)], p[0..@min(n, len)]);
    }
    return new;
}

export fn boink_pack_free(_: ?*anyopaque) callconv(.c) void {}
