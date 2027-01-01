//! The web dev server of `boink dev` (docs/TEMPLATES_DESIGN.md 12.1, D1), inside the boink
//! process: HTTP/1.1 on 127.0.0.1 only, one concurrent `Io` task to accept and one per connection.
//!
//! | Request                              | Answer                                                     |
//! |--------------------------------------|------------------------------------------------------------|
//! | `GET /__boink/events`                | the event stream (SSE): `hello`, then `reload`, `fail`, `specs`, `pages`, `css`, `assets`, `mended`, `server` |
//! | `POST /__boink/keep`                 | the page's keep line, printed on the log; 204              |
//! | `POST /__boink/answer?n=N`           | the page's answer to event `ask` N (`boink ask`, ask.zig); 204 |
//! | `GET /__boink/dev.js`                | `dev-client.js` of the server directory                    |
//! | `/`, when the base is not `/`        | 302 to the base                                            |
//! | `<base>/`, `<base>/index.html`       | the shell of `<out>/site/` with the dev client, or "building" |
//! | `<base>/_boink/runtime.js`           | the server directory's runtime.js with the keep line       |
//! | `<base>/_boink/game.js`              | the same with the hooks of `boink ask pause` and `step`    |
//! | `<base>/_boink/boot.js`, `app.wasm`  | `<out>/site/_boink/boot.js`, `<out>/app.wasm`              |
//! | `<base>/_boink/js/<file>`            | `<out>/site/_boink/js/<file>`: the components of the app   |
//! | `<base>/_boink/js/<key>/<file>`      | the same, of the package `<key>` (`a/b` when nested; jsfile.zig) |
//! | `<base>/_boink/js/fx-modules/<file>` | the same, the effect modules (`fx-modules/<key>/<file>`)   |
//! | `<base>/_boink/css/[<key>/]<file>`   | `<out>/site/_boink/css/...`: the component stylesheets     |
//! | `<base>/_boink/<add-on>.js`          | the server directory's add-on (site.zig `addon_names`)     |
//! | `<base>/assets/<path>`               | a file of the app's assets/, or of the assets that its plugins made |
//! | `<base>/_boink/<file>`               | `<out>/site/packages/_boink/<file>`: of an npm package     |
//! | `<base>/<path>`                      | a file of the app's www/; else the shell for a path with no file extension |
//!
//! With `.upstream` (web-tooling 3.1.3: the app's own server in `boink dev`), every other path
//! goes to the app server (`.all`), or only the paths under its prefixes (`.paths`): see `proxy`.
//!
//! With `.export` (`<out>/site/pages/404.html` is there) a page is a file, as on a host: `<base>/docs/intro`,
//! also with a slash at the end, is `pages/docs/intro.html`, and any other URL gets `404.html` with the
//! status 404. All have the dev client.
//!
//! A project of many apps (`boink dev` of a project) is one server that listens, with each app
//! mounted behind it (`mount`): a server of its own that does not listen, with its build directory,
//! state and event stream. A request goes to the app of the longest base that holds its path, and
//! `/__boink/*?app=<name>` to the app of that name. A path of no app gets a file of the project's
//! www/, else 404. A message, or a change of the app server, that the front server gets goes to each app.
//!
//! With `.testing` (`boink test --host=web`, spectest.zig) a page has no dev client and runtime.js no
//! keep line. The page gets the test scripts of the web spec runner as serve.mjs gives them, by the
//! words of its query (`test_scripts`: `?manual-time` is the test clock), served at
//! `/__boink/test/<file>` from the server directory; `bare` takes out its stylesheets. A page of
//! the app server goes as it comes.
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
const jsfilem = @import("jsfile.zig");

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
    /// A component stylesheet has a new text: its path below `_boink/css/`.
    css: []const u8,
};

pub const Specs = struct { build: u32, seq: u32, data: []const u8 };

/// The app's own server behind this one (web-tooling 3.1.3). Its port is set with `Server.setUpstream`.
pub const Upstream = struct {
    answers: Answers = .all,
    /// How long a request waits for the app server while it starts or restarts; then 502.
    hold_ms: u32 = 20_000,
};

/// The paths that the app server answers. boink keeps `/__boink/*` and `<base>/_boink/*` in each case.
pub const Answers = union(enum) {
    /// Every path.
    all,
    /// The paths under these prefixes (`/api` is `/api` and `/api/...`, not `/apix`). Each starts
    /// with `/` and does not end with `/` (project.zig checks them: SERVER PATH).
    paths: []const []const u8,
};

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
    /// The app's own server, if it has one.
    upstream: ?Upstream = null,
    /// The test server of `boink test --host=web`: no dev client, the test scripts by query word.
    testing: bool = false,
    /// A mounted app: its name in `/__boink/*?app=` (letters, digits, `.`, `_` and `-`). "" for the
    /// one app of a session.
    app_name: []const u8 = "",
    /// A mounted app: its base. Null: the server reads it from the site of the last build.
    base: ?[]const u8 = null,
    /// The app at `/` of a project: the project's www/, whose files are beside the app's own.
    root_www: ?[]const u8 = null,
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
/// The test scripts of a test page (`.testing`), as platforms/web/www/serve.mjs puts them in: the
/// file of each word of the page's query, and check-repairs.js (`word` "") in every page. The
/// first row's script comes first in the page, before the page's own scripts.
const test_scripts = [_]struct { word: []const u8, file: []const u8 }{
    .{ .word = "blocked-storage", .file = "test-blocked-storage.js" },
    .{ .word = "nojspi", .file = "test-nojspi.js" },
    .{ .word = "hold", .file = "test-hold.js" },
    .{ .word = "", .file = "check-repairs.js" },
    .{ .word = "http", .file = "test-http.js" },
    .{ .word = "ports", .file = "test-ports.js" },
    .{ .word = "js", .file = "test-js.js" },
    .{ .word = "template", .file = "test-template.js" },
    .{ .word = "resub", .file = "test-resub.js" },
    .{ .word = "manual-time", .file = "test-clock.js" },
};
const test_dir = "/__boink/test/";

/// Served until the first good build has written the shell; its dev client loads the page then.
const building = "<!doctype html><html><head><meta charset=\"utf-8\"><title>boink dev</title></head><body><p>boink dev: building. The app loads here when the first build is good.</p></body></html>";

const State = struct {
    build: u32 = 0,
    @"error": []const u8 = "",
    specs: ?Specs = null,
    nokeep: []const u8 = "",
    /// How many times only the pages changed: a page got its file at one of these.
    pages: u32 = 0,
    /// How many times the app server became ready (`setUpstream` with a port). The 502 page loads
    /// again when the number is higher than its own.
    server: u32 = 0,
};

pub const Server = struct {
    gpa: std.mem.Allocator,
    io: Io,
    opts: Options,
    /// Null: a mounted app.
    listener: ?Io.net.Server,
    /// The apps of a project behind this server; guarded by `mutex`. They go away with it.
    mounts: std.ArrayList(*Server) = .empty,
    group: Io.Group = .init,
    stopping: std.atomic.Value(bool) = .init(false),
    conns: std.atomic.Value(u32) = .init(0),
    no_start_line: std.atomic.Value(bool) = .init(false),
    said_compressed: std.atomic.Value(bool) = .init(false),
    /// Guards all the fields below.
    mutex: Io.Mutex = .init,
    changed: Io.Condition = .init,
    dir: ?[]const u8,
    /// The app server, as `Options.upstream` or the last `setAnswers` gives it.
    upstream: ?Upstream,
    /// The port of the app server; null while it starts or restarts (a proxied request waits).
    upstream_port: ?u16 = null,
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
        s.* = .{ .gpa = gpa, .io = io, .opts = opts, .listener = try listen(io, opts.port), .dir = opts.dir, .upstream = opts.upstream };
        errdefer s.listener.?.deinit(io);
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

    /// An app behind this server, with `opts.base` and `opts.app_name`. This server stops it.
    pub fn mount(s: *Server, opts: Options) !*Server {
        const app = try s.gpa.create(Server);
        errdefer s.gpa.destroy(app);
        app.* = .{ .gpa = s.gpa, .io = s.io, .opts = opts, .listener = null, .dir = opts.dir, .upstream = opts.upstream };
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        try s.mounts.append(s.gpa, app);
        return app;
    }

    pub fn port(s: *const Server) u16 {
        return s.listener.?.socket.address.getPort();
    }

    pub fn setDir(s: *Server, dir: []const u8) void {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        s.dir = dir;
    }

    pub fn stop(s: *Server) void {
        const io = s.io;
        s.stopping.store(true, .seq_cst);
        s.wake();
        for (s.mounts.items) |app| {
            app.stopping.store(true, .seq_cst);
            app.wake();
        }
        s.group.cancel(io);
        s.listener.?.deinit(io);
        for (s.mounts.items) |app| app.destroy();
        s.mounts.deinit(s.gpa);
        s.destroy();
    }

    fn destroy(s: *Server) void {
        const gpa = s.gpa;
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
        s.push(try event(s.gpa, "ask", .{ .n = n, .line = line }));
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

    /// The server that answers `url`: this one, or an app mounted behind it (the file header).
    fn route(s: *Server, url: []const u8, query: []const u8) *Server {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        if (underPrefix(url, "/__boink")) {
            const name = queryValue(query, "app") orelse return s;
            for (s.mounts.items) |app| if (eql(app.opts.app_name, name)) return app;
            return s;
        }
        var best = s;
        var best_len: usize = 0;
        for (s.mounts.items) |app| {
            const base = app.opts.base.?;
            if (base.len > best_len and (eql(base, "/") or underPrefix(url, base))) {
                best = app;
                best_len = base.len;
            }
        }
        return best;
    }

    /// The paths of the app server from now on; null: there is none (`boink dev` reads `Build.roc`
    /// again after a change). The prefixes must live as long as the server.
    pub fn setAnswers(s: *Server, upstream: ?Upstream) void {
        for (s.mounts.items) |app| app.setAnswers(upstream);
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        s.upstream = upstream;
    }

    /// The app server listens on `port`, or null: it stops or restarts. A port also tells the pages
    /// (event `server`), so a 502 page loads again.
    pub fn setUpstream(s: *Server, port_or_null: ?u16) !void {
        for (s.mounts.items) |app| try app.setUpstream(port_or_null);
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        s.upstream_port = port_or_null;
        if (port_or_null == null) return s.changed.broadcast(s.io);
        const frame = try event(s.gpa, "server", .{ .server = s.state.server + 1 });
        s.state.server += 1;
        s.push(frame);
    }

    /// Keep the message's state and send it to every page.
    pub fn post(s: *Server, msg: Msg) !void {
        for (s.mounts.items) |app| try app.post(msg);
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
            .css => |path| try event(gpa, "css", .{ .path = path }),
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
        s.push(frame);
    }

    /// Send the event `frame` (owned by `gpa`) to every page.
    fn push(s: *Server, frame: []u8) void {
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
            const stream = s.listener.?.accept(io) catch |e| switch (e) {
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
        x.s = x.s.route(url, queryOf(head.target));
        const get = head.method == .GET or head.method == .HEAD;
        if (get and eql(url, "/__boink/events")) return x.events();
        if (head.method == .POST and eql(url, "/__boink/keep")) return x.keep();
        if (head.method == .POST and eql(url, "/__boink/answer")) return x.answerAsk();
        const upstream = blk: {
            x.s.mutex.lockUncancelable(x.s.io);
            defer x.s.mutex.unlock(x.s.io);
            break :blk x.s.upstream;
        };
        if (upstream) |up| if (try forUpstream(x, url, up.answers)) return proxy(x, up.hold_ms);
        if (!get) return x.notFound();
        const dir = blk: {
            x.s.mutex.lockUncancelable(x.s.io);
            defer x.s.mutex.unlock(x.s.io);
            break :blk x.s.dir;
        };
        if (eql(url, "/__boink/dev.js")) return x.serverFile(dir, "dev-client.js");
        if (x.s.opts.testing and std.mem.startsWith(u8, url, test_dir)) {
            const name = url[test_dir.len..];
            for (test_scripts) |t| if (eql(name, t.file)) return x.serverFile(dir, name);
            return x.notFound();
        }
        // A path of no app of a project.
        if (x.isFront()) {
            if (try x.wwwFile(x.s.opts.www, url)) return;
            return x.notFound();
        }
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
            // The components of `.js` files and the component stylesheets, which have the same paths.
            for ([_][]const u8{ "js/", "css/" }, [_][]const u8{ sitem.dev_js_dir, sitem.dev_css_dir }) |prefix, dev_dir| {
                if (!std.mem.startsWith(u8, name, prefix)) continue;
                const rel_path = name[prefix.len..];
                if (!jsPathOk(rel_path, builtin.os.tag == .windows)) return x.notFound();
                return x.fileOr404(try x.join(&.{ x.s.opts.out, "site", dev_dir, rel_path }), mimeType(rel_path), false);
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
        }
        if (try x.wwwFile(x.s.opts.www, rest)) return;
        // The assets of the app are beside www/. Those of its plugins are beside the build directory. The last
        // folder has the values that the running app takes with no build.
        if (std.mem.startsWith(u8, rest, "/" ++ sitem.assets_dir ++ "/")) if (try wwwPath(x.a, rest, builtin.os.tag == .windows)) |sub| {
            const stage_dir = std.fs.path.dirname(x.s.opts.out) orelse ".";
            for ([_][]const u8{ std.fs.path.dirname(x.s.opts.www) orelse ".", stage_dir, try livem.liveDir(x.a, stage_dir) }) |beside| {
                const asset = try x.join(&.{ beside, sub });
                if (try x.file(asset, mimeType(asset), true)) return;
            }
        };
        if (x.s.opts.root_www) |root| if (try x.wwwFile(root, rest)) return;
        // The boink logo, for an app with no icon of its own (`boink site --dev` wrote it).
        for (sitem.icon_names) |icon| {
            if (eql(rest[1..], icon)) return x.fileOr404(try x.join(&.{ x.s.opts.out, "site", icon }), mimeType(icon), false);
        }
        if (exported and try x.exportedPage("404.html", .not_found)) return;
        // A path with no file extension is a route of the page.
        if (!hasExtension(rest)) return x.page();
        return x.notFound();
    }

    fn isFront(x: *Exchange) bool {
        x.s.mutex.lockUncancelable(x.s.io);
        defer x.s.mutex.unlock(x.s.io);
        return x.s.mounts.items.len > 0;
    }

    /// Answer with the file of the URL path `rest` in the directory `www`; false, with no answer,
    /// when there is none.
    fn wwwFile(x: *Exchange, www: []const u8, rest: []const u8) !bool {
        const sub = try wwwPath(x.a, rest, builtin.os.tag == .windows) orelse return false;
        const path = try x.join(&.{ www, sub });
        return x.file(path, mimeType(path), true);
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
        if (x.s.opts.base) |base| return base;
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
        if (x.s.opts.testing) return x.send(status, "text/html", try testPage(x.a, html, queryOf(x.req.head.target)), &.{});
        const pages = if (n.pages > 0) try std.fmt.allocPrint(x.a, "&pages={d}", .{n.pages}) else "";
        const tag = try std.mem.concat(x.a, u8, &.{ try x.tapeTag(), try clientTag(x.a, n.build, x.s.opts.app_name, pages) });
        const body = if (at) |k|
            try std.mem.concat(x.a, u8, &.{ html[0..k], tag, "\n", html[k..] })
        else
            try std.mem.concat(x.a, u8, &.{ html, tag });
        return x.send(status, "text/html", body, &.{});
    }

    /// runtime.js with the saved model put before `start` (a dev page only).
    fn runtime(x: *Exchange, dir: ?[]const u8) !void {
        const d = dir orelse return x.plain(.service_unavailable, "starting");
        if (x.s.opts.testing) return x.serverFile(d, "runtime.js");
        const js = try x.read(try x.join(&.{ d, "runtime.js" })) orelse return x.notFound();
        // Without the line end: a Windows checkout may have CRLF.
        const at = std.mem.indexOf(u8, js, std.mem.trimEnd(u8, start_line, "\n")) orelse {
            if (!x.s.no_start_line.swap(true, .seq_cst))
                x.s.say("boink dev: runtime.js has no start line: update devserve.zig (the model is not kept)\n", .{});
            return x.send(.ok, "text/javascript", js, &.{});
        };
        // The apps of a project share the page's session storage: each keeps its model apart.
        const put = if (x.s.opts.app_name.len == 0) keep_put else try std.mem.replaceOwned(u8, x.a, keep_put, "'boink-dev-keep'", try std.fmt.allocPrint(x.a, "'boink-dev-keep:{s}'", .{x.s.opts.app_name}));
        const body = try std.mem.concat(x.a, u8, &.{ js[0..at], put, js[at..] });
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

/// The query of a request target, without the `?`; "" when it has none.
fn queryOf(target: []const u8) []const u8 {
    const at = std.mem.indexOfScalar(u8, target, '?') orelse return "";
    return target[at + 1 ..];
}

/// Whether the query has the word `word`, alone or as the name of a `word=value` pair.
/// The value of the pair `name=value` of the query, as it is written; null when it has none.
fn queryValue(query: []const u8, name: []const u8) ?[]const u8 {
    var it = std.mem.splitScalar(u8, query, '&');
    while (it.next()) |pair| {
        const at = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (eql(pair[0..at], name)) return pair[at + 1 ..];
    }
    return null;
}

fn hasQueryWord(query: []const u8, word: []const u8) bool {
    var it = std.mem.splitScalar(u8, query, '&');
    while (it.next()) |pair| {
        const name = pair[0 .. std.mem.indexOfScalar(u8, pair, '=') orelse pair.len];
        if (eql(name, word)) return true;
    }
    return false;
}

/// A test page (`.testing`): `html` with the test scripts that the words of `query` ask for before
/// its first script; with `bare`, without its `<style>` elements and stylesheet links.
fn testPage(a: std.mem.Allocator, html: []const u8, query: []const u8) ![]const u8 {
    const page = if (hasQueryWord(query, "bare")) try withoutStyles(a, html) else html;
    var tags: std.ArrayList(u8) = .empty;
    for (test_scripts) |t| {
        if (t.word.len > 0 and !hasQueryWord(query, t.word)) continue;
        try tags.print(a, "<script src=\"" ++ test_dir ++ "{s}\"></script>\n  ", .{t.file});
    }
    const at = std.mem.indexOf(u8, page, "<script") orelse page.len;
    return std.mem.concat(a, u8, &.{ page[0..at], tags.items, page[at..] });
}

/// `html` without its `<style>` elements and its `<link rel="stylesheet" ...>` tags (serve.mjs `bare`).
fn withoutStyles(a: std.mem.Allocator, html: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var k: usize = 0;
    while (k < html.len) {
        const rest = html[k..];
        if (std.mem.startsWith(u8, rest, "<style>")) {
            const end = std.mem.indexOf(u8, rest, "</style>") orelse break;
            k += end + "</style>".len;
            continue;
        }
        if (std.mem.startsWith(u8, rest, "<link rel=\"stylesheet\"")) {
            k += (std.mem.indexOfScalar(u8, rest, '>') orelse break) + 1;
            continue;
        }
        try out.append(a, html[k]);
        k += 1;
    }
    return out.items;
}

/// The script element of the dev client; `query` is more of its URL (`&pages=2`).
fn clientTag(a: std.mem.Allocator, build: u32, app_name: []const u8, query: []const u8) ![]const u8 {
    const app = if (app_name.len == 0) "" else try std.fmt.allocPrint(a, "&app={s}", .{app_name});
    return std.fmt.allocPrint(a, "<script type=\"module\" src=\"/__boink/dev.js?build={d}{s}{s}\"></script>", .{ build, app, query });
}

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

/// `path` below `_boink/js/` is a file of the site: `Chart.js`, or the key path of a package before it
/// (`charts/ui/Chart.js`), whose parts are Roc names. An effect module has the directory
/// `jsfile.fxDir` before that.
fn jsPathOk(file_path: []const u8, windows: bool) bool {
    const fx_dir = comptime jsfilem.fxDir(true) ++ "/";
    const path = if (std.mem.startsWith(u8, file_path, fx_dir)) file_path[fx_dir.len..] else file_path;
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return segmentOk(path, windows);
    var keys = std.mem.splitScalar(u8, path[0..slash], '/');
    while (keys.next()) |k| {
        if (k.len == 0 or !std.ascii.isLower(k[0])) return false;
        for (k) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    }
    return segmentOk(path[slash + 1 ..], windows);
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

// --- the proxy to the app server (web-tooling 3.1.3) ------------------------------------------
//
// | Answer of the app server                    | To the page                                             |
// |---------------------------------------------|---------------------------------------------------------|
// | `101` to a request with `Upgrade`           | the head as it is, then bytes both ways (a WebSocket)   |
// | `text/html`, not compressed, at most 16 MiB | the dev client before `</head>` (else after `<body>`), a new `content-length` |
// | any other                                   | streamed as it comes                                    |
//
// Each answer gets `cache-control: no-store` and ends the page's connection. A request waits for
// the app server while it has no port or refuses (`hold_ms`), then gets the 502 page.

/// The longest HTML answer of the app server that gets the dev client.
const max_html = 16 << 20;
const max_upstream_head = 64 << 10;

/// Request headers of one connection, and the headers that boink writes itself.
const own_request_headers = [_][]const u8{
    "connection", "keep-alive",     "proxy-connection", "te",              "trailer",          "transfer-encoding",
    "upgrade",    "content-length", "expect",           "x-forwarded-for", "x-forwarded-host", "x-forwarded-proto",
};
/// Response headers that boink writes again: the page's connection ends after the answer.
const passthrough_drop = [_][]const u8{ "connection", "keep-alive", "cache-control" };
const injected_drop = passthrough_drop ++ [_][]const u8{ "content-length", "transfer-encoding" };
const passthrough_extra = "cache-control: no-store\r\nconnection: close\r\n";

const down_page_head = "<!doctype html><html><head><meta charset=\"utf-8\"><title>boink dev</title></head><body><p>boink dev: the app server does not answer. It starts or restarts, or it stopped (see the terminal). This page loads again when the server is ready.</p>";
const down_page_end = "</body></html>";

/// Does the app server answer `url`? boink keeps `/__boink/*` and `<base>/_boink/*`.
fn forUpstream(x: *Exchange, url: []const u8, answers: Answers) !bool {
    if (underPrefix(url, "/__boink")) return false;
    const site_base = try x.siteBase();
    const boink_files = if (eql(site_base, "/")) "/_boink" else try std.mem.concat(x.a, u8, &.{ site_base, "/_boink" });
    if (underPrefix(url, boink_files)) return false;
    return switch (answers) {
        .all => true,
        .paths => |prefixes| for (prefixes) |prefix| {
            if (underPrefix(url, prefix)) break true;
        } else false,
    };
}

/// `path` is `prefix` or a path below it.
fn underPrefix(path: []const u8, prefix: []const u8) bool {
    return std.mem.startsWith(u8, path, prefix) and (path.len == prefix.len or path[prefix.len] == '/');
}

/// Send the request to the app server and its answer back to the page.
fn proxy(x: *Exchange, hold_ms: u32) !void {
    const io = x.s.io;
    // A body whose end the answer does not give ends when the app server closes.
    x.keep_alive = false;
    const method = x.req.head.method;
    const upstream = try connectUpstream(x.s, hold_ms) orelse return downPage(x);
    defer upstream.close(io);
    var up_wbuf: [4096]u8 = undefined;
    var up_w = upstream.writer(io, &up_wbuf);
    const is_upgrade = try sendRequest(x, &up_w.interface);

    const up_rbuf = try x.a.alloc(u8, max_upstream_head);
    var up_r = upstream.reader(io, up_rbuf);
    var http_r: std.http.Reader = .{ .in = &up_r.interface, .state = .ready, .interface = undefined, .max_head_len = up_rbuf.len };
    // The server went before it answered (a crash, a restart): nothing went to the page yet.
    const head_bytes = http_r.receiveHead() catch return downPage(x);
    const head = parseHead(x.a, head_bytes) catch return downPage(x);
    const out = x.req.server.out;
    if (is_upgrade and head.status == 101) {
        try writeHead(out, head, &.{}, "");
        try out.flush();
        return tunnel(x, upstream, &up_r.interface);
    }

    const has_body = method != .HEAD and head.status >= 200 and head.status != 204 and head.status != 304;
    if (has_body and head.is_html and head.is_compressed and !x.s.opts.testing and !x.s.said_compressed.swap(true, .seq_cst))
        x.s.say("server: compressed HTML has no dev client; do not compress when BOINK_DEV is set\n", .{});
    const fits = if (head.content_length) |n| n <= max_html else true;
    if (has_body and head.is_html and !head.is_compressed and fits and !x.s.opts.testing) return injectClient(x, &http_r, head);

    try writeHead(out, head, &passthrough_drop, passthrough_extra);
    if (!has_body) return out.flush();
    const body = http_r.bodyReader(try x.a.alloc(u8, 64 << 10), head.transfer_encoding, head.content_length);
    if (head.transfer_encoding == .chunked) try pumpChunked(body, out) else try pump(body, out);
}

/// A connection to the app server. While it has no port or refuses, wait for it, at most `hold_ms`.
/// Null: it did not come.
fn connectUpstream(s: *Server, hold_ms: u32) !?Io.net.Stream {
    const io = s.io;
    const deadline: Io.Clock.Timestamp = .fromNow(io, .{ .raw = .fromMilliseconds(hold_ms), .clock = .awake });
    while (true) {
        const port = try waitForUpstreamPort(s, deadline) orelse return null;
        const address = try Io.net.IpAddress.parseIp4("127.0.0.1", port);
        if (address.connect(io, .{ .mode = .stream })) |stream| return stream else |e| if (e == error.Canceled) return error.Canceled;
        if (deadline.durationFromNow(io).raw.nanoseconds <= 0) return null;
        try io.sleep(.fromMilliseconds(50), .awake);
    }
}

/// The port of the app server, after a wait while it has none. Null: none by `deadline`, or boink stops.
fn waitForUpstreamPort(s: *Server, deadline: Io.Clock.Timestamp) !?u16 {
    s.mutex.lockUncancelable(s.io);
    defer s.mutex.unlock(s.io);
    while (s.upstream_port == null) {
        if (s.stopping.load(.seq_cst)) return null;
        s.changed.waitTimeout(s.io, &s.mutex, .{ .deadline = deadline }) catch |e| switch (e) {
            error.Timeout => return null,
            error.Canceled => return error.Canceled,
        };
    }
    return s.upstream_port;
}

/// Write the page's request to the app server: as it came, with `x-forwarded-*` and one request per
/// connection. True: the request asks for an upgrade (a WebSocket).
fn sendRequest(x: *Exchange, to: *Io.Writer) !bool {
    const head = x.req.head;
    var upgrade: ?[]const u8 = null;
    try to.print("{s} {s} HTTP/1.1\r\n", .{ @tagName(head.method), head.target });
    var it = x.req.iterateHeaders();
    headers: while (it.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "upgrade")) upgrade = h.value;
        for (own_request_headers) |own| if (std.ascii.eqlIgnoreCase(h.name, own)) continue :headers;
        try to.print("{s}: {s}\r\n", .{ h.name, h.value });
    }
    // The dev server listens on 127.0.0.1 only, so that is the page's address.
    try to.print("x-forwarded-for: 127.0.0.1\r\nx-forwarded-host: {s}\r\nx-forwarded-proto: http\r\n", .{x.host.?});
    if (upgrade) |u| try to.print("connection: upgrade\r\nupgrade: {s}\r\n", .{u}) else try to.writeAll("connection: close\r\n");
    const has_body = head.method.requestHasBody() and (head.content_length != null or head.transfer_encoding == .chunked);
    if (has_body) {
        if (head.content_length) |n| try to.print("content-length: {d}\r\n", .{n}) else try to.writeAll("transfer-encoding: chunked\r\n");
    }
    try to.writeAll("\r\n");
    try to.flush();
    if (has_body) {
        // After the head: reading the body can take the place of the head's bytes.
        var body_buf: [4096]u8 = undefined;
        const body = try x.req.readerExpectContinue(&body_buf);
        if (head.content_length != null) try pump(body, to) else try pumpChunked(body, to);
    }
    return upgrade != null;
}

/// The head of an answer of the app server, copied: its reader's buffer holds the body next.
const UpstreamHead = struct {
    status_line: []const u8,
    status: u16,
    headers: []const std.http.Header,
    content_length: ?u64 = null,
    transfer_encoding: std.http.TransferEncoding = .none,
    is_html: bool = false,
    /// A `content-encoding` or a transfer coding other than `chunked`: the body is not text.
    is_compressed: bool = false,
};

fn parseHead(a: std.mem.Allocator, bytes: []const u8) !UpstreamHead {
    var lines = std.mem.splitSequence(u8, bytes, "\r\n");
    const status_line = try a.dupe(u8, lines.first());
    if (status_line.len < 12 or !std.mem.startsWith(u8, status_line, "HTTP/1.") or status_line[8] != ' ') return error.BadUpstreamHead;
    var head: UpstreamHead = .{
        .status_line = status_line,
        .status = std.fmt.parseInt(u16, status_line[9..12], 10) catch return error.BadUpstreamHead,
        .headers = &.{},
    };
    var headers: std.ArrayList(std.http.Header) = .empty;
    while (lines.next()) |line| {
        if (line.len == 0) break;
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse return error.BadUpstreamHead;
        const name = try a.dupe(u8, std.mem.trim(u8, line[0..colon], " \t"));
        const value = try a.dupe(u8, std.mem.trim(u8, line[colon + 1 ..], " \t"));
        try headers.append(a, .{ .name = name, .value = value });
        if (std.ascii.eqlIgnoreCase(name, "content-type")) {
            head.is_html = std.ascii.startsWithIgnoreCase(value, "text/html");
        } else if (std.ascii.eqlIgnoreCase(name, "content-encoding")) {
            head.is_compressed = head.is_compressed or !std.ascii.eqlIgnoreCase(value, "identity");
        } else if (std.ascii.eqlIgnoreCase(name, "content-length")) {
            head.content_length = std.fmt.parseInt(u64, value, 10) catch return error.BadUpstreamHead;
        } else if (std.ascii.eqlIgnoreCase(name, "transfer-encoding")) {
            const last = std.mem.trim(u8, value[if (std.mem.lastIndexOfScalar(u8, value, ',')) |i| i + 1 else 0..], " \t");
            if (std.ascii.eqlIgnoreCase(last, "chunked")) head.transfer_encoding = .chunked;
            if (!std.ascii.eqlIgnoreCase(value, "chunked")) head.is_compressed = true;
        }
    }
    head.headers = headers.items;
    return head;
}

/// The head for the page, without the headers named in `drop`, with the header lines `extra`.
fn writeHead(out: *Io.Writer, head: UpstreamHead, drop: []const []const u8, extra: []const u8) !void {
    try out.print("{s}\r\n", .{head.status_line});
    headers: for (head.headers) |h| {
        for (drop) |name| if (std.ascii.eqlIgnoreCase(h.name, name)) continue :headers;
        try out.print("{s}: {s}\r\n", .{ h.name, h.value });
    }
    try out.writeAll(extra);
    try out.writeAll("\r\n");
}

/// An HTML answer with the dev client in it. One that is longer than `max_html` (it gave no length)
/// goes as it is, with no dev client.
fn injectClient(x: *Exchange, http_r: *std.http.Reader, head: UpstreamHead) !void {
    const out = x.req.server.out;
    const body = http_r.bodyReader(try x.a.alloc(u8, 64 << 10), head.transfer_encoding, head.content_length);
    var html: std.ArrayList(u8) = .empty;
    if (!try readUpTo(x.a, body, &html, max_html)) {
        try writeHead(out, head, &injected_drop, passthrough_extra);
        try out.writeAll(html.items);
        return pump(body, out);
    }
    const tag = try clientTag(x.a, x.state().build, x.s.opts.app_name, "&ssr=1");
    const at = devClientAt(html.items) orelse html.items.len;
    const extra = try std.fmt.allocPrint(x.a, passthrough_extra ++ "content-length: {d}\r\n", .{html.items.len + tag.len});
    try writeHead(out, head, &injected_drop, extra);
    try out.writeAll(html.items[0..at]);
    try out.writeAll(tag);
    try out.writeAll(html.items[at..]);
    try out.flush();
}

/// Where the dev client goes in a page of the app server: before `</head>`, else after the `<body>`
/// tag. Null: the page has neither.
fn devClientAt(html: []const u8) ?usize {
    if (std.ascii.findIgnoreCase(html, "</head>")) |i| return i;
    const body = std.ascii.findIgnoreCase(html, "<body") orelse return null;
    const end = std.mem.indexOfScalarPos(u8, html, body, '>') orelse return null;
    return end + 1;
}

/// The 502 page, with the dev client: it loads again when the app server is ready (event `server`).
fn downPage(x: *Exchange) !void {
    const build, const server = blk: {
        x.s.mutex.lockUncancelable(x.s.io);
        defer x.s.mutex.unlock(x.s.io);
        break :blk .{ x.s.state.build, x.s.state.server };
    };
    const tag = if (x.s.opts.testing) "" else try clientTag(x.a, build, x.s.opts.app_name, try std.fmt.allocPrint(x.a, "&down={d}", .{server}));
    return x.send(.bad_gateway, "text/html", try std.mem.concat(x.a, u8, &.{ down_page_head, tag, down_page_end }), &.{});
}

/// After the app server's 101: bytes both ways until one side ends.
fn tunnel(x: *Exchange, upstream: Io.net.Stream, from_upstream: *Io.Reader) !void {
    const io = x.s.io;
    var back = try io.concurrent(pumpThenShutdown, .{ io, from_upstream, x.req.server.out, x.stream });
    defer back.cancel(io);
    var up_wbuf: [4096]u8 = undefined;
    var up_w = upstream.writer(io, &up_wbuf);
    pump(x.req.server.reader.in, &up_w.interface) catch {};
    // The page closed: the app server sees the end, and the bytes it still sends go to the page.
    upstream.shutdown(io, .send) catch {};
    back.await(io);
}

/// Copy until `from` ends, then end the page's connection, so the other direction stops too.
fn pumpThenShutdown(io: Io, from: *Io.Reader, to: *Io.Writer, page: Io.net.Stream) void {
    pump(from, to) catch {};
    page.shutdown(io, .both) catch {};
}

/// Copy the bytes of `from` to `to` as they come, until its end.
fn pump(from: *Io.Reader, to: *Io.Writer) !void {
    while (true) {
        if (from.bufferedLen() == 0) from.fillMore() catch |e| switch (e) {
            error.EndOfStream => return to.flush(),
            error.ReadFailed => return e,
        };
        try to.writeAll(from.buffered());
        from.tossBuffered();
        try to.flush();
    }
}

/// `pump` in the chunked transfer coding.
fn pumpChunked(from: *Io.Reader, to: *Io.Writer) !void {
    while (true) {
        if (from.bufferedLen() == 0) from.fillMore() catch |e| switch (e) {
            error.EndOfStream => {
                try to.writeAll("0\r\n\r\n");
                return to.flush();
            },
            error.ReadFailed => return e,
        };
        const piece = from.buffered();
        if (piece.len == 0) continue;
        try to.print("{x}\r\n{s}\r\n", .{ piece.len, piece });
        from.tossBuffered();
        try to.flush();
    }
}

/// Append the bytes of `from` to `list` until its end (true), or until it holds more than `max` (false).
fn readUpTo(a: std.mem.Allocator, from: *Io.Reader, list: *std.ArrayList(u8), max: usize) !bool {
    while (list.items.len <= max) {
        if (from.bufferedLen() == 0) from.fillMore() catch |e| switch (e) {
            error.EndOfStream => return true,
            error.ReadFailed => return e,
        };
        try list.appendSlice(a, from.buffered());
        from.tossBuffered();
    }
    return false;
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
        return f.initWith(ping_ms, null);
    }

    fn initWith(f: *Fixture, ping_ms: u32, upstream: ?Upstream) !void {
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
            .upstream = upstream,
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
        return e.openAt(f, "/__boink/events");
    }

    fn openAt(e: *Events, f: *Fixture, url: []const u8) !void {
        e.* = .{ .stream = try f.connect() };
        var wbuf: [256]u8 = undefined;
        var w = e.stream.writer(tio, &wbuf);
        try w.interface.print("GET {s} HTTP/1.1\r\nHost: localhost:{d}\r\n\r\n", .{ url, f.s.port() });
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
    // A component of a package, nested too.
    try f.write("out/site/_boink/js/charts/Chart.js", "charts chart");
    try testing.expectEqualStrings("charts chart", (try f.get("/_boink/js/charts/Chart.js?v=12ab34cd")).body);
    try f.write("out/site/_boink/js/charts/ui_2/Chart.js", "ui chart");
    try testing.expectEqualStrings("ui chart", (try f.get("/_boink/js/charts/ui_2/Chart.js")).body);
    try f.write("out/site/_boink/js/.x", "hidden");
    try f.write("out/site/_boink/js/A/b.js", "deep");
    try f.write("out/site/_boink/js/charts/.x", "hidden");
    try f.write("out/site/_boink/css/charts/Card.css", "card");
    const sheet = try f.get("/_boink/css/charts/Card.css?v=1");
    try testing.expectEqualStrings("card", sheet.body);
    try testing.expect(sheet.has("content-type: text/css"));
    try testing.expectEqual(404, (try f.get("/_boink/css/..%2fboot.js")).status);
    try f.write("out/site/_boink/js/fx-modules/Pdf.js", "effect");
    try f.write("out/site/_boink/js/fx-modules/maps/Maps.js", "maps effect");
    // A package with the key `fx` has a directory of its own.
    try f.write("out/site/_boink/js/fx/Chart.js", "fx chart");
    try testing.expectEqualStrings("effect", (try f.get("/_boink/js/fx-modules/Pdf.js?v=12ab34cd")).body);
    try testing.expectEqualStrings("maps effect", (try f.get("/_boink/js/fx-modules/maps/Maps.js")).body);
    try testing.expectEqualStrings("fx chart", (try f.get("/_boink/js/fx/Chart.js")).body);
    for ([_][]const u8{ "/_boink/js/None.js", "/_boink/js/%2e%2e/boot.js", "/_boink/js/..%2fboot.js", "/_boink/js/boot.js", "/_boink/js/.x", "/_boink/js/A/b.js", "/_boink/js/charts/.x", "/_boink/js/fx-modules/.x", "/_boink/js/a-b/Chart.js", "/_boink/js/charts//Chart.js", "/_boink/js/../boot.js", "/_boink/js/charts/", "/_boink/js/" }) |p| try testing.expectEqual(404, (try f.get(p)).status);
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
    try hello(&f, "event: hello\ndata: {\"build\":0,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":0,\"server\":0}");
    try f.s.post(.{ .reload = .{ .build = 5, .nokeep = "why" } });
    try hello(&f, "event: hello\ndata: {\"build\":5,\"error\":\"\",\"specs\":null,\"nokeep\":\"why\",\"pages\":0,\"server\":0}");
    try f.s.post(.{ .fail = "\x1b[1;31mbad\x1b[0m\nline" });
    try hello(&f, "event: hello\ndata: {\"build\":5,\"error\":\"bad\\nline\",\"specs\":null,\"nokeep\":\"why\",\"pages\":0,\"server\":0}");
    try f.s.post(.{ .specs = .{ .build = 5, .seq = 1, .data = "d" } });
    try hello(&f, "event: hello\ndata: {\"build\":5,\"error\":\"\",\"specs\":{\"build\":5,\"seq\":1,\"data\":\"d\"},\"nokeep\":\"why\",\"pages\":0,\"server\":0}");
    // A file of www/ changed: the page loads the same build again and keeps its markup.
    try f.s.post(.{ .reload = .{ .build = 5, .nokeep = "why" } });
    try hello(&f, "event: hello\ndata: {\"build\":5,\"error\":\"\",\"specs\":{\"build\":5,\"seq\":1,\"data\":\"d\"},\"nokeep\":\"why\",\"pages\":0,\"server\":0}");
    try f.s.post(.{ .fail = "again" });
    try f.s.post(.{ .reload = .{ .build = 6, .nokeep = "" } });
    try hello(&f, "event: hello\ndata: {\"build\":6,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":0,\"server\":0}");
    // Static export: new pages of the same app end an error and keep the build.
    try f.s.post(.{ .fail = "again" });
    try f.s.post(.pages);
    try f.s.post(.pages);
    try hello(&f, "event: hello\ndata: {\"build\":6,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":2,\"server\":0}");
    // Assets: the report goes, and the build stays.
    try f.s.post(.{ .fail = "again" });
    try f.s.post(.mended);
    try hello(&f, "event: hello\ndata: {\"build\":6,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":2,\"server\":0}");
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
    try f.s.post(.{ .css = "charts/Card.css" });
    try f.s.post(.pages);
    try f.s.post(.{ .assets = &.{ "a.pack", "deep/b \"c\".png" } });
    try f.s.post(.mended);
    for ([_]*Events{ &a, &b }) |e| {
        try testing.expectEqualStrings("event: reload\ndata: {\"build\":1,\"nokeep\":\"\"}", try e.next());
        try testing.expectEqualStrings("event: fail\ndata: {\"text\":\"no\"}", try e.next());
        try testing.expectEqualStrings("event: specs\ndata: {\"build\":1,\"seq\":2,\"data\":\"" ++ big ++ "\"}", try e.next());
        try testing.expectEqualStrings("event: css\ndata: {\"path\":\"charts/Card.css\"}", try e.next());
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
    try testing.expectEqualStrings("event: hello\ndata: {\"build\":65,\"error\":\"\",\"specs\":null,\"nokeep\":\"\",\"pages\":0,\"server\":0}", try e.next());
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

// --- the proxy to the app server ---------------------------------------------------------------

/// The app server of the proxy tests: one request per connection, the answer by the path.
const FakeUpstream = struct {
    listener: Io.net.Server,
    group: Io.Group = .init,
    /// `/stream` sends its second event only after this (or after 5 s).
    released: std.atomic.Value(bool) = .init(false),

    const page = "<html><head><title>t</title></head><body>hi</body></html>";

    fn start(u: *FakeUpstream) !void {
        u.* = .{ .listener = try listen(tio, 0) };
        try u.group.concurrent(tio, acceptAll, .{u});
    }

    fn stop(u: *FakeUpstream) void {
        u.group.cancel(tio);
        u.listener.deinit(tio);
    }

    fn port(u: *const FakeUpstream) u16 {
        return u.listener.socket.address.getPort();
    }

    fn acceptAll(u: *FakeUpstream) Io.Cancelable!void {
        while (true) {
            const stream = u.listener.accept(tio) catch |e| switch (e) {
                error.Canceled => return error.Canceled,
                else => return,
            };
            u.group.concurrent(tio, serveOne, .{ u, stream }) catch stream.close(tio);
        }
    }

    fn serveOne(u: *FakeUpstream, stream: Io.net.Stream) Io.Cancelable!void {
        defer stream.close(tio);
        u.answer(stream) catch {};
    }

    fn answer(u: *FakeUpstream, stream: Io.net.Stream) !void {
        var rbuf: [16 << 10]u8 = undefined;
        var wbuf: [4096]u8 = undefined;
        var reader = stream.reader(tio, &rbuf);
        var writer = stream.writer(tio, &wbuf);
        var http: std.http.Server = .init(&reader.interface, &writer.interface);
        var req = try http.receiveHead();
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const target = try a.dupe(u8, req.head.target);
        const out = &writer.interface;
        if (std.mem.startsWith(u8, target, "/echo")) {
            // The request as the app server got it: method, target, headers, body.
            var text_out: std.ArrayList(u8) = .empty;
            try text_out.appendSlice(a, try std.fmt.allocPrint(a, "{s} {s}\n", .{ @tagName(req.head.method), target }));
            var it = req.iterateHeaders();
            while (it.next()) |h| try text_out.appendSlice(a, try std.fmt.allocPrint(a, "{s}: {s}\n", .{ h.name, h.value }));
            try text_out.append(a, '\n');
            var body_buf: [256]u8 = undefined;
            try req.readerExpectNone(&body_buf).appendRemainingUnlimited(a, &text_out);
            try out.print("HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\ncache-control: max-age=60\r\nconnection: keep-alive\r\ncontent-length: {d}\r\n\r\n{s}", .{ text_out.items.len, text_out.items });
        } else if (eql(target, "/page")) {
            try out.print("HTTP/1.1 200 OK\r\ncontent-type: text/html; charset=utf-8\r\ncontent-length: {d}\r\n\r\n{s}", .{ page.len, page });
        } else if (eql(target, "/body-page")) {
            try out.writeAll("HTTP/1.1 200 OK\r\nContent-Type: TEXT/HTML\r\nTransfer-Encoding: chunked\r\n\r\n" ++
                "10\r\n<HTML><BODY id=x\r\n" ++ "12\r\n>hi</BODY></HTML>\n\r\n" ++ "0\r\n\r\n");
        } else if (eql(target, "/bare-page")) {
            try out.writeAll("HTTP/1.1 200 OK\r\ncontent-type: text/html\r\ncontent-length: 5\r\n\r\n<p>hi");
        } else if (eql(target, "/gz")) {
            try out.writeAll("HTTP/1.1 200 OK\r\ncontent-type: text/html\r\ncontent-encoding: gzip\r\ncontent-length: 9\r\n\r\n\x1f\x8b</head>");
        } else if (eql(target, "/stream")) {
            try out.writeAll("HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\ntransfer-encoding: chunked\r\n\r\n9\r\ndata: 1\n\n\r\n");
            try out.flush();
            var waited_ms: u32 = 0;
            while (!u.released.load(.seq_cst) and waited_ms < 5000) : (waited_ms += 10) try tio.sleep(.fromMilliseconds(10), .awake);
            try out.writeAll("9\r\ndata: 2\n\n\r\n0\r\n\r\n");
        } else if (eql(target, "/ws")) {
            try out.writeAll("HTTP/1.1 101 Switching Protocols\r\nconnection: Upgrade\r\nupgrade: websocket\r\n\r\n");
            try out.flush();
            // An echo of every byte, until the other side ends.
            try pump(http.reader.in, out);
        } else if (eql(target, "/crash")) {
            return;
        } else {
            const body = try std.fmt.allocPrint(a, "upstream {s} {s}", .{ @tagName(req.head.method), target });
            try out.print("HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\ncontent-length: {d}\r\n\r\n{s}", .{ body.len, body });
        }
        try out.flush();
    }
};

/// A dev server in front of a running fake app server.
const ProxyFixture = struct {
    f: Fixture,
    up: FakeUpstream,

    fn init(p: *ProxyFixture, upstream: Upstream) !void {
        try p.up.start();
        errdefer p.up.stop();
        try p.f.initWith(15_000, upstream);
        try p.f.s.setUpstream(p.up.port());
    }

    fn deinit(p: *ProxyFixture) void {
        p.f.deinit();
        p.up.stop();
    }

    /// A request with a body, as `Fixture.req` writes one.
    fn send(p: *ProxyFixture, method: []const u8, url: []const u8, extra: []const u8, body: []const u8) !Reply {
        return p.f.raw(try std.fmt.allocPrint(p.f.arena.allocator(), "{s} {s} HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\nConnection: close\r\n{s}\r\n{s}", .{ method, url, p.f.s.port(), extra, body }));
    }
};

fn count(hay: []const u8, needle: []const u8) usize {
    return std.mem.count(u8, hay, needle);
}

test "proxy: a request reaches the app server as it came, with x-forwarded headers" {
    var p: ProxyFixture = undefined;
    try p.init(.{});
    defer p.deinit();
    const port = p.f.s.port();
    const r = try p.send("POST", "/echo/x?q=1&r=%20", "Content-Length: 3\r\nX-Thing: One\r\nX-Forwarded-For: 10.0.0.1\r\n", "abc");
    try testing.expectEqual(200, r.status);
    try testing.expect(std.mem.startsWith(u8, r.body, "POST /echo/x?q=1&r=%20\n"));
    const want_lines = [_][]const u8{ "X-Thing: One\n", "content-length: 3\n", "x-forwarded-for: 127.0.0.1\n", "x-forwarded-proto: http\n", "connection: close\n" };
    for (want_lines) |line| if (!contains(r.body, line)) {
        std.debug.print("no line {s} in:\n{s}\n", .{ line, r.body });
        return error.TestExpectedLine;
    };
    try testing.expect(contains(r.body, try std.fmt.allocPrint(p.f.arena.allocator(), "Host: 127.0.0.1:{d}\n", .{port})));
    try testing.expect(contains(r.body, try std.fmt.allocPrint(p.f.arena.allocator(), "x-forwarded-host: 127.0.0.1:{d}\n", .{port})));
    // The page's own x-forwarded-for and its Connection header do not reach the server.
    try testing.expectEqual(1, count(r.body, "x-forwarded-for"));
    try testing.expectEqual(1, count(r.body, "onnection:"));
    try testing.expect(std.mem.endsWith(u8, r.body, "\n\nabc"));
    // The server's cache-control and connection headers are boink's.
    try testing.expect(r.has("cache-control: no-store") and r.has("connection: close") and r.has("content-length: ") == false);
    try testing.expect(!contains(r.head, "max-age") and !contains(r.head, "keep-alive"));
}

test "proxy: a chunked request body, and the methods with no body" {
    var p: ProxyFixture = undefined;
    try p.init(.{});
    defer p.deinit();
    const chunked = try p.send("PUT", "/echo", "Transfer-Encoding: chunked\r\n", "3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n");
    try testing.expectEqual(200, chunked.status);
    try testing.expect(contains(chunked.body, "transfer-encoding: chunked\n"));
    try testing.expect(std.mem.endsWith(u8, chunked.body, "\n\nabcde"));
    try testing.expectEqualStrings("upstream DELETE /item/1", (try p.f.req("DELETE", "/item/1", "")).body);
    const get = try p.f.get("/echo");
    try testing.expect(!contains(get.body, "content-length") and !contains(get.body, "transfer-encoding"));
}

test "proxy: the app server's HTML gets the dev client, with a new length" {
    var p: ProxyFixture = undefined;
    try p.init(.{});
    defer p.deinit();
    const tag = "<script type=\"module\" src=\"/__boink/dev.js?build=0&ssr=1\"></script>";
    const r = try p.f.get("/page");
    try testing.expectEqual(200, r.status);
    try testing.expectEqualStrings("<html><head><title>t</title>" ++ tag ++ "</head><body>hi</body></html>", r.body);
    try testing.expect(r.has(try std.fmt.allocPrint(p.f.arena.allocator(), "content-length: {d}", .{r.body.len})));
    try testing.expect(r.has("cache-control: no-store") and r.has("content-type: text/html; charset=utf-8"));
    // The build number of the tag is the current one.
    try p.f.s.post(.{ .reload = .{ .build = 3, .nokeep = "" } });
    try testing.expect(contains((try p.f.get("/page")).body, "dev.js?build=3&ssr=1"));
    // A chunked page with no head: after the <body> tag, in any case, and no chunks to the page.
    const chunked = try p.f.get("/body-page");
    try testing.expectEqualStrings("<HTML><BODY id=x><script type=\"module\" src=\"/__boink/dev.js?build=3&ssr=1\"></script>hi</BODY></HTML>\n", chunked.body);
    try testing.expect(!contains(chunked.head, "ransfer-") and chunked.has(try std.fmt.allocPrint(p.f.arena.allocator(), "content-length: {d}", .{chunked.body.len})));
    // Neither: at the end.
    try testing.expect(std.mem.endsWith(u8, (try p.f.get("/bare-page")).body, "<p>hi<script type=\"module\" src=\"/__boink/dev.js?build=3&ssr=1\"></script>"));
    // HEAD: the head only.
    const head = try p.f.req("HEAD", "/page", "");
    try testing.expectEqualStrings("", head.body);
    try testing.expect(head.has(std.fmt.comptimePrint("content-length: {d}", .{FakeUpstream.page.len})));
}

test "proxy: compressed HTML passes as it is, and boink says why once" {
    var p: ProxyFixture = undefined;
    try p.init(.{});
    defer p.deinit();
    for (0..2) |_| {
        const r = try p.f.get("/gz");
        try testing.expectEqualStrings("\x1f\x8b</head>", r.body);
        try testing.expect(r.has("content-encoding: gzip") and r.has("content-length: 9"));
    }
    try testing.expectEqual(1, count(try p.f.logText(), "server: compressed HTML has no dev client; do not compress when BOINK_DEV is set\n"));
}

test "proxy: an answer streams to the page as it comes" {
    var p: ProxyFixture = undefined;
    try p.init(.{});
    defer p.deinit();
    const stream = try p.f.connect();
    defer stream.close(tio);
    var wbuf: [256]u8 = undefined;
    var w = stream.writer(tio, &wbuf);
    try w.interface.print("GET /stream HTTP/1.1\r\nHost: localhost:{d}\r\n\r\n", .{p.f.s.port()});
    try w.interface.flush();
    var rbuf: [4096]u8 = undefined;
    var r = stream.reader(tio, &rbuf);
    var head_text: std.ArrayList(u8) = .empty;
    defer head_text.deinit(testing.allocator);
    while (true) {
        const line = try r.interface.takeDelimiterInclusive('\n');
        try head_text.appendSlice(testing.allocator, line);
        if (std.mem.startsWith(u8, line, "data: 1")) break;
    }
    // The first event came while the server still holds the second.
    try testing.expect(!p.up.released.load(.seq_cst));
    try testing.expect(contains(head_text.items, "transfer-encoding: chunked\r\n") and contains(head_text.items, "cache-control: no-store\r\n"));
    p.up.released.store(true, .seq_cst);
    const rest = try r.interface.allocRemaining(p.f.arena.allocator(), .limited(1 << 16));
    try testing.expect(contains(rest, "data: 2\n"));
    try testing.expect(std.mem.endsWith(u8, rest, "0\r\n\r\n"));
}

test "proxy: a WebSocket is a tunnel both ways after the app server's 101" {
    var p: ProxyFixture = undefined;
    try p.init(.{});
    defer p.deinit();
    const stream = try p.f.connect();
    defer stream.close(tio);
    var wbuf: [256]u8 = undefined;
    var w = stream.writer(tio, &wbuf);
    try w.interface.print("GET /ws HTTP/1.1\r\nHost: localhost:{d}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n", .{p.f.s.port()});
    try w.interface.flush();
    var rbuf: [4096]u8 = undefined;
    var r = stream.reader(tio, &rbuf);
    try testing.expectEqualStrings("HTTP/1.1 101 Switching Protocols\r\n", try r.interface.takeDelimiterInclusive('\n'));
    var saw_upgrade = false;
    while (true) {
        const line = try r.interface.takeDelimiterInclusive('\n');
        if (eql(line, "\r\n")) break;
        if (std.ascii.eqlIgnoreCase(line, "upgrade: websocket\r\n")) saw_upgrade = true;
    }
    try testing.expect(saw_upgrade);
    for ([_][]const u8{ "ping", "a longer message" }) |message| {
        try w.interface.writeAll(message);
        try w.interface.flush();
        try testing.expectEqualStrings(message, try r.interface.take(message.len));
    }
    // The page ends: the server's end comes back, and the tunnel frees its connection.
    try stream.shutdown(tio, .send);
    try testing.expectError(error.EndOfStream, r.interface.takeByte());
    var waited_ms: u32 = 0;
    while (p.f.s.conns.load(.seq_cst) > 0 and waited_ms < 5000) : (waited_ms += 10) try tio.sleep(.fromMilliseconds(10), .awake);
    try testing.expectEqual(0, p.f.s.conns.load(.seq_cst));
}

fn readyLater(s: *Server, port: u16) void {
    tio.sleep(.fromMilliseconds(100), .awake) catch return;
    s.setUpstream(port) catch {};
}

test "proxy: a request waits while the app server starts, and goes on when it is ready" {
    var up: FakeUpstream = undefined;
    try up.start();
    defer up.stop();
    var f: Fixture = undefined;
    try f.initWith(15_000, .{ .hold_ms = 10_000 });
    defer f.deinit();
    var ready = try tio.concurrent(readyLater, .{ f.s, up.port() });
    defer ready.cancel(tio);
    const r = try f.get("/about");
    try testing.expectEqual(200, r.status);
    try testing.expectEqualStrings("upstream GET /about", r.body);
    // The pages hear that the server is ready.
    var e: Events = undefined;
    try e.open(&f);
    defer e.close();
    try testing.expect(contains(try e.next(), "\"server\":1}"));
    try f.s.setUpstream(null);
    try f.s.setUpstream(up.port());
    try testing.expectEqualStrings("event: server\ndata: {\"server\":2}", try e.next());
}

test "proxy: after the hold, a 502 page with the dev client" {
    var f: Fixture = undefined;
    try f.initWith(15_000, .{ .hold_ms = 150 });
    defer f.deinit();
    // No port yet.
    const none = try f.get("/x");
    try testing.expectEqual(502, none.status);
    try testing.expect(none.has("content-type: text/html") and contains(none.body, "the app server does not answer"));
    try testing.expect(contains(none.body, "<script type=\"module\" src=\"/__boink/dev.js?build=0&down=0\"></script>"));
    // A port where nothing listens.
    var closed = try listen(tio, 0);
    const closed_port = closed.socket.address.getPort();
    closed.deinit(tio);
    try f.s.setUpstream(closed_port);
    const refused = try f.req("POST", "/x", "Content-Length: 2\r\n");
    try testing.expectEqual(502, refused.status);
    try testing.expect(contains(refused.body, "dev.js?build=0&down=1\""));
}

test "proxy: a server that closes before it answers gives the 502 page at once" {
    var p: ProxyFixture = undefined;
    try p.init(.{ .hold_ms = 60_000 });
    defer p.deinit();
    const r = try p.f.get("/crash");
    try testing.expectEqual(502, r.status);
    try testing.expect(contains(r.body, "down=1"));
}

test "proxy: boink keeps its own paths; the Host check comes first" {
    var p: ProxyFixture = undefined;
    try p.init(.{});
    defer p.deinit();
    for ([_][]const u8{ "/", "/about", "/__boinkx", "/x/_boink/y" }) |url| {
        const r = try p.f.get(url);
        try testing.expectEqualStrings(try std.fmt.allocPrint(p.f.arena.allocator(), "upstream GET {s}", .{url}), r.body);
    }
    try testing.expectEqualStrings("not found", (try p.f.get("/_boink/boot.js")).body);
    try p.f.write("dir/dev-client.js", "client");
    try testing.expectEqualStrings("client", (try p.f.get("/__boink/dev.js")).body);
    try testing.expectEqual(403, try p.f.host("evil.example"));
    // Under a base: its _boink/ is boink's, another _boink/ is the server's.
    try p.f.write("out/site/base", "/docs\n");
    try testing.expectEqualStrings("not found", (try p.f.get("/docs/_boink/boot.js")).body);
    try testing.expectEqualStrings("upstream GET /_boink/boot.js", (try p.f.get("/_boink/boot.js")).body);
}

test "proxy: with prefixes, the server answers only the paths under them" {
    var p: ProxyFixture = undefined;
    try p.init(.{ .answers = .{ .paths = &.{ "/api", "/auth" } } });
    defer p.deinit();
    for ([_][]const u8{ "/api", "/api/items?x=1", "/auth/login" }) |url| {
        try testing.expect(std.mem.startsWith(u8, (try p.f.get(url)).body, "upstream GET /a"));
    }
    try testing.expectEqualStrings("upstream POST /api/items", (try p.f.req("POST", "/api/items", "Content-Length: 0\r\n")).body);
    for ([_][]const u8{ "/", "/apix", "/about/api" }) |url| {
        try testing.expect(contains((try p.f.get(url)).body, "boink dev: building"));
    }
    try testing.expectEqual(404, (try p.f.req("POST", "/other", "Content-Length: 0\r\n")).status);
}

test "proxy: where the dev client goes in a page" {
    try testing.expectEqual(@as(?usize, 6), devClientAt("<head></head>"));
    try testing.expectEqual(@as(?usize, 6), devClientAt("<HEAD></HEAD><body>"));
    try testing.expectEqual(@as(?usize, 14), devClientAt("<body class=a>x</body>"));
    try testing.expectEqual(@as(?usize, null), devClientAt("<p>x"));
    try testing.expectEqual(@as(?usize, null), devClientAt("<body"));
}

test "devserve testing: a page gets the test scripts of its query words, no dev client, no keep line" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    f.s.opts.testing = true;
    try f.write("out/site/index.html", "<head><style>b{}</style><link rel=\"stylesheet\" href=\"/s.css\"><script type=\"module\" src=\"/_boink/boot.js\"></script></head><body><div id=\"app\"></div></body>");
    try f.write("dir/runtime.js", "a\n" ++ start_line ++ "z\n");
    try f.write("dir/test-clock.js", "clock");
    try f.write("dir/dev-client.js", "client");
    try f.write("dir/serve.mjs", "server");
    const boot = "<script type=\"module\" src=\"/_boink/boot.js\"></script>";
    const repairs = "<script src=\"/__boink/test/check-repairs.js\"></script>\n  ";
    const plain = try f.get("/");
    try testing.expectEqualStrings("<head><style>b{}</style><link rel=\"stylesheet\" href=\"/s.css\">" ++ repairs ++ boot ++ "</head><body><div id=\"app\"></div></body>", plain.body);
    // The words of the web runner's URL, in the order of serve.mjs; a route of the app too.
    const clocked = try f.get("/items/3?manual-time&bare&ports&js=%5B%5D&spec-store=2");
    try testing.expectEqualStrings("<head>" ++ repairs ++ "<script src=\"/__boink/test/test-ports.js\"></script>\n  <script src=\"/__boink/test/test-js.js\"></script>\n  <script src=\"/__boink/test/test-clock.js\"></script>\n  " ++ boot ++ "</head><body><div id=\"app\"></div></body>", clocked.body);
    try testing.expect(!contains(clocked.body, "dev.js"));
    try testing.expectEqualStrings("clock", (try f.get("/__boink/test/test-clock.js")).body);
    // Only the test scripts are served there.
    for ([_][]const u8{ "/__boink/test/serve.mjs", "/__boink/test/dev-client.js", "/__boink/test/", "/__boink/test/../runtime.js" }) |p| try testing.expectEqual(404, (try f.get(p)).status);
    try testing.expectEqualStrings("a\n" ++ start_line ++ "z\n", (try f.get("/_boink/runtime.js")).body);
}

test "devserve testing: the test scripts are not served by the dev server" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("dir/test-clock.js", "clock");
    try f.write("out/site/index.html", "<body><script src=\"/x.js\"></script></body>");
    try testing.expectEqual(404, (try f.get("/__boink/test/test-clock.js")).status);
    try testing.expect(!contains((try f.get("/?manual-time")).body, "test-clock"));
}

test "devserve testing: a page of the app server goes as it comes" {
    var p: ProxyFixture = undefined;
    try p.init(.{});
    defer p.deinit();
    p.f.s.opts.testing = true;
    const r = try p.f.get("/page");
    try testing.expectEqualStrings(FakeUpstream.page, r.body);
}

test "devserve mounts: a request goes to the app of its base, and events to the app of its name" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("www/robots.txt", "project");
    try f.write("www/both.txt", "project");
    try f.write("shop/site/index.html", "<body>shop</body>");
    try f.write("shop/www/both.txt", "shop");
    try f.write("shop/www/shop.txt", "shop");
    try f.write("admin/site/index.html", "<body>admin</body>");
    try f.write("dir/dev-client.js", "client");
    try f.write("dir/runtime.js", start_line);
    const root_www = try f.path("www");
    const shop = try f.s.mount(.{ .port = 0, .www = try f.path("shop/www"), .out = try f.path("shop"), .dir = try f.path("dir"), .app_name = "shop", .base = "/", .root_www = root_www, .log = f.log });
    const admin = try f.s.mount(.{ .port = 0, .www = try f.path("admin/www"), .out = try f.path("admin"), .dir = try f.path("dir"), .app_name = "admin", .base = "/admin", .log = f.log });

    try testing.expect(contains((try f.get("/")).body, "shop<script type=\"module\" src=\"/__boink/dev.js?build=0&app=shop\">"));
    for ([_][]const u8{ "/admin", "/admin/", "/admin/users/1" }) |url|
        try testing.expect(contains((try f.get(url)).body, "admin<script type=\"module\" src=\"/__boink/dev.js?build=0&app=admin\">"));
    // `/administrator` is not below `/admin`: a route of the app at `/`.
    try testing.expect(contains((try f.get("/administrator")).body, "app=shop"));
    try testing.expectEqualStrings("project", (try f.get("/robots.txt")).body);
    try testing.expectEqualStrings("shop", (try f.get("/both.txt")).body);
    // The files of the root are not below the base of another app.
    try testing.expectEqual(404, (try f.get("/admin/robots.txt")).status);
    try testing.expectEqual(404, (try f.get("/admin/shop.txt")).status);
    try testing.expectEqualStrings("client", (try f.get("/__boink/dev.js?build=1&app=admin")).body);
    // Each app keeps its model under its own key.
    try testing.expect(contains((try f.get("/admin/_boink/runtime.js")).body, "'boink-dev-keep:admin'"));
    try testing.expect(contains((try f.get("/_boink/runtime.js")).body, "'boink-dev-keep:shop'"));

    var a: Events = undefined;
    var b: Events = undefined;
    try a.openAt(&f, "/__boink/events?app=shop");
    defer a.close();
    try b.openAt(&f, "/__boink/events?app=admin");
    defer b.close();
    _ = try a.next();
    _ = try b.next();
    try shop.post(.{ .reload = .{ .build = 4, .nokeep = "" } });
    try admin.post(.{ .fail = "no" });
    // A message of the front server is one of each app.
    try f.s.post(.{ .css = "x.css" });
    try testing.expectEqualStrings("event: reload\ndata: {\"build\":4,\"nokeep\":\"\"}", try a.next());
    try testing.expectEqualStrings("event: css\ndata: {\"path\":\"x.css\"}", try a.next());
    try testing.expectEqualStrings("event: fail\ndata: {\"text\":\"no\"}", try b.next());
    try testing.expectEqualStrings("event: css\ndata: {\"path\":\"x.css\"}", try b.next());
}

test "devserve mounts: with no app at /, a path of no app is a file of the project or 404" {
    var f: Fixture = undefined;
    try f.init(15_000);
    defer f.deinit();
    try f.write("www/robots.txt", "project");
    try f.write("admin/site/index.html", "<body>admin</body>");
    _ = try f.s.mount(.{ .port = 0, .www = try f.path("admin/www"), .out = try f.path("admin"), .app_name = "admin", .base = "/admin", .log = f.log });
    try testing.expectEqualStrings("project", (try f.get("/robots.txt")).body);
    try testing.expectEqual(404, (try f.get("/")).status);
    try testing.expectEqual(404, (try f.get("/users")).status);
    try testing.expect(contains((try f.get("/admin/users")).body, "admin"));
}
