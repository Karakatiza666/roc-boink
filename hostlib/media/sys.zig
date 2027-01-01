//! The threads, clocks and files that hostlib/media takes from the system. Functions of libc and
//! kernel32 have their names here, because the static libraries for Android and iOS are built with no
//! libc headers. All paths are UTF-8 with `/`.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;

pub const windows = builtin.os.tag == .windows;
const darwin = builtin.os.tag.isDarwin();
const win = std.os.windows;
const ns_per_s = std.time.ns_per_s;
const ns_per_ms = std.time.ns_per_ms;

// ---------------------------------------------------------------- standard error

extern fn write(fd: c_int, buf: [*]const u8, n: usize) isize;
extern fn _write(fd: c_int, buf: [*]const u8, n: c_uint) c_int;

/// A line for the log of the program. The libraries have no `std.debug` output.
pub fn warn(line: []const u8) void {
    _ = if (windows) _write(2, line.ptr, @intCast(line.len)) else write(2, line.ptr, line.len);
}

// ---------------------------------------------------------------- memory

extern fn malloc(n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;
extern fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;

/// The C heap, for alignments up to 16. The C decoders and every thread use it.
pub const heap: Allocator = .{ .ptr = undefined, .vtable = &.{
    .alloc = struct {
        fn f(_: *anyopaque, n: usize, a: std.mem.Alignment, _: usize) ?[*]u8 {
            if (a.toByteUnits() > 16) return null;
            return @ptrCast(malloc(n));
        }
    }.f,
    .resize = Allocator.noResize,
    .remap = struct {
        fn f(_: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, _: usize) ?[*]u8 {
            if (a.toByteUnits() > 16) return null;
            return @ptrCast(realloc(m.ptr, n));
        }
    }.f,
    .free = struct {
        fn f(_: *anyopaque, m: []u8, _: std.mem.Alignment, _: usize) void {
            free(m.ptr);
        }
    }.f,
} };

// ---------------------------------------------------------------- threads and clocks

const posix = struct {
    const pthread_t = std.c.pthread_t;
    extern fn pthread_mutex_lock(m: *std.c.pthread_mutex_t) c_int;
    extern fn pthread_mutex_unlock(m: *std.c.pthread_mutex_t) c_int;
    extern fn pthread_cond_wait(cv: *std.c.pthread_cond_t, m: *std.c.pthread_mutex_t) c_int;
    extern fn pthread_cond_broadcast(cv: *std.c.pthread_cond_t) c_int;
    extern fn pthread_cond_timedwait(cv: *std.c.pthread_cond_t, m: *std.c.pthread_mutex_t, until: *const std.c.timespec) c_int;
    extern fn pthread_cond_timedwait_relative_np(cv: *std.c.pthread_cond_t, m: *std.c.pthread_mutex_t, wait: *const std.c.timespec) c_int;
    extern fn pthread_create(t: *pthread_t, attr: ?*const anyopaque, f: *const fn (?*anyopaque) callconv(.c) ?*anyopaque, arg: ?*anyopaque) c_int;
    extern fn pthread_join(t: pthread_t, ret: ?*?*anyopaque) c_int;
    extern fn clock_gettime(clock: c_int, t: *std.c.timespec) c_int;
    extern fn nanosleep(t: *const std.c.timespec, rest: ?*std.c.timespec) c_int;
    // Of all systems but Darwin.
    extern fn pthread_condattr_init(a: *CondAttr) c_int;
    extern fn pthread_condattr_setclock(a: *CondAttr, clock: c_int) c_int;
    extern fn pthread_cond_init(cv: *std.c.pthread_cond_t, a: ?*const CondAttr) c_int;
    // At least as large as that of each libc: 8 bytes in bionic, 4 in glibc and musl.
    const CondAttr = extern struct { words: [4]u64 = @splat(0) };

    const realtime = 0;
    // Darwin: CLOCK_UPTIME_RAW, which stands while the machine sleeps, as CLOCK_MONOTONIC of Linux does.
    const monotonic = if (darwin) 8 else 1;

    fn now(clock: c_int) u64 {
        var t: std.c.timespec = undefined;
        _ = clock_gettime(clock, &t);
        return @as(u64, @intCast(t.sec)) * ns_per_s + @as(u64, @intCast(t.nsec));
    }

    fn timespec(ns: u64) std.c.timespec {
        return .{ .sec = @intCast(ns / ns_per_s), .nsec = @intCast(ns % ns_per_s) };
    }
};

const k32 = struct {
    extern "kernel32" fn AcquireSRWLockExclusive(l: *?*anyopaque) callconv(.winapi) void;
    extern "kernel32" fn ReleaseSRWLockExclusive(l: *?*anyopaque) callconv(.winapi) void;
    extern "kernel32" fn SleepConditionVariableSRW(cv: *?*anyopaque, l: *?*anyopaque, ms: u32, flags: u32) callconv(.winapi) i32;
    extern "kernel32" fn WakeAllConditionVariable(cv: *?*anyopaque) callconv(.winapi) void;
    extern "kernel32" fn QueryPerformanceCounter(n: *i64) callconv(.winapi) i32;
    extern "kernel32" fn QueryPerformanceFrequency(f: *i64) callconv(.winapi) i32;
    extern "kernel32" fn GetSystemTimeAsFileTime(t: *[2]u32) callconv(.winapi) void;
    extern "kernel32" fn GetCurrentProcessId() callconv(.winapi) u32;
    extern "kernel32" fn Sleep(ms: u32) callconv(.winapi) void;
    extern "kernel32" fn CreateFileW(path: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disposition: u32, flags: u32, template: ?win.HANDLE) callconv(.winapi) win.HANDLE;
    extern "kernel32" fn ReadFile(h: win.HANDLE, buf: [*]u8, len: u32, got: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn WriteFile(h: win.HANDLE, buf: [*]const u8, len: u32, done: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn FlushFileBuffers(h: win.HANDLE) callconv(.winapi) i32;
    extern "kernel32" fn GetFileSizeEx(h: win.HANDLE, size: *i64) callconv(.winapi) i32;
    extern "kernel32" fn CloseHandle(h: win.HANDLE) callconv(.winapi) i32;
    extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, sa: ?*anyopaque) callconv(.winapi) i32;
    extern "kernel32" fn DeleteFileW(path: [*:0]const u16) callconv(.winapi) i32;
    extern "kernel32" fn MoveFileExW(from: [*:0]const u16, to: [*:0]const u16, flags: u32) callconv(.winapi) i32;
    extern "kernel32" fn FindFirstFileW(path: [*:0]const u16, data: *FindData) callconv(.winapi) win.HANDLE;
    extern "kernel32" fn FindNextFileW(h: win.HANDLE, data: *FindData) callconv(.winapi) i32;
    extern "kernel32" fn FindClose(h: win.HANDLE) callconv(.winapi) i32;

    const FindData = extern struct { attributes: u32, times: [6]u32, size: [2]u32, reserved: [2]u32, name: [260]u16, alternate: [14]u16 };
    const Overlapped = extern struct { internal: usize = 0, internal_high: usize = 0, offset: u32, offset_high: u32, event: ?win.HANDLE = null };
};

/// A clock that does not jump, in ns.
pub fn nowNs() u64 {
    if (!windows) return posix.now(posix.monotonic);
    var count: i64 = 0;
    var per_s: i64 = 1;
    _ = k32.QueryPerformanceCounter(&count);
    _ = k32.QueryPerformanceFrequency(&per_s);
    return @intCast(@divTrunc(@as(i128, count) * ns_per_s, per_s));
}

/// Milliseconds since 1970, UTC.
pub fn dateMs() u64 {
    if (!windows) return posix.now(posix.realtime) / ns_per_ms;
    var t: [2]u32 = undefined;
    k32.GetSystemTimeAsFileTime(&t);
    // 100 ns units since 1601.
    return ((@as(u64, t[1]) << 32 | t[0]) - 116444736000000000) / 10_000;
}

pub fn sleepMs(ms: u32) void {
    if (windows) return k32.Sleep(ms);
    _ = posix.nanosleep(&posix.timespec(@as(u64, ms) * ns_per_ms), null);
}

pub const Thread = struct {
    t: if (windows) std.Thread else posix.pthread_t,

    pub fn spawn(comptime T: type, comptime run: fn (*T) void, arg: *T) error{ThreadSpawn}!Thread {
        if (windows) return .{ .t = std.Thread.spawn(.{}, run, .{arg}) catch return error.ThreadSpawn };
        const entry = struct {
            fn f(p: ?*anyopaque) callconv(.c) ?*anyopaque {
                run(@ptrCast(@alignCast(p.?)));
                return null;
            }
        }.f;
        var t: posix.pthread_t = undefined;
        if (posix.pthread_create(&t, null, entry, arg) != 0) return error.ThreadSpawn;
        return .{ .t = t };
    }

    pub fn join(t: Thread) void {
        if (windows) t.t.join() else _ = posix.pthread_join(t.t, null);
    }
};

pub const Lock = struct {
    m: if (windows) ?*anyopaque else std.c.pthread_mutex_t = if (windows) null else std.c.PTHREAD_MUTEX_INITIALIZER,

    pub fn lock(l: *Lock) void {
        if (windows) k32.AcquireSRWLockExclusive(&l.m) else _ = posix.pthread_mutex_lock(&l.m);
    }

    pub fn unlock(l: *Lock) void {
        if (windows) k32.ReleaseSRWLockExclusive(&l.m) else _ = posix.pthread_mutex_unlock(&l.m);
    }
};

pub const Cond = struct {
    cv: if (windows) ?*anyopaque else std.c.pthread_cond_t,

    /// In place, because a condition variable must not move.
    pub fn init(c: *Cond) void {
        c.cv = if (windows) null else .{};
        if (windows or darwin) return;
        // `timedWait` counts on a clock that does not jump.
        var attr: posix.CondAttr = .{};
        _ = posix.pthread_condattr_init(&attr);
        _ = posix.pthread_condattr_setclock(&attr, posix.monotonic);
        _ = posix.pthread_cond_init(&c.cv, &attr);
    }

    pub fn wait(c: *Cond, l: *Lock) void {
        if (windows) _ = k32.SleepConditionVariableSRW(&c.cv, &l.m, 0xFFFFFFFF, 0) else _ = posix.pthread_cond_wait(&c.cv, &l.m);
    }

    pub fn timedWait(c: *Cond, l: *Lock, ms: u32) void {
        const ns = @as(u64, ms) * ns_per_ms;
        if (windows) {
            _ = k32.SleepConditionVariableSRW(&c.cv, &l.m, ms, 0);
        } else if (darwin) {
            _ = posix.pthread_cond_timedwait_relative_np(&c.cv, &l.m, &posix.timespec(ns));
        } else _ = posix.pthread_cond_timedwait(&c.cv, &l.m, &posix.timespec(nowNs() + ns));
    }

    pub fn broadcast(c: *Cond) void {
        if (windows) k32.WakeAllConditionVariable(&c.cv) else _ = posix.pthread_cond_broadcast(&c.cv);
    }
};

// ---------------------------------------------------------------- files

pub const FileError = error{ OutOfMemory, NotFound, Exists, NoSpace, NoAccess, Busy, Failed };

const libc = struct {
    extern fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern fn close(fd: c_int) c_int;
    extern fn pread(fd: c_int, buf: [*]u8, n: usize, off: i64) isize;
    extern fn write(fd: c_int, buf: [*]const u8, n: usize) isize;
    extern fn lseek(fd: c_int, off: i64, whence: c_int) i64;
    extern fn fsync(fd: c_int) c_int;
    extern fn fcntl(fd: c_int, cmd: c_int, ...) c_int;
    extern fn flock(fd: c_int, op: c_int) c_int;
    extern fn rename(from: [*:0]const u8, to: [*:0]const u8) c_int;
    extern fn unlink(path: [*:0]const u8) c_int;
    extern fn mkdir(path: [*:0]const u8, mode: c_uint) c_int;
    extern fn getpid() c_int;
    extern fn __error() *c_int; // Darwin
    extern fn __errno_location() *c_int; // glibc, musl
    extern fn __errno() *c_int; // bionic

    const O_WRONLY = 1;
    const O_CREAT = if (darwin) 0x200 else 0o100;
    const O_EXCL = if (darwin) 0x800 else 0o200;
    const O_CLOEXEC = if (darwin) 0x1000000 else 0o2000000;
    const F_FULLFSYNC = 51;
    const LOCK_EX_NB = 2 | 4;
};

/// The error of the last call that failed.
fn lastError() FileError {
    if (windows) return switch (@backingInt(win.GetLastError())) {
        2, 3 => error.NotFound,
        5, 19 => error.NoAccess, // access denied, write protected
        8, 14 => error.OutOfMemory,
        32, 33 => error.Busy, // sharing and lock violation
        39, 112, 1295 => error.NoSpace, // the disk is full, twice, and the quota
        80, 183 => error.Exists,
        else => error.Failed,
    };
    const e = if (darwin) libc.__error().* else if (builtin.abi.isAndroid()) libc.__errno().* else libc.__errno_location().*;
    const wouldblock = if (darwin) 35 else 11;
    const quota = if (darwin) 69 else 122;
    if (e == wouldblock) return error.Busy;
    if (e == quota) return error.NoSpace;
    return switch (e) {
        2, 20, 21 => error.NotFound, // ENOENT, ENOTDIR, EISDIR
        12 => error.OutOfMemory,
        1, 13, 30 => error.NoAccess, // EPERM, EACCES, EROFS
        17 => error.Exists,
        28 => error.NoSpace,
        else => error.Failed,
    };
}

const WidePath = [4096:0]u16;

fn wide(path: []const u8, out: *WidePath) FileError![*:0]const u16 {
    if (path.len >= out.len) return error.Failed;
    const n = win.wtf8ToWtf16Le(out, path) catch return error.Failed;
    out[n] = 0;
    std.mem.replaceScalar(u16, out[0..n], '/', '\\');
    return out[0..n :0].ptr;
}

const Path = [4096:0]u8;

fn terminated(path: []const u8, out: *Path) FileError![*:0]const u8 {
    if (path.len >= out.len or std.mem.findScalar(u8, path, 0) != null) return error.Failed;
    @memcpy(out[0..path.len], path);
    out[path.len] = 0;
    return out[0..path.len :0].ptr;
}

pub const File = struct {
    fd: if (windows) win.HANDLE else c_int,

    /// A file to read. A folder is `NotFound`.
    pub fn open(path: []const u8) FileError!File {
        if (windows) {
            var buf: WidePath = undefined;
            // Shared with a rename and a delete, so a save that is read can be replaced.
            const h = k32.CreateFileW(try wide(path, &buf), 0x80000000, 7, null, 3, 0x80, null);
            if (h == win.INVALID_HANDLE_VALUE) {
                const e = lastError();
                return if (e == error.NoAccess and isFolder(path)) error.NotFound else e;
            }
            return .{ .fd = h };
        }
        var buf: Path = undefined;
        const fd = libc.open(try terminated(path, &buf), libc.O_CLOEXEC);
        if (fd < 0) return lastError();
        const f: File = .{ .fd = fd };
        errdefer f.close();
        var byte: [1]u8 = undefined;
        _ = try f.readAt(&byte, 0);
        return f;
    }

    /// A new file to write. `Exists` when the name is taken. While it is open, `removeUnused` of any
    /// process keeps it. On Windows no other open works.
    pub fn create(path: []const u8) FileError!File {
        if (windows) {
            var buf: WidePath = undefined;
            const h = k32.CreateFileW(try wide(path, &buf), 0x40000000, 0, null, 1, 0x80, null);
            return if (h == win.INVALID_HANDLE_VALUE) lastError() else .{ .fd = h };
        }
        var buf: Path = undefined;
        const fd = libc.open(try terminated(path, &buf), libc.O_WRONLY | libc.O_CREAT | libc.O_EXCL | libc.O_CLOEXEC, @as(c_uint, 0o600));
        if (fd < 0) return lastError();
        const f: File = .{ .fd = fd };
        // Some file systems have no locks. `removeUnused` keeps all files there.
        if (libc.flock(fd, libc.LOCK_EX_NB) != 0 and lastError() == error.Busy) {
            f.close();
            return error.Exists;
        }
        return f;
    }

    pub fn close(f: File) void {
        if (windows) _ = k32.CloseHandle(f.fd) else _ = libc.close(f.fd);
    }

    pub fn size(f: File) FileError!u64 {
        var n: i64 = 0;
        if (windows) {
            if (k32.GetFileSizeEx(f.fd, &n) == 0) return lastError();
        } else {
            n = libc.lseek(f.fd, 0, 2);
            if (n < 0) return lastError();
        }
        return @intCast(n);
    }

    /// Read until `out` is full or the file ends. Returns the number of bytes.
    pub fn readAt(f: File, out: []u8, at: u64) FileError!usize {
        var got: usize = 0;
        while (got < out.len) {
            const rest = out[got..][0..@min(out.len - got, 1 << 30)];
            const from = at + got;
            const n: usize = if (windows) n: {
                var o: k32.Overlapped = .{ .offset = @truncate(from), .offset_high = @truncate(from >> 32) };
                var n: u32 = 0;
                if (k32.ReadFile(f.fd, rest.ptr, @intCast(rest.len), &n, &o) == 0 and @backingInt(win.GetLastError()) != 38) return lastError();
                break :n n;
            } else n: {
                const n = libc.pread(f.fd, rest.ptr, rest.len, @intCast(from));
                if (n < 0) return lastError();
                break :n @intCast(n);
            };
            if (n == 0) break;
            got += n;
        }
        return got;
    }

    pub fn write(f: File, bytes: []const u8) FileError!void {
        var at: usize = 0;
        while (at < bytes.len) {
            const rest = bytes[at..][0..@min(bytes.len - at, 1 << 30)];
            if (windows) {
                var n: u32 = 0;
                if (k32.WriteFile(f.fd, rest.ptr, @intCast(rest.len), &n, null) == 0) return lastError();
                at += n;
            } else {
                const n = libc.write(f.fd, rest.ptr, rest.len);
                if (n <= 0) return lastError();
                at += @intCast(n);
            }
        }
    }

    /// Return when the bytes are on the disk.
    pub fn sync(f: File) FileError!void {
        if (windows) return if (k32.FlushFileBuffers(f.fd) == 0) lastError();
        // `fsync` of Darwin leaves the bytes in the cache of the disk. Some disks refuse the other call.
        if (darwin and libc.fcntl(f.fd, libc.F_FULLFSYNC) == 0) return;
        if (libc.fsync(f.fd) != 0) return lastError();
    }
};

/// Give the file at `from` the name `to`, in place of a file that has it.
pub fn rename(from: []const u8, to: []const u8) FileError!void {
    if (windows) {
        var a: WidePath = undefined;
        var b: WidePath = undefined;
        // MOVEFILE_REPLACE_EXISTING, MOVEFILE_WRITE_THROUGH
        return if (k32.MoveFileExW(try wide(from, &a), try wide(to, &b), 1 | 8) == 0) lastError();
    }
    var a: Path = undefined;
    var b: Path = undefined;
    if (libc.rename(try terminated(from, &a), try terminated(to, &b)) != 0) return lastError();
}

pub fn remove(path: []const u8) FileError!void {
    if (windows) {
        var buf: WidePath = undefined;
        return if (k32.DeleteFileW(try wide(path, &buf)) == 0) lastError();
    }
    var buf: Path = undefined;
    if (libc.unlink(try terminated(path, &buf)) != 0) return lastError();
}

/// Remove a file of `File.create` that nobody has open, such as that of a killed process.
pub fn removeUnused(path: []const u8) void {
    // Windows refuses to delete an open file.
    if (windows) return remove(path) catch {};
    var buf: Path = undefined;
    const fd = libc.open(terminated(path, &buf) catch return, libc.O_CLOEXEC);
    if (fd < 0) return;
    if (libc.flock(fd, libc.LOCK_EX_NB) == 0) remove(path) catch {};
    _ = libc.close(fd);
}

/// Return when the names in a folder are on the disk. Windows writes them in `rename`.
pub fn syncFolder(path: []const u8) FileError!void {
    if (windows) return;
    var buf: Path = undefined;
    const fd = libc.open(try terminated(path, &buf), libc.O_CLOEXEC);
    if (fd < 0) return lastError();
    defer _ = libc.close(fd);
    // EINVAL: this file system cannot sync a folder.
    if (libc.fsync(fd) != 0 and lastError() != error.Failed) return lastError();
}

fn makeFolder(path: []const u8) FileError!void {
    if (windows) {
        var buf: WidePath = undefined;
        return if (k32.CreateDirectoryW(try wide(path, &buf), null) == 0) lastError();
    }
    var buf: Path = undefined;
    if (libc.mkdir(try terminated(path, &buf), 0o700) != 0) return lastError();
}

/// Make the folder and each missing one above it.
pub fn makeFolders(path: []const u8) FileError!void {
    if (isFolder(path)) return;
    for (path, 0..) |c, i| {
        // A folder above that exists can refuse the call in several ways. The last call tells.
        if (i > 0 and (c == '/' or (windows and c == '\\'))) makeFolder(path[0..i]) catch {};
    }
    makeFolder(path) catch |e| if (e != error.Exists) return e;
}

pub fn isFolder(path: []const u8) bool {
    var it = Names.open(path) catch return false;
    it.close();
    return true;
}

pub fn processId() u32 {
    return if (windows) k32.GetCurrentProcessId() else @bitCast(libc.getpid());
}

/// The names in a folder.
pub const Names = struct {
    dir: if (windows) win.HANDLE else *std.c.DIR,
    data: if (windows) k32.FindData else void = undefined,
    first: bool = true,
    buf: [3 * 260]u8 = undefined,

    pub fn open(path: []const u8) FileError!Names {
        if (windows) {
            var with_star: Path = undefined;
            const all = std.fmt.bufPrint(&with_star, "{s}/*", .{path}) catch return error.Failed;
            var buf: WidePath = undefined;
            var n: Names = .{ .dir = undefined };
            n.dir = k32.FindFirstFileW(try wide(all, &buf), &n.data);
            return if (n.dir == win.INVALID_HANDLE_VALUE) lastError() else n;
        }
        var buf: Path = undefined;
        return .{ .dir = std.c.opendir(try terminated(path, &buf)) orelse return lastError() };
    }

    /// The next name, valid until the next call.
    pub fn next(n: *Names) ?[]const u8 {
        if (windows) {
            if (!n.first and k32.FindNextFileW(n.dir, &n.data) == 0) return null;
            n.first = false;
            const len = std.unicode.wtf16LeToWtf8(&n.buf, std.mem.sliceTo(&n.data.name, 0));
            return n.buf[0..len];
        }
        const entry = std.c.readdir(n.dir) orelse return null;
        return std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&entry.name)), 0);
    }

    pub fn close(n: *Names) void {
        if (windows) _ = k32.FindClose(n.dir) else _ = std.c.closedir(n.dir);
    }
};

test "a condition variable waits for the given time" {
    var l: Lock = .{};
    var c: Cond = undefined;
    c.init();
    l.lock();
    defer l.unlock();
    const start = nowNs();
    c.timedWait(&l, 30);
    const ms = (nowNs() - start) / ns_per_ms;
    try std.testing.expect(ms >= 29 and ms < 2000);
}

test "date is after 2026" {
    try std.testing.expect(dateMs() > 1_760_000_000_000);
}
