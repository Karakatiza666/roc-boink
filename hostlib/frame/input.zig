//! The devices behind the input block of core `Controls`: keys, mouse, wheel, gamepads, touches and
//! virtual buttons. The host gives each event, `fill` writes the words of a turn. The rules are those
//! of platforms/web/www/controls.js and devices.js.
//!
//! - A level (what is held) is in every turn. An edge or a motion is in the next vsync turn only.
//! - The place of a pointer is in length units of the window that the host chooses (`Devices.unit`),
//!   and `View` maps it to device pixels of the surface.
//! - A time is in ns on the clock of the turns. A host that has no time for an event gives
//!   `unknown_time`, and the event has the age 0.
//! - A text field that has the focus takes the keys: the host gives `typing`.
const std = @import("std");
const builtin = @import("builtin");
const fixed = @import("fixed.zig");

pub const unknown_time = std.math.maxInt(u64);

/// The keys in the order of their bits, by the W3C `code` names.
const key_names = "KeyA KeyB KeyC KeyD KeyE KeyF KeyG KeyH KeyI KeyJ KeyK KeyL KeyM KeyN KeyO KeyP KeyQ KeyR KeyS KeyT KeyU KeyV KeyW KeyX KeyY KeyZ " ++
    "Digit0 Digit1 Digit2 Digit3 Digit4 Digit5 Digit6 Digit7 Digit8 Digit9 Numpad0 Numpad1 Numpad2 Numpad3 Numpad4 Numpad5 Numpad6 Numpad7 Numpad8 Numpad9 " ++
    "F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 Space Enter Escape Tab Backspace ArrowUp ArrowDown ArrowLeft ArrowRight " ++
    "ShiftLeft ShiftRight ControlLeft ControlRight AltLeft AltRight MetaLeft MetaRight " ++
    "Minus Equal BracketLeft BracketRight Backslash Semicolon Quote Backquote Comma Period Slash CapsLock " ++
    "Insert Delete Home End PageUp PageDown NumpadAdd NumpadSubtract NumpadMultiply NumpadDivide NumpadDecimal NumpadEnter " ++
    "F13 F14 F15 F16 F17 F18 F19 F20 F21 F22 F23 F24 IntlBackslash IntlRo IntlYen ContextMenu NumLock";
pub const key_count = 116;

/// The bit of the key with the W3C `code` name `code`, or null for a key that no game reads.
pub fn keyBit(code: []const u8) ?u7 {
    return bitIn(key_names, code);
}

/// The place of `name` in `names`, a list with spaces between.
pub fn bitIn(names: []const u8, name: []const u8) ?u7 {
    var it = std.mem.tokenizeScalar(u8, names, ' ');
    var i: u7 = 0;
    while (it.next()) |n| : (i += 1) if (std.mem.eql(u8, n, name)) return i;
    return null;
}

/// A button of the mouse: its bit in the W3C `buttons`.
pub const Button = enum(u3) { primary, secondary, middle, back, forward };

pub const Family = enum(u3) { xbox, playstation, nintendo, steam, other };

/// The state of one gamepad when a vsync turn starts.
pub const PadState = struct {
    /// This connection of the gamepad. It differs between two gamepads that are there together.
    device: u64,
    /// The model of the gamepad, such as a hash of its vendor, product and name. A gamepad that comes
    /// back gets the slot that its model had.
    model: u64,
    family: Family = .other,
    rumble: bool = false,
    /// The held buttons, bits 0 to 21 of a gamepad in packages/core/Controls.roc. The bits of L2 and
    /// R2 are not read: the triggers give them.
    buttons: u32 = 0,
    /// -1 to 1. Right and down are positive.
    left: [2]f32 = .{ 0, 0 },
    right: [2]f32 = .{ 0, 0 },
    /// 0 to 1. A gamepad with buttons for them gives 0 or 1.
    l2: f32 = 0,
    r2: f32 = 0,
    /// When the state last changed.
    time_ns: u64 = unknown_time,
};

pub const Rect = struct { x: f32, y: f32, w: f32, h: f32 };

/// The surface at a turn.
pub const View = struct {
    /// Device pixels.
    width: u32,
    height: u32,
    /// The device pixels of one CSS pixel.
    scale: f32,
    /// The place of the surface in the window, in the units of the events. Null with no surface: the
    /// places are those in the window.
    rect: ?Rect = null,
};

// Word indices in `Frame.Raw.fixed`.
const at_word = struct {
    const keys_down = fixed.input_at;
    const keys_pressed = fixed.input_at + 8;
    const pointer = fixed.input_at + 16;
    const motion = fixed.input_at + 18;
    const buttons_down = fixed.input_at + 20;
    const buttons_pressed = fixed.input_at + 21;
    const flags = fixed.input_at + 22;
    const keys_released = fixed.input_at + 23;
    const buttons_released = fixed.input_at + 27;
    const wheel = fixed.input_at + 28;
    const notches = fixed.input_at + 31;
    const surface = fixed.input_at + 32;
    const virtual = fixed.input_at + 35;
    const rotation = fixed.input_at + 38;
    const pads = fixed.input_at + 40;
    const touches = fixed.input_at + 72;
    const changes = fixed.input_at + 152;
};
const pad_words = 8;
const touch_words = 8;

const pad_slots = 4;
const touch_slots = 10;
const change_limit = 16;
/// The pointers that hold a virtual button at one time.
const virtual_pointers = 16;

// Source codes of a change. The code of a key is its bit.
const mouse_code = 128;
const pad_code = 160;
const virtual_code = 192;

/// The buttons of a gamepad that have a change code.
const pad_buttons = 22;
const l2_bit: u32 = 1 << 6;
const r2_bit: u32 = 1 << 7;
/// Bits 22 to 29 of a gamepad: up, down, left, right of the left stick, then of the right one.
const stick_bit = 22;
/// The levels at which a trigger or a direction of a stick goes down and up.
const press_level = 0.5;
const release_level = 0.4;

const Pad = struct {
    device: u64 = 0,
    model: ?u64 = null,
    generation: u16 = 0,
    connected: bool = false,
    /// Word 0 of the gamepad.
    info: u32 = 0,
    down: u32 = 0,
    pressed: u32 = 0,
    released: u32 = 0,
    left: u32 = 0,
    right: u32 = 0,
    triggers: u32 = 0,
    /// The next state gives what is held with no press: the focus was away.
    resync: bool = false,

    fn release(p: *Pad) void {
        p.released |= p.down;
        p.down = 0;
        p.left = 0;
        p.right = 0;
        p.triggers = 0;
    }
};

const Touch = struct {
    id: u32,
    at: [2]f32,
    /// The place at the last vsync turn.
    last: [2]f32,
    start: [2]f32,
    time_ns: u64,
    began: bool = true,
    ended: bool = false,
    canceled: bool = false,

    fn over(t: Touch) bool {
        return t.ended or t.canceled;
    }
};

const Virtual = struct { pointer: u64, button: u5 };

const Change = struct { code: u32, down: bool, pad: u2, time_ns: u64 };

pub const Devices = struct {
    /// The units of the window of one CSS pixel, for the motion of the mouse. A host that gives its
    /// places in CSS pixels keeps 1.
    unit: f32 = 1,
    /// The pointer is locked: `rawMotion` counts and `pointerMove` does not.
    locked: bool = false,
    /// A count that changes with the labels of the keys (kind 157).
    labels: u8 = 0,
    /// Yaw and pitch of the device in radians.
    rotation: [2]f32 = .{ 0, 0 },

    focused: bool = true,
    /// The main pointer of the machine is a finger. It says what a game shows before any input.
    touch_first: bool = builtin.abi.isAndroid() or builtin.os.tag == .ios,
    keys_down: [4]u32 = @splat(0),
    keys_pressed: [4]u32 = @splat(0),
    keys_released: [4]u32 = @splat(0),
    /// The place of the pointer. Null before the first event.
    at: ?[2]f32 = null,
    /// `at` gives the motion of the next move, and the pointer is over the window.
    follows: bool = false,
    /// The window says that the pointer left it, and not yet that it is back.
    outside: bool = false,
    /// CSS pixels.
    motion: [2]f32 = .{ 0, 0 },
    buttons_down: u32 = 0,
    buttons_pressed: u32 = 0,
    buttons_released: u32 = 0,
    wheel_motion: [2]f32 = .{ 0, 0 },
    zoom_motion: f32 = 0,
    notches: [2]f32 = .{ 0, 0 },
    /// The parts of a notch that `notches` does not have yet.
    notch_parts: [2]f32 = .{ 0, 0 },
    virtual: [virtual_pointers]?Virtual = @splat(null),
    virtual_pressed: u32 = 0,
    virtual_released: u32 = 0,
    pads: [pad_slots]Pad = @splat(.{}),
    touches: [touch_slots]?Touch = @splat(null),
    /// The latest changes, oldest first.
    changes: [change_limit]Change = undefined,
    change_count: usize = 0,

    pub const KeyAction = enum { down, repeat, up };

    /// A key goes down, repeats while it is held, or goes up. `bit`: `keyBit`.
    pub fn key(d: *Devices, bit: u7, action: KeyAction, typing: bool, time_ns: u64) void {
        const mask = maskOf(bit);
        const was_down = d.keys_down[bit / 32] & mask != 0;
        if (action == .up) {
            if (was_down) d.releaseKey(bit, time_ns);
            return;
        }
        if (typing) return;
        d.keys_down[bit / 32] |= mask;
        if (action == .repeat) return;
        d.keys_pressed[bit / 32] |= mask;
        if (!was_down) d.change(bit, true, 0, time_ns);
    }

    fn releaseKey(d: *Devices, bit: u7, time_ns: u64) void {
        d.keys_down[bit / 32] &= ~maskOf(bit);
        d.keys_released[bit / 32] |= maskOf(bit);
        d.change(bit, false, 0, time_ns);
    }

    /// The primary pointer (the mouse or the first finger) is at `x`, `y`.
    pub fn pointerMove(d: *Devices, x: f32, y: f32) void {
        if (d.locked) return;
        if (d.follows) if (d.at) |from| {
            d.motion[0] += (x - from[0]) / d.unit;
            d.motion[1] += (y - from[1]) / d.unit;
        };
        d.at = .{ x, y };
        d.follows = true;
    }

    /// The motion of the mouse under the lock, in CSS pixels.
    pub fn rawMotion(d: *Devices, dx: f32, dy: f32) void {
        if (!d.locked) return;
        d.motion[0] += dx;
        d.motion[1] += dy;
    }

    /// The pointer left the window, or its finger the screen: the next move gives no motion.
    pub fn pointerLeave(d: *Devices) void {
        d.follows = false;
    }

    /// A button goes down or up. `on_surface`: the press is on the surface. Another press counts only
    /// under the lock.
    pub fn button(d: *Devices, b: Button, down: bool, on_surface: bool, time_ns: u64) void {
        const mask = @as(u32, 1) << @backingInt(b);
        const was_down = d.buttons_down & mask != 0;
        if (down) {
            if (!d.locked and !on_surface) return;
            d.buttons_down |= mask;
            d.buttons_pressed |= mask;
        } else {
            d.buttons_down &= ~mask;
            if (was_down) d.buttons_released |= mask;
        }
        if (was_down != down) d.change(mouse_code + @as(u32, @backingInt(b)), down, 0, time_ns);
    }

    /// The wheel over the surface: the motion in CSS pixels (right and down are positive), and in
    /// notches, which can be parts of one.
    pub fn wheel(d: *Devices, dx: f32, dy: f32, notches_x: f32, notches_y: f32) void {
        d.wheel_motion[0] += dx;
        d.wheel_motion[1] += dy;
        for ([_]f32{ notches_x, notches_y }, &d.notches, &d.notch_parts) |add, *whole, *part| {
            // A turn of the other way drops the part of a notch.
            const sum = (if (part.* * add < 0) 0 else part.*) + add;
            whole.* += @trunc(sum);
            part.* = sum - @trunc(sum);
        }
    }

    /// A pinch, as log2 of the change of the scale: 1 is twice the size.
    pub fn zoom(d: *Devices, log2: f32) void {
        d.zoom_motion += log2;
    }

    /// `pointer` presses virtual button `n` (`data-control`). `pointer` is an id of the host.
    pub fn virtualDown(d: *Devices, pointer: u64, n: u5, time_ns: u64) void {
        const was_down = d.virtualBits() & maskOf(n) != 0;
        const slot = d.virtualOf(pointer) orelse for (&d.virtual) |*v| {
            if (v.* == null) break v;
        } else return;
        slot.* = .{ .pointer = pointer, .button = n };
        if (was_down) return;
        d.virtual_pressed |= maskOf(n);
        d.change(virtual_code + @as(u32, n), true, 0, time_ns);
    }

    /// `pointer` went up or was canceled. A pointer that holds no virtual button does nothing.
    pub fn virtualUp(d: *Devices, pointer: u64, time_ns: u64) void {
        const slot = d.virtualOf(pointer) orelse return;
        const n = slot.*.?.button;
        slot.* = null;
        // Another finger can hold the same button.
        if (d.virtualBits() & maskOf(n) != 0) return;
        d.virtual_released |= maskOf(n);
        d.change(virtual_code + @as(u32, n), false, 0, time_ns);
    }

    fn virtualOf(d: *Devices, pointer: u64) ?*?Virtual {
        for (&d.virtual) |*slot| if (slot.*) |v| if (v.pointer == pointer) return slot;
        return null;
    }

    fn virtualBits(d: *const Devices) u32 {
        var bits: u32 = 0;
        for (d.virtual) |slot| if (slot) |v| {
            bits |= maskOf(v.button);
        };
        return bits;
    }

    /// A finger touches the surface. The low 24 bits of `id` name it. An eleventh finger is left out.
    pub fn touchDown(d: *Devices, id: u32, x: f32, y: f32, time_ns: u64) void {
        const slot = for (&d.touches) |*t| {
            if (t.* == null) break t;
        } else return;
        const at = [2]f32{ x, y };
        slot.* = .{ .id = id, .at = at, .last = at, .start = at, .time_ns = time_ns };
    }

    pub fn touchMove(d: *Devices, id: u32, x: f32, y: f32) void {
        if (d.liveTouch(id)) |t| t.at = .{ x, y };
    }

    pub fn touchUp(d: *Devices, id: u32, x: f32, y: f32) void {
        const t = d.liveTouch(id) orelse return;
        t.at = .{ x, y };
        t.ended = true;
    }

    /// The system took the finger, as for a gesture of its own.
    pub fn touchCancel(d: *Devices, id: u32) void {
        if (d.liveTouch(id)) |t| t.canceled = true;
    }

    fn liveTouch(d: *Devices, id: u32) ?*Touch {
        for (&d.touches) |*slot| if (slot.*) |*t| if (t.id == id and !t.over()) return t;
        return null;
    }

    /// The `device` of the gamepad in `slot`, or null when the slot is free.
    pub fn padDevice(d: *const Devices, slot: u32) ?u64 {
        if (slot >= pad_slots or !d.pads[slot].connected) return null;
        return d.pads[slot].device;
    }

    /// The gamepads that are connected, before `fill` of each vsync turn at `now_ns`. The first four
    /// get a slot.
    pub fn readPads(d: *Devices, states: []const PadState, now_ns: u64) void {
        for (&d.pads, 0..) |*p, slot| {
            if (!p.connected or isAmong(states, p.*)) continue;
            d.padChanges(@intCast(slot), p.down, false, now_ns);
            p.release();
            p.connected = false;
            p.info = 0;
        }
        for (states) |s| {
            const slot = d.slotFor(s) orelse continue;
            const p = &d.pads[slot];
            p.info = 1 | @as(u32, @backingInt(s.family)) << 1 | @as(u32, @intFromBool(s.rumble)) << 4 | @as(u32, p.generation) << 16;
            if (!d.focused) {
                p.resync = true;
                continue;
            }
            const down = padBits(s, p.down);
            if (!p.resync) {
                const time = @min(s.time_ns, now_ns);
                d.padChanges(slot, down & ~p.down, true, time);
                d.padChanges(slot, p.down & ~down, false, time);
                p.pressed |= down & ~p.down;
                p.released |= p.down & ~down;
            }
            p.resync = false;
            p.down = down;
            p.left = halves(signed16(s.left[0]), signed16(s.left[1]));
            p.right = halves(signed16(s.right[0]), signed16(s.right[1]));
            p.triggers = halves(unsigned16(s.l2), unsigned16(s.r2));
        }
    }

    /// The slot of a gamepad: the one it has, else a free one, best the one its model had, then one
    /// that was never used. Null when all are taken.
    fn slotFor(d: *Devices, s: PadState) ?u2 {
        var same: ?u2 = null;
        var unused: ?u2 = null;
        var free: ?u2 = null;
        for (&d.pads, 0..) |*p, i| {
            const slot: u2 = @intCast(i);
            if (p.connected) {
                if (holds(p.*, s)) return slot;
                continue;
            }
            if (p.model == s.model) same = same orelse slot;
            if (p.model == null) unused = unused orelse slot;
            free = free orelse slot;
        }
        const slot = same orelse unused orelse free orelse return null;
        const p = &d.pads[slot];
        if (p.model != s.model) p.generation +%= 1;
        p.model = s.model;
        p.device = s.device;
        p.connected = true;
        p.resync = false;
        return slot;
    }

    fn padChanges(d: *Devices, slot: u2, bits: u32, down: bool, time_ns: u64) void {
        for (0..pad_buttons) |i| if (bits >> @intCast(i) & 1 != 0) d.change(pad_code + @as(u32, @intCast(i)), down, slot, time_ns);
    }

    /// The window has the focus or not. A lost focus releases every source.
    pub fn setFocus(d: *Devices, focused: bool, time_ns: u64) void {
        if (d.focused and !focused) d.releaseAll(time_ns);
        d.focused = focused;
    }

    /// Release every source: the window lost the focus or is hidden.
    pub fn releaseAll(d: *Devices, time_ns: u64) void {
        for (0..key_count) |i| {
            const bit: u7 = @intCast(i);
            if (d.keys_down[bit / 32] & maskOf(bit) != 0) d.releaseKey(bit, time_ns);
        }
        for (std.enums.values(Button)) |b| d.button(b, false, false, time_ns);
        for (&d.virtual) |*slot| if (slot.*) |v| d.virtualUp(v.pointer, time_ns);
        for (&d.touches) |*slot| if (slot.*) |*t| if (!t.ended) {
            t.canceled = true;
        };
        for (&d.pads, 0..) |*p, slot| {
            d.padChanges(@intCast(slot), p.down, false, time_ns);
            p.release();
            p.resync = true;
        }
    }

    /// Keep the latest `change_limit` changes in the order of their times.
    fn change(d: *Devices, code: u32, down: bool, pad: u2, time_ns: u64) void {
        var at = d.change_count;
        while (at > 0 and d.changes[at - 1].time_ns > time_ns) at -= 1;
        if (d.change_count == change_limit) {
            // The oldest one goes, which can be the new one.
            if (at == 0) return;
            at -= 1;
            std.mem.copyForwards(Change, d.changes[0..at], d.changes[1 .. at + 1]);
        } else {
            std.mem.copyBackwards(Change, d.changes[at + 1 .. d.change_count + 1], d.changes[at..d.change_count]);
            d.change_count += 1;
        }
        d.changes[at] = .{ .code = code, .down = down, .pad = pad, .time_ns = time_ns };
    }

    /// Write the input words of a turn at `now_ns` into `b`, where they are 0. After a vsync turn the
    /// edges and the motion are gone.
    pub fn fill(d: *Devices, b: *fixed.Block, vsync: bool, now_ns: u64, view: View) void {
        const map: Map = .init(view, d.unit);
        b[at_word.keys_down..][0..4].* = d.keys_down;
        if (d.at) |at| putFloats(b, at_word.pointer, &map.place(at));
        b[at_word.buttons_down] = d.buttons_down;
        b[at_word.flags] = @as(u32, @intFromBool(d.locked)) | @as(u32, @intFromBool(d.focused)) << 1 | @as(u32, @intFromBool(d.touch_first)) << 2 | @as(u32, @intFromBool(d.follows and !d.outside)) << 3 | @as(u32, d.labels) << 8;
        b[at_word.surface] = view.width;
        b[at_word.surface + 1] = view.height;
        b[at_word.surface + 2] = @bitCast(view.scale);
        b[at_word.virtual] = d.virtualBits();
        putFloats(b, at_word.rotation, &d.rotation);
        for (&d.pads, 0..) |*p, i| {
            b[at_word.pads + pad_words * i ..][0..7].* = .{ p.info, p.down, if (vsync) p.pressed else 0, if (vsync) p.released else 0, p.left, p.right, p.triggers };
        }
        d.fillTouches(b, vsync, now_ns, map);
        if (vsync) d.takeEdges(b, now_ns);
    }

    fn fillTouches(d: *Devices, b: *fixed.Block, vsync: bool, now_ns: u64, map: Map) void {
        for (&d.touches, 0..) |*slot, i| {
            const t = if (slot.*) |*t| t else continue;
            if (t.over() and !vsync) continue;
            if (t.time_ns == unknown_time) t.time_ns = now_ns;
            const at = at_word.touches + touch_words * i;
            const phase = if (vsync) @as(u32, @intFromBool(t.began)) << 1 | @as(u32, @intFromBool(t.ended)) << 2 | @as(u32, @intFromBool(t.canceled)) << 3 else 0;
            b[at] = 1 | phase | t.id << 8;
            putFloats(b, at + 1, &map.place(t.at));
            if (vsync) putFloats(b, at + 3, &.{ (t.at[0] - t.last[0]) * map.sx, (t.at[1] - t.last[1]) * map.sy });
            putFloats(b, at + 5, &map.place(t.start));
            b[at + 7] = std.math.lossyCast(u32, rounded(now_ns -| t.time_ns, std.time.ns_per_ms));
            if (!vsync) continue;
            t.began = false;
            t.last = t.at;
            if (t.over()) slot.* = null;
        }
    }

    fn takeEdges(d: *Devices, b: *fixed.Block, now_ns: u64) void {
        b[at_word.keys_pressed..][0..4].* = d.keys_pressed;
        b[at_word.keys_released..][0..4].* = d.keys_released;
        putFloats(b, at_word.motion, &d.motion);
        b[at_word.buttons_pressed] = d.buttons_pressed;
        b[at_word.buttons_released] = d.buttons_released;
        putFloats(b, at_word.wheel, &.{ d.wheel_motion[0], d.wheel_motion[1], d.zoom_motion });
        b[at_word.notches] = halves(std.math.lossyCast(i16, d.notches[0]), std.math.lossyCast(i16, d.notches[1]));
        b[at_word.virtual + 1] = d.virtual_pressed;
        b[at_word.virtual + 2] = d.virtual_released;
        b[at_word.changes] = @intCast(d.change_count);
        for (d.changes[0..d.change_count], b[at_word.changes + 1 ..][0..d.change_count]) |c, *word| {
            const age: u32 = @intCast(@min(rounded(now_ns -| c.time_ns, 100 * std.time.ns_per_us), std.math.maxInt(u19)));
            word.* = c.code | @as(u32, @intFromBool(c.down)) << 10 | @as(u32, c.pad) << 11 | age << 13;
        }

        d.keys_pressed = @splat(0);
        d.keys_released = @splat(0);
        d.motion = .{ 0, 0 };
        d.buttons_pressed = 0;
        d.buttons_released = 0;
        d.wheel_motion = .{ 0, 0 };
        d.zoom_motion = 0;
        d.notches = .{ 0, 0 };
        d.virtual_pressed = 0;
        d.virtual_released = 0;
        for (&d.pads) |*p| {
            p.pressed = 0;
            p.released = 0;
        }
        d.change_count = 0;
    }
};

/// From the units of the window to device pixels of the surface.
const Map = struct {
    sx: f32,
    sy: f32,
    left: f32,
    top: f32,

    fn init(v: View, unit: f32) Map {
        if (v.rect) |r| if (r.w > 0 and r.h > 0) return .{
            .sx = @as(f32, @floatFromInt(v.width)) / r.w,
            .sy = @as(f32, @floatFromInt(v.height)) / r.h,
            .left = r.x,
            .top = r.y,
        };
        return .{ .sx = v.scale / unit, .sy = v.scale / unit, .left = 0, .top = 0 };
    }

    fn place(m: Map, p: [2]f32) [2]f32 {
        return .{ (p[0] - m.left) * m.sx, (p[1] - m.top) * m.sy };
    }
};

/// The bit `bit` of its word of 32.
fn maskOf(bit: u7) u32 {
    return @as(u32, 1) << @truncate(bit);
}

fn holds(p: Pad, s: PadState) bool {
    return p.device == s.device and p.model == s.model;
}

fn isAmong(states: []const PadState, p: Pad) bool {
    for (states) |s| if (holds(p, s)) return true;
    return false;
}

/// The bits of a gamepad, with `was` those of the last read.
fn padBits(s: PadState, was: u32) u32 {
    const known = (@as(u32, 1) << pad_buttons) - 1;
    var bits = s.buttons & known & ~(l2_bit | r2_bit);
    if (isPast(s.l2, was & l2_bit != 0)) bits |= l2_bit;
    if (isPast(s.r2, was & r2_bit != 0)) bits |= r2_bit;
    for ([_][2]f32{ s.left, s.right }, 0..) |stick, i| {
        for ([_]f32{ -stick[1], stick[1], -stick[0], stick[0] }, 0..) |v, way| {
            const bit = @as(u32, 1) << @intCast(stick_bit + 4 * i + way);
            if (isPast(v, was & bit != 0)) bits |= bit;
        }
    }
    return bits;
}

fn isPast(v: f32, was_down: bool) bool {
    return v >= @as(f32, if (was_down) release_level else press_level);
}

/// -1 to 1 as an I16. A half goes up, as `Math.round` does.
fn signed16(v: f32) i16 {
    return @intFromFloat(@floor(@as(f64, clamp(v, -1)) * 32767 + 0.5));
}

fn unsigned16(v: f32) u16 {
    return @intFromFloat(@floor(@as(f64, clamp(v, 0)) * 65535 + 0.5));
}

/// `v` between `low` and 1, and 0 for a value that is no number.
fn clamp(v: f32, low: f32) f32 {
    return if (std.math.isNan(v)) 0 else std.math.clamp(v, low, 1);
}

/// Two 16-bit values as one word, the first in the low half.
fn halves(low: anytype, high: @TypeOf(low)) u32 {
    return @as(u16, @bitCast(low)) | @as(u32, @as(u16, @bitCast(high))) << 16;
}

fn putFloats(b: *fixed.Block, at: usize, values: []const f32) void {
    for (values, b[at..][0..values.len]) |v, *word| word.* = @bitCast(v);
}

/// `ns` in units of `unit` ns, to the nearest one.
fn rounded(ns: u64, unit: u64) u64 {
    return (ns +| unit / 2) / unit;
}

/// The focus actions of core `Controls`.
pub const FocusAction = enum(u32) { next, previous, up, down, left, right, press };

/// The longest rumble of one record, as on the web.
const rumble_max_ms = 5000;
/// The pad number of the motor of the phone.
pub const phone_pad = pad_slots;

/// The records of a post to core `Controls.port`, 0x80000002:
/// `sink.rumble(pad: u32, low: f32, high: f32, ms: u32)`, where the strengths are 0 to 1 and `pad` is a
/// slot or `phone_pad`, and `sink.focus(action: FocusAction)`. A press comes before the moves of its
/// post, because it acts on the element that has the focus before them. The records after a broken
/// one are left out.
pub fn devicePost(bytes: []const u8, sink: anytype) void {
    const words = bytes.len / 4;
    if (words == 0 or wordAt(bytes, 0) != 1) return;
    for ([_]bool{ true, false }) |is_first_walk| {
        var at: usize = 1;
        while (at < words) {
            const op = wordAt(bytes, at) & 0xFFFF;
            const len = wordAt(bytes, at) >> 16;
            if (len == 0 or len > words - at) break;
            if (op == 1 and len == 5 and is_first_walk) {
                const pad = wordAt(bytes, at + 1);
                if (pad <= phone_pad) sink.rumble(pad, strength(bytes, at + 2), strength(bytes, at + 3), @min(wordAt(bytes, at + 4), rumble_max_ms));
            } else if (op == 2 and len == 2) {
                if (std.enums.fromInt(FocusAction, wordAt(bytes, at + 1))) |action| {
                    if ((action == .press) == is_first_walk) sink.focus(action);
                }
            }
            at += len;
        }
    }
}

fn strength(bytes: []const u8, i: usize) f32 {
    return clamp(@bitCast(wordAt(bytes, i)), 0);
}

fn wordAt(b: []const u8, i: usize) u32 {
    return std.mem.readInt(u32, b[4 * i ..][0..4], .little);
}

test {
    _ = @import("input_test.zig");
}
