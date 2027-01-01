//! PNG and JPEG files to RGBA with straight alpha, as `createImageBitmap` gives them on the web: the
//! numbers of the file with no colour conversion, and a JPEG turned as its Exif data says.
//!
//! stb_image does not check the checksums of a PNG and fills the missing part of a cut JPEG with grey.
//! So `decode` walks the whole file first. The walk also gives the size of the picture and refuses a
//! size that the bytes of the file cannot fill, before any memory is taken.

const std = @import("std");
const Allocator = std.mem.Allocator;

extern fn boink_image_decode(bytes: [*]const u8, len: c_int, width: *c_int, height: *c_int) ?[*]u8;
extern fn boink_image_decode_grey16(bytes: [*]const u8, len: c_int, width: *c_int, height: *c_int) ?[*]u16;
extern fn boink_image_free(p: ?*anyopaque) void;

/// The most pixels of a side.
pub const max_side = 16384;
/// The most pixels of a picture, 256 MB of RGBA.
pub const max_pixels = 1 << 26;

pub const Error = error{ OutOfMemory, UnknownFormat, WebP, Cut, Damaged, TooLarge, Unsupported };

pub fn message(e: Error) [:0]const u8 {
    return switch (e) {
        error.OutOfMemory => "out of memory",
        error.UnknownFormat => "not a PNG or a JPEG",
        error.WebP => "a WebP picture works on the web only",
        error.Cut => "the picture is cut off",
        error.Damaged => "the picture is damaged",
        error.TooLarge => "a picture has at most 16384 pixels on a side and 67108864 in all",
        error.Unsupported => "a form of JPEG that has no decoder here",
    };
}

pub const Picture = struct {
    width: u32,
    height: u32,
    /// Memory of the heap of image.c, 4 bytes for each pixel, the top row first.
    rgba: []u8,

    pub fn deinit(p: Picture) void {
        boink_image_free(p.rgba.ptr);
    }
};

const Head = struct { width: u32, height: u32, turn: u8 = 1 };

/// `gpa` must be the heap of image.c, because the C decoder allocates the pixels.
pub fn decode(gpa: Allocator, bytes: []const u8) Error!Picture {
    const head = try walk(bytes);
    var w: c_int = 0;
    var h: c_int = 0;
    const len = @as(usize, head.width) * head.height * 4;
    const rgba = (boink_image_decode(bytes.ptr, @intCast(bytes.len), &w, &h) orelse {
        // The decoder does not tell a broken file from missing memory.
        gpa.free(try gpa.alloc(u8, len));
        return error.Damaged;
    })[0..len];
    std.debug.assert(w == head.width and h == head.height);
    const p: Picture = .{ .width = head.width, .height = head.height, .rgba = rgba };
    if (head.turn == 1) return p;
    defer p.deinit();
    return turned(gpa, p, head.turn);
}

pub const Grey16 = struct {
    width: u32,
    height: u32,
    /// Memory of the heap of image.c, the top row first.
    grey: []u16,

    pub fn deinit(p: Grey16) void {
        boink_image_free(p.grey.ptr);
    }
};

/// A PNG with 16 bits for each channel. `Unsupported`: it has fewer bits. Only for a build of image.c
/// with `BOINK_IMAGE_GREY16`.
pub fn decodeGrey16(bytes: []const u8) Error!Grey16 {
    const head = try walk(bytes);
    // A PNG has the bits of a channel in byte 24.
    if (bytes[0] != 0x89 or bytes[24] != 16) return error.Unsupported;
    var w: c_int = 0;
    var h: c_int = 0;
    const grey = boink_image_decode_grey16(bytes.ptr, @intCast(bytes.len), &w, &h) orelse return error.Damaged;
    std.debug.assert(w == head.width and h == head.height);
    return .{ .width = head.width, .height = head.height, .grey = grey[0 .. @as(usize, head.width) * head.height] };
}

fn walk(bytes: []const u8) Error!Head {
    if (bytes.len > std.math.maxInt(i32)) return error.TooLarge;
    const head = if (startsWith(bytes, "\x89PNG\r\n\x1a\n"))
        try walkPng(bytes)
    else if (startsWith(bytes, "\xff\xd8\xff"))
        try walkJpeg(bytes)
    else if (startsWith(bytes, "RIFF") and bytes.len >= 12 and std.mem.eql(u8, bytes[8..12], "WEBP"))
        return error.WebP
    else
        return error.UnknownFormat;
    return head;
}

fn startsWith(bytes: []const u8, magic: []const u8) bool {
    return std.mem.startsWith(u8, bytes, magic);
}

fn big(comptime T: type, bytes: []const u8, at: usize) T {
    return std.mem.readInt(T, bytes[at..][0..@sizeOf(T)], .big);
}

fn checkSize(width: u32, height: u32) Error!void {
    if (width == 0 or height == 0) return error.Damaged;
    if (width > max_side or height > max_side or width * height > max_pixels) return error.TooLarge;
}

// ---------------------------------------------------------------- PNG

fn walkPng(bytes: []const u8) Error!Head {
    var at: usize = 8;
    var head: ?Head = null;
    // The bytes of the picture before the compression, and those of the compressed data.
    var raw: u64 = 0;
    var stored: u64 = 0;
    while (true) {
        if (bytes.len - at < 12) return error.Cut;
        const len = big(u32, bytes, at);
        if (len > bytes.len - at - 12) return error.Cut;
        const name = bytes[at + 4 ..][0..4];
        const data = bytes[at + 8 ..][0..len];
        // A chunk with a small first letter can be left out, so its checksum does not matter.
        const needed = name[0] & 0x20 == 0;
        if (needed and std.hash.Crc32.hash(bytes[at + 4 ..][0 .. 4 + len]) != big(u32, bytes, at + 8 + len)) return error.Damaged;
        if (head == null) {
            if (!std.mem.eql(u8, name, "IHDR") or len != 13) return error.Damaged;
            head = .{ .width = big(u32, data, 0), .height = big(u32, data, 4) };
            try checkSize(head.?.width, head.?.height);
            const samples: u64 = switch (data[9]) {
                0, 3 => 1,
                4 => 2,
                2 => 3,
                6 => 4,
                else => return error.Damaged,
            };
            // Each row has one byte more. An interlaced picture has more rows, so this is the least.
            raw = ((head.?.width * samples * data[8] + 7) / 8 + 1) * head.?.height;
        } else if (std.mem.eql(u8, name, "IDAT")) {
            stored += len;
        } else if (std.mem.eql(u8, name, "IEND")) {
            // No deflate stream makes more than 1,032 bytes from one.
            if (raw > stored * 1032) return error.Damaged;
            return head.?;
        }
        at += 12 + len;
    }
}

// ---------------------------------------------------------------- JPEG

fn walkJpeg(bytes: []const u8) Error!Head {
    var at: usize = 2;
    var head: ?Head = null;
    var turn: u8 = 1;
    while (true) {
        // The next marker. In the data of a scan, 0xff00 is a byte and 0xffd0 to 0xffd7 are restarts.
        at = std.mem.findScalarPos(u8, bytes, at, 0xff) orelse return error.Cut;
        while (at < bytes.len and bytes[at] == 0xff) at += 1;
        if (at == bytes.len) return error.Cut;
        const marker = bytes[at];
        at += 1;
        switch (marker) {
            0, 1, 0xd0...0xd7 => continue,
            0xd8 => return error.Damaged,
            0xd9 => {
                var h = head orelse return error.Damaged;
                // A block of 8 by 8 pixels takes at least one bit.
                if (@as(u64, h.width) * h.height / 64 > @as(u64, bytes.len) * 8) return error.Damaged;
                h.turn = turn;
                return h;
            },
            else => {},
        }
        if (bytes.len - at < 2) return error.Cut;
        const len = big(u16, bytes, at);
        if (len < 2) return error.Damaged;
        if (len > bytes.len - at) return error.Cut;
        const data = bytes[at + 2 .. at + len];
        switch (marker) {
            0xc0...0xc2 => {
                if (head != null or data.len < 6) return error.Damaged;
                head = .{ .height = big(u16, data, 1), .width = big(u16, data, 3) };
                try checkSize(head.?.width, head.?.height);
            },
            // Lossless, hierarchical and arithmetic forms.
            0xc3, 0xc5...0xc7, 0xc9...0xcb, 0xcd...0xcf => return error.Unsupported,
            0xe1 => if (startsWith(data, "Exif\x00\x00") and turn == 1) {
                turn = exifTurn(data[6..]) orelse 1;
            },
            else => {},
        }
        at += len;
    }
}

/// The orientation of a picture, 1 to 8, from the TIFF data of its Exif segment.
fn exifTurn(tiff: []const u8) ?u8 {
    if (tiff.len < 8) return null;
    const order: std.lang.Endian = if (startsWith(tiff, "MM\x00\x2a")) .big else if (startsWith(tiff, "II\x2a\x00")) .little else return null;
    const first = std.mem.readInt(u32, tiff[4..8], order);
    if (first > tiff.len - 2) return null;
    const count = std.mem.readInt(u16, tiff[first..][0..2], order);
    var at: usize = first + 2;
    for (0..count) |_| {
        if (at + 12 > tiff.len) return null;
        const entry = tiff[at..][0..12];
        // One number of 16 bits.
        if (std.mem.readInt(u16, entry[0..2], order) == 0x0112) {
            if (std.mem.readInt(u16, entry[2..4], order) != 3) return null;
            const turn = std.mem.readInt(u16, entry[8..10], order);
            return if (turn >= 1 and turn <= 8) @intCast(turn) else null;
        }
        at += 12;
    }
    return null;
}

/// The picture as it should look, from the rows of the file and its orientation.
fn turned(gpa: Allocator, p: Picture, turn: u8) Allocator.Error!Picture {
    const w: usize = p.width;
    const h: usize = p.height;
    const swaps = turn >= 5;
    const out_w = if (swaps) h else w;
    const out_h = if (swaps) w else h;
    const from: []align(1) const u32 = @ptrCast(p.rgba);
    const bytes = try gpa.alloc(u8, p.rgba.len);
    const to: []align(1) u32 = @ptrCast(bytes);
    for (0..out_h) |y| for (0..out_w) |x| {
        // The column and the row in the file.
        const a, const b = if (swaps) .{ y, x } else .{ x, y };
        const column = if (turn == 2 or turn == 3 or turn == 7 or turn == 8) w - 1 - a else a;
        const row = if (turn == 3 or turn == 4 or turn == 6 or turn == 7) h - 1 - b else b;
        to[y * out_w + x] = from[row * w + column];
    };
    return .{ .width = @intCast(out_w), .height = @intCast(out_h), .rgba = bytes };
}

/// The next smaller mip level of RGBA: each pixel is the mean of the 2 by 2 pixels above it, clamped at
/// the edge, as `halve` of hostlib/gpu/table.zig and of gpu.js. `srgb`: the mean of linear light.
pub fn halve(gpa: Allocator, above: []const u8, width: u32, height: u32, srgb: bool) Allocator.Error![]u8 {
    const w = @max(1, width / 2);
    const h = @max(1, height / 2);
    const out = try gpa.alloc(u8, @as(usize, w) * h * 4);
    for (0..h) |y| {
        const upper = above[2 * y * width * 4 ..];
        const lower = above[@min(2 * y + 1, height - 1) * width * 4 ..];
        for (0..w) |x| {
            const left = 2 * x * 4;
            const right = @min(2 * x + 1, width - 1) * 4;
            for (out[(y * w + x) * 4 ..][0..4], 0..) |*o, c| {
                const four = [4]u8{ upper[left + c], upper[right + c], lower[left + c], lower[right + c] };
                if (srgb and c < 3) {
                    var sum: f32 = 0;
                    for (four) |v| sum += linear_of[v];
                    o.* = srgb_of[@intFromFloat(@round(sum / 4 * (srgb_of.len - 1)))];
                } else o.* = @intCast((@as(u32, four[0]) + four[1] + four[2] + four[3] + 2) / 4);
            }
        }
    }
    return out;
}

const linear_of: [256]f32 = table: {
    @setEvalBranchQuota(100_000);
    var t: [256]f32 = undefined;
    for (&t, 0..) |*l, i| {
        const x = @as(f64, i) / 255;
        l.* = @floatCast(if (x <= 0.04045) x / 12.92 else pow((x + 0.055) / 1.055, 2.4));
    }
    break :table t;
};

/// Steps small enough for one level of 255 at the dark end, where the curve has a slope of 12.92.
const srgb_of: [8192]u8 = table: {
    @setEvalBranchQuota(10_000_000);
    var t: [8192]u8 = undefined;
    for (&t, 0..) |*s, i| {
        const v = @as(f64, i) / (t.len - 1);
        s.* = @intFromFloat(@round(255 * (if (v <= 0.0031308) v * 12.92 else 1.055 * pow(v, 1.0 / 2.4) - 0.055)));
    }
    break :table t;
};

fn pow(comptime x: f64, comptime y: f64) f64 {
    return @exp(y * @log(x));
}
