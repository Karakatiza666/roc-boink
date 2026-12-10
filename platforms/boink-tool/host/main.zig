//! The boink tool platform's host (TL1, platforms/boink-tool): boink itself as a static
//! library. Its root has `main`, so Zig's start code (std/start.zig) is in the library and
//! gives the executable its `_start`: `roc build` of the app links boink from `libhost.a`
//! and the app alone (platforms/boink-tool/main.roc `targets`). The library is built as
//! position independent with `pie`, so the start code applies the relocations of the static
//! PIE that roc links.
const std = @import("std");
const boink = @import("boink");

pub const std_options = if (@hasDecl(boink, "std_options")) boink.std_options else std.Options{};

extern fn roc_boink_tool_main(version: u32) callconv(.c) i32;

pub fn main(init: std.process.Init) !u8 {
    // The app's `main!` does nothing; the call keeps the app in the link.
    _ = roc_boink_tool_main(1);
    return boink.main(init);
}

// ---- the Roc ABI: memory and the reports of the app ----
//
// Each block has a 16-byte header with its length, so `roc_dealloc` (which gets no length)
// can free it. Roc asks for alignments of at most 16.

const header = 16;
const gpa = std.heap.page_allocator;

fn block(p: *anyopaque) []align(16) u8 {
    const base: [*]align(16) u8 = @ptrFromInt(@intFromPtr(p) - header);
    return base[0 .. @as(*usize, @ptrCast(base)).* + header];
}

export fn roc_alloc(len: usize, alignment: usize) callconv(.c) *anyopaque {
    _ = alignment;
    const b = gpa.alignedAlloc(u8, .@"16", len + header) catch crash("out of memory");
    @as(*usize, @ptrCast(b.ptr)).* = len;
    return b.ptr + header;
}

export fn roc_dealloc(p: *anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    gpa.free(block(p));
}

export fn roc_realloc(p: *anyopaque, len: usize, alignment: usize) callconv(.c) *anyopaque {
    const old = block(p);
    const q = roc_alloc(len, alignment);
    const n = @min(len, old.len - header);
    @memcpy(@as([*]u8, @ptrCast(q))[0..n], old[header..][0..n]);
    gpa.free(old);
    return q;
}

export fn roc_dbg(b: [*]const u8, l: usize) callconv(.c) void {
    std.debug.print("{s}\n", .{b[0..l]});
}

export fn roc_expect_failed(b: [*]const u8, l: usize) callconv(.c) void {
    std.debug.print("expect failed: {s}\n", .{b[0..l]});
}

export fn roc_crashed(b: [*]const u8, l: usize) callconv(.c) void {
    crash(b[0..l]);
}

fn crash(msg: []const u8) noreturn {
    std.debug.print("boink: the Roc app crashed: {s}\n", .{msg});
    std.process.exit(3);
}

// ---- the Windows entry (x64win) ----
//
// roc links an x64win app with lld-link `/subsystem:console` and no `/entry`, so lld-link
// looks for `mainCRTStartup`. Zig's start code (std/start.zig) exports its entry as
// `wWinMainCRTStartup`; this entry calls it.

comptime {
    if (@import("builtin").os.tag == .windows) @export(&mainCRTStartup, .{ .name = "mainCRTStartup" });
}

extern fn wWinMainCRTStartup() callconv(.withStackAlign(.c, 1)) noreturn;

fn mainCRTStartup() callconv(.withStackAlign(.c, 1)) noreturn {
    wWinMainCRTStartup();
}
