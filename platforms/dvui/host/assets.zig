//! The app's embedded assets (docs/gpu/DESIGN.md, "Desktop: embedded assets,
//! accessibility"): images and fonts compiled into the app with Roc's file import,
//! handed over by `Desktop.add_assets!` (`Host.call!` kind 48: `text` the name, `body`
//! the bytes). The host copies the bytes once into this table; the view names an
//! asset (`<image src=NAME>`, `<window font_face="FAMILY\tNAME">`) and the walk looks
//! the bytes up here. Nothing is read from the file system: an app ships as one binary.
//!
//! Adding a name again replaces its bytes (a task may add a downloaded picture at run
//! time). The new bytes have another address, so DVUI's texture cache (keyed by the
//! bytes' pointer and length) makes a new texture; the old one goes when no frame uses it.
//! Main thread only (init and tasks run there; the walk too).
const std = @import("std");
const picture = @import("picture.zig");

const gpa = std.heap.c_allocator;

const Entry = struct { bytes: []u8, gen: u32 };

var table: std.StringHashMapUnmanaged(Entry) = .empty;
var next_gen: u32 = 1;

fn oom() noreturn {
    @panic("assets: out of memory");
}

/// Add (or replace) asset `name` with a copy of `bytes`.
pub fn put(name: []const u8, bytes: []const u8) void {
    const copy = gpa.dupe(u8, bytes) catch oom();
    picture.turnBmp(copy);
    const gop = table.getOrPut(gpa, name) catch oom();
    if (gop.found_existing) {
        gpa.free(gop.value_ptr.bytes);
    } else {
        gop.key_ptr.* = gpa.dupe(u8, name) catch oom();
    }
    gop.value_ptr.* = .{ .bytes = copy, .gen = next_gen };
    next_gen +%= 1;
}

/// The bytes of asset `name`, or null when the app did not add it.
pub fn get(name: []const u8) ?[]const u8 {
    const e = table.get(name) orelse return null;
    return e.bytes;
}

/// A number that changes whenever asset `name` is added again (0: not added).
pub fn generation(name: []const u8) u32 {
    const e = table.get(name) orelse return 0;
    return e.gen;
}

pub fn count() usize {
    return table.count();
}

/// Free the table (at exit, for the leak check).
pub fn deinit() void {
    var it = table.iterator();
    while (it.next()) |e| {
        gpa.free(e.key_ptr.*);
        gpa.free(e.value_ptr.bytes);
    }
    table.deinit(gpa);
    table = .empty;
}

test "put, replace, get" {
    defer deinit();
    try std.testing.expect(get("a") == null);
    put("a", "xy");
    try std.testing.expectEqualStrings("xy", get("a").?);
    const g = generation("a");
    put("a", "zzz");
    try std.testing.expectEqualStrings("zzz", get("a").?);
    try std.testing.expect(generation("a") != g);
    try std.testing.expectEqual(@as(usize, 1), count());
}
