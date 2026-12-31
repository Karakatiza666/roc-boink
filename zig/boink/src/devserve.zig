//! The web dev server of `boink dev` (docs/TEMPLATES_DESIGN.md 12.1, D1), inside the boink
//! process: HTTP/1.1 on 127.0.0.1 only, one concurrent `Io` task to accept and one per connection.
//!
//! | Request                              | Answer                                                     |
//! |--------------------------------------|------------------------------------------------------------|
//! | `GET /__boink/events`                | the event stream (SSE): `hello`, then `reload`, `fail`, `specs`, `pages`, `assets`, `mended` |
//! | `POST /__boink/keep`                 | the page's keep line, printed on the log; 204              |
//! | `POST /__boink/answer?n=N`           | the page's answer to event `ask` N (`boink ask`, ask.zig); 204 |
//! | `GET /__boink/dev.js`                | `dev-client.js` of the server directory                    |
//! | `/`, when the base is not `/`        | 302 to the base                                            |
//! | `<base>/`, `<base>/index.html`       | the shell of `<out>/site/` with the dev client, or "building" |
//! | `<base>/_boink/runtime.js`           | the server directory's runtime.js with the keep line       |
//! | `<base>/_boink/game.js`              | the same with the hooks of `boink ask pause` and `step`    |
//! | `<base>/_boink/boot.js`, `app.wasm`  | `<out>/site/_boink/boot.js`, `<out>/app.wasm`              |
//! | `<base>/_boink/js/<file>`            | `<out>/site/_boink/js/<file>`: the components of the app   |
//! | `<base>/_boink/<add-on>.js`          | the server directory's add-on (site.zig `addon_names`)     |
//! | `<base>/assets/<path>`               | a file of the app's assets/, or of the assets that its plugins made |
//! | `<base>/_boink/<file>`               | `<out>/site/packages/_boink/<file>`: of an npm package     |
//! | `<base>/<path>`                      | a file of the app's www/; else the shell for a path with no file extension |
//!
//! With `.export` (`<out>/site/pages/404.html` is there) a page is a file, as on a host: `<base>/docs/intro`,
//! also with a slash at the end, is `pages/docs/intro.html`, and any other URL gets `404.html` with the
//! status 404. All have the dev client.
//!
//! Every answer has `cache-control: no-store`. A request whose `Host` is not a loopback name (with
//! any port or none, so a forwarded port works) gets 403 (DNS rebinding). The files of www/ and app.wasm answer one byte range.
//! No `Cross-Origin-Opener-Policy` or `Cross-Origin-Embedder-Policy` header: no file of the web
//! platform uses SharedArrayBuffer, and COEP blocks cross-origin images and fonts of a page.
//! The dev loop sends its messages with `Server.post`; a page that connects gets the current state.
//! Level 3 (docs/DEV-MODEL-KEEP.md 7.2): runtime.js is served with one line before `start` that
//! gives the host the model the last page saved. Nothing here is in a release build of an app.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const sitem = @import("site.zig");
const livem = @import("live.zig");
const askm = @import("ask.zig");

/// What boink tells the pages.
pub const Msg = union(enum) {
    /// Build `build` is good: the page loads it. `nokeep`: why it has no `keep` ("" when it has).
    reload: struct { build: u32, nokeep: []const u8 },
    /// A failed build's report: over the page; the last good build runs on.
    fail: []const u8,
    /// Level 2: the new root spec of build `build`, number `seq`.
    specs: Specs,
    /// Static export: the pages of the last build have new files, the app is the same.
    pages,
    /// Files of `assets/` that are new, changed or removed, with no new build.
    assets: []const []const u8,
    /// The plugins take their sources again, after a `fail` of theirs. The app is the same.
    mended,
};

pub const Specs = struct { build: u32, seq: u32, data: []const u8 };

pub const Options = struct {
    /// 0: any free port (tests).
    port: u16,
    /// The app's www/. The paths here must live as long as the server.
    www: []const u8,
    /// The build directory: app.wasm and site/.
    out: []const u8,
    /// The server directory (runtime.js, dev-client.js, add-ons); null until `setDir`.
    dir: ?[]const u8 = null,
    ping_ms: u32 = 15_000,
    log: ?Io.File = null,
};

pub const max_connections = 64;
const max_head = 16 << 10;
const max_keep = 4096;
const max_file: u64 = 256 << 20;
const ring_len = 64;

const fixed_headers = [_]std.http.Header{
    .{ .name = "cache-control", .value = "no-store" },
    .{ .name = "x-content-type-options", .value = "nosniff" },
};

/// `boink dev --stdio`: the messages go to standard output.
pub var to_stdout = false;

/// Where the messages of `boink dev` go.
pub fn terminal() Io.File {
    return if (to_stdout) Io.File.stdout() else Io.File.stderr();
}

const start_line = "  guarded(() => x.start(fp, fl, hydrating));\n";
const keep_put =
    "  // boink dev (D4d): the model the last page saved, for keep.load in start; not in a restart after a trap (KT6).\n" ++
    "  try { const k = JSON.parse(sessionStorage.getItem('boink-dev-keep') ?? 'null'); if (!life.n && k?.ok && x.keep_put) x.keep_put(...writeStr(k.text)); } catch {}\n";

/// Lines of game.js, each with what comes after it: `boink ask` holds the frame loop (dev-client.js, `hold`).
const game_hooks = [_][2][]const u8{
    .{ "const tick = (t) => {", " if ((t = globalThis[Symbol.for('boink.hold')]?.(t, tick) ?? t) < 0) return;" },
    .{ "const turn = (ns, n) => {", " if (n && globalThis[Symbol.for('boink.hold')]?.()) return true;" },
};

/// Served until the first good build has written the shell; its dev client loads the page then.
const building = "<!doctype html><html><head><meta charset=\"utf-8\"><title>boink dev</title></head><body><p>boink dev: building. The app loads here when the first build is good.</p></body></html>";

const State = struct {
    build: u32 = 0,
    @"error": []const u8 = "",
    specs: ?Specs = null,
    nokeep: []const u8 = "",
    /// How many times only the pages changed: a page got its file at one of these.
    pages: u32 = 0,
};

pub const Server = struct {
    gpa: std.mem.Allocator,
    io: Io,
    opts: Options,
    listener: Io.net.Server,
    group: Io.Group = .init,
    stopping: std.atomic.Value(bool) = .init(false),
    conns: std.atomic.Value(u32) = .init(0),
    no_start_line: std.atomic.Value(bool) = .init(false),
    /// Guards all the fields below.
    mutex: Io.Mutex = .init,
    changed: Io.Condition = .init,
    dir: ?[]const u8,
    state: State = .{},
    /// The number of the last event; event `n` is `ring[n % ring_len]`.
    seq: u64 = 0,
    ring: [ring_len][]u8 = @splat(&.{}),
    /// The ask that waits for the answer of a page (0: none), and the answer, in `gpa`.
    asked: u32 = 0,
    /// Its words, for a page that connects while it waits.
    asked_line: []const u8 = "",
    answered: ?askm.Reply = null,
    /// A tape runs: the page loads tape.js before the app.
    taping: bool = false,

    /// Listen on 127.0.0.1 and serve. `gpa` must be thread-safe.
    pub fn start(gpa: std.mem.Allocator, io: Io, opts: Options) !*Server {
        const s = try gpa.create(Server);
        errdefer gpa.destroy(s);
        s.* = .{ .gpa = gpa, .io = io, .opts = opts, .listener = try listen(io, opts.port), .dir = opts.dir };
        errdefer s.listener.deinit(io);
        try s.group.concurrent(io, accept, .{s});
        return s;
    }

    /// `start` on `opts.port`, else on the next port that is free: `tries` ports in all.
    /// `error.AddressInUse` when each one is in use. `opts.port` is not 0.
    pub fn startRange(gpa: std.mem.Allocator, io: Io, opts: Options, tries: u16) !*Server {
        var o = opts;
        var left = tries;
        while (true) {
            return start(gpa, io, o) catch |e| {
                left -|= 1;
                if (e != error.AddressInUse or left == 0 or o.port == std.math.maxInt(u16)) return e;
                o.port += 1;
                continue;
            };
        }
    }

    pub fn port(s: *const Server) u16 {
        return s.listener.socket.address.getPort();
    }

    pub fn setDir(s: *Server, dir: []const u8) void {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        s.dir = dir;
    }

    pub fn stop(s: *Server) void {
        const io = s.io;
        const gpa = s.gpa;
        s.stopping.store(true, .seq_cst);
        s.wake();
        s.group.cancel(io);
        s.listener.deinit(io);
        for (s.ring) |f| gpa.free(f);
        gpa.free(s.state.@"error");
        gpa.free(s.state.nokeep);
        if (s.state.specs) |x| gpa.free(x.data);
        s.dropAnswer();
        gpa.destroy(s);
    }

    /// `boink ask`: send `line` to the pages and wait for the first answer.
    pub fn ask(s: *Server, a: std.mem.Allocator, n: u32, line: []const u8, ms: i64) !askm.Reply {
        const io = s.io;
        s.mutex.lockUncancelable(io);
        defer s.mutex.unlock(io);
        const starts_tape = std.mem.eql(u8, line, "tape start");
        if (starts_tape) s.taping = true;
        errdefer s.taping = s.taping and !starts_tape;
        s.asked = n;
        s.asked_line = line;
        defer s.asked = 0;
        defer s.dropAnswer();
        s.sendLocked(try event(s.gpa, "ask", .{ .n = n, .line = line }));
        const deadline = (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(ms), .clock = .awake } }).toDeadline(io);
        while (s.answered == null) s.changed.waitTimeout(io, &s.mutex, deadline) catch |e| switch (e) {
            error.Timeout => return .{ .bad = "no page gave an answer: open the page, and keep its tab in front" },
            error.Canceled => return error.Canceled,
        };
        return switch (s.answered.?) {
            .good => |t| .{ .good = try a.dupe(u8, t) },
            .bad => |t| .{ .bad = try a.dupe(u8, t) },
        };
    }

    fn dropAnswer(s: *Server) void {
        if (s.answered) |r| switch (r) {
            inline else => |t| s.gpa.free(t),
        };
        s.answered = null;
    }

    /// Keep the message's state and send it to every page.
    pub fn post(s: *Server, msg: Msg) !void {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        try s.postLocked(msg);
    }

    fn postLocked(s: *Server, msg: Msg) !void {
        const gpa = s.gpa;
        const frame = switch (msg) {
            .reload => |r| blk: {
                const nokeep = try text(gpa, r.nokeep);
                errdefer gpa.free(nokeep);
                const f = try event(gpa, "reload", .{ .build = r.build, .nokeep = nokeep });
                // The same build again (a file of www/ changed): its page needs the markup since.
                if (s.state.build != r.build) s.clearSpecs();
                s.state.build = r.build;
                gpa.free(s.state.nokeep);
                s.state.nokeep = nokeep;
                s.clearError();
                break :blk f;
            },
            .specs => |x| blk: {
                // A page loaded later gets them in "hello": its wasm has the build's markup.
                const data = try text(gpa, x.data);
                errdefer gpa.free(data);
                const specs: Specs = .{ .build = x.build, .seq = x.seq, .data = data };
                const f = try event(gpa, "specs", specs);
                s.clearSpecs();
                s.state.specs = specs;
                s.clearError();
                break :blk f;
            },
            // A page that loads later reads the new files, so the state keeps nothing.
            .assets => |paths| try event(gpa, "assets", .{ .paths = paths }),
            .mended => blk: {
                const f = try event(gpa, "mended", struct {}{});
                s.clearError();
                break :blk f;
            },
            .pages => blk: {
                const f = try event(gpa, "pages", .{ .pages = s.state.pages + 1 });
                s.state.pages += 1;
                s.clearError();
                break :blk f;
            },
            .fail => |t| blk: {
                // The report keeps no terminal colours.
                const report = try noColours(gpa, t);
                errdefer gpa.free(report);
                const f = try event(gpa, "fail", .{ .text = report });
                gpa.free(s.state.@"error");
                s.state.@"error" = report;
                break :blk f;
            },
        };
        s.sendLocked(frame);
    }

    /// `frame` is in `gpa`, and it is the server's from here on.
    fn sendLocked(s: *Server, frame: []u8) void {
        s.seq += 1;
        const slot = &s.ring[s.seq % ring_len];
        s.gpa.free(slot.*);
        slot.* = frame;
        s.changed.broadcast(s.io);
    }

    fn clearError(s: *Server) void {
        s.gpa.free(s.state.@"error");
        s.state.@"error" = "";
    }

    fn clearSpecs(s: *Server) void {
        if (s.state.specs) |x| s.gpa.free(x.data);
        s.state.specs = null;
    }

    fn wake(s: *Server) void {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        s.changed.broadcast(s.io);
    }

    fn say(s: *Server, comptime fmt: []const u8, args: anytype) void {
        var buf: [1024]u8 = undefined;
        var w = (s.opts.log orelse terminal()).writerStreaming(s.io, &buf);
        w.interface.print(fmt, args) catch return;
        w.interface.flush() catch {};
    }

    fn accept(s: *Server) Io.Cancelable!void {
        const io = s.io;
        while (!s.stopping.load(.seq_cst)) {
            const stream = s.listener.accept(io) catch |e| switch (e) {
                error.Canceled => return error.Canceled,
                else => {
                    try io.sleep(.fromMilliseconds(10), .awake);
                    continue;
                },
            };
            if (s.conns.load(.seq_cst) >= max_connections) {
                refuse(io, stream, "503 Service Unavailable");
                stream.close(io);
                continue;
            }
            _ = s.conns.fetchAdd(1, .seq_cst);
            s.group.concurrent(io, conn, .{ s, stream }) catch {
                _ = s.conns.fetchSub(1, .seq_cst);
                stream.close(io);
            };
        }
    }

    fn conn(s: *Server, stream: Io.net.Stream) Io.Cancelable!void {
        const io = s.io;
        defer _ = s.conns.fetchSub(1, .seq_cst);
        defer stream.close(io);
        var read_buf: [max_head]u8 = undefined;
        var write_buf: [4096]u8 = undefined;
        var reader = stream.reader(io, &read_buf);
        var writer = stream.writer(io, &write_buf);
        var http: std.http.Server = .init(&reader.interface, &writer.interface);
        var arena = std.heap.ArenaAllocator.init(s.gpa);
        defer arena.deinit();
        while (!s.stopping.load(.seq_cst)) {
            var req = http.receiveHead() catch |e| {
                if (e == error.HttpHeadersOversize) refuse(io, stream, "431 Request Header Fields Too Large");
                return;
            };
            _ = arena.reset(.retain_capacity);
            var x: Exchange = .{ .s = s, .a = arena.allocator(), .req = &req, .stream = stream };
            const wants_more = req.head.keep_alive;
            // A failed answer ends the connection; a cancel is seen by `stopping`.
            x.answer() catch return;
            // A request whose body was read leaves the reader ready even with `connection: close`.
            if (!wants_more or !x.keep_alive or http.reader.state != .ready) return;
        }
    }
};

fn listen(io: Io, port: u16) !Io.net.Server {
    const address = try Io.net.IpAddress.parseIp4("127.0.0.1", port);
    // Windows lets a second process take a port with `reuse_address`: never there.
    if (builtin.os.tag == .windows) return address.listen(io, .{});
    // On POSIX a restart must bind beside old connections, so `reuse_address` is on. It also
    // sets SO_REUSEPORT, which lets two servers share a port: ask first whether one answers.
    if (port != 0) if (address.connect(io, .{ .mode = .stream })) |other| {
        other.close(io);
        return error.AddressInUse;
    } else |_| {};
    return address.listen(io, .{ .reuse_address = true });
}

fn refuse(io: Io, stream: Io.net.Stream, status: []const u8) void {
    var buf: [128]u8 = undefined;
    var w = stream.writer(io, &buf);
    w.interface.print("HTTP/1.1 {s}\r\nconnection: close\r\ncontent-length: 0\r\n\r\n", .{status}) catch return;
    w.interface.flush() catch return;
    stream.shutdown(io, .send) catch {};
}

/// One request and its answer.
const Exchange = struct {
    s: *Server,
    a: std.mem.Allocator,
    req: *std.http.Server.Request,
    stream: Io.net.Stream,
    keep_alive: bool = true,
    host: ?[]const u8 = null,
    origin: ?[]const u8 = null,
    range: ?[]const u8 = null,

    fn answer(x: *Exchange) !void {
        const head = x.req.head;
        // A body of unknown length cannot be skipped: close after the answer.
        if (head.method.requestHasBody() and head.content_length == null and head.transfer_encoding == .none) x.keep_alive = false;
        var hosts: u32 = 0;
        var it = x.req.iterateHeaders();
        while (it.next()) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, "host")) {
                hosts += 1;
                x.host = try x.a.dupe(u8, h.value);
            } else if (std.ascii.eqlIgnoreCase(h.name, "origin")) {
                x.origin = try x.a.dupe(u8, h.value);
            } else if (std.ascii.eqlIgnoreCase(h.name, "range")) {
                x.range = try x.a.dupe(u8, h.value);
            }
        }
        const url = try urlPath(x.a, head.target) orelse return x.plain(.bad_request, "bad request");
        if (hosts != 1 or !ourHost(x.host.?)) return x.plain(.forbidden, "bad host");
        const get = head.method == .GET or head.method == .HEAD;
        if (get and eql(url, "/__boink/events")) return x.events();
        if (head.method == .POST and eql(url, "/__boink/keep")) return x.keep();
        if (head.method == .POST and eql(url, "/__boink/answer")) return x.answerAsk();
        if (!get) return x.notFound();
        const dir = blk: {
            x.s.mutex.lockUncancelable(x.s.io);
            defer x.s.mutex.unlock(x.s.io);
            break :blk x.s.dir;
        };
        if (eql(url, "/__boink/dev.js")) return x.serverFile(dir, "dev-client.js");
        const base = try x.siteBase();
        // `rest`: the path under the base, starting with /.
        const rest: []const u8 = if (eql(base, "/"))
            url
        else if (eql(url, base))
            "/"
        else if (std.mem.startsWith(u8, url, base) and url[base.len] == '/')
            url[base.len..]
        else if (eql(url, "/"))
            return x.send(.found, "text/plain", "", &.{.{ .name = "location", .value = try std.fmt.allocPrint(x.a, "{s}/", .{base}) }})
        else
            return x.notFound();
        const exported = if (Io.Dir.cwd().access(x.s.io, try x.join(&.{ x.s.opts.out, "site", "pages", "404.html" }), .{})) |_| true else |_| false;
        if (exported) {
            if (try pageFile(x.a, rest)) |names| for (names) |name| if (try x.exportedPage(name, .ok)) return;
        } else if (eql(rest, "/") or eql(rest, "/index.html")) return x.page();
        if (std.mem.startsWith(u8, rest, "/_boink/")) {
            const name = rest["/_boink/".len..];
            if (eql(name, "runtime.js")) return x.runtime(dir);
            if (eql(name, "game.js")) return x.game(dir);
            if (eql(name, "boot.js")) return x.fileOr404(try x.join(&.{ x.s.opts.out, "site", "_boink", "boot.js" }), "text/javascript", false);
            if (eql(name, "app.wasm")) return x.fileOr404(try x.join(&.{ x.s.opts.out, "app.wasm" }), "application/wasm", true);
            if (std.mem.startsWith(u8, name, "js/")) {
                const js_file = name["js/".len..];
                if (!segmentOk(js_file, builtin.os.tag == .windows) or std.mem.indexOfScalar(u8, js_file, '/') != null) return x.notFound();
                return x.fileOr404(try x.join(&.{ x.s.opts.out, "site", sitem.dev_js_dir, js_file }), mimeType(js_file), false);
            }
            for (sitem.addon_names) |addon| {
                if (name.len == addon.len + 3 and std.mem.startsWith(u8, name, addon) and std.mem.endsWith(u8, name, ".js"))
                    return x.serverFile(dir, name);
            }
            for (sitem.addon_parts) |part| if (eql(name, part)) return x.serverFile(dir, name);
            if (!segmentOk(name, builtin.os.tag == .windows) or std.mem.indexOfScalar(u8, name, '/') != null) return x.notFound();
            return x.fileOr404(try x.join(&.{ x.s.opts.out, "site", sitem.dev_npm_dir, sitem.boink_dir, name }), mimeType(name), true);
        }
        if (try wwwPath(x.a, rest, builtin.os.tag == .windows)) |sub| {
            // A stylesheet that names a file of an npm package: `boink site --dev` wrote it with its URLs.
            if (std.mem.endsWith(u8, sub, ".css") and try x.file(try x.join(&.{ x.s.opts.out, "site", sitem.dev_npm_dir, sub }), "text/css", false)) return;
            const path = try x.join(&.{ x.s.opts.www, sub });
            if (try x.file(path, mimeType(path), true)) return;
            // The assets of the app are beside www/. Those of its plugins are beside the build directory. The last
            // folder has the values that the running app takes with no build.
            const stage_dir = std.fs.path.dirname(x.s.opts.out) orelse ".";
            if (std.mem.startsWith(u8, rest, "/" ++ sitem.assets_dir ++ "/")) for ([_][]const u8{ std.fs.path.dirname(x.s.opts.www) orelse ".", stage_dir, try livem.liveDir(x.a, stage_dir) }) |beside| {
                const asset = try x.join(&.{ beside, sub });
                if (try x.file(asset, mimeType(asset), true)) return;
            };
        }
        // The boink logo, for an app with no icon of its own (`boink site --dev` wrote it).
        for (sitem.icon_names) |icon| {
            if (eql(rest[1..], icon)) return x.fileOr404(try x.join(&.{ x.s.opts.out, "site", icon }), mimeType(icon), false);
        }
        if (exported and try x.exportedPage("404.html", .not_found)) return;
        // A path with no file extension is a route of the page.
        if (!hasExtension(rest)) return x.page();
        return x.notFound();
    }

    fn join(x: *Exchange, parts: []const []const u8) ![]const u8 {
        return std.fs.path.join(x.a, parts);
    }

    fn send(x: *Exchange, status: std.http.Status, content_type: []const u8, body: []const u8, extra: []const std.http.Header) !void {
        var headers: [fixed_headers.len + 3]std.http.Header = undefined;
        try x.req.respond(body, .{ .status = status, .keep_alive = x.keep_alive, .extra_headers = headersOf(&headers, content_type, extra) });
    }

    fn plain(x: *Exchange, status: std.http.Status, body: []const u8) !void {
        return x.send(status, "text/plain", body, &.{});
    }

    fn notFound(x: *Exchange) !void {
        return x.plain(.not_found, "not found");
    }

    fn read(x: *Exchange, path: []const u8) !?[]u8 {
        return Io.Dir.cwd().readFileAlloc(x.s.io, path, x.a, .limited(16 << 20)) catch |e| switch (e) {
            error.Canceled, error.OutOfMemory => |err| return err,
            else => null,
        };
    }

    /// The base path of the site: `/` or `/docs` (no trailing slash).
    fn siteBase(x: *Exchange) ![]const u8 {
        const file_text = try x.read(try x.join(&.{ x.s.opts.out, "site", "base" })) orelse return "/";
        const t = std.mem.trim(u8, file_text, " \t\r\n");
        for (t) |c| if (c < 0x20 or c == 0x7f) return "/";
        return if (t.len == 0) "/" else t;
    }

    /// The shell of boink's site, with the dev client added.
    fn page(x: *Exchange) !void {
        const n = x.state();
        const html = try x.read(try x.join(&.{ x.s.opts.out, "site", "index.html" })) orelse
            if (n.build == 0) building else return x.notFound();
        return x.withClient(html, std.mem.indexOf(u8, html, "</body>"), n, .ok);
    }

    /// The file `name` of the exported pages, with the dev client. False, with no answer: there is none.
    fn exportedPage(x: *Exchange, name: []const u8, status: std.http.Status) !bool {
        // Before the file: a page that is older than it says gets its text once more, no harm.
        const n = x.state();
        const html = try x.read(try x.join(&.{ x.s.opts.out, "site", "pages", name })) orelse return false;
        if (std.mem.endsWith(u8, name, ".xml")) try x.send(status, mimeType(name), html, &.{}) else
        // The page is before the end of the shell, and its raw text can have the word.
        try x.withClient(html, std.mem.lastIndexOf(u8, html, "</body>"), n, status);
        return true;
    }

    const Numbers = struct { build: u32, pages: u32 };

    fn state(x: *Exchange) Numbers {
        x.s.mutex.lockUncancelable(x.s.io);
        defer x.s.mutex.unlock(x.s.io);
        return .{ .build = x.s.state.build, .pages = x.s.state.pages };
    }

    /// The recorder of core `Tape` after `boink ask tape start`. A plain script runs before the modules that start the
    /// app. "" when the app loads it itself.
    fn tapeTag(x: *Exchange) ![]const u8 {
        x.s.mutex.lockUncancelable(x.s.io);
        const taping = x.s.taping;
        x.s.mutex.unlock(x.s.io);
        if (!taping) return "";
        const boot = try x.read(try x.join(&.{ x.s.opts.out, "site", "_boink", "boot.js" })) orelse return "";
        if (std.mem.indexOf(u8, boot, "tape.js") != null) return "";
        const at = try x.siteBase();
        return std.fmt.allocPrint(x.a, "<script src=\"{s}/_boink/tape.js\"></script>", .{if (eql(at, "/")) "" else at});
    }

    fn withClient(x: *Exchange, html: []const u8, at: ?usize, n: Numbers, status: std.http.Status) !void {
        const pages = if (n.pages > 0) try std.fmt.allocPrint(x.a, "&pages={d}", .{n.pages}) else "";
        const tag = try std.fmt.allocPrint(x.a, "{s}<script type=\"module\" src=\"/__boink/dev.js?build={d}{s}\"></script>", .{ try x.tapeTag(), n.build, pages });
        const body = if (at) |k|
            try std.mem.concat(x.a, u8, &.{ html[0..k], tag, "\n", html[k..] })
        else
            try std.mem.concat(x.a, u8, &.{ html, tag });
        return x.send(status, "text/html", body, &.{});
    }

    /// runtime.js with the saved model put before `start` (a dev page only).
    fn runtime(x: *Exchange, dir: ?[]const u8) !void {
        const d = dir orelse return x.plain(.service_unavailable, "starting");
        const js = try x.read(try x.join(&.{ d, "runtime.js" })) orelse return x.notFound();
        // Without the line end: a Windows checkout may have CRLF.
        const at = std.mem.indexOf(u8, js, std.mem.trimEnd(u8, start_line, "\n")) orelse {
            if (!x.s.no_start_line.swap(true, .seq_cst))
                x.s.say("boink dev: runtime.js has no start line: update devserve.zig (the model is not kept)\n", .{});
            return x.send(.ok, "text/javascript", js, &.{});
        };
        const body = try std.mem.concat(x.a, u8, &.{ js[0..at], keep_put, js[at..] });
        return x.send(.ok, "text/javascript", body, &.{});
    }

    /// game.js with `game_hooks`.
    fn game(x: *Exchange, dir: ?[]const u8) !void {
        const d = dir orelse return x.plain(.service_unavailable, "starting");
        var js: []const u8 = try x.read(try x.join(&.{ d, "game.js" })) orelse return x.notFound();
        for (game_hooks) |h| {
            const at = std.mem.indexOf(u8, js, h[0]) orelse {
                x.s.say("boink dev: game.js has no line `{s}`: update devserve.zig (`boink ask pause` does nothing)\n", .{h[0]});
                continue;
            };
            js = try std.mem.concat(x.a, u8, &.{ js[0 .. at + h[0].len], h[1], js[at + h[0].len ..] });
        }
        return x.send(.ok, "text/javascript", js, &.{});
    }

    fn serverFile(x: *Exchange, dir: ?[]const u8, name: []const u8) !void {
        const d = dir orelse return x.plain(.service_unavailable, "starting");
        return x.fileOr404(try x.join(&.{ d, name }), "text/javascript", false);
    }

    fn fileOr404(x: *Exchange, path: []const u8, content_type: []const u8, ranges: bool) !void {
        if (!try x.file(path, content_type, ranges)) return x.notFound();
    }

    /// Answer with the file at `path`; false, with no answer, when there is no such file.
    fn file(x: *Exchange, path: []const u8, content_type: []const u8, ranges: bool) !bool {
        const io = x.s.io;
        const cwd = Io.Dir.cwd();
        // Stat first: opening a FIFO would block.
        const st = cwd.statFile(io, path, .{}) catch |e| return if (e == error.Canceled) e else false;
        if (st.kind != .file) return false;
        const f = cwd.openFile(io, path, .{}) catch |e| return if (e == error.Canceled) e else false;
        defer f.close(io);
        const size = (try f.stat(io)).size;
        if (size > max_file) {
            x.s.say("boink dev: {s} is larger than {d} MiB: not served\n", .{ path, max_file >> 20 });
            return false;
        }
        var part: Range = .whole;
        if (ranges and x.req.head.method == .GET) if (x.range) |r| {
            part = parseRange(r, size);
        };
        var status: std.http.Status = .ok;
        var from: u64 = 0;
        var len = size;
        var extra: [2]std.http.Header = undefined;
        var n: usize = 0;
        if (ranges) {
            extra[n] = .{ .name = "accept-ranges", .value = "bytes" };
            n += 1;
        }
        switch (part) {
            .whole => {},
            .unsatisfiable => {
                extra[n] = .{ .name = "content-range", .value = try std.fmt.allocPrint(x.a, "bytes */{d}", .{size}) };
                try x.send(.range_not_satisfiable, "text/plain", "range not satisfiable", extra[0 .. n + 1]);
                return true;
            },
            .part => |p| {
                status = .partial_content;
                from = p.from;
                len = p.len;
                extra[n] = .{ .name = "content-range", .value = try std.fmt.allocPrint(x.a, "bytes {d}-{d}/{d}", .{ from, from + len - 1, size }) };
                n += 1;
            },
        }
        const buf = try x.a.alloc(u8, 64 << 10);
        var reader = f.reader(io, &.{});
        if (from > 0) try reader.seekTo(from);
        var headers: [fixed_headers.len + 3]std.http.Header = undefined;
        var body = try x.req.respondStreaming(&.{}, .{ .content_length = len, .respond_options = .{
            .status = status,
            .keep_alive = x.keep_alive,
            .extra_headers = headersOf(&headers, content_type, extra[0..n]),
        } });
        if (x.req.head.method == .HEAD) {
            try body.flush();
            return true;
        }
        var left = len;
        while (left > 0) {
            const got = try reader.interface.readSliceShort(buf[0..@intCast(@min(left, buf.len))]);
            if (got == 0) return error.FileShrank;
            try body.writer.writeAll(buf[0..got]);
            left -= got;
        }
        try body.end();
        return true;
    }

    fn keep(x: *Exchange) !void {
        if (x.origin) |o| if (!ourOrigin(o)) return x.plain(.forbidden, "bad origin");
        var line: []const u8 = "";
        if (x.keep_alive) {
            var body_buf: [256]u8 = undefined;
            const body = try x.req.readerExpectContinue(&body_buf);
            const got = try x.a.alloc(u8, max_keep + 1);
            line = got[0..try body.readSliceShort(got)];
            if (line.len > max_keep) {
                x.keep_alive = false;
                return x.plain(.payload_too_large, "too large");
            }
        }
        var out: std.ArrayList(u8) = .empty;
        var end = false;
        for (line) |c| {
            const nl = c == '\r' or c == '\n';
            if (!nl) try out.append(x.a, c) else if (!end) try out.append(x.a, ' ');
            end = nl;
        }
        var n: usize = @min(out.items.len, 400);
        // Do not cut inside a UTF-8 sequence.
        while (n > 0 and n < out.items.len and out.items[n] & 0xc0 == 0x80) n -= 1;
        x.s.say("boink dev: {s}\n", .{out.items[0..n]});
        return x.send(.no_content, "text/plain", "", &.{});
    }

    /// The body: `1` and the bytes, or `0` and why not. Only a page of this server has the `Origin`.
    fn answerAsk(x: *Exchange) !void {
        if (!ourOrigin(x.origin orelse "")) return x.plain(.forbidden, "bad origin");
        const target = x.req.head.target;
        const at = std.mem.indexOf(u8, target, "?n=") orelse return x.plain(.bad_request, "no number");
        const n = std.fmt.parseInt(u32, target[at + 3 ..], 10) catch return x.plain(.bad_request, "no number");
        const s = x.s;
        const waits = blk: {
            s.mutex.lockUncancelable(s.io);
            defer s.mutex.unlock(s.io);
            break :blk n != 0 and s.asked == n and s.answered == null;
        };
        // Nothing asked: the body is not read, so the connection ends.
        x.keep_alive = x.keep_alive and waits;
        if (!waits) return x.plain(.conflict, "nothing asked");
        var body_buf: [4096]u8 = undefined;
        const body = try x.req.readerExpectContinue(&body_buf);
        const got = body.allocRemaining(s.gpa, .limited(askm.max_answer)) catch |e| {
            x.keep_alive = false;
            return if (e == error.StreamTooLong) x.plain(.payload_too_large, "too large") else e;
        };
        defer s.gpa.free(got);
        if (got.len == 0) return x.plain(.bad_request, "empty");
        const rest = try s.gpa.dupe(u8, got[1..]);
        {
            s.mutex.lockUncancelable(s.io);
            defer s.mutex.unlock(s.io);
            if (s.asked == n and s.answered == null) {
                s.answered = if (got[0] == '1') .{ .good = rest } else .{ .bad = rest };
                s.changed.broadcast(s.io);
            } else s.gpa.free(rest);
        }
        return x.send(.no_content, "text/plain", "", &.{});
    }

    fn events(x: *Exchange) !void {
        const s = x.s;
        const io = s.io;
        x.keep_alive = false;
        var chunk_buf: [4096]u8 = undefined;
        var headers: [fixed_headers.len + 3]std.http.Header = undefined;
        var body = try x.req.respondStreaming(&chunk_buf, .{ .respond_options = .{
            .extra_headers = headersOf(&headers, "text/event-stream", &.{.{ .name = "connection", .value = "keep-alive" }}),
        } });
        // The connection has no next request.
        defer x.req.server.reader.state = .closing;
        if (x.req.head.method == .HEAD) return body.flush();
        // A page that goes is seen at once, not at the next write.
        var gone: std.atomic.Value(bool) = .init(false);
        var watcher = io.concurrent(watch, .{ s, x.stream, &gone }) catch null;
        defer if (watcher) |*w| w.cancel(io);
        var seen: u64 = 0;
        var first = true;
        while (!s.stopping.load(.seq_cst) and !gone.load(.seq_cst)) {
            var out: std.ArrayList(u8) = .empty;
            defer out.deinit(s.gpa);
            {
                s.mutex.lockUncancelable(io);
                defer s.mutex.unlock(io);
                if (!first) {
                    const deadline = (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(s.opts.ping_ms), .clock = .awake } }).toDeadline(io);
                    while (s.seq == seen and !s.stopping.load(.seq_cst) and !gone.load(.seq_cst)) {
                        s.changed.waitTimeout(io, &s.mutex, deadline) catch |e| switch (e) {
                            error.Timeout => break,
                            error.Canceled => return error.Canceled,
                        };
                    }
                }
                if (first or s.seq - seen > ring_len) {
                    // A new page, or one too far behind: the whole state.
                    const hello = try event(s.gpa, "hello", s.state);
                    defer s.gpa.free(hello);
                    try out.appendSlice(s.gpa, hello);
                    // A page that comes back must not run code of the game a second time for one yes.
                    if (s.asked != 0 and s.answered == null and !std.mem.startsWith(u8, s.asked_line, "step") and !std.mem.startsWith(u8, s.asked_line, "tape")) {
                        const again = try event(s.gpa, "ask", .{ .n = s.asked, .line = s.asked_line });
                        defer s.gpa.free(again);
                        try out.appendSlice(s.gpa, again);
                    }
                } else if (s.seq == seen) {
                    try out.appendSlice(s.gpa, ": ping\n\n");
                } else {
                    for (seen + 1..s.seq + 1) |k| try out.appendSlice(s.gpa, s.ring[k % ring_len]);
                }
                seen = s.seq;
                first = false;
            }
            // Written with the lock free: a slow page never holds the dev loop.
            try body.writer.writeAll(out.items);
            try body.writer.flush();
            try body.flush();
        }
    }

    fn watch(s: *Server, stream: Io.net.Stream, gone: *std.atomic.Value(bool)) void {
        var buf: [256]u8 = undefined;
        var reader = stream.reader(s.io, &buf);
        _ = reader.interface.discardRemaining() catch {};
        gone.store(true, .seq_cst);
        s.wake();
    }
};

fn headersOf(out: []std.http.Header, content_type: []const u8, extra: []const std.http.Header) []const std.http.Header {
    out[0] = .{ .name = "content-type", .value = content_type };
    @memcpy(out[1..][0..fixed_headers.len], &fixed_headers);
    var n: usize = 1 + fixed_headers.len;
    for (extra) |h| {
        out[n] = h;
        n += 1;
    }
    return out[0..n];
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

/// The decoded path of a request target, or null: not a path, a bad escape or UTF-8, `//`, NUL.
fn urlPath(a: std.mem.Allocator, target: []const u8) !?[]const u8 {
    const raw = target[0 .. std.mem.indexOfAny(u8, target, "?#") orelse target.len];
    if (raw.len == 0 or raw[0] != '/') return null;
    const out = try a.alloc(u8, raw.len);
    var n: usize = 0;
    var i: usize = 0;
    while (i < raw.len) : (n += 1) {
        if (raw[i] != '%') {
            out[n] = raw[i];
            i += 1;
            continue;
        }
        if (i + 3 > raw.len) return null;
        const hi = std.fmt.charToDigit(raw[i + 1], 16) catch return null;
        const lo = std.fmt.charToDigit(raw[i + 2], 16) catch return null;
        out[n] = hi * 16 + lo;
        i += 3;
    }
    const path = out[0..n];
    if (!std.unicode.utf8ValidateSlice(path) or std.mem.indexOfScalar(u8, path, 0) != null) return null;
    if (std.mem.startsWith(u8, path, "//")) return null;
    return path;
}

/// Whether a page of this server sent the request.
fn ourOrigin(origin: []const u8) bool {
    return std.mem.startsWith(u8, origin, "http://") and ourHost(origin["http://".len..]);
}

/// `name` or `name:port` where the name is this machine's loopback: any port, since a forward
/// (devcontainer, `ssh -L`) changes it, and DNS rebinding needs a foreign name.
fn ourHost(host: []const u8) bool {
    const end = if (std.mem.startsWith(u8, host, "["))
        (std.mem.indexOfScalar(u8, host, ']') orelse return false) + 1
    else
        std.mem.indexOfScalar(u8, host, ':') orelse host.len;
    const rest = host[end..];
    if (rest.len > 0) {
        if (rest.len < 2 or rest[0] != ':') return false;
        for (rest[1..]) |c| if (!std.ascii.isDigit(c)) return false;
    }
    for ([_][]const u8{ "127.0.0.1", "localhost", "[::1]" }) |name| {
        if (std.ascii.eqlIgnoreCase(host[0..end], name)) return true;
    }
    return false;
}

/// One segment of a file path under www/: nothing hidden, nothing that leaves the directory.
fn segmentOk(seg: []const u8, windows: bool) bool {
    if (seg.len == 0 or seg[0] == '.') return false;
    if (std.mem.indexOfAny(u8, seg, "\\:\x00") != null) return false;
    if (windows) {
        if (seg[seg.len - 1] == '.' or seg[seg.len - 1] == ' ') return false;
        const stem = std.mem.trimEnd(u8, seg[0 .. std.mem.indexOfScalar(u8, seg, '.') orelse seg.len], " ");
        for ([_][]const u8{ "CON", "PRN", "AUX", "NUL" }) |d| if (std.ascii.eqlIgnoreCase(stem, d)) return false;
        if (stem.len == 4 and stem[3] >= '1' and stem[3] <= '9' and
            (std.ascii.eqlIgnoreCase(stem[0..3], "COM") or std.ascii.eqlIgnoreCase(stem[0..3], "LPT"))) return false;
    }
    return true;
}

/// The file of www/ for the URL path `rest` (it starts with /), relative to www/, or null.
fn wwwPath(a: std.mem.Allocator, rest: []const u8, windows: bool) !?[]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, rest[1..], '/');
    while (it.next()) |seg| {
        if (!segmentOk(seg, windows)) return null;
        try parts.append(a, seg);
    }
    return try std.fs.path.join(a, parts.items);
}

/// The files of `pages/` that can answer the URL path `rest`, as static hosts look for them. Null: no name
/// of a page (export.zig `filePath`).
fn pageFile(a: std.mem.Allocator, rest: []const u8) !?[]const []const u8 {
    const path = std.mem.trimEnd(u8, rest[1..], "/");
    if (path.len == 0) return if (rest.len == 1) try a.dupe([]const u8, &.{"index.html"}) else null;
    // The two files that `boink build` writes for a page are one here.
    if (rest.len > path.len + 2) return null;
    var it = std.mem.splitScalar(u8, path, '/');
    while (it.next()) |seg| {
        if (seg.len == 0 or eql(seg, ".") or eql(seg, "..")) return null;
        for (seg) |c| if (c < 0x20 or c == 0x7f or c == '\\') return null;
    }
    const page = try std.fmt.allocPrint(a, "{s}.html", .{path});
    if (rest[rest.len - 1] == '/') return try a.dupe([]const u8, &.{page});
    if (std.mem.endsWith(u8, path, "/index.html")) return try a.dupe([]const u8, &.{ page, try std.fmt.allocPrint(a, "{s}.html", .{path[0 .. path.len - "/index.html".len]}) });
    return try a.dupe([]const u8, &.{ page, path });
}

fn hasExtension(path: []const u8) bool {
    const last = path[if (std.mem.lastIndexOfScalar(u8, path, '/')) |i| i + 1 else 0..];
    const dot = std.mem.lastIndexOfScalar(u8, last, '.') orelse return false;
    return dot > 0 and !eql(last, "..");
}

const mime_types = [_][2][]const u8{
    .{ "html", "text/html" },      .{ "css", "text/css" },          .{ "js", "text/javascript" },
    .{ "mjs", "text/javascript" }, .{ "json", "application/json" }, .{ "map", "application/json" },
    .{ "svg", "image/svg+xml" },   .{ "png", "image/png" },         .{ "jpg", "image/jpeg" },
    .{ "jpeg", "image/jpeg" },     .{ "gif", "image/gif" },         .{ "webp", "image/webp" },
    .{ "avif", "image/avif" },     .{ "ico", "image/x-icon" },      .{ "woff2", "font/woff2" },
    .{ "woff", "font/woff" },      .{ "ttf", "font/ttf" },          .{ "otf", "font/otf" },
    .{ "txt", "text/plain" },      .{ "csv", "text/csv" },          .{ "xml", "application/xml" },
    .{ "pdf", "application/pdf" }, .{ "wasm", "application/wasm" }, .{ "wgsl", "text/wgsl" },
    .{ "mp4", "video/mp4" },       .{ "webm", "video/webm" },       .{ "mp3", "audio/mpeg" },
    .{ "ogg", "audio/ogg" },       .{ "wav", "audio/wav" },
};

/// By the extension; a file with none is a text file (data such as `www/answer`).
pub fn mimeType(path: []const u8) []const u8 {
    const ext = std.fs.path.extension(path);
    if (ext.len == 0) return "text/plain";
    for (mime_types) |t| if (std.ascii.eqlIgnoreCase(ext[1..], t[0])) return t[1];
    return "application/octet-stream";
}

const Range = union(enum) { whole, unsatisfiable, part: struct { from: u64, len: u64 } };

/// One `bytes=` range; several ranges or a bad one give the whole file.
fn parseRange(value: []const u8, size: u64) Range {
    if (!std.mem.startsWith(u8, value, "bytes=")) return .whole;
    const spec = value["bytes=".len..];
    const dash = std.mem.indexOfScalar(u8, spec, '-') orelse return .whole;
    const first = spec[0..dash];
    const last = spec[dash + 1 ..];
    if (first.len == 0) {
        const n = std.fmt.parseInt(u64, last, 10) catch return .whole;
        if (n == 0 or size == 0) return .unsatisfiable;
        const len = @min(n, size);
        return .{ .part = .{ .from = size - len, .len = len } };
    }
    const from = std.fmt.parseInt(u64, first, 10) catch return .whole;
    const to = if (last.len == 0) std.math.maxInt(u64) else std.fmt.parseInt(u64, last, 10) catch return .whole;
    if (to < from) return .whole;
    if (from >= size) return .unsatisfiable;
    return .{ .part = .{ .from = from, .len = @min(to, size - 1) - from + 1 } };
}

/// One event of the stream: `value` as JSON on one line.
fn event(a: std.mem.Allocator, name: []const u8, value: anytype) ![]u8 {
    return std.fmt.allocPrint(a, "event: {s}\ndata: {f}\n\n", .{ name, std.json.fmt(value, .{}) });
}

/// A copy that JSON writes as a string: invalid UTF-8 is replaced.
fn text(a: std.mem.Allocator, t: []const u8) ![]u8 {
    if (std.unicode.utf8ValidateSlice(t)) return a.dupe(u8, t);
    return std.fmt.allocPrint(a, "{f}", .{std.unicode.fmtUtf8(t)});
}

/// roc's report without its colour codes (ESC [ ... m).
fn noColours(a: std.mem.Allocator, t: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    var i: usize = 0;
    while (i < t.len) {
        if (t[i] == 0x1b and i + 1 < t.len and t[i + 1] == '[') {
            var j = i + 2;
            while (j < t.len and (std.ascii.isDigit(t[j]) or t[j] == ';')) j += 1;
            if (j < t.len and t[j] == 'm') {
                i = j + 1;
                continue;
            }
        }
        try out.append(a, t[i]);
        i += 1;
    }
    return text(a, out.items);
}

// --- tests, over loopback ---------------------------------------------------------------------

const testing = std.testing;
const tio = testing.io;

/// A server on a free port with an empty build directory, as `boink dev` has before its
/// first build. The layout under the temporary directory: www/, out/, dir/, log.
const Fixture = struct {
    tmp: testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    log: Io.File,
    s: *Server,

    fn init(f: *Fixture, ping_ms: u32) !void {
        f.tmp = testing.tmpDir(.{});
        f.arena = .init(testing.allocator);
        try f.tmp.dir.createDirPath(tio, "www");
        try f.tmp.dir.createDirPath(tio, "out");
        try f.tmp.dir.createDirPath(tio, "dir");
        f.log = try f.tmp.dir.createFile(tio, "log", .{ .read = true });
        f.s = try Server.start(testing.allocator, tio, .{
            .port = 0,
            .www = try f.path("www"),
            .out = try f.path("out"),
            .dir = try f.path("dir"),
            .ping_ms = ping_ms,
            .log = f.log,
        });
    }

    fn deinit(f: *Fixture) void {
        f.s.stop();
        f.log.close(tio);
        f.arena.deinit();
        f.tmp.cleanup();
    }

    fn path(f: *Fixture, sub: []const u8) ![]const u8 {
        return std.fmt.allocPrint(f.arena.allocator(), ".zig-cache/tmp/{s}/{s}", .{ f.tmp.sub_path, sub });
    }

    fn write(f: *Fixture, sub: []const u8, data: []const u8) !void {
        if (std.fs.path.dirnamePosix(sub)) |d| try f.tmp.dir.createDirPath(tio, d);
        try f.tmp.dir.writeFile(tio, .{ .sub_path = sub, .data = data });
    }

    fn logText(f: *Fixture) ![]const u8 {
        return f.tmp.dir.readFileAlloc(tio, "log", f.arena.allocator(), .limited(1 << 16));
    }

    fn connect(f: *Fixture) !Io.net.Stream {
        const address = try Io.net.IpAddress.parseIp4("127.0.0.1", f.s.port());
        return address.connect(tio, .{ .mode = .stream });
    }

    /// Send `request` as it is and read all of the answer.
    fn raw(f: *Fixture, request: []const u8) !Reply {
        const stream = try f.connect();
        defer stream.close(tio);
        var wbuf: [1024]u8 = undefined;
        var w = stream.writer(tio, &wbuf);
        try w.interface.writeAll(request);
        try w.interface.flush();
        var rbuf: [1024]u8 = undefined;
        var r = stream.reader(tio, &rbuf);
        const all = try r.interface.allocRemaining(f.arena.allocator(), .limited(1 << 20));
        const split = std.mem.indexOf(u8, all, "\r\n\r\n") orelse return error.NoHead;
        return .{ .head = all[0 .. split + 2], .body = all[split + 4 ..], .status = try std.fmt.parseInt(u16, all[9..12], 10) };
    }

    /// `method path` with this server's Host and the extra header lines.
    fn req(f: *Fixture, method: []const u8, url: []const u8, extra: []const u8) !Reply {
        return f.raw(try std.fmt.allocPrint(f.arena.allocator(), "{s} {s} HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\nConnection: close\r\n{s}\r\n", .{ method, url, f.s.port(), extra }));
    }

    fn get(f: *Fixture, url: []const u8) !Reply {
        return f.req("GET", url, "");
    }

    fn host(f: *Fixture, value: []const u8) !u16 {
        return (try f.raw(try std.fmt.allocPrint(f.arena.allocator(), "GET / HTTP/1.1\r\nHost: {s}\r\nConnection: close\r\n\r\n", .{value}))).status;
    }
};

const Reply = struct {
    head: []const u8,
    body: []const u8,
    status: u16,

    fn has(r: Reply, line: []const u8) bool {
        var it = std.mem.splitSequence(u8, r.head, "\r\n");
        while (it.next()) |l| if (std.ascii.eqlIgnoreCase(l, line)) return true;
        return false;
    }
};

fn contains(hay: []const u8, needle: []const u8) bool {
    return std.mem.indexOf(u8, hay, needle) != null;
}

/// A page's event stream.
const Events = struct {
    stream: Io.net.Stream,
    rbuf: [4096]u8 = undefined,
    r: Io.net.Stream.Reader = undefined,
    text: std.ArrayList(u8) = .empty,
    taken: usize = 0,

    fn open(e: *Events, f: *Fixture) !void {
        e.* = .{ .stream = try f.connect() };
        var wbuf: [256]u8 = undefined;
        var w = e.stream.writer(tio, &wbuf);
        try w.interface.print("GET /__boink/events HTTP/1.1\r\nHost: localhost:{d}\r\n\r\n", .{f.s.port()});
        try w.interface.flush();
        e.r = e.stream.reader(tio, &e.rbuf);
        var status = true;
        while (true) {
            const line = try e.r.interface.takeDelimiterInclusive('\n');
            if (status) try testing.expectEqualStrings("HTTP/1.1 200 OK\r\n", line);
            status = false;
            if (eql(line, "\r\n")) break;
        }
    }

    fn close(e: *Events) void {
        e.text.deinit(testing.allocator);
        e.stream.close(tio);
    }

    /// The next event or comment, without its blank line. Valid until the next call.
    fn next(e: *Events) ![]const u8 {
        while (true) {
            if (std.mem.indexOfPos(u8, e.text.items, e.taken, "\n\n")) |end| {
                const frame = e.text.items[e.taken..end];
                e.taken = end + 2;
                return frame;
            }
            // The line end after a chunk may come with the next chunk.
            const size_line = std.mem.trimEnd(u8, try e.r.interface.takeDelimiterInclusive('\n'), "\r\n");
            if (size_line.len == 0) continue;
            const size = try std.fmt.parseInt(usize, size_line, 16);
            if (size == 0) return error.EndOfStream;
            try e.r.interface.appendExact(testing.allocator, &e.text, size);
        }
    }
};

test "before the first build: the building page, bad URLs, and the server runs on" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    for ([_][]const u8{ "/", "/index.html", "/about" }) |p| {
        const r = try f.get(p);
        try testing.expectEqual(200, r.status);
        try testing.expect(contains(r.body, "boink dev: building"));
        try testing.expect(contains(r.body, "src=\"/__boink/dev.js?build=0\""));
        try testing.expect(r.has("content-type: text/html") and r.has("cache-control: no-store") and r.has("x-content-type-options: nosniff"));
    }
    try testing.expectEqual(404, (try f.get("/_boink/app.wasm")).status);
    for ([_][]const u8{ "/%E0", "/a%", "//", "/%2f", "/a%00", "/%zz" }) |p| try testing.expectEqual(400, (try f.get(p)).status);
    try f.s.post(.{ .fail = "no" });
    try testing.expect(contains((try f.get("/")).body, "boink dev: building"));
    try f.write("out/site/index.html", "<body><div id=\"app\"></div></body>");
    try f.s.post(.{ .reload = .{ .build = 2, .nokeep = "" } });
    const r = try f.get("/");
    try testing.expectEqual(200, r.status);
    try testing.expectEqualStrings("<body><div id=\"app\"></div><script type=\"module\" src=\"/__boink/dev.js?build=2\"></script>\n</body>", r.body);
    // A good build whose shell has gone is no "building" page.
    try f.tmp.dir.deleteFile(tio, "out/site/index.html");
    try testing.expectEqual(404, (try f.get("/")).status);
}

test "the base path" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("out/site/base", "/docs\n");
    try f.write("out/site/index.html", "shell");
    try f.write("www/style.css", "a{}");
    const r = try f.get("/");
    try testing.expectEqual(302, r.status);
    try testing.expect(r.has("location: /docs/"));
    for ([_][]const u8{ "/docs", "/docs/", "/docs/about" }) |p| try testing.expect(std.mem.startsWith(u8, (try f.get(p)).body, "shell<script"));
    try testing.expectEqualStrings("a{}", (try f.get("/docs/style.css?v=1")).body);
    for ([_][]const u8{ "/style.css", "/about", "/docsx" }) |p| try testing.expectEqual(404, (try f.get(p)).status);
}

test "files of www/, with their types, and the history fallback" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("out/site/index.html", "shell");
    try f.write("www/img/deep/a.PNG", "png");
    try f.write("www/answer", "42");
    try f.write("www/x.bin", "b");
    try f.write("www/a b.txt", "space");
    const png = try f.get("/img/deep/a.PNG");
    try testing.expectEqualStrings("png", png.body);
    try testing.expect(png.has("content-type: image/png") and png.has("accept-ranges: bytes"));
    try testing.expect((try f.get("/answer")).has("content-type: text/plain"));
    try testing.expect((try f.get("/x.bin")).has("content-type: application/octet-stream"));
    try testing.expectEqualStrings("space", (try f.get("/a%20b.txt")).body);
    // A route of the page, also below a directory of www/; never a listing.
    for ([_][]const u8{ "/about", "/img", "/about/", "/a.b/c" }) |p| {
        const r = try f.get(p);
        try testing.expectEqual(200, r.status);
        try testing.expect(std.mem.startsWith(u8, r.body, "shell"));
    }
    try testing.expectEqual(404, (try f.get("/nope.css")).status);
    try testing.expectEqual(404, (try f.req("POST", "/about", "Content-Length: 0\r\n")).status);
    const head = try f.req("HEAD", "/answer", "");
    try testing.expectEqual(200, head.status);
    try testing.expect(head.has("content-length: 2"));
    try testing.expectEqualStrings("", head.body);
    const page = try f.req("HEAD", "/", "");
    try testing.expectEqualStrings("", page.body);
    // The icon of the app, else the boink logo that the build wrote, else 404.
    try testing.expectEqual(404, (try f.get("/favicon.svg")).status);
    try f.write("out/site/favicon.svg", "boink");
    const icon = try f.get("/favicon.svg");
    try testing.expectEqualStrings("boink", icon.body);
    try testing.expect(icon.has("content-type: image/svg+xml"));
    try f.write("www/favicon.svg", "own");
    try testing.expectEqualStrings("own", (try f.get("/favicon.svg")).body);
}

test "the assets of the app and of its plugins, and the wasm files of an add-on" {
    var f: Fixture = undefined;
    try f.init(1000);
    defer f.deinit();
    try f.write("assets/a.ogg", "app");
    try f.write("assets/.env.txt", "secret");
    try f.write("secret.txt", "secret");
    // boink writes the assets of plugins beside the build directory of the host.
    f.s.stop();
    f.s = try Server.start(testing.allocator, tio, .{ .port = 0, .www = try f.path("www"), .out = try f.path("built/app/web"), .dir = try f.path("dir"), .ping_ms = 1000, .log = f.log });
    try f.write("built/app/assets/c.pack", "plugin");
    try f.write("www/assets/img/b.png", "www");
    try f.write("built/app.live/assets/Yard.rows", "value");
    try f.write("dir/audio.mixer.wasm", "mixer");
    try testing.expectEqualStrings("app", (try f.get("/assets/a.ogg")).body);
    try testing.expectEqualStrings("www", (try f.get("/assets/img/b.png")).body);
    try testing.expectEqualStrings("plugin", (try f.get("/assets/c.pack")).body);
    try testing.expectEqualStrings("value", (try f.get("/assets/Yard.rows")).body);
    try testing.expectEqualStrings("mixer", (try f.get("/_boink/audio.mixer.wasm")).body);
    for ([_][]const u8{ "/assets/.env.txt", "/assets/none.ogg", "/assets/../secret.txt", "/_boink/audio.other.wasm" }) |url|
        try testing.expectEqual(404, (try f.get(url)).status);
}

test "the files of npm packages, and the stylesheets of www/ that name one" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("www/app.css", "as written");
    try f.write("www/own.css", "own");
    try f.write("out/site/packages/app.css", "with URLs");
    try f.write("out/site/packages/_boink/sun.12345678.svg", "sun");
    try f.write("out/site/packages/_boink/.hidden", "no");
    const sun = try f.get("/_boink/sun.12345678.svg");
    try testing.expectEqualStrings("sun", sun.body);
    try testing.expect(sun.has("content-type: image/svg+xml"));
    try testing.expectEqualStrings("with URLs", (try f.get("/app.css")).body);
    try testing.expectEqualStrings("own", (try f.get("/own.css")).body);
    for ([_][]const u8{ "/_boink/none.svg", "/_boink/.hidden", "/_boink/..%2fapp.css", "/_boink/../packages/app.css", "/_boink/x/sun.12345678.svg", "/packages/app.css" }) |p| try testing.expectEqual(404, (try f.get(p)).status);
}

test "exported pages: a file for each URL, else 404.html with 404" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("out/site/base", "/site\n");
    try f.write("out/site/index.html", "shell");
    try f.write("out/site/pages/index.html", "<p>home</p><xmp></body></xmp></body>");
    try f.write("out/site/pages/docs/a b.html", "doc</body>");
    try f.write("out/site/pages/404.html", "lost</body>");
    try f.write("out/site/pages/sitemap.xml", "<map/>");
    try f.write("out/site/secret.html", "secret");
    try f.write("www/style.css", "a{}");
    try f.s.post(.{ .reload = .{ .build = 3, .nokeep = "" } });
    const tag = "<script type=\"module\" src=\"/__boink/dev.js?build=3\"></script>\n</body>";
    for ([_][]const u8{ "/site", "/site/", "/site/index.html" }) |p| {
        const r = try f.get(p);
        try testing.expectEqual(200, r.status);
        // At the end of the shell, not at the raw text of the page.
        try testing.expectEqualStrings("<p>home</p><xmp></body></xmp>" ++ tag, r.body);
    }
    for ([_][]const u8{ "/site/docs/a%20b", "/site/docs/a%20b/", "/site/docs/a%20b.html", "/site/docs/a%20b/index.html" }) |p| {
        const r = try f.get(p);
        try testing.expectEqual(200, r.status);
        try testing.expectEqualStrings("doc" ++ tag, r.body);
        try testing.expect(r.has("content-type: text/html"));
    }
    for ([_][]const u8{ "/site/docs", "/site/nope", "/site/nope.css", "/site/docs/../../secret", "/site/%2e%2e/secret", "/site/docs//a%20b" }) |p| {
        const r = try f.get(p);
        try testing.expectEqual(404, r.status);
        try testing.expectEqualStrings("lost" ++ tag, r.body);
    }
    const map = try f.get("/site/sitemap.xml");
    try testing.expectEqualStrings("<map/>", map.body);
    try testing.expectEqualStrings("a{}", (try f.get("/site/style.css")).body);
    // The page says how new it is.
    try f.s.post(.pages);
    try testing.expect(contains((try f.get("/site/docs/a%20b")).body, "dev.js?build=3&pages=1\""));
}

test "no path leaves www/ or names a hidden file" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("secret.txt", "secret");
    try f.write("www/.env.txt", "secret");
    try f.write("www/sub/ok.txt", "ok");
    if (builtin.os.tag != .windows) {
        try f.write("www/a\\b.txt", "secret");
        try f.write("www/c:d.txt", "secret");
    }
    for ([_][]const u8{ "/..%2fsecret.txt", "/%2e%2e/secret.txt", "/sub/%2e%2e/%2e%2e/secret.txt", "/.env.txt", "/a%5cb.txt", "/sub%5c..%5c..%5csecret.txt", "/c:d.txt", "/sub//ok.txt" }) |p| {
        const r = try f.get(p);
        try testing.expectEqual(404, r.status);
        try testing.expect(!contains(r.body, "secret"));
    }
}

test "the segment rule" {
    for ([_][]const u8{ "", ".", "..", ".x", "a\\b", "a\\..\\x", "c:", "a\x00" }) |s| try testing.expect(!segmentOk(s, false));
    for ([_][]const u8{ "a", "a..b", "con", "a.", "a " }) |s| try testing.expect(segmentOk(s, false));
    for ([_][]const u8{ "con", "CON", "Prn.txt", "aux", "nul .c", "com1", "LPT9.js", "a.", "a " }) |s| try testing.expect(!segmentOk(s, true));
    for ([_][]const u8{ "a", "console", "com10", "com0", "lpt" }) |s| try testing.expect(segmentOk(s, true));
}

test "only a loopback Host, on any port" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    const a = f.arena.allocator();
    const p = f.s.port();
    for ([_][]const u8{ "127.0.0.1", "localhost", "LocalHost", "[::1]" }) |h| {
        for ([_][]const u8{ try std.fmt.allocPrint(a, "{s}:{d}", .{ h, p }), try std.fmt.allocPrint(a, "{s}:{d}", .{ h, p +% 1 }), h }) |v|
            try testing.expectEqual(200, try f.host(v));
    }
    for ([_][]const u8{ "evil.test", "localhost.evil.test", "127.0.0.1.evil.test", "localhostx", "evil.test:80", "localhost.", "localhost:x", "localhost:", "localhost:1@evil.test", "[::1]evil.test", "[::1", "::1", "" }) |h|
        try testing.expectEqual(403, try f.host(h));
    try testing.expectEqual(403, try f.host(try std.fmt.allocPrint(a, "evil.test:{d}", .{p})));
    try testing.expectEqual(403, (try f.raw("GET / HTTP/1.1\r\nConnection: close\r\n\r\n")).status);
}

test "runtime.js gets the keep line; the add-ons, the boot and dev.js" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("dir/runtime.js", "a\n" ++ start_line ++ "z\n");
    try f.write("dir/router.js", "router");
    try f.write("dir/dev-client.js", "client");
    try f.write("dir/other.js", "other");
    try f.write("out/site/_boink/boot.js", "boot");
    const r = try f.get("/_boink/runtime.js");
    try testing.expectEqualStrings("a\n" ++ keep_put ++ start_line ++ "z\n", r.body);
    try testing.expect(r.has("content-type: text/javascript"));
    try testing.expectEqualStrings("router", (try f.get("/_boink/router.js")).body);
    // A component of the app, by its name and a version.
    try f.write("out/site/_boink/js/Chart.js", "chart");
    try testing.expectEqualStrings("chart", (try f.get("/_boink/js/Chart.js?v=12ab34cd")).body);
    try f.write("out/site/_boink/js/Chart.css", "css");
    try testing.expect((try f.get("/_boink/js/Chart.css")).has("content-type: text/css"));
    try f.write("out/site/_boink/js/.x", "hidden");
    try f.write("out/site/_boink/js/a/b.js", "deep");
    for ([_][]const u8{ "/_boink/js/None.js", "/_boink/js/%2e%2e/boot.js", "/_boink/js/..%2fboot.js", "/_boink/js/boot.js", "/_boink/js/.x", "/_boink/js/a/b.js", "/_boink/js/" }) |p| try testing.expectEqual(404, (try f.get(p)).status);
    try testing.expectEqualStrings("client", (try f.get("/__boink/dev.js?build=0")).body);
    try testing.expectEqualStrings("boot", (try f.get("/_boink/boot.js")).body);
    for ([_][]const u8{ "/_boink/other.js", "/_boink/gpu.js", "/_boink/nope" }) |p| try testing.expectEqual(404, (try f.get(p)).status);
    try testing.expectEqualStrings("", try f.logText());
    const crlf = "a\r\n" ++ start_line[0 .. start_line.len - 1] ++ "\r\nz\r\n";
    try f.write("dir/runtime.js", crlf);
    try testing.expectEqualStrings("a\r\n" ++ keep_put ++ crlf[3..], (try f.get("/_boink/runtime.js")).body);
    try f.write("dir/runtime.js", "no start");
    for (0..2) |_| try testing.expectEqualStrings("no start", (try f.get("/_boink/runtime.js")).body);
    try testing.expectEqualStrings("boink dev: runtime.js has no start line: update devserve.zig (the model is not kept)\n", try f.logText());
}

test "before the server directory is known" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    f.s.dir = null;
    for ([_][]const u8{ "/__boink/dev.js", "/_boink/runtime.js", "/_boink/router.js" }) |p| try testing.expectEqual(503, (try f.get(p)).status);
    try testing.expectEqual(200, (try f.get("/")).status);
    try f.write("dir2/dev-client.js", "client");
    f.s.setDir(try f.path("dir2"));
    try testing.expectEqualStrings("client", (try f.get("/__boink/dev.js")).body);
}

test "byte ranges of www/ files and app.wasm" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("www/v.mp4", "0123456789");
    try f.write("out/app.wasm", "wasm-bytes");
    const cases = [_]struct { []const u8, u16, []const u8, []const u8 }{
        .{ "bytes=2-4", 206, "234", "content-range: bytes 2-4/10" },
        .{ "bytes=7-", 206, "789", "content-range: bytes 7-9/10" },
        .{ "bytes=-3", 206, "789", "content-range: bytes 7-9/10" },
        .{ "bytes=8-99", 206, "89", "content-range: bytes 8-9/10" },
        .{ "bytes=10-", 416, "range not satisfiable", "content-range: bytes */10" },
        .{ "bytes=0-1,4-5", 200, "0123456789", "content-length: 10" },
        .{ "bytes=4-2", 200, "0123456789", "content-length: 10" },
    };
    for (cases) |c| {
        const r = try f.req("GET", "/v.mp4", try std.fmt.allocPrint(f.arena.allocator(), "Range: {s}\r\n", .{c[0]}));
        try testing.expectEqual(c[1], r.status);
        try testing.expectEqualStrings(c[2], r.body);
        try testing.expect(r.has(c[3]));
    }
    const w = try f.req("GET", "/_boink/app.wasm", "Range: bytes=0-3\r\n");
    try testing.expectEqual(206, w.status);
    try testing.expectEqualStrings("wasm", w.body);
    try testing.expect(w.has("content-type: application/wasm"));
}

test "a large file, and two requests on one connection" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    const big = try f.arena.allocator().alloc(u8, 300_000);
    for (big, 0..) |*b, i| b.* = @truncate(i *% 31);
    try f.write("www/big.bin", big);
    try testing.expectEqualSlices(u8, big, (try f.get("/big.bin")).body);
    try f.write("www/a.txt", "one");
    const two = try f.raw(try std.fmt.allocPrint(f.arena.allocator(), "GET /a.txt HTTP/1.1\r\nHost: localhost:{d}\r\n\r\nGET /a.txt HTTP/1.1\r\nHost: localhost:{d}\r\nConnection: close\r\n\r\n", .{ f.s.port(), f.s.port() }));
    try testing.expect(std.mem.startsWith(u8, two.body, "oneHTTP/1.1 200 OK"));
    try testing.expect(std.mem.endsWith(u8, two.body, "one"));
}

test "the keep line of a page" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    const origin = try std.fmt.allocPrint(f.arena.allocator(), "Origin: http://127.0.0.1:{d}\r\nContent-Length: 16\r\n\r\nkept\r\n\n(3 bytes)", .{f.s.port()});
    const r = try f.raw(try std.fmt.allocPrint(f.arena.allocator(), "POST /__boink/keep HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\nConnection: close\r\n{s}", .{ f.s.port(), origin }));
    try testing.expectEqual(204, r.status);
    try testing.expectEqualStrings("boink dev: kept (3 bytes)\n", try f.logText());
    for ([_][]const u8{ "Origin: http://evil.test\r\n", "Origin: http://localhost.evil.test:80\r\n", "Origin: https://localhost\r\n", "Origin: null\r\n" }) |o| {
        const extra = try std.fmt.allocPrint(f.arena.allocator(), "{s}Content-Length: 0\r\n", .{o});
        try testing.expectEqual(403, (try f.req("POST", "/__boink/keep", extra)).status);
    }
    const long = try std.fmt.allocPrint(f.arena.allocator(), "POST /__boink/keep HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\nContent-Length: 4097\r\n\r\n{s}", .{ f.s.port(), @as([4097]u8, @splat('x')) });
    try testing.expectEqual(413, (try f.raw(long)).status);
    // A forwarded port changes the Origin's port only.
    try testing.expectEqual(204, (try f.req("POST", "/__boink/keep", "Origin: http://localhost:1\r\nContent-Length: 0\r\n")).status);
    // No length: no body to read, and the connection ends.
    try testing.expectEqual(204, (try f.req("POST", "/__boink/keep", "")).status);
    try testing.expectEqual(404, (try f.req("PUT", "/a", "")).status);
    try testing.expectEqualStrings("boink dev: kept (3 bytes)\nboink dev: \nboink dev: \n", try f.logText());
}

test "hello holds the current state" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    const hello = struct {
        fn check(fx: *Fixture, want: []const u8) !void {
            var e: Events = undefined;
            try e.open(fx);
            defer e.close();
            try testing.expectEqualStrings(want, try e.next());
        }
    }.check;
    try hello(&f, "event: hello\ndata: {\"build\":0,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":0}");
    try f.s.post(.{ .reload = .{ .build = 5, .nokeep = "why" } });
    try hello(&f, "event: hello\ndata: {\"build\":5,\"error\":\"\",\"specs\":null,\"nokeep\":\"why\",\"pages\":0}");
    try f.s.post(.{ .fail = "\x1b[1;31mbad\x1b[0m\nline" });
    try hello(&f, "event: hello\ndata: {\"build\":5,\"error\":\"bad\\nline\",\"specs\":null,\"nokeep\":\"why\",\"pages\":0}");
    try f.s.post(.{ .specs = .{ .build = 5, .seq = 1, .data = "d" } });
    try hello(&f, "event: hello\ndata: {\"build\":5,\"error\":\"\",\"specs\":{\"build\":5,\"seq\":1,\"data\":\"d\"},\"nokeep\":\"why\",\"pages\":0}");
    // A file of www/ changed: the page loads the same build again and keeps its markup.
    try f.s.post(.{ .reload = .{ .build = 5, .nokeep = "why" } });
    try hello(&f, "event: hello\ndata: {\"build\":5,\"error\":\"\",\"specs\":{\"build\":5,\"seq\":1,\"data\":\"d\"},\"nokeep\":\"why\",\"pages\":0}");
    try f.s.post(.{ .fail = "again" });
    try f.s.post(.{ .reload = .{ .build = 6, .nokeep = "" } });
    try hello(&f, "event: hello\ndata: {\"build\":6,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":0}");
    // Static export: new pages of the same app end an error and keep the build.
    try f.s.post(.{ .fail = "again" });
    try f.s.post(.pages);
    try f.s.post(.pages);
    try hello(&f, "event: hello\ndata: {\"build\":6,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":2}");
    // Assets: the report goes, and the build stays.
    try f.s.post(.{ .fail = "again" });
    try f.s.post(.mended);
    try hello(&f, "event: hello\ndata: {\"build\":6,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":2}");
}

test "events reach every page, in order" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    var a: Events = undefined;
    var b: Events = undefined;
    try a.open(&f);
    defer a.close();
    try b.open(&f);
    defer b.close();
    _ = try a.next();
    _ = try b.next();
    try f.s.post(.{ .reload = .{ .build = 1, .nokeep = "" } });
    try f.s.post(.{ .fail = "no" });
    const big: [20000]u8 = @splat('s');
    try f.s.post(.{ .specs = .{ .build = 1, .seq = 2, .data = &big } });
    try f.s.post(.pages);
    try f.s.post(.{ .assets = &.{ "a.pack", "deep/b \"c\".png" } });
    try f.s.post(.mended);
    for ([_]*Events{ &a, &b }) |e| {
        try testing.expectEqualStrings("event: reload\ndata: {\"build\":1,\"nokeep\":\"\"}", try e.next());
        try testing.expectEqualStrings("event: fail\ndata: {\"text\":\"no\"}", try e.next());
        try testing.expectEqualStrings("event: specs\ndata: {\"build\":1,\"seq\":2,\"data\":\"" ++ big ++ "\"}", try e.next());
        try testing.expectEqualStrings("event: pages\ndata: {\"pages\":1}", try e.next());
        try testing.expectEqualStrings("event: assets\ndata: {\"paths\":[\"a.pack\",\"deep/b \\\"c\\\".png\"]}", try e.next());
        try testing.expectEqualStrings("event: mended\ndata: {}", try e.next());
    }
}

test "a page too far behind gets hello again" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    var e: Events = undefined;
    try e.open(&f);
    defer e.close();
    _ = try e.next();
    {
        f.s.mutex.lockUncancelable(tio);
        defer f.s.mutex.unlock(tio);
        for (1..ring_len + 2) |n| try f.s.postLocked(.{ .reload = .{ .build = @intCast(n), .nokeep = "" } });
    }
    try testing.expectEqualStrings("event: hello\ndata: {\"build\":65,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":0}", try e.next());
}

test "the ping, and a page that goes frees its connection" {
    var f: Fixture = undefined;
    try f.init(20);
    defer f.deinit();
    var e: Events = undefined;
    try e.open(&f);
    _ = try e.next();
    try testing.expectEqualStrings(": ping", try e.next());
    try testing.expectEqualStrings(": ping", try e.next());
    e.close();
    var g: Fixture = undefined;
    try g.init(60_000);
    defer g.deinit();
    var page: Events = undefined;
    try page.open(&g);
    _ = try page.next();
    try testing.expectEqual(1, g.s.conns.load(.seq_cst));
    page.close();
    for (0..500) |_| {
        if (g.s.conns.load(.seq_cst) == 0) break;
        try tio.sleep(.fromMilliseconds(10), .awake);
    }
    try testing.expectEqual(0, g.s.conns.load(.seq_cst));
}

test "an event reaches a page in a few milliseconds" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    var e: Events = undefined;
    try e.open(&f);
    defer e.close();
    _ = try e.next();
    var times: [100]i96 = undefined;
    for (&times, 0..) |*t, n| {
        const before = Io.Clock.awake.now(tio).toNanoseconds();
        try f.s.post(.{ .specs = .{ .build = 1, .seq = @intCast(n), .data = &@as([2000]u8, @splat('d')) } });
        _ = try e.next();
        t.* = Io.Clock.awake.now(tio).toNanoseconds() - before;
    }
    std.mem.sort(i96, &times, {}, std.sort.asc(i96));
    try testing.expect(times[50] < 5 * std.time.ns_per_ms);
    // The design's 50 ms is for a quiet machine; the gate runs builds beside this test.
    try testing.expect(times[99] < 500 * std.time.ns_per_ms);
}

test "at most 64 connections, a head of at most 16 KiB, and stop with open pages" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    const long = try f.req("GET", "/", &("X: ".* ++ @as([max_head]u8, @splat('y')) ++ "\r\n".*));
    try testing.expectEqual(431, long.status);
    var open: [max_connections]Io.net.Stream = undefined;
    var n: usize = 0;
    defer for (open[0..n]) |s| s.close(tio);
    // The connection of the request above may still be ending.
    for (0..500) |_| {
        if (f.s.conns.load(.seq_cst) == 0) break;
        try tio.sleep(.fromMilliseconds(10), .awake);
    }
    while (n < open.len) : (n += 1) open[n] = try f.connect();
    const extra = try f.connect();
    defer extra.close(tio);
    var buf: [256]u8 = undefined;
    var r = extra.reader(tio, &buf);
    try testing.expectEqualStrings("HTTP/1.1 503 Service Unavailable\r\n", try r.interface.takeDelimiterInclusive('\n'));
    // `deinit` stops the server with these still open.
}

test "a range of ports: the next free one, and an error at its end" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    const taken = f.s.port();
    // `taken` is a port the system picked: the ports after it are free, or the range skips them.
    const opts: Options = .{ .port = taken, .www = "w", .out = "o" };
    try testing.expectError(error.AddressInUse, Server.startRange(testing.allocator, tio, opts, 1));
    const next = try Server.startRange(testing.allocator, tio, opts, 20);
    defer next.stop();
    try testing.expect(next.port() > taken and next.port() - taken < 20);
}

test "a port in use is refused; a stopped server's port is free again" {
    var f: Fixture = undefined;
    try f.init(15_000);
    const port = f.s.port();
    const opts: Options = .{ .port = port, .www = "w", .out = "o" };
    try testing.expectError(error.AddressInUse, Server.start(testing.allocator, tio, opts));
    // A page is open when the server stops, so the port is left with an old connection.
    var e: Events = undefined;
    try e.open(&f);
    _ = try e.next();
    f.deinit();
    defer e.close();
    const again = try Server.start(testing.allocator, tio, opts);
    again.stop();
}

test "ask: only a page of this server answers, once, and only what was asked" {
    var f: Fixture = undefined;
    try f.init(1000);
    defer f.deinit();
    const a = f.arena.allocator();
    const ours = try std.fmt.allocPrint(a, "Origin: http://127.0.0.1:{d}\r\nContent-Length: 3\r\n\r\n1hi", .{f.s.port()});
    const post_it = struct {
        fn of(g: *Fixture, n: u32, rest: []const u8) !u16 {
            return (try g.raw(try std.fmt.allocPrint(g.arena.allocator(), "POST /__boink/answer?n={d} HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\nConnection: close\r\n{s}", .{ n, g.s.port(), rest }))).status;
        }
    }.of;
    try testing.expectEqual(409, try post_it(&f, 7, ours));
    // Its own memory: the main task uses that of the fixture.
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    var asked = try tio.concurrent(Server.ask, .{ f.s, arena.allocator(), 7, "state", 5000 });
    defer _ = asked.cancel(tio) catch {};
    while (blk: {
        f.s.mutex.lockUncancelable(tio);
        defer f.s.mutex.unlock(tio);
        break :blk f.s.asked != 7;
    }) try tio.sleep(.fromMilliseconds(1), .awake);
    for ([_][]const u8{ "", "Origin: http://evil.test\r\n", "Origin: null\r\n" }) |o|
        try testing.expectEqual(403, try post_it(&f, 7, try std.fmt.allocPrint(a, "{s}Content-Length: 3\r\n\r\n1no", .{o})));
    try testing.expectEqual(409, try post_it(&f, 6, ours));
    try testing.expectEqual(204, try post_it(&f, 7, ours));
    try testing.expectEqualStrings("hi", (try asked.await(tio)).good);
    try testing.expectEqual(409, try post_it(&f, 7, ours));
    try testing.expectEqualStrings("no page gave an answer: open the page, and keep its tab in front", (try f.s.ask(a, 8, "state", 10)).bad);
}
