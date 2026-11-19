//! Phase 0 of the desktop platform (docs/gpu/DESIGN.md 13): DVUI builds from the
//! pinned dependency and runs headless. DVUI's `testing` backend (no window, no
//! GPU): two frames with a label and a button, a synthetic click on the button,
//! and the label shows the new count. Run with `zig build desktop-hello -Ddesktop`.
const std = @import("std");
const dvui = @import("dvui");

var clicks: u32 = 0;
var frames: u32 = 0;

fn frame() !dvui.App.Result {
    frames += 1;
    const box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both });
    defer box.deinit();
    dvui.label(@src(), "clicks: {d}", .{clicks}, .{ .tag = "count" });
    if (dvui.button(@src(), "Add one", .{}, .{ .tag = "add" })) clicks += 1;
    return .ok;
}

test "a label and a button on DVUI's testing backend" {
    var t = try dvui.testing.init(.{ .window_size = .{ .w = 320, .h = 200 } });
    defer t.deinit();

    // Two frames before any input: the first lays out, the second sees the rects.
    _ = try dvui.testing.step(frame);
    _ = try dvui.testing.step(frame);
    try dvui.testing.expectVisible("count");
    try dvui.testing.expectVisible("add");
    try std.testing.expectEqual(@as(u32, 0), clicks);

    try dvui.testing.moveTo("add");
    try dvui.testing.click(.left);
    try dvui.testing.settle(frame);
    try std.testing.expectEqual(@as(u32, 1), clicks);

    try dvui.testing.moveTo("add");
    try dvui.testing.click(.left);
    try dvui.testing.settle(frame);
    try std.testing.expectEqual(@as(u32, 2), clicks);
    try std.testing.expect(frames >= 4);
}
