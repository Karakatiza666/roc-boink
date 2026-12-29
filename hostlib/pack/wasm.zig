//! The decoders for a worker of the web platform. The page writes a slice to `input(len)` and calls
//! `decode(len, size)`.
const std = @import("std");
const pack = @import("pack.zig");

const gpa = std.heap.wasm_allocator;
var scratch: ?pack.Scratch = null;
var in: []u8 = &.{};
var out: []u8 = &.{};

/// Make `buffer` at least `n` bytes long. Its old content is lost.
fn grow(buffer: *[]u8, n: usize) std.mem.Allocator.Error!void {
    if (buffer.len >= n) return;
    gpa.free(buffer.*);
    buffer.* = &.{};
    buffer.* = try gpa.alloc(u8, n);
}

/// Where the page writes a slice of `len` bytes. Null without memory.
export fn input(len: usize) ?[*]u8 {
    grow(&in, len) catch return null;
    return in.ptr;
}

/// Where the decoded bytes are, until the next call.
export fn output() [*]u8 {
    return out.ptr;
}

/// 0, or why there is no output: 1 damaged, 2 an unknown kind or version, 3 no memory.
export fn decode(len: usize, size: usize) u32 {
    if (len > in.len) return 1;
    grow(&out, size) catch return 3;
    if (scratch == null) scratch = gpa.alignedAlloc(u8, pack.scratch_align, pack.max_scratch_bytes) catch return 3;
    pack.decode(scratch.?, in[0..len], out[0..size]) catch |e| return switch (e) {
        error.Damaged => 1,
        error.Unknown => 2,
    };
    return 0;
}
