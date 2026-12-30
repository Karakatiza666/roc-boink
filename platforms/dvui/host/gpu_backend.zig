//! The DVUI backend of the GPU host (`window-gpu`): DVUI draws through `wgpu-native` on the device
//! of `gpu.zig`, with no frame buffer read-back. The platform part is DVUI's `sdl.zig` (events,
//! clipboard, cursor, text input, AccessKit, title, child windows), compiled against this backend;
//! its renderer is a 1x1 software renderer on a surface that nothing draws with. The render part
//! records DVUI's calls into frame records (`hostlib/gpu/uirec.zig`), which the present thread P
//! (`present.zig`) draws and presents with Fifo, one surface per SDL window.
//!
//! Start (`startGpu`, then `initWindow`; hostlib/gpu/start.zig has the lines):
//!
//! | Step | What |
//! | --- | --- |
//! | 1 | load `wgpu-native` |
//! | 2 | the GPU thread G, kind 120 (the device), then P |
//! | 3 | SDL, the window with `SDL_WINDOW_HIDDEN`, its surface on P |
//! | 4 | the first frame is handed to P: the window shows |
//!
//! SDL's `offscreen` video driver (tests) draws into an offscreen target of P.
const std = @import("std");
const builtin = @import("builtin");
const dvui = @import("dvui");
const Sdl = @import("sdl_backend");
const gpu = @import("gpu");
const gpu_export = @import("gpu_export");
const start = gpu.start;
const uiframe = gpu.uiframe;
const uirec = gpu.uirec;
const Present = gpu.present.Present;

pub const c = Sdl.c;
/// DVUI's AccessKit and the host's window code read the SDL window as on DVUI's SDL3 backend.
pub const kind: dvui.enums.Backend = .sdl3;
pub const InitOptions = Sdl.InitOptions;
/// The host is the GPU host.
pub const gpu_host = true;
const GpuBackend = @This();
const gpa = std.heap.c_allocator;

sdl: Sdl,
/// The SDL window (AccessKit and the host read `backend.impl.window`).
window: *c.SDL_Window,
/// The surface of the 1x1 software renderer of `sdl`.
soft: *c.SDL_Surface,
/// The recording side of the window; null when P is gone.
rec: ?uirec.Window = null,
/// Show the window at its first frame (not a child window made hidden).
show: bool = true,

// ---------------------------------------------------------------- the GPU of the process

var service: ?*gpu.Service = null;
var present: ?*Present = null;
var lost = std.atomic.Value(bool).init(false);
/// No error dialog (`BOINK_CHECK`, `--input`): set by the loop before `startGpu`.
pub var check: bool = false;

/// The texture of a GPU surface handle of the app (a canvas): P samples G's texture.
const canvas_tag: usize = 1 << 62;

pub fn canvasTexture(handle: u64, w: u32, h: u32) dvui.Texture {
    return .{ .ptr = @ptrFromInt(canvas_tag | @as(usize, @intCast(handle))), .width = w, .height = h, .format = .rgba_32, .interpolation = .linear, .wrap_u = .clamp, .wrap_v = .clamp };
}

fn envIs(name: [*:0]const u8, want: []const u8) bool {
    const v = std.c.getenv(name) orelse return false;
    return std.mem.eql(u8, std.mem.span(v), want);
}

/// Print the line of a failed step, show the dialog for a person; the exit code (1).
fn fail(step: start.Step, video: bool) u8 {
    var buf: [1024]u8 = undefined;
    const line = start.line(&buf, step);
    std.debug.print("{s}", .{line});
    if (start.dialogWanted(.{ .check = check, .no_dialog = envIs("BOINK_NO_DIALOG", "1"), .video = video })) {
        var tb: [256]u8 = undefined;
        const head = std.fmt.bufPrintSentinel(&tb, "{s} cannot start", .{appName()}, 0) catch "The app cannot start";
        var mb: [1024]u8 = undefined;
        const msg = std.fmt.bufPrintSentinel(&mb, "{s}", .{std.mem.trimEnd(u8, line, "\n")}, 0) catch "";
        _ = c.SDL_ShowSimpleMessageBox(c.SDL_MESSAGEBOX_ERROR, head.ptr, msg.ptr, null);
    }
    return 1;
}

var app_name: []const u8 = "The app";

fn appName() []const u8 {
    return app_name;
}

/// Steps 1 and 2: wgpu-native, G and its device, P (`latency`: `Dvui.latency`). `boot` starts G (the host's GPU kinds use the
/// same service). Null, or the exit code after the line of the failed step.
pub fn startGpu(app: []const u8, latency: u8, boot: *const fn () ?*anyopaque) ?u8 {
    app_name = app;
    if (gpu.loadLibrary()) |f| return fail(.{ .library = .{ .path = f.path, .why = f.why } }, true);
    gpu_export.options = .{
        .backends = .window,
        .software = start.softwareAllowed(if (std.c.getenv("BOINK_GPU_FALLBACK")) |v| std.mem.span(v) else null),
        .fail_device = check and envIs("BOINK_GPU_TEST_FAIL", "device"),
        // The canvas is a texture of P's pass: no screen texture, no read-back.
        .no_screen = true,
    };
    const h = boot() orelse return fail(.{ .thread = "no thread" }, true);
    const s = gpu_export.serviceOf(h);
    var a = s.call(120, 0, "", "", 0);
    defer a.deinit(s.gpa);
    if (a.status != 200) {
        const f = s.openFail() orelse return fail(.{ .adapter = .{ .backends = "?", .why = a.text } }, true);
        return switch (f.step) {
            .library => fail(.{ .library = .{ .path = f.what, .why = f.why } }, true),
            .adapter => fail(.{ .adapter = .{ .backends = f.what, .why = f.why } }, true),
            .device => fail(.{ .device = .{ .adapter = f.what, .why = f.why } }, true),
        };
    }
    service = s;
    var delay: u32 = 0;
    if (check) if (std.c.getenv("BOINK_GPU_TEST_SLOW_PRESENT")) |v| {
        delay = std.fmt.parseInt(u32, std.mem.span(v), 10) catch 0;
    };
    var throttle: u64 = 0;
    if (check) if (std.c.getenv("BOINK_GPU_TEST_THROTTLE")) |v| {
        throttle = std.fmt.parseInt(u64, std.mem.span(v), 10) catch 0;
    };
    present = Present.start(gpa, s, .{ .wake = &onEvent, .latency = latency, .test_delay_ms = delay, .test_throttle = throttle }) catch return fail(.{ .thread = "the present thread" }, true);
    return null;
}

/// The most pixels of a side of a texture of the device; null before `startGpu`.
pub fn maxTextureSide() ?u32 {
    const d = (service orelse return null).device() orelse return null;
    return d.limits.maxTextureDimension2D;
}

/// The loop waits for a record that P is done with (a `frame!` not yet shown).
var wake_wanted = std.atomic.Value(bool).init(false);
/// The SDL event type of that wake (`SDL_RegisterEvents`).
var wake_type: u32 = 0;

/// P held a record back (no window texture); read and cleared by the loop.
var held_back = std.atomic.Value(bool).init(false);
/// The window was shown or exposed since the loop last asked (the UI thread).
var exposed = false;

/// On P.
fn onEvent(_: ?*anyopaque, ev: gpu.present.Event) void {
    var e = std.mem.zeroes(c.SDL_Event);
    if (ev.kind == .lost) {
        lost.store(true, .release);
        e.type = c.SDL_EVENT_USER;
    } else if ((ev.kind == .throttled or wake_wanted.load(.seq_cst)) and wake_type != 0) {
        if (ev.kind == .throttled) held_back.store(true, .release);
        e.type = wake_type;
    } else return;
    _ = c.SDL_PushEvent(&e);
}

/// Wake the loop when P is done with a record, while `on`. Read `presentedCount` after this call.
pub fn wantPresentWake(on: bool) void {
    wake_wanted.store(on, .seq_cst);
}

/// Drop P's wake events; true when the queue held only those (no input: no frame is due).
pub fn takePresentWake() bool {
    if (wake_type == 0 or !c.SDL_HasEvent(wake_type)) return false;
    c.SDL_FlushEvent(wake_type);
    return c.SDL_PeepEvents(null, 0, c.SDL_PEEKEVENT, c.SDL_EVENT_FIRST, c.SDL_EVENT_LAST) == 0;
}

/// P could not present a record since the last call (a compositor that holds frames back).
pub fn takeThrottled() bool {
    return held_back.swap(false, .acq_rel);
}

/// The window shows again since the last call.
pub fn takeExposed() bool {
    defer exposed = false;
    return exposed;
}

/// The records handed to P, and those that P presented or skipped.
pub fn handedCount() u64 {
    return if (present) |p| p.handedCount() else 0;
}

pub fn presentedCount() u64 {
    return if (present) |p| p.finishedCount() else std.math.maxInt(u64);
}

/// The display counters of the run: `screen` read-backs (0: a canvas is a texture of P's pass) and
/// frames that had no free record slot. Waits for G's queued requests.
pub fn counters() struct { u32, u32 } {
    const s = service orelse return .{ 0, uirec.slot_waits };
    s.sync();
    return .{ s.screen_reads.load(.monotonic), uirec.slot_waits };
}

/// The device is lost: the text, else null. Nothing can draw the UI then.
pub fn gpuLost() ?[]const u8 {
    if (!lost.load(.acquire)) return null;
    return if (service) |s| s.lostText() else "";
}

/// P stops before G (the GPU kinds' `stop`); the windows draw nothing after it.
pub fn stopPresent() void {
    if (present) |p| p.stop();
    present = null;
}

/// The frame list of a turn, through P's gate (`Present.frameList`).
pub fn frameList(list: []const u8, frame: u64, arrival: bool) !void {
    const p = present orelse return error.NoPresent;
    try p.frameList(list, frame, arrival);
    list_frame = frame;
}

/// A frame list held by reference (`gpu.Held`).
pub const Held = gpu.Held;

/// `frameList` with no copy: G reads `list` until it calls `held.release` (`Present.frameListHeld`).
pub fn frameListHeld(list: []const u8, frame: u64, arrival: bool, held: gpu.Held) !void {
    const p = present orelse return error.NoPresent;
    try p.frameListHeld(list, frame, arrival, held);
    list_frame = frame;
}

/// The turn of the last frame list: a record drawn after it waits until G ran that list.
var list_frame: u64 = 0;

// ---------------------------------------------------------------- windows

/// Step 3 for the main window: SDL, the window (hidden), its surface on P.
pub fn initWindow(o: InitOptions) !GpuBackend {
    Sdl.initSDL() catch {
        _ = fail(.{ .surface = .{ .driver = "none", .why = std.mem.span(c.SDL_GetError()) } }, false);
        return error.GpuStart;
    };
    wake_type = c.SDL_RegisterEvents(1);
    return open(o, false) catch |e| {
        if (e == error.GpuStart) return e;
        _ = fail(.{ .surface = .{ .driver = videoDriver(), .why = whyText(e) } }, true);
        return error.GpuStart;
    };
}

/// A child OS window (`OsWindowWidget`): no surface, no window (DVUI walks it in place).
pub fn initWindowSecondary(parent: *GpuBackend, dvui_winid: dvui.Id, child: dvui.OsWindowWidget.InitOptions) !GpuBackend {
    const po = parent.sdl.init_opts_save orelse return dvui.Backend.GenericError.BackendError;
    var o = po;
    o.size = child.size orelse po.size;
    o.min_size = child.min_size orelse po.min_size;
    o.max_size = child.max_size orelse po.max_size;
    o.title = child.title orelse po.title;
    o.icon = child.icon orelse po.icon;
    o.hidden = child.hidden;
    o.fullscreen = child.fullscreen;
    o.sdl_init = false;
    o.dvui_winid = dvui_winid;
    var back = open(o, true) catch return dvui.Backend.GenericError.BackendError;
    back.sdl.log_events = parent.sdl.log_events;
    return back;
}

fn whyText(e: anyerror) []const u8 {
    return switch (e) {
        error.NoNativeWindow => "no native window",
        error.NoWindow, error.NoSurface, error.NoRenderer => std.mem.span(c.SDL_GetError()),
        error.NoMetalView, error.NoMetalLayer => "no Metal layer",
        error.NoWaylandSurface => "no Wayland surface",
        else => @errorName(e),
    };
}

fn videoDriver() []const u8 {
    return if (c.SDL_GetCurrentVideoDriver()) |d| std.mem.span(d) else "none";
}

/// The window, hidden until its first frame, and its window on P.
fn open(o: InitOptions, child: bool) !GpuBackend {
    const props = c.SDL_CreateProperties();
    defer c.SDL_DestroyProperties(props);
    const flags: c.SDL_WindowFlags = c.SDL_WINDOW_HIGH_PIXEL_DENSITY | c.SDL_WINDOW_RESIZABLE | c.SDL_WINDOW_HIDDEN | (if (o.fullscreen) c.SDL_WINDOW_FULLSCREEN else 0) | (if (builtin.os.tag == .macos) c.SDL_WINDOW_METAL else 0);
    _ = c.SDL_SetStringProperty(props, c.SDL_PROP_WINDOW_CREATE_TITLE_STRING, o.title);
    _ = c.SDL_SetNumberProperty(props, c.SDL_PROP_WINDOW_CREATE_WIDTH_NUMBER, @intFromFloat(o.size.w));
    _ = c.SDL_SetNumberProperty(props, c.SDL_PROP_WINDOW_CREATE_HEIGHT_NUMBER, @intFromFloat(o.size.h));
    _ = c.SDL_SetNumberProperty(props, c.SDL_PROP_WINDOW_CREATE_FLAGS_NUMBER, @intCast(flags));
    const window = c.SDL_CreateWindowWithProperties(props) orelse return error.NoWindow;
    errdefer c.SDL_DestroyWindow(window);
    // The window's size in logical pixels, as DVUI's SDL backend makes it.
    const scale = c.SDL_GetDisplayContentScale(c.SDL_GetDisplayForWindow(window));
    if (scale != 0 and scale != 1) _ = c.SDL_SetWindowSize(window, @intFromFloat(scale * o.size.w), @intFromFloat(scale * o.size.h));
    if (o.min_size) |m| _ = c.SDL_SetWindowMinimumSize(window, @intFromFloat(@max(scale, 1) * m.w), @intFromFloat(@max(scale, 1) * m.h));
    if (o.max_size) |m| _ = c.SDL_SetWindowMaximumSize(window, @intFromFloat(@max(scale, 1) * m.w), @intFromFloat(@max(scale, 1) * m.h));

    const soft = c.SDL_CreateSurface(1, 1, c.SDL_PIXELFORMAT_RGBA32) orelse return error.NoSurface;
    errdefer c.SDL_DestroySurface(soft);
    const renderer = c.SDL_CreateSoftwareRenderer(soft) orelse return error.NoRenderer;
    var back: GpuBackend = .{ .sdl = Sdl.init(o.io, window, renderer), .window = window, .soft = soft, .show = !o.hidden };
    errdefer c.SDL_DestroyRenderer(renderer);
    back.sdl.init_opts_save = o;
    back.sdl.we_own_window = true;
    back.sdl.sdl_quit = !child;
    // AccessKit starts in the first `begin`; the window shows at its first frame (`renderPresent`).
    back.sdl.ak_should_initialized = dvui.accesskit_enabled;

    const p = present orelse return error.NoPresent;
    const px = pixels(window);
    const id = if (std.mem.eql(u8, videoDriver(), "offscreen"))
        try p.addOffscreen(px[0], px[1])
    else blk: {
        const nh = try nativeOf(window);
        break :blk p.addWindow(nh, px[0], px[1]) catch {
            if (!child) _ = fail(.{ .surface = .{ .driver = videoDriver(), .why = p.why() } }, true);
            return error.GpuStart;
        };
    };
    back.rec = uirec.Window.init(gpa, p, id);
    return back;
}

fn pixels(window: *c.SDL_Window) [2]u32 {
    var w: c_int = 0;
    var h: c_int = 0;
    _ = c.SDL_GetWindowSizeInPixels(window, &w, &h);
    return .{ @intCast(@max(w, 1)), @intCast(@max(h, 1)) };
}

extern fn SDL_Metal_CreateView(w: *c.SDL_Window) ?*anyopaque;
extern fn SDL_Metal_GetLayer(view: *anyopaque) ?*anyopaque;

/// The native handles of the window for a `WGPUSurface` (as spike S3).
fn nativeOf(window: *c.SDL_Window) !gpu.Native {
    const props = c.SDL_GetWindowProperties(window);
    switch (builtin.os.tag) {
        .windows => {
            const hwnd = c.SDL_GetPointerProperty(props, c.SDL_PROP_WINDOW_WIN32_HWND_POINTER, null) orelse return error.NoNativeWindow;
            return .{ .win32 = .{ .hinstance = c.SDL_GetPointerProperty(props, c.SDL_PROP_WINDOW_WIN32_INSTANCE_POINTER, null), .hwnd = hwnd } };
        },
        .macos => {
            const v = SDL_Metal_CreateView(window) orelse return error.NoMetalView;
            return .{ .metal_layer = SDL_Metal_GetLayer(v) orelse return error.NoMetalLayer };
        },
        else => {
            if (c.SDL_GetPointerProperty(props, c.SDL_PROP_WINDOW_WAYLAND_DISPLAY_POINTER, null)) |d| {
                return .{ .wayland = .{ .display = d, .surface = c.SDL_GetPointerProperty(props, c.SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER, null) orelse return error.NoWaylandSurface } };
            }
            const d = c.SDL_GetPointerProperty(props, c.SDL_PROP_WINDOW_X11_DISPLAY_POINTER, null) orelse return error.NoNativeWindow;
            const xid = c.SDL_GetNumberProperty(props, c.SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0);
            if (xid == 0) return error.NoNativeWindow;
            return .{ .xlib = .{ .display = d, .window = @intCast(xid) } };
        },
    }
}

/// Whether the window shows (or will with its first frame): else P skips its records.
pub fn windowShown(self: *GpuBackend) bool {
    const off = c.SDL_WINDOW_HIDDEN | c.SDL_WINDOW_MINIMIZED | c.SDL_WINDOW_OCCLUDED;
    return self.show or c.SDL_GetWindowFlags(self.window) & off == 0;
}

/// A record of this window is free: a frame now does not wait for P.
pub fn slotFree(self: *GpuBackend) bool {
    const p = present orelse return true;
    const r = if (self.rec) |*x| x else return true;
    return r.rec != null or p.freeSlots(r.id) > 0;
}

/// Wait up to `ms` for a free record of this window.
pub fn waitSlot(self: *GpuBackend, ms: u32) void {
    const p = present orelse return;
    if (self.rec) |r| p.waitFree(r.id, ms);
}

pub fn deinit(self: *GpuBackend) void {
    // P lets go of the surface before SDL destroys the window.
    if (self.rec) |*r| r.deinit(present != null);
    self.rec = null;
    const soft = self.soft;
    self.sdl.deinit();
    c.SDL_DestroySurface(soft);
}

pub fn backend(self: *GpuBackend) dvui.Backend {
    return dvui.Backend.init(self);
}

// ---------------------------------------------------------------- platform: DVUI's SDL backend

pub fn nanoTime(self: *GpuBackend) i128 {
    return self.sdl.nanoTime();
}

pub fn realTime(self: *GpuBackend) i128 {
    return self.sdl.realTime();
}

pub fn sleep(self: *GpuBackend, ns: u64) void {
    self.sdl.sleep(ns);
}

pub fn pixelSize(self: *GpuBackend) dvui.Size.Physical {
    const px = pixels(self.window);
    return .{ .w = @floatFromInt(px[0]), .h = @floatFromInt(px[1]) };
}

pub fn windowSize(self: *GpuBackend) dvui.Size.Natural {
    return self.sdl.windowSize();
}

pub fn contentScale(self: *GpuBackend) f32 {
    return self.sdl.contentScale();
}

pub fn setCursor(self: *GpuBackend, cursor: dvui.enums.Cursor) void {
    self.sdl.setCursor(cursor);
}

pub fn textInputRect(self: *GpuBackend, rect: ?dvui.Rect.Natural) void {
    self.sdl.textInputRect(rect);
}

pub fn clipboardPasteRequest(self: *GpuBackend) !void {
    try self.sdl.clipboardPasteRequest();
}

pub fn primarySelectionText(self: *GpuBackend) ![]const u8 {
    return self.sdl.primarySelectionText();
}

pub fn clipboardTextSet(self: *GpuBackend, text: []const u8) !void {
    try self.sdl.clipboardTextSet(text);
}

pub fn openURL(self: *GpuBackend, url: []const u8, new_window: bool) !void {
    try self.sdl.openURL(url, new_window);
}

pub fn preferredColorScheme(self: *GpuBackend) ?dvui.enums.ColorScheme {
    return self.sdl.preferredColorScheme();
}

pub fn prefersReducedMotion(self: *GpuBackend) bool {
    return self.sdl.prefersReducedMotion();
}

pub fn refresh(self: *GpuBackend) void {
    self.sdl.refresh();
}

pub fn accessKitShouldInitialize(self: *GpuBackend) bool {
    return self.sdl.ak_should_initialized;
}

/// AccessKit is up; the window still shows only at its first frame.
pub fn accessKitInitInBegin(self: *GpuBackend) !void {
    self.sdl.ak_should_initialized = false;
}

pub fn native(self: *GpuBackend, win: *dvui.Window) dvui.Window.Native {
    return self.sdl.native(win);
}

pub fn title(self: *GpuBackend, win: *dvui.Window, new_title: []const u8) void {
    self.sdl.title(win, new_title);
}

pub fn windowStateSet(self: *GpuBackend, win: *dvui.Window, state: dvui.enums.WindowState) void {
    self.sdl.windowStateSet(win, state);
}

pub fn waitEventTimeout(self: *GpuBackend, timeout_micros: u32) !bool {
    return self.sdl.waitEventTimeout(timeout_micros);
}

/// All SDL events, each to the DVUI window of its SDL window (child windows included).
pub fn addAllEvents(self: *GpuBackend, win: *dvui.Window) !void {
    var event: c.SDL_Event = undefined;
    while (c.SDL_PollEvent(&event)) {
        if (c.SDL_GetWindowFromEvent(&event)) |target| {
            _ = try self.addEventTo(&event, win, target);
        } else _ = try self.addEvent(win, event);
    }
}

fn addEventTo(self: *GpuBackend, event: *c.SDL_Event, win: *dvui.Window, target: *c.SDL_Window) !bool {
    if (self.window == target) {
        _ = try self.addEvent(win, event.*);
        return true;
    }
    var it = win.child_os_wins.iterator();
    while (it.next_peek()) |child| {
        if (try addEventTo(child.value.backend, event, child.value.dvui_win, target)) return true;
    }
    return false;
}

/// One SDL event: the pointer in physical pixels of this backend; hidden and shown windows for P;
/// the rest as DVUI's SDL backend has it.
pub fn addEvent(self: *GpuBackend, win: *dvui.Window, event: c.SDL_Event) !bool {
    switch (event.type) {
        c.SDL_EVENT_MOUSE_MOTION => {
            if (event.motion.which == c.SDL_TOUCH_MOUSEID and !self.sdl.touch_mouse_events) return false;
            const scale = uirec.pointerScale(self.pixelSize().w, self.windowSize().w);
            return try win.addEventMouseMotion(.{ .pt = .{ .x = event.motion.x * scale, .y = event.motion.y * scale } });
        },
        c.SDL_EVENT_WINDOW_HIDDEN, c.SDL_EVENT_WINDOW_MINIMIZED, c.SDL_EVENT_WINDOW_OCCLUDED => self.visible(false),
        c.SDL_EVENT_WINDOW_SHOWN, c.SDL_EVENT_WINDOW_RESTORED, c.SDL_EVENT_WINDOW_EXPOSED, c.SDL_EVENT_WINDOW_MAXIMIZED => {
            exposed = true;
            self.visible(true);
        },
        else => {},
    }
    return self.sdl.addEvent(win, event);
}

fn visible(self: *GpuBackend, on: bool) void {
    const r = self.rec orelse return;
    if (present) |p| p.setVisible(r.id, on);
}

// ---------------------------------------------------------------- render: frame records

pub fn begin(self: *GpuBackend, arena: std.mem.Allocator) !void {
    // Arena, paste, cursor tracking; its renderer is the 1x1 one.
    try self.sdl.begin(arena);
    if (self.rec) |*r| {
        const px = pixels(self.window);
        r.begin(px[0], px[1], list_frame);
    }
}

pub fn end(self: *GpuBackend) !void {
    try self.sdl.end();
}

/// The window's record goes to P; the window shows with its first frame.
pub fn renderPresent(self: *GpuBackend) void {
    const r = if (self.rec) |*x| x else return;
    if (present == null) return;
    _ = r.present() catch |e| {
        std.debug.print("[host] gpu: the frame was not drawn: {s}\n", .{@errorName(e)});
        return;
    };
    if (self.show) {
        self.show = false;
        const hidden = c.SDL_GetWindowFlags(self.window) & c.SDL_WINDOW_HIDDEN != 0;
        _ = c.SDL_ShowWindow(self.window);
        if (check) std.debug.print("[host] gpu: window {d} shown with frame {d} (hidden before: {s})\n", .{ r.id, r.handed, if (hidden) "yes" else "no" });
        // Read back from P: `Options.latency` as `configure` uses it (tests/dvui/gpu/run.sh).
        if (check) std.debug.print("[host] gpu: present latency {d}\n", .{present.?.latency()});
    }
}

fn recOf(self: *GpuBackend) !*uirec.Window {
    if (present == null) return error.BackendError;
    return if (self.rec) |*r| r else error.BackendError;
}

fn idOf(ptr: *anyopaque) u32 {
    return @truncate(@intFromPtr(ptr));
}

fn sourceOf(t: dvui.Texture) uiframe.Source {
    const v = @intFromPtr(t.ptr);
    if (v & canvas_tag != 0) return .{ .canvas = .{ .handle = v & ~canvas_tag, .filter = filterOf(t.interpolation) } };
    return .{ .texture = @truncate(v) };
}

fn filterOf(i: dvui.enums.TextureInterpolation) uiframe.Filter {
    return if (i == .nearest) .nearest else .linear;
}

fn wrapOf(w: dvui.enums.TextureWrap) uiframe.Wrap {
    return if (w == .repeat) .repeat else .clamp;
}

/// The byte order of a DVUI pixel format on a little-endian CPU; null: not 4 bytes per pixel.
fn orderOf(f: dvui.enums.TexturePixelFormat) ?uirec.Order {
    comptime std.debug.assert(builtin.cpu.arch.endian() == .little);
    return switch (f) {
        .rgba_32, .abgr_8_8_8_8 => uirec.Order.rgba,
        .bgra_32, .argb_8_8_8_8 => uirec.Order.bgra,
        .argb_32, .bgra_8_8_8_8 => .{ .r = 1, .g = 2, .b = 3, .a = 0 },
        .abgr_32, .rgba_8_8_8_8 => .{ .r = 3, .g = 2, .b = 1, .a = 0 },
        .rgbx_32, .xbgr_8_8_8_8 => .{ .r = 0, .g = 1, .b = 2, .a = null },
        .bgrx_32, .xrgb_8_8_8_8 => .{ .r = 2, .g = 1, .b = 0, .a = null },
        .xrgb_32, .bgrx_8_8_8_8 => .{ .r = 1, .g = 2, .b = 3, .a = null },
        .xbgr_32, .rgbx_8_8_8_8 => .{ .r = 3, .g = 2, .b = 1, .a = null },
        else => null,
    };
}

const Vertex = uiframe.Vertex;

/// dvui.Vertex is not extern: the same layout is used as it is, else the fields are copied.
const same_layout = @sizeOf(dvui.Vertex) == @sizeOf(Vertex) and @offsetOf(dvui.Vertex, "pos") == @offsetOf(Vertex, "pos") and
    @offsetOf(dvui.Vertex, "col") == @offsetOf(Vertex, "col") and @offsetOf(dvui.Vertex, "uv") == @offsetOf(Vertex, "uv") and
    @sizeOf(dvui.Point.Physical) == 8 and @offsetOf(dvui.Point.Physical, "y") == 4 and @sizeOf(dvui.Color.PMA) == 4 and
    @offsetOf(dvui.Color.PMA, "r") == 0 and @offsetOf(dvui.Color.PMA, "g") == 1 and @offsetOf(dvui.Color.PMA, "b") == 2;

var vtx_buf: std.ArrayList(Vertex) = .empty;

fn vertices(vtx: []const dvui.Vertex) ![]const Vertex {
    if (same_layout) return @as([*]const Vertex, @ptrCast(vtx.ptr))[0..vtx.len];
    vtx_buf.clearRetainingCapacity();
    try vtx_buf.ensureTotalCapacity(gpa, vtx.len);
    for (vtx) |v| vtx_buf.appendAssumeCapacity(.{ .pos = .{ v.pos.x, v.pos.y }, .col = .{ v.col.r, v.col.g, v.col.b, v.col.a }, .uv = .{ v.uv[0], v.uv[1] } });
    return vtx_buf.items;
}

pub fn drawClippedTriangles(self: *GpuBackend, texture: ?dvui.Texture, vtx: []const dvui.Vertex, idx: []const dvui.Vertex.Index, clipr: ?dvui.Rect.Physical) !void {
    const w = self.recOf() catch return;
    const clip: ?uirec.Rect = if (clipr) |r| uirec.scissor(r.x, r.y, r.w, r.h) else null;
    w.draw(if (texture) |t| sourceOf(t) else .none, try vertices(vtx), idx, clip) catch return dvui.Backend.GenericError.BackendError;
}

pub fn textureCreate(self: *GpuBackend, px: [*]const u8, o: dvui.Texture.CreateOptions) !dvui.Texture {
    const w = try self.recOf();
    const order = orderOf(o.format) orelse return dvui.Backend.TextureError.NotImplemented;
    const id = w.create(order, px[0 .. @as(usize, o.width) * o.height * 4], o.width, o.height, filterOf(o.interpolation), wrapOf(o.wrap_u), wrapOf(o.wrap_v)) catch return dvui.Backend.TextureError.TextureCreate;
    return .{ .ptr = @ptrFromInt(id), .width = o.width, .height = o.height, .format = o.format, .interpolation = o.interpolation, .wrap_u = o.wrap_u, .wrap_v = o.wrap_v };
}

pub fn textureUpdate(self: *GpuBackend, t: dvui.Texture, px: [*]const u8) !void {
    return self.textureUpdateSubRect(t, px, 0, 0, t.width, t.height);
}

pub fn textureUpdateSubRect(self: *GpuBackend, t: dvui.Texture, px: [*]const u8, x: u32, y: u32, w: u32, h: u32) !void {
    const wi = try self.recOf();
    const order = orderOf(t.format) orelse return dvui.Backend.TextureError.NotImplemented;
    wi.update(idOf(t.ptr), order, t.width, .{ .x = x, .y = y, .w = w, .h = h }, px) catch return dvui.Backend.TextureError.TextureUpdate;
}

pub fn textureDestroy(self: *GpuBackend, t: dvui.Texture) void {
    const w = self.recOf() catch return;
    w.destroy(idOf(t.ptr)) catch {};
}

pub fn textureCreateTarget(self: *GpuBackend, o: dvui.Texture.CreateOptions) !dvui.TextureTarget {
    const w = try self.recOf();
    const id = w.createTarget(o.width, o.height, filterOf(o.interpolation), wrapOf(o.wrap_u), wrapOf(o.wrap_v)) catch return dvui.Backend.TextureError.TextureCreate;
    return .{ .ptr = @ptrFromInt(id), .width = o.width, .height = o.height, .format = .rgba_32, .interpolation = o.interpolation, .wrap_u = o.wrap_u, .wrap_v = o.wrap_v };
}

pub fn textureClearTarget(self: *GpuBackend, t: dvui.TextureTarget) void {
    const w = self.recOf() catch return;
    w.clearTarget(idOf(t.ptr)) catch {};
}

pub fn textureDestroyTarget(self: *GpuBackend, t: dvui.TextureTarget) void {
    const w = self.recOf() catch return;
    w.destroy(idOf(t.ptr)) catch {};
}

/// A target is a texture of P already (TextureBinding): the same id.
pub fn textureFromTarget(_: *GpuBackend, t: dvui.TextureTarget) !dvui.Texture {
    return .cast(t);
}

pub fn textureFromTargetTemp(_: *GpuBackend, t: dvui.TextureTarget) !dvui.Texture {
    return .cast(t);
}

pub fn renderTarget(self: *GpuBackend, t: ?dvui.TextureTarget) !void {
    const w = self.recOf() catch return;
    w.renderTarget(if (t) |x| idOf(x.ptr) else null) catch return dvui.Backend.GenericError.BackendError;
}

pub fn textureBlend(self: *GpuBackend, t: dvui.Texture, b: dvui.Backend.TextureBlend) !void {
    const w = try self.recOf();
    w.blend(idOf(t.ptr), switch (b) {
        .over => .over,
        .add => .add,
        .copy => .copy,
    }) catch return dvui.Backend.TextureError.OutOfMemory;
}

/// `rect` of the current target as drawn so far (premultiplied RGBA rows): P reads it, the UI
/// waits (screenshots, specs).
pub fn readPixels(self: *GpuBackend, rect: dvui.Rect.Physical, out: [*]u8) !void {
    const w = try self.recOf();
    const r = uirec.scissor(rect.x, rect.y, rect.w, rect.h);
    const target = if (w.rec) |x| x.target else (if (w.carry.on) w.carry.target else 0);
    w.read(target, r, out[0 .. @as(usize, r.w) * r.h * 4]) catch return dvui.Backend.TextureError.TextureRead;
}

pub fn textureReadTarget(self: *GpuBackend, t: dvui.TextureTarget, out: [*]u8) !void {
    const w = try self.recOf();
    w.read(idOf(t.ptr), .{ .x = 0, .y = 0, .w = t.width, .h = t.height }, out[0 .. @as(usize, t.width) * t.height * 4]) catch return dvui.Backend.TextureError.TextureRead;
}
