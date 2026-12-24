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
        const s = try gpu.Service.start(gpa, .{ .wake = countWake, .host = "the test host", .backends = backend() });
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

test "render passes: a bad record in an arrival turn, not on the host in a vsync turn" {
    var f = try Fixture.init(16) orelse return error.SkipZigTest;
    defer f.s.stop();
    var l = try List.init();
    defer l.deinit();
    try l.read(f.buf, 0, 4, 1);
    try l.rec(0x0101, &.{ 1, 0, 0, 0, 0, 0, 0, 0 });
    var out: [8]Read = undefined;
    var a: gpu.Answer = .{ .status = 0 };
    defer a.deinit(gpa);
    try f.s.frameList(l.b.items, 3, true);
    var reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 9), reads[0].status);
    try expectReport(&a, 0x8001, 1, "arrival turn");
    try f.s.frameList(l.b.items, 4, false);
    reads = try expectReads(f.s, &out, 1, &a);
    try std.testing.expectEqual(@as(u32, 3), reads[0].status);
    try expectReport(&a, 0x8005, null, "render passes");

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
    // The ninth list ran.
    var r = call(f.s, 126, f.buf, "0\t4", "", 0);
    defer r.deinit(gpa);
    try std.testing.expectEqual(@as(u32, 9), u32At(r.body, 0));
    f.s.testKeepMaps(false);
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
    try later.rec(0x0209, &.{ 1, 1, 0, 0 });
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
    for ([_][]const u8{ "storage_buffers ", "storage_binding ", "\nbuffer ", "storage_offset 256", "workgroups ", "invocations ", "workgroup_bytes ", "readback_bytes 4194304", "readback_records 256", "indirect 0", "timestamps 0" }) |part|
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

// The present thread of the DVUI GPU host (present.zig) on the same adapter.
test {
    _ = @import("present_test.zig");
    _ = @import("uirec_test.zig");
    _ = @import("start_test.zig");
}
