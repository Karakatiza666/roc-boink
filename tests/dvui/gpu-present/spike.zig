//! Spike DVP0 of 0.0.9 (DVUI present thread), no product code: a GPU thread G (compute into a canvas
//! texture, 1 ms map poll) and a present thread P (samples it, Fifo, frame latency 1) on one
//! `wgpu-native` device and queue, one or two SDL windows. The main thread plays the UI thread:
//! 2 record slots per window. Every Nth frame P copies the centre pixel back and checks that it
//! holds the frame that P waited for.
//!
//! Flags: --frames=N --windows=1|2 --present=fifo|mailbox|immediate --latency=N --work=N (compute
//! size of a frame) --g-busy=US (G also submits every US microseconds, as arrival turns) --no-wait
//! (control: P does not wait for G) --hide-at=N (hide window 0 at frame N) --stall-at=N
//! --stall-ms=N (Linux: SIGSTOP the process $SPIKE_STALL_PID, the X server, for N ms) --scopes (who
//! gets P's error when G has an error scope open) --reconfigure-every=N (P configures again)
//! --offscreen (control: P draws into a texture, no acquire and no present) --slots=1|2
//! --g-delay-ms=N (G waits before the submit of a frame) --gate (2 slots, and G runs frame f only
//! after P has submitted the records of frame f - 1, as present.zig) --ui-ms=N (the UI thread works N
//! ms per frame, as a DVUI walk)
const std = @import("std");
const builtin = @import("builtin");
const c = @import("wgpu_c");

const windows = builtin.os.tag == .windows;
const macos = builtin.os.tag.isDarwin();
const linux = builtin.os.tag == .linux;

const Window = opaque {};
const Mutex = opaque {};
const Condition = opaque {};
extern fn SDL_Init(flags: u32) bool;
extern fn SDL_Quit() void;
extern fn SDL_GetError() [*:0]const u8;
extern fn SDL_CreateWindow(title: [*:0]const u8, w: c_int, h: c_int, flags: u64) ?*Window;
extern fn SDL_SetWindowPosition(w: *Window, x: c_int, y: c_int) bool;
extern fn SDL_SyncWindow(w: *Window) bool;
extern fn SDL_HideWindow(w: *Window) bool;
extern fn SDL_PumpEvents() void;
extern fn SDL_PollEvent(e: *Event) bool;
extern fn SDL_DelayNS(ns: u64) void;
extern fn SDL_GetTicksNS() u64;
extern fn SDL_GetWindowSizeInPixels(w: *Window, pw: *c_int, ph: *c_int) bool;
extern fn SDL_GetWindowProperties(w: *Window) u32;
extern fn SDL_GetPointerProperty(props: u32, name: [*:0]const u8, default: ?*anyopaque) ?*anyopaque;
extern fn SDL_GetNumberProperty(props: u32, name: [*:0]const u8, default: i64) i64;
extern fn SDL_Metal_CreateView(w: *Window) ?*anyopaque;
extern fn SDL_Metal_GetLayer(view: *anyopaque) ?*anyopaque;
extern fn SDL_CreateMutex() ?*Mutex;
extern fn SDL_LockMutex(m: *Mutex) void;
extern fn SDL_UnlockMutex(m: *Mutex) void;
extern fn SDL_CreateCondition() ?*Condition;
extern fn SDL_WaitConditionTimeout(cv: *Condition, m: *Mutex, ms: i32) bool;
extern fn SDL_BroadcastCondition(cv: *Condition) void;
extern fn kill(pid: c_int, sig: c_int) c_int;
extern fn getenv(name: [*:0]const u8) ?[*:0]const u8;

const Event = extern struct { type: u32, pad: [124]u8 };

const Opts = struct {
    frames: u32 = 600,
    windows: u32 = 2,
    present: c.WGPUPresentMode = c.WGPUPresentMode_Fifo,
    latency: u32 = 1,
    work: u32 = 50,
    g_busy_us: u64 = 0,
    no_wait: bool = false,
    hide_at: u32 = 0,
    stall_at: u32 = 0,
    stall_ms: u64 = 2500,
    scopes: bool = false,
    reconfigure: u32 = 0,
    offscreen: bool = false,
    slots: u32 = 2,
    g_delay_ms: u64 = 0,
    gate: bool = false,
    ui_ms: u64 = 0,
};
var opts: Opts = .{};

const W = 640;
const H = 480;
const check_every = 8;

// ------------------------------------------------------------------ timings

const Stat = struct {
    v: std.ArrayList(u32) = .empty,
    fn add(s: *Stat, ns: u64) void {
        s.v.append(std.heap.c_allocator, @intCast(@min(ns / 1000, std.math.maxInt(u32)))) catch {};
    }
    fn print(s: *Stat, name: []const u8) void {
        const n = s.v.items.len;
        if (n == 0) return std.debug.print("  {s}: none\n", .{name});
        std.mem.sort(u32, s.v.items, {}, std.sort.asc(u32));
        var sum: u64 = 0;
        var over: u32 = 0;
        for (s.v.items) |x| {
            sum += x;
            if (x > 4000) over += 1;
        }
        std.debug.print("  {s}: n={d} mean={d} p50={d} p99={d} max={d} us, over 4 ms: {d}\n", .{ name, n, sum / n, s.v.items[n / 2], s.v.items[n * 99 / 100], s.v.items[n - 1], over });
    }
};

var st_g_submit: Stat = .{};
var st_g_poll: Stat = .{};
var st_g_write: Stat = .{};
var st_p_wait: Stat = .{};
var st_p_acquire: Stat = .{};
var st_p_submit: Stat = .{};
var st_p_present: Stat = .{};
var st_p_interval: [2]Stat = .{ .{}, .{} };
var st_ui_frame: Stat = .{};
var st_p_configure: Stat = .{};

/// What P does now: 0 other, 1 acquire, 2 submit, 3 present. G books its long calls on it.
var p_in: std.atomic.Value(u8) = .init(0);
var blocked: [2][4]u32 = @splat(@splat(0)); // [submit, poll][p_in]: calls over 4 ms
var blocked_max: [2][4]u64 = @splat(@splat(0));

fn book(kind: usize, at: u8, ns: u64) void {
    if (ns > 4_000_000) blocked[kind][at] += 1;
    blocked_max[kind][at] = @max(blocked_max[kind][at], ns);
}

// ------------------------------------------------------------------ the shared state

var mtx: *Mutex = undefined;
var cv: *Condition = undefined;
fn lock() void {
    SDL_LockMutex(mtx);
}
fn unlock() void {
    SDL_UnlockMutex(mtx);
}
fn wait() void {
    _ = SDL_WaitConditionTimeout(cv, mtx, 50);
}
fn wake() void {
    SDL_BroadcastCondition(cv);
}

var submitted: u32 = 0; // G's "submitted frame f" counter
var requested: u32 = 0; // the UI's last frame for G
var asked: u32 = 0; // --gate: the UI's last frame; G gets it when P has submitted the one before
var p_done: [2]u32 = .{ 0, 0 }; // --gate: the last record that P submitted or skipped, per window

/// --gate: G may run frame f when every window's record f - 1 is submitted. Under the lock.
fn gateUpdate() void {
    if (!opts.gate) {
        requested = asked;
        return;
    }
    var low: u32 = std.math.maxInt(u32);
    for (0..opts.windows) |i| low = @min(low, p_done[i]);
    requested = @min(asked, low + 1);
}
var quit = false;
var slots: [2]u32 = .{ 0, 0 }; // records of a window that P has not finished
var queued: [2][2]u32 = undefined;
var queued_len: [2]u32 = .{ 0, 0 };

// thread identity, to see on which thread a map callback fires
threadlocal var me: u8 = 'm';
var cross_fired: [3]std.atomic.Value(u32) = .{ .init(0), .init(0), .init(0) }; // on g, on p, on the other
var own_fired: std.atomic.Value(u32) = .init(0);
var gpu_errors: std.atomic.Value(u32) = .init(0);
var last_error_thread: std.atomic.Value(u8) = .init(0);

fn str(v: c.WGPUStringView) []const u8 {
    const p: [*]const u8 = @ptrCast(v.data orelse return "");
    if (v.length == std.math.maxInt(usize)) return std.mem.span(@as([*:0]const u8, @ptrCast(p)));
    return p[0..v.length];
}

fn view(s: []const u8) c.WGPUStringView {
    return .{ .data = s.ptr, .length = s.len };
}

fn die(comptime fmt: []const u8, args: anytype) noreturn {
    std.debug.print("FAIL " ++ fmt ++ "\n", args);
    std.process.exit(1);
}

fn onError(_: [*c]const c.WGPUDevice, _: c.WGPUErrorType, message: c.WGPUStringView, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    const n = gpu_errors.fetchAdd(1, .monotonic);
    last_error_thread.store(me, .monotonic);
    if (n < 5) std.debug.print("[wgpu error on {c}] {s}\n", .{ me, str(message) });
}

fn onLog(level: c.WGPULogLevel, message: c.WGPUStringView, _: ?*anyopaque) callconv(.c) void {
    if (level <= c.WGPULogLevel_Error) std.debug.print("[wgpu on {c}] {s}\n", .{ me, str(message) });
}

const AdapterReq = struct { done: bool = false, adapter: c.WGPUAdapter = null };
fn onAdapter(_: c.WGPURequestAdapterStatus, got: c.WGPUAdapter, _: c.WGPUStringView, ud: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    const r: *AdapterReq = @ptrCast(@alignCast(ud.?));
    r.* = .{ .done = true, .adapter = got };
}
const DeviceReq = struct { done: bool = false, device: c.WGPUDevice = null };
fn onDevice(_: c.WGPURequestDeviceStatus, got: c.WGPUDevice, _: c.WGPUStringView, ud: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    const r: *DeviceReq = @ptrCast(@alignCast(ud.?));
    r.* = .{ .done = true, .device = got };
}

/// A read-back buffer: `state` 0 free, 1 mapping, 2 mapped.
const Read = struct {
    buf: c.WGPUBuffer = null,
    state: std.atomic.Value(u8) = .init(0),
    owner: u8 = 0,
    frame: u32 = 0,

    fn map(r: *Read, size: u64) void {
        r.state.store(1, .release);
        var cb = std.mem.zeroes(c.WGPUBufferMapCallbackInfo);
        cb.mode = c.WGPUCallbackMode_AllowSpontaneous;
        cb.callback = onMap;
        cb.userdata1 = r;
        _ = c.wgpuBufferMapAsync(r.buf, c.WGPUMapMode_Read, 0, @intCast(size), cb);
    }
};

fn onMap(status: c.WGPUMapAsyncStatus, _: c.WGPUStringView, ud: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    const r: *Read = @ptrCast(@alignCast(ud.?));
    if (status != c.WGPUMapAsyncStatus_Success) return;
    if (me == r.owner) {
        _ = own_fired.fetchAdd(1, .monotonic);
    } else _ = cross_fired[
        switch (me) {
            'g' => 0,
            'p' => 1,
            else => 2,
        }
    ].fetchAdd(1, .monotonic);
    r.state.store(2, .release);
}

var instance: c.WGPUInstance = null;
var adapter: c.WGPUAdapter = null;
var device: c.WGPUDevice = null;
var queue: c.WGPUQueue = null;
var surfaces: [2]c.WGPUSurface = .{ null, null };
var canvas: [2]c.WGPUTexture = .{ null, null };
var canvas_view: [2]c.WGPUTextureView = .{ null, null };
var sizes: [2][2]u32 = undefined;

fn newBuffer(usage: c.WGPUBufferUsage, size: u64) c.WGPUBuffer {
    var d = std.mem.zeroes(c.WGPUBufferDescriptor);
    d.usage = usage;
    d.size = size;
    return c.wgpuDeviceCreateBuffer(device, &d);
}

fn shader(src: []const u8) c.WGPUShaderModule {
    var w = std.mem.zeroes(c.WGPUShaderSourceWGSL);
    w.chain.sType = c.WGPUSType_ShaderSourceWGSL;
    w.code = view(src);
    var d = std.mem.zeroes(c.WGPUShaderModuleDescriptor);
    d.nextInChain = @ptrCast(&w);
    return c.wgpuDeviceCreateShaderModule(device, &d);
}

fn bindGroup(layout: c.WGPUBindGroupLayout, entries: []const c.WGPUBindGroupEntry) c.WGPUBindGroup {
    var d = std.mem.zeroes(c.WGPUBindGroupDescriptor);
    d.layout = layout;
    d.entryCount = entries.len;
    d.entries = entries.ptr;
    return c.wgpuDeviceCreateBindGroup(device, &d);
}

fn entry(binding: u32) c.WGPUBindGroupEntry {
    var e = std.mem.zeroes(c.WGPUBindGroupEntry);
    e.binding = binding;
    return e;
}

fn finishSubmit(enc: c.WGPUCommandEncoder, st: *Stat) void {
    const cmd = c.wgpuCommandEncoderFinish(enc, null);
    const before = p_in.load(.monotonic);
    const t = SDL_GetTicksNS();
    c.wgpuQueueSubmit(queue, 1, &cmd);
    const took = SDL_GetTicksNS() - t;
    st.add(took);
    if (me == 'g') book(0, if (before != 0) before else p_in.load(.monotonic), took);
    c.wgpuCommandBufferRelease(cmd);
    c.wgpuCommandEncoderRelease(enc);
}

// ------------------------------------------------------------------ G

const g_wgsl =
    \\@group(0) @binding(0) var out: texture_storage_2d<rgba8unorm, write>;
    \\@group(0) @binding(1) var<uniform> frame: vec4<u32>;
    \\@group(0) @binding(2) var<storage, read_write> sim: array<u32>;
    \\@compute @workgroup_size(8, 8)
    \\fn main(@builtin(global_invocation_id) id: vec3<u32>) {
    \\  let i = id.y * 640u + id.x;
    \\  var x = sim[i % arrayLength(&sim)];
    \\  for (var k = 0u; k < frame.y; k++) { x = x * 1664525u + 1013904223u; }
    \\  sim[i % arrayLength(&sim)] = x;
    \\  let f = frame.x;
    \\  textureStore(out, vec2<i32>(id.xy), vec4<f32>(f32(f & 255u) / 255.0, f32((f >> 8u) & 255u) / 255.0, 0.5, 1.0));
    \\}
;

var g_reads: u32 = 0;
var g_busy_submits: u32 = 0;
var scope_result: ?bool = null; // true: G's scope caught P's error
var scope_go: std.atomic.Value(u8) = .init(0);

fn gThread() void {
    me = 'g';
    const module = shader(g_wgsl);
    var pd = std.mem.zeroes(c.WGPUComputePipelineDescriptor);
    pd.compute.module = module;
    pd.compute.entryPoint = view("main");
    const pipe = c.wgpuDeviceCreateComputePipeline(device, &pd);
    const layout = c.wgpuComputePipelineGetBindGroupLayout(pipe, 0);
    const sim = newBuffer(c.WGPUBufferUsage_Storage, W * H * 4);
    const busy = newBuffer(c.WGPUBufferUsage_CopySrc | c.WGPUBufferUsage_CopyDst, 4096);
    var uniforms: [2]c.WGPUBuffer = .{ null, null };
    var groups: [2]c.WGPUBindGroup = .{ null, null };
    for (0..opts.windows) |i| {
        uniforms[i] = newBuffer(c.WGPUBufferUsage_Uniform | c.WGPUBufferUsage_CopyDst, 16);
        var e: [3]c.WGPUBindGroupEntry = .{ entry(0), entry(1), entry(2) };
        e[0].textureView = canvas_view[i];
        e[1].buffer = uniforms[i];
        e[1].size = 16;
        e[2].buffer = sim;
        e[2].size = W * H * 4;
        groups[i] = bindGroup(layout, &e);
    }
    var reads: [4]Read = undefined;
    for (&reads) |*r| r.* = .{ .buf = newBuffer(c.WGPUBufferUsage_MapRead | c.WGPUBufferUsage_CopyDst, 4096), .owner = 'g' };

    var done: u32 = 0;
    var last_busy = SDL_GetTicksNS();
    while (true) {
        lock();
        const stop = quit;
        const want = requested;
        unlock();
        if (stop) break;
        const now = SDL_GetTicksNS();
        const frame_due = want > done;
        const busy_due = opts.g_busy_us != 0 and now - last_busy >= opts.g_busy_us * 1000;
        if (frame_due or busy_due) {
            const enc = c.wgpuDeviceCreateCommandEncoder(device, null);
            if (frame_due) {
                done += 1;
                const t = SDL_GetTicksNS();
                for (0..opts.windows) |i| {
                    const u: [4]u32 = .{ done, opts.work, 0, 0 };
                    c.wgpuQueueWriteBuffer(queue, uniforms[i], 0, &u, 16);
                }
                st_g_write.add(SDL_GetTicksNS() - t);
                const pass = c.wgpuCommandEncoderBeginComputePass(enc, null);
                c.wgpuComputePassEncoderSetPipeline(pass, pipe);
                for (0..opts.windows) |i| {
                    c.wgpuComputePassEncoderSetBindGroup(pass, 0, groups[i], 0, null);
                    c.wgpuComputePassEncoderDispatchWorkgroups(pass, W / 8, H / 8, 1);
                }
                c.wgpuComputePassEncoderEnd(pass);
                c.wgpuComputePassEncoderRelease(pass);
            } else g_busy_submits += 1;
            last_busy = now;
            // A map per submit, as a kernel that reads back.
            var mapping: ?*Read = null;
            for (&reads) |*r| if (r.state.load(.acquire) == 0) {
                c.wgpuCommandEncoderCopyBufferToBuffer(enc, busy, 0, r.buf, 0, 4096);
                mapping = r;
                break;
            };
            if (frame_due and opts.g_delay_ms != 0) SDL_DelayNS(opts.g_delay_ms * 1_000_000);
            finishSubmit(enc, &st_g_submit);
            if (mapping) |r| r.map(4096);
            if (frame_due) {
                lock();
                submitted = done;
                wake();
                unlock();
            }
        }
        const before = p_in.load(.monotonic);
        const t = SDL_GetTicksNS();
        _ = c.wgpuDevicePoll(device, 0, null, 0);
        const took = SDL_GetTicksNS() - t;
        st_g_poll.add(took);
        book(1, if (before != 0) before else p_in.load(.monotonic), took);
        for (&reads) |*r| if (r.state.load(.acquire) == 2) {
            c.wgpuBufferUnmap(r.buf);
            r.state.store(0, .release);
            g_reads += 1;
        };
        if (opts.scopes and scope_go.load(.acquire) == 0 and done == 5) {
            c.wgpuDevicePushErrorScope(device, c.WGPUErrorFilter_Validation);
            scope_go.store(1, .release);
            while (scope_go.load(.acquire) != 2) SDL_DelayNS(100_000);
            var cb = std.mem.zeroes(c.WGPUPopErrorScopeCallbackInfo);
            cb.mode = c.WGPUCallbackMode_AllowSpontaneous;
            cb.callback = onScope;
            _ = c.wgpuDevicePopErrorScope(device, cb);
        }
        // The 1 ms map poll: sleep, unless a frame waits.
        lock();
        if (requested <= done and !quit) _ = SDL_WaitConditionTimeout(cv, mtx, 1);
        unlock();
    }
}

fn onScope(_: c.WGPUPopErrorScopeStatus, kind: c.WGPUErrorType, _: c.WGPUStringView, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    scope_result = kind == c.WGPUErrorType_Validation;
}

// ------------------------------------------------------------------ P

const p_wgsl =
    \\@group(0) @binding(0) var tex: texture_2d<f32>;
    \\@group(0) @binding(1) var smp: sampler;
    \\struct V { @builtin(position) pos: vec4<f32>, @location(0) uv: vec2<f32> };
    \\@vertex fn vs(@builtin(vertex_index) i: u32) -> V {
    \\  let uv = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
    \\  return V(vec4<f32>(uv * vec2<f32>(2.0, -2.0) + vec2<f32>(-1.0, 1.0), 0.0, 1.0), uv);
    \\}
    \\@fragment fn fs(v: V) -> @location(0) vec4<f32> { return textureSample(tex, smp, v.uv); }
;

var checked: u32 = 0;
var stale: u32 = 0;
var newer: u32 = 0;
var presented: [2]u32 = .{ 0, 0 };
var statuses: [2][16]u32 = @splat(@splat(0));
var configured_format: c.WGPUTextureFormat = 0;
var present_modes: [8]u32 = @splat(0);
var present_mode_count: usize = 0;

fn configure(i: usize) bool {
    var caps = std.mem.zeroes(c.WGPUSurfaceCapabilities);
    if (c.wgpuSurfaceGetCapabilities(surfaces[i], adapter, &caps) != c.WGPUStatus_Success or caps.formatCount == 0) die("window {d}: cannot present", .{i});
    defer c.wgpuSurfaceCapabilitiesFreeMembers(caps);
    var format = caps.formats[0];
    for (caps.formats[0..caps.formatCount]) |f| if (f == c.WGPUTextureFormat_BGRA8Unorm) {
        format = f;
    };
    configured_format = format;
    present_mode_count = @min(caps.presentModeCount, present_modes.len);
    for (0..present_mode_count) |k| present_modes[k] = caps.presentModes[k];
    var ok = false;
    for (caps.presentModes[0..caps.presentModeCount]) |m| ok = ok or m == opts.present;
    if (!ok) die("present mode {d} is not offered", .{opts.present});
    var extras = std.mem.zeroes(c.WGPUSurfaceConfigurationExtras);
    extras.chain.sType = c.WGPUSType_SurfaceConfigurationExtras;
    extras.desiredMaximumFrameLatency = opts.latency;
    var cfg = std.mem.zeroes(c.WGPUSurfaceConfiguration);
    cfg.nextInChain = @ptrCast(&extras);
    cfg.device = device;
    cfg.format = format;
    const can_copy = caps.usages & c.WGPUTextureUsage_CopySrc != 0;
    cfg.usage = c.WGPUTextureUsage_RenderAttachment | (caps.usages & c.WGPUTextureUsage_CopySrc);
    cfg.width = sizes[i][0];
    cfg.height = sizes[i][1];
    cfg.alphaMode = c.WGPUCompositeAlphaMode_Auto;
    cfg.presentMode = opts.present;
    c.wgpuSurfaceConfigure(surfaces[i], &cfg);
    return can_copy;
}

fn pThread() void {
    me = 'p';
    var can_copy: [2]bool = .{ false, false };
    for (0..opts.windows) |i| can_copy[i] = configure(i);
    const module = shader(p_wgsl);
    var target = std.mem.zeroes(c.WGPUColorTargetState);
    target.format = configured_format;
    target.writeMask = c.WGPUColorWriteMask_All;
    var frag = std.mem.zeroes(c.WGPUFragmentState);
    frag.module = module;
    frag.entryPoint = view("fs");
    frag.targetCount = 1;
    frag.targets = &target;
    var pd = std.mem.zeroes(c.WGPURenderPipelineDescriptor);
    pd.vertex.module = module;
    pd.vertex.entryPoint = view("vs");
    pd.primitive.topology = c.WGPUPrimitiveTopology_TriangleList;
    pd.multisample.count = 1;
    pd.multisample.mask = 0xffffffff;
    pd.fragment = &frag;
    const pipe = c.wgpuDeviceCreateRenderPipeline(device, &pd);
    const layout = c.wgpuRenderPipelineGetBindGroupLayout(pipe, 0);
    var sd = std.mem.zeroes(c.WGPUSamplerDescriptor);
    sd.maxAnisotropy = 1;
    const sampler = c.wgpuDeviceCreateSampler(device, &sd);
    var groups: [2]c.WGPUBindGroup = .{ null, null };
    var reads: [2]Read = undefined;
    for (0..opts.windows) |i| {
        var e: [2]c.WGPUBindGroupEntry = .{ entry(0), entry(1) };
        e[0].textureView = canvas_view[i];
        e[1].sampler = sampler;
        groups[i] = bindGroup(layout, &e);
        reads[i] = .{ .buf = newBuffer(c.WGPUBufferUsage_MapRead | c.WGPUBufferUsage_CopyDst, 256), .owner = 'p' };
    }
    var off: [2]c.WGPUTexture = .{ null, null };
    if (opts.offscreen) for (0..opts.windows) |i| {
        var d = std.mem.zeroes(c.WGPUTextureDescriptor);
        d.usage = c.WGPUTextureUsage_RenderAttachment | c.WGPUTextureUsage_CopySrc;
        d.dimension = c.WGPUTextureDimension_2D;
        d.size = .{ .width = sizes[i][0], .height = sizes[i][1], .depthOrArrayLayers = 1 };
        d.format = configured_format;
        d.mipLevelCount = 1;
        d.sampleCount = 1;
        off[i] = c.wgpuDeviceCreateTexture(device, &d);
    };
    var last: [2]u64 = .{ 0, 0 };
    var next: usize = 0;
    while (true) {
        if (opts.scopes and scope_go.load(.acquire) == 1) {
            _ = newBuffer(0, 16); // invalid: no usage
            scope_go.store(2, .release);
        }
        var f: u32 = 0;
        var win: usize = 0;
        lock();
        for (0..opts.windows) |k| {
            const i = (next + k) % opts.windows;
            if (queued_len[i] > 0) {
                f = queued[i][0];
                queued[i][0] = queued[i][1];
                queued_len[i] -= 1;
                win = i;
                break;
            }
        }
        if (f == 0) {
            const stop = quit;
            if (!stop) _ = SDL_WaitConditionTimeout(cv, mtx, 1);
            unlock();
            for (0..opts.windows) |i| drain(&reads[i]);
            if (stop) break;
            continue;
        }
        next = (win + 1) % opts.windows;
        const t0 = SDL_GetTicksNS();
        while (!opts.no_wait and submitted < f and !quit) wait();
        unlock();
        st_p_wait.add(SDL_GetTicksNS() - t0);

        if (opts.reconfigure != 0 and f % opts.reconfigure == 0) {
            const t = SDL_GetTicksNS();
            _ = configure(win);
            st_p_configure.add(SDL_GetTicksNS() - t);
        }
        p_in.store(1, .monotonic);
        const t1 = SDL_GetTicksNS();
        var st = std.mem.zeroes(c.WGPUSurfaceTexture);
        if (opts.offscreen) {
            st.texture = off[win];
            st.status = c.WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal;
        } else c.wgpuSurfaceGetCurrentTexture(surfaces[win], &st);
        const took = SDL_GetTicksNS() - t1;
        st_p_acquire.add(took);
        p_in.store(0, .monotonic);
        statuses[win][@min(st.status, 15)] += 1;
        if (st.status > 2) std.debug.print("  window {d} frame {d}: acquire status {d} after {d} ms\n", .{ win, f, st.status, took / 1_000_000 });
        if (took > 100_000_000) std.debug.print("  slow acquire: window {d} frame {d}: {d} ms, status {d}\n", .{ win, f, took / 1_000_000, st.status });
        if (st.status == c.WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal or st.status == c.WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal) {
            const tv = c.wgpuTextureCreateView(st.texture, null);
            var att = std.mem.zeroes(c.WGPURenderPassColorAttachment);
            att.view = tv;
            att.depthSlice = std.math.maxInt(u32);
            att.loadOp = c.WGPULoadOp_Clear;
            att.storeOp = c.WGPUStoreOp_Store;
            var rp = std.mem.zeroes(c.WGPURenderPassDescriptor);
            rp.colorAttachmentCount = 1;
            rp.colorAttachments = &att;
            const enc = c.wgpuDeviceCreateCommandEncoder(device, null);
            const pass = c.wgpuCommandEncoderBeginRenderPass(enc, &rp);
            c.wgpuRenderPassEncoderSetPipeline(pass, pipe);
            c.wgpuRenderPassEncoderSetBindGroup(pass, 0, groups[win], 0, null);
            c.wgpuRenderPassEncoderDraw(pass, 3, 1, 0, 0);
            c.wgpuRenderPassEncoderEnd(pass);
            c.wgpuRenderPassEncoderRelease(pass);
            const read = can_copy[win] and f % check_every == 0 and reads[win].state.load(.acquire) == 0;
            if (read) {
                var src = std.mem.zeroes(c.WGPUTexelCopyTextureInfo);
                src.texture = st.texture;
                src.origin = .{ .x = sizes[win][0] / 2, .y = sizes[win][1] / 2, .z = 0 };
                src.aspect = c.WGPUTextureAspect_All;
                var dst = std.mem.zeroes(c.WGPUTexelCopyBufferInfo);
                dst.buffer = reads[win].buf;
                dst.layout.bytesPerRow = 256;
                dst.layout.rowsPerImage = 1;
                const ext: c.WGPUExtent3D = .{ .width = 1, .height = 1, .depthOrArrayLayers = 1 };
                c.wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &ext);
            }
            p_in.store(2, .monotonic);
            finishSubmit(enc, &st_p_submit);
            lock();
            p_done[win] = f;
            gateUpdate();
            wake();
            unlock();
            p_in.store(3, .monotonic);
            const t2 = SDL_GetTicksNS();
            if (!opts.offscreen) _ = c.wgpuSurfacePresent(surfaces[win]);
            const now = SDL_GetTicksNS();
            st_p_present.add(now - t2);
            p_in.store(0, .monotonic);
            if (last[win] != 0) st_p_interval[win].add(now - last[win]);
            last[win] = now;
            presented[win] += 1;
            if (read) {
                reads[win].frame = f;
                reads[win].map(256);
            }
            c.wgpuTextureViewRelease(tv);
        }
        if (st.texture != null and !opts.offscreen) c.wgpuTextureRelease(st.texture);
        for (0..opts.windows) |i| drain(&reads[i]);
        lock();
        p_done[win] = @max(p_done[win], f);
        gateUpdate();
        slots[win] -= 1;
        wake();
        unlock();
    }
}

fn drain(r: *Read) void {
    if (r.state.load(.acquire) != 2) return;
    const p: [*]const u8 = @ptrCast(c.wgpuBufferGetConstMappedRange(r.buf, 0, 256).?);
    const bgr = configured_format == c.WGPUTextureFormat_BGRA8Unorm;
    const got: u32 = @as(u32, p[if (bgr) 2 else 0]) | (@as(u32, p[1]) << 8);
    checked += 1;
    const want = r.frame & 0xffff;
    if (got < want) stale += 1;
    if (got > want) newer += 1;
    c.wgpuBufferUnmap(r.buf);
    r.state.store(0, .release);
}

// ------------------------------------------------------------------ main (the UI thread)

fn surfaceOf(win: *Window) c.WGPUSurface {
    const props = SDL_GetWindowProperties(win);
    var d = std.mem.zeroes(c.WGPUSurfaceDescriptor);
    var hwnd = std.mem.zeroes(c.WGPUSurfaceSourceWindowsHWND);
    var metal = std.mem.zeroes(c.WGPUSurfaceSourceMetalLayer);
    var xcb = std.mem.zeroes(c.WGPUSurfaceSourceXCBWindow);
    if (windows) {
        hwnd.chain.sType = c.WGPUSType_SurfaceSourceWindowsHWND;
        hwnd.hwnd = SDL_GetPointerProperty(props, "SDL.window.win32.hwnd", null);
        hwnd.hinstance = SDL_GetPointerProperty(props, "SDL.window.win32.instance", null);
        d.nextInChain = @ptrCast(&hwnd);
    } else if (macos) {
        const v = SDL_Metal_CreateView(win) orelse die("SDL_Metal_CreateView: {s}", .{SDL_GetError()});
        metal.chain.sType = c.WGPUSType_SurfaceSourceMetalLayer;
        metal.layer = SDL_Metal_GetLayer(v);
        d.nextInChain = @ptrCast(&metal);
    } else {
        const display = SDL_GetPointerProperty(props, "SDL.window.x11.display", null) orelse die("the spike needs X11 on Linux", .{});
        var lib = std.DynLib.open("libX11-xcb.so.1") catch die("no libX11-xcb", .{});
        const get = lib.lookup(*const fn (*anyopaque) callconv(.c) ?*anyopaque, "XGetXCBConnection") orelse die("no XGetXCBConnection", .{});
        xcb.chain.sType = c.WGPUSType_SurfaceSourceXCBWindow;
        xcb.connection = @ptrCast(get(display));
        xcb.window = @intCast(SDL_GetNumberProperty(props, "SDL.window.x11.window", 0));
        d.nextInChain = @ptrCast(&xcb);
    }
    return c.wgpuInstanceCreateSurface(instance, &d) orelse die("no surface", .{});
}

fn parse(arg: []const u8) void {
    const eq = std.mem.indexOfScalar(u8, arg, '=');
    const key = arg[0 .. eq orelse arg.len];
    const val = if (eq) |e| arg[e + 1 ..] else "";
    const num = std.fmt.parseInt(u64, val, 10) catch 0;
    if (std.mem.eql(u8, key, "--frames")) {
        opts.frames = @intCast(num);
    } else if (std.mem.eql(u8, key, "--windows")) {
        opts.windows = @intCast(@min(@max(num, 1), 2));
    } else if (std.mem.eql(u8, key, "--latency")) {
        opts.latency = @intCast(num);
    } else if (std.mem.eql(u8, key, "--work")) {
        opts.work = @intCast(num);
    } else if (std.mem.eql(u8, key, "--g-busy")) {
        opts.g_busy_us = num;
    } else if (std.mem.eql(u8, key, "--hide-at")) {
        opts.hide_at = @intCast(num);
    } else if (std.mem.eql(u8, key, "--stall-at")) {
        opts.stall_at = @intCast(num);
    } else if (std.mem.eql(u8, key, "--stall-ms")) {
        opts.stall_ms = num;
    } else if (std.mem.eql(u8, key, "--reconfigure-every")) {
        opts.reconfigure = @intCast(num);
    } else if (std.mem.eql(u8, key, "--offscreen")) {
        opts.offscreen = true;
    } else if (std.mem.eql(u8, key, "--slots")) {
        opts.slots = @intCast(@min(@max(num, 1), 2));
    } else if (std.mem.eql(u8, key, "--g-delay-ms")) {
        opts.g_delay_ms = num;
    } else if (std.mem.eql(u8, key, "--ui-ms")) {
        opts.ui_ms = num;
    } else if (std.mem.eql(u8, key, "--gate")) {
        opts.gate = true;
    } else if (std.mem.eql(u8, key, "--no-wait")) {
        opts.no_wait = true;
    } else if (std.mem.eql(u8, key, "--scopes")) {
        opts.scopes = true;
    } else if (std.mem.eql(u8, key, "--present")) {
        opts.present = if (std.mem.eql(u8, val, "mailbox")) c.WGPUPresentMode_Mailbox else if (std.mem.eql(u8, val, "immediate")) c.WGPUPresentMode_Immediate else c.WGPUPresentMode_Fifo;
    } else die("bad argument {s}", .{arg});
}

fn resumeServer(pid: c_int, until: *u64) void {
    if (!linux or until.* == 0 or SDL_GetTicksNS() < until.*) return;
    _ = kill(pid, 18); // SIGCONT
    until.* = 0;
    std.debug.print("  X server runs again\n", .{});
}

fn pump() void {
    var e: Event = undefined;
    while (SDL_PollEvent(&e)) {}
}

pub export fn main(argc: c_int, argv: [*][*:0]u8) c_int {
    for (argv[1..@intCast(argc)]) |a| parse(std.mem.span(a));
    if (!SDL_Init(0x20)) die("SDL_Init: {s}", .{SDL_GetError()});
    defer SDL_Quit();
    mtx = SDL_CreateMutex().?;
    cv = SDL_CreateCondition().?;
    var wins: [2]*Window = undefined;
    for (0..opts.windows) |i| {
        wins[i] = SDL_CreateWindow("dvp0 spike", W, H, if (macos) 0x20000000 else 0) orelse die("SDL_CreateWindow: {s}", .{SDL_GetError()});
        _ = SDL_SetWindowPosition(wins[i], @intCast(20 + 700 * i), 40);
        _ = SDL_SyncWindow(wins[i]);
        for (0..20) |_| {
            SDL_PumpEvents();
            SDL_DelayNS(10_000_000);
        }
        var pw: c_int = 0;
        var ph: c_int = 0;
        _ = SDL_GetWindowSizeInPixels(wins[i], &pw, &ph);
        sizes[i] = .{ @intCast(pw), @intCast(ph) };
    }

    c.wgpuSetLogCallback(onLog, null);
    c.wgpuSetLogLevel(c.WGPULogLevel_Error);
    var extras = std.mem.zeroes(c.WGPUInstanceExtras);
    extras.chain.sType = c.WGPUSType_InstanceExtras;
    extras.backends = if (windows) c.WGPUInstanceBackend_DX12 else if (macos) c.WGPUInstanceBackend_Metal else c.WGPUInstanceBackend_Vulkan;
    var idesc = std.mem.zeroes(c.WGPUInstanceDescriptor);
    idesc.nextInChain = @ptrCast(&extras);
    instance = c.wgpuCreateInstance(&idesc) orelse die("no instance", .{});
    for (0..opts.windows) |i| surfaces[i] = surfaceOf(wins[i]);

    var areq: AdapterReq = .{};
    var aopts = std.mem.zeroes(c.WGPURequestAdapterOptions);
    aopts.featureLevel = c.WGPUFeatureLevel_Core;
    aopts.compatibleSurface = surfaces[0];
    var ainfo = std.mem.zeroes(c.WGPURequestAdapterCallbackInfo);
    ainfo.mode = c.WGPUCallbackMode_AllowProcessEvents;
    ainfo.callback = onAdapter;
    ainfo.userdata1 = &areq;
    _ = c.wgpuInstanceRequestAdapter(instance, &aopts, ainfo);
    while (!areq.done) c.wgpuInstanceProcessEvents(instance);
    adapter = areq.adapter orelse die("no adapter", .{});
    var info = std.mem.zeroes(c.WGPUAdapterInfo);
    _ = c.wgpuAdapterGetInfo(adapter, &info);

    var dreq: DeviceReq = .{};
    var ddesc = std.mem.zeroes(c.WGPUDeviceDescriptor);
    ddesc.uncapturedErrorCallbackInfo.callback = onError;
    var dinfo = std.mem.zeroes(c.WGPURequestDeviceCallbackInfo);
    dinfo.mode = c.WGPUCallbackMode_AllowProcessEvents;
    dinfo.callback = onDevice;
    dinfo.userdata1 = &dreq;
    _ = c.wgpuAdapterRequestDevice(adapter, &ddesc, dinfo);
    while (!dreq.done) c.wgpuInstanceProcessEvents(instance);
    device = dreq.device orelse die("no device", .{});
    queue = c.wgpuDeviceGetQueue(device);

    for (0..opts.windows) |i| {
        var d = std.mem.zeroes(c.WGPUTextureDescriptor);
        d.usage = c.WGPUTextureUsage_StorageBinding | c.WGPUTextureUsage_TextureBinding;
        d.dimension = c.WGPUTextureDimension_2D;
        d.size = .{ .width = W, .height = H, .depthOrArrayLayers = 1 };
        d.format = c.WGPUTextureFormat_RGBA8Unorm;
        d.mipLevelCount = 1;
        d.sampleCount = 1;
        canvas[i] = c.wgpuDeviceCreateTexture(device, &d);
        canvas_view[i] = c.wgpuTextureCreateView(canvas[i], null);
    }

    const pt = std.Thread.spawn(.{}, pThread, .{}) catch die("thread P", .{});
    const gt = std.Thread.spawn(.{}, gThread, .{}) catch die("thread G", .{});

    const stall_pid: c_int = if (!windows) if (getenv("SPIKE_STALL_PID")) |p| std.fmt.parseInt(c_int, std.mem.span(p), 10) catch 0 else 0 else 0;
    const start = SDL_GetTicksNS();
    var last = start;
    var hidden = false;
    var stall_until: u64 = 0;
    var hide_frames: [2]u32 = .{ 0, 0 };
    var f: u32 = 1;
    while (f <= opts.frames) : (f += 1) {
        // The UI thread starts a frame only when every window has a free record slot.
        lock();
        var waited: u32 = 0;
        for (0..opts.windows) |i| while (slots[i] >= opts.slots) {
            wait();
            resumeServer(stall_pid, &stall_until);
            waited += 1;
            if (waited > 400) die("frame {d}: no free slot for 20 s", .{f});
        };
        asked = f; // the turn's frame list, once a slot is free and before the records
        gateUpdate();
        for (0..opts.windows) |i| slots[i] += 1;
        wake();
        unlock();
        // The DVUI walk writes the records, then hands them.
        if (opts.ui_ms != 0) SDL_DelayNS(opts.ui_ms * 1_000_000);
        lock();
        for (0..opts.windows) |i| {
            queued[i][queued_len[i]] = f;
            queued_len[i] += 1;
        }
        wake();
        unlock();
        const now = SDL_GetTicksNS();
        st_ui_frame.add(now - last);
        last = now;
        resumeServer(stall_pid, &stall_until);
        // No X call on this thread while the server is stopped.
        if (stall_until == 0) pump() else SDL_DelayNS(10_000_000);
        if (opts.hide_at != 0 and f == opts.hide_at) {
            hidden = true;
            hide_frames = presented;
            _ = SDL_HideWindow(wins[0]);
            _ = SDL_SyncWindow(wins[0]);
            std.debug.print("  window 0 hidden at frame {d}\n", .{f});
        }
        if (linux and opts.stall_at != 0 and f == opts.stall_at and stall_pid > 0) {
            std.debug.print("  X server stopped at frame {d} for {d} ms\n", .{ f, opts.stall_ms });
            _ = kill(stall_pid, 19); // SIGSTOP
            stall_until = SDL_GetTicksNS() + opts.stall_ms * 1_000_000;
        }
    }
    lock();
    while (slots[0] > 0 or slots[1] > 0) {
        wait();
        resumeServer(stall_pid, &stall_until);
    }
    const total = SDL_GetTicksNS() - start;
    quit = true;
    wake();
    unlock();
    gt.join();
    pt.join();
    _ = c.wgpuDevicePoll(device, 1, null, 0);

    std.debug.print("adapter \"{s}\", windows={d} present={d} latency={d} work={d} g-busy={d}us no-wait={} offscreen={} slots={d} g-delay={d}ms gate={} ui={d}ms\n", .{ str(info.device), opts.windows, opts.present, opts.latency, opts.work, opts.g_busy_us, opts.no_wait, opts.offscreen, opts.slots, opts.g_delay_ms, opts.gate, opts.ui_ms });
    std.debug.print("  present modes offered: {any}; format {d}\n", .{ present_modes[0..present_mode_count], configured_format });
    std.debug.print("  frames={d} presented={any} in {d} ms ({d} frames/s)\n", .{ opts.frames, presented[0..opts.windows], total / 1_000_000, @as(u64, opts.frames) * 1_000_000_000 / @max(total, 1) });
    for (0..opts.windows) |i| std.debug.print("  window {d} acquire status counts (1 optimal, 2 suboptimal, 3 timeout, 4 outdated, 5 lost): {any}\n", .{ i, statuses[i][0..8] });
    if (hidden) std.debug.print("  presented after the hide: window 0 {d}\n", .{presented[0] - hide_frames[0]});
    std.debug.print("  pixel checks={d} stale={d} newer={d}; G reads={d} busy submits={d}; errors={d}\n", .{ checked, stale, newer, g_reads, g_busy_submits, gpu_errors.load(.monotonic) });
    std.debug.print("  map callbacks on the thread that asked: {d}; on another: G {d}, P {d}, other {d}\n", .{ own_fired.load(.monotonic), cross_fired[0].load(.monotonic), cross_fired[1].load(.monotonic), cross_fired[2].load(.monotonic) });
    if (opts.scopes) std.debug.print("  error scope: P's error caught by G's scope: {any}; uncaptured errors: {d}\n", .{ scope_result, gpu_errors.load(.monotonic) });
    st_ui_frame.print("UI frame interval");
    st_p_interval[0].print("P present interval w0");
    if (opts.windows > 1) st_p_interval[1].print("P present interval w1");
    st_p_wait.print("P wait for G");
    st_p_acquire.print("P acquire");
    st_p_submit.print("P submit");
    st_p_present.print("P present");
    st_g_write.print("G queue write");
    st_g_submit.print("G submit");
    st_g_poll.print("G poll");
    if (opts.reconfigure != 0) st_p_configure.print("P configure");
    for ([_][]const u8{ "submit", "poll" }, 0..) |name, k| std.debug.print("  G {s} over 4 ms while P was in (other, acquire, submit, present): {any}; max ms {d} {d} {d} {d}\n", .{ name, blocked[k], blocked_max[k][0] / 1_000_000, blocked_max[k][1] / 1_000_000, blocked_max[k][2] / 1_000_000, blocked_max[k][3] / 1_000_000 });
    return 0;
}
