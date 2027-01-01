//! Widgets 2 of the DVUI walk (docs/gpu/DESIGN.md phase 15 and "Batch 2A";
//! improve-B-style-widgets.md 4, items 5 and 8). `walk.zig` hands every node of a new
//! kind to `walk` here; the culled scroll is `cull.zig`.
//!
//! - **dialog**: a modal `FloatingWindowWidget`; Escape (not taken by a widget) or a
//!   press on the gray area outside it is a `dismiss` record. Open while mounted
//!   (`show`): the model owns it.
//! - **popover**: a box around the anchor (the first child), then the body
//!   (`overlay_body`) in a `FloatingWidget` placed by `placement` while `open` is
//!   true (model-owned; Escape or a press outside the anchor and the body is
//!   `dismiss`), or, without `open`, in an interactive `FloatingTooltipWidget` over
//!   the anchor (host state; its changes are `open` records).
//! - **expander**: DVUI's expander header (tag `n<h>`), the children below it, indented.
//!   `open` from the model, else host state; a toggle is an `open` record.
//! - **menus**: `menu_bar` is a horizontal `MenuWidget`; a `menu` is a submenu item
//!   (tag `n<h>`) that opens a `FloatingMenuWidget` of its children; a `menu_item` a
//!   `MenuItemWidget` whose activation is a `click` record and closes the menu chain;
//!   `accel` is drawn at its end. `context_menu`: a `ContextWidget` over its first
//!   child; a right click opens its `overlay_body` items in a floating menu.
//! - **tabs**: DVUI's tab strip (`addTabLabel`, tag `n<tab>`) over the other
//!   children (the core `switch` of the selected content); a click on another tab is
//!   a `change` record with the tab's key; `selected` is the node's value cell.
//! - **split**: a `PanedWidget` with the ratio in host memory (from the `value` cell
//!   when the model owns it); a dragged ratio is a `change` record, once per frame.
//! - **rich text**: a `label` with `span` or `text_link` children is a
//!   `TextLayoutWidget`, one `addText` per run with the run's color and font; a link
//!   is `addTextClick` (a `click` record of the link node; tag `n<link>` over its run
//!   when it fits on one line).
//! - **radio_group** (`radio` per `option`, tag `n<option>`, a `change` record with
//!   the key), **progress** (`dvui.progress`), **image** (`dvui.image` of an embedded
//!   asset: `src` names bytes the app added with `Desktop.add_assets!`, `assets.zig`), **icon** (DVUI's entypo set by name).
//! - **select**: DVUI's dropdown with every choice tagged `n<select>o<k>` (the test
//!   drivers click a choice); **slider**: its content rect is kept for the drivers'
//!   drags.
//! - **keys** (`afterWalk`): key presses no widget took go to the `shortcut`
//!   subscriptions (exact modifiers), else to the `on_key_down` ones; Tab never.
//! - **IME** (`composing`): while the last text event for an entry is a selected
//!   (preedit) text, the entry sends no `input` and takes no value splice.
const std = @import("std");
const dvui = @import("dvui");
const tree_mod = @import("tree.zig");
const props = @import("props.zig");
const walk_mod = @import("walk.zig");
const cull = @import("cull.zig");
const windows_mod = @import("windows.zig");
const assets = @import("assets.zig");
const picture = @import("picture.zig");
/// Widgets 3: enter animations (`transition` on dialog and expander), table columns.
const widgets3 = @import("widgets3.zig");
const tasks = @import("tasks.zig");
const platform = @import("platform.zig");
const controls = @import("controls.zig");
const navhost = @import("nav.zig");

const Walker = walk_mod.Walker;
const Ctx = walk_mod.Ctx;
const Node = tree_mod.Node;
const NONE = tree_mod.NONE;
const Allocator = std.mem.Allocator;

fn oom() noreturn {
    @panic("widgets: out of memory");
}

/// A value of host state for a node, valid while the node keeps its generation.
fn Slot(comptime T: type) type {
    return struct { gen: u32, v: T };
}

pub const State = struct {
    /// Popovers and expanders without `open`: open by node.
    open: std.AutoHashMapUnmanaged(u32, Slot(bool)) = .empty,
    /// Split ratios by node.
    ratio: std.AutoHashMapUnmanaged(u32, Slot(f32)) = .empty,
    /// Image asset names reported (gpa keys) and the generation of the asset, 0 for a missing one:
    /// each is reported once.
    images: std.StringHashMapUnmanaged(u32) = .empty,
    /// Sliders' widget data of the last walk (frame arena), for the test drivers.
    sliders: std.AutoHashMapUnmanaged(u32, *dvui.WidgetData) = .empty,
    /// Culled scrolls and lists.
    cull: cull.State = .{},
    /// Batch 3B: grid columns, tables, schemes sent, canvases.
    b3: State3 = .{},

    pub fn deinit(s: *State, gpa: Allocator) void {
        s.open.deinit(gpa);
        s.ratio.deinit(gpa);
        var it = s.images.iterator();
        while (it.next()) |e| gpa.free(e.key_ptr.*);
        s.images.deinit(gpa);
        s.sliders.deinit(gpa);
        s.cull.deinit(gpa);
        s.b3.deinit(gpa);
    }
};

/// At the start of a walk.
pub fn beginWalk(w: *Walker) void {
    w.wid.sliders.clearRetainingCapacity();
    cull.beginWalk(w);
    keySubs(w, .before, NONE);
    focusAsk(w);
}

/// A focus request since the last frame (`Ctx.focus!`, `tasks.takeFocusAsk`): the focus moves
/// to the widget of the first (or last) match that the last frame drew.
fn focusAsk(w: *Walker) void {
    const r = tasks.takeFocusAsk() orelse return;
    defer tasks.freeFocusAsk(r);
    if (walk_mod.specMutant("dvui-focus-ignored")) return;
    const h = w.tree.focusTarget(r.sel, r.last);
    if (h == NONE) return;
    const td = dvui.tagGet(tagName(w, h)) orelse return;
    dvui.focusWidget(td.id, null, null);
}

// ---------------------------------------------------------------- helpers

fn tagName(w: *Walker, h: u32) []const u8 {
    return std.fmt.allocPrint(w.arena.allocator(), "n{d}", .{h}) catch oom();
}

/// Clear the dirty flags of `h`'s subtree (a part the walk did not draw this frame:
/// a closed menu or popover, a culled item).
pub fn clearTree(w: *Walker, h: u32) void {
    const n = w.tree.node(h);
    n.dirty = .{};
    n.flags.mounted_now = false;
    var c = n.first;
    while (c != NONE) : (c = w.tree.node(c).next) clearTree(w, c);
}

fn clearChildren(w: *Walker, h: u32) void {
    var c = w.tree.node(h).first;
    while (c != NONE) : (c = w.tree.node(c).next) clearTree(w, c);
}

/// The first child of `h` of kind `k` (or any drawn kind when null).
fn childOf(w: *Walker, h: u32, k: ?tree_mod.Kind) u32 {
    var c = w.tree.node(h).first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        const kind = w.tree.node(c).kind;
        if (k) |want| {
            if (kind == want) return c;
        } else if (Walker.drawn(kind)) return c;
    }
    return NONE;
}

/// Record the widget data of a node that the walk draws without `options` (an option
/// of a radio group, a tab), for the rect goldens.
fn trackOpt(w: *Walker, h: u32, o: *dvui.Options) void {
    if (!w.track) return;
    const wd = w.arena.allocator().create(dvui.WidgetData) catch oom();
    o.data_out = wd;
    w.seen.put(w.gpa, h, .{ .wd = wd, .alpha = dvui.currentWindow().alpha }) catch oom();
}

fn pushIf(w: *Walker, h: u32, event: []const u8, data: []const u8) void {
    if (w.tree.handlerOf(h, event) == null) return;
    w.push(h, event, data);
}

fn hostOpen(w: *Walker, h: u32) *bool {
    const gen = w.tree.node(h).gen;
    const gop = w.wid.open.getOrPut(w.gpa, h) catch oom();
    if (!gop.found_existing or gop.value_ptr.gen != gen) gop.value_ptr.* = .{ .gen = gen, .v = false };
    return &gop.value_ptr.v;
}

/// Options for the box of an overlay or a floating thing: the node's look without
/// the parent's layout (margin, gravity, expand).
fn floatingOpts(w: *Walker, h: u32, ctx: Ctx) dvui.Options {
    var o = w.options(h, ctx);
    o.margin = .{};
    o.gravity_x = null;
    o.gravity_y = null;
    return o;
}

// ---------------------------------------------------------------- the walk

/// The walk of a node of a batch 2A kind (and `image`, `icon`).
pub fn walk(w: *Walker, h: u32, ctx: Ctx) void {
    switch (w.tree.node(h).kind) {
        .dialog => dialog(w, h, ctx),
        .popover => popover(w, h, ctx),
        .expander => expander(w, h, ctx),
        .menu_bar => menuBar(w, h, ctx),
        .menu => menu(w, h, ctx),
        .menu_item => menuItem(w, h, ctx),
        .context_menu => contextMenu(w, h, ctx),
        .tabs => tabs(w, h, ctx),
        .split => split(w, h, ctx),
        .radio_group => radioGroup(w, h, ctx),
        .progress => progress(w, h, ctx),
        .image => image(w, h, ctx),
        .icon => icon(w, h, ctx),
        // Outside a label: a column of runs (a span) or a clickable label (a link).
        .overlay_body, .span, .tab => w.walkContainer(h, ctx),
        .text_link => link(w, h, ctx),
        // Batch 3B.
        .table => table(w, h, ctx),
        .table_head => tableHead(w, h, ctx),
        .tr => tableRow(w, h, ctx),
        .th => w.walkContainer(h, ctx),
        .canvas => canvas(w, h, ctx),
        .plot => plot(w, h, ctx),
        .reorder => reorder(w, h, ctx),
        .toasts => toasts(w, h, ctx),
        else => {},
    }
}

fn dialog(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var o = floatingOpts(w, h, ctx);
    o.expand = null;
    var fw = dvui.floatingWindow(@src(), .{ .modal = true, .resize = .none }, o);
    var cc = Walker.childCtx(n, ctx, .vertical, null);
    cc.margin = .{};
    const enter = widgets3.enterBegin(w, h, .alpha);
    w.walkSeq(h, cc);
    widgets3.enterEnd(enter);
    const rect = fw.data().borderRectScale().r;
    const id = fw.data().id;
    var dismiss = false;
    for (dvui.events()) |*e| {
        if (e.handled) continue;
        switch (e.evt) {
            .key => |ke| if (ke.action == .down and ke.code == .escape) {
                e.handle(@src(), fw.data());
                dismiss = true;
            },
            .mouse => |me| if (me.action == .press and me.button.pointer() and me.floating_win == id and !rect.contains(me.p)) {
                e.handle(@src(), fw.data());
                dismiss = true;
            },
            else => {},
        }
    }
    fw.deinit();
    if (dismiss) pushIf(w, h, "dismiss", "");
}

fn popover(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const s = &n.style;
    const target = childOf(w, h, null);
    const body = childOf(w, h, .overlay_body);
    // The anchor in a box of the node's layout; the body's look is the node's look.
    var o = w.options(h, ctx);
    var look = o;
    o.background = null;
    o.color_fill = null;
    o.border = null;
    o.box_shadow = null;
    o.padding = null;
    var b: dvui.BoxWidget = undefined;
    b.init(@src(), .{ .dir = .horizontal }, o);
    if (target != NONE and target != body) w.walkNode(target, Walker.childCtx(n, ctx, .horizontal, null));
    const ar = b.data().borderRectScale().r;
    b.deinit();
    if (body == NONE) return;
    look.margin = .{};
    look.gravity_x = null;
    look.gravity_y = null;
    // CSS M3: the box floats; the anchor's rect (when Taffy placed it) is not its.
    look.rect = null;
    look.tag = tagName(w, body);
    look.data_out = null;
    look.id_extra = body;
    if (look.background == null) look.background = true;
    if (look.border == null) look.border = .all(1);
    if (look.padding == null) look.padding = .all(6);
    if (look.corners == null) look.corners = .all(4);
    const bctx = Walker.childCtx(w.tree.node(body), Walker.childCtx(n, ctx, .vertical, null), .vertical, null);
    if (s.open) |open| {
        if (!open) return clearTree(w, body);
        // Below: the box's top left at the anchor's bottom left; Above: its bottom
        // left at the anchor's top left; Start/End: beside it, tops aligned.
        const from: dvui.Point.Physical, const gx: f32, const gy: f32 = switch (s.placement) {
            .below => .{ ar.bottomLeft(), 1, 1 },
            .above => .{ ar.topLeft(), 1, 0 },
            .start => .{ ar.topLeft(), 0, 1 },
            .end => .{ ar.topRight(), 1, 1 },
        };
        var fl: dvui.FloatingWidget = undefined;
        fl.init(@src(), .{ .from = from, .from_gravity_x = gx, .from_gravity_y = gy }, .{ .id_extra = h });
        var bb: dvui.BoxWidget = undefined;
        bb.init(@src(), .{ .dir = .vertical }, look);
        bb.drawBackground();
        w.walkSeq(body, bctx);
        bb.deinit();
        const fr = fl.data().borderRectScale().r;
        var dismiss = false;
        for (dvui.events()) |*e| {
            switch (e.evt) {
                .key => |ke| if (!e.handled and ke.action == .down and ke.code == .escape) {
                    e.handle(@src(), fl.data());
                    dismiss = true;
                },
                // A press anywhere but the anchor and the box (a widget elsewhere still
                // gets it: the popover closes and the press does its work).
                .mouse => |me| if (me.action == .press and me.button.pointer() and !fr.contains(me.p) and !ar.contains(me.p)) {
                    dismiss = true;
                },
                else => {},
            }
        }
        fl.deinit();
        if (dismiss) pushIf(w, h, "dismiss", "");
        return;
    }
    // Host state: open while the pointer rests on the anchor or on the box.
    const state = hostOpen(w, h);
    // Only a pointer over this subwindow opens it (not one over a menu above the anchor).
    const cw = dvui.currentWindow();
    var shown = false;
    if (state.* or cw.subwindows.windowFor(cw.mouse_pt) == dvui.subwindowCurrentId()) {
        var tt: dvui.FloatingTooltipWidget = undefined;
        tt.init(@src(), .{
            .active_rect = ar,
            .interactive = true,
            .position = if (s.placement == .below or s.placement == .above) .vertical else .horizontal,
        }, .{ .id_extra = h, .background = false, .border = .{}, .padding = .{} });
        shown = tt.shown();
        if (shown) {
            var bb: dvui.BoxWidget = undefined;
            bb.init(@src(), .{ .dir = .vertical }, look);
            bb.drawBackground();
            w.walkSeq(body, bctx);
            bb.deinit();
        }
        tt.deinit();
    }
    if (!shown) clearTree(w, body);
    if (shown != state.*) {
        state.* = shown;
        pushIf(w, h, "open", if (shown) "true" else "false");
    }
}

fn expander(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var o = w.options(h, ctx);
    const tag = o.tag;
    o.tag = null;
    var outer: dvui.BoxWidget = undefined;
    outer.init(@src(), .{ .dir = .vertical }, o);
    outer.drawBackground();
    const host = n.style.open == null;
    var open = n.style.open orelse hostOpen(w, h).*;
    const was = open;
    var ho: dvui.Options = .{ .id_extra = h, .tag = tag, .expand = .horizontal, .margin = .{} };
    if (o.color_text) |ct| ho.color_text = ct;
    if (n.flags.disabled) ho.tab_index = 0;
    _ = dvui.expander(@src(), n.style.title orelse "", .{ .expanded = &open }, ho);
    if (n.flags.disabled) open = was;
    if (open != was) {
        if (host) hostOpen(w, h).* = open;
        pushIf(w, h, "open", if (open) "true" else "false");
    }
    if (open) {
        var body: dvui.BoxWidget = undefined;
        const enter = widgets3.enterBegin(w, h, .vertical);
        body.init(@src(), .{ .dir = .vertical }, .{ .id_extra = h, .expand = .horizontal, .margin = .{}, .padding = .{ .x = 20 } });
        w.walkSeq(h, Walker.childCtx(n, ctx, .vertical, null));
        body.deinit();
        widgets3.enterEnd(enter);
    } else clearChildren(w, h);
    outer.deinit();
}

fn menuBar(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var m = dvui.menu(@src(), .horizontal, w.options(h, ctx));
    var cc = Walker.childCtx(n, ctx, .horizontal, null);
    cc.margin = .{};
    var c = n.first;
    while (c != NONE) : (c = w.tree.node(c).next) w.walkNode(c, cc);
    m.deinit();
}

/// A submenu entry: its items in a floating menu while it is active.
fn menu(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var o = w.options(h, ctx);
    const in_bar = n.parent != NONE and w.tree.node(n.parent).kind == .menu_bar;
    if (!in_bar and o.rect == null) o.expand = .horizontal;
    if (n.flags.disabled) o.tab_index = 0;
    if (dvui.menuItemLabel(@src(), n.style.title orelse "", .{ .submenu = true }, o)) |r| {
        var fw = dvui.floatingMenu(@src(), .{ .from = r }, .{ .id_extra = h });
        var cc = Walker.childCtx(n, ctx, .vertical, null);
        cc.margin = .{};
        var c = n.first;
        while (c != NONE) : (c = w.tree.node(c).next) w.walkNode(c, cc);
        fw.deinit();
    } else clearChildren(w, h);
}

fn menuItem(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var o = w.options(h, ctx);
    const in_bar = n.parent != NONE and w.tree.node(n.parent).kind == .menu_bar;
    if (!in_bar and o.expand == null and o.rect == null) o.expand = .horizontal;
    var mi = dvui.menuItem(@src(), .{}, o);
    const active = mi.activeRect() != null;
    var row: dvui.BoxWidget = undefined;
    row.init(@src(), .{ .dir = .horizontal }, .{ .id_extra = h, .expand = .horizontal, .margin = .{} });
    var cc = Walker.childCtx(n, ctx, .horizontal, null);
    const st = mi.style();
    if (st.color_text) |ct| cc.fg = ct.toColor();
    w.walkSeq(h, cc);
    if (n.style.accel) |a| {
        var lo = st.strip();
        lo.gravity_x = 1;
        lo.margin = .{ .x = 16 };
        lo.id_extra = h;
        if (cc.fg) |fg| lo.color_text = .{ .color = fg.opacity(0.65) };
        dvui.labelNoFmt(@src(), a, .{}, lo);
    }
    row.deinit();
    const mrect = mi.data().borderRectScale().r;
    mi.deinit();
    if (active and !n.flags.disabled) {
        if (w.tree.handlerOf(h, "click") != null) walk_mod.pointer.widgetClick(w, h, mrect);
        if (dvui.MenuWidget.current()) |m| m.close();
    }
}

fn contextMenu(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const target = childOf(w, h, null);
    const body = childOf(w, h, .overlay_body);
    var b: dvui.BoxWidget = undefined;
    b.init(@src(), .{ .dir = .vertical }, w.options(h, ctx));
    b.drawBackground();
    var cx = dvui.context(@src(), .{ .rect = b.data().borderRectScale().r }, .{ .id_extra = h });
    if (cx.activePoint()) |p| {
        var fw = dvui.floatingMenu(@src(), .{ .from = .fromPoint(p) }, .{ .id_extra = h });
        if (body != NONE) {
            var cc = Walker.childCtx(w.tree.node(body), ctx, .vertical, null);
            cc.margin = .{};
            w.tree.node(body).dirty = .{};
            var c = w.tree.node(body).first;
            while (c != NONE) : (c = w.tree.node(c).next) w.walkNode(c, cc);
        }
        fw.deinit();
    } else if (body != NONE) clearTree(w, body);
    cx.deinit();
    if (target != NONE and target != body) {
        var cc = Walker.childCtx(n, ctx, .vertical, null);
        cc.margin = .{};
        w.walkNode(target, cc);
    }
    b.deinit();
}

fn tabs(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    n.flags.value_dirty = false;
    var outer: dvui.BoxWidget = undefined;
    outer.init(@src(), .{ .dir = .vertical }, w.options(h, ctx));
    outer.drawBackground();
    var tb = dvui.tabs(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = h });
    var c = n.first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        const t = w.tree.node(c);
        if (t.kind != .tab) continue;
        const key = t.style.key orelse "";
        const selected = std.mem.eql(u8, key, n.value.items);
        var to: dvui.Options = .{ .tag = tagName(w, c) };
        if (n.flags.disabled) to.tab_index = 0;
        trackOpt(w, c, &to);
        const caption = w.joined(c);
        clearTree(w, c);
        if (tb.addTabLabel(selected, caption, to) and !selected) w.push(h, "change", key);
    }
    tb.deinit();
    // The content: the other children (the `switch` of the selected tab).
    var cc = Walker.childCtx(n, ctx, .vertical, null);
    cc.margin = .{};
    c = n.first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        if (w.tree.node(c).kind != .tab) w.walkNode(c, cc);
    }
    outer.deinit();
}

fn split(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const gop = w.wid.ratio.getOrPut(w.gpa, h) catch oom();
    if (!gop.found_existing or gop.value_ptr.gen != n.gen) gop.value_ptr.* = .{ .gen = n.gen, .v = 0.5 };
    const slot = &gop.value_ptr.v;
    if (n.flags.value_dirty) {
        n.flags.value_dirty = false;
        if (std.fmt.parseFloat(f32, n.value.items)) |v| {
            slot.* = std.math.clamp(v, 0, 1);
        } else |_| w.tree.check("<split> value: bad number \"{s}\"", .{n.value.items});
    }
    var ratio = slot.*;
    const before = ratio;
    var o = w.options(h, ctx);
    if (n.style.width == .fit and n.style.height == .fit and o.expand == null and o.rect == null) o.expand = .both;
    const dir: dvui.enums.Direction = if (n.style.axis == .y) .vertical else .horizontal;
    var p = dvui.paned(@src(), .{ .direction = dir, .collapsed_size = 0, .split_ratio = &ratio, .handle_size = 4, .handle_margin = 2 }, o);
    const first = childOf(w, h, null);
    const second = if (first == NONE) NONE else blk: {
        var c = w.tree.node(first).next;
        while (c != NONE and !Walker.drawn(w.tree.node(c).kind)) c = w.tree.node(c).next;
        break :blk c;
    };
    // Non-drawn children (anchors, subscriptions): their flags.
    var c = n.first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        if (c != first and c != second) clearTree(w, c);
    }
    const cc = Walker.childCtx(n, ctx, .vertical, null);
    inline for (.{ 0, 1 }) |side| {
        const kid = if (side == 0) first else second;
        const show = if (side == 0) p.showFirst() else p.showSecond();
        if (kid != NONE) {
            if (show) {
                var pane: dvui.BoxWidget = undefined;
                pane.init(@src(), .{ .dir = .vertical }, .{ .id_extra = side, .expand = .both, .margin = .{} });
                w.walkNode(kid, cc);
                pane.deinit();
            } else clearTree(w, kid);
        }
    }
    p.deinit();
    if (n.flags.disabled) ratio = before;
    slot.* = ratio;
    if (ratio != before) w.push(h, "change", std.fmt.allocPrint(w.arena.allocator(), "{d:.4}", .{ratio}) catch oom());
}

fn radioGroup(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    n.flags.value_dirty = false;
    var b: dvui.BoxWidget = undefined;
    var bo = w.options(h, ctx);
    // The accessible name goes to the radio group inside (the box has no role).
    const label = bo.label;
    bo.label = null;
    b.init(@src(), .{ .dir = .vertical }, bo);
    b.drawBackground();
    var g = dvui.radioGroup(@src(), .{}, .{ .id_extra = h, .label = label });
    const font = Walker.fontOf(&n.style, ctx);
    const fg = Walker.resolve(n.style.fg, ctx.tokens) orelse ctx.fg;
    var k: usize = 0;
    var c = n.first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        const opt = w.tree.node(c);
        if (opt.kind != .option) {
            clearTree(w, c);
            continue;
        }
        const key = opt.style.key orelse "";
        const active = std.mem.eql(u8, key, n.value.items);
        var ro: dvui.Options = .{ .id_extra = c, .tag = tagName(w, c), .tab_index = if (n.flags.disabled) 0 else null };
        if (k > 0 and n.style.gap > 0) ro.margin = .{ .y = n.style.gap };
        if (font) |f| ro.font = f;
        if (fg) |col| ro.color_text = .{ .color = col };
        trackOpt(w, c, &ro);
        const caption = w.joined(c);
        clearTree(w, c);
        if (dvui.radio(@src(), active, caption, ro) and !active) w.push(h, "change", key);
        k += 1;
    }
    g.deinit();
    b.deinit();
}

fn progress(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var o = w.options(h, ctx);
    if (n.style.width == .fit and o.expand == null and o.rect == null) o.expand = .horizontal;
    var col: ?dvui.Color = null;
    if (Walker.resolve(n.style.fg, ctx.tokens)) |c| col = c;
    dvui.progress(@src(), .{ .percent = n.style.fraction, .color = col }, o);
}

/// The bytes of image asset `name` (`Desktop.add_assets!`) when it can be drawn. A check line, once
/// per name, when the app did not add it; a line on standard error, once per added asset, when its
/// bytes are no picture or its size cannot be drawn (they can come from outside the app).
pub fn imageBytes(w: *Walker, name: []const u8) ?[]const u8 {
    const bytes = assets.get(name) orelse {
        if (firstReport(w, name, 0)) w.tree.check("<image> src: no asset \"{s}\" (add it with Desktop.add_assets! in init!)", .{name});
        return null;
    };
    var width: c_int = 0;
    var height: c_int = 0;
    var channels: c_int = 0;
    const len = std.math.cast(c_int, bytes.len) orelse 0;
    const is_picture = dvui.c.stbi_info_from_memory(bytes.ptr, len, &width, &height, &channels) == 1;
    if (is_picture and picture.drawable(width, height)) return bytes;
    if (firstReport(w, name, assets.generation(name))) {
        if (is_picture)
            std.debug.print("[host] the picture \"{s}\" is not drawn: its size is {d} x {d}. A side can have 1 to {d} pixels, and all {d}\n", .{ name, width, height, picture.max_side, picture.max_pixels })
        else
            std.debug.print("[host] the picture \"{s}\" is not drawn: {s}\n", .{ name, dvui.c.stbi_failure_reason() });
    }
    return null;
}

/// Whether asset `name` of this generation was not reported yet; it is from now on.
fn firstReport(w: *Walker, name: []const u8, generation: u32) bool {
    const got = w.wid.images.getOrPut(w.gpa, name) catch oom();
    if (!got.found_existing) got.key_ptr.* = w.gpa.dupe(u8, name) catch oom();
    if (got.found_existing and got.value_ptr.* == generation) return false;
    got.value_ptr.* = generation;
    return true;
}

fn image(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const o = w.options(h, ctx);
    const path = n.style.src orelse "";
    if (imageBytes(w, path)) |bytes| {
        imageFit(bytes, path, n.style.fit, o);
    } else _ = dvui.spacer(@src(), o);
}

/// DVUI's entypo icons by name (`-` and `_` both work).
const icons = blk: {
    @setEvalBranchQuota(100_000);
    const decls = std.meta.declarations(dvui.entypo);
    var kvs: [decls.len]struct { []const u8, []const u8 } = undefined;
    for (decls, 0..) |d, i| kvs[i] = .{ d, @field(dvui.entypo, d) };
    break :blk std.StaticStringMap([]const u8).initComptime(kvs);
};

pub fn iconBytes(name: []const u8) ?[]const u8 {
    var buf: [64]u8 = undefined;
    if (name.len > buf.len) return null;
    for (name, 0..) |ch, i| buf[i] = if (ch == '-') '_' else ch;
    return icons.get(buf[0..name.len]);
}

fn icon(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const name = n.style.icon orelse "";
    const o = w.options(h, ctx);
    const bytes = iconBytes(name) orelse {
        // Once per mount or change of the name (the walk cleared the flags already).
        if (w.last_dirty.layout) w.tree.check("<icon> name: no icon \"{s}\"", .{name});
        _ = dvui.spacer(@src(), o);
        return;
    };
    dvui.icon(@src(), name, bytes, .{}, o);
}

/// A link outside a label: a clickable label.
fn link(w: *Walker, h: u32, ctx: Ctx) void {
    var o = w.options(h, ctx);
    if (o.color_text == null) o.color_text = .{ .color = dvui.themeGet().focus };
    o.font = (o.font orelse dvui.Font.theme(.body)).withUnderline(.{});
    const text = w.joined(h);
    clearChildren(w, h);
    if (dvui.labelClick(@src(), "{s}", .{text}, .{}, o) and w.tree.handlerOf(h, "click") != null) walk_mod.pointer.widgetClick(w, h, null);
}

// ---------------------------------------------------------------- rich text

fn hasRuns(w: *Walker, h: u32) bool {
    var c = w.tree.node(h).first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        const k = w.tree.node(c).kind;
        if (k == .span or k == .text_link) return true;
    }
    return false;
}

/// A label with `span` or `text_link` children: one text layout, a run per text.
/// False when the label has plain text only (the walk draws it as before).
pub fn richLabel(w: *Walker, h: u32, ctx: Ctx) bool {
    if (!hasRuns(w, h)) return false;
    const n = w.tree.node(h);
    var o = w.options(h, ctx);
    if (o.background == null) o.background = false;
    var tl = dvui.textLayout(@src(), .{ .break_lines = n.style.wrap == .words }, o);
    const base: dvui.Options = .{ .font = o.font, .color_text = o.color_text };
    var c = n.first;
    while (c != NONE) : (c = w.tree.node(c).next) runs(w, tl, c, ctx, base);
    tl.deinit();
    clearChildren(w, h);
    return true;
}

fn runs(w: *Walker, tl: *dvui.TextLayoutWidget, h: u32, ctx: Ctx, base: dvui.Options) void {
    const n = w.tree.node(h);
    switch (n.kind) {
        .text => tl.addText(if (n.pkind == .hole_text) n.text.items else w.tree.protoOf(h).name, base),
        .span => {
            var o = base;
            var sctx = ctx;
            sctx.font = base.font;
            if (Walker.fontOf(&n.style, sctx)) |f| o.font = f;
            if (Walker.resolve(n.style.fg, ctx.tokens)) |col| o.color_text = .{ .color = col };
            if (Walker.resolve(n.style.bg, ctx.tokens)) |col| {
                o.color_fill = .{ .color = col };
                o.background = true;
            }
            var c = n.first;
            while (c != NONE) : (c = w.tree.node(c).next) runs(w, tl, c, ctx, o);
        },
        .text_link => {
            var o = base;
            o.color_text = .{ .color = dvui.themeGet().focus };
            o.font = (base.font orelse dvui.Font.theme(.body)).withUnderline(.{});
            const text = w.joined(h);
            const start = tl.insert_pt;
            const clicked = tl.addTextClick(text, o) != null;
            const end = tl.insert_pt;
            // A tag over the run when it stayed on one line (the drivers click it).
            if (end.y == start.y and end.x > start.x) {
                const r: dvui.Rect = .{ .x = start.x, .y = start.y, .w = end.x - start.x, .h = @max(1, tl.current_line_height) };
                const rs = tl.data().contentRectScale().rectToRectScale(r);
                dvui.tag(tagName(w, h), .{ .id = tl.data().id, .rect = rs.r, .visible = true });
            }
            if (clicked and w.tree.handlerOf(h, "click") != null) walk_mod.pointer.widgetClick(w, h, null);
        },
        else => {},
    }
}

// ---------------------------------------------------------------- select and slider

/// DVUI's dropdown over the `option` captions; every choice of the open menu is
/// tagged `n<select>o<k>` (the test drivers click it).
pub fn select(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    n.flags.value_dirty = false;
    var entries: std.ArrayList([]const u8) = .empty;
    var keys: std.ArrayList([]const u8) = .empty;
    const a = w.arena.allocator();
    var choice: usize = 0;
    var c = n.first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        if (w.tree.node(c).kind != .option) continue;
        const key = w.tree.node(c).style.key orelse "";
        if (std.mem.eql(u8, key, n.value.items)) choice = keys.items.len;
        keys.append(a, key) catch oom();
        entries.append(a, w.joined(c)) catch oom();
    }
    clearChildren(w, h);
    var o = w.options(h, ctx);
    w.widgetStates(&o, n, ctx.tokens);
    if (entries.items.len == 0) {
        _ = dvui.spacer(@src(), o);
        return;
    }
    var dd: dvui.DropdownWidget = undefined;
    dd.init(@src(), .{ .selected_index = choice, .label = entries.items[choice] }, o);
    var picked: ?usize = null;
    if (dd.dropped()) {
        for (entries.items, 0..) |e, i| {
            var mi = dd.addChoice();
            dvui.labelNoFmt(@src(), e, .{}, mi.data().options.strip().override(mi.style()));
            const tag = std.fmt.allocPrint(a, "n{d}o{d}", .{ h, i }) catch oom();
            dvui.tag(tag, .{ .id = mi.data().id, .rect = mi.data().rectScale().r, .visible = mi.data().visible() });
            if (mi.activeRect() != null) {
                dd.close();
                picked = i;
            }
            mi.deinit();
        }
    }
    dd.deinit();
    if (picked) |i| w.push(h, "change", keys.items[i]);
}

/// Keep a slider's widget data (frame arena) for the drivers' drags.
pub fn trackSlider(w: *Walker, h: u32, o: *dvui.Options) void {
    const wd = o.data_out orelse blk: {
        const d = w.arena.allocator().create(dvui.WidgetData) catch oom();
        o.data_out = d;
        break :blk d;
    };
    w.wid.sliders.put(w.gpa, h, wd) catch oom();
}

/// The physical point of a slider's track at `fraction` (from the last walk), or null.
pub fn sliderPoint(w: *Walker, h: u32, fraction: f64) ?dvui.Point.Physical {
    const wd = w.wid.sliders.get(h) orelse return null;
    const r = wd.contentRectScale().r;
    const knob = @min(r.w, r.h);
    const f: f32 = @floatCast(std.math.clamp(fraction, 0, 1));
    return .{ .x = r.x + knob / 2 + f * (r.w - knob), .y = r.y + r.h / 2 };
}

// ---------------------------------------------------------------- IME

/// The composing state of the entry `id` after this frame's text events: true while
/// the last one is a selected (preedit) text, false after a commit; null when no
/// text event is for it (keep the last state).
pub fn composing(id: dvui.Id) ?bool {
    var st: ?bool = null;
    for (dvui.events()) |*e| {
        if (e.evt != .text or e.target_widgetId != id) continue;
        switch (e.evt.text.action) {
            .value => |v| st = v.selected and v.txt.len > 0,
            else => {},
        }
    }
    return st;
}

// ---------------------------------------------------------------- keys

const Spec = struct { key: dvui.enums.Key, ctrl: bool = false, shift: bool = false, alt: bool = false, cmd: bool = false };

fn keyOf(name: []const u8) ?dvui.enums.Key {
    const eq = std.mem.eql;
    if (name.len == 1 and name[0] >= '0' and name[0] <= '9') {
        const digits = [_]dvui.enums.Key{ .zero, .one, .two, .three, .four, .five, .six, .seven, .eight, .nine };
        return digits[name[0] - '0'];
    }
    if (eq(u8, name, "esc")) return .escape;
    if (eq(u8, name, "del")) return .delete;
    return std.meta.stringToEnum(dvui.enums.Key, name);
}

/// "ctrl+shift+s" (any order of the modifiers, the key last).
pub fn parseSpec(s: []const u8) ?Spec {
    var out: Spec = .{ .key = .unknown };
    var it = std.mem.splitScalar(u8, s, '+');
    var last: []const u8 = "";
    while (it.next()) |part| {
        if (it.peek() == null) {
            last = part;
            break;
        }
        const eq = std.mem.eql;
        if (eq(u8, part, "mod")) {
            if (platform.mod_is_command) out.cmd = true else out.ctrl = true;
        } else if (eq(u8, part, "ctrl")) out.ctrl = true else if (eq(u8, part, "shift")) out.shift = true else if (eq(u8, part, "alt")) out.alt = true else if (eq(u8, part, "cmd") or eq(u8, part, "meta")) out.cmd = true else return null;
    }
    out.key = keyOf(last) orelse return null;
    return out;
}

fn matches(sp: Spec, ke: dvui.Event.Key) bool {
    const m = ke.mod;
    return sp.key == ke.code and
        sp.ctrl == (m.has(.lcontrol) or m.has(.rcontrol)) and
        sp.shift == (m.has(.lshift) or m.has(.rshift)) and
        sp.alt == (m.has(.lalt) or m.has(.ralt)) and
        sp.cmd == (m.has(.lcommand) or m.has(.rcommand));
}

const KeySub = struct { node: u32, block: u64, index: u32, spec: ?Spec, text: []const u8 = "" };

/// After the walk: key presses that no widget took go to the shortcuts.
pub fn afterWalk(w: *Walker) void {
    tasks.gpuFrameEnd(w.tree);
    keySubs(w, .after, NONE);
    navGestures();
    schemeSubs(w);
    mediaSubs(w);
}

/// DV3: the Back and Forward gestures of the router (Blitz's rule): Alt+Left and Alt+Right that no
/// widget and no key subscription took, and mouse buttons 4 and 5. The walk moves the history
/// after the frame's records (`nav.takeGestures`, `walk.zig` `dispatchQueued`).
fn navGestures() void {
    const win_wd = dvui.currentWindow().data();
    for (dvui.events()) |*e| {
        if (e.handled) continue;
        const n: ?i64 = switch (e.evt) {
            .key => |ke| blk: {
                if (ke.action != .down and ke.action != .repeat) break :blk null;
                const m = ke.mod;
                const alt = m.has(.lalt) or m.has(.ralt);
                const other = m.has(.lcontrol) or m.has(.rcontrol) or m.has(.lshift) or m.has(.rshift) or m.has(.lcommand) or m.has(.rcommand);
                break :blk navhost.keyGesture(alt, other, switch (ke.code) {
                    .left => .left,
                    .right => .right,
                    else => .other,
                });
            },
            .mouse => |me| if (me.action == .press) navhost.buttonGesture(switch (me.button) {
                .four => 4,
                .five => 5,
                else => 0,
            }) else null,
            else => null,
        };
        if (n) |go| {
            navhost.gesture(go);
            e.handle(@src(), win_wd);
        }
    }
}

/// Batch 3B: the key subscriptions of child OS window `win`, in its own frame
/// (windows.zig, around the child's walk).
pub fn childKeys(w: *Walker, win: u32, before: bool) void {
    keySubs(w, if (before) .before else .after, win);
    if (!before) navGestures();
}

/// The window whose key events a subscription node gets: its nearest window when
/// that is a child OS window, else the main one (NONE).
fn keyWin(w: *Walker, node: u32) u32 {
    if (!windows_mod.os_windows) return NONE;
    const wn = windowNodeOf(w, node);
    if (wn == NONE or wn == w.win.main) return NONE;
    return if (w.win.children.contains(wn)) wn else NONE;
}

/// Key presses to the key subscriptions, in two passes. **Before the walk** a press
/// with Ctrl, Alt or Cmd, or a function key, goes to the `shortcut`s that match it
/// (and no widget sees it), unless it is one of DVUI's own keybinds (copy, cut,
/// paste, select all, word moves, ...): a text entry takes every other key, so
/// `ctrl+s` would never reach a shortcut while one has the focus. **After the walk**
/// a press that no widget took goes to the matching `shortcut`s, else to the
/// `on_key_down` subscriptions. Tab and modifier keys never.
fn keySubs(w: *Walker, phase: enum { before, after }, win: u32) void {
    if (w.tree.subs.count() == 0) return;
    var any_key = false;
    for (dvui.events()) |*e| {
        if (e.evt == .key and !e.handled) any_key = true;
    }
    if (!any_key) return;
    const a = w.arena.allocator();
    var subs: std.ArrayList(KeySub) = .empty;
    var it = w.tree.subs.iterator();
    while (it.next()) |e| {
        const rec = e.value_ptr.*;
        if (rec.task) continue;
        // Batch 3B: only the subscriptions of the window whose events these are.
        if (keyWin(w, rec.node) != win) continue;
        const key = e.key_ptr.*;
        const block = key.block;
        const index = key.index;
        if (std.mem.startsWith(u8, rec.arg, "shortcut\n")) {
            const spec = parseSpec(rec.arg["shortcut\n".len..]) orelse {
                if (phase == .after) w.tree.check("<key> shortcut: bad keys \"{s}\"", .{rec.arg["shortcut\n".len..]});
                continue;
            };
            subs.append(a, .{ .node = rec.node, .block = block, .index = index, .spec = spec, .text = rec.arg["shortcut\n".len..] }) catch oom();
        } else if (phase == .after and std.mem.startsWith(u8, rec.arg, "keydown\n")) {
            subs.append(a, .{ .node = rec.node, .block = block, .index = index, .spec = null }) catch oom();
        }
    }
    if (subs.items.len == 0) return;
    // Node order: stable and deterministic.
    std.mem.sort(KeySub, subs.items, {}, struct {
        fn lt(_: void, x: KeySub, y: KeySub) bool {
            return x.node < y.node;
        }
    }.lt);
    const cw = dvui.currentWindow();
    const win_wd = cw.data();
    for (dvui.events()) |*e| {
        if (e.handled or e.evt != .key) continue;
        const ke = e.evt.key;
        if (ke.action != .down and ke.action != .repeat) continue;
        if (ke.code == .tab or ke.code.isModifier()) continue;
        if (phase == .before) {
            const m = ke.mod;
            const fkey = @backingInt(ke.code) >= @backingInt(dvui.enums.Key.f1) and @backingInt(ke.code) <= @backingInt(dvui.enums.Key.f25);
            const modded = m.has(.lcontrol) or m.has(.rcontrol) or m.has(.lalt) or m.has(.ralt) or m.has(.lcommand) or m.has(.rcommand);
            if (!fkey and !modded) continue;
            var kit = cw.keybinds.valueIterator();
            const dvui_key = while (kit.next()) |kb| {
                if (ke.matchKeyBind(kb.*)) break true;
            } else false;
            if (dvui_key) continue;
        }
        var took = false;
        for (subs.items) |s| {
            const sp = s.spec orelse continue;
            if (!matches(sp, ke)) continue;
            queueSub(w, s, s.text);
            took = true;
        }
        if (!took and phase == .after) {
            const m = ke.mod;
            var flags: u8 = 0;
            if (m.has(.lcontrol) or m.has(.rcontrol)) flags |= 1;
            if (m.has(.lshift) or m.has(.rshift)) flags |= 2;
            if (m.has(.lalt) or m.has(.ralt)) flags |= 4;
            if (m.has(.lcommand) or m.has(.rcommand)) flags |= 8;
            if (ke.action == .repeat) flags |= 16;
            const name = @tagName(ke.code);
            const data = std.fmt.allocPrint(a, "{s}\t{s}\t{d}", .{ name, name, flags }) catch oom();
            for (subs.items) |s| {
                if (s.spec != null) continue;
                queueSub(w, s, data);
                took = true;
            }
        }
        if (took) e.handle(@src(), win_wd);
    }
}

fn queueSub(w: *Walker, s: KeySub, data: []const u8) void {
    const a = w.arena.allocator();
    const line = std.fmt.allocPrint(a, "keydown key {s}", .{data}) catch oom();
    w.queue.append(w.gpa, .{ .node = s.node, .block = s.block, .handler = s.index, .event = "keydown", .data = a.dupe(u8, data) catch oom(), .line = line, .sub = true }) catch oom();
}

// ---------------------------------------------------------------- batch 3B

/// Column widths of a `grid_cols` grid or a `table` (by node): the natural width of
/// each column's cells measured in the last frame (for `Fit`), the widths of this
/// frame, and a table's sort state.
pub const Cols = struct {
    gen: u32,
    /// The widest cell per column, last frame (logical px) and this frame.
    nat: std.ArrayList(f32) = .empty,
    cur: std.ArrayList(f32) = .empty,
    /// This frame's widths; `fit[i]`: the column is `Fit` (a min width, no max).
    widths: std.ArrayList(f32) = .empty,
    fit: std.ArrayList(bool) = .empty,
    sort_col: ?usize = null,
    sort_desc: bool = false,

    fn deinit(c: *Cols, gpa: Allocator) void {
        c.nat.deinit(gpa);
        c.cur.deinit(gpa);
        c.widths.deinit(gpa);
        c.fit.deinit(gpa);
    }
};

/// Host state of the batch 3B widgets (in `State.b3`).
pub const State3 = struct {
    cols: std.AutoHashMapUnmanaged(u32, *Cols) = .empty,
    /// The last scheme sent to each `on_scheme` subscription.
    scheme_sent: std.AutoHashMapUnmanaged(tree_mod.SubKey, bool) = .empty,

    pub fn deinit(s: *State3, gpa: Allocator) void {
        var it = s.cols.valueIterator();
        while (it.next()) |v| {
            v.*.deinit(gpa);
            gpa.destroy(v.*);
        }
        s.cols.deinit(gpa);
        s.scheme_sent.deinit(gpa);
    }
};

fn colsOf(w: *Walker, h: u32) *Cols {
    const gen = w.tree.node(h).gen;
    const gop = w.wid.b3.cols.getOrPut(w.gpa, h) catch oom();
    if (!gop.found_existing) {
        gop.value_ptr.* = w.gpa.create(Cols) catch oom();
        gop.value_ptr.*.* = .{ .gen = gen };
    } else if (gop.value_ptr.*.gen != gen) {
        gop.value_ptr.*.deinit(w.gpa);
        gop.value_ptr.*.* = .{ .gen = gen };
    }
    return gop.value_ptr.*;
}

/// This frame's column widths from the sizes (`col_sizes`, else `n` equal `Fill`s),
/// the content width `avail` and the gap: `Px` as given, `Pct` of `avail`, `Fit` the
/// widest cell of the last frame, `Fill` an equal share of the rest.
fn layoutCols(w: *Walker, c: *Cols, sizes: ?[]const u8, n_default: usize, avail: f32, gap: f32) void {
    var list: [64]props.Size = undefined;
    var n: usize = 0;
    if (sizes) |src| {
        var it = std.mem.tokenizeScalar(u8, src, ' ');
        while (it.next()) |x| {
            if (n == list.len) break;
            list[n] = props.size(x) orelse .fill;
            n += 1;
        }
    } else {
        n = @min(@max(n_default, 1), list.len);
        @memset(list[0..n], .fill);
    }
    c.widths.resize(w.gpa, n) catch oom();
    c.fit.resize(w.gpa, n) catch oom();
    if (c.nat.items.len != n) {
        c.nat.resize(w.gpa, n) catch oom();
        @memset(c.nat.items, 0);
    }
    c.cur.resize(w.gpa, n) catch oom();
    @memset(c.cur.items, 0);
    var fixed: f32 = 0;
    var fills: f32 = 0;
    for (list[0..n], 0..) |sz, i| {
        c.fit.items[i] = sz == .fit;
        const v: f32 = switch (sz) {
            .px => |p| p,
            .pct => |p| avail * p / 100,
            .fit => c.nat.items[i],
            .fill => blk: {
                fills += 1;
                break :blk 0;
            },
        };
        c.widths.items[i] = v;
        fixed += v;
    }
    const gaps = gap * @as(f32, @floatFromInt(n -| 1));
    const share = if (fills > 0) @max(0, avail - fixed - gaps) / fills else 0;
    for (list[0..n], 0..) |sz, i| {
        if (sz == .fill) c.widths.items[i] = share;
    }
}

/// After the cells: the measured widths become next frame's; a change asks for a frame.
fn settleCols(c: *Cols) void {
    var changed = false;
    for (c.cur.items, 0..) |v, i| {
        if (c.fit.items[i] and @abs(v - c.nat.items[i]) > 0.25) {
            c.nat.items[i] = v;
            changed = true;
        }
    }
    if (changed) dvui.refresh(null, @src(), null);
}

/// One cell: a box of the column's width (a min width only for `Fit`), the child in
/// it placed by `gx` on x, its natural width measured for the column.
fn cell(w: *Walker, c: *Cols, i: usize, kid: u32, cc: Ctx, margin: dvui.Rect, gx: ?f32, id: usize) void {
    const wd = if (i < c.widths.items.len) c.widths.items[i] else 0;
    const fit = i < c.fit.items.len and c.fit.items[i];
    var cb: dvui.BoxWidget = undefined;
    cb.init(@src(), .{ .dir = .horizontal }, .{
        .name = "Cell",
        .id_extra = id,
        .margin = margin,
        .expand = .vertical,
        .min_size_content = .{ .w = wd },
        .max_size_content = if (fit) null else .{ .w = wd, .h = dvui.max_float_safe },
    });
    const scale = cb.data().contentRectScale().s;
    var c2 = cc;
    c2.dir = .horizontal;
    c2.margin = .{};
    c2.cell_x = gx;
    w.walkNode(kid, c2);
    var buf: [16]u8 = undefined;
    // Its min size (what it asks for, whatever room it got; logical px).
    if (dvui.tagGet(std.fmt.bufPrint(&buf, "n{d}", .{kid}) catch unreachable)) |td| {
        const ms = if (dvui.minSizeGet(td.id)) |m| m.w else td.rect.w / @max(scale, 0.0001);
        if (i < c.cur.items.len) c.cur.items[i] = @max(c.cur.items[i], ms);
    }
    cb.deinit();
}

fn gapX(k: usize, gap: f32) dvui.Rect {
    return if (k > 0 and gap > 0) .{ .x = gap } else .{};
}

/// A grid with per-column sizes (`grid_cols`), or a grid whose cells are placed on x
/// by `justify` (Center, End): rows of cells sized by `layoutCols`. Called inside the
/// grid's box (walk.zig `walkContainer`).
pub fn gridCols(w: *Walker, h: u32, cc: Ctx) void {
    const n = w.tree.node(h);
    const s = &n.style;
    const c = colsOf(w, h);
    const avail = dvui.parentGet().data().contentRect().w;
    layoutCols(w, c, s.col_sizes, s.cols, avail, s.gap);
    const cols = @max(c.widths.items.len, 1);
    const gx: ?f32 = switch (s.justify) {
        .center => 0.5,
        .end => 1,
        else => null,
    };
    var kids: std.ArrayList(u32) = .empty;
    const a = w.arena.allocator();
    var ch = n.first;
    while (ch != NONE) : (ch = w.tree.node(ch).next) {
        if (Walker.drawn(w.tree.node(ch).kind)) kids.append(a, ch) catch oom() else w.walkNode(ch, cc);
    }
    const rows = (kids.items.len + cols - 1) / cols;
    for (0..rows) |r| {
        var row: dvui.BoxWidget = undefined;
        row.init(@src(), .{ .dir = .horizontal }, .{ .name = "GridRow", .id_extra = r, .margin = if (r > 0) .{ .y = s.gap } else .{} });
        for (0..cols) |k| {
            const i = r * cols + k;
            if (i >= kids.items.len) break;
            cell(w, c, k, kids.items[i], cc, gapX(k, s.gap), gx, k);
        }
        row.deinit();
    }
    settleCols(c);
}

/// A table: a vertical box (the node's look, expanding by default), the header row,
/// then the rows' scroll; every `tr` below lays out its cells with this frame's widths.
fn table(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var o = w.options(h, ctx);
    // A table is as wide as its parent unless sized (and as tall, unless sized).
    if (n.style.width == .fit and o.rect == null) o.expand = if (n.style.height == .fit or o.expand == .vertical or o.expand == .both) .both else .horizontal;
    var b: dvui.BoxWidget = undefined;
    b.init(@src(), .{ .dir = .vertical }, o);
    b.drawBackground();
    const c = colsOf(w, h);
    // The rows' scroll bar takes some width: the header and the rows use the same.
    const avail = @max(0, b.data().contentRect().w - 12);
    // Widgets 3: dragged column widths (host or model) as `Px` sizes.
    layoutCols(w, c, widgets3.tableSizes(w, h, n.style.col_sizes), 1, avail, n.style.gap);
    var cc = Walker.childCtx(n, ctx, .vertical, null);
    cc.table = h;
    var ch = n.first;
    while (ch != NONE) : (ch = w.tree.node(ch).next) w.walkNode(ch, cc);
    b.deinit();
    settleCols(c);
}

fn tableCols(w: *Walker, ctx: Ctx) ?*Cols {
    if (ctx.table == NONE) return null;
    const c = w.wid.b3.cols.get(ctx.table) orelse return null;
    return if (c.gen == w.tree.node(ctx.table).gen) c else null;
}

/// The header row: one button per `th`, with the sort arrow; a click is a `sort`
/// record of the table (`i\tasc|desc`, a second click on the same column flips it).
fn tableHead(w: *Walker, h: u32, ctx: Ctx) void {
    const c = tableCols(w, ctx) orelse return w.walkContainer(h, ctx);
    const tnode = w.tree.node(ctx.table);
    var row: dvui.BoxWidget = undefined;
    var o = w.options(h, ctx);
    o.expand = .horizontal;
    row.init(@src(), .{ .dir = .horizontal }, o);
    row.drawBackground();
    var k: usize = 0;
    var ch = w.tree.node(h).first;
    while (ch != NONE) : (ch = w.tree.node(ch).next) {
        if (w.tree.node(ch).kind != .th) {
            clearTree(w, ch);
            continue;
        }
        const wd = if (k < c.widths.items.len) c.widths.items[k] else 0;
        const title = w.joined(ch);
        clearTree(w, ch);
        // Widgets 3: a resizable table's cell is a box (tag `n<th>`) of the button and
        // a 6 px drag handle at its right.
        const rz = widgets3.resizable(w, ctx.table);
        var cellbox: dvui.BoxWidget = undefined;
        if (rz) cellbox.init(@src(), .{ .dir = .horizontal }, .{ .name = "HeadCell", .tag = tagName(w, ch), .id_extra = ch, .margin = gapX(k, tnode.style.gap), .padding = .{}, .min_size_content = .{ .w = wd }, .max_size_content = .{ .w = wd, .h = dvui.max_float_safe } });
        const bw_w = if (rz) @max(0, wd - 8 - 6) else @max(0, wd - 8);
        var bo: dvui.Options = .{
            .tag = if (rz) null else tagName(w, ch),
            .id_extra = ch,
            .margin = if (rz) .{} else gapX(k, tnode.style.gap),
            .min_size_content = .{ .w = bw_w },
            .max_size_content = .{ .w = bw_w, .h = dvui.max_float_safe },
            .padding = .{ .x = 4, .y = 2, .w = 4, .h = 2 },
            .corners = .all(0),
        };
        trackOpt(w, ch, &bo);
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, bo);
        bw.processEvents();
        bw.drawBackground();
        const hfont = (ctx.font orelse dvui.Font.theme(.body)).withWeight(.bold);
        // The sort arrow is an icon: the theme's fonts have no triangle glyph.
        const arrow_h = hfont.textSize("M").h * 0.7;
        {
            var line: dvui.BoxWidget = undefined;
            line.init(@src(), .{ .dir = .horizontal }, .{ .id_extra = ch, .margin = .{}, .padding = .{}, .gravity_x = widgets3.colAlign(w, ctx.table, k) });
            defer line.deinit();
            dvui.label(@src(), "{s}", .{title}, .{ .id_extra = ch, .margin = .{}, .padding = .{}, .font = hfont });
            if (c.sort_col == k)
                dvui.icon(@src(), "sort", if (c.sort_desc) dvui.entypo.triangle_down else dvui.entypo.triangle_up, .{}, .{ .id_extra = ch, .gravity_y = 0.5, .margin = .{ .x = 4 }, .padding = .{}, .min_size_content = .{ .h = arrow_h } });
        }
        // A `Fit` column is at least as wide as its title with a sort arrow (the
        // width does not jump on a sort), padding included.
        if (k < c.cur.items.len) {
            const tw = hfont.textSize(title).w + 4 + arrow_h + 8 + @as(f32, if (rz) 6 else 0);
            c.cur.items[k] = @max(c.cur.items[k], tw);
        }
        const clicked = bw.clicked();
        bw.deinit();
        if (rz) {
            widgets3.colHandle(w, ctx.table, k, wd);
            cellbox.deinit();
        }
        if (clicked) {
            c.sort_desc = c.sort_col == k and !c.sort_desc;
            c.sort_col = k;
            w.push(ctx.table, "sort", std.fmt.allocPrint(w.arena.allocator(), "{d}\t{s}", .{ k, if (c.sort_desc) "desc" else "asc" }) catch oom());
        }
        k += 1;
    }
    row.deinit();
}

/// A row of a table: its cells with the table's column widths.
fn tableRow(w: *Walker, h: u32, ctx: Ctx) void {
    const c = tableCols(w, ctx) orelse return w.walkContainer(h, ctx);
    const n = w.tree.node(h);
    const tnode = w.tree.node(ctx.table);
    var o = w.options(h, ctx);
    o.expand = .horizontal;
    var row: dvui.BoxWidget = undefined;
    row.init(@src(), .{ .dir = .horizontal }, o);
    row.drawBackground();
    const cc = Walker.childCtx(n, ctx, .horizontal, null);
    var k: usize = 0;
    var ch = n.first;
    while (ch != NONE) : (ch = w.tree.node(ch).next) {
        if (!Walker.drawn(w.tree.node(ch).kind)) {
            w.walkNode(ch, cc);
            continue;
        }
        cell(w, c, k, ch, cc, gapX(k, tnode.style.gap), widgets3.colAlign(w, ctx.table, k), k);
        k += 1;
    }
    row.deinit();
}

/// A number of the shapes wire.
fn f32Of(s: ?[]const u8) ?f32 {
    return std.fmt.parseFloat(f32, s orelse return null) catch null;
}

/// A color of the shapes wire (`-`: the text color).
fn shapeColor(s: ?[]const u8, ctx: Ctx) dvui.Color {
    const v = s orelse "-";
    if (!std.mem.eql(u8, v, "-")) {
        if (props.color(v)) |pc| if (Walker.resolve(pc, ctx.tokens)) |c| return c;
    }
    return ctx.fg orelse dvui.themeGet().text;
}

/// A canvas: a box (the node's look; 200 x 120 unless sized) whose shapes are drawn
/// from the `shapes` value (parsed in the frame; a bad line is skipped and reported
/// once per change), clipped to it. Its pointer events are any node's (EV8, `pointer.zig`).
fn canvas(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var o = w.options(h, ctx);
    if (o.min_size_content == null) o.min_size_content = .{ .w = 200, .h = 120 };
    var b: dvui.BoxWidget = undefined;
    b.init(@src(), .{ .dir = .vertical }, o);
    b.drawBackground();
    const rs = b.data().contentRectScale();
    const prev = dvui.clip(rs.r);
    if (n.style.gpu.len > 0) gpuCanvas(n.style.gpu, rs);
    const cc = Walker.childCtx(n, ctx, .vertical, null);
    const lifo = dvui.currentWindow().lifo();
    var bad: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, n.style.shapes, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        if (!drawShape(line, rs, cc, lifo)) bad = bad orelse line;
    }
    if (bad) |l| if (w.last_dirty.paint) w.tree.check("<canvas> shapes: bad shape \"{s}\"", .{l});
    dvui.clipSet(prev);
    b.deinit();
}

/// The DVUI GPU host (`window-gpu`, gpu_backend.zig) draws the surface textures itself.
const gpu_host = @hasDecl(dvui.backend, "gpu_host");

/// A canvas with a `gpu` name: its size in device pixels goes to the surface (`tasks.gpuSurface`),
/// and the GPU host draws the surface's texture over the box, in DVUI's pass, as the queue left it
/// (docs/design/gpu-worker-design.md 6.11).
fn gpuCanvas(name: []const u8, rs: dvui.RectScale) void {
    const pw: u32 = @intFromFloat(@max(@round(rs.r.w), 1));
    const ph: u32 = @intFromFloat(@max(@round(rs.r.h), 1));
    if (tasks.gameSurface()) |s| if (std.mem.eql(u8, s, name)) {
        controls.setSurface(.{ .x = rs.r.x, .y = rs.r.y, .w = rs.r.w, .h = rs.r.h });
    };
    if (tasks.gpuKnownSize(name)) |k| {
        if (k[0] != pw or k[1] != ph) tasks.gpuSurface(name, pw, ph, 1);
    } else tasks.gpuSurface(name, pw, ph, 0);
    if (comptime gpu_host) {
        // A texture of an old size stays, scaled, until the app writes one of the new size (6.6).
        const handle = tasks.gpuHandle(name) orelse return;
        dvui.renderTexture(dvui.backend.canvasTexture(handle, pw, ph), rs, .{}) catch {};
    }
}

fn pt(rs: dvui.RectScale, x: f32, y: f32) dvui.Point.Physical {
    return .{ .x = rs.r.x + x * rs.s, .y = rs.r.y + y * rs.s };
}

fn drawShape(line: []const u8, rs: dvui.RectScale, ctx: Ctx, lifo: Allocator) bool {
    var it = std.mem.tokenizeScalar(u8, line, ' ');
    const kind = it.next() orelse return false;
    const k = kind[0];
    switch (k) {
        'R', 'F' => {
            var v: [4]f32 = undefined;
            for (&v) |*x| x.* = f32Of(it.next()) orelse return false;
            const width: f32 = if (k == 'F') f32Of(it.next()) orelse return false else 0;
            const col = shapeColor(it.next(), ctx);
            const r: dvui.Rect.Physical = .{ .x = rs.r.x + v[0] * rs.s, .y = rs.r.y + v[1] * rs.s, .w = v[2] * rs.s, .h = v[3] * rs.s };
            if (k == 'R') r.fill(.{}, .{ .color = .{ .color = col }, .fade = 1 }) else r.stroke(.{}, .{ .thickness = width * rs.s, .color = .{ .color = col } });
        },
        'L' => {
            var v: [5]f32 = undefined;
            for (&v) |*x| x.* = f32Of(it.next()) orelse return false;
            const col = shapeColor(it.next(), ctx);
            var p = dvui.Path.Builder.init(lifo);
            defer p.deinit();
            p.addPoint(pt(rs, v[0], v[1]));
            p.addPoint(pt(rs, v[2], v[3]));
            p.build().stroke(.{ .thickness = v[4] * rs.s, .color = .{ .color = col }, .endcap_style = .square });
        },
        'C' => {
            var v: [3]f32 = undefined;
            for (&v) |*x| x.* = f32Of(it.next()) orelse return false;
            const col = shapeColor(it.next(), ctx);
            var p = dvui.Path.Builder.init(lifo);
            defer p.deinit();
            p.addArc(pt(rs, v[0], v[1]), v[2] * rs.s, std.math.pi * 2, 0, true);
            p.build().fillConvex(.{ .color = .{ .color = col }, .fade = 1 });
        },
        'P', 'G' => {
            const width: f32 = if (k == 'P') f32Of(it.next()) orelse return false else 0;
            const col = shapeColor(it.next(), ctx);
            var p = dvui.Path.Builder.init(lifo);
            defer p.deinit();
            var count: usize = 0;
            while (it.next()) |xs| {
                const x = f32Of(xs) orelse return false;
                const y = f32Of(it.next()) orelse return false;
                p.addPoint(pt(rs, x, y));
                count += 1;
            }
            // Fewer than two points draw nothing (a line being drawn), not an error.
            if (count < 2) return true;
            if (k == 'P') p.build().stroke(.{ .thickness = width * rs.s, .color = .{ .color = col } }) else p.build().fillConvex(.{ .color = .{ .color = col }, .fade = 1 });
        },
        'T' => {
            const x = f32Of(it.next()) orelse return false;
            const y = f32Of(it.next()) orelse return false;
            const col = shapeColor(it.next(), ctx);
            const text = it.rest();
            dvui.renderText(.{ .font = ctx.font orelse dvui.Font.theme(.body), .text = text, .rs = rs, .p = pt(rs, x, y), .color = col }) catch {};
        },
        else => return false,
    }
    return true;
}

/// A plot: DVUI's plot with one line per series (`color\tlabel\tx y x y ...`).
fn plot(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var o = w.options(h, ctx);
    if (o.min_size_content == null) o.min_size_content = .{ .w = 240, .h = 140 };
    const cc = Walker.childCtx(n, ctx, .vertical, null);
    var p = dvui.plot(@src(), .{ .border_thick = 1 }, o);
    var lines = std.mem.splitScalar(u8, n.style.series, '\n');
    while (lines.next()) |line| {
        var parts = std.mem.splitScalar(u8, line, '\t');
        const col = shapeColor(parts.next(), cc);
        _ = parts.next(); // the label (not drawn by DVUI's plot)
        var it = std.mem.tokenizeScalar(u8, parts.rest(), ' ');
        var s = p.line();
        while (it.next()) |xs| {
            const x = std.fmt.parseFloat(f64, xs) catch break;
            const y = std.fmt.parseFloat(f64, it.next() orelse break) catch break;
            s.point(x, y);
        }
        s.stroke(1.5, col);
        s.deinit();
    }
    p.deinit();
}

/// A reorder list: DVUI's reorder widget; each drawn child in a reorderable with a
/// drag handle (tag `n<child>d`) at its start; a drop is a `reorder` record
/// (`from\tbefore`, indices of the drawn children).
fn reorder(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var ro: dvui.ReorderWidget = undefined;
    ro.init(@src(), .{}, w.options(h, ctx));
    ro.processEvents();
    // The reorder widget gives every child its whole rect: a column inside lays them out.
    var col: dvui.BoxWidget = undefined;
    col.init(@src(), .{ .dir = .vertical }, .{ .expand = .both, .margin = .{}, .padding = .{} });
    var cc = Walker.childCtx(n, ctx, .vertical, null);
    cc.margin = .{};
    var removed: ?usize = null;
    var before: ?usize = null;
    var k: usize = 0;
    var ch = n.first;
    while (ch != NONE) : (ch = w.tree.node(ch).next) {
        if (!Walker.drawn(w.tree.node(ch).kind)) {
            w.walkNode(ch, cc);
            continue;
        }
        const r = ro.reorderable(@src(), .{}, .{ .id_extra = ch, .expand = .horizontal, .margin = if (k > 0 and n.style.gap > 0) .{ .y = n.style.gap } else .{} });
        if (r.removed()) removed = k else if (r.insertBefore()) before = k;
        var row: dvui.BoxWidget = undefined;
        row.init(@src(), .{ .dir = .horizontal }, .{ .id_extra = ch, .expand = .horizontal, .margin = .{} });
        var buf: [24]u8 = undefined;
        const htag = w.arena.allocator().dupe(u8, std.fmt.bufPrint(&buf, "n{d}d", .{ch}) catch unreachable) catch oom();
        _ = dvui.ReorderWidget.draggable(@src(), .{ .reorderable = r }, .{ .id_extra = ch, .tag = htag, .gravity_y = 0.5, .min_size_content = .{ .w = 12, .h = 12 }, .margin = .{ .w = 4 } });
        var c2 = cc;
        c2.dir = .horizontal;
        w.walkNode(ch, c2);
        row.deinit();
        r.deinit();
        k += 1;
    }
    if (ro.needFinalSlot()) {
        const r = ro.reorderable(@src(), .{ .last_slot = true }, .{ .id_extra = k + 1 });
        if (r.insertBefore()) before = k;
        r.deinit();
    }
    col.deinit();
    ro.deinit();
    if (removed) |f| if (before) |t| {
        if (t != f and t != f + 1) w.push(h, "reorder", std.fmt.allocPrint(w.arena.allocator(), "{d}\t{d}", .{ f, t }) catch oom());
    };
}

/// Toasts: a column of the children in a floating layer at the bottom right of the
/// window, above everything (nothing when there are none).
fn toasts(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    var any = false;
    var ch = n.first;
    while (ch != NONE) : (ch = w.tree.node(ch).next) {
        if (Walker.drawn(w.tree.node(ch).kind)) any = true;
    }
    var cc = Walker.childCtx(n, ctx, .vertical, null);
    cc.margin = .{};
    if (!any) {
        ch = n.first;
        while (ch != NONE) : (ch = w.tree.node(ch).next) w.walkNode(ch, cc);
        return;
    }
    const wr = dvui.windowRectPixels();
    const m = 12 * dvui.windowNaturalScale();
    var fl: dvui.FloatingWidget = undefined;
    fl.init(@src(), .{ .from = .{ .x = wr.x + wr.w - m, .y = wr.y + wr.h - m }, .from_gravity_x = 0, .from_gravity_y = 0 }, .{ .id_extra = h });
    var b: dvui.BoxWidget = undefined;
    var o = floatingOpts(w, h, ctx);
    o.expand = null;
    b.init(@src(), .{ .dir = .vertical }, o);
    var k: usize = 0;
    ch = n.first;
    while (ch != NONE) : (ch = w.tree.node(ch).next) {
        var c2 = cc;
        if (Walker.drawn(w.tree.node(ch).kind)) {
            if (k > 0) c2.margin = .{ .y = @max(n.style.gap, 6) };
            k += 1;
        }
        w.walkNode(ch, c2);
    }
    b.deinit();
    fl.deinit();
}

/// The nearest `window` node around `h` (NONE: none).
pub fn windowNodeOf(w: *Walker, h: u32) u32 {
    var p = h;
    while (p != NONE and p != 0) : (p = w.tree.node(p).parent) {
        if (w.tree.node(p).kind == .window) return p;
    }
    return NONE;
}

/// Window subscriptions (`Sub("window", name, ..)`) of the window `win` (NONE: any):
/// each gets a record with `data` (`fire`).
fn windowSubs(w: *Walker, name: []const u8, win: u32, data: []const u8, only_new: ?bool) void {
    const a = w.arena.allocator();
    var it = w.tree.subs.iterator();
    while (it.next()) |e| {
        const rec = e.value_ptr.*;
        if (rec.task or !std.mem.eql(u8, rec.arg, name)) continue;
        if (win != NONE and windowNodeOf(w, rec.node) != win) continue;
        const key = e.key_ptr.*;
        if (only_new) |v| {
            const gop = w.wid.b3.scheme_sent.getOrPut(w.gpa, key) catch oom();
            if (gop.found_existing and gop.value_ptr.* == v) continue;
            gop.value_ptr.* = v;
        }
        const line = std.fmt.allocPrint(a, "{s} window {s}", .{ name, data }) catch oom();
        w.queue.append(w.gpa, .{ .node = rec.node, .block = key.block, .handler = key.index, .event = name, .data = a.dupe(u8, data) catch oom(), .line = line, .sub = true }) catch oom();
    }
}

/// `on_scheme` subscriptions that have not seen the current scheme (after a walk).
fn schemeSubs(w: *Walker) void {
    if (w.tree.subs.count() == 0) return;
    const dark = w.dark orelse false;
    windowSubs(w, "scheme", NONE, if (dark) "dark" else "light", dark);
}

/// `media` subscriptions whose keyword is new (after a walk).
fn mediaSubs(w: *Walker) void {
    const a = w.arena.allocator();
    while (w.tree.mediaDue(w.dark orelse false, w.w3.reduced_motion)) |d| {
        const line = std.fmt.allocPrint(a, "{s} media {s}", .{ d.feature, d.data }) catch oom();
        w.queue.append(w.gpa, .{ .node = d.node, .block = d.key.block, .handler = d.key.index, .event = "media", .data = d.data, .line = line, .sub = true }) catch oom();
    }
}

/// The `frame` subscriptions (`<boink:frame>`): a record for each one, with the frame's time
/// `ms`. Called once a frame, after the walk.
pub fn frameSubs(w: *Walker, ms: f64) void {
    var due: std.ArrayList(tree_mod.FrameDue) = .empty;
    defer due.deinit(w.gpa);
    w.tree.frameDue(w.gpa, &due);
    if (due.items.len == 0) return;
    const a = w.arena.allocator();
    const data = std.fmt.allocPrint(a, "{d}", .{ms}) catch oom();
    const line = std.fmt.allocPrint(a, "frame {s}", .{data}) catch oom();
    for (due.items) |d| w.queue.append(w.gpa, .{ .node = d.node, .block = d.key.block, .handler = d.key.index, .event = "frame", .data = data, .line = line, .sub = true }) catch oom();
}

/// Files dropped at `p` (physical, in the main window or a child window's own
/// coordinates: `win` its window node, NONE for the main one): the innermost walked
/// node with `on_files` or `on_picked` under the point gets a `files` record (paths joined
/// by newlines) or a `picked` one (the files as handles, `tasks.pickPaths`; ST1b), else the
/// window's `on_files_dropped` subscriptions. False: nobody took them.
pub fn dropFiles(w: *Walker, win_dvui: *dvui.Window, win: u32, p: dvui.Point.Physical, paths: []const u8) bool {
    var best: u32 = NONE;
    var depth_best: usize = 0;
    for (w.tree.nodes.items, 0..) |*nd, i| {
        const hh: u32 = @intCast(i);
        if (!nd.live or nd.kind == .root or (w.tree.handlerOf(hh, "files") == null and w.tree.handlerOf(hh, "picked") == null)) continue;
        const wn = windowNodeOf(w, hh);
        if (win != NONE and wn != win) continue;
        var buf: [16]u8 = undefined;
        const td = win_dvui.tags.get(std.fmt.bufPrint(&buf, "n{d}", .{hh}) catch unreachable) orelse continue;
        if (!td.visible or !td.rect.contains(p)) continue;
        var d: usize = 0;
        var q = nd.parent;
        while (q != NONE and q != 0) : (q = w.tree.node(q).parent) d += 1;
        if (best == NONE or d > depth_best) {
            best = hh;
            depth_best = d;
        }
    }
    if (best != NONE) {
        if (w.tree.handlerOf(best, "files") != null) w.inject(best, "files", paths);
        if (w.tree.handlerOf(best, "picked") != null) {
            const text = tasks.pickPaths(paths);
            defer std.heap.c_allocator.free(text);
            w.inject(best, "picked", text);
        }
        return true;
    }
    const before = w.queue.items.len;
    windowSubs(w, "files", if (win == NONE) windows_mod.mainWindow(w.tree) else win, paths, null);
    // Subscriptions run with the next frame's records: keep them as synthetic results.
    const queued = w.queue.items[before..];
    for (queued) |r| w.pending_subs.append(w.gpa, .{ .node = r.node, .block = r.block, .handler = r.handler, .event = "files", .data = w.gpa.dupe(u8, r.data) catch oom(), .line = w.gpa.dupe(u8, r.line) catch oom(), .sub = true }) catch oom();
    w.queue.shrinkRetainingCapacity(before);
    return queued.len > 0;
}

/// The image's fit (`fit`): `contain` keeps the aspect inside the box, `fill`
/// stretches, `none` crops at the natural size, `cover` fills the box and crops the
/// image's middle (DVUI has no cover: the uv rect is cut to the box's aspect).
fn imageFit(bytes: []const u8, path: []const u8, fit: props.Fit, o: dvui.Options) void {
    const src: dvui.ImageSource = .{ .imageFile = .{ .bytes = bytes, .name = path } };
    switch (fit) {
        .contain => _ = dvui.image(@src(), .{ .source = src, .shrink = .ratio }, o),
        .fill => _ = dvui.image(@src(), .{ .source = src, .shrink = .both }, o),
        .none => _ = dvui.image(@src(), .{ .source = src, .shrink = .none }, o),
        .cover => {
            const isz = dvui.imageSize(src) catch dvui.Size{ .w = 1, .h = 1 };
            const box = o.min_size_content orelse isz;
            var uv: dvui.Rect = .{ .w = 1, .h = 1 };
            if (isz.w > 0 and isz.h > 0 and box.w > 0 and box.h > 0) {
                const ia = isz.w / isz.h;
                const ba = box.w / box.h;
                if (ia > ba) {
                    uv.w = ba / ia;
                    uv.x = (1 - uv.w) / 2;
                } else {
                    uv.h = ia / ba;
                    uv.y = (1 - uv.h) / 2;
                }
            }
            _ = dvui.image(@src(), .{ .source = src, .shrink = .both, .uv = uv }, o);
        },
    }
}

test "shortcut specs" {
    const sp = parseSpec("ctrl+shift+s").?;
    try std.testing.expect(sp.ctrl and sp.shift and !sp.alt and sp.key == .s);
    try std.testing.expectEqual(dvui.enums.Key.escape, parseSpec("escape").?.key);
    try std.testing.expectEqual(dvui.enums.Key.one, parseSpec("ctrl+1").?.key);
    const mod = parseSpec("mod+k").?;
    try std.testing.expect(mod.cmd == platform.mod_is_command and mod.ctrl != platform.mod_is_command);
    try std.testing.expect(parseSpec("hyper+s") == null);
    try std.testing.expect(parseSpec("ctrl+nokey") == null);
    try std.testing.expect(iconBytes("check") != null and iconBytes("add-user") != null and iconBytes("nope") == null);
}
