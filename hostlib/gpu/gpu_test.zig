//! `zig build gpu-zig-test`: the GPU kinds of `gpu.zig` on a real adapter (Linux x64: a Vulkan
//! ICD, the SwiftShader one of the Playwright shell here, lavapipe on CI). No adapter: each test
//! prints why and is skipped; BOINK_GPU_REQUIRED=1 makes that a failure.
const std = @import("std");
const gpu = @import("gpu");

const gpa = std.heap.c_allocator;

fn noWake(_: ?*anyopaque, _: u64) void {}

/// BOINK_GPU_TEST_BACKEND=vulkan or gl: only that backend (the default: those of the OS).
fn backend() gpu.Backends {
    const v = std.mem.span(std.c.getenv("BOINK_GPU_TEST_BACKEND") orelse return .os);
    return std.meta.stringToEnum(gpu.Backends, v) orelse .os;
}

fn required() bool {
    const v = std.c.getenv("BOINK_GPU_REQUIRED") orelse return false;
    return std.mem.eql(u8, std.mem.span(v), "1");
}

const doubling =
    \\@group(0) @binding(0) var<storage, read_write> data: array<u32>;
    \\@compute @workgroup_size(64) fn double(@builtin(global_invocation_id) id: vec3u) {
    \\  if (id.x < arrayLength(&data)) { data[id.x] = data[id.x] * 2u; }
    \\}
    \\@compute @workgroup_size(64) fn triple(@builtin(global_invocation_id) id: vec3u) {
    \\  if (id.x < arrayLength(&data)) { data[id.x] = data[id.x] * 3u; }
    \\}
;

const paint =
    \\@group(0) @binding(0) var out: texture_storage_2d<rgba8unorm, write>;
    \\@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
    \\  let d = textureDimensions(out);
    \\  if (id.x < d.x * d.y) { textureStore(out, vec2u(id.x % d.x, id.x / d.x), vec4f(1.0, 0.0, 0.0, 1.0)); }
    \\}
;

fn expectStatus(want: u16, a: *gpu.Answer) !void {
    if (a.status != want) {
        std.debug.print("[gpu-zig-test] status {d}, want {d}: {s}\n", .{ a.status, want, a.text });
        return error.TestUnexpectedResult;
    }
}

fn call(s: *gpu.Service, kind: u32, num: u64, text: []const u8, body: []const u8, scope: u64) gpu.Answer {
    return s.call(kind, num, text, body, scope);
}

fn words(n: u32) ![]u8 {
    const b = try gpa.alloc(u8, n * 4);
    for (0..n) |i| std.mem.writeInt(u32, b[i * 4 ..][0..4], @intCast(i + 1), .little);
    return b;
}

/// Open the device; null (skipped) when there is no adapter.
fn open(s: *gpu.Service) !?void {
    var a = call(s, 120, 0, "", "", 0);
    defer a.deinit(gpa);
    if (a.status == 6) {
        std.debug.print("[gpu-zig-test] SKIP: no GPU adapter here: {s}\n", .{a.text});
        if (required()) return error.NoAdapter;
        return null;
    }
    try expectStatus(200, &a);
    std.debug.print("[gpu-zig-test] adapter: {s}\n", .{a.text});
    return {};
}

const rows =
    \\@group(0) @binding(0) var<storage, read_write> data: array<u32>;
    \\@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
    \\  if (id.x < 3u && id.y < 4u && id.z < 2u) { data[id.z * 12u + id.y * 3u + id.x] = 100u * id.z + 10u * id.y + id.x; }
    \\}
;

test "a grid dispatch: 3 by 4 by 2 invocations reach every cell (kind 125 \"X Y Z\")" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend() });
    defer s.stop();
    (try open(s)) orelse return error.SkipZigTest;
    var up = call(s, 123, 24 * 4, "1\tapp", "", 0);
    defer up.deinit(gpa);
    try expectStatus(200, &up);
    var p = call(s, 121, 1, rows, "main\n64\n0 rw 4\n", 0);
    defer p.deinit(gpa);
    try expectStatus(200, &p);
    var text_buf: [64]u8 = undefined;
    var d = call(s, 125, p.num, try std.fmt.bufPrint(&text_buf, "{d}\t3 4 2", .{up.num}), "", 0);
    defer d.deinit(gpa);
    try expectStatus(200, &d);
    var r = call(s, 126, up.num, "0\t96", "", 0);
    defer r.deinit(gpa);
    try expectStatus(200, &r);
    for (0..2) |z| for (0..4) |y| for (0..3) |x|
        try std.testing.expectEqual(@as(u32, @intCast(100 * z + 10 * y + x)), std.mem.readInt(u32, r.body[(z * 12 + y * 3 + x) * 4 ..][0..4], .little));
}

test "a doubling kernel: upload, pipeline, dispatch, read" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend() });
    defer s.stop();
    (try open(s)) orelse return error.SkipZigTest;

    const n: u32 = 1000;
    const input = try words(n);
    defer gpa.free(input);
    var up = call(s, 122, 1 | 16 | 32, "app", input, 0);
    defer up.deinit(gpa);
    try expectStatus(200, &up);
    const buf = up.num;

    var p = call(s, 121, 1, doubling, "double\n64\n0 rw 4\n", 0);
    defer p.deinit(gpa);
    try expectStatus(200, &p);

    var text_buf: [64]u8 = undefined;
    var d = call(s, 125, p.num, try std.fmt.bufPrint(&text_buf, "{d}\t{d}", .{ buf, n }), "", 0);
    defer d.deinit(gpa);
    try expectStatus(200, &d);

    var r = call(s, 126, buf, try std.fmt.bufPrint(&text_buf, "0\t{d}", .{n * 4}), "", 0);
    defer r.deinit(gpa);
    try expectStatus(200, &r);
    try std.testing.expectEqual(@as(usize, n * 4), r.body.len);
    for (0..n) |i| try std.testing.expectEqual(@as(u32, @intCast(2 * (i + 1))), std.mem.readInt(u32, r.body[i * 4 ..][0..4], .little));

    // The cache: the same kernel is the same pipeline; another entry of the source is another.
    var p2 = call(s, 121, 1, doubling, "double\n64\n0 rw 4\n", 0);
    defer p2.deinit(gpa);
    try expectStatus(200, &p2);
    try std.testing.expectEqual(p.num, p2.num);
    var t = call(s, 121, 1, doubling, "triple\n64\n0 rw 4\n", 0);
    defer t.deinit(gpa);
    try expectStatus(200, &t);
    try std.testing.expect(t.num != p.num);
    var d2 = call(s, 125, t.num, try std.fmt.bufPrint(&text_buf, "{d}\t{d}", .{ buf, n }), "", 0);
    defer d2.deinit(gpa);
    try expectStatus(200, &d2);
    var r2 = call(s, 126, buf, "4\t8", "", 0);
    defer r2.deinit(gpa);
    try expectStatus(200, &r2);
    // Items 1 and 2 (values 2 and 3), doubled then tripled.
    try std.testing.expectEqual(@as(u32, 12), std.mem.readInt(u32, r2.body[0..4], .little));
    try std.testing.expectEqual(@as(u32, 18), std.mem.readInt(u32, r2.body[4..8], .little));

    // A write at an offset, then a read of it.
    var w = call(s, 124, buf, "8", &.{ 7, 0, 0, 0 }, 0);
    defer w.deinit(gpa);
    try expectStatus(200, &w);
    var r3 = call(s, 126, buf, "8\t4", "", 0);
    defer r3.deinit(gpa);
    try std.testing.expectEqualSlices(u8, &.{ 7, 0, 0, 0 }, r3.body);
}

test "errors: WGSL, stale handles, owners, sizes, kinds of stage 2" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend() });
    defer s.stop();
    (try open(s)) orelse return error.SkipZigTest;

    var bad = call(s, 121, 1, "fn main( {", "main\n64\n", 0);
    defer bad.deinit(gpa);
    try expectStatus(9, &bad);
    try std.testing.expect(bad.text.len > 0);
    std.debug.print("[gpu-zig-test] WGSL error text: {s}\n", .{bad.text[0..@min(bad.text.len, 120)]});

    var contract = call(s, 121, 2, doubling, "double\n64\n0 rw 4\n", 0);
    defer contract.deinit(gpa);
    try expectStatus(9, &contract);

    // A task buffer goes with its scope; an app buffer stays.
    var tb = call(s, 123, 16, "33\ttask", "", 7);
    defer tb.deinit(gpa);
    try expectStatus(200, &tb);
    var ab = call(s, 123, 16, "33\tapp", "", 7);
    defer ab.deinit(gpa);
    try expectStatus(200, &ab);
    s.endScope(7);
    var r1 = call(s, 126, tb.num, "0\t4", "", 0);
    defer r1.deinit(gpa);
    try expectStatus(9, &r1);
    var r2 = call(s, 126, ab.num, "0\t16", "", 0);
    defer r2.deinit(gpa);
    try expectStatus(200, &r2);
    try std.testing.expectEqualSlices(u8, &@as([16]u8, @splat(0)), r2.body);

    // Free (no wait), a second free, then a use: 9.
    s.free(ab.num);
    s.free(ab.num);
    var r3 = call(s, 126, ab.num, "0\t4", "", 0);
    defer r3.deinit(gpa);
    try expectStatus(9, &r3);

    var oob = call(s, 123, 8, "33\tapp", "", 0);
    defer oob.deinit(gpa);
    var w = call(s, 124, oob.num, "4", &.{ 1, 2, 3, 4, 5, 6, 7, 8 }, 0);
    defer w.deinit(gpa);
    try expectStatus(9, &w);

    var p = call(s, 121, 1, doubling, "double\n64\n0 rw 4\n", 0);
    defer p.deinit(gpa);
    var arity = call(s, 125, p.num, "\t10", "", 0);
    defer arity.deinit(gpa);
    try expectStatus(9, &arity);

    var s2 = call(s, 132, 0, "Nearest\tClamp\tClamp\tClamp\tNone\t1\t0\t32", "", 0);
    defer s2.deinit(gpa);
    try expectStatus(3, &s2);

    // A 2x2 texture with bytes, then one with the wrong byte count, then a text of 0.0.7 (9).
    var tex = call(s, 131, (2 << 32) | 2, "Rgba8\t1\t1\tapp\tD2\t1\t1\t1\t0", &@as([16]u8, @splat(255)), 0);
    defer tex.deinit(gpa);
    try expectStatus(200, &tex);
    var tex_bad = call(s, 131, (2 << 32) | 2, "Rgba8\t1\t1\tapp\tD2\t1\t1\t1\t0", &@as([15]u8, @splat(255)), 0);
    defer tex_bad.deinit(gpa);
    try expectStatus(9, &tex_bad);
    var tex_old = call(s, 131, (2 << 32) | 2, "rgba8unorm\t1\t0\tapp", &@as([16]u8, @splat(255)), 0);
    defer tex_old.deinit(gpa);
    try expectStatus(9, &tex_old);
}

test "kind 131: dimensions, levels, generated mips, the status 3 rules" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend() });
    defer s.stop();
    (try open(s)) orelse return error.SkipZigTest;
    const Case = struct { num: u64, text: []const u8, body: []const u8, status: u16 };
    const cases = [_]Case{
        // Depth32 with Target and Sampled together (9.1).
        .{ .num = (4 << 32) | 4, .text = "Depth32\t5\t1\ttask\tD2\t1\t1\t1\t0", .body = "", .status = 200 },
        .{ .num = (4 << 32) | 4, .text = "Depth24Stencil8\t5\t1\ttask\tD2\t1\t1\t1\t0", .body = "", .status = 200 },
        // Two layers of two levels; a cube; a volume of two levels.
        .{ .num = (2 << 32) | 2, .text = "R8\t1\t2\ttask\tD2Array\t2\t1\t1\t0", .body = &.{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }, .status = 200 },
        .{ .num = (2 << 32) | 2, .text = "Rg8\t1\t1\ttask\tCube\t1\t1\t1\t0", .body = &@as([48]u8, @splat(7)), .status = 200 },
        .{ .num = (2 << 32) | 2, .text = "R8\t1\t2\ttask\tD3\t1\t2\t1\t0", .body = &.{ 1, 2, 3, 4, 5, 6, 7, 8, 9 }, .status = 200 },
        // Generated mips of an sRGB texture; 4 samples; a new format with bytes.
        .{ .num = (4 << 32) | 4, .text = "Bgra8Srgb\t1\t3\ttask\tD2\t1\t1\t1\t1", .body = &@as([64]u8, @splat(200)), .status = 200 },
        .{ .num = (4 << 32) | 4, .text = "Rgba8\t4\t1\ttask\tD2\t1\t1\t4\t0", .body = "", .status = 200 },
        .{ .num = (1 << 32) | 1, .text = "Rgba32Float\t1\t1\ttask\tD2\t1\t1\t1\t0", .body = &@as([16]u8, @splat(0)), .status = 200 },
        // Status 3: bytes in a depth format, R8 storage, 2 samples, generate_mips of R32Float.
        .{ .num = (1 << 32) | 1, .text = "Depth32\t1\t1\ttask\tD2\t1\t1\t1\t0", .body = &.{ 0, 0, 0, 0 }, .status = 3 },
        .{ .num = (2 << 32) | 2, .text = "R8\t2\t1\ttask\tD2\t1\t1\t1\t0", .body = "", .status = 3 },
        .{ .num = (2 << 32) | 2, .text = "Rgba8\t4\t1\ttask\tD2\t1\t1\t2\t0", .body = "", .status = 3 },
        .{ .num = (2 << 32) | 2, .text = "R32Float\t1\t2\ttask\tD2\t1\t1\t1\t1", .body = &@as([16]u8, @splat(0)), .status = 3 },
        // Status 9: a level short; a count of 0.
        .{ .num = (2 << 32) | 2, .text = "R8\t1\t2\ttask\tD2\t1\t1\t1\t0", .body = &.{ 1, 2, 3, 4 }, .status = 9 },
        .{ .num = (2 << 32) | 2, .text = "R8\t1\t1\ttask\tD2\t0\t1\t1\t0", .body = "", .status = 9 },
    };
    for (cases) |k| {
        var a = call(s, 131, k.num, k.text, k.body, 0);
        defer a.deinit(gpa);
        std.testing.expectEqual(k.status, a.status) catch |e| {
            std.debug.print("131 {s}: {d} {s}\n", .{ k.text, a.status, a.text });
            return e;
        };
    }
    // The Indirect usage of a buffer.
    var ind = call(s, 123, 16, "65\tapp", "", 0);
    defer ind.deinit(gpa);
    try expectStatus(200, &ind);
}

test "a surface with no window: wait, kernel, frame, resize, cancel" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend() });
    defer s.stop();
    (try open(s)) orelse return error.SkipZigTest;

    // Kind 128 waits until the element is laid out.
    const t = try s.submit(128, 0, "fractal", "", 1);
    try std.testing.expect(s.take(t) == null);
    s.surfaceReady("fractal", .none, 8, 4);
    var sf = s.wait(t);
    defer sf.deinit(gpa);
    try expectStatus(200, &sf);
    try std.testing.expectEqualStrings("8\t4", sf.text);

    // A buffer owned by the surface.
    var text_buf: [64]u8 = undefined;
    var owned = call(s, 123, 16, try std.fmt.bufPrint(&text_buf, "16\tsurface {d}", .{sf.num}), "", 0);
    defer owned.deinit(gpa);
    try expectStatus(200, &owned);

    var p = call(s, 121, 1, paint, "main\n64\n0 s 0\n", 0);
    defer p.deinit(gpa);
    try expectStatus(200, &p);
    var d = call(s, 125, p.num, try std.fmt.bufPrint(&text_buf, "{d}\t32", .{sf.num}), "", 0);
    defer d.deinit(gpa);
    try expectStatus(200, &d);
    var f = call(s, 130, sf.num, "", "", 0);
    defer f.deinit(gpa);
    try expectStatus(200, &f);
    var scr = try s.screen("fractal");
    defer scr.deinit(gpa);
    try expectStatus(200, &scr);
    try std.testing.expectEqual(@as(usize, 8 * 4 * 4), scr.body.len);
    // BGRA: red is 0, 0, 255, 255.
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 255, 255 }, scr.body[0..4]);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 255, 255 }, scr.body[scr.body.len - 4 ..]);

    // Kind 129 waits for another size.
    const rt = try s.submit(129, sf.num, "8\t4", "", 1);
    s.sync();
    try std.testing.expect(s.take(rt) == null);
    s.surfaceResized("fractal", 16, 4);
    var rs = s.wait(rt);
    defer rs.deinit(gpa);
    try expectStatus(200, &rs);
    try std.testing.expectEqualStrings("16\t4", rs.text);

    // A canceled wait answers 2.
    const ct = try s.submit(129, sf.num, "16\t4", "", 1);
    s.sync();
    s.cancel(ct);
    var cs = s.wait(ct);
    defer cs.deinit(gpa);
    try expectStatus(2, &cs);

    // The element goes: the surface and its buffer are stale.
    s.surfaceGone("fractal");
    var gone = call(s, 130, sf.num, "", "", 0);
    defer gone.deinit(gpa);
    try expectStatus(9, &gone);
    var gone_buf = call(s, 126, owned.num, "0\t4", "", 0);
    defer gone_buf.deinit(gpa);
    try expectStatus(9, &gone_buf);
}

test "no adapter: status 6 with a clear text (design 6.13)" {
    // Metal does not exist on Linux, so no backend has an adapter.
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .backends = .metal });
    defer s.stop();
    var a = call(s, 120, 0, "", "", 0);
    defer a.deinit(gpa);
    try expectStatus(6, &a);
    std.debug.print("[gpu-zig-test] no adapter text: {s}\n", .{a.text});
    try std.testing.expect(std.mem.indexOf(u8, a.text, "no GPU adapter") != null);
    // Every later kind answers the same.
    var b = call(s, 123, 16, "4\tapp", "", 0);
    defer b.deinit(gpa);
    try expectStatus(6, &b);
}

test "a surface that cannot be made: status 6, no abort (design 6.13)" {
    if (@import("builtin").os.tag.isDarwin()) return error.SkipZigTest;
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .backends = backend() });
    defer s.stop();
    (try open(s)) orelse return error.SkipZigTest;
    // A Metal layer on a system with no Metal: the pointer is never read.
    var none: u8 = 0;
    s.surfaceReady("fractal", .{ .metal_layer = &none }, 8, 4);
    for (0..2) |_| {
        var a = call(s, 128, 0, "fractal", "", 1);
        defer a.deinit(gpa);
        try expectStatus(6, &a);
        try std.testing.expect(std.mem.indexOf(u8, a.text, "fractal") != null);
    }
}
