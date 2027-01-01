//! The GPU kinds 120 to 138, and the GPU half of 145, of the native hosts on `wgpu-native`
//! (docs/design/gpu-worker-design.md 6.4, 6.5, 6.8): one shared implementation for Android, macOS
//! and DVUI. It follows the wire forms of the web host (`platforms/web/www/gpu.js`). The interface
//! of a host is in api.zig.
//!
//! Placement rule (6.8): this file imports nothing of an engine root and calls no Swift or JNI
//! symbol. The host gives the allocator (thread-safe), a wake function and the native surfaces.
//!
//! Threads (6.2): every `wgpu-native` call runs on the one GPU thread of a `Service` (G), never on
//! a fiber stack, or on the present thread P of the DVUI GPU host (`present.zig`), which takes the
//! device locks (`DeviceLock`) where it needs them. The host thread calls `submit`
//! (the request is copied; `submitHeld` borrows the bytes), then waits for `wake(ctx, ticket)`
//! (called on the GPU thread) and takes the answer with `take`. `free`, `endScope` and the
//! surface events are queued in order with the requests, so the handle table, the owners and the
//! pipeline cache (`table.zig`) belong to the GPU thread alone.
//!
//! Render (docs/design/gpu-game-design.md 5): samplers, `Target` surfaces, render pipelines and bind
//! groups (kinds 132 to 135), and the render records of a command list, as render.js and the Blitz
//! host run them. `Screen` is rgba8unorm, the format of every surface texture.
//!
//! Command lists (`core` `Encoder`, commands.zig): `frameList` queues the list of one turn of a
//! frame loop; kind 136 runs one for a task. The host checks the whole list, encodes it, and never
//! waits for its reads: the thread polls, and the answers of frame lists collect under the service
//! lock (`wake` with ticket 0, then `takeFrame`), those of a task are its answer.
//!
//! Sent lists (`Gpu.send!`, kind 136 with `num` 1 to 4, and `Gpu.wait!`, kind 138; design
//! docs/design/gpu-submit-batching-design.md 5): the ticket of the 136 request is the ticket of
//! the list. It stays (`Sent`) until its task waits for it or the task scope ends. A request that
//! must wait (for its place under `ahead`, or for a free slab) is parked: the task waits, the GPU
//! thread does not. Kind 125 is a batch too, so a long dispatch does not stop the frame lists.
//!
//! Statuses (6.3): 200 done, 2 canceled, 3 not on this host or this stage, 6 no adapter or no
//! surface (6.13, `text`), 8 out of memory, 9 invalid (`text`), 11 device lost (`text`).
const std = @import("std");
const builtin = @import("builtin");
const table = @import("table.zig");
const bindcache = @import("bindcache.zig");
pub const times_api = @import("times_api.zig");
pub const commands = @import("commands.zig");
pub const c = @import("wgpu_c");

pub const Table = table;
/// The present thread of the DVUI GPU host and its frame record.
pub const present = @import("present.zig");
pub const uiframe = @import("uiframe.zig");
/// The recording side of a window of the DVUI GPU host.
pub const uirec = @import("uirec.zig");
/// The start lines of the DVUI GPU host.
pub const start = @import("start.zig");
const pipes = @import("pipes.zig");
pub const pipe_file = @import("pipe_file.zig");

/// A native surface that the host gives for an element name (6.6). `none`: no window (a test or a
/// headless host); `frame!` then draws into an offscreen screen texture.
pub const Native = union(enum) {
    none,
    metal_layer: *anyopaque,
    android_window: *anyopaque,
    /// X11. Vulkan takes XCB where the driver has it, OpenGL takes Xlib. `xcb`: the connection of
    /// `display`; null: gpu.zig asks libX11-xcb for it.
    xlib: struct { display: *anyopaque, window: u64, xcb: ?*anyopaque = null },
    wayland: struct { display: *anyopaque, surface: *anyopaque },
    win32: struct { hinstance: ?*anyopaque, hwnd: *anyopaque },
    /// Tests: a surface with no window that counts its gets and presents.
    fake: *FakeSurface,
};

/// Tests: the results of the gets of a `Native.fake`, in order, then `ok`. Read the counts after a
/// `Service.sync`.
pub const FakeSurface = struct {
    pub const Get = enum { ok, timeout, outdated, lost };
    script: []const Get = &.{},
    /// How long each get waits.
    get_ms: u64 = 0,
    gets: u32 = 0,
    presents: u32 = 0,
    configures: u32 = 0,
    size: [2]u32 = .{ 0, 0 },
};

/// The window system connection of the host. OpenGL presents only on an instance that has it, so a
/// host gives it at `start` when the device can be made before its first surface. It must live
/// until `stop`.
pub const Display = union(enum) { xlib: *anyopaque, wayland: *anyopaque };

/// The backends that the host allows (6.13). `os`: the backends of this OS. `window`: those of the
/// DVUI GPU host, each in its own instance: Vulkan on Linux, Direct3D 12 then Vulkan on Windows,
/// Metal on macOS.
pub const Backends = enum { os, vulkan, gl, metal, dx12, window };

pub const Options = struct {
    /// Called on the GPU thread when the answer of `ticket` is ready.
    wake: *const fn (ctx: ?*anyopaque, ticket: u64) void,
    ctx: ?*anyopaque = null,
    backends: Backends = .os,
    display: ?Display = null,
    /// The host's name for `Unsupported` texts.
    host: []const u8 = "this host",
    /// Software adapters (lavapipe, SwiftShader, WARP) count. The DVUI GPU host allows them only
    /// with `BOINK_GPU_FALLBACK=1` (CI).
    software: bool = true,
    /// Test hook of the start checks: the device request asks for more than the adapter has.
    fail_device: bool = false,
    /// Test hook: a device as on an adapter with no timestamps (`Gpu.wait!` then takes the clock).
    no_timestamps: bool = false,
    /// The DVUI GPU host: a `none` surface has no screen texture, kind 130 draws nothing (P draws the
    /// canvas) and `screen` answers an error.
    no_screen: bool = false,
    /// On: an error of the submission of a frame list is an uncaptured error, as for a task list. Off: it
    /// is in the report of the list (perf-010 P7). Null: on in Debug builds only.
    frame_scopes: ?bool = null,
    /// The threads that make render pipelines, at most `pipes.max_helpers`. 0: G makes them, one in
    /// each round. Null: by the cores of the machine.
    pipeline_threads: ?u32 = null,
    /// The folder of the pipeline cache (pipe_file.zig); null: none is kept.
    cache_folder: ?[]const u8 = null,
    /// Another number for each version of the app: the cache of an old one is thrown away.
    app_version: u64 = 0,
    /// Tests: the event log of G and P (frame-pipelining.md 12.1). Null: no log.
    log: ?*EventLog = null,
    /// Tests: no staging ring; every payload goes through the queue (the path of a full ring).
    no_ring: bool = false,
};

/// The gate of a frame list (frame-pipelining.md 4.4): for each canvas handle that a record
/// handed and not yet submitted samples, the highest sequence number of such a record. P makes it
/// under its lock when the list is queued (`Present.frameList`).
pub const GateSnap = struct {
    pub const max = 8;
    handles: [max]u64 = undefined,
    seqs: [max]u64 = undefined,
    n: u8 = 0,
    /// A record sampled more canvases than fit: every list that writes a surface waits for `all_seq`.
    all: bool = false,
    /// P's count of handed records when the list was queued (the global gate); 0: no gate.
    all_seq: u64 = 0,

    pub fn add(sn: *GateSnap, handle: u64, seq: u64) void {
        for (sn.handles[0..sn.n], 0..) |h, i| if (h == handle) {
            sn.seqs[i] = @max(sn.seqs[i], seq);
            return;
        };
        if (sn.n == max) {
            sn.all = true;
            return;
        }
        sn.handles[sn.n] = handle;
        sn.seqs[sn.n] = seq;
        sn.n += 1;
    }
};

/// The surfaces that a frame list writes (render pass targets and storage textures of
/// dispatches): at most 8, else `all`.
pub const WriteSet = struct {
    handles: [8]u64 = undefined,
    n: u8 = 0,
    all: bool = false,

    fn add(ws: *WriteSet, handle: u64) void {
        for (ws.handles[0..ws.n]) |h| if (h == handle) return;
        if (ws.n == ws.handles.len) {
            ws.all = true;
            return;
        }
        ws.handles[ws.n] = handle;
        ws.n += 1;
    }

    fn has(ws: *const WriteSet, handle: u64) bool {
        if (ws.all) return true;
        for (ws.handles[0..ws.n]) |h| if (h == handle) return true;
        return false;
    }
};

/// The counts of the pipelining of G and P (frame-pipelining.md 12.1), under the service lock.
pub const PipeStats = struct {
    /// Frame lists that waited at least one round for their gate.
    gate_waits: u64 = 0,
    /// Frame lists that ran while the global gate (all records handed before them) would have
    /// held them.
    gate_open_early: u64 = 0,
    /// Rounds of G deferred because P had the device lock.
    g_deferred: u64 = 0,
    /// Broadcasts of `frame_cv` (a change of `frame_run`, a loss, the end of G).
    frame_signals: u64 = 0,
    /// Wakes of the waiters of `frame_cv` (each return from a wait).
    frame_wakes: u64 = 0,
    /// The threads that wait in `waitFrameRun` now.
    frame_waiters: u32 = 0,
    /// Blocking polls of G (a wait for the GPU in a round).
    g_wait_polls: u64 = 0,
};

/// A test log of ordered events of G and P: a fixed ring under its own lock. Tests assert the
/// order of events, never a time.
pub const EventLog = struct {
    pub const Who = enum(u8) { g, p, ui };
    pub const Ev = enum(u8) { list_run, list_submit, rec_take, rec_submit, acquire, present, gate_wait, g_deferred, answer, g_wait_poll };
    pub const Entry = struct { thread: Who, ev: Ev, seq: u64, handle: u64 };
    pub const cap = 4096;

    m: Lock = .{},
    items: [cap]Entry = undefined,
    n: usize = 0,

    pub fn add(l: *EventLog, thread: Who, ev: Ev, seq: u64, handle: u64) void {
        l.m.lock();
        defer l.m.unlock();
        if (l.n == cap) return;
        l.items[l.n] = .{ .thread = thread, .ev = ev, .seq = seq, .handle = handle };
        l.n += 1;
    }

    /// The place of the first `ev` with `seq`, else null.
    pub fn find(l: *EventLog, ev: Ev, seq: u64) ?usize {
        l.m.lock();
        defer l.m.unlock();
        for (l.items[0..l.n], 0..) |e, i| if (e.ev == ev and e.seq == seq) return i;
        return null;
    }

    pub fn count(l: *EventLog, ev: Ev) usize {
        l.m.lock();
        defer l.m.unlock();
        var k: usize = 0;
        for (l.items[0..l.n]) |e| k += @intFromBool(e.ev == ev);
        return k;
    }

    pub fn clear(l: *EventLog) void {
        l.m.lock();
        defer l.m.unlock();
        l.n = 0;
    }
};

/// The counts of the replay (docs/design/perf/bindgroup-cache.md 7): totals of every list, and
/// those of the last frame list.
pub const ListStats = struct {
    /// Bind groups made for dispatches (cache misses).
    bind_groups_made: u64 = 0,
    /// Dispatch records encoded.
    dispatches: u64 = 0,
    /// The last frame list: bind groups made, dispatches.
    last_bind_groups: u32 = 0,
    last_dispatches: u32 = 0,
    /// The bind groups in the cache at the end of the last list.
    cached_groups: u32 = 0,
    /// CPU bytes copied for command lists (perf-010 P5): the copy of a list that the service
    /// does not hold by reference, the payload bytes put into the staging ring, and the bytes
    /// given to `wgpuQueueWriteBuffer` or `wgpuQueueWriteTexture` (wgpu copies them once).
    bytes_copied: u64 = 0,
    /// The last frame list: CPU bytes copied, and its payload bytes (the data of its
    /// `WriteBuffer` records and the rows of its `WriteTexture` records).
    last_copied: u64 = 0,
    last_payload: u64 = 0,
    /// Chunks of the staging ring made so far, and lists that found no free chunk (they write
    /// through the queue).
    ring_chunks_made: u64 = 0,
    ring_misses: u64 = 0,
};

/// Bytes that the service holds by reference, not by copy (`frameListHeld`, `submitHeld`): G
/// calls `release` once when it no longer reads the bytes (on G, or on the host thread in
/// `stop` or `cancel`). The host frees them then; it must not change the bytes before.
pub const Held = struct {
    ctx: ?*anyopaque = null,
    release: *const fn (ctx: ?*anyopaque, token: u64) void,
    token: u64,
};

/// Why the device could not be made, once a kind has answered it (`Service.openFail`).
pub const OpenFail = struct {
    step: Step,
    /// The backends tried ("Vulkan", "Direct3D 12, Vulkan"), or the adapter (step `device`).
    what: []const u8,
    /// The message of wgpu-native, of the loader or of the adapter filter; may be empty.
    why: []const u8,

    pub const Step = enum { library, adapter, device };
};

/// Load wgpu-native now (a host root with `boink_wgpu_dynamic`), before the GPU thread starts:
/// null, or the path and the loader's message.
pub fn loadLibrary() ?struct { path: []const u8, why: []const u8 } {
    if (!dynamic) return null;
    var buf: [512]u8 = undefined;
    _ = Dyn.load(&buf) orelse return null;
    return .{ .path = Dyn.last_path, .why = Dyn.last_why[0..Dyn.last_why_len] };
}

/// An answer of a GPU kind. `text` and `body` are owned (the service allocator); `deinit` frees them.
pub const Answer = struct {
    status: u16,
    num: u64 = 0,
    text: []u8 = &.{},
    body: []u8 = &.{},

    pub fn deinit(a: *Answer, gpa: std.mem.Allocator) void {
        gpa.free(a.text);
        gpa.free(a.body);
        a.* = .{ .status = a.status };
    }
};

// ------------------------------------------------------------------ the host side

const Op = enum { kind, free, end_scope, cancel, surface_ready, surface_resized, surface_gone, screen, frame_list, hold, lose, sleep, latch, stop };

const Job = struct {
    op: Op,
    ticket: u64 = 0,
    kind: u32 = 0,
    num: u64 = 0,
    text: []u8 = &.{},
    body: []u8 = &.{},
    scope: u64 = 0,
    native: Native = .none,
    w: u32 = 0,
    h: u32 = 0,
    arrival: bool = false,
    /// A frame list: the records of P that it waits for (`GateSnap`; `all_seq` 0: none).
    snap: GateSnap = .{},
    /// A frame list: the count of P that its gate needs, once G has worked it out.
    need: ?u64 = null,
    /// A parked kind 125 or 136 that runs now: it is not parked again.
    unparked: bool = false,
    /// A frame list waited for its gate at least once (`gate_waits`).
    gate_waited: bool = false,
    /// A frame list held by reference: `body` is the host's, not the service's.
    held: ?Held = null,
};

/// How long the GPU thread worked for the last frame list, without the wait for the window, and the thread (Linux
/// and Android; 0 before the first list and elsewhere).
pub const ListWork = struct {
    ns: std.atomic.Value(u64) = .init(0),
    thread: std.atomic.Value(i32) = .init(0),

    fn done(w: *ListWork, ns: u64) void {
        w.ns.store(ns, .monotonic);
        if (builtin.os.tag == .linux) w.thread.store(@bitCast(std.os.linux.gettid()), .monotonic);
    }
};

pub const Service = struct {
    gpa: std.mem.Allocator,
    opts: Options,
    thread: ?Thread = null,
    lock: Lock = .{},
    /// G waits here for a job, a kick (P's count of records or the device lock changed) or the
    /// test latch. One condition variable per wait reason (frame-pipelining.md 10).
    jobs_cv: Cond = .{},
    /// The host waits here for answers and arrivals (`wait`, `waitFrame`).
    answers_cv: Cond = .{},
    /// P waits here for `frame_run` (`waitFrameRun`); also signaled on loss and stop.
    frame_cv: Cond = .{},
    /// Under the lock: bumped by `kick`. G, when it defers a round, waits until it changes.
    kicks: u64 = 0,
    /// Under the lock: a test latch job at the head of the queue waits while this is false.
    latch_open: bool = true,
    jobs: std.ArrayList(Job) = .empty,
    /// Kinds 125 and 136 that wait for a free slab or for their place under `ahead`, in ask order.
    /// Under the lock: `cancel` takes one out before the GPU thread can run it.
    parked: std.ArrayList(Job) = .empty,
    done: std.AutoHashMapUnmanaged(u64, Answer) = .empty,
    next_ticket: u64 = 1,
    /// The readbacks and the reports of the frame lists, not yet taken (the layouts of
    /// `Frame.Raw`, the contract word first).
    arrivals: std.ArrayList(u8) = .empty,
    events: std.ArrayList(u8) = .empty,
    list_work: ListWork = .{},
    /// The submissions of command lists so far (tests: the split of R13).
    submits: u64 = 0,
    /// The `screen` requests (read-backs of a surface for display); 0 in the DVUI GPU host.
    screen_reads: std.atomic.Value(u32) = .init(0),
    /// The device lock of G and the present thread P (`DeviceLock`).
    dev: DeviceLock = .{},
    /// P's count of records that it submitted or skipped; a gated frame list waits for it.
    present_gate: ?*const std.atomic.Value(u64) = null,
    /// The frame number of the last frame list that G ran (submitted or refused).
    frame_run: u64 = 0,
    /// Under the lock: G left its loop (P's waits end).
    g_done: bool = false,
    /// Under the lock: G waits at a closed test latch.
    at_latch: bool = false,
    /// Errors with no `Sink` open: P's calls and bugs.
    uncaptured: std.atomic.Value(u32) = .init(0),
    /// Under the lock.
    stats: ListStats = .{},
    /// Under the lock.
    pipe: PipeStats = .{},
    /// The canvas table (frame-pipelining.md 5.2): the storage texture of each surface handle,
    /// with a reference of its own. G writes it; P reads it (`canvasTake`). Under `canvas_m`.
    canvas_m: Lock = .{},
    canvas_tab: std.AutoHashMapUnmanaged(u64, c.WGPUTexture) = .empty,
    /// The canvas references that P holds now (`canvasTake` less `canvasGive`).
    canvas_refs: std.atomic.Value(i64) = .init(0),
    /// Under the lock: a helper made a pipeline since the last round of G.
    made: bool = false,
    /// GPU thread state.
    gpu: Gpu = undefined,

    /// Start the GPU thread. The device is made at the first kind (120 or another).
    pub fn start(gpa: std.mem.Allocator, opts: Options) !*Service {
        const s = try gpa.create(Service);
        s.* = .{ .gpa = gpa, .opts = opts };
        s.gpu = Gpu.init(s);
        s.thread = Thread.spawn(threadMain, s) catch |e| {
            gpa.destroy(s);
            return e;
        };
        return s;
    }

    /// Stop the thread; every handle and the device go. Answers not taken are dropped.
    pub fn stop(s: *Service) void {
        s.lock.lock();
        s.latch_open = true;
        s.lock.unlock();
        s.push(.{ .op = .stop }) catch {
            // No memory for the job: stop by the flag.
            s.lock.lock();
            s.gpu.stopping = true;
            s.jobs_cv.broadcast();
            s.lock.unlock();
        };
        if (s.thread) |t| t.join();
        for (s.jobs.items) |*j| s.dropJob(j);
        s.jobs.deinit(s.gpa);
        for (s.parked.items) |*j| s.dropJob(j);
        s.parked.deinit(s.gpa);
        var it = s.done.valueIterator();
        while (it.next()) |a| a.deinit(s.gpa);
        s.done.deinit(s.gpa);
        s.arrivals.deinit(s.gpa);
        s.events.deinit(s.gpa);
        s.gpa.destroy(s);
    }

    /// A waiting GPU kind (all of 120 to 149 but 127). Copies `text` and `body`. `scope`: the task
    /// scope, the owner of `Task` resources. The ticket of the answer.
    pub fn submit(s: *Service, kind: u32, num: u64, text: []const u8, body: []const u8, scope: u64) !u64 {
        const t = try s.gpa.dupe(u8, text);
        errdefer s.gpa.free(t);
        const b = try s.gpa.dupe(u8, body);
        errdefer s.gpa.free(b);
        s.lock.lock();
        const ticket = s.next_ticket;
        s.next_ticket += 1;
        s.lock.unlock();
        try s.push(.{ .op = .kind, .ticket = ticket, .kind = kind, .num = num, .text = t, .body = b, .scope = scope });
        return ticket;
    }

    /// `submit` with no copy of `body`: the service reads it until it calls `held.release` (once, on
    /// any thread, also when the request is canceled or the service stops). On an error nothing is
    /// queued and `release` is not called.
    pub fn submitHeld(s: *Service, kind: u32, num: u64, text: []const u8, body: []const u8, scope: u64, held: Held) !u64 {
        const t = try s.gpa.dupe(u8, text);
        errdefer s.gpa.free(t);
        s.lock.lock();
        const ticket = s.next_ticket;
        s.next_ticket += 1;
        s.lock.unlock();
        try s.push(.{ .op = .kind, .ticket = ticket, .kind = kind, .num = num, .text = t, .body = @constCast(body), .scope = scope, .held = held });
        return ticket;
    }

    /// The answer of `ticket` when it is ready (owned by the caller), else null.
    pub fn take(s: *Service, ticket: u64) ?Answer {
        s.lock.lock();
        defer s.lock.unlock();
        const kv = s.done.fetchRemove(ticket) orelse return null;
        return kv.value;
    }

    /// Block until the answer of `ticket` is ready (tests and hosts with no scheduler).
    pub fn wait(s: *Service, ticket: u64) Answer {
        s.lock.lock();
        defer s.lock.unlock();
        while (true) {
            if (s.done.fetchRemove(ticket)) |kv| return kv.value;
            s.answers_cv.wait(&s.lock);
        }
    }

    /// `submit` and `wait`.
    pub fn call(s: *Service, kind: u32, num: u64, text: []const u8, body: []const u8, scope: u64) Answer {
        const t = s.submit(kind, num, text, body, scope) catch return .{ .status = 8 };
        return s.wait(t);
    }

    /// Cancel a waiting kind: a request not started (also a parked one: it never runs) answers
    /// 2; a wait for a surface (128, 129) or for a sent list (138) answers 2. A dispatch (125) or a
    /// task list that was submitted answers 2 and runs to its end; a read ends first.
    pub fn cancel(s: *Service, ticket: u64) void {
        s.lock.lock();
        for ([_]*std.ArrayList(Job){ &s.jobs, &s.parked }) |list| for (list.items, 0..) |*j, i| {
            if (j.op == .kind and j.ticket == ticket) {
                var job = list.orderedRemove(i);
                s.dropJob(&job);
                s.lock.unlock();
                s.answer(ticket, .{ .status = 2 });
                return;
            }
        };
        s.lock.unlock();
        s.push(.{ .op = .cancel, .ticket = ticket }) catch {};
    }

    /// Queue the command list of one turn of a frame loop (copied), in order with the requests.
    /// `frame`: the number that its readbacks carry. `arrival`: the list of an arrival turn,
    /// which must hold no render pass.
    pub fn frameList(s: *Service, list: []const u8, frame: u64, arrival: bool) !void {
        return s.frameListAfter(list, frame, arrival, 0);
    }

    /// `frameList` that runs only when P has submitted or skipped `gate` records. The jobs behind
    /// it wait too, so the order stays.
    pub fn frameListAfter(s: *Service, list: []const u8, frame: u64, arrival: bool, gate: u64) !void {
        return s.frameListGated(list, frame, arrival, .{ .all = true, .all_seq = gate });
    }

    /// `frameList` with a per-surface gate (`present.zig` gives the snapshot): it waits only for
    /// the records that sample a surface that it writes. The jobs behind it wait too.
    pub fn frameListGated(s: *Service, list: []const u8, frame: u64, arrival: bool, snap: GateSnap) !void {
        const b = try s.gpa.dupe(u8, list);
        s.push(.{ .op = .frame_list, .num = frame, .body = b, .arrival = arrival, .snap = snap }) catch |e| {
            s.gpa.free(b);
            return e;
        };
    }

    /// `frameListGated` with no copy of the list (perf-010 P5): the service reads `list` until it
    /// calls `held.release` (once, also when the list does not run or the service stops). On an
    /// error nothing is queued and `release` is not called.
    pub fn frameListHeld(s: *Service, list: []const u8, frame: u64, arrival: bool, snap: GateSnap, held: Held) !void {
        try s.push(.{ .op = .frame_list, .num = frame, .body = @constCast(list), .arrival = arrival, .snap = snap, .held = held });
    }

    /// The frame lists that the GPU thread has not begun.
    pub fn listsWaiting(s: *Service) u32 {
        s.lock.lock();
        defer s.lock.unlock();
        var n: u32 = 0;
        for (s.jobs.items) |j| n += @intFromBool(j.op == .frame_list);
        return n;
    }

    // ---------------------------------------------------------------- for the present thread P

    /// The objects of the device that P shares with G.
    pub const Device = struct {
        instance: c.WGPUInstance,
        adapter: c.WGPUAdapter,
        device: c.WGPUDevice,
        queue: c.WGPUQueue,
        backend: c.WGPUBackendType,
        limits: c.WGPULimits,
    };

    /// The device, once a kind (120) has opened it; null when there is none.
    pub fn device(s: *Service) ?Device {
        s.lock.lock();
        defer s.lock.unlock();
        const g = &s.gpu;
        if (!g.opened or g.fail != null or g.device == null) return null;
        return .{ .instance = g.instance, .adapter = g.adapter, .device = g.device, .queue = g.queue, .backend = g.backend, .limits = g.limits };
    }

    /// Give P's count of records; once, before the first gated frame list.
    pub fn attachPresent(s: *Service, gate: *const std.atomic.Value(u64)) void {
        s.lock.lock();
        defer s.lock.unlock();
        s.present_gate = gate;
    }

    /// P stops (`Present.stop`, after its join and before it frees the count): every gate is open
    /// from now on, and G no longer reads the count. A gated list that G has not run yet runs.
    pub fn detachPresent(s: *Service) void {
        s.lock.lock();
        defer s.lock.unlock();
        s.present_gate = null;
        s.kicks +%= 1;
        s.jobs_cv.broadcast();
    }

    /// A count of records is attached (tests).
    pub fn presentAttached(s: *Service) bool {
        s.lock.lock();
        defer s.lock.unlock();
        return s.present_gate != null;
    }

    /// Wake G (P's count of records or the device lock changed).
    pub fn kick(s: *Service) void {
        s.lock.lock();
        s.kicks +%= 1;
        s.jobs_cv.broadcast();
        s.lock.unlock();
    }

    /// Wait until G has run the frame list of `frame` (true), or the device is lost or `ms` passed.
    /// G signals `frame_cv` when `frame_run` changes, on a loss and at its end: no polling quantum.
    pub fn waitFrameRun(s: *Service, frame: u64, ms: u32) bool {
        s.lock.lock();
        defer s.lock.unlock();
        const end = monoNs() + @as(u64, ms) * std.time.ns_per_ms;
        s.pipe.frame_waiters += 1;
        defer s.pipe.frame_waiters -= 1;
        while (s.frame_run < frame) {
            if (s.gpu.isLost() or s.gpu.stopping or s.g_done) return false;
            const now = monoNs();
            if (now >= end) return false;
            s.frame_cv.timedWait(&s.lock, @intCast(@max((end - now) / std.time.ns_per_ms, 1)));
            s.pipe.frame_wakes += 1;
        }
        return true;
    }

    pub fn isLost(s: *Service) bool {
        return s.gpu.isLost();
    }

    /// Why the device could not be made; null when it was made or no kind asked yet.
    pub fn openFail(s: *Service) ?OpenFail {
        s.lock.lock();
        defer s.lock.unlock();
        const g = &s.gpu;
        if (!g.opened or g.fail == null) return null;
        return .{ .step = g.fail_step, .what = g.fail_what[0..g.fail_what_len], .why = g.why_buf[0..g.why_len] };
    }

    /// The text of the loss (valid once `isLost`).
    pub fn lostText(s: *Service) []const u8 {
        return s.gpu.lost_buf[0..s.gpu.lost_len];
    }

    pub fn uncapturedErrors(s: *Service) u32 {
        return s.uncaptured.load(.monotonic);
    }

    /// A `WGPUSurface` of a native window for the device's backend. P only, with the device lock.
    pub fn nativeSurface(s: *Service, native: Native) SurfaceError!c.WGPUSurface {
        return s.gpu.nativeSurface(native);
    }

    pub const SurfaceError = Gpu.SurfaceError;
    pub const surfaceWhy = Gpu.surfaceWhy;

    /// The texture that the kernels of the surface handle `id` write (a canvas), with a reference
    /// for the caller (P), else null. From the canvas table: P does not read G's handle table and
    /// needs no device lock. Give it back with `canvasGive` after the submit that uses it.
    pub fn canvasTake(s: *Service, id: u64) c.WGPUTexture {
        s.canvas_m.lock();
        defer s.canvas_m.unlock();
        const t = s.canvas_tab.get(id) orelse return null;
        lib.wgpuTextureAddRef(t);
        _ = s.canvas_refs.fetchAdd(1, .monotonic);
        return t;
    }

    pub fn canvasGive(s: *Service, t: c.WGPUTexture) void {
        lib.wgpuTextureRelease(t);
        _ = s.canvas_refs.fetchSub(1, .monotonic);
    }

    /// The canvas references that P holds now (tests).
    pub fn canvasRefs(s: *Service) i64 {
        return s.canvas_refs.load(.monotonic);
    }

    /// The arrivals since the last take (owned by the caller), else null: `body` is
    /// `Frame.Raw.readbacks`, `text` the report records of `Frame.Raw.events`; either may be
    /// empty. `wake(ctx, 0)` says that there are some.
    pub fn takeFrame(s: *Service) ?Answer {
        s.lock.lock();
        defer s.lock.unlock();
        return s.takeFrameLocked();
    }

    fn takeFrameLocked(s: *Service) ?Answer {
        if (s.arrivals.items.len == 0 and s.events.items.len == 0) return null;
        const body = s.arrivals.toOwnedSlice(s.gpa) catch return null;
        const text = s.events.toOwnedSlice(s.gpa) catch @as([]u8, &.{});
        return .{ .status = 200, .body = body, .text = text };
    }

    /// Block until there are arrivals (tests and hosts with no scheduler).
    pub fn waitFrame(s: *Service) Answer {
        s.lock.lock();
        defer s.lock.unlock();
        while (true) {
            if (s.takeFrameLocked()) |a| return a;
            s.answers_cv.wait(&s.lock);
        }
    }

    /// The counts of the pipelining of G and P.
    pub fn pipeStats(s: *Service) PipeStats {
        s.lock.lock();
        defer s.lock.unlock();
        return s.pipe;
    }

    /// Test log: an event of G or P (no log: nothing).
    pub fn note(s: *Service, thread: EventLog.Who, ev: EventLog.Ev, seq: u64, handle: u64) void {
        if (s.opts.log) |l| l.add(thread, ev, seq, handle);
    }

    /// The bind groups and dispatches of the replay (under the lock).
    pub fn listStats(s: *Service) ListStats {
        s.lock.lock();
        defer s.lock.unlock();
        return s.stats;
    }

    pub fn submitCount(s: *Service) u64 {
        s.lock.lock();
        defer s.lock.unlock();
        return s.submits;
    }

    /// Test hook: keep the mapped readbacks back (on), or give them (off).
    pub fn testKeepMaps(s: *Service, on: bool) void {
        s.push(.{ .op = .hold, .w = @intFromBool(on) }) catch {};
    }

    /// Test hook: behave as after a lost device.
    pub fn testLose(s: *Service) void {
        s.push(.{ .op = .lose }) catch {};
    }

    /// Test hook: the thread is busy for about `ms` (in the order of the jobs, without the device
    /// lock).
    pub fn testSleep(s: *Service, ms: u32) void {
        s.push(.{ .op = .sleep, .w = ms }) catch {};
    }

    /// Test hook: close the latch and queue a latch job. G stops at that job (without the device
    /// lock) until `testOpenLatch`. The jobs behind it wait, in order.
    pub fn testCloseLatch(s: *Service) void {
        s.lock.lock();
        s.latch_open = false;
        s.lock.unlock();
        s.push(.{ .op = .latch }) catch {};
    }

    pub fn testOpenLatch(s: *Service) void {
        s.lock.lock();
        s.latch_open = true;
        s.jobs_cv.broadcast();
        s.lock.unlock();
    }

    /// Test hook: G waits at a closed latch (the latch job is at the head and taken).
    pub fn testAtLatch(s: *Service) bool {
        s.lock.lock();
        defer s.lock.unlock();
        return s.at_latch;
    }

    /// Kind 127 (no wait): free any handle. A later use answers 9.
    pub fn free(s: *Service, handle: u64) void {
        s.push(.{ .op = .free, .num = handle }) catch {};
    }

    /// The task scope `scope` ended (also by a cancel): its `Task` resources go.
    pub fn endScope(s: *Service, scope: u64) void {
        s.push(.{ .op = .end_scope, .scope = scope }) catch {};
    }

    /// The element `name` is laid out at `w` x `h` device pixels with this native surface. Again for
    /// the same element: its window is another one, or with `none` the system took it (then `sync`
    /// before the host releases it). The surface keeps its handle and its picture.
    pub fn surfaceReady(s: *Service, name: []const u8, native: Native, w: u32, h: u32) void {
        const n = s.gpa.dupe(u8, name) catch return;
        s.push(.{ .op = .surface_ready, .text = n, .native = native, .w = w, .h = h }) catch s.gpa.free(n);
    }

    /// The element `name` has a new size.
    pub fn surfaceResized(s: *Service, name: []const u8, w: u32, h: u32) void {
        const n = s.gpa.dupe(u8, name) catch return;
        s.push(.{ .op = .surface_resized, .text = n, .w = w, .h = h }) catch s.gpa.free(n);
    }

    /// The element `name` went: its surface and what the surface owns go. The host must not
    /// destroy the native surface before this call is answered by `wake` with ticket 0... so the
    /// host calls it and then `sync`.
    pub fn surfaceGone(s: *Service, name: []const u8) void {
        const n = s.gpa.dupe(u8, name) catch return;
        s.push(.{ .op = .surface_gone, .text = n }) catch s.gpa.free(n);
    }

    /// Wait until every job queued before is done (a `surfaceGone` before the host destroys
    /// the native window).
    pub fn sync(s: *Service) void {
        const a = s.call(0, 0, "", "", 0);
        var x = a;
        x.deinit(s.gpa);
    }

    /// The screen texture of a `none` surface as tightly packed BGRA rows (a test, or a host that
    /// draws the picture itself: DVUI). `num` is `W << 32 | H`.
    pub fn screen(s: *Service, name: []const u8) !Answer {
        return s.wait(try s.screenSubmit(name));
    }

    /// `screen` with no wait: the ticket of its answer (`take`, then `wake`).
    pub fn screenSubmit(s: *Service, name: []const u8) !u64 {
        const n = try s.gpa.dupe(u8, name);
        s.lock.lock();
        const ticket = s.next_ticket;
        s.next_ticket += 1;
        s.lock.unlock();
        s.push(.{ .op = .screen, .ticket = ticket, .text = n }) catch |e| {
            s.gpa.free(n);
            return e;
        };
        return ticket;
    }

    fn push(s: *Service, j: Job) !void {
        s.lock.lock();
        defer s.lock.unlock();
        try s.jobs.append(s.gpa, j);
        s.jobs_cv.broadcast();
    }

    fn dropJob(s: *Service, j: *Job) void {
        s.gpa.free(j.text);
        if (j.held) |h| {
            j.held = null;
            return h.release(h.ctx, h.token);
        }
        s.gpa.free(j.body);
    }

    /// GPU thread: post an answer and wake the host.
    fn answer(s: *Service, ticket: u64, a: Answer) void {
        s.note(.g, .answer, ticket, 0);
        s.lock.lock();
        s.done.put(s.gpa, ticket, a) catch {
            var x = a;
            x.deinit(s.gpa);
        };
        s.answers_cv.broadcast();
        s.lock.unlock();
        s.opts.wake(s.opts.ctx, ticket);
    }
    /// A helper made a pipeline (`pipes.Pool.woken`).
    fn onMade(ctx: *anyopaque) void {
        const s: *Service = @ptrCast(@alignCast(ctx));
        s.lock.lock();
        s.made = true;
        s.jobs_cv.broadcast();
        s.lock.unlock();
    }

    /// A frame list with a gate waits for P's count of records: up to the records that sample a
    /// surface that the list writes (G, under the lock, at the head of the queue).
    fn gateOpen(s: *Service, j: *Job) bool {
        if (j.op != .frame_list or j.snap.all_seq == 0) return true;
        const g = s.present_gate orelse return true;
        const done = g.load(.acquire);
        if (done >= j.snap.all_seq) return true;
        const need = j.need orelse blk: {
            const n = s.gpu.gateNeed(j);
            j.need = n;
            break :blk n;
        };
        return done >= need;
    }

    fn threadMain(ctx: *anyopaque) void {
        const s: *Service = @ptrCast(@alignCast(ctx));
        // A round that could not run: the device lock was P's, or the first job waits for P. Then
        // G waits for a kick (`kicks` changes): P's count of records or the device lock changed.
        var deferred = false;
        var seen_kicks: u64 = 0;
        var lost_woken = false;
        while (true) {
            s.lock.lock();
            while (!s.gpu.stopping) {
                if (s.jobs.items.len > 0 and s.jobs.items[0].op == .stop) break;
                if (deferred) {
                    if (s.kicks != seen_kicks) break;
                } else if (s.jobs.items.len > 0 or s.made or !s.gpu.pool.idle()) break;
                // While a map is pending the thread polls every millisecond; it never waits on one
                // (wgpu-native gives no event to wait on).
                if (s.gpu.inflight.items.len > 0 or s.parked.items.len > 0) {
                    s.jobs_cv.timedWait(&s.lock, 1);
                    break;
                }
                s.jobs_cv.wait(&s.lock);
            }
            deferred = false;
            if (s.jobs.items.len > 0 and s.jobs.items[0].op == .stop) {
                var j = s.jobs.orderedRemove(0);
                s.lock.unlock();
                s.dropJob(&j);
                break;
            }
            if (s.jobs.items.len == 0 and s.gpu.stopping) {
                s.lock.unlock();
                break;
            }
            if (s.jobs.items.len > 0 and s.jobs.items[0].op == .sleep) {
                const j = s.jobs.orderedRemove(0);
                s.dev.dropWant();
                var left = j.w;
                while (left > 0) : (left -|= 5) s.jobs_cv.timedWait(&s.lock, 5);
                s.lock.unlock();
                continue;
            }
            if (s.jobs.items.len > 0 and s.jobs.items[0].op == .latch) {
                _ = s.jobs.orderedRemove(0);
                s.dev.dropWant();
                s.at_latch = true;
                while (!s.latch_open and !s.gpu.stopping) s.jobs_cv.wait(&s.lock);
                s.at_latch = false;
                s.lock.unlock();
                continue;
            }
            // Each round (a job, a poll, the parked jobs) holds the device locks that it needs; G
            // never waits for them. Only a frame list with `frame_scopes` off needs no `scope`.
            seen_kicks = s.kicks;
            // (A round with no job only polls the maps: no scope either.)
            const scopeless = s.parked.items.len == 0 and (s.jobs.items.len == 0 or (s.jobs.items[0].op == .frame_list and !s.gpu.frameScopes()));
            if (!s.dev.tryG(!scopeless)) {
                s.pipe.g_deferred += 1;
                s.lock.unlock();
                s.note(.g, .g_deferred, 0, 0);
                deferred = true;
                continue;
            }
            s.made = false;
            var job: ?Job = null;
            var gate_wait: ?u64 = null;
            if (s.jobs.items.len > 0) {
                const head = &s.jobs.items[0];
                if (s.gateOpen(head)) {
                    if (head.op == .frame_list and head.snap.all_seq > 0) {
                        if (s.present_gate) |g| if (g.load(.acquire) < head.snap.all_seq) {
                            s.pipe.gate_open_early += 1;
                        };
                    }
                    job = s.jobs.orderedRemove(0);
                } else {
                    deferred = true;
                    if (!head.gate_waited) {
                        head.gate_waited = true;
                        s.pipe.gate_waits += 1;
                        gate_wait = head.num;
                    }
                }
            }
            s.lock.unlock();
            if (gate_wait) |f| s.note(.g, .gate_wait, f, 0);
            var ran: ?u64 = null;
            if (job) |*j| {
                if (j.op == .frame_list) {
                    ran = j.num;
                    s.note(.g, .list_run, j.num, 0);
                }
                s.gpu.run(j);
                if (j.op == .frame_list) s.note(.g, .list_submit, j.num, 0);
                s.dropJob(j);
            }
            s.gpu.poll();
            s.gpu.unpark();
            s.gpu.settle();
            s.dev.unlockG();
            // After the poll: the arrivals of the list are out before the waiters wake.
            const lost = s.gpu.isLost() and !lost_woken;
            if (ran != null or lost) {
                s.lock.lock();
                if (ran) |f| s.frame_run = @max(s.frame_run, f);
                lost_woken = lost_woken or lost;
                s.pipe.frame_signals += 1;
                s.frame_cv.broadcast();
                s.lock.unlock();
            }
        }
        s.lock.lock();
        s.g_done = true;
        s.pipe.frame_signals += 1;
        s.frame_cv.broadcast();
        s.lock.unlock();
        s.dev.endG();
        s.gpu.deinit();
    }
};

// ------------------------------------------------------------------ threads and locks

// Zig 0.17 has no std.Thread.Mutex. On POSIX the GPU thread is a libc thread (`pthread_create`),
// as `wgpu-native` keeps thread state through libc; the functions are declared by name, as in
// `hostlib/locks.zig`, so a host that does not link libc in Zig (the Android engine) links them
// at its final link.
const windows = builtin.os.tag == .windows;

const posix = struct {
    const pthread_t = std.c.pthread_t;
    extern fn pthread_mutex_lock(m: *std.c.pthread_mutex_t) c_int;
    extern fn pthread_mutex_unlock(m: *std.c.pthread_mutex_t) c_int;
    extern fn pthread_cond_wait(cv: *std.c.pthread_cond_t, m: *std.c.pthread_mutex_t) c_int;
    extern fn pthread_cond_broadcast(cv: *std.c.pthread_cond_t) c_int;
    extern fn pthread_cond_timedwait(cv: *std.c.pthread_cond_t, m: *std.c.pthread_mutex_t, abs: *const std.c.timespec) c_int;
    extern fn clock_gettime(id: c_int, ts: *std.c.timespec) c_int;
    extern fn pthread_create(t: *pthread_t, attr: ?*const anyopaque, f: *const fn (?*anyopaque) callconv(.c) ?*anyopaque, arg: ?*anyopaque) c_int;
    extern fn pthread_join(t: pthread_t, ret: ?*?*anyopaque) c_int;
};

const win = struct {
    extern "kernel32" fn AcquireSRWLockExclusive(l: *?*anyopaque) callconv(.winapi) void;
    extern "kernel32" fn ReleaseSRWLockExclusive(l: *?*anyopaque) callconv(.winapi) void;
    extern "kernel32" fn SleepConditionVariableSRW(cv: *?*anyopaque, l: *?*anyopaque, ms: u32, flags: u32) callconv(.winapi) i32;
    extern "kernel32" fn WakeAllConditionVariable(cv: *?*anyopaque) callconv(.winapi) void;
    extern "kernel32" fn QueryPerformanceCounter(n: *i64) callconv(.winapi) i32;
    extern "kernel32" fn QueryPerformanceFrequency(f: *i64) callconv(.winapi) i32;
};

pub const Thread = if (windows) struct {
    t: std.Thread,
    pub fn spawn(comptime f: fn (*anyopaque) void, ctx: *anyopaque) !@This() {
        return .{ .t = try std.Thread.spawn(.{}, f, .{ctx}) };
    }
    pub fn join(t: @This()) void {
        t.t.join();
    }
} else struct {
    t: posix.pthread_t,
    pub fn spawn(comptime f: fn (*anyopaque) void, ctx: *anyopaque) !@This() {
        const entry = struct {
            fn entry(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
                f(arg.?);
                return null;
            }
        }.entry;
        var t: posix.pthread_t = undefined;
        // A secondary thread of Darwin has 512 KiB; the WGSL compiler of wgpu-native runs here.
        var attr: std.c.pthread_attr_t = undefined;
        const darwin = builtin.os.tag.isDarwin();
        if (darwin) {
            if (std.c.pthread_attr_init(&attr) != .SUCCESS) return error.ThreadSpawn;
            _ = std.c.pthread_attr_setstacksize(&attr, 8 * 1024 * 1024);
        }
        defer if (darwin) {
            _ = std.c.pthread_attr_destroy(&attr);
        };
        if (posix.pthread_create(&t, if (darwin) &attr else null, entry, ctx) != 0) return error.ThreadSpawn;
        return .{ .t = t };
    }
    pub fn join(t: @This()) void {
        _ = posix.pthread_join(t.t, null);
    }
};

pub const Lock = if (windows) struct {
    srw: ?*anyopaque = null,
    pub fn lock(l: *@This()) void {
        win.AcquireSRWLockExclusive(&l.srw);
    }
    pub fn unlock(l: *@This()) void {
        win.ReleaseSRWLockExclusive(&l.srw);
    }
} else struct {
    m: std.c.pthread_mutex_t = std.c.PTHREAD_MUTEX_INITIALIZER,
    pub fn lock(l: *@This()) void {
        _ = posix.pthread_mutex_lock(&l.m);
    }
    pub fn unlock(l: *@This()) void {
        _ = posix.pthread_mutex_unlock(&l.m);
    }
};

pub const Cond = if (windows) struct {
    cv: ?*anyopaque = null,
    pub fn wait(cv: *@This(), l: *Lock) void {
        _ = win.SleepConditionVariableSRW(&cv.cv, &l.srw, 0xFFFFFFFF, 0);
    }
    pub fn timedWait(cv: *@This(), l: *Lock, ms: u32) void {
        _ = win.SleepConditionVariableSRW(&cv.cv, &l.srw, ms, 0);
    }
    pub fn broadcast(cv: *@This()) void {
        win.WakeAllConditionVariable(&cv.cv);
    }
} else struct {
    cv: std.c.pthread_cond_t = .{},
    pub fn wait(cv: *@This(), l: *Lock) void {
        _ = posix.pthread_cond_wait(&cv.cv, &l.m);
    }
    pub fn timedWait(cv: *@This(), l: *Lock, ms: u32) void {
        var t: std.c.timespec = undefined;
        _ = posix.clock_gettime(0, &t); // CLOCK_REALTIME, the clock of the condition variable
        const ns = @as(u64, @intCast(t.nsec)) + @as(u64, ms) * std.time.ns_per_ms;
        t.sec += @intCast(ns / std.time.ns_per_s);
        t.nsec = @intCast(ns % std.time.ns_per_s);
        _ = posix.pthread_cond_timedwait(&cv.cv, &l.m, &t);
    }
    pub fn broadcast(cv: *@This()) void {
        _ = posix.pthread_cond_broadcast(&cv.cv);
    }
};

// ------------------------------------------------------------------ the device lock

/// The device locks of G and the present thread P (frame-pipelining.md 5): two locks under one
/// mutex.
///
/// | Lock | Why | P holds it around | G holds it |
/// | --- | --- | --- | --- |
/// | `scope` (ScopeLock) | the error scopes of a device are one stack for all threads. G has none since `Sink`; the lock is left from then | its create, write and encode calls and its submit | in every round but a frame list with `frame_scopes` off (P7) |
/// | `surface` (SurfaceLock) | `wgpuSurfaceConfigure` waits for the device to be idle, and wgpu-native aborts when another thread submits during that wait | configure (resize, Outdated, Lost), window add and remove, its teardown (with `scope`) | in every round |
///
/// On wgpu-core 30 (the pin v30.0.0-rb.1) acquire and present hold no device lock of wgpu-core
/// across the platform call, so P takes neither lock there: G encodes and submits frame f + 1
/// while P waits for an image or presents frame f (frame-pipelining.md step 7). G's waits for the
/// GPU go in slices (`waitPoll`), so a present does not wait for a whole fence wait of G. A host
/// with P gives G no native surface (DVUI: `no_screen`), so G never configures while P presents.
///
/// G only tries the locks at the start of a round (a job, a poll and the parked jobs) and defers
/// the round when P has one that it needs: G never blocks here, and a round that G wants goes
/// before P's next hold.
pub const DeviceLock = struct {
    m: Lock = .{},
    cv: Cond = .{},
    scope: Owner = .none,
    surface: Owner = .none,
    g_wants: bool = false,
    g_rounds: u64 = 0,
    g_ended: bool = false,

    pub const Owner = enum { none, g, p };
    pub const Which = enum { scope, surface, both };

    /// G: take `surface`, and `scope` when the round needs it; false when P has one
    /// of them (G wants a round then).
    fn tryG(d: *DeviceLock, need_scope: bool) bool {
        d.m.lock();
        defer d.m.unlock();
        if (d.surface != .none or (need_scope and d.scope != .none)) {
            d.g_wants = true;
            return false;
        }
        d.surface = .g;
        if (need_scope) d.scope = .g;
        d.g_wants = false;
        return true;
    }

    fn unlockG(d: *DeviceLock) void {
        d.m.lock();
        if (d.scope == .g) d.scope = .none;
        if (d.surface == .g) d.surface = .none;
        d.g_rounds += 1;
        d.cv.broadcast();
        d.m.unlock();
    }

    /// G runs a test sleep or latch first: P need not give it a round.
    fn dropWant(d: *DeviceLock) void {
        d.m.lock();
        d.g_wants = false;
        d.cv.broadcast();
        d.m.unlock();
    }

    /// G left its loop: it wants no round any more.
    fn endG(d: *DeviceLock) void {
        d.m.lock();
        d.g_wants = false;
        d.g_ended = true;
        d.cv.broadcast();
        d.m.unlock();
    }

    fn busy(d: *const DeviceLock, which: Which) bool {
        return switch (which) {
            .scope => d.scope != .none,
            .surface => d.surface != .none,
            .both => d.scope != .none or d.surface != .none,
        };
    }

    /// P: wait for `which`. When G waits for a lock (a round was deferred), G first gets one
    /// round: P waits on `cv` until `unlockG` counts that round. No timed steps. P never holds one
    /// lock while it waits for the other (it takes `both` at once).
    pub fn lockP(d: *DeviceLock, which: Which) void {
        d.m.lock();
        defer d.m.unlock();
        const round = d.g_rounds;
        while (d.busy(which) or (d.g_wants and !d.g_ended and d.g_rounds == round)) d.cv.wait(&d.m);
        if (which != .surface) d.scope = .p;
        if (which != .scope) d.surface = .p;
    }

    /// P: give `which` back; wake G when it waits for a lock.
    pub fn unlockP(d: *DeviceLock, which: Which, s: *Service) void {
        d.m.lock();
        if (which != .surface) d.scope = .none;
        if (which != .scope) d.surface = .none;
        const wants = d.g_wants;
        d.cv.broadcast();
        d.m.unlock();
        if (wants) s.kick();
    }
};

/// One thread at a time polls a device. Remove this lock when wgpu-core has gfx-rs/wgpu#9958
/// (https://github.com/gfx-rs/wgpu/pull/9958): version 30 panics when a timed wait of one thread ends
/// while another thread polls. Only the present thread of a window with no display waits for the GPU
/// beside G, so with a display nobody waits for this lock. It is held for one slice of `waitPoll`. The
/// callbacks of wgpu run under it and only set fields: they must not poll. A submit cleans up too, with
/// no lock: its own work is then in the queue, which is so not empty.
var poll_lock: Lock = .{};

fn devicePoll(device: c.WGPUDevice, wait: bool, idx: ?*const c.WGPUSubmissionIndex, timeout_ns: u64) c.WGPUNativePollStatus {
    poll_lock.lock();
    defer poll_lock.unlock();
    return lib.wgpuDevicePoll(device, @intFromBool(wait), idx, timeout_ns);
}

/// Polls each device of the instance too.
fn processEvents(instance: c.WGPUInstance) void {
    poll_lock.lock();
    defer poll_lock.unlock();
    lib.wgpuInstanceProcessEvents(instance);
}

/// A wait for the GPU in slices of `poll_slice_ns` (wgpu-native 30 `timeout_ns`). The fence wait of
/// a blocking `wgpuDevicePoll` holds the snatch lock of the device (read), and a present of P takes
/// it (write) for a short time: between two slices the lock is free, so a present never waits for
/// a whole GPU wait of another thread. `idx`: wait for that submission (null: all work). Gives up
/// after `max_poll_slices` slices; the caller checks its callbacks.
pub fn waitPoll(device: c.WGPUDevice, idx: ?*const c.WGPUSubmissionIndex) void {
    var n: u32 = 0;
    while (n < max_poll_slices) : (n += 1) {
        if (devicePoll(device, true, idx, poll_slice_ns) != c.WGPUNativePollStatus_Timeout) return;
    }
}

/// A test makes it shorter.
pub var poll_slice_ns: u64 = std.time.ns_per_ms;
const max_poll_slices = 10_000;

// ------------------------------------------------------------------ the GPU thread

const Pipeline = struct {
    p: c.WGPUComputePipeline,
    workgroup: u32,
    bindings: []table.Binding,
};

const Surface = struct {
    name: []u8,
    native: Native,
    wsurf: c.WGPUSurface = null,
    fake: ?*FakeSurface = null,
    format: c.WGPUTextureFormat = c.WGPUTextureFormat_BGRA8Unorm,
    configured: bool = false,
    /// The rgba8unorm texture that kernels write (6.6).
    storage: c.WGPUTexture = null,
    /// `none` surfaces: the offscreen screen.
    screen: c.WGPUTexture = null,
    w: u32,
    h: u32,
    /// Its handle id.
    id_hint: u32 = 0,
    /// Kind 133: render passes draw into `storage`, and no kernel binds it.
    target: bool = false,
    /// Of a `Target` surface: is the picture of `storage` on the screen? `listed`: the frame list
    /// that runs now drew it, and `presentListed` shows it.
    picture: enum { new, listed, shown } = .new,
    /// Changes each time `storage` is made again (the cache key, bindgroup-cache.md 4).
    gen: u32 = 0,

    /// It has a window to present to.
    fn windowed(sf: *const Surface) bool {
        return sf.wsurf != null or sf.fake != null;
    }
};

/// A render pipeline: its group layouts (explicit, for the dynamic offsets) and their slots.
const RenderPipeline = struct {
    p: c.WGPURenderPipeline,
    layouts: []c.WGPUBindGroupLayout,
    groups: [][]table.Slot,
};

/// `group` null: it named a texture of `follow!` that was made again, and one of its other
/// resources is gone.
const BindGroup = struct { group: c.WGPUBindGroup, dynamic: u32, recipe: ?*Recipe = null };

/// What makes a bind group again after a texture of `follow!` in it got a new size.
const Recipe = struct { layout: c.WGPUBindGroupLayout, slots: []table.Slot, bound: []table.Bound };

/// `gen`: a new one each time that the texture of a `follow!` is made again (the cache keys).
const Texture = struct {
    t: c.WGPUTexture,
    gen: u32 = 0,
    w: u32,
    h: u32,
    format: usize,
    usage: u64,
    mips: u32 = 1,
    layers: u32 = 1,
    samples: u32 = 1,
    dim: table.Dimension = .D2,
    follow: ?table.Follow = null,

    fn info(t: Texture) table.FormatInfo {
        return table.formats[t.format];
    }

    fn isDepth(t: Texture) bool {
        return t.info().px == 0;
    }

    /// The view that a kernel binds, with the declared dimension. The default dimension of
    /// wgpu-native depends on the count of layers: it is 2D for an array of one layer. WGSL has no
    /// storage cube, so a cube that a kernel writes is an array of its faces.
    fn kernelView(t: Texture) c.WGPUTextureViewDescriptor {
        var d = std.mem.zeroes(c.WGPUTextureViewDescriptor);
        d.mipLevelCount = c.WGPU_MIP_LEVEL_COUNT_UNDEFINED;
        d.arrayLayerCount = c.WGPU_ARRAY_LAYER_COUNT_UNDEFINED;
        d.dimension = switch (t.dim) {
            .D2 => c.WGPUTextureViewDimension_2D,
            .D2Array => c.WGPUTextureViewDimension_2DArray,
            .D3 => c.WGPUTextureViewDimension_3D,
            .Cube => if (t.usage & 2 != 0) c.WGPUTextureViewDimension_2DArray else if (t.layers > 1) c.WGPUTextureViewDimension_CubeArray else c.WGPUTextureViewDimension_Cube,
        };
        return d;
    }
};

const Obj = union(enum) {
    buffer: struct { b: c.WGPUBuffer, len: u64, indirect: bool },
    texture: Texture,
    surface: *Surface,
    pipeline: Pipeline,
    sampler: c.WGPUSampler,
    render: RenderPipeline,
    group: BindGroup,
};

/// A host element that is laid out, with or without a surface handle yet.
/// `away`: the system took its window, and the element stays.
const Known = struct { native: Native, w: u32, h: u32, id: ?u32 = null, away: bool = false };

/// A wait for a host event: 128 and 133 for a name (`id` the reserved number), 129 for another size of a surface, 130 for a window.
const Waiter = struct { ticket: u64, kind: u32, name: []u8 = &.{}, id: u32 = 0, w: u32 = 0, h: u32 = 0 };

/// A staging buffer that holds the `ReadBuffer` bytes of one submission.
/// `done` and `ok` are atomic: the map callback runs on the thread that polls or submits, G or P.
const Slab = struct { buf: c.WGPUBuffer = null, cap: u64 = 0, used: bool = false, done: std.atomic.Value(bool) = .init(false), ok: std.atomic.Value(bool) = .init(false) };

/// The ring of slabs grows to this many.
const max_slabs = 8;

/// One `ReadBuffer`: `at` its place in the slab; a `status` other than 200 has no bytes.
/// `times`: a `TimeSections`, whose bytes come from the timestamps of the batch (`Spans`).
const Pending = struct { tag: u32, stamp: u64, len: u32, status: u16 = 200, at: u64 = 0, times: bool = false };

/// The timestamps of the passes of a timed list: a start and an end each, at `at` of its slab.
/// `sections`: the section of each pass (owned).
const Spans = struct { at: u64 = 0, sections: []u32 = &.{} };

/// The reads of one command list, in the order of the lists. `ticket` 0: a frame list, else the
/// ticket of a kind 136 or 125 (no reads). No slab: nothing to wait for. `sent`: a list of
/// `Gpu.send!`, whose answer goes to its `Sent`. `submit_ns`: the clock at its submit.
/// `timed`: the last `time_bytes` of the slab are the list's timestamps.
/// `raw`: a kind 126, whose answer is the first `raw` bytes of the slab.
const Batch = struct { slab: ?u8 = null, ticket: u64 = 0, frame: u64 = 0, dropped: bool = false, lost: bool = false, sent: bool = false, timed: bool = false, used: u64 = 0, submit_ns: u64 = 0, reads: []Pending = &.{}, spans: Spans = .{}, raw: ?u64 = null };

/// A slab bigger than this goes after a kind 126 that needed it (a big read does not stay).
const max_kept_slab = 16 * 1024 * 1024;

/// The staging ring of the payloads of command lists (perf-010 P5, as wgpu's `StagingBelt`): a
/// list copies its `WriteBuffer` and `WriteTexture` bytes once, into a mapped chunk, and its
/// copy commands read them from there. A chunk is unmapped for the submission and mapped again
/// after it (`wgpuBufferMapAsync`); its map callback says that the GPU is done with it, and only
/// then can a later list take it. With frames in flight two or three chunks are in use.
const Chunk = struct {
    buf: c.WGPUBuffer = null,
    cap: u64 = 0,
    /// The mapped range while the chunk is free; null while it is in a submission or its map is
    /// pending.
    ptr: ?[*]u8 = null,
    /// A map after a submission is pending.
    pending: bool = false,
    done: std.atomic.Value(bool) = .init(false),
    ok: std.atomic.Value(bool) = .init(false),
};
const max_chunks = 4;
const min_chunk = 64 * 1024;
/// A chunk larger than this is not kept after its submission.
const max_kept_chunk = 16 * 1024 * 1024;

/// A payload that goes through the queue (no free chunk): written after the checks of the
/// list, just before its submission (`flushQueued`).
const Queued = union(enum) {
    buffer: struct { to: c.WGPUBuffer, at: u64, data: []const u8 },
    texture: struct { to: c.WGPUTexelCopyTextureInfo, size: c.WGPUExtent3D, bytes_per_row: u32, rows: u32, data: []const u8 },
};

/// The bytes of the two timestamps of a sent list.
const time_bytes = 16;

/// The queries of the GPU time of a sent list: a timestamp at its start and one at its end,
/// resolved and copied into the slab behind its reads. One set serves every list: the lists run in
/// the order of the queue.
const Times = struct { set: c.WGPUQuerySet, resolved: c.WGPUBuffer, passes: u32 = 1 };

/// The passes of one list that `TimeSections` can time (a query set has 4096 queries at most). The
/// time of a later pass is left out.
const max_timed = 2048;

/// The time of a list, and whether the GPU's timestamps gave it.
const Busy = struct { ns: u64, exact: bool };

/// A list of `Gpu.send!` (design 5.3): it belongs to the task scope `scope` until a kind 138 of
/// that scope takes its answer or the scope ends. `id` is the ticket of its kind 136.
const Sent = struct {
    id: u64,
    scope: u64,
    /// The list has a `ReadBuffer` record: the 64-ticket limit does not drop it.
    reads: bool,
    done: bool = false,
    /// Once `done`: readbacks and "BUSY_NS\tEXACT", or the error of the list.
    answer: Answer = .{ .status = 0 },
    /// The ticket of a kind 138 that waits for it, else 0.
    waiter: u64 = 0,
};

/// A task keeps at most this many finished sent lists that it did not wait for (design 5.3 rule 7).
pub const max_sent_done = 64;

/// The most lists of one task in flight that `ahead` allows (`Gpu.send!` clamps to 1 to 4).
const max_ahead = 4;

/// Why a list does not run.
const Fail = struct {
    status: u16,
    index: u32,
    buf: [256]u8 = undefined,
    len: usize = 0,

    fn text(f: *const Fail) []const u8 {
        return f.buf[0..f.len];
    }
};

fn failed(status: u16, index: u32, comptime fmt: []const u8, args: anytype) Fail {
    var f: Fail = .{ .status = status, .index = index };
    f.len = if (std.fmt.bufPrint(&f.buf, fmt, args)) |t| t.len else |_| f.buf.len;
    return f;
}

/// The errors of the calls between `open` and `close` on one thread: wgpu-native calls the
/// uncaptured-error callback in the call that failed. An error scope would not do: a device has one stack
/// of them for all threads, so a scope of G would take the error of a helper (pipes.zig). Sinks nest.
pub const Sink = struct {
    hit: bool = false,
    oom: bool = false,
    buf: [1024]u8 = undefined,
    len: usize = 0,
    up: ?*Sink = null,

    pub fn open(k: *Sink) void {
        k.* = .{ .up = sink_now };
        sink_now = k;
    }

    pub fn close(k: *Sink) void {
        sink_now = k.up;
    }

    /// 8 (out of memory) or 9 with the first message; null: no error.
    pub fn answer(k: *const Sink, gpa: std.mem.Allocator) ?Answer {
        if (!k.hit) return null;
        return textAnswerOf(gpa, if (k.oom) 8 else 9, "{s}", .{k.buf[0..k.len]});
    }
};

threadlocal var sink_now: ?*Sink = null;

fn textAnswerOf(gpa: std.mem.Allocator, status: u16, comptime fmt: []const u8, args: anytype) Answer {
    const t = std.fmt.allocPrint(gpa, fmt, args) catch return .{ .status = status };
    return .{ .status = status, .text = t };
}

fn dropRender(gpa: std.mem.Allocator, x: RenderPipeline) void {
    if (x.p != null) lib.wgpuRenderPipelineRelease(x.p);
    for (x.layouts) |l| if (l != null) lib.wgpuBindGroupLayoutRelease(l);
    for (x.groups) |slots| gpa.free(slots);
    gpa.free(x.layouts);
    gpa.free(x.groups);
}

fn dropCompute(gpa: std.mem.Allocator, x: Pipeline) void {
    lib.wgpuComputePipelineRelease(x.p);
    gpa.free(x.bindings);
}

/// On any thread. Its errors are in its answer.
fn makeCompute(gpa: std.mem.Allocator, device: c.WGPUDevice, saved: ?*Saved, layout: table.Layout, source: []const u8) !union(enum) { ok: Pipeline, err: Answer } {
    var wgsl = std.mem.zeroes(c.WGPUShaderSourceWGSL);
    wgsl.chain.sType = c.WGPUSType_ShaderSourceWGSL;
    wgsl.code = view(source);
    var md = std.mem.zeroes(c.WGPUShaderModuleDescriptor);
    md.nextInChain = @ptrCast(&wgsl);
    const bindings = try gpa.dupe(table.Binding, layout.bindings);
    var sink: Sink = undefined;
    sink.open();
    defer sink.close();
    const module = lib.wgpuDeviceCreateShaderModule(device, &md);
    var pd = std.mem.zeroes(c.WGPUComputePipelineDescriptor);
    pd.compute.module = module;
    pd.compute.entryPoint = view(layout.entry);
    var extras = std.mem.zeroes(c.WGPUComputePipelineDescriptorExtras);
    extras.chain.sType = c.WGPUSType_ComputePipelineDescriptorExtras;
    // wgpu-native leaves workgroup memory as it is without this. WGSL and browsers start it at zero.
    extras.zeroInitializeWorkgroupMemory = 1;
    pd.nextInChain = @ptrCast(&extras);
    if (saved) |v| {
        extras.cache = v.cache;
        v.share.enter();
    }
    const p = lib.wgpuDeviceCreateComputePipeline(device, &pd);
    if (saved) |v| {
        v.share.leave();
        v.note();
    }
    if (module != null) lib.wgpuShaderModuleRelease(module);
    const wrong = sink.answer(gpa) orelse if (p == null) textAnswerOf(gpa, 9, "no pipeline for entry {s}", .{layout.entry}) else null;
    if (wrong) |err| {
        gpa.free(bindings);
        if (p != null) lib.wgpuComputePipelineRelease(p);
        return .{ .err = err };
    }
    return .{ .ok = .{ .p = p, .workgroup = layout.workgroup, .bindings = bindings } };
}

/// On any thread. Its errors are in its answer.
fn makeRender(gpa: std.mem.Allocator, device: c.WGPUDevice, saved: ?*Saved, arena: std.mem.Allocator, shape: table.Shape, source: []const u8) !union(enum) { ok: RenderPipeline, err: Answer } {
    var x: RenderPipeline = .{ .p = null, .layouts = &.{}, .groups = &.{} };
    errdefer dropRender(gpa, x);
    x.layouts = try gpa.alloc(c.WGPUBindGroupLayout, shape.groups.len);
    @memset(x.layouts, null);
    x.groups = try gpa.alloc([]table.Slot, shape.groups.len);
    for (x.groups) |*slots| slots.* = &.{};
    for (x.groups, shape.groups) |*to, from| to.* = try gpa.dupe(table.Slot, from);

    const buffers = try arena.alloc(c.WGPUVertexBufferLayout, shape.buffers.len);
    for (buffers, shape.buffers) |*to, from| {
        const attributes = try arena.alloc(c.WGPUVertexAttribute, from.attributes.len);
        for (attributes, from.attributes) |*a, b| {
            a.* = std.mem.zeroes(c.WGPUVertexAttribute);
            a.shaderLocation = b.location;
            a.offset = b.offset;
            a.format = switch (b.format) {
                .F32 => c.WGPUVertexFormat_Float32,
                .F32x2 => c.WGPUVertexFormat_Float32x2,
                .F32x3 => c.WGPUVertexFormat_Float32x3,
                .F32x4 => c.WGPUVertexFormat_Float32x4,
                .U32 => c.WGPUVertexFormat_Uint32,
                .U8x4 => c.WGPUVertexFormat_Uint8x4,
                .U8x4Norm => c.WGPUVertexFormat_Unorm8x4,
                .U16x2 => c.WGPUVertexFormat_Uint16x2,
                .U16x2Norm => c.WGPUVertexFormat_Unorm16x2,
                .I16x2Norm => c.WGPUVertexFormat_Snorm16x2,
                .I16x4Norm => c.WGPUVertexFormat_Snorm16x4,
            };
        }
        to.* = std.mem.zeroes(c.WGPUVertexBufferLayout);
        to.arrayStride = from.stride;
        to.stepMode = if (from.instanced) c.WGPUVertexStepMode_Instance else c.WGPUVertexStepMode_Vertex;
        to.attributeCount = attributes.len;
        to.attributes = attributes.ptr;
    }
    const targets = try arena.alloc(c.WGPUColorTargetState, shape.targets.len);
    const blends = try arena.alloc(c.WGPUBlendState, shape.targets.len);
    for (targets, blends, shape.targets) |*to, *blend, from| {
        to.* = std.mem.zeroes(c.WGPUColorTargetState);
        to.format = switch (from.format) {
            .Screen, .Rgba8 => c.WGPUTextureFormat_RGBA8Unorm,
            .Rgba8Srgb => c.WGPUTextureFormat_RGBA8UnormSrgb,
            .Rgba16Float => c.WGPUTextureFormat_RGBA16Float,
            .Rg11b10Float => c.WGPUTextureFormat_RG11B10Ufloat,
        };
        to.writeMask = c.WGPUColorWriteMask_All;
        if (from.blend != .Replace) {
            blend.* = Gpu.blendOf(from.blend);
            to.blend = blend;
        }
    }

    var sink: Sink = undefined;
    sink.open();
    defer sink.close();
    var wgsl = std.mem.zeroes(c.WGPUShaderSourceWGSL);
    wgsl.chain.sType = c.WGPUSType_ShaderSourceWGSL;
    wgsl.code = view(source);
    var md = std.mem.zeroes(c.WGPUShaderModuleDescriptor);
    md.nextInChain = @ptrCast(&wgsl);
    const module = lib.wgpuDeviceCreateShaderModule(device, &md);
    for (x.layouts, x.groups) |*layout, slots| {
        const entries = arena.alloc(c.WGPUBindGroupLayoutEntry, slots.len) catch {
            if (module != null) lib.wgpuShaderModuleRelease(module);
            return error.OutOfMemory;
        };
        for (entries, slots) |*e, slot| e.* = Gpu.layoutEntry(slot);
        var bd = std.mem.zeroes(c.WGPUBindGroupLayoutDescriptor);
        bd.entryCount = entries.len;
        bd.entries = entries.ptr;
        layout.* = lib.wgpuDeviceCreateBindGroupLayout(device, &bd);
    }
    var ld = std.mem.zeroes(c.WGPUPipelineLayoutDescriptor);
    ld.bindGroupLayoutCount = x.layouts.len;
    ld.bindGroupLayouts = x.layouts.ptr;
    const layout = lib.wgpuDeviceCreatePipelineLayout(device, &ld);

    var frag = std.mem.zeroes(c.WGPUFragmentState);
    frag.module = module;
    frag.entryPoint = view(shape.fragment);
    frag.targetCount = targets.len;
    frag.targets = targets.ptr;
    var depth = std.mem.zeroes(c.WGPUDepthStencilState);
    var d = std.mem.zeroes(c.WGPURenderPipelineDescriptor);
    d.layout = layout;
    d.vertex.module = module;
    d.vertex.entryPoint = view(shape.vertex);
    d.vertex.bufferCount = buffers.len;
    d.vertex.buffers = buffers.ptr;
    d.primitive.topology = switch (shape.topology) {
        .Triangles => c.WGPUPrimitiveTopology_TriangleList,
        .TriangleStrip => c.WGPUPrimitiveTopology_TriangleStrip,
        .Lines => c.WGPUPrimitiveTopology_LineList,
        .Points => c.WGPUPrimitiveTopology_PointList,
    };
    d.primitive.cullMode = switch (shape.cull) {
        .None => c.WGPUCullMode_None,
        .Back => c.WGPUCullMode_Back,
        .Front => c.WGPUCullMode_Front,
    };
    if (shape.depth) |z| {
        depth.format = c.WGPUTextureFormat_Depth32Float;
        depth.depthWriteEnabled = if (z.write) c.WGPUOptionalBool_True else c.WGPUOptionalBool_False;
        depth.depthCompare = Gpu.compareOf(z.compare);
        depth.depthBias = shape.bias.constant;
        depth.depthBiasSlopeScale = shape.bias.slope;
        d.depthStencil = &depth;
    }
    d.multisample.count = shape.samples;
    d.multisample.mask = 0xFFFFFFFF;
    if (shape.fragment.len > 0) d.fragment = &frag;
    var extras = std.mem.zeroes(c.WGPURenderPipelineDescriptorExtras);
    if (saved) |v| {
        extras.chain.sType = c.WGPUSType_RenderPipelineDescriptorExtras;
        extras.cache = v.cache;
        d.nextInChain = @ptrCast(&extras);
        v.share.enter();
    }
    x.p = lib.wgpuDeviceCreateRenderPipeline(device, &d);
    if (saved) |v| {
        v.share.leave();
        v.note();
    }
    if (layout != null) lib.wgpuPipelineLayoutRelease(layout);
    if (module != null) lib.wgpuShaderModuleRelease(module);
    if (sink.answer(gpa)) |err| {
        dropRender(gpa, x);
        return .{ .err = err };
    }
    if (x.p == null) {
        dropRender(gpa, x);
        return .{ .err = textAnswerOf(gpa, 9, "no render pipeline", .{}) };
    }
    return .{ .ok = x };
}

/// The pipeline cache of the driver, and its saver thread, which writes the file 1 s after the last new
/// pipeline (pipe_file.zig).
const Saved = struct {
    cache: c.WGPUPipelineCache,
    file: pipe_file.File,
    share: pipe_file.Share = .{},
    m: Lock = .{},
    cv: Cond = .{},
    /// Pipelines that were made.
    made: u64 = 0,
    stopping: bool = false,
    saver: ?Thread = null,

    fn open(gpa: std.mem.Allocator, device: c.WGPUDevice, folder: []const u8, key: u64) ?*Saved {
        const v = gpa.create(Saved) catch return null;
        v.* = .{ .cache = null, .file = .{ .gpa = gpa, .folder = gpa.dupe(u8, folder) catch {
            gpa.destroy(v);
            return null;
        }, .key = key } };
        const data = v.file.read();
        defer if (data) |x| gpa.free(x);
        var d = std.mem.zeroes(c.WGPUPipelineCacheDescriptor);
        if (data) |x| {
            d.data = x.ptr;
            d.dataSize = x.len;
        }
        // Data that the driver refuses gives an empty cache.
        d.fallback = 1;
        var sink: Sink = undefined;
        sink.open();
        defer sink.close();
        v.cache = lib.wgpuDeviceCreatePipelineCache(device, &d);
        if (sink.hit or v.cache == null) {
            v.close();
            return null;
        }
        return v;
    }

    /// Any thread that made a pipeline.
    fn note(v: *Saved) void {
        v.m.lock();
        defer v.m.unlock();
        v.made += 1;
        v.cv.broadcast();
        if (v.saver == null) v.saver = Thread.spawn(run, v) catch null;
    }

    fn run(ctx: *anyopaque) void {
        const v: *Saved = @ptrCast(@alignCast(ctx));
        var kept: u64 = 0;
        v.m.lock();
        defer v.m.unlock();
        while (true) {
            while (v.made == kept and !v.stopping) v.cv.wait(&v.m);
            if (v.made == kept) return;
            while (!v.stopping) {
                const before = v.made;
                v.cv.timedWait(&v.m, 1000);
                if (v.made == before) break;
            }
            kept = v.made;
            v.m.unlock();
            defer v.m.lock();
            const data = v.take() orelse continue;
            defer v.file.gpa.free(data);
            v.file.write(data);
        }
    }

    fn take(v: *Saved) ?[]u8 {
        v.share.enterAlone();
        defer v.share.leaveAlone();
        const n = lib.wgpuPipelineCacheGetData(v.cache, null);
        if (n > pipe_file.most) return v.file.gpa.alloc(u8, 0) catch null;
        const data = v.file.gpa.alloc(u8, n) catch return null;
        _ = lib.wgpuPipelineCacheGetData(v.cache, data.ptr);
        return data;
    }

    /// With no helper at work.
    fn close(v: *Saved) void {
        v.m.lock();
        v.stopping = true;
        v.cv.broadcast();
        v.m.unlock();
        if (v.saver) |t| t.join() else v.file.giveBack();
        if (v.cache != null) lib.wgpuPipelineCacheRelease(v.cache);
        v.file.gpa.free(v.file.folder);
        v.file.gpa.destroy(v);
    }
};

/// One pipeline to make. Its strings are parts of `key`.
const Make = struct {
    gpa: std.mem.Allocator,
    device: c.WGPUDevice,
    saved: ?*Saved,
    arena: std.heap.ArenaAllocator,
    key: []u8,
    source: []const u8,
    what: union(enum) { render: table.Shape, compute: table.Layout },
    /// The reserved number of the handle.
    id: u32,
    /// The requests that wait for it (G only).
    users: u32 = 0,
    /// The helper wrote `result`.
    done: std.atomic.Value(bool) = .init(false),
    /// `id`: it is in the handle table, which has the key.
    result: union(enum) { none, render: RenderPipeline, compute: Pipeline, id: u32, err: Answer } = .none,

    fn work(m: *Make) void {
        m.result = switch (m.what) {
            .render => |shape| if (makeRender(m.gpa, m.device, m.saved, m.arena.allocator(), shape, m.source)) |r| switch (r) {
                .ok => |x| .{ .render = x },
                .err => |a| .{ .err = a },
            } else |_| .{ .err = .{ .status = 8 } },
            .compute => |layout| if (makeCompute(m.gpa, m.device, m.saved, layout, m.source)) |r| switch (r) {
                .ok => |x| .{ .compute = x },
                .err => |a| .{ .err = a },
            } else |_| .{ .err = .{ .status = 8 } },
        };
        m.done.store(true, .release);
    }

    fn deinit(m: *Make) void {
        switch (m.result) {
            .render => |x| dropRender(m.gpa, x),
            .compute => |x| dropCompute(m.gpa, x),
            .err => |*a| a.deinit(m.gpa),
            .none, .id => {},
        }
        if (m.result != .id) m.gpa.free(m.key);
        m.arena.deinit();
        m.gpa.destroy(m);
    }
};

/// A request of kind 134, or 121 (`one`), that waits: what it has for each shape, in order. The first error is the
/// last part, and it is the answer when everything before it was made.
const Ask = struct {
    ticket: u64,
    /// The answer has the handle in `num`, not in `body`.
    one: bool = false,
    parts: std.ArrayList(Part) = .empty,

    const Part = union(enum) { id: u32, make: *Make, err: Answer };

    fn ready(a: Ask) bool {
        for (a.parts.items) |x| switch (x) {
            .make => |m| {
                if (!m.done.load(.acquire)) return false;
                // Nothing after an error counts.
                if (m.result == .err) return true;
            },
            else => {},
        };
        return true;
    }
};

/// What `check` finds for `encode`, so `encode` walks the list once (perf-010 P11).
const Plan = struct {
    last_read: ?u32 = null,
    last_work: u32 = 0,
    /// The bytes of the upload buffer (or staging chunk) that the list fills.
    upload: u64 = 0,
    /// The first record that may use a resource on the GPU (not a write, `Nothing` or `Post`):
    /// a write before it may go straight to its destination through the queue.
    first_use: u32 = std.math.maxInt(u32),
    /// The list has a `TimeSections`.
    timed: bool = false,
    /// The sections of the list, and the most passes that `encode` can open for it.
    sections: u32 = 0,
    passes: u32 = 0,
};

const Gpu = struct {
    s: *Service,
    slabs: [max_slabs]Slab = @splat(.{}),
    inflight: std.ArrayList(Batch) = .empty,
    /// The sent lists that no task waited for yet, in send order.
    sent: std.ArrayList(Sent) = .empty,
    /// Null on a device with no timestamps.
    times: ?Times = null,
    /// The queries of `TimeSections`, made for the first list that has one.
    section_times: ?Times = null,
    features: table.Features = .{},
    /// The clock when the last batch with a slab was found finished (`busy_ns`, design 6).
    last_end_ns: u64 = 0,
    /// The payloads of a list that found no free chunk, for its copy commands (written through
    /// the queue).
    upload: c.WGPUBuffer = null,
    upload_cap: u64 = 0,
    /// The staging ring (`Chunk`).
    chunks: [max_chunks]Chunk = @splat(.{}),
    /// The payloads of the list that runs now that go through the queue.
    queued: std.ArrayList(Queued) = .empty,
    /// Arrivals or reports were added since the last wake.
    news: bool = false,
    hold: bool = false,
    lost_done: bool = false,
    framed: bool = false,
    stopping: bool = false,
    opened: bool = false,
    /// Set when the device could not be made: the answer of every kind.
    fail: ?struct { status: u16, text: []const u8 } = null,
    fail_buf: [512]u8 = undefined,
    fail_step: @FieldType(OpenFail, "step") = .adapter,
    fail_what: [256]u8 = undefined,
    fail_what_len: usize = 0,
    /// Set by the device-lost callback, which may run on P.
    lost: std.atomic.Value(bool) = .init(false),
    lost_claim: std.atomic.Value(bool) = .init(false),
    lost_buf: [256]u8 = undefined,
    lost_len: usize = 0,
    instance: c.WGPUInstance = null,
    adapter: c.WGPUAdapter = null,
    device: c.WGPUDevice = null,
    queue: c.WGPUQueue = null,
    limits: c.WGPULimits = std.mem.zeroes(c.WGPULimits),
    backend: c.WGPUBackendType = c.WGPUBackendType_Undefined,
    /// The display that the instance has.
    display: ?Display = null,
    why_buf: [256]u8 = undefined,
    why_len: usize = 0,
    adapter_text: [256]u8 = undefined,
    adapter_len: usize = 0,
    handles: table.Table(Obj) = undefined,
    /// The bind groups of dispatches and the views of textures (bindgroup-cache.md).
    cache: bindcache.Cache(c.WGPUBindGroup, c.WGPUTextureView) = undefined,
    /// The generation counter of the cache keys.
    gen: u32 = 0,
    /// A frame list with `frame_scopes` off: the errors while G encoded and submitted it.
    sink: Sink = .{},
    /// The sinks of `push` and `pop`.
    sinks: [4]Sink = undefined,
    depth: usize = 0,
    pool: pipes.Pool(Make, Make.work) = undefined,
    saved: ?*Saved = null,
    /// The pipelines that a helper has or that wait for one, and the requests that wait for them.
    makes: std.ArrayList(*Make) = .empty,
    asks: std.ArrayList(Ask) = .empty,
    /// The counts of the list that runs now.
    made_now: u32 = 0,
    dispatched_now: u32 = 0,
    copied_now: u64 = 0,
    payload_now: u64 = 0,
    chunks_made_now: u32 = 0,
    ring_miss_now: bool = false,
    /// The wait for the window in the frame list that runs.
    acquire_ns: u64 = 0,
    /// The last list went to the GPU, and the submission found no error.
    submitted_now: bool = false,
    known: std.StringHashMapUnmanaged(Known) = .empty,
    waiters: std.ArrayList(Waiter) = .empty,
    blit: ?struct { module: c.WGPUShaderModule, pipes: [4]?struct { format: c.WGPUTextureFormat, p: c.WGPURenderPipeline } } = null,

    fn init(s: *Service) Gpu {
        var g: Gpu = .{ .s = s };
        g.handles = table.Table(Obj).init(s.gpa, releaseObj, null);
        g.cache = .init(s.gpa, releaseGroup, releaseView);
        g.pool = .{ .gpa = s.gpa, .woken = Service.onMade, .ctx = s };
        return g;
    }

    fn releaseGroup(x: c.WGPUBindGroup) void {
        lib.wgpuBindGroupRelease(x);
    }

    fn releaseView(x: c.WGPUTextureView) void {
        lib.wgpuTextureViewRelease(x);
    }

    fn nextGen(g: *Gpu) u32 {
        // The high bit is for `attachmentView`.
        g.gen = (g.gen + 1) & std.math.maxInt(u31);
        if (g.gen == 0) g.gen = 1;
        return g.gen;
    }

    /// The storage texture of `sf` is made again or dropped: keys with the old one never match,
    /// and what the cache holds of it goes.
    fn renewed(g: *Gpu, sf: *Surface) void {
        sf.gen = g.nextGen();
        if (sf.id_hint != 0) g.cache.evictId(sf.id_hint);
    }

    /// The default view of a texture or a surface's storage, kept in the cache. Null when it
    /// cannot be made. `owned`: the caller releases it (the cache did not keep it).
    fn viewOf(g: *Gpu, id: u32, gen: u32, tex: c.WGPUTexture, owned: *bool) c.WGPUTextureView {
        return g.viewWith(id, gen, tex, null, owned);
    }

    /// The view that a pass draws into: level 0 of layer 0.
    fn attachmentView(g: *Gpu, a: Attached, owned: *bool) c.WGPUTextureView {
        if (!a.part) return g.viewOf(a.id, a.gen, a.tex, owned);
        var d = std.mem.zeroes(c.WGPUTextureViewDescriptor);
        d.dimension = c.WGPUTextureViewDimension_2D;
        d.mipLevelCount = 1;
        d.arrayLayerCount = 1;
        // Its own key: the default view has all levels and layers.
        return g.viewWith(a.id, a.gen | 1 << 31, a.tex, &d, owned);
    }

    fn viewWith(g: *Gpu, id: u32, gen: u32, tex: c.WGPUTexture, d: ?*const c.WGPUTextureViewDescriptor, owned: *bool) c.WGPUTextureView {
        owned.* = false;
        if (g.cache.view(id, gen)) |v| return v;
        const v = lib.wgpuTextureCreateView(tex, d);
        if (v == null) return null;
        owned.* = !g.cache.putView(id, gen, v);
        return v;
    }

    fn deinit(g: *Gpu) void {
        g.pool.stop();
        if (g.saved) |v| v.close();
        for (g.asks.items) |a| g.dropAsk(a);
        g.asks.deinit(g.s.gpa);
        for (g.makes.items) |m| m.deinit();
        g.makes.deinit(g.s.gpa);
        // A map that is pending calls back into `slabs`: wait for it.
        for (&g.slabs) |*sl| if (sl.used and !sl.done.load(.acquire) and g.device != null) {
            _ = devicePoll(g.device, true, null, 0);
            processEvents(g.instance);
        };
        g.dropSlabs();
        g.dropChunks(true);
        g.queued.deinit(g.s.gpa);
        for (g.inflight.items) |b| g.freeBatch(b);
        g.inflight.deinit(g.s.gpa);
        for (g.sent.items) |*x| x.answer.deinit(g.s.gpa);
        g.sent.deinit(g.s.gpa);
        if (g.upload != null) lib.wgpuBufferRelease(g.upload);
        if (g.times) |t| dropTimes(t);
        if (g.section_times) |t| dropTimes(t);
        g.handles.ctx = g;
        g.handles.deinit();
        // The table's references (the surfaces went with the handles).
        g.s.canvas_m.lock();
        var ct = g.s.canvas_tab.valueIterator();
        while (ct.next()) |x| lib.wgpuTextureRelease(x.*);
        g.s.canvas_tab.deinit(g.s.gpa);
        g.s.canvas_tab = .empty;
        g.s.canvas_m.unlock();
        g.cache.deinit();
        var it = g.known.iterator();
        while (it.next()) |e| g.s.gpa.free(e.key_ptr.*);
        g.known.deinit(g.s.gpa);
        for (g.waiters.items) |w| g.s.gpa.free(w.name);
        g.waiters.deinit(g.s.gpa);
        if (g.blit) |b| {
            for (b.pipes) |p| if (p) |x| lib.wgpuRenderPipelineRelease(x.p);
            lib.wgpuShaderModuleRelease(b.module);
        }
        if (g.queue != null) lib.wgpuQueueRelease(g.queue);
        if (g.device != null) lib.wgpuDeviceRelease(g.device);
        if (g.adapter != null) lib.wgpuAdapterRelease(g.adapter);
        if (g.instance != null) lib.wgpuInstanceRelease(g.instance);
    }

    fn releaseObj(ctx: ?*anyopaque, _: table.Kind, id: u32, obj: *Obj) void {
        const g: *Gpu = @ptrCast(@alignCast(ctx.?));
        // Before the object goes: a bind group or a view of it must not outlive it.
        g.cache.evictId(id);
        switch (obj.*) {
            .buffer => |b| {
                lib.wgpuBufferDestroy(b.b);
                lib.wgpuBufferRelease(b.b);
            },
            .texture => |t| {
                lib.wgpuTextureDestroy(t.t);
                lib.wgpuTextureRelease(t.t);
            },
            .pipeline => |p| {
                dropCompute(g.s.gpa, p);
            },
            .sampler => |x| lib.wgpuSamplerRelease(x),
            .render => |x| dropRender(g.s.gpa, x),
            .group => |x| {
                if (x.group != null) lib.wgpuBindGroupRelease(x.group);
                if (x.recipe) |r| g.dropRecipe(r);
            },
            .surface => |sf| {
                if (g.known.getPtr(sf.name)) |k| k.id = null;
                g.dropSurfaceTextures(sf);
                if (sf.wsurf != null) {
                    if (sf.configured) lib.wgpuSurfaceUnconfigure(sf.wsurf);
                    lib.wgpuSurfaceRelease(sf.wsurf);
                }
                // Waits of 129 and 130 on this surface answer 9 (stale).
                var i: usize = g.waiters.items.len;
                while (i > 0) {
                    i -= 1;
                    const w = g.waiters.items[i];
                    if ((w.kind == 129 or w.kind == 130) and w.id == sf.id_hint) {
                        _ = g.waiters.orderedRemove(i);
                        g.s.answer(w.ticket, g.textAnswer(9, "stale surface {d}", .{w.id}));
                    }
                }
                g.s.gpa.free(sf.name);
                g.s.gpa.destroy(sf);
            },
        }
    }

    fn run(g: *Gpu, j: *Job) void {
        g.handles.ctx = g;
        switch (j.op) {
            .stop => {},
            .free => _ = g.handles.free(j.num),
            .end_scope => {
                g.endSent(j.scope);
                _ = g.handles.sweep(.{ .task = j.scope });
            },
            .cancel => {
                for (g.waiters.items, 0..) |w, i| if (w.ticket == j.ticket) {
                    _ = g.waiters.orderedRemove(i);
                    g.s.gpa.free(w.name);
                    g.s.answer(j.ticket, .{ .status = 2 });
                    break;
                };
                // A sent list stays: its send answered, and its task may still wait for it.
                for (g.inflight.items) |*b| if (b.ticket == j.ticket and !b.dropped and !b.sent) {
                    b.dropped = true;
                    g.s.answer(j.ticket, .{ .status = 2 });
                };
                // A canceled wait (138): the list stays for another wait.
                for (g.asks.items, 0..) |a, i| if (a.ticket == j.ticket) {
                    g.dropAsk(g.asks.orderedRemove(i));
                    g.s.answer(j.ticket, .{ .status = 2 });
                    break;
                };
                for (g.sent.items) |*x| if (x.waiter == j.ticket) {
                    x.waiter = 0;
                    g.s.answer(j.ticket, .{ .status = 2 });
                };
            },
            .frame_list => {
                g.framed = true;
                // A list that the service copied (`frameListGated`) counts that copy.
                const start_ns = monoNs();
                g.acquire_ns = 0;
                _ = g.runList(j.body, j.num, 0, j.arrival, null, if (j.held == null) j.body.len else 0);
                g.presentListed();
                g.s.list_work.done(monoNs() - start_ns -| g.acquire_ns);
            },
            .hold => g.hold = j.w != 0,
            .sleep, .latch => {},
            .lose => g.setLost("the test lost the device"),
            .surface_ready => g.surfaceReady(j.text, j.native, j.w, j.h),
            .surface_resized => g.surfaceResized(j.text, j.w, j.h),
            .surface_gone => {
                if (g.known.fetchRemove(j.text)) |kv| {
                    if (kv.value.id) |id| _ = g.handles.free(id);
                    g.s.gpa.free(kv.key);
                }
            },
            .screen => {
                _ = g.s.screen_reads.fetchAdd(1, .monotonic);
                g.s.answer(j.ticket, g.readScreen(j.text));
            },
            .kind => {
                if (j.kind == 0) return g.s.answer(j.ticket, .{ .status = 200 });
                if (g.kind(j)) |a| g.s.answer(j.ticket, a);
            },
        }
    }

    fn textAnswer(g: *Gpu, status: u16, comptime fmt: []const u8, args: anytype) Answer {
        const t = std.fmt.allocPrint(g.s.gpa, fmt, args) catch return .{ .status = status };
        return .{ .status = status, .text = t };
    }

    fn stale(g: *Gpu, id: u64) Answer {
        return g.textAnswer(9, "stale or wrong handle {d}", .{id});
    }

    /// One GPU kind; null when the answer comes later (a wait for a host event).
    fn kind(g: *Gpu, j: *Job) ?Answer {
        if ((j.kind < 120 or j.kind > 138) and j.kind != 145) return g.textAnswer(3, "not in this stage of the GPU kinds on {s}: kind {d}", .{ g.s.opts.host, j.kind });
        if (j.kind == 127) {
            _ = g.handles.free(j.num);
            return .{ .status = 200 };
        }
        if (!g.opened) g.open();
        if (g.fail) |f| return g.textAnswer(f.status, "{s}", .{f.text});
        if (g.isLost()) return g.textAnswer(11, "{s}", .{g.lost_buf[0..g.lost_len]});
        if ((j.kind == 125 or j.kind == 126 or j.kind == 136) and !j.unparked and g.park(j)) return null;
        return switch (j.kind) {
            120 => .{ .status = 200, .num = 1, .text = g.s.gpa.dupe(u8, g.adapter_text[0..g.adapter_len]) catch &.{} },
            121 => g.pipeline(j),
            122 => g.newBuffer(j.body.len, j.num, j.text, j.scope, j.body),
            123 => g.newBuffer(j.num, std.fmt.parseInt(u64, table.field(j.text, 0), 10) catch 0, table.field(j.text, 1), j.scope, &.{}),
            124 => g.write(j.num, std.fmt.parseInt(u64, j.text, 10) catch return g.textAnswer(9, "write: offset {s}", .{j.text}), j.body),
            125 => g.dispatch(j),
            126 => g.read(j),
            128 => g.surface(j),
            129 => g.resized(j),
            130 => g.frame(j),
            131 => g.texture(j),
            132 => g.sampler(j.text),
            133 => g.surface(j),
            134 => g.renderPipelines(j),
            135 => g.bindGroup(j),
            136 => g.runList(j.body, 0, j.ticket, false, if (j.num > 0) j.scope else null, j.body.len),
            137 => g.limitsAnswer(),
            138 => g.waitSent(j),
            145 => g.uploadInto(j.text, j.body),
            else => unreachable,
        };
    }

    // ---------------------------------------------------------------- device

    fn setFail(g: *Gpu, status: u16, comptime fmt: []const u8, args: anytype) void {
        const t = std.fmt.bufPrint(&g.fail_buf, fmt, args) catch g.fail_buf[0..0];
        g.fail = .{ .status = status, .text = t };
    }

    fn failWhat(g: *Gpu, step: OpenFail.Step, what: []const u8) void {
        g.fail_step = step;
        g.fail_what_len = @min(what.len, g.fail_what.len);
        @memcpy(g.fail_what[0..g.fail_what_len], what[0..g.fail_what_len]);
    }

    fn backendBits(g: *Gpu) c.WGPUInstanceBackend {
        return switch (g.s.opts.backends) {
            .vulkan => c.WGPUInstanceBackend_Vulkan,
            .gl => c.WGPUInstanceBackend_GL,
            .metal => c.WGPUInstanceBackend_Metal,
            .dx12 => c.WGPUInstanceBackend_DX12,
            .window => if (builtin.os.tag.isDarwin()) c.WGPUInstanceBackend_Metal else if (windows) c.WGPUInstanceBackend_DX12 | c.WGPUInstanceBackend_Vulkan else c.WGPUInstanceBackend_Vulkan,
            .os => if (builtin.os.tag.isDarwin()) c.WGPUInstanceBackend_Metal else if (windows) c.WGPUInstanceBackend_DX12 else if (builtin.abi.isAndroid()) c.WGPUInstanceBackend_Vulkan else c.WGPUInstanceBackend_Vulkan | c.WGPUInstanceBackend_GL,
        };
    }

    fn backendNames(bits: c.WGPUInstanceBackend) []const u8 {
        if (bits == c.WGPUInstanceBackend_Vulkan | c.WGPUInstanceBackend_GL) return "Vulkan, OpenGL";
        if (bits == c.WGPUInstanceBackend_Vulkan) return "Vulkan";
        if (bits == c.WGPUInstanceBackend_GL) return "OpenGL";
        if (bits == c.WGPUInstanceBackend_Metal) return "Metal";
        if (bits == c.WGPUInstanceBackend_DX12) return "Direct3D 12 (and WARP)";
        if (bits == c.WGPUInstanceBackend_DX12 | c.WGPUInstanceBackend_Vulkan) return "Direct3D 12, Vulkan";
        return "?";
    }

    const AdapterReq = struct { done: bool = false, adapter: c.WGPUAdapter = null, msg: [256]u8 = undefined, len: usize = 0 };

    fn onAdapter(status: c.WGPURequestAdapterStatus, adapter: c.WGPUAdapter, message: c.WGPUStringView, ud1: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        const r: *AdapterReq = @ptrCast(@alignCast(ud1.?));
        r.done = true;
        if (status == c.WGPURequestAdapterStatus_Success) r.adapter = adapter else r.len = copyView(&r.msg, message);
    }

    const DeviceReq = struct { done: bool = false, device: c.WGPUDevice = null, msg: [256]u8 = undefined, len: usize = 0 };

    fn onDevice(status: c.WGPURequestDeviceStatus, device: c.WGPUDevice, message: c.WGPUStringView, ud1: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        const r: *DeviceReq = @ptrCast(@alignCast(ud1.?));
        r.done = true;
        if (status == c.WGPURequestDeviceStatus_Success) r.device = device else r.len = copyView(&r.msg, message);
    }

    fn onLost(_: [*c]const c.WGPUDevice, reason: c.WGPUDeviceLostReason, message: c.WGPUStringView, ud1: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        const g: *Gpu = @ptrCast(@alignCast(ud1 orelse return));
        // The device's own release at the end is not a loss.
        if (g.stopping or reason == c.WGPUDeviceLostReason_Destroyed or reason == c.WGPUDeviceLostReason_CallbackCancelled) return;
        var buf: [256]u8 = undefined;
        g.setLost(buf[0..copyView(&buf, message)]);
    }

    /// The first loss wins; the text is written before the flag (any thread: G or P).
    fn setLost(g: *Gpu, why: []const u8) void {
        if (g.lost_claim.swap(true, .acq_rel)) return;
        const n = @min(why.len, g.lost_buf.len);
        @memcpy(g.lost_buf[0..n], why[0..n]);
        g.lost_len = n;
        g.lost.store(true, .release);
    }

    fn isLost(g: *const Gpu) bool {
        return g.lost.load(.acquire);
    }

    /// An error of the library, on the thread of the call that made it: for its `Sink`, else it is counted.
    fn onUncaptured(_: [*c]const c.WGPUDevice, kind_: c.WGPUErrorType, message: c.WGPUStringView, ud1: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        if (sink_now) |fs| {
            if (!fs.hit) fs.len = copyView(&fs.buf, message);
            fs.hit = true;
            if (kind_ == c.WGPUErrorType_OutOfMemory) fs.oom = true;
            return;
        }
        if (ud1) |p| _ = @as(*std.atomic.Value(u32), @ptrCast(@alignCast(p))).fetchAdd(1, .monotonic);
        var buf: [512]u8 = undefined;
        const n = copyView(&buf, message);
        printLine("[gpu] uncaptured error: {s}\n", .{buf[0..n]});
    }

    fn open(g: *Gpu) void {
        g.opened = true;
        // A loaded library that is not in the app: status 3, as on a host with no GPU path.
        if (dynamic) if (Dyn.load(&g.fail_buf)) |t| {
            g.fail = .{ .status = 3, .text = t };
            g.failWhat(.library, Dyn.last_path);
            const n = @min(Dyn.last_why_len, g.why_buf.len);
            @memcpy(g.why_buf[0..n], Dyn.last_why[0..n]);
            g.why_len = n;
            return;
        };
        const bits = g.backendBits();
        const want = g.knownNative();
        // Linux: Vulkan, then OpenGL, each in its own instance. Only OpenGL's gets the display, and
        // an instance with an Xlib display aborts on an XCB surface, which Vulkan takes.
        // Windows (`window`): Direct3D 12, then Vulkan.
        const order: []const c.WGPUInstanceBackend = if (bits == c.WGPUInstanceBackend_Vulkan | c.WGPUInstanceBackend_GL) &.{ c.WGPUInstanceBackend_Vulkan, c.WGPUInstanceBackend_GL } else if (bits == c.WGPUInstanceBackend_DX12 | c.WGPUInstanceBackend_Vulkan) &.{ c.WGPUInstanceBackend_DX12, c.WGPUInstanceBackend_Vulkan } else &.{bits};
        // First an adapter that presents to the known surface, then any, for compute.
        if (want != null) for (order) |b| if (g.tryBackends(b, want, true)) break;
        if (g.adapter == null) for (order) |b| if (g.tryBackends(b, want, false)) break;
        if (g.adapter == null) {
            const why = g.why_buf[0..g.why_len];
            g.failWhat(.adapter, backendNames(bits));
            return g.setFail(6, "no GPU adapter (backends: {s}){s}{s}. Install a GPU driver; on Linux without a GPU, Mesa's software Vulkan (lavapipe, package mesa-vulkan-drivers)", .{ backendNames(bits), if (why.len > 0) ": " else "", why });
        }

        var cache_key: u64 = 0;
        var info = std.mem.zeroes(c.WGPUAdapterInfo);
        if (lib.wgpuAdapterGetInfo(g.adapter, &info) == c.WGPUStatus_Success) {
            const be: []const u8 = switch (info.backendType) {
                c.WGPUBackendType_Vulkan => "Vulkan",
                c.WGPUBackendType_Metal => "Metal",
                c.WGPUBackendType_D3D12 => "D3D12",
                c.WGPUBackendType_OpenGL => "OpenGL",
                c.WGPUBackendType_OpenGLES => "OpenGL ES",
                else => "other",
            };
            var dev: [160]u8 = undefined;
            const dn = copyView(&dev, info.device);
            const app = [_]u64{ g.s.opts.app_version, lib.wgpuGetVersion(), @as(u64, info.vendorID) << 32 | info.deviceID };
            var hash: std.hash.Wyhash = .init(0);
            hash.update(std.mem.sliceAsBytes(&app));
            var text: [256]u8 = undefined;
            for ([_]c.WGPUStringView{ info.device, info.description, info.vendor, info.architecture }) |x| hash.update(text[0..copyView(&text, x)]);
            cache_key = hash.final();
            const t = std.fmt.bufPrint(&g.adapter_text, "{s} ({s})", .{ dev[0..dn], be }) catch g.adapter_text[0..0];
            g.adapter_len = t.len;
            lib.wgpuAdapterInfoFreeMembers(info);
        }

        var dreq: DeviceReq = .{};
        var ddesc = std.mem.zeroes(c.WGPUDeviceDescriptor);
        ddesc.deviceLostCallbackInfo.mode = c.WGPUCallbackMode_AllowSpontaneous;
        ddesc.deviceLostCallbackInfo.callback = onLost;
        ddesc.deviceLostCallbackInfo.userdata1 = g;
        ddesc.uncapturedErrorCallbackInfo.callback = onUncaptured;
        ddesc.uncapturedErrorCallbackInfo.userdata1 = &g.s.uncaptured;
        // By default wgpu takes the memory of a Vulkan device in blocks of 128 MiB and more, and a block stays
        // while one resource is in it. The system of a phone ends the app with the most memory first. A
        // resource over the size of a block has its own memory, which goes back with the resource.
        var small = std.mem.zeroes(c.WGPUDeviceExtras);
        small.chain.sType = c.WGPUSType_DeviceExtras;
        small.memoryHints = c.WGPUMemoryHints_Manual;
        small.suballocatedDeviceMemoryBlockSizeStart = 4 << 20;
        small.suballocatedDeviceMemoryBlockSizeEnd = 8 << 20;
        if (builtin.abi.isAndroid()) ddesc.nextInChain = &small.chain;
        // The adapter's limits: the defaults are 128 MiB a binding, under the states of a 4K kernel.
        var most = std.mem.zeroes(c.WGPULimits);
        if (lib.wgpuAdapterGetLimits(g.adapter, &most) == c.WGPUStatus_Success) ddesc.requiredLimits = &most;
        // A test: more than any adapter has (maxInt is WGPU_LIMIT_U32_UNDEFINED).
        if (g.s.opts.fail_device) most.maxTextureDimension2D = std.math.maxInt(u32) - 1;
        // Timestamps, where the adapter has them, give `wait!` the GPU time of a list.
        const timestamps = !g.s.opts.no_timestamps and g.adapterHas(c.WGPUFeatureName_TimestampQuery);
        g.features = .{
            .bc = g.adapterHas(c.WGPUFeatureName_TextureCompressionBC),
            .astc = g.adapterHas(c.WGPUFeatureName_TextureCompressionASTC) and g.adapterHas(c.WGPUFeatureName_TextureCompressionETC2),
            .rg11b10 = g.adapterHas(c.WGPUFeatureName_RG11B10UfloatRenderable),
        };
        const caches = pipe_file.on and g.s.opts.cache_folder != null and g.adapterHas(c.WGPUNativeFeature_PipelineCache);
        var wanted: [6]c.WGPUFeatureName = undefined;
        for ([_]bool{ timestamps, g.features.bc, g.features.astc, g.features.astc, g.features.rg11b10, caches }, [_]c.WGPUFeatureName{ c.WGPUFeatureName_TimestampQuery, c.WGPUFeatureName_TextureCompressionBC, c.WGPUFeatureName_TextureCompressionASTC, c.WGPUFeatureName_TextureCompressionETC2, c.WGPUFeatureName_RG11B10UfloatRenderable, c.WGPUNativeFeature_PipelineCache }) |has, feature| if (has) {
            wanted[ddesc.requiredFeatureCount] = feature;
            ddesc.requiredFeatureCount += 1;
        };
        ddesc.requiredFeatures = &wanted;
        var info2 = std.mem.zeroes(c.WGPURequestDeviceCallbackInfo);
        info2.mode = c.WGPUCallbackMode_AllowProcessEvents;
        info2.callback = onDevice;
        info2.userdata1 = &dreq;
        _ = lib.wgpuAdapterRequestDevice(g.adapter, &ddesc, info2);
        var n: usize = 0;
        while (!dreq.done and n < 1000) : (n += 1) processEvents(g.instance);
        if (dreq.device == null) {
            g.failWhat(.device, g.adapter_text[0..g.adapter_len]);
            const why = lastLine(dreq.msg[0..dreq.len]);
            g.why_len = @min(why.len, g.why_buf.len);
            @memcpy(g.why_buf[0..g.why_len], why[0..g.why_len]);
            return g.setFail(6, "no GPU device on {s}: {s}", .{ g.adapter_text[0..g.adapter_len], dreq.msg[0..dreq.len] });
        }
        g.device = dreq.device;
        g.queue = lib.wgpuDeviceGetQueue(g.device);
        _ = lib.wgpuDeviceGetLimits(g.device, &g.limits);
        if (timestamps) g.times = g.newTimes(1);
        if (caches) g.saved = Saved.open(g.s.gpa, g.device, g.s.opts.cache_folder.?, cache_key);
        // OpenGL has one context for all threads: a helper would only make G wait.
        const gl = g.backend == c.WGPUBackendType_OpenGL or g.backend == c.WGPUBackendType_OpenGLES;
        const cores = std.Thread.getCpuCount() catch 1;
        g.pool.helpers = @min(pipes.max_helpers, g.s.opts.pipeline_threads orelse if (gl) 0 else @as(u32, @intCast(cores - 1)));
    }

    fn adapterHas(g: *Gpu, feature: c.WGPUFeatureName) bool {
        return lib.wgpuAdapterHasFeature(g.adapter, feature) != 0;
    }

    fn dropTimes(t: Times) void {
        lib.wgpuQuerySetRelease(t.set);
        lib.wgpuBufferRelease(t.resolved);
    }

    /// The queries for the passes of a list with `TimeSections`; null on a device without them.
    fn sectionTimes(g: *Gpu, passes: u32) ?Times {
        if (g.times == null) return null;
        const n = @min(@max(passes, 1), max_timed);
        if (g.section_times) |t| {
            if (t.passes >= n) return t;
            dropTimes(t);
        }
        g.section_times = g.newTimes(std.math.ceilPowerOfTwoAssert(u32, n));
        return g.section_times;
    }

    /// Two queries for each of `passes`.
    fn newTimes(g: *Gpu, passes: u32) ?Times {
        var q = std.mem.zeroes(c.WGPUQuerySetDescriptor);
        q.type = c.WGPUQueryType_Timestamp;
        q.count = 2 * passes;
        const set = lib.wgpuDeviceCreateQuerySet(g.device, &q) orelse return null;
        const resolved = g.newBuf(time_bytes * passes, c.WGPUBufferUsage_QueryResolve | c.WGPUBufferUsage_CopySrc) orelse {
            lib.wgpuQuerySetRelease(set);
            return null;
        };
        return .{ .set = set, .resolved = resolved, .passes = passes };
    }

    /// An empty compute pass that writes timestamp `end` (0 the start, 1 the end).
    fn mark(t: Times, enc: c.WGPUCommandEncoder, end: u32) void {
        var w = std.mem.zeroes(c.WGPUPassTimestampWrites);
        w.querySet = t.set;
        w.beginningOfPassWriteIndex = if (end == 0) 0 else c.WGPU_QUERY_SET_INDEX_UNDEFINED;
        w.endOfPassWriteIndex = if (end == 1) 1 else c.WGPU_QUERY_SET_INDEX_UNDEFINED;
        var d = std.mem.zeroes(c.WGPUComputePassDescriptor);
        d.timestampWrites = &w;
        var pass = lib.wgpuCommandEncoderBeginComputePass(enc, &d);
        endPass(&pass);
    }

    /// The GPU time between the two timestamps of `bytes`; null when the device wrote none.
    fn gpuNs(g: *Gpu, bytes: []const u8) ?u64 {
        const ns = g.nsOf(ticksOf(bytes));
        return if (ns > 0) ns else null;
    }

    /// From the first to the second timestamp of `bytes`; 0 when they are out of order.
    fn ticksOf(bytes: []const u8) u64 {
        return std.mem.readInt(u64, bytes[8..16], .little) -| std.mem.readInt(u64, bytes[0..8], .little);
    }

    fn nsOf(g: *Gpu, ticks: u64) u64 {
        return @intFromFloat(@as(f64, @floatFromInt(ticks)) * lib.wgpuQueueGetTimestampPeriod(g.queue));
    }

    /// A native surface that the host gave before the device is made.
    fn knownNative(g: *Gpu) ?Native {
        var it = g.known.valueIterator();
        while (it.next()) |k| if (k.native != .none) return k.native;
        return null;
    }

    /// The display for OpenGL: the host's `Options.display`, else that of the surface `want`.
    fn glDisplay(g: *Gpu, want: ?Native) ?Display {
        if (g.s.opts.display) |d| return d;
        return switch (want orelse return null) {
            .xlib => |x| .{ .xlib = x.display },
            .wayland => |x| .{ .wayland = x.display },
            else => null,
        };
    }

    /// Make the instance of `bits` and an adapter, one that presents to `want` when there is one.
    /// False, with nothing kept: no adapter, or `must_present` and none presents.
    fn tryBackends(g: *Gpu, bits: c.WGPUInstanceBackend, want: ?Native, must_present: bool) bool {
        var extras = std.mem.zeroes(c.WGPUInstanceExtras);
        extras.chain.sType = c.WGPUSType_InstanceExtras;
        extras.backends = bits;
        // An indirect call over a device limit does nothing, as on the web (without the flag it is
        // the driver's).
        extras.flags = c.WGPUInstanceFlag_ValidationIndirectCall;
        g.display = if (bits & c.WGPUInstanceBackend_GL != 0) g.glDisplay(want) else null;
        if (g.display) |d| switch (d) {
            .xlib => |display| {
                extras.displayHandle.type = c.WGPUNativeDisplayHandleType_Xlib;
                extras.displayHandle.data.xlib.display = display;
            },
            .wayland => |display| {
                extras.displayHandle.type = c.WGPUNativeDisplayHandleType_Wayland;
                extras.displayHandle.data.wayland.display = display;
            },
        };
        var idesc = std.mem.zeroes(c.WGPUInstanceDescriptor);
        idesc.nextInChain = @ptrCast(&extras);
        g.instance = lib.wgpuCreateInstance(&idesc);
        if (g.instance == null) return false;

        // First with no surface: without a driver, wgpuInstanceCreateSurface aborts (v29).
        g.adapter = g.pickAdapter(bits, null);
        if (g.adapter != null) {
            var info = std.mem.zeroes(c.WGPUAdapterInfo);
            var software = false;
            if (lib.wgpuAdapterGetInfo(g.adapter, &info) == c.WGPUStatus_Success) {
                g.backend = info.backendType;
                software = info.adapterType == c.WGPUAdapterType_CPU;
                if (software and !g.s.opts.software) {
                    var dev: [160]u8 = undefined;
                    const t = std.fmt.bufPrint(&g.why_buf, "only a software adapter, {s}", .{dev[0..copyView(&dev, info.device)]}) catch g.why_buf[0..0];
                    g.why_len = t.len;
                }
                lib.wgpuAdapterInfoFreeMembers(info);
            }
            if (software and !g.s.opts.software) {
                lib.wgpuAdapterRelease(g.adapter);
                g.adapter = null;
                lib.wgpuInstanceRelease(g.instance);
                g.instance = null;
                return false;
            }
            var presents = false;
            if (want) |native| if (g.nativeSurface(native)) |ws| {
                if (ws != null) {
                    if (g.pickAdapter(bits, ws)) |a| {
                        lib.wgpuAdapterRelease(g.adapter);
                        g.adapter = a;
                        presents = true;
                    }
                    lib.wgpuSurfaceRelease(ws);
                }
            } else |_| {};
            if (presents or !must_present) return true;
            lib.wgpuAdapterRelease(g.adapter);
            g.adapter = null;
        }
        lib.wgpuInstanceRelease(g.instance);
        g.instance = null;
        return false;
    }

    fn pickAdapter(g: *Gpu, bits: c.WGPUInstanceBackend, surface_: c.WGPUSurface) c.WGPUAdapter {
        var req: AdapterReq = .{};
        var opts = std.mem.zeroes(c.WGPURequestAdapterOptions);
        opts.featureLevel = c.WGPUFeatureLevel_Core;
        opts.powerPreference = c.WGPUPowerPreference_HighPerformance;
        opts.compatibleSurface = surface_;
        g.requestAdapter(&opts, &req);
        // Windows: WARP, the software adapter, when no hardware adapter answers (6.13).
        if (req.adapter == null and bits == c.WGPUInstanceBackend_DX12 and g.s.opts.software) {
            req = .{};
            opts.forceFallbackAdapter = 1;
            g.requestAdapter(&opts, &req);
        }
        if (req.adapter == null) {
            const why = lastLine(req.msg[0..req.len]);
            g.why_len = @min(why.len, g.why_buf.len);
            @memcpy(g.why_buf[0..g.why_len], why[0..g.why_len]);
        }
        return req.adapter;
    }

    fn requestAdapter(g: *Gpu, opts: *const c.WGPURequestAdapterOptions, req: *AdapterReq) void {
        var info = std.mem.zeroes(c.WGPURequestAdapterCallbackInfo);
        info.mode = c.WGPUCallbackMode_AllowProcessEvents;
        info.callback = onAdapter;
        info.userdata1 = req;
        _ = lib.wgpuInstanceRequestAdapter(g.instance, opts, info);
        var n: usize = 0;
        while (!req.done and n < 1000) : (n += 1) processEvents(g.instance);
    }

    // ---------------------------------------------------------------- errors

    /// Take the errors of G's calls until `pop`.
    fn push(g: *Gpu) void {
        g.sinks[g.depth].open();
        g.depth += 1;
    }

    /// Null, or the answer 9 (validation) or 8 (out of memory).
    fn pop(g: *Gpu) ?Answer {
        g.depth -= 1;
        g.sinks[g.depth].close();
        return g.sinks[g.depth].answer(g.s.gpa);
    }

    /// `Options.frame_scopes`.
    fn frameScopes(g: *const Gpu) bool {
        return g.s.opts.frame_scopes orelse (builtin.mode == .debug);
    }

    // ---------------------------------------------------------------- kinds

    fn ownerOf(g: *Gpu, text: []const u8, scope: u64) ?table.Owner {
        const o = table.parseOwner(text, scope) catch return null;
        if (o == .surface and g.handles.get(o.surface, .surface) == null) return null;
        return o;
    }

    fn bufferUsage(bits: u64) c.WGPUBufferUsage {
        var u: c.WGPUBufferUsage = c.WGPUBufferUsage_CopyDst | c.WGPUBufferUsage_CopySrc;
        if (bits & 1 != 0) u |= c.WGPUBufferUsage_Storage;
        if (bits & 2 != 0) u |= c.WGPUBufferUsage_Uniform;
        if (bits & 4 != 0) u |= c.WGPUBufferUsage_Vertex;
        if (bits & 8 != 0) u |= c.WGPUBufferUsage_Index;
        if (bits & 64 != 0) u |= c.WGPUBufferUsage_Indirect;
        return u;
    }

    fn textureUsage(bits: u64) c.WGPUTextureUsage {
        var u: c.WGPUTextureUsage = 0;
        if (bits & 1 != 0) u |= c.WGPUTextureUsage_TextureBinding;
        if (bits & 2 != 0) u |= c.WGPUTextureUsage_StorageBinding;
        if (bits & 4 != 0) u |= c.WGPUTextureUsage_RenderAttachment;
        if (bits & 8 != 0) u |= c.WGPUTextureUsage_CopySrc;
        if (bits & 16 != 0) u |= c.WGPUTextureUsage_CopyDst;
        if (bits & 32 != 0) u |= c.WGPUTextureUsage_TransientAttachment;
        return u;
    }

    // Kinds 122 and 123.
    fn newBuffer(g: *Gpu, size: u64, usage: u64, owner_text: []const u8, scope: u64, bytes: []const u8) Answer {
        const owner = g.ownerOf(owner_text, scope) orelse return g.textAnswer(9, "owner {s}", .{owner_text});
        if (size > g.limits.maxBufferSize) return g.textAnswer(8, "a buffer of {d} bytes is over the device limit {d}", .{ size, g.limits.maxBufferSize });
        var d = std.mem.zeroes(c.WGPUBufferDescriptor);
        d.usage = bufferUsage(usage);
        d.size = table.pad4(size);
        g.push();
        const b = lib.wgpuDeviceCreateBuffer(g.device, &d);
        if (g.pop()) |err| {
            if (b != null) lib.wgpuBufferRelease(b);
            return err;
        }
        if (b == null) return .{ .status = 8 };
        const id = g.handles.add(.buffer, owner, .{ .buffer = .{ .b = b, .len = size, .indirect = usage & 64 != 0 } }) catch {
            lib.wgpuBufferRelease(b);
            return .{ .status = 8 };
        };
        if (bytes.len > 0) {
            var a = g.write(id, 0, bytes);
            if (a.status != 200) {
                _ = g.handles.free(id);
                return a;
            }
            a.deinit(g.s.gpa);
        }
        return .{ .status = 200, .num = id };
    }

    // Kind 124.
    fn write(g: *Gpu, id: u64, off: u64, body: []const u8) Answer {
        const e = g.handles.get(id, .buffer) orelse return g.stale(id);
        const len = e.obj.buffer.len;
        if (off % 4 != 0 or off + body.len > len) return g.textAnswer(9, "write {d}+{d} of {d} bytes (offset: a multiple of 4)", .{ off, body.len, len });
        if (body.len == 0) return .{ .status = 200 };
        const padded = table.pad4(body.len);
        if (padded == body.len) {
            lib.wgpuQueueWriteBuffer(g.queue, e.obj.buffer.b, off, body.ptr, body.len);
        } else {
            const tmp = g.s.gpa.alloc(u8, padded) catch return .{ .status = 8 };
            defer g.s.gpa.free(tmp);
            @memset(tmp, 0);
            @memcpy(tmp[0..body.len], body);
            lib.wgpuQueueWriteBuffer(g.queue, e.obj.buffer.b, off, tmp.ptr, padded);
        }
        return .{ .status = 200 };
    }

    // Kind 121: `num` the contract, `text` WGSL, `body` the layout. Null: `settle` answers.
    fn pipeline(g: *Gpu, j: *Job) ?Answer {
        if (j.num != 1) return g.textAnswer(9, "kernel contract {d}: this host knows contract 1", .{j.num});
        if (g.limits.maxComputeInvocationsPerWorkgroup == 0) return g.textAnswer(3, "no compute shaders on this adapter: {s}", .{g.adapter_text[0..g.adapter_len]});
        var arena: std.heap.ArenaAllocator = .init(g.s.gpa);
        const body = arena.allocator().dupe(u8, j.body) catch return .{ .status = 8 };
        const layout = table.parseLayout(arena.allocator(), body) catch {
            arena.deinit();
            return g.textAnswer(9, "kernel layout: {s}", .{j.body});
        };
        const key = table.pipelineKey(g.s.gpa, j.text, j.body) catch {
            arena.deinit();
            return .{ .status = 8 };
        };
        var ask: Ask = .{ .ticket = j.ticket, .one = true };
        ask.parts.ensureUnusedCapacity(g.s.gpa, 1) catch {
            g.s.gpa.free(key);
            arena.deinit();
            return .{ .status = 8 };
        };
        const part = g.partOf(key, arena, .{ .compute = layout }, j.text) catch {
            g.dropAsk(ask);
            return .{ .status = 8 };
        };
        ask.parts.appendAssumeCapacity(part);
        return g.start(ask);
    }

    // Kind 125: `num` the pipeline, `text` "ID,ID,...\tITEMS". The answer comes when the GPU is
    // done: a batch with a slab of 4 bytes, so the GPU thread does not wait (design 7). Null: later.
    fn dispatch(g: *Gpu, j: *Job) ?Answer {
        const pe = g.handles.get(j.num, .pipeline) orelse return g.stale(j.num);
        const p = pe.obj.pipeline;
        var d = table.parseDispatch(g.s.gpa, j.text) catch return g.textAnswer(9, "dispatch: {s}", .{j.text});
        defer d.deinit(g.s.gpa);
        if (d.ids.len != p.bindings.len) return g.textAnswer(9, "{d} resources for {d} bindings", .{ d.ids.len, p.bindings.len });
        const entries = g.s.gpa.alloc(c.WGPUBindGroupEntry, d.ids.len) catch return .{ .status = 8 };
        defer g.s.gpa.free(entries);
        const views = g.s.gpa.alloc(c.WGPUTextureView, d.ids.len) catch return .{ .status = 8 };
        defer g.s.gpa.free(views);
        @memset(views, null);
        defer for (views) |v| if (v != null) lib.wgpuTextureViewRelease(v);
        for (d.ids, p.bindings, 0..) |id, b, i| {
            const e = g.handles.getAny(id) orelse return g.stale(id);
            const is_buf = e.kind == .buffer;
            if (!is_buf and e.kind != .texture and e.kind != .surface) return g.stale(id);
            if ((b.access == .surface) == is_buf) return g.textAnswer(9, "binding {d}: {s} for access {s}", .{ b.slot, @tagName(e.kind), @tagName(b.access) });
            if (e.kind == .surface and e.obj.surface.target) return g.textAnswer(9, target_kernel, .{});
            entries[i] = std.mem.zeroes(c.WGPUBindGroupEntry);
            entries[i].binding = b.slot;
            switch (e.obj) {
                .buffer => |x| {
                    if (b.stride > 0 and x.len % b.stride != 0) return g.textAnswer(9, "binding {d}: {d} bytes is not a multiple of the stride {d}", .{ b.slot, x.len, b.stride });
                    entries[i].buffer = x.b;
                    entries[i].size = table.pad4(x.len);
                },
                .texture => |t| {
                    views[i] = lib.wgpuTextureCreateView(t.t, &t.kernelView());
                    entries[i].textureView = views[i];
                },
                .surface => |sf| {
                    views[i] = lib.wgpuTextureCreateView(sf.storage, null);
                    entries[i].textureView = views[i];
                },
                else => return g.stale(id),
            }
        }
        const groups = table.workgroups(d.items, p.workgroup);
        const max = g.limits.maxComputeWorkgroupsPerDimension;
        if (groups > max or d.y > max or d.z > max) return g.textAnswer(9, "{d} by {d} by {d} items need {d} by {d} by {d} workgroups, over {d} in one dimension", .{ d.items, d.y, d.z, groups, d.y, d.z, max });
        // `park` saw a free slab; null here is out of memory.
        const slab = g.takeSlab(4) orelse return .{ .status = 8 };
        g.push();
        const bgl = lib.wgpuComputePipelineGetBindGroupLayout(p.p, 0);
        var bgd = std.mem.zeroes(c.WGPUBindGroupDescriptor);
        bgd.layout = bgl;
        bgd.entryCount = entries.len;
        bgd.entries = entries.ptr;
        const bg = if (entries.len > 0) lib.wgpuDeviceCreateBindGroup(g.device, &bgd) else null;
        const enc = lib.wgpuDeviceCreateCommandEncoder(g.device, null);
        const pass = lib.wgpuCommandEncoderBeginComputePass(enc, null);
        lib.wgpuComputePassEncoderSetPipeline(pass, p.p);
        if (bg != null) lib.wgpuComputePassEncoderSetBindGroup(pass, 0, bg, 0, null);
        if (groups > 0 and d.y > 0 and d.z > 0) lib.wgpuComputePassEncoderDispatchWorkgroups(pass, groups, d.y, d.z);
        lib.wgpuComputePassEncoderEnd(pass);
        lib.wgpuComputePassEncoderRelease(pass);
        lib.wgpuCommandEncoderClearBuffer(enc, g.slabs[slab].buf, 0, 4);
        const cmd = lib.wgpuCommandEncoderFinish(enc, null);
        lib.wgpuCommandEncoderRelease(enc);
        lib.wgpuQueueSubmit(g.queue, 1, &cmd);
        const at = monoNs();
        lib.wgpuCommandBufferRelease(cmd);
        if (bg != null) lib.wgpuBindGroupRelease(bg);
        if (bgl != null) lib.wgpuBindGroupLayoutRelease(bgl);
        if (g.pop()) |err| {
            g.slabs[slab].used = false;
            return err;
        }
        g.mapSlab(slab, 4);
        var none: std.ArrayList(Pending) = .empty;
        g.queueBatch(.{ .slab = slab, .ticket = j.ticket, .used = 4, .submit_ns = at }, &none) catch return .{ .status = 8 };
        return null;
    }

    const MapReq = struct { done: std.atomic.Value(bool) = .init(false), ok: std.atomic.Value(bool) = .init(false) };

    fn onMap(status: c.WGPUMapAsyncStatus, _: c.WGPUStringView, ud1: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        const r: *MapReq = @ptrCast(@alignCast(ud1.?));
        r.ok.store(status == c.WGPUMapAsyncStatus_Success, .release);
        r.done.store(true, .release);
    }

    /// Copy `size` bytes of `src` at `off` into a mapped buffer and give them (owned).
    /// The count of P that a frame list waits for (frame-pipelining.md 4.4): the highest seq of
    /// its snapshot whose canvas the list writes; `all_seq` when the snapshot overflowed; 0 when
    /// it writes no sampled surface. G only (the handle table).
    fn gateNeed(g: *Gpu, j: *const Job) u64 {
        const sn = &j.snap;
        if (sn.n == 0 and !sn.all) return 0;
        const ws = g.writeSet(j.body);
        if (ws.n == 0 and !ws.all) return 0;
        if (sn.all) return sn.all_seq;
        var need: u64 = 0;
        for (sn.handles[0..sn.n], sn.seqs[0..sn.n]) |h, seq| {
            if (ws.has(h)) need = @max(need, seq);
        }
        return need;
    }

    /// The surfaces that a frame list writes: the targets of a render pass and the surfaces bound
    /// to a dispatch. Each record kind is classified here (no `else`), so a new kind does not
    /// compile until it is. A list that does not decode writes `all` (it fails its check anyway).
    fn writeSet(g: *Gpu, list: []const u8) WriteSet {
        var ws: WriteSet = .{};
        var it = commands.Iterator.init(list) catch return .{ .all = true };
        while (it.next() catch return .{ .all = true }) |r| {
            const cmd = commands.decode(r) catch return .{ .all = true };
            switch (cmd) {
                .begin_pass => |b| for ([_]u32{ b.color, b.resolve }) |id| {
                    if (g.isSurface(id)) ws.add(id);
                },
                .dispatch => |d| for (0..d.n) |k| {
                    const id = d.entry(k).id;
                    if (g.isSurface(id)) ws.add(id);
                },
                // Buffers, textures (WriteTexture takes no surface), and the state of a pass.
                .write, .copy, .clear, .read, .nothing, .post, .time_sections, .end_pass, .pipeline, .group, .vertex, .index, .draw, .draw_indexed, .viewport, .scissor, .draw_indirect, .draw_indexed_indirect, .write_texture, .later => {},
            }
            if (ws.all) return ws;
        }
        return ws;
    }

    fn isSurface(g: *Gpu, id: u64) bool {
        const e = g.handles.getAny(id) orelse return false;
        return e.kind == .surface;
    }

    fn readBack(g: *Gpu, enc: c.WGPUCommandEncoder, tmp: c.WGPUBuffer, size: u64) ?[]u8 {
        g.s.lock.lock();
        g.s.pipe.g_wait_polls += 1;
        g.s.lock.unlock();
        g.s.note(.g, .g_wait_poll, 0, 0);
        const cmd = lib.wgpuCommandEncoderFinish(enc, null);
        const idx = lib.wgpuQueueSubmitForIndex(g.queue, 1, &cmd);
        lib.wgpuCommandBufferRelease(cmd);
        var r: MapReq = .{};
        var info = std.mem.zeroes(c.WGPUBufferMapCallbackInfo);
        info.mode = c.WGPUCallbackMode_AllowProcessEvents;
        info.callback = onMap;
        info.userdata1 = &r;
        _ = lib.wgpuBufferMapAsync(tmp, c.WGPUMapMode_Read, 0, @intCast(size), info);
        waitPoll(g.device, &idx);
        var n: usize = 0;
        while (!r.done.load(.acquire) and n < 1000) : (n += 1) {
            processEvents(g.instance);
            waitPoll(g.device, null);
        }
        if (!r.ok.load(.acquire)) return null;
        defer lib.wgpuBufferUnmap(tmp);
        const ptr: [*]const u8 = @ptrCast(lib.wgpuBufferGetConstMappedRange(tmp, 0, @intCast(size)) orelse return null);
        return g.s.gpa.dupe(u8, ptr[0..@intCast(size)]) catch null;
    }

    // Kind 126: `num` the buffer, `text` "OFFSET\tLEN".
    fn read(g: *Gpu, j: *Job) ?Answer {
        const e = g.handles.get(j.num, .buffer) orelse return g.stale(j.num);
        const b = e.obj.buffer;
        const ol = table.parsePair(j.text) orelse return g.textAnswer(9, "read: {s}", .{j.text});
        const off = ol[0];
        const len = ol[1];
        if (off % 4 != 0 or off + len > b.len) return g.textAnswer(9, "read {d}+{d} of {d} bytes (offset: a multiple of 4)", .{ off, len, b.len });
        if (len == 0) return .{ .status = 200 };
        // Through the slab ring, as a kind 136 (P16): the copy is submitted now, and the answer
        // comes from `deliver` when the slab is mapped. G does not wait for the GPU.
        const size = table.pad4(len);
        const slab = g.takeSlab(size) orelse return .{ .status = 8 };
        const enc = lib.wgpuDeviceCreateCommandEncoder(g.device, null);
        lib.wgpuCommandEncoderCopyBufferToBuffer(enc, b.b, off, g.slabs[slab].buf, 0, @min(size, table.pad4(b.len) - off));
        const cmd = lib.wgpuCommandEncoderFinish(enc, null);
        lib.wgpuCommandEncoderRelease(enc);
        lib.wgpuQueueSubmit(g.queue, 1, &cmd);
        lib.wgpuCommandBufferRelease(cmd);
        g.mapSlab(slab, size);
        var none: std.ArrayList(Pending) = .empty;
        // Out of memory: the slab stays used (its map is pending), as for kind 125.
        g.queueBatch(.{ .slab = slab, .ticket = j.ticket, .used = size, .submit_ns = monoNs(), .raw = len }, &none) catch return .{ .status = 8 };
        return null;
    }

    /// The answer of a kind 126: the bytes it asked for.
    fn rawAnswer(g: *Gpu, b: Batch, mapped: []const u8, len: u64) Answer {
        if (b.lost) return g.textAnswer(11, "{s}", .{g.lost_buf[0..g.lost_len]});
        if (mapped.len < len) return g.textAnswer(11, "read: the buffer did not map", .{});
        const bytes = g.s.gpa.dupe(u8, mapped[0..@intCast(len)]) catch return .{ .status = 8 };
        return .{ .status = 200, .body = bytes };
    }

    // ---------------------------------------------------------------- limits and command lists

    // Kind 137: a line "NAME VALUE" per limit (CMDS 6.2).
    fn limitsAnswer(g: *Gpu) Answer {
        const l = g.limits;
        return g.text200("storage_buffers {d}\nstorage_binding {d}\nbuffer {d}\nstorage_offset {d}\nworkgroups {d}\ninvocations {d}\nworkgroup_bytes {d}\nreadback_bytes {d}\nreadback_records {d}\nindirect {d}\ntimestamps {d}\nbc {d}\nastc {d}\nrg11b10 {d}\ntexture_2d {d}\nlayers {d}\n", .{ l.maxStorageBuffersPerShaderStage, l.maxStorageBufferBindingSize, l.maxBufferSize, commands.window_align, l.maxComputeWorkgroupsPerDimension, l.maxComputeInvocationsPerWorkgroup, l.maxComputeWorkgroupStorageSize, commands.max_read_bytes, commands.max_reads, @intFromBool(l.maxComputeInvocationsPerWorkgroup > 0), @intFromBool(g.times != null), @intFromBool(g.features.bc), @intFromBool(g.features.astc), @intFromBool(g.features.rg11b10), l.maxTextureDimension2D, l.maxTextureArrayLayers });
    }

    fn text200(g: *Gpu, comptime fmt: []const u8, args: anytype) Answer {
        return g.textAnswer(200, fmt, args);
    }

    /// Run a command list: all of it or nothing (R12). `ticket` 0: a frame list, answered in the
    /// arrivals; else kind 136, whose answer comes when its slab is mapped (null) or now. `send`:
    /// the task scope of a `Gpu.send!`, answered now with its ticket (design 5.2).
    /// `copied`: the CPU bytes copied of the list before it came here (`ListStats`).
    fn runList(g: *Gpu, list: []const u8, frame_no: u64, ticket: u64, arrival: bool, send: ?u64, copied: u64) ?Answer {
        var reads: std.ArrayList(Pending) = .empty;
        defer reads.deinit(g.s.gpa);
        g.made_now = 0;
        g.dispatched_now = 0;
        g.copied_now = copied;
        g.payload_now = 0;
        g.chunks_made_now = 0;
        g.ring_miss_now = false;
        g.submitted_now = false;
        defer g.noteList(ticket == 0);
        // `check` takes the reads and the plan of `encode` in its walk (P11).
        var plan: Plan = .{};
        if (g.check(list, arrival, ticket != 0, &reads, &plan)) |f| {
            // A list that does not run answers each of its reads, also those after the bad record.
            reads.clearRetainingCapacity();
            scan: {
                var it = commands.Iterator.init(list) catch break :scan;
                while (it.next() catch break :scan) |r| {
                    const cmd = commands.decode(r) catch continue;
                    const p: Pending = switch (cmd) {
                        .read => |x| .{ .tag = x.tag, .stamp = x.stamp, .len = x.len },
                        .time_sections => |x| .{ .tag = x.tag, .stamp = x.stamp, .len = 0, .times = true },
                        else => continue,
                    };
                    reads.append(g.s.gpa, p) catch
                        return g.reject(failed(8, commands.no_index, "out of memory", .{}), frame_no, ticket, &reads);
                }
            }
            return g.reject(f, frame_no, ticket, &reads);
        }
        const times = if (ticket == 0) times_api.api() else null;
        const start_ns = times_api.start(times);
        defer times_api.end(times, .encode, start_ns);
        return g.encode(list, frame_no, ticket, &reads, send, plan, times);
    }

    /// The counts of the list that ran (`ListStats`).
    fn noteList(g: *Gpu, is_frame: bool) void {
        g.s.lock.lock();
        defer g.s.lock.unlock();
        g.s.stats.bind_groups_made += g.made_now;
        g.s.stats.dispatches += g.dispatched_now;
        g.s.stats.cached_groups = @intCast(g.cache.groups.count());
        g.s.stats.bytes_copied += g.copied_now;
        g.s.stats.ring_chunks_made += g.chunks_made_now;
        g.s.stats.ring_misses += @intFromBool(g.ring_miss_now);
        if (is_frame) {
            g.s.stats.last_bind_groups = g.made_now;
            g.s.stats.last_dispatches = g.dispatched_now;
            g.s.stats.last_copied = g.copied_now;
            g.s.stats.last_payload = g.payload_now;
        }
    }

    /// A list that does not run. A task gets the answer; a frame list gets a report, and each
    /// of its reads the status.
    fn reject(g: *Gpu, f: Fail, frame_no: u64, ticket: u64, reads: *std.ArrayList(Pending)) ?Answer {
        if (ticket != 0) {
            if (f.index == commands.no_index) return g.textAnswer(f.status, "{s}", .{f.text()});
            return g.textAnswer(f.status, "command {d}: {s}", .{ f.index, f.text() });
        }
        // A lost device has its own report.
        // `Unsupported` has no index word: the text names the command, as on web and Blitz.
        var buf: [320]u8 = undefined;
        if (f.status == 3 and f.index != commands.no_index) {
            g.report(commands.unsupported, f.index, std.fmt.bufPrint(&buf, "command {d}: {s}", .{ f.index, f.text() }) catch f.text());
        } else if (f.status != 11) g.report(if (f.status == 3) commands.unsupported else commands.command_invalid, f.index, f.text());
        const status: u16 = switch (f.status) {
            3, 11 => f.status,
            else => 9,
        };
        for (reads.items) |*r| r.status = status;
        g.queueBatch(.{ .frame = frame_no }, reads) catch {};
        return null;
    }

    fn report(g: *Gpu, op: u16, index: u32, text: []const u8) void {
        g.s.lock.lock();
        defer g.s.lock.unlock();
        commands.putReport(&g.s.events, g.s.gpa, op, index, text) catch return;
        g.news = true;
    }

    /// Put a batch with its reads at the end of the queue; a batch with nothing to say is left out.
    fn queueBatch(g: *Gpu, batch: Batch, reads: *std.ArrayList(Pending)) !void {
        if (batch.slab == null and batch.ticket == 0 and reads.items.len == 0) return;
        var b = batch;
        try g.inflight.ensureUnusedCapacity(g.s.gpa, 1);
        b.reads = try reads.toOwnedSlice(g.s.gpa);
        g.inflight.appendAssumeCapacity(b);
    }

    /// The first record that cannot run, else null (R3 to R11; nothing is encoded before). A pass
    /// whose textures have more than one size is skipped: a task's list (`task`) fails for it.
    /// Its walk also gives the reads of the list (`reads`) and what `encode` needs (`plan`).
    fn check(g: *Gpu, list: []const u8, arrival: bool, task: bool, reads: *std.ArrayList(Pending), plan: *Plan) ?Fail {
        var it = commands.Iterator.init(list) catch return failed(9, 0, "the command list has no contract word 1", .{});
        if (!g.opened) g.open();
        if (g.fail) |f| return failed(3, commands.no_index, "{s}", .{f.text});
        if (g.isLost()) return failed(11, commands.no_index, "{s}", .{g.lost_buf[0..g.lost_len]});
        var n_reads: u32 = 0;
        var read_bytes: u64 = 0;
        var pass = false;
        var skipped: ?Fail = null;
        var count: u32 = 0;
        // An open run of dispatches, and the compute pass that `encode` has open for it.
        var run_open = false;
        var pass_open = false;
        var timers: std.ArrayList(Pending) = .empty;
        defer timers.deinit(g.s.gpa);
        while (true) {
            const r = (it.next() catch return failed(9, it.index, "a record length that does not fit the list", .{})) orelse break;
            const i = r.index;
            count = i + 1;
            if (pass and r.op >> 8 == 2) return failed(9, i, "a compute, write or copy record inside a render pass", .{});
            if (r.op == 0x0101 and arrival) return failed(9, i, "a render pass in the list of an arrival turn", .{});
            const cmd = commands.decode(r) catch |e| return switch (e) {
                error.UnknownOp => failed(9, i, "unknown op 0x{x}", .{r.op}),
                error.BadLength => failed(9, i, "a wrong length for op 0x{x}", .{r.op}),
            };
            if (commands.isRender(r.op)) {
                if (r.op == 0x0101 and pass) return failed(9, i, "BeginPass inside a pass", .{});
                if (r.op != 0x0101 and !pass) return failed(9, i, "a render record outside a pass", .{});
            }
            switch (cmd) {
                .nothing, .post, .time_sections, .write, .write_texture => {},
                else => if (plan.first_use == std.math.maxInt(u32)) {
                    plan.first_use = i;
                },
            }
            switch (cmd) {
                .dispatch => {
                    if (!run_open) plan.sections += 1;
                    if (!pass_open) plan.passes += 1;
                    run_open = true;
                    pass_open = true;
                },
                .begin_pass => {
                    plan.sections += 1;
                    plan.passes += 1;
                    run_open = false;
                    pass_open = false;
                },
                .nothing => {
                    run_open = false;
                    pass_open = false;
                },
                .post, .time_sections => {},
                else => pass_open = false,
            }
            switch (cmd) {
                .nothing, .post => {},
                .time_sections => |x| {
                    n_reads += 1;
                    if (n_reads > commands.max_reads) return failed(9, i, "over {d} reads in one list", .{commands.max_reads});
                    timers.append(g.s.gpa, .{ .tag = x.tag, .stamp = x.stamp, .len = 0, .times = true }) catch return failed(8, commands.no_index, "out of memory", .{});
                    plan.timed = true;
                },
                .begin_pass => |b| {
                    const targets = switch (g.passTargets(b, i)) {
                        .ok => |x| x,
                        .bad => |f| return f,
                    };
                    if (skipped == null) if (targets.mismatch()) |m| {
                        skipped = failed(9, i, Mismatch.fmt, m.args());
                    };
                    pass = true;
                    plan.last_work = i;
                },
                .end_pass => pass = false,
                .pipeline => |id| if (g.handles.get(id, .render_pipeline) == null) return failed(9, i, "stale or wrong pipeline {d}", .{id}),
                .group => |x| {
                    const e = g.handles.get(x.group, .bind_group) orelse return failed(9, i, "stale or wrong bind group {d}", .{x.group});
                    if (e.obj.group.group == null) return failed(9, i, "bind group {d} names a resource that is freed", .{x.group});
                    if (x.offsets.len / 4 != e.obj.group.dynamic) return failed(9, i, "{d} dynamic offsets for {d}", .{ x.offsets.len / 4, e.obj.group.dynamic });
                },
                .vertex => |x| if (g.checkSlice(x.buffer, x.offset, i)) |f| return f,
                .index => |x| {
                    if (g.checkSlice(x.buffer, x.offset, i)) |f| return f;
                    if (x.bits != 16 and x.bits != 32) return failed(9, i, "an index of {d} bits", .{x.bits});
                },
                .draw, .draw_indexed, .viewport, .scissor => {},
                .draw_indirect => |x| if (g.checkIndirect(x, 16, i)) |f| return f,
                .draw_indexed_indirect => |x| if (g.checkIndirect(x, 20, i)) |f| return f,
                .write_texture => |x| {
                    if (g.checkWriteTexture(x, i)) |f| return f;
                    plan.upload = std.mem.alignForward(u64, plan.upload, 256) + @as(u64, g.rowsOf(x).pitch()) * g.rowsOf(x).n;
                    plan.last_work = i;
                },
                .later => return failed(3, i, "op 0x{x} is not on {s} yet", .{ r.op, g.s.opts.host }),
                .dispatch => |d| {
                    if (g.checkDispatch(d, i)) |f| return f;
                    plan.last_work = i;
                },
                .write => |w| {
                    const b = g.bufferOf(w.buffer) orelse return staleAt(i, w.buffer);
                    if (w.offset % 4 != 0 or !commands.within(w.offset, w.data.len, b.len)) return failed(9, i, "write {d}+{d} of {d} bytes (offset: a multiple of 4)", .{ w.offset, w.data.len, b.len });
                    plan.upload += commands.pad4(w.data.len);
                    plan.last_work = i;
                },
                .copy => |x| {
                    const from = g.bufferOf(x.source) orelse return staleAt(i, x.source);
                    const to = g.bufferOf(x.target) orelse return staleAt(i, x.target);
                    if (commands.copyRule(from.len, x.source_offset, to.len, x.target_offset, x.len, x.source == x.target)) |why| return failed(9, i, "{s}", .{why});
                    plan.last_work = i;
                },
                .clear => |x| {
                    const b = g.bufferOf(x.buffer) orelse return staleAt(i, x.buffer);
                    switch (commands.clearRule(b.len, x.offset, x.len)) {
                        .size => {},
                        .bad => |why| return failed(9, i, "{s}", .{why}),
                    }
                    plan.last_work = i;
                },
                .read => |x| {
                    const b = g.bufferOf(x.buffer) orelse return staleAt(i, x.buffer);
                    if (x.offset % 4 != 0 or !commands.within(x.offset, x.len, b.len)) return failed(9, i, "read {d}+{d} of {d} bytes (offset: a multiple of 4)", .{ x.offset, x.len, b.len });
                    n_reads += 1;
                    read_bytes += x.len;
                    if (n_reads > commands.max_reads or read_bytes > commands.max_read_bytes) return failed(9, i, "over {d} reads or {d} read bytes in one list", .{ commands.max_reads, commands.max_read_bytes });
                    reads.append(g.s.gpa, .{ .tag = x.tag, .stamp = x.stamp, .len = x.len }) catch return failed(8, commands.no_index, "out of memory", .{});
                    plan.last_read = i;
                },
            }
        }
        if (pass) return failed(9, count, "the list ends inside a render pass", .{});
        // As on the web, the times come after the reads.
        reads.appendSlice(g.s.gpa, timers.items) catch return failed(8, commands.no_index, "out of memory", .{});
        return if (task) skipped else null;
    }

    fn checkSlice(g: *Gpu, id: u64, offset: u64, i: u32) ?Fail {
        const b = g.bufferOf(id) orelse return staleAt(i, id);
        // wgpu takes no empty slice.
        if (offset % 4 != 0 or offset > b.len or offset >= table.pad4(b.len)) return failed(9, i, "offset {d} of {d} bytes (a multiple of 4)", .{ offset, b.len });
        return null;
    }

    /// The `size` bytes of indirect arguments: a live buffer of the `Indirect` usage, an offset
    /// that is a multiple of 4, inside the buffer.
    fn checkIndirect(g: *Gpu, x: commands.Indirect, size: u64, i: u32) ?Fail {
        const b = g.bufferOf(x.buffer) orelse return staleAt(i, x.buffer);
        if (!b.indirect) return failed(9, i, "buffer {d} has no Indirect usage", .{x.buffer});
        if (x.offset % 4 != 0 or !commands.within(x.offset, size, b.len)) return failed(9, i, "indirect {d}+{d} of {d} bytes (offset: a multiple of 4)", .{ x.offset, size, b.len });
        return null;
    }

    fn staleAt(index: u32, id: u64) Fail {
        return failed(9, index, "stale or wrong handle {d}", .{id});
    }

    const Buf = @FieldType(Obj, "buffer");

    fn bufferOf(g: *Gpu, id: u64) ?Buf {
        return (g.handles.get(id, .buffer) orelse return null).obj.buffer;
    }

    fn checkDispatch(g: *Gpu, d: commands.Dispatch, i: u32) ?Fail {
        const pe = g.handles.get(d.pipeline, .pipeline) orelse return staleAt(i, d.pipeline);
        const p = pe.obj.pipeline;
        if (d.n != p.bindings.len) return failed(9, i, "{d} resources for {d} bindings", .{ d.n, p.bindings.len });
        for (p.bindings, 0..) |b, k| {
            const en = d.entry(k);
            const e = g.handles.getAny(en.id) orelse return staleAt(i, en.id);
            switch (e.obj) {
                .buffer => |x| {
                    if (b.access == .surface) return failed(9, i, "binding {d}: a buffer for a surface", .{b.slot});
                    if (d.windows) {
                        switch (commands.window(x.len, en.offset, en.size, b.stride, g.limits.maxStorageBufferBindingSize)) {
                            .size => {},
                            .bad => |why| return failed(9, i, "binding {d}: {s}", .{ b.slot, why }),
                        }
                    } else if ((b.stride > 0 and x.len % b.stride != 0) or commands.pad4(x.len) > g.limits.maxStorageBufferBindingSize) {
                        return failed(9, i, "binding {d}: {d} bytes (stride {d}, largest binding {d})", .{ b.slot, x.len, b.stride, g.limits.maxStorageBufferBindingSize });
                    }
                    // R6: in one dispatch a buffer that is written is not also bound read-only.
                    if (b.access == .read_write) for (p.bindings, 0..) |o, m| {
                        if (o.access == .read and d.entry(m).id == en.id) return failed(9, i, "buffer {d} is bound both read_write and read", .{en.id});
                    };
                },
                .texture, .surface => {
                    if (e.kind == .surface and e.obj.surface.target) return failed(9, i, "binding {d}: " ++ target_kernel, .{b.slot});
                    if (b.access != .surface) return failed(9, i, "binding {d}: a texture for a buffer", .{b.slot});
                    if (en.offset != 0 or en.size != 0) return failed(9, i, "binding {d}: a texture has no window", .{b.slot});
                },
                else => return staleAt(i, en.id),
            }
        }
        if (d.indirect) |x| {
            if (g.checkIndirect(x, 12, i)) |f| return f;
            // The dispatch must not write the buffer that it takes its counts from.
            for (p.bindings, 0..) |b, k| {
                if (b.access == .read_write and d.entry(k).id == x.buffer) return failed(9, i, "the indirect buffer {d} is bound rw in this dispatch", .{x.buffer});
            }
            return null;
        }
        const groups = dispatchGroups(d, p.workgroup);
        const max = g.limits.maxComputeWorkgroupsPerDimension;
        if (groups[0] > max or groups[1] > max or groups[2] > max) return failed(9, i, "{d} by {d} by {d} workgroups, over {d} in one dimension", .{ groups[0], groups[1], groups[2], max });
        return null;
    }

    fn dispatchGroups(d: commands.Dispatch, workgroup: u32) [3]u32 {
        return .{ if (d.invocations) table.workgroups(d.x, workgroup) else d.x, d.y, d.z };
    }

    /// The dispatch of a checked record into the open pass. Its bind group comes from the cache
    /// (bindgroup-cache.md): a list that the frame before also sent makes none.
    fn encodeDispatch(g: *Gpu, pass: c.WGPUComputePassEncoder, d: commands.Dispatch) !void {
        const p = g.handles.get(d.pipeline, .pipeline).?.obj.pipeline;
        lib.wgpuComputePassEncoderSetPipeline(pass, p.p);
        if (p.bindings.len > 0) {
            try g.cache.begin(d.pipeline);
            for (p.bindings, 0..) |b, k| {
                const en = d.entry(k);
                switch (g.handles.getAny(en.id).?.obj) {
                    .buffer => |x| try g.cache.add(en.id, 0, en.offset, g.entrySize(d, x.len, en, b)),
                    .texture => |t| try g.cache.add(en.id, t.gen, 0, 0),
                    .surface => |sf| try g.cache.add(en.id, sf.gen, 0, 0),
                    else => unreachable,
                }
            }
            var owned = false;
            const bg = g.cache.lookup() orelse try g.makeGroup(p, d, &owned);
            if (bg != null) {
                lib.wgpuComputePassEncoderSetBindGroup(pass, 0, bg, 0, null);
                if (owned) lib.wgpuBindGroupRelease(bg);
            }
        }
        g.dispatched_now +|= 1;
        if (d.indirect) |x| return lib.wgpuComputePassEncoderDispatchWorkgroupsIndirect(pass, g.bufferOf(x.buffer).?.b, x.offset);
        const groups = dispatchGroups(d, p.workgroup);
        if (groups[0] > 0 and groups[1] > 0 and groups[2] > 0) lib.wgpuComputePassEncoderDispatchWorkgroups(pass, groups[0], groups[1], groups[2]);
    }

    /// The size of a buffer entry of a dispatch.
    fn entrySize(g: *Gpu, d: commands.Dispatch, len: u64, en: commands.Dispatch.Entry, b: table.Binding) u64 {
        return if (d.windows) commands.window(len, en.offset, en.size, b.stride, g.limits.maxStorageBufferBindingSize).size else commands.pad4(len);
    }

    /// A cache miss: a new bind group, kept under the key of `encodeDispatch`. `owned`: the cache
    /// did not keep it, and the caller releases it after its use.
    fn makeGroup(g: *Gpu, p: Pipeline, d: commands.Dispatch, owned: *bool) !c.WGPUBindGroup {
        const entries = try g.s.gpa.alloc(c.WGPUBindGroupEntry, p.bindings.len);
        defer g.s.gpa.free(entries);
        const views = try g.s.gpa.alloc(c.WGPUTextureView, p.bindings.len);
        defer g.s.gpa.free(views);
        @memset(views, null);
        // The views that the cache did not keep.
        defer for (views) |v| if (v != null) lib.wgpuTextureViewRelease(v);
        for (p.bindings, 0..) |b, k| {
            const en = d.entry(k);
            entries[k] = std.mem.zeroes(c.WGPUBindGroupEntry);
            entries[k].binding = b.slot;
            var own = false;
            switch (g.handles.getAny(en.id).?.obj) {
                .buffer => |x| {
                    entries[k].buffer = x.b;
                    entries[k].offset = en.offset;
                    entries[k].size = g.entrySize(d, x.len, en, b);
                },
                .texture => |t| entries[k].textureView = g.viewWith(en.id, t.gen, t.t, &t.kernelView(), &own),
                .surface => |sf| entries[k].textureView = g.viewOf(en.id, sf.gen, sf.storage, &own),
                else => unreachable,
            }
            if (own) views[k] = entries[k].textureView;
        }
        const bgl = lib.wgpuComputePipelineGetBindGroupLayout(p.p, 0);
        defer if (bgl != null) lib.wgpuBindGroupLayoutRelease(bgl);
        var bgd = std.mem.zeroes(c.WGPUBindGroupDescriptor);
        bgd.layout = bgl;
        bgd.entryCount = entries.len;
        bgd.entries = entries.ptr;
        const bg = lib.wgpuDeviceCreateBindGroup(g.device, &bgd);
        if (bg == null) return null;
        g.made_now +|= 1;
        owned.* = !g.cache.insert(bg);
        return bg;
    }

    fn newBuf(g: *Gpu, size: u64, usage: c.WGPUBufferUsage) c.WGPUBuffer {
        var d = std.mem.zeroes(c.WGPUBufferDescriptor);
        d.usage = usage;
        d.size = size;
        return lib.wgpuDeviceCreateBuffer(g.device, &d);
    }

    /// A free slab of at least `size` bytes; null when the ring is full.
    fn takeSlab(g: *Gpu, size: u64) ?u8 {
        for (&g.slabs, 0..) |*sl, i| {
            if (sl.used) continue;
            if (sl.cap < size) {
                if (sl.buf != null) lib.wgpuBufferRelease(sl.buf);
                sl.cap = std.math.ceilPowerOfTwo(u64, @max(size, 256)) catch return null;
                sl.buf = g.newBuf(sl.cap, c.WGPUBufferUsage_MapRead | c.WGPUBufferUsage_CopyDst);
                if (sl.buf == null) sl.cap = 0;
                if (sl.buf == null) return null;
            }
            sl.used = true;
            sl.done.store(false, .release);
            sl.ok.store(false, .release);
            return @intCast(i);
        }
        return null;
    }

    fn dropSlabs(g: *Gpu) void {
        for (&g.slabs) |*sl| {
            if (sl.buf != null) {
                lib.wgpuBufferDestroy(sl.buf);
                lib.wgpuBufferRelease(sl.buf);
            }
            sl.* = .{};
        }
    }

    fn onSlab(status: c.WGPUMapAsyncStatus, _: c.WGPUStringView, ud1: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        const sl: *Slab = @ptrCast(@alignCast(ud1.?));
        sl.ok.store(status == c.WGPUMapAsyncStatus_Success, .release);
        sl.done.store(true, .release);
    }

    // ------------------------------------------------------------ the staging ring (`Chunk`)

    fn onChunk(status: c.WGPUMapAsyncStatus, _: c.WGPUStringView, ud1: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        const ch: *Chunk = @ptrCast(@alignCast(ud1.?));
        ch.ok.store(status == c.WGPUMapAsyncStatus_Success, .release);
        ch.done.store(true, .release);
    }

    /// The chunks whose map came back are free again (or dropped, when the map failed).
    fn settleChunks(g: *Gpu) void {
        for (&g.chunks) |*ch| {
            if (!ch.pending or !ch.done.load(.acquire)) continue;
            ch.pending = false;
            if (ch.ok.load(.acquire)) {
                if (lib.wgpuBufferGetMappedRange(ch.buf, 0, @intCast(ch.cap))) |p| {
                    ch.ptr = @ptrCast(p);
                    continue;
                }
            }
            dropChunk(ch);
        }
    }

    fn dropChunk(ch: *Chunk) void {
        if (ch.buf != null) {
            lib.wgpuBufferDestroy(ch.buf);
            lib.wgpuBufferRelease(ch.buf);
        }
        ch.* = .{};
    }

    /// All chunks go. `wait`: the device finishes its work first, so a pending map calls back
    /// into `chunks` now and not later (the end of G).
    fn dropChunks(g: *Gpu, wait: bool) void {
        var pending = false;
        for (&g.chunks) |*ch| pending = pending or ch.pending;
        if (wait and pending and g.device != null) {
            _ = devicePoll(g.device, true, null, 0);
            processEvents(g.instance);
        }
        for (&g.chunks) |*ch| dropChunk(ch);
        // A map that the destroy aborted calls back now, while `chunks` is there.
        if (wait and pending and g.instance != null) processEvents(g.instance);
    }

    fn freeChunk(g: *Gpu, len: u64) ?*Chunk {
        var best: ?*Chunk = null;
        for (&g.chunks) |*ch| {
            if (ch.ptr == null or ch.cap < len) continue;
            if (best == null or ch.cap < best.?.cap) best = ch;
        }
        return best;
    }

    /// A free mapped chunk of at least `len` bytes, or a new one; null when all are in use (the
    /// list writes through the queue). Never waits for the GPU.
    fn takeChunk(g: *Gpu, len: u64) ?*Chunk {
        if (g.s.opts.no_ring) return null;
        g.settleChunks();
        if (g.freeChunk(len)) |ch| return ch;
        var pending = false;
        for (&g.chunks) |*ch| pending = pending or ch.pending;
        if (pending) {
            // Maps of finished submissions come back with no wait.
            _ = devicePoll(g.device, false, null, 0);
            processEvents(g.instance);
            g.settleChunks();
            if (g.freeChunk(len)) |ch| return ch;
        }
        // An empty slot, else a free chunk that is too small.
        var slot: ?*Chunk = null;
        for (&g.chunks) |*ch| if (ch.buf == null) {
            slot = ch;
            break;
        };
        if (slot == null) for (&g.chunks) |*ch| if (ch.ptr != null) {
            slot = ch;
            break;
        };
        const ch = slot orelse return null;
        dropChunk(ch);
        const cap = std.math.ceilPowerOfTwo(u64, @max(len, min_chunk)) catch return null;
        var d = std.mem.zeroes(c.WGPUBufferDescriptor);
        d.usage = c.WGPUBufferUsage_MapWrite | c.WGPUBufferUsage_CopySrc;
        d.size = cap;
        d.mappedAtCreation = 1;
        ch.buf = lib.wgpuDeviceCreateBuffer(g.device, &d);
        if (ch.buf == null) return null;
        ch.cap = cap;
        ch.ptr = @ptrCast(lib.wgpuBufferGetMappedRange(ch.buf, 0, @intCast(cap)) orelse {
            dropChunk(ch);
            return null;
        });
        g.chunks_made_now += 1;
        return ch;
    }

    /// After the last submission that reads `ch`: map it again; its callback frees it. A large
    /// chunk goes (wgpu keeps it until the submission is done).
    fn recycleChunk(ch: *Chunk) void {
        if (ch.cap > max_kept_chunk) {
            lib.wgpuBufferRelease(ch.buf);
            ch.* = .{};
            return;
        }
        ch.pending = true;
        ch.done.store(false, .release);
        ch.ok.store(false, .release);
        var info = std.mem.zeroes(c.WGPUBufferMapCallbackInfo);
        info.mode = c.WGPUCallbackMode_AllowProcessEvents;
        info.callback = onChunk;
        info.userdata1 = ch;
        _ = lib.wgpuBufferMapAsync(ch.buf, c.WGPUMapMode_Write, 0, @intCast(ch.cap), info);
    }

    /// `data` to `to` at `at` through the queue (wgpu copies it), padded with zeros to 4 bytes.
    fn queueBytes(g: *Gpu, to: c.WGPUBuffer, at: u64, data: []const u8) void {
        const whole = data.len & ~@as(usize, 3);
        if (whole > 0) lib.wgpuQueueWriteBuffer(g.queue, to, at, data.ptr, whole);
        if (whole < data.len) {
            var tail: [4]u8 = @splat(0);
            @memcpy(tail[0 .. data.len - whole], data[whole..]);
            lib.wgpuQueueWriteBuffer(g.queue, to, at + whole, &tail, 4);
        }
    }

    /// The payloads of a checked list that go through the queue, before its submission. The
    /// queue runs them after the earlier submissions, so those keep what they read.
    fn flushQueued(g: *Gpu) void {
        for (g.queued.items) |q| switch (q) {
            .buffer => |x| g.queueBytes(x.to, x.at, x.data),
            .texture => |x| {
                var layout = std.mem.zeroes(c.WGPUTexelCopyBufferLayout);
                layout.bytesPerRow = x.bytes_per_row;
                layout.rowsPerImage = x.rows;
                lib.wgpuQueueWriteTexture(g.queue, &x.to, x.data.ptr, x.data.len, &layout, &x.size);
            },
        };
        g.queued.clearRetainingCapacity();
    }

    /// An upload buffer of at least `len` bytes, for the payloads of a list with no free chunk.
    fn sizeUpload(g: *Gpu, len: u64) bool {
        if (g.upload_cap < len) {
            if (g.upload != null) lib.wgpuBufferRelease(g.upload);
            g.upload_cap = std.math.ceilPowerOfTwo(u64, @max(len, 4096)) catch return false;
            g.upload = g.newBuf(g.upload_cap, c.WGPUBufferUsage_CopySrc | c.WGPUBufferUsage_CopyDst);
            if (g.upload == null) g.upload_cap = 0;
            if (g.upload == null) return false;
        }
        return true;
    }

    fn endPass(pass: *c.WGPUComputePassEncoder) void {
        if (pass.* == null) return;
        lib.wgpuComputePassEncoderEnd(pass.*);
        lib.wgpuComputePassEncoderRelease(pass.*);
        pass.* = null;
    }

    fn finish(enc: c.WGPUCommandEncoder) c.WGPUCommandBuffer {
        const cmd = lib.wgpuCommandEncoderFinish(enc, null);
        lib.wgpuCommandEncoderRelease(enc);
        return cmd;
    }

    /// Encode and submit a checked list. A frame list ends its first submission after its last
    /// `ReadBuffer` (R13), so the map does not wait for the work that follows.
    /// One walk of the list: `plan` (from `check`) gives the split, the reads and the upload size.
    fn encode(g: *Gpu, list: []const u8, frame_no: u64, ticket: u64, reads: *std.ArrayList(Pending), send: ?u64, plan: Plan, clock: ?*const times_api.Api) ?Answer {
        const oom = "out of memory";
        var bytes: u64 = 0;
        for (reads.items) |*x| {
            x.at = bytes;
            // Map offsets are multiples of 8.
            bytes += (commands.pad4(x.len) + 7) & ~@as(u64, 7);
        }
        // `TimeSections`: the timestamps go into the slab behind the reads, each pass a pair.
        const timed = plan.timed or (clock != null and plan.passes > 0);
        const sections: ?Times = if (timed) g.sectionTimes(plan.passes) else null;
        const n_timed: u32 = if (sections) |t| @min(plan.passes, t.passes) else 0;
        var spans: std.ArrayList(u32) = .empty;
        defer spans.deinit(g.s.gpa);
        const spans_at = bytes;
        bytes += @as(u64, n_timed) * time_bytes;
        spans.ensureTotalCapacity(g.s.gpa, n_timed) catch return g.reject(failed(8, commands.no_index, oom, .{}), frame_no, ticket, reads);
        if (n_timed > 0) for (reads.items) |*x| if (x.times) {
            x.len = plan.sections * 8;
        };
        // The timestamps of a timed list come at its end, so it has no split.
        const split: ?u32 = if (!timed and ticket == 0 and plan.last_read != null and plan.last_read.? < plan.last_work) plan.last_read else null;

        const times: ?Times = if (send != null) g.times else null;
        const timing: u64 = if (times != null) time_bytes else 0;
        var slab: ?u8 = null;
        // A task waits until its list has run, so it takes a slab with no reads too. `park` saw a
        // free slab for it: null here is out of memory, and the list does not run.
        if (bytes > 0 or ticket != 0) {
            slab = g.takeSlab(@max(bytes + timing, 4));
            if (slab == null and ticket != 0) return g.reject(failed(8, commands.no_index, "out of memory: no readback buffer", .{}), frame_no, ticket, reads);
            // A full ring: the list runs, its reads are refused.
            if (slab == null) for (reads.items) |*x| {
                x.status = 12;
            };
        }
        // The payloads: once into a free chunk of the staging ring; with none, through the queue
        // (P5). Before the sink: the ring may poll the device.
        const chunk: ?*Chunk = if (plan.upload > 0) g.takeChunk(plan.upload) else null;
        g.ring_miss_now = plan.upload > 0 and chunk == null;
        g.queued.clearRetainingCapacity();
        const serial = g.cache.nextList();
        const scoped = ticket != 0 or g.frameScopes();
        if (scoped) g.push() else g.sink.open();
        defer sink_now = null;
        var ok = plan.upload == 0 or chunk != null or g.sizeUpload(plan.upload);
        // The staging buffer of the copy commands: the chunk, else the upload buffer.
        const up_buf = if (chunk) |ch| ch.buf else g.upload;
        // The temporary buffers of the copies within one buffer.
        var temps: std.ArrayList(c.WGPUBuffer) = .empty;
        defer {
            for (temps.items) |t| lib.wgpuBufferRelease(t);
            temps.deinit(g.s.gpa);
        }
        var first: c.WGPUCommandBuffer = null;
        var enc = lib.wgpuDeviceCreateCommandEncoder(g.device, null);
        var pass: c.WGPUComputePassEncoder = null;
        var draw: c.WGPURenderPassEncoder = null;
        defer endDraw(&draw);
        // The sections so far, and whether the last one is an open run of dispatches.
        var section: u32 = 0;
        var run_open = false;
        if (times) |t| mark(t, enc, 0);
        var up_at: u64 = 0;
        var n_read: usize = 0;
        var it = commands.Iterator.init(list) catch unreachable;
        while (ok) {
            const r = (it.next() catch unreachable) orelse break;
            switch (commands.decode(r) catch unreachable) {
                .dispatch => |d| {
                    if (!run_open) section += 1;
                    run_open = true;
                    if (pass == null) {
                        var stamps: c.WGPUPassTimestampWrites = undefined;
                        var cd = std.mem.zeroes(c.WGPUComputePassDescriptor);
                        cd.timestampWrites = nextSpan(sections, &spans, n_timed, section - 1, &stamps);
                        pass = lib.wgpuCommandEncoderBeginComputePass(enc, &cd);
                    }
                    g.encodeDispatch(pass, d) catch {
                        ok = false;
                    };
                },
                .write => |w| {
                    endPass(&pass);
                    const n = commands.pad4(w.data.len);
                    const to = g.bufferOf(w.buffer).?.b;
                    g.payload_now += w.data.len;
                    g.copied_now += w.data.len;
                    const write_ns = times_api.start(clock);
                    defer times_api.end(clock, .write, write_ns);
                    if (chunk) |ch| {
                        @memcpy(ch.ptr.?[@intCast(up_at)..][0..w.data.len], w.data);
                        @memset(ch.ptr.?[@intCast(up_at + w.data.len)..@intCast(up_at + n)], 0);
                    } else if (r.index < plan.first_use) {
                        // Nothing before it in the list uses the GPU: straight to the buffer.
                        if (n > 0) g.queued.append(g.s.gpa, .{ .buffer = .{ .to = to, .at = w.offset, .data = w.data } }) catch {
                            ok = false;
                        };
                        continue;
                    } else if (n > 0) g.queued.append(g.s.gpa, .{ .buffer = .{ .to = g.upload, .at = up_at, .data = w.data } }) catch {
                        ok = false;
                    };
                    if (n > 0) lib.wgpuCommandEncoderCopyBufferToBuffer(enc, up_buf, up_at, to, w.offset, n);
                    up_at += n;
                },
                .copy => |x| {
                    endPass(&pass);
                    const from = g.bufferOf(x.source).?.b;
                    const to = g.bufferOf(x.target).?.b;
                    if (x.len == 0) {} else if (x.source != x.target) {
                        lib.wgpuCommandEncoderCopyBufferToBuffer(enc, from, x.source_offset, to, x.target_offset, x.len);
                    } else {
                        // WebGPU does not copy a buffer onto itself: through a temporary one.
                        const t = g.newBuf(x.len, c.WGPUBufferUsage_CopySrc | c.WGPUBufferUsage_CopyDst);
                        if (t != null) temps.append(g.s.gpa, t) catch lib.wgpuBufferRelease(t);
                        ok = t != null;
                        if (ok) {
                            lib.wgpuCommandEncoderCopyBufferToBuffer(enc, from, x.source_offset, t, 0, x.len);
                            lib.wgpuCommandEncoderCopyBufferToBuffer(enc, t, 0, to, x.target_offset, x.len);
                        }
                    }
                },
                .clear => |x| {
                    endPass(&pass);
                    const b = g.bufferOf(x.buffer).?;
                    const n = commands.clearRule(b.len, x.offset, x.len).size;
                    if (n > 0) lib.wgpuCommandEncoderClearBuffer(enc, b.b, x.offset, n);
                },
                .read => |x| {
                    endPass(&pass);
                    if (slab) |s| {
                        if (x.len > 0) lib.wgpuCommandEncoderCopyBufferToBuffer(enc, g.bufferOf(x.buffer).?.b, x.offset, g.slabs[s].buf, reads.items[n_read].at, commands.pad4(x.len));
                    }
                    n_read += 1;
                },
                .begin_pass => |b| {
                    endPass(&pass);
                    run_open = false;
                    section += 1;
                    const to = g.passTargets(b, r.index).ok;
                    // The records of a skipped pass find no render pass.
                    if (to.mismatch()) |m| {
                        var text: [128]u8 = undefined;
                        const why = std.fmt.bufPrint(&text, "command {d}: " ++ Mismatch.fmt, .{r.index} ++ m.args()) catch &text;
                        g.report(commands.pass_invalid, 0, why);
                    } else {
                        if (clock) |t| {
                            const size = to.color orelse to.depth.?;
                            t.pass(@intCast(spans.items.len), .{ .width = size.w, .height = size.h, .has_color = to.color != null, .has_depth = to.depth != null });
                        }
                        var stamps: c.WGPUPassTimestampWrites = undefined;
                        draw = g.beginDraw(enc, b, to, nextSpan(sections, &spans, n_timed, section - 1, &stamps));
                        for ([_]?Attached{ to.color, to.resolve }) |a| switch (g.handles.getAny((a orelse continue).id).?.obj) {
                            .surface => |sf| sf.picture = if (ticket == 0) .listed else .new,
                            else => {},
                        };
                    }
                },
                .end_pass => endDraw(&draw),
                .pipeline => |id| if (draw != null) lib.wgpuRenderPassEncoderSetPipeline(draw, g.handles.get(id, .render_pipeline).?.obj.render.p),
                .group => |x| if (draw != null) {
                    // Words of the list: their address may not be a multiple of 4.
                    var offsets: [16]u32 = undefined;
                    const n = @min(x.offsets.len / 4, offsets.len);
                    for (offsets[0..n], 0..) |*o, k| o.* = commands.word(x.offsets, k);
                    lib.wgpuRenderPassEncoderSetBindGroup(draw, x.index, g.handles.get(x.group, .bind_group).?.obj.group.group, n, &offsets);
                },
                .vertex => |x| if (draw != null) lib.wgpuRenderPassEncoderSetVertexBuffer(draw, x.slot, g.bufferOf(x.buffer).?.b, x.offset, c.WGPU_WHOLE_SIZE),
                .index => |x| if (draw != null) lib.wgpuRenderPassEncoderSetIndexBuffer(draw, g.bufferOf(x.buffer).?.b, if (x.bits == 16) c.WGPUIndexFormat_Uint16 else c.WGPUIndexFormat_Uint32, x.offset, c.WGPU_WHOLE_SIZE),
                .draw => |n| if (draw != null) lib.wgpuRenderPassEncoderDraw(draw, n[0], n[1], n[2], n[3]),
                .draw_indexed => |x| if (draw != null) lib.wgpuRenderPassEncoderDrawIndexed(draw, x.indices, x.instances, x.first, x.base, x.first_instance),
                .draw_indirect => |x| if (draw != null) lib.wgpuRenderPassEncoderDrawIndirect(draw, g.bufferOf(x.buffer).?.b, x.offset),
                .draw_indexed_indirect => |x| if (draw != null) lib.wgpuRenderPassEncoderDrawIndexedIndirect(draw, g.bufferOf(x.buffer).?.b, x.offset),
                .viewport => |v| if (draw != null) lib.wgpuRenderPassEncoderSetViewport(draw, v[0], v[1], v[2], v[3], v[4], v[5]),
                .scissor => |x| if (draw != null) lib.wgpuRenderPassEncoderSetScissorRect(draw, x[0], x[1], x[2], x[3]),
                .write_texture => |w| {
                    endPass(&pass);
                    const rows = g.rowsOf(w);
                    const row = rows.bytes;
                    const to = textureAt(g.handles.get(w.texture, .texture).?.obj.texture.t, w.level, w.layer, w.x, w.y);
                    const size: c.WGPUExtent3D = .{ .width = w.w, .height = w.h, .depthOrArrayLayers = 1 };
                    g.payload_now += @as(u64, row) * rows.n;
                    g.copied_now += @as(u64, row) * rows.n;
                    if (chunk == null and r.index < plan.first_use) {
                        // Straight to the texture, in the rows of the list.
                        g.queued.append(g.s.gpa, .{ .texture = .{ .to = to, .size = size, .bytes_per_row = w.bytes_per_row, .rows = rows.n, .data = w.data } }) catch {
                            ok = false;
                        };
                        continue;
                    }
                    const pitch = rows.pitch();
                    up_at = std.mem.alignForward(u64, up_at, 256);
                    for (0..rows.n) |y| {
                        const from_row = w.data[y * w.bytes_per_row ..][0..row];
                        const at = up_at + y * pitch;
                        if (chunk) |ch| {
                            @memcpy(ch.ptr.?[@intCast(at)..][0..row], from_row);
                        } else g.queued.append(g.s.gpa, .{ .buffer = .{ .to = g.upload, .at = at, .data = from_row } }) catch {
                            ok = false;
                        };
                    }
                    var from = std.mem.zeroes(c.WGPUTexelCopyBufferInfo);
                    from.buffer = up_buf;
                    from.layout.offset = up_at;
                    from.layout.bytesPerRow = pitch;
                    from.layout.rowsPerImage = rows.n;
                    lib.wgpuCommandEncoderCopyBufferToTexture(enc, &from, &to, &size);
                    up_at += @as(u64, pitch) * rows.n;
                },
                // A mark starts a new section.
                .nothing => if (sections != null) {
                    endPass(&pass);
                    run_open = false;
                },
                .post, .time_sections, .later => {},
            }
            if (split == r.index) {
                endPass(&pass);
                first = finish(enc);
                enc = lib.wgpuDeviceCreateCommandEncoder(g.device, null);
            }
        }
        endPass(&pass);
        if (sections) |t| if (slab) |s| if (spans.items.len > 0) {
            const n: u32 = @intCast(spans.items.len);
            lib.wgpuCommandEncoderResolveQuerySet(enc, t.set, 0, 2 * n, t.resolved, 0);
            lib.wgpuCommandEncoderCopyBufferToBuffer(enc, t.resolved, 0, g.slabs[s].buf, spans_at, @as(u64, n) * time_bytes);
        };
        if (ticket != 0 and bytes == 0) if (slab) |s| lib.wgpuCommandEncoderClearBuffer(enc, g.slabs[s].buf, 0, 4);
        if (times) |t| if (slab) |s| {
            mark(t, enc, 1);
            lib.wgpuCommandEncoderResolveQuerySet(enc, t.set, 0, 2, t.resolved, 0);
            lib.wgpuCommandEncoderCopyBufferToBuffer(enc, t.resolved, 0, g.slabs[s].buf, bytes, time_bytes);
        };
        const last = finish(enc);
        defer lib.wgpuCommandBufferRelease(last);
        defer if (first != null) lib.wgpuCommandBufferRelease(first);
        const err = if (scoped) g.pop() else g.sink.answer(g.s.gpa);
        if (err != null or !ok) {
            // Its new bind groups may be error objects.
            g.cache.evictBorn(serial);
            if (slab) |s| g.slabs[s].used = false;
            // A chunk that was not submitted stays mapped and free; nothing was queued.
            g.queued.clearRetainingCapacity();
            var f = failed(8, commands.no_index, oom, .{});
            if (err) |e| {
                var x = e;
                f = failed(x.status, commands.no_index, "{s}", .{x.text[0..@min(x.text.len, 200)]});
                x.deinit(g.s.gpa);
            }
            // A sent list: an error that only the GPU library finds is the answer of its wait
            // (design 5.3 rule 4). Nothing of it ran.
            if (send) |scope| {
                const a = g.reject(f, frame_no, ticket, reads).?;
                return g.addSent(ticket, scope, reads.items.len > 0, a);
            }
            return g.reject(f, frame_no, ticket, reads);
        }
        // The payloads through the queue, and the chunk unmapped: before the submission that reads them.
        const flush_ns = times_api.start(clock);
        g.flushQueued();
        if (chunk) |ch| {
            lib.wgpuBufferUnmap(ch.buf);
            ch.ptr = null;
        }
        times_api.end(clock, .write, flush_ns);
        const submit_ns = times_api.start(clock);
        if (first != null) lib.wgpuQueueSubmit(g.queue, 1, &first) else lib.wgpuQueueSubmit(g.queue, 1, &last);
        const at = monoNs();
        const used = @max(bytes + timing, 4);
        if (slab) |s| g.mapSlab(s, used);
        if (first != null) lib.wgpuQueueSubmit(g.queue, 1, &last);
        times_api.end(clock, .submit, submit_ns);
        // The chunk is free again when its map after this submission comes back.
        if (chunk) |ch| recycleChunk(ch);
        g.submitted_now = scoped or !g.sink.hit;
        if (!scoped and g.sink.hit) {
            // An error that only the submission found: the report, and the reads answer 9.
            sink_now = null;
            g.cache.evictBorn(serial);
            g.report(commands.command_invalid, commands.no_index, g.sink.buf[0..g.sink.len]);
            for (reads.items) |*x| if (x.status == 200) {
                x.status = 9;
            };
        }
        g.s.lock.lock();
        g.s.submits += if (first != null) 2 else 1;
        g.s.lock.unlock();
        const has_reads = reads.items.len > 0;
        // Out of memory: the times of the list are 0.
        const of_passes: Spans = .{ .at = spans_at, .sections = spans.toOwnedSlice(g.s.gpa) catch &.{} };
        g.queueBatch(.{ .spans = of_passes, .slab = slab, .ticket = ticket, .frame = frame_no, .used = used, .sent = send != null, .timed = times != null, .submit_ns = at }, reads) catch {
            g.s.gpa.free(of_passes.sections);
            // The slab stays used until the end: its map is pending.
            if (send) |scope| return g.addSent(ticket, scope, has_reads, .{ .status = 8 });
            if (ticket != 0) return .{ .status = 8 };
        };
        if (send) |scope| return g.addSent(ticket, scope, has_reads, null);
        return null;
    }

    /// The timestamps of the next pass of a timed list, which is in section `section`; null when
    /// the list is not timed or all `max` pairs are used.
    fn nextSpan(times: ?Times, spans: *std.ArrayList(u32), max: u32, section: u32, out: *c.WGPUPassTimestampWrites) ?*const c.WGPUPassTimestampWrites {
        const t = times orelse return null;
        if (spans.items.len >= max) return null;
        const i: u32 = @intCast(spans.items.len);
        spans.appendAssumeCapacity(section);
        out.* = std.mem.zeroes(c.WGPUPassTimestampWrites);
        out.querySet = t.set;
        out.beginningOfPassWriteIndex = 2 * i;
        out.endOfPassWriteIndex = 2 * i + 1;
        return out;
    }

    fn mapSlab(g: *Gpu, s: u8, used: u64) void {
        var info = std.mem.zeroes(c.WGPUBufferMapCallbackInfo);
        info.mode = c.WGPUCallbackMode_AllowProcessEvents;
        info.callback = onSlab;
        info.userdata1 = &g.slabs[s];
        _ = lib.wgpuBufferMapAsync(g.slabs[s].buf, c.WGPUMapMode_Read, 0, @intCast(used), info);
    }

    /// Run the callbacks of the maps without waiting, and give the batches that are ready, the
    /// oldest first.
    fn poll(g: *Gpu) void {
        if (g.inflight.items.len > 0 and g.device != null) {
            _ = devicePoll(g.device, false, null, 0);
            processEvents(g.instance);
        }
        g.settleChunks();
        if (g.isLost() and !g.lost_done) g.lose();
        while (!g.hold and g.inflight.items.len > 0) {
            if (g.inflight.items[0].slab) |s| if (!g.slabs[s].done.load(.acquire)) break;
            const b = g.inflight.orderedRemove(0);
            g.deliver(b);
        }
        if (g.news) {
            g.news = false;
            g.s.opts.wake(g.s.opts.ctx, 0);
        }
    }

    /// The device is lost: every pending read is lost with it. The report goes first, so that a
    /// host that takes the reads has it too.
    fn lose(g: *Gpu) void {
        g.lost_done = true;
        g.cache.clear();
        g.hold = false;
        if (g.framed) g.report(commands.device_lost, 0, g.lost_buf[0..g.lost_len]);
        for (g.inflight.items) |*b| {
            b.slab = null;
            for (b.reads) |*r| if (r.status == 200) {
                r.status = 11;
            };
            b.lost = true;
        }
        g.dropSlabs();
        g.dropChunks(false);
    }

    fn freeBatch(g: *Gpu, b: Batch) void {
        g.s.gpa.free(b.reads);
        g.s.gpa.free(b.spans.sections);
    }

    /// Append the answer of the read `r` of a batch whose slab is `mapped`.
    fn putRead(g: *Gpu, out: *std.ArrayList(u8), b: Batch, r: Pending, mapped: []const u8) !void {
        if (r.status != 200 or r.len == 0) return commands.putReadback(out, g.s.gpa, r.tag, r.stamp, b.frame, r.status, "");
        if (mapped.len == 0) return commands.putReadback(out, g.s.gpa, r.tag, r.stamp, b.frame, 11, "");
        if (!r.times) return commands.putReadback(out, g.s.gpa, r.tag, r.stamp, b.frame, 200, mapped[@intCast(r.at)..][0..r.len]);
        const ns = try g.s.gpa.alloc(u64, r.len / 8);
        defer g.s.gpa.free(ns);
        @memset(ns, 0);
        const pairs = mapped[@intCast(b.spans.at)..];
        for (b.spans.sections, 0..) |section, i| ns[section] += g.nsOf(ticksOf(pairs[i * time_bytes ..][0..time_bytes]));
        // Every host of this file is little endian, as the wire.
        return commands.putReadback(out, g.s.gpa, r.tag, r.stamp, b.frame, 200, std.mem.sliceAsBytes(ns));
    }

    /// The times of the passes of a frame list.
    fn reportPasses(g: *Gpu, t: *const times_api.Api, b: Batch, mapped: []const u8) void {
        if (mapped.len == 0 or b.spans.sections.len == 0) return;
        const pairs = mapped[@intCast(b.spans.at)..];
        var first: u64 = std.math.maxInt(u64);
        var last: u64 = 0;
        for (0..b.spans.sections.len) |i| {
            const pair = pairs[i * time_bytes ..][0..time_bytes];
            first = @min(first, std.mem.readInt(u64, pair[0..8], .little));
            last = @max(last, std.mem.readInt(u64, pair[8..16], .little));
            t.add(.pass, @intCast(i), g.nsOf(ticksOf(pair)));
        }
        t.add(.gpu, 0, g.nsOf(last -| first));
    }

    fn deliver(g: *Gpu, b: Batch) void {
        defer g.freeBatch(b);
        var mapped: []const u8 = "";
        if (b.slab) |s| {
            if (g.slabs[s].ok.load(.acquire)) {
                if (lib.wgpuBufferGetConstMappedRange(g.slabs[s].buf, 0, @intCast(b.used))) |ptr| mapped = @as([*]const u8, @ptrCast(ptr))[0..@intCast(b.used)];
            }
        }
        defer if (b.slab) |s| {
            const sl = &g.slabs[s];
            if (sl.ok.load(.acquire)) lib.wgpuBufferUnmap(sl.buf);
            sl.used = false;
            if (b.raw != null and sl.cap > max_kept_slab) {
                lib.wgpuBufferDestroy(sl.buf);
                lib.wgpuBufferRelease(sl.buf);
                sl.* = .{};
            }
        };
        // `busy_ns` (design 6): the GPU's timestamps of a sent list; else the clock, the end minus
        // the later of the submit and the end of the list before it on this device.
        var busy: u64 = 0;
        if (b.slab != null) {
            const now = monoNs();
            busy = now -| @max(b.submit_ns, g.last_end_ns);
            g.last_end_ns = now;
        }
        if (b.dropped) return;
        if (b.raw) |n| return g.s.answer(b.ticket, g.rawAnswer(b, mapped, n));
        const stamped = if (b.timed and mapped.len >= time_bytes) g.gpuNs(mapped[mapped.len - time_bytes ..]) else null;
        if (b.sent) return g.sentDone(b.ticket, g.taskAnswer(b, mapped, .{ .ns = stamped orelse busy, .exact = stamped != null }));
        if (b.ticket != 0) return g.s.answer(b.ticket, g.taskAnswer(b, mapped, null));
        g.s.lock.lock();
        defer g.s.lock.unlock();
        if (times_api.api()) |t| g.reportPasses(t, b, mapped);
        for (b.reads) |r| g.putRead(&g.s.arrivals, b, r, mapped) catch break;
        g.news = g.news or b.reads.len > 0;
        g.s.answers_cv.broadcast();
    }

    /// The answer of a task's list (136) or dispatch (125): its readbacks; with `busy`, a sent
    /// list's "BUSY_NS\tEXACT" (EXACT 1: from the GPU's timestamps).
    fn taskAnswer(g: *Gpu, b: Batch, mapped: []const u8, busy: ?Busy) Answer {
        if (b.lost) return g.textAnswer(11, "{s}", .{g.lost_buf[0..g.lost_len]});
        if (b.slab != null and mapped.len == 0) return g.textAnswer(11, "the reads of the list did not map", .{});
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(g.s.gpa);
        for (b.reads) |r| g.putRead(&out, b, r, mapped) catch return .{ .status = 8 };
        const body = out.toOwnedSlice(g.s.gpa) catch return .{ .status = 8 };
        if (busy) |x| {
            const text = std.fmt.allocPrint(g.s.gpa, "{d}\t{d}", .{ x.ns, @intFromBool(x.exact) }) catch {
                g.s.gpa.free(body);
                return .{ .status = 8 };
            };
            return .{ .status = 200, .body = body, .text = text };
        }
        return .{ .status = 200, .body = body };
    }

    // ---------------------------------------------------------------- sent lists (design 5)

    /// A kind 125 or 136 that cannot run now goes to `parked` (true): when no slab is free, when
    /// a parked request waits for one before it, or (a send) when `ahead` lists of its task are
    /// not finished. The check of a list comes when it runs, after that wait (rule 2).
    fn park(g: *Gpu, j: *Job) bool {
        g.s.lock.lock();
        defer g.s.lock.unlock();
        var wait = !g.placeFree(j) or !g.slabFree();
        if (!wait) for (g.s.parked.items) |*p| if (g.placeFree(p)) {
            wait = true;
            break;
        };
        if (!wait) return false;
        g.s.parked.append(g.s.gpa, j.*) catch return false;
        j.text = &.{};
        j.body = &.{};
        j.held = null;
        return true;
    }

    /// The parked requests that can run now, in ask order (after each poll).
    fn unpark(g: *Gpu) void {
        while (true) {
            g.s.lock.lock();
            var job: ?Job = null;
            for (g.s.parked.items, 0..) |*p, i| {
                if (!g.placeFree(p)) continue;
                if (!g.slabFree() and !g.isLost()) break;
                job = g.s.parked.orderedRemove(i);
                break;
            }
            g.s.lock.unlock();
            var j = job orelse return;
            j.unparked = true;
            g.run(&j);
            g.s.dropJob(&j);
        }
    }

    fn slabFree(g: *const Gpu) bool {
        for (&g.slabs) |*sl| if (!sl.used) return true;
        return false;
    }

    /// A send (136, `num` 1 to 4) has its place: fewer than `ahead` lists of its task run.
    fn placeFree(g: *const Gpu, j: *const Job) bool {
        if (j.kind != 136 or j.num == 0) return true;
        var n: u64 = 0;
        for (g.sent.items) |x| {
            if (x.scope == j.scope and !x.done) n += 1;
        }
        return n < @min(j.num, max_ahead);
    }

    /// A list was sent: the answer of its send (200, `num` its ticket). `done`: it failed already.
    fn addSent(g: *Gpu, id: u64, scope: u64, reads: bool, done: ?Answer) Answer {
        g.sent.append(g.s.gpa, .{ .id = id, .scope = scope, .reads = reads, .done = done != null, .answer = done orelse .{ .status = 0 } }) catch {
            if (done) |d| {
                var x = d;
                x.deinit(g.s.gpa);
            }
            return .{ .status = 8 };
        };
        if (done != null) g.keepSent(scope);
        return .{ .status = 200, .num = id };
    }

    /// A sent list finished: its waiter gets the answer, else its task keeps it.
    fn sentDone(g: *Gpu, id: u64, a: Answer) void {
        for (g.sent.items, 0..) |*x, i| if (x.id == id) {
            if (x.waiter != 0) {
                const w = x.waiter;
                _ = g.sent.orderedRemove(i);
                return g.s.answer(w, a);
            }
            x.done = true;
            x.answer = a;
            return g.keepSent(x.scope);
        };
        // Its scope ended, or no memory for its `Sent`.
        var x = a;
        if (x.status != 200) unwaited(x.text);
        x.deinit(g.s.gpa);
    }

    /// At most `max_sent_done` finished lists of a task: past that the oldest one with no read
    /// goes (rule 7).
    fn keepSent(g: *Gpu, scope: u64) void {
        var n: usize = 0;
        var oldest: ?usize = null;
        for (g.sent.items, 0..) |x, i| if (x.scope == scope and x.done) {
            n += 1;
            if (oldest == null and !x.reads) oldest = i;
        };
        if (n <= max_sent_done) return;
        var x = g.sent.orderedRemove(oldest orelse return);
        if (x.answer.status != 200) unwaited(x.answer.text);
        x.answer.deinit(g.s.gpa);
    }

    /// Kind 138: `num` the ticket of a sent list of this task. Its answer now, or null when it
    /// is not finished (then `sentDone` answers).
    fn waitSent(g: *Gpu, j: *Job) ?Answer {
        for (g.sent.items, 0..) |*x, i| if (x.id == j.num and x.scope == j.scope) {
            if (x.waiter != 0) return g.textAnswer(9, "wait: the list {d} has a wait already", .{j.num});
            if (!x.done) {
                x.waiter = j.ticket;
                return null;
            }
            const a = x.answer;
            _ = g.sent.orderedRemove(i);
            return a;
        };
        return g.textAnswer(9, "wait: no sent list {d} of this task (waited for, dropped, or never sent)", .{j.num});
    }

    /// The task scope ended: its sent lists go (a list on the GPU runs to its end), its parked
    /// requests and waits answer 2.
    fn endSent(g: *Gpu, scope: u64) void {
        var i: usize = 0;
        while (i < g.sent.items.len) {
            var x = g.sent.items[i];
            if (x.scope != scope) {
                i += 1;
                continue;
            }
            _ = g.sent.orderedRemove(i);
            if (x.waiter != 0) g.s.answer(x.waiter, .{ .status = 2 });
            if (x.done and x.answer.status != 200) unwaited(x.answer.text);
            x.answer.deinit(g.s.gpa);
            for (g.inflight.items) |*b| if (b.sent and b.ticket == x.id) {
                b.dropped = true;
            };
        }
        var gone: std.ArrayList(u64) = .empty;
        defer gone.deinit(g.s.gpa);
        g.s.lock.lock();
        i = 0;
        while (i < g.s.parked.items.len) {
            if (g.s.parked.items[i].scope != scope) {
                i += 1;
                continue;
            }
            var j = g.s.parked.orderedRemove(i);
            g.s.dropJob(&j);
            gone.append(g.s.gpa, j.ticket) catch {};
        }
        g.s.lock.unlock();
        for (gone.items) |t| g.s.answer(t, .{ .status = 2 });
    }

    /// The wgpu format of each `table.formats` entry, in its order.
    const wgpu_formats = [table.formats.len]c.WGPUTextureFormat{
        c.WGPUTextureFormat_R8Unorm,
        c.WGPUTextureFormat_RG8Unorm,
        c.WGPUTextureFormat_RGBA8Unorm,
        c.WGPUTextureFormat_RGBA8UnormSrgb,
        c.WGPUTextureFormat_BGRA8Unorm,
        c.WGPUTextureFormat_BGRA8UnormSrgb,
        c.WGPUTextureFormat_RG16Float,
        c.WGPUTextureFormat_RGBA16Float,
        c.WGPUTextureFormat_R32Float,
        c.WGPUTextureFormat_RGBA32Float,
        c.WGPUTextureFormat_Depth32Float,
        c.WGPUTextureFormat_Depth24PlusStencil8,
        c.WGPUTextureFormat_RG11B10Ufloat,
        c.WGPUTextureFormat_BC5RGUnorm,
        c.WGPUTextureFormat_BC7RGBAUnorm,
        c.WGPUTextureFormat_BC7RGBAUnormSrgb,
        c.WGPUTextureFormat_ASTC4x4Unorm,
        c.WGPUTextureFormat_ASTC4x4UnormSrgb,
        c.WGPUTextureFormat_EACRG11Unorm,
    };

    // Kind 131: `num` WIDTH * 2^32 + HEIGHT, `text` "FORMAT\tUSAGE\tMIPS\tOWNER\tDIMENSION\tLAYERS\t
    // DEPTH\tSAMPLES\tGENERATE", `body` the bytes of 6.4 (levels, slices, tight rows). With a tenth
    // field (table.zig `Follow`) the size is that of a surface, and the answer has `text` "W\tH".
    fn texture(g: *Gpu, j: *Job) Answer {
        var t = table.parseTexture(j.num, j.text) catch return g.textAnswer(9, "texture {s}", .{j.text});
        const owner = g.ownerOf(t.owner, j.scope) orelse return g.textAnswer(9, "owner {s}", .{t.owner});
        if (t.follow) |f| {
            const sf = (g.handles.get(f.surface, .surface) orelse return g.stale(f.surface)).obj.surface;
            t.w = f.size(sf.w);
            t.h = f.size(sf.h);
        }
        if (table.textureUnsupported(t, j.body.len, g.features)) |why| return g.textAnswer(3, "{s}: {s} on {s}", .{ t.info().name, why, g.s.opts.host });
        if (j.body.len > 0 and j.body.len != t.uploadLen()) return g.textAnswer(9, "{d} bytes for a {s} texture of {d} bytes", .{ j.body.len, t.info().name, t.uploadLen() });
        g.push();
        const tex = g.newTextureOf(t, if (j.body.len > 0) c.WGPUTextureUsage_CopyDst else 0);
        if (tex != null and j.body.len > 0) g.writeLevels(tex, t, j.body) catch {
            _ = g.pop();
            lib.wgpuTextureRelease(tex);
            return .{ .status = 8 };
        };
        if (g.pop()) |err| {
            if (tex != null) lib.wgpuTextureRelease(tex);
            return err;
        }
        if (tex == null) return .{ .status = 8 };
        const id = g.handles.add(.texture, owner, .{ .texture = .{ .t = tex, .w = t.w, .h = t.h, .format = t.format, .usage = t.usage, .mips = t.mips, .layers = t.layers, .samples = t.samples, .dim = t.dim, .follow = t.follow } }) catch {
            lib.wgpuTextureRelease(tex);
            return .{ .status = 8 };
        };
        if (t.follow == null) return .{ .status = 200, .num = id };
        const size = std.fmt.allocPrint(g.s.gpa, "{d}\t{d}", .{ t.w, t.h }) catch {
            _ = g.handles.free(id);
            return .{ .status = 8 };
        };
        return .{ .status = 200, .num = id, .text = size };
    }

    fn newTextureOf(g: *Gpu, t: table.TextureSpec, extra: c.WGPUTextureUsage) c.WGPUTexture {
        var d = std.mem.zeroes(c.WGPUTextureDescriptor);
        d.usage = textureUsage(t.usage) | extra;
        d.dimension = if (t.dim == .D3) c.WGPUTextureDimension_3D else c.WGPUTextureDimension_2D;
        d.size = .{ .width = t.w, .height = t.h, .depthOrArrayLayers = t.slices(0) };
        d.format = wgpu_formats[t.format];
        d.mipLevelCount = t.mips;
        d.sampleCount = t.samples;
        return lib.wgpuDeviceCreateTexture(g.device, &d);
    }

    fn textureAt(t: c.WGPUTexture, level: u32, layer: u32, x: u32, y: u32) c.WGPUTexelCopyTextureInfo {
        var to = std.mem.zeroes(c.WGPUTexelCopyTextureInfo);
        to.texture = t;
        to.mipLevel = level;
        to.origin = .{ .x = x, .y = y, .z = layer };
        to.aspect = c.WGPUTextureAspect_All;
        return to;
    }

    /// The surface `id` has a new size: its textures of `follow!` are made again under their
    /// handles, with no contents, and then the bind groups that name one. A texture that cannot be
    /// made keeps its old size, so its passes are skipped with a report.
    fn followSurface(g: *Gpu, id: u32, sf: *const Surface) void {
        var changed = false;
        var textures = g.handles.map.iterator();
        while (textures.next()) |e| if (e.value_ptr.kind == .texture) {
            const t = &e.value_ptr.obj.texture;
            const f = t.follow orelse continue;
            const w = f.size(sf.w);
            const h = f.size(sf.h);
            if (f.surface != id or (w == t.w and h == t.h)) continue;
            g.push();
            const made = g.newTextureOf(.{ .w = w, .h = h, .format = t.format, .usage = t.usage, .mips = t.mips, .owner = "", .dim = t.dim, .layers = t.layers, .depth = 1, .samples = t.samples, .generate = false }, 0);
            if (g.pop()) |err| {
                g.report(commands.command_invalid, commands.no_index, err.text);
                var x = err;
                x.deinit(g.s.gpa);
                if (made != null) lib.wgpuTextureRelease(made);
                continue;
            }
            if (made == null) continue;
            g.cache.evictId(@intCast(e.key_ptr.*));
            lib.wgpuTextureDestroy(t.t);
            lib.wgpuTextureRelease(t.t);
            t.t = made;
            t.w = w;
            t.h = h;
            t.gen = g.nextGen();
            changed = true;
        };
        if (!changed) return;
        var groups = g.handles.map.iterator();
        while (groups.next()) |e| if (e.value_ptr.kind == .bind_group) {
            const x = &e.value_ptr.obj.group;
            const r = x.recipe orelse continue;
            if (x.group != null) lib.wgpuBindGroupRelease(x.group);
            x.group = null;
            switch (g.makeBindGroup(r.layout, r.slots, r.bound)) {
                .ok => |made| x.group = made,
                .err => |err| {
                    var a = err;
                    a.deinit(g.s.gpa);
                },
            }
        };
    }

    fn dropRecipe(g: *Gpu, r: *Recipe) void {
        lib.wgpuBindGroupLayoutRelease(r.layout);
        g.s.gpa.free(r.slots);
        g.s.gpa.free(r.bound);
        g.s.gpa.destroy(r);
    }

    /// Write the levels of `body` (6.4); with GENERATE, make the others on the CPU from level 0.
    /// wgpuQueueWriteTexture takes tight rows: the 256-byte row alignment is for buffer copies only.
    fn writeLevels(g: *Gpu, tex: c.WGPUTexture, t: table.TextureSpec, body: []const u8) !void {
        const f = t.info();
        var made: ?[]u8 = null;
        defer if (made) |m| g.s.gpa.free(m);
        var off: usize = 0;
        var i: u32 = 0;
        while (i < t.mips) : (i += 1) {
            const lw = table.TextureSpec.level(t.w, i);
            const lh = table.TextureSpec.level(t.h, i);
            const bytes: []const u8 = if (i < t.sent()) body[off..][0..@intCast(t.levelLen(i))] else blk: {
                const prev = if (made) |m| m else body[0..@intCast(t.levelLen(0))];
                const next = try table.halve(g.s.gpa, prev, table.TextureSpec.level(t.w, i - 1), table.TextureSpec.level(t.h, i - 1), t.slices(i - 1), t.dim == .D3, f.px, f.srgb);
                if (made) |m| g.s.gpa.free(m);
                made = next;
                break :blk next;
            };
            off += bytes.len;
            g.writeTight(textureAt(tex, i, 0, 0, 0), f, lw, lh, t.slices(i), bytes);
        }
    }

    /// Write texels in tight rows through the queue. `w` and `h` round up to whole blocks.
    fn writeTight(g: *Gpu, to: c.WGPUTexelCopyTextureInfo, f: table.FormatInfo, w: u32, h: u32, slices: u32, bytes: []const u8) void {
        var lay = std.mem.zeroes(c.WGPUTexelCopyBufferLayout);
        lay.bytesPerRow = f.blocks(w) * f.px;
        lay.rowsPerImage = f.blocks(h);
        const size: c.WGPUExtent3D = .{ .width = f.blocks(w) * f.block, .height = f.blocks(h) * f.block, .depthOrArrayLayers = slices };
        lib.wgpuQueueWriteTexture(g.queue, &to, bytes.ptr, bytes.len, &lay, &size);
    }

    // Kind 145 on the GPU thread: `text` is INTO of packages/core/Asset.roc, `body` the bytes of the
    // slice after its codec: those of a buffer, or tight rows of texels, one level after the other.
    // The host reads the file, decodes, and sends the bytes with `submitHeld`.
    fn uploadInto(g: *Gpu, text: []const u8, body: []const u8) Answer {
        const into = table.parseInto(text) catch return g.textAnswer(9, "upload into {s}", .{text});
        switch (into) {
            .about => |id| return g.aboutInto(id),
            .range => |x| return g.write(x.buffer, x.at, body),
            .levels => |x| {
                const t = switch (g.uploadTarget(x.texture, x.layer)) {
                    .ok => |t| t,
                    .err => |a| return a,
                };
                const f = t.info();
                if (x.count == 0 or @as(u64, x.first) + x.count > t.mips) return g.textAnswer(9, "levels {d}+{d} of a texture with {d}", .{ x.first, x.count, t.mips });
                var want: u64 = 0;
                for (x.first..x.first + x.count) |i| want += levelBytes(t, @intCast(i));
                if (body.len != want) return g.textAnswer(9, "{d} bytes for {d} levels of {d} bytes", .{ body.len, x.count, want });
                g.push();
                var at: usize = 0;
                for (x.first..x.first + x.count) |i| {
                    const level: u32 = @intCast(i);
                    const n: usize = @intCast(levelBytes(t, level));
                    g.writeTight(textureAt(t.t, level, x.layer, 0, 0), f, table.TextureSpec.level(t.w, level), table.TextureSpec.level(t.h, level), 1, body[at..][0..n]);
                    at += n;
                }
            },
            .rect => |x| {
                const t = switch (g.uploadTarget(x.texture, x.layer)) {
                    .ok => |t| t,
                    .err => |a| return a,
                };
                const f = t.info();
                if (x.level >= t.mips or (x.mips and x.level > 0)) return g.textAnswer(9, "level {d} of a texture with {d}", .{ x.level, t.mips });
                const w = table.TextureSpec.level(t.w, x.level);
                const h = table.TextureSpec.level(t.h, x.level);
                if (x.x % f.block != 0 or x.y % f.block != 0 or x.w % f.block != 0 or x.h % f.block != 0) return g.textAnswer(9, "a part that is not in blocks of {d} texels", .{f.block});
                if (x.w == 0 or x.h == 0 or @as(u64, x.x) + x.w > f.blocks(w) * f.block or @as(u64, x.y) + x.h > f.blocks(h) * f.block) return g.textAnswer(9, "a part {d},{d} {d}x{d} of a {d}x{d} texture", .{ x.x, x.y, x.w, x.h, w, h });
                const want = @as(u64, f.blocks(x.w)) * f.blocks(x.h) * f.px;
                if (body.len != want) return g.textAnswer(9, "{d} bytes for a part of {d} bytes", .{ body.len, want });
                const whole = x.w == t.w and x.h == t.h;
                if (x.mips and t.mips > 1 and !(whole and f.cpu_mips)) return g.textAnswer(3, "{s}: smaller levels only from a whole 8-bit picture on {s}", .{ f.name, g.s.opts.host });
                g.push();
                g.writeTight(textureAt(t.t, x.level, x.layer, x.x, x.y), f, x.w, x.h, 1, body);
                if (x.mips) g.writeSmaller(t, x.layer, body) catch {
                    if (g.pop()) |err| {
                        var a = err;
                        a.deinit(g.s.gpa);
                    }
                    return .{ .status = 8 };
                };
            },
        }
        return g.pop() orelse .{ .status = 200 };
    }

    /// What an upload in parts must know before its first part: "buffer LEN", or
    /// "texture W H LEVELS LAYERS PX BLOCK USAGE FORMAT", with the numbers of `table.FormatInfo` and
    /// the usage of kind 131.
    fn aboutInto(g: *Gpu, id: u32) Answer {
        if (g.handles.get(id, .buffer)) |e| return g.textAnswer(200, "buffer {d}", .{e.obj.buffer.len});
        const t = switch (g.uploadTarget(id, 0)) {
            .ok => |t| t,
            .err => |a| return a,
        };
        const f = t.info();
        return g.textAnswer(200, "texture {d} {d} {d} {d} {d} {d} {d} {s}", .{ t.w, t.h, t.mips, t.layers, f.px, f.block, t.usage, f.name });
    }

    /// Levels 1 and up of one layer, from the texels of level 0.
    fn writeSmaller(g: *Gpu, t: Texture, layer: u32, level0: []const u8) !void {
        const f = t.info();
        var prev: ?[]u8 = null;
        defer if (prev) |p| g.s.gpa.free(p);
        for (1..t.mips) |i| {
            const level: u32 = @intCast(i);
            const next = try table.halve(g.s.gpa, prev orelse level0, table.TextureSpec.level(t.w, level - 1), table.TextureSpec.level(t.h, level - 1), 1, false, f.px, f.srgb);
            if (prev) |p| g.s.gpa.free(p);
            prev = next;
            g.writeTight(textureAt(t.t, level, layer, 0, 0), f, table.TextureSpec.level(t.w, level), table.TextureSpec.level(t.h, level), 1, next);
        }
    }

    fn uploadTarget(g: *Gpu, id: u32, layer: u32) union(enum) { ok: Texture, err: Answer } {
        const t = (g.handles.get(id, .texture) orelse return .{ .err = g.stale(id) }).obj.texture;
        if (!canWrite(t)) return .{ .err = g.textAnswer(9, "texture {d}: " ++ write_needs, .{id}) };
        if (layer >= t.layers) return .{ .err = g.textAnswer(9, "layer {d} of {d}", .{ layer, t.layers }) };
        return .{ .ok = t };
    }

    fn levelBytes(t: Texture, i: u32) u64 {
        const f = t.info();
        return @as(u64, f.blocks(table.TextureSpec.level(t.w, i))) * f.blocks(table.TextureSpec.level(t.h, i)) * f.px;
    }

    // ---------------------------------------------------------------- render (kinds 132, 134, 135)

    fn compareOf(x: ?table.Compare) c.WGPUCompareFunction {
        return switch (x orelse return c.WGPUCompareFunction_Undefined) {
            .Less => c.WGPUCompareFunction_Less,
            .LessEqual => c.WGPUCompareFunction_LessEqual,
            .Equal => c.WGPUCompareFunction_Equal,
            .GreaterEqual => c.WGPUCompareFunction_GreaterEqual,
            .Greater => c.WGPUCompareFunction_Greater,
            .NotEqual => c.WGPUCompareFunction_NotEqual,
            .Always => c.WGPUCompareFunction_Always,
            .Never => c.WGPUCompareFunction_Never,
        };
    }

    fn addressOf(x: table.Wrap) c.WGPUAddressMode {
        return switch (x) {
            .Clamp => c.WGPUAddressMode_ClampToEdge,
            .Repeat => c.WGPUAddressMode_Repeat,
            .Mirror => c.WGPUAddressMode_MirrorRepeat,
        };
    }

    // Kind 132 (table.parseSampler).
    fn sampler(g: *Gpu, text: []const u8) Answer {
        const s = table.parseSampler(text);
        var d = std.mem.zeroes(c.WGPUSamplerDescriptor);
        d.addressModeU = addressOf(s.wrap[0]);
        d.addressModeV = addressOf(s.wrap[1]);
        d.addressModeW = addressOf(s.wrap[2]);
        d.magFilter = if (s.linear) c.WGPUFilterMode_Linear else c.WGPUFilterMode_Nearest;
        d.minFilter = d.magFilter;
        d.mipmapFilter = if (s.linear) c.WGPUMipmapFilterMode_Linear else c.WGPUMipmapFilterMode_Nearest;
        d.lodMinClamp = s.lod_min;
        d.lodMaxClamp = s.lod_max;
        d.compare = compareOf(s.compare);
        d.maxAnisotropy = s.anisotropy;
        g.push();
        const made = lib.wgpuDeviceCreateSampler(g.device, &d);
        if (g.pop()) |err| {
            if (made != null) lib.wgpuSamplerRelease(made);
            return err;
        }
        if (made == null) return .{ .status = 8 };
        const id = g.handles.add(.sampler, .app, .{ .sampler = made }) catch {
            lib.wgpuSamplerRelease(made);
            return .{ .status = 8 };
        };
        return .{ .status = 200, .num = id };
    }

    fn layoutEntry(s: table.Slot) c.WGPUBindGroupLayoutEntry {
        var e = std.mem.zeroes(c.WGPUBindGroupLayoutEntry);
        e.binding = s.binding;
        e.visibility = switch (s.stages) {
            .Vertex => c.WGPUShaderStage_Vertex,
            .Fragment => c.WGPUShaderStage_Fragment,
            .Both => c.WGPUShaderStage_Vertex | c.WGPUShaderStage_Fragment,
        };
        switch (s.kind) {
            .Uniform, .Storage => {
                e.buffer.type = if (s.kind == .Uniform) c.WGPUBufferBindingType_Uniform else c.WGPUBufferBindingType_ReadOnlyStorage;
                e.buffer.hasDynamicOffset = @intFromBool(s.dynamic);
                e.buffer.minBindingSize = s.min_size;
            },
            .Texture2d, .Texture2dArray, .TextureDepth => {
                e.texture.sampleType = if (s.kind == .TextureDepth) c.WGPUTextureSampleType_Depth else c.WGPUTextureSampleType_Float;
                e.texture.viewDimension = if (s.kind == .Texture2dArray) c.WGPUTextureViewDimension_2DArray else c.WGPUTextureViewDimension_2D;
            },
            .Sampler => e.sampler.type = c.WGPUSamplerBindingType_Filtering,
            .CompareSampler => e.sampler.type = c.WGPUSamplerBindingType_Comparison,
        }
        return e;
    }

    fn blendOf(mode: table.Blend) c.WGPUBlendState {
        const one = c.WGPUBlendFactor_One;
        const src = if (mode == .Alpha) c.WGPUBlendFactor_SrcAlpha else one;
        const dst = if (mode == .Alpha or mode == .Premultiplied) c.WGPUBlendFactor_OneMinusSrcAlpha else one;
        return .{
            .color = .{ .operation = c.WGPUBlendOperation_Add, .srcFactor = @intCast(src), .dstFactor = @intCast(dst) },
            .alpha = .{ .operation = c.WGPUBlendOperation_Add, .srcFactor = one, .dstFactor = @intCast(dst) },
        };
    }

    // Kind 134: `num` the count, `body` the shapes (`table.Shapes`). The answer has a U32 handle for
    // each, in `body`. Each is cached by its shape and source, so the shapes before a wrong one
    // stay in the cache, but this call gives no handle. Null: `settle` answers.
    fn renderPipelines(g: *Gpu, j: *Job) ?Answer {
        var ask: Ask = .{ .ticket = j.ticket };
        g.shapesOf(j, &ask.parts) catch {
            g.dropAsk(ask);
            return .{ .status = 8 };
        };
        return g.start(ask);
    }

    /// The answer, or null and `settle` answers.
    fn start(g: *Gpu, ask: Ask) ?Answer {
        if (ask.ready()) return g.answerAsk(ask);
        g.asks.append(g.s.gpa, ask) catch {
            g.dropAsk(ask);
            return .{ .status = 8 };
        };
        return null;
    }

    fn shapesOf(g: *Gpu, j: *Job, parts: *std.ArrayList(Ask.Part)) error{OutOfMemory}!void {
        const gpa = g.s.gpa;
        var shapes: table.Shapes = .{ .body = j.body };
        var n: u64 = 0;
        while (shapes.next() catch {
            return parts.append(gpa, .{ .err = g.textAnswer(9, "the shapes do not fit their body", .{}) });
        }) |x| : (n += 1) {
            try parts.ensureUnusedCapacity(gpa, 1);
            const part = try g.renderPipeline(x.source, x.text);
            parts.appendAssumeCapacity(part);
            if (part == .err) return;
        }
        if (n != j.num) return parts.append(gpa, .{ .err = g.textAnswer(9, "{d} shapes for a count of {d}", .{ n, j.num }) });
    }

    fn renderPipeline(g: *Gpu, source: []const u8, text: []const u8) error{OutOfMemory}!Ask.Part {
        var arena: std.heap.ArenaAllocator = .init(g.s.gpa);
        errdefer arena.deinit();
        const shape = table.parseShape(arena.allocator(), try arena.allocator().dupe(u8, text)) catch |e| {
            if (e == error.OutOfMemory) return error.OutOfMemory;
            arena.deinit();
            return .{ .err = g.textAnswer(9, "a shape that this host does not know", .{}) };
        };
        if (!g.features.rg11b10) for (shape.targets) |t| if (t.format == .Rg11b10Float) {
            arena.deinit();
            return .{ .err = g.textAnswer(3, "Rg11b10Float: this device cannot draw into this format on {s}", .{g.s.opts.host}) };
        };
        const key = try std.mem.concat(g.s.gpa, u8, &.{ "render\x00", text, "\x00", source });
        return g.partOf(key, arena, .{ .render = shape }, source);
    }

    /// The pipeline of `key`: a handle that is there, or one that is made. Takes `key` and `arena`, also on
    /// an error.
    fn partOf(g: *Gpu, key: []u8, arena: std.heap.ArenaAllocator, what: @FieldType(Make, "what"), source: []const u8) error{OutOfMemory}!Ask.Part {
        const gpa = g.s.gpa;
        var kept = false;
        var mine = arena;
        defer if (!kept) {
            gpa.free(key);
            mine.deinit();
        };
        if (g.handles.cached(key)) |id| return .{ .id = id };
        for (g.makes.items) |m| if ((!m.done.load(.acquire) or m.result != .id) and std.mem.eql(u8, m.key, key)) {
            m.users += 1;
            return .{ .make = m };
        };
        const m = try gpa.create(Make);
        errdefer gpa.destroy(m);
        try g.makes.ensureUnusedCapacity(gpa, 1);
        const id = g.handles.reserve() catch return error.OutOfMemory;
        // The job of `source` ends before the helper does.
        m.* = .{ .gpa = gpa, .device = g.device, .saved = g.saved, .arena = mine, .key = key, .source = key[key.len - source.len ..], .what = what, .id = id, .users = 1 };
        try g.pool.add(m);
        g.makes.appendAssumeCapacity(m);
        kept = true;
        return .{ .make = m };
    }

    /// Answer the requests whose pipelines are made (each round).
    fn settle(g: *Gpu) void {
        g.pool.step();
        var i: usize = 0;
        while (i < g.asks.items.len) {
            if (!g.asks.items[i].ready()) {
                i += 1;
                continue;
            }
            const ask = g.asks.orderedRemove(i);
            g.s.answer(ask.ticket, g.answerAsk(ask));
        }
        i = 0;
        while (i < g.makes.items.len) {
            const m = g.makes.items[i];
            if (m.users > 0 or !m.done.load(.acquire)) {
                i += 1;
                continue;
            }
            _ = g.makes.orderedRemove(i);
            m.deinit();
        }
    }

    /// The answer of a request that is ready. Its pipelines go into the handle table here, so a
    /// handle is never older than the answer that gives it.
    fn answerAsk(g: *Gpu, ask: Ask) Answer {
        defer g.dropAsk(ask);
        if (g.isLost()) return g.textAnswer(11, "{s}", .{g.lost_buf[0..g.lost_len]});
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(g.s.gpa);
        for (ask.parts.items) |x| {
            const handle: u32 = switch (x) {
                .id => |id| id,
                .err => |a| return .{ .status = a.status, .text = g.s.gpa.dupe(u8, a.text) catch &.{} },
                .make => |m| made: {
                    switch (m.result) {
                        inline .render, .compute => |p, tag| {
                            const render = tag == .render;
                            g.handles.addPipeline(m.id, if (render) .render_pipeline else .pipeline, m.key, if (render) .{ .render = p } else .{ .pipeline = p }) catch {
                                if (render) dropRender(g.s.gpa, p) else dropCompute(g.s.gpa, p);
                                // The table took the key, also here.
                                m.key = &.{};
                                m.result = .{ .err = .{ .status = 8 } };
                                return .{ .status = 8 };
                            };
                            m.result = .{ .id = m.id };
                        },
                        .err => |a| return .{ .status = a.status, .text = g.s.gpa.dupe(u8, a.text) catch &.{} },
                        .id => {},
                        .none => unreachable,
                    }
                    break :made m.result.id;
                },
            };
            if (ask.one) return .{ .status = 200, .num = handle };
            var word: [4]u8 = undefined;
            std.mem.writeInt(u32, &word, handle, .little);
            out.appendSlice(g.s.gpa, &word) catch return .{ .status = 8 };
        }
        return .{ .status = 200, .body = out.toOwnedSlice(g.s.gpa) catch return .{ .status = 8 } };
    }

    /// `settle` frees a pipeline that no request waits for any more.
    fn dropAsk(g: *Gpu, ask: Ask) void {
        var parts = ask.parts;
        for (parts.items) |*x| switch (x.*) {
            .id => {},
            .make => |m| m.users -= 1,
            .err => |*a| a.deinit(g.s.gpa),
        };
        parts.deinit(g.s.gpa);
    }

    // Kind 135: `num` the pipeline, `text` the group index, `body` one line for each slot.
    fn bindGroup(g: *Gpu, j: *Job) Answer {
        const pe = g.handles.get(j.num, .render_pipeline) orelse return g.stale(j.num);
        const p = pe.obj.render;
        const index = std.fmt.parseInt(usize, j.text, 10) catch std.math.maxInt(usize);
        if (index >= p.groups.len) return g.textAnswer(9, "the pipeline has no group {s}", .{j.text});
        const slots = p.groups[index];
        var bound: std.ArrayList(table.Bound) = .empty;
        defer bound.deinit(g.s.gpa);
        var follows = false;
        var lines = std.mem.splitScalar(u8, j.body, '\n');
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            const b = table.parseBound(line) orelse return g.textAnswer(9, "entry {d}: {s}", .{ bound.items.len, line });
            if (g.handles.get(b.id, .texture)) |x| follows = follows or x.obj.texture.follow != null;
            bound.append(g.s.gpa, b) catch return .{ .status = 8 };
        }
        const made = switch (g.makeBindGroup(p.layouts[index], slots, bound.items)) {
            .ok => |x| x,
            .err => |a| return a,
        };
        var x: BindGroup = .{ .group = made, .dynamic = 0 };
        for (slots) |s| x.dynamic += @intFromBool(s.dynamic);
        if (follows) x.recipe = g.newRecipe(p.layouts[index], slots, bound.items) catch {
            lib.wgpuBindGroupRelease(made);
            return .{ .status = 8 };
        };
        const id = g.handles.add(.bind_group, .app, .{ .group = x }) catch {
            lib.wgpuBindGroupRelease(made);
            if (x.recipe) |r| g.dropRecipe(r);
            return .{ .status = 8 };
        };
        return .{ .status = 200, .num = id };
    }

    fn newRecipe(g: *Gpu, layout: c.WGPUBindGroupLayout, slots: []const table.Slot, bound: []const table.Bound) !*Recipe {
        const r = try g.s.gpa.create(Recipe);
        errdefer g.s.gpa.destroy(r);
        r.slots = try g.s.gpa.dupe(table.Slot, slots);
        errdefer g.s.gpa.free(r.slots);
        r.bound = try g.s.gpa.dupe(table.Bound, bound);
        r.layout = layout;
        lib.wgpuBindGroupLayoutAddRef(layout);
        return r;
    }

    /// The bind group of `bound` for `slots`, or why it cannot be made.
    fn makeBindGroup(g: *Gpu, layout: c.WGPUBindGroupLayout, slots: []const table.Slot, bound: []const table.Bound) union(enum) { ok: c.WGPUBindGroup, err: Answer } {
        if (bound.len != slots.len) return .{ .err = g.textAnswer(9, "{d} entries for {d} slots", .{ bound.len, slots.len }) };
        const entries = g.s.gpa.alloc(c.WGPUBindGroupEntry, slots.len) catch return .{ .err = .{ .status = 8 } };
        defer g.s.gpa.free(entries);
        const views = g.s.gpa.alloc(c.WGPUTextureView, slots.len) catch return .{ .err = .{ .status = 8 } };
        defer g.s.gpa.free(views);
        @memset(views, null);
        defer for (views) |v| if (v != null) lib.wgpuTextureViewRelease(v);
        for (slots, bound, entries, views, 0..) |slot, b, *e, *v, i| {
            e.* = std.mem.zeroes(c.WGPUBindGroupEntry);
            e.binding = slot.binding;
            const want = slot.kind.bound();
            const kind_: table.Kind = switch (want) {
                .Tex => .texture,
                .Samp => .sampler,
                .Buf => .buffer,
            };
            const live = if (b.kind == want) g.handles.get(b.id, kind_) else null;
            const x = live orelse return .{ .err = g.textAnswer(9, "entry {d}: it needs a live {s}", .{ i, @tagName(kind_) }) };
            switch (x.obj) {
                .texture => |t| {
                    var d = std.mem.zeroes(c.WGPUTextureViewDescriptor);
                    d.mipLevelCount = c.WGPU_MIP_LEVEL_COUNT_UNDEFINED;
                    d.arrayLayerCount = c.WGPU_ARRAY_LAYER_COUNT_UNDEFINED;
                    // An array of one layer has a 2D view by default.
                    if (slot.kind == .Texture2dArray) d.dimension = c.WGPUTextureViewDimension_2DArray;
                    if (slot.kind == .TextureDepth) d.aspect = c.WGPUTextureAspect_DepthOnly;
                    if (slot.kind == .TextureDepth and !t.isDepth()) return .{ .err = g.textAnswer(9, "entry {d}: {s} is not a depth texture", .{ i, t.info().name }) };
                    v.* = lib.wgpuTextureCreateView(t.t, &d);
                    e.textureView = v.*;
                },
                .sampler => |s| e.sampler = s,
                .buffer => |buf| {
                    const size = if (b.size == 0) buf.len -| b.offset else b.size;
                    if (size == 0 or b.offset +| size > buf.len) return .{ .err = g.textAnswer(9, "entry {d}: {d}+{d} of {d} bytes", .{ i, b.offset, b.size, buf.len }) };
                    e.buffer = buf.b;
                    e.offset = b.offset;
                    e.size = size;
                },
                else => unreachable,
            }
        }
        var d = std.mem.zeroes(c.WGPUBindGroupDescriptor);
        d.layout = layout;
        d.entryCount = entries.len;
        d.entries = entries.ptr;
        g.push();
        const made = lib.wgpuDeviceCreateBindGroup(g.device, &d);
        if (g.pop()) |err| {
            if (made != null) lib.wgpuBindGroupRelease(made);
            return .{ .err = err };
        }
        return if (made == null) .{ .err = .{ .status = 8 } } else .{ .ok = made };
    }

    // ---------------------------------------------------------------- render passes

    /// A texture of a pass. `id` and `gen`: the key of its view in the cache (P14). `part`: it has
    /// more than one level or layer.
    const Attached = struct { tex: c.WGPUTexture, w: u32, h: u32, format: usize = table.screen_format, samples: u32 = 1, id: u32 = 0, gen: u32 = 0, part: bool = false };

    /// Two textures of a pass with another size: the pass is skipped.
    const Mismatch = struct {
        what: []const u8,
        a: Attached,
        color: Attached,

        const fmt = "a {d}x{d} {s} for a {d}x{d} target";

        fn args(m: Mismatch) struct { u32, u32, []const u8, u32, u32 } {
            return .{ m.a.w, m.a.h, m.what, m.color.w, m.color.h };
        }
    };

    const Targets = struct {
        color: ?Attached = null,
        resolve: ?Attached = null,
        depth: ?Attached = null,

        fn mismatch(t: Targets) ?Mismatch {
            const color = t.color orelse return null;
            if (t.depth) |d| if (d.w != color.w or d.h != color.h) return .{ .what = "depth texture", .a = d, .color = color };
            if (t.resolve) |r| if (r.w != color.w or r.h != color.h) return .{ .what = "resolve target", .a = r, .color = color };
            return null;
        }
    };

    /// The textures of the pass of record `i`, or why no device can run it.
    fn passTargets(g: *Gpu, b: commands.BeginPass, i: u32) union(enum) { ok: Targets, bad: Fail } {
        if (b.rule()) |why| return .{ .bad = failed(9, i, "{s}", .{why}) };
        var t: Targets = .{};
        if (b.color != 0) t.color = g.passColor(b.color) orelse return .{ .bad = failed(9, i, "target {d}: not a Target surface or texture", .{b.color}) };
        if (b.resolve != 0) {
            const r = g.passColor(b.resolve) orelse return .{ .bad = failed(9, i, "resolve target {d}: not a Target surface or texture", .{b.resolve}) };
            if (t.color.?.samples == 1) return .{ .bad = failed(9, i, "a resolve of a target with one sample", .{}) };
            if (r.samples != 1) return .{ .bad = failed(9, i, "resolve target {d} has {d} samples", .{ b.resolve, r.samples }) };
            if (r.format != t.color.?.format) return .{ .bad = failed(9, i, "a resolve of {s} into {s}", .{ table.formats[t.color.?.format].name, table.formats[r.format].name }) };
            t.resolve = r;
        }
        if (b.depth != 0) {
            const d = g.passDepth(b.depth) orelse return .{ .bad = failed(9, i, "depth texture {d}: not a live depth texture with Target usage", .{b.depth}) };
            if (t.color) |to| if (d.samples != to.samples) return .{ .bad = failed(9, i, "a depth texture with {d} samples for a target with {d}", .{ d.samples, to.samples }) };
            t.depth = d;
        }
        return .{ .ok = t };
    }

    /// The color target of a pass: a `Target` surface, or a color texture with `Target` usage.
    fn passColor(g: *Gpu, id: u32) ?Attached {
        const e = g.handles.getAny(id) orelse return null;
        switch (e.obj) {
            .surface => |sf| return if (sf.target) .{ .tex = sf.storage, .w = sf.w, .h = sf.h, .id = id, .gen = sf.gen } else null,
            .texture => |t| return if (t.isDepth()) null else attached(id, t),
            else => return null,
        }
    }

    fn passDepth(g: *Gpu, id: u32) ?Attached {
        const t = (g.handles.get(id, .texture) orelse return null).obj.texture;
        return if (t.isDepth()) attached(id, t) else null;
    }

    fn attached(id: u32, t: Texture) ?Attached {
        if (t.usage & 4 == 0 or t.dim == .D3) return null;
        return .{ .tex = t.t, .w = t.w, .h = t.h, .format = t.format, .samples = t.samples, .id = id, .gen = t.gen, .part = t.mips > 1 or t.dim != .D2 };
    }

    /// The views of the textures come from the cache (P14).
    fn beginDraw(g: *Gpu, enc: c.WGPUCommandEncoder, b: commands.BeginPass, to: Targets, stamps: ?*const c.WGPUPassTimestampWrites) c.WGPURenderPassEncoder {
        const Begin = commands.BeginPass;
        // The views that the cache did not keep: color, resolve, depth.
        var own: [3]c.WGPUTextureView = @splat(null);
        defer for (own) |v| if (v != null) lib.wgpuTextureViewRelease(v);
        var views: [3]c.WGPUTextureView = @splat(null);
        for ([_]?Attached{ to.color, to.resolve, to.depth }, &views, &own) |a, *v, *o| {
            var mine = false;
            v.* = g.attachmentView(a orelse continue, &mine);
            if (mine) o.* = v.*;
        }
        var rp = std.mem.zeroes(c.WGPURenderPassDescriptor);
        rp.timestampWrites = stamps;
        var att = std.mem.zeroes(c.WGPURenderPassColorAttachment);
        if (to.color != null) {
            att.view = views[0];
            att.resolveTarget = views[1];
            att.depthSlice = std.math.maxInt(u32);
            att.loadOp = if (b.has(Begin.keep_color)) c.WGPULoadOp_Load else c.WGPULoadOp_Clear;
            att.storeOp = if (b.has(Begin.drop_color)) c.WGPUStoreOp_Discard else c.WGPUStoreOp_Store;
            att.clearValue = .{ .r = b.clear[0], .g = b.clear[1], .b = b.clear[2], .a = b.clear[3] };
            rp.colorAttachmentCount = 1;
            rp.colorAttachments = &att;
        }
        var z = std.mem.zeroes(c.WGPURenderPassDepthStencilAttachment);
        if (to.depth) |d| {
            z.view = views[2];
            z.depthLoadOp = if (b.has(Begin.keep_depth)) c.WGPULoadOp_Load else c.WGPULoadOp_Clear;
            z.depthStoreOp = if (b.has(Begin.drop_depth)) c.WGPUStoreOp_Discard else c.WGPUStoreOp_Store;
            z.depthClearValue = b.depth_clear;
            if (std.mem.eql(u8, table.formats[d.format].name, "Depth24Stencil8")) {
                z.stencilLoadOp = c.WGPULoadOp_Clear;
                z.stencilStoreOp = c.WGPUStoreOp_Discard;
            }
            rp.depthStencilAttachment = &z;
        }
        return lib.wgpuCommandEncoderBeginRenderPass(enc, &rp);
    }

    fn endDraw(draw: *c.WGPURenderPassEncoder) void {
        if (draw.* == null) return;
        lib.wgpuRenderPassEncoderEnd(draw.*);
        lib.wgpuRenderPassEncoderRelease(draw.*);
        draw.* = null;
    }

    const WriteTexture = @FieldType(commands.Cmd, "write_texture");

    const write_needs = "a 2D color texture with CopyDst and one sample";

    fn canWrite(t: Texture) bool {
        return t.usage & 16 != 0 and !t.isDepth() and t.dim != .D3 and t.samples == 1;
    }

    fn checkWriteTexture(g: *Gpu, x: WriteTexture, i: u32) ?Fail {
        const t = (g.handles.get(x.texture, .texture) orelse return failed(9, i, "stale or wrong texture {d}", .{x.texture})).obj.texture;
        if (!canWrite(t)) return failed(9, i, "texture {d}: " ++ write_needs, .{x.texture});
        if (x.level >= t.mips or x.layer >= t.layers) return failed(9, i, "level {d} and layer {d} of a texture with {d} levels and {d} layers", .{ x.level, x.layer, t.mips, t.layers });
        const f = t.info();
        for ([_]u32{ x.x, x.y, x.w, x.h }) |n| if (n % f.block != 0) return failed(9, i, "write {d},{d} {d}x{d}: not in blocks of {d}x{d} texels", .{ x.x, x.y, x.w, x.h, f.block, f.block });
        // The last block of a level can go past its edge.
        const tw = f.blocks(table.TextureSpec.level(t.w, x.level)) * f.block;
        const th = f.blocks(table.TextureSpec.level(t.h, x.level)) * f.block;
        if (x.w == 0 or x.h == 0 or @as(u64, x.x) + x.w > tw or @as(u64, x.y) + x.h > th) return failed(9, i, "write {d},{d} {d}x{d} of a {d}x{d} level", .{ x.x, x.y, x.w, x.h, tw, th });
        const rows = g.rowsOf(x);
        if (x.bytes_per_row < rows.bytes or x.data.len < @as(u64, x.bytes_per_row) * (rows.n - 1) + rows.bytes) return failed(9, i, "{d} bytes with {d} bytes a row for {d}x{d} texels", .{ x.data.len, x.bytes_per_row, x.w, x.h });
        return null;
    }

    /// The rows of a `WriteTexture`, of texels or of blocks, and the bytes of one.
    const Rows = struct {
        n: u32,
        bytes: u32,

        /// Its row pitch in the upload buffer (buffer copies need 256).
        fn pitch(r: Rows) u32 {
            return std.mem.alignForward(u32, r.bytes, 256);
        }
    };

    /// Of a record whose size is checked.
    fn rowsOf(g: *Gpu, x: WriteTexture) Rows {
        const f = g.handles.get(x.texture, .texture).?.obj.texture.info();
        return .{ .n = f.blocks(x.h), .bytes = f.blocks(x.w) * f.px };
    }

    // ---------------------------------------------------------------- surfaces (6.6)

    /// The answer of kinds 128, 129 and 133: the size, and for a `Target` surface its format.
    fn sizeText(g: *Gpu, id: u32, sf: *const Surface) Answer {
        const t = std.fmt.allocPrint(g.s.gpa, "{d}\t{d}{s}", .{ sf.w, sf.h, if (sf.target) "\trgba8unorm" else "" }) catch return .{ .status = 8 };
        return .{ .status = 200, .num = id, .text = t };
    }

    /// The surface of a name opened before, or a new one: a name is Storage or Target, not both.
    fn shown(g: *Gpu, name: []const u8, k: *Known, target: bool, reserved: ?u32) Answer {
        const id = k.id orelse return g.makeSurface(name, k, target, reserved orelse g.handles.reserve() catch return .{ .status = 8 });
        const sf = g.handles.get(id, .surface).?.obj.surface;
        if (sf.target != target) return g.textAnswer(9, "\"{s}\" is a {s} surface", .{ name, if (sf.target) "Target" else "Storage" });
        return g.sizeText(id, sf);
    }

    // Kind 128: `text` the name. Kind 133: "NAME\tMARK", a `Target` surface. Waits until the host
    // says the element is laid out.
    fn surface(g: *Gpu, j: *Job) ?Answer {
        const target = j.kind == 133;
        const name = if (target) table.field(j.text, 0) else j.text;
        if (g.known.getPtr(name)) |k| if (!k.away or k.id != null) return g.shown(name, k, target, null);
        const id = g.handles.reserve() catch return .{ .status = 8 };
        const n = g.s.gpa.dupe(u8, name) catch return .{ .status = 8 };
        g.waiters.append(g.s.gpa, .{ .ticket = j.ticket, .kind = j.kind, .name = n, .id = id }) catch {
            g.s.gpa.free(n);
            return .{ .status = 8 };
        };
        return null;
    }

    // Kind 129: `num` the surface, `text` "W\tH" that the app knows. Waits for another size.
    fn resized(g: *Gpu, j: *Job) ?Answer {
        const e = g.handles.get(j.num, .surface) orelse return g.stale(j.num);
        const sf = e.obj.surface;
        const wh = table.parsePair(j.text) orelse .{ 0, 0 };
        if (wh[0] != sf.w or wh[1] != sf.h) return g.sizeText(@intCast(j.num), sf);
        g.waiters.append(g.s.gpa, .{ .ticket = j.ticket, .kind = 129, .id = @intCast(j.num), .w = sf.w, .h = sf.h }) catch return .{ .status = 8 };
        return null;
    }

    fn makeSurface(g: *Gpu, name: []const u8, k: *Known, target: bool, id: u32) Answer {
        const sf = g.s.gpa.create(Surface) catch return .{ .status = 8 };
        const n = g.s.gpa.dupe(u8, name) catch {
            g.s.gpa.destroy(sf);
            return .{ .status = 8 };
        };
        sf.* = .{ .name = n, .native = k.native, .w = @max(k.w, 1), .h = @max(k.h, 1), .target = target };
        if (g.nativeSurface(k.native)) |ws| {
            sf.wsurf = ws;
            if (k.native == .fake) sf.fake = k.native.fake;
        } else |e| {
            g.s.gpa.free(n);
            g.s.gpa.destroy(sf);
            return g.textAnswer(6, "no GPU surface for the element {s} on {s}: {s}", .{ name, g.adapter_text[0..g.adapter_len], surfaceWhy(e) });
        }
        if (g.sizeSurface(sf, sf.w, sf.h)) |err| {
            g.dropSurfaceTextures(sf);
            if (sf.wsurf != null) lib.wgpuSurfaceRelease(sf.wsurf);
            g.s.gpa.free(n);
            g.s.gpa.destroy(sf);
            return err;
        }
        g.handles.map.put(g.s.gpa, id, .{ .kind = .surface, .owner = .app, .obj = .{ .surface = sf } }) catch {
            g.dropSurfaceTextures(sf);
            if (sf.wsurf != null) lib.wgpuSurfaceRelease(sf.wsurf);
            g.s.gpa.free(n);
            g.s.gpa.destroy(sf);
            return .{ .status = 8 };
        };
        sf.id_hint = id;
        k.id = id;
        g.publishCanvas(sf);
        return g.sizeText(id, sf);
    }

    pub const SurfaceError = error{ WrongSystem, OtherDisplay, NoXlibSurface, NoWaylandSurface, NoSurface };

    pub fn surfaceWhy(e: SurfaceError) []const u8 {
        return switch (e) {
            error.WrongSystem => "a surface of another window system",
            error.OtherDisplay => "a surface of another display than the device's",
            error.NoXlibSurface => "the Vulkan driver has neither VK_KHR_xcb_surface nor VK_KHR_xlib_surface",
            error.NoWaylandSurface => "the Vulkan driver has no VK_KHR_wayland_surface",
            error.NoSurface => "wgpu-native made no surface",
        };
    }

    /// The surface of `native` for the adapter's backend; null for `none`. wgpu-native v29 aborts in
    /// wgpuInstanceCreateSurface when no backend can take the kind, so the driver is asked first.
    fn nativeSurface(g: *Gpu, native: Native) SurfaceError!c.WGPUSurface {
        const fits = switch (native) {
            .none => true,
            .metal_layer => builtin.os.tag.isDarwin(),
            .android_window => builtin.abi.isAndroid(),
            .xlib, .wayland => x11_os,
            .win32 => windows,
            .fake => builtin.is_test,
        };
        if (!fits) return error.WrongSystem;
        // wgpu-native aborts on a surface whose display is not that of its instance.
        if (g.display) |d| switch (native) {
            .xlib => |x| if (d != .xlib or d.xlib != x.display) return error.OtherDisplay,
            .wayland => |x| if (d != .wayland or d.wayland != x.display) return error.OtherDisplay,
            else => {},
        };
        const vulkan = g.backend == c.WGPUBackendType_Vulkan;
        var xcb = std.mem.zeroes(c.WGPUSurfaceSourceXCBWindow);
        var d = std.mem.zeroes(c.WGPUSurfaceDescriptor);
        var metal = std.mem.zeroes(c.WGPUSurfaceSourceMetalLayer);
        var android = std.mem.zeroes(c.WGPUSurfaceSourceAndroidNativeWindow);
        var xlib = std.mem.zeroes(c.WGPUSurfaceSourceXlibWindow);
        var wl = std.mem.zeroes(c.WGPUSurfaceSourceWaylandSurface);
        var hwnd = std.mem.zeroes(c.WGPUSurfaceSourceWindowsHWND);
        switch (native) {
            .none, .fake => return null,
            .metal_layer => |l| {
                metal.chain.sType = c.WGPUSType_SurfaceSourceMetalLayer;
                metal.layer = l;
                d.nextInChain = @ptrCast(&metal);
            },
            .android_window => |w| {
                android.chain.sType = c.WGPUSType_SurfaceSourceAndroidNativeWindow;
                android.window = w;
                d.nextInChain = @ptrCast(&android);
            },
            .xlib => |x| {
                // wgpu-native's OpenGL has no XCB; a Vulkan driver may have only one of the two.
                const connection: ?*anyopaque = if (vulkan and x11_os and vulkanHasExtension("VK_KHR_xcb_surface")) x.xcb orelse xcbConnection(x.display) else null;
                if (connection) |conn| {
                    xcb.chain.sType = c.WGPUSType_SurfaceSourceXCBWindow;
                    xcb.connection = @ptrCast(conn);
                    xcb.window = @intCast(x.window);
                    d.nextInChain = @ptrCast(&xcb);
                } else {
                    if (vulkan and x11_os and !vulkanHasExtension("VK_KHR_xlib_surface")) return error.NoXlibSurface;
                    xlib.chain.sType = c.WGPUSType_SurfaceSourceXlibWindow;
                    xlib.display = x.display;
                    xlib.window = x.window;
                    d.nextInChain = @ptrCast(&xlib);
                }
            },
            .wayland => |x| {
                if (vulkan and x11_os and !vulkanHasExtension("VK_KHR_wayland_surface")) return error.NoWaylandSurface;
                wl.chain.sType = c.WGPUSType_SurfaceSourceWaylandSurface;
                wl.display = x.display;
                wl.surface = x.surface;
                d.nextInChain = @ptrCast(&wl);
            },
            .win32 => |x| {
                hwnd.chain.sType = c.WGPUSType_SurfaceSourceWindowsHWND;
                hwnd.hinstance = x.hinstance;
                hwnd.hwnd = x.hwnd;
                d.nextInChain = @ptrCast(&hwnd);
            },
        }
        return lib.wgpuInstanceCreateSurface(g.instance, &d) orelse error.NoSurface;
    }

    /// The storage texture goes: out of the canvas table, and released, not destroyed (P may
    /// still hold a reference to it for a record that it has not submitted, 5.2).
    fn dropSurfaceTextures(g: *Gpu, sf: *Surface) void {
        if (sf.storage != null) {
            g.renewed(sf);
            g.unpublishCanvas(sf.id_hint);
            lib.wgpuTextureRelease(sf.storage);
            sf.storage = null;
        }
        if (sf.screen != null) {
            lib.wgpuTextureDestroy(sf.screen);
            lib.wgpuTextureRelease(sf.screen);
            sf.screen = null;
        }
    }

    /// Put the storage texture of `sf` in the canvas table under its handle id, with a reference
    /// of the table; the reference of the texture before goes.
    fn publishCanvas(g: *Gpu, sf: *Surface) void {
        if (sf.id_hint == 0) return;
        const s = g.s;
        s.canvas_m.lock();
        defer s.canvas_m.unlock();
        if (s.canvas_tab.fetchRemove(sf.id_hint)) |old| lib.wgpuTextureRelease(old.value);
        if (sf.storage == null) return;
        s.canvas_tab.put(s.gpa, sf.id_hint, sf.storage) catch return;
        lib.wgpuTextureAddRef(sf.storage);
    }

    fn unpublishCanvas(g: *Gpu, id: u64) void {
        if (id == 0) return;
        const s = g.s;
        s.canvas_m.lock();
        defer s.canvas_m.unlock();
        if (s.canvas_tab.fetchRemove(id)) |old| lib.wgpuTextureRelease(old.value);
    }

    fn newTexture(g: *Gpu, w: u32, h: u32, format: c.WGPUTextureFormat, usage: c.WGPUTextureUsage) c.WGPUTexture {
        var d = std.mem.zeroes(c.WGPUTextureDescriptor);
        d.usage = usage;
        d.dimension = c.WGPUTextureDimension_2D;
        d.size = .{ .width = w, .height = h, .depthOrArrayLayers = 1 };
        d.format = format;
        d.mipLevelCount = 1;
        d.sampleCount = 1;
        return lib.wgpuDeviceCreateTexture(g.device, &d);
    }

    /// The storage texture at `w` x `h` (the old picture kept where it fits), the screen of a
    /// `none` surface, the configuration of a native one. Null, or the error answer.
    fn sizeSurface(g: *Gpu, sf: *Surface, w: u32, h: u32) ?Answer {
        g.push();
        const usage = c.WGPUTextureUsage_StorageBinding | c.WGPUTextureUsage_TextureBinding | c.WGPUTextureUsage_CopySrc | c.WGPUTextureUsage_CopyDst | c.WGPUTextureUsage_RenderAttachment;
        const t = g.newTexture(w, h, c.WGPUTextureFormat_RGBA8Unorm, usage);
        if (t != null and sf.storage != null) {
            const enc = lib.wgpuDeviceCreateCommandEncoder(g.device, null);
            var src = std.mem.zeroes(c.WGPUTexelCopyTextureInfo);
            src.texture = sf.storage;
            src.aspect = c.WGPUTextureAspect_All;
            var dst = src;
            dst.texture = t;
            const size: c.WGPUExtent3D = .{ .width = @min(w, sf.w), .height = @min(h, sf.h), .depthOrArrayLayers = 1 };
            lib.wgpuCommandEncoderCopyTextureToTexture(enc, &src, &dst, &size);
            const cmd = lib.wgpuCommandEncoderFinish(enc, null);
            lib.wgpuQueueSubmit(g.queue, 1, &cmd);
            lib.wgpuCommandBufferRelease(cmd);
            lib.wgpuCommandEncoderRelease(enc);
        }
        // Released, not destroyed: P may hold a reference for a record (5.2). Its memory goes with
        // the last reference.
        if (sf.storage != null) lib.wgpuTextureRelease(sf.storage);
        sf.storage = t;
        g.publishCanvas(sf);
        g.renewed(sf);
        sf.picture = .new;
        var presents = true;
        if (!sf.windowed() and !g.s.opts.no_screen) {
            if (sf.screen != null) {
                lib.wgpuTextureDestroy(sf.screen);
                lib.wgpuTextureRelease(sf.screen);
            }
            sf.format = c.WGPUTextureFormat_BGRA8Unorm;
            sf.screen = g.newTexture(w, h, sf.format, c.WGPUTextureUsage_RenderAttachment | c.WGPUTextureUsage_CopySrc);
        } else if (sf.windowed()) {
            presents = g.configure(sf, w, h);
        }
        sf.w = w;
        sf.h = h;
        const scope_err = g.pop();
        if (!presents) {
            if (scope_err) |err| {
                var x = err;
                x.deinit(g.s.gpa);
            }
            return g.cannotPresent(sf);
        }
        if (scope_err) |err| return err;
        if (t == null) return .{ .status = 8 };
        return null;
    }

    fn cannotPresent(g: *Gpu, sf: *Surface) Answer {
        return g.textAnswer(6, "the GPU adapter {s} cannot present to the element {s}", .{ g.adapter_text[0..g.adapter_len], sf.name });
    }

    /// False: the adapter cannot present to this surface, which stays unconfigured.
    fn configure(g: *Gpu, sf: *Surface, w: u32, h: u32) bool {
        sf.configured = false;
        if (sf.fake) |f| {
            f.configures += 1;
            f.size = .{ w, h };
            sf.configured = true;
            return true;
        }
        var caps = std.mem.zeroes(c.WGPUSurfaceCapabilities);
        if (lib.wgpuSurfaceGetCapabilities(sf.wsurf, g.adapter, &caps) != c.WGPUStatus_Success) return false;
        defer lib.wgpuSurfaceCapabilitiesFreeMembers(caps);
        if (caps.formatCount == 0) return false;
        // A plain 8-bit format, so the picture is not encoded twice; else the first one.
        sf.format = caps.formats[0];
        for (caps.formats[0..caps.formatCount]) |f| {
            if (f == c.WGPUTextureFormat_BGRA8Unorm or f == c.WGPUTextureFormat_RGBA8Unorm) {
                sf.format = f;
                break;
            }
        }
        var cfg = std.mem.zeroes(c.WGPUSurfaceConfiguration);
        cfg.device = g.device;
        cfg.format = sf.format;
        cfg.usage = c.WGPUTextureUsage_RenderAttachment;
        cfg.width = w;
        cfg.height = h;
        cfg.alphaMode = c.WGPUCompositeAlphaMode_Auto;
        cfg.presentMode = c.WGPUPresentMode_Fifo;
        lib.wgpuSurfaceConfigure(sf.wsurf, &cfg);
        sf.configured = true;
        return true;
    }

    fn surfaceReady(g: *Gpu, name: []const u8, native: Native, w: u32, h: u32) void {
        const gop = g.known.getOrPut(g.s.gpa, name) catch return;
        if (!gop.found_existing) {
            gop.key_ptr.* = g.s.gpa.dupe(u8, name) catch {
                g.known.removeByPtr(gop.key_ptr);
                return;
            };
            gop.value_ptr.* = .{ .native = native, .w = w, .h = h };
        } else {
            const k = gop.value_ptr;
            if (std.meta.eql(k.native, native)) {
                if (!k.away) g.surfaceResized(name, w, h);
            } else {
                k.away = native == .none;
                k.native = native;
                if (!k.away) {
                    k.w = w;
                    k.h = h;
                }
                if (k.id) |id| g.changeWindow(id, k);
            }
            if (k.away) return;
        }
        // Answer the waits of 128 for this name.
        var i: usize = g.waiters.items.len;
        while (i > 0) {
            i -= 1;
            const wt = g.waiters.items[i];
            if ((wt.kind != 128 and wt.kind != 133) or !std.mem.eql(u8, wt.name, name)) continue;
            _ = g.waiters.orderedRemove(i);
            g.s.gpa.free(wt.name);
            const a = if (!g.opened or g.fail != null) (if (g.fail) |f| g.textAnswer(f.status, "{s}", .{f.text}) else Answer{ .status = 11 }) else g.shown(name, gop.value_ptr, wt.kind == 133, wt.id);
            g.s.answer(wt.ticket, a);
        }
    }

    /// The surface `id` gets the window of `k`, or has none until the next one. The new window shows
    /// the last picture at once, for an app that draws no other.
    fn changeWindow(g: *Gpu, id: u32, k: *const Known) void {
        const sf = g.handles.get(id, .surface).?.obj.surface;
        if (sf.wsurf != null) {
            if (sf.configured) lib.wgpuSurfaceUnconfigure(sf.wsurf);
            lib.wgpuSurfaceRelease(sf.wsurf);
        }
        sf.wsurf = null;
        sf.fake = null;
        sf.configured = false;
        sf.native = k.native;
        if (k.away) return;
        defer g.answerFrames(id);
        if (g.isLost()) return;
        sf.wsurf = g.nativeSurface(k.native) catch |e| return g.reportText("no GPU surface for the element {s}: {s}", .{ sf.name, surfaceWhy(e) });
        if (k.native == .fake) sf.fake = k.native.fake;
        const w = @max(k.w, 1);
        const h = @max(k.h, 1);
        if (w != sf.w or h != sf.h) g.surfaceResized(sf.name, w, h) else _ = g.configure(sf, w, h);
        if (!sf.configured) return g.reportText("the GPU adapter cannot present to the element {s}", .{sf.name});
        switch (g.present1(sf)) {
            .done, .again => {},
            .failed => |a| {
                var x = a;
                defer x.deinit(g.s.gpa);
                g.report(commands.command_invalid, commands.no_index, x.text);
            },
        }
    }

    /// The waits of kind 130 for a window end.
    fn answerFrames(g: *Gpu, id: u32) void {
        var i: usize = g.waiters.items.len;
        while (i > 0) {
            i -= 1;
            const wt = g.waiters.items[i];
            if (wt.kind != 130 or wt.id != id) continue;
            _ = g.waiters.orderedRemove(i);
            g.s.answer(wt.ticket, if (g.isLost()) g.textAnswer(11, "{s}", .{g.lost_buf[0..g.lost_len]}) else .{ .status = 200 });
        }
    }

    fn reportText(g: *Gpu, comptime fmt: []const u8, args: anytype) void {
        const t = std.fmt.allocPrint(g.s.gpa, fmt, args) catch return;
        defer g.s.gpa.free(t);
        g.report(commands.command_invalid, commands.no_index, t);
    }

    fn surfaceResized(g: *Gpu, name: []const u8, w: u32, h: u32) void {
        const k = g.known.getPtr(name) orelse return;
        k.w = w;
        k.h = h;
        const id = k.id orelse return;
        const sf = g.handles.get(id, .surface).?.obj.surface;
        if (w == sf.w and h == sf.h) return;
        if (g.sizeSurface(sf, @max(w, 1), @max(h, 1))) |err| {
            var e = err;
            e.deinit(g.s.gpa);
        }
        g.followSurface(id, sf);
        var i: usize = g.waiters.items.len;
        while (i > 0) {
            i -= 1;
            const wt = g.waiters.items[i];
            if (wt.kind != 129 or wt.id != id) continue;
            _ = g.waiters.orderedRemove(i);
            g.s.answer(wt.ticket, g.sizeText(id, sf));
        }
    }

    const blit_wgsl =
        \\@group(0) @binding(0) var src: texture_2d<f32>;
        \\@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
        \\  let p = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
        \\  return vec4f(p * 2.0 - 1.0, 0.0, 1.0);
        \\}
        \\@fragment fn fs(@builtin(position) pos: vec4f) -> @location(0) vec4f {
        \\  let d = vec2i(textureDimensions(src)) - 1;
        \\  return textureLoad(src, min(vec2i(pos.xy), d), 0);
        \\}
    ;

    /// The render pipeline that draws a storage texture onto a target of `format`.
    fn blitPipe(g: *Gpu, format: c.WGPUTextureFormat) c.WGPURenderPipeline {
        if (g.blit == null) {
            var wgsl = std.mem.zeroes(c.WGPUShaderSourceWGSL);
            wgsl.chain.sType = c.WGPUSType_ShaderSourceWGSL;
            wgsl.code = view(blit_wgsl);
            var md = std.mem.zeroes(c.WGPUShaderModuleDescriptor);
            md.nextInChain = @ptrCast(&wgsl);
            const m = lib.wgpuDeviceCreateShaderModule(g.device, &md) orelse return null;
            g.blit = .{ .module = m, .pipes = .{ null, null, null, null } };
        }
        const b = &g.blit.?;
        for (b.pipes) |p| if (p) |x| if (x.format == format) return x.p;
        var target = std.mem.zeroes(c.WGPUColorTargetState);
        target.format = format;
        target.writeMask = c.WGPUColorWriteMask_All;
        var frag = std.mem.zeroes(c.WGPUFragmentState);
        frag.module = b.module;
        frag.entryPoint = view("fs");
        frag.targetCount = 1;
        frag.targets = &target;
        var d = std.mem.zeroes(c.WGPURenderPipelineDescriptor);
        d.vertex.module = b.module;
        d.vertex.entryPoint = view("vs");
        d.primitive.topology = c.WGPUPrimitiveTopology_TriangleList;
        d.multisample.count = 1;
        d.multisample.mask = 0xFFFFFFFF;
        d.fragment = &frag;
        const p = lib.wgpuDeviceCreateRenderPipeline(g.device, &d) orelse return null;
        for (&b.pipes) |*slot| if (slot.* == null) {
            slot.* = .{ .format = format, .p = p };
            return p;
        };
        lib.wgpuRenderPipelineRelease(b.pipes[0].?.p);
        b.pipes[0] = .{ .format = format, .p = p };
        return p;
    }

    /// Draw the storage texture of `sf` onto `target`.
    fn blitTo(g: *Gpu, sf: *Surface, target: c.WGPUTexture) ?Answer {
        g.push();
        const pipe = g.blitPipe(sf.format);
        const src = lib.wgpuTextureCreateView(sf.storage, null);
        const dst = lib.wgpuTextureCreateView(target, null);
        const bgl = if (pipe != null) lib.wgpuRenderPipelineGetBindGroupLayout(pipe, 0) else null;
        var entry = std.mem.zeroes(c.WGPUBindGroupEntry);
        entry.binding = 0;
        entry.textureView = src;
        var bgd = std.mem.zeroes(c.WGPUBindGroupDescriptor);
        bgd.layout = bgl;
        bgd.entryCount = 1;
        bgd.entries = &entry;
        const bg = if (bgl != null) lib.wgpuDeviceCreateBindGroup(g.device, &bgd) else null;
        var att = std.mem.zeroes(c.WGPURenderPassColorAttachment);
        att.view = dst;
        att.depthSlice = std.math.maxInt(u32);
        att.loadOp = c.WGPULoadOp_Clear;
        att.storeOp = c.WGPUStoreOp_Store;
        att.clearValue = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
        var rp = std.mem.zeroes(c.WGPURenderPassDescriptor);
        rp.colorAttachmentCount = 1;
        rp.colorAttachments = &att;
        const enc = lib.wgpuDeviceCreateCommandEncoder(g.device, null);
        const pass = lib.wgpuCommandEncoderBeginRenderPass(enc, &rp);
        if (pipe != null and bg != null) {
            lib.wgpuRenderPassEncoderSetPipeline(pass, pipe);
            lib.wgpuRenderPassEncoderSetBindGroup(pass, 0, bg, 0, null);
            lib.wgpuRenderPassEncoderDraw(pass, 3, 1, 0, 0);
        }
        lib.wgpuRenderPassEncoderEnd(pass);
        lib.wgpuRenderPassEncoderRelease(pass);
        const cmd = lib.wgpuCommandEncoderFinish(enc, null);
        lib.wgpuQueueSubmit(g.queue, 1, &cmd);
        lib.wgpuCommandBufferRelease(cmd);
        lib.wgpuCommandEncoderRelease(enc);
        if (bg != null) lib.wgpuBindGroupRelease(bg);
        if (bgl != null) lib.wgpuBindGroupLayoutRelease(bgl);
        lib.wgpuTextureViewRelease(src);
        lib.wgpuTextureViewRelease(dst);
        return g.pop();
    }

    // Kind 130: draw the storage texture to the screen and present. While the window is away it waits.
    fn frame(g: *Gpu, j: *Job) ?Answer {
        const e = g.handles.get(j.num, .surface) orelse return g.stale(j.num);
        const sf = e.obj.surface;
        if (g.known.get(sf.name)) |k| if (k.away) {
            g.waiters.append(g.s.gpa, .{ .ticket = j.ticket, .kind = 130, .id = @intCast(j.num) }) catch return .{ .status = 8 };
            return null;
        };
        if (!sf.windowed()) {
            if (g.s.opts.no_screen) return .{ .status = 200 };
            // A window of which wgpu-native made no surface.
            if (sf.screen == null) return g.cannotPresent(sf);
            if (g.blitTo(sf, sf.screen)) |err| return err;
            waitPoll(g.device, null);
            return .{ .status = 200 };
        }
        // A frame list presented this picture.
        if (sf.target and sf.picture == .shown) return .{ .status = 200 };
        for (0..2) |_| switch (g.present1(sf)) {
            .done => return .{ .status = 200 },
            .again => {},
            .failed => |a| return a,
        };
        return .{ .status = 200 };
    }

    /// After a frame list: shows each `Target` surface that a pass of it drew. A loop calls no `frame!`.
    /// A surface that had to be configured again shows the next frame.
    fn presentListed(g: *Gpu) void {
        var it = g.known.valueIterator();
        while (it.next()) |k| {
            const sf = (g.handles.get(k.id orelse continue, .surface) orelse continue).obj.surface;
            if (sf.picture != .listed) continue;
            sf.picture = .new;
            // `configure` told why a surface has no configuration.
            if (!g.submitted_now or !sf.windowed() or !sf.configured) continue;
            switch (g.present1(sf)) {
                .done, .again => {},
                .failed => |a| {
                    var x = a;
                    defer x.deinit(g.s.gpa);
                    g.report(commands.command_invalid, commands.no_index, x.text);
                },
            }
        }
    }

    /// One present of a surface with a window. `done`: also with no picture (a timeout, a hidden
    /// window). `again`: the surface was configured again, and nothing shows yet.
    fn present1(g: *Gpu, sf: *Surface) union(enum) { done, again, failed: Answer } {
        // GetCurrentTexture of an unconfigured surface aborts.
        if (!sf.configured) return .{ .failed = g.cannotPresent(sf) };
        var st = std.mem.zeroes(c.WGPUSurfaceTexture);
        const clock = times_api.api();
        const acquire_ns = times_api.start(clock);
        const wait_ns = monoNs();
        if (sf.fake) |f| g.fakeGet(sf, f, &st) else lib.wgpuSurfaceGetCurrentTexture(sf.wsurf, &st);
        g.acquire_ns += monoNs() - wait_ns;
        times_api.end(clock, .acquire, acquire_ns);
        // A release with no present gives the texture back to the surface.
        defer if (st.texture != null) lib.wgpuTextureRelease(st.texture);
        switch (st.status) {
            c.WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal, c.WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal => {
                const present_ns = times_api.start(clock);
                if (g.blitTo(sf, st.texture)) |err| return .{ .failed = err };
                if (sf.fake) |f| f.presents += 1 else _ = lib.wgpuSurfacePresent(sf.wsurf);
                times_api.end(clock, .present, present_ns);
                sf.picture = .shown;
                return .done;
            },
            c.WGPUSurfaceGetCurrentTextureStatus_Outdated, c.WGPUSurfaceGetCurrentTextureStatus_Lost => {
                // The surface takes a configuration only when its texture is back.
                if (st.texture != null) lib.wgpuTextureRelease(st.texture);
                st.texture = null;
                return if (g.configure(sf, sf.w, sf.h)) .again else .{ .failed = g.cannotPresent(sf) };
            },
            else => return .done,
        }
    }

    fn fakeGet(g: *Gpu, sf: *Surface, f: *FakeSurface, st: *c.WGPUSurfaceTexture) void {
        const got: FakeSurface.Get = if (f.gets < f.script.len) f.script[f.gets] else .ok;
        f.gets += 1;
        const until_ns = monoNs() + f.get_ms * std.time.ns_per_ms;
        while (monoNs() < until_ns) std.atomic.spinLoopHint();
        st.status = switch (got) {
            .ok => c.WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal,
            .timeout => c.WGPUSurfaceGetCurrentTextureStatus_Timeout,
            .outdated => c.WGPUSurfaceGetCurrentTextureStatus_Outdated,
            .lost => c.WGPUSurfaceGetCurrentTextureStatus_Lost,
        };
        if (got == .ok) st.texture = g.newTexture(sf.w, sf.h, sf.format, c.WGPUTextureUsage_RenderAttachment);
    }

    /// Test hook: the screen of a `none` surface, BGRA rows.
    fn readScreen(g: *Gpu, name: []const u8) Answer {
        const k = g.known.get(name) orelse return g.textAnswer(9, "no element {s}", .{name});
        const id = k.id orelse return g.textAnswer(9, "no surface for {s}", .{name});
        const sf = g.handles.get(id, .surface).?.obj.surface;
        if (sf.screen == null) return g.textAnswer(9, "{s} has no screen", .{name});
        // A `Target` surface needs no `frame!`: its screen shows what the passes drew.
        if (sf.target) if (g.blitTo(sf, sf.screen)) |err| return err;
        const row = (sf.w * 4 + 255) / 256 * 256;
        const size: u64 = @as(u64, row) * sf.h;
        var d = std.mem.zeroes(c.WGPUBufferDescriptor);
        d.usage = c.WGPUBufferUsage_MapRead | c.WGPUBufferUsage_CopyDst;
        d.size = size;
        const tmp = lib.wgpuDeviceCreateBuffer(g.device, &d) orelse return .{ .status = 8 };
        defer {
            lib.wgpuBufferDestroy(tmp);
            lib.wgpuBufferRelease(tmp);
        }
        const enc = lib.wgpuDeviceCreateCommandEncoder(g.device, null);
        defer lib.wgpuCommandEncoderRelease(enc);
        var src = std.mem.zeroes(c.WGPUTexelCopyTextureInfo);
        src.texture = sf.screen;
        src.aspect = c.WGPUTextureAspect_All;
        var dst = std.mem.zeroes(c.WGPUTexelCopyBufferInfo);
        dst.buffer = tmp;
        dst.layout.bytesPerRow = row;
        dst.layout.rowsPerImage = sf.h;
        const ext: c.WGPUExtent3D = .{ .width = sf.w, .height = sf.h, .depthOrArrayLayers = 1 };
        lib.wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &ext);
        const bytes = g.readBack(enc, tmp, size) orelse return g.textAnswer(11, "screen did not map", .{});
        defer g.s.gpa.free(bytes);
        const out = g.s.gpa.alloc(u8, @as(usize, sf.w) * 4 * sf.h) catch return .{ .status = 8 };
        for (0..sf.h) |y| @memcpy(out[y * sf.w * 4 ..][0 .. sf.w * 4], bytes[y * row ..][0 .. sf.w * 4]);
        return .{ .status = 200, .num = (@as(u64, sf.w) << 32) | sf.h, .body = out };
    }
};

const target_kernel = "a Target surface is not a kernel resource";

// ------------------------------------------------------------------ the library: linked or loaded

/// A host root with `boink_wgpu_dynamic = true` (libboink_gpu: Android, macOS) does not link wgpu-native: the GPU thread
/// loads it by `dlopen` at the first GPU kind (an app with no GPU kind has no copy of it). Else the
/// functions are those of the linked library.
pub const dynamic = blk: {
    const root = @import("root");
    break :blk @hasDecl(root, "boink_wgpu_dynamic") and root.boink_wgpu_dynamic;
};

/// The wgpu-native functions that this file calls.
pub const lib = if (dynamic) Dyn else c;

/// The functions of a loaded wgpu-native, each a pointer from `dlsym`.
const Dyn = struct {
    pub var wgpuAdapterGetInfo: *const @TypeOf(c.wgpuAdapterGetInfo) = undefined;
    pub var wgpuAdapterGetLimits: *const @TypeOf(c.wgpuAdapterGetLimits) = undefined;
    pub var wgpuAdapterHasFeature: *const @TypeOf(c.wgpuAdapterHasFeature) = undefined;
    pub var wgpuAdapterInfoFreeMembers: *const @TypeOf(c.wgpuAdapterInfoFreeMembers) = undefined;
    pub var wgpuAdapterRelease: *const @TypeOf(c.wgpuAdapterRelease) = undefined;
    pub var wgpuAdapterRequestDevice: *const @TypeOf(c.wgpuAdapterRequestDevice) = undefined;
    pub var wgpuBindGroupLayoutAddRef: *const @TypeOf(c.wgpuBindGroupLayoutAddRef) = undefined;
    pub var wgpuBindGroupLayoutRelease: *const @TypeOf(c.wgpuBindGroupLayoutRelease) = undefined;
    pub var wgpuBindGroupRelease: *const @TypeOf(c.wgpuBindGroupRelease) = undefined;
    pub var wgpuBufferDestroy: *const @TypeOf(c.wgpuBufferDestroy) = undefined;
    pub var wgpuBufferGetConstMappedRange: *const @TypeOf(c.wgpuBufferGetConstMappedRange) = undefined;
    pub var wgpuBufferGetMappedRange: *const @TypeOf(c.wgpuBufferGetMappedRange) = undefined;
    pub var wgpuBufferMapAsync: *const @TypeOf(c.wgpuBufferMapAsync) = undefined;
    pub var wgpuBufferRelease: *const @TypeOf(c.wgpuBufferRelease) = undefined;
    pub var wgpuBufferUnmap: *const @TypeOf(c.wgpuBufferUnmap) = undefined;
    pub var wgpuCommandBufferRelease: *const @TypeOf(c.wgpuCommandBufferRelease) = undefined;
    pub var wgpuCommandEncoderBeginComputePass: *const @TypeOf(c.wgpuCommandEncoderBeginComputePass) = undefined;
    pub var wgpuCommandEncoderBeginRenderPass: *const @TypeOf(c.wgpuCommandEncoderBeginRenderPass) = undefined;
    pub var wgpuCommandEncoderClearBuffer: *const @TypeOf(c.wgpuCommandEncoderClearBuffer) = undefined;
    pub var wgpuCommandEncoderCopyBufferToBuffer: *const @TypeOf(c.wgpuCommandEncoderCopyBufferToBuffer) = undefined;
    pub var wgpuCommandEncoderCopyBufferToTexture: *const @TypeOf(c.wgpuCommandEncoderCopyBufferToTexture) = undefined;
    pub var wgpuCommandEncoderCopyTextureToBuffer: *const @TypeOf(c.wgpuCommandEncoderCopyTextureToBuffer) = undefined;
    pub var wgpuCommandEncoderCopyTextureToTexture: *const @TypeOf(c.wgpuCommandEncoderCopyTextureToTexture) = undefined;
    pub var wgpuCommandEncoderFinish: *const @TypeOf(c.wgpuCommandEncoderFinish) = undefined;
    pub var wgpuCommandEncoderRelease: *const @TypeOf(c.wgpuCommandEncoderRelease) = undefined;
    pub var wgpuCommandEncoderResolveQuerySet: *const @TypeOf(c.wgpuCommandEncoderResolveQuerySet) = undefined;
    pub var wgpuComputePassEncoderDispatchWorkgroups: *const @TypeOf(c.wgpuComputePassEncoderDispatchWorkgroups) = undefined;
    pub var wgpuComputePassEncoderDispatchWorkgroupsIndirect: *const @TypeOf(c.wgpuComputePassEncoderDispatchWorkgroupsIndirect) = undefined;
    pub var wgpuComputePassEncoderEnd: *const @TypeOf(c.wgpuComputePassEncoderEnd) = undefined;
    pub var wgpuComputePassEncoderRelease: *const @TypeOf(c.wgpuComputePassEncoderRelease) = undefined;
    pub var wgpuComputePassEncoderSetBindGroup: *const @TypeOf(c.wgpuComputePassEncoderSetBindGroup) = undefined;
    pub var wgpuComputePassEncoderSetPipeline: *const @TypeOf(c.wgpuComputePassEncoderSetPipeline) = undefined;
    pub var wgpuComputePipelineGetBindGroupLayout: *const @TypeOf(c.wgpuComputePipelineGetBindGroupLayout) = undefined;
    pub var wgpuComputePipelineRelease: *const @TypeOf(c.wgpuComputePipelineRelease) = undefined;
    pub var wgpuCreateInstance: *const @TypeOf(c.wgpuCreateInstance) = undefined;
    pub var wgpuDeviceCreateBindGroup: *const @TypeOf(c.wgpuDeviceCreateBindGroup) = undefined;
    pub var wgpuDeviceCreateBindGroupLayout: *const @TypeOf(c.wgpuDeviceCreateBindGroupLayout) = undefined;
    pub var wgpuDeviceCreateBuffer: *const @TypeOf(c.wgpuDeviceCreateBuffer) = undefined;
    pub var wgpuDeviceCreateCommandEncoder: *const @TypeOf(c.wgpuDeviceCreateCommandEncoder) = undefined;
    pub var wgpuDeviceCreateComputePipeline: *const @TypeOf(c.wgpuDeviceCreateComputePipeline) = undefined;
    pub var wgpuDeviceCreatePipelineCache: *const @TypeOf(c.wgpuDeviceCreatePipelineCache) = undefined;
    pub var wgpuDeviceCreatePipelineLayout: *const @TypeOf(c.wgpuDeviceCreatePipelineLayout) = undefined;
    pub var wgpuDeviceCreateQuerySet: *const @TypeOf(c.wgpuDeviceCreateQuerySet) = undefined;
    pub var wgpuDeviceCreateRenderPipeline: *const @TypeOf(c.wgpuDeviceCreateRenderPipeline) = undefined;
    pub var wgpuDeviceCreateSampler: *const @TypeOf(c.wgpuDeviceCreateSampler) = undefined;
    pub var wgpuDeviceCreateShaderModule: *const @TypeOf(c.wgpuDeviceCreateShaderModule) = undefined;
    pub var wgpuDeviceCreateTexture: *const @TypeOf(c.wgpuDeviceCreateTexture) = undefined;
    pub var wgpuDeviceGetLimits: *const @TypeOf(c.wgpuDeviceGetLimits) = undefined;
    pub var wgpuDeviceGetQueue: *const @TypeOf(c.wgpuDeviceGetQueue) = undefined;
    pub var wgpuDevicePoll: *const @TypeOf(c.wgpuDevicePoll) = undefined;
    pub var wgpuDeviceRelease: *const @TypeOf(c.wgpuDeviceRelease) = undefined;
    pub var wgpuGetVersion: *const @TypeOf(c.wgpuGetVersion) = undefined;
    pub var wgpuInstanceCreateSurface: *const @TypeOf(c.wgpuInstanceCreateSurface) = undefined;
    pub var wgpuInstanceProcessEvents: *const @TypeOf(c.wgpuInstanceProcessEvents) = undefined;
    pub var wgpuInstanceRelease: *const @TypeOf(c.wgpuInstanceRelease) = undefined;
    pub var wgpuInstanceRequestAdapter: *const @TypeOf(c.wgpuInstanceRequestAdapter) = undefined;
    pub var wgpuPipelineCacheGetData: *const @TypeOf(c.wgpuPipelineCacheGetData) = undefined;
    pub var wgpuPipelineCacheRelease: *const @TypeOf(c.wgpuPipelineCacheRelease) = undefined;
    pub var wgpuPipelineLayoutRelease: *const @TypeOf(c.wgpuPipelineLayoutRelease) = undefined;
    pub var wgpuQueueGetTimestampPeriod: *const @TypeOf(c.wgpuQueueGetTimestampPeriod) = undefined;
    pub var wgpuQuerySetRelease: *const @TypeOf(c.wgpuQuerySetRelease) = undefined;
    pub var wgpuQueueRelease: *const @TypeOf(c.wgpuQueueRelease) = undefined;
    pub var wgpuQueueSubmit: *const @TypeOf(c.wgpuQueueSubmit) = undefined;
    pub var wgpuQueueSubmitForIndex: *const @TypeOf(c.wgpuQueueSubmitForIndex) = undefined;
    pub var wgpuQueueWriteBuffer: *const @TypeOf(c.wgpuQueueWriteBuffer) = undefined;
    pub var wgpuQueueWriteTexture: *const @TypeOf(c.wgpuQueueWriteTexture) = undefined;
    pub var wgpuRenderPassEncoderDraw: *const @TypeOf(c.wgpuRenderPassEncoderDraw) = undefined;
    pub var wgpuRenderPassEncoderDrawIndexed: *const @TypeOf(c.wgpuRenderPassEncoderDrawIndexed) = undefined;
    pub var wgpuRenderPassEncoderDrawIndexedIndirect: *const @TypeOf(c.wgpuRenderPassEncoderDrawIndexedIndirect) = undefined;
    pub var wgpuRenderPassEncoderDrawIndirect: *const @TypeOf(c.wgpuRenderPassEncoderDrawIndirect) = undefined;
    pub var wgpuRenderPassEncoderEnd: *const @TypeOf(c.wgpuRenderPassEncoderEnd) = undefined;
    pub var wgpuRenderPassEncoderRelease: *const @TypeOf(c.wgpuRenderPassEncoderRelease) = undefined;
    pub var wgpuRenderPassEncoderSetBindGroup: *const @TypeOf(c.wgpuRenderPassEncoderSetBindGroup) = undefined;
    pub var wgpuRenderPassEncoderSetIndexBuffer: *const @TypeOf(c.wgpuRenderPassEncoderSetIndexBuffer) = undefined;
    pub var wgpuRenderPassEncoderSetPipeline: *const @TypeOf(c.wgpuRenderPassEncoderSetPipeline) = undefined;
    pub var wgpuRenderPassEncoderSetScissorRect: *const @TypeOf(c.wgpuRenderPassEncoderSetScissorRect) = undefined;
    pub var wgpuRenderPassEncoderSetVertexBuffer: *const @TypeOf(c.wgpuRenderPassEncoderSetVertexBuffer) = undefined;
    pub var wgpuRenderPassEncoderSetViewport: *const @TypeOf(c.wgpuRenderPassEncoderSetViewport) = undefined;
    pub var wgpuRenderPipelineGetBindGroupLayout: *const @TypeOf(c.wgpuRenderPipelineGetBindGroupLayout) = undefined;
    pub var wgpuRenderPipelineRelease: *const @TypeOf(c.wgpuRenderPipelineRelease) = undefined;
    pub var wgpuSamplerRelease: *const @TypeOf(c.wgpuSamplerRelease) = undefined;
    pub var wgpuShaderModuleRelease: *const @TypeOf(c.wgpuShaderModuleRelease) = undefined;
    pub var wgpuSurfaceCapabilitiesFreeMembers: *const @TypeOf(c.wgpuSurfaceCapabilitiesFreeMembers) = undefined;
    pub var wgpuSurfaceConfigure: *const @TypeOf(c.wgpuSurfaceConfigure) = undefined;
    pub var wgpuSurfaceGetCapabilities: *const @TypeOf(c.wgpuSurfaceGetCapabilities) = undefined;
    pub var wgpuSurfaceGetCurrentTexture: *const @TypeOf(c.wgpuSurfaceGetCurrentTexture) = undefined;
    pub var wgpuSurfacePresent: *const @TypeOf(c.wgpuSurfacePresent) = undefined;
    pub var wgpuSurfaceRelease: *const @TypeOf(c.wgpuSurfaceRelease) = undefined;
    pub var wgpuSurfaceUnconfigure: *const @TypeOf(c.wgpuSurfaceUnconfigure) = undefined;
    pub var wgpuTextureAddRef: *const @TypeOf(c.wgpuTextureAddRef) = undefined;
    pub var wgpuTextureCreateView: *const @TypeOf(c.wgpuTextureCreateView) = undefined;
    pub var wgpuTextureDestroy: *const @TypeOf(c.wgpuTextureDestroy) = undefined;
    pub var wgpuTextureGetDimension: *const @TypeOf(c.wgpuTextureGetDimension) = undefined;
    pub var wgpuTextureGetFormat: *const @TypeOf(c.wgpuTextureGetFormat) = undefined;
    pub var wgpuTextureGetHeight: *const @TypeOf(c.wgpuTextureGetHeight) = undefined;
    pub var wgpuTextureGetSampleCount: *const @TypeOf(c.wgpuTextureGetSampleCount) = undefined;
    pub var wgpuTextureGetUsage: *const @TypeOf(c.wgpuTextureGetUsage) = undefined;
    pub var wgpuTextureGetWidth: *const @TypeOf(c.wgpuTextureGetWidth) = undefined;
    pub var wgpuTextureRelease: *const @TypeOf(c.wgpuTextureRelease) = undefined;
    pub var wgpuTextureViewRelease: *const @TypeOf(c.wgpuTextureViewRelease) = undefined;

    /// The names of the functions above.
    const names = [_][:0]const u8{
        "wgpuAdapterGetInfo",
        "wgpuAdapterGetLimits",
        "wgpuAdapterHasFeature",
        "wgpuAdapterInfoFreeMembers",
        "wgpuAdapterRelease",
        "wgpuAdapterRequestDevice",
        "wgpuBindGroupLayoutAddRef",
        "wgpuBindGroupLayoutRelease",
        "wgpuBindGroupRelease",
        "wgpuBufferDestroy",
        "wgpuBufferGetConstMappedRange",
        "wgpuBufferGetMappedRange",
        "wgpuBufferMapAsync",
        "wgpuBufferRelease",
        "wgpuBufferUnmap",
        "wgpuCommandBufferRelease",
        "wgpuCommandEncoderBeginComputePass",
        "wgpuCommandEncoderBeginRenderPass",
        "wgpuCommandEncoderClearBuffer",
        "wgpuCommandEncoderCopyBufferToBuffer",
        "wgpuCommandEncoderCopyBufferToTexture",
        "wgpuCommandEncoderCopyTextureToBuffer",
        "wgpuCommandEncoderCopyTextureToTexture",
        "wgpuCommandEncoderFinish",
        "wgpuCommandEncoderRelease",
        "wgpuCommandEncoderResolveQuerySet",
        "wgpuComputePassEncoderDispatchWorkgroups",
        "wgpuComputePassEncoderDispatchWorkgroupsIndirect",
        "wgpuComputePassEncoderEnd",
        "wgpuComputePassEncoderRelease",
        "wgpuComputePassEncoderSetBindGroup",
        "wgpuComputePassEncoderSetPipeline",
        "wgpuComputePipelineGetBindGroupLayout",
        "wgpuComputePipelineRelease",
        "wgpuCreateInstance",
        "wgpuDeviceCreateBindGroup",
        "wgpuDeviceCreateBindGroupLayout",
        "wgpuDeviceCreateBuffer",
        "wgpuDeviceCreateCommandEncoder",
        "wgpuDeviceCreateComputePipeline",
        "wgpuDeviceCreatePipelineCache",
        "wgpuDeviceCreatePipelineLayout",
        "wgpuDeviceCreateQuerySet",
        "wgpuDeviceCreateRenderPipeline",
        "wgpuDeviceCreateSampler",
        "wgpuDeviceCreateShaderModule",
        "wgpuDeviceCreateTexture",
        "wgpuDeviceGetLimits",
        "wgpuDeviceGetQueue",
        "wgpuDevicePoll",
        "wgpuDeviceRelease",
        "wgpuGetVersion",
        "wgpuInstanceCreateSurface",
        "wgpuInstanceProcessEvents",
        "wgpuInstanceRelease",
        "wgpuInstanceRequestAdapter",
        "wgpuPipelineCacheGetData",
        "wgpuPipelineCacheRelease",
        "wgpuPipelineLayoutRelease",
        "wgpuQueueGetTimestampPeriod",
        "wgpuQuerySetRelease",
        "wgpuQueueRelease",
        "wgpuQueueSubmit",
        "wgpuQueueSubmitForIndex",
        "wgpuQueueWriteBuffer",
        "wgpuQueueWriteTexture",
        "wgpuRenderPassEncoderDraw",
        "wgpuRenderPassEncoderDrawIndexed",
        "wgpuRenderPassEncoderDrawIndexedIndirect",
        "wgpuRenderPassEncoderDrawIndirect",
        "wgpuRenderPassEncoderEnd",
        "wgpuRenderPassEncoderRelease",
        "wgpuRenderPassEncoderSetBindGroup",
        "wgpuRenderPassEncoderSetIndexBuffer",
        "wgpuRenderPassEncoderSetPipeline",
        "wgpuRenderPassEncoderSetScissorRect",
        "wgpuRenderPassEncoderSetVertexBuffer",
        "wgpuRenderPassEncoderSetViewport",
        "wgpuRenderPipelineGetBindGroupLayout",
        "wgpuRenderPipelineRelease",
        "wgpuSamplerRelease",
        "wgpuShaderModuleRelease",
        "wgpuSurfaceCapabilitiesFreeMembers",
        "wgpuSurfaceConfigure",
        "wgpuSurfaceGetCapabilities",
        "wgpuSurfaceGetCurrentTexture",
        "wgpuSurfacePresent",
        "wgpuSurfaceRelease",
        "wgpuSurfaceUnconfigure",
        "wgpuTextureAddRef",
        "wgpuTextureCreateView",
        "wgpuTextureDestroy",
        "wgpuTextureGetDimension",
        "wgpuTextureGetFormat",
        "wgpuTextureGetHeight",
        "wgpuTextureGetSampleCount",
        "wgpuTextureGetUsage",
        "wgpuTextureGetWidth",
        "wgpuTextureRelease",
        "wgpuTextureViewRelease",
    };

    /// The library: `$BOINK_WGPU_LIB` (a test host), else `libwgpu_native` of the app (on macOS
    /// beside `libboink_gpu.dylib`).
    /// Linux desktop (DVUI): `$ORIGIN`, the directory of libboink_gpu.so; Windows: the program's
    /// directory first (LoadLibrary's order).
    const default_path = if (builtin.os.tag.isDarwin()) "@loader_path/libwgpu_native.dylib" else if (builtin.os.tag == .windows) "wgpu_native.dll" else if (x11_os) "$ORIGIN/libwgpu_native.so" else "libwgpu_native.so";
    var loaded = false;
    /// The path and the message of the last failed load.
    var last_path: []const u8 = "";
    var last_why: [256]u8 = undefined;
    var last_why_len: usize = 0;

    /// Load the library and every function; the name of what is missing on failure.
    fn load(why: []u8) ?[]const u8 {
        if (loaded) return null;
        const path: [*:0]const u8 = if (getenv("BOINK_WGPU_LIB")) |p| p else default_path;
        last_path = std.mem.span(path);
        const h = dl.dlopen(path, 2) orelse { // RTLD_NOW
            const e = if (dl.dlerror()) |m| std.mem.span(m) else "";
            last_why_len = copyText(&last_why, e);
            return std.fmt.bufPrint(why, "{s} is not in this app ({s})", .{ std.mem.span(path), e }) catch why[0..0];
        };
        inline for (names) |n| {
            const p = dl.dlsym(h, n.ptr) orelse {
                last_why_len = copyText(&last_why, "no " ++ n);
                return std.fmt.bufPrint(why, "{s} has no {s}", .{ std.mem.span(path), n }) catch why[0..0];
            };
            @field(Dyn, n) = @ptrCast(@alignCast(p));
        }
        loaded = true;
        return null;
    }
};

extern fn getenv(name: [*:0]const u8) ?[*:0]const u8;

/// A failed sent list that no task waited for: one line on stderr (design 5.3 rule 5).
fn unwaited(text: []const u8) void {
    printLine("[gpu] a sent list failed and no task waited for it: {s}\n", .{text});
}

/// One line on stderr. The debug output of Zig does not compile for iOS.
fn printLine(comptime fmt: []const u8, args: anytype) void {
    if (builtin.os.tag != .ios) return std.debug.print(fmt, args);
    var buf: [1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    // A line that is too long is cut.
    w.print(fmt, args) catch {};
    _ = std.c.write(2, w.buffered().ptr, w.buffered().len);
}

/// A monotonic clock in nanoseconds (`busy_ns`).
pub fn monoNs() u64 {
    if (windows) {
        var n: i64 = 0;
        var f: i64 = 1;
        _ = win.QueryPerformanceCounter(&n);
        _ = win.QueryPerformanceFrequency(&f);
        const q: u128 = @as(u128, @intCast(n)) * std.time.ns_per_s / @as(u128, @intCast(@max(f, 1)));
        return @truncate(q);
    }
    var t: std.c.timespec = undefined;
    _ = posix.clock_gettime(@intCast(@backingInt(std.c.CLOCK.MONOTONIC)), &t);
    return @as(u64, @intCast(t.sec)) * std.time.ns_per_s + @as(u64, @intCast(t.nsec));
}

fn copyText(buf: []u8, s: []const u8) usize {
    const n = @min(s.len, buf.len);
    @memcpy(buf[0..n], s[0..n]);
    return n;
}

// ------------------------------------------------------------------ X11 and the Vulkan loader

/// Linux with a desktop window system (not Android).
const x11_os = builtin.os.tag == .linux and !builtin.abi.isAndroid();

const dl = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn LoadLibraryA(path: [*:0]const u8) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetProcAddress(h: *anyopaque, name: [*:0]const u8) callconv(.winapi) ?*anyopaque;

    fn dlopen(path: [*:0]const u8, _: c_int) ?*anyopaque {
        return LoadLibraryA(path);
    }
    fn dlsym(h: *anyopaque, name: [*:0]const u8) ?*anyopaque {
        return GetProcAddress(h, name);
    }
    fn dlerror() ?[*:0]const u8 {
        return "LoadLibraryA failed";
    }
} else struct {
    extern fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
    extern fn dlsym(lib: *anyopaque, name: [*:0]const u8) ?*anyopaque;
    extern fn dlerror() ?[*:0]const u8;

    fn sym(comptime T: type, path: [*:0]const u8, name: [*:0]const u8) ?T {
        const h = dlopen(path, 2) orelse return null; // RTLD_NOW
        return @ptrCast(@alignCast(dlsym(h, name) orelse return null));
    }
};

fn xcbConnection(display: *anyopaque) ?*anyopaque {
    const get = dl.sym(*const fn (*anyopaque) callconv(.c) ?*anyopaque, "libX11-xcb.so.1", "XGetXCBConnection") orelse return null;
    return get(display);
}

/// Whether the Vulkan loader of this Linux has the instance extension `name`.
fn vulkanHasExtension(name: []const u8) bool {
    const Ext = extern struct { name: [256]u8, version: u32 };
    const Enumerate = *const fn (?[*:0]const u8, *u32, ?[*]Ext) callconv(.c) i32;
    const enumerate = dl.sym(Enumerate, "libvulkan.so.1", "vkEnumerateInstanceExtensionProperties") orelse return false;
    var exts: [128]Ext = undefined;
    var n: u32 = exts.len;
    if (enumerate(null, &n, &exts) < 0) return false;
    for (exts[0..n]) |*e| if (std.mem.eql(u8, std.mem.sliceTo(&e.name, 0), name)) return true;
    return false;
}

/// The last line with text of a wgpu message ("Validation Error\n\nCaused by:\n  WHY\n").
fn lastLine(m: []const u8) []const u8 {
    var it = std.mem.splitBackwardsScalar(u8, std.mem.trimEnd(u8, m, " \n"), '\n');
    return std.mem.trim(u8, it.first(), " ");
}

fn view(s: []const u8) c.WGPUStringView {
    return .{ .data = s.ptr, .length = s.len };
}

fn copyView(buf: []u8, v: c.WGPUStringView) usize {
    if (v.data == null) return 0;
    const len = if (v.length == std.math.maxInt(usize)) std.mem.len(@as([*:0]const u8, @ptrCast(v.data))) else v.length;
    const n = @min(len, buf.len);
    @memcpy(buf[0..n], @as([*]const u8, @ptrCast(v.data))[0..n]);
    return n;
}
