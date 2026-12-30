//! Wire tests of the desktop host's IO layer against the local servers of `servers.py`
//! (started by `run.sh`; no external network). Every wait has a time limit.
//!
//! Environment: NET_HTTP, NET_HTTPS, NET_WS, NET_WSS (ports), NET_CA (the self-signed
//! certificate, PEM), NET_KU (an `openssl s_server` port, only with NET_ONLY=keyupdate).
const std = @import("std");
const net = @import("net");
const completion = net.completion;
const Http = net.http.Http;
const Ws = net.ws.Ws;
const linux = std.os.linux;
const testing = std.testing;
const gpa = testing.allocator;

fn env(name: [*:0]const u8) ?[]const u8 {
    const v = std.c.getenv(name) orelse return null;
    return std.mem.span(v);
}

fn only(what: []const u8) !void {
    const o = env("NET_ONLY") orelse "";
    if (!std.mem.eql(u8, o, what)) return error.SkipZigTest;
}

fn port(name: [*:0]const u8) !u16 {
    return std.fmt.parseInt(u16, env(name) orelse return error.SkipZigTest, 10);
}

fn nowMs() u64 {
    return net.http.nowNs() / std.time.ns_per_ms;
}

// ---------------------------------------------------------------- resources

fn countDir(path: [*:0]const u8) usize {
    const fd = linux.open(path, .{ .DIRECTORY = true, .CLOEXEC = true }, 0);
    if (linux.errno(fd) != .SUCCESS) return 0;
    defer _ = linux.close(@intCast(fd));
    var buf: [8192]u8 align(8) = undefined;
    var n: usize = 0;
    while (true) {
        const rc = linux.getdents64(@intCast(fd), &buf, buf.len);
        if (linux.errno(rc) != .SUCCESS or rc == 0) break;
        var off: usize = 0;
        while (off < rc) {
            const reclen = std.mem.readInt(u16, buf[off + 16 ..][0..2], .little);
            const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&buf[off + 19])), 0);
            if (!std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..")) n += 1;
            off += reclen;
        }
    }
    return n - 1; // the directory fd itself (fd count) or nothing (task count is exact enough)
}

const Resources = struct {
    threads: usize,
    fds: usize,

    var warmed = false;

    fn now() Resources {
        if (!warmed) {
            // ThreadSanitizer (-Ddvui-tsan) starts a background thread at the first
            // pthread_create: start it before any baseline is taken.
            warmed = true;
            const th = std.Thread.spawn(.{}, struct {
                fn f() void {}
            }.f, .{}) catch unreachable;
            th.join();
        }
        return .{ .threads = countDir("/proc/self/task"), .fds = countDir("/proc/self/fd") };
    }

    /// Threads and fds back to the baseline (detached pool threads exit a little later).
    fn expectBack(base: Resources) !void {
        const until = nowMs() + 3000;
        var r = Resources.now();
        while ((r.threads > base.threads or r.fds > base.fds) and nowMs() < until) {
            sleepMs(20);
            r = Resources.now();
        }
        if (r.threads > base.threads or r.fds > base.fds) {
            std.debug.print("leak: threads {d} -> {d}, fds {d} -> {d}\n", .{ base.threads, r.threads, base.fds, r.fds });
            return error.Leaked;
        }
    }
};

fn readFile(path: []const u8, buf: []u8) []const u8 {
    var pb: [std.fs.max_path_bytes:0]u8 = undefined;
    @memcpy(pb[0..path.len], path);
    pb[path.len] = 0;
    const fd = linux.open(&pb, .{ .CLOEXEC = true }, 0);
    if (linux.errno(fd) != .SUCCESS) return "";
    defer _ = linux.close(@intCast(fd));
    var n: usize = 0;
    while (n < buf.len) {
        const rc = linux.read(@intCast(fd), buf[n..].ptr, buf.len - n);
        if (linux.errno(rc) != .SUCCESS or rc == 0) break;
        n += rc;
    }
    return buf[0..n];
}

fn sleepMs(ms: u64) void {
    const ts: linux.timespec = .{ .sec = @intCast(ms / 1000), .nsec = @intCast((ms % 1000) * std.time.ns_per_ms) };
    _ = linux.nanosleep(&ts, null);
}

// ---------------------------------------------------------------- the harness ("UI thread")

const H = struct {
    ev: completion.EventFd,
    q: completion.Queue,
    http: Http,
    ws: ?Ws = null,
    held: std.ArrayList(*completion.Completion) = .empty,
    next_task: u64 = 1,

    fn init(h: *H, opts: net.http.Options) !void {
        h.ev = try .init();
        h.q = .init(gpa, completion.eventWaker(&h.ev));
        h.held = .empty;
        h.ws = null;
        h.next_task = 1;
        try h.http.init(gpa, &h.q, opts);
    }

    fn initWs(h: *H, opts: net.ws.Options) void {
        h.ws = Ws.init(gpa, &h.q, &h.http, opts);
    }

    fn deinit(h: *H) void {
        if (h.ws) |*w| w.deinit();
        h.http.deinit();
        for (h.held.items) |c| h.q.destroy(c);
        h.held.deinit(gpa);
        h.q.deinit();
        h.ev.deinit();
    }

    fn task(h: *H) completion.Waiter {
        defer h.next_task += 1;
        return .{ .task = h.next_task, .seq = 1 };
    }

    /// The completion for `w` (others are kept for later), within `limit_ms`.
    fn take(h: *H, w: completion.Waiter, limit_ms: u64) !*completion.Completion {
        const until = nowMs() + limit_ms;
        while (true) {
            for (h.held.items, 0..) |c, i| if (c.waiter.task == w.task and c.waiter.seq == w.seq) {
                _ = h.held.orderedRemove(i);
                return c;
            };
            const now = nowMs();
            if (now >= until) return error.Timeout;
            _ = h.ev.wait(@intCast(@min(until - now, 1000)));
            var b = h.q.drain();
            while (b.next()) |c| try h.held.append(gpa, c);
        }
    }

    fn request(h: *H, req: net.http.Request) !*completion.Completion {
        const w = h.task();
        _ = try h.http.submit(w, req);
        return h.take(w, 20_000);
    }

    fn connect(h: *H, req: net.ws.ConnectRequest) !net.ws.ConnId {
        const w = h.task();
        const id = try h.ws.?.connect(w, req);
        const c = try h.take(w, 10_000);
        defer h.q.destroy(c);
        if (c.status != 200) {
            std.debug.print("connect {s}: status {d} {s}\n", .{ req.url, c.status, c.text });
            return error.ConnectFailed;
        }
        try testing.expectEqual(id, c.num);
        return id;
    }

    /// The next message or the closure, waiting as a task would.
    fn receive(h: *H, id: net.ws.ConnId, limit_ms: u64) !net.ws.Received {
        const w = h.task();
        const until = nowMs() + limit_ms;
        while (true) {
            const r = h.ws.?.receive(id, w);
            if (r != .wait) return r;
            const left = until -| nowMs();
            if (left == 0) return error.Timeout;
            const c = try h.take(w, left);
            try testing.expectEqual(completion.status.ready, c.status);
            h.q.destroy(c);
        }
    }

    fn expectMessage(h: *H, id: net.ws.ConnId, kind: net.ws.Kind, want: []const u8) !void {
        switch (try h.receive(id, 10_000)) {
            .message => |m| {
                defer h.ws.?.freeMessage(m);
                try testing.expectEqual(kind, m.kind);
                try testing.expectEqualSlices(u8, want, m.data);
            },
            .closed => |cl| {
                std.debug.print("closed {d} {s}\n", .{ cl.code, cl.reason });
                return error.UnexpectedClose;
            },
            .wait => unreachable,
        }
    }

    fn expectClosed(h: *H, id: net.ws.ConnId, code: u16, by: net.ws.By, clean: bool) !net.ws.Closure {
        while (true) switch (try h.receive(id, 10_000)) {
            .message => |m| h.ws.?.freeMessage(m), // late messages before the end
            .closed => |cl| {
                if (cl.code != code or cl.by != by or cl.clean != clean) {
                    std.debug.print("closure {d} '{s}' clean={} by={t}, want {d} {t} {}\n", .{ cl.code, cl.reason, cl.clean, cl.by, code, by, clean });
                    return error.WrongClosure;
                }
                return cl;
            },
            .wait => unreachable,
        };
    }

    fn send(h: *H, id: net.ws.ConnId, kind: net.ws.Kind, bytes: []const u8) !void {
        if (try h.ws.?.send(id, kind, bytes)) |f| {
            std.debug.print("send failed: {t}\n", .{f});
            return error.SendFailed;
        }
    }
};

fn url(buf: []u8, scheme: []const u8, p: u16, path: []const u8) []const u8 {
    return std.fmt.bufPrint(buf, "{s}://localhost:{d}{s}", .{ scheme, p, path }) catch unreachable;
}

fn bodyOf(n: usize, out: []u8) []u8 {
    for (out[0..n], 0..) |*b, i| b.* = @intCast((i * 7 + 3) % 251);
    return out[0..n];
}

// ==================================================================== HTTP

test "http: methods, headers, body, status, large and chunked bodies, gzip, redirect, keep-alive" {
    try only("");
    const p = try port("NET_HTTP");
    const base = Resources.now();
    var h: H = undefined;
    try h.init(.{ .system_ca = false });
    defer Resources.expectBack(base) catch |e| @panic(@errorName(e));
    defer h.deinit();
    var ub: [128]u8 = undefined;

    {
        const c = try h.request(.{ .method = "POST", .url = url(&ub, "http", p, "/echo"), .headers = &.{ .{ .name = "X-Test", .value = "abc" }, .{ .name = "Content-Type", .value = "text/plain" } }, .body = "payload!" });
        defer h.q.destroy(c);
        try testing.expectEqual(@as(u16, 200), c.status);
        try testing.expectEqualStrings("POST\nabc\ntext/plain\npayload!", c.body);
        try testing.expect(std.mem.indexOf(u8, c.text, "X-Reply\tyes\n") != null);
    }
    {
        const c = try h.request(.{ .url = url(&ub, "http", p, "/status?code=503") });
        defer h.q.destroy(c);
        try testing.expectEqual(@as(u16, 503), c.status);
        try testing.expectEqualStrings("status body", c.body);
    }
    const want = try gpa.alloc(u8, 5_000_000);
    defer gpa.free(want);
    {
        const c = try h.request(.{ .url = url(&ub, "http", p, "/big?n=5000000") });
        defer h.q.destroy(c);
        try testing.expectEqualSlices(u8, bodyOf(5_000_000, want), c.body);
    }
    {
        const c = try h.request(.{ .url = url(&ub, "http", p, "/chunked?n=300000&chunks=13") });
        defer h.q.destroy(c);
        try testing.expectEqual(@as(u16, 200), c.status);
        try testing.expectEqualSlices(u8, bodyOf(300_000, want), c.body);
    }
    {
        const c = try h.request(.{ .url = url(&ub, "http", p, "/gzip") });
        defer h.q.destroy(c);
        try testing.expectEqual(@as(usize, 11_000), c.body.len);
        try testing.expect(std.mem.startsWith(u8, c.body, "hello gzip hello gzip"));
    }
    {
        const c = try h.request(.{ .url = url(&ub, "http", p, "/redirect") });
        defer h.q.destroy(c);
        try testing.expectEqual(@as(u16, 200), c.status);
        try testing.expectEqualStrings("GET\n\n\n", c.body);
    }
    // Keep-alive: five requests one after the other share one connection.
    var first: [16]u8 = undefined;
    var first_len: usize = 0;
    for (0..5) |i| {
        const c = try h.request(.{ .url = url(&ub, "http", p, "/conn") });
        defer h.q.destroy(c);
        if (i == 0) {
            @memcpy(first[0..c.body.len], c.body);
            first_len = c.body.len;
        } else try testing.expectEqualStrings(first[0..first_len], c.body);
    }
    {
        const c = try h.request(.{ .method = "GET", .url = url(&ub, "http", p, "/echo"), .body = "x" });
        defer h.q.destroy(c);
        try testing.expectEqual(completion.status.network, c.status);
        try testing.expectEqualStrings("BodyNotAllowedForMethod", c.text);
    }
}

test "http: the body is a part of a file, read from disk" {
    try only("");
    const p = try port("NET_HTTP");
    var dir = testing.tmpDir(.{});
    defer dir.cleanup();
    try dir.dir.writeFile(testing.io, .{ .sub_path = "upload.bin", .data = "0123456789abcdefghijKLMNOPQRSTuvwxyz" });
    const path = try dir.dir.realPathFileAlloc(testing.io, "upload.bin", gpa);
    defer gpa.free(path);
    var h: H = undefined;
    try h.init(.{ .system_ca = false });
    defer h.deinit();
    var ub: [128]u8 = undefined;
    const c = try h.request(.{ .method = "POST", .url = url(&ub, "http", p, "/echo"), .body_file = .{ .path = path, .start = 10, .len = 20 } });
    defer h.q.destroy(c);
    try testing.expectEqual(@as(u16, 200), c.status);
    try testing.expectEqualStrings("POST\n\n\nabcdefghijKLMNOPQRST", c.body);
}

test "https: 5 requests at once on the local TLS server (CA from a file)" {
    try only("");
    const p = try port("NET_HTTPS");
    const base = Resources.now();
    var h: H = undefined;
    try h.init(.{ .ca_file = env("NET_CA") orelse return error.SkipZigTest });
    defer Resources.expectBack(base) catch |e| @panic(@errorName(e));
    defer h.deinit();
    var ub: [128]u8 = undefined;
    var ws: [5]completion.Waiter = undefined;
    const t0 = nowMs();
    for (&ws) |*w| {
        w.* = h.task();
        _ = try h.http.submit(w.*, .{ .url = url(&ub, "https", p, "/slow?ms=400") });
    }
    for (ws) |w| {
        const c = try h.take(w, 20_000);
        defer h.q.destroy(c);
        if (c.status != 200) std.debug.print("https: {d} {s}\n", .{ c.status, c.text });
        try testing.expectEqual(@as(u16, 200), c.status);
        try testing.expectEqualStrings("slow 400", c.body);
    }
    const dt = nowMs() - t0;
    std.debug.print("[net] 5 parallel HTTPS requests of 400 ms: {d} ms\n", .{dt});
    try testing.expect(dt < 5 * 400);
    try testing.expect(h.http.getStats().max_running >= 2);
}

// ==================================================================== cookies (F12)

test "cookie jar: the case table shared with the Blitz host" {
    const checks = try net.jar.runTable(gpa, @embedFile("cookie_cases.txt"));
    try testing.expect(checks >= 30);
}

/// The `Cookie` echo of `/cookies` for a request with the jar (`how`: a `boink-credentials` line).
fn cookiesOf(h: *H, scheme: []const u8, p: u16, how: []const u8) ![]u8 {
    var ub: [128]u8 = undefined;
    var tb: [256]u8 = undefined;
    const text = try std.fmt.bufPrint(&tb, "GET {s}\n{s}", .{ url(&ub, scheme, p, "/cookies"), how });
    var hb: [4]net.http.Header = undefined;
    const c = try h.request(try net.http.Request.parse(text, "", 20_000, &hb));
    defer h.q.destroy(c);
    try testing.expectEqual(@as(u16, 200), c.status);
    return gpa.dupe(u8, c.body);
}

fn percentEncode(out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |ch| if (std.ascii.isAlphanumeric(ch)) try out.append(gpa, ch) else try out.print(gpa, "%{X:0>2}", .{ch});
}

/// `/setcookie` with the `cs` as `Set-Cookie` headers, then a 302 to `to`; the final body.
fn setCookies(h: *H, scheme: []const u8, p: u16, how: []const u8, cs: []const []const u8, to: []const u8) ![]u8 {
    var path: std.ArrayList(u8) = .empty;
    defer path.deinit(gpa);
    try path.appendSlice(gpa, "/setcookie?");
    for (cs) |c| {
        try path.appendSlice(gpa, "c=");
        try percentEncode(&path, c);
        try path.append(gpa, '&');
    }
    try path.appendSlice(gpa, "to=");
    try percentEncode(&path, to);
    var ub: [512]u8 = undefined;
    const text = try std.fmt.allocPrint(gpa, "GET {s}\n{s}", .{ url(&ub, scheme, p, path.items), how });
    defer gpa.free(text);
    var hb: [4]net.http.Header = undefined;
    const c = try h.request(try net.http.Request.parse(text, "", 20_000, &hb));
    defer h.q.destroy(c);
    try testing.expectEqual(@as(u16, 200), c.status);
    return gpa.dupe(u8, c.body);
}

fn expectCookies(h: *H, scheme: []const u8, p: u16, how: []const u8, want: []const u8) !void {
    const got = try cookiesOf(h, scheme, p, how);
    defer gpa.free(got);
    try testing.expectEqualStrings(want, got);
}

test "http: cookies (the jar of credentials Include) on the wire" {
    try only("");
    const p = try port("NET_HTTP");
    const ps = try port("NET_HTTPS");
    const base = Resources.now();
    var h: H = undefined;
    try h.init(.{ .system_ca = false, .ca_file = env("NET_CA") orelse return error.SkipZigTest });
    defer Resources.expectBack(base) catch |e| @panic(@errorName(e));
    defer h.deinit();
    const inc = "boink-credentials\tinclude";
    const omit = "boink-credentials\tomit";
    // A response read without Include keeps nothing.
    gpa.free(try setCookies(&h, "http", p, "", &.{"ghost=1"}, "/cookies"));
    gpa.free(try setCookies(&h, "http", p, omit, &.{"ghost=1"}, "/cookies"));
    try expectCookies(&h, "http", p, inc, "cookie: ");
    // The server sets a cookie: Include sends it back (it was kept from the 302 hop), Omit and SameOrigin do not.
    const echoed = try setCookies(&h, "http", p, inc, &.{"sid=abc"}, "/cookies");
    defer gpa.free(echoed);
    try testing.expectEqualStrings("cookie: sid=abc", echoed);
    try expectCookies(&h, "http", p, inc, "cookie: sid=abc");
    try expectCookies(&h, "http", p, omit, "cookie: ");
    try expectCookies(&h, "http", p, "", "cookie: ");
    // An expired cookie is not sent; an IP Domain and a Domain that does not match are refused; a Path is matched (`q` is for a deeper path).
    gpa.free(try setCookies(&h, "http", p, inc, &.{ "old=1; Expires=Wed, 01 Jan 2020 00:00:00 GMT", "ip=1; Domain=127.0.0.1", "other=1; Domain=other.test", "p=1; Path=/cookies", "q=1; Path=/cookies/x" }, "/echo"));
    try expectCookies(&h, "http", p, inc, "cookie: p=1; sid=abc");
    // Secure: set and sent over https only.
    gpa.free(try setCookies(&h, "https", ps, inc, &.{"sec=1; Secure"}, "/cookies"));
    try expectCookies(&h, "https", ps, inc, "cookie: p=1; sid=abc; sec=1");
    try expectCookies(&h, "http", p, inc, "cookie: p=1; sid=abc");
    // Max-Age=0 deletes.
    gpa.free(try setCookies(&h, "http", p, inc, &.{ "sid=; Max-Age=0", "p=; Max-Age=0; Path=/cookies" }, "/cookies"));
    try expectCookies(&h, "http", p, inc, "cookie: ");
    try expectCookies(&h, "https", ps, inc, "cookie: sec=1");
}

test "http: cancel in flight, timeout, concurrency limit, network error" {
    try only("");
    const p = try port("NET_HTTP");
    const base = Resources.now();
    var h: H = undefined;
    try h.init(.{ .system_ca = false, .concurrent_limit = 2 });
    defer Resources.expectBack(base) catch |e| @panic(@errorName(e));
    defer h.deinit();
    var ub: [128]u8 = undefined;

    const aborted_before = blk: {
        const c = try h.request(.{ .url = url(&ub, "http", p, "/stats") });
        defer h.q.destroy(c);
        break :blk try std.fmt.parseInt(u32, c.body["aborted=".len..], 10);
    };
    {
        const w = h.task();
        const id = try h.http.submit(w, .{ .url = url(&ub, "http", p, "/slow?ms=5000") });
        sleepMs(200);
        const t0 = nowMs();
        h.http.cancel(id);
        const c = try h.take(w, 2000);
        defer h.q.destroy(c);
        try testing.expectEqual(completion.status.canceled, c.status);
        std.debug.print("[net] cancel answered in {d} ms\n", .{nowMs() - t0});
        // The server saw the connection close.
        const until = nowMs() + 3000;
        while (true) {
            const s = try h.request(.{ .url = url(&ub, "http", p, "/stats") });
            defer h.q.destroy(s);
            if (try std.fmt.parseInt(u32, s.body["aborted=".len..], 10) > aborted_before) break;
            if (nowMs() > until) return error.ServerDidNotSeeTheAbort;
            sleepMs(50);
        }
    }
    {
        const t0 = nowMs();
        const c = try h.request(.{ .url = url(&ub, "http", p, "/slow?ms=3000"), .timeout_ms = 300 });
        defer h.q.destroy(c);
        try testing.expectEqual(completion.status.timeout, c.status);
        try testing.expect(nowMs() - t0 < 1500);
    }
    {
        // Limit 2: four 300 ms requests take two rounds.
        var ws: [4]completion.Waiter = undefined;
        const t0 = nowMs();
        for (&ws) |*w| {
            w.* = h.task();
            _ = try h.http.submit(w.*, .{ .url = url(&ub, "http", p, "/slow?ms=300") });
        }
        for (ws) |w| {
            const c = try h.take(w, 10_000);
            defer h.q.destroy(c);
            try testing.expectEqual(@as(u16, 200), c.status);
        }
        const dt = nowMs() - t0;
        std.debug.print("[net] 4 requests at limit 2: {d} ms, max running {d}\n", .{ dt, h.http.getStats().max_running });
        try testing.expect(dt >= 580);
        try testing.expectEqual(@as(usize, 2), h.http.getStats().max_running);
    }
    {
        const c = try h.request(.{ .url = "http://127.0.0.1:1/" });
        defer h.q.destroy(c);
        try testing.expectEqual(completion.status.network, c.status);
        try testing.expect(c.text.len != 0);
    }
    {
        // Canceled while still queued (both slots busy).
        const a = h.task();
        const b = h.task();
        const q3 = h.task();
        _ = try h.http.submit(a, .{ .url = url(&ub, "http", p, "/slow?ms=300") });
        _ = try h.http.submit(b, .{ .url = url(&ub, "http", p, "/slow?ms=300") });
        const id3 = try h.http.submit(q3, .{ .url = url(&ub, "http", p, "/slow?ms=300") });
        h.http.cancel(id3);
        const c3 = try h.take(q3, 2000);
        try testing.expectEqual(completion.status.canceled, c3.status);
        h.q.destroy(c3);
        h.q.destroy(try h.take(a, 5000));
        h.q.destroy(try h.take(b, 5000));
    }
}

// ==================================================================== WebSockets

fn wsMessage(i: usize, conn: usize, buf: []u8) struct { kind: net.ws.Kind, data: []const u8 } {
    if (i % 100 == 99) { // a 70,000-byte binary message now and then
        for (buf[0..70_000], 0..) |*b, k| b.* = @truncate(k * 13 + i + conn);
        return .{ .kind = .binary, .data = buf[0..70_000] };
    }
    const head = std.fmt.bufPrint(buf, "c{d}:{d}:", .{ conn, i }) catch unreachable;
    const n = (i * 7919) % 3000;
    for (buf[head.len..][0..n], 0..) |*b, k| b.* = 'a' + @as(u8, @intCast((i + k) % 26));
    return .{ .kind = .text, .data = buf[0 .. head.len + n] };
}

test "ws: 3 connections (ws, ws, wss) x 1000 messages each, with 5 HTTP requests at once" {
    try only("");
    const pw = try port("NET_WS");
    const pws = try port("NET_WSS");
    const ph = try port("NET_HTTP");
    const base = Resources.now();
    var h: H = undefined;
    try h.init(.{ .ca_file = env("NET_CA") orelse return error.SkipZigTest, .system_ca = false });
    h.initWs(.{});
    defer Resources.expectBack(base) catch |e| @panic(@errorName(e));
    defer h.deinit();
    var ub: [128]u8 = undefined;

    const ids = [3]net.ws.ConnId{
        try h.connect(.{ .url = url(&ub, "ws", pw, "/echo") }),
        try h.connect(.{ .url = url(&ub, "ws", pw, "/echo?second") }),
        try h.connect(.{ .url = url(&ub, "wss", pws, "/echo"), .protocols = &.{ "x", "chat" } }),
    };
    var https: [5]completion.Waiter = undefined;
    for (&https) |*w| {
        w.* = h.task();
        _ = try h.http.submit(w.*, .{ .url = url(&ub, "http", ph, "/slow?ms=200") });
    }
    const n = 1000;
    const buf = try gpa.alloc(u8, 80_000);
    defer gpa.free(buf);
    const t0 = nowMs();
    var bytes: usize = 0;
    // Send in windows of 100 per connection, then receive and check those.
    var start: usize = 0;
    while (start < n) : (start += 100) {
        for (ids, 0..) |id, ci| for (start..start + 100) |i| {
            const m = wsMessage(i, ci, buf);
            try h.send(id, m.kind, m.data);
            bytes += m.data.len;
        };
        for (ids, 0..) |id, ci| for (start..start + 100) |i| {
            const m = wsMessage(i, ci, buf);
            try h.expectMessage(id, m.kind, m.data);
        };
    }
    const dt = nowMs() - t0;
    std.debug.print("[net] 3 connections x {d} echoed messages, {d} bytes each way: {d} ms\n", .{ n, bytes, dt });
    for (https) |w| {
        const c = try h.take(w, 10_000);
        defer h.q.destroy(c);
        try testing.expectEqual(@as(u16, 200), c.status);
    }
    for (ids) |id| {
        switch (h.ws.?.bufferedAmount(id)) {
            .amount => |a| try testing.expectEqual(@as(u64, 0), a),
            .fail => return error.Closed,
        }
        try testing.expectEqual(@as(?net.ws.Fail, null), try h.ws.?.close(id, 1000, "done"));
        const cl = try h.expectClosed(id, 1000, .us, true);
        try testing.expectEqualStrings("done", cl.reason);
        h.ws.?.release(id);
    }
}

test "ws: backpressure, and a canceled receive loses nothing" {
    try only("");
    const pw = try port("NET_WS");
    const base = Resources.now();
    var h: H = undefined;
    try h.init(.{ .system_ca = false });
    h.initWs(.{ .max_queue_messages = 16 });
    defer Resources.expectBack(base) catch |e| @panic(@errorName(e));
    defer h.deinit();
    var ub: [128]u8 = undefined;

    const id = try h.connect(.{ .url = url(&ub, "ws", pw, "/echo") });
    // A receive that waits, then is canceled (its task moved on).
    const w = h.task();
    try testing.expect(h.ws.?.receive(id, w) == .wait);
    h.ws.?.cancelReceive(id);
    try h.send(id, .text, "kept");
    sleepMs(200);
    try h.expectMessage(id, .text, "kept"); // still queued for the next receive
    h.ws.?.release(id);

    // The server floods 3000 messages; the inbox holds 16 and the IO thread stops reading.
    const fid = try h.connect(.{ .url = url(&ub, "ws", pw, "/flood?n=3000") });
    sleepMs(300);
    {
        const c = h.ws.?.conns.get(fid).?;
        c.lock.lock();
        const queued = c.inbox.items.len - c.in_head;
        const paused = c.paused;
        c.lock.unlock();
        std.debug.print("[net] backpressure: {d} queued, reading paused: {}\n", .{ queued, paused });
        try testing.expect(queued <= 16 + 1);
        try testing.expect(paused);
    }
    var tb: [16]u8 = undefined;
    for (0..3000) |i| try h.expectMessage(fid, .text, std.fmt.bufPrint(&tb, "m{d}", .{i}) catch unreachable);
    h.ws.?.release(fid);
}

test "ws: fragments, Pings both ways, keepalive, Pong timeout, big binary" {
    try only("");
    const pw = try port("NET_WS");
    const base = Resources.now();
    var h: H = undefined;
    try h.init(.{ .system_ca = false });
    h.initWs(.{ .keepalive_ms = 100, .pong_timeout_ms = 300 });
    defer Resources.expectBack(base) catch |e| @panic(@errorName(e));
    defer h.deinit();
    var ub: [128]u8 = undefined;

    const f = try h.connect(.{ .url = url(&ub, "ws", pw, "/frag") });
    try h.expectMessage(f, .text, "one-two-three"); // a Ping came between the fragments
    try h.expectMessage(f, .binary, &.{ 1, 2, 3 });
    h.ws.?.release(f);

    const p = try h.connect(.{ .url = url(&ub, "ws", pw, "/pingme") });
    try h.expectMessage(p, .text, "pong ok p1"); // our automatic Pong
    try testing.expectEqual(@as(?net.ws.Fail, null), try h.ws.?.ping(p, "app"));
    h.ws.?.release(p);

    const k = try h.connect(.{ .url = url(&ub, "ws", pw, "/count") });
    sleepMs(550);
    try h.send(k, .text, "count?");
    switch (try h.receive(k, 5000)) {
        .message => |m| {
            defer h.ws.?.freeMessage(m);
            const pings = try std.fmt.parseInt(u32, m.data["pings=".len..], 10);
            std.debug.print("[net] keepalive: {d} Pings in 550 ms at 100 ms\n", .{pings});
            try testing.expect(pings >= 2);
        },
        else => return error.NoAnswer,
    }
    h.ws.?.release(k);

    const np = try h.connect(.{ .url = url(&ub, "ws", pw, "/nopong") });
    const t0 = nowMs();
    _ = try h.expectClosed(np, 1006, .transport, false);
    std.debug.print("[net] no Pong: closed after {d} ms\n", .{nowMs() - t0});
    h.ws.?.release(np);

    const big = try h.connect(.{ .url = url(&ub, "ws", pw, "/big?n=1000000") });
    const want = try gpa.alloc(u8, 1_000_000);
    defer gpa.free(want);
    try h.expectMessage(big, .binary, bodyOf(1_000_000, want));
    h.ws.?.release(big);
}

test "ws: closing handshakes, close codes, refusals, protocol errors, limits" {
    try only("");
    const pw = try port("NET_WS");
    const base = Resources.now();
    var h: H = undefined;
    try h.init(.{ .system_ca = false });
    h.initWs(.{});
    defer Resources.expectBack(base) catch |e| @panic(@errorName(e));
    defer h.deinit();
    var ub: [128]u8 = undefined;
    const ws = &h.ws.?;

    // The peer closes with 4001 after a message: the message first, then Closed by the peer.
    const a = try h.connect(.{ .url = url(&ub, "ws", pw, "/close?code=4001&reason=bye") });
    try h.expectMessage(a, .text, "bye-soon");
    const cl = try h.expectClosed(a, 4001, .peer, true);
    try testing.expectEqualStrings("bye", cl.reason);
    try testing.expect((try ws.send(a, .text, "late")).? == .closed);
    ws.release(a);

    // Our close: send gives Closing until the echo, then Closed by us.
    const b = try h.connect(.{ .url = url(&ub, "ws", pw, "/echo") });
    try testing.expect((try ws.close(b, 1005, "")).? == .invalid_close);
    try testing.expect((try ws.close(b, 1000, &@as([124]u8, @splat('x')))).? == .invalid_close);
    try testing.expectEqual(@as(u64, 126), (try ws.ping(b, &@as([126]u8, @splat(0)))).?.control_too_long);
    try testing.expectEqual(@as(?net.ws.Fail, null), try ws.close(b, 3000, "app done"));
    try testing.expect((try ws.send(b, .text, "x")).? == .closing);
    _ = try h.expectClosed(b, 3000, .us, true);
    ws.release(b);

    // Refused upgrade.
    {
        const w = h.task();
        const id = try ws.connect(w, .{ .url = url(&ub, "ws", pw, "/refuse") });
        const c = try h.take(w, 5000);
        defer h.q.destroy(c);
        try testing.expectEqual(net.ws.connect_status.refused, c.status);
        try testing.expect(std.mem.startsWith(u8, c.text, "HTTP 403"));
        ws.release(id);
    }
    // Nobody listening.
    {
        const w = h.task();
        const id = try ws.connect(w, .{ .url = "ws://127.0.0.1:1/" });
        const c = try h.take(w, 5000);
        defer h.q.destroy(c);
        try testing.expectEqual(net.ws.connect_status.network, c.status);
        ws.release(id);
    }
    // A masked frame from the server: 1002, failed by us.
    const d = try h.connect(.{ .url = url(&ub, "ws", pw, "/badframe") });
    _ = try h.expectClosed(d, 1002, .us, false);
    ws.release(d);
    // Over max_message: 1009.
    const e = try h.connect(.{ .url = url(&ub, "ws", pw, "/big?n=1000"), .max_message = 100 });
    _ = try h.expectClosed(e, 1009, .us, false);
    ws.release(e);
    // A send over max_message.
    const f = try h.connect(.{ .url = url(&ub, "ws", pw, "/echo"), .max_message = 10 });
    try testing.expectEqual(@as(u64, 11), (try ws.send(f, .binary, "01234567890")).?.too_large);
    ws.release(f);
    // Release while connecting (nobody answers fast enough is hard to arrange locally:
    // release right after connect).
    {
        const w = h.task();
        const id = try ws.connect(w, .{ .url = url(&ub, "ws", pw, "/echo") });
        ws.release(id);
        const c = try h.take(w, 5000);
        h.q.destroy(c);
    }
    // A subprotocol the server chose.
    {
        const w = h.task();
        const id = try ws.connect(w, .{ .url = url(&ub, "ws", pw, "/echo"), .protocols = &.{"chat"} });
        const c = try h.take(w, 5000);
        defer h.q.destroy(c);
        try testing.expectEqualStrings("chat", c.text);
        ws.release(id);
    }
}

// ==================================================================== TLS KeyUpdate

test "tls transport: KeyUpdate(update_requested) from openssl s_server is answered" {
    try only("keyupdate");
    const p = try port("NET_KU");
    var thr: std.Io.Threaded = .init(gpa, .{});
    defer thr.deinit();
    const io = thr.io();
    const addr: std.Io.net.IpAddress = .{ .ip4 = .loopback(p) };
    const stream = try addr.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    const fd = stream.socket.handle;
    const Block = struct {
        fd: i32,
        fn wait(ctx: *anyopaque, events: i16) anyerror!void {
            const b: *@This() = @ptrCast(@alignCast(ctx));
            var fds = [_]linux.pollfd{.{ .fd = b.fd, .events = events, .revents = 0 }};
            if (linux.poll(&fds, 1, 5000) == 0) return error.Timeout;
        }
    };
    var blk: Block = .{ .fd = fd };
    const t = try net.transport.RecordsTls.create(gpa, io, fd, "localhost", .no_verification, .{ .ctx = &blk, .wait = Block.wait });
    const tr = t.transport();
    defer tr.deinit();
    var in: std.ArrayList(u8) = .empty;
    defer in.deinit(gpa);
    // s_server types "from-server-1", sends KeyUpdate(update_requested) ("K"), then
    // "from-server-2"; we write after the KeyUpdate; then it types "from-server-3".
    const readUntil = struct {
        fn f(trr: net.transport.Transport, out: *std.ArrayList(u8), want: []const u8, b: *Block) !void {
            const until = nowMs() + 8000;
            while (std.mem.indexOf(u8, out.items, want) == null) {
                if (nowMs() > until) {
                    std.debug.print("[net] KeyUpdate: no '{s}' in time; got: {s}\n", .{ want, out.items });
                    return error.Timeout;
                }
                const rr = trr.recv(out);
                switch (rr) {
                    .data => |n| if (n == 0) try Block.wait(b, linux.POLL.IN),
                    .again => Block.wait(b, linux.POLL.IN) catch |e| {
                        std.debug.print("[net] KeyUpdate: waiting for '{s}': {t}; got: '{s}'\n", .{ want, e, out.items });
                        return e;
                    },
                    .eof => return error.EndOfStream,
                    .err => |why| {
                        std.debug.print("[net] KeyUpdate: read failed: {s}\n", .{why});
                        return error.ReadFailed;
                    },
                }
            }
        }
    }.f;
    try readUntil(tr, &in, "from-server-2", &blk);
    // The transport queued its KeyUpdate answer by itself, with nothing of ours to send.
    try testing.expect(tr.wantWrite());
    while (tr.wantWrite()) try tr.send();
    try tr.write("hello after the KeyUpdate\n");
    while (tr.wantWrite()) try tr.send();
    // s_server prints what it decrypts to its log, and (-msg) every handshake message it
    // receives: our KeyUpdate(update_not_requested) must be there, and our next record must
    // decrypt under our new key ("bad record mac" otherwise).
    const log_path = env("NET_KU_LOG") orelse return error.SkipZigTest;
    var log_buf: [256 << 10]u8 = undefined;
    const until = nowMs() + 5000;
    while (nowMs() < until) : (sleepMs(50)) {
        const log = readFile(log_path, &log_buf);
        if (std.mem.indexOf(u8, log, "bad record mac") != null or std.mem.indexOf(u8, log, "decryption failed") != null) {
            std.debug.print("[net] KeyUpdate: the server could not decrypt our record:\n{s}\n", .{log});
            return error.TestUnexpectedResult;
        }
        if (std.mem.indexOf(u8, log, "hello after the KeyUpdate") != null) {
            if (std.mem.indexOf(u8, log, "<<< TLS 1.3, Handshake [length 0005], KeyUpdate") == null) {
                std.debug.print("[net] KeyUpdate: the server never received our KeyUpdate answer:\n{s}\n", .{log});
                return error.TestUnexpectedResult;
            }
            std.debug.print("[net] KeyUpdate: answered; the server decrypted our next record under the new key\n", .{});
            return;
        }
    }
    std.debug.print("[net] KeyUpdate: no verdict in the server log:\n{s}\n", .{readFile(log_path, &log_buf)});
    return error.Timeout;
}
