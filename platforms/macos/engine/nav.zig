//! The router's host on macOS (RT6, docs/TEMPLATES_DESIGN.md 4.6, `packages/core/Router.roc`):
//! the port `boink.nav`. The commands of `Router` arrive as texts (`push\nURL`, `replace\nURL`,
//! `go\nN`, `load\nURL`, and `start`, `proceed`, `stay`, which are recorded only) through
//! `Ctx.port_send!`; the host keeps the history stack, and answers each navigation with its
//! event text on the port (`push\nINDEX\nURL`, `replace\nINDEX\nURL`, `pop\nINDEX\nURL`), which
//! `Router.event` reads. The adapter delivers the events after the handler that sent the
//! command (`take`), never inside it. A `go` past either end does nothing, as on the web.
//!
//! Pure state and text, so the Linux unit tests run it; no AppKit.
const std = @import("std");

/// The allocator of the engine (`root.zig` sets it at the start); page-backed until then.
pub var gpa: std.mem.Allocator = std.heap.page_allocator;

/// The history entries (their URLs) and the index of the current one.
var urls: std.ArrayList([]u8) = .empty;
var at: usize = 0;
/// The events waiting for delivery (owned texts), oldest first.
var events: std.ArrayList([]u8) = .empty;
/// What the host is told (`takeNote`): the kind and the entries before and after.
pub const Note = struct { kind: enum { push, replace, pop }, from: usize, to: usize };
var notes: std.ArrayList(Note) = .empty;
/// A URL for the system to open (`load`, or a push to another origin), owned; null: none.
var load_url: ?[]u8 = null;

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
    notes.clearRetainingCapacity();
    if (load_url) |l| gpa.free(l);
    load_url = null;
    if (focus_sel) |f| gpa.free(f);
    focus_sel = null;
    for (scrolls.items) |t| gpa.free(t);
    scrolls.clearRetainingCapacity();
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

fn push(url: []const u8) void {
    if (isOtherOrigin(url)) return loadUrl(url);
    if (urls.items.len == 0) reset("");
    const from = at;
    // A push drops the entries after the current one.
    while (urls.items.len > at + 1) gpa.free(urls.pop().?);
    urls.append(gpa, dupe(url)) catch oom();
    at += 1;
    emit("push");
    notes.append(gpa, .{ .kind = .push, .from = from, .to = at }) catch oom();
}

fn replace(url: []const u8) void {
    if (isOtherOrigin(url)) return loadUrl(url);
    if (urls.items.len == 0) reset("");
    gpa.free(urls.items[at]);
    urls.items[at] = dupe(url);
    emit("replace");
    notes.append(gpa, .{ .kind = .replace, .from = at, .to = at }) catch oom();
}

/// `n` entries along the history; false (nothing happens) past either end or for 0.
pub fn go(n: i64) bool {
    if (n == 0) return false;
    const target = @as(i64, @intCast(at)) + n;
    if (target < 0 or target >= urls.items.len) return false;
    const from = at;
    at = @intCast(target);
    emit("pop");
    notes.append(gpa, .{ .kind = .pop, .from = from, .to = at }) catch oom();
    return true;
}

fn loadUrl(url: []const u8) void {
    if (load_url) |l| gpa.free(l);
    load_url = dupe(url);
}

/// A command of the port `boink.nav` (the text `Router` sends). Its event, if any, waits in
/// the queue. `start`, `proceed`, `stay` and anything unknown change nothing.
pub fn command(text: []const u8) void {
    const nl = std.mem.indexOfScalar(u8, text, '\n');
    const verb = if (nl) |i| text[0..i] else text;
    const arg = if (nl) |i| text[i + 1 ..] else "";
    if (std.mem.eql(u8, verb, "push")) {
        push(arg);
    } else if (std.mem.eql(u8, verb, "replace")) {
        replace(arg);
    } else if (std.mem.eql(u8, verb, "go")) {
        _ = go(std.fmt.parseInt(i64, arg, 10) catch 0);
    } else if (std.mem.eql(u8, verb, "load")) {
        loadUrl(arg);
    }
}

/// The host's own push (a deep link while the app runs, the spec step `navigate`).
pub fn hostPush(url: []const u8) void {
    push(url);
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

/// The URL the app asked the system to open, or null; the caller frees it with `free`.
pub fn takeLoad() ?[]u8 {
    const l = load_url;
    load_url = null;
    return l;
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

/// `ctx.scroll_to!(selector, target, align)`: the host scrolls the first lazy list at or in the
/// first element that `selector` matches, after the turn.
pub fn askScroll(request: []const u8) void {
    scrolls.append(gpa, dupe(request)) catch oom();
}

/// One ask: `kind` 1, 2, 3 a navigation (push, replace, pop) with the entries before and after;
/// 4 a URL for the system to open (`text`); 5 a focus request (`text` `first\nSELECTOR` or `last\nSELECTOR`);
/// 6 a scroll request (`text` `SELECTOR\nk KEY ALIGN` or `SELECTOR\ni INDEX ALIGN`); 0 nothing.
pub const Ask = struct { kind: u32 = 0, from: u32 = 0, to: u32 = 0, text: []const u8 = "" };

var ask_buf: ?[]u8 = null;

/// The next ask, oldest first (navigations, then a load, then a focus); the text is valid
/// until the next call.
pub fn ask() Ask {
    if (ask_buf) |b| gpa.free(b);
    ask_buf = null;
    if (takeNote()) |n| return .{ .kind = switch (n.kind) {
        .push => 1,
        .replace => 2,
        .pop => 3,
    }, .from = @intCast(n.from), .to = @intCast(n.to) };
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
        .{ .kind = 1, .from = 0, .to = 1 },
        .{ .kind = 3, .from = 1, .to = 0 },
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
