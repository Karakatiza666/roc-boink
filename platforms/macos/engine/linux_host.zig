//! The Linux test host of the macOS platform (decision O1, step M0): a real `.boink` macOS
//! app (`examples/macos/*`, built with `--target=x64glibc`) on the engine adapter of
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
//!     type LOC "TEXT"            typing TEXT (ASCII) into a text field: the field gets the
//!                                focus, with the caret at its end, unless it has it; TEXT
//!                                goes in at the caret; `input` with the new value
//!     select LOC N               the field gets the focus (as `type`), then the caret goes to N
//!     caret LOC                  prints `caret focused N` (the caret) or `caret not focused`
//!     advance MS                 the fake clock moves MS; due timers fire in time order
//!     back                       the system Back of a mobile host: `boink_engine_nav_back` is 0 at the first
//!                                entry (prints `back: the app leaves`), else one entry back (`boink_engine_nav_go(-1)`)
//!     navigate "URL"             a push of the host's own (`boink_engine_nav_push`), as a restored entry: no leave guard holds it
//!     tab K                      a tap on tab K of the tab bar (NV11, `boink_engine_nav_tab`); prints `tab: no change` when
//!                                the active tab stays
//!     expect-back N              `boink_engine_nav_back` is N (0 the app leaves, 1 free, 2 held by a leave guard)
//!     expect-current-location "URL"  the router's current entry
//!     close-window [N]           a close request of the main window, or of window N in mount
//!                                order (MS-L1, MS-W2; `boink_engine_close_action`): prints
//!                                `close: event`, `close: ask "Discard unsaved changes?"` or
//!                                `close: the app ends`; a window with no close button fails
//!     status-item "KEY" "ITEM"... a choice in the menu of a `<status-item>` (MS-SI1; the path of
//!                                titles); with no item, a click on one that has no menu
//!     status                     the status items: key, icon, title and menu
//!     dock                       the badge and progress of the Dock icon
//!     reopen                     a click on the Dock icon (MS-H1): `<boink:window
//!                                event="reopen">` hears it
//!     expect-running             the app has not ended, and it has a window in sight or stays
//!                                without one (a hidden window)
//!     windows                    the windows in mount order (MS-W2): `window N "TITLE"` and the
//!                                words `main`, `key`, `closable`, `edited`, `hidden`. A window
//!                                that opens, or that `ctx.focus!` reaches, is the key window
//!     quit                       Mod+Q: the steps of `boink_engine_quit_step`, each on a `quit:` line
//!                                (`event`, `ask "..."`, `waiting`, `canceled`, `done`)
//!     answer "TITLE"             Discard or Cancel on the sheet "Discard unsaved changes?"
//!     scroll LOC FIRST COUNT     a lazy list: the places [FIRST, FIRST + COUNT) are mounted (the
//!                                host's range; this host has no layout)
//!     socket ID WHAT NUM "BYTES"  what the host tells of a WebSocket (`boink_engine_socket`)
//!
//! A `list` with `column` children is a table (MC-S18): its rows are its other element
//! children, and a spec's `click` on a column (`role columnheader "TITLE"`) is a click on its
//! header: `sort` at the list (`sortClick`). A list keeps the table's selection (MC-S19): a
//! `click` on a row selects it (`:mods "Shift"` and `"Primary"` too, `rowClick`), `dblclick`
//! activates it, `press "Enter"` activates the selected rows of the last list clicked, and
//! `host "select-rows" "#ID" PLACE...` selects places that need not be mounted.
//! With `reorder` on a list, `host "drag-row" "#ID" PLACE GAP` drags the row at PLACE before
//! the row at GAP (MC-S20, `dragRowStep`): `reorder` at the list.
//! `tiles` are a table too (MC-S22, Tiles.swift): each row is a tile, lazy as a list's rows, with
//! the selection and activate of a list; spec roles `list` and `cell`.
//! An `outline` is a table too (MC-S21, Outline.swift): its rows are the rows it shows, with the
//! selection, activate and columns of a list. `press "ArrowRight"` and `"ArrowLeft"` at the
//! outline of the last row click send `toggle` to the selected branch rows (`outlineKey`).
//!     reply ID STATUS "BODY"     the host's answer of HTTP request ID (`boink_engine_http_done`);
//!                                an answer of a request not waited for any more is dropped
//!     left                       the outro of every leaving block ended (LEAVE order):
//!                                `boink_engine_left` for each, which must remove its nodes
//!     left late                  the same for the blocks that revived since: each call must
//!                                be a no-op (it returns 0 and makes no record)
//!     host-parts                 `boink_engine_host`, before `start`: `$ROC_ASSETS`, `$BOINK_SAVES_DIR`, a fake
//!                                text engine, gamepads, motors and a focus that write `host:` lines
//!     input WHAT ID [X Y Z W]    `boink_engine_input` (WHAT as `BOINK_INPUT_*`, in small letters)
//!     place NAME X Y W H         `boink_engine_surface_place`; prints its result
//!     pads [DEVICE MODEL FAMILY RUMBLE BUTTONS]  the one gamepad, or none
//!     labels "KEY\tLABEL\n..."   `boink_engine_key_labels`
//!     tape FILE                  `boink_engine_test_tape`, before `start`, which then takes the flags of the tape
//!     tape-play N                the tape to its end, in frames of 16 ms: N turns, each with the command list
//!                                of the recording
//!     app WHAT [MS]              `boink_engine_app`: shown, hidden, audio-lost, audio-back, audio-device, flush
//!     dump                       the tree, structure only (no sizes; decision O5)
//!     render                     the static render (`View.render`) of the model
//!     dev MS                     dev mode (`boink dev`, engine/dev.zig) for at most MS ms: a
//!                                poll every 25 ms; a markup swap prints `dev swap`, its `=`
//!                                line and the tree (`dump`); SIGTERM saves the state (no
//!                                window place) and ends the run, exit 0. The transcript is
//!                                flushed at each poll that did something
//!
//! The Swift host's step mode does `type`, `select` and `caret` with the field editor
//! (C6: an equal value write leaves the caret where it is); here the caret is a model of
//! it: it moves with what `type` inserts, and stays within the value the engine writes.
//!
//! After each step but `dump`, `render`, `select` and `caret` the transcript has the step,
//! then one `=` line: the records of the step by kind, `views` (elements made in the step
//! that are still there at its end, so the views an applier makes at the batch end, C1; a
//! `list-gap` makes none), `calls` (hole calls) and `blocks` (mounted blocks), then
//! `leaving` (blocks waiting for `left`) when there are any, and `tasks N` (live tasks, M9)
//! when there are any. Then the task trace of the step (`  @MS tN start`, `sleep`, `write
//! (calls N)`, `cancel (why)`, `end`; MS since the start on the fake clock). The scheduler's
//! wake is a TIMER record with the id `BOINK_TASK_TIMER`, so `advance` runs the tasks too.
//! Log lines, convention reports and a fatal error go to the transcript too.
//!
//! Spec mode (step M3): a file whose first line is `test "NAME"` is a spec in the canonical
//! step lines of `packages/spec` (`Emit.driver`, host `macos`: `tests/spec/emit.roc --host
//! macos --driver`), which the other runners read too. The host runs the spec and prints its
//! verdict lines (docs/BOINK_SPECS.md 3.4) on stdout, the `dump` step's tree and the engine's
//! log on stderr. Locators: `role R "NAME"`, `label "T"`, `text "T"`, `css "TAG"` or `css "#ID"`, each with
//! an optional `@N`; the steps are listed at `specStep`. The fake clock fires TIMER records
//! and `every` subscriptions (SUB records) on `advance`, in time order.
//!
//! Corpus (P1, `zig build mobile-parity`): `BOINK_CORPUS=DIR` with `BOINK_CORPUS_VERSION=N`
//! writes the raw batches and the entry calls of a step list to DIR (`Corpus`).
//!
//! Limits: at most 1,000 steps, 10,000 timer fires per `advance`. Exit status: 0 when every
//! step ran, 1 when a step failed (a locator, a dropped event), 2 on a bad step list, 3 on
//! a fatal engine error.
const std = @import("std");
const builtin = @import("builtin");
const engine = @import("root.zig");
const ops = @import("ops.zig");
const anim = @import("anim_eval.zig");
const scene = @import("scene_eval.zig");
const host_parts = @import("parts.zig");
const controls = @import("controls.zig");
const text_mod = @import("text.zig");
const spec_host = @import("spec_host.zig");
const lifecycle = @import("lifecycle.zig");

/// `root.zig` exports the test entries.
pub const boink_test_entries = true;
/// The GPU kinds as on macOS: `libboink_gpu` loaded at run time (`$BOINK_GPU_LIB`, macos-gpu-test).
/// scripts/android-runtime.sh builds this root for Android, which has no GPU path here.
pub const boink_gpu = !builtin.abi.isAndroid();
pub const boink_gpu_load = boink_gpu;
/// The SQLite kinds, on the amalgamation that build.zig compiles into this host.
pub const boink_sqlite = true;
/// The frame loop as on macOS: the steps `frame`, `frame-visible`, `frame-state`, `await-frame`.
pub const boink_frames = boink_gpu;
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

extern fn boink_engine_sockets(ask: *const fn (id: u32, what: u32, num: u64, bytes: ?[*]const u8, len: usize) callconv(.c) void) void;
extern fn boink_engine_socket(id: u32, what: u32, num: u64, bytes: ?[*]const u8, len: usize) void;

// The entries that start a turn. With `BOINK_CORPUS` each call is an intent line (Corpus).
const entry = struct {
    extern fn boink_engine_start(flags: ?[*]const u8, len: usize, start_flags: u32) void;
    extern fn boink_engine_dispatch(block: u64, handler: u32, data: ?[*]const u8, len: usize) u32;
    extern fn boink_engine_timer(id: u32, now_ms: i64) u32;
    extern fn boink_engine_http_done(id: u32, status: u16, head: ?[*]const u8, head_len: usize, body: ?[*]const u8, body_len: usize) void;
    extern fn boink_engine_fire(block: u64, sub: u32, data: ?[*]const u8, len: usize) u32;
    extern fn boink_engine_left(block: u64) u32;
    extern fn boink_engine_lazy_range(block: u64, slot: u32, start: u32, end: u32, view: u32) void;
    extern fn boink_engine_lazy_pin(block: u64, slot: u32, row: u64) void;
};
fn boink_engine_start(flags: ?[*]const u8, len: usize, start_flags: u32) void {
    Corpus.intent("start", .{}, if (flags) |f| f[0..len] else "", null);
    entry.boink_engine_start(flags, len, start_flags);
}
fn boink_engine_dispatch(block: u64, handler: u32, data: ?[*]const u8, len: usize) u32 {
    const r = entry.boink_engine_dispatch(block, handler, data, len);
    Corpus.intent("dispatch", .{ block, handler }, if (data) |d| d[0..len] else "", r);
    return r;
}
fn boink_engine_timer(id: u32, now_ms: i64) u32 {
    const r = entry.boink_engine_timer(id, now_ms);
    Corpus.intent("timer", .{ id, now_ms }, null, r);
    return r;
}
fn boink_engine_http_done(id: u32, status: u16, head: ?[*]const u8, head_len: usize, body: ?[*]const u8, body_len: usize) void {
    entry.boink_engine_http_done(id, status, head, head_len, body, body_len);
    Corpus.intent("reply", .{ id, status }, if (body) |d| d[0..body_len] else "", null);
}
fn boink_engine_fire(block: u64, sub: u32, data: ?[*]const u8, len: usize) u32 {
    const r = entry.boink_engine_fire(block, sub, data, len);
    Corpus.intent("fire", .{ block, sub }, if (data) |d| d[0..len] else "", r);
    return r;
}
fn boink_engine_left(block: u64) u32 {
    const r = entry.boink_engine_left(block);
    Corpus.intent("left", .{block}, null, r);
    return r;
}
/// A lazy each's range and pin are turns of their own (WN8): an intent line each (`range`, `pin`).
fn boink_engine_lazy_range(block: u64, slot: u32, start: u32, end: u32, view: u32) void {
    entry.boink_engine_lazy_range(block, slot, start, end, view);
    Corpus.intent("range", .{ block, slot, start, end, view }, null, null);
}
fn boink_engine_lazy_pin(block: u64, slot: u32, row: u64) void {
    entry.boink_engine_lazy_pin(block, slot, row);
    Corpus.intent("pin", .{ block, slot, row }, null, null);
}
extern fn boink_engine_gpu_surface(name: [*]const u8, len: usize, native: ?*anyopaque, w: u32, h: u32, what: u32) void;
extern fn boink_engine_nav_go(n: i32) u32;
extern fn boink_engine_nav_push(url: [*]const u8, len: usize) void;
extern fn boink_engine_nav_url(len: *usize) [*]const u8;
extern fn boink_engine_nav_back() u32;
extern fn boink_engine_leave_guards() u32;
extern fn boink_engine_close_action(window: u32, guards: u32) u32;
extern fn boink_engine_keep_running(windows: [*]const u32, n: usize, status_items: u32, dock_icon: u32) u32;
extern fn boink_engine_quit_step(windows: [*]const u32, n: usize, guards: u32, index: *u32) u32;
extern fn boink_engine_quit_work() u32;
extern fn boink_engine_nav_tab(k: u32) u32;
extern fn boink_engine_ask(from: *u32, to: *u32, text: *[*]const u8, len: *usize) u32;
extern fn boink_engine_lazy_find(block: u64, slot: u32, key: [*]const u8, len: usize) u32;
extern fn boink_engine_desktop_done(id: u32, status: u16, text: [*]const u8, len: usize) void;
extern fn boink_engine_live_blocks() u32;
extern fn boink_engine_ops(len: *usize) [*]const ops.Op;
extern fn boink_engine_arena(len: *usize) [*]const u8;
extern fn boink_engine_ops_clear() void;
extern fn boink_engine_render(len: *usize) [*]const u8;
extern fn boink_engine_check_report(len: *usize) [*]const u8;
extern fn boink_engine_deinit() void;
extern fn boink_engine_dev_poll() u32;
extern fn boink_engine_dev_save(where: ?[*]const u8, len: usize) void;
extern fn boink_engine_dev_error(len: *usize) [*]const u8;
extern fn boink_engine_test_calls() u32;
extern fn boink_engine_test_check_ns() u64;
extern fn boink_engine_test_trace(len: *usize) [*]const u8;
extern fn boink_engine_test_tasks() u32;
extern fn boink_engine_test_http_sim(on: u32) void;
extern fn boink_engine_test_stub_http(l: [*]const u8, ln: usize, u: [*]const u8, un: usize, status: u32, h: [*]const u8, hn: usize, b: [*]const u8, bn: usize) void;
extern fn boink_engine_test_stub_reject(l: [*]const u8, ln: usize, kind: u32, d: [*]const u8, dn: usize) void;
extern fn boink_engine_test_run_effect(n: u64, len: *usize) [*]const u8;
extern fn boink_engine_test_pending_effects() u32;
extern fn boink_engine_test_worker_pool(n: u32) void;
extern fn boink_engine_test_jobs_run(n: u32, ms: u32) u32;
extern fn boink_engine_test_copies(which: u32) u64;
extern fn boink_engine_test_workers(out: *[10]u64) void;
extern fn boink_engine_test_work_wait(ms: u64) u32;
extern fn boink_engine_work_done() void;
extern fn boink_engine_frame_state() u32;
extern fn boink_engine_host(p: *const host_parts.Parts) void;
extern fn boink_engine_input(what: u32, id: u64, x: f32, y: f32, z: f32, w: f32, time_ns: u64) void;
extern fn boink_engine_surface_place(name: ?[*]const u8, name_len: usize, x: f32, y: f32, w: f32, h: f32) u32;
extern fn boink_engine_pads(list: ?[*]const controls.Pad, count: u32) void;
extern fn boink_engine_key_labels(text: ?[*]const u8, len: usize) void;
extern fn boink_engine_app(what: u32, ms: u32) u32;
extern fn boink_engine_frame_vsync(now_ns: u64, present_ns: u64, scale: f32) void;
extern fn boink_engine_frame_visible(visible: u32) void;
extern fn boink_engine_test_frame_wait(ms: u64) u32;
extern fn boink_engine_test_frame_arrivals() u64;
extern fn boink_engine_test_tape(bytes: [*]const u8, len: usize) u32;
extern fn boink_engine_test_tape_step() u64;
extern fn boink_engine_test_tape_why(turns: u64, len: *usize) [*]const u8;
extern fn boink_engine_test_picture(name: [*]const u8, name_len: usize, path: [*:0]const u8, colours: *u32) u64;
extern fn boink_engine_storage_put(area: u32, k: [*]const u8, kn: usize, v: [*]const u8, vn: usize) void;
extern fn boink_engine_test_files_sim(on: u32) void;
extern fn boink_engine_test_audio_level() f32;
extern fn boink_engine_test_file_add(n: [*]const u8, nn: usize, m: [*]const u8, mn: usize, b: [*]const u8, bn: usize) u32;
extern fn boink_engine_test_storage_get(k: [*]const u8, kn: usize, len: *usize) ?[*]const u8;
extern fn boink_engine_test_saved(n: [*]const u8, nn: usize, len: *usize) ?[*]const u8;

/// HTTP (M12): this host has no transport, every request waits in the engine's simulation
/// (`boink_engine_test_http_sim`, always on), so the real entries are never reached.
export fn boink_host_http_start(_: u32, _: [*]const u8, _: usize, _: [*]const u8, _: usize) void {
    std.process.exit(3);
}
export fn boink_host_http_cancel(_: u32) void {
    std.process.exit(3);
}

/// Storage and picked files (M11, M13): the store stays in the engine (a spec's
/// `local-storage` seeds it), and a save is recorded there (`boink_engine_test_files_sim`,
/// always on): this host has no defaults database and no save panel.
export fn boink_host_storage_write(_: [*]const u8, _: usize, _: [*]const u8, _: usize, _: u32) void {}
export fn boink_host_save(_: u32, _: [*]const u8, _: usize, _: [*]const u8, _: usize, _: [*]const u8, _: usize) void {
    std.process.exit(3);
}

/// The clipboard (kinds 40 and 41): a text of this host's own, empty at the start, answered at
/// once. The last write stays until the next one, as a system clipboard does.
var CLIPBOARD: std.ArrayList(u8) = .empty;

export fn boink_host_clipboard(_: u32, op: u32, text: [*]const u8, text_len: usize, out: *?[*]const u8, out_len: *usize) u32 {
    if (op == 1) {
        CLIPBOARD.clearRetainingCapacity();
        CLIPBOARD.appendSlice(gpa, text[0..text_len]) catch oom();
        return 200;
    }
    // An empty text reads as `Empty`, as on the web and macOS.
    if (CLIPBOARD.items.len == 0) return 7;
    out.* = CLIPBOARD.items.ptr;
    out_len.* = CLIPBOARD.items.len;
    return 200;
}

/// Notifications (kinds 180 and 182): a run records them in the engine; this host gets only
/// those whose permission a spec staged as `ask`, and answers them later (`host-event
/// "notification-permission"`), in the order asked.
var HELD_QUESTIONS: std.ArrayList(u32) = .empty;

export fn boink_host_desktop(id: u32, kind: u32, _: [*]const u8, _: usize) u32 {
    if (kind != 180 and kind != 182) return 3;
    HELD_QUESTIONS.append(gpa, id) catch oom();
    return 0;
}

/// Media (kinds 160 to 169): a test run's engine answers from its stub (`svc_media.zig`: the
/// captures, levels, recordings and their files, the permission), the same on both spec runners,
/// so this entry is never reached.
export fn boink_host_media(_: u32, _: u32, _: u64, _: [*]const u8, _: usize, _: *?[*]const u8, _: *usize) u32 {
    std.process.exit(3);
}

/// Folder panels and bookmarks (kinds 190 and 195 to 197): no panel here, and a folder's
/// bookmark is its path. The tokens stay until `forget!`, also over a `reload`.
var BOOKMARKS: std.ArrayList([]const u8) = .empty;
var BOOKMARK_ANSWER: std.ArrayList(u8) = .empty;

export fn boink_host_folder(_: u32, op: u32, text_ptr: [*]const u8, text_len: usize, out: *?[*]const u8, out_len: *usize) u32 {
    // A spec picks in the engine (`host-answer "pick-folder"`); without a spec the user
    // dismisses the panel.
    if (op == 190) return 7;
    const text = text_ptr[0..text_len];
    const known: ?usize = for (BOOKMARKS.items, 0..) |path, n| {
        if (std.mem.eql(u8, path, text)) break n;
    } else null;
    BOOKMARK_ANSWER.clearRetainingCapacity();
    switch (op) {
        195 => {
            if (known == null) BOOKMARKS.append(gpa, gpa.dupe(u8, text) catch oom()) catch oom();
            BOOKMARK_ANSWER.appendSlice(gpa, text) catch oom();
        },
        196 => {
            if (known == null) return 7;
            BOOKMARK_ANSWER.print(gpa, "0\t{s}", .{text}) catch oom();
        },
        197 => if (known) |n| gpa.free(BOOKMARKS.swapRemove(n)),
        else => return 3,
    }
    out.* = BOOKMARK_ANSWER.items.ptr;
    out_len.* = BOOKMARK_ANSWER.items.len;
    return 200;
}

/// The files of the spec's setup (`file NAME TYPE TEXT`), which `files` and `drop` pick.
const SetupFile = struct { name: []const u8, mime: []const u8, text: []const u8 };
var SETUP_FILES: std.ArrayList(SetupFile) = .empty;
/// The spec's `args`, for a `reload`.
var SPEC_FLAGS: []const u8 = "";

/// The fake clock of the running step list (`Sink.now`), for `boink_host_now`.
var NOW: ?*const i64 = null;

export fn boink_host_now() i64 {
    return if (NOW) |n| n.* else 1_700_000_000_000;
}

/// The frame clock: the time of the last `frame` step, and 1 ms for an arrival turn.
var FRAME_NOW: u64 = 0;
export fn boink_host_frame_now() u64 {
    return FRAME_NOW + std.time.ns_per_ms;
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

/// The op corpus of a step list (experiments/skip-cross-compile PLAN.md P1; the format is in
/// packages/mobile/boink_mobile.h). `BOINK_CORPUS=DIR` writes DIR/turns.bin (each batch that
/// `sync` reads, before the clear) and DIR/intents.txt (the steps and the turn entries, each
/// line after the number of turns before it); `BOINK_CORPUS_VERSION` is the wire version.
const Corpus = struct {
    var on = false;
    var turns: u32 = 0;
    var bin: std.ArrayList(u8) = .empty;
    var txt: std.ArrayList(u8) = .empty;

    fn u32le(v: u32) void {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, v, .little);
        bin.appendSlice(gpa, &b) catch oom();
    }

    fn turn(o: []const ops.Op, arena: []const u8) void {
        if (!on) return;
        u32le(@intCast(o.len));
        u32le(@intCast(arena.len));
        // Each field little-endian, in order: the record bytes of boink_engine.h (48 bytes).
        const info = @typeInfo(ops.Op).@"struct";
        for (o) |op| inline for (info.field_names, info.field_types) |name, T| {
            var w: [@sizeOf(T)]u8 = undefined;
            std.mem.writeInt(T, &w, @field(op, name), .little);
            bin.appendSlice(gpa, &w) catch oom();
        };
        bin.appendSlice(gpa, arena) catch oom();
        turns += 1;
    }

    /// `TURN WHAT ARGS ["BYTES"] [-> RESULT]`; BYTES escape `"`, `\` and each byte outside 0x20..0x7e as `\xNN`.
    fn intent(what: []const u8, args: anytype, bytes: ?[]const u8, result: ?u32) void {
        if (!on) return;
        txt.print(gpa, "{d} {s}", .{ turns, what }) catch oom();
        inline for (args) |x| txt.print(gpa, " {d}", .{x}) catch oom();
        if (bytes) |b| {
            txt.appendSlice(gpa, " \"") catch oom();
            for (b) |c| switch (c) {
                '"', '\\' => txt.print(gpa, "\\{c}", .{c}) catch oom(),
                0x20...0x21, 0x23...0x5b, 0x5d...0x7e => txt.append(gpa, c) catch oom(),
                else => txt.print(gpa, "\\x{x:0>2}", .{c}) catch oom(),
            };
            txt.append(gpa, '"') catch oom();
        }
        if (result) |r| txt.print(gpa, " -> {d}", .{r}) catch oom();
        txt.append(gpa, '\n') catch oom();
    }

    fn step(line: []const u8) void {
        intent("step", .{}, line, null);
    }

    fn write(dir: []const u8, version: u32) bool {
        var head: [12]u8 = "BMOB".* ++ @as([8]u8, undefined);
        std.mem.writeInt(u32, head[4..8], version, .little);
        std.mem.writeInt(u32, head[8..12], turns, .little);
        return save(dir, "turns.bin", &.{ &head, bin.items }) and save(dir, "intents.txt", &.{txt.items});
    }

    fn save(dir: []const u8, name: []const u8, parts: []const []const u8) bool {
        const path = std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ dir, name }, 0) catch oom();
        const f = std.c.fopen(path, "wb") orelse return false;
        var ok = true;
        for (parts) |p| ok = ok and std.c.fwrite(p.ptr, 1, p.len, f) == p.len;
        return std.c.fclose(f) == 0 and ok;
    }
};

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

/// An element that takes files in an app whose grants do not allow them (the Mac applier's text).
fn refuseElement(name: []const u8) noreturn {
    var buf: [200]u8 = undefined;
    const message = std.fmt.bufPrint(&buf, "<{s}> needs Grant.files in the grants of the app", .{name}) catch "an element needs Grant.files";
    boink_host_fatal(message.ptr, message.len);
}

/// Spec mode: the transcript goes to stderr, stdout has the verdict lines only.
var SPEC = false;
var VIOLATIONS: u32 = 0;
/// `BOINK_TIME=1`: each event's engine and sink times go to stderr (`time EVENT engine_us N
/// sync_us N`), for the benchmark notes (tests/macos/bench.md); the transcript is unchanged.
var TIME = false;
/// `BOINK_NOCHECK=1`: the engine starts without the convention check (a release build's
/// turns), for the same timings; a spec's `expect-law` then checks nothing.
var NOCHECK = false;

fn monoNs() i64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, ts.sec) * 1_000_000_000 + ts.nsec;
}

fn errPrint(comptime f: []const u8, args: anytype) void {
    var buf: [1024]u8 = undefined;
    const t = std.fmt.bufPrint(&buf, f, args) catch buf[0..];
    _ = std.c.write(2, t.ptr, t.len);
}

export fn boink_host_log(level: u32, ptr: [*]const u8, len: usize) void {
    const what = switch (level) {
        0 => "log",
        1 => "dbg",
        else => "expect failed",
    };
    if (level >= 2) VIOLATIONS += 1;
    if (SPEC) return errPrint("{s}: {s}\n", .{ what, ptr[0..len] });
    print("{s}: {s}\n", .{ what, ptr[0..len] });
}

// ---------------------------------------------------------------------------
// The recording sink: the node tree of the records, and their counts
// ---------------------------------------------------------------------------

const PAttr = struct { code: u32, name: []const u8, value: []const u8 };
const Proto = struct { kind: u32, parent: u32, name: []const u8, attrs: []PAttr };
const Handler = struct { proto: u32, index: u32, event: []const u8, mode: u32 };
const Tmpl = struct { protos: []Proto, handlers: []Handler };

/// The AppKit counters that this host models from the table's decisions (Lists.swift), the
/// diagnostics of the animated change (`animatedChangeNone` and its reasons) included.
const AK = enum {
    insertRows,
    removeRows,
    moveRow,
    reload,
    rowsChanged,
    insertAnimated,
    removeAnimated,
    fadeInMarked,
    finishWindowed,
    animatedChangeNone,
    noneDelta,
    noneMarks,
    noneFadedOut,
    // The effect of each animated insert and removal (MAA2), as Lists.swift counts them, in
    // `anim.RowEffect` order.
    insertFade,
    insertSlideUp,
    insertSlideDown,
    insertSlideLeft,
    insertSlideRight,
    insertGap,
    removeFade,
    removeSlideUp,
    removeSlideDown,
    removeSlideLeft,
    removeSlideRight,
    removeGap,
    // The swaps of a container (MAA3), one `CATransition` each, by the type it plays (after
    // the Reduce Motion substitution), in `anim.SwapKind` order (Anim.swift `swapped`).
    transitionFade,
    transitionPush,
    transitionMoveIn,
    transitionReveal,
    // The subtype each swap passed (MAA3), in `anim.Edge` order, and the swaps whose layer was
    // geometry-flipped (`SWAP_LAYER_FLIPPED`).
    transitionFromLeft,
    transitionFromRight,
    transitionFromTop,
    transitionFromBottom,
    swapLayerFlipped,
    // The disclosures of stack children (MAA4a, Anim.swift `disclose`): an animated show and an
    // animated hide, and the disclosures whose animated layout moved a neighbour (a later
    // element child of the stack).
    discloseShow,
    discloseHide,
    discloseNeighbours,
    // The layer plays with a spring timing (MAA4b, Anim.swift `start`: a `CASpringAnimation`
    // per key path), counted once per play.
    springPlay,
    // The starts of a `play:` (K5, Anim.swift `startLoop`): at the batch that made the node, and
    // when Reduce Motion goes off for an endless one.
    playStart,
};

/// Whether a swap container's layer is geometry-flipped, the fact Anim.swift maps the edge by. An
/// NSView's backing layer keeps Core Animation's y-up space (`isGeometryFlipped` false): AppKit
/// flips the drawing of a flipped view, not its layer's geometry. The spec checks it on the Mac
/// (`expect-appkit swapLayerFlipped 0 0`).
const SWAP_LAYER_FLIPPED = false;

/// A container with a swap spec that the batch changed (Anim.swift `Swapping`): the gen of the
/// node, and whether the batch removed children of it and inserted others.
const Swapping = struct { gen: u32, removed: bool = false, inserted: bool = false };

/// A change that a list queues in its batch (`ListBox.Change`): 0 insert, 1 remove, 2 move; `effect`
/// is the animation of a removal (null: none); an insert's is read from the marks at the flush, as
/// Lists.swift `flush` does, by its row `h`.
const TableChange = struct { kind: u8, effect: ?anim.RowEffect, h: u32 = NONE };

/// A LAZY record (`boink_engine.h`): the lazy each of a list.
const LazyRec = struct {
    block: u64,
    slot: u32,
    anchor: u32,
    len: u32,
    start: u32,
    end: u32,
    pin: u32,
    shift: i32,
    range: u32,
    initial: u32,
    overscan: u32,
    stripe: u32,
};

/// The state of a list's table that Lists.swift keeps between its calls, with the same names:
/// `bulk` and `changes` of the batch, `shown` (`shownTotal`), the marks `fade_in` (`fadingIn`,
/// handle and gen), `fading` (rows of a LEAVE record), `faded_out` (the table rows a windowed
/// list's removed fading rows had), the queue, and the window report (`asked`, and the rows in
/// sight that a scroll set).
const Table = struct {
    /// The list's lazy each (WN, the LAZY record): the table has `lazy.len` rows (Lists.swift `lazy`).
    lazy: ?LazyRec = null,
    /// The table row (the place) of each mounted row, as of the last `finishWindowed`: handle, place
    /// (Lists.swift `runs`).
    places: std.ArrayList([2]u32) = .empty,
    /// The range event last sent ("START END LEN PIN"), owned; null before the first.
    sent: ?[]const u8 = null,
    /// The rows of a lazy list that wait for their outro: each keeps its table row (Lists.swift `walkLazyRuns`).
    leavers: u64 = 0,
    realized: bool = false,
    dirty: bool = true,
    windowed: bool = false,
    bulk: bool = false,
    changes: u32 = 0,
    shown: u64 = 0,
    /// A mark: the handle, the gen and the `anim.RowEffect` of the row.
    fade_in: std.ArrayList([3]u32) = .empty,
    fading: std.ArrayList([3]u32) = .empty,
    faded_out: std.ArrayList(u64) = .empty,
    /// The effect of the rows in `faded_out` (one spec per list).
    out_effect: anim.RowEffect = .fade,
    queue: std.ArrayList(TableChange) = .empty,
    /// The table's selection (MC-S19, Lists.swift): the selected places, ascending. A user
    /// change sets it (`rowClick`, `selectRowsStep`), and each batch end shows the app's
    /// `selected` of the mounted rows over it (`showSelected`). Unlike AppKit's, the places do
    /// not move with an insert or a removal: a spec selects again after one.
    selected: std.ArrayList(u32) = .empty,
    /// The place of the last click without Shift: where a Shift click's range starts.
    anchor: ?u32 = null,
    /// An outline's selected rows (handle, gen), so its selection moves with the rows as
    /// AppKit's does when the outline loads them again (MC-S21, `OutlineBox.finish`).
    held: std.ArrayList([2]u32) = .empty,
};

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
    block: u64,
    /// Bumped each time the handle is used again.
    gen: u32,
    /// A top-level node of a block that waits for its outro (LEAVE, until REMOVE or REVIVE).
    leaving: bool = false,
};

const Timer = struct { id: u32, due: i64 };
/// An `every` subscription on the fake clock: fires `boink_engine_fire(block, index)` each `period` ms.
const Every = struct { block: u64, index: u32, period: i64, due: i64 };

/// The accessibility settings a `media` subscription can name (MV-SV20, design 0010 3.8): the feature,
/// its keyword when the setting is on, and the default keyword. Index 0 is reduced motion, whose
/// state is `Sink.reduced` (the motion steps set it).
const AccessFeature = struct { name: []const u8, on: []const u8, off: []const u8 };
const ACCESS_FEATURES = [_]AccessFeature{
    .{ .name = "prefers-reduced-motion", .on = "reduce", .off = "no-preference" },
    .{ .name = "prefers-contrast", .on = "more", .off = "no-preference" },
    .{ .name = "prefers-reduced-transparency", .on = "reduce", .off = "no-preference" },
    .{ .name = "inverted-colors", .on = "inverted", .off = "none" },
};

/// What a `media` subscription reports: the system appearance, the app's state (mobile), or an
/// index into ACCESS_FEATURES.
const MediaFeature = union(enum) { scheme, app_state, access: usize };

/// A `media` subscription. `last` is the keyword it was told last, null before its first report.
const Media = struct { block: u64, index: u32, feature: MediaFeature, last: ?[]const u8 = null };

/// A `<boink:region>` subscription (kind `boink:core.Region`). `told` is the wire it was told last
/// (engine/svc_region.zig), null before its first report.
const RegionSub = struct { block: u64, index: u32, told: ?[*]const u8 = null };

extern fn boink_engine_test_region(id: [*]const u8, len: usize) bool;
extern fn boink_engine_test_region_wire(len: *usize) [*]const u8;

/// A `notification` subscription (`<boink:notification>`, core `Notify`).
const ClickSub = struct { block: u64, index: u32 };
const ReopenSub = struct { block: u64, index: u32 };

/// A `paste` or `open` subscription (`<boink:paste>`, `<boink:open>`).
const FileSub = struct { block: u64, index: u32 };

/// A `<text>` with an `aria-live` attribute; `said` is its text after the last batch (owned),
/// null until the batch that made it ends (Views.swift `announceIfLive`: a new label says nothing).
const LiveText = struct { node: u32, gen: u32, said: ?[]const u8 = null };

/// The names of the files that an `open-files` event keeps while no `open` subscription is
/// mounted; more are refused.
const MAX_KEPT_OPENS = 64;

/// A text pasted where `<boink:paste>` listens that is longer is `too-large`.
const MAX_PASTE_BYTES = 1 << 20;

/// The clicks on notifications that are kept while no `notification` subscription is mounted.
const MAX_KEPT_CLICKS = 16;

/// A `title` subscription (`<boink:title>`, RT10): the text it sets; the last mounted one is the
/// window's title.
const TitleSub = struct { block: u64, index: u32, text: []u8, alive: bool = true };

/// A block of a LEAVE record: its handle and its first and last node.
const Leaving = struct { block: u64, first: u32, last: u32 };

/// Spec mode (step M16): one play of a node, as the Core Animation player of the Swift host
/// plays it (platforms/macos/host/Anim.swift), on the fake clock. `t0` is the clock time
/// (ms) of progress 0, before the delay; `block` the leaving block of an outro.
const Play = struct {
    node: u32,
    gen: u32,
    spec: *const anim.Spec,
    side: anim.Side,
    t0: f64,
    block: u64 = NONE,
    flip: bool = false,
};

/// Spec mode: the `play:` of a node (K5, Anim.swift `AnimLoop`). `t0` is the clock time (ms) of
/// its start, before the delay; null while it does not run (Reduce Motion, or not yet started).
const Loop = struct {
    node: u32,
    gen: u32,
    spec: ?*const anim.Spec = null,
    t0: ?f64 = null,
};

/// A FLIP mark's place before the batch: its index among its parent's children (the Linux
/// host has no layout: a stack of rows, so a move is a change of index).
const FlipFirst = struct { node: u32, gen: u32, index: usize };

const Sink = struct {
    tmpls: std.ArrayList(?Tmpl) = .empty,
    nodes: std.ArrayList(?Node) = .empty,
    gens: std.ArrayList(u32) = .empty,
    timers: std.ArrayList(Timer) = .empty,
    everies: std.ArrayList(Every) = .empty,
    /// The `media` subscriptions, and whether the system appearance is dark (`BOINK_APPEARANCE`,
    /// the `scheme` step).
    medias: std.ArrayList(Media) = .empty,
    /// The accessibility settings of ACCESS_FEATURES that are on, by index (index 0 is `reduced`).
    access: [ACCESS_FEATURES.len]bool = @splat(false),
    regions: std.ArrayList(RegionSub) = .empty,
    /// The `notification` subscriptions, and the data (`ID\x00ACTION`) of the clicks not
    /// yet delivered.
    click_subs: std.ArrayList(ClickSub) = .empty,
    /// The `<boink:window event="reopen">` subscriptions, which the step `reopen` fires.
    reopen_subs: std.ArrayList(ReopenSub) = .empty,
    live_texts: std.ArrayList(LiveText) = .empty,
    clicks: std.ArrayList([]u8) = .empty,
    /// The `paste` subscriptions in SUB order (the newest gets a paste), the `open`
    /// subscriptions, and the setup files opened while none is mounted.
    paste_subs: std.ArrayList(FileSub) = .empty,
    open_subs: std.ArrayList(FileSub) = .empty,
    kept_opens: std.ArrayList([]u8) = .empty,
    refused_opens: usize = 0,
    /// The mounted `title` subscriptions in SUB order.
    titles: std.ArrayList(TitleSub) = .empty,
    /// The title that stopped last in this batch keeps its place: the title that starts next takes it.
    title_gone: ?usize = null,
    dark: bool = false,
    /// The app is in the background (the `app-state` step).
    background: bool = false,
    /// The blocks that wait for `left` (LEAVE, in order), and the handles of those that
    /// revived (REVIVE) since the last `left late`.
    leaving: std.ArrayList(Leaving) = .empty,
    revived: std.ArrayList(u64) = .empty,
    subs: u32 = 0,
    /// The fake clock (ms since the Unix epoch).
    now: i64 = 1_700_000_000_000,
    /// Per step: records by code, elements made (handle, gen), hole calls.
    counts: [TIMER_CANCEL + 1]u32 = @splat(0),
    made: std.ArrayList([2]u32) = .empty,
    calls: u32 = 0,
    /// The element with the focus (handle, gen): a text field or a text area, the window's
    /// first responder of the Swift host. The caret (bytes) is a text field's.
    focus: [2]u32 = .{ NONE, 0 },
    caret: usize = 0,
    /// An input method's composition in the focused text field (MC-S9, the `ime` steps).
    composition: ?Composition = null,
    /// The windowed list row that holds the focus (`focusin` sent, no `focusout` yet;
    /// Lists.swift `focused`).
    focus_row: [2]u32 = .{ NONE, 0 },
    /// The nodes under the pointer that listen for `hover` (handle, gen), outermost first
    /// (`pointer-move`; Hover.swift's `hovered`).
    hovered: std.ArrayList([2]u32) = .empty,
    /// The mounted `dialog` and `sheet` elements (handle, gen) in mount order (`syncModals`).
    modals: std.ArrayList([2]u32) = .empty,
    /// The `window` elements that opened (handle, gen), in mount order: each told its opening
    /// state (`openWindows`).
    opened: std.ArrayList([2]u32) = .empty,
    /// The windows in the order they came to the front (handle, gen): the last one that is
    /// still mounted and visible is the key window (MS-W2, Windows.swift `raised`).
    raised: std.ArrayList([2]u32) = .empty,
    /// A `window` was mounted: the app ends when the last one goes (`syncWindows`).
    had_windows: bool = false,
    /// The `sidebar` and `inspector` elements (handle, gen) and whether each is collapsed now:
    /// its `opening` at the mount, then each toggle (MS-SP1, `syncPanes`).
    pane_states: std.ArrayList(PaneState) = .empty,
    /// The close guard and the quit (MS-L1, lifecycle.zig): the host's sheet "Discard unsaved
    /// changes?" while it is open, the windows the quit under way asked, and the quit's state.
    question: ?Question = null,
    /// The outcome of the last close request (`expect-held`): the window stays (an event, or
    /// the sheet that is open or was canceled), or it closed.
    close_held: bool = false,
    quit_marks: std.ArrayList(QuitMark) = .empty,
    /// The windows (handle, gen) that the user closed while the app stayed.
    closed: std.ArrayList([2]u32) = .empty,
    quit: QuitState = .none,
    /// The quit under way waits for a dialog or sheet of the window it asked (`resumeQuit`).
    quit_waits: bool = false,
    /// The app ends when the `on_quit: Finish` work is done (`endApp`).
    quit_finishing: bool = false,
    /// The pointers that are down (EV7, Pointer.swift `held`), the element that holds the pointer
    /// lock (handle, gen), and the variants of the two engine mutants (`BOINK_LINUX_MUTANT`:
    /// `click-before-action`, `capture-ignored`; scripts/spec-macos.sh).
    held: std.ArrayList(Held) = .empty,
    locked: [2]u32 = .{ NONE, 0 },
    mutant_click_first: bool = false,
    mutant_capture: bool = false,
    /// Spec mode: the animation player (the Swift host's rules, `anim_eval.zig` values).
    /// Off in the step list mode, whose `left` step ends the outros.
    anim_on: bool = false,
    specs: std.StringHashMapUnmanaged(?*anim.Spec) = .empty,
    plays: std.ArrayList(Play) = .empty,
    /// The `play:` of each node that has one (K5); `made_loops` the nodes made in this batch.
    loops: std.ArrayList(Loop) = .empty,
    made_loops: std.ArrayList([2]u32) = .empty,
    /// `BOINK_LINUX_MUTANT=play-reduce`: a `play:` ignores Reduce Motion (the mutant of K5).
    mutant_play_reduce: bool = false,
    flip_first: std.ArrayList(FlipFirst) = .empty,
    /// Leaving blocks with nothing to play: given back after the batch.
    due_left: std.ArrayList(u64) = .empty,
    /// Reduced motion (the `motion` step): a spec without `always` does not play.
    reduced: bool = false,
    /// `BOINK_LINUX_MUTANT=fallback` (the Linux fallback mutant, scripts/spec-macos.sh): the
    /// table model's `animatedChange` always falls through to `noteNumberOfRowsChanged`, the
    /// Swift bug of MA1 (Lists.swift `animatedChange` returning nil). fade-rows.scm must fail.
    mutant_fallback: bool = false,
    /// `BOINK_LINUX_MUTANT=route-dropped|focus-last|blur-silent` (scripts/spec-macos.sh): the
    /// host's own history moves reach no engine (a route change is dropped), a focus request takes
    /// the last match and not the first (the first invalid field), and a field that loses the focus
    /// sends no `blur` (the touch).
    mutant_route: bool = false,
    mutant_focus_last: bool = false,
    mutant_blur: bool = false,
    /// `BOINK_LINUX_MUTANT=lazy-rows` (M11, scripts/spec-macos.sh): the table's row count of a lazy
    /// list is the rows mounted, not `len` (Lists.swift `numberOfRows`); `expect-rows` must fail.
    mutant_lazy_rows: bool = false,
    /// `BOINK_LINUX_MUTANT=preedit-input` (MC-S9, scripts/spec-macos.sh): a preedit sends `input`
    /// with the field's text, as `controlTextDidChange` did before the input method rule.
    mutant_preedit_input: bool = false,
    /// `BOINK_LINUX_MUTANT=menu-keys` (MS-M2, scripts/spec-macos.sh): a key that no `shortcut`
    /// takes runs no menu item; keys.scm of examples/macos/menus must fail.
    mutant_menu_keys: bool = false,
    /// `BOINK_LINUX_MUTANT=sort-column` (MC-S18, scripts/spec-macos.sh): a header click reports
    /// the column after the one clicked; sort.scm of examples/macos/table must fail.
    mutant_sort_column: bool = false,
    /// `BOINK_LINUX_MUTANT=places-unsorted` (MC-S19, scripts/spec-macos.sh): `selectionchange`
    /// gives the places from the last; select.scm of examples/macos/table must fail.
    mutant_places: bool = false,
    /// The list of the last row click, `dblclick` or `select-rows` (handle, gen): a Return goes
    /// to its table while no text field has the focus (MC-S19, `ListTable.keyDown`).
    key_list: [2]u32 = .{ NONE, 0 },
    /// The texts of the recovery sheets that are up, in order (MC-S10, `dropLostText`).
    lost_texts: std.ArrayList([]u8) = .empty,
    /// The text that the focused `token-field` or `editable-text` holds and the app has not
    /// heard (MC-S11).
    edit: ?FieldEdit = null,
    /// The selection the user made in a field with the step `host "select"` (MC-S11).
    selection: ?UserSelection = null,
    /// `BOINK_LINUX_MUTANT=lost-silent` (MC-S10, scripts/spec-macos.sh): the REMOVE of a
    /// composing field drops the text with no recovery sheet.
    mutant_lost_silent: bool = false,
    /// The table of each `list` (Lists.swift `ListBox`), by the list's handle, and the AppKit
    /// table calls and diagnostics counted since the last action (`ak`, by `AK`).
    tables: std.AutoHashMapUnmanaged(u32, Table) = .empty,
    ak: [std.enums.values(AK).len]u64 = @splat(0),
    /// The containers with a `data-boink-t` that the batch changed, by handle (MAA3): those with
    /// a removal and an insertion play a swap at the batch's end (`finishSwaps`).
    swaps: std.AutoHashMapUnmanaged(u32, Swapping) = .empty,
    /// Drawing surfaces (step M19, Drawing.swift): the synthetic sources, the controlled
    /// frame clock (ms; `frame`), the last frame of each display-paced surface (by handle,
    /// with its gen), the shader status each surface last reported, and the surfaces a batch
    /// wrote (their status is settled at its end, as `Host.settleSurfaces` does).
    sources: scene.Sources = .{},
    frame_ms: u64 = 0,
    frames: std.AutoHashMapUnmanaged(u32, struct { gen: u32, forms: []const u8 }) = .empty,
    reported: std.AutoHashMapUnmanaged(u32, struct { gen: u32, wanted: bool }) = .empty,
    surf_dirty: std.ArrayList(u32) = .empty,

    fn init() Sink {
        var s = Sink{};
        // `BOINK_APPEARANCE=dark|light`: the system appearance of a run (light without it).
        if (std.c.getenv("BOINK_APPEARANCE")) |v| s.dark = std.mem.eql(u8, std.mem.span(v), "dark");
        if (std.c.getenv("BOINK_LINUX_MUTANT")) |v| {
            const m = std.mem.span(v);
            s.mutant_fallback = std.mem.eql(u8, m, "fallback");
            s.mutant_click_first = std.mem.eql(u8, m, "click-before-action");
            s.mutant_capture = std.mem.eql(u8, m, "capture-ignored");
            s.mutant_route = std.mem.eql(u8, m, "route-dropped");
            s.mutant_focus_last = std.mem.eql(u8, m, "focus-last");
            s.mutant_blur = std.mem.eql(u8, m, "blur-silent");
            s.mutant_lazy_rows = std.mem.eql(u8, m, "lazy-rows");
            s.mutant_preedit_input = std.mem.eql(u8, m, "preedit-input");
            s.mutant_lost_silent = std.mem.eql(u8, m, "lost-silent");
            s.mutant_play_reduce = std.mem.eql(u8, m, "play-reduce");
            s.mutant_menu_keys = std.mem.eql(u8, m, "menu-keys");
            s.mutant_sort_column = std.mem.eql(u8, m, "sort-column");
            s.mutant_places = std.mem.eql(u8, m, "places-unsorted");
        }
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
    /// The end of a batch: the stopped titles go.
    fn endTitles(s: *Sink) void {
        s.title_gone = null;
        var i: usize = s.titles.items.len;
        while (i > 0) {
            i -= 1;
            if (!s.titles.items[i].alive) {
                gpa.free(s.titles.items[i].text);
                _ = s.titles.orderedRemove(i);
            }
        }
    }

    fn sync(s: *Sink) void {
        var n: usize = 0;
        var an: usize = 0;
        const o = boink_engine_ops(&n)[0..n];
        const arena = boink_engine_arena(&an)[0..an];
        Corpus.turn(o, arena);
        var k: usize = 0;
        while (k < o.len) k = s.apply(arena, o, k);
        s.endTitles();
        boink_engine_ops_clear();
        syncModals(s);
        syncWindows(s);
        syncPanes(s);
        syncToolbars(s);
        syncStatusItems(s);
        s.announceLiveTexts();
        // Last: the `media` reports of the batch's new subscriptions and of a changed appearance
        // (each is a turn of its own, with its own sync).
        defer s.reportMedia();
        defer s.reportRegions();
        defer s.deliverClicks();
        defer s.deliverOpens();
        defer s.settleSurfaces();
        defer if (s.anim_on) s.afterBatch();
        var rn: usize = 0;
        const r = boink_engine_check_report(&rn)[0..rn];
        if (r.len > 0) {
            VIOLATIONS += 1;
            if (SPEC) {
                errPrint("check: {s}\n", .{r});
            } else {
                put("check: ");
                put(r);
                if (r[r.len - 1] != '\n') put("\n");
            }
        }
    }

    /// Record `announce MODE "TEXT"` for each live text that the batch changed.
    fn announceLiveTexts(s: *Sink) void {
        var i: usize = 0;
        while (i < s.live_texts.items.len) {
            const live = &s.live_texts.items[i];
            const gone = s.nodes.items[live.node] == null or s.node(live.node).gen != live.gen;
            if (gone) {
                if (live.said) |said| gpa.free(said);
                _ = s.live_texts.swapRemove(i);
                continue;
            }
            i += 1;
            var text: std.ArrayList(u8) = .empty;
            defer text.deinit(gpa);
            s.textInto(live.node, &text);
            const said = live.said orelse {
                live.said = gpa.dupe(u8, text.items) catch oom();
                continue;
            };
            if (std.mem.eql(u8, said, text.items)) continue;
            gpa.free(said);
            live.said = gpa.dupe(u8, text.items) catch oom();
            const mode = attrOf(s.node(live.node), "aria-live") orelse continue;
            if (text.items.len == 0 or std.mem.eql(u8, mode, "off")) continue;
            const line = std.fmt.allocPrint(gpa, "announce {s} \"{s}\"", .{ mode, text.items }) catch oom();
            defer gpa.free(line);
            spec_host.record(line);
        }
    }

    /// Tell each `media` subscription its feature's keyword when it differs from what it was told
    /// last (the first time always). A subscription whose block is gone is dropped.
    fn reportMedia(s: *Sink) void {
        var i: usize = 0;
        while (i < s.medias.items.len) {
            const m = s.medias.items[i];
            const now = mediaWord(s, m.feature);
            if (m.last != null and std.mem.eql(u8, m.last.?, now)) {
                i += 1;
                continue;
            }
            s.medias.items[i].last = now;
            if (boink_engine_fire(m.block, m.index, now.ptr, now.len) != 0) {
                s.calls += boink_engine_test_calls();
                // The turn's sync may have changed the list: start again (reports are idempotent).
                s.sync();
                i = 0;
            } else {
                _ = s.medias.orderedRemove(i);
            }
        }
    }

    /// Tell each `<boink:region>` subscription the region when it differs from what it was told
    /// last (the first time always). A subscription whose block is gone is dropped.
    fn reportRegions(s: *Sink) void {
        var i: usize = 0;
        while (i < s.regions.items.len) {
            const r = s.regions.items[i];
            var len: usize = 0;
            const wire = boink_engine_test_region_wire(&len);
            if (r.told == wire) {
                i += 1;
                continue;
            }
            s.regions.items[i].told = wire;
            if (boink_engine_fire(r.block, r.index, wire, len) != 0) {
                s.calls += boink_engine_test_calls();
                // As `reportMedia`: the turn's sync may have changed the list.
                s.sync();
                i = 0;
            } else {
                _ = s.regions.orderedRemove(i);
            }
        }
    }

    /// Give each kept click to each `notification` subscription; with none mounted, keep them.
    fn deliverClicks(s: *Sink) void {
        while (s.clicks.items.len > 0 and s.click_subs.items.len > 0) {
            // Taken off first: the turn's sync comes back here.
            const data = s.clicks.orderedRemove(0);
            defer gpa.free(data);
            var i: usize = 0;
            while (i < s.click_subs.items.len) : (i += 1) {
                const sub = s.click_subs.items[i];
                if (boink_engine_fire(sub.block, sub.index, data.ptr, data.len) == 0) continue;
                s.calls += boink_engine_test_calls();
                s.sync();
            }
        }
    }

    /// Give the kept opened files to each `open` subscription; with none mounted, keep them.
    fn deliverOpens(s: *Sink) void {
        if (s.open_subs.items.len == 0 or (s.kept_opens.items.len == 0 and s.refused_opens == 0)) return;
        // Taken off first: the turn's sync comes back here.
        var names = s.kept_opens;
        s.kept_opens = .empty;
        defer {
            for (names.items) |n| gpa.free(n);
            names.deinit(gpa);
        }
        const refused = s.refused_opens;
        s.refused_opens = 0;
        var payload: std.ArrayList(u8) = .empty;
        defer payload.deinit(gpa);
        fileLines(&payload, names.items, refused);
        var i: usize = 0;
        while (i < s.open_subs.items.len) : (i += 1) {
            const sub = s.open_subs.items[i];
            if (boink_engine_fire(sub.block, sub.index, payload.items.ptr, payload.items.len) == 0) continue;
            s.calls += boink_engine_test_calls();
            s.sync();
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
                    h.* = .{ .proto = ho.a, .index = ho.b, .event = S.s1(arena, ho), .mode = ho.c };
                }
                for (0..op.d) |_| s.count(S.next(o, &k, ops.SLOT).code);
                while (s.tmpls.items.len <= op.a) s.tmpls.append(gpa, null) catch oom();
                s.tmpls.items[op.a] = .{ .protos = protos, .handlers = handlers };
            },
            ops.CLONE => {
                if (op.a >= s.tmpls.items.len) std.debug.panic("sink: CLONE of template {d} before its TEMPLATE", .{op.a});
                const t = s.tmpls.items[op.a] orelse std.debug.panic("sink: CLONE of template {d} before its TEMPLATE", .{op.a});
                if (op.block == NONE) std.debug.panic("C5: CLONE at {d} has no block handle", .{op.b});
                for (t.protos, 0..) |p, pi| {
                    if (p.kind == ops.PROTO_ELEMENT and engine.grants.elementRefused(p.name)) refuseElement(p.name);
                    const attrs = gpa.dupe(PAttr, p.attrs) catch oom();
                    const set = gpa.alloc(bool, attrs.len) catch oom();
                    for (attrs, set) |a, *x| x.* = a.code == ops.ATTR_STATIC;
                    const h = op.b + @as(u32, @intCast(pi));
                    s.place(h, .{ .kind = p.kind, .name = p.name, .attrs = attrs, .set = set, .parent = NONE, .tmpl = op.a, .base = op.b, .block = op.block, .gen = 0 });
                    if (p.kind == ops.PROTO_ELEMENT)
                        s.made.append(gpa, .{ h, s.gens.items[h] }) catch oom();
                    if (s.anim_on and p.kind == ops.PROTO_ELEMENT and attrOf(s.node(h), "data-boink-play") != null)
                        s.made_loops.append(gpa, .{ h, s.node(h).gen }) catch oom();
                    if (p.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, p.name, "surface")) s.surf_dirty.append(gpa, h) catch oom();
                    if (p.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, p.name, "text")) for (attrs) |a| {
                        if (std.mem.eql(u8, a.name, "aria-live")) s.live_texts.append(gpa, .{ .node = h, .gen = s.node(h).gen }) catch oom();
                    };
                    if (p.kind == ops.PROTO_ELEMENT and isTableName(p.name)) s.tables.put(gpa, h, .{ .bulk = true }) catch oom();
                    if (p.parent == NONE) {
                        s.insertBefore(h, op.c);
                        s.tableInserted(h);
                        s.swapMark(s.node(h).parent, true);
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
                // A write of `selection` replaces the user's (Selection.swift `applySelection`).
                if (s.selection) |sel| if (sel.field[0] == op.a and std.mem.eql(u8, n.attrs[op.b].name, "selection")) {
                    s.selection = null;
                };
                if (std.mem.eql(u8, n.name, "surface")) s.surf_dirty.append(gpa, op.a) catch oom();
                // MC-S19: the list shows a row's new `selected` at the batch's end (Tables.swift
                // `rowSelectedTouched`); an outline reads its rows again (MC-S21, `outlineRowTouched`).
                if (std.mem.eql(u8, n.name, "row") and n.parent != NONE and isRowStateAttr(s.node(n.parent).name, n.attrs[op.b].name)) {
                    if (s.tables.getPtr(n.parent)) |t| t.dirty = true;
                }
            },
            ops.BOOL => {
                const n = s.node(op.a);
                if (op.b >= n.attrs.len) std.debug.panic("sink: node {d} has no attribute {d}", .{ op.a, op.b });
                n.set[op.b] = op.c != 0;
            },
            ops.SUB => {
                s.subs += 1;
                const kind = S.s1(arena, op);
                if (std.mem.eql(u8, kind, "boink:core.Region")) {
                    s.regions.append(gpa, .{ .block = op.block, .index = op.c }) catch oom();
                } else if (std.mem.eql(u8, kind, "media")) {
                    s.medias.append(gpa, .{ .block = op.block, .index = op.c, .feature = mediaFeature(S.s2(arena, op)) }) catch oom();
                } else if (std.mem.eql(u8, kind, "notification")) {
                    s.click_subs.append(gpa, .{ .block = op.block, .index = op.c }) catch oom();
                } else if (std.mem.eql(u8, kind, "window")) {
                    // The only event is `reopen` (the schema checks).
                    s.reopen_subs.append(gpa, .{ .block = op.block, .index = op.c }) catch oom();
                } else if (std.mem.eql(u8, kind, "paste") or std.mem.eql(u8, kind, "open")) {
                    const paste = std.mem.eql(u8, kind, "paste");
                    const element = if (paste) "boink:paste" else "boink:open";
                    if (engine.grants.elementRefused(element)) refuseElement(element);
                    const list = if (paste) &s.paste_subs else &s.open_subs;
                    list.append(gpa, .{ .block = op.block, .index = op.c }) catch oom();
                } else if (std.mem.eql(u8, kind, "title")) {
                    const t: TitleSub = .{ .block = op.block, .index = op.c, .text = gpa.dupe(u8, S.s2(arena, op)) catch oom() };
                    if (s.title_gone) |i| {
                        gpa.free(s.titles.items[i].text);
                        s.titles.items[i] = t;
                        s.title_gone = null;
                    } else s.titles.append(gpa, t) catch oom();
                } else if (std.mem.eql(u8, kind, "storage")) {
                    // `View.persist`: the Swift host fires it when another process changes the suite
                    // (ST9, `boink_engine_storage_adopt`); this test host has no second process and
                    // fires none.
                } else if (std.mem.eql(u8, kind, "leave")) {
                    // An L3 `View.leave` (RT11): not on macOS yet (0.0.5: windowShouldClose,
                    // applicationShouldTerminate, isDocumentEdited, holding); the template element
                    // is refused by the schema. The host keeps it and does nothing.
                } else if (std.mem.eql(u8, kind, "range")) {
                    // A lazy each's range handler (WN): the host fires it itself, from the LAZY
                    // record (`reportLazy`); it is no source.
                } else if (std.mem.eql(u8, kind, "port")) {
                    // The router's `boink.nav` (RT6): the engine adapter delivers its events
                    // after the handler that sent the command; the host fires nothing.
                } else if (std.mem.eql(u8, kind, "every")) {
                    const period = std.fmt.parseInt(i64, S.s2(arena, op), 10) catch 0;
                    if (period > 0) s.everies.append(gpa, .{ .block = op.block, .index = op.c, .period = period, .due = s.now + period }) catch oom();
                } else {
                    // As the Swift host (Applier.swift `subscribe`): a kind this host does not
                    // run is a failure, not a subscription that never fires. Task nodes make
                    // no SUB record (the adapter starts them).
                    std.debug.panic("sink: subscription {s} is not one this host knows", .{kind});
                }
            },
            ops.UNSUB => {
                s.subs -= 1;
                for (s.regions.items, 0..) |r, i| if (r.block == op.block and r.index == op.c) {
                    _ = s.regions.orderedRemove(i);
                    break;
                };
                for ([_]*std.ArrayList(FileSub){ &s.paste_subs, &s.open_subs }) |list| {
                    for (list.items, 0..) |f, i| if (f.block == op.block and f.index == op.c) {
                        _ = list.orderedRemove(i);
                        break;
                    };
                }
                for (s.click_subs.items, 0..) |c, i| if (c.block == op.block and c.index == op.c) {
                    _ = s.click_subs.orderedRemove(i);
                    break;
                };
                for (s.reopen_subs.items, 0..) |r, i| if (r.block == op.block and r.index == op.c) {
                    _ = s.reopen_subs.orderedRemove(i);
                    break;
                };
                for (s.medias.items, 0..) |m, i| if (m.block == op.block and m.index == op.c) {
                    _ = s.medias.orderedRemove(i);
                    break;
                };
                for (s.everies.items, 0..) |e, i| if (e.block == op.block and e.index == op.c) {
                    _ = s.everies.orderedRemove(i);
                    break;
                };
                for (s.titles.items, 0..) |*t, i| if (t.alive and t.block == op.block and t.index == op.c) {
                    t.alive = false;
                    s.title_gone = i;
                    break;
                };
            },
            ops.INTRO => if (s.anim_on) {
                _ = s.animRange(.intro, NONE, op.a, op.b, op.d);
            },
            ops.FLIP => if (s.anim_on) s.flipFirst(op.a),
            ops.LEAVE => {
                // The nodes stay: no REMOVE until `left`.
                _ = s.node(op.b);
                s.markLeaving(op.b, op.c, true);
                s.leaving.append(gpa, .{ .block = op.block, .first = op.b, .last = op.c }) catch oom();
                if (s.anim_on and !s.animRange(.leave, op.block, op.b, op.c, op.d)) s.due_left.append(gpa, op.block) catch oom();
            },
            ops.REVIVE => {
                var found = false;
                for (s.leaving.items, 0..) |l, i| if (l.block == op.block) {
                    _ = s.leaving.orderedRemove(i);
                    found = true;
                    break;
                };
                if (!found) std.debug.panic("sink: REVIVE of block {d}, which is not leaving", .{op.block});
                s.markLeaving(op.a, op.b, false);
                s.revived.append(gpa, op.block) catch oom();
                if (s.anim_on) {
                    for (s.due_left.items, 0..) |b, i| if (b == op.block) {
                        _ = s.due_left.orderedRemove(i);
                        break;
                    };
                    _ = s.animRange(.revive, op.block, op.a, op.b, op.d);
                }
            },
            ops.MOVE => {
                const from = s.node(op.a).parent;
                const range = s.takeRange(op.a, op.b);
                defer gpa.free(range);
                for (range) |h| {
                    s.insertBefore(h, op.c);
                    if (s.node(h).parent == from) s.tableMoved(from) else {
                        s.tableRemoved(from, h, 0);
                        s.tableInserted(h);
                    }
                }
            },
            ops.REMOVE => {
                const from = s.node(op.a).parent;
                dropLostText(s, op.a, op.b);
                const at = s.rowIndexes(from, op.a, op.b);
                defer gpa.free(at);
                const range = s.takeRange(op.a, op.b);
                defer gpa.free(range);
                for (range, at) |h, row| s.tableRemoved(from, h, row);
                for (range) |h| s.drop(h);
                s.swapMark(from, false);
            },
            TIMER => s.timers.append(gpa, .{ .id = op.a, .due = s.now + @as(i64, @intCast(@as(u64, op.b) | @as(u64, op.c) << 32)) }) catch oom(),
            TIMER_CANCEL => {
                for (s.timers.items, 0..) |t, i| if (t.id == op.a) {
                    _ = s.timers.orderedRemove(i);
                    break;
                };
            },
            ops.LAZY => {
                // "START END PIN SHIFT RANGE INITIAL OVERSCAN STRIPE" in s1.
                var f: [8]i64 = undefined;
                var it = std.mem.tokenizeScalar(u8, arena[op.s1_off..][0..op.s1_len], ' ');
                for (&f) |*x| x.* = std.fmt.parseInt(i64, it.next() orelse "0", 10) catch std.debug.panic("sink: a LAZY record with a bad number", .{});
                const list = s.node(op.c).parent;
                if (!isLazyTableName(s.node(list).name)) std.debug.panic("sink: a LAZY record whose anchor {d} is not in a list", .{op.c});
                const t = s.tables.getPtr(list) orelse std.debug.panic("sink: a LAZY record whose anchor {d} is not in a list", .{op.c});
                t.lazy = .{
                    .block = op.block,
                    .slot = op.b,
                    .anchor = op.c,
                    .len = op.d,
                    .start = @intCast(f[0]),
                    .end = @intCast(f[1]),
                    .pin = @intCast(f[2]),
                    .shift = @intCast(f[3]),
                    .range = @intCast(f[4]),
                    .initial = @intCast(f[5]),
                    .overscan = @intCast(f[6]),
                    .stripe = @intCast(f[7]),
                };
                t.windowed = true;
                t.dirty = true;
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
        s.ak = @splat(0);
    }

    /// The `=` line of a step.
    fn summary(s: *Sink) void {
        const names = [_]struct { u32, []const u8 }{
            .{ ops.TEMPLATE, "TEMPLATE" }, .{ ops.PROTO, "PROTO" },           .{ ops.ATTRDEF, "ATTRDEF" }, .{ ops.HANDLER, "HANDLER" },
            .{ ops.SLOT, "SLOT" },         .{ ops.CLONE, "CLONE" },           .{ ops.TEXT, "TEXT" },       .{ ops.ATTR, "ATTR" },
            .{ ops.PROP, "PROP" },         .{ ops.BOOL, "BOOL" },             .{ ops.STYLE, "STYLE" },     .{ ops.SUB, "SUB" },
            .{ ops.UNSUB, "UNSUB" },       .{ ops.MOVE, "MOVE" },             .{ ops.REMOVE, "REMOVE" },   .{ ops.INTRO, "INTRO" },
            .{ ops.LEAVE, "LEAVE" },       .{ ops.REVIVE, "REVIVE" },         .{ ops.FLIP, "FLIP" },       .{ ops.LAZY, "LAZY" },
            .{ TIMER, "TIMER" },           .{ TIMER_CANCEL, "TIMER_CANCEL" },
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
    // Spec mode: the animation player (the rules of Anim.swift, step M16)
    // -------------------------------------------------------------------

    /// The spec of a `data-boink-*` text, parsed once per distinct text; null when it does
    /// not play (a check line, once).
    fn specOf(s: *Sink, tag: []const u8, name: []const u8, text: []const u8) ?*const anim.Spec {
        if (s.specs.get(text)) |sp| return sp;
        const parsed = anim.parse(text, gpa) catch oom();
        const sp: ?*anim.Spec = switch (parsed) {
            .ok => |v| blk: {
                const b = gpa.create(anim.Spec) catch oom();
                b.* = v;
                break :blk b;
            },
            .bad => |why| blk: {
                VIOLATIONS += 1;
                errPrint("check: <{s}> {s}: {s}, it does not play (\"{s}\")\n", .{ tag, name, why, text });
                break :blk null;
            },
        };
        s.specs.put(gpa, dupe(text), sp) catch oom();
        return sp;
    }

    /// The spec node `h` plays on `side`: its `data-boink-in` (`-out`), else `data-boink-t`.
    fn specFor(s: *Sink, h: u32, side: anim.Side) ?*const anim.Spec {
        const n = s.node(h);
        const name = if (side == .in) "data-boink-in" else "data-boink-out";
        if (attrOf(n, name)) |v| return s.specOf(n.name, name, v);
        const v = attrOf(n, "data-boink-t") orelse return null;
        return s.specOf(n.name, "data-boink-t", v);
    }

    fn findPlay(s: *Sink, h: u32) ?usize {
        for (s.plays.items, 0..) |pl, k| if (pl.node == h) return k;
        return null;
    }

    /// The live play of node `h`, if any.
    fn playOf(s: *Sink, h: u32) ?*Play {
        const k = s.findPlay(h) orelse return null;
        const pl = &s.plays.items[k];
        if (h >= s.nodes.items.len or s.nodes.items[h] == null or s.nodes.items[h].?.gen != pl.gen) return null;
        return pl;
    }

    fn progress(s: *const Sink, pl: *const Play) f64 {
        if (pl.spec.duration_ms <= 0) return 1;
        const f = (@as(f64, @floatFromInt(s.now)) - pl.t0 - pl.spec.delay_ms) / pl.spec.duration_ms;
        return std.math.clamp(f, 0, 1);
    }

    fn putPlay(s: *Sink, pl: Play) void {
        if (pl.spec.spring != null) s.tick(.springPlay);
        if (s.findPlay(pl.node)) |k| s.plays.items[k] = pl else s.plays.append(gpa, pl) catch oom();
    }

    fn dropPlay(s: *Sink, h: u32) void {
        if (s.findPlay(h)) |k| _ = s.plays.swapRemove(k);
    }

    fn playsNow(s: *const Sink, sp: *const anim.Spec) bool {
        return !s.reduced or sp.always;
    }

    const AnimOp = enum { intro, leave, revive };

    /// A record's range `first ..= last` (top nodes, with their subtrees): the marked
    /// elements of the block (handle = base + proto index), and those inside it whose spec
    /// is `global`. True when an outro started.
    fn animRange(s: *Sink, op: AnimOp, block: u64, first: u32, last: u32, base: u32) bool {
        const p = s.node(first).parent;
        const kids = gpa.dupe(u32, s.node(p).kids.items) catch oom();
        defer gpa.free(kids);
        var started = false;
        var on = false;
        const table = isTableName(s.node(p).name);
        for (kids) |h| {
            if (h == first) on = true;
            // A table row plays no layer: the table fades it (Anim.swift).
            if (on and table) s.tableRow(op, h, p, base) else if (on) s.animNode(op, block, h, base, &started);
            if (h == last) break;
        }
        return started;
    }

    /// INTRO and LEAVE of a row of a `list` (Anim.swift `intro`, `leave`): the table fades it, so
    /// there is no layer play. A mark needs the table to exist (its view, `n.parent?.view`).
    fn tableRow(s: *Sink, op: AnimOp, h: u32, list: u32, base: u32) void {
        const n = s.node(h);
        if (n.kind != ops.PROTO_ELEMENT) return;
        // An outline row and a tile have no intro and no outro (Anim.swift): the outline and the
        // tiles load their rows again.
        if (!std.mem.eql(u8, s.node(list).name, "list")) return;
        const t = s.tables.getPtr(list) orelse return;
        const own = n.base == base;
        switch (op) {
            .intro => if (s.specFor(h, .in)) |sp| if (t.realized and (own or sp.global)) if (s.rowEffectOf(sp, true)) |e| {
                t.fade_in.append(gpa, .{ h, n.gen, @backingInt(e) }) catch oom();
                s.ak[@backingInt(AK.fadeInMarked)] += 1;
            },
            .leave => if (s.specFor(h, .out)) |sp| if (own or sp.global) if (s.rowEffectOf(sp, false)) |e| t.fading.append(gpa, .{ h, n.gen, @backingInt(e) }) catch oom(),
            .revive => {},
        }
    }

    /// The table's animation of a row with spec `sp` that comes (`insert`) or goes (Anim.swift
    /// `rowEffect`): a row kind's effect, where Reduce Motion makes a slide or a gap a fade unless
    /// `always`; a layer spec (MA1) a fade when it plays. null: no animation.
    fn rowEffectOf(s: *const Sink, sp: *const anim.Spec, insert: bool) ?anim.RowEffect {
        if (sp.row) |r| {
            const e = anim.rowEffect(r, insert);
            if (e != .fade and s.reduced and !sp.always) return .fade;
            return e;
        }
        return if (s.playsNow(sp)) .fade else null;
    }

    /// Count an animated insert or removal with effect `e` (Lists.swift `insertAnimation`).
    fn tickEffect(s: *Sink, insert: bool, e: anim.RowEffect) void {
        const first: usize = if (insert) @backingInt(AK.insertFade) else @backingInt(AK.removeFade);
        s.ak[first + @backingInt(e)] += 1;
        s.ak[@backingInt(if (insert) AK.insertAnimated else AK.removeAnimated)] += 1;
    }

    /// The table rows before each of the siblings `first ..= last` of `list` (a row is one, a lazy
    /// list's row its place), before they are taken out. Empty rows when `list` has no table.
    fn rowIndexes(s: *Sink, list: u32, first: u32, last: u32) []u64 {
        var out: std.ArrayList(u64) = .empty;
        var at: u64 = 0;
        var on = false;
        // A lazy list: the place each row had at the last `finishWindowed` (Lists.swift `index(of:)`).
        if (s.tables.getPtr(list)) |t| if (t.lazy != null) {
            for (s.node(list).kids.items) |k| {
                if (k == first) on = true;
                if (on) {
                    const row_place: u64 = for (t.places.items) |p| {
                        if (p[0] == k) break p[1];
                    } else 0;
                    out.append(gpa, row_place) catch oom();
                }
                if (k == last) break;
            }
            return out.toOwnedSlice(gpa) catch oom();
        };
        for (s.node(list).kids.items) |k| {
            if (k == first) on = true;
            if (on) out.append(gpa, at) catch oom();
            if (!isColumn(s.node(k))) at += 1;
            if (k == last) break;
        }
        return out.toOwnedSlice(gpa) catch oom();
    }

    /// `ListBox.begin`: count a change; false once the batch is a reload.
    fn tableBegin(t: *Table) bool {
        t.changes += 1;
        if (t.changes > 64 or t.windowed) t.bulk = true;
        return !t.bulk;
    }

    /// `ListBox.inserted`: row `h` went into its parent.
    fn tableInserted(s: *Sink, h: u32) void {
        // A column is no row: the table's header changes (Tables.swift `syncColumns`).
        if (isColumn(s.node(h))) return;
        const t = s.tables.getPtr(s.node(h).parent) orelse return;
        if (!t.realized) return;
        t.dirty = true;
        if (!tableBegin(t)) return;
        // The mark may come after the insert in the batch: it is read at the flush.
        t.queue.append(gpa, .{ .kind = 0, .effect = null, .h = h }) catch oom();
    }

    /// `ListBox.removed`: row `h`, which was table row `row` of `list`, went.
    fn tableRemoved(s: *Sink, list: u32, h: u32, row: u64) void {
        if (isColumn(s.node(h))) return;
        const t = s.tables.getPtr(list) orelse return;
        if (!t.realized) return;
        t.dirty = true;
        var fade: ?anim.RowEffect = null;
        for (t.fading.items, 0..) |f, i| if (f[0] == h and s.nodes.items[h] != null and s.nodes.items[h].?.gen == f[1]) {
            fade = @fromBackingInt(@intCast(f[2]));
            _ = t.fading.orderedRemove(i);
            break;
        };
        if (fade != null and t.windowed) {
            t.faded_out.append(gpa, row) catch oom();
            t.out_effect = fade.?;
        }
        if (!tableBegin(t)) return;
        t.queue.append(gpa, .{ .kind = 1, .effect = fade }) catch oom();
    }

    fn tableMoved(s: *Sink, list: u32) void {
        const t = s.tables.getPtr(list) orelse return;
        if (!t.realized) return;
        t.dirty = true;
        if (!tableBegin(t)) return;
        t.queue.append(gpa, .{ .kind = 2, .effect = null }) catch oom();
    }

    /// A child of container `p` came (`insert`) or went (Applier.swift `clone`, `remove`): kept
    /// when `p` has a `data-boink-t`, which may be a swap. Spec mode only (`afterBatch`).
    fn swapMark(s: *Sink, p: u32, insert: bool) void {
        if (!s.anim_on or p == NONE or p == 0) return;
        const n = s.node(p);
        if (attrOf(n, "data-boink-t") == null) return;
        const e = s.swaps.getOrPut(gpa, p) catch oom();
        if (!e.found_existing or e.value_ptr.gen != n.gen) e.value_ptr.* = .{ .gen = n.gen };
        if (insert) e.value_ptr.inserted = true else e.value_ptr.removed = true;
    }

    /// The batch's swaps (Anim.swift `finish`): a container with a swap spec whose children the
    /// batch removed and inserted plays one `CATransition`; under Reduce Motion a push, a move-in
    /// or a reveal is a fade, unless `always`.
    fn finishSwaps(s: *Sink) void {
        var it = s.swaps.iterator();
        while (it.next()) |e| {
            const h = e.key_ptr.*;
            const w = e.value_ptr.*;
            if (!w.removed or !w.inserted) continue;
            if (h >= s.nodes.items.len or s.nodes.items[h] == null or s.nodes.items[h].?.gen != w.gen) continue;
            const n = s.node(h);
            const v = attrOf(n, "data-boink-t") orelse continue;
            const sp = s.specOf(n.name, "data-boink-t", v) orelse continue;
            const sw = sp.swap orelse continue;
            const kind: anim.SwapKind = if (s.reduced and !sp.always) .fade else sw.kind;
            s.ak[@backingInt(AK.transitionFade) + @backingInt(kind)] += 1;
            if (SWAP_LAYER_FLIPPED) s.ak[@backingInt(AK.swapLayerFlipped)] += 1;
            if (kind != .fade) {
                // Anim.swift `SwapEdge.subtype`: in a y-up layer top and bottom swap.
                const edge: anim.Edge = if (SWAP_LAYER_FLIPPED) sw.edge else switch (sw.edge) {
                    .top => .bottom,
                    .bottom => .top,
                    else => sw.edge,
                };
                s.ak[@backingInt(AK.transitionFromLeft) + @backingInt(edge)] += 1;
            }
        }
        s.swaps.clearRetainingCapacity();
    }

    fn tick(s: *Sink, comptime k: AK) void {
        s.ak[@backingInt(k)] += 1;
    }

    /// The batch's end for each list it changed (`ListBox.finish`): the queued row updates, or a
    /// reload; a windowed list's `finishWindowed`.
    fn finishTables(s: *Sink) void {
        var keys: std.ArrayList(u32) = .empty;
        defer keys.deinit(gpa);
        var it = s.tables.iterator();
        while (it.next()) |e| if (e.value_ptr.dirty) keys.append(gpa, e.key_ptr.*) catch oom();
        for (keys.items) |l| {
            if (l >= s.nodes.items.len or s.nodes.items[l] == null) {
                _ = s.tables.remove(l);
                continue;
            }
            const t = s.tables.getPtr(l).?;
            t.dirty = false;
            if (std.mem.eql(u8, s.node(l).name, "outline")) checkOutline(s, l);
            if (t.bulk and !t.windowed and t.lazy != null) t.windowed = true;
            if (t.bulk) {
                t.queue.clearRetainingCapacity();
            } else for (t.queue.items) |c| switch (c.kind) {
                0 => {
                    s.tick(.insertRows);
                    for (t.fade_in.items, 0..) |f, i| if (f[0] == c.h) {
                        s.tickEffect(true, @fromBackingInt(@intCast(f[2])));
                        _ = t.fade_in.orderedRemove(i);
                        break;
                    };
                },
                1 => {
                    s.tick(.removeRows);
                    if (c.effect) |e| s.tickEffect(false, e);
                },
                else => s.tick(.moveRow),
            };
            t.queue.clearRetainingCapacity();
            if (t.windowed) {
                s.finishWindowed(l, t);
            } else if (t.bulk) {
                s.tick(.reload);
            }
            const is_outline = std.mem.eql(u8, s.node(l).name, "outline");
            if (is_outline) placeHeld(s, l, t);
            s.showSelected(l, t);
            if (is_outline) holdSelected(s, l, t);
            t.realized = true;
            t.bulk = false;
            t.changes = 0;
            t.fade_in.clearRetainingCapacity();
            t.faded_out.clearRetainingCapacity();
        }
    }

    /// `ListBox.showSelected`: each mounted row with a `selected` attribute is selected or not as
    /// it says; every other place keeps the table's selection. `none` selects nothing; `single`
    /// keeps one place, the first the app selects.
    fn showSelected(s: *Sink, l: u32, t: *Table) void {
        const mode = selectionMode(s.node(l));
        if (mode == .none) {
            t.selected.clearRetainingCapacity();
            return;
        }
        var mounted: std.ArrayList([2]u32) = .empty;
        defer mounted.deinit(gpa);
        mountedPlaces(s, l, &mounted);
        var chosen: ?u32 = null;
        for (mounted.items) |m| {
            const said = Sink.attrOf(s.node(m[0]), "selected") orelse continue;
            if (std.mem.eql(u8, said, "true")) {
                placePut(&t.selected, m[1]);
                if (chosen == null) chosen = m[1];
            } else {
                placeDrop(&t.selected, m[1]);
            }
        }
        if (mode == .single and t.selected.items.len > 1) {
            const one = chosen orelse t.selected.items[0];
            t.selected.clearRetainingCapacity();
            t.selected.append(gpa, one) catch oom();
        }
    }

    /// `ListBox.finishWindowed`: the row count, and the table's call for it. The reloads of
    /// `redrawStale` (rows in sight whose view is stale) are not modelled: this host has no views.
    fn finishWindowed(s: *Sink, l: u32, t: *Table) void {
        s.tick(.finishWindowed);
        s.lazyPlaces(l, t);
        const total = listRows(s, l);
        if (t.shown == total) return;
        const before = t.shown;
        t.shown = total;
        if (before == 0 or t.changes > 64) {
            s.tick(.reload);
            return;
        }
        // `animatedChange`: the rows of the animated insert or removal.
        const delta: i64 = @as(i64, @intCast(total)) - @as(i64, @intCast(before));
        var marks: u64 = 0;
        var in_effect: anim.RowEffect = .fade;
        for (s.node(l).kids.items) |k| {
            const c = s.node(k);
            for (t.fade_in.items) |f| if (f[0] == k and f[1] == c.gen) {
                if (marks == 0) in_effect = @fromBackingInt(@intCast(f[2]));
                marks += 1;
            };
        }
        const grew: u64 = if (delta > 0) @intCast(delta) else 0;
        const shrank: u64 = if (delta < 0) @intCast(-delta) else 0;
        if (s.mutant_fallback) {
            s.tick(.animatedChangeNone);
            s.tick(.rowsChanged);
        } else if (delta > 0 and t.faded_out.items.len == 0 and marks == grew) {
            s.tick(.insertRows);
            s.tickEffect(true, in_effect);
        } else if (delta < 0 and t.fade_in.items.len == 0 and t.faded_out.items.len == shrank) {
            s.tick(.removeRows);
            s.tickEffect(false, t.out_effect);
        } else {
            s.tick(.animatedChangeNone);
            if (delta > 0) {
                if (t.faded_out.items.len != 0) s.tick(.noneFadedOut) else if (marks == 0) s.tick(.noneMarks) else s.tick(.noneDelta);
            } else {
                if (t.fade_in.items.len != 0) s.tick(.noneMarks) else if (t.faded_out.items.len == 0) s.tick(.noneFadedOut) else s.tick(.noneDelta);
            }
            s.tick(.rowsChanged);
        }
    }

    /// Set `leaving` on the siblings `first ..= last`.
    fn markLeaving(s: *Sink, first: u32, last: u32, on: bool) void {
        const p = s.node(first).parent;
        if (p == NONE) return;
        const kids = s.node(p).kids.items;
        var inside = false;
        for (kids) |k| {
            if (k == first) inside = true;
            if (inside) s.node(k).leaving = on;
            if (k == last) break;
        }
    }

    /// The place of each mounted row of lazy list `l` (Lists.swift `walkRuns`): the mounted rows are
    /// the places `[start, end)` in order, and the pinned row before them (`pin < start`) or after
    /// them (`pin >= end`).
    fn lazyPlaces(s: *Sink, l: u32, t: *Table) void {
        const old = t.places.toOwnedSlice(gpa) catch oom();
        defer gpa.free(old);
        t.leavers = 0;
        const lz = t.lazy orelse return;
        const pinned_out = lz.pin != NONE and (lz.pin < lz.start or lz.pin >= lz.end);
        // The rows that wait for their outro keep the table row they had, in order.
        var leavers: std.ArrayList([2]u32) = .empty;
        defer leavers.deinit(gpa);
        var mounted: std.ArrayList(u32) = .empty;
        defer mounted.deinit(gpa);
        for (s.node(l).kids.items) |h| {
            const n = s.node(h);
            if (!isTableRow(n)) continue;
            if (!n.leaving) {
                mounted.append(gpa, h) catch oom();
                continue;
            }
            for (old) |o| if (o[0] == h) leavers.append(gpa, o) catch oom();
        }
        std.mem.sort([2]u32, leavers.items, {}, struct {
            fn less(_: void, x: [2]u32, y: [2]u32) bool {
                return x[1] < y[1];
            }
        }.less);
        for (mounted.items, 0..) |h, i| {
            const k: u32 = @intCast(i);
            var at: u32 = lz.start + k;
            if (pinned_out and lz.pin < lz.start) at = if (k == 0) lz.pin else lz.start + k - 1;
            if (pinned_out and lz.pin >= lz.end and i + 1 == mounted.items.len) at = lz.pin;
            var row = at;
            for (leavers.items) |lv| if (lv[1] <= row) {
                row += 1;
            };
            t.places.append(gpa, .{ h, row }) catch oom();
        }
        for (leavers.items) |lv| t.places.append(gpa, lv) catch oom();
        t.leavers = leavers.items.len;
    }

    /// The range event of each lazy list that has a handler (Lists.swift `report`): the rows in view
    /// are the rows mounted (this host has no layout), once for each change of the four values.
    fn reportLazy(s: *Sink) void {
        var keys: std.ArrayList(u32) = .empty;
        defer keys.deinit(gpa);
        var it = s.tables.iterator();
        while (it.next()) |e| if (e.value_ptr.lazy != null and e.value_ptr.realized) keys.append(gpa, e.key_ptr.*) catch oom();
        for (keys.items) |l| {
            if (l >= s.nodes.items.len or s.nodes.items[l] == null) continue;
            const t = s.tables.getPtr(l) orelse continue;
            const lz = t.lazy orelse continue;
            if (lz.range == NONE) continue;
            var buf: [96]u8 = undefined;
            const pin: []const u8 = if (lz.pin == NONE) "-" else std.fmt.bufPrint(buf[64..], "{d}", .{lz.pin}) catch "-";
            const ev = std.fmt.bufPrint(buf[0..64], "{d} {d} {d} {s}", .{ lz.start, lz.end, lz.len, pin }) catch continue;
            if (t.sent) |old| if (std.mem.eql(u8, old, ev)) continue;
            if (t.sent) |old| gpa.free(old);
            t.sent = dupe(ev);
            if (boink_engine_fire(lz.block, lz.range, ev.ptr, ev.len) != 0) {
                s.calls += boink_engine_test_calls();
                s.sync();
            }
        }
    }

    /// Lists.swift `focusMoved` on a lazy list: the row that holds the focus is the engine's pin.
    fn pinLazy(s: *Sink, list: u32, row_block: u64) void {
        const t = s.tables.getPtr(list) orelse return;
        const lz = t.lazy orelse return;
        boink_engine_lazy_pin(lz.block, lz.slot, row_block);
        s.calls += boink_engine_test_calls();
        s.sync();
    }

    /// The lazy list that row `h` is in, or null.
    fn lazyListOf(s: *Sink, h: u32) ?u32 {
        const p = s.node(h).parent;
        if (p == NONE) return null;
        if (s.tables.get(p)) |t| if (t.lazy != null) return p;
        return null;
    }

    /// A range of lazy list `l` (a `scroll` step, `scroll_to!`): the engine mounts `[start, end)`, then
    /// the batch (Lists.swift `report` calling `boink_engine_lazy_range`). `view` is the first row in view.
    fn rangeLazy(s: *Sink, l: u32, start: u32, end: u32) void {
        const t = s.tables.getPtr(l) orelse return;
        const lz = t.lazy orelse return;
        boink_engine_lazy_range(lz.block, lz.slot, start, end, start);
        s.calls += boink_engine_test_calls();
        s.sync();
    }

    fn animNode(s: *Sink, op: AnimOp, block: u64, h: u32, base: u32, started: *bool) void {
        const n = s.node(h);
        if (n.kind == ops.PROTO_ELEMENT) {
            const own = n.base == base;
            const now: f64 = @floatFromInt(s.now);
            switch (op) {
                .intro => if (s.specFor(h, .in)) |sp| if ((own or sp.global) and sp.row == null and sp.swap == null) {
                    if (s.playsNow(sp) and s.discloses(h, sp, true)) s.putPlay(.{ .node = h, .gen = n.gen, .spec = sp, .side = .in, .t0 = now }) else s.dropPlay(h);
                },
                .leave => if (s.specFor(h, .out)) |sp| if ((own or sp.global) and sp.row == null and sp.swap == null) {
                    if (!s.playsNow(sp) or !s.discloses(h, sp, false)) {
                        s.dropPlay(h);
                    } else {
                        // Over a running intro: on from the drawn value (`anim.turn`), at once.
                        var t0 = now;
                        if (s.playOf(h)) |pl| if (pl.side == .in and !pl.flip) {
                            t0 = now - sp.delay_ms - anim.turn(pl.spec, s.progress(pl), sp) * sp.duration_ms;
                        };
                        s.putPlay(.{ .node = h, .gen = n.gen, .spec = sp, .side = .out, .t0 = t0, .block = block });
                        started.* = true;
                    }
                },
                .revive => if (s.playOf(h)) |pl| if (pl.side == .out and pl.block == block) {
                    const si = s.specFor(h, .in);
                    if (si != null and (own or si.?.global) and s.playsNow(si.?) and s.discloses(h, si.?, true)) {
                        const p0 = anim.turn(pl.spec, s.progress(pl), si.?);
                        s.putPlay(.{ .node = h, .gen = n.gen, .spec = si.?, .side = .in, .t0 = now - si.?.delay_ms - p0 * si.?.duration_ms });
                    } else s.dropPlay(h);
                },
            }
        }
        const kids = gpa.dupe(u32, n.kids.items) catch oom();
        defer gpa.free(kids);
        for (kids) |c| s.animNode(op, block, c, base, started);
    }

    /// A play of spec `sp` on node `h` that shows (`show`) or hides: true for a layer play; for a
    /// disclosure (MAA4a, Anim.swift `disclose`), true when `h`'s parent is a stack, whose
    /// animated layout it plays, with the counters: `discloseShow` or `discloseHide`, and
    /// `discloseNeighbours` when a later child of the stack (an element) moves with it.
    fn discloses(s: *Sink, h: u32, sp: *const anim.Spec, show: bool) bool {
        if (!sp.disclose) return true;
        const p = s.node(h).parent;
        if (p == NONE) return false;
        const stack = s.node(p);
        const stacks = [_][]const u8{ "vstack", "hstack", "form" };
        const is_stack = for (stacks) |w| {
            if (std.mem.eql(u8, stack.name, w)) break true;
        } else false;
        if (!is_stack) return false;
        if (show) s.tick(.discloseShow) else s.tick(.discloseHide);
        const at = s.indexIn(p, h);
        for (stack.kids.items[at + 1 ..]) |k| if (s.node(k).kind == ops.PROTO_ELEMENT) {
            s.tick(.discloseNeighbours);
            break;
        };
        return true;
    }

    /// FLIP: the places (indexes) of the marked nodes before `anchor`, kept for the batch's end.
    fn flipFirst(s: *Sink, anchor: u32) void {
        const p = s.node(anchor).parent;
        for (s.node(p).kids.items, 0..) |h, i| {
            if (h == anchor) break;
            const n = s.node(h);
            if (n.kind != ops.PROTO_ELEMENT or attrOf(n, "data-boink-animate") == null) continue;
            const kept = for (s.flip_first.items) |f| {
                if (f.node == h and f.gen == n.gen) break true;
            } else false;
            if (!kept) s.flip_first.append(gpa, .{ .node = h, .gen = n.gen, .index = i }) catch oom();
        }
    }

    /// The `play:` of the nodes that the batch made (K5, Anim.swift `finish`): after the intros, so
    /// a node made and removed in one batch has none. A spec that does not play is one line.
    fn startLoops(s: *Sink) void {
        const made = gpa.dupe([2]u32, s.made_loops.items) catch oom();
        defer gpa.free(made);
        s.made_loops.clearRetainingCapacity();
        for (made) |m| {
            if (!s.alive(m[0], m[1])) continue;
            const n = s.node(m[0]);
            const sp = s.specOf(n.name, "data-boink-play", attrOf(n, "data-boink-play").?) orelse continue;
            if (anim.playRefusal(sp)) |why| {
                errPrint("boink-macos: anim: <{s}> data-boink-play: {s}, it does not play\n", .{ n.name, why });
                continue;
            }
            var l = Loop{ .node = m[0], .gen = m[1], .spec = sp };
            if (s.loopPlays(sp)) {
                l.t0 = @floatFromInt(s.now);
                s.tick(.playStart);
            } else if (sp.repeat != 0) continue;
            s.loops.append(gpa, l) catch oom();
        }
    }

    fn alive(s: *const Sink, h: u32, gen: u32) bool {
        return h < s.nodes.items.len and s.nodes.items[h] != null and s.nodes.items[h].?.gen == gen;
    }

    fn loopPlays(s: *const Sink, sp: *const anim.Spec) bool {
        return s.mutant_play_reduce or s.playsNow(sp);
    }

    /// Reduce Motion changed (K5, Anim.swift `reduceChanged`): on, the loops without `always`
    /// stop, and a finite one is gone; off, an endless loop starts again at its first pass.
    fn loopsReduced(s: *Sink) void {
        var k: usize = 0;
        while (k < s.loops.items.len) {
            const l = &s.loops.items[k];
            const sp = l.spec.?;
            if (!s.loopPlays(sp)) {
                if (sp.repeat != 0) {
                    _ = s.loops.swapRemove(k);
                    continue;
                }
                l.t0 = null;
            } else if (l.t0 == null) {
                l.t0 = @floatFromInt(s.now);
                s.tick(.playStart);
            }
            k += 1;
        }
    }

    /// The loop values of node `h` now, or null: none runs, or it is in its delay or past its end.
    fn loopValues(s: *const Sink, h: u32) ?[anim.N]f64 {
        for (s.loops.items) |l| if (l.node == h and s.alive(l.node, l.gen)) {
            const t0 = l.t0 orelse return null;
            const q = anim.passAt(l.spec.?, @as(f64, @floatFromInt(s.now)) - t0) orelse return null;
            return anim.values(l.spec.?, .in, q);
        };
        return null;
    }

    /// The batch's end: the moves of the FLIP marks play, then the leaving blocks with
    /// nothing to play are given back (`boink_engine_left`, its batch applied).
    fn afterBatch(s: *Sink) void {
        s.finishTables();
        s.finishSwaps();
        defer s.startLoops();
        const firsts = gpa.dupe(FlipFirst, s.flip_first.items) catch oom();
        defer gpa.free(firsts);
        s.flip_first.clearRetainingCapacity();
        for (firsts) |f| {
            if (f.node >= s.nodes.items.len or s.nodes.items[f.node] == null) continue;
            const n = s.node(f.node);
            if (n.gen != f.gen or n.parent == NONE) continue;
            if (s.indexIn(n.parent, f.node) == f.index) continue;
            const v = attrOf(n, "data-boink-animate") orelse continue;
            const sp = s.specOf(n.name, "data-boink-animate", v) orelse continue;
            // One play per node: an intro or an outro is not replaced.
            if (s.playOf(f.node)) |pl| if (!pl.flip) continue;
            // A spring is not a FLIP timing (Anim.swift `start`): no play.
            if (!s.playsNow(sp) or sp.spring != null) {
                s.dropPlay(f.node);
                continue;
            }
            s.putPlay(.{ .node = f.node, .gen = n.gen, .spec = sp, .side = .in, .t0 = @floatFromInt(s.now), .flip = true });
        }
        while (s.due_left.items.len > 0) {
            const b = s.due_left.orderedRemove(0);
            s.giveBack(b);
        }
        s.reportLazy();
    }

    /// The shader status of each surface the batch wrote (Drawing.swift `updateShaders` on
    /// Core Graphics): `fallback` while a stage has a source, else `none`; the first `none`
    /// of a surface says nothing. A change is the surface's `shader` event, one turn after
    /// the batch (the Swift host queues it while the batch applies).
    fn settleSurfaces(s: *Sink) void {
        if (s.surf_dirty.items.len == 0) return;
        const dirty = gpa.dupe(u32, s.surf_dirty.items) catch oom();
        defer gpa.free(dirty);
        s.surf_dirty.clearRetainingCapacity();
        var events: std.ArrayList(struct { h: u32, gen: u32, wanted: bool }) = .empty;
        defer events.deinit(gpa);
        for (dirty) |h| {
            if (h >= s.nodes.items.len or s.nodes.items[h] == null) continue;
            const n = s.node(h);
            const none: []const u8 = "";
            const wanted = (attrOf(n, "shader-warp") orelse none).len > 0 or (attrOf(n, "shader-composite") orelse none).len > 0;
            const was = s.reported.get(h);
            const known = was != null and was.?.gen == n.gen;
            if (known and was.?.wanted == wanted) continue;
            s.reported.put(gpa, h, .{ .gen = n.gen, .wanted = wanted }) catch oom();
            if (!known and !wanted) continue;
            events.append(gpa, .{ .h = h, .gen = n.gen, .wanted = wanted }) catch oom();
        }
        for (events.items) |e| {
            if (e.h >= s.nodes.items.len or s.nodes.items[e.h] == null or s.node(e.h).gen != e.gen) continue;
            const r = s.route(e.h, "shader") orelse continue;
            const word: []const u8 = if (e.wanted) "fallback" else "none";
            if (boink_engine_dispatch(r[0], r[1], word.ptr, word.len) == 0) continue;
            s.calls += boink_engine_test_calls();
            s.sync();
        }
    }

    /// The `surface` nodes in the tree under `h`, in tree order.
    fn surfaces(s: *Sink, h: u32, out: *std.ArrayList(u32)) void {
        const n = s.node(h);
        if (n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, "surface")) out.append(gpa, h) catch oom();
        for (n.kids.items) |k| s.surfaces(k, out);
    }

    /// A surface draws at the display's pace: on the frame clock while it is in the tree.
    fn displayPaced(n: *const Node) bool {
        return std.mem.eql(u8, attrOf(n, "pacing") orelse "on-demand", "display");
    }

    /// The forms of surface `h`'s last frame: a display-paced surface's from its last
    /// `frame` (none before), an on-demand one's drawn now (it draws when it is due, and it
    /// is due whenever its scene or a source it reads changes).
    fn lastFrame(s: *Sink, h: u32) []const u8 {
        const n = s.node(h);
        if (displayPaced(n)) {
            const f = s.frames.get(h) orelse return "";
            return if (f.gen == n.gen) f.forms else "";
        }
        return s.drawScene(n);
    }

    /// The forms of surface node `n` with the sources as they are now.
    fn drawScene(s: *Sink, n: *const Node) []u8 {
        s.sources.audio_level = boink_engine_test_audio_level();
        return scene.resolve(gpa, attrOf(n, "scene") orelse "", &s.sources);
    }

    /// `frame MS`: the controlled clock on by MS, and one frame for each display-paced surface.
    fn frame(s: *Sink, ms: u64) void {
        s.frame_ms += ms;
        var list: std.ArrayList(u32) = .empty;
        defer list.deinit(gpa);
        s.surfaces(0, &list);
        for (list.items) |h| {
            const n = s.node(h);
            if (!displayPaced(n)) continue;
            s.frames.put(gpa, h, .{ .gen = n.gen, .forms = s.drawScene(n) }) catch oom();
        }
    }

    /// The outro of leaving block `b` ended: `boink_engine_left`, which must remove it.
    fn giveBack(s: *Sink, b: u64) void {
        for (s.leaving.items, 0..) |x, i| if (x.block == b) {
            _ = s.leaving.orderedRemove(i);
            break;
        };
        if (boink_engine_left(b) == 0) std.debug.panic("sink: left {d}: not a leaving block", .{b});
        s.sync();
    }

    /// The clock is at `s.now`: the plays that reached progress 1 end; a leaving block whose
    /// last outro ended is given back.
    fn animTick(s: *Sink) void {
        if (!s.anim_on) return;
        // A loop ends with its node, and a finite one after its last pass.
        var li: usize = 0;
        while (li < s.loops.items.len) {
            const l = s.loops.items[li];
            const over = if (l.t0) |t0| l.spec.?.repeat != 0 and anim.passAt(l.spec.?, @as(f64, @floatFromInt(s.now)) - t0) == null and @as(f64, @floatFromInt(s.now)) - t0 >= l.spec.?.delay_ms else false;
            if (!s.alive(l.node, l.gen) or over) {
                _ = s.loops.swapRemove(li);
                continue;
            }
            li += 1;
        }
        var ended: std.ArrayList(u64) = .empty;
        defer ended.deinit(gpa);
        var k: usize = 0;
        while (k < s.plays.items.len) {
            const pl = s.plays.items[k];
            const gone = pl.node >= s.nodes.items.len or s.nodes.items[pl.node] == null or s.nodes.items[pl.node].?.gen != pl.gen;
            if (!gone and s.progress(&pl) < 1) {
                k += 1;
                continue;
            }
            if (pl.side == .out and !gone) ended.append(gpa, pl.block) catch oom();
            _ = s.plays.swapRemove(k);
        }
        for (ended.items) |b| {
            const waits = for (s.plays.items) |pl| {
                if (pl.side == .out and pl.block == b) break true;
            } else false;
            const leaving = for (s.leaving.items) |x| {
                if (x.block == b) break true;
            } else false;
            if (!waits and leaving) s.giveBack(b);
        }
    }

    /// The fields of node `h` now: its play's, else the own state.
    fn animValues(s: *Sink, h: u32) [anim.N]f64 {
        var v = if (s.playOf(h)) |pl| anim.values(pl.spec, pl.side, s.progress(pl)) else anim.OWN;
        // A `play:` is additive on the layer (Anim.swift `startLoop`): its opacity adds its
        // change, its transform is concatenated (offsets and angles add, scales multiply).
        if (s.loopValues(h)) |l| {
            v[0] += l[0] - 1;
            for ([_]usize{ 1, 2, 3, 4, 7 }) |k| v[k] += l[k];
            v[5] *= l[5];
            v[6] *= l[6];
        }
        return v;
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

    /// The text nodes under `h`, whitespace collapsed: text nodes next to each other join as
    /// they are (`n={count}` is "n=0"), and an element's edge is one space, as whitespace.
    fn textInto(s: *Sink, h: u32, out: *std.ArrayList(u8)) void {
        var gap = false;
        s.textWalk(h, out, &gap);
    }
    fn textWalk(s: *Sink, h: u32, out: *std.ArrayList(u8), gap: *bool) void {
        const n = s.node(h);
        if (n.kind == ops.PROTO_TEXT or n.kind == ops.PROTO_HOLE_TEXT) {
            for (n.name) |c| {
                if (c == ' ' or c == '\t' or c == '\n') {
                    gap.* = true;
                    continue;
                }
                if (gap.* and out.items.len > 0) out.append(gpa, ' ') catch oom();
                gap.* = false;
                out.append(gpa, c) catch oom();
            }
            return;
        }
        // A menu's items are not text of the view around it (MS-M2), nor a toolbar's (MS-TB1).
        if (n.kind == ops.PROTO_ELEMENT and (holdsMenu(n.name) or std.mem.eql(u8, n.name, "toolbar"))) return;
        gap.* = true;
        // Nor are a dialog's and a sheet's (MS-D1), nor a popover's (MS-P1).
        for (n.kids.items) |k| if (!isModal(s.node(k)) and !isPopover(s.node(k))) s.textWalk(k, out, gap);
        gap.* = true;
    }

    fn textOf(s: *Sink, h: u32) []const u8 {
        var out: std.ArrayList(u8) = .empty;
        s.textInto(h, &out);
        if (out.items.len > 0) return out.items;
        const n = s.node(h);
        return attrOf(n, "title") orelse attrOf(n, "placeholder") orelse "";
    }

    /// The `aria-label` of `n`; an empty one is none (Views.swift `accessibleName`).
    fn ariaLabel(n: *const Node) ?[]const u8 {
        const name = attrOf(n, "aria-label") orelse return null;
        return if (name.len > 0) name else null;
    }

    /// The accessible name: the `aria-label`, else the text nodes, else the `title`, else an
    /// SF Symbol image's symbol (its NSImage description, Views.swift). A placeholder is not a
    /// name (Spec.swift `accessibleName`).
    fn nameOf(s: *Sink, h: u32) []const u8 {
        const n = s.node(h);
        if (ariaLabel(n)) |name| return name;
        // A window's name is its title (NSWindow's AXTitle), not the text of its content.
        if (std.mem.eql(u8, n.name, "window")) return attrOf(n, "title") orelse "";
        if (std.mem.eql(u8, n.name, "dialog")) return attrOf(n, "title") orelse "";
        // A popover has no name but its `aria-label`.
        if (isPopover(n)) return "";
        // A menu's name is its title, a standard menu's the menu's (NSMenu `title`).
        if (holdsMenu(n.name)) return menuTitle(n);
        // An element with a title that holds others is named by the title, not by their text.
        if (isTitled(n.name)) if (attrOf(n, "title")) |title| return title;
        var out: std.ArrayList(u8) = .empty;
        s.textInto(h, &out);
        if (out.items.len > 0) return out.items;
        if (attrOf(n, "title")) |title| return title;
        if (std.mem.eql(u8, n.name, "image")) return attrOf(n, "symbol") orelse "";
        return "";
    }

    /// The window's title (Applier.swift): the main window's `title` (the first `window` in
    /// mount order), else the text of the last mounted `<boink:title>`, else empty.
    fn windowTitle(s: *Sink) []const u8 {
        const first = mainWindow(s);
        if (first != 0) if (attrOf(s.node(first), "title")) |title| return title;
        return if (s.titles.items.len == 0) "" else s.titles.items[s.titles.items.len - 1].text;
    }

    fn findAll(s: *Sink, h: u32, tag: []const u8, text: ?[]const u8, out: *std.ArrayList(u32)) void {
        const n = s.node(h);
        if (n.kind == ops.PROTO_ELEMENT and h != 0 and std.mem.eql(u8, n.name, tag) and
            (text == null or std.mem.eql(u8, s.textOf(h), text.?))) out.append(gpa, h) catch oom();
        for (n.kids.items) |k| s.findAll(k, tag, text, out);
    }

    /// The first element at or under `h`, in the tree's order, that takes the focus; NONE.
    fn firstFocusable(s: *Sink, h: u32) u32 {
        const n = s.node(h);
        // A toolbar's search field is not in the window's key view loop (MS-TB1).
        if (n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, "toolbar")) return NONE;
        if (h != 0 and takesFocus(n)) return h;
        for (n.kids.items) |k| {
            const f = s.firstFocusable(k);
            if (f != NONE) return f;
        }
        return NONE;
    }

    /// C5 routing: the block handle and handler index of `event` on node `h`.
    fn route(s: *Sink, h: u32, event: []const u8) ?struct { u64, u32 } {
        const n = s.node(h);
        const t = s.tmpls.items[n.tmpl].?;
        const proto = h - n.base;
        for (t.handlers) |hd| if (hd.proto == proto and std.mem.eql(u8, hd.event, event)) return .{ n.block, hd.index };
        return null;
    }

    /// The mode word of the handler of `event` on `h` (`Attr.On`: 32 `|prevent`, 64 `|stop`, 128
    /// `|capture`, 256 a samples reader, 512 `|lock`), null without one.
    fn modeOf(s: *Sink, h: u32, event: []const u8) ?u32 {
        const n = s.node(h);
        const t = s.tmpls.items[n.tmpl].?;
        const proto = h - n.base;
        for (t.handlers) |hd| if (hd.proto == proto and std.mem.eql(u8, hd.event, event)) return hd.mode;
        return null;
    }
};

// ---------------------------------------------------------------------------
// The step list
// ---------------------------------------------------------------------------

const Bad = error{ BadStep, Failed };

/// The words of a line: bare words and quoted strings (with `\"`, `\\`, `\n`). A bare `#`
/// starts a comment (the place ` # L:C` of the canonical lines): `cut` is its index, or the
/// line's length.
fn wordsCut(line: []const u8, cut: *usize) Bad![][]const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    cut.* = line.len;
    while (i < line.len) {
        if (line[i] == ' ' or line[i] == '\t') {
            i += 1;
            continue;
        }
        if (line[i] == '#') {
            cut.* = i;
            break;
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

fn words(line: []const u8) Bad![][]const u8 {
    var cut: usize = 0;
    return wordsCut(line, &cut);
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
    var k_shown: usize = 0;
    for (found.items) |h| {
        if (inWaitingModal(s, h)) continue;
        found.items[k_shown] = h;
        k_shown += 1;
    }
    found.shrinkRetainingCapacity(k_shown);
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

var REASON_BUF: [4096]u8 = undefined;
var REASON: []const u8 = "";

/// A failed step: in spec mode its reason goes to the verdict line, else a `FAIL:` line.
fn failf(comptime f: []const u8, args: anytype) Bad {
    if (SPEC) {
        REASON = std.fmt.bufPrint(&REASON_BUF, f, args) catch REASON_BUF[0..];
    } else {
        print("FAIL: " ++ f ++ "\n", args);
    }
    return error.Failed;
}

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
        return failf("no {s} handler on {s} (node {d})", .{ event, s.node(h).name, h });
    };
    const t0 = monoNs();
    if (boink_engine_dispatch(r[0], r[1], data.ptr, data.len) == 0) {
        return failf("{s} dropped (block {d} is gone)", .{ event, r[0] });
    }
    const t1 = monoNs();
    s.calls += boink_engine_test_calls();
    s.sync();
    if (TIME) {
        const check: i64 = @intCast(boink_engine_test_check_ns());
        errPrint("time {s} engine_us {d} check_us {d} sync_us {d}\n", .{ event, @divTrunc(t1 - t0 - check, 1000), @divTrunc(check, 1000), @divTrunc(monoNs() - t1, 1000) });
    }
    try afterTurn(s);
}

/// The wire word of a spec chord (`Control+Alt+Shift+Meta+KEY`, the canonical key syntax of
/// packages/spec; `Primary+` is Command, as `Meta+`): the modifiers `ctrl`, `option`, `shift`, `cmd` in that order, each with a
/// `+`, then the key of `Mac.Key` (docs/BOINK_SCHEMA.md 21.2). Null: not a key of `Mac.Key`.
fn chordWord(chord: []const u8, buf: []u8) ?[]const u8 {
    const eq = std.mem.eql;
    var rest = chord;
    var ctrl = false;
    var alt = false;
    var shift = false;
    var meta = false;
    while (true) {
        if (std.mem.startsWith(u8, rest, "Control+") and rest.len > 8) {
            ctrl = true;
            rest = rest[8..];
        } else if (std.mem.startsWith(u8, rest, "Alt+") and rest.len > 4) {
            alt = true;
            rest = rest[4..];
        } else if (std.mem.startsWith(u8, rest, "Shift+") and rest.len > 6) {
            shift = true;
            rest = rest[6..];
        } else if (std.mem.startsWith(u8, rest, "Meta+") and rest.len > 5) {
            meta = true;
            rest = rest[5..];
        } else if (std.mem.startsWith(u8, rest, "Primary+") and rest.len > 8) {
            // The platform's shortcut key (row KE0): Command on macOS.
            meta = true;
            rest = rest[8..];
        } else break;
    }
    const names = [_][2][]const u8{
        .{ "Enter", "return" },     .{ "Escape", "escape" },         .{ " ", "space" },    .{ "Tab", "tab" },
        .{ "Backspace", "delete" }, .{ "Delete", "forward-delete" }, .{ "Home", "home" },  .{ "End", "end" },
        .{ "PageUp", "page-up" },   .{ "PageDown", "page-down" },    .{ "ArrowUp", "up" }, .{ "ArrowDown", "down" },
        .{ "ArrowLeft", "left" },   .{ "ArrowRight", "right" },      .{ "-", "minus" },    .{ "=", "equal" },
        .{ ",", "comma" },          .{ ".", "period" },              .{ "/", "slash" },
    };
    var key: []const u8 = "";
    for (names) |p| if (eq(u8, rest, p[0])) {
        key = p[1];
    };
    var one: [4]u8 = undefined;
    if (key.len == 0 and rest.len == 1 and std.ascii.isAlphanumeric(rest[0])) {
        one[0] = std.ascii.toLower(rest[0]);
        key = one[0..1];
    }
    if (key.len == 0 and rest.len >= 2 and rest.len <= 3 and rest[0] == 'F') {
        const k = std.fmt.parseInt(u8, rest[1..], 10) catch 0;
        if (k >= 1 and k <= 12) key = std.fmt.bufPrint(&one, "f{d}", .{k}) catch return null;
    }
    if (key.len == 0) return null;
    return std.fmt.bufPrint(buf, "{s}{s}{s}{s}{s}", .{
        if (ctrl) "ctrl+" else "", if (alt) "option+" else "", if (shift) "shift+" else "", if (meta) "cmd+" else "", key,
    }) catch null;
}

/// A key heard (C4): each `shortcut` element that lists the word gets `key` with it. A word
/// with no Command and no Control key is left to a text field or text area that has the
/// focus (the text-entry rule, Shortcuts.swift `hearKey`).
fn hearKey(s: *Sink, word: []const u8) Bad!void {
    // The keys of a composition are the input method's (Shortcuts.swift `composingKeys`).
    if (liveComposition(s) != null) return;
    if (try editKey(s, word)) return;
    // Escape ends the pointer lock (the key monitor of Shortcuts.swift `hear`).
    if (s.locked[0] != NONE and std.mem.eql(u8, word, "escape")) return endLock(s);
    if (std.mem.eql(u8, word, "escape") and try closePopoverAsked(s)) return;
    const front = frontModal(s);
    if (front != NONE and try modalKey(s, front, word)) return;
    // A focused field behind a dialog or sheet is not the key window's.
    if (std.mem.indexOf(u8, word, "cmd+") == null and std.mem.indexOf(u8, word, "ctrl+") == null and
        alive(s, s.focus) and !isBlocked(s, s.focus[0])) return;
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "shortcut", null, &found);
    // A `shortcut` that lists the word takes it, with or without a handler (Shortcuts.swift).
    var taken = false;
    for (found.items) |h| {
        // A `shortcut` in a window applies while that window is the key window (MS-W2).
        if (isBlocked(s, h) or !inKeyWindow(s, h)) continue;
        const keys = Sink.attrOf(s.node(h), "keys") orelse continue;
        var it = std.mem.tokenizeScalar(u8, keys, ' ');
        const listed = while (it.next()) |k| {
            if (std.mem.eql(u8, k, word)) break true;
        } else false;
        taken = taken or listed;
        if (listed and s.route(h, "key") != null) try send(s, h, "key", word);
    }
    // Return goes to the table of the last row click after the key monitor (MC-S19), and Right
    // and Left to an outline (MC-S21).
    if (!taken and std.mem.eql(u8, word, "return") and try activateSelected(s)) return;
    if (!taken and (std.mem.eql(u8, word, "right") or std.mem.eql(u8, word, "left")) and try outlineKey(s, std.mem.eql(u8, word, "right"))) return;
    // AppKit gives the key to the menu bar after the key monitor (MS-M2).
    if (!taken and !s.mutant_menu_keys) try menuKey(s, word);
}

// ---------------------------------------------------------------------------
// Dialogs and sheets (MS-D1, design 0010 mac-shell 3.8), the model of Dialogs.swift: the
// ones on one window wait in mount order, one up at a time, and what is behind it waits.
// ---------------------------------------------------------------------------

fn isModal(n: *const Node) bool {
    return n.kind == ops.PROTO_ELEMENT and (std.mem.eql(u8, n.name, "dialog") or std.mem.eql(u8, n.name, "sheet"));
}

/// Where the elements outside every window, dialog and sheet are: the main window.
fn mainSurface(s: *Sink) u32 {
    return mainWindow(s);
}

/// The window, dialog or sheet that `h` is in.
fn surfaceOf(s: *Sink, h: u32) u32 {
    var cur = s.node(h).parent;
    while (cur != NONE and cur != 0) : (cur = s.node(cur).parent) {
        const n = s.node(cur);
        if (isModal(n) or std.mem.eql(u8, n.name, "window")) return cur;
    }
    return mainSurface(s);
}

/// The first mounted dialog or sheet on `surface`, or NONE.
fn headModal(s: *Sink, surface: u32) u32 {
    for (s.modals.items) |m| if (alive(s, m) and surfaceOf(s, m[0]) == surface) return m[0];
    return NONE;
}

/// Whether the dialog or sheet `h` is the one up on its window, and so is a sheet that holds it.
fn isFront(s: *Sink, h: u32) bool {
    const under = surfaceOf(s, h);
    if (headModal(s, under) != h) return false;
    return !isModal(s.node(under)) or isFront(s, under);
}

/// Whether a locator cannot see `h`: it is, or is in, a dialog or sheet that waits.
fn inWaitingModal(s: *Sink, h: u32) bool {
    var cur = h;
    while (cur != NONE and cur != 0) : (cur = s.node(cur).parent) if (isWaitingModal(s, cur)) return true;
    return false;
}

fn isWaitingModal(s: *Sink, h: u32) bool {
    return h != 0 and isModal(s.node(h)) and !isFront(s, h);
}

/// Whether `h` is behind a dialog or sheet.
fn isBlocked(s: *Sink, h: u32) bool {
    return s.modals.items.len > 0 and headModal(s, surfaceOf(s, h)) != NONE;
}

/// The topmost dialog or sheet of the key window, or NONE.
fn frontModal(s: *Sink) u32 {
    var front: u32 = NONE;
    var on = keyWindow(s);
    while (headModal(s, on) != NONE) {
        front = headModal(s, on);
        on = front;
    }
    return front;
}

/// The batch's end: the dialogs and sheets that went leave the queue, the new ones join it in
/// the tree's order, and a dialog that is up has 1 to 3 buttons.
fn syncModals(s: *Sink) void {
    var k: usize = 0;
    while (k < s.modals.items.len) {
        if (alive(s, s.modals.items[k])) k += 1 else _ = s.modals.orderedRemove(k);
    }
    joinModals(s, 0);
    for (s.modals.items) |m| {
        const n = s.node(m[0]);
        if (!std.mem.eql(u8, n.name, "dialog") or !isFront(s, m[0])) continue;
        var buttons: usize = 0;
        for (n.kids.items) |kid| buttons += @intFromBool(std.mem.eql(u8, s.node(kid).name, "button"));
        if (buttons >= 1 and buttons <= 3) continue;
        var buf: [64]u8 = undefined;
        const message = std.fmt.bufPrint(&buf, "a <dialog> has 1 to 3 buttons, this one has {d}", .{buttons}) catch unreachable;
        boink_host_fatal(message.ptr, message.len);
    }
}

fn joinModals(s: *Sink, h: u32) void {
    const n = s.node(h);
    if (h != 0 and isModal(n)) {
        const known = for (s.modals.items) |m| {
            if (m[0] == h and m[1] == n.gen) break true;
        } else false;
        if (!known) s.modals.append(gpa, .{ h, n.gen }) catch oom();
    }
    for (n.kids.items) |kid| joinModals(s, kid);
}

fn isEnabled(n: *const Node) bool {
    return !std.mem.eql(u8, Sink.attrOf(n, "enabled") orelse "true", "false");
}

/// The first enabled `button` with `role={Cancel}` in `h`, not in a dialog or sheet in it.
fn cancelButton(s: *Sink, h: u32) u32 {
    for (s.node(h).kids.items) |kid| {
        const n = s.node(kid);
        if (isModal(n)) continue;
        if (std.mem.eql(u8, n.name, "button") and std.mem.eql(u8, Sink.attrOf(n, "role") orelse "", "cancel") and isEnabled(n)) return kid;
        const found = cancelButton(s, kid);
        if (found != NONE) return found;
    }
    return NONE;
}

/// A button pressed by a key: its `click` (a form's `submit` for a submit button).
fn activateButton(s: *Sink, h: u32) Bad!void {
    if (Sink.attrOf(s.node(h), "submit") != null) {
        _ = try controlActs(s, h, .{});
        return;
    }
    const wire = pointerWire(s, .{}, 1, 0, 1, 0, false);
    defer gpa.free(wire);
    var chain = pathOf(s, h);
    defer chain.deinit(gpa);
    _ = try bubble(s, chain.items, "click", wire, null);
}

/// A key while `front` is up (Dialogs.swift `modalKey`): true when it is taken.
fn modalKey(s: *Sink, front: u32, word: []const u8) Bad!bool {
    const eq = std.mem.eql;
    if (eq(u8, word, "escape") or eq(u8, word, "cmd+period")) {
        const cancel = cancelButton(s, front);
        if (cancel != NONE) try activateButton(s, cancel) else if (s.route(front, "close") != null) try send(s, front, "close", "close");
        return true;
    }
    if (!eq(u8, word, "return") or !eq(u8, s.node(front).name, "dialog")) return false;
    for (s.node(front).kids.items) |kid| {
        if (!eq(u8, s.node(kid).name, "button")) continue;
        if (isEnabled(s.node(kid))) try activateButton(s, kid);
        return true;
    }
    return false;
}

// Popovers (MS-P1, design 0010 mac-shell 3.12). A `popover` is a node like any other: the
// Swift host shows it in an NSPopover (Popovers.swift). Its content is no text of the element
// around it, and Escape asks it to close.

fn isPopover(n: *const Node) bool {
    return n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, "popover");
}

/// Escape sends `close` to the last mounted popover that has `onclose`; true when one did. A
/// popover behind a dialog or sheet, or in one that waits, is not asked.
fn closePopoverAsked(s: *Sink) Bad!bool {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "popover", null, &found);
    var i = found.items.len;
    while (i > 0) {
        i -= 1;
        const h = found.items[i];
        if (s.route(h, "close") == null or isBlocked(s, h) or inWaitingModal(s, h)) continue;
        try send(s, h, "close", "close");
        return true;
    }
    return false;
}

/// An action step needs an element that no dialog or sheet covers.
fn checkNotBlocked(s: *Sink, h: u32) Bad!void {
    if (isBlocked(s, h)) return failf("{s} waits behind a dialog or sheet", .{s.node(h).name});
}

// ---------------------------------------------------------------------------
// Menus (MS-M2, design 0010 mac-shell 3.5). `menu-bar`, `menu`, `context-menu` and
// `menu-button` hold `menu-item`s; the Swift host makes NSMenus of them (Menus.swift). Here
// the steps `menu`, `context-menu` and `menu-button` choose an item by its path of titles,
// and a key that no `shortcut` takes runs the enabled menu-bar item with those keys.
// ---------------------------------------------------------------------------

/// The elements that hold menu items: their items are no text of a view.
fn holdsMenu(tag: []const u8) bool {
    for ([_][]const u8{ "menu-bar", "menu", "context-menu", "menu-button", "toolbar-menu", "status-item" }) |t| if (std.mem.eql(u8, tag, t)) return true;
    return false;
}

/// The title of a `menu`: its `title`, else the title of the standard menu of its `slot`
/// (`App` for the app menu, whose real title is the app's name).
fn menuTitle(n: *const Node) []const u8 {
    if (Sink.attrOf(n, "title")) |title| return title;
    const slot = Sink.attrOf(n, "slot") orelse return "";
    const titles = [_][2][]const u8{ .{ "app", "App" }, .{ "file", "File" }, .{ "edit", "Edit" }, .{ "view", "View" }, .{ "window", "Window" }, .{ "help", "Help" } };
    for (titles) |t| if (std.mem.eql(u8, t[0], slot)) return t[1];
    return "";
}

fn isEditStandard(word: []const u8) bool {
    for ([_][]const u8{ "undo", "redo", "cut", "copy", "paste", "delete", "select-all" }) |w| if (std.mem.eql(u8, word, w)) return true;
    return false;
}

/// A menu item AppKit lets the user choose: not `enabled=false`, and with an action (an
/// `onclick` or a `standard` command); an item with neither is grey, as an NSMenuItem with
/// no action.
fn menuItemEnabled(s: *Sink, h: u32) bool {
    const n = s.node(h);
    // Behind a dialog or sheet only the edit commands run (Menus.swift).
    if (isBlocked(s, h) and !isEditStandard(Sink.attrOf(n, "standard") orelse "")) return false;
    if (Sink.attrOf(n, "enabled")) |e| if (std.mem.eql(u8, e, "false")) return false;
    return s.route(h, "click") != null or Sink.attrOf(n, "standard") != null;
}

/// The menu item at the end of `path` in the menus of `holders`: menu titles, then the
/// item's title. Each menu with a title of the path is searched, so the menus of one slot
/// and of several menu bars merge, as in the bar.
fn menuItemAt(s: *Sink, holders: []const u32, path: []const []const u8) Bad!u32 {
    var level: std.ArrayList(u32) = .empty;
    defer level.deinit(gpa);
    level.appendSlice(gpa, holders) catch oom();
    for (path, 0..) |title, k| {
        const is_item = k + 1 == path.len;
        var next: std.ArrayList(u32) = .empty;
        for (level.items) |h| for (s.node(h).kids.items) |kid| {
            const n = s.node(kid);
            if (n.kind != ops.PROTO_ELEMENT) continue;
            if (is_item and std.mem.eql(u8, n.name, "menu-item") and std.mem.eql(u8, s.nameOf(kid), title)) {
                next.deinit(gpa);
                return kid;
            }
            if (!is_item and std.mem.eql(u8, n.name, "menu") and std.mem.eql(u8, menuTitle(n), title)) next.append(gpa, kid) catch oom();
        };
        if (is_item or next.items.len == 0) {
            next.deinit(gpa);
            return failf("no {s} \"{s}\" in the menu", .{ if (is_item) "item" else "submenu", title });
        }
        level.deinit(gpa);
        level = next;
    }
    return error.BadStep;
}

/// The user chooses the menu item `h`: it sends `click`. A disabled item cannot be chosen. A
/// `standard` item with no `onclick` does the host's command, which this host does not have.
fn chooseMenuItem(s: *Sink, h: u32) Bad!void {
    if (!menuItemEnabled(s, h)) return failf("the menu item \"{s}\" is disabled", .{s.nameOf(h)});
    if (s.route(h, "click") == null) return;
    return send(s, h, "click", "");
}

/// The `menu-bar` elements that the menu bar shows: those outside every window and those of
/// the key window (MS-M3).
fn keyBars(s: *Sink, bars: *std.ArrayList(u32)) void {
    s.findAll(0, "menu-bar", null, bars);
    var k: usize = 0;
    while (k < bars.items.len) {
        if (inKeyWindow(s, bars.items[k])) k += 1 else _ = bars.orderedRemove(k);
    }
}

/// `menu "TITLE"... "ITEM"`: an item of the menu bar, chosen.
fn chooseInBar(s: *Sink, path: []const []const u8) Bad!void {
    // Edit > Find... is the host's own item, there while a toolbar has a search field.
    if (path.len == 2 and std.mem.eql(u8, path[0], "Edit") and std.mem.eql(u8, path[1], "Find...")) return findInToolbar(s);
    // View > Show Sidebar and the other pane items are the host's, there while the key window
    // has the pane (MS-SP1).
    if (try togglePaneInBar(s, path)) return;
    var bars: std.ArrayList(u32) = .empty;
    defer bars.deinit(gpa);
    keyBars(s, &bars);
    return chooseMenuItem(s, try menuItemAt(s, bars.items, path));
}

/// `context-menu LOC "ITEM"...`: the innermost context menu at `h` (a `context-menu` child of
/// `h` or of an element above it, as `NSView.menu` of the nearest view that has one).
fn chooseInContextMenu(s: *Sink, h: u32, path: []const []const u8) Bad!void {
    var at = h;
    while (at != NONE) : (at = s.node(at).parent) {
        for (s.node(at).kids.items) |kid| {
            const n = s.node(kid);
            if (n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, "context-menu"))
                return chooseMenuItem(s, try menuItemAt(s, &.{kid}, path));
        }
        if (at == 0) break;
    }
    return failf("no context menu at {s} or above it", .{s.node(h).name});
}

/// `menu-button LOC "ITEM"...`: the pull-down menu of the menu button `h`.
fn chooseInMenuButton(s: *Sink, h: u32, path: []const []const u8) Bad!void {
    const n = s.node(h);
    if (!std.mem.eql(u8, n.name, "menu-button") and !std.mem.eql(u8, n.name, "toolbar-menu")) return failf("{s} is not a menu button", .{n.name});
    if (Sink.attrOf(n, "enabled")) |e| if (std.mem.eql(u8, e, "false")) return failf("the menu button \"{s}\" is disabled", .{s.nameOf(h)});
    return chooseMenuItem(s, try menuItemAt(s, &.{h}, path));
}

/// A key that no `shortcut` took: the first enabled menu item of a menu bar whose `keys` is
/// the word runs (NSMenu key equivalents). A disabled one takes the key and does nothing.
fn menuKey(s: *Sink, word: []const u8) Bad!void {
    var bars: std.ArrayList(u32) = .empty;
    defer bars.deinit(gpa);
    keyBars(s, &bars);
    var items: std.ArrayList(u32) = .empty;
    defer items.deinit(gpa);
    for (bars.items) |b| s.findAll(b, "menu-item", null, &items);
    for (items.items) |h| {
        const keys = Sink.attrOf(s.node(h), "keys") orelse continue;
        if (!std.mem.eql(u8, keys, word)) continue;
        if (!menuItemEnabled(s, h)) return;
        return chooseMenuItem(s, h);
    }
}

/// The state of a menu-bar item for `expect-menu-item`: `enabled` or `disabled`, `checked` or
/// `unchecked`.
fn expectMenuItem(s: *Sink, state: []const u8, path: []const []const u8) Bad!void {
    var bars: std.ArrayList(u32) = .empty;
    defer bars.deinit(gpa);
    keyBars(s, &bars);
    const h = try menuItemAt(s, bars.items, path);
    const eq = std.mem.eql;
    const got: []const u8 = if (eq(u8, state, "enabled") or eq(u8, state, "disabled"))
        (if (menuItemEnabled(s, h)) "enabled" else "disabled")
    else if (eq(u8, state, "checked") or eq(u8, state, "unchecked"))
        (if (checked(s.node(h))) "checked" else "unchecked")
    else
        return error.BadStep;
    if (!eq(u8, got, state)) return failf("the item is {s}", .{got});
}

/// The quoted words of `w`, without their quotes; at least `min` of them.
fn quotedPath(w: []const []const u8, min: usize, buf: [][]const u8) Bad![]const []const u8 {
    if (w.len < min or w.len > buf.len) return error.BadStep;
    for (0..w.len) |k| buf[k] = try text1(w, k);
    return buf[0..w.len];
}

/// The element of `h` (handle, gen) is still mounted.
fn alive(s: *const Sink, e: [2]u32) bool {
    return e[0] < s.nodes.items.len and s.nodes.items[e[0]] != null and s.nodes.items[e[0]].?.gen == e[1];
}

/// The pointer is over element `h`: the elements at or above it that listen for `hover`,
/// outermost first, are the new chain; what left it gets `leave`, innermost first, then what
/// joined it gets `enter`, outermost first (Hover.swift `hover`).
fn pointerMove(s: *Sink, h: u32) Bad!void {
    var next: std.ArrayList([2]u32) = .empty;
    defer next.deinit(gpa);
    var cur = h;
    while (cur != NONE and cur != 0) {
        const n = s.node(cur);
        if (s.route(cur, "hover") != null) next.append(gpa, .{ cur, n.gen }) catch oom();
        cur = n.parent;
    }
    std.mem.reverse([2]u32, next.items);
    var live: std.ArrayList([2]u32) = .empty;
    defer live.deinit(gpa);
    for (s.hovered.items) |e| if (alive(s, e)) live.append(gpa, e) catch oom();
    var kept: usize = 0;
    while (kept < live.items.len and kept < next.items.len and live.items[kept][0] == next.items[kept][0] and live.items[kept][1] == next.items[kept][1]) kept += 1;
    s.hovered.clearRetainingCapacity();
    s.hovered.appendSlice(gpa, next.items) catch oom();
    var i = live.items.len;
    while (i > kept) {
        i -= 1;
        if (alive(s, live.items[i])) try send(s, live.items[i][0], "hover", "leave");
    }
    for (next.items[kept..]) |e| if (alive(s, e)) try send(s, e[0], "hover", "enter");
}

// ---------------------------------------------------------------------------
// Pointer events (EV7): the model of platforms/macos/host/Pointer.swift
// ---------------------------------------------------------------------------
//
// The same rules as the Swift host's event monitor, on nominal geometry (this host has no
// layout: every element is a box of 100 x 100 CSS px at the origin, and a point is its centre, as
// the native runner has it) and the fake clock:
//
// - an event goes to the elements on the path from the target up, each handler once, the nearest
//   first; a handler with `|stop` ends the walk after it (hover and lock do not bubble);
// - a press is a pointer that is down (`held`); the nearest `onpointerdown|capture` on its path
//   takes it: its moves, up and cancel go to that element, and its path, until the up or the
//   cancel (G7); the nearest `onpointerdown|lock` locks it (`lock` true, `lock` false on the end);
// - a control (button, checkbox) acts when the pointer goes up on it, before `pointerup`: a button's
//   own `click`, a checkbox's `change`; then `pointerup`, then the `click` of the elements around
//   it, so every handler of one action sees the committed value (G4). Another element gets
//   `pointerup`, then `click` (`auxclick` for another button) on the common ancestor of the press
//   and the release; a secondary press sends `contextmenu` after `pointerdown`.

const MODE_STOP: u32 = 64;
const MODE_CAPTURE: u32 = 128;
const MODE_SAMPLES: u32 = 256;
const MODE_LOCK: u32 = 512;

/// A pointer that is down: its id, the W3C bits of the buttons held, the element it went down on
/// and the one that captured it (handle, gen; NONE for none).
const Held = struct { id: u32, bits: u32, down: [2]u32, capture: [2]u32 };

/// The options of a pointer step (`Step.Ptr`): the button (the wire's `B`: 1 primary, 2 middle, 3
/// secondary, 4 back, 5 forward), the modifier bits of the wire (1 Command, 2 Shift, 4 Option, 8
/// Control), the kind (0 mouse, 1 pen), the pressure in thousandths, the pointer id (0: the kind's),
/// the click count (0: 1) and the zoom of a wheel.
const Ptr = struct { button: u32 = 1, mods: u32 = 0, kind: u32 = 0, pressure: ?i64 = null, id: u32 = 0, clicks: u32 = 0, zoom: bool = false };

/// What the engine asked of the pointer in the last turn (`boink_host_pointer`): 1 let the pointer
/// `id` go, 2 end the lock. They run after the turn (`afterTurn`).
const PointerCall = struct { what: u32, id: u64 };
var POINTER_CALLS: [16]PointerCall = undefined;
var POINTER_N: usize = 0;

export fn boink_host_pointer(what: u32, id: u64) void {
    if (POINTER_N < POINTER_CALLS.len) {
        POINTER_CALLS[POINTER_N] = .{ .what = what, .id = id };
        POINTER_N += 1;
    }
}

/// The options after the locator of a pointer step. `:kind touch` and `:ms` are not read here (the
/// spec layer refuses them for this runner).
fn parsePtr(w: []const []const u8) Bad!Ptr {
    const eq = std.mem.eql;
    var o = Ptr{};
    var i: usize = 0;
    while (i < w.len) : (i += 1) {
        const k = w[i];
        if (eq(u8, k, ":zoom")) {
            o.zoom = true;
            continue;
        }
        if (i + 1 >= w.len) return error.BadStep;
        i += 1;
        const v = w[i];
        if (eq(u8, k, ":button")) {
            const names = [_][]const u8{ "primary", "middle", "secondary", "back", "forward" };
            o.button = for (names, 1..) |nm, b| {
                if (eq(u8, v, nm)) break @intCast(b);
            } else return error.BadStep;
        } else if (eq(u8, k, ":mods")) {
            if (!isQuoted(v)) return error.BadStep;
            var it = std.mem.tokenizeScalar(u8, v[1..], '+');
            while (it.next()) |m| {
                if (eq(u8, m, "Primary") or eq(u8, m, "Meta")) o.mods |= 1 else if (eq(u8, m, "Shift")) o.mods |= 2 else if (eq(u8, m, "Alt")) o.mods |= 4 else if (eq(u8, m, "Control")) o.mods |= 8 else return error.BadStep;
            }
        } else if (eq(u8, k, ":kind")) {
            o.kind = if (eq(u8, v, "mouse")) 0 else if (eq(u8, v, "pen")) 1 else return error.BadStep;
        } else if (eq(u8, k, ":pressure")) {
            const f = std.fmt.parseFloat(f64, v) catch return error.BadStep;
            o.pressure = @intFromFloat(@round(f * 1000));
        } else if (eq(u8, k, ":id")) {
            o.id = std.fmt.parseInt(u32, v, 10) catch return error.BadStep;
        } else if (eq(u8, k, ":clicks")) {
            o.clicks = std.fmt.parseInt(u32, v, 10) catch return error.BadStep;
        } else return error.BadStep;
    }
    return o;
}

fn ptrId(o: Ptr) u32 {
    return if (o.id != 0) o.id else if (o.kind == 1) 2 else 1;
}

/// The W3C bit of the button `b` (the wire's `B`).
fn buttonBit(b: u32) u32 {
    return switch (b) {
        1 => 1,
        2 => 4,
        3 => 2,
        4 => 8,
        else => 16,
    };
}

/// The wire of a pointer event (docs ev-events 7): the point is the centre of the nominal box, the
/// time the fake clock in microseconds. With `samples`, the move's one sample follows after `;`.
fn pointerWire(s: *const Sink, o: Ptr, b: u32, bs: u32, cl: u32, p: i64, samples: bool) []u8 {
    var out: std.ArrayList(u8) = .empty;
    const t = s.now * 1000;
    out.print(gpa, "5000 5000 5000 5000 10000 10000 0 0 {d} {d} {d} {d} {d} {d} {d} {d} 0 0 0 0 100 100", .{ b, bs, o.mods | 16, o.kind, ptrId(o), cl, t, p }) catch oom();
    if (samples) out.print(gpa, ";5000 5000 5000 5000 {d} {d}", .{ p, t }) catch oom();
    return out.items;
}

fn heldOf(s: *Sink, id: u32) ?*Held {
    for (s.held.items) |*h| if (h.id == id) return h;
    return null;
}

fn dropHeld(s: *Sink, id: u32) void {
    for (s.held.items, 0..) |h, i| if (h.id == id) {
        _ = s.held.orderedRemove(i);
        return;
    };
}

/// The element that captured the pointer, while it is mounted (the mutant `capture-ignored`
/// never retargets).
fn captureOf(s: *const Sink, h: ?*Held) ?[2]u32 {
    if (s.mutant_capture) return null;
    const x = h orelse return null;
    return if (x.capture[0] != NONE and alive(s, x.capture)) x.capture else null;
}

/// The elements from `h` up (not the window), as (handle, gen).
fn pathOf(s: *Sink, h: u32) std.ArrayList([2]u32) {
    var out: std.ArrayList([2]u32) = .empty;
    var cur = h;
    while (cur != NONE and cur != 0) {
        const n = s.node(cur);
        out.append(gpa, .{ cur, n.gen }) catch oom();
        // A dialog or sheet is a window of its own.
        cur = if (isModal(n)) NONE else n.parent;
    }
    return out;
}

/// One event at `h`, once; false when it has no handler or its block is gone.
fn fire(s: *Sink, h: u32, event: []const u8, data: []const u8) Bad!bool {
    const r = s.route(h, event) orelse return false;
    if (boink_engine_dispatch(r[0], r[1], data.ptr, data.len) == 0) return false;
    s.calls += boink_engine_test_calls();
    s.sync();
    try afterTurn(s);
    return true;
}

/// `event` to the handlers on `chain`, the nearest first; a handler with `|stop` ends the walk. A
/// samples reader gets `with_samples` when there is one. The number of handlers that ran.
fn bubble(s: *Sink, chain: []const [2]u32, event: []const u8, data: []const u8, with_samples: ?[]const u8) Bad!u32 {
    var n: u32 = 0;
    for (chain) |e| {
        if (!alive(s, e)) continue;
        const mode = s.modeOf(e[0], event) orelse continue;
        const d = if (mode & MODE_SAMPLES != 0) (with_samples orelse data) else data;
        if (try fire(s, e[0], event, d)) n += 1;
        if (mode & MODE_STOP != 0) break;
    }
    return n;
}

/// The nearest element at or above `h` with a `lock` handler gets `on`.
fn tellLock(s: *Sink, h: [2]u32, on: bool) Bad!void {
    var chain = pathOf(s, h[0]);
    defer chain.deinit(gpa);
    for (chain.items) |e| {
        if (s.route(e[0], "lock") != null) {
            _ = try fire(s, e[0], "lock", if (on) "true" else "false");
            return;
        }
    }
}

fn endLock(s: *Sink) Bad!void {
    const l = s.locked;
    if (l[0] == NONE) return;
    s.locked = .{ NONE, 0 };
    if (alive(s, l)) try tellLock(s, l, false);
}

/// The calls the engine made in the turn that ended (`Ctx.release_pointer!`, `unlock_pointer!`).
/// A `window` that opened in the last turn hears its opening state (`state`, else `normal`),
/// one turn, as the Swift host sends it after the window's first layout (Windows.swift). It
/// comes to the front, so it is the key window, unless it is hidden.
fn openWindows(s: *Sink) Bad!void {
    var k: usize = 0;
    while (k < s.opened.items.len) {
        if (alive(s, s.opened.items[k])) k += 1 else _ = s.opened.orderedRemove(k);
    }
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "window", null, &found);
    for (found.items) |h| {
        const e = [2]u32{ h, s.node(h).gen };
        const known = for (s.opened.items) |o| {
            if (std.meta.eql(o, e)) break true;
        } else false;
        if (known) continue;
        s.opened.append(gpa, e) catch oom();
        if (isVisible(s, h)) raise(s, h);
        if (s.route(h, "state") != null) try send(s, h, "state", Sink.attrOf(s.node(h), "state") orelse "normal");
    }
}

fn afterTurn(s: *Sink) Bad!void {
    while (POINTER_N > 0) {
        const c = POINTER_CALLS[0];
        std.mem.copyForwards(PointerCall, POINTER_CALLS[0 .. POINTER_N - 1], POINTER_CALLS[1..POINTER_N]);
        POINTER_N -= 1;
        if (c.what == 1) {
            if (heldOf(s, @intCast(c.id))) |h| h.capture = .{ NONE, 0 };
        } else try endLock(s);
    }
    // What the app asked of the host (`boink_engine_ask`): a history move needs nothing here (the Swift
    // host keeps scroll positions with it), a load is left to the system, and a
    // focus request moves the focus.
    while (true) {
        var from: u32 = 0;
        var to: u32 = 0;
        var text: [*]const u8 = "".ptr;
        var len: usize = 0;
        const kind = boink_engine_ask(&from, &to, &text, &len);
        if (kind == 0) break;
        // A phone effect of `Mobile`: the line that a real host's log has.
        if (kind == 4 and std.mem.startsWith(u8, text[0..len], "boink:")) {
            put("open ");
            quoted(text[0..len]);
            put("\n");
        }
        if (kind == 5) try focusBySelector(s, text[0..len]);
        if (kind == 6) scrollTo(s, text[0..len]);
    }
    try openWindows(s);
}

/// The first lazy list at or in the first element `sel` matches (`#id`, else a tag name), or NONE.
fn lazyIn(s: *Sink, h: u32, sel: []const u8, inside: *bool) u32 {
    const n = s.node(h);
    if (n.kind != ops.PROTO_ELEMENT) return NONE;
    if (!inside.*) {
        const hit = if (sel.len > 1 and sel[0] == '#') std.mem.eql(u8, Sink.attrOf(n, "id") orelse "\x00", sel[1..]) else std.mem.eql(u8, n.name, sel);
        if (hit) inside.* = true;
    }
    if (inside.* and s.tables.get(h) != null and s.tables.get(h).?.lazy != null) return h;
    for (n.kids.items) |k| {
        const was = inside.*;
        const f = lazyIn(s, k, sel, inside);
        if (f != NONE) return f;
        // Only the subtree of the first match counts: leaving it ends the search.
        if (!was and inside.*) return NONE;
    }
    return NONE;
}

/// `ctx.scroll_to!` (`SELECTOR\nk KEY ALIGN` or `SELECTOR\ni INDEX ALIGN`) on a host with no layout (the
/// rule of `TestHost.scroll_to`): `start`, `center`, `end` put the place first, in the middle or last
/// in a slice of `initial` rows; `nearest` moves the slice only when the place is out of it.
fn scrollTo(s: *Sink, text: []const u8) void {
    const nl = std.mem.indexOfScalar(u8, text, '\n') orelse return;
    var inside = false;
    const l = lazyIn(s, 0, text[0..nl], &inside);
    if (l == NONE) return;
    const lz = s.tables.get(l).?.lazy.?;
    if (lz.len == 0) return;
    const req = text[nl + 1 ..];
    if (req.len < 5 or req[1] != ' ') return;
    const last_sp = std.mem.lastIndexOfScalar(u8, req, ' ') orelse return;
    if (last_sp < 2) return;
    const what = req[2..last_sp];
    const align_ = req[last_sp + 1 ..];
    var place: u32 = undefined;
    if (req[0] == 'i') {
        const i = std.fmt.parseInt(u32, what, 10) catch return;
        place = @min(i, lz.len - 1);
    } else if (req[0] == 'k') {
        place = boink_engine_lazy_find(lz.block, lz.slot, what.ptr, what.len);
        if (place == NONE) return;
    } else return;
    const size = lz.initial;
    const eq = std.mem.eql;
    var start: u32 = place;
    if (eq(u8, align_, "center")) {
        start = place -| size / 2;
    } else if (eq(u8, align_, "end") or (eq(u8, align_, "nearest") and place >= lz.end)) {
        start = (place + 1) -| size;
    } else if (eq(u8, align_, "nearest") and place >= lz.start) {
        return;
    }
    s.rangeLazy(l, start, start + size);
}

/// A date, time or color picker: it tells of a new value with `change`, not `input`.
fn isPicker(name: []const u8) bool {
    for ([_][]const u8{ "date-picker", "time-picker", "color-picker" }) |p| if (std.mem.eql(u8, name, p)) return true;
    return false;
}

/// The elements named by their `title`, not by the text of what they hold.
fn isTitled(name: []const u8) bool {
    for ([_][]const u8{ "group-box", "disclosure", "tab" }) |t| if (std.mem.eql(u8, name, t)) return true;
    return false;
}

/// Whether what `h` holds is out of sight, so no locator finds it: a closed disclosure, a page of
/// `<tabs>` that is not selected.
fn hidesKids(s: *Sink, h: u32) bool {
    const n = s.node(h);
    if (std.mem.eql(u8, n.name, "tab")) return selectedTab(s, n.parent) != h;
    return std.mem.eql(u8, n.name, "disclosure") and !std.mem.eql(u8, Sink.attrOf(n, "open") orelse "false", "true");
}

/// The tab of `tabs` that shows: the first whose title is the `value`, else the first one.
fn selectedTab(s: *Sink, tabs: u32) u32 {
    const value = Sink.attrOf(s.node(tabs), "value");
    var first: u32 = NONE;
    for (s.node(tabs).kids.items) |k| {
        const kid = s.node(k);
        if (!std.mem.eql(u8, kid.name, "tab")) continue;
        if (first == NONE) first = k;
        const title = Sink.attrOf(kid, "title") orelse "";
        if (value) |v| if (std.mem.eql(u8, title, v)) return k;
    }
    return first;
}

/// The opposite of a disclosure's `open`: what a click on its triangle sends.
fn toggled(n: *const Node) []const u8 {
    return if (std.mem.eql(u8, Sink.attrOf(n, "open") orelse "false", "true")) "false" else "true";
}

/// A one-line text field, which `type`, `fill` and the caret steps edit.
fn isTextField(name: []const u8) bool {
    for ([_][]const u8{ "text-field", "search-field", "combo-box", "toolbar-search" }) |f| if (std.mem.eql(u8, name, f)) return true;
    return false;
}

/// An element a focus request may reach: the controls that take the first responder.
fn focusTarget(n: *const Node) bool {
    if (n.kind != ops.PROTO_ELEMENT) return false;
    const eq = std.mem.eql;
    if (!(isTextField(n.name) or eq(u8, n.name, "text-area") or eq(u8, n.name, "checkbox") or eq(u8, n.name, "dropdown") or eq(u8, n.name, "segmented") or eq(u8, n.name, "picker") or eq(u8, n.name, "slider") or eq(u8, n.name, "switch") or eq(u8, n.name, "stepper") or eq(u8, n.name, "radio") or isPicker(n.name))) return false;
    return !eq(u8, Sink.attrOf(n, "enabled") orelse "true", "false");
}

/// The first (or last) element in the tree's order that `sel` matches and that takes the focus:
/// `#id` (its `id` attribute) or `[invalid]` (its `invalid` attribute is true).
fn findBySelector(s: *Sink, h: u32, sel: []const u8, last: bool, found: *u32) void {
    if (found.* != NONE and !last) return;
    const n = s.node(h);
    if (h != 0 and (focusTarget(n) or isWindow(n))) {
        const hit = if (sel.len > 1 and sel[0] == '#')
            std.mem.eql(u8, Sink.attrOf(n, "id") orelse "\x00", sel[1..])
        else if (std.mem.eql(u8, sel, "[invalid]"))
            std.mem.eql(u8, Sink.attrOf(n, "invalid") orelse "false", "true")
        else
            false;
        if (hit) found.* = h;
    }
    for (n.kids.items) |k| findBySelector(s, k, sel, last, found);
}

/// `ctx.focus!(selector)` (`first\nSELECTOR` or `last\nSELECTOR`): the first or last matching
/// element becomes the first responder (the Swift host's `focusBySelector`). Its window comes
/// to the front and is the key window, unless it is hidden (MS-W2); a `window` matches too.
fn focusBySelector(s: *Sink, text: []const u8) Bad!void {
    const nl = std.mem.indexOfScalar(u8, text, '\n') orelse return;
    var found: u32 = NONE;
    findBySelector(s, 0, text[nl + 1 ..], s.mutant_focus_last or std.mem.eql(u8, text[0..nl], "last"), &found);
    if (found == NONE) return;
    const w = windowOf(s, found);
    if (w != NONE and !isHidden(s, w)) raise(s, w);
    if (found != w and !hasFocus(s, found)) try moveFocus(s, found);
}

/// The pointer moves onto `h`: the hover chain, unless the pointer is captured or locked.
fn ptrHover(s: *Sink, h: u32, o: Ptr) Bad!void {
    if (captureOf(s, heldOf(s, ptrId(o))) == null and s.locked[0] == NONE) try pointerMove(s, h);
}

fn ptrMove(s: *Sink, h: u32, o: Ptr) Bad!u32 {
    const held = heldOf(s, ptrId(o));
    const cap = captureOf(s, held);
    try ptrHover(s, h, o);
    const target: u32 = if (cap) |c| c[0] else if (s.locked[0] != NONE and alive(s, s.locked)) s.locked[0] else h;
    const bits: u32 = if (held) |x| x.bits else 0;
    const p: i64 = o.pressure orelse if (bits != 0) 500 else 0;
    const plain = pointerWire(s, o, 0, bits, 0, p, false);
    defer gpa.free(plain);
    const smp = pointerWire(s, o, 0, bits, 0, p, true);
    defer gpa.free(smp);
    var chain = pathOf(s, target);
    defer chain.deinit(gpa);
    return bubble(s, chain.items, "pointermove", plain, smp);
}

fn ptrDown(s: *Sink, h: u32, o: Ptr) Bad!u32 {
    const id = ptrId(o);
    if (heldOf(s, id) == null) s.held.append(gpa, .{ .id = id, .bits = 0, .down = .{ h, s.node(h).gen }, .capture = .{ NONE, 0 } }) catch oom();
    const held = heldOf(s, id).?;
    held.bits |= buttonBit(o.button);
    var chain = pathOf(s, h);
    defer chain.deinit(gpa);
    var lock: ?[2]u32 = null;
    held.capture = .{ NONE, 0 };
    for (chain.items) |e| {
        const mode = s.modeOf(e[0], "pointerdown") orelse continue;
        if (mode & MODE_CAPTURE != 0 and held.capture[0] == NONE) held.capture = e;
        if (mode & MODE_LOCK != 0 and lock == null) lock = e;
    }
    const bits = held.bits;
    const down = pointerWire(s, o, o.button, bits, 0, o.pressure orelse 500, false);
    defer gpa.free(down);
    var n = try bubble(s, chain.items, "pointerdown", down, null);
    if (o.button == 3) {
        const menu = pointerWire(s, o, 3, bits, 0, 0, false);
        defer gpa.free(menu);
        n += try bubble(s, chain.items, "contextmenu", menu, null);
    }
    if (lock) |l| {
        s.locked = l;
        try tellLock(s, l, true);
    }
    return n;
}

fn isControl(name: []const u8) bool {
    for ([_][]const u8{ "button", "checkbox", "switch", "radio", "stepper", "slider", "dropdown", "segmented", "picker", "file-button", "link", "disclosure", "date-picker", "time-picker", "color-picker" }) |c| if (std.mem.eql(u8, name, c)) return true;
    return false;
}

/// The first element of `a`'s path that is on `b`'s too (handle, gen), or null.
fn commonAncestor(s: *Sink, a: [2]u32, b: u32) ?[2]u32 {
    if (!alive(s, a)) return null;
    var pa = pathOf(s, a[0]);
    defer pa.deinit(gpa);
    var pb = pathOf(s, b);
    defer pb.deinit(gpa);
    for (pa.items) |x| for (pb.items) |y| if (x[0] == y[0]) return x;
    return null;
}

/// A control's own action at the release: a button's `click` (a form's `submit` for a submit
/// button), a link's `click` and `href`, a checkbox's or switch's `change` to the opposite of its state, a radio's `change`, a disclosure's
/// `toggle`.
fn controlActs(s: *Sink, h: u32, o: Ptr) Bad!u32 {
    const n = s.node(h);
    if (std.mem.eql(u8, n.name, "button")) {
        if (Sink.attrOf(n, "submit") != null) {
            var cur = n.parent;
            while (cur != NONE and cur != 0 and !std.mem.eql(u8, s.node(cur).name, "form")) cur = s.node(cur).parent;
            if (cur != NONE and cur != 0 and try fire(s, cur, "submit", "")) return 1;
            return 0;
        }
        const w = pointerWire(s, o, 1, 0, if (o.clicks == 0) 1 else o.clicks, 0, false);
        defer gpa.free(w);
        return @intFromBool(try fire(s, h, "click", w));
    }
    if (std.mem.eql(u8, n.name, "link")) return linkActs(s, h, o);
    if (std.mem.eql(u8, n.name, "disclosure")) return @intFromBool(try fire(s, h, "toggle", toggled(n)));
    if (std.mem.eql(u8, n.name, "radio")) return @intFromBool(try fire(s, h, "change", "true"));
    if (std.mem.eql(u8, n.name, "checkbox") or std.mem.eql(u8, n.name, "switch")) return @intFromBool(try fire(s, h, "change", if (checked(n)) "false" else "true"));
    return 0;
}

/// A link's `click`, then its `href`: a path from `/` is a push of the route (Groups.swift
/// `follow`). Another URL opens with the system, which this host has none of.
fn linkActs(s: *Sink, h: u32, o: Ptr) Bad!u32 {
    // The click handler can remove the link: the href is read first.
    const href = gpa.dupe(u8, Sink.attrOf(s.node(h), "href") orelse "") catch oom();
    defer gpa.free(href);
    const w = pointerWire(s, o, 1, 0, if (o.clicks == 0) 1 else o.clicks, 0, false);
    defer gpa.free(w);
    var ran: u32 = @intFromBool(try fire(s, h, "click", w));
    if (std.mem.startsWith(u8, href, "/") and !std.mem.startsWith(u8, href, "//")) {
        boink_engine_nav_push(href.ptr, href.len);
        s.calls += boink_engine_test_calls();
        s.sync();
        try afterTurn(s);
        ran += 1;
    } else if (href.len > 0) ran += 1;
    return ran;
}

fn ptrUp(s: *Sink, h: u32, o: Ptr) Bad!u32 {
    const id = ptrId(o);
    const held = heldOf(s, id);
    const cap = captureOf(s, held);
    const target: u32 = if (cap) |c| c[0] else h;
    const down: [2]u32 = if (held) |x| x.down else .{ h, s.node(h).gen };
    const bit = buttonBit(o.button);
    const rest: u32 = if (held) |x| x.bits & ~bit else 0;
    const up = pointerWire(s, o, o.button, rest, 0, o.pressure orelse 0, false);
    defer gpa.free(up);
    var chain = pathOf(s, target);
    defer chain.deinit(gpa);
    // The click goes to the common ancestor of the press and the release (the capturing element
    // when captured).
    const ct = commonAncestor(s, down, target);
    const same_control = if (ct) |c| (c[0] == target and down[0] == target and isControl(s.node(c[0]).name)) else false;
    var click_chain: std.ArrayList([2]u32) = .empty;
    defer click_chain.deinit(gpa);
    if (ct) |c| {
        var full = pathOf(s, c[0]);
        defer full.deinit(gpa);
        // A control's own click is its action (`controlActs`): the click goes to the elements around it.
        const skip: usize = if (same_control) 1 else 0;
        click_chain.appendSlice(gpa, full.items[skip..]) catch oom();
    }
    const clicks: u32 = if (o.clicks == 0) 1 else o.clicks;
    const click_wire = pointerWire(s, o, o.button, 0, clicks, 0, false);
    defer gpa.free(click_wire);
    const click_event: []const u8 = if (o.button == 1) "click" else "auxclick";
    const acts = same_control and o.button == 1;
    var n: u32 = 0;
    // Mutant `click-before-action`: the elements around a control get its click before the action.
    if (s.mutant_click_first and acts) n += try bubble(s, click_chain.items, click_event, click_wire, null);
    if (acts) n += try controlActs(s, target, o);
    n += try bubble(s, chain.items, "pointerup", up, null);
    if (held) |x| {
        x.bits = rest;
        if (rest == 0) dropHeld(s, id);
    }
    if (!(s.mutant_click_first and acts)) n += try bubble(s, click_chain.items, click_event, click_wire, null);
    return n;
}

fn ptrCancel(s: *Sink, h: u32, o: Ptr) Bad!u32 {
    const id = ptrId(o);
    const cap = captureOf(s, heldOf(s, id));
    const w = pointerWire(s, o, 0, 0, 0, 0, false);
    defer gpa.free(w);
    var chain = pathOf(s, if (cap) |c| c[0] else h);
    defer chain.deinit(gpa);
    const n = try bubble(s, chain.items, "pointercancel", w, null);
    dropHeld(s, id);
    return n;
}

/// `wheel LOC DY`: `X Y DX DY DZ Z F` with the point at the box's centre; Control (the physical
/// key) with the wheel, or `:zoom`, is a zoom.
fn ptrWheel(s: *Sink, h: u32, dy: i64, o: Ptr) Bad!u32 {
    var buf: [96]u8 = undefined;
    const zoom = o.zoom or o.mods & 8 != 0;
    const w = std.fmt.bufPrint(&buf, "5000 5000 0 {d} 0 {d} {d}", .{ dy * 100, @intFromBool(zoom), o.mods }) catch return error.BadStep;
    var chain = pathOf(s, h);
    defer chain.deinit(gpa);
    return bubble(s, chain.items, "wheel", w, null);
}

/// A click as a person makes it: the pointer moves onto the element, goes down and up.
fn ptrClick(s: *Sink, h: u32, o: Ptr) Bad!void {
    try ptrHover(s, h, o);
    var n = try ptrDown(s, h, o);
    n += try ptrUp(s, h, o);
    if (n == 0) return failf("no click handler on {s}", .{s.node(h).name});
}

fn advance(s: *Sink, ms: i64) Bad!void {
    const end = s.now + ms;
    var fires: usize = 0;
    while (true) {
        // The earliest due of the timers and the `every` subscriptions (a timer first on a tie).
        var best_timer: ?usize = null;
        for (s.timers.items, 0..) |t, i| {
            if (t.due > end) continue;
            if (best_timer == null or t.due < s.timers.items[best_timer.?].due) best_timer = i;
        }
        var best_every: ?usize = null;
        for (s.everies.items, 0..) |e, i| {
            if (e.due > end) continue;
            if (best_every == null or e.due < s.everies.items[best_every.?].due) best_every = i;
        }
        if (best_timer == null and best_every == null) break;
        fires += 1;
        if (fires > MAX_FIRES) return failf("more than {d} timer fires in one advance", .{MAX_FIRES});
        const use_timer = best_timer != null and (best_every == null or s.timers.items[best_timer.?].due <= s.everies.items[best_every.?].due);
        if (use_timer) {
            const t = s.timers.orderedRemove(best_timer.?);
            s.now = t.due;
            s.animTick();
            if (boink_engine_timer(t.id, s.now) != 0) s.calls += boink_engine_test_calls();
            s.sync();
        } else {
            const e = &s.everies.items[best_every.?];
            const block = e.block;
            const index = e.index;
            s.now = e.due;
            s.animTick();
            e.due += e.period;
            var buf: [24]u8 = undefined;
            const data = std.fmt.bufPrint(&buf, "{d}", .{s.now}) catch unreachable;
            if (boink_engine_fire(block, index, data.ptr, data.len) != 0) {
                s.calls += boink_engine_test_calls();
            } else {
                // The block is gone: its subscription with it.
                for (s.everies.items, 0..) |x, i| if (x.block == block and x.index == index) {
                    _ = s.everies.orderedRemove(i);
                    break;
                };
            }
            s.sync();
        }
    }
    s.now = end;
    s.animTick();
}

/// The field `h` gets the focus, with the caret at the end of its value, unless it has it.
fn focusField(s: *Sink, h: u32) Bad![]const u8 {
    const n = s.node(h);
    if (!isTextField(n.name)) {
        print("FAIL: {s} (node {d}) is not a text-field\n", .{ n.name, h });
        return error.Failed;
    }
    if (!hasFocus(s, h)) {
        try moveFocus(s, h);
        if (!hasFocus(s, h)) return failf("{s} (node {d}) went away when it got the focus", .{ s.node(h).name, h });
    }
    const value = Sink.attrOf(s.node(h), "value") orelse "";
    s.caret = @min(s.caret, value.len);
    return value;
}

fn hasFocus(s: *Sink, h: u32) bool {
    return s.focus[0] == h and alive(s, s.focus);
}

/// An element that takes the keyboard focus: an enabled text field or text area (the views
/// a window's key view loop reaches without Full Keyboard Access).
fn takesFocus(n: *const Node) bool {
    if (n.kind != ops.PROTO_ELEMENT) return false;
    if (!isTextField(n.name) and !std.mem.eql(u8, n.name, "text-area") and !std.mem.eql(u8, n.name, "token-field")) return false;
    const enabled = Sink.attrOf(n, "enabled") orelse "true";
    return !std.mem.eql(u8, enabled, "false");
}

/// The row of a lazy list at or above `h`, or NONE.
fn windowedRow(s: *Sink, h: u32) u32 {
    var cur = h;
    while (cur != NONE and cur != 0) {
        const n = s.node(cur);
        if (n.parent != NONE and n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, "row")) {
            const list = s.node(n.parent);
            if (std.mem.eql(u8, list.name, "list")) {
                return if (s.lazyListOf(cur) != null) cur else NONE;
            }
        }
        cur = n.parent;
    }
    return NONE;
}

/// The focus moves to element `to` (NONE: to no element, the window itself). A text field's
/// caret goes to the end of its value. The windowed list row the focus left gets `focusout`
/// when it is still mounted, the row it entered `focusin` (Lists.swift `focusMoved`), so the
/// engine keeps the focused row mounted (the `pin` of the schema's `window`).
fn moveFocus(s: *Sink, to: u32) Bad!void {
    const old = s.focus;
    // The field that loses the focus keeps the composed text (`controlTextDidEndEditing`).
    if (old[0] != to) {
        try endComposition(s, true);
        try commitEdit(s);
    }
    try moveFocusTo(s, to);
    // FM11: a text field or text area that stops being the first responder sends `blur`
    // (`controlTextDidEndEditing`, `textDidEndEditing`; Views.swift).
    if (!s.mutant_blur and old[0] != NONE and old[0] != to and alive(s, old) and s.route(old[0], "blur") != null) {
        const name = s.node(old[0]).name;
        if (isTextField(name) or std.mem.eql(u8, name, "text-area") or std.mem.eql(u8, name, "token-field")) try send(s, old[0], "blur", "");
    }
}

fn moveFocusTo(s: *Sink, to: u32) Bad!void {
    if (to == NONE) {
        s.focus = .{ NONE, 0 };
    } else {
        const n = s.node(to);
        s.focus = .{ to, n.gen };
        const value: []const u8 = Sink.attrOf(n, "value") orelse "";
        s.caret = value.len;
    }
    const row = if (to == NONE) NONE else windowedRow(s, to);
    const next: [2]u32 = if (row == NONE) .{ NONE, 0 } else .{ row, s.node(row).gen };
    if (next[0] == s.focus_row[0] and next[1] == s.focus_row[1]) return;
    const old = s.focus_row;
    s.focus_row = next;
    // A lazy list (WN): the row that holds the focus is the engine's pin, in place of the
    // `focusin` and `focusout` of a windowed list.
    const old_lazy = if (alive(s, old)) s.lazyListOf(old[0]) else null;
    const next_lazy = if (alive(s, next)) s.lazyListOf(next[0]) else null;
    if (old_lazy != null or next_lazy != null) {
        if (old_lazy) |l| if (next_lazy == null or next_lazy.? != l) s.pinLazy(l, NONE);
        if (next_lazy) |l| s.pinLazy(l, s.node(next[0]).block);
        return;
    }
    if (alive(s, old) and windowedRow(s, old[0]) == old[0] and s.route(old[0], "focusout") != null) try send(s, old[0], "focusout", "");
    if (alive(s, next) and s.route(next[0], "focusin") != null) try send(s, next[0], "focusin", "");
}

// ---------------------------------------------------------------------------
// Input method compositions (MC-S9, TextEditing.swift)
// ---------------------------------------------------------------------------

/// An input method's composition in the focused text field: the preedit sits at the caret of
/// the field's text from before. While it is under way the field sends no `input`, and a value
/// the engine writes is the model's only (the Swift host holds it): the field shows `before`
/// with the preedit. Its end is one `input` (a commit) or none (a cancel); after it the field
/// shows the engine's value (`value`), which is the held one when no newer write came.
const Composition = struct {
    field: [2]u32,
    before: []u8,
    at: usize,
    preedit: []u8,

    fn deinit(c: *Composition) void {
        gpa.free(c.before);
        gpa.free(c.preedit);
    }

    /// The text the field shows (the caller frees it).
    fn shown(c: *const Composition) []u8 {
        return c.with(c.preedit);
    }

    /// The text from before with `text` at the caret (the caller frees it).
    fn with(c: *const Composition, text: []const u8) []u8 {
        return std.mem.concat(gpa, u8, &.{ c.before[0..c.at], text, c.before[c.at..] }) catch oom();
    }
};

/// The composition, unless its field went away (the composition goes with it).
fn liveComposition(s: *Sink) ?*Composition {
    if (s.composition) |*c| {
        if (alive(s, c.field)) return c;
        c.deinit();
        s.composition = null;
    }
    return null;
}

/// The composition ends: with `commit`, its preedit is the text, sent as one `input`; else
/// it is canceled, and the field shows the engine's value again.
fn endComposition(s: *Sink, commit: bool) Bad!void {
    const c = liveComposition(s) orelse return;
    var done = c.*;
    s.composition = null;
    defer done.deinit();
    if (!commit) return;
    const text = done.shown();
    defer gpa.free(text);
    s.caret = done.at + done.preedit.len;
    if (s.route(done.field[0], "input") != null) try send(s, done.field[0], "input", text);
}

// ---------------------------------------------------------------------------
// Token fields, editable labels and the caret (MC-S11; TokenInput.swift, EditableText.swift,
// Selection.swift)
// ---------------------------------------------------------------------------

/// The text a focused field holds that the app has not heard: a `token-field`'s half-typed
/// token, or an `editable-text`'s draft with the text its edit began with.
const FieldEdit = struct {
    field: [2]u32,
    before: []u8,
    text: std.ArrayList(u8),

    fn deinit(e: *FieldEdit) void {
        gpa.free(e.before);
        e.text.deinit(gpa);
    }
};

/// The scalar offsets the user selected, until the app writes a `selection`.
const UserSelection = struct { field: [2]u32, start: u64, end: u64 };

/// The edit, unless its field went away.
fn liveEdit(s: *Sink) ?*FieldEdit {
    if (s.edit) |*e| {
        if (alive(s, e.field)) return e;
        e.deinit();
        s.edit = null;
    }
    return null;
}

/// The edit of field `h`, begun now if there is none.
fn editOf(s: *Sink, h: u32, begins_with: []const u8) *FieldEdit {
    if (liveEdit(s)) |e| if (e.field[0] == h) return e;
    if (s.edit) |*e| e.deinit();
    var text: std.ArrayList(u8) = .empty;
    text.appendSlice(gpa, begins_with) catch oom();
    s.edit = .{ .field = .{ h, s.node(h).gen }, .before = gpa.dupe(u8, begins_with) catch oom(), .text = text };
    return &s.edit.?;
}

/// Send `change` with the field's tokens and those of `typed` (split at commas and line ends),
/// when they differ from the tokens it has.
fn sendTokens(s: *Sink, h: u32, keep: []const u8, typed: []const u8) Bad!void {
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(gpa);
    list.appendSlice(gpa, keep) catch oom();
    var it = std.mem.tokenizeAny(u8, typed, ",\n");
    while (it.next()) |part| {
        const token = std.mem.trim(u8, part, " \t\r");
        if (token.len == 0) continue;
        if (list.items.len > 0) list.append(gpa, '\n') catch oom();
        list.appendSlice(gpa, token) catch oom();
    }
    const have = Sink.attrOf(s.node(h), "value") orelse "";
    if (std.mem.eql(u8, have, list.items) or s.route(h, "change") == null) return;
    try send(s, h, "change", list.items);
}

/// Text typed into a token field: what a comma or a line end closes is a token, the rest stays.
fn typeTokens(s: *Sink, h: u32, text: []const u8) Bad!void {
    const e = editOf(s, h, "");
    e.text.appendSlice(gpa, text) catch oom();
    const cut = std.mem.lastIndexOfAny(u8, e.text.items, ",\n") orelse return;
    const closed = gpa.dupe(u8, e.text.items[0..cut]) catch oom();
    defer gpa.free(closed);
    e.text.replaceRange(gpa, 0, cut + 1, "") catch oom();
    try sendTokens(s, h, Sink.attrOf(s.node(h), "value") orelse "", closed);
}

/// The field's edit ends with a commit (Return, the loss of the focus).
fn commitEdit(s: *Sink) Bad!void {
    const e = liveEdit(s) orelse return;
    var done = e.*;
    s.edit = null;
    defer done.deinit();
    const h = done.field[0];
    if (std.mem.eql(u8, s.node(h).name, "token-field")) return sendTokens(s, h, Sink.attrOf(s.node(h), "value") orelse "", done.text.items);
    if (!std.mem.eql(u8, done.text.items, done.before) and s.route(h, "change") != null) try send(s, h, "change", done.text.items);
}

/// Return and Escape in a field with an edit. True: the field took the key.
fn editKey(s: *Sink, word: []const u8) Bad!bool {
    const e = liveEdit(s) orelse return false;
    if (std.mem.eql(u8, word, "return")) {
        try commitEdit(s);
        return true;
    }
    if (!std.mem.eql(u8, word, "escape") or std.mem.eql(u8, s.node(e.field[0]).name, "token-field")) return false;
    e.deinit();
    s.edit = null;
    return true;
}

fn isEditableText(s: *Sink, h: u32) bool {
    return std.mem.eql(u8, s.node(h).name, "editable-text");
}

/// A click on an editable label: its edit begins (unless `enabled={false}`).
fn beginEdit(s: *Sink, h: u32) Bad!bool {
    if (std.mem.eql(u8, Sink.attrOf(s.node(h), "enabled") orelse "true", "false")) return false;
    if (!hasFocus(s, h)) try moveFocus(s, h);
    _ = editOf(s, h, Sink.attrOf(s.node(h), "value") orelse "");
    return true;
}

/// `fill` of a token field (its tokens) or an editable label (the draft of its edit). False:
/// another element.
fn fillEdit(s: *Sink, h: u32, text: []const u8) Bad!bool {
    if (std.mem.eql(u8, s.node(h).name, "token-field")) {
        try sendTokens(s, h, "", text);
        return true;
    }
    if (!isEditableText(s, h)) return false;
    if (!try beginEdit(s, h)) return true;
    const e = &s.edit.?;
    e.text.clearRetainingCapacity();
    e.text.appendSlice(gpa, text) catch oom();
    return true;
}

/// The offsets of `word` (`START,END`), inside `value`'s scalars.
fn selectionOf(word: []const u8, value: []const u8) Bad![2]u64 {
    var it = std.mem.splitScalar(u8, word, ',');
    const a = std.fmt.parseInt(u64, it.next() orelse return error.BadStep, 10) catch return error.BadStep;
    const b = std.fmt.parseInt(u64, it.next() orelse return error.BadStep, 10) catch return error.BadStep;
    const count: u64 = std.unicode.utf8CountCodepoints(value) catch value.len;
    return .{ @min(a, b, count), @min(@max(a, b), count) };
}

/// The field's selection: the user's while the app wrote none since, else the app's, else
/// the caret at the end.
fn shownSelection(s: *Sink, h: u32) Bad![2]u64 {
    const n = s.node(h);
    const attr = Sink.attrOf(n, "selection") orelse "";
    const value = Sink.attrOf(n, "value") orelse "";
    if (s.selection) |sel| {
        if (sel.field[0] == h and alive(s, sel.field)) return .{ sel.start, sel.end };
    }
    if (attr.len > 0) return selectionOf(attr, value);
    const count: u64 = std.unicode.utf8CountCodepoints(value) catch value.len;
    return .{ count, count };
}

/// `host "select" "#ID" A B`: the user selects the scalars A to B of the field `id`;
/// `host "expect" "selection" "#ID" A B` reads the field's selection. False for another host
/// line. The Spec.swift `selectionStep` twin.
fn selectionStep(s: *Sink, rest: []const []const u8) Bad!bool {
    const eq = std.mem.eql;
    const expects = rest.len == 5 and eq(u8, try text1(rest, 0), "expect") and eq(u8, try text1(rest, 1), "selection");
    if (!expects and !(rest.len == 4 and eq(u8, try text1(rest, 0), "select"))) return false;
    const at: usize = if (expects) 2 else 1;
    const h = try specOne(s, .{ .by = .css, .name = "css", .arg = try text1(rest, at), .nth = null });
    const word = std.fmt.allocPrint(gpa, "{s},{s}", .{ try text1(rest, at + 1), try text1(rest, at + 2) }) catch oom();
    defer gpa.free(word);
    const n = s.node(h);
    const value = Sink.attrOf(n, "value") orelse "";
    const wanted = try selectionOf(word, value);
    if (expects) {
        const got = try shownSelection(s, h);
        if (got[0] != wanted[0] or got[1] != wanted[1]) return failf("selection: got {d} {d}", .{ got[0], got[1] });
        return true;
    }
    if (!takesFocus(n) or eq(u8, n.name, "token-field")) return failf("{s} is no text field or text area", .{n.name});
    if (!hasFocus(s, h)) try moveFocus(s, h);
    s.resetCounts();
    s.selection = .{ .field = .{ h, s.node(h).gen }, .start = wanted[0], .end = wanted[1] };
    if (s.route(h, "selectionchange") != null) {
        const told = std.fmt.allocPrint(gpa, "{d},{d}", .{ wanted[0], wanted[1] }) catch oom();
        defer gpa.free(told);
        try send(s, h, "selectionchange", told);
    }
    return true;
}

// ---------------------------------------------------------------------------
// The close guard and the quit (MS-L1, App.swift and Windows.swift; lifecycle.zig decides)
// ---------------------------------------------------------------------------

/// A `close:` or `quit:` line of the step list's transcript; a spec reads the state with
/// `expect-held` and `expect-quit`.
fn lifeLine(line: []const u8) void {
    if (!SPEC) put(line);
}

/// The host's sheet "Discard unsaved changes?" on a window (handle, gen), for a close request
/// or for a quit.
const Question = struct { window: [2]u32, quit: bool };
/// A window that the quit under way asked (handle, gen): `lifecycle.WIN_ASKED`, and
/// `WIN_DISCARDED` after a Discard.
const QuitMark = struct { window: [2]u32, flags: u32 };
/// `expect-quit`: no quit was asked (`none`), one waits for the user (`waiting`), the last one
/// was canceled, or the app ended (`done`: a quit, or the close of the main window).
const QuitState = enum { none, waiting, canceled, done };

/// The windows in mount order: the `window` elements that opened, then the new ones in the
/// tree's order, else the implicit window (node 0). The first is the main window.
fn windowList(s: *Sink, out: *std.ArrayList(u32)) void {
    for (s.opened.items) |o| if (alive(s, o)) out.append(gpa, o[0]) catch oom();
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "window", null, &found);
    for (found.items) |h| if (std.mem.indexOfScalar(u32, out.items, h) == null) out.append(gpa, h) catch oom();
    if (out.items.len == 0) out.append(gpa, 0) catch oom();
}

fn mainWindow(s: *Sink) u32 {
    var list: std.ArrayList(u32) = .empty;
    defer list.deinit(gpa);
    windowList(s, &list);
    return list.items[0];
}

fn isWindow(n: *const Node) bool {
    return n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, "window");
}

/// A window is on the screen unless its `visible` is false.
fn isHidden(s: *Sink, h: u32) bool {
    return h != 0 and std.mem.eql(u8, Sink.attrOf(s.node(h), "visible") orelse "true", "false");
}

/// A window is on the screen unless it is hidden, or the user closed it and the app stayed
/// (`closeByUser`). The implicit window is not shown once a `<window>` was mounted.
fn isVisible(s: *Sink, h: u32) bool {
    if (h == 0 and s.had_windows) return false;
    return !isHidden(s, h) and closedIndex(s, h) == null;
}

fn closedIndex(s: *Sink, h: u32) ?usize {
    const id = [2]u32{ h, s.node(h).gen };
    for (s.closed.items, 0..) |c, k| if (std.meta.eql(c, id)) return k;
    return null;
}

/// Window `h` comes to the front: it is the key window now.
fn raise(s: *Sink, h: u32) void {
    if (closedIndex(s, h)) |k| _ = s.closed.orderedRemove(k);
    const e = [2]u32{ h, s.node(h).gen };
    for (s.raised.items, 0..) |r, k| if (std.meta.eql(r, e)) {
        _ = s.raised.orderedRemove(k);
        break;
    };
    s.raised.append(gpa, e) catch oom();
}

/// The key window: the last window raised that is still mounted and visible, else the main
/// window.
fn keyWindow(s: *Sink) u32 {
    var k = s.raised.items.len;
    while (k > 0) {
        k -= 1;
        const r = s.raised.items[k];
        if (alive(s, r) and isWindow(s.node(r[0])) and isVisible(s, r[0])) return r[0];
    }
    return mainWindow(s);
}

/// The `window` that `h` is in, through its dialogs and sheets; NONE outside every window.
fn windowOf(s: *Sink, h: u32) u32 {
    var cur = h;
    while (cur != NONE and cur != 0) : (cur = s.node(cur).parent) if (isWindow(s.node(cur))) return cur;
    return NONE;
}

/// A `shortcut` or a `menu-bar` inside a window counts while that window is the key window;
/// one outside every window counts in each (design 0010 mac-shell 3.5 and 3.7).
fn inKeyWindow(s: *Sink, h: u32) bool {
    const w = windowOf(s, h);
    return w == NONE or w == keyWindow(s);
}

/// The batch's end (Windows.swift `syncWindows`): while a `window` is mounted, an element
/// with a view outside every window is a host stop; the app ends when the last window goes.
fn syncWindows(s: *Sink) void {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "window", null, &found);
    if (found.items.len == 0) {
        if (s.had_windows and s.quit != .done and !s.quit_finishing and !keepsRunning(s)) {
            lifeLine("windows: the app ends\n");
            endApp(s);
        }
        return;
    }
    s.had_windows = true;
    for (s.node(0).kids.items) |kid| {
        const n = s.node(kid);
        if (n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, "app")) {
            for (n.kids.items) |top| stopOutside(s, top);
        } else stopOutside(s, kid);
    }
}

// Toolbars (MS-TB1, design 0010 mac-shell 3.6). The Swift host makes an NSToolbar of each
// `toolbar`, on the window it is in (Toolbar.swift); here the `toolbar` step prints the items
// of each window's toolbar, and `menu "Edit" "Find..."` focuses the search field.

/// The window of the toolbar `t`: the window it is in, else the main window.
fn toolbarWindow(s: *Sink, t: u32) u32 {
    const w = windowOf(s, t);
    return if (w == NONE) mainWindow(s) else w;
}

/// The toolbar of window `w`, or NONE.
fn toolbarOf(s: *Sink, w: u32) u32 {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "toolbar", null, &found);
    for (found.items) |t| if (toolbarWindow(s, t) == w) return t;
    return NONE;
}

/// The batch's end (Toolbar.swift `syncToolbars`): a window has at most one toolbar, and a
/// toolbar at most one search field.
fn syncToolbars(s: *Sink) void {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "toolbar", null, &found);
    for (found.items, 0..) |t, k| for (found.items[0..k]) |before| {
        if (toolbarWindow(s, t) != toolbarWindow(s, before)) continue;
        const message = "<toolbar>: a window has one toolbar; this window has two";
        boink_host_fatal(message.ptr, message.len);
    };
    for (found.items) |t| {
        var searches: std.ArrayList(u32) = .empty;
        defer searches.deinit(gpa);
        s.findAll(t, "toolbar-search", null, &searches);
        if (searches.items.len < 2) continue;
        const message = "<toolbar>: a toolbar has at most one <toolbar-search>";
        boink_host_fatal(message.ptr, message.len);
    }
}

fn findInToolbar(s: *Sink) Bad!void {
    const t = toolbarOf(s, keyWindow(s));
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    if (t != NONE) s.findAll(t, "toolbar-search", null, &found);
    if (found.items.len == 0) return failf("no item \"Find...\" in the menu", .{});
    try checkNotBlocked(s, found.items[0]);
    if (!hasFocus(s, found.items[0])) try moveFocus(s, found.items[0]);
}

/// `toolbar`: the toolbar of each window in mount order, with its items as AppKit shows them.
fn printToolbars(s: *Sink) void {
    var windows: std.ArrayList(u32) = .empty;
    defer windows.deinit(gpa);
    windowList(s, &windows);
    for (windows.items, 0..) |w, i| {
        const t = toolbarOf(s, w);
        if (t == NONE) continue;
        const bar = s.node(t);
        print("toolbar window {d} style {s} display {s}\n", .{ i, Sink.attrOf(bar, "style") orelse "automatic", Sink.attrOf(bar, "display") orelse "standard" });
        for (bar.kids.items) |h| printToolbarItem(s, h);
    }
}

fn printToolbarItem(s: *Sink, h: u32) void {
    const n = s.node(h);
    if (n.kind != ops.PROTO_ELEMENT) return;
    const enabled = !isBlocked(s, h) and !std.mem.eql(u8, Sink.attrOf(n, "enabled") orelse "true", "false");
    const state = if (enabled) " enabled\n" else " disabled\n";
    if (std.mem.eql(u8, n.name, "toolbar-button")) {
        put("  button ");
        quoted(s.textOf(h));
        put(state);
    } else if (std.mem.eql(u8, n.name, "toolbar-menu")) {
        put("  menu ");
        quoted(menuTitle(n));
        put(state);
    } else if (std.mem.eql(u8, n.name, "toolbar-search")) {
        put("  search ");
        quoted(Sink.attrOf(n, "placeholder") orelse "");
        put(" value ");
        quoted(Sink.attrOf(n, "value") orelse "");
        if (hasFocus(s, h)) put(" focused");
        put("\n");
    } else if (std.mem.eql(u8, n.name, "toolbar-space")) {
        print("  space {s}\n", .{Sink.attrOf(n, "kind") orelse "fixed"});
    } else if (std.mem.eql(u8, n.name, "toolbar-toggle")) {
        print("  toggle {s}\n", .{Sink.attrOf(n, "pane") orelse "sidebar"});
    }
}

// Split views and panes (MS-SP1, design 0010 mac-shell 3.13). The Swift host makes an
// NSSplitView of each `split` and an NSSplitViewController of each `panes` (Panes.swift); here
// the batch's end checks their children as it does, `split` prints the splits, `panes` the panes
// of each window, and `menu "View" "Hide Sidebar"` (or Show, or Inspector) toggles a pane of the
// key window.

const PaneState = struct { pane: [2]u32, collapsed: bool };

/// The element children of `h` that have a view in its place (Hover.swift `shownNode`).
fn viewKids(s: *Sink, h: u32, out: *std.ArrayList(u32)) void {
    for (s.node(h).kids.items) |k| {
        const n = s.node(k);
        if (n.kind != ops.PROTO_ELEMENT or isModal(n) or isPopover(n) or holdsMenu(n.name)) continue;
        if (std.mem.eql(u8, n.name, "menu-button")) {
            out.append(gpa, k) catch oom();
            continue;
        }
        var viewless = false;
        for ([_][]const u8{ "window", "menu-item", "toolbar", "dock-tile", "sidebar", "inspector" }) |t| viewless = viewless or std.mem.eql(u8, n.name, t);
        if (!viewless) out.append(gpa, k) catch oom();
    }
}

fn paneFatal(comptime f: []const u8, args: anytype) void {
    var buf: [200]u8 = undefined;
    const message = std.fmt.bufPrint(&buf, f, args) catch unreachable;
    boink_host_fatal(message.ptr, message.len);
}

/// The batch's end (Panes.swift `syncPanes`): a `split` has exactly two views; a `panes` is
/// the one view of its window or of the app, with at most one sidebar and one inspector; each
/// new pane is collapsed as its `opening` says.
fn syncPanes(s: *Sink) void {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    var kids: std.ArrayList(u32) = .empty;
    defer kids.deinit(gpa);
    s.findAll(0, "split", null, &found);
    for (found.items) |h| {
        kids.clearRetainingCapacity();
        viewKids(s, h, &kids);
        if (kids.items.len != 2) paneFatal("<split> has {d} children: it takes exactly two (put more in a stack)", .{kids.items.len});
    }
    found.clearRetainingCapacity();
    s.findAll(0, "panes", null, &found);
    for (found.items) |h| {
        const parent = s.node(h).parent;
        if (parent != 0 and !isWindow(s.node(parent))) paneFatal("<panes> is in a <{s}>: it is the one view of a <window> or of the app", .{s.node(parent).name});
        kids.clearRetainingCapacity();
        viewKids(s, parent, &kids);
        for (kids.items) |k| if (k != h and !std.mem.eql(u8, s.node(k).name, "shortcut")) paneFatal("<{s}> is beside a <panes>: a <panes> is the one view of its window", .{s.node(k).name});
        for ([_][]const u8{ "sidebar", "inspector" }) |pane| {
            var count: usize = 0;
            for (s.node(h).kids.items) |k| {
                if (s.node(k).kind == ops.PROTO_ELEMENT and std.mem.eql(u8, s.node(k).name, pane)) count += 1;
            }
            if (count > 1) paneFatal("<panes> has {d} <{s}> children: it takes at most one", .{ count, pane });
        }
    }
    var k = s.pane_states.items.len;
    while (k > 0) {
        k -= 1;
        if (!alive(s, s.pane_states.items[k].pane)) _ = s.pane_states.orderedRemove(k);
    }
    for ([_][]const u8{ "sidebar", "inspector" }) |pane| {
        found.clearRetainingCapacity();
        s.findAll(0, pane, null, &found);
        for (found.items) |h| {
            if (paneState(s, h) != null) continue;
            const collapsed = std.mem.eql(u8, Sink.attrOf(s.node(h), "opening") orelse "shown", "collapsed");
            s.pane_states.append(gpa, .{ .pane = .{ h, s.node(h).gen }, .collapsed = collapsed }) catch oom();
        }
    }
}

fn paneState(s: *Sink, h: u32) ?*PaneState {
    for (s.pane_states.items) |*p| if (p.pane[0] == h and p.pane[1] == s.node(h).gen) return p;
    return null;
}

/// The `panes` of window `w` (0: the implicit window), or NONE.
fn panesOf(s: *Sink, w: u32) u32 {
    for (s.node(w).kids.items) |k| {
        const n = s.node(k);
        if (n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, "panes")) return k;
    }
    return NONE;
}

/// The `sidebar` or `inspector` (`pane`) of the panes `p`, or NONE.
fn paneOf(s: *Sink, p: u32, pane: []const u8) u32 {
    for (s.node(p).kids.items) |k| {
        const n = s.node(k);
        if (n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, pane)) return k;
    }
    return NONE;
}

/// `split`: each split in the tree's order, with its axis, its divider and the size of its
/// first pane: its `first-size` (the Swift host measures it), or `auto` without one.
fn printSplits(s: *Sink) void {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "split", null, &found);
    for (found.items, 0..) |h, i| {
        const n = s.node(h);
        print("split {d} axis {s} divider {s} first {s}\n", .{ i, Sink.attrOf(n, "axis") orelse "side-by-side", Sink.attrOf(n, "divider") orelse "thin", Sink.attrOf(n, "first-size") orelse "auto" });
    }
}

/// `panes`: the panes of each window in mount order, with each side pane shown or collapsed.
fn printPanes(s: *Sink) void {
    var windows: std.ArrayList(u32) = .empty;
    defer windows.deinit(gpa);
    windowList(s, &windows);
    for (windows.items, 0..) |w, i| {
        const p = panesOf(s, w);
        if (p == NONE) continue;
        print("panes window {d}", .{i});
        for ([_][]const u8{ "sidebar", "inspector" }) |pane| {
            const h = paneOf(s, p, pane);
            if (h == NONE) continue;
            const collapsed = if (paneState(s, h)) |st| st.collapsed else false;
            print(" {s} {s}", .{ pane, if (collapsed) "collapsed" else "shown" });
        }
        put("\n");
    }
}

/// `menu "View" "Hide Sidebar"` and the other three: the items of the View menu while the key
/// window has that pane, titled by its state now (Panes.swift `validatePaneItem`); false for
/// another path.
fn togglePaneInBar(s: *Sink, path: []const []const u8) Bad!bool {
    if (path.len != 2 or !std.mem.eql(u8, path[0], "View")) return false;
    const items = [_]struct { title: []const u8, pane: []const u8, collapsed: bool }{
        .{ .title = "Show Sidebar", .pane = "sidebar", .collapsed = true },
        .{ .title = "Hide Sidebar", .pane = "sidebar", .collapsed = false },
        .{ .title = "Show Inspector", .pane = "inspector", .collapsed = true },
        .{ .title = "Hide Inspector", .pane = "inspector", .collapsed = false },
    };
    for (items) |item| {
        if (!std.mem.eql(u8, path[1], item.title)) continue;
        const p = panesOf(s, keyWindow(s));
        const h = if (p == NONE) NONE else paneOf(s, p, item.pane);
        const state = if (h == NONE) null else paneState(s, h);
        const st = state orelse return failf("no item \"{s}\" in the menu", .{item.title});
        if (st.collapsed != item.collapsed) return failf("no item \"{s}\" in the menu", .{item.title});
        st.collapsed = !st.collapsed;
        return true;
    }
    return false;
}

// Status items and the Dock tile (MS-SI1, design 0010 mac-shell 3.11; StatusItems.swift).
// The step `status-item KEY "TITLE"...` chooses from an item's menu; `status` and `dock` print
// what the menu bar and the Dock show.

fn statusKey(n: *const Node) []const u8 {
    return Sink.attrOf(n, "key") orelse "main";
}

fn hasMenu(s: *Sink, h: u32) bool {
    for (s.node(h).kids.items) |kid| {
        const n = s.node(kid);
        if (n.kind != ops.PROTO_ELEMENT) continue;
        for ([_][]const u8{ "menu-item", "menu", "divider" }) |t| if (std.mem.eql(u8, n.name, t)) return true;
    }
    return false;
}

/// The batch's end: no two status items have one key.
fn syncStatusItems(s: *Sink) void {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "status-item", null, &found);
    for (found.items, 0..) |h, k| for (found.items[0..k]) |before| {
        const key = statusKey(s.node(h));
        if (!std.mem.eql(u8, key, statusKey(s.node(before)))) continue;
        var buf: [160]u8 = undefined;
        const message = std.fmt.bufPrint(&buf, "<status-item>: two items have the key \"{s}\"", .{key}) catch "<status-item>: two items have one key";
        boink_host_fatal(message.ptr, message.len);
    };
}

/// `status-item "KEY" "TITLE"... "ITEM"`: an item of the menu of the status item with that
/// key. With no path, a click on an item that has no menu.
fn chooseInStatusItem(s: *Sink, key: []const u8, path: []const []const u8) Bad!void {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "status-item", null, &found);
    for (found.items) |h| {
        if (!std.mem.eql(u8, statusKey(s.node(h)), key)) continue;
        if (path.len > 0) return chooseMenuItem(s, try menuItemAt(s, &.{h}, path));
        if (hasMenu(s, h)) return failf("the status item \"{s}\" has a menu: name an item", .{key});
        try checkNotBlocked(s, h);
        return send(s, h, "click", "");
    }
    return failf("no status item \"{s}\"", .{key});
}

/// `status`: the status items in tree order, each with what the menu bar shows and its menu.
fn printStatusItems(s: *Sink) void {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "status-item", null, &found);
    for (found.items) |h| {
        const n = s.node(h);
        put("status-item ");
        quoted(statusKey(n));
        put(" icon ");
        quoted(Sink.attrOf(n, "icon") orelse "");
        put(" title ");
        quoted(Sink.attrOf(n, "title") orelse "");
        put(if (hasMenu(s, h)) " menu\n" else " button\n");
        printStatusMenu(s, h, 1);
    }
}

fn printStatusMenu(s: *Sink, h: u32, depth: usize) void {
    for (s.node(h).kids.items) |kid| {
        const n = s.node(kid);
        if (n.kind != ops.PROTO_ELEMENT) continue;
        for (0..depth) |_| put("  ");
        if (std.mem.eql(u8, n.name, "divider")) {
            put("divider\n");
        } else if (std.mem.eql(u8, n.name, "menu-item")) {
            put("item ");
            quoted(s.nameOf(kid));
            put(if (menuItemEnabled(s, kid)) " enabled" else " disabled");
            if (checked(n)) put(" checked");
            put("\n");
        } else {
            put("menu ");
            quoted(menuTitle(n));
            put("\n");
            printStatusMenu(s, kid, depth + 1);
        }
    }
}

/// `dock`: the badge and the progress of the Dock icon, of the `dock-tile` mounted last.
fn printDock(s: *Sink) void {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "dock-tile", null, &found);
    const n = if (found.getLastOrNull()) |h| s.node(h) else null;
    put("dock badge ");
    quoted(if (n) |x| Sink.attrOf(x, "badge") orelse "" else "");
    print(" progress {s}\n", .{if (n) |x| Sink.attrOf(x, "progress") orelse "idle" else "idle"});
}

/// The elements with no view that may be outside every window.
const viewless_tops = [_][]const u8{ "window", "app", "menu-bar", "toolbar", "status-item", "dock-tile", "shortcut", "dialog", "sheet" };

fn stopOutside(s: *Sink, h: u32) void {
    const n = s.node(h);
    if (n.kind != ops.PROTO_ELEMENT) return;
    for (viewless_tops) |t| if (std.mem.eql(u8, n.name, t)) return;
    var buf: [160]u8 = undefined;
    const message = std.fmt.bufPrint(&buf, "<{s}> is outside every <window>: while a <window> is mounted, each view must be in one", .{n.name}) catch unreachable;
    boink_host_fatal(message.ptr, message.len);
}

/// `windows`: a line for each window in mount order, with its title and its state words.
fn printWindows(s: *Sink) void {
    var list: std.ArrayList(u32) = .empty;
    defer list.deinit(gpa);
    windowList(s, &list);
    const key = keyWindow(s);
    print("windows {d}\n", .{list.items.len});
    for (list.items, 0..) |h, i| {
        print("  window {d} ", .{i});
        quoted(if (h == 0) s.windowTitle() else Sink.attrOf(s.node(h), "title") orelse "");
        if (i == 0) put(" main");
        if (h == key) put(" key");
        if (hasCloseButton(s, h, i == 0)) put(" closable");
        const edited = windowFlags(s, h, i == 0) & lifecycle.WIN_EDITED != 0 or (i == 0 and boink_engine_leave_guards() > 0);
        if (edited) put(" edited");
        if (!isVisible(s, h)) put(" hidden");
        put("\n");
    }
}

/// The close button: on the main window, and on another window that has `onclose` (a window
/// without it closes when the app unmounts it, design 0010 mac-shell 3.7).
fn hasCloseButton(s: *Sink, h: u32, is_main: bool) bool {
    return is_main or s.route(h, "close") != null;
}

/// The `BOINK_WIN_*` flags of window `h` (Windows.swift `windowFlags`).
fn windowFlags(s: *Sink, h: u32, is_main: bool) u32 {
    const id = [2]u32{ h, s.node(h).gen };
    var flags: u32 = 0;
    if (is_main) flags |= lifecycle.WIN_MAIN;
    if (h == keyWindow(s)) flags |= lifecycle.WIN_KEY;
    if (h != 0) {
        if (s.route(h, "close") != null) flags |= lifecycle.WIN_ONCLOSE;
        if (Sink.attrOf(s.node(h), "edited")) |e| if (std.mem.eql(u8, e, "true")) {
            flags |= lifecycle.WIN_EDITED;
        };
    }
    if (s.question) |q| if (std.meta.eql(q.window, id)) {
        flags |= lifecycle.WIN_ASKING;
    };
    if (isHidden(s, h)) flags |= lifecycle.WIN_HIDDEN;
    if (headModal(s, h) != NONE) flags |= lifecycle.WIN_ASKING;
    for (s.quit_marks.items) |m| if (std.meta.eql(m.window, id)) {
        flags |= m.flags;
    };
    return flags;
}

fn markQuit(s: *Sink, id: [2]u32, flag: u32) void {
    for (s.quit_marks.items) |*m| if (std.meta.eql(m.window, id)) {
        m.flags |= flag;
        return;
    };
    s.quit_marks.append(gpa, .{ .window = id, .flags = flag }) catch oom();
}

/// A close request on window `h` (the close button, Mod+W, File > Close Window): a `close:`
/// line with what the host does. A recovery sheet holds it (MC-S10), and so does a dialog or
/// sheet of the window (MS-D1). Only a window with a close button can ask.
fn closeWindow(s: *Sink, h: u32) Bad!void {
    if (s.quit == .done) return failf("the app has ended", .{});
    if (s.question != null) return failf("the sheet \"Discard unsaved changes?\" is open", .{});
    const is_main = h == mainWindow(s);
    if (!hasCloseButton(s, h, is_main)) return failf("the window \"{s}\" has no close button: it has no onclose", .{Sink.attrOf(s.node(h), "title") orelse ""});
    if (s.lost_texts.items.len > 0) {
        lifeLine("close: held by the recovery sheet\n");
        s.close_held = true;
        return;
    }
    if (headModal(s, h) != NONE) {
        lifeLine("close: held by a dialog or sheet\n");
        s.close_held = true;
        return;
    }
    const flags = windowFlags(s, h, is_main);
    const action: lifecycle.CloseAction = @fromBackingInt(@intCast(boink_engine_close_action(flags, boink_engine_leave_guards())));
    switch (action) {
        .event => {
            lifeLine("close: event\n");
            s.close_held = true;
            try send(s, h, "close", "close");
        },
        .ask => {
            lifeLine("close: ask \"Discard unsaved changes?\"\n");
            s.close_held = true;
            s.question = .{ .window = .{ h, s.node(h).gen }, .quit = false };
        },
        .close => closeByUser(s, h),
    }
}

/// The window `h` closes by the user's close button (or Discard on its sheet). Closing the
/// only window ends the app, unless a status item keeps it (`applicationShouldTerminate
/// AfterLastWindowClosed`); closing the main window of several ends it too.
fn closeByUser(s: *Sink, h: u32) void {
    s.close_held = false;
    var list: std.ArrayList(u32) = .empty;
    defer list.deinit(gpa);
    windowList(s, &list);
    if (list.items.len == 1 and keepsRunning(s)) {
        lifeLine("close: the window closes\n");
        s.closed.append(gpa, .{ h, s.node(h).gen }) catch oom();
        return;
    }
    lifeLine("close: the app ends\n");
    endApp(s);
}

/// Nothing holds the quit any more: the app ends, or first waits for the `on_quit: Finish`
/// work (App.swift `FinishingWork`).
fn endApp(s: *Sink) void {
    s.quit_finishing = boink_engine_quit_work() > 0;
    s.quit = if (s.quit_finishing) .waiting else .done;
    if (s.quit_finishing) lifeLine("quit: finishing work\n");
}

/// Quit (Mod+Q): the steps of `boink_engine_quit_step`, each on a `quit:` line, until one
/// waits for the user or ends the quit. A recovery sheet refuses it (MC-S10).
fn startQuit(s: *Sink) Bad!void {
    if (s.quit == .done) return failf("the app has ended", .{});
    if (s.quit == .waiting) return failf("a quit is under way", .{});
    s.quit_marks.clearRetainingCapacity();
    if (s.lost_texts.items.len > 0) {
        lifeLine("quit: canceled by the recovery sheet\n");
        s.quit = .canceled;
        return;
    }
    s.quit = .waiting;
    try stepQuit(s);
}

/// After each step: a quit that waits for a dialog or sheet goes on when none is left on the
/// windows it asked (Windows.swift: the window's `didEndSheetNotification`).
fn resumeQuit(s: *Sink) Bad!void {
    if (s.quit_finishing) {
        if (boink_engine_quit_work() > 0) return;
        lifeLine("quit: done\n");
        s.quit_finishing = false;
        s.quit = .done;
        return;
    }
    if (!s.quit_waits or s.question != null) return;
    for (s.quit_marks.items) |m| if (alive(s, m.window) and headModal(s, m.window[0]) != NONE) return;
    try stepQuit(s);
}

fn stepQuit(s: *Sink) Bad!void {
    s.quit_waits = false;
    var list: std.ArrayList(u32) = .empty;
    defer list.deinit(gpa);
    var flags: std.ArrayList(u32) = .empty;
    defer flags.deinit(gpa);
    while (true) {
        list.clearRetainingCapacity();
        flags.clearRetainingCapacity();
        windowList(s, &list);
        for (list.items, 0..) |h, i| flags.append(gpa, windowFlags(s, h, i == 0)) catch oom();
        var index: u32 = 0;
        const next: lifecycle.QuitStep = @fromBackingInt(@intCast(boink_engine_quit_step(flags.items.ptr, flags.items.len, boink_engine_leave_guards(), &index)));
        const h = list.items[index];
        switch (next) {
            .done => {
                endApp(s);
                if (!s.quit_finishing) lifeLine("quit: done\n");
                return;
            },
            .cancel => {
                lifeLine("quit: canceled\n");
                // The host shows the window that holds the quit.
                if (h != 0) raise(s, h);
                s.quit = .canceled;
                return;
            },
            .wait => {
                lifeLine("quit: waiting\n");
                s.quit_waits = true;
                return;
            },
            .event => {
                lifeLine("quit: event\n");
                markQuit(s, .{ h, s.node(h).gen }, lifecycle.WIN_ASKED);
                // The host shows the window it asks, and makes it key.
                if (h != 0) raise(s, h);
                try send(s, h, "close", "quit");
            },
            .ask => {
                lifeLine("quit: ask \"Discard unsaved changes?\"\n");
                markQuit(s, .{ h, s.node(h).gen }, lifecycle.WIN_ASKED);
                if (h != 0) raise(s, h);
                s.question = .{ .window = .{ h, s.node(h).gen }, .quit = true };
                return;
            },
        }
    }
}

/// A button of the sheet "Discard unsaved changes?": Discard closes the window (the app ends)
/// or, in a quit, counts it as not edited; Cancel keeps it. A quit then takes its next step.
fn answerQuestion(s: *Sink, title: []const u8) Bad!void {
    const q = s.question orelse return failf("no question is open", .{});
    const discard = std.mem.eql(u8, title, "Discard");
    if (!discard and !std.mem.eql(u8, title, "Cancel")) return failf("the question has the buttons Discard and Cancel, not \"{s}\"", .{title});
    s.question = null;
    if (q.quit) {
        if (discard) markQuit(s, q.window, lifecycle.WIN_DISCARDED);
        return stepQuit(s);
    }
    if (discard) closeByUser(s, q.window[0]);
}

// ---------------------------------------------------------------------------
// Keep running and reopen (MS-H1, App.swift; lifecycle.zig decides)
// ---------------------------------------------------------------------------

/// A click on the Dock icon (`applicationShouldHandleReopen`): each `reopen` subscription
/// hears it, one turn each. A subscription whose block is gone is dropped.
fn reopen(s: *Sink) void {
    // AppKit shows the closed implicit window again (App.swift).
    if (!s.had_windows) if (closedIndex(s, 0)) |k| {
        _ = s.closed.orderedRemove(k);
    };
    var i: usize = 0;
    while (i < s.reopen_subs.items.len) {
        const sub = s.reopen_subs.items[i];
        const data = "reopen";
        if (boink_engine_fire(sub.block, sub.index, data.ptr, data.len) == 0) {
            _ = s.reopen_subs.orderedRemove(i);
            continue;
        }
        s.calls += boink_engine_test_calls();
        s.sync();
        i += 1;
    }
}

fn hasWindowInSight(s: *Sink) bool {
    var list: std.ArrayList(u32) = .empty;
    defer list.deinit(gpa);
    windowList(s, &list);
    for (list.items) |h| if (isVisible(s, h)) return true;
    return false;
}

/// How many `<status-item>`s are mounted.
fn statusItemCount(s: *Sink) u32 {
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    s.findAll(0, "status-item", null, &found);
    return @intCast(found.items.len);
}

/// Whether the app stays with no window in sight (`boink_engine_keep_running`; a test host has
/// a Dock icon).
fn keepsRunning(s: *Sink) bool {
    var list: std.ArrayList(u32) = .empty;
    defer list.deinit(gpa);
    windowList(s, &list);
    var flags: std.ArrayList(u32) = .empty;
    defer flags.deinit(gpa);
    // With no `<window>` mounted, the implicit window is no hidden one.
    if (!s.had_windows or !std.mem.eql(u32, list.items, &.{0})) {
        for (list.items, 0..) |h, i| flags.append(gpa, windowFlags(s, h, i == 0)) catch oom();
    }
    return boink_engine_keep_running(flags.items.ptr, flags.items.len, statusItemCount(s), 1) != 0;
}

/// `expect-running`: the app has not ended, and it has a window in sight or stays without one.
fn expectRunning(s: *Sink) Bad!void {
    if (s.quit == .done) return failf("the app has ended", .{});
    if (!hasWindowInSight(s) and !keepsRunning(s)) return failf("no window is in sight and nothing keeps the app", .{});
}

// ---------------------------------------------------------------------------
// The recovery sheet (MC-S10, TextEditing.swift `LostText`)
// ---------------------------------------------------------------------------

const lost_text_message = "The text that you were editing is no longer in the window.";

/// Whether node `h` goes with the REMOVE of the siblings `first ... last`.
fn goesWith(s: *Sink, h: u32, first: u32, last: u32) bool {
    const parent = s.node(first).parent;
    var at = h;
    while (at != 0 and at != NONE and s.node(at).parent != parent) at = s.node(at).parent;
    if (at == 0 or at == NONE) return false;
    const i = s.indexIn(parent, at);
    return i >= s.indexIn(parent, first) and i <= s.indexIn(parent, last);
}

/// A `lost text "..."` line records the recovery sheet that offers `text`, which it keeps.
fn showLostText(s: *Sink, text: []u8) void {
    put("lost text ");
    quoted(text);
    put("\n");
    s.lost_texts.append(gpa, text) catch oom();
}

/// Before the REMOVE of the siblings `first ... last`: the text of a field in them that the app
/// has not heard would go with it (a composition, a token that is still typed, a changed draft
/// of an editable label), so a recovery sheet offers it.
fn dropLostText(s: *Sink, first: u32, last: u32) void {
    if (liveEdit(s)) |e| if (goesWith(s, e.field[0], first, last)) {
        var done = e.*;
        s.edit = null;
        defer done.deinit();
        const token = std.mem.eql(u8, s.node(done.field[0]).name, "token-field");
        const unheard = if (token) done.text.items.len > 0 else !std.mem.eql(u8, done.text.items, done.before);
        if (unheard) showLostText(s, gpa.dupe(u8, done.text.items) catch oom());
    };
    const c = liveComposition(s) orelse return;
    if (!goesWith(s, c.field[0], first, last)) return;
    var done = c.*;
    s.composition = null;
    defer done.deinit();
    if (s.mutant_lost_silent) return;
    showLostText(s, done.shown());
}

/// A step at the recovery sheet, found by its labels: its message (`expect-visible`,
/// `expect-absent`, `expect-count`) and its buttons (`click (label "Discard")` or
/// `"Copy Text"`, of the first sheet). False for any other step or locator.
fn lostTextStep(s: *Sink, verb: []const u8, l: Loc, args: []const []const u8) Bad!bool {
    if (l.by != .label) return false;
    const eq = std.mem.eql;
    const sheets = s.lost_texts.items.len;
    if (eq(u8, verb, "click")) {
        if (sheets == 0 or !(eq(u8, l.arg, "Discard") or eq(u8, l.arg, "Copy Text"))) return false;
        s.resetCounts();
        gpa.free(s.lost_texts.orderedRemove(0));
        return true;
    }
    if (!eq(u8, l.arg, lost_text_message)) return false;
    if (eq(u8, verb, "expect-absent")) {
        if (args.len != 0) return error.BadStep;
        if (sheets != 0) return failf("{d} found", .{sheets});
    } else if (eq(u8, verb, "expect-count")) {
        if (args.len != 1) return error.BadStep;
        try expectNum("count", sheets, try num(args[0]));
    } else if (eq(u8, verb, "expect-visible")) {
        if (args.len != 0) return error.BadStep;
        if (sheets != 1) return failf("label \"{s}\": {d} found, 1 expected", .{ l.arg, sheets });
    } else return false;
    return true;
}

/// `ime preedit "TEXT" [CURSOR]`, `ime commit "TEXT"`, `ime clear-commit "TEXT"`: an input
/// method at the focused text field. A preedit starts or changes the composition and sends
/// nothing; an empty one cancels it. A commit (or a cleared preedit and a commit in one pass,
/// which is one commit) puts TEXT in place of the preedit and sends one `input`. CURSOR, the
/// caret in the preedit, has no effect here.
fn imeStep(s: *Sink, rest: []const []const u8) Bad!void {
    if (rest.len < 2 or !isQuoted(rest[1])) return error.BadStep;
    const eq = std.mem.eql;
    const action = rest[0];
    const text = rest[1][1..];
    const preedit = eq(u8, action, "preedit");
    if (rest.len != 2 and !(preedit and rest.len == 3)) return error.BadStep;
    if (!preedit and !eq(u8, action, "commit") and !eq(u8, action, "clear-commit")) return error.BadStep;
    if (!alive(s, s.focus) or !takesFocus(s.node(s.focus[0]))) return failf("no text field or text area has the focus", .{});
    s.resetCounts();
    if (eq(u8, s.node(s.focus[0]).name, "token-field")) {
        if (!eq(u8, action, "commit")) return failf("a token-field takes `ime commit` only here", .{});
        return typeTokens(s, s.focus[0], text);
    }
    if (liveComposition(s) == null) {
        const value = Sink.attrOf(s.node(s.focus[0]), "value") orelse "";
        s.composition = .{ .field = s.focus, .before = gpa.dupe(u8, value) catch oom(), .at = @min(s.caret, value.len), .preedit = &.{} };
    }
    const c = &s.composition.?;
    gpa.free(c.preedit);
    c.preedit = gpa.dupe(u8, text) catch oom();
    if (!preedit) return endComposition(s, true);
    if (text.len == 0) return endComposition(s, false);
    if (s.mutant_preedit_input) {
        const shown = c.shown();
        defer gpa.free(shown);
        try send(s, c.field[0], "input", shown);
    }
}

/// After a start: the first element that takes the focus, in the tree's order, gets it, as
/// the Swift host's `focusFirstKeyView` makes it the window's first responder.
fn focusFirst(s: *Sink) Bad!void {
    const h = s.firstFocusable(0);
    if (h != NONE) try moveFocus(s, h);
}

/// The host's end of the outros: `boink_engine_left` for each leaving block, or, with `late`,
/// for each block that revived since (a no-op for the engine).
fn left(s: *Sink, late: bool) Bad!void {
    if (late) {
        const hs = gpa.dupe(u64, s.revived.items) catch oom();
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
    try stepAct(s, w);
    try resumeQuit(s);
}

fn stepAct(s: *Sink, w: []const []const u8) Bad!void {
    const verb = w[0];
    const eq = std.mem.eql;
    if (eq(u8, verb, "host-parts")) {
        // The parts of `boink_engine_host`, before `start`: the folders `$ROC_ASSETS` and
        // `$BOINK_SAVES_DIR`, the fake text engine of text.zig, motors and a focus that write a line.
        if (w.len != 1 or STARTED) return error.BadStep;
        const p: host_parts.Parts = .{
            .flags = host_parts.flag_pads,
            .media_api = mediaTable(),
            .assets = envText("ROC_ASSETS").ptr,
            .assets_len = envText("ROC_ASSETS").len,
            .saves = envText("BOINK_SAVES_DIR").ptr,
            .saves_len = envText("BOINK_SAVES_DIR").len,
            .text = &text_mod.fake,
            .audio_open = &partAudioOpen,
            .rumble = &partRumble,
            .focus = &partFocus,
        };
        boink_engine_host(&p);
        boink_engine_sockets(&partSocket);
        return;
    }
    if (eq(u8, verb, "tape")) {
        if (w.len != 2 or STARTED) return error.BadStep;
        const path = gpa.dupeSentinel(u8, w[1], 0) catch oom();
        defer gpa.free(path);
        const tape = readFile(path) orelse return failf("cannot read {s}", .{w[1]});
        defer gpa.free(tape);
        if (boink_engine_test_tape(tape.ptr, tape.len) == 0) return failf("{s} is not a whole tape of this contract", .{w[1]});
        return;
    }
    if (eq(u8, verb, "start")) {
        if (STARTED or w.len > 2 or (w.len == 2 and !isQuoted(w[1]))) return error.BadStep;
        const flags = if (w.len == 2) w[1][1..] else "";
        STARTED = true;
        boink_engine_start(flags.ptr, flags.len, if (NOCHECK) 0 else 1);
        s.calls += boink_engine_test_calls();
        s.sync();
        try focusFirst(s);
        try openWindows(s);
        return;
    }
    if (eq(u8, verb, "app-state")) {
        // `app-state active|background`: the app leaves the front or comes back.
        if (w.len != 2 or !(eq(u8, w[1], "active") or eq(u8, w[1], "background"))) return error.BadStep;
        s.resetCounts();
        s.background = eq(u8, w[1], "background");
        s.reportMedia();
        return;
    }
    if (eq(u8, verb, "local-storage") or eq(u8, verb, "session-storage")) {
        // `local-storage "KEY" "VALUE"`: a value in the store before `start` (a host loads its file first).
        if (STARTED or w.len != 3 or !isQuoted(w[1]) or !isQuoted(w[2])) return error.BadStep;
        const k = w[1][1..];
        const v = w[2][1..];
        boink_engine_storage_put(@intFromBool(eq(u8, verb, "session-storage")), k.ptr, k.len, v.ptr, v.len);
        return;
    }
    if (!STARTED) return error.BadStep;
    if (eq(u8, verb, "expect-storage") or eq(u8, verb, "expect-no-storage")) {
        // The engine's store after the step (what the host would write): `expect-storage "KEY" "VALUE"`.
        const want_value = eq(u8, verb, "expect-storage");
        if (w.len != @as(usize, if (want_value) 3 else 2) or !isQuoted(w[1]) or (want_value and !isQuoted(w[2]))) return error.BadStep;
        const k = w[1][1..];
        var n: usize = 0;
        const got = boink_engine_test_storage_get(k.ptr, k.len, &n);
        if (!want_value) {
            if (got) |g| {
                print("FAIL: \"{s}\" is \"{s}\"\n", .{ k, g[0..n] });
                return error.Failed;
            }
            return;
        }
        const g = got orelse {
            print("FAIL: no \"{s}\" in storage\n", .{k});
            return error.Failed;
        };
        if (!std.mem.eql(u8, g[0..n], w[2][1..])) {
            print("FAIL: \"{s}\" is \"{s}\"\n", .{ k, g[0..n] });
            return error.Failed;
        }
        return;
    }
    if (eq(u8, verb, "dump")) {
        if (w.len != 1) return error.BadStep;
        s.dump();
    } else if (eq(u8, verb, "render")) {
        if (w.len != 1) return error.BadStep;
        var n: usize = 0;
        const r = boink_engine_render(&n)[0..n];
        put(r);
        put("\n");
    } else if (eq(u8, verb, "dev")) {
        if (w.len != 2) return error.BadStep;
        const ms = std.fmt.parseInt(i64, w[1], 10) catch return error.BadStep;
        if (ms < 0) return error.BadStep;
        devLoop(s, ms);
    } else if (eq(u8, verb, "advance")) {
        if (w.len != 2) return error.BadStep;
        const ms = std.fmt.parseInt(i64, w[1], 10) catch return error.BadStep;
        if (ms < 0) return error.BadStep;
        try advance(s, ms);
    } else if (eq(u8, verb, "await-work")) {
        // Worker answers (pf.Worker and core.Worker), as the spec step.
        if (w.len != 1) return error.BadStep;
        try awaitWork(s);
    } else if (eq(u8, verb, "await-jobs")) {
        // `await-jobs N`: until N jobs of core.Worker run, so that a stop finds them on their threads.
        if (w.len != 2) return error.BadStep;
        const n = std.fmt.parseInt(u32, w[1], 10) catch return error.BadStep;
        if (boink_engine_test_jobs_run(n, 30_000) != 1) return failf("not {d} running jobs in 30 s", .{n});
    } else if (eq(u8, verb, "frame")) {
        // F6: `frame MS`, a display refresh at MS; the step draws for MS + 16.
        if (w.len != 2) return error.BadStep;
        const ms = std.fmt.parseInt(u32, w[1], 10) catch return error.BadStep;
        FRAME_NOW = @as(u64, ms) * std.time.ns_per_ms;
        s.resetCounts();
        boink_engine_frame_vsync(FRAME_NOW, FRAME_NOW + 16 * std.time.ns_per_ms, 1);
        s.sync();
    } else if (eq(u8, verb, "input")) {
        // `input WHAT ID [X [Y [Z [W]]]]`: an event of a device at the time of the last frame.
        if (w.len < 3 or w.len > 7) return error.BadStep;
        const what = std.meta.stringToEnum(controls.What, w[1]) orelse return error.BadStep;
        const id = std.fmt.parseInt(u64, w[2], 10) catch return error.BadStep;
        var v: [4]f32 = @splat(0);
        for (w[3..], v[0 .. w.len - 3]) |t, *x| x.* = std.fmt.parseFloat(f32, t) catch return error.BadStep;
        boink_engine_input(@backingInt(what), id, v[0], v[1], v[2], v[3], FRAME_NOW);
    } else if (eq(u8, verb, "place")) {
        // `place NAME X Y W H`: where the surface NAME is in the window; prints whether the game has it.
        if (w.len != 6) return error.BadStep;
        var v: [4]f32 = undefined;
        for (w[2..], &v) |t, *x| x.* = std.fmt.parseFloat(f32, t) catch return error.BadStep;
        print("place: {d}\n", .{boink_engine_surface_place(w[1].ptr, w[1].len, v[0], v[1], v[2], v[3])});
    } else if (eq(u8, verb, "pads")) {
        // `pads [DEVICE MODEL FAMILY RUMBLE BUTTONS]`: the one gamepad, or none.
        if (w.len != 1 and w.len != 6) return error.BadStep;
        var n: [5]u32 = @splat(0);
        for (w[1..], n[0 .. w.len - 1]) |t, *x| x.* = std.fmt.parseInt(u32, t, 10) catch return error.BadStep;
        const pad: controls.Pad = .{ .device = n[0], .model = n[1], .time_ns = FRAME_NOW, .family = n[2], .rumble = n[3], .buttons = n[4], .left = .{ 0, 0 }, .right = .{ 0, 0 }, .l2 = 0, .r2 = 0 };
        boink_engine_pads((&pad)[0..1].ptr, if (w.len == 1) 0 else 1);
    } else if (eq(u8, verb, "labels")) {
        if (w.len != 2 or !isQuoted(w[1])) return error.BadStep;
        boink_engine_key_labels(w[1][1..].ptr, w[1].len - 1);
    } else if (eq(u8, verb, "app")) {
        // `app shown|hidden|audio-lost|audio-back|audio-device|flush [MS]`; prints the result.
        if (w.len < 2 or w.len > 3) return error.BadStep;
        const names = [_][]const u8{ "shown", "hidden", "audio-lost", "audio-back", "audio-device", "flush" };
        const what: u32 = for (names, 0..) |name, i| {
            if (eq(u8, w[1], name)) break @intCast(i);
        } else return error.BadStep;
        const ms = if (w.len == 3) std.fmt.parseInt(u32, w[2], 10) catch return error.BadStep else 0;
        print("app: {d}\n", .{boink_engine_app(what, ms)});
    } else if (eq(u8, verb, "await-frame")) {
        // Wakes of the GPU thread and their delivery, until an arrival turn ran.
        if (w.len != 1) return error.BadStep;
        const before = boink_engine_test_frame_arrivals();
        s.resetCounts();
        while (boink_engine_test_frame_arrivals() == before) {
            if (boink_engine_test_frame_wait(30_000) != 1) return failf("no arrival turn in 30 s", .{});
            boink_engine_work_done();
            s.sync();
        }
    } else if (eq(u8, verb, "frame-visible")) {
        if (w.len != 2 or !(eq(u8, w[1], "0") or eq(u8, w[1], "1"))) return error.BadStep;
        boink_engine_frame_visible(@intFromBool(eq(u8, w[1], "1")));
    } else if (eq(u8, verb, "frame-state")) {
        if (w.len != 1) return error.BadStep;
        const st = boink_engine_frame_state();
        print("frame-state: game {d} running {d}\n", .{ st & 1, st >> 1 & 1 });
    } else if (eq(u8, verb, "tape-play")) {
        if (w.len != 2) return error.BadStep;
        try tapePlay(s, std.fmt.parseInt(u64, w[1], 10) catch return error.BadStep);
    } else if (eq(u8, verb, "picture")) {
        // `picture NAME COLOURS`: the last picture of the surface NAME has at least COLOURS colours. The
        // file is $BOINK_PICTURE. Adapters round differently, so the exact number goes to stderr.
        if (w.len != 3) return error.BadStep;
        const least = std.fmt.parseInt(u32, w[2], 10) catch return error.BadStep;
        var colours: u32 = 0;
        const size = boink_engine_test_picture(w[1].ptr, w[1].len, std.c.getenv("BOINK_PICTURE") orelse "/dev/null", &colours);
        std.debug.print("picture {s}: {d} colours\n", .{ w[1], colours });
        print("picture {s}: {d}x{d}, {s}\n", .{ w[1], size >> 32, size & 0xffff_ffff, if (colours >= least) "drawn" else "empty" });
    } else if (eq(u8, verb, "gpu-surface")) {
        // GPU14: `gpu-surface NAME W H` lays out the surface NAME with no window (an offscreen
        // screen), `gpu-surface NAME size W H` gives it a new size, `gpu-surface NAME gone` lets it
        // go. Android's GpuSurface.kt and macOS's GpuSurface.swift do it for an element.
        if (w.len < 3 or w.len > 5) return error.BadStep;
        if (w.len == 5) {
            if (!eq(u8, w[2], "size")) return error.BadStep;
            const pw = std.fmt.parseInt(u32, w[3], 10) catch return error.BadStep;
            const ph = std.fmt.parseInt(u32, w[4], 10) catch return error.BadStep;
            boink_engine_gpu_surface(w[1].ptr, w[1].len, null, pw, ph, 1);
        } else if (w.len == 3) {
            if (!eq(u8, w[2], "gone")) return error.BadStep;
            boink_engine_gpu_surface(w[1].ptr, w[1].len, null, 0, 0, 2);
        } else {
            const pw = std.fmt.parseInt(u32, w[2], 10) catch return error.BadStep;
            const ph = std.fmt.parseInt(u32, w[3], 10) catch return error.BadStep;
            boink_engine_gpu_surface(w[1].ptr, w[1].len, null, pw, ph, 0);
        }
    } else if (eq(u8, verb, "worker-pool")) {
        if (w.len != 2) return error.BadStep;
        boink_engine_test_worker_pool(std.fmt.parseInt(u32, w[1], 10) catch return error.BadStep);
    } else if (eq(u8, verb, "type")) {
        if (w.len < 3 or !isQuoted(w[w.len - 1])) return error.BadStep;
        const l = try locate(s, w[1 .. w.len - 1]);
        if (1 + l.used + 1 != w.len) return error.BadStep;
        const value = try focusField(s, l.h);
        var text = w[w.len - 1][1..];
        // FM11: `maxlength` (the field's `MaxLength` formatter, Views.swift) refuses each typed
        // character that would pass it.
        if (Sink.attrOf(s.node(l.h), "maxlength")) |m| {
            const limit = std.fmt.parseInt(usize, m, 10) catch value.len + text.len;
            text = text[0..@min(text.len, limit -| value.len)];
            if (text.len == 0) return;
        }
        const data = std.mem.concat(gpa, u8, &.{ value[0..s.caret], text, value[s.caret..] }) catch oom();
        defer gpa.free(data);
        s.caret += text.len;
        try send(s, l.h, "input", data);
    } else if (eq(u8, verb, "select")) {
        if (w.len < 3) return error.BadStep;
        const l = try locate(s, w[1 .. w.len - 1]);
        if (1 + l.used + 1 != w.len) return error.BadStep;
        const at = std.fmt.parseInt(usize, w[w.len - 1], 10) catch return error.BadStep;
        const value = try focusField(s, l.h);
        if (at > value.len) {
            print("FAIL: caret {d} is past the value's {d}\n", .{ at, value.len });
            return error.Failed;
        }
        s.caret = at;
    } else if (eq(u8, verb, "caret")) {
        const l = try locate(s, w[1..]);
        if (1 + l.used != w.len) return error.BadStep;
        if (hasFocus(s, l.h)) {
            const value = Sink.attrOf(s.node(l.h), "value") orelse "";
            print("caret focused {d}\n", .{@min(s.caret, value.len)});
        } else put("caret not focused\n");
    } else if (eq(u8, verb, "back")) {
        // The system Back of a mobile host (NV3): `boink_engine_nav_back` first; at the first entry (0) the app would
        // leave, and the host does nothing. Else one entry back (`boink_engine_nav_go`); a leave guard may hold it.
        if (w.len != 1) return error.BadStep;
        s.resetCounts();
        if (boink_engine_nav_back() == 0) {
            put("back: the app leaves\n");
            return;
        }
        _ = boink_engine_nav_go(-1);
        s.calls += boink_engine_test_calls();
        s.sync();
        return afterTurn(s);
    } else if (eq(u8, verb, "navigate")) {
        // A push of the host's own, as the restore of a new process does it (NV3, row DEV).
        if (w.len != 2 or !isQuoted(w[1])) return error.BadStep;
        s.resetCounts();
        boink_engine_nav_push(w[1][1..].ptr, w[1][1..].len);
        s.calls += boink_engine_test_calls();
        s.sync();
        return afterTurn(s);
    } else if (eq(u8, verb, "tab")) {
        // NV11: a tap on a tab of the tab bar.
        if (w.len != 2) return error.BadStep;
        const k = std.fmt.parseInt(u32, w[1], 10) catch return error.BadStep;
        s.resetCounts();
        if (boink_engine_nav_tab(k) == 0) {
            put("tab: no change\n");
            return;
        }
        s.calls += boink_engine_test_calls();
        s.sync();
        return afterTurn(s);
    } else if (eq(u8, verb, "expect-back")) {
        // What a system Back does now: 0 the app leaves, 1 one entry back is free, 2 a leave guard holds it.
        if (w.len != 2) return error.BadStep;
        const want = std.fmt.parseInt(u32, w[1], 10) catch return error.BadStep;
        const got = boink_engine_nav_back();
        if (got != want) return failf("system Back is {d}, not {d}", .{ got, want });
    } else if (eq(u8, verb, "expect-current-location")) {
        if (w.len != 2 or !isQuoted(w[1])) return error.BadStep;
        var n: usize = 0;
        const got = boink_engine_nav_url(&n)[0..n];
        if (!eq(u8, got, w[1][1..])) return failf("the location is \"{s}\", not \"{s}\"", .{ got, w[1][1..] });
    } else if (eq(u8, verb, "left")) {
        if (w.len > 2 or (w.len == 2 and !eq(u8, w[1], "late"))) return error.BadStep;
        try left(s, w.len == 2);
    } else if (eq(u8, verb, "reply")) {
        // `reply ID STATUS "BODY"`: the host's answer of HTTP request ID (`boink_engine_http_done`,
        // the entry of a real host), also for a request no longer waited for (it is dropped).
        if (w.len != 4 or !isQuoted(w[3])) return error.BadStep;
        const id = std.fmt.parseInt(u32, w[1], 10) catch return error.BadStep;
        const status = std.fmt.parseInt(u16, w[2], 10) catch return error.BadStep;
        const body = w[3][1..];
        boink_engine_http_done(id, status, null, 0, body.ptr, body.len);
        s.calls += boink_engine_test_calls();
        s.sync();
    } else if (eq(u8, verb, "socket")) {
        // `socket ID WHAT NUM "BYTES"`: what the host tells of a connection (BOINK_SOCKET_OPENED and the rest).
        if (w.len != 5 or !isQuoted(w[4])) return error.BadStep;
        const id = std.fmt.parseInt(u32, w[1], 10) catch return error.BadStep;
        const what = std.fmt.parseInt(u32, w[2], 10) catch return error.BadStep;
        const value = std.fmt.parseInt(u64, w[3], 10) catch return error.BadStep;
        const body = w[4][1..];
        boink_engine_socket(id, what, value, body.ptr, body.len);
        s.calls += boink_engine_test_calls();
        s.sync();
    } else if (eq(u8, verb, "scroll")) {
        // `scroll LOC FIRST COUNT` (WN8): the rows in view of a lazy list. This host has no layout, so the
        // places `[FIRST, FIRST + COUNT)` are mounted (the host's range, a turn of its own).
        if (w.len < 4) return error.BadStep;
        const l = try locate(s, w[1 .. w.len - 2]);
        if (1 + l.used + 2 != w.len) return error.BadStep;
        const first = std.fmt.parseInt(u32, w[w.len - 2], 10) catch return error.BadStep;
        const count = std.fmt.parseInt(u32, w[w.len - 1], 10) catch return error.BadStep;
        const t = s.tables.get(l.h) orelse return error.BadStep;
        if (t.lazy == null) return error.BadStep;
        s.rangeLazy(l.h, first, first + count);
        try afterTurn(s);
    } else if (eq(u8, verb, "send")) {
        if (w.len < 3 or isQuoted(w[1])) return error.BadStep;
        if (w.len < 4 or !isQuoted(w[w.len - 1])) return error.BadStep;
        const l = try locate(s, w[2 .. w.len - 1]);
        if (2 + l.used + 1 != w.len) return error.BadStep;
        try send(s, l.h, w[1], w[w.len - 1][1..]);
    } else if (eq(u8, verb, "close-window")) {
        // MS-L1: the close button of the main window; MS-W2: `close-window N`, of window N in
        // mount order (as `windows` lists them).
        if (w.len > 2) return error.BadStep;
        var list: std.ArrayList(u32) = .empty;
        defer list.deinit(gpa);
        windowList(s, &list);
        const at = if (w.len == 2) std.fmt.parseInt(usize, w[1], 10) catch return error.BadStep else 0;
        if (at >= list.items.len) return failf("there is no window {d}: {d} are open", .{ at, list.items.len });
        try closeWindow(s, list.items[at]);
    } else if (eq(u8, verb, "windows")) {
        // MS-W2: the windows in mount order.
        if (w.len != 1) return error.BadStep;
        printWindows(s);
    } else if (eq(u8, verb, "status-item")) {
        // `status-item "KEY" "ITEM"...`, or `status-item "KEY"` for a click.
        if (w.len < 2 or !isQuoted(w[1])) return error.BadStep;
        var buf: [16][]const u8 = undefined;
        try chooseInStatusItem(s, w[1][1..], try quotedPath(w[2..], 0, &buf));
    } else if (eq(u8, verb, "status")) {
        if (w.len != 1) return error.BadStep;
        printStatusItems(s);
    } else if (eq(u8, verb, "dock")) {
        if (w.len != 1) return error.BadStep;
        printDock(s);
    } else if (eq(u8, verb, "toolbar")) {
        // MS-TB1: the toolbars of the windows.
        if (w.len != 1) return error.BadStep;
        printToolbars(s);
    } else if (eq(u8, verb, "split")) {
        // MS-SP1: the split views.
        if (w.len != 1) return error.BadStep;
        printSplits(s);
    } else if (eq(u8, verb, "panes")) {
        // MS-SP1: the panes of the windows.
        if (w.len != 1) return error.BadStep;
        printPanes(s);
    } else if (eq(u8, verb, "quit")) {
        if (w.len != 1) return error.BadStep;
        try startQuit(s);
    } else if (eq(u8, verb, "answer")) {
        // `answer "TITLE"`: a button of the sheet "Discard unsaved changes?".
        if (w.len != 2 or !isQuoted(w[1])) return error.BadStep;
        try answerQuestion(s, w[1][1..]);
    } else if (eq(u8, verb, "menu")) {
        // MS-M2: `menu "TITLE"... "ITEM"`, an item of the menu bar.
        var buf: [16][]const u8 = undefined;
        try chooseInBar(s, try quotedPath(w[1..], 2, &buf));
    } else if (eq(u8, verb, "context-menu") or eq(u8, verb, "menu-button")) {
        // `context-menu LOC "ITEM"...`, `menu-button LOC "ITEM"...`: the locator is the tag
        // and its text, then the path.
        const l = try locate(s, w[1..]);
        var buf: [16][]const u8 = undefined;
        const path = try quotedPath(w[1 + l.used ..], 1, &buf);
        if (eq(u8, verb, "menu-button")) try chooseInMenuButton(s, l.h, path) else try chooseInContextMenu(s, l.h, path);
    } else if (eq(u8, verb, "press")) {
        // `press "WORD"`: a key in the words of Shortcuts.swift (`cmd+n`).
        if (w.len != 2 or !isQuoted(w[1])) return error.BadStep;
        try hearKey(s, w[1][1..]);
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
        var event = v.event;
        if (eq(u8, verb, "fill") and try fillEdit(s, l.h, data)) return;
        if (eq(u8, verb, "click") and eq(u8, s.node(l.h).name, "toolbar-button") and !isEnabled(s.node(l.h)))
            return failf("the toolbar button \"{s}\" is disabled", .{s.textOf(l.h)});
        if (eq(u8, verb, "click") and isEditableText(s, l.h)) {
            _ = try beginEdit(s, l.h);
            return;
        }
        if (eq(u8, verb, "fill") and isPicker(s.node(l.h).name)) event = "change";
        // A disclosure's `toggle` is its own event.
        if (eq(u8, verb, "toggle") and eq(u8, s.node(l.h).name, "disclosure")) {
            event = "toggle";
            data = toggled(s.node(l.h));
        }
        try checkNotBlocked(s, l.h);
        try send(s, l.h, event, data);
    }
}

/// The `dev MS` step: the poll of the Swift host (Dev.swift), headless.
fn devLoop(s: *Sink, ms: i64) void {
    flushOut();
    var t: i64 = 0;
    // The build error on show, so a change prints once.
    var shown: [512]u8 = undefined;
    var shown_len: usize = 0;
    while (t < ms) : (t += 25) {
        const polled = boink_engine_dev_poll();
        var n: usize = 0;
        const p = boink_engine_dev_error(&n);
        const err = p[0..@min(n, shown.len)];
        if (!std.mem.eql(u8, err, shown[0..shown_len])) {
            @memcpy(shown[0..err.len], err);
            shown_len = err.len;
            put("dev error [");
            put(err);
            put("]\n");
            flushOut();
        }
        switch (polled) {
            1 => {
                s.sync();
                put("dev swap\n");
                s.summary();
                s.resetCounts();
                s.dump();
                flushOut();
            },
            2 => {
                boink_engine_dev_save(null, 0);
                put("dev end\n");
                boink_engine_ops_clear();
                boink_engine_deinit();
                flushOut();
                std.c.exit(0);
            },
            else => {},
        }
        // The answers of the tasks, as the host's wake gives them.
        boink_engine_work_done();
        var count: usize = 0;
        _ = boink_engine_ops(&count);
        if (count > 0) {
            s.sync();
            put("dev work\n");
            s.resetCounts();
            s.dump();
            flushOut();
        }
        const ts: std.c.timespec = .{ .sec = 0, .nsec = 25 * std.time.ns_per_ms };
        _ = std.c.nanosleep(&ts, null);
    }
}

/// The steps that change nothing and have no `=` line.
fn quietStep(verb: []const u8) bool {
    for ([_][]const u8{ "dump", "render", "select", "caret", "windows", "toolbar", "status", "dock", "split", "panes", "dev", "local-storage", "session-storage", "expect-storage", "expect-no-storage" }) |q| if (std.mem.eql(u8, verb, q)) return true;
    return false;
}

// ---------------------------------------------------------------------------
// Spec mode: the canonical step lines of `Emit.driver` (host macos)
// ---------------------------------------------------------------------------

const By = enum { role, label, text, test_id, css };
const Loc = struct { by: By, name: []const u8, arg: []const u8, nth: ?usize };

/// The macOS element tags of an accessibility role (the vocabulary of `packages/macos`).
fn roleTags(role: []const u8) ?[]const []const u8 {
    const eq = std.mem.eql;
    if (eq(u8, role, "button")) return &.{ "button", "file-button", "menu-button", "toolbar-button", "toolbar-menu" };
    if (eq(u8, role, "toolbar")) return &.{"toolbar"};
    if (eq(u8, role, "checkbox")) return &.{"checkbox"};
    if (eq(u8, role, "textbox")) return &.{ "text-field", "text-area", "token-field" };
    if (eq(u8, role, "slider")) return &.{"slider"};
    if (eq(u8, role, "switch")) return &.{"switch"};
    if (eq(u8, role, "radio")) return &.{"radio"};
    if (eq(u8, role, "group")) return &.{ "vstack", "hstack", "group-box" };
    if (eq(u8, role, "spinbutton")) return &.{"stepper"};
    if (eq(u8, role, "combobox")) return &.{ "dropdown", "combo-box" };
    if (eq(u8, role, "listbox")) return &.{"dropdown"};
    if (eq(u8, role, "searchbox")) return &.{ "search-field", "toolbar-search" };
    if (eq(u8, role, "radiogroup")) return &.{"segmented"};
    if (eq(u8, role, "tablist")) return &.{ "segmented", "tabs" };
    if (eq(u8, role, "tab")) return &.{"tab"};
    if (eq(u8, role, "progressbar")) return &.{"progress"};
    if (eq(u8, role, "link")) return &.{"link"};
    if (eq(u8, role, "meter")) return &.{"meter"};
    if (eq(u8, role, "img")) return &.{ "image", "asset-image" };
    if (eq(u8, role, "separator")) return &.{"divider"};
    // MC-S22: tiles are a list to VoiceOver, each tile a cell.
    if (eq(u8, role, "list")) return &.{ "list", "tiles" };
    if (eq(u8, role, "listitem")) return &.{"row"};
    if (eq(u8, role, "cell")) return &.{"row"};
    // MC-S18: a `list` with columns is a table; a column is its header.
    if (eq(u8, role, "table") or eq(u8, role, "grid")) return &.{"list"};
    if (eq(u8, role, "row")) return &.{"row"};
    if (eq(u8, role, "columnheader")) return &.{"column"};
    // MC-S21: an outline is a tree, its rows are its items.
    if (eq(u8, role, "tree")) return &.{"outline"};
    if (eq(u8, role, "treeitem")) return &.{"row"};
    if (eq(u8, role, "window")) return &.{"window"};
    if (eq(u8, role, "dialog")) return &.{"dialog"};
    if (eq(u8, role, "sheet")) return &.{"sheet"};
    if (eq(u8, role, "popover")) return &.{"popover"};
    if (eq(u8, role, "menubar")) return &.{"menu-bar"};
    if (eq(u8, role, "menu")) return &.{ "menu", "context-menu" };
    if (eq(u8, role, "menuitem")) return &.{"menu-item"};
    return null;
}

/// The locator at the front of `w` and the words it used: `role R "NAME"`, `label "T"`,
/// `text "T"`, `test-id "T"` or `css "TAG"`, then an optional `@N`.
fn specLoc(w: []const []const u8) Bad!struct { loc: Loc, used: usize } {
    if (w.len < 2) return error.BadStep;
    var l = Loc{ .by = .text, .name = "", .arg = "", .nth = null };
    var used: usize = 2;
    const eq = std.mem.eql;
    if (eq(u8, w[0], "role")) {
        if (w.len < 3 or isQuoted(w[1]) or !isQuoted(w[2])) return error.BadStep;
        l = .{ .by = .role, .name = w[1], .arg = w[2][1..], .nth = null };
        used = 3;
    } else {
        if (!isQuoted(w[1])) return error.BadStep;
        const by: By = if (eq(u8, w[0], "label")) .label else if (eq(u8, w[0], "text")) .text else if (eq(u8, w[0], "test-id")) .test_id else if (eq(u8, w[0], "css")) .css else return error.BadStep;
        l = .{ .by = by, .name = w[0], .arg = w[1][1..], .nth = null };
    }
    if (w.len > used and w[used].len > 1 and w[used][0] == '@') {
        l.nth = std.fmt.parseInt(usize, w[used][1..], 10) catch return error.BadStep;
        used += 1;
    }
    return .{ .loc = l, .used = used };
}

fn specMatch(s: *Sink, h: u32, l: Loc) bool {
    const n = s.node(h);
    if (n.kind != ops.PROTO_ELEMENT or h == 0) return false;
    switch (l.by) {
        // `#id` (the `id` attribute, as the web's CSS) or a tag name.
        .css => return if (l.arg.len > 1 and l.arg[0] == '#') std.mem.eql(u8, Sink.attrOf(n, "id") orelse "\x00", l.arg[1..]) else std.mem.eql(u8, n.name, l.arg),
        .role => {
            const tags = roleTags(l.name) orelse return false;
            // A tree's item is a row of an outline (MC-S21), not of a list.
            if (std.mem.eql(u8, l.name, "treeitem") and (n.parent == NONE or !std.mem.eql(u8, s.node(n.parent).name, "outline"))) return false;
            // A cell is a tile (MC-S22), not a row of a list.
            if (std.mem.eql(u8, l.name, "cell") and (n.parent == NONE or !std.mem.eql(u8, s.node(n.parent).name, "tiles"))) return false;
            for (tags) |t| if (std.mem.eql(u8, n.name, t)) return l.arg.len == 0 or std.mem.eql(u8, s.nameOf(h), l.arg);
            return false;
        },
        .label => {
            const t = Sink.ariaLabel(n) orelse Sink.attrOf(n, "title") orelse return false;
            return std.mem.eql(u8, t, l.arg);
        },
        // The innermost element whose text is exactly the string.
        .text => {
            if (!std.mem.eql(u8, s.textOf(h), l.arg)) return false;
            for (n.kids.items) |k| {
                if (s.node(k).kind == ops.PROTO_ELEMENT and std.mem.eql(u8, s.textOf(k), l.arg)) return false;
            }
            return true;
        },
        .test_id => return false,
    }
}

fn specAll(s: *Sink, h: u32, l: Loc, out: *std.ArrayList(u32)) void {
    if (isWaitingModal(s, h)) return;
    if (specMatch(s, h, l)) out.append(gpa, h) catch oom();
    if (hidesKids(s, h)) return;
    for (s.node(h).kids.items) |k| specAll(s, k, l, out);
}

fn locText(l: Loc) []const u8 {
    return l.name;
}

/// The one element of the locator (with `@N`, the Nth).
fn specOne(s: *Sink, l: Loc) Bad!u32 {
    if (l.by == .test_id) return failf("the macOS runner has no test ids", .{});
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    specAll(s, 0, l, &found);
    if (l.nth) |k| {
        if (k >= found.items.len) return failf("{s} \"{s}\" @{d}: {d} found", .{ locText(l), l.arg, k, found.items.len });
        return found.items[k];
    }
    if (found.items.len != 1) return failf("{s} \"{s}\": {d} found, 1 expected", .{ locText(l), l.arg, found.items.len });
    return found.items[0];
}

fn specCount(s: *Sink, l: Loc) Bad!usize {
    if (l.by == .test_id) return failf("the macOS runner has no test ids", .{});
    var found: std.ArrayList(u32) = .empty;
    defer found.deinit(gpa);
    specAll(s, 0, l, &found);
    return if (l.nth) |k| @intFromBool(k < found.items.len) else found.items.len;
}

/// The records of the last action that write the tree.
fn writes(s: *const Sink) u32 {
    var n: u32 = 0;
    for ([_]u32{ ops.CLONE, ops.TEXT, ops.ATTR, ops.PROP, ops.BOOL, ops.STYLE, ops.MOVE, ops.REMOVE }) |c| n += s.counts[c];
    return n;
}

fn expectNum(what: []const u8, got: u64, want: u64) Bad!void {
    if (got != want) return failf("{s}: got {d}", .{ what, got });
}

fn expectStr(got: []const u8, want: []const u8) Bad!void {
    if (!std.mem.eql(u8, got, want)) return failf("got \"{s}\"", .{got});
}

/// The fields of `expect-anim` that read the layer's signed geometry on screen (M16): the
/// rotation terms `m12`, `m21` and a FLIP's offset `fx`, `fy`. Core Animation has them; this
/// host has no layer, so it refuses them with a reason (the spec's `NAME.linux.verdict`).
fn isLayerGeometry(name: []const u8) bool {
    for ([_][]const u8{ "m12", "m21", "fx", "fy" }) |g| if (std.mem.eql(u8, name, g)) return true;
    return false;
}

/// `expect-anim`: each `NAME=NUMBER` of `want` equals the field to 2 decimals; the reason
/// names every field as it is (`got opacity=0.25`).
fn expectAnim(v: [anim.N]f64, want: []const u8) Bad!void {
    var ok = true;
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(gpa);
    var it = std.mem.tokenizeScalar(u8, want, ' ');
    while (it.next()) |w| {
        const eqi = std.mem.indexOfScalar(u8, w, '=') orelse return error.BadStep;
        if (isLayerGeometry(w[0..eqi])) return failf("{s} is the layer's geometry on screen, which only the Mac runner has", .{w[0..eqi]});
        const p = anim.propOf(w[0..eqi]) orelse return error.BadStep;
        const x = std.fmt.parseFloat(f64, w[eqi + 1 ..]) catch return error.BadStep;
        const have = v[@backingInt(p)];
        if (@round(have * 100) != @round(x * 100)) ok = false;
        var buf: [32]u8 = undefined;
        if (got.items.len > 0) got.append(gpa, ' ') catch oom();
        got.print(gpa, "{s}={s}", .{ w[0..eqi], anim.fmt2(have, &buf) }) catch oom();
    }
    if (!ok) return failf("got {s}", .{got.items});
}

fn num(w: []const u8) Bad!u64 {
    return std.fmt.parseInt(u64, w, 10) catch error.BadStep;
}

fn text1(w: []const []const u8, at: usize) Bad![]const u8 {
    if (at >= w.len or !isQuoted(w[at])) return error.BadStep;
    return w[at][1..];
}

/// The rows a list shows in this host, which has no table (`expect-views`).
const LIST_SIGHT: u64 = 30;

/// The table rows of list `h`: a lazy list's places, else each `row` is one.
fn listRows(s: *Sink, h: u32) u64 {
    if (s.tables.get(h)) |t| if (t.lazy) |lz| {
        // A lazy list (WN): the table has one row for each place (the mutant: one for each mounted row).
        if (!s.mutant_lazy_rows) return lz.len + t.leavers;
        var mounted: u64 = 0;
        for (s.node(h).kids.items) |k| if (isTableRow(s.node(k))) {
            mounted += 1;
        };
        return mounted;
    };
    var total: u64 = 0;
    for (s.node(h).kids.items) |k| if (isTableRow(s.node(k))) {
        total += 1;
    };
    return total;
}

/// A child of a `list` that is one table row: an element, but not a `column` (MC-S18).
fn isTableRow(n: *const Node) bool {
    return n.kind == ops.PROTO_ELEMENT and !isColumn(n);
}

/// A `column` of a table (MC-S18): a header of its `list`, no row.
fn isColumn(n: *const Node) bool {
    return n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, "column");
}

/// An element whose children are table rows: a `list`, an `outline` (MC-S21), or `tiles`
/// (MC-S22, Tiles.swift: each row is a tile, with the selection and activate of a list).
fn isTableName(name: []const u8) bool {
    return std.mem.eql(u8, name, "list") or std.mem.eql(u8, name, "outline") or std.mem.eql(u8, name, "tiles");
}

/// A table element that can hold a lazy each: a `list`, or `tiles` (MC-S22).
fn isLazyTableName(name: []const u8) bool {
    return std.mem.eql(u8, name, "list") or std.mem.eql(u8, name, "tiles");
}

/// An attribute of a row that its table reads at the batch's end: `selected`, and in an
/// outline the tree's `depth`, `branch` and `open` (Outline.swift `outlineRowAttributes`).
fn isRowStateAttr(table: []const u8, attr: []const u8) bool {
    if (std.mem.eql(u8, attr, "selected")) return true;
    if (!std.mem.eql(u8, table, "outline")) return false;
    return std.mem.eql(u8, attr, "depth") or std.mem.eql(u8, attr, "branch") or std.mem.eql(u8, attr, "open");
}

/// A click on the header of `column` (Tables.swift `pressColumn`): `sort` at its list with the
/// column's place among the list's columns, ascending unless the list's `sort` is ascending
/// on this column already. A column with `sortable` false, or a list without `onsort`, sends
/// nothing.
fn sortClick(s: *Sink, column: u32) Bad!void {
    const list = s.node(column).parent;
    if (list == NONE or !isTableName(s.node(list).name)) return failf("the column is not in a list", .{});
    if (std.mem.eql(u8, Sink.attrOf(s.node(column), "sortable") orelse "true", "false")) return failf("the column is not sortable", .{});
    var place: u32 = 0;
    for (s.node(list).kids.items) |k| {
        if (k == column) break;
        if (std.mem.eql(u8, s.node(k).name, "column")) place += 1;
    }
    if (s.mutant_sort_column) place += 1;
    var buf: [32]u8 = undefined;
    const ascending = std.fmt.bufPrint(&buf, "asc:{d}", .{place}) catch unreachable;
    const flipped = std.mem.eql(u8, Sink.attrOf(s.node(list), "sort") orelse "none", ascending);
    var word: [32]u8 = undefined;
    const data = std.fmt.bufPrint(&word, "{s}:{d}", .{ if (flipped) "desc" else "asc", place }) catch unreachable;
    return send(s, list, "sort", data);
}

// ---------------------------------------------------------------------------
// The selection model of a list (MC-S19, Lists.swift): `selection` on the list, `selected` on a
// row, `select` and `activate` at a row, `selectionchange` at the list with the places.
// ---------------------------------------------------------------------------

const SelectionMode = enum { none, single, multiple };

/// The list's `selection` (`Mac.list_selection_word`); `single` when it has none.
fn selectionMode(list: *const Node) SelectionMode {
    const word = Sink.attrOf(list, "selection") orelse return .single;
    if (std.mem.eql(u8, word, "none")) return .none;
    if (std.mem.eql(u8, word, "multiple")) return .multiple;
    return .single;
}

/// The mounted rows of `list` that do not wait for their outro, with their places, in order
/// (Lists.swift `mountedRows` and `places(ofRows:)`): a row that waits for its outro is no place.
/// A lazy list's rows have the table rows of `lazyPlaces`, less the leaving rows before them.
fn mountedPlaces(s: *Sink, list: u32, out: *std.ArrayList([2]u32)) void {
    const t = s.tables.getPtr(list) orelse return;
    if (t.lazy != null) {
        for (t.places.items) |p| {
            if (s.node(p[0]).leaving) continue;
            var before: u32 = 0;
            for (t.places.items) |q| if (q[1] < p[1] and s.node(q[0]).leaving) {
                before += 1;
            };
            out.append(gpa, .{ p[0], p[1] - before }) catch oom();
        }
        return;
    }
    var place: u32 = 0;
    for (s.node(list).kids.items) |k| {
        const n = s.node(k);
        if (!isTableRow(n) or n.leaving) continue;
        out.append(gpa, .{ k, place }) catch oom();
        place += 1;
    }
}

/// The place of row `h` of `list`, or null when it waits for its outro.
fn rowPlace(s: *Sink, list: u32, h: u32) ?u32 {
    var mounted: std.ArrayList([2]u32) = .empty;
    defer mounted.deinit(gpa);
    mountedPlaces(s, list, &mounted);
    for (mounted.items) |m| if (m[0] == h) return m[1];
    return null;
}

/// The mounted row of `list` at `place`, or NONE.
fn rowAtPlace(s: *Sink, list: u32, place: u32) u32 {
    var mounted: std.ArrayList([2]u32) = .empty;
    defer mounted.deinit(gpa);
    mountedPlaces(s, list, &mounted);
    for (mounted.items) |m| if (m[1] == place) return m[0];
    return NONE;
}

/// The number of places of `list`: its table rows less the rows that wait for their outro.
fn placeCount(s: *Sink, list: u32) u64 {
    const t = s.tables.get(list) orelse return 0;
    if (t.lazy) |lz| return lz.len;
    var count: u64 = 0;
    for (s.node(list).kids.items) |k| {
        if (isTableRow(s.node(k)) and !s.node(k).leaving) count += 1;
    }
    return count;
}

fn placeHas(places: []const u32, place: u32) bool {
    return std.mem.indexOfScalar(u32, places, place) != null;
}

/// Put `place` in the ascending list `places`, unless it is there.
fn placePut(places: *std.ArrayList(u32), place: u32) void {
    var at: usize = 0;
    while (at < places.items.len and places.items[at] < place) at += 1;
    if (at < places.items.len and places.items[at] == place) return;
    places.insert(gpa, at, place) catch oom();
}

fn placeDrop(places: *std.ArrayList(u32), place: u32) void {
    if (std.mem.indexOfScalar(u32, places.items, place)) |at| _ = places.orderedRemove(at);
}

/// A click on row `row` of a list (Lists.swift `select(row:extend:toggle:)`): the row alone;
/// with `multiple`, Shift (`:mods "Shift"`) adds the places from the last click to it, and
/// Command (`:mods "Primary"`) puts it in or takes it out. `none` selects nothing.
fn rowClick(s: *Sink, row: u32, o: Ptr) Bad!void {
    if (o.mods & ~@as(u32, 3) != 0) return error.BadStep;
    const list = s.node(row).parent;
    if (list == NONE or s.tables.get(list) == null) return failf("the row is not in a list", .{});
    s.key_list = .{ list, s.node(list).gen };
    const mode = selectionMode(s.node(list));
    if (mode == .none) return;
    const place = rowPlace(s, list, row) orelse return failf("the row waits for its outro", .{});
    const t = s.tables.getPtr(list).?;
    var next = t.selected.clone(gpa) catch oom();
    defer next.deinit(gpa);
    const several = mode == .multiple;
    if (several and o.mods & 2 != 0 and t.anchor != null) {
        const from = t.anchor.?;
        var p = @min(from, place);
        while (p <= @max(from, place)) : (p += 1) placePut(&next, p);
    } else {
        t.anchor = place;
        if (several and o.mods & 1 != 0) {
            if (placeHas(next.items, place)) placeDrop(&next, place) else placePut(&next, place);
        } else {
            next.clearRetainingCapacity();
            next.append(gpa, place) catch oom();
        }
    }
    return tellSelection(s, list, if (placeHas(next.items, place)) row else NONE, next.items);
}

/// The user changed the selection of `list` to `next` (Lists.swift `tableViewSelectionDidChange`):
/// nothing when it is the same; else `select` at `row` (the row the table names; NONE: none),
/// then `selectionchange` at the list with the places as the user left them.
fn tellSelection(s: *Sink, list: u32, row: u32, next: []const u32) Bad!void {
    const t = s.tables.getPtr(list).?;
    if (std.mem.eql(u32, t.selected.items, next)) return;
    t.selected.clearRetainingCapacity();
    t.selected.appendSlice(gpa, next) catch oom();
    if (std.mem.eql(u8, s.node(list).name, "outline")) holdSelected(s, list, t);
    var word: std.ArrayList(u8) = .empty;
    defer word.deinit(gpa);
    for (next, 0..) |_, i| {
        const place = if (s.mutant_places) next[next.len - 1 - i] else next[i];
        if (i > 0) word.append(gpa, ' ') catch oom();
        word.print(gpa, "{d}", .{place}) catch oom();
    }
    const list_id: [2]u32 = .{ list, s.node(list).gen };
    if (row != NONE and s.route(row, "select") != null) try send(s, row, "select", "");
    if (alive(s, list_id) and s.route(list, "selectionchange") != null) try send(s, list, "selectionchange", word.items);
}

/// `activate` at the mounted row at each of `places` that hears it, in order (Lists.swift
/// `activate(rows:)`); false when none does.
fn activatePlaces(s: *Sink, list: u32, places: []const u32) Bad!bool {
    var sent = false;
    for (places) |place| {
        const row = rowAtPlace(s, list, place);
        if (row == NONE or s.route(row, "activate") == null) continue;
        try send(s, row, "activate", "");
        sent = true;
    }
    return sent;
}

/// Return at the list of the last row click (Tables.swift `ListTable.keyDown`): each selected
/// row activates; false when none hears `activate`.
fn activateSelected(s: *Sink) Bad!bool {
    if (!alive(s, s.key_list)) return false;
    const list = s.key_list[0];
    const t = s.tables.getPtr(list) orelse return false;
    const places = gpa.dupe(u32, t.selected.items) catch oom();
    defer gpa.free(places);
    return activatePlaces(s, list, places);
}

// ---------------------------------------------------------------------------
// An outline (MC-S21, Outline.swift): the rows it shows in pre-order, each with its `depth`;
// a `branch` row is `open` or not, and the app owns it.
// ---------------------------------------------------------------------------

fn rowFlag(n: *const Node, name: []const u8) bool {
    return std.mem.eql(u8, Sink.attrOf(n, name) orelse "false", "true");
}

/// `OutlineBox.indexRows`: a row is at most one deeper than the row before it, and a row is
/// under an open branch. Else the Swift host stops (`fatal`), and so does this one.
fn checkOutline(s: *Sink, l: u32) void {
    // For each level above the row: whether its row is an open branch.
    var open: std.ArrayList(bool) = .empty;
    defer open.deinit(gpa);
    var place: u32 = 0;
    for (s.node(l).kids.items) |k| {
        const n = s.node(k);
        if (!isTableRow(n) or n.leaving) continue;
        const word = Sink.attrOf(n, "depth") orelse "0";
        const depth = std.fmt.parseInt(u32, word, 10) catch std.debug.panic("sink: outline {d}: row {d} has depth {s}", .{ l, place, word });
        if (depth > open.items.len) std.debug.panic("sink: outline {d}: row {d} has depth {s}: a row is at most one deeper than the row before it", .{ l, place, word });
        open.shrinkRetainingCapacity(depth);
        if (open.items.len > 0 and !open.items[open.items.len - 1]) std.debug.panic("sink: outline {d}: row {d} is under a row that is not an open branch", .{ l, place });
        open.append(gpa, rowFlag(n, "branch") and rowFlag(n, "open")) catch oom();
        place += 1;
    }
}

/// Keep the rows of the outline's selected places (`held`).
fn holdSelected(s: *Sink, l: u32, t: *Table) void {
    t.held.clearRetainingCapacity();
    for (t.selected.items) |place| {
        const row = rowAtPlace(s, l, place);
        if (row != NONE) t.held.append(gpa, .{ row, s.node(row).gen }) catch oom();
    }
}

/// The selected places are those of the held rows that are still shown, where they are now.
fn placeHeld(s: *Sink, l: u32, t: *Table) void {
    t.selected.clearRetainingCapacity();
    for (t.held.items) |r| {
        if (!alive(s, r)) continue;
        if (rowPlace(s, l, r[0])) |place| placePut(&t.selected, place);
    }
}

/// `toggle` at outline row `row` with `open`, when it is a branch that is not so already and it
/// hears `toggle` (`OutlineBox.ask`). False: nothing sent.
fn askToggle(s: *Sink, row: u32, open: bool) Bad!bool {
    const n = s.node(row);
    if (!rowFlag(n, "branch") or rowFlag(n, "open") == open) return false;
    if (s.route(row, "toggle") == null) return false;
    try send(s, row, "toggle", if (open) "true" else "false");
    return true;
}

/// The row before the row at `place` of outline `l` that is one depth less, or NONE.
fn parentRow(s: *Sink, l: u32, place: u32) u32 {
    var mounted: std.ArrayList([2]u32) = .empty;
    defer mounted.deinit(gpa);
    mountedPlaces(s, l, &mounted);
    const rowDepth = struct {
        fn of(n: *const Node) u32 {
            return std.fmt.parseInt(u32, Sink.attrOf(n, "depth") orelse "0", 10) catch 0;
        }
    }.of;
    var at: usize = 0;
    while (at < mounted.items.len and mounted.items[at][1] != place) at += 1;
    if (at == mounted.items.len) return NONE;
    const depth = rowDepth(s.node(mounted.items[at][0]));
    while (at > 0) {
        at -= 1;
        if (rowDepth(s.node(mounted.items[at][0])) < depth) return mounted.items[at][0];
    }
    return NONE;
}

/// Right (`open`) or Left at the outline of the last row click (`OutlineTable.keyDown`,
/// `OutlineBox.discloseSelected`): each selected branch that is not so already hears `toggle`;
/// Left with none to close selects the parent of the first selected row, as a click on it.
/// False when the last row click was not in an outline or no row is selected.
fn outlineKey(s: *Sink, open: bool) Bad!bool {
    if (!alive(s, s.key_list)) return false;
    const l = s.key_list[0];
    if (!std.mem.eql(u8, s.node(l).name, "outline")) return false;
    const t = s.tables.getPtr(l) orelse return false;
    if (t.selected.items.len == 0) return false;
    const places = gpa.dupe(u32, t.selected.items) catch oom();
    defer gpa.free(places);
    const list_id = s.key_list;
    var asked = false;
    for (places) |place| {
        if (!alive(s, list_id)) break;
        const row = rowAtPlace(s, l, place);
        if (row != NONE and try askToggle(s, row, open)) asked = true;
    }
    if (!open and !asked and alive(s, list_id)) {
        const parent = parentRow(s, l, places[0]);
        if (parent != NONE) try rowClick(s, parent, .{});
    }
    return true;
}

/// `host "select-rows" "#ID" PLACE...` (Lists.swift `select(places:)`): the user selects the
/// places of the list `id`, a lazy list's places that are not mounted too, as Command-A or a
/// Shift click past the mounted rows does. `select` goes to the row at the last place when it
/// is mounted (AppKit's `selectedRow`). False for another host line. The Spec.swift
/// `selectRowsStep` twin.
fn selectRowsStep(s: *Sink, rest: []const []const u8) Bad!bool {
    if (rest.len < 2 or !std.mem.eql(u8, try text1(rest, 0), "select-rows")) return false;
    const list = try specOne(s, .{ .by = .css, .name = "css", .arg = try text1(rest, 1), .nth = null });
    if (!isTableName(s.node(list).name)) return failf("{s} is not a list", .{s.node(list).name});
    var next: std.ArrayList(u32) = .empty;
    defer next.deinit(gpa);
    for (rest[2..], 2..) |_, i| {
        const place = std.fmt.parseInt(u32, try text1(rest, i), 10) catch return error.BadStep;
        placePut(&next, place);
    }
    const mode = selectionMode(s.node(list));
    if (rest.len > 3 and mode != .multiple) return failf("the list takes one selected row (selection is not multiple)", .{});
    if (next.items.len > 0 and next.items[next.items.len - 1] >= placeCount(s, list)) return failf("the list has no place {d}", .{next.items[next.items.len - 1]});
    s.key_list = .{ list, s.node(list).gen };
    if (mode == .none) return true;
    s.resetCounts();
    const last = if (next.items.len > 0) rowAtPlace(s, list, next.items[next.items.len - 1]) else NONE;
    try tellSelection(s, list, last, next.items);
    return true;
}

/// `host "drag-row" "#ID" PLACE GAP` (MC-S20, Tables.swift): the user drags the row at PLACE of
/// the list `id` and drops it before the row at GAP. The press selects the row unless it is
/// selected, the drag takes all selected rows, and the list hears `reorder` with their places
/// and GAP, both in the list before the move. False for another host line. The Spec.swift
/// `dragRowStep` twin.
fn dragRowStep(s: *Sink, rest: []const []const u8) Bad!bool {
    if (rest.len != 4 or !std.mem.eql(u8, try text1(rest, 0), "drag-row")) return false;
    const list = try specOne(s, .{ .by = .css, .name = "css", .arg = try text1(rest, 1), .nth = null });
    if (!std.mem.eql(u8, s.node(list).name, "list")) return failf("{s} is not a list", .{s.node(list).name});
    if (Sink.attrOf(s.node(list), "reorder") == null) return failf("the list has no reorder", .{});
    const place = std.fmt.parseInt(u32, try text1(rest, 2), 10) catch return error.BadStep;
    const gap = std.fmt.parseInt(u32, try text1(rest, 3), 10) catch return error.BadStep;
    if (gap > placeCount(s, list)) return failf("the list has no place {d}", .{gap});
    const row = rowAtPlace(s, list, place);
    if (row == NONE) return failf("the list has no mounted row at place {d}", .{place});
    const list_id: [2]u32 = .{ list, s.node(list).gen };
    s.key_list = list_id;
    s.resetCounts();
    const pressed = [_]u32{place};
    if (selectionMode(s.node(list)) != .none and !placeHas(s.tables.get(list).?.selected.items, place)) {
        s.tables.getPtr(list).?.anchor = place;
        try tellSelection(s, list, row, &pressed);
    }
    if (!alive(s, list_id) or s.route(list, "reorder") == null) return true;
    const selected = s.tables.get(list).?.selected.items;
    var word: std.ArrayList(u8) = .empty;
    defer word.deinit(gpa);
    for (if (placeHas(selected, place)) selected else &pressed, 0..) |p, i| {
        if (i > 0) word.append(gpa, ' ') catch oom();
        word.print(gpa, "{d}", .{p}) catch oom();
    }
    word.print(gpa, "\t{d}", .{gap}) catch oom();
    try send(s, list, "reorder", word.items);
    return true;
}

/// One step of a spec: the verbs of `Step.macos_runs`. A failed expect is `error.Failed`
/// with its reason in REASON; a verb the runner does not read is `error.BadStep`.
/// The counts of `expect-workers`, in the order of `boink_engine_test_workers`.
const WORKER_COUNTS = [10][]const u8{ "limit", "live", "running", "queued", "started", "answered", "lost", "stopped", "timed-out", "dropped" };

/// `await-work`: deliver worker answers, one entry each, until no job is in flight (at
/// most 30 s of real time for each answer).
fn envText(name: [*:0]const u8) []const u8 {
    return std.mem.span(std.c.getenv(name) orelse "");
}

// The parts of `host-parts`.
fn partAudioOpen() callconv(.c) void {
    put("host: audio opens\n");
}
fn partRumble(pad: u32, device: u64, low: f32, high: f32, ms: u32) callconv(.c) void {
    print("host: rumble pad {d} device {d} {d} {d} {d} ms\n", .{ pad, device, low, high, ms });
}
/// `$BOINK_MEDIA_LIB`: the Android sink has no libboink_media, and the app does not load it as on macOS.
fn mediaTable() @FieldType(host_parts.Parts, "media_api") {
    const path = std.c.getenv("BOINK_MEDIA_LIB") orelse return null;
    const lib = std.c.dlopen(path, .{ .NOW = true }) orelse return null;
    return @ptrCast(@alignCast(std.c.dlsym(lib, "boink_media_api") orelse return null));
}
fn partSocket(id: u32, what: u32, value: u64, ptr: ?[*]const u8, len: usize) callconv(.c) void {
    const names = [_][]const u8{ "", "open", "text", "binary", "close", "drop" };
    const body = if (ptr) |p| p[0..len] else "";
    print("host: socket {d} {s} {d} ", .{ id, names[what], value });
    if (len > 200) print("({d} bytes)", .{len}) else quoted(body);
    put("\n");
}
fn partFocus(action: u32) callconv(.c) void {
    print("host: focus {d}\n", .{action});
}

fn tapePlay(s: *Sink, turns: u64) Bad!void {
    s.resetCounts();
    var done: u64 = 0;
    var still: u32 = 0;
    while (still < 100) {
        const now = boink_engine_test_tape_step();
        s.sync();
        still = if (now == done) still + 1 else 0;
        done = now;
        if (still == 0) continue;
        // An answer of this host, or its time.
        if (boink_engine_test_work_wait(100) == 1) {
            boink_engine_work_done();
            s.sync();
        }
        try advance(s, 16);
    }
    var n: usize = 0;
    const why = boink_engine_test_tape_why(turns, &n);
    if (n > 0) return failf("{s}", .{why[0..n]});
}

fn awaitWork(s: *Sink) Bad!void {
    var turns: u32 = 0;
    while (true) : (turns += 1) {
        if (turns == 10_000) return failf("more than 10000 worker answers in one await-work", .{});
        switch (boink_engine_test_work_wait(30_000)) {
            0 => return,
            1 => {},
            else => return failf("a worker job is still in flight after 30 s", .{}),
        }
        boink_engine_work_done();
        s.calls += boink_engine_test_calls();
        s.sync();
    }
}

fn specStep(s: *Sink, w: []const []const u8) Bad!void {
    try specAct(s, w);
    try resumeQuit(s);
}

fn specAct(s: *Sink, w: []const []const u8) Bad!void {
    const verb = w[0];
    const eq = std.mem.eql;
    const rest = w[1..];
    if (eq(u8, verb, "advance")) {
        if (rest.len != 1) return error.BadStep;
        s.resetCounts();
        return advance(s, @intCast(try num(rest[0])));
    }
    if (eq(u8, verb, "stub-http")) {
        // `stub-http "LABEL" "URL" STATUS "BODY" ["NAME" "VALUE"]...`
        if (rest.len < 4 or (rest.len - 4) % 2 != 0) return error.BadStep;
        for ([_]usize{ 0, 1, 3 }) |k| if (!isQuoted(rest[k])) return error.BadStep;
        var head: std.ArrayList(u8) = .empty;
        defer head.deinit(gpa);
        var k: usize = 4;
        while (k < rest.len) : (k += 2) {
            if (!isQuoted(rest[k]) or !isQuoted(rest[k + 1])) return error.BadStep;
            head.print(gpa, "{s}\t{s}\n", .{ rest[k][1..], rest[k + 1][1..] }) catch oom();
        }
        const l, const u, const b = .{ rest[0][1..], rest[1][1..], rest[3][1..] };
        boink_engine_test_stub_http(l.ptr, l.len, u.ptr, u.len, @intCast(try num(rest[2])), head.items.ptr, head.items.len, b.ptr, b.len);
        return;
    }
    if (eq(u8, verb, "stub-http-reject")) {
        // `stub-http-reject "LABEL" network|timeout "DETAIL"`
        if (rest.len != 3 or !isQuoted(rest[0]) or !isQuoted(rest[2])) return error.BadStep;
        const kind: u32 = if (eq(u8, rest[1], "network")) 1 else if (eq(u8, rest[1], "timeout")) 2 else return error.BadStep;
        const l, const d = .{ rest[0][1..], rest[2][1..] };
        boink_engine_test_stub_reject(l.ptr, l.len, kind, d.ptr, d.len);
        return;
    }
    if (eq(u8, verb, "run-effect")) {
        if (rest.len != 1) return error.BadStep;
        s.resetCounts();
        var n: usize = 0;
        const why = boink_engine_test_run_effect(try num(rest[0]), &n)[0..n];
        s.calls += boink_engine_test_calls();
        s.sync();
        if (why.len != 0) return failf("{s}", .{why});
        return;
    }
    if (eq(u8, verb, "expect-pending-effects")) {
        if (rest.len != 1) return error.BadStep;
        return expectNum("pending effects", boink_engine_test_pending_effects(), try num(rest[0]));
    }
    if (eq(u8, verb, "worker-pool")) {
        // Workers (M18): at most N threads, before the first job.
        if (rest.len != 1) return error.BadStep;
        boink_engine_test_worker_pool(@intCast(try num(rest[0])));
        return;
    }
    if (eq(u8, verb, "await-work")) {
        if (rest.len != 0) return error.BadStep;
        s.resetCounts();
        return awaitWork(s);
    }
    if (eq(u8, verb, "expect-workers")) {
        // `expect-workers "NAME" N ...`: upstream's counts.
        if (rest.len == 0 or rest.len % 2 != 0) return error.BadStep;
        var got: [10]u64 = undefined;
        boink_engine_test_workers(&got);
        var k: usize = 0;
        while (k < rest.len) : (k += 2) {
            const name = try text1(rest, k);
            const want = try num(rest[k + 1]);
            const idx = for (WORKER_COUNTS, 0..) |n, i| {
                if (eq(u8, n, name)) break i;
            } else return error.BadStep;
            if (got[idx] != want) {
                var buf: [400]u8 = undefined;
                var at: usize = 0;
                for (WORKER_COUNTS, got) |n, g| at += (std.fmt.bufPrint(buf[at..], " {s} {d}", .{ n, g }) catch break).len;
                return failf("{s}: got {d} (workers:{s})", .{ name, got[idx], buf[0..at] });
            }
        }
        return;
    }
    if (eq(u8, verb, "reload")) {
        // A fresh start with the same store (upstream `reload`): the engine again, its picked
        // files, timers and tasks gone; the fake clock goes on.
        if (rest.len != 0) return error.BadStep;
        boink_engine_ops_clear();
        boink_engine_deinit();
        const now = s.now;
        s.* = Sink.init();
        s.now = now;
        s.anim_on = true;
        boink_engine_test_http_sim(1);
        boink_engine_start(SPEC_FLAGS.ptr, SPEC_FLAGS.len, if (NOCHECK) 0 else 1);
        s.calls += boink_engine_test_calls();
        s.sync();
        try focusFirst(s);
        try openWindows(s);
        return;
    }
    if (eq(u8, verb, "expect-storage") or eq(u8, verb, "expect-no-storage")) {
        const want_value = eq(u8, verb, "expect-storage");
        if (rest.len != @as(usize, if (want_value) 2 else 1)) return error.BadStep;
        const k = try text1(rest, 0);
        var n: usize = 0;
        const got = boink_engine_test_storage_get(k.ptr, k.len, &n);
        if (!want_value) {
            if (got) |g| return failf("\"{s}\" is \"{s}\"", .{ k, g[0..n] });
            return;
        }
        const g = got orelse return failf("no \"{s}\" in storage", .{k});
        if (!std.mem.eql(u8, g[0..n], try text1(rest, 1))) return failf("\"{s}\" is \"{s}\"", .{ k, g[0..n] });
        return;
    }
    if (eq(u8, verb, "expect-saved")) {
        if (rest.len != 2) return error.BadStep;
        const name = try text1(rest, 0);
        var n: usize = 0;
        const g = boink_engine_test_saved(name.ptr, name.len, &n) orelse return failf("no save to \"{s}\"", .{name});
        if (!std.mem.eql(u8, g[0..n], try text1(rest, 1))) return failf("\"{s}\" has \"{s}\"", .{ name, g[0..n] });
        return;
    }
    if (eq(u8, verb, "host-answer")) {
        // `host-answer "NAME" "TEXT" [:status N] [:hold]` (spec_host.zig).
        if (rest.len < 2) return error.BadStep;
        var answer = spec_host.Answer{ .status = 200, .text = try text1(rest, 1), .hold = false };
        var k: usize = 2;
        while (k < rest.len) : (k += 1) {
            if (eq(u8, rest[k], ":hold")) {
                answer.hold = true;
            } else if (eq(u8, rest[k], ":status") and k + 1 < rest.len) {
                k += 1;
                answer.status = std.math.cast(u16, try num(rest[k])) orelse return error.BadStep;
            } else return error.BadStep;
        }
        spec_host.stage(try text1(rest, 0), answer);
        return;
    }
    if (eq(u8, verb, "host-event")) {
        if (rest.len != 2) return error.BadStep;
        return hostEvent(s, try text1(rest, 0), try text1(rest, 1));
    }
    if (eq(u8, verb, "expect-host")) {
        if (rest.len > 1) return error.BadStep;
        if (rest.len == 0) {
            if (spec_host.unexpected()) |r| return failf("the host has the request {s}", .{r});
            return;
        }
        const want = try text1(rest, 0);
        if (spec_host.expect(want)) return;
        const got = spec_host.unexpected() orelse return failf("no request \"{s}\": the log is empty", .{want});
        return failf("no request \"{s}\"; the oldest one is {s}", .{ want, got });
    }
    if (eq(u8, verb, "host")) {
        // `host "sim"`: no record mode here (tasks run from their start); `host "expect" "running" "N"`.
        if (rest.len == 1 and eq(u8, try text1(rest, 0), "sim")) return;
        if (try selectionStep(s, rest)) return;
        if (try selectRowsStep(s, rest)) return;
        if (try dragRowStep(s, rest)) return;
        if (rest.len == 3 and eq(u8, try text1(rest, 0), "expect") and eq(u8, try text1(rest, 1), "running")) {
            const want = std.fmt.parseInt(u64, try text1(rest, 2), 10) catch return error.BadStep;
            return expectNum("running tasks", boink_engine_test_tasks(), want);
        }
        // `host "expect" "fork-copies" "N"`, `"job-copies"`: lists the job glue copied (F8);
        // `"job-heaps"`, `"job-heap-bytes"`: the heaps of jobs and services (SV28).
        if (rest.len == 3 and eq(u8, try text1(rest, 0), "expect")) {
            const what = try text1(rest, 1);
            const names = [_][]const u8{ "fork-copies", "job-copies", "job-heaps", "job-heap-bytes" };
            const which: u32 = for (names, 0..) |n, i| {
                if (eq(u8, what, n)) break @intCast(i);
            } else return error.BadStep;
            const want = std.fmt.parseInt(u64, try text1(rest, 2), 10) catch return error.BadStep;
            return expectNum(what, boink_engine_test_copies(which), want);
        }
        return error.BadStep;
    }
    if (eq(u8, verb, "expect-law")) {
        if (rest.len != 0) return error.BadStep;
        if (VIOLATIONS != 0) return failf("{d} convention reports", .{VIOLATIONS});
        return;
    }
    if (eq(u8, verb, "dump")) {
        if (rest.len != 0) return error.BadStep;
        const before = OUT.items.len;
        s.dump();
        _ = std.c.write(2, OUT.items[before..].ptr, OUT.items.len - before);
        OUT.shrinkRetainingCapacity(before);
        return;
    }
    if (eq(u8, verb, "expect-calls") or eq(u8, verb, "expect-writes") or eq(u8, verb, "expect-blocks") or eq(u8, verb, "expect-subs")) {
        if (rest.len != 1) return error.BadStep;
        const want = try num(rest[0]);
        if (eq(u8, verb, "expect-calls")) return expectNum("calls", s.calls, want);
        if (eq(u8, verb, "expect-writes")) return expectNum("writes", writes(s), want);
        if (eq(u8, verb, "expect-blocks")) return expectNum("blocks", boink_engine_live_blocks(), want);
        return expectNum("subs", s.subs, want);
    }
    if (eq(u8, verb, "expect-document-title")) {
        // `expect-document-title "T"`: the main window's title (`windowTitle`).
        if (rest.len != 1 or !isQuoted(rest[0])) return error.BadStep;
        const got = s.windowTitle();
        if (!eq(u8, got, rest[0][1..])) return failf("the title is \"{s}\"", .{got});
        return;
    }
    if (eq(u8, verb, "expect-appkit")) {
        // `expect-appkit COUNTER MIN MAX` (step M17). This host has no AppKit: it counts the
        // records (`ops`, `handler`) and passes the counters of views, constraints and the
        // table (the Mac runner checks those).
        if (rest.len != 3) return error.BadStep;
        const lo = try num(rest[1]);
        const hi = try num(rest[2]);
        const counter = rest[0];
        const appkit_only = [_][]const u8{ "makeView", "constraints", "stringValue", "swapViewFlipped" };
        for (appkit_only) |name| if (eq(u8, counter, name)) return;
        const got: u64 = if (std.meta.stringToEnum(AK, counter)) |k| s.ak[@backingInt(k)] else if (eq(u8, counter, "ops")) writes(s) else if (eq(u8, counter, "handler")) s.counts[ops.HANDLER] else return error.BadStep;
        errPrint("boink-macos: appkit {s} {d}\n", .{ counter, got });
        if (got < lo or got > hi) return failf("{s}: got {d}", .{ counter, got });
        return;
    }
    if (eq(u8, verb, "expect-leaving")) {
        if (rest.len != 1) return error.BadStep;
        return expectNum("leaving", s.leaving.items.len, try num(rest[0]));
    }
    if (eq(u8, verb, "screenshot")) {
        // The Swift host writes a PNG for a person to look at; here there is nothing to draw.
        if (rest.len != 1 or !isQuoted(rest[0])) return error.BadStep;
        return;
    }
    if (eq(u8, verb, "frame")) {
        if (rest.len != 1) return error.BadStep;
        s.resetCounts();
        s.frame(try num(rest[0]));
        return;
    }
    if (eq(u8, verb, "step-source")) {
        if (rest.len != 2) return error.BadStep;
        const name = try text1(rest, 0);
        const steps = s.sources.steps(name) orelse return failf("{s} is not a synthetic source; they are synthetic.level, synthetic.wave", .{name});
        steps.* += @intCast(try num(rest[1]));
        return;
    }
    if (eq(u8, verb, "expect-surfaces")) {
        if (rest.len != 3) return error.BadStep;
        var list: std.ArrayList(u32) = .empty;
        defer list.deinit(gpa);
        s.surfaces(0, &list);
        var ticking: u64 = 0;
        for (list.items) |h| ticking += @intFromBool(Sink.displayPaced(s.node(h)));
        const want = [3]u64{ try num(rest[0]), try num(rest[1]), try num(rest[2]) };
        if (list.items.len != want[0] or ticking != want[1] or s.frame_ms != want[2])
            return failf("got shown {d} ticking {d} time {d}", .{ list.items.len, ticking, s.frame_ms });
        return;
    }
    if (eq(u8, verb, "ime")) return imeStep(s, rest);
    if (eq(u8, verb, "scheme")) {
        // `scheme dark|light`: the system appearance changes; each `media` subscription is told.
        if (rest.len != 1 or !(eq(u8, rest[0], "dark") or eq(u8, rest[0], "light"))) return error.BadStep;
        s.resetCounts();
        s.dark = eq(u8, rest[0], "dark");
        s.reportMedia();
        return;
    }
    if (eq(u8, verb, "motion")) {
        if (rest.len != 1) return error.BadStep;
        s.reduced = if (eq(u8, rest[0], "reduce")) true else if (eq(u8, rest[0], "no-preference")) false else return error.BadStep;
        s.loopsReduced();
        return;
    }
    // The close guard and the quit (MS-L1): `close-window` (the main window) and its outcome
    // `expect-held`, `quit`, `answer-question "TITLE"` and `expect-quit STATE`.
    if (eq(u8, verb, "close-window")) {
        if (rest.len != 0) return error.BadStep;
        s.resetCounts();
        return closeWindow(s, mainWindow(s));
    }
    if (eq(u8, verb, "expect-held")) {
        if (rest.len != 1) return error.BadStep;
        const want = try text1(rest, 0);
        const got = if (s.close_held) "close" else "none";
        if (!eq(u8, got, want)) return failf("the outcome is \"{s}\"", .{got});
        return;
    }
    if (eq(u8, verb, "quit")) {
        if (rest.len != 0) return error.BadStep;
        s.resetCounts();
        return startQuit(s);
    }
    if (eq(u8, verb, "answer-question")) {
        if (rest.len != 1) return error.BadStep;
        s.resetCounts();
        return answerQuestion(s, try text1(rest, 0));
    }
    if (eq(u8, verb, "expect-quit")) {
        if (rest.len != 1) return error.BadStep;
        const want = std.meta.stringToEnum(QuitState, rest[0]) orelse return error.BadStep;
        if (s.quit != want) return failf("the quit is {s}", .{@tagName(s.quit)});
        return;
    }
    if (eq(u8, verb, "reopen")) {
        if (rest.len != 0) return error.BadStep;
        if (s.quit == .done) return failf("the app has ended", .{});
        s.resetCounts();
        return reopen(s);
    }
    if (eq(u8, verb, "expect-running")) {
        if (rest.len != 0) return error.BadStep;
        return expectRunning(s);
    }
    // Menus (MS-M2): `menu "TITLE"... "ITEM"` chooses an item of the menu bar;
    // `expect-menu-item STATE "TITLE"... "ITEM"` reads one.
    if (eq(u8, verb, "menu")) {
        var buf: [16][]const u8 = undefined;
        const path = try quotedPath(rest, 2, &buf);
        s.resetCounts();
        return chooseInBar(s, path);
    }
    if (eq(u8, verb, "status-item")) {
        if (rest.len < 1 or !isQuoted(rest[0])) return error.BadStep;
        var buf: [16][]const u8 = undefined;
        const path = try quotedPath(rest[1..], 0, &buf);
        s.resetCounts();
        return chooseInStatusItem(s, rest[0][1..], path);
    }
    if (eq(u8, verb, "expect-menu-item")) {
        if (rest.len < 1) return error.BadStep;
        var buf: [16][]const u8 = undefined;
        return expectMenuItem(s, rest[0], try quotedPath(rest[1..], 2, &buf));
    }
    if (eq(u8, verb, "press")) {
        // A chord at the focus (C4): `press focused "Meta+n"`. The locator form is not read.
        if (rest.len != 2 or !eq(u8, rest[0], "focused") or !isQuoted(rest[1])) return error.BadStep;
        s.resetCounts();
        var buf: [64]u8 = undefined;
        const word = chordWord(rest[1][1..], &buf) orelse return failf("\"{s}\" is not a shortcut of Mac.Key", .{rest[1][1..]});
        return hearKey(s, word);
    }
    // The router's history (RT6, `nav.zig`): `navigate` is a push of the host's own (a deep link
    // while the app runs), `back` and `forward` the host's Back and Forward (Cmd+[ and Cmd+], the
    // Go menu); past either end the history stays. The app hears each on its `boink.nav` port.
    if (eq(u8, verb, "navigate") or eq(u8, verb, "back") or eq(u8, verb, "forward")) {
        const push = eq(u8, verb, "navigate");
        if (rest.len != @as(usize, if (push) 1 else 0) or (push and !isQuoted(rest[0]))) return error.BadStep;
        s.resetCounts();
        if (s.mutant_route) return;
        if (push) {
            const url = rest[0][1..];
            boink_engine_nav_push(url.ptr, url.len);
        } else {
            _ = boink_engine_nav_go(if (eq(u8, verb, "back")) -1 else 1);
        }
        s.calls += boink_engine_test_calls();
        s.sync();
        return afterTurn(s);
    }
    // What a system Back does now (`boink_engine_nav_back`): 0 the app leaves, 1 free, 2 held by a leave guard.
    if (eq(u8, verb, "expect-back")) {
        if (rest.len != 1) return error.BadStep;
        const want = std.fmt.parseInt(u32, rest[0], 10) catch return error.BadStep;
        const got = boink_engine_nav_back();
        if (got != want) return failf("system Back is {d}, not {d}", .{ got, want });
        return;
    }
    if (eq(u8, verb, "expect-current-location")) {
        if (rest.len != 1 or !isQuoted(rest[0])) return error.BadStep;
        var n: usize = 0;
        const got = boink_engine_nav_url(&n)[0..n];
        if (!eq(u8, got, rest[0][1..])) return failf("the location is \"{s}\", not \"{s}\"", .{ got, rest[0][1..] });
        return;
    }
    const lr = try specLoc(rest);
    const l = lr.loc;
    const args = rest[lr.used..];
    if (try lostTextStep(s, verb, l, args)) return;
    // Checks that need no single element.
    if (eq(u8, verb, "expect-absent")) {
        if (args.len != 0) return error.BadStep;
        const n = try specCount(s, l);
        if (n != 0) return failf("{d} found", .{n});
        return;
    }
    if (eq(u8, verb, "expect-count")) {
        if (args.len != 1) return error.BadStep;
        return expectNum("count", try specCount(s, l), try num(args[0]));
    }
    const h = try specOne(s, l);
    const n = s.node(h);
    if (eq(u8, verb, "expect-visible")) {
        if (args.len != 0) return error.BadStep;
        return;
    } else if (eq(u8, verb, "expect-text")) {
        if (args.len != 1) return error.BadStep;
        return expectStr(s.textOf(h), try text1(args, 0));
    } else if (eq(u8, verb, "expect-value")) {
        if (args.len != 1) return error.BadStep;
        // A composing field shows its text from before with the preedit at the caret.
        if (liveComposition(s)) |c| if (c.field[0] == h) {
            const shown = c.shown();
            defer gpa.free(shown);
            return expectStr(shown, try text1(args, 0));
        };
        if (liveEdit(s)) |e| if (e.field[0] == h and isEditableText(s, h)) return expectStr(e.text.items, try text1(args, 0));
        if (eq(u8, n.name, "token-field")) {
            // The tokens, as a list in words.
            const joined = std.mem.replaceOwned(u8, gpa, Sink.attrOf(n, "value") orelse "", "\n", ", ") catch oom();
            defer gpa.free(joined);
            return expectStr(joined, try text1(args, 0));
        }
        return expectStr(Sink.attrOf(n, "value") orelse s.textOf(h), try text1(args, 0));
    } else if (eq(u8, verb, "expect-attr")) {
        if (args.len != 2) return error.BadStep;
        const got = Sink.attrOf(n, try text1(args, 0)) orelse return failf("no attribute \"{s}\"", .{args[0][1..]});
        return expectStr(got, try text1(args, 1));
    } else if (eq(u8, verb, "expect-no-attr")) {
        if (args.len != 1) return error.BadStep;
        if (Sink.attrOf(n, try text1(args, 0))) |v| return failf("attribute \"{s}\" is \"{s}\"", .{ args[0][1..], v });
        return;
    } else if (eq(u8, verb, "expect-rows")) {
        // The rows of a list (C3): its gaps' `rows` and its `row` children (`numberOfRows`).
        if (args.len != 1) return error.BadStep;
        return expectNum("rows", listRows(s, h), try num(args[0]));
    } else if (eq(u8, verb, "expect-views")) {
        // A list's views: this host has no table, so the mounted rows count, at most LIST_SIGHT.
        if (args.len != 2) return error.BadStep;
        var mounted: u64 = 0;
        for (n.kids.items) |k| {
            if (s.node(k).kind == ops.PROTO_ELEMENT and std.mem.eql(u8, s.node(k).name, "row")) mounted += 1;
        }
        const got = @min(mounted, LIST_SIGHT);
        if (got < try num(args[0]) or got > try num(args[1])) return failf("views: got {d}", .{got});
        return;
    } else if (eq(u8, verb, "expect-scene")) {
        if (args.len != 1) return error.BadStep;
        if (!std.mem.eql(u8, n.name, "surface")) return failf("{s} is not a surface", .{n.name});
        return expectStr(s.lastFrame(h), try text1(args, 0));
    } else if (eq(u8, verb, "expect-anim")) {
        if (args.len != 1) return error.BadStep;
        return expectAnim(s.animValues(h), try text1(args, 0));
    } else if (eq(u8, verb, "expect-focused")) {
        if (args.len != 0) return error.BadStep;
        if (!hasFocus(s, h)) return failf("it does not have the focus", .{});
        return;
    } else if (eq(u8, verb, "expect-checked") or eq(u8, verb, "expect-disabled")) {
        if (args.len != 1) return error.BadStep;
        const want = if (eq(u8, args[0], "true")) true else if (eq(u8, args[0], "false")) false else return error.BadStep;
        const got = if (eq(u8, verb, "expect-checked")) checked(n) else if (Sink.attrOf(n, "enabled")) |e| eq(u8, e, "false") else false;
        if (got != want) return failf("got {s}", .{if (got) "true" else "false"});
        return;
    }
    // Actions: one event at the element.
    try checkNotBlocked(s, h);
    s.resetCounts();
    if (eq(u8, verb, "click")) {
        // A click on a table row selects it (MC-S19: Shift and Command too); any other element
        // gets the pointer's click (EV7).
        if (eq(u8, n.name, "row")) return rowClick(s, h, try parsePtr(args));
        if (eq(u8, n.name, "column")) return sortClick(s, h);
        if (isEditableText(s, h)) {
            _ = try beginEdit(s, h);
            return;
        }
        return ptrClick(s, h, try parsePtr(args));
    } else if (eq(u8, verb, "dblclick")) {
        // A double click on a table row (MC-S19): the click selects it, the table's
        // `doubleAction` activates it.
        if (args.len != 0) return error.BadStep;
        if (!eq(u8, n.name, "row") or n.parent == NONE or s.tables.get(n.parent) == null) return failf("the macOS runner double clicks a list row only, not {s}", .{n.name});
        const row: [2]u32 = .{ h, n.gen };
        try rowClick(s, h, .{});
        if (!alive(s, row) or s.route(h, "activate") == null) return failf("no activate handler on the row", .{});
        return send(s, h, "activate", "");
    } else if (eq(u8, verb, "context-click")) {
        var o = try parsePtr(args);
        o.button = 3;
        return ptrClick(s, h, o);
    } else if (eq(u8, verb, "context-menu") or eq(u8, verb, "menu-button")) {
        // MS-M2: `context-menu LOC "ITEM"...`, `menu-button LOC "ITEM"...`.
        var buf: [16][]const u8 = undefined;
        const path = try quotedPath(args, 1, &buf);
        return if (eq(u8, verb, "menu-button")) chooseInMenuButton(s, h, path) else chooseInContextMenu(s, h, path);
    } else if (eq(u8, verb, "pointer-down")) {
        _ = try ptrDown(s, h, try parsePtr(args));
        return;
    } else if (eq(u8, verb, "pointer-up")) {
        _ = try ptrUp(s, h, try parsePtr(args));
        return;
    } else if (eq(u8, verb, "pointer-cancel")) {
        _ = try ptrCancel(s, h, try parsePtr(args));
        return;
    } else if (eq(u8, verb, "wheel")) {
        if (args.len < 1) return error.BadStep;
        const dy = std.fmt.parseInt(i64, args[0], 10) catch return error.BadStep;
        _ = try ptrWheel(s, h, dy, try parsePtr(args[1..]));
        return;
    } else if (eq(u8, verb, "scroll")) {
        // The rows in sight of a lazy list: "FIRST COUNT" (A5).
        if (args.len != 2) return error.BadStep;
        const first = try num(args[0]);
        const rows = try num(args[1]);
        // A lazy list (WN): this host has no layout, so the places mounted are `[first, first + count)`.
        if (s.tables.get(h)) |t| if (t.lazy != null) {
            s.rangeLazy(h, @intCast(first), @intCast(first + rows));
            try afterTurn(s);
            return;
        };
        // A list that is not lazy has no window to move.
        return error.BadStep;
    } else if (eq(u8, verb, "submit")) {
        if (args.len != 0) return error.BadStep;
        return send(s, h, "submit", "");
    } else if (eq(u8, verb, "fill")) {
        if (args.len != 1) return error.BadStep;
        if (try fillEdit(s, h, try text1(args, 0))) return;
        return send(s, h, if (isPicker(n.name)) "change" else "input", try text1(args, 0));
    } else if (eq(u8, verb, "select-option")) {
        if (args.len != 1) return error.BadStep;
        const picked = try text1(args, 0);
        // A combo box's pick is its text too (the Swift host's `comboBoxSelectionDidChange`).
        if (eq(u8, n.name, "combo-box")) {
            if (s.route(h, "input") != null) try send(s, h, "input", picked);
            if (s.route(h, "change") == null) return;
        }
        return send(s, h, "change", picked);
    } else if (eq(u8, verb, "slide")) {
        // The slider takes the value inside its range and on its `step`, as the Swift host's
        // `onScale` does, and sends `input`.
        if (args.len != 1) return error.BadStep;
        const lo = std.fmt.parseFloat(f64, Sink.attrOf(n, "min") orelse "0") catch 0;
        const hi = std.fmt.parseFloat(f64, Sink.attrOf(n, "max") orelse "100") catch 100;
        var v = std.fmt.parseFloat(f64, args[0]) catch return error.BadStep;
        const by = std.fmt.parseFloat(f64, Sink.attrOf(n, "step") orelse "0") catch 0;
        if (by > 0) v = lo + @round((v - lo) / by) * by;
        var buf: [32]u8 = undefined;
        const text = std.fmt.bufPrint(&buf, "{d}", .{@as(i64, @intFromFloat(@round(@min(@max(v, lo), hi))))}) catch return error.BadStep;
        return send(s, h, "input", text);
    } else if (eq(u8, verb, "pointer-move")) {
        // The pointer is at the element: the hover chain changes (Hover.swift `hover`).
        _ = try ptrMove(s, h, try parsePtr(args));
        return;
    } else if (eq(u8, verb, "focus")) {
        // The element becomes the window's first responder; one that takes no focus keeps it
        // where it was, as `makeFirstResponder` refuses it.
        if (args.len != 0) return error.BadStep;
        if (!takesFocus(n) or hasFocus(s, h)) return;
        return moveFocus(s, h);
    } else if (eq(u8, verb, "blur")) {
        // The element leaves the focus to the window (`makeFirstResponder(nil)`) when it has it.
        if (args.len != 0) return error.BadStep;
        if (!hasFocus(s, h)) return;
        return moveFocus(s, NONE);
    } else if (eq(u8, verb, "check") or eq(u8, verb, "uncheck")) {
        if (args.len != 0) return error.BadStep;
        const want = eq(u8, verb, "check");
        if (checked(n) == want) return;
        return send(s, h, "change", if (want) "true" else "false");
    } else if (eq(u8, verb, "files") or eq(u8, verb, "drop")) {
        return pick(s, h, eq(u8, verb, "drop"), args);
    }
    return error.BadStep;
}

/// `files LOC NAME...` (a file button) and `drop LOC NAME...` (a drop zone): the setup's files
/// get handles in the engine (`boink_engine_test_file_add`; past 64 live they are refused)
/// and the element gets its `files` event: the refused count, then `ID\tSIZE\tMIME\tNAME`
/// lines (as the Swift host's open panel and drop give it). On a button with `folder` the
/// NAME is a setup folder.
fn pick(s: *Sink, h: u32, dropped: bool, names: []const []const u8) Bad!void {
    if (names.len == 0) return error.BadStep;
    const want = if (dropped) "drop-zone" else "file-button";
    if (!std.mem.eql(u8, s.node(h).name, want)) return failf("{s} needs a {s}, got {s}", .{ if (dropped) "drop" else "files", want, s.node(h).name });
    var lines: std.ArrayList(u8) = .empty;
    defer lines.deinit(gpa);
    const folder = std.mem.eql(u8, Sink.attrOf(s.node(h), "folder") orelse "", "true");
    var refused: usize = 0;
    for (names) |w| {
        if (!isQuoted(w)) return error.BadStep;
        const f: SetupFile = if (folder) .{ .name = w[1..], .mime = "inode/directory", .text = "" } else for (SETUP_FILES.items) |x| {
            if (std.mem.eql(u8, x.name, w[1..])) break x;
        } else return failf("no file \"{s}\" in the setup", .{w[1..]});
        const id = boink_engine_test_file_add(f.name.ptr, f.name.len, f.mime.ptr, f.mime.len, f.text.ptr, f.text.len);
        if (id == 0) {
            refused += 1;
            continue;
        }
        lines.print(gpa, "\n{d}\t{d}\t{s}\t{s}", .{ id, f.text.len, f.mime, f.name }) catch oom();
    }
    var payload: std.ArrayList(u8) = .empty;
    defer payload.deinit(gpa);
    payload.print(gpa, "{d}{s}", .{ refused, lines.items }) catch oom();
    return send(s, h, "files", payload.items);
}

/// The setup file `name`.
fn setupFile(name: []const u8) ?SetupFile {
    for (SETUP_FILES.items) |x| if (std.mem.eql(u8, x.name, name)) return x;
    return null;
}

/// Give the setup files `names` handles, and write the refused count, then
/// `ID\tSIZE\tMIME\tNAME` lines (core `Ctx.picked`) to `out`. `refused` counts those
/// refused before.
fn fileLines(out: *std.ArrayList(u8), names: []const []const u8, refused: usize) void {
    var lines: std.ArrayList(u8) = .empty;
    defer lines.deinit(gpa);
    var total_refused = refused;
    for (names) |name| {
        const f = setupFile(name) orelse unreachable;
        const id = boink_engine_test_file_add(f.name.ptr, f.name.len, f.mime.ptr, f.mime.len, f.text.ptr, f.text.len);
        if (id == 0) {
            total_refused += 1;
            continue;
        }
        lines.print(gpa, "\n{d}\t{d}\t{s}\t{s}", .{ id, f.text.len, f.mime, f.name }) catch oom();
    }
    out.print(gpa, "{d}{s}", .{ total_refused, lines.items }) catch oom();
}

/// The names of `data`, tab-separated, each a file of the setup.
fn setupNames(data: []const u8) Bad![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, data, '\t');
    while (it.next()) |name| {
        if (setupFile(name) == null) return failf("no file \"{s}\" in the setup", .{name});
        names.append(gpa, name) catch oom();
    }
    return names.toOwnedSlice(gpa) catch oom();
}

/// `host-event "paste-text" "TEXT"` (`"paste-text N"`: TEXT N times) and `host-event
/// "paste-files" "NAME\tNAME"`: the user pastes where no text field takes it. The newest
/// `paste` subscription gets it.
fn pasteEvent(s: *Sink, what: []const u8, times: ?[]const u8, data: []const u8) Bad!void {
    var payload: std.ArrayList(u8) = .empty;
    defer payload.deinit(gpa);
    if (std.mem.eql(u8, what, "paste-text")) {
        const n = if (times) |t| std.fmt.parseInt(usize, t, 10) catch return error.BadStep else 1;
        if (data.len * n > MAX_PASTE_BYTES) {
            payload.appendSlice(gpa, "too-large") catch oom();
        } else {
            payload.appendSlice(gpa, "text\n") catch oom();
            for (0..n) |_| payload.appendSlice(gpa, data) catch oom();
        }
    }
    const names = if (std.mem.eql(u8, what, "paste-files")) try setupNames(data) else &.{};
    defer gpa.free(names);
    s.resetCounts();
    // A paste that nothing listens to is lost: no handles.
    const sub = s.paste_subs.getLastOrNull() orelse return;
    if (names.len > 0) {
        payload.appendSlice(gpa, "files\n") catch oom();
        fileLines(&payload, names, 0);
    }
    if (boink_engine_fire(sub.block, sub.index, payload.items.ptr, payload.items.len) == 0) return;
    s.calls += boink_engine_test_calls();
    s.sync();
}

/// `host-event "open-files" "NAME\tNAME"`: Finder or the Dock opens files with the app.
fn openEvent(s: *Sink, data: []const u8) Bad!void {
    const names = try setupNames(data);
    defer gpa.free(names);
    for (names) |name| {
        if (s.kept_opens.items.len == MAX_KEPT_OPENS) {
            s.refused_opens += 1;
            continue;
        }
        s.kept_opens.append(gpa, gpa.dupe(u8, name) catch oom()) catch oom();
    }
    s.resetCounts();
    s.deliverOpens();
    // As App.swift `openFiles`: with no window in sight and no `open` subscription, `reopen`
    // lets the app mount one.
    if (s.open_subs.items.len == 0 and !hasWindowInSight(s)) reopen(s);
}

/// The events a host can send (`host-event`). A NAME may carry a channel after a space.
const HOST_EVENTS = [_][]const u8{ "paste-text", "paste-files", "open-files", "notification-click", "notification-permission", "region", "media", "drag-out", "quit" };

/// `host-event "NAME" "DATA"`: the outside world acts. The service of an event adds what
/// its subscriptions hear; with none, the event changes nothing.
fn hostEvent(s: *Sink, name: []const u8, data: []const u8) Bad!void {
    var parts = std.mem.splitScalar(u8, name, ' ');
    const head = parts.first();
    for (HOST_EVENTS) |known| {
        if (std.mem.eql(u8, head, known)) break;
    } else return failf("the test host has no event \"{s}\"", .{head});
    if (std.mem.eql(u8, head, "paste-text") or std.mem.eql(u8, head, "paste-files")) return pasteEvent(s, head, parts.next(), data);
    if (std.mem.eql(u8, head, "open-files")) return openEvent(s, data);
    if (std.mem.eql(u8, head, "drag-out")) return dragOutEvent(s, parts.next(), data);
    if (std.mem.eql(u8, head, "media")) return mediaEvent(s, data);
    if (std.mem.eql(u8, head, "region")) return regionEvent(s, data);
    if (std.mem.eql(u8, head, "notification-click")) return clickEvent(s, data);
    if (std.mem.eql(u8, head, "notification-permission")) return permissionEvent(s, data);
    if (std.mem.eql(u8, head, "quit")) return startQuit(s);
}

/// `host-event "drag-out" "NAME"`: the user drags the file NAME out of its `<drag-source>` and
/// drops it in another place. With the channel `cancel` (`drag-out cancel`), the drag ends
/// without a drop, so no `dragged` is sent.
fn dragOutEvent(s: *Sink, channel: ?[]const u8, name: []const u8) Bad!void {
    if (channel) |c| if (!std.mem.eql(u8, c, "cancel")) return failf("drag-out has no channel \"{s}\"", .{c});
    const h = dragSourceOf(s, name) orelse return failf("no drag-source holds a file \"{s}\"", .{name});
    const line = std.fmt.allocPrint(gpa, "drag file {s}", .{name}) catch oom();
    defer gpa.free(line);
    spec_host.record(line);
    s.resetCounts();
    if (channel == null and s.route(h, "dragged") != null) return send(s, h, "dragged", "");
}

/// The mounted `<drag-source>` whose `file` handle has the name `name`.
fn dragSourceOf(s: *Sink, name: []const u8) ?u32 {
    for (s.nodes.items, 0..) |slot, h| {
        const n = slot orelse continue;
        if (n.parent == NONE or !std.mem.eql(u8, n.name, "drag-source")) continue;
        const id = std.fmt.parseInt(u64, Sink.attrOf(&n, "file") orelse continue, 10) catch continue;
        const file = engine.store.find(id) orelse continue;
        if (std.mem.eql(u8, file.name, name)) return @intCast(h);
    }
    return null;
}

/// `host-event "region" "ID"`: the user picks another region (engine/svc_region.zig).
fn regionEvent(s: *Sink, id: []const u8) Bad!void {
    s.resetCounts();
    if (!boink_engine_test_region(id.ptr, id.len)) return failf("the test host has no region \"{s}\"", .{id});
    s.reportRegions();
}

/// `host-event "notification-click" "ID"` or `"ID\tACTION"`: the user clicks the
/// notification `ID`, or its action.
fn clickEvent(s: *Sink, data: []const u8) Bad!void {
    if (s.clicks.items.len == MAX_KEPT_CLICKS) return failf("the host keeps at most {d} clicks", .{MAX_KEPT_CLICKS});
    const tab = std.mem.indexOfScalar(u8, data, '\t');
    const id = data[0 .. tab orelse data.len];
    const action = if (tab) |t| data[t + 1 ..] else "";
    const click = std.mem.concat(gpa, u8, &.{ id, "\x00", action }) catch oom();
    s.clicks.append(gpa, click) catch oom();
    s.resetCounts();
    s.deliverClicks();
}

/// `host-event "notification-permission" "granted|denied"`: the user answers the oldest open
/// question of the system.
fn permissionEvent(s: *Sink, data: []const u8) Bad!void {
    const granted = std.mem.eql(u8, data, "granted");
    if (!granted and !std.mem.eql(u8, data, "denied")) return failf("a permission is granted or denied, not \"{s}\"", .{data});
    if (HELD_QUESTIONS.items.len == 0) return failf("no notification question is open", .{});
    s.resetCounts();
    boink_engine_desktop_done(HELD_QUESTIONS.orderedRemove(0), if (granted) 200 else 5, "", 0);
    s.sync();
}

/// The `media` feature that a subscription's argument names (its first line).
fn mediaFeature(text: []const u8) MediaFeature {
    const name = text[0 .. std.mem.indexOfScalar(u8, text, '\n') orelse text.len];
    if (std.mem.eql(u8, name, "prefers-color-scheme")) return .scheme;
    if (std.mem.eql(u8, name, "app-state")) return .app_state;
    return .{ .access = accessFeature(name) orelse std.debug.panic("sink: media feature {s} is not one the test host has", .{name}) };
}

/// The index of an accessibility setting of ACCESS_FEATURES by its name.
fn accessFeature(name: []const u8) ?usize {
    for (ACCESS_FEATURES, 0..) |f, i| {
        if (std.mem.eql(u8, f.name, name)) return i;
    }
    return null;
}

/// The keyword of a `media` feature now.
fn mediaWord(s: *const Sink, feature: MediaFeature) []const u8 {
    return switch (feature) {
        .scheme => if (s.dark) "dark" else "light",
        .app_state => if (s.background) "background" else "active",
        .access => |i| {
            const on = if (i == 0) s.reduced else s.access[i];
            return if (on) ACCESS_FEATURES[i].on else ACCESS_FEATURES[i].off;
        },
    };
}

/// `host-event "media" "FEATURE VALUE"`: a change of a system setting.
fn mediaEvent(s: *Sink, data: []const u8) Bad!void {
    const eq = std.mem.eql;
    s.resetCounts();
    if (eq(u8, data, "prefers-color-scheme dark") or eq(u8, data, "prefers-color-scheme light")) {
        s.dark = std.mem.endsWith(u8, data, "dark");
        s.reportMedia();
        return;
    }
    const space = std.mem.indexOfScalar(u8, data, ' ') orelse return failf("the test host has no media setting \"{s}\"", .{data});
    const feature = accessFeature(data[0..space]) orelse return failf("the test host has no media setting \"{s}\"", .{data});
    const value = data[space + 1 ..];
    const on = if (eq(u8, value, ACCESS_FEATURES[feature].on))
        true
    else if (eq(u8, value, ACCESS_FEATURES[feature].off))
        false
    else
        return failf("the test host has no media setting \"{s}\"", .{data});
    if (feature == 0) {
        s.reduced = on;
        s.loopsReduced();
    } else {
        s.access[feature] = on;
    }
    s.reportMedia();
}

const SetupVerbs = [_][]const u8{ "app", "args", "seed", "initial-location", "file", "folder", "local-storage", "session-storage" };

const SpecStep = struct { text: []const u8, place: []const u8, w: []const []const u8 };

fn isSpec(text: []const u8) bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        return std.mem.startsWith(u8, line, "test ");
    }
    return false;
}

/// Run a spec: the verdict lines of docs/BOINK_SPECS.md 3.4 on stdout. Exit 0 passed, 1 a
/// failed step, 2 a bad file.
fn runSpec(text: []const u8) u8 {
    SPEC = true;
    var name: []const u8 = "";
    var flags: []const u8 = "";
    var route: []const u8 = "";
    var list: std.ArrayList(SpecStep) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var line_no: usize = 0;
    while (lines.next()) |raw| {
        line_no += 1;
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        var cut: usize = 0;
        const w = wordsCut(line, &cut) catch {
            errPrint("bad line {d}\n", .{line_no});
            return 2;
        };
        if (w.len == 0) continue;
        if (std.mem.eql(u8, w[0], "test")) {
            if (w.len != 2 or !isQuoted(w[1]) or name.len != 0) return badLine(line_no);
            name = std.mem.trim(u8, line["test ".len..cut], " \t");
            continue;
        }
        var setup = false;
        for (SetupVerbs) |v| if (std.mem.eql(u8, w[0], v)) {
            setup = true;
        };
        if (setup) {
            if (std.mem.eql(u8, w[0], "args") and w.len == 2 and isQuoted(w[1])) flags = w[1][1..];
            // RT6: the start route is the flags' first line, then the entry index (`--route=` of the
            // Swift host does the same).
            if (std.mem.eql(u8, w[0], "initial-location") and w.len == 2 and isQuoted(w[1])) route = w[1][1..];
            if (std.mem.eql(u8, w[0], "file") and w.len == 4) SETUP_FILES.append(gpa, .{ .name = w[1][1..], .mime = w[2][1..], .text = w[3][1..] }) catch oom();
            if (std.mem.eql(u8, w[0], "folder") and !addFolder(w[1..])) return badLine(line_no);
            if ((std.mem.eql(u8, w[0], "local-storage") or std.mem.eql(u8, w[0], "session-storage")) and w.len == 3) {
                const k, const v = .{ w[1][1..], w[2][1..] };
                boink_engine_storage_put(@intFromBool(std.mem.eql(u8, w[0], "session-storage")), k.ptr, k.len, v.ptr, v.len);
            }
            continue;
        }
        if (list.items.len >= MAX_STEPS) {
            errPrint("more than {d} steps\n", .{MAX_STEPS});
            return 2;
        }
        const place = std.mem.trim(u8, if (cut < line.len) line[cut + 1 ..] else "", " \t");
        list.append(gpa, .{ .text = std.mem.trim(u8, line[0..cut], " \t"), .place = place, .w = w }) catch oom();
    }
    if (name.len == 0 or list.items.len == 0) return badLine(line_no);
    if (route.len > 0) flags = std.fmt.allocPrint(gpa, "{s}\n0\n{s}", .{ route, flags }) catch oom();
    var s = Sink.init();
    NOW = &s.now;
    s.anim_on = true;
    STARTED = true;
    SPEC_FLAGS = flags;
    boink_engine_start(flags.ptr, flags.len, if (NOCHECK) 0 else 1);
    s.calls += boink_engine_test_calls();
    s.sync();
    focusFirst(&s) catch errPrint("boink-macos: the first focus failed: {s}\n", .{REASON});
    print("test {s}\n", .{name});
    var failed: ?usize = null;
    for (list.items, 1..) |st, k| {
        if (failed != null) {
            print("skip {d} {s}\n", .{ k, st.text });
            continue;
        }
        const r = specStep(&s, st.w);
        if (r) |_| {
            print("ok {d} {s}\n", .{ k, st.text });
        } else |e| {
            failed = k;
            const why: []const u8 = if (e == error.BadStep) "the macOS runner does not read this step" else REASON;
            print("fail {d} {s} # {s}: {s}\n", .{ k, st.text, st.place, why });
        }
    }
    boink_engine_ops_clear();
    boink_engine_deinit();
    if (failed) |k| {
        print("failed at step {d} of {d}\n", .{ k, list.items.len });
        return 1;
    }
    print("passed {d} of {d}\n", .{ list.items.len, list.items.len });
    return 0;
}

/// `folder "NAME" "PATH" "TEXT" ...`: the files of a setup folder (`spec_host.zig`).
fn addFolder(w: []const []const u8) bool {
    if (w.len % 2 != 1) return false;
    for (w) |x| if (!isQuoted(x)) return false;
    const name = w[0][1..];
    if (w.len == 1) spec_host.addFolderFile(name, "", "");
    var k: usize = 1;
    while (k < w.len) : (k += 2) spec_host.addFolderFile(name, w[k][1..], w[k + 1][1..]);
    return true;
}

fn badLine(line_no: usize) u8 {
    errPrint("bad spec near line {d}\n", .{line_no});
    return 2;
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
    if (isSpec(text)) return runSpec(text);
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
        Corpus.step(line);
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
        if (!quietStep(w[0])) s.summary();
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
    boink_engine_test_http_sim(1);
    boink_engine_test_files_sim(1);
    TIME = std.c.getenv("BOINK_TIME") != null;
    NOCHECK = std.c.getenv("BOINK_NOCHECK") != null;
    const corpus = std.c.getenv("BOINK_CORPUS");
    Corpus.on = corpus != null;
    const code = run(argv[1]);
    if (corpus) |dir| {
        const v = std.fmt.parseInt(u32, std.mem.span(std.c.getenv("BOINK_CORPUS_VERSION") orelse "0"), 10) catch 0;
        if (v == 0 or !Corpus.write(std.mem.span(dir), v)) {
            put("cannot write the corpus (BOINK_CORPUS, BOINK_CORPUS_VERSION)\n");
            flushOut();
            return 2;
        }
    }
    flushOut();
    return code;
}
