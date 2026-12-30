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
//! Each host is one variant of `Runner`: how it builds an app and how it runs one spec.
//! `native` is the spec platform (platforms/spec, its host linked by zig). `blitz` and `dvui`
//! are the spec drivers of scripts/spec-driver.sh: tests/spec/emit.roc writes each spec's step
//! lines (or the verdict lines when the runner runs nothing), and the app, built on the spec
//! host, runs the lines (`--boink-spec`). `macos` is the same with the test hosts of
//! scripts/spec-macos.sh (Linux: the Linux test host, engine and recording sink) and of
//! scripts/macos.sh (a Mac: the Swift test host, on AppKit). The other hosts refuse with exit 2
//! until their steps add a variant.
//!
//! The author path rule: `(app "PATH")` is a path from the app directory, and a spec with no
//! `(app ...)` of the host's vocabulary (`dvui`, `macos`, else html) tests the app under test. (The repo runners read the same
//! form as a path from the repo root; they do not use this module.)

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const stage = @import("stage.zig");
const flavor = @import("flavor.zig");
const schemam = @import("schema.zig");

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
        .native, .blitz, .dvui => if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64)
            try std.fmt.allocPrint(a, "the {s} spec host runs on x86_64 Linux in this boink", .{@tagName(host)})
        else
            null,
        .macos => if (macosHostRunsOn(builtin.os.tag, builtin.cpu.arch)) null else "the macos spec host runs on x86_64 Linux and on an arm64 Mac",
        .ios => "there is no spec host for ios yet; run --host=native for the core steps, or --host=macos for the shared engine",
        else => try std.fmt.allocPrint(a, "--host={s} is not in this boink yet; run --host=native", .{@tagName(host)}),
    };
}

/// The Linux test host is an x86_64 Linux program; the Swift test host builds for arm64 Macs.
fn macosHostRunsOn(os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch) bool {
    return (os == .linux and arch == .x86_64) or (os == .macos and arch == .aarch64);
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
    const specs = try listSpecs(a, io, in.app, specs_dir, opts.spec_glob, viewOf(opts.host));
    if (specs.len == 0) {
        if (opts.spec_glob) |g| {
            try out.say("boink test: no spec in {s} matches --spec={s}\n", .{ specs_dir, g });
            return 2;
        }
        try out.say("specs ({s}): none in {s}\n", .{ host, specs_dir });
        return 0;
    }
    var runner = Runner.open(a, io, env, opts.host, in.roc, in.app, app_dir) catch |e| switch (e) {
        error.HostRefused => return 2,
        else => return e,
    };
    // The program of each app, by its path; null after a failed build.
    var programs: std.StringHashMapUnmanaged(?[]const u8) = .empty;
    var passed: usize = 0;
    for (specs) |s| {
        if (try runner.refused(s)) |ran| {
            if (try judge(a, io, &out, host, s, ran, opts.bless)) passed += 1;
            continue;
        }
        const program = programs.get(s.app) orelse blk: {
            const p = try runner.build(s.app, programs.count());
            try programs.put(a, s.app, p);
            break :blk p;
        };
        const exe = program orelse {
            try out.say("specs ({s}): {s}  not run: its app {s} did not build\n", .{ host, s.name, s.app });
            continue;
        };
        const ran = try runner.run(exe, s);
        if (try judge(a, io, &out, host, s, ran, opts.bless)) passed += 1;
    }
    try out.say("specs ({s}): {d} of {d} passed\n", .{ host, passed, specs.len });
    return if (passed == specs.len) 0 else 1;
}

/// The specs of `specs_dir` whose file name matches `glob`, sorted by name; none when the
/// directory is missing.
fn listSpecs(a: std.mem.Allocator, io: Io, app: []const u8, specs_dir: []const u8, glob: ?[]const u8, view: []const u8) ![]const Spec {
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
        const target = if (specApp(text, view)) |p| try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir, p }) else own;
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

/// The vocabulary of the apps that `host` runs, as a spec's `(app "PATH" VIEW)` names it.
fn viewOf(host: Host) []const u8 {
    return switch (host) {
        .dvui => "dvui",
        .macos => "macos",
        .native, .web, .blitz, .android, .ios => "html",
    };
}

/// The path of the first `(app "PATH")` of the vocabulary `view` in the spec text (no view word
/// is `html`). Comments and other strings are skipped.
fn specApp(text: []const u8, view: []const u8) ?[]const u8 {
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
            const word = std.mem.trim(u8, text[end + 1 .. close], " \t\r\n");
            if (!std.mem.eql(u8, if (word.len == 0) "html" else word, view)) {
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
    blitz: Driver,
    dvui: Driver,
    macos: Driver,

    /// The runner of `host`; `error.HostRefused` after the reason, when it cannot run here.
    /// `app`: the app under test.
    fn open(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, host: Host, roc: []const u8, app: []const u8, app_dir: []const u8) !Runner {
        var out: Out = .{ .io = io };
        if (try refusal(a, host)) |why| {
            try out.say("boink test: {s}\n", .{why});
            return error.HostRefused;
        }
        const work = try std.fs.path.join(a, &.{ app_dir, ".boink", "test", @tagName(host) });
        return switch (host) {
            .native => .{ .native = .{ .a = a, .io = io, .env = env, .roc = roc, .work = work } },
            .blitz, .dvui, .macos => {
                const root = switch (try checkoutRoot(a, io, app)) {
                    .dir => |d| d,
                    .fail => |why| {
                        try out.say("boink test: {s}\n", .{why});
                        return error.HostRefused;
                    },
                };
                const driver: Driver = .{ .a = a, .io = io, .env = env, .host = host, .roc = roc, .work = work, .root = root };
                return switch (host) {
                    .blitz => .{ .blitz = driver },
                    .dvui => .{ .dvui = driver },
                    else => .{ .macos = driver },
                };
            },
            else => unreachable,
        };
    }

    /// The result of a spec that the host runs nothing of, with no build; null: build and run.
    fn refused(r: *Runner, spec: Spec) !?Ran {
        return switch (r.*) {
            .native => null,
            .blitz, .dvui, .macos => |*d| d.refused(spec),
        };
    }

    /// The program of `app` (`index`: the number of apps built before, for a unique name);
    /// null after the reason.
    fn build(r: *Runner, app: []const u8, index: usize) !?[]const u8 {
        return switch (r.*) {
            inline else => |*h| h.build(app, index),
        };
    }

    fn run(r: *Runner, program: []const u8, spec: Spec) !Ran {
        return switch (r.*) {
            inline else => |*h| h.run(program, spec),
        };
    }
};

const Root = union(enum) { dir: []const u8, fail: []const u8 };

/// The Boink checkout of the platform that `app` names by path (`<root>/platforms/NAME/FILE`),
/// where the spec drivers and tests/spec/emit.roc are.
fn checkoutRoot(a: std.mem.Allocator, io: Io, app: []const u8) !Root {
    const src = Io.Dir.cwd().readFileAlloc(io, app, a, .limited(64 << 20)) catch |e|
        return .{ .fail = try std.fmt.allocPrint(a, "cannot read {s}: {s}", .{ app, @errorName(e) }) };
    const pf = stage.platformString(src) orelse
        return .{ .fail = try std.fmt.allocPrint(a, "{s} names no platform", .{app}) };
    if (stage.isUrl(pf)) return .{ .fail = try std.fmt.allocPrint(a, "the release bundle {s} has no spec stage yet; specs run on a platform of a Boink checkout", .{pf}) };
    const platform = try platformPath(a, io, app, pf);
    const root = try std.fs.path.resolveAlloc(a, &.{ platform, "..", "..", ".." });
    const emit = try std.fs.path.join(a, &.{ root, "tests", "spec", "emit.roc" });
    if (!exists(io, emit)) return .{ .fail = try std.fmt.allocPrint(a, "{s} is not a platform of a Boink checkout (no {s})", .{ pf, emit }) };
    return .{ .dir = root };
}

/// The absolute path of the platform line `pf` of `app`.
fn platformPath(a: std.mem.Allocator, io: Io, app: []const u8, pf: []const u8) ![]const u8 {
    const cwd = try std.process.currentPathAlloc(io, a);
    return std.fs.path.resolveAlloc(a, &.{ cwd, std.fs.path.dirname(app) orelse ".", pf });
}

/// The blitz and dvui hosts (scripts/spec-driver.sh) and the macos host (scripts/spec-macos.sh,
/// scripts/macos.sh): the spec driver of each, and its step lines from tests/spec/emit.roc.
const Driver = struct {
    a: std.mem.Allocator,
    io: Io,
    env: *const std.process.Environ.Map,
    host: Host,
    roc: []const u8,
    /// `<app dir>/.boink/test/<host>`: the programs, emit and its lines.
    work: []const u8,
    /// The Boink checkout.
    root: []const u8,
    /// The built emit tool; `failed` after the reason, so it is not built again.
    emit: Made = .unmade,
    /// What the builds link with: blitz, the spec platform; dvui, the spec host object; macos,
    /// the test host library. Made at the first build.
    spec_host: Made = .unmade,

    const Made = union(enum) { unmade, failed, path: []const u8 };

    /// The time limit of one spec, as spec-driver.sh's.
    const spec_seconds = 60;
    /// The time limit of one spec on the Swift test host, as scripts/macos.sh's.
    const appkit_seconds = 120;
    /// The time limit of a build of a host (cargo, zig).
    const host_seconds = 3600;

    /// The step lines of `spec` in `<work>/lines/NAME.txt`; the result of a spec that the
    /// driver runs nothing of (`NAME.refused`: a refused step, or a skip).
    fn refused(d: *Driver, spec: Spec) !?Ran {
        const a = d.a;
        const emit = try d.emitTool() orelse return .{ .lines = "", .stderr = "", .code = 2 };
        const dir = try std.fs.path.join(a, &.{ d.work, "lines" });
        // A file of an earlier run must not decide this one.
        for ([_][]const u8{ ".txt", ".refused" }) |ext| Io.Dir.cwd().deleteFile(d.io, try d.linesPath(spec, ext)) catch {};
        const ran = try runTool(a, d.io, &.{ emit, "--host", @tagName(d.host), "--driver", "--app", spec.app, "--out", dir, spec.path }, spec_seconds);
        if (ran.code != 0) return .{ .lines = "", .stderr = ran.stderr, .code = 2 };
        const lines = Io.Dir.cwd().readFileAlloc(d.io, try d.linesPath(spec, ".refused"), a, .limited(16 << 20)) catch |e| switch (e) {
            error.FileNotFound => return null,
            else => return e,
        };
        return .{ .lines = lines, .stderr = "", .code = if (isSkip(lines)) 0 else 1 };
    }

    fn linesPath(d: *const Driver, spec: Spec, ext: []const u8) ![]const u8 {
        const stem = spec.name[0 .. spec.name.len - ".scm".len];
        return std.fs.path.join(d.a, &.{ d.work, "lines", try std.mem.concat(d.a, u8, &.{ stem, ext }) });
    }

    /// tests/spec/emit.roc of the checkout, built once; null after the reason.
    fn emitTool(d: *Driver) !?[]const u8 {
        switch (d.emit) {
            .path => |p| return p,
            .failed => return null,
            .unmade => {},
        }
        const a = d.a;
        try Io.Dir.cwd().createDirPath(d.io, d.work);
        const exe = try std.fs.path.join(a, &.{ d.work, "emit" });
        Io.Dir.cwd().deleteFile(d.io, exe) catch {};
        const source = try std.fs.path.join(a, &.{ d.root, "tests", "spec", "emit.roc" });
        const output = try std.fmt.allocPrint(a, "--output={s}", .{exe});
        const built = try runTool(a, d.io, &.{ d.roc, "build", "--specialize=yes", output, source }, host_seconds);
        if (!exists(d.io, exe)) {
            d.emit = .failed;
            var out: Out = .{ .io = d.io };
            try out.say("{s}{s}boink test: {s} did not build\n", .{ built.stdout, built.stderr, source });
            return null;
        }
        d.emit = .{ .path = exe };
        return exe;
    }

    /// The spec platform (blitz) or spec host object (dvui) of the checkout; null after the
    /// reason.
    fn specHost(d: *Driver) !?[]const u8 {
        switch (d.spec_host) {
            .path => |p| return p,
            .failed => return null,
            .unmade => {},
        }
        const a = d.a;
        var out: Out = .{ .io = d.io };
        try out.say("boink test: building the {s} spec host of {s}\n", .{ @tagName(d.host), d.root });
        const argv: []const []const u8 = switch (d.host) {
            .blitz => &.{ try std.fs.path.join(a, &.{ d.root, "scripts", "blitz.sh" }), "spec-host" },
            .macos => try d.macosHostCommand(),
            else => &.{ zigFor(a, d.io, d.env, d.root), "build", "--build-file", try std.fs.path.join(a, &.{ d.root, "build.zig" }), "spec-dvui-host" },
        };
        const made = try runTool(a, d.io, argv, host_seconds);
        const path = switch (d.host) {
            .blitz => std.mem.trim(u8, made.stdout, " \r\n"),
            .macos => try std.fs.path.join(a, &.{ d.root, macos_host_library }),
            else => try std.fs.path.join(a, &.{ d.root, "zig-out", "spec-dvui", "host.o" }),
        };
        if (made.code != 0 or !exists(d.io, path)) {
            d.spec_host = .failed;
            try out.say("{s}{s}boink test: the {s} spec host did not build\n", .{ made.stdout, made.stderr, @tagName(d.host) });
            return null;
        }
        if (d.host == .macos and builtin.os.tag == .macos) {
            try out.say("boink test: {s} is now the test host; `scripts/macos.sh host` puts the release host back\n", .{path});
        }
        d.spec_host = .{ .path = path };
        return path;
    }

    /// The library of the macOS test host, from the checkout: the Linux test host, or on a Mac
    /// the Swift host with the spec mode, where the macOS platform's own link inputs are.
    const macos_host_library = if (builtin.os.tag == .macos) "platforms/macos/targets/arm64mac/libhost.a" else "zig-out/macos-linux/libhost.a";

    /// The command that makes `macos_host_library`.
    fn macosHostCommand(d: *Driver) ![]const []const u8 {
        const a = d.a;
        const argv: []const []const u8 = if (builtin.os.tag == .macos)
            &.{ try std.fs.path.join(a, &.{ d.root, "scripts", "macos.sh" }), "host", "test" }
        else
            &.{ zigFor(a, d.io, d.env, d.root), "build", "--build-file", try std.fs.path.join(a, &.{ d.root, "build.zig" }), "macos-linux" };
        return a.dupe([]const u8, argv);
    }

    fn build(d: *Driver, app: []const u8, index: usize) !?[]const u8 {
        const a = d.a;
        var out: Out = .{ .io = d.io };
        const src = Io.Dir.cwd().readFileAlloc(d.io, app, a, .limited(64 << 20)) catch |e| {
            try out.say("boink test: cannot read {s}: {s}\n", .{ app, @errorName(e) });
            return null;
        };
        if (!d.runsApp(src)) {
            try out.say("boink test: {s} is not on {s}; the {s} host cannot run it\n", .{
                app,
                switch (d.host) {
                    .blitz => "the web or Blitz platform",
                    .macos => "the macOS platform",
                    else => "the DVUI platform",
                },
                @tagName(d.host),
            });
            return null;
        }
        const host = try d.specHost() orelse return null;
        try Io.Dir.cwd().createDirPath(d.io, d.work);
        const exe = try std.fs.path.join(a, &.{ d.work, try std.fmt.allocPrint(a, "{d}-{s}", .{ index, std.fs.path.stem(app) }) });
        // dvui, and macos on Linux: the platform makes the app's archive, which zig links with the
        // spec host.
        const links_archive = d.host == .dvui or (d.host == .macos and builtin.os.tag == .linux);
        const output = if (links_archive) try std.mem.concat(a, u8, &.{ exe, ".a" }) else exe;
        Io.Dir.cwd().deleteFile(d.io, output) catch {};
        Io.Dir.cwd().deleteFile(d.io, exe) catch {};
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{
            try std.process.executablePathAlloc(d.io, a),
            "build",
            try std.fmt.allocPrint(a, "--roc={s}", .{d.roc}),
            // The macOS platform is built as scripts/spec-macos.sh builds it.
            if (d.host == .macos) "--opt=speed" else "--opt=dev",
            try std.fmt.allocPrint(a, "--output={s}", .{output}),
        });
        if (links_archive) try argv.append(a, "--target=x64glibc");
        // On a Mac the macOS platform links the test host itself (targets/arm64mac).
        if (d.host == .blitz) try argv.appendSlice(a, &.{ "--replace-dep", try platformPath(a, d.io, app, stage.platformString(src).?), host });
        try argv.append(a, app);
        const built = try runTool(a, d.io, argv.items, host_seconds);
        if (!exists(d.io, output)) {
            try out.say("{s}{s}boink test: {s} did not build for the {s} spec host\n", .{ built.stdout, built.stderr, app, @tagName(d.host) });
            return null;
        }
        if (links_archive) {
            const zig = zigFor(a, d.io, d.env, d.root);
            const link: []const []const u8 = if (d.host == .dvui)
                &.{ zig, "cc", "-o", exe, host, output, "-lm" }
            else
                &.{ zig, "cc", "-target", "x86_64-linux-gnu", "-o", exe, host, output };
            const linked = try runTool(a, d.io, link, host_seconds);
            if (linked.code != 0) {
                try out.say("{s}boink test: {s} did not link with the spec host\n", .{ linked.stderr, app });
                return null;
            }
        }
        return exe;
    }

    /// Blitz runs apps of the web and Blitz platforms (both take the same `App`), DVUI those
    /// of the DVUI platform, macos those of the macOS platform.
    fn runsApp(d: *const Driver, src: []const u8) bool {
        if (d.host == .dvui) return schemam.forApp(src) == &schemam.dvui;
        const row = flavor.appPlatform(src) orelse return false;
        if (d.host == .macos) return row.platform == .macos;
        return row.platform == .web or row.platform == .blitz;
    }

    fn run(d: *Driver, program: []const u8, spec: Spec) !Ran {
        const lines = try d.linesPath(spec, ".txt");
        if (d.host == .macos and builtin.os.tag == .macos) return d.runOnAppKit(program, lines, spec);
        // The Linux test host takes the lines as its argument.
        if (d.host == .macos) return d.runProgram(&.{ program, lines }, spec_seconds);
        // `--boink-check`: the Blitz host checks the render law, as spec-driver.sh runs it.
        const argv: []const []const u8 = if (d.host == .blitz)
            &.{ program, "--boink-spec", lines, "--boink-check" }
        else
            &.{ program, "--boink-spec", lines };
        return d.runProgram(argv, spec_seconds);
    }

    /// The Swift test host takes its step lines and directories from the environment
    /// (scripts/macos.sh `spec`); a program outside a bundle finds the app's assets through
    /// `ROC_ASSETS`.
    fn runOnAppKit(d: *Driver, program: []const u8, lines: []const u8, spec: Spec) !Ran {
        const a = d.a;
        const cwd = try std.process.currentPathAlloc(d.io, a);
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{
            "/usr/bin/env",
            try std.fmt.allocPrint(a, "BOINK_STEPS={s}", .{try std.fs.path.resolveAlloc(a, &.{ cwd, lines })}),
            try std.fmt.allocPrint(a, "BOINK_SHOT_DIR={s}", .{try std.fs.path.resolveAlloc(a, &.{ cwd, d.work })}),
        });
        const assets = try std.fs.path.join(a, &.{ std.fs.path.dirname(spec.app) orelse ".", "assets" });
        if (exists(d.io, assets)) try argv.append(a, try std.fmt.allocPrint(a, "ROC_ASSETS={s}", .{assets}));
        try argv.append(a, program);
        return d.runProgram(argv.items, appkit_seconds);
    }

    fn runProgram(d: *Driver, argv: []const []const u8, seconds: i64) !Ran {
        const r = try runTool(d.a, d.io, argv, seconds);
        return .{ .lines = r.stdout, .stderr = r.stderr, .code = r.code };
    }
};

/// Zig for the checkout at `root`: ZIG, else its `tools/zig/zig`, else zig.
fn zigFor(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, root: []const u8) []const u8 {
    if (env.get("ZIG")) |z| if (z.len > 0) return z;
    const local = std.fs.path.join(a, &.{ root, "tools", "zig", "zig" }) catch return "zig";
    return if (exists(io, local)) local else "zig";
}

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
                const row = flavor.appPlatform(src);
                const other_host = if (row != null and row.?.platform == .macos) "run --host=macos" else "its own host's specs: a later boink";
                try out.say("boink test: {s} is not on the web platform; the native host runs web apps ({s})\n", .{ app, other_host });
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

    /// Zig for the host of the spec platform `platform` (`<checkout>/platforms/spec/main.roc`).
    fn zig(n: *const Native, platform: []const u8) []const u8 {
        const root = std.fs.path.resolveAlloc(n.a, &.{ std.fs.path.dirname(platform).?, "..", ".." }) catch return "zig";
        return zigFor(n.a, n.io, n.env, root);
    }

    fn run(n: *Native, program: []const u8, spec: Spec) !Ran {
        const r = try runTool(n.a, n.io, &.{ program, spec.path }, spec_seconds);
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

test "spectest specApp: the author's app path of the host's vocabulary, not in a comment" {
    const both = "(test \"x\" (setup (app \"dvui.roc\" dvui) (app \"app.roc\")) (steps))";
    try std.testing.expectEqualStrings("app.roc", specApp(both, "html").?);
    try std.testing.expectEqualStrings("dvui.roc", specApp(both, viewOf(.dvui)).?);
    try std.testing.expect(specApp(both, "macos") == null);
    try std.testing.expectEqualStrings("a b.roc", specApp("; (app \"no.roc\")\n(test \"(app \\\"s\\\")\" (setup (app  \"a b.roc\" html)))", "html").?);
    try std.testing.expect(specApp("(test \"x\" (setup (args \"--x\")) (steps (click (role button :name \"+\"))))", "html") == null);
    try std.testing.expect(specApp("(test \"x\" (setup (app \"m.roc\" macos)))", "html") == null);
    try std.testing.expect(specApp("(test \"x\" (setup (application \"m.roc\")))", "html") == null);
}

test "spectest checkoutRoot: the checkout of a path platform; a URL or another platform is refused" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const app = try std.fs.path.join(a, &.{ dir, "app.roc" });
    const header = "app [main] {{ pf: platform \"{s}\" }}\n";
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = try std.fmt.allocPrint(a, header, .{"platforms/dvui/main.roc"}) });
    try std.testing.expect(std.mem.indexOf(u8, (try checkoutRoot(a, io, app)).fail, "not a platform of a Boink checkout") != null);
    try tmp.dir.createDirPath(io, "tests/spec");
    try tmp.dir.writeFile(io, .{ .sub_path = "tests/spec/emit.roc", .data = "" });
    try std.testing.expect(std.mem.endsWith(u8, (try checkoutRoot(a, io, app)).dir, &tmp.sub_path));
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = try std.fmt.allocPrint(a, header, .{"https://h/roc-boink-dvui-platform-Ab3.tar.zst"}) });
    try std.testing.expect(std.mem.indexOf(u8, (try checkoutRoot(a, io, app)).fail, "has no spec stage yet") != null);
}

test "spectest macosHostRunsOn: x86_64 Linux and arm64 Mac only" {
    try std.testing.expect(macosHostRunsOn(.linux, .x86_64));
    try std.testing.expect(macosHostRunsOn(.macos, .aarch64));
    try std.testing.expect(!macosHostRunsOn(.linux, .aarch64));
    try std.testing.expect(!macosHostRunsOn(.macos, .x86_64));
    try std.testing.expect(!macosHostRunsOn(.windows, .x86_64));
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
