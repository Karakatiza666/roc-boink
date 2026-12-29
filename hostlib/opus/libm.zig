//! The functions behind libm/math.h.
const std = @import("std");
const exact = @import("exact.zig");

export fn boink_sin(x: f64) f64 {
    return exact.sin(x);
}
export fn boink_cos(x: f64) f64 {
    return exact.cos(x);
}
export fn boink_exp(x: f64) f64 {
    return exact.exp(x);
}
export fn boink_log(x: f64) f64 {
    return exact.log(x);
}
export fn boink_log10(x: f64) f64 {
    return exact.log10(x);
}
export fn boink_pow(x: f64, y: f64) f64 {
    return exact.pow(x, y);
}
export fn boink_atan(x: f64) f64 {
    return exact.atan(x);
}
export fn boink_atan2(y: f64, x: f64) f64 {
    return exact.atan2(y, x);
}
export fn boink_acos(x: f64) f64 {
    return exact.acos(x);
}
export fn boink_floor(x: f64) f64 {
    return @floor(x);
}
export fn boink_ceil(x: f64) f64 {
    return @ceil(x);
}
export fn boink_ldexp(x: f64, n: c_int) f64 {
    return std.math.ldexp(x, n);
}

/// The nearest integer, and the even one of two that are as near, as the instructions of x64 and arm64 do.
export fn boink_lrintf(x: f32) c_long {
    const down = @floor(x);
    const part = x - down;
    const up = part > 0.5 or (part == 0.5 and @mod(down, 2) != 0);
    return @intFromFloat(if (up) down + 1 else down);
}
