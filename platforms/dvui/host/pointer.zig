//! Pointer events of the DVUI host (row EV8; `core.Input`, ev-events 6.4b): every node with a
//! handler of `pointerdown`, `pointerup`, `pointermove`, `pointercancel`, `click`, `auxclick`,
//! `contextmenu`, `wheel` or `lock` gets the frame's mouse and touch events that hit its box,
//! as records with the wire of `Input.pointer` / `Input.wheel`.
//!
//! - **Where.** The walk calls `node` after a node and its subtree (`walkNode`'s tail), with
//!   the node's widget rect of this frame (its tag): a container, a canvas, a plot, a button,
//!   a label or a text. A point hits a node when it is in that rect, inside the clip around
//!   it, on the node's DVUI subwindow (a popup over it takes its own events).
//! - **One handler.** The DVUI host sends an event to one handler (why it refuses `|stop`):
//!   the innermost node on the pointer's path that has a handler for it. The walk visits a
//!   subtree before its node, so the first node that takes an event (`taken`) is the
//!   innermost one; a node around it does not get that event.
//! - **Value widgets (G4).** A checkbox, a toggle or a select changes on the release, while
//!   it is walked, before the node around it: the `change` record comes first in the frame's
//!   record list and the `click` of a clickable row around it after, so that row's handler sees
//!   the committed value. A widget handles its own press (DVUI's capture), which does not hide
//!   the press from this code: the row still clicks.
//! - **Click.** A press and its release on the same node (the release in its box, the press
//!   in it too): `click` for the primary button or a finger, `auxclick` for the others; `clicks`
//!   counts the presses of one button within 500 ms and 6 px (SDL's double-click time). A
//!   button, a menu item and a link click by DVUI's own rule (`widgetClick`); a container
//!   focused by a click clicks from Space or Enter too (`keyClick`, kind `Keyboard`, the point
//!   its centre). A right press is `pointerdown`, then `contextmenu`.
//! - **Moves.** The moves of a frame are one `pointermove` per node (the last point, the sum of
//!   the moves as `movement`), with every move of the frame in `samples` for a handler that
//!   reads them (the samples flag of the handler op). Mouse moves go to the node under the
//!   pointer with or without a button held, a finger's too (no implicit touch capture).
//! - **`|capture`.** The node whose `onpointerdown|capture` took a press gets that pointer's
//!   moves, release and cancel wherever it goes (DVUI's mouse capture too, so the widgets under
//!   the pointer do not react), until the release, `ctx.release_pointer!(e.id)` or a cancel. A
//!   capture lost to the node leaving the frame, or to the window losing the OS focus, ends with
//!   one `pointercancel` on the node (G7).
//! - **`|lock`.** The node whose `onpointerdown|lock` took a press locks the pointer: SDL's
//!   relative mouse mode (`lock_hook`, `oshooks_sdl.zig`; none headless, where the state
//!   machine runs alone), every mouse event to it with `movement`, `lock` true; Escape,
//!   `ctx.unlock_pointer!()` or the loss of the OS focus end it with `lock` false.
//! - **Wheel.** `wheel_x`/`wheel_y` of a frame summed per node in CSS px (down and right
//!   positive), `zoom` with Control or a trackpad pinch (`pinch_update`); the node that takes it
//!   handles the DVUI event, so a scroll around it does not scroll.
//! - **Touch and pen.** A finger is kind `Touch` with id 3 + its DVUI finger index; no hover
//!   (a container's hover does not change while the last pointer is a finger); a finger held
//!   500 ms within 10 px gives `contextmenu` (button `NoButton`) and no click at its release.
//!   A pen is kind `Pen` with its pressure, tilt and twist while `pen` says one is down or
//!   near (`oshooks_sdl.zig` reads SDL3's pen events, which SDL also sends as mouse events).
//! - **Hover.** `hover` records of a frame go first in its record list: the leaves innermost
//!   first, then the enters outermost first (the hover chain of every host).
//!
//! Test-only mutants of the walk spec host (`BOINK_SPEC_MUTANT`, `scripts/spec-driver.sh`):
//! `dvui-click-before-change`, `dvui-capture-ignored`, `dvui-samples-last-only`,
//! `dvui-local-of-window`. The other hosts do not declare `spec_steps`: `mutant` is null at
//! compile time and costs them nothing.
const std = @import("std");
const builtin = @import("builtin");
const dvui = @import("dvui");
const tree_mod = @import("tree.zig");
const walk_mod = @import("walk.zig");
const tasks = @import("tasks.zig");
const windows = @import("windows.zig");
const controls = @import("controls.zig");

const Walker = walk_mod.Walker;
const NONE = tree_mod.NONE;
const Point = dvui.Point.Physical;
const eq = std.mem.eql;

/// DVUI's pointers: 0 the mouse (and a pen), 1 to 10 the touches.
const FINGERS = dvui.enums.Button.FINGERS;

/// The time and the distance of a double click (SDL's defaults) and of a long press.
const DOUBLE_NS: i128 = 500 * std.time.ns_per_ms;
const DOUBLE_PX: f32 = 6;
const LONG_NS: i128 = 500 * std.time.ns_per_ms;
const LONG_PX: f32 = 10;

/// The events, as bits of `listens` and the classes of `taken`.
const Ev = enum(u4) { down, up, move, cancel, click, aux, menu, wheel, lock };
const names = [_][]const u8{ "pointerdown", "pointerup", "pointermove", "pointercancel", "click", "auxclick", "contextmenu", "wheel", "lock" };

fn bit(e: Ev) u16 {
    return @as(u16, 1) << @backingInt(e);
}

/// A test-only host mutant of the walk spec host (`BOINK_SPEC_MUTANT`).
pub const Mutant = enum { none, click_before_change, capture_ignored, samples_last_only, local_of_window };
const spec_host = @hasDecl(@import("root"), "spec_steps");
var mutant_read = false;
var mutant_v: Mutant = .none;

fn mutant(m: Mutant) bool {
    if (!spec_host) return false;
    if (!mutant_read) {
        mutant_read = true;
        const v = std.mem.span(std.c.getenv("BOINK_SPEC_MUTANT") orelse "");
        const all = [_]struct { []const u8, Mutant }{
            .{ "dvui-click-before-change", .click_before_change }, .{ "dvui-capture-ignored", .capture_ignored },
            .{ "dvui-samples-last-only", .samples_last_only },     .{ "dvui-local-of-window", .local_of_window },
        };
        for (all) |p| if (eq(u8, v, p[0])) {
            mutant_v = p[1];
        };
    }
    return mutant_v == m;
}

/// A pen near or on the tablet (`oshooks_sdl.zig` from SDL3's pen events; the spec driver
/// for `:kind pen`): the mouse events are this pen's while `on`.
pub const Pen = struct {
    on: bool = false,
    id: u64 = 2,
    pressure: f32 = 0,
    tangential: f32 = 0,
    tilt_x: f32 = 0,
    tilt_y: f32 = 0,
    twist: f32 = 0,
};
pub var pen: Pen = .{};

/// SDL's relative mouse mode for `|lock` (the window host; null headless).
pub var lock_hook: ?*const fn (on: bool) void = null;

/// A node that holds a pointer (`|capture`, `|lock`), with its generation.
const Hold = struct {
    node: u32 = NONE,
    gen: u32 = 0,

    fn is(hd: Hold, w: *Walker, h: u32) bool {
        return hd.node == h and hd.live(w);
    }

    fn live(hd: Hold, w: *Walker) bool {
        if (hd.node == NONE or hd.node >= w.tree.nodes.items.len) return false;
        const n = w.tree.node(hd.node);
        return n.live and n.gen == hd.gen;
    }
};

/// What the frame's pre-pass knows of one mouse event (`begin`).
const Meta = struct {
    num: u16,
    /// A press: its click count. A release: the count of its press.
    clicks: u32 = 0,
    /// A release: where its press was (null: the press was not seen).
    from: ?Point = null,
    /// A release of a finger whose long press gave a context menu: no click.
    quiet: bool = false,
    /// The W3C bits of the mouse buttons held after the event.
    held: u8 = 0,
};

/// A long press in progress (a finger, DVUI index `finger`).
const Long = struct { finger: usize, p: Point, ns: i128, fired: bool = false };

const Hov = struct { node: u32, on: bool };

pub const State = struct {
    cap: [FINGERS]Hold = @splat(.{}),
    press: [FINGERS]?Point = @splat(null),
    held: u8 = 0,
    last: struct { p: Point = .{}, b: dvui.enums.Button = .none, ns: i128 = 0, count: u32 = 0 } = .{},
    long: ?Long = null,
    lock: Hold = .{},
    focus: bool = true,
    /// A cancel of every pointer at the next frame (the spec driver's `pointer-cancel`).
    cancel_req: bool = false,
    /// Per frame (cleared by `begin`).
    meta: std.ArrayList(Meta) = .empty,
    taken: std.AutoHashMapUnmanaged(u32, void) = .empty,
    seen: std.AutoHashMapUnmanaged(u32, void) = .empty,
    hovers: std.ArrayList(Hov) = .empty,
    /// The long press fires at this point this frame.
    long_now: ?Point = null,
    /// The fingers released this frame (their capture ends at `end`).
    released: u16 = 0,

    pub fn deinit(s: *State, gpa: std.mem.Allocator) void {
        s.meta.deinit(gpa);
        s.taken.deinit(gpa);
        s.seen.deinit(gpa);
        s.hovers.deinit(gpa);
    }
};

// ---------------------------------------------------------------- the frame

fn fingerOf(b: dvui.enums.Button) usize {
    return b.finger();
}

/// The W3C bit of a mouse button (0 for a finger: a touch is `primary` while down, set apart).
fn w3cBit(b: dvui.enums.Button) u8 {
    return switch (b) {
        .left => 1,
        .right => 2,
        .middle => 4,
        .four => 8,
        .five => 16,
        else => if (b.touch()) 1 else 0,
    };
}

fn metaOf(st: *State, num: u16) ?*Meta {
    for (st.meta.items) |*m| if (m.num == num) return m;
    return null;
}

fn dist(a: Point, b: Point) f32 {
    return @sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
}

/// The scale of physical pixels to CSS px (logical).
fn scale() f32 {
    const s = dvui.currentWindow().data().rectScale().s;
    return if (s > 0) s else 1;
}

/// At the start of a walk: the effects of the last handlers (`ctx.release_pointer!`,
/// `ctx.unlock_pointer!`), a lost OS focus, Escape under a lock, then the pre-pass over the
/// frame's mouse events (click counts, the press of each release, the buttons held, the long
/// press).
pub fn begin(w: *Walker) void {
    const st = &w.ptr;
    st.meta.clearRetainingCapacity();
    st.taken.clearRetainingCapacity();
    st.seen.clearRetainingCapacity();
    st.hovers.clearRetainingCapacity();
    st.long_now = null;
    st.released = 0;
    // Effects of the handlers since the last frame.
    const fx = tasks.takePointerEffects();
    for (fx.release[0..fx.n]) |id| {
        const f = fingerOfId(id) orelse continue;
        st.cap[f] = .{};
        dvui.captureMouseCustom(null, 0, buttonOfFinger(f));
    }
    if (fx.unlock) unlock(w);
    // The window lost the OS focus: every pointer is canceled, the lock ends.
    const main = windows.mainWindow(w.tree);
    const focus = if (main == NONE) true else w.w3.focus.get(main) orelse true;
    if (st.focus and !focus) {
        st.cancel_req = true;
        controls.blur();
    } else if (!st.focus and focus) {
        controls.regain();
    }
    st.focus = focus;
    if (st.cancel_req) {
        st.cancel_req = false;
        cancelAll(w);
    }
    controls.locked = st.lock.node != NONE;
    const now = dvui.frameTimeNS();
    for (dvui.events()) |*e| {
        controls.locked = st.lock.node != NONE;
        controlsEvent(e);
        switch (e.evt) {
            .key => |ke| if (ke.code == .escape and ke.action == .down and st.lock.node != NONE) {
                e.handled = true;
                unlock(w);
            },
            .mouse => |me| {
                const f = fingerOf(me.button);
                var m: Meta = .{ .num = e.num };
                switch (me.action) {
                    .press => {
                        const near = st.last.b == me.button and now - st.last.ns <= DOUBLE_NS and dist(st.last.p, me.p) <= DOUBLE_PX * scale();
                        st.last = .{ .p = me.p, .b = me.button, .ns = now, .count = if (near) st.last.count + 1 else 1 };
                        m.clicks = st.last.count;
                        st.press[f] = me.p;
                        st.held |= w3cBit(me.button);
                        if (me.button.touch()) st.long = .{ .finger = f, .p = me.p, .ns = now };
                    },
                    .release => {
                        m.from = st.press[f];
                        m.clicks = if (st.last.b == me.button) st.last.count else 1;
                        st.press[f] = null;
                        st.held &= ~w3cBit(me.button);
                        if (st.long) |l| if (l.finger == f) {
                            m.quiet = l.fired;
                            st.long = null;
                        };
                        st.released |= @as(u16, 1) << @intCast(f);
                    },
                    .motion => if (st.long) |*l| if (l.finger == f and dist(l.p, me.p) > LONG_PX * scale()) {
                        st.long = null;
                    },
                    else => {},
                }
                m.held = st.held;
                st.meta.append(w.gpa, m) catch oom();
            },
            else => {},
        }
    }
    // Escape may have ended the lock. The walk says again whether a text field has the focus.
    controls.locked = st.lock.node != NONE;
    controls.typing = false;
    controls.surface_walked = false;
    controls.dropTimes();
    if (st.long) |*l| if (!l.fired and now - l.ns >= LONG_NS) {
        l.fired = true;
        st.long_now = l.p;
    };
}

/// One event for core `Controls`: the keys and the primary pointer (the mouse or the first finger).
fn controlsEvent(e: *const dvui.Event) void {
    switch (e.evt) {
        .key => |ke| controls.key(@tagName(ke.code), switch (ke.action) {
            .down => .down,
            .repeat => .repeat,
            .up => .up,
        }),
        .mouse => |me| {
            const s = scale();
            const f = fingerOf(me.button);
            if (me.button.touch() and !controls.fingers_from_host) switch (me.action) {
                .press => controls.finger(@intCast(f), .down, me.p.x, me.p.y),
                .release => controls.finger(@intCast(f), .up, me.p.x, me.p.y),
                .motion => controls.finger(@intCast(f), .move, me.p.x, me.p.y),
                else => {},
            };
            // The mouse and the first finger are the primary pointer.
            if (f > 1) return;
            switch (me.action) {
                .motion => |dp| {
                    controls.raw(dp.x / s, dp.y / s);
                    controls.move(me.p.x, me.p.y, s);
                },
                .press, .release => {
                    controls.move(me.p.x, me.p.y, s);
                    controls.button(w3cBit(me.button), me.action == .press, me.p.x, me.p.y);
                    if (me.action == .release and me.button.touch()) controls.leave();
                },
                // A notch of DVUI's wheel is `dvui.scroll_speed`, and one of a browser is 100 CSS px.
                .wheel_x => |v| {
                    const notches = -v / dvui.scroll_speed;
                    controls.wheel(100 * notches, 0, notches, 0, me.p.x, me.p.y);
                },
                .wheel_y => |v| {
                    const notches = -v / dvui.scroll_speed;
                    if (me.mod.control()) {
                        // The web's Control with the wheel: a scale of exp(-dy / 100).
                        controls.zoom(-notches / std.math.ln2, me.p.x, me.p.y);
                    } else controls.wheel(0, 100 * notches, 0, notches, me.p.x, me.p.y);
                },
                .pinch_update => |v| if (v > 0) controls.zoom(std.math.log2(v), me.p.x, me.p.y),
                else => {},
            }
        },
        else => {},
    }
}

/// After the walk: the captures of the fingers released this frame end; a capture whose node
/// was not walked (removed, hidden) ends with `pointercancel` (G7); the hover records go first;
/// a held finger asks for the frame of its long press.
pub fn end(w: *Walker) void {
    const st = &w.ptr;
    controls.locked = st.lock.node != NONE;
    for (&st.cap, 0..) |*c, f| {
        if (c.node == NONE) continue;
        if (st.released & (@as(u16, 1) << @intCast(f)) != 0) {
            c.* = .{};
            continue;
        }
        if (st.seen.contains(c.node)) continue;
        const was = c.*;
        c.* = .{};
        if (was.live(w)) w.push(was.node, "pointercancel", cancelWire(w, was.node, f));
    }
    if (st.lock.node != NONE and !st.lock.live(w)) {
        st.lock = .{};
        if (lock_hook) |hk| hk(false);
    }
    // Hover first: the leaves innermost first, then the enters outermost first.
    if (st.hovers.items.len > 0) {
        var front: std.ArrayList(walk_mod.Record) = .empty;
        defer front.deinit(w.gpa);
        const mark = w.queue.items.len;
        for (st.hovers.items) |hv| if (!hv.on) w.push(hv.node, "hover", "false");
        var i = st.hovers.items.len;
        while (i > 0) : (i -= 1) {
            const hv = st.hovers.items[i - 1];
            if (hv.on) w.push(hv.node, "hover", "true");
        }
        front.appendSlice(w.gpa, w.queue.items[mark..]) catch oom();
        w.queue.shrinkRetainingCapacity(mark);
        w.queue.insertSlice(w.gpa, 0, front.items) catch oom();
    }
    if (st.long) |l| if (!l.fired) {
        const left = LONG_NS - (dvui.frameTimeNS() - l.ns);
        dvui.timer(dvui.currentWindow().data().id.update("boink_long_press"), @intCast(@max(1, @divTrunc(left, 1000))));
    };
}

/// A container's or a button's hover changed: its record goes first in the frame's records,
/// in the order of the hover chain (`end`). False when the last pointer is a finger: a touch
/// has no hover, so the node keeps its hover state.
pub fn hover(w: *Walker, h: u32, on: bool) bool {
    if (dvui.currentWindow().pointer_last.touch()) return false;
    if (w.tree.handlerOf(h, "hover") != null) w.ptr.hovers.append(w.gpa, .{ .node = h, .on = on }) catch oom();
    return true;
}

/// Cancel every pointer (the window lost the OS focus; the spec driver's `pointer-cancel`): a
/// captured pointer ends with `pointercancel` on its node, the presses are forgotten (no click),
/// the lock ends.
fn cancelAll(w: *Walker) void {
    const st = &w.ptr;
    for (&st.cap, 0..) |*c, f| {
        if (c.node == NONE) continue;
        const was = c.*;
        c.* = .{};
        if (was.live(w)) w.push(was.node, "pointercancel", cancelWire(w, was.node, f));
    }
    dvui.captureMouseCustom(null, 0, null);
    st.press = @splat(null);
    st.held = 0;
    st.long = null;
    unlock(w);
}

/// The spec driver's `pointer-cancel`: every pointer is canceled at the next frame.
pub fn requestCancel(w: *Walker) void {
    w.ptr.cancel_req = true;
}

/// The spec driver's `long-press :ms N`: the finger held down has been down for `ms`.
pub fn heldFor(w: *Walker, ms: u64) void {
    if (w.ptr.long) |*l| l.ns = dvui.frameTimeNS() - @as(i128, ms) * std.time.ns_per_ms;
}

fn unlock(w: *Walker) void {
    const st = &w.ptr;
    const was = st.lock;
    if (was.node == NONE) return;
    st.lock = .{};
    if (lock_hook) |hk| hk(false);
    if (was.live(w)) w.push(was.node, "lock", "false");
}

fn fingerOfId(id: u64) ?usize {
    if (id == 1 or id == pen.id) return 0;
    if (id >= 3 and id < 3 + FINGERS - 1) return @intCast(id - 3 + 1);
    return null;
}

fn buttonOfFinger(f: usize) dvui.enums.Button {
    return if (f == 0) .left else @fromBackingInt(@intCast(@backingInt(dvui.enums.Button.touch0) + f - 1));
}

// ---------------------------------------------------------------- the wire

const Data = struct {
    x: f32 = 0,
    y: f32 = 0,
    lx: f32 = 0,
    ly: f32 = 0,
    lw: f32 = 0,
    lh: f32 = 0,
    mx: f32 = 0,
    my: f32 = 0,
    b: u8 = 0,
    bs: u8 = 0,
    f: u8 = 0,
    k: u8 = 0,
    id: u64 = 1,
    cl: u32 = 0,
    t: i64 = 0,
    p: f32 = 0,
    tp: f32 = 0,
    tx: f32 = 0,
    ty: f32 = 0,
    tw: f32 = 0,
    cw: f32 = 1,
    ch: f32 = 1,
};

const Sample = struct { x: f32, y: f32, lx: f32, ly: f32, p: f32, t: i64 };

fn c100(v: f32) i64 {
    return @intFromFloat(@round(v * 100));
}

fn c1000(v: f32) i64 {
    return @intFromFloat(@round(v * 1000));
}

fn wire(a: std.mem.Allocator, d: Data, samples: ?[]const Sample) []const u8 {
    var o: std.ArrayList(u8) = .empty;
    o.print(a, "{d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d}", .{
        c100(d.x),   c100(d.y),  c100(d.lx), c100(d.ly), c100(d.lw), c100(d.lh), c100(d.mx), c100(d.my),
        d.b,         d.bs,       d.f,        d.k,        d.id,       d.cl,       d.t,        c1000(d.p),
        c1000(d.tp), c100(d.tx), c100(d.ty), c100(d.tw), c100(d.cw), c100(d.ch),
    }) catch oom();
    if (samples) |ss| {
        o.append(a, ';') catch oom();
        for (ss, 0..) |s, i| {
            if (i > 0) o.append(a, ' ') catch oom();
            o.print(a, "{d} {d} {d} {d} {d} {d}", .{ c100(s.x), c100(s.y), c100(s.lx), c100(s.ly), c1000(s.p), s.t }) catch oom();
        }
        o.append(a, '|') catch oom();
    }
    return o.items;
}

/// The modifier bits of the wire (`Input.mods_of`): `primary` is Command on Apple, Control
/// elsewhere; `secondary` the other one.
fn modBits(m: dvui.enums.Mod) u8 {
    const apple = builtin.os.tag.isDarwin();
    const primary = if (apple) m.command() else m.control();
    const secondary = if (apple) m.control() else m.command();
    return (if (primary) @as(u8, 1) else 0) | (if (m.shift()) @as(u8, 2) else 0) | (if (m.alt()) @as(u8, 4) else 0) | (if (secondary) @as(u8, 8) else 0);
}

/// The wire's `B` (the W3C button + 1) of a DVUI button: 1 primary, 2 middle, 3 secondary, 4
/// back, 5 forward; a finger is primary.
fn wireButton(b: dvui.enums.Button) u8 {
    return switch (b) {
        .left => 1,
        .middle => 2,
        .right => 3,
        .four => 4,
        .five => 5,
        else => if (b.touch()) 1 else 0,
    };
}

const Box = struct { r: dvui.Rect.Physical, s: f32 };

/// The fields every event of `me` shares, at node box `box`.
fn base(w: *Walker, box: Box, me: dvui.Event.Mouse, held: u8) Data {
    const s = box.s;
    const touch = me.button.touch();
    const is_pen = !touch and pen.on;
    const lx = if (mutant(.local_of_window)) me.p.x else me.p.x - box.r.x;
    const ly = if (mutant(.local_of_window)) me.p.y else me.p.y - box.r.y;
    _ = w;
    return .{
        .x = me.p.x / s,
        .y = me.p.y / s,
        .lx = lx / s,
        .ly = ly / s,
        .lw = box.r.w / s,
        .lh = box.r.h / s,
        .bs = held,
        .f = modBits(me.mod) | 16,
        .k = if (touch) 2 else if (is_pen) 1 else 0,
        .id = if (touch) 3 + @as(u64, fingerOf(me.button)) - 1 else if (is_pen) pen.id else 1,
        .t = @intCast(@divTrunc(dvui.frameTimeNS(), 1000)),
        .p = if (is_pen) pen.pressure else if (held != 0) 0.5 else 0,
        .tp = if (is_pen) pen.tangential else 0,
        .tx = if (is_pen) pen.tilt_x else 0,
        .ty = if (is_pen) pen.tilt_y else 0,
        .tw = if (is_pen) pen.twist else 0,
    };
}

fn cancelWire(w: *Walker, h: u32, f: usize) []const u8 {
    const kind: u8 = if (f == 0) (if (pen.on) 1 else 0) else 2;
    _ = h;
    return wire(w.arena.allocator(), .{
        .f = 16,
        .k = kind,
        .id = if (f == 0) (if (pen.on) pen.id else 1) else 3 + @as(u64, f) - 1,
        .t = @intCast(@divTrunc(dvui.frameTimeNS(), 1000)),
    }, null);
}

/// The dispatch log's text of a pointer record (`Record.line`): the local point and the
/// button, not the whole wire (whose time differs from run to run). A click logs no text,
/// as before EV8.
fn shown(w: *Walker, d: Data) []const u8 {
    return std.fmt.allocPrint(w.arena.allocator(), "{d:.1} {d:.1} {d}", .{ d.lx, d.ly, d.b }) catch oom();
}

// ---------------------------------------------------------------- a node

/// The pointer events this node has a handler of (bits of `Ev`).
fn listens(w: *Walker, h: u32) u16 {
    var m: u16 = 0;
    for (w.tree.node(h).handlers.items) |hd| {
        for (names, 0..) |nm, i| if (eq(u8, hd.event, nm)) {
            m |= @as(u16, 1) << @intCast(i);
        };
    }
    return m;
}

fn ptrFlags(w: *Walker, h: u32, e: Ev) tree_mod.PointerFlags {
    const hd = w.tree.handlerOf(h, names[@backingInt(e)]) orelse return .{};
    return hd.ptr;
}

fn take(st: *State, w: *Walker, num: u16, e: Ev) bool {
    const k = @as(u32, num) << 4 | @backingInt(e);
    const gop = st.taken.getOrPut(w.gpa, k) catch oom();
    return !gop.found_existing;
}

fn isTaken(st: *State, num: u16, e: Ev) bool {
    return st.taken.contains(@as(u32, num) << 4 | @backingInt(e));
}

/// The kinds whose widget clicks by DVUI's rule (`widgetClick`), not by `node`.
fn ownClick(k: tree_mod.Kind) bool {
    return switch (k) {
        .button, .menu_item, .text_link => true,
        else => false,
    };
}

/// The moves of a frame for one node, sent as one `pointermove` (`flush`).
const Moves = struct {
    last: ?Data = null,
    mx: f32 = 0,
    my: f32 = 0,
    samples: std.ArrayList(Sample) = .empty,
};

/// The wheel of a frame for one node.
const Wheel = struct { on: bool = false, x: f32 = 0, y: f32 = 0, dx: f32 = 0, dy: f32 = 0, zoom: bool = false, f: u8 = 0 };

fn flush(w: *Walker, h: u32, mv: *Moves, wh: *Wheel) void {
    const a = w.arena.allocator();
    if (mv.last) |last| {
        var d = last;
        d.mx = mv.mx;
        d.my = mv.my;
        const with = ptrFlags(w, h, .move).samples;
        const ss: ?[]const Sample = if (!with) null else if (mutant(.samples_last_only)) mv.samples.items[mv.samples.items.len - 1 ..] else mv.samples.items;
        w.pushShown(h, "pointermove", wire(a, d, ss), shown(w, d));
        mv.* = .{};
    }
    if (wh.on) {
        const d = std.fmt.allocPrint(a, "{d} {d} {d} {d} 0 {d} {d}", .{ c100(wh.x), c100(wh.y), c100(wh.dx), c100(wh.dy), @intFromBool(wh.zoom), wh.f }) catch oom();
        w.pushShown(h, "wheel", d, std.fmt.allocPrint(a, "{d:.1} {d:.1}{s}", .{ wh.dx, wh.dy, if (wh.zoom) " zoom" else "" }) catch oom());
        wh.* = .{};
    }
}

/// The pointer events of the frame at node `h` (after its subtree), whose widget is at `rect`
/// (physical, this frame) with id `wid`.
pub fn node(w: *Walker, h: u32, rect: dvui.Rect.Physical, wid: dvui.Id) void {
    const st = &w.ptr;
    const L = listens(w, h);
    if (L == 0) return;
    st.seen.put(w.gpa, h, {}) catch oom();
    const n = w.tree.node(h);
    if (w.leaving or n.flags.disabled) return;
    const box: Box = .{ .r = rect, .s = scale() };
    const hit = rect.intersect(dvui.clipGet());
    const sub = dvui.subwindowCurrentId();
    const a = w.arena.allocator();
    const own_click = ownClick(n.kind);
    var mv: Moves = .{};
    var wh: Wheel = .{};
    // The long press of a finger: a context menu at the innermost node with a handler.
    if (st.long_now) |p| if (L & bit(.menu) != 0 and hit.contains(p) and take(st, w, 0xFFFF, .menu)) {
        var d = base(w, box, .{ .action = .press, .button = .touch0, .mod = .none, .p = p, .floating_win = sub }, 0);
        d.id = if (st.long) |l| 3 + @as(u64, l.finger) - 1 else 3;
        d.b = 0;
        w.pushShown(h, "contextmenu", wire(a, d, null), shown(w, d));
    };
    for (dvui.events()) |*e| {
        const me = switch (e.evt) {
            .mouse => |m| m,
            else => continue,
        };
        const f = fingerOf(me.button);
        const meta = metaOf(st, e.num);
        const held = if (meta) |m| m.held else st.held;
        const locked = st.lock.node != NONE and f == 0;
        const captured = !mutant(.capture_ignored) and st.cap[f].node != NONE;
        const over = me.floating_win == sub and hit.contains(me.p);
        const mine = if (locked) st.lock.is(w, h) else if (captured) st.cap[f].is(w, h) else over;
        switch (me.action) {
            .motion => |dp| {
                if (!mine or L & bit(.move) == 0 or isTaken(st, e.num, .move)) continue;
                _ = take(st, w, e.num, .move);
                if (wh.on) flush(w, h, &mv, &wh);
                const d = base(w, box, me, held);
                mv.last = d;
                mv.mx += dp.x / box.s;
                mv.my += dp.y / box.s;
                mv.samples.append(a, .{ .x = d.x, .y = d.y, .lx = d.lx, .ly = d.ly, .p = d.p, .t = d.t }) catch oom();
            },
            .press => {
                if (!mine) continue;
                flush(w, h, &mv, &wh);
                var d = base(w, box, me, held);
                d.b = wireButton(me.button);
                if (L & bit(.down) != 0 and take(st, w, e.num, .down)) {
                    w.pushShown(h, "pointerdown", wire(a, d, null), shown(w, d));
                    const flags = ptrFlags(w, h, .down);
                    if (flags.capture and !mutant(.capture_ignored)) {
                        st.cap[f] = .{ .node = h, .gen = n.gen };
                        dvui.captureMouseCustom(.{ .id = wid, .rect = rect, .subwindow_id = sub }, e.num, me.button);
                    }
                    if (flags.lock and !me.button.touch() and st.lock.node == NONE) {
                        st.lock = .{ .node = h, .gen = n.gen };
                        if (lock_hook) |hk| hk(true);
                        if (L & bit(.lock) != 0) w.push(h, "lock", "true");
                    }
                }
                // A right press opens the context menu (after its `pointerdown`).
                if (me.button == .right and L & bit(.menu) != 0 and take(st, w, e.num, .menu)) {
                    d.p = 0;
                    w.pushShown(h, "contextmenu", wire(a, d, null), shown(w, d));
                }
            },
            .release => {
                if (!mine) continue;
                flush(w, h, &mv, &wh);
                var d = base(w, box, me, held);
                d.b = wireButton(me.button);
                d.p = 0;
                if (L & bit(.up) != 0 and take(st, w, e.num, .up)) {
                    w.pushShown(h, "pointerup", wire(a, d, null), shown(w, d));
                }
                if (captured and st.cap[f].is(w, h)) dvui.captureMouseCustom(null, e.num, me.button);
                // A click: the press and the release on this node.
                const m = meta orelse continue;
                if (m.quiet or own_click) continue;
                const from = m.from orelse continue;
                const pressed_here = (captured and st.cap[f].is(w, h)) or (hit.contains(from) and over);
                if (!pressed_here) continue;
                const cls: Ev = if (me.button == .left or me.button.touch()) .click else .aux;
                if (L & bit(cls) == 0 or !take(st, w, e.num, cls)) continue;
                d.cl = m.clicks;
                const rec = names[@backingInt(cls)];
                // A click logs as before EV8 (no text): the dispatch goldens keep their lines.
                const log = if (cls == .click) "" else shown(w, d);
                if (cls == .click and mutant(.click_before_change)) {
                    const mark = w.queue.items.len;
                    w.pushShown(h, rec, wire(a, d, null), log);
                    if (w.queue.items.len > mark) {
                        const r = w.queue.pop().?;
                        w.queue.insert(w.gpa, 0, r) catch oom();
                    }
                } else w.pushShown(h, rec, wire(a, d, null), log);
            },
            .wheel_x, .wheel_y, .pinch_update => {
                if (!over or L & bit(.wheel) == 0 or isTaken(st, e.num, .wheel)) continue;
                _ = take(st, w, e.num, .wheel);
                if (mv.last != null) flush(w, h, &mv, &wh);
                e.handled = true;
                wh.on = true;
                wh.x = me.p.x / box.s;
                wh.y = me.p.y / box.s;
                wh.f = modBits(me.mod);
                switch (me.action) {
                    .wheel_x => |v| wh.dx -= v,
                    .wheel_y => |v| wh.dy -= v,
                    // A pinch: apart (> 1) is a zoom in, as Control with the wheel turned up.
                    .pinch_update => |v| {
                        wh.dy += (1 - v) * 100;
                        wh.zoom = true;
                    },
                    else => {},
                }
                if (me.mod.control()) wh.zoom = true;
            },
            else => {},
        }
    }
    flush(w, h, &mv, &wh);
}

/// A click by a widget's own rule (a button, a menu item, a link) at its rect `rect`: from the
/// mouse or a finger when a release of this frame is in the rect (its click count), else from
/// a key (`Keyboard`, the point the rect's centre). The release's click is taken: no node around
/// the widget clicks from it.
pub fn widgetClick(w: *Walker, h: u32, rect: ?dvui.Rect.Physical) void {
    const st = &w.ptr;
    const a = w.arena.allocator();
    const box: Box = .{ .r = rect orelse .{}, .s = scale() };
    for (dvui.events()) |*e| {
        const me = switch (e.evt) {
            .mouse => |m| m,
            else => continue,
        };
        if (me.action != .release or !(me.button == .left or me.button.touch())) continue;
        if (rect) |r| if (!r.contains(me.p)) continue;
        if (!take(st, w, e.num, .click)) continue;
        var d = base(w, box, me, if (metaOf(st, e.num)) |m| m.held else st.held);
        d.b = 1;
        d.cl = if (metaOf(st, e.num)) |m| m.clicks else 1;
        w.pushShown(h, "click", wire(a, d, null), "");
        return;
    }
    keyClick(w, h, rect);
}

/// A click from a key (Space or Enter on a focused button or container): kind `Keyboard`, the
/// point the centre of `rect`.
pub fn keyClick(w: *Walker, h: u32, rect: ?dvui.Rect.Physical) void {
    const s = scale();
    const r = rect orelse dvui.Rect.Physical{};
    const d: Data = .{
        .x = (r.x + r.w / 2) / s,
        .y = (r.y + r.h / 2) / s,
        .lx = r.w / 2 / s,
        .ly = r.h / 2 / s,
        .lw = r.w / s,
        .lh = r.h / s,
        .b = 1,
        .f = modBits(dvui.currentWindow().modifiers) | 16,
        .k = 3,
        .cl = 1,
        .t = @intCast(@divTrunc(dvui.frameTimeNS(), 1000)),
    };
    w.pushShown(h, "click", wire(w.arena.allocator(), d, null), "");
}

fn oom() noreturn {
    @panic("pointer: out of memory");
}

test "the wire of a pointer event: hundredths, thousandths, samples" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("1234 -50 100 200 3000 4000 0 0 1 1 17 0 1 2 1500000 500 0 0 0 0 100 100", wire(a, .{ .x = 12.34, .y = -0.5, .lx = 1, .ly = 2, .lw = 30, .lh = 40, .b = 1, .bs = 1, .f = 17, .cl = 2, .t = 1500000, .p = 0.5 }, null));
    try std.testing.expectEqualStrings("0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 0 100 100;100 200 300 400 500 7 150 250 350 450 0 8|", wire(a, .{}, &.{ .{ .x = 1, .y = 2, .lx = 3, .ly = 4, .p = 0.5, .t = 7 }, .{ .x = 1.5, .y = 2.5, .lx = 3.5, .ly = 4.5, .p = 0, .t = 8 } }));
    try std.testing.expectEqual(@as(u8, 3), wireButton(.right));
    try std.testing.expectEqual(@as(u8, 2), wireButton(.middle));
    try std.testing.expectEqual(@as(u8, 1), wireButton(.touch3));
}
