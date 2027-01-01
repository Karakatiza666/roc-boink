//! hostlib/net/tcp: TCP and TLS connections for the native hosts (design 0010, mac-services
//! 3.10). The engines answer the `Io` kinds 210 to 213 with it.
//!
//! - **A thread per connection.** `Service.connect` starts it. The thread resolves the name,
//!   connects, does the TLS handshake and then owns the socket: it reads, writes and answers.
//!   The UI thread only queues requests and never waits: each answer is a completion on the
//!   host's `completion.Queue`, for the request's waiter (the task and its wait).
//! - **Backpressure.** The thread reads ahead until it holds `Options.buffer_bytes`, then it
//!   stops reading, so the system's buffers fill and the peer pauses. A `write` is taken (and
//!   answered) when fewer than `buffer_bytes` wait for the socket; before that it waits, with
//!   the writes before it, in order.
//! - **TLS.** std's `tls.Client` does the handshake and checks the certificate chain and the
//!   host name against the system roots; `transport.zig` then carries the records. A TLS
//!   connection that ends without `close_notify` may be cut short, so it is an error, not
//!   an end.
//! - **Close.** `close` sends the writes already taken (at most `Options.close_timeout_ms`),
//!   then closes. Reads and writes that still wait answer 4.
//!
//! Answers (status, `num`, `text`, `body`):
//!
//! | Request | Done (200) |
//! |---|---|
//! | `connect` | `num` the connection id (the same id `connect` returned) |
//! | `read` | `body` the next bytes (every byte read so far, never empty) |
//! | `readLine` | `body` the next line without its `\n` or `\r\n` (at the end of the stream, the rest) |
//! | `write`, `close` | nothing |
//!
//! Other answers: 2 canceled; 4 no such connection; 7 the peer ended the stream (the reads);
//! 6 an error, `text` = class, a tab, the reason. The classes are `refused` (no connection:
//! the name, the network or the peer), `timeout` (connect and handshake took too long),
//! `tls` (the certificate, the handshake or a bad record), `closed` (the connection broke)
//! and `failed` (the host could not start it, or a line is longer than the read buffer: the
//! bytes stay for `read`).
//!
//! Every `Service` function runs on the UI thread. A connection stays until `close`, also
//! after it ended or broke: the engine closes it at the end of its scope, and also when it
//! drops the answer of a `connect` (the task was canceled after the connection opened).
const std = @import("std");
const Io = std.Io;
const hostio = @import("hostio");
const transport = @import("transport.zig");
const os = hostio.os;
const sys = os.sys;
pub const completion = hostio.completion;
pub const Waiter = completion.Waiter;

pub const status = struct {
    pub const ok: u16 = 200;
    pub const canceled: u16 = 2;
    pub const gone: u16 = 4;
    pub const failed: u16 = 6;
    pub const eof: u16 = 7;
};

pub const Options = struct {
    /// Bytes read ahead, and bytes of writes that wait for the socket, per connection.
    buffer_bytes: usize = 1 << 20,
    /// The limit of `connect` when the request names none.
    connect_timeout_ms: u64 = 30_000,
    close_timeout_ms: u64 = 5_000,
    /// A PEM file of the trusted roots, in place of the system's (tests). Must live as long
    /// as the service.
    ca_file: ?[]const u8 = null,
};

pub const Target = struct {
    host: []const u8,
    port: u16,
    tls: bool = false,
    timeout_ms: ?u64 = null,
};

const CONN_STACK = 2 << 20;
/// The most bytes of a write handed to the transport at once.
const SEND_CHUNK = 64 << 10;

pub const Service = struct {
    gpa: std.mem.Allocator,
    queue: *completion.Queue,
    options: Options,
    /// Runs DNS and connects, which can be canceled only as `Io` tasks.
    threaded: *Io.Threaded,
    conns: std.ArrayList(*Conn) = .empty,
    next_conn: u64 = 1,
    /// The trusted roots, loaded by the first TLS connection and read-only after that.
    roots_load: completion.Lock = .{},
    roots_loaded: bool = false,
    roots: std.crypto.Certificate.Bundle = .empty,
    roots_lock: Io.RwLock = .init,

    /// `gpa` must be thread-safe.
    pub fn init(gpa: std.mem.Allocator, queue: *completion.Queue, options: Options) error{OutOfMemory}!Service {
        const threaded = try gpa.create(Io.Threaded);
        threaded.* = Io.Threaded.init(gpa, .{});
        return .{ .gpa = gpa, .queue = queue, .options = options, .threaded = threaded };
    }

    /// Cancel every waiting request, drop unsent writes, close each connection and join its
    /// thread.
    pub fn deinit(s: *Service) void {
        for (s.conns.items) |conn| {
            conn.lock.lock();
            conn.abort = true;
            conn.shutting_down = true;
            conn.lock.unlock();
            conn.efd.signal();
        }
        for (s.conns.items) |conn| s.freeConn(conn);
        s.conns.deinit(s.gpa);
        s.roots.deinit(s.gpa);
        s.threaded.deinit();
        s.gpa.destroy(s.threaded);
    }

    /// Open a connection to `target` (kind 210). Its id, which the answer repeats; 0 if its
    /// thread could not start (answered).
    pub fn connect(s: *Service, waiter: Waiter, target: Target) u64 {
        s.reap();
        const id = s.next_conn;
        s.startConn(id, waiter, target) catch |e| {
            s.answerFailure(waiter, "failed", @errorName(e));
            return 0;
        };
        s.next_conn += 1;
        return id;
    }

    /// Answer the next bytes of connection `id` (kind 211). Reads are answered in order.
    pub fn read(s: *Service, waiter: Waiter, id: u64) void {
        s.queueRead(id, .{ .waiter = waiter, .line = false });
    }

    /// Answer the next line of connection `id` (kind 211), in order with the other reads.
    pub fn readLine(s: *Service, waiter: Waiter, id: u64) void {
        s.queueRead(id, .{ .waiter = waiter, .line = true });
    }

    fn queueRead(s: *Service, id: u64, request: Read) void {
        const waiter = request.waiter;
        const conn = s.find(id) orelse return s.answerStatus(waiter, status.gone);
        {
            conn.lock.lock();
            defer conn.lock.unlock();
            if (conn.closing) return s.answerStatus(waiter, status.gone);
            conn.reads.append(s.gpa, request) catch return s.answerFailure(waiter, "failed", "OutOfMemory");
        }
        conn.efd.signal();
    }

    /// Queue `bytes` for connection `id` (kind 212). Answered when they are taken.
    pub fn write(s: *Service, waiter: Waiter, id: u64, bytes: []const u8) void {
        const conn = s.find(id) orelse return s.answerStatus(waiter, status.gone);
        const owned = s.gpa.dupe(u8, bytes) catch return s.answerFailure(waiter, "failed", "OutOfMemory");
        {
            conn.lock.lock();
            defer conn.lock.unlock();
            if (conn.closing) {
                s.gpa.free(owned);
                return s.answerStatus(waiter, status.gone);
            }
            conn.writes.append(s.gpa, .{ .waiter = waiter, .bytes = owned }) catch {
                s.gpa.free(owned);
                return s.answerFailure(waiter, "failed", "OutOfMemory");
            };
        }
        conn.efd.signal();
    }

    /// Close connection `id` (kind 213). The answer goes to `waiter` if there is one.
    pub fn close(s: *Service, waiter: ?Waiter, id: u64) void {
        s.reap();
        const conn = s.find(id) orelse {
            if (waiter) |w| s.answerStatus(w, status.gone);
            return;
        };
        {
            conn.lock.lock();
            defer conn.lock.unlock();
            if (conn.closing) {
                if (waiter) |w| s.answerStatus(w, status.gone);
                return;
            }
            conn.closing = true;
            conn.close_waiter = waiter;
        }
        conn.efd.signal();
    }

    /// Cancel the request of connection `id` that `waiter` waits for: it answers 2. A
    /// canceled write sends nothing; a canceled connect leaves no connection. A request
    /// that was already answered is ignored.
    pub fn cancel(s: *Service, id: u64, waiter: Waiter) void {
        const conn = s.find(id) orelse return;
        s.cancelMatching(conn, .{ .waiter = waiter });
    }

    /// The task `owner` ended (or was canceled): cancel its requests on every connection.
    pub fn release(s: *Service, owner: u64) void {
        for (s.conns.items) |conn| s.cancelMatching(conn, .{ .task = owner });
    }

    const Match = union(enum) {
        waiter: Waiter,
        task: u64,

        fn matches(m: Match, w: Waiter) bool {
            return switch (m) {
                .waiter => |x| x.task == w.task and x.seq == w.seq,
                .task => |task| task == w.task,
            };
        }
    };

    fn cancelMatching(s: *Service, conn: *Conn, match: Match) void {
        {
            conn.lock.lock();
            defer conn.lock.unlock();
            // The connection thread answers a canceled connect.
            if (conn.connecting and match.matches(conn.connect_waiter)) conn.abort = true;
            var n: usize = 0;
            while (n < conn.reads.items.len) {
                if (!match.matches(conn.reads.items[n].waiter)) {
                    n += 1;
                    continue;
                }
                s.answerStatus(conn.reads.orderedRemove(n).waiter, status.canceled);
            }
            n = 0;
            while (n < conn.writes.items.len) {
                if (!match.matches(conn.writes.items[n].waiter)) {
                    n += 1;
                    continue;
                }
                const held = conn.writes.orderedRemove(n);
                s.gpa.free(held.bytes);
                s.answerStatus(held.waiter, status.canceled);
            }
        }
        // A canceled write at the head may let the next one in.
        conn.efd.signal();
    }

    fn answerStatus(s: *Service, waiter: Waiter, st: u16) void {
        s.queue.postOrStatus(waiter, st, 0, "", "");
    }

    fn answerFailure(s: *Service, waiter: Waiter, class: []const u8, reason: []const u8) void {
        var buf: [256]u8 = undefined;
        const text = std.fmt.bufPrint(&buf, "{s}\t{s}", .{ class, reason }) catch class;
        s.queue.postOrStatus(waiter, status.failed, 0, text, "");
    }

    fn find(s: *Service, id: u64) ?*Conn {
        for (s.conns.items) |conn| if (conn.id == id and !conn.exited.load(.acquire)) return conn;
        return null;
    }

    fn startConn(s: *Service, id: u64, waiter: Waiter, target: Target) !void {
        try s.conns.ensureUnusedCapacity(s.gpa, 1);
        const conn = try s.gpa.create(Conn);
        errdefer s.gpa.destroy(conn);
        const host = try s.gpa.dupe(u8, target.host);
        errdefer s.gpa.free(host);
        var efd = try completion.EventFd.init();
        errdefer efd.deinit();
        const timeout_ms = target.timeout_ms orelse s.options.connect_timeout_ms;
        conn.* = .{
            .service = s,
            .id = id,
            .host = host,
            .port = target.port,
            .use_tls = target.tls,
            .deadline_ns = os.monoNs() +| timeout_ms *| std.time.ns_per_ms,
            .efd = efd,
            .connect_waiter = waiter,
        };
        conn.thread = try std.Thread.spawn(.{ .stack_size = CONN_STACK }, Conn.main, .{conn});
        s.conns.appendAssumeCapacity(conn);
    }

    /// Join the thread of `conn` and free it.
    fn freeConn(s: *Service, conn: *Conn) void {
        conn.thread.join();
        conn.efd.deinit();
        conn.reads.deinit(s.gpa);
        conn.writes.deinit(s.gpa);
        s.gpa.free(conn.host);
        s.gpa.destroy(conn);
    }

    /// Free the connections whose threads have ended (closed, or the connect failed).
    fn reap(s: *Service) void {
        var n: usize = 0;
        while (n < s.conns.items.len) {
            const conn = s.conns.items[n];
            if (conn.exited.load(.acquire)) {
                _ = s.conns.swapRemove(n);
                s.freeConn(conn);
            } else n += 1;
        }
    }

    fn loadRoots(s: *Service, io: Io) !void {
        s.roots_load.lock();
        defer s.roots_load.unlock();
        if (s.roots_loaded) return;
        const now = Io.Clock.real.now(io);
        if (s.options.ca_file) |path| {
            try s.roots.addCertsFromFilePathAbsolute(s.gpa, io, now, path);
        } else {
            try s.roots.rescan(s.gpa, io, now);
        }
        s.roots_loaded = true;
    }
};

/// A read that waits for bytes, or for a whole line.
const Read = struct { waiter: Waiter, line: bool };

/// Consumed bytes at the front of `inbound` that are dropped in one move.
const COMPACT_BYTES = 64 << 10;

/// A write that the connection has not taken yet.
const Held = struct {
    waiter: Waiter,
    /// Owned (the service's allocator).
    bytes: []u8,
};

/// Why no more bytes come from the peer.
const End = union(enum) {
    eof,
    broken: struct { class: []const u8, reason: []const u8 },
};

const OpenError = error{ Aborted, Timeout, Refused, Tls };

const Conn = struct {
    service: *Service,
    id: u64,
    thread: std.Thread = undefined,
    /// Owned.
    host: []u8,
    port: u16,
    use_tls: bool,
    /// When the connect and the handshake give up (`os.monoNs`).
    deadline_ns: u64,
    /// Wakes the connection thread: the UI thread signals it after each change below.
    efd: completion.EventFd,

    // Shared with the UI thread, under `lock`.
    lock: completion.Lock = .{},
    connect_waiter: Waiter,
    connecting: bool = true,
    /// Give up the connect, or drop the connection without sending what is left.
    abort: bool = false,
    /// `deinit`: what still waits answers 2.
    shutting_down: bool = false,
    closing: bool = false,
    close_waiter: ?Waiter = null,
    reads: std.ArrayList(Read) = .empty,
    writes: std.ArrayList(Held) = .empty,
    exited: std.atomic.Value(bool) = .init(false),

    // The connection thread's own.
    fd: i32 = -1,
    stream: ?transport.Transport = null,
    /// The TLS layer under `stream`.
    records: ?*transport.RecordsTls = null,
    /// Why the connect failed (an error name).
    open_failure: []const u8 = "",
    inbound: std.ArrayList(u8) = .empty,
    /// Bytes at the front of `inbound` that a line read has answered.
    consumed: usize = 0,
    end: ?End = null,
    /// Writes taken and not sent yet, oldest first; each owned.
    outq: std.ArrayList([]u8) = .empty,
    /// Bytes of `outq[0]` that the stream has.
    out_off: usize = 0,
    /// Bytes taken and not yet on the socket: `outq` and `in_flight`.
    queued: usize = 0,
    /// Bytes that the stream has and the socket has not taken.
    in_flight: usize = 0,
    write_broken: bool = false,
    close_deadline_ns: ?u64 = null,

    fn gpa(c: *Conn) std.mem.Allocator {
        return c.service.gpa;
    }

    fn main(c: *Conn) void {
        defer c.exited.store(true, .release);
        defer c.finish();
        const opened = c.open();
        c.lock.lock();
        defer c.lock.unlock();
        c.connecting = false;
        const s = c.service;
        const canceled = c.abort or c.closing;
        if (opened) |_| {
            if (!canceled) {
                s.queue.postOrStatus(c.connect_waiter, status.ok, c.id, "", "");
                c.lock.unlock();
                c.run();
                c.lock.lock();
                return;
            }
        } else |err| if (!canceled) {
            const class = switch (err) {
                error.Refused, error.Aborted => "refused",
                error.Timeout => "timeout",
                error.Tls => "tls",
            };
            s.answerFailure(c.connect_waiter, class, c.open_failure);
            return;
        }
        s.answerStatus(c.connect_waiter, status.canceled);
    }

    /// Close the socket and answer everything that still waits.
    fn finish(c: *Conn) void {
        if (c.stream) |t| t.deinit();
        if (c.fd >= 0) {
            _ = sys.shutdown(c.fd, sys.SHUT.RDWR);
            _ = sys.close(c.fd);
        }
        for (c.outq.items) |bytes| c.gpa().free(bytes);
        c.outq.deinit(c.gpa());
        c.inbound.deinit(c.gpa());

        const s = c.service;
        c.lock.lock();
        defer c.lock.unlock();
        const left: u16 = if (c.shutting_down) status.canceled else status.gone;
        c.closing = true;
        for (c.reads.items) |read| s.answerStatus(read.waiter, left);
        c.reads.clearRetainingCapacity();
        for (c.writes.items) |held| {
            s.answerStatus(held.waiter, left);
            c.gpa().free(held.bytes);
        }
        c.writes.clearRetainingCapacity();
        if (c.close_waiter) |w| s.answerStatus(w, status.ok);
    }

    // ---- connect

    fn open(c: *Conn) OpenError!void {
        const io = c.service.threaded.io();
        const stream = try c.tcpConnect(io);
        c.fd = if (os.is_windows) os.winsys.socketFd(stream.socket.handle) else stream.socket.handle;
        const one: c_int = 1;
        _ = sys.setsockopt(c.fd, sys.IPPROTO.TCP, sys.TCP.NODELAY, std.mem.asBytes(&one), @sizeOf(c_int));
        if (!c.use_tls) {
            const plain = transport.Plain.create(c.gpa(), c.fd) catch |e| return c.openFailed(error.Refused, e);
            c.stream = plain.transport();
            return;
        }
        c.service.loadRoots(io) catch |e| return c.openFailed(error.Tls, e);
        const records = transport.RecordsTls.create(c.gpa(), io, c.fd, c.host, .{ .bundle = .{
            .gpa = c.gpa(),
            .io = io,
            .lock = &c.service.roots_lock,
            .bundle = &c.service.roots,
        } }, .{ .ctx = c, .wait = waitSocket }) catch |e| switch (e) {
            error.Aborted => return error.Aborted,
            error.Timeout => return c.openFailed(error.Timeout, e),
            else => return c.openFailed(error.Tls, e),
        };
        c.records = records;
        c.stream = records.transport();
    }

    fn openFailed(c: *Conn, kind: OpenError, cause: anyerror) OpenError {
        c.open_failure = @errorName(cause);
        return kind;
    }

    /// Fails when the connect was canceled or ran out of time; else the time left, in ms.
    fn connectTimeLeft(c: *Conn) error{ Aborted, Timeout }!i32 {
        c.lock.lock();
        const stop = c.abort or c.closing;
        c.lock.unlock();
        if (stop) return error.Aborted;
        const now = os.monoNs();
        if (now >= c.deadline_ns) return error.Timeout;
        return @intCast(@min((c.deadline_ns - now) / std.time.ns_per_ms + 1, 60_000));
    }

    /// DNS and TCP as an `Io` task, so that a cancel or the deadline can interrupt them.
    fn tcpConnect(c: *Conn, io: Io) OpenError!Io.net.Stream {
        const Job = struct {
            fn run(
                conn: *Conn,
                job_io: Io,
                done: *std.atomic.Value(bool),
            ) (Io.net.HostName.ValidateError || Io.net.HostName.ConnectError)!Io.net.Stream {
                defer {
                    done.store(true, .release);
                    conn.efd.signal();
                }
                if (Io.net.IpAddress.parse(conn.host, conn.port)) |address| {
                    return address.connect(job_io, .{ .mode = .stream });
                } else |_| {}
                const name = try Io.net.HostName.init(conn.host);
                return name.connect(job_io, conn.port, .{ .mode = .stream });
            }
        };
        var done: std.atomic.Value(bool) = .init(false);
        var job = io.concurrent(Job.run, .{ c, io, &done }) catch |e| return c.openFailed(error.Refused, e);
        while (!done.load(.acquire)) {
            const left_ms = c.connectTimeLeft() catch |why| {
                if (job.cancel(io)) |s| s.close(io) else |_| {}
                return c.openFailed(why, why);
            };
            _ = c.efd.wait(left_ms);
        }
        return job.await(io) catch |e| c.openFailed(error.Refused, e);
    }

    /// The `transport.Blocker` of the handshake.
    fn waitSocket(ctx: *anyopaque, events: i16) anyerror!void {
        const c: *Conn = @ptrCast(@alignCast(ctx));
        while (true) {
            const left_ms = try c.connectTimeLeft();
            var fds = [_]sys.pollfd{
                .{ .fd = c.fd, .events = events, .revents = 0 },
                .{ .fd = c.efd.fd, .events = sys.POLL.IN, .revents = 0 },
            };
            _ = sys.poll(&fds, fds.len, left_ms);
            if (fds[1].revents != 0) c.efd.consume();
            if (fds[0].revents != 0) return;
        }
    }

    // ---- the open connection

    fn run(c: *Conn) void {
        while (true) {
            c.flush();
            const step = c.serve();
            if (step.stop) return;
            if (step.took_write) continue;
            c.waitAndReceive(step);
        }
    }

    const Step = struct {
        stop: bool = false,
        /// A write was taken: send it before waiting.
        took_write: bool = false,
        closing: bool = false,
    };

    /// Answer the requests that can be answered now.
    fn serve(c: *Conn) Step {
        const s = c.service;
        c.lock.lock();
        defer c.lock.unlock();
        if (c.abort) return .{ .stop = true };
        if (c.closing) {
            const now = os.monoNs();
            const deadline = c.close_deadline_ns orelse now +| s.options.close_timeout_ms *| std.time.ns_per_ms;
            c.close_deadline_ns = deadline;
            // `finish` answers what waits.
            const sent = c.write_broken or (c.queued == 0 and !c.stream.?.wantWrite());
            return .{ .stop = sent or now >= deadline, .closing = true };
        }

        var took_write = false;
        while (c.writes.items.len > 0) {
            if (c.write_broken) {
                const held = c.writes.orderedRemove(0);
                c.gpa().free(held.bytes);
                s.answerFailure(held.waiter, "closed", "the connection is broken");
                continue;
            }
            if (c.queued >= s.options.buffer_bytes) break;
            const held = c.writes.orderedRemove(0);
            if (held.bytes.len == 0) {
                s.answerStatus(held.waiter, status.ok);
                continue;
            }
            c.outq.append(c.gpa(), held.bytes) catch {
                c.gpa().free(held.bytes);
                s.answerFailure(held.waiter, "failed", "OutOfMemory");
                continue;
            };
            c.queued += held.bytes.len;
            took_write = true;
            s.answerStatus(held.waiter, status.ok);
        }

        while (c.reads.items.len > 0 and c.answerRead(c.reads.items[0])) _ = c.reads.orderedRemove(0);
        return .{ .took_write = took_write };
    }

    /// Answer `read`, the oldest one, if the bytes read so far or the end of the stream allow it.
    fn answerRead(c: *Conn, read: Read) bool {
        const s = c.service;
        const unread = c.inbound.items[c.consumed..];
        if (read.line) {
            if (std.mem.indexOfScalar(u8, unread, '\n')) |end| {
                const line = std.mem.trimEnd(u8, unread[0..end], "\r");
                s.queue.postOrStatus(read.waiter, status.ok, 0, "", line);
                c.consume(end + 1);
                return true;
            }
            if (c.end == null) {
                if (unread.len < s.options.buffer_bytes) return false;
                s.answerFailure(read.waiter, "failed", "the line is longer than the read buffer");
                return true;
            }
        }
        if (unread.len > 0) {
            s.queue.postOrStatus(read.waiter, status.ok, 0, "", unread);
            c.consume(unread.len);
            return true;
        }
        switch (c.end orelse return false) {
            .eof => s.answerStatus(read.waiter, status.eof),
            .broken => |b| s.answerFailure(read.waiter, b.class, b.reason),
        }
        return true;
    }

    fn consume(c: *Conn, n: usize) void {
        c.consumed += n;
        const left = c.inbound.items.len - c.consumed;
        if (left > 0 and (c.consumed < COMPACT_BYTES or c.consumed < left)) return;
        std.mem.copyForwards(u8, c.inbound.items[0..left], c.inbound.items[c.consumed..]);
        c.inbound.shrinkRetainingCapacity(left);
        c.consumed = 0;
    }

    /// Give the socket as much of the taken writes as it accepts now.
    fn flush(c: *Conn) void {
        const t = c.stream.?;
        while (!c.write_broken) {
            if (!t.wantWrite()) {
                c.queued -= c.in_flight;
                c.in_flight = 0;
                if (c.outq.items.len == 0) return;
                const head = c.outq.items[0];
                const chunk = head[c.out_off..][0..@min(head.len - c.out_off, SEND_CHUNK)];
                t.write(chunk) catch return c.breakWrites();
                c.in_flight = chunk.len;
                c.out_off += chunk.len;
                if (c.out_off == head.len) {
                    c.gpa().free(c.outq.orderedRemove(0));
                    c.out_off = 0;
                }
            }
            t.send() catch return c.breakWrites();
            if (t.wantWrite()) return;
        }
    }

    fn breakWrites(c: *Conn) void {
        c.write_broken = true;
        for (c.outq.items) |bytes| c.gpa().free(bytes);
        c.outq.clearRetainingCapacity();
        c.out_off = 0;
        c.queued = 0;
        c.in_flight = 0;
    }

    /// Sleep until a request comes in or the socket is ready, then read what there is.
    fn waitAndReceive(c: *Conn, step: Step) void {
        const t = c.stream.?;
        // A closing connection reads and drops: unread bytes would turn the close into a reset.
        if (step.closing) {
            c.inbound.clearRetainingCapacity();
            c.consumed = 0;
        }
        const want_read = c.end == null and c.inbound.items.len - c.consumed < c.service.options.buffer_bytes;
        // TLS records already read give no poll event.
        if (want_read and t.pending()) return c.received(t.decode(&c.inbound));

        var socket_events: i16 = 0;
        if (want_read) socket_events |= sys.POLL.IN;
        if (!c.write_broken and t.wantWrite()) socket_events |= sys.POLL.OUT;
        const timeout_ms: i32 = if (c.close_deadline_ns) |deadline|
            @intCast(@min((deadline -| os.monoNs()) / std.time.ns_per_ms + 1, 60_000))
        else
            -1;
        var fds = [_]sys.pollfd{
            .{ .fd = c.efd.fd, .events = sys.POLL.IN, .revents = 0 },
            .{ .fd = c.fd, .events = socket_events, .revents = 0 },
        };
        // A socket with no wanted event is left out: its hang-up would wake the poll forever.
        _ = sys.poll(&fds, if (socket_events == 0) 1 else 2, timeout_ms);
        if (fds[0].revents != 0) c.efd.consume();
        if (want_read and fds[1].revents & (sys.POLL.IN | sys.POLL.HUP | sys.POLL.ERR) != 0) {
            c.received(t.recv(&c.inbound));
        }
    }

    fn received(c: *Conn, result: transport.RecvResult) void {
        switch (result) {
            .data, .again => {},
            .eof => {
                const cut_short = if (c.records) |r| !r.peer_closed else false;
                c.end = if (cut_short)
                    .{ .broken = .{ .class = "closed", .reason = "TLS: the connection ended without close_notify" } }
                else
                    .eof;
            },
            .err => |why| {
                const is_tls = if (c.records) |r| r.failed != null else false;
                c.end = .{ .broken = .{ .class = if (is_tls) "tls" else "closed", .reason = why } };
            },
        }
    }
};
