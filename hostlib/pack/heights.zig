//! Kind `heights`: the ground of a world, in blocks of 4 x 4 cells of the package `terrain`. A cell
//! decodes to the bytes that the maker `Terrain.tile` gives for it (`stream/Lane.roc` has the head,
//! `terrain/Terrain.roc` the sections `data` and `mesh`).
//!
//! The heights are whole numbers of a step, twice the largest error. `Land.heightAt` rounds
//! them, and it depends only on the sample and the level. The coder loses nothing after that, so
//! cells that share a sample have the same height there:
//! - Inside a cell of level `l`, a height is a multiple of `2^l` steps. The error is at most half of that.
//! - On the edges of the cells, it is a whole number of steps at each level. So neighbours of
//!   different levels meet.
//!
//! The 16 slices of a block overlap. Each begins at its own head, and all share the body after the
//! last one: the number of the heads that follow tells the cell. A decoder reads the whole block for one cell.
//!
//! The coder predicts each height from six neighbours with adaptive weights, and codes the difference
//! with the tables of `nibble.zig`. Integers only, but for one conversion of a whole number to `f32`,
//! which each target rounds in the same way.
const std = @import("std");
const nib = @import("nibble.zig");
const Allocator = std.mem.Allocator;

pub const version = 1;
/// Cells on a side of a block.
pub const block_cells = 4;
pub const slices = block_cells * block_cells;
/// Squares on a side of a cell.
pub const squares = 32;
const samples = squares + 1;

/// The bytes of a cell: the head of an answer, the heights with the lowest and the highest one, and the vertices.
pub const cell_bytes = head_bytes + data_bytes + mesh_bytes;
const head_bytes = 40;
/// The bytes of a table: the heights of a whole block for the steps of a game, which needs no vertices.
pub const table_bytes = 4 * (2 + 2 * table_parts * table_parts + table_parts * table_parts * part_words);
/// A part of a table has `part_squares` squares on a side and its own lowest height.
const part_squares = 16;
const table_parts = block_squares / part_squares;
/// Of a part with 24 bits for each height.
const part_words = ((part_squares + 1) * (part_squares + 1) * 24 + 31) / 32;
const data_bytes = 4 * samples * samples + 8;
const mesh_bytes = 16 * (samples * samples + 4 * samples);

/// Rows of the block beside its own samples: 2 for the slopes, and 2 more for their smoothing.
const apron = 4;
const block_squares = block_cells * squares;
const side = block_squares + 1 + 2 * apron;
/// The highest height of a slice, in steps.
pub const max_height = 1 << 22;
pub const max_level = 15;
/// Of the package `terrain`.
pub const max_material = 63;

/// What a block says of itself.
pub const Head = struct {
    level: u8,
    /// The first cell of the block, in cells of its level. A multiple of 4.
    x: i32,
    z: i32,
    /// The step of the heights of level 0, in 1/65536 metre.
    step: u32,
    /// From one sample of level 0 to the next, in 1/65536 metre.
    spacing: u32,

    /// Allows only what the arithmetic of the decoder can take.
    fn fits(h: Head) bool {
        return h.level <= max_level and h.step > 0 and h.step <= 1 << 20 and h.spacing > 0 and h.spacing <= 1 << 23 and
            isCell(h.x) and isCell(h.z);
    }
    fn isCell(v: i32) bool {
        return @mod(v, block_cells) == 0 and v >= -max_cell and v < max_cell;
    }
    /// Of `stream/Grid.roc`: 20 bits for each axis.
    const max_cell = 1 << 19;
};

const Grid = [side * side]i32;
const Materials = [(block_squares + 1) * (block_squares + 1)]u8;

pub const Work = struct {
    heights: Grid,
    materials: Materials,
    tables: Tables,
    misses: [side]u32,
    smooth: [(samples + 4) * (samples + 4)]i32,
};

const contexts = 16;
const Tables = struct {
    height: nib.NumOf(contexts),
    /// Whether a material is that of the west or of the north. The number of the table says which
    /// neighbours are equal.
    west: [16]nib.Bit,
    north: [16]nib.Bit,
    material: [5]nib.Sym,
};

/// The place of a sample of the grid relative to the block, from `-apron` on.
fn index(x: i32, z: i32) usize {
    return @as(usize, @intCast(z + apron)) * side + @as(usize, @intCast(x + apron));
}

/// Whether a sample lies on an edge of a cell of its level. `x` and `z` count the samples of that level.
fn onEdge(x: i32, z: i32) bool {
    return @mod(x, squares) == 0 or @mod(z, squares) == 0;
}

/// From the misses of the neighbours, times 16, to a table: two tables for each doubling.
fn contextOf(miss: u32) u32 {
    if (miss < 4) return 0;
    const bits = 31 - @clz(miss);
    const half = miss >> @intCast(bits - 1) & 1;
    return @min((bits - 2) * 2 + half + 1, contexts - 1);
}

/// Predicts a height as the northern neighbour plus the weighted differences of the other ones to it.
/// The weights are in 1/65536.
const Predictor = struct {
    weights: [taps]i64 = .{ one * 3 / 4, -one / 2, one / 8, 0, 0 },
    near: [taps]i64 = undefined,

    const taps = 5;
    const one = 1 << 16;
    const max_difference = 1 << 20;

    fn guess(p: *Predictor, h: *const Grid, x: usize, z: usize) i32 {
        const at = z * side + x;
        const north = h[at - side];
        const west2 = if (x > 1) h[at - 2] else h[at - 1];
        const north2 = if (z > 1) h[at - 2 * side] else north;
        const east = if (x + 1 < side) h[at - side + 1] else north;
        var sum: i64 = one / 2;
        for (&p.near, p.weights, [taps]i32{ h[at - 1], h[at - side - 1], east, west2, north2 }) |*n, w, v| {
            n.* = std.math.clamp(v - north, -max_difference, max_difference);
            sum += w * n.*;
        }
        return @intCast(std.math.clamp(north + (sum >> 16), -max_height, max_height));
    }
    /// `miss`: the height minus the guess. It counts as at most `most`, so that one cliff changes the weights only a little.
    fn learn(p: *Predictor, miss: i32) void {
        const most = 64;
        const m: i64 = std.math.clamp(miss, -most, most);
        var power: i64 = 64;
        for (p.near) |n| power += n * n;
        for (&p.weights, p.near) |*w, n| w.* += @divTrunc(m * n * (one / 64), power);
    }
};

/// Codes the heights and the materials of a block. A writer reads them from `w`, and a reader fills them in.
/// `free`: a writer may choose the heights there, and takes the guess. A reader ignores it.
fn code(c: anytype, w: *Work, level: u5, free: ?*const [side * side]bool) error{Damaged}!void {
    nib.reset(&w.tables);
    var p: Predictor = .{};
    const h = &w.heights;
    @memset(&w.misses, 0);
    for (0..side) |z| {
        var west: u32 = 0;
        var north_west: u32 = 0;
        for (0..side) |x| {
            const at = z * side + x;
            const inner = x > 0 and z > 0;
            const guess = if (inner) p.guess(h, x, z) else edgeGuess(h, x, z);
            const north = w.misses[x];
            const north_east = w.misses[@min(x + 1, side - 1)];
            const around = if (inner) 5 * west + 5 * north + 3 * north_east + 3 * north_west else 16 * (if (x > 0) west else north);
            // The grid of the heights is coarser between the edges of the cells.
            const shift: u5 = if (onEdge(@as(i32, @intCast(x)) - apron, @as(i32, @intCast(z)) - apron)) 0 else level;
            const half = (@as(i32, 1) << shift) >> 1;
            const base = (guess + half) >> shift;
            const want = if (free != null and free.?[at]) 0 else (h[at] >> shift) - base;
            const miss = nib.num(c, &w.tables.height, contextOf(around >> shift), want);
            const got = (@as(i64, base) + miss) << shift;
            if (got < -max_height or got > max_height) return error.Damaged;
            h[at] = @intCast(got);
            const off = h[at] - guess;
            if (inner) p.learn(off);
            north_west = north;
            west = @min(@abs(off), 1 << 20);
            w.misses[x] = west;
        }
    }
    try codeMaterials(c, w);
}

fn edgeGuess(h: *const Grid, x: usize, z: usize) i32 {
    const at = z * side + x;
    const back: usize = if (x > 0) 1 else side;
    const steps = @max(x, z);
    if (steps == 0) return 0;
    const near = h[at - back];
    if (steps == 1) return near;
    return std.math.clamp(2 * near - h[at - 2 * back], -max_height, max_height);
}

fn codeMaterials(c: anytype, w: *Work) error{Damaged}!void {
    const n = block_squares + 1;
    const m = &w.materials;
    for (0..n) |z| for (0..n) |x| {
        const at = z * n + x;
        const west = if (x > 0) m[at - 1] else if (z > 0) m[at - n] else 0;
        const north = if (z > 0) m[at - n] else west;
        const corner = if (x > 0 and z > 0) m[at - n - 1] else north;
        const east = if (z > 0 and x + 1 < n) m[at - n + 1] else north;
        const west2 = if (x > 1) m[at - 2] else west;
        const same: usize = @as(usize, @intFromBool(west == corner)) | @as(usize, @intFromBool(corner == north)) << 1 |
            @as(usize, @intFromBool(north == east)) << 2 | @as(usize, @intFromBool(west2 == west)) << 3;
        if (c.bit(&w.tables.west[same], @intFromBool(m[at] == west)) == 1) {
            m[at] = west;
        } else if (north != west and c.bit(&w.tables.north[same], @intFromBool(m[at] == north)) == 1) {
            m[at] = north;
        } else {
            const high = c.sym(&w.tables.material[4], @truncate(m[at] >> 4));
            if (high > max_material >> 4) return error.Damaged;
            m[at] = @as(u8, high) << 4 | c.sym(&w.tables.material[high], @truncate(m[at]));
        }
    };
}

// ---------------------------------------------------------------- the decoder

pub fn scratch(_: []const u8, size: usize) error{Damaged}!usize {
    return if (size == cell_bytes or size == table_bytes) @sizeOf(Work) else error.Damaged;
}

/// `in`: the slice after its first head. `out` takes the cell of the slice, or the table of its block.
pub fn decode(memory: []align(16) u8, in: []const u8, out: []u8) error{Damaged}!void {
    if (out.len != cell_bytes and out.len != table_bytes) return error.Damaged;
    const after, const body = try afterHeads(in);
    const cell = slices - 1 - after;
    const w: *Work = @ptrCast(memory.ptr);
    var at: usize = 0;
    const h = try readHead(body, &at);
    var r: nib.Reader = .init(body[at..]);
    try code(&r, w, @intCast(h.level), null);
    if (!r.atEnd()) return error.Damaged;
    if (out.len == table_bytes) return writeTable(w, h, out);
    writeCell(w, h, cell % block_cells, cell / block_cells, out);
}

/// The words in use and the metres of a step (f32). Then for each part, row by row: where its first word is,
/// with the bits of a height from bit 26 on, and its lowest height in steps. Then the heights of each part above
/// that, row by row from the lowest bit on. A part starts at a new word.
fn writeTable(w: *const Work, h: Head, out: []u8) void {
    var head: Words = .{ .out = out, .at = 8 };
    var words: Words = .{ .out = out, .at = 8 + 8 * table_parts * table_parts };
    for (0..table_parts) |pz| for (0..table_parts) |px| {
        var low: i32 = max_height;
        var high: i32 = -max_height;
        for (0..part_squares + 1) |k| for (partRow(w, px, pz, k)) |v| {
            low = @min(low, v);
            high = @max(high, v);
        };
        const bits = 32 - @as(u32, @clz(high - low));
        head.put(@as(u32, @intCast(words.at / 4)) | bits << 26);
        head.put(@bitCast(low));
        var held: u64 = 0;
        var count: u32 = 0;
        for (0..part_squares + 1) |k| for (partRow(w, px, pz, k)) |v| {
            held |= @as(u64, @intCast(v - low)) << @intCast(count);
            count += bits;
            if (count >= 32) {
                words.put(@truncate(held));
                held >>= 32;
                count -= 32;
            }
        };
        if (count > 0) words.put(@truncate(held));
    };
    @memset(out[words.at..], 0);
    std.mem.writeInt(u32, out[0..4], @intCast(words.at / 4), .little);
    std.mem.writeInt(u32, out[4..8], metres(1, h.step), .little);
}

fn partRow(w: *const Work, px: usize, pz: usize, k: usize) *const [part_squares + 1]i32 {
    return w.heights[index(@intCast(px * part_squares), @intCast(pz * part_squares + k))..][0 .. part_squares + 1];
}

/// The heads of the slices after this one, and the body. The body starts with a byte that no head has.
fn afterHeads(in: []const u8) error{Damaged}!struct { usize, []const u8 } {
    var n: usize = 0;
    while (2 * n + 2 <= in.len and in[2 * n] == kind) : (n += 1) {
        if (in[2 * n + 1] != version) return error.Damaged;
    }
    if (n >= slices or in.len <= 2 * n or in[2 * n] != body_mark) return error.Damaged;
    return .{ n, in[2 * n + 1 ..] };
}
/// `pack.Kind.heights`.
const kind = 7;
const body_mark = 0;

fn readHead(in: []const u8, at: *usize) error{Damaged}!Head {
    var n: [5]u32 = undefined;
    for (&n) |*x| x.* = try nib.readVar(in, at);
    const h: Head = .{
        .level = std.math.cast(u8, n[0]) orelse return error.Damaged,
        .x = unfold(n[1]),
        .z = unfold(n[2]),
        .step = n[3],
        .spacing = n[4],
    };
    return if (h.fits()) h else error.Damaged;
}

/// Signed numbers as unsigned ones, small ones small.
fn fold(v: i32) u32 {
    return @bitCast((v << 1) ^ (v >> 31));
}
fn unfold(v: u32) i32 {
    return @as(i32, @intCast(v >> 1)) ^ -@as(i32, @intCast(v & 1));
}

/// Little-endian words, one after another.
const Words = struct {
    out: []u8,
    at: usize = 0,

    fn put(w: *Words, v: u32) void {
        std.mem.writeInt(u32, w.out[w.at..][0..4], v, .little);
        w.at += 4;
    }
};

/// The answer for the cell in column `cx` and row `cz` of the block.
fn writeCell(w: *Work, h: Head, cx: usize, cz: usize, out: []u8) void {
    var words: Words = .{ .out = out };
    const key = gridKey(h.level, h.x + @as(i32, @intCast(cx)), h.z + @as(i32, @intCast(cz)));
    // The words of `stream/Lane.roc`. A file belongs to no seed, so the last three are 0.
    for ([_]u32{ 0x31414C43, 1, @truncate(key), @truncate(key >> 32), data_bytes, mesh_bytes, 0, 0, 0, 0 }) |v| words.put(v);

    const left: i32 = @intCast(cx * squares);
    const top: i32 = @intCast(cz * squares);
    var low: i32 = max_height;
    var high: i32 = -max_height;
    for (0..samples) |k| for (0..samples) |i| {
        const v = w.heights[index(left + @as(i32, @intCast(i)), top + @as(i32, @intCast(k)))];
        low = @min(low, v);
        high = @max(high, v);
        words.put(metres(v, h.step));
    };
    words.put(metres(low, h.step));
    words.put(metres(high, h.step));

    smoothen(w, h.level, left, top);
    for (0..samples) |k| for (0..samples) |i| writeVertex(&words, w, h, cx, cz, i, k, 0);
    // The skirt: north, east, south, west.
    for (0..samples) |i| writeVertex(&words, w, h, cx, cz, i, 0, 1);
    for (0..samples) |k| writeVertex(&words, w, h, cx, cz, squares, k, 1);
    for (0..samples) |i| writeVertex(&words, w, h, cx, cz, i, squares, 1);
    for (0..samples) |k| writeVertex(&words, w, h, cx, cz, 0, k, 1);
}

fn writeVertex(words: *Words, w: *const Work, h: Head, cx: usize, cz: usize, i: usize, k: usize, skirt: u32) void {
    const x = cx * squares + i;
    const z = cz * squares + k;
    const material: u32 = w.materials[z * (block_squares + 1) + x];
    words.put(@as(u32, @intCast(i | k << 6)) | skirt << 12 | material << 16);
    words.put(metres(w.heights[index(@intCast(x), @intCast(z))], h.step));
    words.put(slopes(w, h, i, k, 1));
    words.put(slopes(w, h, i, k, 2));
}

/// The bits of the height as an `f32`.
fn metres(v: i32, step: u32) u32 {
    return @bitCast(@as(f32, @floatFromInt(@as(i64, v) * step)) / 65536);
}

/// The key of `stream/Grid.roc`, for `y` 0.
fn gridKey(level: u8, x: i32, z: i32) u64 {
    const middle = 1 << 19;
    return @as(u64, level) << 60 | @as(u64, middle) << 40 | @as(u64, @intCast(z + middle)) << 20 | @as(u64, @intCast(x + middle));
}

/// Fills `smooth` for a cell and the 2 rows around it, in 1/256 step. The light on flat ground would show the
/// steps as lines, so the slopes come from a mean of 5 x 5 heights. Where the mean is far from the
/// height, the ground is rough, and the height stays.
fn smoothen(w: *Work, level: u8, left: i32, top: i32) void {
    const parts = [5]i32{ 1, 4, 6, 4, 1 };
    const near = @as(i64, 128) << @intCast(level);
    for (0..samples + 4) |k| for (0..samples + 4) |i| {
        const at = index(left + @as(i32, @intCast(i)) - 2, top + @as(i32, @intCast(k)) - 2);
        var sum: i64 = 0;
        for (parts, 0..) |pz, dz| for (parts, 0..) |px, dx| {
            sum += @as(i64, pz * px) * w.heights[at + dz * side + dx - 2 * side - 2];
        };
        const own = @as(i64, w.heights[at]) * 256;
        const off = sum - own;
        const far: i64 = @intCast(@abs(off));
        const part = if (far <= near) off else if (far >= 2 * near) 0 else @divTrunc(off * (2 * near - far), far);
        w.smooth[k * (samples + 4) + i] = @intCast(own + part);
    };
}

/// The slopes along x and z at a vertex from the heights `reach` samples away, as `pack_slope` of
/// `Terrain.roc` packs them.
fn slopes(w: *const Work, h: Head, i: usize, k: usize, reach: usize) u32 {
    const row = samples + 4;
    const at = (k + 2) * row + i + 2;
    const run = @as(i64, h.spacing) * @as(i64, @intCast(2 * reach)) << @intCast(h.level);
    return slope(@as(i64, w.smooth[at + reach]) - w.smooth[at - reach], run, h.step) |
        slope(@as(i64, w.smooth[at + reach * row]) - w.smooth[at - reach * row], run, h.step) << 16;
}

/// `rise` in 1/256 step and `run` in 1/65536 metre, as `g / (1 + |g|)` in 16 bits.
fn slope(rise: i64, run: i64, step: u32) u32 {
    const a = rise * step >> 8;
    const whole = run + @as(i64, @intCast(@abs(a)));
    const e = @divFloor(2 * 32767 * a + whole, 2 * whole);
    return @as(u16, @bitCast(@as(i16, @intCast(e))));
}

// ---------------------------------------------------------------- the encoder

/// Samples of a whole world, the first row in the north, and how they become heights.
pub const Land = struct {
    width: u32,
    height: u32,
    /// `width * height` texels.
    texels: []const u16,
    /// The number of the material of each texel, or none.
    materials: []const u8,
    /// Metres of the texel 0, and from one texel value to the next.
    low: f64,
    scale: f64,
    /// As in `Head`.
    step: u32,
    spacing: u32,
    /// The cell of level 0 whose corner has the first texel.
    first_x: i32 = 0,
    first_z: i32 = 0,

    fn texel(l: *const Land, x: i64, z: i64) usize {
        const u: usize = @intCast(std.math.clamp(x - @as(i64, l.first_x) * squares, 0, l.width - 1));
        const v: usize = @intCast(std.math.clamp(z - @as(i64, l.first_z) * squares, 0, l.height - 1));
        return v * l.width + u;
    }
    /// The cells of a level that have a part of the land.
    pub fn cells(l: *const Land, level: u5) struct { x: i64, z: i64, end_x: i64, end_z: i64 } {
        const span = @as(i64, squares) << level;
        const x = @as(i64, l.first_x) * squares;
        const z = @as(i64, l.first_z) * squares;
        return .{
            .x = @divFloor(x, span),
            .z = @divFloor(z, span),
            // The last texel is the end of the last square.
            .end_x = @max(@divFloor(x, span) + 1, std.math.divCeil(i64, x + l.width - 1, span) catch unreachable),
            .end_z = @max(@divFloor(z, span) + 1, std.math.divCeil(i64, z + l.height - 1, span) catch unreachable),
        };
    }
    /// The height of a sample at a level, in steps. `x` and `z` count the samples of that level.
    pub fn heightAt(l: *const Land, level: u5, x: i64, z: i64) error{Unfit}!i32 {
        const m = l.low + l.scale * @as(f64, @floatFromInt(l.texels[l.texel(x << level, z << level)]));
        const shift: u5 = if (@mod(x, squares) == 0 or @mod(z, squares) == 0) 0 else level;
        const unit = @as(f64, @floatFromInt(@as(u64, l.step) << shift)) / 65536;
        const n = @round(m / unit);
        if (!(@abs(n) * std.math.ldexp(@as(f64, 1), shift) <= max_height)) return error.Unfit;
        return @as(i32, @intFromFloat(n)) << shift;
    }
};

/// The slices of a block: slice `n` is from byte `2 * n` to the end. `x` and `z` name its first cell,
/// in cells of `level`. The caller frees it. `Unfit`: a height, a cell or the spacing is past the limits.
pub fn encode(gpa: Allocator, land: *const Land, level: u5, x: i32, z: i32) (Allocator.Error || error{Unfit})![]u8 {
    const h: Head = .{ .level = level, .x = x, .z = z, .step = land.step, .spacing = land.spacing };
    if (level > max_level or !h.fits()) return error.Unfit;
    const w = try gpa.create(Work);
    defer gpa.destroy(w);
    const free = try gpa.create([side * side]bool);
    defer gpa.destroy(free);
    const left = @as(i64, x) * squares;
    const top = @as(i64, z) * squares;
    const span = @as(i64, 1) << level;
    // Nobody draws a cell without land, so only the rows that the slopes of its neighbours need are kept.
    const with_land = land.cells(level);
    const west = with_land.x * squares - apron;
    const north = with_land.z * squares - apron;
    const east = with_land.end_x * squares + apron;
    const south = with_land.end_z * squares + apron;
    for (0..side) |k| for (0..side) |i| {
        const sx = left + @as(i64, @intCast(i)) - apron;
        const sz = top + @as(i64, @intCast(k)) - apron;
        w.heights[k * side + i] = try land.heightAt(level, sx, sz);
        free[k * side + i] = sx < west or sx > east or sz < north or sz > south;
    };
    const n = block_squares + 1;
    for (0..n) |k| for (0..n) |i| {
        const at = land.texel((left + @as(i64, @intCast(i))) * span, (top + @as(i64, @intCast(k))) * span);
        w.materials[k * n + i] = if (land.materials.len > 0) land.materials[at] else 0;
        if (w.materials[k * n + i] > max_material) return error.Unfit;
    };

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (0..slices) |_| try out.appendSlice(gpa, &.{ kind, version });
    try out.append(gpa, body_mark);
    for ([_]u32{ h.level, fold(h.x), fold(h.z), h.step, h.spacing }) |v| try nib.putVar(gpa, &out, v);
    var writer: nib.Writer = .{ .gpa = gpa };
    // A writer meets no damaged number, because `heightAt` checks the heights. The guesses in the
    // free places can leave the range.
    code(&writer, w, level, free) catch {
        writer.parts.deinit(gpa);
        return error.Unfit;
    };
    const stream = try writer.finish();
    defer gpa.free(stream);
    try out.appendSlice(gpa, stream);
    return out.toOwnedSlice(gpa);
}
