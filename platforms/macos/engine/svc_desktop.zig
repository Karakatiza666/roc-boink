//! Desktop services: `Io` kinds 45, 47 and 180 to 189 (docs/gpu/DESIGN.md 5.3, design 0010).
//! Open a URL or a path (45) and read an environment variable (47) are here, on macOS and the
//! Linux test host; the rest answer status 3 until their step.
//!
//! A test run opens nothing: it records `open TARGET` for `expect-host`, and `host-answer
//! "open"` stages the answer, on both spec runners.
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
        else => {},
    }
    return tasks.answer(3, 0, "desktop services: " ++ tasks.not_here ++ " yet");
}

const Open = struct { target: []const u8, status: u32 = 0 };
fn openOnMain(ctx: *anyopaque) void {
    const o: *Open = @ptrCast(@alignCast(ctx));
    o.status = boink_host_desktop(45, o.target.ptr, o.target.len);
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
    var o: Open = .{ .target = target };
    tasks.sched.callOnMain(&openOnMain, &o);
    if (o.status == 200) return tasks.answer(200, 0, "");
    return tasks.answer(@intCast(o.status), 0, "cannot open the target");
}

/// Kind 47: the variable's value, or 7 when it is not set.
fn env(name: []const u8) tasks.Answer {
    if (std.mem.indexOfScalar(u8, name, 0) != null) return tasks.answer(7, 0, "");
    const z = gpa.dupeSentinel(u8, name, 0) catch tasks.guard.fatal("tasks: out of memory");
    defer gpa.free(z);
    const v = getenv(z) orelse return tasks.answer(7, 0, "");
    return tasks.answer(200, 0, std.mem.span(v));
}
