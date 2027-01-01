//! The DVUI walk and the dispatch of the desktop host (docs/gpu/DESIGN.md 6.10, 6.11;
//! round2-ui.md 2, 3 and 5; phases 8 and 9). Once per frame, between `Window.begin`
//! and `Window.end`, `walk` turns the retained tree (`tree.zig`) into DVUI calls, one
//! call site per node kind. It never runs Roc and never changes the tree's structure:
//! it reads cells and writes only host-only state (`hovered`, `pressed`, `focused`,
//! the `edit` buffer through DVUI, the dirty flags, which it clears).
//!
//! - **Widget identity.** Every widget gets `id_extra = gen << 32 | handle` (a keyed
//!   move keeps DVUI's caret and focus, a reused handle gets fresh state) and the DVUI
//!   tag `n<handle>` (the script driver finds a node's rect by it).
//! - **Results.** A widget result (a click, a changed entry, Enter, a toggled checkbox)
//!   becomes a `Record` (node, block, handler, event, data copied into the frame
//!   arena). `dispatchQueued` runs them after the walk, in walk order, through
//!   `engine.dispatch`, which drops a record whose block an earlier record removed.
//!   At most one `input` per entry per frame (the walk visits it once).
//! - **Innermost wins.** A clickable container asks `dvui.clicked` after its children,
//!   so a button inside a clickable row takes the press.
//! - **Disabled** (`disabled_of`): DVUI has none; the host grays the widget (a button
//!   by DVUI's `grayed`, others at half alpha), takes it out of the tab order and
//!   drops its results. A node with `disabled:` props is not grayed: those props are
//!   its disabled look, over every other state, and its hover, press and focus
//!   colors are off while it is disabled.
//! - **Text entry sync** (6.11, `syncValue`): the entry edits the node's `edit` buffer;
//!   a changed `value` cell is spliced in before `processEvents` (common prefix and
//!   suffix kept, caret mapped), and the splice is never echoed as `input`.
//!
//! Layout (phase 9, round2-ui.md 2.2): DVUI lays out; the host turns props into
//! `dvui.Options` (`options`) and does five things itself: `gap` (a margin before each
//! child but the first; in an `equal` box or a `grid` row the gap is split so that
//! every child gets the same content width), `justify` (expanding spacers, skipped
//! when a child is `Fill` on the main axis), `grid` (a column of horizontal
//! `equal_space` rows, the last row padded with empty cells), border-box sizes
//! (`Px`, min and max minus padding and border) and zero default margins. `flow` is
//! DVUI's `FlexBoxWidget` (gap by `border_collapse`), `stack` its `OverlayWidget`
//! (children placed by `anchor`).
//!
//! Styling (round2-ui.md 3.3): colors are tokens or rgba; tokens resolve against the
//! window's `theme` (parsed once per walk of the window), then against the well-known
//! fields of the DVUI theme. The first window's tokens also become the DVUI theme
//! (`buildTheme`), so built-in widgets match. `hover:`/`pressed:`/`focused:` props:
//! (and `disabled:`, applied in `options` over everything while disabled):
//! containers use last frame's host state (focus means focus within); buttons use
//! DVUI's hover/press colors and their own focus; entries use last frame's focus.
//!
//! Animation (E8, `dvui.Tween`; `tween.zig`, `widgets3.zig`): each frame first moves the
//! tree's tween player to DVUI's frame time (`widgets3.tick`: plays begin and end, leaving
//! blocks whose outros ended go). A node with a `data-boink-*` attribute is drawn inside a
//! wrapper box that `options` opens around its widget (always, so its DVUI ids stay put,
//! R4): the box moves by the play's offset and reports and clips the size fraction; the
//! play's alpha multiplies the node's. A leaving range is drawn, but its results are
//! dropped and its widgets are out of the tab order (R3). FLIP (E8e): the wrapper box of a
//! `data-boink-animate` item writes where it is drawn; after the engine's `flip` the next
//! walk starts the play of each item that moved (`widgets3.TweenBox`).
const std = @import("std");
const controls = @import("controls.zig");
const dvui = @import("dvui");
const tree_mod = @import("tree.zig");
const props = @import("props.zig");
/// Child OS windows, per-window themes, the color scheme, `font_face` files (batch 2B).
const windows = @import("windows.zig");
/// Widgets 2, keys, the IME guard (batch 2A); culled scrolls.
const widgets = @import("widgets.zig");
const cull = @import("cull.zig");
/// Subscriptions, transitions, tree view, color picker, range, toggle (widgets 3).
const widgets3 = @import("widgets3.zig");
/// Window decorations drawn by the host (Wayland without server-side decorations).
const decor = @import("decor.zig");
const tasks = @import("tasks.zig");
const navhost = @import("nav.zig");
/// EV8: pointer events of every node with a handler (`core.Input`).
pub const pointer = @import("pointer.zig");
/// CSS M1: the cascade on the tree (stylesheets, inline CSS), run before each walk.
pub const style = @import("style.zig");
/// CSS M3: Taffy layout (`layout.zig`) placed with `Options.rect` in `layout: css` windows.
pub const place = @import("place.zig");

const Tree = tree_mod.Tree;
const Node = tree_mod.Node;
const NONE = tree_mod.NONE;
const Allocator = std.mem.Allocator;

/// A widget result, run after the walk.
pub const Record = struct {
    node: u32,
    block: u64,
    handler: u32,
    event: []const u8,
    /// Frame arena.
    data: []const u8,
    /// `event tag#id data`, frame arena (the dispatch log).
    line: []const u8,
    /// Batch 2A: a key subscription (`engine.fire(block, handler, data)`).
    sub: bool = false,
};

/// A result made by the script driver instead of a widget (slider, select, a non-DOM
/// event): queued with the next frame's records.
const Synthetic = struct { node: u32, event: []const u8, data: []u8 };

pub const Stats = struct {
    frames: u64 = 0,
    walked: u64 = 0,
    /// Records run through the engine.
    dispatched: u64 = 0,
    /// Records whose block was gone.
    dropped: u64 = 0,
    /// Results of disabled widgets, dropped in the walk.
    disabled: u64 = 0,
    /// Value splices into an entry buffer (6.11).
    splices: u64 = 0,
    /// Text entries walked with the layout of the frame before (`EntryLayout`).
    cached_entries: u64 = 0,
    /// Bytes of event data queued for handlers.
    sent_bytes: u64 = 0,
    /// DVUI themes built from window tokens (`dvui.themeSet`).
    themes: u64 = 0,
};

/// A theme token and its color.
pub const Token = struct { name: []const u8, color: dvui.Color };

/// What the node's widget was, for the test driver (`track`): DVUI's copy of the
/// widget data at register (`Options.data_out`, frame arena) and the alpha in effect.
pub const Seen = struct { wd: *dvui.WidgetData, alpha: f32, text_align: f32 = 0 };

const Parent = enum { box, flow, stack };

pub const Ctx = struct {
    dir: dvui.enums.Direction = .vertical,
    parent: Parent = .box,
    align_items: props.Align = .start,
    /// This child's margin (the gap, from its parent).
    margin: dvui.Rect = .{},
    fg: ?dvui.Color = null,
    font: ?dvui.Font = null,
    /// The nearest window's theme tokens (frame arena).
    tokens: []const Token = &.{},
    /// Batch 3B: the `table` whose rows (`tr`) are below (their column widths).
    table: u32 = NONE,
    /// Batch 3B: the x gravity of a grid or table cell's child (not inherited).
    cell_x: ?f32 = null,
    /// CSS M3: the container that placed this child with Taffy (NONE: DVUI lays it out).
    lay_parent: u32 = NONE,
    /// CSS M3: the node is walked inside its placed slot box (`place.walkSlot`).
    slot: bool = false,
};

/// A container's style for its current state (last frame's hover, focus and press).
/// Batch 3B: radius and shadow too.
const State = struct { bg: ?dvui.Color = null, fg: ?dvui.Color = null, border: ?props.Border = null, radius: ?f32 = null, shadow: ?props.Shadow = null };

fn rgba(v: [4]u8) dvui.Color {
    return .{ .r = v[0], .g = v[1], .b = v[2], .a = v[3] };
}

/// The DVUI theme field of a well-known token (round2-ui.md 3.3), or null.
pub fn wellKnown(th: *const dvui.Theme, name: []const u8) ?dvui.Color {
    const eq = std.mem.eql;
    if (eq(u8, name, "surface")) return th.fill;
    if (eq(u8, name, "text")) return th.text;
    if (eq(u8, name, "border")) return th.border;
    if (eq(u8, name, "primary")) return th.highlight.fill orelse th.focus;
    if (eq(u8, name, "control")) return th.control.fill orelse th.fill;
    if (eq(u8, name, "control_text")) return th.control.text orelse th.text;
    if (eq(u8, name, "danger")) return th.err.fill;
    if (eq(u8, name, "focus")) return th.focus;
    if (eq(u8, name, "selection")) return th.text_select;
    // Batch 2B: the other roles that have a DVUI theme field.
    if (eq(u8, name, "primary_text")) return th.highlight.text;
    if (eq(u8, name, "danger_text")) return th.err.text;
    if (eq(u8, name, "surface_hover")) return th.fill_hover;
    if (eq(u8, name, "surface_press")) return th.fill_press;
    if (eq(u8, name, "control_hover")) return th.control.fill_hover;
    if (eq(u8, name, "control_press")) return th.control.fill_press;
    if (eq(u8, name, "primary_hover")) return th.highlight.fill_hover;
    if (eq(u8, name, "primary_press")) return th.highlight.fill_press;
    if (eq(u8, name, "danger_hover")) return th.err.fill_hover;
    if (eq(u8, name, "danger_press")) return th.err.fill_press;
    return null;
}

/// Parse a `theme` value (`name=#rrggbbaa;name=@other`, already checked by props.zig).
/// A token value is the color of an rgba entry of the same theme with that name, else
/// a well-known token of `base`; an unresolvable entry is left out.
pub fn parseTheme(a: Allocator, src: []const u8, base: *const dvui.Theme) []Token {
    const Raw = struct { name: []const u8, c: props.Color };
    var raw: std.ArrayList(Raw) = .empty;
    var it = std.mem.splitScalar(u8, src, ';');
    while (it.next()) |entry| {
        const eq = std.mem.indexOfScalar(u8, entry, '=') orelse continue;
        const c = props.color(entry[eq + 1 ..]) orelse continue;
        raw.append(a, .{ .name = entry[0..eq], .c = c }) catch oom();
    }
    var out: std.ArrayList(Token) = .empty;
    for (raw.items) |r| {
        const c: ?dvui.Color = switch (r.c) {
            .none => null,
            .rgba => |v| rgba(v),
            .token => |ref| blk: {
                for (raw.items) |o| if (o.c == .rgba and std.mem.eql(u8, o.name, ref)) break :blk rgba(o.c.rgba);
                break :blk wellKnown(base, ref);
            },
        };
        if (c) |cc| out.append(a, .{ .name = r.name, .color = cc }) catch oom();
    }
    return out.items;
}

/// `base` with the well-known tokens of a window applied (round2-ui.md 3.3). Derived
/// hover and press colors of a changed fill are cleared, so DVUI derives them again.
pub fn buildTheme(base: *const dvui.Theme, toks: []const Token) dvui.Theme {
    var t = base.*;
    var has_focus = false;
    for (toks) |k| has_focus = has_focus or std.mem.eql(u8, k.name, "focus");
    for (toks) |k| {
        const eq = std.mem.eql;
        const c = k.color;
        if (eq(u8, k.name, "surface")) {
            t.fill = c;
            t.fill_hover = null;
            t.fill_press = null;
            t.window.fill = c;
            t.window.fill_hover = null;
            t.window.fill_press = null;
            const lum = (0.299 * @as(f32, @floatFromInt(c.r)) + 0.587 * @as(f32, @floatFromInt(c.g)) + 0.114 * @as(f32, @floatFromInt(c.b))) / 255.0;
            t.dark = lum < 0.5;
        } else if (eq(u8, k.name, "text")) {
            t.text = c;
            t.text_hover = null;
            t.text_press = null;
        } else if (eq(u8, k.name, "border")) {
            t.border = c;
        } else if (eq(u8, k.name, "primary")) {
            t.highlight.fill = c;
            t.highlight.fill_hover = null;
            t.highlight.fill_press = null;
            if (!has_focus) t.focus = c;
        } else if (eq(u8, k.name, "control")) {
            t.control.fill = c;
            t.control.fill_hover = null;
            t.control.fill_press = null;
        } else if (eq(u8, k.name, "control_text")) {
            t.control.text = c;
            t.control.text_hover = null;
            t.control.text_press = null;
        } else if (eq(u8, k.name, "danger")) {
            t.err.fill = c;
            t.err.fill_hover = null;
            t.err.fill_press = null;
        } else if (eq(u8, k.name, "focus")) {
            t.focus = c;
        } else if (eq(u8, k.name, "selection")) {
            t.text_select = c;
        }
    }
    // Phase 14: a `surface` that flips the base theme's darkness, without `control`
    // tokens, would leave the base's controls (light gray under light text on a dark
    // theme): derive them from the window's colors (control: 15 % of the way from the
    // surface to the text; control_text: the text).
    var has_control = false;
    var has_control_text = false;
    for (toks) |k| {
        has_control = has_control or std.mem.eql(u8, k.name, "control");
        has_control_text = has_control_text or std.mem.eql(u8, k.name, "control_text");
    }
    if (t.dark != base.dark and !has_control) {
        const mix = struct {
            fn f(a: u8, b: u8) u8 {
                return @intFromFloat(@as(f32, @floatFromInt(a)) * 0.85 + @as(f32, @floatFromInt(b)) * 0.15);
            }
        }.f;
        t.control.fill = .{ .r = mix(t.fill.r, t.text.r), .g = mix(t.fill.g, t.text.g), .b = mix(t.fill.b, t.text.b), .a = 255 };
        t.control.fill_hover = null;
        t.control.fill_press = null;
        if (!has_control_text) {
            t.control.text = t.text;
            t.control.text_hover = null;
            t.control.text_press = null;
        }
    }
    // Batch 2B: the state shades and the text on primary and danger fills (after the
    // fills, which clear the derived shades).
    for (toks) |k| {
        const eq = std.mem.eql;
        const c = k.color;
        if (eq(u8, k.name, "primary_text")) {
            t.highlight.text = c;
        } else if (eq(u8, k.name, "danger_text")) {
            t.err.text = c;
        } else if (eq(u8, k.name, "surface_hover")) {
            t.fill_hover = c;
        } else if (eq(u8, k.name, "surface_press")) {
            t.fill_press = c;
        } else if (eq(u8, k.name, "control_hover")) {
            t.control.fill_hover = c;
        } else if (eq(u8, k.name, "control_press")) {
            t.control.fill_press = c;
        } else if (eq(u8, k.name, "primary_hover")) {
            t.highlight.fill_hover = c;
        } else if (eq(u8, k.name, "primary_press")) {
            t.highlight.fill_press = c;
        } else if (eq(u8, k.name, "danger_hover")) {
            t.err.fill_hover = c;
        } else if (eq(u8, k.name, "danger_press")) {
            t.err.fill_press = c;
        }
    }
    return t;
}

fn oom() noreturn {
    @panic("walk: out of memory");
}

/// WN6, a lazy each (`cull.zig`): what the walk asks of the engine, run after the walk
/// (`Walker.dispatchQueued`). A range: slot `slot` of block handle `block` mounts places
/// `[start, end)`, `view` the place of the first row in view. A pin: the row of block `row`
/// (NONE: no row) holds the focus. A fire: the range handler `index` of block `block` hears `data`.
/// A find: the place of `key` in the slot, for the goal of a `scroll_to!` on list node `list`.
pub const LazyMove = struct { block: u64, slot: u32, start: u32, end: u32, view: u32 };
pub const LazyPin = struct { block: u64, slot: u32, row: u64 };
pub const LazyFire = struct { block: u64, index: u32, data: []u8 };
pub const LazyFind = struct { list: u32, block: u64, slot: u32, key: []u8, how: u2 };

pub const Walker = struct {
    gpa: std.mem.Allocator,
    tree: *Tree,
    arena: std.heap.ArenaAllocator,
    queue: std.ArrayList(Record) = .empty,
    synthetic: std.ArrayList(Synthetic) = .empty,
    lazy_moves: std.ArrayList(LazyMove) = .empty,
    lazy_pins: std.ArrayList(LazyPin) = .empty,
    lazy_fires: std.ArrayList(LazyFire) = .empty,
    lazy_finds: std.ArrayList(LazyFind) = .empty,
    stats: Stats = .{},
    /// One line per record run (or dropped, with a ` (dropped)` suffix) since `clearLog`.
    log: std.ArrayList(u8) = .empty,
    /// Hole calls of the records run since `clearLog` (the engine's per-refresh counts summed).
    calls: u32 = 0,
    /// The (node, event) of each record run since `clearLog`.
    ran: std.ArrayList(struct { u32, []const u8 }) = .empty,
    /// Keep each walked node's widget data (`seen`) for rect and style goldens.
    track: bool = false,
    /// The last walk's widgets by node (`track`); valid until the next walk.
    seen: std.AutoHashMapUnmanaged(u32, Seen) = .empty,
    /// The DVUI theme before any window tokens were applied.
    base_theme: ?dvui.Theme = null,
    /// The `theme` value the DVUI theme was built from.
    theme_src: std.ArrayList(u8) = .empty,
    /// A focusable widget below the container being walked has the focus.
    saw_focus: bool = false,
    /// A node that the next walk scrolls into the view (the input driver, before it points at
    /// it), or NONE.
    reveal: u32 = NONE,
    /// Batch 2B (`windows.zig`): child OS windows, fonts.
    win: windows.State = .{},
    /// Batch 2A (`widgets.zig`, `cull.zig`): widget host state, culled scrolls.
    wid: widgets.State = .{},
    /// The dirty flags of the node `walkNode` is at, before it cleared them.
    last_dirty: tree_mod.Dirty = .{},
    /// The system prefers dark (set by the host before each walk); null: unknown, the
    /// base theme is the one DVUI started with.
    dark: ?bool = null,
    /// The scheme the main window's DVUI theme was built for.
    theme_dark: ?bool = null,
    /// `BOINK_SCALE`: DVUI's `content_scale` of child windows (the host sets the main one).
    scale: f32 = 1,
    /// Batch 3B: window subscription records made outside a frame (dropped files),
    /// run with the next frame's records (gpa-owned `data` and `line`).
    pending_subs: std.ArrayList(Record) = .empty,
    /// Widgets 3 (`widgets3.zig`): transitions, trees, window subscriptions.
    w3: widgets3.State = .{},
    /// CSS M1 (`style.zig`): heap-owned (the tree keeps a pointer to it).
    styler: *style.Styler,
    /// CSS M3 (`place.zig`): Taffy layout of `layout: css` windows.
    place: place.State = .{},
    /// E8: the open wrapper boxes of animated nodes (frame arena), innermost last.
    tw_stack: std.ArrayList(*widgets3.TweenBox) = .empty,
    /// E8: the animated node whose `options` opens its wrapper box (NONE: none).
    tw_want: u32 = NONE,
    /// E8: the node being walked is in a leaving range (results dropped, no tab stop).
    leaving: bool = false,
    /// E8, the script driver: the tween clock is DVUI's frame time minus `tween_offset`,
    /// or `tween_hold` while it settles a step (a step takes no time for the plays, as
    /// headless; only `advance` and `frames` move them). The window host sets neither.
    tween_hold: ?i64 = null,
    tween_offset: i64 = 0,
    /// EV8 (`pointer.zig`): captures, the lock, presses and click counts, the frame's records.
    ptr: pointer.State = .{},

    pub fn init(gpa: std.mem.Allocator, tree: *Tree) Walker {
        const st = gpa.create(style.Styler) catch oom();
        st.* = style.Styler.init(gpa, tree);
        st.full = if (std.c.getenv("BOINK_CSS_FULL")) |v| v[0] == '1' else false;
        st.attach();
        return .{ .gpa = gpa, .tree = tree, .arena = .init(gpa), .styler = st, .place = place.State.init() };
    }

    pub fn deinit(w: *Walker) void {
        w.queue.deinit(w.gpa);
        for (w.synthetic.items) |s| w.gpa.free(s.data);
        w.synthetic.deinit(w.gpa);
        w.lazy_moves.deinit(w.gpa);
        w.lazy_pins.deinit(w.gpa);
        for (w.lazy_fires.items) |f| w.gpa.free(f.data);
        w.lazy_fires.deinit(w.gpa);
        for (w.lazy_finds.items) |f| w.gpa.free(f.key);
        w.lazy_finds.deinit(w.gpa);
        for (w.pending_subs.items) |r| {
            w.gpa.free(r.data);
            w.gpa.free(r.line);
        }
        w.pending_subs.deinit(w.gpa);
        w.log.deinit(w.gpa);
        w.ran.deinit(w.gpa);
        w.seen.deinit(w.gpa);
        w.theme_src.deinit(w.gpa);
        w.win.deinit(w.gpa);
        w.wid.deinit(w.gpa);
        w.w3.deinit(w.gpa);
        w.place.deinit(w.gpa);
        w.tw_stack.deinit(w.gpa);
        w.ptr.deinit(w.gpa);
        if (w.tree.styler == w.styler) w.tree.styler = null;
        w.styler.deinit();
        w.gpa.destroy(w.styler);
        w.arena.deinit();
    }

    pub fn clearLog(w: *Walker) void {
        w.log.clearRetainingCapacity();
        w.ran.clearRetainingCapacity();
        w.calls = 0;
    }

    pub fn node(w: *Walker, h: u32) *Node {
        return w.tree.node(h);
    }

    /// Queue a result made outside a widget; it runs after the next walk.
    pub fn inject(w: *Walker, h: u32, event: []const u8, data: []const u8) void {
        w.synthetic.append(w.gpa, .{ .node = h, .event = event, .data = w.gpa.dupe(u8, data) catch oom() }) catch oom();
    }

    // ------------------------------------------------------------ the walk

    /// Walk the whole tree into DVUI (one frame). The arena of the previous frame's
    /// records is reset here, so `dispatchQueued` must run before the next walk.
    pub fn walk(w: *Walker) void {
        _ = w.arena.reset(.retain_capacity);
        w.queue.clearRetainingCapacity();
        w.seen.clearRetainingCapacity();
        w.stats.frames += 1;
        w.saw_focus = false;
        // E8: the tween plays at this frame's time (before anything reads the tree).
        widgets3.tick(w);
        // E8e: this walk writes the places the FLIP items are drawn at.
        w.tree.places.clearRetainingCapacity();
        windows.begin(w);
        widgets.beginWalk(w);
        widgets3.beginWalk(w);
        pointer.begin(w);
        // CSS M1: restyle what changed (stylesheets, classes, inline CSS, media).
        const wr = dvui.windowRect();
        w.styler.update(.{ .width = wr.w, .height = wr.h, .dark = w.dark orelse dvui.themeGet().dark, .reduced_motion = w.w3.reduced_motion, .scale = dvui.windowNaturalScale() });
        w.applyTheme();
        // CSS M3: what changed since the last layout (before the walk clears the flags).
        place.beginWalk(w);
        const root = w.node(0);
        root.dirty = .{};
        var c = root.first;
        while (c != NONE) : (c = w.node(c).next) w.walkNode(c, .{});
        windows.walkChildren(w);
        windows.leaveQuestion(w);
        windows.devOverlay(w);
        widgets.afterWalk(w);
        widgets3.afterWalk(w);
        pointer.end(w);
        // E8e: a kept place whose item was not walked (removed, culled) plays nothing.
        w.tree.flip_first.clearRetainingCapacity();
        w.tree.dirty = false;
    }

    /// The first window's tokens become the DVUI theme (one `themeSet` per change).
    fn applyTheme(w: *Walker) void {
        var src: []const u8 = "";
        var c = w.node(0).first;
        while (c != NONE) : (c = w.node(c).next) {
            const n = w.node(c);
            if (n.kind != .window) continue;
            src = windows.themeSrc(&n.style, w.dark);
            break;
        }
        if (std.mem.eql(u8, src, w.theme_src.items) and w.dark == w.theme_dark) return;
        w.theme_dark = w.dark;
        const base = windows.baseTheme(w);
        dvui.themeSet(buildTheme(&base, parseTheme(w.arena.allocator(), src, &base)));
        w.theme_src.clearRetainingCapacity();
        w.theme_src.appendSlice(w.gpa, src) catch oom();
        w.stats.themes += 1;
    }

    pub fn drawn(k: tree_mod.Kind) bool {
        return switch (k) {
            .anchor, .sub, .task, .option, .root => false,
            else => true,
        };
    }

    fn focusable(k: tree_mod.Kind) bool {
        return switch (k) {
            .button, .text_input, .text_area, .code_editor, .checkbox, .slider, .select => true,
            // Widgets 3.
            .toggle, .range => true,
            else => false,
        };
    }

    /// Clear the dirty flags of the descendants of `h` that the widget of `h` consumed
    /// (the text of a label, the options of a select).
    fn clearBelow(w: *Walker, h: u32) void {
        var c = w.node(h).first;
        while (c != NONE) : (c = w.node(c).next) {
            const n = w.node(c);
            n.dirty = .{};
            n.flags.mounted_now = false;
            w.clearBelow(c);
        }
    }

    pub fn arenaTag(w: *Walker, h: u32) []const u8 {
        return std.fmt.allocPrint(w.arena.allocator(), "n{d}", .{h}) catch oom();
    }

    /// The text of `h` and its descendants, in the frame arena.
    pub fn joined(w: *Walker, h: u32) []const u8 {
        var list: std.ArrayList(u8) = .empty;
        w.tree.textOf(h, &list);
        defer list.deinit(w.tree.gpa);
        return w.arena.allocator().dupe(u8, list.items) catch oom();
    }

    pub fn push(w: *Walker, h: u32, event: []const u8, data: []const u8) void {
        w.pushShown(h, event, data, data);
    }

    /// `push` with another text for the dispatch log (`Record.line`): a pointer record logs its
    /// point and button, not its wire (EV8, `pointer.zig`).
    pub fn pushShown(w: *Walker, h: u32, event: []const u8, data: []const u8, shown: []const u8) void {
        const n = w.node(h);
        // E8: a leaving node is not hit (its block is frozen: the engine would drop it too).
        if (w.leaving) return;
        if (n.flags.disabled) {
            w.stats.disabled += 1;
            return;
        }
        const hd = w.tree.handlerOf(h, event) orelse return; // no handler: nothing runs
        w.stats.sent_bytes += data.len;
        const a = w.arena.allocator();
        const id = w.tree.attrOf(h, "id");
        const line = std.fmt.allocPrint(a, "{s} {s}{s}{s}{s}{s}", .{
            event,                          w.tree.tagOf(h),
            if (id != null) "#" else "",    id orelse "",
            if (shown.len > 0) " " else "", shown,
        }) catch oom();
        w.queue.append(w.gpa, .{ .node = h, .block = hd.block, .handler = hd.index, .event = event, .data = a.dupe(u8, data) catch oom(), .line = line }) catch oom();
    }

    pub fn resolve(c: props.Color, toks: []const Token) ?dvui.Color {
        switch (c) {
            .none => return null,
            .rgba => |v| return rgba(v),
            .token => |name| {
                // CSS M2: `primary*0.1`, a role with an alpha factor (`bg-primary/10`).
                if (std.mem.indexOfScalar(u8, name, '*')) |star| {
                    const base = resolve(.{ .token = name[0..star] }, toks) orelse return null;
                    const f = std.fmt.parseFloat(f32, name[star + 1 ..]) catch 1;
                    return base.opacity(std.math.clamp(f, 0, 1));
                }
                for (toks) |t| if (std.mem.eql(u8, t.name, name)) return t.color;
                // An unthemed token: the DVUI theme's well-known field, else DVUI's default.
                return wellKnown(&dvui.currentWindow().theme, name);
            },
        }
    }

    pub fn fontOf(s: *const props.Style, ctx: Ctx) ?dvui.Font {
        if (s.font == null and s.font_size == null and s.bold == null and !s.italic and s.line_height == null and s.decoration == .none) return ctx.font;
        var f = ctx.font orelse dvui.Font.theme(.body);
        if (s.font) |fam| f = f.withFamily(windows.family(fam));
        if (s.font_size) |sz| f = f.withSize(sz);
        if (s.bold) |b| f = f.withWeight(if (b) .bold else .normal);
        if (s.italic) f = f.withStyle(.italic);
        if (s.line_height) |lh| f.line_height_factor = lh;
        // CSS M1: `text-decoration-line`.
        switch (s.decoration) {
            .none => {},
            .underline => f.underline = .{},
            .strike => f.strike = .{},
        }
        return f;
    }

    fn hasStates(s: *const props.Style) bool {
        inline for (.{ "hover", "pressed", "focused", "disabled" }) |f| {
            if (isSet(&@field(s, f))) return true;
        }
        return false;
    }

    fn isSet(sp: *const props.StateProps) bool {
        return sp.bg != .none or sp.fg != .none or sp.border != null or sp.radius != null or sp.shadow != null or sp.opacity != null;
    }

    /// The node draws its own disabled look (`disabled:` props) now: no gray, no
    /// hover, press or focus colors.
    fn ownDisabled(n: *const Node) bool {
        return n.flags.disabled and isSet(&n.style.disabled);
    }

    /// The state colors in effect: hover, then focus, then press, then disabled (the
    /// last wins).
    pub fn stateOf(s: *const props.Style, hovered: bool, focused: bool, pressed: bool, disabled: bool, toks: []const Token) State {
        var st = State{};
        const conds = [4]bool{ hovered, focused, pressed, disabled };
        const sps = [4]*const props.StateProps{ &s.hover, &s.focused, &s.pressed, &s.disabled };
        for (conds, sps) |on, sp| {
            if (!on) continue;
            if (resolve(sp.bg, toks)) |c| st.bg = c;
            if (resolve(sp.fg, toks)) |c| st.fg = c;
            if (sp.border) |b| st.border = b;
            if (sp.radius) |r| st.radius = r;
            if (sp.shadow) |sh| st.shadow = sh;
        }
        return st;
    }

    /// Batch 3B: the `opacity` of the node's state in effect (last frame's hover,
    /// focus, press, disabled; the last wins), else its own.
    fn stateOpacity(n: *const Node) f32 {
        const s = &n.style;
        var o = s.opacity;
        const conds = [4]bool{ n.flags.hovered, n.flags.focused, n.flags.pressed, n.flags.disabled };
        const sps = [4]*const props.StateProps{ &s.hover, &s.focused, &s.pressed, &s.disabled };
        for (conds, sps) |on, sp| {
            if (on) if (sp.opacity) |v| {
                o = v;
            };
        }
        return o;
    }

    /// Apply a state style. A state border of another width keeps the border box:
    /// the content size given by the props shrinks or grows by the difference.
    pub fn applyState(o: *dvui.Options, st: State, toks: []const Token, kind: tree_mod.Kind) void {
        if (st.bg) |c| {
            o.color_fill = .{ .color = c };
            o.background = true;
        }
        if (st.fg) |c| o.color_text = .{ .color = c };
        if (st.border) |b| {
            const old: f32 = if (o.border) |ob| ob.x else if (widgetDefaults(kind).border) |db| db.x else 0;
            const d = 2 * (b.px - old);
            if (d != 0) {
                if (o.min_size_content) |*m| m.* = .{ .w = @max(0, m.w - d), .h = @max(0, m.h - d) };
                if (o.max_size_content) |*m| {
                    if (m.w < dvui.max_float_safe) m.w = @max(0, m.w - d);
                    if (m.h < dvui.max_float_safe) m.h = @max(0, m.h - d);
                }
            }
            o.border = .all(b.px);
            if (resolve(b.color, toks)) |c| o.color_border = .{ .color = c };
        }
        if (st.radius) |r| o.corners = .all(r);
        if (st.shadow) |sh| {
            if (resolve(sh.color, toks)) |c| o.box_shadow = .{ .color = c, .offset = .{ .x = sh.x, .y = sh.y }, .fade = sh.blur, .alpha = 1, .shrink = -sh.spread };
        }
    }

    /// The DVUI defaults of the widget a kind draws (padding and border for border-box
    /// sizes).
    fn widgetDefaults(k: tree_mod.Kind) dvui.Options {
        return switch (k) {
            .button => dvui.ButtonWidget.defaults,
            .text_input, .text_area, .code_editor => dvui.TextEntryWidget.defaults,
            .slider => dvui.slider_defaults,
            .checkbox => dvui.checkbox_defaults,
            .progress => dvui.progress_defaults,
            else => .{},
        };
    }

    pub fn childCtx(n: *const Node, ctx: Ctx, dir: dvui.enums.Direction, fg: ?dvui.Color) Ctx {
        const s = &n.style;
        return .{
            .dir = dir,
            .align_items = s.align_items orelse .start,
            .fg = fg orelse resolve(s.fg, ctx.tokens) orelse ctx.fg,
            .font = fontOf(s, ctx),
            .tokens = ctx.tokens,
            .table = ctx.table,
        };
    }

    /// Props to `dvui.Options` (round2-ui.md 2.2, 3.3). Margins are 0 except the gap
    /// the parent gives (`ctx.margin`), so DVUI's default widget margins never leak
    /// into the layout. Sizes are border-box. Text has no padding of its own.
    pub fn options(w: *Walker, h: u32, ctx: Ctx) dvui.Options {
        const n = w.node(h);
        const s = &n.style;
        var o: dvui.Options = .{ .id_extra = (@as(usize, n.gen) << 32) | h, .tag = w.arenaTag(h), .margin = ctx.margin };
        // The frame of the border box: this node's padding and border, else the
        // widget's defaults (a button's padding, an entry's padding and border).
        const dflt = widgetDefaults(n.kind);
        const text_kind = n.kind == .text or n.kind == .label;
        const pad_set = s.pad[0] != 0 or s.pad[1] != 0 or s.pad[2] != 0 or s.pad[3] != 0 or s.pad_explicit;
        const pad: [4]f32 = if (pad_set or text_kind) s.pad else if (dflt.padding) |p| .{ p.x, p.y, p.w, p.h } else .{ 0, 0, 0, 0 };
        const bpx: f32 = if (s.border) |b| b.px else if (dflt.border) |b| b.x else 0;
        const frame_w = pad[0] + pad[2] + 2 * bpx;
        const frame_h = pad[1] + pad[3] + 2 * bpx;
        var set_w = false;
        var set_h = false;
        var ex_h = false;
        var ex_v = false;
        var min: dvui.Size = .{};
        var max: dvui.Options.MaxSize = .{ .w = dvui.max_float_safe, .h = dvui.max_float_safe };
        var has_min = false;
        var has_max = false;
        // Batch 3B: a percent of the parent's content rect (this frame's, which DVUI
        // gave the parent from last frame's sizes).
        const pr = if (s.width == .pct or s.height == .pct) dvui.parentGet().data().contentRect() else dvui.Rect{};
        const wpx: props.Size = switch (s.width) {
            .pct => |p| .{ .px = pr.w * p / 100 },
            else => s.width,
        };
        const hpx: props.Size = switch (s.height) {
            .pct => |p| .{ .px = pr.h * p / 100 },
            else => s.height,
        };
        switch (wpx) {
            .fit, .pct => {},
            .fill => ex_h = true,
            .px => |v| {
                min.w = @max(0, v - frame_w);
                max.w = min.w;
                has_min = true;
                has_max = true;
                set_w = true;
            },
        }
        switch (hpx) {
            .fit, .pct => {},
            .fill => ex_v = true,
            .px => |v| {
                min.h = @max(0, v - frame_h);
                max.h = min.h;
                has_min = true;
                has_max = true;
                set_h = true;
            },
        }
        if (s.min[0]) |v| {
            min.w = @max(min.w, v - frame_w);
            has_min = true;
            set_w = true;
        }
        if (s.min[1]) |v| {
            min.h = @max(min.h, v - frame_h);
            has_min = true;
            set_h = true;
        }
        // `min_size_content` is both axes: keep the widget's default min (an entry's
        // 14 Ms by one line, a slider's 20) on the axis the props leave open.
        if (has_min and !(set_w and set_h)) {
            const m: ?dvui.Size = if (tree_mod.isEntry(n.kind))
                (fontOf(s, ctx) orelse dvui.Font.theme(.body)).sizeM(dvui.TextEntryWidget.defaultMWidth, 1)
            else
                dflt.min_size_content;
            if (m) |mm| {
                if (!set_w) min.w = @max(min.w, mm.w);
                if (!set_h) min.h = @max(min.h, mm.h);
            }
        }
        if (s.max[0]) |v| {
            max.w = @max(0, v - frame_w);
            has_max = true;
        }
        if (s.max[1]) |v| {
            max.h = @max(0, v - frame_h);
            has_max = true;
        }
        switch (ctx.parent) {
            // The parent's cross-axis alignment (or this node's `align_self`) as gravity,
            // or a cross-axis expand for `stretch`. Never a main-axis gravity: in a
            // DVUI box that takes the child out of packing.
            .box => {
                const g: ?f32 = switch (s.align_self orelse ctx.align_items) {
                    .start => null,
                    .center => 0.5,
                    .end => 1.0,
                    .stretch => blk: {
                        if (ctx.dir == .vertical) ex_h = true else ex_v = true;
                        break :blk null;
                    },
                };
                if (g) |gv| {
                    if (ctx.dir == .vertical) o.gravity_x = gv else o.gravity_y = gv;
                }
                // Batch 3B: the one child of a grid cell, placed on x by the grid's `justify`.
                if (ctx.cell_x) |gx| o.gravity_x = gx;
            },
            // A child of a stack sits at its anchor (default top left).
            .stack => {
                const a = s.anchor orelse [2]f32{ 0, 0 };
                o.gravity_x = a[0];
                o.gravity_y = a[1];
            },
            // A flow places its children itself.
            .flow => {},
        }
        o.expand = if (ex_h and ex_v) .both else if (ex_h) .horizontal else if (ex_v) .vertical else .none;
        if (has_min) o.min_size_content = min;
        if (has_max) o.max_size_content = max;
        if (text_kind or pad_set) o.padding = .{ .x = s.pad[0], .y = s.pad[1], .w = s.pad[2], .h = s.pad[3] };
        if (s.border) |b| {
            o.border = .all(b.px);
            if (resolve(b.color, ctx.tokens)) |c| o.color_border = .{ .color = c };
        }
        // Forms: an invalid field (`invalid`, the form wiring) has the error border.
        if (s.invalid and !invalidUndrawn()) {
            if (o.border == null) o.border = widgetDefaults(n.kind).border orelse .all(1);
            if (resolve(.{ .token = "danger" }, ctx.tokens)) |c| o.color_border = .{ .color = c };
        }
        if (s.radius) |r| o.corners = .all(r);
        // CSS M1: per-corner radii.
        if (s.radii) |r| o.corners = .{ .tl = .round(r[0]), .tr = .round(r[1]), .br = .round(r[2]), .bl = .round(r[3]) };
        if (resolve(s.bg, ctx.tokens)) |c| {
            o.color_fill = .{ .color = c };
            o.background = true;
        }
        if (resolve(s.fg, ctx.tokens) orelse ctx.fg) |c| o.color_text = .{ .color = c };
        if (fontOf(s, ctx)) |f| o.font = f;
        if (s.shadow) |sh| {
            if (resolve(sh.color, ctx.tokens)) |c| o.box_shadow = .{ .color = c, .offset = .{ .x = sh.x, .y = sh.y }, .fade = sh.blur, .alpha = 1, .shrink = -sh.spread };
        }
        if (n.flags.disabled) o.tab_index = 0 else if (s.tab_index) |t| o.tab_index = t;
        // Batch 3B: the accessible name (`a11y`, or the caption of the `field` around).
        if (w.tree.accessibleName(h)) |name| o.label = .{ .text = name };
        if (ownDisabled(n)) applyState(&o, stateOf(s, false, false, false, true, ctx.tokens), ctx.tokens, n.kind);
        // Widgets 3: `transition` (containers and buttons blend after their state colors).
        if (!w.w3.defer_blend) widgets3.blendOptions(w, h, &o);
        // CSS M3: a node placed by Taffy gets its rect.
        place.options(w, h, ctx, &o);
        // E8: a leaving widget is no tab stop; an animated node's widget in its wrapper box.
        if (w.leaving) o.tab_index = 0;
        if (w.tw_want == h) widgets3.tweenOpen(w, h, &o);
        if (w.track) {
            const wd = w.arena.allocator().create(dvui.WidgetData) catch oom();
            o.data_out = wd;
            w.seen.put(w.gpa, h, .{ .wd = wd, .alpha = dvui.currentWindow().alpha, .text_align = s.text_align }) catch oom();
        }
        return o;
    }

    pub fn walkNode(w: *Walker, h: u32, ctx: Ctx) void {
        // CSS M3: a leaf DVUI measures is walked inside a box at its rect.
        if (!ctx.slot and place.walkSlot(w, h, ctx)) return;
        const n = w.node(h);
        w.last_dirty = n.dirty;
        n.dirty = .{};
        const fresh = n.flags.mounted_now;
        n.flags.mounted_now = false;
        if (!drawn(n.kind)) return;
        // CSS M1: `display: none` is not walked (its subtree's flags are cleared).
        if (n.style.css_display_none) {
            w.clearBelow(h);
            return;
        }
        w.stats.walked += 1;
        const over_game = controls.surface_walked;
        // E8: the play's alpha over the subtree; the wrapper box opened by `options` closes
        // after the node (its widget and its children); a leaving range is not hit.
        const tw_mark = w.tw_stack.items.len;
        if (n.flags.anim) w.tw_want = h;
        defer widgets3.tweenClose(w, tw_mark);
        const was_leaving = w.leaving;
        if (n.flags.leaving) w.leaving = true;
        defer w.leaving = was_leaving;
        const tw_alpha: ?f32 = if (w.tree.tweenAt(h)) |v| (if (v.alpha < 1) dvui.alpha(@max(v.alpha, 0)) else null) else null;
        defer if (tw_alpha) |a| dvui.alphaSet(a);
        // `opacity` over the node's subtree; a disabled widget other than a button
        // (DVUI grays that one itself) at half alpha.
        const op = widgets3.opacity(w, h, stateOpacity(n));
        const prev_alpha: ?f32 = if (op < 100) dvui.alpha(op / 100) else null;
        defer if (prev_alpha) |a| dvui.alphaSet(a);
        const gray_alpha: ?f32 = if (n.flags.disabled and n.kind != .button and !ownDisabled(n)) dvui.alpha(0.5) else null;
        defer if (gray_alpha) |a| dvui.alphaSet(a);
        // CSS M1: `visibility: hidden` takes its space and draws nothing.
        const hidden_alpha: ?f32 = if (n.style.css_hidden) dvui.alpha(0) else null;
        defer if (hidden_alpha) |a| dvui.alphaSet(a);
        switch (n.kind) {
            .anchor, .sub, .task, .option, .root => {},
            // Batch 2A (`widgets.zig`).
            .image, .icon, .dialog, .popover, .overlay_body, .expander, .menu_bar, .menu, .menu_item, .context_menu, .tabs, .tab, .split, .span, .text_link, .radio_group, .progress => widgets.walk(w, h, ctx),
            // Batch 3B (`widgets.zig`).
            .table, .table_head, .th, .tr, .canvas, .plot, .reorder, .toasts => widgets.walk(w, h, ctx),
            // Widgets 3 (`widgets3.zig`).
            .tree_view, .tree_row, .color_picker, .range, .toggle, .animate => widgets3.walk(w, h, ctx),
            .window => {
                // A window other than the main one is a child OS window (6.13).
                if (windows.hoist(w, h)) return;
                var cc = ctx;
                cc.tokens = parseTheme(w.arena.allocator(), windows.themeSrc(&n.style, w.dark), &dvui.currentWindow().theme);
                windows.loadFaces(w, h);
                // The app-drawn title bar and frame on Wayland without xdg-decoration (`decor.zig`).
                var df = decor.begin(h, (if (h == w.win.main) w.tree.title() else null) orelse n.style.title orelse "Boink");
                w.walkContainer(h, cc);
                decor.end(&df);
            },
            .column, .row, .flow, .stack, .grid, .unknown, .field => w.walkContainer(h, ctx),
            // Host scroll state; a long list inside is culled (batch 2A, `cull.zig`).
            .scroll => cull.scroll(w, h, ctx),
            .spacer => {
                var o = w.options(h, ctx);
                if (o.rect == null) o.expand = if (ctx.dir == .vertical) .vertical else .horizontal;
                _ = dvui.spacer(@src(), o);
            },
            .separator => {
                var o = w.options(h, ctx);
                if (o.rect == null) o.expand = if (ctx.dir == .vertical) .horizontal else .vertical;
                _ = dvui.separator(@src(), o);
            },
            .text => w.drawText(h, if (n.pkind == .hole_text) n.text.items else w.tree.protoOf(h).name, ctx),
            .label => if (!widgets.richLabel(w, h, ctx)) {
                const s = w.joined(h);
                w.clearBelow(h);
                w.drawText(h, s, ctx);
            },
            .button => w.walkButton(h, ctx),
            .checkbox => {
                var v = n.flags.checked; // a copy: the model owns `checked`
                const label: ?[]const u8 = if (n.first != NONE) w.joined(h) else null;
                w.clearBelow(h);
                var o = w.options(h, ctx);
                w.widgetStates(&o, n, ctx.tokens);
                // CSS M2: `accent-color` fills the checked box.
                if (v) if (resolve(n.style.accent, ctx.tokens)) |c| {
                    o.color_fill = .{ .color = c };
                };
                if (dvui.checkbox(@src(), &v, label, o)) w.push(h, "change", if (v) "true" else "false");
            },
            .text_input, .text_area => w.walkEntry(h, ctx),
            .code_editor => if (linkedEditor()) |walkEditor| walkEditor(w, h, ctx) else w.noEditor(h, ctx),
            .slider => {
                n.flags.value_dirty = false;
                const lo = n.style.lo;
                const hi = n.style.hi;
                const span = hi - lo;
                var f: f32 = if (span > 0) @floatCast(std.math.clamp((n.number - lo) / span, 0, 1)) else 0;
                var o = w.options(h, ctx);
                w.widgetStates(&o, n, ctx.tokens);
                widgets.trackSlider(w, h, &o);
                if (dvui.slider(@src(), .{ .fraction = &f }, o)) {
                    var v = lo + @as(f64, f) * span;
                    if (n.style.step) |st| if (st > 0) {
                        v = lo + @round((v - lo) / st) * st;
                    };
                    w.push(h, "change", std.fmt.allocPrint(w.arena.allocator(), "{d}", .{v}) catch oom());
                }
            },
            // Batch 2A: every choice tagged (`widgets.select`).
            .select => widgets.select(w, h, ctx),
        }
        // After the widget: its focus (for `focused:` of containers around it), a
        // tooltip over its rect, and `autofocus` on its first walk.
        var buf: [16]u8 = undefined;
        const tag = std.fmt.bufPrint(&buf, "n{d}", .{h}) catch unreachable;
        const td = dvui.tagGet(tag);
        if (focusable(n.kind)) {
            const has = if (td) |t| dvui.focusedWidgetId() == t.id else false;
            w.saw_focus = w.saw_focus or has;
            // Batch 2A: a change of focus is a `focus` record (`on_focus`).
            if (has != w.node(h).flags.focused and w.tree.handlerOf(h, "focus") != null) w.push(h, "focus", if (has) "true" else "false");
            // Forms: a text field that loses the focus is a `blur` record (the form's touch).
            if (!has and w.node(h).flags.focused and tree_mod.isEntry(n.kind) and w.tree.handlerOf(h, "blur") != null and !specMutant("dvui-blur-unsent")) w.push(h, "blur", "");
            w.node(h).flags.focused = has;
            if (has and tree_mod.isEntry(n.kind)) controls.typing = true;
        }
        if (td) |t| {
            if (w.reveal == h) {
                dvui.scrollTo(.{ .screen_rect = t.rect });
                w.reveal = NONE;
            }
            // EV8: the node's pointer events, after its subtree (the innermost node first).
            if (t.visible) pointer.node(w, h, t.rect, t.id);
            // A node after the surface of the game lies over it. It keeps the presses, unless it is a text or a plain container.
            if (over_game and t.visible and (focusable(n.kind) or n.style.bg != .none or w.tree.handlerOf(h, "click") != null or w.tree.handlerOf(h, "pointerdown") != null)) {
                const r = dvui.clipGet().intersect(t.rect);
                controls.cover(.{ .x = r.x, .y = r.y, .w = r.w, .h = r.h });
            }
            if (n.style.tooltip) |tip| {
                if (tip.len > 0) dvui.tooltip(@src(), .{ .active_rect = t.rect }, "{s}", .{tip}, .{ .id_extra = h });
            }
            if (fresh and n.style.autofocus) dvui.focusWidget(t.id, null, null);
            windows.cursor(n, t.rect);
        }
        // CSS M3: a placed leaf's DVUI min size (its measure next layout).
        place.afterNode(w, h, ctx);
    }

    /// `hover:`/`pressed:` colors of a DVUI widget (checkbox, slider, select): its own
    /// hover and press fills; `focused:` from last frame's focus.
    pub fn widgetStates(w: *Walker, o: *dvui.Options, n: *const Node, toks: []const Token) void {
        _ = w;
        const s = &n.style;
        if (ownDisabled(n)) {
            // Disabled with its own look (set in `options`): the same look under the pointer.
            if (o.color_fill) |c| {
                o.color_fill_hover = c;
                o.color_fill_press = c;
            }
            if (o.color_text) |c| {
                o.color_text_hover = c;
                o.color_text_press = c;
            }
            return;
        }
        if (resolve(s.hover.bg, toks)) |c| o.color_fill_hover = .{ .color = c };
        if (resolve(s.hover.fg, toks)) |c| o.color_text_hover = .{ .color = c };
        if (resolve(s.pressed.bg, toks)) |c| o.color_fill_press = .{ .color = c };
        if (resolve(s.pressed.fg, toks)) |c| o.color_text_press = .{ .color = c };
        if (n.flags.focused) applyState(o, stateOf(s, false, true, false, false, toks), toks, n.kind);
    }

    /// One text run: a label (one line, `Clip` or `Ellipsis`), or a text layout for
    /// `Words` (breaks at spaces) and `selectable`.
    fn drawText(w: *Walker, h: u32, str: []const u8, ctx: Ctx) void {
        const s = &w.node(h).style;
        var o = w.options(h, ctx);
        if (s.wrap == .words or s.selectable) {
            if (o.background == null) o.background = false;
            var tl = dvui.textLayout(@src(), .{ .break_lines = s.wrap == .words }, o);
            tl.addText(str, .{});
            tl.deinit();
        } else dvui.labelNoFmt(@src(), str, .{ .ellipsize = s.wrap != .clip, .align_x = s.text_align }, o);
    }

    /// A button driven by hand (children inside, centered, in its text color). State
    /// props: hover and press fills and text colors through DVUI; focus and the state
    /// borders set on the widget's options before it draws.
    fn walkButton(w: *Walker, h: u32, ctx: Ctx) void {
        const n = w.node(h);
        const s = &n.style;
        w.w3.defer_blend = true;
        var o = w.options(h, ctx);
        w.w3.defer_blend = false;
        w.widgetStates(&o, n, ctx.tokens);
        var bw: dvui.ButtonWidget = undefined;
        const own = ownDisabled(n);
        // CSS M3: the button's content laid out by Taffy (placed, or a root of its own).
        const pm = place.container(w, h, ctx);
        const mark: place.RootMark = if (pm == .root) place.beginRoot(w, h, &o) else .{};
        bw.init(@src(), .{ .grayed = n.flags.disabled and !own }, o);
        if (pm == .root) place.layoutRoot(w, h, bw.data());
        bw.processEvents();
        // Batch 2A: a change of hover is a `hover` record (`on_hover` on a button); none from
        // a finger (EV8).
        if (bw.hovered() != n.flags.hovered and pointer.hover(w, h, bw.hovered())) {
            n.flags.hovered = bw.hovered();
            w.styler.hoverChanged(h); // CSS M2: `group-hover:`
        }
        const d = bw.data();
        const focus = bw.focused() and !own;
        if (focus) {
            if (resolve(s.focused.bg, ctx.tokens)) |c| d.options.color_fill = .{ .color = c };
            if (resolve(s.focused.fg, ctx.tokens)) |c| d.options.color_text = .{ .color = c };
        }
        const sb: ?props.Border = if (own) null else if (bw.pressed() and s.pressed.border != null) s.pressed.border else if (bw.hovered() and s.hover.border != null) s.hover.border else if (focus) s.focused.border else null;
        if (sb) |b| {
            d.options.border = .all(b.px);
            if (resolve(b.color, ctx.tokens)) |c| d.options.color_border = .{ .color = c };
        }
        // Batch 3B: radius and shadow of the state in effect.
        if (!own) {
            const st = stateOf(s, bw.hovered(), focus, bw.pressed(), false, ctx.tokens);
            if (st.radius) |r| d.options.corners = .all(r);
            if (st.shadow) |sh| if (resolve(sh.color, ctx.tokens)) |c| {
                d.options.box_shadow = .{ .color = c, .offset = .{ .x = sh.x, .y = sh.y }, .fade = sh.blur, .alpha = 1, .shrink = -sh.spread };
            };
        }
        // Widgets 3: the colors of the state in effect through `transition`.
        widgets3.blendButton(w, h, d, bw.hovered(), bw.pressed() and !own);
        // `opacity` of a state follows the button's own hover and press (next frame).
        n.flags.pressed = bw.pressed();
        // The style facts of a test run: the options as drawn (with the state's look).
        if (w.track) if (w.seen.get(h)) |sn| {
            sn.wd.options = d.options;
        };
        bw.drawBackground();
        var cc = childCtx(n, ctx, .horizontal, null);
        cc.align_items = .center;
        if (bw.style().color_text) |ct| cc.fg = ct.toColor();
        if (pm != .dvui) place.walkKids(w, h, cc) else w.walkSeq(h, cc);
        if (pm == .root) place.endRoot(w, h, mark, bw.data());
        bw.drawFocus();
        const clicked = bw.clicked();
        const brect = bw.data().borderRectScale().r;
        bw.deinit();
        // EV8: a typed click (`Input.PointerEvent`): the mouse's or a finger's, else a key's.
        if (clicked and w.tree.handlerOf(h, "click") != null) pointer.widgetClick(w, h, brect);
        // Forms: a `submit` button submits the `form` around it, after its own click.
        if (clicked and n.style.submit and !n.flags.disabled) {
            const f = w.tree.formOf(h);
            if (f != NONE and w.tree.handlerOf(f, "submit") != null) w.push(f, "submit", "");
        }
        // A file button (`Dvui.file_button`, ST1b): the click opens the chooser; its answer
        // is the node's `picked` event (the window loop, `tasks.takePicked`).
        if (clicked and w.tree.attrOf(h, "picks") != null) tasks.chooseFiles(h, n.gen);
    }

    /// `window`, `column`, `row`, `flow`, `stack`, `grid` (and unknown tags, as a
    /// column). A container with a `click` or `hover` handler or state props checks
    /// for a click, hover and press AFTER its children (innermost wins); its state
    /// style is last frame's (hover, press, focus within).
    pub fn walkContainer(w: *Walker, h: u32, ctx: Ctx) void {
        const n = w.node(h);
        const s = &n.style;
        w.w3.defer_blend = true;
        var o = w.options(h, ctx);
        w.w3.defer_blend = false;
        // A window is laid out by Taffy unless `layout: dvui` (or BOINK_LAYOUT=dvui; deprecated).
        const prev_css = if (n.kind == .window) place.enterWindow(w, h) else w.place.css;
        defer w.place.css = prev_css;
        const pm = place.container(w, h, ctx);
        if (n.kind == .window) {
            o.expand = .both;
            o.gravity_x = null;
            o.gravity_y = null;
        }
        const st = stateOf(s, n.flags.hovered, n.flags.focused, n.flags.pressed, n.flags.disabled, ctx.tokens);
        applyState(&o, st, ctx.tokens, n.kind);
        // Widgets 3: `transition` from what was drawn to this state's colors.
        widgets3.blendOptions(w, h, &o);
        const clickable = w.tree.handlerOf(h, "click") != null;
        const tracked = clickable or hasStates(s) or w.tree.handlerOf(h, "hover") != null or w.styler.tracksHover(h);
        // CSS M1: `flex-direction` (a row styled as a column, and back).
        const dir: dvui.enums.Direction = if (s.flex_dir) |fd| (if (fd == .row) .horizontal else .vertical) else if (n.kind == .row) .horizontal else .vertical;
        var cc = childCtx(n, ctx, dir, st.fg);
        if (s.transition > 0) if (o.color_text) |ct| {
            cc.fg = ct.toColor();
        };
        // Widgets 3: a flow with justify End, Between or Evenly lays out its lines itself.
        const flow_lines = n.kind == .flow and (s.justify == .end or s.justify == .between or s.justify == .evenly);
        var cw: union(enum) { box: dvui.BoxWidget, flex: dvui.FlexBoxWidget, over: dvui.OverlayWidget } = undefined;
        var wd: *dvui.WidgetData = undefined;
        const mark: place.RootMark = if (pm == .root) place.beginRoot(w, h, &o) else .{};
        if (pm != .dvui) {
            // Children at their rects: a plain box for every kind.
            cw = .{ .box = undefined };
            cw.box.init(@src(), .{ .dir = dir }, o);
            cw.box.drawBackground();
            wd = cw.box.data();
            if (pm == .root) place.layoutRoot(w, h, wd);
        } else switch (n.kind) {
            .flow => if (flow_lines) {
                // Widgets 3: lines measured by the host (`widgets3.flowJustify`).
                cw = .{ .box = undefined };
                cw.box.init(@src(), .{ .dir = .vertical }, o);
                cw.box.drawBackground();
                wd = cw.box.data();
                cc.dir = .horizontal;
            } else {
                // DVUI's flex box places lines at the start or the center.
                cw = .{ .flex = undefined };
                cw.flex.init(@src(), .{
                    .justify_content = if (s.justify == .center) .center else .start,
                    .border_collapse = .{ .x = -s.gap, .y = -s.gap },
                }, o);
                cw.flex.drawBackground();
                wd = cw.flex.data();
                cc.parent = .flow;
                cc.dir = .horizontal;
            },
            .stack => {
                cw = .{ .over = undefined };
                cw.over.init(@src(), o);
                cw.over.drawBackground();
                wd = cw.over.data();
                cc.parent = .stack;
            },
            else => {
                cw = .{ .box = undefined };
                cw.box.init(@src(), .{ .dir = dir, .equal_space = s.equal and n.kind != .grid }, o);
                cw.box.drawBackground();
                wd = cw.box.data();
            },
        }
        const saved = w.saw_focus;
        w.saw_focus = false;
        if (pm != .dvui) place.walkKids(w, h, cc) else switch (n.kind) {
            .flow => if (flow_lines) widgets3.flowJustify(w, h, cc) else w.walkPlain(h, cc),
            .stack => w.walkPlain(h, cc),
            .grid => if (s.col_sizes != null or s.justify == .center or s.justify == .end) widgets.gridCols(w, h, cc) else w.walkGrid(h, cc),
            else => w.walkSeq(h, cc),
        }
        if (pm == .root) place.endRoot(w, h, mark, wd);
        const within = w.saw_focus;
        w.saw_focus = saved or within;
        const nn = w.node(h);
        if (tracked) {
            var hovered = false;
            // EV8: a click of the mouse or a finger is `pointer.node`'s (after this node, with
            // the clicks around a value widget inside); DVUI's click here is a key's (Space or
            // Enter on the focused container).
            if (dvui.clickedEx(wd, .{ .hovered = &hovered, .hover_cursor = if (clickable) .hand else null })) |ev| {
                if (ev == .key and clickable) pointer.keyClick(w, h, wd.borderRectScale().r);
            }
            const pressed = dvui.captured(wd.id);
            if (hovered != nn.flags.hovered and pointer.hover(w, h, hovered)) {
                nn.flags.hovered = hovered;
                w.styler.hoverChanged(h); // CSS M2: `group-hover:`
                dvui.refresh(null, @src(), wd.id);
            }
            if (pressed != nn.flags.pressed) {
                nn.flags.pressed = pressed;
                dvui.refresh(null, @src(), wd.id);
            }
        }
        if (within != nn.flags.focused) {
            nn.flags.focused = within;
            if (hasStates(s)) dvui.refresh(null, @src(), wd.id);
        }
        switch (cw) {
            .box => |*b| b.deinit(),
            .flex => |*f| f.deinit(),
            .over => |*v| v.deinit(),
        }
    }

    /// The children of a flow or a stack: no gap margins (a flow's gap is DVUI's).
    fn walkPlain(w: *Walker, h: u32, cc: Ctx) void {
        var c = w.node(h).first;
        while (c != NONE) : (c = w.node(c).next) w.walkNode(c, cc);
    }

    /// The gap margin of child `k` of `n` drawn children on axis `dir`. In an equal
    /// box (or a grid row) every child gets a share of the gaps, `k/n` before and
    /// `(n-1-k)/n` after, so that equal slots give equal content sizes.
    fn gapMargin(k: usize, n: usize, gap: f32, dir: dvui.enums.Direction, equal: bool) dvui.Rect {
        if (gap == 0 or n == 0) return .{};
        const kf: f32 = @floatFromInt(k);
        const nf: f32 = @floatFromInt(n);
        const before: f32 = if (equal) gap * kf / nf else if (k > 0) gap else 0;
        const after: f32 = if (equal) gap * (nf - 1 - kf) / nf else 0;
        return if (dir == .vertical) .{ .y = before, .h = after } else .{ .x = before, .w = after };
    }

    fn justifySpacer(dir: dvui.enums.Direction, slot: usize) void {
        _ = dvui.spacer(@src(), .{ .name = "Justify", .id_extra = slot, .margin = .{}, .expand = if (dir == .vertical) .vertical else .horizontal });
    }

    /// The children of a column or row (or a button, a scroll): gap margins, and
    /// `justify` as expanding spacers around them (none when a child fills the main
    /// axis or the box is `equal`).
    pub fn walkSeq(w: *Walker, h: u32, cc: Ctx) void {
        if (cull.walkSeqHook(w, h, cc)) return;
        const s = &w.node(h).style;
        const dir = cc.dir;
        var count: usize = 0;
        var fills = false;
        var c = w.node(h).first;
        while (c != NONE) : (c = w.node(c).next) {
            const k = w.node(c);
            if (!drawn(k.kind) or k.style.css_display_none) continue;
            count += 1;
            if ((if (dir == .vertical) k.style.height else k.style.width) == .fill) fills = true;
        }
        const equal = s.equal and w.node(h).kind != .grid;
        const j: props.Justify = if (fills or equal or count == 0) .start else s.justify;
        var slot: usize = 0;
        if (j == .center or j == .end or j == .evenly) {
            justifySpacer(dir, slot);
            slot += 1;
        }
        var k: usize = 0;
        c = w.node(h).first;
        while (c != NONE) : (c = w.node(c).next) {
            if (!drawn(w.node(c).kind) or w.node(c).style.css_display_none) {
                w.walkNode(c, cc);
                continue;
            }
            if (k > 0 and (j == .between or j == .evenly)) {
                justifySpacer(dir, slot);
                slot += 1;
            }
            var c2 = cc;
            c2.margin = gapMargin(k, count, s.gap, dir, equal);
            w.walkNode(c, c2);
            k += 1;
        }
        if (j == .center or j == .evenly) justifySpacer(dir, slot);
    }

    /// A grid: rows of `cols` equal cells (horizontal `equal_space` boxes); the gap
    /// between rows and between cells; the last row padded with empty cells so the
    /// columns line up.
    fn walkGrid(w: *Walker, h: u32, cc: Ctx) void {
        const s = &w.node(h).style;
        const cols: usize = @max(1, s.cols);
        var kids: std.ArrayList(u32) = .empty;
        const a = w.arena.allocator();
        var c = w.node(h).first;
        while (c != NONE) : (c = w.node(c).next) {
            if (drawn(w.node(c).kind) and !w.node(c).style.css_display_none) kids.append(a, c) catch oom() else w.walkNode(c, cc);
        }
        var cell = cc;
        cell.dir = .horizontal;
        const rows = (kids.items.len + cols - 1) / cols;
        for (0..rows) |r| {
            var row: dvui.BoxWidget = undefined;
            row.init(@src(), .{ .dir = .horizontal, .equal_space = true }, .{
                .name = "GridRow",
                .id_extra = r,
                .expand = .horizontal,
                .margin = if (r > 0) .{ .y = s.gap } else .{},
            });
            for (0..cols) |k| {
                const i = r * cols + k;
                var c2 = cell;
                c2.margin = gapMargin(k, cols, s.gap, .horizontal, true);
                if (i < kids.items.len) w.walkNode(kids.items[i], c2) else _ = dvui.spacer(@src(), .{ .name = "GridCell", .id_extra = k, .margin = c2.margin });
            }
            row.deinit();
        }
    }

    fn walkEntry(w: *Walker, h: u32, ctx: Ctx) void {
        const n = w.node(h);
        var o = w.options(h, ctx);
        // An entry draws its background in `init`: `focused:` from last frame's focus.
        if (n.flags.focused and !ownDisabled(n)) applyState(&o, stateOf(&n.style, false, true, false, false, ctx.tokens), ctx.tokens, n.kind);
        if (n.flags.disabled) o.tab_index = 0;
        const multi = n.kind == .text_area;
        const src = @src();
        // Read before `init`, which has not drawn this frame yet.
        const entry_id = dvui.parentGet().extendId(src, o.idExtra());
        const layout = dvui.dataGetPtrDefault(null, entry_id, "_boink_layout", EntryLayout, .{});
        const layout_now = EntryLayout{ .font = o.fontGet(), .padding = o.paddingGet(), .long = n.edit.items.len > cached_from_bytes };
        const same_layout = layout.long and std.meta.eql(layout.*, layout_now) and !specMutant("dvui-entry-uncached");
        layout.* = layout_now;
        w.stats.cached_entries += @intFromBool(same_layout);
        var te: dvui.TextEntryWidget = undefined;
        te.init(src, .{
            // No limit: DVUI's default of 10000 bytes cuts a longer value, and the next edit
            // sends the cut text to the app. `clampEntry` applies `maxlength`.
            .text = .{ .array_list = .{ .backing = &n.edit, .allocator = w.tree.gpa, .limit = std.math.maxInt(usize) } },
            .placeholder = n.style.placeholder,
            .password_char = if (n.style.password) "\u{2022}" else null,
            .multiline = multi,
            .break_lines = multi and (n.style.wrap != .clip or specMutant("dvui-entry-wraps")),
            .cache_layout = same_layout,
        }, o);
        // Forms: the invalid flag for screen readers (AccessKit, in the window host).
        if (comptime dvui.accesskit_enabled) if (n.style.invalid) if (te.data().accesskit_node()) |ak| dvui.AccessKit.nodeSetInvalid(ak, dvui.AccessKit.Invalid.ak_true);
        // Batch 2A, the IME guard: while composing (a preedit text is selected in the
        // entry) no value splice and no `input`; the commit sends one `input`.
        if (widgets.composing(te.data().id)) |c| n.flags.composing = c;
        if (n.flags.value_dirty and !n.flags.composing) {
            n.flags.value_dirty = false;
            if (syncValue(&te, n.value.items)) w.stats.splices += 1;
        }
        // Batch 3B: suggestions (`suggest_of`) in DVUI's suggestion menu: it takes the
        // entry's events (arrows, Enter on a choice); a choice sets the text.
        const sugs = n.style.suggest orelse "";
        var chosen: ?[]const u8 = null;
        if (sugs.len > 0 and !multi) {
            const sug = dvui.suggestion(&te, .{ .open_on_focus = false });
            te.draw();
            if (sug.dropped()) {
                var it = std.mem.splitScalar(u8, sugs, '\n');
                while (it.next()) |entry| {
                    if (sug.addChoiceLabel(entry)) {
                        te.textSet(entry, false);
                        chosen = w.arena.allocator().dupe(u8, entry) catch oom();
                    }
                }
            }
            sug.deinit();
        } else {
            te.processEvents();
            if (te.text_changed and n.style.max_len > 0) clampEntry(&te, n.style.max_len);
            te.draw();
        }
        const changed = te.text_changed or chosen != null;
        const enter = te.enter_pressed and !multi and chosen == null;
        te.deinit();
        // A disabled entry still shows its text; the user's edits are not sent (and the
        // buffer goes back to the cell's value).
        if (n.flags.disabled) {
            if (changed) {
                w.stats.disabled += 1;
                n.flags.value_dirty = true;
            }
            return;
        }
        if (changed and !n.flags.composing) w.push(h, "input", n.edit.items);
        if (chosen) |c| if (w.tree.handlerOf(h, "suggest") != null) w.push(h, "suggest", c);
        // Enter submits the input; an input with no `submit` handler submits its form.
        if (enter) w.push(w.submitTarget(h), "submit", "");
    }

    /// A `code_editor` in an app that did not ask for the editor's code: what to add, in its place.
    fn noEditor(w: *Walker, h: u32, ctx: Ctx) void {
        const say = "<code_editor>: add `editor: {}` to `main = App.{ ... }`";
        if (!told_no_editor) w.tree.check("{s}", .{say});
        told_no_editor = true;
        w.drawText(h, say, ctx);
    }

    /// The node that Enter in entry `h` submits: `h` with its own handler, else the `form`
    /// around it that has one, else `h`.
    pub fn submitTarget(w: *Walker, h: u32) u32 {
        if (w.tree.handlerOf(h, "submit") != null) return h;
        const f = w.tree.formOf(h);
        return if (f != NONE and w.tree.handlerOf(f, "submit") != null) f else h;
    }

    // ------------------------------------------------------------ dispatch

    /// Run the records of the last walk (and the synthetic results) through the engine
    /// `E`, in order. Returns the number of records that ran. The caller asks DVUI for
    /// one more frame when it is not 0 (the new tree is drawn by the next walk).
    pub fn ranOn(w: *const Walker, h: u32, event: []const u8) bool {
        for (w.ran.items) |x| if (x[0] == h and std.mem.eql(u8, x[1], event)) return true;
        return false;
    }

    pub fn dispatchQueued(w: *Walker, comptime E: type) usize {
        const a = w.arena.allocator();
        for (w.synthetic.items) |s| {
            defer w.gpa.free(s.data);
            if (!w.node(s.node).live) continue;
            const hd = w.tree.handlerOf(s.node, s.event) orelse continue;
            const id = w.tree.attrOf(s.node, "id");
            const line = std.fmt.allocPrint(a, "{s} {s}{s}{s}{s}{s}", .{
                s.event,                         w.tree.tagOf(s.node),
                if (id != null) "#" else "",     id orelse "",
                if (s.data.len > 0) " " else "", s.data,
            }) catch oom();
            w.queue.append(w.gpa, .{ .node = s.node, .block = hd.block, .handler = hd.index, .event = s.event, .data = a.dupe(u8, s.data) catch oom(), .line = line }) catch oom();
        }
        w.synthetic.clearRetainingCapacity();
        for (w.pending_subs.items) |r| {
            var c = r;
            c.data = a.dupe(u8, r.data) catch oom();
            c.line = a.dupe(u8, r.line) catch oom();
            w.gpa.free(r.data);
            w.gpa.free(r.line);
            w.queue.append(w.gpa, c) catch oom();
        }
        w.pending_subs.clearRetainingCapacity();
        var ran: usize = 0;
        for (w.queue.items) |r| {
            if (if (r.sub) E.fire(r.block, r.handler, r.data) else E.dispatch(r.block, r.handler, r.data)) {
                ran += 1;
                w.stats.dispatched += 1;
                w.calls += E.Core.STAT_CALLS;
                w.ran.append(w.gpa, .{ r.node, r.event }) catch oom();
                w.log.print(w.gpa, "{s}\n", .{r.line}) catch oom();
            } else {
                w.stats.dropped += 1;
                w.log.print(w.gpa, "{s} (dropped)\n", .{r.line}) catch oom();
            }
        }
        w.queue.clearRetainingCapacity();
        // DV3: the Back and Forward gestures of the frame (`widgets.zig` `navGestures`).
        const gestures = navhost.takeGestures();
        defer navhost.freeGestures(gestures);
        for (gestures) |n| {
            if (!E.navGo(n)) continue;
            ran += 1;
            w.calls += E.Core.STAT_CALLS;
            w.log.print(w.gpa, "nav go {d}\n", .{n}) catch oom();
        }
        return ran + w.dispatchLazy(E);
    }

    /// WN6: what the walk asked of the lazy eaches (`cull.zig`): the finds of `scroll_to!`
    /// (a goal), the pins, the range moves, then the range events. Each is a call of the engine
    /// with no model write (the events' handlers write). Returns how many ran.
    fn dispatchLazy(w: *Walker, comptime E: type) usize {
        var n: usize = 0;
        for (w.lazy_finds.items) |f| {
            defer w.gpa.free(f.key);
            E.Core.STAT_CALLS = 0;
            const p = E.lazyFind(f.block, f.slot, f.key) orelse continue;
            w.calls += E.Core.STAT_CALLS;
            cull.setGoal(w, f.list, p, @fromBackingInt(@intCast(f.how)));
            n += 1;
        }
        w.lazy_finds.clearRetainingCapacity();
        for (w.lazy_pins.items) |m| {
            E.Core.STAT_CALLS = 0;
            E.lazyPin(m.block, m.slot, m.row);
            w.calls += E.Core.STAT_CALLS;
            n += 1;
        }
        w.lazy_pins.clearRetainingCapacity();
        for (w.lazy_moves.items) |m| {
            E.Core.STAT_CALLS = 0;
            E.lazyRange(m.block, m.slot, m.start, m.end, m.view);
            w.calls += E.Core.STAT_CALLS;
            n += 1;
        }
        w.lazy_moves.clearRetainingCapacity();
        // The handlers of the range events may write the model, which refreshes the lists.
        for (w.lazy_fires.items) |f| {
            defer w.gpa.free(f.data);
            E.Core.STAT_CALLS = 0;
            if (E.fire(f.block, f.index, f.data)) {
                w.calls += E.Core.STAT_CALLS;
                w.stats.dispatched += 1;
                n += 1;
            }
        }
        w.lazy_fires.clearRetainingCapacity();
        return n;
    }
};

/// The walk of a `code_editor`, set by `roc_editor` (hosted.zig): null in an app whose `main` has no `editor` field.
pub var editor: ?*const fn (*Walker, u32, Ctx) void = null;

/// A volatile read: LLVM sees that only one function is ever stored in `editor`, and would
/// call it by name here, which links it into every app.
fn linkedEditor() @TypeOf(editor) {
    return @as(*const volatile @TypeOf(editor), &editor).*;
}
var told_no_editor = false;

/// What the layout of a text entry depends on besides its text and width, which DVUI follows itself.
const EntryLayout = struct { font: dvui.Font = .{}, padding: dvui.Rect = .{}, long: bool = false };
/// An entry with more text than this keeps its layout between frames (`cache_layout`), so a frame
/// lays out the visible lines and the edit, not the whole text.
const cached_from_bytes = 4096;

/// Forms (`maxlength`): an entry over `max` characters after the user's edit loses the
/// characters past the limit before its caret (the text just typed or pasted), as a browser does.
pub fn clampEntry(te: *dvui.TextEntryWidget, max: u32) void {
    if (maxlengthIgnored()) return;
    const text = te.textGet();
    const count = std.unicode.utf8CountCodepoints(text) catch return;
    if (count <= max) return;
    var extra = count - max;
    const sel = te.textLayout.selectionGet(text.len);
    var start = sel.cursor;
    while (extra > 0 and start > 0) : (extra -= 1) start = dvui.findUtf8Start(text, start - 1);
    var end = sel.cursor;
    // The caret at the start (a paste before the text): the cut is after it.
    while (extra > 0 and end < text.len) : (extra -= 1) end += std.unicode.utf8ByteSequenceLength(text[end]) catch 1;
    te.textLayout.selection.start = start;
    te.textLayout.selection.end = end;
    te.textLayout.selection.cursor = start;
    te.textTyped("", false);
}

/// Test-only host mutants of the spec hosts (`BOINK_SPEC_MUTANT`): `dvui-invalid-undrawn` draws
/// no error border, `dvui-maxlength-ignored` takes any length, `dvui-blur-unsent` sends no
/// `blur`, `dvui-focus-ignored` drops the focus requests (`widgets.zig`).
const spec_host = @hasDecl(@import("root"), "spec_steps");

pub fn specMutant(name: []const u8) bool {
    if (!spec_host) return false;
    return std.mem.eql(u8, std.mem.span(std.c.getenv("BOINK_SPEC_MUTANT") orelse ""), name);
}

fn invalidUndrawn() bool {
    return specMutant("dvui-invalid-undrawn");
}

fn maxlengthIgnored() bool {
    return specMutant("dvui-maxlength-ignored");
}

/// Text entry sync (DESIGN.md 6.11): make the entry's buffer equal `want` without
/// moving the caret needlessly. Keep the common prefix `p` and suffix `s`, replace the
/// middle, map the old caret and selection (an index `<= p` stays, `>= len - s` shifts
/// by the change, inside goes to the end of the replacement). The splice is not user
/// input: `text_changed` is cleared, so it is never echoed as an `input` event. True
/// when the buffer changed.
pub fn syncValue(te: *dvui.TextEntryWidget, want: []const u8) bool {
    const have = te.textGet();
    if (std.mem.eql(u8, have, want)) return false;
    var p: usize = 0;
    const lim = @min(have.len, want.len);
    while (p < lim and have[p] == want[p]) p += 1;
    var s: usize = 0;
    while (s < lim - p and have[have.len - 1 - s] == want[want.len - 1 - s]) s += 1;
    // Keep UTF-8 boundaries.
    p = dvui.findUtf8Start(want, p);
    while (s > 0 and (want[want.len - s] & 0xC0) == 0x80) s -= 1;
    const old_len = have.len;
    const sel = te.textLayout.selection;
    const old_cursor = @min(sel.cursor, old_len);
    const old_start = @min(sel.start, old_len);
    const old_end = @min(sel.end, old_len);
    const mid = want[p .. want.len - s];
    const delta: i64 = @as(i64, @intCast(want.len)) - @as(i64, @intCast(old_len));
    te.textLayout.selection.start = p;
    te.textLayout.selection.end = old_len - s;
    te.textLayout.selection.cursor = p;
    te.textTyped(mid, false);
    const ss_from = old_len - s;
    const mid_end = p + mid.len;
    const map = struct {
        fn f(i: usize, pp: usize, from: usize, d: i64, end: usize) usize {
            if (i <= pp) return i;
            if (i >= from) return @intCast(@as(i64, @intCast(i)) + d);
            return end;
        }
    }.f;
    te.textLayout.selection.cursor = map(old_cursor, p, ss_from, delta, mid_end);
    te.textLayout.selection.start = map(old_start, p, ss_from, delta, mid_end);
    te.textLayout.selection.end = map(old_end, p, ss_from, delta, mid_end);
    te.textLayout.scroll_to_cursor_next_frame = false;
    te.text_changed = false;
    return true;
}
