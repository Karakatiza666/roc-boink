//! Byte-stream transports for the IO-thread loops (WebSocket now; any future raw stream).
//!
//! A `Transport` sits on a connected TCP socket that the IO thread owns and `poll`s. It is
//! used by one thread only. Every call in the loop is **nonblocking**:
//!
//! - `fd()`: the socket to poll. The loop polls `POLLIN` when it wants bytes and `POLLOUT`
//!   while `wantWrite()`.
//! - `recv(out)`: after `POLLIN`, at most **one** socket read; then every plaintext byte that
//!   can be produced is appended to `out` (TLS: every complete record buffered is decrypted).
//!   `.data = n` may be 0 (only a partial record, or only a handshake/ticket record arrived).
//! - `pending()`: plaintext can be produced **without** reading the socket (TLS records that
//!   are complete in the transport's buffer but were not decoded, because the loop stopped
//!   reading for backpressure). The loop must call `decode(out)` when this is true instead of
//!   waiting on `poll`: no `POLLIN` comes for bytes already read.
//! - `decode(out)`: decode buffered plaintext without touching the socket (same results as
//!   `recv`, never `.again`).
//! - `write(bytes)`: take `bytes.len <= max_write` plaintext bytes into the transport's
//!   outgoing buffer (TLS: encrypted as at most one record). The loop calls it only when
//!   `wantWrite()` is false, so the outgoing buffer holds at most one record.
//! - `send()`: write what the socket takes now (`MSG_DONTWAIT`); error: the connection broke.
//! - `wantWrite()`: bytes are waiting to be sent. Protocol-level output of the transport
//!   (TLS alerts, a KeyUpdate answer of a future TLS package) shows up here too, so the loop
//!   must also `send()` when nothing of its own is queued.
//! - `deinit()`: best-effort close (TLS close_notify, nonblocking), free. Does not close `fd`.
//!
//! The handshake (TLS) is blocking, before the loop: `StdTls.init` takes a `Blocker` that
//! waits for the socket with the connection's deadline and abort flag.
//!
//! Implementations: `Plain` (TCP), and `StdTls`, a **temporary** one over Zig 0.17's
//! `std.crypto.tls.Client` as it is: its write buffer is one record (16 KiB), which keeps its
//! `flush` from dropping data (docs/gpu/DESIGN.md 6.9). It does NOT answer a TLS 1.3
//! KeyUpdate(update_requested) (std rotates the write key and never replies, so the peer
//! fails with `bad_record_mac`); the test of that is a known failure until the TLS package
//! (chosen separately) replaces `StdTls`.
const std = @import("std");
const linux = std.os.linux;
const Io = std.Io;

pub const max_write = std.crypto.tls.max_ciphertext_inner_record_len; // 16 KiB

pub const RecvResult = union(enum) {
    data: usize,
    again,
    eof,
    err: []const u8,
};

pub const Transport = struct {
    ctx: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        fd: *const fn (ctx: *anyopaque) i32,
        recv: *const fn (ctx: *anyopaque, out: *std.ArrayList(u8)) RecvResult,
        pending: *const fn (ctx: *anyopaque) bool,
        decode: *const fn (ctx: *anyopaque, out: *std.ArrayList(u8)) RecvResult,
        write: *const fn (ctx: *anyopaque, bytes: []const u8) error{ OutOfMemory, WriteFailed }!void,
        send: *const fn (ctx: *anyopaque) error{BrokenPipe}!void,
        wantWrite: *const fn (ctx: *anyopaque) bool,
        deinit: *const fn (ctx: *anyopaque) void,
    };

    pub fn fd(t: Transport) i32 {
        return t.vtable.fd(t.ctx);
    }
    pub fn recv(t: Transport, out: *std.ArrayList(u8)) RecvResult {
        return t.vtable.recv(t.ctx, out);
    }
    pub fn pending(t: Transport) bool {
        return t.vtable.pending(t.ctx);
    }
    pub fn decode(t: Transport, out: *std.ArrayList(u8)) RecvResult {
        return t.vtable.decode(t.ctx, out);
    }
    pub fn write(t: Transport, bytes: []const u8) error{ OutOfMemory, WriteFailed }!void {
        std.debug.assert(bytes.len <= max_write);
        return t.vtable.write(t.ctx, bytes);
    }
    pub fn send(t: Transport) error{BrokenPipe}!void {
        return t.vtable.send(t.ctx);
    }
    pub fn wantWrite(t: Transport) bool {
        return t.vtable.wantWrite(t.ctx);
    }
    pub fn deinit(t: Transport) void {
        t.vtable.deinit(t.ctx);
    }
};

/// Waits (blocking phases only: the TLS handshake) until the socket has `events`, or fails
/// (deadline passed, connection aborted).
pub const Blocker = struct {
    ctx: *anyopaque,
    wait: *const fn (ctx: *anyopaque, events: i16) anyerror!void,
};

// ---------------------------------------------------------------- socket helpers

fn recvInto(fd: i32, buf: []u8) RecvResult {
    if (buf.len == 0) return .again;
    while (true) {
        const rc = linux.recvfrom(fd, buf.ptr, buf.len, linux.MSG.DONTWAIT, null, null);
        switch (linux.errno(rc)) {
            .SUCCESS => return if (rc == 0) .eof else .{ .data = rc },
            .INTR => continue,
            .AGAIN => return .again,
            else => return .{ .err = "receive failed" },
        }
    }
}

/// Outgoing bytes not yet taken by the socket.
const Wire = struct {
    bytes: std.ArrayList(u8) = .empty,
    off: usize = 0,

    fn send(w: *Wire, fd: i32) error{BrokenPipe}!void {
        while (w.off < w.bytes.items.len) {
            const rest = w.bytes.items[w.off..];
            const rc = linux.sendto(fd, rest.ptr, rest.len, linux.MSG.DONTWAIT | linux.MSG.NOSIGNAL, null, 0);
            switch (linux.errno(rc)) {
                .SUCCESS => w.off += rc,
                .INTR => continue,
                .AGAIN => break,
                else => return error.BrokenPipe,
            }
        }
        if (w.off == w.bytes.items.len) {
            w.bytes.clearRetainingCapacity();
            w.off = 0;
        }
    }

    fn pendingLen(w: *const Wire) usize {
        return w.bytes.items.len - w.off;
    }
};

// ---------------------------------------------------------------- plain TCP

pub const Plain = struct {
    gpa: std.mem.Allocator,
    sock: i32,
    wire: Wire = .{},

    pub fn create(gpa: std.mem.Allocator, sock: i32) !*Plain {
        const p = try gpa.create(Plain);
        p.* = .{ .gpa = gpa, .sock = sock };
        return p;
    }

    pub fn transport(p: *Plain) Transport {
        return .{ .ctx = p, .vtable = &vtable };
    }

    const vtable: Transport.VTable = .{
        .fd = fdFn,
        .recv = recvFn,
        .pending = pendingFn,
        .decode = decodeFn,
        .write = writeFn,
        .send = sendFn,
        .wantWrite = wantWriteFn,
        .deinit = deinitFn,
    };

    fn cast(ctx: *anyopaque) *Plain {
        return @ptrCast(@alignCast(ctx));
    }
    fn fdFn(ctx: *anyopaque) i32 {
        return cast(ctx).sock;
    }
    fn recvFn(ctx: *anyopaque, out: *std.ArrayList(u8)) RecvResult {
        const p = cast(ctx);
        out.ensureUnusedCapacity(p.gpa, 64 << 10) catch return .{ .err = "out of memory" };
        const r = recvInto(p.sock, out.unusedCapacitySlice());
        if (r == .data) out.items.len += r.data;
        return r;
    }
    fn pendingFn(_: *anyopaque) bool {
        return false;
    }
    fn decodeFn(_: *anyopaque, _: *std.ArrayList(u8)) RecvResult {
        return .{ .data = 0 };
    }
    fn writeFn(ctx: *anyopaque, bytes: []const u8) error{ OutOfMemory, WriteFailed }!void {
        const p = cast(ctx);
        try p.wire.bytes.appendSlice(p.gpa, bytes);
    }
    fn sendFn(ctx: *anyopaque) error{BrokenPipe}!void {
        const p = cast(ctx);
        return p.wire.send(p.sock);
    }
    fn wantWriteFn(ctx: *anyopaque) bool {
        return cast(ctx).wire.pendingLen() != 0;
    }
    fn deinitFn(ctx: *anyopaque) void {
        const p = cast(ctx);
        p.wire.bytes.deinit(p.gpa);
        p.gpa.destroy(p);
    }
};

// ---------------------------------------------------------------- TLS over std (temporary)

pub const CaOption = @FieldType(std.crypto.tls.Client.Options, "ca");

pub const StdTls = struct {
    gpa: std.mem.Allocator,
    sock: i32,
    client: std.crypto.tls.Client,
    input: Io.Reader,
    output: Io.Writer,
    wire: Wire = .{},
    /// Only during `init`: the input may wait for the socket.
    blocker: ?Blocker,
    in_buf: [std.crypto.tls.Client.min_buffer_len + (16 << 10)]u8,
    out_buf: [std.crypto.tls.Client.min_buffer_len]u8,
    read_buf: [std.crypto.tls.Client.min_buffer_len]u8,
    /// One record at most: std `flush` drops plaintext beyond one record (DESIGN.md 6.9).
    write_buf: [max_write]u8,

    comptime {
        std.debug.assert(@sizeOf(@FieldType(StdTls, "write_buf")) <= std.crypto.tls.max_ciphertext_inner_record_len);
    }

    /// The TLS handshake on the connected socket `sock` (blocking through `blocker`).
    pub fn create(gpa: std.mem.Allocator, io: Io, sock: i32, host: []const u8, ca: CaOption, blocker: Blocker) !*StdTls {
        const t = try gpa.create(StdTls);
        errdefer {
            t.wire.bytes.deinit(gpa);
            gpa.destroy(t);
        }
        t.gpa = gpa;
        t.sock = sock;
        t.wire = .{};
        t.blocker = blocker;
        t.input = .{ .buffer = &t.in_buf, .seek = 0, .end = 0, .vtable = &.{ .stream = inputStream, .readVec = inputReadVec } };
        t.output = .{ .buffer = &t.out_buf, .vtable = &.{ .drain = outputDrain } };
        var entropy: [std.crypto.tls.Client.Options.entropy_len]u8 = undefined;
        io.random(&entropy);
        t.client = std.crypto.tls.Client.init(&t.input, &t.output, .{
            .host = .{ .explicit = host },
            .ca = ca,
            .write_buffer = &t.write_buf,
            .read_buffer = &t.read_buf,
            .entropy = &entropy,
            .realtime_now = Io.Clock.real.now(io),
            .allow_truncation_attacks = true,
        }) catch |err| switch (err) {
            error.ReadFailed => return error.ConnectionResetByPeer,
            else => |e| return e,
        };
        try t.output.flush();
        try t.sendBlocking();
        t.blocker = null;
        return t;
    }

    pub fn transport(t: *StdTls) Transport {
        return .{ .ctx = t, .vtable = &vtable };
    }

    const vtable: Transport.VTable = .{
        .fd = fdFn,
        .recv = recvFn,
        .pending = pendingFn,
        .decode = decodeFn,
        .write = writeFn,
        .send = sendFn,
        .wantWrite = wantWriteFn,
        .deinit = deinitFn,
    };

    fn cast(ctx: *anyopaque) *StdTls {
        return @ptrCast(@alignCast(ctx));
    }

    fn sendBlocking(t: *StdTls) !void {
        while (true) {
            try t.wire.send(t.sock);
            if (t.wire.pendingLen() == 0) return;
            const b = t.blocker orelse return error.WouldBlock;
            try b.wait(b.ctx, linux.POLL.OUT);
        }
    }

    /// A whole record is buffered (the client then decrypts it without reading the socket).
    fn recordBuffered(t: *StdTls) bool {
        const raw = t.input.buffered();
        if (raw.len < 5) return false;
        return raw.len >= 5 + @as(usize, std.mem.readInt(u16, raw[3..5], .big));
    }

    fn fdFn(ctx: *anyopaque) i32 {
        return cast(ctx).sock;
    }

    fn recvFn(ctx: *anyopaque, out: *std.ArrayList(u8)) RecvResult {
        const t = cast(ctx);
        const in = &t.input;
        if (in.seek != 0) { // room for a whole record
            const n = in.end - in.seek;
            std.mem.copyForwards(u8, in.buffer[0..n], in.buffer[in.seek..in.end]);
            in.seek = 0;
            in.end = n;
        }
        const r = recvInto(t.sock, in.buffer[in.end..]);
        switch (r) {
            .data => |n| in.end += n,
            .eof => {
                // Records before the end still count.
                const d = decodeFn(ctx, out);
                return if (d == .err) d else .eof;
            },
            else => return r,
        }
        return decodeFn(ctx, out);
    }

    fn pendingFn(ctx: *anyopaque) bool {
        return cast(ctx).recordBuffered();
    }

    fn decodeFn(ctx: *anyopaque, out: *std.ArrayList(u8)) RecvResult {
        const t = cast(ctx);
        var n: usize = 0;
        while (t.recordBuffered()) {
            t.client.reader.fillMore() catch |err| switch (err) {
                error.EndOfStream => return .eof, // close_notify
                error.ReadFailed => return .{ .err = if (t.client.read_err) |e| @errorName(e) else "TLS read failed" },
            };
            const plain = t.client.reader.buffered();
            out.appendSlice(t.gpa, plain) catch return .{ .err = "out of memory" };
            n += plain.len;
            t.client.reader.tossBuffered();
        }
        return .{ .data = n };
    }

    fn writeFn(ctx: *anyopaque, bytes: []const u8) error{ OutOfMemory, WriteFailed }!void {
        const t = cast(ctx);
        try t.client.writer.writeAll(bytes);
        try t.client.writer.flush(); // at most one record buffered: the std flush is safe
        try t.output.flush();
    }

    fn sendFn(ctx: *anyopaque) error{BrokenPipe}!void {
        const t = cast(ctx);
        return t.wire.send(t.sock);
    }

    fn wantWriteFn(ctx: *anyopaque) bool {
        return cast(ctx).wire.pendingLen() != 0;
    }

    fn deinitFn(ctx: *anyopaque) void {
        const t = cast(ctx);
        if (t.blocker == null) {
            t.client.end() catch {};
            t.output.flush() catch {};
            t.wire.send(t.sock) catch {};
        }
        t.wire.bytes.deinit(t.gpa);
        t.gpa.destroy(t);
    }

    // The input reader: during the handshake it waits for the socket (through the blocker);
    // afterwards the client is only asked to read when a whole record is buffered, so this is
    // not reached.
    fn inputStream(r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        _ = w;
        _ = limit;
        try inputFill(r);
        return 0;
    }

    fn inputReadVec(r: *Io.Reader, data: [][]u8) Io.Reader.Error!usize {
        _ = data;
        try inputFill(r);
        return 0;
    }

    fn inputFill(r: *Io.Reader) Io.Reader.Error!void {
        const t: *StdTls = @alignCast(@fieldParentPtr("input", r));
        const b = t.blocker orelse return error.ReadFailed;
        // What the client wrote must leave before we wait for the answer.
        t.output.flush() catch return error.ReadFailed;
        t.sendBlocking() catch return error.ReadFailed;
        if (r.seek == r.end) {
            r.seek = 0;
            r.end = 0;
        } else if (r.end == r.buffer.len) {
            const n = r.end - r.seek;
            std.mem.copyForwards(u8, r.buffer[0..n], r.buffer[r.seek..r.end]);
            r.seek = 0;
            r.end = n;
        }
        while (true) {
            switch (recvInto(t.sock, r.buffer[r.end..])) {
                .data => |n| {
                    r.end += n;
                    return;
                },
                .eof => return error.EndOfStream,
                .again => b.wait(b.ctx, linux.POLL.IN) catch return error.ReadFailed,
                .err => return error.ReadFailed,
            }
        }
    }

    fn outputDrain(w: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
        const t: *StdTls = @alignCast(@fieldParentPtr("output", w));
        var total: usize = w.end;
        t.wire.bytes.appendSlice(t.gpa, w.buffered()) catch return error.WriteFailed;
        for (data[0 .. data.len - 1]) |d| {
            t.wire.bytes.appendSlice(t.gpa, d) catch return error.WriteFailed;
            total += d.len;
        }
        for (0..splat) |_| {
            t.wire.bytes.appendSlice(t.gpa, data[data.len - 1]) catch return error.WriteFailed;
            total += data[data.len - 1].len;
        }
        if (t.blocker != null) t.sendBlocking() catch return error.WriteFailed;
        return w.consume(total);
    }
};

test "plain transport over a socketpair" {
    const gpa = std.testing.allocator;
    var sv: [2]i32 = undefined;
    try std.testing.expectEqual(@as(usize, 0), linux.socketpair(linux.AF.UNIX, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0, &sv));
    defer for (sv) |s| {
        _ = linux.close(s);
    };
    const p = try Plain.create(gpa, sv[0]);
    const t = p.transport();
    defer t.deinit();
    try t.write("hello");
    try std.testing.expect(t.wantWrite());
    try t.send();
    try std.testing.expect(!t.wantWrite());
    var buf: [16]u8 = undefined;
    const n = linux.read(sv[1], &buf, buf.len);
    try std.testing.expectEqualStrings("hello", buf[0..n]);
    _ = linux.write(sv[1], "back", 4);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try std.testing.expectEqual(RecvResult{ .data = 4 }, t.recv(&out));
    try std.testing.expectEqualStrings("back", out.items);
    try std.testing.expectEqual(RecvResult.again, t.recv(&out));
}
