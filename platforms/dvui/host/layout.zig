//! CSS M3: layout by the Zig port of Taffy (`zig/taffy`) on the retained tree
//! (docs/gpu/styling-css.md 7; docs/gpu/DESIGN.md "CSS M3: Taffy layout"). Renderer-
//! agnostic: nothing here imports DVUI. The walk (`place.zig`) supplies the measure
//! functions (`Env`), runs a layout per root and places every widget at its rect with
//! DVUI's `Options.rect`.
//!
//! - **The layout tree** is the retained tree seen through a filter. A node's role is
//!   `container` (window, column, row, flow, stack, grid, field, unknown tags, button,
//!   scroll: Taffy lays out its children) or `leaf` (everything else that draws: text,
//!   labels, inputs and DVUI's composite widgets, measured). Its layout children are its
//!   drawn children in flow: not `display: none`, not a hidden tree row, not a child OS
//!   window, not an overlay that floats (dialog, toasts).
//! - **Roots.** A container that DVUI places (a window; the content of a composite
//!   widget, an overlay or a culled list's item) is a root: `measureRoot` gives DVUI its
//!   size (fit-content in the space it has), `layoutRoot` lays its subtree out in the
//!   border box DVUI gave it.
//! - **Measure functions.** Text and plain labels: the font, exact, wrapping for a width
//!   (`Env.text`). Other leaves: the min size DVUI recorded for the widget last frame
//!   (`record`; a widget shown for the first time settles one frame later).
//! - **Culled lists** (a scroll's long column, `cull.zig`) are leaves: DVUI stacks the
//!   visible rows between two spacers as before; each row is a root of its own.
//! - **Styles.** `taffy.Style` is built from the node's `props.Style` (typed props and
//!   the CSS groups the cascade mapped onto it, by rank) and, for a cascaded node, the
//!   computed winners of the properties `props.Style` cannot hold (flex grow, shrink and
//!   basis, both gaps, margins, position and insets, overflow, aspect ratio, box
//!   sizing, the grid templates, areas and placement, self alignment, percentages and
//!   `calc()`). Typed props keep DVUI's meaning: `Fill` is `flex: 1 1 auto` on the parent's
//!   main axis and `align-self: stretch` on its cross axis; a container's items are
//!   aligned at the start unless `align` (or CSS `align-items`) says otherwise.
//! - **Invalidation.** `beginFrame` follows the tree's dirty flags (before the walk
//!   clears them): a node marked `layout` gets a new style and its layout caches and its
//!   ancestors' are cleared (Taffy's `mark_dirty`); a container whose inherited font
//!   changed clears its subtree. A clean root is one cache lookup.
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;
const taffy = @import("taffy");
const tree_mod = @import("tree.zig");
const props = @import("props.zig");
const css = @import("css/root.zig");

const Tree = tree_mod.Tree;
const Node = tree_mod.Node;
const Kind = tree_mod.Kind;
const NONE = tree_mod.NONE;
const Prop = css.properties.Prop;
const PV = css.properties.PV;
const Token = css.tokenizer.Token;
const Allocator = std.mem.Allocator;
const Length = taffy.Length;
const Style = taffy.Style;
const NodeId = taffy.NodeId;
const LayoutInput = taffy.LayoutInput;
const LayoutOutput = taffy.LayoutOutput;
const AvailableSpace = taffy.AvailableSpace;
const TSize = taffy.Size;

/// A scroll's column with at least this many drawn children is culled (`cull.MIN_ITEMS`).
pub const LIST_MIN = 64;

fn oom() noreturn {
    @panic("layout: out of memory");
}

pub const Role = enum(u8) { none, container, leaf };
pub const Measure = enum(u8) { none, text, recorded };

/// DVUI's own frame of a widget kind: its padding and border (when the props set none).
pub const Frame = struct { pad: [4]f32 = .{ 0, 0, 0, 0 }, border: f32 = 0 };

/// What the renderer provides.
pub const Env = struct {
    ctx: *anyopaque,
    /// The content size of a text leaf (`isText`). `width`: the line width (null: one
    /// line, the max-content size); `min_content`: the widest word.
    text: *const fn (ctx: *anyopaque, h: u32, width: ?f32, min_content: bool) [2]f32,
    /// A leaf measured by its text (a text node, a plain label), not by its widget.
    is_text: *const fn (ctx: *anyopaque, h: u32) bool,
    frame: *const fn (ctx: *anyopaque, k: Kind) Frame,
    /// The font `h`'s text is drawn in (inherited), as a key.
    font_key: *const fn (ctx: *anyopaque, h: u32) u64,
};

pub const Stats = struct {
    /// Root layouts that laid something out (a clean root is a cache hit: not counted).
    runs: u64 = 0,
    /// Nodes laid out (Taffy's `setUnroundedLayout`).
    nodes: u64 = 0,
    /// Leaf measurements.
    measures: u64 = 0,
    /// Time in `layoutRoot` and `measureRoot`, ns, in all and this frame.
    ns: u64 = 0,
    frame_ns: u64 = 0,
    frame_runs: u64 = 0,
    /// The most time in one frame, ns.
    frame_max_ns: u64 = 0,
    /// Nodes invalidated by `beginFrame` and `record`.
    invalidated: u64 = 0,
    /// Style builds.
    styles: u64 = 0,
    /// Measured leaves whose recorded size changed (`record`).
    records: u64 = 0,
};

const LNode = struct {
    gen: u32,
    used: u64 = 0,
    cache: taffy.Cache = .empty,
    un: taffy.Layout = .{},
    fin: taffy.Layout = .{},
    style: Style = .{},
    style_ok: bool = false,
    role: Role = .none,
    meas: Measure = .none,
    /// What children's styles depend on (display, direction, `equal`, stack).
    ckey: u64 = 0,
    /// The parent's `ckey` this style was built with.
    pkey: u64 = 0,
    kids: std.ArrayList(u32) = .empty,
    kids_ok: bool = false,
    /// The layout parent (NONE: a root, or not in a layout).
    parent: u32 = NONE,
    /// The containing block of an absolutely positioned node (its location is relative to it).
    cb: u32 = NONE,
    hoisted: std.ArrayList(NodeId) = .empty,
    grid: ?taffy.DetailedGridInfo = null,
    /// Grid tracks and names of the style.
    mem: std.heap.ArenaAllocator,
    /// DVUI's min size of the widget (border box), last frame.
    recorded: ?[2]f32 = null,
    /// `measureRoot`'s last answer: the available width and height (NaN: none) and the
    /// size. Cleared with the cache.
    memo: ?[4]f32 = null,
    /// The border box `layoutRoot` last laid this root out in. Cleared with the cache.
    laid: ?[2]f32 = null,
    font: u64 = 0,
    /// A scroll's vertical scroll bar width while DVUI shows the bar.
    gutter: f32 = 0,

    fn deinit(n: *LNode, gpa: Allocator) void {
        n.cache.deinit(gpa);
        n.kids.deinit(gpa);
        n.hoisted.deinit(gpa);
        if (n.grid) |*g| g.deinit(gpa);
        n.mem.deinit();
    }
};

/// A placed node: its border box relative to its layout parent's content box, and the
/// padding and border Taffy resolved (left, top, right, bottom).
pub const Placed = struct { x: f32, y: f32, w: f32, h: f32, pad: [4]f32, border: [4]f32 };

pub fn drawn(k: Kind) bool {
    return switch (k) {
        .anchor, .sub, .task, .option, .root => false,
        else => true,
    };
}

fn isContainerKind(k: Kind) bool {
    return switch (k) {
        .window, .column, .row, .flow, .stack, .grid, .unknown, .field, .button, .scroll => true,
        else => false,
    };
}

fn drawnCount(t: *Tree, h: u32, limit: usize) usize {
    var k: usize = 0;
    var c = t.node(h).first;
    while (c != NONE) : (c = t.node(c).next) {
        if (drawn(t.node(c).kind)) k += 1;
        if (k >= limit) break;
    }
    return k;
}

/// The list `cull.zig` culls (`cull.findList`): a scroll with a lazy each or with many
/// children, or the only drawn column or row of a scroll that has one (WN6: a lazy each
/// is a list whatever its length).
pub fn isCulledList(t: *Tree, h: u32) bool {
    const n = t.node(h);
    if (n.kind == .scroll) return t.lazyOf(h) != null or drawnCount(t, h, LIST_MIN) >= LIST_MIN;
    if (n.kind != .column and n.kind != .row) return false;
    const p = n.parent;
    if (p == NONE or t.node(p).kind != .scroll) return false;
    if (t.lazyOf(p) != null or drawnCount(t, p, LIST_MIN) >= LIST_MIN) return false;
    if (drawnCount(t, p, 2) != 1) return false;
    return t.lazyOf(h) != null or drawnCount(t, h, LIST_MIN) >= LIST_MIN;
}

pub fn roleOf(t: *Tree, h: u32) Role {
    const n = t.node(h);
    if (!drawn(n.kind)) return .none;
    if (isContainerKind(n.kind)) return if (isCulledList(t, h)) .leaf else .container;
    return .leaf;
}

/// A child that takes part in its parent's layout.
pub fn inFlow(t: *Tree, h: u32) bool {
    const n = t.node(h);
    if (!drawn(n.kind)) return false;
    if (n.style.css_display_none or n.flags.hidden) return false;
    return switch (n.kind) {
        // A child OS window; overlays that float over the window.
        .window, .dialog, .toasts => false,
        else => true,
    };
}

// ------------------------------------------------------------ calc()

/// `calc(px + pct%)` as a handle: the two f32s in one word (no table to keep).
fn calcLen(px: f32, pct: f32) Length {
    const lo: u64 = @as(u32, @bitCast(px));
    const hi: u64 = @as(u32, @bitCast(pct));
    return .calc(@intCast(lo | (hi << 32)));
}

fn calcResolve(_: ?*const anyopaque, handle: taffy.style.CalcHandle, basis: f32) f32 {
    const v: u64 = @intCast(handle);
    const px: f32 = @bitCast(@as(u32, @truncate(v)));
    const pct: f32 = @bitCast(@as(u32, @truncate(v >> 32)));
    return px + pct / 100 * basis;
}

const calc_resolver: taffy.Calc = .{ .func = calcResolve };

// ------------------------------------------------------------ the layout state

pub const Layout = struct {
    gpa: Allocator,
    tree: *Tree,
    env: Env,
    slots: std.ArrayList(?*LNode) = .empty,
    frame_no: u64 = 0,
    stats: Stats = .{},
    /// The scale and theme generation the caches were computed for (a change clears all).
    epoch: u64 = 0,

    pub fn init(gpa: Allocator, tree: *Tree, env: Env) Layout {
        return .{ .gpa = gpa, .tree = tree, .env = env };
    }

    pub fn deinit(l: *Layout) void {
        for (l.slots.items) |s| if (s) |ln| {
            ln.deinit(l.gpa);
            l.gpa.destroy(ln);
        };
        l.slots.deinit(l.gpa);
    }

    /// The layout state of `h` (made or reset for a new generation of the handle).
    fn get(l: *Layout, h: u32) *LNode {
        if (h >= l.slots.items.len) l.slots.appendNTimes(l.gpa, null, h + 1 - l.slots.items.len) catch oom();
        const gen = l.tree.node(h).gen;
        if (l.slots.items[h]) |ln| {
            if (ln.gen != gen) {
                ln.deinit(l.gpa);
                ln.* = .{ .gen = gen, .mem = .init(l.gpa) };
            }
            ln.used = l.frame_no;
            return ln;
        }
        const ln = l.gpa.create(LNode) catch oom();
        ln.* = .{ .gen = gen, .mem = .init(l.gpa), .used = l.frame_no };
        l.slots.items[h] = ln;
        return ln;
    }

    fn peek(l: *Layout, h: u32) ?*LNode {
        if (h >= l.slots.items.len) return null;
        const ln = l.slots.items[h] orelse return null;
        if (ln.gen != l.tree.node(h).gen) return null;
        ln.used = l.frame_no;
        return ln;
    }

    /// The layout children of `h`.
    fn kidsOf(l: *Layout, h: u32) []const u32 {
        const ln = l.get(h);
        if (ln.kids_ok) return ln.kids.items;
        ln.kids.clearRetainingCapacity();
        if (roleOf(l.tree, h) == .container) {
            var c = l.tree.node(h).first;
            while (c != NONE) : (c = l.tree.node(c).next) {
                if (!inFlow(l.tree, c)) continue;
                ln.kids.append(l.gpa, c) catch oom();
                const k = l.get(c);
                if (k.parent != h) {
                    k.parent = h;
                    k.style_ok = false;
                    clearCache(k, l.gpa);
                }
            }
        }
        ln.kids_ok = true;
        return ln.kids.items;
    }

    /// The `ckey` of `h`'s layout parent (0: none).
    fn parentKey(l: *Layout, h: u32) u64 {
        const p = l.tree.node(h).parent;
        if (p == NONE or roleOf(l.tree, p) != .container or !inFlow(l.tree, h)) return 0;
        _ = l.styleOf(p);
        return l.get(p).ckey;
    }

    /// `h`'s style, built again when the node or its parent's layout kind changed (the
    /// node's caches are cleared then).
    pub fn styleOf(l: *Layout, h: u32) *const Style {
        const pk = l.parentKey(h);
        const ln = l.get(h);
        if (!ln.style_ok or ln.pkey != pk) {
            l.build(h, ln);
            ln.style_ok = true;
            ln.pkey = pk;
            clearCache(ln, l.gpa);
            l.stats.styles += 1;
        }
        return &ln.style;
    }

    /// Clear the caches of `h` and its ancestors (Taffy's `mark_dirty`).
    fn dirtyCaches(l: *Layout, h: u32) void {
        if (l.peek(h)) |ln| clearCache(ln, l.gpa);
        var at = l.tree.node(h).parent;
        while (at != NONE) : (at = l.tree.node(at).parent) {
            if (l.peek(at)) |p| clearCache(p, l.gpa);
        }
    }

    /// `h` changed (style, text, children): a new style and kids, its caches and its
    /// ancestors' cleared, its parent's kids collected again.
    pub fn invalidate(l: *Layout, h: u32) void {
        l.stats.invalidated += 1;
        if (l.peek(h)) |ln| {
            ln.style_ok = false;
            ln.kids_ok = false;
        }
        const p = l.tree.node(h).parent;
        if (p != NONE) if (l.peek(p)) |pl| {
            pl.kids_ok = false;
        };
        l.dirtyCaches(h);
    }

    fn invalidateSubtree(l: *Layout, h: u32) void {
        if (l.peek(h)) |ln| {
            ln.style_ok = false;
            ln.kids_ok = false;
            clearCache(ln, l.gpa);
        }
        var c = l.tree.node(h).first;
        while (c != NONE) : (c = l.tree.node(c).next) l.invalidateSubtree(c);
    }

    /// Clear everything (a scale or theme change: every text measures again).
    pub fn invalidateAll(l: *Layout) void {
        for (l.slots.items) |s| if (s) |ln| {
            ln.style_ok = false;
            ln.kids_ok = false;
            clearCache(ln, l.gpa);
        };
    }

    /// Before the walk (the tree's dirty flags are still set): invalidate what changed.
    pub fn beginFrame(l: *Layout) void {
        l.frame_no += 1;
        l.stats.frame_max_ns = @max(l.stats.frame_max_ns, l.stats.frame_ns);
        l.stats.frame_ns = 0;
        l.stats.frame_runs = 0;
        if (l.tree.dirty) l.scan(0);
        if (l.frame_no % 256 == 0) l.sweep();
    }

    fn scan(l: *Layout, h: u32) void {
        const n = l.tree.node(h);
        if (n.dirty.layout) {
            l.invalidate(h);
            if (isContainerKind(n.kind) and h < l.slots.items.len and l.slots.items[h] != null) {
                const key = l.env.font_key(l.env.ctx, h);
                if (l.peek(h)) |ln| {
                    if (ln.font != key) {
                        ln.font = key;
                        l.invalidateSubtree(h);
                    }
                }
            }
        }
        if (!n.dirty.subtree) return;
        var c = n.first;
        while (c != NONE) : (c = l.tree.node(c).next) l.scan(c);
    }

    /// Free the state of nodes not used for 256 frames (culled rows scrolled away).
    fn sweep(l: *Layout) void {
        for (l.slots.items, 0..) |s, h| {
            const ln = s orelse continue;
            if (ln.used + 256 > l.frame_no) continue;
            const n = l.tree.node(@intCast(h));
            if (n.live and ln.gen == n.gen and n.parent != NONE) {
                if (l.peek(n.parent)) |p| {
                    p.kids_ok = false;
                    l.dirtyCaches(n.parent);
                }
            }
            ln.deinit(l.gpa);
            l.gpa.destroy(ln);
            l.slots.items[h] = null;
        }
    }

    /// DVUI's min size of a measured leaf this frame (border box). True when it changed
    /// (the caller asks for one more frame).
    pub fn record(l: *Layout, h: u32, w: f32, hh: f32) bool {
        const ln = l.peek(h) orelse return false;
        if (ln.meas != .recorded) return false;
        if (ln.recorded) |r| if (@abs(r[0] - w) < 0.5 and @abs(r[1] - hh) < 0.5) return false;
        ln.recorded = .{ w, hh };
        l.stats.invalidated += 1;
        l.stats.records += 1;
        l.dirtyCaches(h);
        return true;
    }

    /// A scroll's vertical bar (its width while DVUI shows it, else 0). True when it changed.
    pub fn setGutter(l: *Layout, h: u32, w: f32) bool {
        const ln = l.peek(h) orelse return false;
        if (@abs(ln.gutter - w) < 0.5) return false;
        ln.gutter = w;
        ln.style_ok = false;
        l.dirtyCaches(h);
        return true;
    }

    pub fn roleAt(l: *Layout, h: u32) Role {
        return roleOf(l.tree, h);
    }

    /// A leaf whose size DVUI measures (a composite widget): walked in a slot box.
    pub fn measured(l: *Layout, h: u32) bool {
        const ln = l.peek(h) orelse return false;
        return ln.role == .leaf and ln.meas == .recorded and !isCulledList(l.tree, h);
    }

    // ------------------------------------------------------------ roots

    fn rootView(l: *Layout, h: u32) View {
        var v = View{ .l = l, .root = h, .root_style = l.styleOf(h).* };
        // DVUI places the root: its margins and offsets are DVUI's.
        v.root_style.margin = taffy.style.rectZero();
        v.root_style.position = .relative;
        v.root_style.inset = taffy.style.rectAuto();
        return v;
    }

    /// The border-box size of root `h` in `avail` (null: unbounded): its fit-content
    /// size, which DVUI takes as the widget's min size.
    pub fn measureRoot(l: *Layout, h: u32, avail_w: ?f32, avail_h: ?f32) [2]f32 {
        const aw = avail_w orelse std.math.nan(f32);
        const ah = avail_h orelse std.math.nan(f32);
        const same = struct {
            fn f(a: f32, b: f32) bool {
                return a == b or (std.math.isNan(a) and std.math.isNan(b));
            }
        }.f;
        _ = l.styleOf(h); // a stale style clears the memo
        if (l.get(h).memo) |m| if (same(m[0], aw) and same(m[1], ah)) return .{ m[2], m[3] };
        const t0 = now();
        defer l.timed(t0);
        var v = l.rootView(h);
        const inputs: LayoutInput = .{
            .run_mode = .compute_size,
            .sizing_mode = .inherent_size,
            .axis = .both,
            .known_dimensions = .{ .width = null, .height = null },
            .parent_size = .{ .width = avail_w, .height = avail_h },
            .available_space = .{
                .width = if (avail_w) |x| .{ .definite = x } else .max_content,
                .height = if (avail_h) |x| .{ .definite = x } else .max_content,
            },
        };
        var out = taffy.computeChildLayoutDefault(&v, h, inputs, null) catch oom();
        defer out.deinit(l.gpa);
        l.get(h).memo = .{ aw, ah, out.size.width, out.size.height };
        return .{ out.size.width, out.size.height };
    }

    /// Lay out root `h` in the border box DVUI gave it. Cheap when nothing changed (one
    /// cache lookup at the root).
    pub fn layoutRoot(l: *Layout, h: u32, w: f32, hh: f32) void {
        // Nothing below changed and the same box: the placements stand.
        _ = l.styleOf(h);
        if (l.get(h).laid) |b| if (b[0] == w and b[1] == hh and l.get(h).parent == NONE) return;
        const t0 = now();
        defer l.timed(t0);
        l.get(h).parent = NONE;
        var v = l.rootView(h);
        v.root_style.size = .{ .width = .px(w), .height = .px(hh) };
        v.root_style.min_size = taffy.style.sizeAuto();
        v.root_style.max_size = taffy.style.sizeAuto();
        taffy.computeRootLayout(&v, h, .{ .width = .{ .definite = w }, .height = .{ .definite = hh } }) catch oom();
        if (v.laid > 0) {
            taffy.roundLayout(&v, h);
            l.stats.runs += 1;
            l.stats.frame_runs += 1;
            l.stats.nodes += v.laid;
        } else {
            const ln = l.get(h);
            ln.fin.size = .{ .width = @round(ln.un.size.width), .height = @round(ln.un.size.height) };
        }
        l.get(h).laid = .{ w, hh };
    }

    fn timed(l: *Layout, t0: u64) void {
        const d = now() -| t0;
        l.stats.ns += d;
        l.stats.frame_ns += d;
    }

    /// The rect of `h` when its layout parent is `parent` (the container walking it).
    pub fn placed(l: *Layout, h: u32, parent: u32) ?Placed {
        if (parent == NONE) return null;
        const ln = l.peek(h) orelse return null;
        if (ln.parent != parent or !ln.style_ok) return null;
        const pl = l.peek(parent) orelse return null;
        const f = &ln.fin;
        var x = f.location.x - pl.fin.padding.left - pl.fin.border.left;
        var y = f.location.y - pl.fin.padding.top - pl.fin.border.top;
        if (ln.style.position.isOutOfFlow() and ln.cb != NONE and ln.cb != parent) {
            const a = l.absOrigin(ln.cb);
            const b = l.absOrigin(parent);
            x += a[0] - b[0];
            y += a[1] - b[1];
        }
        return .{
            .x = x,
            .y = y,
            .w = f.size.width,
            .h = f.size.height,
            .pad = .{ f.padding.left, f.padding.top, f.padding.right, f.padding.bottom },
            .border = .{ f.border.left, f.border.top, f.border.right, f.border.bottom },
        };
    }

    /// The border-box origin of `h` relative to its root.
    fn absOrigin(l: *Layout, h: u32) [2]f32 {
        var x: f32 = 0;
        var y: f32 = 0;
        var at = h;
        var guard: usize = 0;
        while (guard < 4096) : (guard += 1) {
            const ln = l.peek(at) orelse break;
            if (ln.parent == NONE and !(ln.style.position.isOutOfFlow() and ln.cb != NONE)) break;
            x += ln.fin.location.x;
            y += ln.fin.location.y;
            at = if (ln.style.position.isOutOfFlow() and ln.cb != NONE) ln.cb else ln.parent;
            if (at == NONE) break;
        }
        return .{ x, y };
    }

    /// The final layout of `h` (a root's own size, a scroll's content size).
    pub fn layoutOf(l: *Layout, h: u32) ?*const taffy.Layout {
        const ln = l.peek(h) orelse return null;
        return &ln.fin;
    }

    /// The layout children of `h` (for the scroll's content extent).
    pub fn kids(l: *Layout, h: u32) []const u32 {
        return l.kidsOf(h);
    }

    /// The padding and border of `h`'s style resolved against `basis` (a root's frame
    /// before it is laid out).
    pub fn frameOf(l: *Layout, h: u32, basis: f32) struct { pad: [4]f32, border: [4]f32 } {
        const st = l.styleOf(h);
        const r = struct {
            fn f(x: Length, b: f32) f32 {
                return switch (x.tag) {
                    .length => x.value,
                    .percent => x.value * b,
                    .calc => calcResolve(null, x.calc_handle, b),
                    else => 0,
                };
            }
        }.f;
        return .{
            .pad = .{ r(st.padding.left, basis), r(st.padding.top, basis), r(st.padding.right, basis), r(st.padding.bottom, basis) },
            .border = .{ r(st.border.left, basis), r(st.border.top, basis), r(st.border.right, basis), r(st.border.bottom, basis) },
        };
    }

    // ------------------------------------------------------------ styles

    fn build(l: *Layout, h: u32, ln: *LNode) void {
        if (ln.grid) |*g| {
            g.deinit(l.gpa);
            ln.grid = null;
        }
        _ = ln.mem.reset(.retain_capacity);
        const a = ln.mem.allocator();
        const t = l.tree;
        const n = t.node(h);
        const s = &n.style;
        const comp = n.css.computed != null;
        const role = roleOf(t, h);
        ln.role = role;
        ln.meas = if (role == .leaf)
            (if (n.kind == .spacer) .none else if (l.env.is_text(l.env.ctx, h)) .text else .recorded)
        else
            .none;
        var st: Style = .{};

        // The parent's layout kind.
        const PK = enum { none, row, col, grid, stack, block };
        var pk: PK = .none;
        var pequal = false;
        const p = n.parent;
        if (p != NONE and roleOf(t, p) == .container and inFlow(t, h)) {
            const ps = l.styleOf(p);
            pk = switch (ps.display) {
                .flex => if (ps.flex_direction.isRow()) .row else .col,
                .grid => if (t.node(p).kind == .stack) .stack else .grid,
                else => .block,
            };
            pequal = t.node(p).style.equal and t.node(p).kind != .grid;
        }

        // ---- the container
        if (role == .container) {
            var disp: taffy.Display = .flex;
            var dir: taffy.FlexDirection = .column;
            switch (n.kind) {
                .row, .button => dir = .row,
                .flow => {
                    dir = .row;
                    st.flex_wrap = .wrap;
                },
                .grid, .stack => disp = .grid,
                else => {},
            }
            if (s.flex_dir) |fd| dir = if (fd == .row) .row else .column;
            if (comp) {
                if (win(n, .display)) |d| if (d == .kw) {
                    disp = displayOf(d.kw, disp);
                };
                if (win(n, .flex_direction)) |d| if (d == .kw) {
                    const eq = std.mem.eql;
                    if (eq(u8, d.kw, "row")) dir = .row else if (eq(u8, d.kw, "row-reverse")) dir = .row_reverse else if (eq(u8, d.kw, "column")) dir = .column else if (eq(u8, d.kw, "column-reverse")) dir = .column_reverse;
                };
                if (win(n, .flex_wrap)) |d| if (d == .kw) {
                    const eq = std.mem.eql;
                    st.flex_wrap = if (eq(u8, d.kw, "wrap")) .wrap else if (eq(u8, d.kw, "wrap-reverse")) .wrap_reverse else .no_wrap;
                };
            }
            st.display = disp;
            st.flex_direction = dir;
            // Items at the start (DVUI's meaning, also for CSS without `align-items`).
            st.align_items = if (s.align_items) |x| alignItems(x) else if (n.kind == .button) .center else .start;
            if (comp) if (win(n, .align_items)) |v| if (v == .kw) {
                if (std.mem.eql(u8, v.kw, "baseline") or std.mem.eql(u8, v.kw, "first") or std.mem.eql(u8, v.kw, "last")) st.align_items = .baseline;
            };
            st.justify_content = justifyOf(s.justify);
            if (n.kind == .button and s.justify == .start) st.justify_content = .center;
            if (comp) if (win(n, .justify_content)) |v| if (v == .kw) {
                if (std.mem.eql(u8, v.kw, "space-around")) st.justify_content = .{ .keyword = .space_around };
            };
            if (comp) {
                if (win(n, .align_content)) |v| if (v == .kw) if (alignContentKw(v.kw)) |x| {
                    st.align_content = x;
                };
                if (win(n, .justify_items)) |v| if (v == .kw) if (alignItemsKw(v.kw)) |x| {
                    st.justify_items = x;
                };
            }
            // Gaps: the typed gap on the main axis (both for a flow and a grid).
            const g = Length.px(s.gap);
            if (disp == .grid or st.flex_wrap != .no_wrap) {
                st.gap = .{ .width = g, .height = g };
            } else if (dir.isRow()) st.gap.width = g else st.gap.height = g;
            if (comp) {
                const main_is_row = disp == .flex and dir.isRow();
                if (win(n, .column_gap)) |v| if (lenOf(v)) |x| {
                    if (!(disp == .flex and main_is_row and s.gap != lpx(v))) st.gap.width = x;
                };
                if (win(n, .row_gap)) |v| if (lenOf(v)) |x| {
                    if (!(disp == .flex and !main_is_row and s.gap != lpx(v))) st.gap.height = x;
                };
            }
            if (disp == .grid) l.gridContainer(h, &st, a);
            if (n.kind == .scroll) {
                st.overflow = switch (s.axis) {
                    .y => .{ .x = .hidden, .y = .scroll },
                    .x => .{ .x = .scroll, .y = .hidden },
                    .xy => .{ .x = .scroll, .y = .scroll },
                };
                st.scrollbar_width = ln.gutter;
            }
        }

        // ---- size, padding, border
        var fill_h = s.width == .fill;
        var fill_v = s.height == .fill;
        // DVUI widgets that expand by default (walk: their own `expand`).
        switch (n.kind) {
            .split => if (s.width == .fit and s.height == .fit) {
                fill_h = true;
                fill_v = true;
            },
            .progress => if (s.width == .fit) {
                fill_h = true;
            },
            .table => if (s.width == .fit) {
                fill_h = true;
                if (s.height == .fit) fill_v = true;
            },
            .menu, .menu_item => if (p == NONE or t.node(p).kind != .menu_bar) {
                if (s.width == .fit) fill_h = true;
            },
            else => {},
        }
        st.size = .{ .width = typedLen(s.width), .height = typedLen(s.height) };
        st.min_size = .{ .width = if (s.min[0]) |v| Length.px(v) else .auto, .height = if (s.min[1]) |v| Length.px(v) else .auto };
        st.max_size = .{ .width = if (s.max[0]) |v| Length.px(v) else .auto, .height = if (s.max[1]) |v| Length.px(v) else .auto };
        if (comp) {
            if (win(n, .width)) |v| if (std.meta.eql(mapSize(v), s.width)) if (lenOf(v)) |x| {
                if (!(x.isStretch())) st.size.width = x;
            };
            if (win(n, .height)) |v| if (std.meta.eql(mapSize(v), s.height)) if (lenOf(v)) |x| {
                if (!(x.isStretch())) st.size.height = x;
            };
            const mm = [_]struct { Prop, *Length, ?f32 }{
                .{ .min_width, &st.min_size.width, s.min[0] },
                .{ .min_height, &st.min_size.height, s.min[1] },
                .{ .max_width, &st.max_size.width, s.max[0] },
                .{ .max_height, &st.max_size.height, s.max[1] },
            };
            for (mm) |x| if (win(n, x[0])) |v| {
                if (std.meta.eql(lpxOpt(v), x[2])) if (lenOf(v)) |len| {
                    x[1].* = len;
                };
            };
        }
        const fr = l.env.frame(l.env.ctx, n.kind);
        const text_kind = n.kind == .text or n.kind == .label;
        const pad_set = s.pad[0] != 0 or s.pad[1] != 0 or s.pad[2] != 0 or s.pad[3] != 0 or s.pad_explicit;
        const pad: [4]f32 = if (pad_set or text_kind) s.pad else fr.pad;
        st.padding = .{ .left = .px(pad[0]), .top = .px(pad[1]), .right = .px(pad[2]), .bottom = .px(pad[3]) };
        if (comp) {
            const pp = [_]struct { Prop, *Length, f32 }{
                .{ .padding_left, &st.padding.left, s.pad[0] },
                .{ .padding_top, &st.padding.top, s.pad[1] },
                .{ .padding_right, &st.padding.right, s.pad[2] },
                .{ .padding_bottom, &st.padding.bottom, s.pad[3] },
            };
            // A percentage the style dropped (its px is 0).
            for (pp) |x| if (x[2] == 0) if (win(n, x[0])) |v| if (v == .lp and v.lp.has_pct) if (lenOf(v)) |len| {
                x[1].* = len;
            };
        }
        const bpx: f32 = if (s.border) |b| b.px else fr.border;
        st.border = .{ .left = .px(bpx), .top = .px(bpx), .right = .px(bpx), .bottom = .px(bpx) };

        // ---- CSS-only box properties
        if (comp) {
            const ms = [_]struct { Prop, *Length }{
                .{ .margin_left, &st.margin.left },   .{ .margin_top, &st.margin.top },
                .{ .margin_right, &st.margin.right }, .{ .margin_bottom, &st.margin.bottom },
            };
            for (ms) |x| if (win(n, x[0])) |v| if (lenOf(v)) |len| {
                x[1].* = len;
            };
            if (win(n, .position)) |v| if (v == .kw) {
                const eq = std.mem.eql;
                st.position = if (eq(u8, v.kw, "absolute") or eq(u8, v.kw, "fixed")) .absolute else if (eq(u8, v.kw, "relative") or eq(u8, v.kw, "sticky")) .relative else .static;
            };
            const ins = [_]struct { Prop, *Length }{
                .{ .left, &st.inset.left },   .{ .top, &st.inset.top },
                .{ .right, &st.inset.right }, .{ .bottom, &st.inset.bottom },
            };
            for (ins) |x| if (win(n, x[0])) |v| if (lenOf(v)) |len| {
                x[1].* = len;
            };
            if (n.kind != .scroll) {
                if (win(n, .overflow_x)) |v| if (v == .kw) {
                    st.overflow.x = overflowOf(v.kw);
                };
                if (win(n, .overflow_y)) |v| if (v == .kw) {
                    st.overflow.y = overflowOf(v.kw);
                };
            }
            if (win(n, .box_sizing)) |v| if (v.isKw("content-box")) {
                st.box_sizing = .content_box;
            };
            if (win(n, .aspect_ratio)) |v| st.aspect_ratio = aspectOf(v);
        }

        // ---- as a child of its parent
        switch (pk) {
            .row, .col => {
                const main_fill = if (pk == .row) fill_h else fill_v;
                const cross_fill = if (pk == .row) fill_v else fill_h;
                // `Fill` grows from its content size (DVUI's `expand`: the min size and a
                // share of what is left): `flex: 1 1 auto`. `equal`: `flex: 1 1 0` and no
                // min size, so the slots are equal.
                if (main_fill or pequal or (n.kind == .spacer and (if (pk == .row) s.width else s.height) == .fit)) {
                    st.flex_grow = 1;
                    st.flex_shrink = 1;
                }
                if (pequal) {
                    st.flex_basis = .px(0);
                    if (pk == .row) st.min_size.width = .zero else st.min_size.height = .zero;
                }
                if (cross_fill or n.kind == .separator) st.align_self = .stretch;
                // In a flex box the author's CSS made (`display` from a stylesheet or inline
                // style), or itself such a box (a block's child fills its width), in a parent
                // that sets no `align-items`: CSS's `normal`, it stretches (DVUI's meaning,
                // the start, stays for the typed views).
                if ((cssBox(n) or cssBox(t.node(p))) and t.node(p).style.align_items == null and win(t.node(p), .align_items) == null and t.node(p).kind != .button) st.align_self = .stretch;
                if (s.align_self) |x| st.align_self = alignItems(x);
            },
            .grid, .stack => {
                if (fill_h) st.justify_self = .stretch;
                if (fill_v) st.align_self = .stretch;
                if (pk == .stack) {
                    st.grid_row = .{ .start = .{ .line = 1 }, .end = .auto };
                    st.grid_column = .{ .start = .{ .line = 1 }, .end = .auto };
                    const an = s.anchor orelse [2]f32{ 0, 0 };
                    if (!fill_h) st.justify_self = anchorOf(an[0]);
                    if (!fill_v) st.align_self = anchorOf(an[1]);
                } else {
                    // An author's CSS grid without `align-items`: the items stretch (`normal`).
                    if (cssBox(t.node(p)) and t.node(p).style.align_items == null and win(t.node(p), .align_items) == null) st.align_self = .stretch;
                    if (s.align_self) |x| st.align_self = alignItems(x);
                }
            },
            .block, .none => {
                if (s.align_self) |x| st.align_self = alignItems(x);
            },
        }
        if (comp) {
            if (win(n, .flex_grow)) |v| if (v == .num) {
                st.flex_grow = @floatCast(v.num);
            };
            if (win(n, .flex_shrink)) |v| if (v == .num) {
                st.flex_shrink = @floatCast(v.num);
            };
            if (win(n, .flex_basis)) |v| if (lenOf(v)) |x| {
                st.flex_basis = x;
            };
            if (win(n, .align_self)) |v| if (v == .kw) {
                if (std.mem.eql(u8, v.kw, "auto")) {} else if (alignItemsKw(v.kw)) |x| {
                    if (s.align_self == null or alignItems(s.align_self.?).keyword == x.keyword or x.keyword == .baseline or x.keyword == .flex_start or x.keyword == .flex_end) st.align_self = x;
                }
            };
            if (win(n, .justify_self)) |v| if (v == .kw) if (alignItemsKw(v.kw)) |x| {
                st.justify_self = x;
            };
            l.gridItem(h, &st, a);
        }

        // What the children's styles read.
        var hs = std.hash.Wyhash.init(0);
        hs.update(std.mem.asBytes(&st.display));
        hs.update(std.mem.asBytes(&st.flex_direction));
        hs.update(std.mem.asBytes(&s.equal));
        hs.update(std.mem.asBytes(&n.kind));
        ln.ckey = hs.final() | 1;
        ln.style = st;
    }

    // ------------------------------------------------------------ grid

    fn gridContainer(l: *Layout, h: u32, st: *Style, a: Allocator) void {
        const n = l.tree.node(h);
        const s = &n.style;
        if (n.kind == .grid) {
            // Typed: `grid_cols(n)` equal columns, or `grid_cols([120, Fill, Fit, 50%])`.
            if (s.col_sizes) |cs| {
                var list: std.ArrayList(taffy.GridTemplateComponent) = .empty;
                var it = std.mem.tokenizeScalar(u8, cs, ' ');
                while (it.next()) |tok| {
                    const tr: T = if (std.mem.eql(u8, tok, "fill")) T.minmax(.zero, .fr(1)) else if (std.mem.eql(u8, tok, "fit")) T.auto else if (std.mem.endsWith(u8, tok, "%"))
                        T.percent((std.fmt.parseFloat(f32, tok[0 .. tok.len - 1]) catch 0) / 100)
                    else
                        T.px(std.fmt.parseFloat(f32, tok) catch 0);
                    list.append(a, .{ .single = tr }) catch oom();
                }
                st.grid_template_columns = list.items;
            } else {
                const cols: u16 = @max(1, s.cols);
                const tracks = a.alloc(T, 1) catch oom();
                tracks[0] = T.minmax(.zero, .fr(1));
                const comps = a.alloc(taffy.GridTemplateComponent, 1) catch oom();
                comps[0] = .{ .repeat = .{ .count = .{ .count = cols }, .tracks = tracks } };
                st.grid_template_columns = comps;
            }
            st.justify_items = switch (s.justify) {
                .center => .center,
                .end => .end,
                else => .stretch,
            };
            st.justify_content = .start;
        }
        if (n.kind == .stack) {
            // One cell over the whole box: every child in it, placed by its anchor.
            const one = a.alloc(taffy.GridTemplateComponent, 1) catch oom();
            one[0] = .{ .single = T.fr(1) };
            st.grid_template_columns = one;
            st.grid_template_rows = one;
        }
        if (n.css.computed == null) return;
        const ctx = valuesCtx(n);
        if (win(n, .grid_template_columns)) |v| {
            var names: []const []const []const u8 = &.{};
            if (parseTracks(a, v, ctx, &names)) |tr| {
                st.grid_template_columns = tr;
                st.grid_template_column_names = names;
            }
        }
        if (win(n, .grid_template_rows)) |v| {
            var names: []const []const []const u8 = &.{};
            if (parseTracks(a, v, ctx, &names)) |tr| {
                st.grid_template_rows = tr;
                st.grid_template_row_names = names;
            }
        }
        if (win(n, .grid_auto_flow)) |v| st.grid_auto_flow = autoFlowOf(v);
        if (win(n, .grid_auto_rows)) |v| if (parseAutoTracks(a, v, ctx)) |tr| {
            st.grid_auto_rows = tr;
        };
        if (win(n, .grid_auto_columns)) |v| if (parseAutoTracks(a, v, ctx)) |tr| {
            st.grid_auto_columns = tr;
        };
        if (win(n, .grid_template_areas)) |v| st.grid_template_areas = parseAreas(a, v);
    }

    fn gridItem(l: *Layout, h: u32, st: *Style, a: Allocator) void {
        const n = l.tree.node(h);
        if (win(n, .grid_column)) |v| if (parsePlacement(a, v)) |x| {
            st.grid_column = x;
        };
        if (win(n, .grid_row)) |v| if (parsePlacement(a, v)) |x| {
            st.grid_row = x;
        };
    }
};

// ------------------------------------------------------------ Taffy's tree interface

const View = struct {
    l: *Layout,
    root: u32,
    root_style: Style,
    laid: u32 = 0,

    pub fn allocator(v: *const View) Allocator {
        return v.l.gpa;
    }
    pub fn childCount(v: *const View, id: NodeId) usize {
        return v.l.kidsOf(@intCast(id)).len;
    }
    pub fn childId(v: *const View, id: NodeId, i: usize) NodeId {
        return v.l.kidsOf(@intCast(id))[i];
    }
    pub fn getStyle(v: *const View, id: NodeId) *const Style {
        const h: u32 = @intCast(id);
        if (h == v.root) {
            _ = v.l.styleOf(h);
            return &v.root_style;
        }
        return v.l.styleOf(h);
    }
    pub fn setUnroundedLayout(v: *View, id: NodeId, lay: *const taffy.Layout) void {
        v.l.get(@intCast(id)).un = lay.*;
        // The root's own layout is set on every call (a cache hit included).
        if (id != v.root) v.laid += 1;
    }
    pub fn getUnroundedLayout(v: *const View, id: NodeId) taffy.Layout {
        return v.l.get(@intCast(id)).un;
    }
    pub fn setFinalLayout(v: *View, id: NodeId, lay: *const taffy.Layout) void {
        v.l.get(@intCast(id)).fin = lay.*;
    }
    pub fn cacheGet(v: *View, id: NodeId, inputs: *const LayoutInput) taffy.tree.Error!?LayoutOutput {
        const h: u32 = @intCast(id);
        _ = v.l.styleOf(h); // a stale style clears the cache first
        return v.l.get(h).cache.get(v.l.gpa, inputs);
    }
    pub fn cacheStore(v: *View, id: NodeId, inputs: *const LayoutInput, out: *const LayoutOutput) taffy.tree.Error!void {
        return v.l.get(@intCast(id)).cache.store(v.l.gpa, inputs, out);
    }
    pub fn cacheClear(v: *View, id: NodeId) void {
        clearCache(v.l.get(@intCast(id)), v.l.gpa);
    }
    pub fn clearHoistedChildren(v: *View, id: NodeId) void {
        v.l.get(@intCast(id)).hoisted.clearRetainingCapacity();
    }
    pub fn addHoistedChildren(v: *View, id: NodeId, ids: []const NodeId) taffy.tree.Error!void {
        try v.l.get(@intCast(id)).hoisted.appendSlice(v.l.gpa, ids);
        for (ids) |c| v.l.get(@intCast(c)).cb = @intCast(id);
    }
    pub fn hoistedChildCount(v: *const View, id: NodeId) usize {
        return v.l.get(@intCast(id)).hoisted.items.len;
    }
    pub fn hoistedChildId(v: *const View, id: NodeId, i: usize) NodeId {
        return v.l.get(@intCast(id)).hoisted.items[i];
    }
    pub fn getDetailedGridInfo(v: *const View, id: NodeId) ?*const taffy.DetailedGridInfo {
        const ln = v.l.get(@intCast(id));
        if (ln.grid) |*g| return g;
        return null;
    }
    pub fn setDetailedGridInfo(v: *View, id: NodeId, info: taffy.DetailedGridInfo) void {
        const ln = v.l.get(@intCast(id));
        if (ln.grid) |*g| g.deinit(v.l.gpa);
        ln.grid = info;
    }
    pub fn resolveCalcValue(_: *const View, handle: taffy.style.CalcHandle, basis: f32) f32 {
        return calcResolve(null, handle, basis);
    }
    pub fn computeChildLayout(v: *View, id: NodeId, inputs: LayoutInput) taffy.tree.Error!LayoutOutput {
        return taffy.computeChildLayoutDefault(v, id, inputs, null);
    }
    pub fn computeBlockChildLayout(v: *View, id: NodeId, inputs: LayoutInput, ctx: ?*taffy.compute.block.BlockContext) taffy.tree.Error!LayoutOutput {
        return taffy.computeChildLayoutDefault(v, id, inputs, ctx);
    }
    pub fn computeLeafLayout(v: *View, id: NodeId, inputs: LayoutInput) taffy.tree.Error!LayoutOutput {
        const st = v.getStyle(id);
        return taffy.computeLeafLayout(inputs, st, calc_resolver, LeafMeasure{ .l = v.l, .h = @intCast(id), .st = st });
    }
};

/// A leaf's measured size in whole pixels, as close to DVUI's own as Taffy's pixel
/// rounding allows: the width up (DVUI's text widths are whole pixels already; a text
/// must never get less than it needs, or it would wrap or clip), the height to the
/// nearest pixel (DVUI's body text is 15.97 px tall: unrounded, a 27.97 px button came
/// out 27 or 28 px depending on where the rounding of its position fell).
fn wholeW(x: f32) f32 {
    return @ceil(x - 0.05);
}
fn wholeH(x: f32) f32 {
    return @round(x);
}

const LeafMeasure = struct {
    l: *Layout,
    h: u32,
    st: *const Style,

    pub fn measure(m: LeafMeasure, known: TSize(?f32), avail: TSize(AvailableSpace)) TSize(f32) {
        const ln = m.l.get(m.h);
        m.l.stats.measures += 1;
        if (known.width != null and known.height != null) return .{ .width = known.width.?, .height = known.height.? };
        switch (ln.meas) {
            .none => return .{ .width = known.width orelse 0, .height = known.height orelse 0 },
            .text => {
                // A known width is that of the border box, and the available width is then its content.
                const limit: ?f32 = switch (avail.width) {
                    .definite => |x| x,
                    else => null,
                };
                const minc = known.width == null and avail.width == .min_content;
                const r = m.l.env.text(m.l.env.ctx, m.h, limit, minc);
                return .{ .width = known.width orelse wholeW(r[0]), .height = known.height orelse wholeH(r[1]) };
            },
            .recorded => {
                const r0 = ln.recorded orelse [2]f32{ 0, 0 };
                const r = [2]f32{ wholeW(r0[0]), wholeH(r0[1]) };
                const px = struct {
                    fn f(x: Length) f32 {
                        return if (x.tag == .length) x.value else 0;
                    }
                }.f;
                const fw = px(m.st.padding.left) + px(m.st.padding.right) + px(m.st.border.left) + px(m.st.border.right);
                const fh = px(m.st.padding.top) + px(m.st.padding.bottom) + px(m.st.border.top) + px(m.st.border.bottom);
                // An icon or image keeps its aspect ratio when one side is set.
                const k = m.l.tree.node(m.h).kind;
                if ((k == .icon or k == .image) and r[0] > 0 and r[1] > 0) {
                    if (known.height) |kh| if (known.width == null) return .{ .width = kh * r[0] / r[1], .height = kh };
                    if (known.width) |kw| if (known.height == null) return .{ .width = kw, .height = kw * r[1] / r[0] };
                }
                return .{ .width = known.width orelse @max(0, r[0] - fw), .height = known.height orelse @max(0, r[1] - fh) };
            },
        }
    }
};

/// Clear a node's Taffy cache (and the root measurement memo).
fn clearCache(ln: *LNode, gpa: std.mem.Allocator) void {
    _ = ln.cache.clear(gpa);
    ln.memo = null;
    ln.laid = null;
}

fn now() u64 {
    return os.monoNs();
}

// ------------------------------------------------------------ values

/// `display` comes from the author's CSS (a stylesheet other than the UA sheet, or inline).
fn cssBox(n: *const Node) bool {
    const c = n.css.computed orelse return false;
    const w = c.get(.display) orelse return false;
    if (w.pv == null) return false;
    if (w.sheet) |sh| return !std.mem.eql(u8, sh.name, "ua");
    return w.decl != null;
}

fn win(n: *const Node, p: Prop) ?PV {
    const c = n.css.computed orelse return null;
    const w = c.get(p) orelse return null;
    return w.pv;
}

fn valuesCtx(n: *const Node) css.values.Ctx {
    const c = n.css.computed.?;
    return .{ .em = c.font_px, .rem = c.rem_px };
}

fn typedLen(sz: props.Size) Length {
    return switch (sz) {
        .fit, .fill => .auto,
        .px => |v| .px(v),
        .pct => |v| .percent(v / 100),
    };
}

/// A length value: px, a percentage, `calc(px + %)`, or a sizing keyword.
fn lenOf(v: PV) ?Length {
    switch (v) {
        .lp => |x| {
            if (x.isPct()) return .percent(@floatCast(x.pct / 100));
            if (x.has_pct and x.pct != 0) return calcLen(@floatCast(x.px), @floatCast(x.pct));
            return .px(@floatCast(x.px));
        },
        .kw => |k| {
            const eq = std.mem.eql;
            if (eq(u8, k, "auto") or eq(u8, k, "none") or eq(u8, k, "normal")) return .auto;
            if (eq(u8, k, "min-content")) return .min_content;
            if (eq(u8, k, "max-content")) return .max_content;
            if (eq(u8, k, "fit-content")) return .fit_content;
            if (eq(u8, k, "stretch") or eq(u8, k, "-webkit-fill-available")) return .stretch;
            if (eq(u8, k, "content")) return .content;
            return null;
        },
        else => return null,
    }
}

/// The px of a length (null for a percentage), as `style.zig` maps it.
fn lpxOpt(v: PV) ?f32 {
    if (v != .lp) return null;
    if (v.lp.isPct()) return null;
    return @floatCast(v.lp.px);
}

fn lpx(v: PV) f32 {
    return lpxOpt(v) orelse 0;
}

/// `props.Size` of a CSS size as `style.zig` maps it (to tell whether CSS won the group).
fn mapSize(v: PV) props.Size {
    switch (v) {
        .kw => |k| return if (std.mem.eql(u8, k, "stretch") or std.mem.eql(u8, k, "-webkit-fill-available")) .fill else .fit,
        .lp => |x| {
            if (x.isPct()) return .{ .pct = @floatCast(std.math.clamp(x.pct, 0, 100)) };
            return .{ .px = @floatCast(@max(0, x.px)) };
        },
        else => return .fit,
    }
}

fn displayOf(k: []const u8, dflt: taffy.Display) taffy.Display {
    const eq = std.mem.eql;
    if (eq(u8, k, "flex") or eq(u8, k, "inline-flex")) return .flex;
    if (eq(u8, k, "grid") or eq(u8, k, "inline-grid")) return .grid;
    if (eq(u8, k, "block") or eq(u8, k, "list-item") or eq(u8, k, "inline") or eq(u8, k, "inline-block") or eq(u8, k, "contents") or eq(u8, k, "table") or eq(u8, k, "table-row") or eq(u8, k, "table-cell")) return .block;
    if (eq(u8, k, "flow-root")) return .flow_root;
    return dflt;
}

fn overflowOf(k: []const u8) taffy.style.Overflow {
    const eq = std.mem.eql;
    if (eq(u8, k, "hidden")) return .hidden;
    if (eq(u8, k, "clip")) return .clip;
    if (eq(u8, k, "auto") or eq(u8, k, "scroll")) return .scroll;
    return .visible;
}

fn alignItems(x: props.Align) taffy.AlignItems {
    return switch (x) {
        .start => .start,
        .center => .center,
        .end => .end,
        .stretch => .stretch,
    };
}

fn anchorOf(f: f32) ?taffy.AlignItems {
    return if (f < 0.25) .start else if (f < 0.75) .center else .end;
}

fn justifyOf(j: props.Justify) taffy.AlignContent {
    return switch (j) {
        .start => .start,
        .center => .center,
        .end => .end,
        .between => .space_between,
        .evenly => .space_evenly,
    };
}

fn alignItemsKw(k: []const u8) ?taffy.AlignItems {
    const eq = std.mem.eql;
    if (eq(u8, k, "normal")) return .normal;
    if (eq(u8, k, "start") or eq(u8, k, "left")) return .start;
    if (eq(u8, k, "end") or eq(u8, k, "right")) return .end;
    if (eq(u8, k, "flex-start")) return .flex_start;
    if (eq(u8, k, "flex-end")) return .flex_end;
    if (eq(u8, k, "self-start")) return .{ .keyword = .self_start };
    if (eq(u8, k, "self-end")) return .{ .keyword = .self_end };
    if (eq(u8, k, "center")) return .center;
    if (eq(u8, k, "baseline") or eq(u8, k, "first") or eq(u8, k, "last")) return .baseline;
    if (eq(u8, k, "stretch")) return .stretch;
    return null;
}

fn alignContentKw(k: []const u8) ?taffy.AlignContent {
    const eq = std.mem.eql;
    if (eq(u8, k, "normal")) return .normal;
    if (eq(u8, k, "start") or eq(u8, k, "left")) return .start;
    if (eq(u8, k, "end") or eq(u8, k, "right")) return .end;
    if (eq(u8, k, "flex-start")) return .flex_start;
    if (eq(u8, k, "flex-end")) return .flex_end;
    if (eq(u8, k, "center")) return .center;
    if (eq(u8, k, "stretch")) return .stretch;
    if (eq(u8, k, "space-between")) return .space_between;
    if (eq(u8, k, "space-evenly")) return .space_evenly;
    if (eq(u8, k, "space-around")) return .{ .keyword = .space_around };
    return null;
}

/// `aspect-ratio`: `16 / 9`, `1.5`, `auto` (null).
fn aspectOf(v: PV) ?f32 {
    switch (v) {
        .num => |x| return if (x > 0) @floatCast(x) else null,
        .raw => |toks| {
            var nums: [2]f64 = .{ 0, 1 };
            var k: usize = 0;
            for (toks) |t| {
                if (t.kind == .number and k < 2) {
                    nums[k] = t.num;
                    k += 1;
                }
            }
            if (k == 0 or nums[0] <= 0 or nums[1] <= 0) return null;
            return @floatCast(nums[0] / nums[1]);
        },
        else => return null,
    }
}

fn autoFlowOf(v: PV) taffy.GridAutoFlow {
    var col = false;
    var dense = false;
    const scan = struct {
        fn f(word: []const u8, c: *bool, d: *bool) void {
            if (std.ascii.eqlIgnoreCase(word, "column")) c.* = true;
            if (std.ascii.eqlIgnoreCase(word, "dense")) d.* = true;
        }
    }.f;
    switch (v) {
        .kw => |k| scan(k, &col, &dense),
        .raw => |toks| for (toks) |t| if (t.kind == .ident) scan(t.text, &col, &dense),
        else => {},
    }
    return if (col) (if (dense) .column_dense else .column) else (if (dense) .row_dense else .row);
}

// ------------------------------------------------------------ grid values

const T = taffy.TrackSizingFunction;

fn tokensOf(v: PV) []const Token {
    return switch (v) {
        .raw => |t| t,
        else => &.{},
    };
}

/// One track size value (`100px`, `1fr`, `auto`, `min-content`, `minmax(a, b)`,
/// `fit-content(x)`), or null.
fn trackOf(c: css.values.Comp, ctx: css.values.Ctx) ?T {
    if (c.head.kind == .dimension and std.ascii.eqlIgnoreCase(c.head.text, "fr")) return T.fr(@floatCast(c.head.num));
    if (c.head.kind == .ident) {
        if (c.head.isIdent("auto")) return T.auto;
        if (c.head.isIdent("min-content")) return T.min_content;
        if (c.head.isIdent("max-content")) return T.max_content;
        return null;
    }
    if (c.is_fn and c.head.kind == .function) {
        if (std.ascii.eqlIgnoreCase(c.head.text, "minmax")) {
            var it = css.values.Iter{ .toks = c.args };
            const a = it.next() orelse return null;
            const comma = it.next() orelse return null;
            if (comma.head.kind != .comma) return null;
            const b = it.next() orelse return null;
            const lo = trackLen(a, ctx) orelse return null;
            const hi = trackLen(b, ctx) orelse return null;
            return T.minmax(lo, hi);
        }
        if (std.ascii.eqlIgnoreCase(c.head.text, "fit-content")) {
            var it = css.values.Iter{ .toks = c.args };
            const a = it.next() orelse return null;
            const l = css.values.lengthPct(a, ctx) orelse return null;
            return if (l.isPct()) T.fitContentPercent(@floatCast(l.pct / 100)) else T.fitContentPx(@floatCast(l.px));
        }
    }
    const l = trackLen(c, ctx) orelse return null;
    return T.from(l);
}

fn trackLen(c: css.values.Comp, ctx: css.values.Ctx) ?Length {
    if (c.head.kind == .dimension and std.ascii.eqlIgnoreCase(c.head.text, "fr")) return .fr(@floatCast(c.head.num));
    if (c.head.isIdent("auto")) return .auto;
    if (c.head.isIdent("min-content")) return .min_content;
    if (c.head.isIdent("max-content")) return .max_content;
    const l = css.values.lengthPct(c, ctx) orelse return null;
    if (l.isPct()) return .percent(@floatCast(l.pct / 100));
    if (l.has_pct and l.pct != 0) return calcLen(@floatCast(l.px), @floatCast(l.pct));
    return .px(@floatCast(l.px));
}

/// `[a b]` at `toks[i]` (an `[`): the names and the index after `]`.
fn lineNames(a: Allocator, toks: []const Token, i: usize) struct { names: []const []const u8, next: usize } {
    var names: std.ArrayList([]const u8) = .empty;
    var k = i + 1;
    while (k < toks.len and toks[k].kind != .rbracket) : (k += 1) {
        if (toks[k].kind == .ident) names.append(a, a.dupe(u8, toks[k].text) catch oom()) catch oom();
    }
    return .{ .names = names.items, .next = @min(toks.len, k + 1) };
}

/// A `grid-template-columns`/`-rows` track list: tracks, `repeat()` (a count,
/// `auto-fill`, `auto-fit`) and line names. Null for `none` or something unsupported
/// (`subgrid`, `masonry`).
fn parseTracks(a: Allocator, v: PV, ctx: css.values.Ctx, names_out: *[]const []const []const u8) ?[]const taffy.GridTemplateComponent {
    if (v == .kw) return null;
    const toks = tokensOf(v);
    var out: std.ArrayList(taffy.GridTemplateComponent) = .empty;
    var names: std.ArrayList([]const []const u8) = .empty;
    var pending: []const []const u8 = &.{};
    var any_names = false;
    var i: usize = 0;
    while (i < toks.len) {
        const t = toks[i];
        if (t.kind == .whitespace) {
            i += 1;
            continue;
        }
        if (t.kind == .lbracket) {
            const r = lineNames(a, toks, i);
            pending = r.names;
            any_names = true;
            i = r.next;
            continue;
        }
        var it = css.values.Iter{ .toks = toks[i..] };
        const c = it.next() orelse break;
        i += it.i;
        names.append(a, pending) catch oom();
        pending = &.{};
        if (c.is_fn and c.head.kind == .function and std.ascii.eqlIgnoreCase(c.head.text, "repeat")) {
            const r = parseRepeat(a, c.args, ctx) orelse return null;
            out.append(a, .{ .repeat = r }) catch oom();
            continue;
        }
        const tr = trackOf(c, ctx) orelse return null;
        out.append(a, .{ .single = tr }) catch oom();
    }
    if (out.items.len == 0) return null;
    names.append(a, pending) catch oom();
    names_out.* = if (any_names) names.items else &.{};
    return out.items;
}

fn parseRepeat(a: Allocator, args: []const Token, ctx: css.values.Ctx) ?taffy.style.GridTemplateRepetition {
    var it = css.values.Iter{ .toks = args };
    const first = it.next() orelse return null;
    const count: taffy.style.RepetitionCount = if (first.head.isIdent("auto-fill"))
        .auto_fill
    else if (first.head.isIdent("auto-fit"))
        .auto_fit
    else if (first.head.kind == .number and first.head.num >= 1)
        .{ .count = @intFromFloat(@min(first.head.num, 10000)) }
    else
        return null;
    const comma = it.next() orelse return null;
    if (comma.head.kind != .comma) return null;
    const rest = args[it.i..];
    var tracks: std.ArrayList(T) = .empty;
    var names: std.ArrayList([]const []const u8) = .empty;
    var pending: []const []const u8 = &.{};
    var any_names = false;
    var i: usize = 0;
    while (i < rest.len) {
        const t = rest[i];
        if (t.kind == .whitespace) {
            i += 1;
            continue;
        }
        if (t.kind == .lbracket) {
            const r = lineNames(a, rest, i);
            pending = r.names;
            any_names = true;
            i = r.next;
            continue;
        }
        var jt = css.values.Iter{ .toks = rest[i..] };
        const c = jt.next() orelse break;
        i += jt.i;
        names.append(a, pending) catch oom();
        pending = &.{};
        tracks.append(a, trackOf(c, ctx) orelse return null) catch oom();
    }
    if (tracks.items.len == 0) return null;
    names.append(a, pending) catch oom();
    return .{ .count = count, .tracks = tracks.items, .line_names = if (any_names) names.items else &.{} };
}

fn parseAutoTracks(a: Allocator, v: PV, ctx: css.values.Ctx) ?[]const T {
    var list: std.ArrayList(T) = .empty;
    switch (v) {
        .kw => |k| {
            const tr: T = if (std.mem.eql(u8, k, "auto")) T.auto else if (std.mem.eql(u8, k, "min-content")) T.min_content else if (std.mem.eql(u8, k, "max-content")) T.max_content else return null;
            list.append(a, tr) catch oom();
        },
        .raw => |toks| {
            var it = css.values.Iter{ .toks = toks };
            while (it.next()) |c| list.append(a, trackOf(c, ctx) orelse return null) catch oom();
        },
        .lp => |l| list.append(a, T.from(if (l.isPct()) Length.percent(@floatCast(l.pct / 100)) else Length.px(@floatCast(l.px)))) catch oom(),
        else => return null,
    }
    if (list.items.len == 0) return null;
    return list.items;
}

/// `grid-template-areas: "a a b" "c c b"`: one rectangle per name.
fn parseAreas(a: Allocator, v: PV) ?taffy.style.GridTemplateAreas {
    const toks = tokensOf(v);
    var rows: std.ArrayList([]const []const u8) = .empty;
    for (toks) |t| {
        if (t.kind != .string) continue;
        var cells: std.ArrayList([]const u8) = .empty;
        var it = std.mem.tokenizeAny(u8, t.text, " \t\n");
        while (it.next()) |c| cells.append(a, a.dupe(u8, c) catch oom()) catch oom();
        rows.append(a, cells.items) catch oom();
    }
    if (rows.items.len == 0) return null;
    const ncols = rows.items[0].len;
    for (rows.items) |r| if (r.len != ncols) return null;
    var areas: std.ArrayList(taffy.style.GridTemplateArea) = .empty;
    for (rows.items, 0..) |r, ri| for (r, 0..) |name, ci| {
        if (name.len == 0 or name[0] == '.') continue;
        var found = false;
        for (areas.items) |*ar| if (std.mem.eql(u8, ar.name, name)) {
            ar.row_start = @min(ar.row_start, @as(u16, @intCast(ri + 1)));
            ar.row_end = @max(ar.row_end, @as(u16, @intCast(ri + 2)));
            ar.column_start = @min(ar.column_start, @as(u16, @intCast(ci + 1)));
            ar.column_end = @max(ar.column_end, @as(u16, @intCast(ci + 2)));
            found = true;
        };
        if (!found) areas.append(a, .{ .name = name, .row_start = @intCast(ri + 1), .row_end = @intCast(ri + 2), .column_start = @intCast(ci + 1), .column_end = @intCast(ci + 2) }) catch oom();
    };
    return .{ .areas = areas.items, .row_count = @intCast(rows.items.len), .column_count = @intCast(ncols) };
}

/// One side of a placement: `auto`, `3`, `-1`, `span 2`, `name`, `name 2`, `span name`.
fn placementOf(a: Allocator, toks: []const Token) taffy.GridPlacement {
    var span = false;
    var num: ?i32 = null;
    var name: ?[]const u8 = null;
    for (toks) |t| switch (t.kind) {
        .ident => if (t.isIdent("span")) {
            span = true;
        } else if (t.isIdent("auto")) {} else {
            name = a.dupe(u8, t.text) catch oom();
        },
        .number => num = @intFromFloat(std.math.clamp(t.num, -10000, 10000)),
        else => {},
    };
    if (span) {
        if (name) |nm| return .{ .named_span = .{ .name = nm, .count = @intCast(@max(1, num orelse 1)) } };
        return .{ .span = @intCast(@max(1, num orelse 1)) };
    }
    if (name) |nm| return .{ .named_line = .{ .name = nm, .index = @intCast(num orelse 0) } };
    if (num) |x| if (x != 0) return .{ .line = @intCast(x) };
    return .auto;
}

/// `grid-column`/`grid-row`: `start / end` (one side: the end is `auto`, or the same
/// name for a name).
fn parsePlacement(a: Allocator, v: PV) ?taffy.Line(taffy.GridPlacement) {
    switch (v) {
        .kw => |k| {
            if (std.mem.eql(u8, k, "auto")) return null;
            const nm = a.dupe(u8, k) catch oom();
            return .{ .start = .{ .named_line = .{ .name = nm } }, .end = .{ .named_line = .{ .name = nm } } };
        },
        .num => |x| return .{ .start = .{ .line = @intFromFloat(std.math.clamp(x, -10000, 10000)) }, .end = .auto },
        .raw => |toks| {
            var slash: ?usize = null;
            for (toks, 0..) |t, i| if (t.isDelim('/')) {
                slash = i;
                break;
            };
            if (slash) |s| return .{ .start = placementOf(a, toks[0..s]), .end = placementOf(a, toks[s + 1 ..]) };
            const st = placementOf(a, toks);
            return .{ .start = st, .end = if (st == .named_line) st else .auto };
        },
        else => return null,
    }
}

// ------------------------------------------------------------ tests

const tt = std.testing;
const compile = @import("boink_engine").compile;

const TestEnv = struct {
    fn text(_: *anyopaque, h: u32, width: ?f32, min_content: bool) [2]f32 {
        _ = h;
        // "HHHH HHHH": 8 glyphs of 10 px and a space, 20 px lines.
        if (min_content) return .{ 40, 40 };
        if (width) |w| if (w < 90) return .{ 40, 40 };
        return .{ 90, 20 };
    }
    fn isText(c: *anyopaque, h: u32) bool {
        const t: *Tree = @ptrCast(@alignCast(c));
        const k = t.node(h).kind;
        return k == .text or k == .label;
    }
    fn frame(_: *anyopaque, k: Kind) Frame {
        return if (k == .button) .{ .pad = .{ 6, 6, 6, 6 } } else .{};
    }
    fn fontKey(_: *anyopaque, _: u32) u64 {
        return 1;
    }
    fn env(t: *Tree) Env {
        return .{ .ctx = t, .text = text, .is_text = isText, .frame = frame, .font_key = fontKey };
    }
};

fn desc(parent: u32, name: []const u8, attrs: []const compile.AttrDesc) compile.ProtoDesc {
    return .{ .kind = .element, .parent = parent, .name = name, .arg = "", .attrs = attrs };
}

fn attr(name: []const u8, value: []const u8) compile.AttrDesc {
    return .{ .code = compile.STATIC, .name = name, .value = value };
}

/// What the walk does after a frame: the dirty flags cleared.
fn walked(t: *Tree) void {
    for (t.nodes.items) |*n| n.dirty = .{};
    t.dirty = false;
}

fn tmplOf(t: *Tree, ti: u32, ds: []const compile.ProtoDesc) void {
    const d = tt.allocator.dupe(compile.ProtoDesc, ds) catch unreachable;
    const a = tt.allocator.alloc(compile.AttrDesc, 0) catch unreachable;
    t.template(ti, d, a);
}

test "layout: a row with a Fill child, gap, padding, align" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    const row_attrs = [_]compile.AttrDesc{ attr("gap", "8"), attr("pad", "4"), attr("align", "center"), attr("width", "fill") };
    const fill = [_]compile.AttrDesc{attr("width", "fill")};
    const fixed = [_]compile.AttrDesc{ attr("width", "50"), attr("height", "30") };
    tmplOf(&t, 0, &.{
        desc(NONE, "window", &.{}),
        desc(0, "row", &row_attrs),
        desc(1, "label", &fill),
        desc(1, "column", &fixed),
    });
    t.clone(0, 1, NONE); // window 1, row 2, label 3, column 4
    var l = Layout.init(tt.allocator, &t, TestEnv.env(&t));
    defer l.deinit();
    l.beginFrame();
    l.layoutRoot(1, 400, 300);
    const row = l.placed(2, 1).?;
    try tt.expectEqual(@as(f32, 0), row.x);
    // The row is as tall as its tallest child plus its padding (items at the start).
    try tt.expectEqual(@as(f32, 38), row.h);
    try tt.expectEqual(@as(f32, 400), row.w); // `Fill` across the window's column
    const lab = l.placed(3, 2).?;
    const col = l.placed(4, 2).?;
    try tt.expectEqual(@as(f32, 50), col.w);
    try tt.expectEqual(@as(f32, 400 - 8 - 8 - 50), lab.w);
    try tt.expectEqual(@as(f32, 0), lab.x);
    try tt.expectEqual(lab.w + 8, col.x);
    // `align(Center)`: the label (20 px) in the 30 px line.
    try tt.expectEqual(@as(f32, 5), lab.y);
    // A clean root is one cache hit.
    walked(&t);
    const runs = l.stats.runs;
    l.beginFrame();
    l.layoutRoot(1, 400, 300);
    try tt.expectEqual(runs, l.stats.runs);
    // A resize lays out again.
    l.layoutRoot(1, 500, 300);
    try tt.expectEqual(runs + 1, l.stats.runs);
    try tt.expectEqual(@as(f32, 500 - 8 - 8 - 50), l.placed(3, 2).?.w);
}

test "layout: grid columns, stack anchors, wrapping text measure" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    const grid_attrs = [_]compile.AttrDesc{ attr("cols", "3"), attr("gap", "10"), attr("width", "320") };
    const stack_attrs = [_]compile.AttrDesc{ attr("width", "100"), attr("height", "100") };
    const anchored = [_]compile.AttrDesc{ attr("anchor", "1 1"), attr("width", "10"), attr("height", "10") };
    const wrap = [_]compile.AttrDesc{ attr("wrap", "words"), attr("width", "60") };
    tmplOf(&t, 0, &.{
        desc(NONE, "window", &.{}),
        desc(0, "grid", &grid_attrs),
        desc(1, "label", &.{}),
        desc(1, "label", &.{}),
        desc(1, "label", &.{}),
        desc(1, "label", &.{}),
        desc(0, "stack", &stack_attrs),
        desc(6, "column", &anchored),
        desc(0, "label", &wrap),
    });
    t.clone(0, 1, NONE); // window 1, grid 2, labels 3-6, stack 7, column 8, label 9
    var l = Layout.init(tt.allocator, &t, TestEnv.env(&t));
    defer l.deinit();
    l.beginFrame();
    l.layoutRoot(1, 400, 600);
    // Three columns of (320 - 20) / 3 = 100.
    try tt.expectEqual(@as(f32, 100), l.placed(3, 2).?.w);
    try tt.expectEqual(@as(f32, 110), l.placed(4, 2).?.x);
    try tt.expectEqual(@as(f32, 0), l.placed(6, 2).?.x);
    try tt.expectEqual(@as(f32, 30), l.placed(6, 2).?.y);
    // The anchored child at the bottom right of the stack.
    const c = l.placed(8, 7).?;
    try tt.expectEqual(@as(f32, 90), c.x);
    try tt.expectEqual(@as(f32, 90), c.y);
    // 60 px wide: two lines.
    try tt.expectEqual(@as(f32, 40), l.placed(9, 1).?.h);
}

test "layout: a wrapped label with padding has the height of its text in the content width" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    const style_mod = @import("style.zig");
    var s = style_mod.Styler.init(tt.allocator, &t);
    defer s.deinit();
    s.attach();
    // The text of 90 px fits the box of 100 px, and not its content of 76 px.
    const sheet =
        \\.c { display: flex; flex-direction: column; width: 100px }
        \\.p { padding: 4px 12px; white-space: normal }
    ;
    tmplOf(&t, 0, &.{
        desc(NONE, "window", &.{attr("stylesheet", sheet)}),
        desc(0, "column", &.{attr("class", "c")}),
        desc(1, "label", &.{attr("class", "p")}),
    });
    t.clone(0, 1, NONE); // window 1, column 2, label 3
    s.update(.{});
    var l = Layout.init(tt.allocator, &t, TestEnv.env(&t));
    defer l.deinit();
    l.beginFrame();
    l.layoutRoot(1, 400, 300);
    const label = l.placed(3, 2).?;
    try tt.expectEqual(@as(f32, 100), label.w);
    try tt.expectEqual(@as(f32, 2 * 20 + 2 * 4), label.h);
}

test "layout: CSS flex grow, basis, absolute position, grid template areas" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    const style_mod = @import("style.zig");
    var s = style_mod.Styler.init(tt.allocator, &t);
    defer s.deinit();
    s.attach();
    const sheet =
        \\.r { display: flex; width: 300px; height: 50px; position: relative }
        \\.a { flex: 2 1 0; height: 10px }
        \\.b { flex: 1 1 0; height: 10px }
        \\.abs { position: absolute; right: 10px; bottom: 5px; width: 20px; height: 20px }
        \\.g { display: grid; grid-template-columns: 50px 1fr; grid-template-rows: 20px 30px; grid-template-areas: "h h" "s m"; width: 200px }
        \\.m { grid-area: m }
        \\.h { grid-column: 1 / -1 }
    ;
    const win_attrs = [_]compile.AttrDesc{attr("stylesheet", sheet)};
    tmplOf(&t, 0, &.{
        desc(NONE, "window", &win_attrs),
        desc(0, "row", &.{attr("class", "r")}),
        desc(1, "column", &.{attr("class", "a")}),
        desc(1, "column", &.{attr("class", "b")}),
        desc(1, "column", &.{attr("class", "abs")}),
        desc(0, "column", &.{attr("class", "g")}),
        desc(5, "column", &.{attr("class", "h")}),
        desc(5, "column", &.{attr("class", "m")}),
    });
    t.clone(0, 1, NONE); // window 1, row 2, a 3, b 4, abs 5, grid 6, h 7, m 8
    s.update(.{});
    var l = Layout.init(tt.allocator, &t, TestEnv.env(&t));
    defer l.deinit();
    l.beginFrame();
    l.layoutRoot(1, 400, 600);
    try tt.expectEqual(@as(f32, 200), l.placed(3, 2).?.w);
    try tt.expectEqual(@as(f32, 100), l.placed(4, 2).?.w);
    try tt.expectEqual(@as(f32, 200), l.placed(4, 2).?.x);
    const ab = l.placed(5, 2).?;
    try tt.expectEqual(@as(f32, 270), ab.x);
    try tt.expectEqual(@as(f32, 25), ab.y);
    try tt.expectEqual(@as(f32, 200), l.placed(7, 6).?.w);
    const m = l.placed(8, 6).?;
    try tt.expectEqual(@as(f32, 50), m.x);
    try tt.expectEqual(@as(f32, 20), m.y);
    try tt.expectEqual(@as(f32, 150), m.w);
}
