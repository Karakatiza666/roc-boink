//! The Linux test host of the macOS platform (decision O1, step M0): a real `.boink` macOS
//! app (`examples/macos/*_tpl`, built with `--target=x64glibc`) on the engine adapter of
//! `root.zig`, with a recording sink in place of the Swift host. Test-only: the Swift
//! library (`zig build macos-engine`) does not compile this file, so it costs it 0 B.
//!
//!     <app> STEPS     run the step list in file STEPS; the transcript goes to stdout
//!
//! The host uses the C ABI of `boink_engine.h` only, as Swift does, plus one test entry
//! (`boink_engine_test_calls`, the engine's hole calls of the last mount or refresh) that
//! `root.zig` exports only when the root module declares `boink_test_entries`.
//!
//! The sink applies every record of a batch to a node tree, as the Swift applier will
//! (TEMPLATE with its PROTO, ATTRDEF, HANDLER and SLOT records, CLONE, TEXT, ATTR, PROP,
//! BOOL, STYLE, SUB, UNSUB, MOVE, REMOVE, TIMER, TIMER_CANCEL, and the animation records
//! INTRO, LEAVE, REVIVE, FLIP), and counts them. A LEAVE keeps the block's nodes in the tree
//! until the step `left` (the host's end of the outro: `boink_engine_left`); a REVIVE takes
//! the block off the list of leaving blocks. Events go
//! the way Swift sends them (C5): a node, an event name, the HANDLER record of the node's
//! proto in its template, the block handle of the node's CLONE.
//!
//! Step list: one step per line; `#` starts a comment line. A locator is `TAG`, `TAG "TEXT"`
//! or either with `@N` (zero-based) after it. TEXT is the element's text: the text nodes
//! under it (whitespace collapsed), else its `title` attribute, else its `placeholder`.
//! Without `@N` a locator must match one element.
//!
//!     start ["FLAGS"]            boink_engine_start with the flags and the convention check
//!     click LOC                  the `click` event
//!     fill LOC "TEXT"            `input` with TEXT (a text field)
//!     toggle LOC                 `change` with "true" or "false", the opposite of `checked`
//!                                (a set boolean, or the value "true")
//!     choose LOC "TITLE"         `change` with TITLE (segmented, dropdown)
//!     submit LOC                 `submit` (a form)
//!     send EVENT LOC "DATA"      any event
//!     advance MS                 the fake clock moves MS; due timers fire in time order
//!     left                       the outro of every leaving block ended (LEAVE order):
//!                                `boink_engine_left` for each, which must remove its nodes
//!     left late                  the same for the blocks that revived since: each call must
//!                                be a no-op (it returns 0 and makes no record)
//!     dump                       the tree, structure only (no sizes; decision O5)
//!     render                     the static render (`View.render`) of the model
//!
//! After each step the transcript has the step, then one `=` line: the records of the
//! step by kind, `views` (elements made in the step that are still there at its end, so
//! the views an applier makes at the batch end, C1; a `list-gap` makes none), `calls` (hole
//! calls) and `blocks` (mounted blocks), then `leaving` (blocks waiting for `left`) when
//! there are any, and `tasks N` (live tasks, M9) when there are any. Then the task trace of
//! the step (`  @MS tN start`, `sleep`, `write (calls N)`, `cancel (why)`, `end`; MS since
//! the start on the fake clock). The scheduler's wake is a TIMER record with the id
//! `BOINK_TASK_TIMER`, so `advance` runs the tasks too. Log lines, convention reports and a
//! fatal error go to the transcript too.
//!
//! Limits: at most 1,000 steps, 10,000 timer fires per `advance`. Exit status: 0 when every
//! step ran, 1 when a step failed (a locator, a dropped event), 2 on a bad step list, 3 on
//! a fatal engine error.
const std = @import("std");
const engine = @import("root.zig");
const ops = @import("ops.zig");

/// `root.zig` exports the test entries.
pub const boink_test_entries = true;
/// Zig panics go to `boink_host_fatal`, as in the Swift library.
pub const panic = engine.panic;

comptime {
    _ = engine;
}

const gpa = std.heap.c_allocator;
const NONE: u32 = 0xFFFF_FFFF;
const TIMER: u32 = 32;
const TIMER_CANCEL: u32 = 33;

const MAX_STEPS = 1_000;
const MAX_FIRES = 10_000;

// ---------------------------------------------------------------------------
// The C ABI (boink_engine.h)
// ---------------------------------------------------------------------------

extern fn boink_engine_start(flags: ?[*]const u8, len: usize, start_flags: u32) void;
extern fn boink_engine_dispatch(block: u32, handler: u32, data: ?[*]const u8, len: usize) u32;
extern fn boink_engine_timer(id: u32, now_ms: i64) u32;
extern fn boink_engine_left(block: u32) u32;
extern fn boink_engine_live_blocks() u32;
extern fn boink_engine_ops(len: *usize) [*]const ops.Op;
extern fn boink_engine_arena(len: *usize) [*]const u8;
extern fn boink_engine_ops_clear() void;
extern fn boink_engine_render(len: *usize) [*]const u8;
extern fn boink_engine_check_report(len: *usize) [*]const u8;
extern fn boink_engine_deinit() void;
extern fn boink_engine_test_calls() u32;
extern fn boink_engine_test_trace(len: *usize) [*]const u8;
extern fn boink_engine_test_tasks() u32;

/// The fake clock of the running step list (`Sink.now`), for `boink_host_now`.
var NOW: ?*const i64 = null;

export fn boink_host_now() i64 {
    return if (NOW) |n| n.* else 1_700_000_000_000;
}

// ---------------------------------------------------------------------------
// Output
// ---------------------------------------------------------------------------

var OUT: std.ArrayList(u8) = .empty;

fn oom() noreturn {
    flushOut();
    std.process.exit(3);
}

fn print(comptime f: []const u8, args: anytype) void {
    OUT.print(gpa, f, args) catch oom();
}

fn put(s: []const u8) void {
    OUT.appendSlice(gpa, s) catch oom();
}

fn flushOut() void {
    var rest = OUT.items;
    while (rest.len > 0) {
        const n = std.c.write(1, rest.ptr, rest.len);
        if (n <= 0) break;
        rest = rest[@intCast(n)..];
    }
    OUT.clearRetainingCapacity();
}

/// A quoted string: `"`, `\` and control characters escaped.
fn quoted(s: []const u8) void {
    put("\"");
    for (s) |c| switch (c) {
        '"' => put("\\\""),
        '\\' => put("\\\\"),
        '\n' => put("\\n"),
        '\t' => put("\\t"),
        else => if (c < 0x20) print("\\x{x:0>2}", .{c}) else put(&.{c}),
    };
    put("\"");
}

export fn boink_host_fatal(ptr: [*]const u8, len: usize) noreturn {
    put("fatal: ");
    put(ptr[0..len]);
    put("\n");
    flushOut();
    std.process.exit(3);
}

export fn boink_host_log(level: u32, ptr: [*]const u8, len: usize) void {
    const what = switch (level) {
        0 => "log",
        1 => "dbg",
        else => "expect failed",
    };
    print("{s}: {s}\n", .{ what, ptr[0..len] });
}

// ---------------------------------------------------------------------------
// The recording sink: the node tree of the records, and their counts
// ---------------------------------------------------------------------------

const PAttr = struct { code: u32, name: []const u8, value: []const u8 };
const Proto = struct { kind: u32, parent: u32, name: []const u8, attrs: []PAttr };
const Handler = struct { proto: u32, index: u32, event: []const u8 };
const Tmpl = struct { protos: []Proto, handlers: []Handler };

const Node = struct {
    kind: u32,
    /// The tag (element), the text (text node) or the kind (subscription).
    name: []const u8,
    attrs: []PAttr,
    set: []bool,
    kids: std.ArrayList(u32) = .empty,
    parent: u32,
    /// The CLONE that made it: template, base, block handle.
    tmpl: u32,
    base: u32,
    block: u32,
    /// Bumped each time the handle is used again.
    gen: u32,
};

const Timer = struct { id: u32, due: i64 };

/// A block of a LEAVE record: its handle and its first and last node.
const Leaving = struct { block: u32, first: u32, last: u32 };

const Sink = struct {
    tmpls: std.ArrayList(?Tmpl) = .empty,
    nodes: std.ArrayList(?Node) = .empty,
    gens: std.ArrayList(u32) = .empty,
    timers: std.ArrayList(Timer) = .empty,
    /// The blocks that wait for `left` (LEAVE, in order), and the handles of those that
    /// revived (REVIVE) since the last `left late`.
    leaving: std.ArrayList(Leaving) = .empty,
    revived: std.ArrayList(u32) = .empty,
    subs: u32 = 0,
    /// The fake clock (ms since the Unix epoch).
    now: i64 = 1_700_000_000_000,
    /// Per step: records by code, elements made (handle, gen), hole calls.
    counts: [TIMER_CANCEL + 1]u32 = @splat(0),
    made: std.ArrayList([2]u32) = .empty,
    calls: u32 = 0,

    fn init() Sink {
        var s = Sink{};
        s.place(0, .{ .kind = ops.PROTO_ELEMENT, .name = "window", .attrs = &.{}, .set = &.{}, .parent = NONE, .tmpl = NONE, .base = 0, .block = NONE, .gen = 0 });
        return s;
    }

    fn node(s: *Sink, h: u32) *Node {
        if (h >= s.nodes.items.len or s.nodes.items[h] == null) std.debug.panic("sink: no node {d}", .{h});
        return &s.nodes.items[h].?;
    }

    fn place(s: *Sink, h: u32, n: Node) void {
        while (s.nodes.items.len <= h) {
            s.nodes.append(gpa, null) catch oom();
            s.gens.append(gpa, 0) catch oom();
        }
        if (s.nodes.items[h] != null) std.debug.panic("sink: node {d} is in use", .{h});
        s.gens.items[h] += 1;
        var x = n;
        x.gen = s.gens.items[h];
        s.nodes.items[h] = x;
    }

    fn indexIn(s: *Sink, p: u32, h: u32) usize {
        for (s.node(p).kids.items, 0..) |k, i| if (k == h) return i;
        std.debug.panic("sink: node {d} is not a child of {d}", .{ h, p });
    }

    fn insertBefore(s: *Sink, h: u32, before: u32) void {
        if (before == NONE) {
            s.node(h).parent = 0;
            s.node(0).kids.append(gpa, h) catch oom();
            return;
        }
        const p = s.node(before).parent;
        const at = s.indexIn(p, before);
        s.node(h).parent = p;
        s.node(p).kids.insert(gpa, at, h) catch oom();
    }

    fn drop(s: *Sink, h: u32) void {
        const n = s.node(h);
        for (n.kids.items) |k| s.drop(k);
        n.kids.deinit(gpa);
        s.nodes.items[h] = null;
    }

    fn takeRange(s: *Sink, first: u32, last: u32) []u32 {
        const p = s.node(first).parent;
        const i = s.indexIn(p, first);
        const j = s.indexIn(p, last);
        if (j < i) std.debug.panic("sink: range {d}..{d} is not in order", .{ first, last });
        const kids = &s.node(p).kids;
        const out = gpa.dupe(u32, kids.items[i .. j + 1]) catch oom();
        kids.replaceRange(gpa, i, j + 1 - i, &.{}) catch oom();
        return out;
    }

    fn dupe(b: []const u8) []const u8 {
        return gpa.dupe(u8, b) catch oom();
    }

    /// The batch of the last entry: apply every record, then clear the buffer.
    fn sync(s: *Sink) void {
        var n: usize = 0;
        var an: usize = 0;
        const o = boink_engine_ops(&n)[0..n];
        const arena = boink_engine_arena(&an)[0..an];
        var k: usize = 0;
        while (k < o.len) k = s.apply(arena, o, k);
        boink_engine_ops_clear();
        var rn: usize = 0;
        const r = boink_engine_check_report(&rn)[0..rn];
        if (r.len > 0) {
            put("check: ");
            put(r);
            if (r[r.len - 1] != '\n') put("\n");
        }
    }

    fn count(s: *Sink, code: u32) void {
        if (code >= s.counts.len or (code > ops.LAST and code < TIMER)) std.debug.panic("sink: unknown record code {d}", .{code});
        s.counts[code] += 1;
    }

    /// Apply the record at `k`; returns the index of the next one.
    fn apply(s: *Sink, arena: []const u8, o: []const ops.Op, k0: usize) usize {
        const S = struct {
            fn s1(a: []const u8, op: ops.Op) []const u8 {
                return dupe(a[op.s1_off..][0..op.s1_len]);
            }
            fn s2(a: []const u8, op: ops.Op) []const u8 {
                return dupe(a[op.s2_off..][0..op.s2_len]);
            }
            fn next(oo: []const ops.Op, k: *usize, code: u32) ops.Op {
                if (k.* >= oo.len or oo[k.*].code != code) std.debug.panic("sink: record {d} expected at {d}", .{ code, k.* });
                k.* += 1;
                return oo[k.* - 1];
            }
        };
        var k = k0;
        const op = o[k];
        s.count(op.code);
        k += 1;
        switch (op.code) {
            ops.TEMPLATE => {
                const protos = gpa.alloc(Proto, op.b) catch oom();
                for (protos) |*p| {
                    const po = S.next(o, &k, ops.PROTO);
                    s.count(po.code);
                    const attrs = gpa.alloc(PAttr, po.c) catch oom();
                    for (attrs, 0..) |*a, ai| {
                        const ao = S.next(o, &k, ops.ATTRDEF);
                        s.count(ao.code);
                        if (ao.b != ai) std.debug.panic("sink: ATTRDEF {d} out of order", .{ao.b});
                        a.* = .{ .code = ao.a, .name = S.s1(arena, ao), .value = S.s2(arena, ao) };
                    }
                    p.* = .{ .kind = po.a, .parent = po.b, .name = S.s1(arena, po), .attrs = attrs };
                }
                const handlers = gpa.alloc(Handler, op.c) catch oom();
                for (handlers) |*h| {
                    const ho = S.next(o, &k, ops.HANDLER);
                    s.count(ho.code);
                    h.* = .{ .proto = ho.a, .index = ho.b, .event = S.s1(arena, ho) };
                }
                for (0..op.d) |_| s.count(S.next(o, &k, ops.SLOT).code);
                while (s.tmpls.items.len <= op.a) s.tmpls.append(gpa, null) catch oom();
                s.tmpls.items[op.a] = .{ .protos = protos, .handlers = handlers };
            },
            ops.CLONE => {
                if (op.a >= s.tmpls.items.len) std.debug.panic("sink: CLONE of template {d} before its TEMPLATE", .{op.a});
                const t = s.tmpls.items[op.a] orelse std.debug.panic("sink: CLONE of template {d} before its TEMPLATE", .{op.a});
                if (op.d == NONE) std.debug.panic("C5: CLONE at {d} has no block handle", .{op.b});
                for (t.protos, 0..) |p, pi| {
                    const attrs = gpa.dupe(PAttr, p.attrs) catch oom();
                    const set = gpa.alloc(bool, attrs.len) catch oom();
                    for (attrs, set) |a, *x| x.* = a.code == ops.ATTR_STATIC;
                    const h = op.b + @as(u32, @intCast(pi));
                    s.place(h, .{ .kind = p.kind, .name = p.name, .attrs = attrs, .set = set, .parent = NONE, .tmpl = op.a, .base = op.b, .block = op.d, .gen = 0 });
                    if (p.kind == ops.PROTO_ELEMENT and !std.mem.eql(u8, p.name, "list-gap"))
                        s.made.append(gpa, .{ h, s.gens.items[h] }) catch oom();
                    if (p.parent == NONE) {
                        s.insertBefore(h, op.c);
                    } else {
                        s.node(h).parent = op.b + p.parent;
                        s.node(op.b + p.parent).kids.append(gpa, h) catch oom();
                    }
                }
            },
            ops.TEXT => s.node(op.a).name = S.s2(arena, op),
            ops.ATTR, ops.PROP, ops.STYLE => {
                const n = s.node(op.a);
                if (op.b >= n.attrs.len) std.debug.panic("sink: node {d} has no attribute {d}", .{ op.a, op.b });
                n.attrs[op.b].value = S.s2(arena, op);
                n.set[op.b] = true;
            },
            ops.BOOL => {
                const n = s.node(op.a);
                if (op.b >= n.attrs.len) std.debug.panic("sink: node {d} has no attribute {d}", .{ op.a, op.b });
                n.set[op.b] = op.c != 0;
            },
            ops.INTRO, ops.FLIP => {},
            ops.LEAVE => {
                // The nodes stay: no REMOVE until `left`.
                _ = s.node(op.b);
                s.leaving.append(gpa, .{ .block = op.a, .first = op.b, .last = op.c }) catch oom();
            },
            ops.REVIVE => {
                var found = false;
                for (s.leaving.items, 0..) |l, i| if (l.block == op.c) {
                    _ = s.leaving.orderedRemove(i);
                    found = true;
                    break;
                };
                if (!found) std.debug.panic("sink: REVIVE of block {d}, which is not leaving", .{op.c});
                s.revived.append(gpa, op.c) catch oom();
            },
            ops.SUB => s.subs += 1,
            ops.UNSUB => s.subs -= 1,
            ops.MOVE => {
                const range = s.takeRange(op.a, op.b);
                defer gpa.free(range);
                for (range) |h| s.insertBefore(h, op.c);
            },
            ops.REMOVE => {
                const range = s.takeRange(op.a, op.b);
                defer gpa.free(range);
                for (range) |h| s.drop(h);
            },
            TIMER => s.timers.append(gpa, .{ .id = op.a, .due = s.now + @as(i64, @intCast(@as(u64, op.b) | @as(u64, op.c) << 32)) }) catch oom(),
            TIMER_CANCEL => {
                for (s.timers.items, 0..) |t, i| if (t.id == op.a) {
                    _ = s.timers.orderedRemove(i);
                    break;
                };
            },
            ops.PROTO, ops.ATTRDEF, ops.HANDLER, ops.SLOT => std.debug.panic("sink: record {d} outside a TEMPLATE", .{op.code}),
            else => unreachable,
        }
        return k;
    }

    /// The views of the step: elements it made that are still there.
    fn views(s: *Sink) u32 {
        var v: u32 = 0;
        for (s.made.items) |m| {
            if (m[0] < s.nodes.items.len and s.nodes.items[m[0]] != null and s.nodes.items[m[0]].?.gen == m[1]) v += 1;
        }
        return v;
    }

    fn resetCounts(s: *Sink) void {
        s.counts = @splat(0);
        s.made.clearRetainingCapacity();
        s.calls = 0;
    }

    /// The `=` line of a step.
    fn summary(s: *Sink) void {
        const names = [_]struct { u32, []const u8 }{
            .{ ops.TEMPLATE, "TEMPLATE" },   .{ ops.PROTO, "PROTO" },   .{ ops.ATTRDEF, "ATTRDEF" }, .{ ops.HANDLER, "HANDLER" },
            .{ ops.SLOT, "SLOT" },           .{ ops.CLONE, "CLONE" },   .{ ops.TEXT, "TEXT" },       .{ ops.ATTR, "ATTR" },
            .{ ops.PROP, "PROP" },           .{ ops.BOOL, "BOOL" },     .{ ops.STYLE, "STYLE" },     .{ ops.SUB, "SUB" },
            .{ ops.UNSUB, "UNSUB" },         .{ ops.MOVE, "MOVE" },     .{ ops.REMOVE, "REMOVE" },   .{ ops.INTRO, "INTRO" },
            .{ ops.LEAVE, "LEAVE" },         .{ ops.REVIVE, "REVIVE" }, .{ ops.FLIP, "FLIP" },       .{ TIMER, "TIMER" },
            .{ TIMER_CANCEL, "TIMER_CANCEL" },
        };
        put("=");
        for (names) |nm| if (s.counts[nm[0]] > 0) print(" {s} {d}", .{ nm[1], s.counts[nm[0]] });
        print(" | views {d} calls {d} blocks {d}", .{ s.views(), s.calls, boink_engine_live_blocks() });
        if (s.leaving.items.len > 0) print(" leaving {d}", .{s.leaving.items.len});
        if (STARTED) {
            const t = boink_engine_test_tasks();
            if (t > 0) print(" tasks {d}", .{t});
        }
        put("\n");
        if (STARTED) {
            var n: usize = 0;
            const tr = boink_engine_test_trace(&n);
            if (n > 0) put(tr[0..n]);
        }
    }

    // -------------------------------------------------------------------
    // The dump: one S-expression per node, structure only
    // -------------------------------------------------------------------

    fn shows(n: *const Node) bool {
        return n.kind == ops.PROTO_ELEMENT or n.kind == ops.PROTO_TEXT or n.kind == ops.PROTO_HOLE_TEXT;
    }

    fn dumpNode(s: *Sink, h: u32, depth: usize) void {
        const n = s.node(h);
        if (n.kind != ops.PROTO_ELEMENT) {
            quoted(n.name);
            return;
        }
        put("(");
        put(n.name);
        for (n.attrs, n.set) |a, set| {
            if (!set) continue;
            put(" :");
            put(a.name);
            if (a.code == ops.ATTR_BOOL) continue;
            put(" ");
            quoted(a.value);
        }
        var inline_only = true;
        for (n.kids.items) |kd| if (s.node(kd).kind == ops.PROTO_ELEMENT) {
            inline_only = false;
        };
        for (n.kids.items) |kd| {
            if (!shows(s.node(kd))) continue;
            if (inline_only) {
                put(" ");
            } else {
                put("\n");
                for (0..depth + 1) |_| put("  ");
            }
            s.dumpNode(kd, depth + 1);
        }
        put(")");
    }

    fn dump(s: *Sink) void {
        s.dumpNode(0, 0);
        put("\n");
    }

    // -------------------------------------------------------------------
    // Locators and routing
    // -------------------------------------------------------------------

    fn attrOf(n: *const Node, name: []const u8) ?[]const u8 {
        for (n.attrs, n.set) |a, set| if (set and std.mem.eql(u8, a.name, name)) return a.value;
        return null;
    }

    /// The text nodes under `h`, whitespace collapsed.
    fn textInto(s: *Sink, h: u32, out: *std.ArrayList(u8)) void {
        const n = s.node(h);
        if (n.kind == ops.PROTO_TEXT or n.kind == ops.PROTO_HOLE_TEXT) {
            var it = std.mem.tokenizeAny(u8, n.name, " \t\n");
            while (it.next()) |w| {
                if (out.items.len > 0) out.append(gpa, ' ') catch oom();
                out.appendSlice(gpa, w) catch oom();
            }
            return;
        }
        for (n.kids.items) |k| s.textInto(k, out);
    }

    fn textOf(s: *Sink, h: u32) []const u8 {
        var out: std.ArrayList(u8) = .empty;
        s.textInto(h, &out);
        if (out.items.len > 0) return out.items;
        const n = s.node(h);
        return attrOf(n, "title") orelse attrOf(n, "placeholder") orelse "";
    }

    fn findAll(s: *Sink, h: u32, tag: []const u8, text: ?[]const u8, out: *std.ArrayList(u32)) void {
        const n = s.node(h);
        if (n.kind == ops.PROTO_ELEMENT and h != 0 and std.mem.eql(u8, n.name, tag) and
            (text == null or std.mem.eql(u8, s.textOf(h), text.?))) out.append(gpa, h) catch oom();
        for (n.kids.items) |k| s.findAll(k, tag, text, out);
    }

    /// C5 routing: the block handle and handler index of `event` on node `h`.
    fn route(s: *Sink, h: u32, event: []const u8) ?[2]u32 {
        const n = s.node(h);
        const t = s.tmpls.items[n.tmpl].?;
        const proto = h - n.base;
        for (t.handlers) |hd| if (hd.proto == proto and std.mem.eql(u8, hd.event, event)) return .{ n.block, hd.index };
        return null;
    }
};

// ---------------------------------------------------------------------------
// The step list
// ---------------------------------------------------------------------------

const Bad = error{ BadStep, Failed };

/// The words of a line: bare words and quoted strings (with `\"`, `\\`, `\n`).
fn words(line: []const u8) Bad![][]const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < line.len) {
        if (line[i] == ' ' or line[i] == '\t') {
            i += 1;
            continue;
        }
        if (line[i] == '"') {
            var w: std.ArrayList(u8) = .empty;
            w.append(gpa, '"') catch oom();
            i += 1;
            while (i < line.len and line[i] != '"') : (i += 1) {
                if (line[i] == '\\' and i + 1 < line.len) {
                    i += 1;
                    w.append(gpa, switch (line[i]) {
                        'n' => '\n',
                        't' => '\t',
                        else => line[i],
                    }) catch oom();
                } else w.append(gpa, line[i]) catch oom();
            }
            if (i >= line.len) return error.BadStep;
            i += 1;
            out.append(gpa, w.items) catch oom();
        } else {
            const j = std.mem.indexOfAnyPos(u8, line, i, " \t") orelse line.len;
            out.append(gpa, line[i..j]) catch oom();
            i = j;
        }
    }
    return out.items;
}

fn isQuoted(w: []const u8) bool {
    return w.len > 0 and w[0] == '"';
}

/// The locator at `w[0..]`: TAG ["TEXT"] [@N]. Returns the node and the words it used.
fn locate(s: *Sink, w: []const []const u8) Bad!struct { h: u32, used: usize } {
    if (w.len == 0 or isQuoted(w[0])) return error.BadStep;
    var used: usize = 1;
    var tag = w[0];
    var nth: ?usize = null;
    var text: ?[]const u8 = null;
    if (std.mem.indexOfScalar(u8, tag, '@')) |at| {
        nth = std.fmt.parseInt(usize, tag[at + 1 ..], 10) catch return error.BadStep;
        tag = tag[0..at];
    } else if (w.len > 1 and isQuoted(w[1])) {
        text = w[1][1..];
        used = 2;
        if (w.len > 2 and w[2].len > 1 and w[2][0] == '@') {
            nth = std.fmt.parseInt(usize, w[2][1..], 10) catch return error.BadStep;
            used = 3;
        }
    }
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, tag, text, &found);
    if (nth) |k| {
        if (k >= found.items.len) {
            print("FAIL: {s} @{d}: {d} found\n", .{ tag, k, found.items.len });
            return error.Failed;
        }
        return .{ .h = found.items[k], .used = used };
    }
    if (found.items.len != 1) {
        print("FAIL: {s}", .{tag});
        if (text) |t| {
            put(" ");
            quoted(t);
        }
        print(": {d} found, 1 expected\n", .{found.items.len});
        return error.Failed;
    }
    return .{ .h = found.items[0], .used = used };
}

var STARTED = false;

/// `checked` is on: a set boolean, or the attribute value "true" (the checkbox's bind).
fn checked(n: *const Node) bool {
    for (n.attrs, n.set) |a, set| {
        if (!set or !std.mem.eql(u8, a.name, "checked")) continue;
        return a.code == ops.ATTR_BOOL or std.mem.eql(u8, a.value, "true");
    }
    return false;
}

fn send(s: *Sink, h: u32, event: []const u8, data: []const u8) Bad!void {
    const r = s.route(h, event) orelse {
        print("FAIL: no {s} handler on {s} (node {d})\n", .{ event, s.node(h).name, h });
        return error.Failed;
    };
    if (boink_engine_dispatch(r[0], r[1], data.ptr, data.len) == 0) {
        print("FAIL: {s} dropped (block {d} is gone)\n", .{ event, r[0] });
        return error.Failed;
    }
    s.calls += boink_engine_test_calls();
    s.sync();
}

fn advance(s: *Sink, ms: i64) Bad!void {
    const end = s.now + ms;
    var fires: usize = 0;
    while (true) {
        var best: ?usize = null;
        for (s.timers.items, 0..) |t, i| {
            if (t.due > end) continue;
            if (best == null or t.due < s.timers.items[best.?].due) best = i;
        }
        const i = best orelse break;
        fires += 1;
        if (fires > MAX_FIRES) {
            print("FAIL: more than {d} timer fires in one advance\n", .{MAX_FIRES});
            return error.Failed;
        }
        const t = s.timers.orderedRemove(i);
        s.now = t.due;
        if (boink_engine_timer(t.id, s.now) != 0) s.calls += boink_engine_test_calls();
        s.sync();
    }
    s.now = end;
}

/// The host's end of the outros: `boink_engine_left` for each leaving block, or, with `late`,
/// for each block that revived since (a no-op for the engine).
fn left(s: *Sink, late: bool) Bad!void {
    if (late) {
        const hs = gpa.dupe(u32, s.revived.items) catch oom();
        defer gpa.free(hs);
        s.revived.clearRetainingCapacity();
        if (hs.len == 0) {
            put("FAIL: no revived block\n");
            return error.Failed;
        }
        for (hs) |h| {
            if (boink_engine_left(h) != 0) {
                print("FAIL: left {d}: a live block was removed\n", .{h});
                return error.Failed;
            }
            s.sync();
        }
        return;
    }
    const ls = gpa.dupe(Leaving, s.leaving.items) catch oom();
    defer gpa.free(ls);
    if (ls.len == 0) {
        put("FAIL: no leaving block\n");
        return error.Failed;
    }
    for (ls) |l| {
        if (boink_engine_left(l.block) == 0) {
            print("FAIL: left {d}: not a leaving block\n", .{l.block});
            return error.Failed;
        }
        for (s.leaving.items, 0..) |x, i| if (x.block == l.block) {
            _ = s.leaving.orderedRemove(i);
            break;
        };
        s.sync();
    }
}

fn step(s: *Sink, w: []const []const u8) Bad!void {
    const verb = w[0];
    const eq = std.mem.eql;
    if (eq(u8, verb, "start")) {
        if (STARTED or w.len > 2 or (w.len == 2 and !isQuoted(w[1]))) return error.BadStep;
        const flags = if (w.len == 2) w[1][1..] else "";
        STARTED = true;
        boink_engine_start(flags.ptr, flags.len, 1);
        s.calls += boink_engine_test_calls();
        s.sync();
        return;
    }
    if (!STARTED) return error.BadStep;
    if (eq(u8, verb, "dump")) {
        if (w.len != 1) return error.BadStep;
        s.dump();
    } else if (eq(u8, verb, "render")) {
        if (w.len != 1) return error.BadStep;
        var n: usize = 0;
        const r = boink_engine_render(&n)[0..n];
        put(r);
        put("\n");
    } else if (eq(u8, verb, "advance")) {
        if (w.len != 2) return error.BadStep;
        const ms = std.fmt.parseInt(i64, w[1], 10) catch return error.BadStep;
        if (ms < 0) return error.BadStep;
        try advance(s, ms);
    } else if (eq(u8, verb, "left")) {
        if (w.len > 2 or (w.len == 2 and !eq(u8, w[1], "late"))) return error.BadStep;
        try left(s, w.len == 2);
    } else if (eq(u8, verb, "send")) {
        if (w.len < 3 or isQuoted(w[1])) return error.BadStep;
        if (w.len < 4 or !isQuoted(w[w.len - 1])) return error.BadStep;
        const l = try locate(s, w[2 .. w.len - 1]);
        if (2 + l.used + 1 != w.len) return error.BadStep;
        try send(s, l.h, w[1], w[w.len - 1][1..]);
    } else {
        // click, submit, toggle: LOC; fill, choose: LOC "TEXT".
        const Verb = struct { name: []const u8, event: []const u8, data: bool };
        const verbs = [_]Verb{
            .{ .name = "click", .event = "click", .data = false },
            .{ .name = "submit", .event = "submit", .data = false },
            .{ .name = "toggle", .event = "change", .data = false },
            .{ .name = "fill", .event = "input", .data = true },
            .{ .name = "choose", .event = "change", .data = true },
        };
        const v = for (verbs) |v| {
            if (eq(u8, v.name, verb)) break v;
        } else return error.BadStep;
        // The data is the last word, so the locator is the words before it.
        const nd: usize = @intFromBool(v.data);
        if (w.len < 2 + nd) return error.BadStep;
        const l = try locate(s, w[1 .. w.len - nd]);
        if (1 + l.used + nd != w.len) return error.BadStep;
        var data: []const u8 = "";
        if (v.data) {
            if (!isQuoted(w[w.len - 1])) return error.BadStep;
            data = w[w.len - 1][1..];
        } else if (eq(u8, verb, "toggle")) {
            data = if (checked(s.node(l.h))) "false" else "true";
        }
        try send(s, l.h, v.event, data);
    }
}

fn readFile(path: [*:0]const u8) ?[]u8 {
    const f = std.c.fopen(path, "rb") orelse return null;
    defer _ = std.c.fclose(f);
    var out: std.ArrayList(u8) = .empty;
    var buf: [4096]u8 = undefined;
    while (true) {
        const n = std.c.fread(&buf, 1, buf.len, f);
        if (n == 0) break;
        out.appendSlice(gpa, buf[0..n]) catch oom();
    }
    return out.items;
}

fn run(path: [*:0]const u8) u8 {
    const text = readFile(path) orelse {
        print("cannot read {s}\n", .{path});
        return 2;
    };
    var s = Sink.init();
    NOW = &s.now;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var n: usize = 0;
    var line_no: usize = 0;
    while (lines.next()) |raw| {
        line_no += 1;
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        n += 1;
        if (n > MAX_STEPS) {
            print("FAIL: more than {d} steps\n", .{MAX_STEPS});
            return 2;
        }
        print("> {s}\n", .{line});
        s.resetCounts();
        const w = words(line) catch {
            print("bad step at line {d}\n", .{line_no});
            return 2;
        };
        step(&s, w) catch |e| switch (e) {
            error.BadStep => {
                print("bad step at line {d}\n", .{line_no});
                return 2;
            },
            error.Failed => return 1,
        };
        const verb = w[0];
        if (!std.mem.eql(u8, verb, "dump") and !std.mem.eql(u8, verb, "render")) s.summary();
    }
    if (STARTED) {
        boink_engine_ops_clear();
        boink_engine_deinit();
    }
    return 0;
}

pub export fn main(argc: c_int, argv: [*]const [*:0]const u8) c_int {
    if (argc != 2) {
        put("usage: <app> STEPS\n");
        flushOut();
        return 2;
    }
    const code = run(argv[1]);
    flushOut();
    return code;
}
