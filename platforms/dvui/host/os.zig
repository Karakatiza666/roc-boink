//! The OS layer of the DVUI host (docs/DVUI_PARITY_DESIGN.md 8): every call of the host to
//! the operating system goes through this file.
//!
//! | Part | Linux | macOS (Darwin) | Windows |
//! |---|---|---|---|
//! | `sys`: raw POSIX calls (fds, files, pipes, poll, sockets, fork and exec, signals) | `std.os.linux` (the kernel's calls, no libc) | `darwin`: the same functions over libSystem, with the same form (a `usize` result that `errno` decodes) | `winsys`: the same form over kernel32, ntdll and AFD; an fd indexes a table of handles; Linux's constants and errno names; no fork, exec or signals (the callers have a Windows branch) |
//! | Clocks and sleep (`monoNs`, `wallClock`, `sleepNs`) | `clock_gettime`, `nanosleep` | the same through libSystem | `RtlQueryPerformanceCounter`, `RtlGetSystemTimePrecise`, `NtDelayExecution` |
//! | Futex (`futexWait`, `futexWake`) | `futex` | `__ulock_wait2`, `__ulock_wake` | `RtlWaitOnAddress`, `RtlWakeAddressSingle`/`All` (`WaitOnAddress`) |
//! | Stderr, exit (`writeStderr`, `exitNow`) | `write(2)`, `exit_group` | `write(2)`, `_exit` | `WriteFile` of the PEB's stderr handle, `NtTerminateProcess` |
//! | Wake fd (`EventFd`) | `eventfd` | a pipe (`fd` reads, `wfd` writes) | a manual-reset event |
//! | Stat, directory entries (`statAt`, `DirIter`) | `statx`, `getdents64` | `fstatat`, `__getdirentries64` | `GetFileInformationByHandle`, `FindFirstFileW` |
//! | Process (`selfExe`, `exitNow`, `closeFrom`, `pidfdOpen`, `onSignal`) | `/proc/self/exe`, `exit_group`, `close_range`, `pidfd_open` | `_NSGetExecutablePath`, `_exit`, a `close` loop, none (the caller polls) | `GetModuleFileNameW`; children by `spawn` (`CreateProcessW` in a job object), the process handle is the pollable fd; no signals |
//! | Paths, open, notify (`appDir`, `open_cmd`, `notifyArgv`) | XDG dirs, `xdg-open`, `notify-send` | `~/Library/Application Support`, `~/Library/Logs`, `open`, `osascript` | `%LOCALAPPDATA%\<app>`, `%LOCALAPPDATA%\<app>\Logs`, `rundll32 url.dll,FileProtocolHandler`, none (an error answer) |
//!
//! Code that only Linux has (inotify in `watch.zig`, the pure-loop timer of `guard.zig`, the
//! Wayland decorations of `decor.zig`) stays behind `is_linux`. On Linux each `sys` name is the
//! `std.os.linux` declaration itself, so the Linux build is the same code as before this layer.
//! The Windows branches use ntdll (`std.os.windows.ntdll`) and kernel32, never libc.
const std = @import("std");
const builtin = @import("builtin");
const win = std.os.windows;

pub const is_linux = builtin.os.tag == .linux;
pub const is_darwin = builtin.os.tag.isDarwin();
pub const is_windows = builtin.os.tag == .windows;

/// The raw POSIX calls.
pub const sys = if (is_linux) std.os.linux else if (is_darwin) darwin else if (is_windows) winsys else @compileError("the DVUI host has no OS layer for " ++ @tagName(builtin.os.tag));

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
/// Linux: an eventfd. macOS: a nonblocking pipe (`fd` reads, `wfd` writes). Windows: a
/// manual-reset event in the fd table.
pub const EventFd = struct {
    fd: i32,
    wfd: if (is_darwin) i32 else void = if (is_darwin) -1 else {},

    pub fn init() error{SystemResources}!EventFd {
        if (is_windows) return .{ .fd = winsys.eventFd() catch return error.SystemResources };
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
        if (is_darwin) {
            _ = sys.close(e.wfd);
            e.wfd = -1;
        }
    }

    pub fn signal(e: *const EventFd) void {
        if (is_windows) return winsys.eventSet(e.fd, true);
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
        if (is_windows) return winsys.eventSet(e.fd, false);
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
    if (is_windows) return winsys.statAt(dirfd, path, follow, out);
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
    /// Windows: the `FindFirstFileW` handle (null before the first call).
    find: if (is_windows) ?win.HANDLE else void = if (is_windows) null else {},

    pub fn init(fd: i32) DirIter {
        return .{ .fd = fd };
    }

    /// The next entry's name (valid until the next call), null at the end or on an error.
    pub fn next(d: *DirIter) ?[:0]const u8 {
        if (is_windows) return winsys.dirNext(d);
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
    if (is_windows) return winsys.selfExe(buf);
    if (is_darwin) {
        var size: u32 = @intCast(buf.len);
        if (std.c._NSGetExecutablePath(buf.ptr, &size) != 0) return null;
        return std.mem.sliceTo(buf, 0);
    }
    const n = sys.readlink("/proc/self/exe", buf.ptr, buf.len);
    if (errno(n) != .SUCCESS) return null;
    return buf[0..n];
}

/// Entries of a /proc directory, without `.` and `..` (Linux).
fn procCount(path: [*:0]const u8) usize {
    const rc = sys.open(path, .{ .ACCMODE = .RDONLY, .DIRECTORY = true }, 0);
    if (errno(rc) != .SUCCESS) return 0;
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    var it: DirIter = .init(fd);
    var n: usize = 0;
    while (it.next()) |name| {
        if (!std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..")) n += 1;
    }
    return n;
}

/// The threads that run host code: 1 when only the main thread is left (the exit checks).
/// Linux: /proc/self/task. Windows: the threads that start in the executable (the main thread and
/// every `std.Thread`; not the system's thread pool). Null where unknown (macOS).
pub fn threadCount() ?usize {
    if (is_linux) return procCount("/proc/self/task");
    if (is_windows) return winsys.hostThreads();
    return null;
}

/// The open fds, to compare with a count from the start. Linux: /proc/self/fd (with the fd that
/// reads it). Windows: the OS layer's fds from 3 up. Null where unknown (macOS).
pub fn fdCount() ?usize {
    if (is_linux) return procCount("/proc/self/fd");
    if (is_windows) return winsys.openFds();
    return null;
}

/// Set an environment variable of this process (`getenv` and children see it). Windows:
/// `_putenv_s` (the C runtime has no `setenv`).
pub fn setEnv(name: [*:0]const u8, value: [*:0]const u8) void {
    if (is_windows) _ = c_env._putenv_s(name, value) else _ = c_env.setenv(name, value, 1);
}

const c_env = struct {
    extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
    extern "c" fn _putenv_s(name: [*:0]const u8, value: [*:0]const u8) c_int;
};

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
    const H = win.HANDLE;
    const B = win.BOOL;
    pub extern "kernel32" fn CreateToolhelp32Snapshot(flags: u32, pid: u32) callconv(.winapi) H;
    pub extern "kernel32" fn Thread32First(snap: H, entry: *anyopaque) callconv(.winapi) B;
    pub extern "kernel32" fn Thread32Next(snap: H, entry: *anyopaque) callconv(.winapi) B;
    pub extern "kernel32" fn OpenThread(access: u32, inherit: B, tid: u32) callconv(.winapi) ?H;
    pub extern "kernel32" fn GetModuleHandleW(name: ?[*:0]const u16) callconv(.winapi) ?H;
    pub extern "kernel32" fn WriteFile(h: ?H, buf: [*]const u8, len: u32, written: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) B;
    pub extern "kernel32" fn ReadFile(h: H, buf: [*]u8, len: u32, got: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) B;
    pub extern "kernel32" fn CloseHandle(h: H) callconv(.winapi) B;
    pub extern "kernel32" fn CreateFileW(path: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disposition: u32, flags: u32, template: ?H) callconv(.winapi) H;
    pub extern "kernel32" fn GetFileType(h: H) callconv(.winapi) u32;
    pub extern "kernel32" fn GetConsoleMode(h: H, mode: *u32) callconv(.winapi) B;
    pub extern "kernel32" fn GetFileInformationByHandle(h: H, info: *winsys.ByHandleInfo) callconv(.winapi) B;
    pub extern "kernel32" fn FlushFileBuffers(h: H) callconv(.winapi) B;
    pub extern "kernel32" fn FindFirstFileW(pattern: [*:0]const u16, data: *anyopaque) callconv(.winapi) H;
    pub extern "kernel32" fn FindNextFileW(h: H, data: *anyopaque) callconv(.winapi) B;
    pub extern "kernel32" fn FindClose(h: H) callconv(.winapi) B;
    pub extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, sa: ?*anyopaque) callconv(.winapi) B;
    pub extern "kernel32" fn RemoveDirectoryW(path: [*:0]const u16) callconv(.winapi) B;
    pub extern "kernel32" fn DeleteFileW(path: [*:0]const u16) callconv(.winapi) B;
    pub extern "kernel32" fn MoveFileExW(from: [*:0]const u16, to: [*:0]const u16, flags: u32) callconv(.winapi) B;
    pub extern "kernel32" fn GetFileAttributesW(path: [*:0]const u16) callconv(.winapi) u32;
    pub extern "kernel32" fn GetCurrentDirectoryW(len: u32, buf: [*]u16) callconv(.winapi) u32;
    pub extern "kernel32" fn GetModuleFileNameW(module: ?H, buf: [*]u16, len: u32) callconv(.winapi) u32;
    pub extern "kernel32" fn CreatePipe(r: *H, w: *H, sa: ?*anyopaque, size: u32) callconv(.winapi) B;
    pub extern "kernel32" fn PeekNamedPipe(h: H, buf: ?*anyopaque, len: u32, read: ?*u32, avail: ?*u32, left: ?*u32) callconv(.winapi) B;
    pub extern "kernel32" fn SetNamedPipeHandleState(h: H, mode: ?*u32, count: ?*u32, timeout: ?*u32) callconv(.winapi) B;
    pub extern "kernel32" fn CreateEventW(sa: ?*anyopaque, manual: B, initial: B, name: ?[*:0]const u16) callconv(.winapi) ?H;
    pub extern "kernel32" fn SetEvent(h: H) callconv(.winapi) B;
    pub extern "kernel32" fn ResetEvent(h: H) callconv(.winapi) B;
    pub extern "kernel32" fn WaitForSingleObject(h: H, ms: u32) callconv(.winapi) u32;
    pub extern "kernel32" fn WaitForMultipleObjects(n: u32, hs: [*]const H, all: B, ms: u32) callconv(.winapi) u32;
    pub extern "kernel32" fn PeekConsoleInputW(h: H, rec: *anyopaque, len: u32, got: *u32) callconv(.winapi) B;
    pub extern "kernel32" fn SetConsoleOutputCP(cp: u32) callconv(.winapi) B;
    pub extern "kernel32" fn SetConsoleCP(cp: u32) callconv(.winapi) B;
    pub extern "kernel32" fn DuplicateHandle(sp: H, h: H, tp: H, out: *H, access: u32, inherit: B, options: u32) callconv(.winapi) B;
    pub extern "kernel32" fn SetHandleInformation(h: H, mask: u32, flags: u32) callconv(.winapi) B;
    pub extern "kernel32" fn CreateJobObjectW(sa: ?*anyopaque, name: ?[*:0]const u16) callconv(.winapi) ?H;
    pub extern "kernel32" fn AssignProcessToJobObject(job: H, process: H) callconv(.winapi) B;
    pub extern "kernel32" fn TerminateJobObject(job: H, code: u32) callconv(.winapi) B;
    pub extern "kernel32" fn TerminateProcess(process: H, code: u32) callconv(.winapi) B;
    pub extern "kernel32" fn ResumeThread(thread: H) callconv(.winapi) u32;
    pub extern "kernel32" fn GetExitCodeProcess(process: H, code: *u32) callconv(.winapi) B;
};

/// Close every fd from `first` up (a forked child, before `execve`).
pub fn closeFrom(first: i32) void {
    if (is_windows) return; // no fork: a child gets only the handles `winsys.spawn` gives it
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
    if (is_windows) return; // no signals (dev mode: the quit file)
    const act: sys.Sigaction = .{ .handler = .{ .handler = handler }, .mask = if (is_linux) sys.sigemptyset() else 0, .flags = 0 };
    _ = sys.sigaction(sig, &act, null);
}

// ---------------------------------------------------------------- paths, open, notify

/// Under `$HOME`: app data (`Storage`, `File.data_dir!`) and the log directory, each with
/// `/<app>` after it. Linux reads `$XDG_DATA_HOME` and `$XDG_STATE_HOME` first. Windows:
/// `appDir`.
pub const data_home = if (is_darwin) "Library/Application Support" else ".local/share";
pub const state_home = if (is_darwin) "Library/Logs" else ".local/state";
pub const xdg = is_linux;
/// The separator the host puts between a directory and a name it adds (Windows takes `/` too;
/// a backslash keeps a path that the host prints in the form of the system).
pub const sep = if (is_windows) "\\" else "/";

/// Windows: `%LOCALAPPDATA%\<app>` (data) or `%LOCALAPPDATA%\<app>\Logs` (`logs`), in `buf`;
/// null without `LOCALAPPDATA`. Other systems: null (the callers use `data_home`, `state_home`).
pub fn appDir(buf: []u8, app: []const u8, logs: bool) ?[:0]const u8 {
    if (!is_windows) return null;
    const base = std.c.getenv("LOCALAPPDATA") orelse return null;
    const b = std.mem.span(base);
    if (b.len == 0) return null;
    return std.fmt.bufPrintSentinel(buf, "{s}\\{s}{s}", .{ b, app, if (logs) "\\Logs" else "" }, 0) catch null;
}

/// The name of the program at `path` (no directory; no `.exe` on Windows).
pub fn baseName(path: []const u8) []const u8 {
    var name = path;
    if (std.mem.lastIndexOfScalar(u8, name, '/')) |at| name = name[at + 1 ..];
    if (is_windows) {
        if (std.mem.lastIndexOfScalar(u8, name, '\\')) |at| name = name[at + 1 ..];
        if (name.len > 4 and std.ascii.eqlIgnoreCase(name[name.len - 4 ..], ".exe")) name = name[0 .. name.len - 4];
    }
    return name;
}

/// The program that opens a URL or file in its default app (the target is the last argument).
pub const open_argv: []const []const u8 = if (is_darwin) &.{"open"} else if (is_windows) &.{ "rundll32.exe", "url.dll,FileProtocolHandler" } else &.{"xdg-open"};
pub const open_cmd = open_argv[0];

/// The argument list of a desktop notification (`out` holds it); null where the system has
/// no notify program (Windows: the task fails with `notify_why`).
pub fn notifyArgv(title: []const u8, body: []const u8, out: *[6][]const u8) ?[]const []const u8 {
    if (is_windows) return null;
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

pub const notify_why = "desktop notifications are not supported on Windows";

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

// ---------------------------------------------------------------- Windows: POSIX calls over Win32

/// The subset of `std.os.linux` that the host uses, over kernel32, ntdll and AFD (Windows x64),
/// with the form of the Linux calls: a `usize` result, `-errno` on an error (`errno` decodes it),
/// Linux's constants and errno names. An fd is an index into `table` (a handle and its kind);
/// fds 0, 1, 2 are the standard handles. No fork, exec, signals or `dup2`: those calls give
/// `NOSYS`, and the callers that need a child use `spawn`.
pub const winsys = struct {
    const L = std.os.linux;
    pub const E = L.E;
    pub const O = L.O;
    pub const AT = L.AT;
    pub const POLL = L.POLL;
    pub const pollfd = L.pollfd;
    pub const timespec = L.timespec;
    pub const SIG = L.SIG;
    pub const Sigaction = L.Sigaction;
    pub const W = L.W;
    pub const F = L.F;
    pub const FD_CLOEXEC = L.FD_CLOEXEC;
    pub const S = L.S;
    pub const MSG = L.MSG;
    pub const SHUT = L.SHUT;
    pub const IPPROTO = L.IPPROTO;
    pub const TCP = L.TCP;
    pub const AF = L.AF;
    pub const SOCK = L.SOCK;
    pub const IN = L.IN;
    pub const inotify_event = L.inotify_event;
    pub const R_OK = L.R_OK;
    pub const X_OK = L.X_OK;
    pub const rusage = L.rusage;
    pub const pid_t = i32;
    pub const mode_t = L.mode_t;
    pub const socklen_t = u32;
    pub const sockaddr = L.sockaddr;

    pub fn errno(rc: usize) L.E {
        const s: isize = @bitCast(rc);
        return if (s > -4096 and s < 0) @fromBackingInt(@intCast(-s)) else .SUCCESS;
    }

    fn fail(e: L.E) usize {
        return @bitCast(-@as(isize, @backingInt(e)));
    }

    /// The errno of a Win32 error code.
    pub fn errOf(code: u32) L.E {
        return switch (code) {
            2, 3, 15, 53, 67, 123, 161 => .NOENT, // file, path, drive, net path, net name, name, bad path
            5, 32, 33, 1314 => .ACCES, // access, sharing, lock, privilege
            80, 183 => .EXIST,
            267 => .NOTDIR,
            145 => .NOTEMPTY,
            206 => .NAMETOOLONG,
            39, 112 => .NOSPC,
            19 => .ROFS,
            109, 232 => .PIPE,
            17 => .XDEV,
            4 => .MFILE,
            8, 14 => .NOMEM,
            6 => .BADF,
            87 => .INVAL,
            else => .IO,
        };
    }

    fn lastErr() usize {
        return fail(errOf(@backingInt(win.GetLastError())));
    }

    // ---- the fd table

    pub const FdKind = enum(u8) { free, file, dir, char, pipe_r, pipe_w, console_in, console_out, event, process, job, socket };
    const Entry = struct {
        kind: FdKind = .free,
        h: ?win.HANDLE = null,
        nonblock: bool = false,
        /// `.dir`: the directory's path (UTF-8, page allocator), for `statAt` and `DirIter`.
        path: ?[:0]u8 = null,
    };
    const MAX_FDS = 4096;
    var table: [MAX_FDS]Entry = @splat(.{});
    var table_lock: win.SRWLOCK = .{};
    var std_done = false;
    var hint: usize = 3;

    fn lock() void {
        win.ntdll.RtlAcquireSRWLockExclusive(&table_lock);
    }
    fn unlock() void {
        win.ntdll.RtlReleaseSRWLockExclusive(&table_lock);
    }

    /// The kind of a standard handle (under the lock).
    fn stdKind(h: win.HANDLE, input: bool) FdKind {
        var mode: u32 = 0;
        return switch (kernel32.GetFileType(h)) {
            1 => .file, // FILE_TYPE_DISK
            2 => if (kernel32.GetConsoleMode(h, &mode).toBool()) (if (input) .console_in else .console_out) else .char,
            3 => if (input) .pipe_r else .pipe_w,
            else => .char,
        };
    }

    fn initStd() void {
        if (std_done) return;
        std_done = true;
        const pp = win.peb().ProcessParameters;
        const hs = [3]?win.HANDLE{ @as(*const ?win.HANDLE, @ptrCast(&pp.hStdInput)).*, @as(*const ?win.HANDLE, @ptrCast(&pp.hStdOutput)).*, @as(*const ?win.HANDLE, @ptrCast(&pp.hStdError)).* };
        for (hs, 0..) |h, k| {
            if (h == null or h == win.INVALID_HANDLE_VALUE) continue;
            table[k] = .{ .kind = stdKind(h.?, k == 0), .h = h };
        }
    }

    /// A copy of the entry of `fd`, or null.
    fn get(fd: i32) ?Entry {
        if (fd < 0 or fd >= MAX_FDS) return null;
        lock();
        defer unlock();
        initStd();
        const e = table[@intCast(fd)];
        return if (e.kind == .free) null else e;
    }

    /// A new fd for `h` (the table owns it), or `-EMFILE` (the caller closes `h`).
    pub fn add(kind: FdKind, h: win.HANDLE, path: ?[:0]u8) usize {
        lock();
        defer unlock();
        initStd();
        var k: usize = 0;
        while (k < MAX_FDS - 3) : (k += 1) {
            const at = 3 + (hint - 3 + k) % (MAX_FDS - 3);
            if (table[at].kind != .free) continue;
            table[at] = .{ .kind = kind, .h = h, .path = path };
            hint = at + 1;
            if (hint >= MAX_FDS) hint = 3;
            return at;
        }
        return fail(.MFILE);
    }

    /// The open fds from 3 up (`fdCount`).
    pub fn openFds() usize {
        lock();
        defer unlock();
        var n: usize = 0;
        for (table[3..]) |e| {
            if (e.kind != .free) n += 1;
        }
        return n;
    }

    const ThreadEntry = extern struct { size: u32, usage: u32, tid: u32, pid: u32, base_pri: i32, delta_pri: i32, flags: u32 };

    /// The threads of this process whose start address is in the executable's image (`threadCount`).
    /// A thread that cannot be asked counts.
    pub fn hostThreads() usize {
        const base = @intFromPtr(kernel32.GetModuleHandleW(null) orelse return 1);
        // The PE header: e_lfanew at 0x3c, SizeOfImage at 24 + 56 after the signature.
        const pe = base + std.mem.readInt(u32, @as(*const [4]u8, @ptrFromInt(base + 0x3c)), .little);
        const size = std.mem.readInt(u32, @as(*const [4]u8, @ptrFromInt(pe + 24 + 56)), .little);
        const snap = kernel32.CreateToolhelp32Snapshot(4, 0); // TH32CS_SNAPTHREAD
        if (snap == win.INVALID_HANDLE_VALUE) return 1;
        defer _ = kernel32.CloseHandle(snap);
        const me = win.GetCurrentProcessId();
        var te: ThreadEntry = std.mem.zeroes(ThreadEntry);
        te.size = @sizeOf(ThreadEntry);
        var n: usize = 0;
        var more = kernel32.Thread32First(snap, &te).toBool();
        while (more) : (more = kernel32.Thread32Next(snap, &te).toBool()) {
            if (te.pid != me) continue;
            const h = kernel32.OpenThread(0x40, .FALSE, te.tid) orelse { // THREAD_QUERY_INFORMATION
                n += 1;
                continue;
            };
            defer _ = kernel32.CloseHandle(h);
            var start: usize = 0;
            const st = win.ntdll.NtQueryInformationThread(h, .QuerySetWin32StartAddress, &start, @sizeOf(usize), null);
            if (st != .SUCCESS or (start >= base and start < base + size)) n += 1;
        }
        return n;
    }

    /// The handle of `fd` (null: not open). For the callers that pass it to Win32 (the job of a child).
    pub fn handleOf(fd: i32) ?win.HANDLE {
        const e = get(fd) orelse return null;
        return e.h;
    }

    pub fn close(fd: i32) usize {
        if (fd < 0 or fd >= MAX_FDS) return fail(.BADF);
        lock();
        initStd();
        const e = table[@intCast(fd)];
        table[@intCast(fd)] = .{};
        unlock();
        if (e.kind == .free) return fail(.BADF);
        if (e.path) |p| std.heap.page_allocator.free(p);
        if (e.h) |h| _ = kernel32.CloseHandle(h);
        return 0;
    }

    // ---- paths

    const PATH_W = 4096;

    /// `path` (UTF-8) as a NUL-terminated WTF-16 path in `buf`; `/dev/null` is `NUL`.
    fn wide(buf: *[PATH_W]u16, path: []const u8) ?[:0]u16 {
        const p = if (std.mem.eql(u8, path, "/dev/null")) "NUL" else path;
        const n = win.wtf8ToWtf16Le(buf[0 .. buf.len - 1], p) catch return null;
        buf[n] = 0;
        return buf[0..n :0];
    }

    fn isAbs(p: []const u8) bool {
        return (p.len > 0 and (p[0] == '/' or p[0] == '\\')) or (p.len > 1 and p[1] == ':');
    }

    /// `path` relative to `dirfd` (a directory fd, or `AT.FDCWD`) as a wide path in `buf`.
    fn widePathAt(buf: *[PATH_W]u16, dirfd: i32, path: [*:0]const u8) ?[:0]u16 {
        const p = std.mem.span(path);
        if (dirfd == AT.FDCWD or isAbs(p)) return wide(buf, p);
        const e = get(dirfd) orelse return null;
        const dir = e.path orelse return null;
        var b8: [PATH_W]u8 = undefined;
        const full = std.fmt.bufPrint(&b8, "{s}\\{s}", .{ dir, p }) catch return null;
        return wide(buf, full);
    }

    // ---- files

    const GENERIC_READ: u32 = 0x80000000;
    const GENERIC_WRITE: u32 = 0x40000000;
    const FILE_APPEND_DATA: u32 = 0x4;
    const FILE_READ_ATTRIBUTES: u32 = 0x80;
    const SYNCHRONIZE: u32 = 0x00100000;
    const SHARE_ALL: u32 = 0x7; // read, write, delete
    const FLAG_BACKUP_SEMANTICS: u32 = 0x02000000;
    const FLAG_OPEN_REPARSE_POINT: u32 = 0x00200000;
    const ATTR_DIRECTORY: u32 = 0x10;
    const ATTR_REPARSE_POINT: u32 = 0x400;
    const ATTR_NORMAL: u32 = 0x80;

    pub fn open(path: [*:0]const u8, flags: O, perm: mode_t) usize {
        return openat(AT.FDCWD, path, flags, perm);
    }

    pub fn openat(dirfd: i32, path: [*:0]const u8, flags: O, perm: mode_t) usize {
        _ = perm;
        var wb: [PATH_W]u16 = undefined;
        const w = widePathAt(&wb, dirfd, path) orelse return fail(.NAMETOOLONG);
        var acc: u32 = switch (flags.ACCMODE) {
            .RDONLY => GENERIC_READ,
            .WRONLY => GENERIC_WRITE,
            .RDWR => GENERIC_READ | GENERIC_WRITE,
        };
        if (flags.APPEND) acc = (acc & ~GENERIC_WRITE) | FILE_APPEND_DATA | SYNCHRONIZE | FILE_READ_ATTRIBUTES;
        if (flags.DIRECTORY) acc = FILE_READ_ATTRIBUTES | SYNCHRONIZE;
        const disposition: u32 = if (flags.CREAT and flags.EXCL) 1 else if (flags.CREAT and flags.TRUNC) 2 else if (flags.CREAT) 4 else if (flags.TRUNC) 5 else 3;
        const h = kernel32.CreateFileW(w.ptr, acc, SHARE_ALL, null, disposition, ATTR_NORMAL | FLAG_BACKUP_SEMANTICS, null);
        if (h == win.INVALID_HANDLE_VALUE) return lastErr();
        var info: ByHandleInfo = undefined;
        const is_dir = kernel32.GetFileInformationByHandle(h, &info).toBool() and info.attrs & ATTR_DIRECTORY != 0;
        if (flags.DIRECTORY and !is_dir) {
            _ = kernel32.CloseHandle(h);
            return fail(.NOTDIR);
        }
        if (is_dir) {
            const p = std.mem.span(path);
            const full = if (dirfd == AT.FDCWD or isAbs(p)) std.heap.page_allocator.dupeSentinel(u8, p, 0) else blk: {
                const d = (get(dirfd) orelse break :blk error.OutOfMemory).path orelse break :blk error.OutOfMemory;
                break :blk std.fmt.allocPrintSentinel(std.heap.page_allocator, "{s}\\{s}", .{ d, p }, 0);
            };
            const owned = full catch {
                _ = kernel32.CloseHandle(h);
                return fail(.NOMEM);
            };
            const rc = add(.dir, h, owned);
            if (winsys.errno(rc) != .SUCCESS) {
                std.heap.page_allocator.free(owned);
                _ = kernel32.CloseHandle(h);
            }
            return rc;
        }
        const kind: FdKind = switch (kernel32.GetFileType(h)) {
            2 => .char, // NUL, CON
            3 => .pipe_r,
            else => .file,
        };
        const rc = add(kind, h, null);
        if (winsys.errno(rc) != .SUCCESS) _ = kernel32.CloseHandle(h);
        return rc;
    }

    pub fn read(fd: i32, buf: [*]u8, count: usize) usize {
        const e = get(fd) orelse return fail(.BADF);
        const n32: u32 = @intCast(@min(count, 1 << 30));
        switch (e.kind) {
            .socket => return recvfrom(fd, buf, count, 0, null, null),
            .dir => return fail(.ISDIR),
            .pipe_r => if (e.nonblock) switch (pipeState(e.h.?)) {
                .empty => return fail(.AGAIN),
                .eof => return 0,
                .data => {},
            },
            .file, .char, .console_in => {},
            else => return fail(.INVAL),
        }
        var got: u32 = 0;
        if (!kernel32.ReadFile(e.h.?, buf, n32, &got, null).toBool()) {
            const code = @backingInt(win.GetLastError());
            if (code == 109 or code == 38) return 0; // broken pipe, end of file
            return fail(errOf(code));
        }
        return got;
    }

    pub fn pread(fd: i32, buf: [*]u8, count: usize, offset: i64) usize {
        const e = get(fd) orelse return fail(.BADF);
        if (e.kind != .file) return fail(.SPIPE);
        var ov: Overlapped = .{ .Offset = @truncate(@as(u64, @bitCast(offset))), .OffsetHigh = @truncate(@as(u64, @bitCast(offset)) >> 32) };
        var got: u32 = 0;
        if (!kernel32.ReadFile(e.h.?, buf, @intCast(@min(count, 1 << 30)), &got, &ov).toBool()) {
            const code = @backingInt(win.GetLastError());
            if (code == 38) return 0; // end of file
            return fail(errOf(code));
        }
        return got;
    }

    pub fn write(fd: i32, buf: [*]const u8, count: usize) usize {
        const e = get(fd) orelse return fail(.BADF);
        var n32: u32 = @intCast(@min(count, 1 << 30));
        switch (e.kind) {
            .socket => return sendto(fd, buf, count, 0, null, 0),
            .dir => return fail(.ISDIR),
            // A nonblocking pipe (`PIPE_NOWAIT`) takes what fits; small pieces keep a full pipe from blocking long.
            .pipe_w => if (e.nonblock) {
                n32 = @min(n32, 4096);
            },
            .file, .char, .console_out => {},
            else => return fail(.INVAL),
        }
        var put: u32 = 0;
        if (!kernel32.WriteFile(e.h.?, buf, n32, &put, null).toBool()) {
            const code = @backingInt(win.GetLastError());
            return fail(errOf(code));
        }
        if (put == 0 and n32 > 0 and e.kind == .pipe_w and e.nonblock) {
            // Full: the reader takes its time. A short sleep keeps a poll loop from spinning.
            sleepNs(std.time.ns_per_ms);
            return fail(.AGAIN);
        }
        return put;
    }

    pub fn fsync(fd: i32) usize {
        const e = get(fd) orelse return fail(.BADF);
        if (e.kind != .file) return 0;
        if (!kernel32.FlushFileBuffers(e.h.?).toBool()) return lastErr();
        return 0;
    }

    /// `stat` (see `os.statAt`) by the handle's information.
    pub fn statAt(dirfd: i32, path: [*:0]const u8, follow: bool, out: *Stat) usize {
        var wb: [PATH_W]u16 = undefined;
        const w = widePathAt(&wb, dirfd, path) orelse return fail(.NAMETOOLONG);
        const h = kernel32.CreateFileW(w.ptr, FILE_READ_ATTRIBUTES, SHARE_ALL, null, 3, FLAG_BACKUP_SEMANTICS | @as(u32, if (follow) 0 else FLAG_OPEN_REPARSE_POINT), null);
        if (h == win.INVALID_HANDLE_VALUE) return lastErr();
        defer _ = kernel32.CloseHandle(h);
        var info: ByHandleInfo = undefined;
        if (!kernel32.GetFileInformationByHandle(h, &info).toBool()) return lastErr();
        statOf(&info, out);
        return 0;
    }

    /// The stat of a handle's information (pure: the Linux test runs it).
    pub fn statOf(info: *const ByHandleInfo, out: *Stat) void {
        const t: i64 = @bitCast((@as(u64, info.write_hi) << 32) | info.write_lo);
        const u = fileTimeToUnix(t);
        out.* = .{
            .kind = if (info.attrs & ATTR_REPARSE_POINT != 0) .link else if (info.attrs & ATTR_DIRECTORY != 0) .dir else .file,
            .size = (@as(u64, info.size_hi) << 32) | info.size_lo,
            .mtime_ns = @as(i128, u.sec) * std.time.ns_per_s + u.nsec,
            .ino = (@as(u64, info.index_hi) << 32) | info.index_lo,
        };
    }

    pub fn dirNext(d: *DirIter) ?[:0]const u8 {
        var fd: FindData = undefined;
        if (d.find == null) {
            const e = get(d.fd) orelse {
                d.err = .BADF;
                return null;
            };
            const dir = e.path orelse {
                d.err = .NOTDIR;
                return null;
            };
            var b8: [PATH_W]u8 = undefined;
            const pat = std.fmt.bufPrint(&b8, "{s}\\*", .{dir}) catch {
                d.err = .NAMETOOLONG;
                return null;
            };
            var wb: [PATH_W]u16 = undefined;
            const w = wide(&wb, pat) orelse {
                d.err = .NAMETOOLONG;
                return null;
            };
            const h = kernel32.FindFirstFileW(w.ptr, &fd);
            if (h == win.INVALID_HANDLE_VALUE) {
                const code = @backingInt(win.GetLastError());
                if (code != 2 and code != 18) d.err = errOf(code); // an empty match: the end
                return null;
            }
            d.find = h;
        } else if (d.find.? == win.INVALID_HANDLE_VALUE) {
            return null;
        } else if (!kernel32.FindNextFileW(d.find.?, &fd).toBool()) {
            const code = @backingInt(win.GetLastError());
            if (code != 18) d.err = errOf(code); // ERROR_NO_MORE_FILES
            _ = kernel32.FindClose(d.find.?);
            d.find = win.INVALID_HANDLE_VALUE;
            return null;
        }
        const name = std.mem.sliceTo(&fd.name, 0);
        const n = std.unicode.wtf16LeToWtf8(d.buf[0 .. d.buf.len - 1], name);
        d.buf[n] = 0;
        return d.buf[0..n :0];
    }

    pub fn mkdirat(dirfd: i32, path: [*:0]const u8, mode: mode_t) usize {
        _ = mode;
        var wb: [PATH_W]u16 = undefined;
        const w = widePathAt(&wb, dirfd, path) orelse return fail(.NAMETOOLONG);
        if (kernel32.CreateDirectoryW(w.ptr, null).toBool()) return 0;
        const code = @backingInt(win.GetLastError());
        // A drive (`C:`) or a directory that is there: as `mkdir` of an existing directory.
        const attrs = kernel32.GetFileAttributesW(w.ptr);
        if (attrs != win.INVALID_FILE_ATTRIBUTES and attrs & ATTR_DIRECTORY != 0) return fail(.EXIST);
        return fail(errOf(code));
    }

    pub fn unlinkat(dirfd: i32, path: [*:0]const u8, flags: u32) usize {
        var wb: [PATH_W]u16 = undefined;
        const w = widePathAt(&wb, dirfd, path) orelse return fail(.NAMETOOLONG);
        if (flags & AT.REMOVEDIR != 0) {
            if (!kernel32.RemoveDirectoryW(w.ptr).toBool()) return lastErr();
            return 0;
        }
        if (kernel32.DeleteFileW(w.ptr).toBool()) return 0;
        const code = @backingInt(win.GetLastError());
        const attrs = kernel32.GetFileAttributesW(w.ptr);
        if (attrs != win.INVALID_FILE_ATTRIBUTES and attrs & ATTR_DIRECTORY != 0) return fail(.ISDIR);
        return fail(errOf(code));
    }

    pub fn renameat(oldfd: i32, old: [*:0]const u8, newfd: i32, new: [*:0]const u8) usize {
        var wa: [PATH_W]u16 = undefined;
        var wb: [PATH_W]u16 = undefined;
        const a = widePathAt(&wa, oldfd, old) orelse return fail(.NAMETOOLONG);
        const b = widePathAt(&wb, newfd, new) orelse return fail(.NAMETOOLONG);
        // Replace the target as `rename` does; wait for the data before the move is reported.
        if (!kernel32.MoveFileExW(a.ptr, b.ptr, 0x1 | 0x8).toBool()) return lastErr();
        return 0;
    }

    pub fn faccessat(dirfd: i32, path: [*:0]const u8, mode: u32, flags: u32) usize {
        _ = mode;
        _ = flags;
        var wb: [PATH_W]u16 = undefined;
        const w = widePathAt(&wb, dirfd, path) orelse return fail(.NAMETOOLONG);
        if (kernel32.GetFileAttributesW(w.ptr) == win.INVALID_FILE_ATTRIBUTES) return lastErr();
        return 0;
    }

    pub fn access(path: [*:0]const u8, mode: mode_t) usize {
        return faccessat(AT.FDCWD, path, mode, 0);
    }

    pub fn getcwd(buf: [*]u8, size: usize) usize {
        var wb: [PATH_W]u16 = undefined;
        const n = kernel32.GetCurrentDirectoryW(PATH_W, &wb);
        if (n == 0 or n >= PATH_W) return fail(.NAMETOOLONG);
        var b8: [PATH_W * 3]u8 = undefined;
        const len = std.unicode.wtf16LeToWtf8(&b8, wb[0..n]);
        if (len + 1 > size) return fail(.RANGE);
        @memcpy(buf[0..len], b8[0..len]);
        buf[len] = 0;
        return 0;
    }

    pub fn getpid() pid_t {
        return @bitCast(win.GetCurrentProcessId());
    }

    // ---- pipes, events, poll

    pub fn pipe2(fds: *[2]i32, flags: O) usize {
        var r: win.HANDLE = undefined;
        var w: win.HANDLE = undefined;
        if (!kernel32.CreatePipe(&r, &w, null, 64 * 1024).toBool()) return lastErr();
        const a = add(.pipe_r, r, null);
        if (winsys.errno(a) != .SUCCESS) {
            _ = kernel32.CloseHandle(r);
            _ = kernel32.CloseHandle(w);
            return a;
        }
        const b = add(.pipe_w, w, null);
        if (winsys.errno(b) != .SUCCESS) {
            _ = close(@intCast(a));
            _ = kernel32.CloseHandle(w);
            return b;
        }
        fds.* = .{ @intCast(a), @intCast(b) };
        if (flags.NONBLOCK) {
            setNonblock(fds[0], true);
            setNonblock(fds[1], true);
        }
        return 0;
    }

    fn setNonblock(fd: i32, on: bool) void {
        lock();
        defer unlock();
        initStd();
        const e = &table[@intCast(fd)];
        if (e.kind == .free) return;
        e.nonblock = on;
        if (e.kind == .pipe_w) {
            var mode: u32 = if (on) 1 else 0; // PIPE_NOWAIT
            _ = kernel32.SetNamedPipeHandleState(e.h.?, &mode, null, null);
        }
    }

    pub fn fcntl(fd: i32, cmd: i32, arg: usize) usize {
        const e = get(fd) orelse return fail(.BADF);
        const nb: usize = 1 << @bitOffsetOf(O, "NONBLOCK");
        switch (cmd) {
            F.GETFL => return if (e.nonblock) nb else 0,
            F.SETFL => {
                setNonblock(fd, arg & nb != 0);
                return 0;
            },
            F.SETFD, F.GETFD => return 0,
            else => return fail(.INVAL),
        }
    }

    const PipeState = enum { data, empty, eof };

    fn pipeState(h: win.HANDLE) PipeState {
        var avail: u32 = 0;
        if (!kernel32.PeekNamedPipe(h, null, 0, null, &avail, null).toBool()) return .eof;
        return if (avail > 0) .data else .empty;
    }

    /// A manual-reset event as an fd (`EventFd` on Windows).
    pub fn eventFd() !i32 {
        const h = kernel32.CreateEventW(null, .TRUE, .FALSE, null) orelse return error.SystemResources;
        const rc = add(.event, h, null);
        if (winsys.errno(rc) != .SUCCESS) {
            _ = kernel32.CloseHandle(h);
            return error.SystemResources;
        }
        return @intCast(rc);
    }

    pub fn eventSet(fd: i32, on: bool) void {
        const e = get(fd) orelse return;
        if (on) _ = kernel32.SetEvent(e.h.?) else _ = kernel32.ResetEvent(e.h.?);
    }

    /// A console (line mode) has a line when an Enter key-down is queued: a read before it would
    /// wait for the user, and a thread that waits there cannot be stopped.
    fn consoleReady(h: win.HANDLE) bool {
        var rec: [256]InputRecord = undefined;
        var n: u32 = 0;
        if (!kernel32.PeekConsoleInputW(h, &rec, rec.len, &n).toBool()) return false;
        for (rec[0..n]) |r| {
            if (r.event_type == 1 and r.key.down.toBool() and r.key.char == '\r') return true;
        }
        return false;
    }

    /// `poll` over the kinds of the table: files are always ready; a pipe has data, an end or
    /// neither (`PeekNamedPipe`) and console input a line or not (`consoleReady`), both looked
    /// at every 10 ms while nothing else is ready; events and processes wait in
    /// `WaitForMultipleObjects`; a socket in an AFD poll whose event is one of the waited handles.
    pub fn poll(fds: [*]pollfd, n: usize, timeout: i32) usize {
        const t0 = monoNs();
        while (true) {
            var ready: usize = 0;
            var waits: [64]win.HANDLE = undefined;
            var nw: u32 = 0;
            var socks: [4]SockPoll = undefined;
            var ns: usize = 0;
            var slice = false;
            for (fds[0..n], 0..) |*p, k| {
                p.revents = 0;
                if (p.fd < 0) continue;
                const e = get(p.fd) orelse {
                    p.revents = POLL.NVAL;
                    ready += 1;
                    continue;
                };
                switch (e.kind) {
                    .file, .dir, .char, .console_out => p.revents = p.events & (POLL.IN | POLL.OUT),
                    .pipe_w => p.revents = p.events & POLL.OUT,
                    .pipe_r => if (p.events & POLL.IN != 0) switch (pipeState(e.h.?)) {
                        .data => p.revents = POLL.IN,
                        .eof => p.revents = POLL.HUP,
                        .empty => slice = true,
                    },
                    .console_in => if (p.events & POLL.IN != 0) {
                        if (consoleReady(e.h.?)) p.revents = POLL.IN else slice = true;
                    },
                    .event, .process => if (nw < waits.len) {
                        waits[nw] = e.h.?;
                        nw += 1;
                    },
                    .socket => if (ns < socks.len and nw < waits.len) {
                        if (socks[ns].start(e.h.?, p.events, k, ns)) {
                            waits[nw] = socks[ns].ev;
                            nw += 1;
                            ns += 1;
                        } else {
                            p.revents = POLL.ERR;
                        }
                    },
                    .job, .free => {},
                }
                if (p.revents != 0) ready += 1;
            }
            const elapsed_ms: u64 = (monoNs() - t0) / std.time.ns_per_ms;
            const left: u32 = if (timeout < 0) std.math.maxInt(u32) else @intCast(@as(u64, @intCast(timeout)) -| elapsed_ms);
            const wait_ms: u32 = if (ready > 0) 0 else if (slice) @min(left, 10) else @min(left, 0xFFFFFFFE);
            if (nw > 0) {
                _ = kernel32.WaitForMultipleObjects(nw, &waits, .FALSE, wait_ms);
            } else if (wait_ms > 0) {
                sleepNs(@as(u64, wait_ms) * std.time.ns_per_ms);
            }
            for (fds[0..n]) |*p| {
                if (p.fd < 0 or p.revents != 0) continue;
                const e = get(p.fd) orelse continue;
                const on = switch (e.kind) {
                    .event, .process => kernel32.WaitForSingleObject(e.h.?, 0) == 0,
                    else => false,
                };
                if (on and p.events & POLL.IN != 0) {
                    p.revents = POLL.IN;
                    ready += 1;
                }
            }
            for (socks[0..ns]) |*sp| {
                const got = sp.finish();
                if (got != 0) {
                    fds[sp.at].revents = got & (fds[sp.at].events | POLL.ERR | POLL.HUP | POLL.NVAL);
                    if (fds[sp.at].revents != 0) ready += 1;
                }
            }
            if (ready > 0 or timeout == 0) return ready;
            if (timeout > 0 and (monoNs() - t0) / std.time.ns_per_ms >= @as(u64, @intCast(timeout))) return 0;
        }
    }

    // ---- sockets (AFD: the sockets of `std.Io` on Windows are AFD endpoints)

    const AFD_RECEIVE: u32 = 0x1;
    const AFD_SEND: u32 = 0x4;
    const AFD_DISCONNECT: u32 = 0x8;
    const AFD_ABORT: u32 = 0x10;
    const AFD_LOCAL_CLOSE: u32 = 0x20;
    const AFD_ACCEPT: u32 = 0x80;
    const AFD_CONNECT_FAIL: u32 = 0x100;

    const AfdPollInfo = extern struct {
        timeout: i64,
        count: u32,
        exclusive: u32,
        handle: win.HANDLE,
        events: u32,
        status: win.NTSTATUS,
    };

    /// The AFD events to ask for `events` (poll bits).
    pub fn afdMask(events: i16) u32 {
        var m: u32 = AFD_ABORT | AFD_CONNECT_FAIL | AFD_LOCAL_CLOSE;
        if (events & POLL.IN != 0) m |= AFD_RECEIVE | AFD_DISCONNECT | AFD_ACCEPT;
        if (events & POLL.OUT != 0) m |= AFD_SEND;
        return m;
    }

    /// The poll bits of the AFD events that came.
    pub fn afdRevents(got: u32) i16 {
        var r: i16 = 0;
        if (got & (AFD_RECEIVE | AFD_ACCEPT | AFD_DISCONNECT) != 0) r |= POLL.IN;
        if (got & AFD_SEND != 0) r |= POLL.OUT;
        if (got & AFD_ABORT != 0) r |= POLL.IN | POLL.HUP | POLL.ERR;
        if (got & AFD_CONNECT_FAIL != 0) r |= POLL.OUT | POLL.ERR;
        if (got & AFD_LOCAL_CLOSE != 0) r |= POLL.NVAL;
        return r;
    }

    threadlocal var sock_events: [4]?win.HANDLE = .{ null, null, null, null };
    threadlocal var io_event: ?win.HANDLE = null;

    const SockPoll = struct {
        h: win.HANDLE,
        ev: win.HANDLE,
        at: usize,
        info: AfdPollInfo,
        iosb: win.IO_STATUS_BLOCK,

        /// Start an AFD poll of `h` (its event is `ev`); false when it cannot.
        fn start(sp: *SockPoll, h: win.HANDLE, events: i16, at: usize, slot_at: usize) bool {
            const slot = &sock_events[slot_at];
            if (slot.* == null) slot.* = kernel32.CreateEventW(null, .TRUE, .FALSE, null);
            const ev = slot.* orelse return false;
            sp.* = .{ .h = h, .ev = ev, .at = at, .info = .{ .timeout = std.math.maxInt(i64), .count = 1, .exclusive = 0, .handle = h, .events = afdMask(events), .status = .SUCCESS }, .iosb = undefined };
            sp.iosb.u.Status = .PENDING;
            const st = win.ntdll.NtDeviceIoControlFile(h, ev, null, null, &sp.iosb, win.IOCTL.AFD.POLL, &sp.info, @sizeOf(AfdPollInfo), &sp.info, @sizeOf(AfdPollInfo));
            return st == .SUCCESS or st == .PENDING;
        }

        /// The poll bits it got (0: none); a poll still running is canceled first.
        fn finish(sp: *SockPoll) i16 {
            if (kernel32.WaitForSingleObject(sp.ev, 0) != 0) {
                var cancel: win.IO_STATUS_BLOCK = undefined;
                _ = win.ntdll.NtCancelIoFileEx(sp.h, &sp.iosb, &cancel);
                _ = kernel32.WaitForSingleObject(sp.ev, 0xFFFFFFFF);
            }
            if (sp.iosb.u.Status != .SUCCESS or sp.info.count == 0) return 0;
            return afdRevents(sp.info.events);
        }
    };

    fn ioEvent() ?win.HANDLE {
        if (io_event == null) io_event = kernel32.CreateEventW(null, .TRUE, .FALSE, null);
        return io_event;
    }

    /// One AFD request on `h`; waits when it is pending (a nonblocking endpoint rarely pends).
    fn afdCall(h: win.HANDLE, code: win.CTL_CODE, in: *const anyopaque, in_len: u32, iosb: *win.IO_STATUS_BLOCK) win.NTSTATUS {
        const ev = ioEvent() orelse return .INSUFFICIENT_RESOURCES;
        iosb.u.Status = .PENDING;
        var st = win.ntdll.NtDeviceIoControlFile(h, ev, null, null, iosb, code, in, in_len, null, 0);
        if (st == .PENDING) {
            _ = kernel32.WaitForSingleObject(ev, 0xFFFFFFFF);
            st = iosb.u.Status;
        }
        return st;
    }

    fn sockErr(st: win.NTSTATUS) usize {
        return switch (st) {
            .DEVICE_NOT_READY, .CANT_WAIT => fail(.AGAIN),
            .CONNECTION_RESET, .CONNECTION_ABORTED, .REMOTE_DISCONNECT, .LOCAL_DISCONNECT, .CONNECTION_DISCONNECTED, .PIPE_BROKEN => fail(.CONNRESET),
            .INVALID_CONNECTION => fail(.NOTCONN),
            else => fail(.IO),
        };
    }

    /// A connected socket of `std.Io` as an fd, its endpoint nonblocking (sends and receives
    /// that cannot go now give `AGAIN`, as with `MSG_DONTWAIT`).
    pub fn socketFd(h: win.HANDLE) i32 {
        const info: win.AFD.INFORMATION = .{ .InformationType = .NONBLOCKING_MODE, .Information = .{ .Boolean = .TRUE } };
        var iosb: win.IO_STATUS_BLOCK = undefined;
        _ = afdCall(h, win.IOCTL.AFD.SET_INFORMATION, &info, @sizeOf(win.AFD.INFORMATION), &iosb);
        const rc = add(.socket, h, null);
        if (winsys.errno(rc) != .SUCCESS) return -1;
        return @intCast(rc);
    }

    pub fn recvfrom(fd: i32, buf: [*]u8, len: usize, flags: u32, addr: ?*sockaddr, alen: ?*socklen_t) usize {
        _ = flags;
        _ = addr;
        _ = alen;
        const e = get(fd) orelse return fail(.BADF);
        if (e.kind != .socket) return fail(.NOTSOCK);
        const b: [1]win.AFD.WSABUF(.@"var") = .{.{ .len = @intCast(@min(len, 1 << 30)), .buf = buf }};
        const info: win.AFD.RECV_INFO = .{ .BufferArray = &b, .BufferCount = 1, .AfdFlags = .{}, .TdiFlags = .{ .NORMAL = true } };
        var iosb: win.IO_STATUS_BLOCK = undefined;
        const st = afdCall(e.h.?, win.IOCTL.AFD.RECEIVE, &info, @sizeOf(win.AFD.RECV_INFO), &iosb);
        if (st == .SUCCESS) return iosb.Information;
        if (st == .GRACEFUL_DISCONNECT) return 0;
        return sockErr(st);
    }

    pub fn sendto(fd: i32, buf: [*]const u8, len: usize, flags: u32, addr: ?*const sockaddr, alen: socklen_t) usize {
        _ = flags;
        _ = addr;
        _ = alen;
        const e = get(fd) orelse return fail(.BADF);
        if (e.kind != .socket) return fail(.NOTSOCK);
        const b: [1]win.AFD.WSABUF(.@"const") = .{.{ .len = @intCast(@min(len, 1 << 30)), .buf = buf }};
        const info: win.AFD.SEND_INFO = .{ .BufferArray = &b, .BufferCount = 1, .AfdFlags = .{}, .TdiFlags = .{} };
        var iosb: win.IO_STATUS_BLOCK = undefined;
        const st = afdCall(e.h.?, win.IOCTL.AFD.SEND, &info, @sizeOf(win.AFD.SEND_INFO), &iosb);
        if (st == .SUCCESS) return iosb.Information;
        return sockErr(st);
    }

    pub fn shutdown(fd: i32, how: i32) usize {
        const e = get(fd) orelse return fail(.BADF);
        if (e.kind != .socket) return fail(.NOTSOCK);
        const info: win.AFD.PARTIAL_DISCONNECT_INFO = .{ .DisconnectMode = .{ .SEND = how != SHUT.RD, .RECEIVE = how != SHUT.WR }, .Timeout = -1 };
        var iosb: win.IO_STATUS_BLOCK = undefined;
        const st = afdCall(e.h.?, win.IOCTL.AFD.PARTIAL_DISCONNECT, &info, @sizeOf(win.AFD.PARTIAL_DISCONNECT_INFO), &iosb);
        return if (st == .SUCCESS) 0 else sockErr(st);
    }

    pub fn setsockopt(fd: i32, level: i32, optname: u32, optval: [*]const u8, optlen: socklen_t) usize {
        const e = get(fd) orelse return fail(.BADF);
        if (e.kind != .socket) return fail(.NOTSOCK);
        // Linux's IPPROTO.TCP and TCP.NODELAY are Winsock's too (6, 1).
        const info: win.AFD.SOCKOPT_INFO = .{ .mode = .set, .level = level, .optname = optname, .optval = optval, .optlen = optlen };
        var iosb: win.IO_STATUS_BLOCK = undefined;
        const st = afdCall(e.h.?, win.IOCTL.AFD.SOCKOPT, &info, @sizeOf(win.AFD.SOCKOPT_INFO), &iosb);
        return if (st == .SUCCESS) 0 else sockErr(st);
    }

    // ---- processes

    pub const Spawned = struct { pid: i32, proc: i32, job: i32, stdin: i32, stdout: i32, stderr: i32 };

    /// One child at a time makes its handles inheritable, so no other child gets them.
    var spawn_lock: win.SRWLOCK = .{};

    /// Start `exe` (a full path) with `argv` (its command line by the C runtime's quoting) in
    /// `cwd` ("": the host's), suspended, in a new job object (a kill ends its whole tree), then
    /// running. `pipes`: stdin, stdout and (with `capture_err`) stderr through pipes (fds, the
    /// parent's ends); else the child has no standard handles. Not captured stderr: the host's.
    pub fn spawn(gpa: std.mem.Allocator, exe: []const u8, argv: []const []const u8, cwd: []const u8, pipes: bool, capture_err: bool) !Spawned {
        var line: std.ArrayList(u8) = .empty;
        defer line.deinit(gpa);
        for (argv, 0..) |a, k| {
            if (k > 0) try line.append(gpa, ' ');
            try quoteArg(gpa, &line, a);
        }
        const wline = try std.unicode.wtf8ToWtf16LeAllocZ(gpa, line.items);
        defer gpa.free(wline);
        const wexe = try std.unicode.wtf8ToWtf16LeAllocZ(gpa, exe);
        defer gpa.free(wexe);
        const wcwd: ?[:0]u16 = if (cwd.len > 0) try std.unicode.wtf8ToWtf16LeAllocZ(gpa, cwd) else null;
        defer if (wcwd) |w| gpa.free(w);

        var out: Spawned = .{ .pid = 0, .proc = -1, .job = -1, .stdin = -1, .stdout = -1, .stderr = -1 };
        // Child ends: [stdin read, stdout write, stderr write]; parent ends are fds.
        var child_ends: [3]?win.HANDLE = .{ null, null, null };
        defer for (child_ends) |h| if (h) |x| {
            _ = kernel32.CloseHandle(x);
        };
        errdefer for ([_]i32{ out.stdin, out.stdout, out.stderr, out.proc, out.job }) |fd| if (fd >= 0) {
            _ = close(fd);
        };
        if (pipes) {
            for (0..3) |k| {
                if (k == 2 and !capture_err) {
                    // The host's stderr, duplicated so that it can be inherited.
                    const pp = win.peb().ProcessParameters;
                    const herr = @as(*const ?win.HANDLE, @ptrCast(&pp.hStdError)).* orelse continue;
                    var dup: win.HANDLE = undefined;
                    if (kernel32.DuplicateHandle(win.current_process, herr, win.current_process, &dup, 0, .FALSE, 2).toBool()) child_ends[2] = dup;
                    continue;
                }
                var r: win.HANDLE = undefined;
                var w: win.HANDLE = undefined;
                if (!kernel32.CreatePipe(&r, &w, null, 64 * 1024).toBool()) return error.SystemResources;
                const mine = if (k == 0) w else r;
                child_ends[k] = if (k == 0) r else w;
                const rc = add(if (k == 0) .pipe_w else .pipe_r, mine, null);
                if (winsys.errno(rc) != .SUCCESS) {
                    _ = kernel32.CloseHandle(mine);
                    return error.SystemResources;
                }
                const fd: i32 = @intCast(rc);
                switch (k) {
                    0 => out.stdin = fd,
                    1 => out.stdout = fd,
                    else => out.stderr = fd,
                }
            }
        }
        var si: win.STARTUPINFOW = std.mem.zeroes(win.STARTUPINFOW);
        si.cb = @sizeOf(win.STARTUPINFOW);
        if (pipes) {
            si.dwFlags = 0x100; // STARTF_USESTDHANDLES
            si.hStdInput = child_ends[0];
            si.hStdOutput = child_ends[1];
            si.hStdError = child_ends[2];
        }
        var pi: win.PROCESS.INFORMATION = undefined;
        win.ntdll.RtlAcquireSRWLockExclusive(&spawn_lock);
        for (child_ends) |h| if (h) |x| {
            _ = kernel32.SetHandleInformation(x, 1, 1);
        };
        const ok = win.kernel32.CreateProcessW(wexe.ptr, wline.ptr, null, null, .fromBool(pipes), .{ .create_suspended = true }, null, if (wcwd) |w| w.ptr else null, &si, &pi);
        const code = @backingInt(win.GetLastError());
        for (child_ends) |h| if (h) |x| {
            _ = kernel32.SetHandleInformation(x, 1, 0);
        };
        win.ntdll.RtlReleaseSRWLockExclusive(&spawn_lock);
        if (!ok.toBool()) return switch (errOf(code)) {
            .NOENT, .NOTDIR => error.NotFound,
            .ACCES => error.Denied,
            else => error.ExecFailed,
        };
        if (kernel32.CreateJobObjectW(null, null)) |job| {
            if (kernel32.AssignProcessToJobObject(job, pi.hProcess).toBool()) {
                const rc = add(.job, job, null);
                if (winsys.errno(rc) == .SUCCESS) out.job = @intCast(rc) else _ = kernel32.CloseHandle(job);
            } else _ = kernel32.CloseHandle(job);
        }
        _ = kernel32.ResumeThread(pi.hThread);
        _ = kernel32.CloseHandle(pi.hThread);
        const prc = add(.process, pi.hProcess, null);
        if (winsys.errno(prc) != .SUCCESS) {
            _ = kernel32.TerminateProcess(pi.hProcess, 1);
            _ = kernel32.CloseHandle(pi.hProcess);
            return error.SystemResources;
        }
        out.proc = @intCast(prc);
        out.pid = @bitCast(pi.dwProcessId);
        return out;
    }

    /// One argument of a command line, as the C runtime's `argv` parser reads it back.
    pub fn quoteArg(gpa: std.mem.Allocator, line: *std.ArrayList(u8), a: []const u8) !void {
        if (a.len > 0 and std.mem.indexOfAny(u8, a, " \t\n\x0b\"") == null) return line.appendSlice(gpa, a);
        try line.append(gpa, '"');
        var slashes: usize = 0;
        for (a) |c| {
            if (c == '\\') {
                slashes += 1;
                continue;
            }
            if (c == '"') {
                try line.appendNTimes(gpa, '\\', slashes * 2 + 1);
            } else {
                try line.appendNTimes(gpa, '\\', slashes);
            }
            slashes = 0;
            try line.append(gpa, c);
        }
        try line.appendNTimes(gpa, '\\', slashes * 2);
        try line.append(gpa, '"');
    }

    /// The exit code of the child of `proc_fd`, or null while it runs (`block`: wait for its end).
    pub fn exitCode(proc_fd: i32, block: bool) ?i32 {
        const h = handleOf(proc_fd) orelse return 0;
        if (kernel32.WaitForSingleObject(h, if (block) 0xFFFFFFFF else 0) != 0) return null;
        var code: u32 = 0;
        if (!kernel32.GetExitCodeProcess(h, &code).toBool()) return 1;
        return @bitCast(code);
    }

    /// End the child's job (its whole tree) or, without a job, the child, with exit code `code`.
    pub fn terminate(proc_fd: i32, job_fd: i32, code: u32) void {
        if (handleOf(job_fd)) |j| if (kernel32.TerminateJobObject(j, code).toBool()) return;
        if (handleOf(proc_fd)) |p| _ = kernel32.TerminateProcess(p, code);
    }

    /// The path of `name` as `CreateProcessW` takes it: as given when it has a directory part,
    /// else the first `NAME`, `NAME.exe` or `NAME.com` (no extension given) in `PATH`.
    pub fn findProgram(gpa: std.mem.Allocator, name: []const u8) ![:0]u8 {
        const has_ext = std.mem.indexOfScalar(u8, baseName(name), '.') != null or (name.len > 4 and std.ascii.eqlIgnoreCase(name[name.len - 4 ..], ".exe"));
        const exts: []const []const u8 = if (has_ext) &.{""} else &.{ ".exe", ".com" };
        if (std.mem.indexOfAny(u8, name, "/\\:") != null) {
            for (exts) |x| {
                const full = try std.mem.concatWithSentinel(gpa, u8, &.{ name, x }, 0);
                if (isFile(full)) return full;
                gpa.free(full);
            }
            return error.NotFound;
        }
        const path = if (std.c.getenv("PATH")) |p| std.mem.span(p) else "";
        var it = std.mem.splitScalar(u8, path, ';');
        while (it.next()) |dir| {
            if (dir.len == 0) continue;
            for (exts) |x| {
                const full = try std.fmt.allocPrintSentinel(gpa, "{s}\\{s}{s}", .{ std.mem.trimEnd(u8, dir, "\\/"), name, x }, 0);
                if (isFile(full)) return full;
                gpa.free(full);
            }
        }
        return error.NotFound;
    }

    fn isFile(path: [:0]const u8) bool {
        var wb: [PATH_W]u16 = undefined;
        const w = wide(&wb, path) orelse return false;
        const a = kernel32.GetFileAttributesW(w.ptr);
        return a != win.INVALID_FILE_ATTRIBUTES and a & ATTR_DIRECTORY == 0;
    }

    /// Start `argv` (found by `findProgram`) and forget it: no pipes, no wait.
    pub fn spawnDetached(gpa: std.mem.Allocator, argv: []const []const u8) void {
        const exe = findProgram(gpa, argv[0]) catch return;
        defer gpa.free(exe);
        const s = spawn(gpa, exe, argv, "", false, false) catch return;
        _ = close(s.proc);
        if (s.job >= 0) _ = close(s.job);
    }

    pub fn selfExe(buf: []u8) ?[]const u8 {
        var wb: [PATH_W]u16 = undefined;
        const n = kernel32.GetModuleFileNameW(null, &wb, PATH_W);
        if (n == 0 or n >= PATH_W) return null;
        if (std.unicode.calcWtf8Len(wb[0..n]) > buf.len) return null;
        return buf[0..std.unicode.wtf16LeToWtf8(buf, wb[0..n])];
    }

    // ---- the POSIX calls Windows has not got (the callers have Windows branches)

    pub fn fork() usize {
        return fail(.NOSYS);
    }
    pub fn execve(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) usize {
        _ = path;
        _ = argv;
        _ = envp;
        return fail(.NOSYS);
    }
    pub fn dup2(old: i32, new: i32) usize {
        _ = old;
        _ = new;
        return fail(.NOSYS);
    }
    pub fn setpgid(pid: pid_t, pgid: pid_t) usize {
        _ = pid;
        _ = pgid;
        return fail(.NOSYS);
    }
    pub fn setsid() usize {
        return fail(.NOSYS);
    }
    pub fn chdir(path: [*:0]const u8) usize {
        _ = path;
        return fail(.NOSYS);
    }
    pub fn wait4(pid: pid_t, status: *i32, flags: u32, usage: ?*rusage) usize {
        _ = pid;
        _ = status;
        _ = flags;
        _ = usage;
        return fail(.CHILD);
    }
    pub fn waitpid(pid: pid_t, status: *i32, flags: u32) usize {
        return wait4(pid, status, flags, null);
    }
    pub fn kill(pid: pid_t, sig: L.SIG) usize {
        _ = pid;
        _ = sig;
        return fail(.NOSYS);
    }
    pub fn getrusage(who: i32, usage: *rusage) usize {
        _ = who;
        _ = usage;
        return fail(.NOSYS);
    }
    pub fn socketpair(domain: u32, kind: u32, protocol: u32, sv: *[2]i32) usize {
        _ = domain;
        _ = kind;
        _ = protocol;
        _ = sv;
        return fail(.NOSYS);
    }
    pub fn readlink(path: [*:0]const u8, buf: [*]u8, size: usize) usize {
        _ = path;
        _ = buf;
        _ = size;
        return fail(.NOSYS);
    }
    pub fn sigaction(sig: L.SIG, act: ?*const Sigaction, old: ?*Sigaction) usize {
        _ = sig;
        _ = act;
        _ = old;
        return fail(.NOSYS);
    }
    pub fn exit(code: i32) noreturn {
        exitNow(code);
    }
    pub fn exit_group(code: i32) noreturn {
        exitNow(code);
    }

    // ---- Win32 records

    pub const ByHandleInfo = extern struct {
        attrs: u32,
        create_lo: u32,
        create_hi: u32,
        access_lo: u32,
        access_hi: u32,
        write_lo: u32,
        write_hi: u32,
        volume: u32,
        size_hi: u32,
        size_lo: u32,
        links: u32,
        index_hi: u32,
        index_lo: u32,
    };

    const FindData = extern struct {
        attrs: u32,
        create: [2]u32,
        access: [2]u32,
        write: [2]u32,
        size_hi: u32,
        size_lo: u32,
        reserved0: u32,
        reserved1: u32,
        name: [260]u16,
        alt: [14]u16,
    };

    const Overlapped = extern struct {
        Internal: usize = 0,
        InternalHigh: usize = 0,
        Offset: u32 = 0,
        OffsetHigh: u32 = 0,
        hEvent: ?win.HANDLE = null,
    };

    const KeyEvent = extern struct {
        down: win.BOOL,
        repeat: u16,
        vkey: u16,
        vscan: u16,
        char: u16,
        state: u32,
    };

    const InputRecord = extern struct {
        event_type: u16,
        key: KeyEvent,
    };
};

// ---------------------------------------------------------------- tests

const testing = std.testing;

test "EventFd: signal, wait, consume" {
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
    var dbuf: [4096]u8 = undefined;
    const tmp_var = if (is_windows) "TEMP" else "TMPDIR";
    const tmp = if (!builtin.link_libc) "." else if (std.c.getenv(tmp_var)) |t| std.mem.span(t) else ".";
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
    var buf: [4096]u8 = undefined;
    const exe = selfExe(&buf) orelse return error.NoExe;
    try testing.expect(std.fs.path.isAbsolute(exe));
    var out: [6][]const u8 = undefined;
    const argv = notifyArgv("T", "B", &out) orelse {
        try testing.expect(is_windows);
        return;
    };
    try testing.expectEqualStrings("B", argv[argv.len - 1]);
    try testing.expectEqualStrings("T", argv[argv.len - 2]);
}

/// The thread count once it has been the same for about 100 ms (at most 3 s): threads of earlier
/// tests may still be ending.
fn settledThreadCount() usize {
    var last = threadCount().?;
    var same: usize = 0;
    var waited: usize = 0;
    while (same < 10 and waited < 300) : (waited += 1) {
        sleepNs(10 * std.time.ns_per_ms);
        const now = threadCount().?;
        if (now == last) same += 1 else {
            last = now;
            same = 0;
        }
    }
    return last;
}

/// Poll the thread count until it is `want` (at most 3 s); returns the last count read.
fn waitThreadCount(want: usize) usize {
    var n = threadCount().?;
    var waited: usize = 0;
    while (n != want and waited < 300) : (waited += 1) {
        sleepNs(10 * std.time.ns_per_ms);
        n = threadCount().?;
    }
    return n;
}

test "threadCount and fdCount: a thread and a file are counted while they are there" {
    if (comptime is_darwin) return error.SkipZigTest;
    const t0 = settledThreadCount();
    const f0 = fdCount().?;
    var ev = try EventFd.init();
    defer ev.deinit();
    const f1 = fdCount().?;
    try testing.expect(f1 > f0);
    const T = struct {
        fn run(e: *EventFd) void {
            _ = e.wait(10_000);
        }
    };
    const th = try std.Thread.spawn(.{}, T.run, .{&ev});
    try testing.expectEqual(t0 + 1, waitThreadCount(t0 + 1));
    ev.signal();
    th.join();
    try testing.expectEqual(t0, waitThreadCount(t0));
    ev.deinit();
    ev = try EventFd.init();
    try testing.expectEqual(f1, fdCount().?);
}

test "Windows command lines: each argument comes back as it was (the C runtime's rules; pure, run on every OS)" {
    const gpa = testing.allocator;
    const Case = struct { arg: []const u8, want: []const u8 };
    const cases = [_]Case{
        .{ .arg = "plain", .want = "plain" },
        .{ .arg = "", .want = "\"\"" },
        .{ .arg = "two words", .want = "\"two words\"" },
        .{ .arg = "say \"hi\"", .want = "\"say \\\"hi\\\"\"" },
        .{ .arg = "C:\\dir with space\\", .want = "\"C:\\dir with space\\\\\"" },
        .{ .arg = "a\\\\\"b", .want = "\"a\\\\\\\\\\\"b\"" },
        .{ .arg = "C:\\no\\space", .want = "C:\\no\\space" },
        .{ .arg = "tab\there", .want = "\"tab\there\"" },
    };
    for (cases) |c| {
        var line: std.ArrayList(u8) = .empty;
        defer line.deinit(gpa);
        try winsys.quoteArg(gpa, &line, c.arg);
        try testing.expectEqualStrings(c.want, line.items);
    }
}

test "Windows stat, poll and error records (pure, run on every OS)" {
    // 2023-11-14 22:13:20 UTC as a FILETIME, a 5 GiB file, file index 0x1_0000_0002.
    const ft: u64 = 116_444_736_000_000_000 + 17_000_000_000_000_000 + 5;
    var info: winsys.ByHandleInfo = std.mem.zeroes(winsys.ByHandleInfo);
    info.write_lo = @truncate(ft);
    info.write_hi = @truncate(ft >> 32);
    info.size_hi = 1;
    info.size_lo = 0x4000_0000;
    info.index_hi = 1;
    info.index_lo = 2;
    var st: Stat = undefined;
    winsys.statOf(&info, &st);
    try testing.expectEqual(Kind.file, st.kind);
    try testing.expectEqual(@as(u64, 5 << 30), st.size);
    try testing.expectEqual(@as(i128, 1_700_000_000) * std.time.ns_per_s + 500, st.mtime_ns);
    try testing.expectEqual(@as(u64, 0x1_0000_0002), st.ino);
    info.attrs = 0x10;
    winsys.statOf(&info, &st);
    try testing.expectEqual(Kind.dir, st.kind);
    info.attrs = 0x10 | 0x400;
    winsys.statOf(&info, &st);
    try testing.expectEqual(Kind.link, st.kind);
    const P = std.os.linux.POLL;
    // In: data, an accept, the peer's end; out: room to send; a reset is in, hang-up and error.
    try testing.expect(winsys.afdMask(P.IN) & 0x1 != 0 and winsys.afdMask(P.IN) & 0x8 != 0 and winsys.afdMask(P.IN) & 0x4 == 0);
    try testing.expect(winsys.afdMask(P.OUT) & 0x4 != 0 and winsys.afdMask(P.OUT) & 0x1 == 0);
    try testing.expectEqual(@as(i16, P.IN), winsys.afdRevents(0x1));
    try testing.expectEqual(@as(i16, P.IN), winsys.afdRevents(0x8));
    try testing.expectEqual(@as(i16, P.OUT), winsys.afdRevents(0x4));
    try testing.expectEqual(@as(i16, P.IN | P.HUP | P.ERR), winsys.afdRevents(0x10));
    try testing.expectEqual(@as(i16, P.OUT | P.ERR), winsys.afdRevents(0x100));
    try testing.expectEqual(@as(i16, P.NVAL), winsys.afdRevents(0x20));
    try testing.expectEqual(std.os.linux.E.NOENT, winsys.errOf(2));
    try testing.expectEqual(std.os.linux.E.NOENT, winsys.errOf(3));
    try testing.expectEqual(std.os.linux.E.ACCES, winsys.errOf(32));
    try testing.expectEqual(std.os.linux.E.EXIST, winsys.errOf(183));
    try testing.expectEqual(std.os.linux.E.NOTEMPTY, winsys.errOf(145));
    try testing.expectEqual(std.os.linux.E.PIPE, winsys.errOf(109));
    try testing.expectEqual(std.os.linux.E.IO, winsys.errOf(31));
}
