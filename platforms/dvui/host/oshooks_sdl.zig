//! The window host's desktop services for `tasks.zig` (DESIGN.md "Batch 3C"): the
//! system clipboard and the file choosers, both SDL3's. The headless host has none
//! (`tasks.os_hooks` stays empty: a clipboard of its own, `BOINK_CHOOSER`).
//!
//! - **Clipboard**: `SDL_GetClipboardText`/`SDL_SetClipboardText` on the UI thread
//!   (kinds 40 and 41 never wait).
//! - **Choosers** (kind 35): `SDL_ShowOpenFileDialog`, `SDL_ShowSaveFileDialog`,
//!   `SDL_ShowOpenFolderDialog` (on Linux the desktop portal over D-Bus, else zenity).
//!   SDL calls back on some thread once the user answers: the callback posts one
//!   completion to the waiting task (200 and the path, 7 dismissed, 6 and SDL's error)
//!   through the completion queue, which wakes the window. A canceled task's answer
//!   arrives later and is dropped as stale; the dialog itself stays until the user
//!   closes it (SDL has no call to close a dialog). `what` 3 (ST1b, a file button's
//!   `Dvui.file_button`) opens several files: the answer's text is their paths, one a line.
//! - **Pen** (EV8, `pointer.zig`): an event watch reads SDL3's pen events before DVUI's
//!   backend sees them (it reads the mouse events SDL also makes from a pen): while a pen is
//!   near or down, `pointer.pen` has its id, pressure, barrel pressure, tilt and rotation (as
//!   `twist`, 0 to 359), and the pointer events of the walk are kind `Pen`.
//! - **Pointer lock** (EV8, `|lock`): `pointer.lock_hook` turns SDL's relative mouse mode on
//!   (the cursor hidden, motion past the screen edge) and off.
const std = @import("std");
const dvui = @import("dvui");
const completion = @import("hostio").completion;
const tasks = @import("tasks.zig");
const pointer = @import("pointer.zig");

const c = dvui.backend.c;
const gpa = std.heap.c_allocator;

var window: ?*c.SDL_Window = null;

/// Install the hooks (the window loop, before `tasks.enableReal`).
pub fn install(w: *c.SDL_Window) void {
    window = w;
    tasks.os_hooks = .{ .clipboard_get = &clipboardGet, .clipboard_set = &clipboardSet, .choose = &choose };
    pointer.lock_hook = &lockPointer;
    _ = c.SDL_AddEventWatch(&penWatch, null);
}

pub fn uninstall() void {
    c.SDL_RemoveEventWatch(&penWatch, null);
    if (window) |wn| _ = c.SDL_SetWindowRelativeMouseMode(wn, false);
    pointer.lock_hook = null;
    pointer.pen = .{};
    window = null;
    tasks.os_hooks = .{};
}

fn lockPointer(on: bool) void {
    if (window) |wn| _ = c.SDL_SetWindowRelativeMouseMode(wn, on);
}

/// SDL3's pen events, in the thread that pushes them (the UI thread for a pen), before the
/// mouse events SDL makes from them reach DVUI.
fn penWatch(_: ?*anyopaque, e: [*c]c.SDL_Event) callconv(.c) bool {
    const ev = e.*;
    switch (ev.type) {
        c.SDL_EVENT_PEN_PROXIMITY_IN => pointer.pen = .{ .on = true, .id = penId(ev.pproximity.which) },
        c.SDL_EVENT_PEN_PROXIMITY_OUT => pointer.pen = .{},
        c.SDL_EVENT_PEN_DOWN, c.SDL_EVENT_PEN_UP, c.SDL_EVENT_PEN_MOTION => {
            pointer.pen.on = true;
            const which = switch (ev.type) {
                c.SDL_EVENT_PEN_MOTION => ev.pmotion.which,
                else => ev.ptouch.which,
            };
            pointer.pen.id = penId(which);
        },
        c.SDL_EVENT_PEN_AXIS => {
            const v = ev.paxis.value;
            pointer.pen.on = true;
            pointer.pen.id = penId(ev.paxis.which);
            switch (ev.paxis.axis) {
                c.SDL_PEN_AXIS_PRESSURE => pointer.pen.pressure = v,
                c.SDL_PEN_AXIS_TANGENTIAL_PRESSURE => pointer.pen.tangential = v,
                c.SDL_PEN_AXIS_XTILT => pointer.pen.tilt_x = v,
                c.SDL_PEN_AXIS_YTILT => pointer.pen.tilt_y = v,
                // SDL: -180 to 179.9, clockwise, 0 up; the wire's twist: 0 to 359.
                c.SDL_PEN_AXIS_ROTATION => pointer.pen.twist = if (v < 0) v + 360 else v,
                else => {},
            }
        },
        else => {},
    }
    return true;
}

/// The pointer id of a pen: past the touches' (3 to 12), one per SDL pen.
fn penId(which: c.SDL_PenID) u64 {
    return 16 + @as(u64, which);
}

fn clipboardGet() ?[]u8 {
    if (!c.SDL_HasClipboardText()) return null;
    const p = c.SDL_GetClipboardText() orelse return null;
    defer c.SDL_free(p);
    const s = std.mem.span(@as([*:0]const u8, @ptrCast(p)));
    if (s.len == 0) return null;
    return gpa.dupe(u8, s) catch null;
}

fn clipboardSet(text: [:0]const u8) void {
    _ = c.SDL_SetClipboardText(text.ptr);
}

/// One open dialog: its answer's waiter and the filter strings SDL reads until it calls back.
const Pending = struct {
    queue: *completion.Queue,
    waiter: completion.Waiter,
    /// `what` 3: every picked path, one a line.
    many: bool = false,
    strings: std.ArrayList([:0]u8) = .empty,
    filters: std.ArrayList(c.SDL_DialogFileFilter) = .empty,

    fn free(p: *Pending) void {
        for (p.strings.items) |s| gpa.free(s);
        p.strings.deinit(gpa);
        p.filters.deinit(gpa);
        gpa.destroy(p);
    }

    fn dupe(p: *Pending, s: []const u8) ![*:0]const u8 {
        const z = try gpa.dupeSentinel(u8, s, 0);
        try p.strings.append(gpa, z);
        return z.ptr;
    }
};

/// `spec`: `title\0default\0label\0ext,ext\0...` (kind 35). `what`: 0 open, 1 save, 2 dir,
/// 3 open several (a file button).
fn choose(queue: *completion.Queue, waiter: completion.Waiter, what: u64, spec: []const u8) bool {
    const p = gpa.create(Pending) catch return false;
    p.* = .{ .queue = queue, .waiter = waiter, .many = what == 3 };
    build(p, what, spec) catch {
        p.free();
        return false;
    };
    return true;
}

fn build(p: *Pending, what: u64, spec: []const u8) !void {
    var it = std.mem.splitScalar(u8, spec, 0);
    const title = it.next() orelse "";
    const default = it.next() orelse "";
    while (it.next()) |label| {
        const exts = it.next() orelse "";
        // SDL's pattern: `txt;md` (`*` for any).
        var pat: std.ArrayList(u8) = .empty;
        defer pat.deinit(gpa);
        var ei = std.mem.splitScalar(u8, exts, ',');
        while (ei.next()) |e| {
            const t = std.mem.trim(u8, e, " .");
            if (t.len == 0) continue;
            if (pat.items.len > 0) try pat.append(gpa, ';');
            try pat.appendSlice(gpa, t);
        }
        if (pat.items.len == 0) try pat.append(gpa, '*');
        try p.filters.append(gpa, .{ .name = try p.dupe(label), .pattern = try p.dupe(pat.items) });
    }
    const def: ?[*:0]const u8 = if (default.len > 0) try p.dupe(default) else null;
    const props = c.SDL_CreateProperties();
    if (props == 0) return error.NoProperties;
    defer c.SDL_DestroyProperties(props);
    if (title.len > 0) _ = c.SDL_SetStringProperty(props, c.SDL_PROP_FILE_DIALOG_TITLE_STRING, try p.dupe(title));
    if (def) |d| _ = c.SDL_SetStringProperty(props, c.SDL_PROP_FILE_DIALOG_LOCATION_STRING, d);
    if (window) |w| _ = c.SDL_SetPointerProperty(props, c.SDL_PROP_FILE_DIALOG_WINDOW_POINTER, w);
    if (what == 3) _ = c.SDL_SetBooleanProperty(props, c.SDL_PROP_FILE_DIALOG_MANY_BOOLEAN, true);
    if (p.filters.items.len > 0) {
        _ = c.SDL_SetPointerProperty(props, c.SDL_PROP_FILE_DIALOG_FILTERS_POINTER, p.filters.items.ptr);
        _ = c.SDL_SetNumberProperty(props, c.SDL_PROP_FILE_DIALOG_NFILTERS_NUMBER, @intCast(p.filters.items.len));
    }
    const kind: c.SDL_FileDialogType = switch (what) {
        1 => c.SDL_FILEDIALOG_SAVEFILE,
        2 => c.SDL_FILEDIALOG_OPENFOLDER,
        else => c.SDL_FILEDIALOG_OPENFILE,
    };
    c.SDL_ShowFileDialogWithProperties(kind, &answered, p, props);
}

fn answered(userdata: ?*anyopaque, filelist: [*c]const [*c]const u8, filter: c_int) callconv(.c) void {
    _ = filter;
    const p: *Pending = @ptrCast(@alignCast(userdata.?));
    defer p.free();
    if (filelist == null) {
        const e = c.SDL_GetError();
        const msg = if (e != null) std.mem.span(@as([*:0]const u8, @ptrCast(e))) else "file chooser failed";
        p.queue.postOrStatus(p.waiter, 6, 0, msg, "");
        return;
    }
    if (filelist[0] == null) {
        p.queue.postOrStatus(p.waiter, 7, 0, "", "");
        return;
    }
    if (!p.many) return p.queue.postOrStatus(p.waiter, 200, 0, std.mem.span(@as([*:0]const u8, @ptrCast(filelist[0]))), "");
    var paths: std.ArrayList(u8) = .empty;
    defer paths.deinit(gpa);
    var i: usize = 0;
    while (filelist[i] != null) : (i += 1) {
        if (i > 0) paths.append(gpa, '\n') catch return p.queue.postOrStatus(p.waiter, 6, 0, "OutOfMemory", "");
        paths.appendSlice(gpa, std.mem.span(@as([*:0]const u8, @ptrCast(filelist[i])))) catch return p.queue.postOrStatus(p.waiter, 6, 0, "OutOfMemory", "");
    }
    p.queue.postOrStatus(p.waiter, 200, 0, paths.items, "");
}
