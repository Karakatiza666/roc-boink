//! CSS on the retained tree (docs/gpu/styling-css.md 4, 6; CSS M1): the host glue of
//! the engine in `css/`. Renderer-agnostic (no DVUI): the walk passes each window's
//! media (`Media`) and calls `update` before it walks.
//!
//! - **Per window.** Every `window` node with `stylesheet` attributes (static or
//!   `stylesheet_of` holes) has its sheets, in order, after the UA sheet; its theme
//!   roles as custom properties `--boink-<role>` (values the walk resolves at draw time,
//!   so a theme switch needs no cascade); its media (size, scheme, reduced motion) and
//!   which media conditions hold.
//! - **Which nodes cascade.** A node in a window with an author sheet, or with inline
//!   CSS (`Dvui.style("...")`: the `css` attribute), or every node with `BOINK_CSS_FULL=1`.
//!   Any other node keeps today's path: its typed props, parsed once per prototype and
//!   per hole change, are its whole inline origin.
//! - **Typed props are inline declarations.** The style of a cascaded node is built
//!   from `props.Style{}`: the winning sheet declarations (mapped onto the style by
//!   groups), then the inline items in order (statics, then holes, in attribute order:
//!   a typed prop through `props.apply`, inline CSS as declarations), each CSS group
//!   applied at the rank of its winner, then `!important` ones.
//! - **States.** `:hover`, `:active`, `:focus*` and `:disabled` in the subject compound
//!   are sampled (as `Dvui.styled` does): the paint differences become the node's
//!   `hover:`/`pressed:`/`focused:`/`disabled:` props, so a hover changes no style and
//!   runs no cascade. `:checked` re-cascades the node when the flag changes.
//! - **Invalidation** (4.8): a restyle queue of nodes, processed top-down before the
//!   walk. Clone: the new nodes; `class`/`id`/a selector attribute: the node (its
//!   subtree when the class occurs in a non-subject compound); inline CSS: the subtree;
//!   a typed hole of a cascaded node: the node; structure: the siblings when a sheet is
//!   positional; a sheet or media change: the window.
//! - **Sharing.** Within one restyle pass, a node whose parent style, prototype,
//!   classes, id, flags, selector attributes and (with positional sheets) position equal
//!   a node cascaded before gets the same `Computed` without matching (no sharing for
//!   nodes with inline CSS, or when a sheet uses `:nth-*`, `+`/`~` or another
//!   element's state).
//! - **Diagnostics.** Sheet parse errors; a declaration invalid at computed time;
//!   unsupported CSS and approximations only when they win on a node (once per
//!   declaration); a Tailwind-like class no sheet of the window mentions.
const std = @import("std");
const css = @import("css/root.zig");
const tree_mod = @import("tree.zig");
const props = @import("props.zig");
const compile = @import("boink_engine").compile;

const Tree = tree_mod.Tree;
const Node = tree_mod.Node;
const Kind = tree_mod.Kind;
const NONE = tree_mod.NONE;
const Prop = css.properties.Prop;
const PV = css.properties.PV;
const Computed = css.cascade.Computed;
const Winner = css.cascade.Winner;
const Sheet = css.sheet.Sheet;
const Decl = css.sheet.Decl;

fn oom() noreturn {
    @panic("style: out of memory");
}

/// The UA sheet: what each widget kind is, as CSS (`display` and the flex direction
/// of the containers). DVUI's own widget defaults (a button's padding) stay in the walk
/// until M3.
pub const ua_css =
    \\window, column, field, scroll, dialog, overlay_body, toasts { display: flex; flex-direction: column }
    \\row, button, tr, table_head, menu_bar { display: flex; flex-direction: row }
    \\flow { display: flex; flex-direction: row; flex-wrap: wrap }
    \\grid { display: grid }
    \\stack { display: grid }
;

/// HTML element names that select our tags (the user's decision: copied web CSS with
/// type selectors works).
fn aliases(k: Kind) []const []const u8 {
    return switch (k) {
        .window => &.{ "html", "body" },
        .column, .row, .flow, .stack, .grid, .field, .tree_view, .tree_row => &.{ "div", "section", "main", "header", "footer", "nav", "article", "aside", "form", "ul", "ol", "li", "fieldset" },
        // CSS M2: only the neutral text elements. With `small`, `b`, `strong` or `h1` a
        // label would get Tailwind's preflight `small { font-size: 80% }` and `b, strong
        // { font-weight: bolder }` (and copied web CSS's heading sizes) all at once.
        .label => &.{ "p", "span" },
        .text_link => &.{"a"},
        .button, .menu_item, .tab => &.{"button"},
        .text_input, .checkbox, .slider, .range, .toggle, .color_picker => &.{"input"},
        .text_area => &.{"textarea"},
        .image => &.{"img"},
        .icon => &.{"svg"},
        // CSS M2: no `hr`. Tailwind's preflight `hr { height: 0; border-top-width: 1px }`
        // would flatten DVUI's own separator line.
        .table_head => &.{"thead"},
        .table => &.{"table"},
        .scroll => &.{"div"},
        .span => &.{"span"},
        .progress => &.{"progress"},
        .dialog => &.{"dialog"},
        .expander => &.{"details"},
        else => &.{},
    };
}

/// An `input`'s `type` for `[type=...]` (when the node has no `type` attribute).
fn inputType(n: *const Node) ?[]const u8 {
    return switch (n.kind) {
        .text_input => if (n.style.password) "password" else "text",
        .checkbox, .toggle => "checkbox",
        .slider, .range => "range",
        .color_picker => "color",
        else => null,
    };
}

/// The media of one window, from the walk.
pub const Media = struct {
    width: f32 = 800,
    height: f32 = 600,
    dark: bool = false,
    reduced_motion: bool = false,
    scale: f32 = 1,
};

const SheetRef = struct {
    sheet: *Sheet,
    /// The attribute's bytes the sheet was parsed from (a static's slice or a hole's copy).
    src_hash: u64,
    owned: bool,
};

const Win = struct {
    gen: u32,
    sheets: std.ArrayList(SheetRef) = .empty,
    /// The engine's view: UA first.
    ins: std.ArrayList(css.cascade.SheetIn) = .empty,
    media_ok: std.ArrayList(std.ArrayList(bool)) = .empty,
    env: css.media.Env = .{},
    uses: css.media.Uses = .{},
    vars: css.cascade.Vars = .{},
    theme_names: u64 = 0,
    /// A node of this window used a viewport unit.
    viewport: bool = false,
    positional: bool = false,
    sibling: bool = false,
    other_states: bool = false,
    /// CSS M2: a sheet has `:hover` outside the subject (`Sheet.other_hover`).
    other_hover: bool = false,
    authors: usize = 0,
};

pub const Stats = struct {
    /// Element restyles (one per node per change).
    restyles: u64 = 0,
    /// Cascades run (with the state samples).
    cascades: u64 = 0,
    /// Restyles answered by the sharing cache.
    shared: u64 = 0,
    /// Selector tests run.
    tests: u64 = 0,
    /// Nanoseconds in `update`.
    ns: u64 = 0,
    /// The last `update`'s restyles and nanoseconds.
    last_restyles: u64 = 0,
    last_ns: u64 = 0,
};

/// The tree adapter of the selector matcher and the cascade.
pub const TreeE = struct {
    t: *const Tree,
    /// The node being cascaded and the host states assumed for it (bits of `State`).
    subject: u32 = NONE,
    sample: u16 = 0,

    fn isEl(t: *const Tree, h: u32) bool {
        const n = &t.nodes.items[h];
        return n.live and n.pkind == .element and h != 0;
    }

    pub fn parentOf(e: *const TreeE, h: u32) ?u32 {
        const n = &e.t.nodes.items[h];
        if (n.kind == .window) return null;
        const p = n.parent;
        if (p == NONE or p == 0) return null;
        return p;
    }

    pub fn prevOf(e: *const TreeE, h: u32) ?u32 {
        var at = e.t.nodes.items[h].prev;
        while (at != NONE) : (at = e.t.nodes.items[at].prev) if (isEl(e.t, at)) return at;
        return null;
    }

    pub fn nextOf(e: *const TreeE, h: u32) ?u32 {
        var at = e.t.nodes.items[h].next;
        while (at != NONE) : (at = e.t.nodes.items[at].next) if (isEl(e.t, at)) return at;
        return null;
    }

    pub fn isEmpty(e: *const TreeE, h: u32) bool {
        var c = e.t.nodes.items[h].first;
        while (c != NONE) : (c = e.t.nodes.items[c].next) {
            const n = &e.t.nodes.items[c];
            if (n.pkind == .element) return false;
            if (n.pkind == .text and e.t.protoOf(c).name.len > 0) return false;
            if (n.pkind == .hole_text and n.text.items.len > 0) return false;
        }
        return true;
    }

    pub fn isRoot(e: *const TreeE, h: u32) bool {
        return e.t.nodes.items[h].kind == .window;
    }

    pub fn hasType(e: *const TreeE, h: u32, name: []const u8) bool {
        for (e.typeNames(h)) |n| if (std.mem.eql(u8, n, name)) return true;
        return false;
    }

    pub fn typeNames(e: *const TreeE, h: u32) []const []const u8 {
        const S = struct {
            threadlocal var buf: [24][]const u8 = undefined;
        };
        const n = &e.t.nodes.items[h];
        S.buf[0] = e.t.tagOf(h);
        const al = aliases(n.kind);
        const k = @min(al.len, S.buf.len - 1);
        @memcpy(S.buf[1 .. 1 + k], al[0..k]);
        return S.buf[0 .. 1 + k];
    }

    pub fn idOf(e: *const TreeE, h: u32) ?[]const u8 {
        return e.t.attrOf(h, "id");
    }

    pub fn classes(e: *const TreeE, h: u32) std.mem.TokenIterator(u8, .any) {
        return std.mem.tokenizeAny(u8, classString(e.t, h), " \t\n");
    }

    pub fn hasClass(e: *const TreeE, h: u32, c: []const u8) bool {
        var it = e.classes(h);
        while (it.next()) |x| if (std.mem.eql(u8, x, c)) return true;
        return false;
    }

    pub fn attrOf(e: *const TreeE, h: u32, name: []const u8) ?[]const u8 {
        if (e.t.attrOf(h, name)) |v| return v;
        if (std.mem.eql(u8, name, "type")) return inputType(&e.t.nodes.items[h]);
        if (std.mem.eql(u8, name, "disabled") and e.t.nodes.items[h].flags.disabled) return "";
        if (std.mem.eql(u8, name, "checked") and e.t.nodes.items[h].flags.checked) return "";
        return null;
    }

    pub fn state(e: *const TreeE, h: u32, s: css.selector.State) bool {
        const n = &e.t.nodes.items[h];
        if (h == e.subject and s.sampled()) {
            const bit = @as(u16, 1) << @as(u4, @intCast(@intFromEnum(s)));
            return e.sample & bit != 0;
        }
        if (h == e.subject and s == .enabled) return e.sample & bitOf(.disabled) == 0;
        return switch (s) {
            .hover => n.flags.hovered,
            .active => n.flags.pressed,
            .focus, .focus_visible, .focus_within => n.flags.focused,
            .disabled => n.flags.disabled,
            .enabled => !n.flags.disabled,
            .checked => n.flags.checked,
            .placeholder_shown => n.kind == .text_input and n.style.placeholder != null and n.value.items.len == 0,
        };
    }
};

/// Every `class` attribute of `h` (`class` and `class_of` together), space-joined.
pub fn classString(t: *const Tree, h: u32) []const u8 {
    const S = struct {
        threadlocal var buf: [1024]u8 = undefined;
    };
    if (h == 0 or t.nodes.items[h].pkind != .element) return "";
    const p = t.protoOf(h);
    const n = &t.nodes.items[h];
    var one: ?[]const u8 = null;
    var count: usize = 0;
    for (p.attrs, 0..) |a, k| {
        if (!std.mem.eql(u8, a.name, "class")) continue;
        const v = if (a.code == compile.STATIC) a.value else n.vals[k].bytes.items;
        if (v.len == 0) continue;
        count += 1;
        one = v;
    }
    if (count <= 1) return one orelse "";
    var len: usize = 0;
    for (p.attrs, 0..) |a, k| {
        if (!std.mem.eql(u8, a.name, "class")) continue;
        const v = if (a.code == compile.STATIC) a.value else n.vals[k].bytes.items;
        if (v.len == 0 or len + v.len + 1 > S.buf.len) continue;
        if (len > 0) {
            S.buf[len] = ' ';
            len += 1;
        }
        @memcpy(S.buf[len .. len + v.len], v);
        len += v.len;
    }
    return S.buf[0..len];
}

fn bitOf(s: css.selector.State) u16 {
    return @as(u16, 1) << @as(u4, @intCast(@intFromEnum(s)));
}

const Sample = enum { base, hover, focused, pressed, disabled };

fn sampleBits(s: Sample) u16 {
    return switch (s) {
        .base => 0,
        .hover => bitOf(.hover),
        .focused => bitOf(.focus) | bitOf(.focus_visible) | bitOf(.focus_within),
        .pressed => bitOf(.hover) | bitOf(.active),
        .disabled => bitOf(.disabled),
    };
}

pub const Styler = struct {
    gpa: std.mem.Allocator,
    tree: *Tree,
    /// Computed styles and inline declarations of holes; replaced when it grows
    /// (`compact`).
    arena: std.heap.ArenaAllocator,
    /// Static inline CSS of prototypes and the UA sheet: for the whole run.
    long: std.heap.ArenaAllocator,
    ua: ?*Sheet = null,
    wins: std.AutoHashMapUnmanaged(u32, Win) = .empty,
    /// Parsed static `css` attributes, by the value's address.
    static_inline: std.AutoHashMapUnmanaged(usize, []const Decl) = .empty,
    /// Parsed static `stylesheet` attributes, by the value's address.
    static_sheets: std.AutoHashMapUnmanaged(usize, *Sheet) = .empty,
    queue: std.ArrayList(u32) = .empty,
    share: std.AutoHashMapUnmanaged(u64, *const Computed) = .empty,
    /// Declarations already reported (once per declaration and property).
    reported: std.AutoHashMapUnmanaged(u64, void) = .empty,
    full: bool = false,
    /// Any CSS seen: before that, nothing is queued (no cost for apps without CSS).
    on: bool = false,
    stats: Stats = .{},
    /// Restyles since the last compaction, and the cascaded nodes it kept.
    since_compact: u64 = 0,
    live_at_compact: u64 = 0,
    media: Media = .{},
    /// Sampled state props by node (paint-only diffs) are written into `node.style`.
    scratch: std.ArrayList(u8) = .empty,

    pub fn init(gpa: std.mem.Allocator, tree: *Tree) Styler {
        return .{ .gpa = gpa, .tree = tree, .arena = .init(gpa), .long = .init(gpa) };
    }

    pub fn deinit(s: *Styler) void {
        var it = s.wins.valueIterator();
        while (it.next()) |w| s.freeWin(w);
        s.wins.deinit(s.gpa);
        var si = s.static_sheets.valueIterator();
        while (si.next()) |sh| {
            sh.*.deinit();
            s.gpa.destroy(sh.*);
        }
        s.static_sheets.deinit(s.gpa);
        s.static_inline.deinit(s.gpa);
        if (s.ua) |u| {
            u.deinit();
            s.gpa.destroy(u);
        }
        s.queue.deinit(s.gpa);
        s.share.deinit(s.gpa);
        s.reported.deinit(s.gpa);
        s.scratch.deinit(s.gpa);
        s.arena.deinit();
        s.long.deinit();
    }

    /// Hook into the tree (already mounted, maybe): CSS anywhere turns the styler on
    /// and queues every element. `full`: every node through the cascade
    /// (`BOINK_CSS_FULL=1`, the typed-props-through-the-engine check).
    pub fn attach(s: *Styler) void {
        const t = s.tree;
        t.styler = s;
        s.on = s.on or s.full;
        for (t.nodes.items, 0..) |*n, h| {
            if (!n.live or n.pkind != .element or h == 0) continue;
            const p = t.protoOf(@intCast(h));
            for (p.attrs, 0..) |at, k| {
                const eq = std.mem.eql;
                if (eq(u8, at.name, "css") or eq(u8, at.name, "stylesheet")) s.on = true;
                if (eq(u8, at.name, "style") and at.code != compile.STATIC) {
                    const b = n.vals[k].bytes.items;
                    if (std.mem.startsWith(u8, b, "css\t") or std.mem.indexOf(u8, b, "\ncss\t") != null) s.on = true;
                }
            }
        }
        if (!s.on) return;
        for (t.nodes.items, 0..) |*n, h| {
            if (n.live and n.pkind == .element and h != 0) s.enqueue(@intCast(h), false);
        }
    }

    /// The first CSS of the run: every element is cascaded from now on.
    pub fn turnOn(s: *Styler) void {
        if (s.on) return;
        s.on = true;
        for (s.tree.nodes.items, 0..) |*x, k| {
            if (x.live and x.pkind == .element and k != 0) s.enqueue(@intCast(k), false);
        }
    }

    fn freeWin(s: *Styler, w: *Win) void {
        for (w.sheets.items) |r| if (r.owned) {
            r.sheet.deinit();
            s.gpa.destroy(r.sheet);
        };
        w.sheets.deinit(s.gpa);
        w.ins.deinit(s.gpa);
        for (w.media_ok.items) |*m| m.deinit(s.gpa);
        w.media_ok.deinit(s.gpa);
        w.vars.map.deinit(s.gpa);
    }

    fn uaSheet(s: *Styler) *Sheet {
        if (s.ua == null) s.ua = css.sheet.parse(s.gpa, "ua", ua_css) catch oom();
        return s.ua.?;
    }

    // ------------------------------------------------------------ tree events

    /// The tree's hooks call these (when `on`).
    pub fn enqueue(s: *Styler, h: u32, deep: bool) void {
        if (h == 0 or h == NONE) return;
        const n = s.tree.node(h);
        if (!n.live or n.pkind != .element) return;
        n.css.deep = n.css.deep or deep;
        if (n.css.queued) return;
        n.css.queued = true;
        s.queue.append(s.gpa, h) catch oom();
        s.tree.dirty = true;
    }

    /// Every element child of `p`.
    pub fn enqueueChildren(s: *Styler, p: u32, deep: bool) void {
        var c = s.tree.node(p).first;
        while (c != NONE) : (c = s.tree.node(c).next) s.enqueue(c, deep);
    }

    /// The window of `h` (itself, or its nearest window ancestor), or NONE.
    pub fn windowOf(s: *const Styler, h: u32) u32 {
        var at = h;
        while (at != NONE and at != 0) : (at = s.tree.nodes.items[at].parent) {
            if (s.tree.nodes.items[at].kind == .window) return at;
        }
        return NONE;
    }

    /// A node was cloned.
    pub fn cloned(s: *Styler, h: u32) void {
        if (!s.on) return;
        s.enqueue(h, false);
    }

    /// Children of `p` were inserted, moved or removed.
    pub fn structure(s: *Styler, p: u32) void {
        if (!s.on or p == 0 or p == NONE) return;
        const w = s.windowOf(p);
        if (w == NONE) return;
        const win = s.wins.getPtr(w) orelse return;
        if (!win.positional) return;
        // `:empty` of the parent.
        s.enqueue(p, false);
        if (win.sibling) {
            // `+`, `~`, `:nth-*`: every child, with what it contains.
            s.enqueueChildren(p, true);
            return;
        }
        // `:first-child`, `:last-child`, `:only-child`: the ends.
        const e = TreeE{ .t = s.tree };
        var first = s.tree.node(p).first;
        while (first != NONE and !TreeE.isEl(s.tree, first)) first = s.tree.node(first).next;
        if (first != NONE) {
            s.enqueue(first, win.other_states);
            if (e.nextOf(first)) |sec| s.enqueue(sec, win.other_states);
        }
        var last = s.tree.node(p).last;
        while (last != NONE and !TreeE.isEl(s.tree, last)) last = s.tree.node(last).prev;
        if (last != NONE) {
            s.enqueue(last, win.other_states);
            if (e.prevOf(last)) |pen| s.enqueue(pen, win.other_states);
        }
    }

    /// Attribute `name` of `h` changed (a hole).
    pub fn attrChanged(s: *Styler, h: u32, name: []const u8) void {
        const eq = std.mem.eql;
        if (eq(u8, name, "stylesheet") or eq(u8, name, "css")) s.turnOn();
        if (!s.on) return;
        const n = s.tree.node(h);
        if (eq(u8, name, "stylesheet")) {
            s.windowChanged(h);
            return;
        }
        if (eq(u8, name, "css")) {
            s.enqueue(h, true);
            return;
        }
        if (n.kind == .window and (eq(u8, name, "theme") or eq(u8, name, "theme_dark"))) {
            // New role names: the window's variables change.
            if (s.wins.getPtr(h)) |w| if (themeNames(n) != w.theme_names) s.windowChanged(h);
        }
        const w = s.windowOf(h);
        const win = if (w != NONE) s.wins.getPtr(w) else null;
        if (eq(u8, name, "class")) {
            const deep = if (win) |x| classDeep(x, classString(s.tree, h)) else false;
            s.enqueue(h, deep);
            if (win) |x| if (x.positional and x.other_states) s.enqueueChildren(s.tree.node(h).parent, true);
            return;
        }
        if (eq(u8, name, "id")) {
            s.enqueue(h, true);
            return;
        }
        if (win) |x| for (x.ins.items) |in| if (in.sheet.attrs.get(name) != null) {
            s.enqueue(h, true);
            return;
        };
        if (n.css.styled or s.full) s.enqueue(h, false);
    }

    /// CSS M2: the hover flag of `h` changed. A sheet with a state in a non-subject
    /// compound (Tailwind's `group-hover:`, `peer-hover:`) restyles `h`'s subtree, and its
    /// siblings' with sibling combinators. A `:hover` of the subject alone is sampled
    /// (no restyle).
    pub fn hoverChanged(s: *Styler, h: u32) void {
        if (!s.on) return;
        const w = s.windowOf(h);
        const win = s.wins.getPtr(w) orelse return;
        if (win.authors == 0 or !win.other_hover) return;
        const p = s.tree.node(h).parent;
        if (win.sibling and p != NONE and p != 0) s.enqueueChildren(p, true) else s.enqueue(h, true);
    }

    /// CSS M2: the walk must track the pointer over `h` (a container without its own
    /// hover look or handler): a sheet's selector has a state in an ancestor or sibling
    /// compound and names one of `h`'s classes there (`.group`).
    pub fn tracksHover(s: *Styler, h: u32) bool {
        if (!s.on) return false;
        const w = s.windowOf(h);
        const win = s.wins.getPtr(w) orelse return false;
        if (win.authors == 0 or !win.other_hover) return false;
        var it = std.mem.tokenizeAny(u8, classString(s.tree, h), " \t\n");
        while (it.next()) |c| for (win.ins.items) |in| if (in.sheet.nonsubject_classes.get(c) != null) return true;
        return false;
    }

    /// The `checked` flag of `h` changed.
    pub fn flagChanged(s: *Styler, h: u32) void {
        if (!s.on) return;
        const w = s.windowOf(h);
        const win = s.wins.getPtr(w) orelse return;
        if (win.authors == 0) return;
        if (win.other_states) {
            const p = s.tree.node(h).parent;
            if (p != NONE and p != 0) s.enqueueChildren(p, true) else s.enqueue(h, true);
        } else s.enqueue(h, false);
    }

    fn classDeep(win: *const Win, classes: []const u8) bool {
        for (win.ins.items) |in| {
            if (in.sheet.nonsubject_classes.count() == 0) continue;
            var it = std.mem.tokenizeAny(u8, classes, " \t\n");
            while (it.next()) |c| if (in.sheet.nonsubject_classes.get(c) != null) return true;
        }
        // The old classes are unknown here: a deep restyle when any sheet has some.
        for (win.ins.items) |in| if (in.sheet.nonsubject_classes.count() > 0) return true;
        return false;
    }

    /// The window's sheets or variables changed: rebuild its state, restyle it all.
    pub fn windowChanged(s: *Styler, w: u32) void {
        if (s.wins.fetchRemove(w)) |kv| {
            var old = kv.value;
            s.freeWin(&old);
        }
        s.enqueue(w, true);
    }

    // ------------------------------------------------------------ windows

    fn themeNames(n: *const Node) u64 {
        var h = std.hash.Wyhash.init(0);
        inline for (.{ "theme", "theme_dark" }) |f| {
            const src = @field(n.style, f) orelse "";
            var it = std.mem.splitScalar(u8, src, ';');
            while (it.next()) |e| if (std.mem.indexOfScalar(u8, e, '=')) |eq| h.update(e[0..eq]);
        }
        return h.final();
    }

    const roles = [_][]const u8{ "surface", "surface_subtle", "surface_inverse", "text", "text_muted", "text_inverse", "border", "control", "control_text", "focus", "selection", "primary", "primary_text", "primary_weak", "primary_strong", "success", "success_text", "warning", "warning_text", "danger", "danger_text", "surface_hover", "surface_press", "control_hover", "control_press", "primary_hover", "primary_press", "danger_hover", "danger_press" };

    fn addRole(s: *Styler, w: *Win, role: []const u8) void {
        const a = s.long.allocator();
        var name: std.ArrayList(u8) = .empty;
        name.appendSlice(a, "--boink-") catch oom();
        for (role) |c| name.append(a, if (c == '_') '-' else c) catch oom();
        if (w.vars.map.get(name.items) != null) return;
        const t = a.alloc(css.tokenizer.Token, 1) catch oom();
        t[0] = .{ .kind = .theme_token, .text = a.dupe(u8, role) catch oom() };
        w.vars.map.put(s.gpa, name.items, t) catch oom();
    }

    fn sheetOf(s: *Styler, w: *Win, name: []const u8, src: []const u8, static: bool) void {
        if (static) {
            const key = @intFromPtr(src.ptr) ^ (src.len << 48);
            const g = s.static_sheets.getOrPut(s.gpa, key) catch oom();
            if (!g.found_existing) {
                g.value_ptr.* = css.sheet.parse(s.gpa, name, src) catch oom();
                s.reportSheet(g.value_ptr.*);
            }
            w.sheets.append(s.gpa, .{ .sheet = g.value_ptr.*, .src_hash = key, .owned = false }) catch oom();
            return;
        }
        const sh = css.sheet.parse(s.gpa, name, src) catch oom();
        s.reportSheet(sh);
        w.sheets.append(s.gpa, .{ .sheet = sh, .src_hash = std.hash.Wyhash.hash(0, src), .owned = true }) catch oom();
    }

    fn reportSheet(s: *Styler, sh: *const Sheet) void {
        var it = std.mem.splitScalar(u8, sh.checks.items, '\n');
        while (it.next()) |l| if (l.len > 0) s.tree.check("css: {s}", .{l});
    }

    /// The window state of `w`, built when missing.
    fn winOf(s: *Styler, w: u32) *Win {
        const n = s.tree.node(w);
        const g = s.wins.getOrPut(s.gpa, w) catch oom();
        if (g.found_existing and g.value_ptr.gen == n.gen) return g.value_ptr;
        if (g.found_existing) s.freeWin(g.value_ptr);
        g.value_ptr.* = .{ .gen = n.gen };
        const win = g.value_ptr;
        // Sheets in attribute order.
        const p = s.tree.protoOf(w);
        var k: usize = 0;
        for (p.attrs, 0..) |a, ai| {
            if (!std.mem.eql(u8, a.name, "stylesheet")) continue;
            k += 1;
            const static = a.code == compile.STATIC;
            const src = if (static) a.value else n.vals[ai].bytes.items;
            const nm = std.fmt.allocPrint(s.long.allocator(), "stylesheet{d}", .{k}) catch oom();
            s.sheetOf(win, nm, src, static);
        }
        win.authors = win.sheets.items.len;
        // The engine's sheet list: UA, then the authors.
        win.ins.append(s.gpa, .{ .sheet = s.uaSheet(), .origin = .ua, .media_ok = &.{}, .index = 0 }) catch oom();
        for (win.sheets.items, 0..) |r, i| {
            win.ins.append(s.gpa, .{ .sheet = r.sheet, .origin = .author, .media_ok = &.{}, .index = @intCast(i + 1) }) catch oom();
            win.positional = win.positional or r.sheet.positional;
            win.sibling = win.sibling or r.sheet.sibling;
            win.other_states = win.other_states or r.sheet.other_states;
            win.other_hover = win.other_hover or r.sheet.other_hover;
        }
        for (win.ins.items) |in| {
            var ok: std.ArrayList(bool) = .empty;
            ok.resize(s.gpa, in.sheet.media.items.len) catch oom();
            win.media_ok.append(s.gpa, ok) catch oom();
        }
        for (roles) |r| s.addRole(win, r);
        inline for (.{ "theme", "theme_dark" }) |f| {
            const src = @field(n.style, f) orelse "";
            var it = std.mem.splitScalar(u8, src, ';');
            while (it.next()) |e| if (std.mem.indexOfScalar(u8, e, '=')) |eq| s.addRole(win, e[0..eq]);
        }
        win.theme_names = themeNames(n);
        _ = s.evalMedia(win);
        return win;
    }

    fn envOf(s: *const Styler) css.media.Env {
        return .{ .width = s.media.width, .height = s.media.height, .dark = s.media.dark, .reduced_motion = s.media.reduced_motion, .scale = s.media.scale };
    }

    /// Evaluate every media condition of the window's sheets; true when one flipped.
    fn evalMedia(s: *Styler, win: *Win) bool {
        win.env = s.envOf();
        win.uses = .{};
        var changed = false;
        for (win.ins.items, 0..) |*in, i| {
            const ok = &win.media_ok.items[i];
            for (in.sheet.media.items, 0..) |_, mi| {
                const r = css.sheet.Rule{ .sel = undefined, .decls = &.{}, .layer = 0, .media = @intCast(mi), .order = 0, .at = 0 };
                const v = in.sheet.mediaHolds(r, win.env, &win.uses);
                if (ok.items[mi] != v) changed = true;
                ok.items[mi] = v;
            }
            in.media_ok = ok.items;
        }
        return changed;
    }

    // ------------------------------------------------------------ the pass

    /// Before each walk: the media of the windows, then the restyle queue, top-down.
    pub fn update(s: *Styler, m: Media) void {
        if (!s.on) return;
        const t0 = now();
        const media_changed = m.width != s.media.width or m.height != s.media.height or m.dark != s.media.dark or m.reduced_motion != s.media.reduced_motion or m.scale != s.media.scale;
        const resized = m.width != s.media.width or m.height != s.media.height;
        s.media = m;
        if (media_changed) {
            var it = s.wins.iterator();
            while (it.next()) |kv| {
                const win = kv.value_ptr;
                if (s.evalMedia(win) or (resized and win.viewport)) s.enqueue(kv.key_ptr.*, true);
            }
        }
        if (s.queue.items.len == 0) return;
        // Sharing holds within one pass: between passes a sibling's state, a media
        // condition or a sheet may have changed what an equal key means.
        s.share.clearRetainingCapacity();
        const before = s.stats.restyles;
        // Rounds by depth: parents first; a deep restyle queues the children.
        var round: std.ArrayList(struct { u32, u32 }) = .empty;
        defer round.deinit(s.gpa);
        while (s.queue.items.len > 0) {
            round.clearRetainingCapacity();
            for (s.queue.items) |h| round.append(s.gpa, .{ s.depth(h), h }) catch oom();
            s.queue.clearRetainingCapacity();
            std.mem.sort(struct { u32, u32 }, round.items, {}, struct {
                fn lt(_: void, x: struct { u32, u32 }, y: struct { u32, u32 }) bool {
                    return x[0] < y[0];
                }
            }.lt);
            for (round.items) |e| {
                const n = s.tree.node(e[1]);
                if (!n.live or !n.css.queued) continue;
                n.css.queued = false;
                const deep = n.css.deep;
                n.css.deep = false;
                const inherits = s.restyle(e[1]);
                if (deep or inherits) s.enqueueChildren(e[1], deep);
            }
        }
        s.compactIfLarge();
        const dt = now() - t0;
        s.stats.ns += dt;
        s.stats.last_ns = dt;
        s.stats.last_restyles = s.stats.restyles - before;
    }

    fn depth(s: *const Styler, h: u32) u32 {
        var d: u32 = 0;
        var at = s.tree.nodes.items[h].parent;
        while (at != NONE and at != 0) : (at = s.tree.nodes.items[at].parent) d += 1;
        return d;
    }

    fn now() u64 {
        var ts: std.os.linux.timespec = undefined;
        _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
        return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
    }

    /// Restyle all cascaded nodes into a fresh arena when the old one has grown (the
    /// computed styles of replaced nodes are garbage in it).
    fn compactIfLarge(s: *Styler) void {
        // Garbage: the computed styles of restyles that replaced older ones.
        const cap = s.arena.queryCapacity();
        if (cap < 8 << 20 or s.since_compact < 3 * @max(s.live_at_compact, 1000)) return;
        const old = s.arena;
        s.arena = .init(s.gpa);
        s.share.clearRetainingCapacity();
        for (s.tree.nodes.items, 0..) |*n, h| {
            if (!n.live or n.css.computed == null) continue;
            n.css.computed = null;
            n.css.queued = true;
            s.queue.append(s.gpa, @intCast(h)) catch oom();
        }
        // Restyle in depth order without recursion into compaction.
        var round: std.ArrayList(struct { u32, u32 }) = .empty;
        defer round.deinit(s.gpa);
        for (s.queue.items) |h| round.append(s.gpa, .{ s.depth(h), h }) catch oom();
        s.queue.clearRetainingCapacity();
        std.mem.sort(struct { u32, u32 }, round.items, {}, struct {
            fn lt(_: void, x: struct { u32, u32 }, y: struct { u32, u32 }) bool {
                return x[0] < y[0];
            }
        }.lt);
        for (round.items) |e| {
            s.tree.node(e[1]).css.queued = false;
            _ = s.restyle(e[1]);
        }
        var o = old;
        o.deinit();
        s.live_at_compact = round.items.len;
        s.since_compact = 0;
    }

    // ------------------------------------------------------------ one node

    const Item = union(enum) {
        typed: struct { name: []const u8, value: []const u8 },
        css: []const Decl,
        /// A packed `style` hole (`name\tvalue` lines; a `css` line is inline CSS).
        packed_: []const u8,
    };

    /// The inline items of `h` in order: statics, then holes, in attribute order.
    fn items(s: *Styler, h: u32, out: *std.ArrayList(Item)) void {
        const p = s.tree.protoOf(h);
        const n = s.tree.node(h);
        const a = s.gpa;
        for (p.attrs) |at| {
            if (at.code != compile.STATIC or props.isState(at.name)) continue;
            if (std.mem.eql(u8, at.name, "stylesheet")) continue;
            if (std.mem.eql(u8, at.name, "css")) {
                out.append(a, .{ .css = s.staticInline(at.value) }) catch oom();
                continue;
            }
            out.append(a, .{ .typed = .{ .name = at.name, .value = at.value } }) catch oom();
        }
        for (p.attrs, 0..) |at, k| {
            if (at.code == compile.STATIC or at.code == compile.BOOL or at.code == compile.STYLE) continue;
            if (props.isState(at.name)) continue;
            const bytes = n.vals[k].bytes.items;
            if (std.mem.eql(u8, at.name, "stylesheet")) continue;
            if (std.mem.eql(u8, at.name, "css")) {
                out.append(a, .{ .css = s.parseInline(bytes) }) catch oom();
                continue;
            }
            if (std.mem.eql(u8, at.name, "style")) {
                out.append(a, .{ .packed_ = bytes }) catch oom();
                continue;
            }
            if (bytes.len > 0) out.append(a, .{ .typed = .{ .name = at.name, .value = bytes } }) catch oom();
        }
    }

    fn staticInline(s: *Styler, src: []const u8) []const Decl {
        const key = @intFromPtr(src.ptr) ^ (src.len << 48);
        const g = s.static_inline.getOrPut(s.gpa, key) catch oom();
        if (!g.found_existing) {
            var checks: std.ArrayList(u8) = .empty;
            g.value_ptr.* = css.sheet.parseInline(s.long.allocator(), "style", src, &checks) catch oom();
            var it = std.mem.splitScalar(u8, checks.items, '\n');
            while (it.next()) |l| if (l.len > 0) s.tree.check("css: {s}", .{l});
        }
        return g.value_ptr.*;
    }

    fn parseInline(s: *Styler, src: []const u8) []const Decl {
        if (src.len == 0) return &.{};
        var checks: std.ArrayList(u8) = .empty;
        const d = css.sheet.parseInline(s.arena.allocator(), "style", src, &checks) catch oom();
        var it = std.mem.splitScalar(u8, checks.items, '\n');
        while (it.next()) |l| if (l.len > 0) s.tree.check("css: {s}", .{l});
        return d;
    }

    /// The nearest computed style above `h` (its window's at most), or null.
    fn parentComputed(s: *const Styler, h: u32) ?*const Computed {
        if (s.tree.nodes.items[h].kind == .window) return null;
        var at = s.tree.nodes.items[h].parent;
        while (at != NONE and at != 0) : (at = s.tree.nodes.items[at].parent) {
            const n = &s.tree.nodes.items[at];
            if (n.css.computed) |c| return c;
            if (n.kind == .window) return null;
        }
        return null;
    }

    const Diag = struct {
        s: *Styler,
        h: u32,
        fn invalid(p: *anyopaque, d: *const Decl, sh: ?*const Sheet) void {
            const x: *Diag = @ptrCast(@alignCast(p));
            x.s.reportOnce(x.h, d, sh, "invalid at computed time", .{}, @intFromPtr(d) ^ 0x1);
        }
    };

    /// Restyle `h`. True when its children must restyle too (it sets inherited or
    /// custom properties, or its font size changed).
    fn restyle(s: *Styler, h: u32) bool {
        const n = s.tree.node(h);
        if (!TreeE.isEl(s.tree, h)) return false;
        const w = s.windowOf(h);
        if (w == NONE) return false;
        const win = s.winOf(w);
        s.stats.restyles += 1;
        s.since_compact += 1;
        const a = s.arena.allocator();
        var its: std.ArrayList(Item) = .empty;
        defer its.deinit(s.gpa);
        s.items(h, &its);
        // Inline CSS declarations with their positions (a packed hole's `css` line too).
        var inl: std.ArrayList(css.cascade.InlineDecl) = .empty;
        defer inl.deinit(s.gpa);
        for (its.items, 0..) |it, pos| switch (it) {
            .css => |ds| for (ds) |*d| inl.append(s.gpa, .{ .decl = d, .pos = @intCast(pos) }) catch oom(),
            .packed_ => |bytes| {
                var lines = std.mem.splitScalar(u8, bytes, '\n');
                while (lines.next()) |l| if (std.mem.startsWith(u8, l, "css\t")) {
                    for (s.parseInline(l[4..])) |*d| inl.append(s.gpa, .{ .decl = d, .pos = @intCast(pos) }) catch oom();
                };
            },
            else => {},
        };
        const engaged = s.full or win.authors > 0 or inl.items.len > 0 or n.kind == .window;
        if (!engaged) {
            const had = n.css.computed != null;
            n.css.computed = null;
            if (n.css.styled) {
                n.css.styled = false;
                s.rebuildTyped(h);
            }
            return had;
        }
        const parent = s.parentComputed(h);
        const prev = n.css.computed;
        // Sharing: same parent style, prototype, classes, id, flags, (position).
        var key: ?u64 = null;
        if (inl.items.len == 0) {
            var hs = std.hash.Wyhash.init(0);
            hs.update(std.mem.asBytes(&parent));
            hs.update(std.mem.asBytes(&w));
            hs.update(std.mem.asBytes(&n.tmpl));
            hs.update(std.mem.asBytes(&n.proto));
            hs.update(classString(s.tree, h));
            hs.update("#");
            hs.update(s.tree.attrOf(h, "id") orelse "");
            const fl: u8 = @as(u8, @intFromBool(n.flags.checked)) | @as(u8, @intFromBool(n.flags.disabled)) << 1;
            hs.update(&.{fl});
            if (win.positional) {
                const e = TreeE{ .t = s.tree };
                const pos: [2]bool = .{ e.prevOf(h) == null, e.nextOf(h) == null };
                hs.update(std.mem.asBytes(&pos));
                // `:nth-child`, `+`, `~`: no sharing between positions.
                if (win.sibling) hs.update(std.mem.asBytes(&h));
            }
            if (win.other_states or win.sibling) key = null;
            for (win.ins.items) |in| {
                var ai = in.sheet.attrs.keyIterator();
                while (ai.next()) |an| {
                    hs.update(an.*);
                    hs.update((TreeE{ .t = s.tree }).attrOf(h, an.*) orelse "\x00");
                }
            }
            for (win.sheets.items) |r| hs.update(std.mem.asBytes(&r.sheet));
            if (!(win.other_states or win.sibling)) key = hs.final();
        }
        var comp: *const Computed = undefined;
        var samples: [5]?*const Computed = .{ null, null, null, null, null };
        if (key) |k| if (s.share.get(k)) |c| {
            s.stats.shared += 1;
            comp = c;
            samples[0] = c;
            // Samples are shared by their own keys below.
        };
        var e = TreeE{ .t = s.tree, .subject = h };
        var cas = css.cascade.Cascade(TreeE).init(s.gpa, &e);
        var diag = Diag{ .s = s, .h = h };
        const ctx = css.values.Ctx{ .em = if (parent) |p| p.font_px else 16, .rem = 16, .vw = s.media.width, .vh = s.media.height };
        const regs = s.registered(win);
        if (samples[0] == null) {
            comp = cas.compute(a, h, win.ins.items, inl.items, parent, &win.vars, regs, ctx, .{ .ctx = &diag, .invalid = Diag.invalid }) catch oom();
            s.stats.cascades += 1;
            samples[0] = comp;
            if (key) |k| s.share.put(s.gpa, k, comp) catch oom();
        }
        win.viewport = win.viewport or comp.viewport;
        // State samples when the subject's rules read a sampled state.
        const sampled_bits = comp.deps.subject_states & (sampleBits(.hover) | sampleBits(.focused) | sampleBits(.pressed) | sampleBits(.disabled));
        if (sampled_bits != 0) {
            for ([_]Sample{ .hover, .focused, .pressed, .disabled }, 1..) |smp, si| {
                if (sampled_bits & sampleBits(smp) == 0) continue;
                const sk = if (key) |k| k ^ (@as(u64, si) *% 0x9E3779B97F4A7C15) else null;
                if (sk) |k2| if (s.share.get(k2)) |c| {
                    samples[si] = c;
                    continue;
                };
                e.sample = sampleBits(smp);
                samples[si] = cas.compute(a, h, win.ins.items, inl.items, parent, &win.vars, regs, ctx, null) catch oom();
                s.stats.cascades += 1;
                if (sk) |k2| s.share.put(s.gpa, k2, samples[si].?) catch oom();
            }
        }
        s.stats.tests += cas.tests;
        cas.deinit();
        n.css.computed = comp;
        n.css.styled = true;
        // The style: typed props and CSS groups by rank, then the sampled states.
        const old = n.style;
        var st = s.assemble(h, comp, its.items, parent);
        if (sampled_bits != 0) {
            const hover = if (samples[1]) |c| s.assemble(h, c, its.items, parent) else st;
            const sets = [_]struct { ?*const Computed, *props.StateProps, *const props.Style }{
                .{ samples[1], &st.hover, &st },
                .{ samples[2], &st.focused, &st },
                .{ samples[3], &st.pressed, &hover },
                .{ samples[4], &st.disabled, &st },
            };
            for (sets, 0..) |x, k| {
                const c = x[0] orelse continue;
                const sv = if (k == 0) hover else s.assemble(h, c, its.items, parent);
                diffState(x[1], x[2], &sv);
                if (layoutDiffers(x[2], &sv)) s.reportOnce(h, null, null, "a state changes layout properties; only colors, border, radius, shadow and opacity follow states (M2)", .{}, @as(u64, h) << 8 | k);
            }
        }
        n.style = st;
        s.diagnose(h, win, comp);
        if (!std.meta.eql(old, n.style)) s.tree.markDirty(h, .{ .layout = true, .paint = true });
        // CSS M3: a layout property the typed style does not carry (flex-basis, grid
        // placement, insets ...) changed: Taffy lays out again.
        if (prev) |p| if (p != comp and layoutWinnersDiffer(p, comp)) s.tree.markDirty(h, .{ .layout = true });
        // Children restyle when inherited things changed.
        const inh = comp.vars != (if (parent) |p| p.vars else comp.vars) or (parent != null and comp.font_px != parent.?.font_px) or hasInherited(comp);
        const was = if (prev) |p| p.vars != comp.vars or p.font_px != comp.font_px or hasInherited(p) else false;
        return inh or was or n.kind == .window;
    }

    fn registered(s: *Styler, win: *const Win) []const css.sheet.Registered {
        _ = s;
        // The last author sheet's registrations win; most apps have one sheet.
        var best: []const css.sheet.Registered = &.{};
        for (win.ins.items) |in| if (in.sheet.registered.items.len > 0) {
            best = in.sheet.registered.items;
        };
        return best;
    }

    fn hasInherited(c: *const Computed) bool {
        for (c.winners) |w| if (css.properties.inherited(w.prop)) return true;
        return false;
    }

    /// A typed-only node again (no CSS): today's style, rebuilt from its props.
    fn rebuildTyped(s: *Styler, h: u32) void {
        var its: std.ArrayList(Item) = .empty;
        defer its.deinit(s.gpa);
        s.items(h, &its);
        const n = s.tree.node(h);
        var st = props.Style{};
        for (its.items) |it| applyItem(&st, it);
        n.style = st;
        s.tree.markDirty(h, .{ .layout = true, .paint = true });
    }

    fn applyItem(st: *props.Style, it: Item) void {
        switch (it) {
            .typed => |t| _ = props.apply(st, t.name, t.value),
            .css => {},
            .packed_ => |bytes| {
                var lines = std.mem.splitScalar(u8, bytes, '\n');
                while (lines.next()) |l| {
                    const tab = std.mem.indexOfScalar(u8, l, '\t') orelse continue;
                    if (std.mem.eql(u8, l[0..tab], "css")) continue;
                    _ = props.apply(st, l[0..tab], l[tab + 1 ..]);
                }
            },
        }
    }

    /// The style of `h` from its computed style and inline items.
    fn assemble(s: *Styler, h: u32, comp: *const Computed, its: []const Item, parent: ?*const Computed) props.Style {
        var ranks: [ngroups]?u32 = @splat(null);
        for (comp.winners) |w| {
            const g = @intFromEnum(groupOf(w.prop));
            ranks[g] = @max(ranks[g] orelse 0, w.rank);
        }
        var st = props.Style{};
        const m = Mapper{ .s = s, .h = h, .c = comp, .parent = parent };
        m.applyRank(&st, &ranks, 0);
        for (its, 0..) |it, pos| {
            applyItem(&st, it);
            m.applyRank(&st, &ranks, @intCast(pos + 1));
        }
        m.applyRank(&st, &ranks, css.cascade.IMPORTANT);
        // Inherited text properties a label or text node gets from its ancestors.
        const n = s.tree.node(h);
        if (n.kind == .label or n.kind == .text or n.kind == .span or n.kind == .text_link) {
            if (ranks[@intFromEnum(Group.text_align)] == null) if (comp.inherited(.text_align)) |w| m.textAlign(&st, w);
            if (ranks[@intFromEnum(Group.white_space)] == null) {
                if (comp.inherited(.white_space)) |w| m.whiteSpace(&st, w.pv, comp.inherited(.text_overflow));
            }
        }
        // CSS M2: `accent-color` inherits (`accent-primary` on a form colours its checkboxes).
        if (n.kind == .checkbox and ranks[@intFromEnum(Group.accent)] == null) m.group(&st, .accent);
        return st;
    }

    fn diffState(sp: *props.StateProps, base: *const props.Style, smp: *const props.Style) void {
        if (sp.bg == .none and !colorEq(smp.bg, base.bg) and smp.bg != .none) sp.bg = smp.bg;
        if (sp.fg == .none and !colorEq(smp.fg, base.fg) and smp.fg != .none) sp.fg = smp.fg;
        if (sp.border == null and smp.border != null and !std.meta.eql(smp.border, base.border)) sp.border = smp.border;
        if (sp.radius == null and smp.radius != null and !std.meta.eql(smp.radius, base.radius)) sp.radius = smp.radius;
        if (sp.shadow == null and smp.shadow != null and !std.meta.eql(smp.shadow, base.shadow)) sp.shadow = smp.shadow;
        if (sp.opacity == null and smp.opacity != base.opacity) sp.opacity = smp.opacity;
    }

    fn colorEq(x: props.Color, y: props.Color) bool {
        return switch (x) {
            .none => y == .none,
            .rgba => |v| y == .rgba and std.mem.eql(u8, &v, &y.rgba),
            .token => |t| y == .token and std.mem.eql(u8, t, y.token),
        };
    }

    fn layoutDiffers(x: *const props.Style, y: *const props.Style) bool {
        return !std.meta.eql(x.width, y.width) or !std.meta.eql(x.height, y.height) or !std.mem.eql(f32, &x.pad, &y.pad) or x.gap != y.gap or !std.meta.eql(x.font_size, y.font_size) or x.css_display_none != y.css_display_none;
    }

    // ------------------------------------------------------------ diagnostics

    /// `<tag#id.class>` of a node, in the scratch buffer.
    fn describe(s: *Styler, h: u32) []const u8 {
        s.scratch.clearRetainingCapacity();
        s.scratch.print(s.gpa, "<{s}", .{s.tree.tagOf(h)}) catch oom();
        if (s.tree.attrOf(h, "id")) |id| s.scratch.print(s.gpa, "#{s}", .{id}) catch oom();
        {
            const cl = classString(s.tree, h);
            var it = std.mem.tokenizeScalar(u8, cl, ' ');
            while (it.next()) |c| s.scratch.print(s.gpa, ".{s}", .{c}) catch oom();
        }
        s.scratch.append(s.gpa, '>') catch oom();
        return s.scratch.items;
    }

    fn reportOnce(s: *Styler, h: u32, d: ?*const Decl, sh: ?*const Sheet, comptime what: []const u8, args: anytype, key: u64) void {
        const g = s.reported.getOrPut(s.gpa, key) catch oom();
        if (g.found_existing) return;
        var txt: std.ArrayList(u8) = .empty;
        defer txt.deinit(s.gpa);
        if (d) |dd| {
            txt.print(s.gpa, "\"{s}: ", .{dd.name}) catch oom();
            css.tokenizer.write(dd.value, &txt, s.gpa) catch oom();
            txt.appendSlice(s.gpa, "\" ") catch oom();
        }
        var where: [96]u8 = undefined;
        const loc = if (d) |dd| if (sh) |x| blk: {
            const lc = css.tokenizer.lineCol(x.src, dd.at);
            break :blk std.fmt.bufPrint(&where, " ({s}:{d}:{d})", .{ x.name, lc[0], lc[1] }) catch "";
        } else " (inline style)" else "";
        var msg: [256]u8 = undefined;
        const m = std.fmt.bufPrint(&msg, what, args) catch what;
        s.tree.check("css: {s}on {s}: {s}{s}", .{ txt.items, s.describe(h), m, loc });
    }

    fn diagnose(s: *Styler, h: u32, win: *const Win, comp: *const Computed) void {
        const n = s.tree.node(h);
        const taffy = taffyWindow(s.tree, h);
        for (comp.winners) |*w| {
            const v = w.pv orelse continue;
            if (w.sheet != null and w.sheet.? == s.ua) continue;
            const d = w.decl orelse continue;
            // Once per declaration and message (a shorthand's longhands share one line).
            const key = @intFromPtr(d) *% 31;
            switch (css.properties.support(w.prop)) {
                .later => if (!noEffect(v)) s.reportOnce(h, d, w.sheet, "unsupported: {s} is not drawn on the desktop yet", .{css.properties.name(w.prop)}, key +% std.hash.Wyhash.hash(1, css.properties.name(w.prop))),
                .approx => if (approxNote(w.prop, v, n.kind, taffy)) |note| s.reportOnce(h, d, w.sheet, "approximated: {s}", .{note}, key +% std.hash.Wyhash.hash(2, note)),
                else => if (fullNote(w.prop, v, taffy)) |note| s.reportOnce(h, d, w.sheet, "approximated: {s}", .{note}, key +% std.hash.Wyhash.hash(2, note)),
            }
        }
        // Tailwind-like classes no sheet of the window mentions (M2 feeds Tailwind).
        if (win.authors > 0) {
            const cl = classString(s.tree, h);
            var it = std.mem.tokenizeAny(u8, cl, " \t\n");
            while (it.next()) |c| {
                if (!tailwindLike(c)) continue;
                var known = false;
                for (win.sheets.items) |r| known = known or r.sheet.classes.get(c) != null;
                if (known) continue;
                const k = std.hash.Wyhash.hash(7, c);
                const g = s.reported.getOrPut(s.gpa, k) catch oom();
                if (g.found_existing) continue;
                s.tree.check("css: class \"{s}\" on {s} is in no stylesheet", .{ c, s.describe(h) });
            }
        }
    }
};

/// A value that does nothing (`none`, `normal`, `auto`, `0`, `initial`).
fn noEffect(v: PV) bool {
    return switch (v) {
        .kw => |k| std.mem.eql(u8, k, "none") or std.mem.eql(u8, k, "normal") or std.mem.eql(u8, k, "auto") or std.mem.eql(u8, k, "0") or std.mem.eql(u8, k, "initial") or std.mem.eql(u8, k, "visible") or std.mem.eql(u8, k, "ltr") or std.mem.eql(u8, k, "horizontal-tb"),
        .lp => |l| l.px == 0 and l.pct == 0,
        .num => |x| x == 0,
        .color => |c| c == .rgba and c.rgba[3] == 0,
        .shadow => |sh| sh.first == null and !sh.inset,
        else => false,
    };
}

/// Taffy lays out the windows without a `layout` prop (the default; false under
/// BOINK_LAYOUT=dvui; set by `place.State.init`). The layout notes "until M3" are reported
/// only in a DVUI-layout window.
pub var layout_css: bool = true;

/// The window of `h` is laid out by Taffy (its `layout` prop, else `layout_css`).
fn taffyWindow(t: *Tree, h: u32) bool {
    var x = h;
    var guard: usize = 0;
    while (x != NONE and guard < 100_000) : (guard += 1) {
        const n = t.node(x);
        if (n.kind == .window) return switch (n.style.layout) {
            .auto => layout_css,
            .css => true,
            .dvui => false,
        };
        x = n.parent;
    }
    return layout_css;
}

/// A note `approxNote`/`fullNote` makes that the Taffy layout resolves.
fn laidOut(p: Prop, v: PV, taffy: bool) bool {
    if (!taffy) return false;
    return switch (p) {
        .position, .flex_basis, .flex_wrap, .box_sizing, .align_content, .justify_items, .justify_self, .aspect_ratio => true,
        .margin_top, .margin_right, .margin_bottom, .margin_left, .top, .right, .bottom, .left => true,
        .grid_template_columns, .grid_template_rows, .grid_column, .grid_row => true,
        .justify_content, .flex_direction, .width, .height => true,
        .padding_top, .padding_right, .padding_bottom, .padding_left, .min_width, .min_height, .max_width, .max_height => v == .lp,
        else => false,
    };
}

/// The properties the Taffy layout reads from the computed style (`layout.zig`).
const layout_props = [_]Prop{
    .display,         .position,           .box_sizing,            .flex_direction,         .flex_wrap,           .flex_grow,         .flex_shrink,
    .flex_basis,      .align_items,        .align_self,            .align_content,          .justify_content,     .justify_items,     .justify_self,
    .row_gap,         .column_gap,         .width,                 .height,                 .min_width,           .min_height,        .max_width,
    .max_height,      .aspect_ratio,       .margin_top,            .margin_right,           .margin_bottom,       .margin_left,       .padding_top,
    .padding_right,   .padding_bottom,     .padding_left,          .top,                    .right,               .bottom,            .left,
    .overflow_x,      .overflow_y,         .grid_template_columns, .grid_template_rows,     .grid_template_areas, .grid_auto_flow,    .grid_auto_rows,
    .grid_auto_columns, .grid_row,         .grid_column,
};

/// Two computed styles lay out differently (a winner's value of `layout_props` differs).
fn layoutWinnersDiffer(a: *const Computed, b: *const Computed) bool {
    for (layout_props) |p| {
        const x = a.get(p);
        const y = b.get(p);
        if ((x == null) != (y == null)) return true;
        if (x == null) continue;
        if (!std.meta.eql(x.?.pv, y.?.pv)) return true;
    }
    return false;
}

/// The note of an approximated property's value, or null when it maps exactly.
fn approxNote(p: Prop, v: PV, kind: Kind, taffy: bool) ?[]const u8 {
    if (laidOut(p, v, taffy)) return null;
    const isKw = struct {
        fn f(x: PV, k: []const u8) bool {
            return x.isKw(k);
        }
    }.f;
    return switch (p) {
        .position => if (isKw(v, "static") or isKw(v, "relative")) null else "position is laid out as static until M3",
        .box_sizing => if (isKw(v, "border-box")) null else "sizes are border-box",
        .overflow_x, .overflow_y => if (isKw(v, "auto") or isKw(v, "scroll")) (if (kind == .scroll) null else "overflow: auto/scroll needs Dvui.scroll") else null,
        .flex_wrap => if (isKw(v, "nowrap") or kind == .flow) null else "flex-wrap needs a flow",
        .flex_shrink => null,
        .flex_basis => if (isKw(v, "auto") or (v == .lp and v.lp.px == 0)) null else "flex-basis is not laid out until M3",
        .align_content, .justify_items, .justify_self => if (isKw(v, "normal") or isKw(v, "auto") or isKw(v, "start") or isKw(v, "stretch")) null else "not laid out until M3",
        .margin_top, .margin_right, .margin_bottom, .margin_left => if (noEffect(v)) null else "margin is not laid out until M3 (use gap or padding)",
        .top, .right, .bottom, .left => if (isKw(v, "auto")) null else "inset is not laid out until M3",
        .border_top_style, .border_right_style, .border_bottom_style, .border_left_style => if (isKw(v, "none") or isKw(v, "solid") or isKw(v, "hidden")) null else "drawn solid",
        .background_image => if (isKw(v, "none")) null else "background images and gradients are drawn from M4",
        .text_overflow => null,
        .transition_timing_function => null,
        .transition_delay => if (v == .ms and v.ms == 0) null else "transition-delay is not applied",
        .z_index, .order => if (isKw(v, "auto") or (v == .num and v.num == 0)) null else "drawn in tree order",
        .aspect_ratio => if (isKw(v, "auto")) null else "aspect-ratio is laid out from M3",
        .grid_template_columns, .grid_template_rows, .grid_column, .grid_row => if (isKw(v, "none") or isKw(v, "auto")) null else "grid tracks are laid out from M4 (use grid_cols)",
        .visibility => null,
        else => null,
    };
}

/// Approximations of fully supported properties' values.
fn fullNote(p: Prop, v: PV, taffy: bool) ?[]const u8 {
    if (laidOut(p, v, taffy)) return null;
    return switch (p) {
        .font_weight => if (v == .num and v.num != 400 and v.num != 700) (if (v.num >= 600) "drawn bold (DVUI has two weights)" else "drawn regular (DVUI has two weights)") else null,
        .box_shadow => if (v == .shadow and v.shadow.count > 1) "shadow layers of different colours (or a ring and a shadow): drawing the first" else if (v == .shadow and v.shadow.inset) "inset shadows are not drawn" else if (v == .shadow and v.shadow.first != null and v.shadow.first.?.spread < 0 and v.shadow.first.?.blur == 0) "a negative spread without blur draws nothing" else null,
        .justify_content => if (v.isKw("space-around")) "space-around is laid out as space-evenly until M3" else null,
        .align_items, .align_self => if (v.isKw("baseline") or v.isKw("first") or v.isKw("last")) "baseline is laid out as start" else null,
        .text_align => if (v.isKw("justify")) "justify is drawn as left" else null,
        .white_space => if (v.isKw("pre") or v.isKw("pre-wrap") or v.isKw("break-spaces") or v.isKw("preserve")) "pre-formatted white space is drawn wrapped (M4)" else null,
        .flex_direction => if (v.isKw("row-reverse") or v.isKw("column-reverse")) "reversed directions are laid out in order until M3" else null,
        .display => if (v.isKw("contents") or v.isKw("table") or v.isKw("table-row") or v.isKw("table-cell")) "laid out as a box until M3" else null,
        .width, .height => if (v == .lp and v.lp.has_pct and v.lp.has_px) "calc() mixing % and lengths: the % part is dropped until M3" else null,
        .padding_top, .padding_right, .padding_bottom, .padding_left, .border_top_left_radius, .border_top_right_radius, .border_bottom_right_radius, .border_bottom_left_radius, .min_width, .min_height, .max_width, .max_height => if (v == .lp and v.lp.has_pct and !(v.lp.pct == 0)) "percentages are resolved from M3 (drawn as 0)" else if (v == .raw) "elliptical radii are drawn circular" else null,
        .cursor => if (v == .kw and cursorOf(v.kw) == null and !std.mem.eql(u8, v.kw, "auto") and !std.mem.eql(u8, v.kw, "default")) "this cursor is shown as the default one" else null,
        .font_family => null,
        else => null,
    };
}

/// A class that looks like a Tailwind utility (the unknown-class check line): a
/// variant (`hover:`), an arbitrary value (`[..]`), or a utility root and a value.
pub fn tailwindLike(c: []const u8) bool {
    if (std.mem.indexOfScalar(u8, c, ':') != null) return true;
    if (std.mem.indexOfScalar(u8, c, '[') != null) return true;
    const singles = [_][]const u8{ "flex", "grid", "hidden", "block", "inline", "contents", "rounded", "border", "shadow", "truncate", "italic", "underline", "uppercase", "lowercase", "capitalize", "grow", "shrink", "relative", "absolute", "fixed", "sticky", "static", "transition", "container", "visible", "invisible", "outline", "ring", "antialiased", "line-through", "no-underline" };
    for (singles) |x| if (std.mem.eql(u8, c, x)) return true;
    const roots = [_][]const u8{ "bg-", "text-", "p-", "px-", "py-", "pt-", "pr-", "pb-", "pl-", "ps-", "pe-", "m-", "mx-", "my-", "mt-", "mr-", "mb-", "ml-", "w-", "h-", "min-w-", "min-h-", "max-w-", "max-h-", "size-", "gap-", "gap-x-", "gap-y-", "space-x-", "space-y-", "rounded-", "border-", "shadow-", "font-", "leading-", "tracking-", "opacity-", "z-", "flex-", "grid-", "col-", "row-", "items-", "justify-", "content-", "self-", "place-", "inset-", "top-", "left-", "right-", "bottom-", "ring-", "outline-", "divide-", "fill-", "stroke-", "transition-", "duration-", "ease-", "delay-", "animate-", "cursor-", "overflow-", "whitespace-", "line-clamp-", "basis-", "order-", "decoration-", "underline-", "accent-", "caret-", "from-", "to-", "via-", "scale-", "rotate-", "translate-", "skew-", "blur-", "backdrop-", "aspect-", "columns-" };
    for (roots) |r| if (std.mem.startsWith(u8, c, r) and c.len > r.len) return true;
    return false;
}

// ------------------------------------------------------------ the mapping (4.7)

pub const Group = enum(u8) {
    display,
    flex_dir,
    size,
    padding,
    gap,
    align_items,
    align_self,
    justify,
    bg,
    fg,
    border,
    radius,
    shadow,
    opacity,
    font,
    text_align,
    decoration,
    white_space,
    cursor,
    transition,
    visibility,
    accent,
    none,
};

const ngroups = @typeInfo(Group).@"enum".field_names.len;

fn groupOf(p: Prop) Group {
    return switch (p) {
        .display => .display,
        .flex_direction => .flex_dir,
        .width, .height, .min_width, .min_height, .max_width, .max_height, .flex_grow => .size,
        .padding_top, .padding_right, .padding_bottom, .padding_left => .padding,
        .row_gap, .column_gap => .gap,
        .align_items => .align_items,
        .align_self => .align_self,
        .justify_content => .justify,
        .background_color => .bg,
        .color => .fg,
        .border_top_width, .border_right_width, .border_bottom_width, .border_left_width, .border_top_style, .border_right_style, .border_bottom_style, .border_left_style, .border_top_color, .border_right_color, .border_bottom_color, .border_left_color => .border,
        .border_top_left_radius, .border_top_right_radius, .border_bottom_right_radius, .border_bottom_left_radius => .radius,
        .box_shadow => .shadow,
        .opacity => .opacity,
        .font_family, .font_size, .font_weight, .font_style, .line_height => .font,
        .text_align => .text_align,
        .text_decoration_line => .decoration,
        .white_space, .text_overflow => .white_space,
        .cursor => .cursor,
        .transition_property, .transition_duration => .transition,
        .visibility => .visibility,
        .accent_color => .accent,
        else => .none,
    };
}

/// CSS M2: a CSS `font-size` is the em size; DVUI's `Font.size` is the height of the
/// glyph 'M' (`FontCache.em_height`). The ratio is that of Bitstream Vera / DejaVu Sans,
/// DVUI's bundled default (cap height 1493/2048 em); common sans faces are within 3%
/// (Inter 0.727, Roboto 0.711, Noto Sans 0.714). The renderer-agnostic engine has no
/// font metrics, so one constant serves every face.
pub const cap_ratio: f32 = 0.729;
/// A CSS `line-height` factor is of the em size; DVUI's `line_height_factor` is of the
/// font's ascent plus descent (1.164 em for Vera / DejaVu).
pub const line_ratio: f32 = 1.164;

fn cursorOf(k: []const u8) ?props.Cursor {
    const eq = std.mem.eql;
    if (eq(u8, k, "pointer")) return .pointer;
    if (eq(u8, k, "text") or eq(u8, k, "vertical-text")) return .text;
    if (eq(u8, k, "move") or eq(u8, k, "grab") or eq(u8, k, "grabbing") or eq(u8, k, "all-scroll")) return .move;
    if (eq(u8, k, "not-allowed") or eq(u8, k, "no-drop")) return .not_allowed;
    if (eq(u8, k, "wait") or eq(u8, k, "progress")) return .wait;
    if (eq(u8, k, "crosshair")) return .crosshair;
    if (eq(u8, k, "default")) return .default;
    return null;
}

const Mapper = struct {
    s: *Styler,
    h: u32,
    c: *const Computed,
    parent: ?*const Computed,

    fn applyRank(m: Mapper, st: *props.Style, ranks: *const [ngroups]?u32, rank: u32) void {
        for (ranks, 0..) |r, g| {
            if (r == null or r.? != rank) continue;
            m.group(st, @enumFromInt(g));
        }
    }

    fn val(m: Mapper, p: Prop) ?PV {
        const w = m.c.get(p) orelse return null;
        return w.pv;
    }

    fn has(m: Mapper, p: Prop) bool {
        return m.c.get(p) != null;
    }

    fn color(m: Mapper, v: ?PV) props.Color {
        const x = v orelse return .none;
        if (x != .color) return .none;
        return switch (x.color) {
            .rgba => |c| .{ .rgba = c },
            .token => |t| .{ .token = t },
            .current => blk: {
                const fg = m.c.inherited(.color) orelse break :blk .none;
                const fv = fg.pv orelse break :blk .none;
                if (fv != .color or fv.color == .current or fv.color == .current_a) break :blk .none;
                break :blk m.color(fv);
            },
            // CSS M2: `color-mix(.., currentcolor p%, transparent)`.
            .current_a => |al| m.withAlpha(m.color(.{ .color = .current }), al),
        };
    }

    /// `c` with its alpha multiplied by `al` (a role gets the `name*alpha` form that
    /// the walk resolves at draw time).
    fn withAlpha(m: Mapper, c: props.Color, al: f64) props.Color {
        return switch (c) {
            .none => .none,
            .rgba => |v| .{ .rgba = .{ v[0], v[1], v[2], @intFromFloat(@round(std.math.clamp(@as(f64, @floatFromInt(v[3])) * al, 0, 255))) } },
            .token => |t| blk: {
                const ta = css.values.tokenAlpha(t);
                break :blk .{ .token = std.fmt.allocPrint(m.s.arena.allocator(), "{s}*{d:.3}", .{ ta.name, ta.alpha * al }) catch oom() };
            },
        };
    }

    /// CSS M2: a checkbox, slider, toggle, colour picker or progress bar draws its native
    /// look, as an `<input type=checkbox>` does in a browser: `background-color` and
    /// `border` do not apply (Tailwind's preflight sets both on every `input`). Use
    /// `accent-color` for the checked colour.
    fn nativeLook(m: Mapper) bool {
        return switch (m.s.tree.node(m.h).kind) {
            .checkbox, .slider, .range, .toggle, .color_picker, .progress => true,
            else => false,
        };
    }

    fn lenPx(v: ?PV) ?f32 {
        const x = v orelse return null;
        if (x != .lp) return null;
        if (x.lp.isPct()) return null;
        return @floatCast(x.lp.px);
    }

    fn size(v: ?PV) props.Size {
        const x = v orelse return .fit;
        switch (x) {
            .kw => |k| return if (std.mem.eql(u8, k, "stretch") or std.mem.eql(u8, k, "-webkit-fill-available")) .fill else .fit,
            .lp => |l| {
                if (l.isPct()) return .{ .pct = @floatCast(std.math.clamp(l.pct, 0, 100)) };
                return .{ .px = @floatCast(@max(0, l.px)) };
            },
            else => return .fit,
        }
    }

    /// The main axis of the parent's box: true when horizontal.
    fn parentHorizontal(m: Mapper) bool {
        const t = m.s.tree;
        const p = t.nodes.items[m.h].parent;
        if (p == NONE or p == 0) return false;
        const pn = &t.nodes.items[p];
        if (pn.style.flex_dir) |d| return d == .row;
        return switch (pn.kind) {
            .row, .button, .tr, .table_head, .menu_bar, .flow => true,
            else => false,
        };
    }

    fn alignOf(k: []const u8) ?props.Align {
        const eq = std.mem.eql;
        if (eq(u8, k, "start") or eq(u8, k, "flex-start") or eq(u8, k, "self-start") or eq(u8, k, "left") or eq(u8, k, "baseline") or eq(u8, k, "first") or eq(u8, k, "last")) return .start;
        if (eq(u8, k, "center")) return .center;
        if (eq(u8, k, "end") or eq(u8, k, "flex-end") or eq(u8, k, "self-end") or eq(u8, k, "right")) return .end;
        if (eq(u8, k, "stretch")) return .stretch;
        return null;
    }

    fn textAlign(m: Mapper, st: *props.Style, w: *const Winner) void {
        _ = m;
        const v = w.pv orelse return;
        if (v != .kw) return;
        const k = v.kw;
        const eq = std.mem.eql;
        st.text_align = if (eq(u8, k, "center")) 0.5 else if (eq(u8, k, "right") or eq(u8, k, "end")) 1 else 0;
    }

    fn whiteSpace(m: Mapper, st: *props.Style, v: ?PV, ov: ?*const Winner) void {
        _ = m;
        const x = v orelse return;
        if (x != .kw) return;
        const eq = std.mem.eql;
        if (eq(u8, x.kw, "nowrap")) {
            const clip = if (ov) |o| if (o.pv) |p| p.isKw("clip") else false else false;
            st.wrap = if (clip) .clip else .ellipsis;
        } else st.wrap = .words;
    }

    fn group(m: Mapper, st: *props.Style, g: Group) void {
        const n = m.s.tree.node(m.h);
        switch (g) {
            .display => {
                const v = m.val(.display) orelse {
                    st.css_display_none = false;
                    return;
                };
                st.css_display_none = v.isKw("none");
                if (v.isKw("block") or v.isKw("flow-root") or v.isKw("list-item")) {
                    if (n.kind == .row or n.kind == .flow) st.flex_dir = .column;
                }
            },
            .flex_dir => {
                const v = m.val(.flex_direction) orelse return;
                if (v != .kw) return;
                st.flex_dir = if (std.mem.startsWith(u8, v.kw, "column")) .column else .row;
            },
            .size => {
                if (m.has(.width)) st.width = size(m.val(.width));
                if (m.has(.height)) st.height = size(m.val(.height));
                if (m.has(.min_width)) st.min[0] = lenPx(m.val(.min_width));
                if (m.has(.min_height)) st.min[1] = lenPx(m.val(.min_height));
                if (m.has(.max_width)) st.max[0] = lenPx(m.val(.max_width));
                if (m.has(.max_height)) st.max[1] = lenPx(m.val(.max_height));
                if (m.val(.flex_grow)) |v| if (v == .num and v.num > 0) {
                    if (m.parentHorizontal()) st.width = .fill else st.height = .fill;
                };
            },
            .padding => {
                const ps = [_]Prop{ .padding_left, .padding_top, .padding_right, .padding_bottom };
                for (ps, 0..) |p, k| if (m.has(p)) {
                    st.pad[k] = lenPx(m.val(p)) orelse 0;
                };
                st.pad_explicit = true;
            },
            .gap => {
                const horiz = if (st.flex_dir) |d| d == .row else switch (n.kind) {
                    .row, .button, .flow, .tr, .menu_bar => true,
                    else => false,
                };
                const main: Prop = if (horiz) .column_gap else .row_gap;
                const other: Prop = if (horiz) .row_gap else .column_gap;
                if (m.has(main)) {
                    st.gap = lenPx(m.val(main)) orelse 0;
                } else if (n.kind == .flow or n.kind == .grid) {
                    if (m.has(other)) st.gap = lenPx(m.val(other)) orelse 0;
                }
            },
            .align_items => {
                const v = m.val(.align_items) orelse {
                    st.align_items = null;
                    return;
                };
                st.align_items = if (v == .kw) alignOf(v.kw) else null;
            },
            .align_self => {
                const v = m.val(.align_self) orelse {
                    st.align_self = null;
                    return;
                };
                st.align_self = if (v == .kw) alignOf(v.kw) else null;
            },
            .justify => {
                const v = m.val(.justify_content) orelse {
                    st.justify = .start;
                    return;
                };
                if (v != .kw) return;
                const eq = std.mem.eql;
                const k = v.kw;
                st.justify = if (eq(u8, k, "center")) .center else if (eq(u8, k, "end") or eq(u8, k, "flex-end") or eq(u8, k, "right")) .end else if (eq(u8, k, "space-between")) .between else if (eq(u8, k, "space-evenly") or eq(u8, k, "space-around")) .evenly else .start;
            },
            .bg => if (!m.nativeLook()) {
                st.bg = m.color(m.val(.background_color));
            },
            .fg => st.fg = blk: {
                const v = m.val(.color) orelse break :blk .none;
                if (v == .color and v.color == .current) break :blk .none;
                break :blk m.color(v);
            },
            .border => {
                if (m.nativeLook()) return;
                const style_p = [_]Prop{ .border_top_style, .border_right_style, .border_bottom_style, .border_left_style };
                const width_p = [_]Prop{ .border_top_width, .border_right_width, .border_bottom_width, .border_left_width };
                const color_p = [_]Prop{ .border_top_color, .border_right_color, .border_bottom_color, .border_left_color };
                var px: f32 = 0;
                var col: props.Color = .none;
                var any = false;
                var sides: u8 = 0;
                var widths: [4]f32 = .{ 0, 0, 0, 0 };
                for (0..4) |k| {
                    const sv = m.val(style_p[k]);
                    const on = if (sv) |x| !(x.isKw("none") or x.isKw("hidden")) else false;
                    if (!on) continue;
                    // CSS's initial width is `medium` (3px).
                    const wv: f32 = if (m.has(width_p[k])) (lenPx(m.val(width_p[k])) orelse 0) else 3;
                    if (!any or wv > px) px = wv;
                    if (!any) col = m.color(m.val(color_p[k]) orelse PV{ .color = .current });
                    any = true;
                    sides += 1;
                    widths[k] = wv;
                }
                st.border = .{ .px = if (any) px else 0, .color = col };
                if (any and (sides != 4 or widths[0] != widths[1] or widths[1] != widths[2] or widths[2] != widths[3])) {
                    const d = (m.c.get(.border_top_width) orelse m.c.get(.border_left_width) orelse m.c.get(.border_top_style)).?;
                    m.s.reportOnce(m.h, d.decl, d.sheet, "approximated: per-side border widths are drawn as one width on every side (M3)", .{}, (if (d.decl) |x| @intFromPtr(x) else 0) ^ 0xb0);
                }
            },
            .radius => {
                const ps = [_]Prop{ .border_top_left_radius, .border_top_right_radius, .border_bottom_right_radius, .border_bottom_left_radius };
                var r: [4]f32 = undefined;
                for (ps, 0..) |p, k| r[k] = lenPx(m.val(p)) orelse 0;
                if (r[0] == r[1] and r[1] == r[2] and r[2] == r[3]) {
                    st.radius = if (r[0] == 0 and !m.has(.border_top_left_radius)) null else r[0];
                    st.radii = null;
                } else {
                    st.radius = r[0];
                    st.radii = r;
                }
            },
            .shadow => {
                const v = m.val(.box_shadow) orelse {
                    st.shadow = null;
                    return;
                };
                if (v != .shadow) return;
                const f = v.shadow.first orelse {
                    st.shadow = null;
                    return;
                };
                st.shadow = .{ .x = f.x, .y = f.y, .blur = f.blur, .color = m.color(.{ .color = f.color }), .spread = f.spread };
            },
            .opacity => {
                const v = m.val(.opacity) orelse {
                    st.opacity = 100;
                    return;
                };
                if (v == .num) st.opacity = @floatCast(v.num * 100);
            },
            .font => {
                if (m.has(.font_family)) st.font = if (m.val(.font_family)) |v| familyOf(v) else null;
                if (m.has(.font_size)) st.font_size = if (lenPx(m.val(.font_size))) |px| px * cap_ratio else null;
                if (m.has(.font_weight)) st.bold = if (m.val(.font_weight)) |v| (v == .num and v.num >= 600) else null;
                if (m.has(.font_style)) st.italic = if (m.val(.font_style)) |v| v.isKw("italic") or v.isKw("oblique") else false;
                if (m.has(.line_height)) st.line_height = if (m.val(.line_height)) |v| (if (v == .num and v.num > 0 and v.num <= 10) @as(f32, @floatCast(v.num)) / line_ratio else null) else null;
            },
            .text_align => if (m.c.get(.text_align)) |w| m.textAlign(st, w),
            .decoration => {
                const v = m.val(.text_decoration_line) orelse {
                    st.decoration = .none;
                    return;
                };
                st.decoration = if (v.isKw("underline")) .underline else if (v.isKw("line-through")) .strike else .none;
            },
            .white_space => if (m.has(.white_space)) m.whiteSpace(st, m.val(.white_space), m.c.get(.text_overflow)),
            .cursor => {
                const v = m.val(.cursor) orelse {
                    st.cursor = null;
                    return;
                };
                st.cursor = if (v == .kw) cursorOf(v.kw) else null;
            },
            .transition => {
                const none = if (m.val(.transition_property)) |v| v.isKw("none") else false;
                const d = if (m.val(.transition_duration)) |v| (if (v == .ms) v.ms else 0) else 0;
                st.transition = if (none) 0 else @floatCast(std.math.clamp(d, 0, 10_000));
            },
            .visibility => st.css_hidden = if (m.val(.visibility)) |v| !v.isKw("visible") else false,
            .accent => st.accent = if (m.c.inherited(.accent_color)) |w| m.color(w.pv) else .none,
            .none => {},
        }
    }

    fn familyOf(v: PV) ?[]const u8 {
        if (v != .family) return null;
        const f = v.family;
        const eq = std.ascii.eqlIgnoreCase;
        if (eq(f, "sans-serif") or eq(f, "system-ui") or eq(f, "ui-sans-serif") or eq(f, "-apple-system") or eq(f, "BlinkMacSystemFont")) return "@sans";
        if (eq(f, "serif") or eq(f, "ui-serif")) return "@serif";
        if (eq(f, "monospace") or eq(f, "ui-monospace")) return "@mono";
        if (f.len == 0 or f.len >= 50) return null;
        return f;
    }
};

// ------------------------------------------------------------ the cascade dump

/// The `cascade SEL` driver command: the matched declarations of `h` in cascade order,
/// the winner per property, and the style the walk gets.
pub fn dump(s: *Styler, h: u32, out: *std.ArrayList(u8)) void {
    const a = s.gpa;
    const n = s.tree.node(h);
    out.print(a, "{s}\n", .{s.describe(h)}) catch oom();
    const c = n.css.computed orelse {
        out.appendSlice(a, "  (not cascaded: typed props only)\n") catch oom();
        return;
    };
    for (c.winners) |w| {
        out.print(a, "  {s}: ", .{css.properties.name(w.prop)}) catch oom();
        writePV(w.pv, out, a);
        if (w.decl) |d| {
            if (w.sheet) |sh| {
                const lc = css.tokenizer.lineCol(sh.src, d.at);
                out.print(a, "  ({s}:{d}:{d}", .{ sh.name, lc[0], lc[1] }) catch oom();
            } else out.appendSlice(a, "  (inline") catch oom();
            if (w.rank == css.cascade.IMPORTANT) out.appendSlice(a, ", !important") catch oom() else if (w.rank > 0) out.print(a, ", inline item {d}", .{w.rank - 1}) catch oom();
            out.append(a, ')') catch oom();
        }
        out.append(a, '\n') catch oom();
    }
    var it = c.vars.map.iterator();
    var nv: usize = 0;
    while (it.next()) |kv| {
        if (std.mem.startsWith(u8, kv.key_ptr.*, "--boink-")) continue;
        nv += 1;
        out.print(a, "  {s}: ", .{kv.key_ptr.*}) catch oom();
        css.tokenizer.write(kv.value_ptr.*, out, a) catch oom();
        out.append(a, '\n') catch oom();
    }
    out.print(a, "  font-size(px): {d}\n", .{c.font_px}) catch oom();
}

pub fn writePV(v: ?PV, out: *std.ArrayList(u8), a: std.mem.Allocator) void {
    const x = v orelse {
        out.appendSlice(a, "unset") catch oom();
        return;
    };
    switch (x) {
        .kw => |k| out.appendSlice(a, k) catch oom(),
        .lp => |l| {
            if (l.has_pct and l.has_px) out.print(a, "calc({d}px + {d}%)", .{ l.px, l.pct }) catch oom() else if (l.has_pct) out.print(a, "{d}%", .{l.pct}) catch oom() else out.print(a, "{d}px", .{l.px}) catch oom();
        },
        .num => |f| out.print(a, "{d}", .{f}) catch oom(),
        .color => |c| switch (c) {
            .rgba => |r| out.print(a, "#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ r[0], r[1], r[2], r[3] }) catch oom(),
            .token => |t| out.print(a, "@{s}", .{t}) catch oom(),
            .current => out.appendSlice(a, "currentcolor") catch oom(),
            .current_a => |al| out.print(a, "currentcolor*{d:.3}", .{al}) catch oom(),
        },
        .ms => |ms| out.print(a, "{d}ms", .{ms}) catch oom(),
        .shadow => |sh| if (sh.first) |f| {
            out.print(a, "{d} {d} {d} {d} ", .{ f.x, f.y, f.blur, f.spread }) catch oom();
            writePV(.{ .color = f.color }, out, a);
            out.print(a, " ({d} visible)", .{sh.count}) catch oom();
        } else out.appendSlice(a, "none") catch oom(),
        .family => |f| out.print(a, "\"{s}\"", .{f}) catch oom(),
        .raw => |t| css.tokenizer.write(t, out, a) catch oom(),
    }
}

// ------------------------------------------------------------ tests

const tt = std.testing;

fn desc(kind: compile.ProtoKind, parent: u32, name: []const u8, attrs: []const compile.AttrDesc) compile.ProtoDesc {
    return .{ .kind = kind, .parent = parent, .name = name, .arg = "", .attrs = attrs };
}

fn tmplOf(t: *Tree, ti: u32, ds: []const compile.ProtoDesc) void {
    const d = tt.allocator.dupe(compile.ProtoDesc, ds) catch unreachable;
    const a = tt.allocator.alloc(compile.AttrDesc, 0) catch unreachable;
    t.template(ti, d, a);
}

test "styler: sheet, inline CSS, typed props in order, states, var(), invalidation" {
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    var s = Styler.init(tt.allocator, &t);
    defer s.deinit();
    s.attach();
    const sheet =
        \\.card { padding: 8px; background: var(--boink-surface); border: 1px solid red; border-radius: 4px 4px 0 0 }
        \\.card:hover { background: #ff0000; opacity: 50% }
        \\label { color: blue; text-align: center }
        \\.gone { display: none }
        \\.card > .x { font-weight: 700 }
        \\row { letter-spacing: 1px }
        \\.card label:first-child { font-size: 20px }
    ;
    const win_attrs = [_]compile.AttrDesc{.{ .code = compile.STATIC, .name = "stylesheet", .value = sheet }};
    const row_attrs = [_]compile.AttrDesc{
        .{ .code = compile.STATIC, .name = "class", .value = "card bg-teal-450" },
        .{ .code = compile.STATIC, .name = "css", .value = "gap: 4px; padding: 1px" },
        .{ .code = compile.STATIC, .name = "pad", .value = "2" },
        .{ .code = compile.ATTR, .name = "class", .value = "" },
    };
    const lab_attrs = [_]compile.AttrDesc{.{ .code = compile.ATTR, .name = "class", .value = "" }};
    tmplOf(&t, 0, &.{
        desc(.element, NONE, "window", &win_attrs),
        desc(.element, 0, "row", &row_attrs),
        desc(.element, 1, "label", &lab_attrs),
        desc(.element, 1, "label", &.{}),
    });
    try tt.expect(s.on);
    t.clone(0, 1, NONE); // window 1, row 2, label 3, label 4
    t.attr(3, 0, compile.HOLE_ATTR, "class", "x", false);
    s.update(.{ .width = 800, .height = 600 });
    const row = t.node(2);
    // The typed `pad` (a later inline item) beats the inline CSS and the sheet.
    try tt.expectEqual([4]f32{ 2, 2, 2, 2 }, row.style.pad);
    try tt.expectEqual(@as(f32, 4), row.style.gap);
    try tt.expectEqualStrings("surface", row.style.bg.token);
    try tt.expectEqual(@as(f32, 1), row.style.border.?.px);
    try tt.expectEqual([4]u8{ 255, 0, 0, 255 }, row.style.border.?.color.rgba);
    try tt.expectEqual([4]f32{ 4, 4, 0, 0 }, row.style.radii.?);
    // `:hover` sampled into the hover props.
    try tt.expectEqual([4]u8{ 255, 0, 0, 255 }, row.style.hover.bg.rgba);
    try tt.expectEqual(@as(f32, 50), row.style.hover.opacity.?);
    const lab = t.node(3);
    try tt.expectEqual([4]u8{ 0, 0, 255, 255 }, lab.style.fg.rgba);
    try tt.expect(lab.style.bold.?);
    try tt.expectEqual(@as(f32, 0.5), lab.style.text_align);
    try tt.expectEqual(@as(f32, 20 * cap_ratio), lab.style.font_size.?);
    try tt.expectEqual(@as(?f32, null), t.node(4).style.font_size);
    // Diagnostics: the unsupported winner, the unknown Tailwind-like class.
    try tt.expect(std.mem.indexOf(u8, t.checks.items, "letter-spacing") != null);
    try tt.expect(std.mem.indexOf(u8, t.checks.items, "class \"bg-teal-450\"") != null);
    // A class hole: display none; the node only (the class is a subject class).
    t.attr(3, 0, compile.HOLE_ATTR, "class", "gone", false);
    s.update(.{ .width = 800, .height = 600 });
    try tt.expect(lab.style.css_display_none);
    try tt.expectEqual(@as(?bool, null), lab.style.bold);
    // Structure: removing the first label makes the second the first child.
    t.remove(3, 3);
    s.update(.{ .width = 800, .height = 600 });
    try tt.expectEqual(@as(f32, 20 * cap_ratio), t.node(4).style.font_size.?);
    // Sharing and stats.
    try tt.expect(s.stats.restyles >= 5);
}

test "styler: a window without sheets keeps typed styles; tailwind-like classes" {
    try tt.expect(tailwindLike("hover:bg-slate-50"));
    try tt.expect(tailwindLike("p-4"));
    try tt.expect(tailwindLike("flex"));
    try tt.expect(!tailwindLike("todo"));
    try tt.expect(!tailwindLike("remove"));
    var t = try Tree.init(tt.allocator);
    defer t.deinit();
    var s = Styler.init(tt.allocator, &t);
    defer s.deinit();
    s.attach();
    const row_attrs = [_]compile.AttrDesc{.{ .code = compile.STATIC, .name = "pad", .value = "3" }};
    tmplOf(&t, 0, &.{ desc(.element, NONE, "window", &.{}), desc(.element, 0, "row", &row_attrs) });
    t.clone(0, 1, NONE);
    s.update(.{});
    try tt.expect(!s.on);
    try tt.expectEqual([4]f32{ 3, 3, 3, 3 }, t.node(2).style.pad);
    try tt.expect(t.node(2).css.computed == null);
}
