//! The kind `land` of the tool: height pictures to the files of a world, for `Kit.land`.
//!
//! All numbers are 4 bytes, little endian. Input:
//!
//! 1. The metres of black and of white, the metres from one texel to the next, and the largest error of
//!    a height in metres, each an F32.
//! 2. The numbers of the height tiles, of the material tiles and of the rules.
//! 3. For each tile, the heights first: its column, its row and the bytes of its file.
//! 4. For each rule: its material, and as F32 the heights above and below which it holds, and the slope
//!    over which it holds. The first rule that holds gives the material of a texel. Without one it is 0.
//! 5. The files. Heights are PNG with 16 bits, materials PNG with the number of the material as grey.
//!
//! Output: a `Status` and the number of the tile that it is about. After `ok`: the bytes of the index,
//! the number of the files, the bytes of each file, then the index and the files.
//!
//! The index: "LAND", 1, the edge of a cell of level 0 in metres (F32), the number of the levels, the first cell of
//! level 0 and the number of the cells, along x and z each. Then for each level, and for each group of 8 x 8 cells of it
//! that has land, row by row: the name of its file (8 bytes) and the bytes of its 4 blocks, 0 for a block without land. A
//! file has its blocks one after another. The world is around the origin.
const std = @import("std");
const image = @import("image");
const heights = @import("heights.zig");
const heap = @import("heap.zig");
const tool = @import("tool.zig");
const Allocator = std.mem.Allocator;

const Status = enum(u32) {
    ok = 0,
    /// The height tile is no PNG with 16 bits, or damaged.
    bad_heights = 1,
    /// The material tile is no PNG, or damaged.
    bad_materials = 2,
    /// The tile has another size than the first one of its kind.
    other_size = 3,
    /// A tile is missing, or there twice. The number counts the tiles row by row.
    hole = 4,
    /// The materials do not have the size of the heights.
    other_materials = 5,
    /// A material is above 63.
    high_material = 6,
    /// The heights, the spacing or the size of the world is past the limits of the format.
    unfit = 7,
};

/// Cells on a side of a file.
const file_cells = 2 * heights.block_cells;
/// Texels of a world, 16 km x 16 km at 1 m.
const max_texels = 1 << 28;

const Rule = struct { material: u32, above: f32, below: f32, steeper: f32 };
const Tile = struct { column: u32, row: u32, file: []const u8 };

pub fn run(arena: Allocator, input: []const u8) tool.Error![]const u8 {
    var in: tool.Input = .{ .rest = input };
    var metres: [4]f32 = undefined;
    for (&metres) |*x| x.* = @bitCast(try in.number());
    const low, const high, const spacing, const err = metres;
    const height_count = try in.number();
    const material_count = try in.number();
    const rule_count = try in.number();
    try in.check(height_count, 12);
    try in.check(material_count, 12);
    if (height_count == 0) return error.BadInput;
    const tiles = try arena.alloc(Tile, @as(usize, height_count) + material_count);
    const sizes = try arena.alloc(u32, tiles.len);
    for (tiles, sizes) |*t, *size| {
        t.* = .{ .column = try in.number(), .row = try in.number(), .file = "" };
        size.* = try in.number();
    }
    try in.check(rule_count, 16);
    const rules = try arena.alloc(Rule, rule_count);
    for (rules) |*r| {
        r.* = .{ .material = try in.number(), .above = @bitCast(try in.number()), .below = @bitCast(try in.number()), .steeper = @bitCast(try in.number()) };
        if (r.material > heights.max_material) return error.BadInput;
    }
    for (tiles, sizes) |*t, size| t.file = try in.block(size);
    if (in.rest.len > 0) return error.BadInput;

    heap.arena = arena;
    defer heap.arena = null;
    const ground = switch (try joined(u16, arena, tiles[0..height_count])) {
        .picture => |p| p,
        .problem => |p| return problem(arena, p[0], p[1]),
    };
    if (!(high >= low) or !(spacing > 0) or !(err > 0)) return problem(arena, .unfit, 0);
    const scale = (@as(f64, high) - low) / 65535;
    const materials: []const u8 = if (material_count > 0) switch (try joined(u8, arena, tiles[height_count..])) {
        .picture => |p| blk: {
            if (p.width != ground.width or p.height != ground.height) return problem(arena, .other_materials, 0);
            for (p.texels) |m| if (m > heights.max_material) return problem(arena, .high_material, 0);
            break :blk p.texels;
        },
        .problem => |p| return problem(arena, p[0], p[1]),
    } else try painted(arena, ground, low, scale, spacing, rules);

    const step = @floor(@as(f64, err) * 2 * 65536);
    const gap = @round(@as(f64, spacing) * 65536);
    if (!(step >= 1 and step <= 1 << 20 and gap >= 1 and gap <= 1 << 23)) return problem(arena, .unfit, 0);
    const cells_x = cellsOf(ground.width);
    const cells_z = cellsOf(ground.height);
    const land: heights.Land = .{
        .width = ground.width,
        .height = ground.height,
        .texels = ground.texels,
        .materials = materials,
        .low = low,
        .scale = scale,
        .step = @intFromFloat(step),
        .spacing = @intFromFloat(gap),
        .first_x = -@as(i32, @intCast(cells_x / 2)),
        .first_z = -@as(i32, @intCast(cells_z / 2)),
    };
    return written(arena, &land, cells_x, cells_z) catch |e| switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        error.Unfit => problem(arena, .unfit, 0),
    };
}

fn cellsOf(texels: u32) u32 {
    return @max(1, std.math.divCeil(u32, texels - 1, heights.squares) catch unreachable);
}

/// The levels up to the one where 2 x 2 cells are the world.
fn levelsOf(cells_x: u32, cells_z: u32) u32 {
    return @min(32 - @clz((@max(cells_x, cells_z) + 1) / 2 -| 1) + 1, heights.max_level + 1);
}

fn problem(arena: Allocator, status: Status, tile: usize) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try putNumbers(arena, &out, &.{ @backingInt(status), @intCast(tile) });
    return out.items;
}

fn putNumbers(arena: Allocator, out: *std.ArrayList(u8), list: []const u32) Allocator.Error!void {
    for (list) |n| std.mem.writeInt(u32, try out.addManyAsArray(arena, 4), n, .little);
}

fn Picture(comptime T: type) type {
    return struct { width: u32, height: u32, texels: []T };
}

/// One picture from its tiles.
fn joined(comptime T: type, arena: Allocator, tiles: []const Tile) Allocator.Error!union(enum) { picture: Picture(T), problem: struct { Status, usize } } {
    const bad: Status = if (T == u16) .bad_heights else .bad_materials;
    var columns: u32 = 0;
    var rows: u32 = 0;
    for (tiles) |t| {
        columns = @max(columns, t.column +| 1);
        rows = @max(rows, t.row +| 1);
    }
    var all: Picture(T) = undefined;
    var width: u32 = 0;
    var height: u32 = 0;
    // A wrong name of a file can ask for a huge world, so this check comes before the memory.
    const is_whole = @as(u64, columns) * rows == tiles.len;
    const seen = try arena.alloc(bool, tiles.len);
    @memset(seen, false);
    for (tiles, 0..) |t, n| {
        const place = @as(usize, t.row) * columns + t.column;
        if (!is_whole or seen[place]) return .{ .problem = .{ .hole, firstHole(tiles, columns) } };
        seen[place] = true;
        const p = (if (T == u16) image.decodeGrey16(t.file) else image.decode(heap.arena.?, t.file)) catch |e| {
            return if (e == error.OutOfMemory) error.OutOfMemory else .{ .problem = .{ bad, n } };
        };
        defer p.deinit();
        if (n == 0) {
            width = p.width;
            height = p.height;
            if (@as(u64, width) * columns * height * rows > max_texels) return .{ .problem = .{ .unfit, 0 } };
            all = .{ .width = width * columns, .height = height * rows, .texels = try arena.alloc(T, @as(usize, width) * columns * height * rows) };
        }
        if (p.width != width or p.height != height) return .{ .problem = .{ .other_size, n } };
        for (0..height) |z| for (0..width) |x| {
            const texel = if (T == u16) p.grey[z * width + x] else p.rgba[4 * (z * width + x)];
            all.texels[(t.row * height + z) * all.width + t.column * width + x] = texel;
        };
    }
    return .{ .picture = all };
}

/// The first place, row by row, that has no tile.
fn firstHole(tiles: []const Tile, columns: u32) usize {
    var place: usize = 0;
    while (true) : (place += 1) {
        for (tiles) |t| {
            if (@as(usize, t.row) * columns + t.column == place) break;
        } else return place;
    }
}

/// The material of each texel by the rules.
fn painted(arena: Allocator, ground: Picture(u16), low: f64, scale: f64, spacing: f64, rules: []const Rule) Allocator.Error![]const u8 {
    if (rules.len == 0) return "";
    const out = try arena.alloc(u8, ground.texels.len);
    const w = ground.width;
    for (0..ground.height) |z| for (0..w) |x| {
        const at = z * w + x;
        const height = low + scale * @as(f64, @floatFromInt(ground.texels[at]));
        const slope = @sqrt(squareOf(ground.texels, scale / spacing, at, x, w, 1) + squareOf(ground.texels, scale / spacing, at, z, ground.height, w));
        out[at] = for (rules) |r| {
            if (height > r.above and height < r.below and slope > r.steeper) break @intCast(r.material);
        } else 0;
    };
    return out;
}

/// The square of the slope along one axis. `i` of `n` is the place on the axis, and `stride` the way to the next texel.
fn squareOf(texels: []const u16, scale: f64, at: usize, i: usize, n: usize, stride: usize) f64 {
    const before = if (i > 0) at - stride else at;
    const after = if (i + 1 < n) at + stride else at;
    if (before == after) return 0;
    const run_length: f64 = @floatFromInt((after - before) / stride);
    const g = (@as(f64, @floatFromInt(texels[after])) - @as(f64, @floatFromInt(texels[before]))) * scale / run_length;
    return g * g;
}

fn written(arena: Allocator, land: *const heights.Land, cells_x: u32, cells_z: u32) (Allocator.Error || error{Unfit})![]const u8 {
    const levels = levelsOf(cells_x, cells_z);
    var index: std.ArrayList(u8) = .empty;
    try index.appendSlice(arena, "LAND");
    const edge = @as(f32, @floatFromInt(land.spacing)) * heights.squares / 65536;
    try putNumbers(arena, &index, &.{ 1, @bitCast(edge), levels, @bitCast(land.first_x), @bitCast(land.first_z), cells_x, cells_z });
    var files: std.ArrayList([]const u8) = .empty;
    for (0..levels) |l| {
        const level: u5 = @intCast(l);
        const with_land = land.cells(level);
        var z = @divFloor(with_land.z, file_cells) * file_cells;
        while (z < with_land.end_z) : (z += file_cells) {
            var x = @divFloor(with_land.x, file_cells) * file_cells;
            while (x < with_land.end_x) : (x += file_cells) {
                var file: std.ArrayList(u8) = .empty;
                var sizes: [4]u32 = @splat(0);
                for (&sizes, 0..) |*size, n| {
                    const block_x = x + @as(i64, @intCast(n % 2)) * heights.block_cells;
                    const block_z = z + @as(i64, @intCast(n / 2)) * heights.block_cells;
                    if (block_x >= with_land.end_x or block_x + heights.block_cells <= with_land.x) continue;
                    if (block_z >= with_land.end_z or block_z + heights.block_cells <= with_land.z) continue;
                    const block = try heights.encode(arena, land, level, @intCast(block_x), @intCast(block_z));
                    size.* = @intCast(block.len);
                    try file.appendSlice(arena, block);
                }
                // Not Wyhash, which can lose a part of the file.
                const name = std.hash.XxHash64.hash(0, file.items);
                try putNumbers(arena, &index, &.{ @truncate(name), @truncate(name >> 32) });
                try putNumbers(arena, &index, &sizes);
                try files.append(arena, file.items);
            }
        }
    }
    var out: std.ArrayList(u8) = .empty;
    try putNumbers(arena, &out, &.{ @backingInt(Status.ok), 0, @intCast(index.items.len), @intCast(files.items.len) });
    for (files.items) |f| try putNumbers(arena, &out, &.{@intCast(f.len)});
    try out.appendSlice(arena, index.items);
    for (files.items) |f| try out.appendSlice(arena, f);
    return out.items;
}

// ---------------------------------------------------------------- tests

const pack = @import("pack.zig");
const samples = @import("samples.zig");
const testing = std.testing;

/// A grey PNG without compression.
fn png(arena: Allocator, width: u32, height: u32, comptime T: type, texels: []const T) ![]const u8 {
    var raw: std.ArrayList(u8) = .empty;
    for (0..height) |z| {
        try raw.append(arena, 0);
        for (texels[z * width ..][0..width]) |t| std.mem.writeInt(T, try raw.addManyAsArray(arena, @sizeOf(T)), t, .big);
    }
    var z: std.ArrayList(u8) = .empty;
    try z.appendSlice(arena, "\x78\x01");
    var at: usize = 0;
    while (at < raw.items.len) {
        const n: u16 = @intCast(@min(raw.items.len - at, 65535));
        try z.append(arena, @intFromBool(at + n == raw.items.len));
        std.mem.writeInt(u16, try z.addManyAsArray(arena, 2), n, .little);
        std.mem.writeInt(u16, try z.addManyAsArray(arena, 2), ~n, .little);
        try z.appendSlice(arena, raw.items[at..][0..n]);
        at += n;
    }
    std.mem.writeInt(u32, try z.addManyAsArray(arena, 4), std.hash.Adler32.hash(raw.items), .big);
    var head: [13]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 8 * @sizeOf(T), 0, 0, 0, 0 };
    std.mem.writeInt(u32, head[0..4], width, .big);
    std.mem.writeInt(u32, head[4..8], height, .big);
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, "\x89PNG\r\n\x1a\n");
    for ([_][]const u8{ "IHDR", "IDAT", "IEND" }, [_][]const u8{ &head, z.items, "" }) |name, data| {
        std.mem.writeInt(u32, try out.addManyAsArray(arena, 4), @intCast(data.len), .big);
        const from = out.items.len;
        try out.appendSlice(arena, name);
        try out.appendSlice(arena, data);
        const checksum = std.hash.Crc32.hash(out.items[from..]);
        std.mem.writeInt(u32, try out.addManyAsArray(arena, 4), checksum, .big);
    }
    return out.items;
}

const TestTile = struct { u32, u32, []const u8 };

fn inputOf(arena: Allocator, metres: [4]f32, ground: []const TestTile, materials: []const TestTile, rules: []const Rule) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (metres) |m| try putNumbers(arena, &out, &.{@bitCast(m)});
    try putNumbers(arena, &out, &.{ @intCast(ground.len), @intCast(materials.len), @intCast(rules.len) });
    for ([_][]const TestTile{ ground, materials }) |list| for (list) |t| try putNumbers(arena, &out, &.{ t[0], t[1], @intCast(t[2].len) });
    for (rules) |r| try putNumbers(arena, &out, &.{ r.material, @bitCast(r.above), @bitCast(r.below), @bitCast(r.steeper) });
    for ([_][]const TestTile{ ground, materials }) |list| for (list) |t| try out.appendSlice(arena, t[2]);
    return out.items;
}

fn numberAt(bytes: []const u8, n: usize) u32 {
    return std.mem.readInt(u32, bytes[4 * n ..][0..4], .little);
}

/// The height and the material of the first sample of a cell of level 0, found through the index.
fn cornerOf(arena: Allocator, out: []const u8, x: i32, z: i32) !struct { f32, u32 } {
    const file_count = numberAt(out, 3);
    const index = out[4 * (4 + file_count) ..][0..numberAt(out, 2)];
    try testing.expectEqualStrings("LAND", index[0..4]);
    const first_x: i32 = @bitCast(numberAt(index, 4));
    const first_z: i32 = @bitCast(numberAt(index, 5));
    const group_x = @divFloor(first_x, 8);
    const across = @divFloor(first_x + @as(i32, @intCast(numberAt(index, 6))) - 1, 8) - group_x + 1;
    const n: usize = @intCast((@divFloor(z, 8) - @divFloor(first_z, 8)) * across + @divFloor(x, 8) - group_x);
    const row = 8 + 6 * n;
    var at: usize = 4 * (4 + file_count) + index.len;
    for (0..n) |k| at += numberAt(out, 4 + k);
    const file = out[at..][0..numberAt(out, 4 + n)];
    try testing.expectEqual(std.hash.XxHash64.hash(0, file), numberAt(index, row) | @as(u64, numberAt(index, row + 1)) << 32);
    const block: usize = @intCast(@divFloor(@mod(z, 8), 4) * 2 + @divFloor(@mod(x, 8), 4));
    var from: usize = 0;
    for (0..block) |k| from += numberAt(index, row + 2 + k);
    const cell: usize = @intCast(@mod(z, 4) * 4 + @mod(x, 4));
    var bytes: [heights.cell_bytes]u8 = undefined;
    try samples.decode(arena, file[from..][2 * cell .. numberAt(index, row + 2 + block)], &bytes);
    return .{ @bitCast(numberAt(&bytes, 10)), numberAt(&bytes, 10 + 33 * 33 + 2) >> 16 };
}

test "a world from four tiles, with rules and with a map" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    // 320 x 288 texels: 10 x 9 cells from (-5, -4) on. The land rises to the east, with a cliff.
    const w = 160;
    const h = 144;
    var tiles: [4]TestTile = undefined;
    var maps: [4]TestTile = undefined;
    for (&tiles, &maps, 0..) |*t, *m, n| {
        const texels = try arena.alloc(u16, w * h);
        const numbers = try arena.alloc(u8, w * h);
        for (texels, numbers, 0..) |*v, *number, i| {
            const x = n % 2 * w + i % w;
            v.* = @intCast(x * 100 + (if (x >= 256) @as(usize, 20000) else 0));
            number.* = @intCast((n / 2 * h + i / w) / 32);
        }
        t.* = .{ @intCast(n % 2), @intCast(n / 2), try png(arena, w, h, u16, texels) };
        m.* = .{ @intCast(n % 2), @intCast(n / 2), try png(arena, w, h, u8, numbers) };
    }
    const metres = [4]f32{ -10, 645.35, 1, 0.03 };
    const inf = std.math.inf(f32);
    const by_rules = try run(arena, try inputOf(arena, metres, &tiles, &.{}, &.{ .{ .material = 7, .above = -inf, .below = inf, .steeper = 20 }, .{ .material = 5, .above = 100, .below = inf, .steeper = -1 }, .{ .material = 2, .above = 200, .below = inf, .steeper = -1 } }));
    try testing.expectEqual(0, numberAt(by_rules, 0));
    for ([_]struct { i32, i32, f32, u32 }{ .{ -5, -4, -10, 0 }, .{ 0, 1, 150, 5 }, .{ 3, 4, 246 + 200, 7 }, .{ 4, -1, 278 + 200, 5 }, .{ 1, 4, 182, 5 } }) |c| {
        const got = try cornerOf(arena, by_rules, c[0], c[1]);
        try testing.expectApproxEqAbs(c[2], got[0], 0.031);
        try testing.expectEqual(c[3], got[1]);
    }
    const by_map = try run(arena, try inputOf(arena, metres, &tiles, &maps, &.{}));
    for ([_]i32{ -4, 0, 4 }) |z| try testing.expectEqual(@as(u32, @intCast(z + 4)), (try cornerOf(arena, by_map, 2, z))[1]);

    // The problems, with the tile that they are about.
    const small = try png(arena, 4, 4, u16, &@as([16]u16, @splat(9)));
    const eight_bits = try png(arena, 4, 4, u8, &@as([16]u8, @splat(64)));
    const cases = [_]struct { [4]f32, []const TestTile, []const TestTile, Status, u32 }{
        .{ metres, &.{ tiles[0], .{ 1, 0, "no picture" } }, &.{}, .bad_heights, 1 },
        .{ metres, &.{.{ 0, 0, eight_bits }}, &.{}, .bad_heights, 0 },
        .{ metres, &.{ tiles[0], .{ 1, 0, small } }, &.{}, .other_size, 1 },
        .{ metres, tiles[0..3], &.{}, .hole, 3 },
        .{ metres, &.{ tiles[0], tiles[0] }, &.{}, .hole, 1 },
        .{ metres, &.{ tiles[0], tiles[0], tiles[3], tiles[3] }, &.{}, .hole, 1 },
        .{ metres, &.{.{ 0, 0, small }}, &.{.{ 0, 0, "" }}, .bad_materials, 0 },
        .{ metres, &.{.{ 0, 0, small }}, &.{maps[0]}, .other_materials, 0 },
        .{ metres, &.{.{ 0, 0, small }}, &.{.{ 0, 0, eight_bits }}, .high_material, 0 },
        .{ .{ 0, 1, 200, 0.1 }, &.{.{ 0, 0, small }}, &.{}, .unfit, 0 },
        .{ .{ 0, 1e9, 1, 0.01 }, &.{.{ 0, 0, small }}, &.{}, .unfit, 0 },
    };
    for (cases) |c| {
        const got = try run(arena, try inputOf(arena, c[0], c[1], c[2], &.{}));
        try testing.expectEqual(c[3], @as(Status, @fromBackingInt(numberAt(got, 0))));
        try testing.expectEqual(c[4], numberAt(got, 1));
    }
}

test "the levels end where 2 x 2 cells are the world" {
    for ([_][2]u32{ .{ 1, 1 }, .{ 2, 1 }, .{ 3, 2 }, .{ 4, 2 }, .{ 5, 3 }, .{ 64, 6 }, .{ 65, 7 } }) |c| try testing.expectEqual(c[1], levelsOf(c[0], 1));
}
