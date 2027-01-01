//! `zig build gpu-zig-test`: the present thread P (`present.zig`) on an offscreen window of a real
//! adapter: P draws frame records (`uiframe.zig`) while G (`gpu.Service`) writes a canvas, and the
//! tests compare the pixels of a `Read` step. No adapter: skipped, as gpu_test.zig.
const std = @import("std");
const gpu = @import("gpu");
const ui = gpu.uiframe;
const Present = gpu.present.Present;

const gpa = std.heap.c_allocator;
const W = 64;
const H = 32;

fn noWake(_: ?*anyopaque, _: u64) void {}

fn backend() gpu.Backends {
    const v = std.mem.span(std.c.getenv("BOINK_GPU_TEST_BACKEND") orelse return .os);
    return std.meta.stringToEnum(gpu.Backends, v) orelse .os;
}

fn required() bool {
    const v = std.c.getenv("BOINK_GPU_REQUIRED") orelse return false;
    return std.mem.eql(u8, std.mem.span(v), "1");
}

fn sleepMs(ms: u64) void {
    var ts: std.c.timespec = .{ .sec = @intCast(ms / 1000), .nsec = @intCast((ms % 1000) * 1_000_000) };
    _ = std.c.nanosleep(&ts, null);
}

/// Wait until `check(ctx)` holds: a counter wait (no time is asserted). Gives up after a long
/// bound so that a broken build fails and does not hang.
fn until(ctx: anytype, comptime check: fn (@TypeOf(ctx)) bool) !void {
    var n: u32 = 0;
    while (!check(ctx)) : (n += 1) {
        if (n > 20000) return error.Timeout;
        sleepMs(1);
    }
}

fn expect200(a: *gpu.Answer) !void {
    if (a.status != 200) {
        std.debug.print("[present-test] status {d}: {s}\n", .{ a.status, a.text });
        return error.TestUnexpectedResult;
    }
}

const Fix = struct {
    s: *gpu.Service,
    p: *Present,
    win: u32,
    ids: ui.Ids = .{},

    fn init(slots: u8) !?Fix {
        return initWith(.{ .slots = slots }, null);
    }

    fn initWith(popts: gpu.present.Options, log: ?*gpu.EventLog) !?Fix {
        return initScopes(popts, log, null);
    }

    /// `frame_scopes`: `gpu.Options.frame_scopes` (null: on in Debug builds).
    fn initScopes(popts: gpu.present.Options, log: ?*gpu.EventLog, frame_scopes: ?bool) !?Fix {
        const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend(), .log = log, .frame_scopes = frame_scopes });
        var a = s.call(120, 0, "", "", 0);
        defer a.deinit(gpa);
        if (a.status == 6) {
            std.debug.print("[present-test] SKIP: no GPU adapter here: {s}\n", .{a.text});
            s.stop();
            if (required()) return error.NoAdapter;
            return null;
        }
        try expect200(&a);
        const p = try Present.start(gpa, s, popts);
        const win = try p.addOffscreen(W, H);
        return .{ .s = s, .p = p, .win = win };
    }

    fn deinit(f: *Fix) void {
        f.p.stop();
        f.s.stop();
    }

    fn record(f: *Fix, frame: u64) !*ui.Record {
        return f.p.record(f.win, W, H, frame) orelse error.NoFreeRecord;
    }

    /// Hand `r` with a read of the whole window, wait, and give the pixels (RGBA rows).
    fn show(f: *Fix, r: *ui.Record, out: *[W * H * 4]u8) !void {
        try r.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, out);
        f.p.wait(try f.p.hand(r));
        try std.testing.expect(r.readsOk());
        try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
    }
};

fn quad(r: *ui.Record, src: ui.Source, blend: ui.Blend, x0: f32, y0: f32, x1: f32, y1: f32, col: [4]u8, scissor: ?ui.Rect) !void {
    const v = [4]ui.Vertex{
        .{ .pos = .{ x0, y0 }, .col = col, .uv = .{ 0, 0 } },
        .{ .pos = .{ x1, y0 }, .col = col, .uv = .{ 1, 0 } },
        .{ .pos = .{ x1, y1 }, .col = col, .uv = .{ 1, 1 } },
        .{ .pos = .{ x0, y1 }, .col = col, .uv = .{ 0, 1 } },
    };
    try r.draw(src, blend, &v, &.{ 0, 1, 2, 0, 2, 3 }, scissor);
}

const white = [4]u8{ 255, 255, 255, 255 };

fn px(out: []const u8, x: usize, y: usize) [4]u8 {
    return out[(y * W + x) * 4 ..][0..4].*;
}

fn expectPx(out: []const u8, x: usize, y: usize, want: [4]u8) !void {
    const got = px(out, x, y);
    for (got, want) |g, w| if (@max(g, w) - @min(g, w) > 1) {
        std.debug.print("[present-test] pixel {d},{d}: {any}, want {any}\n", .{ x, y, got, want });
        return error.TestUnexpectedResult;
    };
}

fn solid(comptime n: usize, col: [4]u8) [n * 4]u8 {
    var b: [n * 4]u8 = undefined;
    for (0..n) |i| b[i * 4 ..][0..4].* = col;
    return b;
}

test "present: a record draws textures, shapes, scissors, the 3 blends and a target" {
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    var out: [W * H * 4]u8 = undefined;

    const a = f.ids.take();
    const t = f.ids.take();
    var r = try f.record(0);
    try r.create(.{ .id = a, .w = 2, .h = 2, .filter = .nearest }, &solid(4, .{ 255, 0, 0, 255 }));
    try r.create(.{ .id = t, .w = 8, .h = 8, .target = true }, "");
    try r.renderTarget(t);
    try quad(r, .none, .over, 0, 0, 8, 8, .{ 255, 255, 0, 255 }, null);
    try r.renderTarget(null);
    try quad(r, .{ .texture = a }, .over, 0, 0, 32, 32, white, null);
    try quad(r, .none, .over, 16, 0, 48, 16, .{ 0, 128, 0, 128 }, null);
    try quad(r, .none, .over, 0, 0, 64, 32, .{ 0, 0, 255, 255 }, .{ .x = 48, .y = 16, .w = 16, .h = 16 });
    try quad(r, .none, .add, 0, 16, 8, 32, .{ 0, 100, 0, 100 }, null);
    try quad(r, .none, .copy, 24, 24, 32, 32, .{ 10, 20, 30, 40 }, null);
    try quad(r, .{ .texture = t }, .over, 40, 16, 48, 24, white, null);
    try f.show(r, &out);
    try expectPx(&out, 4, 4, .{ 255, 0, 0, 255 });
    try expectPx(&out, 20, 4, .{ 127, 128, 0, 255 });
    try expectPx(&out, 40, 4, .{ 0, 128, 0, 128 });
    try expectPx(&out, 56, 24, .{ 0, 0, 255, 255 });
    try expectPx(&out, 56, 4, .{ 0, 0, 0, 0 });
    try expectPx(&out, 4, 20, .{ 255, 100, 0, 255 });
    try expectPx(&out, 28, 28, .{ 10, 20, 30, 40 });
    try expectPx(&out, 44, 20, .{ 255, 255, 0, 255 });

    // The target keeps its pixels; a texture that a record destroys is drawn by it first.
    r = try f.record(0);
    try quad(r, .{ .texture = t }, .over, 0, 0, 8, 8, white, null);
    try quad(r, .{ .texture = a }, .over, 32, 24, 40, 32, white, null);
    try r.destroy(a);
    try f.show(r, &out);
    try expectPx(&out, 4, 4, .{ 255, 255, 0, 255 });
    try expectPx(&out, 36, 28, .{ 255, 0, 0, 255 });

    // A destroyed id draws nothing, and a new texture never gets its id.
    const b = f.ids.take();
    try std.testing.expect(b != a);
    r = try f.record(0);
    try r.create(.{ .id = b, .w = 1, .h = 1 }, &.{ 0, 0, 255, 255 });
    try quad(r, .{ .texture = a }, .over, 0, 0, 8, 8, white, null);
    try quad(r, .{ .texture = b }, .over, 8, 0, 16, 8, white, null);
    try f.show(r, &out);
    try expectPx(&out, 4, 4, .{ 0, 0, 0, 0 });
    try expectPx(&out, 12, 4, .{ 0, 0, 255, 255 });
    try std.testing.expect(f.p.statsNow().stale >= 1);
}

// ------------------------------------------------------------------ the canvas of the app

/// A command list in the words of `core` `Encoder` (as gpu_test.zig).
const List = struct {
    b: std.ArrayList(u8) = .empty,

    fn deinit(l: *List) void {
        l.b.deinit(gpa);
    }
    fn words(l: *List, ws: []const u32) !void {
        for (ws) |w| {
            var x: [4]u8 = undefined;
            std.mem.writeInt(u32, &x, w, .little);
            try l.b.appendSlice(gpa, &x);
        }
    }
};

const paint =
    \\@group(0) @binding(0) var<storage, read> color: array<u32>;
    \\@group(0) @binding(1) var out: texture_storage_2d<rgba8unorm, write>;
    \\@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
    \\  let d = textureDimensions(out);
    \\  if (id.x < d.x * d.y) { textureStore(out, vec2u(id.x % d.x, id.x / d.x), unpack4x8unorm(color[0])); }
    \\}
;

/// A canvas surface of G (16 x 16), the paint pipeline and its color buffer.
const Canvas = struct {
    handle: u64,
    pipe: u64,
    color: u64,

    fn init(s: *gpu.Service) !Canvas {
        return initNamed(s, "canvas");
    }

    fn initNamed(s: *gpu.Service, name: []const u8) !Canvas {
        const t = try s.submit(128, 0, name, "", 1);
        s.surfaceReady(name, .none, 16, 16);
        var sf = s.wait(t);
        defer sf.deinit(gpa);
        try expect200(&sf);
        var p = s.call(121, 1, paint, "main\n64\n0 r 4\n1 s 0\n", 0);
        defer p.deinit(gpa);
        try expect200(&p);
        var b = s.call(123, 16, "1\tapp", "", 0);
        defer b.deinit(gpa);
        try expect200(&b);
        return .{ .handle = sf.num, .pipe = p.num, .color = b.num };
    }

    /// The frame list that paints the canvas `rgba`.
    fn list(cv: Canvas, rgba: [4]u8) !List {
        var l: List = .{};
        try l.words(&.{1});
        try l.words(&.{ 0x0201 | 6 << 16, @intCast(cv.color), 0, 0, 4, std.mem.readInt(u32, &rgba, .little) });
        try l.words(&.{ 0x0203 | 6 << 16, @intCast(cv.pipe), 256, 2, @intCast(cv.color), @intCast(cv.handle) });
        return l;
    }

    fn send(cv: Canvas, p: *Present, frame: u64, rgba: [4]u8) !void {
        var l = try cv.list(rgba);
        defer l.deinit();
        try p.frameList(l.b.items, frame, false);
    }
};

test "present: the canvas texture of the app is drawn after the frame list of its turn" {
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    var out: [W * H * 4]u8 = undefined;
    // G is busy when the list comes: P waits for it before it samples the canvas.
    f.s.testSleep(150);
    try cv.send(f.p, 1, .{ 0, 200, 0, 255 });
    var r = try f.record(1);
    try quad(r, .{ .canvas = .{ .handle = cv.handle } }, .over, 0, 0, 32, 32, white, null);
    try f.show(r, &out);
    try expectPx(&out, 8, 8, .{ 0, 200, 0, 255 });
    try expectPx(&out, 40, 8, .{ 0, 0, 0, 0 });
    // No frame loop (stage 1): the canvas as the queue left it.
    r = try f.record(0);
    try quad(r, .{ .canvas = .{ .handle = cv.handle, .filter = .nearest } }, .over, 32, 0, 64, 32, white, null);
    try f.show(r, &out);
    try expectPx(&out, 40, 8, .{ 0, 200, 0, 255 });
    try std.testing.expectEqual(@as(u64, 0), f.p.statsNow().late);
}

test "present: two records per window and the gate: the canvas is never newer than the record (T-gate-1, T-gate-3)" {
    var log: gpu.EventLog = .{};
    var f = try Fix.initWith(.{ .slots = 2 }, &log) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    var out1: [W * H * 4]u8 = undefined;
    var out2: [W * H * 4]u8 = undefined;
    f.p.testKeepRecords(true);
    try cv.send(f.p, 1, .{ 200, 0, 0, 255 });
    const r1 = try f.record(1);
    try quad(r1, .{ .canvas = .{ .handle = cv.handle } }, .over, 0, 0, 64, 32, white, null);
    try r1.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, &out1);
    const s1 = try f.p.hand(r1);
    // The list of the next turn comes while P has record 1: G must not run it yet.
    try cv.send(f.p, 2, .{ 0, 0, 200, 255 });
    const r2 = try f.record(2);
    try std.testing.expectEqual(@as(u32, 0), f.p.freeSlots(f.win));
    try std.testing.expect(f.p.record(f.win, W, H, 3) == null);
    try quad(r2, .{ .canvas = .{ .handle = cv.handle } }, .over, 0, 0, 64, 32, white, null);
    try r2.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, &out2);
    const s2 = try f.p.hand(r2);
    // G has seen the list of frame 2 and held it at its gate.
    try until(f.s, struct {
        fn c(s: *gpu.Service) bool {
            return s.pipeStats().gate_waits >= 1;
        }
    }.c);
    f.p.testKeepRecords(false);
    f.p.wait(s1);
    f.p.wait(s2);
    try std.testing.expect(r1.readsOk() and r2.readsOk());
    try expectPx(&out1, 8, 8, .{ 200, 0, 0, 255 });
    try expectPx(&out2, 8, 8, .{ 0, 0, 200, 255 });
    try std.testing.expectEqual(@as(u32, 2), f.p.freeSlots(f.win));
    // The list of frame 2 writes the canvas of record 1: it ran after P submitted record 1.
    const sub = log.find(.rec_submit, s1) orelse return error.NoEvent;
    const run2 = log.find(.list_run, 2) orelse return error.NoEvent;
    try std.testing.expect(sub < run2);
    try std.testing.expectEqual(@as(u64, 0), f.s.pipeStats().gate_open_early);
}

test "present: the gate is per surface: a list that writes another canvas runs at once (T-gate-2)" {
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    const a = try Canvas.initNamed(f.s, "ca");
    const b = try Canvas.initNamed(f.s, "cb");
    var out: [W * H * 4]u8 = undefined;
    f.p.testKeepRecords(true);
    try a.send(f.p, 1, .{ 200, 0, 0, 255 });
    const r1 = try f.record(1);
    try quad(r1, .{ .canvas = .{ .handle = a.handle } }, .over, 0, 0, W, H, white, null);
    try r1.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, &out);
    const s1 = try f.p.hand(r1);
    // List 2 writes canvas B only: it runs while P still keeps record 1.
    try b.send(f.p, 2, .{ 0, 0, 200, 255 });
    try std.testing.expect(f.s.waitFrameRun(2, 20000));
    try std.testing.expectEqual(@as(u64, 0), f.p.finishedCount());
    try std.testing.expectEqual(@as(u64, 1), f.s.pipeStats().gate_open_early);
    f.p.testKeepRecords(false);
    f.p.wait(s1);
    try std.testing.expect(r1.readsOk());
    try expectPx(&out, 8, 8, .{ 200, 0, 0, 255 });
}

test "present: the gate keeps the order of the queue: a kind behind a gated list waits (T-gate-4)" {
    var log: gpu.EventLog = .{};
    var f = try Fix.initWith(.{ .slots = 2 }, &log) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    f.p.testKeepRecords(true);
    const r1 = try f.record(0);
    try quad(r1, .{ .canvas = .{ .handle = cv.handle } }, .over, 0, 0, W, H, white, null);
    const s1 = try f.p.hand(r1);
    // The latch: G has the list and the kind in its first round, so a kind that goes first has its answer before the gate counts.
    f.s.testCloseLatch();
    try cv.send(f.p, 2, .{ 0, 0, 200, 255 });
    const t = try f.s.submit(137, 0, "", "", 0);
    f.s.testOpenLatch();
    try until(f.s, struct {
        fn c(s: *gpu.Service) bool {
            return s.pipeStats().gate_waits >= 1;
        }
    }.c);
    if (f.s.take(t)) |x| {
        var y = x;
        y.deinit(gpa);
        return error.TestUnexpectedResult;
    }
    f.p.testKeepRecords(false);
    f.p.wait(s1);
    var ans = f.s.wait(t);
    defer ans.deinit(gpa);
    try expect200(&ans);
    const run2 = log.find(.list_run, 2) orelse return error.NoEvent;
    const answered = log.find(.answer, t) orelse return error.NoEvent;
    try std.testing.expect(run2 < answered);
}

test "present: the gate falls back to all records when a record samples 9 canvases (T-gate-5)" {
    var log: gpu.EventLog = .{};
    var f = try Fix.initWith(.{ .slots = 2 }, &log) orelse return error.SkipZigTest;
    defer f.deinit();
    const a = try Canvas.initNamed(f.s, "ca");
    const b = try Canvas.initNamed(f.s, "cb");
    f.p.testKeepRecords(true);
    const r1 = try f.record(0);
    try quad(r1, .{ .canvas = .{ .handle = a.handle } }, .over, 0, 0, 8, 8, white, null);
    // 8 more canvas handles (no such surface: stale draws) overflow the 8 samples of a record.
    for (0..8) |i| try quad(r1, .{ .canvas = .{ .handle = 100000 + i } }, .over, 0, 0, 8, 8, white, null);
    const s1 = try f.p.hand(r1);
    // List 2 writes canvas B, which record 1 does not name: with the overflow it still waits.
    try b.send(f.p, 2, .{ 0, 0, 200, 255 });
    try until(f.s, struct {
        fn c(s: *gpu.Service) bool {
            return s.pipeStats().gate_waits >= 1;
        }
    }.c);
    f.p.testKeepRecords(false);
    f.p.wait(s1);
    try std.testing.expect(f.s.waitFrameRun(2, 20000));
    const sub = log.find(.rec_submit, s1) orelse return error.NoEvent;
    const run2 = log.find(.list_run, 2) orelse return error.NoEvent;
    try std.testing.expect(sub < run2);
    try std.testing.expectEqual(@as(u64, 0), f.s.pipeStats().gate_open_early);
}

test "present: a hidden window keeps the ops and the targets of its records" {
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    var out: [W * H * 4]u8 = undefined;
    const t = f.ids.take();
    const tt = f.ids.take();
    f.p.setVisible(f.win, false);
    var r = try f.record(0);
    try r.create(.{ .id = t, .w = 1, .h = 1 }, &.{ 0, 0, 255, 255 });
    try r.create(.{ .id = tt, .w = 4, .h = 4, .target = true }, "");
    try r.renderTarget(tt);
    try quad(r, .none, .over, 0, 0, 4, 4, .{ 255, 255, 0, 255 }, null);
    try r.renderTarget(null);
    try quad(r, .{ .texture = t }, .over, 0, 0, 8, 8, white, null);
    try r.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, &out);
    f.p.wait(try f.p.hand(r));
    try std.testing.expect(!r.readsOk());
    const st = f.p.statsNow();
    try std.testing.expectEqual(@as(u64, 1), st.skipped);
    try std.testing.expectEqual(@as(u64, 0), st.presented);

    f.p.setVisible(f.win, true);
    r = try f.record(0);
    try quad(r, .{ .texture = t }, .over, 0, 0, 8, 8, white, null);
    try quad(r, .{ .texture = tt }, .over, 8, 0, 16, 8, white, null);
    try f.show(r, &out);
    try expectPx(&out, 4, 4, .{ 0, 0, 255, 255 });
    try expectPx(&out, 12, 4, .{ 255, 255, 0, 255 });
}

test "present: a new window size configures the window again" {
    var f = try Fix.init(1) orelse return error.SkipZigTest;
    defer f.deinit();
    const before = f.p.statsNow().configured;
    var out: [16 * 8 * 4]u8 = undefined;
    const r = f.p.record(f.win, 16, 8, 0) orelse return error.NoFreeRecord;
    try std.testing.expectEqual(@as(u32, 0), f.p.freeSlots(f.win));
    try quad(r, .none, .over, 0, 0, 16, 8, .{ 9, 8, 7, 255 }, null);
    try r.read(0, .{ .x = 0, .y = 0, .w = 16, .h = 8 }, &out);
    f.p.wait(try f.p.hand(r));
    try std.testing.expect(r.readsOk());
    try std.testing.expectEqualSlices(u8, &.{ 9, 8, 7, 255 }, out[out.len - 4 ..]);
    try std.testing.expectEqual(before + 1, f.p.statsNow().configured);
    // A read outside the window fails.
    var big: [W * H * 4]u8 = undefined;
    const r2 = f.p.record(f.win, 16, 8, 0) orelse return error.NoFreeRecord;
    try r2.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, &big);
    f.p.wait(try f.p.hand(r2));
    try std.testing.expect(!r2.readsOk());
}

test "present: the device lock defers the rounds of G while P holds it" {
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    f.s.dev.lockP(.both);
    const t = try f.s.submit(137, 0, "", "", 0);
    sleepMs(40);
    const early = f.s.take(t);
    f.s.dev.unlockP(.both, f.s);
    if (early) |a| {
        var x = a;
        x.deinit(gpa);
        return error.TestUnexpectedResult;
    }
    var a = f.s.wait(t);
    defer a.deinit(gpa);
    try expect200(&a);
}

// ------------------------------------------------------------------ test tools (frame-pipelining.md 12)

const Wakes = struct {
    m: gpu.Lock = .{},
    last: ?gpu.present.Event = null,
    throttled: u32 = 0,

    fn wake(ctx: ?*anyopaque, ev: gpu.present.Event) void {
        const w: *Wakes = @ptrCast(@alignCast(ctx.?));
        w.m.lock();
        defer w.m.unlock();
        w.last = ev;
        if (ev.kind == .throttled) w.throttled += 1;
    }
};

test "present: a fake surface: outdated and lost configure again, both records present (T-surface-1)" {
    var log: gpu.EventLog = .{};
    var f = try Fix.initWith(.{ .slots = 2 }, &log) orelse return error.SkipZigTest;
    defer f.deinit();
    const fw = try f.p.addFake(W, H, &.{ .outdated, .ok, .lost, .ok });
    const before = f.p.statsNow();
    var out: [W * H * 4]u8 = undefined;
    var seqs: [2]u64 = undefined;
    for (&seqs, 0..) |*sq, i| {
        const r = f.p.record(fw, W, H, 0) orelse return error.NoFreeRecord;
        try quad(r, .none, .over, 0, 0, W, H, .{ @intCast(10 + i), 20, 30, 255 }, null);
        if (i == 1) try r.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, &out);
        sq.* = try f.p.hand(r);
    }
    // P waits at the latch, as in a Fifo acquire, until the test lets it through.
    try until(.{ f.p, fw }, struct {
        fn c(x: struct { *Present, u32 }) bool {
            return x[0].fakeState(x[1]).waiting == 1;
        }
    }.c);
    try std.testing.expectEqual(@as(u64, 0), f.p.fakeState(fw).presents);
    f.p.fakeRelease(fw, 4);
    f.p.wait(seqs[1]);
    const st = f.p.statsNow();
    try std.testing.expectEqual(before.reconfigured + 2, st.reconfigured);
    try std.testing.expectEqual(before.presented + 2, st.presented);
    const fs = f.p.fakeState(fw);
    try std.testing.expectEqual(@as(u64, 4), fs.acquires);
    try std.testing.expectEqual(@as(u64, 2), fs.presents);
    try expectPx(&out, 8, 8, .{ 11, 20, 30, 255 });
    // The order of one record in the log.
    for (seqs) |sq| {
        const take = log.find(.rec_take, sq) orelse return error.NoEvent;
        const acq = log.find(.acquire, sq) orelse return error.NoEvent;
        const sub = log.find(.rec_submit, sq) orelse return error.NoEvent;
        const pre = log.find(.present, sq) orelse return error.NoEvent;
        try std.testing.expect(take < acq and acq < sub and sub < pre);
    }
}

test "present: a fake surface: a timeout throttles the window and opens the gate (T-surface-2)" {
    var wakes: Wakes = .{};
    var f = try Fix.initWith(.{ .slots = 2, .wake = Wakes.wake, .ctx = &wakes }, null) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    const fw = try f.p.addFake(W, H, &.{.timeout});
    f.p.fakeRelease(fw, 1);
    const r = f.p.record(fw, W, H, 0) orelse return error.NoFreeRecord;
    try quad(r, .{ .canvas = .{ .handle = cv.handle } }, .over, 0, 0, W, H, white, null);
    const sq = try f.p.hand(r);
    // The list after the record waits for it; it runs once P skipped the record.
    try cv.send(f.p, 3, .{ 1, 2, 3, 255 });
    f.p.wait(sq);
    try std.testing.expect(f.s.waitFrameRun(3, 20000));
    const st = f.p.statsNow();
    try std.testing.expectEqual(@as(u64, 1), st.throttled);
    try std.testing.expectEqual(@as(u64, 0), f.p.fakeState(fw).presents);
    // The wake comes after the record is back (`wait` can return first).
    try until(&wakes, struct {
        fn c(w: *Wakes) bool {
            w.m.lock();
            defer w.m.unlock();
            return w.throttled >= 1;
        }
    }.c);
    wakes.m.lock();
    defer wakes.m.unlock();
    try std.testing.expectEqual(@as(u32, 1), wakes.throttled);
    try std.testing.expectEqual(gpu.present.Event.Kind.throttled, wakes.last.?.kind);
}

test "present: P waits for a frame list with no polling quantum (T-wait-1)" {
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    f.s.testCloseLatch();
    try cv.send(f.p, 1, .{ 0, 9, 0, 255 });
    const r = try f.record(1);
    try quad(r, .{ .canvas = .{ .handle = cv.handle } }, .over, 0, 0, 8, 8, white, null);
    const sq = try f.p.hand(r);
    try until(f.s, struct {
        fn c(s: *gpu.Service) bool {
            return s.pipeStats().frame_waiters == 1;
        }
    }.c);
    const a = f.s.pipeStats();
    // Setup only: P waits a while; no wake may come in that time.
    sleepMs(40);
    f.s.testOpenLatch();
    f.p.wait(sq);
    const b = f.s.pipeStats();
    try std.testing.expect(b.frame_wakes - a.frame_wakes <= b.frame_signals - a.frame_signals);
    try std.testing.expectEqual(@as(u64, 0), f.p.statsNow().late);
}

test "present: a canvas that G resizes while P holds it for a record is drawn as it was (T-canvas-1)" {
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    var out: [W * H * 4]u8 = undefined;
    try cv.send(f.p, 1, .{ 200, 0, 0, 255 });
    f.p.testPauseCanvas(true);
    const r = try f.record(1);
    try quad(r, .{ .canvas = .{ .handle = cv.handle, .filter = .nearest } }, .over, 0, 0, W, H, white, null);
    try r.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, &out);
    const sq = try f.p.hand(r);
    // P holds a reference to the canvas texture, not yet encoded.
    try until(f.p, struct {
        fn c(p: *Present) bool {
            return p.canvasWaiting() == 1;
        }
    }.c);
    try std.testing.expectEqual(@as(i64, 1), f.s.canvasRefs());
    // G replaces the storage texture of the canvas (a new size) and releases the old one.
    f.s.surfaceResized("canvas", 32, 32);
    f.s.sync();
    f.p.testPauseCanvas(false);
    f.p.wait(sq);
    try std.testing.expect(r.readsOk());
    try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
    try expectPx(&out, 8, 8, .{ 200, 0, 0, 255 });
    try std.testing.expectEqual(@as(i64, 0), f.s.canvasRefs());
    // The next record draws the new texture: the old picture where it fits, zero outside.
    const r2 = try f.record(0);
    try quad(r2, .{ .canvas = .{ .handle = cv.handle, .filter = .nearest } }, .over, 0, 0, W, H, white, null);
    try f.show(r2, &out);
    try expectPx(&out, 8, 8, .{ 200, 0, 0, 255 });
    try expectPx(&out, 60, 28, .{ 0, 0, 0, 0 });
    try std.testing.expectEqual(@as(i64, 0), f.s.canvasRefs());
}

/// An allocator that never gives memory back and writes zeros over what is freed: a read after
/// free sees 0 (a gate count of 0 holds every gated list), so the fault shows in the test.
const Poison = struct {
    fn alloc(_: *anyopaque, n: usize, a: std.mem.Alignment, ra: usize) ?[*]u8 {
        return gpa.vtable.alloc(gpa.ptr, n, a, ra);
    }
    fn resize(_: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, ra: usize) bool {
        return gpa.vtable.resize(gpa.ptr, m, a, n, ra);
    }
    fn remap(_: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, ra: usize) ?[*]u8 {
        return gpa.vtable.remap(gpa.ptr, m, a, n, ra);
    }
    fn free(_: *anyopaque, m: []u8, _: std.mem.Alignment, _: usize) void {
        @memset(m, 0);
    }
    const vtable: std.mem.Allocator.VTable = .{ .alloc = alloc, .resize = resize, .remap = remap, .free = free };
    var dummy: u8 = 0;
    const allocator: std.mem.Allocator = .{ .ptr = &dummy, .vtable = &vtable };
};

test "present: stop with a gated list queued: the list runs after P is gone (T-stop-1)" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend() });
    var a = s.call(120, 0, "", "", 0);
    defer a.deinit(gpa);
    if (a.status == 6) {
        s.stop();
        if (required()) return error.NoAdapter;
        return error.SkipZigTest;
    }
    try expect200(&a);
    const cv = try Canvas.init(s);
    const p = try Present.start(Poison.allocator, s, .{ .slots = 2 });
    const win = try p.addOffscreen(W, H);
    // P keeps record 1; G stops at the latch; the list of frame 5 waits for record 1, behind it.
    p.testKeepRecords(true);
    const r = p.record(win, W, H, 0) orelse return error.NoFreeRecord;
    try quad(r, .{ .canvas = .{ .handle = cv.handle } }, .over, 0, 0, 8, 8, white, null);
    _ = try p.hand(r);
    s.testCloseLatch();
    try cv.send(p, 5, .{ 1, 2, 3, 255 });
    // P draws record 1 and goes; its memory is zeros now.
    p.stop();
    try std.testing.expect(!s.presentAttached());
    s.testOpenLatch();
    // The list runs: G does not read the count of a stopped P.
    const ran = s.waitFrameRun(5, 5000);
    if (!ran) return error.TestUnexpectedResult; // G is stuck at the gate: no `s.stop` (it would wait)
    s.stop();
}

fn deferred1(s: *gpu.Service) bool {
    return s.pipeStats().g_deferred >= 1;
}

test "present: an offscreen window has one frame on the GPU, as a display" {
    // Frames that cost the GPU much and the CPU nothing: one quad over the window, 60 times.
    const side = 512;
    const frames = 12;
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    const v = [4]ui.Vertex{
        .{ .pos = .{ 0, 0 }, .col = .{ 1, 1, 1, 9 }, .uv = .{ 0, 0 } },
        .{ .pos = .{ side, 0 }, .col = .{ 1, 1, 1, 9 }, .uv = .{ 1, 0 } },
        .{ .pos = .{ side, side }, .col = .{ 1, 1, 1, 9 }, .uv = .{ 1, 1 } },
        .{ .pos = .{ 0, side }, .col = .{ 1, 1, 1, 9 }, .uv = .{ 0, 1 } },
    };
    const quads: [60][6]u16 = @splat(.{ 0, 1, 2, 0, 2, 3 });
    const start = gpu.monoNs();
    for (0..frames) |_| {
        const r = f.p.record(f.win, side, side, 0) orelse return error.NoFreeRecord;
        try r.draw(.none, .over, &v, @ptrCast(&quads), null);
        f.p.wait(try f.p.hand(r));
    }
    const handed = gpu.monoNs();
    gpu.waitPoll(f.p.dev.device, null);
    const left = gpu.monoNs() - handed;
    // One frame is left, not all of them: without the wait the hands take no time.
    std.testing.expect(left < handed - start) catch |err| {
        std.debug.print("handed in {d} us, then {d} us on the GPU\n", .{ (handed - start) / 1000, left / 1000 });
        return err;
    };
}

test "present: threads that wait for the GPU at the same time do not stop the app" {
    // wgpu-core 30 panics when a wait with a time limit ends, another thread cleans the finished
    // submissions, and the first one then finds an empty queue with its old fence value
    // (gfx-rs/wgpu#9958). With a limit of 1 ns in `waitPoll` this test fails in some seconds.
    const side = 64;
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    const v = [4]ui.Vertex{
        .{ .pos = .{ 0, 0 }, .col = .{ 1, 1, 1, 9 }, .uv = .{ 0, 0 } },
        .{ .pos = .{ side, 0 }, .col = .{ 1, 1, 1, 9 }, .uv = .{ 1, 0 } },
        .{ .pos = .{ side, side }, .col = .{ 1, 1, 1, 9 }, .uv = .{ 1, 1 } },
        .{ .pos = .{ 0, side }, .col = .{ 1, 1, 1, 9 }, .uv = .{ 0, 1 } },
    };
    const quads: [8][6]u16 = @splat(.{ 0, 1, 2, 0, 2, 3 });
    var stop: std.atomic.Value(bool) = .init(false);
    const Waiter = struct {
        fn run(device: gpu.c.WGPUDevice, end: *std.atomic.Value(bool)) void {
            while (!end.load(.acquire)) gpu.waitPoll(device, null);
        }
        fn ask(s: *gpu.Service, device: gpu.c.WGPUDevice, end: *std.atomic.Value(bool)) void {
            gpu.waitMap(s, device, end);
        }
    };
    var threads: [3]std.Thread = undefined;
    for (threads[0..2]) |*t| t.* = try std.Thread.spawn(.{}, Waiter.run, .{ f.p.dev.device, &stop });
    threads[2] = try std.Thread.spawn(.{}, Waiter.ask, .{ f.s, f.p.dev.device, &stop });
    defer {
        stop.store(true, .release);
        for (threads) |t| t.join();
    }
    const start = gpu.monoNs();
    while (gpu.monoNs() - start < 8 * std.time.ns_per_s) {
        const r = f.p.record(f.win, side, side, 0) orelse return error.NoFreeRecord;
        try r.draw(.none, .over, &v, @ptrCast(&quads), null);
        f.p.wait(try f.p.hand(r));
    }
}

test "present: the wait for a read has no limit, and ends when the device is lost" {
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    const device = f.p.dev.device;
    // The limit was 10 s. This only sleeps.
    var late: std.atomic.Value(bool) = .init(false);
    const t = try std.Thread.spawn(.{}, struct {
        fn run(done: *std.atomic.Value(bool)) void {
            sleepMs(10_500);
            done.store(true, .release);
        }
    }.run, .{&late});
    gpu.waitMap(f.s, device, &late);
    const done = late.load(.acquire);
    t.join();
    try std.testing.expect(done);
    const never: std.atomic.Value(bool) = .init(false);
    f.s.testLose();
    gpu.waitMap(f.s, device, &never);
}

test "present: the scope lock: a scoped kind of G waits while P encodes; its error is its own (T-lock-2)" {
    var f = try Fix.init(2) orelse return error.SkipZigTest;
    defer f.deinit();
    const before = f.s.uncapturedErrors();
    // The test takes the scope lock as P does around its encode.
    f.s.dev.lockP(.scope);
    const t = try f.s.submit(121, 1, "this is not WGSL", "main\n64\n0 rw 4\n", 0);
    try until(f.s, deferred1);
    const early = f.s.take(t);
    f.s.dev.unlockP(.scope, f.s);
    if (early) |a| {
        var x = a;
        x.deinit(gpa);
        return error.TestUnexpectedResult;
    }
    var a = f.s.wait(t);
    defer a.deinit(gpa);
    try std.testing.expectEqual(@as(u32, 9), a.status);
    try std.testing.expectEqual(before, f.s.uncapturedErrors());
    // P draws a record after it, with no error.
    var out: [W * H * 4]u8 = undefined;
    const r = try f.record(0);
    try quad(r, .none, .over, 0, 0, W, H, .{ 1, 2, 3, 255 }, null);
    try f.show(r, &out);
    try expectPx(&out, 8, 8, .{ 1, 2, 3, 255 });
}

test "present: the scope lock: a frame list with no error scope runs while P encodes (T-lock-3)" {
    var f = try Fix.initScopes(.{ .slots = 2 }, null, false) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    f.s.dev.lockP(.scope);
    var l = try cv.list(.{ 5, 6, 7, 255 });
    defer l.deinit();
    try f.s.frameList(l.b.items, 1, false);
    const ran = f.s.waitFrameRun(1, 20000);
    f.s.dev.unlockP(.scope, f.s);
    try std.testing.expect(ran);
    try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
}

fn waitingAt(x: struct { *Present, u32 }) bool {
    return x[0].fakeState(x[1]).waiting == 1;
}

fn presentingAt(x: struct { *Present, u32 }) bool {
    return x[0].fakeState(x[1]).presenting == 1;
}

fn configuringAt(x: struct { *Present, u32 }) bool {
    return x[0].fakeState(x[1]).configuring == 1;
}

/// G ran the frame list `frame`, or deferred a round after `before` rounds were deferred: either
/// answers the question of a lock test at once, with no wait for a time.
const RanOrDeferred = struct {
    s: *gpu.Service,
    frame: u64,
    before: u64,

    fn check(x: RanOrDeferred) bool {
        return x.s.waitFrameRun(x.frame, 0) or x.s.pipeStats().g_deferred > x.before;
    }
};

test "present: full overlap: G runs a frame list and a kind while P waits in an acquire (T-lock-1)" {
    // Frame lists with an error scope: a round of G needs both locks, and P holds none of them
    // while it waits for an image (wgpu-core 30).
    var log: gpu.EventLog = .{};
    var f = try Fix.initScopes(.{ .slots = 2 }, &log, true) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    const fw = try f.p.addFake(W, H, &.{});
    const r = f.p.record(fw, W, H, 0) orelse return error.NoFreeRecord;
    try quad(r, .none, .over, 0, 0, W, H, white, null);
    const sq = try f.p.hand(r);
    try until(.{ f.p, fw }, waitingAt);
    const before = f.s.pipeStats().g_deferred;
    // A list that writes no canvas of the record, then a kind: both while P is in the acquire.
    var l = try cv.list(.{ 5, 6, 7, 255 });
    defer l.deinit();
    try f.s.frameList(l.b.items, 1, false);
    try until(RanOrDeferred{ .s = f.s, .frame = 1, .before = before }, RanOrDeferred.check);
    try std.testing.expect(f.s.waitFrameRun(1, 0));
    var a = f.s.call(137, 0, "", "", 0);
    defer a.deinit(gpa);
    try expect200(&a);
    try std.testing.expectEqual(before, f.s.pipeStats().g_deferred);
    const fs = f.p.fakeState(fw);
    try std.testing.expectEqual(@as(u32, 1), fs.waiting);
    try std.testing.expectEqual(@as(u64, 0), fs.presents);
    f.p.fakeRelease(fw, 1);
    f.p.wait(sq);
    try std.testing.expectEqual(@as(u64, 1), f.p.fakeState(fw).presents);
    // The order in the log: G submitted the list before P had its image.
    const sub = log.find(.list_submit, 1) orelse return error.NoEvent;
    const acq = log.find(.acquire, sq) orelse return error.NoEvent;
    const pre = log.find(.present, sq) orelse return error.NoEvent;
    try std.testing.expect(sub < acq and acq < pre);
    try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
}

test "present: full overlap: G submits frame f + 1 while P presents frame f (T-lock-4)" {
    var log: gpu.EventLog = .{};
    var f = try Fix.initScopes(.{ .slots = 2 }, &log, true) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    const fw = try f.p.addFake(W, H, &.{});
    var out: [W * H * 4]u8 = undefined;
    try cv.send(f.p, 1, .{ 200, 0, 0, 255 });
    // Record 1 samples the canvas; P stops in its present, after the submit.
    f.p.fakeHold(fw, .present, true);
    f.p.fakeRelease(fw, 1);
    const r = f.p.record(fw, W, H, 1) orelse return error.NoFreeRecord;
    try quad(r, .{ .canvas = .{ .handle = cv.handle, .filter = .nearest } }, .over, 0, 0, W, H, white, null);
    try r.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, &out);
    const sq = try f.p.hand(r);
    try until(.{ f.p, fw }, presentingAt);
    const before = f.s.pipeStats().g_deferred;
    // The list of frame 2 writes the canvas that record 1 sampled: its gate is open (P submitted),
    // and G runs it while P is in the present.
    try cv.send(f.p, 2, .{ 0, 0, 200, 255 });
    try until(RanOrDeferred{ .s = f.s, .frame = 2, .before = before }, RanOrDeferred.check);
    try std.testing.expect(f.s.waitFrameRun(2, 0));
    try std.testing.expectEqual(before, f.s.pipeStats().g_deferred);
    const fs = f.p.fakeState(fw);
    try std.testing.expectEqual(@as(u32, 1), fs.presenting);
    try std.testing.expectEqual(@as(u64, 0), fs.presents);
    f.p.fakeHold(fw, .present, false);
    f.p.wait(sq);
    try std.testing.expect(r.readsOk());
    // Record 1 shows the canvas of frame 1: its submit went before the list of frame 2.
    try expectPx(&out, 8, 8, .{ 200, 0, 0, 255 });
    const rsub = log.find(.rec_submit, sq) orelse return error.NoEvent;
    const lsub = log.find(.list_submit, 2) orelse return error.NoEvent;
    const pre = log.find(.present, sq) orelse return error.NoEvent;
    try std.testing.expect(rsub < lsub and lsub < pre);
    try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
    try std.testing.expectEqual(@as(i64, 0), f.s.canvasRefs());
}

test "present: a configure keeps the surface lock: no round of G while P configures (T-lock-5)" {
    // Frame lists with no error scope: a round of G needs only the surface lock.
    var f = try Fix.initScopes(.{ .slots = 2 }, null, false) orelse return error.SkipZigTest;
    defer f.deinit();
    const cv = try Canvas.init(f.s);
    const fw = try f.p.addFake(W, H, &.{.outdated});
    f.p.fakeHold(fw, .configure, true);
    f.p.fakeRelease(fw, 2);
    const r = f.p.record(fw, W, H, 0) orelse return error.NoFreeRecord;
    try quad(r, .none, .over, 0, 0, W, H, white, null);
    const sq = try f.p.hand(r);
    try until(.{ f.p, fw }, configuringAt);
    const before = f.s.pipeStats().g_deferred;
    var l = try cv.list(.{ 5, 6, 7, 255 });
    defer l.deinit();
    try f.s.frameList(l.b.items, 1, false);
    try until(RanOrDeferred{ .s = f.s, .frame = 1, .before = before }, RanOrDeferred.check);
    const early = f.s.waitFrameRun(1, 0);
    f.p.fakeHold(fw, .configure, false);
    try std.testing.expect(!early);
    f.p.wait(sq);
    try std.testing.expect(f.s.waitFrameRun(1, 20000));
    const st = f.p.fakeState(fw);
    try std.testing.expectEqual(@as(u64, 1), st.presents);
    try std.testing.expectEqual(@as(u64, 2), st.acquires);
    try std.testing.expect(f.s.pipeStats().g_deferred > before);
    try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
}

test "present: Options.latency is 1 by default, 2 at most" {
    {
        var f = try Fix.init(2) orelse return error.SkipZigTest;
        defer f.deinit();
        try std.testing.expectEqual(@as(u32, 1), f.p.latency());
    }
    var f = try Fix.initWith(.{ .latency = 9 }, null) orelse return error.SkipZigTest;
    defer f.deinit();
    try std.testing.expectEqual(@as(u32, 2), f.p.latency());
}

// ------------------------------------------------------------------ a real swapchain (X11)

/// The Xlib calls of the window test, loaded at run time (no build dependency on libX11).
const X11 = struct {
    open: *const fn (?[*:0]const u8) callconv(.c) ?*anyopaque,
    root: *const fn (*anyopaque) callconv(.c) c_ulong,
    create: *const fn (*anyopaque, c_ulong, c_int, c_int, c_uint, c_uint, c_uint, c_ulong, c_ulong) callconv(.c) c_ulong,
    map: *const fn (*anyopaque, c_ulong) callconv(.c) c_int,
    resize: *const fn (*anyopaque, c_ulong, c_uint, c_uint) callconv(.c) c_int,
    sync: *const fn (*anyopaque, c_int) callconv(.c) c_int,
    destroy: *const fn (*anyopaque, c_ulong) callconv(.c) c_int,
    close: *const fn (*anyopaque) callconv(.c) c_int,

    extern fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
    extern fn dlsym(lib: *anyopaque, name: [*:0]const u8) ?*anyopaque;

    fn load() ?X11 {
        const h = dlopen("libX11.so.6", 2) orelse return null;
        var x: X11 = undefined;
        inline for (.{ .{ "open", "XOpenDisplay" }, .{ "root", "XDefaultRootWindow" }, .{ "create", "XCreateSimpleWindow" }, .{ "map", "XMapWindow" }, .{ "resize", "XResizeWindow" }, .{ "sync", "XSync" }, .{ "destroy", "XDestroyWindow" }, .{ "close", "XCloseDisplay" } }) |f| {
            @field(x, f[0]) = @ptrCast(@alignCast(dlsym(h, f[1]) orelse return null));
        }
        return x;
    }
};

test "present: a window surface on X11 (Xvfb): Fifo, a read of the window, a resize" {
    // Only `zig build -Dgpu gpu-present-x11`, which starts an Xvfb.
    if (std.c.getenv("BOINK_PRESENT_X11") == null) return error.SkipZigTest;
    const x = X11.load() orelse return error.NoLibX11;
    const dpy = x.open(null) orelse return error.NoDisplay;
    defer _ = x.close(dpy);
    const xw = x.create(dpy, x.root(dpy), 0, 0, W, H, 0, 0, 0);
    _ = x.map(dpy, xw);
    _ = x.sync(dpy, 0);
    defer _ = x.destroy(dpy, xw);

    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend() });
    defer s.stop();
    var a = s.call(120, 0, "", "", 0);
    defer a.deinit(gpa);
    try expect200(&a);
    std.debug.print("[present-test] X11 adapter: {s}\n", .{a.text});
    const p = try Present.start(gpa, s, .{});
    defer p.stop();
    const win = p.addWindow(.{ .xlib = .{ .display = dpy, .window = xw } }, W, H) catch |e| {
        std.debug.print("[present-test] no window: {s}\n", .{p.why()});
        return e;
    };
    var out: [W * H * 4]u8 = undefined;
    var last: u64 = 0;
    var read_rec: ?*ui.Record = null;
    for (0..10) |i| {
        const r = p.record(win, W, H, 0) orelse blk: {
            p.wait(last);
            break :blk p.record(win, W, H, 0) orelse return error.NoFreeRecord;
        };
        try quad(r, .none, .over, 0, 0, W, H, .{ @intCast(i * 20), 100, 50, 255 }, null);
        if (i == 9) {
            try r.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, &out);
            read_rec = r;
        }
        last = try p.hand(r);
    }
    p.wait(last);
    try std.testing.expectEqual(@as(u64, 10), p.statsNow().presented);
    try std.testing.expect(read_rec.?.readsOk());
    std.debug.print("[present-test] X11 window pixel: {any}\n", .{px(&out, 8, 8)});
    try expectPx(&out, 8, 8, .{ 180, 100, 50, 255 });

    // The window gets smaller: the next record at the new size configures the surface again.
    _ = x.resize(dpy, xw, 32, 16);
    _ = x.sync(dpy, 0);
    const before = p.statsNow().configured;
    const r = p.record(win, 32, 16, 0) orelse return error.NoFreeRecord;
    try quad(r, .none, .over, 0, 0, 32, 16, white, null);
    p.wait(try p.hand(r));
    const st = p.statsNow();
    try std.testing.expectEqual(before + 1, st.configured);
    try std.testing.expectEqual(@as(u64, 11), st.presented);
    try std.testing.expectEqual(@as(u32, 0), s.uncapturedErrors());
    p.removeWindow(win);
}
