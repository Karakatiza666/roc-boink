//! Culling of long lists in a `scroll` (docs/gpu/DESIGN.md 6.12, round2-ui.md 7;
//! phase 15, batch 2A). The scroll's offset is host state (a `dvui.ScrollInfo` per
//! scroll node, so the drivers can set it and culled items cannot lose it). A list is
//! the scroll itself or its only drawn child `column`/`row` when it has at least
//! `MIN_ITEMS` drawn children (an `each` slot's items; any long sequence qualifies).
//!
//! - **Per item**: its main-axis size when last walked (`meas`, by handle, kept while
//!   the handle keeps its generation, so a keyed move keeps it); the mean of the
//!   measured items for the others; prefix sums of size + gap, rebuilt when the
//!   tree's structure or a measurement changed (O(n), about 0.1 ms per 100k).
//! - **Per frame**: the viewport from the scroll info, a binary search for the first
//!   visible item, the items up to the viewport's end walked with one item of
//!   overscan on each side, a leading and a trailing spacer for the rest. The first
//!   frame (viewport unknown) walks the first 50.
//! - **Anchoring**: the first two visible items are remembered with their offset; when
//!   items are inserted or removed or measured differently above them, the next frame
//!   moves the viewport by the change, so the first visible item stays in place. A
//!   keyed move (`Tree.move_epoch`) keeps the offset instead.
//! - **Never unmounts**: culled items keep their blocks, cells, subscriptions and
//!   tasks; their dirty flags are cleared without a walk. DVUI forgets the state of
//!   widgets it did not see (a caret, a hover fade); text, checks and focus by node are
//!   the host's. The focused widget keeps DVUI's focus id while culled: keys reach no
//!   widget until it is scrolled back.
//! - **Tab** (batch 3B): when the focus moves onto an item outside the viewport (Tab
//!   onto the overscan item), the viewport scrolls to show it, so the item after it is
//!   walked and the next Tab reaches it: Tab walks a culled list to its end.
const std = @import("std");
const dvui = @import("dvui");
const tree_mod = @import("tree.zig");
const walk_mod = @import("walk.zig");
const widgets = @import("widgets.zig");

const Walker = walk_mod.Walker;
const Ctx = walk_mod.Ctx;
const NONE = tree_mod.NONE;
const Allocator = std.mem.Allocator;

/// Lists shorter than this are walked whole.
pub const MIN_ITEMS = 64;
/// Items walked while the viewport is not known yet.
const FIRST_FRAME = 50;

fn oom() noreturn {
    @panic("cull: out of memory");
}

const Meas = struct { gen: u32 = 0, size: f32 = -1 };

const Anchor = struct { h: u32 = NONE, gen: u32 = 0, pos: f32 = 0 };

pub const List = struct {
    gen: u32,
    /// `Tree.struct_epoch` when `items` was collected.
    epoch: u64 = std.math.maxInt(u64),
    move_epoch: u64 = 0,
    /// Drawn children in order; the others (anchors, subscriptions, tasks) apart.
    items: std.ArrayList(u32) = .empty,
    others: std.ArrayList(u32) = .empty,
    /// `pos[i]`: the start of item i (sizes and gaps before it); `pos[n]` = total + gap.
    pos: std.ArrayList(f32) = .empty,
    sums_dirty: bool = true,
    /// Where the list starts in the scroll's content (logical), last frame.
    origin: f32 = 0,
    anchors: [2]Anchor = .{ .{}, .{} },
    /// The walked range of the last frame (indices, inclusive), for the drivers.
    first: usize = 0,
    last: usize = 0,
    walked: usize = 0,
    /// Batch 3B: the item that held the keyboard focus in the last frame (NONE: none).
    focus: u32 = NONE,

    fn deinit(l: *List, gpa: Allocator) void {
        l.items.deinit(gpa);
        l.others.deinit(gpa);
        l.pos.deinit(gpa);
    }
};

pub const Scroll = struct {
    gen: u32,
    si: dvui.ScrollInfo = .{},
    /// The list it culls (NONE: none), and the `struct_epoch` it was found at.
    list: u32 = NONE,
    list_epoch: u64 = std.math.maxInt(u64),
    /// The content's top left (physical) and the scale, this frame.
    inner: dvui.Point.Physical = .{},
    scale: f32 = 1,
    dir: dvui.enums.Direction = .vertical,
};

pub const State = struct {
    scrolls: std.AutoHashMapUnmanaged(u32, *Scroll) = .empty,
    lists: std.AutoHashMapUnmanaged(u32, *List) = .empty,
    meas: std.ArrayList(Meas) = .empty,
    /// The list node the next `walkSeq` of it culls, and its scroll.
    target: u32 = NONE,
    cur: ?*Scroll = null,
    /// The duration of the last walks (ns), for the drivers' `bench`.
    pub fn deinit(s: *State, gpa: Allocator) void {
        var it = s.scrolls.valueIterator();
        while (it.next()) |v| gpa.destroy(v.*);
        s.scrolls.deinit(gpa);
        var jt = s.lists.valueIterator();
        while (jt.next()) |v| {
            v.*.deinit(gpa);
            gpa.destroy(v.*);
        }
        s.lists.deinit(gpa);
        s.meas.deinit(gpa);
    }
};

pub fn beginWalk(w: *Walker) void {
    w.wid.cull.target = NONE;
    w.wid.cull.cur = null;
}

fn scrollOf(w: *Walker, h: u32) *Scroll {
    const st = &w.wid.cull;
    const gen = w.tree.node(h).gen;
    const gop = st.scrolls.getOrPut(w.gpa, h) catch oom();
    if (!gop.found_existing) {
        gop.value_ptr.* = w.gpa.create(Scroll) catch oom();
        gop.value_ptr.*.* = .{ .gen = gen };
    } else if (gop.value_ptr.*.gen != gen) gop.value_ptr.*.* = .{ .gen = gen };
    return gop.value_ptr.*;
}

/// The scroll state of node `h`, if it is a walked scroll.
pub fn scrollState(w: *Walker, h: u32) ?*Scroll {
    const sc = w.wid.cull.scrolls.get(h) orelse return null;
    return if (sc.gen == w.tree.node(h).gen) sc else null;
}

pub fn listState(w: *Walker, h: u32) ?*List {
    const l = w.wid.cull.lists.get(h) orelse return null;
    return if (l.gen == w.tree.node(h).gen) l else null;
}

fn listOf(w: *Walker, h: u32) *List {
    const st = &w.wid.cull;
    const gen = w.tree.node(h).gen;
    const gop = st.lists.getOrPut(w.gpa, h) catch oom();
    if (!gop.found_existing) {
        gop.value_ptr.* = w.gpa.create(List) catch oom();
        gop.value_ptr.*.* = .{ .gen = gen };
    } else if (gop.value_ptr.*.gen != gen) {
        gop.value_ptr.*.deinit(w.gpa);
        gop.value_ptr.*.* = .{ .gen = gen };
    }
    return gop.value_ptr.*;
}

fn drawnCount(w: *Walker, h: u32, limit: usize) usize {
    var k: usize = 0;
    var c = w.tree.node(h).first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        if (Walker.drawn(w.tree.node(c).kind)) k += 1;
        if (k >= limit) break;
    }
    return k;
}

/// The list a scroll culls: itself, or its only drawn column/row child.
fn findList(w: *Walker, h: u32) u32 {
    if (drawnCount(w, h, MIN_ITEMS) >= MIN_ITEMS) return h;
    if (drawnCount(w, h, 2) != 1) return NONE;
    var c = w.tree.node(h).first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        const k = w.tree.node(c).kind;
        if (!Walker.drawn(k)) continue;
        if (k != .column and k != .row) return NONE;
        return if (drawnCount(w, c, MIN_ITEMS) >= MIN_ITEMS) c else NONE;
    }
    return NONE;
}

fn collect(w: *Walker, l: *List, h: u32) void {
    l.items.clearRetainingCapacity();
    l.others.clearRetainingCapacity();
    var c = w.tree.node(h).first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        // Widgets 3: a tree row under a collapsed branch is not an item (walked as an
        // other: it draws nothing).
        const nd = w.tree.node(c);
        // E8: a leaving item is not an item either (not counted, not drawn: its outro is not
        // seen in a culled list; it goes when the outro ends).
        if (Walker.drawn(nd.kind) and !nd.flags.hidden and !nd.flags.leaving) l.items.append(w.gpa, c) catch oom() else l.others.append(w.gpa, c) catch oom();
    }
    l.epoch = w.tree.struct_epoch;
    l.sums_dirty = true;
}

fn sizeOf(w: *Walker, h: u32, mean: f32) f32 {
    const st = &w.wid.cull;
    if (h < st.meas.items.len) {
        const m = st.meas.items[h];
        if (m.size >= 0 and m.gen == w.tree.node(h).gen) return m.size;
    }
    return mean;
}

fn sums(w: *Walker, l: *List, gap: f32) void {
    const st = &w.wid.cull;
    var total: f64 = 0;
    var k: usize = 0;
    for (l.items.items) |h| {
        if (h < st.meas.items.len) {
            const m = st.meas.items[h];
            if (m.size >= 0 and m.gen == w.tree.node(h).gen) {
                total += m.size;
                k += 1;
            }
        }
    }
    const mean: f32 = if (k > 0) @floatCast(total / @as(f64, @floatFromInt(k))) else 24;
    l.pos.resize(w.gpa, l.items.items.len + 1) catch oom();
    var p: f32 = 0;
    for (l.items.items, 0..) |h, i| {
        l.pos.items[i] = p;
        p += sizeOf(w, h, mean) + gap;
    }
    l.pos.items[l.items.items.len] = p;
    l.sums_dirty = false;
}

/// Bring a list up to date: its items (after a structural change) and its sums.
fn refresh(w: *Walker, l: *List, h: u32) void {
    if (l.epoch != w.tree.struct_epoch) collect(w, l, h);
    if (l.sums_dirty) sums(w, l, w.tree.node(h).style.gap);
}

fn indexOf(l: *const List, h: u32) ?usize {
    for (l.items.items, 0..) |x, i| if (x == h) return i;
    return null;
}

/// Before the scroll area: move the viewport by the change of the anchor's position
/// (items inserted, removed or measured above it); a keyed move keeps the offset.
fn compensate(w: *Walker, sc: *Scroll, h: u32) void {
    const l = listState(w, h) orelse return;
    const structural = l.epoch != w.tree.struct_epoch;
    if (!structural and !l.sums_dirty) return;
    const moved = l.move_epoch != w.tree.move_epoch;
    l.move_epoch = w.tree.move_epoch;
    refresh(w, l, h);
    if (moved) return;
    for (l.anchors) |a| {
        if (a.h == NONE or !w.tree.node(a.h).live or w.tree.node(a.h).gen != a.gen) continue;
        const i = indexOf(l, a.h) orelse continue;
        const d = l.pos.items[i] - a.pos;
        if (d != 0) {
            if (sc.dir == .vertical) sc.si.viewport.y = @max(0, sc.si.viewport.y + d) else sc.si.viewport.x = @max(0, sc.si.viewport.x + d);
            dvui.refresh(null, @src(), null);
        }
        return;
    }
}

/// The walk of a `scroll` node: DVUI's scroll area on the host's scroll info, a
/// vertical box, the children (a long list culled).
pub fn scroll(w: *Walker, h: u32, ctx: Ctx) void {
    const n = w.tree.node(h);
    const sc = scrollOf(w, h);
    sc.si.vertical = if (n.style.axis == .x) .none else .auto;
    sc.si.horizontal = if (n.style.axis == .y) .none else .auto;
    if (sc.list_epoch != w.tree.struct_epoch) {
        sc.list = findList(w, h);
        sc.list_epoch = w.tree.struct_epoch;
    }
    const list = sc.list;
    if (list != NONE) {
        sc.dir = if (w.tree.node(list).kind == .row) .horizontal else .vertical;
        compensate(w, sc, list);
    }
    const o = w.options(h, ctx);
    // CSS M3: a scroll placed by Taffy: its children at their rects in a content box as
    // large as they are.
    const placed = walk_mod.place.container(w, h, ctx) == .placed;
    const sa = dvui.scrollArea(@src(), .{
        .scroll_info = &sc.si,
        .vertical = sc.si.vertical,
        .horizontal = sc.si.horizontal,
    }, o);
    var b: dvui.BoxWidget = undefined;
    b.init(@src(), .{ .dir = .vertical }, .{ .id_extra = h, .expand = .horizontal, .margin = .{}, .min_size_content = if (placed) walk_mod.place.contentExtent(w, h) else null });
    const crs = b.data().contentRectScale();
    sc.inner = .{ .x = crs.r.x, .y = crs.r.y };
    sc.scale = crs.s;
    const prev_target = w.wid.cull.target;
    const prev_cur = w.wid.cull.cur;
    w.wid.cull.target = list;
    w.wid.cull.cur = sc;
    if (list == h) {
        walkList(w, h, Walker.childCtx(n, ctx, .vertical, null));
    } else if (placed) {
        walk_mod.place.walkKids(w, h, Walker.childCtx(n, ctx, .vertical, null));
    } else w.walkSeq(h, Walker.childCtx(n, ctx, .vertical, null));
    w.wid.cull.target = prev_target;
    w.wid.cull.cur = prev_cur;
    b.deinit();
    sa.deinit();
    if (placed) if (o.rect) |r| {
        const pd = o.paddingGet();
        const bd = o.borderGet();
        walk_mod.place.scrollGutter(w, h, &sc.si, r.w - pd.x - pd.w - bd.x - bd.w);
    };
}

/// `walkSeq` of node `h`: true when `h` is the list being culled (and was walked).
pub fn walkSeqHook(w: *Walker, h: u32, cc: Ctx) bool {
    if (w.wid.cull.target != h or h == NONE) return false;
    walkList(w, h, cc);
    return true;
}

fn spacer(id: usize, dir: dvui.enums.Direction, size: f32) dvui.WidgetData {
    const sz: dvui.Size = if (dir == .vertical) .{ .h = @max(0, size) } else .{ .w = @max(0, size) };
    return dvui.spacer(@src(), .{ .name = "CullSpacer", .id_extra = id, .margin = .{}, .min_size_content = sz });
}

fn walkList(w: *Walker, h: u32, cc: Ctx) void {
    const st = &w.wid.cull;
    st.target = NONE; // a nested list is found by its own scroll
    const sc = st.cur orelse return;
    const l = listOf(w, h);
    const any_dirty = w.last_dirty.subtree or w.last_dirty.layout or l.epoch != w.tree.struct_epoch;
    if (st.meas.items.len < w.tree.nodes.items.len) st.meas.appendNTimes(w.gpa, .{}, w.tree.nodes.items.len - st.meas.items.len) catch oom();
    refresh(w, l, h);
    const gap = w.tree.node(h).style.gap;
    const dir = cc.dir;
    const items = l.items.items;
    const count = items.len;
    // Zero-size children: walked as usual (they draw nothing). E8: a leaving item is not drawn.
    for (l.others.items) |o| if (!w.tree.node(o).flags.leaving) w.walkNode(o, cc);
    if (count == 0) return;
    const pos = l.pos.items;
    const vp = sc.si.viewport;
    const start = (if (dir == .vertical) vp.y else vp.x) - l.origin;
    const len = if (dir == .vertical) vp.h else vp.w;
    var first: usize = 0;
    var last: usize = @min(count, FIRST_FRAME) - 1;
    var fv: usize = 0;
    if (len > 0) {
        // The first item whose end is past `start`.
        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            if (pos[mid + 1] - gap > start) hi = mid else lo = mid + 1;
        }
        fv = @min(lo, count - 1);
        first = fv -| 1;
        var e = fv;
        while (e + 1 < count and pos[e + 1] < start + len) e += 1;
        last = @min(e + 1, count - 1);
    }
    const lead = spacer(1, dir, pos[first]);
    const lrs = lead.rectScale();
    const lead_at = if (dir == .vertical) lrs.r.y else lrs.r.x;
    const inner_at = if (dir == .vertical) sc.inner.y else sc.inner.x;
    l.origin = (lead_at - inner_at) / @max(lrs.s, 0.0001);
    var changed = false;
    var buf: [16]u8 = undefined;
    var focus_i: ?usize = null;
    for (first..last + 1) |i| {
        const it = items[i];
        var c2 = cc;
        c2.margin = if (i > first and gap > 0) (if (dir == .vertical) dvui.Rect{ .y = gap } else dvui.Rect{ .x = gap }) else .{};
        const saw = w.saw_focus;
        w.saw_focus = false;
        w.walkNode(it, c2);
        if (w.saw_focus) focus_i = i;
        w.saw_focus = saw or w.saw_focus;
        const tag = std.fmt.bufPrint(&buf, "n{d}", .{it}) catch unreachable;
        if (dvui.tagGet(tag)) |td| {
            const s = @max(td.rect.h, 0) / @max(lrs.s, 0.0001);
            const sw = @max(td.rect.w, 0) / @max(lrs.s, 0.0001);
            var size = if (dir == .vertical) s else sw;
            if (i > first) size -= gap;
            const m = &st.meas.items[it];
            const gen = w.tree.node(it).gen;
            if (size > 0 and (m.gen != gen or @abs(m.size - size) > 0.25)) {
                m.* = .{ .gen = gen, .size = size };
                changed = true;
            }
        }
    }
    const end = pos[last + 1];
    _ = spacer(2, dir, pos[count] - end);
    // The first visible items and where they are now (the next frame keeps them there).
    l.anchors[0] = .{ .h = items[fv], .gen = w.tree.node(items[fv]).gen, .pos = pos[fv] };
    l.anchors[1] = if (fv + 1 < count) .{ .h = items[fv + 1], .gen = w.tree.node(items[fv + 1]).gen, .pos = pos[fv + 1] } else .{};
    l.move_epoch = w.tree.move_epoch;
    l.first = first;
    l.last = last;
    l.walked = last + 1 - first;
    // Batch 3B: the focus moved to an item (Tab onto the overscan item past the
    // viewport): scroll it into view, so the next item is walked and Tab goes on.
    if (focus_i) |fi| {
        if (items[fi] != l.focus and len > 0) {
            const top = pos[fi];
            const bottom = pos[fi + 1] - gap;
            var ns = start;
            if (top < start) ns = top else if (bottom > start + len) ns = bottom - len;
            if (ns != start) {
                if (dir == .vertical) sc.si.viewport.y = @max(0, ns + l.origin) else sc.si.viewport.x = @max(0, ns + l.origin);
                dvui.refresh(null, @src(), null);
            }
        }
        l.focus = items[fi];
    } else l.focus = NONE;
    if (changed) {
        l.sums_dirty = true;
        dvui.refresh(null, @src(), null);
    }
    // Culled items: their writes are in the tree; only their flags are cleared.
    if (any_dirty) {
        for (items, 0..) |it, i| {
            if (i >= first and i <= last) continue;
            if (@as(u8, @bitCast(w.tree.node(it).dirty)) != 0 or w.tree.node(it).flags.mounted_now) widgets.clearTree(w, it);
        }
    }
}
