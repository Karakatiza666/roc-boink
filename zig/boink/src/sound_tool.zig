//! Finds `boink-sound`, the Opus encoder for the sounds of asset packs (hostlib/opus/main.zig). It is a program of its
//! own, because it is as large as a third of boink and most apps have no sounds. boink runs only the file with the
//! `sha256` in hostlib/opus/pins.zon: the one beside boink, the one in the cache, or a download into the cache from the
//! release of this boink. A dev build runs the file beside it with any hash.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const build_info = @import("build_info");
const pins = @import("sound_pins");
const newm = @import("new.zig");
const runnerm = @import("runner.zig");
const stage = @import("stage.zig");

const is_dev = std.mem.eql(u8, build_info.version, "dev");
const machine = @tagName(builtin.cpu.arch) ++ "-" ++ @tagName(builtin.os.tag);
const exe = if (builtin.os.tag == .windows) ".exe" else "";
/// The file in a release, also its name in the cache.
const asset = "boink-sound-" ++ build_info.version ++ "-" ++ machine ++ exe;
/// Null: this machine has no `boink-sound`.
const pin: ?[]const u8 = if (@hasField(@TypeOf(pins), machine)) @field(pins, machine) else null;

pub const Finder = struct {
    a: std.mem.Allocator,
    io: Io,
    env: *const std.process.Environ.Map,
    /// For tests.
    pin: ?[]const u8 = pin,
    is_dev: bool = is_dev,
    beside: ?[]const u8 = null,
    found: ?[]const u8 = null,

    /// The `sha256` of the program that `path` finds, for the keys of its outputs. A release knows it without the
    /// file, so a build whose sounds are all in the store needs none.
    pub fn version(f: *Finder) ![]const u8 {
        if (f.is_dev) if (try runnerm.sha256Hex(f.a, f.io, try f.besidePath())) |hash| return hash;
        return f.pin orelse "";
    }

    pub const Result = union(enum) { path: []const u8, problem: []const u8 };

    pub fn path(f: *Finder) !Result {
        if (f.found) |p| return .{ .path = p };
        const got = try f.look();
        if (got == .path) f.found = got.path;
        return got;
    }

    fn besidePath(f: *Finder) ![]const u8 {
        if (f.beside) |p| return p;
        const boink = try std.process.executablePathAlloc(f.io, f.a);
        f.beside = try std.fs.path.join(f.a, &.{ std.fs.path.dirname(boink) orelse ".", "boink-sound" ++ exe });
        return f.beside.?;
    }

    fn look(f: *Finder) !Result {
        const beside = try f.besidePath();
        const beside_hash = try runnerm.sha256Hex(f.a, f.io, beside);
        if (beside_hash) |hash| if (f.is_dev or f.isPinned(hash)) return f.runnable(beside);
        const want = f.pin orelse return f.fail("boink needs the program `boink-sound` to encode sounds, and there is none for {s}. Build the app on another machine.", .{machine});
        const folder = try stage.toolsDir(f.a, f.env) orelse return f.fail("boink needs the program `boink-sound` to encode sounds, and it is not at {s}. boink cannot download it, because {s}.", .{ beside, stage.no_cache_dir });
        const cached = try std.fs.path.join(f.a, &.{ folder, try std.fmt.allocPrint(f.a, "boink-sound-{s}{s}", .{ want[0..16], exe }) });
        if (try runnerm.sha256Hex(f.a, f.io, cached)) |hash| if (f.isPinned(hash)) return f.runnable(cached);
        const why = why: {
            if (f.is_dev) break :why "This boink is a dev build, with no release to download it from. `zig build sound-tool` makes it";
            const base = f.env.get("BOINK_RELEASE_BASE") orelse newm.release_base;
            const url = try std.fmt.allocPrint(f.a, "{s}{s}{s}/" ++ asset, .{ base, if (std.mem.endsWith(u8, base, "/")) "" else "/", build_info.version });
            const bytes = switch (try newm.fetch(f.a, f.io, url, newm.localBase(base))) {
                .body => |bytes| bytes,
                .problem => |problem| break :why try std.fmt.allocPrint(f.a, "The download failed: {s}", .{problem}),
            };
            var sum: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(bytes, &sum, .{});
            const hash = try std.fmt.allocPrint(f.a, "{x}", .{&sum});
            if (!f.isPinned(hash)) break :why try std.fmt.allocPrint(f.a, "The file at {s} is another one, with the sha256 {s}", .{ url, hash });
            f.keep(folder, cached, bytes) catch |x| break :why try std.fmt.allocPrint(f.a, "boink cannot write it there: {s}", .{@errorName(x)});
            return .{ .path = cached };
        };
        return f.fail(
            \\boink needs the program `boink-sound` to encode sounds. {s}.{s}
            \\
            \\Without a network, get this file on another computer and put it at one of these two places:
            \\
            \\    from    {s}{s}/{s}
            \\    sha256  {s}
            \\    to      {s}
            \\    or      {s}
        , .{ why, if (beside_hash != null) " The file beside boink is of another version." else "", newm.release_base, build_info.version, asset, want, cached, beside });
    }

    /// A browser saves a file without the right to run it.
    fn runnable(f: *Finder, file: []const u8) !Result {
        if (builtin.os.tag != .windows and (try Io.Dir.cwd().statFile(f.io, file, .{})).permissions.toMode() & 0o111 == 0)
            Io.Dir.cwd().setFilePermissions(f.io, file, .executable_file, .{}) catch |e| return f.fail("boink cannot make {s} a program that it can run: {s}.", .{ file, @errorName(e) });
        return .{ .path = file };
    }

    fn isPinned(f: *const Finder, hash: []const u8) bool {
        return std.mem.eql(u8, hash, f.pin orelse return false);
    }

    fn fail(f: *Finder, comptime text: []const u8, args: anytype) !Result {
        return .{ .problem = try std.fmt.allocPrint(f.a, text, args) };
    }

    /// Two builds can do this at the same time.
    fn keep(f: *Finder, folder: []const u8, path_: []const u8, bytes: []const u8) !void {
        const cwd = Io.Dir.cwd();
        try cwd.createDirPath(f.io, folder);
        var random: [8]u8 = undefined;
        f.io.random(&random);
        const part = try std.fmt.allocPrint(f.a, "{s}.{x}", .{ path_, &random });
        errdefer cwd.deleteFile(f.io, part) catch {};
        try cwd.writeFile(f.io, .{ .sub_path = part, .data = bytes, .flags = .{ .permissions = .executable_file } });
        try cwd.rename(part, cwd, path_, f.io);
    }
};

// ---- tests ----

const testing = std.testing;

/// A folder with a place beside boink and a cache, for the program with the bytes `good`.
const Desk = struct {
    const good = "the program";
    arena: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    env: std.process.Environ.Map,
    top: []const u8,
    pin: []const u8,

    fn init(d: *Desk) !void {
        d.arena = .init(testing.allocator);
        const a = d.arena.allocator();
        d.tmp = testing.tmpDir(.{});
        d.top = try std.fs.path.join(a, &.{ ".zig-cache", "tmp", &d.tmp.sub_path });
        d.env = .init(a);
        try d.env.put("XDG_CACHE_HOME", try std.fs.path.join(a, &.{ d.top, "cache" }));
        // Nothing listens there.
        try d.env.put("BOINK_RELEASE_BASE", "http://127.0.0.1:1/");
        var sum: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(good, &sum, .{});
        d.pin = try std.fmt.allocPrint(a, "{x}", .{&sum});
    }

    fn deinit(d: *Desk) void {
        d.tmp.cleanup();
        d.arena.deinit();
    }

    fn finder(d: *Desk, dev: bool) !Finder {
        const a = d.arena.allocator();
        return .{ .a = a, .io = testing.io, .env = &d.env, .pin = d.pin, .is_dev = dev, .beside = try std.fs.path.join(a, &.{ d.top, "boink-sound" }) };
    }

    fn cached(d: *Desk) ![]const u8 {
        return std.fs.path.join(d.arena.allocator(), &.{ d.top, "cache", "boink", "tools", try std.mem.concat(d.arena.allocator(), u8, &.{ "boink-sound-", d.pin[0..16], exe }) });
    }
};

test "the program beside boink, then the one in the cache, and never one with another hash" {
    var d: Desk = undefined;
    try d.init();
    defer d.deinit();
    const cwd = Io.Dir.cwd();
    // Neither: the message names the file, its hash and both places.
    var none = try d.finder(false);
    const problem = (try none.path()).problem;
    for ([_][]const u8{ asset, d.pin, try d.cached(), none.beside.?, "check the network", newm.release_base }) |part| try testing.expect(std.mem.indexOf(u8, problem, part) != null);
    try testing.expectEqualStrings(d.pin, try none.version());
    // A damaged file in the cache counts as none.
    try none.keep(std.fs.path.dirname(try d.cached()).?, try d.cached(), "the pro");
    try testing.expect((try none.path()) == .problem);
    try none.keep(std.fs.path.dirname(try d.cached()).?, try d.cached(), Desk.good);
    try testing.expectEqualStrings(try d.cached(), (try none.path()).path);
    if (builtin.os.tag != .windows) try testing.expect((try cwd.statFile(testing.io, try d.cached(), .{})).permissions.toMode() & 0o111 != 0);
    // A file of another version beside boink.
    try cwd.writeFile(testing.io, .{ .sub_path = none.beside.?, .data = "another" });
    var other = try d.finder(false);
    try testing.expectEqualStrings(try d.cached(), (try other.path()).path);
    try cwd.deleteFile(testing.io, try d.cached());
    var alone = try d.finder(false);
    try testing.expect(std.mem.indexOf(u8, (try alone.path()).problem, "is of another version") != null);
    // A dev build runs it, and its hash is the one for the keys.
    var dev = try d.finder(true);
    try testing.expectEqualStrings(dev.beside.?, (try dev.path()).path);
    try testing.expect(!std.mem.eql(u8, d.pin, try dev.version()));
    try cwd.writeFile(testing.io, .{ .sub_path = none.beside.?, .data = Desk.good });
    var beside = try d.finder(false);
    try testing.expectEqualStrings(none.beside.?, (try beside.path()).path);
    if (builtin.os.tag != .windows) try testing.expect((try cwd.statFile(testing.io, none.beside.?, .{})).permissions.toMode() & 0o111 != 0);
}

test "a machine without a program, and a dev build without one" {
    var d: Desk = undefined;
    try d.init();
    defer d.deinit();
    var f = try d.finder(false);
    f.pin = null;
    try testing.expect(std.mem.indexOf(u8, (try f.path()).problem, "another machine") != null);
    var dev = try d.finder(true);
    try testing.expect(std.mem.indexOf(u8, (try dev.path()).problem, "zig build sound-tool") != null);
}
