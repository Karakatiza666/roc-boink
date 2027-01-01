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
//! followed here (at most 20, http(s) only, as fetch: 303 and a POST's 301 or 302 become a GET
//! without a body or its `content-*` headers, `authorization` is dropped when the origin
//! changes). `boink-credentials` `include` makes a request send and keep cookies: the run's
//! jar (`hostlib/jar.zig`), on every hop of a redirect.
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;
const completion = @import("hostio").completion;
const jar = @import("jar");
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
    /// The directive `boink-file`: the host turns it into `body` or `body_file`.
    file: ?FilePart = null,
    /// A body that the worker reads from disk, in place of `body`.
    body_file: ?BodyFile = null,
    /// 0: no timeout. Counted from `submit`, including the time queued.
    timeout_ms: u64 = 30_000,
    /// A smaller body limit than `Options.max_body` (0: that one). The kind-1 text gives it
    /// as the pseudo header `boink-max-bytes` (`Http.max_bytes`), which is not sent.
    max_body: usize = 0,
    /// `boink-credentials` `include`: the run's cookie jar is sent and kept.
    credentials: bool = false,

    /// Parse the kind-1 text of `Io.call!` (DESIGN.md 5.3): `"METHOD URL\nname\tvalue\n..."`.
    /// `headers` is filled from `header_buf` (slices of `text`); too many headers is an error.
    pub fn parse(text: []const u8, body: []const u8, timeout_ms: u64, header_buf: []Header) error{ BadRequestLine, TooManyHeaders, BadHeader }!Request {
        var lines = std.mem.splitScalar(u8, text, '\n');
        const first = lines.first();
        const sp = std.mem.indexOfScalar(u8, first, ' ') orelse return error.BadRequestLine;
        var n: usize = 0;
        var max_body: usize = 0;
        var credentials = false;
        var file: ?FilePart = null;
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            const tab = std.mem.indexOfScalar(u8, line, '\t') orelse return error.BadHeader;
            if (std.mem.eql(u8, line[0..tab], "boink-max-bytes")) {
                max_body = std.fmt.parseInt(usize, line[tab + 1 ..], 10) catch return error.BadHeader;
                continue;
            }
            // Any other `boink-` name is a directive of core `Http` (rule H6), never sent:
            // `boink-file` gives the body, `boink-credentials` `include` takes the jar;
            // the DVUI host ignores `boink-redirect` and `boink-init`.
            if (std.mem.startsWith(u8, line[0..tab], "boink-")) {
                if (std.mem.eql(u8, line[0..tab], "boink-credentials")) credentials = std.mem.eql(u8, line[tab + 1 ..], "include");
                if (std.mem.eql(u8, line[0..tab], "boink-file")) file = try FilePart.parse(line[tab + 1 ..]);
                continue;
            }
            if (n == header_buf.len) return error.TooManyHeaders;
            header_buf[n] = .{ .name = line[0..tab], .value = line[tab + 1 ..] };
            n += 1;
        }
        return .{ .method = first[0..sp], .url = first[sp + 1 ..], .headers = header_buf[0..n], .body = body, .file = file, .timeout_ms = timeout_ms, .max_body = max_body, .credentials = credentials };
    }
};

/// `boink-file`: the picked file `id` (`Http.file_body`), or `len` bytes of it from
/// byte `start` (`Http.file_part_body`).
pub const FilePart = struct {
    id: u64,
    start: u64 = 0,
    /// Null: the whole file.
    len: ?u64 = null,

    /// `ID`, or `ID\tSTART\tLEN`.
    pub fn parse(value: []const u8) error{BadHeader}!FilePart {
        var it = std.mem.splitScalar(u8, value, '\t');
        var part: FilePart = .{ .id = try number(it.first()) };
        if (it.next()) |start| {
            part.start = try number(start);
            part.len = try number(it.next() orelse return error.BadHeader);
        }
        return if (it.next() == null) part else error.BadHeader;
    }

    fn number(text: []const u8) error{BadHeader}!u64 {
        return std.fmt.parseInt(u64, text, 10) catch error.BadHeader;
    }

    /// The bytes of a file of `size` bytes that are the body: a part ends at the end of
    /// the file, as the web's `slice`.
    pub fn within(part: FilePart, size: u64) struct { start: u64, len: u64 } {
        const start = @min(part.start, size);
        return .{ .start = start, .len = @min(part.len orelse size, size - start) };
    }
};

pub const BodyFile = struct { path: []const u8, start: u64, len: u64 };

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
    body_file: ?BodyFile = null,
    deadline_ns: u64, // 0: none
    max_body: usize = 0, // 0: `Options.max_body`
    credentials: bool = false,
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
    /// The cookies of `credentials(Include)` requests, for the run (F12), under `jar_lock`.
    jar: jar.Jar,
    jar_lock: completion.Lock = .{},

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
            .jar = .init(gpa),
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
        h.jar.deinit();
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
        if (req.body_file) |f| op.body_file = .{ .path = try a.dupe(u8, f.path), .start = f.start, .len = f.len };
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
        op.credentials = req.credentials;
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

    /// The exchange, its redirects followed here (`hop` reads one response).
    fn exchange(h: *Http, op: *Op) !void {
        var url: []const u8 = op.url;
        var method = op.method;
        var headers = op.std_headers;
        var bodyless = false;
        var hops: usize = 0;
        while (try h.hop(op, url, method, headers, bodyless)) |next| {
            if (hops == max_redirects) return error.TooManyHttpRedirects;
            hops += 1;
            if (!std.ascii.startsWithIgnoreCase(next.url, "http://") and !std.ascii.startsWithIgnoreCase(next.url, "https://")) return error.RedirectNotHttp;
            if (!std.mem.eql(u8, siteOf(next.url), siteOf(url))) headers.authorization = .omit;
            if (next.to_get) {
                method = .GET;
                bodyless = true;
                headers.content_type = .omit;
            }
            url = next.url;
        }
    }

    const Next = struct { url: []const u8, to_get: bool };

    /// One request and response. A redirect (to follow) is the result `Next`; any other response
    /// is read into `op`, and the result is null.
    fn hop(h: *Http, op: *Op, url: []const u8, method: std.http.Method, headers: std.http.Client.Request.Headers, bodyless: bool) !?Next {
        const gpa = h.queue.gpa;
        const a = op.arena.allocator();
        const uri = try std.Uri.parse(url);
        if (std.ascii.eqlIgnoreCase(uri.scheme, "https")) try h.ensureCa();
        const body: []const u8 = if (bodyless) &.{} else op.body;
        const body_file = if (bodyless) null else op.body_file;
        const has_body = method.requestHasBody();
        if (!has_body and (body.len != 0 or body_file != null)) return error.BodyNotAllowedForMethod;

        // The headers of this hop: a body dropped by a redirect takes its `content-*` headers; the
        // jar's cookies join them, unless the app set a `cookie` header of its own.
        var extra: std.ArrayList(Header) = .empty;
        var own_cookie = false;
        for (op.extra) |hd| {
            if (std.ascii.eqlIgnoreCase(hd.name, "cookie")) own_cookie = true;
            if (bodyless and std.ascii.startsWithIgnoreCase(hd.name, "content-")) continue;
            try extra.append(a, hd);
        }
        if (op.credentials and !own_cookie) {
            h.jar_lock.lock();
            defer h.jar_lock.unlock();
            if (try h.jar.header(a, url, unixNow())) |v| try extra.append(a, .{ .name = "cookie", .value = v });
        }

        var req = try h.client.request(method, uri, .{
            .headers = headers,
            .extra_headers = extra.items,
            .redirect_behavior = .unhandled,
        });
        var ok = false;
        defer {
            // On any failure (a cancel included, and a redirect: its body is not read) close the
            // connection instead of draining it back into the pool: draining could block after the
            // cancel was acknowledged.
            if (!ok) if (req.connection) |c| {
                c.closing = true;
            };
            req.deinit();
        }
        if (body_file) |f| {
            try h.sendFile(&req, f);
        } else if (has_body) try req.sendBodyComplete(@constCast(body)) else try req.sendBodiless();

        var response = try req.receiveHead(&.{});

        // The head lives in the connection's buffer: copy it before reading the body.
        var head: std.ArrayList(u8) = .empty;
        defer head.deinit(gpa);
        var it = response.head.iterateHeaders();
        while (it.next()) |hd| {
            if (op.credentials and std.ascii.eqlIgnoreCase(hd.name, "set-cookie")) {
                h.jar_lock.lock();
                defer h.jar_lock.unlock();
                try h.jar.set(url, hd.value, unixNow());
            }
            try head.appendSlice(gpa, hd.name);
            try head.append(gpa, '\t');
            try head.appendSlice(gpa, hd.value);
            try head.append(gpa, '\n');
        }
        const status_code: u16 = @backingInt(response.head.status);

        if (response.head.status.class() == .redirect) if (response.head.location) |loc| {
            const to_get = switch (response.head.status) {
                .see_other => method != .HEAD,
                .moved_permanently, .found => method == .POST,
                else => false,
            };
            return .{ .url = try resolveUrl(a, url, loc), .to_get = to_get };
        };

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
        const resp_body = reader.allocRemaining(gpa, .limited(limit)) catch |err| switch (err) {
            error.ReadFailed => return response.bodyErr() orelse error.ReadFailed,
            error.StreamTooLong => return error.BodyTooLarge,
            else => |e| return e,
        };
        op.out_body = if (resp_body.len == 0) blk: {
            gpa.free(resp_body);
            break :blk &.{};
        } else resp_body;
        op.text = try head.toOwnedSlice(gpa);
        op.status = status_code;
        ok = true;
        return null;
    }

    /// Send `f.len` bytes of the file from `f.start` as the body, a chunk at a time.
    fn sendFile(h: *Http, req: *std.http.Client.Request, f: BodyFile) !void {
        const io_ = h.threaded.io();
        const file = try Io.Dir.cwd().openFile(io_, f.path, .{});
        defer file.close(io_);
        req.transfer_encoding = .{ .content_length = f.len };
        var body = try req.sendBodyUnflushed(&.{});
        var chunk: [64 * 1024]u8 = undefined;
        var sent: u64 = 0;
        while (sent < f.len) {
            const want: usize = @intCast(@min(chunk.len, f.len - sent));
            const got = try file.readPositionalAll(io_, chunk[0..want], f.start + sent);
            // The file is shorter than when it was picked.
            if (got < want) return error.FileTruncated;
            try body.writer.writeAll(chunk[0..got]);
            sent += got;
        }
        try body.end();
        try req.connection.?.flush();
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

/// Fetch's redirect limit.
const max_redirects = 20;

/// The scheme and authority of an absolute URL (`http://a:1`).
fn siteOf(url: []const u8) []const u8 {
    const start = if (std.mem.indexOf(u8, url, "://")) |i| i + 3 else 0;
    return url[0 .. std.mem.indexOfAnyPos(u8, url, start, "/?#") orelse url.len];
}

/// A `Location` value against the URL it answered (RFC 3986 5.2, dot segments kept).
fn resolveUrl(a: std.mem.Allocator, base: []const u8, loc: []const u8) ![]const u8 {
    const first = loc[0 .. std.mem.indexOfAny(u8, loc, "/?#") orelse loc.len];
    if (std.mem.indexOfScalar(u8, first, ':') != null) return a.dupe(u8, loc);
    if (std.mem.startsWith(u8, loc, "//")) return std.fmt.allocPrint(a, "{s}{s}", .{ base[0 .. (std.mem.indexOfScalar(u8, base, ':') orelse 0) + 1], loc });
    const o = siteOf(base);
    if (std.mem.startsWith(u8, loc, "/")) return std.fmt.allocPrint(a, "{s}{s}", .{ o, loc });
    const path = base[o.len .. std.mem.indexOfAnyPos(u8, base, o.len, "?#") orelse base.len];
    if (loc.len == 0 or loc[0] == '?') return std.fmt.allocPrint(a, "{s}{s}{s}", .{ o, path, loc });
    const dir = if (std.mem.lastIndexOfScalar(u8, path, '/')) |i| path[0 .. i + 1] else "/";
    return std.fmt.allocPrint(a, "{s}{s}{s}", .{ o, dir, loc });
}

/// The wall clock, Unix seconds (cookie expiry).
fn unixNow() i64 {
    return os.wallClock().sec;
}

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
    if (std.fs.path.isAbsolute(path)) return path;
    var cwd: [4096]u8 = undefined;
    const rc = sys.getcwd(&cwd, cwd.len);
    if (sys.errno(rc) != .SUCCESS) {
        std.debug.print("[host] BOINK_CA_FILE={s}: relative, and the working directory is unknown\n", .{path});
        return path;
    }
    const dir = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&cwd)), 0);
    const full = std.fmt.bufPrint(&ca_path_buf, "{s}/{s}", .{ dir, path }) catch {
        std.debug.print("[host] BOINK_CA_FILE={s}: path too long\n", .{path});
        return path;
    };
    const z = std.fmt.bufPrintSentinel(&cwd, "{s}", .{full}, 0) catch return full;
    if (sys.errno(sys.faccessat(sys.AT.FDCWD, z.ptr, sys.R_OK, 0)) != .SUCCESS)
        std.debug.print("[host] BOINK_CA_FILE={s}: cannot read {s}\n", .{ path, full });
    return full;
}

pub fn nowNs() u64 {
    return os.monoNs();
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
    try std.testing.expect(d.credentials);
    try std.testing.expect((try Request.parse("GET http://a\nboink-credentials\tinclude", "", 0, &hb)).credentials);
    try std.testing.expect(!(try Request.parse("GET http://a\nboink-credentials\tomit", "", 0, &hb)).credentials);
}

test "boink-file: the whole file or a part, and the length of the body" {
    var hb: [4]Header = undefined;
    const whole = (try Request.parse("POST http://a\nboink-file\t3", "", 0, &hb)).file.?;
    try std.testing.expectEqual(FilePart{ .id = 3 }, whole);
    try std.testing.expectEqual(100, whole.within(100).len);
    const part = (try Request.parse("POST http://a\nboink-file\t3\t10\t20", "", 0, &hb)).file.?;
    try std.testing.expectEqual(FilePart{ .id = 3, .start = 10, .len = 20 }, part);
    try std.testing.expectEqual(20, part.within(100).len);
    try std.testing.expectEqual(5, part.within(15).len);
    try std.testing.expectEqual(0, part.within(4).len);
    for ([_][]const u8{ "x", "3\t1", "3\t1\t2\t9", "3\t-1\t2" }) |bad|
        try std.testing.expectError(error.BadHeader, FilePart.parse(bad));
}

test "resolve a location" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const b = "http://h:1/a/b?q#f";
    try std.testing.expectEqualStrings("https://x/y", try resolveUrl(a, b, "https://x/y"));
    try std.testing.expectEqualStrings("file:///etc/passwd", try resolveUrl(a, b, "file:///etc/passwd"));
    try std.testing.expectEqualStrings("http://x/y", try resolveUrl(a, b, "//x/y"));
    try std.testing.expectEqualStrings("http://h:1/y?z", try resolveUrl(a, b, "/y?z"));
    try std.testing.expectEqualStrings("http://h:1/a/c", try resolveUrl(a, b, "c"));
    try std.testing.expectEqualStrings("http://h:1/a/b?r", try resolveUrl(a, b, "?r"));
    try std.testing.expectEqualStrings("http://h/c", try resolveUrl(a, "http://h", "c"));
    try std.testing.expectEqualStrings("http://h:1", siteOf(b));
}

test {
    std.testing.refAllDecls(Http);
}
