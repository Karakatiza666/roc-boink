//! The real window loop (docs/gpu/DESIGN.md 6.3, phase 14): `<app> [args...]` built by
//! `zig build dvui-run -Ddvui` (the host on DVUI's SDL3 backend, `main_dvui.zig`).
//!
//! The app is mounted (`init!` with the arguments joined by newlines), the SDL window
//! opens at the first `window` node's `size` with its `title`, and the tasks run on the
//! real host (`tasks.zig` real mode: wall clock, HTTP, stdio, timers, the completion
//! queue). One loop turn:
//!
//!   1. wait   `waitEventTimeout`: 0 while a task is runnable or DVUI asked for a frame,
//!             else until the next timer or DVUI's own deadline (caret blink, animation),
//!             else until an event: an SDL event, or a completion (its waker is
//!             `dvui.refresh(win)`, which pushes an SDL event from the IO thread)
//!   2, 3.     completions and due timers, then the runnable fibers (`tasks.realTurn(0)`,
//!             8 ms budget each), repeated while tasks stay runnable, at most 16 ms
//!   4.  frame `win.begin`, the SDL events, the walk (pure: no Roc)
//!   5.  dispatch the walk's records (handlers on the main stack); a handler's write
//!             wakes `when!` and mounts task nodes (`tasks.afterHandlers`); a dispatch or
//!             a dirty tree asks DVUI for one more frame
//!   6.        `win.end` (render, present)
//!
//! Nothing runs while idle: no frame, no turn, no timer (`idle` in an input file
//! measures it). The loop ends when the window closes (code 0) or on `io.exit!(code)`
//! (R17: every task canceled, at most 2 s for their defers, stdio flushed, IO threads
//! stopped; then the window goes).
//!
//! Video (Linux): Wayland when `WAYLAND_DISPLAY` is set, else X11; `BOINK_VIDEO=x11|wayland`
//! picks one and a user's `SDL_VIDEO_DRIVER` is kept. Decorations (`decor.zig`): the X11
//! window manager's; on Wayland the compositor's where it offers xdg-decoration, else the
//! host's own title bar in DVUI (GNOME); libdecor only when asked for (`BOINK_DECOR`,
//! `LIBDECOR_PLUGIN_DIR`, `BOINK_LIBDECOR_DIR`).
//!
//! Environment: `BOINK_CHECK=1` the render law after every turn, check lines are
//! failures, and the exit check line on standard error (0 live Roc allocations, 0
//! tasks, 0 tree nodes, 0 misused completions; else exit code 70). `BOINK_LOG_DISPATCH=1`
//! prints every record run (`event tag#id data`) on standard error. `BOINK_TRACE=1` the
//! task trace.
//!
//! **Scripted input** (`<app> --input FILE [args...]`, `zig build dvui-test-window`):
//! the loop itself runs FILE's lines, one at a time, between real frames; events go in
//! through DVUI's event API (`addEventMouseMotion`/`MouseButton`/`Key`/`Text`, the same
//! path the SDL backend's events take), at the center of the node's DVUI tag rect
//! (`n<handle>`, from the last frame). An event step waits until the loop is quiet (the
//! frame asked for no other frame, no task runnable; with a frame subscription, two frames
//! with no work but its ticks, no task runnable) and must make its node's widget
//! dispatch the event. Implies `BOINK_CHECK=1`, unless `BOINK_CHECK=0` is set: the law renders
//! the whole view in each turn, so a script that measures time runs without it. Lines (the script language of
//! `script.zig` where they overlap; `# ` comments, "quoted" tokens, `@n` picks):
//!
//!     click SEL [@n]  toggle SEL [@n]  type SEL "text" [@n]  submit SEL [@n]
//!     key NAME (ctrl+/shift+/alt+ and a `dvui.enums.Key`)  write "text"
//!     focus SEL [@n]               click the node unless it has the focus; then it must have it
//!     expect text|attr|checked|count|texts|law|running|conns|abandoned ...
//!     expect dispatched ["event tag#id data" ...]   the records of the last event step
//!     expect title "text"          the SDL window's title
//!     until MS expect ...          the loop runs (really waiting) until it holds
//!     wait MS                      the loop runs MS ms
//!     idle MS [MAX_CPU_MS]         MS ms with nothing to do: the process's CPU time over
//!                                  them (`/proc/self/stat` utime+stime, and getrusage) must
//!                                  stay under MAX_CPU_MS (default MS/50: 2 %)
//!     screenshot "PATH" [SEL]      the next frame as a PNG (SDL render readback); of window
//!                                  node SEL's OS window (a child window) when given
//!     close                        a window close request, as the window manager sends it
//!     close SEL [@n]               (batch 2B) a close request of that window node's OS window
//!                                  (main or child); its `on_close` must dispatch `close`
//!                                  (batch 3B: a window without `on_close` just gets the request)
//!     quit                         an SDL quit (as SIGTERM gives): ends the run even with `on_close`
//!     scheme light|dark            the system color scheme changes (overrides SDL's)
//!     device ...                   gamepads and touches (devices_script.zig)
//!     window_focus true|false      (widgets 3) the main window's OS focus (overrides SDL's;
//!                                  a scripted run starts focused)
//!     motion reduce|full           (widgets 3) reduced motion (overrides BOINK_REDUCED_MOTION)
//!     range SEL LO HI [@n]         (widgets 3) a range slider's knobs dragged to LO, then HI
//!     expect windows N             open OS windows (the main one and the child windows)
//!     decor minimize|maximize|close [SEL]   a click on the app-drawn title bar's button of
//!                                  window node SEL's OS window (`decor.zig`; default main)
//!     expect decor system|server|app|libdecor|none    who draws the decorations
//!     expect maximized true|false [SEL]               the OS window's maximized state
//!     expect hit X Y RESULT [SEL]  SDL's hit test at a window point (logical px, negative
//!                                  from the far edge): normal, draggable, resize_top, ...
//!
//! Batch 3B (as `script.zig`; points are window pixels from the tag rect's corner, negative
//! from the far edge):
//!
//!     hover SEL [@n]               the pointer moved over the node
//!     drag SEL X0 Y0 X1 Y1 [@n]    a left press at the first point, four moves, the release at
//!                                  the second (one per frame)
//!     slide SEL NUMBER [@n]        a drag of the slider's knob to the value; `change` must run
//!     pick SEL KEY [@n]            a select: open it, click the option; tabs and radio groups:
//!                                  a click on the tab or option; `change` must run
//!     drop SEL "path\npath" [@n]   real SDL drop events (begin, a file each, complete) at the
//!                                  node's center (`on_files`, else `on_files_dropped`)
//!     checks "line\nline"          tree check lines the run expects (a negative test): each
//!                                  must come before the next `expect` line; others still fail
//!     args "..."                   (first line) the init flags; `--boink-test` passes them to init!
//!     window hide|show|turns       (the GPU host) the main window goes or comes back, as a
//!                                  compositor does it; `turns` prints the frame loop's counts
//!                                  and the records handed to P
//!     window click SEL [@n]        (the GPU host) a click as SDL events (motion, down, up) to the
//!                                  SDL window of the node, so the backend routes them
//!
//! As in the headless driver (`checks.zig`, `--boink-test`): `text "..."` in place of SEL, the
//! exactly-one rule for interaction selectors (else `@n`), the nearest-match hint on a miss,
//! and `expect model|requests|counters`.
const std = @import("std");
const builtin = @import("builtin");
const os = @import("os.zig");
const sys = os.sys;
const dvui = @import("dvui");
const navhost = @import("nav.zig");
const roc = @import("roc.zig");
const tasks = @import("tasks.zig");
const walk_mod = @import("walk.zig");
const tree_mod = @import("tree.zig");
const engine_mod = @import("engine/engine.zig");
const completion = @import("hostio").completion;
const hosted = @import("hosted.zig");
const devmod = @import("dev.zig");
/// Text selectors, the exactly-one rule, `expect model|requests|counters` (`--boink-test`).
const checks = @import("checks.zig");
/// Child OS windows, the color scheme, the scale (batch 2B).
const windows = @import("windows.zig");
/// Slider points, file drops (batch 3B).
const widgets = @import("widgets.zig");
const picture = @import("picture.zig");
/// The clipboard and the file choosers for tasks (batch 3C).
const oshooks = @import("oshooks_sdl.zig");
/// Window focus, appearance and quit subscriptions (widgets 3).
const widgets3 = @import("widgets3.zig");
/// The OS reduced-motion setting.
const motion_os = @import("motion.zig");
/// Window decorations: the video choice, the app-drawn title bar (Wayland decorations).
const decor = @import("decor.zig");
/// Gamepads, key labels and event times (core `Controls`).
const devices_sdl = @import("devices_sdl.zig");
const devices_script = @import("devices_script.zig");

const Sdl = dvui.backend;
const c = Sdl.c;
/// The GPU host (`window-gpu`, gpu_backend.zig): DVUI draws through wgpu-native on the present thread.
const gpu_host = @hasDecl(Sdl, "gpu_host");
const Tree = tree_mod.Tree;
const E = engine_mod.Engine(Tree);
const NONE = tree_mod.NONE;
const gpa = std.heap.c_allocator;
const ms = std.time.ns_per_ms;

/// Fibers run at most this long between two frames when they stay runnable.
const PUMP_NS = 16 * ms;
/// An input step that does not settle within this fails.
const SETTLE_NS = 5 * std.time.ns_per_s;
const MAX_LINES = 10_000;

fn envOn(name: [*:0]const u8) bool {
    const v = std.c.getenv(name) orelse return false;
    const s = std.mem.span(v);
    return s.len > 0 and !std.mem.eql(u8, s, "0");
}

fn envStr(name: [*:0]const u8) ?[]const u8 {
    const v = std.c.getenv(name) orelse return null;
    const s = std.mem.span(v);
    return if (s.len == 0) null else s;
}

fn fatal(msg: []const u8) noreturn {
    roc.guard.fatal(msg);
}

fn oom() noreturn {
    fatal("out of memory");
}

fn writeOut(bytes: []const u8) void {
    var rest = bytes;
    while (rest.len > 0) {
        const n = sys.write(1, rest.ptr, rest.len);
        if (@as(isize, @bitCast(n)) <= 0) return;
        rest = rest[n..];
    }
}

fn say(comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    writeOut(std.fmt.bufPrint(&buf, fmt, args) catch return);
}

fn cstr(p: [*c]const u8) []const u8 {
    if (p == null) return "?";
    return std.mem.span(@as([*:0]const u8, @ptrCast(p)));
}

// ---------------------------------------------------------------- video

/// Pick the video driver and the window decorations before SDL starts (`decor.zig`).
/// Returns what was chosen, for the log line.
fn chooseVideo() []const u8 {
    return decor.chooseVideo();
}

// ---------------------------------------------------------------- CPU time

/// utime + stime of this process in clock ticks (`/proc/self/stat`, fields 14 and 15).
fn procTicks() u64 {
    const rc = sys.open("/proc/self/stat", .{ .ACCMODE = .RDONLY }, 0);
    if (@as(isize, @bitCast(rc)) < 0) return 0;
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    var buf: [1024]u8 = undefined;
    const n = sys.read(fd, &buf, buf.len);
    if (@as(isize, @bitCast(n)) <= 0) return 0;
    const s = buf[0..n];
    const close_paren = std.mem.lastIndexOfScalar(u8, s, ')') orelse return 0;
    // After ") ": field 3 (state) is the first.
    var it = std.mem.tokenizeScalar(u8, s[close_paren + 1 ..], ' ');
    var field: usize = 3;
    var total: u64 = 0;
    while (it.next()) |w| : (field += 1) {
        if (field == 14 or field == 15) total += std.fmt.parseInt(u64, w, 10) catch 0;
        if (field == 15) break;
    }
    return total;
}

/// User + system CPU time of this process, in µs (getrusage).
fn cpuMicros() u64 {
    var ru: sys.rusage = undefined;
    _ = sys.getrusage(sys.rusage.SELF, &ru);
    const u: u64 = @intCast(ru.utime.sec * 1_000_000 + ru.utime.usec);
    const s: u64 = @intCast(ru.stime.sec * 1_000_000 + ru.stime.usec);
    return u + s;
}

// ---------------------------------------------------------------- the loop

const State = struct {
    tree: Tree,
    walker: walk_mod.Walker = undefined,
    back: Sdl = undefined,
    win: dvui.Window = undefined,
    threaded: std.Io.Threaded = undefined,
    open: bool = true,
    /// The last frame asked for another one at once (`Window.end` gave 0; `waitTime`
    /// spaces it by `max_fps`).
    wants_frame: bool = true,
    /// A frame subscription is mounted or ran in the last frame: `calm` and `busy` decide
    /// when an input step settled, as each frame asks for the next one.
    ticking: bool = false,
    /// Frames in a row with no input action, record or write other than the frame ticks'.
    calm: u32 = 0,
    /// In the last frame a task was runnable or a completion waited, before the frame ticks.
    busy: bool = false,
    /// The last wait ended by an event (`beginWait`).
    interrupted: bool = false,
    check: bool = false,
    log_dispatch: bool = false,
    /// `BOINK_TRACE_LOOP=1`: each wait and what ended it, on standard error.
    trace_loop: bool = false,
    /// Check lines, a broken law, an engine report: the run fails (exit 70 with BOINK_CHECK).
    failures: usize = 0,
    frames: u64 = 0,
    /// Loop iterations (each one a wakeup from the wait).
    wakeups: u64 = 0,
    /// Wakeups by an event (SDL input, window, a completion's waker); the rest timed out.
    woke_by_event: u64 = 0,
    title: std.ArrayList(u8) = .empty,
    /// `screenshot`: the PNG path of the next frame.
    shot: ?[]u8 = null,
    input: ?*Input = null,
    /// An SDL quit (SIGTERM, SIGINT) came: the window closes even with `on_close`.
    quit: bool = false,
    /// `scheme light|dark` of the input driver: overrides the system's.
    scheme: ?bool = null,
    /// Widgets 3, the input driver's `window_focus` and `motion`: override the OS's.
    focus_override: ?bool = null,
    motion: ?bool = null,
    /// The OS setting as last read, and whether an OS window had the focus then.
    os_reduced: bool = false,
    had_focus: bool = true,
    /// The user answered Discard to a leave guard's question: the close goes through.
    discarded: bool = false,
    /// `on_quit` already ran.
    quit_sent: bool = false,
    /// Main-window close requests given to `on_close`.
    main_closes: u64 = 0,
};

var st: State = undefined;

/// The completion queue's waker: from any thread, push an SDL event so the window's
/// wait returns (`dvui.refresh` with the window: thread-safe, DESIGN.md 6.2).
fn wakeWindow(ctx: ?*anyopaque) void {
    const w: *dvui.Window = @ptrCast(@alignCast(ctx.?));
    dvui.refresh(w, @src(), null);
}

/// The first `window` node: its size and title.
fn firstWindow(t: *Tree) ?*tree_mod.Node {
    var ch = t.node(0).first;
    while (ch != NONE) : (ch = t.node(ch).next) if (t.node(ch).kind == .window) return t.node(ch);
    return null;
}

fn checkLine(comptime fmt: []const u8, args: anytype) void {
    std.debug.print("[host] " ++ fmt ++ "\n", args);
    st.failures += 1;
    if (st.input) |in| in.fail("{s}", .{"a check failed (see standard error)"});
}

/// The checks of a debug run after a turn or a dispatch: task failures (the law after
/// each turn), the engine's convention report, the tree's prop checks.
fn takeChecks() void {
    if (tasks.takeFailure()) |m| checkLine("{s}", .{m});
    if (!st.check) return;
    var rep: std.ArrayList(u8) = .empty;
    defer rep.deinit(gpa);
    E.takeReport(&rep);
    if (rep.items.len > 0) checkLine("engine check: {s}", .{rep.items});
    if (st.tree.checks.items.len > 0) {
        if (!expectedChecks(st.tree.checks.items)) checkLine("tree check: {s}", .{st.tree.checks.items});
        st.tree.checks.clearRetainingCapacity();
    }
}

/// Batch 3B, `checks "..."` of the input: true when every line of `got` is an armed
/// expected check line (each is then taken off the list and reported as expected).
fn expectedChecks(got: []const u8) bool {
    const in = st.input orelse return false;
    if (in.want_checks.items.len == 0) return false;
    var it = std.mem.splitScalar(u8, std.mem.trimEnd(u8, got, "\n"), '\n');
    while (it.next()) |l| {
        if (!in.hasCheck(l)) return false;
    }
    it = std.mem.splitScalar(u8, std.mem.trimEnd(u8, got, "\n"), '\n');
    while (it.next()) |l| {
        in.takeCheck(l);
        std.debug.print("[host] expected tree check: {s}\n", .{l});
    }
    return true;
}

// ---------------------------------------------------------------- file drops (batch 3B)

/// Files dropped on a window. DVUI's SDL backend ignores `SDL_EVENT_DROP_FILE`, so an
/// event watch (called by SDL as it queues each event: the X11 and Wayland drops come
/// in the main thread's event poll, the input driver's from its own `SDL_PushEvent`)
/// collects one drop's paths from `DROP_BEGIN` to `DROP_COMPLETE`; `takeDrops` hands
/// them to the walker after the frame's events (widgets.zig `dropFiles`: the innermost
/// node with `on_files` under the point, else the window's `on_files_dropped`).
const Drop = struct { window: c.SDL_WindowID = 0, x: f32 = 0, y: f32 = 0, paths: std.ArrayList(u8) = .empty };
var drop_cur: ?Drop = null;
var drops_ready: std.ArrayList(Drop) = .empty;

/// The event filter of a scripted run (`--input`): drops the desktop's key and text events.
fn scriptedKeyFilter(_: ?*anyopaque, ev: [*c]c.SDL_Event) callconv(.c) bool {
    const e: *c.SDL_Event = @ptrCast(ev);
    return switch (e.type) {
        c.SDL_EVENT_KEY_DOWN, c.SDL_EVENT_KEY_UP, c.SDL_EVENT_TEXT_INPUT, c.SDL_EVENT_TEXT_EDITING, c.SDL_EVENT_TEXT_EDITING_CANDIDATES => false,
        else => true,
    };
}

fn dropWatch(_: ?*anyopaque, ev: [*c]c.SDL_Event) callconv(.c) bool {
    const e: *c.SDL_Event = @ptrCast(ev);
    switch (e.type) {
        c.SDL_EVENT_DROP_BEGIN => {
            if (drop_cur) |*d| d.paths.deinit(gpa);
            drop_cur = .{ .window = e.drop.windowID };
        },
        c.SDL_EVENT_DROP_FILE => {
            if (drop_cur == null) drop_cur = .{ .window = e.drop.windowID };
            const d = &drop_cur.?;
            if (e.drop.data != null) {
                d.paths.appendSlice(gpa, std.mem.span(@as([*:0]const u8, @ptrCast(e.drop.data)))) catch oom();
                d.paths.append(gpa, '\n') catch oom();
            }
            d.x = e.drop.x;
            d.y = e.drop.y;
        },
        c.SDL_EVENT_DROP_COMPLETE => if (drop_cur) |d0| {
            var d = d0;
            if (e.drop.x != 0 or e.drop.y != 0) {
                d.x = e.drop.x;
                d.y = e.drop.y;
            }
            drop_cur = null;
            if (d.paths.items.len > 0) drops_ready.append(gpa, d) catch oom() else d.paths.deinit(gpa);
        },
        else => {},
    }
    return true;
}

/// After the frame's SDL events, before the walk: the completed drops to their nodes.
fn takeDrops() void {
    for (drops_ready.items) |*d| {
        defer d.paths.deinit(gpa);
        const paths = std.mem.trimEnd(u8, d.paths.items, "\n");
        var dw: *dvui.Window = &st.win;
        var node: u32 = NONE;
        var sdlw: *c.SDL_Window = st.back.window;
        if (d.window != c.SDL_GetWindowID(st.back.window)) {
            var it = st.walker.win.children.iterator();
            while (it.next()) |e| if (e.value_ptr.*.dvui_win) |cw| {
                const be: *Sdl = cw.backend.impl;
                if (c.SDL_GetWindowID(be.window) == d.window) {
                    dw = cw;
                    node = e.key_ptr.*;
                    sdlw = be.window;
                    break;
                }
            };
        }
        // SDL gives window coordinates; the tag rects are physical pixels.
        var ww: c_int = 0;
        var wh: c_int = 0;
        var pw: c_int = 0;
        var ph: c_int = 0;
        _ = c.SDL_GetWindowSize(sdlw, &ww, &wh);
        _ = c.SDL_GetWindowSizeInPixels(sdlw, &pw, &ph);
        const s: f32 = if (ww > 0) @as(f32, @floatFromInt(pw)) / @as(f32, @floatFromInt(ww)) else 1;
        if (!widgets.dropFiles(&st.walker, dw, node, .{ .x = d.x * s, .y = d.y * s }, paths)) {
            if (st.check) std.debug.print("[host] dropped files: no on_files node and no on_files_dropped took them\n", .{});
        }
        dvui.refresh(null, @src(), null);
    }
    drops_ready.clearRetainingCapacity();
}

/// 6.3 steps 2 and 3: completions, timers and fibers, while tasks stay runnable (at
/// most `PUMP_NS`), outside the frame.
fn pump() void {
    const t0 = roc.sched.now();
    while (true) {
        const before = tasks.waitBound();
        tasks.realTurn(0);
        if (st.trace_loop) std.debug.print("[loop]   turn @{d}: bound {?d} -> {?d}\n", .{ (roc.sched.now() / ms) % 100000, before, tasks.waitBound() });
        const b = tasks.waitBound() orelse break;
        if (b != 0 or roc.sched.now() - t0 >= PUMP_NS) break;
    }
    takeChecks();
}

fn law() bool {
    // After a dev swap the static render is the build's (dev.zig).
    if (devmod.swapped or E.Core.framePending()) return true;
    var dump: std.ArrayList(u8) = .empty;
    defer dump.deinit(gpa);
    st.tree.dump(&dump);
    const want = E.render();
    defer gpa.free(want);
    return std.mem.eql(u8, dump.items, want);
}

/// After a frame's records ran: tasks start and wake, the law check.
fn afterRecords() void {
    tasks.afterHandlers();
    if (st.check and !law()) checkLine("render law broken after a handler", .{});
    takeChecks();
}

/// An input step settled: no other frame, write or runnable task. With a frame
/// subscription the window never goes quiet, so two frames with no other work (the
/// second for DVUI's layout) and no runnable task are enough.
fn settled(framed: bool) bool {
    if (st.ticking) return framed and st.calm >= 2 and !st.busy;
    return !st.wants_frame and !st.tree.dirty and tasks.waitBound() != @as(?u64, 0);
}

/// Steps 4 to 6: one DVUI frame. Returns DVUI's wait (µs, maxInt: none).
fn frame() u32 {
    const nstime = st.win.beginWait(st.interrupted);
    st.win.begin(nstime) catch fatal("DVUI begin failed");
    st.back.addAllEvents(&st.win) catch fatal("DVUI events failed");
    takeDrops();
    // ST1b: the files a file button's chooser picked, as its node's `picked` event.
    while (tasks.takePicked()) |pk| {
        defer gpa.free(pk.text);
        const nd = st.tree.node(pk.node);
        if (nd.live and nd.gen == pk.gen) st.walker.inject(pk.node, "picked", pk.text);
    }
    var acted = false;
    if (st.input) |in| {
        const at = in.at;
        in.inject();
        acted = in.at != at;
    }
    // The system color scheme, every frame (SDL caches it; a change is an SDL event,
    // so it wakes the loop): `theme_auto` and the base theme follow it live.
    st.walker.dark = st.scheme orelse windows.schemeFromEnv() orelse if (st.back.preferredColorScheme()) |p| p == .dark else null;
    syncWindowState();
    devices_sdl.applyFocus();
    // DVUI's window draws no background of its own (the SDL backend clears to
    // transparent black): the theme's window fill under everything (a window's
    // `surface` token, or DVUI's base theme).
    dvui.windowRectPixels().fill(.{}, .{ .color = .{ .color = dvui.themeGet().color(.window, .fill) }, .fade = 0 });
    st.walker.walk();
    const ran = st.walker.dispatchQueued(E);
    if (ran > 0) afterRecords();
    // What an input step waits for, read before the frame ticks write and wake.
    const work = acted or ran > 0 or st.tree.dirty;
    st.calm = if (work) 0 else st.calm +| 1;
    st.busy = tasks.waitBound() == @as(?u64, 0);
    widgets.frameSubs(&st.walker, @as(f64, @floatFromInt(tasks.clockNs())) / 1e6);
    const ticks = st.walker.dispatchQueued(E);
    if (ticks > 0) afterRecords();
    st.ticking = ticks > 0 or st.tree.frameWanted();
    if (st.input) |in| in.collect();
    if (st.log_dispatch and st.walker.log.items.len > 0) std.debug.print("{s}", .{st.walker.log.items});
    st.walker.clearLog();
    // A mounted frame subscription asks for the next frame; with none the window waits.
    if (ran > 0 or ticks > 0 or st.tree.dirty or st.tree.frameWanted()) dvui.refresh(null, @src(), null);
    for (dvui.events()) |*e| if (e.evt == .app and e.evt.app.action == .quit) {
        st.quit = true;
    };
    // A leave guard's question was answered (`windows.leaveQuestion`): Discard ends the app.
    if (navhost.takeAnswer()) |discard| {
        if (discard) {
            st.discarded = true;
            st.open = false;
        }
        dvui.refresh(&st.win, @src(), null);
    }
    // On macOS a quit is the user's Cmd+Q, not a signal: a leave guard asks, as for a close.
    if (builtin.os.tag == .macos and st.quit and !st.discarded and navhost.guarded()) {
        st.quit = false;
        navhost.ask();
        dvui.refresh(&st.win, @src(), null);
    }
    // Widgets 3: an SDL quit (SIGTERM, SIGINT, the session): `on_quit` runs, then the exit.
    if (st.quit) quitSubs("system");
    // The main window's title, only when it changed (6.13).
    if (firstWindow(&st.tree)) |w| {
        const t = st.tree.title() orelse w.style.title orelse "";
        if (!std.mem.eql(u8, t, st.title.items)) {
            st.title.clearRetainingCapacity();
            st.title.appendSlice(gpa, t) catch oom();
            st.back.title(&st.win, t);
            st.win.wd.options.label = .{ .text = st.title.items };
        }
    }
    if (st.shot) |path| {
        if (st.walker.win.shot_node == NONE) {
            st.win.endRendering(.{});
            screenshot(&st.back, path);
        } else {
            // Taken in the child's walk, unless it has no OS window.
            if (!st.walker.win.shot_done) std.debug.print("[host] screenshot: node {d} has no OS window\n", .{st.walker.win.shot_node});
            st.walker.win.shot_node = NONE;
            st.walker.win.shot_done = false;
        }
        gpa.free(path);
        st.shot = null;
    }
    const end_micros = st.win.end(.{}) catch fatal("DVUI end failed");
    st.frames += 1;
    st.wants_frame = end_micros != null and end_micros.? == 0;
    // A user close of the main window with `on_close`: the model decides (6.13); the
    // app ends when no window is mounted any more. An SDL quit (a signal) still exits.
    if (!st.open and !st.quit) {
        const m = windows.mainWindow(&st.tree);
        if (m != NONE and st.tree.handlerOf(m, "close") != null) {
            st.open = true;
            st.main_closes += 1;
            st.walker.inject(m, "close", "");
            dvui.refresh(&st.win, @src(), null);
            st.wants_frame = true;
        } else if (!st.discarded and navhost.guarded()) {
            // A leave guard is mounted: the window stays and asks.
            st.open = true;
            navhost.ask();
            dvui.refresh(&st.win, @src(), null);
            st.wants_frame = true;
        } else quitSubs("window");
    }
    return st.win.waitTime(end_micros);
}

/// The window facts of the frame loop, read from the main window: an occluded, minimized or
/// hidden window stops it (an SDL event wakes the loop when that changes). Its vsync source is
/// a 60 Hz timer.
fn syncGameWindow() void {
    const w = st.back.window;
    const hidden = c.SDL_WINDOW_OCCLUDED | c.SDL_WINDOW_MINIMIZED | c.SDL_WINDOW_HIDDEN;
    var ww: c_int = 0;
    var wh: c_int = 0;
    var pw: c_int = 0;
    var ph: c_int = 0;
    _ = c.SDL_GetWindowSize(w, &ww, &wh);
    _ = c.SDL_GetWindowSizeInPixels(w, &pw, &ph);
    const scale: f32 = if (ww > 0) @as(f32, @floatFromInt(pw)) / @as(f32, @floatFromInt(ww)) else 1;
    tasks.gameWindow(c.SDL_GetWindowFlags(w) & hidden == 0, scale, std.time.ns_per_s / 60);
}

/// Widgets 3: the OS input focus of every OS window (`on_window_focus`; SDL's window
/// flags, read each frame: a focus change is an SDL event, so it wakes the loop) and
/// reduced motion (the OS setting, `BOINK_REDUCED_MOTION`, or the input driver's `motion`).
fn syncWindowState() void {
    st.walker.w3.reduced_motion = motion_os.choose(st.motion, envStr("BOINK_REDUCED_MOTION"), st.os_reduced);
    const main_focus = (c.SDL_GetWindowFlags(st.back.window) & c.SDL_WINDOW_INPUT_FOCUS) != 0;
    widgets3.setFocus(&st.walker, windows.mainWindow(&st.tree), st.focus_override orelse main_focus);
    var it = st.walker.win.children.iterator();
    while (it.next()) |e| {
        // Only a child walked in the last frame still has its OS window (DVUI closes
        // one at the end of the first frame that does not walk it).
        if (e.value_ptr.*.seen != st.walker.win.frame) continue;
        const cw = e.value_ptr.*.dvui_win orelse continue;
        const be: *Sdl = cw.backend.impl;
        widgets3.setFocus(&st.walker, e.key_ptr.*, (c.SDL_GetWindowFlags(be.window) & c.SDL_WINDOW_INPUT_FOCUS) != 0);
    }
    // The app came to the front: the OS setting may have changed meanwhile. A scripted run
    // does not read it (its log must not depend on the desktop).
    const focus = c.SDL_GetKeyboardFocus() != null;
    if (focus and !st.had_focus and st.input == null) readOsMotion();
    st.had_focus = focus;
}

fn readOsMotion() void {
    if (motion_os.fromEnv(envStr("BOINK_REDUCED_MOTION")) != null) return;
    const now = motion_os.fromSystem();
    if (now == st.os_reduced) return;
    st.os_reduced = now;
    dvui.refresh(&st.win, @src(), null);
}

/// Widgets 3: the app is about to end (`reason`: `system`, `window`): every `on_quit`
/// runs once. Its write is applied; a task that it starts takes its first step in `tasks.shutdown`.
fn quitSubs(reason: []const u8) void {
    if (st.quit_sent) return;
    st.quit_sent = true;
    if (widgets3.quitSubs(&st.walker, reason) == 0) return;
    if (st.walker.dispatchQueued(E) > 0) {
        tasks.afterHandlers();
        takeChecks();
    }
    if (st.input) |in| in.collect();
    if (st.log_dispatch and st.walker.log.items.len > 0) std.debug.print("{s}", .{st.walker.log.items});
    st.walker.clearLog();
}

fn shootChild(back: *anyopaque, path: []const u8) void {
    screenshot(@ptrCast(@alignCast(back)), path);
}

/// A screenshot that was not taken fails the step of an `--input` script.
fn shotFailed(comptime why: []const u8, args: anytype) void {
    std.debug.print("[host] screenshot: " ++ why ++ "\n", args);
    if (st.input) |in| in.fail("screenshot: " ++ why, args);
}

/// The frame drawn so far (after `endRendering`) as a PNG at `path`.
fn screenshot(back: *Sdl, path: []const u8) void {
    const ps = back.pixelSize();
    const w: u32 = @intFromFloat(ps.w);
    const h: u32 = @intFromFloat(ps.h);
    const pixels = gpa.alloc(u8, @as(usize, w) * h * 4) catch oom();
    defer gpa.free(pixels);
    back.readPixels(.{ .x = 0, .y = 0, .w = ps.w, .h = ps.h }, pixels.ptr) catch {
        shotFailed("render readback failed", .{});
        return;
    };
    var aw = std.Io.Writer.Allocating.initCapacity(gpa, 64 * 1024) catch oom();
    defer aw.deinit();
    dvui.PNGEncoder.write(&aw.writer, pixels, w, h) catch {
        shotFailed("PNG encoding failed", .{});
        return;
    };
    const z = gpa.dupeSentinel(u8, path, 0) catch oom();
    defer gpa.free(z);
    const rc = sys.open(z, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, 0o644);
    if (@as(isize, @bitCast(rc)) < 0) {
        shotFailed("cannot write {s}", .{path});
        return;
    }
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    var rest = aw.written();
    while (rest.len > 0) {
        const n = sys.write(fd, rest.ptr, rest.len);
        if (@as(isize, @bitCast(n)) <= 0) break;
        rest = rest[n..];
    }
    say("screenshot {s}: {d}x{d}\n", .{ path, w, h });
}

/// Dev mode: the main window's place for the state file. Wayland gives no position.
fn windowPlace() devmod.Place {
    var w: c_int = 0;
    var h: c_int = 0;
    var x: c_int = 0;
    var y: c_int = 0;
    _ = c.SDL_GetWindowSize(st.back.window, &w, &h);
    var p: devmod.Place = .{ .w = w, .h = h };
    if (!std.mem.eql(u8, cstr(c.SDL_GetCurrentVideoDriver()), "wayland") and c.SDL_GetWindowPosition(st.back.window, &x, &y)) {
        p.x = x;
        p.y = y;
    }
    return p;
}

/// µs from `now` to `deadline` (ns), rounded up; never "forever".
fn usUntil(deadline: u64, now: u64) u32 {
    return @intCast(@min((deadline -| now + 999) / 1000, std.math.maxInt(u32) - 1));
}

/// `<app> [--input FILE] [args...]`: the app in a window until it closes or exits.
pub fn run(args_in: []const []const u8) u8 {
    var args = args_in;
    var input_path: ?[]const u8 = null;
    if (args.len >= 2 and std.mem.eql(u8, args[0], "--input")) {
        input_path = args[1];
        args = args[2..];
    }
    const video = chooseVideo();
    st = .{ .tree = Tree.init(gpa) catch oom() };
    st.check = if (envStr("BOINK_CHECK") == null) input_path != null else envOn("BOINK_CHECK");
    st.log_dispatch = envOn("BOINK_LOG_DISPATCH");
    // Widgets 3: a scripted run is focused unless its `window_focus` says otherwise (the
    // dispatch log must not depend on where the desktop's focus is).
    if (input_path != null) st.focus_override = true;
    st.trace_loop = envOn("BOINK_TRACE_LOOP");
    var input: Input = undefined;
    if (input_path) |p| {
        input = Input.load(p) orelse return 2;
        st.input = &input;
    }

    // init! and the mount.
    const flags = std.mem.join(gpa, "\n", args) catch oom();
    defer gpa.free(flags);
    // Without --boink-check nobody takes the engine's report: it prints new lines itself.
    E.print_reports = !st.check;
    // DV3: `Router.load!` of an http(s) URL opens the system browser.
    navhost.open_urls = true;
    E.start(&st.tree, flags);

    var size: dvui.Size = .{ .w = 640, .h = 480 };
    var title: [:0]const u8 = "Boink";
    var title_buf: [256]u8 = undefined;
    var latency: u8 = 1; // `Dvui.latency`, GPU host only
    if (firstWindow(&st.tree)) |w| {
        latency = w.style.latency;
        if (w.style.size) |sz| size = .{ .w = sz[0], .h = sz[1] };
        if (w.style.title) |t| title = std.mem.printSentinel(&title_buf, "{s}", .{t}, 0) catch title;
    }
    // The app-drawn title bar and frame come on top of the content's size (`decor.zig`).
    size = decor.grow(size);
    // Dev mode: the size the window had before the rebuild (it has the frame already).
    if (devmod.window_place) |p| size = .{ .w = @floatFromInt(p.w), .h = @floatFromInt(p.h) };

    st.threaded = .init_single_threaded;
    // A close request of the last window is not a quit: the main window's `on_close`
    // decides; SDL_EVENT_QUIT then only comes from a signal.
    _ = c.SDL_SetHint(c.SDL_HINT_QUIT_ON_LAST_WINDOW_CLOSE, "0");
    // The GPU host: wgpu-native, the GPU thread and its device before the window (hostlib/gpu/start.zig).
    if (comptime gpu_host) {
        Sdl.check = st.check;
        if (Sdl.startGpu(title, latency, &tasks.gpuBoot)) |code| return code;
        if (Sdl.maxTextureSide()) |side| picture.max_side = @min(picture.max_side, side);
    }
    st.back = Sdl.initWindow(.{
        .io = st.threaded.io(),
        .size = size,
        // No vsync: a present then never blocks the one thread that also runs the
        // tasks (an occluded XWayland window was throttled to 1 present per second,
        // which held canceled tasks past the watchdog). Frames are on demand anyway.
        .vsync = false,
        .title = title,
        .app = "boink-dvui",
        .org = "boink",
        .persist_window_geometry = false,
    }) catch |err| {
        // The GPU host printed the line of its failed step.
        if (comptime gpu_host) if (err == error.GpuStart) return 1;
        std.debug.print("[host] cannot open a window ({s}): {s}\n", .{ video, @errorName(err) });
        return 1;
    };
    if (devmod.window_place) |p| if (p.x != null and p.y != null) {
        _ = c.SDL_SetWindowPosition(st.back.window, p.x.?, p.y.?);
    };
    st.win = dvui.Window.init(@src(), gpa, st.back.backend(), .{}) catch fatal("DVUI window init failed");
    st.win.open_flag = &st.open;
    // Batch 3B: file drops (DVUI's SDL backend ignores them).
    _ = c.SDL_AddEventWatch(&dropWatch, null);
    devices_sdl.install();
    // A scripted run takes no keyboard input from the desktop: its keys and text come from
    // the script (DVUI's event API, never SDL's queue), and a key typed elsewhere on a live
    // desktop reached the newly focused test window and its dispatch log (2026-11-21:
    // `input text_input#new a` after a submit in dvui-test-window). The pointer stays live
    // (realinput.py drives it).
    if (input_path != null) c.SDL_SetEventFilter(&scriptedKeyFilter, null);
    // `BOINK_LOG_WINDOW=1`: window and pointer events as `[win]` lines (decor.zig).
    decor.installLog();
    // Without vsync, DVUI's own cap keeps animations (hover fades, a held key) from
    // drawing as fast as the CPU can (waitTime spaces back-to-back frames).
    st.win.max_fps = 60;
    // Props are logical pixels; DVUI scales by the window's pixel density.
    // `BOINK_SCALE` multiplies it (a HiDPI run on a 1x display).
    const scale = windows.scaleFromEnv();
    st.win.content_scale = scale;
    // A child window may have more: DVUI's limit is 5 (a fork-bomb guard).
    dvui.OsWindowWidget.max_os_windows = 32;
    st.walker = walk_mod.Walker.init(gpa, &st.tree);
    st.walker.scale = scale;
    st.title.appendSlice(gpa, title) catch oom();
    // The window's accessible name (AccessKit's root node, AT-SPI's frame): its title.
    st.win.wd.options.label = .{ .text = st.title.items };
    if (st.check or input_path != null) std.debug.print("[host] window {d}x{d} \"{s}\", video {s} (SDL {s}), scale {d} (content {d}), scheme {s}\n", .{ size.w, size.h, title, video, cstr(c.SDL_GetCurrentVideoDriver()), scale, st.back.contentScale(), if (st.back.preferredColorScheme()) |p| @tagName(p) else "unknown" });

    // The real host, woken by the window.
    tasks.setWaker(.{ .ctx = &st.win, .wake = &wakeWindow });
    if (st.input == null) readOsMotion();
    oshooks.install(st.back.window);
    defer oshooks.uninstall();
    tasks.setCheckLaw(st.check);
    tasks.enableReal(&st.tree);
    takeChecks();

    // When DVUI wants its next frame (absolute ns; null: only on an event). 0: now.
    var dvui_at: ?u64 = 0;
    var dvui_us: u32 = 0;
    var gpu_lost = false;
    while (st.open and tasks.exitCode() == null) {
        // Nothing can draw the UI without the device.
        if (comptime gpu_host) if (Sdl.gpuLost()) |why| {
            std.debug.print("[host] GPU device lost: {s}\n", .{why});
            gpu_lost = true;
            break;
        };
        // The GPU host: the `frame!` calls that P has shown answer; with no window shown, at once.
        if (comptime gpu_host) {
            if (st.back.windowShown()) tasks.gpuPresented(Sdl.presentedCount(), st.check) else tasks.gpuUnshown();
        }
        // Dev mode (`boink dev`, dev.zig): new markup is a frame now; SIGTERM saves the state
        // and ends the app through the shutdown below.
        // The dev warning of an each that is not lazy: the spec hosts only (`COUNTERS`), so the release host has no scan.
        if (E.Core.COUNTERS and devmod.on()) E.Core.devBigEach();
        if (devmod.on()) switch (devmod.poll(&E.devSwap)) {
            1, 3 => dvui_at = 0,
            4 => {
                if (st.shot) |old| gpa.free(old);
                st.shot = gpa.dupe(u8, devmod.picture_path) catch oom();
                dvui_at = 0;
            },
            2 => {
                devmod.window_place = windowPlace();
                devmod.save(E.Core.MODEL);
                break;
            },
            else => {},
        };
        // The GPU host: a free record slot of the window is the vsync of `main.game`. Read before the
        // pump (its arrival turns) and the turn; P only frees slots, so a free one stays free.
        const slot_free = if (comptime gpu_host) st.back.slotFree() else true;
        if (comptime gpu_host) tasks.gameSlot(slot_free);
        const p0 = roc.sched.now();
        pump();
        if (st.trace_loop) std.debug.print("[loop] pump {d} us\n", .{(roc.sched.now() - p0) / 1000});
        if (tasks.exitCode() != null) break;
        // The frame loop of `main.game`: its vsync turn, when due.
        syncGameWindow();
        if (comptime gpu_host) {
            if (Sdl.takeExposed()) tasks.gameExposed();
            if (Sdl.takeThrottled()) tasks.gameThrottled();
        }
        devices_sdl.poll();
        tasks.gameTick();
        // While the frame loop runs the display paces the frames, not DVUI's cap.
        const looping = gpu_host and tasks.gameLoops();
        if (comptime gpu_host) st.win.max_fps = if (looping) null else 60;
        // Frames only on demand: an event (input, a completion's waker, a refresh), a
        // write that dirtied the tree, DVUI's own deadline, or the input driver. A timer
        // that only wakes a task that writes nothing draws nothing.
        const now = roc.sched.now();
        const want_input = if (st.input) |in| in.needsFrame() else false;
        const due = if (dvui_at) |t| now >= t else false;
        const framed = st.interrupted or st.tree.dirty or due or want_input or (gpu_host and tasks.gpuFrameWanted());
        // The GPU host: a frame only with a free record slot, so the UI never waits for P in a frame.
        if (comptime gpu_host) if (framed and !slot_free) {
            // Short while the frame loop runs: an arrival turn does not wait for the slot.
            st.back.waitSlot(if (looping) 1 else 2);
            continue;
        };
        if (framed) {
            dvui_us = frame();
            if (comptime gpu_host) {
                tasks.gpuHanded(Sdl.handedCount());
                tasks.gameDrawn();
            }
            dvui_at = if (dvui_us == std.math.maxInt(u32)) null else roc.sched.now() + @as(u64, dvui_us) * 1000;
            // The model unmounted every window (an `on_close` that closes): the app ends.
            if (windows.mainWindow(&st.tree) == NONE) break;
        }
        var wait_us: u32 = if (dvui_at) |t| usUntil(t, roc.sched.now()) else std.math.maxInt(u32);
        if (tasks.waitBound()) |ns| wait_us = @min(wait_us, @as(u32, @intCast(@min((ns + 999) / 1000, std.math.maxInt(u32) - 1))));
        // Dev mode polls its files every 50 ms.
        if (devmod.on()) wait_us = @min(wait_us, 50_000);
        if (st.input) |in| wait_us = @min(wait_us, in.afterFrame(settled(framed)));
        if (st.trace_loop) std.debug.print("[loop] frame {d}: wait {d} us (dvui {d}, tasks {?d} ns)\n", .{ st.frames, wait_us, dvui_us, tasks.waitBound() });
        if (comptime gpu_host) {
            // P wakes the loop for a held `frame!` and for the next vsync of the frame loop. The
            // counts and the slot are read after this call, so no wake is lost.
            Sdl.wantPresentWake(tasks.gpuHeld() or tasks.gameLoops());
            if (tasks.gpuPresentable(Sdl.presentedCount())) wait_us = 0;
            tasks.gameSlot(st.back.slotFree());
        }
        if (tasks.gameWait()) |ns| wait_us = @min(wait_us, @as(u32, @intCast(@min((ns + 999) / 1000, std.math.maxInt(u32) - 1))));
        const got = st.back.waitEventTimeout(wait_us) catch false;
        // The backend answers false after an unbounded wait although only an event ends
        // it (`SDL_WaitEvent(null)` leaves the event queued). (`SDL_HasEvents` here
        // stalled for 1 s at times while IO threads pushed wake events.)
        st.interrupted = got or wait_us == std.math.maxInt(u32);
        // P's wake alone answers a `frame!` and draws nothing.
        if (comptime gpu_host) if (Sdl.takePresentWake()) {
            st.interrupted = false;
        };
        if (st.interrupted) st.woke_by_event += 1;
        if (st.trace_loop) std.debug.print("[loop]   woke ({s})\n", .{if (st.interrupted) "event" else "timeout"});
        st.wakeups += 1;
    }

    if (comptime gpu_host) if (st.check) {
        const readbacks, const waits = Sdl.counters();
        std.debug.print("[host] gpu: display readbacks {d}, slot waits {d}\n", .{ readbacks, waits });
        if (tasks.gameCounts()) |n| std.debug.print("[host] gpu: frame loop: {d} vsync turns, {d} arrival turns\n", .{ n[0], n[1] });
    };

    // R17: cancel every task, their defers, flush stdio, stop the IO threads (the
    // window is still there: their wakers push SDL events until they stop).
    const exit_code = tasks.exitCode();
    const clean = tasks.shutdown();
    takeChecks();
    const stats = tasks.realStats();
    var input_failed = false;
    if (st.input) |in| {
        in.finish();
        input_failed = in.failed;
    }
    E.deinit();
    tasks.deinit();
    hosted.dropStarted();
    st.walker.deinit();
    devices_sdl.uninstall();
    c.SDL_RemoveEventWatch(&dropWatch, null);
    for (drops_ready.items) |*d| d.paths.deinit(gpa);
    drops_ready.deinit(gpa);
    if (drop_cur) |*d| d.paths.deinit(gpa);
    drop_cur = null;
    st.win.deinit();
    st.back.deinit();
    st.threaded.deinit();
    st.title.deinit(gpa);
    const tree_live = st.tree.liveCount();
    st.tree.deinit();
    if (st.input) |in| in.deinit();
    const code: u8 = if (gpu_lost) 1 else exit_code orelse 0;
    if (!st.check) return code;
    const live_ok = roc.live.load(.monotonic) == 0 or stats.abandoned > 0 or roc.jobs.leaks() > 0;
    std.debug.print("[host] exit check: code {d} ({s}), live {d}{s}, tasks {s}, tree nodes {d}; {d} frames, {d} wakeups, {d} tasks started, {d} completions applied, {d} stale dropped, {d} misused, {d} check failure(s)\n", .{
        code,                       if (exit_code == null) "window closed" else "exit!",
        roc.live.load(.monotonic),  if (stats.abandoned > 0) " (abandoned tasks leak)" else "",
        if (clean) "0" else "left", tree_live,
        st.frames,                  st.wakeups,
        stats.started,              stats.applied,
        stats.stale,                stats.misuse,
        st.failures,
    });
    const ok = live_ok and clean and tree_live == 0 and stats.misuse == 0 and st.failures == 0;
    if (!ok) {
        std.debug.print("[host] exit check FAILED\n", .{});
        return 70;
    }
    if (input_failed) return 1;
    return code;
}

// ---------------------------------------------------------------- scripted input

const Tokens = struct {
    items: [16][]const u8 = undefined,
    n: usize = 0,
    nth: usize = 0,
    /// `@n` was written (an ambiguous selector is then allowed).
    given: bool = false,
    arena: std.ArrayList(u8) = .empty,

    fn words(t: *const Tokens) []const []const u8 {
        return t.items[0..t.n];
    }
};

/// Split a line as `script.zig` does. Null on a syntax error.
fn tokenize(line: []const u8, t: *Tokens) ?void {
    t.arena.ensureTotalCapacity(gpa, line.len) catch return null;
    var i: usize = 0;
    while (i < line.len) {
        const ch = line[i];
        if (ch == ' ' or ch == '\t' or ch == '\r') {
            i += 1;
            continue;
        }
        if (ch == '#' and (i + 1 == line.len or line[i + 1] == ' ' or line[i + 1] == '\t')) break;
        if (t.n == t.items.len) return null;
        if (ch == '"') {
            const start = t.arena.items.len;
            i += 1;
            while (true) : (i += 1) {
                if (i >= line.len) return null;
                const d = line[i];
                if (d == '"') break;
                if (d == '\\') {
                    i += 1;
                    if (i >= line.len) return null;
                    t.arena.appendAssumeCapacity(switch (line[i]) {
                        'n' => '\n',
                        't' => '\t',
                        else => line[i],
                    });
                } else t.arena.appendAssumeCapacity(d);
            }
            i += 1;
            t.items[t.n] = t.arena.items[start..];
            t.n += 1;
            continue;
        }
        const start = i;
        while (i < line.len and line[i] != ' ' and line[i] != '\t' and line[i] != '\r') i += 1;
        const w = line[start..i];
        if (w[0] == '@' and w.len > 1) {
            t.nth = std.fmt.parseInt(usize, w[1..], 10) catch return null;
            t.given = true;
            continue;
        }
        t.items[t.n] = w;
        t.n += 1;
    }
}

/// One frame's worth of input: the events of an action go into one frame.
const Action = union(enum) {
    /// Pointer to the node's center, left press and release.
    click: u32,
    /// Click the node unless its widget has the focus; then it must have it.
    focus: u32,
    key: []const u8,
    text: []const u8,
    /// The window close request.
    close,
    /// A close request of a window node's OS window (batch 2B).
    close_win: u32,
    /// An SDL quit (as a signal gives).
    quit,
    // Batch 3B.
    /// The pointer over the node's center.
    hover: u32,
    /// A left press, a move, a release at a point of the node (`Pt`).
    down: Pt,
    move: Pt,
    up: Pt,
    /// A click on DVUI tag `n<h>o<k>` (a select's option in its open menu).
    click_tag: struct { h: u32, k: u32 },
    /// SDL drop events at the node's center.
    drop: struct { h: u32, paths: []const u8 },
    /// SDL pointer events of a left click at the node's center, to its SDL window.
    sdl_click: u32,
    /// A click on a decoration button of window node `h`'s OS window (`decor.zig`).
    decor: struct { h: u32, b: decor.Button },
};

/// A point of node `h`: (x, y) window pixels from its tag rect's corner (negative from
/// the far edge), or a slider's knob at `slider` (0..1).
const Pt = struct { h: u32, x: f32 = 0, y: f32 = 0, slider: ?f64 = null };

const Input = struct {
    src: []u8,
    lines: std.ArrayList([]const u8) = .empty,
    next: usize = 0,
    line_no: usize = 0,
    line: []const u8 = "",
    tokens: Tokens = .{},
    failed: bool = false,
    done: bool = false,
    events: usize = 0,
    /// Actions tried again because their widget was not visible yet.
    retries: usize = 0,
    /// The actions of the current event step, one per quiet frame.
    actions: [8]Action = undefined,
    n_actions: usize = 0,
    at: usize = 0,
    /// The action of the last frame was injected; wait for a quiet frame.
    injected: bool = false,
    /// The current event step's target (it must run `want_event`).
    want_node: u32 = NONE,
    want_event: []const u8 = "",
    got_event: bool = false,
    /// The records run by the current (or last) event step.
    step_log: std.ArrayList(u8) = .empty,
    /// Every record run.
    all_log: std.ArrayList(u8) = .empty,
    /// The deadline of the current timed step, and its kind.
    deadline: u64 = 0,
    timed: enum { none, settle, wait, until, idle, shot } = .none,
    idle_ticks: u64 = 0,
    idle_us: u64 = 0,
    idle_frames: u64 = 0,
    idle_wakeups: u64 = 0,
    idle_events: u64 = 0,
    idle_max_ms: u64 = 0,
    idle_ms: u64 = 0,
    /// The DVUI window of the last pointed node: keys and text go there (batch 2B).
    tw: ?*dvui.Window = null,
    /// Batch 3B, `checks "..."`: the expected tree check lines not seen yet.
    want_checks: std.ArrayList([]const u8) = .empty,

    fn load(path: []const u8) ?Input {
        const z = gpa.dupeSentinel(u8, path, 0) catch oom();
        defer gpa.free(z);
        const rc = sys.open(z, .{ .ACCMODE = .RDONLY }, 0);
        if (@as(isize, @bitCast(rc)) < 0) {
            std.debug.print("[host] cannot read {s}\n", .{path});
            return null;
        }
        const fd: i32 = @intCast(rc);
        defer _ = sys.close(fd);
        var buf: std.ArrayList(u8) = .empty;
        var chunk: [4096]u8 = undefined;
        while (true) {
            const n = sys.read(fd, &chunk, chunk.len);
            if (@as(isize, @bitCast(n)) <= 0) break;
            buf.appendSlice(gpa, chunk[0..n]) catch oom();
        }
        var in: Input = .{ .src = buf.toOwnedSlice(gpa) catch oom() };
        var it = std.mem.splitScalar(u8, in.src, '\n');
        while (it.next()) |l| in.lines.append(gpa, l) catch oom();
        if (in.lines.items.len > MAX_LINES) {
            std.debug.print("[host] {s}: more than {d} lines\n", .{ path, MAX_LINES });
            return null;
        }
        return in;
    }

    fn deinit(in: *Input) void {
        in.tokens.arena.deinit(gpa);
        in.lines.deinit(gpa);
        in.step_log.deinit(gpa);
        in.all_log.deinit(gpa);
        for (in.want_checks.items) |l| gpa.free(l);
        in.want_checks.deinit(gpa);
        gpa.free(in.src);
    }

    fn fail(in: *Input, comptime fmt: []const u8, args: anytype) void {
        if (in.failed) return;
        in.failed = true;
        say("FAIL line {d}: {s}\n  ", .{ in.line_no, in.line });
        say(fmt ++ "\n", args);
        in.stop();
    }

    /// End the run: a close request in the next frame (a quit when the main window has
    /// `on_close`: the model could keep it open).
    fn stop(in: *Input) void {
        in.done = true;
        // The end of the script closes past a leave guard: no one answers its question.
        st.discarded = true;
        in.n_actions = 1;
        in.at = 0;
        const m = windows.mainWindow(&st.tree);
        in.actions[0] = if (m != NONE and st.tree.handlerOf(m, "close") != null) .quit else .close;
        in.injected = false;
        in.timed = .none;
    }

    fn tagOf(h: u32, buf: *[16]u8) []const u8 {
        return std.fmt.bufPrint(buf, "n{d}", .{h}) catch unreachable;
    }

    fn focused(h: u32) bool {
        var buf: [16]u8 = undefined;
        const dw = windows.windowOf(&st.walker, h, &st.win);
        const td = dw.tags.get(tagOf(h, &buf)) orelse return false;
        const sw = dw.subwindows.focused() orelse return false;
        return sw.focused_widget_id == td.id;
    }

    fn win(in: *const Input) *dvui.Window {
        return in.tw orelse &st.win;
    }

    /// The pointer to the center of the node's widget (last frame's tag rect). False
    /// while the widget is not there or not visible yet (the window maps a few frames
    /// after it opens): the action is tried again next frame, until the step's deadline.
    fn pointAt(in: *Input, h: u32) bool {
        var buf: [16]u8 = undefined;
        // The node's own window: the main one or a child OS window.
        const tw = windows.windowOf(&st.walker, h, &st.win);
        in.tw = tw;
        const td = tw.tags.get(tagOf(h, &buf));
        if (td == null or !td.?.visible) {
            if (roc.sched.now() >= in.deadline) {
                in.fail("node {d} ({s}) {s}", .{ h, st.tree.tagOf(h), if (td == null) "has no DVUI widget (not walked)" else "is not visible" });
            } else {
                in.at -= 1;
                in.injected = false;
                in.retries += 1;
                // A widget that is out of the view of its scroll: the walk shows it, as a
                // user would scroll to it before the click.
                if (td != null) st.walker.reveal = h;
                dvui.refresh(null, @src(), null);
            }
            return false;
        }
        st.walker.reveal = tree_mod.NONE;
        _ = tw.addEventMouseMotion(.{ .pt = td.?.rect.center() }) catch {};
        return true;
    }

    /// The action's widget is not there or not visible yet: try again next frame, until
    /// the step's deadline.
    fn notYet(in: *Input, h: u32, what: []const u8) void {
        if (roc.sched.now() >= in.deadline) {
            in.fail("node {d} ({s}): {s}", .{ h, st.tree.tagOf(h), what });
        } else {
            in.at -= 1;
            in.injected = false;
            in.retries += 1;
            dvui.refresh(null, @src(), null);
        }
    }

    /// Batch 3B: the pointer to a point of a node (`Pt`); false (tried again) while it
    /// is not there.
    fn pointTo(in: *Input, p: Pt) bool {
        var buf: [16]u8 = undefined;
        const tw = windows.windowOf(&st.walker, p.h, &st.win);
        in.tw = tw;
        const at: dvui.Point.Physical = if (p.slider) |f| widgets.sliderPoint(&st.walker, p.h, f) orelse {
            in.notYet(p.h, "the slider was not walked");
            return false;
        } else blk: {
            const td = tw.tags.get(tagOf(p.h, &buf));
            if (td == null or !td.?.visible) {
                in.notYet(p.h, "has no visible DVUI widget");
                return false;
            }
            const r = td.?.rect;
            break :blk .{ .x = if (p.x < 0) r.x + r.w + p.x else r.x + p.x, .y = if (p.y < 0) r.y + r.h + p.y else r.y + p.y };
        };
        _ = tw.addEventMouseMotion(.{ .pt = at }) catch {};
        return true;
    }

    fn click(in: *const Input) void {
        _ = in.win().addEventMouseButton(.left, .press) catch {};
        _ = in.win().addEventMouseButton(.left, .release) catch {};
    }

    fn key(in: *Input, name: []const u8) void {
        var mod: u16 = 0;
        var rest = name;
        while (std.mem.indexOfScalar(u8, rest, '+')) |plus| {
            const m = rest[0..plus];
            rest = rest[plus + 1 ..];
            const eq = std.mem.eql;
            if (eq(u8, m, "ctrl")) mod |= @backingInt(dvui.enums.Mod.lcontrol) else if (eq(u8, m, "shift")) mod |= @backingInt(dvui.enums.Mod.lshift) else if (eq(u8, m, "alt")) mod |= @backingInt(dvui.enums.Mod.lalt) else return in.fail("unknown modifier {s}", .{m});
        }
        const code = std.meta.stringToEnum(dvui.enums.Key, rest) orelse return in.fail("unknown key {s}", .{rest});
        _ = in.win().addEventKey(.{ .code = code, .mod = @fromBackingInt(@intCast(mod)), .action = .down }) catch {};
        _ = in.win().addEventKey(.{ .code = code, .mod = @fromBackingInt(@intCast(mod)), .action = .up }) catch {};
    }

    /// In the frame, after the SDL events, before the walk: the next action, if the
    /// last one settled.
    fn inject(in: *Input) void {
        if (in.injected or in.at >= in.n_actions) return;
        // A focus action must have given its node the focus before the keys go in.
        if (in.at > 0) switch (in.actions[in.at - 1]) {
            .focus => |h| if (!focused(h)) return in.fail("node {d} ({s}) did not take the focus", .{ h, st.tree.tagOf(h) }),
            else => {},
        };
        const a = in.actions[in.at];
        in.at += 1;
        in.injected = true;
        switch (a) {
            .click => |h| if (in.pointAt(h)) in.click(),
            .focus => |h| if (!focused(h)) {
                if (in.pointAt(h)) in.click();
            },
            .key => |k| in.key(k),
            .text => |t| _ = in.win().addEventText(.{ .text = t }) catch {},
            .close => {
                var ev = std.mem.zeroes(c.SDL_Event);
                ev.type = c.SDL_EVENT_WINDOW_CLOSE_REQUESTED;
                ev.window.windowID = c.SDL_GetWindowID(st.back.window);
                _ = c.SDL_PushEvent(&ev);
            },
            // The event the SDL backend makes of SDL_EVENT_WINDOW_CLOSE_REQUESTED, into
            // that window's DVUI window in this frame.
            .close_win => |h| {
                const dw: ?*dvui.Window = if (h == windows.mainWindow(&st.tree)) &st.win else if (st.walker.win.child(h)) |ch| ch.dvui_win else null;
                if (dw) |x| {
                    _ = x.addEventWindow(.{ .action = .close }) catch {};
                } else in.fail("node {d} has no OS window", .{h});
            },
            .quit => {
                var ev = std.mem.zeroes(c.SDL_Event);
                ev.type = c.SDL_EVENT_QUIT;
                _ = c.SDL_PushEvent(&ev);
            },
            .hover => |h| _ = in.pointAt(h),
            .down => |p| if (in.pointTo(p)) {
                _ = in.win().addEventMouseButton(.left, .press) catch {};
            },
            .move => |p| _ = in.pointTo(p),
            .up => |p| if (in.pointTo(p)) {
                _ = in.win().addEventMouseButton(.left, .release) catch {};
            },
            .click_tag => |t| {
                var buf: [32]u8 = undefined;
                const tw = windows.windowOf(&st.walker, t.h, &st.win);
                in.tw = tw;
                const tag = std.fmt.bufPrint(&buf, "n{d}o{d}", .{ t.h, t.k }) catch unreachable;
                const td = tw.tags.get(tag);
                if (td == null or !td.?.visible) return in.notYet(t.h, "its option is not shown");
                _ = tw.addEventMouseMotion(.{ .pt = td.?.rect.center() }) catch {};
                in.click();
            },
            .decor => |d| {
                const tw = windows.windowOf(&st.walker, d.h, &st.win);
                in.tw = tw;
                const td = tw.tags.get(decor.tagOf(d.b));
                if (td == null or !td.?.visible) return in.notYet(d.h, "has no decoration button (decorations not drawn by the app)");
                _ = tw.addEventMouseMotion(.{ .pt = td.?.rect.center() }) catch {};
                in.click();
            },
            .sdl_click => |h| {
                var buf: [16]u8 = undefined;
                const tw = windows.windowOf(&st.walker, h, &st.win);
                const td = tw.tags.get(tagOf(h, &buf));
                if (td == null or !td.?.visible) return in.notYet(h, "has no visible DVUI widget");
                // Physical pixels back to window coordinates, as SDL gives them.
                const be: *Sdl = tw.backend.impl;
                var ww: c_int = 0;
                var pw: c_int = 0;
                _ = c.SDL_GetWindowSize(be.window, &ww, null);
                _ = c.SDL_GetWindowSizeInPixels(be.window, &pw, null);
                const s: f32 = if (ww > 0) @as(f32, @floatFromInt(pw)) / @as(f32, @floatFromInt(ww)) else 1;
                const at = td.?.rect.center();
                const id = c.SDL_GetWindowID(be.window);
                var ev = std.mem.zeroes(c.SDL_Event);
                ev.type = c.SDL_EVENT_MOUSE_MOTION;
                ev.motion.windowID = id;
                ev.motion.x = at.x / s;
                ev.motion.y = at.y / s;
                _ = c.SDL_PushEvent(&ev);
                for ([_]bool{ true, false }) |down| {
                    ev = std.mem.zeroes(c.SDL_Event);
                    ev.type = if (down) c.SDL_EVENT_MOUSE_BUTTON_DOWN else c.SDL_EVENT_MOUSE_BUTTON_UP;
                    ev.button.windowID = id;
                    ev.button.button = c.SDL_BUTTON_LEFT;
                    ev.button.down = down;
                    ev.button.x = at.x / s;
                    ev.button.y = at.y / s;
                    _ = c.SDL_PushEvent(&ev);
                }
                // One more frame: the pushed events go in.
                dvui.refresh(null, @src(), null);
            },
            .drop => |d| {
                var buf: [16]u8 = undefined;
                const tw = windows.windowOf(&st.walker, d.h, &st.win);
                const td = tw.tags.get(tagOf(d.h, &buf));
                if (td == null or !td.?.visible) return in.notYet(d.h, "has no visible DVUI widget");
                // Physical pixels back to window coordinates, as SDL gives them.
                const be: *Sdl = tw.backend.impl;
                var ww: c_int = 0;
                var wh: c_int = 0;
                var pw: c_int = 0;
                var ph: c_int = 0;
                _ = c.SDL_GetWindowSize(be.window, &ww, &wh);
                _ = c.SDL_GetWindowSizeInPixels(be.window, &pw, &ph);
                const s: f32 = if (ww > 0) @as(f32, @floatFromInt(pw)) / @as(f32, @floatFromInt(ww)) else 1;
                const at = td.?.rect.center();
                const id = c.SDL_GetWindowID(be.window);
                var ev = std.mem.zeroes(c.SDL_Event);
                ev.type = c.SDL_EVENT_DROP_BEGIN;
                ev.drop.windowID = id;
                _ = c.SDL_PushEvent(&ev);
                var it = std.mem.splitScalar(u8, d.paths, '\n');
                while (it.next()) |path| {
                    if (path.len == 0) continue;
                    const z = gpa.dupeSentinel(u8, path, 0) catch oom();
                    defer gpa.free(z);
                    ev = std.mem.zeroes(c.SDL_Event);
                    ev.type = c.SDL_EVENT_DROP_FILE;
                    ev.drop.windowID = id;
                    ev.drop.x = at.x / s;
                    ev.drop.y = at.y / s;
                    ev.drop.data = z.ptr;
                    // The watch copies the path while SDL queues the event.
                    _ = c.SDL_PushEvent(&ev);
                    // The queued copy must not keep a pointer to freed memory.
                    _ = c.SDL_FlushEvent(c.SDL_EVENT_DROP_FILE);
                }
                ev = std.mem.zeroes(c.SDL_Event);
                ev.type = c.SDL_EVENT_DROP_COMPLETE;
                ev.drop.windowID = id;
                ev.drop.x = at.x / s;
                ev.drop.y = at.y / s;
                _ = c.SDL_PushEvent(&ev);
                // One more frame (this one's events are taken): the pushed events go in.
                dvui.refresh(null, @src(), null);
            },
        }
    }

    fn hasCheck(in: *const Input, line: []const u8) bool {
        for (in.want_checks.items) |l| if (std.mem.eql(u8, l, line)) return true;
        return false;
    }

    fn takeCheck(in: *Input, line: []const u8) void {
        for (in.want_checks.items, 0..) |l, i| if (std.mem.eql(u8, l, line)) {
            gpa.free(l);
            _ = in.want_checks.orderedRemove(i);
            return;
        };
    }

    /// The driver has an action for the next frame (or a screenshot to take).
    fn needsFrame(in: *const Input) bool {
        return (in.at < in.n_actions and !in.injected) or st.shot != null;
    }

    /// After the dispatch: the records the frame ran.
    fn collect(in: *Input) void {
        const log = st.walker.log.items;
        if (log.len == 0) return;
        in.step_log.appendSlice(gpa, log) catch oom();
        in.all_log.appendSlice(gpa, log) catch oom();
        in.events += st.walker.ran.items.len;
        if (in.want_node != NONE and st.walker.ranOn(in.want_node, in.want_event)) in.got_event = true;
    }

    /// After the frame, before the wait (`quiet`: the frame asked for no other frame
    /// and no task is runnable). Runs the next lines that are due; returns the longest
    /// wait (µs) the loop may take for the input's sake.
    fn afterFrame(in: *Input, quiet: bool) u32 {
        const now = roc.sched.now();
        if (in.done) return if (in.at < in.n_actions) 0 else std.math.maxInt(u32);
        switch (in.timed) {
            .none => {},
            .shot => {
                // The screenshot was taken in this frame.
                in.timed = .none;
            },
            .settle => {
                if (in.injected and quiet) {
                    in.injected = false;
                    if (in.at < in.n_actions) {
                        in.deadline = now + SETTLE_NS;
                        return 0;
                    }
                    in.timed = .none;
                    in.n_actions = 0;
                    in.at = 0;
                    if (in.want_node != NONE and !in.got_event) {
                        in.fail("DVUI delivered no \"{s}\" to node {d} ({s}); records run:\n{s}", .{ in.want_event, in.want_node, st.tree.tagOf(in.want_node), in.step_log.items });
                        return 0;
                    }
                    in.want_node = NONE;
                    in.ok();
                } else {
                    if (now >= in.deadline) {
                        in.fail("the step did not settle within {d} ms", .{SETTLE_NS / ms});
                        return 0;
                    }
                    return if (in.injected) 10_000 else 0;
                }
            },
            .wait => {
                if (now < in.deadline) return usUntil(in.deadline, now);
                in.timed = .none;
                in.ok();
            },
            .until => {
                const w = in.tokens.words();
                if (!in.check(w[3..], true)) {
                    if (now < in.deadline) return 10_000;
                    _ = in.check(w[3..], false);
                    return 0;
                }
                in.timed = .none;
                in.ok();
            },
            .idle => {
                if (now < in.deadline) return usUntil(in.deadline, now);
                in.timed = .none;
                const ticks = procTicks() - in.idle_ticks;
                const us = cpuMicros() - in.idle_us;
                const hz: u64 = 100;
                say("idle {d} ms: cpu {d} us (getrusage), {d} ticks = {d} ms (/proc/self/stat), {d} frames, {d} wakeups ({d} by an event)\n", .{ in.idle_ms, us, ticks, ticks * 1000 / hz, st.frames - in.idle_frames, st.wakeups - in.idle_wakeups, st.woke_by_event - in.idle_events });
                if (us / 1000 > in.idle_max_ms or ticks * 1000 / hz > in.idle_max_ms + 10) {
                    in.fail("idle CPU over {d} ms", .{in.idle_max_ms});
                    return 0;
                }
                in.ok();
            },
        }
        // Run lines until one needs frames or time.
        while (!in.done and in.timed == .none) {
            if (in.next >= in.lines.items.len) {
                say("input done: {d} events\n", .{in.events});
                in.stop();
                return 0;
            }
            in.line_no = in.next + 1;
            in.line = std.mem.trim(u8, in.lines.items[in.next], " \t\r");
            in.next += 1;
            in.tokens.n = 0;
            in.tokens.nth = 0;
            in.tokens.given = false;
            in.tokens.arena.clearRetainingCapacity();
            if (tokenize(in.line, &in.tokens) == null) {
                in.fail("syntax error", .{});
                return 0;
            }
            if (in.tokens.n == 0) continue;
            in.start(quiet);
        }
        if (in.timed == .wait or in.timed == .idle) return usUntil(in.deadline, now);
        return 0;
    }

    fn ok(in: *Input) void {
        say("ok {d}: {s}\n", .{ in.line_no, in.line });
    }

    /// The nth match of `sel` with a handler for `event`; without `@n` exactly one
    /// (`checks.target`: an ambiguous selector fails, a miss names the nearest).
    fn target(in: *Input, sel: []const u8, nth: usize, ev: []const u8) ?u32 {
        switch (checks.target(&st.tree, sel, nth, in.tokens.given, ev)) {
            .node => |h| return h,
            .fail => |m| {
                defer gpa.free(m);
                in.fail("{s}", .{m});
                return null;
            },
        }
    }

    fn pick(in: *Input, sel: []const u8, nth: usize, quietly: bool) ?u32 {
        var list: std.ArrayList(u32) = .empty;
        defer list.deinit(gpa);
        checks.select(&st.tree, sel, &list);
        if (nth >= list.items.len) {
            if (!quietly) in.fail("{d} match(es) for {s}, wanted @{d}", .{ list.items.len, sel, nth });
            return null;
        }
        return list.items[nth];
    }

    fn event(in: *Input, h: u32, ev: []const u8, actions: []const Action) void {
        in.step_log.clearRetainingCapacity();
        in.want_node = h;
        in.want_event = ev;
        in.got_event = false;
        @memcpy(in.actions[0..actions.len], actions);
        in.n_actions = actions.len;
        in.at = 0;
        in.injected = false;
        in.timed = .settle;
        in.deadline = roc.sched.now() + SETTLE_NS;
    }

    /// Start the line in `tokens`.
    fn start(in: *Input, quiet: bool) void {
        _ = quiet;
        // `VERB text "..." ...`: a text selector in place of SEL.
        var sel_buf: std.ArrayList(u8) = .empty;
        defer sel_buf.deinit(gpa);
        var ww: [16][]const u8 = undefined;
        const w = checks.rewriteText(in.tokens.words(), &sel_buf, &ww);
        const nth = in.tokens.nth;
        const eq = std.mem.eql;
        const cmd = w[0];
        const now = roc.sched.now();
        // `--boink-test` passes the `args` line to init! on the command line.
        if (eq(u8, cmd, "args") and w.len == 2) return in.ok();
        if ((eq(u8, cmd, "click") or eq(u8, cmd, "toggle")) and w.len == 2) {
            const ev = if (eq(u8, cmd, "click")) "click" else "change";
            const h = in.target(w[1], nth, ev) orelse return;
            return in.event(h, ev, &.{.{ .click = h }});
        }
        if (eq(u8, cmd, "type") and w.len == 3) {
            const h = in.target(w[1], nth, "input") orelse return;
            if (w[2].len == 0) return in.event(h, "input", &.{ .{ .focus = h }, .{ .key = "ctrl+a" }, .{ .key = "backspace" } });
            return in.event(h, "input", &.{ .{ .focus = h }, .{ .key = "ctrl+a" }, .{ .text = w[2] } });
        }
        if (eq(u8, cmd, "submit") and w.len == 2) {
            const h = in.target(w[1], nth, "submit") orelse return;
            return in.event(h, "submit", &.{ .{ .focus = h }, .{ .key = "enter" } });
        }
        if (eq(u8, cmd, "focus") and w.len == 2) {
            const h = in.pick(w[1], nth, false) orelse return;
            return in.event(NONE, "", &.{ .{ .focus = h }, .{ .text = "" } });
        }
        if (eq(u8, cmd, "key") and w.len == 2) return in.event(NONE, "", &.{.{ .key = w[1] }});
        if (eq(u8, cmd, "write") and w.len == 2) return in.event(NONE, "", &.{.{ .text = w[1] }});
        // Batch 2B: a close request of a window node's OS window (the main one or a
        // child); its `on_close` must run.
        if (eq(u8, cmd, "close") and w.len == 2) {
            // Batch 3B: a window without `on_close` (it must stay open; a check line).
            const any = in.pick(w[1], nth, false) orelse return;
            if (st.tree.node(any).kind == .window and st.tree.handlerOf(any, "close") == null) return in.event(NONE, "", &.{.{ .close_win = any }});
            const h = in.target(w[1], nth, "close") orelse return;
            return in.event(h, "close", &.{.{ .close_win = h }});
        }
        // Wayland decorations: a click on a decoration button (minimize, maximize, close)
        // of window node SEL's OS window (default: the main one). A close goes through
        // SDL as the compositor's would (`close` runs a frame later: follow it with an
        // `until ... expect`).
        if (eq(u8, cmd, "decor") and (w.len == 2 or w.len == 3)) {
            const b = std.meta.stringToEnum(decor.Button, w[1]) orelse return in.fail("not a decoration button: {s}", .{w[1]});
            const h = if (w.len == 3) in.pick(w[2], nth, false) orelse return else windows.mainWindow(&st.tree);
            return in.event(NONE, "", &.{.{ .decor = .{ .h = h, .b = b } }});
        }
        if (eq(u8, cmd, "scheme") and w.len == 2 and (eq(u8, w[1], "light") or eq(u8, w[1], "dark"))) {
            st.scheme = eq(u8, w[1], "dark");
            dvui.refresh(&st.win, @src(), null);
            return in.event(NONE, "", &.{.{ .text = "" }});
        }
        // Widgets 3: the main window's OS focus and reduced motion, overriding the system's.
        if (eq(u8, cmd, "window_focus") and w.len == 2 and (eq(u8, w[1], "true") or eq(u8, w[1], "false"))) {
            st.focus_override = eq(u8, w[1], "true");
            dvui.refresh(&st.win, @src(), null);
            return in.event(NONE, "", &.{.{ .text = "" }});
        }
        if (eq(u8, cmd, "motion") and w.len == 2 and (eq(u8, w[1], "reduce") or eq(u8, w[1], "full") or eq(u8, w[1], "no-preference"))) {
            st.motion = eq(u8, w[1], "reduce");
            dvui.refresh(&st.win, @src(), null);
            return in.event(NONE, "", &.{.{ .text = "" }});
        }
        // Virtual gamepads, synthetic touches and checks of the input block.
        if (eq(u8, cmd, "device") and w.len >= 2) {
            if (devices_script.run(w[1..])) |why| return in.fail("device: {s}", .{why});
            dvui.refresh(&st.win, @src(), null);
            return in.event(NONE, "", &.{.{ .text = "" }});
        }
        // Batch 3B.
        if (eq(u8, cmd, "hover") and w.len == 2) {
            const h = in.pick(w[1], nth, false) orelse return;
            return in.event(NONE, "", &.{.{ .hover = h }});
        }
        if (eq(u8, cmd, "drag") and w.len == 6) {
            const h = in.pick(w[1], nth, false) orelse return;
            var v: [4]f32 = undefined;
            for (&v, w[2..6]) |*x, t| x.* = std.fmt.parseFloat(f32, t) catch return in.fail("not a number: {s}", .{t});
            // As the headless `drag`: four moves, one per frame.
            var acts: [6]Action = undefined;
            acts[0] = .{ .down = .{ .h = h, .x = v[0], .y = v[1] } };
            for (1..5) |k| {
                const t: f32 = @as(f32, @floatFromInt(k)) / 4;
                acts[k] = .{ .move = .{ .h = h, .x = v[0] + (v[2] - v[0]) * t, .y = v[1] + (v[3] - v[1]) * t } };
            }
            acts[5] = .{ .up = .{ .h = h, .x = v[2], .y = v[3] } };
            return in.event(NONE, "", &acts);
        }
        if (eq(u8, cmd, "slide") and w.len == 3) {
            const h = in.target(w[1], nth, "change") orelse return;
            const n = st.tree.node(h);
            if (n.kind != .slider) return in.fail("{s} is not a slider", .{w[1]});
            const want = std.fmt.parseFloat(f64, w[2]) catch return in.fail("not a number: {s}", .{w[2]});
            const span = n.style.hi - n.style.lo;
            if (span <= 0) return in.fail("the slider has no range", .{});
            const f0 = (n.number - n.style.lo) / span;
            const f1 = (want - n.style.lo) / span;
            return in.event(h, "change", &.{
                .{ .down = .{ .h = h, .slider = f0 } },
                .{ .move = .{ .h = h, .slider = (f0 + f1) / 2 } },
                .{ .move = .{ .h = h, .slider = f1 } },
                .{ .up = .{ .h = h, .slider = f1 } },
            });
        }
        // Widgets 3: a range slider's two knobs dragged to LO, then HI.
        if (eq(u8, cmd, "range") and w.len == 4) {
            const h = in.target(w[1], nth, "change") orelse return;
            const n = st.tree.node(h);
            if (n.kind != .range) return in.fail("{s} is not a range slider", .{w[1]});
            const lo = std.fmt.parseFloat(f64, w[2]) catch return in.fail("not a number: {s}", .{w[2]});
            const hi = std.fmt.parseFloat(f64, w[3]) catch return in.fail("not a number: {s}", .{w[3]});
            const span = n.style.hi - n.style.lo;
            if (span <= 0) return in.fail("the range slider has no range", .{});
            var it = std.mem.tokenizeAny(u8, n.value.items, " \t");
            const v0 = std.fmt.parseFloat(f64, it.next() orelse "") catch n.style.lo;
            const v1 = std.fmt.parseFloat(f64, it.next() orelse "") catch n.style.hi;
            const f = struct {
                fn of(x: f64, l: f64, sp: f64) f64 {
                    return (x - l) / sp;
                }
            }.of;
            const a0 = f(v0, n.style.lo, span);
            const a1 = f(lo, n.style.lo, span);
            const b0 = f(v1, n.style.lo, span);
            const b1 = f(hi, n.style.lo, span);
            return in.event(h, "change", &.{
                .{ .down = .{ .h = h, .slider = a0 } },
                .{ .move = .{ .h = h, .slider = (a0 + a1) / 2 } },
                .{ .move = .{ .h = h, .slider = a1 } },
                .{ .up = .{ .h = h, .slider = a1 } },
                .{ .down = .{ .h = h, .slider = b0 } },
                .{ .move = .{ .h = h, .slider = (b0 + b1) / 2 } },
                .{ .move = .{ .h = h, .slider = b1 } },
                .{ .up = .{ .h = h, .slider = b1 } },
            });
        }
        if (eq(u8, cmd, "pick") and w.len == 3) {
            const h = in.target(w[1], nth, "change") orelse return;
            const kind = st.tree.node(h).kind;
            if (kind != .select and kind != .tabs and kind != .radio_group) return in.fail("{s} is not a select, tabs or radio group", .{w[1]});
            var k: u32 = 0;
            var found: u32 = NONE;
            var ch = st.tree.node(h).first;
            while (ch != NONE) : (ch = st.tree.node(ch).next) {
                const ck = st.tree.node(ch).kind;
                if (ck != .option and ck != .tab) continue;
                if (eq(u8, st.tree.node(ch).style.key orelse "", w[2])) {
                    found = ch;
                    break;
                }
                k += 1;
            }
            if (found == NONE) return in.fail("{s} has no option or tab with key \"{s}\"", .{ w[1], w[2] });
            if (kind == .select) return in.event(h, "change", &.{ .{ .click = h }, .{ .click_tag = .{ .h = h, .k = k } } });
            return in.event(h, "change", &.{.{ .click = found }});
        }
        if (eq(u8, cmd, "drop") and w.len == 3) {
            const h = in.pick(w[1], nth, false) orelse return;
            const own = st.tree.handlerOf(h, "files") != null;
            return in.event(if (own) h else NONE, if (own) "files" else "", &.{.{ .drop = .{ .h = h, .paths = w[2] } }});
        }
        if (eq(u8, cmd, "checks") and w.len == 2) {
            var it = std.mem.splitScalar(u8, w[1], '\n');
            while (it.next()) |l| if (l.len > 0) in.want_checks.append(gpa, gpa.dupe(u8, l) catch oom()) catch oom();
            return in.ok();
        }
        // The GPU host: `window hide|show` as a compositor does it, and `window turns` prints
        // the frame loop's counts (tests/dvui/gpu).
        if (gpu_host and eq(u8, cmd, "window") and w.len == 3 and eq(u8, w[1], "click")) {
            const h = in.target(w[2], nth, "click") orelse return;
            return in.event(h, "click", &.{.{ .sdl_click = h }});
        }
        if (gpu_host and eq(u8, cmd, "window") and w.len == 2) {
            if (eq(u8, w[1], "hide")) {
                _ = c.SDL_HideWindow(st.back.window);
            } else if (eq(u8, w[1], "show")) {
                _ = c.SDL_ShowWindow(st.back.window);
            } else if (eq(u8, w[1], "turns")) {
                const n = tasks.gameCounts() orelse [2]u64{ 0, 0 };
                std.debug.print("[host] gpu: turns {d} {d} records {d}\n", .{ n[0], n[1], if (comptime gpu_host) Sdl.handedCount() else 0 });
            } else return in.fail("window hide, show, turns or click SEL", .{});
            return in.ok();
        }
        if (eq(u8, cmd, "quit") and w.len == 1) {
            in.ok();
            say("input done: {d} events\n", .{in.events});
            in.stop();
            in.actions[0] = .quit;
            return;
        }
        if (eq(u8, cmd, "close") and w.len == 1) {
            in.ok();
            say("input done: {d} events\n", .{in.events});
            in.stop();
            return;
        }
        if (eq(u8, cmd, "wait") and w.len == 2) {
            const n = std.fmt.parseInt(u64, w[1], 10) catch return in.fail("not a number: {s}", .{w[1]});
            in.timed = .wait;
            in.deadline = now + n * ms;
            return;
        }
        if (eq(u8, cmd, "idle") and (w.len == 2 or w.len == 3)) {
            const n = std.fmt.parseInt(u64, w[1], 10) catch return in.fail("not a number: {s}", .{w[1]});
            in.idle_ms = n;
            in.idle_max_ms = if (w.len == 3) std.fmt.parseInt(u64, w[2], 10) catch return in.fail("not a number: {s}", .{w[2]}) else n / 50;
            in.timed = .idle;
            in.deadline = now + n * ms;
            in.idle_ticks = procTicks();
            in.idle_us = cpuMicros();
            in.idle_frames = st.frames;
            in.idle_wakeups = st.wakeups;
            in.idle_events = st.woke_by_event;
            return;
        }
        if (eq(u8, cmd, "screenshot") and (w.len == 2 or w.len == 3)) {
            st.shot = gpa.dupe(u8, w[1]) catch oom();
            // `screenshot "PATH" SEL`: the OS window of window node SEL (a child window).
            if (w.len == 3) {
                const h = in.pick(w[2], nth, false) orelse return;
                if (h != windows.mainWindow(&st.tree)) {
                    st.walker.win.shot_node = h;
                    st.walker.win.shot_path = st.shot.?;
                    st.walker.win.shoot = &shootChild;
                }
            }
            in.timed = .shot;
            dvui.refresh(&st.win, @src(), null);
            in.ok();
            return;
        }
        if (eq(u8, cmd, "until") and w.len >= 4 and eq(u8, w[2], "expect")) {
            const n = std.fmt.parseInt(u64, w[1], 10) catch return in.fail("not a number: {s}", .{w[1]});
            in.timed = .until;
            in.deadline = now + n * ms;
            return;
        }
        if (eq(u8, cmd, "expect") and w.len >= 2) {
            if (in.want_checks.items.len > 0) return in.fail("expected tree check line did not come: {s}", .{in.want_checks.items[0]});
            if (in.check(w[1..], false)) in.ok();
            return;
        }
        in.fail("unknown or malformed line", .{});
    }

    /// An expectation; `probing`: no failure, only the answer.
    fn check(in: *Input, w: []const []const u8, probing: bool) bool {
        const eq = std.mem.eql;
        const nth = in.tokens.nth;
        const what = w[0];
        {
            var msg: std.ArrayList(u8) = .empty;
            defer msg.deinit(gpa);
            if (checks.expect(w, &msg)) |holds| {
                if (!holds and !probing) in.fail("{s}", .{msg.items});
                return holds;
            }
        }
        if (tasks.probe(w)) |holds| {
            if (!holds and !probing) in.fail("{s}: not {s}", .{ what, w[1] });
            return holds;
        }
        if (eq(u8, what, "law") and w.len == 1) {
            if (law()) return true;
            if (!probing) in.fail("render law broken", .{});
            return false;
        }
        if (eq(u8, what, "text") and w.len == 3) {
            const h = in.pick(w[1], nth, probing) orelse return false;
            var txt: std.ArrayList(u8) = .empty;
            defer txt.deinit(gpa);
            st.tree.textOf(h, &txt);
            if (eq(u8, txt.items, w[2])) return true;
            if (!probing) in.fail("text of {s}: expected \"{s}\", got \"{s}\"", .{ w[1], w[2], txt.items });
            return false;
        }
        if (eq(u8, what, "attr") and w.len == 4) {
            const h = in.pick(w[1], nth, probing) orelse return false;
            const v = st.tree.attrOf(h, w[2]) orelse "<none>";
            if (eq(u8, v, w[3])) return true;
            if (!probing) in.fail("{s} of {s}: expected \"{s}\", got \"{s}\"", .{ w[2], w[1], w[3], v });
            return false;
        }
        if (eq(u8, what, "checked") and w.len == 3) {
            const h = in.pick(w[1], nth, probing) orelse return false;
            if (eq(u8, w[2], "true") == st.tree.node(h).flags.checked) return true;
            if (!probing) in.fail("checked of {s}: expected {s}", .{ w[1], w[2] });
            return false;
        }
        if (eq(u8, what, "count") and w.len == 3) {
            var list: std.ArrayList(u32) = .empty;
            defer list.deinit(gpa);
            st.tree.select(w[1], &list);
            const want = std.fmt.parseInt(usize, w[2], 10) catch 0;
            if (want == list.items.len) return true;
            if (!probing) in.fail("count of {s}: expected {d}, got {d}", .{ w[1], want, list.items.len });
            return false;
        }
        if (eq(u8, what, "texts") and w.len >= 2) {
            var list: std.ArrayList(u32) = .empty;
            defer list.deinit(gpa);
            st.tree.select(w[1], &list);
            var all: std.ArrayList(u8) = .empty;
            defer all.deinit(gpa);
            var same = list.items.len == w.len - 2;
            for (list.items, 0..) |h, k| {
                const s0 = all.items.len;
                st.tree.textOf(h, &all);
                if (same and !eq(u8, all.items[s0..], w[2 + k])) same = false;
                all.append(gpa, '|') catch oom();
            }
            if (same) return true;
            if (!probing) in.fail("texts of {s}: got {s}", .{ w[1], all.items });
            return false;
        }
        if (eq(u8, what, "dispatched")) {
            var it = std.mem.splitScalar(u8, in.step_log.items, '\n');
            var k: usize = 1;
            var same = true;
            while (it.next()) |l| {
                if (l.len == 0) continue;
                if (k >= w.len or !eq(u8, l, w[k])) same = false;
                k += 1;
            }
            if (k != w.len) same = false;
            if (same) return true;
            if (!probing) in.fail("dispatched:\n{s}", .{in.step_log.items});
            return false;
        }
        if (eq(u8, what, "windows") and w.len == 2) {
            const want = std.fmt.parseInt(usize, w[1], 10) catch 0;
            const got = windows.openCount(&st.walker);
            if (got == want) return true;
            if (!probing) in.fail("open OS windows: expected {d}, got {d}", .{ want, got });
            return false;
        }
        if (eq(u8, what, "title") and w.len == 2) {
            const t = cstr(c.SDL_GetWindowTitle(st.back.window));
            if (eq(u8, t, w[1])) return true;
            if (!probing) in.fail("window title: expected \"{s}\", got \"{s}\"", .{ w[1], t });
            return false;
        }
        // Wayland decorations (`decor.zig`): who draws them; the window's maximized
        // state; SDL's hit test at a window point (logical pixels).
        if (eq(u8, what, "decor") and w.len == 2) {
            if (eq(u8, @tagName(decor.mode), w[1])) return true;
            if (!probing) in.fail("decorations: expected {s}, got {s}", .{ w[1], @tagName(decor.mode) });
            return false;
        }
        if (eq(u8, what, "maximized") and (w.len == 2 or w.len == 3)) {
            const h = if (w.len == 3) in.pick(w[2], nth, probing) orelse return false else windows.mainWindow(&st.tree);
            const sw = windows.windowOf(&st.walker, h, &st.win).backend.impl.window;
            const got = c.SDL_GetWindowFlags(sw) & c.SDL_WINDOW_MAXIMIZED != 0;
            if (got == eq(u8, w[1], "true")) return true;
            if (!probing) in.fail("maximized: expected {s}, got {}", .{ w[1], got });
            return false;
        }
        if (eq(u8, what, "hit") and (w.len == 4 or w.len == 5)) {
            const x = std.fmt.parseFloat(f32, w[1]) catch return false;
            const y = std.fmt.parseFloat(f32, w[2]) catch return false;
            const h = if (w.len == 5) in.pick(w[4], nth, probing) orelse return false else windows.mainWindow(&st.tree);
            const sw = windows.windowOf(&st.walker, h, &st.win).backend.impl.window;
            var ww: c_int = 0;
            var wh: c_int = 0;
            _ = c.SDL_GetWindowSize(sw, &ww, &wh);
            // Negative: from the far edge.
            const px = if (x < 0) @as(f32, @floatFromInt(ww)) + x else x;
            const py = if (y < 0) @as(f32, @floatFromInt(wh)) + y else y;
            const got = @tagName(decor.hitAt(sw, px, py));
            if (eq(u8, got, w[3])) return true;
            if (!probing) in.fail("hit test at {d},{d} of {d}x{d}: expected {s}, got {s}", .{ px, py, ww, wh, w[3], got });
            return false;
        }
        if (!probing) in.fail("unknown expect", .{});
        return false;
    }

    /// At the end of the run: the whole dispatch log and the result line.
    fn finish(in: *Input) void {
        // The app can end before the first step, for example when its view has no `window`.
        if (!in.failed and in.next == 0 and std.mem.trim(u8, in.src, " \t\r\n").len > 0) {
            in.failed = true;
            say("FAIL: the app ended before the first step\n", .{});
        }
        say("dispatch log ({d} records):\n{s}", .{ in.events, in.all_log.items });
        say("{s}: {d} events, {s}; {d} action(s) retried (widget not visible yet)\n", .{ if (in.failed) "FAILED" else "passed", in.events, if (st.check) "law after every turn and handler" else "no law (BOINK_CHECK=0)", in.retries });
    }
};
