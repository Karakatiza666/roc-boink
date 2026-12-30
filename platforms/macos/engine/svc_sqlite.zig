//! SQLite: `Io` kinds 220 to 226 (design 0010, mac-services 3.9) on hostlib/sqlite, which runs
//! each database on a thread of its own. A task waits on its fiber for the completion, which
//! comes through the queue of the IO pool (`svc_io.zig`), so `await-work` of a test run delivers
//! it too.
//!
//! A database belongs to the innermost scope of the task that opened it: the scheduler holds
//! its id as a connection (`CONN`), and the end of the scope closes it (`closeScoped`). The
//! end or cancel of a task stops its statements and rolls its transaction back (`release`).
//!
//! `AppData(NAME)` is `<Application Support>/<app>/NAME` (`tasks.appSupportDir`); a test run
//! has a folder of its own in `$TMPDIR` for the whole process, so a `reload` keeps the data.
//!
//! macOS (system library) and the Linux test host (amalgamation), where the root declares
//! `boink_sqlite`; every other root answers status 3.
const std = @import("std");
const tasks = @import("tasks.zig");
const svc_io = @import("svc_io.zig");
const engine = @import("root.zig");

pub const on = svc_io.on and @hasDecl(@import("root"), "boink_sqlite") and @import("root").boink_sqlite;
const hs = if (on) @import("hostsqlite") else struct {};
const hostio = @import("hostio");

const TRACE = @hasDecl(@import("root"), "boink_test_entries");
const Answer = tasks.Answer;
const answer = tasks.answer;
const gpa = engine.heap;

/// The bit of a database in the scheduler's connection ids (child processes count from 1).
pub const CONN: u64 = 1 << 63;

var service: if (on) ?hs.Service else void = if (on) null else {};
/// The data folder of a test run, made at the first `AppData` open.
var test_dir: []u8 = &.{};

/// Stop the database threads (after every task ended, before `svc_io.deinit`).
pub fn deinit() void {
    if (on) {
        if (service) |*s| s.deinit();
        service = null;
    }
}

/// The task ended or was canceled.
pub fn release(task: u64) void {
    if (on) {
        if (service) |*s| s.release(task);
    }
}

/// The scope that opened the database of `conn` ended.
pub fn closeScoped(conn: u64) void {
    if (on) {
        if (service) |*s| s.close(null, conn & ~CONN);
    }
}

/// `Host.call!` of this range, in a task.
pub fn call(i: *tasks.Info, kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    if (!on) return answer(3, 0, "SQLite: " ++ tasks.not_here ++ " yet");
    if (i.canceled) {
        if (kind == 226) closeScoped(num);
        return answer(2, 0, "");
    }
    if (service == null) service = .init(gpa, svc_io.completions(), .{});
    const s = &service.?;
    if (kind == 220) return open(i, s, num, text);

    var cursor: u64 = 0;
    if (kind == 223) cursor = std.fmt.parseInt(u64, text, 10) catch return answer(6, 0, "failed\tbad cursor");
    const commit = std.mem.eql(u8, text, "commit");
    if (kind == 225 and !commit and !std.mem.eql(u8, text, "rollback")) return answer(6, 0, "failed\tcommit or rollback");

    const waiter = svc_io.beginWait(i) orelse return answer(2, 0, "");
    switch (kind) {
        221 => _ = s.exec(waiter, num, text, body),
        222 => _ = s.query(waiter, num, text, body),
        223 => _ = s.next(waiter, num, cursor),
        224 => _ = s.begin(waiter, num),
        225 => _ = s.end(waiter, num, commit),
        226 => s.close(waiter, num),
        else => unreachable,
    }
    const done = svc_io.endWait(i, waiter) orelse return answer(2, 0, "");
    defer svc_io.destroy(done);
    return tasks.answerBytes(done.status, done.num, done.text, done.body);
}

/// Kind 220: `text` is `memory`, `data\tNAME` or `picked` (the file `num`).
fn open(i: *tasks.Info, s: anytype, num: u64, text: []const u8) Answer {
    var buf: [4096]u8 = undefined;
    const place: hs.Place = if (std.mem.eql(u8, text, "memory"))
        .memory
    else if (std.mem.eql(u8, text, "picked")) blk: {
        const file = engine.store.find(num) orelse return answer(4, 0, "");
        if (file.bytes != null) return answer(6, 0, "failed\tthe picked file is not on this disk");
        break :blk .{ .file = file.path };
    } else if (std.mem.startsWith(u8, text, "data\t")) blk: {
        const name = text["data\t".len..];
        if (!isFileName(name)) return answer(6, 0, "failed\tAppData takes a file name, not a path");
        const dir = dataDir(&buf) orelse return answer(6, 0, "failed\tno folder for the app's data");
        if (hostio.pool.mkdirAll(dir) != null) return answer(6, 0, "failed\tcannot make the app's data folder");
        const path = std.fmt.bufPrint(buf[dir.len..], "/{s}", .{name}) catch return answer(6, 0, "failed\tthe name is too long");
        break :blk .{ .file = buf[0 .. dir.len + path.len] };
    } else return answer(6, 0, "failed\tunknown place");

    const waiter = svc_io.beginWait(i) orelse return answer(2, 0, "");
    const id = s.open(waiter, place);
    const done = svc_io.endWait(i, waiter) orelse {
        if (id != 0) s.close(null, id);
        return answer(2, 0, "");
    };
    defer svc_io.destroy(done);
    if (done.status == 200) tasks.sched.addConn(CONN | id);
    return tasks.answerBytes(done.status, done.num, done.text, done.body);
}

/// A name that stays in its folder.
fn isFileName(name: []const u8) bool {
    if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;
    return std.mem.findAny(u8, name, "/\\\x00") == null;
}

/// The folder of `AppData`, at the start of `buf`, with a zero after it.
fn dataDir(buf: []u8) ?[:0]const u8 {
    if (!TRACE) {
        const dir = tasks.appSupportDir(buf[0 .. buf.len - 1]) orelse return null;
        buf[dir.len] = 0;
        return buf[0..dir.len :0];
    }
    if (test_dir.len == 0) {
        const tmp = if (std.c.getenv("TMPDIR")) |d| std.mem.span(d) else "/tmp";
        test_dir = std.fmt.allocPrint(gpa, "{s}/boink-spec-data-{d}", .{ tmp, hostio.os.monoNs() }) catch return null;
    }
    return std.fmt.bufPrintSentinel(buf, "{s}", .{test_dir}, 0) catch null;
}
