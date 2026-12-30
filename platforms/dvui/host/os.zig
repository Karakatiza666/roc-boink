//! The OS layer of the DVUI host (docs/DVUI_PARITY_DESIGN.md 8): every call of the host to
//! the operating system goes through this file. The shared part (raw calls, clocks, futex, wake
//! fd, stat, directory entries, exit, children's fds) is hostlib/io/os.zig (module `hostio`); this
//! file names it again and adds the parts that only the DVUI host has.
//!
//! | Part | Linux | macOS (Darwin) | Windows |
//! |---|---|---|---|
//! | Stderr (`writeStderr`) | `write(2)` | `write(2)` | `WriteFile` of the PEB's stderr handle |
//! | Counts, environment, signals (`threadCount`, `fdCount`, `setEnv`, `onSignal`) | /proc/self/task, /proc/self/fd, `setenv`, `sigaction` | none, none, `setenv`, `sigaction` | the threads that start in the executable, the OS layer's fds, `_putenv_s`, no signals |
//! | Paths, open, notify (`appDir`, `open_cmd`, `notifyArgv`) | XDG dirs, `xdg-open`, `notify-send` | `~/Library/Application Support`, `~/Library/Logs`, `open`, `osascript` | `%LOCALAPPDATA%\<app>`, `%LOCALAPPDATA%\<app>\Logs`, `rundll32 url.dll,FileProtocolHandler`, none (an error answer) |
//!
//! Code that only Linux has (inotify in `watch.zig`, the pure-loop timer of `guard.zig`, the
//! Wayland decorations of `decor.zig`) stays behind `is_linux`.
const std = @import("std");
const win = std.os.windows;
const io_os = @import("hostio").os;

pub const is_linux = io_os.is_linux;
pub const is_darwin = io_os.is_darwin;
pub const is_windows = io_os.is_windows;
pub const sys = io_os.sys;
pub const darwin = io_os.darwin;
pub const winsys = io_os.winsys;
pub const kernel32 = io_os.kernel32;
pub const E = io_os.E;
pub const errno = io_os.errno;
pub const SIG = io_os.SIG;
pub const monoNs = io_os.monoNs;
pub const wallClock = io_os.wallClock;
pub const sleepNs = io_os.sleepNs;
pub const futexWait = io_os.futexWait;
pub const futexWake = io_os.futexWake;
pub const EventFd = io_os.EventFd;
pub const Stat = io_os.Stat;
pub const statAt = io_os.statAt;
pub const DirIter = io_os.DirIter;
pub const selfExe = io_os.selfExe;
pub const exitNow = io_os.exitNow;
pub const closeFrom = io_os.closeFrom;
pub const pidfdOpen = io_os.pidfdOpen;
pub const baseName = io_os.baseName;

// ---------------------------------------------------------------- process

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
// ---------------------------------------------------------------- tests

const testing = std.testing;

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
