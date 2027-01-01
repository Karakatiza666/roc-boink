//! The input entries of `boink_engine.h` for core `Controls`: an event or the state of a gamepad in
//! the C layout goes to `hostlib/frame` `Devices`, and the key codes of the system become its bits.
//! No I/O, so its tests run on Linux.
const std = @import("std");
const builtin = @import("builtin");
const input = @import("host_frame").input;
const tt = std.testing;

/// `BOINK_INPUT_*`.
pub const What = enum(u32) { key, pointer, pointer_leave, motion, button, wheel, zoom, touch, virtual, lock, focus, rotation, unit };

/// `boink_pad`.
pub const Pad = extern struct {
    device: u64,
    model: u64,
    time_ns: u64,
    family: u32,
    rumble: u32,
    buttons: u32,
    left: [2]f32,
    right: [2]f32,
    l2: f32,
    r2: f32,
};

pub const Event = struct { what: u32, id: u64 = 0, x: f32 = 0, y: f32 = 0, z: f32 = 0, w: f32 = 0, time_ns: u64 = input.unknown_time };

/// Give `e` to the devices. An event that is not in the header does nothing.
pub fn event(d: *input.Devices, e: Event, comptime system: System) void {
    const what = std.enums.fromInt(What, e.what) orelse return;
    for ([_]f32{ e.x, e.y, e.z, e.w }) |v| if (!std.math.isFinite(v)) return;
    switch (what) {
        .key => {
            const key = keyOf(system, e.id) orelse return;
            const action = choice(input.Devices.KeyAction, &.{ .down, .repeat, .up }, e.x) orelse return;
            d.key(key, action, e.y != 0, e.time_ns);
        },
        .pointer => d.pointerMove(e.x, e.y),
        .pointer_leave => d.pointerLeave(),
        .motion => d.rawMotion(e.x, e.y),
        .button => {
            if (e.id >= std.enums.values(input.Button).len) return;
            d.button(std.enums.values(input.Button)[@intCast(e.id)], e.x != 0, e.y != 0, e.time_ns);
        },
        .wheel => d.wheel(e.x, e.y, e.z, e.w),
        .zoom => d.zoom(e.x),
        .touch => {
            const id: u32 = @truncate(e.id);
            switch (choice(enum { down, move, up, cancel }, &.{ .down, .move, .up, .cancel }, e.z) orelse return) {
                .down => d.touchDown(id, e.x, e.y, e.time_ns),
                .move => d.touchMove(id, e.x, e.y),
                .up => d.touchUp(id, e.x, e.y),
                .cancel => d.touchCancel(id),
            }
        },
        .virtual => {
            if (e.y == 0) return d.virtualUp(e.id, e.time_ns);
            if (e.x < 0 or e.x >= 32) return;
            d.virtualDown(e.id, @intFromFloat(e.x), e.time_ns);
        },
        .lock => {
            d.locked = e.x != 0;
            // The next place of the pointer is not a motion from the one before the lock.
            d.pointerLeave();
        },
        .focus => d.setFocus(e.x != 0, e.time_ns),
        .rotation => d.rotation = .{ e.x, e.y },
        .unit => if (e.x > 0) {
            d.unit = e.x;
        },
    }
}

fn choice(comptime T: type, comptime list: []const T, v: f32) ?T {
    inline for (list, 0..) |x, i| if (v == i) return x;
    return null;
}

pub fn padState(p: Pad) input.PadState {
    return .{
        .device = p.device,
        .model = p.model,
        .time_ns = p.time_ns,
        .family = std.enums.fromInt(input.Family, p.family) orelse .other,
        .rumble = p.rumble != 0,
        .buttons = p.buttons,
        .left = p.left,
        .right = p.right,
        .l2 = p.l2,
        .r2 = p.r2,
    };
}

/// Lines `KEY TAB LABEL` with key codes of the system, as the lines of kind 157 with W3C names. A key
/// that no game reads is left out.
pub fn labelLines(gpa: std.mem.Allocator, text: []const u8, comptime system: System) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse continue;
        const code = std.fmt.parseInt(u64, line[0..tab], 10) catch continue;
        const name = nameOf(system, code) orelse continue;
        if (tab + 1 == line.len) continue;
        if (out.items.len > 0) try out.append(gpa, '\n');
        try out.print(gpa, "{s}\t{s}", .{ name, line[tab + 1 ..] });
    }
    return out.toOwnedSlice(gpa);
}

// ---------------------------------------------------------------- key codes

pub const System = enum { macos, android, ios };

/// The system of this library. The recording sinks have the codes of the system that they stand for.
pub const own_system: System = if (builtin.os.tag == .ios) .ios else if (@hasDecl(@import("root"), "boink_nav_mobile") or builtin.abi.isAndroid()) .android else .macos;

/// The bit of a key by its code of the system, or null for a key that no game reads.
pub fn keyOf(comptime s: System, code: u64) ?u7 {
    const bits = comptime bitsOf(tableOf(s));
    if (code >= bits.len) return null;
    return bits[@intCast(code)];
}

fn nameOf(comptime s: System, code: u64) ?[]const u8 {
    for (tableOf(s)) |k| if (k[0] == code) return k[1];
    return null;
}

const Key = struct { u16, []const u8 };

fn tableOf(comptime s: System) []const Key {
    return switch (s) {
        .macos => &macos_keys,
        .android => &android_keys,
        .ios => &hid_keys,
    };
}

fn bitsOf(comptime table: []const Key) [lastOf(table) + 1]?u7 {
    @setEvalBranchQuota(1_000_000);
    var bits: [lastOf(table) + 1]?u7 = @splat(null);
    for (table) |k| bits[k[0]] = input.keyBit(k[1]) orelse @compileError("no key " ++ k[1]);
    return bits;
}

fn lastOf(comptime table: []const Key) u16 {
    var last: u16 = 0;
    for (table) |k| last = @max(last, k[0]);
    return last;
}

/// The keys of a row of codes that follow each other.
fn run(comptime first: u16, comptime prefix: []const u8, comptime names: []const u8) [names.len]Key {
    var keys: [names.len]Key = undefined;
    for (&keys, names, 0..) |*k, c, i| k.* = .{ first + i, prefix ++ &[_]u8{c} };
    return keys;
}

const letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";

/// The virtual key codes `kVK_*` of Carbon `HIToolbox/Events.h`. The host swaps 0x0A and 0x32 on an ISO
/// keyboard, where macOS gives them the other way round.
const macos_keys = [_]Key{
    .{ 0x00, "KeyA" },          .{ 0x01, "KeyS" },         .{ 0x02, "KeyD" },         .{ 0x03, "KeyF" },          .{ 0x04, "KeyH" },
    .{ 0x05, "KeyG" },          .{ 0x06, "KeyZ" },         .{ 0x07, "KeyX" },         .{ 0x08, "KeyC" },          .{ 0x09, "KeyV" },
    .{ 0x0A, "IntlBackslash" }, .{ 0x0B, "KeyB" },         .{ 0x0C, "KeyQ" },         .{ 0x0D, "KeyW" },          .{ 0x0E, "KeyE" },
    .{ 0x0F, "KeyR" },          .{ 0x10, "KeyY" },         .{ 0x11, "KeyT" },         .{ 0x12, "Digit1" },        .{ 0x13, "Digit2" },
    .{ 0x14, "Digit3" },        .{ 0x15, "Digit4" },       .{ 0x16, "Digit6" },       .{ 0x17, "Digit5" },        .{ 0x18, "Equal" },
    .{ 0x19, "Digit9" },        .{ 0x1A, "Digit7" },       .{ 0x1B, "Minus" },        .{ 0x1C, "Digit8" },        .{ 0x1D, "Digit0" },
    .{ 0x1E, "BracketRight" },  .{ 0x1F, "KeyO" },         .{ 0x20, "KeyU" },         .{ 0x21, "BracketLeft" },   .{ 0x22, "KeyI" },
    .{ 0x23, "KeyP" },          .{ 0x24, "Enter" },        .{ 0x25, "KeyL" },         .{ 0x26, "KeyJ" },          .{ 0x27, "Quote" },
    .{ 0x28, "KeyK" },          .{ 0x29, "Semicolon" },    .{ 0x2A, "Backslash" },    .{ 0x2B, "Comma" },         .{ 0x2C, "Slash" },
    .{ 0x2D, "KeyN" },          .{ 0x2E, "KeyM" },         .{ 0x2F, "Period" },       .{ 0x30, "Tab" },           .{ 0x31, "Space" },
    .{ 0x32, "Backquote" },     .{ 0x33, "Backspace" },    .{ 0x35, "Escape" },       .{ 0x36, "MetaRight" },     .{ 0x37, "MetaLeft" },
    .{ 0x38, "ShiftLeft" },     .{ 0x39, "CapsLock" },     .{ 0x3A, "AltLeft" },      .{ 0x3B, "ControlLeft" },   .{ 0x3C, "ShiftRight" },
    .{ 0x3D, "AltRight" },      .{ 0x3E, "ControlRight" }, .{ 0x40, "F17" },          .{ 0x41, "NumpadDecimal" }, .{ 0x43, "NumpadMultiply" },
    .{ 0x45, "NumpadAdd" },     .{ 0x47, "NumLock" },      .{ 0x4B, "NumpadDivide" }, .{ 0x4C, "NumpadEnter" },   .{ 0x4E, "NumpadSubtract" },
    .{ 0x4F, "F18" },           .{ 0x50, "F19" },          .{ 0x52, "Numpad0" },      .{ 0x53, "Numpad1" },       .{ 0x54, "Numpad2" },
    .{ 0x55, "Numpad3" },       .{ 0x56, "Numpad4" },      .{ 0x57, "Numpad5" },      .{ 0x58, "Numpad6" },       .{ 0x59, "Numpad7" },
    .{ 0x5A, "F20" },           .{ 0x5B, "Numpad8" },      .{ 0x5C, "Numpad9" },      .{ 0x5D, "IntlYen" },       .{ 0x5E, "IntlRo" },
    .{ 0x60, "F5" },            .{ 0x61, "F6" },           .{ 0x62, "F7" },           .{ 0x63, "F3" },            .{ 0x64, "F8" },
    .{ 0x65, "F9" },            .{ 0x67, "F11" },          .{ 0x69, "F13" },          .{ 0x6A, "F16" },           .{ 0x6B, "F14" },
    .{ 0x6D, "F10" },           .{ 0x6E, "ContextMenu" },  .{ 0x6F, "F12" },          .{ 0x71, "F15" },           .{ 0x72, "Insert" },
    .{ 0x73, "Home" },          .{ 0x74, "PageUp" },       .{ 0x75, "Delete" },       .{ 0x76, "F4" },            .{ 0x77, "End" },
    .{ 0x78, "F2" },            .{ 0x79, "PageDown" },     .{ 0x7A, "F1" },           .{ 0x7B, "ArrowLeft" },     .{ 0x7C, "ArrowRight" },
    .{ 0x7D, "ArrowDown" },     .{ 0x7E, "ArrowUp" },
};

/// The `KEYCODE_*` of Android's `KeyEvent`. The four of the D-pad are also those of a gamepad: the host
/// gives here only the ones of a keyboard.
const android_keys = run(7, "Digit", "0123456789") ++ run(29, "Key", letters) ++ run(131, "F", "123456789") ++ run(144, "Numpad", "0123456789") ++
    run(326, "F1", "3456789") ++ run(333, "F2", "01234") ++ [_]Key{
    .{ 19, "ArrowUp" },       .{ 20, "ArrowDown" },       .{ 21, "ArrowLeft" },       .{ 22, "ArrowRight" },   .{ 55, "Comma" },
    .{ 56, "Period" },        .{ 57, "AltLeft" },         .{ 58, "AltRight" },        .{ 59, "ShiftLeft" },    .{ 60, "ShiftRight" },
    .{ 61, "Tab" },           .{ 62, "Space" },           .{ 66, "Enter" },           .{ 67, "Backspace" },    .{ 68, "Backquote" },
    .{ 69, "Minus" },         .{ 70, "Equal" },           .{ 71, "BracketLeft" },     .{ 72, "BracketRight" }, .{ 73, "Backslash" },
    .{ 74, "Semicolon" },     .{ 75, "Quote" },           .{ 76, "Slash" },           .{ 82, "ContextMenu" },  .{ 92, "PageUp" },
    .{ 93, "PageDown" },      .{ 111, "Escape" },         .{ 112, "Delete" },         .{ 113, "ControlLeft" }, .{ 114, "ControlRight" },
    .{ 115, "CapsLock" },     .{ 117, "MetaLeft" },       .{ 118, "MetaRight" },      .{ 122, "Home" },        .{ 123, "End" },
    .{ 124, "Insert" },       .{ 140, "F10" },            .{ 141, "F11" },            .{ 142, "F12" },         .{ 143, "NumLock" },
    .{ 154, "NumpadDivide" }, .{ 155, "NumpadMultiply" }, .{ 156, "NumpadSubtract" }, .{ 157, "NumpadAdd" },   .{ 158, "NumpadDecimal" },
    .{ 160, "NumpadEnter" },  .{ 216, "IntlYen" },        .{ 217, "IntlRo" },
};

/// The usages of the HID page 7, which `UIKey.keyCode` gives.
const hid_keys = run(4, "Key", letters) ++ run(30, "Digit", "1234567890") ++ run(58, "F", "123456789") ++ run(89, "Numpad", "1234567890") ++
    run(104, "F1", "3456789") ++ run(111, "F2", "01234") ++ [_]Key{
    .{ 40, "Enter" },     .{ 41, "Escape" },        .{ 42, "Backspace" },     .{ 43, "Tab" },            .{ 44, "Space" },
    .{ 45, "Minus" },     .{ 46, "Equal" },         .{ 47, "BracketLeft" },   .{ 48, "BracketRight" },   .{ 49, "Backslash" },
    // The key of ISO keyboards that has `#` on many layouts.
    .{ 50, "Backslash" }, .{ 51, "Semicolon" },     .{ 52, "Quote" },         .{ 53, "Backquote" },      .{ 54, "Comma" },
    .{ 55, "Period" },    .{ 56, "Slash" },         .{ 57, "CapsLock" },      .{ 67, "F10" },            .{ 68, "F11" },
    .{ 69, "F12" },       .{ 73, "Insert" },        .{ 74, "Home" },          .{ 75, "PageUp" },         .{ 76, "Delete" },
    .{ 77, "End" },       .{ 78, "PageDown" },      .{ 79, "ArrowRight" },    .{ 80, "ArrowLeft" },      .{ 81, "ArrowDown" },
    .{ 82, "ArrowUp" },   .{ 83, "NumLock" },       .{ 84, "NumpadDivide" },  .{ 85, "NumpadMultiply" }, .{ 86, "NumpadSubtract" },
    .{ 87, "NumpadAdd" }, .{ 88, "NumpadEnter" },   .{ 99, "NumpadDecimal" }, .{ 100, "IntlBackslash" }, .{ 101, "ContextMenu" },
    .{ 135, "IntlRo" },   .{ 137, "IntlYen" },      .{ 224, "ControlLeft" },  .{ 225, "ShiftLeft" },     .{ 226, "AltLeft" },
    .{ 227, "MetaLeft" }, .{ 228, "ControlRight" }, .{ 229, "ShiftRight" },   .{ 230, "AltRight" },      .{ 231, "MetaRight" },
};

// ---------------------------------------------------------------- tests

fn bit(name: []const u8) u7 {
    return input.keyBit(name).?;
}

fn isDown(d: *const input.Devices, name: []const u8) bool {
    return d.keys_down[bit(name) / 32] >> @truncate(bit(name)) & 1 != 0;
}

test "each code of a system is one key, and each key has a code where the system has the key" {
    inline for (.{ System.macos, System.android, System.ios }) |s| {
        var codes: [512]bool = @splat(false);
        var seen: [input.key_count]bool = @splat(false);
        for (tableOf(s)) |k| {
            try tt.expect(!codes[k[0]]);
            codes[k[0]] = true;
            seen[bit(k[1])] = true;
        }
        const missing: []const []const u8 = switch (s) {
            .macos => &.{ "F21", "F22", "F23", "F24" },
            .android => &.{"IntlBackslash"},
            .ios => &.{},
        };
        for (missing) |name| {
            try tt.expect(!seen[bit(name)]);
            seen[bit(name)] = true;
        }
        for (seen) |there| try tt.expect(there);
    }
}

test "the codes of one key on the three systems" {
    try tt.expectEqual(bit("KeyW"), keyOf(.macos, 0x0D));
    try tt.expectEqual(bit("KeyW"), keyOf(.android, 51));
    try tt.expectEqual(bit("KeyW"), keyOf(.ios, 26));
    try tt.expectEqual(bit("F24"), keyOf(.android, 337));
    try tt.expectEqual(bit("F24"), keyOf(.ios, 115));
    try tt.expectEqual(bit("Digit0"), keyOf(.ios, 39));
    for ([_]u64{ 0x3F, 0x7F, 0x80, 1 << 40, std.math.maxInt(u64) }) |code| try tt.expectEqual(null, keyOf(.macos, code));
}

test "events reach the devices" {
    var d: input.Devices = .{};
    const Case = struct {
        d: *input.Devices,
        fn send(c: @This(), what: What, e: Event) void {
            var x = e;
            x.what = @backingInt(what);
            event(c.d, x, .macos);
        }
    };
    const c: Case = .{ .d = &d };
    const none = 0;

    c.send(.key, .{ .what = none, .id = 0x0D, .y = 1 });
    try tt.expect(!isDown(&d, "KeyW"));
    c.send(.key, .{ .what = none, .id = 0x0D });
    try tt.expect(isDown(&d, "KeyW"));
    // A key that is typed into a field still goes up.
    c.send(.key, .{ .what = none, .id = 0x0D, .x = 2, .y = 1 });
    try tt.expect(!isDown(&d, "KeyW"));
    c.send(.key, .{ .what = none, .id = 0x00, .x = 1 });
    try tt.expect(isDown(&d, "KeyA") and d.keys_pressed[0] & 1 == 0);

    c.send(.pointer, .{ .what = none, .x = 10, .y = 20 });
    c.send(.pointer, .{ .what = none, .x = 13, .y = 24 });
    try tt.expectEqual([2]f32{ 3, 4 }, d.motion);
    c.send(.pointer_leave, .{ .what = none });
    c.send(.pointer, .{ .what = none, .x = 50, .y = 60 });
    try tt.expectEqual([2]f32{ 3, 4 }, d.motion);
    c.send(.lock, .{ .what = none, .x = 1 });
    c.send(.motion, .{ .what = none, .x = 5, .y = 6 });
    try tt.expectEqual([2]f32{ 8, 10 }, d.motion);
    c.send(.lock, .{ .what = none });
    // The pointer has another place after the lock, which is no motion.
    c.send(.pointer, .{ .what = none, .x = 500, .y = 600 });
    try tt.expect(!d.locked);
    try tt.expectEqual([2]f32{ 8, 10 }, d.motion);

    c.send(.button, .{ .what = none, .id = 1, .x = 1 });
    try tt.expectEqual(0, d.buttons_down);
    c.send(.button, .{ .what = none, .id = 1, .x = 1, .y = 1 });
    try tt.expectEqual(2, d.buttons_down);
    c.send(.button, .{ .what = none, .id = 1 });
    try tt.expectEqual(0, d.buttons_down);
    c.send(.wheel, .{ .what = none, .x = 1, .y = 2, .z = 0, .w = 1 });
    try tt.expectEqual([2]f32{ 1, 2 }, d.wheel_motion);
    try tt.expectEqual([2]f32{ 0, 1 }, d.notches);
    c.send(.zoom, .{ .what = none, .x = 0.5 });
    try tt.expectEqual(0.5, d.zoom_motion);

    for ([_]f32{ 0, 1, 2 }, 0..) |phase, i| c.send(.touch, .{ .what = none, .id = 7, .x = @floatFromInt(i), .z = phase });
    try tt.expect(d.touches[0].?.ended and d.touches[0].?.at[0] == 2);
    c.send(.touch, .{ .what = none, .id = 8 });
    c.send(.touch, .{ .what = none, .id = 8, .z = 3 });
    try tt.expect(d.touches[1].?.canceled);

    c.send(.virtual, .{ .what = none, .id = 1, .x = 31, .y = 1 });
    try tt.expectEqual(@as(u32, 1) << 31, d.virtual_pressed);
    c.send(.virtual, .{ .what = none, .id = 1 });
    try tt.expectEqual(@as(u32, 1) << 31, d.virtual_released);

    c.send(.rotation, .{ .what = none, .x = 1, .y = -1 });
    try tt.expectEqual([2]f32{ 1, -1 }, d.rotation);
    c.send(.unit, .{ .what = none, .x = 2.5 });
    try tt.expectEqual(2.5, d.unit);

    c.send(.key, .{ .what = none, .id = 0x0D });
    c.send(.focus, .{ .what = none });
    try tt.expect(!isDown(&d, "KeyW") and !d.focused);
    c.send(.focus, .{ .what = none, .x = 1 });
    try tt.expect(d.focused);
}

test "events that are not in the header do nothing" {
    var d: input.Devices = .{};
    const nan = std.math.nan(f32);
    for ([_]Event{
        .{ .what = 13 },
        .{ .what = std.math.maxInt(u32) },
        .{ .what = 0, .id = 0x0D, .x = 3 },
        .{ .what = 0, .id = 0x0D, .x = 0.5 },
        .{ .what = 0, .id = std.math.maxInt(u64) },
        .{ .what = 1, .x = nan },
        .{ .what = 4, .id = 5, .x = 1, .y = 1 },
        .{ .what = 5, .y = std.math.inf(f32) },
        .{ .what = 7, .z = 4 },
        .{ .what = 7, .z = -1 },
        .{ .what = 8, .x = 32, .y = 1 },
        .{ .what = 8, .x = -1, .y = 1 },
        .{ .what = 11, .y = nan },
        .{ .what = 12, .x = 0 },
        .{ .what = 12, .x = -2 },
    }) |e| event(&d, e, .macos);
    try tt.expectEqualDeep(input.Devices{}, d);
}

test "labels" {
    const got = try labelLines(tt.allocator, "13\tZ\n0\tQ\n\n63\tfn\n12\t\nx\ty\n12 A\n41\t\u{f6}", .macos);
    defer tt.allocator.free(got);
    try tt.expectEqualStrings("KeyW\tZ\nKeyA\tQ\nSemicolon\t\u{f6}", got);
}

test "a gamepad in the C layout" {
    const s = padState(.{ .device = 1, .model = 2, .time_ns = 3, .family = 9, .rumble = 1, .buttons = 5, .left = .{ 0.5, -1 }, .right = .{ 1, 0 }, .l2 = 0.25, .r2 = 1 });
    try tt.expectEqual(input.PadState{ .device = 1, .model = 2, .time_ns = 3, .family = .other, .rumble = true, .buttons = 5, .left = .{ 0.5, -1 }, .right = .{ 1, 0 }, .l2 = 0.25, .r2 = 1 }, s);
}
