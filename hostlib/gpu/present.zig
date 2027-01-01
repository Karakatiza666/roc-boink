//! The present thread P of the DVUI GPU host: it draws the DVUI frame records (`uiframe.zig`) of
//! the windows through `wgpu-native` on the device of a `gpu.Service`, samples the canvas textures
//! of the app in the same pass, and presents with Fifo. There is no frame buffer read-back: a read
//! is only a `Read` step of a record (screenshots, specs).
//!
//! Threads:
//!
//! | Thread | Does |
//! | --- | --- |
//! | UI | takes a free record of a window (`record`), writes it, hands it (`hand`); hands the frame list of each turn with `frameList`, before the record of that turn |
//! | P | per record, in hand order: waits until G ran the frame list of `Record.frame`, runs the texture ops, acquires, encodes, submits, presents, then gives the record back (`Event.done`) |
//! | G | the `gpu.Service` thread; a frame list waits until P has submitted the records handed before it that sample a surface that the list writes, so the queue keeps "UI pass of frame f" before "app work of frame f + 1" on each canvas |
//!
//! The gate is what makes 2 records per window correct: without it, G writes the canvas of frame
//! f + 1 before P samples it for the record of frame f (spike DVP0: newer content in 47 to 61 of 74
//! checks with 2 records, none with 1). It is per surface (docs/design/perf/frame-pipelining.md 4):
//! a list that writes no canvas of an earlier record runs at once.
//!
//! P holds the scope lock (`gpu.DeviceLock`) around its create and encode calls, and the surface
//! lock too around configure; it pushes no error scope. Acquire and present take no lock
//! (wgpu-core 30): G encodes and submits frame f + 1 while P waits for an image or presents frame
//! f (frame-pipelining.md step 7).
//! Stop P (`stop`) before the service.
const std = @import("std");
const gpu = @import("gpu.zig");
const uiframe = @import("uiframe.zig");
const c = gpu.c;
const lib = gpu.lib;

pub const Event = struct {
    kind: Kind,
    window: u32,
    seq: u64,
    frame: u64,

    pub const Kind = enum {
        /// The record is back: its window has a free record (the slot wake).
        done,
        /// The record is back, but the window gave no texture (the acquire timed out after 1000 ms,
        /// fixed in wgpu-core, or failed): the host treats the window as occluded until an expose
        /// event or a retry, so a window that cannot present does not spin the loop.
        throttled,
        /// The device is lost: nothing more is drawn.
        lost,
    };
};

pub const Options = struct {
    /// Called on P.
    wake: *const fn (ctx: ?*anyopaque, ev: Event) void = noWake,
    ctx: ?*anyopaque = null,
    /// Records per window: 2 (one in P, one written), or 1.
    slots: u8 = 2,
    /// Test hook: P sleeps this long before each record (a slow display).
    test_delay_ms: u32 = 0,
    /// Test hook: the record with this number is reported as `throttled` (0: none).
    test_throttle: u64 = 0,
    /// `desiredMaximumFrameLatency` of a window surface: 1 (the default, a UI first host) or 2
    /// (one more image in flight: more tolerance to a slow frame, about one refresh more input
    /// latency). On DVUI the app sets it (`Dvui.latency`).
    latency: u8 = 1,
};

fn noWake(_: ?*anyopaque, _: Event) void {}

/// What P counts (tests and the HW row).
pub const Stats = struct {
    presented: u64 = 0,
    /// Records whose window part did not draw (hidden, no size, timeout, cannot present).
    skipped: u64 = 0,
    throttled: u64 = 0,
    configured: u64 = 0,
    /// Draws of a texture id or canvas handle that does not exist.
    stale: u64 = 0,
    /// Records whose frame list did not run in 2 s.
    late: u64 = 0,
    /// Configures after an Outdated or Lost acquire.
    reconfigured: u64 = 0,
};

/// One scripted acquire of a fake surface (`Present.addFake`).
pub const FakeAcquire = enum { ok, timeout, outdated, lost };

/// What a fake surface counts (`Present.fakeState`).
pub const FakeState = struct {
    /// P waits at the latch now (in place of a Fifo wait).
    waiting: u32 = 0,
    /// P waits in a present now (`fakeHold(.present)`).
    presenting: u32 = 0,
    /// P waits in a configure now, with both device locks (`fakeHold(.configure)`).
    configuring: u32 = 0,
    acquires: u64 = 0,
    presents: u64 = 0,
};

/// Where P can be held on a fake surface (`Present.fakeHold`).
pub const FakeStop = enum { present, configure };

/// A fake surface: an offscreen texture with a script of acquire results and a latch. Each acquire
/// takes one permit of the latch (`fakeRelease`) with no device lock, as a Fifo acquire blocks on
/// wgpu-core 30. A present and a configure (Outdated, Lost) can be held too (`fakeHold`).
const Fake = struct {
    script: [16]FakeAcquire = undefined,
    n: usize = 0,
    at: usize = 0,
    permits: u32 = 0,
    hold: std.EnumArray(FakeStop, bool) = .initFill(false),
    state: FakeState = .{},
};

const max_slots = 2;

/// The canvas handles that a record samples (its `.draw` steps), at most 8, else `all`.
const Samples = struct {
    h: [gpu.GateSnap.max]u64 = undefined,
    n: u8 = 0,
    all: bool = false,

    fn of(r: *const uiframe.Record) Samples {
        var s: Samples = .{};
        for (r.steps.items) |st| switch (st) {
            .draw => |d| switch (d.source) {
                .canvas => |cv| s.add(cv.handle),
                .none, .texture => {},
            },
            .target, .clear, .read => {},
        };
        return s;
    }

    fn add(s: *Samples, handle: u64) void {
        for (s.h[0..s.n]) |x| if (x == handle) return;
        if (s.n == s.h.len) {
            s.all = true;
            return;
        }
        s.h[s.n] = handle;
        s.n += 1;
    }
};
const timeout_frame_ms = 2000;

const Win = struct {
    id: u32,
    /// Null: an offscreen window (tests and specs).
    surface: c.WGPUSurface = null,
    offscreen: c.WGPUTexture = null,
    /// The last submission that drew `offscreen`. The next frame waits for it.
    drawn: ?c.WGPUSubmissionIndex = null,
    format: c.WGPUTextureFormat = c.WGPUTextureFormat_BGRA8Unorm,
    w: u32 = 0,
    h: u32 = 0,
    configured: bool = false,
    /// The window texture has CopySrc (reads of the window).
    can_copy: bool = false,
    visible: bool = true,
    /// Tests: a fake surface (`addFake`).
    fake: ?Fake = null,
    slots: u8,
    records: [max_slots]uiframe.Record,
    busy: [max_slots]bool = @splat(false),
    /// The canvases that each handed record samples (the gate snapshot of `frameList`).
    samples: [max_slots]Samples = @splat(.{}),
    queued: u32 = 0,
};

/// A DVUI texture or target on P.
const Tex = struct {
    tex: c.WGPUTexture,
    view: c.WGPUTextureView,
    group: c.WGPUBindGroup,
    format: c.WGPUTextureFormat,
    w: u32,
    h: u32,
};

const Ctl = struct {
    op: enum { add, remove },
    native: gpu.Native = .none,
    fake: ?[]const FakeAcquire = null,
    w: u32 = 0,
    h: u32 = 0,
    id: u32 = 0,
    ok: bool = false,
    done: bool = false,
};

const Pipe = struct { format: c.WGPUTextureFormat, blend: uiframe.Blend, p: c.WGPURenderPipeline };

const shader =
    \\@group(0) @binding(0) var<uniform> size: vec4f;
    \\@group(1) @binding(0) var tex: texture_2d<f32>;
    \\@group(1) @binding(1) var smp: sampler;
    \\struct V { @builtin(position) pos: vec4f, @location(0) col: vec4f, @location(1) uv: vec2f };
    \\@vertex fn vs(@location(0) pos: vec2f, @location(1) col: vec4f, @location(2) uv: vec2f) -> V {
    \\  return V(vec4f(pos.x / size.x * 2.0 - 1.0, 1.0 - pos.y / size.y * 2.0, 0.0, 1.0), col, uv);
    \\}
    \\@fragment fn fs(v: V) -> @location(0) vec4f { return textureSample(tex, smp, v.uv) * v.col; }
;

/// The uniform of one target: 256 bytes apart (minUniformBufferOffsetAlignment).
const uniform_stride = 256;

pub const Present = struct {
    gpa: std.mem.Allocator,
    s: *gpu.Service,
    opts: Options,
    dev: gpu.Service.Device,
    thread: ?std.Thread = null,

    // Shared with the UI thread, under `m`.
    m: gpu.Lock = .{},
    cv: gpu.Cond = .{},
    queue: std.ArrayList(*uiframe.Record) = .empty,
    wins: std.ArrayList(*Win) = .empty,
    next_win: u32 = 1,
    handed: u64 = 0,
    finished: u64 = 0,
    /// The record that P draws now (taken from `queue`, not yet back).
    cur: ?*uiframe.Record = null,
    /// Test hook: P stops after it took the canvas references of a record (`testPauseCanvas`).
    canvas_hold: bool = false,
    canvas_waiting: u32 = 0,
    ctl: ?*Ctl = null,
    stopping: bool = false,
    paused: bool = false,
    stats: Stats = .{},
    why_buf: [320]u8 = undefined,
    why_len: usize = 0,

    /// The records that P submitted or skipped (the gate of frame lists, read by G).
    processed: std.atomic.Value(u64) = .init(0),

    // P alone.
    module: c.WGPUShaderModule = null,
    bgl: [2]c.WGPUBindGroupLayout = .{ null, null },
    layout: c.WGPUPipelineLayout = null,
    pipes: std.ArrayList(Pipe) = .empty,
    samplers: [8]c.WGPUSampler = @splat(null),
    white: ?Tex = null,
    textures: std.AutoHashMapUnmanaged(u32, Tex) = .empty,
    vbuf: c.WGPUBuffer = null,
    vcap: u64 = 0,
    ibuf: c.WGPUBuffer = null,
    icap: u64 = 0,
    ubuf: c.WGPUBuffer = null,
    ucap: u64 = 0,
    ugroup: c.WGPUBindGroup = null,

    /// Start P on the device of `s`, which a kind (120) has opened.
    pub fn start(gpa: std.mem.Allocator, s: *gpu.Service, opts: Options) !*Present {
        const dev = s.device() orelse return error.NoDevice;
        const p = try gpa.create(Present);
        p.* = .{ .gpa = gpa, .s = s, .opts = opts, .dev = dev };
        p.opts.slots = @min(@max(opts.slots, 1), max_slots);
        p.opts.latency = @min(@max(opts.latency, 1), 2);
        s.attachPresent(&p.processed);
        // WGSL compiles here: 8 MiB, as G (a secondary thread of Darwin has 512 KiB).
        p.thread = std.Thread.spawn(.{ .stack_size = 8 * 1024 * 1024 }, run, .{p}) catch |e| {
            s.detachPresent();
            gpa.destroy(p);
            return e;
        };
        return p;
    }

    /// Draw the records that are handed, then stop. The windows and textures go.
    pub fn stop(p: *Present) void {
        p.m.lock();
        p.stopping = true;
        p.paused = false;
        p.cv.broadcast();
        p.m.unlock();
        if (p.thread) |t| t.join();
        // G may still hold a gated list: from now on it no longer reads `processed`.
        p.s.detachPresent();
        for (p.wins.items) |w| {
            for (&w.records) |*r| r.deinit();
            p.gpa.destroy(w);
        }
        p.wins.deinit(p.gpa);
        p.queue.deinit(p.gpa);
        p.gpa.destroy(p);
    }

    /// The text of the last `addWindow` that failed.
    pub fn why(p: *Present) []const u8 {
        return p.why_buf[0..p.why_len];
    }

    /// A window with a native surface, configured at `w` x `h` (Fifo, `Options.latency`). Its id;
    /// error.NoSurface with `why` when the adapter cannot present to it.
    pub fn addWindow(p: *Present, native: gpu.Native, w: u32, h: u32) !u32 {
        if (native == .none) return error.NoSurface;
        return p.add(native, w, h);
    }

    /// A window that draws into a texture (BGRA8Unorm): no surface, no acquire, no present.
    pub fn addOffscreen(p: *Present, w: u32, h: u32) !u32 {
        return p.add(.none, w, h);
    }

    /// Tests: a window with a fake surface (12.1): an offscreen texture whose acquires follow
    /// `script` (then `ok`), and wait at a latch for a permit (`fakeRelease`) in place of a Fifo
    /// wait. The same on lavapipe, SwiftShader and hardware.
    pub fn addFake(p: *Present, w: u32, h: u32, script: []const FakeAcquire) !u32 {
        if (script.len > 16) return error.NoSurface;
        var ct: Ctl = .{ .op = .add, .native = .none, .w = w, .h = h, .fake = script };
        p.control(&ct);
        if (!ct.ok) return error.NoSurface;
        return ct.id;
    }

    /// Tests: let `n` more acquires of the fake surface of window `id` through.
    pub fn fakeRelease(p: *Present, id: u32, n: u32) void {
        p.m.lock();
        defer p.m.unlock();
        const w = p.findLocked(id) orelse return;
        if (w.fake) |*f| f.permits += n;
        p.cv.broadcast();
    }

    /// Tests: hold P in the present or in the configure of the fake surface of window `id` (on),
    /// or let it go (off). `FakeState.presenting` and `.configuring` say that P waits there.
    pub fn fakeHold(p: *Present, id: u32, at: FakeStop, on: bool) void {
        p.m.lock();
        defer p.m.unlock();
        const w = p.findLocked(id) orelse return;
        if (w.fake) |*f| f.hold.set(at, on);
        p.cv.broadcast();
    }

    /// The frame latency of the window surfaces (`Options.latency`, 1 or 2).
    pub fn latency(p: *const Present) u32 {
        return p.opts.latency;
    }

    pub fn fakeState(p: *Present, id: u32) FakeState {
        p.m.lock();
        defer p.m.unlock();
        const w = p.findLocked(id) orelse return .{};
        return if (w.fake) |f| f.state else .{};
    }

    fn add(p: *Present, native: gpu.Native, w: u32, h: u32) !u32 {
        var ct: Ctl = .{ .op = .add, .native = native, .w = w, .h = h };
        p.control(&ct);
        if (!ct.ok) return error.NoSurface;
        return ct.id;
    }

    /// The window goes, after its records are done.
    pub fn removeWindow(p: *Present, id: u32) void {
        p.m.lock();
        while (p.findLocked(id)) |w| {
            if (w.queued == 0) break;
            p.cv.wait(&p.m);
        }
        p.m.unlock();
        var ct: Ctl = .{ .op = .remove, .id = id };
        p.control(&ct);
    }

    fn control(p: *Present, ct: *Ctl) void {
        p.m.lock();
        defer p.m.unlock();
        while (p.ctl != null) p.cv.wait(&p.m);
        p.ctl = ct;
        p.cv.broadcast();
        while (!ct.done) p.cv.wait(&p.m);
    }

    /// Hidden, minimized or occluded (SDL window events): P runs the ops of its records and draws
    /// its targets, but does not acquire or present.
    pub fn setVisible(p: *Present, id: u32, on: bool) void {
        p.m.lock();
        defer p.m.unlock();
        if (p.findLocked(id)) |w| w.visible = on;
    }

    /// A free record of window `id`, empty, for the frame `frame` at `w` x `h` pixels; null when
    /// every record of the window is in use (draw at the next `Event.done`).
    pub fn record(p: *Present, id: u32, w: u32, h: u32, frame: u64) ?*uiframe.Record {
        p.m.lock();
        defer p.m.unlock();
        const win = p.findLocked(id) orelse return null;
        for (0..win.slots) |i| if (!win.busy[i]) {
            win.busy[i] = true;
            win.records[i].reset(id, w, h, frame);
            return &win.records[i];
        };
        return null;
    }

    /// Give back a record that is not handed.
    pub fn drop(p: *Present, r: *uiframe.Record) void {
        p.m.lock();
        defer p.m.unlock();
        p.free(r);
    }

    /// Hand a record to P; its number (`wait`). In a frame loop the record of frame f goes before
    /// the frame list of f + 1, so that G writes the canvas of f + 1 after P has drawn f.
    pub fn hand(p: *Present, r: *uiframe.Record) !u64 {
        // The canvases it samples, before the lock (the gate of later frame lists).
        const samples = Samples.of(r);
        p.m.lock();
        defer p.m.unlock();
        try p.queue.append(p.gpa, r);
        p.handed += 1;
        r.seq = p.handed;
        if (p.findLocked(r.window)) |w| {
            w.queued += 1;
            if (slotOf(w, r)) |i| w.samples[i] = samples;
        }
        p.cv.broadcast();
        return r.seq;
    }

    fn slotOf(w: *Win, r: *const uiframe.Record) ?usize {
        for (&w.records, 0..) |*x, i| if (x == r) return i;
        return null;
    }

    /// The frame list of a turn (`gpu.Service.frameList`): G runs it after P has submitted or
    /// skipped the records handed before it that sample a surface that the list writes
    /// (frame-pipelining.md 4). Every list goes here (arrival turns too), so the order stays.
    pub fn frameList(p: *Present, list: []const u8, frame: u64, arrival: bool) !void {
        try p.s.frameListGated(list, frame, arrival, p.gateSnap());
    }

    /// `frameList` with no copy of the list: G reads `list` until it calls `held.release`
    /// (`gpu.Service.frameListHeld`, perf-010 P5).
    pub fn frameListHeld(p: *Present, list: []const u8, frame: u64, arrival: bool, held: gpu.Held) !void {
        try p.s.frameListHeld(list, frame, arrival, p.gateSnap(), held);
    }

    /// The gate snapshot of a frame list queued now.
    fn gateSnap(p: *Present) gpu.GateSnap {
        var snap: gpu.GateSnap = .{};
        p.m.lock();
        defer p.m.unlock();
        snap.all_seq = p.handed;
        const done = p.processed.load(.acquire);
        for (p.queue.items) |r| p.snapRecord(&snap, r, done);
        if (p.cur) |r| p.snapRecord(&snap, r, done);
        return snap;
    }

    /// Under `m`: a handed record that P has not submitted yet joins the snapshot.
    fn snapRecord(p: *Present, snap: *gpu.GateSnap, r: *const uiframe.Record, done: u64) void {
        if (r.seq <= done) return;
        const w = p.findLocked(r.window) orelse return;
        const i = slotOf(w, r) orelse return;
        const sm = &w.samples[i];
        if (sm.all) snap.all = true;
        for (sm.h[0..sm.n]) |h| snap.add(h, r.seq);
    }

    /// The records handed, and those that P is done with (presented or skipped).
    pub fn handedCount(p: *Present) u64 {
        p.m.lock();
        defer p.m.unlock();
        return p.handed;
    }

    pub fn finishedCount(p: *Present) u64 {
        p.m.lock();
        defer p.m.unlock();
        return p.finished;
    }

    /// Wait up to `ms` for a free record of window `id` (the UI's slot pacing).
    pub fn waitFree(p: *Present, id: u32, ms: u32) void {
        p.m.lock();
        defer p.m.unlock();
        const w = p.findLocked(id) orelse return;
        for (0..w.slots) |i| if (!w.busy[i]) return;
        p.cv.timedWait(&p.m, ms);
    }

    /// Block until record `seq` is done (screenshots and tests).
    pub fn wait(p: *Present, seq: u64) void {
        p.m.lock();
        defer p.m.unlock();
        while (p.finished < seq) p.cv.wait(&p.m);
    }

    /// The free records of window `id`.
    pub fn freeSlots(p: *Present, id: u32) u32 {
        p.m.lock();
        defer p.m.unlock();
        const w = p.findLocked(id) orelse return 0;
        var n: u32 = 0;
        for (0..w.slots) |i| n += @intFromBool(!w.busy[i]);
        return n;
    }

    pub fn statsNow(p: *Present) Stats {
        p.m.lock();
        defer p.m.unlock();
        return p.stats;
    }

    /// Test hook: P stops after it took the canvas references of a record, before its acquire
    /// and encode, while on. `canvasWaiting`: P waits there now.
    pub fn testPauseCanvas(p: *Present, on: bool) void {
        p.m.lock();
        defer p.m.unlock();
        p.canvas_hold = on;
        p.cv.broadcast();
    }

    pub fn canvasWaiting(p: *Present) u32 {
        p.m.lock();
        defer p.m.unlock();
        return p.canvas_waiting;
    }

    /// Test hook: P takes no record while on.
    pub fn testKeepRecords(p: *Present, on: bool) void {
        p.m.lock();
        defer p.m.unlock();
        p.paused = on;
        p.cv.broadcast();
    }

    fn findLocked(p: *Present, id: u32) ?*Win {
        for (p.wins.items) |w| if (w.id == id) return w;
        return null;
    }

    fn free(p: *Present, r: *uiframe.Record) void {
        const w = p.findLocked(r.window) orelse return;
        for (&w.records, 0..) |*x, i| if (x == r) {
            w.busy[i] = false;
        };
    }

    // ---------------------------------------------------------------- the device lock

    /// The scope lock around P's create, write and encode calls and its submit (`gpu.DeviceLock`).
    fn hold(p: *Present) void {
        p.s.dev.lockP(.scope);
    }

    fn release(p: *Present) void {
        p.s.dev.unlockP(.scope, p.s);
    }

    /// Both locks around a configure, window add and remove and the teardown: `wgpuSurfaceConfigure`
    /// waits for the device to be idle, and wgpu-native aborts when G submits in that wait
    /// (`surface`); configure creates objects (`scope`). Acquire, present and the map polls of
    /// reads take no lock on wgpu-core 30 (frame-pipelining.md 5.4, step 0 (d)).
    fn surfaceHold(p: *Present) void {
        p.s.dev.lockP(.both);
    }

    fn surfaceRelease(p: *Present) void {
        p.s.dev.unlockP(.both, p.s);
    }

    // ---------------------------------------------------------------- the thread

    fn run(p: *Present) void {
        p.hold();
        p.setup();
        p.release();
        while (true) {
            p.m.lock();
            while (p.ctl == null and (p.paused or p.queue.items.len == 0) and !p.stopping) p.cv.wait(&p.m);
            if (p.ctl) |ct| {
                p.m.unlock();
                p.runControl(ct);
                p.m.lock();
                ct.done = true;
                p.ctl = null;
                p.cv.broadcast();
                p.m.unlock();
                continue;
            }
            if (p.queue.items.len == 0) {
                p.m.unlock();
                break;
            }
            const r = p.queue.orderedRemove(0);
            p.cur = r;
            const w = p.findLocked(r.window);
            const visible = if (w) |x| x.visible else false;
            p.m.unlock();
            p.s.note(.p, .rec_take, r.seq, 0);
            if (p.opts.test_delay_ms > 0) p.napMs(p.opts.test_delay_ms);
            const kind = p.draw(r, w, visible);
            // The record is the UI's again once free.
            const ev: Event = .{ .kind = kind, .window = r.window, .seq = r.seq, .frame = r.frame };
            p.m.lock();
            if (w) |x| x.queued -= 1;
            p.cur = null;
            p.free(r);
            p.finished = ev.seq;
            p.cv.broadcast();
            p.m.unlock();
            p.opts.wake(p.opts.ctx, ev);
        }
        p.surfaceHold();
        p.teardown();
        p.surfaceRelease();
    }

    fn napMs(p: *Present, ms: u32) void {
        var m: gpu.Lock = .{};
        var cv: gpu.Cond = .{};
        _ = p;
        m.lock();
        defer m.unlock();
        cv.timedWait(&m, ms);
    }

    fn count(p: *Present, comptime field: []const u8) void {
        p.m.lock();
        @field(p.stats, field) += 1;
        p.m.unlock();
    }

    fn runControl(p: *Present, ct: *Ctl) void {
        switch (ct.op) {
            .add => {
                const w = p.gpa.create(Win) catch return;
                w.* = .{ .id = 0, .slots = p.opts.slots, .records = .{ uiframe.Record.init(p.gpa), uiframe.Record.init(p.gpa) } };
                if (ct.fake) |sc| {
                    var f: Fake = .{ .n = sc.len };
                    @memcpy(f.script[0..sc.len], sc);
                    w.fake = f;
                }
                p.surfaceHold();
                const ok = p.openWindow(w, ct.native, @max(ct.w, 1), @max(ct.h, 1));
                p.surfaceRelease();
                p.m.lock();
                const added = ok and if (p.wins.append(p.gpa, w)) true else |_| false;
                if (added) {
                    w.id = p.next_win;
                    p.next_win += 1;
                    ct.id = w.id;
                    ct.ok = true;
                }
                p.m.unlock();
                if (added) return;
                if (ok) {
                    p.surfaceHold();
                    p.closeWindow(w);
                    p.surfaceRelease();
                }
                p.gpa.destroy(w);
            },
            .remove => {
                p.m.lock();
                var found: ?*Win = null;
                for (p.wins.items, 0..) |w, i| if (w.id == ct.id) {
                    found = p.wins.orderedRemove(i);
                    break;
                };
                p.m.unlock();
                const w = found orelse return;
                p.surfaceHold();
                p.closeWindow(w);
                p.surfaceRelease();
                for (&w.records) |*r| r.deinit();
                p.gpa.destroy(w);
                ct.ok = true;
            },
        }
    }

    fn setWhy(p: *Present, comptime fmt: []const u8, args: anytype) void {
        p.why_len = if (std.fmt.bufPrint(&p.why_buf, fmt, args)) |t| t.len else |_| 0;
    }

    fn openWindow(p: *Present, w: *Win, native: gpu.Native, width: u32, height: u32) bool {
        if (native == .none) return p.sizeOffscreen(w, width, height);
        w.surface = p.s.nativeSurface(native) catch |e| {
            p.setWhy("no surface on the window ({s})", .{gpu.Service.surfaceWhy(e)});
            return false;
        };
        if (!p.configure(w, width, height)) {
            p.setWhy("the GPU adapter cannot present to the window", .{});
            lib.wgpuSurfaceRelease(w.surface);
            w.surface = null;
            return false;
        }
        return true;
    }

    fn closeWindow(_: *Present, w: *Win) void {
        if (w.surface != null) {
            if (w.configured) lib.wgpuSurfaceUnconfigure(w.surface);
            lib.wgpuSurfaceRelease(w.surface);
            w.surface = null;
        }
        if (w.offscreen != null) {
            lib.wgpuTextureDestroy(w.offscreen);
            lib.wgpuTextureRelease(w.offscreen);
            w.offscreen = null;
        }
    }

    fn sizeOffscreen(p: *Present, w: *Win, width: u32, height: u32) bool {
        if (w.offscreen != null) {
            lib.wgpuTextureDestroy(w.offscreen);
            lib.wgpuTextureRelease(w.offscreen);
        }
        w.format = c.WGPUTextureFormat_BGRA8Unorm;
        w.offscreen = p.newTexture(width, height, w.format, c.WGPUTextureUsage_RenderAttachment | c.WGPUTextureUsage_CopySrc | c.WGPUTextureUsage_TextureBinding);
        w.w = width;
        w.h = height;
        w.can_copy = true;
        w.configured = w.offscreen != null;
        p.count("configured");
        return w.configured;
    }

    /// Fifo, frame latency `Options.latency`, a plain 8-bit format; CopySrc when the surface has it
    /// (reads). The caller holds both locks.
    fn configure(p: *Present, w: *Win, width: u32, height: u32) bool {
        w.configured = false;
        var caps = std.mem.zeroes(c.WGPUSurfaceCapabilities);
        if (lib.wgpuSurfaceGetCapabilities(w.surface, p.dev.adapter, &caps) != c.WGPUStatus_Success) return false;
        defer lib.wgpuSurfaceCapabilitiesFreeMembers(caps);
        if (caps.formatCount == 0) return false;
        w.format = caps.formats[0];
        for (caps.formats[0..caps.formatCount]) |f| if (f == c.WGPUTextureFormat_BGRA8Unorm or f == c.WGPUTextureFormat_RGBA8Unorm) {
            w.format = f;
            break;
        };
        var extras = std.mem.zeroes(c.WGPUSurfaceConfigurationExtras);
        extras.chain.sType = c.WGPUSType_SurfaceConfigurationExtras;
        extras.desiredMaximumFrameLatency = p.opts.latency;
        var cfg = std.mem.zeroes(c.WGPUSurfaceConfiguration);
        cfg.nextInChain = @ptrCast(&extras);
        cfg.device = p.dev.device;
        cfg.format = w.format;
        w.can_copy = caps.usages & c.WGPUTextureUsage_CopySrc != 0;
        cfg.usage = c.WGPUTextureUsage_RenderAttachment | (caps.usages & c.WGPUTextureUsage_CopySrc);
        cfg.width = width;
        cfg.height = height;
        cfg.alphaMode = c.WGPUCompositeAlphaMode_Auto;
        cfg.presentMode = c.WGPUPresentMode_Fifo;
        lib.wgpuSurfaceConfigure(w.surface, &cfg);
        w.configured = true;
        w.w = width;
        w.h = height;
        p.count("configured");
        return true;
    }

    // ---------------------------------------------------------------- setup

    fn newTexture(p: *Present, w: u32, h: u32, format: c.WGPUTextureFormat, usage: c.WGPUTextureUsage) c.WGPUTexture {
        var d = std.mem.zeroes(c.WGPUTextureDescriptor);
        d.usage = usage;
        d.dimension = c.WGPUTextureDimension_2D;
        d.size = .{ .width = @max(w, 1), .height = @max(h, 1), .depthOrArrayLayers = 1 };
        d.format = format;
        d.mipLevelCount = 1;
        d.sampleCount = 1;
        return lib.wgpuDeviceCreateTexture(p.dev.device, &d);
    }

    fn newBuffer(p: *Present, size: u64, usage: c.WGPUBufferUsage) c.WGPUBuffer {
        var d = std.mem.zeroes(c.WGPUBufferDescriptor);
        d.usage = usage;
        d.size = size;
        return lib.wgpuDeviceCreateBuffer(p.dev.device, &d);
    }

    fn setup(p: *Present) void {
        var wgsl = std.mem.zeroes(c.WGPUShaderSourceWGSL);
        wgsl.chain.sType = c.WGPUSType_ShaderSourceWGSL;
        wgsl.code = view(shader);
        var md = std.mem.zeroes(c.WGPUShaderModuleDescriptor);
        md.nextInChain = @ptrCast(&wgsl);
        p.module = lib.wgpuDeviceCreateShaderModule(p.dev.device, &md);

        var e0 = std.mem.zeroes(c.WGPUBindGroupLayoutEntry);
        e0.binding = 0;
        e0.visibility = c.WGPUShaderStage_Vertex;
        e0.buffer.type = c.WGPUBufferBindingType_Uniform;
        e0.buffer.hasDynamicOffset = 1;
        e0.buffer.minBindingSize = 16;
        var d0 = std.mem.zeroes(c.WGPUBindGroupLayoutDescriptor);
        d0.entryCount = 1;
        d0.entries = &e0;
        p.bgl[0] = lib.wgpuDeviceCreateBindGroupLayout(p.dev.device, &d0);
        var e1: [2]c.WGPUBindGroupLayoutEntry = .{ std.mem.zeroes(c.WGPUBindGroupLayoutEntry), std.mem.zeroes(c.WGPUBindGroupLayoutEntry) };
        e1[0].binding = 0;
        e1[0].visibility = c.WGPUShaderStage_Fragment;
        e1[0].texture.sampleType = c.WGPUTextureSampleType_Float;
        e1[0].texture.viewDimension = c.WGPUTextureViewDimension_2D;
        e1[1].binding = 1;
        e1[1].visibility = c.WGPUShaderStage_Fragment;
        e1[1].sampler.type = c.WGPUSamplerBindingType_Filtering;
        var d1 = std.mem.zeroes(c.WGPUBindGroupLayoutDescriptor);
        d1.entryCount = 2;
        d1.entries = &e1;
        p.bgl[1] = lib.wgpuDeviceCreateBindGroupLayout(p.dev.device, &d1);
        var pl = std.mem.zeroes(c.WGPUPipelineLayoutDescriptor);
        pl.bindGroupLayoutCount = 2;
        pl.bindGroupLayouts = &p.bgl;
        p.layout = lib.wgpuDeviceCreatePipelineLayout(p.dev.device, &pl);

        const t = p.newTexture(1, 1, c.WGPUTextureFormat_RGBA8Unorm, c.WGPUTextureUsage_TextureBinding | c.WGPUTextureUsage_CopyDst);
        if (t != null) {
            p.writeTexture(t, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, &.{ 255, 255, 255, 255 });
            const v = lib.wgpuTextureCreateView(t, null);
            p.white = .{ .tex = t, .view = v, .group = p.textureGroup(v, .linear, .clamp, .clamp), .format = c.WGPUTextureFormat_RGBA8Unorm, .w = 1, .h = 1 };
        }
    }

    fn teardown(p: *Present) void {
        for (p.wins.items) |w| p.closeWindow(w);
        var it = p.textures.valueIterator();
        while (it.next()) |t| releaseTex(t.*);
        p.textures.deinit(p.gpa);
        if (p.white) |t| releaseTex(t);
        for (p.pipes.items) |x| lib.wgpuRenderPipelineRelease(x.p);
        p.pipes.deinit(p.gpa);
        for (p.samplers) |s| if (s != null) lib.wgpuSamplerRelease(s);
        if (p.ugroup != null) lib.wgpuBindGroupRelease(p.ugroup);
        for ([_]c.WGPUBuffer{ p.vbuf, p.ibuf, p.ubuf }) |b| if (b != null) {
            lib.wgpuBufferDestroy(b);
            lib.wgpuBufferRelease(b);
        };
        if (p.layout != null) lib.wgpuPipelineLayoutRelease(p.layout);
        for (p.bgl) |b| if (b != null) lib.wgpuBindGroupLayoutRelease(b);
        if (p.module != null) lib.wgpuShaderModuleRelease(p.module);
    }

    fn releaseTex(t: Tex) void {
        if (t.group != null) lib.wgpuBindGroupRelease(t.group);
        if (t.view != null) lib.wgpuTextureViewRelease(t.view);
        lib.wgpuTextureDestroy(t.tex);
        lib.wgpuTextureRelease(t.tex);
    }

    fn sampler(p: *Present, filter: uiframe.Filter, wu: uiframe.Wrap, wv: uiframe.Wrap) c.WGPUSampler {
        const i = @as(usize, @backingInt(filter)) * 4 + @as(usize, @backingInt(wu)) * 2 + @backingInt(wv);
        if (p.samplers[i] == null) {
            var d = std.mem.zeroes(c.WGPUSamplerDescriptor);
            d.addressModeU = if (wu == .repeat) c.WGPUAddressMode_Repeat else c.WGPUAddressMode_ClampToEdge;
            d.addressModeV = if (wv == .repeat) c.WGPUAddressMode_Repeat else c.WGPUAddressMode_ClampToEdge;
            d.addressModeW = c.WGPUAddressMode_ClampToEdge;
            const f: c.WGPUFilterMode = if (filter == .nearest) c.WGPUFilterMode_Nearest else c.WGPUFilterMode_Linear;
            d.magFilter = f;
            d.minFilter = f;
            d.mipmapFilter = c.WGPUMipmapFilterMode_Nearest;
            d.lodMaxClamp = 32;
            d.maxAnisotropy = 1;
            p.samplers[i] = lib.wgpuDeviceCreateSampler(p.dev.device, &d);
        }
        return p.samplers[i];
    }

    fn textureGroup(p: *Present, v: c.WGPUTextureView, filter: uiframe.Filter, wu: uiframe.Wrap, wv: uiframe.Wrap) c.WGPUBindGroup {
        var e: [2]c.WGPUBindGroupEntry = .{ std.mem.zeroes(c.WGPUBindGroupEntry), std.mem.zeroes(c.WGPUBindGroupEntry) };
        e[0].binding = 0;
        e[0].textureView = v;
        e[1].binding = 1;
        e[1].sampler = p.sampler(filter, wu, wv);
        var d = std.mem.zeroes(c.WGPUBindGroupDescriptor);
        d.layout = p.bgl[1];
        d.entryCount = 2;
        d.entries = &e;
        return lib.wgpuDeviceCreateBindGroup(p.dev.device, &d);
    }

    fn pipe(p: *Present, format: c.WGPUTextureFormat, blend: uiframe.Blend) c.WGPURenderPipeline {
        for (p.pipes.items) |x| if (x.format == format and x.blend == blend) return x.p;
        const attrs = [3]c.WGPUVertexAttribute{
            .{ .nextInChain = null, .format = c.WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 },
            .{ .nextInChain = null, .format = c.WGPUVertexFormat_Unorm8x4, .offset = 8, .shaderLocation = 1 },
            .{ .nextInChain = null, .format = c.WGPUVertexFormat_Float32x2, .offset = 12, .shaderLocation = 2 },
        };
        var vb = std.mem.zeroes(c.WGPUVertexBufferLayout);
        vb.stepMode = c.WGPUVertexStepMode_Vertex;
        vb.arrayStride = @sizeOf(uiframe.Vertex);
        vb.attributeCount = attrs.len;
        vb.attributes = &attrs;
        // Premultiplied: over is ONE, ONE_MINUS_SRC_ALPHA; add is ONE, ONE; copy has no blend.
        const one = c.WGPUBlendFactor_One;
        const comp: c.WGPUBlendComponent = .{ .operation = c.WGPUBlendOperation_Add, .srcFactor = one, .dstFactor = if (blend == .add) one else c.WGPUBlendFactor_OneMinusSrcAlpha };
        const bs: c.WGPUBlendState = .{ .color = comp, .alpha = comp };
        var target = std.mem.zeroes(c.WGPUColorTargetState);
        target.format = format;
        target.blend = if (blend == .copy) null else &bs;
        target.writeMask = c.WGPUColorWriteMask_All;
        var frag = std.mem.zeroes(c.WGPUFragmentState);
        frag.module = p.module;
        frag.entryPoint = view("fs");
        frag.targetCount = 1;
        frag.targets = &target;
        var d = std.mem.zeroes(c.WGPURenderPipelineDescriptor);
        d.layout = p.layout;
        d.vertex.module = p.module;
        d.vertex.entryPoint = view("vs");
        d.vertex.bufferCount = 1;
        d.vertex.buffers = &vb;
        d.primitive.topology = c.WGPUPrimitiveTopology_TriangleList;
        d.multisample.count = 1;
        d.multisample.mask = 0xFFFFFFFF;
        d.fragment = &frag;
        const rp = lib.wgpuDeviceCreateRenderPipeline(p.dev.device, &d);
        if (rp != null) p.pipes.append(p.gpa, .{ .format = format, .blend = blend, .p = rp }) catch {};
        return rp;
    }

    fn writeTexture(p: *Present, t: c.WGPUTexture, rect: uiframe.Rect, bytes: []const u8) void {
        var dst = std.mem.zeroes(c.WGPUTexelCopyTextureInfo);
        dst.texture = t;
        dst.origin = .{ .x = rect.x, .y = rect.y, .z = 0 };
        dst.aspect = c.WGPUTextureAspect_All;
        var lay = std.mem.zeroes(c.WGPUTexelCopyBufferLayout);
        lay.bytesPerRow = rect.w * 4;
        lay.rowsPerImage = rect.h;
        const size: c.WGPUExtent3D = .{ .width = rect.w, .height = rect.h, .depthOrArrayLayers = 1 };
        lib.wgpuQueueWriteTexture(p.dev.queue, &dst, bytes.ptr, bytes.len, &lay, &size);
    }

    /// A buffer of at least `size` bytes (grown by powers of two).
    fn ensure(p: *Present, buf: *c.WGPUBuffer, cap: *u64, size: u64, usage: c.WGPUBufferUsage) bool {
        if (cap.* >= size and buf.* != null) return true;
        if (buf.* != null) {
            lib.wgpuBufferDestroy(buf.*);
            lib.wgpuBufferRelease(buf.*);
        }
        cap.* = std.math.ceilPowerOfTwo(u64, @max(size, 4096)) catch return false;
        buf.* = p.newBuffer(cap.*, usage | c.WGPUBufferUsage_CopyDst);
        if (buf.* == null) cap.* = 0;
        return buf.* != null;
    }

    // ---------------------------------------------------------------- one record

    /// The textures of a record's targets, the window first.
    const Targets = struct {
        ids: [32]u32 = undefined,
        n: usize = 0,

        fn slot(t: *Targets, id: u32) ?usize {
            for (t.ids[0..t.n], 0..) |x, i| if (x == id) return i;
            if (t.n == t.ids.len) return null;
            t.ids[t.n] = id;
            t.n += 1;
            return t.n - 1;
        }
    };

    /// The canvas textures of one record, each with a reference from the canvas table of G
    /// (`gpu.Service.canvasTake`), taken before the acquire and given back after the submit.
    const Canvases = struct {
        handles: [8]u64 = undefined,
        texs: [8]c.WGPUTexture = undefined,
        n: usize = 0,

        fn get(cs: *const Canvases, handle: u64) c.WGPUTexture {
            for (cs.handles[0..cs.n], cs.texs[0..cs.n]) |h, x| if (h == handle) return x;
            return null;
        }
    };

    fn takeCanvases(p: *Present, r: *const uiframe.Record) Canvases {
        var cs: Canvases = .{};
        const sm = Samples.of(r);
        for (sm.h[0..sm.n]) |h| {
            const x = p.s.canvasTake(h);
            if (x == null) continue;
            cs.handles[cs.n] = h;
            cs.texs[cs.n] = x;
            cs.n += 1;
        }
        return cs;
    }

    fn giveCanvases(p: *Present, cs: *Canvases) void {
        for (cs.texs[0..cs.n]) |x| p.s.canvasGive(x);
        cs.n = 0;
    }

    /// A read waiting for its map.
    const Pending = struct { buf: c.WGPUBuffer, step: usize, row: u32, bgra: bool, done: std.atomic.Value(bool) = .init(false), ok: std.atomic.Value(bool) = .init(false) };

    /// The gate: a frame list handed after record `seq` may run now.
    fn opened(p: *Present, seq: u64) void {
        p.processed.store(seq, .release);
        p.s.kick();
    }

    fn draw(p: *Present, r: *uiframe.Record, win: ?*Win, visible: bool) Event.Kind {
        var gate_open = false;
        defer if (!gate_open) p.opened(r.seq);
        const w = win orelse return .done;
        if (p.s.isLost()) return .lost;
        if (r.frame > 0 and !p.s.waitFrameRun(r.frame, timeout_frame_ms)) {
            if (p.s.isLost()) return .lost;
            p.count("late");
        }

        // 1. The ops (creates and uploads) and the buffers of the draws.
        p.hold();
        p.runOps(r);
        var targets: Targets = .{};
        _ = targets.slot(0);
        for (r.steps.items) |s| switch (s) {
            .target => |id| _ = targets.slot(id),
            else => {},
        };
        const buffers_ok = p.writeBuffers(r, &targets);
        p.release();

        // The canvases, with references: a canvas that G replaces from now on is drawn as it was.
        var canvases = p.takeCanvases(r);
        defer p.giveCanvases(&canvases);
        p.m.lock();
        if (p.canvas_hold) {
            p.canvas_waiting += 1;
            p.cv.broadcast();
            while (p.canvas_hold and !p.stopping) p.cv.wait(&p.m);
            p.canvas_waiting -= 1;
        }
        p.m.unlock();

        // 2. The window texture.
        var kind: Event.Kind = .done;
        var st = std.mem.zeroes(c.WGPUSurfaceTexture);
        var frame_tex: c.WGPUTexture = null;
        const draws_window = r.window_part and visible and r.w > 0 and r.h > 0 and buffers_ok;
        if (draws_window) {
            // No device lock: G runs its rounds while P waits for an image (a configure inside
            // takes both locks).
            frame_tex = if (w.fake != null) p.fakeAcquire(w, r, &kind) else if (w.surface == null) p.offscreenTexture(w, r) else p.acquire(w, r, &st, &kind);
            if (frame_tex != null) p.s.note(.p, .acquire, r.seq, 0);
        }
        if (frame_tex == null and draws_window) kind = .throttled;
        if (r.seq == p.opts.test_throttle) kind = .throttled;
        if (frame_tex == null and r.window_part) p.count("skipped");

        // 3. Encode and submit: the window passes only with a window texture, the targets always.
        p.hold();
        var pending: [8]Pending = undefined;
        var n_pending: usize = 0;
        if (buffers_ok) p.encode(r, w, frame_tex, &targets, &canvases, &pending, &n_pending);
        p.release();
        p.s.note(.p, .rec_submit, r.seq, 0);
        p.opened(r.seq);
        gate_open = true;

        // 4. Present, with no device lock: G encodes and submits the next frame meanwhile.
        if (frame_tex != null and (st.texture != null or w.fake != null)) {
            if (w.fake != null) p.fakePresent(w) else _ = lib.wgpuSurfacePresent(w.surface);
            p.s.note(.p, .present, r.seq, 0);
        }
        if (st.texture != null) lib.wgpuTextureRelease(st.texture);
        if (frame_tex != null) p.count("presented");
        // 5. The destroys and the reads: the map polls wait with no lock, in slices.
        p.hold();
        p.runDestroys(r);
        if (n_pending > 0) p.mapReads(r, pending[0..n_pending]);
        p.release();
        if (n_pending > 0) {
            waitReads(p.dev.device, pending[0..n_pending]);
            p.hold();
            p.finishReads(r, pending[0..n_pending]);
            p.release();
        }
        return kind;
    }

    /// The texture of an offscreen window, made again at the record's size. It is free when the
    /// GPU has drawn the frame before: without this wait a frame loop fills the queue faster than
    /// a slow GPU empties it, and a read then waits behind all those frames.
    fn offscreenTexture(p: *Present, w: *Win, r: *const uiframe.Record) c.WGPUTexture {
        if (w.drawn) |idx| gpu.waitPoll(p.dev.device, &idx);
        w.drawn = null;
        if (w.w != r.w or w.h != r.h) {
            p.hold();
            _ = p.sizeOffscreen(w, r.w, r.h);
            p.release();
        }
        return w.offscreen;
    }

    /// A configure with both locks (it waits for the device to be idle).
    fn configureLocked(p: *Present, w: *Win, width: u32, height: u32) bool {
        p.surfaceHold();
        defer p.surfaceRelease();
        return p.configure(w, width, height);
    }

    /// The present of a fake surface: a count, after the hold of a test (`fakeHold(.present)`).
    fn fakePresent(p: *Present, w: *Win) void {
        p.m.lock();
        defer p.m.unlock();
        p.fakeWait(w, .present);
        w.fake.?.state.presents += 1;
    }

    /// Under `m`: wait while a test holds P at `at` of the fake surface of `w`.
    fn fakeWait(p: *Present, w: *Win, at: FakeStop) void {
        const f = &w.fake.?;
        if (!f.hold.get(at)) return;
        const n = switch (at) {
            .present => &f.state.presenting,
            .configure => &f.state.configuring,
        };
        n.* += 1;
        p.cv.broadcast();
        while (f.hold.get(at) and !p.stopping) p.cv.wait(&p.m);
        n.* -= 1;
    }

    /// The window's texture, after a reconfigure when the size changed. SuccessSuboptimal is
    /// presented as it is; Outdated and Lost configure again once; Timeout skips the record.
    fn acquire(p: *Present, w: *Win, r: *const uiframe.Record, st: *c.WGPUSurfaceTexture, kind: *Event.Kind) c.WGPUTexture {
        if (!w.configured or w.w != r.w or w.h != r.h) {
            if (!p.configureLocked(w, r.w, r.h)) return null;
        }
        var tries: u32 = 0;
        while (tries < 2) : (tries += 1) {
            st.* = std.mem.zeroes(c.WGPUSurfaceTexture);
            lib.wgpuSurfaceGetCurrentTexture(w.surface, st);
            switch (st.status) {
                c.WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal, c.WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal => return st.texture,
                c.WGPUSurfaceGetCurrentTextureStatus_Outdated, c.WGPUSurfaceGetCurrentTextureStatus_Lost => {
                    if (st.texture != null) lib.wgpuTextureRelease(st.texture);
                    st.texture = null;
                    p.count("reconfigured");
                    if (!p.configureLocked(w, r.w, r.h)) return null;
                },
                c.WGPUSurfaceGetCurrentTextureStatus_Timeout => {
                    if (st.texture != null) lib.wgpuTextureRelease(st.texture);
                    st.texture = null;
                    kind.* = .throttled;
                    p.count("throttled");
                    return null;
                },
                else => {
                    if (st.texture != null) lib.wgpuTextureRelease(st.texture);
                    st.texture = null;
                    return null;
                },
            }
        }
        return null;
    }

    /// The acquire of a fake surface: a permit of the latch, then the next result of the script.
    /// Outdated and Lost configure again once, as `acquire`, with both locks.
    fn fakeAcquire(p: *Present, w: *Win, r: *const uiframe.Record, kind: *Event.Kind) c.WGPUTexture {
        if (w.w != r.w or w.h != r.h) _ = p.fakeConfigure(w, r);
        var tries: u32 = 0;
        while (tries < 2) : (tries += 1) {
            p.m.lock();
            const f = &w.fake.?;
            f.state.waiting += 1;
            p.cv.broadcast();
            while (f.permits == 0 and !p.stopping) p.cv.wait(&p.m);
            f.state.waiting -= 1;
            if (f.permits > 0) f.permits -= 1;
            const step: FakeAcquire = if (f.at < f.n) f.script[f.at] else .ok;
            f.at += 1;
            f.state.acquires += 1;
            p.m.unlock();
            switch (step) {
                .ok => return w.offscreen,
                .timeout => {
                    kind.* = .throttled;
                    p.count("throttled");
                    return null;
                },
                .outdated, .lost => {
                    p.count("reconfigured");
                    if (!p.fakeConfigure(w, r)) return null;
                },
            }
        }
        return null;
    }

    /// The configure of a fake surface: both locks, as `configureLocked`.
    fn fakeConfigure(p: *Present, w: *Win, r: *const uiframe.Record) bool {
        p.surfaceHold();
        defer p.surfaceRelease();
        p.m.lock();
        p.fakeWait(w, .configure);
        p.m.unlock();
        return p.sizeOffscreen(w, r.w, r.h);
    }

    fn runOps(p: *Present, r: *const uiframe.Record) void {
        for (r.ops.items) |op| switch (op) {
            .create => |x| {
                if (p.textures.fetchRemove(x.id)) |old| releaseTex(old.value);
                const format: c.WGPUTextureFormat = if (x.order == .bgra) c.WGPUTextureFormat_BGRA8Unorm else c.WGPUTextureFormat_RGBA8Unorm;
                var usage: c.WGPUTextureUsage = c.WGPUTextureUsage_TextureBinding | c.WGPUTextureUsage_CopyDst;
                if (x.target) usage |= c.WGPUTextureUsage_RenderAttachment | c.WGPUTextureUsage_CopySrc;
                const t = p.newTexture(x.w, x.h, format, usage);
                if (t == null) continue;
                // A new texture is zero: a target starts transparent.
                if (!x.target and x.pixels.len > 0) p.writeTexture(t, .{ .x = 0, .y = 0, .w = x.w, .h = x.h }, r.bytes.items[x.pixels.at..][0..x.pixels.len]);
                const v = lib.wgpuTextureCreateView(t, null);
                p.textures.put(p.gpa, x.id, .{ .tex = t, .view = v, .group = p.textureGroup(v, x.filter, x.wrap_u, x.wrap_v), .format = format, .w = x.w, .h = x.h }) catch releaseTex(.{ .tex = t, .view = v, .group = null, .format = format, .w = x.w, .h = x.h });
            },
            .update => |x| {
                const t = p.textures.get(x.id) orelse continue;
                if (x.rect.x + x.rect.w > t.w or x.rect.y + x.rect.h > t.h or x.rect.w == 0 or x.rect.h == 0) continue;
                p.writeTexture(t.tex, x.rect, r.bytes.items[x.pixels.at..][0..x.pixels.len]);
            },
            .destroy => {},
        };
    }

    /// After the draws of the record: a texture that the record destroys is drawn by it first.
    fn runDestroys(p: *Present, r: *const uiframe.Record) void {
        for (r.ops.items) |op| switch (op) {
            .destroy => |id| if (p.textures.fetchRemove(id)) |old| releaseTex(old.value),
            else => {},
        };
    }

    /// The size of a target (the window: the record's size).
    fn targetSize(p: *Present, r: *const uiframe.Record, id: u32) ?[2]u32 {
        if (id == 0) return .{ r.w, r.h };
        const t = p.textures.get(id) orelse return null;
        return .{ t.w, t.h };
    }

    fn writeBuffers(p: *Present, r: *const uiframe.Record, targets: *Targets) bool {
        const vbytes = std.mem.sliceAsBytes(r.vertices.items);
        const ibytes = std.mem.sliceAsBytes(r.indices.items);
        if (vbytes.len > 0) {
            if (!p.ensure(&p.vbuf, &p.vcap, vbytes.len, c.WGPUBufferUsage_Vertex)) return false;
            lib.wgpuQueueWriteBuffer(p.dev.queue, p.vbuf, 0, vbytes.ptr, vbytes.len);
        }
        if (ibytes.len > 0) {
            if (!p.ensure(&p.ibuf, &p.icap, ibytes.len, c.WGPUBufferUsage_Index)) return false;
            lib.wgpuQueueWriteBuffer(p.dev.queue, p.ibuf, 0, ibytes.ptr, ibytes.len);
        }
        const old = p.ubuf;
        if (!p.ensure(&p.ubuf, &p.ucap, targets.ids.len * uniform_stride, c.WGPUBufferUsage_Uniform)) return false;
        if (p.ubuf != old or p.ugroup == null) {
            if (p.ugroup != null) lib.wgpuBindGroupRelease(p.ugroup);
            var e = std.mem.zeroes(c.WGPUBindGroupEntry);
            e.binding = 0;
            e.buffer = p.ubuf;
            e.size = 16;
            var d = std.mem.zeroes(c.WGPUBindGroupDescriptor);
            d.layout = p.bgl[0];
            d.entryCount = 1;
            d.entries = &e;
            p.ugroup = lib.wgpuDeviceCreateBindGroup(p.dev.device, &d);
        }
        var u: [32 * uniform_stride / 4]f32 = @splat(0);
        for (targets.ids[0..targets.n], 0..) |id, i| {
            const size = p.targetSize(r, id) orelse .{ 1, 1 };
            u[i * uniform_stride / 4] = @floatFromInt(@max(size[0], 1));
            u[i * uniform_stride / 4 + 1] = @floatFromInt(@max(size[1], 1));
        }
        lib.wgpuQueueWriteBuffer(p.dev.queue, p.ubuf, 0, &u, targets.n * uniform_stride);
        return true;
    }

    /// The encoder state of one record.
    const Enc = struct {
        enc: c.WGPUCommandEncoder,
        pass: c.WGPURenderPassEncoder = null,
        /// The target of the open pass and the next draws.
        target: u32 = 0,
        format: c.WGPUTextureFormat = 0,
        tw: u32 = 0,
        th: u32 = 0,
        pipe: c.WGPURenderPipeline = null,
        group: c.WGPUBindGroup = null,
        /// The window was drawn (its first pass clears).
        window_started: bool = false,
        frame_tex: c.WGPUTexture = null,
        frame_view: c.WGPUTextureView = null,
        frame_format: c.WGPUTextureFormat = 0,
        /// The bind groups of canvases, released after the submit.
        canvases: [8]struct { handle: u64, filter: uiframe.Filter, view: c.WGPUTextureView, group: c.WGPUBindGroup } = undefined,
        n_canvas: usize = 0,
        /// The canvas textures of the record (references taken before the acquire).
        refs: *const Canvases,
    };

    fn endPass(e: *Enc) void {
        if (e.pass == null) return;
        lib.wgpuRenderPassEncoderEnd(e.pass);
        lib.wgpuRenderPassEncoderRelease(e.pass);
        e.pass = null;
        e.pipe = null;
        e.group = null;
    }

    /// Open a pass on target `id`: the window's first one clears, the others load.
    fn beginPass(p: *Present, r: *const uiframe.Record, e: *Enc, targets: *Targets, id: u32, clear: bool) bool {
        var v: c.WGPUTextureView = null;
        var format: c.WGPUTextureFormat = 0;
        var tw: u32 = 0;
        var th: u32 = 0;
        var load_clear = clear;
        if (id == 0) {
            if (e.frame_view == null) return false;
            v = e.frame_view;
            format = e.frame_format;
            tw = r.w;
            th = r.h;
            if (!e.window_started) load_clear = true;
            e.window_started = true;
        } else {
            const t = p.textures.get(id) orelse return false;
            v = t.view;
            format = t.format;
            tw = t.w;
            th = t.h;
        }
        var att = std.mem.zeroes(c.WGPURenderPassColorAttachment);
        att.view = v;
        att.depthSlice = std.math.maxInt(u32);
        att.loadOp = if (load_clear) c.WGPULoadOp_Clear else c.WGPULoadOp_Load;
        att.storeOp = c.WGPUStoreOp_Store;
        att.clearValue = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
        var rp = std.mem.zeroes(c.WGPURenderPassDescriptor);
        rp.colorAttachmentCount = 1;
        rp.colorAttachments = &att;
        e.pass = lib.wgpuCommandEncoderBeginRenderPass(e.enc, &rp);
        e.target = id;
        e.format = format;
        e.tw = tw;
        e.th = th;
        const slot = targets.slot(id) orelse 0;
        const offset: u32 = @intCast(slot * uniform_stride);
        lib.wgpuRenderPassEncoderSetBindGroup(e.pass, 0, p.ugroup, 1, &offset);
        if (p.vbuf != null) lib.wgpuRenderPassEncoderSetVertexBuffer(e.pass, 0, p.vbuf, 0, p.vcap);
        if (p.ibuf != null) lib.wgpuRenderPassEncoderSetIndexBuffer(e.pass, p.ibuf, c.WGPUIndexFormat_Uint32, 0, p.icap);
        return true;
    }

    /// The bind group of a draw's source; null: nothing to draw (a stale id or handle).
    fn sourceGroup(p: *Present, e: *Enc, src: uiframe.Source) c.WGPUBindGroup {
        switch (src) {
            .none => return if (p.white) |t| t.group else null,
            .texture => |id| return if (p.textures.get(id)) |t| t.group else null,
            .canvas => |cv| {
                for (e.canvases[0..e.n_canvas]) |x| if (x.handle == cv.handle and x.filter == cv.filter) return x.group;
                if (e.n_canvas == e.canvases.len) return null;
                const t = e.refs.get(cv.handle);
                if (t == null) return null;
                const v = lib.wgpuTextureCreateView(t, null);
                const g = p.textureGroup(v, cv.filter, .clamp, .clamp);
                e.canvases[e.n_canvas] = .{ .handle = cv.handle, .filter = cv.filter, .view = v, .group = g };
                e.n_canvas += 1;
                return g;
            },
        }
    }

    fn encode(p: *Present, r: *uiframe.Record, w: *Win, frame_tex: c.WGPUTexture, targets: *Targets, canvases: *const Canvases, pending: *[8]Pending, n_pending: *usize) void {
        var e: Enc = .{ .enc = lib.wgpuDeviceCreateCommandEncoder(p.dev.device, null), .frame_tex = frame_tex, .frame_format = w.format, .refs = canvases };
        if (frame_tex != null) e.frame_view = lib.wgpuTextureCreateView(frame_tex, null);
        defer if (e.frame_view != null) lib.wgpuTextureViewRelease(e.frame_view);
        var skip_target = false;
        for (r.steps.items, 0..) |*step, si| switch (step.*) {
            .target => |id| {
                endPass(&e);
                e.target = id;
                skip_target = false;
            },
            .clear => |id| {
                const back = e.target;
                endPass(&e);
                if (p.beginPass(r, &e, targets, id, true)) endPass(&e);
                e.target = back;
                skip_target = false;
            },
            .draw => |d| {
                if (skip_target) continue;
                if (e.pass == null and !p.beginPass(r, &e, targets, e.target, false)) {
                    skip_target = true;
                    continue;
                }
                const group = p.sourceGroup(&e, d.source);
                if (group == null) {
                    p.count("stale");
                    continue;
                }
                const rp = p.pipe(e.format, d.blend);
                if (rp == null) continue;
                // The scissor, within the target.
                var sx: u32 = 0;
                var sy: u32 = 0;
                var sw: u32 = e.tw;
                var sh: u32 = e.th;
                if (d.scissor) |s| {
                    sx = @min(s.x, e.tw);
                    sy = @min(s.y, e.th);
                    sw = @min(s.x +| s.w, e.tw) - sx;
                    sh = @min(s.y +| s.h, e.th) - sy;
                }
                if (sw == 0 or sh == 0) continue;
                if (rp != e.pipe) {
                    lib.wgpuRenderPassEncoderSetPipeline(e.pass, rp);
                    e.pipe = rp;
                }
                if (group != e.group) {
                    lib.wgpuRenderPassEncoderSetBindGroup(e.pass, 1, group, 0, null);
                    e.group = group;
                }
                lib.wgpuRenderPassEncoderSetScissorRect(e.pass, sx, sy, sw, sh);
                lib.wgpuRenderPassEncoderDrawIndexed(e.pass, d.count, 1, d.first, 0, 0);
            },
            .read => |*rd| {
                endPass(&e);
                if (n_pending.* == pending.len) continue;
                if (p.encodeRead(r, w, &e, rd, si)) |x| {
                    pending[n_pending.*] = x;
                    n_pending.* += 1;
                }
            },
        };
        endPass(&e);
        // A window with no draws is cleared.
        if (e.frame_view != null and !e.window_started and p.beginPass(r, &e, targets, 0, true)) endPass(&e);
        const cmd = lib.wgpuCommandEncoderFinish(e.enc, null);
        lib.wgpuCommandEncoderRelease(e.enc);
        const idx = lib.wgpuQueueSubmitForIndex(p.dev.queue, 1, &cmd);
        if (frame_tex != null and w.offscreen == frame_tex) w.drawn = idx;
        lib.wgpuCommandBufferRelease(cmd);
        for (e.canvases[0..e.n_canvas]) |x| {
            if (x.group != null) lib.wgpuBindGroupRelease(x.group);
            lib.wgpuTextureViewRelease(x.view);
        }
    }

    /// The copy of a read into a mapped buffer; null when the target cannot be read.
    fn encodeRead(p: *Present, r: *const uiframe.Record, w: *Win, e: *Enc, rd: *const uiframe.Read, step: usize) ?Pending {
        var tex: c.WGPUTexture = null;
        var format: c.WGPUTextureFormat = 0;
        var tw: u32 = 0;
        var th: u32 = 0;
        if (rd.id == 0) {
            if (e.frame_view == null or !w.can_copy) return null;
            // The window texture: offscreen, or the surface texture of this frame.
            tex = e.frame_tex;
            format = e.frame_format;
            tw = r.w;
            th = r.h;
            // The window is drawn up to here: an unstarted one is cleared first.
            if (!e.window_started) {
                var targets: Targets = .{};
                _ = targets.slot(0);
                if (p.beginPass(r, e, &targets, 0, true)) endPass(e);
            }
        } else {
            const t = p.textures.get(rd.id) orelse return null;
            tex = t.tex;
            format = t.format;
            tw = t.w;
            th = t.h;
        }
        if (tex == null or rd.rect.w == 0 or rd.rect.h == 0 or rd.rect.x + rd.rect.w > tw or rd.rect.y + rd.rect.h > th) return null;
        const row = (rd.rect.w * 4 + 255) / 256 * 256;
        const buf = p.newBuffer(@as(u64, row) * rd.rect.h, c.WGPUBufferUsage_MapRead | c.WGPUBufferUsage_CopyDst);
        if (buf == null) return null;
        var src = std.mem.zeroes(c.WGPUTexelCopyTextureInfo);
        src.texture = tex;
        src.origin = .{ .x = rd.rect.x, .y = rd.rect.y, .z = 0 };
        src.aspect = c.WGPUTextureAspect_All;
        var dst = std.mem.zeroes(c.WGPUTexelCopyBufferInfo);
        dst.buffer = buf;
        dst.layout.bytesPerRow = row;
        dst.layout.rowsPerImage = rd.rect.h;
        const ext: c.WGPUExtent3D = .{ .width = rd.rect.w, .height = rd.rect.h, .depthOrArrayLayers = 1 };
        lib.wgpuCommandEncoderCopyTextureToBuffer(e.enc, &src, &dst, &ext);
        return .{ .buf = buf, .step = step, .row = row, .bgra = format == c.WGPUTextureFormat_BGRA8Unorm };
    }

    fn onRead(status: c.WGPUMapAsyncStatus, _: c.WGPUStringView, ud1: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        const x: *Pending = @ptrCast(@alignCast(ud1.?));
        x.ok.store(status == c.WGPUMapAsyncStatus_Success, .release);
        x.done.store(true, .release);
    }

    /// Map the reads (with the scope lock).
    fn mapReads(_: *Present, r: *uiframe.Record, pending: []Pending) void {
        for (pending) |*x| {
            var info = std.mem.zeroes(c.WGPUBufferMapCallbackInfo);
            info.mode = c.WGPUCallbackMode_AllowSpontaneous;
            info.callback = onRead;
            info.userdata1 = x;
            const rd = r.steps.items[x.step].read;
            _ = lib.wgpuBufferMapAsync(x.buf, c.WGPUMapMode_Read, 0, @as(usize, x.row) * rd.rect.h, info);
        }
    }

    /// Wait for the maps of the reads (screenshots and tests: P waits for the GPU), with no lock:
    /// the polls wait in slices (`gpu.waitPoll`), so a destroy of G does not wait for a whole
    /// fence wait of P.
    fn waitReads(device: c.WGPUDevice, pending: []Pending) void {
        var n: usize = 0;
        while (n < 1000) : (n += 1) {
            var all = true;
            for (pending) |*x| all = all and x.done.load(.acquire);
            if (all) break;
            gpu.waitPoll(device, null);
        }
    }

    /// Copy the mapped reads out as RGBA rows (with the scope lock).
    fn finishReads(_: *Present, r: *uiframe.Record, pending: []Pending) void {
        for (pending) |*x| {
            const rd = &r.steps.items[x.step].read;
            if (x.done.load(.acquire) and x.ok.load(.acquire)) {
                const size = @as(usize, x.row) * rd.rect.h;
                if (lib.wgpuBufferGetConstMappedRange(x.buf, 0, size)) |ptr| {
                    const bytes = @as([*]const u8, @ptrCast(ptr))[0..size];
                    const line = @as(usize, rd.rect.w) * 4;
                    for (0..rd.rect.h) |y| {
                        const out = rd.out[y * line ..][0..line];
                        @memcpy(out, bytes[y * x.row ..][0..line]);
                        if (x.bgra) {
                            var i: usize = 0;
                            while (i < line) : (i += 4) std.mem.swap(u8, &out[i], &out[i + 2]);
                        }
                    }
                    rd.ok = true;
                }
                lib.wgpuBufferUnmap(x.buf);
            }
            lib.wgpuBufferDestroy(x.buf);
            lib.wgpuBufferRelease(x.buf);
        }
    }
};

fn view(s: []const u8) c.WGPUStringView {
    return .{ .data = s.ptr, .length = s.len };
}
