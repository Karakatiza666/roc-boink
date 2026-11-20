//! Layout benchmark: the tree shapes of Taffy's benches/benches/flexbox.rs and grid.rs (same
//! styles and builders; a different random generator, so the random trees are similar, not
//! identical), plus 10k-item lists and a 10k-card dashboard grid. Like Taffy's `bench_layout`, each sample marks every node dirty and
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
    /// Track lists referenced by styles (they must outlive the tree).
    arena: std.heap.ArenaAllocator,

    fn init(gpa: std.mem.Allocator, gen: Gen) !Builder {
        var b: Builder = .{ .tree = .init(gpa), .root = 0, .gen = gen, .prng = .init(12345), .gpa = gpa, .arena = .init(gpa) };
        b.root = try b.tree.newLeaf(.{});
        try b.nodes.append(gpa, b.root);
        return b;
    }
    fn deinit(b: *Builder) void {
        b.tree.deinit();
        b.nodes.deinit(b.gpa);
        b.arena.deinit();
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
    fn gridTracks(b: *Builder, n: usize) ![]const taffy.GridTemplateComponent {
        const S = taffy.TrackSizingFunction;
        const out = try b.arena.allocator().alloc(taffy.GridTemplateComponent, n);
        const r = b.prng.random();
        for (out) |*t| {
            const x = r.float(f32);
            const f: S = if (x < 0.1) S.auto else if (x < 0.2) S.min_content else if (x < 0.3) S.max_content else if (x < 0.5) S.fr(1) else if (x < 0.6) S.minmax(.zero, .fr(1)) else if (x < 0.8) S.px(40) else S.percent(0.3);
            t.* = .{ .single = f };
        }
        return out;
    }
    fn gridLeaf(b: *Builder) !NodeId {
        const id = try b.tree.newLeaf(.{ .size = .{ .width = .px(20), .height = .px(20) } });
        try b.nodes.append(b.gpa, id);
        return id;
    }
    fn gridContainer(b: *Builder, tracks: usize, kids: []const NodeId) !NodeId {
        const id = try b.tree.newWithChildren(.{ .display = .grid, .grid_template_columns = try b.gridTracks(tracks), .grid_template_rows = try b.gridTracks(tracks) }, kids);
        try b.nodes.append(b.gpa, id);
        return id;
    }
    /// Taffy's `build_grid_flat_hierarchy`: one n x n grid of 20x20 leaves with random tracks.
    fn gridWide(b: *Builder, tracks: usize) !void {
        var kids: std.ArrayList(NodeId) = .empty;
        defer kids.deinit(b.gpa);
        for (0..tracks * tracks) |_| try kids.append(b.gpa, try b.gridLeaf());
        b.tree.setStyle(b.root, .{ .display = .grid, .grid_template_columns = try b.gridTracks(tracks), .grid_template_rows = try b.gridTracks(tracks) });
        try b.setRootChildren(kids.items);
    }
    /// Taffy's `build_deep_grid_tree`: `levels` levels of n x n grids.
    fn gridDeepTree(b: *Builder, levels: usize, tracks: usize) ![]NodeId {
        var out: std.ArrayList(NodeId) = .empty;
        for (0..tracks * tracks) |_| {
            if (levels == 1) {
                try out.append(b.gpa, try b.gridLeaf());
            } else {
                const kids = try b.gridDeepTree(levels - 1, tracks);
                defer b.gpa.free(kids);
                try out.append(b.gpa, try b.gridContainer(tracks, kids));
            }
        }
        return out.toOwnedSlice(b.gpa);
    }
    fn gridDeep(b: *Builder, levels: usize, tracks: usize) !void {
        const kids = try b.gridDeepTree(levels, tracks);
        defer b.gpa.free(kids);
        try b.setRootChildren(kids);
    }
    /// Taffy's superdeep grid: a chain of `levels` 1x1 grids (built iteratively).
    fn gridSuperDeep(b: *Builder, levels: usize) !void {
        var child = try b.gridLeaf();
        for (0..levels - 1) |_| child = try b.gridContainer(1, &.{child});
        try b.setRootChildren(&.{child});
    }
    /// A dashboard: 12 equal columns (`repeat(12, minmax(0, 1fr))`), 8px gaps, 1600px wide,
    /// auto rows; cards span 1-4 columns and 1-2 rows (row or row dense flow), each a padded card holding a
    /// fixed-height header and a body.
    fn dashboard(b: *Builder, cards: usize, dense: bool) !void {
        const S = taffy.TrackSizingFunction;
        const cols = try b.arena.allocator().alloc(S, 1);
        cols[0] = S.minmax(.zero, .fr(1));
        const tmpl = try b.arena.allocator().alloc(taffy.GridTemplateComponent, 1);
        tmpl[0] = .{ .repeat = .{ .count = .{ .count = 12 }, .tracks = cols } };
        b.tree.setStyle(b.root, .{
            .display = .grid,
            .grid_template_columns = tmpl,
            .grid_auto_rows = &.{S.auto},
            .grid_auto_flow = if (dense) .row_dense else .row,
            .gap = .{ .width = .px(8), .height = .px(8) },
            .padding = .{ .left = .px(16), .right = .px(16), .top = .px(16), .bottom = .px(16) },
            .size = .{ .width = .px(1600), .height = .auto },
        });
        var kids: std.ArrayList(NodeId) = .empty;
        defer kids.deinit(b.gpa);
        const r = b.prng.random();
        var n: usize = 0;
        while (n < cards) {
            const head = try b.tree.newLeaf(.{ .size = .{ .width = .auto, .height = .px(20) } });
            const body = try b.tree.newLeaf(.{ .size = .{ .width = .auto, .height = .px(@floatFromInt(r.intRangeAtMost(u32, 40, 160))) }, .min_size = .{ .width = .px(@floatFromInt(r.intRangeAtMost(u32, 40, 120))), .height = .auto } });
            const card = try b.tree.newWithChildren(.{
                .display = .flex,
                .flex_direction = .column,
                .padding = .{ .left = .px(8), .right = .px(8), .top = .px(8), .bottom = .px(8) },
                .grid_column = .{ .start = .auto, .end = .{ .span = r.intRangeAtMost(u16, 1, 4) } },
                .grid_row = .{ .start = .auto, .end = .{ .span = if (r.float(f32) < 0.15) 2 else 1 } },
            }, &.{ head, body });
            try b.nodes.appendSlice(b.gpa, &.{ head, body, card });
            try kids.append(b.gpa, card);
            n += 1;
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

fn measure(io: std.Io, b: *Builder, relayout_one: bool, avail: taffy.Size(taffy.AvailableSpace)) !Result {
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
        try b.tree.computeLayout(b.root, avail);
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

    const Case = struct { name: []const u8, gen: Gen, kind: enum { deep, flat, super_deep, flex_list, block_list, grid_wide, grid_deep, grid_super_deep, dashboard }, n: u32, branching: u32 = 0, relayout: bool = false, avail: ?f32 = null, dense: bool = false };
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
        .{ .name = "grid/wide 31x31", .gen = .random, .kind = .grid_wide, .n = 31, .avail = 12000 },
        .{ .name = "grid/wide 100x100", .gen = .random, .kind = .grid_wide, .n = 100, .avail = 12000 },
        .{ .name = "grid/wide 316x316", .gen = .random, .kind = .grid_wide, .n = 316, .avail = 12000 },
        .{ .name = "grid/deep 2x2, 5 levels", .gen = .random, .kind = .grid_deep, .n = 5, .branching = 2, .avail = 12000 },
        .{ .name = "grid/deep 3x3, 4 levels", .gen = .random, .kind = .grid_deep, .n = 4, .branching = 3, .avail = 12000 },
        .{ .name = "grid/deep 2x2, 7 levels", .gen = .random, .kind = .grid_deep, .n = 7, .branching = 2, .avail = 12000 },
        .{ .name = "grid/superdeep 1x1, 100 levels", .gen = .random, .kind = .grid_super_deep, .n = 100 },
        .{ .name = "grid/superdeep 1x1, 1000 levels", .gen = .random, .kind = .grid_super_deep, .n = 1000 },
        .{ .name = "dashboard grid, 10k cards", .gen = .random, .kind = .dashboard, .n = 10_000 },
        .{ .name = "dashboard grid, 10k cards, 1 card dirty", .gen = .random, .kind = .dashboard, .n = 10_000, .relayout = true },
        .{ .name = "dashboard grid, 10k cards, dense", .gen = .random, .kind = .dashboard, .n = 10_000, .dense = true },
        .{ .name = "dashboard grid, 10k cards, dense, 1 dirty", .gen = .random, .kind = .dashboard, .n = 10_000, .relayout = true, .dense = true },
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
            .grid_wide => try b.gridWide(c.n),
            .grid_deep => try b.gridDeep(c.n, c.branching),
            .grid_super_deep => try b.gridSuperDeep(c.n),
            .dashboard => try b.dashboard(c.n, c.dense),
        }
        const avail: taffy.Size(taffy.AvailableSpace) = if (c.avail) |a| .{ .width = .{ .definite = a }, .height = .{ .definite = a } } else taffy.style.available_max_content;
        const r = try measure(io, &b, c.relayout, avail);
        report(c.name, b.nodes.items.len, r);
    }
}
