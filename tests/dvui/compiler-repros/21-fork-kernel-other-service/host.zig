//! A tiny host: starts the service "forker", sends it three messages, and runs each fork
//! as the roc-boink hosts do (one lane per fork made by `roc_kernel` setup, then one
//! `roc_kernel` call per chunk, then `roc_fork_join`). Memory is leaked on purpose.
const std = @import("std");
const abi = @import("glue/roc_platform_abi.zig");
const c = struct {
    extern "c" fn posix_memalign(p: *?*anyopaque, a: usize, n: usize) c_int;
    extern "c" fn free(p: ?*anyopaque) void;
    extern "c" fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;
    extern "c" fn exit(code: c_int) noreturn;
    extern "c" fn printf(fmt: [*:0]const u8, ...) c_int;
};

export fn roc_alloc(len: usize, alignment: usize) callconv(.c) *anyopaque {
    var p: ?*anyopaque = null;
    _ = c.posix_memalign(&p, @max(alignment, 16), len);
    return p.?;
}
export fn roc_dealloc(p: *anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    c.free(p);
}
export fn roc_realloc(p: *anyopaque, len: usize, alignment: usize) callconv(.c) *anyopaque {
    _ = alignment;
    return c.realloc(p, len).?;
}
export fn roc_dbg(b: [*]const u8, n: usize) callconv(.c) void {
    std.debug.print("dbg: {s}\n", .{b[0..n]});
}
export fn roc_expect_failed(b: [*]const u8, n: usize) callconv(.c) void {
    std.debug.print("expect failed: {s}\n", .{b[0..n]});
}
export fn roc_crashed(b: [*]const u8, n: usize) callconv(.c) void {
    std.debug.print("crashed: {s}\n", .{b[0..n]});
    c.exit(1);
}

fn hAlloc(_: *abi.RocHost, l: usize, a: usize) callconv(.c) *anyopaque {
    return roc_alloc(l, a);
}
fn hDealloc(_: *abi.RocHost, p: *anyopaque, a: usize) callconv(.c) void {
    roc_dealloc(p, a);
}
fn hRealloc(_: *abi.RocHost, p: *anyopaque, l: usize, a: usize) callconv(.c) *anyopaque {
    return roc_realloc(p, l, a);
}
fn hMsg(_: *abi.RocHost, b: [*]const u8, n: usize) callconv(.c) void {
    roc_crashed(b, n);
}
var dummy: u8 = 0;
var HOST = abi.RocHost{ .env = &dummy, .roc_alloc = hAlloc, .roc_dealloc = hDealloc, .roc_realloc = hRealloc, .roc_dbg = hMsg, .roc_expect_failed = hMsg, .roc_crashed = hMsg };

const Bytes = abi.RocListWith(u8, false);
const Outer = @typeInfo(@TypeOf(abi.roc_fork_join)).@"fn".param_types[1].?;

fn bytes(s: []const u8) Bytes {
    return Bytes.fromSlice(s, &HOST);
}
fn lane(p: ?*abi.WLane) abi.Kernel_for_hostArg2Result {
    var a: abi.Kernel_for_hostArg2Result = undefined;
    a.tag = if (p == null) .Err else .Ok;
    if (p) |x| @as(**abi.WLane, @ptrCast(@alignCast(&a.payload))).* = x;
    return a;
}
fn run(p: ?*abi.WRun) abi.Service_for_hostArg0Result {
    var a: abi.Service_for_hostArg0Result = undefined;
    a.tag = if (p == null) .Err else .Ok;
    if (p) |x| @as(**abi.WRun, @ptrCast(@alignCast(&a.payload))).* = x;
    return a;
}

export fn main(argc: c_int, argv: [*][*:0]u8) c_int {
    _ = argc;
    const name = std.mem.span(argv[1]);
    var start: [64]u8 = undefined;
    @memcpy(start[0..name.len], name);
    start[name.len] = 0;
    var t = abi.roc_service(run(null), bytes(start[0 .. name.len + 1]));
    const si = t.service;
    var r: ?*abi.WRun = t.run.payload_ok();
    const msgs = [_][]const u8{ &.{ 1, 2, 3 }, &.{}, &.{4} };
    for (msgs) |m| {
        t = abi.roc_service(run(r), bytes(m));
        while (t.join.tag == .Ok) {
            const chunks = t.chunks.items();
            var results = Outer.allocate(chunks.len, &HOST);
            var l: ?*abi.WLane = null;
            if (chunks.len > 0) {
                t.consts.incref(1);
                l = abi.roc_kernel(si, t.kernel, lane(null), t.consts, Bytes.empty()).@"_0".payload_ok();
            }
            for (chunks, 0..) |ch, i| {
                t.shared.incref(1);
                ch.incref(1);
                const k = abi.roc_kernel(si, t.kernel, lane(l), t.shared, ch);
                l = k.@"_0".payload_ok();
                results.elements_ptr.?[i] = k.@"_1";
            }
            t.shared.incref(1);
            t = abi.roc_fork_join(t.join.payload_ok(), results, t.shared);
        }
        std.debug.print("{s} {d}: \"{s}\"\n", .{ name, si, t.answer.items() });
        r = t.run.payload_ok();
    }
    return 0;
}
