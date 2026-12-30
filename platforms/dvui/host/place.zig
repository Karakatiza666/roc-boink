//! CSS M3: the DVUI side of `layout.zig` (docs/gpu/styling-css.md 7.3). Every window is
//! laid out by the Zig port of Taffy (the default since "CSS layout default"; a window with
//! `layout: dvui`, `Dvui.layout(Dvui)` (deprecated), or every window with
//! `BOINK_LAYOUT=dvui`, keeps DVUI's own layout), and the walk places each widget with `Options.rect`
//! (relative to its parent's content rect) instead of DVUI's own layout.
//!
//! - **Placed nodes.** A container walking its layout children passes its handle in
//!   `Ctx.lay_parent`; `options` gives such a child its rect, the padding and border
//!   Taffy resolved, no margin, no expand, no gravity, no min/max size.
//! - **Roots.** A container that DVUI places in a CSS window (the window itself, the
//!   content of a composite widget or an overlay, a culled list's row) measures its
//!   subtree with Taffy (fit-content in the space its DVUI parent has: DVUI gets it as
//!   the min size), then lays it out in the rect DVUI gave it.
//! - **Measured leaves.** After a placed leaf that is not text was drawn, its DVUI min
//!   size is recorded (`dvui.minSizeGet`); a change relayouts in the next frame.
//! - **Scrolls.** A placed scroll's content box is as large as its laid-out children;
//!   while DVUI shows the vertical bar, Taffy reserves its width (`scrollbar_width`).
//! - Without a CSS window (BOINK_LAYOUT=dvui) nothing here runs: DVUI lays out.
const std = @import("std");
const dvui = @import("dvui");
const tree_mod = @import("tree.zig");
const props = @import("props.zig");
const layout = @import("layout.zig");
const walk_mod = @import("walk.zig");

const Walker = walk_mod.Walker;
const Ctx = walk_mod.Ctx;
const NONE = tree_mod.NONE;
const Kind = tree_mod.Kind;

comptime {
    std.debug.assert(layout.LIST_MIN == @import("cull.zig").MIN_ITEMS);
}

pub const Mode = enum { dvui, css };

pub const State = struct {
    lay: ?*layout.Layout = null,
    /// The layout of windows without a `layout` prop: CSS (Taffy), or DVUI's with
    /// `BOINK_LAYOUT=dvui` (deprecated; `BOINK_LAYOUT=css` is the default spelled out).
    default: Mode = .css,
    /// The window being walked is laid out by Taffy.
    css: bool = false,
    /// What the caches were computed for: DVUI's scale and theme (a change clears them).
    scale: f32 = 0,
    themes: u64 = std.math.maxInt(u64),

    pub fn init() State {
        var s: State = .{};
        if (std.c.getenv("BOINK_LAYOUT")) |v| {
            if (std.mem.eql(u8, std.mem.span(v), "dvui")) s.default = .dvui;
        }
        @import("style.zig").layout_css = s.default == .css;
        return s;
    }

    pub fn deinit(s: *State, gpa: std.mem.Allocator) void {
        if (s.lay) |l| {
            l.deinit();
            gpa.destroy(l);
        }
        s.lay = null;
    }
};

fn oom() noreturn {
    @panic("place: out of memory");
}

/// `BOINK_LAYOUT_DEBUG=1`: each root layout and leaf measurement on stderr.
fn debug() bool {
    const S = struct {
        var v: ?bool = null;
    };
    if (S.v == null) S.v = std.c.getenv("BOINK_LAYOUT_DEBUG") != null;
    return S.v.?;
}

fn lay(w: *Walker) *layout.Layout {
    if (w.place.lay) |l| return l;
    const l = w.gpa.create(layout.Layout) catch oom();
    l.* = layout.Layout.init(w.gpa, w.tree, .{ .ctx = w, .text = textSize, .is_text = isText, .frame = frame, .font_key = fontKey });
    w.place.lay = l;
    return l;
}

/// The layout of window node `h`.
pub fn windowMode(w: *Walker, h: u32) Mode {
    return switch (w.node(h).style.layout) {
        .auto => w.place.default,
        .css => .css,
        .dvui => .dvui,
    };
}

/// Before the walk (the dirty flags still set): what changed since the last layout.
var dbg_extra: u8 = 0;

pub fn beginWalk(w: *Walker) void {
    w.place.css = false;
    if (debug()) dbg_extra = dvui.currentWindow().extra_frames_needed;
    const l = w.place.lay orelse {
        if (w.place.default == .dvui) return;
        _ = lay(w);
        return beginWalk(w);
    };
    const sc = dvui.windowNaturalScale();
    if (sc != w.place.scale or w.stats.themes != w.place.themes) {
        w.place.scale = sc;
        w.place.themes = w.stats.themes;
        l.invalidateAll();
    }
    l.beginFrame();
}

/// The layout stats (null: no CSS window yet).
pub fn stats(w: *Walker) ?layout.Stats {
    const l = w.place.lay orelse return null;
    return l.stats;
}

// ------------------------------------------------------------ the environment

fn walker(ctx: *anyopaque) *Walker {
    return @ptrCast(@alignCast(ctx));
}

/// The font `h` is drawn in: `fontOf` folded from its window down (the walk's `Ctx.font`).
fn fontChain(w: *Walker, h: u32) dvui.Font {
    var chain: [256]u32 = undefined;
    var k: usize = 0;
    var at = h;
    while (at != NONE and at != 0 and k < chain.len) : (at = w.node(at).parent) {
        chain[k] = at;
        k += 1;
        if (w.node(at).kind == .window) break;
    }
    var c: Ctx = .{};
    var i = k;
    while (i > 0) {
        i -= 1;
        c.font = Walker.fontOf(&w.node(chain[i]).style, c);
    }
    return c.font orelse dvui.Font.theme(.body);
}

fn fontKey(ctx: *anyopaque, h: u32) u64 {
    const f = fontChain(walker(ctx), h);
    return f.hash();
}

fn isText(ctx: *anyopaque, h: u32) bool {
    const w = walker(ctx);
    const n = w.node(h);
    return switch (n.kind) {
        .text => true,
        // A label of runs (`span`, `text_link`) is a text layout widget: measured by DVUI.
        .label => blk: {
            var c = n.first;
            while (c != NONE) : (c = w.node(c).next) {
                const k = w.node(c).kind;
                if (k == .span or k == .text_link) break :blk false;
            }
            break :blk true;
        },
        else => false,
    };
}

fn textOf(w: *Walker, h: u32) []const u8 {
    const n = w.node(h);
    if (n.kind == .text) return if (n.pkind == .hole_text) n.text.items else w.tree.protoOf(h).name;
    return w.joined(h);
}

/// The size of a text or a plain label: one line (as `labelNoFmt` measures it), or
/// greedy word wrapping at `width` (`wrap(Words)`, as DVUI's text layout breaks lines).
fn textSize(ctx: *anyopaque, h: u32, width: ?f32, min_content: bool) [2]f32 {
    const w = walker(ctx);
    const n = w.node(h);
    const font = fontChain(w, h);
    const str = textOf(w, h);
    const one = font.textSize(str);
    if (n.style.wrap != .words) return .{ one.w, one.h };
    if (!min_content and (width == null or one.w <= width.?)) return .{ one.w, one.h };
    const lh = font.lineHeight();
    const space = font.textSize(" ").w;
    var lines: f32 = 0;
    var widest: f32 = 0;
    var paras = std.mem.splitScalar(u8, str, '\n');
    while (paras.next()) |para| {
        var line: f32 = 0;
        var any = false;
        lines += 1;
        var words = std.mem.tokenizeScalar(u8, para, ' ');
        while (words.next()) |word| {
            const ww = font.textSize(word).w;
            if (min_content) {
                widest = @max(widest, ww);
                if (any) lines += 1;
                any = true;
                continue;
            }
            const next = if (any) line + space + ww else ww;
            if (any and next > width.? + 0.01) {
                lines += 1;
                widest = @max(widest, line);
                line = ww;
            } else line = next;
            any = true;
        }
        widest = @max(widest, line);
    }
    // As DVUI's text layout: a line height between lines, the last line's text height.
    return .{ widest, (@max(lines, 1) - 1) * lh + one.h };
}

/// DVUI's padding and border of a widget kind (`Walker.widgetDefaults`).
fn frame(_: *anyopaque, k: Kind) layout.Frame {
    const d: dvui.Options = switch (k) {
        .button => dvui.ButtonWidget.defaults,
        .text_input, .text_area, .code_editor => dvui.TextEntryWidget.defaults,
        .slider => dvui.slider_defaults,
        .checkbox => dvui.checkbox_defaults,
        .progress => dvui.progress_defaults,
        else => .{},
    };
    var f: layout.Frame = .{};
    if (d.padding) |p| f.pad = .{ p.x, p.y, p.w, p.h };
    if (d.border) |b| f.border = b.x;
    return f;
}

// ------------------------------------------------------------ the walk

/// `options` of a node its layout parent placed: the rect, Taffy's padding and border.
pub fn options(w: *Walker, h: u32, ctx: Ctx, o: *dvui.Options) void {
    if (!w.place.css or ctx.lay_parent == NONE) return;
    const l = w.place.lay orelse return;
    const p = l.placed(h, ctx.lay_parent) orelse return;
    if (ctx.slot) {
        // In its slot box (`walkSlot`): the widget fills it.
        o.margin = .{};
        o.expand = .both;
        o.gravity_x = null;
        o.gravity_y = null;
        o.min_size_content = null;
        o.max_size_content = null;
        // Its own padding and border (DVUI's defaults unless set): they are in the min
        // size it records, so in its Taffy size.
        return;
    }
    // A zero size makes DVUI take the widget's min size instead (an empty scroll stays
    // as small as DVUI makes it; a tiny size would leave its expanded parts unsettled).
    o.rect = .{ .x = p.x, .y = p.y, .w = p.w, .h = p.h };
    o.margin = .{};
    o.expand = .none;
    o.gravity_x = null;
    o.gravity_y = null;
    o.min_size_content = null;
    o.max_size_content = null;
    o.padding = .{ .x = p.pad[0], .y = p.pad[1], .w = p.pad[2], .h = p.pad[3] };
    if (o.border != null or p.border[0] != 0 or p.border[1] != 0 or p.border[2] != 0 or p.border[3] != 0)
        o.border = .{ .x = p.border[0], .y = p.border[1], .w = p.border[2], .h = p.border[3] };
}

pub const Container = enum {
    /// DVUI lays out the children (not a CSS window, or a culled list).
    dvui,
    /// Placed by its layout parent; its children are placed too.
    placed,
    /// Placed by DVUI; Taffy lays out its subtree in the rect DVUI gives it.
    root,
};

/// How a container (`walkContainer`, a button, a scroll) lays out its children.
pub fn container(w: *Walker, h: u32, ctx: Ctx) Container {
    if (!w.place.css) return .dvui;
    const l = lay(w);
    if (l.roleAt(h) != .container) return .dvui;
    if (ctx.lay_parent != NONE and l.placed(h, ctx.lay_parent) != null) return .placed;
    // A scroll DVUI places scrolls its content as before (its containers are roots).
    if (w.node(h).kind == .scroll) return .dvui;
    return .root;
}

/// What `endRoot` needs of its `beginRoot`.
pub const RootMark = struct {
    /// The measured leaves recorded before the root's children were walked.
    records: u64 = 0,
    /// The width the root was measured in (null: not measured, e.g. the window).
    avail: ?f32 = null,
    measured: bool = false,
};

/// Before a root's widget: its fit-content size (in the parent's content rect) as the
/// widget's min size, and its frame as Taffy resolves it.
pub fn beginRoot(w: *Walker, h: u32, o: *dvui.Options) RootMark {
    const l = lay(w);
    const pr = dvui.parentGet().data().contentRect();
    const f = l.frameOf(h, pr.w);
    o.padding = .{ .x = f.pad[0], .y = f.pad[1], .w = f.pad[2], .h = f.pad[3] };
    if (o.border != null or f.border[0] != 0 or f.border[1] != 0 or f.border[2] != 0 or f.border[3] != 0)
        o.border = .{ .x = f.border[0], .y = f.border[1], .w = f.border[2], .h = f.border[3] };
    if (w.node(h).kind == .window) return .{};
    const avail: ?f32 = if (pr.w > 0) pr.w else null;
    const sz = l.measureRoot(h, avail, null);
    const fw = f.pad[0] + f.pad[2] + f.border[0] + f.border[2];
    const fh = f.pad[1] + f.pad[3] + f.border[1] + f.border[3];
    const m: dvui.Size = .{ .w = @max(0, sz[0] - fw), .h = @max(0, sz[1] - fh) };
    o.min_size_content = if (o.min_size_content) |old| .{ .w = @max(old.w, m.w), .h = @max(old.h, m.h) } else m;
    return .{ .records = l.stats.records, .avail = avail, .measured = true };
}

/// After a root's children were walked, before its widget ends (reports its min size to
/// its DVUI parent): when a measured leaf inside it recorded a new size during the walk
/// (a first frame, a new tab's content), the root is measured again, so that the
/// composite holding it (tabs, an expander, a popover) gets the settled size in this
/// frame rather than one frame later. Cheap: only when something was recorded, and
/// `measureRoot` reuses Taffy's caches of everything that did not change.
pub fn endRoot(w: *Walker, h: u32, mark: RootMark, wd: *dvui.WidgetData) void {
    if (!mark.measured) return;
    const l = w.place.lay orelse return;
    if (l.stats.records == mark.records) return;
    const sz = l.measureRoot(h, mark.avail, null);
    // `sz` is the border box; a widget's min size includes its margin (DVUI's `padSize`).
    const m = wd.options.marginGet();
    wd.minSizeMax(.{ .w = sz[0] + m.x + m.w, .h = sz[1] + m.y + m.h });
    if (debug()) std.debug.print("layout: root n{d} {s} measured again {d}x{d}\n", .{ h, w.tree.tagOf(h), sz[0], sz[1] });
}

/// After a root's widget began: lay out its subtree in its border box.
pub fn layoutRoot(w: *Walker, h: u32, wd: *dvui.WidgetData) void {
    const br = wd.borderRect();
    const l = lay(w);
    const runs = l.stats.runs;
    l.layoutRoot(h, br.w, br.h);
    if (debug() and l.stats.runs != runs) std.debug.print("layout: root n{d} {s} {d}x{d}\n", .{ h, w.tree.tagOf(h), br.w, br.h });
}

/// The children of a container laid out by Taffy, each placed at its rect.
pub fn walkKids(w: *Walker, h: u32, cc: Ctx) void {
    var c2 = cc;
    c2.lay_parent = h;
    c2.margin = .{};
    var c = w.node(h).first;
    while (c != NONE) : (c = w.node(c).next) w.walkNode(c, c2);
}

/// A placed leaf that DVUI measures (a composite: select, expander, checkbox, image ...)
/// is walked inside a box at its rect, filling it; the box's min size (the widget's, as
/// it reports it to the box) is recorded for the next layout (a change: one more frame).
/// False when `h` is not such a leaf (the caller walks it as usual).
pub fn walkSlot(w: *Walker, h: u32, ctx: Ctx) bool {
    if (!w.place.css or ctx.lay_parent == NONE) return false;
    const l = w.place.lay orelse return false;
    if (!l.measured(h)) return false;
    const p = l.placed(h, ctx.lay_parent) orelse return false;
    var box: dvui.BoxWidget = undefined;
    box.init(@src(), .{ .dir = .vertical }, .{ .id_extra = h, .rect = .{ .x = p.x, .y = p.y, .w = p.w, .h = p.h }, .margin = .{}, .padding = .{}, .border = .{}, .background = false, .name = "slot" });
    const id = box.data().id;
    var c2 = ctx;
    c2.slot = true;
    w.walkNode(h, c2);
    box.deinit();
    const ms = dvui.minSizeGet(id) orelse return true;
    if (l.record(h, ms.w, ms.h)) {
        if (debug()) std.debug.print("layout: n{d} {s} measured {d}x{d}\n", .{ h, w.tree.tagOf(h), ms.w, ms.h });
        dvui.refresh(null, @src(), null);
    }
    return true;
}

/// After a node was drawn (the refresh trace of BOINK_LAYOUT_DEBUG).
pub fn afterNode(w: *Walker, h: u32, ctx: Ctx) void {
    if (debug() and w.place.css) {
        const x = dvui.currentWindow().extra_frames_needed;
        if (x != dbg_extra) std.debug.print("layout: refresh requested by n{d} {s} (or inside it)\n", .{ h, w.tree.tagOf(h) });
        dbg_extra = x;
    }
    // A culled list (a leaf of its scroll) records its tagged widget's min size; the
    // other measured leaves record their slot's (`walkSlot`).
    if (!w.place.css or ctx.lay_parent == NONE or ctx.slot) return;
    const l = w.place.lay orelse return;
    if (l.roleAt(h) != .leaf) return;
    _ = l.placed(h, ctx.lay_parent) orelse return;
    var buf: [16]u8 = undefined;
    const tag = std.fmt.bufPrint(&buf, "n{d}", .{h}) catch return;
    const td = dvui.tagGet(tag) orelse return;
    const ms = dvui.minSizeGet(td.id) orelse return;
    if (l.record(h, ms.w, ms.h)) {
        if (debug()) std.debug.print("layout: n{d} {s} measured {d}x{d}\n", .{ h, w.tree.tagOf(h), ms.w, ms.h });
        dvui.refresh(null, @src(), null);
    }
}

/// A placed scroll's content: the extent of its laid-out children (the inner box's min
/// size, so DVUI scrolls over all of it).
pub fn contentExtent(w: *Walker, h: u32) dvui.Size {
    const l = lay(w);
    var sz: dvui.Size = .{};
    for (l.kids(h)) |c| {
        const p = l.placed(c, h) orelse continue;
        sz.w = @max(sz.w, p.x + p.w);
        sz.h = @max(sz.h, p.y + p.h);
    }
    return sz;
}

/// After a placed scroll: Taffy reserves the vertical bar's width while DVUI shows it.
pub fn scrollGutter(w: *Walker, h: u32, si: *const dvui.ScrollInfo, content_w: f32) void {
    const l = lay(w);
    const shown = si.vertical != .none and si.virtual_size.h > si.viewport.h + 0.001;
    const g: f32 = if (shown) @max(0, content_w - si.viewport.w) else 0;
    if (l.setGutter(h, g)) {
        if (debug()) std.debug.print("layout: n{d} scroll gutter {d}\n", .{ h, g });
        dvui.refresh(null, @src(), null);
    }
}

/// The window walk: CSS for this window or not (the previous value, to restore).
pub fn enterWindow(w: *Walker, h: u32) bool {
    const prev = w.place.css;
    w.place.css = windowMode(w, h) == .css;
    if (w.place.css) _ = lay(w);
    return prev;
}
