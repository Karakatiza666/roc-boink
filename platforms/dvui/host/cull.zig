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
//! - **Lazy lists** (WN6; docs/dvui/TEMPLATES.md, a `{#each ... lazy}`): the engine mounts only
//!   the rows at places `[start, end)` of the list (and the row that holds the focus, the pin);
//!   the tree has no node for the others. The list's `len` (the LAZY record, `Tree.lazyOf`)
//!   gives the rest: a place has the mean height of the measured rows, so the leading space is
//!   `start` places, the trailing one the places after the last row. The walk draws every
//!   mounted row, finds the places in view from the viewport (the rows' own sizes where they
//!   are mounted, the mean elsewhere), and asks the engine for that range with `overscan`
//!   places on each side: the request goes to the walker's queue and runs after the walk
//!   (`Walker.dispatchQueued`), as a window move, so a scroll writes no model and calls no
//!   handler. The anchoring above keeps the first visible row in place when places above it
//!   come, go or are measured. The range handler gets the places in view (`Lazy.data`).
//!   The focused row is pinned (`lazyPin`): it stays mounted when it leaves the range. `scroll_to!`
//!   sets a goal that the walk follows for a few frames while rows are measured.
//! - **Tab** (batch 3B): when the focus moves onto an item outside the viewport (Tab
//!   onto the overscan item), the viewport scrolls to show it, so the item after it is
//!   walked and the next Tab reaches it: Tab walks a culled list to its end.
const std = @import("std");
const dvui = @import("dvui");
const tree_mod = @import("tree.zig");
const walk_mod = @import("walk.zig");
const widgets = @import("widgets.zig");
const checks = @import("checks.zig");
const tasks = @import("tasks.zig");

const Walker = walk_mod.Walker;
const Ctx = walk_mod.Ctx;
const NONE = tree_mod.NONE;
const LazyRec = tree_mod.LazyRec;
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

/// A `scroll_to!` that is not done: place `place` goes to `how` of the viewport. The walk
/// sets the offset each frame (the sizes it knows change as rows are measured) until the row is
/// mounted and at its place, or `GOAL_TRIES` frames.
pub const Goal = struct { place: u32, how: enum { start, center, end, nearest }, tries: u8 = 0 };
const GOAL_TRIES = 6;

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
    /// WN6, a lazy list: the place of each item, the mean size of a place (kept for the frames
    /// with nothing measured), the places in view the last frame (`start end len pin`; pin
    /// NONE: none) and whether the range handler heard them, the pending `scroll_to!`.
    places: std.ArrayList(u32) = .empty,
    /// A lazy list: the items before the anchor, and of them those before the first mounted
    /// row (`collect`). `head`: the items before the rows, which have no place; the rows are
    /// `items[head..head + places.len]`, and what comes after the anchor follows them.
    before: usize = 0,
    before_first: usize = 0,
    head: usize = 0,
    /// The size of the last mounted row.
    row_size: f32 = 0,
    mean: f32 = 24,
    shown: [4]u32 = .{ 0, 0, 0, NONE },
    heard: bool = false,
    goal: ?Goal = null,

    fn deinit(l: *List, gpa: Allocator) void {
        l.items.deinit(gpa);
        l.others.deinit(gpa);
        l.pos.deinit(gpa);
        l.places.deinit(gpa);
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
    takeScrollTo(w);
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
    if (w.tree.lazyOf(h) != null or drawnCount(w, h, MIN_ITEMS) >= MIN_ITEMS) return h;
    if (drawnCount(w, h, 2) != 1) return NONE;
    var c = w.tree.node(h).first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        const k = w.tree.node(c).kind;
        if (!Walker.drawn(k)) continue;
        if (k != .column and k != .row) return NONE;
        return if (w.tree.lazyOf(c) != null or drawnCount(w, c, MIN_ITEMS) >= MIN_ITEMS) c else NONE;
    }
    return NONE;
}

fn collect(w: *Walker, l: *List, h: u32) void {
    l.items.clearRetainingCapacity();
    l.others.clearRetainingCapacity();
    const lz = w.tree.lazyOf(h);
    const anchor = if (lz != null) w.tree.lazy_at.get(h).? else NONE;
    var c = w.tree.node(h).first;
    while (c != NONE) : (c = w.tree.node(c).next) {
        if (c == anchor) l.before = l.items.items.len;
        if (lz != null and c == lz.?.first) l.before_first = l.items.items.len;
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

fn sums(w: *Walker, l: *List, gap: f32, lz: ?*const LazyRec) void {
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
    // A lazy list keeps its last mean for the frames with no measured row; any other has 24.
    const mean: f32 = if (k > 0) @floatCast(total / @as(f64, @floatFromInt(k))) else if (lz != null) l.mean else 24;
    l.mean = mean;
    l.pos.resize(w.gpa, l.items.items.len + 1) catch oom();
    const unit = mean + gap;
    if (lz) |z| places(w, l, z);
    const rows_end = l.head + l.places.items.len;
    var p: f32 = 0;
    for (l.items.items, 0..) |h, i| {
        // A lazy list: the places before its first row and after its last have the mean size,
        // and the pinned row is not next to the others.
        if (lz) |z| p += @as(f32, @floatFromInt(skipped(l, z, i))) * unit;
        l.pos.items[i] = p;
        p += sizeOf(w, h, mean) + gap;
    }
    // Rows with nothing below them: the walk gives the places after them to the last spacer.
    if (lz) |z| if (rows_end < l.items.items.len or l.places.items.len == 0) {
        p += @as(f32, @floatFromInt(skipped(l, z, l.items.items.len))) * unit;
    };
    l.pos.items[l.items.items.len] = p;
    if (l.places.items.len > 0) l.row_size = sizeOf(w, l.items.items[rows_end - 1], mean);
    l.sums_dirty = false;
}

/// The places that no item stands for between item `i - 1` and item `i` of a lazy list. Item
/// `items.len` is its end.
fn skipped(l: *const List, z: *const LazyRec, i: usize) u32 {
    const n = l.places.items.len;
    if (n == 0) return if (i == l.head) z.len else 0;
    if (i == l.head) return l.places.items[0];
    if (i > l.head and i < l.head + n) return l.places.items[i - l.head] -| (l.places.items[i - l.head - 1] + 1);
    if (i == l.head + n) return z.len -| (l.places.items[n - 1] + 1);
    return 0;
}

/// The place of each row of a lazy list: the engine's rows are at places `[start, end)` in
/// order, and the pinned row (out of them) first when above, last when below. What stands
/// before the first row, such as the head of a table, has no place. Rows that do not fit that
/// (a row with no or several drawn roots) are at the places in a run from `start`.
fn places(w: *Walker, l: *List, z: *const LazyRec) void {
    const out = z.pin != NONE and (z.pin < z.start or z.pin >= z.end);
    const mounted: usize = z.end - z.start + @intFromBool(out);
    // With one drawn root for each row both counts agree; a row of several roots has its
    // first node before all of them, and a row that begins with a slot has drawn nodes before
    // that slot's anchor.
    l.head = @min(l.before_first, l.before -| mounted);
    const n = l.before - l.head;
    l.places.resize(w.gpa, n) catch oom();
    const fits = n == mounted;
    const above = out and z.pin < z.start;
    for (l.places.items, 0..) |*pl, i| {
        pl.* = if (!fits or !out) z.start + @as(u32, @intCast(i)) else if (above) (if (i == 0) z.pin else z.start + @as(u32, @intCast(i)) - 1) else (if (i == n - 1) z.pin else z.start + @as(u32, @intCast(i)));
    }
}

/// The place whose top is at or before content offset `y` of a lazy list (from the list's top):
/// the rows' sizes where they are mounted, the mean elsewhere. Clamped to `[0, len)`.
fn placeAt(l: *const List, z: *const LazyRec, gap: f32, y: f32) u32 {
    if (z.len == 0) return 0;
    const unit = @max(l.mean + gap, 1);
    const n = l.places.items.len;
    const pos = l.pos.items[l.head..];
    var at: f32 = undefined;
    if (n == 0 or y < pos[0]) {
        const rows_top = if (n == 0) pos[0] - @as(f32, @floatFromInt(z.len)) * unit else pos[0] - @as(f32, @floatFromInt(l.places.items[0])) * unit;
        at = @floor(@max(y - rows_top, 0) / unit);
    } else {
        // The last row that starts at or before y.
        var lo: usize = 0;
        var hi: usize = n;
        while (lo + 1 < hi) {
            const mid = (lo + hi) / 2;
            if (pos[mid] <= y) lo = mid else hi = mid;
        }
        const first: f32 = @floatFromInt(l.places.items[lo]);
        // The row's own end (its size and gap), then the places the mean covers.
        const own = if (lo + 1 < n) pos[lo + 1] - pos[lo] - @as(f32, @floatFromInt(l.places.items[lo + 1] - l.places.items[lo] - 1)) * unit else l.row_size + gap;
        at = if (y < pos[lo] + own) first else first + 1 + @floor((y - pos[lo] - own) / unit);
    }
    return @intCast(@min(@as(u64, @intFromFloat(@max(at, 0))), z.len - 1));
}

/// The start of place `p` of a lazy list and its size (the mean unless mounted).
fn placeBox(w: *Walker, l: *const List, p: u32, gap: f32) struct { top: f32, size: f32, mounted: bool } {
    const unit = l.mean + gap;
    const n = l.places.items.len;
    for (l.places.items, 0..) |q, i| {
        if (q == p) return .{ .top = l.pos.items[l.head + i], .size = sizeOf(w, l.items.items[l.head + i], l.mean), .mounted = true };
    }
    // Not mounted: from the nearest mounted row before it, else from where the rows begin.
    var i: usize = n;
    while (i > 0) {
        i -= 1;
        if (l.places.items[i] < p) {
            const at = l.head + i;
            const end = l.pos.items[at] + sizeOf(w, l.items.items[at], l.mean) + gap;
            return .{ .top = end + @as(f32, @floatFromInt(p - l.places.items[i] - 1)) * unit, .size = l.mean, .mounted = false };
        }
    }
    var top: f32 = 0;
    for (l.items.items[0..l.head]) |h| top += sizeOf(w, h, l.mean) + gap;
    return .{ .top = top + @as(f32, @floatFromInt(p)) * unit, .size = l.mean, .mounted = false };
}

/// Bring a list up to date: its items (after a structural change) and its sums.
fn refresh(w: *Walker, l: *List, h: u32) void {
    if (l.epoch != w.tree.struct_epoch) collect(w, l, h);
    const lz = w.tree.lazyOf(h);
    // A lazy list: its places and the mean change with the LAZY record, so every frame.
    if (l.sums_dirty or lz != null) sums(w, l, w.tree.node(h).style.gap, lz);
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
    const lazy = w.tree.lazyOf(h) != null;
    if (!structural and !l.sums_dirty and !lazy) return;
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
        applyGoal(w, sc, list);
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
    // WN6: a lazy list has every mounted row walked (the engine mounts the rows in view).
    const lz: ?*const LazyRec = w.tree.lazyOf(h);
    const gap = w.tree.node(h).style.gap;
    const dir = cc.dir;
    const items = l.items.items;
    const count = items.len;
    // Zero-size children: walked as usual (they draw nothing). E8: a leaving item is not drawn.
    for (l.others.items) |o| if (!w.tree.node(o).flags.leaving) w.walkNode(o, cc);
    const vp = sc.si.viewport;
    const len = if (dir == .vertical) vp.h else vp.w;
    if (count == 0) {
        // A lazy list with no row mounted (an empty range): the places, and the range to ask.
        if (lz) |z| {
            _ = spacer(1, dir, @as(f32, @floatFromInt(z.len)) * (l.mean + gap));
            l.first = 0;
            l.last = 0;
            l.walked = 0;
            if (z.len > 0) queueMove(w, z, 0, @min(z.len, z.initial), 0) else reportShown(w, l, z, NONE_SHOWN);
        }
        return;
    }
    const pos = l.pos.items;
    const start = (if (dir == .vertical) vp.y else vp.x) - l.origin;
    var first: usize = 0;
    var last: usize = @min(count, FIRST_FRAME) - 1;
    var fv: usize = 0;
    if (lz != null) last = count - 1;
    if (len > 0) {
        // The first item whose end is past `start`.
        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = (lo + hi) / 2;
            if (pos[mid + 1] - gap > start) hi = mid else lo = mid + 1;
        }
        fv = @min(lo, count - 1);
        if (lz == null) {
            first = fv -| 1;
            var e = fv;
            while (e + 1 < count and pos[e + 1] < start + len) e += 1;
            last = @min(e + 1, count - 1);
        }
    }
    // The space of the places before the first row. A lazy list has it where its rows begin,
    // any other list before its first walked item.
    const unit = l.mean + gap;
    const lead_item = if (lz != null) l.head else first;
    const lead_size = if (lz) |z| @as(f32, @floatFromInt(skipped(l, z, l.head))) * unit else pos[first];
    var lrs: dvui.RectScale = undefined;
    var changed = false;
    var buf: [16]u8 = undefined;
    var focus_i: ?usize = null;
    for (first..last + 1) |i| {
        const it = items[i];
        var c2 = cc;
        if (i == lead_item) lrs = leadSpacer(l, sc, dir, lead_size, pos[lead_item]);
        // A lazy list: the places between the pinned row and the others, as one spacer, and
        // those after the last row when something follows it.
        if (lz) |z| if (i != l.head) {
            const gone = skipped(l, z, i);
            if (gone > 0) _ = spacer(100 + i, dir, @as(f32, @floatFromInt(gone)) * unit);
        };
        c2.margin = if (i > first and gap > 0) (if (dir == .vertical) dvui.Rect{ .y = gap } else dvui.Rect{ .x = gap }) else .{};
        const saw = w.saw_focus;
        w.saw_focus = false;
        w.walkNode(it, c2);
        if (w.saw_focus) focus_i = i;
        w.saw_focus = saw or w.saw_focus;
        const tag = std.fmt.bufPrint(&buf, "n{d}", .{it}) catch unreachable;
        if (dvui.tagGet(tag)) |td| {
            const s = @max(td.rect.h, 0) / @max(sc.scale, 0.0001);
            const sw = @max(td.rect.w, 0) / @max(sc.scale, 0.0001);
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
    // Rows that are not mounted yet, after the head of the list.
    if (lead_item == count) lrs = leadSpacer(l, sc, dir, lead_size, pos[count]);
    const end = pos[last + 1];
    // The trailing space: the items after the last one, and for a lazy list with nothing below
    // its rows the places after them.
    const after: f32 = if (lz) |z| (if (l.places.items.len > 0 and l.head + l.places.items.len == count) @as(f32, @floatFromInt(skipped(l, z, count))) * unit else 0) else 0;
    _ = spacer(2, dir, pos[count] - end + after);
    // The first visible items and where they are now (the next frame keeps them there).
    l.anchors[0] = .{ .h = items[fv], .gen = w.tree.node(items[fv]).gen, .pos = pos[fv] };
    l.anchors[1] = if (fv + 1 < count) .{ .h = items[fv + 1], .gen = w.tree.node(items[fv + 1]).gen, .pos = pos[fv + 1] } else .{};
    l.move_epoch = w.tree.move_epoch;
    l.first = first;
    l.last = last;
    l.walked = last + 1 - first;
    if (lz) |z| lazyStep(w, l, z, start, len, gap, focus_i);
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

/// The leading spacer of a list, at `at` from the list's start, and from where it stands the
/// place of the list in the scroll's content.
fn leadSpacer(l: *List, sc: *const Scroll, dir: dvui.enums.Direction, size: f32, at: f32) dvui.RectScale {
    const lrs = spacer(1, dir, size).rectScale();
    const lead_at = if (dir == .vertical) lrs.r.y else lrs.r.x;
    const inner_at = if (dir == .vertical) sc.inner.y else sc.inner.x;
    l.origin = (lead_at - inner_at) / @max(lrs.s, 0.0001) - (at - size);
    return lrs;
}

/// A lazy list after its rows were walked: the places in view, the range to ask the engine for,
/// the pin of the focused row and the range event. The requests run after the walk
/// (`Walker.dispatchQueued`).
fn lazyStep(w: *Walker, l: *List, z: *const LazyRec, start: f32, len: f32, gap: f32, focus_i: ?usize) void {
    // The focused row stays mounted out of the range (`lazyPin`); no row has the focus: no pin.
    // The focus beside the rows pins none.
    const row_i: ?usize = if (focus_i) |fi| if (fi >= l.head and fi - l.head < l.places.items.len) fi else null else null;
    if (row_i) |fi| {
        const p = l.places.items[fi - l.head];
        if (z.pin != p) if (rowBlock(w, l.items.items[fi])) |b| queuePin(w, z, b);
    } else if (z.pin != NONE) queuePin(w, z, NONE);
    // An empty list beside other content (`{:else}`): no places are in view.
    if (z.len == 0) return reportShown(w, l, z, NONE_SHOWN);
    // The viewport is not known yet (the first frame): the engine's first places stay.
    if (len <= 0) return;
    const fvp = placeAt(l, z, gap, start);
    const lvp = @max(fvp, placeAt(l, z, gap, start + len - 0.01));
    const s = fvp -| z.overscan;
    const e = @min(z.len, lvp + 1 + z.overscan);
    if (s != z.start or e != z.end) queueMove(w, z, s, e, fvp);
    reportShown(w, l, z, .{ fvp, lvp + 1, z.len, z.pin });
}

/// What the range event says of an empty list, as the web host does: "0 0 0 -".
const NONE_SHOWN: [4]u32 = .{ 0, 0, 0, NONE };

/// The range event (`onrange`): the places in view, when they changed since the last one.
fn reportShown(w: *Walker, l: *List, z: *const LazyRec, shown: [4]u32) void {
    if (z.range != NONE and (!l.heard or !std.mem.eql(u32, &shown, &l.shown))) queueFire(w, z, shown);
    l.shown = shown;
    l.heard = true;
}

/// The block handle of a handler in the subtree of row `it`: the engine finds the row from any
/// block in it.
fn rowBlock(w: *Walker, it: u32) ?u64 {
    const n = w.tree.node(it);
    if (n.handlers.items.len > 0) return n.handlers.items[0].block;
    var c = n.first;
    while (c != NONE) : (c = w.tree.node(c).next) if (rowBlock(w, c)) |b| return b;
    return null;
}

fn queueMove(w: *Walker, z: *const LazyRec, start: u32, end: u32, view: u32) void {
    const m: walk_mod.LazyMove = .{ .block = z.block, .slot = z.slot, .start = start, .end = end, .view = view };
    for (w.lazy_moves.items) |*x| if (x.block == z.block and x.slot == z.slot) {
        x.* = m;
        return;
    };
    w.lazy_moves.append(w.gpa, m) catch oom();
}

fn queuePin(w: *Walker, z: *const LazyRec, row: u64) void {
    for (w.lazy_pins.items) |*x| if (x.block == z.block and x.slot == z.slot) {
        x.row = row;
        return;
    };
    w.lazy_pins.append(w.gpa, .{ .block = z.block, .slot = z.slot, .row = row }) catch oom();
}

/// The range event of a lazy each: `Lazy.data` of the places in view, as
/// "<start> <end> <len> <pinned or ->".
fn queueFire(w: *Walker, z: *const LazyRec, shown: [4]u32) void {
    var buf: [64]u8 = undefined;
    const data = if (shown[3] == NONE)
        std.fmt.bufPrint(&buf, "{d} {d} {d} -", .{ shown[0], shown[1], shown[2] }) catch unreachable
    else
        std.fmt.bufPrint(&buf, "{d} {d} {d} {d}", .{ shown[0], shown[1], shown[2], shown[3] }) catch unreachable;
    w.lazy_fires.append(w.gpa, .{ .block = z.block, .index = z.range, .data = w.gpa.dupe(u8, data) catch oom() }) catch oom();
}

// ---------------------------------------------------------------- scroll_to!

/// The lazy list at or inside node `m`: the node itself when it has the lazy each, else the
/// first of its descendants that does.
fn lazyListIn(w: *Walker, m: u32) ?u32 {
    if (w.tree.lazyOf(m) != null) return m;
    var c = w.tree.node(m).first;
    while (c != NONE) : (c = w.tree.node(c).next) if (lazyListIn(w, c)) |x| return x;
    return null;
}

const How = @FieldType(Goal, "how");

/// `ctx.scroll_to!(selector, target, align)` (`say!` kind 3; the platform gives it as call kind
/// 86): `spec` is "k <key> <align>" or "i <index> <align>". An index sets the goal at once; a key
/// waits for the engine's `find` (`Walker.lazy_finds`, run after the walk).
fn scrollTo(w: *Walker, sel: []const u8, spec: []const u8) void {
    var ms: std.ArrayList(u32) = .empty;
    defer ms.deinit(w.gpa);
    checks.select(w.tree, sel, &ms);
    if (ms.items.len == 0) return;
    const list = lazyListIn(w, ms.items[0]) orelse return;
    const z = w.tree.lazyOf(list) orelse return;
    const sp = std.mem.lastIndexOfScalar(u8, spec, ' ') orelse return;
    if (sp < 2) return;
    const word = spec[sp + 1 ..];
    const how: How = if (std.mem.eql(u8, word, "start")) .start else if (std.mem.eql(u8, word, "center")) .center else if (std.mem.eql(u8, word, "end")) .end else .nearest;
    const arg = spec[2..sp];
    if (spec[0] == 'i') {
        const i = std.fmt.parseInt(u32, arg, 10) catch return;
        if (z.len > 0) setGoal(w, list, @min(i, z.len - 1), how);
    } else if (spec[0] == 'k') {
        w.lazy_finds.append(w.gpa, .{ .list = list, .block = z.block, .slot = z.slot, .key = w.gpa.dupe(u8, arg) catch oom(), .how = @backingInt(how) }) catch oom();
    }
}

/// The scroll goal of lazy list `list`: place `place` at `how` of its viewport.
pub fn setGoal(w: *Walker, list: u32, place: u32, how: How) void {
    const l = listOf(w, list);
    l.goal = .{ .place = place, .how = how };
    dvui.refresh(null, @src(), null);
}

/// The `scroll_to!` calls of the handlers since the last frame (`tasks.takeScrollTo`).
fn takeScrollTo(w: *Walker) void {
    while (tasks.takeScrollTo()) |r| {
        defer tasks.freeScrollTo(r);
        scrollTo(w, r.sel, r.spec);
    }
}

/// Before the scroll area: move the offset towards the goal of a `scroll_to!`. The place's top
/// and size are exact once its row is mounted; before that the mean sizes give an estimate, and
/// the range follows it (the walk asks the engine for the rows there).
fn applyGoal(w: *Walker, sc: *Scroll, h: u32) void {
    const l = listState(w, h) orelse return;
    const g = l.goal orelse return;
    const vertical = sc.dir == .vertical;
    const vlen = if (vertical) sc.si.viewport.h else sc.si.viewport.w;
    if (vlen <= 0 or w.tree.lazyOf(h) == null) {
        if (vlen > 0) l.goal = null;
        return;
    }
    const b = placeBox(w, l, g.place, w.tree.node(h).style.gap);
    const cur = (if (vertical) sc.si.viewport.y else sc.si.viewport.x) - l.origin;
    const want = @max(0, switch (g.how) {
        .start => b.top,
        .center => b.top + b.size / 2 - vlen / 2,
        .end => b.top + b.size - vlen,
        .nearest => if (b.top < cur) b.top else if (b.top + b.size > cur + vlen) b.top + b.size - vlen else cur,
    });
    const err = @abs(want - cur);
    if (err > 0.5) {
        if (vertical) sc.si.viewport.y = want + l.origin else sc.si.viewport.x = want + l.origin;
    }
    if ((b.mounted and err <= 0.5) or g.tries >= GOAL_TRIES) {
        l.goal = null;
    } else {
        l.goal.?.tries += 1;
        dvui.refresh(null, @src(), null);
    }
}
