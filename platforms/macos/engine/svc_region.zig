//! The region formats: `Io` kinds 200 to 209 (docs/gpu/DESIGN.md 5.3, design 0010), on macOS and
//! the Linux test host. Kind 200 answers the wire of core `Region.of_text`: on macOS from
//! `boink_host_region` (Region.swift). iOS and Android answer status 3.
//!
//! A test build answers one of three fixtures, `en_US` at the start, so both spec runners read the
//! same formats. The step `host-event "region" "ID"` picks another one (`boink_engine_test_region`),
//! and a `<boink:region>` subscription of a runner reads `boink_engine_test_region_wire`.
const std = @import("std");
const tasks = @import("tasks.zig");
const svc_io = @import("svc_io.zig");

const TRACE = @hasDecl(@import("root"), "boink_test_entries");

/// Swift (`Region.swift`): the wire of the user's region, valid until the next call.
extern fn boink_host_region(len: *usize) [*]const u8;

const english_months = "months\tJanuary\tFebruary\tMarch\tApril\tMay\tJune\tJuly\tAugust\tSeptember\tOctober\tNovember\tDecember\n" ++
    "months_short\tJan\tFeb\tMar\tApr\tMay\tJun\tJul\tAug\tSep\tOct\tNov\tDec\n" ++
    "weekdays_short\tMon\tTue\tWed\tThu\tFri\tSat\tSun";

const Fixture = struct { id: []const u8, wire: []const u8 };
const fixtures = [_]Fixture{
    .{ .id = "en_US", .wire = "id\ten_US\ndecimal\t.\ngroup\t,\ngrouping\t3\npercent\t#%\n" ++
        "date_short\tM/d/yy\ndate_medium\tMMM d, y\ntime\th:mm a\nam\tAM\npm\tPM\nfirst_weekday\t7\noffset_min\t-300\n" ++ english_months },
    .{ .id = "de_DE", .wire = "id\tde_DE\ndecimal\t,\ngroup\t.\ngrouping\t3\npercent\t# %\n" ++
        "date_short\tdd.MM.yy\ndate_medium\tdd.MM.y\ntime\tHH:mm\nfirst_weekday\t1\noffset_min\t60" },
    .{ .id = "ja_JP", .wire = "id\tja_JP\ndecimal\t.\ngroup\t,\ngrouping\t3\npercent\t#%\n" ++
        "date_short\ty/MM/dd\ndate_medium\ty年M月d日\ntime\tH:mm\nfirst_weekday\t7\noffset_min\t540" },
};

/// The fixture of a test build.
var test_wire: []const u8 = fixtures[0].wire;

/// `Host.call!` of this range, in a task.
pub fn call(kind: u32, _: u64, _: []const u8, _: []const u8) tasks.Answer {
    if (kind == 200 and svc_io.on) return tasks.answer(200, 0, wire());
    return tasks.answer(3, 0, "region: " ++ tasks.not_here ++ " yet");
}

const Wire = struct { text: []const u8 = "" };
fn wireOnMain(ctx: *anyopaque) void {
    const w: *Wire = @ptrCast(@alignCast(ctx));
    var len: usize = 0;
    w.text = boink_host_region(&len)[0..len];
}

fn wire() []const u8 {
    if (TRACE) return test_wire;
    // Foundation runs on the main stack, not the task's fiber.
    var w: Wire = .{};
    tasks.sched.callOnMain(&wireOnMain, &w);
    return w.text;
}

fn testRegion(id: [*]const u8, len: usize) callconv(.c) bool {
    for (fixtures) |f| if (std.mem.eql(u8, f.id, id[0..len])) {
        test_wire = f.wire;
        return true;
    };
    return false;
}

fn testRegionWire(len: *usize) callconv(.c) [*]const u8 {
    len.* = test_wire.len;
    return test_wire.ptr;
}

comptime {
    if (TRACE and svc_io.on) {
        @export(&testRegion, .{ .name = "boink_engine_test_region" });
        @export(&testRegionWire, .{ .name = "boink_engine_test_region_wire" });
    }
}
