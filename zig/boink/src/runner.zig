//! The plugin runner (PL1 P8, P9): an app's `Build.roc` is a Roc app on the boink plugin
//! platform (platforms/plugin) whose one export is `plugins : List(Use)`. boink builds it
//! with roc into the runner, starts the runner once per run, and speaks the protocol of
//! plugin.zig with it: `configure` once, then `transform` per claimed file, then `finish`.
//!
//! The runner is cached by a key (`key`): the bytes of `Build.roc`, the roc and boink
//! versions, the target, the `.roc` files of each path package of its header (the
//! platform, the plugin API, each path plugin) with the platform host, and the location of
//! each URL package (roc checks its hash). Store: `<app dir>/.boink/<app>/runner/<key>/runner`.
//!
//! Errors (design 3.7), each in the form of diag.zig:
//!
//! | Error                                      | Where it is told                               |
//! |--------------------------------------------|------------------------------------------------|
//! | roc cannot build `Build.roc` or a plugin   | roc's report as it is, then one boink line     |
//! | `Err(text)` from `configure`               | `PLUGIN CONFIG` at the plugin's line of Build.roc |
//! | `Err(diags)` from `transform`              | each diag at the input file (main.zig)          |
//! | a crash in a hook (`crash`, an overflow)   | `PLUGIN CRASH` at the input file                |
//! | the time, output or memory limit           | `PLUGIN LIMIT` at the input file; boink stops the runner by its PID |
//! | a reply that is not a reply                | `PLUGIN RUNNER` at the input file               |

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const pluginm = @import("plugin.zig");
const diagm = @import("diag.zig");
const gen = @import("gen.zig");
const devm = @import("dev.zig");

/// The limits of one request (design 3.6): the time until the reply line, and its size.
/// `BOINK_PLUGIN_TIMEOUT_MS` sets the time (the tests use a short one).
pub const Limits = struct {
    time_ms: i64 = 10_000,
    out_max: usize = 64 << 20,
};

/// The file of an app that declares its plugins.
pub const build_file = "Build.roc";

/// The quoted locations of an app header (`app [...] { pf: platform "p", x: "q" }`): the
/// platform and every package, in order. Empty when `src` has no app header.
pub fn headerLocations(a: std.mem.Allocator, src: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    const app_at = std.mem.indexOf(u8, src, "app") orelse return out.items;
    const open = std.mem.indexOfScalarPos(u8, src, app_at, '{') orelse return out.items;
    var p = open + 1;
    while (p < src.len and src[p] != '}') : (p += 1) {
        if (src[p] == '#') {
            p = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse return out.items;
            continue;
        }
        if (src[p] != '"') continue;
        const end = std.mem.indexOfScalarPos(u8, src, p + 1, '"') orelse return out.items;
        try out.append(a, src[p + 1 .. end]);
        p = end;
    }
    return out.items;
}

fn isUrl(loc: []const u8) bool {
    return std.mem.indexOf(u8, loc, "://") != null;
}

/// The runner's cache key (module doc). `roc_version` is roc's `version` line; `app_dir`
/// is where the header's relative paths start.
pub fn key(a: std.mem.Allocator, io: Io, app_dir: []const u8, build_src: []const u8, roc_version: []const u8) !u64 {
    var h = std.hash.Wyhash.init(0x504c31);
    const part = struct {
        fn f(hh: *std.hash.Wyhash, bytes: []const u8) void {
            var n: [8]u8 = undefined;
            std.mem.writeInt(u64, &n, bytes.len, .little);
            hh.update(&n);
            hh.update(bytes);
        }
    }.f;
    part(&h, build_src);
    part(&h, roc_version);
    part(&h, gen.version);
    part(&h, @tagName(builtin.cpu.arch));
    part(&h, @tagName(builtin.os.tag));
    for (try headerLocations(a, build_src)) |loc| {
        part(&h, loc);
        if (isUrl(loc)) continue;
        const dir = std.fs.path.dirname(try std.fs.path.join(a, &.{ app_dir, loc })) orelse ".";
        var files: std.ArrayList([]const u8) = .empty;
        try rocFiles(a, io, dir, "", &files);
        std.mem.sort([]const u8, files.items, {}, struct {
            fn lt(_: void, x: []const u8, y: []const u8) bool {
                return std.mem.order(u8, x, y) == .lt;
            }
        }.lt);
        for (files.items) |f| {
            part(&h, f);
            part(&h, Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ dir, f }), a, .limited(256 << 20)) catch "");
        }
    }
    return h.final();
}

/// The `.roc` files under `dir` (relative names), and a platform host
/// (`targets/<target>/libhost.a`). Hidden directories (`.boink`, `.git`) are skipped.
fn rocFiles(a: std.mem.Allocator, io: Io, root: []const u8, rel: []const u8, out: *std.ArrayList([]const u8)) !void {
    var d = Io.Dir.cwd().openDir(io, try std.fs.path.join(a, &.{ root, rel }), .{ .iterate = true }) catch return;
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        const name = if (rel.len == 0) try a.dupe(u8, e.name) else try std.fs.path.join(a, &.{ rel, e.name });
        switch (e.kind) {
            .directory => try rocFiles(a, io, root, name, out),
            .file, .sym_link => if (std.mem.endsWith(u8, e.name, ".roc") or std.mem.eql(u8, e.name, "libhost.a")) try out.append(a, name),
            else => {},
        }
    }
}

/// What the request was, for the messages.
pub const What = struct { hook: []const u8, file: []const u8 = "", src: []const u8 = "" };

pub const Runner = struct {
    a: std.mem.Allocator,
    io: Io,
    err: *std.ArrayList(u8),
    child: std.process.Child,
    mr_buf: Io.File.MultiReader.Buffer(2) = undefined,
    mr: Io.File.MultiReader = undefined,
    limits: Limits,
    app_dir: []const u8,
    /// The runner ended or was stopped: no more requests.
    dead: bool = false,

    /// Start the runner (`argv`). The Runner must not move after this (the reader points
    /// into it).
    pub fn start(r: *Runner, argv: []const []const u8) !void {
        r.child = try std.process.spawn(r.io, .{ .argv = argv, .stdin = .pipe, .stdout = .pipe, .stderr = .pipe });
        r.mr.init(r.a, r.io, r.mr_buf.toStreams(), &.{ r.child.stdout.?, r.child.stderr.? });
    }

    /// One message in the form of diag.zig, at the start of `what.file` (or `Build.roc`).
    fn tell(r: *Runner, what: What, title: []const u8, comptime fmt: []const u8, args: anytype) !void {
        var d: diagm.Diag = .{ .gpa = r.a, .file = if (what.file.len > 0) what.file else build_file, .src = what.src };
        if (d.report(0, title, fmt, args) == error.OutOfMemory) return error.OutOfMemory;
        try r.err.appendSlice(r.a, d.out.items);
    }

    /// Stop the runner by its PID (`Child.kill`) and wait for it.
    fn stop(r: *Runner) void {
        if (r.dead) return;
        r.dead = true;
        r.child.kill(r.io);
    }

    /// Send one request line; the reply line, or null after a message (the runner is then
    /// stopped). `plugin` names the plugin in the messages.
    pub fn request(r: *Runner, line: []const u8, plugin: []const u8, what: What) !?[]const u8 {
        if (r.dead) return null;
        r.child.stdin.?.writeStreamingAll(r.io, line) catch {};
        const deadline: Io.Timeout = (Io.Timeout{ .duration = .{ .raw = .fromMilliseconds(r.limits.time_ms), .clock = .awake } }).toDeadline(r.io);
        const out = r.mr.reader(0);
        while (true) {
            const have = out.buffered();
            if (std.mem.indexOfScalar(u8, have, '\n')) |nl| {
                const reply = try r.a.dupe(u8, have[0..nl]);
                out.toss(nl + 1);
                return reply;
            }
            if (have.len > r.limits.out_max) {
                r.stop();
                try r.tell(what, "PLUGIN LIMIT", "The plugin `{s}` gave more than {d} MiB for `{s}`, the output limit of one request. boink stopped the plugin runner.", .{ plugin, r.limits.out_max >> 20, what.hook });
                return null;
            }
            r.mr.fill(64 << 10, deadline) catch |e| switch (e) {
                error.Timeout => {
                    r.stop();
                    try r.tell(what, "PLUGIN LIMIT", "The plugin `{s}` did not answer `{s}` within {d} ms, the time limit of one request. boink stopped the plugin runner.", .{ plugin, what.hook, r.limits.time_ms });
                    return null;
                },
                error.EndOfStream => {
                    r.dead = true;
                    const term = r.child.wait(r.io) catch null;
                    const how = if (term) |t| try std.fmt.allocPrint(r.a, "{f}", .{t}) else "it ended";
                    try r.tell(what, "PLUGIN CRASH", "The plugin runner ended in `{s}` of the plugin `{s}` with no reply ({s}).{s}", .{ what.hook, plugin, how, try r.stderrNote() });
                    return null;
                },
                else => return e,
            };
        }
    }

    /// The runner's own output on stderr (`dbg`, a crash of the host), as a note.
    fn stderrNote(r: *Runner) ![]const u8 {
        const s = std.mem.trim(u8, r.mr.reader(1).buffered(), " \n");
        if (s.len == 0) return "";
        return std.fmt.allocPrint(r.a, " The runner wrote:\n\n{s}", .{s});
    }

    /// A failure reply of the runner (`crash`, `limit`, `error`): told, and true. False: the
    /// reply is not a failure of these kinds.
    pub fn failure(r: *Runner, reply: []const u8, plugin: []const u8, what: What) !bool {
        const F = struct { ok: bool = true, crash: ?[]const u8 = null, limit: ?[]const u8 = null, @"error": ?[]const u8 = null };
        const f = std.json.parseFromSliceLeaky(F, r.a, reply, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch {
            r.stop();
            try r.tell(what, "PLUGIN RUNNER", "The plugin runner gave a reply to `{s}` that is not a JSON object:\n\n    {s}", .{ what.hook, reply[0..@min(reply.len, 200)] });
            return true;
        };
        if (f.ok) return false;
        if (f.crash) |text| {
            r.dead = true;
            _ = r.child.wait(r.io) catch {};
            try r.tell(what, "PLUGIN CRASH", "The plugin `{s}` crashed in `{s}`:\n\n    {s}", .{ plugin, what.hook, text });
            return true;
        }
        if (f.limit) |text| {
            r.dead = true;
            _ = r.child.wait(r.io) catch {};
            try r.tell(what, "PLUGIN LIMIT", "The plugin `{s}` reached the {s} limit of the plugin runner in `{s}`.", .{ plugin, text, what.hook });
            return true;
        }
        if (f.@"error") |text| {
            try r.tell(what, "PLUGIN RUNNER", "{s}", .{text});
            return true;
        }
        return false;
    }

    /// `finish`, then the end of the runner: stopped by its PID when it does not end.
    pub fn finish(r: *Runner) void {
        if (r.dead) return;
        const line = pluginm.encode(r.a, .{ .op = "finish" }) catch return r.stop();
        if (r.request(line, "", .{ .hook = "finish" }) catch null) |_| {
            if (r.child.stdin) |s| s.close(r.io);
            r.child.stdin = null;
            r.dead = true;
            _ = r.child.wait(r.io) catch {};
        } else r.stop();
        r.mr.deinit();
    }
};

/// One plugin of the runner: the `ctx` of its `pluginm.Transformer`.
const Bound = struct {
    runner: *Runner,
    name: []const u8,

    fn transform(p: *anyopaque, a: std.mem.Allocator, in: pluginm.Input) anyerror!pluginm.Transformed {
        const b: *Bound = @ptrCast(@alignCast(p));
        const r = b.runner;
        const what: What = .{ .hook = "transform", .file = try std.fs.path.join(a, &.{ r.app_dir, in.file }), .src = in.text };
        const line = try pluginm.encode(a, pluginm.TransformRequest{ .plugin = b.name, .file = in.file, .text = in.text, .deps = in.deps });
        const reply = try r.request(line, b.name, what) orelse return error.PluginReported;
        if (try r.failure(reply, b.name, what)) return error.PluginReported;
        return pluginm.decode(pluginm.Transformed, a, reply) catch {
            try r.tell(what, "PLUGIN RUNNER", "The plugin runner gave a reply to `transform` that is not a transform reply:\n\n    {s}", .{reply[0..@min(reply.len, 200)]});
            return error.PluginReported;
        };
    }
};

pub const Loaded = struct {
    /// Null: the app has no `Build.roc`.
    runner: ?*Runner,
    plugins: []const pluginm.Transformer,
};

pub const Options = struct {
    roc: []const u8,
    app_dir: []const u8,
    /// The app's name: the store is under `.boink/<name>/runner/`.
    name: []const u8,
    schema: []const u8,
    limits: Limits = .{},
};

/// The plugins of the app in `o.app_dir`: none when it has no `Build.roc`; null after a
/// message (the runner did not build, or `configure` failed).
pub fn load(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), o: Options) !?Loaded {
    const build_path = try std.fs.path.join(a, &.{ o.app_dir, build_file });
    const build_src = Io.Dir.cwd().readFileAlloc(io, build_path, a, .limited(16 << 20)) catch |e| switch (e) {
        error.FileNotFound => return .{ .runner = null, .plugins = &.{} },
        else => return e,
    };
    const exe = try buildRunner(a, io, err, o, build_path, build_src) orelse return null;
    const r = try a.create(Runner);
    r.* = .{ .a = a, .io = io, .err = err, .child = undefined, .limits = o.limits, .app_dir = o.app_dir };
    r.start(&.{exe}) catch |e| {
        try err.print(a, "boink: cannot start the plugin runner {s}: {s}\n", .{ exe, @errorName(e) });
        return null;
    };
    const what: What = .{ .hook = "configure", .file = build_path, .src = build_src };
    const line = try pluginm.encode(a, pluginm.ConfigureRequest{ .boink = gen.version, .schema = o.schema });
    const reply = try r.request(line, "", what) orelse return null;
    const c = pluginm.decode(pluginm.Configured, a, reply) catch {
        _ = try r.failure(reply, "", what);
        r.finish();
        return null;
    };
    if (!c.ok) {
        if (c.plugin) |name| {
            var d: diagm.Diag = .{ .gpa = a, .file = build_path, .src = build_src };
            if (d.report(useAt(build_src, name), "PLUGIN CONFIG", "The plugin `{s}` refused its options:\n\n    {s}", .{ name, c.@"error" orelse "" }) == error.OutOfMemory) return error.OutOfMemory;
            try err.appendSlice(a, d.out.items);
        } else _ = try r.failure(reply, "", what);
        r.finish();
        return null;
    }
    var list: std.ArrayList(pluginm.Transformer) = .empty;
    for (c.plugins) |info| {
        if (!std.mem.eql(u8, info.kind, "roc")) {
            var d: diagm.Diag = .{ .gpa = a, .file = build_path, .src = build_src };
            if (d.report(useAt(build_src, info.name), "PLUGIN KIND", "The plugin `{s}` is a `{s}` plugin. This version of boink runs Roc plugins only (`BoinkPlugin.use`).", .{ info.name, if (std.mem.eql(u8, info.kind, "exe")) "Exe" else "Builtin" }) == error.OutOfMemory) return error.OutOfMemory;
            try err.appendSlice(a, d.out.items);
            r.finish();
            return null;
        }
        const b = try a.create(Bound);
        b.* = .{ .runner = r, .name = info.name };
        try list.append(a, .{
            .entry = .{ .name = info.name, .version = info.version, .kind = .roc, .claims = info.claims, .virtual = info.virtual },
            .ctx = b,
            .transform = Bound.transform,
        });
    }
    return .{ .runner = r, .plugins = list.items };
}

/// The place of plugin `name` in `Build.roc`: the first line that has `use(` and the name
/// (in any case, as `Upper.plugin` for `upper`), else the line of `plugins =`, else the start.
fn useAt(src: []const u8, name: []const u8) usize {
    var at: usize = 0;
    var fallback: usize = 0;
    var lines = std.mem.splitScalar(u8, src, '\n');
    while (lines.next()) |l| : (at += l.len + 1) {
        if (std.mem.indexOf(u8, l, "use(") != null and std.ascii.findIgnoreCase(l, name) != null)
            return at + (std.mem.indexOfNone(u8, l, " \t") orelse 0);
        if (fallback == 0 and std.mem.startsWith(u8, l, "plugins =")) fallback = at;
    }
    return fallback;
}

/// The runner of `Build.roc` from the store, built when its key is new. Null after a message.
fn buildRunner(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), o: Options, build_path: []const u8, build_src: []const u8) !?[]const u8 {
    const locs = try headerLocations(a, build_src);
    // The platform host must be there before roc links against it.
    for (locs) |loc| if (!isUrl(loc) and std.mem.endsWith(u8, loc, "platforms/plugin/main.roc")) {
        const host = try std.fs.path.join(a, &.{ o.app_dir, std.fs.path.dirname(loc) orelse ".", "targets/x64glibc/libhost.a" });
        Io.Dir.cwd().access(io, host, .{}) catch {
            try err.print(a, "boink: {s}: the plugin platform has no host {s} (run `zig build plugin-host`)\n", .{ build_path, host });
            return null;
        };
    };
    const ver = std.process.run(a, io, .{ .argv = &.{ o.roc, "version" } }) catch |e| {
        try err.print(a, "boink: cannot run {s}: {s}\n", .{ o.roc, @errorName(e) });
        return null;
    };
    const k = try key(a, io, o.app_dir, build_src, ver.stdout);
    const dir = try std.fmt.allocPrint(a, "{s}/.boink/{s}/runner/{x:0>16}", .{ o.app_dir, o.name, k });
    const exe = try std.fs.path.join(a, &.{ dir, "runner" });
    if (Io.Dir.cwd().access(io, exe, .{})) |_| return exe else |_| {}
    try Io.Dir.cwd().createDirPath(io, dir);
    // One build of a key at a time: a second boink waits here, then finds the runner. The
    // lock goes with the process (as the stage lock, main.zig `stage`).
    _ = try Io.Dir.cwd().createFile(io, try std.fs.path.join(a, &.{ dir, "lock" }), .{ .lock = .exclusive, .truncate = false });
    if (Io.Dir.cwd().access(io, exe, .{})) |_| return exe else |_| {}
    const tmp = try std.fs.path.join(a, &.{ dir, "runner.part" });
    const res = std.process.run(a, io, .{ .argv = &.{ o.roc, "build", "--specialize=yes", try std.fmt.allocPrint(a, "--output={s}", .{tmp}), build_path } }) catch |e| {
        try err.print(a, "boink: cannot run {s}: {s}\n", .{ o.roc, @errorName(e) });
        return null;
    };
    // roc exits 2 when it has warnings only, as for `roc check`: the runner is built, and
    // the warnings are shown. With errors, roc may still write a program (each error a
    // crash at run time): that is no runner.
    const code: u8 = if (res.term == .exited) res.term.exited else 1;
    const report = try std.mem.concat(a, u8, &.{ res.stdout, res.stderr });
    const warned = code == 2 and devm.errorsIn(report) == 0;
    const ok = (code == 0 or warned) and if (Io.Dir.cwd().access(io, tmp, .{})) |_| true else |_| false;
    if (warned) {
        try err.appendSlice(a, res.stdout);
        try err.appendSlice(a, res.stderr);
    }
    if (!ok) {
        Io.Dir.cwd().deleteFile(io, tmp) catch {};
        // roc's report as it is: its places are Build.roc and the plugins' own files.
        try err.appendSlice(a, res.stdout);
        try err.appendSlice(a, res.stderr);
        try err.print(a, "boink: the plugin runner did not build from {s} (roc's report is above)\n", .{build_path});
        return null;
    }
    try Io.Dir.rename(Io.Dir.cwd(), tmp, Io.Dir.cwd(), exe, io);
    return exe;
}

test "headerLocations: the platform and the packages of an app header" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const got = try headerLocations(a, "app [plugins] {\n\tpf: platform \"../p/main.roc\",\n\t# \"not this\"\n\tup: \"plugins/up/main.roc\",\n\tmd: \"https://x.org/h.tar.zst\",\n}\nx = \"y\"\n");
    try std.testing.expectEqual(@as(usize, 3), got.len);
    try std.testing.expectEqualStrings("../p/main.roc", got[0]);
    try std.testing.expectEqualStrings("plugins/up/main.roc", got[1]);
    try std.testing.expect(isUrl(got[2]));
    try std.testing.expectEqual(@as(usize, 0), (try headerLocations(a, "x = 1\n")).len);
}

test "useAt: the line of the plugin's use, else the list" {
    const src = "app [plugins] { up: \"u\" }\nplugins =\n\t[\n\t\tBoinkPlugin.use(Upper.plugin, {}),\n\t]\n";
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "BoinkPlugin.use").?, useAt(src, "upper"));
    try std.testing.expectEqual(std.mem.indexOf(u8, src, "plugins =").?, useAt(src, "other"));
}

test "key: changes with Build.roc, roc, and a plugin's .roc file; not with other files" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.createDirPath(io, "up");
    try tmp.dir.writeFile(io, .{ .sub_path = "up/main.roc", .data = "package [Up] {}\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "up/Up.roc", .data = "Up :: [].{}\n" });
    const src = "app [plugins] { up: \"up/main.roc\" }\nplugins = []\n";
    const k0 = try key(a, io, dir, src, "roc 1");
    try std.testing.expectEqual(k0, try key(a, io, dir, src, "roc 1"));
    try std.testing.expect(k0 != try key(a, io, dir, "app [plugins] { up: \"up/main.roc\" }\nplugins = [ ]\n", "roc 1"));
    try std.testing.expect(k0 != try key(a, io, dir, src, "roc 2"));
    try tmp.dir.writeFile(io, .{ .sub_path = "up/notes.txt", .data = "x" });
    try std.testing.expectEqual(k0, try key(a, io, dir, src, "roc 1"));
    try tmp.dir.writeFile(io, .{ .sub_path = "up/Up.roc", .data = "Up :: [].{ x = 1 }\n" });
    try std.testing.expect(k0 != try key(a, io, dir, src, "roc 1"));
}

/// A runner of the tests: `sh -c SCRIPT` in place of a built runner.
fn testRunner(a: std.mem.Allocator, err: *std.ArrayList(u8), script: []const u8, time_ms: i64) !*Runner {
    const r = try a.create(Runner);
    r.* = .{ .a = a, .io = std.testing.io, .err = err, .child = undefined, .limits = .{ .time_ms = time_ms }, .app_dir = "app" };
    try r.start(&.{ "/bin/sh", "-c", script });
    return r;
}

test "runner errors (P9): a crash reply, an end with no reply, the time limit, a bad reply" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var err: std.ArrayList(u8) = .empty;
    const what: What = .{ .hook = "transform", .file = "app/Post.up", .src = "line one\n" };
    const line = "{\"op\":\"transform\"}\n";
    // A crash reply: told at the file with the crash text; the runner is done.
    {
        const r = try testRunner(a, &err, "read l; echo '{\"ok\":false,\"crash\":\"boom\"}'", 10_000);
        const reply = (try r.request(line, "upper", what)).?;
        try std.testing.expect(try r.failure(reply, "upper", what));
        try std.testing.expect(r.dead);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● PLUGIN CRASH ── app/Post.up:1:1") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "The plugin `upper` crashed in `transform`:\n\n    boom") != null);
        r.finish();
    }
    // The runner ends with no reply: a crash, with its exit and its stderr.
    err.clearRetainingCapacity();
    {
        const r = try testRunner(a, &err, "read l; echo 'host: gone' >&2; exit 7", 10_000);
        try std.testing.expect(try r.request(line, "upper", what) == null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● PLUGIN CRASH ── app/Post.up:1:1") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "with no reply") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "host: gone") != null);
    }
    // No reply within the time limit: a limit; boink stops the runner by its PID.
    err.clearRetainingCapacity();
    {
        const r = try testRunner(a, &err, "read l; exec sleep 30", 300);
        try std.testing.expect(try r.request(line, "upper", what) == null);
        try std.testing.expect(r.dead);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● PLUGIN LIMIT ── app/Post.up:1:1") != null);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "within 300 ms") != null);
    }
    // A memory limit reply, and a reply that is not JSON.
    err.clearRetainingCapacity();
    {
        const r = try testRunner(a, &err, "read l; echo '{\"ok\":false,\"limit\":\"memory\"}'", 10_000);
        try std.testing.expect(try r.failure((try r.request(line, "upper", what)).?, "upper", what));
        try std.testing.expect(std.mem.indexOf(u8, err.items, "reached the memory limit") != null);
    }
    err.clearRetainingCapacity();
    {
        const r = try testRunner(a, &err, "read l; echo 'not json'; exec sleep 30", 10_000);
        try std.testing.expect(try r.failure((try r.request(line, "upper", what)).?, "upper", what));
        try std.testing.expect(r.dead);
        try std.testing.expect(std.mem.indexOf(u8, err.items, "── ● PLUGIN RUNNER ── app/Post.up:1:1") != null);
    }
}
