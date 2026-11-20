//! Geometric primitives (port of taffy/src/geometry.rs).

const std = @import("std");
const style = @import("style.zig");
const FlexDirection = style.FlexDirection;

/// Rust's `f32::max`: NaN-ignoring maximum.
pub inline fn fmax(a: f32, b: f32) f32 {
    if (std.math.isNan(a)) return b;
    if (std.math.isNan(b)) return a;
    return if (a > b) a else b;
}

/// Rust's `f32::min`: NaN-ignoring minimum.
pub inline fn fmin(a: f32, b: f32) f32 {
    if (std.math.isNan(a)) return b;
    if (std.math.isNan(b)) return a;
    return if (a < b) a else b;
}

/// Taffy's rounding: round half up (`(value + 0.5).floor()`).
pub inline fn round(value: f32) f32 {
    return @floor(value + 0.5);
}

pub const AbsoluteAxis = enum {
    horizontal,
    vertical,

    pub fn otherAxis(self: AbsoluteAxis) AbsoluteAxis {
        return if (self == .horizontal) .vertical else .horizontal;
    }
};

pub const AbstractAxis = enum {
    inline_axis,
    block_axis,

    pub fn other(self: AbstractAxis) AbstractAxis {
        return if (self == .inline_axis) .block_axis else .inline_axis;
    }
    pub fn asAbsNaive(self: AbstractAxis) AbsoluteAxis {
        return if (self == .inline_axis) .horizontal else .vertical;
    }
};

pub fn Size(comptime T: type) type {
    return struct {
        width: T,
        height: T,

        const Self = @This();

        pub fn init(width: T, height: T) Self {
            return .{ .width = width, .height = height };
        }
        pub fn splat(v: T) Self {
            return .{ .width = v, .height = v };
        }
        /// The component in an abstract axis (inline = width, block = height).
        pub fn get(self: Self, axis: AbstractAxis) T {
            return if (axis == .inline_axis) self.width else self.height;
        }
        pub fn set(self: *Self, axis: AbstractAxis, v: T) void {
            if (axis == .inline_axis) self.width = v else self.height = v;
        }
        pub fn with(self: Self, axis: AbstractAxis, v: T) Self {
            var out = self;
            out.set(axis, v);
            return out;
        }

        pub fn getAbs(self: Self, axis: AbsoluteAxis) T {
            return if (axis == .horizontal) self.width else self.height;
        }
        pub fn setAbs(self: *Self, axis: AbsoluteAxis, v: T) void {
            if (axis == .horizontal) self.width = v else self.height = v;
        }
        pub fn transpose(self: Self) Self {
            return .{ .width = self.height, .height = self.width };
        }

        pub fn main(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.width else self.height;
        }
        pub fn cross(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.height else self.width;
        }
        pub fn setMain(self: *Self, dir: FlexDirection, v: T) void {
            if (dir.isRow()) self.width = v else self.height = v;
        }
        pub fn setCross(self: *Self, dir: FlexDirection, v: T) void {
            if (dir.isRow()) self.height = v else self.width = v;
        }
        pub fn withMain(self: Self, dir: FlexDirection, v: T) Self {
            var s = self;
            s.setMain(dir, v);
            return s;
        }
        pub fn withCross(self: Self, dir: FlexDirection, v: T) Self {
            var s = self;
            s.setCross(dir, v);
            return s;
        }

        // ---- numeric (T == f32) ----
        pub fn add(self: Self, o: Self) Self {
            return .{ .width = self.width + o.width, .height = self.height + o.height };
        }
        pub fn sub(self: Self, o: Self) Self {
            return .{ .width = self.width - o.width, .height = self.height - o.height };
        }
        pub fn f32Max(self: Self, o: Self) Self {
            return .{ .width = fmax(self.width, o.width), .height = fmax(self.height, o.height) };
        }
        pub fn f32Min(self: Self, o: Self) Self {
            return .{ .width = fmin(self.width, o.width), .height = fmin(self.height, o.height) };
        }
        pub fn hasNonZeroArea(self: Self) bool {
            return self.width > 0 and self.height > 0;
        }
        /// `Size<f32>` -> `Size<Option<f32>>`
        pub fn toOptional(self: Self) Size(?T) {
            return .{ .width = self.width, .height = self.height };
        }

        // ---- optional (T == ?X) ----
        pub fn orElse(self: Self, alt: Self) Self {
            return .{ .width = self.width orelse alt.width, .height = self.height orelse alt.height };
        }
        pub fn unwrapOr(self: Self, alt: Size(@typeInfo(T).optional.child)) Size(@typeInfo(T).optional.child) {
            return .{ .width = self.width orelse alt.width, .height = self.height orelse alt.height };
        }
        pub fn bothAxisDefined(self: Self) bool {
            return self.width != null and self.height != null;
        }
        /// Transfer a single definite axis through the aspect ratio (width / height).
        pub fn maybeApplyAspectRatio(self: Self, aspect_ratio: ?f32) Self {
            const ratio = aspect_ratio orelse return self;
            if (self.width != null and self.height == null) return .{ .width = self.width, .height = self.width.? / ratio };
            if (self.width == null and self.height != null) return .{ .width = self.height.? * ratio, .height = self.height };
            return self;
        }
    };
}

pub fn Rect(comptime T: type) type {
    return struct {
        left: T,
        right: T,
        top: T,
        bottom: T,

        const Self = @This();

        pub fn splat(v: T) Self {
            return .{ .left = v, .right = v, .top = v, .bottom = v };
        }
        pub fn add(self: Self, o: Self) Self {
            return .{ .left = self.left + o.left, .right = self.right + o.right, .top = self.top + o.top, .bottom = self.bottom + o.bottom };
        }
        pub fn transpose(self: Self) Self {
            return .{ .left = self.top, .right = self.bottom, .top = self.left, .bottom = self.right };
        }
        pub fn horizontalAxisSum(self: Self) T {
            return self.left + self.right;
        }
        pub fn verticalAxisSum(self: Self) T {
            return self.top + self.bottom;
        }
        pub fn sumAxes(self: Self) Size(T) {
            return .{ .width = self.horizontalAxisSum(), .height = self.verticalAxisSum() };
        }
        pub fn mainAxisSum(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.horizontalAxisSum() else self.verticalAxisSum();
        }
        pub fn crossAxisSum(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.verticalAxisSum() else self.horizontalAxisSum();
        }
        pub fn mainStart(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.left else self.top;
        }
        pub fn mainEnd(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.right else self.bottom;
        }
        pub fn crossStart(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.top else self.left;
        }
        pub fn crossEnd(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.bottom else self.right;
        }
        /// Union of two rects (T == f32).
        pub fn unionWith(self: Self, o: Self) Self {
            return .{
                .left = fmin(self.left, o.left),
                .right = fmax(self.right, o.right),
                .top = fmin(self.top, o.top),
                .bottom = fmax(self.bottom, o.bottom),
            };
        }
    };
}

pub fn Point(comptime T: type) type {
    return struct {
        x: T,
        y: T,

        const Self = @This();

        pub fn add(self: Self, o: Self) Self {
            return .{ .x = self.x + o.x, .y = self.y + o.y };
        }
        pub fn transpose(self: Self) Self {
            return .{ .x = self.y, .y = self.x };
        }
        pub fn main(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.x else self.y;
        }
        pub fn cross(self: Self, dir: FlexDirection) T {
            return if (dir.isRow()) self.y else self.x;
        }
        pub fn get(self: Self, axis: AbstractAxis) T {
            return if (axis == .inline_axis) self.x else self.y;
        }
    };
}

pub fn Line(comptime T: type) type {
    return struct {
        start: T,
        end: T,
    };
}

pub const line_false: Line(bool) = .{ .start = false, .end = false };
pub const line_true: Line(bool) = .{ .start = true, .end = true };

pub const size_zero: Size(f32) = .{ .width = 0, .height = 0 };
pub const size_none: Size(?f32) = .{ .width = null, .height = null };
pub const rect_zero: Rect(f32) = .{ .left = 0, .right = 0, .top = 0, .bottom = 0 };
pub const point_zero: Point(f32) = .{ .x = 0, .y = 0 };

/// Horizontal insets used by float layout.
pub const FloatInsets = struct {
    left: f32 = 0,
    right: f32 = 0,

    pub const zero: FloatInsets = .{};

    pub fn init(left: f32, right: f32) FloatInsets {
        return .{ .left = left, .right = right };
    }
    pub fn sum(self: FloatInsets) f32 {
        return self.left + self.right;
    }
    pub fn max(self: FloatInsets, o: FloatInsets) FloatInsets {
        return .{ .left = fmax(self.left, o.left), .right = fmax(self.right, o.right) };
    }
    pub fn add(self: FloatInsets, o: FloatInsets) FloatInsets {
        return .{ .left = self.left + o.left, .right = self.right + o.right };
    }
    pub fn get(self: FloatInsets, dir: style.FloatDirection) f32 {
        return if (dir == .left) self.left else self.right;
    }
    pub fn ptr(self: *FloatInsets, dir: style.FloatDirection) *f32 {
        return if (dir == .left) &self.left else &self.right;
    }
};
