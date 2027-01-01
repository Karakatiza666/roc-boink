//! Dev mode of the macOS platform (docs/TEMPLATES_DESIGN.md 12.1, "Dev mode on DVUI and
//! macOS"): the host's half of `boink dev` on a macOS app, levels 1 to 3, in the engine
//! adapter, so the Swift host and the Linux test host (`linux_host.zig`) share it. The
//! files and the messages are those of the Blitz host (platforms/blitz/host/src/devimpl.rs).
//!
//! Only `roc_dev` (the hosted `Host.dev!`, which only an app whose `main` has `dev` calls)
//! sets `boink_dev_table`; every C entry of dev mode goes through it, so an app without
//! `dev` reaches none of this code. With `BOINK_DEV_STATE` unset nothing here runs.
//!
//! - **Start.** The state file is read: `window main X Y W H` (the window's frame in
//!   points, AppKit's bottom-left origin; the host restores it, `boink_engine_dev_place`)
//!   and `model N`. When `<state>.model` is there, `init!` runs as on a fresh start and
//!   `roc_keep_load(text, fresh)` gives the model the view mounts with (`keptModel`,
//!   between `roc_init` and the mount). stderr (the host log): `[host] dev: model kept (N
//!   bytes)` or `[host] dev: model not kept: <reason>`.
//! - **SIGTERM.** The handler only sets a flag; the host's next poll (`boink_engine_dev_poll`
//!   gives 2) saves the state (`boink_engine_dev_save`: the model through `roc_keep_save` to
//!   `<state>.model`, then the state file) and ends the app through its normal shutdown,
//!   exit 0. No Roc runs on the signal.
//! - **Quit file.** `<state>.quit` (`dev-state.quit`): while it is there the poll gives 2,
//!   as for SIGTERM. For Android and iOS, where boink cannot signal the app; boink removes
//!   the file before it starts a build.
//! - **Build errors.** Each poll reads `dev-error` next to the state file; the host shows
//!   the text (`boink_engine_dev_error`, "" when the file is empty or not there).
//! - **New markup (level 2).** Each poll reads the first line of `dev-specs` next to the
//!   state file: `specs <build> <seq>`. A new line: the rest of the file is the bytes of
//!   zig/boink/src/markup.zig `encode`; `<build>` must equal `BOINK_DEV_BUILD` (any build
//!   when that is unset). The engine swaps the root op list and mounts it with the model it
//!   holds (`A.devSwap`): the records of the swap are in the op buffer when the poll gives 1.
//! - **Assets.** For Android and iOS, where boink puts the files of `assets/` into the folder
//!   `dev-files` next to the state file: `Asset.open!` reads that folder in place of the app's own
//!   files. A new first line `assets <seq>` of `dev-assets`: the other lines are the changed paths, and
//!   they go to the tasks of the app that wait in `Asset.changed!`. The answer `<seq> 1`, or `<seq> 0`
//!   when no task took them, goes into `dev-assets-taken`. A file that is not there is a line of the
//!   log, and a report on the screen when it is a file of the packs.
//!
//! - **`boink ask`.** `dev-ask` next to the state file: `ask N WORDS` (zig/boink/src/ask.zig). The answer goes into
//!   `dev-answer`: `N ok` or `N error`, a line end, and the bytes. On Android the host answers `picture` (Dev.kt).
//!
//! On the desktop errors of a build go to boink's terminal; the running app stays as it is.
const std = @import("std");
const builtin = @import("builtin");
const engine = @import("root.zig");
const abi = @import("roc_platform_abi.zig");
const frame_loop = @import("frame_loop.zig");
const media = @import("media.zig");
const media_api = @import("media_api");
const host_parts = @import("parts.zig");

const A = engine.A;
const heap = engine.heap;

extern fn getenv(name: [*:0]const u8) ?[*:0]u8;
extern fn open(path: [*:0]const u8, flags: c_int) c_int;
extern fn pread(fd: c_int, buf: [*]u8, n: usize, off: i64) isize;
extern fn lseek(fd: c_int, off: i64, whence: c_int) i64;
extern fn close(fd: c_int) c_int;
extern fn pthread_mutex_lock(m: *std.c.pthread_mutex_t) c_int;
extern fn pthread_mutex_unlock(m: *std.c.pthread_mutex_t) c_int;
extern fn rename(from: [*:0]const u8, to: [*:0]const u8) c_int;
extern fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern fn fwrite(p: [*]const u8, size: usize, n: usize, f: *anyopaque) usize;
extern fn fclose(f: *anyopaque) c_int;
extern fn boink_host_frame_now() u64;

/// The entries of dev mode, set only by `roc_dev`.
pub const Table = struct {
    kept: *const fn (abi.RocBox) abi.RocBox,
    poll: *const fn () u32,
    save: *const fn ([]const u8) void,
    place: *const fn () []const u8,
    err: *const fn () []const u8,
};

const IMPL: Table = .{ .kept = keptModel, .poll = poll, .save = save, .place = place, .err = lastError };

/// Exported, so the compiler cannot tell what is stored in it: a call through it is no
/// reference to the code of dev mode, which goes with `roc_dev` when the linker drops that.
pub export var boink_dev_table: ?*const Table = null;

/// The paths, from `BOINK_DEV_STATE` (null-terminated copies).
var STATE: [:0]const u8 = "";
var MODEL: [:0]const u8 = "";
var SPECS: [:0]const u8 = "";
var QUIT: [:0]const u8 = "";
var ERROR_FILE: [:0]const u8 = "";
/// The folder of the files of `assets/` ("": the app reads its own), the change of them, the answer.
var FILES: [:0]const u8 = "";
var ASSETS: [:0]const u8 = "";
var TAKEN: [:0]const u8 = "";
var TAKEN_NEW: [:0]const u8 = "";
var ASSETS_SEQ: u32 = 0;
var ASK: [:0]const u8 = "";
var ASK_N: u32 = 0;
var ANSWER: [:0]const u8 = "";
var ANSWER_NEW: [:0]const u8 = "";
/// The ask that waits for the frames of a `step`, and when it ends without the rest.
var STEP: ?struct { n: u32, until_ns: u64 } = null;
/// The text of `dev-error` at the last poll (owned).
var ERROR: []u8 = &.{};
/// `BOINK_DEV_BUILD` (null: any build).
var BUILD: ?u32 = null;
/// `window main X Y W H` of the state file, as `X Y W H`.
var PLACE_BUF: [128]u8 = undefined;
var PLACE: []const u8 = "";
/// `model N` of the state file.
var MODEL_LEN: ?usize = null;
/// The first line of the last `dev-specs` the poll read.
var LAST_KEY_BUF: [64]u8 = undefined;
var LAST_KEY: []const u8 = "";
var TERM = std.atomic.Value(bool).init(false);

fn say(comptime fmt: []const u8, args: anytype) void {
    var buf: [600]u8 = undefined;
    engine.log(std.fmt.bufPrint(&buf, "[host] dev: " ++ fmt, args) catch "[host] dev: (a long line)");
}

/// `Host.dev!`: turn dev mode on when `BOINK_DEV_STATE` is set (once).
pub fn on() void {
    if (boink_dev_table != null) return;
    const state = std.mem.span(getenv("BOINK_DEV_STATE") orelse return);
    if (state.len == 0) return;
    STATE = std.mem.concatWithSentinel(heap, u8, &.{state}, 0) catch return;
    MODEL = std.mem.concatWithSentinel(heap, u8, &.{ state, ".model" }, 0) catch return;
    const dir = std.fs.path.dirname(state) orelse ".";
    SPECS = std.mem.concatWithSentinel(heap, u8, &.{ dir, "/dev-specs" }, 0) catch return;
    QUIT = std.mem.concatWithSentinel(heap, u8, &.{ state, ".quit" }, 0) catch return;
    ERROR_FILE = std.mem.concatWithSentinel(heap, u8, &.{ dir, "/dev-error" }, 0) catch return;
    const files = std.mem.concatWithSentinel(heap, u8, &.{ dir, "/dev-files" }, 0) catch return;
    if (exists(files)) {
        ASSETS = std.mem.concatWithSentinel(heap, u8, &.{ dir, "/dev-assets" }, 0) catch return;
        TAKEN = std.mem.concatWithSentinel(heap, u8, &.{ dir, "/dev-assets-taken" }, 0) catch return;
        TAKEN_NEW = std.mem.concatWithSentinel(heap, u8, &.{ dir, "/dev-assets-taken.tmp" }, 0) catch return;
        FILES = files;
        host_parts.given.opener = &Files.opener;
    } else heap.free(files);
    ASK = std.mem.concatWithSentinel(heap, u8, &.{ dir, "/dev-ask" }, 0) catch return;
    ANSWER = std.mem.concatWithSentinel(heap, u8, &.{ dir, "/dev-answer" }, 0) catch return;
    ANSWER_NEW = std.mem.concatWithSentinel(heap, u8, &.{ dir, "/dev-answer.tmp" }, 0) catch return;
    if (getenv("BOINK_DEV_BUILD")) |b| BUILD = std.fmt.parseInt(u32, std.mem.span(b), 10) catch null;
    if (readFile(STATE)) |text| {
        defer heap.free(text);
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "window main ")) {
                const v = line["window main ".len..];
                if (v.len <= PLACE_BUF.len) {
                    @memcpy(PLACE_BUF[0..v.len], v);
                    PLACE = PLACE_BUF[0..v.len];
                }
            } else if (std.mem.startsWith(u8, line, "model ")) {
                MODEL_LEN = std.fmt.parseInt(usize, line["model ".len..], 10) catch null;
            }
        }
    }
    // A `dev-specs` that is there at the start is the build's own or stale: boink deletes
    // it before it starts a build, so the first poll takes only a new one.
    LAST_KEY = firstLine(&LAST_KEY_BUF) orelse "";
    const act: std.posix.Sigaction = .{ .handler = .{ .handler = &onTerm }, .mask = std.mem.zeroes(std.posix.sigset_t), .flags = 0 };
    std.posix.sigaction(.TERM, &act, null);
    boink_dev_table = &IMPL;
    say("on (state {s}, build {d})", .{ state, BUILD orelse 0 });
}

fn onTerm(_: std.posix.SIG) callconv(.c) void {
    TERM.store(true, .release);
}

/// The whole file, or null.
fn readFile(path: [*:0]const u8) ?[]u8 {
    const fd = open(path, 0);
    if (fd < 0) return null;
    defer _ = close(fd);
    var out: std.ArrayList(u8) = .empty;
    var buf: [16384]u8 = undefined;
    while (true) {
        const n = pread(fd, &buf, buf.len, @intCast(out.items.len));
        if (n < 0) {
            out.deinit(heap);
            return null;
        }
        if (n == 0) break;
        out.appendSlice(heap, buf[0..@intCast(n)]) catch {
            out.deinit(heap);
            return null;
        };
    }
    return out.toOwnedSlice(heap) catch null;
}

fn exists(path: [*:0]const u8) bool {
    const fd = open(path, 0);
    if (fd < 0) return false;
    _ = close(fd);
    return true;
}

fn readError() void {
    const text: []u8 = readFile(ERROR_FILE) orelse &.{};
    heap.free(ERROR);
    ERROR = text;
}

/// The report of a build comes before that of a missing file.
fn lastError() []const u8 {
    if (ERROR.len > 0) return ERROR;
    return Files.report();
}

/// `Asset.open!` on `dev-files`. Any thread calls it.
const Files = struct {
    const opener: media_api.Opener = .{ .ctx = null, .open = &openFile, .read = &readAt, .close = &closeFile };

    var lock: std.c.pthread_mutex_t = .{};
    /// What the screen says about a file that is not there. A text that was given out lives on.
    var missing: []const u8 = "";

    fn report() []const u8 {
        _ = pthread_mutex_lock(&lock);
        defer _ = pthread_mutex_unlock(&lock);
        return missing;
    }

    fn setReport(text: []const u8) void {
        _ = pthread_mutex_lock(&lock);
        defer _ = pthread_mutex_unlock(&lock);
        missing = text;
    }

    fn openFile(_: ?*anyopaque, path: [*]const u8, path_len: usize, len: *u64) callconv(.c) ?*anyopaque {
        const name = path[0..path_len];
        const full = std.mem.concatWithSentinel(heap, u8, &.{ FILES, "/", name }, 0) catch return null;
        defer heap.free(full);
        const fd = open(full, 0);
        const size = if (fd < 0) -1 else lseek(fd, 0, 2); // SEEK_END
        if (size < 0) {
            if (fd >= 0) _ = close(fd);
            tell(name);
            return null;
        }
        len.* = @intCast(size);
        return @ptrFromInt(@as(usize, @intCast(fd)) + 1);
    }

    fn fdOf(file: *anyopaque) c_int {
        return @intCast(@intFromPtr(file) - 1);
    }

    fn readAt(_: ?*anyopaque, file: *anyopaque, at: u64, out: [*]u8, n: usize) callconv(.c) u32 {
        var done: usize = 0;
        while (done < n) {
            const got = pread(fdOf(file), out + done, n - done, @intCast(at + done));
            if (got <= 0) return 0;
            done += @intCast(got);
        }
        return 1;
    }

    fn closeFile(_: ?*anyopaque, file: *anyopaque) callconv(.c) void {
        _ = close(fdOf(file));
    }

    /// An app can try a file that it does not need, so only a file of the packs is on the screen.
    fn tell(name: []const u8) void {
        say("no file {s} in the assets on this device", .{name});
        if (!ofPacks(name)) return;
        setReport(std.fmt.allocPrint(heap, "The pack file {s} is not on this device, so its models have no picture.\n\nSave a source of the pack, or start boink dev again.", .{name}) catch return);
    }

    /// The index of the packs, or a file that it names.
    fn ofPacks(name: []const u8) bool {
        const index = "packs.index";
        if (std.mem.eql(u8, name, index)) return true;
        const path = std.mem.concatWithSentinel(heap, u8, &.{ FILES, "/" ++ index }, 0) catch return false;
        defer heap.free(path);
        const text = readFile(path) orelse return false;
        defer heap.free(text);
        return std.mem.indexOf(u8, text, name) != null;
    }
};

/// New paths in `dev-assets`: to the app.
fn pollAssets() void {
    if (FILES.len == 0) return;
    const text = readFile(ASSETS) orelse return;
    defer heap.free(text);
    const end = std.mem.indexOfScalar(u8, text, '\n') orelse return;
    if (!std.mem.startsWith(u8, text, "assets ")) return;
    const seq = std.fmt.parseInt(u32, text["assets ".len..end], 10) catch return;
    if (seq == ASSETS_SEQ) return;
    ASSETS_SEQ = seq;
    Files.setReport("");
    const paths = text[end + 1 ..];
    const taken = if (media.running()) |m| m.table.changed(m.svc, paths.ptr, paths.len) != 0 else false;
    say("changed assets {d} {s}", .{ seq, if (taken) "taken" else "not taken" });
    var buf: [32]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, "{d} {d}\n", .{ seq, @intFromBool(taken) }) catch return;
    // The reader sees a whole answer.
    if (!writeFile(TAKEN_NEW, &.{line}) or rename(TAKEN_NEW, TAKEN) != 0) say("cannot write {s}", .{TAKEN});
}

/// A new ask in `dev-ask`, and the `step` that waits.
fn pollAsk() void {
    const hold = &frame_loop.hold;
    if (STEP) |w| if (hold.steps == 0 or boink_host_frame_now() >= w.until_ns) {
        hold.steps = 0;
        var buf: [32]u8 = undefined;
        answer(w.n, true, std.fmt.bufPrint(&buf, "{d} frames", .{hold.ran}) catch "");
        STEP = null;
    };
    const text = readFile(ASK) orelse return;
    defer heap.free(text);
    var words = std.mem.tokenizeAny(u8, text, " \n");
    if (!std.mem.eql(u8, words.next() orelse "", "ask")) return;
    const n = std.fmt.parseInt(u32, words.next() orelse "", 10) catch return;
    if (n == ASK_N) return;
    ASK_N = n;
    const what = words.next() orelse "";
    const eql = std.mem.eql;
    if (eql(u8, what, "state")) {
        if (A.E.MODEL == null) return answer(n, false, "the app does not run");
        abi.increfBox(A.E.MODEL, 1);
        const s = abi.roc_inspect(A.E.MODEL);
        defer abi.roc_drop_str(s);
        answer(n, true, if (s.len() == 0) "" else s.asSlice());
    } else if (eql(u8, what, "picture")) {
        if (!builtin.abi.isAndroid()) answer(n, false, "this host gives no picture");
    } else if (eql(u8, what, "tape")) {
        answer(n, false, "only the web host records a tape");
    } else if (!frame_loop.hasRun()) {
        answer(n, false, "the app has drawn no frame of a game");
    } else if (eql(u8, what, "pause") or eql(u8, what, "go")) {
        hold.on = eql(u8, what, "pause");
        answer(n, true, if (hold.on) "the game stands still" else "the game goes on");
    } else if (eql(u8, what, "step") and hold.on) {
        hold.steps = std.fmt.parseInt(u32, words.next() orelse "", 10) catch 0;
        hold.ran = 0;
        // Each frame has 20 ms, and a game that waits for input draws none.
        STEP = .{ .n = n, .until_ns = boink_host_frame_now() + std.time.ns_per_s + @as(u64, hold.steps) * 20 * std.time.ns_per_ms };
    } else answer(n, false, "the game runs: pause it first");
}

fn answer(n: u32, ok: bool, bytes: []const u8) void {
    var buf: [32]u8 = undefined;
    const head = std.fmt.bufPrint(&buf, "{d} {s}\n", .{ n, if (ok) "ok" else "error" }) catch return;
    // The reader sees a whole answer.
    if (!writeFile(ANSWER_NEW, &.{ head, bytes }) or rename(ANSWER_NEW, ANSWER) != 0) say("cannot write {s}", .{ANSWER});
}

/// The first line of `dev-specs` (at most 64 bytes), or null when there is none.
fn firstLine(buf: *[64]u8) ?[]const u8 {
    const fd = open(SPECS, 0);
    if (fd < 0) return null;
    defer _ = close(fd);
    const n = pread(fd, buf, buf.len, 0);
    if (n <= 0) return null;
    const got = buf[0..@intCast(n)];
    return got[0 .. std.mem.indexOfScalar(u8, got, '\n') orelse return null];
}

/// Between `roc_init` and the mount: the kept model in place of `fresh` (owned in, owned
/// out), when `<state>.model` is there and `keep.load` takes it.
fn keptModel(fresh: abi.RocBox) abi.RocBox {
    const text = readFile(MODEL) orelse return fresh;
    defer heap.free(text);
    if (MODEL_LEN) |n| if (n != text.len) {
        say("model not kept: the model file has {d} bytes, the state file says {d}", .{ text.len, n });
        return fresh;
    };
    // The call consumes the box: one more reference keeps `fresh` for an `Err`.
    abi.increfBox(fresh, 1);
    const r = abi.roc_keep_load(abi.RocStr.fromSlice(text, &engine.HOST), fresh);
    if (r.tag == .Ok) {
        abi.roc_drop_model(fresh);
        say("model kept ({d} bytes)", .{text.len});
        return r.payload_ok();
    }
    const why = r.payload_err();
    defer abi.roc_drop_str(why);
    say("model not kept: {s}", .{if (why.len() == 0) "" else why.asSlice()});
    return fresh;
}

/// 0: nothing to do; 1: new markup swapped in (its records are in the op buffer); 2: the
/// app is asked to end (SIGTERM or the quit file): save (`boink_engine_dev_save`), then quit.
fn poll() u32 {
    if (TERM.load(.acquire) or exists(QUIT)) return 2;
    readError();
    pollAssets();
    pollAsk();
    // The dev warning of an each that is not lazy: the test hosts only, so the release archive has no scan.
    if (@hasDecl(@import("root"), "boink_test_entries")) A.devBigEach();
    var buf: [64]u8 = undefined;
    const key = firstLine(&buf) orelse return 0;
    if (std.mem.eql(u8, key, LAST_KEY)) return 0;
    @memcpy(LAST_KEY_BUF[0..key.len], key);
    LAST_KEY = LAST_KEY_BUF[0..key.len];
    var it = std.mem.tokenizeScalar(u8, key, ' ');
    if (!std.mem.eql(u8, it.next() orelse "", "specs")) return 0;
    const build = std.fmt.parseInt(u32, it.next() orelse "", 10) catch return 0;
    const seq = std.fmt.parseInt(u32, it.next() orelse "", 10) catch return 0;
    if (BUILD) |b| if (b != build) {
        say("markup {d} is for build {d}, this is build {d}", .{ seq, build, b });
        return 0;
    };
    const text = readFile(SPECS) orelse return 0;
    defer heap.free(text);
    // The file may have changed since its first line was read: the line must still match.
    if (text.len < key.len + 1 or !std.mem.eql(u8, text[0..key.len], key)) {
        LAST_KEY = "";
        return 0;
    }
    if (!A.devSwap(text[key.len + 1 ..])) {
        say("markup {d} does not fit build {d}", .{ seq, build });
        return 0;
    }
    say("markup {d} swapped (from {s}, build {d})", .{ seq, SPECS, build });
    return 1;
}

/// The model through `roc_keep_save` to `<state>.model`, then the state file with the
/// window's place (`X Y W H`; "" none) and the model's length.
fn save(where: []const u8) void {
    var model: ?usize = null;
    if (A.E.MODEL != null) {
        abi.increfBox(A.E.MODEL, 1);
        const r = abi.roc_keep_save(A.E.MODEL);
        if (r.tag == .Ok) {
            const s = r.payload_ok();
            defer abi.roc_drop_str(s);
            const t = if (s.len() == 0) "" else s.asSlice();
            if (writeFile(MODEL, &.{t})) model = t.len;
        } else {
            const s = r.payload_err();
            defer abi.roc_drop_str(s);
            say("model not saved: {s}", .{if (s.len() == 0) "" else s.asSlice()});
        }
    }
    var buf: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    if (where.len > 0) w.print("window main {s}\n", .{where}) catch {};
    if (model) |n| w.print("model {d}\n", .{n}) catch {};
    _ = writeFile(STATE, &.{w.buffered()});
    say("state saved ({s})", .{if (model != null) "with the model" else "no model"});
}

fn writeFile(path: [*:0]const u8, parts: []const []const u8) bool {
    const f = fopen(path, "wb") orelse return false;
    var ok = true;
    for (parts) |p| {
        if (p.len > 0 and fwrite(p.ptr, 1, p.len, f) != p.len) ok = false;
    }
    return fclose(f) == 0 and ok;
}

fn place() []const u8 {
    return PLACE;
}
