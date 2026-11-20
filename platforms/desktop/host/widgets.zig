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
//!   the key), **progress** (`dvui.progress`), **image** (`dvui.image` of the file,
//!   read once into a host cache), **icon** (DVUI's entypo set by name).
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
    /// Image files by path (gpa); null: could not be read (reported once).
    images: std.StringHashMapUnmanaged(?[]u8) = .empty,
    /// Sliders' widget data of the last walk (frame arena), for the test drivers.
    sliders: std.AutoHashMapUnmanaged(u32, *dvui.WidgetData) = .empty,
    /// Culled scrolls and lists.
    cull: cull.State = .{},

    pub fn deinit(s: *State, gpa: Allocator) void {
        s.open.deinit(gpa);
        s.ratio.deinit(gpa);
        var it = s.images.iterator();
        while (it.next()) |e| {
            gpa.free(e.key_ptr.*);
            if (e.value_ptr.*) |b| gpa.free(b);
        }
        s.images.deinit(gpa);
        s.sliders.deinit(gpa);
        s.cull.deinit(gpa);
    }
};

/// At the start of a walk.
pub fn beginWalk(w: *Walker) void {
    w.wid.sliders.clearRetainingCapacity();
    cull.beginWalk(w);
    keySubs(w, .before);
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
    w.walkSeq(h, cc);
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
        body.init(@src(), .{ .dir = .vertical }, .{ .id_extra = h, .expand = .horizontal, .margin = .{}, .padding = .{ .x = 20 } });
        w.walkSeq(h, Walker.childCtx(n, ctx, .vertical, null));
        body.deinit();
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
    if (!in_bar) o.expand = .horizontal;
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
    if (!in_bar and o.expand == null) o.expand = .horizontal;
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
    mi.deinit();
    if (active and !n.flags.disabled) {
        w.push(h, "click", "");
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
    if (n.style.width == .fit and n.style.height == .fit and o.expand == null) o.expand = .both;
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
    b.init(@src(), .{ .dir = .vertical }, w.options(h, ctx));
    b.drawBackground();
    var g = dvui.radioGroup(@src(), .{}, .{ .id_extra = h });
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
    if (n.style.width == .fit and o.expand == null) o.expand = .horizontal;
    var col: ?dvui.Color = null;
    if (Walker.resolve(n.style.fg, ctx.tokens)) |c| col = c;
    dvui.progress(@src(), .{ .percent = n.style.fraction, .color = col }, o);
}

/// The bytes of an image file, read once (a check line when it cannot be read).
fn imageBytes(w: *Walker, path: []const u8) ?[]u8 {
    if (w.wid.images.get(path)) |b| return b;
    const bytes = readFile(w.gpa, path);
    if (bytes == null) w.tree.check("<image> src: cannot read \"{s}\"", .{path});
    w.wid.images.put(w.gpa, w.gpa.dupe(u8, path) catch oom(), bytes) catch oom();
    return bytes;
}

fn image(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const o = w.options(h, ctx);
    const path = n.style.src orelse "";
    if (imageBytes(w, path)) |bytes| {
        _ = dvui.image(@src(), .{ .source = .{ .imageFile = .{ .bytes = bytes, .name = path } }, .shrink = .ratio }, o);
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
    if (dvui.labelClick(@src(), "{s}", .{text}, .{}, o)) w.push(h, "click", "");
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
            if (clicked) w.push(h, "click", "");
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
        if (eq(u8, part, "ctrl")) out.ctrl = true else if (eq(u8, part, "shift")) out.shift = true else if (eq(u8, part, "alt")) out.alt = true else if (eq(u8, part, "cmd") or eq(u8, part, "meta")) out.cmd = true else return null;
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

const KeySub = struct { node: u32, block: u32, index: u32, spec: ?Spec, text: []const u8 = "" };

/// After the walk: key presses that no widget took go to the shortcuts.
pub fn afterWalk(w: *Walker) void {
    keySubs(w, .after);
}

/// Key presses to the key subscriptions, in two passes. **Before the walk** a press
/// with Ctrl, Alt or Cmd, or a function key, goes to the `shortcut`s that match it
/// (and no widget sees it), unless it is one of DVUI's own keybinds (copy, cut,
/// paste, select all, word moves, ...): a text entry takes every other key, so
/// `ctrl+s` would never reach a shortcut while one has the focus. **After the walk**
/// a press that no widget took goes to the matching `shortcut`s, else to the
/// `on_key_down` subscriptions. Tab and modifier keys never.
fn keySubs(w: *Walker, phase: enum { before, after }) void {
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
        const key = e.key_ptr.*;
        const block: u32 = @intCast(key >> 32);
        const index: u32 = @truncate(key);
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
            const fkey = @intFromEnum(ke.code) >= @intFromEnum(dvui.enums.Key.f1) and @intFromEnum(ke.code) <= @intFromEnum(dvui.enums.Key.f25);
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

// ---------------------------------------------------------------- files

fn readFile(gpa: Allocator, path: []const u8) ?[]u8 {
    const linux = std.os.linux;
    const z = gpa.dupeSentinel(u8, path, 0) catch return null;
    defer gpa.free(z);
    const rc = linux.open(z, .{ .ACCMODE = .RDONLY }, 0);
    if (@as(isize, @bitCast(rc)) < 0) return null;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var buf: std.ArrayList(u8) = .empty;
    var chunk: [16384]u8 = undefined;
    while (true) {
        const n = linux.read(fd, &chunk, chunk.len);
        if (@as(isize, @bitCast(n)) < 0) {
            buf.deinit(gpa);
            return null;
        }
        if (n == 0) break;
        buf.appendSlice(gpa, chunk[0..n]) catch {
            buf.deinit(gpa);
            return null;
        };
    }
    return buf.toOwnedSlice(gpa) catch null;
}

test "shortcut specs" {
    const sp = parseSpec("ctrl+shift+s").?;
    try std.testing.expect(sp.ctrl and sp.shift and !sp.alt and sp.key == .s);
    try std.testing.expectEqual(dvui.enums.Key.escape, parseSpec("escape").?.key);
    try std.testing.expectEqual(dvui.enums.Key.one, parseSpec("ctrl+1").?.key);
    try std.testing.expect(parseSpec("hyper+s") == null);
    try std.testing.expect(parseSpec("ctrl+nokey") == null);
    try std.testing.expect(iconBytes("check") != null and iconBytes("add-user") != null and iconBytes("nope") == null);
}
