//! The boink plugin platform's host (PL1): the runner that boink builds from an app's
//! `Build.roc`. It moves protocol lines (zig/boink/src/plugin.zig) between boink and the
//! Roc side (platforms/plugin/main.roc), gives Roc its memory, and ends the runner with
//! one reply line when Roc crashes or when the memory limit is reached.
//!
//! No C library: the host has its own start code and its own allocator over mmap, so
//! `roc build` links the runner as one static executable (a static PIE, target x64musl)
//! from `libhost.a` and the app (platforms/plugin/main.roc `targets`). A static PIE has no
//! loader, so the start code applies the runner's own relocations. Linux x86_64 only in
//! version 1.
//!
//! | Event                          | Reply line                                   | Exit |
//! |--------------------------------|----------------------------------------------|------|
//! | end of the input, or `finish`  | (Roc's own)                                  | 0    |
//! | `crash` in a hook, an overflow | `{"ok":false,"crash":"<roc's text>"}`        | 3    |
//! | more live memory than mem_max  | `{"ok":false,"limit":"memory"}`              | 4    |
//!
//! boink sets the time and output limits per request and stops the runner by its PID.
//!
//! The web's export platform (platforms/web/export.roc) has this host too, through
//! platforms/web/host/export.zig.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const abi = @import("roc_platform_abi.zig");

comptime {
    if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64) @compileError("the plugin host is for x86_64 Linux");
}

/// A panic of the host (a bug here, not in a plugin): the same as a crash, so boink reports it.
pub const panic = std.debug.FullPanic(struct {
    fn f(msg: []const u8, _: ?usize) noreturn {
        fail("crash", msg, 3);
    }
}.f);

/// The live memory of the runner, at most (design 7: the memory cap of the runner).
pub const mem_max: usize = 1 << 30;

// ---- output ----

fn out(fd: i32, b: []const u8) void {
    var rest = b;
    while (rest.len > 0) {
        const n: isize = @bitCast(linux.write(fd, rest.ptr, rest.len));
        if (n < 0 and n != -@as(isize, @backingInt(linux.E.INTR))) return;
        if (n > 0) rest = rest[@intCast(n)..];
    }
}

fn exit(code: u8) noreturn {
    linux.exit_group(code);
}

/// `{"ok":false,"<key>":"<text>"}` and a newline on stdout, then the exit.
pub fn fail(key: []const u8, text: []const u8, code: u8) noreturn {
    var buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    w.print("{{\"ok\":false,\"{s}\":", .{key}) catch {};
    // The text is cut to fit the buffer; a reply line is never cut.
    std.json.Stringify.value(text[0..@min(text.len, 3000)], .{}, &w) catch {};
    w.writeAll("}\n") catch {};
    out(1, w.buffered());
    exit(code);
}

// ---- memory ----
//
// Blocks of 16 << k bytes (k < classes) come from free lists, refilled from 1 MiB chunks;
// a larger block is its own mmap. Each block has a 16-byte header with its size, so
// `roc_dealloc` (which gets no size) can free it. Roc asks for alignments of at most 16.

const header = 16;
const classes = 13; // 16 B to 64 KiB
const chunk = 1 << 20;

var free_lists: [classes]?*FreeBlock = @splat(null);
var chunk_at: [*]u8 = undefined;
var chunk_left: usize = 0;
var live: usize = 0;

const FreeBlock = struct { next: ?*FreeBlock };

fn mmap(len: usize) [*]u8 {
    const r = linux.mmap(null, len, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    if (@as(isize, @bitCast(r)) < 0) fail("limit", "memory", 4);
    return @ptrFromInt(r);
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
                chunk_at = mmap(chunk);
                chunk_left = chunk;
            }
            base = chunk_at;
            chunk_at += size;
            chunk_left -= size;
        }
    } else base = mmap(size);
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
    } else _ = linux.munmap(base, size);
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
    out(2, b[0..l]);
    out(2, "\n");
}
export fn roc_expect_failed(b: [*]const u8, l: usize) callconv(.c) void {
    out(2, "expect failed: ");
    out(2, b[0..l]);
    out(2, "\n");
}
export fn roc_crashed(b: [*]const u8, l: usize) callconv(.c) void {
    fail("crash", b[0..l], 3);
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

// ---- the lines ----

/// Bytes read from stdin and not yet given to Roc; lives in `alloc`'s memory.
var in_buf: [*]u8 = undefined;
var in_cap: usize = 0;
var in_len: usize = 0;
var in_eof = false;

export fn roc_read_line() callconv(.c) abi.RocStr {
    while (true) {
        if (std.mem.indexOfScalar(u8, in_buf[0..in_len], '\n')) |nl| {
            const line = abi.RocStr.fromSlice(in_buf[0..nl], &host);
            std.mem.copyForwards(u8, in_buf[0 .. in_len - nl - 1], in_buf[nl + 1 .. in_len]);
            in_len -= nl + 1;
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
        const n: isize = @bitCast(linux.read(0, in_buf + in_len, in_cap - in_len));
        if (n == -@as(isize, @backingInt(linux.E.INTR))) continue;
        if (n <= 0) in_eof = true else in_len += @intCast(n);
    }
}

export fn roc_write_line(s: abi.RocStr) callconv(.c) void {
    out(1, s.asSlice());
    out(1, "\n");
    s.decref(&host);
}

extern fn roc_plugin_main(version: u32) callconv(.c) i32;

/// The protocol version that boink and this host speak (zig/boink/src/plugin.zig).
const protocol = 1;

fn start(sp: [*]const usize) callconv(.c) noreturn {
    relocate(sp);
    const code = roc_plugin_main(protocol);
    exit(@intCast(code & 0xff));
}

/// The relocations of a static PIE, which no loader applies (std.pie.relocate, as Zig's own
/// start code does). It touches no global before they are applied. SP is the entry stack:
/// argc, argv, envp, then the auxiliary vector with the program headers. A runner with an
/// interpreter (PT_INTERP) was relocated by its loader.
fn relocate(sp: [*]const usize) void {
    @setRuntimeSafety(false);
    var p = sp + 1 + sp[0] + 1;
    while (p[0] != 0) p += 1;
    const auxv: [*]const std.elf.Auxv = @ptrCast(@alignCast(p + 1));
    var at_phdr: usize = 0;
    var at_phnum: usize = 0;
    var i: usize = 0;
    while (auxv[i].a_type != std.elf.AT.NULL) : (i += 1) {
        switch (auxv[i].a_type) {
            std.elf.AT.PHDR => at_phdr = auxv[i].a_un.a_val,
            std.elf.AT.PHNUM => at_phnum = auxv[i].a_un.a_val,
            else => {},
        }
    }
    const phdrs = @as([*]const std.elf.ElfN.Phdr, @ptrFromInt(at_phdr))[0..at_phnum];
    for (phdrs) |*ph| if (ph.type == .INTERP) return;
    std.pie.relocate(phdrs);
}

// The program's entry: no C library, so no crt1.o. The entry stack goes to `start`, and the
// stack is aligned for the call. (A test binary has the test runner's entry.)
comptime {
    if (!builtin.is_test) @export(&entry, .{ .name = "_start" });
}

fn entry() callconv(.naked) noreturn {
    asm volatile (
        \\ xorl %%ebp, %%ebp
        \\ movq %%rsp, %%rdi
        \\ andq $-16, %%rsp
        \\ callq %[start:P]
        :
        : [start] "X" (&start),
    );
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
