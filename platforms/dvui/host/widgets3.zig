//! Desktop: subscriptions, widgets 3 (docs/gpu/DESIGN.md, "Desktop: subscriptions,
//! widgets 3"). `walk.zig` hands the new kinds here and calls `beginWalk`/`afterWalk`.
//!
//! - **Window subscriptions** (`afterWalk`): `on_resize` (`resize`, `w\th` logical px),
//!   `on_window_focus` (`focus`, `true|false`: the OS input focus of the node's window,
//!   set by the host each frame, `setFocus`), `on_appearance` (`appearance`,
//!   `light|dark\t0|1\tscale`: the scheme, reduced motion and the window's scale). Each
//!   gets its value once when it mounts, then on every change (the last value sent is
//!   kept per subscription and node generation), in the frame that sees the change: a
//!   resize, a focus change and a scale change are SDL events, so they wake the loop.
//!   `on_quit` (`quit`, `system|window`): `quitSubs`, called by the window loop when it
//!   is about to end (an SDL quit: SIGTERM, SIGINT, the session; or the main window
//!   closed without `on_close`); the model's write is applied, then the usual exit runs.
//! - **Transitions** (`transition(ms)`, `color`/`blendOptions`): a node's fill, text and
//!   border colors and its opacity move from what is drawn to their new value (a
//!   hover, a press, a focus, a model change) over `ms`, ease-out. A frame is asked
//!   for (`dvui.refresh`) only while one runs, so idle stays 0 frames. Reduced motion
//!   (`BOINK_REDUCED_MOTION=1`, the driver's `motion reduce`) makes every transition and
//!   enter animation instant (`dvui.reduce_motion` too). The clock is DVUI's frame time:
//!   the testing backend's frames are 100 ms apart, so scripts are deterministic.
//! - **Tween plays** (E8, `dvui.Tween`; the player is `tween.zig`, owned by the tree): `tick`
//!   moves the player to DVUI's frame time before each walk (100 ms a frame on the testing
//!   backend). While a play runs, it counts in `running` and asks for the next frame as a
//!   transition does, so idle stays 0 frames. A node with a `data-boink-*` attribute is
//!   drawn in a `TweenBox` (`tweenOpen`, `tweenClose`), always, so the DVUI ids of its
//!   widget do not change when a play starts (R4): the node's layout options (rect, expand,
//!   gravity, margin) go to the box, the widget fills it. The box moves by the play's `dx`,
//!   `dy` before it registers (paint only: its min size and so the siblings stay); with
//!   `height`, `width` below 1 it reports that fraction of its min size to its parent and
//!   clips (as `AnimateWidget`'s `vertical`; in a Taffy-placed box only the clip, see E8 notes).
//!   FLIP (E8e): the box of a `Flags.flip` node gives the tree its new place before the
//!   offset (`Tree.flipTo`: a move kept by the engine's `flip` starts its play now, so the
//!   first frame draws the item at its old place) and the place it is drawn at after it
//!   (`Tree.placed`), in logical px of the window.
//! - **animate** (`Dvui.animate(Fade|Vertical|Horizontal, ms, ..)`): DVUI's
//!   `AnimateWidget` around the children, played when the node mounts. `expander` and
//!   `dialog` with `transition(ms)`: the body grows in, the dialog fades in.
//! - **tree_view**: rows (`tree_row`: depth, branch, key) of a flat keyed list; a row
//!   under a collapsed branch is hidden (`Flags.hidden`: not walked, and not an item of
//!   the culled list, so a 100k-row tree is culled like a list). Expansion is host state
//!   unless `expanded_of`; a toggle is an `expand` record (`key\ttrue|false`); a click on
//!   a row is a `change` record with its key (`on_pick`), the selected row (`selected_of`)
//!   is drawn in the `selection` color.
//! - **color_picker** (DVUI's picker, hue kept in host state), **range** (two knobs; the
//!   value cell `lo hi`, a `change` record `lo\thi`), **toggle** (a switch whose knob
//!   slides, `checked`/`change` as a checkbox).
//! - **flow justify** End, Between, Evenly (`flowJustify`): lines from last frame's
//!   min widths, the free space of each line given out by the host.
//! - **tables**: column widths dragged at the header's handles (host state, or the model's
//!   `col_widths` with a `colresize` record), per-column x alignment (`col_align`).
const std = @import("std");
const dvui = @import("dvui");
const tree_mod = @import("tree.zig");
const props = @import("props.zig");
const walk_mod = @import("walk.zig");
const cull = @import("cull.zig");
const widgets = @import("widgets.zig");
const windows_mod = @import("windows.zig");

const Walker = walk_mod.Walker;
const Ctx = walk_mod.Ctx;
const Node = tree_mod.Node;
const NONE = tree_mod.NONE;
const Allocator = std.mem.Allocator;

fn oom() noreturn {
    @panic("widgets3: out of memory");
}

fn Slot(comptime T: type) type {
    return struct { gen: u32, v: T };
}

/// One running or finished transition of a node's color slot.
const Anim = struct {
    gen: u32,
    from: dvui.Color,
    to: dvui.Color,
    cur: dvui.Color,
    t0: i128,
    /// The target is "no color" (a fade to transparent, then none).
    none: bool = false,
};

const TreeState = struct {
    gen: u32,
    /// Expanded keys (host-owned expansion), gpa-owned.
    open: std.StringHashMapUnmanaged(void) = .empty,
    /// Bumped by every host expansion change.
    version: u64 = 0,
    seen_version: u64 = std.math.maxInt(u64),
    seen_epoch: u64 = std.math.maxInt(u64),
    seen_expanded: std.ArrayList(u8) = .empty,

    fn deinit(t: *TreeState, gpa: Allocator) void {
        var it = t.open.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        t.open.deinit(gpa);
        t.seen_expanded.deinit(gpa);
    }
};

/// The last value sent to a window subscription: the node's generation and a hash.
const Sent = struct { gen: u32, hash: u64 };

pub const State = struct {
    anims: std.AutoHashMapUnmanaged(u64, Anim) = .empty,
    /// Transitions and enter animations that ran (unfinished) in the last walk.
    running: u32 = 0,
    /// Every transition frame so far (tests: `expect animating`).
    anim_frames: u64 = 0,
    trees: std.AutoHashMapUnmanaged(u32, *TreeState) = .empty,
    hsv: std.AutoHashMapUnmanaged(u32, Slot(dvui.Color.HSV)) = .empty,
    /// A range's knob the user moved last (0 or 1).
    knob: std.AutoHashMapUnmanaged(u32, Slot(u8)) = .empty,
    /// The column border being dragged: its table and column, the width and the
    /// pointer's x at the press.
    col_drag: struct { table: u32 = NONE, k: usize = 0, w0: f32 = 0, x0: f32 = 0 } = .{},
    /// The width of each child of a justified flow, last frame (logical px).
    flow_w: std.AutoHashMapUnmanaged(u32, Slot(f32)) = .empty,
    /// Host-owned table column widths (0: as sized), by table node.
    colw: std.AutoHashMapUnmanaged(u32, Slot(std.ArrayList(f32))) = .empty,
    sent: std.AutoHashMapUnmanaged(tree_mod.SubKey, Sent) = .empty,
    /// The OS input focus of each window node (set by the host; the main window
    /// counts as focused until the host says otherwise).
    focus: std.AutoHashMapUnmanaged(u32, bool) = .empty,
    /// Reduced motion (set by the host before each walk).
    reduced_motion: bool = false,
    /// The tree view being walked (its rows look it up).
    cur_tree: u32 = NONE,
    /// `walkContainer`/`walkButton` blend their colors after their state colors.
    defer_blend: bool = false,
    walks: u32 = 0,

    pub fn deinit(s: *State, gpa: Allocator) void {
        s.anims.deinit(gpa);
        var it = s.trees.valueIterator();
        while (it.next()) |t| {
            t.*.deinit(gpa);
            gpa.destroy(t.*);
        }
        s.trees.deinit(gpa);
        s.hsv.deinit(gpa);
        s.knob.deinit(gpa);
        var ct = s.colw.valueIterator();
        while (ct.next()) |c| c.v.deinit(gpa);
        s.colw.deinit(gpa);
        s.sent.deinit(gpa);
        s.focus.deinit(gpa);
        s.flow_w.deinit(gpa);
    }
};

/// The OS focus of window node `win` changed (the host, once per frame).
pub fn setFocus(w: *Walker, win: u32, on: bool) void {
    if (win == NONE) return;
    w.w3.focus.put(w.gpa, win, on) catch oom();
}

pub fn beginWalk(w: *Walker) void {
    dvui.reduce_motion = w.w3.reduced_motion;
    w.w3.running = 0;
    // E8: the tween plays (moved to this frame's time by `tick`) ask for the next frame.
    const plays = w.tree.tween.running();
    if (plays > 0) {
        w.w3.running += @intCast(plays);
        nextFrame();
    }
    w.w3.walks +%= 1;
    // Now and then: the transitions of nodes that are gone.
    if (w.w3.walks % 256 == 0 and w.w3.anims.count() > 0) {
        var dead: std.ArrayList(u64) = .empty;
        defer dead.deinit(w.gpa);
        var it = w.w3.anims.iterator();
        while (it.next()) |e| {
            const h: u32 = @intCast(e.key_ptr.* >> 2);
            if (h >= w.tree.nodes.items.len or !w.tree.node(h).live or w.tree.node(h).gen != e.value_ptr.gen) dead.append(w.gpa, e.key_ptr.*) catch oom();
        }
        for (dead.items) |k| _ = w.w3.anims.remove(k);
    }
}

pub fn afterWalk(w: *Walker) void {
    if (w.w3.running > 0) w.w3.anim_frames += 1;
    windowSubs(w);
}

// ---------------------------------------------------------------- transitions

fn ease(t: f32) f32 {
    const u = 1 - t;
    return 1 - u * u * u;
}

fn sameColor(a: dvui.Color, b: dvui.Color) bool {
    return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a;
}

/// Ask for a frame in 16 ms (a DVUI timer, not a refresh: the window loop draws the
/// next transition frame at about 60 per second, and the testing driver's `settle`
/// stops with the transition running, so a script can look at it half way and step
/// it with `frames N`).
fn nextFrame() void {
    dvui.timer(dvui.currentWindow().data().id.update("boink_transitions"), 16_000);
}

/// The color of slot `slot` (0 fill, 1 text, 2 border, 3 opacity) of node `h` this
/// frame: `target` (null: none), reached over the node's `transition`.
pub fn color(w: *Walker, h: u32, slot: u2, target: ?dvui.Color) ?dvui.Color {
    const n = w.tree.node(h);
    const ms = n.style.transition;
    const key = (@as(u64, h) << 2) | slot;
    if (ms <= 0) return target;
    const now = dvui.frameTimeNS();
    const gop = w.w3.anims.getOrPut(w.gpa, key) catch oom();
    if (!gop.found_existing or gop.value_ptr.gen != n.gen) {
        const c = target orelse {
            _ = w.w3.anims.remove(key);
            return null;
        };
        // Nothing to move from: at rest (its start long past).
        gop.value_ptr.* = .{ .gen = n.gen, .from = c, .to = c, .cur = c, .t0 = now - 1000 * std.time.ns_per_s };
        return target;
    }
    const a = gop.value_ptr;
    const want = target orelse a.to.opacity(0);
    if (!sameColor(want, a.to) or (target == null) != a.none) {
        a.from = a.cur;
        a.to = want;
        a.t0 = now;
        a.none = target == null;
    }
    const dur: f32 = if (w.w3.reduced_motion) 0 else ms * std.time.ns_per_ms;
    const el: f32 = @floatFromInt(@max(0, now - a.t0));
    const f: f32 = if (dur <= 0) 1 else std.math.clamp(el / dur, 0, 1);
    a.cur = if (f >= 1) a.to else a.from.lerp(a.to, ease(f));
    if (f < 1) {
        w.w3.running += 1;
        nextFrame();
    }
    if (f >= 1 and a.none) return null;
    return a.cur;
}

/// The node's opacity (0 to 100) this frame, through its transition.
pub fn opacity(w: *Walker, h: u32, target: f32) f32 {
    if (w.tree.node(h).style.transition <= 0) return target;
    const a: u8 = @intFromFloat(std.math.clamp(target * 2.55, 0, 255));
    const c = color(w, h, 3, .{ .r = 0, .g = 0, .b = 0, .a = a }) orelse return target;
    if (c.a == a) return target;
    return @as(f32, @floatFromInt(c.a)) / 2.55;
}

/// The fill, text and border colors of `o` through the node's transition.
pub fn blendOptions(w: *Walker, h: u32, o: *dvui.Options) void {
    if (w.tree.node(h).style.transition <= 0) return;
    const fill: ?dvui.Color = if (o.background orelse false) o.color(.fill).toColor() else null;
    if (color(w, h, 0, fill)) |c| {
        o.color_fill = .{ .color = c };
        o.background = true;
    }
    if (color(w, h, 1, o.color(.text).toColor())) |c| o.color_text = .{ .color = c };
    if (o.border != null) {
        if (color(w, h, 2, o.color(.border).toColor())) |c| o.color_border = .{ .color = c };
    }
}

/// A button's colors after `processEvents`: the fill and text of its state (press,
/// hover, none) through the transition, set on every state so DVUI draws them.
pub fn blendButton(w: *Walker, h: u32, d: *dvui.WidgetData, hovered: bool, pressed: bool) void {
    if (w.tree.node(h).style.transition <= 0) return;
    const o = &d.options;
    const tf = (if (pressed) o.color(.fill_press) else if (hovered) o.color(.fill_hover) else o.color(.fill)).toColor();
    const tt = (if (pressed) o.color(.text_press) else if (hovered) o.color(.text_hover) else o.color(.text)).toColor();
    if (color(w, h, 0, tf)) |c| {
        o.color_fill = .{ .color = c };
        o.color_fill_hover = .{ .color = c };
        o.color_fill_press = .{ .color = c };
    }
    if (color(w, h, 1, tt)) |c| {
        o.color_text = .{ .color = c };
        o.color_text_hover = .{ .color = c };
        o.color_text_press = .{ .color = c };
    }
    if (o.border != null) {
        if (color(w, h, 2, o.color(.border).toColor())) |c| o.color_border = .{ .color = c };
    }
}

/// Microseconds of an enter animation of node `h` (its `transition`, else `dflt` ms).
fn enterMicros(w: *Walker, h: u32, dflt: f32) i32 {
    const ms = w.tree.node(h).style.transition;
    return @intFromFloat((if (ms > 0) ms else dflt) * 1000);
}

/// Begin an enter animation around a body (`expander`, `dialog`): null when the node
/// has no `transition`.
pub fn enterBegin(w: *Walker, h: u32, kind: dvui.AnimateWidget.Kind) ?*dvui.AnimateWidget {
    if (w.tree.node(h).style.transition <= 0) return null;
    const aw = w.arena.allocator().create(dvui.AnimateWidget) catch oom();
    aw.init(@src(), .{ .kind = kind, .duration = enterMicros(w, h, 200), .easing = dvui.easing.outCubic }, .{ .id_extra = h, .expand = .horizontal, .margin = .{}, .padding = .{} });
    if (aw.val) |v| if (v < 1) {
        w.w3.running += 1;
    };
    return aw;
}

pub fn enterEnd(aw: ?*dvui.AnimateWidget) void {
    if (aw) |a| a.deinit();
}

fn animate(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const o = w.options(h, ctx);
    const kind: dvui.AnimateWidget.Kind = switch (n.style.motion) {
        .fade => .alpha,
        .vertical => .vertical,
        .horizontal => .horizontal,
    };
    var aw: dvui.AnimateWidget = undefined;
    aw.init(@src(), .{ .kind = kind, .duration = enterMicros(w, h, 200), .easing = dvui.easing.outCubic }, o);
    if (aw.val) |v| if (v < 1) {
        w.w3.running += 1;
    };
    var b: dvui.BoxWidget = undefined;
    b.init(@src(), .{ .dir = .vertical }, .{ .id_extra = h, .expand = .both, .margin = .{}, .padding = .{} });
    w.walkSeq(h, Walker.childCtx(n, ctx, .vertical, null));
    b.deinit();
    aw.deinit();
}

// ---------------------------------------------------------------- tween plays (E8)

const tween = tree_mod.tween;

comptime {
    // R6: each wire word of `Tween.Easing` names a function of `dvui.easing` (tween.zig has
    // their formulas, for the headless host): a rename upstream fails here.
    for (tween.words) |word| {
        if (!@hasDecl(dvui.easing, word)) @compileError("dvui.easing has no " ++ word);
    }
}

/// Before the walk: the player at this frame's time and reduced motion (the leaving
/// blocks whose outros ended go now, before anything reads the tree).
pub fn tick(w: *Walker) void {
    w.tree.tween.reduced = w.w3.reduced_motion;
    const ft: i64 = @intCast(dvui.frameTimeNS());
    w.tree.tweenTick(w.tween_hold orelse ft - w.tween_offset);
}

/// The wrapper box of an animated node (R4): a box with the node's layout options, moved
/// by the play's offset, reporting the size fraction of its min size and clipping.
pub const TweenBox = struct {
    wd: dvui.WidgetData,
    layout: dvui.BasicLayout = .{},
    v: tween.Values,
    prev_clip: ?dvui.Rect.Physical = null,

    fn init(self: *TweenBox, opts: dvui.Options, w: *Walker, h: u32) void {
        self.* = .{ .wd = dvui.WidgetData.init(@src(), .{}, opts), .v = w.tree.tweenAt(h) orelse .{} };
        const d = self.data();
        const flip = w.tree.node(h).flags.flip and !w.leaving;
        const k = dvui.windowNaturalScale();
        // E8e: a move the engine's `flip` kept plays from this frame on.
        if (flip) {
            const r = d.borderRectScale().r;
            if (w.tree.flipTo(h, .{ r.x / k, r.y / k })) {
                self.v = w.tree.tweenAt(h) orelse .{};
                // Started in this walk, after `beginWalk` counted the plays: it runs, and
                // asks for the next frame.
                w.w3.running += 1;
                nextFrame();
            }
        }
        const v = self.v;
        // A box larger than its min size (expanded, or placed): the rect shrinks too.
        if (dvui.minSizeGet(d.id)) |ms| {
            if (v.height < 1 and d.rect.h > ms.h + 0.001) {
                const full = d.rect.h;
                d.rect.h *= @max(v.height, 0);
                d.rect.y += d.options.gravityGet().y * (full - d.rect.h);
            }
            if (v.width < 1 and d.rect.w > ms.w + 0.001) {
                const full = d.rect.w;
                d.rect.w *= @max(v.width, 0);
                d.rect.x += d.options.gravityGet().x * (full - d.rect.w);
            }
        }
        d.rect.x += v.dx;
        d.rect.y += v.dy;
        dvui.parentSet(self.widget());
        d.register();
        if (v.height < 1 or v.width < 1) self.prev_clip = dvui.clip(d.borderRectScale().r);
        if (flip) {
            const r = d.borderRectScale().r;
            w.tree.placed(h, .{ r.x / k, r.y / k });
        }
    }

    pub fn widget(self: *TweenBox) dvui.Widget {
        return dvui.Widget.init(self, data, rectFor, screenRectScale, minSizeForChild);
    }

    pub fn data(self: *TweenBox) *dvui.WidgetData {
        return self.wd.validate();
    }

    pub fn rectFor(self: *TweenBox, id: dvui.Id, min_size: dvui.Size, e: dvui.Options.Expand, g: dvui.Options.Gravity) dvui.Rect {
        return self.layout.rectFor(self.data().contentRect().justSize(), id, min_size, e, g);
    }

    pub fn screenRectScale(self: *TweenBox, rect: dvui.Rect) dvui.RectScale {
        return self.data().contentRectScale().rectToRectScale(rect);
    }

    pub fn minSizeForChild(self: *TweenBox, s: dvui.Size) void {
        const ms = self.layout.minSizeForChild(s);
        self.data().minSizeMax(self.data().options.padSize(ms));
    }

    fn deinit(self: *TweenBox) void {
        const d = self.data();
        if (self.prev_clip) |c| dvui.clipSet(c);
        if (self.v.height < 1) d.min_size.h *= @max(self.v.height, 0);
        if (self.v.width < 1) d.min_size.w *= @max(self.v.width, 0);
        d.minSizeSetAndRefresh();
        d.minSizeReportToParent();
        dvui.parentReset(d.id, d.parent);
    }
};

/// From `Walker.options` of an animated node: open its wrapper box with the node's layout
/// options, and let the node's widget fill the box.
pub fn tweenOpen(w: *Walker, h: u32, o: *dvui.Options) void {
    w.tw_want = NONE;
    var bo: dvui.Options = .{ .id_extra = o.id_extra, .name = "tween", .rect = o.rect, .expand = o.expand, .gravity_x = o.gravity_x, .gravity_y = o.gravity_y, .margin = o.margin orelse .{}, .padding = .{}, .border = .{}, .background = false };
    // The widget's max size, as a border box (the box has no frame of its own).
    if (o.max_size_content) |m| {
        const f = o.paddingGet().plus(o.borderGet());
        bo.max_size_content = .{ .w = m.w + f.x + f.w, .h = m.h + f.y + f.h };
    }
    const b = w.arena.allocator().create(TweenBox) catch oom();
    b.init(bo, w, h);
    w.tw_stack.append(w.gpa, b) catch oom();
    o.rect = null;
    o.expand = .both;
    o.gravity_x = null;
    o.gravity_y = null;
    o.margin = .{};
    o.max_size_content = null;
}

/// After an animated node: close the wrapper boxes opened since `mark`.
pub fn tweenClose(w: *Walker, mark: usize) void {
    while (w.tw_stack.items.len > mark) w.tw_stack.pop().?.deinit();
    w.tw_want = NONE;
}

// ---------------------------------------------------------------- the walk

pub fn walk(w: *Walker, h: u32, ctx: Ctx) void {
    switch (w.tree.node(h).kind) {
        .tree_view => treeView(w, h, ctx),
        .tree_row => treeRow(w, h, ctx),
        .color_picker => colorPicker(w, h, ctx),
        .range => range(w, h, ctx),
        .toggle => toggle(w, h, ctx),
        .animate => animate(w, h, ctx),
        else => {},
    }
}

fn tagOf(w: *Walker, h: u32, suffix: []const u8) []const u8 {
    return std.fmt.allocPrint(w.arena.allocator(), "n{d}{s}", .{ h, suffix }) catch oom();
}

fn selectionColor(ctx: Ctx) dvui.Color {
    return Walker.resolve(.{ .token = "selection" }, ctx.tokens) orelse dvui.themeGet().text_select orelse dvui.themeGet().focus;
}

// ---------------------------------------------------------------- tree view

fn treeOf(w: *Walker, h: u32) *TreeState {
    const gen = w.tree.node(h).gen;
    const gop = w.w3.trees.getOrPut(w.gpa, h) catch oom();
    if (!gop.found_existing) {
        gop.value_ptr.* = w.gpa.create(TreeState) catch oom();
        gop.value_ptr.*.* = .{ .gen = gen };
    } else if (gop.value_ptr.*.gen != gen) {
        gop.value_ptr.*.deinit(w.gpa);
        gop.value_ptr.*.* = .{ .gen = gen };
    }
    return gop.value_ptr.*;
}

/// Whether `key` is expanded in tree `t` (`model`: the parsed `expanded_of` keys).
fn isOpen(ts: *const TreeState, model: ?*const std.StringHashMapUnmanaged(void), key: []const u8) bool {
    if (model) |m| return m.contains(key);
    return ts.open.contains(key);
}

fn modelKeys(w: *Walker, src: ?[]const u8) ?std.StringHashMapUnmanaged(void) {
    const s = src orelse return null;
    var m: std.StringHashMapUnmanaged(void) = .empty;
    var it = std.mem.splitScalar(u8, s, '\n');
    while (it.next()) |k| if (k.len > 0) m.put(w.arena.allocator(), k, {}) catch oom();
    return m;
}

/// The rows' hidden flags (a row under a collapsed branch); true when one changed.
fn updateHidden(w: *Walker, h: u32, ts: *TreeState) bool {
    var keys = modelKeys(w, w.tree.node(h).style.expanded);
    const model: ?*const std.StringHashMapUnmanaged(void) = if (keys) |*k| k else null;
    var hide: ?u16 = null;
    var changed = false;
    var c = w.tree.node(h).first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        const r = w.tree.node(c);
        if (r.kind != .tree_row) continue;
        const d = r.style.depth;
        var hidden = false;
        if (hide) |hd| {
            if (d > hd) hidden = true else hide = null;
        }
        if (!hidden and r.style.branch and !isOpen(ts, model, r.style.key orelse "")) hide = d;
        if (r.flags.hidden != hidden) {
            r.flags.hidden = hidden;
            changed = true;
        }
    }
    return changed;
}

fn treeView(w: *Walker, h: u32, ctx: Ctx) void {
    const ts = treeOf(w, h);
    const n = w.tree.node(h);
    const exp = n.style.expanded orelse "\x00host";
    const exp_changed = !std.mem.eql(u8, exp, ts.seen_expanded.items);
    if (w.last_dirty.subtree or w.last_dirty.layout or exp_changed or ts.seen_epoch != w.tree.struct_epoch or ts.seen_version != ts.version) {
        // A changed hidden set is a structural change for the culled list.
        if (updateHidden(w, h, ts)) w.tree.struct_epoch += 1;
        ts.seen_epoch = w.tree.struct_epoch;
        ts.seen_version = ts.version;
        if (exp_changed) {
            ts.seen_expanded.clearRetainingCapacity();
            ts.seen_expanded.appendSlice(w.gpa, exp) catch oom();
        }
    }
    const prev = w.w3.cur_tree;
    w.w3.cur_tree = h;
    defer w.w3.cur_tree = prev;
    cull.scroll(w, h, ctx);
}

/// Expand or collapse `key` of tree `t`: host state (unless the model owns it) and an
/// `expand` record when the tree has `on_expand`.
fn setOpen(w: *Walker, t: u32, key: []const u8, open: bool) void {
    const tn = w.tree.node(t);
    if (tn.style.expanded == null) {
        const ts = treeOf(w, t);
        if (open) {
            if (!ts.open.contains(key)) ts.open.put(w.gpa, w.gpa.dupe(u8, key) catch oom(), {}) catch oom();
        } else if (ts.open.fetchRemove(key)) |kv| w.gpa.free(kv.key);
        ts.version += 1;
        dvui.refresh(null, @src(), null);
    }
    if (w.tree.handlerOf(t, "expand") != null) w.push(t, "expand", std.fmt.allocPrint(w.arena.allocator(), "{s}\t{s}", .{ key, if (open) "true" else "false" }) catch oom());
}

fn treeRow(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const t = w.w3.cur_tree;
    if (t == NONE) return w.walkContainer(h, ctx);
    if (n.flags.hidden) {
        widgets.clearTree(w, h);
        return;
    }
    const tn = w.tree.node(t);
    const key = n.style.key orelse "";
    const selected = key.len > 0 and std.mem.eql(u8, tn.value.items, key);
    var o = w.options(h, ctx);
    o.expand = .horizontal;
    if (selected) {
        o.color_fill = .{ .color = selectionColor(ctx) };
        o.background = true;
    }
    var row: dvui.BoxWidget = undefined;
    row.init(@src(), .{ .dir = .horizontal }, o);
    row.drawBackground();
    const indent = (tn.style.indent orelse 16) * @as(f32, @floatFromInt(n.style.depth));
    if (indent > 0) _ = dvui.spacer(@src(), .{ .id_extra = h, .min_size_content = .{ .w = indent }, .margin = .{} });
    const fg = o.color(.text).toColor();
    if (n.style.branch) {
        const ts = treeOf(w, t);
        var keys = modelKeys(w, tn.style.expanded);
        const open = isOpen(ts, if (keys) |*k| k else null, key);
        const ic = if (open) dvui.entypo.chevron_small_down else dvui.entypo.chevron_small_right;
        if (dvui.buttonIcon(@src(), "toggle", ic, .{}, .{ .fill_color = .{ .color = fg } }, .{ .id_extra = h, .tag = tagOf(w, h, "t"), .margin = .{}, .padding = .all(1), .min_size_content = .{ .w = 14, .h = 14 }, .gravity_y = 0.5, .background = false, .tab_index = 0 })) {
            if (!tn.flags.disabled) setOpen(w, t, key, !open);
        }
    } else _ = dvui.spacer(@src(), .{ .id_extra = h, .min_size_content = .{ .w = 16, .h = 1 }, .margin = .{} });
    var cc = Walker.childCtx(n, ctx, .horizontal, null);
    cc.align_items = .center;
    w.walkSeq(h, cc);
    const clicked = dvui.clicked(row.data(), .{});
    row.deinit();
    if (clicked and !tn.flags.disabled and !selected) {
        if (w.tree.handlerOf(t, "change") != null) w.push(t, "change", key);
    }
}

// ---------------------------------------------------------------- color picker

fn hex(a: Allocator, c: dvui.Color) []const u8 {
    return std.fmt.allocPrint(a, "#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b, c.a }) catch oom();
}

fn colorPicker(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const gop = w.w3.hsv.getOrPut(w.gpa, h) catch oom();
    const fresh = !gop.found_existing or gop.value_ptr.gen != n.gen;
    if (fresh) gop.value_ptr.* = .{ .gen = n.gen, .v = .{} };
    if (fresh or n.flags.value_dirty) {
        n.flags.value_dirty = false;
        if (props.color(n.value.items)) |pc| if (Walker.resolve(pc, ctx.tokens)) |c0| {
            // Without `with_alpha` the picker is opaque (DVUI's hex entry would
            // otherwise report the dropped alpha as a change).
            var c = c0;
            if (!n.style.alpha) c.a = 255;
            if (!sameColor(c, gop.value_ptr.v.toColor())) gop.value_ptr.v = .fromColor(c);
        };
    }
    const o = w.options(h, ctx);
    var hsv = gop.value_ptr.v;
    const changed = dvui.colorPicker(@src(), .{ .hsv = &hsv, .alpha = n.style.alpha }, o);
    if (n.flags.disabled) return;
    w.w3.hsv.getPtr(h).?.v = hsv;
    if (changed) w.push(h, "change", hex(w.arena.allocator(), hsv.toColor()));
}

// ---------------------------------------------------------------- range

fn rangeValues(n: *const Node) [2]f64 {
    var it = std.mem.tokenizeAny(u8, n.value.items, " \t");
    const a = std.fmt.parseFloat(f64, it.next() orelse "") catch n.style.lo;
    const b = std.fmt.parseFloat(f64, it.next() orelse "") catch n.style.hi;
    return .{ @min(a, b), @max(a, b) };
}

fn snap(n: *const Node, v: f64) f64 {
    var x = std.math.clamp(v, n.style.lo, n.style.hi);
    if (n.style.step) |st| if (st > 0) {
        x = n.style.lo + @round((x - n.style.lo) / st) * st;
    };
    return x;
}

/// Two knobs on one track (DVUI's slider look): a press moves the nearer knob (and
/// picks it for the arrow keys), a drag moves it, never past the other one.
fn range(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    n.flags.value_dirty = false;
    const lo = n.style.lo;
    const span = n.style.hi - lo;
    const vals = rangeValues(n);
    var f: [2]f32 = .{ 0, 1 };
    if (span > 0) for (0..2) |i| {
        f[i] = @floatCast(std.math.clamp((vals[i] - lo) / span, 0, 1));
    };
    var o = w.options(h, ctx);
    w.widgetStates(&o, n, ctx.tokens);
    widgets.trackSlider(w, h, &o);
    const options = dvui.slider_defaults.override(o);
    var b = dvui.box(@src(), .{ .dir = .horizontal }, options);
    defer b.deinit();
    dvui.tabIndexSet(b.data().id, options.tab_index, b.data().rectScale().r);
    const kgop = w.w3.knob.getOrPut(w.gpa, h) catch oom();
    if (!kgop.found_existing or kgop.value_ptr.gen != n.gen) kgop.value_ptr.* = .{ .gen = n.gen, .v = 0 };
    var active: usize = kgop.value_ptr.v;
    const br = b.data().contentRect();
    const knobsize = @min(br.w, br.h);
    const track = dvui.Rect{ .x = knobsize / 2, .y = br.h / 2 - 2, .w = br.w - knobsize, .h = 4 };
    const trs = b.widget().screenRectScale(track);
    const rs = b.data().contentRectScale();
    var changed = false;
    var hovered = false;
    for (dvui.events()) |*e| {
        if (!dvui.eventMatch(e, .{ .id = b.data().id, .r = rs.r })) continue;
        switch (e.evt) {
            .mouse => |me| {
                var p: ?dvui.Point.Physical = null;
                if (me.action == .focus) {
                    e.handle(@src(), b.data());
                    dvui.focusWidget(b.data().id, null, e.num);
                } else if (me.action == .press and me.button.pointer()) {
                    dvui.captureMouse(b.data(), e.num);
                    e.handle(@src(), b.data());
                    p = me.p;
                    if (trs.r.w > 0) {
                        const pf = std.math.clamp((me.p.x - trs.r.x) / trs.r.w, 0, 1);
                        active = if (@abs(pf - f[0]) < @abs(pf - f[1]) or (f[0] == f[1] and pf < f[0])) 0 else 1;
                    }
                } else if (me.action == .release and me.button.pointer() and dvui.captured(b.data().id)) {
                    dvui.captureMouse(null, e.num);
                    dvui.dragEnd(me.button);
                    e.handle(@src(), b.data());
                } else if (me.action == .motion and dvui.captured(b.data().id)) {
                    e.handle(@src(), b.data());
                    p = me.p;
                } else if (me.action == .position) {
                    hovered = true;
                }
                if (p) |pp| if (trs.r.w > 0) {
                    var v = std.math.clamp((pp.x - trs.r.x) / trs.r.w, 0, 1);
                    v = if (active == 0) @min(v, f[1]) else @max(v, f[0]);
                    if (v != f[active]) {
                        f[active] = v;
                        changed = true;
                    }
                };
            },
            .key => |ke| if (ke.action == .down or ke.action == .repeat) {
                const d: f32 = switch (ke.code) {
                    .left, .down => -1,
                    .right, .up => 1,
                    else => 0,
                };
                if (d != 0) {
                    e.handle(@src(), b.data());
                    const stepf: f32 = if (n.style.step) |st| (if (span > 0) @floatCast(st / span) else 0.05) else 0.05;
                    var v = std.math.clamp(f[active] + d * stepf, 0, 1);
                    v = if (active == 0) @min(v, f[1]) else @max(v, f[0]);
                    f[active] = v;
                    changed = true;
                }
            },
            else => {},
        }
    }
    kgop.value_ptr.v = @intCast(active);
    // The track, the part between the knobs, the knobs.
    if (b.data().visible()) {
        const corner = options.cornersGet().scale(trs.s, dvui.CornerRect.Physical);
        trs.r.fill(corner, .{ .color = options.color(.fill), .fade = 1.0 });
        var mid = trs.r;
        mid.x += trs.r.w * f[0];
        mid.w = trs.r.w * (f[1] - f[0]);
        mid.fill(corner, .{ .color = .{ .color = dvui.themeGet().color(.highlight, .fill) }, .fade = 1.0 });
    }
    const focused = b.data().id == dvui.focusedWidgetId();
    for (0..2) |i| {
        const kr = dvui.Rect{ .x = (br.w - knobsize) * f[i], .w = knobsize, .h = knobsize };
        const fill = if (dvui.captured(b.data().id) and i == active) options.color(.fill_press) else if (hovered) options.color(.fill_hover) else options.color(.fill);
        var knob: dvui.BoxWidget = undefined;
        knob.init(@src(), .{ .dir = .horizontal }, .{ .id_extra = i, .rect = kr, .padding = .{}, .margin = .{}, .background = true, .border = dvui.Rect.all(1), .corners = .all(100), .color_fill = fill });
        knob.drawBackground();
        if (focused and i == active) knob.data().focusBorder();
        knob.deinit();
    }
    if (changed) {
        dvui.refresh(null, @src(), b.data().id);
        if (n.flags.disabled) {
            w.stats.disabled += 1;
            return;
        }
        const a = snap(n, lo + @as(f64, f[0]) * span);
        const bb = snap(n, lo + @as(f64, f[1]) * span);
        w.push(h, "change", std.fmt.allocPrint(w.arena.allocator(), "{d}\t{d}", .{ a, bb }) catch oom());
    }
}

/// The physical point of a range's track at `fraction` (the drivers' drags).
pub fn rangePoint(w: *Walker, h: u32, value: f64) ?dvui.Point.Physical {
    const n = w.tree.node(h);
    const span = n.style.hi - n.style.lo;
    return widgets.sliderPoint(w, h, if (span > 0) (value - n.style.lo) / span else 0);
}

// ---------------------------------------------------------------- toggle switch

fn toggle(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const on = n.flags.checked;
    var o = w.options(h, ctx);
    if (o.padding == null) o.padding = .{ .x = 2, .y = 2, .w = 2, .h = 2 };
    var b: dvui.BoxWidget = undefined;
    b.init(@src(), .{ .dir = .horizontal }, o);
    const id = b.data().id;
    dvui.tabIndexSet(id, if (n.flags.disabled) 0 else o.tab_index, b.data().borderRectScale().r);
    b.drawBackground();
    // The knob's place, 0 (off) to 1 (on): a fade of the transition (default 120 ms).
    if (dvui.firstFrame(id)) dvui.dataSet(null, id, "_toggle", @as(f32, if (on) -2 else -1));
    const secs: f32 = if (n.style.transition > 0) n.style.transition / 1000 else 0.12;
    const t = dvui.stateFade(id, "_toggle", on, secs);
    if (t > 0 and t < 1) w.w3.running += 1;
    var tr: dvui.BoxWidget = undefined;
    tr.init(@src(), .{ .dir = .horizontal }, .{ .id_extra = h, .min_size_content = .{ .w = 34, .h = 18 }, .max_size_content = .{ .w = 34, .h = 18 }, .margin = .{}, .padding = .{}, .gravity_y = 0.5 });
    const rs = tr.data().contentRectScale();
    const th = dvui.themeGet();
    const off_c = Walker.resolve(.{ .token = "control" }, ctx.tokens) orelse th.control.fill orelse th.fill;
    const on_c = Walker.resolve(.{ .token = "primary" }, ctx.tokens) orelse th.highlight.fill orelse th.focus;
    const r = rs.r;
    r.fill(.all(r.h / 2), .{ .color = .{ .color = off_c.lerp(on_c, t) }, .fade = 1.0 });
    r.stroke(.all(r.h / 2), .{ .thickness = 1 * rs.s, .color = .{ .color = th.border } });
    const pad = 2 * rs.s;
    const d = r.h - 2 * pad;
    const kx = r.x + pad + t * (r.w - 2 * pad - d);
    const knob = dvui.Rect.Physical{ .x = kx, .y = r.y + pad, .w = d, .h = d };
    knob.fill(.all(d / 2), .{ .color = .{ .color = Walker.resolve(.{ .token = "surface" }, ctx.tokens) orelse dvui.Color.white }, .fade = 1.0 });
    tr.deinit();
    if (n.first != NONE) {
        // The children are its label (text only, as a checkbox's).
        const label = w.joined(h);
        var c = n.first;
        while (c != NONE) : (c = w.tree.node(c).next) widgets.clearTree(w, c);
        const cc = Walker.childCtx(n, ctx, .horizontal, null);
        dvui.labelNoFmt(@src(), label, .{}, .{ .id_extra = h, .gravity_y = 0.5, .margin = .{ .x = 6 }, .padding = .{}, .color_text = if (cc.fg) |fc| .{ .color = fc } else null, .font = cc.font });
    }
    if (id == dvui.focusedWidgetId()) b.data().focusBorder();
    const clicked = dvui.clicked(b.data(), .{ .hover_cursor = .hand });
    b.deinit();
    if (clicked) {
        if (n.flags.disabled) {
            w.stats.disabled += 1;
            return;
        }
        w.push(h, "change", if (on) "false" else "true");
    }
}

// ---------------------------------------------------------------- flow justify

/// A `flow` with `justify` End, Between or Evenly, inside the flow's box: its children
/// in lines by last frame's widths (a child not drawn yet counts 0 and asks for
/// another frame; a child that fills is as wide as it was), each line a horizontal box whose free space goes before the first
/// child (End), between the children (Between) or around them (Evenly).
pub fn flowJustify(w: *Walker, h: u32, cc: Ctx) void {
    const n = w.tree.node(h);
    const s = &n.style;
    const avail = dvui.parentGet().data().contentRect().w;
    const scale = @max(dvui.parentGet().data().contentRectScale().s, 0.0001);
    const a = w.arena.allocator();
    var kids: std.ArrayList(u32) = .empty;
    var widths: std.ArrayList(f32) = .empty;
    var unknown = false;
    var c = n.first;
    var buf: [16]u8 = undefined;
    while (c != NONE) : (c = w.tree.node(c).next) {
        if (!Walker.drawn(w.tree.node(c).kind)) {
            w.walkNode(c, cc);
            continue;
        }
        kids.append(a, c) catch oom();
        var wd: f32 = 0;
        if (w.w3.flow_w.get(c)) |m| {
            if (m.gen == w.tree.node(c).gen) wd = m.v else unknown = true;
        } else unknown = true;
        widths.append(a, wd) catch oom();
    }
    var i: usize = 0;
    var line: usize = 0;
    while (i < kids.items.len) : (line += 1) {
        // The line: as many children as fit (at least one).
        var j = i;
        var used: f32 = 0;
        while (j < kids.items.len) : (j += 1) {
            const need = widths.items[j] + (if (j > i) s.gap else 0);
            if (j > i and used + need > avail) break;
            used += need;
        }
        const k = j - i;
        const free = @max(0, avail - used);
        const kf: f32 = @floatFromInt(k);
        var lead: f32 = 0;
        var between: f32 = s.gap;
        switch (s.justify) {
            .end => lead = free,
            .between => {
                if (k > 1) between = s.gap + free / (kf - 1) else lead = 0;
            },
            .evenly => {
                lead = free / (kf + 1);
                between = s.gap + free / (kf + 1);
            },
            .center => lead = free / 2,
            .start => {},
        }
        var row: dvui.BoxWidget = undefined;
        row.init(@src(), .{ .dir = .horizontal }, .{ .name = "FlowLine", .id_extra = line, .expand = .horizontal, .margin = if (line > 0) .{ .y = s.gap } else .{}, .padding = .{} });
        for (i..j) |x| {
            var c2 = cc;
            c2.parent = .box;
            c2.dir = .horizontal;
            c2.margin = .{ .x = if (x == i) lead else between };
            const kid = kids.items[x];
            w.walkNode(kid, c2);
            // Its natural width this frame (DVUI's min size, which has the margin given;
            // not the rect, which a full line clips): next frame's lines.
            if (dvui.tagGet(std.fmt.bufPrint(&buf, "n{d}", .{kid}) catch unreachable)) |td| {
                const ms = if (dvui.minSizeGet(td.id)) |m| m.w else td.rect.w / scale;
                const nw = @max(0, ms - c2.margin.x);
                const gop = w.w3.flow_w.getOrPut(w.gpa, kid) catch oom();
                if (gop.found_existing and gop.value_ptr.gen == w.tree.node(kid).gen and @abs(gop.value_ptr.v - nw) > 0.25) unknown = true;
                gop.value_ptr.* = .{ .gen = w.tree.node(kid).gen, .v = nw };
            }
        }
        row.deinit();
        i = j;
    }
    if (unknown) dvui.refresh(null, @src(), null);
}

// ---------------------------------------------------------------- tables

fn colwOf(w: *Walker, h: u32) *std.ArrayList(f32) {
    const gen = w.tree.node(h).gen;
    const gop = w.w3.colw.getOrPut(w.gpa, h) catch oom();
    if (!gop.found_existing) {
        gop.value_ptr.* = .{ .gen = gen, .v = .empty };
    } else if (gop.value_ptr.gen != gen) {
        gop.value_ptr.v.clearRetainingCapacity();
        gop.value_ptr.gen = gen;
    }
    return &gop.value_ptr.v;
}

/// The user can resize the columns of table `h`.
pub fn resizable(w: *Walker, h: u32) bool {
    const s = &w.tree.node(h).style;
    return s.resizable or s.col_widths != null;
}

/// Table `h`'s column sizes with the resized widths in place (`Px`): the model's
/// `col_widths`, else the host's. `sizes` unchanged when nothing was resized.
pub fn tableSizes(w: *Walker, h: u32, sizes: ?[]const u8) ?[]const u8 {
    const s = &w.tree.node(h).style;
    const src = sizes orelse return sizes;
    var over: std.ArrayList(f32) = .empty;
    const a = w.arena.allocator();
    if (s.col_widths) |cw| {
        var it = std.mem.tokenizeScalar(u8, cw, ' ');
        while (it.next()) |x| over.append(a, std.fmt.parseFloat(f32, x) catch 0) catch oom();
    } else if (s.resizable) {
        over.appendSlice(a, colwOf(w, h).items) catch oom();
    } else return sizes;
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.tokenizeScalar(u8, src, ' ');
    var i: usize = 0;
    while (it.next()) |x| : (i += 1) {
        if (i > 0) out.append(a, ' ') catch oom();
        if (i < over.items.len and over.items[i] > 0) out.print(a, "{d}", .{over.items[i]}) catch oom() else out.appendSlice(a, x) catch oom();
    }
    return out.items;
}

/// Column `k` of table `t` dragged to `px` logical px.
fn setColWidth(w: *Walker, t: u32, k: usize, px: f32) void {
    const v = @round(@max(16, px));
    if (w.tree.node(t).style.col_widths == null) {
        const l = colwOf(w, t);
        while (l.items.len <= k) l.append(w.gpa, 0) catch oom();
        l.items[k] = v;
        dvui.refresh(null, @src(), null);
    }
    if (w.tree.handlerOf(t, "colresize") != null) w.push(t, "colresize", std.fmt.allocPrint(w.arena.allocator(), "{d}\t{d}", .{ k, v }) catch oom());
}

/// The resize handle at the right of a header cell (6 px): a drag sets column `k`'s
/// width from `wd` (the width when the press came) plus the move.
pub fn colHandle(w: *Walker, t: u32, k: usize, wd: f32) void {
    var hb: dvui.BoxWidget = undefined;
    hb.init(@src(), .{ .dir = .horizontal }, .{ .name = "ColHandle", .id_extra = k, .min_size_content = .{ .w = 6, .h = 1 }, .max_size_content = .{ .w = 6, .h = dvui.max_float_safe }, .expand = .vertical, .margin = .{}, .padding = .{} });
    const d = hb.data();
    const rs = d.borderRectScale();
    var new: ?f32 = null;
    for (dvui.events()) |*e| {
        if (!dvui.eventMatch(e, .{ .id = d.id, .r = rs.r })) continue;
        if (e.evt != .mouse) continue;
        const me = e.evt.mouse;
        if (me.action == .press and me.button.pointer()) {
            e.handle(@src(), d);
            dvui.captureMouse(d, e.num);
            dvui.dragPreStart(me.button, me.p, .{ .cursor = .arrow_w_e });
            w.w3.col_drag = .{ .table = t, .k = k, .w0 = wd, .x0 = me.p.x };
        } else if (me.action == .release and me.button.pointer() and dvui.captured(d.id)) {
            e.handle(@src(), d);
            dvui.captureMouse(null, e.num);
            dvui.dragEnd(me.button);
        } else if (me.action == .motion and dvui.captured(d.id)) {
            e.handle(@src(), d);
            if (dvui.dragging(me, null)) |_| {
                const cd = w.w3.col_drag;
                if (cd.table == t and cd.k == k) new = cd.w0 + (me.p.x - cd.x0) / @max(rs.s, 0.0001);
            }
        } else if (me.action == .position) dvui.cursorSet(.arrow_w_e);
    }
    var line = rs.r;
    line.x += line.w / 2 - rs.s / 2;
    line.w = rs.s;
    line.fill(.{}, .{ .color = .{ .color = dvui.themeGet().border }, .fade = 0 });
    hb.deinit();
    if (new) |px| setColWidth(w, t, k, px);
}

/// The x gravity of column `k` of table `t` (`col_align`), or null (start).
pub fn colAlign(w: *Walker, t: u32, k: usize) ?f32 {
    const src = w.tree.node(t).style.col_align orelse return null;
    var it = std.mem.tokenizeScalar(u8, src, ' ');
    var i: usize = 0;
    while (it.next()) |x| : (i += 1) {
        if (i != k) continue;
        return switch (std.meta.stringToEnum(props.Align, x) orelse .start) {
            .center => 0.5,
            .end => 1,
            else => null,
        };
    }
    return null;
}

// ---------------------------------------------------------------- window subscriptions

/// The DVUI window of window node `win`: `main` for the main window (and for a child
/// walked in place, without OS windows), a child's own while it is open, else null
/// (a child not open yet, or closing: its subscriptions wait).
fn dvuiWin(w: *Walker, win: u32, main: *dvui.Window) ?*dvui.Window {
    if (win == NONE or !windows_mod.os_windows or win == windows_mod.mainWindow(w.tree)) return main;
    const c = w.win.children.get(win) orelse return null;
    if (c.seen != w.win.frame) return null;
    return c.dvui_win;
}

fn subData(w: *Walker, name: []const u8, win: u32, dw: *dvui.Window) ?[]const u8 {
    const a = w.arena.allocator();
    const eq = std.mem.eql;
    const scale = dw.natural_scale * dw.content_scale;
    if (eq(u8, name, "resize")) {
        const s = @max(scale, 0.0001);
        return std.fmt.allocPrint(a, "{d}\t{d}", .{ @round(dw.rect_pixels.w / s), @round(dw.rect_pixels.h / s) }) catch oom();
    }
    if (eq(u8, name, "appearance")) {
        const sc = @round(scale * 100) / 100;
        return std.fmt.allocPrint(a, "{s}\t{s}\t{d}", .{ if (w.dark orelse false) "dark" else "light", if (w.w3.reduced_motion) "1" else "0", sc }) catch oom();
    }
    if (eq(u8, name, "focus")) {
        const main = windows_mod.mainWindow(w.tree);
        const on = w.w3.focus.get(win) orelse (win == main or win == NONE);
        return if (on) "true" else "false";
    }
    return null;
}

/// After the walk: every `on_resize`, `on_window_focus` and `on_appearance` whose value
/// is new for it (first time, or changed) gets a record.
fn windowSubs(w: *Walker) void {
    if (w.tree.subs.count() == 0) return;
    const main = dvui.currentWindow();
    var it = w.tree.subs.iterator();
    while (it.next()) |e| {
        const rec = e.value_ptr.*;
        if (rec.task) continue;
        const name = rec.arg;
        if (!(std.mem.eql(u8, name, "resize") or std.mem.eql(u8, name, "appearance") or std.mem.eql(u8, name, "focus"))) continue;
        const win = widgets.windowNodeOf(w, rec.node);
        const dw = dvuiWin(w, win, main) orelse continue;
        const data = subData(w, name, win, dw) orelse continue;
        const key = e.key_ptr.*;
        const hash = std.hash.Wyhash.hash(0, data);
        const gen = w.tree.node(rec.node).gen;
        const gop = w.w3.sent.getOrPut(w.gpa, key) catch oom();
        if (gop.found_existing and gop.value_ptr.gen == gen and gop.value_ptr.hash == hash) continue;
        gop.value_ptr.* = .{ .gen = gen, .hash = hash };
        queueSub(w, rec.node, key, name, data);
    }
}

fn queueSub(w: *Walker, node: u32, key: tree_mod.SubKey, name: []const u8, data: []const u8) void {
    const a = w.arena.allocator();
    const line = std.fmt.allocPrint(a, "{s} window {s}", .{ name, data }) catch oom();
    w.queue.append(w.gpa, .{ .node = node, .block = key.block, .handler = key.index, .event = name, .data = a.dupe(u8, data) catch oom(), .line = line, .sub = true }) catch oom();
}

/// The app is about to end (`reason`: `system` for an SDL quit, `window` for the main
/// window closed without `on_close`): every `on_quit` gets a record. The caller runs
/// them (`dispatchQueued`) before the exit. Returns how many.
pub fn quitSubs(w: *Walker, reason: []const u8) usize {
    var k: usize = 0;
    var it = w.tree.subs.iterator();
    while (it.next()) |e| {
        const rec = e.value_ptr.*;
        if (rec.task or !std.mem.eql(u8, rec.arg, "quit")) continue;
        queueSub(w, rec.node, e.key_ptr.*, "quit", reason);
        k += 1;
    }
    return k;
}
