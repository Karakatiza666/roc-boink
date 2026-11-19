//! WebSocket client connections (RFC 6455), one IO thread per connection
//! (docs/gpu/DESIGN.md 6.8, kinds 20 to 28 of 5.3, section 7).
//!
//! The IO thread owns the socket and its `Transport` (`transport.zig`: plain TCP, or TLS for
//! `wss://`): DNS, TCP (`TCP_NODELAY`), the TLS handshake, the opening handshake, frames,
//! masking, fragment assembly, Pong answers, keepalive Pings, the closing handshake and a
//! bounded inbound queue of whole messages. Its loop `poll`s the socket and an eventfd:
//!
//! - **Writes never block.** Outgoing frames are encoded on the IO thread; at most one chunk
//!   of at most one TLS record (16 KiB) goes to the transport per turn, and only once the
//!   previous chunk has left (`Transport.send` uses `MSG_DONTWAIT`; `POLLOUT` while bytes
//!   wait). A peer that is itself blocked writing to us can never deadlock the thread.
//! - **Reads:** one `Transport.recv` per `POLLIN` (one socket read, then every complete TLS
//!   record buffered is decrypted); `Transport.pending` records left undecoded during
//!   backpressure are decoded before the loop waits again.
//! - **Backpressure:** at `max_queue_messages` messages or `max_queue_bytes` bytes queued the
//!   thread stops reading (TCP flow control pushes back); a `receive` that makes room wakes it.
//!
//! The UI thread only appends to mutex-protected queues and writes the eventfd: `send`,
//! `close`, `ping`, `pong`, `bufferedAmount` and `receive` never wait. A `receive` with nothing
//! queued registers a `Waiter`; when a message (or the end) arrives the IO thread posts a
//! `ready` completion and the scheduler calls `receive` again. The message itself stays queued
//! until that call, so a canceled `receive!` loses nothing.
//!
//! Closing (roc-websocket semantics): `close` queues Close and later sends give `closing`;
//! `receive` delivers the messages still on their way and then `closed` (`by = us`, clean once
//! the peer's Close arrives, within `close_timeout_ms`). A peer's Close is echoed at once if
//! nothing is queued for the app, else when a `receive` (or `close`) finds the queue empty, so
//! replies to the last messages still go out before the echo; then `closed` (`by = peer`).
//! Protocol errors fail the connection with 1002 (1007 invalid UTF-8, 1009 over
//! `max_message`): `closed` with `by = us`, `clean = false`. A broken socket or a missing Pong
//! gives code 1006, `by = transport`.
const std = @import("std");
const completion = @import("completion.zig");
const http = @import("http.zig");
const transport = @import("transport.zig");
const Transport = transport.Transport;
const linux = std.os.linux;
const Io = std.Io;
const Waiter = completion.Waiter;
const Lock = completion.Lock;
const Header = http.Header;

pub const Options = struct {
    /// Ping after this much silence (no bytes received).
    keepalive_ms: u64 = 30_000,
    /// No Pong this long after our keepalive Ping: the connection is dead (1006).
    pong_timeout_ms: u64 = 30_000,
    /// The closing handshake (and the flush of the last frames) gives up after this.
    close_timeout_ms: u64 = 5_000,
    /// DNS, TCP, TLS and the upgrade together.
    connect_timeout_ms: u64 = 30_000,
    max_queue_messages: usize = 1024,
    max_queue_bytes: usize = 16 << 20,
    /// `ConnectRequest.max_message` 0 means this.
    default_max_message: u64 = 16 << 20,
    /// Static TLS (about 256 KiB in a test binary) comes out of it too.
    io_stack_size: usize = 2 << 20,
};

pub const ConnId = u64;

pub const Kind = enum(u8) { text = 1, binary = 2 };

/// A whole message. `data` is owned by the caller of `receive` (free it with `Ws.freeMessage`).
pub const Message = struct { kind: Kind, data: []u8 };

pub const By = enum(u8) { peer = 0, us = 1, transport = 2 };

/// How a connection ended. `reason` lives as long as the connection.
pub const Closure = struct { code: u16, reason: []const u8, clean: bool, by: By };

/// Why a call failed; `status` is the code of DESIGN.md 5.3.
pub const Fail = union(enum) {
    closed: Closure,
    closing,
    too_large: u64,
    invalid_close: []const u8,
    control_too_long: u64,

    pub fn status(f: Fail) u16 {
        return switch (f) {
            .closed => 3,
            .closing => 4,
            .too_large => 6,
            .invalid_close => 8,
            .control_too_long => 9,
        };
    }
};

pub const Received = union(enum) {
    message: Message,
    closed: Closure,
    /// Nothing yet: a `ready` completion goes to the waiter when something arrives.
    wait,
};

pub const ConnectRequest = struct {
    url: []const u8,
    protocols: []const []const u8 = &.{},
    headers: []const Header = &.{},
    /// 0: `Options.default_max_message`.
    max_message: u64 = 0,
};

/// Status codes of the connect completion (DESIGN.md 5.3, kind 20).
pub const connect_status = struct {
    pub const ok: u16 = 200; // num: the connection id, text: the protocol
    pub const canceled: u16 = 2;
    pub const refused: u16 = 5; // text: "HTTP 403 Forbidden" or the handshake check that failed
    pub const network: u16 = 0; // text: the reason
};

pub fn isSendableCode(code: u16) bool {
    return (code >= 1000 and code <= 1003) or (code >= 1007 and code <= 1014) or (code >= 3000 and code <= 4999);
}

// ==================================================================== the UI-thread side

pub const Ws = struct {
    gpa: std.mem.Allocator,
    queue: *completion.Queue,
    /// The `Io` (DNS, connect) and the shared CA bundle.
    net: *http.Http,
    opts: Options,
    conns: std.AutoHashMapUnmanaged(ConnId, *Conn) = .empty,
    /// Released connections whose IO thread has not ended yet.
    zombies: std.ArrayList(*Conn) = .empty,
    next_id: ConnId = 1,

    /// `gpa` must be thread-safe.
    pub fn init(gpa: std.mem.Allocator, queue: *completion.Queue, net: *http.Http, opts: Options) Ws {
        return .{ .gpa = gpa, .queue = queue, .net = net, .opts = opts };
    }

    /// Release every connection (Close 1001), wait for the IO threads (each bounded by
    /// `close_timeout_ms`, or `connect_timeout_ms` while connecting) and free everything.
    pub fn deinit(w: *Ws) void {
        var it = w.conns.valueIterator();
        var ids: std.ArrayList(ConnId) = .empty;
        defer ids.deinit(w.gpa);
        while (it.next()) |c| ids.append(w.gpa, c.*.id) catch @panic("ws: out of memory");
        for (ids.items) |id| w.release(id);
        for (w.zombies.items) |c| {
            c.thread.join();
            c.destroy();
        }
        w.zombies.deinit(w.gpa);
        w.conns.deinit(w.gpa);
    }

    /// Open a connection (never waits). The connect completion goes to `waiter`
    /// (`connect_status`). The handle is valid at once; release it with `release`.
    pub fn connect(w: *Ws, waiter: Waiter, req: ConnectRequest) !ConnId {
        w.reap();
        const c = try Conn.create(w, req);
        errdefer c.destroy();
        c.id = w.next_id;
        c.connect_waiter = waiter;
        try w.conns.ensureUnusedCapacity(w.gpa, 1);
        c.thread = try std.Thread.spawn(.{ .stack_size = w.opts.io_stack_size }, Conn.main, .{c});
        w.next_id += 1;
        w.conns.putAssumeCapacity(c.id, c);
        return c.id;
    }

    /// End a connection's ownership (scope end): Close 1001 if it is open, abort it if it is
    /// connecting. The handle is invalid afterwards; the IO thread finishes on its own.
    pub fn release(w: *Ws, id: ConnId) void {
        const kv = w.conns.fetchRemove(id) orelse return;
        const c = kv.value;
        c.lock.lock();
        c.released = true;
        c.waiter = null;
        switch (c.phase) {
            .connecting => {
                c.abort = true;
                if (c.fd >= 0) _ = linux.shutdown(c.fd, linux.SHUT.RDWR);
            },
            .open => c.queueCloseLocked(1001, "") catch {
                c.abort = true;
            },
            .peer_held => c.echoHeldLocked(),
            .closing_us, .closed => {},
        }
        c.lock.unlock();
        c.efd.signal();
        w.zombies.append(w.gpa, c) catch {
            c.thread.join();
            c.destroy();
            return;
        };
        w.reap();
    }

    /// Join and free released connections whose IO thread has ended (never waits).
    pub fn reap(w: *Ws) void {
        var i: usize = 0;
        while (i < w.zombies.items.len) {
            const c = w.zombies.items[i];
            if (c.done.load(.acquire)) {
                c.thread.join();
                c.destroy();
                _ = w.zombies.swapRemove(i);
            } else i += 1;
        }
    }

    /// Connections not released yet, and released ones still ending.
    pub fn counts(w: *Ws) struct { live: usize, ending: usize } {
        return .{ .live = w.conns.count(), .ending = w.zombies.items.len };
    }

    fn get(w: *Ws, id: ConnId) ?*Conn {
        return w.conns.get(id);
    }

    const stale: Fail = .{ .closed = .{ .code = 1001, .reason = "", .clean = true, .by = .us } };

    /// Queue a message. Never waits.
    pub fn send(w: *Ws, id: ConnId, kind: Kind, bytes: []const u8) error{OutOfMemory}!?Fail {
        const c = w.get(id) orelse return stale;
        c.lock.lock();
        defer c.lock.unlock();
        if (c.sendFailLocked()) |f| return f;
        if (bytes.len > c.max_message) return .{ .too_large = bytes.len };
        try c.out.append(c.gpa, .{ .opcode = @intCast(@backingInt(kind)), .payload = try c.gpa.dupe(u8, bytes), .data = true });
        c.buffered += bytes.len;
        c.efd.signal();
        return null;
    }

    pub fn ping(w: *Ws, id: ConnId, payload: []const u8) error{OutOfMemory}!?Fail {
        return w.control(id, op_ping, payload);
    }

    pub fn pong(w: *Ws, id: ConnId, payload: []const u8) error{OutOfMemory}!?Fail {
        return w.control(id, op_pong, payload);
    }

    fn control(w: *Ws, id: ConnId, opcode: u4, payload: []const u8) error{OutOfMemory}!?Fail {
        const c = w.get(id) orelse return stale;
        if (payload.len > 125) return .{ .control_too_long = payload.len };
        c.lock.lock();
        defer c.lock.unlock();
        if (c.sendFailLocked()) |f| return f;
        try c.prio.append(c.gpa, .{ .opcode = opcode, .payload = try c.gpa.dupe(u8, payload) });
        c.efd.signal();
        return null;
    }

    /// Start the closing handshake. Never waits.
    pub fn close(w: *Ws, id: ConnId, code: u16, reason: []const u8) error{OutOfMemory}!?Fail {
        const c = w.get(id) orelse return stale;
        if (!isSendableCode(code)) return .{ .invalid_close = "this close code may not be sent" };
        if (reason.len > 123) return .{ .invalid_close = "the reason is over 123 bytes" };
        if (!std.unicode.utf8ValidateSlice(reason)) return .{ .invalid_close = "the reason is not UTF-8" };
        c.lock.lock();
        defer c.lock.unlock();
        switch (c.phase) {
            .open => try c.queueCloseLocked(code, reason),
            .peer_held => c.echoHeldLocked(),
            .closing_us => return .closing,
            .closed => return .{ .closed = c.closure.? },
            .connecting => {
                c.abort = true;
                if (c.fd >= 0) _ = linux.shutdown(c.fd, linux.SHUT.RDWR);
            },
        }
        c.efd.signal();
        return null;
    }

    /// The next message, or the closure once every message was delivered, or `wait` (then
    /// `waiter` gets a `ready` completion when there is an answer). Never waits.
    pub fn receive(w: *Ws, id: ConnId, waiter: Waiter) Received {
        const c = w.get(id) orelse return .{ .closed = stale.closed };
        c.lock.lock();
        defer c.lock.unlock();
        if (c.in_head < c.inbox.items.len) {
            const m = c.inbox.items[c.in_head];
            c.in_head += 1;
            c.in_bytes -= m.data.len;
            if (c.in_head == c.inbox.items.len) {
                c.inbox.clearRetainingCapacity();
                c.in_head = 0;
            }
            if (c.paused and !c.fullLocked()) c.efd.signal(); // room again: read on
            return .{ .message = m };
        }
        if (c.phase == .peer_held) {
            c.echoHeldLocked();
            c.efd.signal();
        }
        if (c.closure) |cl| return .{ .closed = cl };
        c.waiter = waiter;
        return .wait;
    }

    /// Forget the waiter of a canceled `receive` (optional: a stale completion is dropped by
    /// its sequence number anyway).
    pub fn cancelReceive(w: *Ws, id: ConnId) void {
        const c = w.get(id) orelse return;
        c.lock.lock();
        c.waiter = null;
        c.lock.unlock();
    }

    /// Bytes of queued messages not yet handed to the socket.
    pub fn bufferedAmount(w: *Ws, id: ConnId) union(enum) { amount: u64, fail: Fail } {
        const c = w.get(id) orelse return .{ .fail = stale };
        c.lock.lock();
        defer c.lock.unlock();
        if (c.closure) |cl| if (c.phase == .closed) return .{ .fail = .{ .closed = cl } };
        return .{ .amount = c.buffered };
    }

    pub fn freeMessage(w: *Ws, m: Message) void {
        if (m.data.len != 0) w.gpa.free(m.data);
    }
};

// ==================================================================== the connection

const op_cont: u4 = 0;
const op_text: u4 = 1;
const op_binary: u4 = 2;
const op_close: u4 = 8;
const op_ping: u4 = 9;
const op_pong: u4 = 10;

const OutFrame = struct {
    opcode: u4,
    payload: []u8,
    /// Counts in `bufferedAmount`.
    data: bool = false,
};

const Phase = enum { connecting, open, closing_us, peer_held, closed };

/// The largest plaintext chunk handed to the transport per turn (one TLS record).
const max_record_plaintext = transport.max_write;

const Conn = struct {
    w: *Ws,
    gpa: std.mem.Allocator,
    id: ConnId = 0,
    arena: std.heap.ArenaAllocator,
    url: []const u8,
    protocols: []const []const u8,
    headers: []const Header,
    max_message: u64,
    connect_waiter: Waiter = .{ .task = 0, .seq = 0 },
    thread: std.Thread = undefined,
    efd: completion.EventFd,
    done: std.atomic.Value(bool) = .init(false),

    // ---- shared with the UI thread (under `lock`)
    lock: Lock = .{},
    phase: Phase = .connecting,
    out: std.ArrayList(OutFrame) = .empty,
    out_head: usize = 0,
    prio: std.ArrayList(OutFrame) = .empty,
    buffered: u64 = 0,
    inbox: std.ArrayList(Message) = .empty,
    in_head: usize = 0,
    in_bytes: usize = 0,
    /// The IO thread stopped reading because the inbox is full.
    paused: bool = false,
    waiter: ?Waiter = null,
    closure: ?Closure = null,
    closure_reason: std.ArrayList(u8) = .empty,
    /// A peer's Close whose echo waits for the app to drain the inbox.
    held_code: u16 = 0,
    released: bool = false,
    abort: bool = false,
    fd: i32 = -1,
    protocol: []u8 = &.{},
    /// Our Close (for the closure once the peer answers).
    our_code: u16 = 0,
    our_reason: std.ArrayList(u8) = .empty,

    // ---- the IO thread only
    tr: ?Transport = null,
    rng: std.Random.DefaultCsprng = undefined,
    inbuf: std.ArrayList(u8) = .empty,
    in_off: usize = 0,
    cur: std.ArrayList(u8) = .empty,
    cur_off: usize = 0,
    cur_data_len: usize = 0,
    /// Frames the IO thread itself sends first (Pong answers, keepalive Pings).
    auto: std.ArrayList(OutFrame) = .empty,
    assembly: std.ArrayList(u8) = .empty,
    assembling: ?Kind = null,
    close_sent: bool = false,
    read_eof: bool = false,
    deadline_ns: u64 = 0,
    last_rx_ns: u64 = 0,
    ping_sent_ns: u64 = 0,
    close_deadline_ns: u64 = 0,

    fn create(w: *Ws, req: ConnectRequest) !*Conn {
        const c = try w.gpa.create(Conn);
        errdefer w.gpa.destroy(c);
        c.* = .{
            .w = w,
            .gpa = w.gpa,
            .arena = .init(w.gpa),
            .url = undefined,
            .protocols = undefined,
            .headers = undefined,
            .max_message = if (req.max_message == 0) w.opts.default_max_message else req.max_message,
            .efd = try completion.EventFd.init(),
        };
        errdefer c.efd.deinit();
        errdefer c.arena.deinit();
        const a = c.arena.allocator();
        c.url = try a.dupe(u8, req.url);
        const ps = try a.alloc([]const u8, req.protocols.len);
        for (ps, req.protocols) |*d, s| d.* = try a.dupe(u8, s);
        c.protocols = ps;
        const hs = try a.alloc(Header, req.headers.len);
        for (hs, req.headers) |*d, s| {
            if (std.mem.indexOfAny(u8, s.name, ":\r\n") != null or std.mem.indexOfAny(u8, s.value, "\r\n") != null) return error.BadHeader;
            d.* = .{ .name = try a.dupe(u8, s.name), .value = try a.dupe(u8, s.value) };
        }
        c.headers = hs;
        return c;
    }

    /// After the IO thread ended.
    fn destroy(c: *Conn) void {
        const gpa = c.gpa;
        for (c.out.items[c.out_head..]) |f| gpa.free(f.payload);
        c.out.deinit(gpa);
        for (c.prio.items) |f| gpa.free(f.payload);
        c.prio.deinit(gpa);
        for (c.auto.items) |f| gpa.free(f.payload);
        c.auto.deinit(gpa);
        for (c.inbox.items[c.in_head..]) |m| if (m.data.len != 0) gpa.free(m.data);
        c.inbox.deinit(gpa);
        c.closure_reason.deinit(gpa);
        c.our_reason.deinit(gpa);
        if (c.protocol.len != 0) gpa.free(c.protocol);
        c.inbuf.deinit(gpa);
        c.cur.deinit(gpa);
        c.assembly.deinit(gpa);
        c.efd.deinit();
        c.arena.deinit();
        gpa.destroy(c);
    }

    // ---------------------------------------------------------------- shared helpers (locked)

    fn sendFailLocked(c: *Conn) ?Fail {
        return switch (c.phase) {
            .open, .peer_held => null,
            .connecting, .closing_us => .closing,
            .closed => .{ .closed = c.closure.? },
        };
    }

    fn fullLocked(c: *Conn) bool {
        return c.inbox.items.len - c.in_head >= c.w.opts.max_queue_messages or c.in_bytes >= c.w.opts.max_queue_bytes;
    }

    fn queueCloseLocked(c: *Conn, code: u16, reason: []const u8) !void {
        const p = try c.gpa.alloc(u8, 2 + reason.len);
        std.mem.writeInt(u16, p[0..2], code, .big);
        @memcpy(p[2..], reason);
        c.out.append(c.gpa, .{ .opcode = op_close, .payload = p }) catch |e| {
            c.gpa.free(p);
            return e;
        };
        c.our_code = code;
        c.our_reason.clearRetainingCapacity();
        try c.our_reason.appendSlice(c.gpa, reason);
        c.phase = .closing_us;
    }

    /// Echo the peer's held Close now: queued after everything the app sent.
    fn echoHeldLocked(c: *Conn) void {
        std.debug.assert(c.phase == .peer_held);
        const code = c.held_code;
        const p: []u8 = if (code == 1005) &.{} else c.gpa.alloc(u8, 2) catch &.{};
        if (p.len == 2) std.mem.writeInt(u16, p[0..2], code, .big);
        c.out.append(c.gpa, .{ .opcode = op_close, .payload = p }) catch {};
        c.setClosureLocked(code, c.closure_reason.items, true, .peer);
    }

    /// The end of the connection as the app sees it. `reason` may alias `closure_reason`.
    fn setClosureLocked(c: *Conn, code: u16, reason: []const u8, clean: bool, by: By) void {
        if (reason.ptr != c.closure_reason.items.ptr) {
            c.closure_reason.clearRetainingCapacity();
            c.closure_reason.appendSlice(c.gpa, reason) catch {};
        }
        c.closure = .{ .code = code, .reason = c.closure_reason.items, .clean = clean, .by = by };
        c.phase = .closed;
        c.wakeWaiterLocked();
    }

    fn wakeWaiterLocked(c: *Conn) void {
        if (c.waiter) |wt| {
            c.waiter = null;
            c.w.queue.postOrStatus(wt, completion.status.ready, 0, "", "");
        }
    }

    // ---------------------------------------------------------------- the IO thread

    fn main(c: *Conn) void {
        defer {
            c.finish();
            c.done.store(true, .release);
        }
        var seed: [std.Random.DefaultCsprng.secret_seed_length]u8 = undefined;
        c.w.net.io().random(&seed);
        c.rng = .init(seed);
        c.deadline_ns = http.nowNs() + c.w.opts.connect_timeout_ms * std.time.ns_per_ms;
        c.handshake() catch |err| {
            c.lock.lock();
            const aborted = c.abort;
            c.setClosureLocked(1006, "", false, .transport);
            c.lock.unlock();
            const q = c.w.queue;
            switch (err) {
                error.Refused => q.postOrStatus(c.connect_waiter, connect_status.refused, 0, c.inbuf.items, ""),
                else => if (aborted)
                    q.postOrStatus(c.connect_waiter, connect_status.canceled, 0, "", "")
                else
                    q.postOrStatus(c.connect_waiter, connect_status.network, 0, @errorName(err), ""),
            }
            return;
        };
        c.last_rx_ns = http.nowNs();
        c.lock.lock();
        if (c.abort) {
            c.setClosureLocked(1006, "", false, .transport);
            c.lock.unlock();
            c.w.queue.postOrStatus(c.connect_waiter, connect_status.canceled, 0, "", "");
            return;
        }
        if (c.released) {
            c.phase = .open;
            c.queueCloseLocked(1001, "") catch {};
        } else c.phase = .open;
        c.lock.unlock();
        c.w.queue.postOrStatus(c.connect_waiter, connect_status.ok, c.id, c.protocol, "");
        c.run() catch |err| {
            c.lock.lock();
            if (c.phase != .closed) c.setClosureLocked(1006, @errorName(err), false, .transport);
            c.lock.unlock();
        };
    }

    fn finish(c: *Conn) void {
        if (c.tr) |t| t.deinit(); // best effort close_notify (TLS)
        c.tr = null;
        c.lock.lock();
        const fd = c.fd;
        c.fd = -1;
        if (c.phase != .closed) c.setClosureLocked(1006, "", false, .transport);
        c.lock.unlock();
        if (fd >= 0) {
            _ = linux.shutdown(fd, linux.SHUT.RDWR);
            _ = linux.close(fd);
        }
    }

    // ---- the opening handshake (blocking, bounded by `deadline_ns`, aborted by `release`)

    fn handshake(c: *Conn) !void {
        const uri = std.Uri.parse(c.url) catch return error.InvalidUrl;
        const secure = if (std.ascii.eqlIgnoreCase(uri.scheme, "wss")) true else if (std.ascii.eqlIgnoreCase(uri.scheme, "ws")) false else return error.UnsupportedUriScheme;
        var host_buf: [Io.net.HostName.max_len]u8 = undefined;
        const host = Io.net.HostName.fromUri(uri, &host_buf) catch return error.InvalidHostName;
        const port: u16 = uri.port orelse if (secure) 443 else 80;

        const io = c.w.net.io();
        const stream = try c.tcpConnect(io, host, port);
        c.lock.lock();
        c.fd = stream.socket.handle;
        const aborted = c.abort;
        c.lock.unlock();
        if (aborted) return error.Aborted;
        const one: c_int = 1;
        _ = linux.setsockopt(c.fd, linux.IPPROTO.TCP, linux.TCP.NODELAY, std.mem.asBytes(&one), @sizeOf(c_int));

        if (secure) {
            try c.w.net.ensureCa();
            const net = c.w.net;
            const t = try transport.StdTls.create(c.gpa, io, c.fd, host.bytes, .{ .bundle = .{
                .gpa = c.gpa,
                .io = io,
                .lock = &net.client.ca_bundle_lock,
                .bundle = &net.client.ca_bundle,
            } }, .{ .ctx = c, .wait = blockerWait });
            c.tr = t.transport();
        } else c.tr = (try transport.Plain.create(c.gpa, c.fd)).transport();

        // The upgrade request.
        var key_raw: [16]u8 = undefined;
        c.rng.fill(&key_raw);
        var key: [24]u8 = undefined;
        _ = std.base64.standard.Encoder.encode(&key, &key_raw);
        var req: std.ArrayList(u8) = .empty;
        defer req.deinit(c.gpa);
        const a = c.gpa;
        try req.appendSlice(a, "GET ");
        {
            var aw: Io.Writer.Allocating = .fromArrayList(a, &req);
            defer req = aw.toArrayList();
            const target = uri.fmt(.{ .path = true, .query = true });
            aw.writer.print("{f}", .{target}) catch return error.OutOfMemory;
        }
        if (req.items.len == 4) try req.append(a, '/');
        try req.appendSlice(a, " HTTP/1.1\r\nHost: ");
        try req.appendSlice(a, host.bytes);
        if (uri.port) |p| {
            var pb: [8]u8 = undefined;
            try req.appendSlice(a, std.fmt.bufPrint(&pb, ":{d}", .{p}) catch unreachable);
        }
        try req.appendSlice(a, "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: ");
        try req.appendSlice(a, &key);
        try req.appendSlice(a, "\r\n");
        if (c.protocols.len != 0) {
            try req.appendSlice(a, "Sec-WebSocket-Protocol: ");
            for (c.protocols, 0..) |p, i| {
                if (i != 0) try req.appendSlice(a, ", ");
                try req.appendSlice(a, p);
            }
            try req.appendSlice(a, "\r\n");
        }
        for (c.headers) |h| {
            try req.appendSlice(a, h.name);
            try req.appendSlice(a, ": ");
            try req.appendSlice(a, h.value);
            try req.appendSlice(a, "\r\n");
        }
        try req.appendSlice(a, "\r\n");
        var off: usize = 0;
        while (off < req.items.len) {
            const n = @min(req.items.len - off, max_record_plaintext);
            try c.tr.?.write(req.items[off..][0..n]);
            off += n;
            try c.sendAllBlocking();
        }

        // The response head.
        const head_end = while (true) {
            if (std.mem.indexOf(u8, c.inbuf.items, "\r\n\r\n")) |i| break i + 4;
            if (c.inbuf.items.len > 16 << 10) return error.HttpHeadersOversize;
            try c.readBlocking();
        };
        try c.checkResponse(c.inbuf.items[0..head_end], &key);
        c.in_off = head_end;
    }

    /// DNS and TCP on the `Io` pool (Zig 0.17's `Io.Threaded` has no connect timeout), so a
    /// deadline or a `release` can cancel it: `Future.cancel` interrupts the blocking call.
    fn tcpConnect(c: *Conn, io: Io, host: Io.net.HostName, port: u16) !Io.net.Stream {
        const Job = struct {
            fn run(h: Io.net.HostName, i: Io, p: u16, done: *std.atomic.Value(bool), efd: *const completion.EventFd) Io.net.HostName.ConnectError!Io.net.Stream {
                defer {
                    done.store(true, .release);
                    efd.signal();
                }
                return h.connect(i, p, .{ .mode = .stream });
            }
        };
        var done: std.atomic.Value(bool) = .init(false);
        var fut = try io.concurrent(Job.run, .{ host, io, port, &done, &c.efd });
        while (!done.load(.acquire)) {
            c.lock.lock();
            const aborted = c.abort;
            c.lock.unlock();
            const now = http.nowNs();
            if (aborted or now >= c.deadline_ns) {
                if (fut.cancel(io)) |s| s.close(io) else |_| {}
                return if (aborted) error.Aborted else error.Timeout;
            }
            var fds = [_]linux.pollfd{.{ .fd = c.efd.fd, .events = linux.POLL.IN, .revents = 0 }};
            _ = linux.poll(&fds, 1, @intCast(@min((c.deadline_ns - now) / std.time.ns_per_ms + 1, 60_000)));
            if (fds[0].revents != 0) c.efd.consume();
        }
        return fut.await(io);
    }

    fn checkResponse(c: *Conn, head: []const u8, key: *const [24]u8) !void {
        var lines = std.mem.splitSequence(u8, head, "\r\n");
        const status_line = lines.first();
        // "HTTP/1.1 101 Switching Protocols"
        if (status_line.len < 12 or !std.mem.startsWith(u8, status_line, "HTTP/1.")) return c.refuse(status_line, "not an HTTP response");
        const code = std.fmt.parseInt(u16, status_line[9..12], 10) catch return c.refuse(status_line, "bad status line");
        if (code != 101) return c.refuse(status_line, "");
        var upgrade = false;
        var connection = false;
        var accept_ok = false;
        var protocol: ?[]const u8 = null;
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse return c.refuse(status_line, "bad header line");
            const name = std.mem.trim(u8, line[0..colon], " \t");
            const value = std.mem.trim(u8, line[colon + 1 ..], " \t");
            if (std.ascii.eqlIgnoreCase(name, "upgrade")) {
                upgrade = std.ascii.eqlIgnoreCase(value, "websocket");
            } else if (std.ascii.eqlIgnoreCase(name, "connection")) {
                var toks = std.mem.tokenizeAny(u8, value, ", \t");
                while (toks.next()) |t| if (std.ascii.eqlIgnoreCase(t, "upgrade")) {
                    connection = true;
                };
            } else if (std.ascii.eqlIgnoreCase(name, "sec-websocket-accept")) {
                accept_ok = std.mem.eql(u8, value, &acceptKey(key));
            } else if (std.ascii.eqlIgnoreCase(name, "sec-websocket-protocol")) {
                protocol = value;
            } else if (std.ascii.eqlIgnoreCase(name, "sec-websocket-extensions")) {
                if (value.len != 0) return c.refuse(status_line, "the server chose an extension we did not offer");
            }
        }
        if (!upgrade) return c.refuse(status_line, "no Upgrade: websocket");
        if (!connection) return c.refuse(status_line, "no Connection: Upgrade");
        if (!accept_ok) return c.refuse(status_line, "bad Sec-WebSocket-Accept");
        if (protocol) |p| {
            for (c.protocols) |o| {
                if (std.mem.eql(u8, o, p)) break;
            } else return c.refuse(status_line, "the server chose a protocol we did not offer");
            const copy = try c.gpa.dupe(u8, p);
            c.lock.lock();
            c.protocol = copy;
            c.lock.unlock();
        }
    }

    /// Fail the handshake with `Refused`; the reason goes in `inbuf` (the completion text).
    fn refuse(c: *Conn, status_line: []const u8, why: []const u8) error{ Refused, OutOfMemory } {
        var msg: std.ArrayList(u8) = .empty;
        defer msg.deinit(c.gpa);
        const line = if (std.mem.startsWith(u8, status_line, "HTTP/1.1 ") or std.mem.startsWith(u8, status_line, "HTTP/1.0 ")) status_line[9..] else status_line;
        try msg.appendSlice(c.gpa, "HTTP ");
        try msg.appendSlice(c.gpa, line[0..@min(line.len, 200)]);
        if (why.len != 0) {
            try msg.appendSlice(c.gpa, ": ");
            try msg.appendSlice(c.gpa, why);
        }
        c.inbuf.clearRetainingCapacity();
        try c.inbuf.appendSlice(c.gpa, msg.items);
        return error.Refused;
    }

    fn blockerWait(ctx: *anyopaque, events: i16) anyerror!void {
        const c: *Conn = @ptrCast(@alignCast(ctx));
        return c.waitFd(events);
    }

    fn sendAllBlocking(c: *Conn) !void {
        const t = c.tr.?;
        while (true) {
            try t.send();
            if (!t.wantWrite()) return;
            try c.waitFd(linux.POLL.OUT);
        }
    }

    /// Wait (handshake only) for the socket, bounded by the deadline, aborted by `release`.
    fn waitFd(c: *Conn, events: i16) !void {
        while (true) {
            c.lock.lock();
            const aborted = c.abort;
            c.lock.unlock();
            if (aborted) return error.Aborted;
            const now = http.nowNs();
            if (now >= c.deadline_ns) return error.Timeout;
            const ms: i32 = @intCast(@min((c.deadline_ns - now) / std.time.ns_per_ms + 1, 60_000));
            var fds = [_]linux.pollfd{
                .{ .fd = c.fd, .events = events, .revents = 0 },
                .{ .fd = c.efd.fd, .events = linux.POLL.IN, .revents = 0 },
            };
            _ = linux.poll(&fds, 2, ms);
            if (fds[1].revents != 0) c.efd.consume();
            if (fds[0].revents != 0) return;
        }
    }

    /// Handshake: read more plaintext into `inbuf`, blocking.
    fn readBlocking(c: *Conn) !void {
        const t = c.tr.?;
        while (true) {
            switch (t.recv(&c.inbuf)) {
                .data => |n| if (n != 0) return else if (!t.pending()) try c.waitFd(linux.POLL.IN),
                .again => try c.waitFd(linux.POLL.IN),
                .eof => return error.ConnectionResetByPeer,
                .err => return error.ConnectionResetByPeer,
            }
        }
    }

    // ---- the loop

    fn run(c: *Conn) !void {
        const opts = c.w.opts;
        const tr = c.tr.?;
        while (true) {
            const now = http.nowNs();

            // Take what the UI thread asked for.
            c.lock.lock();
            const phase = c.phase;
            const full = c.fullLocked();
            const abort = c.abort;
            if (phase == .closing_us and c.close_deadline_ns == 0) c.close_deadline_ns = now + opts.close_timeout_ms * std.time.ns_per_ms;
            c.lock.unlock();
            if (abort) return;

            // Read: everything already buffered first (no POLLIN comes for it).
            const reading = !c.read_eof and phase != .peer_held and !(phase == .closed and c.close_sent);
            if (reading and !full) {
                if (tr.pending()) c.handleRecv(tr.decode(&c.inbuf));
                try c.parseFrames();
            }
            c.lock.lock();
            const full_now = c.fullLocked();
            c.paused = full_now;
            const phase_now = c.phase;
            c.lock.unlock();
            // Once it ended, the last frames get `close_timeout_ms` to leave.
            if (phase_now == .closed and c.close_deadline_ns == 0) c.close_deadline_ns = now + opts.close_timeout_ms * std.time.ns_per_ms;

            // Write: one chunk once the previous one has left.
            if (!tr.wantWrite()) try c.nextChunk();
            if (tr.wantWrite()) tr.send() catch {
                return c.endTransport("send failed");
            };

            // Done? (the closure is known and nothing is left to send)
            const idle_out = !tr.wantWrite() and c.cur.items.len == 0 and c.auto.items.len == 0 and c.outEmpty();
            if (phase_now == .closed and (idle_out or c.close_sent and c.read_eof)) return;
            if (phase_now == .closed and c.close_deadline_ns != 0 and now >= c.close_deadline_ns) return;

            // Timers.
            var deadline: u64 = std.math.maxInt(u64);
            if (phase_now == .open or phase_now == .closing_us) {
                if (c.ping_sent_ns == 0) {
                    const due = c.last_rx_ns + opts.keepalive_ms * std.time.ns_per_ms;
                    if (now >= due) {
                        try c.auto.append(c.gpa, .{ .opcode = op_ping, .payload = &.{} });
                        c.ping_sent_ns = now;
                        continue;
                    }
                    deadline = due;
                } else {
                    const due = c.ping_sent_ns + opts.pong_timeout_ms * std.time.ns_per_ms;
                    if (now >= due) return c.endTransport("no Pong");
                    deadline = due;
                }
            }
            if (c.close_deadline_ns != 0) {
                if (now >= c.close_deadline_ns) {
                    // Our Close was never answered (or the last frames never left).
                    c.lock.lock();
                    if (c.phase != .closed) c.setClosureLocked(c.our_code, c.our_reason.items, false, .us);
                    c.lock.unlock();
                    return;
                }
                deadline = @min(deadline, c.close_deadline_ns);
            }

            // More to do at once?
            if (!tr.wantWrite() and (c.cur.items.len != 0 or c.auto.items.len != 0 or !c.outEmpty())) continue;
            if (reading and !full_now and (tr.pending() or c.frameReady())) continue;

            var events: i16 = 0;
            if (reading and !full_now) events |= linux.POLL.IN;
            if (tr.wantWrite()) events |= linux.POLL.OUT;
            var fds = [_]linux.pollfd{
                .{ .fd = c.fd, .events = events, .revents = 0 },
                .{ .fd = c.efd.fd, .events = linux.POLL.IN, .revents = 0 },
            };
            const ms: i32 = if (deadline == std.math.maxInt(u64)) -1 else @intCast(@min((deadline -| now) / std.time.ns_per_ms + 1, 3_600_000));
            const rc = linux.poll(&fds, 2, ms);
            if (linux.errno(rc) != .SUCCESS) continue;
            if (fds[1].revents != 0) c.efd.consume();
            if (fds[0].revents & (linux.POLL.ERR | linux.POLL.NVAL) != 0) return c.endTransport("socket error");
            if (fds[0].revents & (linux.POLL.IN | linux.POLL.HUP) != 0 and reading) {
                c.handleRecv(tr.recv(&c.inbuf));
                try c.parseFrames();
            }
        }
    }

    fn dropPending(c: *Conn) void {
        for (c.auto.items) |f| c.gpa.free(f.payload);
        c.auto.clearRetainingCapacity();
        c.lock.lock();
        defer c.lock.unlock();
        for (c.prio.items) |f| c.gpa.free(f.payload);
        c.prio.clearRetainingCapacity();
        for (c.out.items[c.out_head..]) |f| c.gpa.free(f.payload);
        c.out.clearRetainingCapacity();
        c.out_head = 0;
        c.buffered = 0;
    }

    fn outEmpty(c: *Conn) bool {
        c.lock.lock();
        defer c.lock.unlock();
        return c.prio.items.len == 0 and c.out_head == c.out.items.len;
    }

    fn endTransport(c: *Conn, why: []const u8) void {
        c.lock.lock();
        defer c.lock.unlock();
        switch (c.phase) {
            // The peer's Close came first: that is how it ended (the echo cannot go out now).
            .peer_held => c.setClosureLocked(c.held_code, c.closure_reason.items, true, .peer),
            .closed => {},
            else => c.setClosureLocked(1006, why, false, .transport),
        }
    }

    /// A whole frame waits in `inbuf` (left there when the inbox was full).
    fn frameReady(c: *Conn) bool {
        return parseFrame(c.inbuf.items[c.in_off..], c.max_message, c.assembly.items.len) != .incomplete;
    }

    fn handleRecv(c: *Conn, r: transport.RecvResult) void {
        switch (r) {
            .data => |n| if (n != 0) {
                c.last_rx_ns = http.nowNs();
            },
            .again => {},
            .eof => {
                c.read_eof = true;
                // Frames before the end still count; then the end (if no Close came).
                c.parseFrames() catch {};
                c.endTransport("");
            },
            .err => |why| {
                c.read_eof = true;
                c.endTransport(why);
            },
        }
    }

    // ---- frames out

    /// Put the next chunk (at most one TLS record) of the current frame on the wire, taking
    /// the next frame when the current one is done: our automatic frames first, then the app's
    /// Pings and Pongs, then data and Close in order.
    fn nextChunk(c: *Conn) !void {
        if (c.cur_off == c.cur.items.len) {
            c.cur.clearRetainingCapacity();
            c.cur_off = 0;
            if (c.close_sent) return c.dropPending(); // nothing after our Close
            const f: OutFrame = if (c.auto.items.len != 0) c.auto.orderedRemove(0) else blk: {
                c.lock.lock();
                defer c.lock.unlock();
                if (c.prio.items.len != 0) break :blk c.prio.orderedRemove(0);
                if (c.out_head < c.out.items.len) {
                    const f = c.out.items[c.out_head];
                    c.out_head += 1;
                    if (c.out_head == c.out.items.len) {
                        c.out.clearRetainingCapacity();
                        c.out_head = 0;
                    }
                    break :blk f;
                }
                return;
            };
            defer if (f.payload.len != 0) c.gpa.free(f.payload);
            try encodeFrame(c.gpa, &c.cur, f.opcode, f.payload, &c.rng);
            c.cur_data_len = if (f.data) f.payload.len else 0;
            if (f.opcode == op_close) c.close_sent = true;
        }
        const n = @min(c.cur.items.len - c.cur_off, max_record_plaintext);
        try c.tr.?.write(c.cur.items[c.cur_off..][0..n]);
        c.cur_off += n;
        if (c.cur_off == c.cur.items.len and c.cur_data_len != 0) {
            c.lock.lock();
            c.buffered -= c.cur_data_len;
            c.lock.unlock();
            c.cur_data_len = 0;
        }
    }

    // ---- frames in

    fn parseFrames(c: *Conn) !void {
        while (true) {
            c.lock.lock();
            const stop = c.fullLocked() or c.phase == .peer_held or (c.phase == .closed and c.close_sent);
            c.lock.unlock();
            if (stop) break;
            const buf = c.inbuf.items[c.in_off..];
            const fr = switch (parseFrame(buf, c.max_message, c.assembly.items.len)) {
                .incomplete => break,
                .fail => |f| return c.failProtocol(f.code, f.why),
                .frame => |fr| fr,
            };
            c.in_off += fr.total;
            try c.handleFrame(fr);
        }
        // Compact.
        if (c.in_off == c.inbuf.items.len) {
            c.inbuf.clearRetainingCapacity();
            c.in_off = 0;
        } else if (c.in_off > 64 << 10 and c.in_off * 2 > c.inbuf.items.len) {
            const rest = c.inbuf.items.len - c.in_off;
            std.mem.copyForwards(u8, c.inbuf.items[0..rest], c.inbuf.items[c.in_off..]);
            c.inbuf.items.len = rest;
            c.in_off = 0;
        }
    }

    fn handleFrame(c: *Conn, fr: Frame) !void {
        switch (fr.opcode) {
            op_text, op_binary => {
                if (c.assembling != null) return c.failProtocol(1002, "a new message inside a fragmented one");
                const kind: Kind = if (fr.opcode == op_text) .text else .binary;
                if (fr.fin) return c.deliver(kind, fr.payload);
                c.assembling = kind;
                try c.assembly.appendSlice(c.gpa, fr.payload);
            },
            op_cont => {
                const kind = c.assembling orelse return c.failProtocol(1002, "a continuation with no message");
                try c.assembly.appendSlice(c.gpa, fr.payload);
                if (fr.fin) {
                    c.assembling = null;
                    defer c.assembly.clearRetainingCapacity();
                    return c.deliver(kind, c.assembly.items);
                }
            },
            op_ping => try c.auto.append(c.gpa, .{ .opcode = op_pong, .payload = try c.gpa.dupe(u8, fr.payload) }),
            op_pong => c.ping_sent_ns = 0,
            op_close => {
                var code: u16 = 1005;
                var reason: []const u8 = "";
                if (fr.payload.len == 1) return c.failProtocol(1002, "a Close payload of 1 byte");
                if (fr.payload.len >= 2) {
                    code = std.mem.readInt(u16, fr.payload[0..2], .big);
                    reason = fr.payload[2..];
                    if (!isSendableCode(code)) return c.failProtocol(1002, "an invalid close code");
                    if (!std.unicode.utf8ValidateSlice(reason)) return c.failProtocol(1007, "a close reason that is not UTF-8");
                }
                c.lock.lock();
                defer c.lock.unlock();
                switch (c.phase) {
                    .closing_us => c.setClosureLocked(c.our_code, c.our_reason.items, true, .us),
                    .open => {
                        c.held_code = code;
                        c.closure_reason.clearRetainingCapacity();
                        try c.closure_reason.appendSlice(c.gpa, reason);
                        c.phase = .peer_held;
                        // Nothing waits in the inbox: echo at once.
                        if (c.in_head == c.inbox.items.len) c.echoHeldLocked() else c.wakeWaiterLocked();
                    },
                    else => {},
                }
            },
            else => return c.failProtocol(1002, "an unknown opcode"),
        }
    }

    fn deliver(c: *Conn, kind: Kind, payload: []const u8) !void {
        if (kind == .text and !std.unicode.utf8ValidateSlice(payload)) return c.failProtocol(1007, "a text message that is not UTF-8");
        const data: []u8 = if (payload.len == 0) &.{} else try c.gpa.dupe(u8, payload);
        c.lock.lock();
        defer c.lock.unlock();
        c.inbox.append(c.gpa, .{ .kind = kind, .data = data }) catch |e| {
            if (data.len != 0) c.gpa.free(data);
            return e;
        };
        c.in_bytes += data.len;
        c.wakeWaiterLocked();
    }

    /// Fail the connection: Close with `code` goes out ahead of any queued data, then the
    /// socket closes. The app sees `closed` with `by = us`, `clean = false`.
    fn failProtocol(c: *Conn, code: u16, why: []const u8) !void {
        c.lock.lock();
        defer c.lock.unlock();
        if (c.phase == .closed) return;
        for (c.out.items[c.out_head..]) |f| c.gpa.free(f.payload);
        c.out.clearRetainingCapacity();
        c.out_head = 0;
        c.buffered = 0;
        if (!c.close_sent) {
            const p = try c.gpa.alloc(u8, 2);
            std.mem.writeInt(u16, p[0..2], code, .big);
            try c.out.append(c.gpa, .{ .opcode = op_close, .payload = p });
        }
        c.setClosureLocked(code, why, false, .us);
        c.close_deadline_ns = http.nowNs() + c.w.opts.close_timeout_ms * std.time.ns_per_ms;
    }
};

// ==================================================================== framing (pure)

const Frame = struct {
    fin: bool,
    opcode: u4,
    payload: []u8,
    /// Header plus payload bytes.
    total: usize,
};

const ParseResult = union(enum) {
    incomplete,
    frame: Frame,
    fail: struct { code: u16, why: []const u8 },
};

/// Parse one server frame (unmasked) from the front of `buf`. `assembled` is the size of the
/// message being assembled from fragments (for the `max_message` check).
fn parseFrame(buf: []u8, max_message: u64, assembled: usize) ParseResult {
    if (buf.len < 2) return .incomplete;
    const b0 = buf[0];
    const b1 = buf[1];
    const fin = b0 & 0x80 != 0;
    if (b0 & 0x70 != 0) return .{ .fail = .{ .code = 1002, .why = "reserved bits set" } };
    const opcode: u4 = @truncate(b0);
    if (b1 & 0x80 != 0) return .{ .fail = .{ .code = 1002, .why = "a masked frame from the server" } };
    var len: u64 = b1 & 0x7f;
    var head: usize = 2;
    if (len == 126) {
        if (buf.len < 4) return .incomplete;
        len = std.mem.readInt(u16, buf[2..4], .big);
        head = 4;
    } else if (len == 127) {
        if (buf.len < 10) return .incomplete;
        len = std.mem.readInt(u64, buf[2..10], .big);
        if (len >> 63 != 0) return .{ .fail = .{ .code = 1002, .why = "a 64-bit length with the top bit set" } };
        head = 10;
    }
    const control = opcode >= 8;
    if (control) {
        if (opcode > op_pong) return .{ .fail = .{ .code = 1002, .why = "an unknown opcode" } };
        if (!fin) return .{ .fail = .{ .code = 1002, .why = "a fragmented control frame" } };
        if (len > 125) return .{ .fail = .{ .code = 1002, .why = "a control frame over 125 bytes" } };
    } else {
        if (opcode > op_binary) return .{ .fail = .{ .code = 1002, .why = "an unknown opcode" } };
        if (assembled + len > max_message) return .{ .fail = .{ .code = 1009, .why = "a message over max_message" } };
    }
    if (buf.len - head < len) return .incomplete;
    const n: usize = @intCast(len);
    return .{ .frame = .{ .fin = fin, .opcode = opcode, .payload = buf[head..][0..n], .total = head + n } };
}

/// Encode one masked client frame (FIN set) into `out` (cleared first).
fn encodeFrame(gpa: std.mem.Allocator, out: *std.ArrayList(u8), opcode: u4, payload: []const u8, rng: *std.Random.DefaultCsprng) !void {
    out.clearRetainingCapacity();
    try out.ensureTotalCapacity(gpa, payload.len + 14);
    out.appendAssumeCapacity(0x80 | @as(u8, opcode));
    if (payload.len < 126) {
        out.appendAssumeCapacity(0x80 | @as(u8, @intCast(payload.len)));
    } else if (payload.len < 1 << 16) {
        out.appendAssumeCapacity(0x80 | 126);
        out.appendSliceAssumeCapacity(&std.mem.toBytes(std.mem.nativeToBig(u16, @intCast(payload.len))));
    } else {
        out.appendAssumeCapacity(0x80 | 127);
        out.appendSliceAssumeCapacity(&std.mem.toBytes(std.mem.nativeToBig(u64, payload.len)));
    }
    var mask: [4]u8 = undefined;
    rng.fill(&mask);
    out.appendSliceAssumeCapacity(&mask);
    const start = out.items.len;
    out.appendSliceAssumeCapacity(payload);
    for (out.items[start..], 0..) |*b, i| b.* ^= mask[i & 3];
}

/// `Sec-WebSocket-Accept` for `key`.
fn acceptKey(key: *const [24]u8) [28]u8 {
    var h = std.crypto.hash.Sha1.init(.{});
    h.update(key);
    h.update("258EAFA5-E914-47DA-95CA-C5AB0DC85B11");
    var digest: [20]u8 = undefined;
    h.final(&digest);
    var out: [28]u8 = undefined;
    _ = std.base64.standard.Encoder.encode(&out, &digest);
    return out;
}

test "accept key (RFC 6455 1.3)" {
    try std.testing.expectEqualStrings("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", &acceptKey("dGhlIHNhbXBsZSBub25jZQ=="));
}

test "frame encode and parse" {
    const gpa = std.testing.allocator;
    var rng: std.Random.DefaultCsprng = .init(@splat(1));
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    for ([_]usize{ 0, 5, 125, 126, 65535, 65536, 70_000 }) |n| {
        const payload = try gpa.alloc(u8, n);
        defer gpa.free(payload);
        for (payload, 0..) |*b, i| b.* = @truncate(i * 7);
        try encodeFrame(gpa, &out, op_binary, payload, &rng);
        // Unmask, as a server would, then parse as a server frame (mask bit cleared).
        const hl: usize = if (n < 126) 2 else if (n < 65536) 4 else 10;
        const mask = out.items[hl..][0..4].*;
        var srv: std.ArrayList(u8) = .empty;
        defer srv.deinit(gpa);
        try srv.appendSlice(gpa, out.items[0..hl]);
        srv.items[1] &= 0x7f;
        for (out.items[hl + 4 ..], 0..) |b, i| try srv.append(gpa, b ^ mask[i & 3]);
        switch (parseFrame(srv.items, 1 << 20, 0)) {
            .frame => |f| {
                try std.testing.expect(f.fin);
                try std.testing.expectEqual(op_binary, f.opcode);
                try std.testing.expectEqualSlices(u8, payload, f.payload);
                try std.testing.expectEqual(srv.items.len, f.total);
            },
            else => return error.TestUnexpectedResult,
        }
        if (srv.items.len > 1) try std.testing.expect(parseFrame(srv.items[0 .. srv.items.len - 1], 1 << 20, 0) == .incomplete);
    }
    var bad = [_]u8{ 0x89, 126, 0, 200 }; // ping over 125
    try std.testing.expect(parseFrame(&bad, 1 << 20, 0) == .fail);
    var big = [_]u8{ 0x82, 126, 0x10, 0 }; // 4096 bytes over a limit of 100
    try std.testing.expectEqual(@as(u16, 1009), parseFrame(&big, 100, 0).fail.code);
    var masked = [_]u8{ 0x81, 0x80, 0, 0, 0, 0 };
    try std.testing.expect(parseFrame(&masked, 100, 0) == .fail);
}

test "close codes" {
    try std.testing.expect(isSendableCode(1000) and isSendableCode(4999) and isSendableCode(1011));
    try std.testing.expect(!isSendableCode(1005) and !isSendableCode(1006) and !isSendableCode(1015) and !isSendableCode(999) and !isSendableCode(2000));
}

test {
    std.testing.refAllDecls(Ws);
}
