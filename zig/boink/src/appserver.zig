//! The app's own server in `boink dev` and `boink test --host=web` (web-tooling 3.1.2 and 3.1.4):
//! the program that the `server` of `Build.roc` names (`readServer`), built with `boink build`, run
//! on a free port behind the dev server (devserve.zig `Upstream`), and stopped by PID.
//!
//! | Environment of the server | Value                                              |
//! |---------------------------|----------------------------------------------------|
//! | `PATH`, `HOME`, `TMPDIR`  | boink's own                                        |
//! | `HOST`                    | `127.0.0.1`                                        |
//! | `PORT`                    | a free port that the system gave (bind to 0, read, close) |
//! | `BOINK_WWW`               | the dev site, `<app dir>/.boink/<app>/web/site`    |
//! | `BOINK_DEV`               | `1`                                                |
//! | `.env` pairs              | as `Build.roc` gives them                          |
//!
//! Each line that the server writes to stdout or stderr goes to boink's stderr (or `log`) with the
//! prefix `server: `. The last `tail_len` lines are kept for the report when the server stops by itself.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const pluginm = @import("plugin.zig");
const projectm = @import("project.zig");
const runnerm = @import("runner.zig");
const schemam = @import("schema.zig");
const devm = @import("dev.zig");

/// The lines of the server that the report of a stop holds.
pub const tail_len = 40;
/// How long `start` waits for the server to accept a connection.
const ready_ms = 30_000;
const ready_poll_ms = 50;
/// How long `stop` waits after SIGTERM before SIGKILL.
const term_ms = 3_000;
/// The environment variables of boink that the server gets.
const passed_env = [_][]const u8{ "PATH", "HOME", "TMPDIR" };

extern "kernel32" fn GetProcessId(process: std.os.windows.HANDLE) callconv(.winapi) u32;

pub const AppServer = struct {
    io: Io,
    /// Thread-safe: the log tasks use it too.
    gpa: std.mem.Allocator,
    /// boink itself, which builds the server program.
    self: []const u8,
    /// The options of the client build that the server build takes too (`buildOptions`).
    build_opts: []const []const u8,
    app_dir: []const u8,
    /// The server file, from the app directory.
    file: []const u8 = "",
    pairs: []const pluginm.EnvVar = &.{},
    /// Where the program runs from, and where a build writes the next one.
    exe: []const u8,
    next: []const u8,
    /// `BOINK_WWW`.
    www: []const u8,
    /// boink's environment.
    env: *const std.process.Environ.Map,
    /// Where the server's lines go; null: boink's stderr.
    log: ?Io.File = null,

    child: ?std.process.Child = null,
    /// The port of the running server.
    port: u16 = 0,
    /// The two tasks that log the server's output.
    logs: Io.Group = .init,
    live_logs: std.atomic.Value(u32) = .init(0),
    /// Guards `tail` and the writes to stderr.
    mutex: Io.Mutex = .init,
    tail: [tail_len][]u8 = @splat(&.{}),
    tail_next: usize = 0,

    /// `boink build` of the server file into `next`. Null when it made the program, else the report.
    pub fn build(s: *AppServer, a: std.mem.Allocator) !?[]const u8 {
        const cwd = Io.Dir.cwd();
        cwd.deleteFile(s.io, s.next) catch {};
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{ s.self, "build" });
        try argv.appendSlice(a, s.build_opts);
        try argv.appendSlice(a, &.{ try std.fmt.allocPrint(a, "--output={s}", .{s.next}), try std.fs.path.join(a, &.{ s.app_dir, s.file }) });
        const res = std.process.run(a, s.io, .{
            .argv = argv.items,
            .timeout = .{ .duration = .{ .raw = .fromSeconds(300), .clock = .awake } },
        }) catch |e| return try std.fmt.allocPrint(a, "the build did not run: {s}", .{@errorName(e)});
        const report = try std.mem.concat(a, u8, &.{ res.stdout, res.stderr });
        const made = if (cwd.statFile(s.io, s.next, .{})) |_| true else |_| false;
        // As the client build: roc's summary line decides; a build with warnings only is good.
        if (made and devm.errorsIn(report) == 0) return null;
        return if (std.mem.trim(u8, report, " \n\r\t").len > 0) report else "the build made no program";
    }

    /// Stop the running server, put the program of the last build in its place, start it on a free
    /// port and wait until the port accepts a connection. Null when it is ready, else why not.
    pub fn restart(s: *AppServer, a: std.mem.Allocator, use_next: bool) !?[]const u8 {
        s.stop();
        if (use_next) try Io.Dir.cwd().rename(s.next, Io.Dir.cwd(), s.exe, s.io);
        return s.start(a);
    }

    fn start(s: *AppServer, a: std.mem.Allocator) !?[]const u8 {
        const io = s.io;
        if (try envProblem(a, s.pairs)) |why| return why;
        s.port = freePort(io) catch |e| return try std.fmt.allocPrint(a, "no free port for the server: {s}", .{@errorName(e)});
        var env = try s.serverEnv(a);
        s.clearTail();
        var child = std.process.spawn(io, .{
            .argv = &.{s.exe},
            .cwd = .{ .path = s.app_dir },
            .environ_map = &env,
            .stdin = .ignore,
            .stdout = .pipe,
            .stderr = .pipe,
        }) catch |e| return try std.fmt.allocPrint(a, "cannot start {s}: {s}", .{ s.exe, @errorName(e) });
        // The log tasks own the pipes, so the reap of the child closes nothing.
        const pipes = [_]Io.File{ child.stdout.?, child.stderr.? };
        child.stdout = null;
        child.stderr = null;
        s.child = child;
        // The dev server needs concurrency too, so it is there.
        for (pipes) |pipe| {
            _ = s.live_logs.fetchAdd(1, .seq_cst);
            try s.logs.concurrent(io, logLines, .{ s, pipe });
        }
        return s.waitReady(a);
    }

    /// Poll the port each `ready_poll_ms` until it accepts, at most `ready_ms`.
    fn waitReady(s: *AppServer, a: std.mem.Allocator) !?[]const u8 {
        const io = s.io;
        const address = try Io.net.IpAddress.parseIp4("127.0.0.1", s.port);
        var waited: u32 = 0;
        while (waited < ready_ms) : (waited += ready_poll_ms) {
            if (address.connect(io, .{ .mode = .stream })) |stream| {
                stream.close(io);
                return null;
            } else |e| if (e == error.Canceled) return error.Canceled;
            if (s.ended()) |end| return try s.stoppedReport(a, end);
            if (devm.interrupted()) return "boink dev ends";
            try io.sleep(.fromMilliseconds(ready_poll_ms), .awake);
        }
        s.stop();
        return try std.fmt.allocPrint(a, "the server did not accept a connection on port {d} within {d} s. Does it listen on HOST and PORT?", .{ s.port, ready_ms / std.time.ms_per_s });
    }

    /// The server has ended by itself (it is reaped now), or null while it runs or when none runs.
    pub fn ended(s: *AppServer) ?devm.Ended {
        const c = &(s.child orelse return null);
        if (builtin.os.tag == .windows) return null;
        const end = devm.reap(c.id orelse return null) orelse return null;
        s.child = null;
        s.waitLogs();
        return end;
    }

    /// The text of a stop of the server by itself: the code, then its last lines.
    pub fn stoppedReport(s: *AppServer, a: std.mem.Allocator, end: devm.Ended) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try out.print(a, "the server stopped ({s} {d})", .{ if (end.signal) "signal" else "exit", end.code });
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        var first = true;
        for (0..tail_len) |k| {
            const line = s.tail[(s.tail_next + k) % tail_len];
            if (line.len == 0) continue;
            if (first) try out.appendSlice(a, ". Its last lines:");
            first = false;
            try out.print(a, "\n{s}", .{line});
        }
        return out.items;
    }

    /// SIGTERM, at most `term_ms`, then SIGKILL (Windows: `TerminateProcess` at once).
    pub fn stop(s: *AppServer) void {
        const io = s.io;
        const c = &(s.child orelse return);
        defer s.child = null;
        defer s.waitLogs();
        if (builtin.os.tag == .windows) return c.kill(io);
        const id = c.id orelse return;
        std.posix.kill(id, .TERM) catch {};
        var waited: u32 = 0;
        while (waited < term_ms) : (waited += ready_poll_ms) {
            if (devm.reap(id) != null) {
                c.id = null;
                return;
            }
            io.sleep(.fromMilliseconds(ready_poll_ms), .awake) catch {};
        }
        devm.say(io, "boink dev: the server did not end within {d} s of SIGTERM: killed\n", .{term_ms / std.time.ms_per_s}) catch {};
        c.kill(io);
    }

    /// The PID of the running server, for the log line.
    pub fn pid(s: *const AppServer) ?u32 {
        const id = (if (s.child) |c| c.id else null) orelse return null;
        // On Windows, `Child.Id` is the handle of the process.
        return if (builtin.os.tag == .windows) GetProcessId(id) else @intCast(id);
    }

    pub fn deinit(s: *AppServer) void {
        s.stop();
        s.logs.cancel(s.io);
        s.clearTail();
    }

    /// The log tasks end when the pipes close. A child of the server can hold them open: then
    /// they are canceled after a short wait.
    fn waitLogs(s: *AppServer) void {
        var waited: u32 = 0;
        while (s.live_logs.load(.seq_cst) > 0 and waited < 500) : (waited += 10) s.io.sleep(.fromMilliseconds(10), .awake) catch break;
        // Both release the tasks' resources, so the group serves the next start.
        if (s.live_logs.load(.seq_cst) > 0) s.logs.cancel(s.io) else s.logs.await(s.io) catch {};
    }

    fn serverEnv(s: *const AppServer, a: std.mem.Allocator) !std.process.Environ.Map {
        var env: std.process.Environ.Map = .init(a);
        for (passed_env) |name| if (s.env.get(name)) |v| try env.put(name, v);
        var port_buf: [8]u8 = undefined;
        try env.put("HOST", "127.0.0.1");
        try env.put("PORT", try std.fmt.bufPrint(&port_buf, "{d}", .{s.port}));
        try env.put("BOINK_WWW", s.www);
        try env.put("BOINK_DEV", "1");
        for (s.pairs) |p| try env.put(p.name, p.value);
        return env;
    }

    fn clearTail(s: *AppServer) void {
        s.mutex.lockUncancelable(s.io);
        defer s.mutex.unlock(s.io);
        for (&s.tail) |*line| {
            s.gpa.free(line.*);
            line.* = &.{};
        }
        s.tail_next = 0;
    }

    /// One line of the server: to stderr with the prefix, and into the tail.
    fn logLine(s: *AppServer, line: []const u8) void {
        const text = std.mem.trimEnd(u8, line, "\r");
        const io = s.io;
        s.mutex.lockUncancelable(io);
        defer s.mutex.unlock(io);
        var buf: [1024]u8 = undefined;
        var w = (s.log orelse Io.File.stderr()).writerStreaming(io, &buf);
        w.interface.print("server: {s}\n", .{text}) catch {};
        w.interface.flush() catch {};
        const copy = s.gpa.dupe(u8, text) catch return;
        s.gpa.free(s.tail[s.tail_next]);
        s.tail[s.tail_next] = copy;
        s.tail_next = (s.tail_next + 1) % tail_len;
    }

    fn logLines(s: *AppServer, pipe: Io.File) Io.Cancelable!void {
        defer _ = s.live_logs.fetchSub(1, .seq_cst);
        defer pipe.close(s.io);
        var buf: [8192]u8 = undefined;
        var r = pipe.readerStreaming(s.io, &buf);
        while (true) {
            const line = r.interface.takeDelimiter('\n') catch |e| switch (e) {
                // A line longer than the buffer: its first part as a line.
                error.StreamTooLong => blk: {
                    const part = r.interface.buffered();
                    r.interface.toss(part.len);
                    break :blk part;
                },
                error.ReadFailed => return if (r.err) |re| (if (re == error.Canceled) error.Canceled else {}) else {},
            } orelse return;
            s.logLine(line);
        }
    }
};

/// What `readServer` needs: the app and the roc of its build.
pub const Source = struct {
    roc: []const u8,
    app_dir: []const u8,
    /// The app's name: the stem of its file.
    name: []const u8,
    env: *const std.process.Environ.Map,
};

/// The `server` of the app's `Build.roc`, from the plugin runner that the last build of the app
/// stored; null when it names none. `error.ServerUnread` after the reason in `err`.
pub fn readServer(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), src: Source) !?projectm.Server {
    const build_src = Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ src.app_dir, runnerm.build_file }), a, .limited(16 << 20)) catch "";
    // Only a `Build.roc` with the word needs its runner.
    if (std.mem.indexOf(u8, build_src, "server") == null) return null;
    const loaded = try runnerm.load(a, io, err, .{
        .roc = src.roc,
        .app_dir = src.app_dir,
        .name = src.name,
        .schema = schemam.html.name,
        .env = src.env,
    }) orelse return error.ServerUnread;
    defer loaded.finish();
    return loaded.server;
}

/// A port that the system gives on 127.0.0.1 (bind to port 0, read it, close it).
fn freePort(io: Io) !u16 {
    const address = try Io.net.IpAddress.parseIp4("127.0.0.1", 0);
    var server = try address.listen(io, .{});
    defer server.deinit(io);
    return server.socket.address.getPort();
}

/// Why the `.env` pairs cannot go into an environment (an empty name, or a name with `=`), or null.
pub fn envProblem(a: std.mem.Allocator, pairs: []const pluginm.EnvVar) !?[]const u8 {
    for (pairs) |p| {
        const why: []const u8 = if (p.name.len == 0) "is empty" else if (std.mem.indexOfScalar(u8, p.name, '=') != null) "has `=`" else if (std.mem.indexOfScalar(u8, p.name, 0) != null or std.mem.indexOfScalar(u8, p.value, 0) != null) "has a NUL byte" else continue;
        return try std.fmt.allocPrint(a, "the name `{s}` of `.env` in Build.roc {s}. Give a name such as `GREETS_DB`.", .{ p.name, why });
    }
    return null;
}

/// The options of the client build that the server build takes too: `--roc=` and the cache and job
/// flags. Not the wasm options, `--opt=`, `--dev-keep` or the platform replacements of the client.
pub fn buildOptions(a: std.mem.Allocator, pass: []const []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var k: usize = 0;
    while (k < pass.len) : (k += 1) {
        const x = pass[k];
        if (std.mem.eql(u8, x, "--replace-dep")) {
            k += 2;
        } else if (std.mem.startsWith(u8, x, "--roc=") or std.mem.eql(u8, x, "--no-cache") or
            std.mem.startsWith(u8, x, "--jobs") or std.mem.startsWith(u8, x, "-j"))
        {
            try out.append(a, x);
        }
    }
    return out.items;
}

test "appserver: envProblem refuses an empty name and a name with =" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expect(try envProblem(a, &.{ .{ .name = "GREETS_DB", .value = ":memory:" }, .{ .name = "A", .value = "x=y" } }) == null);
    const empty = (try envProblem(a, &.{.{ .name = "", .value = "1" }})).?;
    try std.testing.expect(std.mem.indexOf(u8, empty, "is empty") != null);
    const eq = (try envProblem(a, &.{ .{ .name = "OK", .value = "1" }, .{ .name = "A=B", .value = "1" } })).?;
    try std.testing.expect(std.mem.indexOf(u8, eq, "`A=B`") != null and std.mem.indexOf(u8, eq, "has `=`") != null);
}

test "appserver: buildOptions keeps roc and the cache, not the client's wasm options" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try buildOptions(arena.allocator(), &.{ "--roc=r", "--opt=dev", "--target=wasm32", "--wasm-stack-size=1048576", "--replace-dep", "a", "b", "--dev-keep", "--no-cache", "-j2" });
    try std.testing.expectEqual(@as(usize, 3), got.len);
    try std.testing.expectEqualStrings("--roc=r", got[0]);
    try std.testing.expectEqualStrings("--no-cache", got[1]);
    try std.testing.expectEqualStrings("-j2", got[2]);
}
