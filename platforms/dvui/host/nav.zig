//! The router on DVUI (DV3, docs/DVUI_PARITY_DESIGN.md 4.1): the port `boink.nav`. The history
//! is the macOS host's (`platforms/macos/engine/nav.zig`, module `boink_nav`, used as it is:
//! the commands of `Router`, the stack, the events `push\nINDEX\nURL`, `replace\n...`,
//! `pop\n...`). This file is the glue: the mounted `<boink:port name="boink.nav">`
//! subscriptions, the start URL from the flags, the Back and Forward gestures of the window
//! (Alt+Left, Alt+Right, mouse buttons 4 and 5, as on Blitz), and `Router.load!` of an
//! `http(s)` URL, which opens the system browser (`xdg-open`; macOS `open`) in a real run.
//!
//! The engine (`engine/engine.zig`) calls `mounted` and `unmounted` for each subscription,
//! sends each command of a handler here (`Host.call!` kind 92, `tasks.zig`), and after the
//! outermost act fires each event on the subscriptions (`deliver` there), never inside the
//! handler that sent the command.
//!
//! Leave guards (`<boink:leave>`): each mounted `leave` subscription is counted by its level
//! (`core.leaveChanged`), so the history holds a navigation as on the web and Blitz. While one
//! is mounted, a close of the main window that has no `on_close` asks first ("Discard unsaved
//! changes?", `windows.leaveQuestion`): `ask`, then `answer`, read once by `takeAnswer`.
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;
extern "c" var environ: [*:null]?[*:0]u8;
/// The history and its texts (pure Zig state; the macOS and Android engines use the same file).
pub const core = @import("boink_nav");

const gpa = std.heap.c_allocator;
const eq = std.mem.eql;

/// A subscription: its block handle and index in the block.
pub const Sub = struct { block: u64, index: u32 };

/// The mounted `boink.nav` subscriptions, in mount order.
var subs: std.ArrayList(Sub) = .empty;

/// A real run (the window loop, `--run`): `Router.load!` opens the system browser. A test run
/// (`--script`, `--boink-test`, `--boink-spec`) opens nothing.
pub var open_urls = false;

/// The URLs the app asked the system to open in a test run, last first (`expect load`), owned.
var loads: std.ArrayList([]u8) = .empty;

/// The mounted leave guards by level (0 Path, 1 Query, 2 Fragment).
var guards: [3]u32 = .{ 0, 0, 0 };
/// The close question is on screen; its answer (true: Discard) until `takeAnswer` reads it.
var asking = false;
var answered: ?bool = null;
/// The close questions asked since the start (`expect asked`).
var asked: u64 = 0;

/// A test-only host mutant of the spec hosts (`BOINK_SPEC_MUTANT`, `scripts/spec-driver.sh`):
/// `dvui-nav-events-dropped` delivers no event, `dvui-nav-gestures-ignored` maps no gesture,
/// `dvui-leave-back-ignored` and `dvui-leave-navigate-ignored` let the host's own Back and
/// push pass a leave guard.
const Mutant = enum { none, events_dropped, gestures_ignored, back_unguarded, navigate_unguarded };
const spec_host = @hasDecl(@import("root"), "spec_steps");
var mutant_read = false;
var mutant_v: Mutant = .none;

fn mutant(m: Mutant) bool {
    if (!spec_host) return false;
    if (!mutant_read) {
        mutant_read = true;
        const v = std.mem.span(std.c.getenv("BOINK_SPEC_MUTANT") orelse "");
        if (eq(u8, v, "dvui-nav-events-dropped")) mutant_v = .events_dropped;
        if (eq(u8, v, "dvui-nav-gestures-ignored")) mutant_v = .gestures_ignored;
        if (eq(u8, v, "dvui-leave-back-ignored")) mutant_v = .back_unguarded;
        if (eq(u8, v, "dvui-leave-navigate-ignored")) mutant_v = .navigate_unguarded;
    }
    return mutant_v == m;
}

fn oom() noreturn {
    @panic("nav: out of memory");
}

/// The start of the engine (before `init!`): the history is one entry, the route of the flags'
/// first line when it is a path (`/...`), else `/`.
pub fn start(flags: []const u8) void {
    core.gpa = gpa;
    const first = core.fromFlags(flags);
    core.reset(if (first.len == 0) "/" else first);
    subs.clearRetainingCapacity();
    guards = .{ 0, 0, 0 };
    asking = false;
    answered = null;
    asked = 0;
}

fn isNav(kind: []const u8, arg: []const u8) bool {
    return eq(u8, kind, "port") and eq(u8, arg, "boink.nav");
}

/// Subscription `index` of block `block` was mounted.
pub fn mounted(block: u64, index: u32, kind: []const u8, arg: []const u8) void {
    if (isNav(kind, arg)) subs.append(gpa, .{ .block = block, .index = index }) catch oom();
    if (eq(u8, kind, "leave")) {
        core.leaveChanged(arg, true);
        guards[level(arg)] += 1;
    }
}

/// Subscription `index` of block `block` stopped (its block is freed).
pub fn unmounted(block: u64, index: u32, kind: []const u8, arg: []const u8) void {
    if (isNav(kind, arg)) {
        for (subs.items, 0..) |s, n| if (s.block == block and s.index == index) {
            _ = subs.orderedRemove(n);
            break;
        };
    }
    if (eq(u8, kind, "leave")) {
        core.leaveChanged(arg, false);
        guards[level(arg)] -|= 1;
    }
}

fn level(arg: []const u8) usize {
    return @min(std.fmt.parseInt(usize, arg, 10) catch 0, 2);
}

/// A leave guard is mounted: a close of the main window asks first.
pub fn guarded() bool {
    return guards[0] + guards[1] + guards[2] > 0;
}

/// Put the close question on screen. No-op while it is there.
pub fn ask() void {
    if (asking) return;
    asking = true;
    asked += 1;
}

pub fn isAsking() bool {
    return asking;
}

pub fn askedCount() u64 {
    return asked;
}

/// The user's answer to the question (true: Discard).
pub fn answer(discard: bool) void {
    if (!asking) return;
    asking = false;
    answered = discard;
}

/// The answer since the last call, or null.
pub fn takeAnswer() ?bool {
    defer answered = null;
    return answered;
}

/// The host's own Back and Forward (`core.go`), held by a guard.
pub fn go(n: i64) bool {
    if (mutant(.back_unguarded)) return unguarded(.{ .go = n });
    return core.go(n);
}

/// The host's own push (`core.hostPush`), held by a guard.
pub fn push(url: []const u8) void {
    if (mutant(.navigate_unguarded)) _ = unguarded(.{ .push = url }) else core.hostPush(url);
}

/// The mutants' move: the guards are uncounted while it is made.
fn unguarded(move: union(enum) { go: i64, push: []const u8 }) bool {
    const names = [3][]const u8{ "0", "1", "2" };
    for (guards, names) |n, l| for (0..n) |_| core.leaveChanged(l, false);
    defer for (guards, names) |n, l| for (0..n) |_| core.leaveChanged(l, true);
    switch (move) {
        .go => |n| return core.go(n),
        .push => |u| {
            core.hostPush(u);
            return true;
        },
    }
}

/// The next event for the port and a copy of the subscriptions that hear it (both owned: free
/// them with `free`), or null when no event waits. With no subscription the event is dropped.
pub fn next() ?struct { ev: []u8, subs: []Sub } {
    const ev = core.take() orelse return null;
    if (mutant(.events_dropped)) return .{ .ev = ev, .subs = gpa.alloc(Sub, 0) catch oom() };
    return .{ .ev = ev, .subs = gpa.dupe(Sub, subs.items) catch oom() };
}

pub fn free(ev: []u8, s: []Sub) void {
    core.free(ev);
    gpa.free(s);
}

/// After the events of a turn: the notes for a native host (DVUI has no history UI) are
/// dropped, and a URL to open goes to the system browser (a real run) or to `loads` (a test).
pub fn afterTurn() void {
    while (core.takeNote()) |n| core.free(n.url);
    const url = core.takeLoad() orelse return;
    if (open_urls) {
        defer core.free(url);
        if (std.mem.startsWith(u8, url, "http://") or std.mem.startsWith(u8, url, "https://")) openUrl(url);
        return;
    }
    loads.append(gpa, url) catch oom();
}

/// The last URL the app asked to open in a test run, or null.
pub fn lastLoad() ?[]const u8 {
    return if (loads.items.len == 0) null else loads.items[loads.items.len - 1];
}

/// At the end of a run: nothing is left.
pub fn deinit() void {
    for (loads.items) |l| core.free(l);
    loads.deinit(gpa);
    loads = .empty;
    subs.deinit(gpa);
    subs = .empty;
    core.reset("");
}

/// `xdg-open URL` (macOS `open URL`), not waited for: a double fork, so no child is left to reap.
/// Windows: `os.open_argv` started and forgotten (`winsys.spawnDetached`).
fn openUrl(url: []const u8) void {
    if (os.is_windows) {
        var argv: [3][]const u8 = undefined;
        for (os.open_argv, 0..) |a, k| argv[k] = a;
        argv[os.open_argv.len] = url;
        return os.winsys.spawnDetached(gpa, argv[0 .. os.open_argv.len + 1]);
    }
    const z = gpa.dupeSentinel(u8, url, 0) catch oom();
    defer gpa.free(z);
    const argv = [_:null]?[*:0]const u8{ "/bin/sh", "-c", "exec " ++ os.open_cmd ++ " \"$1\" >/dev/null 2>&1", "sh", z.ptr };
    const envp: [*:null]const ?[*:0]const u8 = @ptrCast(environ);
    const rc = sys.fork();
    if (sys.errno(rc) != .SUCCESS) return;
    if (rc == 0) {
        // Only raw syscalls in the child.
        const rc2 = sys.fork();
        if (rc2 == 0) {
            _ = sys.setsid();
            _ = sys.execve("/bin/sh", &argv, envp);
            os.exitNow(127);
        }
        os.exitNow(0);
    }
    var st: i32 = 0;
    _ = sys.wait4(@intCast(rc), &st, 0, null);
}

// ---------------------------------------------------------------- gestures

/// A key of a Back or Forward gesture.
pub const Arrow = enum { left, right, other };

/// The entries a key press moves along the history (Blitz's rule, `nav.rs`): Alt+Left is
/// Back (-1), Alt+Right Forward (1), with no other modifier; else null.
pub fn keyGesture(alt: bool, other_mods: bool, key: Arrow) ?i64 {
    if (mutant(.gestures_ignored)) return null;
    if (!alt or other_mods) return null;
    return switch (key) {
        .left => -1,
        .right => 1,
        .other => null,
    };
}

/// The entries a mouse button press moves: button 4 is Back, 5 Forward; else null.
pub fn buttonGesture(button: u8) ?i64 {
    if (mutant(.gestures_ignored)) return null;
    return switch (button) {
        4 => -1,
        5 => 1,
        else => null,
    };
}

/// The gestures of the last frame, for the walk to run after its records (`take`).
var gestures: std.ArrayList(i64) = .empty;

pub fn gesture(n: i64) void {
    gestures.append(gpa, n) catch oom();
}

/// The gestures since the last call (owned by the caller: free with `freeGestures`).
pub fn takeGestures() []i64 {
    if (gestures.items.len == 0) return &.{};
    return gestures.toOwnedSlice(gpa) catch oom();
}

pub fn freeGestures(g: []i64) void {
    if (g.len > 0) gpa.free(g);
}

test "gestures: Alt+Left and Alt+Right, mouse buttons 4 and 5" {
    try std.testing.expectEqual(@as(?i64, -1), keyGesture(true, false, .left));
    try std.testing.expectEqual(@as(?i64, 1), keyGesture(true, false, .right));
    try std.testing.expectEqual(@as(?i64, null), keyGesture(false, false, .left));
    try std.testing.expectEqual(@as(?i64, null), keyGesture(true, true, .left));
    try std.testing.expectEqual(@as(?i64, null), keyGesture(true, false, .other));
    try std.testing.expectEqual(@as(?i64, -1), buttonGesture(4));
    try std.testing.expectEqual(@as(?i64, 1), buttonGesture(5));
    try std.testing.expectEqual(@as(?i64, null), buttonGesture(1));
}

test "leave guards: the history holds, the close question answers once" {
    start("/a");
    defer deinit();
    try std.testing.expect(!guarded());
    mounted(1, 0, "leave", "0");
    try std.testing.expect(guarded());
    push("/b");
    const held = next().?;
    try std.testing.expectEqualStrings("held\npush\n1\n/b", held.ev);
    free(held.ev, held.subs);
    try std.testing.expectEqualStrings("/a", core.current());
    ask();
    ask();
    try std.testing.expectEqual(@as(u64, 1), askedCount());
    try std.testing.expect(takeAnswer() == null);
    answer(false);
    try std.testing.expectEqual(@as(?bool, false), takeAnswer());
    try std.testing.expect(takeAnswer() == null);
    unmounted(1, 0, "leave", "0");
    try std.testing.expect(!guarded());
    push("/b");
    const made = next().?;
    free(made.ev, made.subs);
    try std.testing.expectEqualStrings("/b", core.current());
}

test "the port: commands, events to the mounted subscriptions, the start URL" {
    start("/start\n0\nrest");
    defer deinit();
    try std.testing.expectEqualStrings("/start", core.current());
    mounted(7, 0, "port", "boink.nav");
    mounted(7, 1, "port", "other");
    core.command("push\n/a");
    const e = next().?;
    try std.testing.expectEqualStrings("push\n1\n/a", e.ev);
    try std.testing.expectEqual(@as(usize, 1), e.subs.len);
    try std.testing.expectEqual(@as(u32, 0), e.subs[0].index);
    free(e.ev, e.subs);
    try std.testing.expect(next() == null);
    try std.testing.expect(core.go(-1));
    const p = next().?;
    try std.testing.expectEqualStrings("pop\n0\n/start", p.ev);
    free(p.ev, p.subs);
    unmounted(7, 0, "port", "boink.nav");
    core.command("push\n/b");
    const q = next().?;
    try std.testing.expectEqual(@as(usize, 0), q.subs.len);
    free(q.ev, q.subs);
    core.command("load\nhttps://example.org/");
    afterTurn();
    try std.testing.expectEqualStrings("https://example.org/", lastLoad().?);
}
