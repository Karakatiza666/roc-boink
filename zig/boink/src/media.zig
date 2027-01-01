//! The files that a native app needs beside its program: `libboink_media` (core `Asset`, `TextRaster`, `Audio` and
//! `Saves`; hostlib/media), `libboink_packs` for an app that calls `Asset.open!`, `libboink_audio` for one that calls
//! `Audio.open!`, `libboink_opus` when the assets of such an app have Opus sounds, `libboink_sqlite` for a DVUI app on
//! Linux or Windows that uses `Sqlite`, the license list of `packs`, `audio` and `opus`, the assets, and for Blitz its `www/`. `boink bundle` moves them to
//! their places in a .app. The license lists go to `licenses/`, with that of the platform (notices.zig). The hosts look beside the program: the libraries by their file names, `assets/` and `www/`. An
//! app without one of these gets nothing of it.
//!
//! The libraries come from `media/<target>/` of the platform (a release bundle, the SDK), from `zig-out/media/<triple>/`
//! of a checkout (`zig build media-libs`), or from `MEDIA_DIR/<triple>/`.

const std = @import("std");
const formats = @import("pack_formats");
const Io = std.Io;
const stage = @import("stage.zig");
const noticesm = @import("notices.zig");

/// The texts that core sends with the calls of the libraries. Each is too long for a small string,
/// so a program holds it when it can make the call, and only then.
const packs_mark = "boink:core.Asset.open!.media";
const audio_mark = "boink:core.Audio.open!.media";
const marks = [_][]const u8{ packs_mark, "boink:core.TextRaster.media", audio_mark, "boink:core.Saves.libmedia" };

/// The mark of `Sqlite.open!`.
const sqlite_mark = "boink:core.Sqlite.open.mark";
/// The names of the SQLite library in a host that loads it (platforms/dvui/host/tasks.zig): the
/// DVUI host on Linux and Windows. Blitz has no SQLite, and macOS has the system library.
const sqlite_files = [_][]const u8{ "libboink_sqlite.so", "boink_sqlite.dll" };

/// The first bytes of an Opus sound in an asset pack (hostlib/opus/slice.zig).
pub const opus_mark = "\x8eBkOpus\x01";

/// `libboink_media` finds `packs` and `audio`, and `libboink_audio` finds `opus`.
pub const Part = enum {
    media,
    packs,
    audio,
    opus,
    sqlite,

    /// The license list in `licenses/` of an app. `libboink_media` has only our own code, and
    /// SQLite is in the public domain.
    pub fn notices(p: Part) ?[]const u8 {
        return switch (p) {
            .media, .sqlite => null,
            inline else => |x| "boink-" ++ @tagName(x) ++ ".md",
        };
    }

    /// The license list in `media/` of a platform.
    fn bundled(p: Part) []const u8 {
        return switch (p) {
            .media, .sqlite => "",
            .packs => "PACKS-LICENSES.md",
            .audio => "AUDIO-LICENSES.md",
            .opus => "OPUS-LICENSE.md",
        };
    }

    /// The license list of a checkout, from the folder of a platform.
    fn inRepo(p: Part) []const u8 {
        return switch (p) {
            .media, .sqlite => "",
            .packs => "../../hostlib/media/PACKS-LICENSES.md",
            .audio => "../../hostlib/media/AUDIO-LICENSES.md",
            .opus => "../../hostlib/opus/LICENSE.md",
        };
    }

    /// What an app does that needs the library.
    pub fn use(p: Part) []const u8 {
        return switch (p) {
            .media => "uses core Asset, TextRaster, Audio or Saves",
            .packs => "calls Asset.open!",
            .audio => "calls Audio.open!",
            .opus => "has Opus sounds",
            .sqlite => "uses core Sqlite",
        };
    }
};

pub const Parts = std.EnumSet(Part);

pub const Library = struct {
    triple: []const u8,
    system: enum { linux, windows, macos },

    pub fn file(l: Library, p: Part) []const u8 {
        return switch (l.system) {
            inline else => |system| switch (p) {
                inline else => |x| switch (system) {
                    .linux => "libboink_" ++ @tagName(x) ++ ".so",
                    .windows => "boink_" ++ @tagName(x) ++ ".dll",
                    .macos => "libboink_" ++ @tagName(x) ++ ".dylib",
                },
            },
        };
    }
};

pub fn library(target: []const u8) ?Library {
    const table = [_]struct { t: []const u8, lib: Library }{
        .{ .t = "x64glibc", .lib = .{ .triple = "x86_64-linux", .system = .linux } },
        .{ .t = "arm64glibc", .lib = .{ .triple = "aarch64-linux", .system = .linux } },
        .{ .t = "x64mingw", .lib = .{ .triple = "x86_64-windows", .system = .windows } },
        .{ .t = "arm64mac", .lib = .{ .triple = "aarch64-macos", .system = .macos } },
        .{ .t = "x64mac", .lib = .{ .triple = "x86_64-macos", .system = .macos } },
    };
    for (table) |x| if (std.mem.eql(u8, x.t, target)) return x.lib;
    return null;
}

pub fn needsLibrary(data: []const u8) bool {
    for (marks) |m| if (std.mem.indexOf(u8, data, m) != null) return true;
    return false;
}

/// Whether the program uses core `Sqlite` and its host loads `libboink_sqlite`.
fn loadsSqlite(data: []const u8) bool {
    if (std.mem.indexOf(u8, data, sqlite_mark) == null) return false;
    for (sqlite_files) |f| if (std.mem.indexOf(u8, data, f) != null) return true;
    return false;
}

pub fn opensAssets(data: []const u8) bool {
    return std.mem.indexOf(u8, data, packs_mark) != null;
}

pub fn opensAudio(data: []const u8) bool {
    return std.mem.indexOf(u8, data, audio_mark) != null;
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
    /// The program, when a library of `parts` is beside it.
    library: ?[]const u8 = null,
    /// The libraries beside it.
    parts: Parts = .empty,
    /// The file that the platform does not have, and the library it belongs to.
    missing: ?[]const u8 = null,
    missing_part: Part = .media,
    /// A `libboink_packs` of the platform that does not read the packs of this boink.
    stale: ?[]const u8 = null,
    /// The platform is a URL bundle: a missing file is a fault of the bundle.
    bundle: bool = false,
    /// The program is in the app's folder, where the app has `assets/` and its plugins made
    /// more: a program reads one folder, so it needs `--output` in another folder.
    split_assets: bool = false,
    /// The program has no `licenses/boink.md`, because the platform has no NOTICES.md.
    no_notices: bool = false,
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

    const platform = try platformDir(a, io, env, app_dir, o.spec);
    if (if (platform) |dir| try noticesm.ofPlatform(a, io, dir) else null) |file| {
        try noticesm.place(a, io, file, to, noticesm.own);
    } else r.no_notices = true;

    const media = needsLibrary(data);
    const sqlite = loadsSqlite(data);
    if (media or sqlite) {
        const from = try source(a, io, env, app_dir, o.spec, o.target) orelse {
            r.missing_part = if (media) .media else .sqlite;
            r.missing = try std.fmt.allocPrint(a, "libboink_{t} for the target {s}", .{ r.missing_part, o.target });
            return r;
        };
        r.bundle = from.bundle;
        const own = try std.fs.path.join(a, &.{ app_dir, "assets" });
        const made = try std.fs.path.join(a, &.{ app_dir, ".boink", std.fs.path.stem(o.app), "assets" });
        var parts: Parts = .empty;
        if (media) parts.insert(.media);
        if (sqlite) parts.insert(.sqlite);
        if (opensAssets(data)) parts.insert(.packs);
        if (opensAudio(data)) {
            parts.insert(.audio);
            if (try hasOpus(a, io, own) or try hasOpus(a, io, made)) parts.insert(.opus);
        }
        for (std.enums.values(Part)) |p| {
            const file = from.lib.file(p);
            const beside = try std.fs.path.join(a, &.{ to, file });
            // Remove the files of an earlier build.
            if (!parts.contains(p)) {
                cwd.deleteFile(io, beside) catch {};
                if (p.notices()) |name| try noticesm.remove(a, io, to, name);
                continue;
            }
            const library_file = try std.fs.path.join(a, &.{ from.libs, file });
            r.missing_part = p;
            if (p == .packs) if (cwd.readFileAlloc(io, library_file, a, .limited(64 << 20)) catch null) |bytes| {
                if (std.mem.indexOf(u8, bytes, formats.mark) == null) {
                    r.stale = library_file;
                    return r;
                }
            };
            replace(io, library_file, beside) catch |e| switch (e) {
                error.FileNotFound => {
                    r.missing = library_file;
                    return r;
                },
                else => return e,
            };
            if (p.notices()) |name| noticesm.place(a, io, from.texts.get(p), to, name) catch |e| switch (e) {
                error.FileNotFound => {
                    r.missing = from.texts.get(p);
                    return r;
                },
                else => return e,
            };
        }
        r.library = exe;
        r.parts = parts;
        // In the app's folder nothing is copied: a web build would find the copies beside the
        // plugin's files. The host reads `.boink/<program>/assets` when there is no `assets/`.
        if (!media) {
            // Only SQLite: the app has no files for the host.
        } else if (in_place) {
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
    lib: Library,
    /// The folder of the libraries.
    libs: []const u8,
    texts: std.EnumArray(Part, []const u8),
    bundle: bool,
};

/// The folder of the platform's main.roc.
fn platformDir(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app_dir: []const u8, spec: []const u8) !?[]const u8 {
    if (stage.isUrl(spec)) return try stage.cacheDir(a, env, stage.urlHash(spec) orelse return null);
    const here = try std.process.currentPathAlloc(io, a);
    return std.fs.path.dirname(try std.fs.path.resolve(a, &.{ here, app_dir, spec }));
}

fn source(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app_dir: []const u8, spec: []const u8, target: []const u8) !?Source {
    const lib = library(target) orelse return null;
    const dir = try platformDir(a, io, env, app_dir, spec) orelse return null;
    const url = stage.isUrl(spec);
    var r: Source = .{ .lib = lib, .libs = undefined, .texts = undefined, .bundle = false };
    for (std.enums.values(Part)) |p| r.texts.set(p, try std.fs.path.resolve(a, &.{ dir, p.inRepo() }));
    const media = try std.fs.path.join(a, &.{ dir, "media" });
    const from_env = env.get("MEDIA_DIR") orelse "";
    if (from_env.len > 0) {
        r.libs = try std.fs.path.join(a, &.{ from_env, lib.triple });
    } else if (url or isDir(io, media)) {
        r.bundle = url;
        r.libs = try std.fs.path.join(a, &.{ media, target });
        for (std.enums.values(Part)) |p| r.texts.set(p, try std.fs.path.join(a, &.{ media, p.bundled() }));
    } else r.libs = try std.fs.path.resolve(a, &.{ dir, "../../zig-out/media", lib.triple });
    return r;
}

/// `libboink_sqlite` of the platform, for `boink run`: roc runs the program from its cache, with
/// no library beside it, so the host gets the path in `BOINK_SQLITE_LIB`. Null: none to give.
pub fn sqliteLibrary(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app_dir: []const u8, spec: []const u8, target: []const u8) !?[]const u8 {
    const from = try source(a, io, env, app_dir, spec, target) orelse return null;
    if (from.lib.system == .macos) return null;
    const path = try std.fs.path.join(a, &.{ from.libs, from.lib.file(.sqlite) });
    _ = Io.Dir.cwd().statFile(io, path, .{}) catch return null;
    return path;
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

fn writeProgram(tmp: *std.testing.TmpDir, mark: []const u8) !void {
    var text: [100]u8 = undefined;
    const data = try std.mem.print(&text, "\x7fELF {s}", .{mark});
    for ([_][]const u8{ "out/a", "app/a" }) |p| try tmp.dir.writeFile(std.testing.io, .{ .sub_path = p, .data = data });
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
            .{ "pf/media/x64glibc/libboink_packs.so", "decoders" ++ formats.mark },
            .{ "pf/media/PACKS-LICENSES.md", "packs licenses" },
            .{ "pf/media/x64glibc/libboink_audio.so", "mixer" },
            .{ "pf/media/AUDIO-LICENSES.md", "audio licenses" },
            .{ "pf/media/x64glibc/libboink_opus.so", "decoder" },
            .{ "pf/media/OPUS-LICENSE.md", "opus license" },
            .{ "app/www/a.css", "css" },
            .{ "app/www/img/i.png", "png" },
            .{ "app/www/index.html", "page" },
            .{ "app/.boink/a/assets/x.pack", "pack" },
        }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f[0], .data = f[1] });
        try writeProgram(tmp, if (uses) marks[3] else "boink:core.Saves");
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

test "ship: the library, the assets and www/ beside a program that uses them" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    const r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expectEqualStrings(t.o.exe, r.library.?);
    try std.testing.expect(r.missing == null and !r.split_assets);
    for ([_][]const u8{ "out/libboink_media.so", "out/assets/x.pack", "out/www/a.css", "out/www/img/i.png" }) |p| try std.testing.expect(has(&tmp, p));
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

test "ship: the notices of the platform with each program, and an archive has none" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, false);
    try std.testing.expect((try ship(a, io, &t.env, t.o)).no_notices and !has(&tmp, "out/licenses"));
    try tmp.dir.writeFile(io, .{ .sub_path = "pf/NOTICES.md", .data = "texts" });
    try std.testing.expect(!(try ship(a, io, &t.env, t.o)).no_notices and has(&tmp, "out/licenses/boink.md"));
    try tmp.dir.deleteTree(io, "out/licenses");
    try tmp.dir.writeFile(io, .{ .sub_path = "out/a", .data = "!<arch>\n" });
    try std.testing.expect(!(try ship(a, io, &t.env, t.o)).no_notices and !has(&tmp, "out/licenses"));
}

test "ship: the decoder of Opus sounds only when a file of the assets has one" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    try writeProgram(&tmp, audio_mark);
    const files = [_][]const u8{ "out/libboink_opus.so", "out/licenses/boink-opus.md" };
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
        try std.testing.expect(r.parts.contains(.audio) and case.want == r.parts.contains(.opus));
        // Remove the files of an earlier build.
        for (files) |f| try std.testing.expectEqual(case.want, has(&tmp, f));
    }
    // A platform without it.
    try tmp.dir.writeFile(io, .{ .sub_path = "app/assets/deep/s.bin", .data = opus_mark });
    try tmp.dir.deleteFile(io, "pf/media/x64glibc/libboink_opus.so");
    const r = try ship(a, io, &t.env, t.o);
    try std.testing.expect(r.missing_part == .opus and std.mem.endsWith(u8, r.missing.?, "libboink_opus.so"));
    // An app with files and without a mixer has no decoder either.
    try writeProgram(&tmp, marks[0]);
    try std.testing.expect(Parts.initMany(&.{ .media, .packs }).eql((try ship(a, io, &t.env, t.o)).parts) and !has(&tmp, files[0]));
}

test "ship: the mixer and the decoders of packs each only beside a program that opens them" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    // The second program is built over the first one, and so on.
    for ([_]struct { []const u8, Parts }{
        .{ audio_mark, .initMany(&.{ .media, .audio }) },
        .{ packs_mark, .initMany(&.{ .media, .packs }) },
        .{ marks[1], .initOne(.media) },
        .{ packs_mark ++ audio_mark, .initMany(&.{ .media, .packs, .audio }) },
        .{ marks[3], .initOne(.media) },
    }) |case| {
        try writeProgram(&tmp, case[0]);
        const r = try ship(a, std.testing.io, &t.env, t.o);
        try std.testing.expect(r.missing == null and case[1].eql(r.parts));
        for (std.enums.values(Part)) |p| {
            const want = case[1].contains(p);
            try std.testing.expectEqual(want, has(&tmp, try std.fs.path.join(a, &.{ "out", library("x64glibc").?.file(p) })));
            if (p.notices()) |name| try std.testing.expectEqual(want, has(&tmp, try std.fs.path.join(a, &.{ "out/licenses", name })));
        }
    }
    try std.testing.expect(!has(&tmp, "out/licenses/boink-media.md"));
    for ([_]struct { Part, []const u8, []const u8 }{ .{ .audio, audio_mark, "AUDIO-LICENSES.md" }, .{ .packs, packs_mark, "PACKS-LICENSES.md" } }) |case| {
        try writeProgram(&tmp, case[1]);
        try tmp.dir.deleteFile(std.testing.io, try std.fs.path.join(a, &.{ "pf/media", case[2] }));
        const r = try ship(a, std.testing.io, &t.env, t.o);
        try std.testing.expect(r.missing_part == case[0] and std.mem.endsWith(u8, r.missing.?, case[2]));
    }
}

test "ship: SQLite only beside a program that uses it and whose host loads it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "pf/media/x64glibc/libboink_sqlite.so", .data = "sql" });
    for ([_]struct { []const u8, Parts }{
        .{ sqlite_mark ++ sqlite_files[0], .initOne(.sqlite) },
        // A host with no SQLite of its own (Blitz).
        .{ sqlite_mark, .empty },
        // The DVUI host of an app that does not use it.
        .{ sqlite_files[0], .empty },
    }) |case| {
        try writeProgram(&tmp, case[0]);
        const r = try ship(a, std.testing.io, &t.env, t.o);
        try std.testing.expect(r.missing == null and case[1].eql(r.parts));
        if (case[1].contains(.sqlite)) {
            try std.testing.expect(has(&tmp, "out/libboink_sqlite.so") and !has(&tmp, "out/libboink_media.so") and !has(&tmp, "out/assets"));
            try tmp.dir.deleteFile(std.testing.io, "out/libboink_sqlite.so");
        } else try std.testing.expect(!has(&tmp, "out/libboink_sqlite.so"));
    }
}

test "sqliteLibrary: the platform's, and none when it has no file or on macOS" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    const app_dir = std.fs.path.dirname(t.o.app).?;
    try std.testing.expect(try sqliteLibrary(a, std.testing.io, &t.env, app_dir, t.o.spec, "x64glibc") == null);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "pf/media/x64glibc/libboink_sqlite.so", .data = "sql" });
    const path = (try sqliteLibrary(a, std.testing.io, &t.env, app_dir, t.o.spec, "x64glibc")).?;
    try std.testing.expect(std.mem.endsWith(u8, path, "pf/media/x64glibc/libboink_sqlite.so"));
    try std.testing.expect(try sqliteLibrary(a, std.testing.io, &t.env, app_dir, t.o.spec, "arm64mac") == null);
}

test "ship: the macOS libraries beside a program, and nothing beside an archive" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    t.o.target = "arm64mac";
    t.o.www = false;
    try tmp.dir.createDirPath(std.testing.io, "pf/media/arm64mac");
    for ([_][]const u8{ "media", "packs" }) |p| try tmp.dir.writeFile(std.testing.io, .{ .sub_path = try std.mem.print(try a.alloc(u8, 100), "pf/media/arm64mac/libboink_{s}.dylib", .{p}), .data = "lib" ++ formats.mark });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "out/a", .data = "!<arch>\n" ++ marks[0] });
    var r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expect(r.library == null and r.missing == null and !has(&tmp, "out/assets"));
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "out/a", .data = "\xcf\xfa\xed\xfe" ++ marks[0] });
    r = try ship(a, std.testing.io, &t.env, t.o);
    try std.testing.expect(r.library != null);
    for ([_][]const u8{ "out/libboink_media.dylib", "out/libboink_packs.dylib", "out/licenses/boink-packs.md", "out/assets/x.pack" }) |p| try std.testing.expect(has(&tmp, p));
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

test "ship: a library of other pack formats stops, and is not put beside the program" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try TestTree.init(a, &tmp, true);
    try writeProgram(&tmp, packs_mark);
    // None at all (a library before this check), and the formats of another build.
    for ([_][]const u8{ "decoders", "boink:packs.formats=1.1,2.1;" }) |old| {
        try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "pf/media/x64glibc/libboink_packs.so", .data = old });
        const r = try ship(a, std.testing.io, &t.env, t.o);
        try std.testing.expect(std.mem.endsWith(u8, r.stale.?, "libboink_packs.so"));
        try std.testing.expect(!has(&tmp, "out/libboink_packs.so"));
    }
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
