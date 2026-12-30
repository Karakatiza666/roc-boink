//! audio.mixer.wasm: the mixer of hostlib/media for the audio worklet of platforms/web/www/audio.js.
//! The worklet has one thread, so the exports of a ring stand for the decoder thread of a native host.
//! Only `start`, `clip_new` and `release` touch the heap, and never during `render`.

const std = @import("std");
const media = @import("mixer");

const gpa = std.heap.c_allocator;

var mixer: media.Mixer = undefined;
var out: [2][media.block]f32 = undefined;
/// A post, a layout or a part of a clip on its way in. A longer post is refused by `scratch`.
var scratch_bytes: [256 * 1024]u8 align(8) = undefined;

/// Where to put `len` bytes, 0 when they are too many.
export fn scratch(len: u32) ?[*]u8 {
    return if (len <= scratch_bytes.len) &scratch_bytes else null;
}

/// 0, or 1 for no memory, 2 for a wrong layout, which is in `scratch`.
export fn start(rate: u32, layout_len: u32) u32 {
    mixer.init(gpa, .{ .rate = rate, .layout = scratch_bytes[0..layout_len] }) catch |e| return if (e == error.OutOfMemory) 1 else 2;
    return 0;
}

/// The two sides of the next block, one after the other.
export fn render() [*]const f32 {
    mixer.render(&out[0], &out[1]);
    return &out[0];
}

/// The frames so far.
export fn frames() f64 {
    return @floatFromInt(mixer.frames);
}

export fn post(len: u32) void {
    mixer.post(scratch_bytes[0..len]);
}

export fn reset() void {
    mixer.reset();
}

export fn hide(hidden: bool) void {
    mixer.setHidden(hidden);
}

export fn plays_hidden() bool {
    return mixer.playsHidden();
}

/// The voices in the table, for tests.
export fn voices() u32 {
    return mixer.count;
}

/// The memory for the samples of a new clip, null when there is none. The clip is silent until `clip_ready`.
/// A loop of 0 and 0 is the whole clip.
export fn clip_new(id: u32, n: u32, channels: u32, rate: u32, loop_start: u32, loop_end: u32) ?[*]i16 {
    const samples = gpa.alloc(i16, @as(usize, n) * channels) catch return null;
    mixer.setClip(id, .{ .frames = n, .channels = channels, .rate = rate, .samples = samples.ptr, .loop = .{ .start = loop_start, .end = loop_end } });
    return samples.ptr;
}

export fn stream_new(id: u32, n: u32, channels: u32, rate: u32, loop_start: u32, loop_end: u32) void {
    mixer.setClip(id, .{ .frames = n, .channels = channels, .rate = rate, .samples = null, .loop = .{ .start = loop_start, .end = loop_end } });
}

export fn clip_ready(id: u32) void {
    mixer.clipReady(id);
}

export fn clip_free(id: u32) void {
    mixer.freeClip(id);
}

/// A clip that no voice plays any more, 0 when there is none. The caller gives its memory back with `release`.
export fn clip_gone() u32 {
    return mixer.nextFreed() orelse 0;
}

export fn release(samples: [*]i16, count: u32) void {
    gpa.free(samples[0..count]);
}

var words: [4]u32 = undefined;

/// What ring `i` wants: [serial, clip, first frame, 1 for a loop], null for nothing.
export fn ring_wants(i: u32) ?*const [4]u32 {
    const r = mixer.rings[i].request() orelse return null;
    words = .{ r.serial, r.clip, r.from, @intFromBool(r.looped) };
    return &words;
}

export fn ring_begin(i: u32, serial: u32) void {
    mixer.rings[i].begin(serial);
}

export fn ring_space(i: u32) u32 {
    return mixer.rings[i].space();
}

/// Interleaved samples in `scratch`.
export fn ring_write(i: u32, count: u32, channels: u32) void {
    const samples: [*]const i16 = @ptrCast(&scratch_bytes);
    mixer.rings[i].write(samples[0..count], channels);
}

export fn ring_end(i: u32) void {
    mixer.rings[i].end();
}
