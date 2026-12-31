//! The router's host on macOS (RT6, docs/TEMPLATES_DESIGN.md 4.6, `packages/core/Router.roc`):
//! the port `boink.nav`. The commands of `Router` arrive as texts (`push\nURL`, `replace\nURL`,
//! `go\nN`, `load\nURL`, `reset\nURL...`, and `start`, `proceed`, `stay`, which are recorded only) through
//! `Ctx.port_send!`; the host keeps the history stack, and answers each navigation with its
//! event text on the port (`push\nINDEX\nURL`, `replace\nINDEX\nURL`, `pop\nINDEX\nURL`), which
//! `Router.event` reads. The adapter delivers the events after the handler that sent the
//! command (`take`), never inside it. A `go` past either end does nothing, as on the web.
//!
//! Leave guards (RT11, NV3): the adapter counts the mounted `<boink:leave>` by level (`leaveChanged`). A
//! push, replace or go that changes a part of the URL at or above the finest level with a guard is not
//! made: the event is `held\nKIND\nINDEX\nURL`, and the command waits for `proceed` or `stay` (as the
//! Blitz host does, platforms/blitz/host/src/nav.rs). A navigation that is made ends a hold.
//!
//! The mobile mode (a root that declares `boink_nav_mobile`: the Android engine; and the iOS engine): a pop drops the
//! entries after it, as there is no Forward, and `go` with N above 0 does nothing. `back` tells
//! the host before a system Back if it is free, held or at the root (docs/MOBILE_NAVIGATION_DESIGN.md 6.2).
//!
//! The stack (NV4, docs/MOBILE_NAVIGATION_DESIGN.md 6.3): in the mobile mode a guard in a `<screen>` of a
//! stack belongs to its screen (`screenLeave`). A push holds by no such guard (the page below stays); a pop
//! holds when a screen that it drops has one, and a pop of several goes back to the topmost guarded screen
//! first; a replace holds by a guard of the top screen, by its level. A push of the URL on top is dropped.
//!
//! Tabs (NV11, docs/MOBILE_NAVIGATION_DESIGN.md 4.3): the command `tabs\nROOT0\nROOT1...` of a router with tabs gives
//! each tab its own list. `urls` and `at` are the list of the active tab; the others wait in `parked`. A tab mounts at its
//! first selection (its root URL) and then stays. The event `tab\nK\nINDEX\nURL` tells the app the active tab. A push of
//! a URL that another tab owns (the longest root that is a prefix of its path; `/` owns only itself) selects that tab
//! and pushes there. Back at the root of a tab that is not the first selects the first tab. A guard of a screen belongs
//! to its tab and its screen.
//!
//! Pure state and text, so the Linux unit tests run it; no AppKit.
const std = @import("std");

/// The mobile mode: on when the root of the Android engine declares it, and in each iOS build of this engine
/// (ios-engine: the live iOS host shows a stack too); a test can turn it on.
pub var mobile: bool = mobileMode(@import("builtin").os.tag, @hasDecl(@import("root"), "boink_nav_mobile"));

/// The mobile mode of an engine for `os` whose root does or does not declare `boink_nav_mobile`.
pub fn mobileMode(os: std.Target.Os.Tag, declared: bool) bool {
    return declared or os == .ios;
}

/// The allocator of the engine (`root.zig` sets it at the start); page-backed until then.
pub var gpa: std.mem.Allocator = std.heap.page_allocator;

/// The history entries (their URLs) and the index of the current one.
var urls: std.ArrayList([]u8) = .empty;
var at: usize = 0;
/// The events waiting for delivery (owned texts), oldest first.
var events: std.ArrayList([]u8) = .empty;
/// What the host is told (`takeNote`): the kind, the entries before and after, and the URL of the entry after (owned).
/// A `tab` note (NV11): `from` and `to` are the tabs before and after (the same tab at the `tabs` command), and the URL is
/// the one of the top entry of the tab after.
pub const Note = struct { kind: enum { push, replace, pop, tab }, from: usize, to: usize, url: []u8 };
var notes: std.ArrayList(Note) = .empty;
/// The URLs for the system to open (`load`, or a push to another origin; a `boink:` URL is a phone effect of `Mobile`),
/// owned, oldest first. Each one is asked, so two effects of one turn both happen.
var loads: std.ArrayList([]u8) = .empty;
/// The mounted leave guards by level (0 Path, 1 Query, 2 Fragment), and the command that a guard
/// holds (owned; `proceed` runs it).
var leaves: [3]u32 = .{ 0, 0, 0 };
var held: ?[]u8 = null;
/// The mounted leave guards in a screen of a stack (the mobile mode): the guard's block handle and
/// subscription index, its tab (0 with no tabs), the index of its screen (its entry in the list of its tab), and its level.
const ScreenGuard = struct { bh: u64, k: u32, tab: usize = 0, screen: usize, level: usize };
var screen_guards: std.ArrayList(ScreenGuard) = .empty;

fn oom() noreturn {
    @panic("nav: out of memory");
}

fn dupe(s: []const u8) []u8 {
    return gpa.dupe(u8, s) catch oom();
}

/// The first entry: the route the app starts at, or "" with none (an app that has no router).
pub fn reset(first: []const u8) void {
    for (urls.items) |u| gpa.free(u);
    urls.clearRetainingCapacity();
    for (events.items) |e| gpa.free(e);
    events.clearRetainingCapacity();
    for (notes.items) |n| gpa.free(n.url);
    notes.clearRetainingCapacity();
    for (loads.items) |u| gpa.free(u);
    loads.clearRetainingCapacity();
    if (held) |h| gpa.free(h);
    held = null;
    leaves = .{ 0, 0, 0 };
    screen_guards.clearRetainingCapacity();
    if (focus_sel) |f| gpa.free(f);
    focus_sel = null;
    for (scrolls.items) |t| gpa.free(t);
    scrolls.clearRetainingCapacity();
    dropTabs();
    at = 0;
    urls.append(gpa, dupe(first)) catch oom();
}

/// The start route of the flags: `URL\nINDEX\nREST` when the first line is a path, else "" (the generated `start` reads flags the same way).
pub fn fromFlags(flags: []const u8) []const u8 {
    if (flags.len == 0 or flags[0] != '/') return "";
    const end = std.mem.indexOfScalar(u8, flags, '\n') orelse flags.len;
    return flags[0..end];
}

/// The URL of the current entry.
pub fn current() []const u8 {
    return if (urls.items.len == 0) "" else urls.items[at];
}

/// The index of the current entry and the count of entries.
pub fn state() [2]u32 {
    return .{ @intCast(at), @intCast(urls.items.len) };
}

fn emit(kind: []const u8) void {
    var buf: std.ArrayList(u8) = .empty;
    buf.print(gpa, "{s}\n{d}\n{s}", .{ kind, at, urls.items[at] }) catch oom();
    events.append(gpa, buf.toOwnedSlice(gpa) catch oom()) catch oom();
}

fn isOtherOrigin(url: []const u8) bool {
    return url.len > 0 and url[0] != '/' and std.mem.indexOf(u8, url, "://") != null;
}

/// The coarsest part of the URL that a move from `from` to `to` changes: 0 the path, 1 the
/// query, 2 the fragment, 3 none.
fn part(from: []const u8, to: []const u8) usize {
    const split = struct {
        fn path(u: []const u8) []const u8 {
            return u[0 .. std.mem.indexOfAny(u8, u, "?#") orelse u.len];
        }
        fn page(u: []const u8) []const u8 {
            return u[0 .. std.mem.indexOfScalar(u8, u, '#') orelse u.len];
        }
    };
    if (!std.mem.eql(u8, split.path(from), split.path(to))) return 0;
    if (!std.mem.eql(u8, split.page(from), split.page(to))) return 1;
    return if (std.mem.eql(u8, from, to)) 3 else 2;
}

/// A mounted leave guard of the level of that move or a finer one holds a move from the current entry to `to`.
fn holds(to: []const u8) bool {
    if (urls.items.len == 0) return false;
    for (leaves[part(urls.items[at], to)..]) |n| if (n > 0) return true;
    return false;
}

/// A leave guard (`level` is the text of its sub argument: "0", "1" or "2") was mounted (`up`) or unmounted.
pub fn leaveChanged(level: []const u8, up: bool) void {
    const k = levelOf(level);
    leaves[k] = if (up) leaves[k] + 1 else leaves[k] -| 1;
}

/// The mounted leave guards outside the screens of a stack, of every level: the window's close
/// and the app's quit ask first while there is one (lifecycle.zig).
pub fn guards() u32 {
    return leaves[0] + leaves[1] + leaves[2];
}

fn levelOf(level: []const u8) usize {
    return @min(std.fmt.parseInt(usize, level, 10) catch 0, 2);
}

/// A leave guard (`bh`, `k`: its block handle and subscription index) was mounted in the screen of entry `screen` of tab `tab`.
pub fn screenLeave(bh: u64, k: u32, tab: usize, screen: usize, level: []const u8) void {
    screen_guards.append(gpa, .{ .bh = bh, .k = k, .tab = tab, .screen = screen, .level = levelOf(level) }) catch oom();
}

/// A leave guard was unmounted: true when it was a guard of a screen (`screenLeave`).
pub fn screenLeaveGone(bh: u64, k: u32) bool {
    for (screen_guards.items, 0..) |g, n| if (g.bh == bh and g.k == k) {
        _ = screen_guards.swapRemove(n);
        return true;
    };
    return false;
}

/// A guard of the screen of the current entry, of the level of the move to `to` or a finer one: a replace changes its page.
fn topHolds(to: []const u8) bool {
    if (urls.items.len == 0) return false;
    const p = part(urls.items[at], to);
    for (screen_guards.items) |g| if (g.tab == active and g.screen == at and g.level >= p) return true;
    return false;
}

/// The topmost screen above entry `target`, up to the current one, with a guard: a pop to `target` drops it.
fn guardedAbove(target: usize) ?usize {
    var top: ?usize = null;
    for (screen_guards.items) |g| if (g.tab == active and g.screen > target and g.screen <= at and (top == null or g.screen > top.?)) {
        top = g.screen;
    };
    return top;
}

/// The command is held: its event is `held\nKIND\nINDEX\nURL`, and `proceed` runs it.
fn hold(command_text: []const u8, kind: []const u8, index: usize, url: []const u8) void {
    if (held) |h| gpa.free(h);
    held = dupe(command_text);
    var buf: std.ArrayList(u8) = .empty;
    buf.print(gpa, "held\n{s}\n{d}\n{s}", .{ kind, index, url }) catch oom();
    events.append(gpa, buf.toOwnedSlice(gpa) catch oom()) catch oom();
}

/// A navigation that is made ends a hold.
fn made() void {
    if (held) |h| gpa.free(h);
    held = null;
}

fn push(url: []const u8, free_of_guard: bool) void {
    if (isOtherOrigin(url)) return loadUrl(url);
    if (urls.items.len == 0) reset("");
    // A second tap, or a task, that pushes the URL on top: the stack has it already.
    if (mobile and std.mem.eql(u8, urls.items[at], url)) return;
    if (!free_of_guard and holds(url)) {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(gpa);
        text.print(gpa, "push\n{s}", .{url}) catch oom();
        return hold(text.items, "push", at + 1, url);
    }
    // NV11: a URL that another tab owns: that tab first, then the push there (dropped when it is the top already). The
    // pushes of a reset stay in its tab.
    if (if (resetting) null else owner(url)) |k| if (k != active) {
        switchTo(k);
        if (std.mem.eql(u8, urls.items[at], url)) return;
    };
    made();
    const from = at;
    // A push drops the entries after the current one.
    while (urls.items.len > at + 1) gpa.free(urls.pop().?);
    urls.append(gpa, dupe(url)) catch oom();
    at += 1;
    emit("push");
    notes.append(gpa, .{ .kind = .push, .from = from, .to = at, .url = dupe(url) }) catch oom();
}

fn replace(url: []const u8, free_of_guard: bool) void {
    if (isOtherOrigin(url)) return loadUrl(url);
    if (urls.items.len == 0) reset("");
    if (!free_of_guard and (holds(url) or topHolds(url))) {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(gpa);
        text.print(gpa, "replace\n{s}", .{url}) catch oom();
        return hold(text.items, "replace", at, url);
    }
    made();
    gpa.free(urls.items[at]);
    urls.items[at] = dupe(url);
    emit("replace");
    notes.append(gpa, .{ .kind = .replace, .from = at, .to = at, .url = dupe(url) }) catch oom();
}

/// `Router.reset!`: the history becomes `list` (one URL a line) and the app is at its last. The
/// entries at the start that are the same stay; from the first that differs the host pops, replaces
/// and pushes, so the app hears the usual events and its stack keeps the screens below. A leave
/// guard of a screen that goes holds it (after a pop to the topmost such screen, as a pop of
/// several); a guard outside the screens holds as for a replace with the last URL.
fn resetTo(command_text: []const u8, list: []const u8, free_of_guard: bool) void {
    var new: std.ArrayList([]const u8) = .empty;
    defer new.deinit(gpa);
    var it = std.mem.splitScalar(u8, list, '\n');
    while (it.next()) |u| {
        if (u.len == 0 or isOtherOrigin(u)) continue;
        // The mobile stack has no push of the URL on top.
        if (mobile and new.items.len > 0 and std.mem.eql(u8, new.items[new.items.len - 1], u)) continue;
        new.append(gpa, u) catch oom();
    }
    if (new.items.len == 0) return;
    if (urls.items.len == 0) reset("");
    const last = new.items[new.items.len - 1];
    // NV11: with tabs the list is the stack of the tab that owns its last URL (else the active tab); that tab is
    // selected first, and the pages of the list that another tab owns are left out (the parents of a link).
    if (tab_roots.items.len > 0) {
        const k = owner(last) orelse active;
        if (k != active) switchTo(k);
        var n: usize = 0;
        for (new.items) |u| if (owner(u) == null or owner(u).? == k) {
            new.items[n] = u;
            n += 1;
        };
        new.shrinkRetainingCapacity(n);
    }
    // `same`: the count of entries from the first that stay. The entries after the current one go.
    const old = at + 1;
    var same: usize = 0;
    while (same < @min(old, new.items.len) and std.mem.eql(u8, urls.items[same], new.items[same])) same += 1;
    if (same == old and same == new.items.len) {
        while (urls.items.len > at + 1) gpa.free(urls.pop().?);
        return;
    }
    if (!free_of_guard) {
        // A held reset reads as a pop when it only drops entries, else as a replace.
        const kind = if (same == new.items.len) "pop" else "replace";
        const guarded = goneGuard(new.items, same);
        if (holds(last) or (guarded != null and guarded.? == at)) return hold(command_text, kind, new.items.len - 1, last);
        if (guarded) |g| {
            popTo(g);
            return hold(command_text, kind, new.items.len - 1, last);
        }
    }
    made();
    const keep = @min(same, new.items.len - 1);
    if (at > keep) popTo(keep);
    if (same < new.items.len) {
        // The first entry that differs is replaced, the ones after it are pushed.
        if (at == same) replace(new.items[same], true);
        resetting = true;
        defer resetting = false;
        for (new.items[at + 1 ..]) |u| push(u, true);
    }
    while (urls.items.len > at + 1) gpa.free(urls.pop().?);
}

/// The topmost screen with a guard that a reset to `new` drops (`same`: the entries that stay).
/// The first entry that differs drops its screen too, unless it is a replace that the guard's level
/// lets pass (a change of the query or the fragment).
fn goneGuard(new: []const []const u8, same: usize) ?usize {
    var top: ?usize = null;
    for (screen_guards.items) |g| {
        if (g.tab != active or g.screen < same or g.screen > at) continue;
        if (g.screen == same and new.len > same and g.level < part(urls.items[same], new[same])) continue;
        if (top == null or g.screen > top.?) top = g.screen;
    }
    return top;
}

/// The system opened the app with a link (`url`, a route): the app hears `link\nURL` (`Router.link`).
pub fn link(url: []const u8) void {
    var buf: std.ArrayList(u8) = .empty;
    buf.print(gpa, "link\n{s}", .{url}) catch oom();
    events.append(gpa, buf.toOwnedSlice(gpa) catch oom()) catch oom();
}

/// `n` entries along the history; false (nothing happens) past either end or for 0. A move that a
/// leave guard holds is true: its event is `held`.
pub fn go(n: i64) bool {
    return goFrom(n, false);
}

fn goFrom(n: i64, free_of_guard: bool) bool {
    // The mobile history has no Forward.
    if (n == 0 or (mobile and n > 0)) return false;
    // NV11 (6.4): Back at the root of a tab that is not the first selects the first tab. It drops no screen.
    if (n < 0 and at == 0 and active != 0 and tab_roots.items.len > 0) {
        switchTo(0);
        return true;
    }
    const target = @as(i64, @intCast(at)) + n;
    if (target < 0 or target >= urls.items.len) return false;
    const t: usize = @intCast(target);
    if (!free_of_guard) {
        const guarded = guardedAbove(t);
        if (holds(urls.items[t]) or guarded == at) {
            var text: std.ArrayList(u8) = .empty;
            defer text.deinit(gpa);
            text.print(gpa, "go\n{d}", .{n}) catch oom();
            hold(text.items, "pop", t, urls.items[t]);
            return true;
        }
        // A pop of several: back to the topmost guarded screen first, then the rest is held there.
        if (guarded) |g| {
            popTo(g);
            var text: std.ArrayList(u8) = .empty;
            defer text.deinit(gpa);
            text.print(gpa, "go\n{d}", .{@as(i64, @intCast(t)) - @as(i64, @intCast(g))}) catch oom();
            hold(text.items, "pop", t, urls.items[t]);
            return true;
        }
    }
    popTo(t);
    return true;
}

fn popTo(target: usize) void {
    made();
    const from = at;
    at = target;
    // A pop of the mobile stack drops the entries after it.
    if (mobile) while (urls.items.len > at + 1) gpa.free(urls.pop().?);
    emit("pop");
    notes.append(gpa, .{ .kind = .pop, .from = from, .to = at, .url = dupe(urls.items[at]) }) catch oom();
}

/// What a system Back does now: 0 at the root (the app leaves; a guard never holds that), 1 one entry back is
/// free, 2 a leave guard holds it. Read only.
pub fn back() u32 {
    if (at == 0 and active != 0 and tab_roots.items.len > 0) return 1;
    if (at == 0 or urls.items.len == 0) return 0;
    return if (holds(urls.items[at - 1]) or guardedAbove(at - 1) != null) 2 else 1;
}

fn loadUrl(url: []const u8) void {
    loads.append(gpa, dupe(url)) catch oom();
}

/// A command of the port `boink.nav` (the text `Router` sends). Its event, if any, waits in
/// the queue. `start` and anything unknown change nothing, but on mobile `start` gives an
/// app that was started with no URL its first entry `/`. `proceed` runs the held command
/// past the guard; `stay` drops it and its event is `stay`.
pub fn command(text: []const u8) void {
    run(text, false);
}

fn run(text: []const u8, free_of_guard: bool) void {
    const nl = std.mem.indexOfScalar(u8, text, '\n');
    const verb = if (nl) |i| text[0..i] else text;
    const arg = if (nl) |i| text[i + 1 ..] else "";
    if (std.mem.eql(u8, verb, "push")) {
        push(arg, free_of_guard);
    } else if (std.mem.eql(u8, verb, "replace")) {
        replace(arg, free_of_guard);
    } else if (std.mem.eql(u8, verb, "go")) {
        _ = goFrom(std.fmt.parseInt(i64, arg, 10) catch 0, free_of_guard);
    } else if (std.mem.eql(u8, verb, "reset")) {
        resetTo(text, arg, free_of_guard);
    } else if (std.mem.eql(u8, verb, "load")) {
        loadUrl(arg);
    } else if (std.mem.eql(u8, verb, "proceed")) {
        const h = held orelse return;
        held = null;
        defer gpa.free(h);
        run(h, true);
    } else if (std.mem.eql(u8, verb, "stay")) {
        if (held) |h| gpa.free(h);
        held = null;
        events.append(gpa, dupe("stay")) catch oom();
    } else if (std.mem.eql(u8, verb, "tabs")) {
        setTabs(arg);
    } else if (mobile and std.mem.eql(u8, verb, "start")) {
        if (urls.items.len == 1 and urls.items[0].len == 0 and at == 0) {
            gpa.free(urls.items[0]);
            urls.items[0] = dupe("/");
        }
    }
}

/// The host's own push (a deep link while the app runs, the spec step `navigate`). On mobile it is a restored
/// entry (the new process pushes the saved stack): no leave guard of a page that mounted on the way holds it.
pub fn hostPush(url: []const u8) void {
    push(url, mobile);
}

/// The host's own replace of the current entry (the first entry of a restored stack): no guard holds it, and the
/// URL that the entry has already changes nothing.
pub fn hostReplace(url: []const u8) void {
    if (urls.items.len > 0 and std.mem.eql(u8, urls.items[at], url)) return;
    replace(url, true);
}

// ---------------------------------------------------------------------------
// Tabs (NV11, docs/MOBILE_NAVIGATION_DESIGN.md 4.3): one list for each tab
// ---------------------------------------------------------------------------

/// The root URL of each tab (the `tabs` command), owned; empty: the app has no tabs.
var tab_roots: std.ArrayList([]u8) = .empty;
/// The tab whose list is `urls` and `at`.
var active: usize = 0;
/// The list of each tab that is not active, by tab (the slot of the active tab is empty). An empty list: the tab is not
/// mounted yet.
const Parked = struct { urls: std.ArrayList([]u8) = .empty, at: usize = 0 };
var parked: std.ArrayList(Parked) = .empty;
/// A reset pushes its list: the pushes stay in the tab of the reset.
var resetting = false;

fn dropTabs() void {
    for (tab_roots.items) |r| gpa.free(r);
    tab_roots.clearRetainingCapacity();
    for (parked.items) |*p| {
        for (p.urls.items) |u| gpa.free(u);
        p.urls.deinit(gpa);
    }
    parked.clearRetainingCapacity();
    active = 0;
}

/// The command `tabs\nROOT0\nROOT1...`: the root URL of each tab. The entries so far belong to the tab that owns the current
/// URL (the first tab when none does); that tab is active, and its event and note tell the app and the host.
fn setTabs(arg: []const u8) void {
    if (urls.items.len == 0) reset("");
    dropTabs();
    if (arg.len == 0) return;
    var it = std.mem.splitScalar(u8, arg, '\n');
    while (it.next()) |r| {
        tab_roots.append(gpa, dupe(r)) catch oom();
        parked.append(gpa, .{}) catch oom();
    }
    active = owner(urls.items[at]) orelse 0;
    told(active);
}

/// The tab that owns `url`: the tab whose root is the longest prefix of its path, at a `/`. The root `/` owns only
/// itself. Null: no tab owns it (it stays in the active tab).
fn owner(url: []const u8) ?usize {
    const p = pathOnly(url);
    var best: ?usize = null;
    var best_len: usize = 0;
    for (tab_roots.items, 0..) |root, k| {
        var r = pathOnly(root);
        while (r.len > 1 and r[r.len - 1] == '/') r = r[0 .. r.len - 1];
        const hit = if (std.mem.eql(u8, r, "/"))
            std.mem.eql(u8, p, "/")
        else
            std.mem.startsWith(u8, p, r) and (p.len == r.len or p[r.len] == '/');
        if (hit and (best == null or r.len > best_len)) {
            best = k;
            best_len = r.len;
        }
    }
    return best;
}

fn pathOnly(u: []const u8) []const u8 {
    return u[0 .. std.mem.indexOfAny(u8, u, "?#") orelse u.len];
}

/// Tab `k` is active now: its list moves into `urls` and `at`, and at its first selection it gets its root URL. The tab
/// that it leaves drops nothing, and a held navigation ends (its question was on a screen of that tab).
fn switchTo(k: usize) void {
    made();
    const from = active;
    parked.items[from] = .{ .urls = urls, .at = at };
    urls = parked.items[k].urls;
    at = parked.items[k].at;
    parked.items[k] = .{};
    active = k;
    if (urls.items.len == 0) {
        urls.append(gpa, dupe(tab_roots.items[k])) catch oom();
        at = 0;
    }
    told(from);
}

/// The event `tab\nK\nINDEX\nURL` of the active tab, and its note (from tab `from`).
fn told(from: usize) void {
    var buf: std.ArrayList(u8) = .empty;
    buf.print(gpa, "tab\n{d}\n{d}\n{s}", .{ active, at, urls.items[at] }) catch oom();
    events.append(gpa, buf.toOwnedSlice(gpa) catch oom()) catch oom();
    notes.append(gpa, .{ .kind = .tab, .from = from, .to = active, .url = dupe(urls.items[at]) }) catch oom();
}

/// The host's own selection of tab `k` (a tap on the tab bar, `boink_engine_nav_tab`): true when the active tab changed.
/// Nothing happens for the active tab, a tab that does not exist and an app with no tabs. No guard holds it.
pub fn selectTab(k: usize) bool {
    if (k >= tab_roots.items.len or k == active) return false;
    switchTo(k);
    return true;
}

/// The active tab and the count of tabs (0: no tabs).
pub fn tabState() [2]u32 {
    return .{ @intCast(active), @intCast(tab_roots.items.len) };
}

/// The next event for the port, or null. The caller frees it with `free`.
pub fn take() ?[]u8 {
    if (events.items.len == 0) return null;
    return events.orderedRemove(0);
}

pub fn free(e: []u8) void {
    gpa.free(e);
}

pub fn pending() bool {
    return events.items.len > 0;
}

/// The oldest navigation the host has not been told about, or null.
pub fn takeNote() ?Note {
    if (notes.items.len == 0) return null;
    return notes.orderedRemove(0);
}

/// The oldest URL the app asked the system to open, or null; the caller frees it with `free`.
pub fn takeLoad() ?[]u8 {
    return if (loads.items.len > 0) loads.orderedRemove(0) else null;
}

// ---------------------------------------------------------------------------
// What the app asked of the host (the host reads it after the turn: `boink_engine_ask`)
// ---------------------------------------------------------------------------

/// A focus request (`Ctx.focus!`, say kind 9): `first` or `last`, a newline and the selector (`#id` or `[invalid]`), owned.
var focus_sel: ?[]u8 = null;

/// `ctx.focus!(selector)`: the host moves the first responder after the turn.
pub fn askFocus(selector: []const u8) void {
    if (focus_sel) |f| gpa.free(f);
    focus_sel = dupe(selector);
}

/// The scroll requests of the turn (`Ctx.scroll_to!`, say kind 3), in order: `SELECTOR\nk KEY ALIGN` or
/// `SELECTOR\ni INDEX ALIGN`, owned.
var scrolls: std.ArrayList([]u8) = .empty;

/// `ctx.scroll_to!(selector, target, align)`: the host scrolls the first lazy list or tiles at or in the
/// first element that `selector` matches, after the turn.
pub fn askScroll(request: []const u8) void {
    scrolls.append(gpa, dupe(request)) catch oom();
}

/// One ask: `kind` 1, 2, 3 a navigation (push, replace, pop) with the entries before and after, and the URL of the entry after as `text`;
/// 4 a URL for the system to open (`text`); 5 a focus request (`text` `first\nSELECTOR` or `last\nSELECTOR`);
/// 6 a scroll request (`text` `SELECTOR\nk KEY ALIGN` or `SELECTOR\ni INDEX ALIGN`); 7 the active tab (NV11): `from` and `to`
/// the tabs before and after (equal at the `tabs` command: the entries so far are of that tab), `text` the URL of its top entry;
/// 0 nothing.
pub const Ask = struct { kind: u32 = 0, from: u32 = 0, to: u32 = 0, text: []const u8 = "" };

var ask_buf: ?[]u8 = null;

/// The next ask, oldest first (navigations, then a load, then a focus); the text is valid
/// until the next call.
pub fn ask() Ask {
    if (ask_buf) |b| gpa.free(b);
    ask_buf = null;
    if (takeNote()) |n| {
        ask_buf = n.url;
        return .{ .kind = switch (n.kind) {
            .push => 1,
            .replace => 2,
            .pop => 3,
            .tab => 7,
        }, .from = @intCast(n.from), .to = @intCast(n.to), .text = n.url };
    }
    if (takeLoad()) |l| {
        ask_buf = l;
        return .{ .kind = 4, .text = l };
    }
    if (focus_sel) |f| {
        focus_sel = null;
        ask_buf = f;
        return .{ .kind = 5, .text = f };
    }
    if (scrolls.items.len > 0) {
        ask_buf = scrolls.orderedRemove(0);
        return .{ .kind = 6, .text = ask_buf.? };
    }
    return .{};
}

test "push, replace, go and the events" {
    reset("/");
    command("start\n/\nfalse\nPath");
    try std.testing.expect(!pending());
    command("push\n/a?x=1");
    command("replace\n/b");
    command("push\n/c");
    try std.testing.expectEqualStrings("/c", current());
    try std.testing.expectEqual([2]u32{ 2, 3 }, state());
    try std.testing.expect(go(-1));
    try std.testing.expectEqualStrings("/b", current());
    // A push drops the forward entries; a go past either end does nothing.
    command("push\n/d");
    try std.testing.expectEqual([2]u32{ 2, 3 }, state());
    try std.testing.expect(!go(1));
    try std.testing.expect(!go(-3));
    command("go\n-2");
    try std.testing.expectEqualStrings("/", current());
    const want = [_][]const u8{ "push\n1\n/a?x=1", "replace\n1\n/b", "push\n2\n/c", "pop\n1\n/b", "push\n2\n/d", "pop\n0\n/" };
    for (want) |w| {
        const e = take().?;
        defer free(e);
        try std.testing.expectEqualStrings(w, e);
    }
    try std.testing.expect(take() == null);
    // Another origin is a load, not an entry.
    command("push\nhttps://example.com/x");
    try std.testing.expectEqual([2]u32{ 0, 3 }, state());
    const l = takeLoad().?;
    defer free(l);
    try std.testing.expectEqualStrings("https://example.com/x", l);
    // The asks: the moves in order, then the load, then the focus request.
    reset("/");
    command("push\n/a");
    command("go\n-1");
    command("load\nhttps://example.com");
    askFocus("first\n[invalid]");
    const want_asks = [_]Ask{
        .{ .kind = 1, .from = 0, .to = 1, .text = "/a" },
        .{ .kind = 3, .from = 1, .to = 0, .text = "/" },
        .{ .kind = 4, .text = "https://example.com" },
        .{ .kind = 5, .text = "first\n[invalid]" },
        .{},
    };
    for (want_asks) |w| {
        const a = ask();
        try std.testing.expectEqual(w.kind, a.kind);
        try std.testing.expectEqual(w.from, a.from);
        try std.testing.expectEqual(w.to, a.to);
        try std.testing.expectEqualStrings(w.text, a.text);
    }
    try std.testing.expectEqualStrings("/x", fromFlags("/x\n0\nrest"));
    try std.testing.expectEqualStrings("", fromFlags("--args"));
}

fn expectEvent(want: []const u8) !void {
    const e = take() orelse return error.NoEvent;
    defer free(e);
    try std.testing.expectEqualStrings(want, e);
}

test "leave guards hold a move by its level; proceed and stay answer" {
    mobile = false;
    reset("/");
    command("push\n/a");
    try expectEvent("push\n1\n/a");
    // A Path guard holds a push, a replace of another path and a go.
    leaveChanged("0", true);
    command("push\n/b");
    try expectEvent("held\npush\n2\n/b");
    try std.testing.expectEqualStrings("/a", current());
    command("replace\n/c");
    try expectEvent("held\nreplace\n1\n/c");
    command("go\n-1");
    try expectEvent("held\npop\n0\n/");
    try std.testing.expectEqual([2]u32{ 1, 2 }, state());
    // Stay drops the held move; Proceed runs it once, past the guard.
    command("stay");
    try expectEvent("stay");
    command("proceed");
    try std.testing.expect(take() == null);
    command("go\n-1");
    try expectEvent("held\npop\n0\n/");
    command("proceed");
    try expectEvent("pop\n0\n/");
    // The guard is still there, and the held command is gone.
    command("proceed");
    try std.testing.expect(take() == null);
    command("push\n/z");
    try expectEvent("held\npush\n1\n/z");
    // A Query guard holds a change of the query only, not of the path under it.
    leaveChanged("0", false);
    leaveChanged("1", true);
    command("proceed");
    try expectEvent("push\n1\n/z");
    reset("/p?x=1");
    leaveChanged("1", true);
    command("replace\n/p?x=2");
    try expectEvent("held\nreplace\n0\n/p?x=2");
    command("replace\n/p#f");
    try expectEvent("held\nreplace\n0\n/p#f");
    leaveChanged("1", false);
    leaveChanged("2", true);
    command("replace\n/p?x=1#f");
    try expectEvent("held\nreplace\n0\n/p?x=1#f");
    leaveChanged("2", false);
    command("replace\n/p?x=1#f");
    try expectEvent("replace\n0\n/p?x=1#f");
    // A guard that unmounts holds no more.
    try std.testing.expectEqual([3]u32{ 0, 0, 0 }, leaves);
}

test "mobile history: a pop drops the entries after it, no forward, and back tells" {
    mobile = true;
    defer mobile = false;
    reset("");
    command("start\n/\nfalse\nPath");
    try std.testing.expectEqualStrings("/", current());
    try std.testing.expectEqual(@as(u32, 0), back());
    command("push\n/a");
    command("push\n/b");
    try std.testing.expectEqual(@as(u32, 1), back());
    try std.testing.expect(!go(1));
    try std.testing.expect(go(-1));
    try std.testing.expectEqual([2]u32{ 1, 2 }, state());
    try std.testing.expect(!go(1));
    try std.testing.expect(go(-1));
    try std.testing.expectEqual(@as(u32, 0), back());
    // The root is never held: no guard keeps the app.
    leaveChanged("0", true);
    try std.testing.expectEqual(@as(u32, 0), back());
    // A guard on the page above holds the Back to it.
    reset("/");
    command("push\n/a");
    try std.testing.expectEqual(@as(u32, 1), back());
    leaveChanged("0", true);
    try std.testing.expectEqual(@as(u32, 2), back());
    // A Back that is held changes nothing; a second Back is held again, not queued twice.
    command("go\n-1");
    command("go\n-1");
    try std.testing.expectEqual([2]u32{ 1, 2 }, state());
    var held_events: usize = 0;
    while (take()) |e| {
        defer free(e);
        if (std.mem.startsWith(u8, e, "held\npop\n0\n/")) held_events += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), held_events);
    command("proceed");
    try std.testing.expectEqual([2]u32{ 0, 1 }, state());
}

test "mobile restore: the host's own pushes pass a leave guard, and the guard holds again after it" {
    mobile = true;
    defer mobile = false;
    reset("/");
    // A page with a draft at its mount holds the next push of a restore (a guard of the Path level).
    command("push\n/a");
    leaveChanged("0", true);
    hostPush("/b");
    try std.testing.expectEqualStrings("/b", current());
    try std.testing.expectEqual([2]u32{ 2, 3 }, state());
    try std.testing.expect(held == null);
    // An entry of the app (a push from a button) is still held by the guard.
    command("push\n/c");
    try std.testing.expectEqualStrings("/b", current());
    try std.testing.expect(held != null);
    command("stay");
    // The guard of the page that is now on top works as before: a Back to the page below is held.
    try std.testing.expectEqual(@as(u32, 2), back());
    leaveChanged("0", false);
    while (take()) |e| free(e);
}

test "stack guards (NV4, 6.3): a push is free, a pop holds by a dropped screen, a pop of several stops at the guard" {
    mobile = true;
    defer mobile = false;
    reset("/");
    command("push\n/a");
    command("push\n/b");
    while (take()) |e| free(e);
    // A draft in the screen of /a (entry 1), covered by /b: the Back from /b drops no guarded screen.
    screenLeave(7, 0, 0, 1, "0");
    try std.testing.expectEqual(@as(u32, 1), back());
    // A push over a guarded page is free: the page stays below.
    command("push\n/c");
    try std.testing.expectEqualStrings("/c", current());
    try expectEvent("push\n3\n/c");
    // A pop of several (from /c to /) goes back to the guarded screen first, then the rest is held there.
    command("go\n-3");
    try expectEvent("pop\n1\n/a");
    try expectEvent("held\npop\n0\n/");
    try std.testing.expectEqual([2]u32{ 1, 2 }, state());
    try std.testing.expectEqual(@as(u32, 2), back());
    // Proceed runs the rest: one entry back from /a.
    command("proceed");
    try expectEvent("pop\n0\n/");
    try std.testing.expectEqual([2]u32{ 0, 1 }, state());
    try std.testing.expect(screenLeaveGone(7, 0));
    try std.testing.expect(!screenLeaveGone(7, 0));
    // A replace holds by a guard of the top screen, by its level: a Query guard holds a change of the query only.
    reset("/p?x=1");
    screenLeave(9, 2, 0, 0, "1");
    command("replace\n/p?x=2");
    try expectEvent("held\nreplace\n0\n/p?x=2");
    command("stay");
    try expectEvent("stay");
    command("replace\n/p?x=1#f");
    try expectEvent("replace\n0\n/p?x=1#f");
    // A guard of a screen that the pop does not drop holds nothing; a guard outside the screens holds as before.
    command("push\n/q");
    try expectEvent("push\n1\n/q");
    try std.testing.expectEqual(@as(u32, 1), back());
    leaveChanged("0", true);
    try std.testing.expectEqual(@as(u32, 2), back());
    leaveChanged("0", false);
    try std.testing.expect(screenLeaveGone(9, 2));
    try std.testing.expect(take() == null);
}

test "stack: a push of the URL on top is dropped in the mobile mode, kept on the desktop" {
    mobile = true;
    reset("/");
    command("push\n/a");
    command("push\n/a");
    try std.testing.expectEqual([2]u32{ 1, 2 }, state());
    try expectEvent("push\n1\n/a");
    try std.testing.expect(take() == null);
    mobile = false;
    reset("/");
    command("push\n/a");
    command("push\n/a");
    try std.testing.expectEqual([2]u32{ 2, 3 }, state());
    while (take()) |e| free(e);
}

test "the host's own replace (NV5, the restore of the first entry): no guard holds it, the same URL does nothing" {
    reset("/");
    defer reset("");
    leaveChanged("0", true);
    hostReplace("/");
    try std.testing.expect(!pending());
    hostReplace("/home?tab=2");
    try expectEvent("replace\n0\n/home?tab=2");
    try std.testing.expectEqualStrings("/home?tab=2", current());
}

fn expectUrls(want: []const []const u8) !void {
    try std.testing.expectEqual(want.len, urls.items.len);
    for (want, urls.items) |w, u| try std.testing.expectEqualStrings(w, u);
}

fn expectEvents(want: []const []const u8) !void {
    for (want) |w| try expectEvent(w);
    try std.testing.expect(take() == null);
}

test "reset (NV10): the entries at the start that are the same stay, the usual events tell the rest" {
    mobile = true;
    defer mobile = false;
    reset("/");
    command("push\n/a");
    command("push\n/a/1");
    command("push\n/b");
    while (take()) |e| free(e);
    // /, /a stay; /a/1 is replaced, /b goes, /a/2/x comes.
    command("reset\n/\n/a\n/a/2\n/a/2/x");
    try expectUrls(&.{ "/", "/a", "/a/2", "/a/2/x" });
    try std.testing.expectEqual(@as(usize, 3), at);
    try expectEvents(&.{ "pop\n2\n/a/1", "replace\n2\n/a/2", "push\n3\n/a/2/x" });
    // The same list again: nothing.
    command("reset\n/\n/a\n/a/2\n/a/2/x");
    try expectEvents(&.{});
    // A shorter start: a pop only.
    command("reset\n/\n/a");
    try expectUrls(&.{ "/", "/a" });
    try expectEvents(&.{"pop\n1\n/a"});
    // Longer: pushes only. A URL twice in a row is one entry, another origin and an empty line are none.
    command("reset\n/\n/a\n/a\n\nhttps://x.test/\n/c");
    try expectUrls(&.{ "/", "/a", "/c" });
    try expectEvents(&.{"push\n2\n/c"});
    // Another origin in a list is no page to open.
    try std.testing.expect(takeLoad() == null);
    // A URL twice at the end does not replace the entry above with a copy.
    command("reset\n/\n/a\n/a");
    try expectUrls(&.{ "/", "/a" });
    try expectEvents(&.{"pop\n1\n/a"});
    // The first entry differs: all of them are new.
    command("reset\n/login");
    try expectUrls(&.{"/login"});
    try expectEvents(&.{ "pop\n0\n/", "replace\n0\n/login" });
    command("reset");
    command("reset\n");
    try expectUrls(&.{"/login"});
    try expectEvents(&.{});
}

test "reset on the desktop: the forward entries go" {
    reset("/");
    command("push\n/a");
    command("push\n/b");
    command("go\n-1");
    while (take()) |e| free(e);
    command("reset\n/\n/c");
    try expectUrls(&.{ "/", "/c" });
    try expectEvents(&.{"replace\n1\n/c"});
    command("push\n/d");
    command("go\n-2");
    while (take()) |e| free(e);
    command("reset\n/");
    try expectUrls(&.{"/"});
}

test "reset (NV10): a guard of a screen that goes holds it, a guard of a screen that stays does not" {
    mobile = true;
    defer mobile = false;
    reset("/");
    command("push\n/a");
    command("push\n/b");
    command("push\n/c");
    while (take()) |e| free(e);
    // A draft in /a, which stays: free.
    screenLeave(1, 0, 0, 1, "0");
    command("reset\n/\n/a\n/z");
    try expectUrls(&.{ "/", "/a", "/z" });
    while (take()) |e| free(e);
    // A draft in /a, which goes: back to it first, the rest is held there.
    command("push\n/y");
    while (take()) |e| free(e);
    command("reset\n/\n/q\n/r");
    try expectUrls(&.{ "/", "/a" });
    try expectEvents(&.{ "pop\n1\n/a", "held\nreplace\n2\n/r" });
    command("proceed");
    try expectUrls(&.{ "/", "/q", "/r" });
    try expectEvents(&.{ "replace\n1\n/q", "push\n2\n/r" });
    try std.testing.expect(screenLeaveGone(1, 0));
    // A draft in the top screen: held where it is, with the kind of a shorter list; `stay` drops it.
    screenLeave(2, 0, 0, 2, "0");
    command("reset\n/");
    try expectEvents(&.{"held\npop\n0\n/"});
    command("stay");
    try expectEvents(&.{"stay"});
    try expectUrls(&.{ "/", "/q", "/r" });
    try std.testing.expect(screenLeaveGone(2, 0));
    // A change of the query of the top passes a Path guard of its screen, a change of the path does not.
    screenLeave(3, 0, 0, 2, "0");
    command("reset\n/\n/q\n/r?x=1");
    try expectEvents(&.{"replace\n2\n/r?x=1"});
    command("reset\n/\n/q\n/s");
    try expectEvents(&.{"held\nreplace\n2\n/s"});
    command("stay");
    try std.testing.expect(screenLeaveGone(3, 0));
    while (take()) |e| free(e);
    // A guard outside the screens (the root layout) holds by the last URL.
    leaveChanged("0", true);
    defer leaveChanged("0", false);
    command("reset\n/\n/other");
    try expectEvents(&.{"held\nreplace\n1\n/other"});
}

test "link (NV10): the app hears it" {
    reset("/");
    link("/posts/7?x=1");
    try expectEvents(&.{"link\n/posts/7?x=1"});
}

test "tabs (NV11): one list for each tab, a tab mounts at its first selection, a push of another tab's URL goes there" {
    mobile = true;
    defer mobile = false;
    reset("/");
    defer reset("");
    command("tabs\n/\n/profile\n/settings/");
    try expectEvent("tab\n0\n0\n/");
    try std.testing.expectEqual([2]u32{ 0, 3 }, tabState());
    command("push\n/posts/3");
    try expectEvent("push\n1\n/posts/3");
    // The first selection of a tab: its root.
    try std.testing.expect(selectTab(1));
    try expectEvent("tab\n1\n0\n/profile");
    try std.testing.expectEqualStrings("/profile", current());
    try std.testing.expectEqual(@as(u32, 1), back());
    command("push\n/profile/edit?x=1");
    try expectEvent("push\n1\n/profile/edit?x=1");
    // Back to the first tab: its list is as it was.
    try std.testing.expect(selectTab(0));
    try expectEvent("tab\n0\n1\n/posts/3");
    try std.testing.expect(!selectTab(0));
    try std.testing.expect(!selectTab(3));
    try std.testing.expect(take() == null);
    // A push of a URL that the tab /profile owns selects it and pushes there; `/` owns only itself; a URL that no tab
    // owns stays in the active tab.
    command("push\n/profile/photo");
    try expectEvent("tab\n1\n1\n/profile/edit?x=1");
    try expectEvent("push\n2\n/profile/photo");
    command("push\n/profiles");
    try expectEvent("push\n3\n/profiles");
    command("push\n/settings/a");
    try expectEvent("tab\n2\n0\n/settings/");
    try expectEvent("push\n1\n/settings/a");
    // `/`: the first tab and a push there; a push of the URL on top of the tab that owns it only selects the tab.
    command("push\n/");
    try expectEvent("tab\n0\n1\n/posts/3");
    try expectEvent("push\n2\n/");
    command("push\n/settings/a");
    try expectEvent("tab\n2\n1\n/settings/a");
    try std.testing.expect(take() == null);
    // Back at the root of a tab that is not the first selects the first tab.
    command("go\n-1");
    try expectEvent("pop\n0\n/settings/");
    try std.testing.expectEqual(@as(u32, 1), back());
    try std.testing.expect(go(-1));
    try expectEvent("tab\n0\n2\n/");
    // `/profiles` is no page of the tab `/profile` (a root owns its path and the paths below it only).
    command("push\n/profiles");
    try expectEvent("push\n3\n/profiles");
    try std.testing.expect(take() == null);
    // The notes for the host: the moves of the active tab and each change of the tab.
    var tabs: usize = 0;
    var moves: usize = 0;
    while (takeNote()) |n| {
        defer gpa.free(n.url);
        if (n.kind == .tab) tabs += 1 else moves += 1;
    }
    try std.testing.expectEqual([2]usize{ 8, 8 }, [2]usize{ tabs, moves });
}

test "tabs (NV11): the start tab owns the first URL; a guard belongs to its tab; a tab change ends a hold" {
    mobile = true;
    defer mobile = false;
    reset("/profile/edit");
    defer reset("");
    command("tabs\n/\n/profile");
    try expectEvent("tab\n1\n0\n/profile/edit");
    const n = takeNote().?;
    defer gpa.free(n.url);
    try std.testing.expect(n.kind == .tab and n.from == 1 and n.to == 1);
    // At the root of the start tab, which is not the first: Back selects the first tab, which mounts at its root.
    try std.testing.expectEqual(@as(u32, 1), back());
    command("go\n-1");
    try expectEvent("tab\n0\n0\n/");
    command("push\n/a");
    try expectEvent("push\n1\n/a");
    // A guard in screen 1 of tab 1 holds nothing in tab 0; in tab 1 it holds the pop that drops its screen.
    screenLeave(5, 0, 1, 0, "0");
    // A guard of screen 1 of tab 1 does not hold the top (screen 1) of tab 0.
    screenLeave(8, 0, 1, 1, "0");
    try std.testing.expectEqual(@as(u32, 1), back());
    command("replace\n/b");
    try expectEvent("replace\n1\n/b");
    command("replace\n/a");
    try expectEvent("replace\n1\n/a");
    try std.testing.expect(screenLeaveGone(8, 0));
    screenLeave(6, 0, 0, 1, "0");
    try std.testing.expectEqual(@as(u32, 2), back());
    command("go\n-1");
    try expectEvent("held\npop\n0\n/");
    // A tab change ends the hold: `proceed` does nothing then.
    try std.testing.expect(selectTab(1));
    try expectEvent("tab\n1\n0\n/profile/edit");
    command("proceed");
    try std.testing.expect(take() == null);
    try std.testing.expect(screenLeaveGone(6, 0));
    command("push\n/profile/x");
    try expectEvent("push\n1\n/profile/x");
    try std.testing.expectEqual(@as(u32, 1), back());
    screenLeave(7, 0, 1, 1, "0");
    try std.testing.expectEqual(@as(u32, 2), back());
    try std.testing.expect(screenLeaveGone(5, 0) and screenLeaveGone(7, 0));
    // No tabs: the command with no roots, and an app that never sends it, keep one list.
    reset("/");
    command("tabs");
    try std.testing.expectEqual([2]u32{ 0, 0 }, tabState());
    try std.testing.expect(!selectTab(0));
    while (take()) |e| free(e);
    while (takeNote()) |x| gpa.free(x.url);
}

test "tabs and reset (NV11, NV10): the tab of the last URL is selected, the list is its stack" {
    mobile = true;
    defer mobile = false;
    reset("/");
    defer reset("");
    command("tabs\n/\n/profile");
    while (take()) |e| free(e);
    command("reset\n/profile\n/profile/edit");
    try expectEvents(&.{ "tab\n1\n0\n/profile", "push\n1\n/profile/edit" });
    // A last URL that no tab owns: the active tab. The pages that another tab owns are left out (`/`, a parent of the link).
    command("reset\n/\n/profile\n/a");
    try expectUrls(&.{ "/profile", "/a" });
    try std.testing.expectEqual([2]u32{ 1, 2 }, tabState());
    while (take()) |e| free(e);
}

test "each load of a turn is asked, in order (two phone effects both happen)" {
    reset("/");
    command("load\nboink:copy:a\nb");
    command("load\nhttps://one.example");
    command("load\nboink:haptic:tap");
    for ([_][]const u8{ "boink:copy:a\nb", "https://one.example", "boink:haptic:tap" }) |want| {
        const a = ask();
        try std.testing.expectEqual(@as(u32, 4), a.kind);
        try std.testing.expectEqualStrings(want, a.text);
    }
    try std.testing.expectEqual(@as(u32, 0), ask().kind);
}

test "the mobile mode: the Android root declares it, an iOS build has it, macOS and Linux do not (NV12)" {
    try std.testing.expect(mobileMode(.ios, false));
    try std.testing.expect(mobileMode(.linux, true));
    try std.testing.expect(!mobileMode(.macos, false));
    try std.testing.expect(!mobileMode(.linux, false));
    // The iOS engine starts with no flags: `start` gives its first entry `/`, not "" (the root of the stack has a URL).
    mobile = mobileMode(.ios, false);
    defer mobile = false;
    reset("");
    command("start\n/\nfalse\nPath");
    try std.testing.expectEqualStrings("/", current());
}
