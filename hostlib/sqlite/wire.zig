//! The wire of SQLite values between core `Sqlite` and the host (design 0010, mac-services 3.9).
//! All numbers are little-endian.
//!
//! | Item | Bytes |
//! |---|---|
//! | Value | a tag byte (0 null, 1 int, 2 real, 3 text, 4 blob), then 8 bytes for int (`I64`) and real (`F64`), or a 4-byte length and the bytes for text and blob |
//! | Parameters (`body` of kinds 221, 222) | values back to back; their count is the number of values |
//! | Page (`body` of the answer of kinds 222, 223) | the column count (4 bytes), each column name (a 4-byte length and the bytes), then the values row by row |
const std = @import("std");

pub const Tag = enum(u8) { null = 0, int = 1, real = 2, text = 3, blob = 4 };

/// A value that points into the bytes it was read from.
pub const Value = union(Tag) {
    null,
    int: i64,
    real: f64,
    text: []const u8,
    blob: []const u8,
};

pub const DecodeError = error{ BadTag, Truncated, TooLong };

/// Reads values one by one from parameter bytes.
pub const Reader = struct {
    bytes: []const u8,
    at: usize = 0,

    /// The next value, or null at the end.
    pub fn next(r: *Reader) DecodeError!?Value {
        if (r.at == r.bytes.len) return null;
        const tag = std.enums.fromInt(Tag, r.bytes[r.at]) orelse return error.BadTag;
        r.at += 1;
        return switch (tag) {
            .null => .null,
            .int => .{ .int = @bitCast(try r.word()) },
            .real => .{ .real = @bitCast(try r.word()) },
            .text => .{ .text = try r.sized() },
            .blob => .{ .blob = try r.sized() },
        };
    }

    fn word(r: *Reader) DecodeError!u64 {
        if (r.bytes.len - r.at < 8) return error.Truncated;
        defer r.at += 8;
        return std.mem.readInt(u64, r.bytes[r.at..][0..8], .little);
    }

    fn sized(r: *Reader) DecodeError![]const u8 {
        if (r.bytes.len - r.at < 4) return error.Truncated;
        const len = std.mem.readInt(u32, r.bytes[r.at..][0..4], .little);
        r.at += 4;
        if (r.bytes.len - r.at < len) return error.Truncated;
        defer r.at += len;
        return r.bytes[r.at..][0..len];
    }
};

/// Append the wire form of `v` to `out`.
pub fn writeValue(out: *std.ArrayList(u8), gpa: std.mem.Allocator, v: Value) (error{ OutOfMemory, TooLong })!void {
    try out.append(gpa, @backingInt(std.meta.activeTag(v)));
    switch (v) {
        .null => {},
        .int => |n| try writeInt(out, gpa, u64, @bitCast(n)),
        .real => |x| try writeInt(out, gpa, u64, @bitCast(x)),
        .text, .blob => |s| try writeSized(out, gpa, s),
    }
}

/// Append a 4-byte length and `s`.
pub fn writeSized(out: *std.ArrayList(u8), gpa: std.mem.Allocator, s: []const u8) (error{ OutOfMemory, TooLong })!void {
    const len = std.math.cast(u32, s.len) orelse return error.TooLong;
    try writeInt(out, gpa, u32, len);
    try out.appendSlice(gpa, s);
}

pub fn writeInt(out: *std.ArrayList(u8), gpa: std.mem.Allocator, comptime T: type, n: T) error{OutOfMemory}!void {
    var buf: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &buf, n, .little);
    try out.appendSlice(gpa, &buf);
}

/// A decoded page (tests and tools; core decodes pages in Roc). Slices point into `bytes`.
pub const Page = struct {
    names: []const []const u8,
    /// Row by row: `values[row * names.len + column]`.
    values: []const Value,

    pub fn rows(p: Page) usize {
        return if (p.names.len == 0) 0 else p.values.len / p.names.len;
    }

    pub fn at(p: Page, row: usize, column: usize) Value {
        return p.values[row * p.names.len + column];
    }

    pub fn deinit(p: Page, gpa: std.mem.Allocator) void {
        gpa.free(p.names);
        gpa.free(p.values);
    }
};

pub fn decodePage(gpa: std.mem.Allocator, bytes: []const u8) (DecodeError || error{OutOfMemory})!Page {
    if (bytes.len < 4) return error.Truncated;
    const count = std.mem.readInt(u32, bytes[0..4], .little);
    var r: Reader = .{ .bytes = bytes, .at = 4 };
    const names = try gpa.alloc([]const u8, count);
    errdefer gpa.free(names);
    for (names) |*n| n.* = try r.sized();
    var values: std.ArrayList(Value) = .empty;
    errdefer values.deinit(gpa);
    while (try r.next()) |v| try values.append(gpa, v);
    if (count == 0 and values.items.len > 0 or count > 0 and values.items.len % count != 0) return error.Truncated;
    return .{ .names = names, .values = try values.toOwnedSlice(gpa) };
}

test "every value type round trips, with the Int64 limits and an empty blob" {
    const gpa = std.testing.allocator;
    const values = [_]Value{
        .null,
        .{ .int = std.math.minInt(i64) },
        .{ .int = std.math.maxInt(i64) },
        .{ .real = -0.5 },
        .{ .text = "héllo" },
        .{ .text = "" },
        .{ .blob = &.{ 0, 255 } },
        .{ .blob = "" },
    };
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    for (values) |v| try writeValue(&out, gpa, v);
    var r: Reader = .{ .bytes = out.items };
    for (values) |want| {
        const got = (try r.next()).?;
        try std.testing.expectEqualDeep(want, got);
    }
    try std.testing.expectEqual(null, try r.next());
}

test "a bad tag or a cut value is an error" {
    var bad: Reader = .{ .bytes = &.{9} };
    try std.testing.expectError(error.BadTag, bad.next());
    var short_int: Reader = .{ .bytes = &.{ 1, 0, 0 } };
    try std.testing.expectError(error.Truncated, short_int.next());
    var short_text: Reader = .{ .bytes = &.{ 3, 5, 0, 0, 0, 'a' } };
    try std.testing.expectError(error.Truncated, short_text.next());
}
