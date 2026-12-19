//! The curves of the animation specs: the cubic Bezier timing curve and the damped spring.
//! Pure functions of `f64`, with no state and no allocation. The macOS test host uses them too
//! (`platforms/macos/engine/anim_eval.zig`).
const std = @import("std");

/// The displacement (0 at rest at the start, 1 at the target) of a spring from rest at time
/// `t` seconds: `CASpringAnimation`'s damped harmonic oscillator with `initialVelocity` 0,
/// under-, critically or overdamped. `sp` is mass, stiffness, damping.
pub fn springAt(sp: [3]f64, t: f64) f64 {
    if (t <= 0) return 0;
    const m = sp[0];
    const k = sp[1];
    const c = sp[2];
    const w0 = @sqrt(k / m);
    const zeta = c / (2 * @sqrt(k * m));
    if (zeta < 1 - 1e-9) {
        const wd = w0 * @sqrt(1 - zeta * zeta);
        return 1 - @exp(-zeta * w0 * t) * (@cos(wd * t) + zeta * w0 / wd * @sin(wd * t));
    }
    if (zeta <= 1 + 1e-9) return 1 - @exp(-w0 * t) * (1 + w0 * t);
    const r = w0 * @sqrt(zeta * zeta - 1);
    const r1 = -zeta * w0 + r;
    const r2 = -zeta * w0 - r;
    // x(t) = 1 + A e^{r1 t} + B e^{r2 t}, x(0) = 0, x'(0) = 0.
    const a = r2 / (r1 - r2);
    const b = -r1 / (r1 - r2);
    return 1 + a * @exp(r1 * t) + b * @exp(r2 * t);
}

/// The settling time of a spring in milliseconds: the last millisecond (up to 10 s) at which
/// the displacement is 0.001 or more from the target, plus one.
pub fn settle(sp: [3]f64) f64 {
    var last: u32 = 0;
    var ms: u32 = 1;
    while (ms <= 10_000) : (ms += 1) {
        if (@abs(1 - springAt(sp, @as(f64, @floatFromInt(ms)) / 1000)) >= 0.001) last = ms;
    }
    return @floatFromInt(last + 1);
}

/// The cubic Bezier timing curve through (0,0), (x1,y1), (x2,y2), (1,1) at time `x` (0 to
/// 1): `y(s)` where `x(s) = x`, Newton's method then bisection (as WebKit's UnitBezier).
pub fn bezier(b: [4]f64, x: f64) f64 {
    if (x <= 0) return 0;
    if (x >= 1) return 1;
    const cx = 3 * b[0];
    const bx = 3 * (b[2] - b[0]) - cx;
    const ax = 1 - cx - bx;
    const cy = 3 * b[1];
    const by = 3 * (b[3] - b[1]) - cy;
    const ay = 1 - cy - by;
    const X = struct {
        fn at(a: f64, bb: f64, c: f64, s: f64) f64 {
            return ((a * s + bb) * s + c) * s;
        }
    };
    var s = x;
    var k: usize = 0;
    while (k < 8) : (k += 1) {
        const err = X.at(ax, bx, cx, s) - x;
        if (@abs(err) < 1e-9) return X.at(ay, by, cy, s);
        const d = (3 * ax * s + 2 * bx) * s + cx;
        if (@abs(d) < 1e-9) break;
        s -= err / d;
    }
    var lo: f64 = 0;
    var hi: f64 = 1;
    s = x;
    k = 0;
    while (k < 60) : (k += 1) {
        const v = X.at(ax, bx, cx, s);
        if (@abs(v - x) < 1e-9) break;
        if (v < x) lo = s else hi = s;
        s = (lo + hi) / 2;
    }
    return X.at(ay, by, cy, s);
}

const tt = std.testing;

test "springAt is the integral of the spring" {
    for ([_][3]f64{ .{ 1, 100, 10 }, .{ 1, 100, 20 }, .{ 1, 100, 45 }, .{ 2, 300, 1 } }) |sp| {
        // Integrate x'' = -(k (x - 1) + c x') / m from rest in small steps (RK2).
        var x: f64 = 0;
        var v: f64 = 0;
        const h = 1e-5;
        for (0..200_000) |i| {
            const t = @as(f64, @floatFromInt(i)) * h;
            if (i % 10_000 == 0) try tt.expectApproxEqAbs(x, springAt(sp, t), 1e-5);
            const a = -(sp[1] * (x - 1) + sp[2] * v) / sp[0];
            const xm = x + v * h / 2;
            const vm = v + a * h / 2;
            x += vm * h;
            v += -(sp[1] * (xm - 1) + sp[2] * vm) / sp[0] * h;
        }
    }
}

test "the extreme springs stay finite" {
    for ([_]f64{ 1e-9, 1, 1e9 }) |m| for ([_]f64{ 1e-9, 1, 1e9 }) |k| for ([_]f64{ 0, 1e-9, 1, 1e9 }) |c| for ([_]f64{ 1e-9, 1e-3, 1, 10 }) |t| {
        try tt.expect(std.math.isFinite(springAt(.{ m, k, c }, t)));
    };
}
