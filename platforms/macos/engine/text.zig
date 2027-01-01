//! `core.TextRaster` (kind 149; packages/core/TextRaster.roc has the wire). The text engine of the
//! system draws one line into a canvas (`boink_text` of boink_engine.h). The box, the distance field
//! and the sheet are made here. Each request draws on a thread of its own, one at a time, so a large
//! sheet does not stop the frames.
const std = @import("std");
const sheets = @import("text_sheet");
const tt = std.testing;

/// `boink_font`.
pub const Font = extern struct { family: [*]const u8, family_len: usize, weight: u32, px: u32 };

/// `boink_text`.
pub const Host = extern struct {
    add: *const fn (family: [*]const u8, family_len: usize, bytes: [*]const u8, len: usize) callconv(.c) u32,
    metrics: *const fn (font: *const Font, ascent: *f32, descent: *f32) callconv(.c) u32,
    measure: *const fn (font: *const Font, text: [*]const u8, len: usize, advance: *f32) callconv(.c) u32,
    draw: *const fn (font: *const Font, text: [*]const u8, len: usize, x: f32, y: f32, rgba: [*]u8, w: u32, h: u32) callconv(.c) u32,
};

/// An answer: a status with a text, or the sheet and the pixels of its file.
pub const Done = struct {
    status: u16 = 200,
    why: []const u8 = "",
    sheet: []u8 = &.{},
    pixels: []u8 = &.{},

    pub fn deinit(d: *Done, gpa: std.mem.Allocator) void {
        gpa.free(d.sheet);
        gpa.free(d.pixels);
        d.* = .{};
    }
};

pub const Raster = struct { family: []const u8, weight: u32, px: u32, spread: u32, colour: bool, pairs: []const u8 = "", texts: []const u8 };

pub const Job = union(enum) {
    font: struct { family: []const u8, bytes: []const u8 },
    raster: Raster,

    /// The request of `raster!`: `spec` is "WEIGHT PX SPREAD INK", `pairs` the left and the right of each
    /// pair with a 1 byte between two, and `texts` have a 0 byte between two. Null: a bad `spec`.
    pub fn ofRaster(family: []const u8, spec: []const u8, pairs: []const u8, texts: []const u8) ?Job {
        var words = std.mem.splitScalar(u8, spec, ' ');
        const weight = number(words.next(), 1, 1000) orelse return null;
        const px = number(words.next(), 1, sheets.max_side) orelse return null;
        const spread = number(words.next(), 0, sheets.max_side) orelse return null;
        const ink = std.meta.stringToEnum(enum { field, colour }, words.rest()) orelse return null;
        return .{ .raster = .{ .family = family, .weight = weight, .px = px, .spread = spread, .colour = ink == .colour, .pairs = pairs, .texts = texts } };
    }

    fn number(word: ?[]const u8, least: u32, most: u32) ?u32 {
        const n = std.fmt.parseInt(u32, word orelse return null, 10) catch return null;
        return if (n >= least and n <= most) n else null;
    }

    fn dupe(j: Job, gpa: std.mem.Allocator) !Job {
        const a, const b, const p = j.slices();
        const x = try gpa.dupe(u8, a);
        errdefer gpa.free(x);
        const y = try gpa.dupe(u8, b);
        errdefer gpa.free(y);
        const z = try gpa.dupe(u8, p);
        var copy = j;
        switch (copy) {
            .font => |*f| f.* = .{ .family = x, .bytes = y },
            .raster => |*r| {
                r.family = x;
                r.texts = y;
                r.pairs = z;
            },
        }
        return copy;
    }

    fn free(j: Job, gpa: std.mem.Allocator) void {
        for (j.slices()) |s| gpa.free(s);
    }

    fn slices(j: Job) [3][]const u8 {
        return switch (j) {
            .font => |f| .{ f.family, f.bytes, "" },
            .raster => |r| .{ r.family, r.texts, r.pairs },
        };
    }
};

// ---------------------------------------------------------------- the thread

const c = std.c;
extern fn pthread_create(t: *usize, attr: ?*const c.pthread_attr_t, f: *const fn (?*anyopaque) callconv(.c) ?*anyopaque, arg: ?*anyopaque) c_int;
extern fn pthread_detach(t: usize) c_int;
extern fn pthread_mutex_lock(m: *c.pthread_mutex_t) c_int;
extern fn pthread_mutex_unlock(m: *c.pthread_mutex_t) c_int;

const Request = struct { gpa: std.mem.Allocator, host: *const Host, job: Job, ticket: u64, wake: *const fn () void };
const Result = struct { ticket: u64, done: Done };
var results: std.ArrayList(Result) = .empty;
/// The requests up to this one are given up: their results are dropped.
var dropped: u64 = 0;
var results_lock: c.pthread_mutex_t = .{};
var draw_lock: c.pthread_mutex_t = .{};
var last_ticket: u64 = 0;

/// Draw `job` on a thread and call `wake` there. Null: no memory or no thread. `gpa` is used by both
/// threads.
pub fn start(gpa: std.mem.Allocator, host: *const Host, job: Job, wake: *const fn () void) ?u64 {
    const copy = job.dupe(gpa) catch return null;
    const r = gpa.create(Request) catch {
        copy.free(gpa);
        return null;
    };
    last_ticket += 1;
    r.* = .{ .gpa = gpa, .host = host, .job = copy, .ticket = last_ticket, .wake = wake };
    var thread: usize = 0;
    if (pthread_create(&thread, null, &main, r) != 0) {
        copy.free(gpa);
        gpa.destroy(r);
        return null;
    }
    _ = pthread_detach(thread);
    return last_ticket;
}

fn main(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
    const r: *Request = @ptrCast(@alignCast(arg.?));
    const gpa = r.gpa;
    _ = pthread_mutex_lock(&draw_lock);
    var done = run(gpa, r.host, r.job);
    _ = pthread_mutex_unlock(&draw_lock);
    _ = pthread_mutex_lock(&results_lock);
    const wanted = r.ticket > dropped;
    if (wanted) results.append(gpa, .{ .ticket = r.ticket, .done = done }) catch @panic("text: out of memory") else done.deinit(gpa);
    _ = pthread_mutex_unlock(&results_lock);
    const wake = r.wake;
    r.job.free(gpa);
    gpa.destroy(r);
    if (wanted) wake();
    return null;
}

/// The result of `ticket`, the caller's to free. Null: not ready.
pub fn take(ticket: u64) ?Done {
    _ = pthread_mutex_lock(&results_lock);
    defer _ = pthread_mutex_unlock(&results_lock);
    for (results.items, 0..) |r, i| if (r.ticket == ticket) return results.swapRemove(i).done;
    return null;
}

/// The end of the engine: a request that still draws has no taker.
pub fn stop(gpa: std.mem.Allocator) void {
    _ = pthread_mutex_lock(&results_lock);
    defer _ = pthread_mutex_unlock(&results_lock);
    dropped = last_ticket;
    for (results.items) |*r| r.done.deinit(gpa);
    results.clearAndFree(gpa);
}

// ---------------------------------------------------------------- the work

pub fn run(gpa: std.mem.Allocator, host: *const Host, job: Job) Done {
    switch (job) {
        .font => |f| return if (host.add(f.family.ptr, f.family.len, f.bytes.ptr, f.bytes.len) != 0) .{} else .{ .status = 9, .why = "font: not a font" },
        .raster => |r| return raster(gpa, host, r) catch |e| switch (e) {
            error.OutOfMemory => .{ .status = 8, .why = "out of memory" },
            error.Host => .{ .status = 6, .why = "the text engine of the system failed" },
            error.Large => .{ .status = 9, .why = "a glyph or a sheet of more than 8192 pixels, or 2^24 in all" },
        },
    }
}

/// The largest side of a canvas.
const max_canvas = 2 * sheets.max_side;

fn raster(gpa: std.mem.Allocator, host: *const Host, r: Raster) !Done {
    const font: Font = .{ .family = r.family.ptr, .family_len = r.family.len, .weight = r.weight, .px = r.px };
    var ascent: f32 = 0;
    var descent: f32 = 0;
    if (host.metrics(&font, &ascent, &descent) == 0) return error.Host;

    var glyphs: std.ArrayList(sheets.Glyph) = .empty;
    defer {
        for (glyphs.items) |g| gpa.free(g.pixels);
        glyphs.deinit(gpa);
    }
    var canvas: std.ArrayList(u8) = .empty;
    defer canvas.deinit(gpa);
    var area: u64 = 0;
    var texts = std.mem.splitScalar(u8, r.texts, 0);
    while (texts.next()) |line| {
        try glyphs.ensureUnusedCapacity(gpa, 1);
        const g = try glyphOf(gpa, host, &font, r, line, &canvas);
        glyphs.appendAssumeCapacity(g);
        area += @as(u64, g.w) * g.h;
        if (area > sheets.max_pixels) return error.Large;
    }

    const order = try gpa.alloc(usize, glyphs.items.len);
    defer gpa.free(order);
    const size = sheets.pack(glyphs.items, order);
    if (size[0] > sheets.max_side or size[1] > sheets.max_side or @as(u64, size[0]) * size[1] > sheets.max_pixels) return error.Large;
    const bytes: usize = if (r.colour) 4 else 1;
    const pixels = try gpa.alloc(u8, bytes * size[0] * size[1]);
    errdefer gpa.free(pixels);
    @memset(pixels, 0);
    for (glyphs.items) |g| {
        const row = bytes * g.w;
        for (0..g.h) |y| @memcpy(pixels[bytes * (size[0] * (g.y + y) + g.x) ..][0..row], g.pixels[row * y ..][0..row]);
    }
    const sheet = try sheets.wire(gpa, size, ascent, descent, glyphs.items);
    defer gpa.free(sheet);
    const kerns = try kerning(gpa, host, &font, r.pairs);
    defer gpa.free(kerns);
    return .{ .sheet = try std.mem.concat(gpa, u8, &.{ sheet, kerns }), .pixels = pixels };
}

/// The kerning of each pair in pixels, an F32 each. 0 for one that the host cannot measure.
fn kerning(gpa: std.mem.Allocator, host: *const Host, font: *const Font, pairs: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var at: usize = 0;
    while (std.mem.indexOfScalarPos(u8, pairs, at, 1)) |between| {
        const end = std.mem.indexOfScalarPos(u8, pairs, between + 1, 1) orelse pairs.len;
        const pair = pairs[at..end];
        var advance: f32 = 0;
        if (host.measure(font, pair.ptr, pair.len, &advance) == 0 or !std.math.isFinite(advance)) advance = 0;
        var word: [4]u8 = undefined;
        std.mem.writeInt(u32, &word, @bitCast(advance), .little);
        try out.appendSlice(gpa, &word);
        if (end == pairs.len) break;
        at = end + 1;
    }
    return out.toOwnedSlice(gpa);
}

/// One line: the box of its ink with `spread` around it.
fn glyphOf(gpa: std.mem.Allocator, host: *const Host, font: *const Font, r: Raster, text: []const u8, canvas: *std.ArrayList(u8)) !sheets.Glyph {
    // A byte 1 has no picture, and `measure` takes it for a pair.
    const line = try gpa.dupe(u8, text);
    defer gpa.free(line);
    std.mem.replaceScalar(u8, line, 1, ' ');
    var advance: f32 = 0;
    if (host.measure(font, line.ptr, line.len, &advance) == 0 or !std.math.isFinite(advance)) return error.Host;
    // Room around the line for ink that goes past the pen.
    const pad = r.px + 2;
    if (@abs(advance) > max_canvas or 2 * pad > max_canvas) return error.Large;
    const width = @as(u32, @intFromFloat(@max(advance, 0))) + 1 + 2 * pad;
    const height = 3 * r.px + 2 * pad;
    if (width > max_canvas or height > max_canvas) return error.Large;
    const pen: [2]u32 = .{ pad, pad + 2 * r.px };
    try canvas.resize(gpa, 4 * @as(usize, width) * height);
    @memset(canvas.items, 0);
    if (host.draw(font, line.ptr, line.len, @floatFromInt(pen[0]), @floatFromInt(pen[1]), canvas.items.ptr, width, height) == 0) return error.Host;

    var g: sheets.Glyph = .{ .advance = advance };
    const ink = inkOf(canvas.items, width) orelse return g;
    g.w = ink.x1 - ink.x0 + 1 + 2 * r.spread;
    g.h = ink.y1 - ink.y0 + 1 + 2 * r.spread;
    if (g.w > sheets.max_side or g.h > sheets.max_side) return error.Large;
    const spread: i32 = @intCast(r.spread);
    g.left = @as(i32, @intCast(ink.x0)) - @as(i32, @intCast(pen[0])) - spread;
    g.top = @as(i32, @intCast(pen[1])) - @as(i32, @intCast(ink.y0)) + spread;

    const count = @as(usize, g.w) * g.h;
    const box = try gpa.alloc(u8, if (r.colour) 4 * count else count);
    errdefer gpa.free(box);
    @memset(box, 0);
    for (ink.y0..ink.y1 + 1, r.spread..) |y, to_y| for (ink.x0..ink.x1 + 1, r.spread..) |x, to_x| {
        const from = canvas.items[4 * (y * width + x) ..][0..4];
        const at = to_y * g.w + to_x;
        if (r.colour) {
            for (from[0..3], box[4 * at ..][0..3]) |v, *out| out.* = straight(v, from[3]);
            box[4 * at + 3] = from[3];
        } else box[at] = from[3];
    };
    if (r.colour) {
        g.pixels = box;
    } else {
        const out = try gpa.alloc(u8, count);
        errdefer gpa.free(out);
        // `field` keeps a part of its memory when it runs out of it.
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        try sheets.field(scratch.allocator(), box, g.w, g.h, @floatFromInt(@max(r.spread, 1)), out);
        gpa.free(box);
        g.pixels = out;
    }
    return g;
}

/// A premultiplied channel without its alpha.
fn straight(v: u8, alpha: u8) u8 {
    if (alpha == 0) return 0;
    return @intCast(@min((@as(u32, v) * 255 + alpha / 2) / alpha, 255));
}

const Ink = struct { x0: u32, y0: u32, x1: u32, y1: u32 };

fn inkOf(rgba: []const u8, width: u32) ?Ink {
    var ink: ?Ink = null;
    for (0..rgba.len / 4) |i| {
        if (rgba[4 * i + 3] == 0) continue;
        const x: u32 = @intCast(i % width);
        const y: u32 = @intCast(i / width);
        const b = ink orelse Ink{ .x0 = x, .y0 = y, .x1 = x, .y1 = y };
        ink = .{ .x0 = @min(b.x0, x), .y0 = b.y0, .x1 = @max(b.x1, x), .y1 = y };
    }
    return ink;
}

// ---------------------------------------------------------------- tests

/// A text engine whose font has square letters: `a` to `z` are `px` / 2 wide and high on the baseline,
/// a space has no ink, `*` is a pixel of half red, `!` fails, `<` starts 3 pixels before the pen. The pair `A`, `V` has a
/// kerning of -`px` / 8, and `!` with another cannot be measured (its number is wrong).
pub const fake: Host = .{ .add = &fakeAdd, .metrics = &fakeMetrics, .measure = &fakeMeasure, .draw = &fakeDraw };

fn fakeAdd(_: [*]const u8, _: usize, bytes: [*]const u8, len: usize) callconv(.c) u32 {
    return @intFromBool(std.mem.startsWith(u8, bytes[0..len], "font"));
}

fn fakeMetrics(font: *const Font, ascent: *f32, descent: *f32) callconv(.c) u32 {
    ascent.* = @as(f32, @floatFromInt(font.px)) * 0.75;
    descent.* = @as(f32, @floatFromInt(font.px)) * 0.25;
    return @intFromBool(font.family_len > 0);
}

fn fakeMeasure(font: *const Font, text: [*]const u8, len: usize, advance: *f32) callconv(.c) u32 {
    if (std.mem.indexOfScalar(u8, text[0..len], 1) != null) {
        const works = text[0] != '!';
        advance.* = if (!works) 5 else if (std.mem.eql(u8, text[0..len], "A\x01V")) -@as(f32, @floatFromInt(font.px)) / 8 else 0;
        return @intFromBool(works);
    }
    advance.* = @floatFromInt(len * font.px);
    return 1;
}

fn fakeDraw(font: *const Font, text: [*]const u8, len: usize, x: f32, y: f32, rgba: [*]u8, w: u32, h: u32) callconv(.c) u32 {
    const half = font.px / 2;
    for (text[0..len], 0..) |ch, i| {
        var left: usize = @as(usize, @intFromFloat(x)) + i * font.px;
        var side: usize = half;
        var color = [4]u8{ 255, 255, 255, 255 };
        switch (ch) {
            ' ' => continue,
            '!' => return 0,
            '*' => {
                side = 1;
                color = .{ 64, 0, 0, 128 };
            },
            '<' => left -= 3,
            else => {},
        }
        for (0..side) |dy| for (0..side) |dx| {
            const at = (@as(usize, @intFromFloat(y)) - 1 - dy) * w + left + dx;
            std.debug.assert(at < @as(usize, w) * h);
            rgba[4 * at ..][0..4].* = color;
        };
    }
    return 1;
}

fn wordAt(b: []const u8, i: usize) u32 {
    return std.mem.readInt(u32, b[4 * i ..][0..4], .little);
}

fn realAt(b: []const u8, i: usize) f32 {
    return @bitCast(wordAt(b, i));
}

test "a sheet of fields: boxes, places and the pixels" {
    const job = Job.ofRaster("Fira Sans, serif", "700 8 2 field", "", "a\x00 \x00<b").?;
    var d = run(tt.allocator, &fake, job);
    defer d.deinit(tt.allocator);
    try tt.expectEqual(200, d.status);
    const w = wordAt(d.sheet, 0);
    const h = wordAt(d.sheet, 1);
    try tt.expectEqual(w * h, d.pixels.len);
    try tt.expectEqual(6, realAt(d.sheet, 2));
    try tt.expectEqual(2, realAt(d.sheet, 3));
    try tt.expectEqual(3, wordAt(d.sheet, 4));
    // `a`: 4 x 4 pixels on the baseline, 2 around them.
    const a = 5;
    try tt.expectEqual([2]u32{ 8, 8 }, .{ wordAt(d.sheet, a + 2), wordAt(d.sheet, a + 3) });
    try tt.expectEqual([3]f32{ -2, 6, 8 }, .{ realAt(d.sheet, a + 4), realAt(d.sheet, a + 5), realAt(d.sheet, a + 6) });
    const at = wordAt(d.sheet, a + 1) * w + wordAt(d.sheet, a);
    try tt.expect(d.pixels[at] < 64);
    try tt.expect(d.pixels[at + 3 * w + 3] > 128);
    // The space has no box.
    try tt.expectEqual([2]u32{ 0, 0 }, .{ wordAt(d.sheet, a + 9), wordAt(d.sheet, a + 10) });
    try tt.expectEqual(8, realAt(d.sheet, a + 13));
    // `<b`: from 3 pixels before the pen to 12 after it.
    try tt.expectEqual(3 + 12 + 4, wordAt(d.sheet, a + 14 + 2));
    try tt.expectEqual(-5, realAt(d.sheet, a + 14 + 4));
}

test "the kerning of the pairs is after the glyphs" {
    const cases = [_]struct { []const u8, []const f32 }{
        .{ "", &.{} },
        .{ "A\x01V", &.{-1} },
        .{ "a\x01b\x01A\x01V\x01\x01A\x01!\x01a", &.{ 0, -1, 0, 0 } },
        // A left with no right is no pair.
        .{ "A\x01V\x01A", &.{-1} },
        .{ "A", &.{} },
    };
    for (cases) |case| {
        const pairs, const want = case;
        var d = run(tt.allocator, &fake, Job.ofRaster("x", "400 8 0 field", pairs, "a").?);
        defer d.deinit(tt.allocator);
        try tt.expectEqual(4 * (5 + 7 + want.len), d.sheet.len);
        for (want, 12..) |w, i| try tt.expectEqual(w, realAt(d.sheet, i));
    }
}

test "a text with a byte 1 is a text and not a pair" {
    var d = run(tt.allocator, &fake, Job.ofRaster("x", "400 8 0 field", "", "A\x01V").?);
    defer d.deinit(tt.allocator);
    try tt.expectEqual(24, realAt(d.sheet, 11));
}

test "a sheet of colours has straight alpha" {
    var d = run(tt.allocator, &fake, Job.ofRaster("x", "400 8 0 colour", "", "*").?);
    defer d.deinit(tt.allocator);
    try tt.expectEqualSlices(u8, &.{ 128, 0, 0, 128 }, d.pixels);
}

test "texts with no ink" {
    var d = run(tt.allocator, &fake, Job.ofRaster("x", "400 8 3 field", "", "").?);
    defer d.deinit(tt.allocator);
    try tt.expectEqual([3]u32{ 1, 1, 1 }, .{ wordAt(d.sheet, 0), wordAt(d.sheet, 1), wordAt(d.sheet, 4) });
    try tt.expectEqualSlices(u8, &.{0}, d.pixels);
}

test "failures and limits" {
    for ([_]struct { []const u8, []const u8, []const u8, u16 }{
        .{ "x", "400 8 0 field", "a\x00!", 6 },
        .{ "", "400 8 0 field", "a", 6 },
        .{ "x", "400 8192 0 field", "a", 9 },
        .{ "x", "400 8 8192 field", "a", 9 },
        .{ "x", "400 8 0 field", &@as([3000]u8, @splat('a')), 9 },
        .{ "x", "400 8 1500 field", "a\x00a", 9 },
    }) |case| {
        const family, const spec, const texts, const status = case;
        var d = run(tt.allocator, &fake, Job.ofRaster(family, spec, "", texts).?);
        defer d.deinit(tt.allocator);
        try tt.expectEqual(status, d.status);
        try tt.expect(d.why.len > 0 and d.pixels.len == 0);
    }
    for ([_][]const u8{ "", "0 8 0 field", "1001 8 0 field", "400 0 0 field", "400 8193 0 field", "400 8 -1 field", "400 8 8193 field", "400 8 0", "400 8 0 ink", "400 8 0 field x", "400 x 0 field" }) |spec| {
        try tt.expectEqual(null, Job.ofRaster("x", spec, "", "a"));
    }
}

test "out of memory at any allocation" {
    try tt.checkAllAllocationFailures(tt.allocator, struct {
        fn f(gpa: std.mem.Allocator) !void {
            var d = run(gpa, &fake, Job.ofRaster("x", "400 8 2 field", "A\x01V", "a\x00b*").?);
            defer d.deinit(gpa);
            if (d.status == 8) return error.OutOfMemory;
        }
    }.f, .{});
}

test "fonts" {
    try tt.expectEqual(200, run(tt.allocator, &fake, .{ .font = .{ .family = "f", .bytes = "font!" } }).status);
    try tt.expectEqual(9, run(tt.allocator, &fake, .{ .font = .{ .family = "f", .bytes = "" } }).status);
}
