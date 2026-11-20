//! Block layout: margin collapsing, floats, clearance and `justify-self` / `text-align`
//! (port of taffy/src/compute/block.rs).

const std = @import("std");
const geo = @import("../geometry.zig");
const style_mod = @import("../style.zig");
const tree_mod = @import("../tree.zig");
const common = @import("common.zig");
const float_mod = @import("float.zig");
const mm = @import("../math.zig");
const Size = geo.Size;
const Rect = geo.Rect;
const Point = geo.Point;
const Line = geo.Line;
const fmax = geo.fmax;
const fmin = geo.fmin;
const FloatInsets = geo.FloatInsets;
const AvailableSpace = style_mod.AvailableSpace;
const Style = style_mod.Style;
const Length = style_mod.Length;
const Clear = style_mod.Clear;
const FloatDirection = style_mod.FloatDirection;
const NodeId = tree_mod.NodeId;
const Error = tree_mod.Error;
const Layout = tree_mod.Layout;
const LayoutInput = tree_mod.LayoutInput;
const LayoutOutput = tree_mod.LayoutOutput;
const CollapsibleMarginSet = tree_mod.CollapsibleMarginSet;
const OofCandidates = tree_mod.OofCandidates;
const FloatContext = float_mod.FloatContext;
const inf = std.math.inf(f32);

pub fn computeBlockAlignContentOffset(align_content: style_mod.AlignContent, free_space: f32) f32 {
    const keyword = common.applyAlignmentFallback(free_space, 1, align_content);
    return common.computeAlignmentOffset(free_space, 1, 0, keyword, false, true);
}

/// The state of a block formatting context (its floats).
pub const BlockFormattingContext = struct {
    float_context: FloatContext,

    pub fn init(gpa: std.mem.Allocator) BlockFormattingContext {
        return .{ .float_context = .init(gpa) };
    }
    pub fn deinit(self: *BlockFormattingContext) void {
        self.float_context.deinit();
    }
    pub fn rootBlockContext(self: *BlockFormattingContext) BlockContext {
        return .{
            .bfc = self,
            .y_offset = 0,
            .insets = .zero,
            .content_box_insets = .zero,
            .float_content_contribution = -inf,
            .is_root = true,
            .adjoining_floats = .{ false, false },
            .top_adjoining_floats = null,
        };
    }
};

pub const FloatMark = struct { left: usize, right: usize };

/// A view into a block formatting context for one block container in it.
pub const BlockContext = struct {
    bfc: *BlockFormattingContext,
    y_offset: f32,
    insets: FloatInsets,
    content_box_insets: FloatInsets,
    float_content_contribution: f32,
    is_root: bool,
    adjoining_floats: [2]bool,
    top_adjoining_floats: ?[2]bool,

    pub fn subContext(self: *BlockContext, additional_y_offset: f32, insets_in: FloatInsets) BlockContext {
        const insets = self.insets.add(insets_in);
        return .{
            .bfc = self.bfc,
            .y_offset = self.y_offset + additional_y_offset,
            .insets = insets,
            .content_box_insets = insets,
            .float_content_contribution = -inf,
            .is_root = false,
            .adjoining_floats = self.adjoining_floats,
            .top_adjoining_floats = null,
        };
    }
    pub fn isBfcRoot(self: *const BlockContext) bool {
        return self.is_root;
    }
    pub fn setWidth(self: *BlockContext, available_width: f32) void {
        self.bfc.float_context.setWidth(available_width);
    }
    pub fn applyContentBoxInset(self: *BlockContext, x_insets: FloatInsets) void {
        self.content_box_insets = self.insets.add(x_insets);
    }
    pub fn hasFloats(self: *const BlockContext) bool {
        return self.bfc.float_context.hasFloats();
    }
    pub fn hasActiveFloats(self: *const BlockContext, min_y: f32) bool {
        return self.bfc.float_context.hasActiveFloats(min_y + self.y_offset);
    }
    pub fn placeFloatedBox(self: *BlockContext, id: u64, floated_box: Size(f32), min_y: f32, direction: FloatDirection, clear: Clear, adjoins_unresolved_strut: bool) Error!Point(f32) {
        if (adjoins_unresolved_strut) self.adjoining_floats[@backingInt(direction)] = true;
        var pos = try self.bfc.float_context.placeFloatedBox(id, floated_box, min_y + self.y_offset, self.content_box_insets, direction, clear);
        pos.y -= self.y_offset;
        pos.x -= self.insets.left;
        self.float_content_contribution = fmax(self.float_content_contribution, pos.y + floated_box.height);
        return pos;
    }
    pub fn floatMark(self: *const BlockContext) FloatMark {
        return .{ .left = self.bfc.float_context.leftFloats().len, .right = self.bfc.float_context.rightFloats().len };
    }
    pub fn findContentSlot(self: *const BlockContext, min_y: f32, height: f32, clear: Clear, after: ?usize) float_mod.ContentSlot {
        var slot = self.bfc.float_context.findContentSlot(min_y + self.y_offset, height, self.content_box_insets, clear, after);
        slot.y -= self.y_offset;
        slot.x -= self.insets.left;
        return slot;
    }
    pub fn findBfcSlot(self: *const BlockContext, min_y: f32, min_height: f32, margins: FloatInsets, direction: style_mod.Direction, clear: Clear, after: ?usize) float_mod.BfcSlot {
        var slot = self.bfc.float_context.findBfcSlot(min_y + self.y_offset, min_height, self.content_box_insets, margins, direction, clear, after);
        slot.y -= self.y_offset;
        slot.x -= self.insets.left;
        return slot;
    }
    pub fn clearedThreshold(self: *const BlockContext, clear: Clear) ?f32 {
        const t = self.bfc.float_context.clearedThreshold(clear) orelse return null;
        return t - self.y_offset;
    }
    pub fn hasAdjoiningFloat(self: *const BlockContext, clear: Clear) bool {
        return switch (clear) {
            .left => self.adjoining_floats[0],
            .right => self.adjoining_floats[1],
            .both => self.adjoining_floats[0] or self.adjoining_floats[1],
            .none => false,
        };
    }
    fn mergeAdjoiningFloats(self: *BlockContext, flags: [2]bool) void {
        self.adjoining_floats[0] = self.adjoining_floats[0] or flags[0];
        self.adjoining_floats[1] = self.adjoining_floats[1] or flags[1];
    }
    fn commitStrut(self: *BlockContext) void {
        if (self.top_adjoining_floats == null) self.top_adjoining_floats = self.adjoining_floats;
        self.adjoining_floats = .{ false, false };
    }
    fn topAdjoiningFloats(self: *const BlockContext) [2]bool {
        return self.top_adjoining_floats orelse self.adjoining_floats;
    }
    pub fn addChildFloatedContentHeightContribution(self: *BlockContext, child_contribution: f32) void {
        self.float_content_contribution = fmax(self.float_content_contribution, child_contribution);
    }
    pub fn floatedContentHeightContribution(self: *const BlockContext) f32 {
        return self.float_content_contribution;
    }
};

const BlockItem = struct {
    node_id: NodeId,
    order: u32,
    is_table: bool,
    is_compressible_replaced: bool,
    min_content_width_cap: ?f32,
    is_in_same_bfc: bool,
    float: style_mod.Float,
    clear: Clear,
    size_style: Size(Length),
    size: Size(?f32),
    min_size: Size(?f32),
    max_size: Size(?f32),
    overflow: Point(style_mod.Overflow),
    contain: style_mod.Contain,
    scrollbar_width: f32,
    position: style_mod.Position,
    direction: style_mod.Direction,
    align_self: ?style_mod.AlignSelf,
    justify_self: ?style_mod.AlignSelf,
    inset: Rect(Length),
    margin: Rect(Length),
    padding: Rect(f32),
    border: Rect(f32),
    padding_border_sum: Size(f32),
    computed_size: Size(f32),
    static_position: Point(f32),
    can_be_collapsed_through: bool,
    final_layout: ?Layout,
    oof_candidates: OofCandidates,
};

fn computeBlockChildLayout(tree: anytype, node: NodeId, inputs: LayoutInput, ctx: ?*BlockContext) Error!LayoutOutput {
    const T = @typeInfo(@TypeOf(tree)).pointer.child;
    if (comptime @hasDecl(T, "computeBlockChildLayout")) return tree.computeBlockChildLayout(node, inputs, ctx);
    return tree.computeChildLayout(node, inputs);
}

/// Lay out a block container. `block_ctx` is the enclosing block formatting context, if the
/// container participates in one (a `display: block` child of a block container).
pub fn computeBlockLayout(tree: anytype, node_id: NodeId, inputs: LayoutInput, block_ctx: ?*BlockContext) Error!LayoutOutput {
    const c = common.calcOf(tree);
    const st = tree.getStyle(node_id);
    const known_dimensions = inputs.known_dimensions;
    const parent_size = inputs.parent_size;
    const overflow = st.overflow;
    const is_scroll_container = overflow.x.isScrollContainer() or overflow.y.isScrollContainer();
    const contain = st.contain;
    const establishes_new_bfc = is_scroll_container or st.align_content.keyword != .normal or contain.establishesIndependentFormattingContext();
    const aspect_ratio = st.aspect_ratio;
    const padding = style_mod.resolveRectOrZero(st.padding, parent_size.width, c);
    const border = style_mod.resolveRectOrZero(st.border, parent_size.width, c);
    const padding_border_size = padding.add(border).sumAxes();
    const bsa = if (st.box_sizing == .content_box) padding_border_size else geo.size_zero;
    const min_size = mm.maybeAdd(style_mod.resolveSize(st.min_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa);
    const max_size = mm.maybeAdd(style_mod.resolveSize(st.max_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa);
    const clamped_style_size = if (inputs.sizing_mode == .inherent_size)
        mm.maybeClamp(mm.maybeAdd(style_mod.resolveSize(st.size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa), min_size, max_size)
    else
        geo.size_none;
    const min_max_definite_size = @import("../compute.zig").minMaxDefiniteSize(min_size, max_size);
    const styled_based_known_dimensions = mm.maybeMax(known_dimensions.orElse(min_max_definite_size).orElse(clamped_style_size), padding_border_size);

    if (inputs.run_mode == .compute_size) {
        if (styled_based_known_dimensions.width) |w| if (styled_based_known_dimensions.height) |h|
            return LayoutOutput.fromOuterSize(.{ .width = w, .height = h });
        if (inputs.axis == .horizontal) {
            if (styled_based_known_dimensions.width) |w| return LayoutOutput.fromOuterSize(.{ .width = w, .height = 0 });
        }
    }

    var inner_inputs = inputs;
    inner_inputs.known_dimensions = styled_based_known_dimensions;
    var output: LayoutOutput = undefined;
    if (block_ctx != null and !establishes_new_bfc) {
        output = try computeInner(tree, node_id, inner_inputs, block_ctx.?);
    } else {
        var root_bfc: BlockFormattingContext = .init(tree.allocator());
        defer root_bfc.deinit();
        var root_ctx = root_bfc.rootBlockContext();
        output = try computeInner(tree, node_id, inner_inputs, &root_ctx);
    }
    if (contain.suppressesBaseline()) output.baselines = .none;
    return output;
}

fn computeInner(tree: anytype, node_id: NodeId, inputs: LayoutInput, block_ctx: *BlockContext) Error!LayoutOutput {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    const known_dimensions_in = inputs.known_dimensions;
    const parent_size = inputs.parent_size;
    const available_space = inputs.available_space;
    const run_mode = inputs.run_mode;
    const vertical_margins_are_collapsible = inputs.vertical_margins_are_collapsible;

    const st = tree.getStyle(node_id);
    const raw_padding = st.padding;
    const raw_border = st.border;
    const raw_margin = st.margin;
    const aspect_ratio = st.aspect_ratio;
    const padding = style_mod.resolveRectOrZero(raw_padding, parent_size.width, c);
    const border = style_mod.resolveRectOrZero(raw_border, parent_size.width, c);
    const direction = st.direction;
    const gutter_x: f32 = if (st.overflow.y == .scroll) st.scrollbar_width else 0;
    const gutter_y: f32 = if (st.overflow.x == .scroll) st.scrollbar_width else 0;
    const scrollbar_gutter: Rect(f32) = switch (direction) {
        .ltr => .{ .top = 0, .left = 0, .right = gutter_x, .bottom = gutter_y },
        .rtl => .{ .top = 0, .left = gutter_x, .right = 0, .bottom = gutter_y },
    };
    const padding_border = padding.add(border);
    const padding_border_size = padding_border.sumAxes();
    const content_box_inset = padding_border.add(scrollbar_gutter);
    block_ctx.applyContentBoxInset(.init(content_box_inset.left, content_box_inset.right));

    const bsa = if (st.box_sizing == .content_box) padding_border_size else geo.size_zero;
    const size = mm.maybeAdd(style_mod.resolveSize(st.size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa);
    const min_size = mm.maybeAdd(style_mod.resolveSize(st.min_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa);
    const max_size = mm.maybeAdd(style_mod.resolveSize(st.max_size, parent_size, c).maybeApplyAspectRatio(aspect_ratio), bsa);

    const known_dimensions: Size(?f32) = blk: {
        const derived = mm.maybeClamp(known_dimensions_in.maybeApplyAspectRatio(aspect_ratio), min_size, max_size);
        break :blk .{ .width = known_dimensions_in.width orelse derived.width, .height = known_dimensions_in.height orelse derived.height };
    };
    const percentage_basis_dimensions: Size(?f32) = .{
        .width = known_dimensions.width,
        .height = if (inputs.known_dimensions_are_definite.height) known_dimensions.height else null,
    };
    const container_content_box_size = mm.maybeSub(percentage_basis_dimensions, content_box_inset.sumAxes());
    const overflow = st.overflow;
    const is_scroll_container = overflow.x.isScrollContainer() or overflow.y.isScrollContainer();
    const establishes_new_bfc = is_scroll_container or st.align_content.keyword != .normal or st.contain.establishesIndependentFormattingContext();

    const children_margins_adjoin_own_edges: Line(bool) = .{
        .start = vertical_margins_are_collapsible.start and !establishes_new_bfc and !st.position.isOutOfFlow() and padding.top == 0 and border.top == 0,
        .end = vertical_margins_are_collapsible.end and !establishes_new_bfc and !st.position.isOutOfFlow() and padding.bottom == 0 and border.bottom == 0,
    };
    const own_margins_collapse_with_children: Line(bool) = .{
        .start = children_margins_adjoin_own_edges.start,
        .end = children_margins_adjoin_own_edges.end and size.height == null,
    };
    const has_styles_preventing_being_collapsed_through = !st.isBlock() or block_ctx.isBfcRoot() or establishes_new_bfc or
        st.position.isOutOfFlow() or padding.top > 0 or padding.bottom > 0 or border.top > 0 or border.bottom > 0;
    const text_align = st.text_align;
    const align_content = st.align_content;
    const justify_items = st.justify_items;

    // 1. Generate items
    var items = try generateItemList(tree, node_id, container_content_box_size);
    defer {
        for (items.items) |*it| it.oof_candidates.deinit(gpa);
        items.deinit(gpa);
    }

    // 2. Compute container width
    const container_outer_width = known_dimensions.width orelse blk: {
        const available_width = mm.maybeSub(available_space.width, content_box_inset.horizontalAxisSum());
        const intrinsic_width = try determineContentBasedContainerWidth(tree, items.items, available_width) + content_box_inset.horizontalAxisSum();
        break :blk mm.maybeMax(mm.maybeClamp(intrinsic_width, min_size.width, max_size.width), @as(?f32, padding_border_size.width));
    };

    if (run_mode == .compute_size) {
        if (known_dimensions.height) |h| return LayoutOutput.fromOuterSize(.{ .width = container_outer_width, .height = h });
        if (inputs.axis == .horizontal) return LayoutOutput.fromOuterSize(.{ .width = container_outer_width, .height = 0 });
    }

    const container_percentage_resolution_height: ?f32 = percentage_basis_dimensions.height orelse
        (if (inputs.sizing_mode == .inherent_size) mm.maybeMax(size.height, min_size.height) else null);

    const percentage_resolution_width = parent_size.width orelse container_outer_width;
    const resolved_padding = style_mod.resolveRectOrZero(raw_padding, percentage_resolution_width, c);
    const resolved_border = style_mod.resolveRectOrZero(raw_border, percentage_resolution_width, c);
    const resolved_content_box_inset = resolved_padding.add(resolved_border).add(scrollbar_gutter);

    var fl = try performFinalLayoutOnInFlowChildren(
        tree,
        run_mode,
        items.items,
        container_outer_width,
        container_percentage_resolution_height,
        content_box_inset,
        resolved_content_box_inset,
        resolved_border,
        resolved_padding,
        text_align,
        justify_items,
        direction,
        own_margins_collapse_with_children,
        children_margins_adjoin_own_edges,
        is_scroll_container,
        block_ctx,
    );

    if (block_ctx.isBfcRoot() or establishes_new_bfc) {
        fl.content_height = fmax(fl.content_height, block_ctx.floatedContentHeightContribution() + resolved_content_box_inset.bottom);
    }

    const container_outer_height = mm.maybeMax(known_dimensions.height orelse mm.maybeClamp(fl.content_height, min_size.height, max_size.height), @as(?f32, padding_border_size.height));
    const final_outer_size: Size(f32) = .{ .width = container_outer_width, .height = container_outer_height };

    const height_constrained_by_min_height = if (min_size.height) |h| h > 0 and h >= container_outer_height else false;
    const own_bottom_margin_collapses_with_children = own_margins_collapse_with_children.end and !height_constrained_by_min_height;

    if (align_content.keyword != .normal) {
        const container_inner_height = container_outer_height - resolved_content_box_inset.verticalAxisSum();
        const inflow_content_height = fl.content_height - resolved_content_box_inset.verticalAxisSum();
        const free_space = container_inner_height - inflow_content_height;
        const group_offset = computeBlockAlignContentOffset(align_content, free_space);
        if (fl.first_baseline) |b| fl.first_baseline = b + group_offset;
        for (items.items) |*item| {
            if (item.final_layout) |*l| l.location.y += group_offset;
            if (item.position.isOutOfFlow()) item.static_position.y += group_offset;
        }
        var any_in_flow = false;
        for (items.items) |item| if (item.final_layout != null) {
            any_in_flow = true;
        };
        if (any_in_flow) {
            fl.overflow_rect = geo.rect_zero;
            const oc: common.ScrollableOverflowContainer = .{
                .parent_is_scroll_container = is_scroll_container,
                .parent_size = final_outer_size.sub(resolved_border.sumAxes()).sub(scrollbar_gutter.sumAxes()),
                .reversed = .{ .x = direction.isRtl(), .y = false },
                .padding = resolved_padding,
            };
            for (items.items) |item| {
                if (item.final_layout) |l| {
                    const loc: Point(f32) = .{ .x = l.location.x - resolved_border.left - scrollbar_gutter.left, .y = l.location.y - resolved_border.top };
                    fl.overflow_rect = fl.overflow_rect.unionWith(common.computeScrollableOverflowContribution(
                        loc,
                        l.size,
                        l.scrollable_overflow_rect.rect(),
                        l.border,
                        item.overflow,
                        item.contain,
                        &oc,
                        minZeroRect(l.margin),
                    ));
                }
            }
        }
    }

    var all_children_collapse = true;
    for (items.items) |item| {
        if (item.float.isFloated()) continue;
        if (!(item.position.isOutOfFlow() or item.can_be_collapsed_through)) {
            all_children_collapse = false;
            break;
        }
    }
    const can_be_collapsed_through = !has_styles_preventing_being_collapsed_through and container_outer_height == 0 and all_children_collapse;

    var output: LayoutOutput = .{
        .size = final_outer_size,
        .baselines = .fromFirst(fl.first_baseline),
        .top_margin = if (own_margins_collapse_with_children.start)
            fl.first_child_top_margin_set
        else
            CollapsibleMarginSet.fromMargin(raw_margin.top.resolveOrZero(parent_size.width, c)),
        .bottom_margin = if (own_bottom_margin_collapses_with_children)
            fl.last_child_bottom_margin_set
        else
            CollapsibleMarginSet.fromMargin(raw_margin.bottom.resolveOrZero(parent_size.width, c)),
        .margins_can_collapse_through = can_be_collapsed_through,
    };

    if (run_mode == .compute_size) return output;

    for (items.items) |item| {
        if (item.final_layout) |l| tree.setUnroundedLayout(item.node_id, &l);
    }

    // 4. Collect out-of-flow candidates in document order
    var candidates: OofCandidates = .{};
    errdefer candidates.deinit(gpa);
    for (items.items) |*item| {
        if (item.position.isOutOfFlow()) {
            const inline_area: Line(f32) = .{ .start = resolved_content_box_inset.left, .end = container_outer_width - resolved_content_box_inset.right };
            const block_area: Line(f32) = .{ .start = item.static_position.y, .end = item.static_position.y };
            const justify_self = (item.justify_self orelse justify_items).resolveSelfRelative(item.direction, direction, true);
            const align_self = (item.align_self orelse style_mod.AlignItems.normal).resolveSelfRelative(item.direction, direction, false);
            try candidates.push(gpa, .{
                .node = item.node_id,
                .order = item.order,
                .position = item.position,
                .static_position = .{
                    .x = .fromAlignment(justify_self, inline_area, direction.isRtl()),
                    .y = .fromAlignment(align_self, block_area, false),
                },
            });
        } else if (!item.oof_candidates.isEmpty()) {
            if (item.final_layout) |l| item.oof_candidates.translate(l.location);
            try candidates.append(gpa, &item.oof_candidates);
        }
    }
    const absolute_position_inset = resolved_border.add(scrollbar_gutter);
    output.oof_candidates = candidates;
    output.oof_positioning_area = .{
        .size = final_outer_size.sub(absolute_position_inset.sumAxes()),
        .offset = .{ .x = absolute_position_inset.left, .y = absolute_position_inset.top },
    };

    {
        const client_width = fmax(final_outer_size.width - resolved_border.horizontalAxisSum() - scrollbar_gutter.horizontalAxisSum(), 0);
        if (direction.isRtl()) fl.overflow_rect = fl.overflow_rect.unionWith(.{ .left = 0, .right = client_width, .top = 0, .bottom = 0 });
        if (is_scroll_container) {
            fl.overflow_rect = fl.overflow_rect.unionWith(.{
                .left = if (direction.isRtl()) fmin(client_width - resolved_padding.left, 0) else 0,
                .right = if (direction.isRtl()) client_width else resolved_padding.right,
                .top = 0,
                .bottom = resolved_padding.bottom,
            });
        }
        output.scrollable_overflow_rect = common.finalizeScrollableOverflow(
            fl.overflow_rect,
            final_outer_size.sub(resolved_border.sumAxes()).sub(scrollbar_gutter.sumAxes()),
            .{ .x = direction.isRtl(), .y = false },
            is_scroll_container,
        );
    }

    // 5. Hidden layout on hidden children
    const len = tree.childCount(node_id);
    var order: usize = 0;
    while (order < len) : (order += 1) {
        const child = tree.childId(node_id, order);
        if (tree.getStyle(child).boxGenerationMode() == .none) {
            tree.setUnroundedLayout(child, &Layout.withOrder(@intCast(order)));
            var o = try common.performChildLayout(tree, child, geo.size_none, geo.size_none, style_mod.available_max_content, .inherent_size, geo.line_false);
            o.deinit(gpa);
        }
    }
    return output;
}

fn minZeroRect(r: Rect(f32)) Rect(f32) {
    return .{ .left = fmin(r.left, 0), .right = fmin(r.right, 0), .top = fmin(r.top, 0), .bottom = fmin(r.bottom, 0) };
}

fn generateItemList(tree: anytype, node: NodeId, node_inner_size: Size(?f32)) Error!std.ArrayList(BlockItem) {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    var items: std.ArrayList(BlockItem) = .empty;
    errdefer items.deinit(gpa);
    const n = tree.childCount(node);
    try items.ensureTotalCapacity(gpa, n);
    var order: u32 = 0;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const child = tree.childId(node, i);
        const cs: *const Style = tree.getStyle(child);
        if (cs.boxGenerationMode() == .none) continue;
        const aspect_ratio = cs.aspect_ratio;
        const padding = style_mod.resolveRectOrZero(cs.padding, node_inner_size.width, c);
        const border = style_mod.resolveRectOrZero(cs.border, node_inner_size.width, c);
        const pb_sum = padding.add(border).sumAxes();
        const bsa = if (cs.box_sizing == .content_box) pb_sum else geo.size_zero;
        const position = cs.position;
        const overflow = cs.overflow;
        const is_not_floated = cs.float == .none;
        const is_block = cs.isBlock();
        const is_table = cs.isTable();
        const is_compressible_replaced = cs.isCompressibleReplaced();
        const min_content_width_cap: ?f32 = if (is_compressible_replaced) blk: {
            const width = cs.size.width.maybeResolve(0, c);
            const max_width = cs.max_size.width.maybeResolve(0, c);
            const v: ?f32 = if (width) |w| mm.maybeMin(w, max_width) else max_width;
            break :blk mm.maybeAdd(v, bsa.width);
        } else null;
        const is_scroll_container = overflow.x.isScrollContainer() or overflow.y.isScrollContainer();
        const contain = cs.contain;
        const is_in_same_bfc = is_block and !is_table and !position.isOutOfFlow() and is_not_floated and !is_scroll_container and
            !contain.establishesIndependentFormattingContext() and cs.align_content.keyword == .normal;
        items.appendAssumeCapacity(.{
            .node_id = child,
            .order = order,
            .is_table = is_table,
            .is_compressible_replaced = is_compressible_replaced,
            .min_content_width_cap = min_content_width_cap,
            .is_in_same_bfc = is_in_same_bfc,
            .float = cs.float,
            .clear = cs.clear,
            .size_style = cs.size,
            .size = mm.maybeAdd(style_mod.resolveSize(cs.size, node_inner_size, c).maybeApplyAspectRatio(aspect_ratio), bsa),
            .min_size = mm.maybeAdd(style_mod.resolveSize(cs.min_size, node_inner_size, c).maybeApplyAspectRatio(aspect_ratio), bsa),
            .max_size = mm.maybeAdd(style_mod.resolveSize(cs.max_size, node_inner_size, c).maybeApplyAspectRatio(aspect_ratio), bsa),
            .overflow = overflow,
            .contain = contain,
            .scrollbar_width = cs.scrollbar_width,
            .position = position,
            .direction = cs.direction,
            .align_self = cs.align_self,
            .justify_self = cs.justify_self,
            .inset = cs.inset,
            .margin = cs.margin,
            .padding = padding,
            .border = border,
            .padding_border_sum = pb_sum,
            .computed_size = geo.size_zero,
            .static_position = geo.point_zero,
            .can_be_collapsed_through = false,
            .final_layout = null,
            .oof_candidates = .{},
        });
        order += 1;
    }
    return items;
}

fn resolveStretchHeight(height_style: Length, container_inner_height: ?f32, item_margin: Rect(f32), margins_treated_as_zero: Line(bool)) ?f32 {
    if (!height_style.isStretch()) return null;
    var height = container_inner_height orelse return null;
    if (!margins_treated_as_zero.start) height -= item_margin.top;
    if (!margins_treated_as_zero.end) height -= item_margin.bottom;
    return height;
}

fn resolveRelativeOffset(item: *const BlockItem, parent_size: Size(?f32), direction: style_mod.Direction, c: style_mod.Calc) Point(f32) {
    if (item.position != .relative) return geo.point_zero;
    const inset = style_mod.resolveRectAgainstSize(item.inset, parent_size, c);
    const neg_right: ?f32 = if (inset.right) |r| -r else null;
    const neg_bottom: ?f32 = if (inset.bottom) |b| -b else null;
    const x: ?f32 = if (direction.isRtl()) (neg_right orelse inset.left) else (inset.left orelse neg_right);
    return .{ .x = x orelse 0, .y = inset.top orelse neg_bottom orelse 0 };
}

fn determineContentBasedContainerWidth(tree: anytype, items: []const BlockItem, available_width: AvailableSpace) Error!f32 {
    const c = common.calcOf(tree);
    const available_space: Size(AvailableSpace) = .{ .width = available_width, .height = .min_content };
    var max_child_width: f32 = 0;
    var float_contribution = float_mod.FloatIntrinsicWidthCalculator.init(available_width);
    for (items) |*item| {
        if (item.position.isOutOfFlow()) continue;
        const known_dimensions = mm.maybeClamp(item.size, item.min_size, item.max_size);
        const item_x_margin_sum = style_mod.resolveRectOrZero(item.margin, available_space.width.intoOption(), c).horizontalAxisSum();
        const width: f32 = known_dimensions.width orelse blk: {
            const item_available_width: AvailableSpace = if (common.resolveSizingKeyword(item.size_style.width, null, null, c)) |r| switch (r) {
                .measure => |aw| aw,
                .exact => |w| .{ .definite = w },
            } else mm.maybeSub(available_space.width, item_x_margin_sum);
            const w = try common.measureChildSize(tree, item.node_id, known_dimensions, geo.size_none, .{ .width = item_available_width, .height = available_space.height }, .inherent_size, .horizontal, if (item.is_in_same_bfc) geo.line_true else geo.line_false);
            if (item.min_content_width_cap) |cap| {
                switch (item_available_width) {
                    .min_content => break :blk mm.maybeMax(fmin(w, cap), item.min_size.width),
                    .definite => |available| break :blk mm.maybeMax(fmin(w, fmax(cap, available)), item.min_size.width),
                    else => {},
                }
            }
            break :blk w;
        };
        const total = fmax(width, item.padding_border_sum.width) + item_x_margin_sum;
        if (item.float.floatDirection()) |fd| {
            float_contribution.addFloat(total, fd, item.clear);
            continue;
        }
        max_child_width = fmax(max_child_width, total);
    }
    max_child_width = fmax(max_child_width, float_contribution.result());
    return max_child_width;
}

fn blockItemKnownDimensions(
    tree: anytype,
    item: *const BlockItem,
    stretch_width: f32,
    container_inner_width: f32,
    container_percentage_resolution_height: ?f32,
    item_non_auto_margin: Rect(f32),
    children_margins_adjoin_own_edges: Line(bool),
    parent_size: Size(?f32),
    is_stretch: bool,
    is_fit_content: bool,
) Error!Size(?f32) {
    const c = common.calcOf(tree);
    if ((item.is_table or item.is_compressible_replaced) and !is_stretch) return geo.size_none;
    const width_style: Length = if (is_fit_content and item.size_style.width.isAuto()) Length.fit_content else item.size_style.width;
    const keyword_width: ?f32 = if (common.resolveSizingKeyword(width_style, stretch_width, container_inner_width, c)) |r| switch (r) {
        .exact => |w| w,
        .measure => |aw| try common.measureChildSize(tree, item.node_id, geo.size_none, parent_size, .{ .width = aw, .height = .max_content }, .inherent_size, .horizontal, if (item.is_in_same_bfc) geo.line_true else geo.line_false),
    } else null;
    const keyword_height = resolveStretchHeight(item.size_style.height, container_percentage_resolution_height, item_non_auto_margin, children_margins_adjoin_own_edges);
    const w: ?f32 = mm.maybeClamp(item.size.width orelse keyword_width orelse stretch_width, item.min_size.width, item.max_size.width);
    const sized: Size(?f32) = .{ .width = w, .height = item.size.height orelse keyword_height };
    return mm.maybeClamp(sized, item.min_size, item.max_size);
}

const FinalLayoutResult = struct {
    overflow_rect: Rect(f32),
    content_height: f32,
    first_child_top_margin_set: CollapsibleMarginSet,
    last_child_bottom_margin_set: CollapsibleMarginSet,
    first_baseline: ?f32,
};

fn performFinalLayoutOnInFlowChildren(
    tree: anytype,
    run_mode: tree_mod.RunMode,
    items: []BlockItem,
    container_outer_width: f32,
    container_percentage_resolution_height_in: ?f32,
    content_box_inset: Rect(f32),
    resolved_content_box_inset: Rect(f32),
    resolved_border: Rect(f32),
    resolved_padding: Rect(f32),
    text_align: style_mod.TextAlign,
    justify_items: style_mod.AlignItems,
    direction: style_mod.Direction,
    own_margins_collapse_with_children: Line(bool),
    children_margins_adjoin_own_edges: Line(bool),
    is_scroll_container: bool,
    block_ctx: *BlockContext,
) Error!FinalLayoutResult {
    const gpa = tree.allocator();
    const c = common.calcOf(tree);
    const container_inner_width = fmax(container_outer_width - resolved_content_box_inset.horizontalAxisSum(), 0);
    const overflow_container: common.ScrollableOverflowContainer = .{
        .parent_is_scroll_container = is_scroll_container,
        .parent_size = .{ .width = container_inner_width + resolved_padding.horizontalAxisSum(), .height = 0 },
        .reversed = .{ .x = direction.isRtl(), .y = false },
        .padding = resolved_padding,
    };
    const container_percentage_resolution_height = mm.maybeSub(container_percentage_resolution_height_in, resolved_content_box_inset.verticalAxisSum());
    const parent_size: Size(?f32) = .{ .width = container_inner_width, .height = container_percentage_resolution_height };
    const available_space: Size(AvailableSpace) = .{ .width = .{ .definite = container_inner_width }, .height = .max_content };

    if (block_ctx.isBfcRoot()) {
        block_ctx.setWidth(container_outer_width);
        block_ctx.applyContentBoxInset(.init(resolved_content_box_inset.left, resolved_content_box_inset.right));
    }
    if (!own_margins_collapse_with_children.start) block_ctx.commitStrut();

    var inflow_overflow_rect = geo.rect_zero;
    var committed_y_offset = resolved_content_box_inset.top;
    var y_offset_for_absolute = resolved_content_box_inset.top;
    var first_child_top_margin_set = CollapsibleMarginSet.zero;
    var active_collapsible_margin_set = CollapsibleMarginSet.zero;
    var is_collapsing_with_first_margin_set = true;
    var first_baseline: ?f32 = null;
    var active_margin_set_has_clearance = false;
    var has_active_floats = block_ctx.hasActiveFloats(committed_y_offset);

    for (items) |*item| {
        if (item.position.isOutOfFlow()) {
            const x = switch (direction) {
                .ltr => resolved_content_box_inset.left,
                .rtl => container_outer_width - resolved_content_box_inset.right,
            };
            item.static_position = .{ .x = x, .y = y_offset_for_absolute };
            continue;
        }
        const item_margin = style_mod.resolveRectToOption(item.margin, container_inner_width, c);
        const item_non_auto_margin: Rect(f32) = .{ .left = item_margin.left orelse 0, .right = item_margin.right orelse 0, .top = item_margin.top orelse 0, .bottom = item_margin.bottom orelse 0 };
        const item_non_auto_x_margin_sum = item_non_auto_margin.horizontalAxisSum();
        const scrollbar_size: Size(f32) = .{
            .width = if (item.overflow.y == .scroll) item.scrollbar_width else 0,
            .height = if (item.overflow.x == .scroll) item.scrollbar_width else 0,
        };

        // Floated boxes
        if (item.float.floatDirection()) |float_direction| {
            has_active_floats = true;
            const available_width = fmax(container_inner_width - item_non_auto_x_margin_sum, 0);
            var item_known_width: ?f32 = null;
            var item_available_width: AvailableSpace = .{ .definite = available_width };
            if (common.resolveSizingKeyword(item.size_style.width, available_width, container_inner_width, c)) |r| switch (r) {
                .measure => |a| item_available_width = a,
                .exact => |w| {
                    item_known_width = w;
                    item_available_width = .{ .definite = w };
                },
            };
            const item_known_height = resolveStretchHeight(item.size_style.height, container_percentage_resolution_height, item_non_auto_margin, geo.line_false);
            var item_layout = try common.performChildLayout(tree, item.node_id, .{ .width = item_known_width, .height = item_known_height }, parent_size, .{ .width = item_available_width, .height = .max_content }, .inherent_size, geo.line_false);
            defer item_layout.deinit(gpa);
            item.oof_candidates = item_layout.oof_candidates.take();
            const margin_box = item_layout.size.add(item_non_auto_margin.sumAxes());
            const adjoins_unresolved_strut = is_collapsing_with_first_margin_set and own_margins_collapse_with_children.start;
            const y_offset_for_float = if (adjoins_unresolved_strut) committed_y_offset else committed_y_offset + active_collapsible_margin_set.resolve();
            var location = try block_ctx.placeFloatedBox(item.node_id, margin_box, y_offset_for_float, float_direction, item.clear, adjoins_unresolved_strut);
            location.y += item_non_auto_margin.top;
            location.x += item_non_auto_margin.left;
            const inset_offset = resolveRelativeOffset(item, parent_size, direction, c);
            location.x += inset_offset.x;
            location.y += inset_offset.y;
            item.final_layout = .{
                .order = item.order,
                .size = item_layout.size,
                .scrollable_overflow_rect = item_layout.scrollable_overflow_rect,
                .scrollbar_size = scrollbar_size,
                .location = location,
                .padding = item.padding,
                .border = item.border,
                .margin = item_non_auto_margin,
            };
            const contribution_location: Point(f32) = .{ .x = location.x - resolved_content_box_inset.left + resolved_padding.left, .y = location.y - resolved_border.top };
            inflow_overflow_rect = inflow_overflow_rect.unionWith(common.computeScrollableOverflowContribution(
                contribution_location,
                item_layout.size,
                item_layout.scrollable_overflow_rect.rect(),
                item.border,
                item.overflow,
                item.contain,
                &overflow_container,
                minZeroRect(item_non_auto_margin),
            ));
            continue;
        }

        // Non-floated boxes
        const justify_self = (item.justify_self orelse justify_items).resolveSelfRelative(item.direction, direction, true);
        const is_stretch = justify_self.keyword == .stretch;
        const non_stretch_justify_self: ?style_mod.AlignItems = switch (justify_self.keyword) {
            .normal, .stretch => null,
            else => justify_self,
        };

        var y_margin_offset: f32 = 0;
        var item_avoids_floats = false;
        var item_pushed_below_float = false;
        var stretch_width: f32 = undefined;
        var float_avoiding_position: Point(f32) = undefined;
        var float_avoiding_width: f32 = undefined;
        if (item.is_in_same_bfc) {
            stretch_width = fmax(container_inner_width - item_non_auto_x_margin_sum, 0);
            float_avoiding_position = geo.point_zero;
            float_avoiding_width = 0;
        } else {
            if (!is_collapsing_with_first_margin_set or !own_margins_collapse_with_children.start) {
                y_margin_offset = active_collapsible_margin_set.collapseWithMargin(item_non_auto_margin.top).resolve();
            }
            const min_y = committed_y_offset + y_margin_offset;
            if (has_active_floats or block_ctx.hasActiveFloats(min_y)) {
                const x_margins = FloatInsets.init(item_non_auto_margin.left, item_non_auto_margin.right);
                const min_auto_width = -item_non_auto_x_margin_sum;
                const min_height = fmax(mm.maybeClamp(item.size.height, item.min_size.height, item.max_size.height) orelse item.min_size.height orelse 0, item.padding_border_sum.height);
                var slot_segment: ?usize = null;
                const slot = while (true) {
                    const s = block_ctx.findBfcSlot(min_y, min_height, x_margins, direction, item.clear, slot_segment);
                    const segment_id = s.segment_id orelse break s;
                    const width = mm.maybeClamp(item.size.width orelse fmax(fmax(s.stretch_width, min_auto_width), 0), item.min_size.width, item.max_size.width);
                    if (width <= s.border_width + float_mod.fit_tolerance) break s;
                    slot_segment = segment_id;
                };
                if (slot.y > min_y) item_pushed_below_float = true;
                has_active_floats = slot.segment_id != null;
                item_avoids_floats = true;
                stretch_width = fmax(fmax(slot.stretch_width, min_auto_width), 0);
                float_avoiding_position = .{ .x = slot.x, .y = slot.y };
                float_avoiding_width = slot.border_width;
            } else {
                stretch_width = fmax(container_inner_width - item_non_auto_x_margin_sum, 0);
                float_avoiding_position = .{ .x = resolved_content_box_inset.left, .y = min_y };
                float_avoiding_width = container_inner_width;
            }
        }

        const inputs: LayoutInput = .{
            .run_mode = run_mode,
            .sizing_mode = .inherent_size,
            .axis = .both,
            .known_dimensions = try blockItemKnownDimensions(tree, item, stretch_width, container_inner_width, container_percentage_resolution_height, item_non_auto_margin, children_margins_adjoin_own_edges, parent_size, is_stretch, non_stretch_justify_self != null),
            .parent_size = parent_size,
            .available_space = .{ .width = .{ .definite = stretch_width }, .height = available_space.height },
            .vertical_margins_are_collapsible = if (item.is_in_same_bfc) geo.line_true else geo.line_false,
        };
        const clear_threshold = block_ctx.clearedThreshold(item.clear);
        const clear_pos = clear_threshold orelse -inf;
        var child_float_contribution: f32 = -inf;
        var item_layout: LayoutOutput = undefined;
        if (item.is_in_same_bfc) {
            const width = fmax(inputs.known_dimensions.width orelse stretch_width, item.padding_border_sum.width);
            const inset_left = item_non_auto_margin.left + content_box_inset.left;
            const inset_right = container_outer_width - width - inset_left;
            const estimated_y = committed_y_offset + active_collapsible_margin_set.collapseWithMargin(item_non_auto_margin.top).resolve();
            var child_block_ctx = block_ctx.subContext(fmax(estimated_y, clear_pos), .init(inset_left, inset_right));
            item_layout = try computeBlockChildLayout(tree, item.node_id, inputs, &child_block_ctx);
            child_float_contribution = child_block_ctx.floatedContentHeightContribution();
            block_ctx.mergeAdjoiningFloats(child_block_ctx.topAdjoiningFloats());
        } else {
            item_layout = try tree.computeChildLayout(item.node_id, inputs);
        }
        defer item_layout.deinit(gpa);
        item.oof_candidates = item_layout.oof_candidates.take();
        const final_size = item_layout.size;
        const top_margin_set = item_layout.top_margin.collapseWithMargin(item_margin.top orelse 0);
        const bottom_margin_set = item_layout.bottom_margin.collapseWithMargin(item_margin.bottom orelse 0);

        const free_x_space_for_auto = fmax(0, stretch_width - final_size.width);
        const auto_margin_count: f32 = @floatFromInt(@as(u8, @intFromBool(item_margin.left == null)) + @intFromBool(item_margin.right == null));
        const x_axis_auto_margin_size = if (auto_margin_count > 0) free_x_space_for_auto / auto_margin_count else 0;
        var resolved_margin: Rect(f32) = .{
            .left = item_margin.left orelse x_axis_auto_margin_size,
            .right = item_margin.right orelse x_axis_auto_margin_size,
            .top = item_margin.top orelse 0,
            .bottom = item_margin.bottom orelse 0,
        };
        const inset_offset = resolveRelativeOffset(item, parent_size, direction, c);

        if (item.is_in_same_bfc and (!is_collapsing_with_first_margin_set or !own_margins_collapse_with_children.start)) {
            y_margin_offset = active_collapsible_margin_set.collapseWithSet(top_margin_set).resolve();
        }

        var has_clearance = false;
        if (item.is_in_same_bfc) {
            if (clear_threshold) |threshold| {
                const hypothetical_y = committed_y_offset + active_collapsible_margin_set.collapseWithSet(top_margin_set).resolve();
                const forced_clearance = block_ctx.hasAdjoiningFloat(item.clear);
                if (forced_clearance or hypothetical_y < threshold) {
                    has_clearance = true;
                    const escaped_margin = if (is_collapsing_with_first_margin_set and own_margins_collapse_with_children.start) active_collapsible_margin_set.resolve() else 0;
                    y_margin_offset = threshold - committed_y_offset - escaped_margin;
                }
            }
        }

        item.computed_size = item_layout.size;
        item.can_be_collapsed_through = item_layout.margins_can_collapse_through and !has_clearance;
        item.static_position = if (item.is_in_same_bfc) .{
            .x = switch (direction) {
                .ltr => resolved_content_box_inset.left,
                .rtl => container_outer_width - resolved_content_box_inset.right - final_size.width,
            },
            .y = fmax(committed_y_offset + active_collapsible_margin_set.resolve(), clear_pos),
        } else .{
            .x = switch (direction) {
                .ltr => float_avoiding_position.x,
                .rtl => float_avoiding_position.x + float_avoiding_width - final_size.width,
            },
            .y = float_avoiding_position.y,
        };

        var location: Point(f32) = undefined;
        if (item.is_in_same_bfc) {
            location = .{
                .x = switch (direction) {
                    .ltr => resolved_content_box_inset.left + inset_offset.x + resolved_margin.left,
                    .rtl => container_outer_width - resolved_content_box_inset.right - final_size.width - resolved_margin.right + inset_offset.x,
                },
                .y = committed_y_offset + y_margin_offset + inset_offset.y,
            };
        } else {
            const extra_left = if (item_avoids_floats) resolved_margin.left - item_non_auto_margin.left else resolved_margin.left;
            const extra_right = if (item_avoids_floats) resolved_margin.right - item_non_auto_margin.right else resolved_margin.right;
            location = .{
                .x = switch (direction) {
                    .ltr => float_avoiding_position.x + extra_left + inset_offset.x,
                    .rtl => float_avoiding_position.x + float_avoiding_width - final_size.width - extra_right + inset_offset.x,
                },
                .y = float_avoiding_position.y + inset_offset.y,
            };
        }

        if (item.is_in_same_bfc) block_ctx.addChildFloatedContentHeightContribution(location.y - inset_offset.y + child_float_contribution);

        const has_auto_x_margin = item_margin.left == null or item_margin.right == null;
        const item_outer_width = item_layout.size.width + resolved_margin.horizontalAxisSum();
        if (non_stretch_justify_self != null and !has_auto_x_margin) {
            const js = non_stretch_justify_self.?;
            var container_start: f32 = undefined;
            var free_x_space: f32 = undefined;
            if (item_avoids_floats) {
                container_start = float_avoiding_position.x - resolved_margin.left;
                free_x_space = float_avoiding_width - item_layout.size.width;
            } else {
                container_start = resolved_content_box_inset.left;
                free_x_space = container_inner_width - item_outer_width;
            }
            const keyword: style_mod.AlignItemsKeyword = if (js.safety == .safe and free_x_space < 0) .start else js.keyword;
            const offset: f32 = switch (keyword) {
                .center => free_x_space / 2,
                .end, .flex_end, .self_end => if (true != direction.isRtl()) free_x_space else 0,
                else => if (false != direction.isRtl()) free_x_space else 0,
            };
            location.x = container_start + resolved_margin.left + inset_offset.x + offset;
        } else if (non_stretch_justify_self == null and item_outer_width < container_inner_width) {
            const free_x_space = container_inner_width - item_outer_width;
            switch (text_align) {
                .auto => {},
                .legacy_left => if (direction == .rtl) {
                    location.x -= free_x_space;
                },
                .legacy_right => if (direction == .ltr) {
                    location.x += free_x_space;
                },
                .legacy_center => if (direction == .ltr) {
                    location.x += free_x_space / 2;
                } else {
                    location.x -= free_x_space / 2;
                },
            }
        }

        if (first_baseline == null) {
            if (common.childFirstBaseline(item_layout.baselines.first, item_layout.size.height, item.overflow.y)) |b| {
                first_baseline = location.y - inset_offset.y + b;
            }
        }

        if (item_avoids_floats) {
            if (item_margin.left == null) resolved_margin.left += float_avoiding_position.x - resolved_content_box_inset.left;
            if (item_margin.right == null) resolved_margin.right += container_outer_width - resolved_content_box_inset.right - float_avoiding_position.x - float_avoiding_width;
        }

        item.final_layout = .{
            .order = item.order,
            .size = item_layout.size,
            .scrollable_overflow_rect = item_layout.scrollable_overflow_rect,
            .scrollbar_size = scrollbar_size,
            .location = location,
            .padding = item.padding,
            .border = item.border,
            .margin = resolved_margin,
        };
        {
            const contribution_location: Point(f32) = .{ .x = location.x - resolved_content_box_inset.left + resolved_padding.left, .y = location.y - resolved_border.top };
            inflow_overflow_rect = inflow_overflow_rect.unionWith(common.computeScrollableOverflowContribution(
                contribution_location,
                final_size,
                item_layout.scrollable_overflow_rect.rect(),
                item.border,
                item.overflow,
                item.contain,
                &overflow_container,
                minZeroRect(resolved_margin),
            ));
        }

        if (is_collapsing_with_first_margin_set and item_pushed_below_float) is_collapsing_with_first_margin_set = false;
        if (is_collapsing_with_first_margin_set and has_clearance) {
            is_collapsing_with_first_margin_set = false;
        } else if (is_collapsing_with_first_margin_set) {
            if (item.can_be_collapsed_through) {
                first_child_top_margin_set = first_child_top_margin_set.collapseWithSet(top_margin_set).collapseWithSet(bottom_margin_set);
            } else {
                first_child_top_margin_set = first_child_top_margin_set.collapseWithSet(top_margin_set);
                is_collapsing_with_first_margin_set = false;
            }
        }

        if (item.can_be_collapsed_through) {
            active_collapsible_margin_set = active_collapsible_margin_set.collapseWithSet(top_margin_set).collapseWithSet(bottom_margin_set);
            y_offset_for_absolute = committed_y_offset + item_layout.size.height + y_margin_offset;
        } else {
            committed_y_offset = location.y - inset_offset.y + item_layout.size.height;
            if (has_clearance and item_layout.margins_can_collapse_through) {
                committed_y_offset -= top_margin_set.resolve();
                active_collapsible_margin_set = top_margin_set.collapseWithSet(bottom_margin_set);
                active_margin_set_has_clearance = true;
            } else {
                active_collapsible_margin_set = bottom_margin_set;
                active_margin_set_has_clearance = false;
            }
            y_offset_for_absolute = committed_y_offset + active_collapsible_margin_set.resolve();
            block_ctx.commitStrut();
        }
    }

    const last_child_bottom_margin_set = if (active_margin_set_has_clearance) CollapsibleMarginSet.zero else active_collapsible_margin_set;
    const bottom_y_margin_offset: f32 = if (active_margin_set_has_clearance)
        active_collapsible_margin_set.resolve()
    else if (own_margins_collapse_with_children.end or (is_collapsing_with_first_margin_set and own_margins_collapse_with_children.start))
        0
    else
        last_child_bottom_margin_set.resolve();
    committed_y_offset += resolved_content_box_inset.bottom + bottom_y_margin_offset;
    return .{
        .overflow_rect = inflow_overflow_rect,
        .content_height = fmax(0, committed_y_offset),
        .first_child_top_margin_set = first_child_top_margin_set,
        .last_child_bottom_margin_set = last_child_bottom_margin_set,
        .first_baseline = first_baseline,
    };
}
