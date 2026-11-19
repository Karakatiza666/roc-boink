//! The scripted event driver of the desktop host (docs/gpu/DESIGN.md 8.2, driver part;
//! phase 7): `<app> --script <file>`. It mounts the app into the retained tree, then
//! runs the script's steps. An event step finds its node by selector in the tree (as
//! `TestHost.fire_on`: the nth element that matches and has a handler for the event)
//! and runs the real handler in Roc through the engine (`dispatch`). After the mount
//! and after every event the render law is checked: the tree's canonical dump must
//! equal `View.render` of the model (`roc_render`). The engine's convention check and
//! the tree's prop checks must stay silent. At the end everything is unmounted and
//! dropped, and no Roc allocation may be live.
//!
//! Phase 8 replaces the direct dispatch by DVUI's testing backend (the same scripts).
//!
//! Script lines (`# ` starts a comment, `#id` is a selector; a token is a word or a "quoted string" with
//! `\"`, `\\`, `\n`, `\t`; `@n` picks the nth match, from 0):
//!
//!     args "line1\nline2"          the init flags (first line only)
//!     click SEL [@n]               event `click` ""
//!     type SEL "text" [@n]         the entry's buffer becomes the text; event `input` "text"; focuses it
//!     submit SEL [@n]              event `submit` ""
//!     key enter                    `submit` on the focused text input
//!     toggle SEL [@n]              event `change` "true"/"false" (the opposite of `checked`)
//!     slide SEL NUMBER [@n]        event `change` "NUMBER"
//!     pick SEL KEY [@n]            event `change` "KEY"
//!     fire SEL EVENT "data" [@n]   any handler event
//!     expect text SEL "text" [@n]  the text of the node and its descendants
//!     expect attr SEL NAME "v" [@n]   an attribute value ("<none>" when absent)
//!     expect checked SEL true|false [@n]
//!     expect count SEL N           elements that match
//!     expect calls N               holes and keys holes called by the last step (`TestHost.evals`)
//!     expect law                   the render law now (also checked after every step)
//!     expect html "..."            the canonical dump
//!     expect tasks ["name key" ...]   live task nodes in document order (`TestHost.tasks`)
//!     expect started N             tasks started (`Host.start!`) so far
//!     expect blocks N              live blocks
//!     expect texts SEL ["t" ...]   the text of every match, in document order
//!     mark SEL                     remember the matching nodes (handle, generation)
//!     expect kept SEL              the matches are the marked nodes (moved, not mounted again)
//!     expect task_log ["+arg" "-arg" ...]  task node mounts (+) and frees (-) since the last one
//!
//! A subscription node is an element whose tag is its kind, with that kind as its one
//! event (`fire task task ""` calls a task node's starter, as the scheduler will).
const std = @import("std");
const linux = std.os.linux;
const roc = @import("roc.zig");
const hosted = @import("hosted.zig");
const tree_mod = @import("tree.zig");
const engine_mod = @import("engine/engine.zig");

const Tree = tree_mod.Tree;
const E = engine_mod.Engine(Tree);
const gpa = std.heap.c_allocator;
const NONE = tree_mod.NONE;

/// At most this many script lines (a bound on the run).
const MAX_STEPS = 10_000;

var out: std.ArrayList(u8) = .empty;

fn print(comptime fmt: []const u8, args: anytype) void {
    out.print(gpa, fmt, args) catch roc.guard.fatal("out of memory");
}

fn flush() void {
    var rest = out.items;
    while (rest.len > 0) {
        const n = linux.write(1, rest.ptr, rest.len);
        if (@as(isize, @bitCast(n)) <= 0) break;
        rest = rest[n..];
    }
    out.clearRetainingCapacity();
}

fn readFile(path: []const u8) ?[]u8 {
    const z = gpa.dupeSentinel(u8, path, 0) catch return null;
    defer gpa.free(z);
    const rc = linux.open(z, .{ .ACCMODE = .RDONLY }, 0);
    if (@as(isize, @bitCast(rc)) < 0) return null;
    const fd: i32 = @intCast(rc);
    defer _ = linux.close(fd);
    var buf: std.ArrayList(u8) = .empty;
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = linux.read(fd, &chunk, chunk.len);
        if (@as(isize, @bitCast(n)) < 0) {
            buf.deinit(gpa);
            return null;
        }
        if (n == 0) break;
        buf.appendSlice(gpa, chunk[0..n]) catch return null;
    }
    return buf.toOwnedSlice(gpa) catch null;
}

// ---------------------------------------------------------------- tokens

const Tokens = struct {
    items: [16][]const u8 = undefined,
    n: usize = 0,
    /// The `@n` pick, if any.
    nth: usize = 0,
    /// Unescaped quoted tokens live here.
    arena: std.ArrayList(u8) = .empty,

    fn deinit(t: *Tokens) void {
        t.arena.deinit(gpa);
    }
};

/// Split a line into tokens. Null on a syntax error.
fn tokenize(line: []const u8, t: *Tokens) ?void {
    // Quoted tokens are unescaped into the arena; reserve so slices stay valid.
    t.arena.ensureTotalCapacity(gpa, line.len) catch return null;
    var i: usize = 0;
    while (i < line.len) {
        const c = line[i];
        if (c == ' ' or c == '\t') {
            i += 1;
            continue;
        }
        // A comment is `#` followed by a space or the line end (`#id` is a selector).
        if (c == '#' and (i + 1 == line.len or line[i + 1] == ' ' or line[i + 1] == '\t')) break;
        if (t.n == t.items.len) return null;
        if (c == '"') {
            const start = t.arena.items.len;
            i += 1;
            while (true) : (i += 1) {
                if (i >= line.len) return null;
                const d = line[i];
                if (d == '"') break;
                if (d == '\\') {
                    i += 1;
                    if (i >= line.len) return null;
                    t.arena.appendAssumeCapacity(switch (line[i]) {
                        'n' => '\n',
                        't' => '\t',
                        else => line[i],
                    });
                } else t.arena.appendAssumeCapacity(d);
            }
            i += 1;
            t.items[t.n] = t.arena.items[start..];
            t.n += 1;
            continue;
        }
        const start = i;
        while (i < line.len and line[i] != ' ' and line[i] != '\t') i += 1;
        const w = line[start..i];
        if (w[0] == '@' and w.len > 1) {
            t.nth = std.fmt.parseInt(usize, w[1..], 10) catch return null;
            continue;
        }
        t.items[t.n] = w;
        t.n += 1;
    }
}

// ---------------------------------------------------------------- the run

const Run = struct {
    tree: *Tree,
    line: usize = 0,
    text: []const u8 = "",
    failed: bool = false,
    focus: u32 = NONE,
    events: usize = 0,
    /// `mark`: the nodes (handle, generation) of a selector, for `expect kept`.
    marked: std.ArrayList([2]u32) = .empty,
    /// Task events already compared by `expect task_log`.
    task_seen: usize = 0,

    fn fail(r: *Run, comptime fmt: []const u8, args: anytype) void {
        if (r.failed) return;
        r.failed = true;
        print("FAIL line {d}: {s}\n  ", .{ r.line, r.text });
        print(fmt, args);
        print("\n", .{});
    }

    /// Nodes matching `sel`, in document order.
    fn matches(r: *Run, sel: []const u8) std.ArrayList(u32) {
        var list: std.ArrayList(u32) = .empty;
        r.tree.select(sel, &list);
        return list;
    }

    fn pick(r: *Run, sel: []const u8, nth: usize) ?u32 {
        var list = r.matches(sel);
        defer list.deinit(gpa);
        if (nth >= list.items.len) {
            r.fail("{d} match(es) for {s}, wanted @{d}", .{ list.items.len, sel, nth });
            return null;
        }
        return list.items[nth];
    }

    /// The nth match of `sel` that has a handler for `event`.
    fn target(r: *Run, sel: []const u8, nth: usize, event: []const u8) ?u32 {
        var list = r.matches(sel);
        defer list.deinit(gpa);
        var k: usize = 0;
        for (list.items) |h| {
            if (!r.hasEvent(h, event)) continue;
            if (k == nth) return h;
            k += 1;
        }
        r.fail("no element matches the selector with a \"{s}\" handler: {s} @{d} ({d} match(es) without one)", .{ event, sel, nth, list.items.len - k });
        return null;
    }

    /// A subscription node (as in `TestHost`) is an element with its kind as the tag
    /// and as its one event.
    fn isSub(r: *Run, h: u32) bool {
        const k = r.tree.node(h).kind;
        return k == .sub or k == .task;
    }

    fn hasEvent(r: *Run, h: u32, event: []const u8) bool {
        if (r.isSub(h)) return std.mem.eql(u8, r.tree.tagOf(h), event);
        return r.tree.handlerOf(h, event) != null;
    }

    fn fire(r: *Run, h: u32, event: []const u8, data: []const u8) void {
        r.tree.ops = 0;
        const ok = if (r.isSub(h)) E.fire(r.tree.node(h).sub_block, r.tree.node(h).sub_index, data) else blk: {
            const hd = r.tree.handlerOf(h, event).?;
            break :blk E.dispatch(hd.block, hd.index, data);
        };
        if (!ok) {
            r.fail("the block of the handler is gone", .{});
            return;
        }
        r.events += 1;
        r.afterStep();
    }

    /// The checks after the mount and after every event.
    fn afterStep(r: *Run) void {
        r.law();
        var rep: std.ArrayList(u8) = .empty;
        defer rep.deinit(gpa);
        E.takeReport(&rep);
        if (rep.items.len > 0) r.fail("engine check: {s}", .{rep.items});
        if (r.tree.checks.items.len > 0) {
            r.fail("tree check: {s}", .{r.tree.checks.items});
            r.tree.checks.clearRetainingCapacity();
        }
    }

    fn law(r: *Run) void {
        var dump: std.ArrayList(u8) = .empty;
        defer dump.deinit(gpa);
        r.tree.dump(&dump);
        const want = E.render();
        defer gpa.free(want);
        if (!std.mem.eql(u8, dump.items, want)) r.fail("render law broken\n  tree:   {s}\n  render: {s}", .{ dump.items, want });
    }

    fn step(r: *Run, t: *Tokens) void {
        const w = t.items[0..t.n];
        const cmd = w[0];
        const eq = std.mem.eql;
        if (eq(u8, cmd, "args")) {
            if (r.line != 1 or w.len != 2) r.fail("args takes one string and goes first", .{});
            return;
        }
        if (eq(u8, cmd, "click") or eq(u8, cmd, "submit")) {
            if (w.len != 2) return r.fail("usage: {s} SEL [@n]", .{cmd});
            const h = r.target(w[1], t.nth, cmd) orelse return;
            if (eq(u8, cmd, "click")) r.focus = h;
            return r.fire(h, cmd, "");
        }
        if (eq(u8, cmd, "type")) {
            if (w.len != 3) return r.fail("usage: type SEL \"text\" [@n]", .{});
            const h = r.target(w[1], t.nth, "input") orelse return;
            // The entry's own buffer (what DVUI edits) takes the text first.
            const n = r.tree.node(h);
            n.edit.clearRetainingCapacity();
            n.edit.appendSlice(gpa, w[2]) catch roc.guard.fatal("out of memory");
            r.focus = h;
            return r.fire(h, "input", w[2]);
        }
        if (eq(u8, cmd, "key")) {
            if (w.len != 2) return r.fail("usage: key NAME", .{});
            if (!eq(u8, w[1], "enter")) return r.fail("only `key enter` is supported (phase 8 adds keys)", .{});
            if (r.focus == NONE or !r.tree.node(r.focus).live) return r.fail("no focused node", .{});
            if (r.tree.handlerOf(r.focus, "submit") == null) return r.fail("the focused node has no submit handler", .{});
            return r.fire(r.focus, "submit", "");
        }
        if (eq(u8, cmd, "toggle")) {
            if (w.len != 2) return r.fail("usage: toggle SEL [@n]", .{});
            const h = r.target(w[1], t.nth, "change") orelse return;
            return r.fire(h, "change", if (r.tree.node(h).flags.checked) "false" else "true");
        }
        if (eq(u8, cmd, "slide") or eq(u8, cmd, "pick")) {
            if (w.len != 3) return r.fail("usage: {s} SEL VALUE [@n]", .{cmd});
            const h = r.target(w[1], t.nth, "change") orelse return;
            return r.fire(h, "change", w[2]);
        }
        if (eq(u8, cmd, "fire")) {
            if (w.len != 4) return r.fail("usage: fire SEL EVENT \"data\" [@n]", .{});
            const h = r.target(w[1], t.nth, w[2]) orelse return;
            return r.fire(h, w[2], w[3]);
        }
        if (eq(u8, cmd, "mark")) {
            if (w.len != 2) return r.fail("usage: mark SEL", .{});
            var list = r.matches(w[1]);
            defer list.deinit(gpa);
            r.marked.clearRetainingCapacity();
            for (list.items) |h| r.marked.append(gpa, .{ h, r.tree.node(h).gen }) catch roc.guard.fatal("out of memory");
            return;
        }
        if (eq(u8, cmd, "expect")) return r.expect(w[1..], t.nth);
        r.fail("unknown command {s}", .{cmd});
    }

    fn expectNum(r: *Run, what: []const u8, word: []const u8, got: usize) void {
        const want = std.fmt.parseInt(usize, word, 10) catch return r.fail("not a number: {s}", .{word});
        if (want != got) r.fail("{s}: expected {d}, got {d}", .{ what, want, got });
    }

    fn expect(r: *Run, w: []const []const u8, nth: usize) void {
        const eq = std.mem.eql;
        if (w.len == 0) return r.fail("expect what?", .{});
        const what = w[0];
        if (eq(u8, what, "law")) return r.law();
        if (eq(u8, what, "text") and w.len == 3) {
            const h = r.pick(w[1], nth) orelse return;
            var txt: std.ArrayList(u8) = .empty;
            defer txt.deinit(gpa);
            r.tree.textOf(h, &txt);
            if (!eq(u8, txt.items, w[2])) r.fail("text of {s}: expected \"{s}\", got \"{s}\"", .{ w[1], w[2], txt.items });
            return;
        }
        if (eq(u8, what, "attr") and w.len == 4) {
            const h = r.pick(w[1], nth) orelse return;
            const v = r.tree.attrOf(h, w[2]) orelse "<none>";
            if (!eq(u8, v, w[3])) r.fail("{s} of {s}: expected \"{s}\", got \"{s}\"", .{ w[2], w[1], w[3], v });
            return;
        }
        if (eq(u8, what, "checked") and w.len == 3) {
            const h = r.pick(w[1], nth) orelse return;
            const v = r.tree.node(h).flags.checked;
            if ((eq(u8, w[2], "true")) != v) r.fail("checked of {s}: expected {s}, got {}", .{ w[1], w[2], v });
            return;
        }
        if (eq(u8, what, "texts")) {
            if (w.len < 2) return r.fail("usage: expect texts SEL [\"text\" ...]", .{});
            var list = r.matches(w[1]);
            defer list.deinit(gpa);
            var all: std.ArrayList(u8) = .empty;
            defer all.deinit(gpa);
            var same = list.items.len == w.len - 2;
            for (list.items, 0..) |h, k| {
                const start = all.items.len;
                r.tree.textOf(h, &all);
                if (same and !eq(u8, all.items[start..], w[2 + k])) same = false;
                all.append(gpa, '|') catch roc.guard.fatal("out of memory");
            }
            if (!same) r.fail("texts of {s}: got {s}", .{ w[1], all.items });
            return;
        }
        if (eq(u8, what, "kept") and w.len == 2) {
            // The same nodes (handle and generation) as at `mark`, in any order: a
            // keyed move splices them, it never mounts them again.
            var list = r.matches(w[1]);
            defer list.deinit(gpa);
            if (list.items.len != r.marked.items.len) return r.fail("kept: {d} marked, {d} now", .{ r.marked.items.len, list.items.len });
            for (list.items) |h| {
                const found = for (r.marked.items) |m| {
                    if (m[0] == h and m[1] == r.tree.node(h).gen) break true;
                } else false;
                if (!found) return r.fail("kept: node {d} was mounted after the mark", .{h});
            }
            return;
        }
        if (eq(u8, what, "task_log")) {
            // The task node events since the last `expect task_log`: "+arg" mount, "-arg" free.
            const evs = r.tree.task_events.items[r.task_seen..];
            r.task_seen = r.tree.task_events.items.len;
            var got: std.ArrayList(u8) = .empty;
            defer got.deinit(gpa);
            var same = evs.len == w.len - 1;
            for (evs, 0..) |e, k| {
                const start = got.items.len;
                got.print(gpa, "{s}{s}", .{ if (e.what == .mount) "+" else "-", e.arg }) catch roc.guard.fatal("out of memory");
                if (same and !eq(u8, got.items[start..], w[1 + k])) same = false;
                got.append(gpa, '|') catch roc.guard.fatal("out of memory");
            }
            if (!same) r.fail("task_log: got {s}", .{got.items});
            return;
        }
        if (eq(u8, what, "count") and w.len == 3) {
            var list = r.matches(w[1]);
            defer list.deinit(gpa);
            return r.expectNum("count", w[2], list.items.len);
        }
        if (eq(u8, what, "calls") and w.len == 2) return r.expectNum("hole calls of the last step", w[1], E.STAT_CALLS);
        if (eq(u8, what, "started") and w.len == 2) return r.expectNum("tasks started", w[1], hosted.started.items.len);
        if (eq(u8, what, "blocks") and w.len == 2) return r.expectNum("live blocks", w[1], E.liveBlocks());
        if (eq(u8, what, "html") and w.len == 2) {
            var dump: std.ArrayList(u8) = .empty;
            defer dump.deinit(gpa);
            r.tree.dump(&dump);
            if (!eq(u8, dump.items, w[1])) r.fail("html:\n  expected {s}\n  got      {s}", .{ w[1], dump.items });
            return;
        }
        if (eq(u8, what, "tasks")) {
            var list: std.ArrayList([]const u8) = .empty;
            defer list.deinit(gpa);
            r.tree.tasks(0, &list);
            var same = list.items.len == w.len - 1;
            if (same) for (list.items, w[1..]) |a, b| {
                same = same and eq(u8, a, b);
            };
            if (!same) {
                r.fail("tasks: expected {d}, got {d}:", .{ w.len - 1, list.items.len });
                for (list.items) |a| print("  \"{s}\"", .{a});
                print("\n", .{});
            }
            return;
        }
        r.fail("unknown expect", .{});
    }
};

/// Run script `path` on the linked app. Exit code 0 when every step passed and no
/// Roc allocation is live at the end.
pub fn run(path: []const u8) u8 {
    defer flush();
    const src = readFile(path) orelse {
        print("cannot read {s}\n", .{path});
        return 2;
    };
    defer gpa.free(src);
    var tree = Tree.init(gpa) catch roc.guard.fatal("out of memory");
    var r = Run{ .tree = &tree };

    // The flags: an `args` first line, else "".
    var flags: []const u8 = "";
    var first = Tokens{};
    defer first.deinit();
    {
        var lines = std.mem.splitScalar(u8, src, '\n');
        const l1 = lines.next() orelse "";
        if (tokenize(l1, &first) != null and first.n == 2 and std.mem.eql(u8, first.items[0], "args")) flags = first.items[1];
    }

    E.start(&tree, flags);
    r.line = 0;
    r.text = "(mount)";
    r.afterStep();
    print("mount: {d} hole calls, {d} tree ops, {d} blocks, {d} nodes\n", .{ E.STAT_CALLS, tree.ops, E.liveBlocks(), tree.liveCount() });

    var lines = std.mem.splitScalar(u8, src, '\n');
    var n: usize = 0;
    while (lines.next()) |line| {
        n += 1;
        if (n > MAX_STEPS) {
            r.fail("more than {d} lines", .{MAX_STEPS});
            break;
        }
        r.line = n;
        r.text = std.mem.trim(u8, line, " \t\r");
        var t = Tokens{};
        defer t.deinit();
        if (tokenize(line, &t) == null) {
            r.fail("syntax error", .{});
            break;
        }
        if (t.n == 0) continue;
        const events = r.events;
        r.step(&t);
        if (r.failed) break;
        if (r.events > events) print("ok {d}: {s} ({d} hole calls, {d} tree ops)\n", .{ n, r.text, E.STAT_CALLS, tree.ops }) else print("ok {d}: {s}\n", .{ n, r.text });
    }

    const events = r.events;
    r.marked.deinit(gpa);
    E.deinit();
    hosted.dropStarted();
    const tree_live = tree.liveCount();
    tree.deinit();
    out.print(gpa, "{s}: {d} events, law after each; live {d}, tree nodes left {d}\n", .{ if (r.failed) "FAILED" else "passed", events, roc.live, tree_live }) catch {};
    if (r.failed) return 1;
    return if (roc.live == 0 and tree_live == 0) 0 else 1;
}
