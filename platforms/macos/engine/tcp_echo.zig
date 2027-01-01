//! The line server of a spec (`host-answer "tcp-server" "PORT"`, core `Tcp`): test builds only.
//! It listens on 127.0.0.1, says `welcome` to each client, answers each line with `echo: LINE`,
//! and answers `bye` with `goodbye` before it closes. A port is served once per process, and it
//! stays across `reload`, as the outside world does.
const std = @import("std");
const Io = std.Io;

const gpa = std.heap.c_allocator;
var threaded: ?Io.Threaded = null;
var ports: std.ArrayList(u16) = .empty;

fn io() Io {
    if (threaded == null) threaded = Io.Threaded.init(gpa, .{});
    return threaded.?.io();
}

/// Serve `port` from now on. It listens when this returns.
pub fn start(port: u16) !void {
    if (std.mem.indexOfScalar(u16, ports.items, port) != null) return;
    const address: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    const listener = try address.listen(io(), .{ .reuse_address = true });
    try ports.append(gpa, port);
    (try std.Thread.spawn(.{}, accept, .{listener})).detach();
}

fn accept(listener_: Io.net.Server) void {
    var listener = listener_;
    while (true) {
        const stream = listener.accept(io()) catch return;
        const thread = std.Thread.spawn(.{}, serve, .{stream}) catch {
            stream.close(io());
            continue;
        };
        thread.detach();
    }
}

fn serve(stream: Io.net.Stream) void {
    defer stream.close(io());
    // The client may leave at any time: an error just ends this connection.
    talk(stream) catch {};
}

fn talk(stream: Io.net.Stream) !void {
    var read_buf: [4096]u8 = undefined;
    var write_buf: [4096]u8 = undefined;
    var reader = stream.reader(io(), &read_buf);
    var writer = stream.writer(io(), &write_buf);
    const out = &writer.interface;
    try out.writeAll("welcome\n");
    try out.flush();
    while (try reader.interface.takeDelimiter('\n')) |line| {
        if (std.mem.eql(u8, line, "bye")) {
            try out.writeAll("goodbye\n");
            return out.flush();
        }
        try out.print("echo: {s}\n", .{line});
        try out.flush();
    }
}
