//! The `device` lines of a scripted window run (loop.zig): SDL's virtual joysticks as gamepads,
//! synthetic finger events, and checks of the words of core `Controls`. The words and their
//! indices are those of tests/unit/input_block.txt, which the web's device spec checks too.
//!
//!     device pad add NAME VENDOR PRODUCT rumble|still   ids in hex
//!     device pad set NAME BUTTON=0|1 AXIS=VALUE ...     SDL's names, as south=1 leftx=-32767
//!     device pad remove NAME
//!     device rumbled NAME LOW HIGH                      the last rumble that moved, 0 to 65535
//!     device touch down|move|up|cancel ID X Y ...       surface px, all in one turn
//!     device forget                                     drop the blocks seen
//!     device expect INDEX WORD                          a block since `forget` has the word
//!     device expect-touch W0 W1 W2 W3 W4 W5 W6          and this a touch slot

const std = @import("std");
const dvui = @import("dvui");
const controls = @import("controls.zig");
const Block = @import("host_frame").Block;

const c = dvui.backend.c;
const gpa = std.heap.c_allocator;

const Pad = struct {
    name: []const u8,
    id: c.SDL_JoystickID,
    handle: *c.SDL_Joystick,
    low: u16 = 0,
    high: u16 = 0,
};

/// A slot keeps its place, since SDL holds a pointer to it for the rumble.
var pads: [8]?Pad = @splat(null);
var blocks: std.ArrayList(Block) = .empty;
const MAX_BLOCKS = 256;

fn keep(b: *const Block) void {
    if (blocks.items.len == MAX_BLOCKS) _ = blocks.orderedRemove(0);
    blocks.append(gpa, b.*) catch {};
}

/// Null on success, else what is wrong.
pub fn run(w: []const []const u8) ?[]const u8 {
    controls.block_hook = &keep;
    const eq = std.mem.eql;
    if (eq(u8, w[0], "pad") and w.len >= 3) {
        if (eq(u8, w[1], "add") and w.len == 6) return add(w[2], w[3], w[4], eq(u8, w[5], "rumble"));
        const slot = find(w[2]) orelse return "no such pad";
        if (eq(u8, w[1], "remove")) {
            const p = slot.*.?;
            c.SDL_CloseJoystick(p.handle);
            _ = c.SDL_DetachVirtualJoystick(p.id);
            gpa.free(p.name);
            slot.* = null;
            return null;
        }
        if (eq(u8, w[1], "set")) {
            for (w[3..]) |setting| if (set(slot.*.?.handle, setting)) |why| return why;
            return null;
        }
    }
    if (eq(u8, w[0], "rumbled") and w.len == 4) {
        const p = (find(w[1]) orelse return "no such pad").*.?;
        const low = std.fmt.parseInt(u16, w[2], 10) catch return "bad motor";
        const high = std.fmt.parseInt(u16, w[3], 10) catch return "bad motor";
        if (p.low == low and p.high == high) return null;
        std.debug.print("[host] rumble of {s}: {d} {d}\n", .{ p.name, p.low, p.high });
        return "another rumble";
    }
    if (eq(u8, w[0], "touch") and w.len >= 5 and w.len % 4 == 1) {
        var events = std.mem.window([]const u8, w[1..], 4, 4);
        while (events.next()) |e| if (touch(e[0], e[1], e[2], e[3])) |why| return why;
        return null;
    }
    if (eq(u8, w[0], "forget")) {
        blocks.clearRetainingCapacity();
        return null;
    }
    if (eq(u8, w[0], "expect") and w.len == 3) {
        const at = std.fmt.parseInt(usize, w[1], 10) catch return "bad index";
        const want = std.fmt.parseInt(u32, w[2], 0) catch return "bad word";
        if (at >= @typeInfo(Block).array.len) return "bad index";
        for (blocks.items) |b| if (b[at] == want) return null;
        if (blocks.getLastOrNull()) |b| std.debug.print("[host] word {d} of the last of {d} blocks: 0x{x:0>8}\n", .{ at, blocks.items.len, b[at] });
        return "no block has the word";
    }
    if (eq(u8, w[0], "expect-touch") and w.len == 8) return expectTouch(w[1..]);
    return "unknown line";
}

fn find(name: []const u8) ?*?Pad {
    for (&pads) |*slot| if (slot.*) |p| if (std.mem.eql(u8, p.name, name)) return slot;
    return null;
}

fn add(name: []const u8, vendor: []const u8, product: []const u8, has_rumble: bool) ?[]const u8 {
    const slot = for (&pads) |*s| {
        if (s.* == null) break s;
    } else return "too many pads";
    var desc = std.mem.zeroes(c.SDL_VirtualJoystickDesc);
    desc.version = @sizeOf(c.SDL_VirtualJoystickDesc);
    desc.type = c.SDL_JOYSTICK_TYPE_GAMEPAD;
    desc.naxes = c.SDL_GAMEPAD_AXIS_COUNT;
    desc.nbuttons = c.SDL_GAMEPAD_BUTTON_COUNT;
    desc.vendor_id = std.fmt.parseInt(u16, vendor, 16) catch return "bad vendor";
    desc.product_id = std.fmt.parseInt(u16, product, 16) catch return "bad product";
    desc.userdata = slot;
    if (has_rumble) desc.Rumble = &rumbled;
    const id = c.SDL_AttachVirtualJoystick(&desc);
    if (id == 0) return std.mem.span(c.SDL_GetError());
    const handle = c.SDL_OpenJoystick(id) orelse return std.mem.span(c.SDL_GetError());
    // A trigger at rest is the least value of its axis.
    for ([_]c_int{ c.SDL_GAMEPAD_AXIS_LEFT_TRIGGER, c.SDL_GAMEPAD_AXIS_RIGHT_TRIGGER }) |axis| _ = c.SDL_SetJoystickVirtualAxis(handle, axis, std.math.minInt(i16));
    slot.* = .{ .name = gpa.dupe(u8, name) catch return "out of memory", .id = id, .handle = handle };
    return null;
}

fn rumbled(userdata: ?*anyopaque, low: u16, high: u16) callconv(.c) bool {
    const slot: *?Pad = @ptrCast(@alignCast(userdata.?));
    // SDL stops a rumble when its time ends, which can be before the script checks it.
    if (low == 0 and high == 0) return true;
    if (slot.*) |*p| {
        p.low = low;
        p.high = high;
    }
    return true;
}

fn set(handle: *c.SDL_Joystick, setting: []const u8) ?[]const u8 {
    const equals = std.mem.indexOfScalar(u8, setting, '=') orelse return "NAME=VALUE";
    var name: [32]u8 = undefined;
    const z = std.fmt.bufPrintSentinel(&name, "{s}", .{setting[0..equals]}, 0) catch return "bad name";
    const value = std.fmt.parseInt(i16, setting[equals + 1 ..], 10) catch return "bad value";
    const button = c.SDL_GetGamepadButtonFromString(z.ptr);
    if (button != c.SDL_GAMEPAD_BUTTON_INVALID) {
        return if (c.SDL_SetJoystickVirtualButton(handle, button, value != 0)) null else "button refused";
    }
    const axis = c.SDL_GetGamepadAxisFromString(z.ptr);
    if (axis == c.SDL_GAMEPAD_AXIS_INVALID) return "no such button or axis";
    return if (c.SDL_SetJoystickVirtualAxis(handle, axis, value)) null else "axis refused";
}

fn touch(phase: []const u8, id: []const u8, x: []const u8, y: []const u8) ?[]const u8 {
    const eq = std.mem.eql;
    const r = controls.surface orelse return "no surface";
    var count: c_int = 0;
    const windows = c.SDL_GetWindows(&count) orelse return "no window";
    defer c.SDL_free(@ptrCast(windows));
    if (count == 0) return "no window";
    var width: c_int = 0;
    var height: c_int = 0;
    _ = c.SDL_GetWindowSizeInPixels(windows[0], &width, &height);
    var ev = std.mem.zeroes(c.SDL_Event);
    ev.type = if (eq(u8, phase, "down")) c.SDL_EVENT_FINGER_DOWN else if (eq(u8, phase, "move")) c.SDL_EVENT_FINGER_MOTION else if (eq(u8, phase, "up")) c.SDL_EVENT_FINGER_UP else if (eq(u8, phase, "cancel")) c.SDL_EVENT_FINGER_CANCELED else return "down, move, up or cancel";
    ev.tfinger.touchID = 1;
    ev.tfinger.fingerID = std.fmt.parseInt(u32, id, 10) catch return "bad id";
    ev.tfinger.windowID = c.SDL_GetWindowID(windows[0]);
    ev.tfinger.x = (r.x + (std.fmt.parseFloat(f32, x) catch return "bad x")) / @as(f32, @floatFromInt(width));
    ev.tfinger.y = (r.y + (std.fmt.parseFloat(f32, y) catch return "bad y")) / @as(f32, @floatFromInt(height));
    return if (c.SDL_PushEvent(&ev)) null else "SDL refused the event";
}

/// The ten touch slots start at word 86, eight words each. The last one is the age.
fn expectTouch(words: []const []const u8) ?[]const u8 {
    var want: [7]u32 = undefined;
    for (&want, words) |*v, text| v.* = std.fmt.parseInt(u32, text, 0) catch return "bad word";
    for (blocks.items) |b| for (0..10) |i| if (std.mem.eql(u32, b[86 + 8 * i ..][0..7], &want)) return null;
    if (blocks.getLastOrNull()) |b| for (0..10) |i| if (b[86 + 8 * i] != 0) std.debug.print("[host] touch slot {d}: {any}\n", .{ i, b[86 + 8 * i ..][0..7] });
    return "no block has the touch";
}
