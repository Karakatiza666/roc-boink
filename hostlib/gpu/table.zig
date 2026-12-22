//! The GPU handle table of a native host (docs/design/gpu-worker-design.md 6.3): one id space
//! for every handle kind, the owner of each handle, the pipeline cache, and the wire forms of the
//! kinds 120 to 131 (6.5, as `platforms/web/www/gpu.js` reads them). No GPU library here: `gpu.zig`
//! keeps the objects in `Table(Obj)` and releases them through `Release`. One thread uses a table
//! (the GPU thread), so it has no lock.
const std = @import("std");

pub const Kind = enum(u8) { buffer, texture, sampler, surface, pipeline };

/// Who frees a handle (6.3). `task`: the end of the task scope `scope`. `surface`: the end of the
/// surface with this id. `app`: `free!` or the device.
pub const Owner = union(enum) {
    task: u64,
    app,
    surface: u32,
};

/// The owner on the wire: "task", "app" or "surface ID" (gpu.js `owner_text`). Another text is
/// `app`, as on the web; "surface" with a bad id is an error.
pub fn parseOwner(text: []const u8, scope: u64) error{BadOwner}!Owner {
    if (std.mem.eql(u8, text, "task")) return .{ .task = scope };
    if (std.mem.startsWith(u8, text, "surface ")) {
        const id = std.fmt.parseInt(u32, text["surface ".len..], 10) catch return error.BadOwner;
        return .{ .surface = id };
    }
    return .app;
}

/// One binding of a kernel layout (kind 121 `body`).
pub const Access = enum { read, read_write, surface };
pub const Binding = struct { slot: u32, access: Access, stride: u32 };

/// Kind 121 `body`: "ENTRY\nWORKGROUP\n" then "SLOT ACCESS STRIDE\n" per binding (ACCESS r, rw or s).
pub const Layout = struct {
    entry: []const u8,
    workgroup: u32,
    bindings: []Binding,

    pub fn deinit(l: *Layout, gpa: std.mem.Allocator) void {
        gpa.free(l.bindings);
    }
};

pub fn parseLayout(gpa: std.mem.Allocator, body: []const u8) error{ BadLayout, OutOfMemory }!Layout {
    var lines = std.mem.splitScalar(u8, body, '\n');
    const entry = lines.next() orelse return error.BadLayout;
    if (entry.len == 0) return error.BadLayout;
    const wg_text = lines.next() orelse return error.BadLayout;
    const wg = std.fmt.parseInt(u32, wg_text, 10) catch return error.BadLayout;
    var list: std.ArrayList(Binding) = .empty;
    errdefer list.deinit(gpa);
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        var parts = std.mem.splitScalar(u8, line, ' ');
        const slot = std.fmt.parseInt(u32, parts.next() orelse return error.BadLayout, 10) catch return error.BadLayout;
        const acc_text = parts.next() orelse return error.BadLayout;
        const access: Access = if (std.mem.eql(u8, acc_text, "r")) .read else if (std.mem.eql(u8, acc_text, "rw")) .read_write else if (std.mem.eql(u8, acc_text, "s")) .surface else return error.BadLayout;
        const stride = std.fmt.parseInt(u32, parts.next() orelse return error.BadLayout, 10) catch return error.BadLayout;
        try list.append(gpa, .{ .slot = slot, .access = access, .stride = stride });
    }
    return .{ .entry = entry, .workgroup = if (wg == 0) 1 else wg, .bindings = try list.toOwnedSlice(gpa) };
}

/// Kind 125 `text`: "ID,ID,...\tX[ Y Z]": the invocations in each dimension (a missing one is 1).
pub const Dispatch = struct {
    ids: []u32,
    items: u32,
    y: u32 = 1,
    z: u32 = 1,

    pub fn deinit(d: *Dispatch, gpa: std.mem.Allocator) void {
        gpa.free(d.ids);
    }
};

pub fn parseDispatch(gpa: std.mem.Allocator, text: []const u8) error{ BadDispatch, OutOfMemory }!Dispatch {
    const tab = std.mem.indexOfScalar(u8, text, '\t') orelse return error.BadDispatch;
    var dims = [3]u32{ 0, 1, 1 };
    var n: usize = 0;
    var parts = std.mem.splitScalar(u8, text[tab + 1 ..], ' ');
    while (parts.next()) |p| : (n += 1) {
        if (n == 3) return error.BadDispatch;
        dims[n] = std.fmt.parseInt(u32, p, 10) catch return error.BadDispatch;
    }
    var list: std.ArrayList(u32) = .empty;
    errdefer list.deinit(gpa);
    if (tab > 0) {
        var it = std.mem.splitScalar(u8, text[0..tab], ',');
        while (it.next()) |p| try list.append(gpa, std.fmt.parseInt(u32, p, 10) catch return error.BadDispatch);
    }
    return .{ .ids = try list.toOwnedSlice(gpa), .items = dims[0], .y = dims[1], .z = dims[2] };
}

/// Workgroups for `items` invocations of `workgroup` each.
pub fn workgroups(items: u32, workgroup: u32) u32 {
    const wg = @max(workgroup, 1);
    return items / wg + @intFromBool(items % wg != 0);
}

/// Two numbers split by a tab (kind 126 "OFFSET\tLEN", kind 129 "W\tH").
pub fn parsePair(text: []const u8) ?[2]u64 {
    const tab = std.mem.indexOfScalar(u8, text, '\t') orelse return null;
    const a = std.fmt.parseInt(u64, text[0..tab], 10) catch return null;
    const b = std.fmt.parseInt(u64, text[tab + 1 ..], 10) catch return null;
    return .{ a, b };
}

/// Kind 123 `text`: "USAGE\tOWNER". Kind 131 `text`: "FORMAT\tUSAGE\tMIPS\tOWNER".
pub fn field(text: []const u8, n: usize) []const u8 {
    var it = std.mem.splitScalar(u8, text, '\t');
    var i: usize = 0;
    while (it.next()) |p| : (i += 1) if (i == n) return p;
    return "";
}

/// Round up to a multiple of 4 (buffer sizes and copies), at least 4.
pub fn pad4(n: u64) u64 {
    return @max(4, (n + 3) & ~@as(u64, 3));
}

/// The pipeline cache key: the layout (entry, workgroup, bindings) and the source. Two entries of
/// one source, or one entry with another binding list, are other pipelines.
pub fn pipelineKey(gpa: std.mem.Allocator, source: []const u8, layout_body: []const u8) ![]u8 {
    return std.mem.concat(gpa, u8, &.{ layout_body, "\x00", source });
}

/// The handles of one device. `Obj` is the host's object; `release` frees it (called once per
/// handle, by `remove` and the owner sweeps only).
pub fn Table(comptime Obj: type) type {
    return struct {
        const Self = @This();

        pub const Entry = struct {
            kind: Kind,
            owner: Owner,
            obj: Obj,
            /// The pipeline cache key (owned), for a pipeline.
            key: []u8 = &.{},
        };

        gpa: std.mem.Allocator,
        map: std.AutoArrayHashMapUnmanaged(u32, Entry) = .empty,
        cache: std.StringHashMapUnmanaged(u32) = .empty,
        /// Ids are never used again, so a stale handle stays stale (answer 9).
        next: u32 = 1,
        release: *const fn (ctx: ?*anyopaque, kind: Kind, obj: *Obj) void,
        ctx: ?*anyopaque = null,

        pub fn init(gpa: std.mem.Allocator, release: *const fn (ctx: ?*anyopaque, kind: Kind, obj: *Obj) void, ctx: ?*anyopaque) Self {
            return .{ .gpa = gpa, .release = release, .ctx = ctx };
        }

        /// Releases every handle (the device goes).
        pub fn deinit(t: *Self) void {
            while (t.map.count() > 0) _ = t.free(t.map.keys()[t.map.count() - 1]);
            t.map.deinit(t.gpa);
            t.cache.deinit(t.gpa);
        }

        pub fn add(t: *Self, kind: Kind, owner: Owner, obj: Obj) error{ OutOfMemory, TooMany }!u32 {
            if (t.next == std.math.maxInt(u32)) return error.TooMany;
            const id = t.next;
            try t.map.put(t.gpa, id, .{ .kind = kind, .owner = owner, .obj = obj });
            t.next += 1;
            return id;
        }

        /// The entry of `id` when it is of `kind`; null for a stale or wrong handle.
        pub fn get(t: *Self, id: u64, kind: Kind) ?*Entry {
            if (id > std.math.maxInt(u32)) return null;
            const e = t.map.getPtr(@intCast(id)) orelse return null;
            return if (e.kind == kind) e else null;
        }

        pub fn getAny(t: *Self, id: u64) ?*Entry {
            if (id > std.math.maxInt(u32)) return null;
            return t.map.getPtr(@intCast(id));
        }

        /// A cached pipeline id for `key`.
        pub fn cached(t: *Self, key: []const u8) ?u32 {
            return t.cache.get(key);
        }

        /// Add a pipeline under `key` (taken: owned by the table from here, also on error).
        pub fn addPipeline(t: *Self, key: []u8, obj: Obj) error{ OutOfMemory, TooMany }!u32 {
            errdefer t.gpa.free(key);
            try t.cache.ensureUnusedCapacity(t.gpa, 1);
            const id = try t.add(.pipeline, .app, obj);
            t.map.getPtr(id).?.key = key;
            t.cache.putAssumeCapacity(key, id);
            return id;
        }

        /// Free one handle: false when it is stale. A surface frees what it owns first.
        pub fn free(t: *Self, id: u64) bool {
            if (id > std.math.maxInt(u32)) return false;
            var kv = t.map.fetchSwapRemove(@intCast(id)) orelse return false;
            if (kv.value.kind == .surface) _ = t.sweep(.{ .surface = kv.key });
            if (kv.value.key.len > 0) {
                _ = t.cache.remove(kv.value.key);
                t.gpa.free(kv.value.key);
            }
            t.release(t.ctx, kv.value.kind, &kv.value.obj);
            return true;
        }

        /// Free every handle with this owner (the end of a task scope, the end of a surface).
        /// `app` handles are never swept. The number freed.
        pub fn sweep(t: *Self, owner: Owner) usize {
            if (owner == .app) return 0;
            var n: usize = 0;
            var i: usize = t.map.count();
            while (i > 0) {
                i -= 1;
                if (i >= t.map.count()) continue;
                const e = t.map.values()[i];
                if (std.meta.eql(e.owner, owner)) {
                    if (t.free(t.map.keys()[i])) n += 1;
                }
            }
            return n;
        }

        pub fn count(t: *const Self) usize {
            return t.map.count();
        }
    };
}

// ------------------------------------------------------------------ tests

const testing = std.testing;

const Probe = struct {
    released: std.ArrayList(u32) = .empty,

    fn release(ctx: ?*anyopaque, _: Kind, obj: *u32) void {
        const p: *Probe = @ptrCast(@alignCast(ctx.?));
        p.released.append(testing.allocator, obj.*) catch unreachable;
    }
};

test "a handle is released once; a second free is stale" {
    var p: Probe = .{};
    defer p.released.deinit(testing.allocator);
    var t = Table(u32).init(testing.allocator, Probe.release, &p);
    defer t.deinit();
    const id = try t.add(.buffer, .app, 77);
    try testing.expect(t.get(id, .buffer) != null);
    try testing.expect(t.get(id, .texture) == null);
    try testing.expect(t.free(id));
    try testing.expect(!t.free(id));
    try testing.expectEqualSlices(u32, &.{77}, p.released.items);
    try testing.expect(t.get(id, .buffer) == null);
    // Ids are not used again.
    const id2 = try t.add(.buffer, .app, 78);
    try testing.expect(id2 != id);
}

test "a task scope frees only its own task handles" {
    var p: Probe = .{};
    defer p.released.deinit(testing.allocator);
    var t = Table(u32).init(testing.allocator, Probe.release, &p);
    defer t.deinit();
    const a = try t.add(.buffer, .{ .task = 1 }, 1);
    const b = try t.add(.buffer, .{ .task = 2 }, 2);
    const c = try t.add(.buffer, .app, 3);
    const d = try t.add(.texture, .{ .task = 1 }, 4);
    try testing.expectEqual(@as(usize, 2), t.sweep(.{ .task = 1 }));
    try testing.expect(t.getAny(a) == null and t.getAny(d) == null);
    try testing.expect(t.getAny(b) != null and t.getAny(c) != null);
    try testing.expectEqual(@as(usize, 0), t.sweep(.app));
    try testing.expect(t.getAny(c) != null);
    try testing.expectEqual(@as(usize, 2), p.released.items.len);
}

test "a surface frees what it owns, once" {
    var p: Probe = .{};
    defer p.released.deinit(testing.allocator);
    var t = Table(u32).init(testing.allocator, Probe.release, &p);
    defer t.deinit();
    const s = try t.add(.surface, .app, 10);
    const o1 = try t.add(.buffer, .{ .surface = s }, 11);
    const o2 = try t.add(.buffer, .{ .surface = s }, 12);
    const keep = try t.add(.buffer, .app, 13);
    try testing.expect(t.free(s));
    try testing.expect(t.getAny(o1) == null and t.getAny(o2) == null);
    try testing.expect(t.getAny(keep) != null);
    try testing.expectEqual(@as(usize, 3), p.released.items.len);
    try testing.expect(!t.free(o1));
}

test "the pipeline cache keys on the layout and the source" {
    var p: Probe = .{};
    defer p.released.deinit(testing.allocator);
    const gpa = testing.allocator;
    var t = Table(u32).init(gpa, Probe.release, &p);
    defer t.deinit();
    const src = "@compute @workgroup_size(64) fn a() {} @compute @workgroup_size(64) fn b() {}";
    const ka = try pipelineKey(gpa, src, "a\n64\n0 rw 4\n");
    const pa = try t.addPipeline(ka, 1);
    const kb = try pipelineKey(gpa, src, "b\n64\n0 rw 4\n");
    defer gpa.free(kb);
    try testing.expect(t.cached(kb) == null);
    const kb2 = try pipelineKey(gpa, src, "b\n64\n0 rw 4\n");
    const pb = try t.addPipeline(kb2, 2);
    try testing.expect(pa != pb);
    const again = try pipelineKey(gpa, src, "a\n64\n0 rw 4\n");
    defer gpa.free(again);
    try testing.expectEqual(@as(?u32, pa), t.cached(again));
    const other_src = try pipelineKey(gpa, "fn a() {}", "a\n64\n0 rw 4\n");
    defer gpa.free(other_src);
    try testing.expect(t.cached(other_src) == null);
    // A freed pipeline leaves the cache.
    try testing.expect(t.free(pa));
    try testing.expect(t.cached(again) == null);
}

test "wire forms" {
    const gpa = testing.allocator;
    try testing.expectEqual(Owner{ .task = 9 }, try parseOwner("task", 9));
    try testing.expectEqual(Owner.app, try parseOwner("app", 9));
    try testing.expectEqual(Owner.app, try parseOwner("", 9));
    try testing.expectEqual(Owner{ .surface = 4 }, try parseOwner("surface 4", 9));
    try testing.expectError(error.BadOwner, parseOwner("surface x", 9));

    var l = try parseLayout(gpa, "main\n64\n0 r 4\n1 s 0\n");
    defer l.deinit(gpa);
    try testing.expectEqualStrings("main", l.entry);
    try testing.expectEqual(@as(u32, 64), l.workgroup);
    try testing.expectEqual(@as(usize, 2), l.bindings.len);
    try testing.expectEqual(Access.surface, l.bindings[1].access);
    try testing.expectError(error.BadLayout, parseLayout(gpa, "main\nx\n"));
    try testing.expectError(error.BadLayout, parseLayout(gpa, "main\n64\n0 q 4\n"));

    var d = try parseDispatch(gpa, "3,4,5\t1000");
    defer d.deinit(gpa);
    try testing.expectEqualSlices(u32, &.{ 3, 4, 5 }, d.ids);
    try testing.expectEqual(@as(u32, 1000), d.items);
    var e = try parseDispatch(gpa, "\t7");
    defer e.deinit(gpa);
    try testing.expectEqual(@as(usize, 0), e.ids.len);
    try testing.expectError(error.BadDispatch, parseDispatch(gpa, "1,2"));
    var grid = try parseDispatch(gpa, "3\t3840 2160 1");
    defer grid.deinit(gpa);
    try testing.expectEqual(@as(u32, 3840), grid.items);
    try testing.expectEqual(@as(u32, 2160), grid.y);
    try testing.expectEqual(@as(u32, 1), grid.z);
    try testing.expectError(error.BadDispatch, parseDispatch(gpa, "3\t1 2 3 4"));

    try testing.expectEqual(@as(u32, 16), workgroups(1000, 64));
    try testing.expectEqual(@as(u32, 1), workgroups(64, 64));
    try testing.expectEqual(@as(u32, 0), workgroups(0, 64));
    try testing.expectEqual([2]u64{ 8, 16 }, parsePair("8\t16").?);
    try testing.expect(parsePair("8") == null);
    try testing.expectEqualStrings("33", field("33\ttask", 0));
    try testing.expectEqualStrings("task", field("33\ttask", 1));
    try testing.expectEqualStrings("", field("33\ttask", 2));
    try testing.expectEqual(@as(u64, 4), pad4(0));
    try testing.expectEqual(@as(u64, 8), pad4(5));
}
