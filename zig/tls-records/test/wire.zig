//! Wire checks for tls-records (run by `zig build wire` through test/wire.sh, Linux).
//! The handshake is std's `tls.Client.init` (blocking, certificate and host checked
//! against the given CA); then `split`, and one nonblocking poll loop drives the
//! socket with the `Encryptor` and `Decryptor`. Every wait has a time limit.
//!
//! usage:
//!   wire echo <port> <n> <ca.pem>     n lines (3 to ~20,000 bytes) to an echo server, all checked
//!   wire script <port> <ca.pem>       against `openssl s_server` (see wire.sh): reads
//!                                     from-server-1..6 in order, answers each, sends its own
//!                                     KeyUpdate after from-server-4, then close_notify
const std = @import("std");
const Io = std.Io;
const tls = std.crypto.tls;
const linux = std.os.linux;
const tr = @import("tls_records");

const gpa = std.heap.page_allocator;
const poll_timeout_ms = 10_000;

fn sysRead(fd: linux.fd_t, buf: []u8) !usize {
    while (true) {
        const rc = linux.read(fd, buf.ptr, buf.len);
        switch (linux.errno(rc)) {
            .SUCCESS => return rc,
            .AGAIN => return error.WouldBlock,
            .INTR => continue,
            else => return error.ReadFailed,
        }
    }
}

fn sysWrite(fd: linux.fd_t, buf: []const u8) !usize {
    const rc = linux.sendto(fd, buf.ptr, buf.len, linux.MSG.DONTWAIT | linux.MSG.NOSIGNAL, null, 0);
    switch (linux.errno(rc)) {
        .SUCCESS => return rc,
        .AGAIN, .INTR => return 0,
        else => return error.WriteFailed,
    }
}

fn setNonBlocking(fd: linux.fd_t) void {
    const fl = linux.fcntl(fd, linux.F.GETFL, 0);
    const nb: u32 = @bitCast(linux.O{ .NONBLOCK = true });
    _ = linux.fcntl(fd, linux.F.SETFL, fl | nb);
}

const Conn = struct {
    fd: linux.fd_t,
    enc: tr.Encryptor,
    dec: tr.Decryptor,
    in_buf: []u8,
    in_len: usize = 0,
    plain: []u8,
    out_buf: []u8,
    out_off: usize = 0,
    out_len: usize = 0,
    /// Plaintext queued to send.
    send_q: std.ArrayList(u8) = .empty,
    send_off: usize = 0,
    /// Plaintext received, not yet consumed as lines.
    lines: std.ArrayList(u8) = .empty,
    peer_closed: bool = false,
    eof: bool = false,
    key_updates_answered: usize = 0,

    /// One loop turn: encrypt, poll, write, read, decrypt.
    fn turn(c: *Conn) !void {
        if (c.out_len == 0 and (c.send_off < c.send_q.items.len or c.enc.key_update_pending)) {
            const e = try c.enc.encrypt(c.send_q.items[c.send_off..], c.out_buf);
            c.send_off += e.consumed;
            c.out_len = e.ciphertext.len;
            c.out_off = 0;
            if (c.send_off == c.send_q.items.len) {
                c.send_q.clearRetainingCapacity();
                c.send_off = 0;
            }
        }
        var events: i16 = 0;
        if (!c.eof) events |= linux.POLL.IN;
        if (c.out_len > 0) events |= linux.POLL.OUT;
        if (events == 0) return;
        var fds = [_]linux.pollfd{.{ .fd = c.fd, .events = events, .revents = 0 }};
        if (linux.poll(&fds, 1, poll_timeout_ms) == 0) return error.Timeout;
        if (c.out_len > 0 and fds[0].revents & linux.POLL.OUT != 0) {
            c.out_off += try sysWrite(c.fd, c.out_buf[c.out_off..c.out_len]);
            if (c.out_off == c.out_len) c.out_len = 0;
        }
        if (!c.eof and fds[0].revents & (linux.POLL.IN | linux.POLL.HUP | linux.POLL.ERR) != 0) {
            const n = sysRead(c.fd, c.in_buf[c.in_len..]) catch |e| switch (e) {
                error.WouldBlock => return,
                else => return e,
            };
            if (n == 0) {
                c.eof = true;
                // Without close_notify the stream may have been truncated.
                if (!c.peer_closed) return error.EndOfStream;
                return;
            }
            if (c.peer_closed) return; // nothing counts after close_notify
            c.in_len += n;
            try c.decryptAll();
        }
    }

    fn decryptAll(c: *Conn) !void {
        while (true) {
            const d = c.dec.decrypt(c.in_buf[0..c.in_len], c.plain) catch |e| {
                if (c.dec.alert) |a| std.debug.print("[wire] peer alert: {t}\n", .{a.description});
                return e;
            };
            try c.lines.appendSlice(gpa, d.plaintext);
            std.mem.copyForwards(u8, c.in_buf, c.in_buf[d.consumed..c.in_len]);
            c.in_len -= d.consumed;
            if (d.key_update_requested) {
                c.enc.queueKeyUpdate(); // answered on the next turn, even with nothing to send
                c.key_updates_answered += 1;
            }
            if (d.close_notify) c.peer_closed = true;
            if (d.consumed == 0 or d.close_notify) return;
        }
    }

    /// The next complete line, if any (valid until the next `turn`).
    fn takeLine(c: *Conn, buf: []u8) ?[]const u8 {
        const nl = std.mem.indexOfScalar(u8, c.lines.items, '\n') orelse return null;
        const line = buf[0 .. nl + 1];
        @memcpy(line, c.lines.items[0 .. nl + 1]);
        c.lines.replaceRangeAssumeCapacity(0, nl + 1, &.{});
        return line;
    }

    /// Sends what is queued, blocking with a time limit.
    fn drain(c: *Conn) !void {
        while (c.out_len > 0 or c.send_off < c.send_q.items.len or c.enc.key_update_pending) try c.turn();
    }
};

fn payload(i: usize, buf: []u8) []const u8 {
    const head = std.fmt.bufPrint(buf, "{d}:", .{i}) catch unreachable;
    const n = (i * 7919) % 20000;
    for (buf[head.len..][0..n], 0..) |*b, k| b.* = 'a' + @as(u8, @intCast((i + k) % 26));
    buf[head.len + n] = '\n';
    return buf[0 .. head.len + n + 1];
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var it = init.minimal.args.iterate();
    _ = it.next();
    const mode = it.next() orelse return error.Usage;
    const echo = std.mem.eql(u8, mode, "echo");
    if (!echo and !std.mem.eql(u8, mode, "script")) return error.Usage;
    const port = try std.fmt.parseInt(u16, it.next() orelse return error.Usage, 10);
    const n: usize = if (echo) try std.fmt.parseInt(usize, it.next() orelse return error.Usage, 10) else 0;
    const ca = it.next() orelse return error.Usage;

    var bundle: std.crypto.Certificate.Bundle = .empty;
    defer bundle.deinit(gpa);
    try bundle.addCertsFromFilePathAbsolute(gpa, io, Io.Clock.real.now(io), ca);
    var bundle_lock: Io.RwLock = .init;

    const addr: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    const stream = try addr.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    const fd = stream.socket.handle;
    const t0 = Io.Timestamp.now(io, .awake).nanoseconds;

    // Handshake: std, blocking, certificate and host name checked.
    const rbuf = try gpa.alloc(u8, tls.Client.min_buffer_len);
    defer gpa.free(rbuf);
    const wbuf = try gpa.alloc(u8, tls.Client.min_buffer_len);
    defer gpa.free(wbuf);
    var sr = stream.reader(io, rbuf);
    var sw = stream.writer(io, wbuf);
    var entropy: [tls.Client.Options.entropy_len]u8 = undefined;
    io.random(&entropy);
    var client = try tls.Client.init(&sr.interface, &sw.interface, .{
        .host = .{ .explicit = "localhost" },
        .ca = .{ .bundle = .{ .gpa = gpa, .io = io, .lock = &bundle_lock, .bundle = &bundle } },
        .read_buffer = &.{},
        .write_buffer = &.{},
        .entropy = &entropy,
        .realtime_now = Io.Clock.real.now(io),
    });
    const halves = try tr.split(&client);

    var c: Conn = .{
        .fd = fd,
        .enc = halves.encryptor,
        .dec = halves.decryptor,
        .in_buf = try gpa.alloc(u8, 2 * tr.max_record_len),
        .plain = try gpa.alloc(u8, 4 * tr.min_plaintext_buffer_len),
        .out_buf = try gpa.alloc(u8, 4 * tr.max_record_len),
    };
    @memcpy(c.in_buf[0..halves.read_ahead.len], halves.read_ahead);
    c.in_len = halves.read_ahead.len;
    sr.interface.toss(halves.read_ahead.len);
    setNonBlocking(fd);
    try c.decryptAll();
    const th = Io.Timestamp.now(io, .awake).nanoseconds;
    std.debug.print("[wire] {t} {t}, handshake {d} ms, {d} bytes read ahead\n", .{
        c.enc.version, std.meta.activeTag(c.enc.cipher), @divTrunc(th - t0, std.time.ns_per_ms), halves.read_ahead.len,
    });

    var line_buf: [32 * 1024]u8 = undefined;
    var expect_buf: [32 * 1024]u8 = undefined;
    if (echo) {
        var sent: usize = 0;
        var got: usize = 0;
        var bytes: usize = 0;
        while (got < n) {
            // Keep up to ~256 KiB in flight.
            while (sent < n and c.send_q.items.len - c.send_off < 256 << 10) {
                const p = payload(sent, &expect_buf);
                try c.send_q.appendSlice(gpa, p);
                bytes += p.len;
                sent += 1;
            }
            try c.turn();
            if (c.peer_closed) return error.PeerClosed;
            while (c.takeLine(&line_buf)) |line| {
                if (!std.mem.eql(u8, line, payload(got, &expect_buf))) {
                    std.debug.print("[wire] FAIL: message {d} differs\n", .{got});
                    return error.EchoMismatch;
                }
                got += 1;
            }
        }
        const dt = Io.Timestamp.now(io, .awake).nanoseconds - th;
        std.debug.print("[wire] echo: {d} messages, {d} bytes each way, all equal, {d} ms\n", .{ n, bytes, @divTrunc(dt, std.time.ns_per_ms) });
    } else {
        try c.send_q.appendSlice(gpa, "hello-1\n");
        var want: usize = 1;
        while (want <= 6) {
            try c.turn();
            while (c.takeLine(&line_buf)) |line| {
                var wb: [32]u8 = undefined;
                const expected = std.fmt.bufPrint(&wb, "from-server-{d}\n", .{want}) catch unreachable;
                if (!std.mem.eql(u8, line, expected)) {
                    std.debug.print("[wire] FAIL: got {any}, want {s}", .{ line, expected });
                    return error.UnexpectedLine;
                }
                std.debug.print("[wire] got {s}", .{line});
                switch (want) {
                    2 => try c.send_q.appendSlice(gpa, "hello-2 (after from-server-2)\n"),
                    4 => {
                        c.enc.queueKeyUpdate(); // our own KeyUpdate before the next record
                        try c.send_q.appendSlice(gpa, "hello-3 (after our own KeyUpdate)\n");
                    },
                    5 => try c.send_q.appendSlice(gpa, "hello-4 (last)\n"),
                    else => {},
                }
                want += 1;
            }
            if (c.peer_closed and want <= 6) return error.PeerClosed;
        }
        try c.drain();
        std.debug.print("[wire] script done, {d} KeyUpdate(update_requested) answered\n", .{c.key_updates_answered});
    }
    // close_notify
    c.out_len = (try c.enc.close(c.out_buf)).len;
    c.out_off = 0;
    try c.drain();
}
