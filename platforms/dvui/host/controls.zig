//! The facts of core `Controls` for the frame loop (`tasks.gameTurn`): the port of
//! platforms/blitz/host/src/controls.rs. The walk gives the events of each frame (`pointer.begin`),
//! the focus of a text field (`walk.zig`) and the surface's rect (`widgets.gpuCanvas`).
//!
//! Keys are the window's, except while a text field has the focus (a composition is always in one).
//! A button counts when it was pressed on the surface or under the pointer lock. A lost focus
//! releases every key and button. The edges and the motion go to a vsync turn only.
//! No DVUI import: the engine spec driver has no events and gives zeros.

const std = @import("std");
const builtin = @import("builtin");

/// Words 14 to 36 of `Frame.Raw.fixed`.
pub const WORDS = 23;

/// The keys in the order of the bits of core `Controls`, by their `dvui.enums.Key` names.
const KEYS = "a b c d e f g h i j k l m n o p q r s t u v w x y z " ++
    "zero one two three four five six seven eight nine kp_0 kp_1 kp_2 kp_3 kp_4 kp_5 kp_6 kp_7 kp_8 kp_9 " ++
    "f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 space enter escape tab backspace up down left right " ++
    "left_shift right_shift left_control right_control left_alt right_alt left_command right_command " ++
    "minus equal left_bracket right_bracket backslash semicolon apostrophe grave comma period slash caps_lock " ++
    "insert delete home end page_up page_down kp_add kp_subtract kp_multiply kp_divide kp_decimal kp_enter";

pub const Rect = struct { x: f32, y: f32, w: f32, h: f32 };

var down = @as([8]u32, @splat(0));
var pressed = @as([8]u32, @splat(0));
/// The last place in the window in physical px; null before the first pointer event.
var at: ?[2]f32 = null;
/// `at` gives the motion of the next move.
var seen = false;
/// In logical px.
var delta = [2]f32{ 0, 0 };
var held: u32 = 0;
var clicked: u32 = 0;
/// The surface's rect at its last walk, in physical px.
pub var surface: ?Rect = null;
/// The pointer is locked (`pointer.zig`).
pub var locked = false;
/// A text field has the focus (the last walk).
pub var typing = false;

/// Test-only mutants of the walk spec host (`BOINK_SPEC_MUTANT`, scripts/spec-driver.sh).
const spec_host = @hasDecl(@import("root"), "spec_steps");
fn mutant(name: []const u8) bool {
    if (!spec_host or builtin.os.tag == .windows) return false;
    return std.mem.eql(u8, std.mem.span(std.c.getenv("BOINK_SPEC_MUTANT") orelse return false), name);
}

/// The index of a key in core `Controls`.
pub fn bit(name: []const u8) ?usize {
    var it = std.mem.tokenizeScalar(u8, KEYS, ' ');
    var i: usize = 0;
    while (it.next()) |k| : (i += 1) if (std.mem.eql(u8, k, name)) return i;
    return null;
}

/// A key went down (`repeat`: held) or up.
pub fn key(name: []const u8, action: enum { down, repeat, up }) void {
    const i = bit(name) orelse return;
    const m = @as(u32, 1) << @intCast(i % 32);
    if (action == .up) {
        down[i / 32] &= ~m;
        return;
    }
    if (typing and !mutant("dvui-controls-typed-counted")) return;
    if (action == .down) pressed[i / 32] |= m;
    down[i / 32] |= m;
}

/// The window lost the focus.
pub fn blur() void {
    if (mutant("dvui-controls-blur-kept")) return;
    down = @splat(0);
    held = 0;
}

fn on(x: f32, y: f32) bool {
    const r = surface orelse return false;
    return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h;
}

/// A move of the primary pointer to `x, y`; `scale`: physical px of a logical px. Under the lock
/// the motion is `raw`, not the place.
pub fn move(x: f32, y: f32, scale: f32) void {
    if (locked) return;
    if (at) |p| if (seen) {
        delta[0] += (x - p[0]) / scale;
        delta[1] += (y - p[1]) / scale;
    };
    at = .{ x, y };
    seen = true;
}

/// The mouse's own motion in logical px, under the lock.
pub fn raw(dx: f32, dy: f32) void {
    if (!locked or mutant("dvui-controls-no-raw-motion")) return;
    delta[0] += dx;
    delta[1] += dy;
}

/// A button (`b`: its bit of the W3C `buttons`) of the primary pointer at `x, y`.
pub fn button(b: u32, is_down: bool, x: f32, y: f32) void {
    if (!is_down) {
        held &= ~b;
        return;
    }
    if (!locked and !mutant("dvui-controls-button-anywhere") and !on(x, y)) return;
    held |= b;
    clicked |= b;
}

/// The pointer left (a finger up): the next move gives no motion.
pub fn leave() void {
    seen = false;
}

/// Words 14 to 36; `width, height`: the surface's in device pixels, `scale`: the device pixels
/// of a logical px.
pub fn put(out: *[WORDS * 4]u8, vsync: bool, width: u32, height: u32, scale: f32) void {
    var sx = scale;
    var sy = scale;
    var left: f32 = 0;
    var top: f32 = 0;
    // The place is kept in physical px: `sx` and `sy` are device px of a physical px then.
    if (surface) |r| if (r.w > 0 and r.h > 0) {
        sx = @as(f32, @floatFromInt(width)) / r.w;
        sy = @as(f32, @floatFromInt(height)) / r.h;
        left = r.x;
        top = r.y;
    };
    const p: [2]f32 = if (at) |a| .{ (a[0] - left) * sx, (a[1] - top) * sy } else .{ 0, 0 };
    var words: [WORDS]u32 = @splat(0);
    @memcpy(words[0..8], &down);
    if (vsync) @memcpy(words[8..16], &pressed);
    words[16] = @bitCast(p[0]);
    words[17] = @bitCast(p[1]);
    if (vsync) {
        words[18] = @bitCast(delta[0]);
        words[19] = @bitCast(delta[1]);
        words[21] = clicked;
    }
    words[20] = held;
    words[22] = @intFromBool(locked);
    for (words, 0..) |w, i| std.mem.writeInt(u32, out[i * 4 ..][0..4], w, .little);
    if (!vsync) return;
    if (!mutant("dvui-controls-edges-kept")) {
        pressed = @splat(0);
        clicked = 0;
    }
    if (!mutant("dvui-controls-delta-kept")) delta = @splat(0);
}
