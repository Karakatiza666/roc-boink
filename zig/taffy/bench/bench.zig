//! Layout benchmark: the tree shapes of Taffy's benches/benches/flexbox.rs (same styles and
//! builders; a different random generator, so the random trees are similar, not identical),
//! plus 10k-item lists. Like Taffy's `bench_layout`, each sample marks every node dirty and
//! times one full `computeLayout` (rounding included) with max-content available space.
//!
//!   zig build bench                 (ReleaseFast)

const std = @import("std");
const taffy = @import("taffy");
const Style = taffy.Style;
const Length = taffy.Length;
const Tree = taffy.TaffyTree(void);
const NodeId = taffy.NodeId;

const warmup = 3;
const samples = 15;

const Gen = union(enum) {
    fixed: Style,
    random,
    random_absolute,
    super_deep,

    fn dim(r: std.Random) Length {
        const x = r.float(f32);
        if (x < 0.2) return .auto;
        if (x < 0.8) return .px(r.float(f32) * 500);
        return .percent(r.float(f32));
    }
    fn inset(r: std.Random) Length {
        const x = r.float(f32);
        if (x < 0.4) return .auto;
        if (x < 0.8) return .px(r.float(f32) * 500);
        return .percent(r.float(f32));
    }
    fn leaf(self: Gen, r: std.Random) Style {
        return switch (self) {
            .fixed => |s| s,
            .random => .{ .size = .{ .width = dim(r), .height = dim(r) } },
            .random_absolute => .{
                .position = .absolute,
                .inset = .{ .left = inset(r), .right = inset(r), .top = inset(r), .bottom = inset(r) },
                .size = .{ .width = dim(r), .height = dim(r) },
            },
            .super_deep => .{ .flex_direction = .row, .flex_grow = 1, .margin = .{ .left = .px(10), .right = .px(10), .top = .px(10), .bottom = .px(10) } },
        };
    }
    fn container(self: Gen, r: std.Random) Style {
        return switch (self) {
            .random_absolute => .{ .position = .relative, .size = .{ .width = dim(r), .height = dim(r) } },
            else => self.leaf(r),
        };
    }
};

const Builder = struct {
    tree: Tree,
    root: NodeId,
    nodes: std.ArrayList(NodeId) = .empty,
    gen: Gen,
    prng: std.Random.DefaultPrng,
    gpa: std.mem.Allocator,

    fn init(gpa: std.mem.Allocator, gen: Gen) !Builder {
        var b: Builder = .{ .tree = .init(gpa), .root = 0, .gen = gen, .prng = .init(12345), .gpa = gpa };
        b.root = try b.tree.newLeaf(.{});
        try b.nodes.append(gpa, b.root);
        return b;
    }
    fn deinit(b: *Builder) void {
        b.tree.deinit();
        b.nodes.deinit(b.gpa);
    }
    fn leaf(b: *Builder) !NodeId {
        const id = try b.tree.newLeaf(b.gen.leaf(b.prng.random()));
        try b.nodes.append(b.gpa, id);
        return id;
    }
    fn container(b: *Builder, kids: []const NodeId) !NodeId {
        const id = try b.tree.newWithChildren(b.gen.container(b.prng.random()), kids);
        try b.nodes.append(b.gpa, id);
        return id;
    }
    fn setRootChildren(b: *Builder, kids: []const NodeId) !void {
        for (kids) |k| try b.tree.addChild(b.root, k);
    }
    fn deepTree(b: *Builder, max_nodes: u32, branching: u32) ![]NodeId {
        var out: std.ArrayList(NodeId) = .empty;
        if (max_nodes <= branching) {
            for (0..max_nodes) |_| try out.append(b.gpa, try b.leaf());
            return out.toOwnedSlice(b.gpa);
        }
        for (0..branching) |_| {
            const kids = try b.deepTree((max_nodes - branching) / branching, branching);
            defer b.gpa.free(kids);
            try out.append(b.gpa, try b.container(kids));
        }
        return out.toOwnedSlice(b.gpa);
    }
    fn deepHierarchy(b: *Builder, node_count: u32, branching: u32) !void {
        const kids = try b.deepTree(node_count, branching);
        defer b.gpa.free(kids);
        try b.setRootChildren(kids);
    }
    fn flatHierarchy(b: *Builder, target: u32) !void {
        var kids: std.ArrayList(NodeId) = .empty;
        defer kids.deinit(b.gpa);
        while (b.nodes.items.len < target) {
            const count = b.prng.random().intRangeAtMost(usize, 1, 4);
            var sub: [4]NodeId = undefined;
            for (0..count) |i| sub[i] = try b.leaf();
            try kids.append(b.gpa, try b.container(sub[0..count]));
        }
        try b.setRootChildren(kids.items);
    }
    fn superDeep(b: *Builder, depth: u32, per_level: u32) !void {
        var kids: std.ArrayList(NodeId) = .empty;
        defer kids.deinit(b.gpa);
        for (0..depth) |_| {
            const n = try b.container(kids.items);
            kids.clearRetainingCapacity();
            try kids.append(b.gpa, n);
            for (0..per_level - 1) |_| try kids.append(b.gpa, try b.leaf());
        }
        try b.setRootChildren(kids.items);
    }
    fn list(b: *Builder, n: u32, display: taffy.Display) !void {
        b.tree.setStyle(b.root, .{ .display = display, .flex_direction = .column, .size = .{ .width = .px(800), .height = .auto } });
        var kids: std.ArrayList(NodeId) = .empty;
        defer kids.deinit(b.gpa);
        for (0..n) |i| {
            const id = try b.tree.newLeaf(.{
                .display = display,
                .size = .{ .width = .auto, .height = .px(@floatFromInt(16 + i % 8)) },
                .margin = .{ .left = .zero, .right = .zero, .top = .px(2), .bottom = .px(2) },
                .padding = .{ .left = .px(4), .right = .px(4), .top = .zero, .bottom = .zero },
            });
            try b.nodes.append(b.gpa, id);
            try kids.append(b.gpa, id);
        }
        try b.setRootChildren(kids.items);
    }
};

const Result = struct { min_ns: u64, median_ns: u64 };

fn measure(io: std.Io, b: *Builder, relayout_one: bool) !Result {
    var times: [samples]u64 = undefined;
    // One full layout first so a relayout sample only invalidates one leaf.
    for (0..warmup + samples) |i| {
        if (relayout_one) {
            const leaf = b.nodes.items[b.nodes.items.len / 2];
            b.tree.markDirty(leaf);
        } else {
            for (b.nodes.items) |n| b.tree.markDirty(n);
        }
        const t0 = std.Io.Timestamp.now(io, .awake).nanoseconds;
        try b.tree.computeLayout(b.root, taffy.style.available_max_content);
        const dt = std.Io.Timestamp.now(io, .awake).nanoseconds - t0;
        if (i >= warmup) times[i - warmup] = @intCast(dt);
    }
    std.mem.sort(u64, &times, {}, std.sort.asc(u64));
    return .{ .min_ns = times[0], .median_ns = times[samples / 2] };
}

fn report(name: []const u8, nodes: usize, r: Result) void {
    const ms = struct {
        fn f(ns: u64) f64 {
            return @as(f64, @floatFromInt(ns)) / 1e6;
        }
    }.f;
    std.debug.print("{s:<44} {d:>7} nodes  median {d:>9.3} ms  min {d:>9.3} ms  ({d:.0} ns/node)\n", .{
        name, nodes, ms(r.median_ns), ms(r.min_ns), @as(f64, @floatFromInt(r.median_ns)) / @as(f64, @floatFromInt(nodes)),
    });
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const huge_nested: Style = .{ .size = .{ .width = .px(10), .height = .px(10) }, .flex_grow = 1 };
    const deep_auto: Style = .{ .flex_grow = 1, .margin = .{ .left = .px(10), .right = .px(10), .top = .px(10), .bottom = .px(10) } };

    const Case = struct { name: []const u8, gen: Gen, kind: enum { deep, flat, super_deep, flex_list, block_list }, n: u32, branching: u32 = 0, relayout: bool = false };
    const cases = [_]Case{
        .{ .name = "yoga 'huge nested' (branching 10)", .gen = .{ .fixed = huge_nested }, .kind = .deep, .n = 10_000, .branching = 10 },
        .{ .name = "wide tree, random sizes (2-level)", .gen = .random, .kind = .flat, .n = 10_000 },
        .{ .name = "absolutely positioned leaves (2-level)", .gen = .random_absolute, .kind = .flat, .n = 10_000 },
        .{ .name = "deep tree, auto size (12-level)", .gen = .{ .fixed = deep_auto }, .kind = .deep, .n = 4_000, .branching = 2 },
        .{ .name = "deep tree, auto size (14-level)", .gen = .{ .fixed = deep_auto }, .kind = .deep, .n = 10_000, .branching = 2 },
        .{ .name = "deep tree, random size (12-level)", .gen = .random, .kind = .deep, .n = 4_000, .branching = 2 },
        .{ .name = "deep tree, random size (14-level)", .gen = .random, .kind = .deep, .n = 10_000, .branching = 2 },
        .{ .name = "super deep (100 levels, 3 per level)", .gen = .super_deep, .kind = .super_deep, .n = 100 },
        .{ .name = "list: flex column, 10k rows", .gen = .random, .kind = .flex_list, .n = 10_000 },
        .{ .name = "list: block, 10k rows", .gen = .random, .kind = .block_list, .n = 10_000 },
        .{ .name = "list: flex column, 10k rows, 1 row dirty", .gen = .random, .kind = .flex_list, .n = 10_000, .relayout = true },
        .{ .name = "list: block, 10k rows, 1 row dirty", .gen = .random, .kind = .block_list, .n = 10_000, .relayout = true },
    };
    std.debug.print("taffy-zig benchmark: {d} samples after {d} warm-up runs, every node dirty unless noted\n", .{ samples, warmup });
    for (cases) |c| {
        var b = try Builder.init(gpa, c.gen);
        defer b.deinit();
        switch (c.kind) {
            .deep => try b.deepHierarchy(c.n, c.branching),
            .flat => try b.flatHierarchy(c.n),
            .super_deep => try b.superDeep(c.n, 3),
            .flex_list => try b.list(c.n, .flex),
            .block_list => try b.list(c.n, .block),
        }
        const r = try measure(io, &b, c.relayout);
        report(c.name, b.nodes.items.len, r);
    }
}
