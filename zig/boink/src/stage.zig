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
const headerRecord = @import("main.zig").headerRecord;
const flavor = @import("flavor.zig");
const runner = @import("runner.zig");
const sortm = @import("sort.zig");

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

/// The folder of the programs that boink downloads (sound_tool.zig), below the same root. Null as `cacheDir`.
pub fn toolsDir(a: std.mem.Allocator, env: *const std.process.Environ.Map) !?[]const u8 {
    return try std.fs.path.join(a, &.{ try cacheRoot(builtin.os.tag, a, env) orelse return null, "boink", "tools" });
}

/// The text for a null `cacheDir`.
pub const no_cache_dir = if (builtin.os.tag == .windows)
    "none of XDG_CACHE_HOME, LOCALAPPDATA and HOME is set: roc's package cache is unknown"
else
    "neither XDG_CACHE_HOME nor HOME is set: roc's package cache is unknown";

fn cacheDirOn(os: std.Target.Os.Tag, a: std.mem.Allocator, env: *const std.process.Environ.Map, hash: []const u8) !?[]const u8 {
    return try std.fs.path.join(a, &.{ try cacheRoot(os, a, env) orelse return null, "roc", "packages", hash });
}

fn cacheRoot(os: std.Target.Os.Tag, a: std.mem.Allocator, env: *const std.process.Environ.Map) !?[]const u8 {
    const set = struct {
        fn get(e: *const std.process.Environ.Map, key: []const u8) ?[]const u8 {
            const v = e.get(key) orelse return null;
            return if (v.len == 0) null else v;
        }
    }.get;
    if (set(env, "XDG_CACHE_HOME")) |x| return x;
    if (os == .windows) if (set(env, "LOCALAPPDATA")) |l| return l;
    const home = set(env, "HOME") orelse return null;
    return try std.fs.path.join(a, &.{ home, ".cache" });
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

/// A package of an app, or the app itself.
const Package = struct {
    /// How roc knows it: its path or its URL.
    name: []const u8,
    file: []const u8,
    /// The first file whose header names it.
    named_by: []const u8,
};

const Reach = struct {
    /// Downloads the URL packages that are not in roc's cache. Null: they are left out.
    roc: ?[]const u8,
    /// Also the packages that a platform names.
    of_platforms: bool,
};

/// The app, and each package that it reaches through the headers. `replaced` are the
/// `--replace-dep` words of the build.
fn reachable(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app: []const u8, replaced: []const []const u8, reach: Reach) ![]const Package {
    const cwd = try std.process.currentPathAlloc(io, a);
    const app_file = try std.fs.path.resolveAlloc(a, &.{ cwd, app });
    var packages: std.ArrayList(Package) = .empty;
    try packages.append(a, .{ .name = app_file, .file = app_file, .named_by = app_file });
    var i: usize = 0;
    while (i < packages.items.len) : (i += 1) {
        const package = packages.items[i];
        const dir = std.fs.path.dirname(package.file) orelse continue;
        const src = Io.Dir.cwd().readFileAlloc(io, package.file, a, .limited(64 << 20)) catch continue;
        const deps = try packageDeps(a, if (reach.of_platforms) platformPackages(src) orelse src else src);
        if (reach.roc) |roc| try download(a, io, env, roc, std.fs.path.dirname(app_file).?, deps);
        next: for (deps) |declared| {
            var dep: Package = undefined;
            if (isUrl(declared)) {
                const cache = try cacheDir(a, env, urlHash(declared) orelse continue) orelse continue;
                dep = .{ .name = declared, .file = try std.fs.path.join(a, &.{ cache, "main.roc" }), .named_by = package.file };
            } else {
                var file = try std.fs.path.resolveAlloc(a, &.{ dir, declared });
                var k: usize = 0;
                while (k + 2 < replaced.len) : (k += 3) {
                    if (std.mem.eql(u8, file, try std.fs.path.resolveAlloc(a, &.{ cwd, replaced[k + 1] })))
                        file = try std.fs.path.resolveAlloc(a, &.{ cwd, replaced[k + 2] });
                }
                dep = .{ .name = file, .file = file, .named_by = package.file };
            }
            for (packages.items) |known| if (std.mem.eql(u8, known.file, dep.file)) continue :next;
            try packages.append(a, dep);
        }
    }
    return packages.items;
}

/// The `--replace-dep` words of `boink dev` for the packages that do work only there: each
/// `devmode` is built from the `on/main.roc` in its folder (packages/devmode). It is the path
/// `.../devmode/main.roc`, or the URL of the bundle `roc-boink-devmode`. `replaced` are the
/// `--replace-dep` words that the build has already. It reads the headers of the app and of its
/// packages. roc runs only to download a URL package that is not in its cache.
pub fn devMode(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, roc: []const u8, app: []const u8, replaced: []const []const u8) ![]const []const u8 {
    var words: std.ArrayList([]const u8) = .empty;
    for (try reachable(a, io, env, app, replaced, .{ .roc = roc, .of_platforms = false })) |package| {
        if (!isDevMode(package.name)) continue;
        const new = try std.fs.path.join(a, &.{ std.fs.path.dirname(package.file) orelse continue, "on", "main.roc" });
        if (exists(io, new)) try words.appendSlice(a, &.{ "--replace-dep", package.name, new });
    }
    return words.items;
}

/// The Roc files on this disk that a build of `app` reads: the modules that the app imports, and those of
/// its local packages. Not the packages that a URL names: their author builds them.
pub fn localFiles(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app: []const u8, replaced: []const []const u8) ![]const []const u8 {
    var files: std.ArrayList([]const u8) = .empty;
    for (try reachable(a, io, env, app, replaced, .{ .roc = null, .of_platforms = true }), 0..) |package, at| {
        if (isUrl(package.name)) continue;
        const dir = std.fs.path.dirname(package.file) orelse continue;
        const first = files.items.len;
        try files.append(a, package.file);
        const header = Io.Dir.cwd().readFileAlloc(io, package.file, a, .limited(64 << 20)) catch continue;
        for (if (at > 0) try exposedModules(a, try platformExposes(a, header) orelse header) else &.{}) |name| {
            if (try moduleFile(a, io, dir, name)) |file| try files.append(a, file);
        }
        var i = first;
        while (i < files.items.len) : (i += 1) {
            const src = Io.Dir.cwd().readFileAlloc(io, files.items[i], a, .limited(16 << 20)) catch continue;
            var lines = std.mem.splitScalar(u8, src, '\n');
            while (lines.next()) |line| {
                const word = "import ";
                if (!std.mem.startsWith(u8, line, word)) continue;
                const end = std.mem.indexOfAnyPos(u8, line, word.len, " \t\r") orelse line.len;
                if (try moduleFile(a, io, dir, line[word.len..end])) |file| {
                    if (!contains(files.items, file)) try files.append(a, file);
                }
            }
        }
    }
    return files.items;
}

/// The file of the module `A.B` of a package, or null for a module of another package. `A.B` can also be
/// the type `B` in `A.roc`.
fn moduleFile(a: std.mem.Allocator, io: Io, dir: []const u8, name: []const u8) !?[]const u8 {
    if (name.len == 0 or !std.ascii.isUpper(name[0])) return null;
    var end: ?usize = name.len;
    while (end) |e| : (end = std.mem.lastIndexOfScalar(u8, name[0..e], '.')) {
        const path = try std.fmt.allocPrint(a, "{s}.roc", .{name[0..e]});
        std.mem.replaceScalar(u8, path[0..e], '.', '/');
        const file = try std.fs.path.join(a, &.{ dir, path });
        if (exists(io, file)) return file;
    }
    return null;
}

/// The modules of a platform as the header of a package. Null: no platform.
fn platformExposes(a: std.mem.Allocator, src: []const u8) !?[]const u8 {
    if (!std.mem.startsWith(u8, src, "platform ") and std.mem.indexOf(u8, src, "\nplatform ") == null) return null;
    const word = "\n\texposes";
    const at = std.mem.indexOf(u8, src, word) orelse return "";
    return try std.mem.concat(a, u8, &.{ "package", src[at + word.len ..] });
}

fn contains(texts: []const []const u8, text: []const u8) bool {
    for (texts) |t| if (std.mem.eql(u8, t, text)) return true;
    return false;
}

pub const two_folders = "ONE PACKAGE IN TWO FOLDERS";

/// The warning for an app that reaches one package in two folders, for example two checkouts of a
/// library: roc then tells type mismatches between types with one name, or it crashes. Null: it
/// reaches none so. Two releases of a package by their URLs are no mistake.
pub fn twoFolders(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app: []const u8, replaced: []const []const u8) !?[]const u8 {
    const Known = struct { package: Package, real: []const u8, modules: []const []const u8 };
    var seen: std.ArrayList(Known) = .empty;
    var text: std.ArrayList(u8) = .empty;
    var pairs: usize = 0;
    const max_told = 3;
    for (try reachable(a, io, env, app, replaced, .{ .roc = null, .of_platforms = true })) |package| {
        // Two paths through a link are one folder.
        const real = Io.Dir.cwd().realPathFileAlloc(io, package.file, a) catch continue;
        const src = Io.Dir.cwd().readFileAlloc(io, real, a, .limited(64 << 20)) catch continue;
        const modules = try exposedModules(a, src);
        for (seen.items) |other| {
            if (std.mem.eql(u8, other.real, real)) break;
            if (isUrl(other.package.name) and isUrl(package.name)) continue;
            if (!isSamePackage(other.modules, modules)) continue;
            if (try isCopyForPaths(a, io, other.real, real)) break;
            pairs += 1;
            if (pairs > max_told) break;
            for ([_]Package{ other.package, package }) |p| try text.print(a, "    {s}\n        in the header of {s}\n", .{ p.name, p.named_by });
            try text.append(a, '\n');
            break;
        } else if (modules.len > 0) try seen.append(a, .{ .package = package, .real = real, .modules = modules });
    }
    if (pairs == 0) return null;
    if (pairs > max_told) try text.print(a, "    and {d} more\n\n", .{pairs - max_told});
    return try std.fmt.allocPrint(a, "\u{2500}\u{2500} \u{25cb} " ++ two_folders ++ " \u{2500}\u{2500} {s}\n\nThe app gets these packages from two folders each:\n\n{s}Their types are not the same types, so roc can tell type mismatches or crash. Change the headers, or a link in the paths, so that all of them name one folder.\n\n", .{ app, text.items });
}

/// The names in `package [A, B]`. None for an app or a platform.
fn exposedModules(a: std.mem.Allocator, src: []const u8) ![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, src, '\n');
    var in_header = false;
    while (lines.next()) |raw| {
        var line = std.mem.trim(u8, raw[0 .. std.mem.indexOfScalar(u8, raw, '#') orelse raw.len], " \t\r");
        if (line.len == 0) continue;
        if (!in_header) {
            if (!std.mem.startsWith(u8, line, "package")) return names.items;
            line = line["package".len..];
            in_header = true;
        }
        const end = std.mem.indexOfAny(u8, line, "]{");
        var words = std.mem.tokenizeAny(u8, line[0 .. end orelse line.len], "[, \t");
        while (words.next()) |word| try names.append(a, word);
        if (end != null) break;
    }
    return names.items;
}

/// Two versions of a package expose most of the same modules.
fn isSamePackage(x: []const []const u8, y: []const []const u8) bool {
    var common: usize = 0;
    for (x) |name| {
        for (y) |other| {
            if (std.mem.eql(u8, name, other)) common += 1;
        }
    }
    return common > 0 and common * 2 > @max(x.len, y.len);
}

/// The package `y` is a copy of `x` that has only other paths in its header, to the same packages:
/// how a repository makes a package of another one fit its own folders. The copies have one type for roc.
fn isCopyForPaths(a: std.mem.Allocator, io: Io, x: []const u8, y: []const u8) !bool {
    const deps = try realDeps(a, io, x);
    if (deps.len == 0 or !areSame(deps, try realDeps(a, io, y))) return false;
    const x_dir = std.fs.path.dirname(x) orelse return false;
    const y_dir = std.fs.path.dirname(y) orelse return false;
    const names = try modulesIn(a, io, x_dir);
    if (!areSame(names, try modulesIn(a, io, y_dir))) return false;
    for (names) |name| {
        if (std.mem.eql(u8, name, "main.roc")) continue;
        const x_text = Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ x_dir, name }), a, .limited(64 << 20)) catch return false;
        const y_text = Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ y_dir, name }), a, .limited(64 << 20)) catch return false;
        if (!std.mem.eql(u8, x_text, y_text)) return false;
    }
    return true;
}

fn modulesIn(a: std.mem.Allocator, io: Io, dir: []const u8) ![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    try runner.rocFiles(a, io, dir, "", &names);
    sortm.texts(names.items);
    return names.items;
}

/// The packages in the header of the package `file`, with no links in their paths.
fn realDeps(a: std.mem.Allocator, io: Io, file: []const u8) ![]const []const u8 {
    var deps: std.ArrayList([]const u8) = .empty;
    const src = Io.Dir.cwd().readFileAlloc(io, file, a, .limited(64 << 20)) catch return deps.items;
    for (try packageDeps(a, src)) |dep| {
        const path = if (isUrl(dep)) dep else try std.fs.path.join(a, &.{ std.fs.path.dirname(file) orelse ".", dep });
        try deps.append(a, if (isUrl(dep)) dep else Io.Dir.cwd().realPathFileAlloc(io, path, a) catch path);
    }
    sortm.texts(deps.items);
    return deps.items;
}

fn areSame(x: []const []const u8, y: []const []const u8) bool {
    if (x.len != y.len) return false;
    for (x, y) |p, q| if (!std.mem.eql(u8, p, q)) return false;
    return true;
}

/// The header of a platform from its word `packages`, for `packageDeps`. Null: no platform.
fn platformPackages(src: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, src, "platform ") and std.mem.indexOf(u8, src, "\nplatform ") == null) return null;
    const word = "\n\tpackages";
    return src[(std.mem.indexOf(u8, src, word) orelse return null) + "\n\t".len ..];
}

/// `name` is the path or the URL of a `devmode` package.
fn isDevMode(name: []const u8) bool {
    if (isUrl(name)) return std.mem.startsWith(u8, std.fs.path.basenamePosix(name), "roc-boink-devmode-");
    const dir = std.fs.path.dirname(name) orelse return false;
    return std.mem.eql(u8, std.fs.path.basename(name), "main.roc") and std.mem.eql(u8, std.fs.path.basename(dir), "devmode");
}

/// Downloads those of the URL packages `deps` that are not in roc's cache, with the packages that
/// they name. A failed download has no message here: the build that follows gives the one of roc.
fn download(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, roc: []const u8, app_dir: []const u8, deps: []const []const u8) !void {
    var header: std.ArrayList(u8) = .empty;
    for (deps, 0..) |dep, i| {
        if (!isUrl(dep)) continue;
        const cache = try cacheDir(a, env, urlHash(dep) orelse continue) orelse continue;
        if (!exists(io, try std.fs.path.join(a, &.{ cache, "main.roc" }))) try header.print(a, "\tp{d}: \"{s}\",\n", .{ i, dep });
    }
    if (header.items.len == 0) return;
    const top = try std.fs.path.join(a, &.{ app_dir, ".boink" });
    try Io.Dir.cwd().createDirPath(io, top);
    const file = try std.fs.path.join(a, &.{ top, "package-deps.roc" });
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = try std.fmt.allocPrint(a, "package [] {{\n{s}}}\n", .{header.items}) });
    _ = std.process.run(a, io, .{ .argv = &.{ roc, "deps", file } }) catch {};
    Io.Dir.cwd().deleteFile(io, file) catch {};
}

/// The packages in the header of an app or a package: `.roc` paths and bundle URLs, but no URL of a
/// platform.
fn packageDeps(a: std.mem.Allocator, src: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    const h = headerRecord(src) orelse return out.items;
    var p = h[0];
    while (p < h[1]) : (p += 1) switch (src[p]) {
        '#' => p = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len,
        '"' => {
            const end = std.mem.indexOfScalarPos(u8, src, p + 1, '"') orelse break;
            const dep = src[p + 1 .. end];
            const is_platform = std.mem.endsWith(u8, std.mem.trimEnd(u8, src[0..p], " "), "platform");
            if (if (isUrl(dep)) !is_platform else std.mem.endsWith(u8, dep, ".roc")) try out.append(a, dep);
            p = end;
        },
        else => {},
    };
    return out.items;
}

test "packageDeps: the paths and the URLs of the header, without a URL platform, comments and the code" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const src = "## \"c.roc\"\napp [main] {\n\tpf: platform \"../p/main.roc\",\n\t# x: \"no.roc\",\n\tdevmode: \"../devmode/main.roc\",\n\tu: \"https://h/r/x-Ab3.tar.zst\",\n\troc: \"nightly\",\n}\n\nmain = \"code.roc\"\n";
    const deps = try packageDeps(arena.allocator(), src);
    try std.testing.expectEqual(3, deps.len);
    try std.testing.expectEqualStrings("../p/main.roc", deps[0]);
    try std.testing.expectEqualStrings("../devmode/main.roc", deps[1]);
    try std.testing.expectEqualStrings("https://h/r/x-Ab3.tar.zst", deps[2]);
    try std.testing.expectEqual(0, (try packageDeps(arena.allocator(), "app [main] {\n\tpf: platform \"https://h/r/x-Ab3.tar.zst\",\n}\n")).len);
}

test "localFiles: what the app imports, its packages and its platform" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    const files = [_][2][]const u8{
        .{ "app/app.roc", "app [main] {\n\tpf: platform \"../pf/main.roc\",\n\tmath: \"../math/main.roc\",\n\tx: \"https://h/r/x-H1.tar.zst\",\n}\n\nimport Menu.Row\nimport Page exposing [view]\nimport math.Vec\n" },
        .{ "app/Menu/Row.roc", "import Page\n" },
        .{ "app/Page.roc", "import Kit.Button as Button\n" },
        .{ "app/Kit.roc", "" },
        .{ "app/Other.roc", "" },
        .{ "math/main.roc", "package [\n\tVec,\n] {}\n" },
        .{ "math/Vec.roc", "import Inner\n" },
        .{ "math/Inner.roc", "" },
        .{ "math/trials.roc", "" },
        .{ "pf/main.roc", "platform \"\"\n\trequires {} { main : {} }\n\texposes [Host]\n\tpackages {}\n" },
        .{ "pf/Host.roc", "" },
        .{ "cache/roc/packages/H1/main.roc", "package [X] {}\n" },
        .{ "cache/roc/packages/H1/X.roc", "" },
    };
    for (files) |f| {
        try tmp.dir.createDirPath(io, std.fs.path.dirname(f[0]).?);
        try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    }
    var env: std.process.Environ.Map = .init(a);
    try env.put("XDG_CACHE_HOME", try std.fs.path.join(a, &.{ root, "cache" }));
    var got: std.ArrayList([]const u8) = .empty;
    for (try localFiles(a, io, &env, try std.fs.path.join(a, &.{ root, "app/app.roc" }), &.{})) |file| {
        const path = try a.dupe(u8, file[root.len + 1 ..]);
        std.mem.replaceScalar(u8, path, '\\', '/');
        try got.append(a, path);
    }
    sortm.texts(got.items);
    try std.testing.expectEqualStrings(
        "app/Kit.roc app/Menu/Row.roc app/Page.roc app/app.roc math/Inner.roc math/Vec.roc math/main.roc pf/Host.roc pf/main.roc",
        try std.mem.join(a, " ", got.items),
    );
}

test "twoFolders: a package in two checkouts, not through a link, and not two releases" {
    // A link needs a right there.
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    const files = [_][2][]const u8{
        .{ "one/game/main.roc", "# The game.\npackage\n\t[\n\t\tBody, # a body\n\t\tLoop,\n\t]\n\t{\n\t\tmath: \"../math/main.roc\",\n\t}\n" },
        .{ "one/math/main.roc", "package [Vec] {}\n" },
        .{ "two/game/main.roc", "package [Body, Joint, Loop] { math: \"../math/main.roc\" }\n" },
        .{ "two/math/main.roc", "package [Vec] {}\n" },
        .{ "live/main.roc", "package [Live] { game: \"../lib/game/main.roc\" }\n" },
        .{ "pf/main.roc", "platform \"\"\n\trequires {} { main : {} }\n\tpackages {\n\t\tmath: \"../lib/math/main.roc\",\n\t}\n" },
        .{ "app/game.roc", "app [main] { game: \"../one/game/main.roc\", live: \"../live/main.roc\" }\n" },
        .{ "app/pf.roc", "app [main] { pf: platform \"../pf/main.roc\", math: \"../one/math/main.roc\" }\n" },
        .{ "copy/main.roc", "package [Live] {\n\tgame: \"../one/game/main.roc\",\n}\n" },
        .{ "copy/Live.roc", "Live := {}\n" },
        .{ "live/Live.roc", "Live := {}\n" },
        .{ "app/copy.roc", "app [main] { copy: \"../copy/main.roc\", live: \"../live/main.roc\" }\n" },
        .{ "app/url.roc", "app [main] { x: \"https://h/r/game-H1.tar.zst\", y: \"https://h/r/game-H2.tar.zst\" }\n" },
        .{ "app/mix.roc", "app [main] { x: \"https://h/r/game-H1.tar.zst\", game: \"../one/game/main.roc\" }\n" },
        .{ "cache/roc/packages/H1/main.roc", "package [Body, Loop] {}\n" },
        .{ "cache/roc/packages/H2/main.roc", "package [Body, Loop] {}\n" },
    };
    for (files) |f| {
        try tmp.dir.createDirPath(io, std.fs.path.dirname(f[0]).?);
        try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
    }
    var env: std.process.Environ.Map = .init(a);
    try env.put("XDG_CACHE_HOME", try std.fs.path.join(a, &.{ root, "cache" }));
    const Row = struct { app: []const u8, link: []const u8, pairs: usize };
    for ([_]Row{
        .{ .app = "game", .link = "two", .pairs = 2 },
        .{ .app = "game", .link = "one", .pairs = 0 },
        .{ .app = "pf", .link = "two", .pairs = 1 },
        .{ .app = "pf", .link = "one", .pairs = 0 },
        // A copy with other paths to the same packages, then to others: `game`, `live` and `math`.
        .{ .app = "copy", .link = "one", .pairs = 0 },
        .{ .app = "copy", .link = "two", .pairs = 3 },
        .{ .app = "url", .link = "one", .pairs = 0 },
        .{ .app = "mix", .link = "one", .pairs = 1 },
    }) |row| {
        errdefer std.debug.print("{s} {s}\n", .{ row.app, row.link });
        tmp.dir.deleteFile(io, "lib") catch {};
        try tmp.dir.symLink(io, row.link, "lib", .{ .is_directory = true });
        const app = try std.fmt.allocPrint(a, "{s}/app/{s}.roc", .{ root, row.app });
        const text = try twoFolders(a, io, &env, app, &.{}) orelse "";
        try std.testing.expectEqual(row.pairs * 2, std.mem.count(u8, text, "in the header of"));
        if (row.pairs == 2) {
            try std.testing.expect(std.mem.indexOf(u8, text, try std.fmt.allocPrint(a, "{s}/one/game/main.roc\n        in the header of {s}/app/game.roc\n", .{ root, root })) != null);
            try std.testing.expect(std.mem.indexOf(u8, text, try std.fmt.allocPrint(a, "{s}/lib/game/main.roc\n        in the header of {s}/live/main.roc\n", .{ root, root })) != null);
        }
    }
}

test "isDevMode: the folder devmode and the bundle roc-boink-devmode" {
    try std.testing.expect(isDevMode("/p/packages/devmode/main.roc"));
    try std.testing.expect(!isDevMode("/p/packages/core/main.roc"));
    try std.testing.expect(isDevMode("https://h/r/roc-boink-devmode-Ab3.tar.zst"));
    try std.testing.expect(!isDevMode("https://h/r/roc-boink-core-Ab3.tar.zst"));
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
