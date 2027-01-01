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
//! **Two drivers, one script language.** Built with DVUI (phase 8: the root module
//! declares `use_dvui`, `main_dvui.zig`), every event step goes through DVUI's testing
//! backend: the node is found by selector, the pointer moves to the center of its DVUI
//! tag rect (`n<handle>`, `walk.zig`), and DVUI gets a click, text or keys; frames run
//! (`walk`, then the records dispatched after the walk) until DVUI settles. A step that
//! targets a node must make that node's widget dispatch the event (else it fails).
//! Under DVUI `slide` drags the slider's knob and `pick` opens a select and clicks the
//! option (tabs and radio groups: a click on the tab or radio) (batch 2A); `fire` on an
//! element injects a synthetic widget result into the next frame; `fire` on a
//! subscription calls it outside the frame, as the scheduler and timers will. Without
//! DVUI (phase 7, `dvui-test-engine`) events go straight into the engine.
//!
//! Script lines (`# ` starts a comment, `#id` is a selector; a token is a word or a "quoted string" with
//! `\"`, `\\`, `\n`, `\t`; `@n` picks the nth match, from 0):
//!
//!     args "line1\nline2"          the init flags (first line only)
//!     click SEL [@n]               event `click` ""
//!     type SEL "text" [@n]         the entry's buffer becomes the text; event `input` "text"; focuses it
//!     submit SEL [@n]              event `submit` ""
//!     key NAME                     a key name of `dvui.enums.Key`, with `ctrl+`/`shift+`/`alt+`/`cmd+`:
//!                                  to the focused widget and the `<key>` subscriptions (headless:
//!                                  the subscriptions, and `enter` submits the focused node)
//!     write "text"                 (DVUI) text typed into the focused widget at its caret
//!     click_at SEL DX DY [@n]      (DVUI) a click at the tag rect's corner + (DX, DY); a negative
//!                                  value counts from the right or bottom edge; no target check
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
//!     navigate "URL" / back / forward   (DV3) a push of the host's own / the window's Alt+Left and
//!                                  Alt+Right; the app hears each on its `boink.nav` port
//!     expect location "URL"        the router's current entry; `expect load "URL"` the last URL of `Router.load!`
//!     expect html "..."            the canonical dump
//!     expect tasks ["name key" ...]   live task nodes in document order (`TestHost.tasks`)
//!     expect started N             tasks started (`Host.start!`) so far
//!     expect blocks N              live blocks
//!     expect texts SEL ["t" ...]   the text of every match, in document order
//!     mark SEL                     remember the matching nodes (handle, generation)
//!     expect kept SEL              the matches are the marked nodes (moved, not mounted again)
//!     expect task_log ["+arg" "-arg" ...]  task node mounts (+) and frees (-) since the last one
//!     expect dispatched ["event tag#id data" ...]   (DVUI) the records run by the last step
//!     expect edit SEL "text" [@n]  (DVUI) the entry's buffer
//!     expect splices N             (DVUI) value splices into entry buffers so far
//!     expect focused SEL [@n]      (DVUI) the node's widget has the focus
//!     expect disabled N            (DVUI) results of disabled widgets dropped so far
//!     expect rects "FILE"          (DVUI) every walked node's border rect (`n<h> tag#id x y w h`, document
//!                                  order) equals the golden FILE (next to the script); with
//!                                  BOINK_GOLDEN_WRITE=1 the file is written instead (phase 9)
//!     expect styles "FILE"         (DVUI) the same for style facts: the DVUI theme, then per node the
//!                                  resolved explicit colors, border, radius, padding, font, shadow, alpha
//!     expect restyled N            (DVUI) nodes whose style facts changed in the last step
//!     expect restyles N            (DVUI, CSS M1) elements the cascade restyled in the last step
//!     expect layouts N             (DVUI, CSS M3) Taffy root layouts that ran in the last step
//!                                  (`layouts_max N`: at most N); no check without a CSS window
//!     cascade SEL [@n]             (DVUI, CSS M1) print the node's cascade: winners and sources
//!     expect themes N              (DVUI) DVUI themes built from window tokens so far
//!     scheme light|dark            the system color scheme changes (`theme_auto`, batch 2B; `media`;
//!                                  BOINK_COLOR_SCHEME sets the first one, BOINK_SCALE=2 a HiDPI run)
//!
//! Batch 2A (DVUI; widgets.zig, cull.zig):
//!
//!     press|context|hover SEL [@n] a left press and release / a right click / the pointer
//!                                  moved over the node, with no target check (menus,
//!                                  expanders, overlays)
//!     drag SEL X0 Y0 X1 Y1         a left drag between two points of the tag rect (split)
//!     compose "text"               IME preedit text into the focused entry (not sent)
//!     burst WORD...                keys that come in one frame, as after a slow update of the app: a
//!                                  WORD is a key name, or `=TEXT` for text
//!     scroll SEL PX / wheel SEL N  a scroll's offset set / N wheel ticks over it
//!     mark_top SEL                 remember a scroll's first visible item and its place
//!     bench N                      N frames, the average, fastest and worst walk + dispatch time
//!     expect shown SEL true|false  the node was walked (drawn) in the last frame
//!     expect culled SEL FIRST LAST the long list in scroll SEL walked items FIRST..LAST
//!     expect walked_max SEL N      ... and at most N of them
//!     expect big_each N            (WG) the dev poll's scan for an each that is not lazy with 1000 rows or
//!                                  more (`devBigEach`) has heard N eaches in all
//!     expect range SEL START END LEN  (END may be `*`) a lazy each (WN6): the places in view of the scroll SEL
//!                                  (the last range event's values), of LEN places
//!     expect offset SEL PX         the scroll offset
//!     expect top_kept SEL          the marked first item is still at its marked place
//!     expect offset_kept SEL       the offset is the one at `mark_top`
//!     bench_key "TEXT" N           TEXT typed N times into the focused entry, two frames each (the
//!                                  text shows in the first, the answer of the app in the second):
//!                                  the time on this thread's CPU clock and what each costs in Roc
//!     expect key_us MAX            the last `bench_key` average under MAX us (only in a non-Debug build)
//!     expect key_sent MAX          ... sent at most MAX bytes of event data per TEXT
//!     expect cached_entries        a text entry of the last frame kept its layout (`walk.zig` `EntryLayout`)
//!     expect walk_us MAX           the last `bench` average under MAX us (only in a non-Debug build)
//!     until MS expect ...          (real host, phase 12) run the loop until the expectation holds,
//!                                  at most MS ms of wall time
//!     drop SEL "path\npath"       (batch 3B) files dropped on the node's center (`on_files`, else
//!                                  the window's `on_files_dropped`); `name "..."` selects by
//!                                  accessible name like `text "..."`
//!     monkey SEED STEPS [MS]       (batch 3C) STEPS random events (click, input, change, submit on
//!                                  random elements with that handler, random data), the clock
//!                                  0 to MS ms on after each in the simulation; checks after each
//!     dev_error "TEXT"             write `dev-error` of dev mode, as boink does
//!     dev MS                       dev mode (`boink dev`, dev.zig) for at most MS ms: `dev start`
//!                                  and the canonical dump, then a poll every 25 ms; a markup swap prints `dev swap` and the canonical dump
//!                                  (the render law stops: the static render is the build's);
//!                                  SIGTERM saves the state and ends the script as passed
//!     checks "line\nline"          the tree check lines the next step must report (a negative test);
//!                                  any other check line fails the step as usual
//!     reports "line\nline"         the engine report lines the next step must give (D8, D15 refused
//!                                  lines), each once or more; any other line fails the step
//!
//! Animation (E8, `dvui.Tween`; `tween.zig`). The plays run on the simulation's clock headless
//! (`sim`, then `advance`) and on DVUI's frame clock in the walk; one script runs in both:
//!
//!     expect tween SEL "alpha=A dx=X dy=Y height=H width=W" [@n]   the values the node is drawn
//!                                  with now (any of them, within 0.001); with no play, its own
//!                                  state (alpha=1 dx=0 dy=0 height=1 width=1)
//!     expect leaving N             top nodes of leaving blocks (drawn, not hit, not in the render law)
//!     motion reduce|full           (headless) reduced motion of the player (DVUI: widgets 3's, below)
//!     expect transitions N         (headless) tween plays running (DVUI: below, with the plays)
//!     advance MS                   (DVUI) the simulation's clock and MS / 100 frames of DVUI's
//!                                  (100 ms each): MS a multiple of 100
//!     expect bench_work            (DVUI) the last `bench` did per frame the work of the one before:
//!                                  nodes walked, records dispatched, tree ops, hole calls, updates,
//!                                  layout runs, nodes laid out, measures, restyles (counts, not time)
//!     dvui STEP                    (E8e) STEP runs in the DVUI walk only; headless it is skipped (a
//!                                  FLIP play needs the places of the layout, which headless has not)
//!     headless STEP                (WN6) STEP runs on the headless host only (a lazy each mounts its first
//!                                  `initial` rows there; the walk has the viewport and mounts the rows in view)
//!
//! Added for the app-facing runner (`--boink-test`, docs/dvui/TESTING.md, improve-C T1):
//!
//!     click text "Sign up" [@n]    any interaction verb takes `text "..."` in place of SEL: the
//!                                  nodes whose whole text is exactly that (with the handler)
//!     expect model "substring"     `Str.inspect` of the model (`roc_inspect`) contains it
//!     expect model = "exact"       ... equals it
//!     expect requests ["GET URL" ...]   every HTTP request made so far ("METHOD URL"), in order
//!     expect counters NAME=N ...   task counters (any subset; `_` for any): started canceled ended
//!                                  writes dropped defers requests applied stale abandoned running
//!
//! **Exactly one target.** An interaction step (click, type, submit, toggle, slide, pick,
//! fire, click_at) whose selector matches two or more nodes with the handler fails unless
//! `@n` is given; a step whose selector matches none names the nearest ids, tags, classes
//! and texts. A new failed inline `expect` (`roc_expect_failed`) fails the step.
//!
//! A subscription node is an element whose tag is its kind, with that kind as its one
//! event (`fire task task ""` calls a task node's starter, as the scheduler will).
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;
const roc = @import("roc.zig");
const hosted = @import("hosted.zig");
const devmod = @import("dev.zig");
/// The simulation host and the scheduler (phase 10): `sim`, `advance`, `route`, ... (tasks.zig).
const tasks = @import("tasks.zig");
/// Text selectors, the exactly-one rule, `expect model|requests|counters` (shared with loop.zig).
const checks = @import("checks.zig");
const tree_mod = @import("tree.zig");
const editwire = @import("editwire.zig");
const engine_mod = @import("engine/engine.zig");
const navhost = @import("nav.zig");
const platform = @import("platform.zig");

/// A key with its modifiers, as `shortcut` specs and `key` lines write it (`ctrl+shift+s`).
/// The names are those of `dvui.enums.Key`, which the headless host does not link.
const KeyCombo = struct {
    name: []const u8,
    ctrl: bool = false,
    shift: bool = false,
    alt: bool = false,
    cmd: bool = false,

    const digits = [_][]const u8{ "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine" };
    const names = digits ++ .{
        "a",     "b",      "c",         "d",         "e",      "f",     "g",        "h",      "i",     "j",
        "k",     "l",      "m",         "n",         "o",      "p",     "q",        "r",      "s",     "t",
        "u",     "v",      "w",         "x",         "y",      "z",     "f1",       "f2",     "f3",    "f4",
        "f5",    "f6",     "f7",        "f8",        "f9",     "f10",   "f11",      "f12",    "f13",   "f14",
        "f15",   "f16",    "f17",       "f18",       "f19",    "f20",   "f21",      "f22",    "f23",   "f24",
        "f25",   "enter",  "escape",    "space",     "delete", "home",  "end",      "insert", "up",    "down",
        "left",  "right",  "backspace", "page_up",   "minus",  "equal", "page_down", "comma", "slash", "period",
    };

    fn parse(text: []const u8) ?KeyCombo {
        var combo: KeyCombo = .{ .name = "" };
        var parts = std.mem.splitScalar(u8, text, '+');
        while (parts.next()) |part| {
            const eq = std.mem.eql;
            if (parts.peek() != null) {
                if (eq(u8, part, "mod")) {
                    if (platform.mod_is_command) combo.cmd = true else combo.ctrl = true;
                } else if (eq(u8, part, "ctrl")) combo.ctrl = true else if (eq(u8, part, "shift")) combo.shift = true else if (eq(u8, part, "alt")) combo.alt = true else if (eq(u8, part, "cmd") or eq(u8, part, "meta")) combo.cmd = true else return null;
                continue;
            }
            if (part.len == 1 and std.ascii.isDigit(part[0])) {
                combo.name = digits[part[0] - '0'];
            } else {
                const full = if (eq(u8, part, "esc")) "escape" else if (eq(u8, part, "del")) "delete" else part;
                combo.name = for (names) |n| {
                    if (eq(u8, n, full)) break n;
                } else return null;
            }
        }
        return combo;
    }

    fn isFunctionKey(k: KeyCombo) bool {
        return k.name.len > 1 and k.name[0] == 'f' and std.ascii.isDigit(k.name[1]);
    }

    fn eql(a: KeyCombo, b: KeyCombo) bool {
        return std.mem.eql(u8, a.name, b.name) and a.ctrl == b.ctrl and a.shift == b.shift and a.alt == b.alt and a.cmd == b.cmd;
    }
};


/// Built with DVUI: the root module (`main_dvui.zig`) declares `use_dvui`.
/// Phase 14: only on DVUI's testing backend; the window host (SDL3) runs scripts on the
/// engine alone (its own scripted input is `loop.zig`'s).
pub const use_dvui = if (@hasDecl(@import("root"), "use_dvui")) @import("dvui").backend.kind == .testing else false;
const dvui = if (use_dvui) @import("dvui") else struct {};
const walk = if (use_dvui) @import("walk.zig") else struct {};
const controls = @import("controls.zig");
/// Batch 2B: the color scheme and the scale from the environment.
const windows = if (use_dvui) @import("windows.zig") else struct {};

const Tree = tree_mod.Tree;
const E = engine_mod.Engine(Tree);

/// The tree ops of the events before the current one, whose `tree.ops` an event or a walked
/// step zeroes: the ops applied since the start are `OPS_DONE + tree.ops` (RT1b, the spec
/// driver's `expect-react` kind `writes`). The spec hosts only (`E.Core.COUNTERS`).
pub var OPS_DONE: u64 = 0;
const gpa = std.heap.c_allocator;
const NONE = tree_mod.NONE;

/// A test-only host mutant of the spec hosts (`BOINK_SPEC_MUTANT`, `scripts/spec-driver.sh`) on the
/// engine: `dvui-blur-unsent`, `dvui-maxlength-ignored`, `dvui-focus-ignored` (the walk's: `walk.zig`).
fn specMutant(name: []const u8) bool {
    if (!@hasDecl(@import("root"), "spec_steps")) return false;
    return std.mem.eql(u8, std.mem.span(std.c.getenv("BOINK_SPEC_MUTANT") orelse ""), name);
}

/// At most this many script lines (a bound on the run).
const MAX_STEPS = 10_000;

pub var out: std.ArrayList(u8) = .empty;

pub fn print(comptime fmt: []const u8, args: anytype) void {
    out.print(gpa, fmt, args) catch roc.guard.fatal("out of memory");
}

/// The hole calls of the last step: the walk's (all the frames of the step) under DVUI, else
/// the engine's last dispatch. For the spec driver (`specsteps.zig`) only, so the release
/// hosts do not compile it.
pub fn lastCalls() u32 {
    return if (use_dvui) Dv.walker.calls else E.Core.STAT_CALLS;
}

pub fn flush() void {
    var rest = out.items;
    while (rest.len > 0) {
        const n = sys.write(1, rest.ptr, rest.len);
        if (@as(isize, @bitCast(n)) <= 0) break;
        rest = rest[n..];
    }
    out.clearRetainingCapacity();
}

pub fn readFile(path: []const u8) ?[]u8 {
    const z = gpa.dupeSentinel(u8, path, 0) catch return null;
    defer gpa.free(z);
    const rc = sys.open(z, .{ .ACCMODE = .RDONLY }, 0);
    if (@as(isize, @bitCast(rc)) < 0) return null;
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    var buf: std.ArrayList(u8) = .empty;
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = sys.read(fd, &chunk, chunk.len);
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

const tokens = @import("tokens.zig");
pub const Tokens = tokens.Tokens;
pub const tokenize = tokens.tokenize;

// ---------------------------------------------------------------- the run

pub const Run = struct {
    tree: *Tree,
    line: usize = 0,
    text: []const u8 = "",
    failed: bool = false,
    /// The headless host's color scheme for `media` (`scheme`; null: `BOINK_COLOR_SCHEME`).
    dark: ?bool = null,
    /// `dev MS` ended on SIGTERM (the state saved): the script ends there.
    dev_end: bool = false,
    focus: u32 = NONE,
    events: usize = 0,
    /// `mark`: the nodes (handle, generation) of a selector, for `expect kept`.
    marked: std.ArrayList([2]u32) = .empty,
    /// Task events already compared by `expect task_log`.
    task_seen: usize = 0,
    /// The script's directory (golden files are next to it).
    dir: []const u8 = ".",
    /// `checks`: the check lines the next step must report.
    want_checks: ?[]const u8 = null,
    /// `reports`: the engine report lines (compile.zig `tell`: D8, D15) the next step must give.
    want_reports: ?[]const u8 = null,
    /// `until`: an expectation is tried; a failure only sets `probe_failed`.
    probing: bool = false,
    probe_failed: bool = false,
    /// The step's `@n` was written.
    nth_given: bool = false,
    /// Failed inline expects already reported.
    expects_seen: usize = 0,
    /// Headless, a lazy each's last range event: the anchor node, its generation and the places
    /// (`lazyFires`).
    lazy_heard: std.ArrayList([6]u32) = .empty,

    pub fn fail(r: *Run, comptime fmt: []const u8, args: anytype) void {
        if (r.probing) {
            r.probe_failed = true;
            return;
        }
        if (r.failed) return;
        r.failed = true;
        print("FAIL line {d}: {s}\n  ", .{ r.line, r.text });
        print(fmt, args);
        print("\n", .{});
    }

    /// Nodes matching `sel` (CSS-like, or a text selector: `checks.zig`), in document order.
    fn matches(r: *Run, sel: []const u8) std.ArrayList(u32) {
        var list: std.ArrayList(u32) = .empty;
        checks.select(r.tree, sel, &list);
        return list;
    }

    fn pick(r: *Run, sel: []const u8, nth: usize) ?u32 {
        var list = r.matches(sel);
        defer list.deinit(gpa);
        if (nth >= list.items.len) {
            var nb: [256]u8 = undefined;
            var hint: std.ArrayList(u8) = .empty;
            defer hint.deinit(gpa);
            if (list.items.len == 0) checks.nearest(r.tree, sel, null, &hint);
            r.fail("{d} match(es) for {s}, wanted @{d}{s}", .{ list.items.len, checks.selName(sel, &nb), nth, hint.items });
            return null;
        }
        return list.items[nth];
    }

    /// The nth match of `sel` that has a handler for `event`. Without `@n` there must be
    /// exactly one (improve-C T1: an ambiguous selector fails instead of taking the first).
    fn target(r: *Run, sel: []const u8, nth: usize, event: []const u8) ?u32 {
        switch (checks.target(r.tree, sel, nth, r.nth_given, event)) {
            .node => |h| return h,
            .fail => |m| {
                defer gpa.free(m);
                r.fail("{s}", .{m});
                return null;
            },
        }
    }

    /// A subscription node (as in `TestHost`) is an element with its kind as the tag
    /// and as its one event.
    fn isSub(r: *Run, h: u32) bool {
        return checks.isSub(r.tree, h);
    }

    pub fn fire(r: *Run, h: u32, event: []const u8, data: []const u8) void {
        if (E.Core.COUNTERS) OPS_DONE += r.tree.ops;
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

    /// `key COMBO`, headless (the walk gives the key to DVUI): as `widgets.keySubs`, the
    /// shortcuts that match take the key, else the `on_key_down` subscriptions. A focused text
    /// entry keeps a key with no Ctrl, Alt or Cmd, other than Escape and F1 to F25. Enter
    /// submits the focused node, or its `form`, when it has a `submit` handler.
    fn key(r: *Run, combo: KeyCombo) void {
        const enter = std.mem.eql(u8, combo.name, "enter");
        const modded = combo.ctrl or combo.alt or combo.cmd or combo.isFunctionKey();
        const focus = if (r.focus != NONE and r.tree.node(r.focus).live) r.focus else NONE;
        if (enter and !modded and focus != NONE) {
            const at = r.submitTarget(focus);
            if (r.tree.handlerOf(at, "submit") != null) return r.fire(at, "submit", "");
        }
        const typed = !modded and !std.mem.eql(u8, combo.name, "escape") and focus != NONE and
            tree_mod.isEntry(r.tree.node(focus).kind);
        if (!typed and r.keyFires(combo) > 0) {
            r.events += 1;
            return r.afterStep();
        }
        if (enter and !modded) {
            if (focus == NONE) return r.fail("no focused node", .{});
            return r.fail("the focused node has no submit handler", .{});
        }
        r.afterStep();
    }

    /// Run the key subscriptions that take `combo`, in node order; how many ran.
    fn keyFires(r: *Run, combo: KeyCombo) usize {
        // `text`: what the handler of a shortcut gets, its keys.
        const Hit = struct { node: u32, key: tree_mod.SubKey, text: []const u8 = "" };
        var shortcuts: std.ArrayList(Hit) = .empty;
        defer shortcuts.deinit(gpa);
        var keydowns: std.ArrayList(Hit) = .empty;
        defer keydowns.deinit(gpa);
        var it = r.tree.subs.iterator();
        while (it.next()) |e| {
            const rec = e.value_ptr.*;
            if (rec.task) continue;
            var hit = Hit{ .node = rec.node, .key = e.key_ptr.* };
            if (std.mem.startsWith(u8, rec.arg, "shortcut\n")) {
                hit.text = rec.arg["shortcut\n".len..];
                const spec = KeyCombo.parse(hit.text) orelse continue;
                if (spec.eql(combo)) shortcuts.append(gpa, hit) catch roc.guard.fatal("out of memory");
            } else if (std.mem.startsWith(u8, rec.arg, "keydown\n")) {
                keydowns.append(gpa, hit) catch roc.guard.fatal("out of memory");
            }
        }
        const hits = if (shortcuts.items.len > 0) &shortcuts else &keydowns;
        std.sort.insertion(Hit, hits.items, {}, struct {
            fn lt(_: void, x: Hit, y: Hit) bool {
                return x.node < y.node;
            }
        }.lt);
        // The data of `on_key_down` (`Dvui.key_data`): the name two times and the modifiers.
        const flags = @as(u8, @intFromBool(combo.ctrl)) | @as(u8, @intFromBool(combo.shift)) << 1 |
            @as(u8, @intFromBool(combo.alt)) << 2 | @as(u8, @intFromBool(combo.cmd)) << 3;
        var buf: [64]u8 = undefined;
        const data = std.fmt.bufPrint(&buf, "{s}\t{s}\t{d}", .{ combo.name, combo.name, flags }) catch unreachable;
        var ran: usize = 0;
        for (hits.items) |h| {
            // A handler before may have unmounted this one.
            if (!r.tree.subs.contains(h.key)) continue;
            if (E.fire(h.key.block, h.key.index, if (shortcuts.items.len > 0) h.text else data)) ran += 1;
        }
        return ran;
    }

    /// The node that Enter in `h` submits: `h` with its own handler, else the `form` around it
    /// that has one, else `h` (as the walk's `submitTarget`).
    pub fn submitTarget(r: *Run, h: u32) u32 {
        if (r.tree.handlerOf(h, "submit") != null) return h;
        const f = r.tree.formOf(h);
        return if (f != NONE and r.tree.handlerOf(f, "submit") != null) f else h;
    }

    /// The text that typing `text` into entry `h` leaves: at most its `maxlength` characters.
    pub fn typedText(r: *Run, h: u32, text: []const u8) []const u8 {
        const max = r.tree.node(h).style.max_len;
        if (max == 0 or specMutant("dvui-maxlength-ignored")) return text;
        var i: usize = 0;
        var k: u32 = 0;
        while (i < text.len and k < max) : (k += 1) i += std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
        return text[0..@min(i, text.len)];
    }

    /// `text` typed over the whole `code_editor` `h`, on the engine: its handlers get the edit, as
    /// from editor.zig.
    pub fn typeEditor(r: *Run, h: u32, text: []const u8) void {
        const n = r.tree.node(h);
        const data = editwire.editText(gpa, editwire.diff(n.edit.items, text, text.len)) catch roc.guard.fatal("out of memory");
        defer gpa.free(data);
        n.edit.clearRetainingCapacity();
        n.edit.appendSlice(gpa, text) catch roc.guard.fatal("out of memory");
        for ([_][]const u8{ "input", "edit" }) |event| {
            if (!r.failed and r.tree.node(h).live and r.tree.handlerOf(h, event) != null) r.fire(h, event, data);
        }
    }

    /// The focus moves to `h` on the engine (a focus step, a focus request): `focus` "false" and,
    /// on a text field, `blur` at the old node, then `focus` "true" at `h` (handlers only).
    pub fn moveFocus(r: *Run, h: u32) void {
        if (r.focus == h) return;
        const old = r.focus;
        r.focus = h;
        r.focusEvent(old, "false");
        if (r.failed) return;
        r.blurEvent(old);
        if (r.failed or h == NONE) return;
        r.focusEvent(h, "true");
    }

    /// `focus` with "true" or "false" at node h, when it is live and has its own handler.
    pub fn focusEvent(r: *Run, h: u32, data: []const u8) void {
        const t = r.tree;
        if (h == NONE or !t.node(h).live or t.isLeaving(h) or t.handlerOf(h, "focus") == null) return;
        r.fire(h, "focus", data);
    }

    /// `blur` at a text field that lost the focus, when it is live and has a handler (forms).
    pub fn blurEvent(r: *Run, h: u32) void {
        const t = r.tree;
        if (h == NONE or !t.node(h).live or t.isLeaving(h) or t.handlerOf(h, "blur") == null) return;
        if (!tree_mod.isEntry(t.node(h).kind)) return;
        if (specMutant("dvui-blur-unsent")) return;
        r.fire(h, "blur", "");
    }

    /// A focus request of the last step (`Ctx.focus!`), headless: the walk's `widgets.focusAsk`
    /// moves DVUI's focus; here `Run.focus` moves (`moveFocus`).
    fn focusAsks(r: *Run) void {
        const ask = tasks.takeFocusAsk() orelse return;
        defer tasks.freeFocusAsk(ask);
        if (specMutant("dvui-focus-ignored")) return;
        const h = r.tree.focusTarget(ask.sel, ask.last);
        if (h != NONE) r.moveFocus(h);
    }

    /// The checks after the mount and after every event.
    /// The range event of each lazy each, headless: the places the engine mounts (the host has no
    /// layout, so these are the places in view) and the length, once after the mount and again
    /// when they change, as the walk and the other hosts report them. The handler may write the
    /// model and refresh the lists, so it runs until no event is left (at most 8 rounds).
    fn lazyFires(r: *Run) void {
        var round: usize = 0;
        while (round < 8) : (round += 1) {
            var todo: std.ArrayList([6]u32) = .empty;
            defer todo.deinit(gpa);
            var it = r.tree.lazies.iterator();
            while (it.next()) |e| {
                const z = e.value_ptr.*;
                const n = r.tree.node(e.key_ptr.*);
                if (!n.live or n.gen != z.gen or z.range == NONE) continue;
                const shown = [6]u32{ e.key_ptr.*, z.gen, z.start, z.end, z.len, z.pin };
                var found = false;
                var same = false;
                for (r.lazy_heard.items) |*h| if (h[0] == shown[0]) {
                    found = true;
                    same = std.mem.eql(u32, h, &shown);
                    h.* = shown;
                    break;
                };
                if (!found) r.lazy_heard.append(gpa, shown) catch roc.guard.fatal("out of memory");
                if (!same) todo.append(gpa, shown) catch roc.guard.fatal("out of memory");
            }
            if (todo.items.len == 0) return;
            for (todo.items) |t| {
                const z = r.tree.lazies.get(t[0]) orelse continue;
                var buf: [64]u8 = undefined;
                var n: usize = 0;
                // Numbers by `printInt`: the range event is test code, and `bufPrint` of four
                // numbers is some KB in a release host.
                for ([_]u32{ t[2], t[3], t[4] }) |v| {
                    n += std.fmt.printInt(buf[n..], v, 10, .lower, .{});
                    buf[n] = ' ';
                    n += 1;
                }
                if (t[5] == NONE) {
                    buf[n] = '-';
                    n += 1;
                } else n += std.fmt.printInt(buf[n..], t[5], 10, .lower, .{});
                const data = buf[0..n];
                // The calls of the step stay: the event's calls come on top of them.
                const calls = E.Core.STAT_CALLS;
                _ = E.fire(z.block, z.range, data);
                E.Core.STAT_CALLS += calls;
            }
        }
    }

    /// The `media` subscriptions, headless (the walk has `widgets.mediaSubs`): each gets its
    /// keyword after the mount and on each change (at most 64 turns for one step).
    fn mediaFires(r: *Run) void {
        var n: usize = 0;
        while (n < 64) : (n += 1) {
            const dark = r.dark orelse if (std.c.getenv("BOINK_COLOR_SCHEME")) |v| std.mem.eql(u8, std.mem.span(v), "dark") else false;
            const d = r.tree.mediaDue(dark, r.tree.tween.reduced) orelse break;
            const calls = E.Core.STAT_CALLS;
            _ = E.fire(d.key.block, d.key.index, d.data);
            E.Core.STAT_CALLS += calls;
        }
        if (n > 0) tasks.afterEvent();
    }

    /// The `frame` subscriptions, headless: one frame at the end of each `advance`, at the
    /// simulation clock's time (as the web's test clock). The walk has `widgets.frameSubs`.
    fn frameFires(r: *Run) void {
        var due: std.ArrayList(tree_mod.FrameDue) = .empty;
        defer due.deinit(gpa);
        r.tree.frameDue(gpa, &due);
        if (due.items.len == 0) return;
        var buf: [32]u8 = undefined;
        const data = std.fmt.bufPrint(&buf, "{d}", .{@as(f64, @floatFromInt(tasks.clockNs())) / 1e6}) catch unreachable;
        var calls: u32 = E.Core.STAT_CALLS;
        for (due.items) |d| {
            if (!r.tree.frameLive(d)) continue;
            if (E.fire(d.key.block, d.key.index, data)) calls += E.Core.STAT_CALLS;
        }
        // `expect-calls` counts the frame's handlers, as the walk does.
        E.Core.STAT_CALLS = calls;
        tasks.afterEvent();
    }

    pub fn afterStep(r: *Run) void {
        // Phase 10: run the tasks the step started (no-op without `sim`).
        tasks.afterEvent();
        if (tasks.takeFailure()) |m| r.fail("tasks: {s}", .{m});
        // E8: the headless host's plays on the simulation's clock (the walk ticks each frame).
        if (!use_dvui) r.tree.tweenTick(tasks.clockNs());
        if (!use_dvui) r.lazyFires();
        if (!use_dvui) r.mediaFires();
        if (!use_dvui) r.focusAsks();
        r.inlineExpects();
        r.law();
        var rep: std.ArrayList(u8) = .empty;
        defer rep.deinit(gpa);
        E.takeReport(&rep);
        if (r.want_reports) |want| {
            // A negative test: exactly these report lines, each one or more times (an element
            // that repeats gives its line each time; the host prints a line once).
            r.want_reports = null;
            defer gpa.free(want);
            var same = rep.items.len > 0;
            var got = std.mem.splitScalar(u8, std.mem.trimEnd(u8, rep.items, "\n"), '\n');
            while (got.next()) |l| if (!lineIn(want, l)) {
                same = false;
            };
            var wl = std.mem.splitScalar(u8, want, '\n');
            while (wl.next()) |l| if (l.len > 0 and !lineIn(rep.items, l)) {
                same = false;
            };
            if (!same) r.fail("engine check: expected\n{s}\ngot\n{s}", .{ want, rep.items });
        } else if (rep.items.len > 0) r.fail("engine check: {s}", .{rep.items});
        if (r.want_checks) |want| {
            // A negative test: exactly these check lines (each ends with a newline).
            r.want_checks = null;
            defer gpa.free(want);
            const got = r.tree.checks.items;
            const same = got.len == want.len + 1 and std.mem.eql(u8, got[0..want.len], want) and got[want.len] == '\n';
            if (!same) r.fail("tree check: expected\n{s}\ngot\n{s}", .{ want, got });
            r.tree.checks.clearRetainingCapacity();
        } else if (r.tree.checks.items.len > 0) {
            r.fail("tree check: {s}", .{r.tree.checks.items});
            r.tree.checks.clearRetainingCapacity();
        }
    }

    /// True when `line` is one of the lines of `text`.
    fn lineIn(text: []const u8, line: []const u8) bool {
        var it = std.mem.splitScalar(u8, text, '\n');
        while (it.next()) |l| if (std.mem.eql(u8, l, line)) return true;
        return false;
    }

    /// A failed inline `expect` since the last step fails this one (its message is on stderr).
    fn inlineExpects(r: *Run) void {
        if (roc.expects_failed == r.expects_seen) return;
        const n = roc.expects_failed - r.expects_seen;
        r.expects_seen = roc.expects_failed;
        r.fail("{d} inline expect(s) failed (standard error has the message)", .{n});
    }

    pub fn law(r: *Run) void {
        if (devmod.swapped or E.Core.framePending()) return;
        var dump: std.ArrayList(u8) = .empty;
        defer dump.deinit(gpa);
        r.tree.dump(&dump);
        const want = E.render();
        defer gpa.free(want);
        if (!std.mem.eql(u8, dump.items, want)) r.fail("render law broken\n  tree:   {s}\n  render: {s}", .{ dump.items, want });
    }

    pub fn step(r: *Run, t: *Tokens) void {
        const eq = std.mem.eql;
        // `VERB text "..." ...`: a text selector in place of SEL.
        var sel_buf: std.ArrayList(u8) = .empty;
        defer sel_buf.deinit(gpa);
        var ww: [16][]const u8 = undefined;
        // `dvui STEP`: the step runs in the DVUI walk only (a fact of the layout, which the
        // headless host does not have).
        var line: []const []const u8 = t.items[0..t.n];
        if (line.len > 1 and (eq(u8, line[0], "dvui") or eq(u8, line[0], "headless"))) line = line[1..];
        const w = checks.rewriteText(line, &sel_buf, &ww);
        const cmd = w[0];
        for ([_][]const u8{ "screenshot", "idle", "close", "focus" }) |win| if (eq(u8, cmd, win))
            return r.fail("{s} is a window step: it needs the window build (`zig build dvui-test -Ddvui`), where --boink-test runs such a file in a real window", .{cmd});
        if (eq(u8, cmd, "args")) {
            if (r.line != 1 or w.len != 2) r.fail("args takes one string and goes first", .{});
            return;
        }
        if (eq(u8, cmd, "reports")) {
            if (w.len != 2) return r.fail("usage: reports \"line\\nline\"", .{});
            if (r.want_reports) |old| gpa.free(old);
            r.want_reports = gpa.dupe(u8, w[1]) catch roc.guard.fatal("out of memory");
            return;
        }
        if (eq(u8, cmd, "checks")) {
            if (w.len != 2) return r.fail("usage: checks \"line\\nline\"", .{});
            if (r.want_checks) |old| gpa.free(old);
            r.want_checks = gpa.dupe(u8, w[1]) catch roc.guard.fatal("out of memory");
            return;
        }
        // DV3: the router's history (`nav.zig`): `navigate "URL"` a push of the host's own, `back`
        // and `forward` the window's gestures (Alt+Left, Alt+Right), each heard on the app's
        // `boink.nav` port; `expect location "URL"` the current entry, `expect load "URL"` the
        // last URL that `Router.load!` asked the system to open.
        if (eq(u8, cmd, "navigate") or eq(u8, cmd, "back") or eq(u8, cmd, "forward")) {
            const push = eq(u8, cmd, "navigate");
            if (w.len != @as(usize, if (push) 2 else 1)) return r.fail("usage: navigate \"URL\" | back | forward", .{});
            if (push) E.navPush(w[1]) else _ = E.navGo(navhost.keyGesture(true, false, if (eq(u8, cmd, "back")) .left else .right) orelse 0);
            r.events += 1;
            return r.afterStep();
        }
        if (use_dvui and Dv.step(r, w, t.nth)) return;
        if (eq(u8, cmd, "click") or eq(u8, cmd, "submit")) {
            if (w.len != 2) return r.fail("usage: {s} SEL [@n]", .{cmd});
            const h = r.target(w[1], t.nth, cmd) orelse return;
            if (eq(u8, cmd, "click")) r.focus = h;
            return r.fire(h, cmd, "");
        }
        if (eq(u8, cmd, "type")) {
            if (w.len != 3) return r.fail("usage: type SEL \"text\" [@n]", .{});
            const h = r.target(w[1], t.nth, "input") orelse return;
            // The entry's own buffer (what DVUI edits) takes the text first, cut at `maxlength`.
            const typed = r.typedText(h, w[2]);
            const n = r.tree.node(h);
            n.edit.clearRetainingCapacity();
            n.edit.appendSlice(gpa, typed) catch roc.guard.fatal("out of memory");
            r.focus = h;
            return r.fire(h, "input", typed);
        }
        if (eq(u8, cmd, "key")) {
            if (w.len != 2) return r.fail("usage: key NAME", .{});
            const combo = KeyCombo.parse(w[1]) orelse return r.fail("unknown key {s}", .{w[1]});
            return r.key(combo);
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
        if (!use_dvui and eq(u8, cmd, "motion")) {
            // E8: the player's reduced motion (DVUI: widgets 3's, which the walk gives it).
            if (w.len != 2 or !(eq(u8, w[1], "reduce") or eq(u8, w[1], "full") or eq(u8, w[1], "no-preference"))) return r.fail("usage: motion reduce|full", .{});
            r.tree.tween.reduced = eq(u8, w[1], "reduce");
            return r.afterStep();
        }
        if (!use_dvui and eq(u8, cmd, "scheme")) {
            if (w.len != 2 or !(eq(u8, w[1], "light") or eq(u8, w[1], "dark"))) return r.fail("usage: scheme light|dark", .{});
            r.dark = eq(u8, w[1], "dark");
            return r.afterStep();
        }
        if (eq(u8, cmd, "until")) return r.until(w, t.nth);
        if (eq(u8, cmd, "dev")) return r.devLoop(w);
        if (eq(u8, cmd, "dev_error")) return r.devError(w);
        if (eq(u8, cmd, "monkey")) return r.monkey(w);
        // `expect-calls` after an `advance` counts that advance's handlers only (as the walk).
        if (!use_dvui and eq(u8, cmd, "advance")) E.Core.STAT_CALLS = 0;
        if (tasks.command(r.tree, w)) {
            if (!use_dvui and eq(u8, cmd, "advance")) r.frameFires();
            return r.afterStep();
        }
        if (eq(u8, cmd, "expect")) return r.expect(w[1..], t.nth);
        r.fail("unknown command {s}", .{cmd});
    }

    /// `monkey SEED STEPS [MS]` (batch 3C, improve-C 1.6): STEPS random events from a
    /// seeded generator. Each picks a live element with a `click`, `input`, `change` or
    /// `submit` handler and fires it with random data (text of 0 to 8 characters,
    /// true/false, a number 0 to 100); in the simulation the clock then moves 0 to MS ms
    /// (default 300). After every event the usual checks run (the law, the engine and tree
    /// checks, inline expects, task failures): the first failure stops it and names the
    /// step and the event, so `monkey SEED N` with a smaller N replays up to it. Each
    /// event prints one `  monkey N: EVENT TAG#ID "DATA"` line.
    fn monkey(r: *Run, w: []const []const u8) void {
        if (w.len != 3 and w.len != 4) return r.fail("usage: monkey SEED STEPS [MS]", .{});
        const seed = std.fmt.parseInt(u64, w[1], 10) catch return r.fail("monkey: SEED is a number", .{});
        const n = std.fmt.parseInt(u32, w[2], 10) catch return r.fail("monkey: STEPS is a number", .{});
        if (n > 10_000) return r.fail("monkey: at most 10000 steps", .{});
        const max_ms = if (w.len == 4) std.fmt.parseInt(u64, w[3], 10) catch return r.fail("monkey: MS is a number", .{}) else 300;
        var prng = std.Random.DefaultPrng.init(seed);
        const rnd = prng.random();
        const Cand = struct { h: u32, ev: []const u8 };
        var cands: std.ArrayList(Cand) = .empty;
        defer cands.deinit(gpa);
        var data: std.ArrayList(u8) = .empty;
        defer data.deinit(gpa);
        const alphabet = "abc xyz019-";
        var k: u32 = 0;
        while (k < n) : (k += 1) {
            cands.clearRetainingCapacity();
            for (r.tree.nodes.items, 0..) |*nd, h| {
                if (!nd.live or nd.pkind != .element) continue;
                for (nd.handlers.items) |hd| {
                    for ([_][]const u8{ "click", "input", "change", "submit" }) |ev| if (std.mem.eql(u8, hd.event, ev)) {
                        cands.append(gpa, .{ .h = @intCast(h), .ev = ev }) catch roc.guard.fatal("out of memory");
                    };
                }
            }
            if (cands.items.len == 0) {
                print("  monkey {d}: no element with a handler left\n", .{k});
                return;
            }
            const c = cands.items[rnd.uintLessThan(usize, cands.items.len)];
            data.clearRetainingCapacity();
            if (std.mem.eql(u8, c.ev, "input")) {
                const len = rnd.uintAtMost(usize, 8);
                for (0..len) |_| data.append(gpa, alphabet[rnd.uintLessThan(usize, alphabet.len)]) catch roc.guard.fatal("out of memory");
                const nd = r.tree.node(c.h);
                nd.edit.clearRetainingCapacity();
                nd.edit.appendSlice(gpa, data.items) catch roc.guard.fatal("out of memory");
            } else if (std.mem.eql(u8, c.ev, "change")) {
                if (r.tree.node(c.h).kind == .slider or rnd.boolean()) data.print(gpa, "{d}", .{rnd.uintAtMost(u32, 100)}) catch roc.guard.fatal("out of memory") else data.appendSlice(gpa, if (r.tree.node(c.h).flags.checked) "false" else "true") catch roc.guard.fatal("out of memory");
            }
            const id = r.tree.attrOf(c.h, "id") orelse "";
            print("  monkey {d}: {s} {s}{s}{s} \"{s}\"\n", .{ k, c.ev, r.tree.tagOf(c.h), if (id.len > 0) "#" else "", id, data.items });
            r.fire(c.h, c.ev, data.items);
            if (r.failed) {
                print("  (monkey {s} {d}: failed at step {d})\n", .{ w[1], n, k });
                return;
            }
            if (tasks.mode == .sim and max_ms > 0) {
                var buf: [24]u8 = undefined;
                const ms_txt = std.fmt.bufPrint(&buf, "{d}", .{rnd.uintAtMost(u64, max_ms)}) catch "0";
                _ = tasks.command(r.tree, &.{ "advance", ms_txt });
                r.afterStep();
                if (r.failed) {
                    print("  (monkey {s} {d}: failed after step {d})\n", .{ w[1], n, k });
                    return;
                }
            }
        }
    }

    /// `dev MS`: the poll of the window host's loop, headless (dev.zig).
    fn devLoop(r: *Run, w: []const []const u8) void {
        if (w.len != 2) return r.fail("usage: dev MS", .{});
        const ms = std.fmt.parseInt(u64, w[1], 10) catch return r.fail("usage: dev MS", .{});
        {
            var dump: std.ArrayList(u8) = .empty;
            defer dump.deinit(gpa);
            r.tree.dump(&dump);
            print("dev start\n{s}\n", .{dump.items});
        }
        flush();
        var t: u64 = 0;
        while (t < ms) : (t += 25) {
            if (E.Core.COUNTERS) E.Core.devBigEach();
            switch (devmod.poll(&E.devSwap)) {
                1 => {
                    var dump: std.ArrayList(u8) = .empty;
                    defer dump.deinit(gpa);
                    r.tree.dump(&dump);
                    print("dev swap\n{s}\n", .{dump.items});
                    r.afterStep();
                    flush();
                },
                3 => if (use_dvui) Dv.redraw(r),
                2 => {
                    // No window here: the place read at the start, else the window node's size.
                    if (devmod.window_place == null) {
                        const m = firstWindowSize(r.tree);
                        devmod.window_place = .{ .w = @intFromFloat(m[0]), .h = @intFromFloat(m[1]) };
                    }
                    devmod.save(E.Core.MODEL);
                    print("dev end\n", .{});
                    r.dev_end = true;
                    return;
                },
                else => {},
            }
            os.sleepNs(25 * std.time.ns_per_ms);
        }
    }

    fn firstWindowSize(t: *Tree) [2]f32 {
        var c = t.node(0).first;
        while (c != NONE) : (c = t.node(c).next) if (t.node(c).kind == .window) return t.node(c).style.size orelse break;
        return .{ 640, 480 };
    }

    /// `dev_error "TEXT"`: write `dev-error` next to the state file, as boink does ("" empties it).
    fn devError(r: *Run, w: []const []const u8) void {
        if (w.len != 2) return r.fail("usage: dev_error \"text\"", .{});
        const state = std.mem.span(std.c.getenv("BOINK_DEV_STATE") orelse return r.fail("dev_error needs BOINK_DEV_STATE", .{}));
        const path = std.fmt.allocPrintSentinel(gpa, "{s}/dev-error", .{std.fs.path.dirname(state) orelse "."}, 0) catch roc.guard.fatal("out of memory");
        defer gpa.free(path);
        const rc = sys.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, 0o644);
        if (sys.errno(rc) != .SUCCESS) return r.fail("dev_error: cannot write {s}", .{path});
        const fd: i32 = @intCast(rc);
        defer _ = sys.close(fd);
        if (w[1].len > 0 and sys.write(fd, w[1].ptr, w[1].len) != w[1].len) r.fail("dev_error: short write", .{});
    }

    /// `expect overlay "TEXT"` (the report or the notice has TEXT) or `expect overlay none`; on
    /// the DVUI walk the overlay window must also be drawn, or not.
    fn expectOverlay(r: *Run, want: []const u8) void {
        const none = std.mem.eql(u8, want, "none");
        const shown = devmod.report.len > 0 or devmod.notice.len > 0;
        if (none and shown) return r.fail("overlay: expected none, got \"{s}\" \"{s}\"", .{ devmod.report, devmod.notice });
        if (!none and std.mem.find(u8, devmod.report, want) == null and std.mem.find(u8, devmod.notice, want) == null)
            return r.fail("overlay: expected \"{s}\", got \"{s}\" \"{s}\"", .{ want, devmod.report, devmod.notice });
        if (use_dvui) if (Dv.overlayDrawn() == none) r.fail("overlay: the window is {s}", .{if (none) "still drawn" else "not drawn"});
    }

    /// `until MS expect ...` (real host): run the loop until the expectation holds,
    /// trying it every 10 ms; after MS ms of wall time it fails as `expect` would.
    fn until(r: *Run, w: []const []const u8, nth: usize) void {
        if (w.len < 3 or !std.mem.eql(u8, w[2], "expect")) return r.fail("usage: until MS expect ...", .{});
        const n = std.fmt.parseInt(u64, w[1], 10) catch return r.fail("usage: until MS expect ...", .{});
        if (tasks.mode != .real) return r.fail("until needs `real` first", .{});
        const deadline = roc.sched.now() + n * std.time.ns_per_ms;
        while (true) {
            // `expect running N` and `expect abandoned N` are the task layer's.
            const holds = if (tasks.probe(w[3..])) |h| h else blk: {
                r.probing = true;
                r.probe_failed = false;
                r.expect(w[3..], nth);
                r.probing = false;
                break :blk !r.probe_failed;
            };
            if (holds) break;
            if (roc.sched.now() >= deadline) {
                if (tasks.probe(w[3..]) != null) _ = tasks.command(r.tree, w[2..]) else r.expect(w[3..], nth);
                break;
            }
            tasks.runFor(10 * std.time.ns_per_ms);
            if (tasks.takeFailure()) |m| return r.fail("tasks: {s}", .{m});
        }
        r.afterStep();
    }

    /// `expect tween SEL "name=value ..."` (E8): the values node SEL is drawn with now.
    fn expectTween(r: *Run, sel: []const u8, want: []const u8, nth: usize) void {
        const h = r.pick(sel, nth) orelse return;
        const v = r.tree.tweenAt(h) orelse tree_mod.tween.Values{};
        var it = std.mem.tokenizeScalar(u8, want, ' ');
        while (it.next()) |kv| {
            const e = std.mem.indexOfScalar(u8, kv, '=') orelse return r.fail("expect tween: \"{s}\" is not name=value", .{kv});
            const x = std.fmt.parseFloat(f32, kv[e + 1 ..]) catch return r.fail("expect tween: \"{s}\" is not a number", .{kv});
            const got: f32 = inline for (.{ "alpha", "dx", "dy", "height", "width" }) |f| {
                if (std.mem.eql(u8, kv[0..e], f)) break @field(v, f);
            } else return r.fail("expect tween: no value {s} (alpha dx dy height width)", .{kv[0..e]});
            if (@abs(got - x) > 0.001) {
                var b: [5][24]u8 = undefined;
                return r.fail("tween of {s}: expected {s}, got alpha={s} dx={s} dy={s} height={s} width={s}", .{ sel, want, milli(&b[0], v.alpha), milli(&b[1], v.dx), milli(&b[2], v.dy), milli(&b[3], v.height), milli(&b[4], v.width) });
            }
        }
    }

    /// `x` with 3 decimals by integer formatting: float formatting would add about 15 KB of
    /// code and tables to the headless host, which formats no float otherwise.
    fn milli(buf: *[24]u8, x: f32) []const u8 {
        const m: i64 = @intFromFloat(@round(std.math.clamp(x, -1e9, 1e9) * 1000));
        const a = @abs(m);
        return std.fmt.bufPrint(buf, "{s}{d}.{d:0>3}", .{ if (m < 0) "-" else "", a / 1000, a % 1000 }) catch "?";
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
        if (eq(u8, what, "overlay") and w.len == 2) return r.expectOverlay(w[1]);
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
        if ((eq(u8, what, "location") or eq(u8, what, "load")) and w.len == 2) {
            const got = if (eq(u8, what, "location")) navhost.core.current() else navhost.lastLoad() orelse "";
            if (!eq(u8, got, w[1])) r.fail("{s}: got \"{s}\"", .{ what, got });
            return;
        }
        if (eq(u8, what, "count") and w.len == 3) {
            var list = r.matches(w[1]);
            defer list.deinit(gpa);
            return r.expectNum("count", w[2], list.items.len);
        }
        if (E.Core.COUNTERS and eq(u8, what, "big_each") and w.len == 2) {
            // WG: the dev poll's scan (`devBigEach`), then the eaches that were heard.
            E.Core.devBigEach();
            return r.expectNum("eaches heard as too big", w[1], E.Core.BIG_SEEN.items.len);
        }
        if (eq(u8, what, "calls") and w.len == 2) {
            r.expectNum("hole calls of the last step", w[1], if (use_dvui) Dv.walker.calls else E.Core.STAT_CALLS);
            if (Rt1.on and !r.failed and !r.probing) Rt1.check(r, w[1]);
            return;
        }
        if (eq(u8, what, "tween") and w.len == 3) return r.expectTween(w[1], w[2], nth);
        if (eq(u8, what, "leaving") and w.len == 2) return r.expectNum("leaving nodes", w[1], r.tree.leavingCount());
        if (!use_dvui and eq(u8, what, "transitions") and w.len == 2) return r.expectNum("tween plays", w[1], r.tree.tween.running());
        if (use_dvui and Dv.expect(r, w, nth)) return;
        if (eq(u8, what, "started") and w.len == 2) return r.expectNum("tasks started", w[1], hosted.started.items.len);
        if (eq(u8, what, "blocks") and w.len == 2) return r.expectNum("live blocks", w[1], E.liveBlocks());
        if (eq(u8, what, "html") and w.len == 2) {
            var dump: std.ArrayList(u8) = .empty;
            defer dump.deinit(gpa);
            r.tree.dump(&dump);
            if (!eq(u8, dump.items, w[1])) r.fail("html:\n  expected {s}\n  got      {s}", .{ w[1], dump.items });
            return;
        }
        {
            var msg: std.ArrayList(u8) = .empty;
            defer msg.deinit(gpa);
            if (checks.expect(w, &msg)) |holds| {
                if (!holds) r.fail("{s}", .{msg.items});
                return;
            }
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
                if (!r.probing) {
                    for (list.items) |a| print("  \"{s}\"", .{a});
                    print("\n", .{});
                }
            }
            return;
        }
        r.fail("unknown expect", .{});
    }
};

/// Run script `path` on the linked app. Exit code 0 when every step passed and no
/// Roc allocation is live at the end.
const host_main = @import("main.zig");

/// Phase 13: after a `real` script the IO threads (HTTP pool, stdio, WebSocket IO threads)
/// have ended and the fds are those of the start (pool threads end a little after their
/// pool's deinit: up to 3 s).
pub fn exitIoCheck(r: *Run, fds0: usize) void {
    var threads = host_main.threadsNow();
    var fds = host_main.fdsNow();
    var waited: usize = 0;
    while ((threads > 1 or fds != fds0) and waited < 300) : (waited += 1) {
        os.sleepNs(10 * std.time.ns_per_ms);
        threads = host_main.threadsNow();
        fds = host_main.fdsNow();
    }
    std.debug.print("[host] exit check: threads {d}, fds {d} (start {d})\n", .{ threads, fds, fds0 });
    if (threads != 1 or fds != fds0) r.fail("IO threads or fds left at exit: threads {d}, fds {d} (start {d})", .{ threads, fds, fds0 });
}

/// `--boink-monkey SEED STEPS` (the runner sets it in each run's process).
pub var monkey_after: ?[2]u64 = null;

pub fn run(path: []const u8) u8 {
    defer flush();
    const src = readFile(path) orelse {
        print("cannot read {s}\n", .{path});
        return 2;
    };
    defer gpa.free(src);
    var tree = Tree.init(gpa) catch roc.guard.fatal("out of memory");
    var r = Run{ .tree = &tree, .dir = std.fs.path.dirname(path) orelse "." };
    // Phase 13: a `real` script must give back its IO threads and fds.
    const fds0 = host_main.fdsNow();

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
    if (use_dvui) Dv.open(&r);
    r.afterStep();
    print("mount: {d} hole calls, {d} tree ops, {d} blocks, {d} nodes\n", .{ E.Core.STAT_CALLS, tree.ops, E.liveBlocks(), tree.liveCount() });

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
        if (t.n > 1 and ((!use_dvui and std.mem.eql(u8, t.items[0], "dvui")) or (use_dvui and std.mem.eql(u8, t.items[0], "headless")))) {
            print("skip {d}: {s}\n", .{ n, r.text });
            continue;
        }
        const events = r.events;
        r.nth_given = t.given;
        if (Rt1.on) Rt1.step(t.items[0]);
        r.step(&t);
        if (r.failed) break;
        if (r.dev_end) {
            print("ok {d}: {s}\n", .{ n, r.text });
            break;
        }
        const calls = if (use_dvui) Dv.walker.calls else E.Core.STAT_CALLS;
        if (r.events > events) print("ok {d}: {s} ({d} hole calls, {d} tree ops)\n", .{ n, r.text, calls, tree.ops }) else print("ok {d}: {s}\n", .{ n, r.text });
        tasks.takeTrace(&out);
        // Each step's lines go out at once: a crash or a kill (the runner's time limit)
        // keeps what ran.
        flush();
    }
    // `--boink-monkey SEED STEPS` (batch 3C): random events after the script's own steps.
    if (monkey_after) |m| if (!r.failed) {
        var sb: [24]u8 = undefined;
        var nb: [24]u8 = undefined;
        const ws = [_][]const u8{ "monkey", std.fmt.bufPrint(&sb, "{d}", .{m[0]}) catch "0", std.fmt.bufPrint(&nb, "{d}", .{m[1]}) catch "0" };
        r.line = n + 1;
        r.text = "(--boink-monkey)";
        r.monkey(&ws);
        if (!r.failed) print("ok {d}: monkey {s} {s}\n", .{ n + 1, ws[1], ws[2] });
        tasks.takeTrace(&out);
        flush();
    };

    if (Rt1.on) Rt1.done();
    const events = r.events;
    r.marked.deinit(gpa);
    r.lazy_heard.deinit(gpa);
    if (r.want_checks) |want| {
        r.fail("checks armed but no step followed", .{});
        gpa.free(want);
    }
    if (r.want_reports) |want| {
        r.fail("reports armed but no step followed", .{});
        gpa.free(want);
    }
    if (!tasks.shutdown()) r.fail("tasks left at exit", .{});
    tasks.takeTrace(&out);
    // Phase 11 (R14): abandoned tasks leak what their dead frames held.
    const abandoned = tasks.abandoned();
    const was_real = tasks.mode == .real;
    E.deinit();
    tasks.deinit();
    if (was_real) exitIoCheck(&r, fds0);
    if (use_dvui) Dv.close(&r);
    hosted.dropStarted();
    const tree_live = tree.liveCount();
    tree.deinit();
    if (abandoned > 0) {
        // The leak differs between builds: on stderr, out of the golden output.
        std.debug.print("[host] live {d} at exit, leaked by {d} abandoned task(s)\n", .{ roc.live.load(.monotonic), abandoned });
        out.print(gpa, "{s}: {d} events, law after each; live (the leak of {d} abandoned task(s) allowed), tree nodes left {d}\n", .{ if (r.failed) "FAILED" else "passed", events, abandoned, tree_live }) catch {};
        if (r.failed) return 1;
        return if (tree_live == 0) 0 else 1;
    }
    out.print(gpa, "{s}: {d} events, law after each; live {d}, tree nodes left {d}\n", .{ if (r.failed) "FAILED" else "passed", events, roc.live.load(.monotonic), tree_live }) catch {};
    if (r.failed) return 1;
    return if ((roc.live.load(.monotonic) == 0 or roc.jobs.leaks() > 0) and tree_live == 0) 0 else 1;
}

// ---------------------------------------------------------------- RT1a: the counters against `expect calls`

/// The cross-check of the engine's reactivity counters (RT1a, `E.Core.COUNTERS`; on in the
/// spec hosts, which `zig build dvui-tpl` links) against `expect calls N` (STAT_CALLS, the
/// last update), on the engine driver. The window of a count is the RT1 checkpoint's: all
/// the work since the start of the last action step (rt1.md 3.1). At each `expect calls N`:
/// the calls since the start of the last update equal STAT_CALLS; the hole buckets of the
/// window add up to its calls (a call site that counts no bucket fails here); and a window
/// with one update (or the mount) has exactly N calls. A window with several updates (a
/// settle after the click) is listed with both numbers (RT1e moves them). Lines on stderr,
/// out of the script's output.
const Rt1 = struct {
    const on = E.Core.COUNTERS and !use_dvui;
    var base: E.Core.Counts = .{};
    var snap: []u64 = &.{};
    var mount: bool = true;
    var checked: usize = 0;
    var several: usize = 0;

    /// Before a script line: an action step starts a new window.
    fn step(word: []const u8) void {
        const eq = std.mem.eql;
        if (eq(u8, word, "expect") or eq(u8, word, "mark") or eq(u8, word, "checks") or eq(u8, word, "reports")) return;
        base = E.Core.counts();
        gpa.free(snap);
        snap = E.Core.snapshot();
        mount = false;
    }

    fn check(r: *Run, word: []const u8) void {
        const want = std.fmt.parseInt(u64, word, 10) catch return;
        const c = E.Core.counts();
        const win = c.calls - base.calls;
        const ups = c.updates - base.updates;
        const last = c.calls - E.Core.LAST.calls;
        var lines: std.ArrayList(u8) = .empty;
        defer lines.deinit(gpa);
        E.Core.holeCounts(snap, &lines);
        var sum: u64 = 0;
        var it = std.mem.splitScalar(u8, lines.items, '\n');
        while (it.next()) |l| if (std.mem.indexOfScalar(u8, l, '\t')) |tab| {
            sum += std.fmt.parseInt(u64, l[tab + 1 ..], 10) catch 0;
        };
        checked += 1;
        for (lines.items) |*ch| if (ch.* == '\n') {
            ch.* = ';';
        } else if (ch.* == '\t') {
            ch.* = ' ';
        };
        std.debug.print("[rt1a] {s} line {d}: expect calls {d}; window {d} over {d} update(s); buckets: {s}\n", .{ r.dir, r.line, want, win, ups, lines.items });
        if (last != E.Core.STAT_CALLS) return r.fail("rt1a: the counters give {d} calls since the last update, STAT_CALLS {d}", .{ last, E.Core.STAT_CALLS });
        if (sum != win) return r.fail("rt1a: the hole buckets add up to {d}, the window has {d} calls", .{ sum, win });
        if (ups > 1) {
            several += 1;
            return;
        }
        if ((ups == 1 or mount) and win != want) r.fail("rt1a: the window has {d} calls, expect calls {d}", .{ win, want });
    }

    fn done() void {
        std.debug.print("[rt1a] {d} expect calls checked against the counters, {d} with several updates in the window\n", .{ checked, several });
        gpa.free(snap);
        snap = &.{};
    }
};

// ---------------------------------------------------------------- the DVUI driver (phase 8)

/// The script driver on DVUI's testing backend: no window, no GPU; real widgets get
/// synthetic pointer, text and key events (DESIGN.md 8.1, "Headless UI"). Public for the
/// spec driver on the walk (`Dv.spec`, `specsteps.zig`).
pub const Dv = if (!use_dvui) struct {
    const walker = struct {
        const calls: u32 = 0;
    };
    fn open(_: *Run) void {}
    fn close(_: *Run) void {}
    fn step(_: *Run, _: []const []const u8, _: usize) bool {
        return false;
    }
    fn expect(_: *Run, _: []const []const u8, _: usize) bool {
        return false;
    }
    fn redraw(_: *Run) void {}
    fn overlayDrawn() bool {
        return false;
    }
} else struct {
    var walker: walk.Walker = undefined;
    var backend: dvui.backend = undefined;
    var window: dvui.Window = undefined;
    var threaded: std.Io.Threaded = undefined;
    var opened = false;
    /// The DVUI window size when the first window node has no `size`.
    const default_size: dvui.Size = .{ .w = 640, .h = 480 };

    /// One frame: the walk, then the records it queued (DESIGN.md 5.4 steps 4 and 5).
    fn frame() anyerror!dvui.App.Result {
        walker.walk();
        if (walker.dispatchQueued(E) > 0) dvui.refresh(null, @src(), null);
        return .ok;
    }

    fn settle(r: *Run) void {
        dvui.testing.settle(frame) catch |err| r.fail("DVUI did not settle: {s}", .{@errorName(err)});
    }

    /// Dev mode changed the overlay: draw frames until DVUI is at rest.
    fn redraw(r: *Run) void {
        dvui.refresh(&window, @src(), null);
        settle(r);
    }

    fn overlayDrawn() bool {
        const td = window.tags.get("boink-dev-overlay") orelse return false;
        return td.visible;
    }

    /// E8: a step other than `advance`, `frames` and `bench` takes no time for the tween
    /// plays: through all its frames (a pointer move, a press, the settle, as many as the
    /// layout needs) the walker's tween clock holds at the time of the last frame before
    /// the step, as headless, where a step is an instant of the simulation's clock. After
    /// it, the offset makes the next frame 100 ms later for the plays (as `dvui.testing.step`
    /// puts each frame 100 ms after the one before).
    fn holdBegin() void {
        walker.tween_hold = walker.tree.tween.now;
    }

    fn holdEnd() void {
        const hold = walker.tween_hold orelse return;
        walker.tween_hold = null;
        walker.tween_offset = @as(i64, @intCast(dvui.frameTimeNS())) - hold - 100 * std.time.ns_per_ms;
    }

    /// Init the testing backend and DVUI's window at the size of the first window node,
    /// then run frames until the mounted tree is laid out.
    fn open(r: *Run) void {
        var size = default_size;
        var c = r.tree.node(0).first;
        while (c != NONE) : (c = r.tree.node(c).next) {
            if (r.tree.node(c).kind != .window) continue;
            if (r.tree.node(c).style.size) |sz| size = .{ .w = sz[0], .h = sz[1] };
            break;
        }
        threaded = .init_single_threaded;
        dvui.io = threaded.io();
        // `BOINK_SCALE=2`: a HiDPI run (2x physical pixels; rect goldens are divided by it).
        const scale = windows.scaleFromEnv();
        backend = dvui.backend.init(.{ .allocator = gpa, .size = .cast(size), .size_pixels = size.scale(scale, dvui.Size.Physical) });
        window = dvui.Window.init(@src(), gpa, backend.backend(), .{ .color_scheme = .light, .keybinds = .windows }) catch roc.guard.fatal("DVUI window init failed");
        window.begin(0) catch roc.guard.fatal("DVUI begin failed");
        walker = walk.Walker.init(gpa, r.tree);
        walker.track = true;
        walker.dark = windows.schemeFromEnv();
        opened = true;
        settle(r);
        clean(r);
        print("dvui: {d}x{d}, {d} frames to settle, {d} nodes walked\n", .{ size.w, size.h, walker.stats.frames, walker.stats.walked });
    }

    /// After the engine unmounted everything: one more frame walks the empty tree, then
    /// DVUI is torn down.
    fn close(r: *Run) void {
        if (!opened) return;
        settle(r);
        print("dvui: {d} frames, {d} nodes walked, {d} records run, {d} dropped (block gone), {d} dropped (disabled), {d} splices\n", .{
            walker.stats.frames, walker.stats.walked, walker.stats.dispatched, walker.stats.dropped, walker.stats.disabled, walker.stats.splices,
        });
        // CSS M1: the cascade's work (timing on stderr: it differs between runs).
        if (walker.styler.on) {
            const cs = walker.styler.stats;
            print("css: {d} restyles, {d} cascades, {d} shared, {d} selector tests\n", .{ cs.restyles, cs.cascades, cs.shared, cs.tests });
            std.debug.print("css: {d:.3} ms in the cascade\n", .{@as(f64, @floatFromInt(cs.ns)) / 1e6});
        }
        // CSS M3: the Taffy layout's work (on stderr: timing).
        if (walk.place.stats(&walker)) |ls| std.debug.print("layout: {d} runs, {d} nodes laid out, {d} measures, {d:.3} ms in all, {d:.1} us per run, {d:.1} us at most in a frame\n", .{
            ls.runs, ls.nodes, ls.measures, @as(f64, @floatFromInt(ls.ns)) / 1e6, @as(f64, @floatFromInt(ls.ns)) / 1e3 / @as(f64, @floatFromInt(@max(ls.runs, 1))), @as(f64, @floatFromInt(ls.frame_max_ns)) / 1e3,
        });
        freeSnap();
        _ = window.end(.{}) catch {};
        window.deinit();
        backend.deinit();
        walker.deinit();
        threaded.deinit();
        opened = false;
    }

    // ---------------------------------------------- goldens (phase 9)

    /// Style facts of each walked node at the start of the step (`expect restyled`).
    var snap: std.AutoHashMapUnmanaged(u32, []u8) = .empty;

    fn freeSnap() void {
        var it = snap.valueIterator();
        while (it.next()) |v| gpa.free(v.*);
        snap.clearRetainingCapacity();
        snap.deinit(gpa);
        snap = .empty;
    }

    fn snapshot() void {
        var it = snap.valueIterator();
        while (it.next()) |v| gpa.free(v.*);
        snap.clearRetainingCapacity();
        var s = walker.seen.iterator();
        while (s.next()) |e| {
            var f: std.ArrayList(u8) = .empty;
            facts(e.value_ptr.*, &f);
            snap.put(gpa, e.key_ptr.*, f.toOwnedSlice(gpa) catch roc.guard.fatal("out of memory")) catch roc.guard.fatal("out of memory");
        }
    }

    fn hex(c: dvui.Color, o: *std.ArrayList(u8)) void {
        o.print(gpa, "#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b, c.a }) catch roc.guard.fatal("out of memory");
    }

    fn put(o: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) void {
        o.print(gpa, fmt, args) catch roc.guard.fatal("out of memory");
    }

    /// The explicit style of a widget as DVUI got it (`Options`, after the widget's
    /// defaults): fill (when drawn), text color, border, radius, padding, font,
    /// shadow, and the alpha in effect. Theme fallbacks are not facts of the node.
    fn facts(seen: walk.Seen, o: *std.ArrayList(u8)) void {
        const op = &seen.wd.options;
        if (op.background orelse false) if (op.color_fill) |c| {
            put(o, " bg=", .{});
            hex(c.toColor(), o);
        };
        if (op.color_text) |c| {
            put(o, " fg=", .{});
            hex(c.toColor(), o);
        }
        const b = op.borderGet();
        if (b.x != 0 or b.y != 0 or b.w != 0 or b.h != 0) {
            put(o, " border={d}", .{b.x});
            if (op.color_border) |c| {
                put(o, ":", .{});
                hex(c.toColor(), o);
            }
        }
        if (op.corners) |cr| if (cr.tl.radius() > 0) put(o, " radius={d}", .{cr.tl.radius()});
        const p = op.paddingGet();
        if (p.x != 0 or p.y != 0 or p.w != 0 or p.h != 0) put(o, " pad={d},{d},{d},{d}", .{ p.x, p.y, p.w, p.h });
        if (op.font) |f| put(o, " font={s}/{d}/{s}/{s}", .{ f.familyName(), f.size, @tagName(f.weight), @tagName(f.style) });
        if (op.box_shadow) |sh| {
            put(o, " shadow={d},{d},{d}:", .{ sh.offset.x, sh.offset.y, sh.fade });
            hex(sh.color, o);
        }
        if (seen.alpha < 1) put(o, " alpha={d:.2}", .{seen.alpha});
        if (seen.text_align != 0) put(o, " text_align={d}", .{seen.text_align});
    }

    fn themeLine(o: *std.ArrayList(u8)) void {
        const th = dvui.themeGet();
        put(o, "theme dark={} fill=", .{th.dark});
        hex(th.fill, o);
        put(o, " text=", .{});
        hex(th.text, o);
        put(o, " border=", .{});
        hex(th.border, o);
        put(o, " focus=", .{});
        hex(th.focus, o);
        inline for (.{ "control", "highlight", "err" }) |f| {
            put(o, " " ++ f ++ "=", .{});
            if (@field(th, f).fill) |c| hex(c, o) else put(o, "-", .{});
        }
        put(o, " control_text=", .{});
        if (th.control.text) |c| hex(c, o) else put(o, "-", .{});
        put(o, "\n", .{});
    }

    /// One line per walked node in document order: its border rect, or its facts.
    fn dumpNodes(r: *Run, h: u32, o: *std.ArrayList(u8), what: enum { rects, styles }) void {
        if (walker.seen.get(h)) |seen| {
            const nd = r.tree.node(h);
            if (nd.kind == .text) {
                put(o, "n{d} text \"{s}\"", .{ h, if (nd.pkind == .hole_text) nd.text.items else r.tree.tagOf(h) });
            } else put(o, "n{d} {s}", .{ h, r.tree.tagOf(h) });
            if (r.tree.attrOf(h, "id")) |id| put(o, "#{s}", .{id});
            switch (what) {
                .rects => {
                    // Logical pixels: the same golden at any scale (BOINK_SCALE).
                    const rr = seen.wd.borderRectScale().r;
                    const k = dvui.windowNaturalScale();
                    put(o, " {d:.1} {d:.1} {d:.1} {d:.1}", .{ rr.x / k, rr.y / k, rr.w / k, rr.h / k });
                },
                .styles => facts(seen, o),
            }
            put(o, "\n", .{});
        }
        var c = r.tree.node(h).first;
        while (c != NONE) : (c = r.tree.node(c).next) dumpNodes(r, c, o, what);
    }

    /// Compare `got` with the golden file `name` (next to the script), or write it
    /// when BOINK_GOLDEN_WRITE is set.
    fn golden(r: *Run, name: []const u8, got: []const u8) void {
        // CSS layout default: the rect goldens are the Taffy layout's. Under BOINK_LAYOUT=dvui
        // (the deprecated DVUI layout) they are in a `dvui/` directory next to them
        // (`../goldens/x.rects` -> `../goldens/dvui/x.rects`).
        const dvui_rects = walker.place.default == .dvui and std.mem.endsWith(u8, name, ".rects");
        const cut = if (std.mem.lastIndexOfScalar(u8, name, '/')) |i| i + 1 else 0;
        const path = if (dvui_rects)
            std.fmt.allocPrint(gpa, "{s}/{s}dvui/{s}", .{ r.dir, name[0..cut], name[cut..] }) catch roc.guard.fatal("out of memory")
        else
            std.fmt.allocPrint(gpa, "{s}/{s}", .{ r.dir, name }) catch roc.guard.fatal("out of memory");
        defer gpa.free(path);
        // Under BOINK_LAYOUT=dvui only the dvui/ rect goldens are written (the style goldens
        // are shared: the layout changes no style).
        if (std.c.getenv("BOINK_GOLDEN_WRITE") != null and (walker.place.default != .dvui or dvui_rects)) {
            const z = gpa.dupeSentinel(u8, path, 0) catch roc.guard.fatal("out of memory");
            defer gpa.free(z);
            const rc = sys.open(z, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, 0o644);
            if (@as(isize, @bitCast(rc)) < 0) return r.fail("cannot write {s}", .{path});
            const fd: i32 = @intCast(rc);
            defer _ = sys.close(fd);
            var rest = got;
            while (rest.len > 0) {
                const n = sys.write(fd, rest.ptr, rest.len);
                if (@as(isize, @bitCast(n)) <= 0) return r.fail("cannot write {s}", .{path});
                rest = rest[n..];
            }
            print("wrote {s}\n", .{path});
            return;
        }
        const want = readFile(path) orelse return r.fail("cannot read golden {s} (BOINK_GOLDEN_WRITE=1 writes it)", .{path});
        defer gpa.free(want);
        if (std.mem.eql(u8, want, got)) return;
        // Batch 2B: at another scale (BOINK_SCALE) text is measured at that size, so a
        // glyph's advance rounds differently (DVUI snaps each advance to a pixel; a
        // mono line at 2x is 6 % wider): rects within 2 px or 8 %.
        if (dvui.windowNaturalScale() != 1 and std.mem.endsWith(u8, name, ".rects")) return nearRects(r, name, want, got);
        // The first differing line.
        var a = std.mem.splitScalar(u8, want, '\n');
        var b = std.mem.splitScalar(u8, got, '\n');
        var line: usize = 1;
        while (true) : (line += 1) {
            const x = a.next();
            const y = b.next();
            if (x == null and y == null) break;
            if (x == null or y == null or !std.mem.eql(u8, x.?, y.?)) {
                return r.fail("golden {s} differs at line {d}:\n  want {s}\n  got  {s}", .{ name, line, x orelse "<end>", y orelse "<end>" });
            }
        }
    }

    /// `want` and `got` have the same lines but for numbers, which differ by at most
    /// 2 logical px or 8 %.
    fn nearRects(r: *Run, name: []const u8, want: []const u8, got: []const u8) void {
        var a = std.mem.splitScalar(u8, want, '\n');
        var b = std.mem.splitScalar(u8, got, '\n');
        var line: usize = 1;
        var worst: f32 = 0;
        while (true) : (line += 1) {
            const x = a.next();
            const y = b.next();
            if (x == null and y == null) break;
            if (x == null or y == null) return r.fail("golden {s} differs at line {d} (scale {d})", .{ name, line, dvui.windowNaturalScale() });
            var ta = std.mem.tokenizeScalar(u8, x.?, ' ');
            var tb = std.mem.tokenizeScalar(u8, y.?, ' ');
            while (true) {
                const p = ta.next();
                const q = tb.next();
                if (p == null and q == null) break;
                if (p == null or q == null) return r.fail("golden {s} differs at line {d}:\n  want {s}\n  got  {s}", .{ name, line, x.?, y.? });
                if (std.mem.eql(u8, p.?, q.?)) continue;
                const u = std.fmt.parseFloat(f32, p.?) catch return r.fail("golden {s} differs at line {d}:\n  want {s}\n  got  {s}", .{ name, line, x.?, y.? });
                const v = std.fmt.parseFloat(f32, q.?) catch return r.fail("golden {s} differs at line {d}:\n  want {s}\n  got  {s}", .{ name, line, x.?, y.? });
                worst = @max(worst, @abs(u - v));
                if (@abs(u - v) > @max(2, 0.08 * @abs(u))) return r.fail("golden {s} differs at line {d} by more than 2 px and 8 % (scale {d}):\n  want {s}\n  got  {s}", .{ name, line, dvui.windowNaturalScale(), x.?, y.? });
            }
        }
        print("{s} at scale {d}: within {d:.1} px\n", .{ name, dvui.windowNaturalScale(), worst });
    }

    fn tagOf(h: u32, buf: []u8) []const u8 {
        return std.fmt.bufPrint(buf, "n{d}", .{h}) catch unreachable;
    }

    fn rectOf(r: *Run, h: u32) ?dvui.Rect.Physical {
        var buf: [16]u8 = undefined;
        const td = dvui.tagGet(tagOf(h, &buf)) orelse {
            r.fail("node {d} ({s}) has no DVUI widget (not walked)", .{ h, r.tree.tagOf(h) });
            return null;
        };
        if (!td.visible) {
            r.fail("node {d} ({s}) is not visible", .{ h, r.tree.tagOf(h) });
            return null;
        }
        return td.rect;
    }

    fn pointAt(r: *Run, h: u32) bool {
        const rect = rectOf(r, h) orelse return false;
        _ = dvui.currentWindow().addEventMouseMotion(.{ .pt = rect.center() }) catch return false;
        return true;
    }

    fn focused(h: u32) bool {
        var buf: [16]u8 = undefined;
        const td = dvui.tagGet(tagOf(h, &buf)) orelse return false;
        return dvui.focusedWidgetId() == td.id;
    }

    /// Click a node's widget (center of its tag rect) and settle.
    fn clickNode(r: *Run, h: u32) void {
        if (!pointAt(r, h)) return;
        dvui.testing.click(.left) catch return r.fail("DVUI click failed", .{});
        settle(r);
    }

    fn focus(r: *Run, h: u32) void {
        if (!focused(h)) clickNode(r, h);
        if (!r.failed and !focused(h)) r.fail("node {d} ({s}) did not take the focus", .{ h, r.tree.tagOf(h) });
    }

    fn key(r: *Run, name: []const u8) void {
        var mod: u16 = 0;
        var rest = name;
        while (std.mem.indexOfScalar(u8, rest, '+')) |plus| {
            const m = rest[0..plus];
            rest = rest[plus + 1 ..];
            const eq = std.mem.eql;
            if (eq(u8, m, "ctrl")) mod |= @backingInt(dvui.enums.Mod.lcontrol) else if (eq(u8, m, "shift")) mod |= @backingInt(dvui.enums.Mod.lshift) else if (eq(u8, m, "alt")) mod |= @backingInt(dvui.enums.Mod.lalt) else return r.fail("unknown modifier {s}", .{m});
        }
        const code = std.meta.stringToEnum(dvui.enums.Key, rest) orelse return r.fail("unknown key {s}", .{rest});
        dvui.testing.pressKey(code, @fromBackingInt(@intCast(mod))) catch return r.fail("DVUI key failed", .{});
    }

    /// The node's widget must have run the event in this step.
    fn require(r: *Run, h: u32, event: []const u8) void {
        if (r.failed) return;
        if (!walker.ranOn(h, event)) r.fail("DVUI delivered no \"{s}\" to node {d} ({s}); records run:\n{s}", .{ event, h, r.tree.tagOf(h), walker.log.items });
    }

    /// CSS M1: the styler's restyle count at the start of the step (`expect restyles`).
    var restyles_at: u64 = 0;
    /// CSS M3: Taffy layouts run at the start of the step (`expect layouts`).
    var layouts_at: u64 = 0;

    fn begin(r: *Run) void {
        snapshot();
        restyles_at = walker.styler.stats.restyles;
        layouts_at = if (walk.place.stats(&walker)) |st| st.runs else 0;
        walker.clearLog();
        if (E.Core.COUNTERS) OPS_DONE += r.tree.ops;
        r.tree.ops = 0;
    }

    /// Rounds of tasks then frames in one step before it fails (a task that a frame's
    /// handler wakes again each time).
    const MAX_ROUNDS = 100;

    /// The end of a step: the tasks it started or woke run (the simulation's turns, as the
    /// window loop runs its turns after a frame's handlers, `tasks.afterHandlers`), then
    /// DVUI walks what they wrote, until a round of tasks leaves the tree clean (WK1: an
    /// await whose task answers at once settles after the click's frames). Then the
    /// checks, with no task runnable and every write walked.
    fn finish(r: *Run) void {
        var rounds: usize = 0;
        while (true) : (rounds += 1) {
            tasks.afterEvent();
            if (r.failed or !dirty(r.tree)) break;
            if (rounds == MAX_ROUNDS) return r.fail("the tasks still write after {d} rounds of tasks and DVUI frames", .{MAX_ROUNDS});
            settle(r);
        }
        r.events += walker.ran.items.len;
        r.afterStep();
        clean(r);
    }

    /// The one frame of an `advance` for the `frame` subscriptions, at the simulation clock's
    /// time (as the headless host and the web's test clock; the window loop fires them each frame).
    fn frameStep(r: *Run) void {
        if (r.failed or !r.tree.frameWanted()) return;
        holdBegin();
        defer holdEnd();
        @import("widgets.zig").frameSubs(&walker, @as(f64, @floatFromInt(tasks.clockNs())) / 1e6);
        _ = walker.dispatchQueued(E);
        dvui.refresh(null, @src(), null);
        settle(r);
    }

    /// The end of `advance`: `finish` with the plays' clock held, as the rounds' frames take
    /// no time of their own (the step's time went in its frames, WK1b).
    fn finishTimed(r: *Run) void {
        holdBegin();
        defer holdEnd();
        finish(r);
    }

    fn dirty(t: *const Tree) bool {
        if (t.dirty) return true;
        for (t.nodes.items) |n| if (n.live and @as(u8, @bitCast(n.dirty)) != 0) return true;
        return false;
    }

    /// After DVUI settled, the last frame walked every write: no node is dirty.
    fn clean(r: *Run) void {
        if (r.failed) return;
        if (r.tree.dirty) return r.fail("the tree is dirty after DVUI settled", .{});
        for (r.tree.nodes.items, 0..) |n, h| {
            if (n.live and @as(u8, @bitCast(n.dirty)) != 0) return r.fail("node {d} ({s}) is still dirty after DVUI settled", .{ h, r.tree.tagOf(@intCast(h)) });
        }
    }

    /// A click on the node's widget that must run `event` on it (`click`, `toggle`).
    fn clickFor(r: *Run, h: u32, event: []const u8) void {
        begin(r);
        clickNode(r, h);
        require(r, h, event);
        finish(r);
    }

    /// The entry takes the focus, then the text replaces its buffer: select all, then type
    /// over it (or delete it) (`type`).
    fn typeOver(r: *Run, h: u32, text: []const u8) void {
        begin(r);
        focus(r, h);
        if (r.failed) return;
        const same = std.mem.eql(u8, r.tree.node(h).edit.items, text);
        key(r, "ctrl+a");
        if (text.len == 0) key(r, "backspace") else dvui.testing.writeText(text) catch r.fail("DVUI text failed", .{});
        settle(r);
        if (!(same and text.len == 0)) require(r, h, "input");
        finish(r);
    }

    /// Enter in the focused entry (`submit`).
    fn submitAt(r: *Run, h: u32) void {
        begin(r);
        focus(r, h);
        key(r, "enter");
        settle(r);
        require(r, h, "submit");
        finish(r);
    }

    /// The walk for the spec driver (`specsteps.zig`, the walk spec host `main_walk_spec.zig`;
    /// docs/BOINK_SPECS.md 6.4): the script verbs' own code on the node a spec locator found,
    /// and the steps the script driver has no verb for (a focus with no click, a key by its
    /// spec name). Test-only: only the spec driver references it, so no other host compiles it.
    pub const spec = struct {
        /// The plays' clock held across a step that is not timed, as `step` holds it for the
        /// script verbs: only `advance` (and the timed host verbs) move the plays.
        pub fn hold() void {
            holdBegin();
        }

        pub fn release() void {
            holdEnd();
        }

        pub fn start(r: *Run) void {
            open(r);
        }

        pub fn stop(r: *Run) void {
            close(r);
        }

        /// A click at the center of the node's widget. When the node or an ancestor has a
        /// click handler, DVUI must run a click on one of them (the spec's `click` bubbles).
        pub fn click(r: *Run, h: u32) void {
            begin(r);
            clickNode(r, h);
            if (!r.failed) {
                var handled = false;
                var ran = false;
                var at = h;
                while (at != NONE and at != 0) : (at = r.tree.node(at).parent) {
                    if (r.tree.handlerOf(at, "click") == null) continue;
                    handled = true;
                    if (walker.ranOn(at, "click")) ran = true;
                }
                if (handled and !ran) r.fail("DVUI delivered no \"click\" to node {d} ({s}) or an ancestor with a click handler; records run:\n{s}", .{ h, r.tree.tagOf(h), walker.log.items });
            }
            finish(r);
        }

        /// The options of a pointer step (EV8, `Step.Ptr`): the button, the modifiers (DVUI's
        /// bits), the kind, a pen's pressure, the click count, the pointer id (a pen's, or a
        /// finger's: 3 and up), a zoom of the wheel.
        pub const Ptr = struct {
            button: dvui.enums.Button = .left,
            mods: u16 = 0,
            kind: enum { mouse, pen, touch } = .mouse,
            pressure: ?f32 = null,
            clicks: u32 = 0,
            id: u64 = 0,
            zoom: bool = false,
        };

        /// What a pointer step does at the node's centre.
        pub const PtrAct = enum { move, down, up, click, context, cancel };

        fn ptrFinger(o: Ptr) dvui.enums.Button {
            const k: u64 = if (o.id >= 3) o.id - 3 else 0;
            return @fromBackingInt(@intCast(@backingInt(dvui.enums.Button.touch0) + @min(k, 9)));
        }

        /// The step's modifiers and pen, until `ptrEnd`.
        fn ptrBegin(o: Ptr) void {
            dvui.currentWindow().modifiers = @fromBackingInt(o.mods);
            walk.pointer.pen = if (o.kind == .pen) .{ .on = true, .id = if (o.id != 0) o.id else 2, .pressure = o.pressure orelse 0 } else .{};
        }

        fn ptrEnd() void {
            dvui.currentWindow().modifiers = .none;
            walk.pointer.pen = .{};
        }

        /// A press or a release of `b` at `p` (a touch at its point, a mouse button where the
        /// mouse is moved to with no motion event: a step's press moves nothing).
        fn ptrButton(p: dvui.Point.Physical, b: dvui.enums.Button, a: dvui.Event.Mouse.Action) void {
            const cw = dvui.currentWindow();
            const wr = cw.data().rect;
            const k = cw.natural_scale;
            _ = cw.addEventPointer(.{ .button = b, .action = a, .xynorm = .{ .x = p.x / k / wr.w, .y = p.y / k / wr.h } }) catch {};
        }

        /// A pointer step (EV8): `pointer-move`, `pointer-down`, `pointer-up`, `click` with
        /// options, `context-click`, `pointer-cancel` (every pointer canceled where it is, as
        /// when the window loses the OS focus).
        pub fn pointer(r: *Run, h: u32, act: PtrAct, o: Ptr) void {
            begin(r);
            const rect = rectOf(r, h) orelse return;
            const p = rect.center();
            const b: dvui.enums.Button = if (o.kind == .touch) ptrFinger(o) else o.button;
            ptrBegin(o);
            defer ptrEnd();
            switch (act) {
                .move => if (o.kind == .touch) {
                    const cw = dvui.currentWindow();
                    const wr = cw.data().rect;
                    const k = cw.natural_scale;
                    _ = cw.addEventTouchMotion(b, p.x / k / wr.w, p.y / k / wr.h, 0, 0) catch {};
                } else {
                    _ = dvui.currentWindow().addEventMouseMotion(.{ .pt = p }) catch {};
                },
                .down => ptrButton(p, b, .press),
                .up => ptrButton(p, b, .release),
                .click, .context => {
                    const bb: dvui.enums.Button = if (act == .context) .right else b;
                    for (0..@max(o.clicks, 1)) |_| {
                        ptrButton(p, bb, .press);
                        ptrButton(p, bb, .release);
                    }
                },
                .cancel => {
                    walk.pointer.requestCancel(&walker);
                    dvui.refresh(null, @src(), null);
                },
            }
            settle(r);
            finish(r);
        }

        /// `long-press LOC :ms N`: a finger down at the node's centre for N ms, then up (the
        /// walk's long press fires at 500 ms: `contextmenu`, and no click at the release).
        pub fn longPress(r: *Run, h: u32, ms: u64) void {
            begin(r);
            const rect = rectOf(r, h) orelse return;
            const p = rect.center();
            ptrButton(p, .touch0, .press);
            settle(r);
            walk.pointer.heldFor(&walker, ms);
            dvui.refresh(null, @src(), null);
            settle(r);
            ptrButton(p, .touch0, .release);
            settle(r);
            finish(r);
        }

        /// `wheel LOC DY`: the mouse over the node's centre, a wheel turn of DY CSS px (down
        /// positive); `:zoom` without Control is a trackpad pinch of the same size.
        pub fn wheel(r: *Run, h: u32, dy: f32, o: Ptr) void {
            begin(r);
            const rect = rectOf(r, h) orelse return;
            ptrBegin(o);
            defer ptrEnd();
            _ = dvui.currentWindow().addEventMouseMotion(.{ .pt = rect.center() }) catch {};
            const cw = dvui.currentWindow();
            if (o.zoom and !cw.modifiers.control()) {
                _ = cw.addEventGesture(.touch0, .{ .pinch_update = 1 - dy / 100 }) catch {};
            } else _ = cw.addEventMouseWheel(-dy, .vertical, null) catch {};
            settle(r);
            finish(r);
        }

        /// An event the window loop gives a node with no input of its own (ST1b: the `picked`
        /// of a drop or a file button's chooser): a synthetic record that the next frame runs,
        /// as `widgets.dropFiles` and the loop's picks inject it.
        pub fn inject(r: *Run, h: u32, event: []const u8, data: []const u8) void {
            begin(r);
            walker.inject(h, event, data);
            dvui.refresh(null, @src(), null);
            settle(r);
            if (!r.failed and !walker.ranOn(h, event)) r.fail("DVUI ran no \"{s}\" record at node {d} ({s}); records run:\n{s}", .{ event, h, r.tree.tagOf(h), walker.log.items });
            finish(r);
        }

        /// `type`: the focus, select all, the text over it.
        pub fn fill(r: *Run, h: u32, text: []const u8) void {
            typeOver(r, h, text);
        }

        /// A close of the main window under a leave guard: the question opens, and a click on
        /// its Discard or Cancel button answers it.
        pub fn answerLeave(r: *Run, discard: bool) void {
            begin(r);
            navhost.ask();
            dvui.refresh(null, @src(), null);
            settle(r);
            const tag = if (discard) "boink-leave-discard" else "boink-leave-cancel";
            if (!r.failed) if (dvui.tagGet(tag)) |td| {
                _ = dvui.currentWindow().addEventMouseMotion(.{ .pt = td.rect.center() }) catch {};
                dvui.testing.click(.left) catch {};
                settle(r);
            } else r.fail("no DVUI widget tagged {s} (the leave question is not shown)", .{tag});
            if (!r.failed) {
                const got = navhost.takeAnswer();
                if (got == null) r.fail("the leave question got no answer", .{}) else if (got.? != discard) r.fail("the leave question answered the other button", .{});
                settle(r);
            }
            finish(r);
        }

        /// `toggle`: a click that must run `change`.
        pub fn toggle(r: *Run, h: u32) void {
            clickFor(r, h, "change");
        }

        /// `pick`: open the select, click the option whose key is `value`.
        pub fn select(r: *Run, h: u32, value: []const u8) void {
            B2a.pickKey(r, h, r.tree.tagOf(h), value);
        }

        /// `submit`: the focus, then Enter.
        pub fn submit(r: *Run, h: u32) void {
            submitAt(r, h);
        }

        /// The pointer over the node's widget (`hover`).
        pub fn hover(r: *Run, h: u32) void {
            begin(r);
            if (!pointAt(r, h)) return;
            settle(r);
            finish(r);
        }

        /// The focus moves to the node's widget with no click (as AccessKit's Focus action).
        pub fn focusNode(r: *Run, h: u32) void {
            var buf: [16]u8 = undefined;
            const td = dvui.tagGet(tagOf(h, &buf)) orelse return r.fail("node {d} ({s}) has no DVUI widget (not walked)", .{ h, r.tree.tagOf(h) });
            begin(r);
            dvui.focusWidget(td.id, null, null);
            settle(r);
            if (!r.failed and !focused(h)) r.fail("node {d} ({s}) did not take the focus", .{ h, r.tree.tagOf(h) });
            finish(r);
        }

        /// The node's widget loses the focus when it has it (the spec step `blur`): DVUI's
        /// focus goes to no widget; the walk then records `focus` "false" for `on_focus`.
        pub fn blurNode(r: *Run, h: u32) void {
            if (!focused(h)) return;
            begin(r);
            dvui.focusWidget(null, null, null);
            settle(r);
            if (!r.failed and focused(h)) r.fail("node {d} ({s}) did not lose the focus", .{ h, r.tree.tagOf(h) });
            finish(r);
        }

        pub fn isFocused(h: u32) bool {
            return focused(h);
        }

        /// The node was walked in the last frame and its widget has a visible, non-empty box.
        pub fn shown(h: u32) bool {
            if (!walker.seen.contains(h)) return false;
            var buf: [16]u8 = undefined;
            const td = dvui.tagGet(tagOf(h, &buf)) orelse return false;
            return td.visible and td.rect.w > 0 and td.rect.h > 0;
        }

        /// A key by its spec name (`"Control+Shift+a"`, `"Enter"`, `"ArrowDown"`; Playwright's
        /// names) to the focused widget. A printable key with no Control, Alt or Meta also
        /// types its text, as a keyboard's text event follows the key.
        pub fn press(r: *Run, chord: []const u8) void {
            const eq = std.mem.eql;
            var mod: u16 = 0;
            var rest = chord;
            var bare = true;
            while (std.mem.indexOfScalar(u8, rest, '+')) |plus| {
                if (plus + 1 == rest.len) break;
                const m = rest[0..plus];
                rest = rest[plus + 1 ..];
                if (eq(u8, m, "Control")) mod |= @backingInt(dvui.enums.Mod.lcontrol) else if (eq(u8, m, "Shift")) mod |= @backingInt(dvui.enums.Mod.lshift) else if (eq(u8, m, "Alt")) mod |= @backingInt(dvui.enums.Mod.lalt) else if (eq(u8, m, "Meta")) mod |= @backingInt(dvui.enums.Mod.lcommand) else return r.fail("unknown modifier {s}", .{m});
                if (!eq(u8, m, "Shift")) bare = false;
            }
            const named = [_]struct { []const u8, dvui.enums.Key }{
                .{ "Enter", .enter },        .{ "Tab", .tab },     .{ "Escape", .escape },  .{ "Backspace", .backspace },
                .{ "Delete", .delete },      .{ "Home", .home },   .{ "End", .end },        .{ "PageUp", .page_up },
                .{ "PageDown", .page_down }, .{ "ArrowUp", .up },  .{ "ArrowDown", .down }, .{ "ArrowLeft", .left },
                .{ "ArrowRight", .right },   .{ "Space", .space }, .{ " ", .space },        .{ "Insert", .insert },
            };
            var code: ?dvui.enums.Key = null;
            var text: ?[]const u8 = null;
            for (named) |n| {
                if (eq(u8, rest, n[0])) code = n[1];
            }
            if (code) |c| {
                if (c == .space) text = " ";
            }
            if (code == null and rest.len == 1) {
                const ch = rest[0];
                if (std.ascii.isAlphabetic(ch)) {
                    const lower: [1]u8 = .{std.ascii.toLower(ch)};
                    code = std.meta.stringToEnum(dvui.enums.Key, &lower);
                    if (std.ascii.isUpper(ch)) mod |= @backingInt(dvui.enums.Mod.lshift);
                    text = rest;
                } else if (std.ascii.isDigit(ch)) {
                    const digits = [_]dvui.enums.Key{ .zero, .one, .two, .three, .four, .five, .six, .seven, .eight, .nine };
                    code = digits[ch - '0'];
                    text = rest;
                }
            }
            if (code == null and rest.len >= 2 and rest[0] == 'F') {
                var lower: [4]u8 = undefined;
                if (rest.len <= lower.len) {
                    lower[0] = 'f';
                    @memcpy(lower[1..rest.len], rest[1..]);
                    code = std.meta.stringToEnum(dvui.enums.Key, lower[0..rest.len]);
                }
            }
            const k = code orelse return r.fail("the DVUI walk has no key {s}", .{rest});
            begin(r);
            dvui.testing.pressKey(k, @fromBackingInt(@intCast(mod))) catch return r.fail("DVUI key failed", .{});
            if (bare) if (text) |t| dvui.testing.writeText(t) catch return r.fail("DVUI text failed", .{});
            settle(r);
            // DVUI's testing backend adds a paste's text at the start of the next frame, so one
            // more is drawn. It also frees the clipboard's text there and keeps the pointer: the
            // next copy and `deinit` would free it again.
            if (k == .v and mod & @backingInt(dvui.enums.Mod.lcontrol) != 0) {
                backend.clipboard = null;
                redraw(r);
            }
            finish(r);
        }

        /// `advance MS`: the simulation's clock MS ms (with `(seed N)`), DVUI's MS / 100 frames
        /// of 100 ms (the script's `advance`); the rest of MS moves the simulation's clock only,
        /// and DVUI settles with the plays' clock held.
        pub fn advance(r: *Run, ms: u64) void {
            begin(r);
            if (tasks.mode == .sim) {
                var buf: [24]u8 = undefined;
                _ = tasks.command(r.tree, &.{ "advance", std.fmt.bufPrint(&buf, "{d}", .{ms}) catch unreachable });
            }
            for (0..@min(ms / 100, 1000)) |_| _ = dvui.testing.step(frame) catch |err| return r.fail("DVUI frame failed: {s}", .{@errorName(err)});
            frameStep(r);
            if (ms % 100 != 0) {
                holdBegin();
                settle(r);
                holdEnd();
            }
            finishTimed(r);
        }
    };

    /// The event commands through DVUI. False: not an event command.
    fn step(r: *Run, w: []const []const u8, nth: usize) bool {
        const eq = std.mem.eql;
        const cmd = w[0];
        const timed = eq(u8, cmd, "advance") or eq(u8, cmd, "frames") or eq(u8, cmd, "bench");
        if (!timed) holdBegin();
        defer if (!timed) holdEnd();
        if (B2a.step(r, w, nth)) return true;
        if (W3.step(r, w, nth)) return true;
        // WK1b: the task layer's setup lines (`sim`, `file`) end as an event does: the tasks
        // they start or wake run, then DVUI walks what they wrote, then the checks.
        if (eq(u8, cmd, "sim") or eq(u8, cmd, "file")) {
            begin(r);
            if (!tasks.command(r.tree, w)) return false;
            finish(r);
            return true;
        }
        // CSS M1: `cascade SEL [@n]` prints the cascade of the node (matched winners by
        // property with their source, custom properties, font size): devtools' Computed pane.
        // CSS M1: `css_stats`: the cascade's last update on stderr (timing differs per run).
        if (eq(u8, cmd, "css_stats")) {
            const cs = walker.styler.stats;
            std.debug.print("css: last update {d} restyles in {d:.3} ms; {d} restyles, {d} cascades, {d} shared so far\n", .{ cs.last_restyles, @as(f64, @floatFromInt(cs.last_ns)) / 1e6, cs.restyles, cs.cascades, cs.shared });
            return true;
        }
        if (eq(u8, cmd, "cascade")) {
            if (w.len != 2) {
                r.fail("usage: cascade SEL [@n]", .{});
                return true;
            }
            const h = r.pick(w[1], nth) orelse return true;
            var dumped: std.ArrayList(u8) = .empty;
            defer dumped.deinit(gpa);
            walk.style.dump(walker.styler, h, &dumped);
            print("{s}", .{dumped.items});
            return true;
        }
        if (eq(u8, cmd, "click") or eq(u8, cmd, "toggle")) {
            if (w.len != 2) {
                r.fail("usage: {s} SEL [@n]", .{cmd});
                return true;
            }
            const event = if (eq(u8, cmd, "click")) "click" else "change";
            const h = r.target(w[1], nth, event) orelse return true;
            clickFor(r, h, event);
            return true;
        }
        if (eq(u8, cmd, "click_at")) {
            if (w.len != 4) {
                r.fail("usage: click_at SEL DX DY [@n]", .{});
                return true;
            }
            const h = r.pick(w[1], nth) orelse return true;
            const dx = std.fmt.parseFloat(f32, w[2]) catch {
                r.fail("not a number: {s}", .{w[2]});
                return true;
            };
            const dy = std.fmt.parseFloat(f32, w[3]) catch {
                r.fail("not a number: {s}", .{w[3]});
                return true;
            };
            begin(r);
            const rect = rectOf(r, h) orelse return true;
            const pt: dvui.Point.Physical = .{ .x = if (dx < 0) rect.x + rect.w + dx else rect.x + dx, .y = if (dy < 0) rect.y + rect.h + dy else rect.y + dy };
            _ = dvui.currentWindow().addEventMouseMotion(.{ .pt = pt }) catch {};
            dvui.testing.click(.left) catch {};
            settle(r);
            finish(r);
            return true;
        }
        if (eq(u8, cmd, "type")) {
            if (w.len != 3) {
                r.fail("usage: type SEL \"text\" [@n]", .{});
                return true;
            }
            const h = r.target(w[1], nth, "input") orelse return true;
            typeOver(r, h, w[2]);
            return true;
        }
        if (eq(u8, cmd, "submit")) {
            if (w.len != 2) {
                r.fail("usage: submit SEL [@n]", .{});
                return true;
            }
            const h = r.target(w[1], nth, "submit") orelse return true;
            submitAt(r, h);
            return true;
        }
        // The held key, the lost focus and the raw motion of core `Controls` (Blitz's lines).
        if (eq(u8, cmd, "keydown") and w.len == 2) {
            var buf: [16]u8 = undefined;
            const named = if (std.mem.startsWith(u8, w[1], "Arrow")) w[1][5..] else w[1];
            const k = std.ascii.lowerString(&buf, named[0..@min(named.len, buf.len)]);
            const code = std.meta.stringToEnum(dvui.enums.Key, k) orelse {
                r.fail("the DVUI walk has no key {s}", .{w[1]});
                return true;
            };
            begin(r);
            _ = dvui.currentWindow().addEventKey(.{ .code = code, .action = .down, .mod = .none }) catch {};
            settle(r);
            finish(r);
            return true;
        }
        if (eq(u8, cmd, "window-blur") and w.len == 1) {
            controls.blur();
            return true;
        }
        if (eq(u8, cmd, "raw-motion") and w.len == 3) {
            const dx = std.fmt.parseFloat(f32, w[1]) catch 0;
            const dy = std.fmt.parseFloat(f32, w[2]) catch 0;
            controls.raw(dx, dy);
            return true;
        }
        if (eq(u8, cmd, "key") or eq(u8, cmd, "write")) {
            if (w.len != 2) {
                r.fail("usage: {s} NAME", .{cmd});
                return true;
            }
            begin(r);
            if (eq(u8, cmd, "key")) key(r, w[1]) else dvui.testing.writeText(w[1]) catch r.fail("DVUI text failed", .{});
            settle(r);
            finish(r);
            return true;
        }
        // Batch 2B: the system color scheme changes (as SDL_EVENT_SYSTEM_THEME_CHANGED).
        if (eq(u8, cmd, "scheme")) {
            if (w.len != 2 or !(eq(u8, w[1], "light") or eq(u8, w[1], "dark"))) {
                r.fail("usage: scheme light|dark", .{});
                return true;
            }
            begin(r);
            walker.dark = eq(u8, w[1], "dark");
            dvui.refresh(null, @src(), null);
            settle(r);
            finish(r);
            return true;
        }
        if (eq(u8, cmd, "slide") or eq(u8, cmd, "pick") or eq(u8, cmd, "fire")) {
            const want: usize = if (eq(u8, cmd, "fire")) 4 else 3;
            if (w.len != want) {
                r.fail("usage: {s} SEL {s} [@n]", .{ cmd, if (want == 4) "EVENT \"data\"" else "VALUE" });
                return true;
            }
            const event = if (want == 4) w[2] else "change";
            const data = w[want - 1];
            const h = r.target(w[1], nth, event) orelse return true;
            begin(r);
            if (r.isSub(h)) {
                // Outside the frame, as the scheduler and the timers will (DESIGN.md 5.4 step 2).
                if (!E.fire(r.tree.node(h).sub_block, r.tree.node(h).sub_index, data)) {
                    r.fail("the block of the subscription is gone", .{});
                    return true;
                }
                walker.calls = E.Core.STAT_CALLS;
                r.events += 1;
                dvui.refresh(null, @src(), null);
                settle(r);
                r.afterStep();
                clean(r);
                return true;
            }
            walker.inject(h, event, data);
            dvui.refresh(null, @src(), null);
            settle(r);
            require(r, h, event);
            finish(r);
            return true;
        }
        return false;
    }

    fn expect(r: *Run, w: []const []const u8, nth: usize) bool {
        const eq = std.mem.eql;
        const what = w[0];
        if (B2a.expect(r, w, nth)) return true;
        if (W3.expect(r, w, nth)) return true;
        if (eq(u8, what, "rects") and w.len == 2) {
            var got: std.ArrayList(u8) = .empty;
            defer got.deinit(gpa);
            dumpNodes(r, 0, &got, .rects);
            golden(r, w[1], got.items);
            return true;
        }
        if (eq(u8, what, "styles") and w.len == 2) {
            var got: std.ArrayList(u8) = .empty;
            defer got.deinit(gpa);
            themeLine(&got);
            dumpNodes(r, 0, &got, .styles);
            golden(r, w[1], got.items);
            return true;
        }
        // CSS M1: `expect restyles N`: elements the cascade restyled in the last step.
        if (eq(u8, what, "restyles") and w.len == 2) {
            const want = std.fmt.parseInt(u64, w[1], 10) catch {
                r.fail("usage: expect restyles N", .{});
                return true;
            };
            const got = walker.styler.stats.restyles - restyles_at;
            if (got != want) r.fail("expect restyles: want {d}, got {d}", .{ want, got });
            return true;
        }
        // CSS M3: `expect layouts N` / `expect layouts_max N`: Taffy root layouts that laid
        // something out in the last step (0 on a paint-only change; any N without Taffy).
        if ((eq(u8, what, "layouts") or eq(u8, what, "layouts_max")) and w.len == 2) {
            const want = std.fmt.parseInt(u64, w[1], 10) catch {
                r.fail("usage: expect layouts N", .{});
                return true;
            };
            const st = walk.place.stats(&walker) orelse return true;
            const got = st.runs - layouts_at;
            if (if (eq(u8, what, "layouts")) got != want else got > want) r.fail("expect {s}: want {d}, got {d}", .{ what, want, got });
            return true;
        }
        if (eq(u8, what, "restyled") and w.len == 2) {
            var n: usize = 0;
            var which: std.ArrayList(u8) = .empty;
            defer which.deinit(gpa);
            var it = walker.seen.iterator();
            while (it.next()) |e| {
                const old = snap.get(e.key_ptr.*) orelse continue;
                var now: std.ArrayList(u8) = .empty;
                defer now.deinit(gpa);
                facts(e.value_ptr.*, &now);
                if (eq(u8, old, now.items)) continue;
                n += 1;
                put(&which, " n{d}", .{e.key_ptr.*});
            }
            const want = std.fmt.parseInt(usize, w[1], 10) catch {
                r.fail("not a number: {s}", .{w[1]});
                return true;
            };
            if (want != n) r.fail("nodes restyled by the last step: expected {d}, got {d}:{s}", .{ want, n, which.items });
            return true;
        }
        if (eq(u8, what, "themes") and w.len == 2) {
            r.expectNum("DVUI themes built", w[1], walker.stats.themes);
            return true;
        }
        if (eq(u8, what, "dispatched")) {
            var it = std.mem.splitScalar(u8, walker.log.items, '\n');
            var k: usize = 1;
            var same = true;
            while (it.next()) |line| {
                if (line.len == 0) continue;
                if (k >= w.len or !eq(u8, line, w[k])) same = false;
                k += 1;
            }
            if (k != w.len) same = false;
            if (!same) r.fail("dispatched:\n{s}", .{walker.log.items});
            return true;
        }
        if (eq(u8, what, "edit") and w.len == 3) {
            const h = r.pick(w[1], nth) orelse return true;
            const got = r.tree.node(h).edit.items;
            if (!eq(u8, got, w[2])) r.fail("edit buffer of {s}: expected \"{s}\", got \"{s}\"", .{ w[1], w[2], got });
            return true;
        }
        if (eq(u8, what, "splices") and w.len == 2) {
            r.expectNum("splices", w[1], walker.stats.splices);
            return true;
        }
        if (eq(u8, what, "disabled") and w.len == 2) {
            r.expectNum("results of disabled widgets dropped", w[1], walker.stats.disabled);
            return true;
        }
        if (eq(u8, what, "focused") and w.len == 2) {
            const h = r.pick(w[1], nth) orelse return true;
            if (!focused(h)) r.fail("{s} is not focused", .{w[1]});
            return true;
        }
        return false;
    }

    // ---------------------------------------------- widgets 3: window subscriptions, transitions

    /// Driver lines of widgets 3 (`widgets3.zig`):
    ///
    ///     resize W H                 the window's size changes (logical px; `on_resize`)
    ///     window_focus true|false [SEL]   the OS focus of the main window (or window node SEL's)
    ///     motion reduce|full         reduced motion (`on_appearance`, transitions at once)
    ///     quit                       an SDL quit: every `on_quit` runs with `System`
    ///     frames N                   N frames without settling (each 100 ms of DVUI's clock:
    ///                                a transition can be seen half way)
    ///     advance MS                 (E8) `advance` of the simulation, then MS / 100 frames
    ///     range SEL LO HI [@n]       drags of a range's two knobs to LO, then HI; `change` must run
    ///     expect transitions N       transitions and enter animations unfinished in the last frame
    const W3 = struct {
        const widgets3 = @import("widgets3.zig");
        const widgets = @import("widgets.zig");

        fn usage(r: *Run, comptime u: []const u8) bool {
            r.fail("usage: " ++ u, .{});
            return true;
        }

        fn step(r: *Run, w: []const []const u8, nth: usize) bool {
            const eq = std.mem.eql;
            const cmd = w[0];
            if (eq(u8, cmd, "resize")) {
                if (w.len != 3) return usage(r, "resize W H");
                const ww = std.fmt.parseFloat(f32, w[1]) catch return usage(r, "resize W H");
                const hh = std.fmt.parseFloat(f32, w[2]) catch return usage(r, "resize W H");
                begin(r);
                const scale = windows.scaleFromEnv();
                backend.size = .{ .w = ww, .h = hh };
                backend.size_pixels = .{ .w = ww * scale, .h = hh * scale };
                dvui.refresh(null, @src(), null);
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "window_focus")) {
                if ((w.len != 2 and w.len != 3) or !(eq(u8, w[1], "true") or eq(u8, w[1], "false"))) return usage(r, "window_focus true|false [SEL]");
                const win = if (w.len == 3) r.pick(w[2], nth) orelse return true else @import("windows.zig").mainWindow(r.tree);
                begin(r);
                widgets3.setFocus(&walker, win, eq(u8, w[1], "true"));
                dvui.refresh(null, @src(), null);
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "motion")) {
                if (w.len != 2 or !(eq(u8, w[1], "reduce") or eq(u8, w[1], "full") or eq(u8, w[1], "no-preference"))) return usage(r, "motion reduce|full");
                begin(r);
                walker.w3.reduced_motion = eq(u8, w[1], "reduce");
                dvui.refresh(null, @src(), null);
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "quit")) {
                if (w.len != 1) return usage(r, "quit");
                begin(r);
                if (widgets3.quitSubs(&walker, "system") == 0) {
                    r.fail("no on_quit subscription", .{});
                    return true;
                }
                // Outside the frame, as the window loop runs them before the exit.
                _ = walker.dispatchQueued(E);
                dvui.refresh(null, @src(), null);
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "advance")) {
                // E8: the simulation's clock (tasks.zig) and DVUI's frame clock move together.
                if (w.len != 2) return usage(r, "advance MS");
                const n = std.fmt.parseInt(u32, w[1], 10) catch return usage(r, "advance MS");
                if (n % 100 != 0) {
                    r.fail("advance under DVUI moves in frames of 100 ms: MS a multiple of 100", .{});
                    return true;
                }
                begin(r);
                _ = tasks.command(r.tree, w);
                for (0..@min(n / 100, 1000)) |_| _ = dvui.testing.step(frame) catch |err| {
                    r.fail("DVUI frame failed: {s}", .{@errorName(err)});
                    return true;
                };
                frameStep(r);
                finishTimed(r);
                return true;
            }
            if (eq(u8, cmd, "frames")) {
                if (w.len != 2) return usage(r, "frames N");
                const k = std.fmt.parseInt(u32, w[1], 10) catch return usage(r, "frames N");
                begin(r);
                for (0..@min(k, 1000)) |_| _ = dvui.testing.step(frame) catch |err| {
                    r.fail("DVUI frame failed: {s}", .{@errorName(err)});
                    return true;
                };
                r.events += walker.ran.items.len;
                r.afterStep();
                return true;
            }
            if (eq(u8, cmd, "range")) {
                if (w.len != 4) return usage(r, "range SEL LO HI [@n]");
                const h = r.target(w[1], nth, "change") orelse return true;
                const n = r.tree.node(h);
                if (n.kind != .range) {
                    r.fail("{s} is not a range", .{w[1]});
                    return true;
                }
                const lo = std.fmt.parseFloat(f64, w[2]) catch return usage(r, "range SEL LO HI [@n]");
                const hi = std.fmt.parseFloat(f64, w[3]) catch return usage(r, "range SEL LO HI [@n]");
                begin(r);
                var it = std.mem.tokenizeAny(u8, n.value.items, " \t");
                const v0 = std.fmt.parseFloat(f64, it.next() orelse "") catch n.style.lo;
                const v1 = std.fmt.parseFloat(f64, it.next() orelse "") catch n.style.hi;
                const a0 = widgets3.rangePoint(&walker, h, v0) orelse {
                    r.fail("node {d} (range) was not walked", .{h});
                    return true;
                };
                B2a.dragPath(r, a0, widgets3.rangePoint(&walker, h, lo).?);
                const b0 = widgets3.rangePoint(&walker, h, v1).?;
                B2a.dragPath(r, b0, widgets3.rangePoint(&walker, h, hi).?);
                require(r, h, "change");
                finish(r);
                return true;
            }
            return false;
        }

        fn expect(r: *Run, w: []const []const u8, nth: usize) bool {
            _ = nth;
            const eq = std.mem.eql;
            if (eq(u8, w[0], "transitions") and w.len == 2) {
                const want = std.fmt.parseInt(u32, w[1], 10) catch return usage(r, "expect transitions N");
                if (walker.w3.running != want) r.fail("transitions: expected {d}, got {d}", .{ want, walker.w3.running });
                return true;
            }
            return false;
        }
    };

    // ---------------------------------------------- batch 2A: widgets 2 and culling

    /// Driver lines for the widgets of batch 2A and culled lists (`widgets.zig`,
    /// `cull.zig`). Pointer steps go through DVUI as the others do.
    const B2a = struct {
        const widgets = @import("widgets.zig");
        const cull = @import("cull.zig");
        var top: struct { item: u32 = NONE, gen: u32 = 0, y: f32 = 0, offset: f32 = 0 } = .{};
        var bench_ns: u64 = 0;
        var bench_max: u64 = 0;
        var bench_min: u64 = 0;
        var bench_frames: u64 = 0;
        /// The last `bench_key`: time and event bytes per key.
        var key_ns: u64 = 0;
        var key_sent: u64 = 0;

        fn threadCpuNs() u64 {
            var ts: std.c.timespec = undefined;
            _ = std.c.clock_gettime(.THREAD_CPUTIME_ID, &ts);
            return @intCast(@as(i128, ts.sec) * std.time.ns_per_s + ts.nsec);
        }
        /// WR1: the work of the last `bench` and of the one before (`expect bench_work`).
        var work_last: ?Work = null;
        var work_prev: ?Work = null;

        /// WR1: the work of the walk and the dispatch, as counts that do not depend on the
        /// machine's load (a wall-time ratio of two benches failed under load; BOINK_CONSOLIDATE
        /// WR1). Totals since the start; `minus` gives a bench's. The engine's counts only in a
        /// spec host (`E.Core.COUNTERS`), the layout's only with Taffy (not BOINK_LAYOUT=dvui).
        const Work = struct {
            frames: u64 = 0,
            walked: u64 = 0,
            dispatched: u64 = 0,
            tree_ops: u64 = 0,
            hole_calls: u64 = 0,
            updates: u64 = 0,
            layout_runs: u64 = 0,
            laid_out: u64 = 0,
            measures: u64 = 0,
            restyles: u64 = 0,

            fn read(r: *Run) Work {
                var k: Work = .{
                    .walked = walker.stats.walked,
                    .dispatched = walker.stats.dispatched,
                    .restyles = walker.styler.stats.restyles,
                };
                if (E.Core.COUNTERS) {
                    const c = E.Core.counts();
                    k.tree_ops = OPS_DONE + r.tree.ops;
                    k.hole_calls = c.calls;
                    k.updates = c.updates;
                }
                if (walk.place.stats(&walker)) |st| {
                    k.layout_runs = st.runs;
                    k.laid_out = st.nodes;
                    k.measures = st.measures;
                }
                return k;
            }

            fn minus(a: Work, b: Work) Work {
                var d: Work = undefined;
                inline for (comptime std.meta.fieldNames(Work)) |name| @field(d, name) = @field(a, name) - @field(b, name);
                return d;
            }

            fn say(k: Work) void {
                print("work: {d} frames", .{k.frames});
                inline for (comptime std.meta.fieldNames(Work)[1..]) |name| print(", {s} {d}", .{ name, @field(k, name) });
                print("\n", .{});
            }
        };

        fn usage(r: *Run, comptime u: []const u8) bool {
            r.fail("usage: " ++ u, .{});
            return true;
        }

        fn num(r: *Run, s: []const u8) ?f32 {
            return std.fmt.parseFloat(f32, s) catch {
                r.fail("not a number: {s}", .{s});
                return null;
            };
        }

        fn rel(rect: dvui.Rect.Physical, dx: f32, dy: f32) dvui.Point.Physical {
            return .{ .x = if (dx < 0) rect.x + rect.w + dx else rect.x + dx, .y = if (dy < 0) rect.y + rect.h + dy else rect.y + dy };
        }

        fn clickTag(r: *Run, tag: []const u8, b: dvui.enums.Button) void {
            const td = dvui.tagGet(tag) orelse return r.fail("no DVUI widget tagged {s} (not shown)", .{tag});
            _ = dvui.currentWindow().addEventMouseMotion(.{ .pt = td.rect.center() }) catch {};
            dvui.testing.click(b) catch {};
            settle(r);
        }

        fn motion(p: dvui.Point.Physical) void {
            _ = dvui.currentWindow().addEventMouseMotion(.{ .pt = p }) catch {};
        }

        fn button(b: dvui.enums.Button, a: dvui.Event.Mouse.Action) void {
            _ = dvui.currentWindow().addEventMouseButton(b, a) catch {};
        }

        /// A press at `p0`, the pointer to `p1` in 4 moves (a frame after each), a release.
        fn dragPath(r: *Run, p0: dvui.Point.Physical, p1: dvui.Point.Physical) void {
            motion(p0);
            button(.left, .press);
            settle(r);
            for (1..5) |k| {
                const t: f32 = @as(f32, @floatFromInt(k)) / 4;
                motion(.{ .x = p0.x + (p1.x - p0.x) * t, .y = p0.y + (p1.y - p0.y) * t });
                settle(r);
            }
            button(.left, .release);
            settle(r);
        }

        /// A select (`h`, named `what` in a failure): open it, click the option with `key`.
        /// Tabs and radio groups: click the tab or the option. `change` must run.
        fn pickKey(r: *Run, h: u32, what: []const u8, key_: []const u8) void {
            const kind = r.tree.node(h).kind;
            var k: usize = 0;
            var found: u32 = NONE;
            var c = r.tree.node(h).first;
            while (c != NONE) : (c = r.tree.node(c).next) {
                const ck = r.tree.node(c).kind;
                if (ck != .option and ck != .tab) continue;
                if (std.mem.eql(u8, r.tree.node(c).style.key orelse "", key_)) {
                    found = c;
                    break;
                }
                k += 1;
            }
            if (found == NONE) return r.fail("{s} has no option or tab with key \"{s}\"", .{ what, key_ });
            begin(r);
            var buf: [32]u8 = undefined;
            if (kind == .select) {
                if (!pointAt(r, h)) return;
                dvui.testing.click(.left) catch {};
                settle(r);
                clickTag(r, std.fmt.bufPrint(&buf, "n{d}o{d}", .{ h, k }) catch unreachable, .left);
            } else clickTag(r, std.fmt.bufPrint(&buf, "n{d}", .{found}) catch unreachable, .left);
            require(r, h, "change");
            finish(r);
        }

        fn scrollOf(r: *Run, h: u32) ?*cull.Scroll {
            return cull.scrollState(&walker, h) orelse {
                r.fail("node {d} ({s}) is not a walked scroll", .{ h, r.tree.tagOf(h) });
                return null;
            };
        }

        fn listOf(r: *Run, sc: *cull.Scroll) ?*cull.List {
            if (sc.list == NONE) {
                r.fail("the scroll culls no list (fewer than {d} items)", .{cull.MIN_ITEMS});
                return null;
            }
            return cull.listState(&walker, sc.list) orelse {
                r.fail("the scroll's list was not walked", .{});
                return null;
            };
        }

        /// The top of item `it` relative to the scroll's viewport (logical), from its tag.
        fn itemY(r: *Run, sc: *cull.Scroll, l: *cull.List, it: u32) ?f32 {
            var buf: [16]u8 = undefined;
            const td = dvui.tagGet(tagOf(it, &buf)) orelse {
                r.fail("item {d} is not walked (culled)", .{it});
                return null;
            };
            // The tag rect includes the gap margin of every walked item but the first.
            var y = td.rect.y / sc.scale;
            if (l.items.items.len > l.first and l.items.items[l.first] != it) y += r.tree.node(sc.list).style.gap;
            const vp = if (sc.dir == .vertical) sc.si.viewport.y else sc.si.viewport.x;
            return y - sc.inner.y / sc.scale - vp;
        }

        fn timedFrame() anyerror!dvui.App.Result {
            const t0 = roc.sched.now();
            const res = try frame();
            const dt = roc.sched.now() - t0;
            bench_ns += dt;
            bench_max = @max(bench_max, dt);
            bench_min = if (bench_frames == 0) dt else @min(bench_min, dt);
            bench_frames += 1;
            return res;
        }

        fn step(r: *Run, w: []const []const u8, nth: usize) bool {
            const eq = std.mem.eql;
            const cmd = w[0];
            if (eq(u8, cmd, "press") or eq(u8, cmd, "context") or eq(u8, cmd, "hover")) {
                // A left click, a right click, or the pointer over the node; no event required.
                if (w.len != 2) return usage(r, "press|context|hover SEL [@n]");
                const h = r.pick(w[1], nth) orelse return true;
                begin(r);
                if (!pointAt(r, h)) return true;
                if (!eq(u8, cmd, "hover")) dvui.testing.click(if (eq(u8, cmd, "press")) .left else .right) catch {};
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "stroke")) {
                // EV8: a press at (X0, Y0), N moves to (X1, Y1) in one frame, a release: one
                // `pointermove` with N samples.
                if (w.len != 7) return usage(r, "stroke SEL X0 Y0 X1 Y1 N [@n] (from the tag rect's corner)");
                const h = r.pick(w[1], nth) orelse return true;
                var v: [5]f32 = undefined;
                for (&v, w[2..7]) |*x, s| x.* = num(r, s) orelse return true;
                begin(r);
                const rect = rectOf(r, h) orelse return true;
                const p0 = rel(rect, v[0], v[1]);
                const p1 = rel(rect, v[2], v[3]);
                motion(p0);
                button(.left, .press);
                settle(r);
                const n: usize = @intFromFloat(@max(1, @min(v[4], 64)));
                for (1..n + 1) |k| {
                    const t: f32 = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(n));
                    motion(.{ .x = p0.x + (p1.x - p0.x) * t, .y = p0.y + (p1.y - p0.y) * t });
                }
                settle(r);
                button(.left, .release);
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "drag")) {
                if (w.len != 6) return usage(r, "drag SEL X0 Y0 X1 Y1 [@n] (from the tag rect's corner; negative: from the far edge)");
                const h = r.pick(w[1], nth) orelse return true;
                var v: [4]f32 = undefined;
                for (&v, w[2..6]) |*x, s| x.* = num(r, s) orelse return true;
                begin(r);
                const rect = rectOf(r, h) orelse return true;
                dragPath(r, rel(rect, v[0], v[1]), rel(rect, v[2], v[3]));
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "slide")) {
                // A drag of the knob from its place to the value (DVUI's slider, phase 15).
                if (w.len != 3) return usage(r, "slide SEL NUMBER [@n]");
                const h = r.target(w[1], nth, "change") orelse return true;
                const n = r.tree.node(h);
                if (n.kind != .slider) return false;
                const want = std.fmt.parseFloat(f64, w[2]) catch {
                    r.fail("not a number: {s}", .{w[2]});
                    return true;
                };
                const span = n.style.hi - n.style.lo;
                if (span <= 0) {
                    r.fail("the slider has no range", .{});
                    return true;
                }
                begin(r);
                const p0 = widgets.sliderPoint(&walker, h, (n.number - n.style.lo) / span) orelse {
                    r.fail("node {d} (slider) was not walked", .{h});
                    return true;
                };
                const p1 = widgets.sliderPoint(&walker, h, (want - n.style.lo) / span).?;
                dragPath(r, p0, p1);
                require(r, h, "change");
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "pick")) {
                // A select: open it, click the choice. Tabs and radio groups: click the tab or the option.
                if (w.len != 3) return usage(r, "pick SEL KEY [@n]");
                const h = r.target(w[1], nth, "change") orelse return true;
                const kind = r.tree.node(h).kind;
                if (kind != .select and kind != .tabs and kind != .radio_group) return false;
                pickKey(r, h, w[1], w[2]);
                return true;
            }
            if (eq(u8, cmd, "drop")) {
                // Batch 3B: files dropped at the center of the node (`on_files`, else the
                // window's `on_files_dropped`), as the window host's SDL drop events.
                if (w.len != 3) return usage(r, "drop SEL \"path\npath\" [@n]");
                const h = r.pick(w[1], nth) orelse return true;
                begin(r);
                const rect = rectOf(r, h) orelse return true;
                if (!widgets.dropFiles(&walker, dvui.currentWindow(), NONE, rect.center(), w[2])) r.fail("nobody took the dropped files", .{});
                dvui.refresh(null, @src(), null);
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "compose")) {
                // IME preedit text (selected) for the focused widget.
                if (w.len != 2) return usage(r, "compose \"text\"");
                begin(r);
                _ = dvui.currentWindow().addEventText(.{ .text = w[1], .selected = true }) catch {};
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "burst")) {
                if (w.len < 2) return usage(r, "burst KEY|=TEXT ...");
                begin(r);
                for (w[1..]) |x| if (x[0] == '=') dvui.testing.writeText(x[1..]) catch r.fail("DVUI text failed", .{}) else key(r, x);
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "scroll")) {
                if (w.len != 3) return usage(r, "scroll SEL PX [@n]");
                const h = r.pick(w[1], nth) orelse return true;
                const px = num(r, w[2]) orelse return true;
                const sc = scrollOf(r, h) orelse return true;
                begin(r);
                if (sc.dir == .vertical) sc.si.viewport.y = px else sc.si.viewport.x = px;
                dvui.refresh(null, @src(), null);
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "wheel")) {
                if (w.len != 3) return usage(r, "wheel SEL TICKS [@n]");
                const h = r.pick(w[1], nth) orelse return true;
                const t = num(r, w[2]) orelse return true;
                begin(r);
                if (!pointAt(r, h)) return true;
                _ = dvui.currentWindow().addEventMouseWheel(t, .vertical, null) catch {};
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "mark_top")) {
                // The first visible item of a culled list and its place in the viewport.
                if (w.len != 2) return usage(r, "mark_top SEL [@n]");
                const h = r.pick(w[1], nth) orelse return true;
                const sc = scrollOf(r, h) orelse return true;
                const l = listOf(r, sc) orelse return true;
                const it = l.anchors[0].h;
                top = .{ .item = it, .gen = r.tree.node(it).gen, .y = itemY(r, sc, l, it) orelse return true, .offset = if (sc.dir == .vertical) sc.si.viewport.y else sc.si.viewport.x };
                var txt: std.ArrayList(u8) = .empty;
                defer txt.deinit(gpa);
                r.tree.textOf(it, &txt);
                print("mark_top: item n{d} \"{s}\" at {d:.1}\n", .{ it, txt.items, top.y });
                return true;
            }
            if (eq(u8, cmd, "bench_key")) {
                if (w.len != 3) return usage(r, "bench_key TEXT N");
                const n = std.fmt.parseInt(u32, w[2], 10) catch return usage(r, "bench_key TEXT N");
                begin(r);
                const allocs = roc.frame_allocs;
                const bytes = roc.frame_bytes;
                const sent = walker.stats.sent_bytes;
                var total_ns: u64 = 0;
                var max_ns: u64 = 0;
                for (0..n) |_| {
                    const t0 = threadCpuNs();
                    dvui.testing.writeText(w[1]) catch return usage(r, "bench_key TEXT N");
                    for (0..2) |_| _ = dvui.testing.step(frame) catch |e| {
                        r.fail("frame failed: {s}", .{@errorName(e)});
                        return true;
                    };
                    const dt = threadCpuNs() - t0;
                    total_ns += dt;
                    max_ns = @max(max_ns, dt);
                }
                key_ns = total_ns / @max(n, 1);
                key_sent = (walker.stats.sent_bytes - sent) / @max(n, 1);
                std.debug.print("bench_key: {d} us on average, {d} us at most ({s}); {d} bytes sent, {d} Roc allocations of {d} bytes per key\n", .{
                    key_ns / 1000, max_ns / 1000, @tagName(@import("builtin").mode), key_sent, (roc.frame_allocs - allocs) / @max(n, 1), (roc.frame_bytes - bytes) / @max(n, 1),
                });
                settle(r);
                finish(r);
                return true;
            }
            if (eq(u8, cmd, "bench")) {
                // N frames with nothing to do but the walk (each forced by a refresh).
                if (w.len != 2) return usage(r, "bench N");
                const n = std.fmt.parseInt(u32, w[1], 10) catch return usage(r, "bench N");
                bench_min = 0;
                bench_ns = 0;
                bench_max = 0;
                bench_frames = 0;
                const lay0 = walk.place.stats(&walker);
                layouts_at = if (lay0) |st| st.runs else 0;
                const work0 = Work.read(r);
                for (0..n) |_| {
                    dvui.refresh(null, @src(), null);
                    _ = dvui.testing.step(timedFrame) catch |e| {
                        r.fail("frame failed: {s}", .{@errorName(e)});
                        return true;
                    };
                }
                // The work of the N frames only (the settle after them is not timed either).
                var work = Work.read(r).minus(work0);
                work.frames = bench_frames;
                work_prev = work_last;
                work_last = work;
                settle(r);
                const avg = if (bench_frames > 0) bench_ns / bench_frames else 0;
                print("bench: {d} frames, walk + dispatch {d} us on average, {d} us fastest, {d} us at most ({s})\n", .{ bench_frames, avg / 1000, bench_min / 1000, bench_max / 1000, @tagName(@import("builtin").mode) });
                work.say();
                // CSS M3: the Taffy layout's share in these frames.
                if (walk.place.stats(&walker)) |st| if (lay0) |s0| {
                    const ns = st.ns - s0.ns;
                    print("layout: {d} runs, {d} nodes laid out, {d} measures, {d:.3} ms in all, {d:.1} us per frame\n", .{ st.runs - s0.runs, st.nodes - s0.nodes, st.measures - s0.measures, @as(f64, @floatFromInt(ns)) / 1e6, @as(f64, @floatFromInt(ns)) / 1e3 / @as(f64, @floatFromInt(@max(bench_frames, 1))) });
                };
                return true;
            }
            return false;
        }

        fn expect(r: *Run, w: []const []const u8, nth: usize) bool {
            const eq = std.mem.eql;
            const what = w[0];
            if (eq(u8, what, "shown") and w.len == 3) {
                // The node was walked (drawn) in the last frame.
                const h = r.pick(w[1], nth) orelse return true;
                const got = walker.seen.contains(h);
                if (got != eq(u8, w[2], "true")) r.fail("{s} shown: expected {s}, got {}", .{ w[1], w[2], got });
                return true;
            }
            if (eq(u8, what, "range") and w.len == 5) {
                const h = r.pick(w[1], nth) orelse return true;
                const sc = scrollOf(r, h) orelse return true;
                const l = listOf(r, sc) orelse return true;
                var got: [3]u32 = undefined;
                // END may be `*` (any: it depends on the layout).
                for (w[2..5], &got, 0..) |t, *g, k| g.* = if (k == 1 and eq(u8, t, "*")) l.shown[1] else std.fmt.parseInt(u32, t, 10) catch return usage(r, "expect range SEL START END LEN");
                if (!l.heard or l.shown[0] != got[0] or l.shown[1] != got[1] or l.shown[2] != got[2]) r.fail("places in view of {s}: expected {d} {d} of {d}, got {d} {d} of {d}", .{ w[1], got[0], got[1], got[2], l.shown[0], l.shown[1], l.shown[2] });
                return true;
            }
            if ((eq(u8, what, "culled") and w.len == 4) or (eq(u8, what, "walked_max") and w.len == 3) or (eq(u8, what, "offset") and w.len == 3) or (eq(u8, what, "top_kept") and w.len == 2) or (eq(u8, what, "offset_kept") and w.len == 2)) {
                const h = r.pick(w[1], nth) orelse return true;
                const sc = scrollOf(r, h) orelse return true;
                if (eq(u8, what, "offset")) {
                    const px = num(r, w[2]) orelse return true;
                    const got = if (sc.dir == .vertical) sc.si.viewport.y else sc.si.viewport.x;
                    if (@abs(got - px) > 0.5) r.fail("offset of {s}: expected {d}, got {d}", .{ w[1], px, got });
                    return true;
                }
                if (eq(u8, what, "offset_kept")) {
                    // The scroll offset is the one at `mark_top`.
                    const got = if (sc.dir == .vertical) sc.si.viewport.y else sc.si.viewport.x;
                    if (@abs(got - top.offset) > 0.5) r.fail("offset of {s}: {d:.1} at the mark, {d:.1} now", .{ w[1], top.offset, got });
                    return true;
                }
                const l = listOf(r, sc) orelse return true;
                if (eq(u8, what, "culled")) {
                    const a = std.fmt.parseInt(usize, w[2], 10) catch return usage(r, "expect culled SEL FIRST LAST");
                    const b = std.fmt.parseInt(usize, w[3], 10) catch return usage(r, "expect culled SEL FIRST LAST");
                    if (a != l.first or b != l.last) r.fail("walked items of {s}: expected {d}..{d}, got {d}..{d} of {d}", .{ w[1], a, b, l.first, l.last, l.items.items.len });
                } else if (eq(u8, what, "walked_max")) {
                    const m = std.fmt.parseInt(usize, w[2], 10) catch return usage(r, "expect walked_max SEL N");
                    if (l.walked > m) r.fail("walked items of {s}: {d}, more than {d}", .{ w[1], l.walked, m });
                } else {
                    if (top.item == NONE) return usage(r, "mark_top SEL first");
                    if (!r.tree.node(top.item).live or r.tree.node(top.item).gen != top.gen) {
                        r.fail("the marked item is gone", .{});
                        return true;
                    }
                    const y = itemY(r, sc, l, top.item) orelse return true;
                    if (@abs(y - top.y) > 0.5) r.fail("the first visible item moved: from {d:.1} to {d:.1}", .{ top.y, y });
                }
                return true;
            }
            if (eq(u8, what, "bench_work") and w.len == 1) {
                // WR1: the last `bench` against the one before, per frame (E8: 100 playing tweens
                // walk as 100 still ones). Counts, in every build: a frame's work does not change
                // with the machine's load, its wall time does.
                const a = work_last orelse return usage(r, "expect bench_work (after two benches)");
                const b = work_prev orelse return usage(r, "expect bench_work (after two benches)");
                if (a.frames == 0 or b.frames == 0) return usage(r, "expect bench_work (benches of at least one frame)");
                var diff: std.ArrayList(u8) = .empty;
                defer diff.deinit(gpa);
                inline for (comptime std.meta.fieldNames(Work)[1..]) |name| {
                    const x = @field(a, name);
                    const y = @field(b, name);
                    if (x * b.frames != y * a.frames) diff.print(gpa, "; {s} {d} in {d} frames, {d} in {d} before", .{ name, x, a.frames, y, b.frames }) catch roc.guard.fatal("out of memory");
                }
                if (diff.items.len > 0) r.fail("the bench did other work than the bench before{s}", .{diff.items});
                return true;
            }
            if ((eq(u8, what, "key_us") or eq(u8, what, "key_sent")) and w.len == 2) {
                const m = std.fmt.parseInt(u64, w[1], 10) catch return usage(r, "expect key_us|key_sent MAX");
                if (key_ns == 0) r.fail("no bench_key ran", .{}) else if (eq(u8, what, "key_sent")) {
                    if (key_sent > m) r.fail("{d} bytes sent per key, over {d}", .{ key_sent, m });
                } else if (@import("builtin").mode != .debug and key_ns / 1000 > m) r.fail("a key takes {d} us on average, over {d}", .{ key_ns / 1000, m });
                return true;
            }
            if (eq(u8, what, "cached_entries") and w.len == 1) {
                const before = walker.stats.cached_entries;
                dvui.refresh(null, @src(), null);
                _ = dvui.testing.step(frame) catch {};
                if (walker.stats.cached_entries == before) r.fail("no text entry kept its layout", .{});
                return true;
            }
            if (eq(u8, what, "walk_us") and w.len == 2) {
                // The last `bench`'s average; only checked in an optimized host.
                const m = std.fmt.parseInt(u64, w[1], 10) catch return usage(r, "expect walk_us MAX");
                const avg = if (bench_frames > 0) bench_ns / bench_frames / 1000 else 0;
                if (bench_frames == 0) r.fail("no bench ran", .{}) else if (@import("builtin").mode != .debug and avg > m) r.fail("walk + dispatch {d} us on average, over {d}", .{ avg, m });
                return true;
            }
            return false;
        }
    };
};
