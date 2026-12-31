//! The encoders as a tool of asset plugins: `args` name the kind, and the input and the output are bytes.
//! All numbers are U32, little endian. `effort` is `quick` or `full`.
//!
//! The second of `args` can be the form of the input, as `v1`. The package `gltf` and a host can come from different
//! releases, and an input of another form can make a wrong picture with no error. So a change of an input in the
//! table raises `form` here and in packages/gltf/Texture.roc of rocconstein. `args` with no form have form 1.
//!
//! | `args` | Input | Output |
//! |---|---|---|
//! | `version` | nothing | a text that changes with the code of the encoders |
//! | `bytes` | any bytes | a slice |
//! | `mesh` | the number of models, the bytes of the vertices, of the skinned vertices and of the indices; for each model the vertices, the indices, 1 for a skin plus 2 for an order, and then the numbers of `mesh.Model` from `grid` on; the three blocks | the place and the length of the three slices, then their bytes, in which they overlap |
//! | `picture`, role, effort | the width, the height and the levels of the texture; the first of its small levels, or 0; the texel where no file is, red in the lowest byte; the number of PNG or JPEG files; for each file the channels it gives (1 red, 2 green, 4 blue, 8 alpha) plus 16 times the texels around it that repeat its outer ones, plus 256 when alpha gets 255 minus red, its left, top, width and height in the texture, and its length; the files | the length of the slice with the small levels, this slice, and the slice with all levels. For a file that is damaged, or no PNG or JPEG: only its number, from 0 |
//! | `land` | see `land.zig` | see `land.zig` |
//! | `motion`, effort | the number of models and of clips, the bytes of the keys, of the joints and of the skinned vertices; for each model and each clip the fields of `motion.Model` and `motion.Clip`; the three blocks | a slice |
const std = @import("std");
const pack = @import("pack.zig");
const mesh = pack.mesh;
const motion = pack.motion;
const files = @import("files.zig");
const land = @import("land.zig");
const Allocator = std.mem.Allocator;

pub const Error = Allocator.Error || error{
    /// `args` name no encoder.
    Unknown,
    /// The input does not have the form of the table.
    BadInput,
    /// The input has another form than `form`.
    OtherForm,
};

pub const form = 1;

/// The files of the encoders. A change of one of them makes all slices again.
const sources = [_][]const u8{
    @embedFile("blocks.zig"),
    @embedFile("coder.zig"),
    @embedFile("files.zig"),
    @embedFile("heights.zig"),
    @embedFile("image"),
    @embedFile("land.zig"),
    @embedFile("lz.zig"),
    @embedFile("mesh.zig"),
    @embedFile("motion.zig"),
    @embedFile("nibble.zig"),
    @embedFile("pack.zig"),
    @embedFile("picture.zig"),
    @embedFile("picture_write.zig"),
    @embedFile("pixels.zig"),
    @embedFile("tables/colour.bin"),
    @embedFile("tables/mask.bin"),
    @embedFile("tables/normal.bin"),
    @embedFile("tool.zig"),
};

/// The output is in `arena`, and so is what the encoder used.
pub fn run(arena: Allocator, all: []const []const u8, input: []const u8) Error![]const u8 {
    if (all.len == 0) return error.Unknown;
    const given = if (all.len > 1 and std.mem.startsWith(u8, all[1], "v")) std.fmt.parseInt(u32, all[1][1..], 10) catch null else null;
    if ((given orelse 1) != form) return error.OtherForm;
    const args = if (given == null) all else try std.mem.concat(arena, []const u8, &.{ all[0..1], all[2..] });
    const kind = std.meta.stringToEnum(enum { version, bytes, picture, mesh, motion, land }, args[0]) orelse return error.Unknown;
    return switch (kind) {
        .version => version(arena),
        .bytes => pack.packBytes(arena, input),
        .mesh => packMesh(arena, input),
        .picture => packPicture(arena, input, if (args.len > 1) args[1] else "", try effortOf(pack.picture_write.Effort, args, 2)),
        .land => land.run(arena, input),
        .motion => packMotion(arena, input, try effortOf(motion.Effort, args, 1)),
    };
}

fn effortOf(comptime T: type, args: []const []const u8, at: usize) error{Unknown}!T {
    return if (args.len > at) std.meta.stringToEnum(T, args[at]) orelse error.Unknown else .full;
}

fn version(arena: Allocator) Error![]const u8 {
    // Not Wyhash: a file with its constants can hide a change before them.
    var h: std.hash.XxHash64 = .init(0);
    for (sources) |s| h.update(s);
    return std.fmt.allocPrint(arena, "{x:0>16}", .{h.final()});
}

/// Takes numbers and blocks from the front of an input.
pub const Input = struct {
    rest: []const u8,

    pub fn number(in: *Input) error{BadInput}!u32 {
        return std.mem.readInt(u32, (try in.block(4))[0..4], .little);
    }
    pub fn block(in: *Input, len: usize) error{BadInput}![]const u8 {
        if (len > in.rest.len) return error.BadInput;
        defer in.rest = in.rest[len..];
        return in.rest[0..len];
    }
    fn blocks(in: *Input, sizes: [3]u32) error{BadInput}![3][]const u8 {
        var out: [3][]const u8 = undefined;
        for (&out, sizes) |*b, n| b.* = try in.block(n);
        return if (in.rest.len == 0) out else error.BadInput;
    }
    /// A list of this many items must be there.
    pub fn check(in: *const Input, count: u32, size: usize) error{BadInput}!void {
        if (count > in.rest.len / size) return error.BadInput;
    }
    fn sizes3(in: *Input) error{BadInput}![3]u32 {
        return .{ try in.number(), try in.number(), try in.number() };
    }
    fn small(in: *Input, comptime T: type) error{BadInput}!T {
        return std.math.cast(T, try in.number()) orelse error.BadInput;
    }
};

fn packMesh(arena: Allocator, input: []const u8) Error![]const u8 {
    var in: Input = .{ .rest = input };
    const count = try in.number();
    const sizes = try in.sizes3();
    try in.check(count, 32);
    const models = try arena.alloc(mesh.Model, count);
    for (models) |*m| {
        const vertices = try in.number();
        const indices = try in.number();
        const flags = try in.number();
        m.* = .{
            .vertices = vertices,
            .indices = indices,
            .skinned = flags & 1 != 0,
            .ordered = flags & 2 != 0,
            .grid = try in.small(u4),
            .normal_bits = try in.small(u5),
            .u_bits = try in.small(u5),
            .v_bits = try in.small(u5),
            .aspect = try in.small(u16),
        };
        if (m.normal_bits < 2 or m.normal_bits > 15 or @min(m.u_bits, m.v_bits) < 1 or @max(m.u_bits, m.v_bits) > 16 or m.aspect == 0) return error.BadInput;
    }
    const b = try in.blocks(sizes);
    var out: std.ArrayList(u8) = .empty;
    var ranges: [3]mesh.Range = undefined;
    var bytes: []const u8 = "";
    if (pack.packMesh(arena, b[0], b[1], b[2], models)) |z| {
        ranges = .{ z.vertices, z.skinned, z.indices };
        bytes = z.bytes;
    } else |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unfit => {
            var all: std.ArrayList(u8) = .empty;
            for (&ranges, b) |*r, block| {
                const slice = if (block.len > 0) try pack.packBytes(arena, block) else "";
                r.* = .{ .at = all.items.len, .len = slice.len };
                try all.appendSlice(arena, slice);
            }
            bytes = all.items;
        },
    }
    for (ranges) |r| for ([2]usize{ r.at, r.len }) |n| {
        try out.appendSlice(arena, try word(arena, n));
    };
    try out.appendSlice(arena, bytes);
    return out.items;
}

fn packPicture(arena: Allocator, input: []const u8, role: []const u8, effort: pack.picture_write.Effort) Error![]const u8 {
    const is_exact = std.mem.eql(u8, role, "pixels");
    const loss = std.meta.stringToEnum(pack.picture_write.Role, role) orelse if (is_exact) null else return error.Unknown;
    var in: Input = .{ .rest = input };
    const width, const height, const levels = try in.sizes3();
    const first_small = try in.number();
    const fill = try in.number();
    if (@min(width, height) == 0 or @max(width, height) > files.max_side) return error.BadInput;
    if (levels == 0 or levels > 32 - @clz(@max(width, height)) or first_small >= levels) return error.BadInput;
    const count = try in.number();
    try in.check(count, 24);
    const parts = try arena.alloc(struct { place: files.Place, len: u32 }, count);
    for (parts) |*p| {
        const how = try in.small(u9);
        p.* = .{ .place = .{ .channels = @truncate(how), .edge = @truncate(how >> 4), .turned = how >> 8 == 1, .left = try in.number(), .top = try in.number(), .width = try in.number(), .height = try in.number() }, .len = try in.number() };
        const at = p.place;
        if (!fits(at.left, at.width, at.edge, width) or !fits(at.top, at.height, at.edge, height)) return error.BadInput;
    }
    const rgba = try arena.alloc(u8, @as(usize, width) * height * 4);
    for (std.mem.bytesAsSlice([4]u8, rgba)) |*t| std.mem.writeInt(u32, t, fill, .little);
    for (parts, 0..) |p, i| if (!try files.add(arena, try in.block(p.len), p.place, rgba, width)) return word(arena, i);
    if (in.rest.len > 0) return error.BadInput;

    const srgb = loss == null or loss == .colour;
    var small: []const u8 = "";
    if (first_small > 0) {
        var above: []const u8 = rgba;
        for (0..first_small) |l| {
            const w = pack.picture.side(width, l);
            const h = pack.picture.side(height, l);
            const next = try arena.alloc(u8, @as(usize, pack.picture.side(w, 1)) * pack.picture.side(h, 1) * 4);
            pack.picture.halve(above, w, h, srgb, next);
            above = next;
        }
        small = try packTexels(arena, above, pack.picture.side(width, first_small), pack.picture.side(height, first_small), levels - first_small, loss, effort);
    }
    const whole = try packTexels(arena, rgba, width, height, levels, loss, effort);
    return std.mem.concat(arena, u8, &.{ try word(arena, small.len), small, whole });
}

/// Whether `len` texels from `at` with `edge` more on each side lie in `side` texels.
fn fits(at: u32, len: u32, edge: u32, side: u32) bool {
    return at >= edge and at <= side and len <= side - at and edge <= side - at - len and (len > 0 or edge == 0);
}

fn word(arena: Allocator, n: usize) Allocator.Error![]const u8 {
    const out = try arena.create([4]u8);
    std.mem.writeInt(u32, out, @intCast(n), .little);
    return out;
}

fn packTexels(arena: Allocator, rgba: []const u8, width: u32, height: u32, levels: u32, loss: ?pack.picture_write.Role, effort: pack.picture_write.Effort) Error![]const u8 {
    const role = loss orelse return pack.packPixels(arena, rgba, width, height, @intCast(levels), true);
    const coded = try pack.packPicture(arena, rgba, width, height, levels, role, effort);
    if (effort == .quick) return coded;
    // A picture with few colours, as many models have, is often smaller without loss.
    const texels = try arena.dupe(u8, rgba);
    if (role == .normal) for (std.mem.bytesAsSlice([4]u8, texels)) |*t| {
        t[2] = 255;
        t[3] = 255;
    };
    const exact = try pack.packPixels(arena, texels, width, height, @intCast(levels), role == .colour);
    return if (exact.len <= coded.len) exact else coded;
}

fn packMotion(arena: Allocator, input: []const u8, effort: motion.Effort) Error![]const u8 {
    var in: Input = .{ .rest = input };
    const model_count = try in.number();
    const clip_count = try in.number();
    const sizes = try in.sizes3();
    try in.check(model_count, 16);
    const models = try arena.alloc(motion.Model, model_count);
    for (models) |*m| m.* = .{ .first_vertex = try in.number(), .vertices = try in.number(), .first_joint = try in.number(), .extent = @bitCast(try in.number()) };
    try in.check(clip_count, 20);
    const clips = try arena.alloc(motion.Clip, clip_count);
    for (clips) |*c| c.* = .{ .samples = try in.number(), .joints = try in.number(), .first_joint = try in.number(), .loops = try in.number() != 0, .extent = @bitCast(try in.number()) };
    const b = try in.blocks(sizes);
    return pack.packMotion(arena, b[0], b[1], b[2], models, clips, effort) catch |e| switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        error.Unfit => pack.packBytes(arena, b[0]),
    };
}

const samples = @import("samples.zig");
const testing = std.testing;

fn numbers(arena: Allocator, list: []const u32) ![]u8 {
    const out = try arena.alloc(u8, 4 * list.len);
    for (list, 0..) |n, i| std.mem.writeInt(u32, out[4 * i ..][0..4], n, .little);
    return out;
}
fn concat(arena: Allocator, parts: []const []const u8) ![]u8 {
    return std.mem.concat(arena, u8, parts);
}
fn len32(b: []const u8) u32 {
    return @intCast(b.len);
}

test "the tool gives the slices of the encoders" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const text = "some bytes, some bytes";
    try testing.expectEqualSlices(u8, try pack.packBytes(arena, text), try run(arena, &.{"bytes"}, text));

    var prng: std.Random.DefaultPrng = .init(5);
    const source, const models = try samples.meshes(arena, prng.random(), 9);
    var in: std.ArrayList(u32) = .empty;
    try in.appendSlice(arena, &.{ @intCast(models.len), len32(source[0]), len32(source[1]), len32(source[2]) });
    for (models) |m| try in.appendSlice(arena, &.{ m.vertices, m.indices, @as(u32, @intFromBool(m.skinned)) | @as(u32, @intFromBool(m.ordered)) << 1, m.grid, m.normal_bits, m.u_bits, m.v_bits, m.aspect });
    const whole = try concat(arena, &.{ try numbers(arena, in.items), source[0], source[1], source[2] });
    const z = try pack.packMesh(arena, source[0], source[1], source[2], models);
    const got = try run(arena, &.{"mesh"}, whole);
    const table = try numbers(arena, &.{ @intCast(z.vertices.at), @intCast(z.vertices.len), @intCast(z.skinned.at), @intCast(z.skinned.len), @intCast(z.indices.at), @intCast(z.indices.len) });
    try testing.expectEqualSlices(u8, try concat(arena, &.{ table, z.bytes }), got);
    for (0..whole.len) |n| if (run(arena, &.{"mesh"}, whole[0..n])) |_| return error.Taken else |e| try testing.expectEqual(error.BadInput, e);

    const f = try samples.figure(arena, 2);
    in.clearRetainingCapacity();
    try in.appendSlice(arena, &.{ @intCast(f.models.len), @intCast(f.clips.len), len32(f.keys), len32(f.joints), len32(f.skinned) });
    for (f.models) |m| try in.appendSlice(arena, &.{ m.first_vertex, m.vertices, m.first_joint, @bitCast(m.extent) });
    for (f.clips) |c| try in.appendSlice(arena, &.{ c.samples, c.joints, c.first_joint, @intFromBool(c.loops), @bitCast(c.extent) });
    const keys = try concat(arena, &.{ try numbers(arena, in.items), f.keys, f.joints, f.skinned });
    for (std.enums.values(motion.Effort)) |effort| {
        try testing.expectEqualSlices(u8, try pack.packMotion(arena, f.keys, f.joints, f.skinned, f.models, f.clips, effort), try run(arena, &.{ "motion", @tagName(effort) }, keys));
    }
}

test "what a coder does not take goes in as bytes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // A row that no model has.
    const row: [20]u8 = @splat(3);
    const got = try run(arena, &.{"mesh"}, try concat(arena, &.{ try numbers(arena, &.{ 0, 20, 0, 0 }), &row }));
    var out: [20]u8 = undefined;
    try samples.decode(arena, got[24..][0..std.mem.readInt(u32, got[4..8], .little)], &out);
    try testing.expectEqualSlices(u8, &row, &out);
    // A key without a clip.
    const slice = try run(arena, &.{ "motion", "quick" }, try concat(arena, &.{ try numbers(arena, &.{ 0, 0, 20, 0, 0 }), &row }));
    try samples.decode(arena, slice, &out);
    try testing.expectEqualSlices(u8, &row, &out);
}

test "unknown arguments" {
    for ([_][]const []const u8{ &.{}, &.{"zip"}, &.{ "motion", "fast" } }) |args| try testing.expectError(error.Unknown, run(testing.allocator, args, ""));
}
