//! Script helpers shared by the two drivers of the script language: the headless driver
//! (`script.zig`) and the window loop's scripted input (`loop.zig`). Added with the
//! app-facing runner (`--boink-test`, docs/dvui/TESTING.md, improve-C T1):
//!
//! - **Text selectors.** An interaction step takes `text "..."` in place of SEL
//!   (`click text "Sign up"`): the elements whose whole text is exactly that.
//!   `rewriteText` turns the two words into one selector (`TEXT_SEL` + the text) and
//!   `select` matches both kinds.
//! - **Exactly one target** (`target`): without `@n`, a selector that matches two or more
//!   nodes with the handler fails, and one that matches none names the nearest ids, tags,
//!   classes and texts (`nearest`, edit distance).
//! - **State expectations** (`expect`): `model`, `requests`, `counters`.
const std = @import("std");
const roc = @import("roc.zig");
const tasks = @import("tasks.zig");
const tree_mod = @import("tree.zig");
const engine_mod = @import("engine/engine.zig");

const Tree = tree_mod.Tree;
const E = engine_mod.Engine(Tree);
const NONE = tree_mod.NONE;
const gpa = std.heap.c_allocator;

fn oom() noreturn {
    roc.guard.fatal("out of memory");
}

/// The prefix of a text selector: no CSS selector starts with it.
pub const TEXT_SEL = "\x01text:";

pub fn isTextSel(sel: []const u8) bool {
    return std.mem.startsWith(u8, sel, TEXT_SEL);
}

/// Batch 3B: the prefix of an accessible-name selector (`click name "Save"`): the
/// nodes whose accessible name (`Dvui.a11y`, or a `field`'s caption) is exactly that.
pub const NAME_SEL = "\x01name:";

pub fn isNameSel(sel: []const u8) bool {
    return std.mem.startsWith(u8, sel, NAME_SEL);
}

/// A selector as the script wrote it.
pub fn selName(sel: []const u8, buf: []u8) []const u8 {
    if (isNameSel(sel)) return std.fmt.bufPrint(buf, "name \"{s}\"", .{sel[NAME_SEL.len..]}) catch sel[NAME_SEL.len..];
    if (!isTextSel(sel)) return sel;
    return std.fmt.bufPrint(buf, "text \"{s}\"", .{sel[TEXT_SEL.len..]}) catch sel[TEXT_SEL.len..];
}

/// The word count of an interaction step with its selector (`click SEL` is 2), or null.
pub fn interactionArity(cmd: []const u8) ?usize {
    const table = [_]struct { []const u8, usize }{
        .{ "click", 2 }, .{ "submit", 2 }, .{ "toggle", 2 }, .{ "type", 3 },     .{ "slide", 3 },
        .{ "pick", 3 },  .{ "fire", 4 },   .{ "focus", 2 },  .{ "click_at", 4 },
    };
    for (table) |e| if (std.mem.eql(u8, e[0], cmd)) return e[1];
    return null;
}

/// `VERB text "..." REST`: the words with one text selector in place of the two;
/// otherwise `w` as it is. `sel` holds the selector, `ww` the words.
pub fn rewriteText(w: []const []const u8, sel: *std.ArrayList(u8), ww: *[16][]const u8) []const []const u8 {
    const by_name = w.len >= 3 and std.mem.eql(u8, w[1], "name");
    if (w.len < 3 or !(std.mem.eql(u8, w[1], "text") or by_name)) return w;
    const a = interactionArity(w[0]) orelse return w;
    if (w.len != a + 1) return w;
    sel.clearRetainingCapacity();
    sel.appendSlice(gpa, if (by_name) NAME_SEL else TEXT_SEL) catch oom();
    sel.appendSlice(gpa, w[2]) catch oom();
    ww[0] = w[0];
    ww[1] = sel.items;
    for (w[3..], 2..) |x, k| ww[k] = x;
    return ww[0 .. w.len - 1];
}

/// The matches of a selector (CSS-like or text) in document order.
pub fn select(t: *Tree, sel: []const u8, list: *std.ArrayList(u32)) void {
    if (isNameSel(sel)) return nameMatches(t, 0, sel[NAME_SEL.len..], list);
    if (!isTextSel(sel)) return t.select(sel, list);
    var txt: std.ArrayList(u8) = .empty;
    defer txt.deinit(gpa);
    textMatches(t, 0, sel[TEXT_SEL.len..], &txt, list);
}

fn nameMatches(t: *Tree, h: u32, want: []const u8, list: *std.ArrayList(u32)) void {
    const n = t.node(h);
    if (h != 0 and n.pkind == .element) {
        if (t.accessibleName(h)) |nm| if (std.mem.eql(u8, nm, want)) list.append(gpa, h) catch oom();
    }
    var c = n.first;
    while (c != NONE) : (c = t.node(c).next) nameMatches(t, c, want, list);
}

fn textMatches(t: *Tree, h: u32, want: []const u8, txt: *std.ArrayList(u8), list: *std.ArrayList(u32)) void {
    const n = t.node(h);
    if (h != 0 and (n.pkind == .element or n.pkind == .sub)) {
        txt.clearRetainingCapacity();
        t.textOf(h, txt);
        if (std.mem.eql(u8, txt.items, want)) list.append(gpa, h) catch oom();
    }
    var c = n.first;
    while (c != NONE) : (c = t.node(c).next) textMatches(t, c, want, txt, list);
}

/// A subscription node (as in `TestHost`) is an element with its kind as the tag and as
/// its one event.
pub fn isSub(t: *Tree, h: u32) bool {
    const k = t.node(h).kind;
    return k == .sub or k == .task;
}

pub fn hasEvent(t: *Tree, h: u32, event: []const u8) bool {
    if (isSub(t, h)) return std.mem.eql(u8, t.tagOf(h), event);
    return t.handlerOf(h, event) != null;
}

/// The result of `target`: the node, or the failure message (owned by the caller).
pub const Target = union(enum) { node: u32, fail: []u8 };

/// The nth match of `sel` that has a handler for `event`. Without `@n` (`given`) there
/// must be exactly one.
pub fn target(t: *Tree, sel: []const u8, nth: usize, given: bool, event: []const u8) Target {
    var list: std.ArrayList(u32) = .empty;
    defer list.deinit(gpa);
    select(t, sel, &list);
    var with: std.ArrayList(u32) = .empty;
    defer with.deinit(gpa);
    // E8: a node in a leaving range is not hit (its block is frozen).
    for (list.items) |h| if (hasEvent(t, h, event) and !t.isLeaving(h)) with.append(gpa, h) catch oom();
    var nb: [256]u8 = undefined;
    const name = selName(sel, &nb);
    var msg: std.ArrayList(u8) = .empty;
    if (with.items.len >= 2 and !given) {
        msg.print(gpa, "{d} elements match {s} with a \"{s}\" handler; add @n to pick one:", .{ with.items.len, name, event }) catch oom();
        for (with.items, 0..) |h, k| {
            if (k == 8) {
                msg.appendSlice(gpa, "\n    ...") catch oom();
                break;
            }
            msg.print(gpa, "\n    @{d}: ", .{k}) catch oom();
            describe(t, h, &msg);
        }
        return .{ .fail = msg.toOwnedSlice(gpa) catch oom() };
    }
    if (nth < with.items.len) {
        msg.deinit(gpa);
        return .{ .node = with.items[nth] };
    }
    msg.print(gpa, "no element matches the selector with a \"{s}\" handler: {s} @{d} ({d} match(es) without one)", .{ event, name, nth, list.items.len - with.items.len }) catch oom();
    // Nothing matches at all: the nearest of every element; else of those with the handler.
    nearest(t, sel, if (list.items.len == 0) null else event, &msg);
    return .{ .fail = msg.toOwnedSlice(gpa) catch oom() };
}

/// `tag#id.class text "..."` of a node, for messages.
pub fn describe(t: *Tree, h: u32, o: *std.ArrayList(u8)) void {
    o.appendSlice(gpa, t.tagOf(h)) catch oom();
    if (t.attrOf(h, "id")) |id| o.print(gpa, "#{s}", .{id}) catch oom();
    if (t.attrOf(h, "class")) |cl| {
        var it = std.mem.tokenizeScalar(u8, cl, ' ');
        while (it.next()) |c| o.print(gpa, ".{s}", .{c}) catch oom();
    }
    var txt: std.ArrayList(u8) = .empty;
    defer txt.deinit(gpa);
    t.textOf(h, &txt);
    if (txt.items.len > 0) o.print(gpa, " text \"{s}\"", .{txt.items[0..@min(txt.items.len, 40)]}) catch oom();
}

/// The (at most 5) selectors or texts in the tree nearest to `sel` (edit distance), as
/// "\n  nearest: ...". With `event`, only nodes with that handler are named.
pub fn nearest(t: *Tree, sel: []const u8, event: ?[]const u8, o: *std.ArrayList(u8)) void {
    const Cand = struct { s: []u8, d: usize };
    var cands: std.ArrayList(Cand) = .empty;
    defer {
        for (cands.items) |c| gpa.free(c.s);
        cands.deinit(gpa);
    }
    const text_sel = isTextSel(sel);
    const want = if (text_sel) sel[TEXT_SEL.len..] else sel;
    var txt: std.ArrayList(u8) = .empty;
    defer txt.deinit(gpa);
    for (t.nodes.items, 0..) |n, hu| {
        const h: u32 = @intCast(hu);
        if (h == 0 or !n.live or (n.pkind != .element and n.pkind != .sub)) continue;
        if (event) |e| if (!hasEvent(t, h, e)) continue;
        var forms: [4]?[]u8 = .{ null, null, null, null };
        if (text_sel) {
            txt.clearRetainingCapacity();
            t.textOf(h, &txt);
            if (txt.items.len > 0) forms[0] = std.fmt.allocPrint(gpa, "text \"{s}\"", .{txt.items}) catch null;
        } else {
            const tag = t.tagOf(h);
            forms[0] = gpa.dupe(u8, tag) catch null;
            if (t.attrOf(h, "id")) |id| {
                forms[1] = std.fmt.allocPrint(gpa, "#{s}", .{id}) catch null;
                forms[2] = std.fmt.allocPrint(gpa, "{s}#{s}", .{ tag, id }) catch null;
            }
            if (t.attrOf(h, "class")) |cl| forms[3] = std.fmt.allocPrint(gpa, "{s}.{s}", .{ tag, std.mem.trim(u8, cl, " ") }) catch null;
        }
        for (forms) |f| {
            const fs = f orelse continue;
            const key = if (text_sel) fs[6 .. fs.len - 1] else fs;
            const dup = for (cands.items) |c| {
                if (std.mem.eql(u8, c.s, fs)) break true;
            } else false;
            if (dup) {
                gpa.free(fs);
                continue;
            }
            cands.append(gpa, .{ .s = fs, .d = editDistance(want, key) }) catch oom();
        }
    }
    if (cands.items.len == 0) return;
    std.mem.sort(Cand, cands.items, {}, struct {
        fn lt(_: void, a: Cand, b: Cand) bool {
            return a.d < b.d or (a.d == b.d and std.mem.lessThan(u8, a.s, b.s));
        }
    }.lt);
    o.appendSlice(gpa, "\n  nearest:") catch oom();
    for (cands.items[0..@min(5, cands.items.len)], 0..) |c, k| o.print(gpa, "{s} {s}", .{ if (k == 0) "" else ",", c.s }) catch oom();
}

/// Levenshtein distance (bytes; long strings are cut at 64).
pub fn editDistance(a_in: []const u8, b_in: []const u8) usize {
    const a = a_in[0..@min(a_in.len, 64)];
    const b = b_in[0..@min(b_in.len, 64)];
    var prev: [65]usize = undefined;
    var cur: [65]usize = undefined;
    for (0..b.len + 1) |j| prev[j] = j;
    for (a, 1..) |ca, i| {
        cur[0] = i;
        for (b, 1..) |cb, j| {
            const sub = prev[j - 1] + @intFromBool(ca != cb);
            cur[j] = @min(sub, @min(prev[j] + 1, cur[j - 1] + 1));
        }
        @memcpy(prev[0 .. b.len + 1], cur[0 .. b.len + 1]);
    }
    return prev[b.len];
}

/// `expect model|requests|counters ...` (the words after `expect`): null when `w` is
/// none of them, else whether it holds; a failure message goes to `msg`.
pub fn expect(w: []const []const u8, msg: *std.ArrayList(u8)) ?bool {
    const eq = std.mem.eql;
    if (w.len == 0) return null;
    const what = w[0];
    if (eq(u8, what, "model")) {
        if (!(w.len == 2 or (w.len == 3 and eq(u8, w[1], "=")))) {
            msg.appendSlice(gpa, "usage: expect model \"substring\" | expect model = \"exact\"") catch oom();
            return false;
        }
        // The model as `Str.inspect` shows it (`roc_inspect`, the platform's provides).
        const s = roc.abi.roc_inspect(E.modelRef());
        defer s.decref(&roc.host);
        const got = s.asSlice();
        const want = w[w.len - 1];
        if (w.len == 3) {
            if (eq(u8, got, want)) return true;
            msg.print(gpa, "model: expected\n    {s}\n  got\n    {s}", .{ want, got }) catch oom();
            return false;
        }
        if (std.mem.indexOf(u8, got, want) != null) return true;
        msg.print(gpa, "model does not contain \"{s}\":\n    {s}", .{ want, got }) catch oom();
        return false;
    }
    if (eq(u8, what, "requests")) {
        const got = tasks.requests();
        var same = got.len == w.len - 1;
        if (same) for (got, w[1..]) |a, b| {
            same = same and eq(u8, a, b);
        };
        if (same) return true;
        msg.print(gpa, "requests: expected {d}, got {d}:", .{ w.len - 1, got.len }) catch oom();
        for (got) |a| msg.print(gpa, " \"{s}\"", .{a}) catch oom();
        return false;
    }
    if (eq(u8, what, "counters")) {
        if (w.len < 2) {
            msg.appendSlice(gpa, "usage: expect counters NAME=N ...") catch oom();
            return false;
        }
        const c = tasks.counters();
        var bad = false;
        for (w[1..]) |kv| {
            const at = std.mem.indexOfScalar(u8, kv, '=') orelse {
                msg.print(gpa, "not NAME=N: {s}", .{kv}) catch oom();
                return false;
            };
            const name = kv[0..at];
            const val = kv[at + 1 ..];
            var found = false;
            inline for (@typeInfo(tasks.Counters).@"struct".field_names) |fname| if (eq(u8, fname, name)) {
                found = true;
                const have: u64 = @intCast(@field(c, fname));
                if (!eq(u8, val, "_")) {
                    const want = std.fmt.parseInt(u64, val, 10) catch {
                        msg.print(gpa, "not a number: {s}", .{kv}) catch oom();
                        return false;
                    };
                    if (want != have) {
                        if (!bad) msg.appendSlice(gpa, "counters:") catch oom();
                        bad = true;
                        msg.print(gpa, " {s}={d} (expected {d})", .{ name, have, want }) catch oom();
                    }
                }
            };
            if (!found) {
                msg.print(gpa, "unknown counter {s} (started canceled ended writes dropped defers requests applied stale abandoned running)", .{name}) catch oom();
                return false;
            }
        }
        return !bad;
    }
    return null;
}
