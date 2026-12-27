//! The bind group and texture view cache of the frame list replay (docs/design/perf/bindgroup-cache.md).
//! No GPU library here: `gpu.zig` gives the object types and their release functions. One thread
//! uses a cache (the GPU thread), so it has no lock.
const std = @import("std");

/// The most bind groups and views that a cache keeps.
pub const max_groups = 1024;
pub const max_views = 256;

/// The bytes of the key before the bindings: the pipeline id.
const head_len = 4;
/// The bytes of one binding in the key: id, generation, offset, size.
pub const binding_len = 24;

pub fn Cache(comptime Group: type, comptime View: type) type {
    return struct {
        const Self = @This();

        pub const GroupEntry = struct { group: Group, used: u64, born: u64 };
        const ViewEntry = struct { view: View, used: u64 };

        gpa: std.mem.Allocator,
        /// Key (owned): see `begin` and `add`.
        groups: std.StringArrayHashMapUnmanaged(GroupEntry) = .empty,
        /// Key: id << 32 | generation.
        views: std.AutoArrayHashMapUnmanaged(u64, ViewEntry) = .empty,
        /// The key of the next lookup; its capacity stays, so a hit does not allocate.
        key: std.ArrayList(u8) = .empty,
        /// The serial of the list that is encoded now (`nextList`).
        serial: u64 = 0,
        release_group: *const fn (Group) void,
        release_view: *const fn (View) void,

        pub fn init(gpa: std.mem.Allocator, release_group: *const fn (Group) void, release_view: *const fn (View) void) Self {
            return .{ .gpa = gpa, .release_group = release_group, .release_view = release_view };
        }

        pub fn deinit(c: *Self) void {
            c.clear();
            c.groups.deinit(c.gpa);
            c.views.deinit(c.gpa);
            c.key.deinit(c.gpa);
        }

        /// A new list starts: the serial of what it makes and uses.
        pub fn nextList(c: *Self) u64 {
            c.serial += 1;
            return c.serial;
        }

        /// Start the key of a bind group of the pipeline `pipeline`.
        pub fn begin(c: *Self, pipeline: u32) error{OutOfMemory}!void {
            c.key.clearRetainingCapacity();
            try c.put(u32, pipeline);
        }

        /// One binding, in the order of the kernel layout. `gen`: 0 for a buffer or a texture.
        pub fn add(c: *Self, id: u32, gen: u32, offset: u64, size: u64) error{OutOfMemory}!void {
            try c.put(u32, id);
            try c.put(u32, gen);
            try c.put(u64, offset);
            try c.put(u64, size);
        }

        fn put(c: *Self, comptime T: type, v: T) error{OutOfMemory}!void {
            var b: [@sizeOf(T)]u8 = undefined;
            std.mem.writeInt(T, &b, v, .little);
            try c.key.appendSlice(c.gpa, &b);
        }

        /// The bind group of the key that `begin` and `add` made, else null.
        pub fn lookup(c: *Self) ?Group {
            const e = c.groups.getPtr(c.key.items) orelse return null;
            e.used = c.serial;
            return e.group;
        }

        /// Keep `group` under the key that `begin` and `add` made. False when it is not kept (out
        /// of memory): the caller releases it after its use.
        pub fn insert(c: *Self, group: Group) bool {
            if (c.groups.count() >= max_groups) c.dropOldestGroup();
            c.groups.ensureUnusedCapacity(c.gpa, 1) catch return false;
            const k = c.gpa.dupe(u8, c.key.items) catch return false;
            c.groups.putAssumeCapacityNoClobber(k, .{ .group = group, .used = c.serial, .born = c.serial });
            return true;
        }

        fn dropOldestGroup(c: *Self) void {
            if (c.groups.count() == 0) return;
            var oldest: usize = 0;
            for (c.groups.values(), 0..) |e, i| if (e.used < c.groups.values()[oldest].used) {
                oldest = i;
            };
            c.dropGroupAt(oldest);
        }

        fn dropGroupAt(c: *Self, i: usize) void {
            const k = c.groups.keys()[i];
            const e = c.groups.values()[i];
            c.groups.swapRemoveAt(i);
            c.release_group(e.group);
            c.gpa.free(k);
        }

        /// The view of a texture (`id`, `gen`), else null.
        pub fn view(c: *Self, id: u32, gen: u32) ?View {
            const e = c.views.getPtr(viewKey(id, gen)) orelse return null;
            e.used = c.serial;
            return e.view;
        }

        /// Keep a view. False when it is not kept: the caller releases it after its use.
        pub fn putView(c: *Self, id: u32, gen: u32, v: View) bool {
            if (c.views.count() >= max_views) {
                var oldest: usize = 0;
                for (c.views.values(), 0..) |e, i| if (e.used < c.views.values()[oldest].used) {
                    oldest = i;
                };
                const e = c.views.values()[oldest];
                c.views.swapRemoveAt(oldest);
                c.release_view(e.view);
            }
            c.views.putNoClobber(c.gpa, viewKey(id, gen), .{ .view = v, .used = c.serial }) catch return false;
            return true;
        }

        fn viewKey(id: u32, gen: u32) u64 {
            return @as(u64, id) << 32 | gen;
        }

        /// Remove every bind group that names `id` (as its pipeline or a resource) and the views
        /// of `id`: the handle is freed, or its object is made again.
        pub fn evictId(c: *Self, id: u32) void {
            var i: usize = c.groups.count();
            while (i > 0) {
                i -= 1;
                if (names(c.groups.keys()[i], id)) c.dropGroupAt(i);
            }
            i = c.views.count();
            while (i > 0) {
                i -= 1;
                if (c.views.keys()[i] >> 32 == id) {
                    const e = c.views.values()[i];
                    c.views.swapRemoveAt(i);
                    c.release_view(e.view);
                }
            }
        }

        fn names(key: []const u8, id: u32) bool {
            if (std.mem.readInt(u32, key[0..4], .little) == id) return true;
            var at: usize = head_len;
            while (at + binding_len <= key.len) : (at += binding_len) {
                if (std.mem.readInt(u32, key[at..][0..4], .little) == id) return true;
            }
            return false;
        }

        /// Remove the bind groups that the list `serial` made: the list failed, so they may be
        /// error objects.
        pub fn evictBorn(c: *Self, serial: u64) void {
            var i: usize = c.groups.count();
            while (i > 0) {
                i -= 1;
                if (c.groups.values()[i].born == serial) c.dropGroupAt(i);
            }
        }

        /// Remove all (the device is lost or goes).
        pub fn clear(c: *Self) void {
            while (c.groups.count() > 0) c.dropGroupAt(c.groups.count() - 1);
            for (c.views.values()) |e| c.release_view(e.view);
            c.views.clearRetainingCapacity();
        }
    };
}

// ------------------------------------------------------------------ tests (no GPU)

const testing = std.testing;

var released_groups: u32 = 0;
var released_views: u32 = 0;

fn relGroup(_: u32) void {
    released_groups += 1;
}
fn relView(_: u32) void {
    released_views += 1;
}

const TestCache = Cache(u32, u32);

/// A dispatch of pipeline 7 on buffer `buf` at `offset`, as the replay asks for it: a hit, or a
/// new group (`made` counts them).
fn bind(c: *TestCache, buf: u32, gen: u32, offset: u64, made: *u32) !u32 {
    try c.begin(7);
    try c.add(buf, gen, offset, 64);
    try c.add(3, 0, 0, 16);
    if (c.lookup()) |g| return g;
    made.* += 1;
    const g = 100 + made.*;
    try testing.expect(c.insert(g));
    return g;
}

test "the same key twice: one bind group; another offset, id or generation: another" {
    released_groups = 0;
    var c = TestCache.init(testing.allocator, relGroup, relView);
    defer c.deinit();
    var made: u32 = 0;
    _ = c.nextList();
    const a = try bind(&c, 5, 0, 0, &made);
    try testing.expectEqual(a, try bind(&c, 5, 0, 0, &made));
    try testing.expectEqual(@as(u32, 1), made);
    // A second list with the same records makes nothing.
    _ = c.nextList();
    try testing.expectEqual(a, try bind(&c, 5, 0, 0, &made));
    try testing.expectEqual(@as(u32, 1), made);
    _ = try bind(&c, 5, 0, 256, &made);
    _ = try bind(&c, 6, 0, 0, &made);
    _ = try bind(&c, 5, 1, 0, &made);
    try testing.expectEqual(@as(u32, 4), made);
    try testing.expectEqual(@as(u32, 0), released_groups);
}

test "a freed id leaves the cache: as a resource, as the pipeline, with its views" {
    released_groups = 0;
    released_views = 0;
    var c = TestCache.init(testing.allocator, relGroup, relView);
    defer c.deinit();
    var made: u32 = 0;
    _ = c.nextList();
    _ = try bind(&c, 5, 0, 0, &made);
    _ = try bind(&c, 6, 0, 0, &made);
    try testing.expect(c.putView(5, 0, 50));
    try testing.expect(c.putView(6, 0, 60));
    c.evictId(5);
    try testing.expectEqual(@as(u32, 1), released_groups);
    try testing.expectEqual(@as(u32, 1), released_views);
    try testing.expect(c.view(5, 0) == null);
    try testing.expectEqual(@as(?u32, 60), c.view(6, 0));
    // Buffer 3 is in both keys; 6's group goes with it.
    c.evictId(3);
    try testing.expectEqual(@as(u32, 2), released_groups);
    try testing.expectEqual(@as(usize, 0), c.groups.count());
    _ = try bind(&c, 6, 0, 0, &made);
    c.evictId(7);
    try testing.expectEqual(@as(usize, 0), c.groups.count());
    // An id that a key holds only as a part of another number does not match.
    _ = try bind(&c, 6, 0, 0x7_0000_0000, &made);
    c.evictId(0);
    try testing.expectEqual(@as(usize, 1), c.groups.count());
}

test "a failed list drops what it made, not what it used" {
    released_groups = 0;
    var c = TestCache.init(testing.allocator, relGroup, relView);
    defer c.deinit();
    var made: u32 = 0;
    _ = c.nextList();
    _ = try bind(&c, 5, 0, 0, &made);
    const bad = c.nextList();
    _ = try bind(&c, 5, 0, 0, &made);
    _ = try bind(&c, 6, 0, 0, &made);
    c.evictBorn(bad);
    try testing.expectEqual(@as(u32, 1), released_groups);
    try testing.expectEqual(@as(usize, 1), c.groups.count());
}

test "the bound: the group used least recently goes" {
    released_groups = 0;
    var c = TestCache.init(testing.allocator, relGroup, relView);
    defer c.deinit();
    var made: u32 = 0;
    for (0..max_groups) |i| {
        _ = c.nextList();
        _ = try bind(&c, @intCast(1000 + i), 0, 0, &made);
    }
    // The first one is used again: the second one is now the oldest.
    _ = c.nextList();
    _ = try bind(&c, 1000, 0, 0, &made);
    _ = try bind(&c, 9, 0, 0, &made);
    try testing.expectEqual(@as(usize, max_groups), c.groups.count());
    try testing.expectEqual(@as(u32, 1), released_groups);
    const before = made;
    _ = try bind(&c, 1000, 0, 0, &made);
    try testing.expectEqual(before, made);
    _ = try bind(&c, 1001, 0, 0, &made);
    try testing.expectEqual(before + 1, made);
}

test "clear releases everything once" {
    released_groups = 0;
    released_views = 0;
    var c = TestCache.init(testing.allocator, relGroup, relView);
    var made: u32 = 0;
    _ = c.nextList();
    _ = try bind(&c, 5, 0, 0, &made);
    try testing.expect(c.putView(5, 0, 1));
    c.deinit();
    try testing.expectEqual(@as(u32, 1), released_groups);
    try testing.expectEqual(@as(u32, 1), released_views);
}
