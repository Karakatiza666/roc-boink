//! The recording side of one window of the DVUI GPU host: what DVUI's render calls become in the
//! frame records of P (`uiframe.zig`, `present.zig`). The DVUI backend (`platforms/dvui/host/
//! gpu_backend.zig`) gives DVUI's values in the plain types of this file. No DVUI, no SDL here.
//!
//! | DVUI call | Here |
//! | --- | --- |
//! | `textureCreate`, `textureUpdate`, `textureUpdateSubRect` | `create`, `update`: pixels in one of DVUI's 32-bit orders become RGBA or BGRA |
//! | `textureCreateTarget`, `textureClearTarget`, `renderTarget` | `createTarget`, `clearTarget`, `renderTarget` |
//! | `textureDestroy`, `textureDestroyTarget` | `destroy` |
//! | `textureBlend` | `blend`: kept per texture, the record has it per draw |
//! | `drawClippedTriangles` | `draw`: indices from the record start, the clip as a scissor |
//! | `readPixels`, `textureReadTarget` | `read`: a `Read` step, the record is handed and the UI waits |
//! | `renderPresent` | `present`: the record is handed |
//!
//! A record is taken at the first call of a frame and handed at `present`. When both records of
//! the window are in P, the UI waits for the older one. A read in the middle of a frame hands the
//! record early; the window draws before it go into the next record again, so the window part
//! that P presents is always the whole frame.
const std = @import("std");
const uiframe = @import("uiframe.zig");
const Present = @import("present.zig").Present;

pub const Rect = uiframe.Rect;

/// The frames that began with both records of their window in P, so that the UI had to wait.
pub var slot_waits: u32 = 0;
/// The ids of all windows: P has one texture table.
pub var ids: uiframe.Ids = .{};
/// The blend of each texture (DVUI sets it per texture, until set again).
var blends: std.AutoHashMapUnmanaged(u32, uiframe.Blend) = .empty;

/// The byte order of 4-byte pixels: where R, G, B and A are (null: no alpha, opaque).
pub const Order = struct {
    r: u2,
    g: u2,
    b: u2,
    a: ?u2,

    pub const rgba: Order = .{ .r = 0, .g = 1, .b = 2, .a = 3 };
    pub const bgra: Order = .{ .r = 2, .g = 1, .b = 0, .a = 3 };
};

/// `px` in `order` as rows in the order of P (`out`: RGBA or BGRA); `out` is `px` when no change is
/// needed.
fn convert(order: Order, px: []const u8, buf: *std.ArrayList(u8), gpa: std.mem.Allocator) !struct { []const u8, uiframe.Order } {
    if (std.meta.eql(order, Order.rgba)) return .{ px, .rgba };
    if (std.meta.eql(order, Order.bgra)) return .{ px, .bgra };
    buf.clearRetainingCapacity();
    try buf.resize(gpa, px.len);
    var i: usize = 0;
    while (i + 4 <= px.len) : (i += 4) {
        const s = px[i..][0..4];
        buf.items[i] = s[order.r];
        buf.items[i + 1] = s[order.g];
        buf.items[i + 2] = s[order.b];
        buf.items[i + 3] = if (order.a) |a| s[a] else 255;
    }
    return .{ buf.items, .rgba };
}

/// The scissor of a clip rectangle in physical pixels (whole values), within the first quadrant.
pub fn scissor(x: f32, y: f32, w: f32, h: f32) Rect {
    const x0 = @max(x, 0);
    const y0 = @max(y, 0);
    const x1 = @max(x + w, x0);
    const y1 = @max(y + h, y0);
    const cap: f32 = 1 << 24;
    return .{ .x = @intFromFloat(@min(x0, cap)), .y = @intFromFloat(@min(y0, cap)), .w = @intFromFloat(@min(x1 - x0, cap)), .h = @intFromFloat(@min(y1 - y0, cap)) };
}

/// The physical pixels of one window coordinate (SDL's mouse motion is in window coordinates).
pub fn pointerScale(pixel_width: f32, window_width: f32) f32 {
    return if (window_width == 0) 1.0 else pixel_width / window_width;
}

/// The window draws of a record that was handed early, for the next record.
const Carry = struct {
    vertices: std.ArrayList(uiframe.Vertex) = .empty,
    indices: std.ArrayList(uiframe.Index) = .empty,
    draws: std.ArrayList(uiframe.Draw) = .empty,
    destroys: std.ArrayList(u32) = .empty,
    target: u32 = 0,
    on: bool = false,

    fn deinit(k: *Carry, gpa: std.mem.Allocator) void {
        k.vertices.deinit(gpa);
        k.indices.deinit(gpa);
        k.draws.deinit(gpa);
        k.destroys.deinit(gpa);
    }
};

pub const Window = struct {
    gpa: std.mem.Allocator,
    p: *Present,
    /// The window of P.
    id: u32,
    /// The size of the frame in physical pixels.
    w: u32 = 0,
    h: u32 = 0,
    /// The turn's frame number (0: no frame loop).
    frame: u64 = 0,
    rec: ?*uiframe.Record = null,
    /// The numbers of the records handed, the last two.
    seqs: [2]u64 = .{ 0, 0 },
    carry: Carry = .{},
    scratch: std.ArrayList(u8) = .empty,
    /// Records handed (tests and the check line of the host).
    handed: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, p: *Present, id: u32) Window {
        return .{ .gpa = gpa, .p = p, .id = id };
    }

    /// The window goes: its record goes back, P draws what it has, then forgets the window.
    /// `alive` false: P is stopped already.
    pub fn deinit(win: *Window, alive: bool) void {
        if (alive) {
            if (win.rec) |r| win.p.drop(r);
            win.p.removeWindow(win.id);
        }
        win.rec = null;
        win.carry.deinit(win.gpa);
        win.scratch.deinit(win.gpa);
    }

    /// A new frame at `w` x `h` physical pixels.
    pub fn begin(win: *Window, w: u32, h: u32, frame: u64) void {
        win.w = w;
        win.h = h;
        win.frame = frame;
        if (win.rec) |r| {
            r.w = w;
            r.h = h;
            r.frame = frame;
        }
    }

    /// The record of this frame: a free one (after a wait for the older one in P when both are
    /// in use), with the draws of an early read first.
    pub fn record(win: *Window) !*uiframe.Record {
        if (win.rec) |r| return r;
        var got = win.p.record(win.id, win.w, win.h, win.frame);
        // Both records are in P: wait for the older, then for the newer one.
        if (got == null) slot_waits += 1;
        for (win.seqs) |seq| {
            if (got != null) break;
            win.p.wait(seq);
            got = win.p.record(win.id, win.w, win.h, win.frame);
        }
        const r = got orelse return error.NoRecord;
        win.rec = r;
        if (win.carry.on) {
            const k = &win.carry;
            try r.vertices.appendSlice(r.gpa, k.vertices.items);
            try r.indices.appendSlice(r.gpa, k.indices.items);
            for (k.draws.items) |d| try r.steps.append(r.gpa, .{ .draw = d });
            for (k.destroys.items) |id| try r.destroy(id);
            try r.renderTarget(k.target);
            k.on = false;
        }
        return r;
    }

    pub fn create(win: *Window, order: Order, pixels: []const u8, w: u32, h: u32, filter: uiframe.Filter, wrap_u: uiframe.Wrap, wrap_v: uiframe.Wrap) !u32 {
        const r = try win.record();
        const px, const o = try convert(order, pixels[0 .. @as(usize, w) * h * 4], &win.scratch, win.gpa);
        const id = ids.take();
        try r.create(.{ .id = id, .w = w, .h = h, .filter = filter, .wrap_u = wrap_u, .wrap_v = wrap_v, .order = o }, px);
        return id;
    }

    /// New pixels for `rect` of texture `id` (`tex_w` wide); `rows` starts at the texture's first
    /// row, as DVUI gives it. The texture keeps the byte order it was made with: `order` must give
    /// the same one.
    pub fn update(win: *Window, id: u32, order: Order, tex_w: u32, rect: Rect, rows: [*]const u8) !void {
        const r = try win.record();
        const pitch = @as(usize, tex_w) * 4;
        // Whole rows from the row of `rect.y`, as `Record.update` reads them.
        const px, _ = try convert(order, rows[rect.y * pitch ..][0 .. rect.h * pitch], &win.scratch, win.gpa);
        try r.update(id, tex_w, rect, px.ptr);
    }

    pub fn createTarget(win: *Window, w: u32, h: u32, filter: uiframe.Filter, wrap_u: uiframe.Wrap, wrap_v: uiframe.Wrap) !u32 {
        const r = try win.record();
        const id = ids.take();
        try r.create(.{ .id = id, .w = w, .h = h, .filter = filter, .wrap_u = wrap_u, .wrap_v = wrap_v, .target = true }, &.{});
        return id;
    }

    pub fn clearTarget(win: *Window, id: u32) !void {
        try (try win.record()).clearTarget(id);
    }

    pub fn renderTarget(win: *Window, id: ?u32) !void {
        try (try win.record()).renderTarget(id);
    }

    pub fn destroy(win: *Window, id: u32) !void {
        _ = blends.remove(id);
        try (try win.record()).destroy(id);
    }

    pub fn blend(win: *Window, id: u32, b: uiframe.Blend) !void {
        try blends.put(win.gpa, id, b);
    }

    /// Triangles; a texture draws with its blend. `clip`: whole physical pixels.
    pub fn draw(win: *Window, src: uiframe.Source, vtx: []const uiframe.Vertex, idx: anytype, clip: ?Rect) !void {
        const r = try win.record();
        const b: uiframe.Blend = switch (src) {
            .texture => |id| blends.get(id) orelse .over,
            else => .over,
        };
        switch (@typeInfo(@TypeOf(idx)).pointer.child) {
            u16 => try r.draw(src, b, vtx, idx, clip),
            u32 => try r.draw32(src, b, vtx, idx, clip),
            else => @compileError("indices are u16 or u32"),
        }
    }

    /// Read `rect` of target `id` (0: the window) as drawn so far, into `out` (RGBA rows, as the
    /// target keeps them: premultiplied). The UI waits for P.
    pub fn read(win: *Window, id: u32, rect: Rect, out: []u8) !void {
        const r = try win.record();
        try r.read(id, rect, out);
        try win.keep(r);
        if (id != 0) r.window_part = false;
        const seq = try win.hand(r);
        win.p.wait(seq);
        const ok = r.steps.items[r.steps.items.len - 1].read.ok;
        if (!ok) return error.ReadFailed;
    }

    /// The window draws and the destroys of `r` for the next record (`record`).
    fn keep(win: *Window, r: *uiframe.Record) !void {
        const k = &win.carry;
        k.vertices.clearRetainingCapacity();
        k.indices.clearRetainingCapacity();
        k.draws.clearRetainingCapacity();
        k.destroys.clearRetainingCapacity();
        try k.vertices.appendSlice(win.gpa, r.vertices.items);
        try k.indices.appendSlice(win.gpa, r.indices.items);
        var at: u32 = 0;
        for (r.steps.items) |s| switch (s) {
            .target => |id| at = id,
            .draw => |d| if (at == 0) try k.draws.append(win.gpa, d),
            else => {},
        };
        k.target = r.target;
        // A texture that the frame destroys may be drawn again by the next record.
        var n: usize = 0;
        for (r.ops.items) |op| switch (op) {
            .destroy => |id| try k.destroys.append(win.gpa, id),
            else => {
                r.ops.items[n] = op;
                n += 1;
            },
        };
        r.ops.shrinkRetainingCapacity(n);
        k.on = true;
    }

    fn hand(win: *Window, r: *uiframe.Record) !u64 {
        r.w = win.w;
        r.h = win.h;
        r.frame = win.frame;
        win.rec = null;
        const seq = win.p.hand(r) catch |e| {
            win.p.drop(r);
            return e;
        };
        win.seqs = .{ win.seqs[1], seq };
        win.handed += 1;
        return seq;
    }

    /// The frame is done: hand its record (after an early read, the draws kept for it).
    pub fn present(win: *Window) !?u64 {
        if (win.rec == null and !win.carry.on) return null;
        return try win.hand(try win.record());
    }
};

test "a clip rectangle becomes a scissor in the first quadrant" {
    try std.testing.expectEqual(Rect{ .x = 0, .y = 2, .w = 5, .h = 3 }, scissor(-3, 2, 8, 3));
    try std.testing.expectEqual(Rect{ .x = 4, .y = 4, .w = 0, .h = 0 }, scissor(4, 4, -2, -1));
}

test "pixels in another byte order become RGBA" {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(std.testing.allocator);
    const argb = [_]u8{ 10, 20, 30, 40, 11, 21, 31, 41 };
    const px, const o = try convert(.{ .r = 1, .g = 2, .b = 3, .a = 0 }, &argb, &buf, std.testing.allocator);
    try std.testing.expectEqual(uiframe.Order.rgba, o);
    try std.testing.expectEqualSlices(u8, &.{ 20, 30, 40, 10, 21, 31, 41, 11 }, px);
    const x, _ = try convert(.{ .r = 0, .g = 1, .b = 2, .a = null }, &argb, &buf, std.testing.allocator);
    try std.testing.expectEqualSlices(u8, &.{ 10, 20, 30, 255, 11, 21, 31, 255 }, x);
    const same, const o2 = try convert(Order.bgra, &argb, &buf, std.testing.allocator);
    try std.testing.expectEqual(uiframe.Order.bgra, o2);
    try std.testing.expectEqual(@as([*]const u8, &argb), same.ptr);
}
