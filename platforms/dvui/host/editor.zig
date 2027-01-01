//! `<code_editor>`: DVUI's text entry with what a code editor needs around it. Only
//! `roc_editor` (hosted.zig) refers to this file, so the linker drops it from an app whose
//! `main` has no `editor` field.
//!
//! What crosses to Roc for one letter is its `Edit` (editwire.zig), not the text. The app
//! answers with its new text, spans and marks before the next frame. Until then this file
//! moves the spans and marks that it has along with the text.
//!
//! The buffer of the text entry is `Node.edit` and the text of the app is `Node.value`. They
//! are equal at the start of each frame, except while an input method composes: an edit that
//! the app did not take is undone here.

const std = @import("std");
const dvui = @import("dvui");
const walk = @import("walk.zig");
const widgets = @import("widgets.zig");
const windows = @import("windows.zig");
const wire = @import("editwire.zig");

const Walker = walk.Walker;
const gpa = std.heap.c_allocator;

fn oom() noreturn {
    @import("roc.zig").guard.fatal("out of memory");
}

/// The columns between two tab stops.
const tab_columns = 4;
/// The space on each side of the line numbers.
const gutter_pad = 8;

/// An editor's state between frames, by its node.
const State = struct {
    gen: u32,
    /// The texts of the holes that `spans`, `marks` and the selection were read from.
    raw_spans: std.ArrayList(u8) = .empty,
    raw_marks: std.ArrayList(u8) = .empty,
    raw_selection: std.ArrayList(u8) = .empty,
    /// Moved along with each edit.
    spans: std.ArrayList(wire.Span) = .empty,
    marks: std.ArrayList(wire.Mark) = .empty,
    /// The selection that the app knows.
    told: wire.Selection = .{ .anchor = 0, .caret = 0 },
    /// The app was told of an edit, so its text must be this one in the next frame.
    asked: bool = false,
    /// Escape was the last key: the next Tab leaves the editor.
    tab_leaves: bool = false,
    lines: usize = 1,
    font: dvui.Font = .{},
    padding: dvui.Rect = .{},
    drawn: bool = false,
    /// Keys and texts that wait for the frame in which the caret has moved (`process`).
    waiting: std.ArrayList(dvui.Event.EventTypes) = .empty,

    fn deinit(st: *State) void {
        for (st.waiting.items) |e| freeWaiting(e);
        inline for (.{ "raw_spans", "raw_marks", "raw_selection", "spans", "marks", "waiting" }) |f| @field(st, f).deinit(gpa);
    }
};

var states: std.AutoHashMapUnmanaged(u32, State) = .empty;

fn stateFor(w: *Walker, h: u32) *State {
    const gen = w.node(h).gen;
    const e = states.getOrPut(gpa, h) catch oom();
    if (e.found_existing and e.value_ptr.gen == gen) return e.value_ptr;
    if (e.found_existing) e.value_ptr.deinit();
    e.value_ptr.* = .{ .gen = gen };
    dropDead(w);
    return states.getPtr(h).?;
}

/// Drops the states of editors that are gone, when a new one starts.
fn dropDead(w: *Walker) void {
    var dead: std.ArrayList(u32) = .empty;
    defer dead.deinit(gpa);
    var it = states.iterator();
    while (it.next()) |e| {
        const n = w.node(e.key_ptr.*);
        if (!n.live or n.gen != e.value_ptr.gen) dead.append(gpa, e.key_ptr.*) catch oom();
    }
    for (dead.items) |h| {
        states.getPtr(h).?.deinit();
        _ = states.remove(h);
    }
}

pub fn walkEditor(w: *Walker, h: u32, ctx: walk.Ctx) void {
    const n = w.node(h);
    const st = stateFor(w, h);
    var o = w.options(h, ctx);
    if (n.flags.focused) Walker.applyState(&o, Walker.stateOf(&n.style, false, true, false, false, ctx.tokens), ctx.tokens, n.kind);
    if (n.flags.disabled) o.tab_index = 0;
    if (n.style.font == null) o.font = o.fontGet().withFamily(windows.family("@mono"));
    const font = o.fontGet();
    const digit = font.textSize("0").w;
    const gutter = digit * @as(f32, @floatFromInt(@max(2, std.fmt.count("{d}", .{st.lines})))) + 2 * gutter_pad;
    var margin = o.margin orelse dvui.Rect{};
    margin.x += gutter;
    o.margin = margin;
    if (o.min_size_content) |*m| m.w = @max(0, m.w - gutter);
    if (o.max_size_content) |*m| m.w = @max(0, m.w - gutter);

    const padding = o.padding orelse dvui.TextEntryWidget.defaults.paddingGet();
    const same_layout = st.drawn and std.meta.eql(st.font, font) and std.meta.eql(st.padding, padding);
    st.font = font;
    st.padding = padding;
    st.drawn = true;
    var te: dvui.TextEntryWidget = undefined;
    te.init(@src(), .{
        .text = .{ .array_list = .{ .backing = &n.edit, .allocator = w.tree.gpa, .limit = std.math.maxInt(usize) } },
        .multiline = true,
        .break_lines = false,
        .cache_layout = same_layout,
    }, o);
    if (widgets.composing(te.data().id)) |c| n.flags.composing = c;
    if (!n.flags.composing) {
        takeText(&te, st, n.value.items, n.flags.value_dirty);
        n.flags.value_dirty = false;
        st.asked = false;
    }
    takeHoles(w, h, &te, st);

    // The fields `text_changed_*` tell DVUI what to lay out again: all changes of the frame.
    // The spans need the changes of the events alone, so those are read apart and added back.
    const before = .{ te.text_changed_start, te.text_changed_end, te.text_changed_added };
    te.text_changed_start = std.math.maxInt(usize);
    te.text_changed_end = 0;
    te.text_changed_added = 0;
    te.text_changed = false;
    process(&te, st, indentOf(n));
    const changed = te.text_changed;
    const typed_at = te.text_changed_start;
    const removed_len = te.text_changed_end -| te.text_changed_start;
    const added_len: usize = if (changed) @intCast(@as(i64, @intCast(removed_len)) + te.text_changed_added) else 0;
    te.text_changed_start, te.text_changed_end, te.text_changed_added = before;
    if (changed) {
        te.textChanged(typed_at, typed_at + removed_len, @as(i64, @intCast(added_len)) - @as(i64, @intCast(removed_len)));
        move(st, typed_at, removed_len, added_len);
    }
    if (changed or st.lines == 1) st.lines = 1 + std.mem.count(u8, te.textGet(), "\n");

    draw(w, &te, st, if (changed) .{ typed_at, typed_at + added_len } else .{ 0, 0 }, gutter);

    // The drawing moved the caret, and `told` is where it was before.
    if (stepOverCr(te.textGet(), te.textLayout.selection, st.told.caret)) dvui.refresh(null, @src(), te.data().id);
    const sel = selectionOf(&te);
    const text = te.textGet();
    const change = if (changed and !n.flags.composing) wire.diff(n.value.items, text, te.textLayout.selection.end) else null;
    te.deinit();
    if (n.flags.disabled) {
        n.flags.value_dirty = true;
        return;
    }
    if (n.flags.composing) return;
    if (change) |c| if (c.removed.len + c.added.len > 0) {
        const data = wire.editText(w.arena.allocator(), c) catch oom();
        st.asked = w.tree.handlerOf(h, "input") != null or w.tree.handlerOf(h, "edit") != null;
        w.push(h, "input", data);
        w.push(h, "edit", data);
    };
    if (!std.meta.eql(sel, st.told)) {
        st.told = sel;
        w.push(h, "select", std.fmt.allocPrint(w.arena.allocator(), "{d} {d}", .{ sel.anchor, sel.caret }) catch oom());
    }
}

/// The spaces of one indent, 0 for a tab.
fn indentOf(n: anytype) usize {
    return @intFromFloat(std.math.clamp(n.style.indent orelse 0, 0, 16));
}

fn selectionOf(te: *dvui.TextEntryWidget) wire.Selection {
    const s = te.textLayout.selection;
    return .{ .anchor = if (s.cursor == s.start) s.end else s.start, .caret = s.cursor };
}

fn select(te: *dvui.TextEntryWidget, sel: wire.Selection) void {
    const s = te.textLayout.selection;
    s.cursor = sel.caret;
    s.start = @min(sel.anchor, sel.caret);
    s.end = @max(sel.anchor, sel.caret);
}

// ---------------------------------------------------------------- what the app says

/// The app's text into the buffer. `written`: the app wrote it. Else only an edit that the app
/// was told of and did not take is undone.
fn takeText(te: *dvui.TextEntryWidget, st: *State, want: []const u8, written: bool) void {
    if (!written and (!st.asked or walk.specMutant("dvui-editor-keeps-refused"))) return;
    if (std.mem.eql(u8, te.textGet(), want)) return;
    const sel = selectionOf(te);
    const c = wire.diff(te.textGet(), want, 0);
    const removed_len = c.removed.len;
    replace(te, c.at, removed_len, c.added);
    select(te, .{ .anchor = wire.moved(sel.anchor, c.at, removed_len, c.added.len), .caret = wire.moved(sel.caret, c.at, removed_len, c.added.len) });
    move(st, c.at, removed_len, c.added.len);
    st.lines = 1 + std.mem.count(u8, want, "\n");
    // A refused edit cut the spans in its removed bytes: the app's own are read again.
    if (!written) {
        st.raw_spans.clearRetainingCapacity();
        st.raw_marks.clearRetainingCapacity();
        st.spans.clearRetainingCapacity();
        st.marks.clearRetainingCapacity();
    }
}

/// The spans, marks and selection of the holes that changed.
fn takeHoles(w: *Walker, h: u32, te: *dvui.TextEntryWidget, st: *State) void {
    const s = &w.node(h).style;
    if (fresh(&st.raw_spans, s.spans orelse "")) {
        st.spans.clearRetainingCapacity();
        if (!(wire.spans(gpa, st.raw_spans.items, &st.spans) catch oom())) w.tree.check("<code_editor> spans: bad value", .{});
    }
    if (fresh(&st.raw_marks, s.marks orelse "")) {
        st.marks.clearRetainingCapacity();
        if (!(wire.marks(gpa, st.raw_marks.items, &st.marks) catch oom())) w.tree.check("<code_editor> marks: bad value", .{});
    }
    if (fresh(&st.raw_selection, s.selection orelse "")) {
        const want = wire.selection(st.raw_selection.items) orelse return w.tree.check("<code_editor> selection: bad value \"{s}\"", .{st.raw_selection.items});
        // An app that stores what `select` told it says it again here. When it changed the text too,
        // that place is old, and the caret has moved with the text.
        if (std.meta.eql(want, st.told) and !walk.specMutant("dvui-editor-obeys-echo")) return;
        const text = te.textGet();
        const sel: wire.Selection = .{ .anchor = wire.floorChar(text, want.anchor), .caret = wire.floorChar(text, want.caret) };
        if (std.meta.eql(sel, selectionOf(te))) return;
        select(te, sel);
        st.told = sel;
        te.textLayout.scroll_to_cursor = true;
        // The height of a new text is known only after this frame, and cuts the scroll of this one.
        te.textLayout.scroll_to_cursor_next_frame = true;
    }
}

/// `raw` becomes `now`; true when they differed.
fn fresh(raw: *std.ArrayList(u8), now: []const u8) bool {
    if (std.mem.eql(u8, raw.items, now)) return false;
    raw.clearRetainingCapacity();
    raw.appendSlice(gpa, now) catch oom();
    return true;
}

fn move(st: *State, at: usize, removed_len: usize, added_len: usize) void {
    for (st.spans.items) |*s| {
        s.start = wire.moved(s.start, at, removed_len, added_len);
        s.end = wire.moved(s.end, at, removed_len, added_len);
    }
    for (st.marks.items) |*m| {
        m.start = wire.moved(m.start, at, removed_len, added_len);
        m.end = wire.moved(m.end, at, removed_len, added_len);
    }
}

// ---------------------------------------------------------------- edits

/// `new` in place of `removed_len` bytes at `at`, with its `\r` (`textTyped` drops them). The
/// caller sets the selection.
fn replace(te: *dvui.TextEntryWidget, at: usize, removed_len: usize, new: []const u8) void {
    const old_len = te.len;
    const end = at + removed_len;
    if (removed_len > 0) te.textChangedRemoved(at, end);
    if (new.len > 0) te.textChangedAdded(at, new.len);
    const al = te.init_opts.text.array_list;
    // One byte more: DVUI ends the text with a 0.
    al.backing.ensureTotalCapacity(al.allocator, old_len - removed_len + new.len + 1) catch oom();
    te.text = al.backing.items.ptr[0..al.backing.capacity];
    @memmove(te.text[at + new.len ..][0 .. old_len - end], te.text[end..old_len]);
    @memcpy(te.text[at..][0..new.len], new);
    te.setLen(old_len - removed_len + new.len);
    dvui.refresh(null, @src(), te.data().id);
}

/// `new` in place of the selection, the caret after it.
fn insert(te: *dvui.TextEntryWidget, new: []const u8) void {
    const s = te.textLayout.selectionGet(te.len);
    const at = s.start;
    replace(te, at, s.end - s.start, new);
    select(te, .{ .anchor = at + new.len, .caret = at + new.len });
    if (std.mem.indexOfScalar(u8, new, '\n') != null) te.textLayout.selection.affinity = .after;
    te.textLayout.scroll_to_cursor_next_frame = true;
}

/// The events of the frame. DVUI moves the caret while it draws, one kind of move in a frame,
/// and drops or misplaces a key that comes in the same frame after an arrow key. After a slow
/// update of the app many keys come in one frame, so the keys after a move wait for the next one.
fn process(te: *dvui.TextEntryWidget, st: *State, indent: usize) void {
    var waited = st.waiting;
    st.waiting = .empty;
    defer {
        for (waited.items) |e| freeWaiting(e);
        waited.deinit(gpa);
    }
    for (waited.items) |evt| {
        var e: dvui.Event = .{ .evt = evt };
        take(te, st, indent, &e);
    }
    for (dvui.events()) |*e| {
        if (te.matchEvent(e)) take(te, st, indent, e);
    }
    if (st.waiting.items.len > 0) dvui.refresh(null, @src(), te.data().id);
}

fn take(te: *dvui.TextEntryWidget, st: *State, indent: usize, e: *dvui.Event) void {
    const waits = switch (e.evt) {
        .key => |k| k.action != .up and !k.code.isModifier(),
        .text => true,
        else => false,
    };
    if (waits and !walk.specMutant("dvui-editor-one-frame") and (st.waiting.items.len > 0 or te.textLayout.sel_move != .none)) {
        st.waiting.append(gpa, keep(e.evt)) catch oom();
        e.handle(@src(), te.data());
        return;
    }
    if (e.evt == .key and key(te, st, indent, e.evt.key)) return e.handle(@src(), te.data());
    te.processEvent(e);
}

fn keep(evt: dvui.Event.EventTypes) dvui.Event.EventTypes {
    var copy = evt;
    if (copy == .text and copy.text.action == .value) copy.text.action.value.txt = gpa.dupe(u8, copy.text.action.value.txt) catch oom();
    return copy;
}

fn freeWaiting(evt: dvui.Event.EventTypes) void {
    if (evt == .text and evt.text.action == .value) gpa.free(evt.text.action.value.txt);
}

/// The keys that a code editor has and a text entry does not. True: the key is done.
fn key(te: *dvui.TextEntryWidget, st: *State, indent: usize, k: dvui.Event.Key) bool {
    if (k.action == .up or k.code.isModifier()) return false;
    const leaves = st.tab_leaves;
    st.tab_leaves = k.code == .escape;
    const plain = !(k.mod.has(.lcontrol) or k.mod.has(.rcontrol) or k.mod.has(.lalt) or k.mod.has(.ralt) or k.mod.has(.lcommand) or k.mod.has(.rcommand));
    if (!plain) return false;
    switch (k.code) {
        .tab => {
            if (leaves) return false;
            const back = k.mod.has(.lshift) or k.mod.has(.rshift);
            const s = te.textLayout.selectionGet(te.len);
            if (back or std.mem.indexOfScalar(u8, te.textGet()[s.start..s.end], '\n') != null) {
                indentLines(te, indent, back);
            } else {
                const line = te.textGet()[lineStart(te.textGet(), s.start)..s.start];
                const column = std.unicode.utf8CountCodepoints(line) catch line.len;
                insert(te, if (indent == 0) "\t" else spaces[0 .. indent - column % indent]);
            }
            return true;
        },
        .enter, .kp_enter => {
            const text = te.textGet();
            const caret = te.textLayout.selectionGet(te.len).start;
            const start = lineStart(text, caret);
            var end = start;
            while (end < caret and (text[end] == ' ' or text[end] == '\t')) end += 1;
            const crlf = start >= 2 and text[start - 2] == '\r';
            var buf: std.ArrayList(u8) = .empty;
            defer buf.deinit(gpa);
            buf.appendSlice(gpa, if (crlf) "\r\n" else "\n") catch oom();
            buf.appendSlice(gpa, text[start..end]) catch oom();
            insert(te, buf.items);
            return true;
        },
        else => return false,
    }
}

const spaces: [16]u8 = @splat(' ');

fn lineStart(text: []const u8, at: usize) usize {
    return if (std.mem.lastIndexOfScalar(u8, text[0..at], '\n')) |nl| nl + 1 else 0;
}

/// One indent more, or less with `back`, for each line that the selection touches. A line that
/// is only touched at its start (the end of a selection of whole lines) is not one of them.
fn indentLines(te: *dvui.TextEntryWidget, indent: usize, back: bool) void {
    const text = te.textGet();
    const s = te.textLayout.selectionGet(te.len);
    const sel = selectionOf(te);
    const from = lineStart(text, s.start);
    const last = if (s.end > s.start and text[s.end - 1] == '\n') s.end - 1 else s.end;
    const to = std.mem.indexOfScalarPos(u8, text, last, '\n') orelse text.len;
    var new: std.ArrayList(u8) = .empty;
    defer new.deinit(gpa);
    var moved = sel;
    var at = from;
    while (at <= to) {
        const eol = @min(to, std.mem.indexOfScalarPos(u8, text, at, '\n') orelse text.len);
        const line = text[at..eol];
        var drop: usize = 0;
        if (back) {
            const most = if (indent == 0) tab_columns else indent;
            if (line.len > 0 and line[0] == '\t') drop = 1 else while (drop < @min(most, line.len) and line[drop] == ' ') drop += 1;
        }
        const add: []const u8 = if (back or std.mem.trimEnd(u8, line, "\r").len == 0) "" else if (indent == 0) "\t" else spaces[0..indent];
        const new_start = from + new.items.len;
        inline for (.{ "anchor", "caret" }) |f| {
            const p = @field(sel, f);
            // A caret at the start of an indented line stays there, so the selection keeps the indent.
            if (p >= at and p <= eol) @field(moved, f) = if (p == at) new_start else new_start + add.len + (p - at -| drop);
            if (p > eol) @field(moved, f) = p + (new_start + add.len + line.len - drop) - eol;
        }
        new.appendSlice(gpa, add) catch oom();
        new.appendSlice(gpa, line[drop..]) catch oom();
        if (eol == to) break;
        new.append(gpa, '\n') catch oom();
        at = eol + 1;
    }
    if (std.mem.eql(u8, new.items, text[from..to])) return;
    replace(te, from, to - from, new.items);
    select(te, moved);
}

/// A caret between `\r` and `\n` moves on in the direction it came from. True: it moved.
fn stepOverCr(text: []const u8, sel: *dvui.TextLayoutWidget.Selection, caret_before: usize) bool {
    var stepped = false;
    if (walk.specMutant("dvui-editor-in-crlf")) return false;
    inline for (.{ "cursor", "start", "end" }) |f| {
        const p = @field(sel, f);
        if (p > 0 and p < text.len and text[p - 1] == '\r' and text[p] == '\n') {
            @field(sel, f) = if (caret_before == p - 1) p + 1 else p - 1;
            stepped = true;
        }
    }
    return stepped;
}

// ---------------------------------------------------------------- drawing

const Line = struct { number: usize, byte: usize, y: f32 };
const MarkRect = struct { mark: usize, rect: dvui.Rect.Physical };

fn rgb(c: u24) dvui.Color {
    return .{ .r = @intCast(c >> 16), .g = @intCast(c >> 8 & 0xFF), .b = @intCast(c & 0xFF) };
}

fn lookColor(s: wire.Span, dark: bool) dvui.Color {
    const pair: [2]u24 = switch (s.look) {
        .keyword => .{ 0x8250DF, 0xC792EA },
        .type => .{ 0x0B7285, 0x7FDBCA },
        .function => .{ 0x0550AE, 0x82AAFF },
        .string => .{ 0x116329, 0xA5D6A7 },
        .number => .{ 0x953800, 0xF7A072 },
        .comment => .{ 0x636C76, 0x8B949E },
        .operator => .{ 0x9A3412, 0xE6B450 },
        .constant => .{ 0xA40E26, 0xFF9CAC },
        .rgb => .{ s.rgb, s.rgb },
    };
    return rgb(pair[@intFromBool(dark)]);
}

fn markColor(k: wire.MarkKind, dark: bool) dvui.Color {
    const pair: [2]u24 = switch (k) {
        .@"error" => .{ 0xCF222E, 0xFF7B72 },
        .warning => .{ 0x9A6700, 0xE3B341 },
        .info => .{ 0x0969DA, 0x79C0FF },
    };
    return rgb(pair[@intFromBool(dark)]);
}

/// The text in runs of one colour, the line numbers and the marks. `typed`: the bytes typed in this frame.
fn draw(w: *Walker, te: *dvui.TextEntryWidget, st: *State, typed: [2]usize, gutter: f32) void {
    const a = w.arena.allocator();
    const dark = dvui.themeGet().dark;
    const tl = &te.textLayout;
    const text = te.textGet();
    const base = te.data().options.strip();
    const font = te.data().options.fontGet();
    const space = font.textSize(" ").w;
    const line_h = font.lineHeight();
    var lines: std.ArrayList(Line) = .empty;
    var under: std.ArrayList(MarkRect) = .empty;

    te.drawBeforeText();
    if (dvui.accesskit_enabled) dvui.currentWindow().accesskit.text_run_parent = te.data().id;
    if (text.len == 0) lines.append(a, .{ .number = 1, .byte = 0, .y = 0 }) catch oom();
    while (tl.bytes_seen < text.len) {
        const region = tl.cacheLayoutNext();
        // The bytes before a region are only counted, not laid out.
        if (region.start > tl.bytes_seen) tl.addText(text[tl.bytes_seen..@min(region.start, text.len)], base);
        const end = @min(region.end, text.len);
        while (tl.bytes_seen < end) {
            const at = tl.bytes_seen;
            const x = tl.insert_pt.x;
            const y = tl.insert_pt.y;
            if (at == 0 or text[at - 1] == '\n') lines.append(a, .{ .number = tl.line + 1, .byte = at, .y = y }) catch oom();
            const run_end = runEnd(text, st, at, end);
            var run = base;
            if (lookAt(st, text, at, typed)) |s| run.color_text = .{ .color = lookColor(s, dark) };
            var width = space;
            if (text[at] == '\t') {
                const stop = tab_columns * space;
                width = (@floor(x / stop + 0.01) + 1) * stop - x;
                // DVUI has no width for a tab: a space, then the rest of the way to the tab stop.
                tl.addText(" ", run);
                const rest = width - (tl.insert_pt.x - x);
                const sel = tl.selection;
                if (rest > 0 and at >= sel.start and at < sel.end) {
                    const color = (dvui.themeGet().text_select orelse dvui.themeGet().color(.highlight, .fill)).opacity(0.75);
                    tl.screenRectScale(.{ .x = tl.insert_pt.x, .y = y, .w = rest, .h = line_h }).r.fill(.{}, .{ .color = .{ .color = color } });
                }
                tl.insert_pt.x += rest;
                tl.current_line_width += rest;
            } else if (text[at] == '\r' and at + 1 < text.len and text[at + 1] == '\n') {
                // No width, and no glyph for a missing character.
                tl.addText(" ", run);
                tl.insert_pt.x = x;
                tl.current_line_width -= space;
            } else {
                tl.addText(text[at..run_end], run);
                if (text[at] != '\n') width = tl.insert_pt.x - x;
            }
            if (markAt(st, at)) |m| {
                const empty = st.marks.items[m].end == st.marks.items[m].start;
                underline(a, tl, st, m, .{ .x = x, .y = y, .w = if (empty) space else width, .h = line_h }, dark, &under);
            }
        }
        if (region.start == std.math.maxInt(usize)) break;
    }
    if (text.len > 0 and text[text.len - 1] == '\n' and lines.items.len > 0 and seenEnd(lines.items, text))
        lines.append(a, .{ .number = tl.line + 1, .byte = text.len, .y = tl.insert_pt.y }) catch oom();
    if (markAt(st, text.len)) |m| if (text.len == 0 or seenEnd(lines.items, text))
        underline(a, tl, st, m, .{ .x = tl.insert_pt.x, .y = tl.insert_pt.y, .w = space, .h = line_h }, dark, &under);
    tl.addTextDone(base);
    te.drawAfterText();

    drawGutter(te, st, lines.items, gutter, dark);
    for (under.items, 0..) |u, i| {
        const m = st.marks.items[u.mark];
        if (m.message.len > 0) dvui.tooltip(@src(), .{ .active_rect = u.rect }, "{s}", .{m.message}, .{ .id_extra = i });
    }
}

/// The last line that ends with `\n` was laid out in this frame, so the end of the text is where `insert_pt` is.
fn seenEnd(lines: []const Line, text: []const u8) bool {
    if (lines.len == 0) return false;
    const eol = std.mem.indexOfScalarPos(u8, text, lines[lines.len - 1].byte, '\n') orelse text.len;
    return eol + 1 >= text.len;
}

/// Where the run that starts at `at` ends: at the next change of colour or mark, tab or line end.
fn runEnd(text: []const u8, st: *const State, at: usize, limit: usize) usize {
    if (text[at] == '\n' or text[at] == '\t') return at + 1;
    var end = limit;
    for (st.marks.items) |m| {
        if (m.start > at) end = @min(end, m.start);
        if (m.end > at) end = @min(end, m.end);
    }
    const s = spanFrom(st, at);
    if (s < st.spans.items.len) {
        const span = st.spans.items[s];
        end = @min(end, if (span.start > at) span.start else span.end);
    }
    end = if (std.mem.indexOfAnyPos(u8, text[0..end], at + 1, "\t\r\n")) |i| i else end;
    // An offset of the app may be inside a character.
    while (end < limit and text[end] & 0xC0 == 0x80) end += 1;
    return end;
}

/// The first span that ends after `at`.
fn spanFrom(st: *const State, at: usize) usize {
    return std.sort.partitionPoint(wire.Span, st.spans.items, at, struct {
        fn before(p: usize, s: wire.Span) bool {
            return s.end <= p;
        }
    }.before);
}

/// The span that colours the byte `at`. A letter typed at the end of a word has the colour of
/// the word in its first frame, before the app has given the new spans.
fn lookAt(st: *const State, text: []const u8, at: usize, typed: [2]usize) ?wire.Span {
    const p = if (at >= typed[0] and at < typed[1] and typed[0] > 0 and (std.ascii.isAlphanumeric(text[at]) or text[at] == '_')) typed[0] - 1 else at;
    const i = spanFrom(st, p);
    if (i == st.spans.items.len or st.spans.items[i].start > p) return null;
    return st.spans.items[i];
}

/// The mark at the byte `at`: an error before a warning before an info.
fn markAt(st: *const State, at: usize) ?usize {
    var best: ?usize = null;
    for (st.marks.items, 0..) |m, i| {
        if (!(m.start <= at and at < @max(m.end, m.start + 1))) continue;
        if (best == null or @backingInt(m.kind) < @backingInt(st.marks.items[best.?].kind)) best = i;
    }
    return best;
}

fn underline(a: std.mem.Allocator, tl: *dvui.TextLayoutWidget, st: *const State, m: usize, r: dvui.Rect, dark: bool, under: *std.ArrayList(MarkRect)) void {
    tl.screenRectScale(.{ .x = r.x, .y = r.y + r.h - 2, .w = r.w, .h = 2 }).r.fill(.{}, .{ .color = .{ .color = markColor(st.marks.items[m].kind, dark) } });
    under.append(a, .{ .mark = m, .rect = tl.screenRectScale(r).r.intersect(dvui.clipGet()) }) catch oom();
}

/// The line numbers in the margin that `walkEditor` left of the entry, a mark's line with a dot.
fn drawGutter(te: *dvui.TextEntryWidget, st: *const State, lines: []const Line, gutter: f32, dark: bool) void {
    const tl = &te.textLayout;
    const rs = te.data().borderRectScale();
    const area: dvui.Rect.Physical = .{ .x = rs.r.x - gutter * rs.s, .y = rs.r.y, .w = gutter * rs.s, .h = rs.r.h };
    const clip = dvui.clip(area);
    defer dvui.clipSet(clip);
    const o = te.data().options;
    if (o.backgroundGet()) area.fill(.{}, .{ .color = o.color(.fill) });
    const text = te.textGet();
    const caret = te.textLayout.selection.cursor;
    const font = o.fontGet();
    const fg = o.color(.text).toColor();
    var buf: [20]u8 = undefined;
    for (lines) |l| {
        const eol = std.mem.indexOfScalarPos(u8, text, l.byte, '\n') orelse text.len;
        const y = tl.screenRectScale(.{ .y = l.y }).r.y;
        const number = std.fmt.bufPrint(&buf, "{d}", .{l.number}) catch unreachable;
        const size = font.textSize(number);
        const right = area.x + area.w - gutter_pad * rs.s;
        const here = caret >= l.byte and caret <= eol;
        dvui.renderText(.{
            .font = font,
            .text = number,
            .rs = .{ .r = .{ .x = right - size.w * rs.s, .y = y, .w = size.w * rs.s, .h = size.h * rs.s }, .s = rs.s },
            .color = if (here) fg else fg.opacity(0.55),
        }) catch |e| dvui.logError(@src(), e, "line number {s}", .{number});
        var worst: ?wire.MarkKind = null;
        for (st.marks.items) |m| if (m.start >= l.byte and m.start <= eol) {
            if (worst == null or @backingInt(m.kind) < @backingInt(worst.?)) worst = m.kind;
        };
        if (worst) |k| {
            const d = (gutter_pad - 2) * rs.s;
            const dot: dvui.Rect.Physical = .{ .x = area.x + rs.s, .y = y + (font.lineHeight() * rs.s - d) / 2, .w = d, .h = d };
            dot.fill(.all(d / 2), .{ .color = .{ .color = markColor(k, dark) } });
        }
    }
}
