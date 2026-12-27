//! The system layer of Linux (sys.zig): system calls, no C library.

const std = @import("std");
const linux = std.os.linux;
const Stream = @import("sys.zig").Stream;

const interrupted = -@as(isize, @backingInt(linux.E.INTR));

pub fn read(buf: []u8) isize {
    while (true) {
        const n: isize = @bitCast(linux.read(0, buf.ptr, buf.len));
        if (n != interrupted) return n;
    }
}

pub fn write(stream: Stream, bytes: []const u8) void {
    var rest = bytes;
    while (rest.len > 0) {
        const n: isize = @bitCast(linux.write(@backingInt(stream), rest.ptr, rest.len));
        if (n < 0 and n != interrupted) return;
        if (n > 0) rest = rest[@intCast(n)..];
    }
}

pub fn pages(len: usize) ?[*]u8 {
    const r = linux.mmap(null, len, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    if (@as(isize, @bitCast(r)) < 0) return null;
    return @ptrFromInt(r);
}

pub fn unpages(p: [*]u8, len: usize) void {
    _ = linux.munmap(p, len);
}

pub fn exit(code: u8) noreturn {
    linux.exit_group(code);
}

pub fn stackLimit() ?usize {
    var rl: linux.rlimit = undefined;
    if (@as(isize, @bitCast(linux.getrlimit(.STACK, &rl))) < 0) return null;
    if (rl.cur == linux.RLIM.INFINITY) return null;
    return std.math.cast(usize, rl.cur);
}
