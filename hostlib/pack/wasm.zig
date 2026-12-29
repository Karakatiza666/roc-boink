//! The decoders for a worker of the web platform. The page writes a slice to `input(len)` and calls
//! `decode(len, size)`, or `tiles(len, first, count)` for a part of a picture.
const std = @import("std");
const pack = @import("pack.zig");

const gpa = std.heap.wasm_allocator;
var scratch: Memory = .{};
var in: Memory = .{};
var out: Memory = .{};
var made: usize = 0;

const Memory = struct {
    bytes: pack.Scratch = &.{},

    /// Makes `bytes` at least `n` long. The old content is lost.
    fn grow(m: *Memory, n: usize) std.mem.Allocator.Error!void {
        if (m.bytes.len >= n) return;
        gpa.free(m.bytes);
        m.bytes = &.{};
        m.bytes = try gpa.alignedAlloc(u8, pack.scratch_align, n);
    }
};

/// Where the page writes a slice of `len` bytes. Null without memory.
export fn input(len: usize) ?[*]u8 {
    in.grow(len) catch return null;
    return in.bytes.ptr;
}

/// Where the decoded bytes are, until the next call.
export fn output() [*]u8 {
    return out.bytes.ptr;
}
/// The bytes that the last call of `tiles` made.
export fn output_len() usize {
    return made;
}

/// 0, or why there is no output: 1 damaged, 2 an unknown kind or version, 3 no memory.
export fn decode(len: usize, size: usize) u32 {
    return if (len > in.bytes.len) 1 else codeOf(decodeSlice(in.bytes[0..len], size));
}

/// As `decode`, for `texture.Tiles`.
export fn tiles(len: usize, first: usize, count: usize) u32 {
    return if (len > in.bytes.len) 1 else codeOf(decodeTiles(in.bytes[0..len], first, count));
}

const Error = pack.Error || std.mem.Allocator.Error;

fn codeOf(result: Error!void) u32 {
    result catch |e| return switch (e) {
        error.Damaged => 1,
        error.Unknown => 2,
        error.OutOfMemory => 3,
    };
    return 0;
}

fn decodeTiles(slice: []const u8, first: usize, count: usize) Error!void {
    comptime std.debug.assert(@alignOf(pack.picture.Work) <= pack.scratch_align.toByteUnits());
    try scratch.grow(@sizeOf(pack.picture.Work));
    const work: *pack.picture.Work = @ptrCast(scratch.bytes.ptr);
    const some: pack.texture.Tiles = try .open(gpa, work, slice, .{ .first = first, .count = count });
    defer some.deinit(gpa);
    made = some.bytes();
    try out.grow(made);
    try some.write(work, out.bytes[0..made]);
}

fn decodeSlice(slice: []const u8, size: usize) Error!void {
    try scratch.grow(try pack.scratchFor(slice, size));
    try out.grow(size);
    try pack.decode(scratch.bytes, slice, out.bytes[0..size]);
}
