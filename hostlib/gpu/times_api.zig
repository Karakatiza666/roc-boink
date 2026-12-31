//! The C table of `libboink_times`: the report of the times of a frame, which an app has only when
//! its build asks for it (FRAME_TIMES=1 of platforms/android/apk.sh). The engine and `libboink_gpu` reach
//! it through a weak reference, so in every other app `api()` is null and no clock is read.
const std = @import("std");
const builtin = @import("builtin");

pub const Part = enum(u32) {
    /// One `roc_frame`: the steps, `show` and the command list.
    turn,
    /// A list from its check to its submission, without `write` and `submit`.
    encode,
    /// The payloads of the writes of a list into the staging memory.
    write,
    /// The submissions of a list.
    submit,
    /// The wait for the next texture of the window.
    acquire,
    /// The copy of the picture to the window, and its present.
    present,
    /// The GPU, from the start of the first pass of a list to the end of the last.
    gpu,
    /// The GPU, for one pass of a list.
    pass,
};

pub const Pass = extern struct { width: u32 = 0, height: u32 = 0, has_color: bool = false, has_depth: bool = false };

pub const Api = extern struct {
    /// The clock for `end`.
    now: *const fn () callconv(.c) u64,
    /// The end of a part that started at `start_ns`. A list has any number of `write` and `submit` before the end of
    /// its `encode`.
    end: *const fn (part: Part, start_ns: u64) callconv(.c) void,
    /// A time from the timestamps of the GPU: `gpu`, or pass `index` of a list.
    add: *const fn (part: Part, index: u32, ns: u64) callconv(.c) void,
    /// What pass `index` draws on. A run of dispatches has no size.
    pass: *const fn (index: u32, pass: Pass) callconv(.c) void,
    /// A refresh of the display that ran no turn, because the GPU thread is behind.
    skipped: *const fn () callconv(.c) void,
};

/// The clock when the app has the report, else 0.
pub inline fn start(times: ?*const Api) u64 {
    return if (times) |t| t.now() else 0;
}

pub inline fn end(times: ?*const Api, part: Part, start_ns: u64) void {
    if (times) |t| t.end(part, start_ns);
}

/// The table that a test gives in the place of `libboink_times`.
pub var of_test: ?*const Api = null;

pub fn api() ?*const Api {
    if (builtin.is_test) return of_test;
    if (comptime !builtin.abi.isAndroid()) return null;
    var weak = @extern(?*const Api, .{ .name = "boink_times_api", .linkage = .weak, .visibility = .hidden });
    // The compiler takes the address of a name as never null.
    return @as(*volatile ?*const Api, &weak).*;
}
