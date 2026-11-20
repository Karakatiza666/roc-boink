//! `MaybeMath`: arithmetic where either side may be absent (port of taffy/src/util/math.rs).
//!
//! The Rust trait is implemented for several (lhs, rhs) type pairs. Here one generic function per
//! operation dispatches on the operand types at compile time:
//!
//! | lhs              | rhs            | result           |
//! |------------------|----------------|------------------|
//! | `?f32`           | `?f32`         | `?f32`           |
//! | `?f32`           | `f32`          | `?f32`           |
//! | `f32`            | `?f32`         | `f32`            |
//! | `AvailableSpace` | `f32` / `?f32` | `AvailableSpace` |
//! | `Size(L)`        | `Size(R)`      | `Size(result)`   |

const std = @import("std");
const geo = @import("geometry.zig");
const AvailableSpace = @import("style.zig").AvailableSpace;
const fmax = geo.fmax;
const fmin = geo.fmin;

const Kind = enum { f, opt, avail, size };

fn kindOf(comptime T: type) Kind {
    if (T == f32 or T == comptime_float or T == comptime_int) return .f;
    if (T == ?f32 or T == @TypeOf(null)) return .opt;
    if (T == AvailableSpace) return .avail;
    if (@typeInfo(T) == .@"struct" and @hasField(T, "width") and @hasField(T, "height")) return .size;
    @compileError("MaybeMath: unsupported type " ++ @typeName(T));
}

fn SizeChild(comptime T: type) type {
    return @FieldType(T, "width");
}

fn Result(comptime L: type, comptime R: type) type {
    return switch (kindOf(L)) {
        .f => switch (kindOf(R)) {
            .opt => f32,
            .f => f32,
            else => @compileError("MaybeMath: f32 with " ++ @typeName(R)),
        },
        .opt => ?f32,
        .avail => AvailableSpace,
        .size => geo.Size(Result(SizeChild(L), SizeChild(R))),
    };
}

fn toOpt(v: anytype) ?f32 {
    const T = @TypeOf(v);
    if (T == @TypeOf(null)) return null;
    if (T == ?f32) return v;
    return @as(f32, v);
}

const Op = enum { min, max, add, sub };

fn binOp(comptime op: Op, a: f32, b: f32) f32 {
    return switch (op) {
        .min => fmin(a, b),
        .max => fmax(a, b),
        .add => a + b,
        .sub => a - b,
    };
}

fn apply(comptime op: Op, lhs: anytype, rhs: anytype) Result(@TypeOf(lhs), @TypeOf(rhs)) {
    const L = @TypeOf(lhs);
    const R = @TypeOf(rhs);
    switch (comptime kindOf(L)) {
        .size => return .{ .width = apply(op, lhs.width, rhs.width), .height = apply(op, lhs.height, rhs.height) },
        .f => {
            const r = toOpt(rhs);
            return if (r) |rv| binOp(op, @as(f32, lhs), rv) else @as(f32, lhs);
        },
        .opt => {
            const l = toOpt(lhs) orelse return null;
            const r = toOpt(rhs) orelse return l;
            return binOp(op, l, r);
        },
        .avail => {
            const r = toOpt(rhs);
            const rhs_is_plain = comptime (kindOf(R) == .f);
            switch (lhs) {
                .definite => |v| return .{ .definite = if (r) |rv| binOp(op, v, rv) else v },
                .min_content, .max_content => {
                    // `maybe_min` against a value turns an intrinsic constraint into a definite one.
                    if (op == .min) {
                        if (rhs_is_plain) return .{ .definite = r.? };
                        if (r) |rv| return .{ .definite = rv };
                    }
                    return lhs;
                },
            }
        },
    }
}

pub fn maybeMin(lhs: anytype, rhs: anytype) Result(@TypeOf(lhs), @TypeOf(rhs)) {
    return apply(.min, lhs, rhs);
}
pub fn maybeMax(lhs: anytype, rhs: anytype) Result(@TypeOf(lhs), @TypeOf(rhs)) {
    return apply(.max, lhs, rhs);
}
pub fn maybeAdd(lhs: anytype, rhs: anytype) Result(@TypeOf(lhs), @TypeOf(rhs)) {
    return apply(.add, lhs, rhs);
}
pub fn maybeSub(lhs: anytype, rhs: anytype) Result(@TypeOf(lhs), @TypeOf(rhs)) {
    return apply(.sub, lhs, rhs);
}

/// `maybe_clamp(min, max)`: `min(max).max(min)` with absent bounds ignored.
pub fn maybeClamp(v: anytype, lo: anytype, hi: anytype) Result(@TypeOf(v), @TypeOf(lo)) {
    const V = @TypeOf(v);
    switch (comptime kindOf(V)) {
        .size => return .{ .width = maybeClamp(v.width, lo.width, hi.width), .height = maybeClamp(v.height, lo.height, hi.height) },
        .f => {
            var x: f32 = v;
            if (toOpt(hi)) |h| x = fmin(x, h);
            if (toOpt(lo)) |l| x = fmax(x, l);
            return x;
        },
        .opt => {
            var x = toOpt(v) orelse return null;
            if (toOpt(hi)) |h| x = fmin(x, h);
            if (toOpt(lo)) |l| x = fmax(x, l);
            return x;
        },
        .avail => switch (v) {
            .definite => |d| {
                var x = d;
                if (toOpt(hi)) |h| x = fmin(x, h);
                if (toOpt(lo)) |l| x = fmax(x, l);
                return .{ .definite = x };
            },
            else => return v,
        },
    }
}

test "maybe math" {
    const t = std.testing;
    try t.expectEqual(@as(?f32, 3), maybeMin(@as(?f32, 3), @as(?f32, 5)));
    try t.expectEqual(@as(?f32, null), maybeMin(@as(?f32, null), @as(?f32, 3)));
    try t.expectEqual(@as(?f32, 3), maybeMin(@as(?f32, 3), @as(?f32, null)));
    try t.expectEqual(@as(f32, 3), maybeMin(@as(f32, 3), @as(?f32, null)));
    try t.expectEqual(@as(f32, 8), maybeAdd(@as(f32, 3), @as(?f32, 5)));
    try t.expectEqual(@as(?f32, -2), maybeSub(@as(?f32, 3), @as(f32, 5)));
    const a: AvailableSpace = .min_content;
    try t.expect(maybeMin(a, @as(f32, 4)).definite == 4);
    try t.expect(maybeMax(a, @as(f32, 4)) == .min_content);
    try t.expect(maybeMin(a, @as(?f32, null)) == .min_content);
    try t.expectEqual(@as(?f32, 5), maybeClamp(@as(?f32, 10), @as(?f32, 1), @as(?f32, 5)));
}
