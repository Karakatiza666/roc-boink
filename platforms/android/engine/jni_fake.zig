//! A fake engine for the JVM test of jni.zig (zig build android-batch-replay): the boink_engine_*
//! entries the bridge calls. `start` gets a P1 turns.bin as its flags; each mutating entry serves
//! the next turn in one reused buffer, and calls the host callbacks while it runs (log, now, an
//! HTTP start), as a task on a fiber would. `ops_clear` overwrites the buffers. The check report
//! says whether the engine is running, so a Kotlin callback can see when it was called.
const std = @import("std");
const c = @import("jni_c");

var corpus: []u8 = &.{};
var at: usize = 12;
var turns_left: u32 = 0;
var rec: [16384]u8 align(8) = undefined;
var arena: [16384]u8 = undefined;
var n_rec: usize = 0;
var n_arena: usize = 0;
var inside = false;
var calls: u32 = 0;

extern fn malloc(n: usize) ?[*]u8;
extern fn free(p: ?*anyopaque) void;

fn u32At(i: usize) u32 {
    return std.mem.readInt(u32, corpus[i..][0..4], .little);
}

/// One entry: the callbacks a task makes, then the next turn of the corpus.
fn entry(what: []const u8) u32 {
    inside = true;
    defer inside = false;
    calls += 1;
    var buf: [256]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, "{s} now={d}", .{ what, c.boink_host_now() }) catch unreachable;
    c.boink_host_log(0, line.ptr, line.len);
    const req = "GET https://example.invalid/";
    c.boink_host_http_start(calls, req.ptr, req.len, "body".ptr, 4);
    if (turns_left == 0) return 0;
    turns_left -= 1;
    const count = u32At(at);
    const alen = u32At(at + 4);
    at += 8;
    n_rec = count * @sizeOf(c.boink_op);
    @memcpy(rec[0..n_rec], corpus[at .. at + n_rec]);
    at += n_rec;
    n_arena = alen;
    @memcpy(arena[0..n_arena], corpus[at .. at + n_arena]);
    at += n_arena;
    return 1;
}

export fn boink_engine_start(flags: [*c]const u8, len: usize, _: u32) void {
    const m = malloc(len) orelse unreachable;
    @memcpy(m[0..len], flags[0..len]);
    corpus = m[0..len];
    turns_left = u32At(8);
    _ = entry("start");
}

export fn boink_engine_dispatch(block: u64, handler: u32, data: [*c]const u8, len: usize) u32 {
    var buf: [256]u8 = undefined;
    return entry(std.fmt.bufPrint(&buf, "dispatch {d} {d} {s}", .{ block, handler, data[0..len] }) catch unreachable);
}

export fn boink_engine_fire(block: u64, sub: u32, _: [*c]const u8, _: usize) u32 {
    var buf: [64]u8 = undefined;
    return entry(std.fmt.bufPrint(&buf, "fire {d} {d}", .{ block, sub }) catch unreachable);
}

export fn boink_engine_timer(id: u32, now: i64) u32 {
    var buf: [64]u8 = undefined;
    return entry(std.fmt.bufPrint(&buf, "timer {d} {d}", .{ id, now }) catch unreachable);
}

export fn boink_engine_left(block: u64) u32 {
    var buf: [64]u8 = undefined;
    return entry(std.fmt.bufPrint(&buf, "left {d}", .{block}) catch unreachable);
}

export fn boink_engine_http_done(id: u32, status: u16, _: [*c]const u8, _: usize, _: [*c]const u8, _: usize) void {
    var buf: [64]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "http-done {d} {d}", .{ id, status }) catch unreachable);
}

export fn boink_engine_sockets(ask: ?*const fn (u32, u32, u64, [*c]const u8, usize) callconv(.c) void) void {
    frameLog("sockets {d}", .{@intFromBool(ask != null)});
}

export fn boink_engine_socket(id: u32, what: u32, num: u64, bytes: [*c]const u8, len: usize) void {
    var buf: [96]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "socket {d} {d} {d} {s}", .{ id, what, num, if (len == 0) "" else bytes[0..len] }) catch unreachable);
}

export fn boink_engine_save_done(id: u32, status: u16, _: [*c]const u8, _: usize) void {
    var buf: [64]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "save-done {d} {d}", .{ id, status }) catch unreachable);
}

export fn boink_engine_clipboard_done(id: u32, status: u16, _: [*c]const u8, _: usize) void {
    var buf: [64]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "clipboard-done {d} {d}", .{ id, status }) catch unreachable);
}

// A lazy each (WN8): logged as the other entries are, so the bridge test sees each argument.
export fn boink_engine_lazy_range(block: u64, slot: u32, start: u32, end: u32, view: u32) void {
    var buf: [128]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "lazy-range {d} {d} {d} {d} {d}", .{ block, slot, start, end, view }) catch unreachable);
}

export fn boink_engine_lazy_pin(block: u64, slot: u32, row: u64) void {
    var buf: [128]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "lazy-pin {d} {d} {d}", .{ block, slot, row }) catch unreachable);
}

export fn boink_engine_lazy_find(block: u64, slot: u32, key: [*c]const u8, len: usize) u32 {
    var buf: [128]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "lazy-find {d} {d} {s}", .{ block, slot, key[0..len] }) catch unreachable);
    return 0xFFFF_FFFF;
}

// The storage puts of the host, before start: logged as `storage-put AREA KEY VALUE` in hex, so any byte shows.
export fn boink_engine_storage_put(area: u32, key: [*c]const u8, key_len: usize, value: [*c]const u8, value_len: usize) void {
    var buf: [512]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    w.print("storage-put {d} {x} {x}", .{ area, key[0..key_len], value[0..value_len] }) catch unreachable;
    c.boink_host_log(0, w.buffered().ptr, w.buffered().len);
}

// Dev mode: logged as the other entries are; the poll and the error are what a test sets.
pub var dev_poll_result: u32 = 0;
pub var dev_error: []const u8 = "";
export fn boink_engine_dev_on() u32 {
    return 1;
}

export fn boink_engine_dev_poll() u32 {
    _ = entry("dev-poll");
    return dev_poll_result;
}

export fn boink_engine_dev_save(where: [*c]const u8, len: usize) void {
    var buf: [128]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "dev-save {s}", .{if (len == 0) "" else where[0..len]}) catch unreachable);
}

export fn boink_engine_dev_error(len: [*c]usize) [*c]const u8 {
    len.* = dev_error.len;
    return dev_error.ptr;
}

// The router's host: logged as the other entries are. `nav_back` answers 2 after a push of "/held", else 1.
var nav_held = false;
export fn boink_engine_nav_go(n: i32) u32 {
    var buf: [64]u8 = undefined;
    return entry(std.fmt.bufPrint(&buf, "nav-go {d}", .{n}) catch unreachable);
}

export fn boink_engine_nav_push(url: [*c]const u8, len: usize) void {
    var buf: [128]u8 = undefined;
    nav_held = std.mem.eql(u8, url[0..len], "/held");
    _ = entry(std.fmt.bufPrint(&buf, "nav-push {s}", .{url[0..len]}) catch unreachable);
}

export fn boink_engine_nav_replace(url: [*c]const u8, len: usize) void {
    var buf: [128]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "nav-replace {s}", .{url[0..len]}) catch unreachable);
}
export fn boink_engine_nav_link(url: [*c]const u8, len: usize) void {
    var buf: [128]u8 = undefined;
    _ = entry(std.fmt.bufPrint(&buf, "nav-link {s}", .{url[0..len]}) catch unreachable);
}

export fn boink_engine_nav_tab(k: u32) u32 {
    var buf: [64]u8 = undefined;
    return entry(std.fmt.bufPrint(&buf, "nav-tab {d}", .{k}) catch unreachable);
}

export fn boink_engine_nav_back() u32 {
    return if (nav_held) 2 else 1;
}

export fn boink_engine_ask(_: [*c]u32, _: [*c]u32, _: [*c][*c]const u8, len: [*c]usize) u32 {
    len.* = 0;
    return 0;
}

// The frame loop: a surface gives a game that runs two vsyncs; the log shows each call.
var frames_left: u32 = 0;

fn frameLog(comptime f: []const u8, args: anytype) void {
    var buf: [128]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, f, args) catch unreachable;
    c.boink_host_log(0, line.ptr, line.len);
}

export fn boink_engine_frame_state() u32 {
    return if (frames_left > 0) 3 else 0;
}
export fn boink_engine_frame_vsync(now_ns: u64, present_ns: u64, scale: f32) void {
    frameLog("frame-vsync {d} {d} {d}", .{ now_ns, present_ns, scale });
    frames_left -|= 1;
}
export fn boink_engine_frame_visible(on: u32) void {
    frameLog("frame-visible {d}", .{on});
}

export fn boink_engine_gpu_surface(name: [*c]const u8, len: usize, _: ?*anyopaque, w: u32, h: u32, what: u32) void {
    frameLog("gpu-surface {s} {d} {d} {d}", .{ name[0..len], w, h, what });
    if (what == 0) frames_left = 2;
}

// The parts of the host, the input devices and the life of the app: the log shows each call.
/// The parts of the last `boink_engine_host`, whose pointers are copied as the engine does.
pub var host_text: c.boink_text = std.mem.zeroes(c.boink_text);
pub var host_parts: c.boink_host_parts = std.mem.zeroes(c.boink_host_parts);

export fn boink_engine_host(p: [*c]const c.boink_host_parts) void {
    host_parts = p.*;
    if (p.*.text != null) host_text = p.*.text.*;
    const saves: []const u8 = if (p.*.saves_len > 0) p.*.saves[0..p.*.saves_len] else "";
    frameLog("host flags {d} saves {s} opener {d} text {d}", .{ p.*.flags, saves, @intFromBool(p.*.opener != null), @intFromBool(p.*.text != null) });
}

fn time(buf: []u8, ns: u64) []const u8 {
    return if (ns == std.math.maxInt(u64)) "none" else std.fmt.bufPrint(buf, "{d}", .{ns}) catch unreachable;
}

export fn boink_engine_input(what: u32, id: u64, x: f32, y: f32, z: f32, w: f32, time_ns: u64) void {
    var buf: [20]u8 = undefined;
    frameLog("input {d} {d} {d} {d} {d} {d} {s}", .{ what, id, x, y, z, w, time(&buf, time_ns) });
}
export fn boink_engine_surface_place(name: [*c]const u8, len: usize, x: f32, y: f32, w: f32, h: f32) u32 {
    frameLog("place {s} {d} {d} {d} {d}", .{ name[0..len], x, y, w, h });
    return 1;
}
export fn boink_engine_pads(pads: [*c]const c.boink_pad, count: u32) void {
    if (count > 0) for (pads[0..count]) |p| {
        var buf: [20]u8 = undefined;
        frameLog("pad {d} {d} {s} f{d} r{d} b{d} {d} {d} {d} {d} {d} {d}", .{ p.device, p.model, time(&buf, p.time_ns), p.family, p.rumble, p.buttons, p.left[0], p.left[1], p.right[0], p.right[1], p.l2, p.r2 });
    };
}
export fn boink_engine_key_labels(text: [*c]const u8, len: usize) void {
    frameLog("labels {s}", .{text[0..len]});
}
export fn boink_engine_app(what: u32, ms: u32) u32 {
    frameLog("app {d} {d}", .{ what, ms });
    return 1;
}

export fn boink_engine_work_done() void {
    _ = entry("work-done");
}

export fn boink_engine_ops(len: [*c]usize) [*c]const c.boink_op {
    len.* = n_rec / @sizeOf(c.boink_op);
    return @ptrCast(@alignCast(&rec));
}

export fn boink_engine_arena(len: [*c]usize) [*c]const u8 {
    len.* = n_arena;
    return &arena;
}

// The engine reuses its buffers: whatever still points at them sees garbage.
export fn boink_engine_ops_clear() void {
    @memset(rec[0..n_rec], 0xee);
    @memset(arena[0..n_arena], 0xee);
    n_rec = 0;
    n_arena = 0;
}

export fn boink_engine_render(len: [*c]usize) [*c]const u8 {
    const s = "render";
    len.* = s.len;
    return s;
}

export fn boink_engine_check_report(len: [*c]usize) [*c]const u8 {
    const s: []const u8 = if (inside) "inside=1" else "inside=0";
    len.* = s.len;
    return s.ptr;
}

export fn boink_engine_deinit() void {
    if (corpus.len > 0) free(corpus.ptr);
    corpus = &.{};
}
