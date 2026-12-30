//! The files that a native app needs beside its program: `libboink_media` (core `Asset`,
//! `TextRaster`, `Audio` and `Saves`; hostlib/media) with its license list, the assets of the app,
//! `libboink_opus` with its license when the assets have Opus sounds, and for Blitz its `www/`. `boink bundle` moves them to their places in a .app. The hosts look beside the program: the library by its file name,
//! `assets/` and `www/`. An app without one of these gets nothing of it.
//!
//! The library comes from `media/<target>/` of the platform (a release bundle, the SDK), from
//! `zig-out/media/<triple>/` of a checkout (`zig build media-libs`), or from `MEDIA_DIR/<triple>/`.

const std = @import("std");
const Io = std.Io;
const stage = @import("stage.zig");

/// The texts that core sends with the calls of the library. Each is too long for a small string,
/// so a program holds it when it can make the call, and only then.
const marks = [_][]const u8{ "boink:core.Asset.open!.media", "boink:core.TextRaster.media", "boink:core.Audio.open!.media", "boink:core.Saves.libmedia" };
/// The license list beside the program.
pub const notices = "boink-media.md";

/// The license of the Opus decoder beside the program.
pub const opus_notices = "boink-opus.md";

/// The first bytes of an Opus sound in an asset pack (hostlib/opus/slice.zig).
pub const opus_mark = "\x8eBkOpus\x01";

pub const Library = struct { triple: []const u8, name: []const u8, opus: []const u8 };

pub fn library(target: []const u8) ?Library {
    const table = [_]struct { t: []const u8, lib: Library }{
        .{ .t = "x64glibc", .lib = .{ .triple = "x86_64-linux", .name = "libboink_media.so", .opus = "libboink_opus.so" } },
        .{ .t = "arm64glibc", .lib = .{ .triple = "aarch64-linux", .name = "libboink_media.so", .opus = "libboink_opus.so" } },
        .{ .t = "x64mingw", .lib = .{ .triple = "x86_64-windows", .name = "boink_media.dll", .opus = "boink_opus.dll" } },
        .{ .t = "arm64mac", .lib = .{ .triple = "aarch64-macos", .name = "libboink_media.dylib", .opus = "libboink_opus.dylib" } },
        .{ .t = "x64mac", .lib = .{ .triple = "x86_64-macos", .name = "libboink_media.dylib", .opus = "libboink_opus.dylib" } },
    };
    for (table) |x| if (std.mem.eql(u8, x.t, target)) return x.lib;
    return null;
}

pub fn needsLibrary(data: []const u8) bool {
    for (marks) |m| if (std.mem.indexOf(u8, data, m) != null) return true;
    return false;
}

pub const Options = struct {
    /// The app file.
    app: []const u8,
    /// The app's platform line, or what `--replace-dep` puts in its place.
    spec: []const u8,
    /// roc's program path (`--output`, else the app's stem); `.exe` is tried too.
    exe: []const u8,
    target: []const u8,
    /// Copy `www/` (Blitz reads its stylesheets).
    www: bool,
};

pub const Result = struct {
    /// The program, when the library is beside it.
    library: ?[]const u8 = null,
    /// The decoder of Opus sounds is beside it too.
    opus: bool = false,
    /// The file that the platform does not have.
    missing: ?[]const u8 = null,
    /// `missing` is the decoder of Opus sounds.
    missing_opus: bool = false,
    /// The platform is a URL bundle: a missing file is a fault of the bundle.
    bundle: bool = false,
    /// The program is in the app's folder, where the app has `assets/` and its plugins made
    /// more: a program reads one folder, so it needs `--output` in another folder.
    split_assets: bool = false,
};

pub fn ship(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, o: Options) !Result {
    var r: Result = .{};
    const cwd = Io.Dir.cwd();
    const exe = try program(a, io, o.exe) orelse return r;
    const data = cwd.readFileAlloc(io, exe, a, .limited(512 << 20)) catch return r;
    // An archive is an app of a test host, not a program.
    if (std.mem.startsWith(u8, data, "!<arch>")) return r;
    const app_dir = std.fs.path.dirname(o.app) orelse ".";
    const to = std.fs.path.dirname(exe) orelse ".";
    const in_place = try sameDir(a, io, app_dir, to);

    if (needsLibrary(data)) {
        const from = try source(a, io, env, app_dir, o.spec, o.target) orelse {
            r.missing = try std.fmt.allocPrint(a, "libboink_media for the target {s}", .{o.target});
            return r;
        };
        r.bundle = from.bundle;
        for ([_][]const u8{ from.lib, from.notices }) |s| _ = cwd.statFile(io, s, .{}) catch {
            r.missing = s;
            return r;
        };
        try replace(io, from.lib, try std.fs.path.join(a, &.{ to, std.fs.path.basename(from.lib) }));
        try replace(io, from.notices, try std.fs.path.join(a, &.{ to, notices }));
        r.library = exe;

        const own = try std.fs.path.join(a, &.{ app_dir, "assets" });
        const made = try std.fs.path.join(a, &.{ app_dir, ".boink", std.fs.path.stem(o.app), "assets" });
        const opus = try std.fs.path.join(a, &.{ to, library(o.target).?.opus });
        const opus_text = try std.fs.path.join(a, &.{ to, opus_notices });
        if (try hasOpus(a, io, own) or try hasOpus(a, io, made)) {
            for ([_][2][]const u8{ .{ from.opus, opus }, .{ from.opus_notices, opus_text } }) |f| replace(io, f[0], f[1]) catch |e| switch (e) {
                error.FileNotFound => {
                    r.missing = f[0];
                    r.missing_opus = true;
                    return r;
                },
                else => return e,
            };
            r.opus = true;
        } else for ([_][]const u8{ opus, opus_text }) |old| cwd.deleteFile(io, old) catch {};
        // In the app's folder nothing is copied: a web build would find the copies beside the
        // plugin's files. The host reads `.boink/<program>/assets` when there is no `assets/`.
        if (in_place) {
            r.split_assets = isDir(io, own) and isDir(io, made);
        } else {
            const dest = try std.fs.path.join(a, &.{ to, "assets" });
            for ([_][]const u8{ own, made }) |dir| try copyTree(a, io, dir, dest, null);
        }
    }
    if (o.www and !in_place) {
        // index.html is the web page.
        try copyTree(a, io, try std.fs.path.join(a, &.{ app_dir, "www" }), try std.fs.path.join(a, &.{ to, "www" }), "index.html");
    }
    return r;
}

/// Whether a file of the folder `dir` holds an Opus sound. No folder: false.
fn hasOpus(a: std.mem.Allocator, io: Io, dir: []const u8) !bool {
    var d = Io.Dir.cwd().openDir(io, dir, .{ .iterate = true }) catch |e| switch (e) {
        error.FileNotFound => return false,
        else => return e,
    };
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        const path = try std.fs.path.join(a, &.{ dir, e.name });
        switch (e.kind) {
            .directory => if (try hasOpus(a, io, path)) return true,
            .file, .sym_link => {
                const data = try Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1 << 30));
                defer a.free(data);
                if (std.mem.indexOf(u8, data, opus_mark) != null) return true;
            },
            else => {},
        }
    }
    return false;
}

const Source = struct {
    lib: []const u8,
    notices: []const u8,
    opus: []const u8,
    opus_notices: []const u8,
    bundle: bool,

    /// The libraries are in `libs`, the texts are `texts`.
    fn of(a: std.mem.Allocator, lib: Library, libs: []const u8, texts: [2][]const u8, bundle: bool) !Source {
        return .{
            .lib = try std.fs.path.join(a, &.{ libs, lib.name }),
            .opus = try std.fs.path.join(a, &.{ libs, lib.opus }),
            .notices = texts[0],
            .opus_notices = texts[1],
            .bundle = bundle,
        };
    }
};

fn source(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app_dir: []const u8, spec: []const u8, target: []const u8) !?Source {
    const lib = library(target) orelse return null;
    var dir: []const u8 = undefined;
    const url = stage.isUrl(spec);
    if (url) {
        dir = try stage.cacheDir(a, env, stage.urlHash(spec) orelse return null) orelse return null;
    } else {
        const here = try std.process.currentPathAlloc(io, a);
        dir = std.fs.path.dirname(try std.fs.path.resolve(a, &.{ here, app_dir, spec })) orelse return null;
    }
    if (env.get("MEDIA_DIR")) |d| if (d.len > 0) return try .of(a, lib, try std.fs.path.join(a, &.{ d, lib.triple }), try repoTexts(a, dir), false);
    const media = try std.fs.path.join(a, &.{ dir, "media" });
    if (url or isDir(io, media)) return try .of(a, lib, try std.fs.path.join(a, &.{ media, target }), .{
        try std.fs.path.join(a, &.{ media, "LICENSES.md" }),
        try std.fs.path.join(a, &.{ media, "OPUS-LICENSE.md" }),
    }, url);
    return try .of(a, lib, try std.fs.path.resolve(a, &.{ dir, "../../zig-out/media", lib.triple }), try repoTexts(a, dir), false);
}

fn repoTexts(a: std.mem.Allocator, platform: []const u8) ![2][]const u8 {
    return .{
        try std.fs.path.resolve(a, &.{ platform, "../../hostlib/media/LICENSES.md" }),
        try std.fs.path.resolve(a, &.{ platform, "../../hostlib/opus/LICENSE.md" }),
    };
}

/// A new file, not a write into the old one: a running program keeps the old one.
fn replace(io: Io, from: []const u8, to: []const u8) !void {
    const cwd = Io.Dir.cwd();
    cwd.deleteFile(io, to) catch {};
    try cwd.copyFile(from, cwd, to, io, .{});
}

/// Copy the files of `from` into `to`, without dot files and without `skip` at the top. No
/// `from`: nothing.
fn copyTree(a: std.mem.Allocator, io: Io, from: []const u8, to: []const u8, skip: ?[]const u8) !void {
    const cwd = Io.Dir.cwd();
    var d = cwd.openDir(io, from, .{ .iterate = true }) catch |e| switch (e) {
        error.FileNotFound => return,
        else => return e,
    };
    defer d.close(io);
    var it = d.iterate();
    while (try it.next(io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        if (skip) |s| if (std.mem.eql(u8, s, e.name)) continue;
        const src = try std.fs.path.join(a, &.{ from, e.name });
        const dest = try std.fs.path.join(a, &.{ to, e.name });
        switch (e.kind) {
            .directory => try copyTree(a, io, src, dest, null),
            .file, .sym_link => {
                try cwd.createDirPath(io, to);
                try replace(io, src, dest);
            },
            else => {},
        }
    }
}

fn isDir(io: Io, path: []const u8) bool {
    var d = Io.Dir.cwd().openDir(io, path, .{}) catch return false;
    d.close(io);
    return true;
}

fn sameDir(a: std.mem.Allocator, io: Io, x: []const u8, y: []const u8) !bool {
    const cwd = Io.Dir.cwd();
    const rx = cwd.realPathFileAlloc(io, x, a) catch return false;
    const ry = cwd.realPathFileAlloc(io, y, a) catch return false;
    return std.mem.eql(u8, rx, ry);
}

fn program(a: std.mem.Allocator, io: Io, exe: []const u8) !?[]const u8 {
    const with = try std.fmt.allocPrint(a, "{s}.exe", .{exe});
    for ([_][]const u8{ exe, with }) |p| {
        const s = Io.Dir.cwd().statFile(io, p, .{}) catch continue;
        if (s.kind == .file) return p;
    }
    return null;
}

const TestTree = struct {
    root: []const u8,
    env: std.process.Environ.Map,
    o: Options,

    fn init(a: std.mem.Allocator, tmp: *std.testing.TmpDir, uses: bool) !TestTree {
        const io = std.testing.io;
        for ([_][]const u8{ "pf/media/x64glibc", "app/www/img", "app/.boink/a/assets", "out" }) |d| try tmp.dir.createDirPath(io, d);
        for ([_][2][]const u8{
            .{ "pf/media/x64glibc/libboink_media.so", "lib" },
            .{ "pf/media/LICENSES.md", "licenses" },
            .{ "pf/media/x64glibc/libboink_opus.so", "decoder" },
            .{ "pf/media/OPUS-LICENSE.md", "opus license" },
            .{ "app/www/a.css", "css" },
            .{ "app/www/img/i.png", "png" },
            .{ "app/www/index.html", "page" },
            .{ "app/.boink/a/assets/x.pack", "pack" },
        }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
        const text = if (uses) "\x7fELF boink:core.Saves.libmedia" else "\x7fELF boink:core.Saves";
        for ([_][]const u8{ "out/a", "app/a" }) |p| try tmp.dir.writeFile(io, .{ .sub_path = p, .data = text });
        const root = try std.fs.path.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
        return .{ .root = root, .env = .init(a), .o = .{
            .app = try std.fs.path.join(a, &.{ root, "app", "a.roc" }),
            .spec = "../pf/main.roc",
            .exe = try std.fs.path.join(a, &.{ root, "out", "a" }),
            .target = "x64glibc",
            .www = true,
        } };
    }
};

fn has(tmp: *std.testing.TmpDir, path: []const u8) bool {
    _ = tmp.dir.statFile(std.testing.io, path, .{}) catch return false;
    return true;
}

test "ship: the library, the licenses, the assets and www/ beside a program that uses them" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    const r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expectEqualStrings(t.o.exe, r.library.?);
    try std.testing.expect(r.missing == null and !r.split_assets);
    for ([_][]const u8{ "out/libboink_media.so", "out/boink-media.md", "out/assets/x.pack", "out/www/a.css", "out/www/img/i.png" }) |p| try std.testing.expect(has(&tmp, p));
    try std.testing.expect(!has(&tmp, "out/www/index.html"));
}

test "ship: a program without the calls gets only www/, and no www/ for a host that reads none" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, false);
    t.o.www = false;
    const r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expect(r.library == null and r.missing == null);
    for ([_][]const u8{ "out/libboink_media.so", "out/assets", "out/www" }) |p| try std.testing.expect(!has(&tmp, p));
    t.o.www = true;
    _ = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expect(has(&tmp, "out/www/a.css") and !has(&tmp, "out/assets"));
}

test "ship: the decoder of Opus sounds only when a file of the assets has one" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    const files = [_][]const u8{ "out/libboink_opus.so", "out/boink-opus.md" };
    try tmp.dir.createDirPath(io, "app/assets/deep");
    // The mark in the made assets, in a folder of the own ones, not at all, and cut off.
    for ([_]struct { path: []const u8, data: []const u8, want: bool }{
        .{ .path = "app/.boink/a/assets/x.pack", .data = "pack" ++ opus_mark ++ "..", .want = true },
        .{ .path = "app/.boink/a/assets/x.pack", .data = "pack", .want = false },
        .{ .path = "app/assets/deep/s.bin", .data = opus_mark, .want = true },
        .{ .path = "app/assets/deep/s.bin", .data = opus_mark[0 .. opus_mark.len - 1], .want = false },
        .{ .path = "app/assets/deep/.s.bin", .data = opus_mark, .want = false },
    }) |case| {
        try tmp.dir.writeFile(io, .{ .sub_path = case.path, .data = case.data });
        const r = try ship(a, io, &t.env, t.o);
        try std.testing.expect(r.library != null and r.missing == null);
        try std.testing.expectEqual(case.want, r.opus);
        // Those of the build before go away.
        for (files) |f| try std.testing.expectEqual(case.want, has(&tmp, f));
    }
    // A platform without it.
    try tmp.dir.writeFile(io, .{ .sub_path = "app/assets/deep/s.bin", .data = opus_mark });
    try tmp.dir.deleteFile(io, "pf/media/x64glibc/libboink_opus.so");
    const r = try ship(a, io, &t.env, t.o);
    try std.testing.expect(r.missing_opus and std.mem.endsWith(u8, r.missing.?, "libboink_opus.so"));
    // An app without the calls reads no assets.
    var other = std.testing.tmpDir(.{});
    defer other.cleanup();
    t = try TestTree.init(a, &other, false);
    try other.dir.writeFile(io, .{ .sub_path = "app/.boink/a/assets/x.pack", .data = opus_mark });
    try std.testing.expect(!(try ship(a, io, &t.env, t.o)).opus and !has(&other, files[0]));
}

test "ship: the macOS library beside a program, and nothing beside an archive" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    t.o.target = "arm64mac";
    t.o.www = false;
    try tmp.dir.createDirPath(std.testing.io, "pf/media/arm64mac");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "pf/media/arm64mac/libboink_media.dylib", .data = "lib" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "out/a", .data = "!<arch>\n" ++ marks[0] });
    var r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expect(r.library == null and r.missing == null and !has(&tmp, "out/assets"));
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "out/a", .data = "\xcf\xfa\xed\xfe" ++ marks[0] });
    r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expect(r.library != null);
    for ([_][]const u8{ "out/libboink_media.dylib", "out/boink-media.md", "out/assets/x.pack" }) |p| try std.testing.expect(has(&tmp, p));
}

test "ship: in the app's folder nothing is copied over the sources, and two asset folders are told" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    t.o.exe = try std.fs.path.join(a, &.{ t.root, "app", "a" });
    var r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expect(r.library != null and !r.split_assets);
    try std.testing.expect(has(&tmp, "app/libboink_media.so") and !has(&tmp, "app/assets"));
    try tmp.dir.createDirPath(std.testing.io, "app/assets");
    r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expect(r.split_assets);
}

test "ship: a platform without the library" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    t.o.target = "x64mingw";
    const r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expect(std.mem.endsWith(u8, r.missing.?, "boink_media.dll") and !r.bundle);
    try std.testing.expect(library("wasm32") == null);
}
