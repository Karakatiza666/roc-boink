//! Exclusive sections of a native host (`io.exclusive!`, call kinds 78 and 79, ST10), shared by
//! the DVUI host and the macOS engine adapter (`Store.Locks`). A hold is a name this process
//! keeps. With a lock directory it is an open file `<dir>/<name>.lock` under an advisory `flock`
//! (`LOCK_EX | LOCK_NB`): another process of the app finds it busy, and so does a second open
//! of the file in this process, as `flock` belongs to the open file description. With no
//! directory (the simulation, a spec host) the hold is its name only.
//!
//! The host owns the waiting and the ownership: a task that finds the name `.busy` sleeps on
//! its scheduler (a cancel ends the wait at once, and the loop never blocks in `flock`), and
//! it ends the hold (`release`) when the task's scope ends or kind 79 comes, so a task that
//! ends or is canceled while it holds leaves no lock behind; a process that dies drops its
//! descriptors, which frees the file locks.
const std = @import("std");
const builtin = @import("builtin");

// libc, declared by name (the macOS library does not link libc by name). Windows: the lock
// file is opened with no sharing (`store.winc`), so a second open, here or in another process,
// fails with a sharing violation as a second `flock` would.
const windows = builtin.os.tag == .windows;
const winc = @import("store.zig").winc;
const close = if (windows) winc.close else libc.close;
const mkdir = if (windows) winc.mkdir else libc.mkdir;
const libc = struct {
    extern fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern fn close(fd: c_int) c_int;
    extern fn flock(fd: c_int, op: c_int) c_int;
    extern fn mkdir(path: [*:0]const u8, mode: c_uint) c_int;
    extern fn __error() *c_int; // macOS and iOS
    extern fn __errno_location() *c_int; // Linux (glibc, musl)
    extern fn __errno() *c_int; // Android (bionic)
};

// Darwin (macOS and iOS): the same libSystem flag and errno values.
const darwin = builtin.os.tag.isDarwin();
const android = builtin.abi.isAndroid();
const O_RDWR: c_int = 2;
const O_CREAT: c_int = if (darwin) 0x200 else 0o100;
const O_CLOEXEC: c_int = if (darwin) 0x1000000 else 0o2000000;
const LOCK_EX: c_int = 2;
const LOCK_NB: c_int = 4;
const LOCK_UN: c_int = 8;
/// EWOULDBLOCK, the one failure of a non-blocking `flock` that means "held" (the value differs by system).
const EWOULDBLOCK: c_int = if (darwin) 35 else 11;

fn errno() c_int {
    return if (darwin) libc.__error().* else if (android) libc.__errno().* else libc.__errno_location().*;
}

/// How long a task that waits sleeps between two tries, in milliseconds.
pub const POLL_MS: u64 = 10;

pub const Take = union(enum) {
    /// The hold's number.
    held: u64,
    /// Another task or process holds the name.
    busy,
    /// The same task holds the name: waiting would never end.
    nested,
    /// Why the lock file could not be taken.
    failed: []const u8,
};

const Hold = struct { id: u64, name: []u8, task: u64, fd: c_int };

/// Unlock, then close: a forked child holds the file open until its exec, so a close alone keeps the lock.
fn unlockClose(fd: c_int) void {
    if (fd < 0) return;
    if (!windows) _ = libc.flock(fd, LOCK_UN);
    _ = close(fd);
}

const Locks = @This();

gpa: std.mem.Allocator,
holds: std.ArrayList(Hold) = .empty,
next: u64 = 1,

pub fn init(gpa: std.mem.Allocator) Locks {
    return .{ .gpa = gpa };
}

/// Ends every hold (a host that ends; the unit tests).
pub fn deinit(l: *Locks) void {
    for (l.holds.items) |h| {
        unlockClose(h.fd);
        l.gpa.free(h.name);
    }
    l.holds.deinit(l.gpa);
}

/// The lock file of `name` in `dir`: letters, digits, `.`, `_` and `-` as they are, any other
/// byte as `%XX` (the empty name as `%`), so no name leaves the directory or meets another's.
pub fn path(gpa: std.mem.Allocator, dir: []const u8, name: []const u8) std.mem.Allocator.Error![:0]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, dir);
    try out.append(gpa, '/');
    if (name.len == 0) try out.append(gpa, '%');
    for (name) |b| {
        if (std.ascii.isAlphanumeric(b) or b == '.' or b == '_' or b == '-') {
            try out.append(gpa, b);
        } else {
            var hex: [3]u8 = undefined;
            _ = std.fmt.bufPrint(&hex, "%{X:0>2}", .{b}) catch unreachable;
            try out.appendSlice(gpa, &hex);
        }
    }
    try out.appendSlice(gpa, ".lock");
    return out.toOwnedSliceSentinel(gpa, 0);
}

/// Make `dir` and each missing parent (0755). A level that exists, or that cannot be made, is
/// passed over: the `open` of the lock file then gives the failure.
fn makeDirs(dir: [:0]u8) void {
    var k: usize = 1;
    while (k < dir.len) : (k += 1) {
        const sep = dir[k];
        if (sep != '/' and !(windows and sep == '\\')) continue;
        dir[k] = 0;
        _ = mkdir(dir.ptr, 0o755);
        dir[k] = sep;
    }
    _ = mkdir(dir.ptr, 0o755);
}

/// Take `name` for `task` if it is free. `dir` is the lock directory (a real host) or null.
pub fn tryTake(l: *Locks, dir: ?[]const u8, task: u64, name: []const u8) Take {
    for (l.holds.items) |h| {
        if (std.mem.eql(u8, h.name, name)) return if (h.task == task) .nested else .busy;
    }
    var fd: c_int = -1;
    if (dir) |d| {
        const p = path(l.gpa, d, name) catch return .{ .failed = "out of memory" };
        defer l.gpa.free(p);
        // The directory and its parents may be new (the macOS host's
        // `Application Support/<app>` exists only once something wrote there): each missing level
        // is made, as `mkdir -p` does.
        const dz = l.gpa.dupeSentinel(u8, d, 0) catch return .{ .failed = "out of memory" };
        defer l.gpa.free(dz);
        makeDirs(dz);
        if (windows) {
            fd = winc.openAs(p.ptr, true);
            if (fd < 0) return if (winc.last_error == winc.sharing_violation) .busy else .{ .failed = "cannot open the lock file" };
        } else {
            fd = libc.open(p.ptr, O_RDWR | O_CREAT | O_CLOEXEC, @as(c_uint, 0o644));
            if (fd < 0) return .{ .failed = "cannot open the lock file" };
            if (libc.flock(fd, LOCK_EX | LOCK_NB) != 0) {
                _ = close(fd);
                return if (errno() == EWOULDBLOCK) .busy else .{ .failed = "cannot lock the lock file" };
            }
        }
    }
    const copy = l.gpa.dupe(u8, name) catch {
        unlockClose(fd);
        return .{ .failed = "out of memory" };
    };
    const id = l.next;
    l.holds.append(l.gpa, .{ .id = id, .name = copy, .task = task, .fd = fd }) catch {
        unlockClose(fd);
        l.gpa.free(copy);
        return .{ .failed = "out of memory" };
    };
    l.next += 1;
    return .{ .held = id };
}

/// End every hold of `task` (a host with no scopes: the task's end). The number of holds ended.
pub fn releaseTask(l: *Locks, task: u64) usize {
    var n: usize = 0;
    var k: usize = 0;
    while (k < l.holds.items.len) {
        if (l.holds.items[k].task != task) {
            k += 1;
            continue;
        }
        const h = l.holds.swapRemove(k);
        unlockClose(h.fd);
        l.gpa.free(h.name);
        n += 1;
    }
    return n;
}

/// End hold `id` (its file is unlocked and closed). False when there is no such hold.
pub fn release(l: *Locks, id: u64) bool {
    for (l.holds.items, 0..) |h, n| {
        if (h.id != id) continue;
        unlockClose(h.fd);
        l.gpa.free(h.name);
        _ = l.holds.swapRemove(n);
        return true;
    }
    return false;
}

test "names stay in the directory" {
    const p = try path(std.testing.allocator, "/d", "a/b");
    defer std.testing.allocator.free(p);
    try std.testing.expectEqualStrings("/d/a%2Fb.lock", p);
    const e = try path(std.testing.allocator, "/d", "");
    defer std.testing.allocator.free(e);
    try std.testing.expectEqualStrings("/d/%.lock", e);
}

test "two opens of one lock file exclude each other, and a released hold frees it" {
    const root = std.mem.span(std.c.getenv("TMPDIR") orelse "/home/george/dev/.tmp-unused");
    var dirbuf: [512]u8 = undefined;
    const dir = try std.fmt.bufPrint(&dirbuf, "{s}/boink-locks-test-{d}", .{ root, std.c.getpid() });
    var l = init(std.testing.allocator);
    defer l.deinit();
    const a = l.tryTake(dir, 1, "n").held;
    try std.testing.expect(l.tryTake(dir, 2, "n") == .busy);
    try std.testing.expect(l.tryTake(dir, 1, "n") == .nested);
    // Another table (another process, as far as the file goes) finds the file locked too.
    var other = init(std.testing.allocator);
    defer other.deinit();
    try std.testing.expect(other.tryTake(dir, 9, "n") == .busy);
    try std.testing.expect(l.release(a));
    try std.testing.expect(!l.release(a));
    // The released hold is unlocked: any task takes it now.
    const b = other.tryTake(dir, 9, "n").held;
    try std.testing.expect(other.release(b));
}

test "release, releaseTask and deinit free the lock while a copy of the descriptor lives" {
    if (windows) return error.SkipZigTest;
    const root = std.mem.span(std.c.getenv("TMPDIR") orelse "/home/george/dev/.tmp-unused");
    var dirbuf: [512]u8 = undefined;
    const dir = try std.fmt.bufPrint(&dirbuf, "{s}/boink-locks-copy-{d}", .{ root, std.c.getpid() });
    var other = init(std.testing.allocator);
    defer other.deinit();
    for (0..3) |way| {
        var l = init(std.testing.allocator);
        var ended = false;
        defer if (!ended) l.deinit();
        const a = l.tryTake(dir, 1, "n").held;
        // A child of another thread holds such a copy from its fork to its exec.
        const copy = std.c.dup(l.holds.items[0].fd);
        try std.testing.expect(copy >= 0);
        defer _ = close(copy);
        switch (way) {
            0 => try std.testing.expect(l.release(a)),
            1 => try std.testing.expectEqual(@as(usize, 1), l.releaseTask(1)),
            else => {
                l.deinit();
                ended = true;
            },
        }
        const b = other.tryTake(dir, 9, "n");
        try std.testing.expect(b == .held);
        try std.testing.expect(other.release(b.held));
    }
}

test "a lock directory whose parents are missing is made (MS9: the macOS Application Support/<app>)" {
    const root = std.mem.span(std.c.getenv("TMPDIR") orelse "/home/george/dev/.tmp-unused");
    var dirbuf: [512]u8 = undefined;
    const dir = try std.fmt.bufPrint(&dirbuf, "{s}/boink-locks-deep-{d}/app/boink-locks", .{ root, std.c.getpid() });
    var l = init(std.testing.allocator);
    defer l.deinit();
    const a = l.tryTake(dir, 1, "k").held;
    try std.testing.expect(l.release(a));
}

test "a table with no directory holds names only" {
    var l = init(std.testing.allocator);
    defer l.deinit();
    const a = l.tryTake(null, 7, "sim").held;
    try std.testing.expect(l.tryTake(null, 8, "sim") == .busy);
    try std.testing.expect(l.release(a));
    try std.testing.expect(l.tryTake(null, 8, "sim") == .held);
}
