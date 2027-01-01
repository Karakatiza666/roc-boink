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
//! scripts/macos.sh (a Mac: the Swift test host, on AppKit). `android` is the same Linux test
//! host with the Android engine root (`zig build android-linux`). `web` serves the app's web build
//! with boink's dev server in test mode (and the app server of `Build.roc`) and runs
//! tests/spec/web.roc on each spec, in headless Chromium (`Web`). `ios` refuses with exit 2.
//! For an app on a release URL, the hosts come from the release (specrelease.zig): native, the
//! bundle roc-boink-spec-platform; web, the web spec archive; blitz, dvui, macos (on Linux) and
//! android, the host's spec archive and the web archive's emit tool (`driverSource`).
//!
//! The author path rule: `(app "PATH")` is a path from the app directory, and a spec with no
//! `(app ...)` of the host's vocabulary (`dvui`, `macos`, `android`, else html) tests the app under test. (The repo runners read the same
//! form as a path from the repo root; they do not use this module.)

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const stage = @import("stage.zig");
const flavor = @import("flavor.zig");
const schemam = @import("schema.zig");
const gen = @import("gen.zig");
const devm = @import("dev.zig");
const devserve = @import("devserve.zig");
const appserverm = @import("appserver.zig");
const specrelease = @import("specrelease.zig");
const projectm = @import("project.zig");

/// The values of `--host`: those of `boink dev --host`, plus `native`.
pub const Host = enum { native, web, blitz, dvui, macos, android, ios };

pub const Options = struct {
    /// `--host=`; without it, `defaultHost` of the app.
    host: Host = .native,
    /// `--host=` was given.
    host_given: bool = false,
    /// `--spec=GLOB`: only the specs whose file name matches (`*` and `?`).
    spec_glob: ?[]const u8 = null,
    /// False with `--specs-only`.
    run_expects: bool = true,
    /// False with `--no-specs`.
    run_specs: bool = true,
    /// `--bless`: write the goldens from the runner's lines.
    bless: bool = false,
    /// `--flavor=`: the web build that the web specs run on.
    flavor: Flavor = .check,
    /// `--install-browser`: download the browser of the web specs, and run nothing.
    install_browser: bool = false,
};

/// The web build of `--host=web`: the check flavor (`expect-law` and the other check steps work)
/// or the release flavor.
pub const Flavor = enum { check, release };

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
            opts.host_given = true;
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
        } else if (std.mem.startsWith(u8, x, "--flavor=")) {
            opts.flavor = std.meta.stringToEnum(Flavor, x["--flavor=".len..]) orelse {
                try err.print(a, "boink test: no flavor `{s}`: the flavors are check and release\n", .{x["--flavor=".len..]});
                return null;
            };
        } else if (std.mem.eql(u8, x, "--install-browser")) {
            opts.install_browser = true;
        } else try rest.append(a, x);
    }
    if (!opts.run_expects and !opts.run_specs) {
        try err.appendSlice(a, "boink test: --specs-only and --no-specs leave nothing to run\n");
        return null;
    }
    return .{ .opts = opts, .rest = rest.items };
}

/// The host of the specs without `--host` (DECISIONS #31): the one of the app's platform, so
/// `boink test` runs the specs of every `boink new` template. A web app (and an app of no known
/// platform) runs on the native host, with no browser.
pub fn defaultHost(app_src: []const u8) Host {
    if (schemam.forApp(app_src) == &schemam.dvui) return .dvui;
    const row = flavor.appPlatform(app_src) orelse return .native;
    return switch (row.platform) {
        .web => .native,
        .blitz => .blitz,
        .macos => .macos,
        .android => .android,
        .ios => .ios,
    };
}

/// Why `host` cannot run specs here, or null when it can. main.zig asks before the `expect`s,
/// so a host that cannot run stops `boink test` at once.
pub fn refusal(a: std.mem.Allocator, host: Host) !?[]const u8 {
    return switch (host) {
        .native, .blitz, .dvui, .android => if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64)
            try std.fmt.allocPrint(a, "the {s} spec host runs on x86_64 Linux in this boink", .{@tagName(host)})
        else
            null,
        .web => if (builtin.os.tag != .linux and builtin.os.tag != .macos) "the web spec host runs on Linux and macOS in this boink" else null,
        .macos => if (macosHostRunsOn(builtin.os.tag, builtin.cpu.arch)) null else "the macos spec host runs on x86_64 Linux and on an arm64 Mac",
        .ios => "there is no spec host for ios yet; run --host=native for the core steps, or --host=macos for the shared engine",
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
    /// The server of the app's project, for the web specs; null: the app's own `Build.roc` names it.
    server: ?ProjectServer = null,
};

/// The server of a project of many apps: its directory, and what the `server` of its `Build.roc` says.
pub const ProjectServer = struct { dir: []const u8, want: projectm.Server };

/// The number of specs of the app `app` that `--spec` picks.
pub fn count(a: std.mem.Allocator, io: Io, app: []const u8, opts: Options) !usize {
    const specs_dir = try std.fs.path.join(a, &.{ std.fs.path.dirname(app) orelse ".", "specs" });
    return (try listSpecs(a, io, app, specs_dir, opts.spec_glob, viewOf(opts.host))).len;
}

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
    defer runner.close();
    switch (runner) {
        .web => |*w| {
            w.flavor = opts.flavor;
            w.project_server = in.server;
        },
        else => {},
    }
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
        .android => "android",
        .native, .web, .blitz, .ios => "html",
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

/// Each host: how it builds an app and runs one spec.
const Runner = union(enum) {
    native: Native,
    blitz: Driver,
    dvui: Driver,
    macos: Driver,
    android: Driver,
    web: Web,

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
            .blitz, .dvui, .macos, .android => {
                const from = switch (try driverSource(a, io, env, host, app)) {
                    .ok => |f| f,
                    .fail => |why| {
                        try out.say("boink test: {s}\n", .{why});
                        return error.HostRefused;
                    },
                };
                const driver: Driver = .{ .a = a, .io = io, .env = env, .host = host, .roc = roc, .work = work, .from = from };
                return switch (host) {
                    .blitz => .{ .blitz = driver },
                    .dvui => .{ .dvui = driver },
                    .macos => .{ .macos = driver },
                    else => .{ .android = driver },
                };
            },
            .web => .{ .web = try Web.open(a, io, env, roc, app, work) },
            .ios => unreachable,
        };
    }

    /// The result of a spec that the host runs nothing of, with no build; null: build and run.
    fn refused(r: *Runner, spec: Spec) !?Ran {
        return switch (r.*) {
            .native, .web => null,
            .blitz, .dvui, .macos, .android => |*d| d.refused(spec),
        };
    }

    /// Stop what the runner still runs (the servers of the web host).
    fn close(r: *Runner) void {
        switch (r.*) {
            .web => |*w| w.close(),
            .native, .blitz, .dvui, .macos, .android => {},
        }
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

/// Where the spec host of a `Driver` comes from: a Boink checkout, or the release of the app's
/// platform URL.
const Source = union(enum) {
    /// The checkout's root: the spec drivers, tests/spec/emit.roc and the host builds.
    checkout: []const u8,
    release: Release,
};

/// The spec stage of a host from a release (specrelease.zig `hostStage`, WT-T8).
const Release = struct {
    /// The app's platform URL, which the build replaces by `platform`.
    url: []const u8,
    /// `platform/main.roc` of the host's archive.
    platform: []const u8,
    /// The host that the app's archive is linked with; null for blitz (the platform links it).
    link: ?[]const u8,
    /// The emit tool of the web archive (`bin/emit`).
    emit: []const u8,
};

/// The spec stage of `host` for `app`: from the checkout of its platform path (`checkoutRoot`),
/// or, for a release URL, the host's archive and the web archive's emit tool, downloaded beside
/// the bundle (specrelease.zig).
fn driverSource(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, host: Host, app: []const u8) !union(enum) { ok: Source, fail: []const u8 } {
    const src = Io.Dir.cwd().readFileAlloc(io, app, a, .limited(64 << 20)) catch |e|
        return .{ .fail = try std.fmt.allocPrint(a, "cannot read {s}: {s}", .{ app, @errorName(e) }) };
    const pf = stage.platformString(src) orelse
        return .{ .fail = try std.fmt.allocPrint(a, "{s} names no platform", .{app}) };
    if (!stage.isUrl(pf)) return switch (try checkoutRoot(a, io, app)) {
        .dir => |d| .{ .ok = .{ .checkout = d } },
        .fail => |why| .{ .fail = why },
    };
    // A release has the Linux test host of macOS only; the Swift test host is a checkout's.
    if (host == .macos and builtin.os.tag == .macos)
        return .{ .fail = try std.fmt.allocPrint(a, "the release bundle {s} has the Linux test host of macOS only; on a Mac, the specs run on the macOS platform of a Boink checkout", .{pf}) };
    const row = specrelease.specHost(@tagName(host)).?;
    const dir = switch (try specrelease.hostStage(a, io, env, pf, row.name)) {
        .ok => |d| d,
        .fail => |why| return .{ .fail = why },
    };
    const tools_dir = switch (try specrelease.tools(a, io, env, pf)) {
        .ok => |d| d,
        .fail => |why| return .{ .fail = why },
    };
    return .{ .ok = .{ .release = .{
        .url = pf,
        .platform = try std.fs.path.join(a, &.{ dir, "platform", "main.roc" }),
        .link = if (row.link) |l| try std.fs.path.join(a, &.{ dir, l }) else null,
        .emit = try std.fs.path.join(a, &.{ tools_dir, "bin", "emit" }),
    } } };
}

/// The Boink checkout of the platform that `app` names by path (`<root>/platforms/NAME/FILE`),
/// where the spec drivers and tests/spec/emit.roc are.
fn checkoutRoot(a: std.mem.Allocator, io: Io, app: []const u8) !Root {
    const src = Io.Dir.cwd().readFileAlloc(io, app, a, .limited(64 << 20)) catch |e|
        return .{ .fail = try std.fmt.allocPrint(a, "cannot read {s}: {s}", .{ app, @errorName(e) }) };
    const pf = stage.platformString(src) orelse
        return .{ .fail = try std.fmt.allocPrint(a, "{s} names no platform", .{app}) };
    if (stage.isUrl(pf)) return .{ .fail = try std.fmt.allocPrint(a, "{s} is a release URL, not a platform of a Boink checkout", .{pf}) };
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

/// The blitz and dvui hosts (scripts/spec-driver.sh), the macos host (scripts/spec-macos.sh,
/// scripts/macos.sh) and the android host (the Linux test host of `zig build android-linux`):
/// the spec driver of each, and its step lines from tests/spec/emit.roc.
const Driver = struct {
    a: std.mem.Allocator,
    io: Io,
    env: *const std.process.Environ.Map,
    host: Host,
    roc: []const u8,
    /// `<app dir>/.boink/test/<host>`: the programs, emit and its lines.
    work: []const u8,
    /// The checkout or the release of the host.
    from: Source,
    /// The built emit tool; `failed` after the reason, so it is not built again.
    emit: Made = .unmade,
    /// What the builds link with: blitz, the spec platform; dvui, the spec host object; macos
    /// and android, the test host library. Made at the first build.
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
        const root = switch (d.from) {
            .checkout => |r| r,
            .release => |r| return r.emit,
        };
        const a = d.a;
        try Io.Dir.cwd().createDirPath(d.io, d.work);
        const exe = try std.fs.path.join(a, &.{ d.work, "emit" });
        Io.Dir.cwd().deleteFile(d.io, exe) catch {};
        const source = try std.fs.path.join(a, &.{ root, "tests", "spec", "emit.roc" });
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

    /// The spec platform (blitz), spec host object (dvui) or test host library (macos,
    /// android) of the checkout, built once, or of the release; null after the reason.
    fn specHost(d: *Driver) !?[]const u8 {
        switch (d.spec_host) {
            .path => |p| return p,
            .failed => return null,
            .unmade => {},
        }
        const root = switch (d.from) {
            .checkout => |r| r,
            .release => |r| return r.link orelse r.platform,
        };
        const a = d.a;
        var out: Out = .{ .io = d.io };
        try out.say("boink test: building the {s} spec host of {s}\n", .{ @tagName(d.host), root });
        const argv: []const []const u8 = switch (d.host) {
            .blitz => &.{ try std.fs.path.join(a, &.{ root, "scripts", "blitz.sh" }), "spec-host" },
            .macos => try macosHostCommand(a, d.io, d.env, root),
            .android => &.{ zigFor(a, d.io, d.env, root), "build", "--build-file", try std.fs.path.join(a, &.{ root, "build.zig" }), "android-linux" },
            else => &.{ zigFor(a, d.io, d.env, root), "build", "--build-file", try std.fs.path.join(a, &.{ root, "build.zig" }), "spec-dvui-host" },
        };
        const made = try runTool(a, d.io, argv, host_seconds);
        const path = switch (d.host) {
            .blitz => std.mem.trim(u8, made.stdout, " \r\n"),
            .macos => try std.fs.path.join(a, &.{ root, macos_host_library }),
            .android => try std.fs.path.join(a, &.{ root, android_host_library }),
            else => try std.fs.path.join(a, &.{ root, "zig-out", "spec-dvui", "host.o" }),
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

    /// The library of the Android test host, from the checkout (`zig build android-linux`).
    const android_host_library = "zig-out/android-linux/libhost.a";

    /// The command that makes `macos_host_library`.
    fn macosHostCommand(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, root: []const u8) ![]const []const u8 {
        const argv: []const []const u8 = if (builtin.os.tag == .macos)
            &.{ try std.fs.path.join(a, &.{ root, "scripts", "macos.sh" }), "host", "test" }
        else
            &.{ zigFor(a, io, env, root), "build", "--build-file", try std.fs.path.join(a, &.{ root, "build.zig" }), "macos-linux" };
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
                    .android => "the Android platform",
                    else => "the DVUI platform",
                },
                @tagName(d.host),
            });
            return null;
        }
        const host = try d.specHost() orelse return null;
        try Io.Dir.cwd().createDirPath(d.io, d.work);
        const exe = try std.fs.path.join(a, &.{ d.work, try std.fmt.allocPrint(a, "{d}-{s}", .{ index, std.fs.path.stem(app) }) });
        // dvui, android, and macos on Linux: the platform makes the app's archive, which zig links
        // with the spec host.
        const on_linux_host = d.host == .android or (d.host == .macos and builtin.os.tag == .linux);
        const links_archive = d.host == .dvui or on_linux_host;
        const output = if (links_archive) try std.mem.concat(a, u8, &.{ exe, ".a" }) else exe;
        Io.Dir.cwd().deleteFile(d.io, output) catch {};
        Io.Dir.cwd().deleteFile(d.io, exe) catch {};
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{
            try std.process.executablePathAlloc(d.io, a),
            "build",
            try std.fmt.allocPrint(a, "--roc={s}", .{d.roc}),
            // The macOS and Android platforms are built as scripts/spec-macos.sh and
            // `zig build android-linux-test` build them.
            if (d.host == .macos or d.host == .android) "--opt=speed" else "--opt=dev",
            try std.fmt.allocPrint(a, "--output={s}", .{output}),
        });
        if (links_archive) try argv.append(a, "--target=x64glibc");
        // On a Mac the macOS platform links the test host itself (targets/arm64mac).
        // The platform in place of the app's: the spec platform of a checkout's blitz, or the
        // platform of a release's host archive (each host).
        const replacement: ?[2][]const u8 = switch (d.from) {
            .release => |r| .{ r.url, r.platform },
            .checkout => if (d.host == .blitz) .{ try platformPath(a, d.io, app, stage.platformString(src).?), host } else null,
        };
        if (replacement) |r| try argv.appendSlice(a, &.{ "--replace-dep", r[0], r[1] });
        try argv.append(a, app);
        const built = try runTool(a, d.io, argv.items, host_seconds);
        if (!exists(d.io, output)) {
            try out.say("{s}{s}boink test: {s} did not build for the {s} spec host\n", .{ built.stdout, built.stderr, app, @tagName(d.host) });
            return null;
        }
        if (links_archive) {
            const zig = zigFor(a, d.io, d.env, switch (d.from) {
                .checkout => |r| r,
                .release => null,
            });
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
    /// of the DVUI platform, macos and android those of their own platform.
    fn runsApp(d: *const Driver, src: []const u8) bool {
        if (d.host == .dvui) return schemam.forApp(src) == &schemam.dvui;
        const row = flavor.appPlatform(src) orelse return false;
        if (d.host == .macos) return row.platform == .macos;
        if (d.host == .android) return row.platform == .android;
        return row.platform == .web or row.platform == .blitz;
    }

    fn run(d: *Driver, program: []const u8, spec: Spec) !Ran {
        const lines = try d.linesPath(spec, ".txt");
        if (d.host == .macos and builtin.os.tag == .macos) return d.runOnAppKit(program, lines, spec);
        // The Linux test host takes the lines as its argument.
        if (d.host == .macos or d.host == .android) return d.runProgram(&.{ program, lines }, spec_seconds);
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

/// Zig for the checkout at `root`: ZIG, else its `tools/zig/zig`, else zig. With no checkout
/// (a release), ZIG, else zig.
fn zigFor(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, root: ?[]const u8) []const u8 {
    if (env.get("ZIG")) |z| if (z.len > 0) return z;
    const local = std.fs.path.join(a, &.{ root orelse return "zig", "tools", "zig", "zig" }) catch return "zig";
    return if (exists(io, local)) local else "zig";
}

/// The native host: the app on the spec platform, built by boink itself so templates compile,
/// linked with the spec host by zig, and run on each spec (as platforms/spec/run.sh does). For an
/// app on a platform of a checkout, the spec platform is the checkout's (stage.zig
/// `specPlatform`) and its host is built from `<spec platform>/host/main.zig`. For an app on the
/// release URL of roc-boink-web, it is the bundle roc-boink-spec-platform of the same release
/// (specrelease.zig `specPlatformUrl`, in roc's cache), with its prebuilt host
/// `targets/x64glibc/host.o`.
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
        const pick = if (stage.urlWeb(src)) try n.releasePlatform(app, stage.platformString(src).?) else try stage.specPlatform(a, n.io, app, src);
        const dep = switch (pick) {
            .dep => |d| d,
            .fail => |why| {
                try out.say("boink test: {s}: {s}\n", .{ app, why });
                return null;
            },
            .none, .own => {
                const row = flavor.appPlatform(src);
                const other_host = if (row == null) "its own host's specs: a later boink" else switch (row.?.platform) {
                    .macos => "run --host=macos",
                    .android => "run --host=android",
                    else => "its own host's specs: a later boink",
                };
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

    /// The replacement of the release URL `pf` of roc-boink-web by the spec platform of its
    /// release, downloaded into roc's cache when it is not there.
    fn releasePlatform(n: *Native, app: []const u8, pf: []const u8) !stage.Pick {
        const a = n.a;
        const url = switch (try specrelease.specPlatformUrl(a, n.io, n.env, pf)) {
            .ok => |u| u,
            .fail => |why| return .{ .fail = why },
        };
        const dir = switch (try stage.cached(a, n.io, n.env, n.roc, std.fs.path.dirname(app) orelse ".", url, .platform)) {
            .dir => |d| d,
            .none => return .{ .fail = try std.fmt.allocPrint(a, "{s} has no content hash", .{url}) },
            .fail => |why| return .{ .fail = why },
        };
        return .{ .dep = .{ .old = pf, .new = try std.fs.path.join(a, &.{ dir, "main.roc" }) } };
    }

    /// The spec host's object for the spec platform `platform` (its main.roc): the prebuilt one
    /// of a release bundle (`targets/x64glibc/host.o`), else built once from its source.
    fn hostObject(n: *Native, platform: []const u8) !?[]const u8 {
        if (n.host_obj) |h| if (std.mem.eql(u8, h.platform, platform)) return h.path;
        const a = n.a;
        var out: Out = .{ .io = n.io };
        const prebuilt = try std.fs.path.join(a, &.{ std.fs.path.dirname(platform).?, "targets", target, "host.o" });
        if (exists(n.io, prebuilt)) {
            n.host_obj = .{ .platform = platform, .path = prebuilt };
            return prebuilt;
        }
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

/// The web host (web-tooling 3.3.3): the app's web build (the check flavor, or the release one),
/// written as `boink dev` writes it (`boink build --output=app.wasm`, then `boink site --dev`),
/// served by boink's dev server in test mode (devserve.zig `.testing`: no dev client, the test
/// scripts by the words of the page URL), with the app server of `Build.roc` behind it, as in
/// `boink dev`. Each spec runs on the web runner with `--base URL --at-base`: the app is at the
/// base URL. For an app on a platform of a checkout, the runner is tests/spec/web.roc of the
/// checkout, built once, and its Playwright driver is the checkout's (`tools/playwright`). For an
/// app on the release URL of roc-boink-web, the runner, the test scripts and the CDP helper are
/// the spec archive of the release (specrelease.zig `tools`), the page's scripts are the
/// bundle's `dev/www/`, and the driver is `BOINK_SPEC_DRIVER_DIR` or the pinned one of
/// `--install-browser`. The browser is in `BOINK_SPEC_BROWSER_DIR`, else in boink's cache
/// (`browserCache`), where `--install-browser` puts it.
const Web = struct {
    a: std.mem.Allocator,
    io: Io,
    env: *const std.process.Environ.Map,
    roc: []const u8,
    flavor: Flavor,
    /// `<app dir>/.boink/test/web`: the builds, the runner and its build log.
    work: []const u8,
    /// Where the runner runs (it reads tests/spec/cdp.mjs from there): the Boink checkout of the
    /// app's platform, or the unpacked spec archive of its release.
    root: []const u8,
    /// The web platform's www/: runtime.js, the add-ons and the test scripts.
    www: []const u8,
    /// The runner of the spec archive; null: build tests/spec/web.roc of the checkout.
    prebuilt: ?[]const u8 = null,
    /// The environment of the runner: boink's, with the driver on PATH and the browser.
    runner_env: std.process.Environ.Map,
    /// The built runner; `failed` after the reason.
    runner: Made = .unmade,
    /// The build that the servers serve now.
    served: ?Served = null,
    project_server: ?ProjectServer = null,

    const Made = union(enum) { unmade, failed, path: []const u8 };

    const Served = struct {
        /// The build directory (`build`'s program).
        out: []const u8,
        server: *devserve.Server,
        app_server: ?*appserverm.AppServer = null,
        /// The server's lines (`.boink/<app>/test/server.log`), printed after a failed spec.
        log_path: []const u8 = "",
        log: ?Io.File = null,
        /// The base URL of the app: the server and the site's base path.
        url: []const u8,
    };

    /// The time limit of one spec: a browser start and the page loads, on a loaded machine.
    const spec_seconds = 180;
    const build_seconds = 600;

    fn open(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, roc: []const u8, app: []const u8, work: []const u8) !Web {
        var out: Out = .{ .io = io };
        const parts = switch (try webParts(a, io, env, roc, app, work)) {
            .ok => |p| p,
            .fail => |why| {
                try out.say("boink test: {s}\n", .{why});
                return error.HostRefused;
            },
        };
        const tools = try webTools(a, io, env, parts.driver);
        const why: ?[]const u8 = if (!exists(io, try std.fs.path.join(a, &.{ parts.www, "test-clock.js" })))
            try std.fmt.allocPrint(a, "{s} has no test scripts (test-clock.js)", .{parts.www})
        else switch (tools) {
            .fail => |w| w,
            .ok => null,
        };
        if (why) |w| {
            try out.say("boink test: {s}\n", .{w});
            return error.HostRefused;
        }
        var runner_env = try env.clone(a);
        try runner_env.put("PATH", tools.ok.path);
        try runner_env.put("PLAYWRIGHT_BROWSERS_PATH", tools.ok.browsers);
        return .{ .a = a, .io = io, .env = env, .roc = roc, .flavor = .check, .work = work, .root = parts.root, .www = parts.www, .prebuilt = parts.prebuilt, .runner_env = runner_env };
    }

    /// The web build of `app` in `<work>/<index>-<name>/`: `app.wasm` and `site/`. Null after the
    /// reason.
    fn build(w: *Web, app: []const u8, index: usize) !?[]const u8 {
        const a = w.a;
        var out: Out = .{ .io = w.io };
        const src = Io.Dir.cwd().readFileAlloc(w.io, app, a, .limited(64 << 20)) catch |e| {
            try out.say("boink test: cannot read {s}: {s}\n", .{ app, @errorName(e) });
            return null;
        };
        const row = flavor.appPlatform(src);
        if (row == null or row.?.platform != .web) {
            try out.say("boink test: {s} is not on the web platform; the web host runs web apps\n", .{app});
            return null;
        }
        const dir = try std.fs.path.join(a, &.{ w.work, try std.fmt.allocPrint(a, "{d}-{s}", .{ index, std.fs.path.stem(app) }) });
        try Io.Dir.cwd().createDirPath(w.io, dir);
        const next = try std.fs.path.join(a, &.{ dir, "next.wasm" });
        const wasm = try std.fs.path.join(a, &.{ dir, "app.wasm" });
        Io.Dir.cwd().deleteFile(w.io, next) catch {};
        const self = try std.process.executablePathAlloc(w.io, a);
        const roc_flag = try std.fmt.allocPrint(a, "--roc={s}", .{w.roc});
        // The wasm options of `boink dev` (dev.zig), on the check stage for the check flavor.
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(a, &.{ self, "build", roc_flag, "--opt=dev", "--target=wasm32", "--wasm-stack-size=1048576" });
        if (w.flavor == .check) try argv.append(a, "--check");
        try argv.appendSlice(a, &.{ try std.fmt.allocPrint(a, "--output={s}", .{next}), app });
        const built = try runTool(a, w.io, argv.items, build_seconds);
        // roc's summary line decides, as in `boink dev`: it exits 0 after errors too.
        const report = try std.mem.concat(a, u8, &.{ built.stdout, built.stderr });
        if (!exists(w.io, next) or devm.errorsIn(report) > 0) {
            try out.say("{s}boink test: {s} did not build for the web\n", .{ report, app });
            return null;
        }
        try Io.Dir.cwd().rename(next, Io.Dir.cwd(), wasm, w.io);
        var site_argv: std.ArrayList([]const u8) = .empty;
        try site_argv.appendSlice(a, &.{ self, "site", roc_flag, try std.fmt.allocPrint(a, "--dev={s}", .{dir}), try std.fmt.allocPrint(a, "--wasm={s}", .{wasm}) });
        if (w.flavor == .release) try site_argv.append(a, "--release");
        try site_argv.append(a, app);
        const site = try runTool(a, w.io, site_argv.items, build_seconds);
        if (site.code != 0) {
            try out.say("{s}{s}boink test: the page of {s} was not written\n", .{ site.stdout, site.stderr, app });
            return null;
        }
        return dir;
    }

    fn run(w: *Web, program: []const u8, spec: Spec) !Ran {
        const a = w.a;
        const runner = try w.runnerTool() orelse return .{ .lines = "", .stderr = "", .code = 2 };
        const url = switch (try w.serve(program, spec.app)) {
            .url => |u| u,
            .fail => |why| return .{ .lines = "", .stderr = why, .code = 2 },
        };
        const cwd = try std.process.currentPathAlloc(w.io, a);
        const path = try std.fs.path.resolveAlloc(a, &.{ cwd, spec.path });
        // From the checkout: the `ime` step runs its tests/spec/cdp.mjs.
        const r = try runToolIn(a, w.io, &.{ runner, "--base", url, "--at-base", path }, spec_seconds, .{ .env = &w.runner_env, .cwd = w.root });
        if (r.code != 0) if (w.served) |s| if (s.log != null) {
            var out: Out = .{ .io = w.io };
            try out.say("specs (web): the app server's lines are in {s}\n", .{s.log_path});
        };
        return .{ .lines = r.stdout, .stderr = r.stderr, .code = r.code };
    }

    const Serve = union(enum) { url: []const u8, fail: []const u8 };

    /// The servers of the build `out` of `app`, started when another build (or none) is served:
    /// the dev server in test mode, and the app server of its `Build.roc` if it names one.
    fn serve(w: *Web, out: []const u8, app: []const u8) !Serve {
        if (w.served) |s| if (std.mem.eql(u8, s.out, out)) return .{ .url = s.url };
        w.close();
        const a = w.a;
        const cwd = try std.process.currentPathAlloc(w.io, a);
        const app_dir = std.fs.path.dirname(app) orelse ".";
        const out_abs = try std.fs.path.resolveAlloc(a, &.{ cwd, out });
        const server = devserve.Server.start(std.heap.smp_allocator, w.io, .{
            .port = 0,
            .www = try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir, "www" }),
            .out = out_abs,
            .dir = try std.fs.path.resolveAlloc(a, &.{ cwd, w.www }),
            .testing = true,
        }) catch |e| return .{ .fail = try std.fmt.allocPrint(a, "boink test: the test server did not start: {s}\n", .{@errorName(e)}) };
        const base = std.mem.trim(u8, Io.Dir.cwd().readFileAlloc(w.io, try std.fs.path.join(a, &.{ out, "site", "base" }), a, .limited(4096)) catch "/", " \t\r\n");
        const url = try std.fmt.allocPrint(a, "http://127.0.0.1:{d}{s}", .{ server.port(), if (std.mem.eql(u8, base, "/")) "" else base });
        w.served = .{ .out = out, .server = server, .url = url };
        if (try w.startAppServer(&w.served.?, app, out_abs)) |why| return .{ .fail = why };
        return .{ .url = url };
    }

    /// The app server of the `Build.roc` of `app` (3.1.2: `BOINK_DEV=1`, the test site as
    /// `BOINK_WWW`), built and started behind the test server. Null when it runs or the app names
    /// none, else why not.
    fn startAppServer(w: *Web, s: *Served, app: []const u8, build_dir: []const u8) !?[]const u8 {
        const a = w.a;
        const app_dir = std.fs.path.dirname(app) orelse ".";
        const name = std.fs.path.stem(app);
        var err: std.ArrayList(u8) = .empty;
        const want = if (w.project_server) |p| p.want else appserverm.readServer(a, w.io, &err, .{ .roc = w.roc, .app_dir = app_dir, .name = name, .env = w.env }) catch |e| switch (e) {
            error.ServerUnread => return try std.fmt.allocPrint(a, "{s}boink test: cannot read the server of {s}\n", .{ err.items, app }),
            else => return e,
        } orelse return null;
        const log_dir = try std.fs.path.join(a, &.{ app_dir, ".boink", name, "test" });
        try Io.Dir.cwd().createDirPath(w.io, log_dir);
        s.log_path = try std.fs.path.join(a, &.{ log_dir, "server.log" });
        s.log = try Io.Dir.cwd().createFile(w.io, s.log_path, .{});
        const srv = try a.create(appserverm.AppServer);
        srv.* = .{
            .io = w.io,
            .gpa = std.heap.smp_allocator,
            .self = try std.process.executablePathAlloc(w.io, a),
            .build_opts = &.{try std.fmt.allocPrint(a, "--roc={s}", .{w.roc})},
            .app_dir = if (w.project_server) |p| p.dir else app_dir,
            .file = want.file,
            .pairs = want.env,
            .exe = try std.fs.path.join(a, &.{ build_dir, "server" }),
            .next = try std.fs.path.join(a, &.{ build_dir, "server.next" }),
            .www = try std.fs.path.join(a, &.{ build_dir, "site" }),
            .env = w.env,
            .log = s.log,
        };
        s.app_server = srv;
        var out: Out = .{ .io = w.io };
        try out.say("boink test: building the server {s}\n", .{want.file});
        if (try srv.build(a)) |report| return try std.fmt.allocPrint(a, "{s}\nboink test: the server {s} did not build\n", .{ report, want.file });
        if (try srv.restart(a, true)) |why| return try std.fmt.allocPrint(a, "boink test: the server {s} did not start: {s}\n", .{ want.file, why });
        s.server.setAnswers(.{ .answers = if (want.prefixes) |p| .{ .paths = p } else .all });
        try s.server.setUpstream(srv.port);
        return null;
    }

    /// The runner of the spec archive, or tests/spec/web.roc of the checkout, built once; null
    /// after the reason.
    fn runnerTool(w: *Web) !?[]const u8 {
        if (w.prebuilt) |p| return p;
        switch (w.runner) {
            .path => |p| return p,
            .failed => return null,
            .unmade => {},
        }
        const a = w.a;
        try Io.Dir.cwd().createDirPath(w.io, w.work);
        // Absolute: the runner runs from the checkout.
        const exe = try std.fs.path.resolveAlloc(a, &.{ try std.process.currentPathAlloc(w.io, a), w.work, "web" });
        Io.Dir.cwd().deleteFile(w.io, exe) catch {};
        const source = try std.fs.path.join(a, &.{ w.root, "tests", "spec", "web.roc" });
        var out: Out = .{ .io = w.io };
        try out.say("boink test: building the web spec runner {s}\n", .{source});
        // roc exits 2 on a warning (roc-playwright has one), so the program decides.
        const built = try runTool(a, w.io, &.{ w.roc, "build", "--specialize=yes", try std.fmt.allocPrint(a, "--output={s}", .{exe}), source }, build_seconds);
        if (!exists(w.io, exe)) {
            w.runner = .failed;
            try out.say("{s}{s}boink test: {s} did not build\n", .{ built.stdout, built.stderr, source });
            return null;
        }
        w.runner = .{ .path = exe };
        return exe;
    }

    /// Stop the servers.
    fn close(w: *Web) void {
        const s = w.served orelse return;
        if (s.app_server) |srv| srv.deinit();
        s.server.stop();
        if (s.log) |f| f.close(w.io);
        w.served = null;
    }
};

/// The parts of the web host for `app`: from the checkout of its platform path, or from the
/// release of its roc-boink-web URL.
const WebParts = struct {
    root: []const u8,
    www: []const u8,
    prebuilt: ?[]const u8 = null,
    /// The directory of the checkout's Playwright driver; null for a release.
    driver: ?[]const u8,
};

fn webParts(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, roc: []const u8, app: []const u8, work: []const u8) !union(enum) { ok: WebParts, fail: []const u8 } {
    const src = Io.Dir.cwd().readFileAlloc(io, app, a, .limited(64 << 20)) catch |e|
        return .{ .fail = try std.fmt.allocPrint(a, "cannot read {s}: {s}", .{ app, @errorName(e) }) };
    const pf = stage.platformString(src) orelse return .{ .fail = try std.fmt.allocPrint(a, "{s} names no platform", .{app}) };
    if (!stage.isUrl(pf)) {
        const root = switch (try checkoutRoot(a, io, app)) {
            .dir => |d| d,
            .fail => |why| return .{ .fail = why },
        };
        return .{ .ok = .{
            .root = root,
            .www = try std.fs.path.join(a, &.{ root, "platforms", "web", "www" }),
            .driver = try std.fs.path.join(a, &.{ root, "tools", "playwright", "node_modules", ".bin" }),
        } };
    }
    if (!stage.urlWeb(src)) return .{ .fail = try std.fmt.allocPrint(a, "{s} is not on the web platform; the web host runs web apps", .{app}) };
    const tools_dir = switch (try specrelease.tools(a, io, env, pf)) {
        .ok => |d| d,
        .fail => |why| return .{ .fail = why },
    };
    const bundle = switch (try stage.cached(a, io, env, roc, std.fs.path.dirname(app) orelse ".", pf, .platform)) {
        .dir => |d| d,
        .none => return .{ .fail = try std.fmt.allocPrint(a, "{s} has no content hash", .{pf}) },
        .fail => |why| return .{ .fail = why },
    };
    // The page's scripts: the bundle's dev/www/ (the scripts of `boink dev`), then the test
    // scripts of the archive.
    const www = try std.fs.path.join(a, &.{ work, "www" });
    Io.Dir.cwd().deleteTree(io, www) catch {};
    try Io.Dir.cwd().createDirPath(io, www);
    for ([_][]const u8{ try std.fs.path.join(a, &.{ bundle, "dev", "www" }), try std.fs.path.join(a, &.{ tools_dir, "www" }) }) |from|
        copyFiles(a, io, from, www) catch |e| return .{ .fail = try std.fmt.allocPrint(a, "cannot copy the scripts of {s}: {s}", .{ from, @errorName(e) }) };
    return .{ .ok = .{ .root = tools_dir, .www = www, .prebuilt = try std.fs.path.join(a, &.{ tools_dir, "bin", "web" }), .driver = null } };
}

/// Copy the files (not the directories) of the directory `from` into `into`.
fn copyFiles(a: std.mem.Allocator, io: Io, from: []const u8, into: []const u8) !void {
    var dir = try Io.Dir.cwd().openDir(io, from, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .file) continue;
        try Io.Dir.cwd().copyFile(try std.fs.path.join(a, &.{ from, e.name }), Io.Dir.cwd(), try std.fs.path.join(a, &.{ into, e.name }), io, .{});
    }
}

const WebTools = union(enum) {
    ok: struct {
        /// PATH for the runner: the driver's directory (and the checkout's Node) first.
        path: []const u8,
        browsers: []const u8,
    },
    fail: []const u8,
};

/// The Playwright driver and the browser of the web specs. The driver: `BOINK_SPEC_DRIVER_DIR`
/// (a directory with a `playwright` command), else `checkout_driver` (the checkout's
/// tools/playwright, on the checkout's tools/node), else the pinned one of `--install-browser`
/// (on its own Node).
fn webTools(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, checkout_driver: ?[]const u8) !WebTools {
    const given = env.get("BOINK_SPEC_DRIVER_DIR") orelse "";
    var node: ?[]const u8 = null;
    const driver = if (given.len > 0) given else if (checkout_driver) |d| blk: {
        node = try std.fs.path.resolveAlloc(a, &.{ d, "..", "..", "..", "node", "bin" });
        break :blk d;
    } else if (try specrelease.installedDriver(a, io, env)) |d| blk: {
        node = d.node_bin;
        break :blk d.bin;
    } else return .{ .fail = "no Playwright driver for the web specs: run `boink test --host=web --install-browser`, or set BOINK_SPEC_DRIVER_DIR to a directory with a `playwright` command" };
    if (!exists(io, try std.fs.path.join(a, &.{ driver, "playwright" })))
        return .{ .fail = try std.fmt.allocPrint(a, "no Playwright driver in {s}: run scripts/fetch-tools.sh in the checkout, or `boink test --host=web --install-browser`", .{driver}) };
    const browsers = try browserDir(a, io, env) orelse
        return .{ .fail = "no browser for the web specs: run `boink test --host=web --install-browser`, or set BOINK_SPEC_BROWSER_DIR to a Playwright browsers directory" };
    var path: std.ArrayList(u8) = .empty;
    try path.appendSlice(a, driver);
    if (node) |n| if (exists(io, n)) try path.print(a, ":{s}", .{n});
    if (env.get("PATH")) |p| try path.print(a, ":{s}", .{p});
    return .{ .ok = .{ .path = path.items, .browsers = browsers } };
}

/// The browsers directory of the web specs: `BOINK_SPEC_BROWSER_DIR`, else boink's cache when
/// `--install-browser` filled it; null when there is none.
fn browserDir(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map) !?[]const u8 {
    if (env.get("BOINK_SPEC_BROWSER_DIR")) |d| if (d.len > 0) return d;
    const cache = try browserCache(a, env) orelse return null;
    return if (exists(io, cache)) cache else null;
}

/// `<cache>/boink/spec/<boink version>/ms-playwright` (specrelease.zig `installDir`); the cache
/// is XDG_CACHE_HOME, else HOME/.cache. Null when neither is set.
fn browserCache(a: std.mem.Allocator, env: *const std.process.Environ.Map) !?[]const u8 {
    const dir = try specrelease.installDir(a, env) orelse return null;
    return try std.fs.path.join(a, &.{ dir, "ms-playwright" });
}

/// `boink test --host=web --install-browser`: the pinned Playwright driver and headless
/// Chromium of this system (specrelease.zig `browser_pins`), each file checked against its
/// SHA-256, into boink's cache (`specrelease.installDir`). Exit 0 when both are there.
pub fn installBrowser(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map) !u8 {
    var out: Out = .{ .io = io };
    if (env.get("BOINK_SPEC_BROWSER_DIR")) |d| if (d.len > 0) {
        try out.say("boink test: BOINK_SPEC_BROWSER_DIR is set: the web specs use the browser in {s}; nothing to install\n", .{d});
        return 0;
    };
    const pins = specrelease.pinsOf(specrelease.system orelse "") orelse {
        try out.say("boink test: boink has no pinned browser for this system (x86_64 Linux and arm64 macOS only)\n", .{});
        return 2;
    };
    const dir = try specrelease.installDir(a, env) orelse {
        try out.say("boink test: neither XDG_CACHE_HOME nor HOME is set: no place for the browser\n", .{});
        return 2;
    };
    if (try specrelease.install(a, io, pins, dir)) |why| {
        try out.say("boink test: {s}\nboink test: the browser was not installed\n", .{why});
        return 1;
    }
    try out.say("boink test: the browser and its driver are in {s}\n", .{dir});
    return 0;
}

/// Judge one spec's run and print its line. True when it passes. With `bless`, write its
/// golden instead (a passing or failing run alike: a golden may hold a failure).
fn judge(a: std.mem.Allocator, io: Io, out: *Out, host: []const u8, spec: Spec, ran: Ran, bless: bool) !bool {
    const code = ran.code orelse {
        try out.say("{s}specs ({s}): {s}  FAIL: the runner did not end in time\n", .{ ran.lines, host, spec.name });
        return false;
    };
    if (code > 1) {
        // A crash's stack trace can be long: its start says where.
        const err = ran.stderr[0..@min(ran.stderr.len, max_stderr)];
        const cut = if (err.len < ran.stderr.len) "\n(the rest of the runner's stderr is cut)\n" else "";
        try out.say("{s}{s}{s}specs ({s}): {s}  FAIL: the runner exited {d}\n", .{ ran.lines, err, cut, host, spec.name, code });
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

/// How much of a failed runner's stderr `judge` prints.
const max_stderr = 4096;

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

/// Run `argv` with no input; its outputs and exit code (null: killed after `seconds`; 128 + N:
/// ended by signal N, a crash; 127: it could not start).
fn runTool(a: std.mem.Allocator, io: Io, argv: []const []const u8, seconds: i64) !Tool {
    return runToolIn(a, io, argv, seconds, .{});
}

/// Where `runToolIn` runs a program: boink's environment and directory unless given.
const Place = struct {
    env: ?*const std.process.Environ.Map = null,
    cwd: ?[]const u8 = null,
};

/// `runTool` with another environment or working directory.
fn runToolIn(a: std.mem.Allocator, io: Io, argv: []const []const u8, seconds: i64, place: Place) !Tool {
    var child = std.process.spawn(io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .pipe,
        .environ_map = place.env,
        .cwd = if (place.cwd) |d| .{ .path = d } else .inherit,
    }) catch |e|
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
    // A crash is no time limit: 128 + the signal, as a shell gives it.
    const code: ?u8 = switch (term) {
        .exited => |c| c,
        .signal => |sig| 128 +| @as(u8, @truncate(@backingInt(sig))),
        .stopped, .unknown => null,
    };
    return .{ .stdout = stdout, .stderr = stderr, .code = code };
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
    const mobile = "(test \"x\" (setup (app \"m.roc\" macos) (app \"a.roc\" android)))";
    try std.testing.expectEqualStrings("a.roc", specApp(mobile, viewOf(.android)).?);
    try std.testing.expectEqualStrings("m.roc", specApp(mobile, viewOf(.macos)).?);
    try std.testing.expect(specApp(mobile, viewOf(.native)) == null);
}

test "spectest refusal: android runs where the Linux test host runs; ios is refused" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const on_x64_linux = builtin.os.tag == .linux and builtin.cpu.arch == .x86_64;
    try std.testing.expectEqual(on_x64_linux, try refusal(a, .android) == null);
    try std.testing.expect(std.mem.indexOf(u8, (try refusal(a, .ios)).?, "no spec host for ios") != null);
}

test "spectest checkoutRoot: the checkout of a path platform; a URL or another platform is not one" {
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
    try std.testing.expect(std.mem.indexOf(u8, (try checkoutRoot(a, io, app)).fail, "is a release URL") != null);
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

test "spectest runTool: a crash is 128 + its signal, not the time limit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const crashed = try runTool(a, std.testing.io, &.{ "/bin/sh", "-c", "kill -SEGV $$" }, 30);
    try std.testing.expectEqual(@as(?u8, 128 + 11), crashed.code);
    const exited = try runTool(a, std.testing.io, &.{ "/bin/sh", "-c", "echo hi; exit 1" }, 30);
    try std.testing.expectEqual(@as(?u8, 1), exited.code);
    try std.testing.expectEqualStrings("hi\n", exited.stdout);
}

test "spectest parseArgs: the web flavor and --install-browser" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var err: std.ArrayList(u8) = .empty;
    const p = (try parseArgs(a, &err, &.{ "--host=web", "--flavor=release", "--install-browser" })).?;
    try std.testing.expect(p.opts.host == .web and p.opts.flavor == .release and p.opts.install_browser);
    try std.testing.expect((try parseArgs(a, &err, &.{"--host=web"})).?.opts.flavor == .check);
    try std.testing.expect(try parseArgs(a, &err, &.{"--flavor=debug"}) == null);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "no flavor `debug`") != null);
}

test "spectest browserDir: BOINK_SPEC_BROWSER_DIR, else boink's cache when it is there" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var env: std.process.Environ.Map = .init(a);
    try env.put("XDG_CACHE_HOME", "/nonexistent-boink-cache");
    try std.testing.expectEqualStrings(try std.fs.path.join(a, &.{ "/nonexistent-boink-cache", "boink", "spec", gen.version, "ms-playwright" }), (try browserCache(a, &env)).?);
    try std.testing.expect(try browserDir(a, io, &env) == null);
    try env.put("BOINK_SPEC_BROWSER_DIR", "/b");
    try std.testing.expectEqualStrings("/b", (try browserDir(a, io, &env)).?);
    var home: std.process.Environ.Map = .init(a);
    try home.put("HOME", "/h");
    try std.testing.expect(std.mem.startsWith(u8, (try browserCache(a, &home)).?, "/h/.cache/boink/spec/"));
}

test "spectest defaultHost: the host of the app's platform; native for a web app" {
    const header = "app [main] {{ pf: platform \"{s}\" }}\n";
    var buf: [256]u8 = undefined;
    const cases = [_]struct { platform: []const u8, host: Host }{
        .{ .platform = "../platforms/web/main.roc", .host = .native },
        .{ .platform = "../platforms/blitz/main.roc", .host = .blitz },
        .{ .platform = "../platforms/dvui/main.roc", .host = .dvui },
        .{ .platform = "../platforms/macos/main.roc", .host = .macos },
        .{ .platform = "../platforms/android/main.roc", .host = .android },
        .{ .platform = "https://h/roc-boink-dvui-platform-Ab3.tar.zst", .host = .dvui },
    };
    for (cases) |c| try std.testing.expectEqual(c.host, defaultHost(try std.fmt.bufPrint(&buf, header, .{c.platform})));
    try std.testing.expectEqual(Host.native, defaultHost("no header"));
}

test "spectest driverSource: a release URL takes the host's archive and the emit tool of the web archive" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    const dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const cwd = try std.process.currentPathAlloc(io, a);
    const cache = try std.fs.path.join(a, &.{ cwd, dir, "cache" });
    var env: std.process.Environ.Map = .init(a);
    try env.put("XDG_CACHE_HOME", cache);
    const app = try std.fs.path.join(a, &.{ dir, "app.roc" });
    try tmp.dir.writeFile(io, .{ .sub_path = "app.roc", .data = "app [main] { pf: platform \"http://127.0.0.1:1/r/roc-boink-dvui-platform-Ab3.tar.zst\" }\n" });
    // The release's SHA256SUMS, as boink keeps it, and the two archives as unpacked: no download.
    const host_sum = "1111111111111111111111111111111111111111111111111111111111111111";
    const web_sum = "2222222222222222222222222222222222222222222222222222222222222222";
    const sys = specrelease.system orelse return error.SkipZigTest;
    try tmp.dir.createDirPath(io, "cache/boink/spec/release/Ab3");
    try tmp.dir.writeFile(io, .{ .sub_path = "cache/boink/spec/release/Ab3/SHA256SUMS", .data = try std.fmt.allocPrint(a, "{s}  boink-spec-dvui-{s}.tar.gz\n{s}  boink-spec-web-{s}.tar.gz\n", .{ host_sum, sys, web_sum, sys }) });
    try tmp.dir.createDirPath(io, "cache/boink/spec/tools/" ++ host_sum ++ "/platform");
    try tmp.dir.writeFile(io, .{ .sub_path = "cache/boink/spec/tools/" ++ host_sum ++ "/platform/main.roc", .data = "" });
    try tmp.dir.createDirPath(io, "cache/boink/spec/tools/" ++ web_sum ++ "/bin");
    try tmp.dir.writeFile(io, .{ .sub_path = "cache/boink/spec/tools/" ++ web_sum ++ "/bin/web", .data = "" });
    const got = (try driverSource(a, io, &env, .dvui, app)).ok.release;
    try std.testing.expectEqualStrings("http://127.0.0.1:1/r/roc-boink-dvui-platform-Ab3.tar.zst", got.url);
    try std.testing.expectEqualStrings(try std.fs.path.join(a, &.{ cache, "boink", "spec", "tools", host_sum, "platform", "main.roc" }), got.platform);
    try std.testing.expectEqualStrings(try std.fs.path.join(a, &.{ cache, "boink", "spec", "tools", host_sum, "host.o" }), got.link.?);
    try std.testing.expectEqualStrings(try std.fs.path.join(a, &.{ cache, "boink", "spec", "tools", web_sum, "bin", "emit" }), got.emit);
    // A release with no archive of the host says so, with no download.
    const why = (try driverSource(a, io, &env, .android, app)).fail;
    try std.testing.expect(std.mem.indexOf(u8, why, try std.fmt.allocPrint(a, "has no boink-spec-android-{s}.tar.gz", .{sys})) != null);
}
