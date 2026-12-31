// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
//! A drawing surface's frame on the Linux test host (step M19): the `scene` attribute of a
//! `surface` (one mark a line, `Mac.scene_word`) resolved against the synthetic sources, as
//! the Swift host resolves it (platforms/macos/host/Drawing.swift, `Scene.parse`,
//! `DrawingSurface.resolve`, `sceneForms`). The spec check `expect-scene` compares the forms
//! of the last frame, one per drawing step, joined by a space:
//!
//!     (fill WORD X,Y ... close) (stroke WORD WIDTH X,Y ...) (save) (restore)
//!     (transform A B C D TX TY) (opacity A)
//!
//! in scene units (no `space` mapping: the Linux host has no layout), the end point of each
//! path step at 1 decimal, transforms and opacity at 3. Test-only, as linux_host.zig.
//!
//! The synthetic sources are those of upstream SurfaceSource.swift under a spec's clock:
//! `synthetic.wave`, nine values of one sine cycle, and `synthetic.level`, a scalar from 0 up
//! to just under 1; each moves on one step (an eighth of a cycle) per `step-source`.
//! `audio.level` is the number that the engine's media stub gives (`Sources.audio_level`). Any
//! other source is not registered: its marks draw nothing and its numbers read 0.
const std = @import("std");

/// The state of the sources: the steps each synthetic one has moved on (`step-source`), and
/// the value of `audio.level`.
pub const Sources = struct {
    wave: i64 = 0,
    level: i64 = 0,
    audio_level: f32 = 0,

    /// The step counter of a synthetic source, or null for a name that is not one.
    pub fn steps(s: *Sources, name: []const u8) ?*i64 {
        if (std.mem.eql(u8, name, "synthetic.wave")) return &s.wave;
        if (std.mem.eql(u8, name, "synthetic.level")) return &s.level;
        return null;
    }
};

const Sample = union(enum) { none, series: [9]f32, scalar: f32 };

fn sample(src: *const Sources, name: []const u8) Sample {
    if (std.mem.eql(u8, name, "synthetic.wave")) {
        const phase: f64 = @floatFromInt(src.wave);
        var v: [9]f32 = undefined;
        for (&v, 0..) |*x, i| x.* = @floatCast(@sin(2 * std.math.pi * (@as(f64, @floatFromInt(i)) + phase) / 8));
        return .{ .series = v };
    }
    if (std.mem.eql(u8, name, "synthetic.level")) {
        const turns = @as(f64, @floatFromInt(src.level)) / 8;
        return .{ .scalar = @floatCast(turns - @floor(turns)) };
    }
    if (std.mem.eql(u8, name, "audio.level")) return .{ .scalar = src.audio_level };
    return .none;
}

fn fail(comptime f: []const u8, args: anytype) noreturn {
    std.debug.panic("surface scene: " ++ f, args);
}

fn seriesOf(src: *const Sources, name: []const u8) []const f32 {
    const S = struct {
        var buf: [9]f32 = undefined;
    };
    switch (sample(src, name)) {
        .none => return &.{},
        .scalar => fail("surface source {s} gave a number where the scene needs a series", .{name}),
        .series => |v| {
            S.buf = v;
            return &S.buf;
        },
    }
}

/// `value` to `places` decimal places, without a negative zero (Host.decimal of Drawing.swift).
fn decimal(out: *std.ArrayList(u8), gpa: std.mem.Allocator, value: f64, places: u32) void {
    var factor: f64 = 1;
    for (0..places) |_| factor *= 10;
    const n: i64 = @intFromFloat(@round(value * factor));
    const f: i64 = @intFromFloat(factor);
    const a: u64 = @abs(n);
    const whole = a / @as(u64, @intCast(f));
    const part = a % @as(u64, @intCast(f));
    var digits: [24]u8 = undefined;
    const ds = std.fmt.bufPrint(&digits, "{d}", .{part}) catch unreachable;
    out.print(gpa, "{s}{d}.", .{ if (n < 0) "-" else "", whole }) catch @panic("oom");
    for (0..places - ds.len) |_| out.append(gpa, '0') catch @panic("oom");
    out.appendSlice(gpa, ds) catch @panic("oom");
}

const Words = struct {
    it: std.mem.TokenIterator(u8, .scalar),
    line: usize,

    fn word(w: *Words, what: []const u8) []const u8 {
        return w.it.next() orelse fail("line {d}: it ends where {s} belongs", .{ w.line, what });
    }

    fn number(w: *Words, what: []const u8) f64 {
        const t = w.word(what);
        const v = std.fmt.parseFloat(f64, t) catch fail("line {d}: {s} is not {s}", .{ w.line, t, what });
        if (!std.math.isFinite(v) or @abs(v) > 1_000_000) fail("line {d}: {s} is not {s} within 1000000", .{ w.line, t, what });
        return v;
    }

    fn count(w: *Words) usize {
        const t = w.word("a count");
        return std.fmt.parseInt(usize, t, 10) catch fail("line {d}: {s} is not a count", .{ w.line, t });
    }
};

/// A scene number: a constant, `@source:scale:offset` or `@source[index]:scale:offset`.
fn sceneNumber(w: *Words, src: *const Sources) f64 {
    const t = w.word("a number");
    if (t.len == 0 or t[0] != '@') {
        return std.fmt.parseFloat(f64, t) catch fail("line {d}: {s} is not a number", .{ w.line, t });
    }
    var parts = std.mem.splitScalar(u8, t[1..], ':');
    const head = parts.next() orelse fail("line {d}: {s}", .{ w.line, t });
    const scale = std.fmt.parseFloat(f64, parts.next() orelse fail("line {d}: {s}", .{ w.line, t })) catch fail("line {d}: {s}", .{ w.line, t });
    const offset = std.fmt.parseFloat(f64, parts.next() orelse fail("line {d}: {s}", .{ w.line, t })) catch fail("line {d}: {s}", .{ w.line, t });
    if (std.mem.indexOfScalar(u8, head, '[')) |b| {
        if (head[head.len - 1] != ']') fail("line {d}: {s}", .{ w.line, t });
        const index = std.fmt.parseInt(usize, head[b + 1 .. head.len - 1], 10) catch fail("line {d}: {s}", .{ w.line, t });
        const values = seriesOf(src, head[0..b]);
        return if (index < values.len) offset + scale * @as(f64, values[index]) else offset;
    }
    return switch (sample(src, head)) {
        .none => offset,
        .scalar => |v| offset + scale * @as(f64, v),
        .series => fail("surface source {s} gave a series where the scene needs a number", .{head}),
    };
}

const Ends = struct {
    out: *std.ArrayList(u8),
    gpa: std.mem.Allocator,
    n: usize = 0,

    fn point(e: *Ends, x: f64, y: f64) void {
        e.out.append(e.gpa, ' ') catch @panic("oom");
        decimal(e.out, e.gpa, x, 1);
        e.out.append(e.gpa, ',') catch @panic("oom");
        decimal(e.out, e.gpa, y, 1);
        e.n += 1;
    }

    fn close(e: *Ends) void {
        e.out.appendSlice(e.gpa, " close") catch @panic("oom");
        e.n += 1;
    }
};

/// The end points of a shape's path, as `sceneForms` prints them.
fn shape(w: *Words, src: *const Sources, e: *Ends) void {
    const kind = w.word("a shape");
    const eq = std.mem.eql;
    if (eq(u8, kind, "rect") or eq(u8, kind, "oval")) {
        const x = w.number("x");
        const y = w.number("y");
        const wd = w.number("a width");
        const ht = w.number("a height");
        if (eq(u8, kind, "rect")) {
            e.point(x, y);
            e.point(x + wd, y);
            e.point(x + wd, y + ht);
            e.point(x, y + ht);
            e.close();
        } else {
            // Scene.oval: four cubic curves from the top; each step's end point.
            const rx = wd / 2;
            const ry = ht / 2;
            const cx = x + rx;
            const cy = y + ry;
            e.point(cx, y);
            e.point(x + wd, cy);
            e.point(cx, y + ht);
            e.point(x, cy);
            e.point(cx, y);
            e.close();
        }
    } else if (eq(u8, kind, "line") or eq(u8, kind, "polygon")) {
        const n = w.count();
        for (0..n) |_| {
            const x = w.number("x");
            e.point(x, w.number("y"));
        }
        if (eq(u8, kind, "polygon") and n > 0) e.close();
    } else if (eq(u8, kind, "path")) {
        const n = w.count();
        for (0..n) |_| {
            const op = w.word("a path step");
            const skip: usize = if (eq(u8, op, "M") or eq(u8, op, "L")) 0 else if (eq(u8, op, "Q")) 1 else if (eq(u8, op, "C")) 2 else if (eq(u8, op, "Z")) {
                e.close();
                continue;
            } else fail("line {d}: {s} is not a path step", .{ w.line, op });
            for (0..skip) |_| {
                _ = w.number("x");
                _ = w.number("y");
            }
            const x = w.number("x");
            e.point(x, w.number("y"));
        }
    } else if (eq(u8, kind, "wave") or eq(u8, kind, "bars")) {
        const values = seriesOf(src, w.word("a source name"));
        var v: [7]f64 = undefined;
        for (0..6) |i| v[i] = w.number("a number");
        if (eq(u8, kind, "bars")) v[6] = w.number("a gap");
        const n = values.len;
        if (eq(u8, kind, "wave")) {
            for (values, 0..) |value, i| {
                const t = (@as(f64, value) - v[4]) / (v[5] - v[4]);
                const x = v[0] + (if (n == 1) 0 else v[2] * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n - 1)));
                e.point(x, v[1] + v[3] * (1 - t));
            }
            if (n == 1) {
                const t = (@as(f64, values[0]) - v[4]) / (v[5] - v[4]);
                e.point(v[0], v[1] + v[3] * (1 - t));
            }
        } else if (n > 0) {
            const pitch = v[2] / @as(f64, @floatFromInt(n));
            const width = @max(0, pitch - v[6]);
            const bottom = v[1] + v[3];
            for (values, 0..) |value, i| {
                const t = @min(1, @max(0, (@as(f64, value) - v[4]) / (v[5] - v[4])));
                const x = v[0] + pitch * @as(f64, @floatFromInt(i)) + (pitch - width) / 2;
                const top = bottom - v[3] * t;
                e.point(x, bottom);
                e.point(x + width, bottom);
                e.point(x + width, top);
                e.point(x, top);
                e.close();
            }
        }
    } else if (eq(u8, kind, "ring")) {
        const values = seriesOf(src, w.word("a source name"));
        var v: [6]f64 = undefined;
        for (&v) |*x| x.* = w.number("a number");
        const n = values.len;
        for (values, 0..) |value, i| {
            const t = (@as(f64, value) - v[4]) / (v[5] - v[4]);
            const r = v[2] + v[3] * t;
            const angle = 2 * std.math.pi * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
            e.point(v[0] + r * @sin(angle), v[1] - r * @cos(angle));
        }
        if (n > 0) e.close();
    } else if (eq(u8, kind, "lissajous")) {
        const xs_name = w.word("a source name");
        const ys_name = w.word("a source name");
        var xs: [9]f32 = undefined;
        const xa = seriesOf(src, xs_name);
        @memcpy(xs[0..xa.len], xa);
        const xn = xa.len;
        const ya = seriesOf(src, ys_name);
        var v: [6]f64 = undefined;
        for (&v) |*x| x.* = w.number("a number");
        const n = @min(xn, ya.len);
        for (0..n) |i| {
            const tx = (@as(f64, xs[i]) - v[4]) / (v[5] - v[4]);
            const ty = (@as(f64, ya[i]) - v[4]) / (v[5] - v[4]);
            e.point(v[0] + v[2] * tx, v[1] + v[3] * (1 - ty));
        }
        if (n == 1) {
            const tx = (@as(f64, xs[0]) - v[4]) / (v[5] - v[4]);
            const ty = (@as(f64, ya[0]) - v[4]) / (v[5] - v[4]);
            e.point(v[0] + v[2] * tx, v[1] + v[3] * (1 - ty));
        }
    } else fail("line {d}: {s} is not a shape", .{ w.line, kind });
}

fn transform(out: *std.ArrayList(u8), gpa: std.mem.Allocator, m: [6]f64) void {
    out.appendSlice(gpa, "(transform") catch @panic("oom");
    for (m) |x| {
        out.append(gpa, ' ') catch @panic("oom");
        decimal(out, gpa, x, 3);
    }
    out.append(gpa, ')') catch @panic("oom");
}

/// The forms of `scene` resolved against `src`, joined by a space (see the top of the file).
pub fn resolve(gpa: std.mem.Allocator, scene: []const u8, src: *const Sources) []u8 {
    var out: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, scene, '\n');
    var line_no: usize = 0;
    while (lines.next()) |line| {
        line_no += 1;
        if (line.len == 0) continue;
        var w = Words{ .it = std.mem.tokenizeScalar(u8, line, ' '), .line = line_no };
        const verb = w.word("a mark");
        const at = out.items.len;
        if (at > 0) out.append(gpa, ' ') catch @panic("oom");
        const eq = std.mem.eql;
        if (eq(u8, verb, "fill") or eq(u8, verb, "stroke")) {
            const color = w.word("a colour");
            out.print(gpa, "({s} {s}", .{ verb, color }) catch @panic("oom");
            if (eq(u8, verb, "stroke")) {
                out.append(gpa, ' ') catch @panic("oom");
                decimal(&out, gpa, @max(0, sceneNumber(&w, src)), 1);
            }
            var e = Ends{ .out = &out, .gpa = gpa };
            shape(&w, src, &e);
            // An empty path draws nothing.
            if (e.n == 0) {
                out.shrinkRetainingCapacity(at);
                continue;
            }
            out.append(gpa, ')') catch @panic("oom");
        } else if (eq(u8, verb, "save") or eq(u8, verb, "restore")) {
            out.print(gpa, "({s})", .{verb}) catch @panic("oom");
        } else if (eq(u8, verb, "translate")) {
            const x = sceneNumber(&w, src);
            transform(&out, gpa, .{ 1, 0, 0, 1, x, sceneNumber(&w, src) });
        } else if (eq(u8, verb, "rotate")) {
            const a = sceneNumber(&w, src);
            transform(&out, gpa, .{ @cos(a), @sin(a), -@sin(a), @cos(a), 0, 0 });
        } else if (eq(u8, verb, "scale")) {
            const x = sceneNumber(&w, src);
            transform(&out, gpa, .{ x, 0, 0, sceneNumber(&w, src), 0, 0 });
        } else if (eq(u8, verb, "matrix")) {
            var m: [6]f64 = undefined;
            for (&m) |*x| x.* = w.number("a matrix entry");
            transform(&out, gpa, m);
        } else if (eq(u8, verb, "opacity")) {
            out.appendSlice(gpa, "(opacity ") catch @panic("oom");
            decimal(&out, gpa, @min(1, @max(0, sceneNumber(&w, src))), 3);
            out.append(gpa, ')') catch @panic("oom");
        } else fail("line {d}: {s} is not a mark", .{ line_no, verb });
        if (w.it.next()) |left| fail("line {d}: {s} is left over", .{ line_no, left });
    }
    // A leading space when the first mark drew nothing.
    if (out.items.len > 0 and out.items[0] == ' ') _ = out.orderedRemove(0);
    return out.toOwnedSlice(gpa) catch @panic("oom");
}

test "a scene's forms" {
    const gpa = std.testing.allocator;
    var src = Sources{};
    const got = resolve(gpa, "fill red rect 10 20 30.5 40\nsave\ntranslate @synthetic.level:640:0 0\nrestore\nstroke green 1.5 line 2 0 0 4 2\nfill blue polygon 0", &src);
    defer gpa.free(got);
    try std.testing.expectEqualStrings("(fill red 10.0,20.0 40.5,20.0 40.5,60.0 10.0,60.0 close) (save) (transform 1.000 0.000 0.000 1.000 0.000 0.000) (restore) (stroke green 1.5 0.0,0.0 4.0,2.0)", got);
    src.wave = 2;
    const wave = resolve(gpa, "stroke green 3 wave synthetic.wave 0 20 640 120 -1 1", &src);
    defer gpa.free(wave);
    try std.testing.expectEqualStrings("(stroke green 3.0 0.0,20.0 80.0,37.6 160.0,80.0 240.0,122.4 320.0,140.0 400.0,122.4 480.0,80.0 560.0,37.6 640.0,20.0)", wave);
}

test "audio.level reads the value of the sources" {
    const gpa = std.testing.allocator;
    const got = resolve(gpa, "translate @audio.level:320:20 80", &.{ .audio_level = 0.5 });
    defer gpa.free(got);
    try std.testing.expectEqualStrings("(transform 1.000 0.000 0.000 1.000 180.000 80.000)", got);
}
