//! Dev mode of the DVUI platform (docs/TEMPLATES_DESIGN.md 12.1, "Dev mode on DVUI and
//! macOS"): the host's half of `boink dev` on a DVUI app, levels 1 to 3. The files and the
//! messages are those of the Blitz and macOS hosts (platforms/macos/engine/dev.zig).
//!
//! Only `roc_dev` (the hosted `Host.dev!`, which only an app whose `main` has `dev` calls)
//! sets `TABLE`; every entry of dev mode goes through it, so an app without `dev` reaches
//! none of this code. With `BOINK_DEV_STATE` unset nothing here runs.
//!
//! - **Start.** `model N` of the state file; when `<state>.model` is there, `init!` runs as
//!   on a fresh start and `roc_keep_load(text, fresh)` gives the model the view mounts with
//!   (`kept`, between `roc_init` and the mount). stderr: `[host] dev: model kept (N bytes)`
//!   or `[host] dev: model not kept: <reason>`.
//! - **SIGTERM, or the quit file.** The handler only sets a flag; the host's next poll gives 2: it
//!   saves the state (`save`: the model through `roc_keep_save` to `<state>.model`, then the
//!   state file) and ends through its normal shutdown, exit 0. No Roc runs on the signal.
//!   Windows has no SIGTERM: boink writes the quit file `<state>.quit` (zig/boink/src/dev.zig
//!   `stopApp`), and a poll that finds it removes it and gives 2 too. Every OS reads it; one
//!   there at the start is stale and is removed.
//! - **New markup (level 2).** Each poll reads the first line of `dev-specs` next to the
//!   state file: `specs <build> <seq>`. A new line: the rest is the bytes of
//!   zig/boink/src/markup.zig `encode`; `<build>` must equal `BOINK_DEV_BUILD` (any build
//!   when that is unset). The engine swaps the root op list (the dev build draws from the
//!   app's `ops`, boink's `dvui-dev` schema) and mounts it with the model it holds. The
//!   render law stops after a swap (the static render is the build's).
//!
//! - **Build errors.** Each poll reads `dev-error` next to the state file into `report` ("" when
//!   empty or not there); `windows.devOverlay` draws it over the main window. "Model not kept"
//!   is `notice`, shown in the same window for 5 s from the first poll.
//! - **Assets.** A new first line `assets <seq>` of `dev-assets` next to the state file: the other
//!   lines are paths of changed files, and a task of the app that watches them gets them. The answer
//!   `<seq> 1`, or `<seq> 0` when no task took them, goes into `dev-assets-taken`.
//! - **`boink ask`.** `dev-ask` next to the state file: `ask N WORDS` (zig/boink/src/ask.zig). The answer goes into
//!   `dev-answer`: `N ok` or `N error`, a line end, and the bytes: a text, or the PNG of the main window.
//! - **Window place.** The state file has `window main X Y W H` (`- -` for X Y where the system
//!   gives no position: Wayland). The start reads it into `window_place`, the window host places
//!   its main window from it and sets it again before `save`.
const std = @import("std");
const os = @import("os.zig");
const sys = os.sys;
const roc = @import("roc.zig");
const abi = roc.abi;

const gpa = std.heap.c_allocator;

pub const Table = struct {
    kept: *const fn (abi.RocBox) abi.RocBox,
    poll: *const fn (*const fn ([]const u8) bool) u32,
    save: *const fn (abi.RocBox) void,
};

const IMPL: Table = .{ .kept = keptModel, .poll = pollImpl, .save = saveImpl };

/// Exported, so the compiler cannot tell what is stored in it: a call through it is no
/// reference to the code of dev mode, which goes with `roc_dev` when the linker drops that.
pub export var boink_dev_table: ?*const Table = null;

/// A swap ran: the render law no longer holds (the static render is the build's).
pub var swapped = false;

/// The report of a failed build, without its last newlines ("" none): the dev overlay.
pub var report: []const u8 = "";
/// "Model not kept: REASON" while it is shown ("" none).
pub var notice: []const u8 = "";
/// `window main X Y W H`: the main window's place (null: none yet).
pub var window_place: ?Place = null;

pub const Place = struct { x: ?i32 = null, y: ?i32 = null, w: i32, h: i32 };

const NOTICE_NS = 5 * std.time.ns_per_s;
var NOTICE_BUF: [300]u8 = undefined;
var NOTICE_END: u64 = 0;
var ERROR_FILE: [:0]const u8 = "";
var ASSETS: [:0]const u8 = "";
var ASSETS_SEQ: u32 = 0;
var TAKEN: [:0]const u8 = "";
var ASK: [:0]const u8 = "";
var ASK_N: u32 = 0;
var ANSWER: [:0]const u8 = "";
var ANSWER_NEW: [:0]const u8 = "";
/// Where the window writes the picture of an ask.
pub var picture_path: [:0]const u8 = "";
/// Asks that wait for a picture and for the frames of a `step`: the number, and when it ends without the rest.
var PICTURE: ?Waits = null;
var STEP: ?Waits = null;
const Waits = struct { n: u32, until_ns: u64 };
/// The text of `dev-error` at the last poll (owned), and `report`'s bytes (`drawable`, owned).
var ERROR: []u8 = &.{};
var SHOWN: []u8 = &.{};

var STATE: [:0]const u8 = "";
var MODEL: [:0]const u8 = "";
var SPECS: [:0]const u8 = "";
var QUIT: [:0]const u8 = "";
var BUILD: ?u32 = null;
var MODEL_LEN: ?usize = null;
var LAST_KEY_BUF: [64]u8 = undefined;
var LAST_KEY: []const u8 = "";
var TERM = std.atomic.Value(bool).init(false);

fn say(comptime fmt: []const u8, args: anytype) void {
    std.debug.print("[host] dev: " ++ fmt ++ "\n", args);
}

/// On: dev mode is on (`roc_dev` ran with `BOINK_DEV_STATE` set).
pub fn on() bool {
    return boink_dev_table != null;
}

/// The model `init!` gave (owned), or the kept one in its place.
pub fn kept(fresh: abi.RocBox) abi.RocBox {
    const t = boink_dev_table orelse return fresh;
    return t.kept(fresh);
}

/// 0 nothing; 1 new markup swapped in through `swap`; 2 SIGTERM or the quit file: `save`, then
/// end; 3 `report` or `notice` changed: draw a frame; 4 the same, with a picture of it in `picture_path`.
pub fn poll(swap: *const fn ([]const u8) bool) u32 {
    const t = boink_dev_table orelse return 0;
    return t.poll(swap);
}

/// Save the state for the next build: the model (borrowed).
pub fn save(model: abi.RocBox) void {
    const t = boink_dev_table orelse return;
    t.save(model);
}

/// `Host.dev!`: turn dev mode on when `BOINK_DEV_STATE` is set (once).
export fn roc_dev() callconv(.c) void {
    roc.guard.enterHost();
    defer roc.guard.leaveHost();
    if (boink_dev_table != null) return;
    const state = std.mem.span(std.c.getenv("BOINK_DEV_STATE") orelse return);
    if (state.len == 0) return;
    STATE = std.mem.concatWithSentinel(gpa, u8, &.{state}, 0) catch return;
    MODEL = std.mem.concatWithSentinel(gpa, u8, &.{ state, ".model" }, 0) catch return;
    const dir = std.fs.path.dirname(state) orelse ".";
    SPECS = std.mem.concatWithSentinel(gpa, u8, &.{ dir, "/dev-specs" }, 0) catch return;
    QUIT = std.mem.concatWithSentinel(gpa, u8, &.{ state, ".quit" }, 0) catch return;
    _ = sys.unlinkat(sys.AT.FDCWD, QUIT.ptr, 0);
    ERROR_FILE = std.mem.concatWithSentinel(gpa, u8, &.{ dir, "/dev-error" }, 0) catch return;
    ASSETS = std.mem.concatWithSentinel(gpa, u8, &.{ dir, "/dev-assets" }, 0) catch return;
    TAKEN = std.mem.concatWithSentinel(gpa, u8, &.{ dir, "/dev-assets-taken" }, 0) catch return;
    ASK = std.mem.concatWithSentinel(gpa, u8, &.{ dir, "/dev-ask" }, 0) catch return;
    ANSWER = std.mem.concatWithSentinel(gpa, u8, &.{ dir, "/dev-answer" }, 0) catch return;
    ANSWER_NEW = std.mem.concatWithSentinel(gpa, u8, &.{ dir, "/dev-answer.tmp" }, 0) catch return;
    picture_path = std.mem.concatWithSentinel(gpa, u8, &.{ dir, "/dev-picture.png" }, 0) catch return;
    if (std.c.getenv("BOINK_DEV_BUILD")) |b| BUILD = std.fmt.parseInt(u32, std.mem.span(b), 10) catch null;
    if (readFile(STATE)) |text| {
        defer gpa.free(text);
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "window main ")) window_place = parsePlace(line["window main ".len..]);
            if (std.mem.startsWith(u8, line, "model ")) MODEL_LEN = std.fmt.parseInt(usize, line["model ".len..], 10) catch null;
        }
    }
    // A `dev-specs` there at the start is stale: boink deletes it before it starts a build.
    LAST_KEY = firstLine(&LAST_KEY_BUF) orelse "";
    os.onSignal(.TERM, &onTerm);
    boink_dev_table = &IMPL;
    say("on (state {s}, build {d})", .{ state, BUILD orelse 0 });
    if (window_place) |p| {
        var buf: [64]u8 = undefined;
        say("place {s}", .{placeText(&buf, p)});
    }
}

/// `X Y W H`, X and Y both `-` when unknown; null when the size is not a window's.
fn parsePlace(text: []const u8) ?Place {
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    const x = std.fmt.parseInt(i32, it.next() orelse return null, 10) catch null;
    const y = std.fmt.parseInt(i32, it.next() orelse return null, 10) catch null;
    const w = std.fmt.parseInt(i32, it.next() orelse return null, 10) catch return null;
    const h = std.fmt.parseInt(i32, it.next() orelse return null, 10) catch return null;
    if (w <= 0 or h <= 0 or w > 100_000 or h > 100_000) return null;
    return .{ .x = x, .y = y, .w = w, .h = h };
}

fn placeText(buf: *[64]u8, p: Place) []const u8 {
    if (p.x != null and p.y != null) return std.fmt.bufPrint(buf, "{d} {d} {d} {d}", .{ p.x.?, p.y.?, p.w, p.h }) catch "";
    return std.fmt.bufPrint(buf, "- - {d} {d}", .{ p.w, p.h }) catch "";
}

fn onTerm(_: os.SIG) callconv(.c) void {
    TERM.store(true, .release);
}

fn readFile(path: [*:0]const u8) ?[]u8 {
    const rc = sys.open(path, .{ .ACCMODE = .RDONLY }, 0);
    if (sys.errno(rc) != .SUCCESS) return null;
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    var out: std.ArrayList(u8) = .empty;
    var buf: [16384]u8 = undefined;
    while (true) {
        const n = sys.pread(fd, &buf, buf.len, @intCast(out.items.len));
        if (sys.errno(n) != .SUCCESS) {
            out.deinit(gpa);
            return null;
        }
        if (n == 0) break;
        out.appendSlice(gpa, buf[0..n]) catch {
            out.deinit(gpa);
            return null;
        };
    }
    return out.toOwnedSlice(gpa) catch null;
}

fn firstLine(buf: *[64]u8) ?[]const u8 {
    const rc = sys.open(SPECS, .{ .ACCMODE = .RDONLY }, 0);
    if (sys.errno(rc) != .SUCCESS) return null;
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    const n = sys.pread(fd, buf, buf.len, 0);
    if (sys.errno(n) != .SUCCESS or n == 0) return null;
    const got = buf[0..n];
    return got[0 .. std.mem.indexOfScalar(u8, got, '\n') orelse return null];
}

fn writeFile(path: [*:0]const u8, data: []const u8) bool {
    const rc = sys.open(path, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o644);
    if (sys.errno(rc) != .SUCCESS) return false;
    const fd: i32 = @intCast(rc);
    defer _ = sys.close(fd);
    var off: usize = 0;
    while (off < data.len) {
        const n = sys.write(fd, data[off..].ptr, data.len - off);
        if (sys.errno(n) != .SUCCESS or n == 0) return false;
        off += n;
    }
    return true;
}

fn keptModel(fresh: abi.RocBox) abi.RocBox {
    const text = readFile(MODEL) orelse return fresh;
    defer gpa.free(text);
    if (MODEL_LEN) |n| if (n != text.len) {
        var buf: [128]u8 = undefined;
        const why = std.fmt.bufPrint(&buf, "the model file has {d} bytes, the state file says {d}", .{ text.len, n }) catch "";
        say("model not kept: {s}", .{why});
        setNotice(why);
        return fresh;
    };
    // The call consumes the box: one more reference keeps `fresh` for an `Err`.
    abi.increfBox(fresh, 1);
    const r = abi.roc_keep_load(roc.str(text), fresh);
    if (r.tag == .Ok) {
        abi.roc_drop_model(fresh);
        say("model kept ({d} bytes)", .{text.len});
        return r.payload_ok();
    }
    const why = r.payload_err();
    defer why.decref(&roc.host);
    say("model not kept: {s}", .{why.asSlice()});
    setNotice(why.asSlice());
    return fresh;
}

/// One line: the first line of `why`, cut to the buffer.
fn setNotice(why: []const u8) void {
    const head = "Model not kept: ";
    const line = why[0 .. std.mem.indexOfScalar(u8, why, '\n') orelse why.len];
    var n = @min(line.len, NOTICE_BUF.len - head.len);
    // Not inside a UTF-8 sequence.
    while (n > 0 and n < line.len and line[n] & 0xc0 == 0x80) n -= 1;
    @memcpy(NOTICE_BUF[0..head.len], head);
    @memcpy(NOTICE_BUF[head.len..][0..n], line[0..n]);
    notice = NOTICE_BUF[0 .. head.len + n];
    NOTICE_END = 0;
}

/// `text` with what DVUI's fonts have no glyph for in ASCII (owned): tabs, box lines, the dot
/// of a report's headline.
fn drawable(text: []const u8) []u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const rest = text[i..];
        var with: []const u8 = rest[0..1];
        var n: usize = 1;
        if (rest[0] == '\t') {
            with = "    ";
        } else if (rest.len >= 3 and rest[0] == 0xe2 and (rest[1] == 0x94 or rest[1] == 0x95)) {
            // U+2500..U+257F
            with = if (rest[1] == 0x94 and (rest[2] == 0x82 or rest[2] == 0x83)) "|" else "-";
            n = 3;
        } else if (std.mem.startsWith(u8, rest, "\u{25cf}")) {
            with = "*";
            n = 3;
        }
        out.appendSlice(gpa, with) catch return out.toOwnedSlice(gpa) catch &.{};
        i += n;
    }
    return out.toOwnedSlice(gpa) catch &.{};
}

/// Read `dev-error` and end the notice after its time: true when the overlay changed.
fn pollOverlay() bool {
    var changed = false;
    if (notice.len > 0) {
        const now = os.monoNs();
        if (NOTICE_END == 0) {
            NOTICE_END = now + NOTICE_NS;
        } else if (now >= NOTICE_END) {
            notice = "";
            changed = true;
        }
    }
    const text: []u8 = readFile(ERROR_FILE) orelse &.{};
    if (std.mem.eql(u8, text, ERROR)) {
        gpa.free(text);
        return changed;
    }
    gpa.free(ERROR);
    ERROR = text;
    gpa.free(SHOWN);
    SHOWN = drawable(std.mem.trimEnd(u8, text, " \r\n"));
    report = SHOWN;
    if (report.len == 0) say("error cleared", .{}) else say("error shown ({d} lines)", .{std.mem.countScalar(u8, report, '\n') + 1});
    return true;
}

/// The quit file is there: remove it (true).
fn quitAsked() bool {
    return sys.errno(sys.unlinkat(sys.AT.FDCWD, QUIT.ptr, 0)) == .SUCCESS;
}

fn pollImpl(swap: *const fn ([]const u8) bool) u32 {
    if (TERM.load(.acquire) or quitAsked()) {
        TERM.store(true, .release);
        return 2;
    }
    const changed = pollOverlay();
    pollAssets();
    if (pollAsk()) return 4;
    if (pollSpecs(swap)) return 1;
    return if (changed) 3 else 0;
}

/// New paths in `dev-assets`: to the app.
fn pollAssets() void {
    const text = readFile(ASSETS) orelse return;
    defer gpa.free(text);
    const end = std.mem.indexOfScalar(u8, text, '\n') orelse return;
    if (!std.mem.startsWith(u8, text, "assets ")) return;
    const seq = std.fmt.parseInt(u32, text["assets ".len..end], 10) catch return;
    if (seq == ASSETS_SEQ) return;
    ASSETS_SEQ = seq;
    const taken = @import("tasks.zig").assetsChanged(text[end + 1 ..]);
    var buf: [32]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, "{d} {d}", .{ seq, @intFromBool(taken) }) catch return;
    if (!writeFile(TAKEN, line)) say("cannot write {s}", .{TAKEN});
    say("changed assets {d} {s}", .{ seq, if (taken) "taken" else "not taken" });
}

/// A new ask in `dev-ask`, and the asks that wait: true when a picture is wanted.
fn pollAsk() bool {
    const tasks = @import("tasks.zig");
    const hold = &tasks.hold;
    const now = os.monoNs();
    if (PICTURE) |w| {
        if (readFile(picture_path)) |png| {
            defer gpa.free(png);
            _ = sys.unlinkat(sys.AT.FDCWD, picture_path.ptr, 0);
            answer(w.n, true, png);
            PICTURE = null;
        } else if (now >= w.until_ns) {
            answer(w.n, false, "the window draws no frame");
            PICTURE = null;
        }
    }
    if (STEP) |w| if (hold.steps == 0 or now >= w.until_ns) {
        hold.steps = 0;
        var buf: [32]u8 = undefined;
        answer(w.n, true, std.fmt.bufPrint(&buf, "{d} frames", .{hold.ran}) catch "");
        STEP = null;
    };
    const text = readFile(ASK) orelse return false;
    defer gpa.free(text);
    var words = std.mem.tokenizeAny(u8, text, " \n");
    if (!std.mem.eql(u8, words.next() orelse "", "ask")) return false;
    const n = std.fmt.parseInt(u32, words.next() orelse "", 10) catch return false;
    if (n == ASK_N) return false;
    ASK_N = n;
    const what = words.next() orelse "";
    const eql = std.mem.eql;
    if (eql(u8, what, "state")) {
        const model = abi.roc_inspect(tasks.E.modelRef());
        defer model.decref(&roc.host);
        answer(n, true, model.asSlice());
    } else if (eql(u8, what, "picture")) {
        _ = sys.unlinkat(sys.AT.FDCWD, picture_path.ptr, 0);
        PICTURE = .{ .n = n, .until_ns = now + 4 * std.time.ns_per_s };
        return true;
    } else if (eql(u8, what, "tape")) {
        answer(n, false, "only the web host records a tape");
    } else if (tasks.gameCounts() == null) {
        answer(n, false, "the app has drawn no frame of a game");
    } else if (eql(u8, what, "pause") or eql(u8, what, "go")) {
        hold.on = eql(u8, what, "pause");
        answer(n, true, if (hold.on) "the game stands still" else "the game goes on");
    } else if (eql(u8, what, "step") and hold.on) {
        hold.steps = std.fmt.parseInt(u32, words.next() orelse "", 10) catch 0;
        hold.ran = 0;
        // Each frame has 20 ms, and a game that waits for input draws none.
        STEP = .{ .n = n, .until_ns = now + std.time.ns_per_s + @as(u64, hold.steps) * 20 * std.time.ns_per_ms };
    } else answer(n, false, "the game runs: pause it first");
    return false;
}

fn answer(n: u32, ok: bool, bytes: []const u8) void {
    const all = std.fmt.allocPrint(gpa, "{d} {s}\n{s}", .{ n, if (ok) "ok" else "error", bytes }) catch return;
    defer gpa.free(all);
    // The reader sees a whole answer.
    if (!writeFile(ANSWER_NEW, all) or std.c.rename(ANSWER_NEW, ANSWER) != 0) say("cannot write {s}", .{ANSWER});
}

/// New markup in `dev-specs`: swapped in (true).
fn pollSpecs(swap: *const fn ([]const u8) bool) bool {
    var buf: [64]u8 = undefined;
    const key = firstLine(&buf) orelse return false;
    if (std.mem.eql(u8, key, LAST_KEY)) return false;
    @memcpy(LAST_KEY_BUF[0..key.len], key);
    LAST_KEY = LAST_KEY_BUF[0..key.len];
    var it = std.mem.tokenizeScalar(u8, key, ' ');
    if (!std.mem.eql(u8, it.next() orelse "", "specs")) return false;
    const build = std.fmt.parseInt(u32, it.next() orelse "", 10) catch return false;
    const seq = std.fmt.parseInt(u32, it.next() orelse "", 10) catch return false;
    if (BUILD) |b| if (b != build) {
        say("markup {d} is for build {d}, this is build {d}", .{ seq, build, b });
        return false;
    };
    const text = readFile(SPECS) orelse return false;
    defer gpa.free(text);
    if (text.len < key.len + 1 or !std.mem.eql(u8, text[0..key.len], key)) {
        LAST_KEY = "";
        return false;
    }
    if (!swap(text[key.len + 1 ..])) {
        say("markup {d} does not fit build {d}", .{ seq, build });
        return false;
    }
    swapped = true;
    say("markup {d} swapped (from {s}, build {d})", .{ seq, SPECS, build });
    return true;
}

fn saveImpl(model: abi.RocBox) void {
    var len: ?usize = null;
    if (model != null) {
        abi.increfBox(model, 1);
        const r = abi.roc_keep_save(model);
        if (r.tag == .Ok) {
            const s = r.payload_ok();
            defer s.decref(&roc.host);
            if (writeFile(MODEL, s.asSlice())) len = s.len();
        } else {
            const s = r.payload_err();
            defer s.decref(&roc.host);
            say("model not saved: {s}", .{s.asSlice()});
        }
    }
    var buf: [160]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    var pbuf: [64]u8 = undefined;
    if (window_place) |p| w.print("window main {s}\n", .{placeText(&pbuf, p)}) catch {};
    if (len) |n| w.print("model {d}\n", .{n}) catch {};
    _ = writeFile(STATE, w.buffered());
    say("state saved ({s})", .{if (len != null) "with the model" else "no model"});
}
