//! TCP and TLS of the macOS engine (design 0010, mac-services 3.10): `Io` kinds 210 to 213 of
//! core `Tcp` on hostlib/net (module `hostnet`), which moves the bytes on a thread for each
//! connection. A task waits on its fiber as for a pool job (`svc_io.zig`). A connection belongs
//! to the innermost scope of the task that opened it and closes at its end (`release`).
//!
//! macOS and the Linux test host only (`on`): iOS and Android answer status 3.
const std = @import("std");
const hostnet = @import("hostnet");
const engine = @import("root.zig");
const tasks = @import("tasks.zig");
const svc_io = @import("svc_io.zig");
const spec_host = @import("spec_host.zig");

const on = svc_io.on;
const TRACE = @hasDecl(@import("root"), "boink_test_entries");
const tcp = hostnet.tcp;
const Answer = tasks.Answer;
const answer = tasks.answer;
const answerBytes = tasks.answerBytes;
const gpa = engine.heap;

/// The bit that marks a connection of this file among the ids of `sched.addConn`; the others
/// are the children of `svc_io.zig`.
pub const CONN_BIT: u64 = 1 << 63;

var service: tcp.Service = undefined;
var started = false;

fn start() *tcp.Service {
    if (!started) {
        service = tcp.Service.init(gpa, svc_io.completions(), .{}) catch tasks.guard.fatal("tasks: out of memory");
        started = true;
    }
    return &service;
}

/// Close every connection (before `svc_io.deinit`, which frees the queue).
pub fn deinit() void {
    if (!started) return;
    started = false;
    service.deinit();
}

/// A scope ended: close its connection `id`. A read that waits on it ends.
pub fn release(id: u64) void {
    if (started) service.close(null, id);
}

/// A task ended: drop its requests.
pub fn taskEnded(task: svc_io.TaskId) void {
    if (started) service.release(task);
}

/// Kinds 210 to 219 in a task (core `Tcp`).
pub fn call(i: *tasks.Info, kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    if (!on) return answer(3, 0, "TCP: " ++ tasks.not_here ++ " yet");
    if (i.canceled) return answer(2, 0, "");
    return switch (kind) {
        210 => connect(i, num, text),
        211, 212 => transfer(i, kind, num, text, body),
        213 => closeCall(i, num),
        else => answer(3, 0, "TCP: " ++ tasks.not_here ++ " yet"),
    };
}

/// Kind 210: `text` is `HOST\tTLS\tTIMEOUT_MS`, `num` the port.
fn connect(i: *tasks.Info, num: u64, text: []const u8) Answer {
    var fields = std.mem.splitScalar(u8, text, '\t');
    const host = fields.first();
    const tls = std.mem.eql(u8, fields.next() orelse "0", "1");
    const timeout_ms = std.fmt.parseInt(u64, fields.next() orelse "", 10) catch null;
    const port = std.math.cast(u16, num) orelse return answer(6, 0, "refused\tthe port is over 65535");
    if (TRACE) stageServer(host, port);

    const s = start();
    const waiter = svc_io.beginWait(i) orelse return answer(2, 0, "");
    const id = s.connect(waiter, .{ .host = host, .port = port, .tls = tls, .timeout_ms = timeout_ms });
    // Owned from now on, so a canceled or abandoned connect is closed with its scope.
    if (id != 0) tasks.sched.addConn(id | CONN_BIT);
    const reply = svc_io.awaitCompletion(waiter);
    if (reply.canceled) {
        s.close(null, id);
        return answer(2, 0, "");
    }
    return take(i, reply.done);
}

/// A test run records the connect, and serves the port that `host-answer "tcp-server"` names.
fn stageServer(host: []const u8, port: u16) void {
    var buf: [300]u8 = undefined;
    spec_host.record(std.fmt.bufPrint(&buf, "tcp connect {s}:{d}", .{ host, port }) catch "tcp connect");
    const staged = spec_host.take("tcp-server") orelse return;
    const served = std.fmt.parseInt(u16, staged.text, 10) catch return engine.log("tcp-server: not a port");
    @import("tcp_echo.zig").start(served) catch |e| {
        engine.log(std.fmt.bufPrint(&buf, "tcp-server: cannot listen on {d}: {s}", .{ served, @errorName(e) }) catch "tcp-server: cannot listen");
    };
}

/// Kinds 211 (read; `text` `line` for a line) and 212 (write `body`) of connection `id`.
fn transfer(i: *tasks.Info, kind: u32, id: u64, text: []const u8, body: []const u8) Answer {
    const s = start();
    const waiter = svc_io.beginWait(i) orelse return answer(2, 0, "");
    if (kind == 212) {
        s.write(waiter, id, body);
    } else if (std.mem.eql(u8, text, "line")) {
        s.readLine(waiter, id);
    } else s.read(waiter, id);
    const reply = svc_io.awaitCompletion(waiter);
    if (reply.canceled) {
        s.cancel(id, waiter);
        return answer(2, 0, "");
    }
    return take(i, reply.done);
}

/// Kind 213: the queued bytes go out first.
fn closeCall(i: *tasks.Info, id: u64) Answer {
    const s = start();
    const waiter = svc_io.beginWait(i) orelse return answer(2, 0, "");
    s.close(waiter, id);
    const reply = svc_io.awaitCompletion(waiter);
    if (reply.canceled) return answer(2, 0, "");
    return take(i, reply.done);
}

/// The Roc answer of `c`, which this frees.
fn take(i: *tasks.Info, c: ?*svc_io.Completion) Answer {
    const done = c orelse tasks.guard.fatal("tasks: a TCP wait ended without its answer");
    defer svc_io.completions().destroy(done);
    tasks.note("t{d} tcp {d}", .{ i.serial, done.status });
    return answerBytes(done.status, done.num, done.text, done.body);
}
