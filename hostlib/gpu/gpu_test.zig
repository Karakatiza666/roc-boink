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

const leftover =
    \\@group(0) @binding(0) var<storage, read_write> data: array<u32>;
    \\var<workgroup> cells: array<atomic<u32>, 1024>;
    \\@compute @workgroup_size(64) fn dirty(@builtin(workgroup_id) g: vec3u, @builtin(local_invocation_index) i: u32) {
    \\  for (var k = i; k < 1024u; k += 64u) { atomicStore(&cells[k], 0xffffffffu); }
    \\  workgroupBarrier();
    \\  data[g.x] = atomicLoad(&cells[(g.x * 7u) % 1024u]);
    \\}
    \\@compute @workgroup_size(64) fn look(@builtin(workgroup_id) g: vec3u, @builtin(local_invocation_index) i: u32) {
    \\  var bits = 0u;
    \\  for (var k = i; k < 1024u; k += 64u) { bits |= atomicLoad(&cells[k]); }
    \\  if (bits != 0u) { data[g.x] = bits; }
    \\}
;

test "workgroup memory is zero at the start of each workgroup, as on the web" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend() });
    defer s.stop();
    (try open(s)) orelse return error.SkipZigTest;
    const n = 256;
    const zeros: [n * 4]u8 = @splat(0);
    var bufs: [2]u64 = undefined;
    for (&bufs) |*b| {
        var up = call(s, 122, 1 | 16 | 32, "app", &zeros, 0);
        defer up.deinit(gpa);
        try expectStatus(200, &up);
        b.* = up.num;
    }
    // The first kernel leaves ones in the memory that the second one gets.
    for ([_][]const u8{ "dirty\n64\n0 rw 4\n", "look\n64\n0 rw 4\n" }, bufs) |layout, b| {
        var p = call(s, 121, 1, leftover, layout, 0);
        defer p.deinit(gpa);
        try expectStatus(200, &p);
        var text: [64]u8 = undefined;
        var d = call(s, 125, p.num, try std.fmt.bufPrint(&text, "{d}\t{d}", .{ b, n * 64 }), "", 0);
        defer d.deinit(gpa);
        try expectStatus(200, &d);
    }
    var r = call(s, 126, bufs[1], "0\t1024", "", 0);
    defer r.deinit(gpa);
    try expectStatus(200, &r);
    try std.testing.expectEqualSlices(u8, &zeros, r.body);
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

    var s2 = call(s, 139, 0, "", "", 0);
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

// ------------------------------------------------------------------ command lists (F3)

/// A command list in the words of `core` `Encoder`.
const List = struct {
    b: std.ArrayList(u8) = .empty,

    fn init() !List {
        var l: List = .{};
        try l.words(&.{1});
        return l;
    }
    fn deinit(l: *List) void {
        l.b.deinit(gpa);
    }
    fn words(l: *List, ws: []const u32) !void {
        for (ws) |w| {
            var x: [4]u8 = undefined;
            std.mem.writeInt(u32, &x, w, .little);
            try l.b.appendSlice(gpa, &x);
        }
    }
    fn rec(l: *List, op: u32, args: []const u32) !void {
        try l.words(&.{op | @as(u32, @intCast(args.len + 1)) << 16});
        try l.words(args);
    }
    /// `WriteBuffer`, in the long form when it needs it.
    fn write(l: *List, buf: u64, off: u32, data: []const u32) !void {
        const n: u32 = @intCast(data.len);
        if (n + 5 <= 0xFFFF) try l.words(&.{0x0201 | (n + 5) << 16}) else try l.words(&.{ 0x0201, n + 6 });
        try l.words(&.{ id(buf), off, 0, n * 4 });
        try l.words(data);
    }
    /// `WriteBuffer` of the first `len` bytes of `data` (a length that need not be a multiple of 4).
    fn writeBytes(l: *List, buf: u64, off: u32, data: []const u32, len: u32) !void {
        const n: u32 = @intCast(data.len);
        try l.words(&.{ 0x0201 | (n + 5) << 16, id(buf), off, 0, len });
        try l.words(data);
    }
    fn dispatch(l: *List, pipe: u64, items: u32, buf: u64) !void {
        try l.rec(0x0203, &.{ id(pipe), items, 1, id(buf) });
    }
    fn read(l: *List, buf: u64, off: u32, len: u32, tag: u32) !void {
        try l.rec(0x0208, &.{ id(buf), off, 0, len, tag, 100 + tag, 0 });
    }
};

fn id(h: u64) u32 {
    return @intCast(h);
}

const Read = struct { tag: u32, stamp: u64, frame: u64, status: u32, data: []const u8 };

/// The records of a readbacks list, at most `out.len`.
fn readsOf(body: []const u8, out: []Read) ![]Read {
    var n: usize = 0;
    if (body.len == 0) return out[0..0];
    try std.testing.expectEqual(@as(u32, 1), std.mem.readInt(u32, body[0..4], .little));
    var at: usize = 4;
    while (at + 32 <= body.len) {
        var w: [8]u32 = undefined;
        for (&w, 0..) |*x, i| x.* = std.mem.readInt(u32, body[at + i * 4 ..][0..4], .little);
        out[n] = .{ .tag = w[1], .stamp = w[2] | @as(u64, w[3]) << 32, .frame = w[4] | @as(u64, w[5]) << 32, .status = w[6], .data = body[at + 32 ..][0..w[7]] };
        n += 1;
        at += w[0] * 4;
    }
    return out[0..n];
}

fn u32At(data: []const u8, i: usize) u32 {
    return std.mem.readInt(u32, data[i * 4 ..][0..4], .little);
}

/// The next arrivals, after a wake of ticket 0.
fn expectReads(s: *gpu.Service, out: []Read, n: usize, held: *gpu.Answer) ![]Read {
    held.deinit(gpa);
    held.* = s.waitFrame();
    const reads = try readsOf(held.body, out);
    std.testing.expectEqual(n, reads.len) catch |e| {
        std.debug.print("[gpu-zig-test] {d} reads, report: {x}\n", .{ reads.len, held.text });
        return e;
    };
    return reads;
}

/// The one report: its op, its index (of `CommandInvalid`) and its text.
fn expectReport(a: *const gpu.Answer, op: u16, index: ?u32, part: []const u8) !void {
    const t = a.text;
    try std.testing.expect(t.len >= 12);
    try std.testing.expectEqual(op, std.mem.readInt(u16, t[4..6], .little));
    var at: usize = 8;
    if (index) |i| {
        try std.testing.expectEqual(i, std.mem.readInt(u32, t[at..][0..4], .little));
        at += 4;
    }
    const len = std.mem.readInt(u32, t[at..][0..4], .little);
    const text = t[at + 4 ..][0..len];
    std.testing.expect(std.mem.indexOf(u8, text, part) != null) catch |e| {
        std.debug.print("[gpu-zig-test] report text: {s}\n", .{text});
        return e;
    };
}

const params_kernel =
    \\@group(0) @binding(0) var<storage, read> params: array<u32>;
    \\@group(0) @binding(1) var<storage, read_write> data: array<u32>;
    \\@compute @workgroup_size(1) fn main() { data[params[0]] = params[1] + arrayLength(&params); }
;

const slow_kernel =
    \\@group(0) @binding(0) var<storage, read_write> data: array<u32>;
    \\@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
    \\  var x = data[id.x];
    \\  for (var i = 0u; i < 40000u; i++) { x = x * 1664525u + 1013904223u; }
    \\  data[id.x] = x;
    \\}
;

var frame_wakes = std.atomic.Value(u32).init(0);
fn countWake(_: ?*anyopaque, ticket: u64) void {
    if (ticket == 0) _ = frame_wakes.fetchAdd(1, .monotonic);
}

/// A service with a device, an `App` storage buffer of `words` zero words and the doubling and
/// parameter pipelines.
const Fixture = struct {
    s: *gpu.Service,
    buf: u64,
    double: u64,
    triple: u64,
    params: u64,

    fn init(n: u32) !?Fixture {
        return initScopes(n, null);
    }
    /// `frame_scopes`: `gpu.Options.frame_scopes` (null: on in Debug builds).
    fn initScopes(n: u32, frame_scopes: ?bool) !?Fixture {
        return initWith(n, frame_scopes, null);
    }
    fn initWith(n: u32, frame_scopes: ?bool, log: ?*gpu.EventLog) !?Fixture {
        return initOpts(n, .{ .frame_scopes = frame_scopes, .log = log });
    }
    const Opts = struct { frame_scopes: ?bool = null, log: ?*gpu.EventLog = null, no_ring: bool = false, pipeline_threads: ?u32 = null, cache_folder: ?[]const u8 = null, app_version: u64 = 0 };
    fn initOpts(n: u32, o: Opts) !?Fixture {
        const s = try gpu.Service.start(gpa, .{ .wake = countWake, .host = "the test host", .backends = backend(), .frame_scopes = o.frame_scopes, .log = o.log, .no_ring = o.no_ring, .pipeline_threads = o.pipeline_threads, .cache_folder = o.cache_folder, .app_version = o.app_version });
        errdefer s.stop();
        (try open(s)) orelse {
            s.stop();
            return null;
        };
        var f: Fixture = .{ .s = s, .buf = 0, .double = 0, .triple = 0, .params = 0 };
        f.buf = try f.buffer(n * 4);
        f.double = try f.pipeline(doubling, "double\n64\n0 rw 4\n");
        f.triple = try f.pipeline(doubling, "triple\n64\n0 rw 4\n");
        f.params = try f.pipeline(params_kernel, "main\n1\n0 r 4\n1 rw 4\n");
        return f;
    }
    fn buffer(f: *Fixture, bytes: u64) !u64 {
        var a = call(f.s, 123, bytes, "1\tapp", "", 0);
        defer a.deinit(gpa);
        try expectStatus(200, &a);
        return a.num;
    }
    fn pipeline(f: *Fixture, src: []const u8, layout: []const u8) !u64 {
        var a = call(f.s, 121, 1, src, layout, 0);
        defer a.deinit(gpa);
        try expectStatus(200, &a);
        return a.num;
    }
    fn put(f: *Fixture, buf: u64, bytes: []const u8) !void {
        var a = call(f.s, 124, buf, "0", bytes, 0);
        defer a.deinit(gpa);
        try expectStatus(200, &a);
    }
    /// Kind 125: `text` has the buffers and the size.
    fn run(f: *Fixture, pipe: u64, text: []const u8) !void {
        var a = call(f.s, 125, pipe, text, "", 0);
        defer a.deinit(gpa);
        try expectStatus(200, &a);
    }
    /// Kind 136: the reads of a task list.
    fn submit(f: *Fixture, l: *const List) gpu.Answer {
        return call(f.s, 136, 0, "", l.b.items, 0);
    }
};

test "a frame list: write order, dispatches, reads with tag, stamp and frame, the long form" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    const big = try f.buffer(300_000);
    const many = try gpa.alloc(u32, 75_000);
    defer gpa.free(many);
    for (many, 0..) |*w, i| w.* = @intCast(i);

    var l = try List.init();
    defer l.deinit();
    try l.rec(0x0401, &.{ 2, 0x6261 });
    try l.write(f.buf, 0, &.{ 1, 1, 1, 1 });
    try l.read(f.buf, 0, 16, 1); // before the dispatch
    try l.dispatch(f.double, 4, f.buf);
    try l.write(f.buf, 0, &.{5});
    try l.dispatch(f.triple, 4, f.buf);
    try l.read(f.buf, 0, 16, 2);
    try l.read(f.buf, 4, 6, 3); // a length that is not a multiple of 4
    try l.write(big, 0, many);
    try l.read(big, 299_996, 4, 4);
    frame_wakes.store(0, .monotonic);
    try f.s.frameList(l.b.items, 0x1_0000_0007, false);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 4, &a);
    f.s.sync();
    try std.testing.expect(frame_wakes.load(.monotonic) >= 1);
    try std.testing.expectEqual(@as(usize, 0), a.text.len);
    for (reads, 0..) |r, i| {
        try std.testing.expectEqual(@as(u32, @intCast(i + 1)), r.tag);
        try std.testing.expectEqual(@as(u64, 101 + i), r.stamp);
        try std.testing.expectEqual(@as(u64, 0x1_0000_0007), r.frame);
        try std.testing.expectEqual(@as(u32, 200), r.status);
    }
    for (0..4) |i| try std.testing.expectEqual(@as(u32, 1), u32At(reads[0].data, i));
    try std.testing.expectEqual(@as(u32, 15), u32At(reads[1].data, 0));
    for (1..4) |i| try std.testing.expectEqual(@as(u32, 6), u32At(reads[1].data, i));
    try std.testing.expectEqualSlices(u8, &.{ 6, 0, 0, 0, 6, 0 }, reads[2].data);
    try std.testing.expectEqual(@as(u32, 74_999), u32At(reads[3].data, 0));
}

test "a frame list: grid, windows, copy (also in one buffer), clear" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    const grid = try f.pipeline(rows, "main\n64\n0 rw 4\n");
    const cells = try f.buffer(24 * 4);
    const params = try f.buffer(768);
    var l = try List.init();
    defer l.deinit();
    try l.rec(0x0204, &.{ id(grid), 3, 4, 2, 1, id(cells) });
    try l.read(cells, 0, 96, 1);
    // Windows at 256 and 512 of the parameters, the data window from 0 to the end (size 0).
    try l.write(params, 256, &.{ 1, 40 });
    try l.write(params, 512, &.{ 2, 50 });
    for ([_]u32{ 256, 512 }) |off| try l.rec(0x0205, &.{ id(f.params), 1, 1, 1, 2, id(params), off, 0, 8, 0, id(f.buf), 0, 0, 0, 0 });
    try l.read(f.buf, 0, 16, 2);
    // Copy words 1 and 2 to 8, then words 8 and 9 to 12; clear 8 to 12, then 13 to the end.
    try l.rec(0x0206, &.{ id(f.buf), 4, 0, id(cells), 32, 0, 8, 0 });
    try l.rec(0x0206, &.{ id(cells), 32, 0, id(cells), 64, 0, 8, 0 });
    try l.rec(0x0207, &.{ id(cells), 32, 0, 16, 0 });
    try l.rec(0x0207, &.{ id(cells), 68, 0, 0, 0 });
    try l.read(cells, 0, 96, 3);
    try f.s.frameList(l.b.items, 1, false);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 3, &a);
    try std.testing.expectEqual(@as(usize, 0), a.text.len);
    for (0..2) |z| for (0..4) |y| for (0..3) |x|
        try std.testing.expectEqual(@as(u32, @intCast(100 * z + 10 * y + x)), u32At(reads[0].data, z * 12 + y * 3 + x));
    // arrayLength of an 8-byte window is 2.
    try std.testing.expectEqual(@as(u32, 42), u32At(reads[1].data, 1));
    try std.testing.expectEqual(@as(u32, 52), u32At(reads[1].data, 2));
    const c = reads[2].data;
    try std.testing.expectEqual(@as(u32, 0), u32At(c, 8));
    try std.testing.expectEqual(@as(u32, 42), u32At(c, 16));
    try std.testing.expectEqual(@as(u32, 0), u32At(c, 17));
    try std.testing.expectEqual(@as(u32, 0), u32At(c, 23));
    try std.testing.expectEqual(@as(u32, 11), u32At(c, 4));
}

test "a bad record: nothing of the list runs, its reads answer 9 and the report names it" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    const params = try f.buffer(1024);
    const Bad = struct { op: u32, args: []const u32, why: []const u8 };
    const p = id(f.params);
    const b = id(f.buf);
    const q = id(params);
    const cases = [_]Bad{
        .{ .op = 0x0203, .args = &.{ p, 1, 1, 9999 }, .why = "resources" },
        .{ .op = 0x0203, .args = &.{ 9999, 1, 1, b }, .why = "stale" },
        .{ .op = 0x0203, .args = &.{ id(f.double), 1, 1, 9999 }, .why = "stale" },
        .{ .op = 0x0203, .args = &.{ p, 1, 2, b, b }, .why = "read_write and read" },
        .{ .op = 0x0205, .args = &.{ p, 1, 1, 1, 2, q, 128, 0, 8, 0, b, 0, 0, 0, 0 }, .why = "multiple of 256" },
        .{ .op = 0x0205, .args = &.{ p, 1, 1, 1, 2, q, 0, 0, 6, 0, b, 0, 0, 0, 0 }, .why = "multiple of 4" },
        .{ .op = 0x0205, .args = &.{ p, 1, 1, 1, 2, q, 768, 0, 512, 0, b, 0, 0, 0, 0 }, .why = "past the end" },
        .{ .op = 0x0203, .args = &.{ id(f.double), 0xFFFFFFFF, 1, b }, .why = "workgroups" },
        .{ .op = 0x0201, .args = &.{ b, 2, 0, 4, 1 }, .why = "write" },
        .{ .op = 0x0201, .args = &.{ b, 60, 0, 8, 1, 1 }, .why = "write" },
        .{ .op = 0x0206, .args = &.{ b, 0, 0, b, 4, 0, 16, 0 }, .why = "own source" },
        .{ .op = 0x0207, .args = &.{ b, 0, 0, 128, 0 }, .why = "clear" },
        .{ .op = 0x0208, .args = &.{ b, 0, 0, 128, 7, 0, 0 }, .why = "read" },
        .{ .op = 0x0777, .args = &.{}, .why = "unknown op" },
        .{ .op = 0x0207, .args = &.{b}, .why = "wrong length" },
    };
    for (cases) |k| {
        var l = try List.init();
        defer l.deinit();
        try l.write(f.buf, 0, &.{7});
        try l.read(f.buf, 0, 4, 1);
        try l.rec(k.op, k.args);
        try f.s.frameList(l.b.items, 1, false);
        var a: gpu.Answer = .{ .status = 0 };
        defer a.deinit(gpa);
        var out: [8]Read = undefined;
        const reads = try expectReads(f.s, &out, if (k.op == 0x0208) 2 else 1, &a);
        try std.testing.expectEqual(@as(u32, 9), reads[0].status);
        try std.testing.expectEqual(@as(usize, 0), reads[0].data.len);
        expectReport(&a, 0x8001, 2, k.why) catch |e| {
            std.debug.print("[gpu-zig-test] case {s}\n", .{k.why});
            return e;
        };
    }
    var r = call(f.s, 126, f.buf, "0\t4", "", 0);
    defer r.deinit(gpa);
    try expectStatus(200, &r);
    try std.testing.expectEqual(@as(u32, 0), u32At(r.body, 0));

    // A record past the end of the list: the reads before it are still answered.
    var l = try List.init();
    defer l.deinit();
    try l.read(f.buf, 0, 4, 1);
    try l.words(&.{0x0009_0401});
    try f.s.frameList(l.b.items, 1, false);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 9), reads[0].status);
    try expectReport(&a, 0x8001, 1, "does not fit");
}

test "render passes: a bad record in an arrival turn and in a vsync turn" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    var l = try List.init();
    defer l.deinit();
    try l.read(f.buf, 0, 4, 1);
    try l.rec(0x0101, &.{ 9999, 0, 0, 0, 0, 0, 0, 0, 0 });
    var out: [8]Read = undefined;
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    try f.s.frameList(l.b.items, 3, true);
    var reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 9), reads[0].status);
    try expectReport(&a, 0x8001, 1, "arrival turn");
    try f.s.frameList(l.b.items, 4, false);
    reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 9), reads[0].status);
    try expectReport(&a, 0x8001, 1, "not a Target surface or texture");

    // An arrival turn: it computes on what arrived and reads again, with the frame of its vsync.
    var next = try List.init();
    defer next.deinit();
    try next.write(f.buf, 0, &.{21});
    try next.dispatch(f.double, 1, f.buf);
    try next.read(f.buf, 0, 4, 2);
    try f.s.frameList(next.b.items, 4, true);
    reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 200), reads[0].status);
    try std.testing.expectEqual(@as(u64, 4), reads[0].frame);
    try std.testing.expectEqual(@as(u32, 42), u32At(reads[0].data, 0));
}

test "R13: a submission ends after the last read, when work follows it" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    var after = try List.init();
    defer after.deinit();
    try after.dispatch(f.double, 4, f.buf);
    try after.read(f.buf, 0, 4, 1);
    try after.rec(0x0401, &.{0});
    var work = try List.init();
    defer work.deinit();
    try work.write(f.buf, 0, &.{3});
    try work.read(f.buf, 0, 4, 1);
    try work.dispatch(f.double, 4, f.buf);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    try f.s.frameList(after.b.items, 1, false);
    _ = try expectReads(f.s, &out, 1, &a);
    f.s.sync();
    try std.testing.expectEqual(@as(u64, 1), f.s.submitCount());
    try f.s.frameList(work.b.items, 2, false);
    const reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 3), u32At(reads[0].data, 0));
    f.s.sync();
    try std.testing.expectEqual(@as(u64, 3), f.s.submitCount());
    // A task waits for its whole list: one submission.
    var t = f.submit(&work);
    defer t.deinit(gpa);
    try expectStatus(200, &t);
    f.s.sync();
    try std.testing.expectEqual(@as(u64, 4), f.s.submitCount());
}

test "the GPU thread does not wait for a map" {
    var f = try Fixture.init(4096) orelse return error.SkipZigTest;
    defer f.s.stop();
    const slow = try f.pipeline(slow_kernel, "main\n64\n0 rw 4\n");
    var l = try List.init();
    defer l.deinit();
    try l.dispatch(slow, 4096, f.buf);
    try l.read(f.buf, 0, 4, 1);
    try f.s.frameList(l.b.items, 1, false);
    // The next request is answered while the list still runs.
    f.s.sync();
    try std.testing.expect(f.s.takeFrame() == null);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 200), reads[0].status);
}

test "a full ring of slabs: the list runs, its reads are refused, in ask order" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    f.s.testKeepMaps(true);
    for (1..10) |i| {
        var l = try List.init();
        defer l.deinit();
        try l.write(f.buf, 0, &.{@intCast(i)});
        try l.read(f.buf, 0, 4, @intCast(i));
        try f.s.frameList(l.b.items, i, false);
    }
    f.s.sync();
    try std.testing.expect(f.s.takeFrame() == null);
    // The ninth list ran. A kind 126 needs a slab too (P16): it waits for the ring.
    const rt = try f.s.submit(126, f.buf, "0\t4", "", 0);
    f.s.sync();
    if (f.s.take(rt)) |x| {
        var y = x;
        y.deinit(gpa);
        return error.TestUnexpectedResult;
    }
    f.s.testKeepMaps(false);
    var r = f.s.wait(rt);
    defer r.deinit(gpa);
    try expectStatus(200, &r);
    try std.testing.expectEqual(@as(u32, 9), u32At(r.body, 0));
    var out: [16]Read = undefined;
    var tag: u32 = 1;
    while (tag <= 9) {
        var a = f.s.waitFrame();
        defer a.deinit(gpa);
        for (try readsOf(a.body, &out)) |x| {
            try std.testing.expectEqual(tag, x.tag);
            try std.testing.expectEqual(@as(u32, if (tag == 9) 12 else 200), x.status);
            if (tag < 9) try std.testing.expectEqual(tag, u32At(x.data, 0));
            tag += 1;
        }
    }
    // The ring is free again.
    var l = try List.init();
    defer l.deinit();
    try l.read(f.buf, 0, 4, 1);
    var t = f.submit(&l);
    defer t.deinit(gpa);
    try expectStatus(200, &t);
    try std.testing.expectEqual(@as(u32, 200), (try readsOf(t.body, &out))[0].status);
}

test "kind 126 goes through the slab ring: G does not wait for the GPU (T-126)" {
    var log: gpu.EventLog = .{};
    var f = try Fixture.initWith(16, null, &log) orelse return error.SkipZigTest;
    defer f.s.stop();
    var w = call(f.s, 124, f.buf, "0", &.{ 5, 0, 0, 0, 6, 0, 0, 0 }, 0);
    defer w.deinit(gpa);
    try expectStatus(200, &w);
    const polls = f.s.pipeStats().g_wait_polls;
    f.s.testKeepMaps(true);
    const rt = try f.s.submit(126, f.buf, "4\t4", "", 0);
    // A frame list behind the read runs; its arrival is held as the read is.
    var l = try List.init();
    defer l.deinit();
    try l.write(f.buf, 0, &.{7});
    try l.read(f.buf, 0, 4, 1);
    try f.s.frameList(l.b.items, 1, false);
    f.s.sync();
    try std.testing.expect(f.s.takeFrame() == null);
    if (f.s.take(rt)) |x| {
        var y = x;
        y.deinit(gpa);
        return error.TestUnexpectedResult;
    }
    try std.testing.expect(log.find(.list_run, 1) != null);
    f.s.testKeepMaps(false);
    var r = f.s.wait(rt);
    defer r.deinit(gpa);
    try expectStatus(200, &r);
    try std.testing.expectEqual(@as(usize, 4), r.body.len);
    try std.testing.expectEqual(@as(u32, 6), u32At(r.body, 0));
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 7), u32At(reads[0].data, 0));
    // No blocking poll on G for the read.
    try std.testing.expectEqual(polls, f.s.pipeStats().g_wait_polls);
    try std.testing.expectEqual(@as(usize, 0), log.count(.g_wait_poll));
}

test "a lost device: pending reads answer 11 and the loss is reported" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    f.s.testKeepMaps(true);
    var l = try List.init();
    defer l.deinit();
    try l.read(f.buf, 0, 4, 1);
    try f.s.frameList(l.b.items, 1, false);
    const t = try f.s.submit(136, 0, "", l.b.items, 0);
    f.s.testLose();
    var task = f.s.wait(t);
    defer task.deinit(gpa);
    try expectStatus(11, &task);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    var reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 11), reads[0].status);
    try expectReport(&a, 0x8004, null, "the test lost");
    // A later list: its reads are lost too, with no second report.
    try f.s.frameList(l.b.items, 2, false);
    reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 11), reads[0].status);
    try std.testing.expectEqual(@as(usize, 0), a.text.len);
}

// `Binding.slot` is the `@binding`, not the place in the list (some kernels start above 0).
test "a kernel binds by its slot, not by its place in the list" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    const src =
        \\@group(0) @binding(3) var<storage, read_write> data: array<u32>;
        \\@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
        \\  if (id.x < arrayLength(&data)) { data[id.x] = data[id.x] + 5u; }
        \\}
    ;
    var p = call(f.s, 121, 1, src, "main\n64\n3 rw 4\n", 0);
    defer p.deinit(gpa);
    try expectStatus(200, &p);
    var text_buf: [64]u8 = undefined;
    var d = call(f.s, 125, p.num, try std.fmt.bufPrint(&text_buf, "{d}\t4", .{f.buf}), "", 0);
    defer d.deinit(gpa);
    try expectStatus(200, &d);
    var l = try List.init();
    defer l.deinit();
    try l.dispatch(p.num, 1, f.buf);
    try l.read(f.buf, 0, 4, 1);
    var t = f.submit(&l);
    defer t.deinit(gpa);
    try expectStatus(200, &t);
    var out: [8]Read = undefined;
    const reads = try readsOf(t.body, &out);
    try std.testing.expectEqual(@as(u32, 10), u32At(reads[0].data, 0));
}

test "kinds 136 and 137: a task list, its errors, the limits" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    var l = try List.init();
    defer l.deinit();
    try l.write(f.buf, 0, &.{4});
    try l.dispatch(f.double, 1, f.buf);
    try l.read(f.buf, 0, 4, 1);
    var t = f.submit(&l);
    defer t.deinit(gpa);
    try expectStatus(200, &t);
    var out: [8]Read = undefined;
    const reads = try readsOf(t.body, &out);
    try std.testing.expectEqual(@as(u64, 0), reads[0].frame);
    try std.testing.expectEqual(@as(u32, 8), u32At(reads[0].data, 0));
    // No read: the answer comes when the list has run.
    var none = try List.init();
    defer none.deinit();
    try none.write(f.buf, 0, &.{9});
    var n = f.submit(&none);
    defer n.deinit(gpa);
    try expectStatus(200, &n);
    try std.testing.expectEqual(@as(usize, 0), n.body.len);
    var bad = try List.init();
    defer bad.deinit();
    try bad.rec(0x0207, &.{ 9999, 0, 0, 0, 0 });
    var b = f.submit(&bad);
    defer b.deinit(gpa);
    try expectStatus(9, &b);
    try std.testing.expect(std.mem.indexOf(u8, b.text, "command 0: stale") != null);
    var later = try List.init();
    defer later.deinit();
    try later.rec(0x010D, &.{});
    var u = f.submit(&later);
    defer u.deinit(gpa);
    try expectStatus(3, &u);
    // 257 reads in one list.
    var many = try List.init();
    defer many.deinit();
    for (0..257) |_| try many.read(f.buf, 0, 4, 1);
    var m = f.submit(&many);
    defer m.deinit(gpa);
    try expectStatus(9, &m);

    var lim = call(f.s, 137, 0, "", "", 0);
    defer lim.deinit(gpa);
    try expectStatus(200, &lim);
    for ([_][]const u8{ "storage_buffers ", "storage_binding ", "\nbuffer ", "storage_offset 256", "workgroups ", "invocations ", "workgroup_bytes ", "readback_bytes 4194304", "readback_records 256", "indirect 1", "timestamps 1" }) |part|
        try std.testing.expect(std.mem.indexOf(u8, lim.text, part) != null);
}

test "an error that only the GPU library finds: nothing runs, the index is 0xFFFFFFFF" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    // A uniform buffer with no storage usage, bound as storage.
    var u = call(f.s, 123, 16, "2\tapp", "", 0);
    defer u.deinit(gpa);
    try expectStatus(200, &u);
    var l = try List.init();
    defer l.deinit();
    try l.write(f.buf, 0, &.{7});
    try l.dispatch(f.double, 4, u.num);
    try l.read(f.buf, 0, 4, 1);
    try f.s.frameList(l.b.items, 1, false);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 9), reads[0].status);
    try expectReport(&a, 0x8001, 0xFFFFFFFF, "");
    var t = f.submit(&l);
    defer t.deinit(gpa);
    try expectStatus(9, &t);
    var r = call(f.s, 126, f.buf, "0\t4", "", 0);
    defer r.deinit(gpa);
    try expectStatus(200, &r);
    try std.testing.expectEqual(@as(u32, 0), u32At(r.body, 0));
}

test "an error that only the GPU library finds, with no error scope on frame lists: the same answers" {
    var f = try Fixture.initScopes(16, false) orelse return error.SkipZigTest;
    defer f.s.stop();
    var u = call(f.s, 123, 16, "2\tapp", "", 0);
    defer u.deinit(gpa);
    try expectStatus(200, &u);
    var l = try List.init();
    defer l.deinit();
    try l.write(f.buf, 0, &.{7});
    try l.dispatch(f.double, 4, u.num);
    try l.read(f.buf, 0, 4, 1);
    try f.s.frameList(l.b.items, 1, false);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 9), reads[0].status);
    try expectReport(&a, 0x8001, 0xFFFFFFFF, "");
    // The callback took the error: it is not an uncaptured one.
    try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
    var r = call(f.s, 126, f.buf, "0\t4", "", 0);
    defer r.deinit(gpa);
    try expectStatus(200, &r);
    try std.testing.expectEqual(@as(u32, 0), u32At(r.body, 0));
    // The bad bind group is not kept: a good list after it runs.
    var good = try List.init();
    defer good.deinit();
    try good.write(f.buf, 0, &.{7});
    try good.dispatch(f.double, 4, f.buf);
    try good.read(f.buf, 0, 4, 2);
    try f.s.frameList(good.b.items, 2, false);
    const again = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 200), again[0].status);
    try std.testing.expectEqual(@as(u32, 14), u32At(again[0].data, 0));
}

/// Run a frame list and wait for its one read.
fn runOnce(f: *Fixture, l: *const List, frame: u64) !void {
    try f.s.frameList(l.b.items, frame, false);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 200), reads[0].status);
}

test "a repeated frame list makes no bind group the second time (perf-010 P1)" {
    inline for (.{ false, true }) |scopes| {
        var f = try Fixture.initScopes(16, scopes) orelse return error.SkipZigTest;
        defer f.s.stop();
        const other = try f.buffer(64);
        var l = try List.init();
        defer l.deinit();
        try l.write(f.buf, 0, &.{ 1, 2, 3, 4 });
        try l.dispatch(f.double, 4, f.buf);
        try l.dispatch(f.triple, 4, f.buf);
        try l.dispatch(f.double, 4, other);
        try l.dispatch(f.double, 4, f.buf);
        try l.read(f.buf, 0, 16, 1);
        try runOnce(&f, &l, 1);
        var st = f.s.listStats();
        try std.testing.expectEqual(@as(u32, 4), st.last_dispatches);
        // Two dispatches of `double` on `buf`: one bind group.
        try std.testing.expectEqual(@as(u32, 3), st.last_bind_groups);
        try runOnce(&f, &l, 2);
        st = f.s.listStats();
        try std.testing.expectEqual(@as(u32, 4), st.last_dispatches);
        try std.testing.expectEqual(@as(u32, 0), st.last_bind_groups);
        try std.testing.expectEqual(@as(u64, 3), st.bind_groups_made);
        try std.testing.expectEqual(@as(u64, 8), st.dispatches);
        // A freed buffer leaves the cache: the list on a new one makes its bind groups again.
        f.s.free(f.buf);
        f.buf = try f.buffer(64);
        var m = try List.init();
        defer m.deinit();
        try m.dispatch(f.double, 4, f.buf);
        try m.dispatch(f.double, 4, other);
        try m.read(f.buf, 0, 4, 1);
        try runOnce(&f, &m, 3);
        st = f.s.listStats();
        try std.testing.expectEqual(@as(u32, 1), st.last_bind_groups);
        // The two groups of the freed buffer went; `double` on `other` stays, one is new.
        try std.testing.expectEqual(@as(u32, 2), st.cached_groups);
        try runOnce(&f, &m, 4);
        try std.testing.expectEqual(@as(u32, 0), f.s.listStats().last_bind_groups);
        try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
    }
}

/// The `release` of held frame lists (`gpu.Held`): how many came, and the last token.
const Releases = struct {
    n: std.atomic.Value(u32) = .init(0),
    last: std.atomic.Value(u64) = .init(0),

    fn release(ctx: ?*anyopaque, token: u64) void {
        const r: *Releases = @ptrCast(@alignCast(ctx.?));
        r.last.store(token, .release);
        _ = r.n.fetchAdd(1, .acq_rel);
    }
    fn held(r: *Releases, token: u64) gpu.Held {
        return .{ .ctx = r, .release = release, .token = token };
    }
};

/// Frame `k` of the one-copy tests: a write before any use (it may go straight to the buffer),
/// a dispatch that doubles all 16 words, a write after it (8 bytes of ones in frame 1, 6 bytes
/// in later frames: the 2 bytes of padding must be zeros, also in a reused chunk), a read.
fn oneCopyList(l: *List, f: *const Fixture, k: u32) !u64 {
    try l.write(f.buf, 0, &.{ k, k, k, k });
    try l.dispatch(f.double, 4, f.buf);
    if (k == 1) {
        try l.write(f.buf, 16, &.{ 0xFFFF_FFFF, 0xFFFF_FFFF });
        try l.read(f.buf, 0, 32, 1);
        return 16 + 8;
    }
    try l.writeBytes(f.buf, 16, &.{ 7 * k, 0xAAAA_0605 }, 6);
    try l.read(f.buf, 0, 32, 1);
    return 16 + 6;
}

fn expectOneCopyReads(data: []const u8, k: u32) !void {
    for (0..4) |i| try std.testing.expectEqual(2 * k, u32At(data, i));
    // The write after the dispatch is not doubled: it ran after it.
    try std.testing.expectEqual(@as(u32, if (k == 1) 0xFFFF_FFFF else 7 * k), u32At(data, 4));
    try std.testing.expectEqual(@as(u32, if (k == 1) 0xFFFF_FFFF else 0x0605), u32At(data, 5));
    try std.testing.expectEqual(@as(u32, 0), u32At(data, 6));
}

test "one copy: a held frame list copies each payload byte once, also on a steady second frame (perf-010 P5)" {
    inline for (.{ false, true }) |no_ring| {
        var f = try Fixture.initOpts(16, .{ .no_ring = no_ring }) orelse return error.SkipZigTest;
        defer f.s.stop();
        var rel: Releases = .{};
        for (1..4) |frame| {
            const k: u32 = @intCast(frame);
            var l = try List.init();
            defer l.deinit();
            const payload = try oneCopyList(&l, &f, k);
            try f.s.frameListHeld(l.b.items, frame, false, .{}, rel.held(frame));
            var a: gpu.Answer = .{ .status = 0 };
            defer a.deinit(gpa);
            var out: [8]Read = undefined;
            const reads = try expectReads(f.s, &out, 1, &a);
            try std.testing.expectEqual(@as(u32, 200), reads[0].status);
            try expectOneCopyReads(reads[0].data, k);
            f.s.sync();
            // Released once, after the list ran (the bytes of `l` stay until then).
            try std.testing.expectEqual(k, rel.n.load(.acquire));
            try std.testing.expectEqual(@as(u64, frame), rel.last.load(.acquire));
            const st = f.s.listStats();
            try std.testing.expectEqual(payload, st.last_payload);
            // Each payload byte is copied at most once on the CPU (T7: k = 1 on DVUI).
            std.testing.expect(st.last_copied <= st.last_payload) catch |e| {
                std.debug.print("[gpu-zig-test] frame {d}: {d} bytes copied for {d} payload bytes\n", .{ frame, st.last_copied, st.last_payload });
                return e;
            };
        }
        var st = f.s.listStats();
        if (no_ring) {
            try std.testing.expectEqual(@as(u64, 0), st.ring_chunks_made);
            try std.testing.expectEqual(@as(u64, 3), st.ring_misses);
        } else {
            // A steady loop reuses its chunk: the map of the last one came back.
            try std.testing.expectEqual(@as(u64, 1), st.ring_chunks_made);
            try std.testing.expectEqual(@as(u64, 0), st.ring_misses);
        }
        // The copying entry counts its copy of the whole list.
        var l = try List.init();
        defer l.deinit();
        const payload = try oneCopyList(&l, &f, 4);
        try runOnce(&f, &l, 4);
        st = f.s.listStats();
        try std.testing.expectEqual(payload + l.b.items.len, st.last_copied);
        try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
    }
}

test "the staging ring: a list never takes a chunk that the GPU may still read (perf-010 P5)" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    const busy = try f.buffer(4096 * 4);
    const slow = try f.pipeline(slow_kernel, "main\n64\n0 rw 4\n");
    var rel: Releases = .{};
    // Three lists back to back: each keeps the GPU busy, then writes through its chunk.
    var lists: [3]List = undefined;
    for (&lists, 1..) |*l, k| {
        l.* = try List.init();
        try l.dispatch(slow, 4096, busy);
        try l.write(f.buf, @intCast(4 * k), &.{@intCast(11 * k)});
        if (k == 3) try l.read(f.buf, 0, 16, 1);
    }
    defer for (&lists) |*l| l.deinit();
    for (&lists, 1..) |*l, k| try f.s.frameListHeld(l.b.items, k, false, .{}, rel.held(k));
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    var reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 200), reads[0].status);
    for (1..4) |k| try std.testing.expectEqual(@as(u32, @intCast(11 * k)), u32At(reads[0].data, k));
    f.s.sync();
    try std.testing.expectEqual(@as(u32, 3), rel.n.load(.acquire));
    var st = f.s.listStats();
    try std.testing.expectEqual(@as(u64, 0), st.ring_misses);
    const chunks = st.ring_chunks_made;
    try std.testing.expect(chunks >= 1 and chunks <= 3);
    // Then one list at a time: the chunks come back and are used again, none is made.
    for (4..10) |k| {
        var l = try List.init();
        defer l.deinit();
        try l.write(f.buf, 0, &.{@intCast(k)});
        try l.read(f.buf, 0, 4, 1);
        try f.s.frameListHeld(l.b.items, k, false, .{}, rel.held(k));
        reads = try expectReads(f.s, &out, 1, &a);
        try std.testing.expectEqual(@as(u32, @intCast(k)), u32At(reads[0].data, 0));
        f.s.sync();
    }
    st = f.s.listStats();
    try std.testing.expectEqual(chunks, st.ring_chunks_made);
    try std.testing.expectEqual(@as(u64, 0), st.ring_misses);
    try std.testing.expectEqual(@as(u32, 9), rel.n.load(.acquire));
    try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
}

test "a held frame list is released once: when it ran, when it was refused, on a lost device" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    var rel: Releases = .{};
    var bad = try List.init();
    defer bad.deinit();
    try bad.write(999, 0, &.{1});
    try bad.read(f.buf, 0, 4, 1);
    try f.s.frameListHeld(bad.b.items, 1, false, .{}, rel.held(1));
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 9), reads[0].status);
    f.s.sync();
    try std.testing.expectEqual(@as(u32, 1), rel.n.load(.acquire));
    var good = try List.init();
    defer good.deinit();
    try good.write(f.buf, 0, &.{2});
    try f.s.frameListHeld(good.b.items, 2, false, .{}, rel.held(2));
    f.s.sync();
    try std.testing.expectEqual(@as(u32, 2), rel.n.load(.acquire));
    f.s.testLose();
    try f.s.frameListHeld(good.b.items, 3, false, .{}, rel.held(3));
    f.s.sync();
    try std.testing.expectEqual(@as(u32, 3), rel.n.load(.acquire));
    // A list still queued when the service stops is released by `stop`.
    f.s.testCloseLatch();
    try f.s.frameListHeld(good.b.items, 4, false, .{}, rel.held(4));
    f.s.stop();
    try std.testing.expectEqual(@as(u32, 4), rel.n.load(.acquire));
    try std.testing.expectEqual(@as(u64, 4), rel.last.load(.acquire));
}

test "no staging ring: WriteTexture first in a list goes straight to the texture, later through the upload buffer (perf-010 P5)" {
    var x = try Scene.initWith(true) orelse return error.SkipZigTest;
    defer x.f.s.stop();
    // First in the list: no record before it uses the GPU.
    var w = try List.init();
    defer w.deinit();
    try w.rec(0x0202, &.{ id(x.target), 1, 1, 2, 2, 12, 20, 0, 0, 0x01010101, 0x02020202, 0x99999999, 0x03030303, 0x04040404 });
    try std.testing.expectEqual([_]u32{ 0x01010101, 0x02020202, 0x03030303, 0x04040404 }, try x.shot(&w, 4, .{ 5, 6, 9, 10 }));
    // After a pass that clears the target: in order after it.
    var v = try List.init();
    defer v.deinit();
    try x.pass(&v, x.target, 0, black, 0);
    try v.rec(0x0102, &.{});
    try v.rec(0x0202, &.{ id(x.target), 1, 1, 2, 2, 12, 20, 0, 0, 0x05050505, 0x06060606, 0x99999999, 0x07070707, 0x08080808 });
    try std.testing.expectEqual([_]u32{ 0xFF000000, 0x05050505, 0x06060606, 0x07070707, 0x08080808, 0xFF000000 }, try x.shot(&v, 6, .{ 0, 5, 6, 9, 10, 15 }));
    try std.testing.expectEqual(@as(u64, 0), x.f.s.listStats().ring_chunks_made);
}

test "a canceled task list answers 2" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    f.s.testKeepMaps(true);
    var l = try List.init();
    defer l.deinit();
    try l.read(f.buf, 0, 4, 1);
    const t = try f.s.submit(136, 0, "", l.b.items, 0);
    f.s.sync();
    f.s.cancel(t);
    var a = f.s.wait(t);
    defer a.deinit(gpa);
    try expectStatus(2, &a);
    f.s.testKeepMaps(false);
    var b = f.submit(&l);
    defer b.deinit(gpa);
    try expectStatus(200, &b);
    try std.testing.expect(f.s.take(t) == null);
}

// ------------------------------------------------------------------ sent lists (kinds 136 and 138)

const adding =
    \\@group(0) @binding(0) var<storage, read_write> data: array<u32>;
    \\@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
    \\  if (id.x < arrayLength(&data)) { data[id.x] = data[id.x] + 1u; }
    \\}
;

/// Kind 136 with `num` `ahead`: a send of task scope `scope`; its ticket.
fn send(f: *Fixture, l: *const List, ahead: u64, scope: u64) !u64 {
    var a = call(f.s, 136, ahead, "", l.b.items, scope);
    defer a.deinit(gpa);
    try expectStatus(200, &a);
    try std.testing.expect(a.num != 0);
    return a.num;
}

/// Kind 138: the wait for a sent list.
fn waitSent(f: *Fixture, ticket: u64, scope: u64) gpu.Answer {
    return call(f.s, 138, ticket, "", "", scope);
}

/// The text of a 138 answer is "BUSY_NS\tEXACT": BUSY_NS, with EXACT `exact` (1 from the GPU's
/// timestamps, which the test adapters have).
fn expectBusy(a: *const gpu.Answer, exact: []const u8) !u64 {
    const tab = std.mem.indexOfScalar(u8, a.text, '\t') orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(exact, a.text[tab + 1 ..]);
    return std.fmt.parseInt(u64, a.text[0..tab], 10);
}

test "sent lists: tickets, waits in any order, errors at the send and at the wait" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    const add = try f.pipeline(adding, "main\n64\n0 rw 4\n");
    var out: [8]Read = undefined;
    // 20 sends with `ahead` 3, each adds 1; the last one reads.
    var last: u64 = 0;
    for (0..20) |i| {
        var l = try List.init();
        defer l.deinit();
        try l.dispatch(add, 16, f.buf);
        if (i == 19) try l.read(f.buf, 0, 4, 1);
        last = try send(&f, &l, 3, 0);
    }
    var w = waitSent(&f, last, 0);
    defer w.deinit(gpa);
    try expectStatus(200, &w);
    try std.testing.expect(try expectBusy(&w, "1") > 0);
    try std.testing.expectEqual(@as(u32, 20), u32At((try readsOf(w.body, &out))[0].data, 0));
    // Three lists, each with its own tag and bytes, waited for as 3, 1, 2.
    var tickets: [3]u64 = undefined;
    for (&tickets, 0..) |*t, k| {
        var l = try List.init();
        defer l.deinit();
        try l.write(f.buf, 4, &.{@intCast(10 + k)});
        try l.read(f.buf, 4, 4, @intCast(k + 1));
        t.* = try send(&f, &l, 4, 0);
    }
    for ([_]usize{ 2, 0, 1 }) |k| {
        var a = waitSent(&f, tickets[k], 0);
        defer a.deinit(gpa);
        try expectStatus(200, &a);
        const r = (try readsOf(a.body, &out))[0];
        try std.testing.expectEqual(@as(u32, @intCast(k + 1)), r.tag);
        try std.testing.expectEqual(@as(u32, @intCast(10 + k)), u32At(r.data, 0));
    }
    // A second wait, an unknown ticket, and the list of another task: 9.
    for ([_][2]u64{ .{ tickets[0], 0 }, .{ 999_999, 0 } }) |x| {
        var a = waitSent(&f, x[0], x[1]);
        defer a.deinit(gpa);
        try expectStatus(9, &a);
    }
    var none = try List.init();
    defer none.deinit();
    try none.write(f.buf, 8, &.{1});
    const mine = try send(&f, &none, 1, 0);
    var other = waitSent(&f, mine, 3);
    defer other.deinit(gpa);
    try expectStatus(9, &other);
    var own = waitSent(&f, mine, 0);
    defer own.deinit(gpa);
    try expectStatus(200, &own);
    try std.testing.expectEqual(@as(usize, 0), own.body.len);
    // A stale handle: the send answers 9 with the command; nothing runs.
    var bad = try List.init();
    defer bad.deinit();
    try bad.rec(0x0207, &.{ 9999, 0, 0, 0, 0 });
    var b = call(f.s, 136, 2, "", bad.b.items, 0);
    defer b.deinit(gpa);
    try expectStatus(9, &b);
    try std.testing.expect(std.mem.indexOf(u8, b.text, "command 0: stale") != null);
    // An error that only the GPU library finds (a uniform buffer bound as storage): the send is
    // 200, its wait 9.
    var u = call(f.s, 123, 16, "2\tapp", "", 0);
    defer u.deinit(gpa);
    try expectStatus(200, &u);
    var lib_err = try List.init();
    defer lib_err.deinit();
    try lib_err.dispatch(f.double, 4, u.num);
    const t = try send(&f, &lib_err, 2, 0);
    var e = waitSent(&f, t, 0);
    defer e.deinit(gpa);
    try expectStatus(9, &e);
}

test "sent lists: ahead holds a send of its own task only, a canceled send never runs, the scope ends the tickets" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    const add = try f.pipeline(adding, "main\n64\n0 rw 4\n");
    var tb = call(f.s, 123, 16, "1\ttask", "", 5);
    defer tb.deinit(gpa);
    try expectStatus(200, &tb);
    f.s.testKeepMaps(true);
    var add1 = try List.init();
    defer add1.deinit();
    try add1.dispatch(add, 4, tb.num);
    const a = try send(&f, &add1, 2, 5);
    _ = try send(&f, &add1, 2, 5);
    // The third send of task 5 waits for its place; the GPU thread goes on.
    var hundred = try List.init();
    defer hundred.deinit();
    try hundred.write(f.buf, 0, &.{100});
    const c = try f.s.submit(136, 2, "", hundred.b.items, 5);
    // Another task has its own count.
    var reads = try List.init();
    defer reads.deinit();
    try reads.read(f.buf, 0, 4, 7);
    const dt = try f.s.submit(136, 1, "", reads.b.items, 6);
    f.s.sync();
    try std.testing.expect(f.s.take(c) == null);
    var da = f.s.take(dt) orelse return error.TestUnexpectedResult;
    defer da.deinit(gpa);
    try expectStatus(200, &da);
    f.s.cancel(c);
    f.s.testKeepMaps(false);
    var ca = f.s.wait(c);
    defer ca.deinit(gpa);
    try expectStatus(2, &ca);
    // The scope ends with a list in flight on its Task buffer: its tickets go.
    f.s.endScope(5);
    var wa = waitSent(&f, a, 5);
    defer wa.deinit(gpa);
    try expectStatus(9, &wa);
    var wd = waitSent(&f, da.num, 6);
    defer wd.deinit(gpa);
    try expectStatus(200, &wd);
    _ = try expectBusy(&wd, "1");
    var out: [8]Read = undefined;
    const r = (try readsOf(wd.body, &out))[0];
    try std.testing.expectEqual(@as(u32, 7), r.tag);
    // The canceled list did not run, and the device works.
    var rb = call(f.s, 126, f.buf, "0\t4", "", 0);
    defer rb.deinit(gpa);
    try expectStatus(200, &rb);
    try std.testing.expectEqual(@as(u32, 0), u32At(rb.body, 0));
    try std.testing.expectEqual(@as(u32, 0), f.s.uncapturedErrors());
}

test "sent lists: 64 finished lists of a task are kept; past that the oldest one with no read goes" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    var rl = try List.init();
    defer rl.deinit();
    try rl.read(f.buf, 0, 4, 1);
    const with_read = try send(&f, &rl, 4, 2);
    var no_read: [65]u64 = undefined;
    for (&no_read, 0..) |*t, i| {
        var l = try List.init();
        defer l.deinit();
        try l.write(f.buf, 4, &.{@intCast(i)});
        t.* = try send(&f, &l, 4, 2);
    }
    // A task list answers after every batch before it.
    var sub = f.submit(&rl);
    defer sub.deinit(gpa);
    try expectStatus(200, &sub);
    for ([_]struct { t: u64, status: u16 }{ .{ .t = no_read[0], .status = 9 }, .{ .t = no_read[1], .status = 9 }, .{ .t = no_read[2], .status = 200 }, .{ .t = with_read, .status = 200 } }) |x| {
        var a = waitSent(&f, x.t, 2);
        defer a.deinit(gpa);
        try expectStatus(x.status, &a);
    }
}

test "sent lists: a lost device answers 11 at the wait and at a later send" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    f.s.testKeepMaps(true);
    var l = try List.init();
    defer l.deinit();
    try l.read(f.buf, 0, 4, 1);
    const t = try send(&f, &l, 2, 0);
    f.s.testLose();
    var w = waitSent(&f, t, 0);
    defer w.deinit(gpa);
    try expectStatus(11, &w);
    var again = call(f.s, 136, 2, "", l.b.items, 0);
    defer again.deinit(gpa);
    try expectStatus(11, &again);
}

test "sent lists: timestamps give the GPU time of a list" {
    var f = try Fixture.init(4096) orelse return error.SkipZigTest;
    defer f.s.stop();
    const slow = try f.pipeline(slow_kernel, "main\n64\n0 rw 4\n");
    var ns: [2]u64 = undefined;
    // A clear of 16 bytes, then a long kernel.
    for (&ns, 0..) |*t, k| {
        var l = try List.init();
        defer l.deinit();
        if (k == 0) try l.write(f.buf, 0, &.{1}) else try l.dispatch(slow, 4096, f.buf);
        var a = waitSent(&f, try send(&f, &l, 1, 0), 0);
        defer a.deinit(gpa);
        try expectStatus(200, &a);
        t.* = try expectBusy(&a, "1");
    }
    try std.testing.expect(ns[1] > 4 * ns[0]);
}

test "sent lists: with no timestamps, the clock and EXACT 0" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend(), .no_timestamps = true });
    defer s.stop();
    (try open(s)) orelse return error.SkipZigTest;
    var lim = call(s, 137, 0, "", "", 0);
    defer lim.deinit(gpa);
    try std.testing.expect(std.mem.indexOf(u8, lim.text, "timestamps 0") != null);
    var l = try List.init();
    defer l.deinit();
    var t = call(s, 136, 1, "", l.b.items, 0);
    defer t.deinit(gpa);
    try expectStatus(200, &t);
    var a = call(s, 138, t.num, "", "", 0);
    defer a.deinit(gpa);
    try expectStatus(200, &a);
    try std.testing.expect(try expectBusy(&a, "0") > 0);
}

/// `sort_radix_count.wgsl` and `sort_radix_scatter.wgsl` of `gpu-prims` in rocconstein. The count
/// needs `counts` to start at zero, and the scatter leaves its digits in the same memory.
const radix_count =
    \\struct Params { n : u32, shift : u32 }
    \\struct Pair { key : u32, value : u32 }
    \\
    \\@group(0) @binding(0) var<storage, read> params : Params;
    \\@group(0) @binding(1) var<storage, read> in_pairs : array<Pair>;
    \\@group(0) @binding(2) var<storage, read_write> table : array<u32>;
    \\
    \\var<workgroup> counts : array<atomic<u32>, 256>;
    \\
    \\@compute @workgroup_size(256)
    \\fn main(@builtin(local_invocation_index) lane : u32, @builtin(workgroup_id) group : vec3<u32>) {
    \\  let blocks = (params.n + 255u) / 256u;
    \\  if (group.x >= blocks) {
    \\    return;
    \\  }
    \\  // Workgroup memory starts at zero in each workgroup.
    \\  let i = group.x * 256u + lane;
    \\  if (i < params.n) {
    \\    atomicAdd(&counts[(in_pairs[i].key >> params.shift) & 255u], 1u);
    \\  }
    \\  workgroupBarrier();
    \\  table[lane * blocks + group.x] = atomicLoad(&counts[lane]);
    \\}
;
const radix_scatter =
    \\struct Params { n : u32, shift : u32 }
    \\struct Pair { key : u32, value : u32 }
    \\
    \\@group(0) @binding(0) var<storage, read> params : Params;
    \\@group(0) @binding(1) var<storage, read> in_pairs : array<Pair>;
    \\@group(0) @binding(2) var<storage, read> offsets : array<u32>;
    \\@group(0) @binding(3) var<storage, read_write> out_pairs : array<Pair>;
    \\
    \\var<workgroup> digits : array<u32, 256>;
    \\
    \\@compute @workgroup_size(256)
    \\fn main(@builtin(local_invocation_index) lane : u32, @builtin(workgroup_id) group : vec3<u32>) {
    \\  let i = group.x * 256u + lane;
    \\  // 256 is no digit: a lane past the end counts for none.
    \\  var digit = 256u;
    \\  if (i < params.n) {
    \\    digit = (in_pairs[i].key >> params.shift) & 255u;
    \\  }
    \\  digits[lane] = digit;
    \\  workgroupBarrier();
    \\  if (i >= params.n) {
    \\    return;
    \\  }
    \\  var rank = 0u;
    \\  for (var j = 0u; j < lane; j++) {
    \\    if (digits[j] == digit) {
    \\      rank += 1u;
    \\    }
    \\  }
    \\  let blocks = (params.n + 255u) / 256u;
    \\  out_pairs[offsets[digit * blocks + group.x] + rank] = in_pairs[i];
    \\}
;

test "the radix sort of gpu-prims: each count and the order after 4 digits" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    const count = try f.pipeline(radix_count, "main\n256\n0 r 4\n1 r 8\n2 rw 4\n");
    const scatter = try f.pipeline(radix_scatter, "main\n256\n0 r 4\n1 r 8\n2 r 4\n3 rw 8\n");
    const blocks = 256;
    const n = blocks * 256 - 100;
    const pairs = try gpa.alloc([2]u32, blocks * 256);
    defer gpa.free(pairs);
    // Few keys, so that many are equal and the value shows if equal keys keep their order.
    for (pairs, 0..) |*p, i| p.* = .{ (@as(u32, @intCast(i)) *% 2654435761 >> 7) % 5000 *% 0x9E3779B1, @intCast(i) };
    var from = try f.buffer(pairs.len * 8);
    var to = try f.buffer(pairs.len * 8);
    const tables = [2]u64{ try f.buffer(blocks * 1024), try f.buffer(blocks * 1024) };
    const params = try f.buffer(8);
    var text: [96]u8 = undefined;
    try f.put(from, std.mem.sliceAsBytes(pairs));
    for (0..4) |digit| {
        try f.put(params, std.mem.sliceAsBytes(&[2]u32{ n, @intCast(8 * digit) }));
        try f.run(count, try std.fmt.bufPrint(&text, "{d},{d},{d}\t{d}", .{ params, from, tables[0], blocks * 256 }));
        var counts = call(f.s, 126, tables[0], try std.fmt.bufPrint(&text, "0\t{d}", .{blocks * 1024}), "", 0);
        defer counts.deinit(gpa);
        try expectStatus(200, &counts);
        const offsets = try gpa.alloc(u32, blocks * 256);
        defer gpa.free(offsets);
        var sum: u32 = 0;
        for (offsets, 0..) |*o, i| {
            o.* = sum;
            sum +%= u32At(counts.body, i);
        }
        try std.testing.expectEqual(@as(u32, n), sum);
        try f.put(tables[1], std.mem.sliceAsBytes(offsets));
        try f.run(scatter, try std.fmt.bufPrint(&text, "{d},{d},{d},{d}\t{d}", .{ params, from, tables[1], to, blocks * 256 }));
        std.mem.swap(u64, &from, &to);
    }
    var got = call(f.s, 126, from, try std.fmt.bufPrint(&text, "0\t{d}", .{n * 8}), "", 0);
    defer got.deinit(gpa);
    try expectStatus(200, &got);
    std.mem.sort([2]u32, pairs[0..n], {}, struct {
        fn less(_: void, a: [2]u32, b: [2]u32) bool {
            return if (a[0] == b[0]) a[1] < b[1] else a[0] < b[0];
        }
    }.less);
    try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(pairs[0..n]), got.body);
}

test "kind 125 is a batch: the GPU thread does not wait for a dispatch" {
    var f = try Fixture.init(4096) orelse return error.SkipZigTest;
    defer f.s.stop();
    const slow = try f.pipeline(slow_kernel, "main\n64\n0 rw 4\n");
    var text_buf: [64]u8 = undefined;
    const t = try f.s.submit(125, slow, try std.fmt.bufPrint(&text_buf, "{d}\t4096", .{f.buf}), "", 0);
    // A frame list after it runs while the dispatch runs; its read sees the dispatch.
    var l = try List.init();
    defer l.deinit();
    try l.read(f.buf, 0, 4, 1);
    try f.s.frameList(l.b.items, 1, false);
    f.s.sync();
    try std.testing.expect(f.s.take(t) == null);
    var d = f.s.wait(t);
    defer d.deinit(gpa);
    try expectStatus(200, &d);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 200), reads[0].status);
    try std.testing.expect(u32At(reads[0].data, 0) != 0);
}

test "a full ring: a task list waits for a free slab, the GPU thread does not" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    f.s.testKeepMaps(true);
    var l = try List.init();
    defer l.deinit();
    try l.read(f.buf, 0, 4, 1);
    for (1..9) |i| try f.s.frameList(l.b.items, i, false);
    const t = try f.s.submit(136, 0, "", l.b.items, 0);
    f.s.sync();
    try std.testing.expect(f.s.take(t) == null);
    var lim = call(f.s, 137, 0, "", "", 0);
    defer lim.deinit(gpa);
    try expectStatus(200, &lim);
    f.s.testKeepMaps(false);
    var a = f.s.wait(t);
    defer a.deinit(gpa);
    try expectStatus(200, &a);
    var out: [8]Read = undefined;
    try std.testing.expectEqual(@as(u32, 200), (try readsOf(a.body, &out))[0].status);
}

test "a frame list with no adapter: its reads answer 3 and the report says why" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .backends = .metal });
    defer s.stop();
    var l = try List.init();
    defer l.deinit();
    try l.read(1, 0, 4, 1);
    try s.frameList(l.b.items, 1, false);
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    const reads = try expectReads(s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 3), reads[0].status);
    try expectReport(&a, 0x8005, null, "no GPU adapter");
}

// ------------------------------------------------------------------ render (kinds 132 to 135)

const flat_wgsl =
    \\struct O { @builtin(position) p : vec4<f32>, @location(0) c : vec4<f32> };
    \\@vertex fn vs(@location(0) pos : vec3<f32>, @location(1) c : vec4<f32>) -> O { return O(vec4<f32>(pos, 1.0), c); }
    \\@fragment fn fs(i : O) -> @location(0) vec4<f32> { return i.c; }
;
const flat_buffer = "buffer\t16\tPerVertex\t0:F32x3:0,1:U8x4Norm:12\n";
const flat_depth = "vertex\tvs\nfragment\tfs\ntopology\tTriangles\ncull\tNone\ndepth\tLess\t1\n" ++ flat_buffer ++ "target\tRgba8\tReplace";
const flat_plain = "vertex\tvs\nfragment\tfs\ntopology\tTriangles\ncull\tNone\ndepth\tNoDepth\n" ++ flat_buffer ++ "target\tRgba8\tReplace";

const tinted_wgsl =
    \\@group(0) @binding(0) var<uniform> tint : vec4<f32>;
    \\@group(0) @binding(1) var tex : texture_2d<f32>;
    \\@group(0) @binding(2) var smp : sampler;
    \\@group(1) @binding(0) var<storage, read> shift : array<f32>;
    \\@vertex fn vs(@location(0) pos : vec2<f32>, @location(1) dy : f32, @builtin(instance_index) n : u32) -> @builtin(position) vec4<f32> {
    \\  return vec4<f32>(pos.x + shift[n], pos.y + dy, 0.5, 1.0);
    \\}
    \\@fragment fn fs() -> @location(0) vec4<f32> { return textureSample(tex, smp, vec2<f32>(0.5, 0.5)) * tint; }
;
fn tintedShape(comptime blend: []const u8) []const u8 {
    return "vertex\tvs\nfragment\tfs\ntopology\tTriangles\ncull\tNone\ndepth\tNoDepth\n" ++
        "buffer\t8\tPerVertex\t0:F32x2:0\nbuffer\t4\tPerInstance\t1:F32:0\ntarget\tRgba8\t" ++ blend ++
        "\ngroup\nslot\t0\tFragment\tUniform\t16\t1\nslot\t1\tFragment\tTexture2d\nslot\t2\tFragment\tSampler\ngroup\nslot\t0\tVertex\tStorage\t4";
}

const reader_wgsl =
    \\@group(0) @binding(0) var t : texture_2d<f32>;
    \\@group(0) @binding(1) var<storage, read_write> out : array<u32>;
    \\@compute @workgroup_size(16) fn main(@builtin(global_invocation_id) id : vec3<u32>) {
    \\  out[id.x] = pack4x8unorm(textureLoad(t, vec2<u32>(id.x % 4u, id.x / 4u), 0));
    \\}
;

fn made(a: gpu.Answer) !u64 {
    var x = a;
    defer x.deinit(gpa);
    try expectStatus(200, &x);
    return x.num;
}

fn refused(a: gpu.Answer, want: u16, part: []const u8) !void {
    var x = a;
    defer x.deinit(gpa);
    try expectStatus(want, &x);
    std.testing.expect(std.mem.indexOf(u8, x.text, part) != null) catch |e| {
        std.debug.print("[gpu-zig-test] text: {s}\n", .{x.text});
        return e;
    };
}

fn floats(comptime xs: []const f32) [xs.len]u32 {
    var out: [xs.len]u32 = undefined;
    for (xs, &out) |x, *o| o.* = @bitCast(x);
    return out;
}

const one: u32 = @bitCast(@as(f32, 1));

/// A 4 by 4 `Rgba8` target, its reader and the pipelines of the two shaders.
const Scene = struct {
    f: Fixture,
    target: u64,
    reader: u64,
    out: u64,

    fn init() !?Scene {
        return initWith(false);
    }
    /// `no_ring`: every payload through the queue (`gpu.Options.no_ring`).
    fn initWith(no_ring: bool) !?Scene {
        return initOpts(.{ .no_ring = no_ring });
    }
    fn initOpts(o: Fixture.Opts) !?Scene {
        const f = try Fixture.initOpts(4, o) orelse return null;
        errdefer f.s.stop();
        var x: Scene = .{ .f = f, .target = 0, .reader = 0, .out = 0 };
        x.target = try x.texture("Rgba8\t21\t1\tapp", 4);
        x.out = try x.f.buffer(64);
        x.reader = try x.f.pipeline(reader_wgsl, "main\n16\n0 s 0\n1 rw 4\n");
        return x;
    }
    fn texture(x: *Scene, comptime text: []const u8, size: u64) !u64 {
        return made(call(x.f.s, 131, size << 32 | size, text ++ "\tD2\t1\t1\t1\t0", "", 0));
    }
    fn upload(x: *Scene, comptime usage: []const u8, data: []const u32) !u64 {
        return made(call(x.f.s, 122, std.fmt.parseInt(u64, usage, 10) catch unreachable, "app", std.mem.sliceAsBytes(data), 0));
    }
    fn pipeline(x: *Scene, wgsl: []const u8, shape: []const u8) !u64 {
        var a = x.pipelines(1, &.{.{ wgsl, shape }});
        defer a.deinit(gpa);
        try expectStatus(200, &a);
        try std.testing.expectEqual(@as(usize, 4), a.body.len);
        return u32At(a.body, 0);
    }
    /// Kind 134 with a count of `n`: the source and the shape of each pipeline.
    fn pipelines(x: *Scene, n: u64, shapes: []const [2][]const u8) gpu.Answer {
        return x.f.s.wait(x.ask(n, shapes));
    }
    /// `pipelines` that does not wait: the ticket.
    fn ask(x: *Scene, n: u64, shapes: []const [2][]const u8) u64 {
        var body: std.ArrayList(u8) = .empty;
        defer body.deinit(gpa);
        for (shapes) |s| {
            for (s) |part| {
                var len: [4]u8 = undefined;
                std.mem.writeInt(u32, &len, @intCast(part.len), .little);
                body.appendSlice(gpa, &len) catch unreachable;
            }
            for (s) |part| body.appendSlice(gpa, part) catch unreachable;
        }
        return x.f.s.submit(134, n, "boink:core.Render", body.items, 0) catch unreachable;
    }
    fn group(x: *Scene, p: u64, index: []const u8, comptime fmt: []const u8, args: anytype) gpu.Answer {
        var buf: [256]u8 = undefined;
        return call(x.f.s, 135, p, index, std.fmt.bufPrint(&buf, fmt, args) catch unreachable, 0);
    }
    /// `BeginPass` onto `target`, cleared to `clear`, or with `keep` 1 as it was.
    fn pass(x: *Scene, l: *List, target: u64, keep: u32, clear: [4]u32, depth: u64) !void {
        try x.passOf(l, .{ .color = target, .flags = 3 * keep, .clear = clear, .depth = depth });
    }
    const Pass = struct { color: u64 = 0, resolve: u64 = 0, flags: u32 = 0, clear: [4]u32 = black, depth: u64 = 0, depth_clear: u32 = one };
    fn passOf(_: *Scene, l: *List, p: Pass) !void {
        try l.rec(0x0101, &.{ id(p.color), id(p.resolve), p.flags, p.clear[0], p.clear[1], p.clear[2], p.clear[3], id(p.depth), p.depth_clear });
    }
    /// A pass that draws three vertices with each of `fills`.
    fn fill(x: *Scene, l: *List, p: Pass, fills: []const u64) !void {
        try x.passOf(l, p);
        for (fills) |f| {
            try l.rec(0x0103, &.{id(f)});
            try l.rec(0x0107, &.{ 3, 1, 0, 0 });
        }
        try l.rec(0x0102, &.{});
    }
    /// Read the target after `l` and give the pixels of `picks`.
    fn shot(x: *Scene, l: *List, comptime n: usize, picks: [n]usize) ![n]u32 {
        return x.shotOf(l, x.target, n, picks);
    }
    /// Read level 0 of the 4 by 4 texture `from`.
    fn shotOf(x: *Scene, l: *List, from: u64, comptime n: usize, picks: [n]usize) ![n]u32 {
        try l.rec(0x0203, &.{ id(x.reader), 16, 2, id(from), id(x.out) });
        try l.read(x.out, 0, 64, 1);
        var t = x.f.submit(l);
        defer t.deinit(gpa);
        try expectStatus(200, &t);
        var out: [8]Read = undefined;
        const reads = try readsOf(t.body, &out);
        var got: [n]u32 = undefined;
        for (picks, &got) |i, *g| g.* = u32At(reads[reads.len - 1].data, i);
        return got;
    }
};

const black = [4]u32{ 0, 0, 0, one };

test "render: depth, the pipeline cache, WriteTexture and the errors of a pass" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    // Red at z 0.2, then blue at z 0.8, both over the whole picture.
    const corner = struct {
        fn f(comptime px: f32, comptime py: f32, comptime z: f32, comptime color: u32) [4]u32 {
            return floats(&.{ px, py, z }) ++ .{color};
        }
    }.f;
    const red = 0xFF0000FF;
    const blue = 0xFFFF0000;
    const tri = corner(-1, -1, 0.2, red) ++ corner(3, -1, 0.2, red) ++ corner(-1, 3, 0.2, red) ++
        corner(-1, -1, 0.8, blue) ++ corner(3, -1, 0.8, blue) ++ corner(-1, 3, 0.8, blue);
    const vertices = try x.upload("4", &tri);
    const depth = try x.texture("Depth32\t4\t1\tapp", 4);
    const with_depth = try x.pipeline(flat_wgsl, flat_depth);
    const without = try x.pipeline(flat_wgsl, flat_plain);
    try std.testing.expectEqual(with_depth, try x.pipeline(flat_wgsl, flat_depth));
    for ([_]struct { u64, u64, u32 }{ .{ with_depth, depth, red }, .{ without, 0, blue } }) |c| {
        var l = try List.init();
        defer l.deinit();
        try x.pass(&l, x.target, 0, black, c[1]);
        try l.rec(0x0103, &.{id(c[0])});
        try l.rec(0x0105, &.{ 0, id(vertices), 0, 0 });
        try l.rec(0x0107, &.{ 6, 1, 0, 0 });
        try l.rec(0x0102, &.{});
        try std.testing.expectEqual([_]u32{c[2]}, try x.shot(&l, 1, .{5}));
    }

    // A 2 by 2 block with 12 bytes a row, written at (1, 1).
    var w = try List.init();
    defer w.deinit();
    try x.pass(&w, x.target, 0, black, 0);
    try w.rec(0x0102, &.{});
    try w.rec(0x0202, &.{ id(x.target), 1, 1, 2, 2, 12, 20, 0, 0, 0x01010101, 0x02020202, 0x99999999, 0x03030303, 0x04040404 });
    try std.testing.expectEqual([_]u32{ 0xFF000000, 0x01010101, 0x02020202, 0x03030303, 0x04040404, 0xFF000000 }, try x.shot(&w, 6, .{ 0, 5, 6, 9, 10, 15 }));

    const Bad = struct { records: []const []const u32, part: []const u8 };
    const sampled = try x.texture("Rgba8\t1\t1\tapp", 4);
    const big = try x.texture("Depth32\t4\t1\tapp", 8);
    const t = id(x.target);
    const begin = [_]u32{ 0x0101, t, 0, 0, 0, 0, 0, one, 0, one };
    const end = [_]u32{0x0102};
    const bad = [_]Bad{
        .{ .records = &.{ &.{ 0x0101, t, 0, 0, 0, 0, 0, one, id(big), one }, &end }, .part = "command 0: a 8x8 depth texture for a 4x4 target" },
        .{ .records = &.{&.{ 0x0107, 3, 1, 0, 0 }}, .part = "command 0: a render record outside a pass" },
        .{ .records = &.{ &begin, &begin }, .part = "command 1: BeginPass inside a pass" },
        .{ .records = &.{&begin}, .part = "command 1: the list ends inside a render pass" },
        .{ .records = &.{ &begin, &.{ 0x0207, id(x.out), 0, 0, 0, 0 }, &end }, .part = "command 1: a compute, write or copy record inside a render pass" },
        .{ .records = &.{ &.{ 0x0101, id(sampled), 0, 0, 0, 0, 0, one, 0, one }, &end }, .part = "not a Target surface or texture" },
        .{ .records = &.{ &begin, &.{ 0x0104, 0, 99999, 0 }, &end }, .part = "command 1: stale or wrong bind group 99999" },
        .{ .records = &.{ &begin, &.{ 0x0103, id(vertices) }, &end }, .part = "command 1: stale or wrong pipeline" },
        .{ .records = &.{ &begin, &.{ 0x0105, 0, id(vertices), 96, 0 }, &end }, .part = "command 1: offset 96 of 96 bytes" },
        .{ .records = &.{ &begin, &.{ 0x0106, id(vertices), 8, 0, 0 }, &end }, .part = "an index of 8 bits" },
        .{ .records = &.{&.{ 0x0202, t, 0, 0, 2, 2, 8, 8, 0, 0, 0, 0 }}, .part = "8 bytes with 8 bytes a row" },
        .{ .records = &.{&.{ 0x0202, t, 3, 0, 2, 1, 8, 8, 0, 0, 0, 0 }}, .part = "write 3,0 2x1 of a 4x4 level" },
    };
    for (bad) |case| {
        var l = try List.init();
        defer l.deinit();
        for (case.records) |r| try l.rec(r[0], r[1..]);
        try refused(x.f.submit(&l), 9, case.part);
    }
    try refused(x.pipelines(1, &.{.{ "fn vs( {", flat_plain }}), 9, "");
    try refused(x.pipelines(1, &.{.{ flat_wgsl, "nope" }}), 9, "a shape that this host does not know");

    // A frame list: the pass with the other depth size is skipped and reported, the rest runs.
    var l = try List.init();
    defer l.deinit();
    try x.pass(&l, x.target, 0, black, big);
    try l.rec(0x0102, &.{});
    try l.write(x.f.buf, 0, &.{5});
    try l.read(x.f.buf, 0, 4, 1);
    try x.f.s.frameList(l.b.items, 1, false);
    var out: [8]Read = undefined;
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    // The report comes at once, the read once its slab is mapped.
    var reported = false;
    var n: usize = 0;
    while (n == 0) {
        a.deinit(gpa);
        a = x.f.s.waitFrame();
        if (a.text.len > 0) {
            try expectReport(&a, 0x8002, null, "command 0: a 8x8 depth texture");
            reported = true;
        }
        const reads = try readsOf(a.body, &out);
        n = reads.len;
        if (n > 0) {
            try std.testing.expectEqual(@as(u32, 200), reads[0].status);
            try std.testing.expectEqual(@as(u32, 5), u32At(reads[0].data, 0));
        }
    }
    try std.testing.expect(reported);
}

test "render: bind groups, instances, offsets, scissor, viewport, keep and blend" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const corners = try x.upload("4", &floats(&.{ -1, -1, 0, -1, -1, 1, 0, 1 }));
    const indices = try x.upload("8", &.{ 0x0001_0000, 0x0001_0002, 0x0003_0002 });
    const lifts = try x.upload("4", &floats(&.{ 0, 0 }));
    const shifts = try x.upload("1", &floats(&.{ 0, 1 }));
    var tints: [68]u32 = @splat(0);
    @memcpy(tints[0..4], &floats(&.{ 1, 1, 1, 1 }));
    @memcpy(tints[64..68], &floats(&.{ 0, 1, 0, 0.5 }));
    const uniform = try x.upload("2", &tints);
    const white = [_]u8{ 255, 255, 255, 255 };
    const texel = try made(call(x.f.s, 131, (1 << 32) | 1, "Rgba8\t1\t1\tapp\tD2\t1\t1\t1\t0", &white, 0));
    const smp = try made(call(x.f.s, 132, 0, "Nearest\tClamp\tClamp\tClamp\t\t1\t0\t32\tmark", "", 0));
    const plain = try x.pipeline(tinted_wgsl, tintedShape("Replace"));
    const alpha = try x.pipeline(tinted_wgsl, tintedShape("Alpha"));
    const add = try x.pipeline(tinted_wgsl, tintedShape("Add"));
    var set: [3]u64 = undefined;
    var move: [3]u64 = undefined;
    for ([_]u64{ plain, alpha, add }, &set, &move) |p, *s, *m| {
        s.* = try made(x.group(p, "0", "Buf\t{d}\t0\t16\nTex\t{d}\nSamp\t{d}", .{ uniform, texel, smp }));
        m.* = try made(x.group(p, "1", "Buf\t{d}\t0\t0", .{shifts}));
    }
    try refused(x.group(plain, "0", "Buf\t{d}\t0\t0", .{uniform}), 9, "1 entries for 3 slots");
    try refused(x.group(plain, "1", "Tex\t{d}", .{texel}), 9, "entry 0: it needs a live buffer");
    try refused(x.group(plain, "1", "Buf\t{d}\t4\t16", .{shifts}), 9, "entry 0: 4+16 of 8 bytes");
    try refused(x.group(plain, "2", "", .{}), 9, "the pipeline has no group 2");
    try refused(x.group(texel, "0", "", .{}), 9, "stale or wrong handle");

    const Draw = struct {
        fn f(l: *List, p: u64, s: u64, m: u64, offset: u32, instances: u32, buffers: [3]u64) !void {
            try l.rec(0x0103, &.{id(p)});
            try l.rec(0x0104, &.{ 0, id(s), 1, offset });
            try l.rec(0x0104, &.{ 1, id(m), 0 });
            try l.rec(0x0105, &.{ 0, id(buffers[0]), 0, 0 });
            try l.rec(0x0105, &.{ 1, id(buffers[1]), 0, 0 });
            try l.rec(0x0106, &.{ id(buffers[2]), 16, 0, 0 });
            try l.rec(0x0108, &.{ 6, instances, 0, 0, 0 });
        }
    };
    const buffers = [3]u64{ corners, lifts, indices };
    const black_word = 0xFF000000;
    const all = 0xFFFFFFFF;
    const Case = struct { keep: u32 = 0, clear: [4]u32 = black, scissor: ?[4]u32 = null, viewport: ?[6]u32 = null, p: usize = 0, offset: u32 = 0, instances: u32 = 1, picks: [2]usize = .{ 4, 6 }, want: [2]u32 };
    const cases = [_]Case{
        .{ .want = .{ all, black_word } },
        .{ .instances = 2, .want = .{ all, all } },
        .{ .offset = 256, .instances = 2, .want = .{ 0x8000FF00, 0x8000FF00 } },
        .{ .keep = 1, .want = .{ all, 0x8000FF00 } },
        .{ .instances = 2, .scissor = .{ 0, 0, 4, 2 }, .picks = .{ 4, 14 }, .want = .{ all, black_word } },
        .{ .instances = 2, .viewport = floats(&.{ 2, 0, 2, 4, 0, 1 }), .want = .{ black_word, all } },
    };
    for (cases) |case| {
        var l = try List.init();
        defer l.deinit();
        try x.pass(&l, x.target, case.keep, case.clear, 0);
        if (case.scissor) |r| try l.rec(0x010A, &r);
        if (case.viewport) |r| try l.rec(0x0109, &r);
        try Draw.f(&l, plain, set[0], move[0], case.offset, case.instances, buffers);
        try l.rec(0x0102, &.{});
        try std.testing.expectEqual(case.want, try x.shot(&l, 2, case.picks));
    }
    {
        var l = try List.init();
        defer l.deinit();
        try x.pass(&l, x.target, 0, black, 0);
        try Draw.f(&l, plain, set[0], move[0], 0, 1, buffers);
        try Draw.f(&l, alpha, set[1], move[1], 256, 1, buffers);
        try l.rec(0x0102, &.{});
        try std.testing.expectEqual([_]u32{0xFF80FF80}, try x.shot(&l, 1, .{4}));
    }
    {
        var l = try List.init();
        defer l.deinit();
        try x.pass(&l, x.target, 0, floats(&.{ 0.5, 0, 0, 0 }), 0);
        try Draw.f(&l, add, set[2], move[2], 256, 1, buffers);
        try l.rec(0x0102, &.{});
        try std.testing.expectEqual([_]u32{0x8000FF80}, try x.shot(&l, 1, .{4}));
    }
    var none = try List.init();
    defer none.deinit();
    try x.pass(&none, x.target, 0, black, 0);
    try none.rec(0x0104, &.{ 0, id(set[0]), 0 });
    try none.rec(0x0102, &.{});
    try refused(x.f.submit(&none), 9, "command 1: 0 dynamic offsets for 1");
}

// The arguments of the indirect test, by word: nothing at 0, a dispatch of 3 groups at byte 16, a
// draw of 6 vertices and 2 instances at 32, an indexed draw of 6 indices and 3 instances from
// index 6 with base vertex -12 at 48.
const indirect_words = [17]u32{ 1, 1, 1, 0, 3, 1, 1, 0, 6, 2, 0, 0, 6, 3, 6, 0xFFFFFFF4, 0 };

const mark_wgsl =
    \\@group(0) @binding(0) var<storage, read_write> v : array<u32>;
    \\@compute @workgroup_size(1) fn main(@builtin(global_invocation_id) id : vec3<u32>) {
    \\  if (id.x < arrayLength(&v)) { v[id.x] = id.x + 1u; }
    \\}
;

// A column of 1 by 4 pixels for each instance, at the number that the storage buffer holds.
const columns_wgsl =
    \\@group(0) @binding(0) var<storage, read> at : array<u32>;
    \\@vertex fn vs(@builtin(vertex_index) i : u32, @builtin(instance_index) n : u32) -> @builtin(position) vec4<f32> {
    \\  var c = array<vec2<f32>, 6>(vec2<f32>(0.0, 0.0), vec2<f32>(1.0, 0.0), vec2<f32>(0.0, 1.0), vec2<f32>(0.0, 1.0), vec2<f32>(1.0, 0.0), vec2<f32>(1.0, 1.0));
    \\  return vec4<f32>((f32(at[n]) + c[i].x) * 0.5 - 1.0, c[i].y * 2.0 - 1.0, 0.0, 1.0);
    \\}
    \\@fragment fn fs() -> @location(0) vec4<f32> { return vec4<f32>(1.0, 0.0, 0.0, 1.0); }
;

const columns_shape = "vertex\tvs\nfragment\tfs\ntopology\tTriangles\ncull\tNone\ndepth\tNoDepth\ntarget\tRgba8\tReplace\ngroup\nslot\t0\tVertex\tStorage\t4";

test "indirect: a dispatch, a draw and an indexed draw read their arguments from a buffer" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const args = try made(call(x.f.s, 123, 68, "65\tapp", "", 0));
    const marks = try x.f.buffer(16);
    const plain = try x.f.buffer(32);
    const small = try made(call(x.f.s, 123, 32, "65\tapp", "", 0));
    const number = try x.f.pipeline(mark_wgsl, "main\n1\n0 rw 4\n");
    const draw = try x.pipeline(columns_wgsl, columns_shape);
    const set = try made(x.group(draw, "0", "Buf\t{d}\t0\t0", .{marks}));
    const indices = try x.upload("8", &.{ 0, 0, 0, 0x000D_000C, 0x000F_000E, 0x0011_0010 });

    var w = try List.init();
    defer w.deinit();
    try w.write(args, 0, &indirect_words);
    try w.rec(0x0209, &.{ id(number), id(args), 16, 0, 1, id(marks), 0, 0, 0, 0 });
    try w.read(marks, 0, 16, 1);
    var t = x.f.submit(&w);
    defer t.deinit(gpa);
    try expectStatus(200, &t);
    var out: [8]Read = undefined;
    const reads = try readsOf(t.body, &out);
    for ([_]u32{ 1, 2, 3, 0 }, 0..) |want, i| try std.testing.expectEqual(want, u32At(reads[0].data, i));

    const red = 0xFF0000FF;
    const black_word = 0xFF000000;
    const Case = struct { record: []const u32, index: bool = false, want: [4]u32 };
    for ([_]Case{
        .{ .record = &.{ 0x0107, 6, 2, 0, 0 }, .want = .{ black_word, red, red, black_word } },
        .{ .record = &.{ 0x010B, id(args), 32, 0 }, .want = .{ black_word, red, red, black_word } },
        .{ .record = &.{ 0x010C, id(args), 48, 0 }, .index = true, .want = .{ black_word, red, red, red } },
    }) |case| {
        var l = try List.init();
        defer l.deinit();
        try x.pass(&l, x.target, 0, black, 0);
        try l.rec(0x0103, &.{id(draw)});
        try l.rec(0x0104, &.{ 0, id(set), 0 });
        if (case.index) try l.rec(0x0106, &.{ id(indices), 16, 0, 0 });
        try l.rec(case.record[0], case.record[1..]);
        try l.rec(0x0102, &.{});
        try std.testing.expectEqual(case.want, try x.shot(&l, 4, .{ 0, 1, 2, 3 }));
    }

    // A count over the device limit runs nothing (the indirect validation of wgpu).
    var over = try List.init();
    defer over.deinit();
    try over.write(args, 16, &.{ 0x10_0000, 1, 1 });
    try over.rec(0x0207, &.{ id(marks), 0, 0, 0, 0 });
    try over.rec(0x0209, &.{ id(number), id(args), 16, 0, 1, id(marks), 0, 0, 0, 0 });
    try over.read(marks, 0, 4, 1);
    var o = x.f.submit(&over);
    defer o.deinit(gpa);
    try expectStatus(200, &o);
    try std.testing.expectEqual(@as(u32, 0), u32At((try readsOf(o.body, &out))[0].data, 0));

    // What the host refuses: a dispatch record, then a draw record inside a pass.
    const dispatch = struct {
        fn f(l: *List, p: u64, a: u32, offset: u32, bound: u64) !void {
            try l.rec(0x0209, &.{ id(p), a, offset, 0, 1, id(bound), 0, 0, 0, 0 });
        }
    }.f;
    const Bad = struct { args: u32, offset: u32, part: []const u8, bound: u64 };
    for ([_]Bad{
        .{ .args = id(plain), .offset = 0, .part = "no Indirect usage", .bound = marks },
        .{ .args = id(small), .offset = 2, .part = "indirect 2+12 of 32 bytes", .bound = marks },
        .{ .args = id(small), .offset = 24, .part = "indirect 24+12 of 32 bytes", .bound = marks },
        .{ .args = 99999, .offset = 0, .part = "stale or wrong handle 99999", .bound = marks },
        .{ .args = id(small), .offset = 0, .part = "bound rw in this dispatch", .bound = small },
    }) |case| {
        var l = try List.init();
        defer l.deinit();
        try dispatch(&l, number, case.args, case.offset, case.bound);
        try refused(x.f.submit(&l), 9, case.part);
    }
    var last = try List.init();
    defer last.deinit();
    try dispatch(&last, number, id(small), 20, marks);
    try ran(x.f.submit(&last));
    for ([_]struct { op: u32, size: u32 }{ .{ .op = 0x010B, .size = 16 }, .{ .op = 0x010C, .size = 20 } }) |d| {
        const cases = [_]struct { args: u32, offset: u32, part: ?[]const u8 }{
            .{ .args = id(plain), .offset = 0, .part = "no Indirect usage" },
            .{ .args = id(small), .offset = 2, .part = "offset: a multiple of 4" },
            .{ .args = id(small), .offset = 36 - d.size, .part = "of 32 bytes" },
            .{ .args = id(small), .offset = 32 - d.size, .part = null },
        };
        for (cases) |case| {
            var l = try List.init();
            defer l.deinit();
            try x.pass(&l, x.target, 0, black, 0);
            try l.rec(0x0103, &.{id(draw)});
            try l.rec(0x0104, &.{ 0, id(set), 0 });
            try l.rec(0x0106, &.{ id(indices), 16, 0, 0 });
            try l.rec(d.op, &.{ case.args, case.offset, 0 });
            try l.rec(0x0102, &.{});
            if (case.part) |p| try refused(x.f.submit(&l), 9, p) else try ran(x.f.submit(&l));
        }
    }
    var outside = try List.init();
    defer outside.deinit();
    try outside.rec(0x010B, &.{ id(small), 0, 0 });
    try refused(x.f.submit(&outside), 9, "a render record outside a pass");
}

fn ran(a: gpu.Answer) !void {
    var x = a;
    defer x.deinit(gpa);
    try expectStatus(200, &x);
}

test "render: a Target surface has one mode, is no kernel resource and takes the canvas size" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const s = x.f.s;
    const wait = try s.submit(133, 0, "board\tmark", "", 1);
    try std.testing.expect(s.take(wait) == null);
    s.surfaceReady("board", .none, 8, 4);
    var t = s.wait(wait);
    defer t.deinit(gpa);
    try expectStatus(200, &t);
    try std.testing.expectEqualStrings("8\t4\trgba8unorm", t.text);
    var again = call(s, 133, 0, "board\tmark", "", 0);
    defer again.deinit(gpa);
    try std.testing.expectEqual(t.num, again.num);
    try refused(call(s, 128, 0, "board", "", 0), 9, "\"board\" is a Target surface");
    s.surfaceReady("pic", .none, 4, 4);
    _ = try made(call(s, 128, 0, "pic", "", 0));
    try refused(call(s, 133, 0, "pic\tmark", "", 0), 9, "\"pic\" is a Storage surface");

    var p = try x.f.pipeline(paint, "main\n64\n0 s 0\n");
    var buf: [64]u8 = undefined;
    try refused(call(s, 125, p, try std.fmt.bufPrint(&buf, "{d}\t32", .{t.num}), "", 0), 9, "a Target surface is not a kernel resource");
    var k = try List.init();
    defer k.deinit();
    try k.rec(0x0203, &.{ id(p), 32, 1, id(t.num) });
    try refused(x.f.submit(&k), 9, "command 0: binding 0: a Target surface is not a kernel resource");
    p = 0;

    // A red clear: the screen shows it with no `frame!`, at the old size and at a new one.
    for ([_]u32{ 8, 16 }) |w| {
        s.surfaceResized("board", w, 4);
        var l = try List.init();
        defer l.deinit();
        try x.pass(&l, t.num, 0, .{ one, 0, 0, one }, 0);
        try l.rec(0x0102, &.{});
        var sent = x.f.submit(&l);
        defer sent.deinit(gpa);
        try expectStatus(200, &sent);
        var scr = try s.screen("board");
        defer scr.deinit(gpa);
        try expectStatus(200, &scr);
        try std.testing.expectEqual(@as(usize, w * 4 * 4), scr.body.len);
        try std.testing.expectEqualSlices(u8, &.{ 0, 0, 255, 255 }, scr.body[scr.body.len - 4 ..]);
    }
}

/// A `Target` surface with a window that counts, and frame lists that draw it.
const Shown = struct {
    x: Scene,
    fake: *gpu.FakeSurface,
    id: u64,
    frame: u64 = 0,

    fn init(fake: *gpu.FakeSurface) !?Shown {
        var x = try Scene.init() orelse return null;
        errdefer x.f.s.stop();
        x.f.s.surfaceReady("board", .{ .fake = fake }, 8, 4);
        return .{ .x = x, .fake = fake, .id = try made(call(x.f.s, 133, 0, "board\tmark", "", 0)) };
    }
    /// A list with `passes` passes onto the surface.
    fn list(w: *Shown, passes: u32) !List {
        var l = try List.init();
        errdefer l.deinit();
        for (0..passes) |_| {
            try w.x.pass(&l, w.id, 0, black, 0);
            try l.rec(0x0102, &.{});
        }
        return l;
    }
    fn send(w: *Shown, l: *List) !void {
        w.frame += 1;
        try w.x.f.s.frameList(l.b.items, w.frame, false);
        w.x.f.s.sync();
    }
    fn draw(w: *Shown, passes: u32) !void {
        var l = try w.list(passes);
        defer l.deinit();
        try w.send(&l);
    }
    fn counts(w: *Shown, gets: u32, presents: u32, configures: u32) !void {
        try std.testing.expectEqual([3]u32{ gets, presents, configures }, [3]u32{ w.fake.gets, w.fake.presents, w.fake.configures });
    }
};

test "the work of a frame list: its thread and its time without the wait for the window" {
    var fake: gpu.FakeSurface = .{ .get_ms = 300 };
    var w = try Shown.init(&fake) orelse return error.SkipZigTest;
    const s = w.x.f.s;
    defer s.stop();
    try std.testing.expectEqual(0, s.list_work.thread.load(.monotonic));
    try w.draw(1);
    const thread = s.list_work.thread.load(.monotonic);
    try std.testing.expect((thread != 0) == (@import("builtin").os.tag == .linux));
    const ns = s.list_work.ns.load(.monotonic);
    try std.testing.expect(ns > 0 and ns < 300 * std.time.ns_per_ms);
}

test "a frame list presents: once for each list that draws the surface, also with frame!" {
    var fake: gpu.FakeSurface = .{};
    var w = try Shown.init(&fake) orelse return error.SkipZigTest;
    const s = w.x.f.s;
    defer s.stop();
    try w.counts(0, 0, 1);
    try w.draw(1);
    try w.counts(1, 1, 1);
    try w.draw(2);
    try w.counts(2, 2, 1);
    // A list that draws something else keeps the picture.
    var other = try List.init();
    defer other.deinit();
    try w.x.pass(&other, w.x.target, 0, black, 0);
    try other.rec(0x0102, &.{});
    try w.send(&other);
    try w.counts(2, 2, 1);
    // `frame!` has nothing new to show.
    try ran(call(s, 130, w.id, "", "", 0));
    try w.counts(2, 2, 1);
    // The list of a task leaves the present to `frame!`.
    var task = try w.list(1);
    defer task.deinit();
    try ran(w.x.f.submit(&task));
    try w.send(&other);
    try w.counts(2, 2, 1);
    try ran(call(s, 130, w.id, "", "", 0));
    try w.counts(3, 3, 1);
}

test "a frame list presents: not a list that is refused or fails, and the next one" {
    var fake: gpu.FakeSurface = .{};
    var w = try Shown.init(&fake) orelse return error.SkipZigTest;
    const s = w.x.f.s;
    defer s.stop();
    try w.draw(1);
    try w.counts(1, 1, 1);
    // The check refuses the first: no such pipeline. Only the GPU library refuses the second: a
    // kernel that writes a uniform buffer.
    const uniform = try made(call(s, 123, 16, "2\tapp", "", 0));
    for ([_][2]u64{ .{ 99999, w.x.f.buf }, .{ w.x.f.double, uniform } }) |x| {
        var bad = try w.list(1);
        defer bad.deinit();
        try bad.dispatch(x[0], 4, x[1]);
        try w.send(&bad);
        try w.counts(1, 1, 1);
    }
    try w.draw(1);
    try w.counts(2, 2, 1);
}

test "a frame list presents: a surface that is outdated, lost, late, resized or gone" {
    var fake: gpu.FakeSurface = .{ .script = &.{ .outdated, .ok, .lost, .ok, .timeout, .ok } };
    var w = try Shown.init(&fake) orelse return error.SkipZigTest;
    const s = w.x.f.s;
    defer s.stop();
    // Outdated and lost: configured again, and the next frame shows.
    try w.draw(1);
    try w.counts(1, 0, 2);
    try w.draw(1);
    try w.counts(2, 1, 2);
    try w.draw(1);
    try w.counts(3, 1, 3);
    try w.draw(1);
    try w.counts(4, 2, 3);
    // A timeout: no picture, and no new configuration.
    try w.draw(1);
    try w.counts(5, 2, 3);
    try w.draw(1);
    try w.counts(6, 3, 3);
    s.surfaceResized("board", 16, 8);
    try w.draw(1);
    try w.counts(7, 4, 4);
    try std.testing.expectEqual([2]u32{ 16, 8 }, fake.size);
    // The system took the window: a list of an old turn gets nothing.
    var late = try w.list(1);
    defer late.deinit();
    s.surfaceGone("board");
    try w.send(&late);
    try w.counts(7, 4, 4);
}

/// The answer of `ticket`, which the jobs queued before now must give.
fn answered(s: *gpu.Service, ticket: u64) !gpu.Answer {
    s.sync();
    return s.take(ticket) orelse error.NoAnswer;
}

/// `Shown` whose window the system took.
fn away(fake: *gpu.FakeSurface) !?Shown {
    var w = try Shown.init(fake) orelse return null;
    try w.draw(1);
    try w.counts(1, 1, 1);
    w.x.f.s.surfaceReady("board", .none, 0, 0);
    w.x.f.s.sync();
    return w;
}

test "a window that goes and comes back: the surface keeps its handle, size and picture" {
    var fake: gpu.FakeSurface = .{};
    var w = try away(&fake) orelse return error.SkipZigTest;
    const s = w.x.f.s;
    defer s.stop();
    // A list of a turn in work draws, and nothing shows. Gone twice is gone, and keeps the size.
    try w.draw(1);
    const size = try s.submit(129, w.id, "8\t4", "", 0);
    s.surfaceReady("board", .none, 0, 0);
    s.sync();
    try std.testing.expect(s.take(size) == null);
    try w.draw(1);
    try w.counts(1, 1, 1);
    // Another window, also the same one of the host: the picture shows with no new list.
    var next: gpu.FakeSurface = .{};
    s.surfaceReady("board", .{ .fake = &next }, 8, 4);
    s.sync();
    try w.counts(1, 1, 1);
    w.fake = &next;
    try w.counts(1, 1, 1);
    try std.testing.expectEqual([2]u32{ 8, 4 }, next.size);
    try w.draw(1);
    try w.counts(2, 2, 1);
    try std.testing.expectEqual(w.id, try made(call(s, 133, 0, "board\tmark", "", 0)));
    // The same window again changes nothing.
    s.surfaceReady("board", .{ .fake = &next }, 8, 4);
    s.sync();
    try w.counts(2, 2, 1);
}

test "the lists that wait for the GPU thread are counted, and all go also while the window is away" {
    var fake: gpu.FakeSurface = .{};
    var w = try Shown.init(&fake) orelse return error.SkipZigTest;
    const s = w.x.f.s;
    defer s.stop();
    try w.draw(1);
    try std.testing.expectEqual(0, s.listsWaiting());
    s.testCloseLatch();
    var l = try w.list(1);
    defer l.deinit();
    for (1..3) |n| {
        try s.frameList(l.b.items, n, false);
        try std.testing.expectEqual(n, s.listsWaiting());
    }
    // Other work is not a list.
    s.surfaceReady("board", .none, 0, 0);
    try std.testing.expectEqual(2, s.listsWaiting());
    s.testOpenLatch();
    s.sync();
    try std.testing.expectEqual(0, s.listsWaiting());
    try s.frameList(l.b.items, 3, false);
    s.sync();
    try std.testing.expectEqual(0, s.listsWaiting());
    s.surfaceReady("board", .{ .fake = &fake }, 8, 4);
    s.sync();
    try std.testing.expectEqual(0, s.listsWaiting());
}

test "a window that comes back with another size: the surface and its follow! textures have it" {
    var fake: gpu.FakeSurface = .{};
    var w = try Shown.init(&fake) orelse return error.SkipZigTest;
    const s = w.x.f.s;
    defer s.stop();
    var buf: [64]u8 = undefined;
    const depth = try made(call(s, 131, 4, try std.fmt.bufPrint(&buf, "Depth32\t4\t1\tsurface {d}\tD2\t1\t1\t1\t0\t{d} 1", .{ w.id, w.id }), "", 0));
    const wait = try s.submit(129, w.id, "8\t4", "", 0);
    s.surfaceReady("board", .none, 0, 0);
    s.surfaceReady("board", .{ .fake = &fake }, 4, 8);
    var a = try answered(s, wait);
    defer a.deinit(gpa);
    try expectStatus(200, &a);
    try std.testing.expectEqualStrings("4\t8", a.text[0..3]);
    try std.testing.expectEqual([2]u32{ 4, 8 }, fake.size);
    // The present of the last picture.
    try w.counts(1, 1, 2);
    var l = try List.init();
    defer l.deinit();
    try w.x.pass(&l, w.id, 0, black, depth);
    try l.rec(0x0102, &.{});
    try w.send(&l);
    try w.counts(2, 2, 2);
}

test "a window that is away: frame! waits for the next one, and ends with the element or the device" {
    for ([_]enum { back, gone, lost, canceled }{ .back, .gone, .lost, .canceled }) |how| {
        var fake: gpu.FakeSurface = .{};
        var w = try away(&fake) orelse return error.SkipZigTest;
        const s = w.x.f.s;
        defer s.stop();
        const wait = try s.submit(130, w.id, "", "", 0);
        s.sync();
        try std.testing.expect(s.take(wait) == null);
        if (how == .lost) s.testLose();
        switch (how) {
            .back, .lost => s.surfaceReady("board", .{ .fake = &fake }, 8, 4),
            .gone => s.surfaceGone("board"),
            .canceled => s.cancel(wait),
        }
        var a = try answered(s, wait);
        defer a.deinit(gpa);
        try expectStatus(switch (how) {
            .back => 200,
            .gone => 9,
            .lost => 11,
            .canceled => 2,
        }, &a);
        try w.counts(if (how == .back) 2 else 1, if (how == .back) 2 else 1, if (how == .back) 2 else 1);
    }
}

test "a window that is away before the first target!: the app waits for it" {
    const x = try Scene.init() orelse return error.SkipZigTest;
    const s = x.f.s;
    defer s.stop();
    var fake: gpu.FakeSurface = .{};
    s.surfaceReady("board", .{ .fake = &fake }, 8, 4);
    s.surfaceReady("board", .none, 0, 0);
    const wait = try s.submit(133, 0, "board\tmark", "", 0);
    s.sync();
    try std.testing.expect(s.take(wait) == null);
    s.surfaceReady("board", .{ .fake = &fake }, 6, 4);
    _ = try made(try answered(s, wait));
    try std.testing.expectEqual([2]u32{ 6, 4 }, fake.size);
}

test "the numbers of handles follow the requests: a surface and a pipeline that are ready late" {
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend() });
    defer s.stop();
    (try open(s)) orelse return error.SkipZigTest;
    const surface = try s.submit(133, 0, "board\tmark", "", 0);
    const pipeline = try s.submit(121, 1, slow_kernel, "main\n64\n0 rw 4\n", 0);
    var b = call(s, 123, 16, "1\tapp", "", 0);
    defer b.deinit(gpa);
    try expectStatus(200, &b);
    s.surfaceReady("board", .none, 8, 4);
    var x = s.wait(surface);
    defer x.deinit(gpa);
    try expectStatus(200, &x);
    var p = s.wait(pipeline);
    defer p.deinit(gpa);
    try expectStatus(200, &p);
    try std.testing.expectEqual([3]u64{ 1, 2, 3 }, [3]u64{ x.num, p.num, b.num });
}

// ------------------------------------------------------------------ passes, shapes and textures of a game

const KEEP_COLOR = 1;
const KEEP_DEPTH = 2;
const DROP_COLOR = 4;
const DROP_DEPTH = 8;

const red_word = 0xFF0000FF;
const blue_word = 0xFFFF0000;
const black_pixel = 0xFF000000;

/// A triangle over the whole target, `color` in linear values, at depth `z`.
fn filler(comptime color: []const u8, comptime z: []const u8) []const u8 {
    return "@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4<f32> {\n" ++
        "  return vec4<f32>(f32((i << 1u) & 2u) * 2.0 - 1.0, f32(i & 2u) * 2.0 - 1.0, " ++ z ++ ", 1.0);\n}\n" ++
        "@fragment fn fs() -> @location(0) vec4<f32> { return vec4<f32>(" ++ color ++ "); }\n";
}

/// `rest`: the lines after the depth line, one each.
fn fullShape(comptime depth: []const u8, comptime rest: []const u8) []const u8 {
    return "vertex\tvs\nfragment\tfs\ntopology\tTriangles\ncull\tNone\ndepth\t" ++ depth ++ "\n" ++ rest;
}

fn capable(s: *gpu.Service, comptime name: []const u8) !bool {
    var a = call(s, 137, 0, "", "", 0);
    defer a.deinit(gpa);
    try expectStatus(200, &a);
    if (std.mem.indexOf(u8, a.text, "\n" ++ name ++ " 1\n") != null) return true;
    try std.testing.expect(std.mem.indexOf(u8, a.text, "\n" ++ name ++ " 0\n") != null);
    return false;
}

test "pass: a resolve of 4 samples, and color and depth kept and dropped apart" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const many = try made(call(x.f.s, 131, 4 << 32 | 4, "Rgba8\t4\t1\tapp\tD2\t1\t1\t4\t0", "", 0));
    const depth = try made(call(x.f.s, 131, 4 << 32 | 4, "Depth32\t4\t1\tapp\tD2\t1\t1\t4\t0", "", 0));
    const Shape = struct {
        fn f(comptime z: []const u8) []const u8 {
            return fullShape(z, "samples\t4\ntarget\tRgba8\tReplace");
        }
    };
    const near_red = try x.pipeline(filler("1.0, 0.0, 0.0, 1.0", "0.2"), Shape.f("Less\t1"));
    const far_blue = try x.pipeline(filler("0.0, 0.0, 1.0, 1.0", "0.8"), Shape.f("Less\t1"));
    const Case = struct { first: u32 = 0, second: u32, draw: bool = true, want: u32 };
    for ([_]Case{
        // The kept depth hides the far triangle; the color is the clear color or the kept one.
        .{ .second = KEEP_DEPTH, .want = black_pixel },
        .{ .second = KEEP_COLOR | KEEP_DEPTH, .want = red_word },
        // A depth that is cleared does not hide it.
        .{ .second = KEEP_COLOR, .want = blue_word },
        .{ .second = 0, .want = blue_word },
        // Dropped contents are zeros for the next pass that keeps them.
        .{ .first = DROP_COLOR, .second = KEEP_COLOR, .draw = false, .want = 0 },
        .{ .first = DROP_DEPTH, .second = KEEP_COLOR, .draw = false, .want = red_word },
    }) |case| {
        var l = try List.init();
        defer l.deinit();
        try x.fill(&l, .{ .color = many, .flags = case.first, .depth = depth }, &.{near_red});
        try x.fill(&l, .{ .color = many, .resolve = x.target, .flags = case.second, .depth = depth }, if (case.draw) &.{far_blue} else &.{});
        std.testing.expectEqual([_]u32{case.want}, try x.shot(&l, 1, .{5})) catch |e| {
            std.debug.print("[gpu-zig-test] flags {d} then {d}\n", .{ case.first, case.second });
            return e;
        };
    }
}

test "pass: a transient color and depth are drawn and resolved, and cannot be kept" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const many = try made(call(x.f.s, 131, 4 << 32 | 4, "Rgba8\t36\t1\tapp\tD2\t1\t1\t4\t0", "", 0));
    const depth = try made(call(x.f.s, 131, 4 << 32 | 4, "Depth32\t36\t1\tapp\tD2\t1\t1\t4\t0", "", 0));
    const shape = comptime fullShape("Less\t1", "samples\t4\ntarget\tRgba8\tReplace");
    const near_red = try x.pipeline(filler("1.0, 0.0, 0.0, 1.0", "0.2"), shape);
    const far_blue = try x.pipeline(filler("0.0, 0.0, 1.0, 1.0", "0.8"), shape);
    {
        var l = try List.init();
        defer l.deinit();
        try x.fill(&l, .{ .color = many, .resolve = x.target, .flags = DROP_COLOR | DROP_DEPTH, .depth = depth }, &.{ near_red, far_blue });
        try std.testing.expectEqual([_]u32{red_word}, try x.shot(&l, 1, .{5}));
    }
    for ([_]u32{ DROP_COLOR, DROP_DEPTH, DROP_COLOR | DROP_DEPTH | KEEP_COLOR, DROP_COLOR | DROP_DEPTH | KEEP_DEPTH }) |flags| {
        var l = try List.init();
        defer l.deinit();
        try x.fill(&l, .{ .color = many, .resolve = x.target, .flags = flags, .depth = depth }, &.{near_red});
        var a = x.f.submit(&l);
        defer a.deinit(gpa);
        try std.testing.expect(a.status != 200);
    }
    // The memory of a transient texture is only for passes.
    var read = call(x.f.s, 131, 4 << 32 | 4, "Rgba8\t37\t1\tapp\tD2\t1\t1\t1\t0", "", 0);
    defer read.deinit(gpa);
    try std.testing.expect(read.status != 200);
}

test "pass: depth only with a bias, then a comparison sampler reads it" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const map = try made(call(x.f.s, 131, 4 << 32 | 4, "Depth32\t5\t1\tapp\tD2\t1\t1\t1\t0", "", 0));
    const shape = struct {
        fn f(comptime bias: []const u8) []const u8 {
            return "vertex\tvs\nfragment\t\ntopology\tTriangles\ncull\tNone\ndepth\tAlways\t1\nbias\t" ++ bias;
        }
    }.f;
    const caster = filler("0.0", "0.5");
    const compare = try made(call(x.f.s, 132, 0, "Nearest\tClamp\tClamp\tClamp\tLess\t1\t0\t32\tmark", "", 0));
    const look = try x.pipeline(
        \\@group(0) @binding(0) var map : texture_depth_2d;
        \\@group(0) @binding(1) var smp : sampler_comparison;
        \\@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4<f32> { return vec4<f32>(f32((i << 1u) & 2u) * 2.0 - 1.0, f32(i & 2u) * 2.0 - 1.0, 0.0, 1.0); }
        \\@fragment fn fs() -> @location(0) vec4<f32> { return vec4<f32>(textureSampleCompareLevel(map, smp, vec2<f32>(0.5, 0.5), 0.6), 0.0, 0.0, 1.0); }
    , fullShape("NoDepth", "target\tRgba8\tReplace\ngroup\nslot\t0\tFragment\tTextureDepth\nslot\t1\tFragment\tCompareSampler"));
    const set = try made(x.group(look, "0", "Tex\t{d}\nSamp\t{d}", .{ map, compare }));
    try refused(x.group(look, "0", "Tex\t{d}\nSamp\t{d}", .{ x.target, compare }), 9, "entry 0: Rgba8 is not a depth texture");
    // 0.6 is less than the stored depth only when the bias moved 0.5 far enough: 2^22 units of
    // 2^-24 at this depth are 0.25.
    for ([_]struct { u64, u32 }{ .{ try x.pipeline(caster, shape("0\t0")), black_pixel }, .{ try x.pipeline(caster, shape("4194304\t0")), red_word } }) |case| {
        var l = try List.init();
        defer l.deinit();
        try x.fill(&l, .{ .depth = map }, &.{case[0]});
        try x.passOf(&l, .{ .color = x.target });
        try l.rec(0x0103, &.{id(look)});
        try l.rec(0x0104, &.{ 0, id(set), 0 });
        try l.rec(0x0107, &.{ 3, 1, 0, 0 });
        try l.rec(0x0102, &.{});
        try std.testing.expectEqual([_]u32{case[1]}, try x.shot(&l, 1, .{5}));
    }
}

test "pass: a fragment entry with no color target cuts holes in the depth" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const map = try made(call(x.f.s, 131, 4 << 32 | 4, "Depth32\t5\t1\tapp\tD2\t1\t1\t1\t0", "", 0));
    const cutout = try x.pipeline(
        \\@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4<f32> { return vec4<f32>(f32((i << 1u) & 2u) * 2.0 - 1.0, f32(i & 2u) * 2.0 - 1.0, 0.0, 1.0); }
        \\@fragment fn fs(@builtin(position) p : vec4<f32>) { if (p.x < 2.0) { discard; } }
    , "vertex\tvs\nfragment\tfs\ntopology\tTriangles\ncull\tNone\ndepth\tLess\t1");
    const look = try x.pipeline(
        \\@group(0) @binding(0) var map : texture_depth_2d;
        \\@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4<f32> { return vec4<f32>(f32((i << 1u) & 2u) * 2.0 - 1.0, f32(i & 2u) * 2.0 - 1.0, 0.0, 1.0); }
        \\@fragment fn fs(@builtin(position) p : vec4<f32>) -> @location(0) vec4<f32> { return vec4<f32>(textureLoad(map, vec2<u32>(p.xy), 0), 0.0, 0.0, 1.0); }
    , fullShape("NoDepth", "target\tRgba8\tReplace\ngroup\nslot\t0\tFragment\tTextureDepth"));
    const set = try made(x.group(look, "0", "Tex\t{d}", .{map}));
    var l = try List.init();
    defer l.deinit();
    try x.fill(&l, .{ .depth = map }, &.{cutout});
    try x.passOf(&l, .{ .color = x.target });
    try l.rec(0x0103, &.{id(look)});
    try l.rec(0x0104, &.{ 0, id(set), 0 });
    try l.rec(0x0107, &.{ 3, 1, 0, 0 });
    try l.rec(0x0102, &.{});
    // The pass cleared the depth to 1, and the draw wrote 0 where the fragment stayed.
    try std.testing.expectEqual([_]u32{ red_word, red_word, black_pixel, black_pixel }, try x.shot(&l, 4, .{ 4, 5, 6, 7 }));
}

test "render: a vertex buffer of stride 0 gives each vertex and each instance its first item" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    // Instance `i` draws column `i` in the color of the buffer.
    const wgsl =
        \\struct O { @builtin(position) p : vec4<f32>, @location(0) @interpolate(flat) c : vec4<f32> };
        \\@vertex fn vs(@builtin(vertex_index) v : u32, @builtin(instance_index) i : u32, @location(0) c : vec4<f32>) -> O {
        \\  return O(vec4<f32>((f32(i) + f32(v & 1u)) * 0.5 - 1.0, f32(v >> 1u) * 2.0 - 1.0, 0.0, 1.0), c);
        \\}
        \\@fragment fn fs(o : O) -> @location(0) vec4<f32> { return o.c; }
    ;
    const colors = try x.upload("4", &.{ red_word, blue_word });
    inline for (.{ "PerInstance", "PerVertex" }) |step| {
        const p = try x.pipeline(wgsl, "vertex\tvs\nfragment\tfs\ntopology\tTriangleStrip\ncull\tNone\ndepth\tNoDepth\nbuffer\t0\t" ++ step ++ "\t0:U8x4Norm:0\ntarget\tRgba8\tReplace");
        var l = try List.init();
        defer l.deinit();
        try x.passOf(&l, .{ .color = x.target });
        try l.rec(0x0103, &.{id(p)});
        try l.rec(0x0105, &.{ 0, id(colors), 0, 0 });
        try l.rec(0x0107, &.{ 4, 3, 0, 0 });
        try l.rec(0x0102, &.{});
        try std.testing.expectEqual([_]u32{ red_word, red_word, red_word, black_pixel }, try x.shot(&l, 4, .{ 4, 5, 6, 7 }));
    }
}

test "pass: what no device can run is a bad record, another size skips the pass" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const s = x.f.s;
    const size = 4 << 32 | 4;
    const many = try made(call(s, 131, size, "Rgba8\t4\t1\tapp\tD2\t1\t1\t4\t0", "", 0));
    const half = try x.texture("Rgba16Float\t4\t1\tapp", 4);
    const big = try x.texture("Rgba8\t4\t1\tapp", 8);
    const depth = try x.texture("Depth32\t4\t1\tapp", 4);
    const sampled = try x.texture("Depth32\t1\t1\tapp", 4);
    const Case = struct { p: Scene.Pass, part: ?[]const u8 };
    for ([_]Case{
        .{ .p = .{}, .part = "a pass with no color and no depth" },
        .{ .p = .{ .resolve = x.target, .depth = depth }, .part = "a resolve target with no color" },
        .{ .p = .{ .color = x.target, .flags = 16 }, .part = "unknown flags" },
        .{ .p = .{ .color = x.target, .flags = 15 }, .part = null },
        .{ .p = .{ .color = half, .resolve = half }, .part = "a resolve of a target with one sample" },
        .{ .p = .{ .color = many, .resolve = many }, .part = "has 4 samples" },
        .{ .p = .{ .color = many, .resolve = half }, .part = "a resolve of Rgba8 into Rgba16Float" },
        .{ .p = .{ .color = many, .resolve = 99999 }, .part = "resolve target 99999" },
        .{ .p = .{ .color = many, .depth = depth }, .part = "a depth texture with 1 samples for a target with 4" },
        .{ .p = .{ .color = depth }, .part = "not a Target surface or texture" },
        .{ .p = .{ .depth = sampled }, .part = "not a live depth texture with Target usage" },
        .{ .p = .{ .depth = x.target }, .part = "not a live depth texture" },
        .{ .p = .{ .color = many, .resolve = big }, .part = "a 8x8 resolve target for a 4x4 target" },
    }) |case| {
        var l = try List.init();
        defer l.deinit();
        try l.rec(0x0401, &.{0});
        try x.fill(&l, case.p, &.{});
        if (case.part) |p| {
            var a = x.f.submit(&l);
            try std.testing.expect(std.mem.startsWith(u8, a.text, "command 1: "));
            refused(a, 9, p) catch |e| {
                a.status = 0;
                return e;
            };
        } else try ran(x.f.submit(&l));
    }
}

test "pass: a target with levels and layers is drawn in level 0 of layer 0" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const deep = try made(call(x.f.s, 131, 4 << 32 | 4, "Rgba8\t21\t3\tapp\tD2Array\t2\t1\t1\t0", "", 0));
    const p = try x.pipeline(filler("1.0, 0.0, 0.0, 1.0", "0.0"), fullShape("NoDepth", "target\tRgba8\tReplace"));
    var l = try List.init();
    defer l.deinit();
    try x.fill(&l, .{ .color = deep }, &.{p});
    try ran(x.f.submit(&l));
}

/// Reads texel (0, 0) of levels 0 and 1 of layers 0 to 2 of an array.
const array_reader =
    \\@group(0) @binding(0) var t : texture_2d_array<f32>;
    \\@group(0) @binding(1) var<storage, read_write> out : array<u32>;
    \\@compute @workgroup_size(16) fn main(@builtin(global_invocation_id) id : vec3<u32>) {
    \\  if (id.x < 6u) { out[id.x] = pack4x8unorm(textureLoad(t, vec2<u32>(0u, 0u), id.x % 3u, id.x / 3u)); }
    \\}
;

fn layersOf(x: *Scene, reader: u64, texture: u64) ![6]u32 {
    var l = try List.init();
    defer l.deinit();
    try l.rec(0x0203, &.{ id(reader), 16, 2, id(texture), id(x.out) });
    try l.read(x.out, 0, 24, 1);
    var a = x.f.submit(&l);
    defer a.deinit(gpa);
    try expectStatus(200, &a);
    var out: [8]Read = undefined;
    const r = try readsOf(a.body, &out);
    var got: [6]u32 = undefined;
    for (&got, 0..) |*g, i| g.* = u32At(r[0].data, i);
    return got;
}

test "WriteTexture: one level of one layer, with the staging ring, through the queue, and its limits" {
    for ([_]bool{ false, true }) |no_ring| {
        var x = try Scene.initWith(no_ring) orelse return error.SkipZigTest;
        defer x.f.s.stop();
        const pages = try made(call(x.f.s, 131, 4 << 32 | 4, "Rgba8\t17\t2\tapp\tD2Array\t3\t1\t1\t0", "", 0));
        const reader = try x.f.pipeline(array_reader, "main\n16\n0 s 0\n1 rw 4\n");
        const write = struct {
            fn f(l: *List, t: u64, at: u32, level: u32, layer: u32, texel: u32) !void {
                try l.rec(0x0202, &.{ id(t), at, 0, 1, 1, 4, 4, level, layer, texel });
            }
        }.f;
        var l = try List.init();
        defer l.deinit();
        // The first goes straight to the texture when there is no ring; the pass makes the others
        // go through the upload buffer.
        try write(&l, pages, 0, 1, 2, 0x11111111);
        try x.fill(&l, .{ .color = x.target }, &.{});
        try write(&l, pages, 0, 0, 1, 0x22222222);
        try write(&l, pages, 0, 1, 0, 0x33333333);
        try ran(x.f.submit(&l));
        try std.testing.expectEqual([6]u32{ 0, 0x22222222, 0, 0x33333333, 0, 0x11111111 }, try layersOf(&x, reader, pages));
        for ([_]struct { at: u32 = 0, level: u32 = 0, layer: u32 = 0, part: ?[]const u8 }{
            .{ .level = 2, .part = "level 2 and layer 0 of a texture with 2 levels and 3 layers" },
            .{ .layer = 3, .part = "level 0 and layer 3" },
            .{ .at = 2, .level = 1, .part = "write 2,0 1x1 of a 2x2 level" },
            .{ .at = 1, .level = 1, .part = null },
        }) |case| {
            var bad = try List.init();
            defer bad.deinit();
            try write(&bad, pages, case.at, case.level, case.layer, 0);
            if (case.part) |p| try refused(x.f.submit(&bad), 9, p) else try ran(x.f.submit(&bad));
        }
    }
}

test "compressed formats: made from blocks, written by blocks, and status 3 without the feature" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    // Blocks of one color, opaque red or blue.
    const Case = struct { cap: []const u8, name: []const u8, red: [4]u32, blue: [4]u32, texels: [2]u32 };
    const has = [_]bool{ try capable(x.f.s, "bc"), try capable(x.f.s, "astc"), try capable(x.f.s, "astc") };
    const cases = [_]Case{
        .{ .cap = "bc", .name = "Bc7", .red = bc7(127, 0), .blue = bc7(0, 127), .texels = .{ 0xFF0101FF, 0xFFFF0101 } },
        .{ .cap = "astc", .name = "Astc4x4", .red = .{ 0xFFFFFDFC, 0xFFFFFFFF, 0x0000FFFF, 0xFFFF0000 }, .blue = .{ 0xFFFFFDFC, 0xFFFFFFFF, 0x00000000, 0xFFFFFFFF }, .texels = .{ red_word, blue_word } },
        // Red 200, then green 100, in blocks without distances to the base.
        .{ .cap = "astc", .name = "EacRg11", .red = .{ 0x49920DC8, 0x24499224, 0x49920D00, 0x24499224 }, .blue = .{ 0x49920D00, 0x24499224, 0x49920D64, 0x24499224 }, .texels = .{ 0xFF0000C8, 0xFF006400 } },
    };
    for (cases, has) |c, there| {
        var text: [64]u8 = undefined;
        const spec = try std.fmt.bufPrint(&text, "{s}\t17\t1\tapp\tD2\t1\t1\t1\t0", .{c.name});
        const size: u64 = 8 << 32 | 4;
        const blocks = c.red ++ c.red;
        if (!there) {
            std.debug.print("[gpu-zig-test] no {s} here\n", .{c.cap});
            try refused(call(x.f.s, 131, size, spec, std.mem.sliceAsBytes(&blocks), 0), 3, c.name);
            continue;
        }
        const tex = try made(call(x.f.s, 131, size, spec, std.mem.sliceAsBytes(&blocks), 0));
        try refused(call(x.f.s, 131, size, spec, std.mem.sliceAsBytes(&c.red), 0), 9, "16 bytes for a");
        // Every second texel of a row. (A kernel reads zeros from BC7 on SwiftShader.)
        const look = try x.pipeline(
            \\@group(0) @binding(0) var t : texture_2d<f32>;
            \\@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4<f32> { return vec4<f32>(f32((i << 1u) & 2u) * 2.0 - 1.0, f32(i & 2u) * 2.0 - 1.0, 0.0, 1.0); }
            \\@fragment fn fs(@builtin(position) p : vec4<f32>) -> @location(0) vec4<f32> { return textureLoad(t, vec2<u32>(u32(p.x) * 2u, 1u), 0); }
        , fullShape("NoDepth", "target\tRgba8\tReplace\ngroup\nslot\t0\tFragment\tTexture2d"));
        const set = try made(x.group(look, "0", "Tex\t{d}", .{tex}));
        var l = try List.init();
        defer l.deinit();
        try l.rec(0x0202, &(.{ id(tex), 4, 0, 4, 4, 16, 16, 0, 0 } ++ c.blue));
        try x.passOf(&l, .{ .color = x.target });
        try l.rec(0x0103, &.{id(look)});
        try l.rec(0x0104, &.{ 0, id(set), 0 });
        try l.rec(0x0107, &.{ 3, 1, 0, 0 });
        try l.rec(0x0102, &.{});
        try std.testing.expectEqual(c.texels, try x.shot(&l, 2, .{ 1, 2 }));
        for ([_][4]u32{ .{ 2, 0, 4, 4 }, .{ 0, 0, 2, 4 }, .{ 0, 0, 4, 2 } }) |rect| {
            var bad = try List.init();
            defer bad.deinit();
            try bad.rec(0x0202, &(.{id(tex)} ++ rect ++ .{ 16, 16, 0, 0 } ++ c.blue));
            try refused(x.f.submit(&bad), 9, "not in blocks of 4x4 texels");
        }
    }
}

/// A BC7 block of mode 6 (7 bits a channel and a shared low bit) with one color.
fn bc7(r: u32, b: u32) [4]u32 {
    var bits: u128 = 1 << 6;
    var at: u7 = 7;
    for ([_]u32{ r, r, 0, 0, b, b, 127, 127 }) |v| {
        bits |= @as(u128, v) << at;
        at += 7;
    }
    // Both low bits: 255 needs 1, and 0 then reads as 1.
    bits |= @as(u128, 3) << at;
    return @bitCast(bits);
}

test "render: the packed vertex formats, an empty bind group between two others, a batch of shapes" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const source =
        \\@group(0) @binding(0) var<uniform> a : vec4<f32>;
        \\@group(2) @binding(0) var<uniform> b : vec4<f32>;
        \\struct O { @builtin(position) p : vec4<f32>, @location(0) @interpolate(flat) c : vec4<f32> };
        \\@vertex fn vs(@location(0) p : vec4<f32>, @location(1) m : vec4<u32>, @location(2) n : vec2<u32>, @location(3) u : vec2<f32>, @location(4) s : vec2<f32>) -> O {
        \\  let ok = all(m == vec4<u32>(1u, 2u, 3u, 4u)) && all(n == vec2<u32>(300u, 5u)) && all(u == vec2<f32>(1.0, 0.0)) && all(s == vec2<f32>(-1.0, 1.0));
        \\  return O(vec4<f32>(p.xy, 0.0, 1.0), select(vec4<f32>(1.0), a + b, ok));
        \\}
        \\@fragment fn fs(i : O) -> @location(0) vec4<f32> { return i.c; }
    ;
    const shape = "vertex\tvs\nfragment\tfs\ntopology\tTriangleStrip\ncull\tNone\ndepth\tNoDepth\n" ++
        "buffer\t24\tPerVertex\t0:I16x4Norm:0,1:U8x4:8,2:U16x2:12,3:U16x2Norm:16,4:I16x2Norm:20\ntarget\tRgba8\tReplace\n" ++
        "group\nslot\t0\tVertex\tUniform\t16\ngroup\ngroup\nslot\t0\tVertex\tUniform\t16";
    var strip: [24]u32 = undefined;
    for ([_][2]u32{ .{ 0x8001, 0x8001 }, .{ 0x7FFF, 0x8001 }, .{ 0x8001, 0x7FFF }, .{ 0x7FFF, 0x7FFF } }, 0..) |p, i| {
        strip[i * 6 ..][0..6].* = .{ p[0] | p[1] << 16, 0x7FFF0000, 0x04030201, 5 << 16 | 300, 0x0000FFFF, 0x7FFF8001 };
    }
    const vertices = try x.upload("4", &strip);
    const reds = try x.upload("2", &floats(&.{ 1, 0, 0, 1 }));
    const blues = try x.upload("2", &floats(&.{ 0, 0, 1, 0 }));
    const p = try x.pipeline(source, shape);
    const first = try made(x.group(p, "0", "Buf\t{d}\t0\t0", .{reds}));
    const empty = try made(x.group(p, "1", "", .{}));
    const last = try made(x.group(p, "2", "Buf\t{d}\t0\t0", .{blues}));
    // With no group 1, and with the empty one.
    for ([_]?u64{ null, empty }) |middle| {
        var l = try List.init();
        defer l.deinit();
        try x.passOf(&l, .{ .color = x.target });
        try l.rec(0x0103, &.{id(p)});
        try l.rec(0x0104, &.{ 0, id(first), 0 });
        if (middle) |m| try l.rec(0x0104, &.{ 1, id(m), 0 });
        try l.rec(0x0104, &.{ 2, id(last), 0 });
        try l.rec(0x0105, &.{ 0, id(vertices), 0, 0 });
        try l.rec(0x0107, &.{ 4, 1, 0, 0 });
        try l.rec(0x0102, &.{});
        try std.testing.expectEqual([_]u32{ 0xFFFF00FF, 0xFFFF00FF }, try x.shot(&l, 2, .{ 0, 15 }));
    }

    // Equal shapes give one handle, and a handle has the place of its shape.
    var a = x.pipelines(3, &.{ .{ flat_wgsl, flat_plain }, .{ source, shape }, .{ flat_wgsl, flat_plain } });
    defer a.deinit(gpa);
    try expectStatus(200, &a);
    try std.testing.expectEqual(@as(usize, 12), a.body.len);
    try std.testing.expectEqual(id(p), u32At(a.body, 1));
    try std.testing.expect(u32At(a.body, 0) == u32At(a.body, 2) and u32At(a.body, 0) != u32At(a.body, 1));
    try refused(x.pipelines(2, &.{ .{ flat_wgsl, flat_plain }, .{ "fn vs( {", shape } }), 9, "");
    try refused(x.pipelines(3, &.{.{ flat_wgsl, flat_plain }}), 9, "1 shapes for a count of 3");
    try refused(call(x.f.s, 134, 1, "mark", "\x09\x00\x00\x00\x00\x00\x00\x00abc", 0), 9, "the shapes do not fit");
    var none = x.pipelines(0, &.{});
    defer none.deinit(gpa);
    try expectStatus(200, &none);
    try std.testing.expectEqual(@as(usize, 0), none.body.len);
}

test "render: Add over a kept picture and Premultiplied, into Rgba16Float and Rg11b10Float" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const formats = [_][]const u8{ "Rgba16Float", "Rg11b10Float" };
    const has = try capable(x.f.s, "rg11b10");
    inline for (formats, 0..) |format, i| {
        const shape = fullShape("NoDepth", "target\t" ++ format ++ "\tAdd");
        const over = fullShape("NoDepth", "target\t" ++ format ++ "\tPremultiplied");
        if (i == 1 and !has) {
            try refused(call(x.f.s, 131, 4 << 32 | 4, format ++ "\t5\t1\tapp\tD2\t1\t1\t1\t0", "", 0), 3, "cannot draw into this format");
            try refused(x.pipelines(1, &.{.{ filler("1.0, 0.0, 0.0, 1.0", "0.0"), shape }}), 3, "cannot draw into this format");
        } else {
            const target = try x.texture(format ++ "\t5\t1\tapp", 4);
            // 0.25 and 0.75 are exact in every format here.
            const add = try x.pipeline(filler("0.25, 0.75, 0.0, 1.0", "0.0"), shape);
            const pre = try x.pipeline(filler("0.25, 0.0, 0.5, 0.5", "0.0"), over);
            var l = try List.init();
            defer l.deinit();
            try x.fill(&l, .{ .color = target, .clear = .{ @bitCast(@as(f32, 0.5)), 0, 0, one } }, &.{});
            try x.fill(&l, .{ .color = target, .flags = KEEP_COLOR }, &.{add});
            // (0.75, 0.75, 0): over it with half of the alpha is (0.625, 0.375, 0.5).
            const sum = try x.shotOf(&l, target, 1, .{5});
            try std.testing.expectEqual([_]u32{0xFF00BFBF}, sum);
            var m = try List.init();
            defer m.deinit();
            try x.fill(&m, .{ .color = target, .flags = KEEP_COLOR }, &.{pre});
            try std.testing.expectEqual([_]u32{0xFF80609F}, try x.shotOf(&m, target, 1, .{5}));
        }
    }
}

test "render: an array slot takes an array of one layer" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const p = try x.pipeline("@group(0) @binding(0) var t : texture_2d_array<f32>;\n" ++ comptime filler("textureLoad(t, vec2<u32>(0u, 0u), 0, 0).rgb, 1.0", "0.0"), fullShape("NoDepth", "target\tRgba8\tReplace\ngroup\nslot\t0\tFragment\tTexture2dArray"));
    const texel = try made(call(x.f.s, 131, 1 << 32 | 1, "Rgba8\t1\t1\tapp\tD2Array\t1\t1\t1\t0", "\xFF\x00\x00\xFF", 0));
    const set = try made(x.group(p, "0", "Tex\t{d}", .{texel}));
    var l = try List.init();
    defer l.deinit();
    try x.passOf(&l, .{ .color = x.target });
    try l.rec(0x0103, &.{id(p)});
    try l.rec(0x0104, &.{ 0, id(set), 0 });
    try l.rec(0x0107, &.{ 3, 1, 0, 0 });
    try l.rec(0x0102, &.{});
    try std.testing.expectEqual([_]u32{red_word}, try x.shot(&l, 1, .{5}));
}

/// Two passes, a run of two dispatches that a write cuts, a mark, one more dispatch: 4 sections.
fn fourSections(x: *Scene, l: *List) !void {
    try l.rec(0x0402, &.{ 9, 5, 1 });
    for (0..2) |_| try x.fill(l, .{ .color = x.target }, &.{});
    const dispatch = [_]u32{ id(x.reader), 16, 2, id(x.target), id(x.out) };
    try l.rec(0x0203, &dispatch);
    try l.write(x.f.buf, 0, &.{1});
    try l.rec(0x0203, &dispatch);
    try l.rec(0x0401, &.{ 1, 'x' });
    try l.rec(0x0203, &dispatch);
    try l.read(x.out, 0, 4, 1);
}

test "TimeSections: one U64 for each section, after the reads, for a task, a sent list and a frame" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const want: u32 = if (try capable(x.f.s, "timestamps")) 32 else 0;
    var l = try List.init();
    defer l.deinit();
    try fourSections(&x, &l);
    var frame: gpu.Answer = .{ .status = 0 };
    var out: [8]Read = undefined;
    var sent = try x.f.s.submit(136, 1, "", l.b.items, 7);
    var t = x.f.s.wait(sent);
    defer t.deinit(gpa);
    sent = t.num;
    try x.f.s.frameList(l.b.items, 3, false);
    var answers = [_]gpu.Answer{ x.f.submit(&l), call(x.f.s, 138, sent, "", "", 7), frame };
    defer for (&answers) |*a| a.deinit(gpa);
    _ = try expectReads(x.f.s, &out, 2, &frame);
    answers[2] = frame;
    for (&answers) |*a| {
        const reads = try readsOf(a.body, &out);
        try std.testing.expectEqual(@as(usize, 2), reads.len);
        try std.testing.expectEqual(@as(u32, 1), reads[0].tag);
        try std.testing.expectEqual(@as(u32, 9), reads[1].tag);
        try std.testing.expectEqual(@as(u64, 0x1_0000_0005), reads[1].stamp);
        try std.testing.expectEqual(@as(u32, 200), reads[1].status);
        try std.testing.expectEqual(@as(usize, want), reads[1].data.len);
    }
}

test "TimeSections: the time belongs to its section, and no timestamps give no bytes" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const slow = try x.f.pipeline(slow_kernel, "main\n64\n0 rw 4\n");
    var l = try List.init();
    defer l.deinit();
    try l.rec(0x0402, &.{ 9, 0, 0 });
    try x.fill(&l, .{ .color = x.target }, &.{});
    try l.dispatch(slow, 4096, x.f.buf);
    try x.fill(&l, .{ .color = x.target }, &.{});
    var a = x.f.submit(&l);
    defer a.deinit(gpa);
    try expectStatus(200, &a);
    var out: [8]Read = undefined;
    const reads = try readsOf(a.body, &out);
    if (try capable(x.f.s, "timestamps")) {
        var ns: [3]u64 = undefined;
        for (&ns, 0..) |*n, i| n.* = std.mem.readInt(u64, reads[0].data[i * 8 ..][0..8], .little);
        try std.testing.expect(ns[1] > 0 and ns[1] > ns[0] and ns[1] > ns[2]);
    }

    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = backend(), .no_timestamps = true });
    defer s.stop();
    var only = try List.init();
    defer only.deinit();
    try only.rec(0x0402, &.{ 9, 5, 0 });
    var b = call(s, 136, 0, "", only.b.items, 0);
    defer b.deinit(gpa);
    try expectStatus(200, &b);
    const none = try readsOf(b.body, &out);
    try std.testing.expect(none.len == 1 and none[0].status == 200 and none[0].data.len == 0);
    // A list that does not run answers it too.
    try only.rec(0x0208, &.{ 99999, 0, 0, 4, 1, 0, 0 });
    try s.frameList(only.b.items, 1, false);
    var f: gpu.Answer = .{ .status = 0 };
    defer f.deinit(gpa);
    for (try expectReads(s, &out, 2, &f)) |r| try std.testing.expectEqual(@as(u32, 9), r.status);
}

/// A `libboink_times` that counts.
const Counted = struct {
    var ends: std.EnumArray(gpu.times_api.Part, u32) = .initFill(0);
    var adds: std.EnumArray(gpu.times_api.Part, u32) = .initFill(0);
    var passes: [2]gpu.times_api.Pass = @splat(.{});

    fn now() callconv(.c) u64 {
        return 7;
    }
    fn end(part: gpu.times_api.Part, start_ns: u64) callconv(.c) void {
        std.debug.assert(start_ns == 7);
        ends.getPtr(part).* += 1;
    }
    fn add(part: gpu.times_api.Part, _: u32, _: u64) callconv(.c) void {
        adds.getPtr(part).* += 1;
    }
    fn pass(index: u32, of: gpu.times_api.Pass) callconv(.c) void {
        passes[index] = of;
    }
    fn skipped() callconv(.c) void {}
    const api: gpu.times_api.Api = .{ .now = &now, .end = &end, .add = &add, .pass = &pass, .skipped = &skipped };
};

test "the report of times: the parts of a frame list and each of its passes, and no list of a task" {
    var fake: gpu.FakeSurface = .{};
    var w = try Shown.init(&fake) orelse return error.SkipZigTest;
    const s = w.x.f.s;
    defer s.stop();
    const timed = try capable(s, "timestamps");
    gpu.times_api.of_test = &Counted.api;
    defer gpu.times_api.of_test = null;
    var task = try w.list(1);
    defer task.deinit();
    try ran(w.x.f.submit(&task));
    try std.testing.expectEqual(0, Counted.ends.get(.encode));

    var l = try w.list(1);
    defer l.deinit();
    try w.x.pass(&l, w.x.target, 0, black, 0);
    try l.rec(0x0102, &.{});
    try l.write(w.x.f.buf, 0, &.{1});
    try l.read(w.x.f.buf, 0, 4, 1);
    try w.send(&l);
    var frame: gpu.Answer = .{ .status = 0 };
    defer frame.deinit(gpa);
    var out: [8]Read = undefined;
    _ = try expectReads(s, &out, 1, &frame);
    try std.testing.expect(s.list_work.ns.load(.monotonic) > 0);
    for ([_]gpu.times_api.Part{ .encode, .submit, .acquire, .present }) |part| try std.testing.expectEqual(1, Counted.ends.get(part));
    try std.testing.expect(Counted.ends.get(.write) > 0);
    try std.testing.expectEqual(@as(u32, if (timed) 2 else 0), Counted.adds.get(.pass));
    try std.testing.expectEqual(@as(u32, @intFromBool(timed)), Counted.adds.get(.gpu));
    try std.testing.expectEqual(gpu.times_api.Pass{ .width = 8, .height = 4, .has_color = true }, Counted.passes[0]);
    try std.testing.expect(Counted.passes[1].width != 0);
}

test "follow!: the size, the handle and a bind group stay right through a resize" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const s = x.f.s;
    s.surfaceReady("board", .none, 9, 4);
    const board = try made(call(s, 133, 0, "board\tmark", "", 0));
    const follow = struct {
        fn f(svc: *gpu.Service, sf: u64, comptime format: []const u8, comptime samples: []const u8, scale: []const u8) gpu.Answer {
            var buf: [96]u8 = undefined;
            const text = std.fmt.bufPrint(&buf, format ++ "\t5\t1\tsurface {d}\tD2\t1\t1\t" ++ samples ++ "\t0\t{d} {s}", .{ sf, sf, scale }) catch unreachable;
            return call(svc, 131, 0, text, "", 0);
        }
    }.f;
    var half = follow(s, board, "Screen", "1", "0.5");
    defer half.deinit(gpa);
    try expectStatus(200, &half);
    try std.testing.expectEqualStrings("4\t2", half.text);
    const whole = try made(follow(s, board, "Rgba8", "1", "1"));
    const many = try made(follow(s, board, "Rgba8", "4", "1"));
    const depth = try made(follow(s, board, "Depth32", "4", "1"));
    var tiny = follow(s, board, "Rgba8", "1", "0.001");
    defer tiny.deinit(gpa);
    try std.testing.expectEqualStrings("1\t1", tiny.text);
    try refused(follow(s, 99999, "Rgba8", "1", "1"), 9, "");
    try refused(follow(s, x.target, "Rgba8", "1", "1"), 9, "");
    try refused(follow(s, board, "Rgba8", "1", "0"), 9, "texture");
    try refused(call(s, 131, 4 << 32 | 4, "Screen\t5\t1\tapp\tD2\t1\t1\t1\t0", "", 0), 9, "texture");

    // The size of the texture in red and green, its first texel in blue.
    const look = try x.pipeline("@group(0) @binding(0) var t : texture_2d<f32>;\n" ++ comptime filler("vec2<f32>(textureDimensions(t)) / 255.0, textureLoad(t, vec2<u32>(0u, 0u), 0).r, 1.0", "0.0"), fullShape("NoDepth", "target\tRgba8\tReplace\ngroup\nslot\t0\tFragment\tTexture2d\nslot\t1\tFragment\tUniform"));
    const uniform = try x.upload("2", &floats(&.{ 0, 0, 0, 0 }));
    const set = try made(x.group(look, "0", "Tex\t{d}\nBuf\t{d}\t0\t16", .{ half.num, uniform }));
    const see = struct {
        fn f(scene: *Scene, l: *List, p: u64, g: u64) !u32 {
            try scene.passOf(l, .{ .color = scene.target });
            try l.rec(0x0103, &.{id(p)});
            try l.rec(0x0104, &.{ 0, id(g), 0 });
            try l.rec(0x0107, &.{ 3, 1, 0, 0 });
            try l.rec(0x0102, &.{});
            return (try scene.shot(l, 1, .{5}))[0];
        }
    }.f;
    for ([_][2]u32{ .{ 9, 4 }, .{ 33, 6 } }) |size| {
        s.surfaceResized("board", size[0], size[1]);
        const dims = size[0] / 2 | (size[1] / 2) << 8 | black_pixel;
        var fresh = try List.init();
        defer fresh.deinit();
        try std.testing.expectEqual(dims, try see(&x, &fresh, look, set));
        // The textures of one surface still fit in one pass, and the contents come back.
        var l = try List.init();
        defer l.deinit();
        try x.fill(&l, .{ .color = many, .resolve = whole, .depth = depth }, &.{});
        try x.fill(&l, .{ .color = many, .resolve = board, .depth = depth }, &.{});
        try x.fill(&l, .{ .color = half.num, .clear = .{ one, 0, 0, one } }, &.{});
        try std.testing.expectEqual(dims | 0xFF0000, try see(&x, &l, look, set));
        var reader = try List.init();
        defer reader.deinit();
        _ = try x.shotOf(&reader, half.num, 1, .{0});
    }

    // Another resource of the group is gone when the texture is made again.
    s.free(uniform);
    s.surfaceResized("board", 9, 4);
    var gone = try List.init();
    defer gone.deinit();
    try x.passOf(&gone, .{ .color = x.target });
    try gone.rec(0x0104, &.{ 0, id(set), 0 });
    try gone.rec(0x0102, &.{});
    try refused(x.f.submit(&gone), 9, "command 1: bind group");
    // With its surface, a followed texture goes.
    s.surfaceGone("board");
    var stale = try List.init();
    defer stale.deinit();
    try x.fill(&stale, .{ .color = whole }, &.{});
    try refused(x.f.submit(&stale), 9, "not a Target surface or texture");
    try std.testing.expectEqual(@as(u32, 0), s.uncapturedErrors());
}

test "submitHeld: the bytes of the host, given back once, also when the request is canceled" {
    const x = try Scene.init() orelse return error.SkipZigTest;
    var rel: Releases = .{};
    const s = x.f.s;
    const bytes: [16]u8 = @splat(7);
    var a = s.wait(try s.submitHeld(122, 1, "app", &bytes, 0, rel.held(1)));
    defer a.deinit(gpa);
    try expectStatus(200, &a);
    s.sync();
    try std.testing.expectEqual(@as(u32, 1), rel.n.load(.acquire));
    var r = call(s, 126, a.num, "0\t16", "", 0);
    defer r.deinit(gpa);
    try std.testing.expectEqualSlices(u8, &bytes, r.body);

    // A full ring of slabs parks the list; its cancel gives the bytes back, and only once.
    s.testKeepMaps(true);
    var l = try List.init();
    defer l.deinit();
    try l.read(x.f.buf, 0, 4, 1);
    for (1..9) |i| try s.frameList(l.b.items, i, false);
    const parked = try s.submitHeld(136, 0, "", l.b.items, 0, rel.held(2));
    s.sync();
    try std.testing.expectEqual(@as(u32, 1), rel.n.load(.acquire));
    s.cancel(parked);
    var c = s.wait(parked);
    defer c.deinit(gpa);
    try expectStatus(2, &c);
    try std.testing.expectEqual(@as(u32, 2), rel.n.load(.acquire));
    s.testKeepMaps(false);
    s.stop();
    try std.testing.expectEqual(@as(u32, 2), rel.n.load(.acquire));
}

test "kind 145: bytes into a buffer, levels of a layer and a part with its smaller levels" {
    var x = try Scene.init() orelse return error.SkipZigTest;
    defer x.f.s.stop();
    const s = x.f.s;
    const pages = try made(call(s, 131, 4 << 32 | 4, "Rgba8\t17\t3\tapp\tD2Array\t3\t1\t1\t0", "", 0));
    const reader = try x.f.pipeline(array_reader, "main\n16\n0 s 0\n1 rw 4\n");
    var buf: [64]u8 = undefined;
    const text_of = struct {
        fn f(b: []u8, comptime fmt: []const u8, args: anytype) []const u8 {
            return std.fmt.bufPrint(b, fmt, args) catch unreachable;
        }
    }.f;
    try ran(call(s, 145, 0, text_of(&buf, "range {d} 4", .{x.out}), "\x01\x02\x03\x04", 0));
    var l = try List.init();
    defer l.deinit();
    try l.read(x.out, 4, 4, 1);
    var a = x.f.submit(&l);
    defer a.deinit(gpa);
    var out: [8]Read = undefined;
    try std.testing.expectEqual(@as(u32, 0x04030201), u32At((try readsOf(a.body, &out))[0].data, 0));

    // Levels 1 and 2 of layer 2: 4 texels and 1. Then a whole picture into layer 0.
    try ran(call(s, 145, 0, text_of(&buf, "levels {d} 2 1 2", .{pages}), &(@as([16]u8, @splat(0x22)) ++ @as([4]u8, @splat(0x33))), 0));
    try ran(call(s, 145, 0, text_of(&buf, "rect {d} 0 0 0 4 4 1", .{pages}), &@as([64]u8, @splat(0x44)), 0));
    try ran(call(s, 145, 0, text_of(&buf, "rect {d} 1 0 0 1 1 0", .{pages}), &@as([4]u8, @splat(0x55)), 0));
    try std.testing.expectEqual([6]u32{ 0x44444444, 0x55555555, 0, 0x44444444, 0, 0x22222222 }, try layersOf(&x, reader, pages));

    // A part of level 1, as hostlib/media sends the levels of a picture.
    try ran(call(s, 145, 0, text_of(&buf, "rect {d} 1 0 0 2 1 0 1", .{pages}), &@as([8]u8, @splat(0x66)), 0));
    try std.testing.expectEqual([6]u32{ 0x44444444, 0x55555555, 0, 0x44444444, 0x66666666, 0x22222222 }, try layersOf(&x, reader, pages));
    var about = call(s, 145, 0, text_of(&buf, "about {d}", .{pages}), "", 0);
    defer about.deinit(gpa);
    try std.testing.expectEqualStrings("texture 4 4 3 3 4 1 17 Rgba8", about.text);
    var about_buffer = call(s, 145, 0, text_of(&buf, "about {d}", .{x.out}), "", 0);
    defer about_buffer.deinit(gpa);
    try std.testing.expect(about_buffer.status == 200 and std.mem.startsWith(u8, about_buffer.text, "buffer "));

    const four: [4]u8 = @splat(0);
    for ([_]struct { into: []const u8, status: u16 = 9, part: []const u8 }{
        .{ .into = "levels # 0 2 2", .part = "levels 2+2 of a texture with 3" },
        .{ .into = "levels # 0 0 0", .part = "levels 0+0" },
        .{ .into = "levels # 3 2 1", .part = "layer 3 of 3" },
        .{ .into = "levels # 0 0 1", .part = "4 bytes for 1 levels of 64 bytes" },
        .{ .into = "rect # 0 4 0 1 1 0", .part = "a part 4,0 1x1 of a 4x4 texture" },
        .{ .into = "rect # 0 0 0 2 1 0", .part = "4 bytes for a part of 8 bytes" },
        .{ .into = "rect # 0 0 0 1 1 1", .status = 3, .part = "smaller levels only from a whole" },
        .{ .into = "rect # 0 2 0 1 1 0 1", .part = "a part 2,0 1x1 of a 2x2 texture" },
        .{ .into = "rect # 0 0 0 1 1 0 3", .part = "level 3 of a texture with 3" },
        .{ .into = "rect # 0 0 0 1 1 1 1", .part = "level 1 of a texture with 3" },
        .{ .into = "about 99999", .part = "stale or wrong handle" },
        .{ .into = "levels 99999 0 0 1", .part = "stale or wrong handle" },
        .{ .into = "nowhere #", .part = "upload into" },
    }) |case| {
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(gpa);
        for (case.into) |ch| {
            if (ch == '#') try text.print(gpa, "{d}", .{pages}) else try text.append(gpa, ch);
        }
        try refused(call(s, 145, 0, text.items, &four, 0), case.status, case.part);
    }
}

/// A shader that takes long to compile: `n` lines of its own in the fragment stage.
fn slowShader(buf: *std.ArrayList(u8), n: u32, seed: u32) ![]const u8 {
    buf.clearRetainingCapacity();
    try buf.appendSlice(gpa, "@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4<f32> { return vec4<f32>(f32(i), 0.0, 0.0, 1.0); }\n" ++
        "@fragment fn fs(@builtin(position) p : vec4<f32>) -> @location(0) vec4<f32> {\n  var v = p;\n");
    for (0..n) |i| try buf.print(gpa, "  v = v * {d}.5 + vec4<f32>(v.yzwx);\n", .{seed * n + i});
    try buf.appendSlice(gpa, "  return v;\n}\n");
    return buf.items;
}

const plain_shape = fullShape("NoDepth", "target\tRgba8\tReplace");

test "pipes: the first wrong shape of a request is the answer, whoever ends first" {
    for ([_]u32{ 0, 1, 3 }) |threads| {
        var x = try Scene.initOpts(.{ .pipeline_threads = threads }) orelse return error.SkipZigTest;
        defer x.f.s.stop();
        const good = [2][]const u8{ filler("1.0, 0.0, 0.0, 1.0", "0.0"), plain_shape };
        // The first wrong one takes long, so with helpers the second is ready before it.
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(gpa);
        _ = try slowShader(&text, 3000, 1);
        text.items.len -= "  return v;\n}\n".len;
        try text.appendSlice(gpa, "  return first_wrong;\n}\n");
        const first = [2][]const u8{ text.items, plain_shape };
        const second = [2][]const u8{ "fn second_wrong( {", plain_shape };
        try refused(x.pipelines(3, &.{ good, first, second }), 9, "first_wrong");
        try refused(x.pipelines(3, &.{ good, second, first }), 9, "second_wrong");
        try refused(x.pipelines(3, &.{ first, good, .{ good[0], "nonsense" } }), 9, "first_wrong");
        try refused(x.pipelines(2, &.{ good, .{ good[0], "nonsense" } }), 9, "a shape that this host does not know");
        // An error of a helper is no error of G, and the good one stays.
        const p = try x.pipeline(good[0], good[1]);
        try std.testing.expectEqual(p, try x.pipeline(good[0], good[1]));
        try std.testing.expectEqual(@as(u32, 0), x.f.s.uncapturedErrors());
    }
}

test "pipes: the GPU thread goes on while pipelines are made; equal shapes are made once; a request can be cancelled" {
    var x = try Scene.initOpts(.{ .pipeline_threads = 2 }) orelse return error.SkipZigTest;
    defer x.f.s.stop();
    var texts: [6]std.ArrayList(u8) = @splat(.empty);
    defer for (&texts) |*t| t.deinit(gpa);
    var shapes: [6][2][]const u8 = undefined;
    for (&texts, &shapes, 0..) |*t, *to, i| to.* = .{ try slowShader(t, 3000, @intCast(i)), plain_shape };

    const a = x.ask(6, &shapes);
    const b = x.ask(2, &.{ shapes[5], shapes[0] });
    const c = x.ask(1, &.{shapes[1]});
    // G has the request, and it waits for its pipeline.
    x.f.s.sync();
    x.f.s.cancel(c);
    var gone = x.f.s.wait(c);
    defer gone.deinit(gpa);
    try expectStatus(2, &gone);
    // A kernel (kind 121) waits for a helper too.
    const kernel = "@group(0) @binding(0) var<storage, read_write> d : array<u32>;\n@compute @workgroup_size(1) fn main() { d[0] = 7u; }";
    const kernels = [2]u64{ x.f.s.submit(121, 1, kernel, "main\n1\n0 rw 4\n", 0) catch unreachable, x.f.s.submit(121, 1, kernel, "main\n1\n0 rw 4\n", 0) catch unreachable };
    _ = try x.upload("4", &.{ 1, 2, 3 });
    try std.testing.expectEqual(@as(?gpu.Answer, null), x.f.s.take(kernels[0]));
    try std.testing.expectEqual(@as(?gpu.Answer, null), x.f.s.take(a));
    const made_kernel = try made(x.f.s.wait(kernels[0]));
    try std.testing.expectEqual(made_kernel, try made(x.f.s.wait(kernels[1])));
    try refused(call(x.f.s, 121, 1, "fn wrong_kernel( {", "main\n1\n0 rw 4\n", 0), 9, "wrong_kernel");

    var first = x.f.s.wait(a);
    defer first.deinit(gpa);
    try expectStatus(200, &first);
    var both = x.f.s.wait(b);
    defer both.deinit(gpa);
    try expectStatus(200, &both);
    try std.testing.expectEqual(u32At(first.body, 5), u32At(both.body, 0));
    try std.testing.expectEqual(u32At(first.body, 0), u32At(both.body, 1));
    for (0..6) |i| for (0..i) |k| try std.testing.expect(u32At(first.body, i) != u32At(first.body, k));
}

test "pipes: a service that stops while helpers work" {
    var x = try Scene.initOpts(.{ .pipeline_threads = 3 }) orelse return error.SkipZigTest;
    var texts: [6]std.ArrayList(u8) = @splat(.empty);
    defer for (&texts) |*t| t.deinit(gpa);
    var shapes: [6][2][]const u8 = undefined;
    for (&texts, &shapes, 0..) |*t, *to, i| to.* = .{ try slowShader(t, 3000, @intCast(i)), plain_shape };
    _ = x.ask(6, &shapes);
    x.f.s.sync();
    x.f.s.stop();
}

/// A folder of the test for the pipeline cache.
const CacheFolder = struct {
    tmp: std.testing.TmpDir,
    buf: [128]u8 = undefined,
    len: usize = 0,

    fn init() !CacheFolder {
        var f: CacheFolder = .{ .tmp = std.testing.tmpDir(.{}) };
        f.len = (try std.fmt.bufPrint(&f.buf, ".zig-cache/tmp/{s}", .{f.tmp.sub_path})).len;
        return f;
    }
    fn path(f: *const CacheFolder) []const u8 {
        return f.buf[0..f.len];
    }
    fn bytes(f: *const CacheFolder, name: []const u8) !?[]u8 {
        return f.tmp.dir.readFileAlloc(std.testing.io, name, gpa, .limited(32 << 20)) catch |e| if (e == error.FileNotFound) null else e;
    }
    fn has(f: *const CacheFolder, name: []const u8) !bool {
        const b = try f.bytes(name) orelse return false;
        gpa.free(b);
        return true;
    }
};

test "pipe file: broken, foreign and too large files are thrown away, and one that a crash left" {
    if (!gpu.pipe_file.on) return error.SkipZigTest;
    var folder = try CacheFolder.init();
    defer folder.tmp.cleanup();
    const name = gpu.pipe_file.file_name;
    var f: gpu.pipe_file.File = .{ .gpa = gpa, .folder = folder.path(), .key = 7 };
    try std.testing.expectEqual(@as(?[]u8, null), f.read());

    f.write("the data");
    const same = f.read() orelse return error.TestUnexpectedResult;
    defer gpa.free(same);
    try std.testing.expectEqualStrings("the data", same);
    // Nobody wrote it back: the driver ended the process.
    try std.testing.expect(!try folder.has(name));
    try std.testing.expectEqual(@as(?[]u8, null), f.read());

    f.write("the data");
    gpa.free(f.read() orelse return error.TestUnexpectedResult);
    f.giveBack();
    const good = (try folder.bytes(name)).?;
    defer gpa.free(good);
    // The same data: the old file gets its name back.
    gpa.free(f.read() orelse return error.TestUnexpectedResult);
    f.write("the data");
    try std.testing.expect(try folder.has(name) and !try folder.has(name ++ ".used"));

    for ([_]usize{ 0, 10, 17, good.len - 1 }) |at| {
        const bad = try gpa.dupe(u8, good);
        defer gpa.free(bad);
        bad[at] ^= 1;
        try folder.tmp.dir.writeFile(std.testing.io, .{ .sub_path = name, .data = bad });
        try std.testing.expectEqual(@as(?[]u8, null), f.read());
        try folder.tmp.dir.writeFile(std.testing.io, .{ .sub_path = name, .data = good[0..at] });
        try std.testing.expectEqual(@as(?[]u8, null), f.read());
    }
    f.write("the data");
    var other: gpu.pipe_file.File = .{ .gpa = gpa, .folder = folder.path(), .key = 8 };
    try std.testing.expectEqual(@as(?[]u8, null), other.read());

    f.write("the data");
    const large = try gpa.alloc(u8, gpu.pipe_file.most + 1);
    defer gpa.free(large);
    @memset(large, 1);
    f.write(large);
    try std.testing.expect(!try folder.has(name));
    var nowhere: gpu.pipe_file.File = .{ .gpa = gpa, .folder = "/nowhere/at/all", .key = 7 };
    nowhere.write("the data");
    try std.testing.expectEqual(@as(?[]u8, null), nowhere.read());
}

test "pipe file: the second start of a service takes the cache of the first, another version of the app does not" {
    if (!gpu.pipe_file.on) return error.SkipZigTest;
    var folder = try CacheFolder.init();
    defer folder.tmp.cleanup();
    const name = gpu.pipe_file.file_name;
    var first: ?[]u8 = null;
    defer if (first) |b| gpa.free(b);
    for ([_]u64{ 1, 1, 2 }, 0..) |version, run| {
        var x = try Scene.initOpts(.{ .pipeline_threads = 3, .cache_folder = folder.path(), .app_version = version }) orelse return error.SkipZigTest;
        // Scene made a compute pipeline: the file of the last run is in use.
        try std.testing.expectEqual(run > 0, try folder.has(name ++ ".used"));
        const red = [2][]const u8{ filler("1.0, 0.0, 0.0, 1.0", "0.0"), plain_shape };
        var a = x.pipelines(3, &.{ red, .{ filler("0.0, 1.0, 0.0, 1.0", "0.0"), plain_shape }, .{ filler("0.0, 0.0, 1.0, 1.0", "0.0"), plain_shape } });
        defer a.deinit(gpa);
        try expectStatus(200, &a);
        var l = try List.init();
        defer l.deinit();
        try x.fill(&l, .{ .color = x.target }, &.{u32At(a.body, 0)});
        try std.testing.expectEqual([_]u32{0xFF0000FF}, try x.shot(&l, 1, .{5}));
        try std.testing.expectEqual(@as(u32, 0), x.f.s.uncapturedErrors());
        x.f.s.stop();
        const now = try folder.bytes(name) orelse {
            std.debug.print("[gpu-zig-test] SKIP: this driver has no pipeline cache\n", .{});
            return error.SkipZigTest;
        };
        // The key is in the bytes 8 to 15.
        if (first) |b| {
            defer gpa.free(now);
            try std.testing.expectEqual(version == 1, std.mem.eql(u8, b[8..16], now[8..16]));
        } else first = now;
    }
}

test "pipe file: it is written while the app runs, 1 s after the last pipeline" {
    if (!gpu.pipe_file.on) return error.SkipZigTest;
    var folder = try CacheFolder.init();
    defer folder.tmp.cleanup();
    var x = try Scene.initOpts(.{ .cache_folder = folder.path() }) orelse return error.SkipZigTest;
    defer x.f.s.stop();
    _ = try x.pipeline(filler("1.0, 0.0, 0.0, 1.0", "0.0"), plain_shape);
    var n: u32 = 0;
    while (!try folder.has(gpu.pipe_file.file_name)) : (n += 1) {
        if (n == 1000) return error.TestUnexpectedResult;
        x.f.s.testSleep(10);
        x.f.s.sync();
    }
}

// The present thread of the DVUI GPU host (present.zig) on the same adapter.
test {
    _ = @import("present_test.zig");
    _ = @import("uirec_test.zig");
    _ = @import("start_test.zig");
}
