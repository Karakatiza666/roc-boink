//! The app's log file and crash file (docs/gpu/improve-C-effects-tooling.md 7.3,
//! DESIGN.md "Batch 3C"). An app started from a launcher has no visible standard
//! error, so every line the host writes there for the user (task failures, task
//! crashes, the watchdog, busy tasks, fatal errors) also goes to
//! `$XDG_STATE_HOME/<app>/log` (default `~/.local/state/<app>/log`), each line with
//! the wall time. Over 1 MiB at the start, the log is renamed to `log.1` (one old file
//! is kept). `<app>` is `BOINK_APP_NAME` or the executable's name.
//!
//! On a fatal error (`guard.fatal`: a crash on the main stack, a stack overflow in host
//! code, an impossible state) the host also writes `crash-<epoch ms>.txt` next to the
//! log: the message, the last 50 host events (the task trace lines, kept in a ring in
//! real mode even without `--boink-trace`) and the live tasks with their paths.
//!
//! Real mode only (the window and `--boink-run`): test modes (`--boink-test`, `--script`,
//! `--input`) set `BOINK_LOG=0`, and `BOINK_LOG=0` turns it off for an app too. Everything
//! here uses fixed buffers and raw syscalls, so `crash` is safe from a fatal path.
const std = @import("std");
const linux = std.os.linux;

const ROTATE_AT: u64 = 1 << 20;
const RING = 50;
const RING_LINE = 200;

var fd: i32 = -1;
var dir_buf: [4096]u8 = undefined;
var dir_len: usize = 0;
var ring: [RING][RING_LINE]u8 = undefined;
var ring_len: [RING]u8 = @splat(0);
var ring_next: usize = 0;
var ring_count: usize = 0;
var recording = false;

/// The live tasks for a crash file (set by `tasks.zig`): writes into `buf`, no allocation.
pub var dump_tasks: ?*const fn (buf: []u8) []const u8 = null;

fn envValue(name: [*:0]const u8) ?[]const u8 {
    const v = std.c.getenv(name) orelse return null;
    const s = std.mem.span(v);
    return if (s.len == 0) null else s;
}

/// `BOINK_APP_NAME`, else the executable's name (`buf` holds it).
pub fn appName(buf: []u8) []const u8 {
    if (envValue("BOINK_APP_NAME")) |n| return n;
    const n = linux.readlink("/proc/self/exe", buf.ptr, buf.len);
    if (linux.errno(n) != .SUCCESS) return "boink-app";
    const full = buf[0..n];
    return full[(std.mem.lastIndexOfScalar(u8, full, '/') orelse 0) + 1 ..];
}

/// The log's directory, or null when there is no home.
fn stateDir(buf: []u8) ?[:0]const u8 {
    var nbuf: [256]u8 = undefined;
    const app = appName(&nbuf);
    if (envValue("XDG_STATE_HOME")) |x| return std.fmt.bufPrintSentinel(buf, "{s}/{s}", .{ x, app }, 0) catch null;
    if (envValue("HOME")) |h| return std.fmt.bufPrintSentinel(buf, "{s}/.local/state/{s}", .{ h, app }, 0) catch null;
    return null;
}

pub fn enabled() bool {
    const v = envValue("BOINK_LOG") orelse return true;
    return !std.mem.eql(u8, v, "0");
}

/// Open the log (real mode start). Quiet when it cannot: a log must never stop an app.
pub fn open() void {
    if (fd >= 0 or !enabled()) return;
    const dir = stateDir(&dir_buf) orelse return;
    dir_len = dir.len;
    if (@import("jobs.zig").mkdirAll(dir)) |_| return;
    var pbuf: [4200]u8 = undefined;
    const path = std.fmt.bufPrintSentinel(&pbuf, "{s}/log", .{dir}, 0) catch return;
    var sx: linux.Statx = undefined;
    if (linux.errno(linux.statx(linux.AT.FDCWD, path.ptr, 0, .{ .SIZE = true }, &sx)) == .SUCCESS and sx.size > ROTATE_AT) {
        var obuf: [4200]u8 = undefined;
        const old = std.fmt.bufPrintSentinel(&obuf, "{s}/log.1", .{dir}, 0) catch return;
        _ = linux.renameat(linux.AT.FDCWD, path.ptr, linux.AT.FDCWD, old.ptr);
    }
    const rc = linux.openat(linux.AT.FDCWD, path.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .APPEND = true, .CLOEXEC = true }, 0o644);
    if (linux.errno(rc) != .SUCCESS) return;
    fd = @intCast(rc);
    recording = true;
}

/// Close the log (real mode end, before the exit check counts fds).
pub fn close() void {
    if (fd >= 0) _ = linux.close(fd);
    fd = -1;
    recording = false;
    ring_count = 0;
    ring_next = 0;
}

fn writeAll(f: i32, bytes: []const u8) void {
    var rest = bytes;
    while (rest.len > 0) {
        const n = linux.write(f, rest.ptr, rest.len);
        if (linux.errno(n) != .SUCCESS or n == 0) return;
        rest = rest[n..];
    }
}

fn stamp(buf: []u8) []const u8 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.REALTIME, &ts);
    const es = std.time.epoch.EpochSeconds{ .secs = @intCast(ts.sec) };
    const day = es.getEpochDay().calculateYearDay();
    const md = day.calculateMonthDay();
    const s = es.getDaySeconds();
    return std.fmt.bufPrint(buf, "{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}Z ", .{
        day.year, md.month.numeric(), md.day_index + 1, s.getHoursIntoDay(), s.getMinutesIntoHour(), s.getSecondsIntoMinute(), @as(u64, @intCast(@divTrunc(ts.nsec, std.time.ns_per_ms))),
    }) catch "";
}

/// One line for the user: into the log file (the caller writes standard error).
pub fn line(text: []const u8) void {
    if (fd < 0) return;
    var buf: [64]u8 = undefined;
    var out: [4096]u8 = undefined;
    const t = std.mem.trimEnd(u8, text, "\n");
    const s = std.fmt.bufPrint(&out, "{s}{s}\n", .{ stamp(&buf), t }) catch {
        writeAll(fd, stamp(&buf));
        writeAll(fd, t);
        writeAll(fd, "\n");
        return;
    };
    writeAll(fd, s);
}

/// A host event for the crash file's ring (real mode, the log open).
pub fn event(comptime fmt: []const u8, args: anytype) void {
    if (!recording) return;
    const slot = &ring[ring_next];
    const s = std.fmt.bufPrint(slot, fmt, args) catch slot[0..];
    ring_len[ring_next] = @intCast(s.len);
    ring_next = (ring_next + 1) % RING;
    ring_count = @min(ring_count + 1, RING);
}

/// Write `crash-<ms>.txt` (fatal paths: fixed buffers only) and say where on stderr.
pub fn crash(msg: []const u8) void {
    if (fd < 0 or dir_len == 0) return;
    var mbuf: [700]u8 = undefined;
    line(std.fmt.bufPrint(&mbuf, "[host] FATAL: {s}", .{msg}) catch msg);
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.REALTIME, &ts);
    const now_ms = @as(i64, ts.sec) * 1000 + @divTrunc(ts.nsec, std.time.ns_per_ms);
    var pbuf: [4200]u8 = undefined;
    const path = std.fmt.bufPrintSentinel(&pbuf, "{s}/crash-{d}.txt", .{ dir_buf[0..dir_len], now_ms }, 0) catch return;
    const rc = linux.openat(linux.AT.FDCWD, path.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o644);
    if (linux.errno(rc) != .SUCCESS) return;
    const f: i32 = @intCast(rc);
    defer _ = linux.close(f);
    var sbuf: [64]u8 = undefined;
    var nbuf: [256]u8 = undefined;
    writeAll(f, "boink-dvui crash report\napp: ");
    writeAll(f, appName(&nbuf));
    writeAll(f, "\ntime: ");
    writeAll(f, stamp(&sbuf));
    writeAll(f, "\n\nmessage:\n  ");
    writeAll(f, msg);
    writeAll(f, "\n\nlast host events (oldest first):\n");
    var k: usize = 0;
    while (k < ring_count) : (k += 1) {
        const at = (ring_next + RING - ring_count + k) % RING;
        writeAll(f, "  ");
        writeAll(f, ring[at][0..ring_len[at]]);
        writeAll(f, "\n");
    }
    writeAll(f, "\nlive tasks:\n");
    if (dump_tasks) |d| {
        var tbuf: [8192]u8 = undefined;
        writeAll(f, d(&tbuf));
    }
    var lb: [4300]u8 = undefined;
    const note = std.fmt.bufPrint(&lb, "[host] crash report written to {s}\n", .{path}) catch "";
    writeAll(2, note);
}
