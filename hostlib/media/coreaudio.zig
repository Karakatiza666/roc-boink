//! The sound device of macOS and iOS for device.zig: the default output unit, which follows the
//! default device. miniaudio needs the headers of Apple's SDK, and the library is also built where no
//! SDK is. So the few functions have their names here and are found when the device opens.

const std = @import("std");
const builtin = @import("builtin");
const sys = @import("sys.zig");
const Render = @import("device.zig").Render;

const Status = i32;
const Unit = *opaque {};

const Description = extern struct { type: u32, subtype: u32, maker: u32, flags: u32 = 0, mask: u32 = 0 };
const Format = extern struct { rate: f64, id: u32, flags: u32, packet_bytes: u32, packet_frames: u32, frame_bytes: u32, channels: u32, bits: u32, reserved: u32 = 0 };
const Buffers = extern struct { count: u32, first: extern struct { channels: u32, bytes: u32, data: ?*anyopaque } };
const Callback = extern struct {
    call: *const fn (ctx: ?*anyopaque, flags: ?*u32, time: ?*const anyopaque, bus: u32, frames: u32, out: ?*Buffers) callconv(.c) Status,
    ctx: ?*anyopaque,
};
const Listener = *const fn (ctx: ?*anyopaque, unit: Unit, property: u32, scope: u32, element: u32) callconv(.c) void;

fn code(comptime name: *const [4]u8) u32 {
    return std.mem.readInt(u32, name, .big);
}

const scope_global = 0;
const scope_input = 1;
const property_format = 8;
const property_latency = 12;
const property_max_frames = 14;
const property_callback = 23;
const property_running = 2001;

/// The functions of AudioToolbox.
const Toolbox = struct {
    AudioComponentFindNext: *const fn (after: ?*anyopaque, d: *const Description) callconv(.c) ?*anyopaque,
    AudioComponentInstanceNew: *const fn (component: *anyopaque, out: *Unit) callconv(.c) Status,
    AudioComponentInstanceDispose: *const fn (u: Unit) callconv(.c) Status,
    AudioUnitSetProperty: *const fn (u: Unit, id: u32, scope: u32, element: u32, data: *const anyopaque, size: u32) callconv(.c) Status,
    AudioUnitGetProperty: *const fn (u: Unit, id: u32, scope: u32, element: u32, data: *anyopaque, size: *u32) callconv(.c) Status,
    AudioUnitAddPropertyListener: *const fn (u: Unit, id: u32, f: Listener, ctx: ?*anyopaque) callconv(.c) Status,
    AudioUnitInitialize: *const fn (u: Unit) callconv(.c) Status,
    AudioUnitUninitialize: *const fn (u: Unit) callconv(.c) Status,
    AudioOutputUnitStart: *const fn (u: Unit) callconv(.c) Status,
    AudioOutputUnitStop: *const fn (u: Unit) callconv(.c) Status,

    extern fn dlopen(path: [*:0]const u8, mode: c_int) ?*anyopaque;
    extern fn dlsym(library: *anyopaque, name: [*:0]const u8) ?*anyopaque;

    fn load() ?Toolbox {
        const library = dlopen("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox", 2) orelse return null;
        var t: Toolbox = undefined;
        inline for (@typeInfo(Toolbox).@"struct".field_names) |name| {
            @field(t, name) = @ptrCast(@alignCast(dlsym(library, name) orelse return null));
        }
        return t;
    }
};

pub const Output = struct {
    toolbox: Toolbox,
    unit: Unit,
    render: Render,
    ctx: *anyopaque,
    /// True while the host wants sound. A stop in that time is a lost device.
    wanted: bool = false,
    /// Core Audio told that the unit started or stopped.
    changed: std.atomic.Value(bool) = .init(false),

    pub fn open(render: Render, ctx: *anyopaque, rate: u32) ?*Output {
        const t = Toolbox.load() orelse return null;
        const subtype = if (builtin.os.tag == .macos) code("def ") else code("rioc");
        const component = t.AudioComponentFindNext(null, &.{ .type = code("auou"), .subtype = subtype, .maker = code("appl") }) orelse return null;
        const o = sys.heap.create(Output) catch return null;
        o.* = .{ .toolbox = t, .unit = undefined, .render = render, .ctx = ctx };
        if (t.AudioComponentInstanceNew(component, &o.unit) != 0) {
            sys.heap.destroy(o);
            return null;
        }
        if (!o.prepare(rate)) {
            o.close();
            return null;
        }
        return o;
    }

    fn prepare(o: *Output, rate: u32) bool {
        const t = o.toolbox;
        const is_float = 1;
        const is_packed = 8;
        const format: Format = .{ .rate = @floatFromInt(rate), .id = code("lpcm"), .flags = is_float | is_packed, .packet_bytes = 8, .packet_frames = 1, .frame_bytes = 8, .channels = 2, .bits = 32 };
        // iOS asks for up to 4,096 frames at once while the screen is locked.
        const max_frames: u32 = 4096;
        const callback: Callback = .{ .call = &fill, .ctx = o };
        return t.AudioUnitSetProperty(o.unit, property_format, scope_input, 0, &format, @sizeOf(Format)) == 0 and
            t.AudioUnitSetProperty(o.unit, property_max_frames, scope_global, 0, &max_frames, 4) == 0 and
            t.AudioUnitSetProperty(o.unit, property_callback, scope_input, 0, &callback, @sizeOf(Callback)) == 0 and
            t.AudioUnitAddPropertyListener(o.unit, property_running, &onChange, o) == 0 and
            t.AudioUnitInitialize(o.unit) == 0;
    }

    fn fill(ctx: ?*anyopaque, _: ?*u32, _: ?*const anyopaque, _: u32, frames: u32, out: ?*Buffers) callconv(.c) Status {
        const o: *Output = @ptrCast(@alignCast(ctx.?));
        const to = out orelse return 0;
        const data = to.first.data orelse return 0;
        o.render(o.ctx, @ptrCast(@alignCast(data)), @min(frames, to.first.bytes / 8));
        return 0;
    }

    /// On a thread of Core Audio. It makes no call: `AudioUnitUninitialize` holds the lock of the unit while it
    /// waits for this thread.
    fn onChange(ctx: ?*anyopaque, _: Unit, _: u32, _: u32, _: u32) callconv(.c) void {
        const o: *Output = @ptrCast(@alignCast(ctx.?));
        o.changed.store(true, .release);
    }

    pub fn start(o: *Output) bool {
        o.wanted = true;
        return o.toolbox.AudioOutputUnitStart(o.unit) == 0;
    }

    pub fn stop(o: *Output) void {
        o.wanted = false;
        _ = o.toolbox.AudioOutputUnitStop(o.unit);
    }

    /// On the thread that starts and closes the device.
    pub fn lost(o: *Output) bool {
        if (!o.wanted or !o.changed.swap(false, .acquire)) return false;
        var runs: u32 = 1;
        var size: u32 = 4;
        return o.toolbox.AudioUnitGetProperty(o.unit, property_running, scope_global, 0, &runs, &size) == 0 and runs == 0;
    }

    pub fn latencyNs(o: *const Output) u64 {
        var seconds: f64 = 0;
        var size: u32 = 8;
        if (o.toolbox.AudioUnitGetProperty(o.unit, property_latency, scope_global, 0, &seconds, &size) != 0) return 0;
        return if (seconds > 0 and seconds < 4) @intFromFloat(seconds * std.time.ns_per_s) else 0;
    }

    pub fn close(o: *Output) void {
        o.stop();
        _ = o.toolbox.AudioUnitUninitialize(o.unit);
        _ = o.toolbox.AudioComponentInstanceDispose(o.unit);
        sys.heap.destroy(o);
    }
};

/// Core Audio with the lock of its unit. A change of `running` is told on its own thread, and
/// `AudioUnitUninitialize` holds the lock until that thread is back.
const Fake = struct {
    var unit: u8 = 0;
    var listener: ?Listener = null;
    var ctx: ?*anyopaque = null;
    var running: u32 = 0;
    var locked = false;
    /// The calls that would wait for the lock without end.
    var stuck: u32 = 0;

    fn tell() void {
        if (listener) |f| f(ctx, @ptrCast(&unit), property_running, scope_global, 0);
    }
    fn setRunning(on: u32) void {
        running = on;
        tell();
    }
    fn find(_: ?*anyopaque, _: *const Description) callconv(.c) ?*anyopaque {
        return &unit;
    }
    fn new(_: *anyopaque, out: *Unit) callconv(.c) Status {
        out.* = @ptrCast(&unit);
        return 0;
    }
    fn ok(_: Unit) callconv(.c) Status {
        return 0;
    }
    fn set(_: Unit, _: u32, _: u32, _: u32, _: *const anyopaque, _: u32) callconv(.c) Status {
        return 0;
    }
    fn get(_: Unit, id: u32, _: u32, _: u32, data: *anyopaque, _: *u32) callconv(.c) Status {
        if (locked) stuck += 1;
        if (id == property_running) @as(*u32, @ptrCast(@alignCast(data))).* = running;
        return 0;
    }
    fn listen(_: Unit, _: u32, f: Listener, c: ?*anyopaque) callconv(.c) Status {
        listener = f;
        ctx = c;
        return 0;
    }
    fn begin(_: Unit) callconv(.c) Status {
        setRunning(1);
        return 0;
    }
    fn end(_: Unit) callconv(.c) Status {
        running = 0;
        return 0;
    }
    fn uninitialize(_: Unit) callconv(.c) Status {
        locked = true;
        defer locked = false;
        tell();
        return 0;
    }

    fn open() !*Output {
        listener = null;
        running = 0;
        stuck = 0;
        const o = try sys.heap.create(Output);
        o.* = .{
            .toolbox = .{ .AudioComponentFindNext = &find, .AudioComponentInstanceNew = &new, .AudioComponentInstanceDispose = &ok, .AudioUnitSetProperty = &set, .AudioUnitGetProperty = &get, .AudioUnitAddPropertyListener = &listen, .AudioUnitInitialize = &ok, .AudioUnitUninitialize = &uninitialize, .AudioOutputUnitStart = &begin, .AudioOutputUnitStop = &end },
            .unit = @ptrCast(&unit),
            .render = undefined,
            .ctx = undefined,
        };
        try std.testing.expect(o.prepare(48000));
        return o;
    }
};

test "a close while Core Audio tells of a change does not wait for the lock of the unit" {
    const o = try Fake.open();
    try std.testing.expect(o.start());
    o.close();
    try std.testing.expectEqual(0, Fake.stuck);
}

test "a stop of the system is a lost device, and a stop of the host is not" {
    const o = try Fake.open();
    defer o.close();
    try std.testing.expect(!o.lost());
    try std.testing.expect(o.start());
    try std.testing.expect(!o.lost());
    Fake.setRunning(0);
    try std.testing.expect(o.lost());
    try std.testing.expect(o.start());
    try std.testing.expect(!o.lost());
    o.stop();
    Fake.setRunning(0);
    try std.testing.expect(!o.lost());
}
