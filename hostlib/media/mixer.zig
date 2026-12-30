//! The sound mixer of all hosts: from the commands of packages/core/Audio.roc and decoded clips to
//! stereo samples. It has no threads and no system calls, and it allocates nothing after `init`.
//!
//! One thread, that of the audio device, calls everything here except the writer side of `Ring`.
//! It calls `post` with command bytes and then `render` for each block of `block` frames. The
//! commands of a post count from the start of the next block.
//!
//! - **Clips.** The host decodes a file and owns the samples. `setClip` announces a clip, with its
//!   samples or, for a stream, without them. `freeClip` fades the voices of the clip out, and then
//!   `nextFreed` gives its id: from then on the mixer does not read the samples.
//! - **Streams.** Each voice of a stream clip has one `Ring`. The decoder of the host looks at
//!   `Ring.request`, fills the ring, and goes back to the start of the file for a loop.
//! - **Voices.** At most `max_voices` have a place. Of those that can be heard, the `mixed` best are
//!   mixed: the highest priority first, then the loudest. The others keep their position.
//! - **No clicks.** Gain, pan, distance and pitch move in a line. A voice that stops, loses its
//!   place or is replaced fades out. A clip whose first or last sample is not near 0 gets a short
//!   fade there.
//! - **Buses.** A bus sums its voices and the buses that feed it, then runs its low-pass and its
//!   effects, and then its gain and its ducking. The master ends in a limiter.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// The frames of one `render`.
pub const block = 128;
pub const max_voices = 1024;
pub const max_buses = 64;
pub const max_effects = 64;
pub const max_rings = 8;
/// The slot of a clip is the low 12 bits of its id. The host puts a count into the other bits, so
/// an id that it freed does not name a later clip.
pub const max_clips = 4096;
/// The frames of a ring, a power of two: 1.4 s at 48 kHz.
pub const ring_frames = 1 << 16;

/// The first number that the mixer gives to a voice with number 0.
const own_ids = 0x80000000;
const ns_per_s = std.time.ns_per_s;
/// The speed of sound for the Doppler effect, in units per second.
const sound_speed = 343;
/// Voices that lost their place and fade out may be mixed on top of `mixed`.
const fading_extra = 16;
/// Below this gain (-100 dB) nobody hears a voice.
const inaudible = 1e-5;
/// A sample this far from 0 (-40 dB) at the start or the end of a clip gives a click.
const loud_edge = 328;
/// The fade at such an edge, in frames of the clip.
const edge_frames = 96;
/// The mean cut-off of the low-pass for a sound right behind the ear.
const behind_hz = 6000;

const V4 = @Vector(4, f32);

// ---------------------------------------------------------------- small parts

/// A value that moves in a line to `to`, over the `left` frames that its owner counts.
const Ramp = struct {
    now: f32,
    to: f32,

    fn at(x: f32) Ramp {
        return .{ .now = x, .to = x };
    }

    fn advance(r: *Ramp, left: u32) void {
        if (left <= block) r.now = r.to else r.now += (r.to - r.now) * block / @as(f32, @floatFromInt(left));
    }
};

const Vec = struct {
    x: Ramp,
    y: Ramp,
    z: Ramp,

    fn at(p: [3]f32) Vec {
        return .{ .x = .at(p[0]), .y = .at(p[1]), .z = .at(p[2]) };
    }

    fn aim(v: *Vec, p: [3]f32) void {
        v.x.to = p[0];
        v.y.to = p[1];
        v.z.to = p[2];
    }

    fn advance(v: *Vec, left: u32) void {
        v.x.advance(left);
        v.y.advance(left);
        v.z.advance(left);
    }

    pub fn now(v: *const Vec) [3]f32 {
        return .{ v.x.now, v.y.now, v.z.now };
    }
};

fn dot(a: [3]f32, b: [3]f32) f32 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

/// A state-variable filter of second order with no resonance (the trapezoidal form of A. Simper).
const Filter = struct {
    band: f32 = 0,
    low: f32 = 0,

    const Tuning = struct { g: f32, a1: f32, a2: f32, a3: f32 };
    const k = std.math.sqrt2;

    fn tune(hz: f32, rate: f32) Tuning {
        const g = @tan(std.math.pi * std.math.clamp(hz, 10, 0.45 * rate) / rate);
        const a1 = 1 / (1 + g * (g + k));
        return .{ .g = g, .a1 = a1, .a2 = g * a1, .a3 = g * g * a1 };
    }

    /// The state as if the filter had run on the line through the first two samples, so a filter
    /// that comes into a sound gives no click.
    fn primed(t: Tuning, samples: []const f32) Filter {
        const slope = if (samples.len > 1) samples[1] - samples[0] else 0;
        return .{ .band = slope / (2 * t.g), .low = samples[0] - slope * (t.g + k) / (2 * t.g) };
    }

    fn run(f: *Filter, comptime kind: enum { low, high }, t: Tuning, samples: []f32) void {
        var band = f.band;
        var low = f.low;
        for (samples) |*s| {
            const v3 = s.* - low;
            const v1 = t.a1 * band + t.a2 * v3;
            const v2 = low + t.a2 * band + t.a3 * v3;
            band = 2 * v1 - band;
            low = 2 * v2 - low;
            s.* = if (kind == .low) v2 else s.* - k * v1 - v2;
        }
        f.* = .{ .band = settled(band), .low = settled(low) };
    }
};

/// A decaying state ends at 0 and not in denormal numbers, which are slow.
fn settled(x: f32) f32 {
    return if (@abs(x) < 1e-15) 0 else x;
}

fn fromDb(db: f32) f32 {
    return @exp(db * (std.math.ln10 / 20.0));
}

/// The part of the way that a value goes in `frames` when it settles in `ms`.
fn easing(ms: f32, frames: f32, rate: f32) f32 {
    return 1 - @exp(-frames / (@max(ms, 0.01) * 0.001 * rate));
}

/// Equal power for the two voices of a crossfade.
fn fadeCurve(x: f32) f32 {
    return @sin(x * (std.math.pi / 2.0));
}

// ---------------------------------------------------------------- streams

/// The samples of one voice of a stream clip. The mixer reads, and one other thread writes. Counts
/// of frames are modulo 2^32.
pub const Ring = struct {
    /// `ring_frames` frames of one or two channels.
    samples: []i16 = &.{},
    // What the mixer wants. `wanted` changes last, 0 when nothing is wanted.
    wanted: std.atomic.Value(u32) = .init(0),
    clip: std.atomic.Value(u32) = .init(0),
    from: std.atomic.Value(u32) = .init(0),
    looped: std.atomic.Value(bool) = .init(false),
    read: std.atomic.Value(u32) = .init(0),
    // What the writer has done.
    filled: std.atomic.Value(u32) = .init(0),
    written: std.atomic.Value(u32) = .init(0),
    ended: std.atomic.Value(bool) = .init(false),

    /// Decode clip `clip` from frame `from`. After the end of the file a `looped` one goes on at
    /// frame 0. `serial` is new for each request.
    pub const Request = struct { serial: u32, clip: u32, from: u32, looped: bool };

    /// Writer: what the mixer wants from this ring now.
    pub fn request(r: *const Ring) ?Request {
        const serial = r.wanted.load(.acquire);
        if (serial == 0) return null;
        const out: Request = .{ .serial = serial, .clip = r.clip.load(.monotonic), .from = r.from.load(.monotonic), .looped = r.looped.load(.acquire) };
        return if (r.wanted.load(.monotonic) == serial) out else null;
    }

    /// Writer: the next `write` is the start of request `serial`.
    pub fn begin(r: *Ring, serial: u32) void {
        r.written.store(0, .monotonic);
        r.ended.store(false, .monotonic);
        r.filled.store(serial, .release);
    }

    /// Writer: the frames that `write` takes now.
    pub fn space(r: *const Ring) u32 {
        return ring_frames - (r.written.load(.monotonic) -% r.read.load(.acquire));
    }

    /// Writer: interleaved frames, at most `space`.
    pub fn write(r: *Ring, frames: []const i16, channels: u32) void {
        const at = r.written.load(.monotonic);
        const start = (at & (ring_frames - 1)) * channels;
        const first = @min(frames.len, ring_frames * channels - start);
        @memcpy(r.samples[start..][0..first], frames[0..first]);
        @memcpy(r.samples[0 .. frames.len - first], frames[first..]);
        r.written.store(at +% @as(u32, @intCast(frames.len / channels)), .release);
    }

    /// Writer: the file is over and does not loop.
    pub fn end(r: *Ring) void {
        r.ended.store(true, .release);
    }
};

// ---------------------------------------------------------------- clips

pub const Clip = struct {
    /// The frames of the whole clip.
    frames: u32,
    /// 1 or 2.
    channels: u32,
    /// Frames per second.
    rate: u32,
    /// `frames` interleaved frames, null for a stream.
    samples: ?[*]const i16,
    loop: Loop = .{},
};

/// The part of a clip that a looped voice repeats after it has played the start.
pub const Loop = extern struct {
    start: u32 = 0,
    /// The frame after the last one. 0: the end of the clip.
    end: u32 = 0,

    /// The loop of a clip with `frames` frames. The whole clip in place of one that is not inside it.
    pub fn of(l: Loop, frames: u32) Loop {
        return if (l.start < l.end and l.end <= frames) l else .{ .end = frames };
    }

    /// The frame of the clip after `frame` frames of a looped voice.
    fn wrap(l: Loop, frame: u64) u64 {
        return if (frame < l.end) frame else l.start + (frame - l.end) % (l.end - l.start);
    }

    fn wrapPlace(l: Loop, p: Place) Place {
        const end = @as(Place, l.end) << 32;
        return if (p < end) p else (@as(Place, l.start) << 32) + (p - end) % (@as(Place, l.end - l.start) << 32);
    }
};

const ClipSlot = struct {
    id: u32 = 0,
    clip: Clip = undefined,
    ready: bool = false,
    closing: bool = false,
    loud_start: bool = false,
    loud_end: bool = false,
    /// The voices that hold the clip.
    voices: u32 = 0,
    /// The voices of the clip that `choose` counted.
    counted: u32 = 0,
};

/// Where a voice reads its samples.
const Source = struct {
    samples: [*]const i16,
    channels: u32,
    /// The frames that exist: no frame at or past `frames`.
    frames: u32,
    /// The mask of the frame index of a ring.
    mask: u32 = std.math.maxInt(u32),
    /// Of a looped voice, but not for a ring, whose writer knows the loop.
    loop: ?Loop = null,

    fn sample(s: Source, frame: i64, channel: u32) f32 {
        const at: u32 = at: {
            if (s.mask != std.math.maxInt(u32)) {
                // The frame before the first one of the ring.
                if (frame < 0) return 0;
                // Counts of a ring wrap, so `frames` compares as a difference.
                const i: u32 = @truncate(@as(u64, @bitCast(frame)));
                if (@as(i32, @bitCast(i -% s.frames)) >= 0) return 0;
                break :at i & s.mask;
            }
            if (s.loop) |l| {
                // Only a loop from the first frame has its end before its start.
                if (frame < 0) break :at if (l.start == 0) @intCast(@mod(frame, l.end)) else return 0;
                break :at @intCast(l.wrap(@intCast(frame)));
            }
            if (frame < 0 or frame >= s.frames) return 0;
            break :at @intCast(frame);
        };
        return @as(f32, @floatFromInt(s.samples[at * s.channels + channel])) * (1.0 / 32768.0);
    }
};

/// A place in a clip in frames, with 32 bits of fraction.
const Place = u64;
const one_frame: Place = 1 << 32;

fn frameOf(p: Place) u32 {
    return @intCast(p >> 32);
}

/// The weights of 4 neighbours for a point `f` between the middle two (Catmull-Rom).
fn cubic(f: f32) V4 {
    const f2 = f * f;
    const f3 = f2 * f;
    return .{ -0.5 * f3 + f2 - 0.5 * f, 1.5 * f3 - 2.5 * f2 + 1, -1.5 * f3 + 2 * f2 + 0.5 * f, 0.5 * f3 - 0.5 * f2 };
}

fn fraction(p: Place) f32 {
    return @as(f32, @floatFromInt(@as(u32, @truncate(p)))) * (1.0 / 4294967296.0);
}

/// Read `left.len` samples from `start` with steps that change by `bend` per sample. A clip of two
/// channels fills `right` too, or gives the mean of its channels when `right` is null. Returns the
/// place after them.
fn fetch(src: Source, start: Place, step: Place, bend: i64, left: []f32, right: ?[]f32) Place {
    var p = start;
    var by = step;
    const n: u64 = left.len;
    const last = start +% n *% @max(step, step +% @as(u64, @bitCast(bend *% @as(i64, @intCast(n)))));
    const lowest = frameOf(start);
    const highest = frameOf(last) +% 3;
    // All reads lie inside the samples, with no wrap.
    const inside = if (src.mask == std.math.maxInt(u32))
        lowest > 0 and highest > lowest and highest <= if (src.loop) |l| l.end else src.frames
    else
        lowest & src.mask > 0 and (lowest & src.mask) + (highest -% lowest) <= src.mask and @as(i32, @bitCast(src.frames -% highest)) >= 0;
    if (inside) {
        const scale: V4 = @splat(if (src.channels == 2 and right == null) 0.5 / 32768.0 else 1.0 / 32768.0);
        for (left, 0..) |*l, i| {
            const at: usize = (frameOf(p) & src.mask) - 1;
            const w = cubic(fraction(p)) * scale;
            if (src.channels == 1) {
                const raw: @Vector(4, i16) = src.samples[at..][0..4].*;
                l.* = @reduce(.Add, w * @as(V4, @floatFromInt(raw)));
            } else {
                const raw: @Vector(8, i16) = src.samples[at * 2 ..][0..8].*;
                const x: @Vector(8, f32) = @floatFromInt(raw);
                const a = @reduce(.Add, w * @shuffle(f32, x, undefined, @Vector(4, i32){ 0, 2, 4, 6 }));
                const b = @reduce(.Add, w * @shuffle(f32, x, undefined, @Vector(4, i32){ 1, 3, 5, 7 }));
                if (right) |r| {
                    l.* = a;
                    r[i] = b;
                } else l.* = a + b;
            }
            p +%= by;
            by +%= @bitCast(bend);
        }
        return p;
    }
    for (left, 0..) |*l, i| {
        const w: [4]f32 = cubic(fraction(p));
        const at: i64 = frameOf(p);
        var out = [2]f32{ 0, 0 };
        for (0..src.channels) |c| for (w, 0..) |weight, k| {
            const neighbour = at + @as(i64, @intCast(k)) - 1;
            out[c] += weight * src.sample(neighbour, @intCast(c));
        };
        if (right) |r| {
            l.* = out[0];
            r[i] = out[1];
        } else l.* = if (src.channels == 2) 0.5 * (out[0] + out[1]) else out[0];
        p +%= by;
        by +%= @bitCast(bend);
        if (src.loop) |loop| p = loop.wrapPlace(p);
    }
    return p;
}

// ---------------------------------------------------------------- voices

pub const Voice = struct {
    /// The number of the caller, 0 for a voice that was replaced and fades out.
    id: u32,
    clip: u32,
    bus: u32,
    state: enum { waiting, playing },
    looped: bool,
    placed: bool,
    /// Voices count up, so a later one has the higher number.
    serial: u64,
    start_ns: u64,
    /// The frame of the mixer at which the voice started.
    started: u64 = 0,
    stop_ns: ?u64 = null,
    stop_ms: u32 = 0,
    place: Place,

    /// The frames until `gain`, `rate` and `at` are there.
    moving: u32 = 0,
    gain: Ramp,
    rate: Ramp,
    /// The place, or the pan in x.
    at: Vec,
    lowpass_hz: f32,
    send: f32,
    near: f32,
    far: f32,
    doppler: f32,
    priority: u8,
    limit: u32,

    /// The fade, 0 to 1, and its change per frame. With a negative change the voice ends at 0.
    fade: f32,
    fade_step: f32,
    /// 1 while the voice is among the mixed ones, 0 while it is not, and between them in a change.
    presence: f32 = 0,
    chosen: bool = false,
    /// The gains of both sides at the end of the last block, without the fade.
    left: f32 = 0,
    right: f32 = 0,
    distance: ?f32 = null,
    shift: f32 = 1,
    step: Place = 0,
    filters: [2]Filter = .{ .{}, .{} },
    filtered: bool = false,

    ring: ?u8 = null,
    ring_serial: u32 = 0,
    /// The ring ran empty. The voice waits until it has samples again.
    starved: bool = false,

    // Set by `prepare` for one block.
    next_left: f32 = 0,
    next_right: f32 = 0,
    next_step: Place = 0,
    cut_hz: f32 = 0,
    offset: u32 = 0,

    fn fadeOut(v: *Voice, frames: f32) void {
        const step = -1 / @max(frames, 1);
        // A fade that is faster stays.
        if (v.fade_step >= 0 or v.fade_step > step) v.fade_step = step;
        v.stop_ns = null;
    }
};

/// From the number of a voice to its place in the table: open addressing with linear probing.
const Index = struct {
    const size = 2 * max_voices;
    const none = std.math.maxInt(u16);
    const shift = 32 - @as(comptime_int, std.math.log2_int(u32, size));
    slots: [size]u16,

    fn home(id: u32) usize {
        return (id *% 0x9E3779B1) >> shift;
    }

    fn find(x: *const Index, voices: []const Voice, id: u32) ?usize {
        var i = home(id);
        while (x.slots[i] != none) : (i = (i + 1) % size) if (voices[x.slots[i]].id == id) return i;
        return null;
    }

    fn get(x: *const Index, voices: []const Voice, id: u32) ?u16 {
        return if (x.find(voices, id)) |i| x.slots[i] else null;
    }

    fn put(x: *Index, id: u32, at: u16) void {
        var i = home(id);
        while (x.slots[i] != none) i = (i + 1) % size;
        x.slots[i] = at;
    }

    /// Remove a number while `voices` still has it.
    fn remove(x: *Index, voices: []const Voice, id: u32) void {
        var hole = x.find(voices, id) orelse return;
        var i = hole;
        while (true) {
            i = (i + 1) % size;
            if (x.slots[i] == none) break;
            // An entry moves into the hole when its home is not after the hole.
            const from = home(voices[x.slots[i]].id);
            if ((i + size - from) % size >= (i + size - hole) % size) {
                x.slots[hole] = x.slots[i];
                hole = i;
            }
        }
        x.slots[hole] = none;
    }
};

// ---------------------------------------------------------------- buses and effects

const Stereo = [2][block]f32;
const silence: Stereo = .{ @splat(0), @splat(0) };

const Bus = struct {
    into: u32 = 0,
    /// What the layout says, for `reset`.
    first_gain: f32 = 1,
    pauses_hidden: bool = true,
    duck: ?struct { by: u32, db: f32, attack_ms: f32, release_ms: f32 } = null,

    gain: Ramp = .at(1),
    /// The low-pass of a command, on the scale of octaves. At the open end it is off.
    octave: Ramp,
    moving: u32 = 0,
    paused: bool = false,
    /// 1 while the voices of the bus run, 0 while they are frozen.
    run: f32 = 1,
    run_before: f32 = 1,
    run_step: f32 = 1,
    duck_db: f32 = 0,
    out_gain: f32 = 1,
    filters: [2]Filter = .{ .{}, .{} },
    filtered: bool = false,
    first_effect: u32 = 0,
    effects: u32 = 0,
    /// The peak of the last blocks, before the ducking.
    level: f32 = 0,
    sound: Stereo = silence,
};

const Effect = union(enum) {
    low_pass: struct { tuning: Filter.Tuning, filters: [2]Filter = .{ .{}, .{} } },
    high_pass: struct { tuning: Filter.Tuning, filters: [2]Filter = .{ .{}, .{} } },
    compress: Compressor,
    reverb: Reverb,
};

const Compressor = struct {
    threshold_db: f32,
    /// The part of a level above the threshold that goes away.
    slope: f32,
    attack: f32,
    release: f32,
    /// The gain now, in dB, at most 0.
    db: f32 = 0,

    const knee_db = 6;

    fn run(c: *Compressor, sound: *Stereo) void {
        for (&sound[0], &sound[1]) |*l, *r| {
            const peak = @max(@abs(l.*), @abs(r.*));
            const over = if (peak > 1e-6) @log(peak) * (20.0 / std.math.ln10) - c.threshold_db else -knee_db;
            const want = if (over <= -knee_db / 2)
                0
            else if (over < knee_db / 2)
                -c.slope * (over + knee_db / 2) * (over + knee_db / 2) / (2 * knee_db)
            else
                -c.slope * over;
            c.db += (want - c.db) * if (want < c.db) c.attack else c.release;
            const g = fromDb(c.db);
            l.* *= g;
            r.* *= g;
        }
        c.db = settled(c.db);
    }
};

/// A feedback delay network of 8 lines behind two all-pass filters per side. It adds the reverb to
/// the sound of the bus. The sends of the voices reach only the reverb.
const Reverb = struct {
    seconds: f32,
    damping: f32,
    send: Stereo = silence,
    lines: [lines_n]Line = undefined,
    diffusers: [4]Line = undefined,
    /// Keeps the level of the reverb equal for all `seconds`.
    level: f32 = 0,
    /// The blocks since the last input. It ends the work when the tail is over.
    quiet: u32 = std.math.maxInt(u32),

    const lines_n = 8;
    // Lengths in ms with no common factor in samples, so that the echoes do not meet.
    const line_ms = [lines_n]f32{ 31.7, 37.1, 41.1, 43.7, 47.9, 53.3, 59.9, 67.3 };
    const diffuser_ms = [4]f32{ 4.77, 12.61, 5.31, 13.93 };

    const Line = struct {
        samples: []f32,
        at: u32 = 0,
        feedback: f32 = 0,
        low: f32 = 0,
    };

    fn lineOf(gpa: Allocator, ms: f32, rate: f32) Allocator.Error!Line {
        const samples = try gpa.alloc(f32, @as(usize, @intFromFloat(ms * 0.001 * rate)) | 1);
        @memset(samples, 0);
        return .{ .samples = samples };
    }

    fn init(gpa: Allocator, seconds: f32, damping: f32, rate: f32) Allocator.Error!Reverb {
        var r: Reverb = .{ .seconds = seconds, .damping = damping };
        for (&r.lines, line_ms) |*line, ms| {
            line.* = try lineOf(gpa, ms, rate);
            // Each round loses the part that gives -60 dB after `seconds`.
            const round = @as(f32, @floatFromInt(line.samples.len)) / rate;
            line.feedback = fromDb(-60 * round / seconds);
            r.level += @sqrt(1 - line.feedback * line.feedback) / lines_n;
        }
        for (&r.diffusers, diffuser_ms) |*line, ms| line.* = try lineOf(gpa, ms, rate);
        return r;
    }

    fn diffuse(line: *Line, x: f32) f32 {
        const old = line.samples[line.at];
        const in = x + 0.6 * old;
        line.samples[line.at] = settled(in);
        line.at = if (line.at + 1 == line.samples.len) 0 else line.at + 1;
        return old - 0.6 * in;
    }

    fn run(r: *Reverb, sound: *Stereo, rate: f32) void {
        const input = @max(peakOf(sound), peakOf(&r.send));
        const tail: u32 = @intFromFloat((r.seconds * 1.7 + 0.2) * rate / block);
        if (input > 1e-6) r.quiet = 0 else r.quiet +|= 1;
        if (r.quiet > tail) return;
        for (0..block) |i| {
            const in_l = diffuse(&r.diffusers[1], diffuse(&r.diffusers[0], sound[0][i] + r.send[0][i]));
            const in_r = diffuse(&r.diffusers[3], diffuse(&r.diffusers[2], sound[1][i] + r.send[1][i]));
            var out: [lines_n]f32 = undefined;
            var sum: f32 = 0;
            for (&r.lines, &out) |*line, *o| {
                line.low += (1 - r.damping) * (line.samples[line.at] - line.low);
                o.* = line.low * line.feedback;
                sum += o.*;
            }
            // A Householder matrix mixes the lines with no loss.
            for (&r.lines, out, 0..) |*line, o, k| {
                const in = if (k % 2 == 0) in_l else in_r;
                line.samples[line.at] = settled(in + o - sum * (2.0 / @as(f32, lines_n)));
                line.at = if (line.at + 1 == line.samples.len) 0 else line.at + 1;
            }
            sound[0][i] += r.level * (out[0] + out[2] - out[4] + out[6]);
            sound[1][i] += r.level * (out[1] - out[3] + out[5] + out[7]);
        }
        for (&r.lines) |*line| line.low = settled(line.low);
        r.send = silence;
    }
};

fn peakOf(sound: *const Stereo) f32 {
    const V8 = @Vector(8, f32);
    var most: V8 = @splat(0);
    for (sound) |*side| {
        var i: usize = 0;
        while (i < block) : (i += 8) most = @max(most, @abs(@as(V8, side[i..][0..8].*)));
    }
    return @reduce(.Max, most);
}

/// Keeps the master below full scale. It sees `ahead` frames before they sound, so its gain is down
/// before a peak comes. Below the ceiling the sound passes unchanged.
const Limiter = struct {
    late: [2][ahead]f32 = .{ @splat(0), @splat(0) },
    at: u32 = 0,
    /// The gains that the last `ahead` frames need.
    needs: [ahead]f32 = @splat(1),
    /// The gain after the release, and its last `ahead` values. Their mean is the gain.
    held: f32 = 1,
    line: [ahead]f32 = @splat(1),
    sum: f64 = ahead,
    /// The frames since a need below 1.
    calm: u32 = calm_after,

    const ahead = 64;
    const ceiling = 0.98;
    const calm_after = 1 << 16;

    fn run(m: *Limiter, sound: *Stereo, release: f32) void {
        if (peakOf(sound) > ceiling) m.calm = 0;
        const active = m.calm < calm_after;
        for (&sound[0], &sound[1]) |*l, *r| {
            var g: f32 = 1;
            if (active) {
                const peak = @max(@abs(l.*), @abs(r.*));
                m.needs[m.at] = if (peak > ceiling) ceiling / peak else 1;
                const need = @reduce(.Min, @as(@Vector(ahead, f32), m.needs));
                m.held = @min(need, m.held + (1 - m.held) * release);
                m.sum += @as(f64, m.held) - m.line[m.at];
                m.line[m.at] = m.held;
                g = @floatCast(m.sum / ahead);
            }
            const now = [2]f32{ m.late[0][m.at], m.late[1][m.at] };
            m.late[0][m.at] = l.*;
            m.late[1][m.at] = r.*;
            l.* = std.math.clamp(now[0] * g, -1, 1);
            r.* = std.math.clamp(now[1] * g, -1, 1);
            m.at = (m.at + 1) % ahead;
        }
        if (!active) return;
        m.calm += block;
        if (m.calm >= calm_after) {
            m.needs = @splat(1);
            m.line = @splat(1);
            m.sum = ahead;
            m.held = 1;
        }
    }
};

// ---------------------------------------------------------------- the words of a list

const Words = struct {
    bytes: []const u8,

    fn int(w: Words, at: usize) u32 {
        return std.mem.readInt(u32, w.bytes[4 * at ..][0..4], .little);
    }

    fn long(w: Words, at: usize) u64 {
        return w.int(at) | @as(u64, w.int(at + 1)) << 32;
    }

    /// A number from `least` to `most`. Anything that is no number is `least`.
    fn number(w: Words, at: usize, least: f32, most: f32) f32 {
        const x: f32 = @bitCast(w.int(at));
        return if (x >= least) @min(x, most) else least;
    }

    fn point(w: Words, at: usize) [3]f32 {
        var out: [3]f32 = undefined;
        for (&out, 0..) |*x, i| {
            const v: f32 = @bitCast(w.int(at + i));
            x.* = if (std.math.isFinite(v)) std.math.clamp(v, -1e9, 1e9) else 0;
        }
        return out;
    }

    fn len(w: Words) usize {
        return w.bytes.len / 4;
    }
};

const Record = struct { op: u16, args: Words };

/// The records of a list. It ends at a record with a wrong length.
const Records = struct {
    words: Words,
    at: usize = 1,

    fn of(bytes: []const u8) ?Records {
        const words: Words = .{ .bytes = bytes };
        return if (words.len() >= 1 and words.int(0) == 1) .{ .words = words } else null;
    }

    fn next(r: *Records) ?Record {
        const rest = r.words.len() - r.at;
        if (rest == 0) return null;
        const head = r.words.int(r.at);
        var length: usize = head >> 16;
        var header: usize = 1;
        if (length == 0) {
            if (rest < 2) return null;
            length = r.words.int(r.at + 1);
            header = 2;
        }
        if (length < header or length > rest) return null;
        const from = r.at + header;
        r.at += length;
        return .{ .op = @truncate(head), .args = .{ .bytes = r.words.bytes[4 * from .. 4 * r.at] } };
    }
};

// ---------------------------------------------------------------- the mixer

pub const LayoutError = error{ NotALayout, WrongBus, TooManyBuses, TooManyEffects, EffectBeforeBus };

pub const Options = struct {
    /// Frames per second of the device.
    rate: u32,
    /// The bytes of `Audio.open!`. Empty: the master bus only.
    layout: []const u8 = &.{},
    /// The voices that are mixed at once.
    mixed: u32 = 64,
    /// How many voices of stream clips can have samples at once, at most `max_rings`.
    rings: u32 = max_rings,
};

pub const Mixer = struct {
    rate: u32,
    rate_f: f32,
    mixed: u32,
    /// The frames that `render` gave so far: the clock.
    frames: u64,
    hidden: bool,

    voices: [max_voices]Voice,
    /// `used[i]` is the place of the i-th voice in `voices`, and after `count` come the free places.
    used: [max_voices]u16,
    count: u32,
    index: Index,
    next_id: u32,
    next_serial: u64,

    clips: [max_clips]ClipSlot,
    freed: [max_clips]u32,
    freed_from: u32,
    freed_to: u32,

    rings: [max_rings]Ring,
    ring_busy: [max_rings]bool,
    ring_serial: u32,

    buses: [max_buses]Bus,
    bus_count: u32,
    effects: [max_effects]Effect,
    effect_count: u32,
    /// The effect that gets the sends: the first reverb in the order of the buses.
    reverb: ?u32,
    limiter: Limiter,

    ear: Vec,
    ear_right: Vec,
    ear_forward: Vec,
    ear_moving: u32,
    /// The frame of the last positions, for the length of the next move.
    moved_at: u64,

    /// Make the mixer in place, because it is large. `gpa` gives the memory of the rings and the
    /// reverbs, which lives as long as the mixer. After an error the mixer is not valid.
    pub fn init(m: *Mixer, gpa: Allocator, o: Options) (Allocator.Error || LayoutError)!void {
        // Field by field: a literal of the whole mixer would be on the stack or in the constant data
        // of the program. `undefined` fills the arrays that need no value.
        m.* = undefined;
        m.rate = o.rate;
        m.rate_f = @floatFromInt(o.rate);
        m.mixed = @min(o.mixed, max_voices);
        m.frames = 0;
        m.hidden = false;
        m.count = 0;
        m.next_id = own_ids;
        m.next_serial = 1;
        @memset(&m.index.slots, Index.none);
        @memset(&m.clips, .{});
        m.freed_from = 0;
        m.freed_to = 0;
        m.ring_serial = 0;
        @memset(&m.rings, .{});
        @memset(&m.ring_busy, true);
        m.bus_count = 1;
        m.effect_count = 0;
        m.reverb = null;
        m.limiter = .{};
        m.ear = .at(.{ 0, 0, 0 });
        m.ear_right = .at(.{ 1, 0, 0 });
        m.ear_forward = .at(.{ 0, 0, -1 });
        m.ear_moving = 0;
        m.moved_at = 0;
        for (&m.used, 0..) |*u, i| u.* = @intCast(i);
        for (m.rings[0..@min(o.rings, max_rings)], m.ring_busy[0..@min(o.rings, max_rings)]) |*ring, *busy| {
            ring.samples = try gpa.alloc(i16, 2 * ring_frames);
            busy.* = false;
        }
        m.buses[0] = .{ .octave = .at(m.openOctave()) };
        if (o.layout.len > 0) try m.readLayout(gpa, o.layout);
    }

    /// The octave of the low-pass of a bus at which it is off.
    pub fn openOctave(m: *const Mixer) f32 {
        return @log2(0.45 * m.rate_f);
    }

    fn octaveOf(m: *const Mixer, hz: f32) f32 {
        return if (hz <= 0) m.openOctave() else @min(@log2(@max(hz, 10)), m.openOctave());
    }

    fn readLayout(m: *Mixer, gpa: Allocator, layout: []const u8) (Allocator.Error || LayoutError)!void {
        var records = Records.of(layout) orelse return error.NotALayout;
        var buses: u32 = 0;
        while (records.next()) |r| {
            const w = r.args;
            const effect: Effect = switch (r.op) {
                0x10 => {
                    if (w.len() < 7) return error.NotALayout;
                    if (buses == max_buses) return error.TooManyBuses;
                    const into = if (buses == 0) 0 else w.int(0);
                    // The sound goes from the last bus to the first.
                    if (buses > 0 and into >= buses) return error.WrongBus;
                    const gain = w.number(1, 0, 64);
                    m.buses[buses] = .{ .into = into, .first_gain = gain, .gain = .at(gain), .pauses_hidden = w.int(2) == 0, .octave = .at(m.openOctave()), .first_effect = m.effect_count };
                    if (w.int(3) != std.math.maxInt(u32)) m.buses[buses].duck = .{ .by = w.int(3), .db = w.number(4, -96, 0), .attack_ms = w.number(5, 1, 60_000), .release_ms = w.number(6, 1, 60_000) };
                    buses += 1;
                    continue;
                },
                0x11 => if (w.len() < 1) return error.NotALayout else .{ .low_pass = .{ .tuning = Filter.tune(w.number(0, 10, 1e6), m.rate_f) } },
                0x12 => if (w.len() < 1) return error.NotALayout else .{ .high_pass = .{ .tuning = Filter.tune(w.number(0, 10, 1e6), m.rate_f) } },
                0x13 => if (w.len() < 4) return error.NotALayout else .{ .compress = .{
                    .threshold_db = w.number(0, -96, 0),
                    .slope = 1 - 1 / w.number(1, 1, 1000),
                    .attack = easing(w.number(2, 0, 10_000), 1, m.rate_f),
                    .release = easing(w.number(3, 0, 10_000), 1, m.rate_f),
                } },
                0x14 => if (w.len() < 2) return error.NotALayout else .{ .reverb = try Reverb.init(gpa, w.number(0, 0.05, 60), w.number(1, 0, 0.99), m.rate_f) },
                else => continue,
            };
            if (buses == 0) return error.EffectBeforeBus;
            if (m.effect_count == max_effects) return error.TooManyEffects;
            if (effect == .reverb and m.reverb == null) m.reverb = m.effect_count;
            m.effects[m.effect_count] = effect;
            m.effect_count += 1;
            m.buses[buses - 1].effects += 1;
        }
        if (records.at != records.words.len()) return error.NotALayout;
        if (buses == 0) return error.NotALayout;
        m.bus_count = buses;
        for (m.buses[0..buses], 0..) |b, i| if (b.duck) |d| if (d.by >= buses or d.by == i) return error.WrongBus;
        for (m.buses[0..buses]) |*b| b.out_gain = b.gain.now;
    }

    // ------------------------------------------------------------ for the host

    /// The time of the mixer: the start of the next block, in ns.
    pub fn clockNs(m: *const Mixer) u64 {
        return @intCast(@as(u128, m.frames) * ns_per_s / m.rate);
    }

    /// The frame nearest to `ns`.
    fn frameAt(m: *const Mixer, ns: u64) u64 {
        return @intCast((@as(u128, ns) * m.rate + ns_per_s / 2) / ns_per_s);
    }

    fn framesOfMs(m: *const Mixer, ms: f32) f32 {
        return ms * 0.001 * m.rate_f;
    }

    /// Announce a clip. A play of it waits until the clip is ready: at once for a stream, else at
    /// `clipReady`. The slot of the id must be free: new, or freed and given by `nextFreed`.
    pub fn setClip(m: *Mixer, id: u32, clip: Clip) void {
        std.debug.assert(id != 0 and clip.channels >= 1 and clip.channels <= 2 and clip.rate > 0);
        m.clips[id % max_clips] = .{ .id = id, .clip = clip, .ready = clip.samples == null };
        m.clips[id % max_clips].clip.loop = clip.loop.of(clip.frames);
    }

    /// All samples of the clip are there.
    pub fn clipReady(m: *Mixer, id: u32) void {
        const c = m.clipOf(id) orelse return;
        const samples = c.clip.samples orelse return;
        const n = c.clip.frames * c.clip.channels;
        if (n > 0) {
            c.loud_start = isLoud(samples[0..c.clip.channels]);
            c.loud_end = isLoud(samples[n - c.clip.channels .. n]);
        }
        c.ready = true;
    }

    /// Fade out the voices of the clip and forget it. `nextFreed` gives the id when the mixer does
    /// not read the samples any more.
    pub fn freeClip(m: *Mixer, id: u32) void {
        const c = m.clipOf(id) orelse return;
        if (c.closing) return;
        c.closing = true;
        var i: u32 = 0;
        while (i < m.count) {
            const v = m.voice(i);
            if (v.clip == id) {
                if (v.state == .waiting) {
                    m.drop(i);
                    continue;
                }
                v.fadeOut(m.framesOfMs(20));
            }
            i += 1;
        }
        // `drop` of its last waiting voice has already forgotten it.
        if (c.id == id and c.voices == 0) m.forget(c);
    }

    /// A clip that `freeClip` has finished with.
    pub fn nextFreed(m: *Mixer) ?u32 {
        if (m.freed_from == m.freed_to) return null;
        defer m.freed_from +%= 1;
        return m.freed[m.freed_from % max_clips];
    }

    /// While the app is hidden, the buses with `Pause` freeze their voices.
    pub fn setHidden(m: *Mixer, hidden: bool) void {
        m.hidden = hidden;
        for (m.buses[0..m.bus_count]) |*b| if (b.pauses_hidden) {
            b.run_step = block / m.framesOfMs(100);
        };
    }

    /// True when a bus goes on while the app is hidden, so the device must run.
    pub fn playsHidden(m: *const Mixer) bool {
        for (m.buses[0..m.bus_count]) |b| if (!b.pauses_hidden) return true;
        return false;
    }

    /// Fade out all voices, and set the buses and the ear as at the start. The host does this when
    /// it lost commands, before it raises `epoch`: `Speakers` then sends everything again.
    pub fn reset(m: *Mixer) void {
        var i: u32 = 0;
        while (i < m.count) {
            const v = m.voice(i);
            if (v.state == .waiting) {
                m.drop(i);
                continue;
            }
            m.disown(i);
            i += 1;
        }
        for (m.buses[0..m.bus_count]) |*b| {
            b.gain.to = b.first_gain;
            b.octave.to = m.openOctave();
            b.moving = @intFromFloat(m.framesOfMs(20));
            b.paused = false;
        }
        m.ear = .at(.{ 0, 0, 0 });
        m.ear_right = .at(.{ 1, 0, 0 });
        m.ear_forward = .at(.{ 0, 0, -1 });
    }

    // ------------------------------------------------------------ commands

    /// The commands of one post. A wrong record ends the list. A list of another contract is ignored.
    pub fn post(m: *Mixer, bytes: []const u8) void {
        var records = Records.of(bytes) orelse return;
        // Positions come once per frame of the game. They take as long as the last one took.
        const since: u32 = @intFromFloat(std.math.clamp(@as(f32, @floatFromInt(m.frames -| m.moved_at)), block, m.framesOfMs(50)));
        while (records.next()) |r| {
            const w = r.args;
            const n = w.len();
            switch (r.op) {
                1 => if (n >= 19) m.play(w),
                2 => if (n >= 1) {
                    m.moved_at = m.frames;
                    for (0..@min(w.int(0), (n - 1) / 6)) |i| m.move(w, 1 + 6 * i, since);
                },
                3 => if (n >= 4) {
                    const at = m.index.get(&m.voices, w.int(0)) orelse continue;
                    const v = &m.voices[at];
                    v.stop_ns = w.long(1);
                    v.stop_ms = w.int(3);
                },
                4 => if (n >= 5 and w.int(0) < m.bus_count) {
                    const b = &m.buses[w.int(0)];
                    const frames = @max(m.framesOfMs(@floatFromInt(@min(w.int(4), 600_000))), m.framesOfMs(5));
                    b.gain.to = w.number(1, 0, 64);
                    b.octave.to = m.octaveOf(w.number(2, 0, 1e6));
                    b.moving = @intFromFloat(frames);
                    b.paused = w.int(3) != 0;
                    b.run_step = block / frames;
                },
                5 => if (n >= 9) {
                    m.moved_at = m.frames;
                    m.ear.aim(w.point(0));
                    m.ear_right.aim(w.point(3));
                    m.ear_forward.aim(w.point(6));
                    m.ear_moving = since;
                },
                6 => if (n >= 3) m.stopAll(w.int(0), w.int(1), w.int(2)),
                else => {},
            }
        }
    }

    fn play(m: *Mixer, w: Words) void {
        const clip = m.clipOf(w.int(1)) orelse return;
        if (clip.closing or clip.clip.frames == 0) return;
        if (m.count == max_voices) m.makeRoom();
        const flags = w.int(3);
        const looped = flags & 1 != 0;
        var id = w.int(0);
        if (id == 0) {
            while (m.index.get(&m.voices, m.next_id) != null) m.next_id = @max(m.next_id +% 1, own_ids);
            id = m.next_id;
            m.next_id = @max(m.next_id +% 1, own_ids);
        } else if (m.placeOf(id)) |old| {
            if (m.voice(old).state == .waiting) m.drop(old) else m.disown(old);
        }
        const offset = @as(u64, w.int(6)) * clip.clip.rate / std.time.us_per_s;
        if (!looped and offset >= clip.clip.frames) return;
        const from: u32 = @intCast(if (looped) clip.clip.loop.wrap(offset) else offset);
        const fade_ms = w.int(18);
        const at = m.used[m.count];
        m.voices[at] = .{
            .id = id,
            .clip = clip.id,
            .bus = if (w.int(2) < m.bus_count) w.int(2) else 0,
            .state = .waiting,
            .looped = looped,
            .placed = flags & 2 == 0,
            .serial = m.next_serial,
            .start_ns = w.long(4),
            .place = @as(Place, from) << 32,
            .gain = .at(w.number(7, 0, 64)),
            .rate = .at(w.number(8, 1.0 / 256.0, 16)),
            .at = .at(w.point(15)),
            .lowpass_hz = w.number(9, 0, 1e6),
            .send = w.number(10, 0, 1),
            .near = w.number(11, 0, 1e9),
            .far = w.number(12, 0, 1e9),
            .doppler = w.number(13, 0, 10),
            .priority = @truncate(@min(w.int(14) & 0xffff, 255)),
            .limit = w.int(14) >> 16,
            .fade = if (fade_ms == 0) 1 else 0,
            .fade_step = if (fade_ms == 0) 0 else 1 / m.framesOfMs(@floatFromInt(fade_ms)),
        };
        m.next_serial += 1;
        m.count += 1;
        clip.voices += 1;
        m.index.put(id, at);
        if (clip.clip.samples == null) _ = m.takeRing(&m.voices[at], clip);
    }

    fn move(m: *Mixer, w: Words, at: usize, since: u32) void {
        const v = &m.voices[m.index.get(&m.voices, w.int(at)) orelse return];
        const p = w.point(at + 1);
        const gain = w.number(at + 4, 0, 64);
        const rate = w.number(at + 5, 1.0 / 256.0, 16);
        if (v.state == .waiting) {
            v.at = .at(p);
            v.gain = .at(gain);
            v.rate = .at(rate);
            return;
        }
        v.at.aim(p);
        v.gain.to = gain;
        v.rate.to = rate;
        v.moving = since;
    }

    fn stopAll(m: *Mixer, ms: u32, first: u32, last: u32) void {
        var i: u32 = 0;
        while (i < m.count) {
            const v = m.voice(i);
            if (v.id != 0 and v.id >= first and v.id <= last) {
                if (v.state == .waiting) {
                    m.drop(i);
                    continue;
                }
                v.fadeOut(m.framesOfMs(@floatFromInt(@max(ms, 5))));
            }
            i += 1;
        }
    }

    // ------------------------------------------------------------ the tables

    /// The voice with this number, for tests.
    pub fn find(m: *const Mixer, id: u32) ?*const Voice {
        return &m.voices[m.index.get(&m.voices, id) orelse return null];
    }

    fn voice(m: *Mixer, i: u32) *Voice {
        return &m.voices[m.used[i]];
    }

    /// The i of `voice` for a number.
    fn placeOf(m: *Mixer, id: u32) ?u32 {
        const at = m.index.get(&m.voices, id) orelse return null;
        for (m.used[0..m.count], 0..) |u, i| if (u == at) return @intCast(i);
        unreachable;
    }

    fn clipOf(m: *Mixer, id: u32) ?*ClipSlot {
        const c = &m.clips[id % max_clips];
        return if (id != 0 and c.id == id) c else null;
    }

    fn forget(m: *Mixer, c: *ClipSlot) void {
        m.freed[m.freed_to % max_clips] = c.id;
        m.freed_to +%= 1;
        c.* = .{};
    }

    /// Remove voice `i`. The last voice takes its place in `used`.
    fn drop(m: *Mixer, i: u32) void {
        const v = m.voice(i);
        if (v.id != 0) m.index.remove(&m.voices, v.id);
        if (v.ring) |r| {
            m.rings[r].wanted.store(0, .release);
            m.ring_busy[r] = false;
        }
        const c = m.clipOf(v.clip).?;
        c.voices -= 1;
        if (c.closing and c.voices == 0) m.forget(c);
        m.count -= 1;
        std.mem.swap(u16, &m.used[i], &m.used[m.count]);
    }

    /// Take the number from a voice and fade it out.
    fn disown(m: *Mixer, i: u32) void {
        const v = m.voice(i);
        if (v.id != 0) m.index.remove(&m.voices, v.id);
        v.id = 0;
        v.fadeOut(m.framesOfMs(5));
    }

    /// Remove one voice of a full table. One that is not mixed gives no click.
    fn makeRoom(m: *Mixer) void {
        var worst: u32 = 0;
        for (1..m.count) |i| {
            const a = m.voice(@intCast(i));
            const b = m.voice(worst);
            const key_a = .{ a.presence > 0, a.priority, @max(a.left, a.right), a.serial };
            const key_b = .{ b.presence > 0, b.priority, @max(b.left, b.right), b.serial };
            if (key_a[0] != key_b[0]) {
                if (key_b[0]) worst = @intCast(i);
            } else if (key_a[1] != key_b[1]) {
                if (key_a[1] < key_b[1]) worst = @intCast(i);
            } else if (key_a[2] != key_b[2]) {
                if (key_a[2] < key_b[2]) worst = @intCast(i);
            } else if (key_a[3] < key_b[3]) worst = @intCast(i);
        }
        m.drop(worst);
    }

    fn takeRing(m: *Mixer, v: *Voice, c: *const ClipSlot) bool {
        const r: u8 = for (m.ring_busy, 0..) |busy, i| {
            if (!busy) break @intCast(i);
        } else return false;
        m.ring_busy[r] = true;
        m.ring_serial = @max(m.ring_serial +% 1, 1);
        const ring = &m.rings[r];
        ring.read.store(0, .monotonic);
        ring.clip.store(c.id, .monotonic);
        ring.from.store(frameOf(v.place), .monotonic);
        ring.looped.store(v.looped, .monotonic);
        ring.wanted.store(m.ring_serial, .release);
        v.ring = r;
        v.ring_serial = m.ring_serial;
        // The counts of a ring start at the first frame that the writer gives.
        v.place = 0;
        return true;
    }

    /// The samples of the voice now, null while its ring has none for it.
    fn sourceOf(m: *Mixer, v: *const Voice, c: *const ClipSlot) ?Source {
        if (c.clip.samples) |samples| return .{ .samples = samples, .channels = c.clip.channels, .frames = c.clip.frames, .loop = if (v.looped) c.clip.loop else null };
        const ring = &m.rings[v.ring orelse return null];
        if (ring.filled.load(.acquire) != v.ring_serial) return null;
        return .{ .samples = ring.samples.ptr, .channels = c.clip.channels, .frames = ring.written.load(.acquire), .mask = ring_frames - 1 };
    }

    // ------------------------------------------------------------ one block

    /// The next `block` frames.
    pub fn render(m: *Mixer, out_left: *[block]f32, out_right: *[block]f32) void {
        for (m.buses[0..m.bus_count]) |*b| b.sound = silence;
        m.moveBuses();
        m.moveEar();

        var i: u32 = 0;
        while (i < m.count) {
            if (m.prepare(m.voice(i))) i += 1 else m.drop(i);
        }
        m.choose();
        i = 0;
        while (i < m.count) {
            if (m.advance(m.voice(i))) i += 1 else m.drop(i);
        }

        var b = m.bus_count;
        while (b > 0) {
            b -= 1;
            m.finishBus(b);
        }
        m.limiter.run(&m.buses[0].sound, easing(80, 1, m.rate_f));
        out_left.* = m.buses[0].sound[0];
        out_right.* = m.buses[0].sound[1];
        m.frames += block;
    }

    fn moveBuses(m: *Mixer) void {
        for (m.buses[0..m.bus_count], 0..) |*b, number| {
            b.gain.advance(b.moving);
            b.octave.advance(b.moving);
            b.moving -|= block;
            var frozen = m.hidden and b.pauses_hidden;
            var up: u32 = @intCast(number);
            while (true) {
                frozen = frozen or m.buses[up].paused;
                if (up == 0) break;
                up = m.buses[up].into;
            }
            b.run_before = b.run;
            b.run = std.math.clamp(b.run + if (frozen) -b.run_step else b.run_step, 0, 1);
            if (b.duck) |d| {
                // The level is that of the last block, so the order of the buses does not matter.
                const want: f32 = if (m.buses[d.by].level > 0.003) d.db else 0;
                const all = @abs(d.db) * block;
                b.duck_db = if (want < b.duck_db)
                    @max(want, b.duck_db - all / m.framesOfMs(d.attack_ms))
                else
                    @min(want, b.duck_db + all / m.framesOfMs(d.release_ms));
            }
        }
    }

    fn moveEar(m: *Mixer) void {
        m.ear.advance(m.ear_moving);
        m.ear_right.advance(m.ear_moving);
        m.ear_forward.advance(m.ear_moving);
        m.ear_moving -|= block;
    }

    /// Start a voice whose time has come, and compute its gains, pitch and filter for this block.
    /// False: remove the voice.
    fn prepare(m: *Mixer, v: *Voice) bool {
        const c = m.clipOf(v.clip).?;
        const bus = &m.buses[v.bus];
        const frozen = bus.run == 0 and bus.run_before == 0;
        const end = m.frames + block;
        // A stop of a voice that nobody hears needs no fade.
        if (v.stop_ns) |ns| if ((frozen or v.state == .waiting) and (ns == 0 or m.frameAt(ns) < end)) return false;
        if (frozen) {
            if (v.fade_step < 0) return false;
            v.presence = 0;
            return true;
        }
        v.offset = 0;
        const starts = v.state == .waiting;
        if (starts) {
            const at = @max(if (v.start_ns == 0) m.frames else m.frameAt(v.start_ns), m.frames);
            if (at >= end or !c.ready) return true;
            if (c.clip.samples == null) {
                if (v.ring == null and !m.takeRing(v, c)) return true;
                const src = m.sourceOf(v, c) orelse return true;
                if (src.frames < 4096 and !m.rings[v.ring.?].ended.load(.acquire)) return true;
                if (src.frames == 0) return false;
                c.loud_start = isLoud(src.samples[0..src.channels]);
            }
            v.offset = @intCast(at - m.frames);
            v.state = .playing;
            v.started = at;
            // The first sample of the voice is not near 0: a fade of 2 ms.
            if (v.fade_step == 0 and (c.loud_start or frameOf(v.place) > 0)) {
                v.fade = 0;
                v.fade_step = 1 / m.framesOfMs(2);
            }
        } else {
            v.gain.advance(v.moving);
            v.rate.advance(v.moving);
            v.at.advance(v.moving);
            v.moving -|= block;
        }

        const heard = m.hear(v);
        const side = panOf(heard.pan, c.clip.channels == 2 and !v.placed);
        const gain = v.gain.now * heard.gain * bus.run;
        v.next_left = gain * side[0];
        v.next_right = gain * side[1];
        const pitch = v.rate.now * v.shift * @as(f32, @floatFromInt(c.clip.rate)) / m.rate_f;
        v.next_step = @intFromFloat(@as(f64, std.math.clamp(pitch, 1.0 / 4096.0, 64)) * one_frame);
        v.cut_hz = heard.cut_hz;
        if (starts) {
            v.left = v.next_left;
            v.right = v.next_right;
            v.step = v.next_step;
        }

        if (v.ring) |r| {
            const src = m.sourceOf(v, c).?;
            const ready = src.frames -% frameOf(v.place);
            const need = frameOf(@max(v.step, v.next_step) * block) + 4;
            if (!m.rings[r].ended.load(.acquire)) {
                if (v.starved and ready >= @max(4096, 4 * need)) v.starved = false;
                // The samples of this block are there, but not those of the next.
                if (!v.starved and ready < 2 * need) v.starved = true;
            } else v.starved = false;
            if (v.starved) {
                v.next_left = 0;
                v.next_right = 0;
            }
        }
        return true;
    }

    /// What distance and direction do to a voice.
    fn hear(m: *Mixer, v: *Voice) struct { gain: f32, pan: f32, cut_hz: f32 } {
        const open = 0.45 * m.rate_f;
        const cut = if (v.lowpass_hz > 0) @min(v.lowpass_hz, open) else open;
        if (!v.placed) return .{ .gain = 1, .pan = std.math.clamp(v.at.x.now, -1, 1), .cut_hz = cut };
        const p = v.at.now();
        const e = m.ear.now();
        const to: [3]f32 = .{ p[0] - e[0], p[1] - e[1], p[2] - e[2] };
        const d = @sqrt(dot(to, to));
        const gain: f32 = if (d <= v.near) 1 else if (d >= v.far) 0 else (v.far - d) / (v.far - v.near);
        // Inside `near` the direction loses its effect, so a sound does not jump from side to side
        // when it passes through the ear.
        const reach = @max(d, v.near, 1e-6);
        const behind = std.math.clamp(-dot(to, m.ear_forward.now()) / reach, 0, 1);
        if (v.doppler > 0) {
            const speed = (d - (v.distance orelse d)) * m.rate_f / block;
            // A faster change is a jump of the game and not a movement.
            const real: f32 = if (@abs(speed) < 0.9 * sound_speed) speed * v.doppler else 0;
            const want = std.math.clamp(sound_speed / @max(sound_speed + real, 1), 0.5, 2);
            v.shift += (want - v.shift) * easing(30, block, m.rate_f);
        }
        v.distance = d;
        return .{
            .gain = gain,
            .pan = std.math.clamp(dot(to, m.ear_right.now()) / reach, -1, 1),
            .cut_hz = if (behind > 0) @min(cut, open * std.math.pow(f32, behind_hz / open, behind)) else cut,
        };
    }

    /// Choose the voices that are mixed.
    fn choose(m: *Mixer) void {
        const Candidate = struct {
            key: u64,
            at: u16,

            fn better(_: void, a: @This(), b: @This()) bool {
                return a.key > b.key;
            }
        };
        var list: [max_voices]Candidate = undefined;
        var n: u32 = 0;
        var mixing: u32 = 0;
        var crowded = false;
        for (m.used[0..m.count]) |at| {
            const v = &m.voices[at];
            v.chosen = false;
            if (v.state == .waiting) continue;
            if (v.presence > 0) mixing += 1;
            const fade = if (v.fade_step > 0) 1 else v.fade;
            var loud = @max(v.left, v.right, v.next_left, v.next_right) * fade;
            if (loud < inaudible) continue;
            // A voice that is mixed keeps its place against one that is a little louder, and the
            // first moment of a sound counts double.
            if (v.presence > 0) loud *= 1.25;
            if (!v.looped and m.frames -| v.started < m.rate / 10) loud *= 2;
            // Of equal voices the later one is better.
            list[n] = .{ .key = @as(u64, v.priority) << 56 | @as(u64, @as(u32, @bitCast(loud))) << 24 | (v.serial & 0xffffff), .at = at };
            n += 1;
            const c = m.clipOf(v.clip).?;
            c.counted += 1;
            if (v.limit > 0 and c.counted > v.limit) crowded = true;
        }
        for (list[0..n]) |l| m.clipOf(m.voices[l.at].clip).?.counted = 0;
        if (crowded or n > m.mixed) std.sort.pdq(Candidate, list[0..n], {}, Candidate.better);
        var chosen: u32 = 0;
        for (list[0..n]) |l| {
            if (chosen == m.mixed) break;
            const v = &m.voices[l.at];
            const c = m.clipOf(v.clip).?;
            if (v.limit > 0 and c.counted >= v.limit) continue;
            c.counted += 1;
            if (v.presence == 0) {
                if (mixing >= m.mixed + fading_extra) continue;
                mixing += 1;
                // A voice that starts now has its start in full.
                if (v.started >= m.frames) v.presence = 1;
            }
            v.chosen = true;
            chosen += 1;
        }
        for (list[0..n]) |l| m.clipOf(m.voices[l.at].clip).?.counted = 0;
    }

    /// Move the voice through this block and mix it. False: the voice has ended.
    fn advance(m: *Mixer, v: *Voice) bool {
        const bus = &m.buses[v.bus];
        if (v.state == .waiting or (bus.run == 0 and bus.run_before == 0)) return true;
        const c = m.clipOf(v.clip).?;
        const presence = v.presence;
        const change = block / m.framesOfMs(5);
        v.presence = std.math.clamp(presence + if (v.chosen) change else -change, 0, 1);
        const mixes = presence > 0 or v.presence > 0;
        const from = [2]f32{ v.left * presence, v.right * presence };
        const to = [2]f32{ v.next_left * v.presence, v.next_right * v.presence };
        const bend = @divTrunc(@as(i64, @intCast(v.next_step)) - @as(i64, @intCast(v.step)), block);
        // An empty ring: the last samples fade out, and then the voice stands.
        const stands = v.starved and v.left == 0 and v.right == 0;

        const tuning: ?Filter.Tuning = if (v.cut_hz < 0.449 * m.rate_f) Filter.tune(v.cut_hz, m.rate_f) else null;
        var at = v.offset;
        while (at < block) {
            var until: u32 = block;
            if (v.stop_ns) |ns| {
                const stop = if (ns == 0) m.frames else @max(m.frameAt(ns), m.frames);
                if (stop <= m.frames + at) {
                    v.fadeOut(m.framesOfMs(@floatFromInt(@max(v.stop_ms, 5))));
                } else until = @intCast(@min(stop - m.frames, block));
            }
            if (v.fade_step != 0) {
                const left = (if (v.fade_step > 0) 1 - v.fade else v.fade) / @abs(v.fade_step);
                until = @min(until, at + @as(u32, @intFromFloat(@min(@max(@ceil(left), 1), block))));
            }
            const n = until - at;
            const fade = v.fade;
            v.fade = std.math.clamp(fade + v.fade_step * @as(f32, @floatFromInt(n)), 0, 1);
            if (!stands) {
                const step = v.step +% @as(u64, @bitCast(bend *% at));
                const src = m.sourceOf(v, c).?;
                if (mixes) {
                    m.mixPart(v, c, src, .{
                        .at = at,
                        .n = n,
                        .step = step,
                        .bend = bend,
                        .from = from,
                        .to = to,
                        .fade = .{ fadeCurve(fade), fadeCurve(v.fade) },
                        .tuning = tuning,
                    });
                } else {
                    v.place +%= step *% n +% @as(u64, @bitCast(@divTrunc(bend *% n *% (@as(i64, n) - 1), 2)));
                    if (v.looped and v.ring == null) v.place = c.clip.loop.wrapPlace(v.place);
                }
                if (v.ring) |r| {
                    if (m.rings[r].ended.load(.acquire) and @as(i32, @bitCast(frameOf(v.place) -% src.frames)) >= 0) return false;
                } else if (!v.looped and v.place >= @as(Place, c.clip.frames) << 32) return false;
            }
            if (v.fade_step < 0 and v.fade <= 0) return false;
            if (v.fade_step > 0 and v.fade >= 1) v.fade_step = 0;
            at = until;
        }
        if (!mixes) v.filtered = false;
        if (v.ring) |r| if (frameOf(v.place) > 0) m.rings[r].read.store(frameOf(v.place) - 1, .release);
        v.left = v.next_left;
        v.right = v.next_right;
        v.step = v.next_step;
        return true;
    }

    const Part = struct {
        at: u32,
        n: u32,
        step: Place,
        bend: i64,
        /// The gains of both sides at the start and at the end of the block.
        from: [2]f32,
        to: [2]f32,
        /// The fade at the start and at the end of the part.
        fade: [2]f32,
        tuning: ?Filter.Tuning,
    };

    /// Mix `n` frames of a voice from frame `at` of the block, with one straight fade.
    fn mixPart(m: *Mixer, v: *Voice, c: *const ClipSlot, src: Source, p: Part) void {
        var buffer: Stereo = undefined;
        const wide = src.channels == 2 and !v.placed;
        const left = buffer[0][0..p.n];
        const right = buffer[1][0..p.n];
        const start = v.place;
        v.place = fetch(src, start, p.step, p.bend, left, if (wide) right else null);
        m.softenEnd(v, c, src, start, p, left, if (wide) right else null);
        if (p.tuning) |t| {
            if (!v.filtered) v.filters = .{ .primed(t, left), if (wide) .primed(t, right) else .{} };
            v.filters[0].run(.low, t, left);
            if (wide) v.filters[1].run(.low, t, right);
        }
        v.filtered = p.tuning != null;
        const reverb: ?*Reverb = if (v.send > 0 and m.reverb != null) &m.effects[m.reverb.?].reverb else null;
        for (0..2) |side| {
            const slope = (p.to[side] - p.from[side]) / block;
            const g0 = (p.from[side] + slope * @as(f32, @floatFromInt(p.at))) * p.fade[0];
            const g1 = (p.from[side] + slope * @as(f32, @floatFromInt(p.at + p.n))) * p.fade[1];
            const samples = if (wide and side == 1) right else left;
            addRamp(m.buses[v.bus].sound[side][p.at..][0..p.n], samples, g0, g1);
            if (reverb) |r| addRamp(r.send[side][p.at..][0..p.n], samples, g0 * v.send, g1 * v.send);
        }
    }

    /// Fade the last frames of a clip that does not end near 0.
    fn softenEnd(m: *Mixer, v: *const Voice, c: *const ClipSlot, src: Source, start: Place, p: Part, left: []f32, right: ?[]f32) void {
        if (v.looped) return;
        const end = src.frames;
        if (v.ring) |r| {
            if (!m.rings[r].ended.load(.acquire)) return;
            if (end -% frameOf(v.place) > edge_frames and @as(i32, @bitCast(end -% frameOf(v.place))) > 0) return;
            const last = ((end -% 1) & src.mask) * src.channels;
            if (!isLoud(src.samples[last..][0..src.channels])) return;
        } else if (!c.loud_end or frameOf(v.place) +| edge_frames < end) return;
        var at = start;
        var step = p.step;
        for (left, 0..) |*l, i| {
            const rest: i32 = @bitCast(end -% frameOf(at));
            const g = std.math.clamp((@as(f32, @floatFromInt(rest)) - fraction(at)) / edge_frames, 0, 1);
            l.* *= g;
            if (right) |r| r[i] *= g;
            at +%= step;
            step +%= @bitCast(p.bend);
        }
    }

    fn finishBus(m: *Mixer, number: u32) void {
        const b = &m.buses[number];
        const open = m.openOctave();
        if (b.octave.now < open - 0.001) {
            const tuning = Filter.tune(std.math.exp2(b.octave.now), m.rate_f);
            for (&b.filters, &b.sound) |*f, *side| {
                if (!b.filtered) f.* = .primed(tuning, side);
                f.run(.low, tuning, side);
            }
            b.filtered = true;
        } else b.filtered = false;
        for (m.effects[b.first_effect..][0..b.effects]) |*effect| switch (effect.*) {
            .low_pass => |*e| for (&e.filters, &b.sound) |*f, *side| f.run(.low, e.tuning, side),
            .high_pass => |*e| for (&e.filters, &b.sound) |*f, *side| f.run(.high, e.tuning, side),
            .compress => |*e| e.run(&b.sound),
            .reverb => |*e| e.run(&b.sound, m.rate_f),
        };
        const peak = peakOf(&b.sound) * b.gain.now;
        // The level falls by 20 dB in about 100 ms, so ducking does not follow each syllable.
        b.level = @max(peak, b.level * @exp(-block / m.framesOfMs(43)));
        const g = b.gain.now * fromDb(b.duck_db);
        const into = if (number == 0) null else &m.buses[b.into].sound;
        for (&b.sound, 0..) |*side, i| {
            const samples = side.*;
            if (into) |t| addRamp(&t[i], &samples, b.out_gain, g) else {
                side.* = @splat(0);
                addRamp(side, &samples, b.out_gain, g);
            }
        }
        b.out_gain = g;
    }
};

fn isLoud(frame: []const i16) bool {
    for (frame) |s| if (@abs(@as(i32, s)) > loud_edge) return true;
    return false;
}

/// Equal-power pan of a sound of one channel, with -3 dB on both sides in the middle. A sound of
/// two channels keeps them, and the pan lowers the other side.
fn panOf(pan: f32, wide: bool) [2]f32 {
    if (wide) return .{ @min(1, 1 - pan), @min(1, 1 + pan) };
    const angle = (pan + 1) * (std.math.pi / 4.0);
    return .{ @cos(angle), @sin(angle) };
}

/// `out += in * g`, with `g` from `g0` before the first sample to `g1` at the end.
fn addRamp(out: []f32, in: []const f32, g0: f32, g1: f32) void {
    const slope = (g1 - g0) / @as(f32, @floatFromInt(in.len));
    var i: usize = 0;
    const steps: V4 = .{ 0, 1, 2, 3 };
    while (i + 4 <= in.len) : (i += 4) {
        const g = @as(V4, @splat(g0)) + (steps + @as(V4, @splat(@floatFromInt(i)))) * @as(V4, @splat(slope));
        out[i..][0..4].* = @as(V4, out[i..][0..4].*) + @as(V4, in[i..][0..4].*) * g;
    }
    while (i < in.len) : (i += 1) out[i] += in[i] * (g0 + slope * @as(f32, @floatFromInt(i)));
}

test {
    _ = @import("mixer_test.zig");
}
