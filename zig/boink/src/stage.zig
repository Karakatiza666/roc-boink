//! The stage of a web app's build: the check platform for `boink check` and `boink build
//! --check`, and for `boink dev` the dev platform (a template app, level 2) or the check
//! platform (docs/BUILD_FLAVORS.md 2.1). An app names one platform; boink replaces it with
//! the stage's platform through `roc --replace-dep OLD NEW`, so the user never edits a URL.
//!
//! - The app names a URL (the release bundle `roc-boink-web`, whose root is the release
//!   platform): the stage is the directory `check/` or `dev/` of the downloaded bundle, in
//!   roc's package cache `${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages/<hash>/`, where the
//!   hash is the bundle's file name without `.tar.zst` and without the name before its last
//!   `-`. When that directory is missing, `roc deps` downloads the bundle first. OLD is the
//!   URL as the app writes it: roc fails with "unused dependency replacement" for any other.
//!   A bundle without the stage's directory (another platform) gets no replacement.
//! - The app names a path to a web flavor file of this repository (flavor.zig
//!   `appPlatform`): the stage is the sibling flavor file, main.roc or dev.roc.
//! - Any other platform: no replacement.

const std = @import("std");
const Io = std.Io;
const flavor = @import("flavor.zig");

pub const Stage = enum { check, dev };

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

/// roc's package cache directory of `hash`: `${XDG_CACHE_HOME:-$HOME/.cache}/roc/packages/<hash>`.
pub fn cacheDir(a: std.mem.Allocator, env: *const std.process.Environ.Map, hash: []const u8) !?[]const u8 {
    if (env.get("XDG_CACHE_HOME")) |x| if (x.len > 0) return try std.fs.path.join(a, &.{ x, "roc", "packages", hash });
    const home = env.get("HOME") orelse return null;
    return try std.fs.path.join(a, &.{ home, ".cache", "roc", "packages", hash });
}

/// The app (its text `src`) names a URL web platform with stages: the bundle in roc's cache
/// has `check/main.roc` (`roc-boink-web`). False before the bundle is downloaded.
pub fn urlWeb(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, src: []const u8) !bool {
    const spec = platformString(src) orelse return false;
    if (!isUrl(spec)) return false;
    const dir = try cacheDir(a, env, urlHash(spec) orelse return false) orelse return false;
    return exists(io, try std.fs.path.join(a, &.{ dir, "check", "main.roc" }));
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
        const want = flavor.pick(.web, .{ .dev = stage == .dev }).?;
        if (std.mem.eql(u8, row.file, want)) return .own;
        const cwd = try std.process.currentPathAlloc(io, a);
        const old = try std.fs.path.resolveAlloc(a, &.{ cwd, app_dir, spec });
        const new = try std.fs.path.join(a, &.{ std.fs.path.dirname(old).?, want });
        if (!exists(io, new)) return .{ .fail = try std.fmt.allocPrint(a, "no {s} (run zig build: it makes the platform flavors)", .{new}) };
        return .{ .dep = .{ .old = old, .new = new } };
    }
    const hash = urlHash(spec) orelse return .none;
    const dir = try cacheDir(a, env, hash) orelse return .{ .fail = "neither XDG_CACHE_HOME nor HOME is set: roc's package cache is unknown" };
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
    const new = try std.fs.path.join(a, &.{ dir, @tagName(stage), "main.roc" });
    if (!exists(io, new)) return .none;
    return .{ .dep = .{ .old = spec, .new = new } };
}

test "urlHash: the name before the last dash and the extension go" {
    try std.testing.expectEqualStrings("Ab3", urlHash("https://h/r/download/0.0.2/roc-boink-web-Ab3.tar.zst").?);
    try std.testing.expectEqualStrings("EBNZj", urlHash("https://h/r/download/0.0.7/EBNZj.tar.zst").?);
    try std.testing.expect(urlHash("https://h/r/main.roc") == null);
    try std.testing.expect(urlHash("https://h/r/x-.tar.zst") == null);
}

test "cacheDir: XDG_CACHE_HOME, else HOME/.cache" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var env: std.process.Environ.Map = .init(a);
    try env.put("HOME", "/h");
    try std.testing.expectEqualStrings("/h/.cache/roc/packages/X", (try cacheDir(a, &env, "X")).?);
    try env.put("XDG_CACHE_HOME", "");
    try std.testing.expectEqualStrings("/h/.cache/roc/packages/X", (try cacheDir(a, &env, "X")).?);
    try env.put("XDG_CACHE_HOME", "/c");
    try std.testing.expectEqualStrings("/c/roc/packages/X", (try cacheDir(a, &env, "X")).?);
}

test "platformString and isUrl" {
    const s = platformString("app [Model, main] {\n\tpf: platform \"https://x/roc-boink-web-H.tar.zst\",\n}\n").?;
    try std.testing.expect(isUrl(s));
    try std.testing.expect(!isUrl(platformString("app [Model] { pf: platform \"../platforms/web/main.roc\" }").?));
}
