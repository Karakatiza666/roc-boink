//! The OS reduced-motion setting of the window host: GNOME's `enable-animations`
//! (`gsettings get org.gnome.desktop.interface enable-animations`; `false` asks for less
//! motion). `BOINK_REDUCED_MOTION` overrides it: any value but "" and "0" reduces, "0"
//! does not. No `gsettings`, no schema, an error or no answer in 500 ms: full motion. Windows:
//! `SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION)` (false asks for less motion).
//! The host reads it at start and when the app gets the focus again (loop.zig).
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;

const gsettings = [_:null]?[*:0]const u8{ "gsettings", "get", "org.gnome.desktop.interface", "enable-animations" };
const TIMEOUT_MS = 500;

/// `BOINK_REDUCED_MOTION` when it is set, else null (ask the OS).
pub fn fromEnv(value: ?[]const u8) ?bool {
    const v = value orelse return null;
    if (v.len == 0) return null;
    return !std.mem.eql(u8, v, "0");
}

/// True when the desktop asks for less motion.
pub fn fromSystem() bool {
    if (os.is_windows) {
        var on: std.os.windows.BOOL = .TRUE;
        if (!SystemParametersInfoW(0x1042, 0, &on, 0).toBool()) return false;
        return !on.toBool();
    }
    return query(&gsettings, std.mem.span(std.c.environ));
}

extern "user32" fn SystemParametersInfoW(action: u32, param: u32, value: ?*anyopaque, flags: u32) callconv(.winapi) std.os.windows.BOOL;

/// Run `argv` (found on PATH) and read its answer: true only for `false`.
fn query(argv: [*:null]const ?[*:0]const u8, env: []const ?[*:0]u8) bool {
    var fds: [2]i32 = undefined;
    if (sys.errno(sys.pipe2(&fds, .{ .CLOEXEC = true })) != .SUCCESS) return false;
    defer _ = sys.close(fds[0]);
    // The PATH search is done before the fork: the child only makes system calls.
    var path: []const u8 = "/usr/local/bin:/usr/bin:/bin";
    for (env) |e| {
        const kv = std.mem.span(e orelse continue);
        if (std.mem.startsWith(u8, kv, "PATH=")) path = kv[5..];
    }
    const name = std.mem.span(argv[0].?);
    var exe_buf: [4096]u8 = undefined;
    const exe: [*:0]const u8 = if (std.mem.findScalar(u8, name, '/') != null) argv[0].? else blk: {
        var dirs = std.mem.tokenizeScalar(u8, path, ':');
        while (dirs.next()) |d| {
            const full = std.fmt.bufPrintSentinel(&exe_buf, "{s}/{s}", .{ d, name }, 0) catch continue;
            if (sys.errno(sys.access(full, sys.X_OK)) == .SUCCESS) break :blk full.ptr;
        }
        _ = sys.close(fds[1]);
        return false;
    };
    const rc = sys.fork();
    if (sys.errno(rc) != .SUCCESS) {
        _ = sys.close(fds[1]);
        return false;
    }
    if (rc == 0) {
        _ = sys.dup2(fds[1], 1);
        const nul = sys.open("/dev/null", .{ .ACCMODE = .WRONLY }, 0);
        if (sys.errno(nul) == .SUCCESS) _ = sys.dup2(@intCast(nul), 2);
        const envp: [*:null]const ?[*:0]const u8 = @ptrCast(std.c.environ);
        _ = sys.execve(exe, argv, envp);
        os.exitNow(127);
    }
    _ = sys.close(fds[1]);
    const pid: i32 = @intCast(rc);
    var buf: [16]u8 = undefined;
    var n: usize = 0;
    var p = [_]sys.pollfd{.{ .fd = fds[0], .events = sys.POLL.IN, .revents = 0 }};
    const ended = while (n < buf.len) {
        if (sys.poll(&p, 1, TIMEOUT_MS) != 1) break false;
        const got = sys.read(fds[0], buf[n..].ptr, buf.len - n);
        if (sys.errno(got) != .SUCCESS) break false;
        if (got == 0) break true;
        n += got;
    } else false;
    if (!ended) _ = sys.kill(pid, .KILL);
    var status: i32 = 0;
    while (sys.errno(sys.waitpid(pid, &status, 0)) == .INTR) {}
    return ended and std.mem.eql(u8, std.mem.trim(u8, buf[0..n], " \r\n"), "false");
}

test "BOINK_REDUCED_MOTION overrides the system" {
    try std.testing.expectEqual(@as(?bool, null), fromEnv(null));
    try std.testing.expectEqual(@as(?bool, null), fromEnv(""));
    try std.testing.expectEqual(@as(?bool, false), fromEnv("0"));
    try std.testing.expectEqual(@as(?bool, true), fromEnv("1"));
}

test "the answer of gsettings: false asks for less motion" {
    var env = [_]?[*:0]u8{@constCast("PATH=/usr/bin:/bin")};
    const echo_false = [_:null]?[*:0]const u8{ "echo", "false" };
    const echo_true = [_:null]?[*:0]const u8{ "echo", "true" };
    const failing = [_:null]?[*:0]const u8{"false"};
    const missing = [_:null]?[*:0]const u8{"boink-no-such-gsettings"};
    const slow = [_:null]?[*:0]const u8{ "sleep", "5" };
    try std.testing.expect(query(&echo_false, &env));
    try std.testing.expect(!query(&echo_true, &env));
    try std.testing.expect(!query(&failing, &env));
    try std.testing.expect(!query(&missing, &env));
    try std.testing.expect(!query(&slow, &env));
}
