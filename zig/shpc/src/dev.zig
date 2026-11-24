//! `shpc dev` on the web host, level 1 (docs/SHPC_DESIGN.md 12.1, D1).
//!
//!   shpc dev [--port=N] [--poll-ms=N] [--max-seconds=N] [--server=dev.mjs] [shpc build options] app.roc
//!
//! It starts the web dev server (platforms/shpadoinkle/www/dev.mjs, Node), builds the app
//! with `shpc build` into <app dir>/.shpc/<app>/web/app.wasm, and polls the stamps of the
//! app directory's files (not subdirectories, no inotify). A change starts a build. A good
//! build tells the server `reload`, a failed one prints its report and tells the server
//! `fail` with it; the page shows it and keeps the last good build. A change in <app dir>/www/
//! reloads the page with no build. The messages go to the server's stdin, one JSON object
//! per line; when shpc ends, the server's stdin ends and the server ends too.
//! The server is a separate file and the build is a normal `shpc build`, so a release build
//! is the same with or without dev mode.

const std = @import("std");
const Io = std.Io;

const Opts = struct {
    port: []const u8 = "8788",
    poll_ms: i64 = 100,
    max_seconds: i64 = 0,
    server: ?[]const u8 = null,
};

pub fn main(a: std.mem.Allocator, io: Io, env: *std.process.Environ.Map, args: []const [:0]const u8) !u8 {
    var o: Opts = .{};
    var pass: std.ArrayList([]const u8) = .empty;
    var app: ?[]const u8 = null;
    var has_opt = false;
    var k: usize = 0;
    while (k < args.len) : (k += 1) {
        const x: []const u8 = args[k];
        if (std.mem.startsWith(u8, x, "--port=")) {
            o.port = x[7..];
        } else if (std.mem.startsWith(u8, x, "--poll-ms=")) {
            o.poll_ms = std.fmt.parseInt(i64, x[10..], 10) catch return usage(io);
        } else if (std.mem.startsWith(u8, x, "--max-seconds=")) {
            o.max_seconds = std.fmt.parseInt(i64, x[14..], 10) catch return usage(io);
        } else if (std.mem.startsWith(u8, x, "--server=")) {
            o.server = x[9..];
        } else if (std.mem.eql(u8, x, "--replace-dep") and k + 2 < args.len) {
            try pass.appendSlice(a, &.{ x, args[k + 1], args[k + 2] });
            k += 2;
        } else if (app == null and x.len > 0 and x[0] != '-' and std.mem.endsWith(u8, x, ".roc")) {
            app = x;
        } else if (std.mem.startsWith(u8, x, "--output=") or std.mem.startsWith(u8, x, "--target=")) {
            return usage(io);
        } else {
            if (std.mem.startsWith(u8, x, "--opt=")) has_opt = true;
            try pass.append(a, x);
        }
    }
    const app_path = app orelse return usage(io);
    // A dev build is fast (about 0.3 s for TodoMVC, against 1.5 to 2.2 s with --opt=speed).
    if (!has_opt) try pass.append(a, "--opt=dev");
    // The web host's wasm options, as scripts/roc-build-app.sh gives them.
    try pass.appendSlice(a, &.{ "--target=wasm32", "--wasm-memory=0", "--wasm-stack-size=1048576" });

    const cwd = Io.Dir.cwd();
    const app_dir = std.fs.path.dirname(app_path) orelse ".";
    const name = std.fs.path.stem(app_path);
    const top = try std.fs.path.join(a, &.{ app_dir, ".shpc" });
    const web = try std.fs.path.join(a, &.{ top, name, "web" });
    try cwd.createDirPath(io, web);
    // As `shpc build`: the directory ignores itself.
    if (cwd.statFile(io, try std.fs.path.join(a, &.{ top, ".gitignore" }), .{})) |_| {} else |_| {
        try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ top, ".gitignore" }), .data = "*\n" });
    }
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const web_abs = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, web });
    const www = try std.fs.path.join(a, &.{ app_dir, "www" });
    const www_abs = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, www });
    const next = try std.fs.path.join(a, &.{ web_abs, "next.wasm" });
    const self = try std.process.executablePathAlloc(io, a);

    const script = o.server orelse try findServer(a, io, self) orelse {
        try say(io, "shpc dev: cannot find platforms/shpadoinkle/www/dev.mjs (give --server=PATH)\n", .{});
        return 2;
    };
    const node = env.get("NODE") orelse "node";
    var server = std.process.spawn(io, .{
        .argv = &.{ node, script, o.port, www_abs, web_abs },
        .stdin = .pipe,
        .stdout = .pipe,
    }) catch |e| {
        try say(io, "shpc dev: cannot run {s}: {s}\n", .{ node, @errorName(e) });
        return 2;
    };
    defer server.kill(io);
    // The server prints its URL when it listens; nothing (EOF) when it could not start.
    var line_buf: [256]u8 = undefined;
    var out = server.stdout.?.readerStreaming(io, &line_buf);
    const url = out.interface.takeDelimiterExclusive('\n') catch {
        try say(io, "shpc dev: the dev server did not start\n", .{});
        return 1;
    };
    try say(io, "shpc dev: {s} (watching {s})\n", .{ url, app_dir });

    var dev: Dev = .{ .io = io, .server = &server, .self = self, .pass = pass.items, .app = app_path, .next = next, .web = web_abs };
    try dev.build();
    var app_stamp = stamp(io, app_dir);
    var www_stamp = stamp(io, www);
    const start = now(io);
    while (o.max_seconds == 0 or now(io) - start < o.max_seconds * std.time.ms_per_s) {
        try io.sleep(.fromMilliseconds(o.poll_ms), .awake);
        var s = stamp(io, app_dir);
        if (s != app_stamp) {
            // Wait until the files stay the same for one poll (an editor may write in steps).
            while (true) {
                try io.sleep(.fromMilliseconds(o.poll_ms), .awake);
                const s2 = stamp(io, app_dir);
                if (s2 == s) break;
                s = s2;
            }
            app_stamp = s;
            try dev.build();
        }
        const w = stamp(io, www);
        if (w != www_stamp) {
            www_stamp = w;
            if (dev.good > 0) try dev.send("{{\"type\":\"reload\",\"build\":{d}}}\n", .{dev.good}) else {}
        }
    }
    try say(io, "shpc dev: stopped after {d} s (--max-seconds)\n", .{o.max_seconds});
    return 0;
}

const Dev = struct {
    io: Io,
    server: *std.process.Child,
    self: []const u8,
    pass: []const []const u8,
    app: []const u8,
    next: []const u8,
    web: []const u8,
    /// Builds started, and the number of the last good one (0: none yet).
    builds: u32 = 0,
    good: u32 = 0,

    fn build(d: *Dev) !void {
        const io = d.io;
        // Each build gets its own arena, so a long session does not grow.
        var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        d.builds += 1;
        const t0 = now(io);
        Io.Dir.cwd().deleteFile(io, d.next) catch {};
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{ d.self, "build" });
        try argv.appendSlice(a, d.pass);
        try argv.appendSlice(a, &.{ try std.fmt.allocPrint(a, "--output={s}", .{d.next}), d.app });
        const res = std.process.run(a, io, .{
            .argv = argv.items,
            .timeout = .{ .duration = .{ .raw = .fromSeconds(300), .clock = .awake } },
        }) catch |e| {
            try say(io, "shpc dev: build {d} did not run: {s}\n", .{ d.builds, @errorName(e) });
            return d.send("{{\"type\":\"fail\",\"text\":{f}}}\n", .{std.json.fmt(@errorName(e), .{})});
        };
        const report = try std.mem.concat(a, u8, &.{ res.stdout, res.stderr });
        const ms = now(io) - t0;
        const made = if (Io.Dir.cwd().statFile(io, d.next, .{})) |_| true else |_| false;
        // roc exits 0 even when it reports errors, so its summary line decides (as in
        // scripts/roc-build-app.sh). A build with warnings only is good.
        if (made and errorsIn(report) == 0) {
            try Io.Dir.cwd().rename(d.next, Io.Dir.cwd(), try std.fs.path.join(a, &.{ d.web, "app.wasm" }), io);
            d.good = d.builds;
            // The report of a clean build says nothing; one with warnings goes to the terminal.
            if (std.mem.indexOf(u8, report, "0 errors and 0 warnings") == null and
                std.mem.trim(u8, report, " \n\r\t").len > 0) try say(io, "{s}", .{report});
            try say(io, "shpc dev: build {d} ok in {d} ms\n", .{ d.builds, ms });
            return d.send("{{\"type\":\"reload\",\"build\":{d}}}\n", .{d.good});
        }
        const text = if (std.mem.trim(u8, report, " \n\r\t").len > 0) report else "the build made no output";
        try say(io, "{s}\nshpc dev: build {d} failed in {d} ms; the page keeps the last good build\n", .{ text, d.builds, ms });
        return d.send("{{\"type\":\"fail\",\"text\":{f}}}\n", .{std.json.fmt(text, .{})});
    }

    fn send(d: *Dev, comptime fmt: []const u8, args: anytype) !void {
        var buf: [64 << 10]u8 = undefined;
        var w = d.server.stdin.?.writerStreaming(d.io, &buf);
        w.interface.print(fmt, args) catch return error.DevServerGone;
        w.interface.flush() catch return error.DevServerGone;
    }
};

/// The number of errors in roc's summary line (`N errors and M warnings`), 0 without one.
fn errorsIn(report: []const u8) u64 {
    var n: u64 = 0;
    var lines = std.mem.splitScalar(u8, report, '\n');
    while (lines.next()) |l| {
        const at = std.mem.indexOf(u8, l, " error") orelse continue;
        if (std.mem.indexOf(u8, l[at..], " and ") == null or std.mem.indexOf(u8, l, " warning") == null) continue;
        var s = at;
        while (s > 0 and std.ascii.isDigit(l[s - 1])) s -= 1;
        n = std.fmt.parseInt(u64, l[s..at], 10) catch continue;
    }
    return n;
}

/// One number for the names, sizes and times of the files in `dir` (not subdirectories,
/// not dot files); 0 when it is not there. The order of the entries does not count.
fn stamp(io: Io, dir_path: []const u8) u64 {
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return 0;
    defer dir.close(io);
    var it = dir.iterate();
    var sum: u64 = 0;
    while (it.next(io) catch null) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        if (!(e.kind == .file or e.kind == .sym_link)) continue;
        const st = dir.statFile(io, e.name, .{}) catch continue;
        var h = std.hash.Wyhash.init(0);
        h.update(e.name);
        h.update(std.mem.asBytes(&st.size));
        h.update(std.mem.asBytes(&st.mtime.nanoseconds));
        sum +%= h.final();
    }
    return sum;
}

/// dev.mjs: next to shpc's own tree (zig-out/bin/shpc), else under the current directory.
fn findServer(a: std.mem.Allocator, io: Io, self: []const u8) !?[]const u8 {
    const rel = "platforms/shpadoinkle/www/dev.mjs";
    const bin = std.fs.path.dirname(self) orelse ".";
    for ([_][]const u8{ try std.fs.path.resolveAlloc(a, &.{ bin, "..", "..", rel }), rel }) |p| {
        if (Io.Dir.cwd().statFile(io, p, .{})) |_| return p else |_| {}
    }
    return null;
}

fn now(io: Io) i64 {
    return @intCast(@divTrunc(Io.Clock.awake.now(io).toNanoseconds(), std.time.ns_per_ms));
}

fn say(io: Io, comptime fmt: []const u8, args: anytype) !void {
    var buf: [4096]u8 = undefined;
    var w = Io.File.stderr().writerStreaming(io, &buf);
    try w.interface.print(fmt, args);
    try w.interface.flush();
}

fn usage(io: Io) !u8 {
    try say(io, "usage: shpc dev [--port=N] [--poll-ms=N] [--max-seconds=N] [--server=dev.mjs] [shpc build options] app.roc\n", .{});
    return 2;
}

test "errorsIn reads roc's summary line" {
    try std.testing.expectEqual(@as(u64, 0), errorsIn("Found 0 errors and 2 warnings in 1 ms\n"));
    try std.testing.expectEqual(@as(u64, 3), errorsIn("x\nFound 3 errors and 0 warnings\n"));
    try std.testing.expectEqual(@as(u64, 1), errorsIn("1 error and 1 warning found"));
    try std.testing.expectEqual(@as(u64, 0), errorsIn("no summary"));
}
