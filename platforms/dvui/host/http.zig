//! HTTP(S) requests off the UI thread (docs/gpu/DESIGN.md 6.7, kind 1 of 5.3).
//!
//! One shared `std.http.Client` (keep-alive pool) runs on a `std.Io.Threaded` pool. The UI
//! thread calls `submit` (it copies the request into host memory and never waits) and
//! `cancel` (it never waits either). A **manager thread** owns the futures: it starts queued
//! requests while fewer than `concurrent_limit` run, reaps the finished ones, cancels the
//! canceled and timed-out ones (`Future.cancel` interrupts the blocking syscall on the worker;
//! the connection is closed, not returned to the pool) and posts one completion per request:
//!
//!   status   the HTTP status (a 4xx or 5xx is a response too), 0 network error (`text` the
//!            reason), 1 timeout, 2 canceled
//!   text     response headers as `name\tvalue\n` lines (status >= 100)
//!   body     the response body (decompressed: gzip, deflate)
//!
//! The CA bundle is loaded once, at the first HTTPS request (or WebSocket `wss://`): the
//! system bundle plus `Options.ca_file` (the host passes `BOINK_CA_FILE`). Redirects are
//! followed (3) for requests without a body.
const std = @import("std");
const completion = @import("completion.zig");
const Io = std.Io;
const Waiter = completion.Waiter;
const st = completion.status;

pub const Header = std.http.Header;

pub const Options = struct {
    /// Requests running at once; more wait in the host's FIFO.
    concurrent_limit: usize = 64,
    /// Stack of each pool thread.
    stack_size: usize = 1 << 20,
    /// Load the system CA bundle (`/etc/ssl/certs/...`, by `Certificate.Bundle.rescan`).
    system_ca: bool = true,
    /// An extra PEM file of trusted certificates (absolute; `fromEnv` makes `BOINK_CA_FILE` absolute).
    ca_file: ?[]const u8 = null,
    /// A response body over this fails the request with `BodyTooLarge` (status 0).
    max_body: usize = 256 << 20,

    /// The defaults, with `ca_file` from the environment variable `BOINK_CA_FILE`. A relative
    /// path is taken from the working directory (made absolute here, once); a path that
    /// does not resolve is reported on standard error, and the first HTTPS request then
    /// fails with `CertificateBundleLoadFailure`.
    pub fn fromEnv() Options {
        var o: Options = .{};
        if (std.c.getenv("BOINK_CA_FILE")) |p| o.ca_file = absolutePath(std.mem.span(p));
        return o;
    }
};

pub const Request = struct {
    method: []const u8 = "GET",
    url: []const u8,
    headers: []const Header = &.{},
    body: []const u8 = &.{},
    /// 0: no timeout. Counted from `submit`, including the time queued.
    timeout_ms: u64 = 30_000,
    /// A smaller body limit than `Options.max_body` (0: that one). The kind-1 text gives it
    /// as the pseudo header `boink-max-bytes` (`Io.Request.max_bytes`), which is not sent.
    max_body: usize = 0,

    /// Parse the kind-1 text of `Io.call!` (DESIGN.md 5.3): `"METHOD URL\nname\tvalue\n..."`.
    /// `headers` is filled from `header_buf` (slices of `text`); too many headers is an error.
    pub fn parse(text: []const u8, body: []const u8, timeout_ms: u64, header_buf: []Header) error{ BadRequestLine, TooManyHeaders, BadHeader, FileBodyNotOnDvui }!Request {
        var lines = std.mem.splitScalar(u8, text, '\n');
        const first = lines.first();
        const sp = std.mem.indexOfScalar(u8, first, ' ') orelse return error.BadRequestLine;
        var n: usize = 0;
        var max_body: usize = 0;
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            const tab = std.mem.indexOfScalar(u8, line, '\t') orelse return error.BadHeader;
            if (std.mem.eql(u8, line[0..tab], "boink-max-bytes")) {
                max_body = std.fmt.parseInt(usize, line[tab + 1 ..], 10) catch return error.BadHeader;
                continue;
            }
            // Any other `boink-` name is a directive of core `Http` (rule H6), never sent. The
            // DVUI host does not apply them yet (0.0.5): `boink-file` fails the request,
            // `boink-redirect`, `boink-credentials` and `boink-init` are ignored.
            if (std.mem.startsWith(u8, line[0..tab], "boink-")) {
                if (std.mem.eql(u8, line[0..tab], "boink-file")) return error.FileBodyNotOnDvui;
                continue;
            }
            if (n == header_buf.len) return error.TooManyHeaders;
            header_buf[n] = .{ .name = line[0..tab], .value = line[tab + 1 ..] };
            n += 1;
        }
        return .{ .method = first[0..sp], .url = first[sp + 1 ..], .headers = header_buf[0..n], .body = body, .timeout_ms = timeout_ms, .max_body = max_body };
    }
};

pub const OpId = u64;

const Op = struct {
    id: OpId,
    waiter: Waiter,
    arena: std.heap.ArenaAllocator,
    method: std.http.Method,
    url: []const u8,
    std_headers: std.http.Client.Request.Headers = .{},
    extra: []const Header,
    body: []u8,
    deadline_ns: u64, // 0: none
    max_body: usize = 0, // 0: `Options.max_body`
    cancel: completion.Cancel = .{},
    state: enum { queued, running } = .queued,
    future: Io.Future(void) = undefined,
    finished: std.atomic.Value(bool) = .init(false),
    // The result, written by the worker (queue allocator).
    status: u16 = st.network,
    text: []u8 = &.{},
    out_body: []u8 = &.{},
};

pub const Stats = struct {
    submitted: u64 = 0,
    completed: u64 = 0,
    canceled: u64 = 0,
    timed_out: u64 = 0,
    max_running: usize = 0,
};

pub const Http = struct {
    gpa: std.mem.Allocator,
    queue: *completion.Queue,
    opts: Options,
    threaded: Io.Threaded,
    client: std.http.Client,

    lock: completion.Lock = .{},
    /// Bumped by `submit`, `cancel`, `deinit` and every finished worker.
    signal: completion.Signal = .{},
    /// Every op not yet answered (under `lock`).
    ops: std.ArrayList(*Op) = .empty,
    next_id: OpId = 1,
    running: usize = 0,
    stopping: bool = false,
    stats: Stats = .{},
    manager: std.Thread = undefined,

    ca_lock: completion.Lock = .{},
    ca_state: enum { unloaded, loaded, failed } = .unloaded,

    /// `h` must not move after this (threads point to it). `gpa` must be thread-safe.
    pub fn init(h: *Http, gpa: std.mem.Allocator, queue: *completion.Queue, opts: Options) !void {
        h.* = .{
            .gpa = gpa,
            .queue = queue,
            .opts = opts,
            // The pool also runs `io.async` work of the requests (DNS, connect): room for both.
            .threaded = Io.Threaded.init(gpa, .{
                .stack_size = opts.stack_size,
                .concurrent_limit = .limited(opts.concurrent_limit * 2 + 8),
            }),
            .client = undefined,
        };
        h.client = .{ .allocator = gpa, .io = h.threaded.io() };
        errdefer h.threaded.deinit();
        h.manager = try std.Thread.spawn(.{ .stack_size = 1 << 20 }, managerMain, .{h});
    }

    /// Cancels everything in flight (each gets a status-2 completion), waits for the workers,
    /// closes the pooled connections and ends the pool threads.
    pub fn deinit(h: *Http) void {
        h.lock.lock();
        h.stopping = true;
        for (h.ops.items) |op| _ = op.cancel.request(.shutdown);
        h.lock.unlock();
        h.signal.notify();
        h.manager.join();
        std.debug.assert(h.ops.items.len == 0);
        h.ops.deinit(h.gpa);
        h.client.deinit();
        h.threaded.deinit();
    }

    pub fn io(h: *Http) Io {
        return h.threaded.io();
    }

    /// Start a request (UI thread; never waits). The completion goes to `waiter`.
    pub fn submit(h: *Http, waiter: Waiter, req: Request) !OpId {
        const op = try h.gpa.create(Op);
        errdefer h.gpa.destroy(op);
        op.* = .{ .id = 0, .waiter = waiter, .arena = .init(h.gpa), .method = undefined, .url = undefined, .extra = undefined, .body = undefined, .deadline_ns = 0 };
        errdefer op.arena.deinit();
        const a = op.arena.allocator();
        op.method = methodFromString(req.method) orelse return error.UnsupportedMethod;
        op.url = try a.dupe(u8, req.url);
        op.body = try a.dupe(u8, req.body);
        var extra: std.ArrayList(Header) = .empty;
        for (req.headers) |hd| {
            const name = try a.dupe(u8, hd.name);
            const value = try a.dupe(u8, hd.value);
            if (std.mem.indexOfAny(u8, name, ":\r\n") != null or name.len == 0 or std.mem.indexOfAny(u8, value, "\r\n") != null)
                return error.BadHeader;
            if (standardHeader(&op.std_headers, name)) |slot| {
                slot.* = .{ .override = value };
            } else try extra.append(a, .{ .name = name, .value = value });
        }
        op.extra = extra.items;
        op.max_body = req.max_body;
        if (req.timeout_ms != 0) op.deadline_ns = nowNs() + req.timeout_ms * std.time.ns_per_ms;

        h.lock.lock();
        defer h.lock.unlock();
        if (h.stopping) return error.ShuttingDown;
        op.id = h.next_id;
        h.next_id += 1;
        try h.ops.append(h.gpa, op);
        h.stats.submitted += 1;
        h.signal.notify();
        return op.id;
    }

    /// Cancel a request (UI thread; never waits). Its completion has status 2. Unknown or
    /// already answered ids are ignored.
    pub fn cancel(h: *Http, id: OpId) void {
        h.lock.lock();
        defer h.lock.unlock();
        for (h.ops.items) |op| if (op.id == id) {
            if (op.cancel.request(.canceled)) h.signal.notify();
            return;
        };
    }

    pub fn getStats(h: *Http) Stats {
        h.lock.lock();
        defer h.lock.unlock();
        return h.stats;
    }

    /// Requests not yet answered (queued or running).
    pub fn inFlight(h: *Http) usize {
        h.lock.lock();
        defer h.lock.unlock();
        return h.ops.items.len;
    }

    // ---------------------------------------------------------------- the manager thread

    fn managerMain(h: *Http) void {
        var to_answer: std.ArrayList(*Op) = .empty;
        defer to_answer.deinit(h.gpa);
        while (true) {
            const seen = h.signal.current();
            const now = nowNs();
            var next_deadline: u64 = std.math.maxInt(u64);
            to_answer.clearRetainingCapacity();

            h.lock.lock();
            var i: usize = 0;
            while (i < h.ops.items.len) {
                const op = h.ops.items[i];
                if (op.deadline_ns != 0 and now >= op.deadline_ns) _ = op.cancel.request(.timeout);
                const finished = op.state == .running and op.finished.load(.acquire);
                if (finished or op.cancel.requested()) {
                    _ = h.ops.orderedRemove(i);
                    to_answer.append(h.gpa, op) catch @panic("http: out of memory");
                    continue;
                }
                if (op.deadline_ns != 0) next_deadline = @min(next_deadline, op.deadline_ns);
                i += 1;
            }
            // Start queued requests, oldest first, below the limit.
            for (h.ops.items) |op| {
                if (op.state != .queued) continue;
                if (h.running >= h.opts.concurrent_limit) break;
                op.future = h.threaded.io().concurrent(worker, .{ h, op }) catch break; // retried at the next signal
                op.state = .running;
                h.running += 1;
                h.stats.max_running = @max(h.stats.max_running, h.running);
            }
            const done = h.stopping and h.ops.items.len == 0;
            h.lock.unlock();

            // Answer outside the lock: `cancel` waits for the worker to unwind.
            for (to_answer.items) |op| h.answer(op);
            if (done) return;
            if (to_answer.items.len != 0) continue; // a slot freed: start the next ones now
            const timeout: ?u64 = if (next_deadline == std.math.maxInt(u64)) null else next_deadline -| nowNs() + 1;
            h.signal.wait(seen, timeout);
        }
    }

    fn answer(h: *Http, op: *Op) void {
        const io_ = h.threaded.io();
        const why = op.cancel.reason();
        if (op.state == .running) {
            if (op.finished.load(.acquire)) op.future.await(io_) else op.future.cancel(io_);
        }
        const finished_ok = op.state == .running and why == .none;
        h.lock.lock();
        if (op.state == .running) h.running -= 1;
        if (finished_ok) h.stats.completed += 1 else if (why == .timeout) {
            h.stats.timed_out += 1;
        } else h.stats.canceled += 1;
        h.lock.unlock();
        if (finished_ok) {
            h.queue.postOwned(op.waiter, op.status, 0, op.text, op.out_body) catch {
                h.queue.free(op.text);
                h.queue.free(op.out_body);
                h.queue.postOrStatus(op.waiter, st.network, 0, "OutOfMemory", "");
            };
        } else {
            h.queue.free(op.text);
            h.queue.free(op.out_body);
            h.queue.postOrStatus(op.waiter, if (why == .timeout) st.timeout else st.canceled, 0, "", "");
        }
        op.arena.deinit();
        h.gpa.destroy(op);
    }

    // ---------------------------------------------------------------- the workers

    fn worker(h: *Http, op: *Op) void {
        defer {
            op.finished.store(true, .release);
            h.signal.notify();
        }
        h.exchange(op) catch |err| {
            h.queue.free(op.text);
            h.queue.free(op.out_body);
            op.out_body = &.{};
            op.status = st.network;
            op.text = h.queue.dupe(@errorName(err)) catch &.{};
        };
    }

    fn exchange(h: *Http, op: *Op) !void {
        const gpa = h.queue.gpa;
        const uri = try std.Uri.parse(op.url);
        if (std.ascii.eqlIgnoreCase(uri.scheme, "https")) try h.ensureCa();
        const has_body = op.method.requestHasBody();
        if (!has_body and op.body.len != 0) return error.BodyNotAllowedForMethod;

        var req = try h.client.request(op.method, uri, .{
            .headers = op.std_headers,
            .extra_headers = op.extra,
            .redirect_behavior = if (has_body) .unhandled else .init(3),
        });
        var ok = false;
        defer {
            // On any failure (a cancel included) close the connection instead of draining it
            // back into the pool: draining could block after the cancel was acknowledged.
            if (!ok) if (req.connection) |c| {
                c.closing = true;
            };
            req.deinit();
        }
        if (has_body) try req.sendBodyComplete(op.body) else try req.sendBodiless();

        var redirect_buf: [8 * 1024]u8 = undefined;
        var response = try req.receiveHead(if (has_body) &.{} else &redirect_buf);

        // The head lives in the connection's buffer: copy it before reading the body.
        var head: std.ArrayList(u8) = .empty;
        defer head.deinit(gpa);
        var it = response.head.iterateHeaders();
        while (it.next()) |hd| {
            try head.appendSlice(gpa, hd.name);
            try head.append(gpa, '\t');
            try head.appendSlice(gpa, hd.value);
            try head.append(gpa, '\n');
        }
        const status_code: u16 = @backingInt(response.head.status);

        const decompress_buf: []u8 = switch (response.head.content_encoding) {
            .identity => &.{},
            .zstd => try gpa.alloc(u8, std.compress.zstd.default_window_len),
            .deflate, .gzip => try gpa.alloc(u8, std.compress.flate.max_window_len),
            .compress => return error.UnsupportedCompressionMethod,
        };
        defer if (decompress_buf.len != 0) gpa.free(decompress_buf);
        var transfer_buf: [64]u8 = undefined;
        var decompress: std.http.Decompress = undefined;
        const reader = response.readerDecompressing(&transfer_buf, &decompress, decompress_buf);
        const limit = if (op.max_body != 0) @min(op.max_body, h.opts.max_body) else h.opts.max_body;
        const body = reader.allocRemaining(gpa, .limited(limit)) catch |err| switch (err) {
            error.ReadFailed => return response.bodyErr() orelse error.ReadFailed,
            error.StreamTooLong => return error.BodyTooLarge,
            else => |e| return e,
        };
        op.out_body = if (body.len == 0) blk: {
            gpa.free(body);
            break :blk &.{};
        } else body;
        op.text = try head.toOwnedSlice(gpa);
        op.status = status_code;
        ok = true;
    }

    // ---------------------------------------------------------------- CA bundle

    /// Load the CA bundle once (any thread). Afterwards `client.ca_bundle` is read-only.
    pub fn ensureCa(h: *Http) !void {
        h.ca_lock.lock();
        defer h.ca_lock.unlock();
        switch (h.ca_state) {
            .loaded => return,
            .failed => return error.CertificateBundleLoadFailure,
            .unloaded => {},
        }
        const io_ = h.threaded.io();
        const now = Io.Clock.real.now(io_);
        var bundle: std.crypto.Certificate.Bundle = .empty;
        errdefer bundle.deinit(h.gpa);
        var any = false;
        if (h.opts.system_ca) {
            if (bundle.rescan(h.gpa, io_, now)) |_| {
                any = true;
            } else |_| {}
        }
        if (h.opts.ca_file) |path| {
            bundle.addCertsFromFilePathAbsolute(h.gpa, io_, now, path) catch {
                h.ca_state = .failed;
                return error.CertificateBundleLoadFailure;
            };
            any = true;
        }
        if (!any) {
            h.ca_state = .failed;
            return error.CertificateBundleLoadFailure;
        }
        h.client.ca_bundle_lock.lockUncancelable(io_);
        defer h.client.ca_bundle_lock.unlock(io_);
        std.mem.swap(std.crypto.Certificate.Bundle, &h.client.ca_bundle, &bundle);
        bundle.deinit(h.gpa);
        h.client.now = now;
        h.ca_state = .loaded;
    }
};

/// The headers `std.http.Client` writes itself: a request's value overrides the default.
fn standardHeader(hs: *std.http.Client.Request.Headers, name: []const u8) ?*std.http.Client.Request.Headers.Value {
    inline for (.{ "host", "authorization", "user_agent", "connection", "accept_encoding", "content_type" }) |field| {
        var buf: [field.len]u8 = undefined;
        _ = std.mem.replace(u8, field, "_", "-", &buf);
        if (std.ascii.eqlIgnoreCase(name, &buf)) return &@field(hs, field);
    }
    return null;
}

fn methodFromString(s: []const u8) ?std.http.Method {
    var buf: [16]u8 = undefined;
    if (s.len > buf.len) return null;
    return std.meta.stringToEnum(std.http.Method, std.ascii.upperString(&buf, s));
}

var ca_path_buf: [4096]u8 = undefined;

/// `path` made absolute against the working directory (`BOINK_CA_FILE`).
fn absolutePath(path: []const u8) []const u8 {
    if (path.len > 0 and path[0] == '/') return path;
    var cwd: [4096]u8 = undefined;
    const rc = std.os.linux.getcwd(&cwd, cwd.len);
    if (std.os.linux.errno(rc) != .SUCCESS) {
        std.debug.print("[host] BOINK_CA_FILE={s}: relative, and the working directory is unknown\n", .{path});
        return path;
    }
    const dir = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&cwd)), 0);
    const full = std.fmt.bufPrint(&ca_path_buf, "{s}/{s}", .{ dir, path }) catch {
        std.debug.print("[host] BOINK_CA_FILE={s}: path too long\n", .{path});
        return path;
    };
    const z = std.fmt.bufPrintSentinel(&cwd, "{s}", .{full}, 0) catch return full;
    if (std.os.linux.errno(std.os.linux.faccessat(std.os.linux.AT.FDCWD, z.ptr, std.os.linux.R_OK, 0)) != .SUCCESS)
        std.debug.print("[host] BOINK_CA_FILE={s}: cannot read {s}\n", .{ path, full });
    return full;
}

pub fn nowNs() u64 {
    var ts: std.os.linux.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

test "parse the kind-1 request text" {
    var hb: [4]Header = undefined;
    const r = try Request.parse("POST http://a.test/x?y=1\ncontent-type\ttext/plain\nx-a\tb c\n", "hi", 500, &hb);
    try std.testing.expectEqualStrings("POST", r.method);
    try std.testing.expectEqualStrings("http://a.test/x?y=1", r.url);
    try std.testing.expectEqual(@as(usize, 2), r.headers.len);
    try std.testing.expectEqualStrings("b c", r.headers[1].value);
    try std.testing.expectError(error.BadRequestLine, Request.parse("GET", "", 0, &hb));
    try std.testing.expectEqual(std.http.Method.PATCH, methodFromString("patch").?);
    // H6: no `boink-` name is a header.
    const d = try Request.parse("GET http://a\nboink-redirect\tmanual\nboink-init\t{}\nboink-credentials\tinclude\nA\tb", "", 0, &hb);
    try std.testing.expectEqual(@as(usize, 1), d.headers.len);
    try std.testing.expectError(error.FileBodyNotOnDvui, Request.parse("POST http://a\nboink-file\t3", "", 0, &hb));
}

test {
    std.testing.refAllDecls(Http);
}
