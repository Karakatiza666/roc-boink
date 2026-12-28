//! The facts of core `Controls` for the frame loop (`tasks.gameTurn`), over the devices that the hosts
//! in Zig share (hostlib/frame/input.zig). The walk gives the events of each frame (`pointer.begin`),
//! the focus of a text field (`walk.zig`) and the surface's rect (`widgets.gpuCanvas`).
//!
//! Places are in physical px of the window. DVUI gives an event no time, so its age is 0.
//! No DVUI import: the engine spec driver has no events.

const std = @import("std");
const builtin = @import("builtin");
const host_frame = @import("host_frame");
const input = host_frame.input;
const Block = host_frame.Block;

/// The words of `Frame.Raw.fixed` that `put` writes: all after the header.
pub const WORDS = host_frame.fixed.word_count - host_frame.fixed.header_words;

/// The keys in the order of the bits of core `Controls`, by their `dvui.enums.Key` names. DVUI has no
/// name for a key that is "-".
const KEYS = "a b c d e f g h i j k l m n o p q r s t u v w x y z " ++
    "zero one two three four five six seven eight nine kp_0 kp_1 kp_2 kp_3 kp_4 kp_5 kp_6 kp_7 kp_8 kp_9 " ++
    "f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 space enter escape tab backspace up down left right " ++
    "left_shift right_shift left_control right_control left_alt right_alt left_command right_command " ++
    "minus equal left_bracket right_bracket backslash semicolon apostrophe grave comma period slash caps_lock " ++
    "insert delete home end page_up page_down kp_add kp_subtract kp_multiply kp_divide kp_decimal kp_enter " ++
    "f13 f14 f15 f16 f17 f18 f19 f20 f21 f22 f23 f24 - - - menu num_lock";

pub const Rect = input.Rect;

/// Every device. Gamepads, touches, the wheel and virtual buttons go to it directly.
pub var devices: input.Devices = .{};
/// The surface's rect at its last walk, in physical px.
pub var surface: ?Rect = null;
/// The pointer is locked (`pointer.zig`).
pub var locked = false;
/// A text field has the focus (the last walk).
pub var typing = false;
/// The time of the turn that `put` writes, on the clock of the times that `devices` gets.
pub var now_ns: u64 = 0;

/// Test-only mutants of the walk spec host (`BOINK_SPEC_MUTANT`, scripts/spec-driver.sh).
const spec_host = @hasDecl(@import("root"), "spec_steps");
fn mutant(name: []const u8) bool {
    if (!spec_host or builtin.os.tag == .windows) return false;
    return std.mem.eql(u8, std.mem.span(std.c.getenv("BOINK_SPEC_MUTANT") orelse return false), name);
}

/// The index of a key in core `Controls`.
pub fn bit(name: []const u8) ?u7 {
    return input.bitIn(KEYS, name);
}

/// A key went down (`repeat`: held) or up.
pub fn key(name: []const u8, action: input.Devices.KeyAction) void {
    const i = bit(name) orelse return;
    if (action != .up) focus();
    devices.key(i, action, typing and !mutant("dvui-controls-typed-counted"), input.unknown_time);
}

/// The window lost the focus. It has it again at the next press of a key or a button.
pub fn blur() void {
    if (mutant("dvui-controls-blur-kept")) return;
    devices.setFocus(false, input.unknown_time);
}

fn focus() void {
    devices.setFocus(true, input.unknown_time);
}

fn on(x: f32, y: f32) bool {
    const r = surface orelse return false;
    return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h;
}

/// A move of the primary pointer to `x, y`; `scale`: physical px of a logical px. Under the lock
/// the motion is `raw`, not the place.
pub fn move(x: f32, y: f32, scale: f32) void {
    devices.locked = locked;
    devices.unit = scale;
    devices.pointerMove(x, y);
}

/// The mouse's own motion in logical px, under the lock.
pub fn raw(dx: f32, dy: f32) void {
    if (mutant("dvui-controls-no-raw-motion")) return;
    devices.locked = locked;
    devices.rawMotion(dx, dy);
}

/// A button (`b`: its bit of the W3C `buttons`, or 0 for one that has none) of the primary pointer
/// at `x, y`.
pub fn button(b: u32, is_down: bool, x: f32, y: f32) void {
    const which = std.enums.fromInt(input.Button, @ctz(b)) orelse return;
    if (is_down) focus();
    devices.locked = locked;
    devices.button(which, is_down, on(x, y) or mutant("dvui-controls-button-anywhere"), input.unknown_time);
}

/// The pointer left (a finger up): the next move gives no motion.
pub fn leave() void {
    devices.pointerLeave();
}

/// The words after the header; `width, height`: the surface's in device pixels, `scale`: the device
/// pixels of a logical px.
pub fn put(out: *[WORDS * 4]u8, vsync: bool, width: u32, height: u32, scale: f32) void {
    const before = devices;
    devices.locked = locked;
    var b: Block = @splat(0);
    devices.fill(&b, vsync, now_ns, .{ .width = width, .height = height, .scale = scale, .rect = surface });
    host_frame.putBytes(out, b[host_frame.fixed.header_words..]);
    if (mutant("dvui-controls-edges-kept")) {
        devices.keys_pressed = before.keys_pressed;
        devices.buttons_pressed = before.buttons_pressed;
    }
    if (mutant("dvui-controls-delta-kept")) devices.motion = before.motion;
}

// ------------------------------------------------------------------ tests

const expectEqual = std.testing.expectEqual;

/// The block after `put` with a surface of 200x100 device pixels at 2 of a logical px.
fn blockAfterPut(vsync: bool) Block {
    var bytes: [WORDS * 4]u8 = undefined;
    put(&bytes, vsync, 200, 100, 2);
    var b: Block = @splat(0);
    for (b[host_frame.fixed.header_words..], 0..) |*w, i| w.* = std.mem.readInt(u32, bytes[4 * i ..][0..4], .little);
    return b;
}

fn reset() void {
    devices = .{};
    surface = null;
    locked = false;
    typing = false;
    now_ns = 0;
}

test "the words of tests/unit/input_block.txt, with places in physical px" {
    const vectors = host_frame.vectors;
    reset();
    defer reset();
    vectors.playInput(&devices, 2);
    locked = true;
    now_ns = vectors.now_ns;
    const r = vectors.view.rect.?;
    surface = .{ .x = 2 * r.x, .y = 2 * r.y, .w = 2 * r.w, .h = 2 * r.h };
    var bytes: [WORDS * 4]u8 = undefined;
    put(&bytes, true, vectors.view.width, vectors.view.height, vectors.view.scale);
    var b: Block = @splat(0);
    for (b[host_frame.fixed.header_words..], 0..) |*w, i| w.* = std.mem.readInt(u32, bytes[4 * i ..][0..4], .little);
    try vectors.expectInput(&b);
}

test "each key has the bit of its W3C name" {
    for ([_][2][]const u8{ .{ "a", "KeyA" }, .{ "nine", "Digit9" }, .{ "kp_9", "Numpad9" }, .{ "f12", "F12" }, .{ "right", "ArrowRight" }, .{ "right_command", "MetaRight" }, .{ "caps_lock", "CapsLock" }, .{ "kp_enter", "NumpadEnter" }, .{ "f13", "F13" }, .{ "f24", "F24" }, .{ "menu", "ContextMenu" }, .{ "num_lock", "NumLock" } }) |names| {
        try expectEqual(input.keyBit(names[1]).?, bit(names[0]).?);
    }
    try expectEqual(null, bit("print"));
}

test "a lost focus releases, and the next press has the focus" {
    reset();
    defer reset();
    const flags = 36;
    key("a", .down);
    blur();
    var b = blockAfterPut(true);
    try expectEqual(0, b[14]);
    try expectEqual(1, b[37]);
    try expectEqual(0, b[flags]);
    key("b", .down);
    b = blockAfterPut(true);
    try expectEqual(2, b[14]);
    try expectEqual(2, b[flags]);
}

test "with no surface a place is in device pixels of the window, and a button does not count" {
    reset();
    defer reset();
    move(30, 10, 2);
    button(1, true, 30, 10);
    // A button of the mouse that core Controls does not have.
    button(0, true, 30, 10);
    const b = blockAfterPut(true);
    try expectEqual(30, @as(f32, @bitCast(b[30])));
    try expectEqual(10, @as(f32, @bitCast(b[31])));
    try expectEqual(0, b[34]);
}
