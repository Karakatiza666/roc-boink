//! Math that gives the same bits on each build machine: only additions, multiplications, divisions
//! and square roots of 64-bit floats, which IEEE 754 rounds in one way. The functions of a C library differ
//! from one system to the next, and so would the packets of a sound. Good to about 1e-14, not to the
//! last bit.
const std = @import("std");

const half_pi = std.math.pi / 2.0;

pub fn sin(x: f64) f64 {
    return quarter(x, 0);
}

pub fn cos(x: f64) f64 {
    return quarter(x, 1);
}

/// The sine of `x` plus `turn` quarters of a circle.
fn quarter(x: f64, turn: i64) f64 {
    if (!(@abs(x) < 1e9)) return 0;
    const n = @floor(x / half_pi + 0.5);
    // pi/2 in two parts, the first with enough zeros at its end that `n * first` is exact.
    const first = 1.57079632673412561417e+00;
    const second = 6.07710050650619224932e-11;
    const r = (x - n * first) - n * second;
    const r2 = r * r;
    const at: i64 = @as(i64, @intFromFloat(n)) +% turn;
    const y = if (at & 1 == 0) r * series(r2, 1) else series(r2, 0);
    return if (at & 2 == 0) y else -y;
}

/// 1 - z/((s+1)(s+2)) + ..., the Taylor series of the sine over x (`s` 1) or of the cosine (`s` 0).
fn series(z: f64, comptime s: comptime_int) f64 {
    var sum: f64 = 1;
    comptime var k = 18 + s;
    inline while (k > s) : (k -= 2) sum = 1 - z / @as(f64, k * (k - 1)) * sum;
    return sum;
}

pub fn exp(x: f64) f64 {
    if (x != x) return x;
    if (x > 709) return std.math.inf(f64);
    if (x < -745) return 0;
    const n = @floor(x / std.math.ln2 + 0.5);
    const r = (x - n * 6.93147180369123816490e-01) - n * 1.90821492927058770002e-10;
    var sum: f64 = 1;
    comptime var k = 14;
    inline while (k > 0) : (k -= 1) sum = 1 + r / @as(f64, k) * sum;
    return std.math.ldexp(sum, @intFromFloat(n));
}

pub fn log(x: f64) f64 {
    if (x != x or x < 0) return std.math.nan(f64);
    if (x == 0) return -std.math.inf(f64);
    if (x == std.math.inf(f64)) return x;
    var part = std.math.frexp(x);
    if (part.significand < std.math.sqrt1_2) {
        part.significand *= 2;
        part.exponent -= 1;
    }
    // 2 atanh(t), with |t| below 0.172.
    const t = (part.significand - 1) / (part.significand + 1);
    const t2 = t * t;
    var sum: f64 = 0;
    comptime var k = 23;
    inline while (k > 0) : (k -= 2) sum = sum * t2 + 1.0 / @as(f64, k);
    const n: f64 = @floatFromInt(part.exponent);
    return n * 6.93147180369123816490e-01 + (2 * t * sum + n * 1.90821492927058770002e-10);
}

pub fn atan(x: f64) f64 {
    if (x != x) return x;
    if (x < 0) return -atan(-x);
    if (x > 1) return half_pi - atan(1 / x);
    // Two halvings of the angle bring the argument below 0.2.
    var t = x;
    for (0..2) |_| t = t / (1 + @sqrt(1 + t * t));
    const t2 = t * t;
    var sum: f64 = 0;
    comptime var k = 23;
    inline while (k > 0) : (k -= 2) sum = 1.0 / @as(f64, k) - t2 * sum;
    return 4 * t * sum;
}

pub fn atan2(y: f64, x: f64) f64 {
    if (x > 0) return atan(y / x);
    if (x < 0) return if (y < 0) atan(y / x) - std.math.pi else atan(y / x) + std.math.pi;
    return if (y > 0) half_pi else if (y < 0) -half_pi else 0;
}

pub fn acos(x: f64) f64 {
    return atan2(@sqrt((1 - x) * (1 + x)), x);
}

pub fn pow(x: f64, y: f64) f64 {
    if (y == 0) return 1;
    if (x == 0) return if (y > 0) 0 else std.math.inf(f64);
    return exp(y * log(x));
}

pub fn log10(x: f64) f64 {
    return log(x) * (1.0 / std.math.ln10);
}

test "the functions agree with those of std" {
    var prng: std.Random.DefaultPrng = .init(1);
    const r = prng.random();
    const close = struct {
        fn f(want: f64, got: f64) !void {
            if (@abs(want - got) > 1e-12 * @max(1, @abs(want))) {
                std.debug.print("want {d}, got {d}\n", .{ want, got });
                return error.TooFar;
            }
        }
    }.f;
    for (0..20_000) |_| {
        const x = (r.float(f64) - 0.5) * 60;
        try close(@sin(x), sin(x));
        try close(@cos(x), cos(x));
        try close(@exp(x), exp(x));
        try close(std.math.atan(x), atan(x));
        const p = r.float(f64) * 1000 + 1e-9;
        try close(@log(p), log(p));
        try close(std.math.atan2(x, p - 500), atan2(x, p - 500));
        try close(std.math.pow(f64, p, x / 30), pow(p, x / 30));
        try close(std.math.acos(x / 30), acos(x / 30));
    }
    try close(@log(1e-310), log(1e-310));
    try std.testing.expect(exp(-1000) == 0 and exp(1000) == std.math.inf(f64) and log(0) == -std.math.inf(f64));
}
