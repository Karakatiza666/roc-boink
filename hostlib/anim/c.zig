//! The C entry of the animation specs (hostlib/anim/boink_anim.h): `boink_anim_parse` and
//! `boink_anim_reason`. Pure: no heap, no state, any thread. The parse works in a buffer on the
//! stack; no text may stop the process or write past `cap`.
const std = @import("std");
const spec = @import("spec.zig");

/// A failed check is a trap: the full panic handler needs std.Io, which this Zig does not compile
/// for iOS.
pub const panic = std.debug.no_panic;

/// Floats before the frames, floats of a frame, and the most frames (64 and the two own states).
pub const HEAD = 10;
pub const FRAME = 9;
pub const MAX_FRAMES = 66;
pub const MAX_FLOATS = HEAD + FRAME * MAX_FRAMES;

/// The parse of a 64 KiB text needs two decoded copies of it and the frames.
const SCRATCH = 160 * 1024;

fn fail(why: spec.Reason) i32 {
    return -(@as(i32, @backingInt(why)) + 1);
}

/// The floats of a spec (header, section "out"); the count, or a negative reason.
pub fn fill(s: *const spec.Spec, out: []f32) i32 {
    const lead = s.frames[0].t > 0;
    const trail = s.frames[s.frames.len - 1].t < 1;
    const n = s.frames.len + @intFromBool(lead) + @intFromBool(trail);
    const count = HEAD + FRAME * n;
    if (count > out.len) return fail(.no_room);
    var flags: u32 = 0;
    if (s.always) flags |= 1;
    if (s.global) flags |= 2;
    if (s.timing == .spring) flags |= 4;
    if (s.kind == .pose) flags |= 8;
    if (s.alternate) flags |= 16;
    const t4: [4]f64 = switch (s.timing) {
        .linear => .{ 0, 0, 1, 1 },
        .bezier => |b| b,
        .spring => |q| .{ q[0], q[1], q[2], 0 },
    };
    const head = [HEAD]f64{ @floatFromInt(flags), s.duration_ms, s.delay_ms, s.stagger_ms, @floatFromInt(s.repeat), t4[0], t4[1], t4[2], t4[3], @floatFromInt(n) };
    for (head, 0..) |x, k| out[k] = @floatCast(x);
    var at: usize = HEAD;
    var k: usize = 0;
    while (k < n) : (k += 1) {
        // The own state is the frame at 0 (before the first frame) or at 1 (after the last).
        const at_frame = k -% @intFromBool(lead);
        const f: spec.Frame = if (lead and k == 0) .{ .t = 0 } else if (at_frame >= s.frames.len) .{ .t = 1 } else s.frames[at_frame];
        out[at] = @floatCast(f.t);
        for (f.v, 0..) |x, j| out[at + 1 + j] = @floatCast(x orelse spec.OWN[j]);
        at += FRAME;
    }
    return @intCast(count);
}

/// The float list of the spec `text` for `os` (0 Android, 1 iOS); 0 for no spec for this OS; a
/// negative value is -(1 + reason).
pub fn parse(text: []const u8, os: u32, out: []f32) i32 {
    if (os > 1) return fail(.bad_os);
    var buf: [SCRATCH]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&buf);
    const got = spec.parse(text, .{ .os = if (os == 1) .ios else .android }, fixed.allocator()) catch return fail(.no_memory);
    switch (got) {
        .none => return 0,
        .bad => |why| return fail(why),
        .ok => |s| return fill(&s, out),
    }
}

pub export fn boink_anim_parse(text: ?[*]const u8, len: usize, os: u32, out: ?[*]f32, cap: u32) i32 {
    const t: []const u8 = if (text) |p| p[0..len] else "";
    const o: []f32 = if (out) |p| p[0..cap] else &.{};
    return parse(t, os, o);
}

/// One text for each reason, in order, ends with a zero byte.
const reasons = blk: {
    @setEvalBranchQuota(100_000);
    const tags = std.meta.tags(spec.Reason);
    var list: [tags.len][*:0]const u8 = undefined;
    for (tags, 0..) |t, k| list[k] = std.fmt.comptimePrint("{s}", .{t.text()});
    break :blk list;
};

pub export fn boink_anim_reason(code: i32) [*:0]const u8 {
    if (code >= 0) return "";
    const k = -@as(i64, code) - 1;
    return if (k < reasons.len) reasons[@intCast(k)] else "an unknown reason";
}
