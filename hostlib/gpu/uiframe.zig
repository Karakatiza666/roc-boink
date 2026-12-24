//! The DVUI frame record of the GPU host: what the UI thread draws in one DVUI frame of one
//! window, for the present thread P (`present.zig`). The UI thread writes a record and hands it to
//! P (`Present.hand`); P gives it back when it is done. No wgpu and no DVUI in this file.
//!
//! | Part | Content |
//! | --- | --- |
//! | ops | texture creates, uploads and destroys, in order; P runs them before the acquire, so a skipped record loses none (destroys run after the draws of the record) |
//! | steps | the draws, in order: target changes (`renderTarget`), target clears, draws, reads |
//! | vertices, indices | one array each; indices count from the start of the vertices |
//! | bytes | the pixels of the creates and uploads |
//!
//! Texture ids come from `Ids` and are never used again, so a stale id draws nothing.
const std = @import("std");

/// The layout of `dvui.Vertex`: position in physical pixels, premultiplied color, uv.
pub const Vertex = extern struct {
    pos: [2]f32,
    col: [4]u8,
    uv: [2]f32 = .{ 0, 0 },
};

comptime {
    std.debug.assert(@sizeOf(Vertex) == 20);
}

pub const Index = u32;

/// How the texels combine with the target (`dvui.Backend.TextureBlend`). All colors are
/// premultiplied.
pub const Blend = enum(u8) { over, add, copy };
pub const Filter = enum(u8) { linear, nearest };
pub const Wrap = enum(u8) { clamp, repeat };
/// The byte order of the pixels of a texture.
pub const Order = enum(u8) { rgba, bgra };

pub const Rect = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
};

/// What a draw samples: nothing (the vertex colors), a texture or target of the record's `Ids`, or
/// the texture of a GPU surface handle of the app (a canvas). A canvas is drawn as the queue left
/// it: P waits for the frame list of `Record.frame` first.
pub const Source = union(enum) {
    none,
    texture: u32,
    canvas: struct { handle: u64, filter: Filter = .linear },
};

/// A part of `Record.bytes`.
pub const Span = struct { at: usize, len: usize };

pub const Create = struct {
    id: u32,
    w: u32,
    h: u32,
    filter: Filter = .linear,
    wrap_u: Wrap = .clamp,
    wrap_v: Wrap = .clamp,
    order: Order = .rgba,
    /// A render target (`textureCreateTarget`): it starts transparent and has no pixels.
    target: bool = false,
    pixels: Span = .{ .at = 0, .len = 0 },
};

/// Tight rows of `rect`.
pub const Update = struct { id: u32, rect: Rect, pixels: Span };

pub const Op = union(enum) {
    create: Create,
    update: Update,
    destroy: u32,
};

pub const Draw = struct {
    source: Source,
    blend: Blend = .over,
    /// Physical pixels of the target; null: all of it.
    scissor: ?Rect = null,
    first: u32,
    count: u32,
};

/// Read `rect` of a target (0: the window) as RGBA rows into `out` (`rect.w * rect.h * 4` bytes,
/// the caller's memory until the record is done). P sets `ok`.
pub const Read = struct {
    id: u32,
    rect: Rect,
    out: []u8,
    ok: bool = false,
};

pub const Step = union(enum) {
    /// The draws go to target `id` from here (0: the window).
    target: u32,
    /// Target `id` becomes transparent; the draws stay on the current target.
    clear: u32,
    draw: Draw,
    read: Read,
};

/// The ids of textures and targets: never 0, never used twice.
pub const Ids = struct {
    next: u32 = 1,

    pub fn take(i: *Ids) u32 {
        const id = i.next;
        i.next +%= 1;
        if (i.next == 0) i.next = 1;
        return id;
    }
};

pub const Record = struct {
    gpa: std.mem.Allocator,
    window: u32 = 0,
    /// The turn's frame number: P waits until G has run its frame list. 0: no frame loop.
    frame: u64 = 0,
    /// The window's size in physical pixels.
    w: u32 = 0,
    h: u32 = 0,
    ops: std.ArrayList(Op) = .empty,
    steps: std.ArrayList(Step) = .empty,
    vertices: std.ArrayList(Vertex) = .empty,
    indices: std.ArrayList(Index) = .empty,
    bytes: std.ArrayList(u8) = .empty,
    /// The target of the next draws.
    target: u32 = 0,
    /// False: P runs the ops, the target passes and the reads, but does not draw or present the
    /// window (a read of a target in the middle of a frame; the UI draws the window again).
    window_part: bool = true,
    /// Set by `Present.hand`.
    seq: u64 = 0,

    pub fn init(gpa: std.mem.Allocator) Record {
        return .{ .gpa = gpa };
    }

    pub fn deinit(r: *Record) void {
        r.ops.deinit(r.gpa);
        r.steps.deinit(r.gpa);
        r.vertices.deinit(r.gpa);
        r.indices.deinit(r.gpa);
        r.bytes.deinit(r.gpa);
    }

    /// Empty it for a new frame; the memory stays.
    pub fn reset(r: *Record, window: u32, w: u32, h: u32, frame: u64) void {
        r.ops.clearRetainingCapacity();
        r.steps.clearRetainingCapacity();
        r.vertices.clearRetainingCapacity();
        r.indices.clearRetainingCapacity();
        r.bytes.clearRetainingCapacity();
        r.window = window;
        r.w = w;
        r.h = h;
        r.frame = frame;
        r.target = 0;
        r.seq = 0;
        r.window_part = true;
    }

    fn keep(r: *Record, pixels: []const u8) !Span {
        const at = r.bytes.items.len;
        try r.bytes.appendSlice(r.gpa, pixels);
        return .{ .at = at, .len = pixels.len };
    }

    /// A texture from `c.w * c.h * 4` premultiplied pixels (`textureCreate`), or a target.
    pub fn create(r: *Record, c: Create, pixels: []const u8) !void {
        var x = c;
        if (!c.target) {
            if (pixels.len != @as(usize, c.w) * c.h * 4) return error.WrongSize;
            x.pixels = try r.keep(pixels);
        }
        try r.ops.append(r.gpa, .{ .create = x });
    }

    /// New pixels for `rect` of a texture `tex_w` pixels wide. `rows` starts at the texture's row
    /// `rect.y` (`textureUpdateSubRect`: the row pitch is `tex_w * 4`).
    pub fn update(r: *Record, id: u32, tex_w: u32, rect: Rect, rows: [*]const u8) !void {
        const at = r.bytes.items.len;
        const pitch = @as(usize, tex_w) * 4;
        try r.bytes.ensureUnusedCapacity(r.gpa, @as(usize, rect.w) * rect.h * 4);
        for (0..rect.h) |y| r.bytes.appendSliceAssumeCapacity(rows[y * pitch + @as(usize, rect.x) * 4 ..][0 .. @as(usize, rect.w) * 4]);
        try r.ops.append(r.gpa, .{ .update = .{ .id = id, .rect = rect, .pixels = .{ .at = at, .len = r.bytes.items.len - at } } });
    }

    pub fn destroy(r: *Record, id: u32) !void {
        try r.ops.append(r.gpa, .{ .destroy = id });
    }

    /// The draws go to `id` from here (null or 0: the window).
    pub fn renderTarget(r: *Record, id: ?u32) !void {
        const t = id orelse 0;
        if (t == r.target) return;
        r.target = t;
        try r.steps.append(r.gpa, .{ .target = t });
    }

    pub fn clearTarget(r: *Record, id: u32) !void {
        try r.steps.append(r.gpa, .{ .clear = id });
    }

    /// Triangles of `vtx` by `idx` (indices into `vtx`). A draw with the same source, blend and
    /// scissor as the one before joins it.
    pub fn draw(r: *Record, source: Source, blend: Blend, vtx: []const Vertex, idx: []const u16, scissor: ?Rect) !void {
        return r.drawOf(u16, source, blend, vtx, idx, scissor);
    }

    /// `draw` with u32 indices (DVUI built with `vertex-index` u32).
    pub fn draw32(r: *Record, source: Source, blend: Blend, vtx: []const Vertex, idx: []const u32, scissor: ?Rect) !void {
        return r.drawOf(u32, source, blend, vtx, idx, scissor);
    }

    fn drawOf(r: *Record, comptime I: type, source: Source, blend: Blend, vtx: []const Vertex, idx: []const I, scissor: ?Rect) !void {
        if (idx.len == 0) return;
        if (scissor) |s| if (s.w == 0 or s.h == 0) return;
        const base: u32 = @intCast(r.vertices.items.len);
        try r.vertices.appendSlice(r.gpa, vtx);
        const first: u32 = @intCast(r.indices.items.len);
        try r.indices.ensureUnusedCapacity(r.gpa, idx.len);
        for (idx) |i| r.indices.appendAssumeCapacity(base + i);
        if (r.steps.items.len > 0) switch (r.steps.items[r.steps.items.len - 1]) {
            .draw => |*d| if (std.meta.eql(d.source, source) and d.blend == blend and std.meta.eql(d.scissor, scissor) and d.first + d.count == first) {
                d.count += @intCast(idx.len);
                return;
            },
            else => {},
        };
        try r.steps.append(r.gpa, .{ .draw = .{ .source = source, .blend = blend, .scissor = scissor, .first = first, .count = @intCast(idx.len) } });
    }

    /// Read `rect` of target `id` (0: the window) at this point of the frame.
    pub fn read(r: *Record, id: u32, rect: Rect, out: []u8) !void {
        if (out.len < @as(usize, rect.w) * rect.h * 4) return error.WrongSize;
        try r.steps.append(r.gpa, .{ .read = .{ .id = id, .rect = rect, .out = out } });
    }

    /// The reads of the record (after it is done).
    pub fn readsOk(r: *const Record) bool {
        for (r.steps.items) |s| switch (s) {
            .read => |x| if (!x.ok) return false,
            else => {},
        };
        return true;
    }
};

test "draws join when source, blend and scissor are the same; indices count from the record start" {
    var r = Record.init(std.testing.allocator);
    defer r.deinit();
    r.reset(1, 10, 10, 0);
    const v = [_]Vertex{ .{ .pos = .{ 0, 0 }, .col = .{ 255, 255, 255, 255 } }, .{ .pos = .{ 1, 0 }, .col = .{ 255, 255, 255, 255 } }, .{ .pos = .{ 0, 1 }, .col = .{ 255, 255, 255, 255 } } };
    try r.draw(.none, .over, &v, &.{ 0, 1, 2 }, null);
    try r.draw(.none, .over, &v, &.{ 0, 1, 2 }, null);
    try r.draw(.none, .add, &v, &.{ 0, 1, 2 }, null);
    try r.draw(.none, .add, &v, &.{ 0, 1, 2 }, .{ .x = 0, .y = 0, .w = 0, .h = 3 });
    try std.testing.expectEqual(@as(usize, 2), r.steps.items.len);
    try std.testing.expectEqual(@as(u32, 6), r.steps.items[0].draw.count);
    try std.testing.expectEqualSlices(u32, &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8 }, r.indices.items);
    try r.renderTarget(null);
    try std.testing.expectEqual(@as(usize, 2), r.steps.items.len);
    try r.renderTarget(5);
    try r.draw(.none, .add, &v, &.{ 0, 1, 2 }, null);
    try std.testing.expectEqual(@as(usize, 4), r.steps.items.len);
}

test "a sub-rectangle upload keeps tight rows; ids are never used twice" {
    var r = Record.init(std.testing.allocator);
    defer r.deinit();
    var tex: [4 * 3 * 4]u8 = undefined;
    for (&tex, 0..) |*b, i| b.* = @intCast(i);
    try r.update(7, 4, .{ .x = 1, .y = 1, .w = 2, .h = 2 }, tex[4 * 4 ..].ptr);
    const u = r.ops.items[0].update;
    try std.testing.expectEqualSlices(u8, &.{ 20, 21, 22, 23, 24, 25, 26, 27, 36, 37, 38, 39, 40, 41, 42, 43 }, r.bytes.items[u.pixels.at..][0..u.pixels.len]);
    try std.testing.expectError(error.WrongSize, r.create(.{ .id = 1, .w = 2, .h = 2 }, &.{ 1, 2, 3 }));
    var ids: Ids = .{};
    const a = ids.take();
    const b = ids.take();
    try std.testing.expect(a != 0 and b != a);
    ids.next = std.math.maxInt(u32);
    _ = ids.take();
    try std.testing.expect(ids.take() != 0);
}
