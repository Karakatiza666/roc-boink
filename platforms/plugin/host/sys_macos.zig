//! The system layer of macOS (sys.zig): calls of libSystem, the one library of every macOS
//! program. roc links the runner with its own lld and `libSystem.tbd` (no SDK), as it links
//! the boink tool. Zig links libc on macOS, so these are the `extern "c"` functions of std.c.

const std = @import("std");
const c = std.c;
const Stream = @import("sys.zig").Stream;

fn interrupted(rc: anytype) bool {
    return c.errno(rc) == .INTR;
}

pub fn read(buf: []u8) isize {
    while (true) {
        const n = c.read(0, buf.ptr, buf.len);
        if (n >= 0 or !interrupted(n)) return n;
    }
}

pub fn write(stream: Stream, bytes: []const u8) void {
    var rest = bytes;
    while (rest.len > 0) {
        const n = c.write(@backingInt(stream), rest.ptr, rest.len);
        if (n < 0 and !interrupted(n)) return;
        if (n > 0) rest = rest[@intCast(n)..];
    }
}

pub fn pages(len: usize) ?[*]u8 {
    const p = c.mmap(null, len, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    if (p == c.MAP_FAILED) return null;
    return @ptrCast(p);
}

pub fn unpages(p: [*]u8, len: usize) void {
    _ = c.munmap(@ptrCast(@alignCast(p)), len);
}

pub fn exit(code: u8) noreturn {
    c._exit(code);
}

pub fn stackLimit() ?usize {
    var rl: c.rlimit = undefined;
    if (c.getrlimit(.STACK, &rl) != 0) return null;
    if (rl.cur == c.RLIM.INFINITY) return null;
    return std.math.cast(usize, rl.cur);
}
