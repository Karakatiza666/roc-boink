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
//! The window's place is not kept (SDL places a new window), and there is no overlay: a
//! failed build's report goes to boink's terminal.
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

/// 0 nothing; 1 new markup swapped in through `swap`; 2 SIGTERM or the quit file: `save`, then end.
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
    if (std.c.getenv("BOINK_DEV_BUILD")) |b| BUILD = std.fmt.parseInt(u32, std.mem.span(b), 10) catch null;
    if (readFile(STATE)) |text| {
        defer gpa.free(text);
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "model ")) MODEL_LEN = std.fmt.parseInt(usize, line["model ".len..], 10) catch null;
        }
    }
    // A `dev-specs` there at the start is stale: boink deletes it before it starts a build.
    LAST_KEY = firstLine(&LAST_KEY_BUF) orelse "";
    os.onSignal(.TERM, &onTerm);
    boink_dev_table = &IMPL;
    say("on (state {s}, build {d})", .{ state, BUILD orelse 0 });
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
        say("model not kept: the model file has {d} bytes, the state file says {d}", .{ text.len, n });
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
    return fresh;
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
    defer gpa.free(text);
    if (text.len < key.len + 1 or !std.mem.eql(u8, text[0..key.len], key)) {
        LAST_KEY = "";
        return 0;
    }
    if (!swap(text[key.len + 1 ..])) {
        say("markup {d} does not fit build {d}", .{ seq, build });
        return 0;
    }
    swapped = true;
    say("markup {d} swapped (from {s}, build {d})", .{ seq, SPECS, build });
    return 1;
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
    var buf: [64]u8 = undefined;
    const line = if (len) |n| std.fmt.bufPrint(&buf, "model {d}\n", .{n}) catch "" else "";
    _ = writeFile(STATE, line);
    say("state saved ({s})", .{if (len != null) "with the model" else "no model"});
}
