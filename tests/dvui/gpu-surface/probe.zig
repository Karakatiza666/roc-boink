//! Spike S3 of docs/design/gpu-worker-design.md (10.4): a `wgpu-native` surface on an SDL3 window.
//! Not product code. Each window is cleared to its own colour and presented, then read back: a copy
//! of the surface texture (where the surface allows CopySrc) and, under X11, the pixel that the X
//! server has. `--via-gpu` uses the surface path of hostlib/gpu/gpu.zig (kinds 128, 121, 125, 130).
//!
//! Flags: --backend=vulkan|gl|dx12|warp|metal  --native=xlib|xcb (X11 only; default xlib)
//!        --display-handle (give the display to the instance)  --via-gpu
//! With --via-gpu: --backend=os (the OS's set), --late (make the device before the first surface),
//! and --display-handle is then `Options.display`; --other-display gives a second X connection there.
//! Last line and exit: `PASS ...` 0, `FAIL ...` 1, `ERROR ...` 2 (the clear error of 6.13).
const std = @import("std");
const builtin = @import("builtin");
const gpu = @import("gpu");
const c = gpu.c;

const windows = builtin.os.tag == .windows;
const macos = builtin.os.tag.isDarwin();
const linux = builtin.os.tag == .linux;

// SDL3, the few calls of the probe.
const Window = opaque {};
extern fn SDL_Init(flags: u32) bool;
extern fn SDL_Quit() void;
extern fn SDL_GetError() [*:0]const u8;
extern fn SDL_CreateWindow(title: [*:0]const u8, w: c_int, h: c_int, flags: u64) ?*Window;
extern fn SDL_DestroyWindow(w: *Window) void;
extern fn SDL_SetWindowPosition(w: *Window, x: c_int, y: c_int) bool;
extern fn SDL_SyncWindow(w: *Window) bool;
extern fn SDL_PumpEvents() void;
extern fn SDL_Delay(ms: u32) void;
extern fn SDL_GetWindowSizeInPixels(w: *Window, pw: *c_int, ph: *c_int) bool;
extern fn SDL_GetCurrentVideoDriver() ?[*:0]const u8;
extern fn SDL_GetWindowProperties(w: *Window) u32;
extern fn SDL_GetPointerProperty(props: u32, name: [*:0]const u8, default: ?*anyopaque) ?*anyopaque;
extern fn SDL_GetNumberProperty(props: u32, name: [*:0]const u8, default: i64) i64;
extern fn SDL_Metal_CreateView(w: *Window) ?*anyopaque;
extern fn SDL_Metal_GetLayer(view: *anyopaque) ?*anyopaque;

const SDL_INIT_VIDEO: u32 = 0x20;
const SDL_WINDOW_METAL: u64 = 0x2000_0000;

// libX11, opened at run time (SDL does the same).
const XImage = extern struct { width: c_int, height: c_int, xoffset: c_int, format: c_int, data: [*]const u8, byte_order: c_int, bitmap_unit: c_int, bitmap_bit_order: c_int, bitmap_pad: c_int, depth: c_int, bytes_per_line: c_int, bits_per_pixel: c_int };
const X = struct {
    sync: *const fn (*anyopaque, c_int) callconv(.c) c_int,
    get_image: *const fn (*anyopaque, c_ulong, c_int, c_int, c_uint, c_uint, c_ulong, c_int) callconv(.c) ?*XImage,
    xcb: *const fn (*anyopaque) callconv(.c) ?*anyopaque,
    open_display: *const fn (?[*:0]const u8) callconv(.c) ?*anyopaque,

    extern fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
    extern fn dlsym(lib: *anyopaque, name: [*:0]const u8) ?*anyopaque;

    fn open() ?X {
        const x11 = dlopen("libX11.so.6", 2) orelse return null;
        const xcb = dlopen("libX11-xcb.so.1", 2) orelse return null;
        return .{
            .sync = @ptrCast(@alignCast(dlsym(x11, "XSync") orelse return null)),
            .get_image = @ptrCast(@alignCast(dlsym(x11, "XGetImage") orelse return null)),
            .xcb = @ptrCast(@alignCast(dlsym(xcb, "XGetXCBConnection") orelse return null)),
            .open_display = @ptrCast(@alignCast(dlsym(x11, "XOpenDisplay") orelse return null)),
        };
    }
};

const Backend = enum { vulkan, gl, dx12, warp, metal, os };

const Opts = struct {
    backend: Backend = if (windows) .dx12 else if (macos) .metal else .vulkan,
    xcb: bool = false,
    display_handle: bool = false,
    via_gpu: bool = false,
    late: bool = false,
    other_display: bool = false,
};

const count = 2;
const colors = [count][3]u8{ .{ 51, 102, 204 }, .{ 204, 153, 51 } };

const Win = struct {
    window: *Window = undefined,
    w: u32 = 0,
    h: u32 = 0,
    display: ?*anyopaque = null,
    xid: u64 = 0,
    native: gpu.Native = .none,
    surface: c.WGPUSurface = null,
};

var label: [128]u8 = undefined;
var case: []const u8 = "";

fn fail(comptime fmt: []const u8, args: anytype) noreturn {
    std.debug.print("FAIL {s}: " ++ fmt ++ "\n", .{case} ++ args);
    std.process.exit(1);
}

/// The host's error of design 6.13 (status 6, NoGpu): no adapter or no surface.
fn noGpu(comptime fmt: []const u8, args: anytype) noreturn {
    std.debug.print("ERROR {s}: no GPU: " ++ fmt ++ "\n", .{case} ++ args);
    std.process.exit(2);
}

fn str(v: c.WGPUStringView) []const u8 {
    const p: [*]const u8 = @ptrCast(v.data orelse return "");
    if (v.length == std.math.maxInt(usize)) return std.mem.span(@as([*:0]const u8, @ptrCast(p)));
    return p[0..v.length];
}

fn view(s: []const u8) c.WGPUStringView {
    return .{ .data = s.ptr, .length = s.len };
}

fn onLog(level: c.WGPULogLevel, message: c.WGPUStringView, _: ?*anyopaque) callconv(.c) void {
    if (level <= c.WGPULogLevel_Warn) std.debug.print("[wgpu] {s}\n", .{str(message)});
}

var gpu_errors: u32 = 0;
fn onError(_: [*c]const c.WGPUDevice, _: c.WGPUErrorType, message: c.WGPUStringView, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    gpu_errors += 1;
    std.debug.print("[wgpu error] {s}\n", .{str(message)});
}

const AdapterReq = struct { done: bool = false, adapter: c.WGPUAdapter = null, msg: [400]u8 = undefined, len: usize = 0 };
fn onAdapter(status: c.WGPURequestAdapterStatus, adapter: c.WGPUAdapter, message: c.WGPUStringView, ud: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    const r: *AdapterReq = @ptrCast(@alignCast(ud.?));
    r.done = true;
    if (status == c.WGPURequestAdapterStatus_Success) r.adapter = adapter;
    const m = std.mem.trim(u8, str(message), " \n");
    r.len = @min(m.len, r.msg.len);
    @memcpy(r.msg[0..r.len], m[0..r.len]);
}

fn requestAdapter(instance: c.WGPUInstance, surface: c.WGPUSurface, fallback: bool) AdapterReq {
    var req: AdapterReq = .{};
    var opts = std.mem.zeroes(c.WGPURequestAdapterOptions);
    opts.featureLevel = c.WGPUFeatureLevel_Core;
    opts.compatibleSurface = surface;
    opts.forceFallbackAdapter = @intFromBool(fallback);
    var info = std.mem.zeroes(c.WGPURequestAdapterCallbackInfo);
    info.mode = c.WGPUCallbackMode_AllowProcessEvents;
    info.callback = onAdapter;
    info.userdata1 = &req;
    _ = c.wgpuInstanceRequestAdapter(instance, &opts, info);
    for (0..1000) |_| {
        if (req.done) break;
        c.wgpuInstanceProcessEvents(instance);
    }
    return req;
}

const DeviceReq = struct { done: bool = false, device: c.WGPUDevice = null };
fn onDevice(status: c.WGPURequestDeviceStatus, device: c.WGPUDevice, _: c.WGPUStringView, ud: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    const r: *DeviceReq = @ptrCast(@alignCast(ud.?));
    r.done = true;
    if (status == c.WGPURequestDeviceStatus_Success) r.device = device;
}

fn onMap(status: c.WGPUMapAsyncStatus, _: c.WGPUStringView, ud: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
    const r: *?bool = @ptrCast(@alignCast(ud.?));
    r.* = status == c.WGPUMapAsyncStatus_Success;
}

fn openWindow(win: *Win, i: usize, x: ?X, opts: Opts) void {
    win.window = SDL_CreateWindow("gpu-surface probe", 320, 240, if (macos) SDL_WINDOW_METAL else 0) orelse fail("SDL_CreateWindow: {s}", .{SDL_GetError()});
    // Apart from each other: the X server has no picture of the covered part of a window.
    _ = SDL_SetWindowPosition(win.window, @intCast(20 + 360 * i), 40);
    _ = SDL_SyncWindow(win.window);
    for (0..20) |_| {
        SDL_PumpEvents();
        SDL_Delay(10);
    }
    var pw: c_int = 0;
    var ph: c_int = 0;
    if (!SDL_GetWindowSizeInPixels(win.window, &pw, &ph) or pw < 1 or ph < 1) fail("window size: {s}", .{SDL_GetError()});
    win.w = @intCast(pw);
    win.h = @intCast(ph);
    const props = SDL_GetWindowProperties(win.window);
    if (windows) {
        const hwnd = SDL_GetPointerProperty(props, "SDL.window.win32.hwnd", null) orelse fail("no HWND", .{});
        win.native = .{ .win32 = .{ .hinstance = SDL_GetPointerProperty(props, "SDL.window.win32.instance", null), .hwnd = hwnd } };
    } else if (macos) {
        const v = SDL_Metal_CreateView(win.window) orelse fail("SDL_Metal_CreateView: {s}", .{SDL_GetError()});
        win.native = .{ .metal_layer = SDL_Metal_GetLayer(v) orelse fail("SDL_Metal_GetLayer: {s}", .{SDL_GetError()}) };
    } else if (SDL_GetPointerProperty(props, "SDL.window.wayland.display", null)) |d| {
        win.display = d;
        win.native = .{ .wayland = .{ .display = d, .surface = SDL_GetPointerProperty(props, "SDL.window.wayland.surface", null) orelse fail("no wl_surface", .{}) } };
    } else {
        const d = SDL_GetPointerProperty(props, "SDL.window.x11.display", null) orelse fail("no X11 display", .{});
        win.display = d;
        win.xid = @intCast(SDL_GetNumberProperty(props, "SDL.window.x11.window", 0));
        win.native = .{ .xlib = .{ .display = d, .window = win.xid } };
    }
    if (opts.xcb and (win.xid == 0 or x == null)) fail("--native=xcb needs an X11 window", .{});
}

/// The centre pixel of the window as the X server has it, or null without X11.
fn screenPixel(win: *const Win, x: ?X) ?[3]u8 {
    if (!linux or win.xid == 0) return null;
    const xl = x orelse return null;
    _ = xl.sync(win.display.?, 0);
    const img = xl.get_image(win.display.?, @intCast(win.xid), @intCast(win.w / 2), @intCast(win.h / 2), 1, 1, ~@as(c_ulong, 0), 2) orelse return null;
    if (img.bits_per_pixel != 32) fail("X image with {d} bits per pixel", .{img.bits_per_pixel});
    return .{ img.data[2], img.data[1], img.data[0] };
}

fn near(a: [3]u8, b: [3]u8) bool {
    for (a, b) |p, q| if (@max(p, q) - @min(p, q) > 1) return false;
    return true;
}

/// Waits up to 2 s for the X server to show `want`. "ok", or "n/a" without X11.
fn checkScreen(win: *const Win, x: ?X, want: [3]u8) []const u8 {
    var got: [3]u8 = .{ 0, 0, 0 };
    for (0..40) |_| {
        got = screenPixel(win, x) orelse return "n/a";
        if (near(got, want)) return "ok";
        SDL_PumpEvents();
        SDL_Delay(50);
    }
    fail("the X server shows {any}, not {any}", .{ got, want });
}

pub export fn main(argc: c_int, argv: [*][*:0]u8) c_int {
    var opts: Opts = .{};
    for (argv[1..@intCast(argc)]) |arg| {
        const a = std.mem.span(arg);
        if (std.mem.startsWith(u8, a, "--backend=")) {
            opts.backend = std.meta.stringToEnum(Backend, a[10..]) orelse fail("bad {s}", .{a});
        } else if (std.mem.eql(u8, a, "--native=xcb")) {
            opts.xcb = true;
        } else if (std.mem.eql(u8, a, "--native=xlib")) {
            opts.xcb = false;
        } else if (std.mem.eql(u8, a, "--display-handle")) {
            opts.display_handle = true;
        } else if (std.mem.eql(u8, a, "--via-gpu")) {
            opts.via_gpu = true;
        } else if (std.mem.eql(u8, a, "--late")) {
            opts.late = true;
        } else if (std.mem.eql(u8, a, "--other-display")) {
            opts.other_display = true;
        } else fail("bad argument {s}", .{a});
    }
    case = std.fmt.bufPrint(&label, "{t}{s}{s}{s}{s}", .{ opts.backend, if (opts.xcb) " xcb" else "", if (opts.display_handle) " +display" else "", if (opts.late) " late" else if (opts.other_display) " other display" else "", if (opts.via_gpu) " via gpu.zig" else "" }) catch "?";

    if (!SDL_Init(SDL_INIT_VIDEO)) fail("SDL_Init: {s}", .{SDL_GetError()});
    defer SDL_Quit();
    const driver = std.mem.span(SDL_GetCurrentVideoDriver() orelse "?");
    const x: ?X = if (linux and std.mem.eql(u8, driver, "x11")) X.open() else null;

    var wins: [count]Win = @splat(.{});
    for (&wins, 0..) |*w, i| openWindow(w, i, x, opts);
    defer for (&wins) |*w| SDL_DestroyWindow(w.window);

    c.wgpuSetLogCallback(onLog, null);
    c.wgpuSetLogLevel(c.WGPULogLevel_Warn);
    if (opts.via_gpu) viaGpu(&wins, x, opts, driver) else direct(&wins, x, opts, driver);
    return 0;
}

fn direct(wins: *[count]Win, x: ?X, opts: Opts, driver: []const u8) void {
    var extras = std.mem.zeroes(c.WGPUInstanceExtras);
    extras.chain.sType = c.WGPUSType_InstanceExtras;
    extras.backends = switch (opts.backend) {
        .vulkan => c.WGPUInstanceBackend_Vulkan,
        .gl => c.WGPUInstanceBackend_GL,
        .dx12, .warp => c.WGPUInstanceBackend_DX12,
        .metal => c.WGPUInstanceBackend_Metal,
        .os => fail("--backend=os needs --via-gpu", .{}),
    };
    if (linux and opts.display_handle) switch (wins[0].native) {
        .wayland => |n| {
            extras.displayHandle.type = c.WGPUNativeDisplayHandleType_Wayland;
            extras.displayHandle.data.wayland.display = n.display;
        },
        .xlib => |n| if (opts.xcb) {
            extras.displayHandle.type = c.WGPUNativeDisplayHandleType_Xcb;
            extras.displayHandle.data.xcb.connection = x.?.xcb(n.display);
        } else {
            extras.displayHandle.type = c.WGPUNativeDisplayHandleType_Xlib;
            extras.displayHandle.data.xlib.display = n.display;
        },
        else => {},
    };
    var idesc = std.mem.zeroes(c.WGPUInstanceDescriptor);
    idesc.nextInChain = @ptrCast(&extras);
    const instance = c.wgpuCreateInstance(&idesc) orelse noGpu("no instance", .{});

    // Without a driver, wgpuInstanceCreateSurface aborts the process (v29): ask for any adapter first.
    const any = requestAdapter(instance, null, opts.backend == .warp);
    if (any.adapter == null) noGpu("no adapter: {s}", .{any.msg[0..any.len]});
    c.wgpuAdapterRelease(any.adapter);

    for (wins, 0..) |*w, i| {
        var d = std.mem.zeroes(c.WGPUSurfaceDescriptor);
        var xlib = std.mem.zeroes(c.WGPUSurfaceSourceXlibWindow);
        var xcb = std.mem.zeroes(c.WGPUSurfaceSourceXCBWindow);
        var wl = std.mem.zeroes(c.WGPUSurfaceSourceWaylandSurface);
        var hwnd = std.mem.zeroes(c.WGPUSurfaceSourceWindowsHWND);
        var metal = std.mem.zeroes(c.WGPUSurfaceSourceMetalLayer);
        switch (w.native) {
            .xlib => |n| if (opts.xcb) {
                xcb.chain.sType = c.WGPUSType_SurfaceSourceXCBWindow;
                xcb.connection = x.?.xcb(n.display);
                xcb.window = @intCast(n.window);
                d.nextInChain = @ptrCast(&xcb);
            } else {
                xlib.chain.sType = c.WGPUSType_SurfaceSourceXlibWindow;
                xlib.display = n.display;
                xlib.window = n.window;
                d.nextInChain = @ptrCast(&xlib);
            },
            .wayland => |n| {
                wl.chain.sType = c.WGPUSType_SurfaceSourceWaylandSurface;
                wl.display = n.display;
                wl.surface = n.surface;
                d.nextInChain = @ptrCast(&wl);
            },
            .win32 => |n| {
                hwnd.chain.sType = c.WGPUSType_SurfaceSourceWindowsHWND;
                hwnd.hinstance = n.hinstance;
                hwnd.hwnd = n.hwnd;
                d.nextInChain = @ptrCast(&hwnd);
            },
            .metal_layer => |l| {
                metal.chain.sType = c.WGPUSType_SurfaceSourceMetalLayer;
                metal.layer = l;
                d.nextInChain = @ptrCast(&metal);
            },
            else => fail("no native handle", .{}),
        }
        w.surface = c.wgpuInstanceCreateSurface(instance, &d) orelse noGpu("no surface for window {d}", .{i});
    }

    const areq = requestAdapter(instance, wins[0].surface, opts.backend == .warp);
    const adapter = areq.adapter orelse noGpu("no adapter for the surface: {s}", .{areq.msg[0..areq.len]});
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
    for (0..1000) |_| {
        if (dreq.done) break;
        c.wgpuInstanceProcessEvents(instance);
    }
    const device = dreq.device orelse noGpu("no device on {s}", .{str(info.device)});
    const queue = c.wgpuDeviceGetQueue(device);

    var copied: []const u8 = "ok";
    var screen: []const u8 = "n/a";
    var format: c.WGPUTextureFormat = 0;
    var usages: c.WGPUTextureUsage = 0;
    for (wins, colors, 0..) |*w, want, i| {
        var caps = std.mem.zeroes(c.WGPUSurfaceCapabilities);
        if (c.wgpuSurfaceGetCapabilities(w.surface, adapter, &caps) != c.WGPUStatus_Success or caps.formatCount == 0) noGpu("the adapter cannot present to window {d}", .{i});
        format = caps.formats[0];
        for (caps.formats[0..caps.formatCount]) |f| if (f == c.WGPUTextureFormat_BGRA8Unorm or f == c.WGPUTextureFormat_RGBA8Unorm) {
            format = f;
            break;
        };
        const bgr = format == c.WGPUTextureFormat_BGRA8Unorm;
        if (!bgr and format != c.WGPUTextureFormat_RGBA8Unorm) fail("no plain 8-bit format (first: {x})", .{format});
        usages = caps.usages;
        const can_copy = usages & c.WGPUTextureUsage_CopySrc != 0;
        var cfg = std.mem.zeroes(c.WGPUSurfaceConfiguration);
        cfg.device = device;
        cfg.format = format;
        cfg.usage = c.WGPUTextureUsage_RenderAttachment | (usages & c.WGPUTextureUsage_CopySrc);
        cfg.width = w.w;
        cfg.height = w.h;
        cfg.alphaMode = c.WGPUCompositeAlphaMode_Auto;
        cfg.presentMode = c.WGPUPresentMode_Fifo;
        c.wgpuSurfaceConfigure(w.surface, &cfg);

        const row = (w.w * 4 + 255) / 256 * 256;
        var bdesc = std.mem.zeroes(c.WGPUBufferDescriptor);
        bdesc.usage = c.WGPUBufferUsage_MapRead | c.WGPUBufferUsage_CopyDst;
        bdesc.size = @as(u64, row) * w.h;
        const buf = c.wgpuDeviceCreateBuffer(device, &bdesc);

        var presented: u32 = 0;
        var tries: u32 = 0;
        while (presented < 3 and tries < 60) : (tries += 1) {
            SDL_PumpEvents();
            var st = std.mem.zeroes(c.WGPUSurfaceTexture);
            c.wgpuSurfaceGetCurrentTexture(w.surface, &st);
            if (st.status != c.WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal and st.status != c.WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal) {
                if (tries > 50) fail("window {d}: no surface texture (status {x})", .{ i, st.status });
                if (st.texture != null) c.wgpuTextureRelease(st.texture);
                SDL_Delay(20);
                continue;
            }
            const tv = c.wgpuTextureCreateView(st.texture, null);
            var att = std.mem.zeroes(c.WGPURenderPassColorAttachment);
            att.view = tv;
            att.depthSlice = std.math.maxInt(u32);
            att.loadOp = c.WGPULoadOp_Clear;
            att.storeOp = c.WGPUStoreOp_Store;
            att.clearValue = .{ .r = @as(f64, @floatFromInt(want[0])) / 255, .g = @as(f64, @floatFromInt(want[1])) / 255, .b = @as(f64, @floatFromInt(want[2])) / 255, .a = 1 };
            var rp = std.mem.zeroes(c.WGPURenderPassDescriptor);
            rp.colorAttachmentCount = 1;
            rp.colorAttachments = &att;
            const enc = c.wgpuDeviceCreateCommandEncoder(device, null);
            const pass = c.wgpuCommandEncoderBeginRenderPass(enc, &rp);
            c.wgpuRenderPassEncoderEnd(pass);
            c.wgpuRenderPassEncoderRelease(pass);
            if (can_copy) {
                var src = std.mem.zeroes(c.WGPUTexelCopyTextureInfo);
                src.texture = st.texture;
                src.aspect = c.WGPUTextureAspect_All;
                var dst = std.mem.zeroes(c.WGPUTexelCopyBufferInfo);
                dst.buffer = buf;
                dst.layout.bytesPerRow = row;
                dst.layout.rowsPerImage = w.h;
                const ext: c.WGPUExtent3D = .{ .width = w.w, .height = w.h, .depthOrArrayLayers = 1 };
                c.wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &ext);
            }
            const cmd = c.wgpuCommandEncoderFinish(enc, null);
            c.wgpuQueueSubmit(queue, 1, &cmd);
            _ = c.wgpuSurfacePresent(w.surface);
            c.wgpuCommandBufferRelease(cmd);
            c.wgpuCommandEncoderRelease(enc);
            c.wgpuTextureViewRelease(tv);
            c.wgpuTextureRelease(st.texture);
            presented += 1;
        }
        if (presented < 3) fail("window {d}: {d} frames presented", .{ i, presented });
        _ = c.wgpuDevicePoll(device, 1, null, 0);

        if (can_copy) {
            var mapped: ?bool = null;
            var cb = std.mem.zeroes(c.WGPUBufferMapCallbackInfo);
            cb.mode = c.WGPUCallbackMode_AllowProcessEvents;
            cb.callback = onMap;
            cb.userdata1 = &mapped;
            _ = c.wgpuBufferMapAsync(buf, c.WGPUMapMode_Read, 0, @intCast(bdesc.size), cb);
            for (0..1000) |_| {
                if (mapped != null) break;
                _ = c.wgpuDevicePoll(device, 1, null, 0);
                c.wgpuInstanceProcessEvents(instance);
            }
            if (mapped != true) fail("window {d}: the read back buffer did not map", .{i});
            const bytes: [*]const u8 = @ptrCast(c.wgpuBufferGetConstMappedRange(buf, 0, @intCast(bdesc.size)).?);
            const p = bytes[(w.h / 2) * row + (w.w / 2) * 4 ..][0..3];
            const got: [3]u8 = if (bgr) .{ p[2], p[1], p[0] } else .{ p[0], p[1], p[2] };
            if (!near(got, want)) fail("window {d}: the surface texture has {any}, not {any}", .{ i, got, want });
            c.wgpuBufferUnmap(buf);
        } else copied = "n/a";
        c.wgpuBufferRelease(buf);
        screen = checkScreen(w, x, want);
    }
    if (gpu_errors > 0) fail("{d} wgpu errors", .{gpu_errors});
    if (std.mem.eql(u8, copied, "n/a") and std.mem.eql(u8, screen, "n/a")) fail("nothing was read back", .{});
    std.debug.print("PASS {s}: video={s} windows={d} texture={s} screen={s} format={s} adapter=\"{s}\"\n", .{ case, driver, count, copied, screen, if (format == c.WGPUTextureFormat_BGRA8Unorm) "bgra8unorm" else "rgba8unorm", str(info.device) });
}

/// The surface path of gpu.zig as a host uses it.
fn viaGpu(wins: *[count]Win, x: ?X, opts: Opts, driver: []const u8) void {
    if (opts.xcb or opts.backend == .warp) fail("gpu.zig has no such option", .{});
    const display: ?gpu.Display = if (opts.other_display) .{ .xlib = (x orelse fail("no libX11", .{})).open_display(null) orelse fail("XOpenDisplay", .{}) } else if (!opts.display_handle) null else switch (wins[0].native) {
        .xlib => |n| .{ .xlib = n.display },
        .wayland => |n| .{ .wayland = n.display },
        else => null,
    };
    const S = struct {
        fn wake(_: ?*anyopaque, _: u64) void {}
    };
    const gpa = std.heap.c_allocator;
    const s = gpu.Service.start(gpa, .{ .wake = S.wake, .host = "the probe", .display = display, .backends = switch (opts.backend) {
        .vulkan => .vulkan,
        .gl => .gl,
        .dx12 => .dx12,
        .metal => .metal,
        .os => .os,
        .warp => unreachable,
    } }) catch fail("no GPU thread", .{});
    defer s.stop();
    const names = [count][]const u8{ "first", "second" };
    // Not late: the host has its surfaces before the device is made.
    if (!opts.late) for (wins, names) |*w, name| s.surfaceReady(name, w.native, w.w, w.h);
    var adapter = s.call(120, 0, "", "", 0);
    if (adapter.status != 200) noGpu("status {d}: {s}", .{ adapter.status, adapter.text });
    var ids: [count]u64 = undefined;
    for (wins, names, &ids) |*w, name, *id| {
        if (opts.late) s.surfaceReady(name, w.native, w.w, w.h);
        var a = s.call(128, 0, name, "", 0);
        if (a.status != 200) noGpu("kind 128 status {d}: {s}", .{ a.status, a.text });
        id.* = a.num;
        a.deinit(gpa);
    }
    for (wins, ids, colors, 0..) |*w, id, want, i| {
        var src_buf: [512]u8 = undefined;
        const src = std.fmt.bufPrint(&src_buf,
            \\@group(0) @binding(0) var out: texture_storage_2d<rgba8unorm, write>;
            \\@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {{
            \\  let d = textureDimensions(out);
            \\  if (id.x < d.x * d.y) {{ textureStore(out, vec2u(id.x % d.x, id.x / d.x), vec4f({d}.0, {d}.0, {d}.0, 255.0) / 255.0); }}
            \\}}
        , .{ want[0], want[1], want[2] }) catch unreachable;
        var p = s.call(121, 1, src, "main\n64\n0 s 0\n", 0);
        if (p.status != 200) fail("kind 121 status {d}: {s}", .{ p.status, p.text });
        var text: [64]u8 = undefined;
        const d = s.call(125, p.num, std.fmt.bufPrint(&text, "{d}\t{d}", .{ id, w.w * w.h }) catch unreachable, "", 0);
        if (d.status != 200) fail("kind 125 status {d}: {s}", .{ d.status, d.text });
        for (0..3) |_| {
            SDL_PumpEvents();
            const f = s.call(130, id, "", "", 0);
            if (f.status != 200) fail("kind 130 status {d}: {s}", .{ f.status, f.text });
        }
        const screen = checkScreen(w, x, want);
        if (i == count - 1) {
            // Kind 130 answers 200 also when no picture was made, so the screen is the proof.
            std.debug.print("PASS {s}: video={s} windows={d} texture=n/a screen={s} adapter=\"{s}\"\n", .{ case, driver, count, screen, adapter.text });
        }
        p.deinit(gpa);
    }
    adapter.deinit(gpa);
    for (names) |name| s.surfaceGone(name);
    s.sync();
}
