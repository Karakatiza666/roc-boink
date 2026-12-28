//! The stage of a web app's build: the check platform for `boink check` and `boink build
//! --check`, and for `boink dev` the dev platform (a template app, level 2) or the check
//! platform (docs/BUILD_FLAVORS.md 2.1). `boink build --export` builds on the export platform
//! (export.roc, `export/` in the bundle), the native program that renders the pages. An app names one platform; boink replaces it with
//! the stage's platform through `roc --replace-dep OLD NEW`, so the user never edits a URL.
//!
//! - The app names a URL (the release bundle `roc-boink-web`, whose root is the release
//!   platform): the stage is the directory `check/` or `dev/` of the downloaded bundle, in
//!   roc's package cache `<cacheDir>/<hash>/` (`cacheDir`), where the
//!   hash is the bundle's file name without `.tar.zst` and without the name before its last
//!   `-`. When that directory is missing, `roc deps` downloads the bundle first. OLD is the
//!   URL as the app writes it: roc fails with "unused dependency replacement" for any other.
//!   A bundle without the stage's directory (another platform) gets no replacement.
//! - The app names a path to a web flavor file of this repository (flavor.zig
//!   `appPlatform`): the stage is the sibling flavor file, main.roc or dev.roc.
//! - Any other platform: no replacement.
//!
//! `boink build --headless` (`headless`): the headless platform of a DVUI app, the directory
//! `headless/` of the bundle `roc-boink-dvui-platform` (a whole platform: the headless host,
//! no window, no SDL), or for a path platform `headless/main.roc` beside it. Any other
//! platform, or none there: an error, so a tool is never built with the window host unawares.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const flavor = @import("flavor.zig");

pub const Stage = enum { check, dev, @"export" };

/// The replacement of a stage: `--replace-dep old new`.
pub const Dep = struct { old: []const u8, new: []const u8 };

pub const Pick = union(enum) {
    /// The platform has no stages.
    none,
    /// The app's own platform is the stage's.
    own,
    dep: Dep,
    /// Why boink cannot give the stage (a download failed, a flavor file is missing).
    fail: []const u8,
};

/// The text between the quotes of the app header's `platform "..."`.
pub fn platformString(src: []const u8) ?[]const u8 {
    const key = "platform \"";
    const at = std.mem.indexOf(u8, src, key) orelse return null;
    const start = at + key.len;
    const end = std.mem.indexOfScalarPos(u8, src, start, '"') orelse return null;
    return src[start..end];
}

pub fn isUrl(s: []const u8) bool {
    return std.mem.startsWith(u8, s, "https://") or std.mem.startsWith(u8, s, "http://");
}

/// The content hash of a bundle URL: its file name without `.tar.zst` and without the name
/// before the last `-` (`roc-boink-web-HASH.tar.zst` and `HASH.tar.zst` both give HASH).
pub fn urlHash(url: []const u8) ?[]const u8 {
    const file = url[(std.mem.lastIndexOfScalar(u8, url, '/') orelse return null) + 1 ..];
    if (!std.mem.endsWith(u8, file, ".tar.zst")) return null;
    const stem = file[0 .. file.len - ".tar.zst".len];
    const hash = stem[(if (std.mem.lastIndexOfScalar(u8, stem, '-')) |d| d + 1 else 0)..];
    return if (hash.len == 0) null else hash;
}

/// roc's package cache directory of `hash`: `<root>/roc/packages/<hash>`. The root is the one
/// of roc's `packagesCacheDir` (nightly 12-16, src/compile/compile_build.zig): the first set
/// and not empty of XDG_CACHE_HOME, on Windows LOCALAPPDATA, then HOME/.cache. macOS has
/// no own place for packages. Null when none is set (`no_cache_dir` says why).
pub fn cacheDir(a: std.mem.Allocator, env: *const std.process.Environ.Map, hash: []const u8) !?[]const u8 {
    return cacheDirOn(builtin.os.tag, a, env, hash);
}

/// The text for a null `cacheDir`.
pub const no_cache_dir = if (builtin.os.tag == .windows)
    "none of XDG_CACHE_HOME, LOCALAPPDATA and HOME is set: roc's package cache is unknown"
else
    "neither XDG_CACHE_HOME nor HOME is set: roc's package cache is unknown";

fn cacheDirOn(os: std.Target.Os.Tag, a: std.mem.Allocator, env: *const std.process.Environ.Map, hash: []const u8) !?[]const u8 {
    const set = struct {
        fn get(e: *const std.process.Environ.Map, key: []const u8) ?[]const u8 {
            const v = e.get(key) orelse return null;
            return if (v.len == 0) null else v;
        }
    }.get;
    if (set(env, "XDG_CACHE_HOME")) |x| return try std.fs.path.join(a, &.{ x, "roc", "packages", hash });
    if (os == .windows) if (set(env, "LOCALAPPDATA")) |l| return try std.fs.path.join(a, &.{ l, "roc", "packages", hash });
    const home = set(env, "HOME") orelse return null;
    return try std.fs.path.join(a, &.{ home, ".cache", "roc", "packages", hash });
}

/// The platform of a release bundle URL, `.../roc-boink-<name>-<hash>.tar.zst`: the name is
/// the file name less `roc-boink-`, `.tar.zst` and the hash (the text after the last `-`, never
/// empty). `web`, `blitz`, `macos`, `dvui-platform`, `android` (A8) and `ios` are the platforms an app names; any
/// other name (a package: core, html, html-widgets, appkit, dvui, plugin-api; the plugin
/// platform; the 0.0.1 web bundles), a URL without a hash, or no URL: null.
pub const UrlPlatform = enum { web, blitz, macos, dvui, android, ios };

pub fn urlPlatform(spec: []const u8) ?UrlPlatform {
    if (!isUrl(spec)) return null;
    const rest = spec[std.mem.indexOf(u8, spec, "://").? + 3 ..];
    const end = std.mem.indexOfAny(u8, rest, "?#") orelse rest.len;
    const file = std.fs.path.basenamePosix(rest[0..end]);
    const prefix = "roc-boink-";
    if (!std.mem.startsWith(u8, file, prefix) or !std.mem.endsWith(u8, file, ".tar.zst")) return null;
    const stem = file[prefix.len .. file.len - ".tar.zst".len];
    const dash = std.mem.lastIndexOfScalar(u8, stem, '-') orelse return null;
    if (dash == 0 or dash + 1 == stem.len) return null;
    const name = stem[0..dash];
    if (std.mem.eql(u8, name, "dvui-platform")) return .dvui;
    if (std.mem.eql(u8, name, "dvui")) return null;
    return std.meta.stringToEnum(UrlPlatform, name);
}

/// The app (its text `src`) names the web platform by its release URL (`roc-boink-web`, whose
/// stages are `check/` and `dev/`, `pick`).
pub fn urlWeb(src: []const u8) bool {
    return urlPlatform(platformString(src) orelse return false) == .web;
}

fn exists(io: Io, path: []const u8) bool {
    _ = Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return true;
}

/// The replacement that builds `app` (its text `src`) on the platform of `stage`. `roc`
/// downloads a URL platform that is not in the cache yet (`roc deps` of a header with that
/// platform only, written into `<app dir>/.boink/`).
pub fn pick(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, roc: []const u8, app: []const u8, src: []const u8, stage: Stage) !Pick {
    const spec = platformString(src) orelse return .none;
    const app_dir = std.fs.path.dirname(app) orelse ".";
    if (!isUrl(spec)) {
        const row = flavor.appPlatform(src) orelse return .none;
        if (row.platform != .web) return .none;
        const want = flavor.pick(.web, .{ .dev = stage == .dev, .@"export" = stage == .@"export" }).?;
        if (std.mem.eql(u8, row.file, want)) return .own;
        const cwd = try std.process.currentPathAlloc(io, a);
        const old = try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir, spec });
        const new = try std.fs.path.join(a, &.{ std.fs.path.dirname(old).?, want });
        if (!exists(io, new)) return .{ .fail = try std.fmt.allocPrint(a, "no {s} (run zig build: it makes the platform flavors)", .{new}) };
        return .{ .dep = .{ .old = old, .new = new } };
    }
    const dir = switch (try cached(a, io, env, roc, app_dir, spec)) {
        .none => return .none,
        .fail => |why| return .{ .fail = why },
        .dir => |d| d,
    };
    const new = try std.fs.path.join(a, &.{ dir, @tagName(stage), "main.roc" });
    if (!exists(io, new)) return .none;
    return .{ .dep = .{ .old = spec, .new = new } };
}

const Cached = union(enum) {
    /// The URL has no content hash.
    none,
    fail: []const u8,
    /// The bundle's directory in roc's cache, with its main.roc.
    dir: []const u8,
};

/// The directory of the URL platform `spec` in roc's package cache. `roc` downloads it when it
/// is not there yet (`roc deps` of a header with that platform only, written into
/// `<app_dir>/.boink/`).
fn cached(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, roc: []const u8, app_dir: []const u8, spec: []const u8) !Cached {
    const hash = urlHash(spec) orelse return .none;
    const dir = try cacheDir(a, env, hash) orelse return .{ .fail = no_cache_dir };
    if (!exists(io, try std.fs.path.join(a, &.{ dir, "main.roc" }))) {
        // The download: a header that names the platform only, so the app's own modules
        // (a template's, not made yet) play no part.
        const top = try std.fs.path.join(a, &.{ app_dir, ".boink" });
        try Io.Dir.cwd().createDirPath(io, top);
        const deps = try std.fs.path.join(a, &.{ top, "platform-deps.roc" });
        try Io.Dir.cwd().writeFile(io, .{ .sub_path = deps, .data = try std.fmt.allocPrint(a, "app [] {{\n\tpf: platform \"{s}\",\n}}\n", .{spec}) });
        const res = std.process.run(a, io, .{ .argv = &.{ roc, "deps", deps } }) catch |e|
            return .{ .fail = try std.fmt.allocPrint(a, "cannot run {s} deps: {s}", .{ roc, @errorName(e) }) };
        Io.Dir.cwd().deleteFile(io, deps) catch {};
        if (!exists(io, try std.fs.path.join(a, &.{ dir, "main.roc" })))
            return .{ .fail = try std.fmt.allocPrint(a, "roc deps did not download {s} into {s}:\n{s}{s}", .{ spec, dir, res.stdout, res.stderr }) };
    }
    return .{ .dir = dir };
}

/// The replacement that builds the DVUI app `app` (its text `src`) on the headless platform
/// (`boink build --headless`): for the URL `roc-boink-dvui-platform` (`urlPlatform`), the
/// bundle's `headless/main.roc` in roc's cache (downloaded first when missing); for a path
/// platform `P/main.roc`, `P/headless/main.roc` when it is there. Else `.fail` with the reason.
pub fn headless(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, roc: []const u8, app: []const u8, src: []const u8) !Pick {
    const spec = platformString(src) orelse return .{ .fail = "the app names no platform" };
    const app_dir = std.fs.path.dirname(app) orelse ".";
    if (!isUrl(spec)) {
        const cwd = try std.process.currentPathAlloc(io, a);
        const old = try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir, spec });
        const new = try std.fs.path.join(a, &.{ std.fs.path.dirname(old).?, "headless", "main.roc" });
        if (!exists(io, new)) return .{ .fail = try std.fmt.allocPrint(a, "{s} has no headless platform beside it ({s}); the DVUI release bundle roc-boink-dvui-platform has one", .{ spec, new }) };
        return .{ .dep = .{ .old = old, .new = new } };
    }
    if (urlPlatform(spec) != .dvui) return .{ .fail = try std.fmt.allocPrint(a, "only the DVUI platform (roc-boink-dvui-platform) has a headless platform, not {s}", .{spec}) };
    const dir = switch (try cached(a, io, env, roc, app_dir, spec)) {
        .none => return .{ .fail = try std.fmt.allocPrint(a, "{s} has no content hash", .{spec}) },
        .fail => |why| return .{ .fail = why },
        .dir => |d| d,
    };
    const new = try std.fs.path.join(a, &.{ dir, "headless", "main.roc" });
    if (!exists(io, new)) return .{ .fail = try std.fmt.allocPrint(a, "the bundle {s} has no headless/main.roc", .{spec}) };
    return .{ .dep = .{ .old = spec, .new = new } };
}

/// The `--replace-dep` words of a `boink dev` build of `app`: each dependency
/// `.../devmode/main.roc` that has an `on/main.roc` beside it is built from that one
/// (packages/devmode). `replaced` are the `--replace-dep` words that the build has already.
/// Empty when `roc deps` fails: the build reports why.
pub fn devMode(a: std.mem.Allocator, io: Io, roc: []const u8, app: []const u8, replaced: []const []const u8) ![]const []const u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(a, &.{ roc, "deps" });
    try argv.appendSlice(a, replaced);
    try argv.append(a, app);
    const res = std.process.run(a, io, .{ .argv = argv.items }) catch return &.{};
    var words: std.ArrayList([]const u8) = .empty;
    for (try devModeRoots(a, res.stdout)) |old| {
        const new = try std.fs.path.join(a, &.{ std.fs.path.dirname(old).?, "on", "main.roc" });
        if (exists(io, new)) try words.appendSlice(a, &.{ "--replace-dep", old, new });
    }
    return words.items;
}

/// Each path `.../devmode/main.roc` in the tree that `roc deps` prints, once. A line has the
/// declared source, then the file in parentheses.
fn devModeRoots(a: std.mem.Allocator, tree: []const u8) ![]const []const u8 {
    const end = "devmode" ++ std.fs.path.sep_str ++ "main.roc)";
    var roots: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, tree, '\n');
    next: while (lines.next()) |line| {
        const at = std.mem.lastIndexOf(u8, line, end) orelse continue;
        const open = std.mem.lastIndexOfScalar(u8, line[0..at], '(') orelse continue;
        const path = line[open + 1 .. at + end.len - 1];
        if (!std.fs.path.isSep(line[at - 1])) continue;
        for (roots.items) |r| if (std.mem.eql(u8, r, path)) continue :next;
        try roots.append(a, path);
    }
    return roots.items;
}

test "devModeRoots: the files of the devmode packages, each once" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const s = std.fs.path.sep_str;
    const file = "/r/p" ++ s ++ "devmode" ++ s ++ "main.roc";
    const tree = "app.roc (/r/app.roc) [app]\n" ++
        "|   |-- ../devmode/main.roc (" ++ file ++ ")\n" ++
        "|   |-- ../../devmode/main.roc (" ++ file ++ ") [shared]\n" ++
        "|   |-- ../x/main.roc (/r" ++ s ++ "mydevmode" ++ s ++ "main.roc)\n" ++
        "|   `-- https://h/devmode/main.roc\n";
    const roots = try devModeRoots(arena.allocator(), tree);
    try std.testing.expectEqual(1, roots.len);
    try std.testing.expectEqualStrings(file, roots[0]);
}

test "urlHash: the name before the last dash and the extension go" {
    try std.testing.expectEqualStrings("Ab3", urlHash("https://h/r/download/0.0.2/roc-boink-web-Ab3.tar.zst").?);
    try std.testing.expectEqualStrings("EBNZj", urlHash("https://h/r/download/0.0.7/EBNZj.tar.zst").?);
    try std.testing.expect(urlHash("https://h/r/main.roc") == null);
    try std.testing.expect(urlHash("https://h/r/x-.tar.zst") == null);
}

test "cacheDir: XDG_CACHE_HOME, on Windows LOCALAPPDATA, else HOME/.cache" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sep = std.fs.path.sep_str;
    var env: std.process.Environ.Map = .init(a);
    try std.testing.expect(try cacheDirOn(.linux, a, &env, "X") == null);
    try env.put("HOME", "/h");
    try env.put("LOCALAPPDATA", "C:\\L");
    try std.testing.expectEqualStrings("/h" ++ sep ++ ".cache" ++ sep ++ "roc" ++ sep ++ "packages" ++ sep ++ "X", (try cacheDirOn(.linux, a, &env, "X")).?);
    try std.testing.expectEqualStrings("/h" ++ sep ++ ".cache" ++ sep ++ "roc" ++ sep ++ "packages" ++ sep ++ "X", (try cacheDirOn(.macos, a, &env, "X")).?);
    try std.testing.expectEqualStrings("C:\\L" ++ sep ++ "roc" ++ sep ++ "packages" ++ sep ++ "X", (try cacheDirOn(.windows, a, &env, "X")).?);
    try env.put("LOCALAPPDATA", "");
    try std.testing.expectEqualStrings("/h" ++ sep ++ ".cache" ++ sep ++ "roc" ++ sep ++ "packages" ++ sep ++ "X", (try cacheDirOn(.windows, a, &env, "X")).?);
    try env.put("XDG_CACHE_HOME", "");
    try std.testing.expectEqualStrings("/h" ++ sep ++ ".cache" ++ sep ++ "roc" ++ sep ++ "packages" ++ sep ++ "X", (try cacheDirOn(.linux, a, &env, "X")).?);
    try env.put("XDG_CACHE_HOME", "/c");
    try std.testing.expectEqualStrings("/c" ++ sep ++ "roc" ++ sep ++ "packages" ++ sep ++ "X", (try cacheDirOn(.windows, a, &env, "X")).?);
}

test "urlPlatform: the bundle name of a release URL" {
    const b = "https://github.com/o/r/releases/download/0.0.2/";
    try std.testing.expect(urlPlatform(b ++ "roc-boink-web-Ab3.tar.zst") == .web);
    try std.testing.expect(urlPlatform(b ++ "roc-boink-blitz-Ab3.tar.zst") == .blitz);
    try std.testing.expect(urlPlatform(b ++ "roc-boink-macos-Ab3.tar.zst") == .macos);
    try std.testing.expect(urlPlatform(b ++ "roc-boink-dvui-platform-Ab3.tar.zst") == .dvui);
    try std.testing.expect(urlPlatform(b ++ "roc-boink-android-Ab3.tar.zst") == .android);
    try std.testing.expect(urlPlatform(b ++ "roc-boink-ios-Ab3.tar.zst") == .ios);
    try std.testing.expect(urlPlatform("http://127.0.0.1:8000/roc-boink-blitz-Ab3.tar.zst?x=1") == .blitz);
    inline for ([_][]const u8{
        "roc-boink-dvui-Ab3.tar.zst",      "roc-boink-core-Ab3.tar.zst",          "roc-boink-html-widgets-Ab3.tar.zst",
        "roc-boink-appkit-Ab3.tar.zst",    "roc-boink-plugin-Ab3.tar.zst",        "roc-boink-plugin-api-Ab3.tar.zst",
        "roc-boink-web-check-Ab3.tar.zst", "roc-boink-web-templates-Ab3.tar.zst", "roc-boink-blitz.tar.zst",
        "roc-boink-blitz-.tar.zst",        "Ab3.tar.zst",                         "boink-0.0.2-x64glibc.tar.gz",
        "roc-boink-blitz-Ab3.tar.gz",      "roc-boink--Ab3.tar.zst",
    }) |f| try std.testing.expect(urlPlatform(b ++ f) == null);
    try std.testing.expect(urlPlatform("../platforms/blitz/roc-boink-blitz-Ab3.tar.zst") == null);
    try std.testing.expect(urlWeb("app [Model, main] {\n\tpf: platform \"" ++ b ++ "roc-boink-web-H.tar.zst\",\n}\n"));
    try std.testing.expect(!urlWeb("app [Model, main] {\n\tpf: platform \"" ++ b ++ "H.tar.zst\",\n}\n"));
}

test "platformString and isUrl" {
    const s = platformString("app [Model, main] {\n\tpf: platform \"https://x/roc-boink-web-H.tar.zst\",\n}\n").?;
    try std.testing.expect(isUrl(s));
    try std.testing.expect(!isUrl(platformString("app [Model] { pf: platform \"../platforms/web/main.roc\" }").?));
}
