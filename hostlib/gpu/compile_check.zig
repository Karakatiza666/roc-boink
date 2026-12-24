//! The root of the cross-target compile check of `gpu-zig-test`: one exported function that
//! reaches every public function of `gpu.zig`, so each target analyzes all of it.
const gpu = @import("gpu");
const std = @import("std");

fn wake(_: ?*anyopaque, _: u64) void {}

export fn boink_gpu_compile_check(native: *anyopaque) void {
    const s = gpu.Service.start(std.heap.page_allocator, .{ .wake = wake }) catch return;
    defer s.stop();
    const t = s.submit(120, 0, "", "", 0) catch return;
    if (s.take(t)) |a| {
        var x = a;
        x.deinit(std.heap.page_allocator);
    }
    s.cancel(t);
    s.free(1);
    s.endScope(1);
    for ([_]gpu.Native{ .none, .{ .metal_layer = native }, .{ .android_window = native }, .{ .xlib = .{ .display = native, .window = 1 } }, .{ .wayland = .{ .display = native, .surface = native } }, .{ .win32 = .{ .hinstance = null, .hwnd = native } } }) |n| s.surfaceReady("a", n, 1, 1);
    s.surfaceResized("a", 2, 2);
    s.surfaceGone("a");
    s.sync();
    s.frameList("", 0, false) catch {};
    s.testKeepMaps(false);
    s.testLose();
    if (s.takeFrame()) |f| {
        var x = f;
        x.deinit(std.heap.page_allocator);
    }
    var w = s.waitFrame();
    w.deinit(std.heap.page_allocator);
    _ = s.submitCount();
    var a = s.call(121, 1, "", "", 0);
    a.deinit(std.heap.page_allocator);
    var b = s.screen("a") catch return;
    b.deinit(std.heap.page_allocator);
}
