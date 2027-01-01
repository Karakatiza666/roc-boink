//! The encoder of kind `picture` (picture.zig). It runs in the build, never in a game.
//!
//! The first pass over a tile chooses the sizes of the blocks and rounds the coefficients by their cost,
//! which it estimates with chances that adapt. The counts of all symbols of the picture then give the
//! tables, and a second pass writes the symbols with them.
//!
//! Each build machine must write the same bytes. So the floats use only +, -, *, /, rounding and
//! comparison, and no function of a math library.
const std = @import("std");
const builtin = @import("builtin");
const coder = @import("coder.zig");
const pic = @import("picture.zig");
const Allocator = std.mem.Allocator;
const Bit = coder.Bit;
const Tables = pic.Tables;

pub const Role = enum {
    /// sRGB with alpha.
    colour,
    /// x and y of a normal in red and green. Blue and alpha become 255.
    normal,
    /// Each channel is a linear value.
    mask,

    /// The step at the lowest frequency for each plane, in 1/8.
    fn steps(r: Role) [4]u16 {
        return switch (r) {
            .colour => .{ 36, 61, 61, 36 },
            .normal => @splat(40),
            .mask => @splat(48),
        };
    }
    fn weights(r: Role) [4]u8 {
        return switch (r) {
            .colour => .{ 24, 36, 36, 24 },
            .normal, .mask => @splat(16),
        };
    }
};

pub const Effort = enum {
    /// No search for the sizes of the blocks, for `boink dev`.
    quick,
    full,
};

/// The body for the `width` x `height` texels `rgba` (RGBA8). The texture gets `levels` levels, which the
/// decoder makes. The caller frees the result.
pub fn encode(gpa: Allocator, rgba: []const u8, width: u32, height: u32, levels: u32, role: Role, effort: Effort) Allocator.Error![]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const found = try collect(arena.allocator(), rgba, width, height, levels, role, effort);

    const own = try OwnTables.make(arena.allocator(), &found.count);
    const default = try arena.allocator().create(Tables);
    default.read(pic.default_tables[@backingInt(role)]) catch unreachable;
    const is_own = costOf(&found.count, &own.tables) + (own.coded.len + 2) * 8 * 256 < costOf(&found.count, default);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const p = &found.p;
    try putInt(gpa, &out, u16, p.width);
    try putInt(gpa, &out, u16, p.height);
    try putInt(gpa, &out, u8, p.levels);
    try putInt(gpa, &out, u8, @as(u32, @intFromBool(p.colour)) | if (is_own) 2 else @as(u32, @backingInt(role)) << 2);
    var coded: u32 = 0;
    for (p.coded, 0..) |c, i| coded |= @as(u32, @intFromBool(c)) << @intCast(i);
    try putInt(gpa, &out, u8, coded);
    var from_bits: u32 = 0;
    for (p.from, 0..) |f, i| from_bits |= @as(u32, f) << @intCast(2 * i);
    try putInt(gpa, &out, u8, from_bits);
    for (0..4) |i| if (p.coded[i]) {
        try putInt(gpa, &out, u16, p.step[i]);
        try putInt(gpa, &out, u8, p.weight[i]);
    } else try putInt(gpa, &out, u8, p.value[i]);
    if (is_own) {
        try putInt(gpa, &out, u16, @intCast(own.coded.len));
        try out.appendSlice(gpa, own.coded);
    }
    const lengths_at = out.items.len;
    try out.appendNTimes(gpa, 0, 4 * found.tiles.len);
    for (found.tiles, 0..) |*t, i| {
        const from = out.items.len;
        try writeTile(gpa, &out, t, if (is_own) &own.tables else default);
        std.mem.writeInt(u32, out.items[lengths_at + 4 * i ..][0..4], @intCast(out.items.len - from), .little);
    }
    return out.toOwnedSlice(gpa);
}

fn putInt(gpa: Allocator, out: *std.ArrayList(u8), comptime T: type, v: u32) Allocator.Error!void {
    var b: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &b, @intCast(v), .little);
    try out.appendSlice(gpa, &b);
}

/// A file of `pic.default_tables`: the tables that fit the symbols of all pictures together.
pub fn train(gpa: Allocator, counts: []const Counts) Allocator.Error![]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    // From 1, because another picture can have a symbol that these do not have.
    const sum = try arena.allocator().create(Counts);
    sum.* = @splat(@splat(1));
    for (counts) |*c| for (sum, c) |*a, *b| {
        for (a, b) |*x, y| x.* += y;
    };
    return gpa.dupe(u8, (try OwnTables.make(arena.allocator(), sum)).coded);
}

// ---------------------------------------------------------------- symbols

pub const Counts = [pic.contexts][pic.symbols]u32;

const Symbol = packed struct(u16) { symbol: u5, context: u11 };

const TileSymbols = struct { symbols: []const Symbol, plain: []const u8 };

pub const Collected = struct { p: pic.Params, tiles: []TileSymbols, count: Counts };

/// The first pass.
pub fn collect(arena: Allocator, rgba: []const u8, width: u32, height: u32, levels: u32, role: Role, effort: Effort) Allocator.Error!*Collected {
    std.debug.assert(rgba.len == @as(usize, width) * height * 4);
    const texels = if (role == .colour) try colourUnderTransparent(arena, rgba, width, height) else rgba;
    const out = try arena.create(Collected);
    out.p = paramsOf(texels, width, height, levels, role);
    out.count = @splat(@splat(0));
    out.tiles = try arena.alloc(TileSymbols, out.p.tiles());
    var pass: Pass = .{ .p = out.p, .effort = effort, .texels = texels, .tiles = out.tiles };
    try pass.run(arena, max_threads);
    for (out.tiles) |*t| for (t.symbols) |s| {
        out.count[s.context][s.symbol] += 1;
    };
    return out;
}

/// The plugin host for Windows has no `std.Thread` (platforms/plugin/host/sys_windows.zig).
const max_threads = if (builtin.single_threaded or builtin.os.tag == .windows) 1 else 8;

/// The tiles do not depend on each other, so the bytes are the same with each number of threads.
const Pass = struct {
    p: pic.Params,
    effort: Effort,
    texels: []const u8,
    tiles: []TileSymbols,
    next: std.atomic.Value(usize) = .init(0),
    is_full: std.atomic.Value(bool) = .init(false),

    fn run(pass: *Pass, arena: Allocator, comptime limit: usize) Allocator.Error!void {
        const count = if (limit == 1) 1 else @min(limit, pass.tiles.len, std.Thread.getCpuCount() catch 1);
        // One thread takes the memory of the caller: the plugin host for Windows links no ntdll.
        var arenas: [limit]std.heap.ArenaAllocator = @splat(.init(if (limit == 1) arena else std.heap.page_allocator));
        defer for (&arenas) |*a| a.deinit();
        var threads: [limit]std.Thread = undefined;
        var started: usize = 0;
        while (started + 1 < count) : (started += 1) threads[started] = std.Thread.spawn(.{}, work, .{ pass, arenas[started + 1].allocator() }) catch break;
        pass.work(arenas[0].allocator());
        for (threads[0..started]) |t| t.join();
        if (pass.is_full.raw) return error.OutOfMemory;
        for (pass.tiles) |*t| t.* = .{ .symbols = try arena.dupe(Symbol, t.symbols), .plain = try arena.dupe(u8, t.plain) };
    }

    fn work(pass: *Pass, own: Allocator) void {
        pass.takeTiles(own) catch pass.is_full.store(true, .monotonic);
    }

    fn takeTiles(pass: *Pass, own: Allocator) Allocator.Error!void {
        const w = try own.create(TileWriter);
        while (true) {
            const i = pass.next.fetchAdd(1, .monotonic);
            if (i >= pass.tiles.len) return;
            w.start(own, pass.p, pass.effort);
            w.load(pass.texels, i);
            pass.tiles[i] = try w.run(pass.p.tileSize(i));
        }
    }
};

fn paramsOf(rgba: []const u8, width: u32, height: u32, levels: u32, role: Role) pic.Params {
    var p: pic.Params = .{ .width = width, .height = height, .levels = levels, .colour = role == .colour, .coded = @splat(false), .step = role.steps(), .weight = role.weights() };
    for (0..4) |c| {
        if (role == .normal and c >= 2) continue;
        p.value[c] = rgba[c];
        var i = c;
        while (i < rgba.len) : (i += 4) {
            if (rgba[i] != rgba[c]) p.coded[c] = true;
        }
    }
    if (role == .colour) {
        @memset(p.coded[0..3], true);
        return p;
    }
    for (1..4) |c| for (0..c) |before| {
        if (p.coded[c] and p.coded[before] and areEqual(rgba, c, before)) {
            p.coded[c] = false;
            p.from[c] = @intCast(before);
        }
    };
    return p;
}

fn areEqual(rgba: []const u8, a: usize, b: usize) bool {
    var i: usize = 0;
    while (i < rgba.len) : (i += 4) {
        if (rgba[i + a] != rgba[i + b]) return false;
    }
    return true;
}

/// The colour of a texel with alpha 0 cannot be seen, but the texture filter and the mip levels mix it into the
/// visible texels beside it. So such a texel gets the mean colour of the nearest visible ones, which also
/// takes few bits.
fn colourUnderTransparent(arena: Allocator, rgba: []const u8, width: usize, height: usize) Allocator.Error![]const u8 {
    var i: usize = 3;
    while (i < rgba.len and rgba[i] != 0) i += 4;
    if (i >= rgba.len) return rgba;
    // Level k has the sums of squares of 1 << k texels: red, green, blue, and the count of visible texels.
    const Level = struct { w: usize, h: usize, sums: [][4]f64 };
    var levels: std.ArrayList(Level) = .empty;
    const first: Level = .{ .w = width, .h = height, .sums = try arena.alloc([4]f64, width * height) };
    for (first.sums, 0..) |*s, k| {
        const visible: f64 = if (rgba[4 * k + 3] > 0) 1 else 0;
        for (s[0..3], rgba[4 * k ..][0..3]) |*x, v| x.* = visible * @as(f64, @floatFromInt(v));
        s[3] = visible;
    }
    try levels.append(arena, first);
    while (levels.items[levels.items.len - 1].sums.len > 1) {
        const below = levels.items[levels.items.len - 1];
        const w = (below.w + 1) / 2;
        const h = (below.h + 1) / 2;
        const next: Level = .{ .w = w, .h = h, .sums = try arena.alloc([4]f64, w * h) };
        @memset(next.sums, @splat(0));
        for (below.sums, 0..) |s, k| {
            for (&next.sums[k / below.w / 2 * w + k % below.w / 2], s) |*x, v| x.* += v;
        }
        try levels.append(arena, next);
    }
    const out = try arena.dupe(u8, rgba);
    for (0..width * height) |k| {
        if (rgba[4 * k + 3] != 0) continue;
        const found = for (levels.items, 0..) |l, n| {
            const s = l.sums[(k / width >> @intCast(n)) * l.w + (k % width >> @intCast(n))];
            if (s[3] > 0) break s;
        } else return rgba;
        for (out[4 * k ..][0..3], found[0..3]) |*o, v| o.* = @intFromFloat(@round(v / found[3]));
    }
    return out;
}

// ---------------------------------------------------------------- tables

/// The logarithm to base 2 of `x` >= 1, equal on each machine.
fn log2(x: f64) f64 {
    const bits: u64 = @bitCast(x);
    const exponent: f64 = @floatFromInt(@as(i64, @intCast(bits >> 52 & 0x7ff)) - 1023);
    const m: f64 = @bitCast((bits & ((1 << 52) - 1)) | 1023 << 52);
    // ln(m / sqrt 2) = 2 atanh(z), as a series.
    const z = (m - 1.4142135623730951) / (m + 1.4142135623730951);
    var sum: f64 = 0;
    var k: f64 = 13;
    while (k > 0) : (k -= 2) sum = sum * z * z + 1 / k;
    return exponent + 0.5 + 2 * z * sum * 1.4426950408889634;
}

/// The bits of symbols with these counts, with chances that fit them.
fn entropy(count: *const [pic.symbols]u32) f64 {
    var n: f64 = 0;
    for (count) |x| n += @floatFromInt(x);
    if (n == 0) return 0;
    var bits = n * log2(n);
    for (count) |x| if (x > 1) {
        const v: f64 = @floatFromInt(x);
        bits -= v * log2(v);
    };
    return bits;
}
/// About the bits of a table in the head.
fn tableBits(count: *const [pic.symbols]u32) f64 {
    var bits: f64 = 5;
    for (count) |x| bits += if (x != 0) 7 else 0.5;
    return bits;
}

/// The bits of the symbols with `tables`, in 1/256. More than any picture if a symbol has no chance.
fn costOf(count: *const Counts, tables: *const Tables) u64 {
    var sum: u64 = 0;
    for (count, tables.map) |*c, number| {
        const chances = chancesOf(tables, number);
        for (c, chances) |n, f| if (n > 0) {
            if (f == 0) return 1 << 62;
            sum += @as(u64, n) * @as(u64, @intFromFloat((pic.chance_bits - log2(@floatFromInt(f))) * 256));
        };
    }
    return sum;
}
fn chancesOf(t: *const Tables, number: usize) Tables.Chances {
    var f: Tables.Chances = @splat(0);
    for (t.of[number]) |e| f[e >> 23] += 1;
    return f;
}

const OwnTables = struct {
    tables: Tables,
    coded: []const u8,

    fn make(arena: Allocator, count: *const Counts) Allocator.Error!*OwnTables {
        const own = try arena.create(OwnTables);
        const map = &own.tables.map;
        var groups: [pic.max_tables][pic.symbols]u32 = @splat(@splat(0));
        var used: u32 = 0;
        var sums: [pic.contexts]u64 = @splat(0);
        for (&sums, count) |*s, *c| for (c) |x| {
            s.* += x;
        };
        var order: [pic.contexts]u16 = undefined;
        for (&order, 0..) |*o, i| o.* = @intCast(i);
        std.mem.sort(u16, &order, &sums, struct {
            fn hasMore(s: *[pic.contexts]u64, a: u16, b: u16) bool {
                return s[a] > s[b];
            }
        }.hasMore);
        // The contexts with the most symbols come first. Each shares a table, or gets a new one where that is
        // shorter.
        for (order) |context| {
            if (sums[context] == 0) break;
            const mine = &count[context];
            const alone = entropy(mine);
            var to: u32 = used;
            var least: f64 = if (used == 0) 0 else if (used < pic.max_tables) tableBits(mine) else std.math.floatMax(f64);
            for (groups[0..used], 0..) |*g, i| {
                var both = g.*;
                for (&both, mine) |*a, b| a.* += b;
                const more = entropy(&both) - entropy(g) - alone;
                if (more < least) {
                    least = more;
                    to = @intCast(i);
                }
            }
            used = @max(used, to + 1);
            for (&groups[to], mine) |*a, b| a.* += b;
            map[context] = @intCast(to);
        }
        // A context without symbols repeats the one before it, which is the shortest in the head.
        for (0..pic.contexts) |i| if (sums[i] == 0) {
            map[i] = if (i == 0) 0 else map[i - 1];
        };
        used = @max(used, 1);
        var chances: [pic.max_tables]Tables.Chances = @splat(@splat(0));
        for (chances[0..used], groups[0..used], 0..) |*c, *g, i| {
            c.* = normalise(g);
            own.tables.spread(i, c) catch unreachable;
        }
        own.tables.count = used;
        own.tables.ready();
        var w: BitWriter = .{ .e = .{ .gpa = arena } };
        Tables.code(&w, &used, map, &chances) catch unreachable;
        own.coded = try w.e.finish();
        return own;
    }
};
const BitWriter = struct {
    e: coder.Encoder,
    pub fn sym(w: *BitWriter, b: *Bit, x: u1) u1 {
        w.e.bit(b, x);
        return x;
    }
    pub fn rawBits(w: *BitWriter, v: u32, n: u5) u32 {
        w.e.raw(v, n);
        return v;
    }
};

/// Chances in the ratio of the counts, with the sum 1 << `chance_bits`. A symbol that occurs has at least 1.
fn normalise(count: *const [pic.symbols]u32) Tables.Chances {
    const whole = 1 << pic.chance_bits;
    var f: Tables.Chances = @splat(0);
    var n: u64 = 0;
    for (count) |x| n += x;
    if (n == 0) {
        f[0] = whole;
        return f;
    }
    var left: i32 = whole;
    for (&f, count) |*y, x| if (x != 0) {
        y.* = @intCast(@max(1, (x * @as(u64, whole) + n / 2) / n));
        left -= y.*;
    };
    // The largest one takes the rest, because that changes its cost the least.
    while (left != 0) {
        const largest = &f[std.mem.findMax(u16, &f)];
        const change = @max(left, -@as(i32, largest.* / 8 + 1));
        largest.* = @intCast(largest.* + change);
        left -= change;
    }
    return f;
}

/// Appends a tile. A state of rANS is a stack, so the symbols go in from the last to the first.
fn writeTile(gpa: Allocator, out: *std.ArrayList(u8), t: *const TileSymbols, tables: *const Tables) Allocator.Error!void {
    var chances: [pic.max_tables]Tables.Chances = undefined;
    var starts: [pic.max_tables][pic.symbols]u32 = undefined;
    for (0..tables.count) |i| {
        chances[i] = chancesOf(tables, i);
        var at: u32 = 0;
        for (&starts[i], chances[i]) |*s, f| {
            s.* = at;
            at += f;
        }
    }
    var states: [pic.lanes]u32 = @splat(pic.first_state);
    var words: std.ArrayList(u16) = .empty;
    defer words.deinit(gpa);
    var i = t.symbols.len;
    while (i > 0) {
        i -= 1;
        const s = t.symbols[i];
        const number = tables.map[s.context];
        const f: u32 = chances[number][s.symbol];
        const x = &states[i % pic.lanes];
        if (x.* >= @as(u64, f) << (32 - pic.chance_bits)) {
            try words.append(gpa, @truncate(x.*));
            x.* >>= 16;
        }
        x.* = (x.* / f << pic.chance_bits) + x.* % f + starts[number][s.symbol];
    }
    i = pic.lanes;
    while (i > 0) {
        i -= 1;
        try words.appendSlice(gpa, &.{ @truncate(states[i] >> 16), @truncate(states[i]) });
    }
    try putInt(gpa, out, u32, @intCast(words.items.len * 2));
    std.mem.reverse(u16, words.items);
    for (words.items) |w| try putInt(gpa, out, u16, w);
    try out.appendSlice(gpa, t.plain);
}

// ---------------------------------------------------------------- costs

/// The chances that adapt.
const Models = struct {
    split: [2]Bit,
    last: [4][3][6][16]Bit,
    last_low: [4][12][2]Bit,
    zero: [4][3][8][12]Bit,
    one: [4][8][12]Bit,
    two: [4][8][12]Bit,
    large: [4][12][16]Bit,
    large_low: [4][16]Bit,
    mean: [4][3][16]Bit,
    mean_low: [4][16]Bit,

    fn reset(m: *Models) void {
        @memset(std.mem.bytesAsSlice(Bit, std.mem.asBytes(m)), .{});
    }
};
/// A target of `codeLevels` that adds the cost, in 1/256 bit.
const Cost = struct {
    bits: u64 = 0,
    inline fn sym(c: *Cost, b: *Bit, x: u1) void {
        c.bits += b.cost(x);
    }
    inline fn raw(c: *Cost, n: usize) void {
        c.bits += n << 8;
    }
};
/// A target of `codeLevels` that adapts the chances.
const Learn = struct {
    inline fn sym(_: *Learn, b: *Bit, x: u1) void {
        b.learn(x);
    }
    inline fn raw(_: *Learn, _: usize) void {}
};

/// A number as its count of bits, its second highest bit with a chance of its own, and plain bits.
inline fn codeNumber(c: anytype, class: *[16]Bit, low: *[16]Bit, v: u32) void {
    const n: u32 = 32 - @clz(v);
    for (0..@min(n + 1, 15)) |i| c.sym(&class[i], @intFromBool(i < n));
    if (n <= 1) return;
    c.sym(&low[@min(n, 15)], @truncate(v >> @intCast(n - 2)));
    c.raw(n - 2);
}

/// Gives the bits of the levels `q` of a block to `c`. The result is the activity for the neighbours.
fn codeLevels(c: anytype, m: *Models, pc: usize, sz: u2, act: usize, q: []const i32) u32 {
    const n = @as(usize, 8) << sz;
    const scan = pic.scanOf(sz);
    codeNumber(c, &m.mean[pc][sz], &m.mean_low[pc], @abs(q[0]));
    if (q[0] != 0) c.raw(1);

    const last = lastOf(scan, q);
    const last_bits: u32 = 32 - @clz(@as(u32, @intCast(last)));
    for (0..@min(last_bits + 1, 11)) |i| c.sym(&m.last[pc][sz][act][i], @intFromBool(i < last_bits));
    if (last_bits > 1) c.sym(&m.last_low[pc][last_bits][0], @truncate(last >> @intCast(last_bits - 2)));
    if (last_bits > 2) c.sym(&m.last_low[pc][last_bits][1], @truncate(last >> @intCast(last_bits - 3)));
    c.raw(last_bits -| 3);

    var near: Near = .init(n);
    var total: u32 = 0;
    var i = last;
    while (i > 0) : (i -= 1) {
        const at = scan[i];
        const sc = near.class(at);
        const ps = pic.posClass(at / n + at % n, sz);
        const a: u32 = @abs(q[at]);
        if (i != last) c.sym(&m.zero[pc][sz][ps][sc], @intFromBool(a != 0));
        if (a == 0) continue;
        c.sym(&m.one[pc][ps][sc], @intFromBool(a > 1));
        if (a > 1) c.sym(&m.two[pc][ps][sc], @intFromBool(a > 2));
        if (a > 2) codeNumber(c, &m.large[pc][sc], &m.large_low[pc], a - 3);
        c.raw(1);
        near.set(at, a);
        total += @min(a, 15);
    }
    return (total * 4) >> (2 * @as(u5, sz));
}
/// The place in the scan of the last level that is not zero.
fn lastOf(scan: []const u16, q: []const i32) usize {
    var last = scan.len - 1;
    while (last > 0 and q[scan[last]] == 0) last -= 1;
    return last;
}

/// The sizes of the levels that come earlier in the stream, at most 15 each.
const Near = struct {
    n: usize,
    sizes: [34 * 34]u8,

    fn init(n: usize) Near {
        return .{ .n = n, .sizes = @splat(0) };
    }
    fn set(s: *Near, at: usize, a: u32) void {
        s.sizes[at / s.n * (s.n + 2) + at % s.n] = @intCast(@min(a, 15));
    }
    fn class(s: *const Near, at: usize) usize {
        const st = s.n + 2;
        const p = s.sizes[at / s.n * st + at % s.n ..];
        return pic.sum_class[@min(@as(usize, p[1]) + p[2] + p[st] + p[st + 1] + p[2 * st], 79)];
    }
};

// ---------------------------------------------------------------- a tile

const TileWriter = struct {
    /// The state of the decoder, for the predictions.
    t: pic.Tile,
    p: pic.Params,
    effort: Effort,
    m: Models,
    strength: u3,
    px: [4][pic.tile_side * pic.tile_side]f32,

    arena: Allocator,
    symbols: std.ArrayList(Symbol),
    plain: std.ArrayList(u8),
    /// The next `bit_count` bits of `plain`.
    bits: u64,
    bit_count: u6,

    /// One bit is worth this squared error, in squared steps.
    const lambda = 0.115;

    fn start(w: *TileWriter, arena: Allocator, p: pic.Params, effort: Effort) void {
        w.t.start();
        w.m.reset();
        w.p = p;
        w.effort = effort;
        w.arena = arena;
        w.symbols = .empty;
        w.plain = .empty;
        w.bits = 0;
        w.bit_count = 0;
    }

    /// The planes of tile `i`. Outside of the picture, its last row and column repeat.
    fn load(w: *TileWriter, rgba: []const u8, i: usize) void {
        const across = (w.p.width + pic.tile_side - 1) / pic.tile_side;
        for (0..pic.tile_side) |y| for (0..pic.tile_side) |x| {
            const from_x = @min(i % across * pic.tile_side + x, w.p.width - 1);
            const from_y = @min(i / across * pic.tile_side + y, w.p.height - 1);
            var c: [4]f32 = undefined;
            for (&c, rgba[4 * (from_y * w.p.width + from_x) ..][0..4]) |*to, v| to.* = @as(f32, @floatFromInt(v)) - 128;
            const planes = if (w.p.colour) [4]f32{ (c[0] + 2 * c[1] + c[2]) / 4, (c[0] - c[2]) / 2, (2 * c[1] - c[0] - c[2]) / 4, c[3] } else c;
            for (&w.px, planes) |*plane, v| plane[y * pic.tile_side + x] = v;
        };
    }

    fn run(w: *TileWriter, size: struct { u32, u32 }) Allocator.Error!TileSymbols {
        var y: usize = 0;
        while (y < size[1]) : (y += pic.square) {
            var x: usize = 0;
            while (x < size[0]) : (x += pic.square) try w.squareAt(x, y);
        }
        // Fills the last byte.
        try w.putPlain(0, 7);
        return .{ .symbols = w.symbols.items, .plain = w.plain.items };
    }

    fn squareAt(w: *TileWriter, x: usize, y: usize) Allocator.Error!void {
        w.strength = w.strengthOf(x, y);
        try w.put(pic.strength_ctx, w.strength);
        const from_luma = w.lumaShare(x, y);
        if (w.p.colour) for (from_luma[1..3], 0..) |f, i| {
            try w.putValue(pic.luma_ctx + i, if (f < 0) @intCast(-f * 2 - 1) else @intCast(f * 2));
        };
        var is_split = w.effort == .quick;
        var quarters: [4]bool = @splat(false);
        if (w.effort == .full) {
            const whole = w.price(2, x, y, &from_luma) + bitsOf(&w.m.split[0], 0);
            var parts = bitsOf(&w.m.split[0], 1);
            for (&quarters, 0..) |*q, k| {
                const x16 = x + (k & 1) * 16;
                const y16 = y + (k >> 1) * 16;
                const one = w.price(1, x16, y16, &from_luma) + bitsOf(&w.m.split[1], 0);
                var four = bitsOf(&w.m.split[1], 1);
                for (0..4) |j| four += w.price(0, x16 + (j & 1) * 8, y16 + (j >> 1) * 8, &from_luma);
                q.* = four < one;
                parts += @min(one, four);
            }
            is_split = parts < whole;
        }
        try w.putSplit(0, is_split);
        if (!is_split) return w.write(2, x, y, &from_luma);
        for (quarters, 0..) |q, k| {
            const x16 = x + (k & 1) * 16;
            const y16 = y + (k >> 1) * 16;
            try w.putSplit(1, q);
            if (!q) {
                try w.write(1, x16, y16, &from_luma);
            } else for (0..4) |j| try w.write(0, x16 + (j & 1) * 8, y16 + (j >> 1) * 8, &from_luma);
        }
    }
    fn bitsOf(b: *const Bit, x: u1) f64 {
        return @as(f64, @floatFromInt(b.cost(x))) / 256;
    }
    fn putSplit(w: *TileWriter, level: usize, is_split: bool) Allocator.Error!void {
        w.m.split[level].learn(@intFromBool(is_split));
        try w.put(pic.split_ctx + level, @intFromBool(is_split));
    }

    /// The part of luma that predicts each chroma plane, in 1/8. It is the slope of the best line through the
    /// texels, without the means of the blocks of 8 x 8.
    fn lumaShare(w: *const TileWriter, x: usize, y: usize) [4]i32 {
        var share: [4]i32 = @splat(0);
        if (!w.p.colour) return share;
        for (1..3) |plane| {
            var both: f64 = 0;
            var luma: f64 = 1;
            for (0..4) |by| for (0..4) |bx| {
                var sum_l: f64 = 0;
                var sum_c: f64 = 0;
                var sum_ll: f64 = 0;
                var sum_lc: f64 = 0;
                for (0..8) |j| {
                    const at = (y + by * 8 + j) * pic.tile_side + x + bx * 8;
                    for (w.px[0][at..][0..8], w.px[plane][at..][0..8]) |l, c| {
                        sum_l += l;
                        sum_c += c;
                        sum_ll += l * l;
                        sum_lc += l * c;
                    }
                }
                both += sum_lc - sum_l * sum_c / 64;
                luma += sum_ll - sum_l * sum_l / 64;
            };
            share[plane] = @intFromFloat(std.math.clamp(@round(both / luma * 8), -16, 15));
        }
        return share;
    }

    /// Larger steps where the picture is busy, because errors are harder to see there. The measure is the mean
    /// logarithm of the variance in blocks of 8 x 8.
    fn strengthOf(w: *const TileWriter, x: usize, y: usize) u3 {
        var sum: f64 = 0;
        for (0..4) |by| for (0..4) |bx| {
            var variance: f64 = 0;
            for (0..4) |plane| {
                if (!w.p.coded[plane] or (w.p.colour and plane > 0)) continue;
                var a: f64 = 0;
                var aa: f64 = 0;
                for (0..8) |j| for (w.px[plane][(y + by * 8 + j) * pic.tile_side + x + bx * 8 ..][0..8]) |v| {
                    a += v;
                    aa += v * v;
                };
                variance += (aa - a * a / 64) / 64;
            }
            sum += log2(1 + @max(0, variance));
        };
        return @intFromFloat(std.math.clamp(@round((sum / 16 - 5.5) * 0.7 + 3), 0, 7));
    }

    /// The bits of a block and its errors, which count as bits.
    fn price(w: *TileWriter, comptime sz: u2, x: usize, y: usize, from_luma: *const [4]i32) f64 {
        const n = 8 << @as(comptime_int, sz);
        var luma: [n * n]i32 = undefined;
        var sum: f64 = 0;
        for (0..4) |plane| {
            if (!w.p.coded[plane]) continue;
            var b: Block(sz) = undefined;
            b.make(w, plane, x, y, from_luma[plane], &luma);
            if (plane == 0) luma = b.co;
            var c: Cost = .{};
            _ = codeLevels(&c, &w.m, pic.planeClass(&w.p, plane), sz, w.t.actOf(plane, x / 8, y / 8), &b.q);
            var errors: f64 = 0;
            for (b.want, b.co) |want, got| {
                const e: f64 = want - @as(f32, @floatFromInt(got)) / 8;
                errors += e * e;
            }
            sum += errors / b.bit_price + @as(f64, @floatFromInt(c.bits)) / 256;
        }
        return sum;
    }

    fn write(w: *TileWriter, comptime sz: u2, x: usize, y: usize, from_luma: *const [4]i32) Allocator.Error!void {
        const n = 8 << @as(comptime_int, sz);
        var luma: [n * n]i32 = undefined;
        for (0..4) |plane| {
            if (!w.p.coded[plane]) continue;
            var b: Block(sz) = undefined;
            b.make(w, plane, x, y, from_luma[plane], &luma);
            if (plane == 0) luma = b.co;
            const pc = pic.planeClass(&w.p, plane);
            const act = w.t.actOf(plane, x / 8, y / 8);
            try w.putLevels(pc, sz, act, &b.q);
            var learn: Learn = .{};
            const new_act = codeLevels(&learn, &w.m, pc, sz, act, &b.q);
            w.t.setBlock(plane, x / 8, y / 8, sz, new_act, @divFloor(b.co[0], n));
        }
    }

    /// The symbols of a block, in the order of the decoder.
    fn putLevels(w: *TileWriter, pc: usize, sz: u2, act: usize, q: []const i32) Allocator.Error!void {
        const n = @as(usize, 8) << sz;
        const scan = pic.scanOf(sz);
        try w.putValue(pic.mean_ctx + pc * 3 + sz, @abs(q[0]));
        if (q[0] != 0) try w.putPlain(@intFromBool(q[0] < 0), 1);
        const last = lastOf(scan, q);
        const last_bits: u5 = @intCast(32 - @clz(@as(u32, @intCast(last))));
        try w.put(pic.last_ctx + (pc * 3 + sz) * 6 + act, last_bits);
        if (last_bits > 1) try w.putPlain(@as(u32, @intCast(last)) - (@as(u32, 1) << (last_bits - 1)), last_bits - 1);
        var near: Near = .init(n);
        var i = last;
        while (i > 0) : (i -= 1) {
            const at = scan[i];
            const a: u32 = @abs(q[at]);
            try w.putValue((pc * 8 + pic.posClass(at / n + at % n, sz)) * 12 + near.class(at), a);
            if (a != 0) try w.putPlain(@intFromBool(q[at] < 0), 1);
            near.set(at, a);
        }
    }
    fn put(w: *TileWriter, context: usize, symbol: u32) Allocator.Error!void {
        try w.symbols.append(w.arena, .{ .context = @intCast(context), .symbol = @intCast(symbol) });
    }
    fn putValue(w: *TileWriter, context: usize, v: u32) Allocator.Error!void {
        if (v < 14) return w.put(context, v);
        var k = pic.escapes.len - 1;
        while (v < pic.escapes[k].base) k -= 1;
        try w.put(context, @intCast(14 + k));
        try w.putPlain(v - pic.escapes[k].base, pic.escapes[k].extra);
    }
    fn putPlain(w: *TileWriter, v: u32, n: u5) Allocator.Error!void {
        w.bits |= @as(u64, v) << w.bit_count;
        w.bit_count += n;
        while (w.bit_count >= 8) {
            try w.plain.append(w.arena, @truncate(w.bits));
            w.bits >>= 8;
            w.bit_count -= 8;
        }
    }
};

/// One plane of a block.
fn Block(comptime sz: u2) type {
    return struct {
        const n = 8 << @as(comptime_int, sz);
        const B = @This();

        /// The coefficients of the picture.
        want: [n * n]f32,
        /// The levels. The first one is the difference to the predicted mean.
        q: [n * n]i32,
        /// The coefficients that the decoder gets, in 1/8.
        co: [n * n]i32,
        /// The squared error that counts as one bit.
        bit_price: f32,

        fn make(b: *B, w: *const TileWriter, plane: usize, x: usize, y: usize, share: i32, luma: *const [n * n]i32) void {
            const p = &w.p;
            var texels: [n * n]f32 = undefined;
            for (0..n) |j| @memcpy(texels[j * n ..][0..n], w.px[plane][(y + j) * pic.tile_side + x ..][0..n]);
            forward(n, &texels, &b.want);
            const step: u32 = @as(u32, p.step[plane]) * pic.strengths[w.strength];
            const step_f = @as(f32, @floatFromInt(step)) / 128;
            b.bit_price = TileWriter.lambda * step_f * step_f;

            var rest = b.want;
            if (share != 0) for (rest[1..], luma[1..]) |*r, l| {
                r.* -= @as(f32, @floatFromInt((share * l) >> 3)) / 8;
            };
            b.round(w, plane, &rest, step);
            const mean = w.t.meanOf(plane, x / 8, y / 8);
            const mean_step = pic.meanStep(p, plane);
            // The first coefficient is n times the mean, and means are in 1/8.
            b.q[0] = @intFromFloat(@round((rest[0] * 8 / n - @as(f32, @floatFromInt(mean))) / @as(f32, @floatFromInt(mean_step))));

            b.co[0] = (mean + b.q[0] * mean_step) * n;
            for (1..n * n) |i| {
                const a: i64 = @abs(b.q[i]);
                const s: i64 = (step * pic.weightOf(p, plane, i % n, i / n, n)) >> 4;
                const size: i32 = if (a == 0) 0 else @intCast(((a * 16 - pic.bias) * s + 128) >> 8);
                b.co[i] = if (b.q[i] < 0) -size else size;
                if (share != 0) b.co[i] += (share * luma[i]) >> 3;
            }
        }

        /// Chooses each level but the first by its error and its bits: the nearest one, the one below it, or 0.
        fn round(b: *B, w: *const TileWriter, plane: usize, rest: *const [n * n]f32, step: u32) void {
            const pc = pic.planeClass(&w.p, plane);
            const bias = @as(f32, pic.bias) / 16;
            const scan = pic.scanOf(sz);
            var near: Near = .init(n);
            var is_last = true;
            var i: usize = n * n - 1;
            while (i > 0) : (i -= 1) {
                const at = scan[i];
                const s = @as(f32, @floatFromInt(step * pic.weightOf(&w.p, plane, at % n, at / n, n))) / 2048;
                const a = @abs(rest[at]);
                const top: u32 = @intFromFloat(@min(16000, @floor(a / s + 0.5 + bias)));
                b.q[at] = 0;
                if (top == 0) continue;
                const ps = pic.posClass(at / n + at % n, sz);
                const sc = near.class(at);
                var least: f32 = std.math.floatMax(f32);
                var best: u32 = 0;
                for ([_]u32{ top, top - 1, 0 }) |l| {
                    // The error of 0 is too large for larger levels.
                    if (l == 0 and top > 2) continue;
                    const got = if (l == 0) 0 else (@as(f32, @floatFromInt(l)) - bias) * s;
                    // Zeros after the last level take no bits. A new last level makes the block longer.
                    const bits = if (!is_last) levelBits(&w.m, pc, ps, sc, l) else if (l == 0) 0 else levelBits(&w.m, pc, ps, sc, l) + 1.5;
                    const cost = (a - got) * (a - got) / b.bit_price + bits;
                    if (cost < least) {
                        least = cost;
                        best = l;
                    }
                }
                if (best == 0) continue;
                is_last = false;
                b.q[at] = if (rest[at] < 0) -@as(i32, @intCast(best)) else @intCast(best);
                near.set(at, best);
            }
        }
        fn levelBits(m: *const Models, pc: usize, ps: usize, sc: usize, a: u32) f32 {
            var c = m.zero[pc][sz][ps][sc].cost(@intFromBool(a > 0));
            if (a > 0) c += 256 + m.one[pc][ps][sc].cost(@intFromBool(a > 1));
            if (a > 1) c += m.two[pc][ps][sc].cost(@intFromBool(a > 2));
            if (a > 2) {
                const bits: u32 = 32 - @clz(a - 3);
                for (0..@min(bits + 1, 15)) |i| c += m.large[pc][sc][i].cost(@intFromBool(i < bits));
                c += (bits -| 1) * 256;
            }
            return @as(f32, @floatFromInt(c)) / 256;
        }
    };
}

/// The coefficients of texels. `pic.inverse` gives the texels back, but for rounding.
fn forward(comptime n: usize, texels: *const [n * n]f32, co: *[n * n]f32) void {
    const V = @Vector(8, f32);
    const basis = comptime table: {
        @setEvalBranchQuota(100000);
        var t: [n][n]f32 = undefined;
        for (pic.basis(n), 0..) |row, k| for (row, 0..) |v, x| {
            t[k][x] = @as(f32, @floatFromInt(v)) / 16384;
        };
        break :table t;
    };
    var rows: [n * n]f32 = undefined;
    for (0..n) |y| {
        var u: usize = 0;
        while (u < n) : (u += 8) {
            var sum: V = @splat(0);
            for (0..n) |x| {
                var column: [8]f32 = undefined;
                for (&column, basis[u..][0..8]) |*c, *row| c.* = row[x];
                sum += @as(V, @splat(texels[y * n + x])) * @as(V, column);
            }
            rows[y * n + u ..][0..8].* = sum;
        }
    }
    for (0..n) |v| {
        var u: usize = 0;
        while (u < n) : (u += 8) {
            var sum: V = @splat(0);
            for (0..n) |y| sum += @as(V, @splat(basis[v][y])) * @as(V, rows[y * n + u ..][0..8].*);
            co[v * n + u ..][0..8].* = sum;
        }
    }
}

test "the tiles are the same with each number of threads" {
    const testing = std.testing;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const width = 700;
    const height = 600;
    const texels = try arena.alloc(u8, width * height * 4);
    var prng: std.Random.DefaultPrng = .init(3);
    for (texels, 0..) |*t, i| t.* = @truncate(i / 64 + prng.random().uintLessThan(u8, 24));
    const p = paramsOf(texels, width, height, 1, .colour);
    var lists: [2][]TileSymbols = undefined;
    inline for (.{ 1, 5 }, &lists) |threads, *list| {
        list.* = try arena.alloc(TileSymbols, p.tiles());
        var pass: Pass = .{ .p = p, .effort = .quick, .texels = texels, .tiles = list.* };
        try pass.run(arena, threads);
    }
    try testing.expectEqual(9, lists[0].len);
    try testing.expectEqualDeep(lists[0], lists[1]);
}
