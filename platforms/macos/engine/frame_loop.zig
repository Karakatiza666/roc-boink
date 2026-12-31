//! The frame loop of `main.game` on the macOS engine (core `Frame`; row F6): the state of
//! `frame.zig`, the calls of `roc_frame` on the main stack, and the replay of the command list
//! on the GPU thread (`tasks.gpuFrame`, hostlib/gpu). The host runs `vsync` at each
//! display refresh while `state` says so (FrameLoop.swift; Android: FrameLoop.kt). An arrival turn runs here, inside
//! `boink_engine_work_done`, when the GPU thread woke the host. No turn waits for the GPU:
//! a refresh is skipped while lists wait for it (`frame.late`).
//! After a turn, `Frame.Out.changed` names what it wrote: the engine shows it with a labeled
//! refresh, at most once in `ui_every_ns`, at once on `Idle` (`Engine.frameTurn`).
const std = @import("std");
const frame = @import("frame.zig");
const abi = @import("roc_platform_abi.zig");
const engine = @import("root.zig");
const tasks = @import("tasks.zig");
const gpu_api = @import("gpu_api");

const A = engine.A;
const Bytes = abi.RocListWith(u8, false);
const gpa = engine.heap;
const TRACE = @hasDecl(@import("root"), "boink_test_entries");

/// ns on the clock of `boink_engine_frame_vsync` (Swift: `CACurrentMediaTime`).
extern fn boink_host_frame_now() u64;

var m: frame.Machine = .{};
/// `Frame.Spec.surface`, owned.
var surface_name: []u8 = &.{};
/// `Frame.Spec.ui_every_ns`.
var ui_every_ns: u64 = 0;
/// The command list of a turn could not be queued (no GPU library): the next turn says so once.
var unsupported = false;
var told = false;
/// Arrival turns run so far (test runs: `await-frame`).
pub var arrival_turns: u64 = 0;

/// After `boink_engine_start`: the loop of `main.game`, if it has one.
pub fn start() void {
    const r = abi.roc_frame_spec();
    defer r.spec.decref(&engine.HOST);
    if (!r.present) return;
    const name = str(&r.spec.surface);
    surface_name = gpa.dupe(u8, name) catch engine.fatalMsg("frame: out of memory");
    ui_every_ns = r.spec.ui_every_ns;
    A.E.frameInit(str(&r.spec.at));
    for (r.spec.labels.items()) |*l| A.E.frameLabel(str(l));
    m = .{ .present = true, .needs_surface = name.len > 0 };
    A.on_write = &wrote;
    tasks.after_work = &arrived;
}

pub fn stop() void {
    A.on_write = null;
    tasks.after_work = null;
    gpa.free(surface_name);
    surface_name = &.{};
    m = .{};
    unsupported = false;
    told = false;
}

/// Bit 0: the app has a game; bit 1: the display link runs.
pub fn state() u32 {
    return @as(u32, @intFromBool(m.present)) | (@as(u32, @intFromBool(m.running())) << 1);
}

pub fn setVisible(visible: bool) void {
    m.visible = visible;
}

/// A `gpu-surface` element (as `boink_engine_gpu_surface`). With no size it has no window: the
/// system took it, and the loop stops until the next one.
pub fn surface(name: []const u8, w: u32, h: u32, what: u32) void {
    if (!m.needs_surface or !std.mem.eql(u8, name, surface_name)) return;
    m.sized(if (what == 2 or (what == 0 and (w == 0 or h == 0))) null else .{ .width = w, .height = h });
}

fn wrote() void {
    m.wrote();
}

pub fn vsync(now_ns: u64, present_ns: u64, scale: f32) void {
    // The steps of a test run come faster than the GPU, and each is a turn.
    if (!TRACE and frame.late(tasks.gpuListsWaiting())) return;
    var turn = m.vsync(now_ns, present_ns, scale) orelse return;
    A.external("boink_engine_frame_vsync", &doVsync, &turn);
}

fn doVsync(ctx: *anyopaque) void {
    const turn: *frame.Turn = @ptrCast(@alignCast(ctx));
    var answer: gpu_api.Answer = .{};
    const got = tasks.gpuTakeFrame(&answer);
    run(turn.*, if (got) &answer else null);
}

/// The GPU thread woke the host (inside `boink_engine_work_done`).
fn arrived() void {
    if (!m.wantsArrival()) return;
    var answer: gpu_api.Answer = .{};
    if (!tasks.gpuTakeFrame(&answer)) return;
    arrival_turns += 1;
    run(m.arrival(boink_host_frame_now()).?, &answer);
}

fn str(s: *const abi.RocStr) []const u8 {
    return if (s.len() == 0) "" else s.asSlice();
}

fn slice(p: ?[*]const u8, len: usize) []const u8 {
    return if (p) |x| x[0..len] else "";
}

/// One call of `roc_frame` with what arrived, then its list to the GPU thread.
fn run(turn: frame.Turn, answer: ?*gpu_api.Answer) void {
    var events: std.ArrayList(u8) = .empty;
    defer events.deinit(gpa);
    var readbacks = Bytes.empty();
    if (answer) |a| {
        events.appendSlice(gpa, slice(a.text, a.text_len)) catch engine.fatalMsg("frame: out of memory");
        readbacks = Bytes.fromSlice(slice(a.body, a.body_len), &engine.HOST);
        tasks.gpuDropFrame(a);
    }
    if (unsupported and !told) {
        told = true;
        noGpu(&events) catch engine.fatalMsg("frame: out of memory");
    }
    const fixed = turn.fixed();
    // The box goes in with no other reference, so the step changes the model in place.
    const model = A.E.MODEL;
    A.E.MODEL = null;
    A.E.DBG_EVENT = "frame";
    const r = abi.roc_frame(model, .{
        .events = Bytes.fromSlice(events.items, &engine.HOST),
        .fixed = Bytes.fromSlice(&fixed, &engine.HOST),
        .mail = Bytes.empty(),
        .readbacks = readbacks,
    });
    A.E.MODEL = r.model;
    const commands = r.out.commands.items();
    if (commands.len > 0 and !tasks.gpuFrame(commands, turn.frame, turn.turn != 0)) unsupported = true;
    r.out.commands.decref(&engine.HOST);
    const idle = r.out.run == .idle;
    m.done(idle, r.out.on_arrival);
    // The ops of the refresh are in the batch of this entry, which the host applies.
    _ = A.E.frameTurn(r.out.changed, turn.now_ns, ui_every_ns, idle);
}

/// The record `Unsupported` of `Frame.Raw.events`.
fn noGpu(events: *std.ArrayList(u8)) !void {
    const text = "frame: core GpuDevice is not in this app (libboink_gpu), so no command list runs";
    const words = 2 + (text.len + 3) / 4;
    if (events.items.len == 0) try word(events, 1);
    try word(events, 0x8005 | @as(u32, @intCast(words)) << 16);
    try word(events, text.len);
    try events.appendSlice(gpa, text);
    try events.appendNTimes(gpa, 0, (4 - text.len % 4) % 4);
}

fn word(list: *std.ArrayList(u8), w: u32) !void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, w, .little);
    try list.appendSlice(gpa, &b);
}
