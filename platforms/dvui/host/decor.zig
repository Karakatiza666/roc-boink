//! Window decorations (docs/gpu/DESIGN.md, "Desktop: Wayland decorations").
//!
//! Who draws the title bar and the window frame, chosen once before SDL starts
//! (`chooseVideo`, called by `loop.zig`):
//!
//! - **X11**: the window manager (`system`).
//! - **Wayland, the compositor offers xdg-decoration** (KDE, wlroots compositors such as
//!   sway or labwc, Hyprland, COSMIC): the compositor (`server`). The host probes the
//!   registry for `zxdg_decoration_manager_v1` with its own short connection
//!   (libwayland-client, loaded at run time as SDL does) and tells SDL not to load
//!   libdecor; SDL then asks for server-side decorations.
//! - **Wayland without xdg-decoration** (GNOME, Weston): the host draws them (`app`): a
//!   title bar in DVUI at the top of every OS window (title, minimize, maximize or
//!   restore, close) in the window's own theme, and a 1 px frame. Moving and resizing go
//!   through SDL's hit test (`SDL_SetWindowHitTest`: the bar is `DRAGGABLE`, a band
//!   along the edges resizes), which SDL turns into `xdg_toplevel.move`/`resize`; a
//!   right click on the bar opens the compositor's window menu. Close sends the same
//!   `SDL_EVENT_WINDOW_CLOSE_REQUESTED` as the compositor's close, so `on_close` decides
//!   as it does for any close.
//! - **libdecor** only when asked for: `BOINK_DECOR=libdecor`, `LIBDECOR_PLUGIN_DIR` set,
//!   or a plugin directory in `BOINK_LIBDECOR_DIR` or `libdecor/` next to the binary. The
//!   GTK plugin's abort seen on this machine (`GLib-GIO-ERROR ... 'antialiasing'`) is
//!   not ours: the VS Code snap's terminal exports its own `GSETTINGS_SCHEMA_DIR` and
//!   `XDG_DATA_DIRS`, older GSettings schemas than the system's GTK reads. Any GTK 3 app
//!   started from there aborts the same way; so in this mode the host first restores
//!   the variables the snap saved as `*_VSCODE_SNAP_ORIG`.
//!
//! - **Windows**: the system (`system`); `BOINK_DECOR` and `BOINK_VIDEO` do nothing there.
//!
//! `BOINK_DECOR=auto|server|app|libdecor|none` overrides the choice (`app` also works
//! under X11 and over a compositor that offers xdg-decoration: the window is made
//! borderless; `none`: no decorations at all).
const std = @import("std");
const builtin = @import("builtin");
const dvui = @import("dvui");

/// The window host (DVUI's SDL3 backend); the testing backend draws no decorations.
const sdl = dvui.backend.kind == .sdl3;
const c = if (sdl) dvui.backend.c else struct {};

pub const Mode = enum {
    /// The X11 window manager.
    system,
    /// The Wayland compositor (xdg-decoration).
    server,
    /// The host's own title bar and frame (DVUI).
    app,
    /// libdecor and its plugin (asked for).
    libdecor,
    /// None (`BOINK_DECOR=none`).
    none,
};

pub var mode: Mode = .system;

/// The title bar's height, the buttons' size and the resize band (logical pixels).
pub const BAR_H: f32 = 36;
const BTN: f32 = 24;
const BTN_GAP: f32 = 6;
const EDGE: f32 = 5;

// ------------------------------------------------------------ the choice

extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;
extern "c" fn unsetenv(name: [*:0]const u8) c_int;
extern "c" fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
extern "c" fn dlsym(handle: ?*anyopaque, name: [*:0]const u8) ?*anyopaque;
extern "c" fn dlclose(handle: ?*anyopaque) c_int;
extern "c" var environ: [*:null]?[*:0]u8;

fn env(name: [*:0]const u8) ?[]const u8 {
    const v = std.c.getenv(name) orelse return null;
    const s = std.mem.span(v);
    return if (s.len == 0) null else s;
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn isDir(path: [*:0]const u8) bool {
    const linux = std.os.linux;
    const rc = linux.open(path, .{ .ACCMODE = .RDONLY, .DIRECTORY = true }, 0);
    if (@as(isize, @bitCast(rc)) < 0) return false;
    _ = linux.close(@intCast(rc));
    return true;
}

/// A libdecor plugin directory: `BOINK_LIBDECOR_DIR`, else `libdecor/` next to the binary
/// when it holds `libdecor-cairo.so`.
fn pluginDir(buf: *[4096]u8) ?[*:0]const u8 {
    const linux = std.os.linux;
    if (env("BOINK_LIBDECOR_DIR")) |d| {
        const z = std.mem.printSentinel(buf, "{s}", .{d}, 0) catch return null;
        return if (isDir(z)) z else null;
    }
    var exe: [4096]u8 = undefined;
    const n = linux.readlink("/proc/self/exe", &exe, exe.len);
    if (@as(isize, @bitCast(n)) <= 0) return null;
    const dir = std.fs.path.dirname(exe[0..n]) orelse return null;
    const z = std.mem.printSentinel(buf, "{s}/libdecor/libdecor-cairo.so", .{dir}, 0) catch return null;
    const rc = linux.open(z, .{ .ACCMODE = .RDONLY }, 0);
    if (@as(isize, @bitCast(rc)) < 0) return null;
    _ = linux.close(@intCast(rc));
    return std.mem.printSentinel(buf, "{s}/libdecor", .{dir}, 0) catch null;
}

/// SDL must not load libdecor (it would draw its own frame, or abort in GTK).
fn noLibdecor() void {
    // (DVUI's `initSDL` sets the "prefer libdecor" hint; without libdecor it does nothing.)
    _ = setenv("SDL_VIDEO_WAYLAND_ALLOW_LIBDECOR", "0", 1);
}

/// A window's size with the app-drawn title bar and frame around its content (the
/// `size` and `min_size` props are the content's).
pub fn grow(s: dvui.Size) dvui.Size {
    if (!sdl or mode != .app) return s;
    return .{ .w = s.w + 2, .h = s.h + BAR_H + 2 };
}

/// The VS Code snap runs its terminals (and what they start) with its own GTK and
/// GSettings paths and keeps the originals as `NAME_VSCODE_SNAP_ORIG` (empty: unset).
/// GTK in our process (libdecor's GTK plugin) needs the system's: put them back.
/// Returns how many it restored.
pub fn restoreSnapEnv() usize {
    const suffix = "_VSCODE_SNAP_ORIG";
    var names: [32][128]u8 = undefined;
    var vals: [32]?[]const u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (environ[i]) |e| : (i += 1) {
        const kv = std.mem.span(e);
        const eq = std.mem.indexOfScalar(u8, kv, '=') orelse continue;
        const key = kv[0..eq];
        if (!std.mem.endsWith(u8, key, suffix) or key.len == suffix.len) continue;
        const base = key[0 .. key.len - suffix.len];
        if (base.len >= 127 or n == names.len) continue;
        @memcpy(names[n][0..base.len], base);
        names[n][base.len] = 0;
        vals[n] = if (eq + 1 < kv.len) kv[eq + 1 ..] else null;
        n += 1;
    }
    // Set after the scan: setenv may move `environ`.
    var buf: [8192]u8 = undefined;
    for (0..n) |k| {
        const name: [*:0]const u8 = @ptrCast(&names[k]);
        if (vals[k]) |v| {
            const z = std.mem.printSentinel(&buf, "{s}", .{v}, 0) catch continue;
            _ = setenv(name, z, 1);
        } else _ = unsetenv(name);
    }
    return n;
}

/// Does the Wayland compositor offer xdg-decoration (`zxdg_decoration_manager_v1`)?
/// Null: no connection (libwayland-client missing, or no compositor).
pub fn probeXdgDecoration() ?bool {
    const lib = dlopen("libwayland-client.so.0", 2) orelse return null; // RTLD_NOW
    defer _ = dlclose(lib);
    const Connect = *const fn (?[*:0]const u8) callconv(.c) ?*anyopaque;
    const Disconnect = *const fn (*anyopaque) callconv(.c) void;
    const Roundtrip = *const fn (*anyopaque) callconv(.c) c_int;
    const GetVersion = *const fn (*anyopaque) callconv(.c) u32;
    const MarshalArray = *const fn (*anyopaque, u32, *const anyopaque, u32, u32, [*]u64) callconv(.c) ?*anyopaque;
    const AddListener = *const fn (*anyopaque, *const anyopaque, ?*anyopaque) callconv(.c) c_int;
    const Destroy = *const fn (*anyopaque) callconv(.c) void;
    const connect: Connect = @ptrCast(@alignCast(dlsym(lib, "wl_display_connect") orelse return null));
    const disconnect: Disconnect = @ptrCast(@alignCast(dlsym(lib, "wl_display_disconnect") orelse return null));
    const roundtrip: Roundtrip = @ptrCast(@alignCast(dlsym(lib, "wl_display_roundtrip") orelse return null));
    const version: GetVersion = @ptrCast(@alignCast(dlsym(lib, "wl_proxy_get_version") orelse return null));
    const marshal: MarshalArray = @ptrCast(@alignCast(dlsym(lib, "wl_proxy_marshal_array_flags") orelse return null));
    const add_listener: AddListener = @ptrCast(@alignCast(dlsym(lib, "wl_proxy_add_listener") orelse return null));
    const destroy: Destroy = @ptrCast(@alignCast(dlsym(lib, "wl_proxy_destroy") orelse return null));
    const registry_iface = dlsym(lib, "wl_registry_interface") orelse return null;

    const display = connect(null) orelse return null;
    defer disconnect(display);
    // wl_display.get_registry (opcode 1): one new_id argument.
    var args = [1]u64{0};
    const registry = marshal(display, 1, registry_iface, version(display), 0, &args) orelse return null;
    defer destroy(registry);
    const Found = struct {
        var found: bool = false;
        fn global(_: ?*anyopaque, _: ?*anyopaque, _: u32, iface: [*:0]const u8, _: u32) callconv(.c) void {
            if (std.mem.eql(u8, std.mem.span(iface), "zxdg_decoration_manager_v1")) found = true;
        }
        fn remove(_: ?*anyopaque, _: ?*anyopaque, _: u32) callconv(.c) void {}
    };
    Found.found = false;
    const listener = [2]*const anyopaque{ @ptrCast(&Found.global), @ptrCast(&Found.remove) };
    if (add_listener(registry, @ptrCast(&listener), null) != 0) return null;
    if (roundtrip(display) < 0) return null;
    return Found.found;
}

/// Pick the video driver and the decorations before SDL starts. Returns what was chosen,
/// for the log line.
pub fn chooseVideo() []const u8 {
    // Windows and macOS: the system draws the frame and SDL has one driver (XQuartz sets DISPLAY, but this SDL has no X11).
    if (comptime builtin.os.tag != .linux) return "default";
    const want_decor = env("BOINK_DECOR") orelse "auto";
    const want = env("BOINK_VIDEO") orelse "auto";
    const wayland_display = env("WAYLAND_DISPLAY") != null;
    const x11_display = env("DISPLAY") != null;
    const app_forced = eql(want_decor, "app");
    var driver: []const u8 = undefined;
    if (env("SDL_VIDEO_DRIVER")) |d| {
        driver = d;
    } else if (eql(want, "x11") or (!wayland_display and x11_display)) {
        _ = setenv("SDL_VIDEO_DRIVER", "x11", 1);
        driver = "x11";
    } else if (wayland_display) {
        driver = "wayland";
    } else return "default";
    if (!eql(driver, "wayland")) {
        mode = if (app_forced) .app else if (eql(want_decor, "none")) .none else .system;
        return if (mode == .app) "x11 (decorations: app)" else "x11";
    }
    // Wayland.
    if (eql(want_decor, "none")) {
        mode = .none;
        noLibdecor();
        return "wayland (no decorations)";
    }
    if (app_forced) {
        mode = .app;
        noLibdecor();
        return "wayland (decorations: app, as BOINK_DECOR asks)";
    }
    var buf: [4096]u8 = undefined;
    const user_dir = env("LIBDECOR_PLUGIN_DIR") != null;
    const dir = if (user_dir) null else pluginDir(&buf);
    if (eql(want_decor, "libdecor") or user_dir or dir != null) {
        mode = .libdecor;
        if (dir) |d| _ = setenv("LIBDECOR_PLUGIN_DIR", d, 1);
        _ = restoreSnapEnv();
        return if (dir != null) "wayland (decorations: libdecor, its plugin directory)" else "wayland (decorations: libdecor)";
    }
    if (eql(want_decor, "server")) {
        mode = .server;
        noLibdecor();
        return "wayland (decorations: server, as BOINK_DECOR asks)";
    }
    const ssd = probeXdgDecoration();
    if (ssd == null and x11_display and !eql(want, "wayland")) {
        // No Wayland connection after all: XWayland.
        _ = setenv("SDL_VIDEO_DRIVER", "x11", 1);
        mode = .system;
        return "x11 (no Wayland connection)";
    }
    noLibdecor();
    if (ssd orelse false) {
        mode = .server;
        return "wayland (decorations: server, xdg-decoration)";
    }
    mode = .app;
    return "wayland (decorations: app, no xdg-decoration)";
}

// ------------------------------------------------------------ hit test

/// SDL_HitTestResult, in its order.
pub const Hit = enum(c_int) { normal, draggable, resize_top_left, resize_top, resize_top_right, resize_right, resize_bottom_right, resize_bottom, resize_bottom_left, resize_left };

/// What the point (x, y) of a w x h window (logical pixels) is: a resize band along
/// the edges (not while maximized), the title bar left of the buttons, else normal.
pub fn hit(x: f32, y: f32, w: f32, h: f32, bar_h: f32, buttons_x: f32, edges: bool) Hit {
    if (edges) {
        const corner = EDGE * 3;
        const top = y < EDGE;
        const bottom = y >= h - EDGE;
        const left = x < EDGE;
        const right = x >= w - EDGE;
        if ((top and x < corner) or (left and y < corner)) return .resize_top_left;
        if ((top and x >= w - corner) or (right and y < corner)) return .resize_top_right;
        if ((bottom and x < corner) or (left and y >= h - corner)) return .resize_bottom_left;
        if ((bottom and x >= w - corner) or (right and y >= h - corner)) return .resize_bottom_right;
        if (top) return .resize_top;
        if (bottom) return .resize_bottom;
        if (left) return .resize_left;
        if (right) return .resize_right;
    }
    if (y < bar_h and x < buttons_x) return .draggable;
    return .normal;
}

test hit {
    const t = std.testing;
    try t.expectEqual(Hit.draggable, hit(100, 10, 640, 480, 36, 560, true));
    try t.expectEqual(Hit.normal, hit(580, 10, 640, 480, 36, 560, true));
    try t.expectEqual(Hit.normal, hit(100, 100, 640, 480, 36, 560, true));
    try t.expectEqual(Hit.resize_top, hit(100, 1, 640, 480, 36, 560, true));
    try t.expectEqual(Hit.draggable, hit(100, 1, 640, 480, 36, 560, false));
    try t.expectEqual(Hit.resize_bottom_right, hit(639, 479, 640, 480, 36, 560, true));
    try t.expectEqual(Hit.resize_left, hit(0, 200, 640, 480, 36, 560, true));
    try t.expectEqual(Hit.resize_top_left, hit(2, 2, 640, 480, 36, 560, true));
}

/// One decorated OS window's hit regions (logical pixels), read by SDL's hit test.
const Slot = struct {
    id: u32 = 0,
    bar_h: f32 = 0,
    buttons_x: f32 = 0,
    /// The last `[win] decor` line's numbers (`BOINK_LOG_WINDOW`).
    logged: [7]f32 = @splat(-1),
};
/// DVUI allows 32 child OS windows (`loop.zig`), plus the main one.
var slots: [40]Slot = @splat(.{});

fn slotOf(win: anytype) ?*Slot {
    if (!sdl) return null;
    const id = c.SDL_GetWindowID(win);
    for (&slots) |*s| if (s.id == id) return s;
    // A new window: a free slot, or one whose window is gone.
    for (&slots) |*s| if (s.id == 0 or c.SDL_GetWindowFromID(s.id) == null) {
        s.* = .{ .id = id };
        if (mode == .app) _ = c.SDL_SetWindowHitTest(win, &hitTest, s);
        _ = c.SDL_SetWindowBordered(win, false);
        return s;
    };
    return null;
}

fn edgesOn(flags: u64) bool {
    if (!sdl) return false;
    return flags & (c.SDL_WINDOW_MAXIMIZED | c.SDL_WINDOW_FULLSCREEN) == 0 and flags & c.SDL_WINDOW_RESIZABLE != 0;
}

/// The hit test of a point of window `win` (logical pixels), as SDL asks it.
pub fn hitAt(win: anytype, x: f32, y: f32) Hit {
    if (!sdl) return .normal;
    const s = slotOf(win) orelse return .normal;
    var w: c_int = 0;
    var h: c_int = 0;
    _ = c.SDL_GetWindowSize(win, &w, &h);
    return hit(x, y, @floatFromInt(w), @floatFromInt(h), s.bar_h, s.buttons_x, edgesOn(c.SDL_GetWindowFlags(win)));
}

fn hitTest(win: ?*c.SDL_Window, area: [*c]const c.SDL_Point, data: ?*anyopaque) callconv(.c) c.SDL_HitTestResult {
    _ = data;
    const p = area[0];
    return @intCast(@intFromEnum(hitAt(win.?, @floatFromInt(p.x), @floatFromInt(p.y))));
}

// ------------------------------------------------------------ the title bar

pub const Button = enum { minimize, maximize, close };

/// The DVUI tag of a decoration button (the window driver's `decor` line clicks it).
pub fn tagOf(b: Button) []const u8 {
    return switch (b) {
        .minimize => "decor_minimize",
        .maximize => "decor_maximize",
        .close => "decor_close",
    };
}

/// The decoration of one OS window in this frame: `begin` before the window node's
/// content, `end` after it.
pub const Frame = struct {
    outer: ?*dvui.BoxWidget = null,
    framed: bool = false,
};

/// Window node `h` (id_extra) titled `title`: in `app` mode, a box over the whole
/// window with the title bar at its top; the content follows inside it.
pub fn begin(h: u32, title: []const u8) Frame {
    if (!sdl) return .{};
    const cw = dvui.currentWindow();
    const win = cw.backend.impl.window;
    logSize(win);
    if (mode != .app and mode != .none) return .{};
    const slot = slotOf(win) orelse return .{};
    if (mode == .none) return .{};
    const flags = c.SDL_GetWindowFlags(win);
    if (flags & c.SDL_WINDOW_FULLSCREEN != 0) {
        slot.bar_h = 0;
        slot.buttons_x = 0;
        return .{};
    }
    const maxed = flags & c.SDL_WINDOW_MAXIMIZED != 0;
    const active = flags & c.SDL_WINDOW_INPUT_FOCUS != 0;
    const th = dvui.themeGet();
    const framed = !maxed;
    const outer = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .id_extra = h, .padding = if (framed) .all(1) else .{}, .margin = .{}, .border = .{} });
    const fg = th.color(.window, .text).opacity(if (active) 1 else 0.6);
    // An overlay: the title centered over the whole bar, the buttons at its right end
    // (they stay in the window however long the title is: it ellipsizes).
    var bar = dvui.overlay(@src(), .{ .expand = .horizontal, .min_size_content = .{ .h = BAR_H }, .background = true, .color_fill = .{ .color = th.color(.window, .fill) }, .id_extra = h, .margin = .{}, .padding = .{ .x = BTN_GAP, .w = BTN_GAP } });
    const side = 3 * BTN + 4 * BTN_GAP;
    const avail = dvui.windowRect().w / cw.content_scale - 2 * side - 2 * BTN_GAP;
    dvui.labelNoFmt(@src(), title, .{ .align_x = 0.5, .ellipsize = true }, .{ .gravity_x = 0.5, .gravity_y = 0.5, .max_size_content = .{ .w = @max(0, avail), .h = BAR_H }, .font = dvui.Font.theme(.body).withWeight(.bold), .color_text = .{ .color = fg }, .id_extra = h, .margin = .{}, .padding = .{} });
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .gravity_y = 0.5, .id_extra = h, .margin = .{}, .padding = .{} });
    var clicked: ?Button = null;
    var buttons_left: f32 = std.math.floatMax(f32);
    var centers: [3]dvui.Point.Physical = undefined;
    for ([_]Button{ .minimize, .maximize, .close }, 0..) |b, k| {
        const r = button(b, maxed, fg, h, &clicked);
        buttons_left = @min(buttons_left, r.x);
        centers[k] = r.center();
    }
    row.deinit();
    const bar_rs = bar.data().borderRectScale();
    // Right click on the bar: the compositor's window menu.
    for (dvui.events()) |*e| {
        if (e.handled or e.evt != .mouse) continue;
        const m = e.evt.mouse;
        if (m.action != .press or m.button != .right or !bar_rs.r.contains(m.p) or m.p.x >= buttons_left) continue;
        e.handled = true;
        const ns = dvui.windowNaturalScale();
        _ = c.SDL_ShowWindowSystemMenu(win, @intFromFloat(m.p.x / ns), @intFromFloat(m.p.y / ns));
    }
    bar.deinit();
    // The line under the bar.
    const line: dvui.Rect.Physical = .{ .x = bar_rs.r.x, .y = bar_rs.r.y + bar_rs.r.h - bar_rs.s, .w = bar_rs.r.w, .h = bar_rs.s };
    line.fill(.{}, .{ .color = .{ .color = th.color(.window, .border) }, .fade = 0 });
    // The hit regions, in window (logical) pixels.
    const ns = dvui.windowNaturalScale();
    slot.bar_h = (bar_rs.r.y + bar_rs.r.h) / ns;
    slot.buttons_x = (buttons_left - BTN_GAP * bar_rs.s) / ns;
    if (log_on) {
        const now = [7]f32{ @round(slot.bar_h), @round(centers[0].x / ns), @round(centers[0].y / ns), @round(centers[1].x / ns), @round(centers[1].y / ns), @round(centers[2].x / ns), @round(centers[2].y / ns) };
        if (!std.mem.eql(f32, &now, &slot.logged)) {
            slot.logged = now;
            std.debug.print("[win] decor id={d} bar={d} minimize={d},{d} maximize={d},{d} close={d},{d}\n", .{ slot.id, now[0], now[1], now[2], now[3], now[4], now[5], now[6] });
        }
    }
    if (clicked) |b| act(win, b, maxed);
    return .{ .outer = outer, .framed = framed };
}

pub fn end(f: *Frame) void {
    const o = f.outer orelse return;
    o.deinit();
    if (f.framed) {
        const th = dvui.themeGet();
        dvui.windowRectPixels().stroke(.{}, .{ .thickness = dvui.windowNaturalScale(), .color = .{ .color = th.color(.window, .border) } });
    }
    f.outer = null;
}

/// One round button with its glyph; returns its rect (physical pixels).
fn button(b: Button, maxed: bool, fg: dvui.Color, h: u32, clicked: *?Button) dvui.Rect.Physical {
    const th = dvui.themeGet();
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{
        .id_extra = (@as(usize, h) << 2) | @intFromEnum(b),
        .tag = tagOf(b),
        .label = .{ .text = switch (b) {
            .minimize => "Minimize",
            .maximize => if (maxed) "Restore" else "Maximize",
            .close => "Close",
        } },
        .min_size_content = .{ .w = BTN, .h = BTN },
        .max_size_content = .{ .w = BTN, .h = BTN },
        .gravity_y = 0.5,
        .margin = .{ .x = BTN_GAP / 2, .w = BTN_GAP / 2 },
        .padding = .{},
        .border = .{},
        .corners = .all(BTN / 2),
        .background = true,
        .color_fill = .{ .color = th.color(.control, .fill) },
        .color_fill_hover = .{ .color = th.color(.control, .fill_hover) },
        .color_fill_press = .{ .color = th.color(.control, .fill_press) },
        // Not a Tab stop: the window's own controls come first.
        .tab_index = 0,
    });
    bw.processEvents();
    bw.drawBackground();
    const rs = bw.data().contentRectScale();
    glyph(b, maxed, rs, fg);
    if (bw.clicked()) clicked.* = b;
    const r = bw.data().borderRectScale().r;
    bw.deinit();
    return r;
}

fn glyph(b: Button, maxed: bool, rs: dvui.RectScale, col: dvui.Color) void {
    const lifo = dvui.currentWindow().lifo();
    const s = rs.s;
    const cx = rs.r.x + rs.r.w / 2;
    const cy = rs.r.y + rs.r.h / 2;
    const k: f32 = 4.5 * s; // half the glyph's size
    const t = 1.25 * s;
    const color: dvui.ColorOrGradient = .{ .color = col };
    switch (b) {
        .minimize => {
            var p = dvui.Path.Builder.init(lifo);
            defer p.deinit();
            p.addPoint(.{ .x = cx - k, .y = cy + k * 0.6 });
            p.addPoint(.{ .x = cx + k, .y = cy + k * 0.6 });
            p.build().stroke(.{ .thickness = t, .color = color });
        },
        .maximize => if (maxed) {
            // Restore: two overlapping squares.
            const a: dvui.Rect.Physical = .{ .x = cx - k, .y = cy - k + 2 * s, .w = 2 * k - 2 * s, .h = 2 * k - 2 * s };
            a.stroke(.{}, .{ .thickness = t, .color = color });
            var p = dvui.Path.Builder.init(lifo);
            defer p.deinit();
            p.addPoint(.{ .x = cx - k + 2 * s, .y = cy - k + 2 * s });
            p.addPoint(.{ .x = cx - k + 2 * s, .y = cy - k });
            p.addPoint(.{ .x = cx + k, .y = cy - k });
            p.addPoint(.{ .x = cx + k, .y = cy + k - 2 * s });
            p.addPoint(.{ .x = cx + k - 2 * s, .y = cy + k - 2 * s });
            p.build().stroke(.{ .thickness = t, .color = color });
        } else {
            const a: dvui.Rect.Physical = .{ .x = cx - k, .y = cy - k, .w = 2 * k, .h = 2 * k };
            a.stroke(.{}, .{ .thickness = t, .color = color });
        },
        .close => {
            for ([_][2]f32{ .{ -1, 1 }, .{ 1, -1 } }) |d| {
                var p = dvui.Path.Builder.init(lifo);
                defer p.deinit();
                p.addPoint(.{ .x = cx - k, .y = cy + d[0] * k });
                p.addPoint(.{ .x = cx + k, .y = cy + d[1] * k });
                p.build().stroke(.{ .thickness = t, .color = color });
            }
        },
    }
}

/// A decoration button's action on SDL window `win`.
pub fn act(win: anytype, b: Button, maxed: bool) void {
    if (!sdl) return;
    switch (b) {
        .minimize => _ = c.SDL_MinimizeWindow(win),
        .maximize => _ = if (maxed) c.SDL_RestoreWindow(win) else c.SDL_MaximizeWindow(win),
        .close => {
            // The compositor's close request, as SDL reports it: the same path as any
            // close (the main window's `on_close`, a child's open flag).
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_EVENT_WINDOW_CLOSE_REQUESTED;
            ev.window.windowID = c.SDL_GetWindowID(win);
            _ = c.SDL_PushEvent(&ev);
        },
    }
}

// ------------------------------------------------------------ the window event log

/// `BOINK_LOG_WINDOW=1`: SDL's window and pointer events as `[win] ...` lines on standard
/// error, as SDL queues them (an event watch), for the real-input test
/// (`tests/dvui/window/realinput.py`) and the guided check (`tests/dvui/manual/decor.sh`).
/// Coordinates are window (logical) pixels. Lines:
///
///     [win] mode MODE                            once: who draws the decorations
///     [win] size id=N W H                        once per window: its size at the first frame
///     [win] decor id=N bar=H minimize=X,Y maximize=X,Y close=X,Y   (app mode) on a change
///     [win] motion id=N X Y   [win] down|up id=N BUTTON X Y
///     [win] enter|leave|focus|blur|shown|hidden|exposed|minimized|maximized|restored|close id=N
///     [win] moved id=N X Y    [win] resized id=N W H
pub var log_on: bool = false;

pub fn installLog() void {
    if (!sdl) return;
    const v = std.c.getenv("BOINK_LOG_WINDOW") orelse return;
    if (v[0] == 0 or v[0] == '0') return;
    log_on = true;
    std.debug.print("[win] mode {s}\n", .{@tagName(mode)});
    _ = c.SDL_AddEventWatch(&logWatch, null);
}

/// The first frame of a window: its size (`BOINK_LOG_WINDOW`).
var sized: [40]u32 = @splat(0);
pub fn logSize(win: anytype) void {
    if (!sdl or !log_on) return;
    const id = c.SDL_GetWindowID(win);
    for (&sized) |*s| {
        if (s.* == id) return;
        if (s.* == 0) {
            s.* = id;
            var w: c_int = 0;
            var h: c_int = 0;
            _ = c.SDL_GetWindowSize(win, &w, &h);
            std.debug.print("[win] size id={d} {d} {d}\n", .{ id, w, h });
            return;
        }
    }
}

fn logWatch(_: ?*anyopaque, ev: [*c]c.SDL_Event) callconv(.c) bool {
    const e: *c.SDL_Event = @ptrCast(ev);
    const p = std.debug.print;
    switch (e.type) {
        c.SDL_EVENT_MOUSE_MOTION => p("[win] motion id={d} {d:.1} {d:.1}\n", .{ e.motion.windowID, e.motion.x, e.motion.y }),
        c.SDL_EVENT_MOUSE_BUTTON_DOWN, c.SDL_EVENT_MOUSE_BUTTON_UP => p("[win] {s} id={d} {d} {d:.1} {d:.1}\n", .{ if (e.type == c.SDL_EVENT_MOUSE_BUTTON_DOWN) "down" else "up", e.button.windowID, e.button.button, e.button.x, e.button.y }),
        c.SDL_EVENT_WINDOW_MOVED => p("[win] moved id={d} {d} {d}\n", .{ e.window.windowID, e.window.data1, e.window.data2 }),
        c.SDL_EVENT_WINDOW_RESIZED => p("[win] resized id={d} {d} {d}\n", .{ e.window.windowID, e.window.data1, e.window.data2 }),
        else => {
            const name: []const u8 = switch (e.type) {
                c.SDL_EVENT_WINDOW_MOUSE_ENTER => "enter",
                c.SDL_EVENT_WINDOW_MOUSE_LEAVE => "leave",
                c.SDL_EVENT_WINDOW_FOCUS_GAINED => "focus",
                c.SDL_EVENT_WINDOW_FOCUS_LOST => "blur",
                c.SDL_EVENT_WINDOW_SHOWN => "shown",
                c.SDL_EVENT_WINDOW_HIDDEN => "hidden",
                c.SDL_EVENT_WINDOW_EXPOSED => "exposed",
                c.SDL_EVENT_WINDOW_OCCLUDED => "occluded",
                c.SDL_EVENT_WINDOW_MINIMIZED => "minimized",
                c.SDL_EVENT_WINDOW_MAXIMIZED => "maximized",
                c.SDL_EVENT_WINDOW_RESTORED => "restored",
                c.SDL_EVENT_WINDOW_CLOSE_REQUESTED => "close",
                else => return true,
            };
            p("[win] {s} id={d}\n", .{ name, e.window.windowID });
        },
    }
    return true;
}
