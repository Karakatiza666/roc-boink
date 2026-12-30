//! Desktop services: `Io` kinds 45, 47 and 180 to 189 (docs/gpu/DESIGN.md 5.3, design 0010).
//! Open a URL or a path (45), read an environment variable (47) and the notifications of core
//! `Notify` (180 to 182) are here, on macOS and the Linux test host; the rest answer status 3
//! until their step.
//!
//! A test run opens and shows nothing: it records `open TARGET`, `notify ...` and so on for
//! `expect-host`. `host-answer "open"` stages the answer of an open, and `host-answer
//! "notify-permission" "granted|denied|not-asked"` the permission that a post or a
//! permission request finds, on both spec runners.
const std = @import("std");
const tasks = @import("tasks.zig");
const engine = @import("root.zig");
const spec_host = @import("spec_host.zig");
const svc_io = @import("svc_io.zig");

const TRACE = @hasDecl(@import("root"), "boink_test_entries");
const gpa = engine.heap;

extern fn getenv(name: [*:0]const u8) ?[*:0]u8;
/// Swift (`Desktop.swift`): perform desktop request `kind` with `text` (borrowed for the call);
/// the status of the answer.
extern fn boink_host_desktop(kind: u32, text: [*]const u8, len: usize) u32;

/// `Host.call!` of these kinds, in a task.
pub fn call(kind: u32, _: u64, text: []const u8, _: []const u8) tasks.Answer {
    switch (kind) {
        45 => if (svc_io.on) return open(text),
        47 => if (svc_io.on) return env(text),
        180...182 => if (svc_io.on) return notify(kind, text),
        else => {},
    }
    return tasks.answer(3, 0, "desktop services: " ++ tasks.not_here ++ " yet");
}

/// A request of the desktop callback: `kind` and its text.
const Request = struct { kind: u32, target: []const u8, status: u32 = 0 };
fn requestOnMain(ctx: *anyopaque) void {
    const request: *Request = @ptrCast(@alignCast(ctx));
    request.status = boink_host_desktop(request.kind, request.target.ptr, request.target.len);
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

/// Kind 47: the variable's value, or 7 when it is not set.
fn env(name: []const u8) tasks.Answer {
    if (std.mem.indexOfScalar(u8, name, 0) != null) return tasks.answer(7, 0, "");
    const z = gpa.dupeSentinel(u8, name, 0) catch tasks.guard.fatal("tasks: out of memory");
    defer gpa.free(z);
    const v = getenv(z) orelse return tasks.answer(7, 0, "");
    return tasks.answer(200, 0, std.mem.span(v));
}

/// Kinds 180 (post), 181 (cancel) and 182 (permission), with the `text` of core `Notify`.
/// The host answers with a status: 200, for 182 also 5 (denied) and 7 (not asked).
fn notify(kind: u32, text: []const u8) tasks.Answer {
    if (TRACE) return notifyRecorded(kind, text);
    var request: Request = .{ .kind = kind, .target = text };
    tasks.sched.callOnMain(&requestOnMain, &request);
    const reason: []const u8 = switch (request.status) {
        3 => "notifications: " ++ tasks.not_here ++ " yet",
        200, 5, 7 => "",
        else => "the notification failed",
    };
    return tasks.answer(@intCast(request.status), 0, reason);
}

fn notifyRecorded(kind: u32, text: []const u8) tasks.Answer {
    var line: std.ArrayList(u8) = .empty;
    defer line.deinit(gpa);
    var status: u16 = 200;
    switch (kind) {
        180 => {
            status = stagedPermission() orelse 200;
            // A post asks once; a refusal shows nothing.
            if (status == 7) status = 200;
            if (status == 200) recordedPost(&line, text);
        },
        181 => print(&line, "notify cancel {s}", .{text}),
        else => {
            status = stagedPermission() orelse 200;
            print(&line, "notify permission{s}{s}", .{ if (text.len > 0) " " else "", text });
        },
    }
    if (line.items.len > 0) spec_host.record(line.items);
    return tasks.answer(status, 0, "");
}

/// The status of a staged `notify-permission` answer, or null when none is staged.
fn stagedPermission() ?u16 {
    const staged = spec_host.take("notify-permission") orelse return null;
    if (std.mem.eql(u8, staged.text, "denied")) return 5;
    if (std.mem.eql(u8, staged.text, "not-asked")) return 7;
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
