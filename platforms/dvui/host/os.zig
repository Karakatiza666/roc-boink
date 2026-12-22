//! The OS layer of the DVUI host (docs/DVUI_PARITY_DESIGN.md 8): every call of the host to
//! the operating system goes through this file.
//!
//! | Part | Linux | macOS (Darwin) | Windows |
//! |---|---|---|---|
//! | `sys`: raw POSIX calls (fds, files, pipes, poll, sockets, fork and exec, signals) | `std.os.linux` (the kernel's calls, no libc) | `darwin`: the same functions over libSystem, with the same form (a `usize` result that `errno` decodes) | none (row DV19 gives each caller a Windows branch) |
//! | Clocks and sleep (`monoNs`, `wallClock`, `sleepNs`) | `clock_gettime`, `nanosleep` | the same through libSystem | `RtlQueryPerformanceCounter`, `RtlGetSystemTimePrecise`, `NtDelayExecution` |
//! | Futex (`futexWait`, `futexWake`) | `futex` | `__ulock_wait2`, `__ulock_wake` | `RtlWaitOnAddress`, `RtlWakeAddressSingle`/`All` (`WaitOnAddress`) |
//! | Stderr, exit (`writeStderr`, `exitNow`) | `write(2)`, `exit_group` | `write(2)`, `_exit` | `WriteFile` of the PEB's stderr handle, `NtTerminateProcess` |
//! | Wake fd (`EventFd`) | `eventfd` | a pipe (`fd` reads, `wfd` writes) | |
//! | Stat, directory entries (`statAt`, `DirIter`) | `statx`, `getdents64` | `fstatat`, `__getdirentries64` | |
//! | Process (`selfExe`, `exitNow`, `closeFrom`, `pidfdOpen`, `onSignal`) | `/proc/self/exe`, `exit_group`, `close_range`, `pidfd_open` | `_NSGetExecutablePath`, `_exit`, a `close` loop, none (the caller polls) | |
//! | Paths, open, notify (`data_home`, `state_home`, `open_cmd`, `notifyArgv`) | XDG dirs, `xdg-open`, `notify-send` | `~/Library/Application Support`, `~/Library/Logs`, `open`, `osascript` | |
//!
//! Code that only Linux has (inotify in `watch.zig`, the pure-loop timer of `guard.zig`, the
//! Wayland decorations of `decor.zig`) stays behind `is_linux`. On Linux each `sys` name is the
//! `std.os.linux` declaration itself, so the Linux build is the same code as before this layer.
//! A Windows side adds a branch to the portable functions; `sys` stays POSIX only. The
//! Windows branches use ntdll (`std.os.windows.ntdll`) and kernel32, never libc.
const std = @import("std");
const builtin = @import("builtin");
const win = std.os.windows;

pub const is_linux = builtin.os.tag == .linux;
pub const is_darwin = builtin.os.tag.isDarwin();
pub const is_windows = builtin.os.tag == .windows;

/// The raw POSIX calls.
pub const sys = if (is_linux) std.os.linux else if (is_darwin) darwin else @compileError("the DVUI host has no OS layer for " ++ @tagName(builtin.os.tag) ++ " (row DV19: the Windows callers)");

pub const E = sys.E;
pub const errno = sys.errno;
pub const fd_t = i32;
pub const SIG = sys.SIG;

// ---------------------------------------------------------------- clocks

/// The monotonic clock, ns.
pub fn monoNs() u64 {
    if (is_windows) {
        var c: win.LARGE_INTEGER = 0;
        var f: win.LARGE_INTEGER = 0;
        _ = win.ntdll.RtlQueryPerformanceCounter(&c);
        _ = win.ntdll.RtlQueryPerformanceFrequency(&f);
        return qpcToNs(@intCast(c), @intCast(f));
    }
    var ts: sys.timespec = undefined;
    _ = sys.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

pub const Time = struct { sec: i64, nsec: i64 };

/// The wall clock (Unix time).
pub fn wallClock() Time {
    if (is_windows) return fileTimeToUnix(win.ntdll.RtlGetSystemTimePrecise());
    var ts: sys.timespec = undefined;
    _ = sys.clock_gettime(.REALTIME, &ts);
    return .{ .sec = @intCast(ts.sec), .nsec = @intCast(ts.nsec) };
}

pub fn sleepNs(ns: u64) void {
    if (is_windows) {
        const t = relTimeout(ns);
        _ = win.ntdll.NtDelayExecution(.FALSE, &t);
        return;
    }
    const ts: sys.timespec = .{ .sec = @intCast(ns / std.time.ns_per_s), .nsec = @intCast(ns % std.time.ns_per_s) };
    _ = sys.nanosleep(&ts, null);
}

/// A performance counter value `c` at frequency `f` (Hz) as ns, with no overflow for 50 years at 10 GHz.
pub fn qpcToNs(c: u64, f: u64) u64 {
    if (f == 0) return 0;
    return (c / f) * std.time.ns_per_s + (c % f) * std.time.ns_per_s / f;
}

/// 100 ns intervals since 1601-01-01 (a Windows FILETIME) as Unix time.
pub fn fileTimeToUnix(t: i64) Time {
    const unix_100ns = t - 116_444_736_000_000_000;
    return .{ .sec = @divFloor(unix_100ns, 10_000_000), .nsec = @mod(unix_100ns, 10_000_000) * 100 };
}

/// A relative NT timeout: negative 100 ns intervals, rounded up so that a wait is never shorter than `ns`.
pub fn relTimeout(ns: u64) win.LARGE_INTEGER {
    const units = @min(ns / 100 + @intFromBool(ns % 100 != 0), std.math.maxInt(i64));
    return -@as(i64, @intCast(units));
}

// ---------------------------------------------------------------- futex

/// Sleep while `*ptr` is `expect`, at most `timeout_ns` (null: no limit). Wakes may be spurious.
pub fn futexWait(ptr: *const u32, expect: u32, timeout_ns: ?u64) void {
    if (is_darwin) {
        // Timeout 0 means no limit to __ulock_wait2.
        const t: u64 = if (timeout_ns) |ns| @max(ns, 1) else 0;
        _ = std.c.__ulock_wait2(.{ .op = .COMPARE_AND_WAIT, .NO_ERRNO = true }, ptr, expect, t, 0);
        return;
    }
    if (is_windows) {
        var t: win.LARGE_INTEGER = undefined;
        const tp: ?*const win.LARGE_INTEGER = if (timeout_ns) |ns| blk: {
            t = relTimeout(ns);
            break :blk &t;
        } else null;
        _ = win.ntdll.RtlWaitOnAddress(ptr, &expect, 4, tp);
        return;
    }
    var ts: sys.timespec = undefined;
    const tp: ?*const sys.timespec = if (timeout_ns) |ns| blk: {
        ts = .{ .sec = @intCast(ns / std.time.ns_per_s), .nsec = @intCast(ns % std.time.ns_per_s) };
        break :blk &ts;
    } else null;
    _ = sys.futex_4arg(ptr, .{ .cmd = .WAIT, .private = true }, expect, tp);
}

/// Wake one waiter on `ptr` (`all`: every waiter).
pub fn futexWake(ptr: *const u32, all: bool) void {
    if (is_darwin) {
        _ = std.c.__ulock_wake(.{ .op = .COMPARE_AND_WAIT, .NO_ERRNO = true, .WAKE_ALL = all }, ptr, 0);
        return;
    }
    if (is_windows) {
        if (all) win.ntdll.RtlWakeAddressAll(ptr) else win.ntdll.RtlWakeAddressSingle(ptr);
        return;
    }
    _ = sys.futex_3arg(ptr, .{ .cmd = .WAKE, .private = true }, if (all) std.math.maxInt(i32) else 1);
}

// ---------------------------------------------------------------- wake fd

/// A wake-up another thread can poll: `fd` is readable after `signal` until `consume`.
/// Linux: an eventfd. macOS: a nonblocking pipe (`fd` reads, `wfd` writes).
pub const EventFd = struct {
    fd: i32,
    wfd: if (is_linux) void else i32 = if (is_linux) {} else -1,

    pub fn init() error{SystemResources}!EventFd {
        if (is_linux) {
            const rc = sys.eventfd(0, sys.EFD.CLOEXEC | sys.EFD.NONBLOCK);
            if (errno(rc) != .SUCCESS) return error.SystemResources;
            return .{ .fd = @intCast(rc) };
        }
        var p: [2]i32 = undefined;
        if (errno(sys.pipe2(&p, .{ .CLOEXEC = true, .NONBLOCK = true })) != .SUCCESS) return error.SystemResources;
        return .{ .fd = p[0], .wfd = p[1] };
    }

    pub fn deinit(e: *EventFd) void {
        _ = sys.close(e.fd);
        e.fd = -1;
        if (!is_linux) {
            _ = sys.close(e.wfd);
            e.wfd = -1;
        }
    }

    pub fn signal(e: *const EventFd) void {
        if (is_linux) {
            const one: u64 = 1;
            _ = sys.write(e.fd, std.mem.asBytes(&one), 8);
        } else {
            // A full pipe is already signaled.
            _ = sys.write(e.wfd, "x", 1);
        }
    }

    /// Reset (nonblocking).
    pub fn consume(e: *const EventFd) void {
        if (is_linux) {
            var n: u64 = 0;
            _ = sys.read(e.fd, std.mem.asBytes(&n), 8);
        } else {
            var buf: [64]u8 = undefined;
            while (true) {
                const rc = sys.read(e.fd, &buf, buf.len);
                if (errno(rc) != .SUCCESS or rc < buf.len) break;
            }
        }
    }

    /// Wait until signaled or `timeout_ms` passes (-1: no limit). True if signaled.
    pub fn wait(e: *const EventFd, timeout_ms: i32) bool {
        var fds = [_]sys.pollfd{.{ .fd = e.fd, .events = sys.POLL.IN, .revents = 0 }};
        const rc = sys.poll(&fds, 1, timeout_ms);
        if (errno(rc) != .SUCCESS or rc == 0) return false;
        e.consume();
        return true;
    }
};

// ---------------------------------------------------------------- files

pub const Kind = enum { file, dir, link, other };
pub const Stat = struct { kind: Kind, size: u64, mtime_ns: i128, ino: u64 };

/// `stat` of `path` relative to `dirfd` (`sys.AT.FDCWD`: the working directory); `follow`
/// false: a symlink itself. The result as a `sys` call (`errno` decodes it).
pub fn statAt(dirfd: i32, path: [*:0]const u8, follow: bool, out: *Stat) usize {
    if (is_linux) {
        var sx: sys.Statx = undefined;
        const rc = sys.statx(dirfd, path, if (follow) 0 else sys.AT.SYMLINK_NOFOLLOW, .{ .TYPE = true, .SIZE = true, .MTIME = true, .INO = true }, &sx);
        if (errno(rc) != .SUCCESS) return rc;
        out.* = .{ .kind = kindOf(sx.mode), .size = sx.size, .mtime_ns = @as(i128, sx.mtime.sec) * std.time.ns_per_s + sx.mtime.nsec, .ino = sx.ino };
        return rc;
    }
    var st: std.c.Stat = undefined;
    const rc = darwin.ret(std.c.fstatat(dirfd, path, &st, if (follow) 0 else std.c.AT.SYMLINK_NOFOLLOW));
    if (errno(rc) != .SUCCESS) return rc;
    const mt = st.mtime();
    out.* = .{ .kind = kindOf(st.mode), .size = @intCast(st.size), .mtime_ns = @as(i128, mt.sec) * std.time.ns_per_s + mt.nsec, .ino = st.ino };
    return rc;
}

fn kindOf(mode: anytype) Kind {
    const m: u32 = mode;
    return switch (m & sys.S.IFMT) {
        sys.S.IFREG => .file,
        sys.S.IFDIR => .dir,
        sys.S.IFLNK => .link,
        else => .other,
    };
}

/// The entries of an open directory (`.` and `..` included). `err` is set when a read failed.
pub const DirIter = struct {
    fd: i32,
    buf: [8192]u8 align(8) = undefined,
    len: usize = 0,
    at: usize = 0,
    base: i64 = 0,
    err: E = .SUCCESS,

    pub fn init(fd: i32) DirIter {
        return .{ .fd = fd };
    }

    /// The next entry's name (valid until the next call), null at the end or on an error.
    pub fn next(d: *DirIter) ?[:0]const u8 {
        if (d.at >= d.len) {
            const got = if (is_linux) sys.getdents64(d.fd, &d.buf, d.buf.len) else darwin.ret(std.c.__getdirentries64(d.fd, &d.buf, d.buf.len, &d.base));
            if (errno(got) != .SUCCESS) {
                d.err = errno(got);
                return null;
            }
            if (got == 0) return null;
            d.len = got;
            d.at = 0;
        }
        const Ent = if (is_linux) sys.dirent64 else std.c.dirent;
        const e: *align(1) const Ent = @ptrCast(&d.buf[d.at]);
        const name: [*:0]const u8 = @ptrCast(&d.buf[d.at + @offsetOf(Ent, "name")]);
        d.at += e.reclen;
        return std.mem.span(name);
    }
};

// ---------------------------------------------------------------- process

/// The path of the running executable (in `buf`), null when unknown.
pub fn selfExe(buf: []u8) ?[]const u8 {
    if (is_darwin) {
        var size: u32 = @intCast(buf.len);
        if (std.c._NSGetExecutablePath(buf.ptr, &size) != 0) return null;
        return std.mem.sliceTo(buf, 0);
    }
    const n = sys.readlink("/proc/self/exe", buf.ptr, buf.len);
    if (errno(n) != .SUCCESS) return null;
    return buf[0..n];
}

/// End the process now (no atexit handlers; also in a forked child).
pub fn exitNow(code: i32) noreturn {
    if (is_darwin) std.c._exit(code);
    if (is_windows) {
        _ = win.ntdll.NtTerminateProcess(win.current_process, @fromBackingInt(@intCast(@as(u32, @bitCast(code)))));
        unreachable;
    }
    sys.exit_group(code);
}

/// Write `bytes` to stderr with one system call, no lock and no buffer (fault handlers, fatal exits).
pub fn writeStderr(bytes: []const u8) void {
    if (is_windows) {
        const h = win.peb().ProcessParameters.hStdError;
        var n: u32 = 0;
        _ = kernel32.WriteFile(h, bytes.ptr, @intCast(@min(bytes.len, std.math.maxInt(u32))), &n, null);
        return;
    }
    if (is_darwin) {
        _ = std.c.write(2, bytes.ptr, bytes.len);
        return;
    }
    _ = sys.write(2, bytes.ptr, bytes.len);
}

/// The kernel32 calls that `std.os.windows` does not declare.
pub const kernel32 = struct {
    pub extern "kernel32" fn WriteFile(h: ?win.HANDLE, buf: [*]const u8, len: u32, written: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) win.BOOL;
};

/// Close every fd from `first` up (a forked child, before `execve`).
pub fn closeFrom(first: i32) void {
    if (is_linux) {
        _ = sys.close_range(first, std.math.maxInt(i32), .{ .UNSHARE = false, .CLOEXEC = false });
        return;
    }
    var lim: std.c.rlimit = undefined;
    const top: u64 = if (std.c.getrlimit(.NOFILE, &lim) == 0) @min(lim.cur, 1 << 16) else 10240;
    var fd: i32 = first;
    while (fd < top) : (fd += 1) _ = std.c.close(fd);
}

/// A pollable fd that becomes readable when the child `pid` exits; -1 where the system has
/// none (macOS, old Linux): the caller then polls with a timeout and reaps.
pub fn pidfdOpen(pid: i32) i32 {
    if (!is_linux) return -1;
    const rc = sys.pidfd_open(pid, 0);
    return if (errno(rc) == .SUCCESS) @intCast(rc) else -1;
}

/// Install `handler` for `sig` (no flags, empty mask).
pub fn onSignal(sig: SIG, handler: *const fn (SIG) callconv(.c) void) void {
    const act: sys.Sigaction = .{ .handler = .{ .handler = handler }, .mask = if (is_linux) sys.sigemptyset() else 0, .flags = 0 };
    _ = sys.sigaction(sig, &act, null);
}

// ---------------------------------------------------------------- paths, open, notify

/// Under `$HOME`: app data (`Storage`, `File.data_dir!`) and the log directory, each with
/// `/<app>` after it. Linux reads `$XDG_DATA_HOME` and `$XDG_STATE_HOME` first.
pub const data_home = if (is_darwin) "Library/Application Support" else ".local/share";
pub const state_home = if (is_darwin) "Library/Logs" else ".local/state";
pub const xdg = is_linux;

/// The program that opens a URL or file in its default app (one argument, the target).
pub const open_cmd = if (is_darwin) "open" else "xdg-open";

/// The argument list of a desktop notification (`out` holds it).
pub fn notifyArgv(title: []const u8, body: []const u8, out: *[6][]const u8) []const []const u8 {
    if (is_darwin) {
        out.* = .{ "osascript", "-e", "on run argv\ndisplay notification (item 2 of argv) with title (item 1 of argv)\nend run", "--", title, body };
        return out[0..6];
    }
    out[0] = "notify-send";
    out[1] = "--";
    out[2] = title;
    out[3] = body;
    return out[0..4];
}

// ---------------------------------------------------------------- Darwin: POSIX calls over libSystem

/// The subset of `std.os.linux` that the host uses, over libSystem: each call returns a
/// `usize` (the result, or `-errno` as Linux does), so the call sites are the same.
pub const darwin = struct {
    const c = std.c;
    pub const E = c.E;
    pub const O = c.O;
    pub const AT = c.AT;
    pub const POLL = c.POLL;
    pub const pollfd = c.pollfd;
    pub const timespec = c.timespec;
    pub const SIG = c.SIG;
    pub const Sigaction = c.Sigaction;
    pub const W = c.W;
    pub const F = c.F;
    pub const FD_CLOEXEC = c.FD_CLOEXEC;
    pub const S = c.S;
    pub const MSG = c.MSG;
    pub const SHUT = c.SHUT;
    pub const IPPROTO = c.IPPROTO;
    pub const TCP = c.TCP;
    pub const AF = c.AF;
    pub const SOCK = c.SOCK;
    pub const R_OK = c.R_OK;
    pub const X_OK = c.X_OK;
    pub const rusage = c.rusage;
    pub const pid_t = c.pid_t;
    pub const mode_t = c.mode_t;
    pub const socklen_t = c.socklen_t;
    pub const sockaddr = c.sockaddr;

    /// A libc result as Linux returns it: -1 becomes `-errno`.
    pub fn ret(r: anytype) usize {
        if (r == -1) return @bitCast(-@as(isize, @backingInt(@as(c.E, @fromBackingInt(@intCast(@as(u16, @intCast(c._errno().*))))))));
        return @intCast(r);
    }

    pub fn errno(rc: usize) c.E {
        const s: isize = @bitCast(rc);
        return if (s > -4096 and s < 0) @fromBackingInt(@intCast(-s)) else .SUCCESS;
    }

    pub fn read(fd: i32, buf: [*]u8, count: usize) usize {
        return ret(c.read(fd, buf, count));
    }
    pub fn pread(fd: i32, buf: [*]u8, count: usize, offset: i64) usize {
        return ret(c.pread(fd, buf, count, offset));
    }
    pub fn write(fd: i32, buf: [*]const u8, count: usize) usize {
        return ret(c.write(fd, buf, count));
    }
    pub fn close(fd: i32) usize {
        return ret(c.close(fd));
    }
    pub fn open(path: [*:0]const u8, flags: O, perm: mode_t) usize {
        return ret(c.open(path, flags, @as(c_uint, perm)));
    }
    pub fn openat(dirfd: i32, path: [*:0]const u8, flags: O, perm: mode_t) usize {
        return ret(c.openat(dirfd, path, flags, @as(c_uint, perm)));
    }
    pub fn poll(fds: [*]pollfd, n: usize, timeout: i32) usize {
        return ret(c.poll(fds, @intCast(n), timeout));
    }
    pub fn pipe2(fds: *[2]i32, flags: O) usize {
        const rc = ret(c.pipe(fds));
        if (darwin.errno(rc) != .SUCCESS) return rc;
        for (fds) |fd| {
            if (flags.CLOEXEC) _ = c.fcntl(fd, c.F.SETFD, @as(c_int, c.FD_CLOEXEC));
            if (flags.NONBLOCK) _ = c.fcntl(fd, c.F.SETFL, c.fcntl(fd, c.F.GETFL) | @as(c_int, 1 << @bitOffsetOf(O, "NONBLOCK")));
        }
        return 0;
    }
    pub fn dup2(old: i32, new: i32) usize {
        return ret(c.dup2(old, new));
    }
    pub fn fcntl(fd: i32, cmd: i32, arg: usize) usize {
        return ret(c.fcntl(fd, cmd, arg));
    }
    pub fn fork() usize {
        return ret(c.fork());
    }
    pub fn execve(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) usize {
        return ret(c.execve(path, argv, envp));
    }
    pub fn exit(code: i32) noreturn {
        c._exit(code);
    }
    pub fn exit_group(code: i32) noreturn {
        c._exit(code);
    }
    pub fn setpgid(pid: pid_t, pgid: pid_t) usize {
        return ret(c.setpgid(pid, pgid));
    }
    pub fn setsid() usize {
        return ret(c.setsid());
    }
    pub fn chdir(path: [*:0]const u8) usize {
        return ret(c.chdir(path));
    }
    pub fn wait4(pid: pid_t, status: *i32, flags: u32, usage: ?*rusage) usize {
        return ret(c.wait4(pid, status, @intCast(flags), usage));
    }
    pub fn waitpid(pid: pid_t, status: *i32, flags: u32) usize {
        return ret(c.waitpid(pid, status, @intCast(flags)));
    }
    pub fn access(path: [*:0]const u8, mode: mode_t) usize {
        return ret(c.access(path, mode));
    }
    pub fn kill(pid: pid_t, sig: c.SIG) usize {
        return ret(c.kill(pid, sig));
    }
    pub fn getpid() pid_t {
        return c.getpid();
    }
    pub fn unlinkat(dirfd: i32, path: [*:0]const u8, flags: u32) usize {
        return ret(c.unlinkat(dirfd, path, flags));
    }
    pub fn renameat(oldfd: i32, old: [*:0]const u8, newfd: i32, new: [*:0]const u8) usize {
        return ret(c.renameat(oldfd, old, newfd, new));
    }
    pub fn mkdirat(dirfd: i32, path: [*:0]const u8, mode: mode_t) usize {
        return ret(c.mkdirat(dirfd, path, mode));
    }
    pub fn fsync(fd: i32) usize {
        return ret(c.fsync(fd));
    }
    pub fn faccessat(dirfd: i32, path: [*:0]const u8, mode: u32, flags: u32) usize {
        return ret(c.faccessat(dirfd, path, mode, flags));
    }
    pub fn getcwd(buf: [*]u8, size: usize) usize {
        return if (c.getcwd(buf, size)) |_| 0 else ret(@as(c_int, -1));
    }
    pub fn shutdown(fd: i32, how: i32) usize {
        return ret(c.shutdown(fd, how));
    }
    pub fn setsockopt(fd: i32, level: i32, optname: u32, optval: [*]const u8, optlen: socklen_t) usize {
        return ret(c.setsockopt(fd, level, optname, optval, optlen));
    }
    pub fn sendto(fd: i32, buf: [*]const u8, len: usize, flags: u32, addr: ?*const sockaddr, alen: socklen_t) usize {
        return ret(c.sendto(fd, buf, len, flags, addr, alen));
    }
    pub fn recvfrom(fd: i32, buf: [*]u8, len: usize, flags: u32, addr: ?*sockaddr, alen: ?*socklen_t) usize {
        return ret(c.recvfrom(fd, buf, len, flags, addr, alen));
    }
    pub fn getrusage(who: i32, usage: *rusage) usize {
        return ret(c.getrusage(who, usage));
    }
    pub fn clock_gettime(clk: c.clockid_t, ts: *timespec) usize {
        return ret(c.clock_gettime(clk, ts));
    }
    pub fn nanosleep(req: *const timespec, rem: ?*timespec) usize {
        return ret(c.nanosleep(req, rem));
    }
    pub fn sigaction(sig: c.SIG, act: ?*const Sigaction, old: ?*Sigaction) usize {
        return ret(c.sigaction(sig, act, old));
    }
};

// ---------------------------------------------------------------- tests

const testing = std.testing;

test "EventFd: signal, wait, consume" {
    if (comptime is_windows) return error.SkipZigTest; // row DV19
    var e = try EventFd.init();
    defer e.deinit();
    try testing.expect(!e.wait(0));
    e.signal();
    e.signal();
    try testing.expect(e.wait(1000));
    try testing.expect(!e.wait(0));
}

test "futex: a wait on a changed value returns; a wake with no waiter is a no-op" {
    var v: u32 = 1;
    futexWait(&v, 0, 1000);
    futexWake(&v, false);
    futexWake(&v, true);
}

test "statAt and DirIter on a directory of this test" {
    if (comptime is_windows) return error.SkipZigTest; // row DV19
    var dbuf: [4096]u8 = undefined;
    const tmp = if (!builtin.link_libc) "." else if (std.c.getenv("TMPDIR")) |t| std.mem.span(t) else ".";
    const dir = try std.fmt.bufPrintSentinel(&dbuf, "{s}/os-test-{d}", .{ tmp, monoNs() }, 0);
    try testing.expectEqual(E.SUCCESS, errno(sys.mkdirat(sys.AT.FDCWD, dir.ptr, 0o755)));
    defer _ = sys.unlinkat(sys.AT.FDCWD, dir.ptr, sys.AT.REMOVEDIR);
    var pbuf: [4200]u8 = undefined;
    const path = try std.fmt.bufPrintSentinel(&pbuf, "{s}/a.txt", .{dir}, 0);
    const fd = sys.openat(sys.AT.FDCWD, path.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .CLOEXEC = true }, 0o644);
    try testing.expectEqual(E.SUCCESS, errno(fd));
    _ = sys.write(@intCast(fd), "hello", 5);
    _ = sys.close(@intCast(fd));
    defer _ = sys.unlinkat(sys.AT.FDCWD, path.ptr, 0);
    var st: Stat = undefined;
    try testing.expectEqual(E.SUCCESS, errno(statAt(sys.AT.FDCWD, path.ptr, true, &st)));
    try testing.expectEqual(Kind.file, st.kind);
    try testing.expectEqual(@as(u64, 5), st.size);
    try testing.expect(st.mtime_ns > 0 and st.ino != 0);
    try testing.expectEqual(E.SUCCESS, errno(statAt(sys.AT.FDCWD, dir.ptr, true, &st)));
    try testing.expectEqual(Kind.dir, st.kind);
    try testing.expectEqual(E.NOENT, errno(statAt(sys.AT.FDCWD, "os-test-no-such-file", true, &st)));
    const dfd = sys.openat(sys.AT.FDCWD, dir.ptr, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
    try testing.expectEqual(E.SUCCESS, errno(dfd));
    defer _ = sys.close(@intCast(dfd));
    var it: DirIter = .init(@intCast(dfd));
    var names: usize = 0;
    var seen = false;
    while (it.next()) |n| {
        names += 1;
        if (std.mem.eql(u8, n, "a.txt")) seen = true;
    }
    try testing.expectEqual(E.SUCCESS, it.err);
    try testing.expect(seen);
    try testing.expectEqual(@as(usize, 3), names); // ., .., a.txt
}

test "clocks and sleep: a 20 ms sleep moves the monotonic clock (10 ms at least: Windows timer ticks); the wall clock is Unix time" {
    const a = monoNs();
    const w = wallClock();
    sleepNs(20 * std.time.ns_per_ms);
    const b = monoNs();
    try testing.expect(b - a >= 10 * std.time.ns_per_ms);
    try testing.expect(b - a < 10 * std.time.ns_per_s);
    try testing.expect(w.sec > 1_700_000_000 and w.sec < 4_000_000_000);
    try testing.expect(w.nsec >= 0 and w.nsec < std.time.ns_per_s);
}

test "futex: a wake ends the wait of another thread; a timeout ends a wait with no wake" {
    var v: u32 = 0;
    const t0 = monoNs();
    futexWait(&v, 0, 10 * std.time.ns_per_ms);
    // 2 ms, not 10: a wait may end early (a spurious wake, a Windows timer tick).
    try testing.expect(monoNs() - t0 >= 2 * std.time.ns_per_ms);
    const Waker = struct {
        fn run(p: *u32) void {
            sleepNs(20 * std.time.ns_per_ms);
            @atomicStore(u32, p, 1, .release);
            futexWake(p, true);
        }
    };
    const th = try std.Thread.spawn(.{}, Waker.run, .{&v});
    const t1 = monoNs();
    while (@atomicLoad(u32, &v, .acquire) == 0) futexWait(&v, 0, 5 * std.time.ns_per_s);
    th.join();
    try testing.expect(monoNs() - t1 < 4 * std.time.ns_per_s);
}

test "Windows time conversions (pure, run on every OS)" {
    try testing.expectEqual(@as(u64, 0), qpcToNs(5, 0));
    try testing.expectEqual(@as(u64, 1_500_000_000), qpcToNs(15_000_000, 10_000_000));
    // 10 GHz for 50 years: the product c * 1e9 overflows u64, the split form does not.
    const c: u64 = 10_000_000_000 * 86_400 * 365 * 50;
    try testing.expectEqual(@as(u64, 86_400 * 365 * 50) * std.time.ns_per_s, qpcToNs(c, 10_000_000_000));
    try testing.expectEqual(@as(u64, 333_333_333), qpcToNs(1, 3));
    const e = fileTimeToUnix(116_444_736_000_000_000);
    try testing.expectEqual(@as(i64, 0), e.sec);
    try testing.expectEqual(@as(i64, 0), e.nsec);
    const t = fileTimeToUnix(116_444_736_000_000_000 + 17_000_000_000_000_000 + 1234567);
    try testing.expectEqual(@as(i64, 1_700_000_000), t.sec);
    try testing.expectEqual(@as(i64, 123_456_700), t.nsec);
    const before = fileTimeToUnix(116_444_736_000_000_000 - 1);
    try testing.expectEqual(@as(i64, -1), before.sec);
    try testing.expectEqual(@as(i64, 999_999_900), before.nsec);
    try testing.expectEqual(@as(i64, 0), relTimeout(0));
    try testing.expectEqual(@as(i64, -1), relTimeout(1));
    try testing.expectEqual(@as(i64, -1), relTimeout(100));
    try testing.expectEqual(@as(i64, -2), relTimeout(101));
    try testing.expectEqual(@as(i64, -10_000), relTimeout(std.time.ns_per_ms));
}

test "selfExe, notify argv" {
    if (comptime is_windows) return error.SkipZigTest; // row DV19
    var buf: [4096]u8 = undefined;
    const exe = selfExe(&buf) orelse return error.NoExe;
    try testing.expect(exe.len > 0 and exe[0] == '/');
    var out: [6][]const u8 = undefined;
    const argv = notifyArgv("T", "B", &out);
    try testing.expectEqualStrings("B", argv[argv.len - 1]);
    try testing.expectEqualStrings("T", argv[argv.len - 2]);
}
