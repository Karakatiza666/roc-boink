//! The C table `boink_packs_api`: the decoders of asset packs (hostlib/pack) and of PNG and JPEG files (image.zig). It is
//! a library of its own, `libboink_packs`, so only an app that opens assets has it. Its one user is `libboink_media`,
//! which finds it with find.zig.

pub const version: u32 = 1;

pub const Problem = enum(u32) { ok, damaged, too_new, no_memory, wrong_size, stopped, _ };

/// A size in texels, as `Shape` of hostlib/pack/texture.zig.
pub const Shape = extern struct { width: u32, height: u32, levels: u32 };

/// The numbers of `Format` in hostlib/pack/blocks.zig.
pub const Format = enum(u32) { bc7, bc5, astc, eac_rg11, _ };

/// `why` is the text of the status, for as long as the library is open. `rgba` is from `malloc`, and the caller frees it.
pub const Picture = extern struct { status: u32 = 200, why: [*:0]const u8 = "", width: u32 = 0, height: u32 = 0, rgba: ?[*]u8 = null };

pub const Api = extern struct {
    version: u32 = version,
    /// The tests look for this text in a linked app.
    mark: [*:0]const u8 = "boink:libboink_packs",
    /// Fills `out` with the decoded bytes of a packed slice.
    unpack: *const fn (in: [*]const u8, len: usize, out: [*]u8, out_len: usize) callconv(.c) Problem,
    /// The blocks of all levels of a packed picture, the largest first. `out` is from `malloc`, and the caller frees it. It
    /// stops when `stop` is not 0.
    texture: *const fn (in: [*]const u8, len: usize, shape: *const Shape, format: Format, stop: *const u8, out: *?[*]u8, out_len: *usize) callconv(.c) Problem,
    /// A PNG or JPEG file to RGBA.
    picture: *const fn (file: [*]const u8, len: usize, out: *Picture) callconv(.c) void,
};
