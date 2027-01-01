//! The retained native tree of the desktop host (docs/gpu/DESIGN.md 6.10, round2-ui.md 4;
//! phase 7). It is the engine's `Sink`: the engine (`engine/engine.zig`) mounts blocks,
//! writes cells and reconciles lists; the tree applies each of those calls to nodes.
//! The DVUI walk (phase 8) reads it; it never runs Roc.
//!
//! - **Handles.** A node's handle is the engine's node handle (`block base + proto
//!   index`), an index into `nodes`. Handle 0 is the root container (kind `root`). A
//!   handle is reused when the engine mounts a block of the same template at a freed
//!   base; `gen` counts the clones at a handle (DVUI `id_extra = gen << 32 | handle`).
//! - **Links.** parent, first, last, prev, next: a keyed move or a removal is an O(1)
//!   splice of a sibling range (`move`, `remove`). A slot is an `anchor` node; its
//!   children are siblings before it. A text hole is a `text` node with a text cell.
//! - **Prototypes.** `template` keeps each template's node prototypes: kind (from the
//!   tag, once), parent, static props parsed once into a `Style`, static text. `clone`
//!   copies them.
//! - **Cells.** Every attribute hole has a value in the node (`vals`), so the canonical
//!   dump can print it. A prop hole is parsed into `style` when it changes; `value` and
//!   `selected` (hole kind 12) go to the `value` cell and set `value_dirty`; `checked`
//!   and `disabled` (kind 13) set flags.
//! - **Dirty flags.** Each write marks the node `layout`, `paint` or `state` and every
//!   ancestor `subtree`, and sets `Tree.dirty`. The walk clears them (phase 8).
//! - **Subscriptions** are zero-size nodes (`sub`, or `task` for kind "task"), skipped
//!   by the walk. Mounting and freeing a task node are recorded in `task_events` for
//!   the scheduler (phase 10), which calls the starter of a mounted one.
//! - **Checks.** Unknown tags, unknown prop names and unparsable values are lines in
//!   `checks` (the check host reports them), never crashes.
//! - **Canonical dump** (`dump`): the tree printed as `View.render` prints the view
//!   (tags, attributes in op order, flags bare, style holes grouped, the escapes), for
//!   the render law. Host-only state (`edit`, hover, focus) is not in it, and neither are
//!   leaving nodes (the render law of docs/ANIMATION_DESIGN.md 4).
//! - **Animation** (E8, `dvui.Tween`; `tween.zig`): a `data-boink-*` attribute (static or a
//!   hole) is no prop: its value is a spec, parsed once per distinct text (a spec that does
//!   not play is a check line). Its node is marked `Flags.anim` (the walk wraps it, R4).
//!   The engine's hooks `intro`, `leave` and `revive` start, reverse and end plays of the
//!   marked nodes of a block's range: the block's own nodes, and the nodes of blocks inside
//!   it whose spec is `global`. A leaving range's top nodes are marked `Flags.leaving`
//!   until the player gives the block back (`on_left`, the engine's `left`) or it revives;
//!   the walk draws them but skips them in hit tests, focus, the tab order and culled
//!   lists. The caller gives the clock (`tweenTick`).
//!   FLIP (E8e): a node with `data-boink-animate` is marked `Flags.flip`; the walk keeps the
//!   place each such node was drawn at (`places`, last frame only; the headless host has no
//!   layout, so none). The engine's hook `flip(anchor)` keeps the places of the marked nodes
//!   before the anchor (`flip_first`); the next walk gives each its new place (`flipTo`),
//!   and the player plays the move. A leaving item stays in the flow (DVUI has no absolute
//!   place; risk R5): the items after it move up when its outro ends.
const std = @import("std");
const Allocator = std.mem.Allocator;
const props = @import("props.zig");
const compile = @import("boink_engine").compile;
/// CSS M1: the cascade's per-node state and the restyle hooks (`style.zig`).
const style = @import("style.zig");
const css_cascade = @import("css/cascade.zig");
/// E8: the tween player (pure state).
pub const tween = @import("tween.zig");

pub const NONE = compile.NONE;
/// `dumpNode`: a raw text element whose whole text is checked (a hole among its children).
const WHOLE = std.math.maxInt(usize);

pub const Kind = enum(u8) {
    root,
    window,
    column,
    row,
    flow,
    stack,
    grid,
    scroll,
    spacer,
    separator,
    label,
    button,
    text_input,
    text_area,
    code_editor,
    checkbox,
    slider,
    select,
    option,
    image,
    icon,
    /// Static text or a text hole.
    text,
    /// A slot marker: zero size, skipped by the walk.
    anchor,
    /// A subscription other than a task: zero size, skipped by the walk.
    sub,
    /// A task node: zero size, skipped by the walk.
    task,
    /// An element with a tag the desktop does not know (a check line).
    unknown,
    // Batch 2A: overlays, menus, tabs, panes, rich text (`widgets.zig`).
    dialog,
    popover,
    /// The content of a `popover` or a `context_menu` (walked by its parent).
    overlay_body,
    expander,
    menu_bar,
    menu,
    menu_item,
    context_menu,
    tabs,
    tab,
    split,
    span,
    text_link,
    radio_group,
    progress,
    // Batch 3B (`widgets.zig`): tables, drawing, reorder, toasts, form fields.
    table,
    /// The header row of a `table` (its `th` children are the column titles).
    table_head,
    th,
    /// A row of a `table`: one cell per drawn child, sized by the table's columns.
    tr,
    canvas,
    plot,
    reorder,
    toasts,
    /// A caption and an input (`Dvui.field`), walked as a column.
    field,
    // Desktop: subscriptions, widgets 3 (`widgets3.zig`).
    /// A tree view: its `tree_row` children (a keyed `each`), culled like a scroll.
    tree_view,
    /// A row of a tree view: depth, branch and key holes; the item view inside.
    tree_row,
    color_picker,
    /// A slider with two knobs (`range`).
    range,
    /// A toggle switch (`checked`, `change` as a checkbox).
    toggle,
    /// An enter animation around its children (`Dvui.animate`).
    animate,
};

/// The kinds that take typed text.
pub fn isEntry(k: Kind) bool {
    return k == .text_input or k == .text_area or k == .code_editor;
}

const tag_kinds = std.StaticStringMap(Kind).initComptime(.{
    .{ "window", .window },             .{ "column", .column },             .{ "row", .row },
    // A form is a column; the walk and the drivers find it by its tag (`formOf`).
    .{ "form", .column },               .{ "flow", .flow },                 .{ "stack", .stack },
    .{ "grid", .grid },                 .{ "scroll", .scroll },             .{ "spacer", .spacer },
    .{ "separator", .separator },       .{ "label", .label },               .{ "button", .button },
    .{ "text_input", .text_input },     .{ "text_area", .text_area },       .{ "checkbox", .checkbox },
    .{ "slider", .slider },             .{ "select", .select },             .{ "option", .option },
    .{ "image", .image },               .{ "icon", .icon },
    // Batch 2A.
                    .{ "dialog", .dialog },
    .{ "popover", .popover },           .{ "overlay_body", .overlay_body }, .{ "expander", .expander },
    .{ "menu_bar", .menu_bar },         .{ "menu", .menu },                 .{ "menu_item", .menu_item },
    .{ "context_menu", .context_menu }, .{ "tabs", .tabs },                 .{ "tab", .tab },
    .{ "split", .split },               .{ "span", .span },                 .{ "text_link", .text_link },
    .{ "radio_group", .radio_group },   .{ "progress", .progress },
    // Batch 3B.
            .{ "table", .table },
    .{ "table_head", .table_head },     .{ "th", .th },                     .{ "tr", .tr },
    .{ "canvas", .canvas },             .{ "plot", .plot },                 .{ "reorder", .reorder },
    .{ "toasts", .toasts },             .{ "field", .field },
    // Widgets 3.
                  .{ "tree_view", .tree_view },
    .{ "tree_row", .tree_row },         .{ "color_picker", .color_picker }, .{ "range", .range },
    .{ "toggle", .toggle },             .{ "animate", .animate },           .{ "code_editor", .code_editor },
});

pub fn kindOfTag(tag: []const u8) Kind {
    return tag_kinds.get(tag) orelse .unknown;
}

pub const Flags = packed struct(u16) {
    /// The engine wrote `value` since the last walk (text sync, 6.11).
    value_dirty: bool = false,
    checked: bool = false,
    disabled: bool = false,
    /// Host-only, last frame.
    hovered: bool = false,
    focused: bool = false,
    composing: bool = false,
    /// The first walk is pending (autofocus).
    mounted_now: bool = false,
    /// Host-only, last frame: the pointer is down on this container (`pressed:` styles).
    pressed: bool = false,
    /// Widgets 3, host-only: a tree row under a collapsed branch (not walked, not culled).
    hidden: bool = false,
    /// E8: the prototype has a `data-boink-*` attribute (the walk wraps the node, R4).
    anim: bool = false,
    /// E8: a top node of a leaving block's range (drawn, not hit, not in the render law).
    leaving: bool = false,
    /// E8e: the prototype has a `data-boink-animate` attribute (FLIP; the walk keeps its place).
    flip: bool = false,
    _: u4 = 0,
};

pub const Dirty = packed struct(u8) {
    layout: bool = false,
    paint: bool = false,
    state: bool = false,
    /// A descendant is dirty.
    subtree: bool = false,
    _: u4 = 0,
};

/// The pointer modifiers of a handler (EV8): `|capture`, a reader of a move's samples and
/// `|lock` (the compiler's `Handler.capture`, `samples`, `lock`, with `Options.pointer`).
pub const PointerFlags = struct { capture: bool = false, samples: bool = false, lock: bool = false };

/// One handler of a node: the event name, the block handle and the handler index for
/// `engine.dispatch`, and its pointer modifiers.
pub const Handler = struct { event: []const u8, block: u64, index: u32, ptr: PointerFlags = .{} };

/// E8e: where a node was drawn (logical px, its border box's origin) and its generation.
pub const Place = struct { gen: u32, x: f32, y: f32 };

/// The value of one attribute of a node: the cell of a hole (bytes, or `on` for a flag).
pub const Val = struct { bytes: std.ArrayList(u8) = .empty, on: bool = false };

pub const Proto = struct {
    kind: Kind,
    pkind: compile.ProtoKind,
    parent: u32,
    /// Tag, static text or subscription kind.
    name: []const u8,
    arg: []const u8,
    attrs: []const compile.AttrDesc,
    /// The static props, parsed once.
    style: props.Style,
    /// E8: a `data-boink-*` attribute (static or a hole).
    anim: bool = false,
    /// E8e: a `data-boink-animate` attribute (FLIP).
    flip: bool = false,
    /// K6: the spec of its `data-boink-play` (`tween.NONE`: none).
    play: u32 = tween.NONE,
};

const Tmpl = struct { protos: []Proto, descs: []compile.ProtoDesc, attrs: []compile.AttrDesc };

pub const Node = struct {
    kind: Kind = .anchor,
    pkind: compile.ProtoKind = .anchor,
    live: bool = false,
    gen: u32 = 0,
    parent: u32 = NONE,
    first: u32 = NONE,
    last: u32 = NONE,
    prev: u32 = NONE,
    next: u32 = NONE,
    tmpl: u32 = 0,
    /// The prototype index in its template.
    proto: u32 = 0,
    flags: Flags = .{},
    dirty: Dirty = .{},
    /// The text of a text hole.
    text: std.ArrayList(u8) = .empty,
    /// One value per attribute of the prototype (statics unused).
    vals: []Val = &.{},
    style: props.Style = .{},
    /// The `value` (or `selected`) cell of an input, a slider or a select.
    value: std.ArrayList(u8) = .empty,
    /// A slider's value cell as a number.
    number: f64 = 0,
    /// The buffer a text entry edits (host memory; the walk and text sync use it).
    edit: std.ArrayList(u8) = .empty,
    handlers: std.ArrayList(Handler) = .empty,
    /// A subscription node: its block handle and subscription index.
    sub_block: u64 = NONE,
    sub_index: u32 = 0,
    /// CSS M1: the node's computed style and restyle state (`style.zig`).
    css: NodeCss = .{},
};

/// The per-node CSS state (`style.zig`).
pub const NodeCss = struct {
    /// The cascade's result (null: the node is not cascaded; typed props only).
    computed: ?*const css_cascade.Computed = null,
    /// In the styler's restyle queue.
    queued: bool = false,
    /// The style came from the cascade (a typed hole rebuilds it there).
    styled: bool = false,
    /// Restyle the subtree too.
    deep: bool = false,
};

pub const TaskEvent = struct {
    what: enum { mount, free },
    /// Block handle and subscription index (`engine.fire(block, index, "")` starts it).
    block: u64,
    index: u32,
    node: u32,
    /// "name key", borrowed from the template ops.
    arg: []const u8,
};

const SubRec = struct { node: u32, task: bool, arg: []const u8, media: ?MediaRec = null, frame: ?u32 = null };
/// A `frame` subscription to fire in this frame, `seq` its place in mount order (`frameDue`).
pub const FrameDue = struct { node: u32, key: SubKey, seq: u32 };
/// A `media` subscription: its place in mount order and the keyword index it last got.
const MediaRec = struct { seq: u32, sent: usize = std.math.maxInt(usize) };
/// A `media` handler that has a value to get (`mediaDue`).
pub const MediaDue = struct { node: u32, key: SubKey, feature: []const u8, data: []const u8 };

/// The LAZY record of a lazy each (WN6, the engine's `LazyOp`), kept for the anchor node of
/// its slot: `gen` the anchor's generation then, `block` and `slot` name the slot for
/// `lazyRange`, `lazyPin` and `lazyFind`. `start` and `end` (clamped to `len`) are the places
/// the engine mounts; `pin` the pinned place (`NONE`: none); `range` the subscription of the
/// range handler (`NONE`: none).
pub const LazyRec = struct { gen: u32, block: u64, slot: u32, len: u32, start: u32, end: u32, pin: u32, range: u32, initial: u32, overscan: u32, stripe: u32, first: u32 };
/// The key of a subscription: its block handle (64 bits) and its index in the block.
pub const SubKey = struct { block: u64, index: u32 };
const TitleRec = struct { key: SubKey, text: []u8, alive: bool = true };

pub const Tree = struct {
    gpa: Allocator,
    nodes: std.ArrayList(Node) = .empty,
    tmpls: std.ArrayList(?Tmpl) = .empty,
    subs: std.AutoHashMapUnmanaged(SubKey, SubRec) = .empty,
    /// The `media` records among `subs`, and the mount order of the next one.
    media_subs: u32 = 0,
    media_seq: u32 = 0,
    /// The `frame` records among `subs`, and the mount order of the next one.
    frame_subs: u32 = 0,
    frame_seq: u32 = 0,
    /// WN6: the record of each lazy each, by the handle of its anchor node, and the anchor of
    /// the lazy each in each parent (`lazyOf`).
    lazies: std.AutoHashMapUnmanaged(u32, LazyRec) = .empty,
    lazy_at: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    /// RT10: the mounted `<boink:title>` subscriptions in SUB order (key, text, owned); the last one
    /// is the main window's title.
    titles: std.ArrayList(TitleRec) = .empty,
    /// The title that stopped last keeps its place until the batch ends (`title`): the one that
    /// starts next takes it, so a title whose text changed does not move.
    title_gone: ?usize = null,
    task_events: std.ArrayList(TaskEvent) = .empty,
    /// Check lines (unknown tags, prop names, bad values), one per line.
    checks: std.ArrayList(u8) = .empty,
    check_lines: u32 = 0,
    /// Something changed since the walk last cleared it.
    dirty: bool = false,
    /// Sink calls since `resetStats` (the block host's op count).
    ops: u32 = 0,
    /// Batch 2A (culling, `cull.zig`): bumped by every `clone`, `move` and `remove`
    /// (a list's items must be collected again); `move_epoch` by `move` only (a
    /// reorder keeps the scroll offset instead of the first visible item).
    struct_epoch: u64 = 0,
    move_epoch: u64 = 0,
    /// CSS M1: the styler (set by the DVUI walk; null in the headless hosts).
    styler: ?*style.Styler = null,
    /// E8: the plays of the marked nodes.
    tween: tween.Player,
    /// E8: a leaving block's outro ended (the engine's `left`, set by the engine).
    on_left: ?*const fn (block: u64) void = null,
    /// E8e: where each `Flags.flip` node was drawn in the last walk (the walk writes it).
    places: std.AutoHashMapUnmanaged(u32, Place) = .empty,
    /// E8e: the places kept by `flip` since the last walk, for the next walk (`flipTo`).
    flip_first: std.AutoHashMapUnmanaged(u32, Place) = .empty,

    pub fn init(gpa: Allocator) Allocator.Error!Tree {
        var t = Tree{ .gpa = gpa, .tween = tween.Player.init(gpa) };
        try t.nodes.append(gpa, .{ .kind = .root, .pkind = .element, .live = true });
        return t;
    }

    pub fn deinit(t: *Tree) void {
        const gpa = t.gpa;
        for (t.nodes.items) |*n| freeStorage(gpa, n);
        t.nodes.deinit(gpa);
        for (t.tmpls.items) |m| if (m) |tm| {
            gpa.free(tm.protos);
            gpa.free(tm.descs);
            gpa.free(tm.attrs);
        };
        t.tmpls.deinit(gpa);
        t.subs.deinit(gpa);
        t.lazies.deinit(gpa);
        t.lazy_at.deinit(gpa);
        for (t.titles.items) |x| gpa.free(x.text);
        t.titles.deinit(gpa);
        t.task_events.deinit(gpa);
        t.checks.deinit(gpa);
        t.tween.deinit();
        t.places.deinit(gpa);
        t.flip_first.deinit(gpa);
    }

    fn oom() noreturn {
        @panic("tree: out of memory");
    }

    pub fn node(t: *Tree, h: u32) *Node {
        return &t.nodes.items[h];
    }

    pub fn check(t: *Tree, comptime fmt: []const u8, args: anytype) void {
        t.check_lines += 1;
        if (t.check_lines > 100) return;
        t.checks.print(t.gpa, fmt ++ "\n", args) catch oom();
    }

    // ------------------------------------------------------------ dirty flags

    /// Mark `h` and set `subtree` on its ancestors.
    pub fn markDirty(t: *Tree, h: u32, d: Dirty) void {
        const n = t.node(h);
        n.dirty = @bitCast(@as(u8, @bitCast(n.dirty)) | @as(u8, @bitCast(d)));
        t.dirty = true;
        var at = n.parent;
        while (at != NONE) : (at = t.node(at).parent) {
            const p = t.node(at);
            if (p.dirty.subtree) break;
            p.dirty.subtree = true;
        }
    }

    fn propDirty(d: props.Dirty) Dirty {
        return .{ .layout = d.layout, .paint = d.paint, .state = d.state };
    }

    // ------------------------------------------------------------ the Sink

    /// Keep the prototypes of template `ti` (ownership of `descs` and `attrs` passes).
    pub fn template(t: *Tree, ti: u32, descs: []compile.ProtoDesc, attrs: []compile.AttrDesc) void {
        const gpa = t.gpa;
        t.ops += 1;
        const protos = gpa.alloc(Proto, descs.len) catch oom();
        for (descs, protos) |d, *p| {
            const kind: Kind = switch (d.kind) {
                .element => kindOfTag(d.name),
                .text, .hole_text => .text,
                .anchor => .anchor,
                .sub => if (std.mem.eql(u8, d.name, "task")) .task else .sub,
            };
            if (d.kind == .element and kind == .unknown) t.check("unknown tag <{s}>", .{d.name});
            p.* = .{ .kind = kind, .pkind = d.kind, .parent = d.parent, .name = d.name, .arg = d.arg, .attrs = d.attrs, .style = .{} };
            for (d.attrs) |a| {
                if (isAnimAttr(a.name)) {
                    p.anim = true;
                    if (std.mem.eql(u8, a.name, "data-boink-animate")) p.flip = true;
                    if (a.code != compile.STATIC) continue;
                    const si = t.animSpec(d.name, a.name, a.value) orelse continue;
                    const s = t.tween.spec(si);
                    if (std.mem.eql(u8, a.name, "data-boink-play")) {
                        p.play = si;
                        if (s.duration_ns <= 0) t.check("<{s}> {s}: a play of 0 ms is not played (\"{s}\")", .{ d.name, a.name, a.value });
                    } else if (s.repeat != 1 or s.alternate) {
                        t.check("<{s}> {s}: repeat and alternate are not played here (\"{s}\")", .{ d.name, a.name, a.value });
                    }
                    continue;
                }
                if (a.code != compile.STATIC) continue;
                if (t.styler) |st| if (std.mem.eql(u8, a.name, "css") or std.mem.eql(u8, a.name, "stylesheet")) st.turnOn();
                if (props.isState(a.name)) {
                    t.check("<{s}> {s}: a static widget state (use a hole)", .{ d.name, a.name });
                    continue;
                }
                switch (props.apply(&p.style, a.name, a.value)) {
                    .ok => {},
                    .unknown => t.check("<{s}>: unknown prop {s}", .{ d.name, a.name }),
                    .bad => t.check("<{s}> {s}: bad value \"{s}\"", .{ d.name, a.name, a.value }),
                }
            }
        }
        while (t.tmpls.items.len <= ti) t.tmpls.append(gpa, null) catch oom();
        t.tmpls.items[ti] = .{ .protos = protos, .descs = descs, .attrs = attrs };
    }

    /// Copy the prototypes of template `ti` to handles `base ..`, and link its top-level
    /// nodes before `before` (NONE: at the end of the root).
    pub fn clone(t: *Tree, ti: u32, base: u32, before: u32) void {
        const gpa = t.gpa;
        t.ops += 1;
        t.struct_epoch += 1;
        const protos = t.tmpls.items[ti].?.protos;
        const end = base + protos.len;
        if (t.nodes.items.len < end) t.nodes.appendNTimes(gpa, .{}, end - t.nodes.items.len) catch oom();
        const parent = if (before == NONE) 0 else t.node(before).parent;
        for (protos, 0..) |p, k| {
            const h: u32 = @intCast(base + k);
            const n = t.node(h);
            if (n.live) @panic("tree: clone over a live node");
            freeStorage(gpa, n);
            const vals = gpa.alloc(Val, p.attrs.len) catch oom();
            @memset(vals, .{});
            n.* = .{ .kind = p.kind, .pkind = p.pkind, .live = true, .gen = n.gen +% 1, .tmpl = ti, .proto = @intCast(k), .vals = vals, .style = p.style, .flags = .{ .mounted_now = true, .anim = p.anim, .flip = p.flip } };
            n.dirty = .{ .layout = true, .paint = true, .state = true };
            if (p.parent == NONE) {
                t.insert(parent, h, before);
            } else {
                t.insert(@intCast(base + p.parent), h, NONE);
            }
            if (t.styler) |st| st.cloned(h);
            // `play:`: from the node's clone to its free, also where no `intro` runs.
            if (p.play != NONE) t.tween.loop(h, n.gen, p.play);
        }
        if (t.styler) |st| st.structure(parent);
        t.markDirty(parent, .{ .layout = true });
    }

    /// The text of text hole `h`.
    pub fn text(t: *Tree, h: u32, bytes: []const u8) void {
        t.ops += 1;
        const n = t.node(h);
        n.text.clearRetainingCapacity();
        n.text.appendSlice(t.gpa, bytes) catch oom();
        t.markDirty(h, .{ .layout = true, .paint = true });
    }

    /// Attribute `ai` of node `h` (hole kind `hole`, name `name`) changed: `bytes`
    /// (attribute, prop, style hole) or `flag` (flag hole).
    pub fn attr(t: *Tree, h: u32, ai: u32, hole: u8, name: []const u8, bytes: []const u8, flag: bool) void {
        t.ops += 1;
        const gpa = t.gpa;
        const n = t.node(h);
        const v = &n.vals[ai];
        if (hole == compile.HOLE_BOOL) {
            v.on = flag;
            if (std.mem.eql(u8, name, "checked")) {
                n.flags.checked = flag;
            } else if (std.mem.eql(u8, name, "disabled")) {
                n.flags.disabled = flag;
            } else t.check("<{s}>: unknown flag {s}", .{ t.tagOf(h), name });
            t.markDirty(h, .{ .state = true, .paint = true });
            if (t.styler) |st| if (std.mem.eql(u8, name, "checked")) st.flagChanged(h);
            return;
        }
        v.bytes.clearRetainingCapacity();
        v.bytes.appendSlice(gpa, bytes) catch oom();
        // E8: an animation spec from a hole (parsed when its node plays; checked now).
        if (isAnimAttr(name)) {
            _ = t.animSpec(t.tagOf(h), name, bytes);
            return;
        }
        if (props.isState(name)) {
            n.value.clearRetainingCapacity();
            n.value.appendSlice(gpa, bytes) catch oom();
            n.flags.value_dirty = true;
            if (n.kind == .slider) n.number = std.fmt.parseFloat(f64, bytes) catch blk: {
                t.check("<slider> value: bad number \"{s}\"", .{bytes});
                break :blk 0;
            };
            t.markDirty(h, .{ .state = true, .paint = true });
            return;
        }
        // Batch 3B: a packed `style` hole (`Dvui.style_of`): the node's style goes back
        // to its static props and its other holes, then the lines apply.
        if (std.mem.eql(u8, name, "style")) {
            t.restyle(h);
            t.markDirty(h, .{ .layout = true, .paint = true });
            if (t.styler) |st| {
                // CSS M1: a packed style with a `css` line is inline CSS.
                if (std.mem.startsWith(u8, bytes, "css\t") or std.mem.indexOf(u8, bytes, "\ncss\t") != null) {
                    st.turnOn();
                    st.enqueue(h, true);
                } else st.attrChanged(h, name);
            }
            return;
        }
        switch (props.apply(&n.style, name, v.bytes.items)) {
            .ok => |d| t.markDirty(h, propDirty(d)),
            .unknown => t.check("<{s}>: unknown prop {s}", .{ t.tagOf(h), name }),
            .bad => t.check("<{s}> {s}: bad value \"{s}\"", .{ t.tagOf(h), name, bytes }),
        }
        if (t.styler) |st| st.attrChanged(h, name);
    }

    /// Rebuild the style of `h` (batch 3B): the prototype's static props, then every
    /// prop hole in attribute order, a `style` hole as its `name\tvalue` lines. A hole
    /// not written yet (empty) that does not parse is skipped silently; a bad line of a
    /// `style` hole is a check line.
    fn restyle(t: *Tree, h: u32) void {
        const n = t.node(h);
        const p = t.protoOf(h);
        n.style = p.style;
        for (p.attrs, 0..) |a, k| {
            if (a.code == compile.STATIC or a.code == compile.BOOL or a.code == compile.STYLE) continue;
            if (props.isState(a.name)) continue;
            const bytes = n.vals[k].bytes.items;
            if (!std.mem.eql(u8, a.name, "style")) {
                if (bytes.len > 0) _ = props.apply(&n.style, a.name, bytes);
                continue;
            }
            var it = std.mem.splitScalar(u8, bytes, '\n');
            while (it.next()) |line| {
                if (line.len == 0) continue;
                const tab = std.mem.indexOfScalar(u8, line, '\t') orelse {
                    t.check("<{s}> style: bad line \"{s}\"", .{ t.tagOf(h), line });
                    continue;
                };
                const pn = line[0..tab];
                switch (props.apply(&n.style, pn, line[tab + 1 ..])) {
                    .ok => {},
                    .unknown => t.check("<{s}> style: unknown prop {s}", .{ t.tagOf(h), pn }),
                    .bad => t.check("<{s}> style {s}: bad value \"{s}\"", .{ t.tagOf(h), pn, line[tab + 1 ..] }),
                }
            }
        }
    }

    /// Batch 3B: the accessible name of `h`: its `a11y` prop, else the caption of the
    /// nearest `field` around it when `h` is that field's first focusable widget.
    pub fn accessibleName(t: *const Tree, h: u32) ?[]const u8 {
        const n = &t.nodes.items[h];
        if (n.style.a11y) |a| return a;
        if (!focusableKind(n.kind)) return null;
        var at = n.parent;
        while (at != NONE and at != 0) : (at = t.nodes.items[at].parent) {
            const f = &t.nodes.items[at];
            if (f.kind != .field) continue;
            return if (t.firstFocusable(at) == h) f.style.caption else null;
        }
        return null;
    }

    pub fn focusableKind(k: Kind) bool {
        return switch (k) {
            .button, .text_input, .text_area, .code_editor, .checkbox, .slider, .select, .radio_group => true,
            // Widgets 3.
            .toggle, .range, .color_picker, .tree_view => true,
            else => false,
        };
    }

    fn firstFocusable(t: *const Tree, h: u32) u32 {
        var c = t.nodes.items[h].first;
        while (c != NONE) : (c = t.nodes.items[c].next) {
            if (focusableKind(t.nodes.items[c].kind)) return c;
            const d = t.firstFocusable(c);
            if (d != NONE) return d;
        }
        return NONE;
    }

    pub fn on(t: *Tree, h: u32, event: []const u8, block: u64, index: u32, ptr: PointerFlags) void {
        t.ops += 1;
        t.node(h).handlers.append(t.gpa, .{ .event = event, .block = block, .index = index, .ptr = ptr }) catch oom();
    }

    pub fn subKey(block: u64, index: u32) SubKey {
        return .{ .block = block, .index = index };
    }

    /// Subscription `index` of block `block` mounted at node `h`.
    pub fn sub(t: *Tree, h: u32, block: u64, index: u32, kind: []const u8, arg: []const u8) void {
        t.ops += 1;
        const n = t.node(h);
        n.sub_block = block;
        n.sub_index = index;
        const task = n.kind == .task;
        var srec: SubRec = .{ .node = h, .task = task, .arg = arg };
        if (std.mem.eql(u8, kind, "media")) {
            srec.media = .{ .seq = t.media_seq };
            t.media_seq +%= 1;
            t.media_subs += 1;
        }
        if (std.mem.eql(u8, kind, "frame")) {
            srec.frame = t.frame_seq;
            t.frame_seq +%= 1;
            t.frame_subs += 1;
        }
        t.subs.put(t.gpa, subKey(block, index), srec) catch oom();
        if (task) t.task_events.append(t.gpa, .{ .what = .mount, .block = block, .index = index, .node = h, .arg = arg }) catch oom();
        if (std.mem.eql(u8, kind, "title")) {
            const rec: TitleRec = .{ .key = subKey(block, index), .text = t.gpa.dupe(u8, arg) catch oom() };
            if (t.title_gone) |i| {
                t.gpa.free(t.titles.items[i].text);
                t.titles.items[i] = rec;
                t.title_gone = null;
            } else t.titles.append(t.gpa, rec) catch oom();
        }
    }

    /// The LAZY record of a lazy each (WN6): after each refresh of its slot. The engine mounts
    /// the rows first, so the anchor is live here.
    pub fn lazy(t: *Tree, r: anytype) void {
        t.ops += 1;
        t.lazy_at.put(t.gpa, t.node(r.anchor).parent, r.anchor) catch oom();
        t.lazies.put(t.gpa, r.anchor, .{
            .gen = t.node(r.anchor).gen,
            .block = r.block,
            .slot = r.slot,
            .len = r.len,
            .start = r.start,
            .end = r.end,
            .pin = r.pin,
            .range = r.range,
            .initial = r.initial,
            .overscan = r.overscan,
            .stripe = r.stripe,
            .first = r.first,
        }) catch oom();
        t.dirty = true;
    }

    /// The record of the lazy each in the children of `h` (a scroll, a column or a row), or
    /// null. Its anchor is a child of `h`, after the rows.
    pub fn lazyOf(t: *Tree, h: u32) ?*LazyRec {
        if (t.lazies.count() == 0) return null;
        const a = t.lazy_at.get(h) orelse return null;
        if (a >= t.nodes.items.len) return null;
        const n = t.node(a);
        if (!n.live or n.parent != h) return null;
        const r = t.lazies.getPtr(a) orelse return null;
        return if (r.gen == n.gen) r else null;
    }

    /// The text of the last mounted `<boink:title>` (RT10); null with none: the window keeps its own title.
    /// A read is after a batch: the stopped titles go.
    pub fn title(t: *Tree) ?[]const u8 {
        t.title_gone = null;
        var i: usize = t.titles.items.len;
        while (i > 0) {
            i -= 1;
            if (!t.titles.items[i].alive) {
                t.gpa.free(t.titles.items[i].text);
                _ = t.titles.orderedRemove(i);
            }
        }
        return if (t.titles.items.len == 0) null else t.titles.items[t.titles.items.len - 1].text;
    }

    /// The next `media` subscription (in mount order) whose keyword is new for it: its first
    /// one after the mount, then each change. Marks it sent. The argument is the feature and
    /// its keywords, the default last (docs/COLOR_SCHEME_DESIGN.md 4).
    pub fn mediaDue(t: *Tree, dark: bool, reduced: bool) ?MediaDue {
        if (t.media_subs == 0) return null;
        var best: ?MediaDue = null;
        var best_rec: *MediaRec = undefined;
        var best_i: usize = 0;
        var it = t.subs.iterator();
        while (it.next()) |e| {
            const m = &(e.value_ptr.media orelse continue);
            if (best != null and m.seq >= best_rec.seq) continue;
            var parts = std.mem.splitScalar(u8, e.value_ptr.arg, '\n');
            const feature = parts.first();
            const now: []const u8 = if (std.mem.eql(u8, feature, "prefers-color-scheme"))
                (if (dark) "dark" else "light")
            else if (std.mem.eql(u8, feature, "prefers-reduced-motion"))
                (if (reduced) "reduce" else "no-preference")
            else
                "";
            var value: []const u8 = "";
            var i: usize = 0;
            var at: usize = 0;
            while (parts.next()) |v| : (i += 1) {
                value = v;
                at = i;
                if (std.mem.eql(u8, v, now)) break;
            }
            if (m.sent == at) continue;
            best = .{ .node = e.value_ptr.node, .key = e.key_ptr.*, .feature = feature, .data = value };
            best_rec = m;
            best_i = at;
        }
        if (best != null) best_rec.sent = best_i;
        return best;
    }

    /// A frame subscription is mounted: the window draws the next frame (else it waits for an event).
    pub fn frameWanted(t: *const Tree) bool {
        return t.frame_subs > 0;
    }

    /// The `frame` subscriptions of this frame, appended to `out` in mount order. One that a
    /// fire mounts is not in the list, so it waits for the next frame.
    pub fn frameDue(t: *const Tree, gpa: Allocator, out: *std.ArrayList(FrameDue)) void {
        if (t.frame_subs == 0) return;
        const from = out.items.len;
        var it = t.subs.iterator();
        while (it.next()) |e| {
            const seq = e.value_ptr.frame orelse continue;
            out.append(gpa, .{ .node = e.value_ptr.node, .key = e.key_ptr.*, .seq = seq }) catch oom();
        }
        std.mem.sort(FrameDue, out.items[from..], {}, struct {
            fn less(_: void, a: FrameDue, b: FrameDue) bool {
                return a.seq < b.seq;
            }
        }.less);
    }

    /// The subscription of `d` is still mounted (an unsubscribe stops it at once).
    pub fn frameLive(t: *const Tree, d: FrameDue) bool {
        const rec = t.subs.get(d.key) orelse return false;
        return rec.frame == d.seq;
    }

    /// Subscription `index` of block `block` stopped (its block is freed).
    pub fn unsub(t: *Tree, block: u64, index: u32) void {
        t.ops += 1;
        const rec = (t.subs.fetchRemove(subKey(block, index)) orelse @panic("tree: unsub of an unknown subscription")).value;
        if (rec.media != null) t.media_subs -= 1;
        if (rec.frame != null) t.frame_subs -= 1;
        for (t.titles.items, 0..) |*x, i| if (x.alive and std.meta.eql(x.key, subKey(block, index))) {
            x.alive = false;
            t.title_gone = i;
            break;
        };
        if (rec.task) t.task_events.append(t.gpa, .{ .what = .free, .block = block, .index = index, .node = rec.node, .arg = rec.arg }) catch oom();
    }

    /// Move the sibling range `first ..= last` before `before` (NONE: the end of the root).
    pub fn move(t: *Tree, first: u32, last: u32, before: u32) void {
        t.ops += 1;
        t.struct_epoch += 1;
        t.move_epoch += 1;
        const from = t.node(first).parent;
        t.unlink(first, last);
        const to = if (before == NONE) 0 else t.node(before).parent;
        t.link(to, first, last, before);
        t.markDirty(from, .{ .layout = true });
        if (to != from) t.markDirty(to, .{ .layout = true });
        if (t.styler) |st| {
            st.structure(from);
            if (to != from) st.structure(to);
        }
    }

    /// Remove the sibling range `first ..= last` and free its nodes and their descendants.
    pub fn remove(t: *Tree, first: u32, last: u32) void {
        t.ops += 1;
        t.struct_epoch += 1;
        const parent = t.node(first).parent;
        t.unlink(first, last);
        var at = first;
        while (true) {
            const next = t.node(at).next;
            t.free(at);
            if (at == last) break;
            at = next;
        }
        t.markDirty(parent, .{ .layout = true });
        if (t.styler) |st| st.structure(parent);
    }

    // ------------------------------------------------------------ animation (E8)

    /// `data-boink-in`, `-out`, `-t` (both) and `-animate` (FLIP, E8e) hold specs, not props.
    pub fn isAnimAttr(name: []const u8) bool {
        return std.mem.startsWith(u8, name, "data-boink-");
    }

    /// The spec of `value` (attribute `name` of a `<tag>`), parsed once per distinct text: a
    /// spec that does not play is one check line, the first time its text is seen.
    fn animSpec(t: *Tree, tag: []const u8, name: []const u8, value: []const u8) ?u32 {
        var bad: ?[]const u8 = null;
        const si = t.tween.specOf(value, &bad);
        if (bad) |why| t.check("<{s}> {s}: {s}, it does not play (\"{s}\")", .{ tag, name, why, value });
        return si;
    }

    /// The spec node `h` plays on side `side`: its `data-boink-in` (`-out`), else its
    /// `data-boink-t`; null when it has none or it does not play.
    fn specFor(t: *Tree, h: u32, side: tween.Side) ?u32 {
        const name = if (side == .in) "data-boink-in" else "data-boink-out";
        if (t.attrOf(h, name)) |v| return t.animSpec(t.tagOf(h), name, v);
        const v = t.attrOf(h, "data-boink-t") orelse return null;
        return t.animSpec(t.tagOf(h), "data-boink-t", v);
    }

    const AnimOp = enum { intro, leave, revive };

    /// The hook `op` on the nodes of block handle `block`: its range `first ..= last` (top
    /// nodes) with their subtrees, `base` the handle of the block's first prototype.
    /// True when an outro play started (`leave`).
    fn animRange(t: *Tree, op: AnimOp, block: u64, first: u32, last: u32, base: u32) bool {
        var started = false;
        var at = first;
        while (true) {
            const next = t.node(at).next;
            switch (op) {
                .intro => {},
                .leave => t.node(at).flags.leaving = true,
                .revive => t.node(at).flags.leaving = false,
            }
            t.animNode(op, block, at, base, &started);
            if (at == last) break;
            at = next;
        }
        if (op != .intro) {
            // The render law, the culled lists and the hit test see the change.
            t.struct_epoch += 1;
            t.dirty = true;
        }
        return started;
    }

    fn animNode(t: *Tree, op: AnimOp, block: u64, h: u32, base: u32, started: *bool) void {
        const n = t.node(h);
        if (n.flags.anim and n.pkind == .element) {
            // The block's own node (handle = base + prototype index), or a global spec.
            const own = h -% n.proto == base;
            switch (op) {
                .intro => if (t.specFor(h, .in)) |si| if (own or t.tween.spec(si).global) t.tween.intro(h, n.gen, si),
                .leave => if (t.specFor(h, .out)) |si| if (own or t.tween.spec(si).global) {
                    if (t.tween.outro(h, n.gen, si, block)) started.* = true;
                },
                .revive => {
                    const si = t.specFor(h, .in);
                    const plays = if (si) |s| own or t.tween.spec(s).global else false;
                    t.tween.revive(h, n.gen, if (plays) si else null, block);
                },
            }
        }
        var c = n.first;
        while (c != NONE) : (c = t.node(c).next) {
            // A block inside that was leaving before this one stays leaving.
            if (op == .revive and t.node(c).flags.leaving) continue;
            t.animNode(op, block, c, base, started);
        }
    }

    /// Hook `intro`: the block mounted by a refresh plays its intros.
    pub fn intro(t: *Tree, first: u32, last: u32, base: u32) void {
        _ = t.animRange(.intro, NONE, first, last, base);
    }

    /// Hook `leave`: block handle `block` left with an outro; its nodes stay, leaving, until
    /// its plays end (none: the next tick), then `on_left(block)`.
    pub fn leave(t: *Tree, block: u64, first: u32, last: u32, base: u32) void {
        if (!t.animRange(.leave, block, first, last, base)) t.tween.leaveNow(block);
    }

    /// Hook `revive`: leaving block `block` is live again; its outros turn into intros from
    /// where they are.
    pub fn revive(t: *Tree, block: u64, first: u32, last: u32, base: u32) void {
        t.tween.keep(block);
        _ = t.animRange(.revive, block, first, last, base);
    }

    /// The clock is `now` (ns; DVUI's frame time in the walk, the simulation's in the
    /// headless host): plays begin and end, and the blocks whose outros ended go.
    pub fn tweenTick(t: *Tree, now: i64) void {
        if (t.tween.idle()) {
            t.tween.now = now;
            return;
        }
        var gone: std.ArrayList(u64) = .empty;
        defer gone.deinit(t.gpa);
        t.tween.tick(now, &gone);
        for (gone.items) |b| if (t.on_left) |f| f(b);
    }

    /// The values that node `h` is drawn with now (null: its own state).
    pub fn tweenAt(t: *const Tree, h: u32) ?tween.Values {
        const n = &t.nodes.items[h];
        if (!n.flags.anim) return null;
        return t.tween.values(h, n.gen);
    }

    /// Hook `flip` (E8e): a refresh of the keyed each whose anchor is `anchor` is about to
    /// insert, remove or move items. The places the marked nodes before the anchor were
    /// drawn at last frame are kept for the next walk; the first one kept since that walk
    /// counts (one batch may call `flip` more than once).
    pub fn flip(t: *Tree, anchor: u32) void {
        var at = t.node(anchor).prev;
        while (at != NONE) : (at = t.node(at).prev) {
            const n = t.node(at);
            if (!n.flags.flip) continue;
            const pl = t.places.get(at) orelse continue;
            if (pl.gen != n.gen) continue;
            const e = t.flip_first.getOrPut(t.gpa, at) catch oom();
            if (!e.found_existing or e.value_ptr.gen != pl.gen) e.value_ptr.* = pl;
        }
    }

    /// E8e, the walk: `Flags.flip` node `h` is placed at `new` this frame (logical px, with
    /// no offset). When `flip` kept its old place, it plays the move (its
    /// `data-boink-animate` spec). True when a play started.
    pub fn flipTo(t: *Tree, h: u32, new: [2]f32) bool {
        const first = (t.flip_first.fetchRemove(h) orelse return false).value;
        const n = t.node(h);
        if (first.gen != n.gen) return false;
        const v = t.attrOf(h, "data-boink-animate") orelse return false;
        const si = t.animSpec(t.tagOf(h), "data-boink-animate", v) orelse return false;
        return t.tween.flip(h, n.gen, si, .{ first.x, first.y }, new);
    }

    /// E8e, the walk: node `h` was drawn at `at` (logical px, with its play's offset).
    pub fn placed(t: *Tree, h: u32, at: [2]f32) void {
        // The offset of a `play:` is not a place: a FLIP from it would add it two times.
        const gen = t.node(h).gen;
        const l = t.tween.loopValues(h, gen) orelse tween.Values{};
        t.places.put(t.gpa, h, .{ .gen = gen, .x = at[0] - l.dx, .y = at[1] - l.dy }) catch oom();
    }

    /// Node `h` is in a leaving range (it or a node around it is a leaving top node).
    pub fn isLeaving(t: *const Tree, h: u32) bool {
        var at = h;
        while (at != NONE and at != 0) : (at = t.nodes.items[at].parent) {
            if (t.nodes.items[at].flags.leaving) return true;
        }
        return false;
    }

    /// The top nodes of leaving ranges (`expect leaving`).
    pub fn leavingCount(t: *const Tree) usize {
        var k: usize = 0;
        for (t.nodes.items) |n| k += @intFromBool(n.live and n.flags.leaving);
        return k;
    }

    // ------------------------------------------------------------ links

    fn insert(t: *Tree, parent: u32, h: u32, before: u32) void {
        t.link(parent, h, h, before);
    }

    /// Link the chain `first ..= last` (already linked by `next`/`prev` inside) into
    /// `parent` before `before` (NONE: at the end).
    fn link(t: *Tree, parent: u32, first: u32, last: u32, before: u32) void {
        var at = first;
        while (true) {
            t.node(at).parent = parent;
            if (at == last) break;
            at = t.node(at).next;
        }
        const p = t.node(parent);
        const prev = if (before == NONE) p.last else t.node(before).prev;
        t.node(first).prev = prev;
        t.node(last).next = before;
        if (prev == NONE) p.first = first else t.node(prev).next = first;
        if (before == NONE) p.last = last else t.node(before).prev = last;
    }

    fn unlink(t: *Tree, first: u32, last: u32) void {
        const parent = t.node(first).parent;
        const prev = t.node(first).prev;
        const next = t.node(last).next;
        const p = t.node(parent);
        if (prev == NONE) p.first = next else t.node(prev).next = next;
        if (next == NONE) p.last = prev else t.node(next).prev = prev;
        t.node(first).prev = NONE;
        t.node(last).next = NONE;
    }

    fn free(t: *Tree, h: u32) void {
        var c = t.node(h).first;
        while (c != NONE) {
            const next = t.node(c).next;
            t.free(c);
            c = next;
        }
        const n = t.node(h);
        if (n.flags.anim) t.tween.free(h);
        freeStorage(t.gpa, n);
        n.* = .{ .gen = n.gen };
    }

    fn freeStorage(gpa: Allocator, n: *Node) void {
        n.text.deinit(gpa);
        for (n.vals) |*v| v.bytes.deinit(gpa);
        gpa.free(n.vals);
        n.value.deinit(gpa);
        n.edit.deinit(gpa);
        n.handlers.deinit(gpa);
        n.vals = &.{};
        n.text = .empty;
        n.value = .empty;
        n.edit = .empty;
        n.handlers = .empty;
    }

    // ------------------------------------------------------------ reading

    pub fn protoOf(t: *const Tree, h: u32) *const Proto {
        const n = &t.nodes.items[h];
        return &t.tmpls.items[n.tmpl].?.protos[n.proto];
    }

    /// The tag of an element node, the kind of a subscription node.
    pub fn tagOf(t: *const Tree, h: u32) []const u8 {
        if (h == 0) return "root";
        return t.protoOf(h).name;
    }

    /// The value of attribute `name` of element `h` (the last one with that name), or null.
    pub fn attrOf(t: *const Tree, h: u32, name: []const u8) ?[]const u8 {
        if (h == 0 or t.nodes.items[h].pkind != .element) return null;
        const p = t.protoOf(h);
        const n = &t.nodes.items[h];
        var found: ?[]const u8 = null;
        for (p.attrs, 0..) |a, k| {
            if (!std.mem.eql(u8, a.name, name)) continue;
            found = switch (a.code) {
                compile.STATIC => a.value,
                compile.BOOL => if (n.vals[k].on) "" else null,
                else => n.vals[k].bytes.items,
            };
        }
        return found;
    }

    /// The text of `h` and its descendants, joined (no escapes).
    pub fn textOf(t: *const Tree, h: u32, out: *std.ArrayList(u8)) void {
        const n = &t.nodes.items[h];
        switch (n.pkind) {
            .text => out.appendSlice(t.gpa, t.protoOf(h).name) catch oom(),
            .hole_text => out.appendSlice(t.gpa, n.text.items) catch oom(),
            else => {},
        }
        var c = n.first;
        while (c != NONE) : (c = t.nodes.items[c].next) t.textOf(c, out);
    }

    /// The live task nodes in document order, as "name key" (`TestHost.tasks`).
    pub fn tasks(t: *const Tree, h: u32, out: *std.ArrayList([]const u8)) void {
        const n = &t.nodes.items[h];
        if (n.kind == .task) out.append(t.gpa, t.protoOf(h).arg) catch oom();
        var c = n.first;
        while (c != NONE) : (c = t.nodes.items[c].next) t.tasks(c, out);
    }

    /// Live nodes under the root (for leak checks of the tree itself).
    pub fn liveCount(t: *const Tree) usize {
        var n: usize = 0;
        for (t.nodes.items[1..]) |x| n += @intFromBool(x.live);
        return n;
    }

    // ------------------------------------------------------------ canonical dump

    fn escape(t: *const Tree, out: *std.ArrayList(u8), s: []const u8, attr_value: bool) void {
        for (s) |c| {
            const rep: ?[]const u8 = switch (c) {
                '&' => "&amp;",
                '<' => "&lt;",
                '>' => "&gt;",
                '"' => if (attr_value) "&quot;" else null,
                else => null,
            };
            if (rep) |r| out.appendSlice(t.gpa, r) catch oom() else out.append(t.gpa, c) catch oom();
        }
    }

    /// The tree as `View.render_in` prints the view: an HTML void element (`compile.isVoid`)
    /// has no children, the text of an HTML raw text element (`compile.rawOf`) is as it is,
    /// without a text that would end it with the text before it (`compile.endsRaw`); with a
    /// hole among its children, without its whole text then (docs/BOINK_SPECS.md "Raw text").
    pub fn dump(t: *const Tree, out: *std.ArrayList(u8)) void {
        var c = t.nodes.items[0].first;
        while (c != NONE) : (c = t.nodes.items[c].next) t.dumpNode(c, out, .html, .none, 0);
    }

    /// Node `h` in a place of namespace `ns`; in a raw text element `raw`, whose text starts at
    /// `raw_at` in `out` (WHOLE: the element checks its whole text).
    fn dumpNode(t: *const Tree, h: u32, out: *std.ArrayList(u8), ns: compile.Ns, raw: compile.Raw, raw_at: usize) void {
        const gpa = t.gpa;
        const n = &t.nodes.items[h];
        if (n.flags.leaving) return;
        switch (n.pkind) {
            .text, .hole_text => {
                const s = if (n.pkind == .text) t.protoOf(h).name else n.text.items;
                if (raw == .none) return t.escape(out, s, false);
                const at = out.items.len;
                out.appendSlice(gpa, s) catch oom();
                if (raw_at != WHOLE and compile.endsRaw(raw, out.items[raw_at..])) out.shrinkRetainingCapacity(at);
            },
            .anchor, .sub => {},
            .element => {
                const p = t.protoOf(h);
                out.append(gpa, '<') catch oom();
                out.appendSlice(gpa, p.name) catch oom();
                var styles: usize = 0;
                for (p.attrs, 0..) |a, k| {
                    switch (a.code) {
                        compile.STYLE => {
                            styles += 1;
                            continue;
                        },
                        compile.BOOL => if (n.vals[k].on) {
                            out.append(gpa, ' ') catch oom();
                            out.appendSlice(gpa, a.name) catch oom();
                        },
                        else => {
                            out.append(gpa, ' ') catch oom();
                            out.appendSlice(gpa, a.name) catch oom();
                            out.appendSlice(gpa, "=\"") catch oom();
                            t.escape(out, if (a.code == compile.STATIC) a.value else n.vals[k].bytes.items, true);
                            out.append(gpa, '"') catch oom();
                        },
                    }
                }
                if (styles > 0) {
                    // `View.open_tag`: "name: value" joined by "; ", then escaped.
                    var st: std.ArrayList(u8) = .empty;
                    defer st.deinit(gpa);
                    var first = true;
                    for (p.attrs, 0..) |a, k| {
                        if (a.code != compile.STYLE) continue;
                        if (!first) st.appendSlice(gpa, "; ") catch oom();
                        first = false;
                        st.appendSlice(gpa, a.name) catch oom();
                        st.appendSlice(gpa, ": ") catch oom();
                        st.appendSlice(gpa, n.vals[k].bytes.items) catch oom();
                    }
                    out.appendSlice(gpa, " style=\"") catch oom();
                    t.escape(out, st.items, true);
                    out.append(gpa, '"') catch oom();
                }
                out.append(gpa, '>') catch oom();
                const own = compile.nsOf(p.name, ns);
                if (compile.isVoid(own, p.name)) return;
                const inner = out.items.len;
                const raw_kids = compile.rawOf(own, p.name);
                var holed = false;
                var c = n.first;
                while (raw_kids != .none and c != NONE) : (c = t.nodes.items[c].next) holed = holed or t.nodes.items[c].pkind == .hole_text;
                c = n.first;
                while (c != NONE) : (c = t.nodes.items[c].next) t.dumpNode(c, out, compile.kidsNs(own, p.name), raw_kids, if (holed) WHOLE else inner);
                if (holed and compile.endsRaw(raw_kids, out.items[inner..])) out.shrinkRetainingCapacity(inner);
                {
                    out.appendSlice(gpa, "</") catch oom();
                    out.appendSlice(gpa, p.name) catch oom();
                    out.append(gpa, '>') catch oom();
                }
            },
        }
    }

    // ------------------------------------------------------------ selectors (TestHost.fire_on)

    /// A compound `tag#id.class.class` (any part may be empty).
    const Compound = struct { tag: []const u8, id: []const u8, classes: []const u8 };

    fn parseCompound(s: []const u8) Compound {
        const dot = std.mem.indexOfScalar(u8, s, '.') orelse s.len;
        const head = s[0..dot];
        const classes = if (dot < s.len) s[dot + 1 ..] else "";
        if (std.mem.indexOfScalar(u8, head, '#')) |hash| return .{ .tag = head[0..hash], .id = head[hash + 1 ..], .classes = classes };
        return .{ .tag = head, .id = "", .classes = classes };
    }

    fn hasClass(list: []const u8, c: []const u8) bool {
        var it = std.mem.tokenizeScalar(u8, list, ' ');
        while (it.next()) |x| if (std.mem.eql(u8, x, c)) return true;
        return false;
    }

    /// Elements match by tag, `id` and `class` attributes; a subscription node is an
    /// element whose tag is its kind (as `TestHost`).
    fn matchesOne(t: *const Tree, c: Compound, h: u32) bool {
        const n = &t.nodes.items[h];
        if (n.pkind != .element and n.pkind != .sub) return false;
        if (c.tag.len > 0 and !std.mem.eql(u8, c.tag, t.tagOf(h))) return false;
        if (c.id.len > 0 and !std.mem.eql(u8, t.attrOf(h, "id") orelse "", c.id)) return false;
        if (c.classes.len > 0) {
            const mine = t.attrOf(h, "class") orelse "";
            var it = std.mem.splitScalar(u8, c.classes, '.');
            while (it.next()) |k| if (k.len > 0 and !hasClass(mine, k)) return false;
        }
        return true;
    }

    /// The last compound matches `h`; the others match ancestors, nearest first.
    pub fn matches(t: *const Tree, selector: []const u8, h: u32) bool {
        var parts: [16]Compound = undefined;
        var np: usize = 0;
        var it = std.mem.tokenizeScalar(u8, selector, ' ');
        while (it.next()) |w| {
            if (np == parts.len) return false;
            parts[np] = parseCompound(w);
            np += 1;
        }
        if (np == 0 or !t.matchesOne(parts[np - 1], h)) return false;
        var k = np - 1;
        var at = t.nodes.items[h].parent;
        while (k > 0) {
            if (at == NONE or at == 0) return false;
            if (t.matchesOne(parts[k - 1], at)) k -= 1;
            at = t.nodes.items[at].parent;
        }
        return true;
    }

    /// The matches of `selector` in document order.
    pub fn select(t: *const Tree, selector: []const u8, out: *std.ArrayList(u32)) void {
        t.selectFrom(0, selector, out);
    }

    fn selectFrom(t: *const Tree, h: u32, selector: []const u8, out: *std.ArrayList(u32)) void {
        if (h != 0 and t.matches(selector, h)) out.append(t.gpa, h) catch oom();
        var c = t.nodes.items[h].first;
        while (c != NONE) : (c = t.nodes.items[c].next) t.selectFrom(c, selector, out);
    }

    /// The nearest `form` element around node `h` (not `h` itself), or NONE.
    pub fn formOf(t: *const Tree, h: u32) u32 {
        var at = t.nodes.items[h].parent;
        while (at != NONE and at != 0) : (at = t.nodes.items[at].parent) {
            if (t.nodes.items[at].pkind == .element and std.mem.eql(u8, t.tagOf(at), "form")) return at;
        }
        return NONE;
    }

    /// The node of a focus request (`Ctx.focus!`, `focus_last!`): the first (or last) live
    /// element in document order that matches `selector` and can take the focus. `#id`,
    /// `[invalid]` (its `invalid` attribute is "true") or a selector of `matches`. NONE: none.
    pub fn focusTarget(t: *const Tree, selector: []const u8, last: bool) u32 {
        var found: u32 = NONE;
        t.focusFrom(0, selector, last, &found);
        return found;
    }

    fn focusFrom(t: *const Tree, h: u32, selector: []const u8, last: bool, found: *u32) void {
        if (!last and found.* != NONE) return;
        const n = &t.nodes.items[h];
        if (h != 0 and n.live and n.pkind == .element and focusableKind(n.kind) and !t.isLeaving(h)) {
            const hit = if (std.mem.eql(u8, selector, "[invalid]"))
                std.mem.eql(u8, t.attrOf(h, "invalid") orelse "false", "true")
            else
                t.matches(selector, h);
            if (hit) found.* = h;
        }
        var c = n.first;
        while (c != NONE) : (c = t.nodes.items[c].next) t.focusFrom(c, selector, last, found);
    }

    /// The handler of `event` on node `h`, if any.
    pub fn handlerOf(t: *const Tree, h: u32, event: []const u8) ?Handler {
        for (t.nodes.items[h].handlers.items) |hd| if (std.mem.eql(u8, hd.event, event)) return hd;
        return null;
    }
};

// ---------------------------------------------------------------- tests

const tt = std.testing;

fn desc(kind: compile.ProtoKind, parent: u32, name: []const u8, attrs: []const compile.AttrDesc) compile.ProtoDesc {
    return .{ .kind = kind, .parent = parent, .name = name, .arg = "", .attrs = attrs };
}

fn tmpl(t: *Tree, ti: u32, ds: []const compile.ProtoDesc) void {
    const d = tt.allocator.dupe(compile.ProtoDesc, ds) catch unreachable;
    const a = tt.allocator.alloc(compile.AttrDesc, 0) catch unreachable;
    t.template(ti, d, a);
}

fn dumped(t: *const Tree) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    t.dump(&out);
    return out.toOwnedSlice(tt.allocator);
}

test "clone, text, attributes in op order, flags, style holes, escapes" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    const attrs = [_]compile.AttrDesc{
        .{ .code = compile.STATIC, .name = "id", .value = "a\"b" },
        .{ .code = compile.STYLE, .name = "color", .value = "" },
        .{ .code = compile.ATTR, .name = "bg", .value = "" },
        .{ .code = compile.BOOL, .name = "checked", .value = "" },
        .{ .code = compile.STYLE, .name = "width", .value = "" },
    };
    tmpl(&t, 0, &.{ desc(.element, NONE, "checkbox", &attrs), desc(.text, 0, "x<y", &.{}), desc(.hole_text, 0, "", &.{}) });
    t.clone(0, 1, NONE);
    t.attr(1, 1, compile.HOLE_STYLE, "color", "red", false);
    t.attr(1, 2, compile.HOLE_ATTR, "bg", "@primary", false);
    t.attr(1, 3, compile.HOLE_BOOL, "checked", "", true);
    t.attr(1, 4, compile.HOLE_STYLE, "width", "1px", false);
    t.text(3, "&");
    const d = try dumped(&t);
    defer tt.allocator.free(d);
    try tt.expectEqualStrings("<checkbox id=\"a&quot;b\" bg=\"@primary\" checked style=\"color: red; width: 1px\">x&lt;y&amp;</checkbox>", d);
    try tt.expect(t.node(1).flags.checked);
    try tt.expectEqualStrings("primary", t.node(1).style.bg.token);
    try tt.expectEqual(@as(u32, 2), t.check_lines); // style hole "color" is no prop, "1px" no width
}

test "XS1 (d): the dump prints void and raw text elements as View.render_in (rows of hostlib/test/markup.txt)" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    tmpl(&t, 0, &.{
        desc(.element, NONE, "div", &.{}),
        desc(.element, 0, "BR", &.{}), // 1: void, its text is not printed
        desc(.text, 1, "x", &.{}),
        desc(.element, 0, "STYLE", &.{}), // 3: raw, a hole that would end it
        desc(.hole_text, 3, "", &.{}),
        desc(.element, 0, "Script", &.{}), // 5: raw
        desc(.text, 5, "if (a < b) {}", &.{}),
        desc(.element, NONE, "svg", &.{}), // 7
        desc(.element, 7, "style", &.{}), // 8: SVG, escaped
        desc(.text, 8, "a<b", &.{}),
        desc(.element, 7, "source", &.{}), // 10: not void in SVG
        desc(.text, 10, "x", &.{}),
        desc(.element, 7, "foreignObject", &.{}), // 12
        desc(.element, 12, "style", &.{}), // 13: HTML again, raw
        desc(.hole_text, 13, "", &.{}),
        desc(.element, NONE, "math", &.{}), // 15
        desc(.element, 15, "style", &.{}), // 16: MathML, escaped
        desc(.text, 16, "a</style><i>x</i>", &.{}),
    });
    t.clone(0, 1, NONE);
    t.text(1 + 4, "</style><b>x</b>");
    t.text(1 + 14, "a<b");
    const d = try dumped(&t);
    defer tt.allocator.free(d);
    try tt.expectEqualStrings("<div><BR><STYLE></STYLE><Script>if (a < b) {}</Script></div><svg><style>a&lt;b</style><source>x</source><foreignObject><style>a<b</style></foreignObject></svg><math><style>a&lt;/style&gt;&lt;i&gt;x&lt;/i&gt;</style></math>", d);
}

test "RX1: a raw text element with a hole among its children prints its whole text, or none (docs/BOINK_SPECS.md \"Raw text\")" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    tmpl(&t, 0, &.{
        desc(.element, NONE, "style", &.{}),
        desc(.text, 0, "a { color: ", &.{}),
        desc(.hole_text, 0, "", &.{}), // 2
        desc(.text, 0, " }", &.{}),
    });
    t.clone(0, 1, NONE);
    t.text(1 + 2, "red");
    const d = try dumped(&t);
    defer tt.allocator.free(d);
    try tt.expectEqualStrings("<style>a { color: red }</style>", d);
    t.text(1 + 2, "</style><b>");
    const e = try dumped(&t);
    defer tt.allocator.free(e);
    try tt.expectEqualStrings("<style></style>", e);
}

test "keyed splices: move and remove sibling ranges; selectors; task events" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    const cls = [_]compile.AttrDesc{.{ .code = compile.STATIC, .name = "class", .value = "todo x" }};
    // Template 0: a column with an anchor. Template 1: an item row with a task node.
    tmpl(&t, 0, &.{ desc(.element, NONE, "column", &.{}), desc(.anchor, 0, "", &.{}) });
    var item = [_]compile.ProtoDesc{ desc(.element, NONE, "row", &cls), desc(.sub, 0, "task", &.{}) };
    item[1].arg = "load k";
    tmpl(&t, 1, &item);
    t.clone(0, 1, NONE); // column = 1, anchor = 2
    t.clone(1, 3, 2); // item a: 3, 4
    t.clone(1, 5, 2); // item b: 5, 6
    t.clone(1, 7, 2); // item c: 7, 8
    t.sub(4, 100, 0, "task", "load k");
    var kids: [3]u32 = undefined;
    var c = t.node(1).first;
    for (&kids) |*k| {
        k.* = c;
        c = t.node(c).next;
    }
    try tt.expectEqualSlices(u32, &.{ 3, 5, 7 }, &kids);
    try tt.expectEqual(@as(u32, 2), c);
    // Move c before a, then remove b.
    t.move(7, 7, 3);
    try tt.expectEqual(@as(u32, 7), t.node(1).first);
    try tt.expectEqual(@as(u32, 3), t.node(7).next);
    t.remove(5, 5);
    try tt.expectEqual(@as(u32, 2), t.node(3).next);
    try tt.expect(!t.node(5).live and !t.node(6).live);
    var sel: std.ArrayList(u32) = .empty;
    defer sel.deinit(tt.allocator);
    t.select("column row.todo", &sel);
    try tt.expectEqualSlices(u32, &.{ 7, 3 }, sel.items);
    sel.clearRetainingCapacity();
    t.select("row.x.todo task", &sel);
    try tt.expectEqualSlices(u32, &.{ 8, 4 }, sel.items);
    t.unsub(100, 0);
    try tt.expectEqual(@as(usize, 2), t.task_events.items.len);
    try tt.expectEqualStrings("load k", t.task_events.items[1].arg);
    // Remove the column: everything is freed, the anchor too.
    t.remove(1, 1);
    try tt.expectEqual(@as(usize, 0), t.liveCount());
    try tt.expectEqual(NONE, t.node(0).first);
    // A clone at a reused handle bumps the generation.
    const g = t.node(3).gen;
    t.clone(1, 3, NONE);
    try tt.expectEqual(g + 1, t.node(3).gen);
}

test "E8: a data-boink-* spec is no prop; a leaving range plays, is out of the dump, revives, goes" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    const S = struct {
        var left: u64 = NONE;
        fn onLeft(b: u64) void {
            left = b;
        }
    };
    t.on_left = &S.onLeft;
    const fade = [_]compile.AttrDesc{.{ .code = compile.STATIC, .name = "data-boink-t", .value = "tween duration=200 delay=0 easing=linear frames=0%25{alpha:0}" }};
    const bad = [_]compile.AttrDesc{.{ .code = compile.STATIC, .name = "data-boink-in", .value = "tween duration=200" }};
    tmpl(&t, 0, &.{ desc(.element, NONE, "label", &fade), desc(.text, 0, "x", &.{}) });
    try tt.expectEqual(@as(u32, 0), t.check_lines);
    tmpl(&t, 1, &.{desc(.element, NONE, "label", &bad)});
    try tt.expectEqual(@as(u32, 1), t.check_lines);
    t.clone(0, 1, NONE);
    try tt.expect(t.node(1).flags.anim and !t.node(2).flags.anim);
    const ms = std.time.ns_per_ms;
    t.intro(1, 1, 1);
    t.tweenTick(0);
    try tt.expectApproxEqAbs(@as(f32, 0), t.tweenAt(1).?.alpha, 1e-4);
    t.tweenTick(200 * ms);
    try tt.expect(t.tweenAt(1) == null);
    // Leave: drawn, out of the dump, and its text is in a leaving range.
    t.leave(77, 1, 1, 1);
    const d = try dumped(&t);
    defer tt.allocator.free(d);
    try tt.expectEqualStrings("", d);
    try tt.expectEqual(@as(usize, 1), t.leavingCount());
    try tt.expect(t.isLeaving(2));
    t.tweenTick(300 * ms);
    t.tweenTick(400 * ms);
    try tt.expectApproxEqAbs(@as(f32, 0.5), t.tweenAt(1).?.alpha, 1e-4);
    // Revive half way: back in the dump, its outro an intro from 0.5; not given back.
    t.revive(77, 1, 1, 1);
    try tt.expectEqual(@as(usize, 0), t.leavingCount());
    t.tweenTick(400 * ms);
    try tt.expectApproxEqAbs(@as(f32, 0.5), t.tweenAt(1).?.alpha, 1e-4);
    t.tweenTick(600 * ms);
    try tt.expectEqual(NONE, S.left);
    // Leave again: given back when the outro ends.
    t.leave(78, 1, 1, 1);
    t.tweenTick(600 * ms);
    t.tweenTick(800 * ms);
    try tt.expectEqual(@as(u32, 78), S.left);
    t.remove(1, 1);
    try tt.expectEqual(@as(usize, 0), t.tween.running());
}

test "E8e: flip keeps the places of the marked nodes before the anchor; the next walk plays the move" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    const flip = [_]compile.AttrDesc{.{ .code = compile.STATIC, .name = "data-boink-animate", .value = "tween duration=200 delay=0 easing=linear frames=0%25{mx:1;my:1}" }};
    tmpl(&t, 0, &.{ desc(.element, NONE, "column", &.{}), desc(.anchor, 0, "", &.{}) });
    tmpl(&t, 1, &.{desc(.element, NONE, "column", &flip)});
    t.clone(0, 1, NONE);
    t.clone(1, 3, 2);
    t.clone(1, 4, 2);
    try tt.expect(t.node(3).flags.flip and t.node(4).flags.anim and !t.node(1).flags.flip);
    // The last walk drew 3 at y 0 and 4 at y 20; no place: no record.
    t.placed(3, .{ 0, 0 });
    t.placed(4, .{ 0, 20 });
    t.flip(2);
    t.places.clearRetainingCapacity();
    // A second flip of the batch keeps the first places.
    t.placed(3, .{ 0, 99 });
    t.flip(2);
    t.move(4, 4, 3);
    try tt.expect(t.flipTo(3, .{ 0, 20 }));
    try tt.expect(t.flipTo(4, .{ 0, 0 }));
    try tt.expect(!t.flipTo(4, .{ 0, 0 }));
    try tt.expectApproxEqAbs(@as(f32, -20), t.tweenAt(3).?.dy, 1e-4);
    try tt.expectApproxEqAbs(@as(f32, 20), t.tweenAt(4).?.dy, 1e-4);
}

test "K6: play: from the clone to the free; its offset is not a FLIP place; a check line for 0 ms" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    const attrs = [_]compile.AttrDesc{
        .{ .code = compile.STATIC, .name = "data-boink-play", .value = "tween duration=200 delay=0 easing=linear repeat=forever frames=0%25{dy:8}100%25{dy:8}" },
        .{ .code = compile.STATIC, .name = "data-boink-animate", .value = "tween duration=200 delay=0 easing=linear frames=0%25{mx:1;my:1}" },
    };
    tmpl(&t, 0, &.{ desc(.element, NONE, "column", &.{}), desc(.anchor, 0, "", &.{}) });
    tmpl(&t, 1, &.{desc(.element, NONE, "column", &attrs)});
    t.clone(0, 1, NONE);
    try tt.expect(t.tween.idle());
    t.clone(1, 3, 2);
    t.tweenTick(0);
    try tt.expectApproxEqAbs(@as(f32, 8), t.tweenAt(3).?.dy, 1e-4);
    // Drawn at its place 0 with the offset 8; moved to 20: the FLIP is from 0, the loop on top.
    t.placed(3, .{ 0, 8 });
    t.flip(2);
    try tt.expect(t.flipTo(3, .{ 0, 20 }));
    try tt.expectApproxEqAbs(@as(f32, -12), t.tweenAt(3).?.dy, 1e-4);
    t.remove(3, 3);
    try tt.expect(t.tween.idle());
}

test "DV7: frame subscriptions: mount order; the window wakes only while one is mounted" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    tmpl(&t, 0, &.{ desc(.element, NONE, "column", &.{}), desc(.sub, 0, "frame", &.{}), desc(.sub, 0, "frame", &.{}) });
    t.clone(0, 1, NONE); // column = 1, subs = 2, 3
    var due: std.ArrayList(FrameDue) = .empty;
    defer due.deinit(tt.allocator);
    try tt.expect(!t.frameWanted());
    t.sub(2, 100, 0, "frame", "");
    t.sub(3, 7, 0, "frame", "");
    try tt.expect(t.frameWanted());
    t.frameDue(tt.allocator, &due);
    try tt.expectEqual(@as(usize, 2), due.items.len);
    try tt.expectEqual(@as(u64, 100), due.items[0].key.block);
    // An unsubscribe stops it at once; a new one is not in the list already taken.
    t.unsub(7, 0);
    try tt.expect(t.frameLive(due.items[0]) and !t.frameLive(due.items[1]));
    t.unsub(100, 0);
    try tt.expect(!t.frameWanted());
    due.clearRetainingCapacity();
    t.frameDue(tt.allocator, &due);
    try tt.expectEqual(@as(usize, 0), due.items.len);
}
