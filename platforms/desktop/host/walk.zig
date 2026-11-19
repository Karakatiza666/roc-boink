//! The DVUI walk and the dispatch of the desktop host (docs/gpu/DESIGN.md 6.10, 6.11;
//! round2-ui.md 3 and 5; phase 8). Once per frame, between `Window.begin` and
//! `Window.end`, `walk` turns the retained tree (`tree.zig`) into DVUI calls, one call
//! site per node kind. It never runs Roc and never changes the tree's structure: it
//! reads cells and writes only host-only state (`hovered`, the `edit` buffer through
//! DVUI, the dirty flags, which it clears).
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
//! - **Disabled** (`disabled_of`): DVUI has none; the host grays a button, takes the
//!   widget out of the tab order and drops its results.
//! - **Text entry sync** (6.11, `syncValue`): the entry edits the node's `edit` buffer;
//!   a changed `value` cell is spliced in before `processEvents` (common prefix and
//!   suffix kept, caret mapped), and the splice is never echoed as `input`.
//!
//! v1 kinds (phase 8): window, column, row, text, label, button, text_input
//! (text_area), checkbox, spacer, separator, scroll (no culling), slider and select
//! (drawn; the scripts drive them by synthetic results), with gap, align, Px/Fill,
//! padding, colors (tokens from the window's `theme`), border, radius, font size,
//! weight and `hover:bg`. `flow`, `stack`, `grid` and unknown tags walk as a column;
//! `image` and `icon` draw nothing yet (phases 9 and 15).
const std = @import("std");
const dvui = @import("dvui");
const tree_mod = @import("tree.zig");
const props = @import("props.zig");

const Tree = tree_mod.Tree;
const Node = tree_mod.Node;
const NONE = tree_mod.NONE;

/// A widget result, run after the walk.
pub const Record = struct {
    node: u32,
    block: u32,
    handler: u32,
    event: []const u8,
    /// Frame arena.
    data: []const u8,
    /// `event tag#id data`, frame arena (the dispatch log).
    line: []const u8,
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
};

const Ctx = struct {
    dir: dvui.enums.Direction = .vertical,
    align_items: props.Align = .start,
    /// The gap before this child (0 for the first).
    lead: f32 = 0,
    fg: ?dvui.Color = null,
    font: ?dvui.Font = null,
    /// The nearest window's `theme` (`name=#rrggbbaa;...`).
    theme: []const u8 = "",
};

pub const Walker = struct {
    gpa: std.mem.Allocator,
    tree: *Tree,
    arena: std.heap.ArenaAllocator,
    queue: std.ArrayList(Record) = .empty,
    synthetic: std.ArrayList(Synthetic) = .empty,
    stats: Stats = .{},
    /// One line per record run (or dropped, with a ` (dropped)` suffix) since `clearLog`.
    log: std.ArrayList(u8) = .empty,
    /// Hole calls of the records run since `clearLog` (the engine's per-refresh counts summed).
    calls: u32 = 0,
    /// The (node, event) of each record run since `clearLog`.
    ran: std.ArrayList(struct { u32, []const u8 }) = .empty,

    pub fn init(gpa: std.mem.Allocator, tree: *Tree) Walker {
        return .{ .gpa = gpa, .tree = tree, .arena = .init(gpa) };
    }

    pub fn deinit(w: *Walker) void {
        w.queue.deinit(w.gpa);
        for (w.synthetic.items) |s| w.gpa.free(s.data);
        w.synthetic.deinit(w.gpa);
        w.log.deinit(w.gpa);
        w.ran.deinit(w.gpa);
        w.arena.deinit();
    }

    pub fn clearLog(w: *Walker) void {
        w.log.clearRetainingCapacity();
        w.ran.clearRetainingCapacity();
        w.calls = 0;
    }

    fn oom() noreturn {
        @panic("walk: out of memory");
    }

    fn node(w: *Walker, h: u32) *Node {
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
        w.stats.frames += 1;
        const root = w.node(0);
        root.dirty = .{};
        var c = root.first;
        while (c != NONE) : (c = w.node(c).next) w.walkNode(c, .{});
        w.tree.dirty = false;
    }

    fn walkChildren(w: *Walker, h: u32, ctx: Ctx) void {
        var c = w.node(h).first;
        var first = true;
        while (c != NONE) : (c = w.node(c).next) {
            var cc = ctx;
            // Zero-size nodes take no gap.
            if (first or !drawn(w.node(c).kind)) cc.lead = 0;
            if (drawn(w.node(c).kind)) first = false;
            w.walkNode(c, cc);
        }
    }

    fn drawn(k: tree_mod.Kind) bool {
        return switch (k) {
            .anchor, .sub, .task, .option, .image, .icon => false,
            else => true,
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

    fn arenaTag(w: *Walker, h: u32) []const u8 {
        return std.fmt.allocPrint(w.arena.allocator(), "n{d}", .{h}) catch oom();
    }

    /// The text of `h` and its descendants, in the frame arena.
    fn joined(w: *Walker, h: u32) []const u8 {
        var list: std.ArrayList(u8) = .empty;
        w.tree.textOf(h, &list);
        defer list.deinit(w.tree.gpa);
        return w.arena.allocator().dupe(u8, list.items) catch oom();
    }

    fn push(w: *Walker, h: u32, event: []const u8, data: []const u8) void {
        const n = w.node(h);
        if (n.flags.disabled) {
            w.stats.disabled += 1;
            return;
        }
        const hd = w.tree.handlerOf(h, event) orelse return; // no handler: nothing runs
        const a = w.arena.allocator();
        const id = w.tree.attrOf(h, "id");
        const line = std.fmt.allocPrint(a, "{s} {s}{s}{s}{s}{s}", .{
            event,                                  w.tree.tagOf(h),
            if (id != null) "#" else "",            id orelse "",
            if (data.len > 0) " " else "",          data,
        }) catch oom();
        w.queue.append(w.gpa, .{ .node = h, .block = hd.block, .handler = hd.index, .event = event, .data = a.dupe(u8, data) catch oom(), .line = line }) catch oom();
    }

    fn resolve(c: props.Color, theme: []const u8) ?dvui.Color {
        switch (c) {
            .none => return null,
            .rgba => |v| return .{ .r = v[0], .g = v[1], .b = v[2], .a = v[3] },
            .token => |name| {
                var it = std.mem.splitScalar(u8, theme, ';');
                while (it.next()) |entry| {
                    const eq = std.mem.indexOfScalar(u8, entry, '=') orelse continue;
                    if (!std.mem.eql(u8, entry[0..eq], name)) continue;
                    const v = props.color(entry[eq + 1 ..]) orelse return null;
                    return switch (v) {
                        .rgba => |x| .{ .r = x[0], .g = x[1], .b = x[2], .a = x[3] },
                        else => null,
                    };
                }
                return null; // an unthemed token: the DVUI default (phase 9 checks it)
            },
        }
    }

    fn fontOf(s: *const props.Style, ctx: Ctx) ?dvui.Font {
        if (s.font_size == null and !s.bold and !s.italic) return ctx.font;
        var f = ctx.font orelse dvui.Font.theme(.body);
        if (s.font_size) |sz| f = f.withSize(sz);
        if (s.bold) f = f.withWeight(.bold);
        if (s.italic) f = f.withStyle(.italic);
        return f;
    }

    fn childCtx(n: *const Node, ctx: Ctx, dir: dvui.enums.Direction) Ctx {
        const s = &n.style;
        return .{
            .dir = dir,
            .align_items = s.align_items orelse .start,
            .lead = s.gap,
            .fg = resolve(s.fg, ctx.theme) orelse ctx.fg,
            .font = fontOf(s, ctx),
            .theme = ctx.theme,
        };
    }

    /// Props to `dvui.Options`. Margins are 0 except the gap lead, so DVUI's default
    /// widget margins never leak into the layout. Sizes are border-box.
    fn options(w: *Walker, h: u32, ctx: Ctx) dvui.Options {
        const n = w.node(h);
        const s = &n.style;
        var o: dvui.Options = .{ .id_extra = (@as(usize, n.gen) << 32) | h, .tag = w.arenaTag(h), .margin = .{} };
        if (ctx.lead > 0) o.margin = if (ctx.dir == .vertical) .{ .y = ctx.lead } else .{ .x = ctx.lead };
        const bpx: f32 = if (s.border) |b| b.px else 0;
        const frame_w = s.pad[0] + s.pad[2] + 2 * bpx;
        const frame_h = s.pad[1] + s.pad[3] + 2 * bpx;
        var ex_h = false;
        var ex_v = false;
        var min: dvui.Size = .{};
        var max: dvui.Options.MaxSize = .{ .w = dvui.max_float_safe, .h = dvui.max_float_safe };
        var has_min = false;
        var has_max = false;
        switch (s.width) {
            .fit => {},
            .fill => ex_h = true,
            .px => |v| {
                min.w = @max(0, v - frame_w);
                max.w = min.w;
                has_min = true;
                has_max = true;
            },
        }
        switch (s.height) {
            .fit => {},
            .fill => ex_v = true,
            .px => |v| {
                min.h = @max(0, v - frame_h);
                max.h = min.h;
                has_min = true;
                has_max = true;
            },
        }
        if (s.min[0]) |v| {
            min.w = @max(min.w, v - frame_w);
            has_min = true;
        }
        if (s.min[1]) |v| {
            min.h = @max(min.h, v - frame_h);
            has_min = true;
        }
        if (s.max[0]) |v| {
            max.w = @max(0, v - frame_w);
            has_max = true;
        }
        if (s.max[1]) |v| {
            max.h = @max(0, v - frame_h);
            has_max = true;
        }
        // The parent's cross-axis alignment (or this node's `align_self`) as gravity,
        // or a cross-axis expand for `stretch`.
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
        o.expand = if (ex_h and ex_v) .both else if (ex_h) .horizontal else if (ex_v) .vertical else .none;
        if (has_min) o.min_size_content = min;
        if (has_max) o.max_size_content = max;
        if (s.pad[0] != 0 or s.pad[1] != 0 or s.pad[2] != 0 or s.pad[3] != 0) o.padding = .{ .x = s.pad[0], .y = s.pad[1], .w = s.pad[2], .h = s.pad[3] };
        if (s.border) |b| {
            o.border = .all(b.px);
            if (resolve(b.color, ctx.theme)) |c| o.color_border = .{ .color = c };
        }
        if (s.radius) |r| o.corners = .all(r);
        if (resolve(s.bg, ctx.theme)) |c| {
            o.color_fill = .{ .color = c };
            o.background = true;
        }
        if (resolve(s.fg, ctx.theme) orelse ctx.fg) |c| o.color_text = .{ .color = c };
        if (fontOf(s, ctx)) |f| o.font = f;
        if (n.flags.disabled) o.tab_index = 0 else if (s.tab_index) |t| o.tab_index = t;
        return o;
    }

    fn walkNode(w: *Walker, h: u32, ctx: Ctx) void {
        const n = w.node(h);
        n.dirty = .{};
        n.flags.mounted_now = false;
        switch (n.kind) {
            .anchor, .sub, .task, .option, .image, .icon => return,
            else => {},
        }
        w.stats.walked += 1;
        switch (n.kind) {
            .anchor, .sub, .task, .option, .image, .icon, .root => {},
            .window => {
                var cc = ctx;
                if (n.style.theme) |t| cc.theme = t;
                var o = w.options(h, cc);
                o.expand = .both;
                var b: dvui.BoxWidget = undefined;
                b.init(@src(), .{ .dir = .vertical }, o);
                b.drawBackground();
                w.walkChildren(h, childCtx(n, cc, .vertical));
                b.deinit();
            },
            .column, .row, .flow, .stack, .grid, .unknown => w.walkBox(h, ctx, if (n.kind == .row) .horizontal else .vertical),
            .scroll => {
                const o = w.options(h, ctx);
                const sa = dvui.scrollArea(@src(), .{
                    .vertical = if (n.style.axis == .x) .none else .auto,
                    .horizontal = if (n.style.axis == .y) .none else .auto,
                }, o);
                var b: dvui.BoxWidget = undefined;
                b.init(@src(), .{ .dir = .vertical }, .{ .id_extra = h, .expand = .horizontal, .margin = .{} });
                w.walkChildren(h, childCtx(n, ctx, .vertical));
                b.deinit();
                sa.deinit();
            },
            .spacer => {
                var o = w.options(h, ctx);
                o.expand = if (ctx.dir == .vertical) .vertical else .horizontal;
                _ = dvui.spacer(@src(), o);
            },
            .separator => {
                var o = w.options(h, ctx);
                o.expand = if (ctx.dir == .vertical) .horizontal else .vertical;
                _ = dvui.separator(@src(), o);
            },
            .text => {
                const s = if (n.pkind == .hole_text) n.text.items else w.tree.protoOf(h).name;
                dvui.labelNoFmt(@src(), s, .{}, w.options(h, ctx));
            },
            .label => {
                const s = w.joined(h);
                w.clearBelow(h);
                dvui.labelNoFmt(@src(), s, .{}, w.options(h, ctx));
            },
            .button => {
                var o = w.options(h, ctx);
                if (resolve(n.style.hover.bg, ctx.theme)) |c| o.color_fill_hover = .{ .color = c };
                if (resolve(n.style.pressed.bg, ctx.theme)) |c| o.color_fill_press = .{ .color = c };
                var bw: dvui.ButtonWidget = undefined;
                bw.init(@src(), .{ .grayed = n.flags.disabled }, o);
                bw.processEvents();
                bw.drawBackground();
                // Children (usually one text) are centered, in the button's text color.
                var cc = childCtx(n, ctx, .horizontal);
                cc.align_items = .center;
                if (bw.style().color_text) |ct| cc.fg = ct.toColor();
                w.walkChildren(h, cc);
                bw.drawFocus();
                const clicked = bw.clicked();
                bw.deinit();
                if (clicked) w.push(h, "click", "");
            },
            .checkbox => {
                var v = n.flags.checked; // a copy: the model owns `checked`
                const label: ?[]const u8 = if (n.first != NONE) w.joined(h) else null;
                w.clearBelow(h);
                if (dvui.checkbox(@src(), &v, label, w.options(h, ctx))) w.push(h, "change", if (v) "true" else "false");
            },
            .text_input, .text_area => w.walkEntry(h, ctx),
            .slider => {
                n.flags.value_dirty = false;
                const lo = n.style.lo;
                const hi = n.style.hi;
                const span = hi - lo;
                var f: f32 = if (span > 0) @floatCast(std.math.clamp((n.number - lo) / span, 0, 1)) else 0;
                if (dvui.slider(@src(), .{ .fraction = &f }, w.options(h, ctx))) {
                    var v = lo + @as(f64, f) * span;
                    if (n.style.step) |st| if (st > 0) {
                        v = lo + @round((v - lo) / st) * st;
                    };
                    w.push(h, "change", std.fmt.allocPrint(w.arena.allocator(), "{d}", .{v}) catch oom());
                }
            },
            .select => {
                n.flags.value_dirty = false;
                var entries: std.ArrayList([]const u8) = .empty;
                var keys: std.ArrayList([]const u8) = .empty;
                const a = w.arena.allocator();
                var choice: usize = 0;
                var c = n.first;
                while (c != NONE) : (c = w.node(c).next) {
                    if (w.node(c).kind != .option) continue;
                    const key = w.node(c).style.key orelse "";
                    if (std.mem.eql(u8, key, n.value.items)) choice = keys.items.len;
                    keys.append(a, key) catch oom();
                    entries.append(a, w.joined(c)) catch oom();
                }
                w.clearBelow(h);
                if (dvui.dropdown(@src(), entries.items, .{ .choice = &choice }, .{}, w.options(h, ctx)) and choice < keys.items.len) {
                    w.push(h, "change", keys.items[choice]);
                }
            },
        }
    }

    /// `column`, `row` (and, until phase 9, `flow`, `stack`, `grid`): a box. A
    /// container with a `click` handler or a `hover:` background checks for a click
    /// and hover AFTER its children (innermost wins); hover is last frame's.
    fn walkBox(w: *Walker, h: u32, ctx: Ctx, dir: dvui.enums.Direction) void {
        const n = w.node(h);
        var o = w.options(h, ctx);
        const hover_bg = resolve(n.style.hover.bg, ctx.theme);
        const clickable = w.tree.handlerOf(h, "click") != null;
        const hoverable = hover_bg != null or w.tree.handlerOf(h, "hover") != null;
        if (hover_bg != null) o.background = true;
        var b: dvui.BoxWidget = undefined;
        b.init(@src(), .{ .dir = dir }, o);
        const fill: ?dvui.ColorOrGradient = if (n.flags.hovered and hover_bg != null) .{ .color = hover_bg.? } else null;
        b.data().borderAndBackground(.{ .fill_color = fill });
        w.walkChildren(h, childCtx(n, ctx, dir));
        if (clickable or hoverable) {
            var hovered = false;
            if (dvui.clicked(b.data(), .{ .hovered = &hovered, .hover_cursor = if (clickable) .hand else null })) {
                w.push(h, "click", "");
            }
            const nn = w.node(h);
            if (hovered != nn.flags.hovered) {
                nn.flags.hovered = hovered;
                w.push(h, "hover", if (hovered) "true" else "false");
                dvui.refresh(null, @src(), b.data().id);
            }
        }
        b.deinit();
    }

    fn walkEntry(w: *Walker, h: u32, ctx: Ctx) void {
        const n = w.node(h);
        var o = w.options(h, ctx);
        if (n.flags.disabled) o.tab_index = 0;
        const multi = n.kind == .text_area;
        var te: dvui.TextEntryWidget = undefined;
        te.init(@src(), .{
            .text = .{ .array_list = .{ .backing = &n.edit, .allocator = w.tree.gpa } },
            .placeholder = n.style.placeholder,
            .password_char = if (n.style.password) "\u{2022}" else null,
            .multiline = multi,
            .break_lines = multi,
        }, o);
        if (n.flags.value_dirty) {
            n.flags.value_dirty = false;
            if (syncValue(&te, n.value.items)) w.stats.splices += 1;
        }
        te.processEvents();
        te.draw();
        const changed = te.text_changed;
        const enter = te.enter_pressed and !multi;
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
        if (changed) w.push(h, "input", n.edit.items);
        if (enter) w.push(h, "submit", "");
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
                s.event,                        w.tree.tagOf(s.node),
                if (id != null) "#" else "",    id orelse "",
                if (s.data.len > 0) " " else "", s.data,
            }) catch oom();
            w.queue.append(w.gpa, .{ .node = s.node, .block = hd.block, .handler = hd.index, .event = s.event, .data = a.dupe(u8, s.data) catch oom(), .line = line }) catch oom();
        }
        w.synthetic.clearRetainingCapacity();
        var ran: usize = 0;
        for (w.queue.items) |r| {
            if (E.dispatch(r.block, r.handler, r.data)) {
                ran += 1;
                w.stats.dispatched += 1;
                w.calls += E.STAT_CALLS;
                w.ran.append(w.gpa, .{ r.node, r.event }) catch oom();
                w.log.print(w.gpa, "{s}\n", .{r.line}) catch oom();
            } else {
                w.stats.dropped += 1;
                w.log.print(w.gpa, "{s} (dropped)\n", .{r.line}) catch oom();
            }
        }
        w.queue.clearRetainingCapacity();
        return ran;
    }
};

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
