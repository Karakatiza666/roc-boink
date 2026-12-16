//! ST9: the local store as another process left it (the Swift host observes the defaults
//! suite and gives the engine its whole `boink.storage` dictionary). The dictionary crosses
//! the C boundary as one packed buffer: for each entry a u32 key length, the key, a u32 value
//! length and the value (native endian, UTF-8). `unpack` reads it; `root.zig`
//! (`boink_engine_storage_adopt`) hands the entries to the store's `adopt`, which makes the
//! local area equal to them with no write back and names the keys whose value differs, so a
//! process's own writes (the dictionary equals its store) change no key and fire nothing.

const std = @import("std");

pub const Error = error{ Truncated, OutOfMemory };

/// The entries of `blob`: `keys` and `values` get slices into it.
pub fn unpack(gpa: std.mem.Allocator, blob: []const u8, keys: *std.ArrayList([]const u8), values: *std.ArrayList([]const u8)) Error!void {
    var at: usize = 0;
    while (at < blob.len) {
        const k = try field(blob, &at);
        const v = try field(blob, &at);
        try keys.append(gpa, k);
        try values.append(gpa, v);
    }
}

fn field(blob: []const u8, at: *usize) Error![]const u8 {
    if (blob.len - at.* < 4) return error.Truncated;
    const n = std.mem.readInt(u32, blob[at.*..][0..4], .little);
    at.* += 4;
    if (blob.len - at.* < n) return error.Truncated;
    const s = blob[at.*..][0..n];
    at.* += n;
    return s;
}

/// Pack entries as `unpack` reads them (the Swift host's `packStorage` writes the same; here
/// for the test).
pub fn pack(gpa: std.mem.Allocator, out: *std.ArrayList(u8), key: []const u8, value: []const u8) error{OutOfMemory}!void {
    for ([_][]const u8{ key, value }) |s| {
        var len: [4]u8 = undefined;
        std.mem.writeInt(u32, &len, @intCast(s.len), .little);
        try out.appendSlice(gpa, &len);
        try out.appendSlice(gpa, s);
    }
}

test "unpack: the entries, an empty buffer, a truncated one" {
    const gpa = std.testing.allocator;
    var blob: std.ArrayList(u8) = .empty;
    defer blob.deinit(gpa);
    try pack(gpa, &blob, "a", "1");
    try pack(gpa, &blob, "key\nwith\tcontrols", "");
    try pack(gpa, &blob, "", "v");
    var keys: std.ArrayList([]const u8) = .empty;
    defer keys.deinit(gpa);
    var values: std.ArrayList([]const u8) = .empty;
    defer values.deinit(gpa);
    try unpack(gpa, blob.items, &keys, &values);
    try std.testing.expectEqual(@as(usize, 3), keys.items.len);
    try std.testing.expectEqualStrings("a", keys.items[0]);
    try std.testing.expectEqualStrings("1", values.items[0]);
    try std.testing.expectEqualStrings("key\nwith\tcontrols", keys.items[1]);
    try std.testing.expectEqualStrings("", values.items[1]);
    try std.testing.expectEqualStrings("", keys.items[2]);
    try std.testing.expectEqualStrings("v", values.items[2]);
    var none_k: std.ArrayList([]const u8) = .empty;
    var none_v: std.ArrayList([]const u8) = .empty;
    try unpack(gpa, "", &none_k, &none_v);
    try std.testing.expectEqual(@as(usize, 0), none_k.items.len);
    for ([_]usize{ 1, 3, 4, 5, blob.items.len - 1 }) |cut| {
        var k2: std.ArrayList([]const u8) = .empty;
        defer k2.deinit(gpa);
        var v2: std.ArrayList([]const u8) = .empty;
        defer v2.deinit(gpa);
        try std.testing.expectError(error.Truncated, unpack(gpa, blob.items[0..cut], &k2, &v2));
    }
}
