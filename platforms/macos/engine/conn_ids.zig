//! The ids that the services of the macOS engine give the scheduler (`sched.addConn`), so that
//! the end of a scope releases each thing by its owner. Every service counts from 1: the top
//! two bits tell them apart.
const std = @import("std");

pub const Owner = enum(u2) {
    /// A child process (`svc_io.zig`): its id as it is.
    child = 0,
    /// A TCP connection (`svc_tcp.zig`).
    tcp = 1,
    /// An SQLite database (`svc_sqlite.zig`).
    database = 2,
    /// A media capture or recording (`svc_media.zig`).
    media = 3,
};

const SHIFT = 62;

/// The scheduler's id of `id` of `owner`.
pub fn join(owner: Owner, id: u64) u64 {
    std.debug.assert(id >> SHIFT == 0);
    return @as(u64, @backingInt(owner)) << SHIFT | id;
}

pub fn split(conn: u64) struct { owner: Owner, id: u64 } {
    return .{ .owner = @fromBackingInt(@intCast(conn >> SHIFT)), .id = conn & ((1 << SHIFT) - 1) };
}

test "the same id of each owner stays apart and comes back" {
    const owners = [_]Owner{ .child, .tcp, .database, .media };
    for (owners, 0..) |owner, n| {
        for ([_]u64{ 1, (1 << SHIFT) - 1 }) |id| {
            const held = split(join(owner, id));
            try std.testing.expectEqual(owner, held.owner);
            try std.testing.expectEqual(id, held.id);
        }
        for (owners[n + 1 ..]) |other| try std.testing.expect(join(owner, 1) != join(other, 1));
    }
    // A child's id is the one `svc_io.zig` gave.
    try std.testing.expectEqual(7, join(.child, 7));
}
