//! The DVUI GPU host (`window-gpu`) of `boink build` and `boink dev`. A DVUI window program that
//! uses core `GpuDevice` (the mark of `open!` in the linked program) is built again on `gpu.roc`,
//! the platform beside `main.roc` whose host draws with wgpu-native, and gets wgpu-native beside
//! it, with the license list in `licenses/`. The release bundle has `gpu.roc`, `targets/T/libhost-gpu.a` and
//! `gpu/T/<library>` (scripts/release-dvui.sh). `.boink/<app>/dvui-gpu` records the choice, so
//! only the build where an app gains or loses the mark runs roc twice.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const stage = @import("stage.zig");
const macosgpu = @import("macosgpu.zig");
const noticesm = @import("notices.zig");

pub const mark = macosgpu.mark;
pub const notices = macosgpu.notices;

/// The GPU platform of the app's platform line `spec`: its `--replace-dep` and its directory.
pub const Platform = struct { dep: stage.Dep, dir: []const u8 };

pub fn platform(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app_dir: []const u8, spec: []const u8) !?Platform {
    var old = spec;
    var dir: []const u8 = undefined;
    if (stage.isUrl(spec)) {
        if (stage.urlPlatform(spec) != .dvui) return null;
        dir = try stage.cacheDir(a, env, stage.urlHash(spec) orelse return null) orelse return null;
    } else {
        const cwd = try std.process.currentPathAlloc(io, a);
        old = try std.fs.path.resolve(a, &.{ cwd, app_dir, spec });
        dir = std.fs.path.dirname(old) orelse return null;
    }
    const new = try std.fs.path.join(a, &.{ dir, "gpu.roc" });
    _ = Io.Dir.cwd().statFile(io, new, .{}) catch return null;
    return .{ .dep = .{ .old = old, .new = new }, .dir = dir };
}

/// The Roc target of the build: `--target=`, else the system boink runs on.
pub fn target(args: []const [:0]const u8) []const u8 {
    var t: []const u8 = switch (builtin.os.tag) {
        .windows => "x64mingw",
        .macos => "arm64mac",
        else => if (builtin.cpu.arch == .aarch64) "arm64glibc" else "x64glibc",
    };
    for (args) |x| if (std.mem.startsWith(u8, x, "--target=")) {
        t = x["--target=".len..];
    };
    return t;
}

pub fn library(t: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, t, "x64glibc") or std.mem.eql(u8, t, "arm64glibc")) return "libwgpu_native.so";
    if (std.mem.eql(u8, t, "x64mingw")) return "wgpu_native.dll";
    if (std.mem.eql(u8, t, "arm64mac")) return "libwgpu_native.dylib";
    return null;
}

/// Copy wgpu-native of target `t` and its license list from the platform `dir` into `to`. The
/// first missing file, or null.
pub fn place(a: std.mem.Allocator, io: Io, dir: []const u8, t: []const u8, to: []const u8) !?[]const u8 {
    const name = library(t) orelse return try std.fmt.allocPrint(a, "wgpu-native for the target {s}", .{t});
    const sources = [_][]const u8{ try std.fs.path.join(a, &.{ dir, "gpu", t, name }), try std.fs.path.join(a, &.{ dir, "gpu", notices }) };
    const cwd = Io.Dir.cwd();
    for (sources) |s| _ = cwd.statFile(io, s, .{}) catch return s;
    const dest = try std.fs.path.join(a, &.{ to, name });
    // A new file: a running program keeps the old one.
    cwd.deleteFile(io, dest) catch {};
    try cwd.copyFile(sources[0], cwd, dest, io, .{});
    try noticesm.place(a, io, sources[1], to, notices);
    return null;
}

pub const Options = struct {
    app: []const u8,
    spec: []const u8,
    /// roc's program path (`--output`, else the app's stem); `.exe` is tried too.
    exe: []const u8,
    target: []const u8,
};

pub const Result = struct {
    code: u8,
    /// The program that got wgpu-native beside it.
    placed: ?[]const u8 = null,
    /// The file that the platform does not have.
    missing: ?[]const u8 = null,
};

/// Build, on the GPU platform when the program has the mark. `runner.run(dep)` runs one build
/// (`dep`: the GPU platform's replacement, or null) and gives boink's exit code.
pub fn build(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, o: Options, runner: anytype) !Result {
    const app_dir = std.fs.path.dirname(o.app) orelse ".";
    const top = try std.fs.path.join(a, &.{ app_dir, ".boink" });
    const marker = try std.fs.path.join(a, &.{ top, std.fs.path.stem(o.app), "dvui-gpu" });
    const cwd = Io.Dir.cwd();
    const last = if (cwd.statFile(io, marker, .{})) |_| true else |_| false;
    var on: ?Platform = if (last) try platform(a, io, env, app_dir, o.spec) else null;
    var code = try runner.run(if (on) |p| p.dep else null);
    if (code != 0 and code != 2) return .{ .code = code };
    const exe = try program(a, io, o.exe) orelse return .{ .code = code };
    const data = cwd.readFileAlloc(io, exe, a, .limited(512 << 20)) catch return .{ .code = code };
    const uses = std.mem.indexOf(u8, data, mark) != null;
    // The choice was wrong: the app gained or lost the mark.
    if (uses != (on != null)) {
        const p = try platform(a, io, env, app_dir, o.spec);
        if (p != null) {
            on = if (uses) p else null;
            code = try runner.run(if (on) |x| x.dep else null);
            if (code != 0 and code != 2) return .{ .code = code };
        }
    }
    const p = on orelse {
        cwd.deleteFile(io, marker) catch {};
        return .{ .code = code };
    };
    try cwd.createDirPath(io, std.fs.path.dirname(marker).?);
    const ignore = try std.fs.path.join(a, &.{ top, ".gitignore" });
    if (cwd.statFile(io, ignore, .{})) |_| {} else |_| try cwd.writeFile(io, .{ .sub_path = ignore, .data = "*\n" });
    try cwd.writeFile(io, .{ .sub_path = marker, .data = "" });
    if (try place(a, io, p.dir, o.target, std.fs.path.dirname(exe) orelse ".")) |missing| return .{ .code = 1, .missing = missing };
    return .{ .code = code, .placed = exe };
}

fn program(a: std.mem.Allocator, io: Io, exe: []const u8) !?[]const u8 {
    const with = try std.fmt.allocPrint(a, "{s}.exe", .{exe});
    for ([_][]const u8{ exe, with }) |p| {
        _ = Io.Dir.cwd().statFile(io, p, .{}) catch continue;
        return p;
    }
    return null;
}

/// A platform directory and an app for the tests; `run` writes the program.
const Fake = struct {
    a: std.mem.Allocator,
    io: Io,
    exe: []const u8,
    uses: bool,
    code: u8 = 0,
    runs: std.ArrayList(bool) = .empty,

    fn run(f: *Fake, dep: ?stage.Dep) !u8 {
        try f.runs.append(f.a, dep != null);
        try Io.Dir.cwd().writeFile(f.io, .{ .sub_path = f.exe, .data = if (f.uses) "\x7fELF " ++ mark else "\x7fELF" });
        return f.code;
    }
};

const TestTree = struct { root: []const u8, opts: Options, env: std.process.Environ.Map };

fn testTree(a: std.mem.Allocator, tmp: *std.testing.TmpDir) !TestTree {
    const io = std.testing.io;
    for ([_][]const u8{ "pf/gpu/x64glibc", "app" }) |d| try tmp.dir.createDirPath(io, d);
    try tmp.dir.writeFile(io, .{ .sub_path = "pf/gpu.roc", .data = "platform" });
    try tmp.dir.writeFile(io, .{ .sub_path = "pf/gpu/x64glibc/libwgpu_native.so", .data = "w" });
    try tmp.dir.writeFile(io, .{ .sub_path = "pf/gpu/wgpu-native.md", .data = "n" });
    const root = try std.fs.path.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    return .{ .root = root, .env = .init(a), .opts = .{
        .app = try std.fs.path.join(a, &.{ root, "app", "a.roc" }),
        .spec = "../pf/main.roc",
        .exe = try std.fs.path.join(a, &.{ root, "app", "a" }),
        .target = "x64glibc",
    } };
}

test "build: the GPU platform when the program has the mark, one run while the choice holds" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try testTree(a, &tmp);
    var f: Fake = .{ .a = a, .io = io, .exe = t.opts.exe, .uses = true };

    // Gains the mark: plain, then the GPU platform, and wgpu-native beside the program.
    const first = try build(a, io, &t.env, t.opts, &f);
    try std.testing.expectEqualSlices(bool, &.{ false, true }, f.runs.items);
    try std.testing.expectEqualStrings(t.opts.exe, first.placed.?);
    _ = try tmp.dir.statFile(io, "app/libwgpu_native.so", .{});
    _ = try tmp.dir.statFile(io, "app/licenses/wgpu-native.md", .{});
    _ = try tmp.dir.statFile(io, "app/.boink/.gitignore", .{});

    // Keeps it: one run, on the GPU platform.
    f.runs = .empty;
    _ = try build(a, io, &t.env, t.opts, &f);
    try std.testing.expectEqualSlices(bool, &.{true}, f.runs.items);

    // Loses it: the GPU platform, then plain, and the next build starts plain.
    f.runs = .empty;
    f.uses = false;
    const lost = try build(a, io, &t.env, t.opts, &f);
    try std.testing.expectEqualSlices(bool, &.{ true, false }, f.runs.items);
    try std.testing.expect(lost.placed == null);
    f.runs = .empty;
    _ = try build(a, io, &t.env, t.opts, &f);
    try std.testing.expectEqualSlices(bool, &.{false}, f.runs.items);
}

test "build: roc's errors, a platform with no gpu.roc, and a bundle with no library" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var t = try testTree(a, &tmp);
    var f: Fake = .{ .a = a, .io = io, .exe = t.opts.exe, .uses = true, .code = 1 };
    try std.testing.expectEqual(@as(u8, 1), (try build(a, io, &t.env, t.opts, &f)).code);
    try std.testing.expectEqualSlices(bool, &.{false}, f.runs.items);

    // Warnings (roc exits 2) still build; the other target has no library here.
    f.code = 2;
    f.runs = .empty;
    var o = t.opts;
    o.target = "x64mingw";
    const r = try build(a, io, &t.env, o, &f);
    try std.testing.expectEqual(@as(u8, 1), r.code);
    try std.testing.expect(std.mem.endsWith(u8, r.missing.?, "wgpu_native.dll"));

    try tmp.dir.deleteFile(io, "pf/gpu.roc");
    f.runs = .empty;
    f.code = 0;
    const none = try build(a, io, &t.env, t.opts, &f);
    try std.testing.expectEqualSlices(bool, &.{false}, f.runs.items);
    try std.testing.expect(none.placed == null and none.code == 0);
}

test "platform: a URL of the DVUI platform only, from roc's cache" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "roc/packages/H");
    try tmp.dir.writeFile(io, .{ .sub_path = "roc/packages/H/gpu.roc", .data = "platform" });
    var env: std.process.Environ.Map = .init(a);
    try env.put("XDG_CACHE_HOME", try std.fs.path.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path }));
    const url = "https://h/r/roc-boink-dvui-platform-H.tar.zst";
    const p = (try platform(a, io, &env, ".", url)).?;
    try std.testing.expectEqualStrings(url, p.dep.old);
    try std.testing.expect(std.mem.endsWith(u8, p.dep.new, "H/gpu.roc"));
    try std.testing.expect(try platform(a, io, &env, ".", "https://h/r/roc-boink-blitz-H.tar.zst") == null);
}

test "target and library" {
    try std.testing.expectEqualStrings("x64mingw", target(&.{ "--opt=speed", "--target=x64mingw" }));
    try std.testing.expectEqualStrings("libwgpu_native.so", library("arm64glibc").?);
    try std.testing.expectEqualStrings("libwgpu_native.dylib", library("arm64mac").?);
    try std.testing.expect(library("wasm32") == null);
}
