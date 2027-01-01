//! The spec stages of a release for `boink test` (web-tooling 3.3.3, WT-T6 and WT-T8), and the pinned
//! browser of the web specs.
//!
//! An app that names its platform by a release URL `<dir>/roc-boink-<name>-<hash>.tar.zst`
//! finds the test-only parts of the release beside that bundle, in the same directory `<dir>/`
//! (the release page, or the local server of a release check):
//!
//! | Part | File of the release | How boink finds it |
//! |---|---|---|
//! | The spec platform (`--host=native`) | `roc-boink-spec-platform-<hash>.tar.zst` | its row in `<dir>/urls.txt`; roc downloads it into its package cache (stage.zig `cached`) |
//! | The web runner and the emit tool | `boink-spec-web-<system>.tar.gz` | its line in `<dir>/SHA256SUMS`; checked and unpacked into `<cache>/boink/spec/tools/<sha256>/` |
//! | The spec host of blitz, dvui, macos (the Linux test host) and android (`spec_hosts`, WT-T8) | `boink-spec-<host>-x86_64-linux.tar.gz` | the same |
//!
//! boink downloads `urls.txt` and `SHA256SUMS` once for each platform bundle, into
//! `<cache>/boink/spec/release/<bundle hash>/` (the bundle hash names one release).
//!
//! The browser of the web specs (`browser_pins`): Playwright's driver (the npm package
//! playwright-core, on Node) and chromium-headless-shell. `boink test --host=web
//! --install-browser` downloads them from the URLs of the pins, checks the SHA-256 of each file
//! and unpacks them into `<cache>/boink/spec/<boink version>/`. The downloads use curl, the
//! archives tar and the browser's zip unzip (all on macOS; on Linux, the packages curl, tar and
//! unzip).

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const stage = @import("stage.zig");
const gen = @import("gen.zig");
const runner = @import("runner.zig");

/// A file or a value, or why there is none.
pub const Got = union(enum) { ok: []const u8, fail: []const u8 };

/// The release name of this system in the names of the spec archives; null where no archive is
/// made.
pub const system: ?[]const u8 = systemName(builtin.os.tag, builtin.cpu.arch);

fn systemName(os: std.Target.Os.Tag, arch: std.Target.Cpu.Arch) ?[]const u8 {
    if (os == .linux and arch == .x86_64) return "x86_64-linux";
    if (os == .macos and arch == .aarch64) return "aarch64-macos";
    return null;
}

/// The bundle name of the spec platform, the first column of its row in `urls.txt`.
pub const spec_platform_name = "roc-boink-spec-platform";

/// The file of the spec archive of `part` for `sys`. `web`: the web runner (`bin/web`), the
/// emit tool (`bin/emit`), the test scripts of the web page (`www/`) and the CDP helper of the
/// runner (`tests/spec/cdp.mjs`). A host of `spec_hosts`: its platform and host.
pub fn archiveFile(a: std.mem.Allocator, part: []const u8, sys: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a, "boink-spec-{s}-{s}.tar.gz", .{ part, sys });
}

/// `<XDG_CACHE_HOME or HOME/.cache>/boink`; null when neither is set.
pub fn boinkCache(a: std.mem.Allocator, env: *const std.process.Environ.Map) !?[]const u8 {
    const xdg = env.get("XDG_CACHE_HOME") orelse "";
    const cache = if (xdg.len > 0) xdg else if (env.get("HOME")) |h| try std.fs.path.join(a, &.{ h, ".cache" }) else return null;
    return try std.fs.path.join(a, &.{ cache, "boink" });
}

/// The URL of the release directory of a bundle URL: the URL without its file name, ending in `/`.
fn releaseDir(url: []const u8) []const u8 {
    const end = std.mem.indexOfAny(u8, url, "?#") orelse url.len;
    const slash = std.mem.lastIndexOfScalar(u8, url[0..end], '/') orelse return url[0..end];
    return url[0 .. slash + 1];
}

/// The file `name` of the release of the bundle `pf_url`: downloaded once into
/// `<cache>/boink/spec/release/<bundle hash>/`.
fn releaseFile(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, pf_url: []const u8, name: []const u8) !Got {
    const hash = stage.urlHash(pf_url) orelse return .{ .fail = try std.fmt.allocPrint(a, "{s} has no content hash", .{pf_url}) };
    const cache = try boinkCache(a, env) orelse return .{ .fail = "neither XDG_CACHE_HOME nor HOME is set: no place for the files of the release" };
    const dir = try std.fs.path.join(a, &.{ cache, "spec", "release", hash });
    const path = try std.fs.path.join(a, &.{ dir, name });
    if (exists(io, path)) return .{ .ok = path };
    try Io.Dir.cwd().createDirPath(io, dir);
    const url = try std.mem.concat(a, u8, &.{ releaseDir(pf_url), name });
    const part = try std.mem.concat(a, u8, &.{ path, ".part" });
    if (try download(a, io, url, part, fetch_seconds)) |why| return .{ .fail = why };
    try Io.Dir.cwd().rename(part, Io.Dir.cwd(), path, io);
    return .{ .ok = path };
}

/// The URL of the spec platform of the release of the web bundle `pf_url`: the file of its row
/// in the release's `urls.txt`, in the directory of `pf_url` (so roc downloads it from where the
/// app's platform comes from; roc keeps it by its hash).
pub fn specPlatformUrl(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, pf_url: []const u8) !Got {
    const urls = switch (try releaseFile(a, io, env, pf_url, "urls.txt")) {
        .ok => |p| p,
        .fail => |why| return .{ .fail = why },
    };
    const text = try Io.Dir.cwd().readFileAlloc(io, urls, a, .limited(1 << 20));
    const url = rowUrl(text, spec_platform_name) orelse
        return .{ .fail = try std.fmt.allocPrint(a, "the release of {s} has no spec platform (no row {s} in {s}): its boink test runs on a Boink checkout only", .{ pf_url, spec_platform_name, urls }) };
    return .{ .ok = try std.mem.concat(a, u8, &.{ releaseDir(pf_url), std.fs.path.basenamePosix(url) }) };
}

/// The URL of the row `name` of a urls.txt (`name url` lines).
fn rowUrl(text: []const u8, name: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var cols = std.mem.tokenizeAny(u8, line, " \t\r");
        const first = cols.next() orelse continue;
        if (!std.mem.eql(u8, first, name)) continue;
        return cols.next();
    }
    return null;
}

/// The SHA-256 (hex) of `file` in a SHA256SUMS text (`<sha256>  <file>` lines).
fn sumOf(text: []const u8, file: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var cols = std.mem.tokenizeAny(u8, line, " \t\r");
        const sum = cols.next() orelse continue;
        const name = cols.next() orelse continue;
        // `sha256sum -b` writes `*FILE`.
        const bare = if (std.mem.startsWith(u8, name, "*")) name[1..] else name;
        if (sum.len == 64 and std.mem.eql(u8, bare, file)) return sum;
    }
    return null;
}

/// The unpacked web spec archive of this system from the release of the bundle `pf_url`.
pub fn tools(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, pf_url: []const u8) !Got {
    return archive(a, io, env, pf_url, "web", "bin/web");
}

/// The spec hosts of the window and phone platforms that a release has (WT-T8): one archive
/// `boink-spec-<host>-<system>.tar.gz` each, only for x86_64 Linux. It holds `platform/`, the
/// platform to build the app on (the modules, core by its release URL, only the target
/// x64glibc; blitz: with the spec host in `targets/x64glibc/`), and the host that boink links
/// the app's archive with (`link`; none for blitz, whose platform links it). The emit tool is
/// the one of the web archive (`tools`).
pub const SpecHost = struct { name: []const u8, link: ?[]const u8 };

pub const spec_hosts = [_]SpecHost{
    .{ .name = "blitz", .link = null },
    .{ .name = "dvui", .link = "host.o" },
    .{ .name = "macos", .link = "libhost.a" },
    .{ .name = "android", .link = "libhost.a" },
};

/// The row of `spec_hosts` named `name`; null for a host with no release archive.
pub fn specHost(name: []const u8) ?SpecHost {
    for (spec_hosts) |h| if (std.mem.eql(u8, h.name, name)) return h;
    return null;
}

/// The unpacked archive of the spec host `name` (a row of `spec_hosts`) of this system, from
/// the release of the bundle `pf_url`.
pub fn hostStage(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, pf_url: []const u8, name: []const u8) !Got {
    return archive(a, io, env, pf_url, name, "platform/main.roc");
}

/// The unpacked spec archive `boink-spec-<part>-<system>.tar.gz` of this system from the
/// release of the bundle `pf_url`: `<cache>/boink/spec/tools/<sha256>/`, downloaded and checked
/// against the release's SHA256SUMS the first time. `marker`: a file of the archive that tells
/// that it is unpacked.
fn archive(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, pf_url: []const u8, part: []const u8, marker: []const u8) !Got {
    const sys = system orelse return .{ .fail = try std.fmt.allocPrint(a, "the release has no {s} spec archive for this system", .{part}) };
    const file = try archiveFile(a, part, sys);
    const sums = switch (try releaseFile(a, io, env, pf_url, "SHA256SUMS")) {
        .ok => |p| p,
        .fail => |why| return .{ .fail = why },
    };
    const sum = sumOf(try Io.Dir.cwd().readFileAlloc(io, sums, a, .limited(1 << 20)), file) orelse
        return .{ .fail = try std.fmt.allocPrint(a, "the release of {s} has no {s} (no line in {s}): its {s} specs run on a Boink checkout only", .{ pf_url, file, sums, part }) };
    const cache = (try boinkCache(a, env)).?;
    const dir = try std.fs.path.join(a, &.{ cache, "spec", "tools", sum });
    if (exists(io, try std.fs.path.join(a, &.{ dir, marker }))) return .{ .ok = dir };
    const download_path = try std.mem.concat(a, u8, &.{ dir, ".tar.gz" });
    if (try fetchPinned(a, io, .{ .url = try std.mem.concat(a, u8, &.{ releaseDir(pf_url), file }), .sha256 = sum }, download_path)) |why| return .{ .fail = why };
    const part_dir = try std.mem.concat(a, u8, &.{ dir, ".part" });
    Io.Dir.cwd().deleteTree(io, part_dir) catch {};
    if (try unpack(a, io, download_path, part_dir, .tar)) |why| return .{ .fail = why };
    if (!exists(io, try std.fs.path.join(a, &.{ part_dir, marker })))
        return .{ .fail = try std.fmt.allocPrint(a, "{s} of the release of {s} has no {s}", .{ file, pf_url, marker }) };
    Io.Dir.cwd().deleteTree(io, dir) catch {};
    try Io.Dir.cwd().rename(part_dir, Io.Dir.cwd(), dir, io);
    return .{ .ok = dir };
}

/// A file to download and its SHA-256 (hex).
pub const Pin = struct { url: []const u8, sha256: []const u8 };

/// The browser of the web specs on one system. The driver is playwright-core on Node (the
/// checkout's versions: scripts/fetch-tools.sh `PLAYWRIGHT_VERSION`, tools/node); the browser is
/// the chromium-headless-shell of that Playwright (`browsers.json`: revision 1248, Chrome for
/// Testing 156.0.8078.4), in the directory where Playwright looks for it.
pub const BrowserPins = struct {
    node: Pin,
    /// The top directory of the Node archive.
    node_dir: []const u8,
    shell: Pin,
    /// The top directory of the browser's zip.
    shell_dir: []const u8,
};

/// The npm package of the driver (its files are under `package/`).
pub const playwright_core: Pin = .{
    .url = "https://registry.npmjs.org/playwright-core/-/playwright-core-1.64.0.tgz",
    .sha256 = "90c8b6b19da0a1b1e9a004cd6ff3e49e82668a0856e01efcc0e2d9c2b4466bb6",
};

/// The directory of the browser in a Playwright browsers directory.
pub const shell_revision_dir = "chromium_headless_shell-1248";

/// The pins of each system that runs web specs (spectest.zig `refusal`).
pub const browser_pins = [_]struct { system: []const u8, pins: BrowserPins }{
    .{ .system = "x86_64-linux", .pins = .{
        .node = .{ .url = "https://nodejs.org/dist/v26.15.1/node-v26.15.1-linux-x64.tar.gz", .sha256 = "1866b4e5a0116e006cdffd40c32980429760613406df18fa5e8900efd0a662cd" },
        .node_dir = "node-v26.15.1-linux-x64",
        .shell = .{ .url = "https://cdn.playwright.dev/builds/cft/156.0.8078.4/linux64/chrome-headless-shell-linux64.zip", .sha256 = "c3e50596aef52c58f8fda3c6b3411c33d34c88b177b3ed1c2243359fd3b8ba20" },
        .shell_dir = "chrome-headless-shell-linux64",
    } },
    .{ .system = "aarch64-macos", .pins = .{
        .node = .{ .url = "https://nodejs.org/dist/v26.15.1/node-v26.15.1-darwin-arm64.tar.gz", .sha256 = "61736b6519adcc3142aba5a7cffe0763cd750f96b58a27ea4c95f109d9fe6515" },
        .node_dir = "node-v26.15.1-darwin-arm64",
        .shell = .{ .url = "https://cdn.playwright.dev/builds/cft/156.0.8078.4/mac-arm64/chrome-headless-shell-mac-arm64.zip", .sha256 = "94e4337b70cbc5638f0935fbc46b9f242bc7416f657e3fbe924baf348404b53d" },
        .shell_dir = "chrome-headless-shell-mac-arm64",
    } },
};

/// The pins of `sys`; null for a system with none.
pub fn pinsOf(sys: []const u8) ?BrowserPins {
    for (browser_pins) |row| if (std.mem.eql(u8, row.system, sys)) return row.pins;
    return null;
}

/// `<cache>/boink/spec/<boink version>/`: the pinned driver (`driver/`) and browsers directory
/// (`ms-playwright/`). Null when no cache directory is set.
pub fn installDir(a: std.mem.Allocator, env: *const std.process.Environ.Map) !?[]const u8 {
    const cache = try boinkCache(a, env) orelse return null;
    return try std.fs.path.join(a, &.{ cache, "spec", gen.version });
}

/// The pinned driver, when it is installed: the directory of its `playwright` command and that
/// of its Node (the web runner's `ime` step runs `node` too).
pub const Driver = struct { bin: []const u8, node_bin: []const u8 };

pub fn installedDriver(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map) !?Driver {
    const dir = try installDir(a, env) orelse return null;
    const pins = pinsOf(system orelse return null) orelse return null;
    const bin = try std.fs.path.join(a, &.{ dir, "driver", "bin" });
    if (!exists(io, try std.fs.path.join(a, &.{ bin, "playwright" }))) return null;
    return .{ .bin = bin, .node_bin = try std.fs.path.join(a, &.{ dir, "driver", pins.node_dir, "bin" }) };
}

/// Install the pinned driver and browser of `pins` into `dir` (`installDir`); each part that is
/// there already stays. Null when both are there, else why not.
pub fn install(a: std.mem.Allocator, io: Io, pins: BrowserPins, dir: []const u8) !?[]const u8 {
    const driver = try std.fs.path.join(a, &.{ dir, "driver" });
    const shim = try std.fs.path.join(a, &.{ driver, "bin", "playwright" });
    if (!exists(io, shim)) {
        try say(io, "boink test: the Playwright driver ({s} on {s}) into {s}\n", .{ playwright_core.url, pins.node.url, driver });
        Io.Dir.cwd().deleteTree(io, driver) catch {};
        const part = try std.mem.concat(a, u8, &.{ driver, ".part" });
        Io.Dir.cwd().deleteTree(io, part) catch {};
        for ([_]Pin{ pins.node, playwright_core }, [_][]const u8{ "node.tar.gz", "core.tgz" }) |pin, name| {
            const file = try std.fs.path.join(a, &.{ dir, name });
            if (try fetchPinned(a, io, pin, file)) |why| return why;
            if (try unpack(a, io, file, part, .tar)) |why| return why;
        }
        const node = try std.fs.path.join(a, &.{ driver, pins.node_dir, "bin", "node" });
        const cli = try std.fs.path.join(a, &.{ driver, "package", "cli.js" });
        try Io.Dir.cwd().createDirPath(io, try std.fs.path.join(a, &.{ part, "bin" }));
        const shim_part = try std.fs.path.join(a, &.{ part, "bin", "playwright" });
        try Io.Dir.cwd().writeFile(io, .{
            .sub_path = shim_part,
            .data = try std.fmt.allocPrint(a, "#!/bin/sh\nexec \"{s}\" \"{s}\" \"$@\"\n", .{ node, cli }),
        });
        const f = try Io.Dir.cwd().openFile(io, shim_part, .{ .mode = .read_write });
        defer f.close(io);
        try f.setPermissions(io, .executable_file);
        try Io.Dir.cwd().rename(part, Io.Dir.cwd(), driver, io);
    }
    const browsers = try std.fs.path.join(a, &.{ dir, "ms-playwright" });
    const shell = try std.fs.path.join(a, &.{ browsers, shell_revision_dir });
    const complete = try std.fs.path.join(a, &.{ shell, "INSTALLATION_COMPLETE" });
    if (!exists(io, complete)) {
        try say(io, "boink test: the browser {s} into {s}\n", .{ pins.shell.url, shell });
        Io.Dir.cwd().deleteTree(io, shell) catch {};
        const file = try std.fs.path.join(a, &.{ dir, "shell.zip" });
        if (try fetchPinned(a, io, pins.shell, file)) |why| return why;
        const part = try std.mem.concat(a, u8, &.{ shell, ".part" });
        if (try unpack(a, io, file, part, .zip)) |why| return why;
        // The marks of Playwright's own installer: the browser is whole and its system
        // libraries were checked (Playwright checks them again when it starts the browser).
        for ([_][]const u8{ "DEPENDENCIES_VALIDATED", "INSTALLATION_COMPLETE" }) |mark|
            try Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ part, mark }), .data = "" });
        try Io.Dir.cwd().rename(part, Io.Dir.cwd(), shell, io);
    }
    return null;
}

/// The time limit of a small download (urls.txt, SHA256SUMS).
const fetch_seconds = 60;
/// The time limit of a large one (a browser of about 120 MB).
const archive_seconds = 1800;

/// Download `pin` into `path` and check its SHA-256. Null when it matches, else why not (the
/// file is removed then).
fn fetchPinned(a: std.mem.Allocator, io: Io, pin: Pin, path: []const u8) !?[]const u8 {
    if (std.fs.path.dirname(path)) |d| try Io.Dir.cwd().createDirPath(io, d);
    if (try download(a, io, pin.url, path, archive_seconds)) |why| return why;
    const sum = try runner.sha256Hex(a, io, path) orelse return try std.fmt.allocPrint(a, "cannot read {s}", .{path});
    if (std.mem.eql(u8, sum, pin.sha256)) return null;
    Io.Dir.cwd().deleteFile(io, path) catch {};
    return try std.fmt.allocPrint(a, "{s} has the SHA-256 {s}, not the pinned {s}: not used", .{ pin.url, sum, pin.sha256 });
}

const curl = if (builtin.os.tag == .windows) "curl.exe" else "curl";

/// GET `url` into the file `path` with curl: redirects followed, HTTPS only (http too for the
/// local server of a release check, 127.0.0.1). Null when it worked, else why not.
fn download(a: std.mem.Allocator, io: Io, url: []const u8, path: []const u8, seconds: i64) !?[]const u8 {
    const local = std.mem.startsWith(u8, url, "http://127.0.0.1:") or std.mem.startsWith(u8, url, "http://127.0.0.1/");
    const proto = if (local) "=http,https" else "=https";
    const res = std.process.run(a, io, .{
        .argv = &.{ curl, "-fsSL", "--proto", proto, "--proto-redir", proto, "-o", path, url },
        .timeout = .{ .duration = .{ .raw = .fromSeconds(seconds), .clock = .awake } },
    }) catch |e| return try std.fmt.allocPrint(a, "cannot run {s} to download {s} ({s}); on Linux, install the curl package", .{ curl, url, @errorName(e) });
    if (res.term == .exited and res.term.exited == 0 and exists(io, path)) return null;
    Io.Dir.cwd().deleteFile(io, path) catch {};
    return try std.fmt.allocPrint(a, "cannot download {s}: {s}", .{ url, std.mem.trim(u8, res.stderr, " \r\n") });
}

/// Unpack the archive `file` into the directory `into` (made; files there stay). Null when
/// it worked, else why not. The archive file is removed.
fn unpack(a: std.mem.Allocator, io: Io, file: []const u8, into: []const u8, kind: enum { tar, zip }) !?[]const u8 {
    defer Io.Dir.cwd().deleteFile(io, file) catch {};
    try Io.Dir.cwd().createDirPath(io, into);
    const argv: []const []const u8 = switch (kind) {
        .tar => &.{ "tar", "-xzf", file, "-C", into },
        .zip => &.{ "unzip", "-q", "-o", file, "-d", into },
    };
    const res = std.process.run(a, io, .{ .argv = argv, .timeout = .{ .duration = .{ .raw = .fromSeconds(600), .clock = .awake } } }) catch |e|
        return try std.fmt.allocPrint(a, "cannot run {s} to unpack {s} ({s}); on Linux, install the {s} package", .{ argv[0], file, @errorName(e), argv[0] });
    if (res.term == .exited and res.term.exited == 0) return null;
    return try std.fmt.allocPrint(a, "{s} did not unpack {s}: {s}", .{ argv[0], file, std.mem.trim(u8, res.stderr, " \r\n") });
}

/// A line on standard output, written at once (a download takes time).
fn say(io: Io, comptime fmt: []const u8, args: anytype) !void {
    var buf: [4096]u8 = undefined;
    var w = Io.File.stdout().writerStreaming(io, &buf);
    try w.interface.print(fmt, args);
    try w.interface.flush();
}

fn exists(io: Io, path: []const u8) bool {
    _ = Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return true;
}

test "specrelease releaseDir, rowUrl and sumOf" {
    try std.testing.expectEqualStrings("https://h/r/download/0.0.10/", releaseDir("https://h/r/download/0.0.10/roc-boink-web-Ab3.tar.zst"));
    try std.testing.expectEqualStrings("http://127.0.0.1:8900/", releaseDir("http://127.0.0.1:8900/roc-boink-web-Ab3.tar.zst?x=/y"));
    const urls = "roc-boink-core https://h/roc-boink-core-C.tar.zst\nroc-boink-spec-platform https://h/roc-boink-spec-platform-S.tar.zst\n";
    try std.testing.expectEqualStrings("https://h/roc-boink-spec-platform-S.tar.zst", rowUrl(urls, spec_platform_name).?);
    try std.testing.expect(rowUrl(urls, "roc-boink-spec") == null);
    const sums = "aa  other.tar.gz\n" ++ "0000000000000000000000000000000000000000000000000000000000000000" ++ "  boink-spec-web-x86_64-linux.tar.gz\n" ++ "1111111111111111111111111111111111111111111111111111111111111111" ++ " " ++ "*b.tar.gz\n";
    try std.testing.expectEqualStrings("0000000000000000000000000000000000000000000000000000000000000000", sumOf(sums, "boink-spec-web-x86_64-linux.tar.gz").?);
    try std.testing.expectEqualStrings("1111111111111111111111111111111111111111111111111111111111111111", sumOf(sums, "b.tar.gz").?);
    try std.testing.expect(sumOf(sums, "other.tar.gz") == null);
}

test "specrelease browser_pins: each system of a spec archive has full pins" {
    for ([_][]const u8{ "x86_64-linux", "aarch64-macos" }) |sys| {
        const p = pinsOf(sys).?;
        for ([_]Pin{ p.node, p.shell }) |pin| {
            try std.testing.expect(std.mem.startsWith(u8, pin.url, "https://"));
            try std.testing.expectEqual(@as(usize, 64), pin.sha256.len);
        }
        try std.testing.expect(std.mem.indexOf(u8, p.node.url, p.node_dir) != null);
        try std.testing.expect(std.mem.endsWith(u8, p.shell.url[0 .. p.shell.url.len - ".zip".len], p.shell_dir));
    }
    try std.testing.expectEqual(@as(usize, 64), playwright_core.sha256.len);
    try std.testing.expect(pinsOf("x86_64-windows") == null);
    try std.testing.expectEqualStrings("x86_64-linux", systemName(.linux, .x86_64).?);
    try std.testing.expect(systemName(.linux, .aarch64) == null);
}

test "specrelease spec_hosts: the archive and the link input of each host" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("boink-spec-dvui-x86_64-linux.tar.gz", try archiveFile(a, "dvui", "x86_64-linux"));
    try std.testing.expectEqualStrings("boink-spec-web-aarch64-macos.tar.gz", try archiveFile(a, "web", "aarch64-macos"));
    try std.testing.expectEqualStrings("host.o", specHost("dvui").?.link.?);
    try std.testing.expectEqualStrings("libhost.a", specHost("macos").?.link.?);
    try std.testing.expectEqualStrings("libhost.a", specHost("android").?.link.?);
    try std.testing.expect(specHost("blitz").?.link == null);
    try std.testing.expect(specHost("web") == null);
    try std.testing.expect(specHost("ios") == null);
}
