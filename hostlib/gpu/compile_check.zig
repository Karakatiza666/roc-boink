//! The root of the cross-target compile check of `gpu-zig-test`: one exported function that
//! reaches every public function of `gpu.zig`, so each target analyzes all of it.
const gpu = @import("gpu");
const std = @import("std");

fn wake(_: ?*anyopaque, _: u64) void {}
fn released(_: ?*anyopaque, _: u64) void {}

export fn boink_gpu_compile_check(native: *anyopaque) void {
    const s = gpu.Service.start(std.heap.page_allocator, .{ .wake = wake }) catch return;
    defer s.stop();
    const t = s.submit(120, 0, "", "", 0) catch return;
    if (s.take(t)) |a| {
        var x = a;
        x.deinit(std.heap.page_allocator);
    }
    s.cancel(t);
    _ = s.submitHeld(145, 0, "", "", 0, .{ .release = released, .token = 0 }) catch {};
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
    present(s, native);
}

/// The present thread of the DVUI GPU host.
fn present(s: *gpu.Service, native: *anyopaque) void {
    const ui = gpu.uiframe;
    const p = gpu.present.Present.start(std.heap.page_allocator, s, .{}) catch return;
    defer p.stop();
    const id = p.addWindow(.{ .win32 = .{ .hinstance = null, .hwnd = native } }, 4, 4) catch p.addOffscreen(4, 4) catch return;
    _ = p.why();
    p.setVisible(id, true);
    const r = p.record(id, 4, 4, 0) orelse return;
    var ids: ui.Ids = .{};
    const t = ids.take();
    r.create(.{ .id = t, .w = 1, .h = 1 }, &.{ 1, 2, 3, 4 }) catch {};
    r.update(t, 1, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, &[_]u8{ 1, 2, 3, 4 }) catch {};
    r.renderTarget(t) catch {};
    r.clearTarget(t) catch {};
    const v = [_]ui.Vertex{.{ .pos = .{ 0, 0 }, .col = .{ 1, 1, 1, 1 } }};
    r.draw(.{ .canvas = .{ .handle = 1 } }, .add, &v, &.{ 0, 0, 0 }, null) catch {};
    var out: [64]u8 = undefined;
    r.read(0, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, &out) catch {};
    r.destroy(t) catch {};
    _ = r.readsOk();
    p.frameList("", 1, false) catch {};
    const seq = p.hand(r) catch return p.drop(r);
    p.wait(seq);
    _ = p.freeSlots(id);
    _ = p.statsNow();
    p.testKeepRecords(false);
    p.removeWindow(id);
    s.testSleep(1);
}
