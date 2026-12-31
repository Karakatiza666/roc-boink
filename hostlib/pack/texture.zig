//! A slice of the kind `picture` or `pixels` as the blocks of a GPU format, for hosts that make them on the CPU. The web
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

/// The RGBA8 texels of some tiles of a slice of the kind `picture` or `pixels`, one tile after another.
pub const Tiles = struct {
    p: picture.Params,
    source: union(enum) {
        coded: picture.Picture,
        /// The first level of a picture without loss, which has no tiles of its own.
        texels: []const u8,
    },
    first: usize,
    count: usize,

    pub const Range = struct { first: usize, count: usize };

    /// `range` null: all tiles. `tables` must stay in its place until the last `write`.
    pub fn open(gpa: std.mem.Allocator, tables: *picture.Tables, slice: []const u8, range: ?Range) (pack.Error || std.mem.Allocator.Error)!Tiles {
        const s = try pack.open(slice);
        const p, const coded: ?picture.Picture = switch (s.decoder.kind) {
            .picture => coded: {
                const pic = try picture.Picture.open(s.body, tables);
                break :coded .{ pic.p, pic };
            },
            .pixels => .{ try pack.pixels.shapeOf(s.body), null },
            else => return error.Unknown,
        };
        const some = range orelse Range{ .first = 0, .count = p.tiles() };
        if (some.first > p.tiles() or some.count > p.tiles() - some.first) return error.Damaged;
        return .{ .p = p, .source = if (coded) |pic| .{ .coded = pic } else .{ .texels = try pack.pixels.first(gpa, s.body) }, .first = some.first, .count = some.count };
    }

    pub fn deinit(t: *const Tiles, gpa: std.mem.Allocator) void {
        if (t.source == .texels) gpa.free(t.source.texels);
    }

    pub fn bytes(t: *const Tiles) usize {
        var sum: usize = 0;
        for (t.first..t.first + t.count) |i| sum += t.bytesOf(i);
        return sum;
    }

    fn bytesOf(t: *const Tiles, i: usize) usize {
        const w, const h = t.p.tileSize(i);
        return @as(usize, w) * h * 4;
    }

    /// `out` has the length `bytes`.
    pub fn write(t: *const Tiles, work: *picture.Work, out: []u8) error{Damaged}!void {
        var at: usize = 0;
        for (t.first..t.first + t.count) |i| {
            const len = t.bytesOf(i);
            try t.writeTile(&work.tile, &work.tables, i, out[at..][0..len]);
            at += len;
        }
    }

    fn writeTile(t: *const Tiles, tile: *picture.Tile, tables: *const picture.Tables, i: usize, out: []u8) error{Damaged}!void {
        const w, const h = t.p.tileSize(i);
        const row = @as(usize, w) * 4;
        switch (t.source) {
            .coded => |*pic| {
                try picture.decodeTile(tile, &t.p, tables, try pic.tile(i), w, h);
                for (0..h) |y| picture.colours(tile, &t.p, y, out[y * row ..][0..row]);
            },
            .texels => |all| {
                const across = (t.p.width + picture.tile_side - 1) / picture.tile_side;
                const corner = (i / across * t.p.width + i % across) * picture.tile_side;
                for (0..h) |y| @memcpy(out[y * row ..][0..row], all[(corner + y * t.p.width) * 4 ..][0..row]);
            },
        }
    }
};

/// What one thread needs for its tiles.
const Work = struct {
    tile: picture.Tile,
    /// The texels of a tile, and of the level under it.
    texels: [2][picture.tile_side * picture.tile_side * 4]u8,
};

/// For `decode` on a system with no threads, or a test.
pub const NoThread = struct {
    pub fn spawn(comptime T: type, comptime _: fn (*T) void, _: *T) error{ThreadSpawn}!NoThread {
        return error.ThreadSpawn;
    }
    pub fn join(_: NoThread) void {}
};

/// The most threads beside the caller for one picture. A game loads several pictures side by side, and its own
/// threads need cores too.
const max_helpers = 2;
/// A picture with fewer tiles is faster than the start of a thread.
const min_tiles_for_help = 4;

/// The tiles of a picture, which each thread takes one by one. A tile writes only its own blocks and texels, so the
/// bytes are the same with each number of threads.
const Pass = struct {
    tiles: *const Tiles,
    tables: *const picture.Tables,
    shape: Shape,
    format: blocks.Format,
    stop: *const std.atomic.Value(bool),
    out: []u8,
    /// The texels of `last_tile_level`.
    tail: []u8,
    next: std.atomic.Value(usize) = .init(0),
    is_damaged: std.atomic.Value(bool) = .init(false),

    const Helper = struct { pass: *Pass, work: *Work };

    fn help(h: *Helper) void {
        h.pass.run(h.work);
    }

    fn run(pass: *Pass, work: *Work) void {
        while (!pass.stop.load(.monotonic) and !pass.is_damaged.load(.monotonic)) {
            const i = pass.next.fetchAdd(1, .monotonic);
            if (i >= pass.tiles.p.tiles()) return;
            pass.writeBlocks(work, i) catch pass.is_damaged.store(true, .monotonic);
        }
    }

    fn writeBlocks(pass: *Pass, work: *Work, i: usize) error{Damaged}!void {
        const p = &pass.tiles.p;
        const shape = pass.shape;
        const across = (p.width + picture.tile_side - 1) / picture.tile_side;
        const tail_width = picture.side(p.width, last_tile_level);
        const w, const h = p.tileSize(i);
        var texels: []u8 = &work.texels[0];
        var below: []u8 = &work.texels[1];
        try pass.tiles.writeTile(&work.tile, pass.tables, i, texels[0..pass.tiles.bytesOf(i)]);

        var level_out = pass.out;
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
            encode(pass.format, texels, size, level_out[(corner[1] / 4 * row + corner[0] / 4) * @sizeOf(blocks.Block) ..], row);
            level_out = level_out[row * shape.blocksDown(l) * @sizeOf(blocks.Block) ..];
            if (l == last_tile_level) for (0..size[1]) |y| {
                const to = ((corner[1] + y) * tail_width + corner[0]) * 4;
                @memcpy(pass.tail[to..][0 .. size[0] * 4], texels[y * size[0] * 4 ..][0 .. size[0] * 4]);
            };
        }
    }
};

/// The blocks of all levels, the largest first with no padding. The caller frees them. `Thread` has `spawn` and `join`
/// of hostlib/media/sys.zig.
pub fn decode(comptime Thread: type, gpa: std.mem.Allocator, slice: []const u8, shape: Shape, format: blocks.Format, stop: *const std.atomic.Value(bool)) Error![]u8 {
    const tables = try gpa.create(picture.Tables);
    defer gpa.destroy(tables);
    const tiles: Tiles = try .open(gpa, tables, slice, null);
    defer tiles.deinit(gpa);
    const p = &tiles.p;
    if (p.width != shape.width or p.height != shape.height or p.levels != shape.levels) return error.WrongSize;

    const out = try gpa.alloc(u8, shape.bytes());
    errdefer gpa.free(out);
    var tail = try gpa.alloc(u8, @as(usize, picture.side(p.width, last_tile_level)) * picture.side(p.height, last_tile_level) * 4);
    defer gpa.free(tail);

    var pass: Pass = .{ .tiles = &tiles, .tables = tables, .shape = shape, .format = format, .stop = stop, .out = out, .tail = tail };
    const own = try gpa.create(Work);
    defer gpa.destroy(own);
    {
        var helpers: [max_helpers]Pass.Helper = undefined;
        var threads: [max_helpers]Thread = undefined;
        var started: usize = 0;
        defer for (helpers[0..started], threads[0..started]) |h, thread| {
            thread.join();
            gpa.destroy(h.work);
        };
        // The caller does the tiles of a helper that has no memory or no thread.
        if (p.tiles() >= min_tiles_for_help) while (started < max_helpers) : (started += 1) {
            helpers[started] = .{ .pass = &pass, .work = gpa.create(Work) catch break };
            threads[started] = Thread.spawn(Pass.Helper, Pass.help, &helpers[started]) catch {
                gpa.destroy(helpers[started].work);
                break;
            };
        };
        pass.run(own);
    }
    if (pass.is_damaged.raw) return error.Damaged;
    if (stop.load(.monotonic)) return error.Stopped;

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
