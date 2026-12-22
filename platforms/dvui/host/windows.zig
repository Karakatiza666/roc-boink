//! Windows, themes and fonts of the DVUI walk (docs/gpu/DESIGN.md 6.13, phase 16; batch 2B).
//!
//! - **Child OS windows.** The first `window` child of the root is the main window (the
//!   SDL window of `loop.zig`, or the testing backend's). Every other mounted `window`
//!   node, found anywhere in the tree, is hoisted: `hoist` takes it out of the walk of
//!   its parent and `walkChildren` walks it after the main tree, inside
//!   `dvui.osWindow` (`id_extra = gen << 32 | handle`), so it is an OS window while its
//!   node is mounted (DVUI closes an OS window that a frame does not walk). Its title
//!   goes to the OS window only when it changed; `size`/`min_size` are the initial
//!   size. A user close sets the window's open flag (`Child.open`, a stable address:
//!   DVUI keeps the pointer for the life of the OS window): with `on_close` the walk
//!   queues a `close` record (the model decides: unmount it to close it), without it
//!   the window stays open and the check host reports it. Backends without child
//!   windows (DVUI's testing backend) walk such a window in place, as before.
//! - **Per-window theme.** Each OS window has its own `dvui.Theme`, built from its
//!   `theme` tokens (`walk.buildTheme`) whenever its theme value or the system color
//!   scheme changes. `theme_auto` (`theme` + `theme_dark`) picks the dark tokens while
//!   the system prefers dark (`Walker.dark`, set by the host each frame from
//!   `SDL_GetSystemTheme`, `BOINK_COLOR_SCHEME=light|dark`, or the script's `scheme`).
//!   With a known scheme the base theme is DVUI's Adwaita light or dark.
//! - **Fonts.** Every `font_face` attribute of a window loads one embedded font asset
//!   (`Desktop.add_assets!`, `assets.zig`) into that window's DVUI font database (fonts
//!   are per `dvui.Window`), once: `family\tasset` (regular) or
//!   `family\tasset\tbold|italic|bold_italic`, so a family can have real bold and italic
//!   faces (without one, DVUI thickens the regular face for bold and uses it upright for
//!   italic). Nothing is read from the file system. `font("@sans" | "@mono" | "@serif")`
//!   names the theme's body, monospace and DVUI's serif families.
//! - **Scale.** Props are logical pixels; DVUI scales by the window's pixel density
//!   (SDL's `HIGH_PIXEL_DENSITY` window and display content scale). `BOINK_SCALE=2`
//!   multiplies it (DVUI's `content_scale` in a window; a 2x physical size on the testing
//!   backend), for a HiDPI run on a 1x display.
const std = @import("std");
const dvui = @import("dvui");
const tree_mod = @import("tree.zig");
const props = @import("props.zig");
const walk = @import("walk.zig");
const compile = @import("boink_engine").compile;
const widgets = @import("widgets.zig");
/// Wayland decorations drawn by the host (a child window's size grows by its title bar).
const decor = @import("decor.zig");
const assets = @import("assets.zig");
/// The leave guards and the close question they ask.
const navhost = @import("nav.zig");
/// Dev mode: the report and the notice of the overlay (read only: no code of dev mode).
const devmod = @import("dev.zig");

const Walker = walk.Walker;
const NONE = tree_mod.NONE;

/// The backend can open child OS windows (SDL3); else child windows are walked in place.
pub const os_windows = dvui.Backend.support_child_os_wins;

/// One child OS window's host state, gpa-owned (its address is DVUI's open flag).
pub const Child = struct {
    /// DVUI sets it false when the user closes the window.
    open: bool = true,
    gen: u32,
    /// The last frame (`State.frame`) that walked it.
    seen: u32 = 0,
    /// The OS window was just created: theme and title go to it.
    fresh: bool = true,
    theme_src: std.ArrayList(u8) = .empty,
    theme_dark: ?bool = null,
    title: std.ArrayList(u8) = .empty,
    /// Its DVUI window (the input driver's events go there), while open.
    dvui_win: ?*dvui.Window = null,

    fn deinit(c: *Child, gpa: std.mem.Allocator) void {
        c.theme_src.deinit(gpa);
        c.title.deinit(gpa);
        gpa.destroy(c);
    }
};

/// The windows part of a `Walker` (`Walker.win`).
pub const State = struct {
    /// The main window node of this walk (NONE: none mounted).
    main: u32 = NONE,
    /// The child window being walked now (not hoisted again).
    walking: u32 = NONE,
    /// Child windows met in this walk, walked after the main tree.
    pending: std.ArrayList(u32) = .empty,
    children: std.AutoHashMapUnmanaged(u32, *Child) = .empty,
    /// `font_face` specs that failed (reported once).
    failed: std.ArrayList([]u8) = .empty,
    frame: u32 = 0,
    /// The dev overlay's place while a report is shown (zero: centered at the next one).
    dev_rect: dvui.Rect = .{},
    /// Child windows opened (OS windows created) and their user close requests.
    opened: u64 = 0,
    closes: u64 = 0,
    /// A screenshot of child window `shot_node` in this frame (the window host's
    /// `screenshot "PATH" SEL`): `shoot(backend, path)` after its rendering.
    shot_node: u32 = NONE,
    shot_path: []const u8 = "",
    shot_done: bool = false,
    shoot: ?*const fn (*anyopaque, []const u8) void = null,

    pub fn deinit(s: *State, gpa: std.mem.Allocator) void {
        s.pending.deinit(gpa);
        var it = s.children.valueIterator();
        while (it.next()) |c| c.*.deinit(gpa);
        s.children.deinit(gpa);
        for (s.failed.items) |f| gpa.free(f);
        s.failed.deinit(gpa);
    }

    /// The child window of node `h`, if it is an open OS window.
    pub fn child(s: *const State, h: u32) ?*Child {
        return s.children.get(h);
    }
};

fn oom() noreturn {
    @panic("windows: out of memory");
}

/// The first `window` child of the root (the main window), or NONE.
pub fn mainWindow(t: *tree_mod.Tree) u32 {
    var c = t.node(0).first;
    while (c != NONE) : (c = t.node(c).next) if (t.node(c).kind == .window) return c;
    return NONE;
}

/// At the start of a walk.
pub fn begin(w: *Walker) void {
    w.win.main = mainWindow(w.tree);
    w.win.pending.clearRetainingCapacity();
    w.win.frame +%= 1;
}

/// A window node met in the walk: true when it is a child OS window, walked later
/// (`walkChildren`) instead of here.
pub fn hoist(w: *Walker, h: u32) bool {
    if (!os_windows) return false;
    if (h == w.win.main or h == w.win.walking) return false;
    w.win.pending.append(w.gpa, h) catch oom();
    return true;
}

/// The theme value of a window for the color scheme (`theme_auto`: `theme_dark` while dark).
pub fn themeSrc(s: *const props.Style, dark: ?bool) []const u8 {
    if (dark orelse false) if (s.theme_dark) |d| return d;
    return s.theme orelse "";
}

/// The DVUI theme window tokens apply to: Adwaita light or dark when the scheme is
/// known, else the theme DVUI started with.
pub fn baseTheme(w: *Walker) dvui.Theme {
    if (w.dark) |d| return if (d) dvui.Theme.builtin.adwaita_dark else dvui.Theme.builtin.adwaita_light;
    if (w.base_theme == null) w.base_theme = dvui.themeGet();
    return w.base_theme.?;
}

/// `font` family names: `@sans`, `@mono` (the theme's body and monospace fonts) and
/// `@serif` (DVUI's Vera Serif); any other name as it is.
pub fn family(name: []const u8) []const u8 {
    if (name.len == 0 or name[0] != '@') return name;
    const th = &dvui.currentWindow().theme;
    if (std.mem.eql(u8, name, "@mono")) return th.font_mono.familyName();
    if (std.mem.eql(u8, name, "@serif")) return "Vera Serif";
    return th.font_body.familyName();
}

/// The pointer over a node: its `cursor` prop, else a hand over an enabled button
/// (clickable containers ask for it in `dvui.clicked`). Called after the node's
/// children, so the innermost node's cursor wins (`dvui.cursorSet` keeps the first).
pub fn cursor(n: *const tree_mod.Node, rect: dvui.Rect.Physical) void {
    const cur: ?props.Cursor = n.style.cursor orelse if (n.kind == .button and !n.flags.disabled) .pointer else null;
    const cc = cur orelse return;
    if (!rect.contains(dvui.currentWindow().mouse_pt)) return;
    dvui.cursorSet(switch (cc) {
        .default => .arrow,
        .pointer => .hand,
        .text => .ibeam,
        .move => .arrow_all,
        .not_allowed => .bad,
        .wait => .wait,
        .crosshair => .crosshair,
    });
}

// ------------------------------------------------------------ fonts

/// Load every `font_face` of window node `h` into the current DVUI window.
pub fn loadFaces(w: *Walker, h: u32) void {
    const p = w.tree.protoOf(h);
    const n = w.tree.node(h);
    for (p.attrs, 0..) |a, k| {
        if (!std.mem.eql(u8, a.name, "font_face")) continue;
        const spec = if (a.code == compile.STATIC) a.value else n.vals[k].bytes.items;
        loadFace(w, spec);
    }
}

fn loadFace(w: *Walker, spec: []const u8) void {
    var it = std.mem.splitScalar(u8, spec, '\t');
    const fam = it.next() orelse return;
    const name = it.next() orelse return;
    const variant = props.fontVariant(it.next() orelse "regular") orelse return;
    const weight: dvui.Font.Weight = if (variant[0]) .bold else .normal;
    const style: dvui.Font.Style = if (variant[1]) .italic else .normal;
    const cw = dvui.currentWindow();
    for (cw.fonts.database.items) |*src| {
        if (std.mem.eql(u8, src.familyName(), fam) and src.weight == weight and src.style == style) return;
    }
    for (w.win.failed.items) |f| if (std.mem.eql(u8, f, spec)) return;
    const src = assets.get(name) orelse {
        w.win.failed.append(w.gpa, w.gpa.dupe(u8, spec) catch oom()) catch oom();
        return w.tree.check("<window> font_face: no asset \"{s}\" (add it with Desktop.add_assets! in init!)", .{name});
    };
    // The window's font database owns (and frees) its copy.
    const bytes = cw.gpa.dupe(u8, src) catch oom();
    addFace(cw, fam, weight, style, bytes) catch {
        cw.gpa.free(bytes);
        w.win.failed.append(w.gpa, w.gpa.dupe(u8, spec) catch oom()) catch oom();
        w.tree.check("<window> font_face: \"{s}\" is not a font", .{name});
    };
}

/// `Window.addFont` with a weight and style (DVUI's takes a family only).
fn addFace(cw: *dvui.Window, name: []const u8, weight: dvui.Font.Weight, style: dvui.Font.Style, bytes: []u8) !void {
    try cw.fonts.database.ensureUnusedCapacity(cw.gpa, 1);
    const font: dvui.Font = .find(.{ .family = name, .weight = weight, .style = style });
    const source: dvui.Font.Source = .{ .family = dvui.Font.array(name), .weight = weight, .style = style, .bytes = bytes, .allocator = cw.gpa };
    var entry = try dvui.Font.Cache.Entry.init(cw.gpa, source, font, false);
    cw.fonts.cache.put(cw.gpa, font.hash(), entry) catch entry.deinit(cw.gpa, cw.backend);
    cw.fonts.database.appendAssumeCapacity(source);
}

// ------------------------------------------------------------ child windows

/// Walk the hoisted child windows (after the main tree, inside the main window's
/// frame), then free the state of child windows no longer walked.
pub fn walkChildren(w: *Walker) void {
    if (!os_windows) return;
    var i: usize = 0;
    while (i < w.win.pending.items.len) : (i += 1) walkChild(w, w.win.pending.items[i]);
    w.win.pending.clearRetainingCapacity();
    // DVUI closes an OS window at the end of the first frame that does not walk it;
    // its state goes one frame later (the open flag's address stays valid till then).
    var dead: std.ArrayList(u32) = .empty;
    defer dead.deinit(w.gpa);
    var it = w.win.children.iterator();
    while (it.next()) |e| if (w.win.frame -% e.value_ptr.*.seen >= 2) dead.append(w.gpa, e.key_ptr.*) catch oom();
    for (dead.items) |h| {
        const c = w.win.children.fetchRemove(h).?.value;
        c.deinit(w.gpa);
    }
}

fn walkChild(w: *Walker, h: u32) void {
    const n = w.tree.node(h);
    const gop = w.win.children.getOrPut(w.gpa, h) catch oom();
    var found = gop.found_existing;
    if (found and gop.value_ptr.*.gen != n.gen) {
        // The handle was reused: a new window (the old OS window closes, unwalked).
        gop.value_ptr.*.deinit(w.gpa);
        found = false;
    }
    if (!found) {
        const c = w.gpa.create(Child) catch oom();
        c.* = .{ .gen = n.gen };
        gop.value_ptr.* = c;
    }
    const ch = gop.value_ptr.*;
    ch.seen = w.win.frame;
    const a = w.arena.allocator();
    const title = n.style.title orelse "Boink";
    const title_z: ?[:0]const u8 = if (ch.fresh or !std.mem.eql(u8, title, ch.title.items)) a.dupeSentinel(u8, title, 0) catch oom() else null;
    if (title_z != null) {
        ch.title.clearRetainingCapacity();
        ch.title.appendSlice(w.gpa, title) catch oom();
    }
    const src = themeSrc(&n.style, w.dark);
    const base = baseTheme(w);
    const theme = walk.buildTheme(&base, walk.parseTheme(a, src, &base));
    // The app-drawn title bar and frame come on top of the content's size (`decor.zig`).
    const size: ?dvui.Size = if (n.style.size) |s| decor.grow(.{ .w = s[0], .h = s[1] }) else null;
    const min: ?dvui.Size = if (n.style.min_size) |s| decor.grow(.{ .w = s[0], .h = s[1] }) else null;
    const was_fresh = ch.fresh;
    var ow = dvui.osWindow(@src(), .{ .title = title_z, .size = size, .min_size = min }, .{
        .id_extra = (@as(usize, n.gen) << 32) | h,
        .open_flag = &ch.open,
        .theme = theme,
    }) catch {
        // No OS window (DVUI's limit, or the backend failed): walk it in place.
        w.win.walking = h;
        w.walkNode(h, .{});
        w.win.walking = NONE;
        return;
    };
    if (was_fresh) w.win.opened += 1;
    ch.fresh = false;
    ch.dvui_win = ow.child.dvui_win;
    // The child window's accessible name (AccessKit's root node): its title.
    ow.child.dvui_win.wd.options.label = .{ .text = ch.title.items };
    if (was_fresh or ch.theme_dark != w.dark or !std.mem.eql(u8, src, ch.theme_src.items)) {
        dvui.themeSet(theme);
        w.stats.themes += 1;
        ch.theme_src.clearRetainingCapacity();
        ch.theme_src.appendSlice(w.gpa, src) catch oom();
        ch.theme_dark = w.dark;
    }
    if (dvui.currentWindow().content_scale != w.scale) dvui.currentWindow().content_scale = w.scale;
    // As the main window: the theme's window fill under everything.
    dvui.windowRectPixels().fill(.{}, .{ .color = .{ .color = dvui.themeGet().color(.window, .fill) }, .fade = 0 });
    w.win.walking = h;
    // Batch 3B: key subscriptions of nodes in this window get this window's keys.
    widgets.childKeys(w, h, true);
    w.walkNode(h, .{});
    widgets.childKeys(w, h, false);
    w.win.walking = NONE;
    if (w.win.shot_node == h) if (w.win.shoot) |f| {
        dvui.currentWindow().endRendering(.{});
        f(@ptrCast(ow.child.backend), w.win.shot_path);
        w.win.shot_done = true;
    };
    ow.deinit();
    if (!ch.open) {
        ch.open = true;
        w.win.closes += 1;
        if (w.tree.handlerOf(h, "close") != null) {
            w.inject(h, "close", "");
        } else w.tree.check("<window> {s}: closed by the user without on_close; it stays open while mounted", .{title});
        dvui.refresh(null, @src(), null);
    }
}

/// The close question of a leave guard (`<boink:leave>`, `nav.ask`): a modal box over the main
/// window with Discard and Cancel (tags `boink-leave-discard`, `boink-leave-cancel`). Escape and
/// the box's close are Cancel. The host reads the answer (`nav.takeAnswer`).
pub fn leaveQuestion(w: *Walker) void {
    if (!navhost.isAsking()) return;
    const title = if (w.win.main != NONE) w.tree.title() orelse w.tree.node(w.win.main).style.title orelse "Boink" else "Boink";
    var open = true;
    var fw = dvui.floatingWindow(@src(), .{ .modal = true, .resize = .none, .open_flag = &open }, .{});
    defer fw.deinit();
    fw.dragAreaSet(dvui.windowHeader(.{ .title = title, .open_flag = &open }));
    dvui.labelNoFmt(@src(), "Discard unsaved changes?", .{}, .{ .margin = .all(8) });
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1.0, .margin = .all(4) });
        defer row.deinit();
        if (dvui.button(@src(), "Cancel", .{}, .{ .tag = "boink-leave-cancel" })) navhost.answer(false);
        if (dvui.button(@src(), "Discard", .{}, .{ .tag = "boink-leave-discard", .style = .err })) navhost.answer(true);
    }
    for (dvui.events()) |*e| {
        if (e.handled or e.evt != .key) continue;
        if (e.evt.key.action == .down and e.evt.key.code == .escape) {
            e.handle(@src(), fw.data());
            navhost.answer(false);
        }
    }
    if (!open) navhost.answer(false);
}

/// Dev mode (`dev.zig`): over the main window, "Build failed" with the first error line and the
/// report of the last build, and the "Model not kept" line. Not modal: the old app runs on.
pub fn devOverlay(w: *Walker) void {
    const report = devmod.report;
    const note = devmod.notice;
    if (report.len == 0) w.win.dev_rect = .{};
    if (report.len == 0 and note.len == 0) return;
    const screen = dvui.windowRect();
    if (report.len > 0 and w.win.dev_rect.w == 0) w.win.dev_rect = .{ .x = screen.w * 0.05, .y = screen.h * 0.1, .w = screen.w * 0.9, .h = screen.h * 0.8 };
    var fw = dvui.floatingWindow(@src(), .{ .rect = if (report.len > 0) &w.win.dev_rect else null }, .{ .id_extra = @intFromBool(report.len > 0), .tag = "boink-dev-overlay" });
    defer fw.deinit();
    fw.dragAreaSet(dvui.windowHeader(.{ .title = if (report.len > 0) "Build failed" else "boink dev" }));
    if (note.len > 0) dvui.labelNoFmt(@src(), note, .{}, .{ .margin = .all(4) });
    if (report.len == 0) return;
    {
        var head = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .font = .theme(.heading) });
        defer head.deinit();
        head.addText(errorLine(report), .{ .color_text = .{ .color = dvui.themeGet().color(.err, .fill) } });
    }
    var scroll = dvui.scrollArea(@src(), .{}, .{ .expand = .both });
    defer scroll.deinit();
    var body = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .font = .theme(.mono) });
    defer body.deinit();
    body.addText(report, .{});
}

/// The report's first line with text: roc's and boink's headline (kind, file, line).
fn errorLine(report: []const u8) []const u8 {
    var lines = std.mem.splitScalar(u8, report, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \r");
        if (line.len > 0) return line;
    }
    return "";
}

/// The DVUI window that draws node `h`: its nearest window ancestor's child OS
/// window, else the main one (`main`).
pub fn windowOf(w: *Walker, h: u32, main: *dvui.Window) *dvui.Window {
    var p = h;
    while (p != NONE and p != 0) : (p = w.tree.node(p).parent) {
        if (w.tree.node(p).kind != .window) continue;
        if (w.win.children.get(p)) |c| if (c.dvui_win) |dw| return dw;
        return main;
    }
    return main;
}

/// Open OS windows: the main one and the children walked in the last frame.
pub fn openCount(w: *const Walker) usize {
    var n: usize = 0;
    var it = w.win.children.valueIterator();
    while (it.next()) |c| {
        if (c.*.seen == w.win.frame) n += 1;
    }
    return n + 1;
}

/// `BOINK_SCALE` (a number > 0), else 1.
pub fn scaleFromEnv() f32 {
    const v = std.c.getenv("BOINK_SCALE") orelse return 1;
    const s = std.fmt.parseFloat(f32, std.mem.span(v)) catch return 1;
    return if (s > 0 and s <= 8) s else 1;
}

/// `BOINK_COLOR_SCHEME=light|dark`, else null (ask the system).
pub fn schemeFromEnv() ?bool {
    const v = std.mem.span(std.c.getenv("BOINK_COLOR_SCHEME") orelse return null);
    if (std.mem.eql(u8, v, "dark")) return true;
    if (std.mem.eql(u8, v, "light")) return false;
    return null;
}
