//! File watches (`File.watch!`, kinds 33 and 34; DESIGN.md "Batch 3C"): one inotify fd
//! and one thread for every watch of the app, started at the first watch.
//!
//! A watch of a directory reports its entries by name; a watch of a file watches the
//! file's directory and keeps only that name, so an editor's atomic save (a temp file
//! renamed over the file) is one `modified`, not the end of the watch. Each watch keeps
//! the names it knows (listed when it starts), so a name that appears is `created`
//! (also when it appears by a rename, as an atomic write of a new file does), a known
//! name written or renamed over is `modified`, and a name that goes is `removed`.
//!
//! **Polling fallback.** When the system has no inotify instance left (`EMFILE`: the
//! per-user limit, 128 by default, is used up by other programs) the thread lists each
//! watched directory every `POLL_MS` and reports the differences (size, mtime, inode)
//! with the same meaning; changes between two polls are merged.
//!
//! Changes queue per watch (at most `MAX_QUEUED`, then one `overflow`; a change equal to
//! the last queued one is dropped). `next` is a receive-type wait: with nothing queued the
//! waiter is kept and the thread posts `ready` (200) when a change comes, so a canceled
//! wait loses nothing. `remove` (the scope ended) drops the watch.
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;
const completion = @import("hostio").completion;
const Waiter = completion.Waiter;

pub const MAX_QUEUED = 256;
pub const POLL_MS = 100;

pub const Change = struct { kind: u8, name: []u8 };

const Stamp = struct { size: u64, mtime_ns: i128, ino: u64 };
const Names = std.StringHashMapUnmanaged(Stamp);

const W = struct {
    id: u64,
    wd: i32,
    /// The watched directory (polling lists it).
    dir: [:0]u8,
    /// Only this entry of the directory (a file watch); "" all.
    only: []u8,
    known: Names = .empty,
    changes: std.ArrayList(Change) = .empty,
    overflow: bool = false,
    waiter: ?Waiter = null,
};

pub const Next = union(enum) { change: Change, overflow, wait, gone };

pub const Watcher = struct {
    gpa: std.mem.Allocator,
    queue: *completion.Queue,
    /// -1: the polling fallback (always on macOS: no inotify).
    ifd: i32,
    efd: os.EventFd,
    thread: std.Thread,
    lock: completion.Lock = .{},
    watches: std.ArrayList(*W) = .empty,
    stopping: bool = false,

    pub fn init(w: *Watcher, gpa: std.mem.Allocator, queue: *completion.Queue) !void {
        const ifd: i32 = if (os.is_linux) blk: {
            const irc = sys.inotify_init1(sys.IN.CLOEXEC | sys.IN.NONBLOCK);
            break :blk if (sys.errno(irc) == .SUCCESS) @intCast(irc) else -1;
        } else -1;
        errdefer if (ifd >= 0) {
            _ = sys.close(ifd);
        };
        var efd = try os.EventFd.init();
        errdefer efd.deinit();
        w.* = .{ .gpa = gpa, .queue = queue, .ifd = ifd, .efd = efd, .thread = undefined };
        w.thread = try std.Thread.spawn(.{ .stack_size = 1 << 20 }, threadMain, .{w});
    }

    /// True when the watches poll (no inotify instance was available).
    pub fn polling(w: *const Watcher) bool {
        return w.ifd < 0;
    }

    pub fn deinit(w: *Watcher) void {
        w.lock.lock();
        w.stopping = true;
        w.lock.unlock();
        w.efd.signal();
        w.thread.join();
        for (w.watches.items) |x| freeW(w.gpa, x);
        w.watches.deinit(w.gpa);
        if (w.ifd >= 0) _ = sys.close(w.ifd);
        w.efd.deinit();
    }

    /// Watch `path` (a directory, or a file through its directory). The kernel's errno on
    /// failure (`NOENT`, `ACCES`, ...), null when it watches.
    pub fn add(w: *Watcher, id: u64, path: [:0]const u8) ?sys.E {
        var st: os.Stat = undefined;
        const src = os.statAt(sys.AT.FDCWD, path.ptr, true, &st);
        if (sys.errno(src) != .SUCCESS) return sys.errno(src);
        const is_dir = st.kind == .dir;
        var only: []const u8 = "";
        var dir: []const u8 = path;
        if (!is_dir) {
            const slash = std.mem.lastIndexOfScalar(u8, path, '/');
            only = if (slash) |s| path[s + 1 ..] else path;
            dir = if (slash) |s| (if (s == 0) "/" else path[0..s]) else ".";
        }
        const x = w.gpa.create(W) catch return .NOMEM;
        x.* = .{ .id = id, .wd = -1, .dir = w.gpa.dupeSentinel(u8, dir, 0) catch return .NOMEM, .only = w.gpa.dupe(u8, only) catch return .NOMEM };
        if (os.is_linux and w.ifd >= 0) {
            const mask = sys.IN.CREATE | sys.IN.CLOSE_WRITE | sys.IN.MOVED_TO | sys.IN.DELETE | sys.IN.MOVED_FROM;
            const rc = sys.inotify_add_watch(w.ifd, x.dir.ptr, mask | sys.IN.MASK_ADD);
            if (sys.errno(rc) != .SUCCESS) {
                freeW(w.gpa, x);
                return sys.errno(rc);
            }
            x.wd = @intCast(rc);
        }
        // The names it knows now (polling compares against them).
        scan(w.gpa, x, &x.known) catch {};
        w.lock.lock();
        defer w.lock.unlock();
        w.watches.append(w.gpa, x) catch return .NOMEM;
        return null;
    }

    /// Drop a watch (the inotify watch goes when no other watch uses its directory).
    pub fn remove(w: *Watcher, id: u64) void {
        w.lock.lock();
        defer w.lock.unlock();
        for (w.watches.items, 0..) |x, n| if (x.id == id) {
            _ = w.watches.swapRemove(n);
            if (os.is_linux and x.wd >= 0) {
                var shared = false;
                for (w.watches.items) |y| if (y.wd == x.wd) {
                    shared = true;
                };
                if (!shared) _ = sys.inotify_rm_watch(w.ifd, x.wd);
            }
            freeW(w.gpa, x);
            return;
        };
    }

    /// The next change (its name is owned by the caller), or wait.
    pub fn next(w: *Watcher, id: u64, waiter: Waiter) Next {
        w.lock.lock();
        defer w.lock.unlock();
        for (w.watches.items) |x| if (x.id == id) {
            if (x.changes.items.len > 0) return .{ .change = x.changes.orderedRemove(0) };
            if (x.overflow) {
                x.overflow = false;
                return .overflow;
            }
            x.waiter = waiter;
            return .wait;
        };
        return .gone;
    }

    pub fn dropWaiter(w: *Watcher, id: u64) void {
        w.lock.lock();
        defer w.lock.unlock();
        for (w.watches.items) |x| if (x.id == id) {
            x.waiter = null;
        };
    }

    fn freeNames(gpa: std.mem.Allocator, names: *Names) void {
        var it = names.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        names.deinit(gpa);
    }

    fn freeW(gpa: std.mem.Allocator, x: *W) void {
        for (x.changes.items) |c| gpa.free(c.name);
        x.changes.deinit(gpa);
        freeNames(gpa, &x.known);
        gpa.free(x.dir);
        gpa.free(x.only);
        gpa.destroy(x);
    }

    /// The entries of `x.dir` (only `x.only` when set) with their stamps.
    fn scan(gpa: std.mem.Allocator, x: *const W, out: *Names) !void {
        const rc = sys.openat(sys.AT.FDCWD, x.dir.ptr, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
        if (sys.errno(rc) != .SUCCESS) return error.CannotList;
        const fd: i32 = @intCast(rc);
        defer _ = sys.close(fd);
        var it: os.DirIter = .init(fd);
        while (it.next()) |name| {
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            if (std.mem.indexOf(u8, name, ".boink-tmp-") != null) continue;
            if (x.only.len > 0 and !std.mem.eql(u8, x.only, name)) continue;
            var st: os.Stat = undefined;
            const src = os.statAt(fd, name.ptr, false, &st);
            const stamp: Stamp = if (sys.errno(src) == .SUCCESS) .{ .size = st.size, .mtime_ns = st.mtime_ns, .ino = st.ino } else .{ .size = 0, .mtime_ns = 0, .ino = 0 };
            const key = try gpa.dupe(u8, name);
            const gop = out.getOrPut(gpa, key) catch |e| {
                gpa.free(key);
                return e;
            };
            if (gop.found_existing) gpa.free(key);
            gop.value_ptr.* = stamp;
        }
    }

    fn threadMain(w: *Watcher) void {
        var buf: [16 * 1024]u8 align(8) = undefined;
        while (true) {
            var fds = [_]sys.pollfd{
                .{ .fd = w.efd.fd, .events = sys.POLL.IN, .revents = 0 },
                .{ .fd = w.ifd, .events = sys.POLL.IN, .revents = 0 },
            };
            _ = sys.poll(&fds, 2, if (w.ifd < 0) POLL_MS else -1);
            w.lock.lock();
            const stop = w.stopping;
            w.lock.unlock();
            if (stop) return;
            if (!os.is_linux or w.ifd < 0) {
                w.pollAll();
                continue;
            }
            if (fds[1].revents == 0) continue;
            const n = sys.read(w.ifd, &buf, buf.len);
            if (sys.errno(n) != .SUCCESS or n == 0) continue;
            w.lock.lock();
            var at: usize = 0;
            while (at + @sizeOf(sys.inotify_event) <= n) {
                const ev: *align(1) const sys.inotify_event = @ptrCast(&buf[at]);
                const name_ptr: [*]const u8 = @ptrCast(&buf[at + @sizeOf(sys.inotify_event)]);
                const name = std.mem.sliceTo(name_ptr[0..ev.len], 0);
                at += @sizeOf(sys.inotify_event) + ev.len;
                if (ev.mask & sys.IN.Q_OVERFLOW != 0) {
                    for (w.watches.items) |x| w.push(x, null, 0);
                    continue;
                }
                const removed = ev.mask & (sys.IN.DELETE | sys.IN.MOVED_FROM) != 0;
                const written = ev.mask & (sys.IN.CREATE | sys.IN.CLOSE_WRITE | sys.IN.MOVED_TO) != 0;
                if (!removed and !written) continue;
                if (std.mem.indexOf(u8, name, ".boink-tmp-") != null) continue;
                for (w.watches.items) |x| {
                    if (x.wd != ev.wd) continue;
                    if (x.only.len > 0 and !std.mem.eql(u8, x.only, name)) continue;
                    if (removed) {
                        if (x.known.fetchRemove(name)) |kv| w.gpa.free(kv.key);
                        w.push(x, name, 'r');
                    } else if (x.known.contains(name)) {
                        w.push(x, name, 'm');
                    } else {
                        const key = w.gpa.dupe(u8, name) catch continue;
                        x.known.put(w.gpa, key, .{ .size = 0, .mtime_ns = 0, .ino = 0 }) catch w.gpa.free(key);
                        w.push(x, name, 'c');
                    }
                }
            }
            w.lock.unlock();
        }
    }

    /// The polling fallback: list each watched directory, report the differences.
    fn pollAll(w: *Watcher) void {
        w.lock.lock();
        defer w.lock.unlock();
        for (w.watches.items) |x| {
            var now: Names = .empty;
            scan(w.gpa, x, &now) catch {
                freeNames(w.gpa, &now);
                continue;
            };
            // Sorted by name, so the changes of one poll come in a stable order.
            var names: std.ArrayList([]const u8) = .empty;
            defer names.deinit(w.gpa);
            var it = now.iterator();
            while (it.next()) |e| names.append(w.gpa, e.key_ptr.*) catch {};
            var kit = x.known.keyIterator();
            while (kit.next()) |k| if (!now.contains(k.*)) names.append(w.gpa, k.*) catch {};
            std.mem.sort([]const u8, names.items, {}, struct {
                fn lt(_: void, a: []const u8, b: []const u8) bool {
                    return std.mem.order(u8, a, b) == .lt;
                }
            }.lt);
            for (names.items) |nm| {
                const old = x.known.get(nm);
                const new = now.get(nm);
                if (old == null and new != null) w.push(x, nm, 'c') else if (old != null and new == null) w.push(x, nm, 'r') else if (old != null and new != null and !std.meta.eql(old.?, new.?)) w.push(x, nm, 'm');
            }
            freeNames(w.gpa, &x.known);
            x.known = now;
        }
    }

    /// Under `lock`. `name` null: an overflow.
    fn push(w: *Watcher, x: *W, name: ?[]const u8, kind: u8) void {
        if (name) |nm| {
            const dup = if (x.changes.items.len > 0) blk: {
                const last = x.changes.items[x.changes.items.len - 1];
                break :blk last.kind == kind and std.mem.eql(u8, last.name, nm);
            } else false;
            if (!dup) {
                if (x.changes.items.len >= MAX_QUEUED) x.overflow = true else {
                    const copy = w.gpa.dupe(u8, nm) catch return;
                    x.changes.append(w.gpa, .{ .kind = kind, .name = copy }) catch w.gpa.free(copy);
                }
            }
        } else x.overflow = true;
        if (x.waiter) |wt| {
            x.waiter = null;
            w.queue.postOrStatus(wt, completion.status.ready, 0, "", "");
        }
    }
};
