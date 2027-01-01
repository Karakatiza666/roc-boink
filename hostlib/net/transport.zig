//! Byte-stream transports for the IO-thread loops: the WebSocket client of the DVUI host and
//! the TCP connections of `tcp.zig` (core `Tcp`). Part of module `hostnet`.
//!
//! A `Transport` sits on a connected TCP socket that the IO thread owns and `poll`s. It is
//! used by one thread only. Every call in the loop is **nonblocking**:
//!
//! - `fd()`: the socket to poll. The loop polls `POLLIN` when it wants bytes and `POLLOUT`
//!   while `wantWrite()`.
//! - `recv(out)`: after `POLLIN`, at most **one** socket read; then every plaintext byte that
//!   can be produced is appended to `out` (TLS: every complete record buffered is decrypted).
//!   `.data = n` may be 0 (only a partial record, or only a handshake/ticket record arrived).
//!   `.eof` also after a TLS close_notify (plaintext before it is appended first).
//! - `pending()`: plaintext can be produced **without** reading the socket (TLS records that
//!   are complete in the transport's buffer but were not decoded). The loop must call
//!   `decode(out)` when this is true instead of waiting on `poll`: no `POLLIN` comes for bytes
//!   already read.
//! - `decode(out)`: decode buffered plaintext without touching the socket (same results as
//!   `recv`, never `.again`).
//! - `write(bytes)`: take `bytes` (any length) into the transport's outgoing buffer (TLS:
//!   encrypted at once, records of at most 16 KiB). The outgoing buffer grows to fit; the
//!   loop bounds it by calling `write` only when `wantWrite()` is false.
//! - `send()`: write what the socket takes now (`MSG_DONTWAIT`); error: the connection broke.
//! - `wantWrite()`: bytes are waiting to be sent. Protocol output of the transport (a TLS 1.3
//!   KeyUpdate answer, a fatal alert) shows up here too, so the loop must also `send()` when
//!   nothing of its own is queued.
//! - `deinit()`: best-effort close (TLS close_notify, nonblocking), free. Does not close `fd`.
//!
//! The handshake (TLS) is blocking, before the loop: `RecordsTls.create` takes a `Blocker`
//! that waits for the socket with the connection's deadline and abort flag.
//!
//! Implementations: `Plain` (TCP) and `RecordsTls` (`wss://`): std's `tls.Client.init` does
//! the handshake and the certificate checks, then the `tls-records` package
//! (`zig/tls-records`) takes over the record layer (docs/gpu/DESIGN.md 6.9).
const std = @import("std");
const os = @import("hostio").os;
const sys = os.sys;
const Io = std.Io;
const tls_records = @import("tls_records");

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
        const rc = sys.recvfrom(fd, buf.ptr, buf.len, sys.MSG.DONTWAIT, null, null);
        switch (sys.errno(rc)) {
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
            const rc = sys.sendto(fd, rest.ptr, rest.len, sys.MSG.DONTWAIT | sys.MSG.NOSIGNAL, null, 0);
            switch (sys.errno(rc)) {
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

// ---------------------------------------------------------------- TLS (tls-records)

pub const CaOption = @FieldType(std.crypto.tls.Client.Options, "ca");

/// TLS 1.2 / 1.3 over `tls-records`: std's handshake (blocking, through the `Blocker`), then
/// a sans-IO record layer that answers KeyUpdate, ignores TLS 1.2 renegotiation requests,
/// never drops or corrupts data on short buffers, and shares nothing with another thread.
pub const RecordsTls = struct {
    gpa: std.mem.Allocator,
    sock: i32,
    dec: tls_records.Decryptor,
    enc: tls_records.Encryptor,
    /// Ciphertext read and not decrypted yet. After a decode it holds less than one record,
    /// so a socket read always has room for a whole one.
    in_buf: [2 * tls_records.max_record_len]u8,
    in_len: usize = 0,
    /// Ciphertext to send.
    wire: Wire = .{},
    /// Why the connection failed (a bad record, a peer's fatal alert); every later
    /// `recv`/`decode` reports it again.
    failed: ?[]const u8 = null,
    /// The peer sent close_notify.
    peer_closed: bool = false,

    comptime {
        // The handshake's read-ahead goes into `in_buf`.
        std.debug.assert(@sizeOf(@FieldType(Handshake, "in_buf")) <= @sizeOf(@FieldType(RecordsTls, "in_buf")));
    }

    /// The TLS handshake on the connected socket `sock` (blocking through `blocker`).
    pub fn create(gpa: std.mem.Allocator, io: Io, sock: i32, host: []const u8, ca: CaOption, blocker: Blocker) !*RecordsTls {
        const t = try gpa.create(RecordsTls);
        errdefer {
            t.wire.bytes.deinit(gpa);
            gpa.destroy(t);
        }
        t.gpa = gpa;
        t.sock = sock;
        t.in_len = 0;
        t.wire = .{};
        t.failed = null;
        t.peer_closed = false;

        // The handshake buffers live on this (the IO thread's) stack only until `split`.
        var hs: Handshake = .{ .t = t, .blocker = blocker, .input = undefined, .output = undefined };
        hs.input = .{ .buffer = &hs.in_buf, .seek = 0, .end = 0, .vtable = &.{ .stream = Handshake.inputStream, .readVec = Handshake.inputReadVec } };
        hs.output = .{ .buffer = &hs.out_buf, .vtable = &.{ .drain = Handshake.outputDrain } };
        var entropy: [std.crypto.tls.Client.Options.entropy_len]u8 = undefined;
        io.random(&entropy);
        var client = std.crypto.tls.Client.init(&hs.input, &hs.output, .{
            .host = .{ .explicit = host },
            .ca = ca,
            // The std record layer is never used: tls-records takes over below.
            .read_buffer = &.{},
            .write_buffer = &.{},
            .entropy = &entropy,
            .realtime_now = Io.Clock.real.now(io),
        }) catch |err| switch (err) {
            // The blocker's reason (deadline, abort) when it was the blocker that failed.
            error.ReadFailed, error.WriteFailed => return hs.err orelse error.ConnectionResetByPeer,
            else => |e| return e,
        };
        std.crypto.secureZero(u8, &entropy);
        hs.output.flush() catch return hs.err orelse error.ConnectionResetByPeer;
        try hs.sendBlocking();
        const halves = try tls_records.split(&client);
        t.dec = halves.decryptor;
        t.enc = halves.encryptor;
        @memcpy(t.in_buf[0..halves.read_ahead.len], halves.read_ahead);
        t.in_len = halves.read_ahead.len;
        return t;
    }

    pub fn transport(t: *RecordsTls) Transport {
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

    fn cast(ctx: *anyopaque) *RecordsTls {
        return @ptrCast(@alignCast(ctx));
    }

    fn fdFn(ctx: *anyopaque) i32 {
        return cast(ctx).sock;
    }

    fn recvFn(ctx: *anyopaque, out: *std.ArrayList(u8)) RecvResult {
        const t = cast(ctx);
        if (t.failed) |why| return .{ .err = why };
        if (t.peer_closed) return .eof;
        switch (recvInto(t.sock, t.in_buf[t.in_len..])) {
            .data => |n| t.in_len += n,
            .again => if (!pendingFn(ctx)) return .again,
            .eof => {
                // Records before the end still count. A TCP end without close_notify is an
                // end too: the WebSocket closing handshake protects the application data.
                const d = t.decodeAll(out);
                return if (d == .err) d else .eof;
            },
            .err => |why| return .{ .err = why },
        }
        return t.decodeAll(out);
    }

    fn pendingFn(ctx: *anyopaque) bool {
        const t = cast(ctx);
        if (t.failed != null or t.peer_closed) return false;
        return tls_records.Decryptor.completeRecordLen(t.in_buf[0..t.in_len]) != null;
    }

    fn decodeFn(ctx: *anyopaque, out: *std.ArrayList(u8)) RecvResult {
        const t = cast(ctx);
        if (t.failed) |why| return .{ .err = why };
        if (t.peer_closed) return .eof;
        return t.decodeAll(out);
    }

    /// Decrypts every complete record buffered into `out`.
    fn decodeAll(t: *RecordsTls, out: *std.ArrayList(u8)) RecvResult {
        var total: usize = 0;
        var off: usize = 0;
        defer {
            std.mem.copyForwards(u8, t.in_buf[0 .. t.in_len - off], t.in_buf[off..t.in_len]);
            t.in_len -= off;
        }
        while (true) {
            out.ensureUnusedCapacity(t.gpa, tls_records.min_plaintext_buffer_len) catch return .{ .err = "out of memory" };
            const d = t.dec.decrypt(t.in_buf[off..t.in_len], out.unusedCapacitySlice()) catch |err| return t.fail(err);
            out.items.len += d.plaintext.len;
            total += d.plaintext.len;
            off += d.consumed;
            if (d.key_update_requested) {
                // Answer at once (RFC 8446 4.6.3), even with nothing else to send: the loop
                // sees `wantWrite()`.
                t.enc.queueKeyUpdate();
                t.encryptInto(&.{}) catch return .{ .err = "out of memory" };
            }
            if (d.close_notify) {
                t.peer_closed = true;
                return .eof;
            }
            if (d.consumed == 0) return .{ .data = total };
        }
    }

    fn fail(t: *RecordsTls, err: tls_records.Error) RecvResult {
        const why: []const u8 = if (err == error.TlsAlert) alertReason(t.dec.alert.?.description) else @errorName(err);
        t.failed = why;
        // Tell the peer why (best effort: it leaves with the next `send` or in `deinit`).
        if (tls_records.alertFor(err)) |desc| {
            if (t.wire.bytes.ensureUnusedCapacity(t.gpa, tls_records.max_record_len)) {
                if (t.enc.fatalAlert(desc, t.wire.bytes.unusedCapacitySlice())) |rec| {
                    t.wire.bytes.items.len += rec.len;
                } else |_| {}
            } else |_| {}
        }
        return .{ .err = why };
    }

    fn alertReason(desc: std.crypto.tls.Alert.Description) []const u8 {
        const info = @typeInfo(std.crypto.tls.Alert.Description).@"enum";
        inline for (info.field_names, info.field_values) |name, value| {
            if (@backingInt(desc) == value) return "TLS alert: " ++ name;
        }
        return "TLS alert";
    }

    /// Encrypts `bytes` (and a pending KeyUpdate) onto the wire.
    fn encryptInto(t: *RecordsTls, bytes: []const u8) error{ OutOfMemory, WriteFailed }!void {
        var rest = bytes;
        while (true) {
            try t.wire.bytes.ensureUnusedCapacity(t.gpa, t.enc.ciphertextLen(rest.len));
            const e = t.enc.encrypt(rest, t.wire.bytes.unusedCapacitySlice()) catch return error.WriteFailed;
            t.wire.bytes.items.len += e.ciphertext.len;
            rest = rest[e.consumed..];
            if (rest.len == 0 and !t.enc.key_update_pending) return;
        }
    }

    fn writeFn(ctx: *anyopaque, bytes: []const u8) error{ OutOfMemory, WriteFailed }!void {
        const t = cast(ctx);
        if (t.failed != null) return error.WriteFailed;
        return t.encryptInto(bytes);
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
        if (!t.enc.closed) close: {
            t.wire.bytes.ensureUnusedCapacity(t.gpa, tls_records.max_record_len) catch break :close;
            const rec = t.enc.close(t.wire.bytes.unusedCapacitySlice()) catch break :close;
            t.wire.bytes.items.len += rec.len;
        }
        t.wire.send(t.sock) catch {};
        t.wire.bytes.deinit(t.gpa);
        std.crypto.secureZero(u8, std.mem.asBytes(&t.dec.cipher));
        std.crypto.secureZero(u8, std.mem.asBytes(&t.enc.cipher));
        t.gpa.destroy(t);
    }

    /// std's `tls.Client.init` reads and writes through these. The input waits for the
    /// socket through the blocker; the output goes to `wire` and is sent before every wait.
    const Handshake = struct {
        t: *RecordsTls,
        blocker: Blocker,
        /// The blocker's error, which std turns into `ReadFailed` / `WriteFailed`.
        err: ?anyerror = null,
        input: Io.Reader,
        output: Io.Writer,
        in_buf: [std.crypto.tls.Client.min_buffer_len + (16 << 10)]u8 = undefined,
        out_buf: [std.crypto.tls.Client.min_buffer_len]u8 = undefined,

        fn sendBlocking(h: *Handshake) !void {
            const t = h.t;
            while (true) {
                try t.wire.send(t.sock);
                if (t.wire.pendingLen() == 0) return;
                h.blocker.wait(h.blocker.ctx, sys.POLL.OUT) catch |e| {
                    h.err = e;
                    return e;
                };
            }
        }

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
            const h: *Handshake = @alignCast(@fieldParentPtr("input", r));
            // What the client wrote must leave before we wait for the answer.
            h.output.flush() catch return error.ReadFailed;
            h.sendBlocking() catch return error.ReadFailed;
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
                switch (recvInto(h.t.sock, r.buffer[r.end..])) {
                    .data => |n| {
                        r.end += n;
                        return;
                    },
                    .eof => return error.EndOfStream,
                    .again => h.blocker.wait(h.blocker.ctx, sys.POLL.IN) catch |e| {
                        h.err = e;
                        return error.ReadFailed;
                    },
                    .err => return error.ReadFailed,
                }
            }
        }

        fn outputDrain(w: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
            const h: *Handshake = @alignCast(@fieldParentPtr("output", w));
            const wire = &h.t.wire.bytes;
            const gpa = h.t.gpa;
            var total: usize = w.end;
            wire.appendSlice(gpa, w.buffered()) catch return error.WriteFailed;
            for (data[0 .. data.len - 1]) |d| {
                wire.appendSlice(gpa, d) catch return error.WriteFailed;
                total += d.len;
            }
            for (0..splat) |_| {
                wire.appendSlice(gpa, data[data.len - 1]) catch return error.WriteFailed;
                total += data[data.len - 1].len;
            }
            h.sendBlocking() catch return error.WriteFailed;
            return w.consume(total);
        }
    };
};

test "plain transport over a socketpair" {
    const gpa = std.testing.allocator;
    var sv: [2]i32 = undefined;
    try std.testing.expectEqual(@as(usize, 0), sys.socketpair(sys.AF.UNIX, sys.SOCK.STREAM | sys.SOCK.CLOEXEC, 0, &sv));
    defer for (sv) |s| {
        _ = sys.close(s);
    };
    const p = try Plain.create(gpa, sv[0]);
    const t = p.transport();
    defer t.deinit();
    try t.write("hello");
    try std.testing.expect(t.wantWrite());
    try t.send();
    try std.testing.expect(!t.wantWrite());
    var buf: [16]u8 = undefined;
    const n = sys.read(sv[1], &buf, buf.len);
    try std.testing.expectEqualStrings("hello", buf[0..n]);
    _ = sys.write(sv[1], "back", 4);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try std.testing.expectEqual(RecvResult{ .data = 4 }, t.recv(&out));
    try std.testing.expectEqualStrings("back", out.items);
    try std.testing.expectEqual(RecvResult.again, t.recv(&out));
}
