//! The boink plugin platform's host (PL1): the runner that boink builds from an app's
//! `Build.roc`. It moves protocol lines and raw bytes (zig/boink/src/plugin.zig) between boink and the
//! Roc side (platforms/plugin/main.roc), gives Roc its memory, and ends the runner with
//! one reply line when Roc crashes or when the memory limit is reached.
//!
//! No C library: the host has its own allocator over pages, and its system calls are in
//! sys.zig. Zig's start code is in the library (`main`), so `roc build` links the runner as
//! one static executable (a static PIE) from `libhost.a` and the app
//! (platforms/plugin/main.roc `targets`). Roc runs on a thread with a stack of `stackSize`,
//! so each system has the same limit of recursion.
//!
//! | Event                          | Reply line                                   | Exit |
//! |--------------------------------|----------------------------------------------|------|
//! | end of the input, or `finish`  | (Roc's own)                                  | 0    |
//! | `crash` in a hook, an overflow | `{"ok":false,"crash":"<roc's text>"}`        | 3    |
//! | more live memory than mem_max  | `{"ok":false,"limit":"memory"}`              | 4    |
//!
//! The host itself answers a line `{"op":"pack",..}`: it runs an encoder of asset packs
//! (hostlib/pack/tool.zig) on the bytes after the line, and replies with one blob.
//!
//! boink sets the time and output limits per request and stops the runner by its PID.
//!
//! The web's export platform (platforms/web/export.roc) has this host too, through
//! platforms/web/host/export.zig.
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("roc_platform_abi.zig");
const sys = @import("sys.zig");
const pack_tool = @import("pack_tool");

/// A panic of the host (a bug here, not in a plugin): the same as a crash, so boink reports it.
pub const panic = std.debug.FullPanic(struct {
    fn f(msg: []const u8, _: ?usize) noreturn {
        fail("crash", msg, 3);
    }
}.f);

/// No signal handler and no signal stack of Zig's start code: a stack overflow ends the
/// runner with no reply, and boink reports the signal.
pub const std_options: std.Options = .{
    .enable_segfault_handler = false,
    .signal_stack_size = null,
};

/// The stack of the thread that runs Roc, at least. On Linux and macOS a larger soft stack
/// limit (`ulimit -s`) gives a larger stack (`stackSize`), as the main thread of the process
/// has. Windows has no such limit: 8 MiB there.
///
/// Roc's code has stack probes (each 4 KiB of a large frame is touched in order), so the
/// guard page below the stack stops an overflow on each target.
pub const stack_size: usize = 8 << 20;

/// The stack of the thread that runs Roc: `stack_size`, or the soft stack limit when it is
/// larger and finite.
pub fn stackSize(limit: ?usize) usize {
    const want = @max(stack_size, limit orelse 0);
    // A whole number of 64 KiB, so each system takes it as it is.
    return std.mem.alignForward(usize, want, 64 << 10);
}

/// The live memory of the runner, at most (design 7: the memory cap of the runner).
pub const mem_max: usize = 1 << 30;

// ---- output ----

/// `{"ok":false,"<key>":"<text>"}` and a newline on stdout, then the exit.
pub fn fail(key: []const u8, text: []const u8, code: u8) noreturn {
    var buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    w.print("{{\"ok\":false,\"{s}\":", .{key}) catch {};
    // The text is cut to fit the buffer; a reply line is never cut.
    std.json.Stringify.value(text[0..@min(text.len, 3000)], .{}, &w) catch {};
    w.writeAll("}\n") catch {};
    sys.write(.stdout, w.buffered());
    sys.exit(code);
}

// ---- memory ----
//
// Blocks of 16 << k bytes (k < classes) come from free lists, refilled from 1 MiB chunks;
// a larger block is its own pages. Each block has a 16-byte header with its size, so
// `roc_dealloc` (which gets no size) can free it. Roc asks for alignments of at most 16.

const header = 16;
const classes = 13; // 16 B to 64 KiB
const chunk = 1 << 20;

var free_lists: [classes]?*FreeBlock = @splat(null);
var chunk_at: [*]u8 = undefined;
var chunk_left: usize = 0;
var live: usize = 0;

const FreeBlock = struct { next: ?*FreeBlock };

fn pages(len: usize) [*]u8 {
    return sys.pages(len) orelse fail("limit", "memory", 4);
}

fn classOf(total: usize) ?usize {
    var k: usize = 0;
    while (k < classes) : (k += 1) if (total <= (@as(usize, 16) << @intCast(k))) return k;
    return null;
}

fn alloc(len: usize) [*]u8 {
    // A length near the top of usize is past the limit (and would overflow below).
    if (len > mem_max) fail("limit", "memory", 4);
    const total = len + header;
    const k = classOf(total);
    const size = if (k) |c| @as(usize, 16) << @intCast(c) else std.mem.alignForward(usize, total, 4096);
    // The limit before the memory is taken: one request past it fails, however large.
    if (size > mem_max - live) fail("limit", "memory", 4);
    live += size;
    var base: [*]u8 = undefined;
    if (k) |c| {
        if (free_lists[c]) |b| {
            free_lists[c] = b.next;
            base = @ptrCast(b);
        } else {
            if (chunk_left < size) {
                chunk_at = pages(chunk);
                chunk_left = chunk;
            }
            base = chunk_at;
            chunk_at += size;
            chunk_left -= size;
        }
    } else base = pages(size);
    @as(*usize, @ptrCast(@alignCast(base))).* = size;
    return base + header;
}

fn sizeOf(p: [*]u8) usize {
    return @as(*usize, @ptrCast(@alignCast(p - header))).*;
}

fn dealloc(p: [*]u8) void {
    const base = p - header;
    const size = sizeOf(p);
    live -= size;
    if (classOf(size)) |c| {
        const b: *FreeBlock = @ptrCast(@alignCast(base));
        b.next = free_lists[c];
        free_lists[c] = b;
    } else sys.unpages(base, size);
}

export fn roc_alloc(len: usize, alignment: usize) callconv(.c) *anyopaque {
    _ = alignment;
    return alloc(len);
}
export fn roc_dealloc(p: *anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    dealloc(@ptrCast(p));
}
export fn roc_realloc(p: *anyopaque, len: usize, alignment: usize) callconv(.c) *anyopaque {
    _ = alignment;
    const old: [*]u8 = @ptrCast(p);
    const have = sizeOf(old) - header;
    if (len <= have) return p;
    const new = alloc(len);
    @memcpy(new[0..have], old[0..have]);
    dealloc(old);
    return new;
}
export fn roc_dbg(b: [*]const u8, l: usize) callconv(.c) void {
    sys.write(.stderr, b[0..l]);
    sys.write(.stderr, "\n");
}
export fn roc_expect_failed(b: [*]const u8, l: usize) callconv(.c) void {
    sys.write(.stderr, "expect failed: ");
    sys.write(.stderr, b[0..l]);
    sys.write(.stderr, "\n");
}
export fn roc_crashed(b: [*]const u8, l: usize) callconv(.c) void {
    fail("crash", b[0..l], 3);
}

/// The memory of the runner for Zig code. A block of `alloc` has the alignment 16, so a larger one
/// is made with room before it, and the start of the block lies just before the memory.
const zig_memory: std.mem.Allocator = .{ .ptr = undefined, .vtable = &.{ .alloc = zAlloc, .resize = zResize, .remap = zRemap, .free = zFree } };

fn zAlloc(_: *anyopaque, len: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
    const ahead = @max(alignment.toByteUnits(), header);
    const block = alloc(len + ahead);
    const at = std.mem.alignForward(usize, @intFromPtr(block) + @sizeOf(usize), ahead);
    @as(*[*]u8, @ptrFromInt(at - @sizeOf(usize))).* = block;
    return @ptrFromInt(at);
}
fn zResize(_: *anyopaque, memory: []u8, _: std.mem.Alignment, len: usize, _: usize) bool {
    return len <= memory.len;
}
fn zRemap(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) ?[*]u8 {
    return null;
}
fn zFree(_: *anyopaque, memory: []u8, _: std.mem.Alignment, _: usize) void {
    dealloc(@as(*[*]u8, @ptrFromInt(@intFromPtr(memory.ptr) - @sizeOf(usize))).*);
}

fn hAlloc(_: *abi.RocHost, len: usize, alignment: usize) callconv(.c) *anyopaque {
    return roc_alloc(len, alignment);
}
fn hDealloc(_: *abi.RocHost, p: *anyopaque, alignment: usize) callconv(.c) void {
    roc_dealloc(p, alignment);
}
fn hRealloc(_: *abi.RocHost, p: *anyopaque, len: usize, alignment: usize) callconv(.c) *anyopaque {
    return roc_realloc(p, len, alignment);
}
fn hDbg(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_dbg(b, l);
}
fn hExpect(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_expect_failed(b, l);
}
fn hCrashed(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_crashed(b, l);
}

var host: abi.RocHost = .{
    .env = undefined,
    .roc_alloc = hAlloc,
    .roc_dealloc = hDealloc,
    .roc_realloc = hRealloc,
    .roc_dbg = hDbg,
    .roc_expect_failed = hExpect,
    .roc_crashed = hCrashed,
};

// ---- the lines and the bytes ----

/// Bytes read from stdin and not yet given to Roc; lives in `alloc`'s memory.
var in_buf: [*]u8 = undefined;
var in_cap: usize = 0;
var in_len: usize = 0;
var in_eof = false;

export fn roc_read_line() callconv(.c) abi.RocStr {
    while (true) {
        if (std.mem.indexOfScalar(u8, in_buf[0..in_len], '\n')) |nl| {
            if (std.mem.startsWith(u8, in_buf[0..nl], pack_line)) {
                answerPack(nl);
                continue;
            }
            const line = abi.RocStr.fromSlice(in_buf[0..nl], &host);
            dropInput(nl + 1);
            return line;
        }
        if (in_eof) {
            // The last line has no newline: it is a line; then the end.
            const line = abi.RocStr.fromSlice(in_buf[0..in_len], &host);
            in_len = 0;
            return line;
        }
        if (in_len == in_cap) {
            const cap = @max(in_cap * 2, 1 << 16);
            const grown = alloc(cap);
            if (in_cap > 0) {
                @memcpy(grown[0..in_len], in_buf[0..in_len]);
                dealloc(in_buf);
            }
            in_buf = grown;
            in_cap = cap;
        }
        const n = sys.read(in_buf[in_len..in_cap]);
        if (n <= 0) in_eof = true else in_len += @intCast(n);
    }
}

/// Removes the first `n` bytes of `in_buf`.
fn dropInput(n: usize) void {
    std.mem.copyForwards(u8, in_buf[0 .. in_len - n], in_buf[n..in_len]);
    in_len -= n;
}

const Bytes = abi.RocListWith(u8, false);

export fn roc_read_bytes(len: u64) callconv(.c) Bytes {
    if (len > mem_max) fail("limit", "memory", 4);
    var list = Bytes.allocate(@intCast(len), &host);
    if (len > 0) list.length = readBytes(list.elements_ptr.?[0..@intCast(len)]);
    return list;
}

/// Fills `out` from the input. Less only at its end.
fn readBytes(out: []u8) usize {
    // What came with the line, then the rest with no copy.
    var have = @min(in_len, out.len);
    @memcpy(out[0..have], in_buf[0..have]);
    dropInput(have);
    while (have < out.len and !in_eof) {
        const n = sys.read(out[have..]);
        if (n <= 0) in_eof = true else have += @intCast(n);
    }
    return have;
}

/// How boink writes a request for an encoder (zig/boink/src/plugin.zig `PackRequest`).
const pack_line = "{\"op\":\"pack\",";

/// Runs the encoder of the request in the first `line_len` bytes of the input.
fn answerPack(line_len: usize) void {
    var arena_state: std.heap.ArenaAllocator = .init(zig_memory);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const Request = struct { args: []const []const u8, blobs: [1]usize };
    const parsed = std.json.parseFromSliceLeaky(Request, arena, in_buf[0..line_len], .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
    dropInput(line_len + 1);
    const request = parsed catch return refusePack("The plugin runner cannot read the `pack` request.");
    if (request.blobs[0] > mem_max) fail("limit", "memory", 4);
    const input = arena.alloc(u8, request.blobs[0]) catch fail("limit", "memory", 4);
    _ = readBytes(input);
    const output = pack_tool.run(arena, request.args, input) catch |e| return switch (e) {
        error.OutOfMemory => fail("limit", "memory", 4),
        error.Unknown => refusePack("The plugin runner has no encoder with these arguments."),
        error.OtherForm => refusePack(std.fmt.comptimePrint("The host reads form {d} of the input of its encoders, and the package gltf writes another one. Take host and package from one release, or build the host again: zig build host boink plugin-host", .{pack_tool.form})),
        error.BadInput => refusePack("The input of the encoder does not have the form of hostlib/pack/tool.zig."),
    };
    var buf: [64]u8 = undefined;
    sys.write(.stdout, std.fmt.bufPrint(&buf, "{{\"ok\":true,\"blobs\":[{d}]}}\n", .{output.len}) catch unreachable);
    sys.write(.stdout, output);
}

fn refusePack(comptime text: []const u8) void {
    sys.write(.stdout, "{\"ok\":false,\"error\":\"" ++ text ++ "\"}\n");
}

export fn roc_write_bytes(bytes: Bytes) callconv(.c) void {
    sys.write(.stdout, bytes.items());
    bytes.decref(&host);
}

export fn roc_write_line(s: abi.RocStr) callconv(.c) void {
    sys.write(.stdout, s.asSlice());
    sys.write(.stdout, "\n");
    s.decref(&host);
}

extern fn roc_plugin_main(version: u32) callconv(.c) i32;

/// The protocol version that boink and this host speak (zig/boink/src/plugin.zig).
const protocol = 2;

/// The entry of Zig's start code on Linux and macOS. (A test binary has the test runner's
/// entry.)
pub fn main() void {
    start();
}

/// The entry on Windows. roc links an x64win program with lld-link `/subsystem:console` and
/// no `/entry`, so lld-link looks for `mainCRTStartup`. Zig's Windows start code is not used:
/// it calls ntdll, and the runner imports kernel32 only.
fn mainCRTStartup() callconv(.withStackAlign(.c, 1)) noreturn {
    start();
}

/// A `wWinMainCRTStartup` in the root stops std/start.zig from exporting its own Windows entry
/// (see `mainCRTStartup`). Nothing exports or calls it.
pub const wWinMainCRTStartup = mainCRTStartup;

comptime {
    if (builtin.os.tag == .windows) @export(&mainCRTStartup, .{ .name = "mainCRTStartup" });
}

fn start() noreturn {
    if (!sys.runThread(stackSize(sys.stackLimit()), run)) fail("crash", "the runner cannot start its thread", 3);
    // `run` ends the process.
    sys.exit(3);
}

fn run() noreturn {
    const code = roc_plugin_main(protocol);
    sys.exit(@intCast(code & 0xff));
}

test "stackSize: 8 MiB at least, or the soft limit" {
    try std.testing.expectEqual(@as(usize, 8 << 20), stackSize(null));
    try std.testing.expectEqual(@as(usize, 8 << 20), stackSize(4 << 20));
    try std.testing.expectEqual(@as(usize, 64 << 20), stackSize(64 << 20));
    try std.testing.expectEqual(@as(usize, (64 << 20) + (64 << 10)), stackSize((64 << 20) + 1));
}

test "zig_memory: each alignment, and all bytes back" {
    const before = live;
    for ([_]std.mem.Alignment{ .@"1", .@"16", .@"32", .@"64" }) |a| for ([_]usize{ 1, 100, 70_000 }) |len| {
        const p = zig_memory.rawAlloc(len, a, 0).?;
        try std.testing.expect(a.check(@intFromPtr(p)));
        @memset(p[0..len], 1);
        zig_memory.rawFree(p[0..len], a, 0);
    };
    try std.testing.expectEqual(before, live);
}

test "the allocator: classes, reuse, large blocks, live bytes" {
    const before = live;
    const a = alloc(10);
    try std.testing.expectEqual(@as(usize, 32), sizeOf(a));
    dealloc(a);
    const b = alloc(12);
    try std.testing.expectEqual(a, b);
    const big = alloc(200_000);
    try std.testing.expect(sizeOf(big) >= 200_016);
    big[199_999] = 1;
    dealloc(big);
    dealloc(b);
    try std.testing.expectEqual(before, live);
}
