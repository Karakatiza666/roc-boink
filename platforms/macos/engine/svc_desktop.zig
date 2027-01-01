//! Desktop services: `Io` kinds 45, 47 and 180 to 189 (docs/gpu/DESIGN.md 5.3, design 0010).
//! Open a URL or a path (45), read an environment variable (47), the notifications of core
//! `Notify` (180 to 182), and reveal, preview and open a file handle of core `Files` (183 to
//! 185), the print panel and PDF of core `Print` (186, 187), and announce to the screen reader
//! (188, core `Os.announce!`) are here, on macOS and the Linux test host; the rest answer status 3
//! until their step.
//!
//! A test run opens, shows and says nothing: it records `open TARGET`, `reveal NAME`, `notify ...`,
//! `announce polite "TEXT"` and so on for `expect-host`. `host-answer "open"` (also for 185), `"reveal"` and
//! `"preview"` stage the answer of each, and `host-answer
//! "notify-permission" "granted|denied|not-asked|ask"` the permission that a post or a
//! permission request finds, on both spec runners. `ask`: the system's question is open, and
//! the host answers later (`host-event "notification-permission"`), as a real host does.
//! `host-answer "print"` (status 7: the user closed the panel) and `"print-pdf"` stage the
//! answers of 186 and 187; a test run makes the PDF `TEST_PDF`.
const std = @import("std");
const tasks = @import("tasks.zig");
const engine = @import("root.zig");
const spec_host = @import("spec_host.zig");
const sched_mod = @import("sched");
const svc_io = @import("svc_io.zig");

const TRACE = @hasDecl(@import("root"), "boink_test_entries");
const gpa = engine.heap;

extern fn getenv(name: [*:0]const u8) ?[*:0]u8;
/// Swift (`Desktop.swift`): perform desktop request `kind` with `text` (borrowed for the call).
/// The status of the answer; or 0 (180, 182, 186 and 187 only), and the answer of call `id` comes later
/// through `boink_engine_desktop_done`.
extern fn boink_host_desktop(id: u32, kind: u32, text: [*]const u8, len: usize) u32;

/// `Host.call!` of these kinds, in a task.
pub fn call(kind: u32, num: u64, text: []const u8, _: []const u8) tasks.Answer {
    switch (kind) {
        45 => if (svc_io.on) return open(text),
        47 => if (svc_io.on) return env(text),
        180...182 => if (svc_io.on) return notify(kind, text),
        183...185 => if (svc_io.on) return showFile(kind, num),
        186, 187 => if (svc_io.on) return printing(kind, text),
        188 => if (svc_io.on) return announce(text),
        else => {},
    }
    return tasks.answer(3, 0, "desktop services: " ++ tasks.not_here ++ " yet");
}

/// A request of the desktop callback: `kind` and its text.
const Request = struct { id: u32 = 0, kind: u32, target: []const u8, status: u32 = 0 };
fn requestOnMain(ctx: *anyopaque) void {
    const request: *Request = @ptrCast(@alignCast(ctx));
    request.status = boink_host_desktop(request.id, request.kind, request.target.ptr, request.target.len);
}

/// The host's answer; `reason` is owned (`gpa`): the text of a later answer (the PDF of 187),
/// else empty.
const Got = struct { status: u16, reason: []u8 = &.{} };

const Wait = struct { id: u32, task: sched_mod.TaskId, seq: u32, done: bool = false, status: u16 = 0, reason: []u8 = &.{} };
var waits: std.ArrayList(Wait) = .empty;
var serial: u32 = 0;

/// Ask the host for `kind` with `text`, and wait when it answers later. A canceled task asks
/// nothing and stops waiting (status 2).
fn askHost(i: *tasks.Info, kind: u32, text: []const u8) Got {
    if (i.canceled) return .{ .status = 2 };
    serial += 1;
    var request: Request = .{ .id = serial, .kind = kind, .target = text };
    // AppKit runs on the main stack, not the task's fiber.
    tasks.sched.callOnMain(&requestOnMain, &request);
    if (request.status != 0) return .{ .status = @intCast(@min(request.status, std.math.maxInt(u16))) };
    // The host answers in a later turn, so the wait is in place before its answer.
    const seq = tasks.sched.beginWait() orelse return .{ .status = 2 };
    const id = request.id;
    waits.append(gpa, .{ .id = id, .task = i.id, .seq = seq }) catch oom();
    const ok = tasks.sched.endWait();
    const n = for (waits.items, 0..) |w, k| {
        if (w.id == id) break k;
    } else tasks.guard.fatal("desktop: a wait without its entry");
    const w = waits.swapRemove(n);
    if (ok and w.done) return .{ .status = w.status, .reason = w.reason };
    gpa.free(w.reason);
    return .{ .status = 2 };
}

const Done = struct { id: u32, status: u16, reason: []const u8 };

fn doDone(ctx: *anyopaque) void {
    const d: *Done = @ptrCast(@alignCast(ctx));
    for (waits.items) |*w| if (w.id == d.id and !w.done) {
        w.done = true;
        w.status = d.status;
        w.reason = gpa.dupe(u8, d.reason) catch oom();
        tasks.sched.wakeIf(w.task, w.seq);
        return;
    };
}

/// `boink_engine_desktop_done`: an entry of the main thread, then the tasks run. An answer
/// for a task that was canceled, or a second answer, is dropped.
pub fn hostDone(id: u32, status: u16, reason: []const u8) void {
    var d: Done = .{ .id = id, .status = status, .reason = reason };
    engine.A.external("boink_engine_desktop_done", &doDone, &d);
}

fn oom() noreturn {
    tasks.guard.fatal("desktop: out of memory");
}

/// Kind 45: NSWorkspace opens the target in its default app.
fn open(target: []const u8) tasks.Answer {
    if (TRACE) {
        const line = std.fmt.allocPrint(gpa, "open {s}", .{target}) catch tasks.guard.fatal("tasks: out of memory");
        defer gpa.free(line);
        spec_host.record(line);
        const staged = spec_host.take("open") orelse return tasks.answer(200, 0, "");
        return tasks.answer(staged.status, 0, staged.text);
    }
    // AppKit runs on the main stack, not the task's fiber.
    var request: Request = .{ .kind = 45, .target = target };
    tasks.sched.callOnMain(&requestOnMain, &request);
    if (request.status == 200) return tasks.answer(200, 0, "");
    return tasks.answer(@intCast(request.status), 0, "cannot open the target");
}

/// Kinds 183 (reveal in Finder), 184 (Quick Look) and 185 (open) of the file or folder
/// handle `num`: 4 when the handle is gone, else the host's answer.
fn showFile(kind: u32, num: u64) tasks.Answer {
    const i = tasks.current() orelse tasks.guard.fatal("desktop: a call outside a task");
    if (i.canceled) return tasks.answer(2, 0, "");
    const file = engine.store.find(num) orelse return tasks.answer(4, 0, "");
    const verb = switch (kind) {
        183 => "reveal",
        184 => "preview",
        else => "open",
    };
    if (TRACE) {
        const line = std.fmt.allocPrint(gpa, "{s} {s}", .{ verb, file.name }) catch oom();
        defer gpa.free(line);
        spec_host.record(line);
        const staged = spec_host.take(verb) orelse return tasks.answer(200, 0, "");
        return tasks.answer(staged.status, 0, staged.text);
    }
    // Owned: the handle may go while the main thread works.
    const path = gpa.dupe(u8, file.path) catch oom();
    defer gpa.free(path);
    const got = askHost(i, kind, path);
    defer gpa.free(got.reason);
    return tasks.answer(got.status, 0, if (got.status == 6) "cannot show the file" else "");
}

/// The PDF of a test run (kind 187): no page, only the frame of a file.
const TEST_PDF = "%PDF-1.4\n%%EOF\n";

/// Kinds 186 (the print panel; 200 printed, 7 dismissed) and 187 (the PDF of the element with
/// the id `text`, in the body; 4 no such element). The real host answers later.
fn printing(kind: u32, text: []const u8) tasks.Answer {
    const i = tasks.current() orelse tasks.guard.fatal("desktop: a call outside a task");
    if (TRACE) return printingRecorded(i, kind, text);
    const got = askHost(i, kind, if (kind == 187) text else "");
    defer gpa.free(got.reason);
    if (kind == 187 and got.status == 200) return tasks.answerBytes(200, 0, "", got.reason);
    const reason: []const u8 = switch (got.status) {
        3 => "print: " ++ tasks.not_here ++ " yet",
        4 => "no element with this id",
        2, 200, 7 => "",
        else => "cannot print",
    };
    return tasks.answer(got.status, 0, reason);
}

fn printingRecorded(i: *tasks.Info, kind: u32, text: []const u8) tasks.Answer {
    if (i.canceled) return tasks.answer(2, 0, "");
    var line: std.ArrayList(u8) = .empty;
    defer line.deinit(gpa);
    if (kind == 186) print(&line, "print page", .{}) else print(&line, "print pdf {s}", .{text});
    spec_host.record(line.items);
    const staged = spec_host.take(if (kind == 186) "print" else "print-pdf");
    const status: u16 = if (staged) |answer| answer.status else 200;
    if (kind == 187 and status == 200) return tasks.answerBytes(200, 0, "", TEST_PDF);
    return tasks.answer(status, 0, if (staged) |answer| answer.text else "");
}

/// Kind 188: `MODE\0TEXT` (`polite` or `assertive`), said by the screen reader. Always 200:
/// an announcement has no result.
fn announce(request_text: []const u8) tasks.Answer {
    if (TRACE) {
        const split = std.mem.indexOfScalar(u8, request_text, 0) orelse return tasks.answer(6, 0, "announce: no mode");
        const line = std.fmt.allocPrint(gpa, "announce {s} \"{s}\"", .{ request_text[0..split], request_text[split + 1 ..] }) catch oom();
        defer gpa.free(line);
        spec_host.record(line);
        return tasks.answer(200, 0, "");
    }
    // AppKit runs on the main stack, not the task's fiber.
    var request: Request = .{ .kind = 188, .target = request_text };
    tasks.sched.callOnMain(&requestOnMain, &request);
    return tasks.answer(200, 0, "");
}

/// Kind 47: the variable's value, or 7 when it is not set.
fn env(name: []const u8) tasks.Answer {
    if (std.mem.indexOfScalar(u8, name, 0) != null) return tasks.answer(7, 0, "");
    const z = gpa.dupeSentinel(u8, name, 0) catch tasks.guard.fatal("tasks: out of memory");
    defer gpa.free(z);
    const v = getenv(z) orelse return tasks.answer(7, 0, "");
    return tasks.answer(200, 0, std.mem.span(v));
}

/// Kinds 180 (post), 181 (cancel) and 182 (permission), with the `text` of core `Notify`.
/// The host answers with a status: 200, for 182 also 5 (denied) and 7 (not asked). For 180
/// and 182 it can answer later (the system's question for the permission).
fn notify(kind: u32, text: []const u8) tasks.Answer {
    const i = tasks.current() orelse tasks.guard.fatal("desktop: a call outside a task");
    if (TRACE) return notifyRecorded(i, kind, text);
    const got = askHost(i, kind, text);
    defer gpa.free(got.reason);
    const reason: []const u8 = if (got.reason.len > 0) got.reason else switch (got.status) {
        3 => "notifications: " ++ tasks.not_here ++ " yet",
        2, 200, 5, 7 => "",
        else => "the notification failed",
    };
    return tasks.answer(got.status, 0, reason);
}

fn notifyRecorded(i: *tasks.Info, kind: u32, text: []const u8) tasks.Answer {
    var line: std.ArrayList(u8) = .empty;
    defer line.deinit(gpa);
    var status: u16 = 200;
    switch (kind) {
        180 => {
            status = stagedPermission() orelse 200;
            if (status == ASKS) status = askLater(i, kind, text);
            // A post asks once; a refusal shows nothing.
            if (status == 7) status = 200;
            if (status == 200) recordedPost(&line, text);
        },
        181 => print(&line, "notify cancel {s}", .{text}),
        else => {
            status = stagedPermission() orelse 200;
            print(&line, "notify permission{s}{s}", .{ if (text.len > 0) " " else "", text });
            if (status == ASKS) status = askLater(i, kind, text);
        },
    }
    if (line.items.len > 0) spec_host.record(line.items);
    return tasks.answer(status, 0, "");
}

/// The test host's question is open (`ask`): it gives the status later.
fn askLater(i: *tasks.Info, kind: u32, text: []const u8) u16 {
    const got = askHost(i, kind, text);
    gpa.free(got.reason);
    return got.status;
}

/// The staged permission `ask`: no status of an answer.
const ASKS: u16 = 0;

/// The status of a staged `notify-permission` answer, or null when none is staged.
fn stagedPermission() ?u16 {
    const staged = spec_host.take("notify-permission") orelse return null;
    if (std.mem.eql(u8, staged.text, "denied")) return 5;
    if (std.mem.eql(u8, staged.text, "not-asked")) return 7;
    if (std.mem.eql(u8, staged.text, "ask")) return ASKS;
    return 200;
}

/// `notify ID "TITLE"`, then each part that the post has: ` subtitle "S"`, ` body "B"`,
/// ` at MS`, ` sound`, ` actions ID,ID`.
fn recordedPost(line: *std.ArrayList(u8), text: []const u8) void {
    var fields = std.mem.splitScalar(u8, text, 0);
    const id = fields.next() orelse "";
    const title = fields.next() orelse "";
    print(line, "notify {s} \"{s}\"", .{ id, title });
    const subtitle = fields.next() orelse "";
    if (subtitle.len > 0) print(line, " subtitle \"{s}\"", .{subtitle});
    const body = fields.next() orelse "";
    if (body.len > 0) print(line, " body \"{s}\"", .{body});
    const at = fields.next() orelse "0";
    if (!std.mem.eql(u8, at, "0")) print(line, " at {s}", .{at});
    if (std.mem.eql(u8, fields.next() orelse "0", "1")) print(line, " sound", .{});
    var separator: []const u8 = " actions ";
    while (fields.next()) |action| {
        print(line, "{s}{s}", .{ separator, action });
        separator = ",";
        _ = fields.next(); // its title
    }
}

fn print(line: *std.ArrayList(u8), comptime format: []const u8, args: anytype) void {
    line.print(gpa, format, args) catch tasks.guard.fatal("tasks: out of memory");
}
