//! The codecs of the engine for the slices of an asset pack (`Packed` of core `Asset`).
//!
//! A slice is one byte with its kind, one byte with the version of that kind, and the body. The
//! table `decoders` has one row for each pair that this host reads. A coder that changes gets a new
//! version and a new row, and the old row stays, so old packs still load. When the engine cannot use what
//! the old version gives, as after a change of the vertex, its index of the packs gets a new version
//! too, and the old row goes.
//!
//! To add a kind: write its decoder in a file of its own, add a row here and samples to
//! `samples.zig`. The tests then check it with damaged input and on wasm.
const std = @import("std");
const root = @import("root");
const lz = @import("lz.zig");
pub const pixels = @import("pixels.zig");
pub const picture = @import("picture.zig");
pub const picture_write = @import("picture_write.zig");
pub const texture = @import("texture.zig");
pub const blocks = @import("blocks.zig");
pub const mesh = @import("mesh.zig");
pub const motion = @import("motion.zig");
pub const heights = @import("heights.zig");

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
/// `scratch` gives the bytes of scratch memory for a body that decodes to `size` bytes. A limit must follow
/// from `size`, because the body can be damaged.
pub const Decoder = struct {
    kind: Kind,
    version: u8,
    scratch: *const fn (body: []const u8, size: usize) error{Damaged}!usize,
    decode: *const fn (memory: Scratch, in: []const u8, out: []u8) error{Damaged}!void,
};

/// The kinds that a program can read: all, or those that its root file names in `pack_kinds`.
pub const Kinds = enum { all, heights, without_heights };
pub const kinds: Kinds = if (@hasDecl(root, "pack_kinds")) root.pack_kinds else .all;

pub const decoders = switch (kinds) {
    .all => most_decoders ++ heights_decoders,
    .heights => heights_decoders,
    .without_heights => most_decoders,
};

const heights_decoders = [_]Decoder{
    .{ .kind = .heights, .version = heights.version, .scratch = heights.scratch, .decode = heights.decode },
};

const most_decoders = [_]Decoder{
    .{ .kind = .bytes, .version = 1, .scratch = always(@sizeOf(lz.Model)), .decode = decodeBytes },
    .{ .kind = .picture, .version = 1, .scratch = always(@sizeOf(picture.Work)), .decode = decodePicture },
    .{ .kind = .pixels, .version = pixels.version, .scratch = pixels.scratch, .decode = pixels.decode },
    .{ .kind = .mesh, .version = mesh.version, .scratch = mesh.scratch, .decode = mesh.decode },
    .{ .kind = .motion, .version = motion.version, .scratch = motion.scratch, .decode = motion.decode },
};

/// The text that `libboink_packs` shows to `boink build` (formats.zig): each kind and version, in the
/// order of the table.
pub const formats_mark = @import("formats.zig").mark;

comptime {
    var text: []const u8 = "boink:packs.formats=";
    for (most_decoders ++ heights_decoders, 0..) |d, k| text = text ++ std.fmt.comptimePrint("{s}{d}.{d}", .{ if (k == 0) "" else ",", @backingInt(d.kind), d.version });
    if (!std.mem.eql(u8, text ++ ";", formats_mark)) @compileError("formats.zig must say: " ++ text ++ ";");
}

pub const head_bytes = 2;

/// The scratch memory of a decoder that needs the same for each body.
fn always(comptime n: usize) *const fn ([]const u8, usize) error{Damaged}!usize {
    return struct {
        fn f(_: []const u8, _: usize) error{Damaged}!usize {
            return n;
        }
    }.f;
}

pub const Slice = struct { decoder: *const Decoder, body: []const u8 };

/// The decoder of a slice, and the bytes for it.
pub fn open(slice: []const u8) Error!Slice {
    if (slice.len < head_bytes) return error.Damaged;
    for (&decoders) |*d| {
        if (@backingInt(d.kind) == slice[0] and d.version == slice[1]) return .{ .decoder = d, .body = slice[head_bytes..] };
    }
    return error.Unknown;
}

/// The bytes of scratch memory that `decode` needs for this slice and size.
pub fn scratchFor(slice: []const u8, size: usize) Error!usize {
    const s = try open(slice);
    return s.decoder.scratch(s.body, size);
}

/// Decode a whole slice. `out.len` is the `size` of the slice in the pack index, and `scratch` has at least
/// the bytes of `scratchFor`.
pub fn decode(scratch: Scratch, slice: []const u8, out: []u8) Error!void {
    const s = try open(slice);
    std.debug.assert(scratch.len >= try s.decoder.scratch(s.body, out.len));
    try s.decoder.decode(scratch, s.body, out);
}

fn decodeBytes(scratch: Scratch, in: []const u8, out: []u8) error{Damaged}!void {
    comptime std.debug.assert(@alignOf(lz.Model) <= scratch_align.toByteUnits());
    return lz.decode(@ptrCast(scratch.ptr), in, out);
}

fn decodePicture(scratch: Scratch, in: []const u8, out: []u8) error{Damaged}!void {
    comptime std.debug.assert(@alignOf(picture.Work) <= scratch_align.toByteUnits());
    return picture.decode(@ptrCast(scratch.ptr), in, out);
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

/// `rgba` has the texels of the first level. See `picture_write.encode`.
pub fn packPicture(gpa: std.mem.Allocator, rgba: []const u8, width: u32, height: u32, levels: u32, role: picture_write.Role, effort: picture_write.Effort) std.mem.Allocator.Error![]u8 {
    const body = try picture_write.encode(gpa, rgba, width, height, levels, role, effort);
    defer gpa.free(body);
    return wrap(gpa, .picture, 1, body);
}

/// A picture without loss. `rgba` has the texels of the first level.
pub fn packPixels(gpa: std.mem.Allocator, rgba: []const u8, width: u32, height: u32, levels: u8, srgb: bool) std.mem.Allocator.Error![]u8 {
    const body = try pixels.encode(gpa, rgba, width, height, levels, srgb);
    defer gpa.free(body);
    return wrap(gpa, .pixels, pixels.version, body);
}

/// The slices of the vertices, the skinned vertices and the indices. They overlap, and have their heads.
pub fn packMesh(gpa: std.mem.Allocator, vertices: []const u8, skinned: []const u8, indices: []const u8, models: []const mesh.Model) (std.mem.Allocator.Error || error{Unfit})!mesh.Slices {
    return mesh.encode(gpa, vertices, skinned, indices, models);
}

/// The keys of the clips. The joints and the skinned vertices, as the pack has them, give the error that a
/// player sees.
pub fn packMotion(gpa: std.mem.Allocator, keys: []const u8, joints: []const u8, skinned: []const u8, models: []const motion.Model, clips: []const motion.Clip, effort: motion.Effort) (std.mem.Allocator.Error || error{Unfit})![]u8 {
    const body = try motion.encode(gpa, keys, joints, skinned, models, clips, effort);
    defer gpa.free(body);
    return wrap(gpa, .motion, motion.version, body);
}
