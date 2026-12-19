//! The animation specs as a library, only so that `zig build anim-test` compiles them for the
//! phone targets. It links nothing.
const std = @import("std");
const spec = @import("spec.zig");

/// A failed check is a trap: the full panic handler needs std.Io, which this Zig does not compile
/// for iOS.
pub const panic = std.debug.no_panic;

/// The values of `text` at `ms`. 0: it does not play.
export fn boink_anim_cross(text: [*]const u8, len: usize, ios: bool, out: bool, ms: f64, values: *spec.Values) u32 {
    var buf: [16 * 1024]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&buf);
    const got = spec.parse(text[0..len], .{ .os = if (ios) .ios else .android }, fixed.allocator()) catch return 0;
    if (got != .ok) return 0;
    values.* = spec.valuesAt(&got.ok, out, ms);
    return 1;
}
