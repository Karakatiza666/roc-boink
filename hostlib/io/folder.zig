//! The blocking work on a folder the user picked, and on an app file (design 0010, `Io`
//! kinds 190 to 198 of the macOS engine). `pool.zig` runs `run` on a worker thread.
//!
//! A path in a folder is relative, with `/` between the names, and no call may leave the
//! folder: `..`, a leading `/` and NUL are refused, and every symbolic link on the way must
//! lead to a place in the folder (`realpath`, then a prefix test). `root` is the folder's
//! real path, as `probe` gave it when the handle was made: a root that became a link to
//! another place is refused too. The test is made before the operation, so it does not stop
//! another process that swaps a directory for a link between the two.
//!
//! POSIX only (Windows answers 6).
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;
const pool = @import("pool.zig");

/// The errno of libc's `realpath` (the other calls here go through `os.sys`).
extern "c" fn realpath(path: [*:0]const u8, out: [*]u8) ?[*:0]u8;

pub const Op = enum {
    /// `rel` is not used: the real path of `root` (`text`), its size (`num`) and `file` or
    /// `folder` (`body`).
    probe,
    /// The entries of `root`: `KIND\tSIZE\tMODIFIED_MS\tNAME` and a NUL for each.
    list,
    /// The file or the folder at `rel`: `text` its real path, `num` its size.
    open_file,
    open_folder,
    /// Write `body` to the file at `rel`, atomically.
    write,
    /// Delete the file, the link or the empty folder at `rel`.
    delete,
    /// Make the folder at `rel`, with its missing parents.
    make,
    /// Write `body` to a new file `rel` (a name) in a new folder of the directory `root`:
    /// `text` its real path, `num` its size.
    make_file,
};

/// The answer, in the arena of the call. `status` as `pool.status`.
pub const Reply = struct { status: u16, num: u64 = 0, text: []const u8 = "", body: []const u8 = "" };

const escapes: Reply = .{ .status = pool.status.denied, .text = "the path leaves the folder" };
const bad_path: Reply = .{ .status = pool.status.denied, .text = "not a path in the folder" };

/// `tag` makes the names of temp files and of new folders unique in this process.
pub fn run(arena: std.mem.Allocator, op: Op, root: [:0]const u8, rel: []const u8, body: []const u8, tag: u64, cancel: ?*const std.atomic.Value(bool)) Reply {
    if (os.is_windows) return .{ .status = pool.status.failed, .text = "folders: not on Windows" };
    return runPosix(arena, op, root, rel, body, tag, cancel) catch |e| switch (e) {
        error.OutOfMemory => .{ .status = pool.status.failed, .text = "OutOfMemory" },
    };
}

const Error = error{OutOfMemory};

fn runPosix(arena: std.mem.Allocator, op: Op, root: [:0]const u8, rel: []const u8, body: []const u8, tag: u64, cancel: ?*const std.atomic.Value(bool)) Error!Reply {
    if (op == .make_file) return makeFile(arena, root, rel, body, tag, cancel);
    const real_root = switch (resolve(arena, root) catch |e| return e) {
        .path => |p| p,
        .failed => |r| return r,
    };
    if (op == .probe) return describe(real_root);
    if (!std.mem.eql(u8, real_root, root)) return escapes;
    if (op == .list) return list(arena, real_root);

    var names: std.ArrayList([]const u8) = .empty;
    if (rel.len == 0 or rel[0] == '/' or std.mem.indexOfScalar(u8, rel, 0) != null) return bad_path;
    var it = std.mem.tokenizeScalar(u8, rel, '/');
    while (it.next()) |name| {
        if (std.mem.eql(u8, name, "..")) return bad_path;
        if (!std.mem.eql(u8, name, ".")) try names.append(arena, name);
    }
    // The folder itself is no path in it.
    if (names.items.len == 0) return bad_path;

    switch (op) {
        .open_file, .open_folder => {
            const target = switch (try resolveIn(arena, real_root, try join(arena, real_root, names.items))) {
                .path => |p| p,
                .failed => |r| return r,
            };
            const found = describe(target);
            if (found.status != pool.status.ok) return found;
            const want = if (op == .open_file) "file" else "folder";
            if (!std.mem.eql(u8, found.body, want)) return .{ .status = pool.status.failed, .text = if (op == .open_file) "not a file" else "not a folder" };
            return found;
        },
        .make => {
            var at = real_root;
            for (names.items) |name| {
                const next = try join(arena, at, &.{name});
                const made = sys.mkdirat(sys.AT.FDCWD, next.ptr, 0o755);
                if (sys.errno(made) != .SUCCESS and sys.errno(made) != .EXIST) return errnoReply(sys.errno(made));
                at = switch (try resolveIn(arena, real_root, next)) {
                    .path => |p| p,
                    .failed => |r| return r,
                };
                if (kindOf(at, true) != .dir) return .{ .status = pool.status.failed, .text = "not a folder" };
            }
            return .{ .status = pool.status.ok };
        },
        .write, .delete => {
            var parent = real_root;
            if (names.items.len > 1) {
                parent = switch (try resolveIn(arena, real_root, try join(arena, real_root, names.items[0 .. names.items.len - 1]))) {
                    .path => |p| p,
                    .failed => |r| return r,
                };
            }
            var target = try join(arena, parent, names.items[names.items.len - 1 ..]);
            if (op == .delete) {
                // A link is deleted itself, wherever it points.
                const flags: u32 = switch (kindOf(target, false) orelse return .{ .status = pool.status.not_found }) {
                    .dir => sys.AT.REMOVEDIR,
                    else => 0,
                };
                const gone = sys.unlinkat(sys.AT.FDCWD, target.ptr, flags);
                if (sys.errno(gone) != .SUCCESS) return errnoReply(sys.errno(gone));
                return .{ .status = pool.status.ok };
            }
            // A link to a file in the folder is written through; one that leads out is
            // refused. A broken link is replaced by the rename.
            if (kindOf(target, false) == .link) switch (try resolve(arena, target)) {
                .path => |p| {
                    if (!within(p, real_root)) return escapes;
                    target = p;
                },
                .failed => {},
            };
            return switch (pool.writeAtomic(target, tag, body, "", cancel)) {
                .ok => |n| .{ .status = pool.status.ok, .num = n },
                .canceled => .{ .status = pool.status.canceled },
                .failed => |e| errnoReply(e),
                .name_too_long => .{ .status = pool.status.failed, .text = "NameTooLong" },
            };
        },
        .probe, .list, .make_file => unreachable,
    }
}

fn makeFile(arena: std.mem.Allocator, base: [:0]const u8, name: []const u8, body: []const u8, tag: u64, cancel: ?*const std.atomic.Value(bool)) Error!Reply {
    if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..") or
        std.mem.indexOfScalar(u8, name, '/') != null or std.mem.indexOfScalar(u8, name, 0) != null)
        return .{ .status = pool.status.denied, .text = "not a file name" };
    // A folder for each file, so two files of one name do not meet.
    const dir = try std.fmt.allocPrintSentinel(arena, "{s}/{d}-{d}", .{ base, os.monoNs(), tag }, 0);
    if (pool.mkdirAll(dir)) |e| return errnoReply(e);
    const path = try join(arena, dir, &.{name});
    switch (pool.writeAtomic(path, tag, body, "", cancel)) {
        .ok => {},
        .canceled => return .{ .status = pool.status.canceled },
        .failed => |e| return errnoReply(e),
        .name_too_long => return .{ .status = pool.status.failed, .text = "NameTooLong" },
    }
    return switch (try resolve(arena, path)) {
        .path => |p| describe(p),
        .failed => |r| r,
    };
}

fn list(arena: std.mem.Allocator, root: [:0]const u8) Error!Reply {
    const rc = sys.openat(sys.AT.FDCWD, root.ptr, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
    if (sys.errno(rc) != .SUCCESS) return errnoReply(sys.errno(rc));
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    var names: std.ArrayList([:0]const u8) = .empty;
    var it: os.DirIter = .init(fd);
    while (it.next()) |name| {
        if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
        if (std.mem.indexOf(u8, name, ".boink-tmp-") != null) continue;
        try names.append(arena, try arena.dupeSentinel(u8, name, 0));
    }
    if (it.err != .SUCCESS) return errnoReply(it.err);
    std.mem.sort([:0]const u8, names.items, {}, struct {
        fn lt(_: void, a: [:0]const u8, b: [:0]const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.lt);
    var out: std.ArrayList(u8) = .empty;
    var count: u64 = 0;
    for (names.items) |name| {
        var st: os.Stat = undefined;
        if (sys.errno(os.statAt(fd, name.ptr, false, &st)) != .SUCCESS) continue;
        if (st.kind == .link) {
            // A link that leads out of the folder, or nowhere, is not listed.
            const target = switch (try resolveIn(arena, root, try join(arena, root, &.{name}))) {
                .path => |p| p,
                .failed => continue,
            };
            if (sys.errno(os.statAt(sys.AT.FDCWD, target.ptr, true, &st)) != .SUCCESS) continue;
        }
        const kind = switch (st.kind) {
            .file => "file",
            .dir => "folder",
            .link, .other => continue,
        };
        // An i64: the digits of a wider number need a libcall that the app does not link.
        const modified_ms: i64 = @intCast(@divFloor(st.mtime_ns, std.time.ns_per_ms));
        try out.print(arena, "{s}\t{d}\t{d}\t{s}\x00", .{ kind, st.size, modified_ms, name });
        count += 1;
    }
    return .{ .status = pool.status.ok, .num = count, .body = out.items };
}

/// The kind of the thing at `path` (`follow`: of the target of a link), or null.
fn kindOf(path: [:0]const u8, follow: bool) ?@FieldType(os.Stat, "kind") {
    var st: os.Stat = undefined;
    if (sys.errno(os.statAt(sys.AT.FDCWD, path.ptr, follow, &st)) != .SUCCESS) return null;
    return st.kind;
}

/// The reply of `probe`, for a real path.
fn describe(path: [:0]const u8) Reply {
    var st: os.Stat = undefined;
    const rc = os.statAt(sys.AT.FDCWD, path.ptr, true, &st);
    if (sys.errno(rc) != .SUCCESS) return errnoReply(sys.errno(rc));
    const kind = switch (st.kind) {
        .file => "file",
        .dir => "folder",
        .link, .other => return .{ .status = pool.status.failed, .text = "not a file or a folder" },
    };
    return .{ .status = pool.status.ok, .num = st.size, .text = path, .body = kind };
}

const Resolved = union(enum) { path: [:0]const u8, failed: Reply };

/// The real path of `path`, with every link followed.
fn resolve(arena: std.mem.Allocator, path: [:0]const u8) Error!Resolved {
    var buf: [4096]u8 = undefined;
    const real = realpath(path.ptr, &buf) orelse return .{ .failed = errnoReply(@fromBackingInt(@intCast(std.c._errno().*))) };
    return .{ .path = try arena.dupeSentinel(u8, std.mem.span(real), 0) };
}

/// `resolve`, refused when the real path is not `root` or in it.
fn resolveIn(arena: std.mem.Allocator, root: []const u8, path: [:0]const u8) Error!Resolved {
    const found = try resolve(arena, path);
    if (found == .path and !within(found.path, root)) return .{ .failed = escapes };
    return found;
}

fn within(path: []const u8, root: []const u8) bool {
    if (!std.mem.startsWith(u8, path, root)) return false;
    return path.len == root.len or path[root.len] == '/' or std.mem.eql(u8, root, "/");
}

fn join(arena: std.mem.Allocator, dir: []const u8, names: []const []const u8) Error![:0]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, dir);
    for (names) |name| {
        if (out.items.len == 0 or out.items[out.items.len - 1] != '/') try out.append(arena, '/');
        try out.appendSlice(arena, name);
    }
    return out.toOwnedSliceSentinel(arena, 0);
}

fn errnoReply(e: sys.E) Reply {
    return switch (e) {
        .NOENT, .NOTDIR => .{ .status = pool.status.not_found },
        .ACCES, .PERM, .ROFS => .{ .status = pool.status.denied, .text = "the system refuses" },
        else => .{ .status = pool.status.failed, .text = @tagName(e) },
    };
}

// ---------------------------------------------------------------- tests

const testing = std.testing;

/// A folder `in` with `a.txt`, `sub/b.txt` and links, beside a folder `out` with `secret`.
const Fixture = struct {
    arena: std.heap.ArenaAllocator = .init(testing.allocator),
    tmp: std.testing.TmpDir,
    root: [:0]const u8 = "",
    outside: [:0]const u8 = "",
    tag: u64 = 0,

    fn init() !Fixture {
        var f: Fixture = .{ .tmp = testing.tmpDir(.{}) };
        const d = f.tmp.dir;
        try d.createDirPath(testing.io, "in/sub");
        try d.createDirPath(testing.io, "out");
        try d.writeFile(testing.io, .{ .sub_path = "in/a.txt", .data = "alpha" });
        try d.writeFile(testing.io, .{ .sub_path = "in/sub/b.txt", .data = "beta" });
        try d.writeFile(testing.io, .{ .sub_path = "out/secret", .data = "secret" });
        try d.symLink(testing.io, "../out", "in/out-dir", .{ .is_directory = true });
        try d.symLink(testing.io, "../out/secret", "in/out-file", .{});
        try d.symLink(testing.io, "sub/b.txt", "in/inner", .{});
        try d.symLink(testing.io, "nowhere", "in/broken", .{});
        const a = f.arena.allocator();
        f.root = try d.realPathFileAlloc(testing.io, "in", a);
        f.outside = try d.realPathFileAlloc(testing.io, "out", a);
        return f;
    }

    fn deinit(f: *Fixture) void {
        f.tmp.cleanup();
        f.arena.deinit();
    }

    fn call(f: *Fixture, op: Op, rel: []const u8, body: []const u8) Reply {
        f.tag += 1;
        return run(f.arena.allocator(), op, f.root, rel, body, f.tag, null);
    }

    fn read(f: *Fixture, path: []const u8) ![]u8 {
        return f.tmp.dir.readFileAlloc(testing.io, path, f.arena.allocator(), .limited(1 << 16));
    }
};

test "list: files and folders by name; links that leave the folder or lead nowhere are left out" {
    if (os.is_windows) return error.SkipZigTest;
    var f = try Fixture.init();
    defer f.deinit();
    const got = f.call(.list, "", "");
    try testing.expectEqual(pool.status.ok, got.status);
    var names: std.ArrayList(u8) = .empty;
    var records = std.mem.tokenizeScalar(u8, got.body, 0);
    while (records.next()) |r| {
        var fields = std.mem.splitScalar(u8, r, '\t');
        const kind = fields.next().?;
        const size = fields.next().?;
        _ = fields.next();
        const name = fields.next().?;
        try names.print(f.arena.allocator(), "{s} {s} {s};", .{ kind, name, if (std.mem.eql(u8, kind, "file")) size else "-" });
    }
    try testing.expectEqualStrings("file a.txt 5;file inner 4;folder sub -;", names.items);
}

test "no call leaves the folder through a path or a link" {
    if (os.is_windows) return error.SkipZigTest;
    var f = try Fixture.init();
    defer f.deinit();
    const denied = pool.status.denied;
    for ([_][]const u8{ "", ".", "..", "../out/secret", "sub/../../out", "/etc/passwd", "a\x00b" }) |p| {
        for ([_]Op{ .open_file, .open_folder, .write, .delete, .make }) |op| {
            try testing.expectEqual(denied, f.call(op, p, "x").status);
        }
    }
    try testing.expectEqual(denied, f.call(.open_file, "out-file", "").status);
    try testing.expectEqual(denied, f.call(.open_file, "out-dir/secret", "").status);
    try testing.expectEqual(denied, f.call(.open_folder, "out-dir", "").status);
    try testing.expectEqual(denied, f.call(.write, "out-file", "x").status);
    try testing.expectEqual(denied, f.call(.write, "out-dir/new", "x").status);
    try testing.expectEqual(denied, f.call(.delete, "out-dir/secret", "").status);
    try testing.expectEqual(denied, f.call(.make, "out-dir/new", "").status);
    try testing.expectEqualStrings("secret", try f.read("out/secret"));
    try testing.expectError(error.FileNotFound, f.tmp.dir.access(testing.io, "out/new", .{}));
    // The link itself goes; its target stays.
    try testing.expectEqual(pool.status.ok, f.call(.delete, "out-file", "").status);
    try testing.expectEqualStrings("secret", try f.read("out/secret"));
}

test "a folder that became a link to another place is refused" {
    if (os.is_windows) return error.SkipZigTest;
    var f = try Fixture.init();
    defer f.deinit();
    try f.tmp.dir.rename("in", f.tmp.dir, "moved", testing.io);
    try testing.expectEqual(pool.status.not_found, f.call(.list, "", "").status);
    try f.tmp.dir.symLink(testing.io, "out", "in", .{ .is_directory = true });
    try testing.expectEqual(pool.status.denied, f.call(.list, "", "").status);
    try testing.expectEqual(pool.status.denied, f.call(.open_file, "secret", "").status);
}

test "open, write, make and delete in the folder" {
    if (os.is_windows) return error.SkipZigTest;
    var f = try Fixture.init();
    defer f.deinit();
    const ok = pool.status.ok;
    const inner = f.call(.open_file, "inner", "");
    try testing.expectEqual(ok, inner.status);
    try testing.expect(std.mem.endsWith(u8, inner.text, "/in/sub/b.txt"));
    try testing.expectEqual(@as(u64, 4), inner.num);
    try testing.expectEqual(ok, f.call(.open_folder, "./sub/", "").status);
    try testing.expectEqual(pool.status.failed, f.call(.open_file, "sub", "").status);
    try testing.expectEqual(pool.status.failed, f.call(.open_folder, "a.txt", "").status);
    try testing.expectEqual(pool.status.not_found, f.call(.open_file, "no", "").status);

    try testing.expectEqual(ok, f.call(.write, "sub/new", "one").status);
    try testing.expectEqual(ok, f.call(.write, "sub/new", "two").status);
    try testing.expectEqualStrings("two", try f.read("in/sub/new"));
    try testing.expectEqual(pool.status.not_found, f.call(.write, "no/new", "x").status);
    // Through a link that stays inside; a broken link is replaced.
    try testing.expectEqual(ok, f.call(.write, "inner", "gamma").status);
    try testing.expectEqualStrings("gamma", try f.read("in/sub/b.txt"));
    try testing.expectEqual(ok, f.call(.write, "broken", "fresh").status);
    try testing.expectEqualStrings("fresh", try f.read("in/broken"));

    // A canceled write keeps the old file.
    var cancel: std.atomic.Value(bool) = .init(true);
    const canceled = run(f.arena.allocator(), .write, f.root, "a.txt", "new", 99, &cancel);
    try testing.expectEqual(pool.status.canceled, canceled.status);
    try testing.expectEqualStrings("alpha", try f.read("in/a.txt"));

    try testing.expectEqual(ok, f.call(.make, "x/y", "").status);
    try testing.expectEqual(ok, f.call(.make, "x/y", "").status);
    try testing.expectEqual(pool.status.failed, f.call(.make, "a.txt/z", "").status);
    // Only an empty folder goes.
    try testing.expectEqual(pool.status.failed, f.call(.delete, "x", "").status);
    try testing.expectEqual(ok, f.call(.delete, "x/y", "").status);
    try testing.expectEqual(ok, f.call(.delete, "x", "").status);
    try testing.expectEqual(pool.status.not_found, f.call(.delete, "x", "").status);
}

test "make_file: a new real file for each call; no path as a name" {
    if (os.is_windows) return error.SkipZigTest;
    var f = try Fixture.init();
    defer f.deinit();
    const one = f.call(.make_file, "r.txt", "one");
    const two = f.call(.make_file, "r.txt", "two");
    try testing.expectEqual(pool.status.ok, one.status);
    try testing.expectEqual(@as(u64, 3), two.num);
    try testing.expect(!std.mem.eql(u8, one.text, two.text));
    try testing.expect(std.mem.endsWith(u8, one.text, "/r.txt"));
    for ([_][]const u8{ "", ".", "..", "a/b", "a\x00" }) |name| {
        try testing.expectEqual(pool.status.denied, f.call(.make_file, name, "x").status);
    }
}
