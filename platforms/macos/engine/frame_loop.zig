//! The frame loop of `main.game` on the macOS engine (core `Frame`; row F6): the state of
//! `frame.zig`, the calls of `roc_frame` on the main stack, and the replay of the command list
//! on the GPU thread (`tasks.gpuFrame`, hostlib/gpu). The host runs `vsync` at each
//! display refresh while `state` says so (FrameLoop.swift; Android: FrameLoop.kt). An arrival turn runs here, inside
//! `boink_engine_work_done`, when the GPU thread woke the host. No turn waits for the GPU:
//! a refresh is skipped while lists wait for it (`frame.late`).
//! The posts of a turn go to the services of the app (hostlib/jobs), and their answers are the mail
//! of the next turn. After a turn, `Frame.Out.changed` names what it wrote: the engine shows it with
//! a labeled refresh, at most once in `ui_every_ns`, at once on `Idle` (`Engine.frameTurn`).
const std = @import("std");
const frame = @import("frame.zig");
const abi = @import("roc_platform_abi.zig");
const engine = @import("root.zig");
const tasks = @import("tasks.zig");
const gpu_api = @import("gpu_api");
const jobs = @import("jobs");
const host_frame = @import("host_frame");
/// The layouts of the answers and of the reports.
const records = @import("gpu_commands");
const times_api = @import("times_api");

const controls = @import("controls.zig");
const media = @import("media.zig");
const parts = @import("parts.zig");
const work_hint = @import("work_hint.zig");

const A = engine.A;
const Bytes = abi.RocListWith(u8, false);
const gpa = engine.heap;
/// A test run waits for the answers itself.
const TRACE = @hasDecl(@import("root"), "boink_test_entries");
const tape = if (TRACE) @import("tape.zig") else struct {};

/// ns on the clock of `boink_engine_frame_vsync` (Swift: `CACurrentMediaTime`).
extern fn boink_host_frame_now() u64;
/// The host calls `boink_engine_work_done` soon.
extern fn boink_host_work_wake() void;

var m: frame.Machine = .{};
/// `Frame.Spec.surface`, owned.
var surface_name: []u8 = &.{};
/// `Frame.Spec.ui_every_ns`.
var ui_every_ns: u64 = 0;
/// The command list of a turn could not be queued (no GPU library): the next turn says so once.
var unsupported = false;
var told = false;
/// The keys, pointers and gamepads. The host gives their events, `readPads` before each vsync turn,
/// and `surface_rect`.
pub var devices: host_frame.Devices = .{};
/// The place of the surface in the window, in the units of the events.
pub var surface_rect: ?host_frame.input.Rect = null;
/// The gamepads of the last `boink_engine_pads`.
var pads: [max_pads]host_frame.input.PadState = undefined;
var pad_count: usize = 0;
const max_pads = 16;
var hint: if (work_hint.is_supported) work_hint.Hint else void = if (work_hint.is_supported) .{} else {};
/// `Frame.Raw.mail` and `Frame.Raw.events` of the next turn: the contract word first, or empty.
var mail: std.ArrayList(u8) = .empty;
var reports: std.ArrayList(u8) = .empty;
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
    tasks.tell_game = &tellGame;
}

pub fn stop() void {
    A.on_write = null;
    tasks.after_work = null;
    tasks.tell_game = null;
    gpa.free(surface_name);
    surface_name = &.{};
    m = .{};
    hold = .{};
    unsupported = false;
    told = false;
    devices = .{};
    surface_rect = null;
    pad_count = 0;
    if (work_hint.is_supported) hint.stop();
    mail.clearAndFree(gpa);
    reports.clearAndFree(gpa);
}

/// Bit 0: the app has a game; bit 1: the display link runs; bit 2: the game draws on a surface.
pub fn state() u32 {
    return @as(u32, @intFromBool(m.present)) | @as(u32, @intFromBool(m.running())) << 1 | @as(u32, @intFromBool(m.needs_surface)) << 2;
}

pub fn setVisible(visible: bool) void {
    m.visible = visible;
    // A key that goes up while the window is hidden can go to another window.
    if (!visible) devices.releaseAll(host_frame.input.unknown_time);
}

/// `boink_engine_input`.
pub fn input(e: controls.Event) void {
    controls.event(&devices, e, controls.own_system);
}

/// `boink_engine_surface_place`: true when the element `name` is the surface of the loop.
pub fn setPlace(name: []const u8, rect: host_frame.input.Rect) bool {
    if (!m.needs_surface or !std.mem.eql(u8, name, surface_name)) return false;
    for ([_]f32{ rect.x, rect.y, rect.w, rect.h }) |v| if (!std.math.isFinite(v)) return true;
    surface_rect = rect;
    return true;
}

/// `boink_engine_pads`.
pub fn setPads(list: []const controls.Pad) void {
    pad_count = @min(list.len, max_pads);
    for (list[0..pad_count], pads[0..pad_count]) |p, *s| s.* = controls.padState(p);
}

/// `boink_engine_key_labels`: the block has a count that says when they are others.
pub fn labelsChanged() void {
    devices.labels +%= 1;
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

/// `boink ask` (dev.zig): the loop stands still, but for `steps` turns of 1/60 s.
pub const Hold = struct { on: bool = false, steps: u32 = 0, ran: u32 = 0 };
pub var hold: Hold = .{};

/// The loop has run a turn.
pub fn hasRun() bool {
    return m.frame > 0;
}

pub fn vsync(now_ns: u64, present_ns: u64, scale: f32) void {
    if (TRACE and tape.player() != null) return;
    // The steps of a test run come faster than the GPU, and each is a turn.
    if (!TRACE and frame.late(tasks.gpuListsWaiting())) {
        if (times_api.api()) |t| t.skipped();
        return;
    }
    var at = now_ns;
    if (hold.on) {
        if (hold.steps == 0 or !m.running()) return;
        hold.steps -= 1;
        hold.ran += 1;
        at = m.clock.last_ns + std.time.ns_per_s / 60;
    }
    var turn = m.vsync(at, present_ns, scale) orelse return;
    A.external("boink_engine_frame_vsync", &doVsync, &turn);
}

fn doVsync(ctx: *anyopaque) void {
    const turn: *frame.Turn = @ptrCast(@alignCast(ctx));
    var answer: gpu_api.Answer = .{};
    const got = tasks.gpuTakeFrame(&answer);
    if (!work_hint.is_supported) return run(turn.*, if (got) &answer else null);
    const start_ns = boink_host_frame_now();
    run(turn.*, if (got) &answer else null);
    const gpu = tasks.gpuListWork();
    hint.turn(turn.now_ns, boink_host_frame_now() -| start_ns, .{ .thread = gpu.thread, .work_ns = gpu.work_ns });
}

/// The GPU thread or a service woke the host (inside `boink_engine_work_done`).
fn arrived() void {
    if (TRACE and tape.player() != null) return;
    if (hold.on or !m.wantsArrival()) return;
    var answer: gpu_api.Answer = .{};
    const got = tasks.gpuTakeFrame(&answer);
    if (!got and mail.items.len == 0) return;
    arrival_turns += 1;
    run(m.arrival(boink_host_frame_now()).?, if (got) &answer else null);
}

/// In an entry of a test run with a tape: its next turn, when all before it has happened. What this
/// host has for the loop is dropped, because the tape has the input of each turn.
pub fn tapeTurn() void {
    var answer: gpu_api.Answer = .{};
    if (tasks.gpuTakeFrame(&answer)) tasks.gpuDropFrame(&answer);
    mail.clearRetainingCapacity();
    reports.clearRetainingCapacity();
    const p = tape.player() orelse return;
    const t = p.turn() orelse {
        // The uploads of the library go on between two turns.
        if (media.running()) |x| x.table.frame(x.svc, 0);
        return;
    };
    const fixed = std.mem.sliceAsBytes(t.fixed[0..t.words]);
    const wide = struct {
        fn at(words: []const u32, i: usize) u64 {
            return words[i] | @as(u64, words[i + 1]) << 32;
        }
    }.at;
    call(.{
        .events = Bytes.fromSlice(t.lists[0], &engine.HOST),
        .fixed = Bytes.fromSlice(fixed, &engine.HOST),
        .mail = Bytes.fromSlice(t.lists[2], &engine.HOST),
        .readbacks = Bytes.fromSlice(t.lists[1], &engine.HOST),
    }, .{ .frame = wide(&t.fixed, 2), .arrival = t.arrival, .now_ns = wide(&t.fixed, 4), .hash = t.hash });
}

/// The answers of posts and the reports of ports, for the next turn (dropped with no `game`:
/// nothing reads them). Root gives this to hostlib/jobs.
pub fn serviceEvent(e: jobs.Event) void {
    if (!m.present) return;
    (switch (e) {
        .mail => |x| records.putReadback(&mail, gpa, x.port, x.stamp, x.frame, x.status, x.data),
        .lost => |x| records.putReport(&reports, gpa, records.service_lost, x.port, x.text),
        .behind => |x| records.putBehind(&reports, gpa, x.port, x.depth),
    }) catch outOfMemory();
}

/// `Frame.tell!`: the next turn gets the text. Its handler wakes a loop that is `Idle` (`wrote`).
fn tellGame(text: []const u8) void {
    records.putReadback(&mail, gpa, page_port, 0, m.frame, 200, text) catch outOfMemory();
}

/// The posts of the list of vsync turn `frame` or of an arrival turn after it.
const Posts = struct {
    frame: u64,

    pub fn post(p: *Posts, port: u32, stamp: u64, data: []const u8) void {
        const waiting = mail.items.len;
        // With no services no port is open.
        if (jobs.servicesOn()) jobs.post(port, stamp, p.frame, data) else serviceEvent(.{ .mail = .{ .port = port, .stamp = stamp, .frame = p.frame, .status = refused, .data = "" } });
        // A port that is not open answers at once, and no thread wakes the host for it.
        if (!TRACE and waiting == 0 and mail.items.len > 0) boink_host_work_wake();
    }

    pub fn hostPost(_: *Posts, port: u32, data: []const u8) void {
        switch (port) {
            sound_port => tasks.soundPost(port, data),
            device_port => host_frame.input.devicePost(data, Motors{}),
            else => {},
        }
    }
};
const refused = 12;
/// core `Audio.port` and `Controls.port`.
const sound_port = 0x80000001;
const device_port = 0x80000002;
/// core `Frame.page_port`: the texts of the page.
const page_port = 0x80000003;

/// The motors and the focus of the host.
const Motors = struct {
    pub fn rumble(_: Motors, pad: u32, low: f32, high: f32, ms: u32) void {
        const f = parts.given.rumble orelse return;
        if (pad == host_frame.input.phone_pad) return f(pad, 0, low, high, ms);
        const p = &devices.pads[pad];
        if (p.connected) f(pad, p.device, low, high, ms);
    }

    pub fn focus(_: Motors, action: host_frame.input.FocusAction) void {
        if (parts.given.focus) |f| f(@backingInt(action));
    }
};

fn outOfMemory() noreturn {
    engine.fatalMsg("frame: out of memory");
}

fn str(s: *const abi.RocStr) []const u8 {
    return if (s.len() == 0) "" else s.asSlice();
}

fn slice(p: ?[*]const u8, len: usize) []const u8 {
    return if (p) |x| x[0..len] else "";
}

/// One call of `roc_frame` with what arrived, then its list to the GPU thread.
fn run(turn: frame.Turn, answer: ?*gpu_api.Answer) void {
    var readbacks = Bytes.empty();
    if (answer) |a| {
        appendRecords(&reports, slice(a.text, a.text_len));
        readbacks = Bytes.fromSlice(slice(a.body, a.body_len), &engine.HOST);
        tasks.gpuDropFrame(a);
    }
    if (unsupported and !told) {
        told = true;
        records.putReport(&reports, gpa, records.unsupported, 0, no_gpu) catch outOfMemory();
    }
    if (turn.turn == 0) devices.readPads(pads[0..pad_count], turn.now_ns);
    var block = turn.block(&devices, surface_rect);
    if (media.running()) |x| x.table.audio_state(x.svc, turn.now_ns, host_frame.audioWords(&block));
    var fixed: [host_frame.fixed.byte_count]u8 = undefined;
    host_frame.putBytes(&fixed, &block);
    const events = Bytes.fromSlice(reports.items, &engine.HOST);
    reports.clearRetainingCapacity();
    const answers = Bytes.fromSlice(mail.items, &engine.HOST);
    mail.clearRetainingCapacity();
    call(.{
        .events = events,
        .fixed = Bytes.fromSlice(&fixed, &engine.HOST),
        .mail = answers,
        .readbacks = readbacks,
    }, .{ .frame = turn.frame, .arrival = turn.turn != 0, .now_ns = turn.now_ns });
}

/// A turn with its input. `hash`: that of its command list on a tape.
const Given = struct { frame: u64, arrival: bool, now_ns: u64, hash: ?u32 = null };

fn call(raw: @typeInfo(@TypeOf(abi.roc_frame)).@"fn".param_types[1].?, turn: Given) void {
    // The box goes in with no other reference, so the step changes the model in place.
    const model = A.E.MODEL;
    A.E.MODEL = null;
    A.E.DBG_EVENT = "frame";
    const times = times_api.api();
    const start_ns = times_api.start(times);
    const r = abi.roc_frame(model, raw);
    times_api.end(times, .turn, start_ns);
    A.E.MODEL = r.model;
    const commands = r.out.commands.items();
    if (TRACE) if (turn.hash) |h| tape.player().?.done(commands, h);
    if (commands.len > 0) {
        var posts: Posts = .{ .frame = turn.frame };
        if (host_frame.route(commands, turn.arrival, &posts) and !tasks.gpuFrame(commands, turn.frame, turn.arrival)) unsupported = true;
    }
    // Uploads share the budget of a frame with its list.
    if (!turn.arrival) if (media.running()) |x| x.table.frame(x.svc, commands.len);
    r.out.commands.decref(&engine.HOST);
    const idle = r.out.run == .idle;
    m.done(idle, r.out.on_arrival);
    // The ops of the refresh are in the batch of this entry, which the host applies.
    _ = A.E.frameTurn(r.out.changed, turn.now_ns, ui_every_ns, r.out.run != .@"continue");
}

const no_gpu = "frame: core GpuDevice is not in this app (libboink_gpu), so no command list runs";

/// Records onto records, the contract word once.
fn appendRecords(to: *std.ArrayList(u8), from: []const u8) void {
    if (from.len <= 4) return;
    to.appendSlice(gpa, if (to.items.len == 0) from else from[4..]) catch outOfMemory();
}
