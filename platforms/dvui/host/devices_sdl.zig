//! The devices that DVUI's backend does not give, for the window host: gamepads and their rumble,
//! the labels of the keys, the time of each key and button event, and the menu focus of a post to
//! core `Controls.port`. The rest of core `Controls` comes from DVUI's events (pointer.zig).

const std = @import("std");
const dvui = @import("dvui");
const controls = @import("controls.zig");
const host_frame = @import("host_frame");
const tasks = @import("tasks.zig");

const c = dvui.backend.c;
const gpa = std.heap.c_allocator;
const input = host_frame.input;

/// The pads that are open, by their SDL instance id.
const Pad = struct { id: c.SDL_JoystickID, handle: *c.SDL_Gamepad, model: u64 };
var pads: std.ArrayList(Pad) = .empty;
var initialized = false;

/// The menu focus that a post asked for, applied in the next frame.
var focus_asked: ?input.FocusAction = null;

pub fn install() void {
    initialized = c.SDL_InitSubSystem(c.SDL_INIT_GAMEPAD);
    _ = c.SDL_AddEventWatch(&watch, null);
    controls.rumble_hook = &rumble;
    controls.focus_hook = &askFocus;
    controls.labels_hook = &labels;
    controls.fingers_from_host = true;
}

pub fn uninstall() void {
    c.SDL_RemoveEventWatch(&watch, null);
    for (pads.items) |p| c.SDL_CloseGamepad(p.handle);
    pads.clearAndFree(gpa);
    label_text.clearAndFree(gpa);
    if (initialized) c.SDL_QuitSubSystem(c.SDL_INIT_GAMEPAD);
    initialized = false;
}

/// Each key and button event's time, and a change of the keyboard layout.
fn watch(_: ?*anyopaque, ev: [*c]c.SDL_Event) callconv(.c) bool {
    const e: *c.SDL_Event = @ptrCast(ev);
    switch (e.type) {
        c.SDL_EVENT_KEY_DOWN, c.SDL_EVENT_KEY_UP => controls.stamp(.key, onTaskClock(e.common.timestamp)),
        c.SDL_EVENT_MOUSE_BUTTON_DOWN, c.SDL_EVENT_MOUSE_BUTTON_UP => controls.stamp(.button, onTaskClock(e.common.timestamp)),
        c.SDL_EVENT_KEYMAP_CHANGED => controls.devices.labels +%= 1,
        // Not `pointerLeave`: DVUI gives the moves of the frame after this.
        c.SDL_EVENT_WINDOW_MOUSE_ENTER => controls.devices.outside = false,
        c.SDL_EVENT_WINDOW_MOUSE_LEAVE => controls.devices.outside = true,
        c.SDL_EVENT_FINGER_DOWN, c.SDL_EVENT_FINGER_MOTION, c.SDL_EVENT_FINGER_UP, c.SDL_EVENT_FINGER_CANCELED => finger(e.type, e.tfinger),
        else => {},
    }
    return true;
}

/// One finger, with its own id. DVUI's events still make the first finger the primary pointer.
fn finger(kind: u32, f: c.SDL_TouchFingerEvent) void {
    var width: c_int = 0;
    var height: c_int = 0;
    if (!c.SDL_GetWindowSizeInPixels(c.SDL_GetWindowFromID(f.windowID), &width, &height)) return;
    const x = f.x * @as(f32, @floatFromInt(width));
    const y = f.y * @as(f32, @floatFromInt(height));
    const id: u32 = @truncate(f.fingerID);
    switch (kind) {
        c.SDL_EVENT_FINGER_DOWN => controls.finger(id, .down, x, y),
        c.SDL_EVENT_FINGER_MOTION => controls.finger(id, .move, x, y),
        c.SDL_EVENT_FINGER_UP => controls.finger(id, .up, x, y),
        else => controls.devices.touchCancel(id),
    }
}

/// A time of SDL's clock on the clock of the turns.
fn onTaskClock(sdl_ns: u64) u64 {
    const age = c.SDL_GetTicksNS() -| sdl_ns;
    return @as(u64, @intCast(tasks.clockNs())) -| age;
}

/// Before each vsync turn: the state of every gamepad.
pub fn poll() void {
    if (!initialized) return;
    c.SDL_UpdateGamepads();
    var count: c_int = 0;
    const ids = c.SDL_GetGamepads(&count);
    defer c.SDL_free(ids);
    const present: []const c.SDL_JoystickID = if (ids != null) ids[0..@intCast(count)] else &.{};
    var i: usize = 0;
    while (i < pads.items.len) {
        if (std.mem.indexOfScalar(c.SDL_JoystickID, present, pads.items[i].id) != null) {
            i += 1;
        } else c.SDL_CloseGamepad(pads.orderedRemove(i).handle);
    }
    for (present) |id| {
        for (pads.items) |p| {
            if (p.id == id) break;
        } else {
            const handle = c.SDL_OpenGamepad(id) orelse continue;
            pads.append(gpa, .{ .id = id, .handle = handle, .model = modelOf(handle) }) catch c.SDL_CloseGamepad(handle);
        }
    }
    var states: [8]input.PadState = undefined;
    const n = @min(states.len, pads.items.len);
    for (pads.items[0..n], states[0..n]) |p, *s| s.* = stateOf(p);
    controls.devices.readPads(states[0..n], @intCast(tasks.clockNs()));
}

fn modelOf(handle: *c.SDL_Gamepad) u64 {
    var hash = std.hash.Wyhash.init(0);
    hash.update(std.mem.asBytes(&c.SDL_GetGamepadVendor(handle)));
    hash.update(std.mem.asBytes(&c.SDL_GetGamepadProduct(handle)));
    const name = c.SDL_GetGamepadName(handle);
    if (name != null) hash.update(std.mem.span(name));
    return hash.final();
}

/// The buttons of core `Controls` in its bit order (packages/core/Controls.roc); -1: given by the
/// triggers, or none in SDL.
const buttons = [22]c_int{
    c.SDL_GAMEPAD_BUTTON_SOUTH,
    c.SDL_GAMEPAD_BUTTON_EAST,
    c.SDL_GAMEPAD_BUTTON_WEST,
    c.SDL_GAMEPAD_BUTTON_NORTH,
    c.SDL_GAMEPAD_BUTTON_LEFT_SHOULDER,
    c.SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER,
    -1,
    -1,
    c.SDL_GAMEPAD_BUTTON_BACK,
    c.SDL_GAMEPAD_BUTTON_START,
    c.SDL_GAMEPAD_BUTTON_LEFT_STICK,
    c.SDL_GAMEPAD_BUTTON_RIGHT_STICK,
    c.SDL_GAMEPAD_BUTTON_DPAD_UP,
    c.SDL_GAMEPAD_BUTTON_DPAD_DOWN,
    c.SDL_GAMEPAD_BUTTON_DPAD_LEFT,
    c.SDL_GAMEPAD_BUTTON_DPAD_RIGHT,
    c.SDL_GAMEPAD_BUTTON_GUIDE,
    c.SDL_GAMEPAD_BUTTON_TOUCHPAD,
    c.SDL_GAMEPAD_BUTTON_LEFT_PADDLE1,
    c.SDL_GAMEPAD_BUTTON_RIGHT_PADDLE1,
    c.SDL_GAMEPAD_BUTTON_LEFT_PADDLE2,
    c.SDL_GAMEPAD_BUTTON_RIGHT_PADDLE2,
};

fn stateOf(p: Pad) input.PadState {
    var held: u32 = 0;
    for (buttons, 0..) |b, i| {
        if (b >= 0 and c.SDL_GetGamepadButton(p.handle, b)) held |= @as(u32, 1) << @intCast(i);
    }
    const axis = struct {
        fn of(handle: *c.SDL_Gamepad, a: c_int) f32 {
            return @max(-1, @as(f32, @floatFromInt(c.SDL_GetGamepadAxis(handle, a))) / 32767);
        }
    }.of;
    return .{
        .device = @intCast(p.id),
        .model = p.model,
        .family = switch (c.SDL_GetGamepadType(p.handle)) {
            c.SDL_GAMEPAD_TYPE_XBOX360, c.SDL_GAMEPAD_TYPE_XBOXONE => .xbox,
            c.SDL_GAMEPAD_TYPE_PS3, c.SDL_GAMEPAD_TYPE_PS4, c.SDL_GAMEPAD_TYPE_PS5 => .playstation,
            c.SDL_GAMEPAD_TYPE_NINTENDO_SWITCH_PRO, c.SDL_GAMEPAD_TYPE_NINTENDO_SWITCH_JOYCON_LEFT, c.SDL_GAMEPAD_TYPE_NINTENDO_SWITCH_JOYCON_RIGHT, c.SDL_GAMEPAD_TYPE_NINTENDO_SWITCH_JOYCON_PAIR => .nintendo,
            else => .other,
        },
        .rumble = c.SDL_GetBooleanProperty(c.SDL_GetGamepadProperties(p.handle), c.SDL_PROP_GAMEPAD_CAP_RUMBLE_BOOLEAN, false),
        .buttons = held,
        .left = .{ axis(p.handle, c.SDL_GAMEPAD_AXIS_LEFTX), axis(p.handle, c.SDL_GAMEPAD_AXIS_LEFTY) },
        .right = .{ axis(p.handle, c.SDL_GAMEPAD_AXIS_RIGHTX), axis(p.handle, c.SDL_GAMEPAD_AXIS_RIGHTY) },
        .l2 = @max(0, axis(p.handle, c.SDL_GAMEPAD_AXIS_LEFT_TRIGGER)),
        .r2 = @max(0, axis(p.handle, c.SDL_GAMEPAD_AXIS_RIGHT_TRIGGER)),
    };
}

/// `pad`: the slot of core `Controls`; a desktop has no motor of its own (`phone_pad`).
fn rumble(pad: u32, low: f32, high: f32, ms: u32) void {
    if (pad >= input.phone_pad) return;
    const device = controls.devices.padDevice(pad) orelse return;
    for (pads.items) |p| if (p.id == device) {
        _ = c.SDL_RumbleGamepad(p.handle, strength(low), strength(high), ms);
    };
}

fn strength(v: f32) u16 {
    return @intFromFloat(std.math.clamp(v, 0, 1) * 65535);
}

fn askFocus(action: input.FocusAction) void {
    focus_asked = action;
    dvui.refresh(null, @src(), null);
}

/// Inside a frame: the focus that a post asked for. A press is Enter on the focused widget.
pub fn applyFocus() void {
    const action = focus_asked orelse return;
    focus_asked = null;
    switch (action) {
        .next, .down, .right => dvui.tabIndexNext(null),
        .previous, .up, .left => dvui.tabIndexPrev(null),
        .press => {
            const win = dvui.currentWindow();
            for ([_]@FieldType(dvui.Event.Key, "action"){ .down, .up }) |state| {
                _ = win.addEventKey(.{ .code = .enter, .action = state, .mod = .none }) catch {};
            }
        },
    }
}

/// The W3C codes whose labels depend on the layout, with their SDL scancodes.
const labelled = blk: {
    var list: []const struct { []const u8, c_int } = &.{};
    for (0..26) |i| list = list ++ .{.{ "Key" ++ &[1]u8{'A' + i}, c.SDL_SCANCODE_A + i }};
    for (1..10) |i| list = list ++ .{.{ "Digit" ++ &[1]u8{'0' + i}, c.SDL_SCANCODE_1 + i - 1 }};
    break :blk list ++ .{
        .{ "Digit0", c.SDL_SCANCODE_0 },
        .{ "Minus", c.SDL_SCANCODE_MINUS },
        .{ "Equal", c.SDL_SCANCODE_EQUALS },
        .{ "BracketLeft", c.SDL_SCANCODE_LEFTBRACKET },
        .{ "BracketRight", c.SDL_SCANCODE_RIGHTBRACKET },
        .{ "Backslash", c.SDL_SCANCODE_BACKSLASH },
        .{ "Semicolon", c.SDL_SCANCODE_SEMICOLON },
        .{ "Quote", c.SDL_SCANCODE_APOSTROPHE },
        .{ "Backquote", c.SDL_SCANCODE_GRAVE },
        .{ "Comma", c.SDL_SCANCODE_COMMA },
        .{ "Period", c.SDL_SCANCODE_PERIOD },
        .{ "Slash", c.SDL_SCANCODE_SLASH },
    };
};

var label_text: std.ArrayList(u8) = .empty;

/// Lines of `code TAB label` for the current layout.
fn labels() []const u8 {
    label_text.clearRetainingCapacity();
    for (labelled) |entry| {
        const name = c.SDL_GetKeyName(c.SDL_GetKeyFromScancode(@intCast(entry[1]), c.SDL_KMOD_NONE, false));
        if (name == null or name[0] == 0) continue;
        label_text.print(gpa, "{s}{s}\t{s}", .{ if (label_text.items.len > 0) "\n" else "", entry[0], std.mem.span(name) }) catch return "";
    }
    return label_text.items;
}
