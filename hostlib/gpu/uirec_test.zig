//! `zig build gpu-zig-test`: the recording side of a window of the DVUI GPU host (`uirec.zig`) on
//! an offscreen window of P and a real adapter. No adapter: skipped, as present_test.zig.
const std = @import("std");
const gpu = @import("gpu");
const ui = gpu.uiframe;
const rec = gpu.uirec;
const Present = gpu.present.Present;

const gpa = std.heap.c_allocator;
const W = 32;
const H = 16;

fn noWake(_: ?*anyopaque, _: u64) void {}

fn required() bool {
    const v = std.c.getenv("BOINK_GPU_REQUIRED") orelse return false;
    return std.mem.eql(u8, std.mem.span(v), "1");
}

const Fix = struct {
    s: *gpu.Service,
    p: *Present,
    win: rec.Window,

    fn init() !?Fix {
        const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host" });
        var a = s.call(120, 0, "", "", 0);
        defer a.deinit(gpa);
        if (a.status == 6) {
            std.debug.print("[uirec-test] SKIP: no GPU adapter here: {s}\n", .{a.text});
            s.stop();
            if (required()) return error.NoAdapter;
            return null;
        }
        try std.testing.expectEqual(@as(u16, 200), a.status);
        const p = try Present.start(gpa, s, .{});
        var w = rec.Window.init(gpa, p, try p.addOffscreen(W, H));
        w.begin(W, H, 0);
        return .{ .s = s, .p = p, .win = w };
    }

    fn deinit(f: *Fix) void {
        f.win.deinit(true);
        f.p.stop();
        f.s.stop();
    }

    /// The whole window as drawn so far.
    fn shot(f: *Fix, out: *[W * H * 4]u8) !void {
        try f.win.read(0, .{ .x = 0, .y = 0, .w = W, .h = H }, out);
        try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
    }
};

fn quad(w: *rec.Window, src: ui.Source, x0: f32, y0: f32, x1: f32, y1: f32, col: [4]u8) !void {
    const v = [4]ui.Vertex{
        .{ .pos = .{ x0, y0 }, .col = col, .uv = .{ 0, 0 } },
        .{ .pos = .{ x1, y0 }, .col = col, .uv = .{ 1, 0 } },
        .{ .pos = .{ x1, y1 }, .col = col, .uv = .{ 1, 1 } },
        .{ .pos = .{ x0, y1 }, .col = col, .uv = .{ 0, 1 } },
    };
    const idx = [6]u32{ 0, 1, 2, 0, 2, 3 };
    try w.draw(src, &v, @as([]const u32, &idx), null);
}

const white = [4]u8{ 255, 255, 255, 255 };

fn solid(comptime n: usize, col: [4]u8) [n * 4]u8 {
    var b: [n * 4]u8 = undefined;
    for (0..n) |i| b[i * 4 ..][0..4].* = col;
    return b;
}

fn expectPx(out: []const u8, x: usize, y: usize, want: [4]u8) !void {
    const got = out[(y * W + x) * 4 ..][0..4].*;
    for (got, want) |g, v| if (@max(g, v) - @min(g, v) > 1) {
        std.debug.print("[uirec-test] pixel {d},{d}: {any}, want {any}\n", .{ x, y, got, want });
        return error.TestUnexpectedResult;
    };
}

test "uirec: byte orders, a sub-rectangle update, the blend of a texture, u32 indices" {
    var f = try Fix.init() orelse return error.SkipZigTest;
    defer f.deinit();
    var out: [W * H * 4]u8 = undefined;
    const w = &f.win;
    // ARGB bytes (DVUI's argb_32): red.
    const argb = solid(4, .{ 255, 255, 0, 0 });
    const a = try w.create(.{ .r = 1, .g = 2, .b = 3, .a = 0 }, &argb, 2, 2, .nearest, .clamp, .clamp);
    // RGBX bytes (no alpha): blue, opaque.
    const rgbx = solid(4, .{ 0, 0, 255, 7 });
    const x = try w.create(.{ .r = 0, .g = 1, .b = 2, .a = null }, &rgbx, 2, 2, .nearest, .clamp, .clamp);
    // 2 x 4 green, then its rows 2 and 3 white (the rows from the texture's first row, as DVUI gives them).
    const g = try w.create(rec.Order.rgba, &solid(8, .{ 0, 255, 0, 255 }), 2, 4, .nearest, .clamp, .clamp);
    const rows = solid(4, .{ 1, 1, 1, 1 }) ++ solid(4, .{ 255, 255, 255, 255 });
    try w.update(g, rec.Order.rgba, 2, .{ .x = 0, .y = 2, .w = 2, .h = 2 }, &rows);
    // A texture that copies: its alpha replaces what is under it.
    const c = try w.create(rec.Order.rgba, &solid(4, .{ 0, 0, 0, 0 }), 2, 2, .nearest, .clamp, .clamp);
    try w.blend(c, .copy);
    try quad(w, .none, 0, 0, W, H, .{ 50, 50, 50, 255 });
    try quad(w, .{ .texture = a }, 0, 0, 8, 8, white);
    try quad(w, .{ .texture = x }, 8, 0, 16, 8, white);
    try quad(w, .{ .texture = g }, 16, 0, 24, 16, white);
    try quad(w, .{ .texture = c }, 24, 0, 32, 8, white);
    try f.shot(&out);
    try expectPx(&out, 2, 2, .{ 255, 0, 0, 255 });
    try expectPx(&out, 10, 2, .{ 0, 0, 255, 255 });
    try expectPx(&out, 18, 2, .{ 0, 255, 0, 255 });
    try expectPx(&out, 18, 12, .{ 255, 255, 255, 255 });
    try expectPx(&out, 26, 2, .{ 0, 0, 0, 0 });
    try expectPx(&out, 26, 12, .{ 50, 50, 50, 255 });
    _ = try w.present();
}

test "uirec: a read of a target in a frame keeps the window draws and the destroys for the frame" {
    var f = try Fix.init() orelse return error.SkipZigTest;
    defer f.deinit();
    var out: [W * H * 4]u8 = undefined;
    const w = &f.win;
    const red = try w.create(rec.Order.rgba, &solid(4, .{ 255, 0, 0, 255 }), 2, 2, .nearest, .clamp, .clamp);
    const t = try w.createTarget(4, 4, .nearest, .clamp, .clamp);
    try quad(w, .{ .texture = red }, 0, 0, 8, 8, white);
    // The frame destroys `red` after it drew it.
    try w.destroy(red);
    try w.renderTarget(t);
    try quad(w, .none, 0, 0, 4, 4, .{ 0, 0, 255, 255 });
    var tp: [4 * 4 * 4]u8 = undefined;
    try w.read(t, .{ .x = 0, .y = 0, .w = 4, .h = 4 }, &tp);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 255, 255 }, tp[0..4]);
    try w.renderTarget(null);
    try quad(w, .{ .texture = t }, 8, 0, 16, 8, white);
    try f.shot(&out);
    // The draws before the read are in the window, after it too.
    try expectPx(&out, 2, 2, .{ 255, 0, 0, 255 });
    try expectPx(&out, 10, 2, .{ 0, 0, 255, 255 });
    try std.testing.expect(w.handed >= 2);
    _ = try w.present();
}

test "uirec: the mouse motion scale" {
    try std.testing.expectEqual(@as(f32, 2), rec.pointerScale(640, 320));
    try std.testing.expectEqual(@as(f32, 1.5), rec.pointerScale(480, 320));
    try std.testing.expectEqual(@as(f32, 1), rec.pointerScale(320, 0));
}
