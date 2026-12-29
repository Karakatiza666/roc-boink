//! A slice of the kind `picture` as the blocks of a GPU format, for hosts that make them on the CPU. The web
//! host makes them in shaders (platforms/web/www/blocks.js), from the texels of `Tiles`.
//!
//! It works in tiles, so it needs little memory besides the blocks.
const std = @import("std");
const pack = @import("pack.zig");
const picture = @import("picture.zig");
const blocks = @import("blocks.zig");

pub const Error = pack.Error || std.mem.Allocator.Error || error{
    /// The picture has another size or other levels than the texture.
    WrongSize,
    Stopped,
};

/// Up to this level, a tile makes its own part of each level. There a tile has 8 x 8 texels, so each of its
/// blocks has texels of one tile. The smaller levels come from the whole of this one.
const last_tile_level = 5;

pub const Shape = struct {
    width: u32,
    height: u32,
    levels: u32,

    fn blocksAcross(s: Shape, level: usize) usize {
        return (picture.side(s.width, level) + 3) / 4;
    }
    fn blocksDown(s: Shape, level: usize) usize {
        return (picture.side(s.height, level) + 3) / 4;
    }
    pub fn texels(s: Shape) usize {
        var sum: usize = 0;
        for (0..s.levels) |l| sum += @as(usize, picture.side(s.width, l)) * picture.side(s.height, l);
        return sum;
    }
    pub fn bytes(s: Shape) usize {
        var sum: usize = 0;
        for (0..s.levels) |l| sum += s.blocksAcross(l) * s.blocksDown(l) * @sizeOf(blocks.Block);
        return sum;
    }
};

/// The RGBA8 texels of some tiles of a slice of the kind `picture`, one tile after another.
pub const Tiles = struct {
    picture: picture.Picture,
    first: usize,
    count: usize,

    /// `work` must stay in its place until the last `write`.
    pub fn open(work: *picture.Work, slice: []const u8, first: usize, count: usize) pack.Error!Tiles {
        const s = try pack.open(slice);
        if (s.decoder.kind != .picture) return error.Unknown;
        const pic = try picture.Picture.open(s.body, &work.tables);
        const all = pic.p.tiles();
        if (first > all or count > all - first) return error.Damaged;
        return .{ .picture = pic, .first = first, .count = count };
    }

    pub fn bytes(t: *const Tiles) usize {
        var sum: usize = 0;
        for (t.first..t.first + t.count) |i| {
            const w, const h = t.picture.p.tileSize(i);
            sum += @as(usize, w) * h * 4;
        }
        return sum;
    }

    /// `out` has the length `bytes`.
    pub fn write(t: *const Tiles, work: *picture.Work, out: []u8) error{Damaged}!void {
        const p = &t.picture.p;
        var rest = out;
        for (t.first..t.first + t.count) |i| {
            const w, const h = p.tileSize(i);
            picture.decodeTile(&work.tile, p, &work.tables, try t.picture.tile(i), w, h);
            for (0..h) |y| {
                picture.colours(&work.tile, p, y, rest[0 .. @as(usize, w) * 4]);
                rest = rest[@as(usize, w) * 4 ..];
            }
        }
    }
};

const Work = struct {
    tables: picture.Tables,
    tile: picture.Tile,
    /// The texels of a tile, and of the level under it.
    texels: [2][picture.tile_side * picture.tile_side * 4]u8,
};

/// The blocks of all levels, the largest first with no padding. The caller frees them.
pub fn decode(gpa: std.mem.Allocator, slice: []const u8, shape: Shape, format: blocks.Format, stop: *const std.atomic.Value(bool)) Error![]u8 {
    const s = try pack.open(slice);
    if (s.decoder.kind != .picture) return error.Unknown;
    const work = try gpa.create(Work);
    defer gpa.destroy(work);
    const pic = try picture.Picture.open(s.body, &work.tables);
    const p = &pic.p;
    if (p.width != shape.width or p.height != shape.height or p.levels != shape.levels) return error.WrongSize;

    const out = try gpa.alloc(u8, shape.bytes());
    errdefer gpa.free(out);
    const tail_width = picture.side(p.width, last_tile_level);
    const tail_height = picture.side(p.height, last_tile_level);
    var tail = try gpa.alloc(u8, @as(usize, tail_width) * tail_height * 4);
    defer gpa.free(tail);

    const across = (p.width + picture.tile_side - 1) / picture.tile_side;
    for (0..p.tiles()) |i| {
        if (stop.load(.monotonic)) return error.Stopped;
        const w, const h = p.tileSize(i);
        picture.decodeTile(&work.tile, p, &work.tables, try pic.tile(i), w, h);
        var texels: []u8 = &work.texels[0];
        var below: []u8 = &work.texels[1];
        for (0..h) |y| picture.colours(&work.tile, p, y, texels[y * w * 4 ..][0 .. w * 4]);

        var level_out = out;
        var size = [2]u32{ w, h };
        for (0..@min(p.levels, last_tile_level + 1)) |l| {
            const corner = [2]usize{ i % across * picture.tile_side >> @intCast(l), i / across * picture.tile_side >> @intCast(l) };
            const next = [2]u32{ partOf(p.width, w, l), partOf(p.height, h, l) };
            // A narrow tile at the edge has no texel in the smaller levels.
            if (next[0] == 0 or next[1] == 0) break;
            if (l > 0) {
                const smaller = below[0 .. @as(usize, next[0]) * next[1] * 4];
                picture.halve(texels, size[0], size[1], p.colour, smaller);
                std.mem.swap([]u8, &texels, &below);
                size = next;
            }
            const row = shape.blocksAcross(l);
            encode(format, texels, size, level_out[(corner[1] / 4 * row + corner[0] / 4) * @sizeOf(blocks.Block) ..], row);
            level_out = level_out[row * shape.blocksDown(l) * @sizeOf(blocks.Block) ..];
            if (l == last_tile_level) for (0..size[1]) |y| {
                const to = ((corner[1] + y) * tail_width + corner[0]) * 4;
                @memcpy(tail[to..][0 .. size[0] * 4], texels[y * size[0] * 4 ..][0 .. size[0] * 4]);
            };
        }
    }

    var level_out = out;
    for (0..p.levels) |l| {
        const row = shape.blocksAcross(l);
        if (l > last_tile_level) {
            const size = [2]u32{ picture.side(p.width, l), picture.side(p.height, l) };
            const smaller = try gpa.alloc(u8, @as(usize, size[0]) * size[1] * 4);
            picture.halve(tail, picture.side(p.width, l - 1), picture.side(p.height, l - 1), p.colour, smaller);
            gpa.free(tail);
            tail = smaller;
            encode(format, tail, size, level_out, row);
        }
        level_out = level_out[row * shape.blocksDown(l) * @sizeOf(blocks.Block) ..];
    }
    return out;
}

/// The texels that a tile of `n` has in a level of a picture with `whole` texels.
fn partOf(whole: u32, n: u32, level: usize) u32 {
    return if (whole <= picture.tile_side) picture.side(whole, level) else n >> @intCast(level);
}

/// Writes the blocks of `texels` with `row` blocks from one row of blocks to the next. Past an edge, the last
/// texel repeats.
fn encode(format: blocks.Format, texels: []const u8, size: [2]u32, out: []u8, row: usize) void {
    for (0..(size[1] + 3) / 4) |by| for (0..(size[0] + 3) / 4) |bx| {
        var channel: [4][16]f32 = undefined;
        for (0..16) |i| {
            const x = @min(4 * bx + i % 4, size[0] - 1);
            const y = @min(4 * by + i / 4, size[1] - 1);
            const texel = texels[(y * size[0] + x) * 4 ..][0..4];
            for (&channel, texel) |*c, v| c[i] = @floatFromInt(v);
        }
        const t: blocks.Texels = .{ channel[0], channel[1], channel[2], channel[3] };
        out[(by * row + bx) * @sizeOf(blocks.Block) ..][0..@sizeOf(blocks.Block)].* = blocks.encode(format, &t);
    };
}
