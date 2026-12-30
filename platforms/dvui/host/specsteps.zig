//! The spec driver of the DVUI host (docs/BOINK_SPECS.md 6.2, step SP3): `<app> --boink-spec
//! FILE`, where FILE holds the canonical step lines of one `.scm` spec for the dvui runner
//! (`tests/spec/emit.roc --host dvui --driver`, `Emit.driver`). It prints the spec's verdict
//! lines (BOINK_SPECS 3.4), the lines every runner prints.
//!
//! Test-only: only the spec hosts have it (the roots `main_spec.zig` and `main_walk_spec.zig`
//! declare `spec_steps`; `zig build spec-dvui`, `zig build spec-dvui-walk -Ddvui`). The release
//! hosts (`main.zig`, `main_dvui.zig`) do not compile this file, so it costs them 0 B.
//!
//! Two runners, one driver. On the engine spec host (runner `dvui`) the app runs on the
//! engine and the retained tree with no DVUI, as `--script` (`script.zig`, whose `Run` this
//! driver uses: the render law, the engine and tree checks and the inline expects after the
//! mount and after every event); actions fire the events at the element. On the walk spec
//! host (runner `dvui-walk`, `main_walk_spec.zig`: DVUI's testing backend, as
//! `dvui-test-walk`) every action goes through DVUI's widgets (`script.Dv.spec`: a click at
//! the widget's center, keys and text to the focused widget, frames until DVUI settles), host
//! lines run the walk's verbs (`slide`, `pick`, `expect rects`, `resize`, ...), and the walk
//! adds pointer-move, expect-visible, every key of `press`, scheme (docs/BOINK_SPECS.md
//! 6.4). focus, blur and expect-focused run on both (FS1): DVUI's focus on the walk, the
//! engine's own `Run.focus` with `on_focus` events on the engine. One verb per
//! step: each line is a canonical step (`Emit.step`), read positionally with the script
//! tokenizer, then ` # L:C`, its place in the `.scm`. The steps it reads are
//! `Step.dvui_runs`; `Step.refusal` refuses the others before a run. A `(host ...)` line
//! (BOINK_SPECS 6.3) is a line of the script driver's own vocabulary (`script.Run.step`:
//! the task layer's `route`, `ws`, `real`, `expect running`, ...); `advance`, `wait`,
//! `expect-tasks` and `press` (Enter) are its verbs too, and `until` repeats any spec check.
//! `dispatch` (SP4e) runs the element's own handler for an event with the step's data, no
//! input simulated (the task scripts' `fire` and `type`; on both drivers). The task
//! layer's trace (`  @T ...` lines in the simulation) goes to standard error with the
//! script driver's other reports; the gate compares it with the spec's `NAME.trace`.
//! The setup: `args`, `seed N` (the simulation, the old `sim N`), `file NAME TYPE TEXT`,
//! `local-storage KEY VALUE` and `session-storage KEY VALUE` (the store before the start).
//!
//! The router (DV3, `nav.zig`): `initial-location URL` in the setup (the flags become
//! `URL\n0\nARGS`), `navigate` (a push of the host's own), `back` and `forward` (the window's
//! gestures: the walk presses Alt+Left and Alt+Right, the engine runs their move) and
//! `expect-current-location`.
//!
//! The store and picked files (ST1b, docs/BOINK_SPECS.md 6.13): `files LOC NAME...` and
//! `drop LOC NAME...` give the setup's files handles (`tasks.spec_run.addFile`, their
//! bytes) and fire the node's `picked` handler (`Dvui.on_picked`; a file button's or a
//! drop's) with the refused count and a line `ID\tSIZE\tMIME\tNAME` per file; `expect-storage`,
//! `expect-no-storage` (the local area), `expect-saved` (the last save to a name: a spec
//! records its saves) and `reload`: the tasks canceled and run to their end, the engine torn
//! down and started again (the store, the task mode and the clock stay; the picked files go,
//! their ids go on), the walk's DVUI window again.
//!
//! Locators, from the root:
//!
//!     role R "N"    the role DVUI gives AccessKit for the node's kind (`roleOf`) and the
//!                   accessible name: `Dvui.a11y` or a `field`'s caption, else the text
//!                   for the roles named by their content (button, checkbox, tab, ...)
//!     label "T"     the accessible name (`Dvui.a11y`, a `field`'s caption)
//!     text "T"      the deepest elements whose whole text is T (whitespace collapsed)
//!     test-id "T"   the `data-testid` attribute
//!     css "SEL"     the DVUI CSS selector engine (`css/selector.zig`), with the HTML type
//!                   aliases of `style.zig` (`div` matches a `row`): the DVUI vocabulary
//!
//! Without `@n` a locator must match one element; `@n` (zero-based) picks one.
//!
//! Exit status: 0 when every step passed, 1 when one failed, 2 on a bad file, 3 when the
//! run passed or failed but the end was not clean (live Roc allocations, tree nodes, tasks
//! left; on stderr).
const std = @import("std");
const roc = @import("roc.zig");
const script = @import("script.zig");
const hosted = @import("hosted.zig");
const tasks = @import("tasks.zig");
const tree_mod = @import("tree.zig");
const style = @import("style.zig");
const css = @import("css/root.zig");
const engine_mod = @import("engine/engine.zig");
const navhost = @import("nav.zig");

const Tree = tree_mod.Tree;
const Kind = tree_mod.Kind;
const E = engine_mod.Engine(Tree);
const gpa = std.heap.c_allocator;
const NONE = tree_mod.NONE;
const print = script.print;
const eq = std.mem.eql;
/// The walk spec host (`main_walk_spec.zig`): actions through DVUI's widgets.
const walking = script.use_dvui;
const W = if (walking) script.Dv.spec else struct {};

/// At most this many lines (a bound on the run).
const MAX_LINES = 10_000;

fn oom() noreturn {
    roc.guard.fatal("out of memory");
}

/// One step line: its text (the canonical step, without its place), its place and tokens.
const Line = struct { step: []const u8, place: []const u8, toks: script.Tokens };

const By = union(enum) { role: [2][]const u8, label: []const u8, text: []const u8, test_id: []const u8, css: []const u8 };
const Loc = struct { by: By, nth: ?usize };

/// The task layer's trace lines since the last call (the simulation's `  @T ...`, the old
/// `--script` output's), to standard error: the gate compares them with `NAME.trace` (SP4e).
fn traceOut() void {
    var tr: std.ArrayList(u8) = .empty;
    defer tr.deinit(gpa);
    tasks.takeTrace(&tr);
    if (tr.items.len > 0) std.debug.print("{s}", .{tr.items});
}

// ---------------------------------------------------------------- expect-react (RT1b)

/// The kinds of an `expect-react` checkpoint in the order of its `react` lines, but `holes`
/// (`Step.react_kinds`, docs/BOINK_SPECS.md 17.2); `running` and `blocks` are gauges (a value
/// at the checkpoint, not a difference).
const REACT_KINDS = [_][]const u8{ "calls", "keys", "ix", "awaits", "settles", "updates", "writes", "starts", "cancels", "ends", "running", "blocks" };

fn isGauge(k: []const u8) bool {
    return eq(u8, k, "running") or eq(u8, k, "blocks");
}

/// The counters `expect-react` reads (docs/BOINK_SPECS.md 17.4), each since the start (a
/// gauge: its value now), in the order of `REACT_KINDS`: the engine's (`E.Core.counts`, RT1a),
/// the tree ops (`script.OPS_DONE` and the current event's), the task layer's; and the calls
/// of each hole bucket (`E.Core.snapshot`, owned).
const Counted = struct {
    v: [REACT_KINDS.len]u64 = @splat(0),
    snap: []u64 = &.{},

    fn read(t: *Tree) Counted {
        const c = E.Core.counts();
        const k = tasks.counters();
        return .{ .v = .{ c.calls, c.keys, c.ix, c.awaits, c.settles, c.updates, script.OPS_DONE + t.ops, k.started, k.canceled, k.ended, k.running, c.blocks }, .snap = E.Core.snapshot() };
    }

    fn deinit(c: *Counted) void {
        gpa.free(c.snap);
        c.snap = &.{};
    }
};

/// Whether a step line starts the window of the next checkpoint (`Step.is_action`): every
/// step but a check (`expect-...`, `until`, `host expect ...`), a mark (`mark-node`, `mark`,
/// `delta`), a report (`labels`, `screenshot`, `dump`) and a staged answer.
fn acts(w: []const []const u8) bool {
    if (w.len == 0) return false;
    const cmd = w[0];
    if (std.mem.startsWith(u8, cmd, "expect-") or eq(u8, cmd, "until")) return false;
    if (eq(u8, cmd, "host") and w.len > 1 and eq(u8, w[1], "expect")) return false;
    for ([_][]const u8{ "mark-node", "mark", "delta", "labels", "screenshot", "dump", "stub-http", "stub-http-reject", "answer-port" }) |p| if (eq(u8, cmd, p)) return false;
    return true;
}

/// A quoted string token (`Emit.quote`).
fn quoteInto(text: []const u8, out: *std.ArrayList(u8)) void {
    out.append(gpa, '"') catch oom();
    for (text) |ch| switch (ch) {
        '\\' => out.appendSlice(gpa, "\\\\") catch oom(),
        '"' => out.appendSlice(gpa, "\\\"") catch oom(),
        '\n' => out.appendSlice(gpa, "\\n") catch oom(),
        '\t' => out.appendSlice(gpa, "\\t") catch oom(),
        '\r' => out.appendSlice(gpa, "\\r") catch oom(),
        else => out.append(gpa, ch) catch oom(),
    };
    out.append(gpa, '"') catch oom();
}

/// The driver's state beside `script.Run`: the `mark-node` marks and the failure of a step.
const Spec = struct {
    /// The outcome of the last `close-window`, and the answer of `(host dialog ...)`.
    close_held: []const u8 = "none",
    discard: bool = false,
    r: *script.Run,
    marks: std.ArrayList(struct { name: []const u8, h: u32, gen: u32 }) = .empty,
    /// The reason of the step's failure (owned).
    why: ?[]u8 = null,
    /// The counters before the last action step (`expect-react`'s window; the start first).
    base: Counted = .{},
    /// The `react` lines of a checkpoint, printed after its verdict line.
    said: std.ArrayList(u8) = .empty,
    /// The setup's `file NAME TYPE TEXT` lines (`files`, `drop`) and `args` (`reload`).
    setup_files: []const script.Tokens = &.{},
    flags: []const u8 = "",

    /// A checkpoint (RT1b, docs/BOINK_SPECS.md 17): the render law and the engine and tree
    /// checks, whose failure fails it, and the `react` lines of the window since the last
    /// action step (`React.lines`): one per kind not skipped, `law`, `check`, the hole
    /// buckets with calls, `mode at-most KIND...` with `:at-most`.
    fn checkpoint(s: *Spec, w: []const []const u8) void {
        if (w.len < 2) return s.fail("usage: expect-react \"NAME\" [:at-most KIND...] [:skip KIND...]", .{});
        var at_most: std.ArrayList([]const u8) = .empty;
        defer at_most.deinit(gpa);
        var skip: std.ArrayList([]const u8) = .empty;
        defer skip.deinit(gpa);
        var into: ?*std.ArrayList([]const u8) = null;
        for (w[2..]) |k| {
            if (eq(u8, k, ":at-most")) {
                into = &at_most;
            } else if (eq(u8, k, ":skip")) {
                into = &skip;
            } else if (into) |list| list.append(gpa, k) catch oom() else return s.fail("expect-react: {s} before :at-most or :skip", .{k});
        }
        const skipped = struct {
            fn in(list: []const []const u8, k: []const u8) bool {
                for (list) |x| if (eq(u8, x, k)) return true;
                return false;
            }
        }.in;
        var now = Counted.read(s.r.tree);
        defer now.deinit();
        // The law, then the engine's and the tree's checks (each event's, `afterStep`, failed
        // the step already; what is left is new).
        const mark = script.out.items.len;
        s.r.law();
        const law_ok = !s.r.failed;
        var rep: std.ArrayList(u8) = .empty;
        defer rep.deinit(gpa);
        E.takeReport(&rep);
        const check_ok = rep.items.len == 0 and s.r.tree.checks.items.len == 0;

        var head: std.ArrayList(u8) = .empty;
        defer head.deinit(gpa);
        head.appendSlice(gpa, "react ") catch oom();
        quoteInto(w[1], &head);
        const out = &s.said;
        for (REACT_KINDS, 0..) |k, i| {
            if (skipped(skip.items, k)) continue;
            const n = if (isGauge(k)) now.v[i] else now.v[i] -| s.base.v[i];
            out.print(gpa, "{s} {s} {d}\n", .{ head.items, k, n }) catch oom();
        }
        out.print(gpa, "{s} law {s}\n{s} check {s}\n", .{ head.items, if (law_ok) "ok" else "broken", head.items, if (check_ok) "ok" else "broken" }) catch oom();
        if (!skipped(skip.items, "holes")) {
            var lines: std.ArrayList(u8) = .empty;
            defer lines.deinit(gpa);
            E.Core.holeCounts(s.base.snap, &lines);
            var it = std.mem.splitScalar(u8, lines.items, '\n');
            while (it.next()) |l| if (std.mem.indexOfScalar(u8, l, '\t')) |tab| {
                out.print(gpa, "{s} hole {s} {s}\n", .{ head.items, l[0..tab], l[tab + 1 ..] }) catch oom();
            };
        }
        if (at_most.items.len > 0) {
            out.print(gpa, "{s} mode at-most", .{head.items}) catch oom();
            for (at_most.items) |k| out.print(gpa, " {s}", .{k}) catch oom();
            out.append(gpa, '\n') catch oom();
        }
        if (!law_ok) return s.takeRunFailure(mark);
        if (rep.items.len > 0) return s.fail("engine check: {s}", .{rep.items});
        if (s.r.tree.checks.items.len > 0) {
            s.fail("tree check: {s}", .{s.r.tree.checks.items});
            s.r.tree.checks.clearRetainingCapacity();
        }
    }

    fn fail(s: *Spec, comptime fmt: []const u8, args: anytype) void {
        if (s.why != null) return;
        s.why = std.fmt.allocPrint(gpa, fmt, args) catch oom();
    }

    /// After a step run through `script.Run`: keep the reason of its `FAIL`, and move what
    /// the script driver printed since `mark` (a host line's report, the walk's stats) to
    /// standard error, so standard output holds the verdict lines only.
    fn takeRunFailure(s: *Spec, mark: usize) void {
        const said = script.out.items[mark..];
        const fail_at = if (s.r.failed) std.mem.indexOf(u8, said, "FAIL line ") else null;
        if (fail_at) |f| {
            // `FAIL line N: TEXT\n  MESSAGE\n`: the message, on one line.
            const failed = said[f..];
            const at = std.mem.indexOf(u8, failed, "\n  ") orelse 0;
            const msg = std.mem.trim(u8, failed[@min(at + 3, failed.len)..], " \n");
            var one: std.ArrayList(u8) = .empty;
            normalizeInto(msg, &one);
            if (s.why == null) s.why = one.toOwnedSlice(gpa) catch oom() else one.deinit(gpa);
        }
        const report = said[0 .. fail_at orelse said.len];
        if (report.len > 0) std.debug.print("{s}", .{report});
        script.out.shrinkRetainingCapacity(mark);
    }

    // ------------------------------------------------------------ locators

    fn loc(s: *Spec, w: []const []const u8, i: usize, nth: ?usize) ?struct { Loc, usize } {
        if (i + 1 >= w.len) return null;
        const k = w[i];
        if (eq(u8, k, "role")) {
            if (i + 2 >= w.len) return null;
            return .{ .{ .by = .{ .role = .{ w[i + 1], w[i + 2] } }, .nth = nth }, i + 3 };
        }
        const v = w[i + 1];
        const by: By = if (eq(u8, k, "label")) .{ .label = v } else if (eq(u8, k, "text")) .{ .text = v } else if (eq(u8, k, "test-id")) .{ .test_id = v } else if (eq(u8, k, "css")) .{ .css = v } else {
            s.fail("unknown locator kind {s}", .{k});
            return null;
        };
        return .{ .{ .by = by, .nth = nth }, i + 2 };
    }

    /// Every element the locator kind finds, in document order (`@n` not applied).
    fn find(s: *Spec, by: By, list: *std.ArrayList(u32)) bool {
        const t = s.r.tree;
        switch (by) {
            .css => |sel| {
                var arena = std.heap.ArenaAllocator.init(gpa);
                defer arena.deinit();
                const a = arena.allocator();
                var why: []const u8 = "";
                const toks = css.tokenizer.tokenize(a, sel) catch {
                    s.fail("not a CSS selector: {s}", .{sel});
                    return false;
                };
                const parsed = css.selector.parse(a, toks, null, &why) catch {
                    s.fail("not a CSS selector: {s} ({s})", .{ sel, why });
                    return false;
                };
                const e = style.TreeE{ .t = t };
                var m = css.selector.Matcher(style.TreeE){ .e = &e };
                walk(t, 0, struct {
                    fn keep(ctx: anytype, h: u32) bool {
                        return ctx.m.matchesList(ctx.l.*, h);
                    }
                }.keep, .{ .m = &m, .l = parsed }, list);
            },
            .text => |want| {
                var hits: std.ArrayList(u32) = .empty;
                defer hits.deinit(gpa);
                walk(t, 0, struct {
                    fn keep(ctx: anytype, h: u32) bool {
                        return textIs(ctx.t, h, ctx.want);
                    }
                }.keep, .{ .t = t, .want = want }, &hits);
                // The deepest: an element is left out when one inside it matches too.
                for (hits.items) |h| {
                    const inner = for (hits.items) |x| {
                        if (x != h and isAncestor(t, h, x)) break true;
                    } else false;
                    if (!inner) list.append(gpa, h) catch oom();
                }
            },
            .label => |want| walk(t, 0, struct {
                fn keep(ctx: anytype, h: u32) bool {
                    const nm = ctx.t.accessibleName(h) orelse return false;
                    return normalizedEq(nm, ctx.want);
                }
            }.keep, .{ .t = t, .want = want }, list),
            .test_id => |want| walk(t, 0, struct {
                fn keep(ctx: anytype, h: u32) bool {
                    const v = ctx.t.attrOf(h, "data-testid") orelse return false;
                    return eq(u8, v, ctx.want);
                }
            }.keep, .{ .t = t, .want = want }, list),
            .role => |rn| walk(t, 0, struct {
                fn keep(ctx: anytype, h: u32) bool {
                    const role = roleOf(ctx.t.node(h).kind) orelse return false;
                    if (!eq(u8, role, ctx.role)) return false;
                    var name: std.ArrayList(u8) = .empty;
                    defer name.deinit(gpa);
                    nameOf(ctx.t, h, role, &name);
                    return normalizedEq(name.items, ctx.name);
                }
            }.keep, .{ .t = t, .role = rn[0], .name = rn[1] }, list),
        }
        return s.why == null;
    }

    /// The one element a locator names, as the native runner's `Dom.resolve`.
    fn resolve(s: *Spec, l: Loc) ?u32 {
        var list: std.ArrayList(u32) = .empty;
        defer list.deinit(gpa);
        if (!s.find(l.by, &list)) return null;
        if (l.nth) |k| {
            if (k < list.items.len) return list.items[k];
            s.fail("no match {d} (zero-based): {d} element(s) match", .{ k, list.items.len });
            return null;
        }
        if (list.items.len == 1) return list.items[0];
        if (list.items.len == 0) s.fail("no element matches", .{}) else s.fail("{d} elements match; add :nth K", .{list.items.len});
        return null;
    }

    /// An element an action can use: found, and not disabled.
    fn actionable(s: *Spec, l: Loc) ?u32 {
        const h = s.resolve(l) orelse return null;
        if (s.r.tree.node(h).flags.disabled) {
            s.fail("the element is disabled", .{});
            return null;
        }
        return h;
    }

    // ------------------------------------------------------------ events

    /// Fire `event` at `h` and at each ancestor with a handler for it, nearest first (the
    /// web host's bubbling, as `TestHost.dispatch`): one dispatch each. The number fired.
    fn bubble(s: *Spec, h: u32, event: []const u8, data: []const u8) usize {
        const t = s.r.tree;
        var path: std.ArrayList([2]u32) = .empty;
        defer path.deinit(gpa);
        var at = h;
        while (at != NONE and at != 0) : (at = t.node(at).parent) {
            if (t.handlerOf(at, event) != null and !t.isLeaving(at)) path.append(gpa, .{ at, t.node(at).gen }) catch oom();
        }
        var n: usize = 0;
        for (path.items) |p| {
            // An earlier handler may have unmounted it.
            const nd = t.node(p[0]);
            if (!nd.live or nd.gen != p[1] or t.handlerOf(p[0], event) == null) continue;
            s.r.fire(p[0], event, data);
            n += 1;
            if (s.r.failed) break;
        }
        return n;
    }

    fn setCheck(s: *Spec, l: Loc, want: bool) void {
        const h = s.actionable(l) orelse return;
        const t = s.r.tree;
        switch (t.node(h).kind) {
            .checkbox, .toggle => {},
            else => return s.fail("check needs a checkbox or a toggle, got <{s}>", .{t.tagOf(h)}),
        }
        if (t.node(h).flags.checked == want) return;
        const gen = t.node(h).gen;
        if (!walking) {
            s.takeFocus(h);
            if (s.r.failed) return;
        }
        if (walking) W.toggle(s.r, h) else if (s.bubble(h, "change", if (want) "true" else "false") == 0) return s.fail("no change handler on the element or above it", .{});
        if (s.r.failed) return;
        const nd = t.node(h);
        if (nd.live and nd.gen == gen and nd.flags.checked != want) s.fail("the change did not change the checked state", .{});
    }

    /// The engine's click, fill, check and pick take the focus with no `focus` events (as
    /// before FS1); a text field that loses it hears `blur` (forms), as on the walk.
    fn takeFocus(s: *Spec, h: u32) void {
        const old = s.r.focus;
        s.r.focus = h;
        if (old != h) s.r.blurEvent(old);
    }

    // ------------------------------------------------------------ steps

    fn num(s: *Spec, word: []const u8) ?u64 {
        return std.fmt.parseInt(u64, word, 10) catch {
            s.fail("not a number: {s}", .{word});
            return null;
        };
    }

    fn expectNum(s: *Spec, word: []const u8, got: u64) void {
        const want = s.num(word) orelse return;
        if (want != got) s.fail("got {d}", .{got});
    }

    fn step(s: *Spec, w: []const []const u8, nth: ?usize) void {
        const t = s.r.tree;
        const cmd = w[0];
        // A step with a locator first: its locator and the words after it.
        const located = for ([_][]const u8{ "click", "fill", "check", "uncheck", "select-option", "submit", "expect-text", "expect-attr", "expect-no-attr", "expect-checked", "expect-disabled", "expect-count", "mark-node", "expect-same-node", "focus", "blur", "pointer-move", "expect-focused", "expect-visible", "dispatch", "files", "drop", "pointer-down", "pointer-up", "pointer-cancel", "context-click", "long-press", "wheel" }) |c| {
            if (eq(u8, c, cmd)) break true;
        } else false;
        if (located) {
            const at = s.loc(w, 1, nth) orelse {
                if (s.why == null) s.fail("{s} needs a locator", .{cmd});
                return;
            };
            const l = at[0];
            const rest = w[at[1]..];
            if (eq(u8, cmd, "expect-count")) {
                if (rest.len != 1) return s.fail("usage: expect-count LOC N", .{});
                var list: std.ArrayList(u32) = .empty;
                defer list.deinit(gpa);
                if (!s.find(l.by, &list)) return;
                const want = s.num(rest[0]) orelse return;
                if (want != list.items.len) s.fail("{d} element(s) match", .{list.items.len});
                return;
            }
            // EV8: the pointer steps with their options, on the walk (Step.dvui_walk_runs).
            const ptr_step = for ([_][]const u8{ "pointer-down", "pointer-up", "pointer-cancel", "context-click", "long-press", "wheel" }) |c| {
                if (eq(u8, c, cmd)) break true;
            } else (eq(u8, cmd, "click") or eq(u8, cmd, "pointer-move")) and rest.len > 0;
            if (ptr_step) {
                if (walking) return s.pointerStep(cmd, l, rest) else return s.fail("a pointer step of the DVUI walk; this driver runs on the engine (Step.dvui_runs and this driver disagree)", .{});
            }
            if (eq(u8, cmd, "click")) {
                const h = s.actionable(l) orelse return;
                if (walking) return W.click(s.r, h);
                s.takeFocus(h);
                if (s.r.failed) return;
                const gen = t.node(h).gen;
                _ = s.bubble(h, "click", "");
                // Forms: a `submit` button submits the `form` around it, after its own click.
                const nd = t.node(h);
                if (s.r.failed or !nd.live or nd.gen != gen or !nd.style.submit or nd.flags.disabled) return;
                const f = t.formOf(h);
                if (f != NONE and t.handlerOf(f, "submit") != null) s.r.fire(f, "submit", "");
                return;
            }
            // The focus steps (FS1) on both drivers. The walk moves DVUI's own focus; the
            // engine moves `Run.focus` and fires `focus` "false" at the old node and "true" at
            // the new one (`on_focus` does not bubble), and `blur` at an old text field. The
            // engine's click, fill, check and pick set `Run.focus` with no `focus` events, as
            // before FS1 (tests/dvui/sched has `on_focus`); an old text field hears `blur`.
            if (eq(u8, cmd, "focus") or eq(u8, cmd, "blur") or eq(u8, cmd, "expect-focused")) {
                if (rest.len != 0) return s.fail("usage: {s} LOC", .{cmd});
                if (eq(u8, cmd, "expect-focused")) {
                    const h = s.resolve(l) orelse return;
                    const has = if (walking) W.isFocused(h) else s.r.focus == h;
                    if (!has) s.fail("it is not focused", .{});
                    return;
                }
                if (walking) {
                    if (eq(u8, cmd, "focus")) return W.focusNode(s.r, s.actionable(l) orelse return);
                    return W.blurNode(s.r, s.resolve(l) orelse return);
                }
                if (eq(u8, cmd, "focus")) {
                    const h = s.actionable(l) orelse return;
                    // An element that cannot take the focus keeps it where it was.
                    if (!Tree.focusableKind(t.node(h).kind)) return;
                    return s.r.moveFocus(h);
                }
                const h = s.resolve(l) orelse return;
                if (s.r.focus != h) return;
                return s.r.moveFocus(NONE);
            }
            // The walk's steps (Step.dvui_walk_runs): the engine has no pointer or box.
            if (eq(u8, cmd, "pointer-move") or eq(u8, cmd, "expect-visible")) {
                if (!walking) return s.fail("a step of the DVUI walk; this driver runs on the engine (Step.dvui_runs and this driver disagree)", .{});
                if (rest.len != 0) return s.fail("usage: {s} LOC", .{cmd});
                if (eq(u8, cmd, "pointer-move")) return W.hover(s.r, s.resolve(l) orelse return);
                const h = s.resolve(l) orelse return;
                if (!W.shown(h)) s.fail("it is not shown (not walked in the last frame, or an empty box)", .{});
                return;
            }
            if (eq(u8, cmd, "fill")) {
                if (rest.len != 1) return s.fail("usage: fill LOC \"text\"", .{});
                const h = s.actionable(l) orelse return;
                switch (t.node(h).kind) {
                    .text_input, .text_area, .code_editor => {},
                    else => return s.fail("fill needs a text_input, text_area or code_editor, got <{s}>", .{t.tagOf(h)}),
                }
                if (walking) return W.fill(s.r, h, rest[0]);
                s.takeFocus(h);
                if (s.r.failed) return;
                if (t.node(h).kind == .code_editor) return s.r.typeEditor(h, rest[0]);
                // The entry's own buffer (what DVUI edits) takes the text first, as `type`
                // (at most its `maxlength` characters).
                const typed = s.r.typedText(h, rest[0]);
                const n = t.node(h);
                n.edit.clearRetainingCapacity();
                n.edit.appendSlice(gpa, typed) catch oom();
                _ = s.bubble(h, "input", typed);
                return;
            }
            if (eq(u8, cmd, "dispatch")) {
                // `dispatch LOC EVENT "DATA"` (SP4e): the element's own handler for EVENT runs
                // with DATA, no input simulated, on both drivers (the old `fire`, and `type` for
                // `input`: an entry's buffer takes the text first).
                if (rest.len != 2) return s.fail("usage: dispatch LOC EVENT \"data\"", .{});
                const h = s.actionable(l) orelse return;
                if (t.handlerOf(h, rest[0]) == null or t.isLeaving(h)) return s.fail("no {s} handler on the element", .{rest[0]});
                const n = t.node(h);
                if (eq(u8, rest[0], "input") and (n.kind == .text_input or n.kind == .text_area)) {
                    n.edit.clearRetainingCapacity();
                    n.edit.appendSlice(gpa, rest[1]) catch oom();
                    s.r.focus = h;
                }
                return s.r.fire(h, rest[0], rest[1]);
            }
            if (eq(u8, cmd, "files") or eq(u8, cmd, "drop")) return s.pick(cmd, l, rest);
            if (eq(u8, cmd, "check")) return s.setCheck(l, true);
            if (eq(u8, cmd, "uncheck")) return s.setCheck(l, false);
            if (eq(u8, cmd, "select-option")) {
                if (rest.len != 1) return s.fail("usage: select-option LOC \"value\"", .{});
                const h = s.actionable(l) orelse return;
                if (t.node(h).kind != .select) return s.fail("select-option needs a select, got <{s}>", .{t.tagOf(h)});
                if (walking) return W.select(s.r, h, rest[0]);
                s.takeFocus(h);
                if (s.r.failed) return;
                if (s.bubble(h, "change", rest[0]) == 0) s.fail("no change handler on the element or above it", .{});
                return;
            }
            if (eq(u8, cmd, "submit")) {
                const h = s.resolve(l) orelse return;
                if (walking) {
                    // DVUI submits a text input's own `submit` with Enter in it.
                    if (t.handlerOf(h, "submit") == null) return s.fail("no submit handler on the element (the walk presses Enter in it)", .{});
                    return W.submit(s.r, h);
                }
                if (s.bubble(h, "submit", "") == 0) s.fail("no submit handler on the element or above it", .{});
                return;
            }
            const h = s.resolve(l) orelse return;
            if (eq(u8, cmd, "expect-text")) {
                if (rest.len != 1) return s.fail("usage: expect-text LOC \"text\"", .{});
                var txt: std.ArrayList(u8) = .empty;
                defer txt.deinit(gpa);
                t.textOf(h, &txt);
                var got: std.ArrayList(u8) = .empty;
                defer got.deinit(gpa);
                normalizeInto(txt.items, &got);
                if (!normalizedEq(txt.items, rest[0])) s.fail("got \"{s}\"", .{got.items});
                return;
            }
            if (eq(u8, cmd, "expect-attr")) {
                if (rest.len != 2) return s.fail("usage: expect-attr LOC NAME \"value\"", .{});
                const v = t.attrOf(h, rest[0]) orelse return s.fail("no attribute {s}", .{rest[0]});
                if (!eq(u8, v, rest[1])) s.fail("{s} is \"{s}\"", .{ rest[0], v });
                return;
            }
            if (eq(u8, cmd, "expect-no-attr")) {
                if (rest.len != 1) return s.fail("usage: expect-no-attr LOC NAME", .{});
                if (t.attrOf(h, rest[0])) |v| s.fail("{s} is \"{s}\"", .{ rest[0], v });
                return;
            }
            if (eq(u8, cmd, "expect-checked") or eq(u8, cmd, "expect-disabled")) {
                if (rest.len != 1 or !(eq(u8, rest[0], "true") or eq(u8, rest[0], "false"))) return s.fail("usage: {s} LOC true|false", .{cmd});
                const want = eq(u8, rest[0], "true");
                const f = t.node(h).flags;
                if (eq(u8, cmd, "expect-checked")) {
                    if (f.checked != want) s.fail("{s}", .{if (f.checked) "it is checked" else "it is not checked"});
                } else if (f.disabled != want) s.fail("{s}", .{if (f.disabled) "it is disabled" else "it is enabled"});
                return;
            }
            if (eq(u8, cmd, "mark-node") or eq(u8, cmd, "expect-same-node")) {
                if (rest.len != 1) return s.fail("usage: {s} LOC \"NAME\"", .{cmd});
                const gen = t.node(h).gen;
                for (s.marks.items) |*m| {
                    if (!eq(u8, m.name, rest[0])) continue;
                    if (eq(u8, cmd, "mark-node")) {
                        m.h = h;
                        m.gen = gen;
                    } else if (m.h != h or m.gen != gen) s.fail("it is another element than the one marked {s}", .{rest[0]});
                    return;
                }
                if (eq(u8, cmd, "expect-same-node")) return s.fail("no element was marked {s}", .{rest[0]});
                s.marks.append(gpa, .{ .name = gpa.dupe(u8, rest[0]) catch oom(), .h = h, .gen = gen }) catch oom();
                return;
            }
            return;
        }
        if (eq(u8, cmd, "expect-react")) return s.checkpoint(w);
        if (eq(u8, cmd, "expect-law") and w.len == 1) {
            const mark = script.out.items.len;
            s.r.law();
            return s.takeRunFailure(mark);
        }
        if (eq(u8, cmd, "expect-calls") and w.len == 2) return s.expectNum(w[1], script.lastCalls());
        if (eq(u8, cmd, "expect-writes") and w.len == 2) return s.expectNum(w[1], t.ops);
        if (eq(u8, cmd, "expect-blocks") and w.len == 2) return s.expectNum(w[1], E.liveBlocks());
        if (eq(u8, cmd, "expect-subs") and w.len == 2) return s.expectNum(w[1], t.subs.count());
        // RT10: the last mounted `<boink:title>`, "" with none (the window keeps its own title).
        if (eq(u8, cmd, "expect-document-title") and w.len == 2) {
            const got = t.title() orelse "";
            if (!eq(u8, got, w[1])) s.fail("the title is \"{s}\"", .{got});
            return;
        }
        if (eq(u8, cmd, "expect-storage") and w.len == 3) {
            const got = tasks.spec_run.stored(w[1]) orelse return s.fail("no \"{s}\" in storage", .{w[1]});
            if (!eq(u8, got, w[2])) s.fail("\"{s}\" is \"{s}\"", .{ w[1], got });
            return;
        }
        if (eq(u8, cmd, "expect-no-storage") and w.len == 2) {
            if (tasks.spec_run.stored(w[1])) |got| s.fail("\"{s}\" is \"{s}\"", .{ w[1], got });
            return;
        }
        // Another window changed a key of the local area (`View.persist`): the store has it, and
        // the `storage` subscriptions of the key fire (none is not an error).
        if (eq(u8, cmd, "storage-changed") and (w.len == 2 or w.len == 3)) {
            tasks.spec_run.changed(w[1], if (w.len == 3) w[2] else null);
            const arg = std.fmt.allocPrint(gpa, "0\t{s}", .{w[1]}) catch oom();
            defer gpa.free(arg);
            var nodes: std.ArrayList(u32) = .empty;
            defer nodes.deinit(gpa);
            t.select("storage", &nodes);
            // The nodes first: a handler may unmount others.
            var hits: std.ArrayList(u32) = .empty;
            defer hits.deinit(gpa);
            for (nodes.items) |h| {
                const rec = t.subs.get(.{ .block = t.node(h).sub_block, .index = t.node(h).sub_index }) orelse continue;
                if (eq(u8, rec.arg, arg)) hits.append(gpa, h) catch oom();
            }
            for (hits.items) |h| s.r.fire(h, "storage", "");
            return;
        }
        if (eq(u8, cmd, "expect-saved") and w.len == 3) {
            const got = tasks.spec_run.saved(w[1]) orelse {
                const names = tasks.spec_run.savedNames();
                defer gpa.free(names);
                return s.fail("no save to \"{s}\" (saved: {s})", .{ w[1], if (names.len == 0) "none" else names });
            };
            if (!eq(u8, got, w[2])) s.fail("\"{s}\" has \"{s}\"", .{ w[1], got });
            return;
        }
        if (eq(u8, cmd, "reload") and w.len == 1) return s.reload();
        // A close of the main window, as the window manager asks it: its `on_close` runs;
        // else, under a leave guard, the question (Cancel, unless `(host dialog discard)`; the
        // walk clicks its button). `expect-held` is `close` when the question kept the window.
        // The app runs on.
        if (eq(u8, cmd, "close-window") and w.len == 1) return s.closeWindow();
        if (eq(u8, cmd, "expect-held") and w.len == 2) {
            if (!eq(u8, s.close_held, w[1])) s.fail("the close is \"{s}\"", .{s.close_held});
            return;
        }
        if (eq(u8, cmd, "host") and w.len == 3 and eq(u8, w[1], "dialog")) {
            if (!(eq(u8, w[2], "discard") or eq(u8, w[2], "cancel"))) return s.fail("usage: host dialog discard|cancel", .{});
            s.discard = eq(u8, w[2], "discard");
            return;
        }
        if (eq(u8, cmd, "host") and w.len == 4 and eq(u8, w[1], "expect") and eq(u8, w[2], "asked")) {
            const want = s.num(w[3]) orelse return;
            if (navhost.askedCount() != want) s.fail("asked {d} times", .{navhost.askedCount()});
            return;
        }
        // DV3: the router's history (`nav.zig`). `navigate` is a push of the host's own (a link
        // opened while the app runs); `back` and `forward` are the window's gestures: the walk
        // presses Alt+Left and Alt+Right (`widgets.zig`), the engine runs the same gesture's move.
        // Past either end the history stays. The app hears each on its `boink.nav` port.
        if (eq(u8, cmd, "navigate") and w.len == 2) {
            E.navPush(w[1]);
            return s.r.afterStep();
        }
        if ((eq(u8, cmd, "back") or eq(u8, cmd, "forward")) and w.len == 1) {
            const back = eq(u8, cmd, "back");
            if (walking) return W.press(s.r, if (back) "Alt+ArrowLeft" else "Alt+ArrowRight");
            _ = E.navGo(navhost.keyGesture(true, false, if (back) .left else .right) orelse 0);
            return s.r.afterStep();
        }
        if (eq(u8, cmd, "expect-current-location") and w.len == 2) {
            const got = navhost.core.current();
            if (!eq(u8, got, w[1])) s.fail("the location is \"{s}\"", .{got});
            return;
        }
        // A line of the script driver's own vocabulary (`(host ...)`, BOINK_SPECS 6.3), the
        // task layer's verbs included; on the walk spec host the walk's verbs too.
        if (eq(u8, cmd, "host")) {
            if (w.len < 2) return s.fail("usage: host VERB ...", .{});
            return s.line(w[1..], nth);
        }
        // `scheme light|dark` and `motion reduce|no-preference`: the system settings.
        if ((eq(u8, cmd, "scheme") or eq(u8, cmd, "motion")) and w.len == 2) return s.line(w, nth);
        // `expect-tasks "name key"...`: the script's `expect tasks`; `wait MS`: its real-mode wait.
        if (eq(u8, cmd, "expect-tasks")) return s.prefixed("expect", "tasks", w[1..], nth);
        // `core.Worker` (`Step.dvui_runs`): the tasks' job threads.
        if (eq(u8, cmd, "await-work") or eq(u8, cmd, "worker-pool")) return s.line(w, nth);
        if (eq(u8, cmd, "wait") and w.len == 2) return s.line(w, nth);
        if (eq(u8, cmd, "advance") and w.len == 2) {
            // The walk: the simulation's clock with `(seed N)`, and DVUI's frames.
            if (walking) return W.advance(s.r, s.num(w[1]) orelse return);
            // The simulation's clock (its timers, `ctx.after!`, the tween plays). Without
            // `(seed N)` there is no virtual clock: nothing moves, the checks run.
            if (tasks.mode == .sim) return s.line(w, nth);
            const mark = script.out.items.len;
            s.r.afterStep();
            return s.takeRunFailure(mark);
        }
        if (eq(u8, cmd, "press")) {
            // The engine driver has `key enter` only: `submit` at the focused text input. The
            // walk presses any key at the focused widget (a located one takes the focus first).
            var chord: []const u8 = "";
            if (w.len == 3 and eq(u8, w[1], "focused")) chord = w[2] else {
                const at = s.loc(w, 1, nth) orelse return s.fail("usage: press LOC|focused \"KEY\"", .{});
                if (at[1] + 1 != w.len) return s.fail("usage: press LOC|focused \"KEY\"", .{});
                const h = s.actionable(at[0]) orelse return;
                chord = w[at[1]];
                if (walking) {
                    W.focusNode(s.r, h);
                    if (s.r.failed) return;
                } else s.r.focus = h;
            }
            if (walking) return W.press(s.r, chord);
            if (!std.ascii.eqlIgnoreCase(chord, "Enter")) return s.fail("the DVUI engine driver presses Enter only (the DVUI walk has the other keys), got {s}", .{chord});
            return s.line(&.{ "key", "enter" }, null);
        }
        if (eq(u8, cmd, "until")) return s.until(w, nth);
        s.fail("the dvui driver does not read this step (Step.dvui_runs and this driver disagree)", .{});
    }

    /// EV8: `click`, `pointer-move`, `pointer-down`, `pointer-up`, `pointer-cancel`,
    /// `context-click` with the options of `Step.Ptr` (`:button`, `:mods`, `:kind`, `:pressure`,
    /// `:clicks`, `:id`, `:zoom`), `long-press LOC [:ms N]` and `wheel LOC DY [options]`, through
    /// DVUI's testing backend (`script.Dv.spec.pointer`). `:mods` names Primary (Control off
    /// Apple), Control, Alt, Shift and Meta.
    fn pointerStep(s: *Spec, cmd: []const u8, l: Loc, rest0: []const []const u8) void {
        var rest = rest0;
        var dy: f32 = 0;
        if (eq(u8, cmd, "wheel")) {
            if (rest.len == 0) return s.fail("usage: wheel LOC DY [options]", .{});
            dy = std.fmt.parseFloat(f32, rest[0]) catch return s.fail("not a number: {s}", .{rest[0]});
            rest = rest[1..];
        }
        var o: W.Ptr = .{};
        var ms: u64 = 500;
        var i: usize = 0;
        while (i < rest.len) : (i += 1) {
            const k = rest[i];
            if (eq(u8, k, ":zoom")) {
                o.zoom = true;
                continue;
            }
            if (i + 1 >= rest.len) return s.fail("{s} needs a value", .{k});
            i += 1;
            const v = rest[i];
            if (eq(u8, k, ":button")) {
                const all = [_]struct { []const u8, @import("dvui").enums.Button }{ .{ "primary", .left }, .{ "middle", .middle }, .{ "secondary", .right }, .{ "back", .four }, .{ "forward", .five } };
                o.button = for (all) |b| {
                    if (eq(u8, v, b[0])) break b[1];
                } else return s.fail("unknown button {s}", .{v});
            } else if (eq(u8, k, ":mods")) {
                const D = @import("dvui").enums.Mod;
                const primary: D = if (@import("builtin").os.tag.isDarwin()) .lcommand else .lcontrol;
                var it = std.mem.splitScalar(u8, v, '+');
                while (it.next()) |m| {
                    const bitv: D = if (eq(u8, m, "Primary")) primary else if (eq(u8, m, "Control")) .lcontrol else if (eq(u8, m, "Alt")) .lalt else if (eq(u8, m, "Shift")) .lshift else if (eq(u8, m, "Meta")) .lcommand else return s.fail("unknown modifier {s}", .{m});
                    o.mods |= @backingInt(bitv);
                }
            } else if (eq(u8, k, ":kind")) {
                o.kind = if (eq(u8, v, "touch")) .touch else if (eq(u8, v, "pen")) .pen else if (eq(u8, v, "mouse")) .mouse else return s.fail("unknown kind {s}", .{v});
            } else if (eq(u8, k, ":pressure")) {
                o.pressure = std.fmt.parseFloat(f32, v) catch return s.fail("not a number: {s}", .{v});
            } else if (eq(u8, k, ":clicks")) {
                o.clicks = std.fmt.parseInt(u32, v, 10) catch return s.fail("not a number: {s}", .{v});
            } else if (eq(u8, k, ":id")) {
                o.id = std.fmt.parseInt(u64, v, 10) catch return s.fail("not a number: {s}", .{v});
            } else if (eq(u8, k, ":ms")) {
                ms = std.fmt.parseInt(u64, v, 10) catch return s.fail("not a number: {s}", .{v});
            } else return s.fail("unknown option {s}", .{k});
        }
        if (o.kind == .mouse and o.id > 1) return s.fail("the DVUI walk's mouse is pointer 1 (:id {d} needs :kind pen or touch)", .{o.id});
        const h = (if (eq(u8, cmd, "pointer-move") or eq(u8, cmd, "pointer-cancel") or eq(u8, cmd, "wheel")) s.resolve(l) else s.actionable(l)) orelse return;
        if (eq(u8, cmd, "long-press")) return W.longPress(s.r, h, ms);
        if (eq(u8, cmd, "wheel")) return W.wheel(s.r, h, dy, o);
        const act: W.PtrAct = if (eq(u8, cmd, "click")) .click else if (eq(u8, cmd, "pointer-move")) .move else if (eq(u8, cmd, "pointer-down")) .down else if (eq(u8, cmd, "pointer-up")) .up else if (eq(u8, cmd, "context-click")) .context else .cancel;
        W.pointer(s.r, h, act, o);
    }

    /// `files LOC NAME...` / `drop LOC NAME...`: the setup's files picked (a handle each, the
    /// bytes in the store; past 64 live they are refused) and the node's `picked` handler run
    /// with the refused count and their lines, as a file button's chooser or a drop gives it.
    fn pick(s: *Spec, cmd: []const u8, l: Loc, names: []const []const u8) void {
        if (names.len == 0) return s.fail("usage: {s} LOC \"NAME\"...", .{cmd});
        const t = s.r.tree;
        const h = s.actionable(l) orelse return;
        if (t.handlerOf(h, "picked") == null or t.isLeaving(h)) return s.fail("{s} needs a node with on_picked, got <{s}>", .{ cmd, t.tagOf(h) });
        var lines: std.ArrayList(u8) = .empty;
        defer lines.deinit(gpa);
        var refused: usize = 0;
        for (names) |name| {
            const f = for (s.setup_files) |*x| {
                if (eq(u8, x.items[1], name)) break x;
            } else return s.fail("no file \"{s}\" in the setup", .{name});
            const mime = f.items[2];
            const bytes = f.items[3];
            const id = tasks.spec_run.addFile(name, mime, bytes);
            if (id == 0) {
                refused += 1;
                continue;
            }
            lines.print(gpa, "\n{d}\t{d}\t{s}\t{s}", .{ id, bytes.len, mime, name }) catch oom();
        }
        const payload = std.fmt.allocPrint(gpa, "{d}{s}", .{ refused, lines.items }) catch oom();
        defer gpa.free(payload);
        // The walk: through DVUI's frames, as the window loop's drop or chooser gives it.
        if (walking) W.inject(s.r, h, "picked", payload) else s.r.fire(h, "picked", payload);
    }

    /// `reload`: a fresh start of the app on the same store (as a page load on the web).
    fn reload(s: *Spec) void {
        const ended = tasks.spec_run.reloadBegin();
        if (tasks.takeFailure()) |m| return s.fail("tasks: {s}", .{m});
        if (!ended) return s.fail("reload: tasks are left", .{});
        E.deinit();
        if (walking) W.stop(s.r);
        if (s.r.failed) return;
        E.start(s.r.tree, s.flags);
        tasks.spec_run.reloadEnd();
        s.r.afterStep();
        if (walking and !s.r.failed) W.start(s.r);
    }

    fn closeWindow(s: *Spec) void {
        s.close_held = "none";
        var m = s.r.tree.node(0).first;
        while (m != NONE and s.r.tree.node(m).kind != .window) m = s.r.tree.node(m).next;
        if (m == NONE) return s.fail("no window is mounted", .{});
        if (s.r.tree.handlerOf(m, "close") != null) {
            if (walking) W.inject(s.r, m, "close", "") else s.r.fire(m, "close", "");
            return;
        }
        if (!navhost.guarded()) return;
        if (!s.discard) s.close_held = "close";
        if (walking) return W.answerLeave(s.r, s.discard);
        navhost.ask();
        navhost.answer(s.discard);
        _ = navhost.takeAnswer();
    }

    /// Run words as a line of the script driver (`script.Run.step`), with the step's pick.
    fn line(s: *Spec, w: []const []const u8, nth: ?usize) void {
        var t = script.Tokens{};
        if (w.len > t.items.len) return s.fail("a host line takes at most {d} words", .{t.items.len});
        for (w, 0..) |x, i| t.items[i] = x;
        t.n = w.len;
        t.nth = nth orelse 0;
        t.given = nth != null;
        s.r.nth_given = t.given;
        s.r.step(&t);
    }

    /// `line` of the words `a b rest...`.
    fn prefixed(s: *Spec, a: []const u8, b: []const u8, rest: []const []const u8, nth: ?usize) void {
        var ws: [16][]const u8 = undefined;
        if (rest.len + 2 > ws.len) return s.fail("too many words", .{});
        ws[0] = a;
        ws[1] = b;
        for (rest, 2..) |x, i| ws[i] = x;
        s.line(ws[0 .. rest.len + 2], nth);
    }

    /// `until MS CHECK`: the check again and again, the real loop running 10 ms in between,
    /// until it holds or MS ms went (the script's `until`, for any spec check).
    fn until(s: *Spec, w: []const []const u8, nth: ?usize) void {
        if (w.len < 3) return s.fail("usage: until MS CHECK", .{});
        // A host check is the script's own `until MS expect ...` (its probes of the task layer,
        // whose failures stay).
        if (w.len >= 4 and eq(u8, w[2], "host")) {
            var ws: [16][]const u8 = undefined;
            if (w.len - 1 > ws.len) return s.fail("too many words", .{});
            ws[0] = "until";
            ws[1] = w[1];
            for (w[3..], 2..) |x, i| ws[i] = x;
            return s.line(ws[0 .. w.len - 1], nth);
        }
        const ms = s.num(w[1]) orelse return;
        // The simulation: the answers of the job and GPU threads come in (`await-work`), then
        // the check once; its clock does not move.
        if (tasks.mode == .sim) {
            tasks.awaitWork();
            if (tasks.takeFailure()) |m| return s.fail("tasks: {s}", .{m});
            const mark = script.out.items.len;
            s.step(w[2..], nth);
            s.takeRunFailure(mark);
            if (s.why) |why| {
                s.why = null;
                s.r.failed = false;
                s.fail("after the thread answers: {s}", .{why});
                gpa.free(why);
                return;
            }
            const mark2 = script.out.items.len;
            s.r.afterStep();
            return s.takeRunFailure(mark2);
        }
        if (tasks.mode != .real) return s.fail("until needs the real task layer: (host real) first", .{});
        const deadline = roc.sched.now() + ms * std.time.ns_per_ms;
        while (true) {
            const mark = script.out.items.len;
            s.step(w[2..], nth);
            s.takeRunFailure(mark);
            const why = s.why orelse break;
            s.why = null;
            s.r.failed = false;
            if (roc.sched.now() >= deadline) {
                s.fail("after {d} ms: {s}", .{ ms, why });
                gpa.free(why);
                return;
            }
            gpa.free(why);
            tasks.runFor(10 * std.time.ns_per_ms);
            if (tasks.takeFailure()) |m| return s.fail("tasks: {s}", .{m});
        }
        const mark = script.out.items.len;
        s.r.afterStep();
        s.takeRunFailure(mark);
    }
};

/// The elements under `h` (not `h`) that `keep` keeps, in document order.
fn walk(t: *Tree, h: u32, comptime keep: anytype, ctx: anytype, list: *std.ArrayList(u32)) void {
    var c = t.node(h).first;
    while (c != NONE) : (c = t.node(c).next) {
        const n = t.node(c);
        if (n.live and n.pkind == .element and !n.flags.hidden and keep(ctx, c)) list.append(gpa, c) catch oom();
        walk(t, c, keep, ctx, list);
    }
}

fn isAncestor(t: *Tree, a: u32, h: u32) bool {
    var at = t.node(h).parent;
    while (at != NONE and at != 0) : (at = t.node(at).parent) if (at == a) return true;
    return false;
}

fn textIs(t: *Tree, h: u32, want: []const u8) bool {
    var txt: std.ArrayList(u8) = .empty;
    defer txt.deinit(gpa);
    t.textOf(h, &txt);
    return normalizedEq(txt.items, want);
}

/// The role DVUI gives AccessKit for a node of `kind` (the roles tests/dvui/a11y reads over
/// AT-SPI), as an ARIA role name; null for the kinds with no role of their own.
fn roleOf(kind: Kind) ?[]const u8 {
    return switch (kind) {
        .button => "button",
        .text_input, .text_area, .code_editor => "textbox",
        .checkbox => "checkbox",
        .toggle => "switch",
        .slider, .range => "slider",
        .select => "combobox",
        .option => "option",
        .image => "img",
        .dialog => "dialog",
        .menu_bar => "menubar",
        .menu => "menu",
        .menu_item => "menuitem",
        .tabs => "tablist",
        .tab => "tab",
        .text_link => "link",
        .radio_group => "group",
        .progress => "progressbar",
        .table => "table",
        .tree_view => "tree",
        .tree_row => "treeitem",
        else => null,
    };
}

/// The accessible name: `Dvui.a11y` or a `field`'s caption, else the text for a role named
/// by its content.
fn nameOf(t: *Tree, h: u32, role: []const u8, out: *std.ArrayList(u8)) void {
    if (t.accessibleName(h)) |nm| return out.appendSlice(gpa, nm) catch oom();
    const from_content = for ([_][]const u8{ "button", "checkbox", "switch", "link", "menuitem", "option", "tab", "treeitem" }) |r| {
        if (eq(u8, r, role)) break true;
    } else false;
    if (from_content) t.textOf(h, out);
}

/// `s` with each run of whitespace one space, trimmed (the native runner's `Dom.normalize`).
fn normalizeInto(s: []const u8, out: *std.ArrayList(u8)) void {
    var it = std.mem.tokenizeAny(u8, s, " \t\n\r");
    var first = true;
    while (it.next()) |word| {
        if (!first) out.append(gpa, ' ') catch oom();
        out.appendSlice(gpa, word) catch oom();
        first = false;
    }
}

fn normalizedEq(a: []const u8, b: []const u8) bool {
    var x: std.ArrayList(u8) = .empty;
    defer x.deinit(gpa);
    var y: std.ArrayList(u8) = .empty;
    defer y.deinit(gpa);
    normalizeInto(a, &x);
    normalizeInto(b, &y);
    return eq(u8, x.items, y.items);
}

/// Split ` # L:C` off a step line: the canonical step and its place.
fn splitPlace(line: []const u8) [2][]const u8 {
    const trimmed = std.mem.trim(u8, line, " \t\r");
    if (std.mem.lastIndexOf(u8, trimmed, " # ")) |at| return .{ trimmed[0..at], trimmed[at + 3 ..] };
    return .{ trimmed, "1:1" };
}

/// Run the step lines of `path` on the linked app and print the verdict lines.
pub fn run(path: []const u8) u8 {
    defer script.flush();
    const src = script.readFile(path) orelse {
        print("error 1:1: cannot read {s}\n", .{path});
        return 2;
    };
    defer gpa.free(src);

    // The lines: `test "NAME"`, the setup lines, then the steps.
    var lines: std.ArrayList(Line) = .empty;
    defer {
        for (lines.items) |*l| l.toks.deinit();
        lines.deinit(gpa);
    }
    var head: []const u8 = "";
    var flags: []const u8 = "";
    var flag_toks = script.Tokens{};
    defer flag_toks.deinit();
    // `seed N`: the task layer's simulation (the old `sim N`); `file NAME TYPE TEXT`: a file
    // of its simulated file system (the old `file PATH "text"`).
    var seed_toks = script.Tokens{};
    defer seed_toks.deinit();
    // DV3: `initial-location URL`: the start route (the flags become `URL\n0\nARGS`, as on macOS).
    var route_toks = script.Tokens{};
    defer route_toks.deinit();
    var files: std.ArrayList(script.Tokens) = .empty;
    defer {
        for (files.items) |*f| f.deinit();
        files.deinit(gpa);
    }
    var it = std.mem.splitScalar(u8, src, '\n');
    var count: usize = 0;
    while (it.next()) |raw| {
        count += 1;
        if (count > MAX_LINES) {
            print("error 1:1: more than {d} lines\n", .{MAX_LINES});
            return 2;
        }
        var t = script.Tokens{};
        if (script.tokenize(raw, &t) == null) {
            t.deinit();
            print("error 1:1: line {d} of {s} does not tokenize\n", .{ count, path });
            return 2;
        }
        if (t.n == 0) {
            t.deinit();
            continue;
        }
        const w = t.items[0..t.n];
        if (head.len == 0) {
            defer t.deinit();
            if (!(eq(u8, w[0], "test") and t.n == 2)) {
                print("error 1:1: the step lines start with test \"NAME\"\n", .{});
                return 2;
            }
            head = std.mem.trim(u8, raw, " \t\r");
            continue;
        }
        if (lines.items.len == 0 and (eq(u8, w[0], "app") or eq(u8, w[0], "args") or eq(u8, w[0], "seed") or eq(u8, w[0], "initial-location") or eq(u8, w[0], "file") or eq(u8, w[0], "local-storage") or eq(u8, w[0], "session-storage"))) {
            if (eq(u8, w[0], "args") and t.n == 2) {
                flag_toks.deinit();
                flag_toks = t;
                flags = flag_toks.items[1];
                continue;
            }
            if (eq(u8, w[0], "seed") and t.n == 2) {
                seed_toks.deinit();
                seed_toks = t;
                continue;
            }
            if (eq(u8, w[0], "file") and t.n == 4) {
                files.append(gpa, t) catch oom();
                continue;
            }
            if (eq(u8, w[0], "initial-location") and t.n == 2) {
                route_toks.deinit();
                route_toks = t;
                continue;
            }
            defer t.deinit();
            if (eq(u8, w[0], "app")) continue;
            // The store before the start: the app's `init!` reads it.
            if ((eq(u8, w[0], "local-storage") or eq(u8, w[0], "session-storage")) and t.n == 3) {
                tasks.spec_run.seed(@intFromBool(eq(u8, w[0], "session-storage")), w[1], w[2]);
                continue;
            }
            print("{s}\nerror 1:1: the dvui driver does not read the setup item {s}\n", .{ head, w[0] });
            return 1;
        }
        const sp = splitPlace(raw);
        lines.append(gpa, .{ .step = sp[0], .place = sp[1], .toks = t }) catch oom();
    }
    if (head.len == 0) {
        print("error 1:1: no test line in {s}\n", .{path});
        return 2;
    }
    print("{s}\n", .{head});

    const routed: ?[]u8 = if (route_toks.n == 2) std.fmt.allocPrint(gpa, "{s}\n0\n{s}", .{ route_toks.items[1], flags }) catch oom() else null;
    defer if (routed) |x| gpa.free(x);
    if (routed) |x| flags = x;
    if (tasks.tapeFlags()) |x| flags = x;
    var tree = Tree.init(gpa) catch oom();
    // A real run must give back its IO threads and fds (`script.exitIoCheck`, as `--script`).
    const fds0 = @import("main.zig").fdsNow();
    // A host line's file (`expect rects "tests/dvui/goldens/x.rects"`) is a path from the
    // directory the driver runs in (the repo root, as the spec's app path), not from FILE's
    // (a work directory of the gate).
    var r = script.Run{ .tree = &tree, .dir = "." };
    var s = Spec{ .r = &r, .setup_files = files.items, .flags = flags };
    E.start(&tree, flags);
    r.line = 0;
    r.text = "(mount)";
    var mark = script.out.items.len;
    r.afterStep();
    // The walk: DVUI's window at the first window node's size, frames until the mount is laid out.
    if (walking and !r.failed) W.start(&r);
    s.takeRunFailure(mark);
    // The setup's task layer, after the mount as the old `sim` and `file` lines.
    if (s.why == null and seed_toks.n == 2) {
        r.text = "(seed)";
        s.line(&.{ "sim", seed_toks.items[1] }, null);
        s.takeRunFailure(mark);
    }
    for (files.items) |*f| {
        if (s.why != null) break;
        r.text = "(file)";
        s.line(&.{ "file", f.items[1], f.items[3] }, null);
        s.takeRunFailure(mark);
    }
    traceOut();
    var failed: usize = 0;
    // `expect-react`'s window starts at each action step; the counters are read only in a spec
    // with a checkpoint, so no other spec's run does more than its steps.
    const checkpoints = for (lines.items) |*l| {
        if (l.toks.n > 0 and eq(u8, l.toks.items[0], "expect-react")) break true;
    } else false;
    defer s.base.deinit();
    defer s.said.deinit(gpa);
    if (s.why) |why| {
        print("error 1:1: the start failed: {s}\n", .{why});
        failed = 1;
    } else {
        for (lines.items, 1..) |*l, n| {
            if (failed != 0) {
                print("skip {d} {s}\n", .{ n, l.step });
                continue;
            }
            if (checkpoints and acts(l.toks.items[0..l.toks.n])) {
                s.base.deinit();
                s.base = Counted.read(&tree);
            }
            r.line = n;
            r.text = l.step;
            r.nth_given = l.toks.given;
            mark = script.out.items.len;
            // The walk: the plays' clock held across an action or check (a host line holds it
            // itself, by its verb; `advance` and `until` run the clock).
            const verb = if (l.toks.n > 0) l.toks.items[0] else "";
            const held = walking and !(eq(u8, verb, "advance") or eq(u8, verb, "until") or eq(u8, verb, "host"));
            if (held) W.hold();
            s.step(l.toks.items[0..l.toks.n], if (l.toks.given) l.toks.nth else null);
            if (held) W.release();
            s.takeRunFailure(mark);
            traceOut();
            if (s.why) |why| {
                print("fail {d} {s} # {s}: {s}\n", .{ n, l.step, l.place, why });
                failed = n;
            } else print("ok {d} {s}\n", .{ n, l.step });
            print("{s}", .{s.said.items});
            s.said.clearRetainingCapacity();
            script.flush();
        }
        if (failed == 0) print("passed {d} of {d}\n", .{ lines.items.len, lines.items.len }) else print("failed at step {d} of {d}\n", .{ failed, lines.items.len });
    }
    script.flush();
    if (s.why) |why| gpa.free(why);
    for (s.marks.items) |m| gpa.free(m.name);
    s.marks.deinit(gpa);
    r.marked.deinit(gpa);

    // The end, as `--script`: no task, no Roc allocation and no tree node left, no `checks`
    // armed with no step after it, and after a real run no IO thread or fd left.
    const checks_ok = r.want_checks == null;
    if (r.want_checks) |want| gpa.free(want);
    const tasks_ok = tasks.shutdown();
    traceOut();
    const abandoned = tasks.abandoned();
    const was_real = tasks.mode == .real;
    E.deinit();
    tasks.deinit();
    var io_ok = true;
    if (was_real) {
        mark = script.out.items.len;
        r.failed = false;
        script.exitIoCheck(&r, fds0);
        io_ok = !r.failed;
        std.debug.print("{s}", .{script.out.items[mark..]});
        script.out.shrinkRetainingCapacity(mark);
    }
    // The walk: one more frame walks the empty tree, then DVUI goes (its stats and a failure
    // of its end to standard error: an end that is not clean).
    var walk_ok = true;
    if (walking) {
        mark = script.out.items.len;
        r.failed = false;
        W.stop(&r);
        walk_ok = !r.failed;
        std.debug.print("{s}", .{script.out.items[mark..]});
        script.out.shrinkRetainingCapacity(mark);
    }
    hosted.dropStarted();
    const tree_live = tree.liveCount();
    tree.deinit();
    const clean = walk_ok and tasks_ok and io_ok and checks_ok and tree_live == 0 and (roc.live.load(.monotonic) == 0 or abandoned > 0 or roc.jobs.leaks() > 0);
    if (!clean) std.debug.print("[host] spec: the end is not clean: tasks left {}, live Roc allocations {d}, tree nodes left {d}, IO threads or fds left {}, checks armed with no step after it {}, the walk's end failed {}\n", .{ !tasks_ok, roc.live.load(.monotonic), tree_live, !io_ok, !checks_ok, !walk_ok });
    if (!clean) return 3;
    return if (failed == 0 and lines.items.len > 0) 0 else 1;
}
