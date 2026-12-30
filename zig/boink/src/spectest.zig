//! `boink test`: the spec half (docs/BOINK_SPECS.md, GUIDE "Test an app"). main.zig runs the
//! app's `expect`s with `roc test`; this module then runs each `specs/*.scm` of the app
//! directory on one host and judges its verdict lines.
//!
//! The shared loop (`run`): list the specs (`listSpecs`), find the app of each (`specApp`, the
//! author path rule), build each app once on the host (`Runner.build`), run each spec
//! (`Runner.run`) and judge its lines (`judge`): against `NAME.verdict` (or `NAME.<host>.verdict`)
//! when that golden is beside the spec, else by the runner's exit code. `--bless` writes the
//! goldens. One summary line per host.
//!
//! Each host is one variant of `Runner`: how it builds an app and how it runs one spec. Only
//! `native` is here (the spec platform, platforms/spec, with its host linked by zig); the other
//! hosts refuse with exit 2 until their steps add a variant.
//!
//! The author path rule: `(app "PATH")` is a path from the app directory, and a spec with no
//! `(app ...)` of the html vocabulary tests the app under test. (The repo runners read the same
//! form as a path from the repo root; they do not use this module.)

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const stage = @import("stage.zig");

/// The values of `--host`: those of `boink dev --host`, plus `native`.
pub const Host = enum { native, web, blitz, dvui, macos, android, ios };

pub const Options = struct {
    host: Host = .native,
    /// `--spec=GLOB`: only the specs whose file name matches (`*` and `?`).
    spec_glob: ?[]const u8 = null,
    /// False with `--specs-only`.
    run_expects: bool = true,
    /// False with `--no-specs`.
    run_specs: bool = true,
    /// `--bless`: write the goldens from the runner's lines.
    bless: bool = false,
};

pub const Parsed = struct {
    opts: Options,
    /// The arguments that are not boink test's own: roc test's options and the app file.
    rest: []const [:0]const u8,
};

/// Split boink test's own options from the rest. Null after a message in `err`.
pub fn parseArgs(a: std.mem.Allocator, err: *std.ArrayList(u8), args: []const [:0]const u8) !?Parsed {
    var opts: Options = .{};
    var rest: std.ArrayList([:0]const u8) = .empty;
    for (args) |x| {
        if (std.mem.startsWith(u8, x, "--host=")) {
            opts.host = std.meta.stringToEnum(Host, x["--host=".len..]) orelse {
                try err.print(a, "boink test: no host `{s}`: the hosts are native, web, blitz, dvui, macos, android and ios\n", .{x["--host=".len..]});
                return null;
            };
        } else if (std.mem.startsWith(u8, x, "--spec=")) {
            opts.spec_glob = x["--spec=".len..];
        } else if (std.mem.eql(u8, x, "--specs-only")) {
            opts.run_expects = false;
        } else if (std.mem.eql(u8, x, "--no-specs")) {
            opts.run_specs = false;
        } else if (std.mem.eql(u8, x, "--bless")) {
            opts.bless = true;
        } else try rest.append(a, x);
    }
    if (!opts.run_expects and !opts.run_specs) {
        try err.appendSlice(a, "boink test: --specs-only and --no-specs leave nothing to run\n");
        return null;
    }
    return .{ .opts = opts, .rest = rest.items };
}

/// Why `host` cannot run specs here, or null when it can. main.zig asks before the `expect`s,
/// so a host that cannot run stops `boink test` at once.
pub fn refusal(a: std.mem.Allocator, host: Host) !?[]const u8 {
    return switch (host) {
        .native => if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64)
            "the native spec host runs on x86_64 Linux in this boink"
        else
            null,
        .ios => "there is no spec host for ios yet; run --host=native for the core steps, or --host=macos for the shared engine",
        else => try std.fmt.allocPrint(a, "--host={s} is not in this boink yet; run --host=native", .{@tagName(host)}),
    };
}

/// One spec file of the app directory.
pub const Spec = struct {
    /// The path of the `.scm` file.
    path: []const u8,
    /// Its file name, for the output and `--spec`.
    name: []const u8,
    /// The absolute path of the app it tests.
    app: []const u8,
};

/// What `run` needs besides the options.
pub const Input = struct {
    /// roc, for the builds of the apps.
    roc: []const u8,
    /// The app under test, as the command line names it.
    app: []const u8,
};

/// The spec half of `boink test`. Exit 0 when every spec passes, 1 when one fails, 2 when the
/// host cannot run here or `--spec` matches no spec.
pub fn run(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, in: Input, opts: Options) !u8 {
    var out: Out = .{ .io = io };
    const host = @tagName(opts.host);
    const app_dir = std.fs.path.dirname(in.app) orelse ".";
    const specs_dir = try std.fs.path.join(a, &.{ app_dir, "specs" });
    const specs = try listSpecs(a, io, in.app, specs_dir, opts.spec_glob);
    if (specs.len == 0) {
        if (opts.spec_glob) |g| {
            try out.say("boink test: no spec in {s} matches --spec={s}\n", .{ specs_dir, g });
            return 2;
        }
        try out.say("specs ({s}): none in {s}\n", .{ host, specs_dir });
        return 0;
    }
    var runner = Runner.open(a, io, env, opts.host, in.roc, app_dir) catch |e| switch (e) {
        error.HostRefused => return 2,
        else => return e,
    };
    // The program of each app, by its path; null after a failed build.
    var programs: std.StringHashMapUnmanaged(?[]const u8) = .empty;
    var passed: usize = 0;
    for (specs) |s| {
        const program = programs.get(s.app) orelse blk: {
            const p = try runner.build(s.app, programs.count());
            try programs.put(a, s.app, p);
            break :blk p;
        };
        const exe = program orelse {
            try out.say("specs ({s}): {s}  not run: its app {s} did not build\n", .{ host, s.name, s.app });
            continue;
        };
        const ran = try runner.run(exe, s.path);
        if (try judge(a, io, &out, host, s, ran, opts.bless)) passed += 1;
    }
    try out.say("specs ({s}): {d} of {d} passed\n", .{ host, passed, specs.len });
    return if (passed == specs.len) 0 else 1;
}

/// The specs of `specs_dir` whose file name matches `glob`, sorted by name; none when the
/// directory is missing.
fn listSpecs(a: std.mem.Allocator, io: Io, app: []const u8, specs_dir: []const u8, glob: ?[]const u8) ![]const Spec {
    var out: std.ArrayList(Spec) = .empty;
    var dir = Io.Dir.cwd().openDir(io, specs_dir, .{ .iterate = true }) catch |e| switch (e) {
        error.FileNotFound, error.NotDir => return out.items,
        else => return e,
    };
    defer dir.close(io);
    const cwd = try std.process.currentPathAlloc(io, a);
    const app_dir = std.fs.path.dirname(app) orelse ".";
    const own = try std.fs.path.resolveAlloc(a, &.{ cwd, app });
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.name, ".scm")) continue;
        if (glob) |g| if (!globMatch(g, e.name)) continue;
        const text = try dir.readFileAlloc(io, e.name, a, .limited(16 << 20));
        const target = if (specApp(text)) |p| try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir, p }) else own;
        try out.append(a, .{ .path = try std.fs.path.join(a, &.{ specs_dir, e.name }), .name = try a.dupe(u8, e.name), .app = target });
    }
    std.mem.sort(Spec, out.items, {}, struct {
        fn lt(_: void, x: Spec, y: Spec) bool {
            return std.mem.lessThan(u8, x.name, y.name);
        }
    }.lt);
    return out.items;
}

/// `*` (any text) and `?` (one byte) over a file name.
fn globMatch(glob: []const u8, name: []const u8) bool {
    if (glob.len == 0) return name.len == 0;
    return switch (glob[0]) {
        '*' => for (0..name.len + 1) |k| {
            if (globMatch(glob[1..], name[k..])) break true;
        } else false,
        '?' => name.len > 0 and globMatch(glob[1..], name[1..]),
        else => name.len > 0 and name[0] == glob[0] and globMatch(glob[1..], name[1..]),
    };
}

/// The path of the first `(app "PATH")` of the html vocabulary in the spec text (not one with
/// the view word `dvui` or `macos`). Comments and other strings are skipped.
fn specApp(text: []const u8) ?[]const u8 {
    var k: usize = 0;
    while (k < text.len) : (k += 1) switch (text[k]) {
        ';' => k = std.mem.indexOfScalarPos(u8, text, k, '\n') orelse return null,
        '"' => k = stringEnd(text, k) orelse return null,
        '(' => {
            if (!std.mem.startsWith(u8, text[k + 1 ..], "app")) continue;
            var at = k + 1 + "app".len;
            const first = at;
            while (at < text.len and std.ascii.isWhitespace(text[at])) at += 1;
            if (at == first or at >= text.len or text[at] != '"') continue;
            const end = stringEnd(text, at) orelse return null;
            const path = text[at + 1 .. end];
            const close = std.mem.indexOfScalarPos(u8, text, end, ')') orelse return null;
            const view = std.mem.trim(u8, text[end + 1 .. close], " \t\r\n");
            if (std.mem.eql(u8, view, "dvui") or std.mem.eql(u8, view, "macos")) {
                k = close;
                continue;
            }
            return path;
        },
        else => {},
    };
    return null;
}

/// The index of the quote that ends the string starting at `start`; null when it never ends.
fn stringEnd(text: []const u8, start: usize) ?usize {
    var k = start + 1;
    while (k < text.len) : (k += 1) switch (text[k]) {
        '\\' => k += 1,
        '"' => return k,
        else => {},
    };
    return null;
}

/// What a runner gave for one spec.
const Ran = struct {
    /// Its standard output: the verdict lines.
    lines: []const u8,
    stderr: []const u8,
    /// The exit code: 0 passed, 1 failed (or refused); anything else a crash. Null: killed at
    /// the time limit.
    code: ?u8,
};

/// Each host: how it builds an app and runs one spec. Later steps add the other hosts.
const Runner = union(enum) {
    native: Native,

    /// The runner of `host`; `error.HostRefused` after the reason, when it cannot run here.
    fn open(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, host: Host, roc: []const u8, app_dir: []const u8) !Runner {
        if (try refusal(a, host)) |why| {
            var out: Out = .{ .io = io };
            try out.say("boink test: {s}\n", .{why});
            return error.HostRefused;
        }
        return switch (host) {
            .native => .{ .native = .{ .a = a, .io = io, .env = env, .roc = roc, .work = try std.fs.path.join(a, &.{ app_dir, ".boink", "test", "native" }) } },
            else => unreachable,
        };
    }

    /// The program of `app` (`index`: the number of apps built before, for a unique name);
    /// null after the reason.
    fn build(r: *Runner, app: []const u8, index: usize) !?[]const u8 {
        return switch (r.*) {
            inline else => |*h| h.build(app, index),
        };
    }

    fn run(r: *Runner, program: []const u8, spec: []const u8) !Ran {
        return switch (r.*) {
            inline else => |*h| h.run(program, spec),
        };
    }
};

/// The native host: the app on the spec platform (stage.zig `specPlatform`), built by boink itself so
/// templates compile, linked with the spec host (`<spec platform>/host/main.zig`) by zig, and
/// run on each spec (as platforms/spec/run.sh does).
const Native = struct {
    a: std.mem.Allocator,
    io: Io,
    env: *const std.process.Environ.Map,
    roc: []const u8,
    /// `<app dir>/.boink/test/native`: the programs and their build logs.
    work: []const u8,
    /// The spec host's object and the spec platform it was built from.
    host_obj: ?struct { platform: []const u8, path: []const u8 } = null,

    /// The time limit of one spec, as run.sh's.
    const spec_seconds = 60;
    /// The only Roc target of platforms/spec.
    const target = "x64glibc";

    fn build(n: *Native, app: []const u8, index: usize) !?[]const u8 {
        const a = n.a;
        var out: Out = .{ .io = n.io };
        const src = Io.Dir.cwd().readFileAlloc(n.io, app, a, .limited(64 << 20)) catch |e| {
            try out.say("boink test: cannot read {s}: {s}\n", .{ app, @errorName(e) });
            return null;
        };
        const dep = switch (try stage.specPlatform(a, n.io, app, src)) {
            .dep => |d| d,
            .fail => |why| {
                try out.say("boink test: {s}: {s}\n", .{ app, why });
                return null;
            },
            .none, .own => {
                try out.say("boink test: {s} is not on the web platform; the native host runs web apps (its own host's specs: a later boink)\n", .{app});
                return null;
            },
        };
        try Io.Dir.cwd().createDirPath(n.io, n.work);
        const host = try n.hostObject(dep.new) orelse return null;
        const exe = try std.fs.path.join(a, &.{ n.work, try std.fmt.allocPrint(a, "{d}-{s}", .{ index, std.fs.path.stem(app) }) });
        const archive = try std.mem.concat(a, u8, &.{ exe, ".a" });
        Io.Dir.cwd().deleteFile(n.io, archive) catch {};
        const self = try std.process.executablePathAlloc(n.io, a);
        const roc_flag = try std.fmt.allocPrint(a, "--roc={s}", .{n.roc});
        const output_flag = try std.fmt.allocPrint(a, "--output={s}", .{archive});
        const built = try runTool(a, n.io, &.{ self, "build", roc_flag, "--opt=dev", "--target=" ++ target, "--replace-dep", dep.old, dep.new, output_flag, app }, 600);
        if (!exists(n.io, archive)) {
            try out.say("{s}{s}boink test: {s} did not build on the spec platform\n", .{ built.stdout, built.stderr, app });
            return null;
        }
        const linked = try runTool(a, n.io, &.{ n.zig(dep.new), "build-exe", host, archive, "-lc", try std.fmt.allocPrint(a, "-femit-bin={s}", .{exe}) }, 600);
        if (linked.code != 0) {
            try out.say("{s}boink test: {s} did not link with the spec host\n", .{ linked.stderr, app });
            return null;
        }
        return exe;
    }

    /// The spec host's object for the spec platform `platform` (its main.roc), built once.
    fn hostObject(n: *Native, platform: []const u8) !?[]const u8 {
        if (n.host_obj) |h| if (std.mem.eql(u8, h.platform, platform)) return h.path;
        const a = n.a;
        var out: Out = .{ .io = n.io };
        const source = try std.fs.path.join(a, &.{ std.fs.path.dirname(platform).?, "host", "main.zig" });
        const path = try std.fs.path.join(a, &.{ n.work, "host.o" });
        const ran = try runTool(a, n.io, &.{ n.zig(platform), "build-obj", source, "-lc", "-O", "ReleaseSafe", try std.fmt.allocPrint(a, "-femit-bin={s}", .{path}) }, 600);
        if (ran.code != 0) {
            try out.say("{s}boink test: the spec host {s} did not build\n", .{ ran.stderr, source });
            return null;
        }
        n.host_obj = .{ .platform = platform, .path = path };
        return path;
    }

    /// Zig for the host of the spec platform `platform`: ZIG, else the checkout's
    /// `tools/zig/zig` (`platforms/spec/main.roc` is two levels below the checkout), else zig.
    fn zig(n: *const Native, platform: []const u8) []const u8 {
        if (n.env.get("ZIG")) |z| if (z.len > 0) return z;
        const root = std.fs.path.resolveAlloc(n.a, &.{ std.fs.path.dirname(platform).?, "..", ".." }) catch return "zig";
        const local = std.fs.path.join(n.a, &.{ root, "tools", "zig", "zig" }) catch return "zig";
        return if (exists(n.io, local)) local else "zig";
    }

    fn run(n: *Native, program: []const u8, spec: []const u8) !Ran {
        const r = try runTool(n.a, n.io, &.{ program, spec }, spec_seconds);
        return .{ .lines = r.stdout, .stderr = r.stderr, .code = r.code };
    }
};

/// Judge one spec's run and print its line. True when it passes. With `bless`, write its
/// golden instead (a passing or failing run alike: a golden may hold a failure).
fn judge(a: std.mem.Allocator, io: Io, out: *Out, host: []const u8, spec: Spec, ran: Ran, bless: bool) !bool {
    const code = ran.code orelse {
        try out.say("{s}specs ({s}): {s}  FAIL: the runner did not end in time\n", .{ ran.lines, host, spec.name });
        return false;
    };
    if (code > 1) {
        try out.say("{s}{s}specs ({s}): {s}  FAIL: the runner exited {d}\n", .{ ran.lines, ran.stderr, host, spec.name, code });
        return false;
    }
    const lines = try verdictLines(a, ran.lines);
    const last = lastLine(lines);
    // A spec whose `(hosts ...)` leaves this host out: one skip line, no golden.
    if (isSkip(lines)) {
        try out.say("specs ({s}): {s}  {s}\n", .{ host, spec.name, last });
        return true;
    }
    const refused = isRefusal(lines, host);
    const base = spec.path[0 .. spec.path.len - ".scm".len];
    const shared = try std.mem.concat(a, u8, &.{ base, ".verdict" });
    const own = try std.fmt.allocPrint(a, "{s}.{s}.verdict", .{ base, host });
    const cwd = Io.Dir.cwd();
    if (bless) {
        // As scripts/spec-verdict.sh: a refusal, or a host with lines of its own, gets
        // NAME.HOST.verdict; else NAME.verdict, and a stale NAME.HOST.verdict goes.
        const own_text: ?[]const u8 = cwd.readFileAlloc(io, own, a, .limited(16 << 20)) catch null;
        const keep_own = refused or (own_text != null and !isRefusal(own_text.?, host));
        const golden = if (keep_own) own else shared;
        try cwd.writeFile(io, .{ .sub_path = golden, .data = lines });
        if (!keep_own) cwd.deleteFile(io, own) catch {};
        try out.say("specs ({s}): {s}  {s}; wrote {s}\n", .{ host, spec.name, last, std.fs.path.basename(golden) });
        return true;
    }
    const golden = if (exists(io, own)) own else if (exists(io, shared)) shared else {
        // No golden: the runner's exit code decides. A refusal fails (no silent skip).
        if (code == 0) {
            try out.say("specs ({s}): {s}  {s}\n", .{ host, spec.name, last });
            return true;
        }
        try out.say("{s}specs ({s}): {s}  FAIL\n", .{ ran.lines, host, spec.name });
        return false;
    };
    const want = try verdictLines(a, try cwd.readFileAlloc(io, golden, a, .limited(16 << 20)));
    if (std.mem.eql(u8, want, lines)) {
        try out.say("specs ({s}): {s}  {s} (as {s})\n", .{ host, spec.name, last, std.fs.path.basename(golden) });
        return true;
    }
    try out.say("{s}specs ({s}): {s}  FAIL: the lines differ from {s} (--bless rewrites it)\n", .{ try lineDiff(a, want, lines), host, spec.name, std.fs.path.basename(golden) });
    return false;
}

/// The lines that a golden holds: without the `react` lines of `expect-react` checkpoints
/// (scripts/react.sh checks those) and without each line's reason after ` # `; one `\n` each.
fn verdictLines(a: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, "\n"), '\n');
    while (it.next()) |line| {
        if (std.mem.startsWith(u8, line, "react ")) continue;
        const end = std.mem.indexOf(u8, line, " # ") orelse line.len;
        try out.appendSlice(a, line[0..end]);
        try out.append(a, '\n');
    }
    return out.toOwnedSlice(a);
}

fn lastLine(lines: []const u8) []const u8 {
    const body = std.mem.trimEnd(u8, lines, "\n");
    return body[(if (std.mem.lastIndexOfScalar(u8, body, '\n')) |k| k + 1 else 0)..];
}

/// One `skip "NAME" only HOST...` line (Emit.skip).
fn isSkip(lines: []const u8) bool {
    const body = std.mem.trimEnd(u8, lines, "\n");
    return std.mem.indexOfScalar(u8, body, '\n') == null and std.mem.startsWith(u8, body, "skip \"") and std.mem.indexOf(u8, body, "\" only ") != null;
}

/// The second line is a refusal by `host` (`Step.refusal`, `Step.app_for`), as
/// scripts/spec-verdict.sh reads it: `error L:C: STEP does not run on HOST: ...` or
/// `error L:C: the HOST runner needs ...`.
fn isRefusal(lines: []const u8, host: []const u8) bool {
    var it = std.mem.splitScalar(u8, lines, '\n');
    _ = it.next();
    const line = it.next() orelse return false;
    if (!std.mem.startsWith(u8, line, "error ")) return false;
    const colon = std.mem.indexOf(u8, line, ": ") orelse return false;
    const message = line[colon + 2 ..];
    var buf: [64]u8 = undefined;
    const runner = std.fmt.bufPrint(&buf, "the {s} runner needs ", .{host}) catch return false;
    if (std.mem.startsWith(u8, message, runner)) return true;
    const on = std.fmt.bufPrint(&buf, " does not run on {s}: ", .{host}) catch return false;
    const at = std.mem.indexOf(u8, message, on) orelse return false;
    for (message[0..at]) |c| if (!std.ascii.isLower(c) and c != '-') return false;
    return at > 0;
}

/// The lines of `want` and `got` that differ, as `-` and `+` lines with their line numbers.
fn lineDiff(a: std.mem.Allocator, want: []const u8, got: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var w = std.mem.splitScalar(u8, std.mem.trimEnd(u8, want, "\n"), '\n');
    var g = std.mem.splitScalar(u8, std.mem.trimEnd(u8, got, "\n"), '\n');
    var n: usize = 1;
    while (true) : (n += 1) {
        const wl = w.next();
        const gl = g.next();
        if (wl == null and gl == null) break;
        if (wl != null and gl != null and std.mem.eql(u8, wl.?, gl.?)) continue;
        if (wl) |l| try out.print(a, "  line {d} -{s}\n", .{ n, l });
        if (gl) |l| try out.print(a, "  line {d} +{s}\n", .{ n, l });
    }
    return out.items;
}

fn exists(io: Io, path: []const u8) bool {
    _ = Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return true;
}

/// Standard output, written at once (the specs take time; each line shows as it comes).
const Out = struct {
    io: Io,

    fn say(o: *Out, comptime fmt: []const u8, args: anytype) !void {
        var buf: [4096]u8 = undefined;
        var w = Io.File.stdout().writerStreaming(o.io, &buf);
        try w.interface.print(fmt, args);
        try w.interface.flush();
    }
};

const Tool = struct { stdout: []const u8, stderr: []const u8, code: ?u8 };

/// Run `argv` with no input; its outputs and exit code (null: killed after `seconds`, or it
/// did not exit normally; 127: it could not start).
fn runTool(a: std.mem.Allocator, io: Io, argv: []const []const u8, seconds: i64) !Tool {
    var child = std.process.spawn(io, .{ .argv = argv, .stdin = .ignore, .stdout = .pipe, .stderr = .pipe }) catch |e|
        return .{ .stdout = "", .stderr = try std.fmt.allocPrint(a, "cannot run {s}: {s}\n", .{ argv[0], @errorName(e) }), .code = 127 };
    var mbuf: Io.File.MultiReader.Buffer(2) = undefined;
    var mr: Io.File.MultiReader = undefined;
    mr.init(a, io, mbuf.toStreams(), &.{ child.stdout.?, child.stderr.? });
    defer {
        child.kill(io);
        mr.deinit();
    }
    const timeout: Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(seconds), .clock = .awake } };
    var timed_out = false;
    while (mr.fill(64, timeout)) |_| {} else |e| switch (e) {
        error.EndOfStream => {},
        else => timed_out = true,
    }
    const stdout = try mr.toOwnedSlice(0);
    const stderr = try mr.toOwnedSlice(1);
    if (timed_out) return .{ .stdout = stdout, .stderr = stderr, .code = null };
    const term = try child.wait(io);
    return .{ .stdout = stdout, .stderr = stderr, .code = if (term == .exited) term.exited else null };
}

test "spectest parseArgs: boink test's options, the rest for roc" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var err: std.ArrayList(u8) = .empty;
    const p = (try parseArgs(a, &err, &.{ "--host=native", "--spec=c*.scm", "--bless", "--roc=r", "app.roc" })).?;
    try std.testing.expect(p.opts.host == .native and p.opts.bless and p.opts.run_expects and p.opts.run_specs);
    try std.testing.expectEqualStrings("c*.scm", p.opts.spec_glob.?);
    try std.testing.expectEqual(@as(usize, 2), p.rest.len);
    try std.testing.expect(try parseArgs(a, &err, &.{"--host=wasm"}) == null);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "no host `wasm`") != null);
    try std.testing.expect(try parseArgs(a, &err, &.{ "--no-specs", "--specs-only" }) == null);
}

test "spectest specApp: the author's app path, not a dvui one, not in a comment" {
    try std.testing.expectEqualStrings("app.roc", specApp("(test \"x\" (setup (app \"dvui.roc\" dvui) (app \"app.roc\")) (steps))").?);
    try std.testing.expectEqualStrings("a b.roc", specApp("; (app \"no.roc\")\n(test \"(app \\\"s\\\")\" (setup (app  \"a b.roc\" html)))").?);
    try std.testing.expect(specApp("(test \"x\" (setup (args \"--x\")) (steps (click (role button :name \"+\"))))") == null);
    try std.testing.expect(specApp("(test \"x\" (setup (app \"m.roc\" macos)))") == null);
    try std.testing.expect(specApp("(test \"x\" (setup (application \"m.roc\")))") == null);
}

test "spectest globMatch" {
    try std.testing.expect(globMatch("*.scm", "counter.scm"));
    try std.testing.expect(globMatch("c?unt*", "counter.scm"));
    try std.testing.expect(!globMatch("a*.scm", "counter.scm"));
    try std.testing.expect(globMatch("counter.scm", "counter.scm"));
    try std.testing.expect(!globMatch("counter", "counter.scm"));
}

test "spectest verdict lines: no reasons, no react lines; skip and refusal lines" {
    const a = std.testing.allocator;
    const got = try verdictLines(a, "test \"t\"\nok 1 click role button \"+\"\nreact x calls 1\nfail 2 expect-text test-id \"n\" \"2\" # 7:5: got \"1\"\nfailed at step 2 of 2\n");
    defer a.free(got);
    try std.testing.expectEqualStrings("test \"t\"\nok 1 click role button \"+\"\nfail 2 expect-text test-id \"n\" \"2\"\nfailed at step 2 of 2\n", got);
    try std.testing.expectEqualStrings("failed at step 2 of 2", lastLine(got));
    try std.testing.expect(isSkip("skip \"t\" only web\n"));
    try std.testing.expect(!isSkip("test \"t\"\nskip \"t\" only web\n"));
    try std.testing.expect(isRefusal("test \"t\"\nerror 3:5: expect-tasks does not run on native: no tasks\n", "native"));
    try std.testing.expect(isRefusal("test \"t\"\nerror 3:5: the native runner needs an app\n", "native"));
    try std.testing.expect(!isRefusal("test \"t\"\nerror 3:5: expect-tasks does not run on web: no tasks\n", "native"));
    try std.testing.expect(!isRefusal("test \"t\"\nerror 3:5: unknown step\n", "native"));
}

test "spectest lineDiff: the lines that differ" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings("  line 2 -ok 1 b\n  line 2 +fail 1 b\n  line 3 +x\n", try lineDiff(arena.allocator(), "t\nok 1 b\n", "t\nfail 1 b\nx\n"));
}
