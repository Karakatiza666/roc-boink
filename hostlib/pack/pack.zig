//! The codecs of the engine for the slices of an asset pack (`Packed` of core `Asset`).
//!
//! A slice is one byte with its kind, one byte with the version of that kind, and the body. The
//! table `decoders` has one row for each pair that this host reads. A coder that changes gets a new
//! version and a new row, and the old row stays, so old packs still load.
//!
//! To add a kind: write its decoder in a file of its own, add a row here and samples to
//! `samples.zig`. The tests then check it with damaged input and on wasm.
const std = @import("std");
const lz = @import("lz.zig");

/// The numbers are in the packs. Do not change or reuse one.
pub const Kind = enum(u8) {
    /// Any bytes.
    bytes = 1,
    /// Tiles of a picture with loss: colour, normals, masks.
    picture = 2,
    /// A picture without loss.
    pixels = 3,
    /// Vertices and indices.
    mesh = 4,
    /// Joints and keys.
    motion = 5,
    sound = 6,
    /// The heights of a terrain.
    heights = 7,
    _,
};

pub const Error = error{
    /// The body is not what the encoder writes.
    Damaged,
    /// No row for this kind and version: the pack is newer than the host.
    Unknown,
};

pub const scratch_align: std.mem.Alignment = .@"16";
pub const Scratch = []align(scratch_align.toByteUnits()) u8;

/// `decode` fills all of `out` or gives `Damaged`. It takes no memory but `scratch`, whose content is
/// undefined, uses no floats, and reads and writes only inside of the slices for any `in`.
pub const Decoder = struct {
    kind: Kind,
    version: u8,
    scratch_bytes: usize,
    decode: *const fn (scratch: Scratch, in: []const u8, out: []u8) error{Damaged}!void,
};

pub const decoders = [_]Decoder{
    .{ .kind = .bytes, .version = 1, .scratch_bytes = @sizeOf(lz.Model), .decode = decodeBytes },
};

pub const head_bytes = 2;

/// The scratch memory that is enough for each decoder.
pub const max_scratch_bytes = blk: {
    var most: usize = 0;
    for (decoders) |d| most = @max(most, d.scratch_bytes);
    break :blk most;
};

pub const Slice = struct { decoder: *const Decoder, body: []const u8 };

/// The decoder of a slice, and the bytes for it.
pub fn open(slice: []const u8) Error!Slice {
    if (slice.len < head_bytes) return error.Damaged;
    for (&decoders) |*d| {
        if (@backingInt(d.kind) == slice[0] and d.version == slice[1]) return .{ .decoder = d, .body = slice[head_bytes..] };
    }
    return error.Unknown;
}

/// Decode a whole slice. `out.len` is the `size` of the slice in the pack index.
pub fn decode(scratch: Scratch, slice: []const u8, out: []u8) Error!void {
    const s = try open(slice);
    std.debug.assert(scratch.len >= s.decoder.scratch_bytes);
    try s.decoder.decode(scratch[0..s.decoder.scratch_bytes], s.body, out);
}

fn decodeBytes(scratch: Scratch, in: []const u8, out: []u8) error{Damaged}!void {
    comptime std.debug.assert(@alignOf(lz.Model) <= scratch_align.toByteUnits());
    return lz.decode(@ptrCast(scratch.ptr), in, out);
}

/// A slice with its head. The caller frees it.
pub fn wrap(gpa: std.mem.Allocator, kind: Kind, version: u8, body: []const u8) std.mem.Allocator.Error![]u8 {
    const out = try gpa.alloc(u8, head_bytes + body.len);
    out[0] = @backingInt(kind);
    out[1] = version;
    @memcpy(out[head_bytes..], body);
    return out;
}

pub fn packBytes(gpa: std.mem.Allocator, in: []const u8) std.mem.Allocator.Error![]u8 {
    const body = try lz.encode(gpa, in);
    defer gpa.free(body);
    return wrap(gpa, .bytes, 1, body);
}
