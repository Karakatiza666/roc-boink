//! `boink dev` on the web host, levels 1 and 2 (docs/TEMPLATES_DESIGN.md 12.1, D1 and D2).
//!
//!   boink dev [--port=N] [--poll-ms=N] [--max-seconds=N] [--server=dev.mjs] [boink build options] app.roc
//!
//! It starts the web dev server (platforms/web/www/dev.mjs, Node), builds the app
//! with `boink build` into <app dir>/.boink/<app>/web/app.wasm, and polls the stamps of the
//! app directory's files (not subdirectories, no inotify). A change starts a build. A good
//! build tells the server `reload`, a failed one prints its report and tells the server
//! `fail` with it; the page shows it and keeps the last good build. A change in <app dir>/www/
//! reloads the page with no build. The messages go to the server's stdin, one JSON object
//! per line; when boink ends, the server's stdin ends and the server ends too.
//! Level 2: a template app builds on the dev platform (platforms/web/dev.roc, made by
//! zig build: the check host with the app's op list and `dev_specs`). When only `.boink` files
//! changed, boink emits their modules; when the code is the same as in the running build
//! (markup.zig), it sends the new root spec (`specs`) and runs no build. The page swaps its
//! op list and keeps the model. Any other edit is level 1.
//! The server is a separate file and the build is a normal `boink build`, so a release build
//! is the same with or without dev mode.
//! Level 3 (docs/DEV-MODEL-KEEP.md 7.1, D4b): each build is `boink build --dev-keep`. It stages
//! every app (L3 too), adds the generated `keep` when the app has none (keep.zig), and
//! builds on the platform's `keep` flavor (keep.roc, gates-keep.roc, dev-keep.roc, made by
//! zig build). A model with no codec builds without it, and one line names the type. The
//! build's keep state is in `.boink/<app>.keep` (`on <flavor>` or `off <hash> <reason>`).
//! D4d: each `reload` message carries `nokeep`, that reason ("" when the build has `keep`).
//! The page saves the model when it goes and puts it in the new instance before `start`
//! (dev-client.js, dev.mjs). The line per reload, `kept (N bytes)` or `not kept: <reason>;
//! fresh start`, comes from the page through the dev server's stderr, which is this terminal.

const std = @import("std");
const Io = std.Io;
const markup = @import("markup.zig");
const flavor = @import("flavor.zig");
const keepm = @import("keep.zig");

const Opts = struct {
    port: []const u8 = "8788",
    /// A level-2 edit reaches the page in about two polls, so the poll is short (a stat of
    /// each file of one directory).
    poll_ms: i64 = 25,
    max_seconds: i64 = 0,
    server: ?[]const u8 = null,
};

pub fn main(a: std.mem.Allocator, io: Io, env: *std.process.Environ.Map, args: []const [:0]const u8) !u8 {
    var o: Opts = .{};
    var pass: std.ArrayList([]const u8) = .empty;
    var app: ?[]const u8 = null;
    var has_opt = false;
    var has_dep = false;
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
            has_dep = true;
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
    // Level 3: the copy gets `keep`, the build the keep flavor (main.zig `keepPlan`).
    try pass.append(a, "--dev-keep");

    const cwd = Io.Dir.cwd();
    const app_dir = std.fs.path.dirname(app_path) orelse ".";
    const name = std.fs.path.stem(app_path);
    const top = try std.fs.path.join(a, &.{ app_dir, ".boink" });
    const web = try std.fs.path.join(a, &.{ top, name, "web" });
    try cwd.createDirPath(io, web);
    // As `boink build`: the directory ignores itself.
    if (cwd.statFile(io, try std.fs.path.join(a, &.{ top, ".gitignore" }), .{})) |_| {} else |_| {
        try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ top, ".gitignore" }), .data = "*\n" });
    }
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    const web_abs = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, web });
    const www = try std.fs.path.join(a, &.{ app_dir, "www" });
    const www_abs = try std.fs.path.resolveAlloc(a, &.{ cwd_abs, www });
    const next = try std.fs.path.join(a, &.{ web_abs, "next.wasm" });
    const self = try std.process.executablePathAlloc(io, a);

    // Level 2 needs the app's op list: a template app on the web platform builds on the dev
    // platform (the check host with `dev_specs`). Another platform, or the user's own
    // --replace-dep, stays at level 1.
    var level2 = false;
    const app_src = cwd.readFileAlloc(io, app_path, a, .limited(1 << 20)) catch "";
    if (hasBoink(io, app_dir) and !has_dep) if (devFlavor(app_src)) |f| {
        if (try findPlatform(a, io, self, f.base.platform, f.dev)) |dir| {
            try pass.appendSlice(a, &.{ "--replace-dep", try std.fs.path.join(a, &.{ dir, f.base.file }), try std.fs.path.join(a, &.{ dir, f.dev }) });
            level2 = true;
        } else try say(io, "boink dev: no platforms/{s}/{s} (run zig build): level 1 only\n", .{ @tagName(f.base.platform), f.dev });
    };

    const script = o.server orelse try findServer(a, io, self) orelse {
        try say(io, "boink dev: cannot find platforms/web/www/dev.mjs (give --server=PATH)\n", .{});
        return 2;
    };
    const node = env.get("NODE") orelse "node";
    var server = std.process.spawn(io, .{
        .argv = &.{ node, script, o.port, www_abs, web_abs },
        .stdin = .pipe,
        .stdout = .pipe,
    }) catch |e| {
        try say(io, "boink dev: cannot run {s}: {s}\n", .{ node, @errorName(e) });
        return 2;
    };
    defer server.kill(io);
    // The server prints its URL when it listens; nothing (EOF) when it could not start.
    var line_buf: [256]u8 = undefined;
    var out = server.stdout.?.readerStreaming(io, &line_buf);
    const url = out.interface.takeDelimiterExclusive('\n') catch {
        try say(io, "boink dev: the dev server did not start\n", .{});
        return 1;
    };
    try say(io, "boink dev: {s} (watching {s})\n", .{ url, app_dir });

    var dev: Dev = .{ .io = io, .server = &server, .self = self, .pass = pass.items, .app = app_path, .next = next, .web = web_abs, .app_dir = app_dir, .stage = try std.fs.path.join(a, &.{ top, name }), .level2 = level2 };
    try dev.build();
    var app_stamp = stamp(io, app_dir);
    var www_stamp = stamp(io, www);
    const start = now(io);
    while (o.max_seconds == 0 or now(io) - start < o.max_seconds * std.time.ms_per_s) {
        try io.sleep(.fromMilliseconds(o.poll_ms), .awake);
        var s = stamp(io, app_dir);
        if (!std.meta.eql(s, app_stamp)) {
            // Wait until the files stay the same for one poll (an editor may write in steps).
            while (true) {
                try io.sleep(.fromMilliseconds(o.poll_ms), .awake);
                const s2 = stamp(io, app_dir);
                if (std.meta.eql(s2, s)) break;
                s = s2;
            }
            // Only .boink files changed: level 2 when the code is the same, else a build.
            const only_boink = s.other == app_stamp.other;
            app_stamp = s;
            if (!(only_boink and try dev.markupOnly())) try dev.build();
        }
        const w = stamp(io, www);
        if (!std.meta.eql(w, www_stamp)) {
            www_stamp = w;
            if (dev.good > 0) try dev.sendReload() else {}
        }
    }
    try say(io, "boink dev: stopped after {d} s (--max-seconds)\n", .{o.max_seconds});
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
    app_dir: []const u8,
    /// <app dir>/.boink/<app>: the generated modules of the last build.
    stage: []const u8,
    level2: bool,
    /// Builds started, and the number of the last good one (0: none yet).
    builds: u32 = 0,
    good: u32 = 0,
    /// Level-2 changes sent.
    markups: u32 = 0,
    /// Why the last good build has no `keep` (`readNokeep`).
    nokeep_buf: [1024]u8 = undefined,
    nokeep_len: usize = 0,
    /// The modules of the last good build, split (markup.zig), by module name.
    base: std.StringHashMapUnmanaged(markup.Split) = .empty,
    base_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),

    /// Level 2 (D2): when each changed module has the same code as the running build, send
    /// the new root spec and run no build. False: a build is needed.
    fn markupOnly(d: *Dev) !bool {
        if (!d.level2 or d.good == 0) return false;
        const io = d.io;
        var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const t0 = now(io);
        // The module the app's `ops` comes from (`ops = Foo.ops` in app.roc).
        const app_src = Io.Dir.cwd().readFileAlloc(io, d.app, a, .limited(1 << 20)) catch return false;
        const root = rootModule(app_src) orelse return false;
        var data: ?[]const u8 = null;
        const names = try boinkNames(a, io, d.app_dir);
        if (names.items.len != d.base.count()) return false;
        for (names.items) |f| {
            const mod = std.fs.path.stem(f);
            const old = d.base.get(mod) orelse return false;
            const res = std.process.run(a, io, .{
                .argv = &.{ d.self, "emit", try std.fs.path.join(a, &.{ d.app_dir, f }) },
                .timeout = .{ .duration = .{ .raw = .fromSeconds(30), .clock = .awake } },
            }) catch return false;
            if (!(res.term == .exited and res.term.exited == 0)) return false;
            const new = try markup.split(a, res.stdout) orelse return false;
            if (!std.mem.eql(u8, mod, root)) {
                if (!markup.same(old, new)) {
                    try say(io, "boink dev: {s}.boink changed outside the root template: level 1\n", .{mod});
                    return false;
                }
                continue;
            }
            switch (try markup.compare(a, old, new)) {
                .build => |why| {
                    try say(io, "boink dev: {s}.boink: {s}: level 1\n", .{ mod, why });
                    return false;
                },
                .markup => |ops| data = try markup.encode(a, old.spec0, ops),
            }
        }
        const text = data orelse return false;
        d.markups += 1;
        try say(io, "boink dev: markup {d} with no build (level 2) in {d} ms\n", .{ d.markups, now(io) - t0 });
        try d.send("{{\"type\":\"specs\",\"build\":{d},\"seq\":{d},\"data\":{f}}}\n", .{ d.good, d.markups, std.json.fmt(text, .{}) });
        return true;
    }

    /// Keep the modules of the good build that the page now runs.
    fn loadBase(d: *Dev) !void {
        d.base = .empty;
        _ = d.base_arena.reset(.free_all);
        if (!d.level2) return;
        const a = d.base_arena.allocator();
        const names = try boinkNames(a, d.io, d.app_dir);
        for (names.items) |f| {
            const mod = std.fs.path.stem(f);
            const text = Io.Dir.cwd().readFileAlloc(d.io, try std.fs.path.join(a, &.{ d.stage, try std.fmt.allocPrint(a, "{s}.roc", .{mod}) }), a, .limited(16 << 20)) catch continue;
            const s = try markup.split(a, text) orelse continue;
            try d.base.put(a, mod, s);
        }
    }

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
            try say(io, "boink dev: build {d} did not run: {s}\n", .{ d.builds, @errorName(e) });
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
            try d.loadBase();
            // The report of a clean build says nothing; one with warnings goes to the terminal.
            if (std.mem.indexOf(u8, report, "0 errors and 0 warnings") == null and
                std.mem.trim(u8, report, " \n\r\t").len > 0)
            {
                try say(io, "{s}", .{report});
            } else {
                // boink build's own lines (a model with no codec) go to the terminal too.
                var lines = std.mem.splitScalar(u8, report, '\n');
                while (lines.next()) |l| if (std.mem.startsWith(u8, l, "boink dev: ")) try say(io, "{s}\n", .{l});
            }
            try say(io, "boink dev: build {d} ok in {d} ms\n", .{ d.builds, ms });
            d.readNokeep();
            return d.sendReload();
        }
        const text = if (std.mem.trim(u8, report, " \n\r\t").len > 0) report else "the build made no output";
        try say(io, "{s}\nboink dev: build {d} failed in {d} ms; the page keeps the last good build\n", .{ text, d.builds, ms });
        return d.send("{{\"type\":\"fail\",\"text\":{f}}}\n", .{std.json.fmt(text, .{})});
    }

    /// Why the last good build has no `keep`: `off <hash> <reason>` in `.boink/<app>.keep`
    /// (main.zig `writeKeepStatus`); "" for `on`.
    fn readNokeep(d: *Dev) void {
        d.nokeep_len = 0;
        var path_buf: [4096]u8 = undefined;
        const path = std.fmt.bufPrint(&path_buf, "{s}.keep", .{d.stage}) catch return;
        var buf: [1024]u8 = undefined;
        const text = Io.Dir.cwd().readFile(d.io, path, &buf) catch return;
        const line = std.mem.trimEnd(u8, text, "\r\n");
        if (!std.mem.startsWith(u8, line, "off ")) return;
        const at = std.mem.indexOfScalarPos(u8, line, 4, ' ') orelse return;
        const why = line[at + 1 ..];
        @memcpy(d.nokeep_buf[0..why.len], why);
        d.nokeep_len = why.len;
    }

    fn sendReload(d: *Dev) !void {
        try d.send("{{\"type\":\"reload\",\"build\":{d},\"nokeep\":{f}}}\n", .{ d.good, std.json.fmt(d.nokeep_buf[0..d.nokeep_len], .{}) });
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

/// One number for the names, sizes and times of the `.boink` files in `dir`, one for the other
/// files (not subdirectories, not dot files); 0 when it is not there. The order of the
/// entries does not count.
const Stamp = struct { boink: u64 = 0, other: u64 = 0 };

fn stamp(io: Io, dir_path: []const u8) Stamp {
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return .{};
    defer dir.close(io);
    var it = dir.iterate();
    var sum: Stamp = .{};
    while (it.next(io) catch null) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        if (!(e.kind == .file or e.kind == .sym_link)) continue;
        const st = dir.statFile(io, e.name, .{}) catch continue;
        var h = std.hash.Wyhash.init(0);
        h.update(e.name);
        h.update(std.mem.asBytes(&st.size));
        h.update(std.mem.asBytes(&st.mtime.nanoseconds));
        if (std.mem.endsWith(u8, e.name, ".boink")) sum.boink +%= h.final() else sum.other +%= h.final();
    }
    return sum;
}

/// The names of the `.boink` files in `dir` (not subdirectories).
fn boinkNames(a: std.mem.Allocator, io: Io, dir_path: []const u8) !std.ArrayList([]const u8) {
    var out: std.ArrayList([]const u8) = .empty;
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return out;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if ((e.kind == .file or e.kind == .sym_link) and std.mem.endsWith(u8, e.name, ".boink") and e.name[0] != '.') try out.append(a, try a.dupe(u8, e.name));
    }
    return out;
}

fn hasBoink(io: Io, dir_path: []const u8) bool {
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return false;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if ((e.kind == .file or e.kind == .sym_link) and std.mem.endsWith(u8, e.name, ".boink")) return true;
    }
    return false;
}

/// The dev flavor of a template app (level 2): the platform's flavor with the axes of
/// the app's platform line, `ops` and `dev` (flavor.zig `pick`). Null: the platform has
/// none (a gates app, another platform): level 1.
fn devFlavor(app_src: []const u8) ?struct { base: flavor.Row, dev: []const u8 } {
    const base = flavor.appPlatform(app_src) orelse return null;
    var x = base.axes;
    x.ops = true;
    x.dev = true;
    return .{ .base = base, .dev = flavor.pick(base.platform, x) orelse return null };
}

/// `Foo` of the line `ops = Foo.ops` in app.roc: the module of the root op list.
fn rootModule(src: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| {
        const t = std.mem.trimEnd(u8, l, " \r\t");
        if (!std.mem.startsWith(u8, t, "ops = ") or !std.mem.endsWith(u8, t, ".ops")) continue;
        return t["ops = ".len .. t.len - ".ops".len];
    }
    return null;
}

/// The directory `platforms/<p>` that holds `probe` (a flavor file): next to boink's own
/// tree, else under the current directory. An absolute path, for --replace-dep.
pub fn findPlatform(a: std.mem.Allocator, io: Io, self: []const u8, p: flavor.Platform, probe: []const u8) !?[]const u8 {
    const rel = try std.fmt.allocPrint(a, "platforms/{s}", .{@tagName(p)});
    const bin = std.fs.path.dirname(self) orelse ".";
    const cwd_abs = try std.process.currentPathAlloc(io, a);
    for ([_][]const u8{ try std.fs.path.resolveAlloc(a, &.{ bin, "..", "..", rel }), try std.fs.path.resolveAlloc(a, &.{ cwd_abs, rel }) }) |d| {
        if (Io.Dir.cwd().statFile(io, try std.fs.path.join(a, &.{ d, probe }), .{})) |_| return d else |_| {}
    }
    return null;
}

/// dev.mjs: next to boink's own tree (zig-out/bin/boink), else under the current directory.
fn findServer(a: std.mem.Allocator, io: Io, self: []const u8) !?[]const u8 {
    const rel = "platforms/web/www/dev.mjs";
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
    try say(io, "usage: boink dev [--port=N] [--poll-ms=N] [--max-seconds=N] [--server=dev.mjs] [boink build options] app.roc\n", .{});
    return 2;
}

test {
    _ = markup;
}

test "rootModule finds the module of the app's ops" {
    try std.testing.expectEqualStrings("TodoMvc", rootModule("x\nops : T\nops = TodoMvc.ops\n").?);
    try std.testing.expect(rootModule("ops = |x| x\n") == null);
}

test "errorsIn reads roc's summary line" {
    try std.testing.expectEqual(@as(u64, 0), errorsIn("Found 0 errors and 2 warnings in 1 ms\n"));
    try std.testing.expectEqual(@as(u64, 3), errorsIn("x\nFound 3 errors and 0 warnings\n"));
    try std.testing.expectEqual(@as(u64, 1), errorsIn("1 error and 1 warning found"));
    try std.testing.expectEqual(@as(u64, 0), errorsIn("no summary"));
}
