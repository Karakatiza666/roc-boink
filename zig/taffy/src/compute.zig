//! Entry points: root layout, the per-node dispatcher with caching, hidden layout and rounding
//! (port of taffy/src/compute/mod.rs and the dispatch in taffy/src/tree/taffy_tree.rs).

const std = @import("std");
const geo = @import("geometry.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");
const mm = @import("math.zig");
const common = @import("compute/common.zig");
pub const leaf = @import("compute/leaf.zig");
pub const oof = @import("compute/oof.zig");
pub const block = @import("compute/block.zig");
pub const flexbox = @import("compute/flexbox.zig");
pub const float = @import("compute/float.zig");
pub const grid = @import("compute/grid.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const Point = geo.Point;
const AvailableSpace = style_mod.AvailableSpace;
const NodeId = tree_mod.NodeId;
const Error = tree_mod.Error;
const Layout = tree_mod.Layout;
const LayoutInput = tree_mod.LayoutInput;
const LayoutOutput = tree_mod.LayoutOutput;
const OofCandidates = tree_mod.OofCandidates;

/// Lay out the tree rooted at `root` (Taffy's `compute_root_layout`). Unrounded layouts are
/// written through `tree.setUnroundedLayout`; call `roundLayout` afterwards for pixel snapping.
pub fn computeRootLayout(tree: anytype, root: NodeId, available_space: Size(AvailableSpace)) Error!void {
    const gpa = tree.allocator();
    const root_style = tree.getStyle(root);
    const position = root_style.position;
    const direction = root_style.direction;
    const icb_size = style_mod.availableIntoOptions(available_space);
    var root_is_cached = false;

    var layout: Layout = undefined;
    var candidates: OofCandidates = .{};
    defer candidates.deinit(gpa);

    if (position.isOutOfFlow() and icb_size.width != null and icb_size.height != null) {
        const area_size: Size(f32) = .{ .width = icb_size.width.?, .height = icb_size.height.? };
        const start_end: f32 = if (direction.isRtl()) area_size.width else 0;
        const candidate: tree_mod.OofCandidate = .{
            .node = root,
            .order = 0,
            .position = position,
            .static_position = .{
                .x = .{ .area = .{ .start = start_end, .end = start_end }, .@"align" = .fromKeyword(if (direction.isRtl()) .end else .start) },
                .y = .fromEdge(0, .start),
            },
        };
        const box = try oof.layoutOofBox(tree, candidate, area_size, geo.point_zero, direction, .{ .x = .visible, .y = .visible }, null, &root_is_cached);
        layout = box.layout;
        candidates = box.surfaced;
    } else {
        layout = try computeInFlowRootLayout(tree, root, available_space, &root_is_cached, &candidates);
    }

    if (!candidates.isEmpty()) {
        const overflow = tree.getStyle(root).overflow;
        const area_inset = layout.border.add(.{ .left = 0, .right = layout.scrollbar_size.width, .top = 0, .bottom = layout.scrollbar_size.height });
        const root_padding_box_size = layout.size.sub(.{ .width = area_inset.horizontalAxisSum(), .height = area_inset.verticalAxisSum() });
        var area_size: Size(f32) = undefined;
        var area_offset: Point(f32) = undefined;
        if (icb_size.width) |w| {
            area_size.width = geo.fmax(w - layout.scrollbar_size.width, 0);
            area_offset.x = -layout.location.x;
        } else {
            area_size.width = root_padding_box_size.width;
            area_offset.x = area_inset.left;
        }
        if (icb_size.height) |h| {
            area_size.height = geo.fmax(h - layout.scrollbar_size.height, 0);
            area_offset.y = -layout.location.y;
        } else {
            area_size.height = root_padding_box_size.height;
            area_offset.y = area_inset.top;
        }
        var hoisted: std.ArrayList(NodeId) = .empty;
        defer hoisted.deinit(gpa);
        var unclaimed: OofCandidates = .{};
        defer unclaimed.deinit(gpa);
        _ = try oof.performOofLayout(tree, root, candidates.slice(), area_size, area_offset, direction, .all, overflow, .{ .x = direction.isRtl(), .y = false }, &hoisted, &unclaimed);
        std.debug.assert(unclaimed.isEmpty());
        if (!root_is_cached) try tree.addHoistedChildren(root, hoisted.items);
    }
}

fn computeInFlowRootLayout(tree: anytype, root: NodeId, available_space: Size(AvailableSpace), root_is_cached: *bool, candidates_out: *OofCandidates) Error!Layout {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    const st = tree.getStyle(root);
    var known_dimensions = geo.size_none;
    const aw_opt = available_space.width.intoOption();
    const root_margin = style_mod.resolveRectOrZero(st.margin, aw_opt, c);
    const root_available_space = mm.maybeMax(mm.maybeSub(available_space, root_margin.sumAxes()), geo.size_zero);

    const parent_size = style_mod.availableIntoOptions(available_space);
    if (st.isBlock()) {
        const aspect_ratio = st.aspect_ratio;
        const padding = style_mod.resolveRectOrZero(st.padding, parent_size.width, c);
        const border = style_mod.resolveRectOrZero(st.border, parent_size.width, c);
        const padding_border_size = padding.add(border).sumAxes();
        const bsa = if (st.box_sizing == .content_box) padding_border_size else geo.size_zero;
        const min_size = mm.maybeAdd(style_mod.resolveSize(st.min_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa);
        const max_size = mm.maybeAdd(style_mod.resolveSize(st.max_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa);
        const clamped_style_size = mm.maybeClamp(mm.maybeAdd(style_mod.resolveSize(st.size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa), min_size, max_size);
        const min_max_definite = minMaxDefiniteSize(min_size, max_size);
        const available_space_based_size: Size(?f32) = .{ .width = root_available_space.width.intoOption(), .height = null };
        known_dimensions = mm.maybeMax(known_dimensions.orElse(min_max_definite).orElse(clamped_style_size).orElse(available_space_based_size), padding_border_size);
    }

    const inputs: LayoutInput = .{
        .known_dimensions = known_dimensions,
        .parent_size = parent_size,
        .available_space = root_available_space,
        .sizing_mode = .inherent_size,
        .axis = .both,
        .run_mode = .perform_layout,
    };
    if (try tree.cacheGet(root, &inputs)) |cached| {
        var cc = cached;
        cc.deinit(gpa);
        root_is_cached.* = true;
    } else root_is_cached.* = false;

    var output = try tree.computeChildLayout(root, inputs);
    errdefer output.deinit(gpa);
    const st2 = tree.getStyle(root);
    const padding = style_mod.resolveRectOrZero(st2.padding, aw_opt, c);
    const border = style_mod.resolveRectOrZero(st2.border, aw_opt, c);
    const margin = style_mod.resolveRectOrZero(st2.margin, aw_opt, c);
    const scrollbar_size: Size(f32) = .{
        .width = if (st2.overflow.y == .scroll) st2.scrollbar_width else 0,
        .height = if (st2.overflow.x == .scroll) st2.scrollbar_width else 0,
    };
    const is_rtl = st2.direction.isRtl();
    var location: Point(f32) = .{
        .x = if (is_rtl and aw_opt != null) aw_opt.? - output.size.width - margin.right else margin.left,
        .y = margin.top,
    };
    if (st2.position == .relative) {
        const left = st2.inset.left.maybeResolve(parent_size.width, c);
        const right = st2.inset.right.maybeResolve(parent_size.width, c);
        const top = st2.inset.top.maybeResolve(parent_size.height, c);
        const bottom = st2.inset.bottom.maybeResolve(parent_size.height, c);
        const neg_right: ?f32 = if (right) |r| -r else null;
        const neg_bottom: ?f32 = if (bottom) |b| -b else null;
        location.x += if (is_rtl) (neg_right orelse left orelse 0) else (left orelse neg_right orelse 0);
        location.y += top orelse neg_bottom orelse 0;
    }
    const layout: Layout = .{
        .order = 0,
        .location = location,
        .size = output.size,
        .scrollable_overflow_rect = output.scrollable_overflow_rect,
        .scrollbar_size = scrollbar_size,
        .padding = padding,
        .border = border,
        .margin = margin,
    };
    tree.setUnroundedLayout(root, &layout);
    candidates_out.* = output.oof_candidates.take();
    return layout;
}

pub fn minMaxDefiniteSize(min_size: Size(?f32), max_size: Size(?f32)) Size(?f32) {
    return .{
        .width = if (min_size.width != null and max_size.width != null and max_size.width.? <= min_size.width.?) min_size.width else null,
        .height = if (min_size.height != null and max_size.height != null and max_size.height.? <= min_size.height.?) min_size.height else null,
    };
}

/// The default `computeChildLayout`: hidden layout, the cache, dispatch on `display` (leaves go
/// to `tree.computeLeafLayout`), then the out-of-flow positioning pass. A tree implementation
/// usually forwards its `computeChildLayout` (and `computeBlockChildLayout`) here.
pub fn computeChildLayoutDefault(tree: anytype, node: NodeId, inputs: LayoutInput, block_ctx: ?*block.BlockContext) Error!LayoutOutput {
    const gpa = tree.allocator();
    if (inputs.run_mode == .perform_hidden_layout) {
        tree.setFinalLayout(node, &Layout.withOrder(0));
        return computeHiddenLayout(tree, node);
    }
    if (try tree.cacheGet(node, &inputs)) |cached| return cached;

    const display = tree.getStyle(node).display;
    const has_children = tree.childCount(node) > 0;
    var output: LayoutOutput = if (display == .none)
        try computeHiddenLayout(tree, node)
    else if (!has_children)
        try tree.computeLeafLayout(node, inputs)
    else switch (display) {
        .block => try block.computeBlockLayout(tree, node, inputs, block_ctx),
        .flow_root => try block.computeBlockLayout(tree, node, inputs, null),
        .grid => try grid.computeGridLayout(tree, node, inputs),
        .flex => try flexbox.computeFlexboxLayout(tree, node, inputs),
        .none => unreachable,
    };
    errdefer output.deinit(gpa);
    if (inputs.run_mode == .perform_layout) try oof.computeOofLayout(tree, node, &output);
    try tree.cacheStore(node, &inputs, &output);
    return output;
}

/// Taffy's `compute_cached_layout`: serve from the cache or compute with `computeUncached(tree,
/// node, inputs)` and store.
pub fn computeCachedLayout(tree: anytype, node: NodeId, inputs: LayoutInput, comptime computeUncached: anytype) Error!LayoutOutput {
    if (try tree.cacheGet(node, &inputs)) |cached| return cached;
    var output = try computeUncached(tree, node, inputs);
    errdefer output.deinit(tree.allocator());
    try tree.cacheStore(node, &inputs, &output);
    return output;
}

/// Zero-size layout for a `display: none` subtree.
pub fn computeHiddenLayout(tree: anytype, node: NodeId) Error!LayoutOutput {
    tree.cacheClear(node);
    tree.setUnroundedLayout(node, &Layout.withOrder(0));
    const n = tree.childCount(node);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        var out = try tree.computeChildLayout(tree.childId(node, i), LayoutInput.hidden);
        out.deinit(tree.allocator());
    }
    return LayoutOutput.hidden;
}

/// Round unrounded layouts to whole pixels, writing them with `tree.setFinalLayout` (Taffy's
/// `round_layout`). Out-of-flow boxes are reached through their containing block's hoisted list.
pub fn roundLayout(tree: anytype, node: NodeId) void {
    roundLayoutInner(tree, node, 0, 0);
}

fn roundLayoutInner(tree: anytype, node: NodeId, cumulative_x_in: f32, cumulative_y_in: f32) void {
    const round = geo.round;
    const u = tree.getUnroundedLayout(node);
    var layout = u;
    const parent_x = cumulative_x_in;
    const parent_y = cumulative_y_in;
    const cx = cumulative_x_in + u.location.x;
    const cy = cumulative_y_in + u.location.y;
    layout.location.x = round(cx) - round(parent_x);
    layout.location.y = round(cy) - round(parent_y);
    layout.size.width = round(cx + u.size.width) - round(cx);
    layout.size.height = round(cy + u.size.height) - round(cy);
    layout.scrollbar_size.width = round(u.scrollbar_size.width);
    layout.scrollbar_size.height = round(u.scrollbar_size.height);
    layout.border.left = round(cx + u.border.left) - round(cx);
    layout.border.right = round(cx + u.size.width) - round(cx + u.size.width - u.border.right);
    layout.border.top = round(cy + u.border.top) - round(cy);
    layout.border.bottom = round(cy + u.size.height) - round(cy + u.size.height - u.border.bottom);
    layout.padding.left = round(cx + u.padding.left) - round(cx);
    layout.padding.right = round(cx + u.size.width) - round(cx + u.size.width - u.padding.right);
    layout.padding.top = round(cy + u.padding.top) - round(cy);
    layout.padding.bottom = round(cy + u.size.height) - round(cy + u.size.height - u.padding.bottom);
    {
        const r = u.scrollable_overflow_rect.rect();
        const roundEdge = struct {
            fn f(offset: f32, edge: f32) f32 {
                const rounded = geo.round(offset + edge) - geo.round(offset);
                return if (rounded == 0) std.math.copysign(rounded, edge) else rounded;
            }
        }.f;
        layout.scrollable_overflow_rect = .{
            .rect_ = .{ .left = roundEdge(cx, r.left), .right = roundEdge(cx, r.right), .top = roundEdge(cy, r.top), .bottom = roundEdge(cy, r.bottom) },
            .reversed = u.scrollable_overflow_rect.reversed,
        };
    }
    tree.setFinalLayout(node, &layout);

    const n = tree.childCount(node);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const child = tree.childId(node, i);
        const cs = tree.getStyle(child);
        const out_of_flow = cs.position.isOutOfFlow() and cs.display != .none;
        if (!out_of_flow) roundLayoutInner(tree, child, cx, cy);
    }
    const h = tree.hoistedChildCount(node);
    i = 0;
    while (i < h) : (i += 1) roundLayoutInner(tree, tree.hoistedChildId(node, i), cx, cy);
}
