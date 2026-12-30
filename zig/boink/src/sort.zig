//! The sorts of boink. `std.mem.sort` adds 15 to 30 KB of code for each `lessThan`, so boink does not call it.
//! For another order call `std.sort.heap`, or `std.sort.insertion` for a short list whose equal entries must keep
//! their order. `texts` is not stable, and nobody can see that: equal texts are the same.

const std = @import("std");

pub fn texts(list: [][]const u8) void {
    std.sort.heap([]const u8, list, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
}

/// `list` by the text of its field `name`. Only for a list where no two of these texts are the same, such as the
/// entries of a directory.
pub fn unique(comptime T: type, comptime name: []const u8, list: []T) void {
    std.sort.heap(T, list, {}, struct {
        fn lessThan(_: void, x: T, y: T) bool {
            return std.mem.lessThan(u8, @field(x, name), @field(y, name));
        }
    }.lessThan);
}

test "unique: the records move with their texts" {
    const File = struct { path: []const u8, n: u8 };
    var list = [_]File{ .{ .path = "c", .n = 3 }, .{ .path = "a", .n = 1 }, .{ .path = "b", .n = 2 } };
    unique(File, "path", &list);
    for (list, 1..) |f, n| try std.testing.expectEqual(n, f.n);
}

test "texts: by their bytes, a start before the whole" {
    var list = [_][]const u8{ "b/a", "b", "é", "", "a", "B", "b", "b.c" };
    texts(&list);
    for ([_][]const u8{ "", "B", "a", "b", "b", "b.c", "b/a", "é" }, list) |want, got| try std.testing.expectEqualStrings(want, got);
}
