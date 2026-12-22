//! The OS reduced-motion setting of the window host: GNOME's `enable-animations`
//! (`gsettings get org.gnome.desktop.interface enable-animations`; `false` asks for less
//! motion). `BOINK_REDUCED_MOTION` overrides it: any value but "" and "0" reduces, "0"
//! does not. No `gsettings`, no schema, an error or no answer in 500 ms: full motion.
//! The host reads it at start and when the app gets the focus again (loop.zig).
const std = @import("std");
const linux = std.os.linux;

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
    return query(&gsettings, std.mem.span(std.c.environ));
}

/// Run `argv` (found on PATH) and read its answer: true only for `false`.
fn query(argv: [*:null]const ?[*:0]const u8, env: []const ?[*:0]u8) bool {
    var fds: [2]i32 = undefined;
    if (linux.errno(linux.pipe2(&fds, .{ .CLOEXEC = true })) != .SUCCESS) return false;
    defer _ = linux.close(fds[0]);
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
            if (linux.errno(linux.access(full, linux.X_OK)) == .SUCCESS) break :blk full.ptr;
        }
        _ = linux.close(fds[1]);
        return false;
    };
    const rc = linux.fork();
    if (linux.errno(rc) != .SUCCESS) {
        _ = linux.close(fds[1]);
        return false;
    }
    if (rc == 0) {
        _ = linux.dup2(fds[1], 1);
        const nul = linux.open("/dev/null", .{ .ACCMODE = .WRONLY }, 0);
        if (linux.errno(nul) == .SUCCESS) _ = linux.dup2(@intCast(nul), 2);
        const envp: [*:null]const ?[*:0]const u8 = @ptrCast(std.c.environ);
        _ = linux.execve(exe, argv, envp);
        linux.exit_group(127);
    }
    _ = linux.close(fds[1]);
    const pid: i32 = @intCast(rc);
    var buf: [16]u8 = undefined;
    var n: usize = 0;
    var p = [_]linux.pollfd{.{ .fd = fds[0], .events = linux.POLL.IN, .revents = 0 }};
    const ended = while (n < buf.len) {
        if (linux.poll(&p, 1, TIMEOUT_MS) != 1) break false;
        const got = linux.read(fds[0], buf[n..].ptr, buf.len - n);
        if (linux.errno(got) != .SUCCESS) break false;
        if (got == 0) break true;
        n += got;
    } else false;
    if (!ended) _ = linux.kill(pid, .KILL);
    var status: i32 = 0;
    while (linux.errno(linux.waitpid(pid, &status, 0)) == .INTR) {}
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
