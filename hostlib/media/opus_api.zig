//! The C table `boink_opus_api`: the decoder for the Opus sounds of asset packs (hostlib/opus/slice.zig). It is a
//! library of its own, `libboink_opus`, so only an app with such sounds has it.

pub const version: u32 = 1;

pub const Info = extern struct {
    /// Why `open` gave null.
    fault: enum(u32) { damaged, memory, cut, _ } = .damaged,
    channels: u32 = 0,
    rate: u32 = 0,
    frames: u32 = 0,
    /// The part that a loop repeats.
    loop_start: u32 = 0,
    loop_end: u32 = 0,
};

/// A decoder belongs to one thread at a time.
pub const Api = extern struct {
    version: u32 = version,
    /// apk.sh and ios.sh look for this text in a linked app.
    mark: [*:0]const u8 = "boink:libboink_opus",
    /// `bytes` must live as long as the decoder, and as those that `again` makes from it.
    open: *const fn (bytes: [*]const u8, len: usize, info: *Info) callconv(.c) ?*anyopaque,
    /// Another decoder at the start of the same sound.
    again: *const fn (d: *anyopaque) callconv(.c) ?*anyopaque,
    close: *const fn (d: *anyopaque) callconv(.c) void,
    /// The next interleaved frames. Less than `frames` only at the end, and -1 for a damaged sound.
    read: *const fn (d: *anyopaque, out: [*]i16, frames: u32) callconv(.c) i32,
    /// 0 for a damaged sound.
    seek: *const fn (d: *anyopaque, frame: u32) callconv(.c) u32,
};
