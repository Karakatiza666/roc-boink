//! The tests of hostlib/net/tcp.zig (`zig build hostlib-tcp-test`), against servers on
//! 127.0.0.1. Each test drives a `Service` as an engine does: it queues requests from this
//! (UI) thread and waits for their completions.
const std = @import("std");
const Io = std.Io;
const tcp = @import("hostnet").tcp;
const completion = tcp.completion;
const Waiter = tcp.Waiter;
const status = tcp.status;

const gpa = std.testing.allocator;
const io = std.testing.io;
const WAIT_MS = 20_000;
/// How long a request that must wait is watched.
const QUIET_MS = 300;
/// More than the socket buffers and the connection's own buffer hold together.
const FLOOD_BYTES = 64 << 20;

/// An answer, copied out of its completion.
const Answer = struct {
    status: u16,
    num: u64,
    text: []u8,
    body: []u8,

    fn deinit(a: Answer) void {
        gpa.free(a.text);
        gpa.free(a.body);
    }
};

const Harness = struct {
    ev: completion.EventFd,
    queue: completion.Queue,
    service: tcp.Service,
    /// Completions drained but not yet asked for.
    got: std.ArrayList(*completion.Completion) = .empty,
    seq: u32 = 0,

    fn init(h: *Harness, options: tcp.Options) !void {
        h.* = .{ .ev = try completion.EventFd.init(), .queue = undefined, .service = undefined };
        h.queue = completion.Queue.init(gpa, completion.eventWaker(&h.ev));
        h.service = try tcp.Service.init(gpa, &h.queue, options);
    }

    fn deinit(h: *Harness) void {
        h.service.deinit();
        for (h.got.items) |c| h.queue.destroy(c);
        h.got.deinit(gpa);
        h.queue.deinit();
        h.ev.deinit();
    }

    /// A new wait of `task`.
    fn waiter(h: *Harness, task: u64) Waiter {
        h.seq += 1;
        return .{ .task = task, .seq = h.seq };
    }

    fn drain(h: *Harness) !void {
        var batch = h.queue.drain();
        while (batch.next()) |c| try h.got.append(gpa, c);
    }

    /// The answer for `w`, waiting at most WAIT_MS.
    fn wait(h: *Harness, w: Waiter) !Answer {
        var waited_ms: i32 = 0;
        while (true) {
            try h.drain();
            for (h.got.items, 0..) |c, n| if (c.waiter.task == w.task and c.waiter.seq == w.seq) {
                _ = h.got.orderedRemove(n);
                defer h.queue.destroy(c);
                const text = try gpa.dupe(u8, c.text);
                errdefer gpa.free(text);
                return .{ .status = c.status, .num = c.num, .text = text, .body = try gpa.dupe(u8, c.body) };
            };
            if (waited_ms >= WAIT_MS) return error.NoAnswer;
            _ = h.ev.wait(50);
            waited_ms += 50;
        }
    }

    fn expectStatus(h: *Harness, w: Waiter, expected: u16) !void {
        const a = try h.wait(w);
        defer a.deinit();
        std.testing.expectEqual(expected, a.status) catch |e| {
            std.debug.print("answer text: {s}\n", .{a.text});
            return e;
        };
    }

    /// The answer of `w` is a failure of `class`.
    fn expectFailure(h: *Harness, w: Waiter, class: []const u8) !void {
        const a = try h.wait(w);
        defer a.deinit();
        try std.testing.expectEqual(status.failed, a.status);
        const tab = std.mem.indexOfScalar(u8, a.text, '\t') orelse return error.NoClass;
        try std.testing.expectEqualStrings(class, a.text[0..tab]);
        try std.testing.expect(a.text.len > tab + 1);
    }

    fn expectWaiting(h: *Harness, w: Waiter) !void {
        var waited_ms: i32 = 0;
        while (waited_ms < QUIET_MS) : (waited_ms += 50) {
            _ = h.ev.wait(50);
            try h.drain();
        }
        for (h.got.items) |c| {
            if (c.waiter.task == w.task and c.waiter.seq == w.seq) return error.AnsweredTooSoon;
        }
    }

    fn connect(h: *Harness, task: u64, target: tcp.Target) !u64 {
        const w = h.waiter(task);
        const id = h.service.connect(w, target);
        const a = try h.wait(w);
        defer a.deinit();
        std.testing.expectEqual(status.ok, a.status) catch |e| {
            std.debug.print("connect: {s}\n", .{a.text});
            return e;
        };
        try std.testing.expectEqual(id, a.num);
        return id;
    }

    fn startRead(h: *Harness, task: u64, id: u64) Waiter {
        const w = h.waiter(task);
        h.service.read(w, id);
        return w;
    }

    fn startWrite(h: *Harness, task: u64, id: u64, bytes: []const u8) Waiter {
        const w = h.waiter(task);
        h.service.write(w, id, bytes);
        return w;
    }

    fn write(h: *Harness, task: u64, id: u64, bytes: []const u8) !void {
        try h.expectStatus(h.startWrite(task, id, bytes), status.ok);
    }

    fn close(h: *Harness, task: u64, id: u64) !void {
        const w = h.waiter(task);
        h.service.close(w, id);
        try h.expectStatus(w, status.ok);
    }

    /// Read until `len` bytes have come.
    fn readExactly(h: *Harness, task: u64, id: u64, len: usize) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        while (out.items.len < len) {
            const a = try h.wait(h.startRead(task, id));
            defer a.deinit();
            try std.testing.expectEqual(status.ok, a.status);
            try std.testing.expect(a.body.len > 0);
            try out.appendSlice(gpa, a.body);
        }
        try std.testing.expectEqual(len, out.items.len);
        return out.toOwnedSlice(gpa);
    }

    fn expectRead(h: *Harness, task: u64, id: u64, expected: []const u8) !void {
        const got = try h.readExactly(task, id, expected.len);
        defer gpa.free(got);
        try std.testing.expectEqualStrings(expected, got);
    }
};

/// The byte at `i` of the patterned streams: a lost, repeated or moved byte shows.
fn pattern(i: usize) u8 {
    return @truncate(i *% 31 +% (i >> 11));
}

fn patterned(len: usize) ![]u8 {
    const bytes = try gpa.alloc(u8, len);
    for (bytes, 0..) |*b, i| b.* = pattern(i);
    return bytes;
}

/// A server on 127.0.0.1 that serves one connection on its own thread.
const Server = struct {
    listener: Io.net.Server,
    thread: std.Thread = undefined,
    behavior: Behavior,
    /// The test lets the server go on.
    go: std.atomic.Value(bool) = .init(false),
    /// The server has sent everything.
    sent_all: std.atomic.Value(bool) = .init(false),
    /// Bytes received, and whether each matched `pattern`.
    received: std.atomic.Value(usize) = .init(0),
    mismatch: std.atomic.Value(bool) = .init(false),

    const Behavior = enum {
        echo,
        /// Send "bye" and close.
        say_bye,
        /// Send "one\r\ntwo\n\nlast" and close.
        say_lines,
        /// Read nothing until `go`; then count what comes until the end.
        read_late,
        /// Send FLOOD_BYTES, then close.
        flood,
        /// Accept and say nothing until the client leaves.
        silent,
    };

    fn start(s: *Server, behavior: Behavior) !void {
        const address: Io.net.IpAddress = .{ .ip4 = .loopback(0) };
        s.* = .{ .listener = try address.listen(io, .{}), .behavior = behavior };
        s.thread = try std.Thread.spawn(.{}, serve, .{s});
    }

    /// Call after the client's service is gone, so that the server has seen the end.
    fn stop(s: *Server) void {
        s.go.store(true, .release);
        s.thread.join();
        s.listener.deinit(io);
    }

    fn port(s: *const Server) u16 {
        return s.listener.socket.address.getPort();
    }

    fn target(s: *const Server) tcp.Target {
        return .{ .host = "127.0.0.1", .port = s.port() };
    }

    fn serve(s: *Server) void {
        const stream = s.listener.accept(io) catch return;
        defer stream.close(io);
        // The client may leave at any time: a broken pipe or reset just ends the server.
        s.talk(stream) catch {};
    }

    fn talk(s: *Server, stream: Io.net.Stream) !void {
        var read_buf: [64 << 10]u8 = undefined;
        var write_buf: [64 << 10]u8 = undefined;
        var reader = stream.reader(io, &read_buf);
        var writer = stream.writer(io, &write_buf);
        const in = &reader.interface;
        const out = &writer.interface;
        switch (s.behavior) {
            .echo => while (true) {
                const got = try in.peekGreedy(1);
                try out.writeAll(got);
                try out.flush();
                in.toss(got.len);
            },
            .say_bye => {
                try out.writeAll("bye");
                try out.flush();
            },
            .say_lines => {
                try out.writeAll("one\r\ntwo\n\nlast");
                try out.flush();
            },
            .read_late => {
                while (!s.go.load(.acquire)) try io.sleep(.fromMilliseconds(5), .awake);
                while (true) {
                    const got = try in.peekGreedy(1);
                    const at = s.received.load(.monotonic);
                    for (got, at..) |b, i| if (b != pattern(i)) s.mismatch.store(true, .monotonic);
                    s.received.store(at + got.len, .release);
                    in.toss(got.len);
                }
            },
            .flood => {
                var chunk: [64 << 10]u8 = undefined;
                var at: usize = 0;
                while (at < FLOOD_BYTES) : (at += chunk.len) {
                    for (&chunk, at..) |*b, i| b.* = pattern(i);
                    try out.writeAll(&chunk);
                    try out.flush();
                }
                s.sent_all.store(true, .release);
            },
            .silent => while (true) {
                const got = try in.peekGreedy(1);
                in.toss(got.len);
            },
        }
    }
};

test "echo: what is written comes back, and close ends the connection" {
    var server: Server = undefined;
    try server.start(.echo);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();

    const id = try h.connect(1, server.target());
    try h.write(1, id, "hello\n");
    try h.expectRead(1, id, "hello\n");
    try h.write(1, id, "");
    try h.write(1, id, "again");
    try h.expectRead(1, id, "again");

    try h.close(1, id);
    try h.expectStatus(h.startRead(1, id), status.gone);
    try h.expectStatus(h.startWrite(1, id, "x"), status.gone);
    const w = h.waiter(1);
    h.service.close(w, id);
    try h.expectStatus(w, status.gone);
}

test "a host name resolves, and connections are separate" {
    var first: Server = undefined;
    try first.start(.echo);
    defer first.stop();
    var second: Server = undefined;
    try second.start(.say_bye);
    defer second.stop();
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();

    const a = try h.connect(1, .{ .host = "localhost", .port = first.port() });
    const b = try h.connect(1, second.target());
    try std.testing.expect(a != b);
    try h.write(1, a, "one");
    try h.expectRead(1, a, "one");
    try h.expectRead(1, b, "bye");
}

test "the peer closes: the bytes, then the end, again and again" {
    var server: Server = undefined;
    try server.start(.say_bye);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();

    const id = try h.connect(1, server.target());
    try h.expectRead(1, id, "bye");
    try h.expectStatus(h.startRead(1, id), status.eof);
    try h.expectStatus(h.startRead(1, id), status.eof);
    try h.close(1, id);
}

test "line reads: each line without its end, the rest at the end of the stream" {
    var server: Server = undefined;
    try server.start(.say_lines);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();

    const id = try h.connect(1, server.target());
    for ([_][]const u8{ "one", "two", "", "last" }) |expected| {
        const w = h.waiter(1);
        h.service.readLine(w, id);
        const a = try h.wait(w);
        defer a.deinit();
        try std.testing.expectEqual(status.ok, a.status);
        try std.testing.expectEqualStrings(expected, a.body);
    }
    const w = h.waiter(1);
    h.service.readLine(w, id);
    try h.expectStatus(w, status.eof);
    try h.close(1, id);
}

test "a line longer than the buffer fails, and a byte read still gets it" {
    var server: Server = undefined;
    try server.start(.echo);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{ .buffer_bytes = 16 });
    defer h.deinit();

    const id = try h.connect(1, server.target());
    try h.write(1, id, "0123456789abcdefghij");
    const w = h.waiter(1);
    h.service.readLine(w, id);
    try h.expectFailure(w, "failed");
    try h.expectRead(1, id, "0123456789abcdefghij");
    try h.close(1, id);
}

test "a refused port and a bad host name" {
    var closed_port: u16 = undefined;
    {
        const address: Io.net.IpAddress = .{ .ip4 = .loopback(0) };
        var listener = try address.listen(io, .{});
        closed_port = listener.socket.address.getPort();
        listener.deinit(io);
    }
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();

    for ([_]tcp.Target{
        .{ .host = "127.0.0.1", .port = closed_port },
        .{ .host = "not a host name", .port = 80 },
    }) |target| {
        const w = h.waiter(1);
        const id = h.service.connect(w, target);
        try h.expectFailure(w, "refused");
        try h.expectStatus(h.startRead(1, id), status.gone);
    }
}

test "a write waits while the buffer is full, and nothing is lost" {
    var server: Server = undefined;
    try server.start(.read_late);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const bytes = try patterned(FLOOD_BYTES + 3);
    defer gpa.free(bytes);

    const id = try h.connect(1, server.target());
    // Taken at once: nothing waits yet.
    try h.write(1, id, bytes[0..FLOOD_BYTES]);
    const held = h.startWrite(1, id, bytes[FLOOD_BYTES..]);
    try h.expectWaiting(held);
    server.go.store(true, .release);
    try h.expectStatus(held, status.ok);
    // Close sends what was taken before it.
    try h.close(1, id);
    var waited_ms: usize = 0;
    while (server.received.load(.acquire) < bytes.len and waited_ms < WAIT_MS) : (waited_ms += 10) {
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    try std.testing.expectEqual(bytes.len, server.received.load(.acquire));
    try std.testing.expect(!server.mismatch.load(.monotonic));
}

test "a reader that does not read pauses the peer" {
    var server: Server = undefined;
    try server.start(.flood);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();

    const id = try h.connect(1, server.target());
    try io.sleep(.fromMilliseconds(QUIET_MS), .awake);
    try std.testing.expect(!server.sent_all.load(.acquire));

    const got = try h.readExactly(1, id, FLOOD_BYTES);
    defer gpa.free(got);
    for (got, 0..) |b, i| try std.testing.expectEqual(pattern(i), b);
    try h.expectStatus(h.startRead(1, id), status.eof);
}

test "close answers the requests that still wait" {
    var server: Server = undefined;
    try server.start(.read_late);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{ .close_timeout_ms = 100 });
    defer h.deinit();
    const bytes = try patterned(FLOOD_BYTES);
    defer gpa.free(bytes);

    const id = try h.connect(1, server.target());
    try h.write(1, id, bytes);
    const read = h.startRead(2, id);
    const held = h.startWrite(3, id, "late");
    // The server reads nothing, so close gives up after its time limit.
    const closing = h.waiter(1);
    h.service.close(closing, id);
    try h.expectStatus(read, status.gone);
    try h.expectStatus(held, status.gone);
    try h.expectStatus(closing, status.ok);
}

test "cancel and release answer 2 and leave the other requests" {
    var server: Server = undefined;
    try server.start(.echo);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{ .buffer_bytes = 1 });
    defer h.deinit();

    const id = try h.connect(1, server.target());
    const canceled = h.startRead(1, id);
    const released = h.startRead(2, id);
    const kept = h.startRead(3, id);
    h.service.cancel(id, canceled);
    try h.expectStatus(canceled, status.canceled);
    h.service.release(2);
    try h.expectStatus(released, status.canceled);
    try h.expectWaiting(kept);
    try h.write(1, id, "x");
    const a = try h.wait(kept);
    defer a.deinit();
    try std.testing.expectEqualStrings("x", a.body);
    // Unknown connections and answered requests are ignored.
    h.service.cancel(id, kept);
    h.service.cancel(id + 100, kept);
}

test "a canceled write sends nothing" {
    var server: Server = undefined;
    try server.start(.read_late);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();
    const bytes = try patterned(FLOOD_BYTES);
    defer gpa.free(bytes);

    const id = try h.connect(1, server.target());
    try h.write(1, id, bytes);
    const held = h.startWrite(2, id, "never sent");
    try h.expectWaiting(held);
    h.service.release(2);
    try h.expectStatus(held, status.canceled);
    server.go.store(true, .release);
    try h.close(1, id);
    var waited_ms: usize = 0;
    while (server.received.load(.acquire) < bytes.len and waited_ms < WAIT_MS) : (waited_ms += 10) {
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    try io.sleep(.fromMilliseconds(QUIET_MS), .awake);
    try std.testing.expectEqual(bytes.len, server.received.load(.acquire));
}

test "deinit answers what waits and stops a connect" {
    var server: Server = undefined;
    try server.start(.silent);
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{});
    defer {
        for (h.got.items) |c| h.queue.destroy(c);
        h.got.deinit(gpa);
        h.queue.deinit();
        h.ev.deinit();
    }

    const id = try h.connect(1, server.target());
    const read = h.startRead(1, id);
    const connecting = h.waiter(2);
    // The server never answers the handshake.
    _ = h.service.connect(connecting, .{ .host = "127.0.0.1", .port = server.port(), .tls = true });
    h.service.deinit();
    try h.expectStatus(read, status.canceled);
    try h.expectStatus(connecting, status.canceled);
}

test "a handshake that gets no answer times out, or is canceled" {
    var server: Server = undefined;
    try server.start(.silent);
    defer server.stop();
    var other: Server = undefined;
    try other.start(.silent);
    defer other.stop();
    var h: Harness = undefined;
    try h.init(.{});
    defer h.deinit();

    const slow = h.waiter(1);
    _ = h.service.connect(slow, .{ .host = "127.0.0.1", .port = server.port(), .tls = true, .timeout_ms = 200 });
    try h.expectFailure(slow, "timeout");

    const canceled = h.waiter(2);
    const id = h.service.connect(canceled, .{ .host = "127.0.0.1", .port = other.port(), .tls = true });
    try h.expectWaiting(canceled);
    h.service.release(2);
    try h.expectStatus(canceled, status.canceled);
    try h.expectStatus(h.startRead(2, id), status.gone);
}

/// A CA and a server certificate for `localhost`, and Python's TLS echo server
/// (zig/tls-records/test/echo_server.py, which ends by itself after two minutes).
const TlsServer = struct {
    tmp: std.testing.TmpDir,
    child: std.process.Child,
    /// Owned.
    dir: []u8,
    /// Owned: the PEM file of the CA.
    ca: []u8,
    port: u16,
    running: bool = true,

    fn start(s: *TlsServer) !void {
        s.running = true;
        s.tmp = std.testing.tmpDir(.{});
        errdefer s.tmp.cleanup();
        s.dir = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{s.tmp.sub_path});
        errdefer gpa.free(s.dir);
        const here = try std.process.currentPathAlloc(io, gpa);
        defer gpa.free(here);
        s.ca = try std.fs.path.join(gpa, &.{ here, s.dir, "ca.pem" });
        errdefer gpa.free(s.ca);

        try s.tmp.dir.writeFile(io, .{ .sub_path = "ext.cnf", .data =
            \\subjectAltName=DNS:localhost
            \\basicConstraints=critical,CA:FALSE
            \\keyUsage=critical,digitalSignature,keyEncipherment
            \\extendedKeyUsage=serverAuth
            \\
        });
        const ec = [_][]const u8{ "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes" };
        try s.openssl(&([_][]const u8{ "openssl", "req", "-x509" } ++ ec ++ [_][]const u8{ "-days", "2", "-subj", "/CN=boink test CA", "-keyout", "ca.key", "-out", "ca.pem" }));
        try s.openssl(&([_][]const u8{ "openssl", "req" } ++ ec ++ [_][]const u8{ "-subj", "/CN=localhost", "-keyout", "server.key", "-out", "server.csr" }));
        try s.openssl(&.{ "openssl", "x509", "-req", "-in", "server.csr", "-CA", "ca.pem", "-CAkey", "ca.key", "-CAcreateserial", "-days", "2", "-extfile", "ext.cnf", "-out", "server.pem" });

        const cert = try std.fs.path.join(gpa, &.{ s.dir, "server.pem" });
        defer gpa.free(cert);
        const key = try std.fs.path.join(gpa, &.{ s.dir, "server.key" });
        defer gpa.free(key);
        const port_file = try std.fs.path.join(gpa, &.{ s.dir, "port" });
        defer gpa.free(port_file);
        s.child = try std.process.spawn(io, .{
            .argv = &.{ "python3", "-I", "zig/tls-records/test/echo_server.py", "1.3", cert, key, port_file },
            .stdin = .ignore,
            .stdout = .ignore,
        });
        errdefer s.child.kill(io);

        var waited_ms: usize = 0;
        var buf: [16]u8 = undefined;
        const text = while (true) {
            if (s.tmp.dir.readFile(io, "port", &buf)) |text| break text else |_| {}
            if (waited_ms >= WAIT_MS) return error.NoTlsServer;
            try io.sleep(.fromMilliseconds(20), .awake);
            waited_ms += 20;
        };
        s.port = try std.fmt.parseInt(u16, text, 10);
    }

    fn openssl(s: *TlsServer, argv: []const []const u8) !void {
        const result = try std.process.run(gpa, io, .{ .argv = argv, .cwd = .{ .dir = s.tmp.dir } });
        defer gpa.free(result.stdout);
        defer gpa.free(result.stderr);
        if (result.term != .exited or result.term.exited != 0) {
            std.debug.print("{s}\n", .{result.stderr});
            return error.OpensslFailed;
        }
    }

    /// End the server's process: its connections close with no `close_notify`.
    fn kill(s: *TlsServer) void {
        if (s.running) s.child.kill(io);
        s.running = false;
    }

    fn stop(s: *TlsServer) void {
        s.kill();
        gpa.free(s.ca);
        gpa.free(s.dir);
        s.tmp.cleanup();
    }
};

test "TLS: handshake against the test root, then an echo of many records" {
    var server: TlsServer = undefined;
    try server.start();
    defer server.stop();
    var h: Harness = undefined;
    try h.init(.{ .ca_file = server.ca });
    defer h.deinit();
    const bytes = try patterned(3 << 20);
    defer gpa.free(bytes);

    const id = try h.connect(1, .{ .host = "localhost", .port = server.port, .tls = true });
    try h.write(1, id, bytes);
    const got = try h.readExactly(1, id, bytes.len);
    defer gpa.free(got);
    try std.testing.expect(std.mem.eql(u8, bytes, got));
    // The server's process ends without `close_notify`: the stream may be cut short.
    server.kill();
    try h.expectFailure(h.startRead(1, id), "closed");
    try h.close(1, id);
}

test "TLS: an unknown root and a wrong host name are refused" {
    var server: TlsServer = undefined;
    try server.start();
    defer server.stop();

    // The system's roots do not have the test CA.
    var system: Harness = undefined;
    try system.init(.{});
    defer system.deinit();
    const unknown = system.waiter(1);
    _ = system.service.connect(unknown, .{ .host = "localhost", .port = server.port, .tls = true });
    try system.expectFailure(unknown, "tls");

    var h: Harness = undefined;
    try h.init(.{ .ca_file = server.ca });
    defer h.deinit();
    const wrong = h.waiter(1);
    // The certificate names localhost only.
    _ = h.service.connect(wrong, .{ .host = "127.0.0.1", .port = server.port, .tls = true });
    try h.expectFailure(wrong, "tls");

    var no_roots: Harness = undefined;
    try no_roots.init(.{ .ca_file = "/nonexistent/ca.pem" });
    defer no_roots.deinit();
    const unloaded = no_roots.waiter(1);
    _ = no_roots.service.connect(unloaded, .{ .host = "localhost", .port = server.port, .tls = true });
    try no_roots.expectFailure(unloaded, "tls");
}
