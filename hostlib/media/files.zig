//! Files and slices of packages/core/Asset.roc on native hosts: the rules for a path, the open files,
//! and the bytes of a slice in order. A file on the disk stays there. Only the part in use is in
//! memory. The statuses are those of platforms/web/www/assets.js.

const std = @import("std");
const sys = @import("sys.zig");
const find = @import("find.zig");
const packs_api = @import("packs_api.zig");
const flate = std.compress.flate;
const Allocator = std.mem.Allocator;

/// The most bytes that `bytes!` gives, and that a clip or a picture has in its file.
pub const max_bytes = 1 << 30;
/// No deflate stream makes more bytes than this from one byte.
const max_inflate = 1032;
/// The bytes that one read of a compressed slice takes from the file.
const read_bytes = 1 << 16;

/// `error.Changed`: the file on the disk is shorter than when it was opened.
/// `error.NewerPack`: this host has no decoder for the kind or version of a packed slice.
/// `error.NoPacks`: the app has no `libboink_packs`.
pub const Error = error{ OutOfMemory, BadDeflate, BadPack, NewerPack, NoPacks, WrongSize, Changed, ReadFailed };

/// `libboink_packs`, or null. The tests give the table of packs_export.zig.
pub var findPacks: *const fn () ?*const packs_api.Api = find.Library(packs_api, "boink_packs").table;

/// A path of `open!`: names with `/` between them, inside of `assets/`.
pub fn isInside(path: []const u8) bool {
    if (!std.unicode.utf8ValidateSlice(path)) return false;
    for (path) |c| if (c < 0x20 or c == '\\' or c == ':') return false;
    var names = std.mem.splitScalar(u8, path, '/');
    while (names.next()) |name| if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;
    return true;
}

/// Reads the files of the app where they are not in a folder, as in the APK of an Android app.
/// The functions are called on several threads at once.
pub const Opener = extern struct {
    ctx: ?*anyopaque,
    /// The file at a path in `assets/`, and its length. Null: there is none.
    open: *const fn (ctx: ?*anyopaque, path: [*]const u8, path_len: usize, len: *u64) callconv(.c) ?*anyopaque,
    /// Read exactly `n` bytes from byte `at`. 0 for an error.
    read: *const fn (ctx: ?*anyopaque, file: *anyopaque, at: u64, out: [*]u8, n: usize) callconv(.c) u32,
    close: *const fn (ctx: ?*anyopaque, file: *anyopaque) callconv(.c) void,
};

/// The bytes behind a file of the app. Open files of one path share it.
pub const Source = struct {
    gpa: Allocator,
    from: union(enum) {
        bytes: []u8,
        disk: sys.File,
        opener: struct { of: Opener, file: *anyopaque },
    },
    len: u64,
    users: std.atomic.Value(u32) = .init(1),

    /// Takes `bytes`, which `gpa` owns.
    pub fn ofBytes(gpa: Allocator, bytes: []u8) Allocator.Error!*Source {
        const s = try gpa.create(Source);
        s.* = .{ .gpa = gpa, .from = .{ .bytes = bytes }, .len = bytes.len };
        return s;
    }

    pub fn onDisk(gpa: Allocator, path: []const u8) (sys.FileError)!*Source {
        const f = try sys.File.open(path);
        errdefer f.close();
        const len = try f.size();
        const s = try gpa.create(Source);
        s.* = .{ .gpa = gpa, .from = .{ .disk = f }, .len = len };
        return s;
    }

    pub fn fromOpener(gpa: Allocator, of: Opener, path: []const u8) error{ OutOfMemory, NotFound }!*Source {
        const s = try gpa.create(Source);
        errdefer gpa.destroy(s);
        var len: u64 = 0;
        const file = of.open(of.ctx, path.ptr, path.len, &len) orelse return error.NotFound;
        s.* = .{ .gpa = gpa, .from = .{ .opener = .{ .of = of, .file = file } }, .len = len };
        return s;
    }

    pub fn hold(s: *Source) *Source {
        _ = s.users.fetchAdd(1, .monotonic);
        return s;
    }

    pub fn drop(s: *Source) void {
        if (s.users.fetchSub(1, .acq_rel) != 1) return;
        switch (s.from) {
            .bytes => |b| s.gpa.free(b),
            .disk => |f| f.close(),
            .opener => |o| o.of.close(o.of.ctx, o.file),
        }
        s.gpa.destroy(s);
    }

    /// Fill `out` from byte `at`. The caller has checked the range against `len`.
    fn readAt(s: *const Source, out: []u8, at: u64) Error!void {
        switch (s.from) {
            .bytes => |b| @memcpy(out, b[@intCast(at)..][0..out.len]),
            .disk => |f| {
                const n = f.readAt(out, at) catch return error.ReadFailed;
                if (n != out.len) return error.Changed;
            },
            .opener => |o| if (out.len > 0 and o.of.read(o.of.ctx, o.file, at, out.ptr, out.len) == 0) return error.ReadFailed,
        }
    }
};

pub const Codec = enum { raw, deflate, picture, @"packed" };

/// A slice from its text `AT LEN SIZE CODEC`.
pub const Slice = struct {
    at: u64,
    len: u64,
    size: u64,
    codec: Codec,

    pub const Problem = error{ NoSlice, PastEnd, RawSize, DeflateSize };

    pub fn parse(text: []const u8, file_len: u64) Problem!Slice {
        var words = std.mem.splitScalar(u8, text, ' ');
        var n: [3]u64 = undefined;
        for (&n) |*x| x.* = std.fmt.parseInt(u64, words.next() orelse return error.NoSlice, 10) catch return error.NoSlice;
        const s: Slice = .{ .at = n[0], .len = n[1], .size = n[2], .codec = std.meta.stringToEnum(Codec, words.rest()) orelse return error.NoSlice };
        const end = std.math.add(u64, s.at, s.len) catch return error.PastEnd;
        if (end > file_len) return error.PastEnd;
        if (s.codec == .raw and s.size != s.len) return error.RawSize;
        if (s.codec == .deflate and s.size > max_inflate *| s.len) return error.DeflateSize;
        return s;
    }

    pub fn why(e: Problem) []const u8 {
        return switch (e) {
            error.NoSlice => "not a slice",
            error.PastEnd => "past the end of the file",
            error.RawSize => "the size of a raw slice is its length",
            error.DeflateSize => "more bytes than a deflate slice of this length can hold",
        };
    }

    /// The decoded bytes. Those of a picture are the bytes of its file. `max_bytes` at most.
    pub fn bytes(s: Slice, gpa: Allocator, source: *Source, stop: *const std.atomic.Value(bool)) (Error || error{Stopped})![]u8 {
        const size: u64 = switch (s.codec) {
            .deflate, .@"packed" => s.size,
            .raw, .picture => s.len,
        };
        if (size > max_bytes) return error.OutOfMemory;
        if (s.codec == .@"packed") return s.unpack(gpa, source);
        var r: Reader = undefined;
        try r.init(gpa, s, source);
        defer r.deinit();
        // The size of a deflate slice is what the app says, so take the memory as the bytes come.
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        const step = 1 << 20;
        if (s.codec != .deflate) try out.ensureTotalCapacityPrecise(gpa, @intCast(size));
        while (out.items.len < size) {
            if (stop.load(.monotonic)) return error.Stopped;
            try r.read(try out.addManyAsSlice(gpa, @intCast(@min(step, size - out.items.len))));
        }
        try r.end();
        return out.toOwnedSlice(gpa);
    }

    /// The decoded bytes of a packed slice. Its decoders need the whole slice.
    fn unpack(s: Slice, gpa: Allocator, source: *Source) Error![]u8 {
        if (s.size > max_bytes) return error.OutOfMemory;
        const in = try s.stored(gpa, source);
        defer gpa.free(in);
        const packs = findPacks() orelse return error.NoPacks;
        const out = try gpa.alloc(u8, @intCast(s.size));
        errdefer gpa.free(out);
        try packError(packs.unpack(in.ptr, in.len, out.ptr, out.len));
        return out;
    }
    /// The first byte of the slice in the file, which names the kind of a packed one. 0 for an empty slice.
    pub fn kindOf(s: Slice, source: *Source) Error!u8 {
        var kind = [1]u8{0};
        if (s.len > 0) try source.readAt(&kind, s.at);
        return kind[0];
    }

    /// The bytes of the slice in the file.
    pub fn stored(s: Slice, gpa: Allocator, source: *Source) Error![]u8 {
        if (s.len > max_bytes) return error.OutOfMemory;
        const in = try gpa.alloc(u8, @intCast(s.len));
        errdefer gpa.free(in);
        try source.readAt(in, s.at);
        return in;
    }

    pub fn packError(p: packs_api.Problem) Error!void {
        return switch (p) {
            .ok => {},
            .too_new => error.NewerPack,
            .no_memory => error.OutOfMemory,
            else => error.BadPack,
        };
    }
};

/// The decoded bytes of a slice in order. `end` must follow the last `read`, because it checks that a
/// deflate stream ends there.
pub const Reader = struct {
    gpa: Allocator,
    source: *Source,
    /// The next byte of the file, and the bytes after it that belong to the slice.
    at: u64,
    left: u64,
    failed: ?Error,
    inflate: ?*Inflate,
    /// A packed slice: its decoded bytes from the first `read` on, and how many of them are read.
    slice: Slice,
    unpacked: ?[]u8,
    taken: usize,

    const Inflate = struct {
        owner: *Reader,
        input: std.Io.Reader,
        decoder: flate.Decompress,
        packed_bytes: [read_bytes]u8,
        window: [flate.max_window_len]u8,
    };

    /// In place, because the inflater points into the reader.
    pub fn init(r: *Reader, gpa: Allocator, s: Slice, source: *Source) Allocator.Error!void {
        r.* = .{ .gpa = gpa, .source = source, .at = s.at, .left = s.len, .failed = null, .inflate = null, .slice = s, .unpacked = null, .taken = 0 };
        if (s.codec != .deflate) return;
        const x = try gpa.create(Inflate);
        x.owner = r;
        x.input = .{ .vtable = &.{ .stream = refill }, .buffer = &x.packed_bytes, .seek = 0, .end = 0 };
        x.decoder = .init(&x.input, .raw, &x.window);
        r.inflate = x;
    }

    fn refill(input: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
        const x: *Inflate = @alignCast(@fieldParentPtr("input", input));
        const r = x.owner;
        if (r.left == 0) return error.EndOfStream;
        const dest = limit.slice(try w.writableSliceGreedy(1));
        const n: usize = @intCast(@min(dest.len, r.left));
        r.source.readAt(dest[0..n], r.at) catch |e| {
            r.failed = e;
            return error.ReadFailed;
        };
        r.at += n;
        r.left -= n;
        w.advance(n);
        return n;
    }

    pub fn deinit(r: *Reader) void {
        if (r.inflate) |x| r.gpa.destroy(x);
        if (r.unpacked) |b| r.gpa.free(b);
    }

    /// Fill `out`.
    pub fn read(r: *Reader, out: []u8) Error!void {
        if (r.slice.codec == .@"packed") {
            const all = r.unpacked orelse blk: {
                r.unpacked = try r.slice.unpack(r.gpa, r.source);
                break :blk r.unpacked.?;
            };
            if (out.len > all.len - r.taken) return error.WrongSize;
            @memcpy(out, all[r.taken..][0..out.len]);
            r.taken += out.len;
            return;
        }
        const x = r.inflate orelse {
            if (out.len > r.left) return error.WrongSize;
            try r.source.readAt(out, r.at);
            r.at += out.len;
            r.left -= out.len;
            return;
        };
        const n = x.decoder.reader.readSliceShort(out) catch return r.failed orelse error.BadDeflate;
        if (n != out.len) return error.WrongSize;
    }

    /// All bytes of the slice are read, and nothing follows them.
    pub fn end(r: *Reader) Error!void {
        if (r.slice.codec == .@"packed") return if (r.taken != r.slice.size) error.WrongSize;
        const x = r.inflate orelse return if (r.left > 0) error.WrongSize;
        var more: [1]u8 = undefined;
        const n = x.decoder.reader.readSliceShort(&more) catch return r.failed orelse error.BadDeflate;
        if (n != 0) return error.WrongSize;
        // Bytes after the end of the stream.
        if (r.left > 0 or x.input.bufferedLen() > 0) return error.BadDeflate;
    }
};

// ---------------------------------------------------------------- tests

const testing = std.testing;
const pack = @import("pack");
const fuzz_rounds = @import("options").fuzz_rounds;

test "a path of assets/ is names with slashes" {
    for ([_][]const u8{ "a", "a/b.png", "pics/a b#1.txt", "...", "a..b", "\u{e9}\u{4e2d}/x", ".hidden" }) |p| try testing.expect(isInside(p));
    for ([_][]const u8{ "", "/", "/a", "a/", "a//b", "..", "../a", "a/../b", "a/..", ".", "./a", "a/./b", "a\\b", "..\\a", "c:a", "http://x/a", "a\tb", "a\x00b", "a\nb", "a\xff" }) |p| try testing.expect(!isInside(p));
}

test "the text of a slice" {
    const s = try Slice.parse("4 3 3 raw", 16);
    try testing.expectEqual(Slice{ .at = 4, .len = 3, .size = 3, .codec = .raw }, s);
    _ = try Slice.parse("16 0 0 raw", 16);
    _ = try Slice.parse("0 16 99 picture", 16);
    _ = try Slice.parse("0 2 2064 deflate", 16);
    _ = try Slice.parse("0 16 99 packed", 16);
    try testing.expectError(error.DeflateSize, Slice.parse("0 2 2065 deflate", 16));
    try testing.expectError(error.PastEnd, Slice.parse("14 3 3 raw", 16));
    try testing.expectError(error.PastEnd, Slice.parse("17 0 0 raw", 16));
    try testing.expectError(error.PastEnd, Slice.parse("18446744073709551615 2 2 raw", 16));
    try testing.expectError(error.RawSize, Slice.parse("0 16 15 raw", 16));
    for ([_][]const u8{ "", "0 1 1", "0 1 1 ", "0 1 1 zip", "0 1 1 raw x", "-1 1 1 raw", "a 1 1 raw", "0  1 1 raw", "18446744073709551616 0 0 raw" }) |t| try testing.expectError(error.NoSlice, Slice.parse(t, 16));
}

const never: std.atomic.Value(bool) = .init(false);

// "0123456789ABCDEF" three times.
const packed_digits = @embedFile("testdata/digits.deflate");

pub fn packsOfTest() ?*const packs_api.Api {
    return &@import("packs_export.zig").table;
}

fn decoded(file: []const u8, s: Slice) ![]u8 {
    findPacks = &packsOfTest;
    const source = try Source.ofBytes(testing.allocator, try testing.allocator.dupe(u8, file));
    defer source.drop();
    return s.bytes(testing.allocator, source, &never);
}

test "raw and deflate slices" {
    const digits = "0123456789ABCDEF";
    const part = try decoded(digits, try Slice.parse("4 3 3 raw", 16));
    defer testing.allocator.free(part);
    try testing.expectEqualStrings("456", part);

    const n = packed_digits.len;
    const all = try decoded(packed_digits, .{ .at = 0, .len = n, .size = 48, .codec = .deflate });
    defer testing.allocator.free(all);
    try testing.expectEqualStrings(digits ++ digits ++ digits, all);

    // A wrong size, a cut stream, bytes after the stream, and no stream.
    try testing.expectError(error.WrongSize, decoded(packed_digits, .{ .at = 0, .len = n, .size = 47, .codec = .deflate }));
    try testing.expectError(error.WrongSize, decoded(packed_digits, .{ .at = 0, .len = n, .size = 49, .codec = .deflate }));
    for (0..n) |cut| if (decoded(packed_digits, .{ .at = 0, .len = cut, .size = 48, .codec = .deflate })) |x| {
        testing.allocator.free(x);
        return error.TestCutWasRead;
    } else |_| {};
    try testing.expectError(error.BadDeflate, decoded(packed_digits ++ "x", .{ .at = 0, .len = n + 1, .size = 48, .codec = .deflate }));
    try testing.expectError(error.BadDeflate, decoded(digits, .{ .at = 0, .len = 16, .size = 48, .codec = .deflate }));
}

test "packed slices" {
    const text = "the bytes of a slice, the bytes of a slice, and the bytes of another slice";
    const good = try pack.packBytes(testing.allocator, text);
    defer testing.allocator.free(good);
    const file = try std.mem.concat(testing.allocator, u8, &.{ "ab", good, "cd" });
    defer testing.allocator.free(file);
    const s: Slice = .{ .at = 2, .len = good.len, .size = text.len, .codec = .@"packed" };
    const all = try decoded(file, s);
    defer testing.allocator.free(all);
    try testing.expectEqualStrings(text, all);

    // In parts, as an upload reads it.
    const source = try Source.ofBytes(testing.allocator, try testing.allocator.dupe(u8, file));
    defer source.drop();
    var r: Reader = undefined;
    try r.init(testing.allocator, s, source);
    defer r.deinit();
    var parts: [text.len]u8 = undefined;
    try r.read(parts[0..9]);
    try testing.expectError(error.WrongSize, r.end());
    try r.read(parts[9..]);
    try testing.expectEqualStrings(text, &parts);
    try r.end();
    try testing.expectError(error.WrongSize, r.read(parts[0..1]));

    // Another size, a slice without its head, a kind and a version that no host has.
    for ([_]u64{ text.len - 1, text.len + 1 }) |size| try testing.expectError(error.BadPack, decoded(file, .{ .at = 2, .len = good.len, .size = size, .codec = .@"packed" }));
    for (0..pack.head_bytes) |cut| try testing.expectError(error.BadPack, decoded(file, .{ .at = 2, .len = cut, .size = text.len, .codec = .@"packed" }));
    for (0..2) |i| {
        file[2 + i] ^= 0x80;
        defer file[2 + i] ^= 0x80;
        try testing.expectError(error.NewerPack, decoded(file, s));
    }
    try testing.expectError(error.OutOfMemory, decoded(file, .{ .at = 2, .len = good.len, .size = max_bytes + 1, .codec = .@"packed" }));
}

test "changed deflate streams give an error or the asked size" {
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    var file: [300]u8 = undefined;
    const good = @embedFile("testdata/text.deflate");
    for (0..fuzz_rounds) |_| {
        const len = random.uintAtMost(usize, file.len);
        if (random.boolean()) {
            const from = @min(len, good.len);
            @memcpy(file[0..from], good[0..from]);
            random.bytes(file[from..len]);
            for (0..random.uintAtMost(usize, 4)) |_| if (len > 0) {
                file[random.uintLessThan(usize, len)] = random.int(u8);
            };
        } else random.bytes(file[0..len]);
        const size = random.uintAtMost(u64, @min(max_inflate * len, 5000));
        const out = decoded(file[0..len], .{ .at = 0, .len = len, .size = size, .codec = .deflate }) catch continue;
        defer testing.allocator.free(out);
        try testing.expectEqual(size, out.len);
    }
}

test "a file on the disk that becomes shorter is an error" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [200]u8 = undefined;
    const path = try std.fmt.bufPrint(&buf, ".zig-cache/tmp/{s}/f", .{tmp.sub_path});
    const f = try sys.File.create(path);
    try f.write("0123456789");
    f.close();
    const source = try Source.onDisk(testing.allocator, path);
    defer source.drop();
    const s = try Slice.parse("2 5 5 raw", source.len);
    const part = try s.bytes(testing.allocator, source, &never);
    defer testing.allocator.free(part);
    try testing.expectEqualStrings("23456", part);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "f", .data = "012" });
    try testing.expectError(error.Changed, s.bytes(testing.allocator, source, &never));
    // A folder and a missing file.
    try testing.expectError(error.NotFound, Source.onDisk(testing.allocator, path[0 .. path.len - 2]));
    try testing.expectError(error.NotFound, Source.onDisk(testing.allocator, "no/such/file"));
}
