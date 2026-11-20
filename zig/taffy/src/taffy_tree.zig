//! An owned node tree (port of the parts of taffy/src/tree/taffy_tree.rs that tests and simple
//! callers need). Hosts with their own retained tree implement the layout-tree interface
//! directly instead (see README.md, "Driving layout over your own tree").

const std = @import("std");
const Allocator = std.mem.Allocator;
const geo = @import("geometry.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");
const cache_mod = @import("cache.zig");
const compute = @import("compute.zig");
const Size = geo.Size;
const AvailableSpace = style_mod.AvailableSpace;
const Style = style_mod.Style;
const NodeId = tree_mod.NodeId;
const Error = tree_mod.Error;
const Layout = tree_mod.Layout;
const LayoutInput = tree_mod.LayoutInput;
const LayoutOutput = tree_mod.LayoutOutput;
const Cache = cache_mod.Cache;

/// The default measure function: leaves without content measure as zero.
pub const DefaultMeasure = struct {
    pub fn measure(_: DefaultMeasure, inputs: LayoutInput, _: NodeId, _: anytype, st: *const Style) LayoutOutput {
        return compute.leaf.computeLeafLayout(inputs, st, .none, compute.leaf.NoMeasure{});
    }
};

/// A tree of nodes with styles and an optional per-node `Context` (passed to the measure function).
/// Node ids are indices; nodes are never freed before `deinit`.
pub fn TaffyTree(comptime Context: type) type {
    return struct {
        const Self = @This();

        const NodeData = struct {
            style: Style,
            unrounded_layout: Layout = .{},
            final_layout: Layout = .{},
            cache: Cache = .empty,
            children: std.ArrayList(NodeId) = .empty,
            hoisted: std.ArrayList(NodeId) = .empty,
            parent: ?NodeId = null,
            context: ?Context = null,
            grid_info: ?compute.grid.DetailedGridInfo = null,
        };

        gpa: Allocator,
        nodes: std.ArrayList(NodeData) = .empty,
        use_rounding: bool = true,

        pub fn init(gpa: Allocator) Self {
            return .{ .gpa = gpa };
        }

        pub fn deinit(self: *Self) void {
            for (self.nodes.items) |*n| {
                n.cache.deinit(self.gpa);
                n.children.deinit(self.gpa);
                n.hoisted.deinit(self.gpa);
                if (n.grid_info) |*g| g.deinit(self.gpa);
            }
            self.nodes.deinit(self.gpa);
        }

        pub fn enableRounding(self: *Self) void {
            self.use_rounding = true;
        }
        pub fn disableRounding(self: *Self) void {
            self.use_rounding = false;
        }

        pub fn newLeaf(self: *Self, st: Style) Error!NodeId {
            const id: NodeId = self.nodes.items.len;
            try self.nodes.append(self.gpa, .{ .style = st });
            return id;
        }

        pub fn newLeafWithContext(self: *Self, st: Style, context: Context) Error!NodeId {
            const id = try self.newLeaf(st);
            self.nodes.items[id].context = context;
            return id;
        }

        pub fn newWithChildren(self: *Self, st: Style, kids: []const NodeId) Error!NodeId {
            const id = try self.newLeaf(st);
            for (kids) |k| try self.addChild(id, k);
            return id;
        }

        pub fn addChild(self: *Self, parent: NodeId, child: NodeId) Error!void {
            try self.nodes.items[parent].children.append(self.gpa, child);
            self.nodes.items[child].parent = parent;
            self.markDirty(parent);
        }

        pub fn setStyle(self: *Self, node: NodeId, st: Style) void {
            self.nodes.items[node].style = st;
            self.markDirty(node);
        }

        pub fn style(self: *const Self, node: NodeId) *const Style {
            return &self.nodes.items[node].style;
        }

        pub fn setContext(self: *Self, node: NodeId, context: ?Context) void {
            self.nodes.items[node].context = context;
            self.markDirty(node);
        }

        pub fn getContext(self: *Self, node: NodeId) ?*Context {
            if (self.nodes.items[node].context) |*c| return c;
            return null;
        }

        pub fn children(self: *const Self, node: NodeId) []const NodeId {
            return self.nodes.items[node].children.items;
        }

        /// Clear the cache of `node` and its ancestors.
        pub fn markDirty(self: *Self, node: NodeId) void {
            var cur: ?NodeId = node;
            while (cur) |n| {
                const data = &self.nodes.items[n];
                if (data.cache.clear(self.gpa) == .already_empty) break;
                cur = data.parent;
            }
        }

        pub fn dirty(self: *const Self, node: NodeId) bool {
            return self.nodes.items[node].cache.isEmpty();
        }

        /// The final layout (rounded when rounding is enabled).
        pub fn layout(self: *const Self, node: NodeId) *const Layout {
            const n = &self.nodes.items[node];
            return if (self.use_rounding) &n.final_layout else &n.unrounded_layout;
        }

        /// Track sizes, line names and item areas of a node last laid out as a grid container.
        pub fn detailedGridInfo(self: *const Self, node: NodeId) ?*const compute.grid.DetailedGridInfo {
            if (self.nodes.items[node].grid_info) |*g| return g;
            return null;
        }

        pub fn unroundedLayout(self: *const Self, node: NodeId) *const Layout {
            return &self.nodes.items[node].unrounded_layout;
        }

        pub fn computeLayout(self: *Self, node: NodeId, available_space: Size(AvailableSpace)) Error!void {
            return self.computeLayoutWithMeasure(node, available_space, DefaultMeasure{});
        }

        /// `measure` provides `measure(inputs: LayoutInput, node: NodeId, context: ?*Context,
        /// style: *const Style) LayoutOutput` (usually a call to `compute.leaf.computeLeafLayout`).
        pub fn computeLayoutWithMeasure(self: *Self, node: NodeId, available_space: Size(AvailableSpace), measure: anytype) Error!void {
            var view: View(@TypeOf(measure)) = .{ .t = self, .measure = measure };
            try compute.computeRootLayout(&view, node, available_space);
            if (self.use_rounding) compute.roundLayout(&view, node);
        }

        /// The layout-tree interface over this tree for one layout pass.
        pub fn View(comptime Measure: type) type {
            return struct {
                const V = @This();
                t: *Self,
                measure: Measure,

                pub fn allocator(v: *const V) Allocator {
                    return v.t.gpa;
                }
                pub fn childCount(v: *const V, node: NodeId) usize {
                    return v.t.nodes.items[node].children.items.len;
                }
                pub fn childId(v: *const V, node: NodeId, i: usize) NodeId {
                    return v.t.nodes.items[node].children.items[i];
                }
                pub fn getStyle(v: *const V, node: NodeId) *const Style {
                    return &v.t.nodes.items[node].style;
                }
                pub fn setUnroundedLayout(v: *V, node: NodeId, l: *const Layout) void {
                    v.t.nodes.items[node].unrounded_layout = l.*;
                }
                pub fn getUnroundedLayout(v: *const V, node: NodeId) Layout {
                    return v.t.nodes.items[node].unrounded_layout;
                }
                pub fn setFinalLayout(v: *V, node: NodeId, l: *const Layout) void {
                    v.t.nodes.items[node].final_layout = l.*;
                }
                pub fn cacheGet(v: *V, node: NodeId, inputs: *const LayoutInput) Error!?LayoutOutput {
                    return v.t.nodes.items[node].cache.get(v.t.gpa, inputs);
                }
                pub fn cacheStore(v: *V, node: NodeId, inputs: *const LayoutInput, output: *const LayoutOutput) Error!void {
                    return v.t.nodes.items[node].cache.store(v.t.gpa, inputs, output);
                }
                pub fn cacheClear(v: *V, node: NodeId) void {
                    _ = v.t.nodes.items[node].cache.clear(v.t.gpa);
                }
                pub fn clearHoistedChildren(v: *V, node: NodeId) void {
                    v.t.nodes.items[node].hoisted.clearRetainingCapacity();
                }
                pub fn addHoistedChildren(v: *V, node: NodeId, ids: []const NodeId) Error!void {
                    try v.t.nodes.items[node].hoisted.appendSlice(v.t.gpa, ids);
                }
                pub fn hoistedChildCount(v: *const V, node: NodeId) usize {
                    return v.t.nodes.items[node].hoisted.items.len;
                }
                pub fn hoistedChildId(v: *const V, node: NodeId, i: usize) NodeId {
                    return v.t.nodes.items[node].hoisted.items[i];
                }
                pub fn getDetailedGridInfo(v: *const V, node: NodeId) ?*const compute.grid.DetailedGridInfo {
                    return v.t.detailedGridInfo(node);
                }
                pub fn setDetailedGridInfo(v: *V, node: NodeId, info: compute.grid.DetailedGridInfo) void {
                    const n = &v.t.nodes.items[node];
                    if (n.grid_info) |*g| g.deinit(v.t.gpa);
                    n.grid_info = info;
                }
                pub fn computeChildLayout(v: *V, node: NodeId, inputs: LayoutInput) Error!LayoutOutput {
                    return compute.computeChildLayoutDefault(v, node, inputs, null);
                }
                pub fn computeBlockChildLayout(v: *V, node: NodeId, inputs: LayoutInput, ctx: ?*compute.block.BlockContext) Error!LayoutOutput {
                    return compute.computeChildLayoutDefault(v, node, inputs, ctx);
                }
                pub fn computeLeafLayout(v: *V, node: NodeId, inputs: LayoutInput) Error!LayoutOutput {
                    const data = &v.t.nodes.items[node];
                    const ctx: ?*Context = if (data.context) |*c| c else null;
                    return v.measure.measure(inputs, node, ctx, &data.style);
                }
            };
        }
    };
}

test "TaffyTree: flex row with fixed children" {
    const t = std.testing;
    var tree = TaffyTree(void).init(t.allocator);
    defer tree.deinit();
    const a = try tree.newLeaf(.{ .size = .{ .width = .px(10), .height = .px(10) } });
    const b = try tree.newLeaf(.{ .flex_grow = 1, .size = .{ .width = .auto, .height = .px(20) } });
    const root = try tree.newWithChildren(.{ .size = .{ .width = .px(100), .height = .px(50) } }, &.{ a, b });
    try tree.computeLayout(root, style_mod.available_max_content);
    try t.expectEqual(@as(f32, 100), tree.layout(root).size.width);
    try t.expectEqual(@as(f32, 90), tree.layout(b).size.width);
    try t.expectEqual(@as(f32, 10), tree.layout(b).location.x);
    try t.expectEqual(@as(f32, 20), tree.layout(b).size.height);
}
