//! `zig build gpu-zig-test`: the start lines of the DVUI GPU host (`start.zig`); no adapter needed.
const std = @import("std");
const gpu = @import("gpu");
const start = gpu.start;

test "start: the line of each step" {
    var buf: [400]u8 = undefined;
    try std.testing.expectEqualStrings("[host] this app draws with the GPU: wgpu-native is missing (/x/libwgpu_native.so: cannot open)\n", start.line(&buf, .{ .library = .{ .path = "/x/libwgpu_native.so", .why = "cannot open" } }));
    try std.testing.expectEqualStrings("[host] this app draws with the GPU and needs Vulkan (Linux), Direct3D 12 (Windows) or Metal (macOS): no adapter (Vulkan; only a software adapter, llvmpipe)\n", start.line(&buf, .{ .adapter = .{ .backends = "Vulkan", .why = "only a software adapter, llvmpipe" } }));
    try std.testing.expectEqualStrings("[host] this app draws with the GPU and needs Vulkan (Linux), Direct3D 12 (Windows) or Metal (macOS): no adapter (Metal)\n", start.line(&buf, .{ .adapter = .{ .backends = "Metal", .why = "" } }));
    try std.testing.expectEqualStrings("[host] this app draws with the GPU and needs Vulkan (Linux), Direct3D 12 (Windows) or Metal (macOS): no device (GPU (Vulkan); limit)\n", start.line(&buf, .{ .device = .{ .adapter = "GPU (Vulkan)", .why = "limit" } }));
    try std.testing.expectEqualStrings("[host] this app draws with the GPU: no surface on the window (dummy: no native window)\n", start.line(&buf, .{ .surface = .{ .driver = "dummy", .why = "no native window" } }));
    var small: [20]u8 = undefined;
    const cut = start.line(&small, .{ .thread = "out of memory" });
    try std.testing.expectEqual(@as(usize, 20), cut.len);
    try std.testing.expectEqual(@as(u8, '\n'), cut[19]);
}

test "start: a dialog only for a person; software adapters only with BOINK_GPU_FALLBACK=1" {
    try std.testing.expect(start.dialogWanted(.{ .check = false, .no_dialog = false, .video = true }));
    try std.testing.expect(!start.dialogWanted(.{ .check = true, .no_dialog = false, .video = true }));
    try std.testing.expect(!start.dialogWanted(.{ .check = false, .no_dialog = true, .video = true }));
    try std.testing.expect(!start.dialogWanted(.{ .check = false, .no_dialog = false, .video = false }));
    try std.testing.expect(start.softwareAllowed("1"));
    try std.testing.expect(!start.softwareAllowed(null));
    try std.testing.expect(!start.softwareAllowed("0"));
    try std.testing.expect(!start.softwareAllowed(""));
}

fn noWake(_: ?*anyopaque, _: u64) void {}

fn softwareIcd() bool {
    const v = std.mem.span(std.c.getenv("VK_ICD_FILENAMES") orelse return false);
    return std.mem.indexOf(u8, v, "swiftshader") != null or std.mem.indexOf(u8, v, "lvp_icd") != null;
}

const Opened = struct { status: u16, step: ?gpu.OpenFail.Step, why: [256]u8 = undefined, why_len: usize = 0 };

/// Kind 120 on the backends of the DVUI GPU host.
fn open(software: bool, fail_device: bool) !Opened {
    const gpa = std.heap.c_allocator;
    const s = try gpu.Service.start(gpa, .{ .wake = noWake, .host = "the test host", .backends = .window, .software = software, .fail_device = fail_device });
    defer s.stop();
    var a = s.call(120, 0, "", "", 0);
    defer a.deinit(gpa);
    var out: Opened = .{ .status = a.status, .step = null };
    if (s.openFail()) |f| {
        out.step = f.step;
        out.why_len = @min(f.why.len, out.why.len);
        @memcpy(out.why[0..out.why_len], f.why[0..out.why_len]);
    }
    return out;
}

test "start: a software adapter only when allowed; a device that cannot be made" {
    const any = try open(true, false);
    if (any.status != 200) {
        std.debug.print("[start-test] SKIP: no GPU adapter here\n", .{});
        return error.SkipZigTest;
    }
    const no_sw = try open(false, false);
    if (no_sw.status == 200) {
        // The ICD of the build (SwiftShader, lavapipe) is a software one: then this is a failure.
        if (softwareIcd()) return error.TestUnexpectedResult;
        std.debug.print("[start-test] SKIP: a hardware adapter here\n", .{});
        return error.SkipZigTest;
    }
    try std.testing.expectEqual(@as(?gpu.OpenFail.Step, .adapter), no_sw.step);
    try std.testing.expect(std.mem.startsWith(u8, no_sw.why[0..no_sw.why_len], "only a software adapter, "));
    const dev = try open(true, true);
    try std.testing.expect(dev.status != 200);
    try std.testing.expectEqual(@as(?gpu.OpenFail.Step, .device), dev.step);
}
